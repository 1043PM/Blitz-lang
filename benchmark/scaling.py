#!/usr/bin/env python3
"""Worker-count scaling of the spawn + Channel benchmarks.

For each serial/parallel pair: build both the way `blz run --release` does (-O3
plus the semantic and size flags), check the parallel output is byte-identical to
the serial one at every worker count, then time each configuration RUNS times.
Reports median and min..max wall, speedup against the serial program and against
one worker, and peak RSS (wait4's ru_maxrss — the program and its threads).

    python3 benchmark/scaling.py [runs [matmul_n]]    # flags come from tools/cflags.sh

matmul_n rebuilds both matmul programs with that matrix size instead of 700 (the
default is a 60 ms program, whose serial setup and checksum loops are a visible
share of its wall time).

Memory is bounded: every child runs under RLIMIT_AS (VM_LIMIT_GB).
"""
import os, resource, statistics, subprocess, sys, tempfile, time
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
os.environ["BLITZ_HOME"] = str(REPO)
BLITZC = REPO / "build" / "blitzc"
# EVIDENCE(perf-scaling): the worker counts are 1, 2, 4 and 8
WORKERS = [1, 2, 4, 8]
RUNS = int(sys.argv[1]) if len(sys.argv) > 1 else 7
MATMUL_N = int(sys.argv[2]) if len(sys.argv) > 2 else 700
VM_LIMIT_GB = 6
# (name, serial source, parallel sources, directory the programs run in)
# EVIDENCE(perf-scaling): the pairs that are timed are matmul and k_nucleotide
PAIRS = [
    ("matmul", "benchmark/matmul/matmul.blz",
     ["benchmark/matmul_par/matmul_par.blz", "benchmark/matmul_par/matmul_par_shared.blz"], "benchmark/matmul"),
    ("k_nucleotide", "benchmark/k_nucleotide/k_nucleotide.blz", ["benchmark/k_nucleotide_par/k_nucleotide_par.blz"], "benchmark/k_nucleotide"),
]


def load_cflags():
    """BLZ_CSEM / BLZ_CSIZE from tools/cflags.sh when the caller did not source it."""
    if "BLZ_CSEM" in os.environ and "BLZ_CSIZE" in os.environ:
        return
    out = subprocess.run(["bash", "-c", '. "$1" && printf "%s\\n%s" "$BLZ_CSEM" "$BLZ_CSIZE"', "_", str(REPO / "tools/cflags.sh")],
                         capture_output=True, text=True, check=True).stdout.split("\n")
    os.environ["BLZ_CSEM"], os.environ["BLZ_CSIZE"] = out[0], out[1]


def build(src, work):
    name = Path(src).stem
    c_file, exe = work / f"{name}.c", work / name
    path = REPO / src
    text = path.read_text()
    if name.startswith("matmul") and MATMUL_N != 700:
        path = work / f"{name}.blz"
        path.write_text(text.replace("const n: i64 = 700", f"const n: i64 = {MATMUL_N}"))
    emit = subprocess.run([str(BLITZC), "run", str(path), str(c_file)], cwd=REPO, capture_output=True, text=True)
    if emit.returncode != 0:
        sys.exit(f"blitzc failed on {src}:\n{emit.stderr or emit.stdout}")
    cc = subprocess.run(["gcc", *os.environ["BLZ_CSEM"].split(), *os.environ["BLZ_CSIZE"].split(), "-I", str(REPO / "lib"),
                         str(c_file), "-o", str(exe), "-O3", "-lm", "-w"], capture_output=True, text=True)
    if cc.returncode != 0:
        sys.exit(f"gcc failed on {src}:\n{cc.stderr}")
    return exe


def limit():
    cap = VM_LIMIT_GB * 1024 ** 3
    resource.setrlimit(resource.RLIMIT_AS, (cap, cap))


def run_once(exe, args, cwd):
    """(stdout, wall_s, rss_kb, exit_code)"""
    r, w = os.pipe()
    t0 = time.monotonic()
    pid = os.fork()
    if pid == 0:
        os.close(r)
        os.dup2(w, 1)
        os.chdir(cwd)
        limit()
        os.execv(str(exe), [str(exe), *args])
    os.close(w)
    chunks = []
    with os.fdopen(r, "rb") as f:
        chunks.append(f.read())
    _, status, ru = os.wait4(pid, 0)
    wall = time.monotonic() - t0
    code = os.waitstatus_to_exitcode(status)
    return b"".join(chunks), wall, ru.ru_maxrss, code


def sample(exe, args, cwd, want):
    walls, rss = [], 0
    for _ in range(RUNS):
        out, wall, kb, code = run_once(exe, args, cwd)
        if code != 0 or (want is not None and out != want):
            sys.exit(f"{exe.name} {args}: exit {code}, output {'differs' if want is not None and out != want else 'ok'}")
        walls.append(wall)
        rss = max(rss, kb)
    return walls, rss, out


def main():
    load_cflags()
    # Held for the whole run: its finalizer removes the directory when main ends.
    scratch = tempfile.TemporaryDirectory(prefix="blz-scaling-")
    work = Path(scratch.name)
    print(f"nproc={os.cpu_count()}  runs={RUNS}  vm_limit={VM_LIMIT_GB}GB\n")
    for name, serial_src, par_srcs, cwd in PAIRS:
        serial = build(serial_src, work)
        cwd = REPO / cwd
        s_walls, s_rss, want = sample(serial, [], cwd, None)
        s_med = statistics.median(s_walls)
        print(f"### {name}\n")
        print("| program | workers | median s | min..max s | vs serial | vs 1 worker | peak RSS MB |")
        print("|---|---:|---:|---|---:|---:|---:|")
        print(f"| serial | - | {s_med:.3f} | {min(s_walls):.3f}..{max(s_walls):.3f} | 1.00x | - | {s_rss/1024:.0f} |")
        for par_src in par_srcs:
            par, one = build(par_src, work), None
            for k in WORKERS:
                walls, rss, _ = sample(par, [str(k)], cwd, want)
                med = statistics.median(walls)
                one = med if one is None else one
                print(f"| {Path(par_src).stem} | {k} | {med:.3f} | {min(walls):.3f}..{max(walls):.3f} | {s_med/med:.2f}x | {one/med:.2f}x | {rss/1024:.0f} |")
        print()


if __name__ == "__main__":
    main()
