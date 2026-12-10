//
//  NSUserDefaults+DynamicProperties.h
//  Xquartz
//
//  Created by John on 12/10/26.
//


#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Base category that provides thread-safe runtime machinery for dynamic NSUserDefaults properties.
// All KVO observations—both standard `-addObserver:forKeyPath:options:context:` calls on NSUserDefaults
// and block-based `-ud_observeKey:...` helpers—are transparently routed through `NSUserDefaultsController`
// (`values.<key>`), eliminating manual KVO boilerplate in setters while automatically surfacing external
// `NSUserDefaultsDidChangeNotification` updates.
@interface NSUserDefaults (DynamicProperties)

/// Convenience method to observe KVO changes for a property key using a block,
/// delivering the callback on the caller's current thread if already there, or enqueuing it
/// on the specified `targetThread` (pass `[NSThread mainThread]` for UI updates, a dedicated worker
/// `NSThread`, or `nil` to invoke synchronously on whatever thread triggered the KVO change).
///
/// Routed through `NSUserDefaultsController` (`values.<key>`) so both in-process property writes
/// and external `defaults write` / `NSGlobalDomain` edits trigger your handler block.
/// The observation token is automatically retained by the NSUserDefaults instance, so you do not
/// need to store it externally unless you want to pass it to `-ud_removeObserver:` to cancel early.
- (id)ud_observeKey:(NSString *)key
            options:(NSKeyValueObservingOptions)options
             thread:(nullable NSThread *)targetThread
            handler:(void (^)(id _Nullable newValue, id _Nullable oldValue))handler;

/// Convenience overload that delivers KVO change callbacks on `[NSThread mainThread]`.
- (id)ud_observeKeyOnMainThread:(NSString *)key
                        options:(NSKeyValueObservingOptions)options
                        handler:(void (^)(id _Nullable newValue, id _Nullable oldValue))handler;

/// Convenience overload that delivers KVO change callbacks synchronously on whatever thread
/// triggered the change (`targetThread == nil`).
- (id)ud_observeKey:(NSString *)key
            options:(NSKeyValueObservingOptions)options
            handler:(void (^)(id _Nullable newValue, id _Nullable oldValue))handler;

/// Manually stops an observation started with `-ud_observeKey:...` and releases its stored token.
- (void)ud_removeObserver:(id)token;

/// Removes all block observers registered via `-ud_observeKey:...` on this instance.
- (void)ud_removeAllObservers;

/// Registers default values for readwrite dynamic properties using a temporary defaults proxy block.
/// Inside the block, assign values directly to the typed properties on `defaults`
/// (e.g., `defaults.windowOpacity = 0.95;`) instead of building an untyped dictionary.
/// Readonly (NSGlobalDomain-only) properties are automatically excluded.
- (void)ud_registerDefaultsUsingBlock:(void (NS_NOESCAPE ^)(NSUserDefaults *defaults))block;

/// Resets a specific readwrite dynamic property key back to its registered default value
/// (by removing its override from the application domain).
- (void)ud_resetValueForKey:(NSString *)key;

/// Resets all readwrite dynamic properties declared across categories back to their registered default values.
- (void)ud_resetAllDynamicProperties;

/// Immediately purges any application-domain overrides for all `readonly` dynamic properties
/// and starts watching `NSUserDefaultsDidChangeNotification` so they always fall through to NSGlobalDomain.
/// (This is also triggered automatically on the first read or observation of any `readonly` dynamic property.)
- (void)ud_enforceGlobalDomainOnlyForReadonlyProperties;

@end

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

NS_ASSUME_NONNULL_END
