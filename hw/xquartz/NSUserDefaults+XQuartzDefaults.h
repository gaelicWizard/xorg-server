//
//  NSUserDefaults+XQuartzDefaults.h
//  XQuartz
//
//  Created by Jeremy Huddleston Sequoia on 2021.02.19.
//  Copyright (c) 2021 Apple Inc. All rights reserved.
//

/*!
 * @header NSUserDefaults+XQuartzDefaults.h
 * @abstract Typed defaults registration and preference properties for XQuartz.
 */

#import "NSUserDefaults+TypedProperties.h"

NS_ASSUME_NONNULL_BEGIN

/*!
 * @category NSUserDefaults(XQuartzDefaults)
 * @abstract Registers XQuartz defaults (plus `com.apple.dock` in the search list) at load time and exposes typed
 * preference properties on `NSUserDefaults`.
 */
@interface NSUserDefaults (XQuartzDefaults)

/*! @abstract Alias for `NSUserDefaults.standardUserDefaults`. */
@property (class, nonatomic, readonly) NSUserDefaults *xquartzDefaults;

// .GlobalPreferences / com.apple.dock (read-only foreign domains)
@property (nonatomic, assign, readonly) BOOL AppleSpacesSwitchOnActivate;
@property (nonatomic, assign, readonly) BOOL workspaces;

// XQuartz preferences
@property (nonatomic, copy, nullable) NSArray *apps_menu;
@property (nonatomic, assign) BOOL enable_fake_buttons;
@property (nonatomic, copy, nullable) NSString *fake_button2;
@property (nonatomic, copy, nullable) NSString *fake_button3;
@property (nonatomic, assign) BOOL enable_key_equivalents;
@property (nonatomic, assign) BOOL fullscreen_hotkeys;
@property (nonatomic, assign) BOOL fullscreen_menu;
@property (nonatomic, assign) BOOL sync_keymap;
@property (nonatomic, assign) NSInteger depth;
@property (nonatomic, assign) BOOL no_auth;
@property (nonatomic, assign) BOOL nolisten_tcp;
@property (nonatomic, assign) BOOL done_xinit_check;
@property (nonatomic, assign) BOOL no_quit_alert;
@property (nonatomic, assign) BOOL no_randr_alert;
@property (nonatomic, assign) BOOL option_sends_alt;
@property (nonatomic, copy, nullable) NSString *appkit_modifiers;
@property (nonatomic, copy, nullable) NSString *window_item_modifiers;
@property (nonatomic, assign) BOOL rootless;
@property (nonatomic, assign) BOOL enable_render_extension;
@property (nonatomic, assign) BOOL enable_test_extensions;
@property (nonatomic, copy, nullable) NSString *login_shell;
@property (nonatomic, assign) BOOL wm_click_through;
@property (nonatomic, assign) BOOL wm_ffm;
@property (nonatomic, assign) BOOL wm_focus_on_new_window;
@property (nonatomic, assign) BOOL scroll_in_device_direction;
@property (nonatomic, assign) BOOL sync_pasteboard;
@property (nonatomic, assign) BOOL sync_pasteboard_to_clipboard;
@property (nonatomic, assign) BOOL sync_pasteboard_to_primary;
@property (nonatomic, assign) BOOL sync_clipboard_to_pasteboard;
@property (nonatomic, assign) BOOL sync_primary_on_select;
@property (nonatomic, assign) BOOL sync_pasteboard_concealed;
@property (nonatomic, assign) BOOL sync_pasteboard_from_untrusted_clients;
@property (nonatomic, assign) BOOL drag_and_drop;

@end

NS_ASSUME_NONNULL_END
