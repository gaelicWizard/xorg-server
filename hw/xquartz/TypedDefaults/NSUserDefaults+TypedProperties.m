//
//  NSUserDefaults+TypedProperties.m
//  Xquartz
//
//  Created by John D Pell on 12/10/26.
//  Copyright © 2026 gaelicWizard.llc. All rights reserved.
//

#import "NSUserDefaults+TypedProperties.h"
#import "UDPropertyMetadata.h"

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

@end
