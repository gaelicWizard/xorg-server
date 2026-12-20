#ifndef XQLOG_H
#define XQLOG_H

#include <dispatch/dispatch.h>
#include <os/log.h>
#include <stddef.h>

#ifdef __OBJC__
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
#define _XQ_EXTERN FOUNDATION_EXTERN
#define _XQ_NULLABLE _Nullable
#define _XQ_NIL nil
typedef NSTimeInterval XQLogTimeInterval;
#else
#include <CoreFoundation/CoreFoundation.h>
#ifdef __cplusplus
#define _XQ_EXTERN extern "C"
#else
#define _XQ_EXTERN extern
#endif
#define _XQ_NULLABLE
#define _XQ_NIL NULL
typedef double XQLogTimeInterval;
#endif

/// Global default `os_log_t`, initialized automatically before `main()`.
_XQ_EXTERN _XQ_NULLABLE os_log_t XQDefaultLog;

#ifdef XQ_LOG_CATEGORY
static _XQ_NULLABLE os_log_t _XQFileLog = _XQ_NIL;

__attribute__((constructor))
static void _XQInitFileLog(void) {
    const char *subsystem = "com.yourcompany.app";
#ifdef __OBJC__
    const char *bundleID = NSBundle.mainBundle.bundleIdentifier.UTF8String;
    if (bundleID != NULL) {
        subsystem = bundleID;
    }
#else
    char bundleIDBuf[256];
    CFBundleRef mainBundle = CFBundleGetMainBundle();
    if (mainBundle != NULL) {
        CFStringRef bundleID = CFBundleGetIdentifier(mainBundle);
        if (bundleID != NULL && CFStringGetCString(bundleID, bundleIDBuf, sizeof(bundleIDBuf), kCFStringEncodingUTF8)) {
            subsystem = bundleIDBuf;
        }
    }
#endif
    _XQFileLog = os_log_create(subsystem, XQ_LOG_CATEGORY);
}
#define _XQ_ACTIVE_LOG (_XQFileLog ?: OS_LOG_DEFAULT)
#else
#define _XQ_ACTIVE_LOG (XQDefaultLog ?: OS_LOG_DEFAULT)
#endif

// Stringification helpers for __LINE__
#define _XQ_STR_IMPL(x) #x
#define _XQ_STR(x) _XQ_STR_IMPL(x)

// Leading '@' stripper so both @"..." (ObjC) and "..." (C / ObjC) pass natively into os_log
#define _XQ_STRIP_AT_IMPL_@@
#define _XQ_STRIP_AT_IMPL_@
#define _XQ_STRIP_AT_PASTE(prefix, str) prefix ## str
#define _XQ_STRIP_AT(str) _XQ_STRIP_AT_PASTE(_XQ_STRIP_AT_IMPL_@, str)

#ifndef __FILE_NAME__
#define __FILE_NAME__ __FILE__
#endif

// Core logging macro enforcing literal format strings and baking [File:Line] + function metadata
#define _XQ_LOG_IMPL(log_obj, log_fn, fmt, ...) do { \
    _Static_assert(__builtin_constant_p(fmt), "Format string must be a string literal"); \
    _Pragma("clang diagnostic push") \
    _Pragma("clang diagnostic ignored \"-Wgnu-zero-variadic-macro-arguments\"") \
    log_fn((log_obj), ("[" __FILE_NAME__ ":" _XQ_STR(__LINE__) "] %{public}s — " _XQ_STRIP_AT(fmt)), __PRETTY_FUNCTION__, ##__VA_ARGS__); \
    _Pragma("clang diagnostic pop") \
} while (0)

// Severity macros using the active default or file-scoped category log
#define XQLog(fmt, ...)      _XQ_LOG_IMPL(_XQ_ACTIVE_LOG, os_log,       fmt, ##__VA_ARGS__)
#define XQLogInfo(fmt, ...)  _XQ_LOG_IMPL(_XQ_ACTIVE_LOG, os_log_info,  fmt, ##__VA_ARGS__)
#define XQLogDebug(fmt, ...) _XQ_LOG_IMPL(_XQ_ACTIVE_LOG, os_log_debug, fmt, ##__VA_ARGS__)
#define XQLogError(fmt, ...) _XQ_LOG_IMPL(_XQ_ACTIVE_LOG, os_log_error, fmt, ##__VA_ARGS__)
#define XQLogFault(fmt, ...) _XQ_LOG_IMPL(_XQ_ACTIVE_LOG, os_log_fault, fmt, ##__VA_ARGS__)

// Explicit os_log_t variants (also guarded against NULL/nil)
#define XQLogTo(log, fmt, ...)      _XQ_LOG_IMPL(((log) ?: OS_LOG_DEFAULT), os_log,       fmt, ##__VA_ARGS__)
#define XQLogInfoTo(log, fmt, ...)  _XQ_LOG_IMPL(((log) ?: OS_LOG_DEFAULT), os_log_info,  fmt, ##__VA_ARGS__)
#define XQLogDebugTo(log, fmt, ...) _XQ_LOG_IMPL(((log) ?: OS_LOG_DEFAULT), os_log_debug, fmt, ##__VA_ARGS__)
#define XQLogErrorTo(log, fmt, ...) _XQ_LOG_IMPL(((log) ?: OS_LOG_DEFAULT), os_log_error, fmt, ##__VA_ARGS__)
#define XQLogFaultTo(log, fmt, ...) _XQ_LOG_IMPL(((log) ?: OS_LOG_DEFAULT), os_log_fault, fmt, ##__VA_ARGS__)

typedef long XQLogDescriptorMode;
enum {
    XQLogDescriptorModeRead  = 0L, // Read directly from fd (pass dup(fd) if owned elsewhere)
    XQLogDescriptorModeWrite = 1L  // Redirect writes to fd into an internal pipe (e.g., STDOUT_FILENO, STDERR_FILENO)
};

/// Monitors `fd` asynchronously and forwards lines to `log` at `type`.
/// Flushes on '\n' (via memchr), EOF, when buffered bytes hit `maxLineLength` (default 1024 if 0),
/// or after `flushTimeout` seconds of inactivity (default 1.5s if <= 0).
/// Returns the dispatch_io_t channel (call `dispatch_io_close(channel, DISPATCH_IO_STOP)` to stop early),
/// or NULL/nil on error.
_XQ_EXTERN _XQ_NULLABLE dispatch_io_t os_log_descriptor(os_log_t log,
                                                        os_log_type_t type,
                                                        int fd,
                                                        XQLogDescriptorMode mode,
                                                        size_t maxLineLength,
                                                        XQLogTimeInterval flushTimeout);

#ifdef __OBJC__
NS_ASSUME_NONNULL_END
#endif

#endif /* XQLOG_H */
