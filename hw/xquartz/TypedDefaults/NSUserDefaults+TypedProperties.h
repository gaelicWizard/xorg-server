//
//  NSUserDefaults+DynamicProperties.h
//  Xquartz
//
//  Created by John on 12/10/26.
//


#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Base category that provides the runtime machinery for dynamic NSUserDefaults properties
@interface NSUserDefaults (DynamicProperties)
@end

// Declare your bound properties in this category (or any other category on NSUserDefaults!)
@interface NSUserDefaults (AppPreferences)
@property (nonatomic, copy, nullable) NSString *username;
@property (nonatomic, assign) NSInteger launchCount;
@property (nonatomic, assign, getter=isDarkModeEnabled) BOOL darkModeEnabled;
@property (nonatomic, assign) double windowOpacity;
@end

NS_ASSUME_NONNULL_END
