//
//  NSUserDefaults+XQuartzDefaults.m
//  XQuartz
//
//  Created by Jeremy Huddleston Sequoia on 2021.02.19.
//  Copyright (c) 2021 Apple Inc. All rights reserved.
//

#import "NSUserDefaults+XQuartzDefaults.h"

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
@implementation NSUserDefaults (XQuartzDefaults)
#pragma clang diagnostic pop

+ (void)load {
    @autoreleasepool {
        NSUserDefaults * const defaults = NSUserDefaults.standardUserDefaults;
        [defaults addSuiteNamed:@"com.apple.dock"];

        NSString *defaultWindowItemModifiers = NSLocalizedString(@"window item modifiers", @"window item modifiers");
        if ([defaultWindowItemModifiers isEqualToString:@"window item modifiers"]) {
            defaultWindowItemModifiers = @"command";
        }

        [defaults registerDefaultsWithBlock:^(NSUserDefaults *defaultDefaults) {
            // Foreign-domain read-only fallbacks matching macOS behavior when unset (nil)
            [defaultDefaults setObject:@(YES) forKey:@"AppleSpacesSwitchOnActivate"];
            [defaultDefaults setObject:@(NO) forKey:@"workspaces"];

            // XQuartz properties whose default differs from NO / 0 / nil
            defaultDefaults.enable_key_equivalents = YES;
            defaultDefaults.depth = -1;
            defaultDefaults.window_item_modifiers = defaultWindowItemModifiers;
            defaultDefaults.rootless = YES;
            defaultDefaults.enable_render_extension = YES;
            defaultDefaults.login_shell = @"/bin/sh";
            defaultDefaults.wm_focus_on_new_window = YES;
            defaultDefaults.sync_pasteboard = YES;
            defaultDefaults.sync_pasteboard_to_clipboard = YES;
            defaultDefaults.sync_pasteboard_to_primary = YES;
            defaultDefaults.sync_clipboard_to_pasteboard = YES;
            defaultDefaults.sync_pasteboard_from_untrusted_clients = YES;
            defaultDefaults.drag_and_drop = YES;
        }];

        NSString * const plistPath = [@(XQUARTZ_DATA_DIR) stringByAppendingPathComponent:@"defaults.plist"];
        NSDictionary<NSString *, id> * const systemDefaults = [NSDictionary dictionaryWithContentsOfFile:plistPath];
        if (systemDefaults) {
            [defaults registerDefaults:systemDefaults];
        }
    }
}

+ (NSUserDefaults *)xquartzDefaults {
    return NSUserDefaults.standardUserDefaults;
}

@end
