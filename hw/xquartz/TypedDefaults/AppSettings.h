//
//  AppSettings.h
//  Xquartz
//
//  Created by John on 12/10/26.
//


// AppSettings.h
#import "UserDefaultsModel.h"

@interface AppSettings : UserDefaultsModel
@end

@interface AppSettings (Preferences)
@property (nonatomic, copy, nullable) NSString *username;
@property (nonatomic, assign) NSInteger launchCount;
@property (nonatomic, assign, getter=isDarkModeEnabled) BOOL darkModeEnabled;
@property (nonatomic, assign) double windowOpacity;
@end
