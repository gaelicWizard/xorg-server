#import <Foundation/NSThread.h>

static inline void
create_thread(void *(*func)(void *), void *arg)
{
    NSThread *thread = [[NSThread alloc] initWithBlock:^{
        if (func) {
            func(arg);
        }
    }];

    thread.qualityOfService = NSQualityOfServiceUserInitiated;
    [thread start];
}