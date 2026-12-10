//
//  NSUserDefaults+DynamicProperties.m
//  Xquartz
//
//  Created by John on 12/10/26.
//


#import "NSUserDefaults+DynamicProperties.h"
#import <objc/runtime.h>

// Helper container to map a selector to its underlying NSUserDefaults key, type, and readonly status
@interface UDPropertyMetadata : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, assign) char typeEncoding;
@property (nonatomic, assign) BOOL isSetter;
@property (nonatomic, assign) BOOL isReadonly;
@end

@implementation UDPropertyMetadata
@end

// Self-cleaning KVO block observer token supporting:
// 1. Direct NSUserDefaults observation for readwrite properties
// 2. NSUserDefaultsController (`values.<key>`) observation for readonly global-domain properties
// 3. Target NSThread delivery via `-performBlock:` (with safe fallback if target thread has exited)
@interface UDBlockObserverToken : NSObject
@property (nonatomic, weak) id observedObject;
@property (nonatomic, strong, nullable) NSUserDefaultsController *retainedController;
@property (nonatomic, strong, nullable) NSThread *targetThread;
@property (nonatomic, copy) NSString *keyPath;
@property (nonatomic, copy) void (^handler)(id _Nullable newValue, id _Nullable oldValue);
@property (nonatomic, assign) BOOL isRegistered;
@end

@implementation UDBlockObserverToken

static void *kUDBlockObserverContext = &kUDBlockObserverContext;

- (instancetype)initWithObservedObject:(id)observedObject
                    retainedController:(nullable NSUserDefaultsController *)controller
                               keyPath:(NSString *)keyPath
                               options:(NSKeyValueObservingOptions)options
                          targetThread:(nullable NSThread *)targetThread
                               handler:(void (^)(id _Nullable, id _Nullable))handler {
    self = [super init];
    if (self) {
        _observedObject = observedObject;
        _retainedController = controller;
        _keyPath = [keyPath copy];
        _targetThread = targetThread;
        _handler = [handler copy];
        _isRegistered = YES;
        [observedObject addObserver:self forKeyPath:_keyPath options:options context:kUDBlockObserverContext];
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
    
    void (^handlerCopy)(id _Nullable, id _Nullable) = self.handler;
    if (!handlerCopy) {
        return;
    }
    
    id newVal = change[NSKeyValueChangeNewKey];
    if (newVal == [NSNull null]) newVal = nil;
    
    id oldVal = change[NSKeyValueChangeOldKey];
    if (oldVal == [NSNull null]) oldVal = nil;
    
    NSThread *destinationThread = self.targetThread;
    if (!destinationThread || [NSThread currentThread] == destinationThread) {
        handlerCopy(newVal, oldVal);
        return;
    }
    
    // Dispatch onto the target NSThread's run loop using -[NSThread performBlock:]
    // Note: Target NSThread must have a running NSRunLoop for -performBlock: to execute.
    if (!destinationThread.isFinished && !destinationThread.isCancelled) {
        [destinationThread performBlock:^{
            if (self.isRegistered) {
                handlerCopy(newVal, oldVal);
            }
        }];
    }
}

- (void)invalidate {
    @synchronized (self) {
        if (self.isRegistered) {
            [self.observedObject removeObserver:self forKeyPath:self.keyPath context:kUDBlockObserverContext];
            self.isRegistered = NO;
            self.handler = nil;
            self.retainedController = nil;
            self.targetThread = nil;
        }
    }
}

- (void)dealloc {
    [self invalidate];
}

@end

// Proxy object used during `-ud_registerDefaultsUsingBlock:` so callers can set typed
// properties on `NSUserDefaults *` while capturing keys and values into a dictionary.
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

+ (void)load {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class metaClass = object_getClass(self); // +resolveInstanceMethod: is a class method
        SEL originalSEL = @selector(resolveInstanceMethod:);
        SEL swizzledSEL = @selector(ud_resolveInstanceMethod:);
        
        Method originalMethod = class_getClassMethod(self, originalSEL);
        Method swizzledMethod = class_getClassMethod(self, swizzledSEL);
        
        BOOL didAdd = class_addMethod(metaClass,
                                      originalSEL,
                                      method_getImplementation(swizzledMethod),
                                      method_getTypeEncoding(swizzledMethod));
        if (didAdd) {
            class_replaceMethod(metaClass,
                                swizzledSEL,
                                method_getImplementation(originalMethod),
                                method_getTypeEncoding(originalMethod));
        } else {
            method_exchangeImplementations(originalMethod, swizzledMethod);
        }
    });
}

#pragma mark - Global-Domain-Only (Readonly Property) Enforcement

- (void)ud_enforceGlobalDomainOnlyForReadonlyProperties {
    NSSet<NSString *> *readonlyKeys = [NSUserDefaults ud_readonlyGlobalOnlyKeys];
    if (readonlyKeys.count == 0) return;
    
    [self ud_ensureGlobalEnforcementObserverRegistered];
    for (NSString *key in readonlyKeys) {
        [self ud_purgeAppDomainOverrideIfPresentForKey:key notifyKVO:YES];
    }
}

/// Checks if `key` exists specifically in the application's persistent domain
/// (ignoring NSGlobalDomain and NSRegistrationDomain). If found, removes it so
/// subsequent reads fall through cleanly to NSGlobalDomain.
- (void)ud_purgeAppDomainOverrideIfPresentForKey:(NSString *)key notifyKVO:(BOOL)notifyKVO {
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    if (bundleID.length == 0) return;
    
    NSDictionary<NSString *, id> *appDomain = [self persistentDomainForName:bundleID];
    if (appDomain[key] != nil) {
        if (notifyKVO) {
            [self willChangeValueForKey:key];
            [self removeObjectForKey:key];
            [self didChangeValueForKey:key];
        } else {
            [self removeObjectForKey:key];
        }
    }
}

/// Registers a targeted observer when readonly (NSGlobalDomain-only) properties exist,
/// catching external writes (e.g. `defaults write <bundleID> <key> ...` or direct `setObject:forKey:`)
/// and immediately stripping them from the app domain.
- (void)ud_ensureGlobalEnforcementObserverRegistered {
    static const void *kGlobalObserverTokenKey = &kGlobalObserverTokenKey;
    if (objc_getAssociatedObject(self, kGlobalObserverTokenKey)) {
        return;
    }
    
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
                [strongSelf ud_purgeAppDomainOverrideIfPresentForKey:key notifyKVO:YES];
            }
        }];
        
        objc_setAssociatedObject(self, kGlobalObserverTokenKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

#pragma mark - Convenience KVO Block Observation (Auto-Retained & Thread-Routed)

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

/// Returns the shared NSUserDefaultsController for standardUserDefaults, or a dedicated
/// associated NSUserDefaultsController when observing a custom suite instance.
- (NSUserDefaultsController *)ud_defaultsController {
    if (self == [NSUserDefaults standardUserDefaults]) {
        return [NSUserDefaultsController sharedUserDefaultsController];
    }
    
    static const void *kAssociatedControllerKey = &kAssociatedControllerKey;
    @synchronized (self) {
        NSUserDefaultsController *controller = objc_getAssociatedObject(self, kAssociatedControllerKey);
        if (!controller) {
            controller = [[NSUserDefaultsController alloc] initWithDefaults:self initialValues:nil];
            objc_setAssociatedObject(self, kAssociatedControllerKey, controller, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return controller;
    }
}

- (id)ud_observeKey:(NSString *)key
            options:(NSKeyValueObservingOptions)options
             thread:(nullable NSThread *)targetThread
            handler:(void (^)(id _Nullable newValue, id _Nullable oldValue))handler {
    BOOL isReadonlyGlobalKey = [[NSUserDefaults ud_readonlyGlobalOnlyKeys] containsObject:key];
    UDBlockObserverToken *token = nil;
    
    if (isReadonlyGlobalKey) {
        // Ensure app-domain overrides are purged and watched so NSUserDefaultsController
        // surfaces the NSGlobalDomain value on initial read and external changes.
        [self ud_ensureGlobalEnforcementObserverRegistered];
        [self ud_purgeAppDomainOverrideIfPresentForKey:key notifyKVO:NO];
        
        NSUserDefaultsController *controller = [self ud_defaultsController];
        NSString *controllerKeyPath = [NSString stringWithFormat:@"values.%@", key];
        token = [[UDBlockObserverToken alloc] initWithObservedObject:controller
                                                  retainedController:controller
                                                             keyPath:controllerKeyPath
                                                             options:options
                                                        targetThread:targetThread
                                                             handler:handler];
    } else {
        token = [[UDBlockObserverToken alloc] initWithObservedObject:self
                                                  retainedController:nil
                                                             keyPath:key
                                                             options:options
                                                        targetThread:targetThread
                                                             handler:handler];
    }
    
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
    
    // Strip any readonly (NSGlobalDomain-only) keys so NSRegistrationDomain never shadows NSGlobalDomain
    for (NSString *readonlyKey in [NSUserDefaults ud_readonlyGlobalOnlyKeys]) {
        [proxy.capturedDefaults removeObjectForKey:readonlyKey];
    }
    
    if (proxy.capturedDefaults.count > 0) {
        [self registerDefaults:proxy.capturedDefaults];
    }
}

- (void)ud_resetValueForKey:(NSString *)key {
    if (!key) return;
    [self willChangeValueForKey:key];
    [self removeObjectForKey:key];
    [self didChangeValueForKey:key];
}

- (void)ud_resetAllDynamicProperties {
    for (NSString *key in [NSUserDefaults ud_readwriteDynamicKeys]) {
        [self ud_resetValueForKey:key];
    }
}

#pragma mark - Dynamic C-Function Accessors with KVO (`self` is NSUserDefaults *)

static inline UDPropertyMetadata *MetadataForSelector(SEL _cmd) {
    return [NSUserDefaults ud_selectorMap][NSStringFromSelector(_cmd)];
}

static inline NSString *PrepareRead(NSUserDefaults *self, SEL _cmd) {
    UDPropertyMetadata *meta = MetadataForSelector(_cmd);
    if (meta.isReadonly) {
        [self ud_ensureGlobalEnforcementObserverRegistered];
        [self ud_purgeAppDomainOverrideIfPresentForKey:meta.key notifyKVO:NO];
    }
    return meta.key;
}

// Objects (@)
static id udObjectGetter(NSUserDefaults *self, SEL _cmd) {
    NSString *key = PrepareRead(self, _cmd);
    return [self objectForKey:key];
}
static void udObjectSetter(NSUserDefaults *self, SEL _cmd, id value) {
    NSString *key = MetadataForSelector(_cmd).key;
    [self willChangeValueForKey:key];
    if (value) [self setObject:value forKey:key];
    else       [self removeObjectForKey:key];
    [self didChangeValueForKey:key];
}

// BOOL (B on 64-bit macOS)
static BOOL udBoolGetter(NSUserDefaults *self, SEL _cmd) {
    NSString *key = PrepareRead(self, _cmd);
    return [self boolForKey:key];
}
static void udBoolSetter(NSUserDefaults *self, SEL _cmd, BOOL value) {
    NSString *key = MetadataForSelector(_cmd).key;
    [self willChangeValueForKey:key];
    [self setBool:value forKey:key];
    [self didChangeValueForKey:key];
}

// int / 32-bit integers (i)
static int udIntGetter(NSUserDefaults *self, SEL _cmd) {
    NSString *key = PrepareRead(self, _cmd);
    return (int)[self integerForKey:key];
}
static void udIntSetter(NSUserDefaults *self, SEL _cmd, int value) {
    NSString *key = MetadataForSelector(_cmd).key;
    [self willChangeValueForKey:key];
    [self setInteger:value forKey:key];
    [self didChangeValueForKey:key];
}

// NSInteger / long / 64-bit integers (q)
static NSInteger udIntegerGetter(NSUserDefaults *self, SEL _cmd) {
    NSString *key = PrepareRead(self, _cmd);
    return [self integerForKey:key];
}
static void udIntegerSetter(NSUserDefaults *self, SEL _cmd, NSInteger value) {
    NSString *key = MetadataForSelector(_cmd).key;
    [self willChangeValueForKey:key];
    [self setInteger:value forKey:key];
    [self didChangeValueForKey:key];
}

// float (f)
static float udFloatGetter(NSUserDefaults *self, SEL _cmd) {
    NSString *key = PrepareRead(self, _cmd);
    return [self floatForKey:key];
}
static void udFloatSetter(NSUserDefaults *self, SEL _cmd, float value) {
    NSString *key = MetadataForSelector(_cmd).key;
    [self willChangeValueForKey:key];
    [self setFloat:value forKey:key];
    [self didChangeValueForKey:key];
}

// double / CGFloat (d)
static double udDoubleGetter(NSUserDefaults *self, SEL _cmd) {
    NSString *key = PrepareRead(self, _cmd);
    return [self doubleForKey:key];
}
static void udDoubleSetter(NSUserDefaults *self, SEL _cmd, double value) {
    NSString *key = MetadataForSelector(_cmd).key;
    [self willChangeValueForKey:key];
    [self setDouble:value forKey:key];
    [self didChangeValueForKey:key];
}

#pragma mark - Property Introspection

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
        // Finds ALL properties declared on NSUserDefaults across ALL categories
        objc_property_t *properties = class_copyPropertyList(self, &propCount);
        
        for (unsigned int i = 0; i < propCount; i++) {
            objc_property_t prop = properties[i];
            
            // Skip any built-in NSUserDefaults properties that already have real methods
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
