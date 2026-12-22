//
//  NSUserDefaults+BlockKVO.h
//  Xquartz
//
//  Created by John D Pell on 12/10/26.
//  Copyright © 2026 gaelicWizard.llc. All rights reserved.
//

/*!
 * @header NSUserDefaults+BlockKVO.h
 * @abstract Block-based native KVO observation helpers and token lifecycle management for `NSUserDefaults`.
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/*!
 * @typedef UDDefaultsChangeBlock
 * @abstract Callback block invoked when an observed defaults key changes.
 * @param newValue The new value from the KVO change dictionary (`nil` when `[NSNull null]` or absent).
 * @param oldValue The previous value from the KVO change dictionary (`nil` when `[NSNull null]` or absent).
 * @param change The full KVO change dictionary.
 */
typedef void (^UDDefaultsChangeBlock)(id _Nullable newValue,
                                      id _Nullable oldValue,
                                      NSDictionary<NSKeyValueChangeKey, id> *change);

/*!
 * @class UDBlockObserverToken
 * @abstract Opaque token representing an active KVO observation registered through `NSUserDefaults(BlockKVO)`.
 * @discussion Tokens are retained by the observed `NSUserDefaults` instance until `-invalidate` or
 * `-removeAllObserverTokens` is called.
 */
@interface UDBlockObserverToken : NSObject

/*!
 * @method invalidate
 * @abstract Stops KVO delivery and detaches this token from the observed `NSUserDefaults` instance.
 * @discussion Safe to call multiple times from any thread. Any queued cross-thread callback that has not yet
 * executed will be skipped once invalidated.
 */
- (void)invalidate;

@end

/*!
 * @category NSUserDefaults(BlockKVO)
 * @abstract Provides block-based native KVO observation helpers and token lifecycle management on `NSUserDefaults`.
 */
@interface NSUserDefaults (BlockKVO)

/*!
 * @method observeKey:options:onThread:block:
 * @abstract Observes `key` via native KVO and delivers normalized values to `block`.
 * @param key The defaults key to observe. Must be non-empty (`NSInvalidArgumentException` otherwise).
 * @param options Native `NSKeyValueObservingOptions` passed to `-addObserver:forKeyPath:options:context:`.
 * @param thread The target `NSThread` on which to invoke `block`, or `nil` for synchronous delivery on the KVO thread.
 * @param block The callback block to invoke. Must be non-nil (`NSInvalidArgumentException` otherwise).
 * @result An active `UDBlockObserverToken` retained by the receiver until `-invalidate` or `-removeAllObserverTokens`.
 * @discussion When `thread` is non-nil and not the current thread, delivery uses `NSRunLoop` scheduling via
 * `-performSelector:onThread:withObject:waitUntilDone:`, so `thread` must have an active running `NSRunLoop`.
 * Always call `-removeAllObserverTokens` before releasing non-singleton suite `NSUserDefaults` instances that hold
 * active tokens.
 */
- (UDBlockObserverToken *)observeKey:(NSString *)key
                             options:(NSKeyValueObservingOptions)options
                            onThread:(nullable NSThread *)thread
                               block:(UDDefaultsChangeBlock)block;

/*!
 * @method observeKeyOnMain:block:
 * @abstract Convenience overload that observes `key` with `NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld`
 * and delivers callbacks on `[NSThread mainThread]`.
 * @param key The defaults key to observe. Must be non-empty.
 * @param block The callback block to invoke on the main thread's run loop. Must be non-nil.
 * @result An active `UDBlockObserverToken` retained by the receiver.
 */
- (UDBlockObserverToken *)observeKeyOnMain:(NSString *)key
                                     block:(UDDefaultsChangeBlock)block;

/*!
 * @method observeKey:block:
 * @abstract Convenience overload that observes `key` with `NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld`
 * and delivers callbacks synchronously on the KVO delivery thread (`onThread:nil`).
 * @param key The defaults key to observe. Must be non-empty.
 * @param block The callback block to invoke synchronously. Must be non-nil.
 * @result An active `UDBlockObserverToken` retained by the receiver.
 */
- (UDBlockObserverToken *)observeKey:(NSString *)key
                               block:(UDDefaultsChangeBlock)block;

/*!
 * @method removeAllObserverTokens
 * @abstract Invalidates and releases all active `UDBlockObserverToken` instances associated with the receiver.
 */
- (void)removeAllObserverTokens;

@end

NS_ASSUME_NONNULL_END
