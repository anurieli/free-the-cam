#include "JobsC.h"

extern int sandbox_check(pid_t pid, const char *operation, int type, ...);

int ftc_may_look_up(pid_t pid, const char *name) {
    // 2: the name of a service. 0x40000000: don't report it in the system log.
    return sandbox_check(pid, "mach-lookup", 2 | 0x40000000, name);
}
