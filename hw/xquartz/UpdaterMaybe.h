//
//  UpdaterMaybe.h
//  Xquartz
//
//  Created by John on 12/15/26.
//
#import <Cocoa/Cocoa.h>

#ifdef XQUARTZ_SPARKLE
#import <Sparkle/Sparkle.h>

@interface UpdaterMaybe : SPUStandardUpdaterController
#else
@interface UpdaterMaybe : NSObject
#endif

@property (nonatomic, readonly) BOOL canSelfUpdate;

@property (nonatomic, readonly, nullable) id updater;
@property (nonatomic, weak, readonly, nullable) IBOutlet id updaterDelegate;
@property (nonatomic, weak, readonly, nullable) IBOutlet id userDriverDelegate;

- (IBAction)checkForUpdates:(nullable id)sender;

@end

#ifdef XQUARTZ_SPARKLE
@interface X11Controller(AssistantToTheAssistant)<SPUUpdaterDelegate, SPUStandardUserDriverDelegate>
@end
#endif
