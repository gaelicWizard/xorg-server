//
//  NSUserDefaults+TypedProperties.h
//  Xquartz
//
//  Created by John D Pell on 12/10/26.
//  Copyright © 2026 gaelicWizard.llc. All rights reserved.
//

/*!
 * @header NSUserDefaults+TypedProperties.h
 * @abstract Strongly typed `@dynamic` property access, defaults registration, and CLI argument parsing helpers for `NSUserDefaults`.
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/*!
 * @constant UDTypedPropertiesErrorDomain
 * @abstract Error domain used by `NSUserDefaults(TypedProperties)` argument parsing and application helpers.
 */
extern NSErrorDomain const UDTypedPropertiesErrorDomain;

/*!
 * @enum UDTypedPropertiesErrorCode
 * @abstract Error codes reported when parsing or applying typed defaults from CLI arguments.
 */
typedef NS_ERROR_ENUM(UDTypedPropertiesErrorDomain, UDTypedPropertiesErrorCode) {
    UDTypedPropertiesErrorMissingArgumentValue = 1,
    UDTypedPropertiesErrorInvalidArgumentValue = 2,
    UDTypedPropertiesErrorReadonlyProperty = 3,
};

/*!
 * @enum UDArgumentApplyMode
 * @abstract Policy flags controlling `NSArgumentDomain` updates and `readonly` property handling.
 */
typedef NS_OPTIONS(NSUInteger, UDArgumentApplyMode) {
    /*! Preserve existing `NSArgumentDomain` entries not overridden by newly parsed arguments. */
    UDArgumentApplyModeMergeIntoExisting = 0,
    /*! Replace any existing `NSArgumentDomain` entries with newly parsed arguments. */
    UDArgumentApplyModeReplaceExisting   = 1 << 0,
    /*! Allow CLI arguments to override `readonly` typed properties. */
    UDArgumentApplyModeAllowReadonly     = 1 << 1,
};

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

/*!
 * @method parsedTypedDefaultsFromArguments:unconsumedArguments:mode:error:
 * @abstract Parses CLI arguments matching `@dynamic` typed properties on `NSUserDefaults` into coerced defaults values.
 * @param arguments Array of CLI argument tokens (without program name unless intended to be ignored as positional).
 * @param unconsumedArguments Optional out-parameter receiving unrecognized tokens and `--` trailing tokens in order.
 * @param mode Policy flags (`UDArgumentApplyModeAllowReadonly` controls whether `readonly` keys are permitted).
 * @param error Optional out-parameter populated if a recognized typed key has a missing, invalid, or forbidden value.
 * @result Dictionary of parsed defaults values keyed by property name, or `nil` if an error occurred.
 * @discussion Supports `-key value`, `--key value`, `-key=value`, `--key=value`, and bare `-key` / `--key` (as `YES`)
 * for `BOOL` properties when not followed by an explicit boolean value (`YES`/`NO`/`true`/`false`/`1`/`0`).
 * Parsing stops at `--`, preserving `--` and subsequent tokens in `unconsumedArguments`.
 */
+ (nullable NSDictionary<NSString *, id> *)parsedTypedDefaultsFromArguments:(NSArray<NSString *> *)arguments
                                                      unconsumedArguments:(NSArray<NSString *> * _Nullable * _Nullable)unconsumedArguments
                                                                     mode:(UDArgumentApplyMode)mode
                                                                    error:(NSError * _Nullable * _Nullable)error;

/*!
 * @method applyTypedDefaultsFromArguments:mode:error:
 * @abstract Parses typed defaults from `arguments` and applies them to the receiver's `NSArgumentDomain`.
 * @param arguments Array of CLI argument tokens.
 * @param mode Controls merging vs. replacing `NSArgumentDomain` and whether `readonly` keys are permitted.
 * @param error Optional out-parameter populated on parse or `readonly` policy error (no domain changes are made on error).
 * @result Array of unconsumed argument tokens in original order, or `nil` if parsing failed.
 */
- (nullable NSArray<NSString *> *)applyTypedDefaultsFromArguments:(NSArray<NSString *> *)arguments
                                                             mode:(UDArgumentApplyMode)mode
                                                            error:(NSError * _Nullable * _Nullable)error;

/*!
 * @method applyTypedDefaultsFromArgc:argv:includesProgramName:mode:error:
 * @abstract Parses typed defaults from a C `argc`/`argv` array and applies them to the receiver's `NSArgumentDomain`.
 * @param argc Argument count.
 * @param argv Argument vector (`NULL` is treated as empty when `argc <= 0`).
 * @param includesProgramName Pass `YES` if `argv[0]` is the executable name (as in `main`) and should be skipped/preserved;
 * pass `NO` if `argv[0]` is the first argument token.
 * @param mode Controls merging vs. replacing `NSArgumentDomain` and whether `readonly` keys are permitted.
 * @param error Optional out-parameter populated on parse or `readonly` policy error (no domain changes are made on error).
 * @result Array of unconsumed argument tokens in original order (excluding `argv[0]` when `includesProgramName` is `YES`),
 * or `nil` if parsing failed.
 */
- (nullable NSArray<NSString *> *)applyTypedDefaultsFromArgc:(int)argc
                                                        argv:(const char * const _Nullable * _Nullable)argv
                                         includesProgramName:(BOOL)includesProgramName
                                                        mode:(UDArgumentApplyMode)mode
                                                       error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
