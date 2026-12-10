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

/// Registers default values for dynamic properties using a temporary defaults proxy block.
/// Inside the block, assign values directly to the typed properties on `defaults`
/// (e.g., `defaults.windowOpacity = 0.95;`) instead of building an untyped dictionary.
/// Only keys assigned inside the block (and not marked as global-only) are passed to `-registerDefaults:`.
- (void)ud_registerDefaultsUsingBlock:(void (NS_NOESCAPE ^)(NSUserDefaults *defaults))block;

/// Resets a specific dynamic property key back to its registered/global default value
/// (by removing its override from the application domain and firing KVO notifications).
- (void)ud_resetValueForKey:(NSString *)key;

/// Resets all dynamic properties declared across categories back to their registered/global default values.
- (void)ud_resetAllDynamicProperties;

/// Marks a key as off-limits in the application domain so it always falls through to NSGlobalDomain.
/// Immediately removes any existing application-domain override for `key`, ignores future writes
/// via dynamic setters or `-ud_registerDefaultsUsingBlock:`, and clears the key whenever
/// it is read or if `NSUserDefaultsDidChangeNotification` detects it in the app domain.
- (void)ud_enforceGlobalDomainOnlyForKey:(NSString *)key;

/// Removes a key from the global-domain-only off-limits list.
- (void)ud_stopEnforcingGlobalDomainOnlyForKey:(NSString *)key;

/// Returns YES if `key` is currently restricted to NSGlobalDomain.
- (BOOL)ud_isGlobalDomainOnlyKey:(NSString *)key;

@end

// Declare your bound properties in this category (or any other category on NSUserDefaults!)
@interface NSUserDefaults (AppPreferences)
@property (nonatomic, copy, nullable) NSString *username;
@property (nonatomic, assign) NSInteger launchCount;
@property (nonatomic, assign, getter=isDarkModeEnabled) BOOL darkModeEnabled;
@property (nonatomic, assign) double windowOpacity;
@end

NS_ASSUME_NONNULL_END
