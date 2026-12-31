// pstat — user-space instructions and cycles of a command and its children.
//
// The counters `perf stat -e instructions:u,cycles:u` reads, taken straight
// from perf_event_open(2), for a machine where the perf tool is not installed.
// User space only (exclude_kernel, exclude_hv), inherited by children, enabled
// at exec so the fork and the exec itself are not counted.
//
//   gcc -O2 -o pstat pstat.c
//   ./pstat <command> [args...]      # stderr: "<instructions> <cycles> <wall-seconds>"
//
// The command's own stdout and stderr pass through untouched; the one result
// line goes to the file named by PSTAT_OUT when set, else to stderr.
#define _GNU_SOURCE
#include <linux/perf_event.h>
#include <sys/ioctl.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static int open_counter(pid_t pid, uint64_t config) {
    struct perf_event_attr a;
    memset(&a, 0, sizeof a);
    a.type = PERF_TYPE_HARDWARE;
    a.size = sizeof a;
    a.config = config;
    a.disabled = 1;
    a.enable_on_exec = 1;
    a.inherit = 1;
    a.exclude_kernel = 1;
    a.exclude_hv = 1;
    return (int)syscall(SYS_perf_event_open, &a, pid, -1, -1, 0);
}

int main(int argc, char** argv) {
    if (argc < 2) { fprintf(stderr, "usage: pstat <command> [args...]\n"); return 2; }
    int gate[2];
    if (pipe(gate) != 0) { perror("pipe"); return 2; }
    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return 2; }
    if (pid == 0) {
        char c;
        close(gate[1]);
        if (read(gate[0], &c, 1) != 1) _exit(127);  // wait until the counters are attached
        close(gate[0]);
        execvp(argv[1], argv + 1);
        perror("execvp");
        _exit(127);
    }
    close(gate[0]);
    int fi = open_counter(pid, PERF_COUNT_HW_INSTRUCTIONS);
    int fc = open_counter(pid, PERF_COUNT_HW_CPU_CYCLES);
    if (fi < 0 || fc < 0) { perror("perf_event_open"); kill(pid, 9); return 2; }
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    if (write(gate[1], "g", 1) != 1) { perror("write"); return 2; }
    close(gate[1]);
    int status = 0;
    waitpid(pid, &status, 0);
    clock_gettime(CLOCK_MONOTONIC, &t1);
    uint64_t ins = 0, cyc = 0;
    if (read(fi, &ins, sizeof ins) != sizeof ins || read(fc, &cyc, sizeof cyc) != sizeof cyc) { perror("read"); return 2; }
    double wall = (double)(t1.tv_sec - t0.tv_sec) + (double)(t1.tv_nsec - t0.tv_nsec) / 1e9;
    FILE* out = stderr;
    const char* path = getenv("PSTAT_OUT");
    if (path != NULL && (out = fopen(path, "a")) == NULL) { perror(path); return 2; }
    fprintf(out, "%llu %llu %.6f\n", (unsigned long long)ins, (unsigned long long)cyc, wall);
    if (out != stderr) fclose(out);
    return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}
