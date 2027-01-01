#!/usr/bin/env python3
"""The runtime's header, precompiled, gives the object its text gives — asked of every unit the check compiles that way.

WHY. Five gates of `blz check` read the runtime's header precompiled (tools/pch.sh, tools/pch.py) where they could read its
text, and three of them take a truth from the program it is compiled into. Nothing in C promises that a compiler writes the
same code either way, and one does not: gcc under -fsanitize=address writes other instructions for one runtime function.
So the claim is measured, for the compilers it is made of, and one it was not measured with is not taken on another's word.

THE RULE. A gate may read the header precompiled under a compiler only when every unit of that gate, compiled by it with
the header precompiled and as text, ended with the same status, said the same and left the same object, byte for byte.
tools/pch_same.tsv holds what was measured: a row per gate, compiler and version.

WHO USES WHICH COMPILER IS READ, NEVER TOLD. A gate's compiler is the environment's (blitz.sh gives the pointer-tag grid
clang where there is one; run by hand that tool takes gcc), so no list here names it.
  - The units: each gate is started by `blitz.sh check --only=...` or `blitz.sh test`, in the environment the check gives
    it, with BLZ_PCH_UNITS naming a directory: what it asks tools/pch.sh or tools/pch.py about, unit, compiler and flags,
    is kept there, and compared under the compiler it was asked for.
  - The check: tools/pch.sh notes the gate and the compiler of everything asked during `blz check`, and `--used`, at its
    end, fails on a pair with no row for the version here, a gate that has no row at all among them.
  - Sooner: `--check`, in `blz lint-stdlib --text`, compiles nothing and fails, before anything is built, where a compiler
    some row names is here in a version its gates have no row for.

WHAT IT DOES NOT SAY. A row is of the runtime, the flags and the programs of its day: a change of any of them is not asked
again. gcc is told apart by its release (16.2), clang by its major version (23), so an update within one is not seen. The
32-bit target reads the header precompiled and is not asked (DEBT(pch-same-i32) in tools/lint_i32_target.sh).

A MACHINE THAT IS NOT THIS ONE. The merge train's image has other compilers. Keep the units here and compare them there,
the checkout and the units mounted at the paths they have here:

    tools/pch_same.py --keep DIR                       # run the gates, keep their units (needs build/blitzc)
    tools/pch_same.py --units DIR --record FILE        # compare kept units with the compilers of this machine
    tools/pch_same.py --record                         # both, and write the rows into tools/pch_same.tsv
    tools/pch_same.py --only shadow,ptr-grid ...       # some gates alone
    tools/pch_same.py --check | --used FILE | --self-test
"""
# own tree: every gate is started by blitz.sh, which names it.
import argparse
import datetime
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOLS = os.path.join(REPO, "tools")
sys.path.insert(0, TOOLS)
import pch  # noqa: E402

RECORD = os.path.join(TOOLS, "pch_same.tsv")
BLITZC = os.path.join(REPO, "build", "blitzc")
# What a worker holds, for the width: it runs one C compiler at a time, on a program's C or on the compiler's own.
WORKER_MB = 600
TAKES = "about 35 minutes with six at once"
# How blitz.sh starts each gate: a phase of the check, or a test of the suite.
GATES = {"ptr-grid": "ptr-grid", "shadow": "shadow", "shipped": "shipped", "contain": "contain", "lc-model": "l015-grid", "release-once": "api_test_release_once.sh"}


def version_of(cc):
    """(family, version) of the compiler @cc runs, or None where there is none: a gcc by its release, a clang, whatever
    name it goes by, by its major version."""
    if not shutil.which(cc):
        return None
    said = subprocess.run([cc, "--version"], capture_output=True, text=True, errors="replace").stdout
    if "clang" in said:
        m = re.search(r"version (\d+)", said)
        return ("clang", m.group(1)) if m else ("clang", "?")
    full = subprocess.run([cc, "-dumpfullversion"], capture_output=True, text=True, errors="replace").stdout.strip()
    return "gcc", ".".join(full.split(".")[:2]) or "?"


def rows_of(path):
    """{(gate, family, version): the row}, of a record."""
    rows = {}
    if os.path.exists(path):
        with open(path) as fh:
            for i, line in enumerate(fh, 1):
                if line.startswith("#") or not line.strip():
                    continue
                f = line.rstrip("\n").split("\t")
                if len(f) != 5 or f[0] not in GATES or not f[3].isdigit() or int(f[3]) == 0:
                    sys.exit(f"✗ {path}:{i}: not a row (gate, compiler, version, units, date): {line.rstrip()}")
                rows[tuple(f[:3])] = f
    return rows


def told(gone):
    """1, saying of each (gate, family, version) of @gone that nothing measured it; 0 where there is none."""
    by = {}
    for gate, family, version in gone:
        by.setdefault(f"{family} {version}", set()).add(gate)
    for cc, gates in sorted(by.items()):
        print(f"✗ {cc}: the runtime's header, precompiled, was never compared with its text under it, for {', '.join(sorted(gates))}")
    if gone:
        print(f"  tools/pch_same.py --record compares every unit of those gates and writes the rows ({TAKES}; it needs\n"
              f"  build/blitzc). Where a unit differs there is no row: that gate reads the text under that compiler.")
    return 1 if gone else 0


def sooner(rows, versions):
    """[(gate, family, version)] a check here would end by failing on: a compiler some row of the gate names, here in a
    version no row of that gate has. @versions: {name: version_of(name)}."""
    here = {v[0]: v for v in versions.values() if v}
    return sorted({(g, *here[f]) for g, f, _ in rows if f in here and (g, *here[f]) not in rows})


def check():
    rows = rows_of(RECORD)
    versions = {cc: version_of(cc) for cc in ("gcc", "clang")}
    if not rows:
        sys.exit("✗ tools/pch_same.tsv holds no row: nothing was measured")
    rc = told(sooner(rows, versions))
    if rc == 0:
        print("✓ precompiled header: measured to give the text's objects under " + ", ".join(f"{f} {v}" for f, v in sorted(set(v for v in versions.values() if v))) + " (tools/pch_same.tsv)")
    return rc


def used(path):
    """The pairs the check noted in @path, each a row of the record."""
    with open(path) as fh:
        asked = sorted({tuple(l.rstrip("\n").split("\t")) for l in fh if l.strip()})
    return told(unmeasured(asked, rows_of(RECORD), {cc: version_of(cc) for _, cc in asked})) or \
        print(f"✓ precompiled header: {len(asked)} gate(s) read it, each under a compiler it was measured with: " + ", ".join(f"{g} ({cc})" for g, cc in asked)) or 0


def unmeasured(asked, rows, versions):
    return [(g, *(versions[cc] or (cc, "?"))) for g, cc in asked if (g, *(versions[cc] or (cc, "?"))) not in rows]


# ── The units ───────────────────────────────────────────────────────────────
def keep(only, into):
    """Start each gate of @only as the check does, its units kept in @into."""
    os.makedirs(into, exist_ok=True)
    if os.listdir(into):
        sys.exit(f"✗ {into} is not empty: a unit another run kept would be compared as this one's")
    phases, tests = [GATES[g] for g in only if not GATES[g].endswith(".sh")], [GATES[g] for g in only if GATES[g].endswith(".sh")]
    with tempfile.TemporaryDirectory(prefix="blitz_pch_gates.") as d:
        env, runs = dict(os.environ, BLZ_PCH_UNITS=into), []
        for v in ("BLZ_EDIT_CC", "BLZ_PCH_USED"):       # blitz.sh's to give
            env.pop(v, None)
        if phases:
            runs.append((["./blitz.sh", "check", "--only=" + ",".join(phases)], env))
        if tests:
            with open(os.path.join(d, "only"), "w") as fh:
                fh.write("\n".join(tests) + "\n")
            runs.append((["./blitz.sh", "test"], dict(env, BLITZ_TEST_ONLY=os.path.join(d, "only"), BLITZ_VERIFY_STRICT="1")))
        for argv, e in runs:
            t0 = time.time()
            r = subprocess.run(argv, cwd=REPO, env=e, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
            # A gate that read the header under a compiler with no row yet ends that way, and it is why this runs.
            red = [l for l in r.stdout.splitlines() if "✗" in l or "FAIL" in l]
            if r.returncode != 0 and not (red and all("precompiled" in l for l in red)):
                sys.exit(f"✗ {' '.join(argv)}: exit {r.returncode}: its units are not a passing check's\n" + "\n".join(r.stdout.splitlines()[-12:]))
            print(f"{' '.join(argv)}: done in {time.time() - t0:.0f} s", flush=True)
    n = Counter(u.gate for u in units_of(into))
    if set(only) - set(n) or set(n) - set(GATES):
        sys.exit(f"✗ units were kept for {dict(n)}, and {', '.join(only)} were started")
    print("kept: " + ", ".join(f"{g} {k}" for g, k in sorted(n.items())), flush=True)


class Unit:
    """One unit a gate asked about: <name>.c, and <name>.args — the gate, the compiler, the runtime's directory, the other include
    directories and the flags, a line each."""

    def __init__(self, path):
        self.c = path[:-5] + ".c"
        with open(path) as fh:
            self.gate, self.cc, self.lib, others, *self.flags = fh.read().split("\n")[:-1]
        self.includes = [i for i in others.split(":") if i]


def compiled(cc, unit, extra, d):
    """(status, what it said, the object) of @unit under @cc, @extra before its include directories."""
    out = os.path.join(d, "u.o")
    if os.path.exists(out):
        os.remove(out)
    syntax = "-fsyntax-only" in unit.flags
    p = subprocess.run([cc, "-fwrapv", "-ffp-contract=off", *unit.flags, *extra, "-I", unit.lib, *(f"-I{i}" for i in unit.includes),
                        *([] if syntax else ["-c", "-o", out]), unit.c], cwd=REPO, capture_output=True, text=True, errors="replace")
    # Under a warning the unit does not turn into an error the text is read aloud: what the header alone says is said there.
    said = [l for l in p.stderr.splitlines() if "-w" in unit.flags or "error" in l]
    if p.returncode != 0 or syntax:
        return p.returncode, said, b""
    with open(out, "rb") as fh:
        return p.returncode, said, fh.read()


def read_at_all(cc, unit, extra):
    """Whether @cc reads the precompiled header of @extra: gcc drops one it refuses in silence, and clang stops on it."""
    if version_of(cc)[0] != "gcc":
        return True
    p = subprocess.run([cc, "-fwrapv", "-ffp-contract=off", *[f for f in unit.flags if f != "-fsyntax-only"], *extra, "-I", unit.lib, "-H", "-fsyntax-only", unit.c],
                       cwd=REPO, capture_output=True, text=True, errors="replace")
    return any(l.startswith("! ") for l in p.stderr.splitlines())


def compare(cc, units, jobs):
    """({same, differ, unread, failed: count}, [what differs]) of @units under @cc."""
    count, bad, seen, lock = Counter(), [], {}, threading.Lock()
    with tempfile.TemporaryDirectory(prefix="blitz_pch_same.") as made, ThreadPoolExecutor(jobs) as ex:
        def one(unit):
            extra = pch.args(unit.gate, cc, unit.lib, made, unit.c, unit.flags)
            with lock:
                first = tuple(extra) not in seen
                seen.setdefault(tuple(extra), None)
            if not extra or first and not read_at_all(cc, unit, extra):
                with lock:
                    count["unread"] += 1
                    bad.append(f"{unit.c}: {'no precompiled header is made' if not extra else 'its precompiled header is refused'}")
                return
            with tempfile.TemporaryDirectory(dir=made) as d:
                text, precompiled = compiled(cc, unit, [], d), compiled(cc, unit, extra, d)
            with lock:
                count["same" if text == precompiled else "differ"] += 1
                count["failed"] += text[0] != 0
                if text != precompiled:
                    bad.append(f"{unit.c}: status {text[0]} and {precompiled[0]}, {'the messages' if text[1] != precompiled[1] else 'the objects'} differ")
        list(ex.map(one, units))
    return count, sorted(bad)


def units_of(d):
    return [Unit(os.path.join(d, f)) for f in sorted(os.listdir(d)) if f.endswith(".args")]


def compare_all(only, kept, record):
    """Compare every unit kept in @kept, gate by gate, under the compiler it was asked for; the exit status. Rows go into
    @record."""
    from l015_grid import fanout_jobs
    jobs, rows, wrong, by = fanout_jobs(mb=WORKER_MB), [], 0, {}
    for u in units_of(kept):
        by.setdefault((u.gate, u.cc), []).append(u)
    if set(only) - {g for g, _ in by}:
        sys.exit(f"✗ {kept} holds no unit of {', '.join(sorted(set(only) - {g for g, _ in by}))}")
    for (gate, cc), units in sorted(by.items()):
        if gate not in only:
            continue
        v = version_of(cc)
        if v is None:
            sys.exit(f"✗ {gate}: its units ask for {cc}, and there is none here")
        t0 = time.time()
        count, bad = compare(cc, units, jobs)
        print(f"{'✗' if bad else '✓'} {gate}, {v[0]} {v[1]}: {len(units)} units, {count['same']} the same ({count['failed']} fail both ways),"
              f" {count['differ']} differ, {count['unread']} not read precompiled, in {time.time() - t0:.0f} s", flush=True)
        for b in bad[:10]:
            print("    " + b)
        wrong += bool(bad)
        if not bad:
            rows.append((gate, *v, str(len(units)), datetime.date.today().isoformat()))
    if record:
        with open(RECORD) as fh:
            head = [l for l in fh.read().split("\n") if l.startswith("#")]
        old = rows_of(record)
        old.update({r[:3]: r for r in rows})
        with open(record, "w") as fh:
            fh.write("\n".join(head + ["\t".join(old[k]) for k in sorted(old)]) + "\n")
        print(f"{len(rows)} rows written into {record}")
    return 1 if wrong else 0


# ── Self-test ───────────────────────────────────────────────────────────────
PROGRAM = "#include <preamble.h>\nint main(void) { Arena a = Arena_new(64); return arena_alloc(&a, 8) == 0; }\n"


def self_test():
    bad = []
    rows = {("grid", "clang", "21"): 0, ("grid", "gcc", "15.2"): 0, ("probe", "gcc", "15.2"): 0}
    for here, want in (({"gcc": ("gcc", "15.2"), "clang": ("clang", "21")}, []), ({"gcc": ("gcc", "15.2"), "clang": None}, []),
                       ({"gcc": ("gcc", "16.1"), "clang": ("clang", "21")}, [("grid", "gcc", "16.1"), ("probe", "gcc", "16.1")]),
                       ({"gcc": ("gcc", "15.2"), "clang": ("clang", "22")}, [("grid", "clang", "22")])):
        if sooner(rows, here) != want:
            bad.append(f"with {here} here the check would say {sooner(rows, here)}, not {want}")
    v = {"gcc": ("gcc", "15.2"), "clang": ("clang", "21"), "cc9": None}
    for asked, want in (([("grid", "clang"), ("probe", "gcc")], []), ([("probe", "clang")], [("probe", "clang", "21")]), ([("?", "gcc")], [("?", "gcc", "15.2")]),
                        ([("probe", "cc9")], [("probe", "cc9", "?")])):
        if unmeasured(asked, rows, v) != want:
            bad.append(f"a check that asked {asked} is told {unmeasured(asked, rows, v)}, not {want}")
    with tempfile.TemporaryDirectory() as d:
        c = os.path.join(d, "u.c")
        with open(c, "w") as fh:
            fh.write(PROGRAM)
        # The hook: what a phase asks pch.sh or pch.py about is kept, once, as it was asked.
        env = dict(os.environ, BLZ_PCH_UNITS=os.path.join(d, "kept"), BLZ_PCH_USED=os.path.join(d, "used"), BLZ_PCH_ROAD="sh")
        os.makedirs(env["BLZ_PCH_UNITS"])
        ask = 'import sys; sys.path.insert(0, sys.argv[1]); import pch; pch.args("py", "gcc", sys.argv[2], sys.argv[3], sys.argv[4], ["-w", "-O0"], ["/x"])'
        subprocess.run([sys.executable, "-c", ask, TOOLS, os.path.join(REPO, "lib"), os.path.join(d, "made"), c], env=env, check=True)
        subprocess.run(["bash", "-c", '. "$0/cflags.sh"; . "$0/pch.sh"; blz_pch_args gcc "$1" "$2" "$3" -w -fsyntax-only > /dev/null', TOOLS, os.path.join(REPO, "lib"),
                        os.path.join(d, "made"), c], env=env, check=True)
        units = units_of(env["BLZ_PCH_UNITS"])
        got = sorted((u.gate, u.cc, u.includes, u.flags) for u in units)
        if got != [("py", "gcc", ["/x"], ["-w", "-O0"]), ("sh", "gcc", [], ["-w", "-fsyntax-only"])]:
            bad.append(f"the units kept are {got}")
        with open(env["BLZ_PCH_USED"]) as fh:
            noted = sorted(fh.read().split("\n")[:-1])
        if noted != ["py\tgcc", "sh\tgcc"]:
            bad.append(f"what was asked is noted as {noted}")
        for u in units:
            u.includes = []
        count, why = compare("gcc", units, 1)
        if count["same"] != 2 or why:
            bad.append(f"a program is not the same with the header precompiled: {dict(count)} {why}")
        # A header precompiled with a flag the unit is not compiled with gives other code; the comparison must say so.
        real, pch.args = pch.args, lambda road, cc, lib, made, unit, flags, includes=(): real(road, cc, lib, made, unit, ["-O0", "-w"])
        try:
            count, why = compare("gcc", [u for u in units if "-O0" in u.flags and (u.flags.append("-fno-wrapv") or True)], 1)
        finally:
            pch.args = real
        if count["differ"] != 1:
            bad.append(f"a header precompiled under -fwrapv and a unit compiled without it are not told apart: {dict(count)}")
    if bad:
        print("\n".join("✗ pch_same self-test: " + b for b in bad))
        return 1
    print("✓ pch_same self-test: a version with no row, a gate with none and a nameless one fail; what is asked is noted and kept as it was asked, by shell and by Python; two objects that differ are told apart")
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--only", default=",".join(GATES), help="these gates: " + ", ".join(GATES))
    ap.add_argument("--keep", metavar="DIR", help="run the gates and keep their units here; compare nothing")
    ap.add_argument("--units", metavar="DIR", help="compare the units kept here; run no gate")
    ap.add_argument("--record", nargs="?", const=RECORD, metavar="FILE", help="write the rows (default: tools/pch_same.tsv)")
    ap.add_argument("--check", action="store_true", help="no compiler here is one its gates have no row for")
    ap.add_argument("--used", metavar="FILE", help="what a check noted: every gate and compiler has its row")
    ap.add_argument("--self-test", action="store_true")
    o = ap.parse_args()
    # What this process asks tools/pch.py is no gate's.
    for v in ("BLZ_PCH_USED", "BLZ_PCH_UNITS"):
        os.environ.pop(v, None)
    if o.check or o.self_test or o.used:
        return check() if o.check else used(o.used) if o.used else self_test()
    only = o.only.split(",")
    if set(only) - set(GATES):
        ap.error(f"no gate is {', '.join(sorted(set(only) - set(GATES)))}")
    if o.units:
        return compare_all(only, os.path.abspath(o.units), o.record)
    if not os.access(BLITZC, os.X_OK):
        sys.exit("✗ pch_same: no build/blitzc to run the gates with: ./blitz.sh rebuild first")
    if o.keep:
        keep(only, os.path.abspath(o.keep))
        return 0
    with tempfile.TemporaryDirectory(prefix="blitz_pch_units.") as d:
        keep(only, os.path.join(d, "units"))
        return compare_all(only, os.path.join(d, "units"), o.record)


if __name__ == "__main__":
    sys.exit(main())
