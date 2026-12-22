//
//  NSUserDefaults+TypedProperties.m
//  Xquartz
//
//  Created by John D Pell on 12/10/26.
//  Copyright © 2026 gaelicWizard.llc. All rights reserved.
//

#import "NSUserDefaults+TypedProperties.h"
#import "UDPropertyMetadata.h"

NSErrorDomain const UDTypedPropertiesErrorDomain = @"org.xquartz.TypedDefaults";

#pragma mark - UDDefaultsRegistrationProxy

@interface UDDefaultsRegistrationProxy : NSProxy
- (instancetype)initProxy;
- (NSDictionary<NSString *, id> *)registeredDefaults;
@end

@implementation UDDefaultsRegistrationProxy {
    NSMutableDictionary<NSString *, id> *_storage;
}

- (instancetype)initProxy {
    _storage = [NSMutableDictionary dictionary];
    return self;
}

- (NSDictionary<NSString *, id> *)registeredDefaults {
    return [_storage copy];
}

+ (BOOL)resolveInstanceMethod:(SEL)sel {
    UDPropertyMetadata *meta = [UDPropertyMetadata metadataForSelector:sel];
    return meta ? [meta installMethodOnClass:self
                                    selector:sel
                                 settersOnly:YES] : NO;
}

- (nullable NSMethodSignature *)methodSignatureForSelector:(__unused SEL)sel {
    return nil;
}

- (void)setObject:(nullable id)value
           forKey:(NSString *)defaultName {
    if (value) {
        _storage[defaultName] = value;
    } else {
        [_storage removeObjectForKey:defaultName];
    }
}

- (void)setURL:(nullable NSURL *)url
        forKey:(NSString *)defaultName {
    [self setObject:url
             forKey:defaultName];
}

@end

#pragma mark - NSUserDefaults (TypedProperties)

@implementation NSUserDefaults (TypedProperties)

+ (NSSet<NSString *> *)readonlyTypedPropertyKeys {
    return [UDPropertyMetadata readonlyKeys];
}

+ (void)warnOnReadonlyOverridesInStandardDefaultsOnce {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSSet<NSString *> *readonlyKeys = self.readonlyTypedPropertyKeys;
        if (readonlyKeys.count == 0) {
            return;
        }
        NSString *bundleID = [NSBundle mainBundle].bundleIdentifier;
        if (bundleID.length == 0) {
            return;
        }
        NSDictionary<NSString *, id> *localDomain =
            [[NSUserDefaults standardUserDefaults] persistentDomainForName:bundleID];
        NSArray<NSString *> *sortedKeys =
            [readonlyKeys.allObjects sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *key in sortedKeys) {
            id value = localDomain[key];
            if (value != nil) {
                NSLog(@"[TypedProperties] Local override in domain '%@' masks read-only preference '%@' (value: %@).",
                      bundleID, key, value);
            }
        }
    });
}

+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    if ([UDPropertyMetadata hasPropertyForKey:key]) {
        return NO;
    }
    return [super automaticallyNotifiesObserversForKey:key];
}

+ (BOOL)resolveInstanceMethod:(SEL)sel {
    UDPropertyMetadata *meta = [UDPropertyMetadata metadataForSelector:sel];
    // Install on [NSUserDefaults class] so NSKVONotifying_NSUserDefaults inherits resolved accessors cleanly.
    if (!meta || ![meta installMethodOnClass:[NSUserDefaults class]
                                    selector:sel
                                 settersOnly:NO]) {
        return [super resolveInstanceMethod:sel];
    }
    [self warnOnReadonlyOverridesInStandardDefaultsOnce];
    return YES;
}

- (void)registerDefaultsWithBlock:(void (NS_NOESCAPE ^)(NSUserDefaults *defaultDefaults))builder {
    if (!builder) {
        return;
    }
    UDDefaultsRegistrationProxy *proxy = [[UDDefaultsRegistrationProxy alloc] initProxy];
    builder((NSUserDefaults *)proxy);
    NSDictionary<NSString *, id> *defaults = [proxy registeredDefaults];
    if (defaults.count > 0) {
        [self registerDefaults:defaults];
    }
}

#pragma mark - Argument Parsing & NSArgumentDomain

static void UDSetError(NSError * _Nullable * _Nullable error,
                       UDTypedPropertiesErrorCode code,
                       NSString *description) {
    if (error) {
        *error = [NSError errorWithDomain:UDTypedPropertiesErrorDomain
                                     code:code
                                 userInfo:@{ NSLocalizedDescriptionKey: description }];
    }
}

+ (nullable NSDictionary<NSString *, id> *)parsedTypedDefaultsFromArguments:(NSArray<NSString *> *)arguments
                                                      unconsumedArguments:(NSArray<NSString *> * _Nullable * _Nullable)unconsumedArguments
                                                                     mode:(UDArgumentApplyMode)mode
                                                                    error:(NSError * _Nullable * _Nullable)error {
    NSMutableDictionary<NSString *, id> *parsed = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *remaining = [NSMutableArray array];
    BOOL allowReadonly = ((mode & UDArgumentApplyModeAllowReadonly) != 0);

    for (NSUInteger i = 0; i < arguments.count; i++) {
        NSString *token = arguments[i];
        if ([token isEqualToString:@"--"]) {
            [remaining addObjectsFromArray:[arguments subarrayWithRange:NSMakeRange(i, arguments.count - i)]];
            break;
        }

        NSString *body = nil;
        if ([token hasPrefix:@"--"] && token.length > 2) {
            body = [token substringFromIndex:2];
        } else if ([token hasPrefix:@"-"] && token.length > 1) {
            body = [token substringFromIndex:1];
        } else {
            [remaining addObject:token];
            continue;
        }

        NSRange eq = [body rangeOfString:@"="];
        NSString *key = (eq.location == NSNotFound) ? body : [body substringToIndex:eq.location];
        UDPropertyMetadata *meta = [UDPropertyMetadata metadataForKey:key];
        if (!meta) {
            [remaining addObject:token];
            continue;
        }
        if (meta.isReadonly && !allowReadonly) {
            UDSetError(error, UDTypedPropertiesErrorReadonlyProperty,
                       [NSString stringWithFormat:@"Preference '%@' is read-only and cannot be overridden via CLI arguments.",
                        meta.key]);
            return nil;
        }

        NSString *rawValue = nil;
        if (eq.location != NSNotFound) {
            rawValue = [body substringFromIndex:eq.location + 1];
        } else if (meta.isBoolean) {
            id explicitBool = (i + 1 < arguments.count)
                ? [meta parseArgumentString:arguments[i + 1]
                                      error:nil]
                : nil;
            if (explicitBool) {
                parsed[meta.key] = explicitBool;
                i++;
            } else {
                parsed[meta.key] = @YES;
            }
            continue;
        } else if (i + 1 < arguments.count) {
            rawValue = arguments[++i];
        } else {
            UDSetError(error, UDTypedPropertiesErrorMissingArgumentValue,
                       [NSString stringWithFormat:@"Missing value for typed preference '%@'.", meta.key]);
            return nil;
        }

        id value = [meta parseArgumentString:rawValue
                                       error:error];
        if (!value) {
            return nil;
        }
        parsed[meta.key] = value;
    }

    if (unconsumedArguments) {
        *unconsumedArguments = [remaining copy];
    }
    return [parsed copy];
}

- (nullable NSArray<NSString *> *)applyTypedDefaultsFromArguments:(NSArray<NSString *> *)arguments
                                                             mode:(UDArgumentApplyMode)mode
                                                            error:(NSError * _Nullable * _Nullable)error {
    NSArray<NSString *> *unconsumed = nil;
    NSDictionary<NSString *, id> *parsed =
        [[self class] parsedTypedDefaultsFromArguments:arguments
                                     unconsumedArguments:&unconsumed
                                                    mode:mode
                                                   error:error];
    if (!parsed) {
        return nil;
    }

    BOOL replaceExisting = ((mode & UDArgumentApplyModeReplaceExisting) != 0);
    NSDictionary<NSString *, id> *existing = [self volatileDomainForName:NSArgumentDomain];
    NSMutableDictionary<NSString *, id> *nextDomain = (replaceExisting || !existing)
        ? [NSMutableDictionary dictionary]
        : [existing mutableCopy];

    for (NSString *key in parsed) {
        id value = parsed[key];
        // CFPrefsSource requires property-list types in volatile domains; NSUserDefaults -URLForKey: unarchives NSData.
        if ([value isKindOfClass:[NSURL class]]) {
            value = [NSKeyedArchiver archivedDataWithRootObject:(NSURL *)value
                                          requiringSecureCoding:YES
                                                          error:error];
            if (!value) {
                return nil;
            }
        }
        nextDomain[key] = value;
    }

    if (![nextDomain isEqualToDictionary:(existing ?: @{})]) {
        if (existing) {
            [self removeVolatileDomainForName:NSArgumentDomain];
        }
        if (nextDomain.count > 0) {
            [self setVolatileDomain:[nextDomain copy]
                            forName:NSArgumentDomain];
        }
    }

    return unconsumed ?: @[];
}

- (nullable NSArray<NSString *> *)applyTypedDefaultsFromArgc:(int)argc
                                                        argv:(const char * const _Nullable * _Nullable)argv
                                         includesProgramName:(BOOL)includesProgramName
                                                        mode:(UDArgumentApplyMode)mode
                                                       error:(NSError * _Nullable * _Nullable)error {
    if (argc < 0 || (argc > 0 && !argv)) {
        UDSetError(error, UDTypedPropertiesErrorInvalidArgumentValue,
                   @"Invalid argc/argv passed to applyTypedDefaultsFromArgc:.");
        return nil;
    }

    int start = (includesProgramName && argc > 0) ? 1 : 0;
    NSMutableArray<NSString *> *arguments = [NSMutableArray arrayWithCapacity:(NSUInteger)MAX(0, argc - start)];
    for (int i = start; i < argc; i++) {
        if (!argv[i]) {
            continue;
        }
        NSString *arg = [NSString stringWithUTF8String:argv[i]];
        if (!arg) {
            UDSetError(error, UDTypedPropertiesErrorInvalidArgumentValue,
                       [NSString stringWithFormat:@"Argument at index %d is not valid UTF-8.", i]);
            return nil;
        }
        [arguments addObject:arg];
    }

    return [self applyTypedDefaultsFromArguments:arguments
                                            mode:mode
                                           error:error];
}

@end
