// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
// The C of tools/run/pipe.blz: a pipe that is read as it fills, or written as it empties. Linux, as all of tools/run/.
#ifndef BLITZ_RUN_PIPE_H
#define BLITZ_RUN_PIPE_H
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <time.h>
#include <unistd.h>

// A new pipe: ends[0] is read, ends[1] written. Neither is one of the three standard streams, which may be
// closed here, and neither is handed on to a program. 0, or -1.
static inline int64_t run_pipe_new(int64_t* ends) {
    int made[2];
    if (pipe(made) != 0) return -1;
    for (int k = 0; k < 2; k++) {
        ends[k] = fcntl(made[k], F_DUPFD_CLOEXEC, 3);
        close(made[k]);
    }
    if (ends[0] >= 0 && ends[1] >= 0) return 0;
    for (int k = 0; k < 2; k++) if (ends[k] >= 0) close((int)ends[k]);
    return -1;
}

// What it holds now, `room` bytes at most, to `to`, after waiting `ms` for some: how many. 0 when nobody can
// write to it any more, -1 when nothing came or a signal did, -2 when it cannot be read.
static inline int64_t run_pipe_read(int64_t from, uint8_t* to, int64_t room, int64_t ms) {
    struct pollfd p = { (int)from, POLLIN, 0 };
    const int r = poll(&p, 1, (int)ms);
    if (r == 0) return -1;
    if (r < 0) return errno == EINTR ? -1 : -2;
    const ssize_t n = read((int)from, to, (size_t)room);
    if (n < 0) return errno == EINTR ? -1 : -2;
    return n;
}

// `size` bytes at most to `to`, as many as it takes now, after waiting `ms` for it to take some: how many. -1 when it
// took none or a signal came, -2 when nobody reads it any more or it cannot be written. SIGPIPE is ignored by whoever
// calls this.
static inline int64_t run_pipe_write(int64_t to, const uint8_t* text, int64_t size, int64_t ms) {
    const int how = fcntl((int)to, F_GETFL);
    if (how < 0 || ((how & O_NONBLOCK) == 0 && fcntl((int)to, F_SETFL, how | O_NONBLOCK) != 0)) return -2;
    struct pollfd p = { (int)to, POLLOUT, 0 };
    const int r = poll(&p, 1, (int)ms);
    if (r == 0) return -1;
    if (r < 0) return errno == EINTR ? -1 : -2;
    const ssize_t n = write((int)to, text, (size_t)size);
    if (n < 0) return errno == EINTR || errno == EAGAIN ? -1 : -2;
    return n;
}

static inline void run_pipe_close(int64_t end) { close((int)end); }

// A signal more while one waits for its answer ends a program that uses OS.catchInterrupt, as if it had caught
// none. Here it would leave the build's files, and a terminal that closes sends two at once: so for RUN_PATIENCE
// after the first, one more is the same one. After that it ends this program, which may be stuck.
#define RUN_PATIENCE 5
static volatile sig_atomic_t run_waits;
static volatile time_t run_since;
static void (*volatile run_caught)(int);
static inline time_t run_now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec;
}
static inline void run_signal(int sig) {
    const time_t now = run_now();
    if (run_waits != 0 && now - run_since < RUN_PATIENCE) return;
    run_waits = 1;
    run_since = now;
    run_caught(sig);
}
static inline int64_t run_be_patient(void) {
    const int all[3] = { SIGINT, SIGTERM, SIGHUP };
    for (int k = 0; k < 3; k++) {
        struct sigaction a;
        if (sigaction(all[k], NULL, &a) != 0) return -1;
        // What the caller ignores stays ignored.
        if (a.sa_handler == SIG_IGN || a.sa_handler == SIG_DFL) continue;
        run_caught = a.sa_handler;
        a.sa_handler = run_signal;
        for (int n = 0; n < 3; n++) sigaddset(&a.sa_mask, all[n]);
        if (sigaction(all[k], &a, NULL) != 0) return -1;
    }
    return 0;
}
static inline void run_answered(void) { run_waits = 0; }
#endif
