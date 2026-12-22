//
//  NSUserDefaults+TypedProperties.h
//  Xquartz
//
//  Created by John D Pell on 12/10/26.
//  Copyright © 2026 gaelicWizard.llc. All rights reserved.
//

/*!
 * @header NSUserDefaults+TypedProperties.h
 * @abstract Strongly typed `@dynamic` property access and defaults registration helpers for `NSUserDefaults`.
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/*!
 * @category NSUserDefaults(TypedProperties)
 * @abstract Dynamically implements `@dynamic` properties on `NSUserDefaults` and provides type-safe defaults registration.
 * @discussion Supported property types:
 * - Native property-list objects (`NSString`, `NSData`, `NSDate`, `NSNumber`, `NSArray`, `NSDictionary`, and `id`).
 *   Typed object getters return `nil` if the stored value is not an instance of the declared class (`NSString`
 *   properties use `-[NSUserDefaults stringForKey:]` coercion).
 * - `NSURL` properties, bridged through `-[NSUserDefaults URLForKey:]` and `-[NSUserDefaults setURL:forKey:]`.
 * - Scalar primitives (`BOOL`, `NSInteger` / `long` / `long long`, `NSUInteger` / `unsigned long` / `unsigned long long`,
 *   `float`, and `double`).
 * - Custom `getter=` and `setter=` attribute selectors, as well as `readonly` properties (no setter is resolved).
 * Unsupported property types are ignored with a diagnostic log message.
 */
@interface NSUserDefaults (TypedProperties)

/*!
 * @property readonlyTypedPropertyKeys
 * @abstract All `readonly` typed defaults keys declared on `NSUserDefaults`.
 * @discussion When any typed property is lazily resolved, `+standardUserDefaults` checks `readonly` keys once and
 * logs a diagnostic warning if an override in the application's persistent domain masks any of them.
 * Overrides are not automatically purged or reverted.
 */
@property (class, nonatomic, readonly) NSSet<NSString *> *readonlyTypedPropertyKeys;

/*!
 * @method registerDefaultsWithBlock:
 * @abstract Builds a defaults dictionary using type-safe property setters and registers it in `NSRegistrationDomain`.
 * @param builder A no-escape block invoked synchronously with a write-only defaults target typed as `NSUserDefaults *`.
 * @discussion Only typed property setters declared on `NSUserDefaults`, plus `-setObject:forKey:` and
 * `-setURL:forKey:`, are resolved on `defaultDefaults`. Calling property getters or other `NSUserDefaults` methods on
 * `defaultDefaults` raises `NSInvalidArgumentException`. Setting an object or `NSURL` property to `nil` omits that key
 * from the registered defaults dictionary.
 */
- (void)registerDefaultsWithBlock:(void (NS_NOESCAPE ^)(NSUserDefaults *defaultDefaults))builder;

@end

NS_ASSUME_NONNULL_END
