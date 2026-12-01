/* X11Controller.m -- connect the IB ui, also the NSApp delegate
 *
 * Copyright (c) 2002-2012 Apple Inc. All rights reserved.
 *
 * Permission is hereby granted, free of charge, to any person
 * obtaining a copy of this software and associated documentation files
 * (the "Software"), to deal in the Software without restriction,
 * including without limitation the rights to use, copy, modify, merge,
 * publish, distribute, sublicense, and/or sell copies of the Software,
 * and to permit persons to whom the Software is furnished to do so,
 * subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be
 * included in all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
 * EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
 * MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
 * NONINFRINGEMENT.  IN NO EVENT SHALL THE ABOVE LISTED COPYRIGHT
 * HOLDER(S) BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
 * WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
 * DEALINGS IN THE SOFTWARE.
 *
 * Except as contained in this notice, the name(s) of the above
 * copyright holders shall not be used in advertising or otherwise to
 * promote the sale, use or other dealings in this Software without
 * prior written authorization.
 */

#include "sanitizedCarbon.h"

#ifdef HAVE_DIX_CONFIG_H
#include <dix-config.h>
#endif

#import "X11Controller.h"
#import "X11Application.h"
#import "NSUserDefaults+XQuartzDefaults.h"
#import "bundle-util.h"

#include "opaque.h"
#include "darwin.h"
#include "darwinEvents.h"
#include "quartz.h"
#include "quartzKeyboard.h"
#include <X11/extensions/applewmconst.h>
#include "applewmExt.h"

#include <stdio.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <asl.h>
#include <dispatch/dispatch.h>
#include <stdlib.h>

extern aslclient aslc;
extern char *bundle_id_prefix;
extern Bool noTestExtensions;
extern Bool noRenderExtension;

static void *xpbproxy_x_thread(void *args);
static void check_xinitrc(void);

// pbproxy/pbproxy.h
extern int
xpbproxy_run(void);

@interface X11Controller ()
#ifdef XQUARTZ_SPARKLE
@property (nonatomic, readwrite, strong) NSMenuItem *check_for_updates_item; // Programmatically enabled
#endif

@property (nonatomic, readwrite, strong) NSArray <NSArray <NSString *> *> *apps;
@property (nonatomic, readwrite, strong) NSMutableArray <NSMutableArray <NSString *> *> *table_apps;
@property (nonatomic, readwrite, assign) NSInteger windows_menu_nitems;
@property (nonatomic, readwrite, assign) int checked_window_item;
@property (nonatomic, readwrite, strong) NSMutableArray<NSString *> *pending_apps;
@property (nonatomic, readwrite, assign) OSX_BOOL finished_launching;

@property (nonatomic, readonly, strong) NSArray *topLevelObjects;

/* The open force quit alert, or nil. The alert is a window of its own, not a modal session, so X11 windows keep their
 * input and a cancel needs no modal loop. A new offer starts a new generation, so the timeout of an earlier alert
 * cannot close a later one. The owner is the index of the client that sent the offer.
 */
@property (nonatomic, readwrite, strong) NSAlert *forceQuitAlert;
@property (nonatomic, readwrite, assign) unsigned long forceQuitWindow;
@property (nonatomic, readwrite, assign) int forceQuitOwner;
@property (nonatomic, readwrite, assign) OSX_BOOL forceQuitXWasActive;
@property (nonatomic, readwrite, assign) NSUInteger forceQuitGeneration;

- (void)endForceQuit:(int)kind;
- (void)forceQuitButtonClicked:(NSButton *)sender;
@end

@implementation X11Controller

- (void)applicationWillFinishLaunching:(NSNotification *)notification {
    NSArray *topLevelObjects = nil;
    [[NSBundle mainBundle] loadNibNamed:@"main"
                                      owner:self
                        topLevelObjects:&topLevelObjects];
    _topLevelObjects = topLevelObjects;
}

- (void) awakeFromNib
{
    NSUserDefaults * const defaults = NSUserDefaults.xquartzDefaults;
    NSArray *appsMenu = [defaults arrayForKey:XQuartzPrefKeyAppsMenu];

    [super awakeFromNib];

    if (appsMenu) {
        int count = appsMenu.count;

        /* convert from [TITLE1 COMMAND1 TITLE2 COMMAND2 ...]
           to [[TITLE1 COMMAND1] [TITLE2 COMMAND2] ...] format. */
        if (count > 0 && ![appsMenu[0] isKindOfClass:NSArray.class]) {
            int i;
            NSMutableArray *copy, *sub;

            copy = [NSMutableArray arrayWithCapacity:(count / 2)];

            for (i = 0; i < count / 2; i++) {
                sub = [[NSMutableArray alloc] initWithCapacity:3];
                [sub addObject:appsMenu[i * 2]];
                [sub addObject:appsMenu[i * 2 + 1]];
                [sub addObject:@""];
                [copy addObject:sub];
            }

            appsMenu = copy;
            [defaults setObject:appsMenu
                         forKey:XQuartzPrefKeyAppsMenu];
        }

        [self set_apps_menu:appsMenu];
    }

    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(apps_table_done:)
                                               name:NSWindowWillCloseNotification
                                             object:self.apps_table.window];
}

- (void) item_selected:sender
{
    [NSApp activateIgnoringOtherApps:YES];

    DarwinSendDDXEvent(kXquartzControllerNotify, 2,
                       AppleWMWindowMenuItem, [sender tag]);
}

- (void) remove_apps_menu
{
    NSMenu *menu;
    NSMenuItem *item;
    int i;

    NSMenuItem * const apps_separator = self.apps_separator;
    NSMenu * const dock_apps_menu = self.dock_apps_menu;

    if (self.apps == nil || apps_separator == nil) return;

    menu = [apps_separator menu];

    if (menu != nil) {
        for (i = [menu numberOfItems] - 1; i >= 0; i--) {
            item = (NSMenuItem *)[menu itemAtIndex:i];
            if ([item tag] != 0)
                [menu removeItemAtIndex:i];
        }
    }

    if (dock_apps_menu != nil) {
        for (i = [dock_apps_menu numberOfItems] - 1; i >= 0; i--) {
            item = (NSMenuItem *)[dock_apps_menu itemAtIndex:i];
            if ([item tag] != 0)
                [dock_apps_menu removeItemAtIndex:i];
        }
    }

    self.apps = nil;
}

- (void) prepend_apps_item:(NSArray <NSArray <NSString *> *> *)list index:(int)i menu:(NSMenu *)menu
{
    NSString *title, *shortcut = @"";
    NSArray <NSString *> *group;
    NSMenuItem *item;

    group = [list objectAtIndex:i];
    title = [group objectAtIndex:0];
    if ([group count] >= 3)
        shortcut = [group objectAtIndex:2];

    if ([title length] != 0) {
        item = (NSMenuItem *)[menu insertItemWithTitle:title
                                                action:@selector (
                                  app_selected:)
                              keyEquivalent:shortcut atIndex:0];
        [item setTarget:self];
        [item setEnabled:YES];
    }
    else {
        item = (NSMenuItem *)[NSMenuItem separatorItem];
        [menu insertItem:item atIndex:0];
    }

    [item setTag:i + 1];                  /* can't be zero, so add one */
}

- (void) install_apps_menu:(NSArray <NSArray <NSString *> *> *)list
{
    NSMenu *menu;
    int i, count;

    count = [list count];

    NSMenuItem * const apps_separator = self.apps_separator;
    NSMenu * const dock_apps_menu = self.dock_apps_menu;

    if (count == 0 || apps_separator == nil) return;

    menu = [apps_separator menu];

    for (i = count - 1; i >= 0; i--) {
        if (menu != nil)
            [self prepend_apps_item:list index:i menu:menu];
        if (dock_apps_menu != nil)
            [self prepend_apps_item:list index:i menu:dock_apps_menu];
    }

    self.apps = list;
}

- (void) set_window_menu:(NSArray <NSArray <NSString *> *> *)list
{
    NSMenu * const menu = X11App.windowsMenu;
    NSMenu * const dock_menu = X11App.dockMenu;

    /* First, remove the existing items from the Window Menu */
    NSInteger itemsToRemove = self.windows_menu_nitems;
    if (itemsToRemove > 0) {
        NSInteger indexForRemoval = menu.numberOfItems - itemsToRemove - 1; /* we also want to remove the separator */

        for (NSInteger i = 0 ; i < itemsToRemove + 1 ; i++) {
            [menu removeItemAtIndex:indexForRemoval];
        }

        for (NSInteger i = 0 ; i < itemsToRemove; i++) {
            [dock_menu removeItemAtIndex:0];
        }
    }

    NSInteger const itemsToAdd = list.count;
    self.windows_menu_nitems = itemsToAdd;

    if (itemsToAdd > 0) {
        NSMenuItem *item;

        // Push a Separator
        [menu addItem:[NSMenuItem separatorItem]];

        for (NSInteger i = 0; i < itemsToAdd; i++) {
            NSString *name, *shortcut;

            name = list[i][0];
            shortcut = list[i][1];

            if (windowItemModMask == 0 || windowItemModMask == -1)
                shortcut = @"";

            item = (NSMenuItem *)[menu addItemWithTitle:name
                                                 action:@selector(item_selected:)
                                          keyEquivalent:shortcut];
            [item setKeyEquivalentModifierMask:(NSUInteger)windowItemModMask];
            [item setTarget:self];
            [item setTag:i];
            [item setEnabled:YES];

            item = (NSMenuItem *)[dock_menu  insertItemWithTitle:name
                                                          action:@selector(item_selected:)
                                                   keyEquivalent:shortcut
                                                         atIndex:i];
            [item setKeyEquivalentModifierMask:(NSUInteger)windowItemModMask];
            [item setTarget:self];
            [item setTag:i];
            [item setEnabled:YES];
        }

        int const checked_window_item = self.checked_window_item;
        if (checked_window_item >= 0 && checked_window_item < itemsToAdd) {
            NSInteger first = menu.numberOfItems - itemsToAdd;
            item = (NSMenuItem *)[menu itemAtIndex:first + checked_window_item];
            [item setState:NSOnState];

            item = (NSMenuItem *)[dock_menu itemAtIndex:checked_window_item];
            [item setState:NSOnState];
        }
    }

    DarwinSendDDXEvent(kXquartzControllerNotify, 1, AppleWMWindowMenuNotify);
}

- (void) set_window_menu_check:(NSNumber *)nn
{
    NSMenu * const menu = X11App.windowsMenu;
    NSMenu * const dock_menu = X11App.dockMenu;
    NSMenuItem *item;
    int n = nn.intValue;

    NSInteger const count = self.windows_menu_nitems;
    NSInteger const first = menu.numberOfItems - count;

    int const checked_window_item = self.checked_window_item;

    if (checked_window_item >= 0 && checked_window_item < count) {
        item = (NSMenuItem *)[menu itemAtIndex:first + checked_window_item];
        [item setState:NSOffState];
        item = (NSMenuItem *)[dock_menu itemAtIndex:checked_window_item];
        [item setState:NSOffState];
    }
    if (n >= 0 && n < count) {
        item = (NSMenuItem *)[menu itemAtIndex:first + n];
        [item setState:NSOnState];
        item = (NSMenuItem *)[dock_menu itemAtIndex:n];
        [item setState:NSOnState];
    }
    self.checked_window_item = n;
}

- (void) set_apps_menu:(NSArray <NSArray <NSString *> *> *)list
{
    [self remove_apps_menu];
    [self install_apps_menu:list];
}

#ifdef XQUARTZ_SPARKLE
- (void) setup_sparkle
{
    if (self.check_for_updates_item)
        return;  // already did it...

    NSMenu *menu = [self.x11_about_item menu];

    NSMenuItem * const check_for_updates_item =
        [menu insertItemWithTitle:NSLocalizedString(@"Check for X11 Updates...", @"Check for X11 Updates...")
                           action:@selector(checkForUpdates:)
                    keyEquivalent:@""
                          atIndex:1];
    [check_for_updates_item setTarget:[SUUpdater sharedUpdater]];
    [check_for_updates_item setEnabled:YES];

    self.check_for_updates_item = check_for_updates_item;

    // Set X11Controller as the delegate for the updater.
    [[SUUpdater sharedUpdater] setDelegate:self];
}

// Sent immediately before installing the specified update.
- (void)updater:(SUUpdater *)updater willInstallUpdate:(SUAppcastItem *)update
{
    //self.can_quit = YES;
}

#endif

- (void) launch_client:(NSString *)filename
{
    int child1, child2 = 0;
    int status;
    const char *newargv[4];
    char buf[128];
    char *s;
    int stdout_pipe[2];
    int stderr_pipe[2];

    NSUserDefaults * const defaults = NSUserDefaults.xquartzDefaults;
    NSString * const shell = [defaults stringForKey:XQuartzPrefKeyLoginShell];

    newargv[0] = shell.fileSystemRepresentation;
    newargv[1] = "-c";
    newargv[2] = filename.fileSystemRepresentation;
    newargv[3] = NULL;

    s = getenv("DISPLAY");
    if (s == NULL || s[0] == 0) {
        snprintf(buf, sizeof(buf), ":%s", display);
        setenv("DISPLAY", buf, TRUE);
    }

    if (&asl_log_descriptor) {
        char *asl_sender;
        aslmsg amsg = asl_new(ASL_TYPE_MSG);
        assert(amsg);

        asprintf(&asl_sender, "%s.%s", bundle_id_prefix, newargv[2]);
        assert(asl_sender);
        for(s = asl_sender + strlen(bundle_id_prefix) + 1; *s; s++) {
            if(! ((*s >= 'a' && *s <= 'z') ||
                  (*s >= 'A' && *s <= 'Z') ||
                  (*s >= '0' && *s <= '9'))) {
                *s = '_';
            }
        }

        (void)asl_set(amsg, ASL_KEY_SENDER, asl_sender);
        free(asl_sender);

        assert(0 == pipe(stdout_pipe));
        fcntl(stdout_pipe[0], F_SETFD, FD_CLOEXEC);
        fcntl(stdout_pipe[0], F_SETFL, O_NONBLOCK);

        assert(0 == pipe(stderr_pipe));
        fcntl(stderr_pipe[0], F_SETFD, FD_CLOEXEC);
        fcntl(stderr_pipe[0], F_SETFL, O_NONBLOCK);

        asl_log_descriptor(aslc, amsg, ASL_LEVEL_INFO, stdout_pipe[0], ASL_LOG_DESCRIPTOR_READ);
        asl_log_descriptor(aslc, amsg, ASL_LEVEL_NOTICE, stderr_pipe[0], ASL_LOG_DESCRIPTOR_READ);

        asl_free(amsg);
    }

    /* Do the fork-twice trick to avoid having to reap zombies */
    child1 = fork();
    switch (child1) {
    case -1:                                    /* error */
        break;

    case 0:                                     /* child1 */
        child2 = fork();

        switch (child2) {
            int max_files, i;

        case -1:                                    /* error */
            _exit(1);

        case 0:                                     /* child2 */
            if (&asl_log_descriptor) {
                /* Replace our stdout/stderr */
                dup2(stdout_pipe[1], STDOUT_FILENO);
                dup2(stderr_pipe[1], STDERR_FILENO);
            }

            /* close all open files except for standard streams */
            max_files = sysconf(_SC_OPEN_MAX);
            for (i = 3; i < max_files; i++)
                close(i);

            /* ensure stdin is on /dev/null */
            close(0);
            open("/dev/null", O_RDONLY);

            execvp(newargv[0], (char * *const)newargv);
            _exit(2);

        default:                                    /* parent (child1) */
            _exit(0);
        }
        break;

    default:                                    /* parent */
        waitpid(child1, &status, 0);
    }

    if (&asl_log_descriptor) {
        /* Close the write ends of the pipe */
        close(stdout_pipe[1]);
        close(stderr_pipe[1]);
    }
}

- (void) app_selected:sender
{
    int tag;
    NSString *item;
    NSArray <NSArray <NSString *> *> * const apps = self.apps;

    tag = [sender tag] - 1;
    if (apps == nil || tag < 0 || tag >= [apps count])
        return;

    item = [[apps objectAtIndex:tag] objectAtIndex:1];

    [self launch_client:item];
}

- (IBAction) apps_table_show:sender
{
    NSArray *columns;
    NSTableView * const apps_table = self.apps_table;

    NSMutableArray <NSMutableArray <NSString *> *> * const table_apps = [[NSMutableArray alloc] initWithCapacity:1];
    self.table_apps = table_apps;

    NSArray <NSArray <NSString *> *> * const apps = self.apps;
    if (apps != nil) {
        for (NSArray <NSString *> * row in apps) {
            [table_apps addObject:row.mutableCopy];
        }
    }

    columns = [apps_table tableColumns];
    [[columns objectAtIndex:0] setIdentifier:@"0"];
    [[columns objectAtIndex:1] setIdentifier:@"1"];
    [[columns objectAtIndex:2] setIdentifier:@"2"];

    [apps_table setDataSource:self];
    [apps_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0]
     byExtendingSelection:NO];

    [[apps_table window] makeKeyAndOrderFront:sender];
    [apps_table reloadData];
}

- (IBAction) apps_table_done:sender
{
    NSMutableArray <NSMutableArray <NSString *> *> * const table_apps = self.table_apps;
    NSTableView * const apps_table = self.apps_table;
    [apps_table deselectAll:sender];    /* flush edits? */

    [self remove_apps_menu];
    [self install_apps_menu:table_apps];

    NSUserDefaults * const defaults = NSUserDefaults.xquartzDefaults;
    [defaults setObject:table_apps forKey:XQuartzPrefKeyAppsMenu];

    [[apps_table window] orderOut:sender];

    self.table_apps = nil;
}

- (IBAction) apps_table_new:sender
{
    NSMutableArray *item;
    NSMutableArray <NSMutableArray <NSString *> *> * const table_apps = self.table_apps;
    NSTableView * const apps_table = self.apps_table;

    int row = [apps_table selectedRow], i;

    if (row < 0) row = 0;
    else row = row + 1;

    i = row;
    if (i > [table_apps count])
        return;                         /* avoid exceptions */

    [apps_table deselectAll:sender];

    item = [[NSMutableArray alloc] initWithCapacity:3];
    [item addObject:@""];
    [item addObject:@""];
    [item addObject:@""];

    [table_apps insertObject:item atIndex:i];

    [apps_table reloadData];
    [apps_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row]
     byExtendingSelection:NO];
}

- (IBAction) apps_table_duplicate:sender
{
    NSMutableArray <NSMutableArray <NSString *> *> * const table_apps = self.table_apps;
    NSTableView * const apps_table = self.apps_table;
    int row = [apps_table selectedRow], i;
    NSMutableArray <NSString *> *item;

    if (row < 0) {
        [self apps_table_new:sender];
        return;
    }

    i = row;
    if (i > [table_apps count] - 1) return;                             /* avoid exceptions */

    [apps_table deselectAll:sender];

    item = [[table_apps objectAtIndex:i] mutableCopy];
    [table_apps insertObject:item atIndex:i];

    [apps_table reloadData];
    [apps_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row +
                                  1] byExtendingSelection:NO];
}

- (IBAction) apps_table_delete:sender
{
    NSMutableArray <NSMutableArray <NSString *> *> * const table_apps = self.table_apps;
    NSTableView * const apps_table = self.apps_table;
    int row = [apps_table selectedRow];

    if (row >= 0) {
        int i = row;

        if (i > [table_apps count] - 1) return;                 /* avoid exceptions */

        [apps_table deselectAll:sender];

        [table_apps removeObjectAtIndex:i];
    }

    [apps_table reloadData];

    row = MIN(row, [table_apps count] - 1);
    if (row >= 0)
        [apps_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row]
         byExtendingSelection:NO];
}

- (NSInteger) numberOfRowsInTableView:(NSTableView *)tableView
{
    NSMutableArray <NSMutableArray <NSString *> *> * const table_apps = self.table_apps;
    if (table_apps == nil) return 0;

    return [table_apps count];
}

- (id)             tableView:(NSTableView *)tableView
   objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row
{
    NSMutableArray <NSMutableArray <NSString *> *> * const table_apps = self.table_apps;
    NSArray *item;
    int col;

    if (table_apps == nil) return nil;

    col = [[tableColumn identifier] intValue];

    item = [table_apps objectAtIndex:row];
    if ([item count] > col)
        return [item objectAtIndex:col];
    else
        return @"";
}

- (void) tableView:(NSTableView *)tableView setObjectValue:(id)object
    forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row
{
    NSMutableArray <NSMutableArray <NSString *> *> * const table_apps = self.table_apps;
    NSMutableArray <NSString *> *item;
    int col;

    if (table_apps == nil) return;

    col = [[tableColumn identifier] intValue];

    item = [table_apps objectAtIndex:row];
    [item replaceObjectAtIndex:col withObject:object];
}

- (void) hide_window:sender
{
    if ([X11App x_active])
        DarwinSendDDXEvent(kXquartzControllerNotify, 1, AppleWMHideWindow);
    else
        NSBeep();                       /* FIXME: something here */
}

- (IBAction)arrangeInFront:sender
{
    DarwinSendDDXEvent(kXquartzControllerNotify, 1, AppleWMBringAllToFront);
}

- (IBAction)performClose:sender
{
    if ([X11App x_active])
        DarwinSendDDXEvent(kXquartzControllerNotify, 1, AppleWMCloseWindow);
    else
        [[NSApp keyWindow] performClose:sender];
}

- (IBAction)performMiniaturize:sender
{
    if ([X11App x_active])
        DarwinSendDDXEvent(kXquartzControllerNotify, 1, AppleWMMinimizeWindow);
    else
        [[NSApp keyWindow] performMiniaturize:sender];
}

- (IBAction)performZoom:sender
{
    if ([X11App x_active])
        DarwinSendDDXEvent(kXquartzControllerNotify, 1, AppleWMZoomWindow);
    else
        [[NSApp keyWindow] performZoom:sender];
}

- (IBAction) next_window:sender
{
    DarwinSendDDXEvent(kXquartzControllerNotify, 1, AppleWMNextWindow);
}

- (IBAction) previous_window:sender
{
    DarwinSendDDXEvent(kXquartzControllerNotify, 1, AppleWMPreviousWindow);
}

- (IBAction) enable_fullscreen_changed:sender
{
    XQuartzRootlessDefault = !self.enable_fullscreen.state;

    [self.enable_fullscreen_menu setEnabled:!XQuartzRootlessDefault];
    [self.enable_fullscreen_menu_text setTextColor:XQuartzRootlessDefault ? NSColor.disabledControlTextColor : NSColor.controlTextColor];

    DarwinSendDDXEvent(kXquartzSetRootless, 1, XQuartzRootlessDefault);

    NSUserDefaults * const defaults = NSUserDefaults.xquartzDefaults;
    [defaults setBool:XQuartzRootlessDefault forKey:XQuartzPrefKeyRootless];
}

- (IBAction) toggleFullScreen:sender
{
    DarwinSendDDXEvent(kXquartzToggleFullscreen, 0);
}

- (IBAction)prefs_changed:sender
{
    if (!sender)
        return;

    NSUserDefaults * const defaults = NSUserDefaults.xquartzDefaults;

    if (sender == self.fake_buttons) {
        darwinFakeButtons = !!self.fake_buttons.state;
        [defaults setBool:darwinFakeButtons forKey:XQuartzPrefKeyFakeButtons];
    } else if (sender == self.enable_keyequivs) {
        XQuartzEnableKeyEquivalents = !!self.enable_keyequivs.state;
        [defaults setBool:XQuartzEnableKeyEquivalents forKey:XQuartzPrefKeyKeyEquivs];
    } else if (sender == self.sync_keymap) {
        darwinSyncKeymap = !!self.sync_keymap.state;
        [defaults setBool:darwinSyncKeymap forKey:XQuartzPrefKeySyncKeymap];
    } else if (sender == self.enable_fullscreen_menu) {
        XQuartzFullscreenMenu = !!self.enable_fullscreen_menu.state;
        [defaults setBool:XQuartzFullscreenMenu forKey:XQuartzPrefKeyFullscreenMenu];
    } else if (sender == self.option_sends_alt) {
        BOOL prev_opt_sends_alt = XQuartzOptionSendsAlt;

        XQuartzOptionSendsAlt = !!self.option_sends_alt.state;
        [defaults setBool:XQuartzOptionSendsAlt forKey:XQuartzPrefKeyOptionSendsAlt];

        if (prev_opt_sends_alt != XQuartzOptionSendsAlt)
            QuartsResyncKeymap(TRUE);
    } else if (sender == self.click_through) {
        [defaults setBool:!!self.click_through.state forKey:XQuartzPrefKeyClickThrough];
    } else if (sender == self.focus_follows_mouse) {
        [defaults setBool:!!self.focus_follows_mouse.state forKey:XQuartzPrefKeyFocusFollowsMouse];
    } else if (sender == self.focus_on_new_window) {
        [defaults setBool:!!self.focus_on_new_window.state forKey:XQuartzPrefKeyFocusOnNewWindow];
    } else if (sender == self.enable_auth) {
        [defaults setBool:!self.enable_auth.state forKey:XQuartzPrefKeyNoAuth];
    } else if (sender == self.enable_tcp) {
        [defaults setBool:!self.enable_tcp.state forKey:XQuartzPrefKeyNoTCP];
    } else if (sender == self.depth) {
        [defaults setInteger:self.depth.selectedTag forKey:XQuartzPrefKeyDepth];
    } else if (sender == self.sync_pasteboard) {
        BOOL pbproxy_active = self.sync_pasteboard.intValue;
        [defaults setBool:pbproxy_active forKey:XQuartzPrefKeySyncPasteboard];

        [self.sync_pasteboard_to_clipboard setEnabled:pbproxy_active];
        [self.sync_pasteboard_to_primary setEnabled:pbproxy_active];
        [self.sync_clipboard_to_pasteboard setEnabled:pbproxy_active];
        [self.sync_primary_immediately setEnabled:pbproxy_active];

        // setEnabled doesn't do this...
        [self.sync_text1 setTextColor:pbproxy_active ? NSColor.controlTextColor : NSColor.disabledControlTextColor];
        [self.sync_text2 setTextColor:pbproxy_active ? NSColor.controlTextColor : NSColor.disabledControlTextColor];
    } else if (sender == self.sync_pasteboard_to_clipboard) {
        [defaults setBool:!!self.sync_pasteboard_to_clipboard.state forKey:XQuartzPrefKeySyncPasteboardToClipboard];
    } else if (sender == self.sync_pasteboard_to_primary) {
        [defaults setBool:!!self.sync_pasteboard_to_primary.state forKey:XQuartzPrefKeySyncPasteboardToPrimary];
    } else if (sender == self.sync_clipboard_to_pasteboard) {
        [defaults setBool:!!self.sync_clipboard_to_pasteboard.state forKey:XQuartzPrefKeySyncClipboardToPasteBoard];
    } else if (sender == self.sync_primary_immediately) {
        [defaults setBool:!!self.sync_primary_immediately.state forKey:XQuartzPrefKeySyncPrimaryOnSelect];
    } else if (sender == self.scroll_in_device_direction) {
        XQuartzScrollInDeviceDirection = !!self.scroll_in_device_direction.state;
        [defaults setBool:XQuartzScrollInDeviceDirection forKey:XQuartzPrefKeyScrollInDeviceDirection];
    }

    DarwinSendDDXEvent(kXquartzReloadPreferences, 0);
}

- (IBAction) showPreferencesWindow:sender
{
    NSUserDefaults * const defaults = NSUserDefaults.xquartzDefaults;

    BOOL pbproxy_active = [defaults boolForKey:XQuartzPrefKeySyncPasteboard];

    [self.scroll_in_device_direction setIntValue:XQuartzScrollInDeviceDirection];

    [self.fake_buttons setIntValue:darwinFakeButtons];
    [self.enable_keyequivs setIntValue:XQuartzEnableKeyEquivalents];
    [self.sync_keymap setIntValue:darwinSyncKeymap];
    [self.option_sends_alt setIntValue:XQuartzOptionSendsAlt];
    [self.click_through setIntValue:[defaults boolForKey:XQuartzPrefKeyClickThrough]];
    [self.focus_follows_mouse setIntValue:[defaults boolForKey:XQuartzPrefKeyFocusFollowsMouse]];
    [self.focus_on_new_window setIntValue:[defaults boolForKey:XQuartzPrefKeyFocusOnNewWindow]];

    [self.enable_auth setIntValue:![defaults boolForKey:XQuartzPrefKeyNoAuth]];
    [self.enable_tcp setIntValue:![defaults boolForKey:XQuartzPrefKeyNoTCP]];

    /* Show From Display if the stored depth is not a valid choice. */
    NSInteger depthIndex = [self.depth indexOfItemWithTag:[defaults integerForKey:XQuartzPrefKeyDepth]];
    if (depthIndex == -1) {
        depthIndex = [self.depth indexOfItemWithTag:-1];
    }
    [self.depth selectItemAtIndex:depthIndex];

    [self.sync_pasteboard setIntValue:pbproxy_active];
    [self.sync_pasteboard_to_clipboard setIntValue:[defaults boolForKey:XQuartzPrefKeySyncPasteboardToClipboard]];
    [self.sync_pasteboard_to_primary setIntValue:[defaults boolForKey:XQuartzPrefKeySyncPasteboardToPrimary]];
    [self.sync_clipboard_to_pasteboard setIntValue:[defaults boolForKey:XQuartzPrefKeySyncClipboardToPasteBoard]];
    [self.sync_primary_immediately setIntValue:[defaults boolForKey:XQuartzPrefKeySyncPrimaryOnSelect]];

    [self.sync_pasteboard_to_clipboard setEnabled:pbproxy_active];
    [self.sync_pasteboard_to_primary setEnabled:pbproxy_active];
    [self.sync_clipboard_to_pasteboard setEnabled:pbproxy_active];
    [self.sync_primary_immediately setEnabled:pbproxy_active];

    // setEnabled doesn't do this...
    [self.sync_text1 setTextColor:pbproxy_active ? NSColor.controlTextColor : NSColor.disabledControlTextColor];
    [self.sync_text2 setTextColor:pbproxy_active ? NSColor.controlTextColor : NSColor.disabledControlTextColor];

    [self.enable_fullscreen setIntValue:!XQuartzRootlessDefault];
    [self.enable_fullscreen_menu setIntValue:XQuartzFullscreenMenu];
    [self.enable_fullscreen_menu setEnabled:!XQuartzRootlessDefault];
    [self.enable_fullscreen_menu_text setTextColor:XQuartzRootlessDefault ? NSColor.disabledControlTextColor : NSColor.controlTextColor];

    [self.prefs_panel makeKeyAndOrderFront:sender];
}

- (IBAction) quit:sender
{
    DarwinSendDDXEvent(kXquartzQuit, 0);
}

- (IBAction) showHelp:sender
{
    AHLookupAnchor(CFSTR("com.apple.machelp"), CFSTR("mchlp2276"));
}

- (OSX_BOOL) validateMenuItem:(NSMenuItem *)item
{
    NSMenu *menu = [item menu];
    NSMenu * const dock_menu = X11App.dockMenu;

    if (item == self.toggle_fullscreen_item)
        return !XQuartzIsRootless;
    else if (menu == [X11App windowsMenu] || menu == dock_menu
             || (menu == [self.x11_about_item menu] && [item tag] == 42))
        return (AppleWMSelectedEvents() & AppleWMControllerNotifyMask) != 0;
    else
        return TRUE;
}

- (void) applicationDidHide:(NSNotification *)notify
{
    DarwinSendDDXEvent(kXquartzControllerNotify, 1, AppleWMHideAll);

    /* Toggle off fullscreen mode to leave our non-default video
     * mode and hide our guard window.
     */
    if (!XQuartzIsRootless && XQuartzFullscreenVisible) {
        DarwinSendDDXEvent(kXquartzToggleFullscreen, 0);
    }
}

- (void) applicationDidUnhide:(NSNotification *)notify
{
    DarwinSendDDXEvent(kXquartzControllerNotify, 1, AppleWMShowAll);
}

/* AppKit restores a minimized window on reopen only for its own windows. quartz-wm manages the X11 windows, so
 * it decides whether to restore one.  Send the event over to quartz-wm.
 */
- (OSX_BOOL) applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(OSX_BOOL)flag
{
    if ((AppleWMSelectedEvents() & AppleWMControllerNotifyMask) == 0)
        return YES;

    DarwinSendDDXEvent(kXquartzControllerNotify, 1, AppleWMReopenApplication);
    return NO;
}

- (NSApplicationTerminateReply) applicationShouldTerminate:sender
{
    NSString *msg;
    NSString *title;

    NSUserDefaults * const defaults = NSUserDefaults.xquartzDefaults;

    if (self.can_quit || [defaults boolForKey:XQuartzPrefKeyNoQuitAlert]) {
        return NSTerminateNow;
    }

    /* Make sure we're frontmost. */
    [NSApp activateIgnoringOtherApps:YES];

    title = NSLocalizedString(@"Do you really want to quit X11?",
                              @"Dialog title when quitting");
    msg = NSLocalizedString(
        @"Any open X11 applications will stop immediately, and you will lose any unsaved changes.",
        @"Dialog when quitting");

    /* FIXME: safe to run the alert in here? Or should we return Later
     *        and then run the alert on a timer? It seems to work here, so..
     */

    NSInteger result = NSRunAlertPanel(title, @"%@", NSLocalizedString(@"Quit", @""),
                                       NSLocalizedString(@"Cancel", @""), nil, msg);
    return (result == NSAlertDefaultReturn) ? NSTerminateNow : NSTerminateCancel;
}

- (void) applicationWillTerminate:(NSNotification *)aNotification _X_NORETURN
{
    /* shutdown the X server, it will exit () for us. */
    DarwinSendDDXEvent(kXquartzQuit, 0);

    /* In case it doesn't, exit anyway after 5s. */
    [NSThread sleepForTimeInterval:5.0];

    exit(1);
}

- (void) server_ready
{
    self.finished_launching = YES;

    /* check_xinitrc() must be done after QuartzInitServer because it can result in
     * an mieqEnqueue() - <rdar://problem/6300249>
     */
    check_xinitrc();

    /* start the pbproxy thread */
    create_thread(xpbproxy_x_thread, NULL);

    /* launch any apps that were queued before the x11 thread started */
	for (NSString *filename in self.pending_apps)
        [self launch_client:filename];

    self.pending_apps = nil;
}

- (OSX_BOOL) application:(NSApplication *)app openFile:(NSString *)filename
{
    const char *name = [filename UTF8String];

    if (self.finished_launching)
        [self launch_client:filename];
    else if (name[0] != ':') {          /* ignore display names */
        if (!self.pending_apps)
            self.pending_apps = [NSMutableArray array];
        [self.pending_apps addObject:filename];
    }

    /* FIXME: report failures. */
    return YES;
}

- (void) readDefaults
{
    NSUserDefaults * const defaults = NSUserDefaults.xquartzDefaults;

    XQuartzRootlessDefault = [defaults boolForKey:XQuartzPrefKeyRootless];
    XQuartzFullscreenMenu = [defaults boolForKey:XQuartzPrefKeyFullscreenMenu];
    XQuartzFullscreenDisableHotkeys = ![defaults boolForKey:XQuartzPrefKeyFullscreenHotkeys];

    darwinFakeButtons = [defaults boolForKey:XQuartzPrefKeyFakeButtons];
    XQuartzOptionSendsAlt = [defaults boolForKey:XQuartzPrefKeyOptionSendsAlt];

    if (darwinFakeButtons) {
        NSString * const fake2 = [defaults stringForKey:XQuartzPrefKeyFakeButton2];
        if (fake2) {
            darwinFakeMouse2Mask = DarwinParseModifierList(fake2.UTF8String, TRUE);
        }

        NSString * const fake3 = [defaults stringForKey:XQuartzPrefKeyFakeButton3];
        if (fake3) {
            darwinFakeMouse3Mask = DarwinParseModifierList(fake3.UTF8String, TRUE);
        }
    }

    NSString * const appKitModifiers = [defaults stringForKey:XQuartzPrefKeyAppKitModifiers];
    if (appKitModifiers) {
        darwinAppKitModMask = DarwinParseModifierList(appKitModifiers.UTF8String, TRUE);
    }

    NSString * const windowItemModifiers = [defaults stringForKey:XQuartzPrefKeyWindowItemModifiers];
    if (windowItemModifiers) {
        windowItemModMask = DarwinParseModifierList(windowItemModifiers.UTF8String, FALSE);
    }

    XQuartzEnableKeyEquivalents = [defaults boolForKey:XQuartzPrefKeyKeyEquivs];

    darwinSyncKeymap = [defaults boolForKey:XQuartzPrefKeySyncKeymap];

    /* OS X 10.8 removed 15-bit backing stores, so depth 15 cannot work.
     * Use the registered default (From Display).
     */
    if ([defaults integerForKey:XQuartzPrefKeyDepth] == 15) {
        [defaults removeObjectForKey:XQuartzPrefKeyDepth];
    }

    darwinDesiredDepth = [defaults integerForKey:XQuartzPrefKeyDepth];

    noTestExtensions = ![defaults boolForKey:XQuartzPrefKeyTESTExtension];
    noRenderExtension = ![defaults boolForKey:XQuartzPrefKeyRENDERExtension];

    XQuartzScrollInDeviceDirection = [defaults boolForKey:XQuartzPrefKeyScrollInDeviceDirection];
}

- (void) checkXinitrc
{
    char *tem, buf[1024];
    NSString *msg;
    NSUserDefaults * const defaults = NSUserDefaults.xquartzDefaults;

    if ([defaults boolForKey:XQuartzPrefKeyDoneXinitCheck])
        return;

    tem = getenv("HOME");
    if (tem == NULL) goto done;

    snprintf(buf, sizeof(buf), "%s/.xinitrc", tem);
    if (access(buf, F_OK) != 0)
        goto done;

    msg =
        NSLocalizedString(
            @"You have an existing ~/.xinitrc file.\n\n\
                             Windows displayed by X11 applications may not have titlebars, or may look \
                             different to windows displayed by native applications.\n\n\
                             Would you like to move aside the existing file and use the standard X11 \
                             environment the next time you start X11?"                                                                                                                                                                                                                                                                                                                                                                  ,
            @"Startup xinitrc dialog");

    if (NSAlertDefaultReturn ==
        NSRunAlertPanel(nil, @"%@", NSLocalizedString(@"Yes", @""),
                        NSLocalizedString(@"No", @""), nil, msg)) {
        char buf2[1024];
        int i = -1;

        snprintf(buf2, sizeof(buf2), "%s.old", buf);

        for (i = 1; access(buf2, F_OK) == 0; i++)
            snprintf(buf2, sizeof(buf2), "%s.old.%d", buf, i);

        rename(buf, buf2);
    }

done:
    [defaults setBool:YES forKey:XQuartzPrefKeyDoneXinitCheck];
}

/*
 * Set aquaMenuBarHeight to the height of the menu bar on the primary screen.  The height is 0 when the menu bar
 * auto-hides.  NSMenu.menuBarHeight reports the height of a visible bar even when the bar is hidden, so measure the
 * top inset of the visibleFrame instead.  The measurement is valid only while we do not hide the bar ourselves.
 * Call this on the main thread.  If notify is true and the height changed, tell the server thread.
 */
- (void) refreshMenuBarHeight:(OSX_BOOL)notify
{
    NSScreen * const primaryScreen = NSScreen.screens.firstObject;
    SystemUIMode mode;

    GetSystemUIMode(&mode, NULL);
    if (!primaryScreen || mode != kUIModeNormal)
        return;

    const int height = MAX(0, lround(NSHeight(primaryScreen.frame) - NSMaxY(primaryScreen.visibleFrame)));
    if (height == aquaMenuBarHeight)
        return;

    aquaMenuBarHeight = height;
    if (notify)
        DarwinSendDDXEvent(kXquartzDisplayChanged, 0);
}

- (void) setMenuBarVisible:(OSX_BOOL)visible
{
    /* Also shows/hides the dock */
    if (visible)
        SetSystemUIMode(kUIModeNormal, 0);
    else
        SetSystemUIMode(kUIModeAllHidden,
                        XQuartzFullscreenMenu ? kUIOptionAutoShowMenuBar : 0);                   // kUIModeAllSuppressed or kUIOptionAutoShowMenuBar can be used to allow "mouse-activation"

    [self refreshMenuBarHeight:YES];
}

- (void) applicationDidChangeScreenParameters:(NSNotification *)notification
{
    /* Update aquaMenuBarHeight before notifying the server thread if the user toggled auto-hide. */
    [self refreshMenuBarHeight:NO];

    /* Xplugin's XP_EVENT_DISPLAY_CHANGED covers changes to the display
     * configuration itself. Showing, hiding, moving or resizing the dock
     * never reaches the server, and therefore never reaches the window
     * manager -- which needs it to keep _NET_WORKAREA and window zooming
     * honest.  AppKit does tell us, so forward it down the same path a
     * display change takes.
     *
     * This has to happen here rather than in quartz-wm: xp_init() with
     * XP_DOCK_SUPPORT, which quartz-wm needs for minimize and restore,
     * leaves that process with no screen parameter notifications at all and
     * a permanently stale [NSScreen visibleFrame].
     */
    DarwinSendDDXEvent(kXquartzDisplayChanged, 0);
}

/* This is a special method in that it is run from the *SERVER* thread and
 * not the AppKit thread.  We want to block entering a screen-capturing RandR
 * mode until we notify the user about how to get out if the X11 client crashes.
 */
- (OSX_BOOL) canEnterRandR
{
    NSString *title, *msg;
    NSUserDefaults * const defaults = NSUserDefaults.xquartzDefaults;

    if ([defaults boolForKey:XQuartzPrefKeyNoRANDRAlert] ||
        XQuartzShieldingWindowLevel != 0)
        return YES;

    title = NSLocalizedString(@"Enter RandR mode?",
                              @"Dialog title when switching to RandR");
    msg = NSLocalizedString(
        @"An application has requested X11 to change the resolution of your display.  X11 will restore the display to its previous state when the requesting application requests to return to the previous state.  Alternatively, you can use the ⌥⌘A key sequence to force X11 to return to the previous state.",
        @"Dialog when switching to RandR");

    if (!XQuartzIsRootless)
        QuartzShowFullscreen(FALSE);

    NSInteger __block alert_result;
    dispatch_sync(dispatch_get_main_queue(), ^{
        alert_result = NSRunAlertPanel(title, @"%@",
                                       NSLocalizedString(@"Allow", @""),
                                       NSLocalizedString(@"Cancel", @""),
                                       NSLocalizedString(@"Always Allow", @""), msg);
    });

    switch (alert_result) {
    case NSAlertOtherReturn:
        [defaults setBool:YES forKey:XQuartzPrefKeyNoRANDRAlert];

    case NSAlertDefaultReturn:
        return YES;

    default:
        return NO;
    }
}

#pragma mark Force quit offer

/* The alert expires, so an alert that nobody answers cannot hold the one alert slot. */
#define FORCE_QUIT_TIMEOUT 300.0

/* The first limit counts composed characters. The second limit counts UTF-16 units, so combining marks cannot make the
 * title long.
 */
#define FORCE_QUIT_TITLE_MAX 100
#define FORCE_QUIT_TITLE_MAX_UNITS 300

/* Return YES if C is a control or bidirectional formatting character. */
static OSX_BOOL
force_quit_filtered_char(unichar c)
{
    if (c <= 0x001f || (c >= 0x007f && c <= 0x009f))
        return YES;
    if (c == 0x061c || c == 0x200e || c == 0x200f)
        return YES;
    if ((c >= 0x202a && c <= 0x202e) || (c >= 0x2066 && c <= 0x2069))
        return YES;
    return NO;
}

/* The client controls the title. Keep it short, on one line, and without characters that reorder the text. */
static NSString *
force_quit_title(NSString *title)
{
    NSMutableString *out = [NSMutableString string];
    NSUInteger i = 0, len = [title length], n = 0;

    while (i < len) {
        NSRange r = [title rangeOfComposedCharacterSequenceAtIndex:i];
        unichar c = [title characterAtIndex:r.location];
        OSX_BOOL filtered = NO;
        NSUInteger j;

        i = NSMaxRange(r);

        if (n == FORCE_QUIT_TITLE_MAX || [out length] + r.length > FORCE_QUIT_TITLE_MAX_UNITS) {
            [out appendString:@"…"];
            break;
        }

        if (r.length == 1 && (c == '\n' || c == '\r' || c == '\t' || c == 0x2028 || c == 0x2029)) {
            [out appendString:@" "];
            n++;
            continue;
        }

        for (j = r.location; j < NSMaxRange(r); j++) {
            unichar u = [title characterAtIndex:j];

            if (u == '\n' || u == '\r' || u == '\t' || u == 0x2028 || u == 0x2029 || force_quit_filtered_char(u)) {
                filtered = YES;
                break;
            }
        }
        if (filtered)
            continue;

        [out appendString:[title substringWithRange:r]];
        n++;
    }

    return [out stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

- (void) noteForceQuitPointerEventForWindow:(NSWindow *)window
{
    self.forceQuitXWasActive = self.forceQuitAlert != nil &&
                               window == self.forceQuitAlert.window;
}

/* KIND is the event kind to send, or -1 for no event. */
- (void) endForceQuit:(int)kind
{
    /* The property holds the only reference. Autoreleasing keeps the alert and its button alive until the click
     * that called this method ends.
     */
    NSAlert * __autoreleasing alert = self.forceQuitAlert;
    unsigned long xid = self.forceQuitWindow;

    if (alert == nil)
        return;

    [alert.window orderOut:nil];
    self.forceQuitAlert = nil;

    /* A click on the alert took the keyboard from the X11 windows. Give it back if nothing else took it since. */
    if (self.forceQuitXWasActive && !X11App.x_active && X11App.isActive && X11App.keyWindow == nil)
        [X11App activateX:YES];

    if (kind >= 0)
        DarwinSendDDXEvent(kXquartzControllerNotify, 2, kind, (uint32_t)xid);
}

- (void) forceQuitButtonClicked:(NSButton *)sender
{
    NSAlert *alert = self.forceQuitAlert;

    /* A button of an alert that ended while the mouse was still down must not answer the next alert. */
    if (alert == nil || ![alert.buttons containsObject:sender])
        return;
    [self endForceQuit:sender == [alert.buttons objectAtIndex:1] ? AppleWMForceQuitAccepted
                                                                 : AppleWMForceQuitDeclined];
}

- (void) offerForceQuitForWindow:(unsigned long)xid flags:(unsigned int)flags title:(NSString *)rawTitle owner:(int)owner
{
    NSString *title, *header, *message;
    NSAlert *alert;
    NSButton *button;
    NSUInteger generation;

    /* The window manager has no alert to wait for, so it learns at once that this offer ends. */
    if (self.forceQuitAlert != nil) {
        DarwinSendDDXEvent(kXquartzControllerNotify, 2, AppleWMForceQuitDeclined, (uint32_t)xid);
        return;
    }

    title = force_quit_title(rawTitle != nil ? rawTitle : @"");
    if ([title length] > 0)
        header = [NSString
            stringWithFormat:NSLocalizedString(@"“%@” is not responding.", @"Force quit alert title"), title];
    else
        header = NSLocalizedString(@"An X11 application is not responding.", @"Force quit alert title");

    if (flags & AppleWMForceQuitLocal)
        message = [NSString stringWithFormat:NSLocalizedString(
                                @"If you force it to quit, X11 closes all of its windows at once. You lose any unsaved "
                                @"changes. If it does not quit in %d seconds, X11 stops it.",
                                @"Force quit alert message"),
                            AppleWMForceQuitTermGrace];
    else
        message = NSLocalizedString(
            @"If you force it to quit, X11 disconnects the application and closes all of its windows. You lose any "
            @"unsaved changes.",
            @"Force quit alert message");

    alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = header;
    alert.informativeText = message;
    [alert addButtonWithTitle:NSLocalizedString(@"Wait", @"Force quit alert button")];
    [alert addButtonWithTitle:NSLocalizedString(@"Force Quit", @"Force quit alert button")];

    /* Without runModal, the buttons need their own action. */
    for (button in alert.buttons) {
        button.target = self;
        button.action = @selector(forceQuitButtonClicked:);
    }

    self.forceQuitAlert = alert;
    self.forceQuitWindow = xid;
    self.forceQuitOwner = owner;
    self.forceQuitXWasActive = NO;
    generation = ++self.forceQuitGeneration;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(FORCE_QUIT_TIMEOUT * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (self.forceQuitAlert != nil && self.forceQuitGeneration == generation)
            [self endForceQuit:AppleWMForceQuitDeclined];
    });

    /* The alert must show above every X11 window, in every Space, and must not take the keyboard from the window the
     * user types in. Rooted X11 windows sit at levels up to 23 unless RandR captures the display.
     */
    [alert layout];
    alert.window.level = XQuartzIsRootless ? NSModalPanelWindowLevel
                                           : MAX(NSMainMenuWindowLevel + 1, XQuartzShieldingWindowLevel + 2);
    alert.window.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace |
                                      NSWindowCollectionBehaviorFullScreenAuxiliary;
    if ([alert.window isKindOfClass:[NSPanel class]]) {
        NSPanel *panel = (NSPanel *)alert.window;

        panel.becomesKeyOnlyIfNeeded = YES;
    }
    [alert.window center];
    [alert.window orderFrontRegardless];
}

- (void) cancelForceQuitForWindow:(unsigned long)xid owner:(int)owner
{
    /* Only the client of the offer can close the alert. */
    if (self.forceQuitAlert == nil || owner != self.forceQuitOwner || (xid != 0 && xid != self.forceQuitWindow))
        return;
    [self endForceQuit:-1];
}

@end

static void *
xpbproxy_x_thread(void *args)
{
    xpbproxy_run();

    ErrorF("xpbproxy thread is terminating unexpectedly.\n");
    return NULL;
}

static void
check_xinitrc(void)
{
    char *tem, buf[1024];
    NSString *msg;
    NSUserDefaults * const defaults = NSUserDefaults.xquartzDefaults;

    if ([defaults boolForKey:XQuartzPrefKeyDoneXinitCheck])
        return;

    tem = getenv("HOME");
	if (tem == NULL)
		return;

    snprintf(buf, sizeof(buf), "%s/.xinitrc", tem);
	if (access(buf, F_OK) == 0){
        msg =
            NSLocalizedString(
                @"You have an existing ~/.xinitrc file.\n\n\
                                 Windows displayed by X11 applications may not have titlebars, or may look \
                                 different to windows displayed by native applications.\n\n\
                                 Would you like to move aside the existing file and use the standard X11 \
                                 environment the next time you start X11?"                                                                                                                                                                                                                                                                                                                                                                  ,
                @"Startup xinitrc dialog");

        if (NSAlertDefaultReturn ==
            NSRunAlertPanel(nil, @"%@", NSLocalizedString(@"Yes", @""),
                            NSLocalizedString(@"No", @""), nil, msg)) {
            char buf2[1024];
            int i = -1;

            snprintf(buf2, sizeof(buf2), "%s.old", buf);

            for (i = 1; access(buf2, F_OK) == 0; i++)
                snprintf(buf2, sizeof(buf2), "%s.old.%d", buf, i);

            rename(buf, buf2);
        }
	}

    [defaults setBool:YES forKey:XQuartzPrefKeyDoneXinitCheck];
}
