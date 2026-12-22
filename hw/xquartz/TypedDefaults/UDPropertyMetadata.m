//
//  UDPropertyMetadata.m
//  Xquartz
//
//  Created by John D Pell on 12/10/26.
//  Copyright © 2026 gaelicWizard.llc. All rights reserved.
//

#import "UDPropertyMetadata.h"
#import <objc/runtime.h>
#import <ctype.h>
#import <string.h>

typedef NS_ENUM(NSInteger, UDPropertyKind) {
    UDPropertyKindObject = 0, // id or typed plist object verified via _objectClass
    UDPropertyKindString,     // NSString (uses -stringForKey: / -stringValue coercion)
    UDPropertyKindURL,        // NSURL (uses -URLForKey: / -setURL:forKey:)
    UDPropertyKindBool,
    UDPropertyKindInteger,
    UDPropertyKindUnsignedInteger,
    UDPropertyKindFloat,
    UDPropertyKindDouble,
};

@implementation UDPropertyMetadata {
    UDPropertyKind _kind;
    Class _Nullable _objectClass;
    const char *_encoding;
    SEL _getterSelector;
    SEL _Nullable _setterSelector;
}

_Static_assert(sizeof(long) == sizeof(NSInteger) &&
               sizeof(long long) == sizeof(NSInteger) &&
               sizeof(unsigned long) == sizeof(NSUInteger) &&
               sizeof(unsigned long long) == sizeof(NSUInteger),
               "NSInteger and NSUInteger must match long and long long widths on LP64.");

#pragma mark - Property Parsing

static NSSet<NSString *> *sPlistClasses = nil;
static const struct {
    const char *encoding;
    UDPropertyKind kind;
} kScalarTypes[] = {
    { "B", UDPropertyKindBool },            // BOOL (arm64)
    { "c", UDPropertyKindBool },            // BOOL (x86_64)
    { "l", UDPropertyKindInteger },         // long / NSInteger
    { "L", UDPropertyKindUnsignedInteger }, // unsigned long / NSUInteger
    { "q", UDPropertyKindInteger },         // long long
    { "Q", UDPropertyKindUnsignedInteger }, // unsigned long long
    { "f", UDPropertyKindFloat },
    { "d", UDPropertyKindDouble },
};

+ (void)initialize {
    if (self == [UDPropertyMetadata class]) {
        sPlistClasses = [NSSet setWithObjects:@"NSData", @"NSDate", @"NSNumber", @"NSArray", @"NSDictionary", nil];
    }
}

+ (nullable SEL)defaultSetterSelectorForKey:(NSString *)key {
    if (key.length == 0) {
        return NULL;
    }
    unichar c = [key characterAtIndex:0];
    NSString *head = (c < 128)
        ? [NSString stringWithFormat:@"%c", toupper((unsigned char)c)]
        : [[key substringToIndex:1] uppercaseString];
    return NSSelectorFromString([NSString stringWithFormat:@"set%@%@:", head, [key substringFromIndex:1]]);
}

- (BOOL)parseTypeAttribute:(const char * _Nullable)typeAttr {
    if (!typeAttr || typeAttr[0] == '\0') {
        return NO;
    }

    if (strcmp(typeAttr, "@") == 0) {
        _kind = UDPropertyKindObject;
        _encoding = "@";
        _objectClass = Nil;
        return YES;
    }

    size_t len = strlen(typeAttr);
    if (len > 3 && typeAttr[0] == '@' && typeAttr[1] == '"' && typeAttr[len - 1] == '"') {
        NSString *className = [[NSString alloc] initWithBytes:typeAttr + 2
                                                       length:len - 3
                                                     encoding:NSUTF8StringEncoding];
        if ([className isEqualToString:@"NSString"]) {
            _kind = UDPropertyKindString;
            _encoding = "@";
            _objectClass = Nil;
            return YES;
        }
        if ([className isEqualToString:@"NSURL"]) {
            _kind = UDPropertyKindURL;
            _encoding = "@";
            _objectClass = Nil;
            return YES;
        }
        if ([sPlistClasses containsObject:className]) {
            _kind = UDPropertyKindObject;
            _encoding = "@";
            _objectClass = NSClassFromString(className);
            return YES;
        }
        return NO;
    }

    for (size_t i = 0; i < sizeof(kScalarTypes) / sizeof(kScalarTypes[0]); i++) {
        if (strcmp(typeAttr, kScalarTypes[i].encoding) == 0) {
            _kind = kScalarTypes[i].kind;
            _encoding = kScalarTypes[i].encoding;
            _objectClass = Nil;
            return YES;
        }
    }
    return NO;
}

- (nullable instancetype)initWithProperty:(objc_property_t)prop
                          existingMethods:(NSSet<NSString *> *)existingMethods {
    const char *rawName = property_getName(prop);
    char *typeAttr = property_copyAttributeValue(prop, "T");
    char *readonlyAttr = property_copyAttributeValue(prop, "R");
    char *getterAttr = property_copyAttributeValue(prop, "G");
    char *setterAttr = property_copyAttributeValue(prop, "S");

    UDPropertyMetadata *result = nil;
    if (rawName) {
        SEL getterSelector = getterAttr ? sel_registerName(getterAttr) : sel_registerName(rawName);
        if (![existingMethods containsObject:NSStringFromSelector(getterSelector)] && (self = [super init])) {
            if ([self parseTypeAttribute:typeAttr]) {
                _key = [NSString stringWithUTF8String:rawName];
                _readonly = (readonlyAttr != NULL);
                _getterSelector = getterSelector;
                if (!_readonly) {
                    _setterSelector = setterAttr
                        ? sel_registerName(setterAttr)
                        : [[self class] defaultSetterSelectorForKey:_key];
                }
                result = self;
            } else {
                NSLog(@"[TypedProperties] Ignoring property '%s' with unsupported type encoding '%s'.",
                      rawName, typeAttr ?: "(null)");
            }
        }
    }

    free(typeAttr);
    free(readonlyAttr);
    free(getterAttr);
    free(setterAttr);
    return result;
}

#pragma mark - Metadata Table

static NSDictionary<NSString *, UDPropertyMetadata *> *sMetadataBySelector = nil;
static NSSet<NSString *> *sAllKeys = nil;
static NSSet<NSString *> *sReadonlyKeys = nil;

+ (void)ensureMetadataBuilt {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableDictionary<NSString *, UDPropertyMetadata *> *bySelector = [NSMutableDictionary dictionary];
        NSMutableSet<NSString *> *allKeys = [NSMutableSet set];
        NSMutableSet<NSString *> *readonlyKeys = [NSMutableSet set];

        // Inspect method lists directly without calling class_getInstanceMethod, which triggers +resolveInstanceMethod:.
        NSMutableSet<NSString *> *existingMethods = [NSMutableSet set];
        for (Class cls = [NSUserDefaults class]; cls != Nil; cls = class_getSuperclass(cls)) {
            unsigned int methodCount = 0;
            Method *methods = class_copyMethodList(cls, &methodCount);
            for (unsigned int i = 0; i < methodCount; i++) {
                [existingMethods addObject:NSStringFromSelector(method_getName(methods[i]))];
            }
            free(methods);
        }

        unsigned int count = 0;
        objc_property_t *props = class_copyPropertyList([NSUserDefaults class], &count);
        for (unsigned int i = 0; i < count; i++) {
            UDPropertyMetadata *meta = [[self alloc] initWithProperty:props[i]
                                                      existingMethods:existingMethods];
            if (!meta || [allKeys containsObject:meta.key]) {
                continue;
            }
            [allKeys addObject:meta.key];
            if (meta.isReadonly) {
                [readonlyKeys addObject:meta.key];
            }
            if (meta->_getterSelector) {
                NSString *selName = NSStringFromSelector(meta->_getterSelector);
                if (!bySelector[selName]) {
                    bySelector[selName] = meta;
                }
            }
            if (meta->_setterSelector) {
                NSString *selName = NSStringFromSelector(meta->_setterSelector);
                if (!bySelector[selName]) {
                    bySelector[selName] = meta;
                }
            }
        }
        free(props);

        sMetadataBySelector = [bySelector copy];
        sAllKeys = [allKeys copy];
        sReadonlyKeys = [readonlyKeys copy];
    });
}

+ (nullable instancetype)metadataForSelector:(SEL)selector {
    if (!selector) {
        return nil;
    }
    [self ensureMetadataBuilt];
    return sMetadataBySelector[NSStringFromSelector(selector)];
}

+ (BOOL)hasPropertyForKey:(NSString *)key {
    if (key.length == 0) {
        return NO;
    }
    [self ensureMetadataBuilt];
    return [sAllKeys containsObject:key];
}

+ (NSSet<NSString *> *)readonlyKeys {
    [self ensureMetadataBuilt];
    return sReadonlyKeys;
}

#pragma mark - Dynamic Accessor Generation

- (IMP)getterIMP {
    NSString *key = _key;
    Class expectedClass = _objectClass;

    switch (_kind) {
        case UDPropertyKindObject:
            return imp_implementationWithBlock(^id _Nullable (NSUserDefaults *d) {
                id obj = [d objectForKey:key];
                return (!expectedClass || [obj isKindOfClass:expectedClass]) ? obj : nil;
            });
        case UDPropertyKindString:
            return imp_implementationWithBlock(^NSString * _Nullable (NSUserDefaults *d) {
                return [d stringForKey:key];
            });
        case UDPropertyKindURL:
            return imp_implementationWithBlock(^NSURL * _Nullable (NSUserDefaults *d) {
                return [d URLForKey:key];
            });
        case UDPropertyKindBool:
            return imp_implementationWithBlock(^BOOL(NSUserDefaults *d) {
                return [d boolForKey:key];
            });
        case UDPropertyKindInteger:
            return imp_implementationWithBlock(^NSInteger(NSUserDefaults *d) {
                return [d integerForKey:key];
            });
        case UDPropertyKindUnsignedInteger:
            return imp_implementationWithBlock(^NSUInteger(NSUserDefaults *d) {
                // Preserve unsigned values > NSIntegerMax from NSNumber while retaining string coercion via -integerForKey:.
                id obj = [d objectForKey:key];
                return [obj isKindOfClass:[NSNumber class]] ? [obj unsignedLongLongValue] : (NSUInteger)[d integerForKey:key];
            });
        case UDPropertyKindFloat:
            return imp_implementationWithBlock(^float(NSUserDefaults *d) {
                return [d floatForKey:key];
            });
        case UDPropertyKindDouble:
            return imp_implementationWithBlock(^double(NSUserDefaults *d) {
                return [d doubleForKey:key];
            });
    }
}

- (nullable IMP)setterIMP {
    if (_readonly) {
        return NULL;
    }

    NSString *key = _key;
    switch (_kind) {
        case UDPropertyKindObject:
        case UDPropertyKindString:
            return imp_implementationWithBlock(^(NSUserDefaults *d, id _Nullable value) {
                [d setObject:value
                      forKey:key];
            });
        case UDPropertyKindURL:
            return imp_implementationWithBlock(^(NSUserDefaults *d, NSURL * _Nullable value) {
                [d setURL:value
                   forKey:key];
            });
        case UDPropertyKindBool:
            return imp_implementationWithBlock(^(NSUserDefaults *d, BOOL value) {
                [d setObject:@(value)
                      forKey:key];
            });
        case UDPropertyKindInteger:
            return imp_implementationWithBlock(^(NSUserDefaults *d, NSInteger value) {
                [d setObject:@(value)
                      forKey:key];
            });
        case UDPropertyKindUnsignedInteger:
            return imp_implementationWithBlock(^(NSUserDefaults *d, NSUInteger value) {
                [d setObject:@(value)
                      forKey:key];
            });
        case UDPropertyKindFloat:
            return imp_implementationWithBlock(^(NSUserDefaults *d, float value) {
                [d setObject:@(value)
                      forKey:key];
            });
        case UDPropertyKindDouble:
            return imp_implementationWithBlock(^(NSUserDefaults *d, double value) {
                [d setObject:@(value)
                      forKey:key];
            });
    }
}

- (BOOL)installMethodOnClass:(Class)cls
                    selector:(SEL)selector
                 settersOnly:(BOOL)settersOnly {
    BOOL isSetter = (selector == _setterSelector);
    if (settersOnly && !isSetter) {
        return NO;
    }
    IMP imp = isSetter ? [self setterIMP] : [self getterIMP];
    if (!imp) {
        return NO;
    }

    char encoding[16];
    snprintf(encoding, sizeof(encoding), isSetter ? "v@:%s" : "%s@:", _encoding);
    return class_addMethod(cls, selector, imp, encoding);
}

@end
