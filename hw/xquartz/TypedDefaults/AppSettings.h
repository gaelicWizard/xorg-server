//
//  XQuartzDefaults.h
//  Xquartz
//
//  Created by John on 12/10/26.
//


// AppSettings.h
#import "NSUserDefaults+TypedProperties.h"

// Declare your bound properties in this category (or any other category on NSUserDefaults!)
// Any property marked `readonly` is automatically treated as NSGlobalDomain-only:
// any override in the app domain is purged so reads always fall through to NSGlobalDomain.
@interface NSUserDefaults (AppPreferences)
@property (nonatomic, copy, nullable) NSString *username;
@property (nonatomic, assign) NSInteger launchCount;
@property (nonatomic, assign, getter=isDarkModeEnabled) BOOL darkModeEnabled;
@property (nonatomic, assign) double windowOpacity;

// Example readonly property backed strictly by NSGlobalDomain
@property (nonatomic, copy, nullable, readonly) NSString *AppleInterfaceStyle;
@end

=
