//
//  UpdaterMaybe.m
//  Xquartz
//
//  Created by John on 12/15/26.
//
#import "UpdaterMaybe.h"

@implementation UpdaterMaybe

#ifdef XQUARTZ_SPARKLE
@dynamic updater;
@dynamic updaterDelegate;
@dynamic userDriverDelegate;
#endif

- (BOOL)canSelfUpdate
{
#ifdef XQUARTZ_SPARKLE
    id plistFeed = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"SUFeedURL"];
    if ([plistFeed isKindOfClass:[NSString class]] &&
        [[(NSString *)plistFeed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] > 0) {
        return YES;
    }
#endif
    return NO;
}

- (void)awakeFromNib {
#ifdef XQUARTZ_SPARKLE
	if (!(self->updaterDelegate)) {
		self->updaterDelegate = X11.controller;
	}
	if (!(self->userDriverDelegate)) {
		self->userDriverDelegate = X11.controller;
	}
	[super awakeFromNib];
#endif
}

- (IBAction)checkForUpdates:(id)sender
{
#ifdef XQUARTZ_SPARKLE
        [super checkForUpdates:sender];
#endif
}

@end
