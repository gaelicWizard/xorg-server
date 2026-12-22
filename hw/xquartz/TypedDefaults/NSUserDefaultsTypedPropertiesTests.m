//
//  NSUserDefaultsTypedPropertiesTests.m
//  Xquartz
//
//  Created by John D Pell on 12/10/26.
//  Copyright © 2026 gaelicWizard.llc. All rights reserved.
//

#import <XCTest/XCTest.h>
#import <limits.h>
#import <objc/message.h>
#import "NSUserDefaults+TypedProperties.h"
#import "NSUserDefaults+BlockKVO.h"

@interface NSUserDefaults (TypedPropertiesTestSuite)
// Native property-list object types + NSURL supported by NSUserDefaults(TypedProperties)
@property (nonatomic, copy, nullable) NSString *tpTestString;
@property (nonatomic, copy, nullable) NSData *tpTestData;
@property (nonatomic, strong, nullable) NSDate *tpTestDate;
@property (nonatomic, strong, nullable) NSNumber *tpTestNumber;
@property (nonatomic, copy, nullable) NSArray<NSString *> *tpTestArray;
@property (nonatomic, copy, nullable) NSDictionary<NSString *, id> *tpTestDictionary;
@property (nonatomic, strong, nullable) id tpTestAny;
@property (nonatomic, copy, nullable) NSURL *tpTestFileURL;
@property (nonatomic, copy, nullable) NSURL *tpTestWebURL;

// Isolated key so KVO clear tests do not collide with NSRegistrationDomain state
@property (nonatomic, copy, nullable) NSString *tpObservedString;

// Scalar types supported by NSUserDefaults(TypedProperties), including idiomatic getter=is... and custom setter=
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, assign, getter=isTpTestBool) BOOL tpTestBool;
@property (nonatomic, assign, setter=updateTpCustomSetterBool:) BOOL tpCustomSetterBool;
@property (nonatomic, assign) long tpTestLong;
@property (nonatomic, assign) NSInteger tpTestInteger;
@property (nonatomic, assign) unsigned long long tpTestUnsignedLongLong;
@property (nonatomic, assign) NSUInteger tpTestUnsignedInteger;
@property (nonatomic, assign) float tpTestFloat;
@property (nonatomic, assign) double tpTestDouble;

// Key used to test KVO registration before first @dynamic property resolution
@property (nonatomic, assign) NSInteger tpLazyKVOInteger;

// Readonly typed property
@property (nonatomic, copy, readonly, nullable) NSString *tpReadonlyString;

// Unsupported @dynamic property type (should be ignored with a diagnostic log, not crash other properties)
@property (nonatomic, assign) int tpUnsupportedInt;
@end

@implementation NSUserDefaults (TypedPropertiesTestSuite)
@dynamic tpTestString;
@dynamic tpTestData;
@dynamic tpTestDate;
@dynamic tpTestNumber;
@dynamic tpTestArray;
@dynamic tpTestDictionary;
@dynamic tpTestAny;
@dynamic tpTestFileURL;
@dynamic tpTestWebURL;
@dynamic tpObservedString;
@dynamic enabled;
@dynamic tpTestBool;
@dynamic tpCustomSetterBool;
@dynamic tpTestLong;
@dynamic tpTestInteger;
@dynamic tpTestUnsignedLongLong;
@dynamic tpTestUnsignedInteger;
@dynamic tpTestFloat;
@dynamic tpTestDouble;
@dynamic tpLazyKVOInteger;
@dynamic tpReadonlyString;
@dynamic tpUnsupportedInt;
@end

@interface NSUserDefaultsTypedPropertiesTests : XCTestCase
@property (nonatomic, copy) NSString *suiteName;
@property (nonatomic, strong) NSUserDefaults *defaults;
@end

@implementation NSUserDefaultsTypedPropertiesTests

- (void)setUp {
    [super setUp];
    self.suiteName = [NSString stringWithFormat:@"org.xquartz.TypedPropertiesTests.%@", [NSUUID UUID].UUIDString];
    self.defaults = [[NSUserDefaults alloc] initWithSuiteName:self.suiteName];
    [self.defaults removePersistentDomainForName:self.suiteName];
}

- (void)tearDown {
    [self.defaults removeAllObserverTokens];
    [self.defaults removePersistentDomainForName:self.suiteName];
    self.defaults = nil;
    [super tearDown];
}

#pragma mark - Supported Types & Write-Only Registration Proxy

- (void)testSupportedTypesAndRegistrationProxy {
    NSData *initialData = [@"hello" dataUsingEncoding:NSUTF8StringEncoding];
    NSDate *initialDate = [NSDate dateWithTimeIntervalSince1970:1700000000];
    NSURL *initialFileURL = [NSURL fileURLWithPath:@"/tmp/xquartz-initial.log"];
    NSURL *initialWebURL = [NSURL URLWithString:@"https://www.xquartz.org/"];

    [self.defaults registerDefaultsWithBlock:^(NSUserDefaults *defaultDefaults) {
        defaultDefaults.tpTestString = @"temporary";
        defaultDefaults.tpTestString = nil; // Verify clearing before re-setting omits/removes key cleanly
        defaultDefaults.tpTestString = @"initial";
        defaultDefaults.tpTestData = initialData;
        defaultDefaults.tpTestDate = initialDate;
        defaultDefaults.tpTestNumber = @99;
        defaultDefaults.tpTestArray = @[@"one", @"two"];
        defaultDefaults.tpTestDictionary = @{@"k": @"v"};
        defaultDefaults.tpTestAny = @"anything";
        defaultDefaults.tpTestFileURL = initialFileURL;
        defaultDefaults.tpTestWebURL = initialWebURL;

        defaultDefaults.enabled = YES;
        defaultDefaults.tpTestBool = YES;
        [defaultDefaults updateTpCustomSetterBool:YES];
        defaultDefaults.tpTestLong = -100000L;
        defaultDefaults.tpTestInteger = 42;
        defaultDefaults.tpTestUnsignedLongLong = ULLONG_MAX - 5;
        defaultDefaults.tpTestUnsignedInteger = 84;
        defaultDefaults.tpTestFloat = 2.5f;
        defaultDefaults.tpTestDouble = 3.75;

        // Write-only target: getters raise NSInvalidArgumentException.
        XCTAssertThrowsSpecificNamed((void)defaultDefaults.tpTestInteger, NSException, NSInvalidArgumentException);
        XCTAssertThrowsSpecificNamed((void)defaultDefaults.tpTestString, NSException, NSInvalidArgumentException);
    }];

    // Verify registered defaults read back cleanly across every supported type.
    XCTAssertEqualObjects(self.defaults.tpTestString, @"initial");
    XCTAssertEqualObjects(self.defaults.tpTestData, initialData);
    XCTAssertEqualObjects(self.defaults.tpTestDate, initialDate);
    XCTAssertEqualObjects(self.defaults.tpTestNumber, @99);
    XCTAssertEqualObjects(self.defaults.tpTestArray, (@[@"one", @"two"]));
    XCTAssertEqualObjects(self.defaults.tpTestDictionary, (@{@"k": @"v"}));
    XCTAssertEqualObjects(self.defaults.tpTestAny, @"anything");
    XCTAssertEqualObjects(self.defaults.tpTestFileURL, initialFileURL);
    XCTAssertEqualObjects(self.defaults.tpTestWebURL, initialWebURL);

    XCTAssertTrue(self.defaults.isEnabled);
    XCTAssertTrue(self.defaults.isTpTestBool);
    XCTAssertTrue(self.defaults.tpCustomSetterBool);
    XCTAssertEqual(self.defaults.tpTestLong, -100000L);
    XCTAssertEqual(self.defaults.tpTestInteger, 42);
    XCTAssertEqual(self.defaults.tpTestUnsignedLongLong, ULLONG_MAX - 5);
    XCTAssertEqual(self.defaults.tpTestUnsignedInteger, (NSUInteger)84);
    XCTAssertEqualWithAccuracy(self.defaults.tpTestFloat, 2.5f, 0.0001f);
    XCTAssertEqualWithAccuracy(self.defaults.tpTestDouble, 3.75, 0.0001);

    // Mutate every typed property and verify persistence.
    NSData *updatedData = [@"world" dataUsingEncoding:NSUTF8StringEncoding];
    NSDate *updatedDate = [NSDate dateWithTimeIntervalSince1970:1800000000];
    NSURL *updatedFileURL = [NSURL fileURLWithPath:@"/tmp/xquartz-updated.log"];
    NSURL *updatedWebURL = [NSURL URLWithString:@"https://www.xquartz.org/releases/"];

    self.defaults.tpTestString = @"updated";
    self.defaults.tpTestData = updatedData;
    self.defaults.tpTestDate = updatedDate;
    self.defaults.tpTestNumber = @1234;
    self.defaults.tpTestArray = @[@"three"];
    self.defaults.tpTestDictionary = @{@"updated": @YES};
    self.defaults.tpTestAny = @[@1, @2];
    self.defaults.tpTestFileURL = updatedFileURL;
    self.defaults.tpTestWebURL = updatedWebURL;

    self.defaults.enabled = NO;
    self.defaults.tpTestBool = NO;
    [self.defaults updateTpCustomSetterBool:NO];
    self.defaults.tpTestLong = 999999L;
    self.defaults.tpTestInteger = -99;
    self.defaults.tpTestUnsignedLongLong = 123456789012345ULL;
    self.defaults.tpTestUnsignedInteger = (NSUInteger)NSIntegerMax + 10ULL;
    self.defaults.tpTestFloat = 6.25f;
    self.defaults.tpTestDouble = 12.25;

    XCTAssertEqualObjects([self.defaults stringForKey:@"tpTestString"], @"updated");
    XCTAssertEqualObjects([self.defaults dataForKey:@"tpTestData"], updatedData);
    XCTAssertEqualObjects([self.defaults objectForKey:@"tpTestDate"], updatedDate);
    XCTAssertEqualObjects([self.defaults objectForKey:@"tpTestNumber"], @1234);
    XCTAssertEqualObjects([self.defaults stringArrayForKey:@"tpTestArray"], (@[@"three"]));
    XCTAssertEqualObjects([self.defaults dictionaryForKey:@"tpTestDictionary"], (@{@"updated": @YES}));
    XCTAssertEqualObjects(self.defaults.tpTestAny, (@[@1, @2]));
    XCTAssertEqualObjects([self.defaults URLForKey:@"tpTestFileURL"], updatedFileURL);
    XCTAssertEqualObjects([self.defaults URLForKey:@"tpTestWebURL"], updatedWebURL);

    XCTAssertFalse(self.defaults.isEnabled);
    XCTAssertFalse([self.defaults boolForKey:@"enabled"]);
    XCTAssertFalse([self.defaults boolForKey:@"tpTestBool"]);
    XCTAssertFalse([self.defaults boolForKey:@"tpCustomSetterBool"]);
    XCTAssertEqual(self.defaults.tpTestLong, 999999L);
    XCTAssertEqual([self.defaults integerForKey:@"tpTestInteger"], -99);
    XCTAssertEqual(self.defaults.tpTestUnsignedLongLong, 123456789012345ULL);
    XCTAssertEqual(self.defaults.tpTestUnsignedInteger, (NSUInteger)NSIntegerMax + 10ULL);
    XCTAssertEqualWithAccuracy([self.defaults floatForKey:@"tpTestFloat"], 6.25f, 0.0001f);
    XCTAssertEqualWithAccuracy([self.defaults doubleForKey:@"tpTestDouble"], 12.25, 0.0001);

    // Setting an object or URL property to nil removes the persisted override and falls back to registered defaults.
    self.defaults.tpTestString = nil;
    self.defaults.tpTestFileURL = nil;
    self.defaults.tpTestWebURL = nil;
    XCTAssertEqualObjects(self.defaults.tpTestString, @"initial");
    XCTAssertEqualObjects(self.defaults.tpTestFileURL, initialFileURL);
    XCTAssertEqualObjects(self.defaults.tpTestWebURL, initialWebURL);

    // Unsupported @dynamic property types remain unresolved without breaking supported properties.
    XCTAssertFalse([self.defaults respondsToSelector:@selector(tpUnsupportedInt)]);
}

- (void)testObjectTypeValidationAndStringCoercion {
    [self.defaults setObject:@123
                      forKey:@"tpTestArray"];
    XCTAssertNil(self.defaults.tpTestArray);

    [self.defaults setObject:@"not-a-date"
                      forKey:@"tpTestDate"];
    XCTAssertNil(self.defaults.tpTestDate);

    // NSString properties use -[NSUserDefaults stringForKey:], which coerces NSNumber values.
    [self.defaults setObject:@123
                      forKey:@"tpTestString"];
    XCTAssertEqualObjects(self.defaults.tpTestString, @"123");
}

#pragma mark - Readonly Properties

- (void)testReadonlyPropertyDiscoveryAndNoSetterResolution {
    NSSet<NSString *> *readonlyKeys = NSUserDefaults.readonlyTypedPropertyKeys;
    XCTAssertTrue([readonlyKeys containsObject:@"tpReadonlyString"]);
    XCTAssertFalse([readonlyKeys containsObject:@"tpTestString"]);

    [self.defaults registerDefaults:@{ @"tpReadonlyString": @"globalFallback" }];
    XCTAssertEqualObjects(self.defaults.tpReadonlyString, @"globalFallback");

    SEL forbiddenSetter = NSSelectorFromString(@"setTpReadonlyString:");
    XCTAssertFalse([self.defaults respondsToSelector:forbiddenSetter]);
    XCTAssertThrowsSpecificNamed(((void (*)(id, SEL, id))objc_msgSend)(self.defaults, forbiddenSetter, @"override"),
                                 NSException,
                                 NSInvalidArgumentException);
}

#pragma mark - Block Observation & NSThread Delivery

- (void)testObserveKeyOnMainAndNSNullNormalization {
    XCTestExpectation *setExpectation = [self expectationWithDescription:@"Main thread notified on set"];
    XCTestExpectation *clearExpectation = [self expectationWithDescription:@"Main thread notified on clear"];

    __block NSInteger callbackCount = 0;
    [self.defaults observeKeyOnMain:@"tpObservedString"
                              block:^(id newValue, id oldValue, NSDictionary<NSKeyValueChangeKey, id> *change) {
        XCTAssertTrue([NSThread isMainThread]);
        XCTAssertNotNil(change);
        callbackCount++;
        if (callbackCount == 1) {
            XCTAssertNil(oldValue);
            XCTAssertEqualObjects(newValue, @"hello");
            [setExpectation fulfill];
        } else if (callbackCount == 2) {
            XCTAssertEqualObjects(oldValue, @"hello");
            XCTAssertNil(newValue);
            [clearExpectation fulfill];
        }
    }];

    self.defaults.tpObservedString = @"hello";
    self.defaults.tpObservedString = nil;

    [self waitForExpectations:@[setExpectation, clearExpectation]
                      timeout:2.0];
}

- (void)testObserveKeyBeforeLazyDynamicResolutionDeliversOnce {
    // Verify NSKVONotifying_NSUserDefaults resolves uncached @dynamic properties and delivers a single notification.
    __block NSInteger eventCount = 0;
    __block id lastValue = nil;
    [self.defaults observeKey:@"tpLazyKVOInteger"
                        block:^(id newValue, id oldValue, NSDictionary<NSKeyValueChangeKey, id> *change) {
        (void)oldValue;
        (void)change;
        eventCount++;
        lastValue = newValue;
    }];

    self.defaults.tpLazyKVOInteger = 555;
    XCTAssertEqual(eventCount, 1);
    XCTAssertEqualObjects(lastValue, @555);
}

- (void)testObserveKeyWithInitialOptionAndImmediateRemoveAll {
    self.defaults.tpObservedString = @"seedValue";

    __block NSInteger callbackCount = 0;
    __block id initialNewValue = nil;
    __weak NSUserDefaults *weakDefaults = self.defaults;

    [self.defaults observeKey:@"tpObservedString"
                      options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew
                     onThread:nil
                        block:^(id newValue, id oldValue, NSDictionary<NSKeyValueChangeKey, id> *change) {
        (void)oldValue;
        (void)change;
        callbackCount++;
        initialNewValue = newValue;
        // Token must already be in UDObserverRegistry so removeAllObserverTokens invalidates it immediately.
        [weakDefaults removeAllObserverTokens];
    }];

    XCTAssertEqual(callbackCount, 1);
    XCTAssertEqualObjects(initialNewValue, @"seedValue");

    self.defaults.tpObservedString = @"afterInvalidate";
    XCTAssertEqual(callbackCount, 1);
}

- (void)testWorkerNSThreadDelivery {
    XCTestExpectation *threadReady = [self expectationWithDescription:@"Worker thread run loop started"];
    XCTestExpectation *delivered = [self expectationWithDescription:@"Block delivered on worker NSThread"];

    __block BOOL keepRunning = YES;
    NSThread *workerThread = [[NSThread alloc] initWithBlock:^{
        @autoreleasepool {
            NSPort *keepAlivePort = [NSMachPort port];
            [[NSRunLoop currentRunLoop] addPort:keepAlivePort
                                        forMode:NSDefaultRunLoopMode];
            [threadReady fulfill];
            while (keepRunning && [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                                           beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]) {
            }
            [[NSRunLoop currentRunLoop] removePort:keepAlivePort
                                           forMode:NSDefaultRunLoopMode];
        }
    }];
    workerThread.name = @"org.xquartz.TypedPropertiesTests.Worker";
    [workerThread start];

    [self waitForExpectations:@[threadReady]
                      timeout:2.0];

    [self.defaults observeKey:@"tpTestInteger"
                      options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld
                     onThread:workerThread
                        block:^(id newValue, id oldValue, NSDictionary<NSKeyValueChangeKey, id> *change) {
        (void)oldValue;
        (void)change;
        XCTAssertEqualObjects([NSThread currentThread], workerThread);
        XCTAssertEqualObjects(newValue, @123);
        [delivered fulfill];
    }];

    self.defaults.tpTestInteger = 123;

    [self waitForExpectations:@[delivered]
                      timeout:2.0];
    keepRunning = NO;
    [workerThread cancel];
}

- (void)testObserveKeyConvenienceDeliversSynchronously {
    __block BOOL invokedSynchronously = NO;
    __block id capturedOld = nil;
    __block id capturedNew = nil;

    self.defaults.tpTestBool = NO;
    [self.defaults observeKey:@"tpTestBool"
                        block:^(id newValue, id oldValue, NSDictionary<NSKeyValueChangeKey, id> *change) {
        (void)change;
        capturedOld = oldValue;
        capturedNew = newValue;
        invokedSynchronously = YES;
    }];

    self.defaults.tpTestBool = YES;
    XCTAssertTrue(invokedSynchronously);
    XCTAssertEqualObjects(capturedOld, @NO);
    XCTAssertEqualObjects(capturedNew, @YES);
}

- (void)testTokenInvalidationAndRemoveAllObserverTokens {
    __block NSInteger stringCount = 0;
    __block NSInteger integerCount = 0;

    UDBlockObserverToken *token1 = [self.defaults observeKey:@"tpObservedString"
                                                       block:^(id newValue, id oldValue, NSDictionary<NSKeyValueChangeKey, id> *change) {
        (void)newValue;
        (void)oldValue;
        (void)change;
        stringCount++;
    }];
    [self.defaults observeKey:@"tpTestInteger"
                        block:^(id newValue, id oldValue, NSDictionary<NSKeyValueChangeKey, id> *change) {
        (void)newValue;
        (void)oldValue;
        (void)change;
        integerCount++;
    }];

    self.defaults.tpObservedString = @"first";
    self.defaults.tpTestInteger = 1;
    XCTAssertEqual(stringCount, 1);
    XCTAssertEqual(integerCount, 1);

    [token1 invalidate];
    [token1 invalidate]; // Safe to call repeatedly

    self.defaults.tpObservedString = @"second";
    self.defaults.tpTestInteger = 2;
    XCTAssertEqual(stringCount, 1);
    XCTAssertEqual(integerCount, 2);

    [self.defaults removeAllObserverTokens];

    self.defaults.tpObservedString = @"third";
    self.defaults.tpTestInteger = 3;
    XCTAssertEqual(stringCount, 1);
    XCTAssertEqual(integerCount, 2);
}

- (void)testObserveKeyArgumentValidation {
    XCTAssertThrowsSpecificNamed([self.defaults observeKey:@""
                                                     block:^(id newValue, id oldValue, NSDictionary<NSKeyValueChangeKey, id> *change) {
        (void)newValue;
        (void)oldValue;
        (void)change;
    }], NSException, NSInvalidArgumentException);

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnonnull"
    XCTAssertThrowsSpecificNamed([self.defaults observeKey:@"tpObservedString"
                                                     block:nil],
                                 NSException,
                                 NSInvalidArgumentException);
#pragma clang diagnostic pop
}

#pragma mark - Cross-Process cfprefsd Update

- (void)testCrossProcessUpdateViaDefaultsCLI {
    XCTestExpectation *externalWriteExpectation = [self expectationWithDescription:@"Observed external defaults write"];

    [self.defaults observeKeyOnMain:@"tpObservedString"
                              block:^(id newValue, id oldValue, NSDictionary<NSKeyValueChangeKey, id> *change) {
        (void)oldValue;
        (void)change;
        if ([newValue isEqual:@"fromCLI"]) {
            [externalWriteExpectation fulfill];
        }
    }];

    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/defaults"];
    task.arguments = @[@"write", self.suiteName, @"tpObservedString", @"-string", @"fromCLI"];

    NSError *launchError = nil;
    BOOL launched = [task launchAndReturnError:&launchError];
    XCTAssertTrue(launched, @"Failed to launch /usr/bin/defaults: %@", launchError);
    [task waitUntilExit];
    XCTAssertEqual(task.terminationStatus, 0);

    [self waitForExpectations:@[externalWriteExpectation]
                      timeout:3.0];
    XCTAssertEqualObjects(self.defaults.tpObservedString, @"fromCLI");
}

#pragma mark - CLI Argument Parsing & NSArgumentDomain

- (void)testParsedTypedDefaultsAllTypesAndUnconsumedOrder {
    NSArray<NSString *> *args = @[
        @":0",
        @"-tpTestString", @"from-cli",
        @"--tpTestInteger=-42",
        @"-tpTestUnsignedInteger=18446744073709551600",
        @"--tpTestFloat", @"2.25",
        @"-tpTestDouble=6.5",
        @"-enabled",
        @"-listen", @"tcp",
        @"-tpTestBool", @"false",
        @"--tpCustomSetterBool=1",
        @"-tpTestNumber", @"77",
        @"-tpTestArray", @"[\"alpha\", \"beta\"]",
        @"-tpTestDictionary", @"{ key = val; }",
        @"-tpTestData", @"<deadbeef>",
        @"-tpTestDate", @"2026-01-02T03:04:05Z",
        @"-tpTestAny", @"/raw/path/with/slashes",
        @"-tpTestFileURL", @"/tmp/xquartz-cli.log",
        @"--tpTestWebURL=https://www.xquartz.org/cli",
        @"--",
        @"-tpTestString", @"ignored-after-sentinel",
    ];

    NSArray<NSString *> *unconsumed = nil;
    NSError *error = nil;
    NSDictionary<NSString *, id> *parsed =
        [NSUserDefaults parsedTypedDefaultsFromArguments:args
                                     unconsumedArguments:&unconsumed
                                                    mode:UDArgumentApplyModeMergeIntoExisting
                                                   error:&error];
    XCTAssertNil(error);
    XCTAssertNotNil(parsed);

    XCTAssertEqualObjects(parsed[@"tpTestString"], @"from-cli");
    XCTAssertEqualObjects(parsed[@"tpTestInteger"], @(-42));
    XCTAssertEqualObjects(parsed[@"tpTestUnsignedInteger"], @(18446744073709551600ULL));
    XCTAssertEqualWithAccuracy([parsed[@"tpTestFloat"] floatValue], 2.25f, 0.0001f);
    XCTAssertEqualWithAccuracy([parsed[@"tpTestDouble"] doubleValue], 6.5, 0.0001);
    XCTAssertEqualObjects(parsed[@"enabled"], @YES);
    XCTAssertEqualObjects(parsed[@"tpTestBool"], @NO);
    XCTAssertEqualObjects(parsed[@"tpCustomSetterBool"], @YES);
    XCTAssertEqualObjects(parsed[@"tpTestNumber"], @77);
    XCTAssertEqualObjects(parsed[@"tpTestArray"], (@[@"alpha", @"beta"]));
    XCTAssertEqualObjects(parsed[@"tpTestDictionary"], (@{@"key": @"val"}));
    const uint8_t expectedBytes[] = { 0xde, 0xad, 0xbe, 0xef };
    XCTAssertEqualObjects(parsed[@"tpTestData"], [NSData dataWithBytes:expectedBytes
                                                                length:sizeof(expectedBytes)]);
    XCTAssertTrue([parsed[@"tpTestDate"] isKindOfClass:[NSDate class]]);
    XCTAssertEqualObjects(parsed[@"tpTestAny"], @"/raw/path/with/slashes");
    XCTAssertEqualObjects(parsed[@"tpTestFileURL"], [NSURL fileURLWithPath:@"/tmp/xquartz-cli.log"]);
    XCTAssertEqualObjects(parsed[@"tpTestWebURL"], [NSURL URLWithString:@"https://www.xquartz.org/cli"]);

    NSArray<NSString *> *expectedUnconsumed = @[
        @":0",
        @"-listen", @"tcp",
        @"--",
        @"-tpTestString", @"ignored-after-sentinel",
    ];
    XCTAssertEqualObjects(unconsumed, expectedUnconsumed);
}

- (void)testParsedTypedDefaultsErrorsAndReadonlyPolicy {
    NSError *error = nil;
    XCTAssertNil([NSUserDefaults parsedTypedDefaultsFromArguments:@[@"-tpTestInteger"]
                                               unconsumedArguments:nil
                                                              mode:UDArgumentApplyModeMergeIntoExisting
                                                             error:&error]);
    XCTAssertEqual(error.domain, UDTypedPropertiesErrorDomain);
    XCTAssertEqual(error.code, UDTypedPropertiesErrorMissingArgumentValue);

    error = nil;
    XCTAssertNil(([NSUserDefaults parsedTypedDefaultsFromArguments:@[@"-tpTestInteger", @"not-an-int"]
                                                 unconsumedArguments:nil
                                                                mode:UDArgumentApplyModeMergeIntoExisting
                                                               error:&error]));
    XCTAssertEqual(error.code, UDTypedPropertiesErrorInvalidArgumentValue);

    error = nil;
    XCTAssertNil(([NSUserDefaults parsedTypedDefaultsFromArguments:@[@"-tpTestUnsignedInteger", @"-5"]
                                                 unconsumedArguments:nil
                                                                mode:UDArgumentApplyModeMergeIntoExisting
                                                               error:&error]));
    XCTAssertEqual(error.code, UDTypedPropertiesErrorInvalidArgumentValue);

    error = nil;
    XCTAssertNil(([NSUserDefaults parsedTypedDefaultsFromArguments:@[@"-tpTestDouble", @"NaN"]
                                                 unconsumedArguments:nil
                                                                mode:UDArgumentApplyModeMergeIntoExisting
                                                               error:&error]));
    XCTAssertEqual(error.code, UDTypedPropertiesErrorInvalidArgumentValue);

    error = nil;
    XCTAssertNil(([NSUserDefaults parsedTypedDefaultsFromArguments:@[@"-tpTestArray", @"123"]
                                                 unconsumedArguments:nil
                                                                mode:UDArgumentApplyModeMergeIntoExisting
                                                               error:&error]));
    XCTAssertEqual(error.code, UDTypedPropertiesErrorInvalidArgumentValue);

    error = nil;
    XCTAssertNil(([NSUserDefaults parsedTypedDefaultsFromArguments:@[@"-tpTestWebURL", @"not a url"]
                                                 unconsumedArguments:nil
                                                                mode:UDArgumentApplyModeMergeIntoExisting
                                                               error:&error]));
    XCTAssertEqual(error.code, UDTypedPropertiesErrorInvalidArgumentValue);

    error = nil;
    XCTAssertNil(([NSUserDefaults parsedTypedDefaultsFromArguments:@[@"-tpReadonlyString", @"cli-ro"]
                                                 unconsumedArguments:nil
                                                                mode:UDArgumentApplyModeMergeIntoExisting
                                                               error:&error]));
    XCTAssertEqual(error.code, UDTypedPropertiesErrorReadonlyProperty);

    error = nil;
    NSDictionary<NSString *, id> *allowed =
        [NSUserDefaults parsedTypedDefaultsFromArguments:@[@"-tpReadonlyString", @"cli-ro"]
                                     unconsumedArguments:nil
                                                    mode:UDArgumentApplyModeAllowReadonly
                                                   error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects(allowed[@"tpReadonlyString"], @"cli-ro");
}

- (void)testApplyTypedDefaultsFromArgcArgvAndKVO {
    NSUserDefaults *appDefaults = [[NSUserDefaults alloc] init];
    NSDictionary<NSString *, id> *savedArgDomain = [appDefaults volatileDomainForName:NSArgumentDomain];

    @try {
        [appDefaults registerDefaultsWithBlock:^(NSUserDefaults *defaultDefaults) {
            defaultDefaults.tpTestString = @"registered";
            defaultDefaults.tpTestInteger = 10;
        }];

        NSMutableArray<NSString *> *stringTransitions = [NSMutableArray array];
        NSMutableArray<NSString *> *intTransitions = [NSMutableArray array];
        [appDefaults observeKey:@"tpTestString"
                          block:^(id newValue, id oldValue, NSDictionary<NSKeyValueChangeKey, id> *change) {
            (void)change;
            [stringTransitions addObject:[NSString stringWithFormat:@"%@->%@", oldValue, newValue]];
        }];
        [appDefaults observeKey:@"tpTestInteger"
                          block:^(id newValue, id oldValue, NSDictionary<NSKeyValueChangeKey, id> *change) {
            (void)change;
            [intTransitions addObject:[NSString stringWithFormat:@"%@->%@", oldValue, newValue]];
        }];

        const char *argvWithProg[] = {
            "/Applications/Utilities/XQuartz.app/Contents/MacOS/X11.bin",
            "-tpTestString", "override-1",
            "-tpTestInteger", "99",
            "-tpTestFileURL", "/tmp/xquartz-argdomain.log",
            "-tpTestWebURL", "https://www.xquartz.org/argdomain",
            "-unknown", "value",
        };
        NSError *error = nil;
        NSArray<NSString *> *unconsumed =
            [appDefaults applyTypedDefaultsFromArgc:(int)(sizeof(argvWithProg) / sizeof(argvWithProg[0]))
                                               argv:argvWithProg
                                includesProgramName:YES
                                               mode:UDArgumentApplyModeReplaceExisting
                                              error:&error];
        XCTAssertNil(error);
        XCTAssertEqualObjects(unconsumed, (@[@"-unknown", @"value"]));
        XCTAssertEqualObjects(appDefaults.tpTestString, @"override-1");
        XCTAssertEqual(appDefaults.tpTestInteger, 99);
        XCTAssertEqualObjects(appDefaults.tpTestFileURL, [NSURL fileURLWithPath:@"/tmp/xquartz-argdomain.log"]);
        XCTAssertEqualObjects(appDefaults.tpTestWebURL, [NSURL URLWithString:@"https://www.xquartz.org/argdomain"]);

        // Merge preserves tpTestInteger=99 while updating tpTestString; includesProgramName:NO parses argv[0].
        const char *argvSlice[] = { "--tpTestString=override-2", ":1" };
        unconsumed = [appDefaults applyTypedDefaultsFromArgc:2
                                                        argv:argvSlice
                                         includesProgramName:NO
                                                        mode:UDArgumentApplyModeMergeIntoExisting
                                                       error:&error];
        XCTAssertNil(error);
        XCTAssertEqualObjects(unconsumed, (@[@":1"]));
        XCTAssertEqualObjects(appDefaults.tpTestString, @"override-2");
        XCTAssertEqual(appDefaults.tpTestInteger, 99);

        // Replace mode drops previous NSArgumentDomain entries and falls back to NSRegistrationDomain.
        unconsumed = [appDefaults applyTypedDefaultsFromArguments:@[@"-tpTestString", @"override-3"]
                                                             mode:UDArgumentApplyModeReplaceExisting
                                                            error:&error];
        XCTAssertNil(error);
        XCTAssertEqualObjects(unconsumed, @[]);
        XCTAssertEqualObjects(appDefaults.tpTestString, @"override-3");
        XCTAssertEqual(appDefaults.tpTestInteger, 10);

        XCTAssertEqualObjects(stringTransitions, (@[
            @"registered->override-1",
            @"override-1->override-2",
            @"override-2->override-3",
        ]));
        XCTAssertEqualObjects(intTransitions, (@[
            @"10->99",
            @"99->10",
        ]));

        // Invalid parse leaves existing NSArgumentDomain untouched.
        error = nil;
        XCTAssertNil(([appDefaults applyTypedDefaultsFromArguments:@[@"-tpTestInteger", @"bad"]
                                                              mode:UDArgumentApplyModeReplaceExisting
                                                             error:&error]));
        XCTAssertNotNil(error);
        XCTAssertEqualObjects(appDefaults.tpTestString, @"override-3");
    } @finally {
        [appDefaults removeAllObserverTokens];
        if ([appDefaults volatileDomainForName:NSArgumentDomain]) {
            [appDefaults removeVolatileDomainForName:NSArgumentDomain];
        }
        if (savedArgDomain) {
            [appDefaults setVolatileDomain:savedArgDomain
                                   forName:NSArgumentDomain];
        }
    }
}

@end
