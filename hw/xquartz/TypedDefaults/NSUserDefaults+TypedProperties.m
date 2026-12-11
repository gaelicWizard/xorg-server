//
//  NSUserDefaults+TypedProperties.m
//  Xquartz
//
//  Created by John on 12/10/26.
//


#import "NSUserDefaults+TypedProperties.h"
#import <objc/runtime.h>

/// Executes a block asynchronously on the main thread, or immediately if already there
static inline void UDRunASyncOnMainThread(dispatch_block_t block) {
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_async(dispatch_get_main_queue(), block);
    }
}

/// Container for mapping a selector to its underlying NSUserDefaults key, type, and readonly status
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
        
        UDRunASyncOnMainThread(^{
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
    
    UDRunASyncOnMainThread(^{
        [strongController removeObserver:self
                              forKeyPath:keyPathCopy
                                 context:kUDKVOForwardingProxyContext];
    });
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
        
        UDRunASyncOnMainThread(^{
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
        [super observeValueForKeyPath:keyPath
                             ofObject:object
                               change:change
                              context:context];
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
    
    UDRunASyncOnMainThread(^{
        [strongController removeObserver:self
                              forKeyPath:keyPathCopy
                                 context:kUDBlockObserverContext];
    });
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
    UDPropertyMetadata *meta = [NSUserDefaults selectorMap][NSStringFromSelector(sel)];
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
    UDPropertyMetadata *meta = [NSUserDefaults selectorMap][NSStringFromSelector(sel)];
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


@implementation NSUserDefaults (TypedProperties)

#pragma mark - KVO Forwarding to NSUserDefaultsController
static const void *kForwardingProxiesKey = &kForwardingProxiesKey;

- (NSMutableArray<UDKVOForwardingProxy *> *)forwardingProxies {
    @synchronized (self) {
        NSMutableArray<UDKVOForwardingProxy *> *proxies = objc_getAssociatedObject(self, kForwardingProxiesKey);
        if (!proxies) {
            proxies = [NSMutableArray array];
            objc_setAssociatedObject(self, kForwardingProxiesKey, proxies, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return proxies;
    }
}

- (BOOL)shouldForwardKeyPathToController:(NSString *)keyPath {
    if (keyPath.length == 0) return NO;
    // Match root key (supports both "username" and nested key paths like "username.length")
    NSRange dotRange = [keyPath rangeOfString:@"."];
    NSString *rootKey = (dotRange.location != NSNotFound) ? [keyPath substringToIndex:dotRange.location] : keyPath;
    return [[NSUserDefaults allDynamicKeys] containsObject:rootKey];
}

- (void)addObserver:(NSObject *)observer
            forKeyPath:(NSString *)keyPath
               options:(NSKeyValueObservingOptions)options
               context:(nullable void *)context {
    if ([self shouldForwardKeyPathToController:keyPath]) {
        NSRange dotRange = [keyPath rangeOfString:@"."];
        NSString *rootKey = (dotRange.location != NSNotFound) ? [keyPath substringToIndex:dotRange.location] : keyPath;
        if ([[NSUserDefaults readonlyGlobalOnlyKeys] containsObject:rootKey]) {
            [self ensureGlobalEnforcementObserverRegistered];
            [self purgeAppDomainOverrideIfPresentForKey:rootKey];
        }
        
        NSUserDefaultsController *controller = [self defaultsController];
        UDKVOForwardingProxy *proxy = [[UDKVOForwardingProxy alloc] initWithObserver:observer
                                                                      defaultsObject:self
                                                                          controller:controller
                                                                     originalKeyPath:keyPath
                                                                             options:options
                                                                             context:context];
        NSMutableArray<UDKVOForwardingProxy *> *proxies = [self forwardingProxies];
        @synchronized (proxies) {
            [proxies addObject:proxy];
        }
        return;
    }
    
    [self addObserver:observer forKeyPath:keyPath options:options context:context];
}

- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)keyPath {
    if ([self shouldForwardKeyPathToController:keyPath]) {
        [self removeForwardingProxyForObserver:observer keyPath:keyPath matchContext:NO context:NULL];
        return;
    }
    [self removeObserver:observer forKeyPath:keyPath];
}

- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)keyPath context:(nullable void *)context {
    if ([self shouldForwardKeyPathToController:keyPath]) {
        [self removeForwardingProxyForObserver:observer keyPath:keyPath matchContext:YES context:context];
        return;
    }
    [self removeObserver:observer forKeyPath:keyPath context:context];
}

- (void)removeForwardingProxyForObserver:(NSObject *)observer
                                    keyPath:(NSString *)keyPath
                               matchContext:(BOOL)matchContext
                                    context:(nullable void *)context {
    UDKVOForwardingProxy *matchedProxy = nil;
    NSMutableArray<UDKVOForwardingProxy *> *proxies = [self forwardingProxies];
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

- (void)enforceGlobalDomainOnlyForReadonlyProperties {
    NSSet<NSString *> *readonlyKeys = [NSUserDefaults readonlyGlobalOnlyKeys];
    if (readonlyKeys.count == 0) return;
    
    [self ensureGlobalEnforcementObserverRegistered];
    for (NSString *key in readonlyKeys) {
        [self purgeAppDomainOverrideIfPresentForKey:key];
    }
}

/// Checks if `key` exists specifically in the application's persistent domain
/// (ignoring NSGlobalDomain and NSRegistrationDomain). If found, removes it so
/// subsequent reads fall through cleanly to NSGlobalDomain.
- (void)purgeAppDomainOverrideIfPresentForKey:(NSString *)key {
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    if (bundleID.length == 0) return;
    
    @synchronized (self) {
        NSDictionary<NSString *, id> *appDomain = [self persistentDomainForName:bundleID];
        if (appDomain[key] != nil) {
            [self removeObjectForKey:key];
        }
    }
}

static const void *kGlobalObserverTokenKey = &kGlobalObserverTokenKey;

- (void)ensureGlobalEnforcementObserverRegistered {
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
            
            for (NSString *key in [NSUserDefaults readonlyGlobalOnlyKeys]) {
                [strongSelf purgeAppDomainOverrideIfPresentForKey:key];
            }
        }];
        
        objc_setAssociatedObject(self, kGlobalObserverTokenKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

#pragma mark - Convenience KVO Block Observation (Auto-Retained & Controller-Backed)
static const void *kStoredObserverTokensKey = &kStoredObserverTokensKey;

- (NSMutableSet<UDBlockObserverToken *> *)storedObserverTokens {
    @synchronized (self) {
        NSMutableSet<UDBlockObserverToken *> *tokens = objc_getAssociatedObject(self, kStoredObserverTokensKey);
        if (!tokens) {
            tokens = [NSMutableSet set];
            objc_setAssociatedObject(self, kStoredObserverTokensKey, tokens, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return tokens;
    }
}

static const void *kAssociatedControllerKey = &kAssociatedControllerKey;

- (NSUserDefaultsController *)defaultsController {
    if (self == [NSUserDefaults standardUserDefaults]) {
        __block NSUserDefaultsController *sharedController = nil;
        UDRunASyncOnMainThread(^{
            sharedController = [NSUserDefaultsController sharedUserDefaultsController];
        });
        return sharedController;
    }
    
    @synchronized (self) {
        NSUserDefaultsController *controller = objc_getAssociatedObject(self, kAssociatedControllerKey);
        if (!controller) {
            __block NSUserDefaultsController *createdController = nil;
            UDRunASyncOnMainThread(^{
                createdController = [[NSUserDefaultsController alloc] initWithDefaults:self initialValues:nil];
            });
            controller = createdController;
            objc_setAssociatedObject(self, kAssociatedControllerKey, controller, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return controller;
    }
}

- (id)observeKey:(NSString *)key
            options:(NSKeyValueObservingOptions)options
             thread:(nullable NSThread *)targetThread
            handler:(void (^)(id _Nullable newValue, id _Nullable oldValue))handler {
    if ([[NSUserDefaults readonlyGlobalOnlyKeys] containsObject:key]) {
        [self ensureGlobalEnforcementObserverRegistered];
        [self purgeAppDomainOverrideIfPresentForKey:key];
    }
    
    NSUserDefaultsController *controller = [self defaultsController];
    UDBlockObserverToken *token = [[UDBlockObserverToken alloc] initWithController:controller
                                                                           keyPath:key
                                                                           options:options
                                                                      targetThread:targetThread
                                                                           handler:handler];
    
    NSMutableSet<UDBlockObserverToken *> *tokens = [self storedObserverTokens];
    @synchronized (tokens) {
        [tokens addObject:token];
    }
    return token;
}

- (id)observeKeyOnMainThread:(NSString *)key
                        options:(NSKeyValueObservingOptions)options
                        handler:(void (^)(id _Nullable newValue, id _Nullable oldValue))handler {
    return [self observeKey:key
                       options:options
                        thread:[NSThread mainThread]
                       handler:handler];
}

- (id)observeKey:(NSString *)key
            options:(NSKeyValueObservingOptions)options
            handler:(void (^)(id _Nullable newValue, id _Nullable oldValue))handler {
    return [self observeKey:key
                       options:options
                        thread:nil
                       handler:handler];
}

- (void)removeObserver:(id)token {
    if ([token isKindOfClass:[UDBlockObserverToken class]]) {
        UDBlockObserverToken *observerToken = (UDBlockObserverToken *)token;
        [observerToken invalidate];
        
        NSMutableSet<UDBlockObserverToken *> *tokens = [self storedObserverTokens];
        @synchronized (tokens) {
            [tokens removeObject:observerToken];
        }
    }
}

- (void)removeAllObservers {
    NSMutableSet<UDBlockObserverToken *> *tokens = [self storedObserverTokens];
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

- (void)registerDefaultsUsingBlock:(void (NS_NOESCAPE ^)(NSUserDefaults *defaults))block {
    if (!block) return;
    UDDefaultsRegistrationProxy *proxy = [[UDDefaultsRegistrationProxy alloc] init];
    block((NSUserDefaults *)proxy);
    
    for (NSString *readonlyKey in [NSUserDefaults readonlyGlobalOnlyKeys]) {
        [proxy.capturedDefaults removeObjectForKey:readonlyKey];
    }
    
    if (proxy.capturedDefaults.count > 0) {
        [self registerDefaults:proxy.capturedDefaults];
    }
}

- (void)resetValueForKey(NSString *)key {
    if (!key) return;
    // NSUserDefaultsController automatically fires KVO on `values.<key>` when the key is removed
    [self removeObjectForKey:key];
}

- (void)resetAllTypedProperties {
    for (NSString *key in [NSUserDefaults readwriteDynamicKeys]) {
        [self resetValueForKeykey];
    }
}

#pragma mark - Dynamic C-Function Accessors (No Manual KVO Boilerplate Needed)

static inline UDPropertyMetadata *MetadataForSelector(SEL _cmd) {
    return [NSUserDefaults selectorMap][NSStringFromSelector(_cmd)];
}

static inline NSString *PrepareRead(NSUserDefaults *self, SEL _cmd) {
    UDPropertyMetadata *meta = MetadataForSelector(_cmd);
    if (meta.isReadonly) {
        [self ensureGlobalEnforcementObserverRegistered];
        [self purgeAppDomainOverrideIfPresentForKey:meta.key];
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

+ (NSSet<NSString *> *)allDynamicKeys {
    static NSSet<NSString *> *allKeys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableSet<NSString *> *set = [NSMutableSet set];
        for (UDPropertyMetadata *meta in [self selectorMap].allValues) {
            [set addObject:meta.key];
        }
        allKeys = [set copy];
    });
    return allKeys;
}

+ (NSSet<NSString *> *)readonlyGlobalOnlyKeys {
    static NSSet<NSString *> *readonlyKeys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableSet<NSString *> *set = [NSMutableSet set];
        for (UDPropertyMetadata *meta in [self selectorMap].allValues) {
            if (meta.isReadonly) {
                [set addObject:meta.key];
            }
        }
        readonlyKeys = [set copy];
    });
    return readonlyKeys;
}

+ (NSSet<NSString *> *)readwriteDynamicKeys {
    static NSSet<NSString *> *readwriteKeys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableSet<NSString *> *set = [NSMutableSet set];
        for (UDPropertyMetadata *meta in [self selectorMap].allValues) {
            if (!meta.isReadonly) {
                [set addObject:meta.key];
            }
        }
        readwriteKeys = [set copy];
    });
    return readwriteKeys;
}

+ (NSDictionary<NSString *, UDPropertyMetadata *> *)selectorMap {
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

#pragma mark - Resolution

+ (BOOL)resolveInstanceMethod:(SEL)sel {
    UDPropertyMetadata *meta = [self selectorMap][NSStringFromSelector(sel)];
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
    return [self resolveInstanceMethod:sel];
}

// Suppress warnings for "unimplemented" properties
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
@end
#pragma clang diagnostic pop
