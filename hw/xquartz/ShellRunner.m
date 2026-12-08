#import "ShellRunner.h"
#import <Foundation/Foundation.h>
#include <pwd.h>
#include <unistd.h>

#define DEFAULT_SHELL  "/bin/sh"

static NSString *GetUserLoginShell(void) {
    const char *envShell = getenv("SHELL");
    if (envShell != NULL && envShell[0] != '\0' && access(envShell, X_OK) == 0) {
        return [NSString stringWithUTF8String:envShell];
    }

    struct passwd *pw = getpwuid(getuid());
    if (pw != NULL && pw->pw_shell != NULL && pw->pw_shell[0] != '\0' && access(pw->pw_shell, X_OK) == 0) {
        return [NSString stringWithUTF8String:pw->pw_shell];
    }

    /*const char *prefsShell = command_from_prefs("login_shell", DEFAULT_SHELL);
    if (prefsShell != NULL && prefsShell[0] != '\0' && access(prefsShell, X_OK) == 0) {
        return [NSString stringWithUTF8String:prefsShell];
    } /**/

    return @"/bin/sh";
}

bool run_in_login_shell(const char *command, pid_t *out_pid) {
    if (out_pid != NULL) {
        *out_pid = -1;
    }
    if (command == NULL || command[0] == '\0') {
        return false;
    }

    @autoreleasepool {
        NSString *cmdString = [NSString stringWithUTF8String:command];
        if (!cmdString) {
            return false; // Invalid UTF-8
        }

        NSTask *task = [[NSTask alloc] init];
        task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/login"];
        
        // -pqf: Login shell for current user (no login prompt)
        // -c: Execute command string and exit (non-interactive)
        task.arguments = @[@"-pqf", GetUserLoginShell(), @"-c", cmdString];

        // Detach standard I/O so the child doesn't hang waiting on terminal input
        // or pollute the parent's stdout/stderr
        task.standardInput = [NSFileHandle fileHandleWithNullDevice];
        //task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
        //task.standardError = [NSFileHandle fileHandleWithNullDevice];

        // Setting terminationHandler ensures NSTask automatically reaps the process
        // in the background without blocking threads or leaving zombies.
        task.terminationHandler = ^(NSTask *finishedTask) {
            // Optional: inspect finishedTask.terminationStatus here if needed
        };

        NSError *error = nil;
        if (![task launchAndReturnError:&error]) {
            NSLog(@"Failed to launch login shell command: %@", error.localizedDescription);
            return false;
        }

        if (out_pid != NULL) {
            *out_pid = task.processIdentifier;
        }

        return true;
    }
}
