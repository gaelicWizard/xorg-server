//
//  NSUserDefaults+DynamicProperties.m
//  Xquartz
//
//  Created by John on 12/10/26.
//


#import "NSUserDefaults+DynamicProperties.h"
#import <objc/runtime.h>

// Helper container to map a selector to its underlying NSUserDefaults key and type
@interface UDPropertyMetadata : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, assign) char typeEncoding;
@property (nonatomic, assign) BOOL isSetter;
@end

@implementation UDPropertyMetadata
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

#pragma mark - External Change Observation (For KVO & Cocoa Bindings)

/// Lazily registers each NSUserDefaults instance to watch external modifications
/// and fire KVO notifications if any dynamic property changed outside its setter.
- (void)ud_ensureExternalChangeObserverRegistered {
    static const void *kObserverRegisteredKey = &kObserverRegisteredKey;
    if (objc_getAssociatedObject(self, kObserverRegisteredKey)) {
        return;
    }
    
    @synchronized (self) {
        if (objc_getAssociatedObject(self, kObserverRegisteredKey)) {
            return;
        }
        
        // Snapshot current values for all dynamic keys
        NSMutableDictionary<NSString *, id> *snapshot = [NSMutableDictionary dictionary];
        for (NSString *key in [NSUserDefaults ud_allDynamicKeys]) {
            id val = [self objectForKey:key];
            snapshot[key] = val ?: [NSNull null];
        }
        
        static const void *kSnapshotKey = &kSnapshotKey;
        objc_setAssociatedObject(self, kSnapshotKey, snapshot, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        
        __weak typeof(self) weakSelf = self;
        id token = [[NSNotificationCenter defaultCenter] addObserverForName:NSUserDefaultsDidChangeNotification
                                                                   object:self
                                                                    queue:nil
                                                               usingBlock:^(NSNotification * _Nonnull note) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf ud_syncExternalChangesWithSnapshot:snapshot];
        }];
        
        objc_setAssociatedObject(self, kObserverRegisteredKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

- (void)ud_syncExternalChangesWithSnapshot:(NSMutableDictionary<NSString *, id> *)snapshot {
    @synchronized (snapshot) {
        for (NSString *key in [NSUserDefaults ud_allDynamicKeys]) {
            id currentVal = [self objectForKey:key] ?: [NSNull null];
            id cachedVal = snapshot[key];
            
            if (![currentVal isEqual:cachedVal]) {
                // Ensure KVO fires on the main thread if Cocoa Bindings are observing UI
                void (^notifyBlock)(void) = ^{
                    [self willChangeValueForKey:key];
                    snapshot[key] = currentVal;
                    [self didChangeValueForKey:key];
                };
                
                if ([NSThread isMainThread]) {
                    notifyBlock();
                } else {
                    dispatch_async(dispatch_get_main_queue(), notifyBlock);
                }
            }
        }
    }
}

- (void)ud_updateSnapshotValue:(nullable id)value forKey:(NSString *)key {
    static const void *kSnapshotKey = &kSnapshotKey;
    NSMutableDictionary<NSString *, id> *snapshot = objc_getAssociatedObject(self, kSnapshotKey);
    if (snapshot) {
        @synchronized (snapshot) {
            snapshot[key] = value ?: [NSNull null];
        }
    }
}

#pragma mark - Dynamic C-Function Accessors with KVO (`self` is NSUserDefaults *)

static inline NSString *KeyForSelector(SEL _cmd) {
    return [NSUserDefaults ud_selectorMap][NSStringFromSelector(_cmd)].key;
}

// Objects (@)
static id udObjectGetter(NSUserDefaults *self, SEL _cmd) {
    [self ud_ensureExternalChangeObserverRegistered];
    return [self objectForKey:KeyForSelector(_cmd)];
}
static void udObjectSetter(NSUserDefaults *self, SEL _cmd, id value) {
    [self ud_ensureExternalChangeObserverRegistered];
    NSString *key = KeyForSelector(_cmd);
    [self willChangeValueForKey:key];
    [self ud_updateSnapshotValue:value forKey:key];
    if (value) [self setObject:value forKey:key];
    else       [self removeObjectForKey:key];
    [self didChangeValueForKey:key];
}

// BOOL (B on 64-bit macOS)
static BOOL udBoolGetter(NSUserDefaults *self, SEL _cmd) {
    [self ud_ensureExternalChangeObserverRegistered];
    return [self boolForKey:KeyForSelector(_cmd)];
}
static void udBoolSetter(NSUserDefaults *self, SEL _cmd, BOOL value) {
    [self ud_ensureExternalChangeObserverRegistered];
    NSString *key = KeyForSelector(_cmd);
    [self willChangeValueForKey:key];
    [self ud_updateSnapshotValue:@(value) forKey:key];
    [self setBool:value forKey:key];
    [self didChangeValueForKey:key];
}

// int / 32-bit integers (i)
static int udIntGetter(NSUserDefaults *self, SEL _cmd) {
    [self ud_ensureExternalChangeObserverRegistered];
    return (int)[self integerForKey:KeyForSelector(_cmd)];
}
static void udIntSetter(NSUserDefaults *self, SEL _cmd, int value) {
    [self ud_ensureExternalChangeObserverRegistered];
    NSString *key = KeyForSelector(_cmd);
    [self willChangeValueForKey:key];
    [self ud_updateSnapshotValue:@(value) forKey:key];
    [self setInteger:value forKey:key];
    [self didChangeValueForKey:key];
}

// NSInteger / long / 64-bit integers (q)
static NSInteger udIntegerGetter(NSUserDefaults *self, SEL _cmd) {
    [self ud_ensureExternalChangeObserverRegistered];
    return [self integerForKey:KeyForSelector(_cmd)];
}
static void udIntegerSetter(NSUserDefaults *self, SEL _cmd, NSInteger value) {
    [self ud_ensureExternalChangeObserverRegistered];
    NSString *key = KeyForSelector(_cmd);
    [self willChangeValueForKey:key];
    [self ud_updateSnapshotValue:@(value) forKey:key];
    [self setInteger:value forKey:key];
    [self didChangeValueForKey:key];
}

// float (f)
static float udFloatGetter(NSUserDefaults *self, SEL _cmd) {
    [self ud_ensureExternalChangeObserverRegistered];
    return [self floatForKey:KeyForSelector(_cmd)];
}
static void udFloatSetter(NSUserDefaults *self, SEL _cmd, float value) {
    [self ud_ensureExternalChangeObserverRegistered];
    NSString *key = KeyForSelector(_cmd);
    [self willChangeValueForKey:key];
    [self ud_updateSnapshotValue:@(value) forKey:key];
    [self setFloat:value forKey:key];
    [self didChangeValueForKey:key];
}

// double / CGFloat (d)
static double udDoubleGetter(NSUserDefaults *self, SEL _cmd) {
    [self ud_ensureExternalChangeObserverRegistered];
    return [self doubleForKey:KeyForSelector(_cmd)];
}
static void udDoubleSetter(NSUserDefaults *self, SEL _cmd, double value) {
    [self ud_ensureExternalChangeObserverRegistered];
    NSString *key = KeyForSelector(_cmd);
    [self willChangeValueForKey:key];
    [self ud_updateSnapshotValue:@(value) forKey:key];
    [self setDouble:value forKey:key];
    [self didChangeValueForKey:key];
}

#pragma mark - Property Introspection

+ (NSSet<NSString *> *)ud_allDynamicKeys {
    static NSSet<NSString *> *keys = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableSet<NSString *> *set = [NSMutableSet set];
        for (UDPropertyMetadata *meta in [self ud_selectorMap].allValues) {
            [set addObject:meta.key];
        }
        keys = [set copy];
    });
    return keys;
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
            
            UDPropertyMetadata *getterMeta = [[UDPropertyMetadata alloc] init];
            getterMeta.key = propName;
            getterMeta.typeEncoding = typeChar;
            getterMeta.isSetter = NO;
            map[getterName] = getterMeta;
            
            char *readonlyAttr = property_copyAttributeValue(prop, "R");
            if (!readonlyAttr) {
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
                map[setterName] = setterMeta;
            } else {
                free(readonlyAttr);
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
