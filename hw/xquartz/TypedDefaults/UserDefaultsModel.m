#import "UserDefaultsModel.h"
#import <objc/runtime.h>

// Helper container to map a selector to its underlying NSUserDefaults key and type
@interface UDPropertyMetadata : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, assign) char typeEncoding;
@property (nonatomic, assign) BOOL isSetter;
@end

@implementation UDPropertyMetadata
@end

@implementation UserDefaultsModel

- (instancetype)init {
    return [self initWithUserDefaults:[NSUserDefaults standardUserDefaults] keyPrefix:nil];
}

- (instancetype)initWithKeyPrefix:(nullable NSString *)keyPrefix {
    return [self initWithUserDefaults:[NSUserDefaults standardUserDefaults] keyPrefix:keyPrefix];
}

- (instancetype)initWithUserDefaults:(NSUserDefaults *)userDefaults keyPrefix:(nullable NSString *)keyPrefix {
    self = [super init];
    if (self) {
        _userDefaults = userDefaults;
        _keyPrefix = [keyPrefix copy];
    }
    return self;
}

#pragma mark - Key Resolution

static inline NSString *DefaultsKeyForSelector(UserDefaultsModel *self, SEL _cmd) {
    NSDictionary<NSString *, UDPropertyMetadata *> *map = [self.class selectorMap];
    UDPropertyMetadata *meta = map[NSStringFromSelector(_cmd)];
    if (self.keyPrefix.length > 0) {
        return [NSString stringWithFormat:@"%@%@", self.keyPrefix, meta.key];
    }
    return meta.key;
}

#pragma mark - Dynamic C-Function Accessors

// Objects (@)
static id udObjectGetter(UserDefaultsModel *self, SEL _cmd) {
    return [self.userDefaults objectForKey:DefaultsKeyForSelector(self, _cmd)];
}
static void udObjectSetter(UserDefaultsModel *self, SEL _cmd, id value) {
    NSString *key = DefaultsKeyForSelector(self, _cmd);
    if (value) {
        [self.userDefaults setObject:value forKey:key];
    } else {
        [self.userDefaults removeObjectForKey:key];
    }
}

// BOOL (B on 64-bit macOS)
static BOOL udBoolGetter(UserDefaultsModel *self, SEL _cmd) {
    return [self.userDefaults boolForKey:DefaultsKeyForSelector(self, _cmd)];
}
static void udBoolSetter(UserDefaultsModel *self, SEL _cmd, BOOL value) {
    [self.userDefaults setBool:value forKey:DefaultsKeyForSelector(self, _cmd)];
}

// int / 32-bit integers (i)
static int udIntGetter(UserDefaultsModel *self, SEL _cmd) {
    return (int)[self.userDefaults integerForKey:DefaultsKeyForSelector(self, _cmd)];
}
static void udIntSetter(UserDefaultsModel *self, SEL _cmd, int value) {
    [self.userDefaults setInteger:value forKey:DefaultsKeyForSelector(self, _cmd)];
}

// NSInteger / long / 64-bit integers (q)
static NSInteger udIntegerGetter(UserDefaultsModel *self, SEL _cmd) {
    return [self.userDefaults integerForKey:DefaultsKeyForSelector(self, _cmd)];
}
static void udIntegerSetter(UserDefaultsModel *self, SEL _cmd, NSInteger value) {
    [self.userDefaults setInteger:value forKey:DefaultsKeyForSelector(self, _cmd)];
}

// float (f)
static float udFloatGetter(UserDefaultsModel *self, SEL _cmd) {
    return [self.userDefaults floatForKey:DefaultsKeyForSelector(self, _cmd)];
}
static void udFloatSetter(UserDefaultsModel *self, SEL _cmd, float value) {
    [self.userDefaults setFloat:value forKey:DefaultsKeyForSelector(self, _cmd)];
}

// double / CGFloat (d)
static double udDoubleGetter(UserDefaultsModel *self, SEL _cmd) {
    return [self.userDefaults doubleForKey:DefaultsKeyForSelector(self, _cmd)];
}
static void udDoubleSetter(UserDefaultsModel *self, SEL _cmd, double value) {
    [self.userDefaults setDouble:value forKey:DefaultsKeyForSelector(self, _cmd)];
}

#pragma mark - Property Introspection & Caching

+ (NSDictionary<NSString *, UDPropertyMetadata *> *)selectorMap {
    // Store a separate selector cache per subclass using associated objects
    static const void *kSelectorMapKey = &kSelectorMapKey;
    NSMutableDictionary<NSString *, UDPropertyMetadata *> *map = objc_getAssociatedObject(self, kSelectorMapKey);
    if (map) {
        return map;
    }
    
    map = [NSMutableDictionary dictionary];
    unsigned int propCount = 0;
    // class_copyPropertyList automatically includes properties declared in categories on `self`
    objc_property_t *properties = class_copyPropertyList(self, &propCount);
    
    for (unsigned int i = 0; i < propCount; i++) {
        objc_property_t prop = properties[i];
        
        // Skip properties that are read-only or dynamic? No, category properties have no 'D' attribute,
        // and we want to handle both readwrite and readonly properties.
        char *typeEncoding = property_copyAttributeValue(prop, "T");
        if (!typeEncoding) continue;
        char typeChar = typeEncoding[0];
        free(typeEncoding);
        
        NSString *propName = @(property_getName(prop));
        
        // 1. Determine Getter Name (check for custom getter=...)
        char *customGetter = property_copyAttributeValue(prop, "G");
        NSString *getterName = customGetter ? @(customGetter) : propName;
        if (customGetter) free(customGetter);
        
        UDPropertyMetadata *getterMeta = [[UDPropertyMetadata alloc] init];
        getterMeta.key = propName;
        getterMeta.typeEncoding = typeChar;
        getterMeta.isSetter = NO;
        map[getterName] = getterMeta;
        
        // 2. Determine Setter Name (unless readonly 'R')
        char *readonlyAttr = property_copyAttributeValue(prop, "R");
        if (!readonlyAttr) {
            char *customSetter = property_copyAttributeValue(prop, "S");
            NSString *setterName = nil;
            if (customSetter) {
                setterName = @(customSetter);
                free(customSetter);
            } else {
                NSString *firstCap = [[propName substringToIndex:1] uppercaseString];
                NSString *rest = [propName substringFromIndex:1];
                setterName = [NSString stringWithFormat:@"set%@%@:", firstCap, rest];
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
    
    if (properties) {
        free(properties);
    }
    
    objc_setAssociatedObject(self, kSelectorMapKey, [map copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return map;
}

#pragma mark - Runtime Method Resolution

+ (BOOL)resolveInstanceMethod:(SEL)sel {
    NSString *selName = NSStringFromSelector(sel);
    UDPropertyMetadata *meta = [self selectorMap][selName];
    
    if (!meta) {
        return [super resolveInstanceMethod:sel];
    }
    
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
        default:
            NSLog(@"[UserDefaultsModel] Unsupported property type encoding '%c' for selector %@", meta.typeEncoding, selName);
            break;
    }
    
    return [super resolveInstanceMethod:sel];
}

@end
