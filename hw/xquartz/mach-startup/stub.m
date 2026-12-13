#import <AppKit/AppKit.h>
#import <Security/Security.h>
#import <xpc/xpc.h>
#import <launch.h>
#import <servers/bootstrap.h>
#import <mach/mach.h>
#import <dlfcn.h>
#import <signal.h>
#import <stdlib.h>
#import <unistd.h>
#import <errno.h>

// Private SPI declaration for extracting audit_token_t from xpc_connection_t
extern void
xpc_connection_get_audit_token(xpc_connection_t connection, audit_token_t *token);

xpc_connection_t
xpc_connection_create_listener_from_mach_port(
    mach_port_t port,
    dispatch_queue_t _Nullable targetq,
    uint64_t flags
);

#include "launchd_fd.h"

// stub.c
extern int
mach_legacy(int argc, char **argv, char **envp, char *server_bootstrap_name, int launchd_fd);

#ifndef BUNDLE_ID_PREFIX
#define BUNDLE_ID_PREFIX "org.xquartz"
#endif

#define kX11AppBundleId   BUNDLE_ID_PREFIX ".X11"

@interface X11Lifecycler : NSObject
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *baseIdentifier;
@property (nonatomic, copy) NSString *stubIdentifier;
@property (nonatomic, copy) NSString *activeXPCServiceName;
@property (nonatomic, assign) BOOL isStandaloneXPC;

@property (nonatomic, copy) NSArray<NSString *> *cliArguments;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *cliEnvironment;
@property (nonatomic, assign) int displayFD;
@property (nonatomic, assign) int *launchdFDs;
@property (nonatomic, assign) size_t launchdFDCount;

@property (nonatomic, strong) xpc_connection_t xpcListener;
@property (nonatomic, strong) NSRunningApplication *runningApp;
@property (nonatomic, assign) pid_t appPID;
@property (nonatomic, assign) BOOL didHandleLaunch;
@property (nonatomic, assign) BOOL shouldKeepRunning;
@property (nonatomic, assign) int exitCode;
@property (nonatomic, strong) dispatch_source_t sigintSource;
@property (nonatomic, strong) dispatch_source_t sigtermSource;
@end

@interface X11Lifecycler ()
- (void)handleNewXPCClient:(xpc_connection_t)peer;
- (BOOL)verifyPeer:(xpc_connection_t)peer;
@end

@implementation X11Lifecycler

- (instancetype)initWithArguments:(NSArray<NSString *> *)args
                      environment:(NSDictionary<NSString *, NSString *> *)env {
    if (self = [super init]) {
        _shouldKeepRunning = YES;
        _displayFD = -1;

        _cliArguments = [args copy];
        _cliEnvironment = [env copy];

        // Resolve bundle ID from environment or fallback macro
        const char *envBundleID = getenv("X11_PREFS_DOMAIN");
        if(envBundleID && envBundleID[0] != '\0')
            _bundleID = [@(envBundleID) copy];
        if(!_bundleID)
            _bundleID = [@(kX11AppBundleId) copy];

        // Derive URL scheme by stripping the last segment (e.g., "org.xquartz.X11" -> "org.xquartz")
        _baseIdentifier = [[_bundleID stringByDeletingPathExtension] copy];

        // Derive base XPC Mach service name from the resolved bundle ID (e.g., "org.xquartz.X11.stub")
        _stubIdentifier = [[NSString stringWithFormat:@"%@.stub", _bundleID] copy];

        // Parse "-displayfd X" from CLI arguments
        for (NSUInteger i = 0; i + 1 < _cliArguments.count; i++) {
            if ([_cliArguments[i] isEqualToString:@"-displayfd"]) {
                char *endptr = NULL;
                const char *valStr = [_cliArguments[i + 1] UTF8String];
                long fdVal = strtol(valStr, &endptr, 10);
                if (endptr != valStr && *endptr == '\0' && fdVal >= 0 && fdVal <= INT_MAX) {
                    _displayFD = (int)fdVal;
                }
                break;
            }
        }
    }
    return self;
}

- (void)dealloc {
    [self closeTrackedFileDescriptors];
}

- (void)closeTrackedFileDescriptors {
    if (_launchdFDs) {
        for (size_t i = 0; i < _launchdFDCount; i++) {
            if (_launchdFDs[i] >= 0) {
                close(_launchdFDs[i]);
                _launchdFDs[i] = -1;
            }
        }
        free(_launchdFDs);
        _launchdFDs = NULL;
        _launchdFDCount = 0;
    }
    if (_displayFD >= 0) {
        close(_displayFD);
        _displayFD = -1;
    }
}

#pragma mark - (1) Acquire launchd Sockets (macOS 10.13+)

- (BOOL)activateLaunchdSocket {
    int *fds = NULL;
    size_t count = 0;
    
    /* e.g., org.xquartz:0 */
    const char *socketName = [[self.baseIdentifier stringByAppendingString: @":0"] UTF8String];

    /* Get the $DISPLAY FD */
    count = launchd_display_fd(socketName, &fds);
    if (count < 1 || count == (size_t)(-1)) {
        NSLog(@"No sockets retrieved from launchd.");
        return NO;
    }

    self.launchdFDs = fds;
    self.launchdFDCount = count;
    NSLog(@"Acquired %zu socket fd(s) from launchd.", count);
    return YES;
}

#pragma mark - (2) Named XPC Service (launchd + PID-Scoped Fallback)

typedef xpc_connection_t (*_xpc_connection_create_listener_from_mach_port_fn)(mach_port_t, dispatch_queue_t);
static _xpc_connection_create_listener_from_mach_port_fn _xpc_connection_create_listener_from_mach_port = NULL;

- (BOOL)setupXPCService {
    const char *xpcServiceStub = [self.stubIdentifier UTF8String];
    kern_return_t kr = KERN_FAILURE;
    
    static dispatch_once_t _xpc_connection_create_listener_from_mach_port_once;
    dispatch_once(&_xpc_connection_create_listener_from_mach_port_once, ^{
        _xpc_connection_create_listener_from_mach_port = (_xpc_connection_create_listener_from_mach_port_fn)dlsym(
                RTLD_DEFAULT,
                "xpc_connection_create_listener_from_mach_port"
            );
        });

    mach_port_t servicePort = MACH_PORT_NULL;
    if (_xpc_connection_create_listener_from_mach_port) {
        kr = bootstrap_check_in(bootstrap_port, xpcServiceStub, &servicePort);
    } else {
        NSLog(@"Failed to resolve xpc_connection_create_listener_from_mach_port");
        mach_port_mod_refs(mach_task_self(), servicePort, MACH_PORT_RIGHT_RECEIVE, -1);
    }
    
    if (kr == KERN_SUCCESS) {
        xpc_connection_t listener =
            _xpc_connection_create_listener_from_mach_port(
                                                           servicePort
                                                           ,dispatch_get_main_queue()
                                                           //,XPC_CONNECTION_MACH_SERVICE_LISTENER
                                                           );
        if (!listener) {
            NSLog(@"Failed to create launchd Mach service listener for %@", self.stubIdentifier);
            return NO;
        } else {
            self.isStandaloneXPC = NO;
            self.activeXPCServiceName = self.stubIdentifier;
            self.xpcListener = listener;
            NSLog(@"Registered XPC listener via launchd MachService: %@", self.activeXPCServiceName);
        }
    } else {
        // Standalone fallback (not launched by launchd):
        pid_t cliPID = getpid();
        NSString *pidScopedServiceName = [NSString stringWithFormat:@"%@.%d", self.stubIdentifier, cliPID];
        NSString *pidScopedURLString = [NSString stringWithFormat:@"Xquartz://listen/%d", cliPID];
        const char *pidScopedServiceCStr = [pidScopedServiceName UTF8String];

        // Create an anonymous XPC listener and register a PID-suffixed bootstrap name
        xpc_connection_t anonListener = xpc_connection_create(NULL, dispatch_get_main_queue());
        if (!anonListener) {
            NSLog(@"Failed to create anonymous XPC listener");
            return NO;
        }


        // Extract Mach send right via XPC endpoint serialization into a temporary dictionary
        xpc_endpoint_t endpoint = xpc_endpoint_create(anonListener);
        if (!endpoint) {
            NSLog(@"Failed to create XPC endpoint for anonymous listener");
            xpc_connection_cancel(anonListener);
            return NO;
        }

        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Wdeprecated-declarations"
        mach_port_t recvPort = MACH_PORT_NULL;
        mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &recvPort);
        mach_port_insert_right(mach_task_self(), recvPort, recvPort, MACH_MSG_TYPE_MAKE_SEND);
        kern_return_t regErr = bootstrap_register(bootstrap_port, pidScopedServiceCStr, recvPort);
        #pragma clang diagnostic pop

        if (regErr != KERN_SUCCESS) {
            NSLog(@"Warning: bootstrap_register(%@) returned %d", pidScopedServiceName, regErr);
        }

        if (recvPort != MACH_PORT_NULL) {
            mach_port_deallocate(mach_task_self(), recvPort);
            mach_port_mod_refs(mach_task_self(), recvPort, MACH_PORT_RIGHT_RECEIVE, -1);
        }

        self.xpcListener = anonListener;
        self.activeXPCServiceName = pidScopedServiceName;
        self.isStandaloneXPC = YES;
        NSLog(@"Started standalone anonymous XPC listener registered as: %@", self.activeXPCServiceName);
    }

    __weak typeof(self) weakSelf = self;
    xpc_handler_t xpcHandler = ^(xpc_object_t peerObj) {
        if (xpc_get_type(peerObj) == XPC_TYPE_ERROR) {
            const char *desc = xpc_dictionary_get_string(peerObj, XPC_ERROR_KEY_DESCRIPTION);
            NSLog(@"XPC listener error: %s", desc ? desc : "unknown");
            return;
        }

        if (xpc_get_type(peerObj) == XPC_TYPE_CONNECTION) {
            [weakSelf handleNewXPCClient:(xpc_connection_t)peerObj];
        }
    };
    xpc_connection_set_event_handler(self.xpcListener, xpcHandler);

    xpc_connection_resume(self.xpcListener);
    return YES;
}

- (BOOL)verifyPeer:(xpc_connection_t)peer {
    audit_token_t token;
    xpc_connection_get_audit_token(peer, &token);

    NSData *tokenData = [NSData dataWithBytes:&token length:sizeof(audit_token_t)];
    NSDictionary *attrs = @{ (__bridge NSString *)kSecGuestAttributeAudit : tokenData };

    SecCodeRef guestCode = NULL;
    OSStatus status = SecCodeCopyGuestWithAttributes(NULL, (__bridge CFDictionaryRef)attrs, kSecCSDefaultFlags, &guestCode);
    if (status != errSecSuccess || !guestCode) {
        NSLog(@"Peer validation warning: unable to obtain SecCodeRef for PID %d (OSStatus %d)",
              xpc_connection_get_pid(peer), (int)status);
        return NO;
    }

    // Check dynamic code signature validity
    OSStatus validStatus = SecCodeCheckValidity(guestCode, kSecCSDefaultFlags, NULL);
    if (validStatus != errSecSuccess) {
        NSLog(@"Peer validation warning: code signature invalid for PID %d (OSStatus %d)",
              xpc_connection_get_pid(peer), (int)validStatus);
        return NO;
    }

    // Check that the peer's signing identifier matches our target bundle ID
    CFDictionaryRef infoDict = NULL;
    if (SecCodeCopySigningInformation(guestCode, kSecCSSigningInformation, &infoDict) == errSecSuccess && infoDict) {
        NSString *peerSigningID = (__bridge NSString *)CFDictionaryGetValue(infoDict, kSecCodeInfoIdentifier);
        if (!peerSigningID || ![peerSigningID isEqualToString:self.bundleID]) {
            NSLog(@"Peer validation warning: expected identifier '%@', but connected peer (PID %d) has '%@'",
                  self.bundleID, xpc_connection_get_pid(peer), peerSigningID ?: @"(none)");
            CFRelease(infoDict);
            return NO;
        } else {
            CFRelease(infoDict);
        }
    }

    CFRelease(guestCode);
    return YES;
}

- (void)handleNewXPCClient:(xpc_connection_t)peer {
    // Validate peer on connection, logging warnings only if validation fails
    [self verifyPeer:peer];

    xpc_connection_set_target_queue(peer, dispatch_get_main_queue());

    __weak typeof(self) weakSelf = self;
    xpc_connection_set_event_handler(peer, ^(xpc_object_t event) {
        xpc_type_t type = xpc_get_type(event);
        if (type == XPC_TYPE_ERROR) {
            if (event == XPC_ERROR_CONNECTION_INVALID) {
                NSLog(@"XPC client disconnected.");
            }
            return;
        }

        if (type == XPC_TYPE_DICTIONARY) {
            [weakSelf handleXPCRequest:event fromPeer:peer];
        }
    });

    xpc_connection_resume(peer);
}

- (void)handleXPCRequest:(xpc_object_t)request fromPeer:(xpc_connection_t)peer {
    __strong typeof(self) strongSelf = self;
    if (!strongSelf) return;

    const char *action = xpc_dictionary_get_string(request, "action");
    if (!action || strcmp(action, "getLaunchContext") != 0) {
        NSLog(@"Unknown XPC request action: %s", action ? action : "(null)");
        return;
    }

    xpc_object_t reply = xpc_dictionary_create_reply(request);
    if (!reply) {
        NSLog(@"XPC client sent message without requesting a reply.");
        return;
    }

    // (2a) Pack launchd socket file descriptors
    xpc_object_t fdArray = xpc_array_create(NULL, 0);
    for (size_t i = 0; i < strongSelf.launchdFDCount; i++) {
        if (strongSelf.launchdFDs[i] >= 0) {
            xpc_array_set_fd(fdArray, XPC_ARRAY_APPEND, strongSelf.launchdFDs[i]);
        }
    }
    xpc_dictionary_set_value(reply, "launchdFDs", fdArray);

    // (2b) Pack CLI arguments
    xpc_object_t argsArray = xpc_array_create(NULL, 0);
    for (NSString *arg in strongSelf.cliArguments) {
        xpc_array_set_string(argsArray, XPC_ARRAY_APPEND, [arg UTF8String]);
    }
    xpc_dictionary_set_value(reply, "arguments", argsArray);

    // (2b) Pack CLI environment dictionary
    xpc_object_t envDict = xpc_dictionary_create(NULL, NULL, 0);
    [strongSelf.cliEnvironment enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *val, BOOL *stop) {
        xpc_dictionary_set_string(envDict, [key UTF8String], [val UTF8String]);
    }];
    xpc_dictionary_set_value(reply, "environment", envDict);

    // (2c) Pack -displayfd file descriptor if valid
    int sentDisplayFD = strongSelf.displayFD;
    if (sentDisplayFD >= 0) {
        xpc_dictionary_set_fd(reply, "displayFD", sentDisplayFD);
    }

    size_t sentLaunchdCount = strongSelf.launchdFDCount;
    xpc_connection_send_message(peer, reply);

    // Close all file descriptors in this CLI tool immediately after passing to the main GUI app
    [strongSelf closeTrackedFileDescriptors];

    NSLog(@"Sent launchd FDs (%zu), args, env, and displayFD (%d) to main app; closed local FDs.",
          sentLaunchdCount, sentDisplayFD);
}

#pragma mark - App Lifecycle & Signal Management

- (void)start {
    [self setupSignalHandlers];

    if (![self activateLaunchdSocket]) {
        self.exitCode = 1;
        self.shouldKeepRunning = NO;
        return;
    }

    if (![self setupXPCService]) {
        self.exitCode = 1;
        self.shouldKeepRunning = NO;
        return;
    }

    NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
    NSURL *appURL = [workspace URLForApplicationWithBundleIdentifier:self.bundleID];
    if (!appURL) {
        NSLog(@"Could not find application: %@", self.bundleID);
        self.exitCode = 1;
        self.shouldKeepRunning = NO;
        return;
    }

    // Build URL using derived scheme (e.g., "org.xquartz://listen" or "org.xquartz://listen/<pid>")
    NSString *urlString = self.isStandaloneXPC
        ? [NSString stringWithFormat:@"%@://listen/%d", self.baseIdentifier, getpid()]
        : [NSString stringWithFormat:@"%@://listen", self.baseIdentifier];

    NSURL *targetURL = [NSURL URLWithString:urlString];
    if (!targetURL) {
        NSLog(@"Invalid target URL constructed: %@", urlString);
        self.exitCode = 1;
        self.shouldKeepRunning = NO;
        return;
    }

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
    if (self.xpcListener) {
        xpc_connection_cancel(self.xpcListener);
        self.xpcListener = nil;
    }
    if (self.runningApp) {
        [self.runningApp removeObserver:self forKeyPath:@"finishedLaunching"];
        [self.runningApp removeObserver:self forKeyPath:@"terminated"];
        self.runningApp = nil;
    }
    [self closeTrackedFileDescriptors];
    self.shouldKeepRunning = NO;
    CFRunLoopStop(CFRunLoopGetMain());
}

@end

int main(const int argc, const char * argv[], const char * envp[]) {
    @autoreleasepool {
        NSProcessInfo *procInfo = [NSProcessInfo processInfo];
        X11Lifecycler *x11 = [[X11Lifecycler alloc]
            initWithArguments:procInfo.arguments
                  environment:procInfo.environment];

        //NSApp.delegate = x11;
        [x11 start];

        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            mach_legacy(argc, argv, envp, [[x11 bundleID] UTF8String], [x11 launchdFDs] ? ([x11 launchdFDs])[0] : -1);
        });

        while (x11.shouldKeepRunning &&
               [[NSRunLoop currentRunLoop] 
                                  runMode:NSDefaultRunLoopMode 
                               beforeDate:[NSDate distantFuture]]);

        return x11.exitCode;
    }
}
