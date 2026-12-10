/*  NSUserDefaults+TypedProperties.h
 *  Xquartz
 *
 *  Created by John on 12/10/26.
 */

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/* NSUserDefaults+TypedProperties provides type-safe objc properties on the defaults objects.
 *
 * Type-safety without tedious boilerplate is achieved through +resolveInstanceMethod
 *   and class_AddMethod() with generic getter and setter functions for supported primitives
 *   and (id)objects. By using the selector information and class_AddMethod(), all @property's
 *   declared on the class (by category or protocol) magically materialize with correct (and
 *   strong) types, providing compile-time and runtime type safety with minimum boilerplate and
 *   minimum overhead.
 *
 * This class is thread-safe and supports KVO. KVO is proxied through NSUserDefaultsController
 *   because it seems quite silly to reinvent that particular wheel, even though it ties us to
 *   the main thread for some operations. The observer need not know anything about this; it
 *   "just works".
 *
 * Properties declared `readonly` are assumed to be sourced from NSGlobalDomain only,
 *   not from this bundle's regular app defaults domain, and this is enforced.
 *
 *  Also, several convenience methods are provided, such as
 *    - registering an observer with a block instead jamming everything into the handler method
 *    - registering default values for never-before-saved keys
 */
@interface NSUserDefaults (TypedProperties)

/// Convenience method to observe KVO changes for a property key using a block,
///   delivering the callback on `targetThread` (and handles already-on-targetThread
///   inline), or on whichever thread the notification came from if `nil`.
///
/// The observation token is automatically retained, so you do not need to store it externally,
///   unless you want to pass it to `-ud_removeObserver:` to cancel early.
- (id)ud_observeKey:(NSString *)key
            options:(NSKeyValueObservingOptions)options
             thread:(nullable NSThread *)targetThread
            handler:(void (^)(id _Nullable newValue, id _Nullable oldValue))handler;

/// Convenience overload that delivers KVO change callbacks on `[NSThread mainThread]`.
- (id)ud_observeKeyOnMain:(NSString *)key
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
- (void)ud_resetAllTypedProperties;

/// Immediately purges any application-domain overrides for all `readonly` dynamic properties
/// and starts watching `NSUserDefaultsDidChangeNotification` so they always fall through to NSGlobalDomain.
/// (This is also triggered automatically on the first read or observation of any `readonly` dynamic property.)
- (void)ud_enforceGlobalDomainOnlyForReadonlyProperties;

@end

NS_ASSUME_NONNULL_END
