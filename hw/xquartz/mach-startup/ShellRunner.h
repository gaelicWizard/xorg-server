#ifndef ShellRunner_h
#define ShellRunner_h

#include <stdbool.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Spawns a command string in a non-interactive login shell.
/// @param command The shell command string to execute (UTF-8).
/// @param out_pid Optional pointer to receive the child PID (or -1 on failure).
/// @return true if the process launched successfully, false otherwise.
bool run_in_login_shell(const char *command, pid_t *out_pid);

#ifdef __cplusplus
}
#endif

#endif /* ShellRunner_h */
