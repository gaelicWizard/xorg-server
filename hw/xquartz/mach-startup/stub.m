#import <AppKit/AppKit.h>
#import <signal.h>
#import <stdlib.h>

#define kX11AppBundleId   BUNDLE_ID_PREFIX ".X11"

@interface X11Lifecycler : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, strong) NSRunningApplication *runningApp;
@property (nonatomic, assign) pid_t appPID;
@property (nonatomic, assign) BOOL didHandleLaunch;
@property (nonatomic, assign) BOOL shouldKeepRunning;
@property (nonatomic, assign) int exitCode;
@property (nonatomic, strong) dispatch_source_t sigintSource;
@property (nonatomic, strong) dispatch_source_t sigtermSource;
@end

@implementation X11Lifecycler

- (instancetype)init {
    if (self = [super init]) {
        _shouldKeepRunning = YES;

        const char *envBundleID = getenv("X11_PREFS_DOMAIN");
        if(envBundleID && envBundleID[0] != '\0')
            _bundleID = [@(envBundleID) copy];
        if(!_bundleID)
            _bundleID = [@kX11AppBundleId copy];
    }
    return self;
}

- (void)start {
    [self setupSignalHandlers];

    NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
    NSURL *appURL = [workspace URLForApplicationWithBundleIdentifier:self.bundleID];
    if (!appURL) {
        NSLog(@"Could not find application: %@", self.bundleID);
        self.exitCode = 1;
        self.shouldKeepRunning = NO;
        return;
    }

    NSURL *targetURL = [NSURL URLWithString:@"Test://listen"];
    NSArray<NSString *> *launchArgs = @[@"--listenOnly"];

    if (@available(macOS 10.15, *)) {
        // Modern API (macOS 10.15+)
        NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
        config.arguments = launchArgs;

        [workspace openURLs:@[targetURL]
       withApplicationAtURL:appURL
              configuration:config
          completionHandler:^(NSRunningApplication *app, NSError *error) {
              dispatch_async(dispatch_get_main_queue(), ^{
                  if (error || !app) {
                      NSLog(@"Launch failed for %@: %@", self.bundleID, error.localizedDescription);
                      self.exitCode = 1;
                      self.shouldKeepRunning = NO;
                      CFRunLoopStop(CFRunLoopGetMain());
                      return;
                  }
                  [self attachToRunningApplication:app];
              });
          }];
    } else {
        // Legacy fallback for macOS 10.13 - 10.14
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Wdeprecated-declarations"
        NSDictionary<NSWorkspaceLaunchConfigurationKey, id> *legacyConfig = @{
            NSWorkspaceLaunchConfigurationArguments: launchArgs
        };

        NSError *launchError = nil;
        NSRunningApplication *app = [workspace launchApplicationAtURL:appURL
                                                              options:NSWorkspaceLaunchDefault
                                                        configuration:legacyConfig
                                                                error:&launchError];
        if (!app) {
            NSLog(@"Legacy launch failed for %@: %@", self.bundleID, launchError.localizedDescription);
            self.exitCode = 1;
            self.shouldKeepRunning = NO;
            return;
        }

        // Deliver the URL to the launched/running app
        [workspace openURLs:@[targetURL]
    withAppBundleIdentifier:self.bundleID
                    options:NSWorkspaceLaunchDefault
additionalEventParamDescriptor:nil
          launchIdentifiers:NULL];
        #pragma clang diagnostic pop

        [self attachToRunningApplication:app];
    }
}

- (void)attachToRunningApplication:(NSRunningApplication *)app {
    self.runningApp = app;
    self.appPID = app.processIdentifier;
    NSLog(@"Attached to %@ with PID: %d", self.bundleID, self.appPID);

    [app addObserver:self
          forKeyPath:@"finishedLaunching"
             options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew
             context:NULL];

    [app addObserver:self
          forKeyPath:@"terminated"
             options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew
             context:NULL];
}

- (void)setupSignalHandlers {
    dispatch_block_t terminationHandler = ^{
        NSLog(@"Received termination signal; quitting %@ (PID %d)...", self.bundleID, self.appPID);
        if (self.runningApp && !self.runningApp.terminated) {
            [self.runningApp terminate];
        } else {
            self.shouldKeepRunning = NO;
            CFRunLoopStop(CFRunLoopGetMain());
        }
    };

    self.sigintSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(self.sigintSource, terminationHandler);
    dispatch_resume(self.sigintSource);
    signal(SIGINT, SIG_IGN);

    self.sigtermSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(self.sigtermSource, terminationHandler);
    dispatch_resume(self.sigtermSource);
    signal(SIGTERM, SIG_IGN);
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey,id> *)change
                       context:(void *)context {
    if ([keyPath isEqualToString:@"finishedLaunching"]) {
        if (self.runningApp.finishedLaunching && !self.didHandleLaunch) {
            self.didHandleLaunch = YES;
            NSLog(@"%@ (PID %d) finished launching. Bringing to front...", self.bundleID, self.appPID);

            #pragma clang diagnostic push
            #pragma clang diagnostic ignored "-Wdeprecated-declarations"
            [self.runningApp activateWithOptions:NSApplicationActivateIgnoringOtherApps];
            #pragma clang diagnostic pop
        }
    } else if ([keyPath isEqualToString:@"terminated"]) {
        if (self.runningApp.terminated) {
            NSLog(@"%@ (PID %d) terminated. Exiting CLI.", self.bundleID, self.appPID);
            [self cleanupAndExit];
        }
    }
}

- (void)cleanupAndExit {
    if (self.runningApp) {
        [self.runningApp removeObserver:self forKeyPath:@"finishedLaunching"];
        [self.runningApp removeObserver:self forKeyPath:@"terminated"];
        self.runningApp = nil;
    }
    self.shouldKeepRunning = NO;
    CFRunLoopStop(CFRunLoopGetMain());
}

@end

int main(int argc, const char * argv[]) {
    @autoreleasepool {
        X11Lifecycler *controller = [[X11Lifecycler alloc] init];
        [controller start];

        while (controller.shouldKeepRunning &&
               [[NSRunLoop currentRunLoop] 
                                  runMode:NSDefaultRunLoopMode 
                               beforeDate:[NSDate distantFuture]]);

        return controller.exitCode;
    }
}
