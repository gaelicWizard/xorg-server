//
//  NSUserDefaults+DynamicProperties.m
//  Xquartz
//
//  Created by John on 12/10/26.
//


#import "NSUserDefaults+DynamicProperties.h"
#import <objc/runtime.h>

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

#pragma mark - Dynamic C-Function Accessors (`self` is now NSUserDefaults *)

static inline NSString *KeyForSelector(SEL _cmd) {
    return [NSUserDefaults ud_selectorMap][NSStringFromSelector(_cmd)].key;
}

static id udObjectGetter(NSUserDefaults *self, SEL _cmd) {
    return [self objectForKey:KeyForSelector(_cmd)];
}
static void udObjectSetter(NSUserDefaults *self, SEL _cmd, id value) {
    NSString *key = KeyForSelector(_cmd);
    if (value) [self setObject:value forKey:key];
    else       [self removeObjectForKey:key];
}

static BOOL udBoolGetter(NSUserDefaults *self, SEL _cmd) {
    return [self boolForKey:KeyForSelector(_cmd)];
}
static void udBoolSetter(NSUserDefaults *self, SEL _cmd, BOOL value) {
    [self setBool:value forKey:KeyForSelector(_cmd)];
}

static int udIntGetter(NSUserDefaults *self, SEL _cmd) {
    return (int)[self integerForKey:KeyForSelector(_cmd)];
}
static void udIntSetter(NSUserDefaults *self, SEL _cmd, int value) {
    [self setInteger:value forKey:KeyForSelector(_cmd)];
}

static NSInteger udIntegerGetter(NSUserDefaults *self, SEL _cmd) {
    return [self integerForKey:KeyForSelector(_cmd)];
}
static void udIntegerSetter(NSUserDefaults *self, SEL _cmd, NSInteger value) {
    [self setInteger:value forKey:KeyForSelector(_cmd)];
}

static float udFloatGetter(NSUserDefaults *self, SEL _cmd) {
    return [self floatForKey:KeyForSelector(_cmd)];
}
static void udFloatSetter(NSUserDefaults *self, SEL _cmd, float value) {
    [self setFloat:value forKey:KeyForSelector(_cmd)];
}

static double udDoubleGetter(NSUserDefaults *self, SEL _cmd) {
    return [self doubleForKey:KeyForSelector(_cmd)];
}
static void udDoubleSetter(NSUserDefaults *self, SEL _cmd, double value) {
    [self setDouble:value forKey:KeyForSelector(_cmd)];
}

#pragma mark - Property Introspection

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
