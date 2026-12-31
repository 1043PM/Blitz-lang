#!/usr/bin/env python3
"""
THE STRING-GENERATION GRID — which use-after-frees does the runtime stop when
the lifetime checker is out of the way, and does eliding checks lose any?

WHY. A string read after its arena was reset or destroyed stops at the read
(lib/preamble.h, __blitz_live). Codegen leaves out the checks an earlier
check of the same binding covers (src/live_elide.blz). That elision is only
sound if it never lets a read through that the full set of checks would have
stopped — and only a run of the same programs both ways can show that.

WHAT. Every cell of the L015 grid (tools/l015_grid.py) is compiled with the
lifetime family ablated, so that the runtime check is the only net, linked
-O0, and run:
  - precise: the compiler as it ships;
  - every-read: the reference, with no check left out. BLITZ_LIVE_EVERY_READ=1
    checks every read of a string's bytes and, in a checked compile, every
    dereference of a pointer (its one reader is LiveElide_every_read);
    BLITZ_LV_EVERY_CHECK=1 gives no loop a check-free copy (its one reader is
    LoopVer_every_check).
With --checked the cells are compiled `--checked` and linked with the pointer
tags on, the build `blz run` makes: the same comparison, of the pointer checks
the elision leaves out as well.
A cell's verdict is `stale` (it stopped with the stale-read report),
`clean`, `exit:<n>`, `compile-fail` or `gcc-fail`.

THE GATE (--mode both). Every cell must give the same verdict and the same
stop text under both: a cell every-read stops and precise does not is a read
the elision lost. SAFE cells must never stop.

Usage: tools/g_grid.py [--mode precise|every-read|both] [--checked] [--cell <text>]
                       [--out <tsv>] [--jobs N]
"""
import argparse, collections, concurrent.futures, os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import l015_grid as g  # noqa: E402

REPO = os.path.dirname(HERE)


# What a checked build's C is compiled with (tools/ptr_tags_grid.py's TAGS).
TAGS = ["-DBLITZ_UNKEPT_RETIRE=1", "-DBLITZ_PTR_TAGS=1"]


def run_cell(cell, work, checked=False):
    cid = g.cell_id(cell)
    expected, _ = g.derive(cell)
    d = os.path.join(work, cid)
    try:
        rc, text, codes, c_file = g.compile_cell(cell, work, ablate=g.FAMILY, flags=["--checked"] if checked else [])
        if rc != 0:
            return cid, expected, "compile-fail", text.strip()[:200].replace("\t", " ").replace("\n", " ")
        exe = os.path.join(d, "cell_o0")
        p = subprocess.run(["gcc", "-fwrapv", "-ffp-contract=off", "-w", "-O0", *(TAGS if checked else []), "-I", os.path.join(REPO, "lib"), c_file, "-o", exe, "-lm", "-lpthread"],
                           capture_output=True, text=True, timeout=300)
        if p.returncode != 0:
            return cid, expected, "gcc-fail", p.stderr[-200:].replace("\t", " ").replace("\n", " ")
        try:
            r = subprocess.run([exe], cwd=d, capture_output=True, text=True, errors="replace", timeout=60)
        except subprocess.TimeoutExpired:
            return cid, expected, "timeout", ""
        if "stale:" in r.stderr:
            line = [ln for ln in r.stderr.splitlines() if "stale:" in ln][0]
            return cid, expected, "stale", line[:240].replace("\t", " ")
        if r.returncode == 0:
            return cid, expected, "clean", ""
        return cid, expected, f"exit:{r.returncode}", r.stderr[-200:].replace("\t", " ").replace("\n", " ")
    finally:
        shutil.rmtree(d, ignore_errors=True)


# The switches of the reference: each makes one pass leave no check out.
REFERENCE = ("BLITZ_LIVE_EVERY_READ", "BLITZ_LV_EVERY_CHECK")


def run_grid(mode, jobs, checked=False, only=""):
    # the switches are read by the compiler from its environment, which every
    # cell's compile inherits (l015_grid.compile_cell copies os.environ)
    for name in REFERENCE:
        if mode == "every-read":
            os.environ[name] = "1"
        else:
            os.environ.pop(name, None)
    grid, _ok, _bad, _universe = g.cells(g.FUZZ_SEED, g.FUZZ_COUNT)
    grid = [c for c in grid if only in g.cell_id(c)]
    if not grid:
        raise SystemExit(f"g_grid: no cell's id holds {only!r}")
    work = tempfile.mkdtemp(prefix="g_grid.")
    try:
        with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as ex:
            return list(ex.map(lambda c: run_cell(c, work, checked), grid))
    finally:
        shutil.rmtree(work, ignore_errors=True)
        for name in REFERENCE:
            os.environ.pop(name, None)


def summary(rows):
    return collections.Counter((r[1], "exit" if r[2].startswith("exit:") else r[2]) for r in rows)


def fanout_jobs(cap=None):
    """The width of a fan-out: the jobs setting (`cap`, else BLITZ_TEST_JOBS,
    else the cores) lowered to what the memory this process may take holds at
    one worker's measured peak — tools/fanout.sh, the bound every fan-out of
    this tree shares (#708). The jobs setting alone where that cannot run."""
    env = dict(os.environ)
    if cap is not None:
        env["BLITZ_TEST_JOBS"] = str(cap)
    setting = int(env.get("BLITZ_TEST_JOBS") or os.cpu_count() or 4)  # fanout: the fallback where fanout.sh cannot run
    try:
        out = subprocess.run([os.path.join(os.path.dirname(os.path.abspath(__file__)), "fanout.sh"), "jobs"],
                             env=env, capture_output=True, text=True, errors="replace", timeout=300).stdout.strip()
        return max(1, int(out))
    except (OSError, ValueError, subprocess.SubprocessError):
        return setting


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mode", choices=["precise", "every-read", "both"], default="both")
    ap.add_argument("--out", default="")
    ap.add_argument("--jobs", type=int, default=None,
                    help="parallel workers; lowered to what memory holds (tools/fanout.sh)")
    ap.add_argument("--checked", action="store_true",
                    help="the checked build: `--checked`, linked with the pointer tags on")
    ap.add_argument("--cell", default="", help="only the cells whose id holds this text")
    a = ap.parse_args()
    a.jobs = fanout_jobs(a.jobs)
    modes = ["precise", "every-read"] if a.mode == "both" else [a.mode]
    res = {m: run_grid(m, a.jobs, a.checked, a.cell) for m in modes}
    for m in modes:
        print(f"{m}:", ", ".join(f"{k[0]} {k[1]} {v}" for k, v in sorted(summary(res[m]).items())))
        if a.out:
            path = a.out if len(modes) == 1 else a.out.replace(".tsv", f".{m}.tsv")
            with open(path, "w") as fh:
                fh.write("cell\texpected\tgot\tdetail\n")
                for r in res[m]:
                    fh.write("\t".join(r) + "\n")
    bad = [r for m in modes for r in res[m] if r[1] == "SAFE" and r[2] == "stale"]
    for r in bad:
        print(f"✗ SAFE cell stopped: {r[0]} — {r[3]}")
    lost = []
    if len(modes) == 2:
        ref = {r[0]: r for r in res["every-read"]}
        for r in res["precise"]:
            e = ref[r[0]]
            if (r[2], r[3]) != (e[2], e[3]):
                lost.append((r, e))
        for r, e in lost:
            print(f"✗ {r[0]}: every-read {e[2]} [{e[3][:80]}], precise {r[2]} [{r[3][:80]}]")
        if not lost:
            print(f"✓ precise and every-read agree on all {len(ref)} cells, stop text included")
    return 1 if bad or lost else 0


if __name__ == "__main__":
    sys.exit(main())
