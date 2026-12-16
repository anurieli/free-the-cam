#include <sys/types.h>

/// Whether macOS's sandbox would let process `pid` look up the service `name`. 0: yes. 1: no. -1: there is no such process.
/// `sandbox_check` takes its last argument in a way Swift can't call, so this is C.
int ftc_may_look_up(pid_t pid, const char *name);
