#import "XQLog.h"
#include <string.h>
#include <unistd.h>

os_log_t XQDefaultLog = nil;

__attribute__((constructor))
static void _XQInitDefaultLog(void) {
    const char *subsystem = NSBundle.mainBundle.bundleIdentifier.UTF8String ?: "com.yourcompany.app";
    XQDefaultLog = os_log_create(subsystem, "General");
}

dispatch_io_t os_log_descriptor(os_log_t log,
                                os_log_type_t type,
                                int fd,
                                XQLogDescriptorMode mode,
                                size_t maxLineLength,
                                NSTimeInterval flushTimeout) {
    if (fd < 0) return nil;
    if (maxLineLength == 0) maxLineLength = 1024;
    if (flushTimeout <= 0) flushTimeout = 1.5;

    os_log_t targetLog = log ?: OS_LOG_DEFAULT;

    int read_fd = fd;
    if (mode == XQLogDescriptorModeWrite) {
        int pipe_fds[2];
        if (pipe(pipe_fds) != 0) return nil;

        fflush(NULL);
        if (dup2(pipe_fds[1], fd) < 0) {
            close(pipe_fds[0]);
            close(pipe_fds[1]);
            return nil;
        }
        close(pipe_fds[1]);
        read_fd = pipe_fds[0];
    }

    dispatch_queue_t queue = dispatch_queue_create("com.app.os_log_descriptor", DISPATCH_QUEUE_SERIAL);
    NSMutableData *lineBuffer = [NSMutableData dataWithCapacity:maxLineLength + 1];

    void (^flushBuffer)(void) = ^{
        if (lineBuffer.length == 0) return;
        uint8_t nul = 0;
        [lineBuffer appendBytes:&nul length:1];
        os_log_with_type(targetLog, type, "%{public}s", (const char *)lineBuffer.bytes);
        [lineBuffer setLength:0];
    };

    dispatch_source_t flushTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(flushTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    dispatch_source_set_event_handler(flushTimer, ^{
        flushBuffer();
        dispatch_source_set_timer(flushTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    });
    dispatch_resume(flushTimer);

    dispatch_io_t channel = dispatch_io_create(DISPATCH_IO_STREAM, read_fd, queue, ^(int error) {
        dispatch_source_cancel(flushTimer);
        close(read_fd);
    });
    if (!channel) {
        dispatch_source_cancel(flushTimer);
        close(read_fd);
        return nil;
    }

    dispatch_io_set_low_water(channel, 1);

    dispatch_io_read(channel, 0, SIZE_MAX, queue, ^(bool done, dispatch_data_t data, int error) {
        if (data && dispatch_data_get_size(data) > 0) {
            dispatch_data_apply(data, ^bool(dispatch_data_t region, size_t offset, const void *buffer, size_t size) {
                const uint8_t *ptr = (const uint8_t *)buffer;
                const uint8_t *end = ptr + size;

                while (ptr < end) {
                    size_t avail = (size_t)(end - ptr);
                    size_t spaceLeft = maxLineLength - lineBuffer.length;
                    size_t scanLen = MIN(avail, spaceLeft);

                    const uint8_t *nl = memchr(ptr, '\n', scanLen);
                    if (nl) {
                        [lineBuffer appendBytes:ptr length:(size_t)(nl - ptr)];
                        flushBuffer();
                        ptr = nl + 1;
                    } else {
                        [lineBuffer appendBytes:ptr length:scanLen];
                        ptr += scanLen;
                        if (lineBuffer.length >= maxLineLength) {
                            flushBuffer();
                        }
                    }
                }
                return true;
            });
        }

        if (done) {
            flushBuffer();
            dispatch_io_close(channel, 0);
        } else if (lineBuffer.length > 0) {
            uint64_t delayNs = (uint64_t)(flushTimeout * NSEC_PER_SEC);
            dispatch_source_set_timer(flushTimer, dispatch_time(DISPATCH_TIME_NOW, delayNs), DISPATCH_TIME_FOREVER, delayNs / 10);
        } else {
            dispatch_source_set_timer(flushTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
        }
    });

    return channel;
}
