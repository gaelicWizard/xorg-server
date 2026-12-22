//
//  NSUserDefaults+BlockKVO.m
//  Xquartz
//
//  Created by John D Pell on 12/10/26.
//  Copyright © 2026 gaelicWizard.llc. All rights reserved.
//

#import "NSUserDefaults+BlockKVO.h"
#import <objc/runtime.h>

#pragma mark - UDBlockObserverToken

typedef void (^UDObserverInvalidateHandler)(UDBlockObserverToken *token);

@implementation UDBlockObserverToken {
    __weak NSUserDefaults *_defaults;
    NSString *_key;
    NSThread *_targetThread;
    UDDefaultsChangeBlock _block;
    UDObserverInvalidateHandler _onInvalidate;
    BOOL _addingObserver;
    BOOL _observing;
    BOOL _invalidated;
}

static void * const kUDNativeKVOContext = (void *)&kUDNativeKVOContext;

+ (nullable id)unwrappedValueForKey:(NSKeyValueChangeKey)key
                           inChange:(NSDictionary<NSKeyValueChangeKey, id> *)change {
    id value = change[key];
    return (value == [NSNull null]) ? nil : value;
}

- (instancetype)initWithDefaults:(NSUserDefaults *)defaults
                             key:(NSString *)key
                          thread:(nullable NSThread *)thread
                           block:(UDDefaultsChangeBlock)block
                    onInvalidate:(nullable UDObserverInvalidateHandler)onInvalidate {
    if ((self = [super init])) {
        _defaults = defaults;
        _key = [key copy];
        _targetThread = thread;
        _block = [block copy];
        _onInvalidate = [onInvalidate copy];
    }
    return self;
}

- (void)startObservingWithOptions:(NSKeyValueObservingOptions)options {
    NSUserDefaults *defaults = nil;
    NSString *key = nil;
    @synchronized (self) {
        if (_invalidated || _observing || _addingObserver) {
            return;
        }
        _addingObserver = YES;
        defaults = _defaults;
        key = _key;
    }

    if (!defaults || !key) {
        @synchronized (self) {
            _addingObserver = NO;
        }
        return;
    }

    [defaults addObserver:self
               forKeyPath:key
                  options:options
                  context:kUDNativeKVOContext];

    // If invalidated reentrantly during NSKeyValueObservingOptionInitial, defer removeObserver: until addObserver: finishes.
    BOOL shouldRemoveNow = NO;
    @synchronized (self) {
        _addingObserver = NO;
        if (_invalidated) {
            shouldRemoveNow = YES;
        } else {
            _observing = YES;
        }
    }
    if (shouldRemoveNow) {
        [defaults removeObserver:self
                      forKeyPath:key
                         context:kUDNativeKVOContext];
    }
}

- (BOOL)isInvalidated {
    @synchronized (self) {
        return _invalidated;
    }
}

- (void)observeValueForKeyPath:(nullable NSString *)keyPath
                      ofObject:(nullable id)object
                        change:(nullable NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(nullable void *)context {
    if (context != kUDNativeKVOContext) {
        [super observeValueForKeyPath:keyPath
                             ofObject:object
                               change:change
                              context:context];
        return;
    }

    UDDefaultsChangeBlock block = nil;
    NSThread *target = nil;
    @synchronized (self) {
        if (_invalidated || !_block) {
            return;
        }
        block = _block;
        target = _targetThread;
    }

    NSDictionary<NSKeyValueChangeKey, id> *changeCopy = change ? [change copy] : @{};
    id newValue = [[self class] unwrappedValueForKey:NSKeyValueChangeNewKey
                                            inChange:changeCopy];
    id oldValue = [[self class] unwrappedValueForKey:NSKeyValueChangeOldKey
                                            inChange:changeCopy];

    if (!target || target == [NSThread currentThread]) {
        block(newValue, oldValue, changeCopy);
    } else if (!target.isFinished && !target.isCancelled) {
        dispatch_block_t delivery = ^{
            if (![self isInvalidated]) {
                block(newValue, oldValue, changeCopy);
            }
        };
        [self performSelector:@selector(runBlock:)
                     onThread:target
                   withObject:delivery
                waitUntilDone:NO];
    }
}

- (void)runBlock:(dispatch_block_t)block {
    block();
}

- (void)invalidate {
    NSUserDefaults *defaults = nil;
    NSString *key = nil;
    UDObserverInvalidateHandler onInvalidate = nil;
    BOOL wasObserving = NO;

    @synchronized (self) {
        if (_invalidated) {
            return;
        }
        _invalidated = YES;
        wasObserving = _observing;
        _observing = NO;

        defaults = _defaults;
        key = _key;
        onInvalidate = _onInvalidate;
        _defaults = nil;
        _block = nil;
        _targetThread = nil;
        _onInvalidate = nil;
    }

    if (wasObserving && defaults) {
        [defaults removeObserver:self
                      forKeyPath:key
                         context:kUDNativeKVOContext];
    }
    if (onInvalidate) {
        onInvalidate(self);
    }
}

- (void)dealloc {
    [self invalidate];
}

@end

#pragma mark - UDObserverRegistry

@interface UDObserverRegistry : NSObject
+ (nullable instancetype)registryForDefaults:(NSUserDefaults *)defaults
                                      create:(BOOL)create;
- (void)addToken:(UDBlockObserverToken *)token;
- (void)removeToken:(UDBlockObserverToken *)token;
- (NSSet<UDBlockObserverToken *> *)allTokens;
- (void)invalidateAll;
@end

@implementation UDObserverRegistry {
    NSMutableSet<UDBlockObserverToken *> *_tokens;
}

static const char kRegistryAssociationKey = 0;

+ (nullable instancetype)registryForDefaults:(NSUserDefaults *)defaults
                                      create:(BOOL)create {
    if (!defaults) {
        return nil;
    }
    @synchronized (defaults) {
        UDObserverRegistry *registry = objc_getAssociatedObject(defaults, &kRegistryAssociationKey);
        if (!registry && create) {
            registry = [[self alloc] init];
            objc_setAssociatedObject(defaults, &kRegistryAssociationKey, registry, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return registry;
    }
}

- (instancetype)init {
    if ((self = [super init])) {
        _tokens = [NSMutableSet set];
    }
    return self;
}

- (void)addToken:(UDBlockObserverToken *)token {
    @synchronized (self) {
        [_tokens addObject:token];
    }
}

- (void)removeToken:(UDBlockObserverToken *)token {
    @synchronized (self) {
        [_tokens removeObject:token];
    }
}

- (NSSet<UDBlockObserverToken *> *)allTokens {
    @synchronized (self) {
        return [_tokens copy];
    }
}

- (void)invalidateAll {
    for (UDBlockObserverToken *token in [self allTokens]) {
        [token invalidate];
    }
}

@end

#pragma mark - NSUserDefaults (BlockKVO)

@implementation NSUserDefaults (BlockKVO)

- (void)removeAllObserverTokens {
    [[UDObserverRegistry registryForDefaults:self
                                      create:NO] invalidateAll];
}

- (UDBlockObserverToken *)observeKeyOnMain:(NSString *)key
                                     block:(UDDefaultsChangeBlock)block {
    return [self observeKey:key
                    options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld
                   onThread:[NSThread mainThread]
                      block:block];
}

- (UDBlockObserverToken *)observeKey:(NSString *)key
                               block:(UDDefaultsChangeBlock)block {
    return [self observeKey:key
                    options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld
                   onThread:nil
                      block:block];
}

- (UDBlockObserverToken *)observeKey:(NSString *)key
                             options:(NSKeyValueObservingOptions)options
                            onThread:(nullable NSThread *)thread
                               block:(UDDefaultsChangeBlock)block {
    if (key.length == 0 || !block) {
        [NSException raise:NSInvalidArgumentException
                    format:@"-[NSUserDefaults observeKey:options:onThread:block:] requires a non-empty key and non-nil block."];
    }

    __weak typeof(self) weakSelf = self;
    UDBlockObserverToken *token =
        [[UDBlockObserverToken alloc] initWithDefaults:self
                                                   key:key
                                                thread:thread
                                                 block:block
                                          onInvalidate:^(UDBlockObserverToken *invalidatedToken) {
            [[UDObserverRegistry registryForDefaults:weakSelf
                                              create:NO] removeToken:invalidatedToken];
        }];

    UDObserverRegistry *registry = [UDObserverRegistry registryForDefaults:self
                                                                    create:YES];
    @synchronized (registry) {
        [registry addToken:token];
        [token startObservingWithOptions:options];
    }
    return token;
}

@end
