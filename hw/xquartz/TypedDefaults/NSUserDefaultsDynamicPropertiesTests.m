//
//  NSUserDefaultsDynamicPropertiesTests.m
//  Xquartz
//
//  Created by John on 12/10/26.
//


#import <XCTest/XCTest.h>
#import "NSUserDefaults+DynamicProperties.h"

@interface NSUserDefaults (DynamicPropertiesUnitTests)
@property (nonatomic, copy, nullable) NSString *udTestString;
@property (nonatomic, assign) NSInteger udTestInteger;
@property (nonatomic, assign) int udTestInt32;
@property (nonatomic, assign) float udTestFloat;
@property (nonatomic, assign) double udTestDouble;
@property (nonatomic, assign, getter=isUdTestFlagEnabled, setter=setUdTestFlagEnabledCustom:) BOOL udTestFlag;
@property (nonatomic, copy, nullable, readonly) NSString *udTestGlobalReadonlyKey;
@end

// Helper object for testing standard `-addObserver:forKeyPath:options:context:` KVO forwarding
@interface UDStandardKVOObserver : NSObject
@property (nonatomic, copy) void (^callback)(NSString *keyPath, id object, NSDictionary *change, void *context);
@end

@implementation UDStandardKVOObserver
- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    if (self.callback) {
        self.callback(keyPath, object, change, context);
    }
}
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
    self.defaults.udTestFlag = YES;
    
    XCTAssertEqualObjects(self.defaults.udTestString, @"Hello macOS");
    XCTAssertEqual(self.defaults.udTestInteger, 42);
    XCTAssertEqual(self.defaults.udTestInt32, -7);
    XCTAssertEqualWithAccuracy(self.defaults.udTestFloat, 3.25f, 0.0001f);
    XCTAssertEqualWithAccuracy(self.defaults.udTestDouble, 99.125, 0.0001);
    XCTAssertTrue(self.defaults.isUdTestFlagEnabled);
    
    self.defaults.udTestString = nil;
    XCTAssertNil(self.defaults.udTestString);
    XCTAssertNil([self.defaults objectForKey:@"udTestString"]);
}

#pragma mark - 2. Standard -addObserver:forKeyPath:options:context: KVO Forwarding

- (void)testStandardAddObserverForwardsThroughUserDefaultsController {
    XCTestExpectation *kvoExpectation = [self expectationWithDescription:@"Standard KVO observer receives translated keyPath and defaults object"];
    static void *kCustomTestContext = &kCustomTestContext;
    
    UDStandardKVOObserver *observer = [[UDStandardKVOObserver alloc] init];
    __weak typeof(self) weakSelf = self;
    observer.callback = ^(NSString *keyPath, id object, NSDictionary *change, void *context) {
        if ([change[NSKeyValueChangeNewKey] isEqual:@"ForwardedValue"]) {
            XCTAssertEqualObjects(keyPath, @"udTestString", @"KeyPath should be translated back from values.udTestString");
            XCTAssertEqual(object, weakSelf.defaults, @"Observed object should be translated back to NSUserDefaults");
            XCTAssertEqual(context, kCustomTestContext, @"Original KVO context must be preserved");
            [kvoExpectation fulfill];
        }
    };
    
    [self.defaults addObserver:observer
                    forKeyPath:@"udTestString"
                       options:NSKeyValueObservingOptionNew
                       context:kCustomTestContext];
    
    self.defaults.udTestString = @"ForwardedValue";
    
    [self waitForExpectationsWithTimeout:2.0 handler:nil];
    [self.defaults removeObserver:observer forKeyPath:@"udTestString" context:kCustomTestContext];
}

- (void)testStandardAddObserverReceivesExternalChanges {
    XCTestExpectation *externalExpectation = [self expectationWithDescription:@"Standard KVO observer receives external setObject:forKey: change"];
    
    UDStandardKVOObserver *observer = [[UDStandardKVOObserver alloc] init];
    observer.callback = ^(NSString *keyPath, id object, NSDictionary *change, void *context) {
        if ([change[NSKeyValueChangeNewKey] isEqual:@888]) {
            [externalExpectation fulfill];
        }
    };
    
    [self.defaults addObserver:observer forKeyPath:@"udTestInteger" options:NSKeyValueObservingOptionNew context:NULL];
    
    // Bypass property setter completely via raw setInteger:forKey:
    [self.defaults setInteger:888 forKey:@"udTestInteger"];
    
    [self waitForExpectationsWithTimeout:2.0 handler:nil];
    [self.defaults removeObserver:observer forKeyPath:@"udTestInteger"];
}

#pragma mark - 3. Default Value Registration & Reset Helpers

- (void)testRegisterDefaultsUsingBlockAndReset {
    [self.defaults ud_registerDefaultsUsingBlock:^(NSUserDefaults *defaults) {
        defaults.udTestString = @"RegisteredDefault";
        defaults.udTestInteger = 100;
        defaults.udTestDouble = 0.75;
        defaults.udTestFlag = YES;
    }];
    
    XCTAssertEqualObjects(self.defaults.udTestString, @"RegisteredDefault");
    XCTAssertEqual(self.defaults.udTestInteger, 100);
    XCTAssertEqualWithAccuracy(self.defaults.udTestDouble, 0.75, 0.0001);
    XCTAssertTrue(self.defaults.isUdTestFlagEnabled);
    
    self.defaults.udTestString = @"CustomOverride";
    self.defaults.udTestInteger = 555;
    
    XCTestExpectation *resetExpectation = [self expectationWithDescription:@"KVO fires on reset via NSUserDefaultsController"];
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
    
    [self.defaults ud_resetAllDynamicProperties];
    XCTAssertEqual(self.defaults.udTestInteger, 100);
}

#pragma mark - 4. Readonly Property NSGlobalDomain Enforcement

- (void)testReadonlyPropertyEnforcesGlobalDomainOnly {
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    XCTSkipIf(bundleID.length == 0, @"Host application bundle identifier is required for persistentDomainForName: tests.");
    
    NSMutableDictionary<NSString *, id> *globalDomain = [[self.defaults persistentDomainForName:NSGlobalDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
    globalDomain[@"udTestGlobalReadonlyKey"] = @"GlobalValue";
    [self.defaults setPersistentDomain:globalDomain forName:NSGlobalDomain];
    
    [self.defaults setObject:@"PollutedAppOverride" forKey:@"udTestGlobalReadonlyKey"];
    XCTAssertEqualObjects([self.defaults persistentDomainForName:bundleID][@"udTestGlobalReadonlyKey"], @"PollutedAppOverride");
    
    NSString *resolvedValue = self.defaults.udTestGlobalReadonlyKey;
    XCTAssertEqualObjects(resolvedValue, @"GlobalValue");
    XCTAssertNil([self.defaults persistentDomainForName:bundleID][@"udTestGlobalReadonlyKey"]);
    
    [self.defaults setObject:@"SecondAppOverride" forKey:@"udTestGlobalReadonlyKey"];
    XCTAssertNil([self.defaults persistentDomainForName:bundleID][@"udTestGlobalReadonlyKey"]);
    XCTAssertEqualObjects(self.defaults.udTestGlobalReadonlyKey, @"GlobalValue");
}

#pragma mark - 5. Thread Routing & Concurrent Stress Safety

- (void)testMainThreadObserverDeliveryFromBackgroundMutation {
    XCTestExpectation *mainThreadExpectation = [self expectationWithDescription:@"Callback executes on main thread"];
    
    [self.defaults ud_observeKeyOnMainThread:@"udTestString"
                                     options:NSKeyValueObservingOptionNew
                                     handler:^(id _Nullable newValue, id _Nullable oldValue) {
        if ([newValue isEqual:@"FromBackground"]) {
            XCTAssertTrue([NSThread isMainThread]);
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
    
    XCTestExpectation *workerExpectation = [self expectationWithDescription:@"Callback executes on dedicated worker NSThread"];
    
    [self.defaults ud_observeKey:@"udTestInteger"
                         options:NSKeyValueObservingOptionNew
                          thread:workerThread
                         handler:^(id _Nullable newValue, id _Nullable oldValue) {
        if ([newValue isEqual:@777]) {
            XCTAssertEqual([NSThread currentThread], workerThread);
            [workerExpectation fulfill];
        }
    }];
    
    self.defaults.udTestInteger = 777;
    
    [self waitForExpectationsWithTimeout:2.0 handler:nil];
    [workerThread stopAndWait];
}

- (void)testConcurrentReadsWritesAndObserverCancellationStress {
    dispatch_group_t group = dispatch_group_create();
    dispatch_queue_t concurrentQueue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    
    for (NSInteger i = 0; i < 50; i++) {
        dispatch_group_async(group, concurrentQueue, ^{
            id token = [self.defaults ud_observeKey:@"udTestInteger"
                                            options:NSKeyValueObservingOptionNew
                                            handler:^(id _Nullable newValue, id _Nullable oldValue) {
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
