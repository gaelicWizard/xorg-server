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

/// Convenience method to observe KVO changes for a property key using a block.
/// Returns an opaque observation token; keep a strong reference to it for as long as you want
/// to receive updates, or pass it to `-ud_removeObserver:` to stop observing early.
/// Deallocating the returned token automatically unregisters the observer.
- (id)ud_observeKey:(NSString *)key
            options:(NSKeyValueObservingOptions)options
            handler:(void (^)(id _Nullable newValue, id _Nullable oldValue))handler;

/// Manually stops an observation started with `-ud_observeKey:options:handler:`.
- (void)ud_removeObserver:(id)token;

@end

// Declare your bound properties in this category (or any other category on NSUserDefaults!)
@interface NSUserDefaults (AppPreferences)
@property (nonatomic, copy, nullable) NSString *username;
@property (nonatomic, assign) NSInteger launchCount;
@property (nonatomic, assign, getter=isDarkModeEnabled) BOOL darkModeEnabled;
@property (nonatomic, assign) double windowOpacity;
@end

NS_ASSUME_NONNULL_END
