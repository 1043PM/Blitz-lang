// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
// The C of tools/run/files.blz. Linux, as all of tools/run/.
#ifndef BLITZ_RUN_FILES_H
#define BLITZ_RUN_FILES_H
#include <fcntl.h>
#include <stdint.h>
#include <unistd.h>

// The 32 digits that say which start of which machine this is, to `to`. 0, or -1 when the system does not say them.
// (Not by File.read, which takes a file for empty whose size the system gives as 0, as every one of /proc.)
static inline int64_t run_boot(uint8_t* to) {
    const int f = open("/proc/sys/kernel/random/boot_id", O_RDONLY | O_CLOEXEC);
    if (f < 0) return -1;
    char said[64];
    const ssize_t n = read(f, said, sizeof said);
    close(f);
    int have = 0;
    for (ssize_t k = 0; k < n; k++) {
        const char c = said[k];
        if (c == '-' || c == '\n') continue;
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) || have == 32) return -1;
        to[have++] = (uint8_t)c;
    }
    return have == 32 ? 0 : -1;
}
#endif
