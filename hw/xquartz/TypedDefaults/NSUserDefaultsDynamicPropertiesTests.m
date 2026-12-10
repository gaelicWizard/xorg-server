//
//  NSUserDefaultsDynamicPropertiesTests.m
//  Xquartz
//
//  Created by John on 12/10/26.
//


#import <XCTest/XCTest.h>
#import "NSUserDefaults+DynamicProperties.h"

// Dedicated test category declaring additional property types (including float, int, custom setters,
// and an isolated readonly global-domain key) so tests do not collide with user app settings.
@interface NSUserDefaults (DynamicPropertiesUnitTests)
@property (nonatomic, copy, nullable) NSString *udTestString;
@property (nonatomic, assign) NSInteger udTestInteger;
@property (nonatomic, assign) int udTestInt32;
@property (nonatomic, assign) float udTestFloat;
@property (nonatomic, assign) double udTestDouble;
@property (nonatomic, assign, getter=isUdTestFlagEnabled, setter=setUdTestFlagEnabledCustom:) BOOL udTestFlag;
@property (nonatomic, copy, nullable, readonly) NSString *udTestGlobalReadonlyKey;
@end

// Helper worker thread running a continuous NSRunLoop so -[NSThread performBlock:] can deliver callbacks
@interface UDTestWorkerThread : NSThread
@property (nonatomic, assign) BOOL shouldStop;
@property (nonatomic, strong) dispatch_semaphore_t readySemaphore;
@end

@implementation UDTestWorkerThread

- (instancetype)init {
    self = [super init];
    if (self) {
        _readySemaphore = dispatch_semaphore_create(0);
    }
    return self;
}

- (void)main {
    @autoreleasepool {
        // Attach a dummy port so NSRunLoop stays alive until stopped
        NSPort *keepAlivePort = [NSPort port];
        NSRunLoop *runLoop = [NSRunLoop currentRunLoop];
        [runLoop addPort:keepAlivePort forMode:NSDefaultRunLoopMode];
        
        dispatch_semaphore_signal(self.readySemaphore);
        
        while (!self.shouldStop && !self.isCancelled) {
            @autoreleasepool {
                [runLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
            }
        }
        
        [runLoop removePort:keepAlivePort forMode:NSDefaultRunLoopMode];
    }
}

- (void)stopAndWait {
    self.shouldStop = YES;
    [self cancel];
    // Wake the run loop immediately
    [self performBlock:^{}];
    while (!self.isFinished) {
        [NSThread sleepForTimeInterval:0.01];
    }
}

@end

@interface NSUserDefaultsDynamicPropertiesTests : XCTestCase
@property (nonatomic, strong) NSUserDefaults *defaults;
@property (nonatomic, copy, nullable) NSDictionary<NSString *, id> *savedGlobalDomain;
@property (nonatomic, copy, nullable) NSDictionary<NSString *, id> *savedAppDomain;
@end

@implementation NSUserDefaultsDynamicPropertiesTests

- (void)setUp {
    [super setUp];
    self.defaults = [NSUserDefaults standardUserDefaults];
    
    // Snapshot NSGlobalDomain and the application persistent domain so tests leave zero residue
    self.savedGlobalDomain = [self.defaults persistentDomainForName:NSGlobalDomain];
    
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    if (bundleID.length > 0) {
        self.savedAppDomain = [self.defaults persistentDomainForName:bundleID];
    }
    
    [self.defaults ud_removeAllObservers];
    [self cleanTestKeysFromDomains];
}

- (void)tearDown {
    [self.defaults ud_removeAllObservers];
    [self cleanTestKeysFromDomains];
    
    // Restore original persistent domains
    if (self.savedGlobalDomain) {
        [self.defaults setPersistentDomain:self.savedGlobalDomain forName:NSGlobalDomain];
    } else {
        [self.defaults removePersistentDomainForName:NSGlobalDomain];
    }
    
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    if (bundleID.length > 0) {
        if (self.savedAppDomain) {
            [self.defaults setPersistentDomain:self.savedAppDomain forName:bundleID];
        } else {
            [self.defaults removePersistentDomainForName:bundleID];
        }
    }
    
    [super tearDown];
}

- (void)cleanTestKeysFromDomains {
    NSArray<NSString *> *testKeys = @[
        @"udTestString",
        @"udTestInteger",
        @"udTestInt32",
        @"udTestFloat",
        @"udTestDouble",
        @"udTestFlag",
        @"udTestGlobalReadonlyKey"
    ];
    
    for (NSString *key in testKeys) {
        [self.defaults removeObjectForKey:key];
    }
    
    NSMutableDictionary<NSString *, id> *globalMutable = [[self.defaults persistentDomainForName:NSGlobalDomain] mutableCopy];
    if (globalMutable) {
        [globalMutable removeObjectsForKeys:testKeys];
        [self.defaults setPersistentDomain:globalMutable forName:NSGlobalDomain];
    }
}

#pragma mark - 1. Basic Typed Read/Write & Custom Accessors

- (void)testTypedPropertyReadWriteAndCustomAccessors {
    self.defaults.udTestString = @"Hello macOS";
    self.defaults.udTestInteger = 42;
    self.defaults.udTestInt32 = -7;
    self.defaults.udTestFloat = 3.25f;
    self.defaults.udTestDouble = 99.125;
    self.defaults.udTestFlag = YES; // Invokes custom setter -setUdTestFlagEnabledCustom:
    
    XCTAssertEqualObjects(self.defaults.udTestString, @"Hello macOS");
    XCTAssertEqual(self.defaults.udTestInteger, 42);
    XCTAssertEqual(self.defaults.udTestInt32, -7);
    XCTAssertEqualWithAccuracy(self.defaults.udTestFloat, 3.25f, 0.0001f);
    XCTAssertEqualWithAccuracy(self.defaults.udTestDouble, 99.125, 0.0001);
    XCTAssertTrue(self.defaults.isUdTestFlagEnabled); // Invokes custom getter -isUdTestFlagEnabled
    
    // Setting object property to nil removes it from defaults
    self.defaults.udTestString = nil;
    XCTAssertNil(self.defaults.udTestString);
    XCTAssertNil([self.defaults objectForKey:@"udTestString"]);
}

#pragma mark - 2. Default Value Registration & Reset Helpers

- (void)testRegisterDefaultsUsingBlockAndReset {
    [self.defaults ud_registerDefaultsUsingBlock:^(NSUserDefaults *defaults) {
        defaults.udTestString = @"RegisteredDefault";
        defaults.udTestInteger = 100;
        defaults.udTestDouble = 0.75;
        defaults.udTestFlag = YES;
    }];
    
    // Before setting explicit overrides, registered defaults should be returned
    XCTAssertEqualObjects(self.defaults.udTestString, @"RegisteredDefault");
    XCTAssertEqual(self.defaults.udTestInteger, 100);
    XCTAssertEqualWithAccuracy(self.defaults.udTestDouble, 0.75, 0.0001);
    XCTAssertTrue(self.defaults.isUdTestFlagEnabled);
    
    // Override values
    self.defaults.udTestString = @"CustomOverride";
    self.defaults.udTestInteger = 555;
    XCTAssertEqualObjects(self.defaults.udTestString, @"CustomOverride");
    XCTAssertEqual(self.defaults.udTestInteger, 555);
    
    // Reset single key and verify KVO fires
    XCTestExpectation *resetExpectation = [self expectationWithDescription:@"KVO fires on reset"];
    [self.defaults ud_observeKey:@"udTestString"
                         options:NSKeyValueObservingOptionNew
                         handler:^(id _Nullable newValue, id _Nullable oldValue) {
        if ([newValue isEqual:@"RegisteredDefault"]) {
            [resetExpectation fulfill];
        }
    }];
    
    [self.defaults ud_resetValueForKey:@"udTestString"];
    [self waitForExpectationsWithTimeout:1.0 handler:nil];
    
    XCTAssertEqualObjects(self.defaults.udTestString, @"RegisteredDefault");
    XCTAssertEqual(self.defaults.udTestInteger, 555);
    
    // Reset all dynamic properties
    [self.defaults ud_resetAllDynamicProperties];
    XCTAssertEqual(self.defaults.udTestInteger, 100);
}

#pragma mark - 3. Readonly Property NSGlobalDomain Enforcement

- (void)testReadonlyPropertyEnforcesGlobalDomainOnly {
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    XCTSkipIf(bundleID.length == 0, @"Host application bundle identifier is required for persistentDomainForName: tests.");
    
    // 1. Write a global value into NSGlobalDomain
    NSMutableDictionary<NSString *, id> *globalDomain = [[self.defaults persistentDomainForName:NSGlobalDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
    globalDomain[@"udTestGlobalReadonlyKey"] = @"GlobalValue";
    [self.defaults setPersistentDomain:globalDomain forName:NSGlobalDomain];
    
    // 2. Pollute the application domain with an override for the readonly key
    [self.defaults setObject:@"PollutedAppOverride" forKey:@"udTestGlobalReadonlyKey"];
    XCTAssertEqualObjects([self.defaults persistentDomainForName:bundleID][@"udTestGlobalReadonlyKey"], @"PollutedAppOverride");
    
    // 3. Reading the readonly property should purge the app-domain override and return the NSGlobalDomain value
    NSString *resolvedValue = self.defaults.udTestGlobalReadonlyKey;
    XCTAssertEqualObjects(resolvedValue, @"GlobalValue");
    XCTAssertNil([self.defaults persistentDomainForName:bundleID][@"udTestGlobalReadonlyKey"]);
    
    // 4. Subsequent external writes to the app domain should also be automatically purged via NSUserDefaultsDidChangeNotification
    [self.defaults setObject:@"SecondAppOverride" forKey:@"udTestGlobalReadonlyKey"];
    XCTAssertNil([self.defaults persistentDomainForName:bundleID][@"udTestGlobalReadonlyKey"]);
    XCTAssertEqualObjects(self.defaults.udTestGlobalReadonlyKey, @"GlobalValue");
}

- (void)testReadonlyPropertyObservationViaUserDefaultsController {
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    XCTSkipIf(bundleID.length == 0, @"Host application bundle identifier is required for persistentDomainForName: tests.");
    
    NSMutableDictionary<NSString *, id> *globalDomain = [[self.defaults persistentDomainForName:NSGlobalDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
    globalDomain[@"udTestGlobalReadonlyKey"] = @"InitialGlobal";
    [self.defaults setPersistentDomain:globalDomain forName:NSGlobalDomain];
    
    XCTestExpectation *globalChangeExpectation = [self expectationWithDescription:@"NSUserDefaultsController delivers global domain update"];
    
    [self.defaults ud_observeKeyOnMainThread:@"udTestGlobalReadonlyKey"
                                     options:NSKeyValueObservingOptionNew
                                     handler:^(id _Nullable newValue, id _Nullable oldValue) {
        if ([newValue isEqual:@"UpdatedGlobal"]) {
            XCTAssertTrue([NSThread isMainThread]);
            [globalChangeExpectation fulfill];
        }
    }];
    
    // Simulate an external NSGlobalDomain update
    globalDomain[@"udTestGlobalReadonlyKey"] = @"UpdatedGlobal";
    [self.defaults setPersistentDomain:globalDomain forName:NSGlobalDomain];
    [[NSNotificationCenter defaultCenter] postNotificationName:NSUserDefaultsDidChangeNotification object:self.defaults];
    
    [self waitForExpectationsWithTimeout:2.0 handler:nil];
}

#pragma mark - 4. Thread Routing (Main Thread & Dedicated NSThread)

- (void)testMainThreadObserverDeliveryFromBackgroundMutation {
    XCTestExpectation *mainThreadExpectation = [self expectationWithDescription:@"Callback executes on main thread"];
    
    [self.defaults ud_observeKeyOnMainThread:@"udTestString"
                                     options:NSKeyValueObservingOptionNew
                                     handler:^(id _Nullable newValue, id _Nullable oldValue) {
        if ([newValue isEqual:@"FromBackground"]) {
            XCTAssertTrue([NSThread isMainThread], @"Expected callback on main thread");
            [mainThreadExpectation fulfill];
        }
    }];
    
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        self.defaults.udTestString = @"FromBackground";
    });
    
    [self waitForExpectationsWithTimeout:2.0 handler:nil];
}

- (void)testCustomWorkerThreadObserverDelivery {
    UDTestWorkerThread *workerThread = [[UDTestWorkerThread alloc] init];
    workerThread.name = @"com.tests.udWorkerThread";
    [workerThread start];
    dispatch_semaphore_wait(workerThread.readySemaphore, DISPATCH_TIME_FOREVER);
    
    XCTestExpectation *workerExpectation = [self expectationWithDescription:@"Callback executes on specific worker NSThread"];
    
    [self.defaults ud_observeKey:@"udTestInteger"
                         options:NSKeyValueObservingOptionNew
                          thread:workerThread
                         handler:^(id _Nullable newValue, id _Nullable oldValue) {
        if ([newValue isEqual:@777]) {
            XCTAssertEqual([NSThread currentThread], workerThread, @"Expected callback on dedicated worker thread");
            [workerExpectation fulfill];
        }
    }];
    
    self.defaults.udTestInteger = 777;
    
    [self waitForExpectationsWithTimeout:2.0 handler:nil];
    [workerThread stopAndWait];
}

#pragma mark - 5. Observer Lifecycle & Concurrent Stress Safety

- (void)testManualObserverRemovalStopsCallbacks {
    __block NSInteger callbackCount = 0;
    
    id token = [self.defaults ud_observeKey:@"udTestInteger"
                                    options:NSKeyValueObservingOptionNew
                                    handler:^(id _Nullable newValue, id _Nullable oldValue) {
        callbackCount++;
    }];
    
    self.defaults.udTestInteger = 1;
    XCTAssertEqual(callbackCount, 1);
    
    [self.defaults ud_removeObserver:token];
    
    self.defaults.udTestInteger = 2;
    XCTAssertEqual(callbackCount, 1, @"Handler must not fire after ud_removeObserver:");
}

- (void)testConcurrentReadsWritesAndObserverCancellationStress {
    dispatch_group_t group = dispatch_group_create();
    dispatch_queue_t concurrentQueue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    
    // Hammer dynamic getters, setters, and observer add/remove across multiple threads concurrently
    for (NSInteger i = 0; i < 50; i++) {
        dispatch_group_async(group, concurrentQueue, ^{
            id token = [self.defaults ud_observeKey:@"udTestInteger"
                                            options:NSKeyValueObservingOptionNew
                                            handler:^(id _Nullable newValue, id _Nullable oldValue) {
                // Intentionally lightweight read
                (void)[newValue integerValue];
            }];
            
            self.defaults.udTestInteger = i;
            NSInteger readBack = self.defaults.udTestInteger;
            (void)readBack;
            
            self.defaults.udTestString = [NSString stringWithFormat:@"Value-%ld", (long)i];
            NSString *readStr = self.defaults.udTestString;
            (void)readStr;
            
            [self.defaults ud_removeObserver:token];
        });
    }
    
    long result = dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)));
    XCTAssertEqual(result, 0, @"Concurrent read/write/observe stress test timed out or deadlocked");
}

@end
