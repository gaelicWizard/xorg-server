//
//  NSUserDefaults+DynamicProperties.m
//  Xquartz
//
//  Created by John on 12/10/26.
//


#import "NSUserDefaults+DynamicProperties.h"
#import <objc/runtime.h>

// Executes a block synchronously on the main thread without deadlocking if already on the main thread.
static inline void UDRunSyncOnMainThread(dispatch_block_t block) {
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_sync(dispatch_get_main_queue(), block);
    }
}

// Helper container to map a selector to its underlying NSUserDefaults key, type, and readonly status
@interface UDPropertyMetadata : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, assign) char typeEncoding;
@property (nonatomic, assign) BOOL isSetter;
@property (nonatomic, assign) BOOL isReadonly;
@end

@implementation UDPropertyMetadata
@end

#pragma mark - Translating KVO Proxy (For Standard `-addObserver:forKeyPath:options:context:` Calls)

// Interposes between `NSUserDefaultsController` (`values.<keyPath>`) and a standard KVO observer
// registered on `NSUserDefaults` (`<keyPath>`), translating `keyPath` and `object` back so standard
// `-observeValueForKeyPath:ofObject:change:context:` implementations work without modification.
@interface UDKVOForwardingProxy : NSObject
@property (nonatomic, unsafe_unretained) NSObject *externalObserver;
@property (nonatomic, weak) NSUserDefaults *defaultsObject;
@property (nonatomic, strong) NSUserDefaultsController *controller;
@property (nonatomic, copy) NSString *originalKeyPath;
@property (nonatomic, copy) NSString *controllerKeyPath;
@property (nonatomic, assign, nullable) void *originalContext;
@property (nonatomic, assign) BOOL isRegistered;
@end

@implementation UDKVOForwardingProxy

static void *kUDKVOForwardingProxyContext = &kUDKVOForwardingProxyContext;

- (instancetype)initWithObserver:(NSObject *)observer
                  defaultsObject:(NSUserDefaults *)defaults
                      controller:(NSUserDefaultsController *)controller
                 originalKeyPath:(NSString *)keyPath
                         options:(NSKeyValueObservingOptions)options
                         context:(nullable void *)context {
    self = [super init];
    if (self) {
        _externalObserver = observer;
        _defaultsObject = defaults;
        _controller = controller;
        _originalKeyPath = [keyPath copy];
        _controllerKeyPath = [NSString stringWithFormat:@"values.%@", keyPath];
        _originalContext = context;
        _isRegistered = YES;
        
        UDRunSyncOnMainThread(^{
            [controller addObserver:self
                         forKeyPath:self->_controllerKeyPath
                            options:options
                            context:kUDKVOForwardingProxyContext];
        });
    }
    return self;
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    if (context != kUDKVOForwardingProxyContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    
    NSObject *observer = nil;
    NSUserDefaults *defaults = nil;
    NSString *reportedKeyPath = nil;
    void *reportedContext = NULL;
    
    @synchronized (self) {
        if (!self.isRegistered) return;
        observer = self.externalObserver;
        defaults = self.defaultsObject;
        reportedKeyPath = self.originalKeyPath;
        reportedContext = self.originalContext;
    }
    
    if (observer && defaults) {
        [observer observeValueForKeyPath:reportedKeyPath
                                ofObject:defaults
                                  change:change
                                 context:reportedContext];
    }
}

- (void)invalidate {
    NSUserDefaultsController *strongController = nil;
    NSString *keyPathCopy = nil;
    
    @synchronized (self) {
        if (!self.isRegistered) return;
        self.isRegistered = NO;
        self.externalObserver = nil;
        strongController = self.controller;
        keyPathCopy = self.controllerKeyPath;
        self.controller = nil;
    }
    
    if (!strongController || !keyPathCopy) return;
    
    dispatch_block_t removeBlock = ^{
        [strongController removeObserver:self forKeyPath:keyPathCopy context:kUDKVOForwardingProxyContext];
    };
    
    if ([NSThread isMainThread]) {
        removeBlock();
    } else {
        dispatch_async(dispatch_get_main_queue(), removeBlock);
    }
}

- (void)dealloc {
    [self invalidate];
}

@end

#pragma mark - Block Observer Token (Routed Through NSUserDefaultsController)

@interface UDBlockObserverToken : NSObject
@property (nonatomic, strong, nullable) NSUserDefaultsController *controller;
@property (nonatomic, strong, nullable) NSThread *targetThread;
@property (nonatomic, copy) NSString *controllerKeyPath;
@property (nonatomic, copy, nullable) void (^handler)(id _Nullable newValue, id _Nullable oldValue);
@property (nonatomic, assign) BOOL isRegistered;
@end

@implementation UDBlockObserverToken

static void *kUDBlockObserverContext = &kUDBlockObserverContext;

- (instancetype)initWithController:(NSUserDefaultsController *)controller
                           keyPath:(NSString *)keyPath
                           options:(NSKeyValueObservingOptions)options
                      targetThread:(nullable NSThread *)targetThread
                           handler:(void (^)(id _Nullable, id _Nullable))handler {
    self = [super init];
    if (self) {
        _controller = controller;
        _controllerKeyPath = [NSString stringWithFormat:@"values.%@", keyPath];
        _targetThread = targetThread;
        _handler = [handler copy];
        _isRegistered = YES;
        
        UDRunSyncOnMainThread(^{
            [controller addObserver:self
                         forKeyPath:self->_controllerKeyPath
                            options:options
                            context:kUDBlockObserverContext];
        });
    }
    return self;
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    if (context != kUDBlockObserverContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    
    void (^handlerCopy)(id _Nullable, id _Nullable) = nil;
    NSThread *destinationThread = nil;
    
    @synchronized (self) {
        if (!self.isRegistered || !self.handler) {
            return;
        }
        handlerCopy = self.handler;
        destinationThread = self.targetThread;
    }
    
    id newVal = change[NSKeyValueChangeNewKey];
    if (newVal == [NSNull null]) newVal = nil;
    
    id oldVal = change[NSKeyValueChangeOldKey];
    if (oldVal == [NSNull null]) oldVal = nil;
    
    if (!destinationThread || [NSThread currentThread] == destinationThread) {
        @synchronized (self) {
            if (!self.isRegistered) return;
            handlerCopy(newVal, oldVal);
        }
        return;
    }
    
    // Dispatch onto the target NSThread's run loop using -[NSThread performBlock:]
    // Note: Target NSThread must have a running NSRunLoop for -performBlock: to execute.
    if (!destinationThread.isFinished && !destinationThread.isCancelled) {
        [destinationThread performBlock:^{
            @synchronized (self) {
                if (!self.isRegistered) return;
                handlerCopy(newVal, oldVal);
            }
        }];
    }
}

- (void)invalidate {
    NSUserDefaultsController *strongController = nil;
    NSString *keyPathCopy = nil;
    
    @synchronized (self) {
        if (!self.isRegistered) {
            return;
        }
        self.isRegistered = NO;
        self.handler = nil;
        self.targetThread = nil;
        strongController = self.controller;
        keyPathCopy = self.controllerKeyPath;
        self.controller = nil;
    }
    
    if (!strongController || !keyPathCopy) {
        return;
    }
    
    dispatch_block_t removeBlock = ^{
        [strongController removeObserver:self forKeyPath:keyPathCopy context:kUDBlockObserverContext];
    };
    
    if ([NSThread isMainThread]) {
        removeBlock();
    } else {
        dispatch_async(dispatch_get_main_queue(), removeBlock);
    }
}

- (void)dealloc {
    [self invalidate];
}

@end

#pragma mark - Typed Default Registration Proxy

@interface UDDefaultsRegistrationProxy : NSProxy
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *capturedDefaults;
@end

@implementation UDDefaultsRegistrationProxy

- (instancetype)init {
    _capturedDefaults = [NSMutableDictionary dictionary];
    return self;
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel {
    UDPropertyMetadata *meta = [NSUserDefaults ud_selectorMap][NSStringFromSelector(sel)];
    if (meta && meta.isSetter) {
        const char *types = NULL;
        switch (meta.typeEncoding) {
            case '@': types = "v@:@"; break;
            case 'B': types = "v@:B"; break;
            case 'i': types = "v@:i"; break;
            case 'q': types = "v@:q"; break;
            case 'f': types = "v@:f"; break;
            case 'd': types = "v@:d"; break;
        }
        if (types) {
            return [NSMethodSignature signatureWithObjCTypes:types];
        }
    }
    return [NSUserDefaults instanceMethodSignatureForSelector:sel];
}

- (void)forwardInvocation:(NSInvocation *)invocation {
    SEL sel = invocation.selector;
    UDPropertyMetadata *meta = [NSUserDefaults ud_selectorMap][NSStringFromSelector(sel)];
    if (!meta || !meta.isSetter) {
        [self doesNotRecognizeSelector:sel];
        return;
    }
    
    id boxedValue = nil;
    switch (meta.typeEncoding) {
        case '@': {
            __unsafe_unretained id obj = nil;
            [invocation getArgument:&obj atIndex:2];
            boxedValue = obj;
            break;
        }
        case 'B': {
            BOOL val = NO;
            [invocation getArgument:&val atIndex:2];
            boxedValue = @(val);
            break;
        }
        case 'i': {
            int val = 0;
            [invocation getArgument:&val atIndex:2];
            boxedValue = @(val);
            break;
        }
        case 'q': {
            NSInteger val = 0;
            [invocation getArgument:&val atIndex:2];
            boxedValue = @(val);
            break;
        }
        case 'f': {
            float val = 0.0f;
            [invocation getArgument:&val atIndex:2];
            boxedValue = @(val);
            break;
        }
        case 'd': {
            double val = 0.0;
            [invocation getArgument:&val atIndex:2];
            boxedValue = @(val);
            break;
        }
    }
    
    if (boxedValue) {
        self.capturedDefaults[meta.key] = boxedValue;
    } else {
        [self.capturedDefaults removeObjectForKey:meta.key];
    }
}

@end

// Suppress warnings for the unimplemented properties in AppPreferences
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-property-implementation"

@implementation NSUserDefaults (DynamicProperties)

static void uds_swizzleMethod(Class cls, SEL originalSEL, SEL swizzledSEL) {
    Method originalMethod = class_getInstanceMethod(cls, originalSEL);
    Method swizzledMethod = class_getInstanceMethod(cls, swizzledSEL);
    BOOL didAdd = class_addMethod(cls,
                                  originalSEL,
                                  method_getImplementation(swizzledMethod),
                                  method_getTypeEncoding(swizzledMethod));
    if (didAdd) {
        class_replaceMethod(cls,
                            swizzledSEL,
                            method_getImplementation(originalMethod),
                            method_getTypeEncoding(originalMethod));
    } else {
        method_exchangeImplementations(originalMethod, swizzledMethod);
    }
}

+ (void)load {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // 1. Swizzle +resolveInstanceMethod: on the metaclass for dynamic property synthesis
        Class metaClass = object_getClass(self);
        uds_swizzleMethod(metaClass, @selector(resolveInstanceMethod:), @selector(ud_resolveInstanceMethod:));
        
        // 2. Swizzle KVO registration/removal methods on NSUserDefaults so dynamic keys
        // transparently route through NSUserDefaultsController
        uds_swizzleMethod(self, @selector(addObserver:forKeyPath:options:context:), @selector(ud_addObserver:forKeyPath:options:context:));
        uds_swizzleMethod(self, @selector(removeObserver:forKeyPath:), @selector(ud_removeObserver:forKeyPath:));
        uds_swizzleMethod(self, @selector(removeObserver:forKeyPath:context:), @selector(ud_removeObserver:forKeyPath:context:));
    });
}

#pragma mark - Swizzled Standard KVO Forwarding to NSUserDefaultsController

- (NSMutableArray<UDKVOForwardingProxy *> *)ud_forwardingProxies {
    static const void *kForwardingProxiesKey = &kForwardingProxiesKey;
    @synchronized (self) {
        NSMutableArray<UDKVOForwardingProxy *> *proxies = objc_getAssociatedObject(self, kForwardingProxiesKey);
        if (!proxies) {
            proxies = [NSMutableArray array];
            objc_setAssociatedObject(self, kForwardingProxiesKey, proxies, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return proxies;
    }
}

- (BOOL)ud_shouldForwardKeyPathToController:(NSString *)keyPath {
    if (keyPath.length == 0) return NO;
    // Match root key (supports both "username" and nested key paths like "username.length")
    NSRange dotRange = [keyPath rangeOfString:@"."];
    NSString *rootKey = (dotRange.location != NSNotFound) ? [keyPath substringToIndex:dotRange.location] : keyPath;
    return [[NSUserDefaults ud_allDynamicKeys] containsObject:rootKey];
}

- (void)ud_addObserver:(NSObject *)observer
            forKeyPath:(NSString *)keyPath
               options:(NSKeyValueObservingOptions)options
               context:(nullable void *)context {
    if ([self ud_shouldForwardKeyPathToController:keyPath]) {
        NSRange dotRange = [keyPath rangeOfString:@"."];
        NSString *rootKey = (dotRange.location != NSNotFound) ? [keyPath substringToIndex:dotRange.location] : keyPath;
        if ([[NSUserDefaults ud_readonlyGlobalOnlyKeys] containsObject:rootKey]) {
            [self ud_ensureGlobalEnforcementObserverRegistered];
            [self ud_purgeAppDomainOverrideIfPresentForKey:rootKey];
        }
        
        NSUserDefaultsController *controller = [self ud_defaultsController];
        UDKVOForwardingProxy *proxy = [[UDKVOForwardingProxy alloc] initWithObserver:observer
                                                                      defaultsObject:self
                                                                          controller:controller
                                                                     originalKeyPath:keyPath
                                                                             options:options
                                                                             context:context];
        NSMutableArray<UDKVOForwardingProxy *> *proxies = [self ud_forwardingProxies];
        @synchronized (proxies) {
            [proxies addObject:proxy];
        }
        return;
    }
    
    [self ud_addObserver:observer forKeyPath:keyPath options:options context:context];
}

- (void)ud_removeObserver:(NSObject *)observer forKeyPath:(NSString *)keyPath {
    if ([self ud_shouldForwardKeyPathToController:keyPath]) {
        [self ud_removeForwardingProxyForObserver:observer keyPath:keyPath matchContext:NO context:NULL];
        return;
    }
    [self ud_removeObserver:observer forKeyPath:keyPath];
}

- (void)ud_removeObserver:(NSObject *)observer forKeyPath:(NSString *)keyPath context:(nullable void *)context {
    if ([self ud_shouldForwardKeyPathToController:keyPath]) {
        [self ud_removeForwardingProxyForObserver:observer keyPath:keyPath matchContext:YES context:context];
        return;
    }
    [self ud_removeObserver:observer forKeyPath:keyPath context:context];
}

- (void)ud_removeForwardingProxyForObserver:(NSObject *)observer
                                    keyPath:(NSString *)keyPath
                               matchContext:(BOOL)matchContext
                                    context:(nullable void *)context {
    UDKVOForwardingProxy *matchedProxy = nil;
    NSMutableArray<UDKVOForwardingProxy *> *proxies = [self ud_forwardingProxies];
    @synchronized (proxies) {
        // Match in reverse order (LIFO) consistent with Foundation's KVO removal semantics
        for (NSInteger i = (NSInteger)proxies.count - 1; i >= 0; i--) {
            UDKVOForwardingProxy *candidate = proxies[(NSUInteger)i];
            if (candidate.externalObserver == observer &&
                [candidate.originalKeyPath isEqualToString:keyPath] &&
                (!matchContext || candidate.originalContext == context)) {
                matchedProxy = candidate;
                [proxies removeObjectAtIndex:(NSUInteger)i];
                break;
            }
        }
    }
    
    if (matchedProxy) {
        [matchedProxy invalidate];
    } else {
        // Throw standard NSRangeException if no matching registration exists, matching Foundation behavior
        [NSException raise:NSRangeException
                    format:@"Cannot remove an observer <%@ %p> for the key path "%@" from <%@ %p> because it is not registered as an observer.",
                           observer.class, observer, keyPath, self.class, self];
    }
}

#pragma mark - Global-Domain-Only (Readonly Property) Enforcement

- (void)ud_enforceGlobalDomainOnlyForReadonlyProperties {
    NSSet<NSString *> *readonlyKeys = [NSUserDefaults ud_readonlyGlobalOnlyKeys];
    if (readonlyKeys.count == 0) return;
    
    [self ud_ensureGlobalEnforcementObserverRegistered];
    for (NSString *key in readonlyKeys) {
        [self ud_purgeAppDomainOverrideIfPresentForKey:key];
    }
}

/// Checks if `key` exists specifically in the application's persistent domain
/// (ignoring NSGlobalDomain and NSRegistrationDomain). If found, removes it so
/// subsequent reads fall through cleanly to NSGlobalDomain.
- (void)ud_purgeAppDomainOverrideIfPresentForKey:(NSString *)key {
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    if (bundleID.length == 0) return;
    
    @synchronized (self) {
        NSDictionary<NSString *, id> *appDomain = [self persistentDomainForName:bundleID];
        if (appDomain[key] != nil) {
            [self removeObjectForKey:key];
        }
    }
}

- (void)ud_ensureGlobalEnforcementObserverRegistered {
    static const void *kGlobalObserverTokenKey = &kGlobalObserverTokenKey;
    @synchronized (self) {
        if (objc_getAssociatedObject(self, kGlobalObserverTokenKey)) {
            return;
        }
        
        __weak typeof(self) weakSelf = self;
        id token = [[NSNotificationCenter defaultCenter] addObserverForName:NSUserDefaultsDidChangeNotification
                                                                   object:self
                                                                    queue:nil
                                                               usingBlock:^(NSNotification * _Nonnull note) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            
            for (NSString *key in [NSUserDefaults ud_readonlyGlobalOnlyKeys]) {
                [strongSelf ud_purgeAppDomainOverrideIfPresentForKey:key];
            }
        }];
        
        objc_setAssociatedObject(self, kGlobalObserverTokenKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

#pragma mark - Convenience KVO Block Observation (Auto-Retained & Controller-Backed)

- (NSMutableSet<UDBlockObserverToken *> *)ud_storedObserverTokens {
    static const void *kStoredObserverTokensKey = &kStoredObserverTokensKey;
    @synchronized (self) {
        NSMutableSet<UDBlockObserverToken *> *tokens = objc_getAssociatedObject(self, kStoredObserverTokensKey);
        if (!tokens) {
            tokens = [NSMutableSet set];
            objc_setAssociatedObject(self, kStoredObserverTokensKey, tokens, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return tokens;
    }
}

- (NSUserDefaultsController *)ud_defaultsController {
    if (self == [NSUserDefaults standardUserDefaults]) {
        __block NSUserDefaultsController *sharedController = nil;
        UDRunSyncOnMainThread(^{
            sharedController = [NSUserDefaultsController sharedUserDefaultsController];
        });
        return sharedController;
    }
    
    static const void *kAssociatedControllerKey = &kAssociatedControllerKey;
    @synchronized (self) {
        NSUserDefaultsController *controller = objc_getAssociatedObject(self, kAssociatedControllerKey);
        if (!controller) {
            __block NSUserDefaultsController *createdController = nil;
            UDRunSyncOnMainThread(^{
                createdController = [[NSUserDefaultsController alloc] initWithDefaults:self initialValues:nil];
            });
            controller = createdController;
            objc_setAssociatedObject(self, kAssociatedControllerKey, controller, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return controller;
    }
}

- (id)ud_observeKey:(NSString *)key
            options:(NSKeyValueObservingOptions)options
             thread:(nullable NSThread *)targetThread
            handler:(void (^)(id _Nullable newValue, id _Nullable oldValue))handler {
    if ([[NSUserDefaults ud_readonlyGlobalOnlyKeys] containsObject:key]) {
        [self ud_ensureGlobalEnforcementObserverRegistered];
        [self ud_purgeAppDomainOverrideIfPresentForKey:key];
    }
    
    NSUserDefaultsController *controller = [self ud_defaultsController];
    UDBlockObserverToken *token = [[UDBlockObserverToken alloc] initWithController:controller
                                                                           keyPath:key
                                                                           options:options
                                                                      targetThread:targetThread
                                                                           handler:handler];
    
    NSMutableSet<UDBlockObserverToken *> *tokens = [self ud_storedObserverTokens];
    @synchronized (tokens) {
        [tokens addObject:token];
    }
    return token;
}

- (id)ud_observeKeyOnMainThread:(NSString *)key
                        options:(NSKeyValueObservingOptions)options
                        handler:(void (^)(id _Nullable newValue, id _Nullable oldValue))handler {
    return [self ud_observeKey:key
                       options:options
                        thread:[NSThread mainThread]
                       handler:handler];
}

- (id)ud_observeKey:(NSString *)key
            options:(NSKeyValueObservingOptions)options
            handler:(void (^)(id _Nullable newValue, id _Nullable oldValue))handler {
    return [self ud_observeKey:key
                       options:options
                        thread:nil
                       handler:handler];
}

- (void)ud_removeObserver:(id)token {
    if ([token isKindOfClass:[UDBlockObserverToken class]]) {
        UDBlockObserverToken *observerToken = (UDBlockObserverToken *)token;
        [observerToken invalidate];
        
        NSMutableSet<UDBlockObserverToken *> *tokens = [self ud_storedObserverTokens];
        @synchronized (tokens) {
            [tokens removeObject:observerToken];
        }
    }
}

- (void)ud_removeAllObservers {
    NSMutableSet<UDBlockObserverToken *> *tokens = [self ud_storedObserverTokens];
    NSArray<UDBlockObserverToken *> *allTokens = nil;
    @synchronized (tokens) {
        allTokens = [tokens allObjects];
        [tokens removeAllObjects];
    }
    for (UDBlockObserverToken *token in allTokens) {
        [token invalidate];
    }
}

#pragma mark - Default Value Registration & Reset Helpers

- (void)ud_registerDefaultsUsingBlock:(void (NS_NOESCAPE ^)(NSUserDefaults *defaults))block {
    if (!block) return;
    UDDefaultsRegistrationProxy *proxy = [[UDDefaultsRegistrationProxy alloc] init];
    block((NSUserDefaults *)proxy);
    
    for (NSString *readonlyKey in [NSUserDefaults ud_readonlyGlobalOnlyKeys]) {
        [proxy.capturedDefaults removeObjectForKey:readonlyKey];
    }
    
    if (proxy.capturedDefaults.count > 0) {
        [self registerDefaults:proxy.capturedDefaults];
    }
}

- (void)ud_resetValueForKey:(NSString *)key {
    if (!key) return;
    // NSUserDefaultsController automatically fires KVO on `values.<key>` when the key is removed
    [self removeObjectForKey:key];
}

- (void)ud_resetAllDynamicProperties {
    for (NSString *key in [NSUserDefaults ud_readwriteDynamicKeys]) {
        [self ud_resetValueForKey:key];
    }
}

#pragma mark - Dynamic C-Function Accessors (No Manual KVO Boilerplate Needed)

static inline UDPropertyMetadata *MetadataForSelector(SEL _cmd) {
    return [NSUserDefaults ud_selectorMap][NSStringFromSelector(_cmd)];
}

static inline NSString *PrepareRead(NSUserDefaults *self, SEL _cmd) {
    UDPropertyMetadata *meta = MetadataForSelector(_cmd);
    if (meta.isReadonly) {
        [self ud_ensureGlobalEnforcementObserverRegistered];
        [self ud_purgeAppDomainOverrideIfPresentForKey:meta.key];
    }
    return meta.key;
}

// Objects (@)
static id udObjectGetter(NSUserDefaults *self, SEL _cmd) {
    return [self objectForKey:PrepareRead(self, _cmd)];
}
static void udObjectSetter(NSUserDefaults *self, SEL _cmd, id value) {
    NSString *key = MetadataForSelector(_cmd).key;
    if (value) [self setObject:value forKey:key];
    else       [self removeObjectForKey:key];
}

// BOOL (B on 64-bit macOS)
static BOOL udBoolGetter(NSUserDefaults *self, SEL _cmd) {
    return [self boolForKey:PrepareRead(self, _cmd)];
}
static void udBoolSetter(NSUserDefaults *self, SEL _cmd, BOOL value) {
    [self setBool:value forKey:MetadataForSelector(_cmd).key];
}

// int / 32-bit integers (i)
static int udIntGetter(NSUserDefaults *self, SEL _cmd) {
    return (int)[self integerForKey:PrepareRead(self, _cmd)];
}
static void udIntSetter(NSUserDefaults *self, SEL _cmd, int value) {
    [self setInteger:value forKey:MetadataForSelector(_cmd).key];
}

// NSInteger / long / 64-bit integers (q)
static NSInteger udIntegerGetter(NSUserDefaults *self, SEL _cmd) {
    return [self integerForKey:PrepareRead(self, _cmd)];
}
static void udIntegerSetter(NSUserDefaults *self, SEL _cmd, NSInteger value) {
    [self setInteger:value forKey:MetadataForSelector(_cmd).key];
}

// float (f)
static float udFloatGetter(NSUserDefaults *self, SEL _cmd) {
    return [self floatForKey:PrepareRead(self, _cmd)];
}
static void udFloatSetter(NSUserDefaults *self, SEL _cmd, float value) {
    [self setFloat:value forKey:MetadataForSelector(_cmd).key];
}

// double / CGFloat (d)
static double udDoubleGetter(NSUserDefaults *self, SEL _cmd) {
    return [self doubleForKey:PrepareRead(self, _cmd)];
}
static void udDoubleSetter(NSUserDefaults *self, SEL _cmd, double value) {
    [self setDouble:value forKey:MetadataForSelector(_cmd).key];
}

#pragma mark - Property Introspection

+ (NSSet<NSString *> *)ud_allDynamicKeys {
    static NSSet<NSString *> *allKeys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableSet<NSString *> *set = [NSMutableSet set];
        for (UDPropertyMetadata *meta in [self ud_selectorMap].allValues) {
            [set addObject:meta.key];
        }
        allKeys = [set copy];
    });
    return allKeys;
}

+ (NSSet<NSString *> *)ud_readonlyGlobalOnlyKeys {
    static NSSet<NSString *> *readonlyKeys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableSet<NSString *> *set = [NSMutableSet set];
        for (UDPropertyMetadata *meta in [self ud_selectorMap].allValues) {
            if (meta.isReadonly) {
                [set addObject:meta.key];
            }
        }
        readonlyKeys = [set copy];
    });
    return readonlyKeys;
}

+ (NSSet<NSString *> *)ud_readwriteDynamicKeys {
    static NSSet<NSString *> *readwriteKeys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableSet<NSString *> *set = [NSMutableSet set];
        for (UDPropertyMetadata *meta in [self ud_selectorMap].allValues) {
            if (!meta.isReadonly) {
                [set addObject:meta.key];
            }
        }
        readwriteKeys = [set copy];
    });
    return readwriteKeys;
}

+ (NSDictionary<NSString *, UDPropertyMetadata *> *)ud_selectorMap {
    static NSDictionary<NSString *, UDPropertyMetadata *> *cachedMap = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableDictionary<NSString *, UDPropertyMetadata *> *map = [NSMutableDictionary dictionary];
        unsigned int propCount = 0;
        objc_property_t *properties = class_copyPropertyList(self, &propCount);
        
        for (unsigned int i = 0; i < propCount; i++) {
            objc_property_t prop = properties[i];
            
            NSString *propName = @(property_getName(prop));
            char *customGetter = property_copyAttributeValue(prop, "G");
            NSString *getterName = customGetter ? @(customGetter) : propName;
            if (customGetter) free(customGetter);
            
            if ([self instancesRespondToSelector:NSSelectorFromString(getterName)]) {
                continue;
            }
            
            char *typeEncoding = property_copyAttributeValue(prop, "T");
            if (!typeEncoding) continue;
            char typeChar = typeEncoding[0];
            free(typeEncoding);
            
            char *readonlyAttr = property_copyAttributeValue(prop, "R");
            BOOL isReadonly = (readonlyAttr != NULL);
            if (readonlyAttr) {
                free(readonlyAttr);
            }
            
            UDPropertyMetadata *getterMeta = [[UDPropertyMetadata alloc] init];
            getterMeta.key = propName;
            getterMeta.typeEncoding = typeChar;
            getterMeta.isSetter = NO;
            getterMeta.isReadonly = isReadonly;
            map[getterName] = getterMeta;
            
            if (!isReadonly) {
                char *customSetter = property_copyAttributeValue(prop, "S");
                NSString *setterName = nil;
                if (customSetter) {
                    setterName = @(customSetter);
                    free(customSetter);
                } else {
                    NSString *firstCap = [[propName substringToIndex:1] uppercaseString];
                    setterName = [NSString stringWithFormat:@"set%@%@:", firstCap, [propName substringFromIndex:1]];
                }
                
                UDPropertyMetadata *setterMeta = [[UDPropertyMetadata alloc] init];
                setterMeta.key = propName;
                setterMeta.typeEncoding = typeChar;
                setterMeta.isSetter = YES;
                setterMeta.isReadonly = NO;
                map[setterName] = setterMeta;
            }
        }
        
        if (properties) free(properties);
        cachedMap = [map copy];
    });
    return cachedMap;
}

#pragma mark - Swizzled Resolution

+ (BOOL)ud_resolveInstanceMethod:(SEL)sel {
    UDPropertyMetadata *meta = [self ud_selectorMap][NSStringFromSelector(sel)];
    if (meta) {
        switch (meta.typeEncoding) {
            case '@':
                class_addMethod(self, sel, meta.isSetter ? (IMP)udObjectSetter : (IMP)udObjectGetter, meta.isSetter ? "v@:@" : "@@:");
                return YES;
            case 'B':
                class_addMethod(self, sel, meta.isSetter ? (IMP)udBoolSetter : (IMP)udBoolGetter, meta.isSetter ? "v@:B" : "B@:");
                return YES;
            case 'i':
                class_addMethod(self, sel, meta.isSetter ? (IMP)udIntSetter : (IMP)udIntGetter, meta.isSetter ? "v@:i" : "i@:");
                return YES;
            case 'q':
                class_addMethod(self, sel, meta.isSetter ? (IMP)udIntegerSetter : (IMP)udIntegerGetter, meta.isSetter ? "v@:q" : "q@:");
                return YES;
            case 'f':
                class_addMethod(self, sel, meta.isSetter ? (IMP)udFloatSetter : (IMP)udFloatGetter, meta.isSetter ? "v@:f" : "f@:");
                return YES;
            case 'd':
                class_addMethod(self, sel, meta.isSetter ? (IMP)udDoubleSetter : (IMP)udDoubleGetter, meta.isSetter ? "v@:d" : "d@:");
                return YES;
        }
    }
    return [self ud_resolveInstanceMethod:sel];
}

@end

#pragma clang diagnostic pop
