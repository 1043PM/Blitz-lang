#!/usr/bin/env python3
"""
THE POINTER-TAG GRID — does the build `blz run` makes stop every use-after-free
the lifetime checker's grid knows, and leave every safe program alone?

WHY. L015 rejects a use-after-free at compile time on the fragment it can
follow; the build `blz run` and `blz test` make is the net under it: a pointer
into an arena carries the generation of its page and every dereference checks
it (lib/preamble.h, "Pointer tags"). A suite test shows one such stop. This
runs the checked build over every program of tools/l015_grid.py — free x use x
value x path x control, whose verdicts are derived by executing each program's
tree — with the lifetime family switched OFF, so that every cell reaches the C
compiler and the run is the only thing between it and the freed memory.

WHAT IT HOLDS. For each cell, built twice (`blitzc --checked` linked with the
tag runtime, and the same program as a build without tags):
  UNSAFE    the checked build stops with the runtime's stale stop (a line of
            stderr starting `stale:`). Running to the end, or ending any other
            way, is a failure;
  SAFE and  both builds exit 0 with the same output: a correct program does
  BOUNDARY  not differ between builds, and nothing stops it.
A cell that does not hold is listed, with what it is, in
tools/ptr_tags_grid.known. A disagreement not listed fails, and so does a
listed cell that now holds — except one listed `varies`, whose outcome no rule
decides, with the DEBT that records why.

    tools/ptr_tags_grid.py [--jobs N] [--keep DIR] [--tsv FILE]

The C compiler is the edit loop's: BLZ_EDIT_CC, which blitz.sh sets to clang
where there is one, so `blz check` builds the grid with clang and this tool run
by hand with gcc. The runtime's header is precompiled once per run for each of
the two builds, in the run's own scratch (tools/pch.py): the object of every one
of the grid's 3,475 builds was the same, byte for byte, with it and without,
under clang 21 and 23 and gcc 15.2 and 16.2 (2026-12-25). `--jobs` defaults to
BLITZ_TEST_JOBS, else the machine's processors, lowered to what memory holds
(tools/fanout.sh).
"""
import argparse
import re
import os
import shutil
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "tools"))
import l015_grid as G  # noqa: E402
import pch  # noqa: E402

LIB = os.path.join(REPO, "lib")
KNOWN = os.path.join(REPO, "tools", "ptr_tags_grid.known")
CC = os.environ.get("BLZ_EDIT_CC") or "gcc"
# What a worker holds, for the width (tools/fanout.sh): it starts one process at a time, and no process of a run of the
# whole grid held more than 101 MB (2026-12-25).
WORKER_MB = 150
RETIRE = ["-DBLITZ_UNKEPT_RETIRE=1"]
TAGS = RETIRE + ["-DBLITZ_PTR_TAGS=1"]


def emit(cell, workdir, checked):
    """The cell's C with the lifetime family off: (returncode, text, c file)."""
    d = os.path.join(workdir, G.cell_id(cell))
    os.makedirs(d, exist_ok=True)
    for name, src in G.render(cell).items():
        with open(os.path.join(d, name), "w") as fh:
            fh.write(src)
    env = dict(os.environ, BLITZ_HOME=REPO, BLITZ_VERIFY_STRICT="1", BLITZ_ABLATE=",".join(G.FAMILY))
    env.pop("BLITZ_DIAG_LOG", None)
    out_c = os.path.join(d, "checked.c" if checked else "plain.c")
    cmd = [G.compiler(), "run", "main.blz", out_c] + (["--checked"] if checked else [])
    p = subprocess.run(cmd, cwd=d, env=env, capture_output=True, text=True, errors="replace", timeout=120)
    return p.returncode, p.stdout + p.stderr, out_c


def build_run(c_file, exe, defs, d, made):
    """What a run of the C left: ("stop", line) for the stale stop, ("clean", stdout), or what else ended it. @made
    is the run's directory of precompiled headers."""
    flags = ["-w", "-O0", *defs]
    p = subprocess.run([CC, "-fwrapv", "-ffp-contract=off", *flags, *pch.args("ptr-grid", CC, LIB, made, c_file, flags), "-I", LIB, c_file, "-o", exe,
                        "-lm", "-lpthread"], capture_output=True, text=True, errors="replace")
    if p.returncode != 0:
        return "cc-fail", p.stderr[-200:].replace("\n", " ")
    try:
        r = subprocess.run([exe], cwd=d, capture_output=True, text=True, timeout=60, errors="replace")
    except subprocess.TimeoutExpired:
        return "timeout", ""
    stale = [ln for ln in r.stderr.splitlines() if ln.startswith("stale:")]
    if stale:
        return "stop", stale[0][:160]
    if r.returncode == 0:
        return "clean", r.stdout
    return "exit:%d" % r.returncode, r.stderr[-200:].replace("\n", " ")


def judge(cell, workdir, made):
    """(cell id, expected, problem or "", detail)."""
    cid = G.cell_id(cell)
    expected = G.derive(cell)[0]
    d = os.path.join(workdir, cid)
    rc, text, checked_c = emit(cell, workdir, True)
    if rc != 0:
        return cid, expected, "does not compile with the lifetime family off", text[-200:].replace("\n", " ")
    on = build_run(checked_c, os.path.join(d, "checked"), TAGS, d, made)
    if expected == "UNSAFE":
        if on[0] != "stop":
            return cid, expected, "an unsafe cell the checked build does not stop (%s)" % on[0], on[1][:160]
        return cid, expected, "", ""
    rc, text, plain_c = emit(cell, workdir, False)
    if rc != 0:
        return cid, expected, "does not compile with the lifetime family off", text[-200:].replace("\n", " ")
    off = build_run(plain_c, os.path.join(d, "plain"), RETIRE, d, made)
    if on[0] != "clean":
        return cid, expected, "a %s cell the checked build ends (%s)" % (expected.lower(), on[0]), on[1][:160]
    if off[0] != "clean":
        return cid, expected, "a %s cell the build without tags ends (%s)" % (expected.lower(), off[0]), off[1][:160]
    if on[1] != off[1]:
        return cid, expected, "a %s cell whose two builds print different output" % expected.lower(), ""
    return cid, expected, "", ""


def load_known():
    known = {}
    if not os.path.isfile(KNOWN):
        return known
    with open(KNOWN) as fh:
        for ln in fh:
            ln = ln.strip()
            if not ln or ln.startswith("#"):
                continue
            parts = ln.split(None, 1)
            if len(parts) != 2:
                raise SystemExit(f"ptr_tags_grid.known: malformed line: {ln}")
            if parts[0] in known:
                raise SystemExit(f"ptr_tags_grid.known: {parts[0]} is listed twice")
            # A cell whose outcome is not the program's to decide (what a
            # returned frame's stack still holds) is listed `varies`, and
            # says which DEBT records why: it may hold or not, never silently.
            if parts[1].startswith("varies ") and not re.search(r"\bDEBT\([a-z0-9-]+\)", parts[1]):
                raise SystemExit(f"ptr_tags_grid.known: {parts[0]} is listed `varies` without the DEBT(<slug>) that records why")
            known[parts[0]] = parts[1]
    return known


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--jobs", type=int, default=None,
                    help="parallel workers; lowered to what memory holds (tools/fanout.sh)")
    ap.add_argument("--keep", help="build in this directory and leave it")
    ap.add_argument("--tsv", help="write one row per cell here")
    a = ap.parse_args()
    a.jobs = G.fanout_jobs(a.jobs, WORKER_MB)
    grid = G.cells(G.FUZZ_SEED, G.FUZZ_COUNT)[0]
    work = a.keep or tempfile.mkdtemp(prefix="blitz_ptr_tags_grid.")
    try:
        os.makedirs(work, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="blitz_ptr_tags_pch.") as made, ThreadPoolExecutor(max(1, a.jobs)) as ex:
            rows = list(ex.map(lambda c: judge(c, work, made), grid))
    finally:
        if not a.keep:
            shutil.rmtree(work, ignore_errors=True)
    if a.tsv:
        with open(a.tsv, "w") as fh:
            fh.write("cell\texpected\tproblem\tdetail\n")
            for r in rows:
                fh.write("\t".join(x.replace("\t", " ") for x in r) + "\n")
    known = load_known()
    ids = {r[0] for r in rows}
    msgs = []
    for cid, expected, problem, detail in rows:
        if problem and cid not in known:
            msgs.append(f"✗ {cid}: {problem} — not in tools/ptr_tags_grid.known" + (f"\n    {detail}" if detail else ""))
        if not problem and cid in known and not known[cid].startswith("varies "):
            msgs.append(f"✗ {cid}: listed in tools/ptr_tags_grid.known ({known[cid]}), and it now holds — take it off the list")
    for cid in sorted(known):
        if cid not in ids:
            msgs.append(f"✗ tools/ptr_tags_grid.known lists {cid}, which is not a cell of the grid")
    by = Counter(r[1] for r in rows)
    held = Counter(r[1] for r in rows if not r[2])
    print(f"pointer-tag grid: {len(rows)} cells — "
          f"{held['UNSAFE']} of {by['UNSAFE']} unsafe stop in the checked build, "
          f"{held['SAFE'] + held['BOUNDARY']} of {by['SAFE'] + by['BOUNDARY']} safe run the same in both builds, "
          f"{len(known)} listed")
    if msgs:
        print("\n".join(msgs))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
