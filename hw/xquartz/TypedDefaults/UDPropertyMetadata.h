//
//  UDPropertyMetadata.h
//  Xquartz
//
//  Created by John D Pell on 12/10/26.
//  Copyright © 2026 gaelicWizard.llc. All rights reserved.
//

/*!
 * @header UDPropertyMetadata.h
 * @abstract Runtime property-attribute parser and dynamic accessor generator for `NSUserDefaults(TypedProperties)`.
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/*!
 * @class UDPropertyMetadata
 * @abstract Internal metadata describing a single `@dynamic` property declared on `NSUserDefaults`.
 */
@interface UDPropertyMetadata : NSObject

@property (nonatomic, readonly, copy) NSString *key;
@property (nonatomic, readonly, getter=isReadonly) BOOL readonly;

+ (nullable instancetype)metadataForSelector:(SEL)selector;
+ (BOOL)hasPropertyForKey:(NSString *)key;
+ (NSSet<NSString *> *)readonlyKeys;

- (BOOL)installMethodOnClass:(Class)cls
                    selector:(SEL)selector
                 settersOnly:(BOOL)settersOnly;

@end

NS_ASSUME_NONNULL_END
