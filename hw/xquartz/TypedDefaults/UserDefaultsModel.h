//
//  UserDefaultsModel.h
//  Xquartz
//
//  Created by John on 12/10/26.
//


#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface UserDefaultsModel : NSObject

/// The NSUserDefaults instance backing this model. Defaults to [NSUserDefaults standardUserDefaults].
@property (nonatomic, strong, readonly) NSUserDefaults *userDefaults;

/// Optional prefix added to property names when reading/writing keys in NSUserDefaults.
@property (nonatomic, copy, nullable, readonly) NSString *keyPrefix;

- (instancetype)initWithUserDefaults:(NSUserDefaults *)userDefaults keyPrefix:(nullable NSString *)keyPrefix NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithKeyPrefix:(nullable NSString *)keyPrefix;

@end

NS_ASSUME_NONNULL_END
