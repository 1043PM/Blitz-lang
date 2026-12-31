#!/usr/bin/env python3
"""std stress — every container of std/ under the load a long-lived program puts
on it: a constant live set with many items passing through (churn), growth from
the default hint, and the per-item scratch idiom against its naive spelling.

Each program prints one line of `key=value` pairs — the container's own account
of itself (slots, capacity, length) and its wall time — and this harness adds
what the process cannot see: peak RSS and minor page faults, from wait4() on
the child. The child is forked by a small C helper, not by Python, because
Linux carries peak RSS across exec: a child forked from Python starts at
Python's ~12 MB and every smaller program reads as exactly that (the reason
.github/scripts/bench.py measures the same way). The helper also pins
transparent huge pages off for the child, so a fault is one 4 KB page on every
host.

usage: python3 benchmark/std_stress/run.py [name ...]   (needs build/blitzc)
       python3 benchmark/std_stress/run.py --list
"""
import glob
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
RUNS = 3

HELPER_C = r"""
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/wait.h>
int main(int argc, char **argv) {           /* measure <result-file> cmd... */
    struct rusage ru; int st;
    pid_t p = fork();
    if (p == 0) {
        prctl(PR_SET_THP_DISABLE, 1, 0, 0, 0);
        execvp(argv[2], argv + 2); _exit(127);
    }
    wait4(p, &st, 0, &ru);
    FILE *f = fopen(argv[1], "w");
    fprintf(f, "%ld %ld %d\n", ru.ru_maxrss, ru.ru_minflt, WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st));
    fclose(f);
    return 0;
}
"""


def cflags():
    """The semantic and size flags every compile of Blitz-emitted C carries
    (tools/cflags.sh is the one definition; it exports BLZ_CSEM and BLZ_CSIZE)."""
    out = subprocess.run(["bash", "-c", f'source "{os.path.join(REPO, "tools", "cflags.sh")}" > /dev/null 2>&1; '
                          'printf "%s\n%s\n" "$BLZ_CSEM" "$BLZ_CSIZE"'], capture_output=True, text=True, check=True)
    csem, csize = (out.stdout.split("\n") + ["", ""])[:2]
    return csem.split(), csize.split()


def build(src, out_dir, BLZ_CSEM, BLZ_CSIZE):
    name = os.path.splitext(os.path.basename(src))[0]
    c = os.path.join(out_dir, name + ".c")
    exe = os.path.join(out_dir, name)
    env = dict(os.environ, BLITZ_HOME=REPO)
    r = subprocess.run([os.path.join(REPO, "build", "blitzc"), "run", src, c],
                       cwd=HERE, env=env, capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(f"{name}: blitzc failed\n{r.stdout}{r.stderr}")
    subprocess.run(["gcc", *BLZ_CSEM, *BLZ_CSIZE, "-O3", "-w", "-I", os.path.join(REPO, "lib"), c, "-o", exe, "-lm", "-lpthread"], check=True)
    return exe


def measure(helper, exe):
    best = None
    line = ""
    for _ in range(RUNS):
        with tempfile.TemporaryDirectory(prefix="std_stress.") as d:
            path = os.path.join(d, "measure")
            out = subprocess.run([helper, path, exe], capture_output=True, text=True)
            rss, flt, rc = open(path).read().split()
        if int(rc) != 0:
            raise RuntimeError(f"{exe}: exit {rc}\n{out.stdout}{out.stderr}")
        line = out.stdout.strip().splitlines()[-1] if out.stdout.strip() else ""
        row = (int(rss), int(flt))
        best = row if best is None else (min(best[0], row[0]), min(best[1], row[1]))
    return best[0], best[1], line


def main(argv):
    names = sorted(os.path.splitext(os.path.basename(p))[0] for p in glob.glob(os.path.join(HERE, "*.blz")))
    if argv == ["--list"]:
        print("\n".join(names))
        return 0
    if argv:
        names = [n for n in names if n in argv]
    csem, csize = cflags()
    with tempfile.TemporaryDirectory() as d:
        helper = os.path.join(d, "measure")
        hc = os.path.join(d, "measure.c")
        open(hc, "w").write(HELPER_C)
        subprocess.run(["gcc", "-O2", hc, "-o", helper], check=True)  # cflags: not Blitz-emitted C
        print("| program | peak RSS | minflt | the program's own account |")
        print("|---|---|---|---|")
        for n in names:
            exe = build(os.path.join(HERE, n + ".blz"), d, csem, csize)
            rss, flt, line = measure(helper, exe)
            print(f"| `{n}` | {rss / 1024:.1f} MB | {flt} | `{line}` |")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
