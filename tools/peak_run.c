// peak_run <kb-file> <cmd...>: run cmd; the peak RSS in KB of the largest of it
// and every descendant it waited for (getrusage RUSAGE_CHILDREN) goes into
// <kb-file>, and its status is this program's (128 + the signal that ended it).
// What blz_peak_run (tools/fanout.sh) does through python3, without starting an
// interpreter for each of the thousands of commands a fan-out measures: a
// fan-out builds this once, in its own scratch (blz_peak_tool).
#include <errno.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
extern char** environ;
int main(int argc, char** argv) {
    if (argc < 3) { fputs("usage: peak_run <kb-file> <cmd...>\n", stderr); return 2; }
    int rc = 127, st = 0;
    pid_t pid;
    const int e = posix_spawnp(&pid, argv[2], NULL, NULL, argv + 2, environ);
    if (e != 0) {
        fprintf(stderr, "%s: %s\n", argv[2], strerror(e));
    } else {
        while (waitpid(pid, &st, 0) < 0) if (errno != EINTR) { perror("peak_run: waitpid"); return 126; }
        rc = WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
    }
    struct rusage r;
    getrusage(RUSAGE_CHILDREN, &r);
    FILE* f = fopen(argv[1], "w");
    if (f == NULL) { perror(argv[1]); return 126; }
#ifdef __APPLE__
    r.ru_maxrss /= 1024;   // bytes there, KB on Linux
#endif
    fprintf(f, "%ld\n", (long)r.ru_maxrss);
    if (fclose(f) != 0) { perror(argv[1]); return 126; }
    return rc;
}
