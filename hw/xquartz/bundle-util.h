#import <Foundation/NSThread.h>

static inline void
create_thread(void *(*func)())
{
    NSThread *thread = [[NSThread alloc] initWithBlock:^{
        if (func) {
            func();
        }
    }];

    thread.qualityOfService = NSQualityOfServiceUserInitiated;
    [thread start];
}
