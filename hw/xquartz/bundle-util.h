#import <Foundation/NSThread.h>
#include <pthread.h>

static inline void
create_thread(void (*func)(void))
{
    NSThread *thread = [[NSThread alloc] initWithBlock:^{
        if (func) {
            func();
        }
    }];

    thread.qualityOfService = NSQualityOfServiceUserInitiated;
    [thread start];
}

static pthread_t
create_interactive_thread_with_arg(void * _Nullable (* _Nonnull func)(void * _Nullable), void *arg)
{
    pthread_attr_t attr;
    pthread_t tid;

    pthread_attr_init(&attr);
    pthread_attr_setscope(&attr, PTHREAD_SCOPE_SYSTEM);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    if (&pthread_attr_set_qos_class_np) {
        pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INTERACTIVE, 0);
    }
    pthread_create(&tid, &attr, func, arg);
    pthread_attr_destroy(&attr);

    return tid;
}

