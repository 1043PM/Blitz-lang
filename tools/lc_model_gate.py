#!/usr/bin/env python3
"""tools/lc_model_gate.py — the lifetime model against execution.

WHY. The lifetime model (src/lc_model.blz) is the compiler's lifetime checker, and
the suite can only hold it to what its authors expected it to say. So every program
here has a TRUTH, SAFE or UNSAFE, that a run gave, and the model is held to that. The
gate reads the truth; it runs the safe programs alone. Each was run when it was
written, with the lifetime family ablated, but a cell of the grid (below).

A TRUTH OF SAFE IS A RUN. A program's label can only make the gate stricter:
UNSAFE asks the model to reject it. SAFE lets the model accept it, so a SAFE
label is never taken on its word: every program labelled SAFE is built here,
with the lifetime family ablated and under AddressSanitizer, and run; one that
reads freed memory (tools/l015_soundness.py's READS_FREED_RE) or that no run
backs (it does not build, or does not end) fails, whatever any list says.
The run is made with stdin closed and no arguments: a read of freed
memory only some input reaches is not seen. A program that starts a task is run
as it is and again with its tasks held (tools/asan_truth.py), and a run backs its
label only where a task ran: one whose task was dropped in every run fails. No tools/*.known list is read for it. The
number of programs of each source is pinned (tools/lc_model_gate.pins, `N source`):
a case that goes, or comes, changes its line too, and two changes of one line
merge by their sum (tools/generated.tsv, kind `pins`).

THE PROGRAMS.
  - the cases (SOURCES), whose truth is the place they are in: a file of tools/lc_model_unsafe/
    or tools/lc_model_safe/, a `rejects` block of test/test_lc_model_*rejects.blz (UNSAFE, but in
    test/test_lc_model_safe_rejects.blz, the safe programs the compiler rejects), a program of
    the soundness manifest (tools/l015_soundness/, test/test_l015_soundness_rejects.blz) and a
    rosetta entry, which is a correct program. So a case is said one way, and a place that holds
    none fails. Each was built with the lifetime family ablated and run: an unsafe one stops with
    `stale:` or an ASan report, a safe one is clean. A project entry (a blitz.toml) is installed
    first (tools/rosetta_project.sh).
  - the word `unkept`'s cases: tools/lc_model_word/, by its table CASES, each with a label of
    its own (word_cases): one the model accepts by the word and that fails when it is run is the
    word's only if its lasting twin runs clean, and is never counted among the safe.
  - tools/lc_model_false_decl/: programs that read freed memory behind an `@extern` whose
    declaration is false. The model accepts each, and each run fails (false_declarations).
  - the cells tools/l015_grid.py generates (`--grid`, its own phase of the
    check). Truth: the verdict the grid DERIVES for the cell (l015_grid.derive);
    a BOUNDARY cell reads no freed memory, so it is SAFE. Nothing is
    run here: the check's pointer-tag grid (tools/ptr_tags_grid.py) runs every
    cell with the lifetime family off and holds the derived verdict to the run,
    but for the cells tools/ptr_tags_grid.known lists.

WHAT FAILS.
  - a program with NO verdict (the compiler failed, crashed or printed none),
    and one that ran past the time limit: never an agreement;
  - a verdict given under BLITZ_LC_MODEL_CHECK=1 with no check line that this
    gate reads, in the cases and in the grid: its zeros would be those of nothing
    compared;
  - a program whose verdict differs from its truth, and that the known list does
    not hold with exactly that verdict;
  - a listed row whose program no longer differs, or differs otherwise, and a
    row that names no program;
  - a listed row that names an issue which is not open (unowned): where gh can't
    read the issues, one line says so;
  - a program the model ACCEPTS and whose truth is UNSAFE, listed or not: no row
    can excuse it, and a row that tries is refused where the list is read.
  - std/ setting a pointer member of a struct of its own to anything but an
    allocation made for it, which the model takes for granted (std_buffers).
Each run first proves it can fire: with a compiler that does nothing, one that
never answers, one that accepts an unsafe program a row names, one whose check
line tells a difference, and one with no such line or with another form of it.

Every row of tools/lc_model.known and tools/lc_model_grid.known names its cause
(the grid's by its issue) and the open issue that closes it. The compiler's own
source is not judged here.

THE MODEL'S OWN TABLES. Three answers the model reads from a table it keeps
stand for a computation it no longer makes each time, and BLITZ_LC_MODEL_CHECK=1
makes it beside them, counting the places where the two differ:
  - the classes a heap edge closes into a cycle, which the model merges: found
    by an order kept over the classes, walking only where an edge goes against
    it (Lcm_heap_edge_cls); checked at every heap edge between two classes
    against the walk with nothing left out;
  - a type's index, found by a hash of what Ty_eq compares (Lcm_tid); checked,
    at every type given a new index, against Ty_eq over every type interned;
  - the heap's edges, kept as a row of targets and a row of sources per class
    (LcmHeap); checked against the same edges kept as one sorted list — a
    source's row at every edge asked for, the whole heap and its handles after
    every merge and at the end of every body, and the recency step's edges
    into and out of a class against a reading of the whole list.
And one thing the model concludes from a count it keeps: that a walk is over.
  - a body's walk ends when no fact its blocks share was marked as grown in the
    last pass of them all (Lcm_shared_grew); checked, at every walk's end,
    against the facts themselves before and after that pass, and by one more
    pass, which must change no entry state, no fact and no report
    (Lcm_settled). A recursive group's rounds end when no summary a member read
    has changed; checked by one more walk of each member (Lcm_group_settled).
Every program here is compiled with the switch on, and one difference in any
of them fails. So does the compiler's own source, compiled the same way once
per run of the cases — and that run must have walked edges, closed cycles,
interned types, compared the heap and ended walks, so its zeros are never the zeros of
nothing asked.

WHAT A WALK KEEPS. A body's exit state is joined once per return, each with the
objects made up to there, so a list that moves at every join costs the square of
the returns over again. A generated function of 500 returns must keep no more
than RETURNS_KB in the states of its walk (BLITZ_LC_MODEL_COST=1, a count of
arena bytes, the same on every run).

WHAT A READ COSTS. A read asks whether a stale pointer is in reach, and walks the
graph only where the state may hold one. The end of a scope nothing points into
leaves none: a generated function of 800 loops, each linking a node to one list,
must be judged in LOOPS_S seconds of CPU (timed).

WHAT AN ORDER COSTS. The cleanups registered on an arena run in the reverse of
their order, so a state keeps that order, joined at every branch. A generated
function that registers KINDS kinds of cleanup in one loop, each handing a
pointer on to the next one's place, must be judged in CLEANUPS_S seconds of CPU and
CLEANUPS_MB of address space: accepted where what is handed on stays, rejected
where the free frees it.

WHAT THE CLEANUPS OF A FREE COST. Generated functions of SHAPES cleanups, or of
half as many parameters, each in COSTLY_S seconds of CPU and COSTLY_MB of address space:
each cleanup registers the next, and every one is registered before a call that
may free, both accepted; HANDS cleanups, each handing on what the last one handed
it, in an order not known, accepted; the first with an order not known, and a body that never
returns and reads each parameter after a free, both past what the model goes over
or keeps (LCM_CLEAN_BYTES, LCM_RAFS), so each must be said to be not judged.

WHAT A CHAIN OF CLEANUPS COSTS. A call whose free runs cleanups is tried until it
stores nothing new, and those cleanups may free in turn. A trial under a trial
multiplies the work at every link. A generated chain of ten arenas, two kinds of
cleanup on each, must be judged in CHAIN_APPLIES applications of a summary (a
count the verdict prints, the same on every run).

WHAT A GENERIC IS READ AS. A generic function is judged once per instance, its
type parameters bound, under the instance's name (`late<i64>`). Generated
programs hold the rest of the rule: one the program writes and nothing
instantiates is read as written, so its author has an answer; a
standard-library template is read as written only where such a body calls it;
a template read as written whose call names a different callee per
instance is not judged; and neither is a body whose generic call the
typechecker recorded no instance for, nor an instance whose pipeline fills
a different slot in another instance.

WHAT THE MODEL TAKES FOR GRANTED. tools/lc_attack.py draws programs about one rule of the model at a time, ten families
of them; a small draw of each is judged here and the accepted ones run, and each rule of its table FAULTS, left out
by BLITZ_LC_MODEL_SELFTEST, must have a program there that is accepted without the rule and reads freed memory.

Usage: tools/lc_model_gate.py [--grid] [blitzc]   (default: this checkout's build/blitzc)
       tools/lc_model_gate.py --grid --rows [blitzc]   print the differing cells as rows, without an issue
"""
# EVIDENCE(src-lc-gate): each program's truth was given by a run
import contextlib
import functools
import glob
import hashlib
import io
import itertools
import json
import os
import random
import re
import resource
import shutil
import subprocess
import sys
import tempfile
import time
import zlib
from concurrent.futures import ThreadPoolExecutor

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOLS = os.path.join(REPO, "tools")
sys.path.insert(0, TOOLS)
import asan_truth  # noqa: E402
from l015_grid import fanout_jobs  # noqa: E402
import l015_soundness  # noqa: E402
import lc_attack  # noqa: E402
import lc_middle_gen  # noqa: E402
import lc_order
KNOWN = os.path.join(TOOLS, "lc_model.known")
WORD = os.path.join(TOOLS, "lc_model_word")
GRID_KNOWN = os.path.join(TOOLS, "lc_model_grid.known")
# No program here takes half a minute on a machine of its own; a compiler that has not
# answered by then hangs. By the clock: what a program may cost is counted in CPU (timed).
LIMIT = 120
# An `@extern`'s quoted header clause, whatever its place among the clauses (a system header,
# `"<name.h>"`, is not a path).
EXTERN_HEADER = re.compile(r'(@extern\([^)]*?\bheader:\s*")([^"<][^"]*)"')
# Each list's columns, and which one is the truth.
COLUMNS = {"cases": (5, 2), "grid": (4, 2)}
WANT = {"SAFE": "ACCEPTED", "UNSAFE": "REJECTED"}
# (The programs of these issues, which the walk before the model judged wrong, are cases of its own directories:
# #916, #954, #1020, #1021, #1040, #1075, #1077, #1101, #1185, #1211, #1213, #1232, #1245, #1499, #1506.)
# Where the cases are, from tools/, and the truth of what is there: a program of one of the files,
# or, of a file of test/, each of its `rejects` blocks. A later line overrides an earlier one.
SAFE_REJECTS = "../test/test_lc_model_safe_rejects.blz"
SOURCES = (("lc_model_unsafe/*.blz", "UNSAFE"), ("lc_model_safe/*.blz", "SAFE"), ("../test/test_lc_model_*rejects.blz", "UNSAFE"), (SAFE_REJECTS, "SAFE"),
           ("l015_soundness/*.blz", "UNSAFE"), ("../test/test_l015_soundness_rejects.blz", "UNSAFE"), ("../rosetta/*/main.blz", "SAFE"))
# How many programs each source holds. A count that moves is a failure until its line of the
# file says the new one.
PINS = os.path.join(TOOLS, "lc_model_gate.pins")
# A run of a SAFE program that has not ended by then backs nothing.
RUN_LIMIT = 60
OWN_LIMIT = 600
# The compiler's own source is compiled twice, by two workers at once from this width on (WORKER_MB): 2 * 1,064 MB and
# 138 for each other worker are within 600 for each.
OWN_BESIDE = 5
# What a worker of the pool holds, for its width (tools/fanout.sh). Measured (2026-12-25): the largest process of a case is
# clang's, 138 MB, and the compiler's own source, one worker of the pool, holds 1,064 MB; so n workers of 600 MB have room
# for it and n - 1 cases, for every n from 2. Asked with no figure, the width is divided by gcc's build of the whole
# compiler, which nothing here is.
WORKER_MB = 600
# 2,844 KB with room added at each move of the exit state's list; 6,736 KB with
# the list moved to its exact length at every return.
RETURNS_KB = 4000
# 2,404 with the trials at the call that begins the chain alone.
CHAIN_APPLIES = 8000
# Under 1 s where a loop variable's end leaves no stale pointer, 31 s where every
# read after the first one walks the list.
LOOPS_S = 10
# 0.5 s and 170 MB where the order is joined as one list; 140 s and 3,088 MB
# where it is kept as pairs.
KINDS = 300
CLEANUPS_S = 10
CLEANUPS_MB = 1000
ORDERED = 4096
# Parameters of one function that its C keeps, past what one call of C is followed in.
KEPT = 800
KEPT_S = 15
SHAPES = 400
# 2,105 applications of a summary and 0.5 s with the rounds one way and then the
# other; not judged, after 41,096 and 30 s, with every round the same way.
HANDS = 120
COSTLY_S = 10
COSTLY_MB = 800
NONE = ("NO-VERDICT", "TIMEOUT")


def fail(msg):
    print(f"✗ {msg}")
    sys.exit(1)


@functools.lru_cache(maxsize=None)
def test_blocks(path):
    """{name: program} of the `rejects` blocks of a test file, each dedented. A block is judged
    from a copy elsewhere, so an `@extern`'s quoted header, which is found beside the file that
    declares it, is written as the path it has beside the test file (#1173)."""
    here, out, name = os.path.dirname(os.path.abspath(path)), {}, None
    with open(path) as fh:
        for l in fh:
            m = re.match(r'^test "((?:[^"\\]|\\.)*)"\s+rejects\b', l)
            if m:
                name = m.group(1)
                if name in out:
                    fail(f"{os.path.relpath(path, REPO)}: two blocks named \"{name}\"")
                out[name] = []
            elif l.rstrip("\n") == "end":
                name = None
            elif name is not None:
                out[name].append(l[4:] if l.startswith("    ") else l)
    return {n: EXTERN_HEADER.sub(lambda m: m.group(1) + os.path.normpath(os.path.join(here, m.group(2))) + '"', "".join(b)) for n, b in out.items()}


def all_cases():
    """{case: SAFE|UNSAFE} of SOURCES, a case a path from tools/, or a test file's path, ` :: ` and
    a block's name."""
    out = {}
    for where, truth in SOURCES:
        hits = sorted(glob.glob(os.path.join(TOOLS, where)))
        # (The soundness manifest's folder holds what the compiler accepts today: empty is what it should be.)
        if not hits and not where.startswith("l015_soundness/"):
            fail(f"{os.path.normpath(os.path.join('tools', where))}: no file")
        for h in hits:
            at = os.path.relpath(h, TOOLS)
            if not where.startswith("../test/"):
                out[at] = truth
                continue
            names = test_blocks(h)
            if not names:
                fail(f"{os.path.relpath(h, REPO)}: no `rejects` block")
            out.update({f"{at} :: {n}": truth for n in names})
    return out


def source_of(case):
    """The line of tools/lc_model_gate.pins that counts a case: `rejects`, or its directory."""
    return "rejects" if " :: " in case else "rosetta" if case.startswith("../rosetta/") else case.split("/")[0]


def false_declarations(compiler, tmp, ex):
    """([what is wrong], how many programs) of tools/lc_model_false_decl/: programs that read freed memory behind an
    `@extern` whose declaration is false: a pointer that C makes out of an `i64` (#1593, question 1), one it hides in numbers (#1352),
    an address inside a value that it kept (#1765), memory it keeps for good and says that it keeps (#1388). Another C behind the
    same declaration makes a safe program of each, and the two differ in their `symbol:` alone, so no reading of the
    Blitz side tells them apart, and the model accepts them. A mark that could tell them one day finds them here: a
    program that is refused fails, to be moved to tools/lc_model_unsafe/. So does one whose run is clean."""
    hits = sorted(glob.glob(os.path.join(TOOLS, "lc_model_false_decl", "*.blz")))
    bad = []
    for h, mod, res in zip(hits, ex.map(lambda x: model_verdict(x, compiler, REPO), hits), ex.map(lambda x: ran(x, REPO, compiler, tmp), hits)):
        name = os.path.relpath(h, TOOLS)
        if mod != "ACCEPTED":
            bad.append(f"{name}: the model says {mod}: it tells the false declaration now, so the program goes to tools/lc_model_unsafe/")
        if res[0] != "UNSAFE":
            bad.append(f"{name}: its run reads no freed memory ({res[0]}: {res[1]}), so it shows nothing of a false declaration")
    return bad, len(hits)


def run(argv, cwd, env, mb=0):
    """(stdout, stderr), or None past the time limit; in @mb MB of address space, where given."""
    bound = (lambda: resource.setrlimit(resource.RLIMIT_AS, (mb << 20, mb << 20))) if mb else None
    try:
        r = subprocess.run(argv, cwd=cwd, env=env, capture_output=True, text=True, errors="replace", timeout=LIMIT, preexec_fn=bound)
    except subprocess.TimeoutExpired:
        return None
    return r.stdout, r.stderr


def timed(argv, cwd, env, mb=0):
    """What run answers, and the CPU seconds the command took, user and system. A
    limit on work asks for these: the seconds on the clock are the machine's too,
    and one that builds something else at the same time went past a limit of 10
    with 4 of them. The clock only stops a command that hangs (LIMIT). No other
    command of this process may run at the same time: its time would be added."""
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    out = run(argv, cwd, env, mb)
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    return out, after.ru_utime + after.ru_stime - before.ru_utime - before.ru_stime


def clean_env():
    env = dict(os.environ, BLITZ_HOME=REPO)
    for k in ("BLITZ_LC_MODEL", "BLITZ_LC_MODEL_ALWAYS", "BLITZ_LC_MODEL_CHECK", "BLITZ_LC_MODEL_COST", "BLITZ_LC_MODEL_NUMBERS", "BLITZ_LC_MODEL_ORDER", "BLITZ_LC_MODEL_SELFTEST", "BLITZ_LC_MODEL_WHY", "BLITZ_VIR", "BLITZ_STD_NAMED", "BLITZ_STD_MISS"):
        env.pop(k, None)
    # A program that writes `unkept` is refused before the model reads it (E_UNKEPT). The compiler's own source writes it,
    # so what the model makes of the word is asked (word_cases) with that refusal off.
    return dict(env, BLITZ_ABLATE="quiet,E_UNKEPT")


CHECK_LINE = re.compile(r"^LCMODEL check order: edges=(\d+) walked=(\d+) cycles=(\d+) differ=(\d+) types: new=(\d+) differ=(\d+) heap: compared=(\d+) differ=(\d+) ends: compared=(\d+) differ=(\d+) more=\d+ classes: compared=(\d+) differ=(\d+) passes left out: made=(\d+) differ=(\d+) memo: compared=\d+ differ=(\d+) early=(\d+) passing lines: \d+ differ=(\d+) told by the whole reading alone: (\d+) unsaid: (\d+)$", re.M)
CHECK_BAD = []
# The programs where a finding of a body of std/ was told by the whole reading alone (Lcm_told).
TOLD = []
# The programs where an answer of a call's memo was not what the reference names, in a pass that is made again
# (Lcm_memo_at says why no verdict hangs on one): (how many, the program).
EARLY = []


def check_counts(stderr, what):
    """(edges, walked, cycles, types, heap comparisons, walks' ends, classes, passes left out) of the model's check line, None when there is none; a difference is a failure, and so is a body whose lowered form the structural check refuses (src/vir_check.blz)."""
    broken = re.findall(r"^VIRCHECK\t(.*)$", stderr, re.M)
    if broken:
        CHECK_BAD.append(f"{what}: the lowered form of a body is not whole, {len(broken)} places, the first: {broken[0]}")
    m = CHECK_LINE.search(stderr)
    if not m:
        # The compiler prints the line after its verdict's: a verdict without one that reads was compared with nothing.
        # (No verdict is a failure of its own, `compare`.)
        if re.search(r"^LCMODEL verdict ", stderr, re.M):
            other = re.search(r"^LCMODEL check order: .*$", stderr, re.M)
            CHECK_BAD.append(f"{what}: a verdict under BLITZ_LC_MODEL_CHECK=1 " + (f"whose `LCMODEL check` line this gate does not read, so nothing was compared: {other.group(0)[:200]}" if other
                             else "with no `LCMODEL check` line: nothing was compared"))
        return None
    edges, walked, cycles, differ, types, tdiffer, heap, hdiffer, ends, ediffer, classes, cdiffer, left, ldiffer, mdiffer, early, pdiffer, told, unsaid = map(int, m.groups())
    if early:
        EARLY.append((early, what))
    if told:
        TOLD.append(f"{what} ({told})")
    if differ:
        CHECK_BAD.append(f"{what}: at {differ} of {edges} heap edges between classes the order's answer is not the whole walk's (BLITZ_LC_MODEL_CHECK=1)")
    if tdiffer:
        CHECK_BAD.append(f"{what}: {tdiffer} of {types} types were given a new index though Ty_eq calls an interned type the same (BLITZ_LC_MODEL_CHECK=1)")
    if hdiffer:
        CHECK_BAD.append(f"{what}: {hdiffer} of {heap} comparisons of the heap's rows with its edges kept as one sorted list differ (BLITZ_LC_MODEL_CHECK=1)")
    if ediffer:
        CHECK_BAD.append(f"{what}: {ediffer} of {ends} walks ended though one more pass changes what they found, or a shared fact grew unmarked, or a body of a recursive group walked from the start has another line, or says something its walk that went on does not (BLITZ_LC_MODEL_CHECK=1)")
    if cdiffer:
        CHECK_BAD.append(f"{what}: the member lists of {cdiffer} of {classes} classes are not the cells in them (BLITZ_LC_MODEL_CHECK=1)")
    if ldiffer:
        CHECK_BAD.append(f"{what}: {ldiffer} of the {left} passes a walk left out were not the block's last pass again (BLITZ_LC_MODEL_CHECK=1)")
    if mdiffer:
        CHECK_BAD.append(f"{what}: {mdiffer} answers of a call's memo are not what the reference names when it is found again, in a pass during which nothing the blocks share grew: a verdict may hang on one (Lcm_memo_at; BLITZ_LC_MODEL_CHECK=1)")
    if pdiffer:
        CHECK_BAD.append(f"{what}: {pdiffer} lines were reported by a pass and by none of the last ones, by a rule that asks no less of a state that says more: a fact that must hold has stopped to on the way (BLITZ_LC_MODEL_CHECK=1)")
    return edges, walked, cycles, types, heap, ends, classes, left


def own_source(compiler, **asked):
    """What the model says of the compiler's own source, asked with @asked; None past OWN_LIMIT."""
    try:
        return subprocess.run([os.path.join(TOOLS, "blzc.sh"), compiler, "src/main.blz", "/dev/null"], cwd=REPO, env=dict(clean_env(), BLITZ_LC_MODEL="1", **asked),
                              capture_output=True, text=True, errors="replace", timeout=OWN_LIMIT).stderr
    except subprocess.TimeoutExpired:
        return None


def check_own_source(compiler, always):
    """The compiler's own source under the model's check: (what it says when it holds, the failures). @always() gives
    what the model says of it with every reading made."""
    said = own_source(compiler, BLITZ_LC_MODEL_CHECK="1")
    if said is None:
        return "", [f"the compiler's own source under the model's check ran past {OWN_LIMIT} s"]
    n = check_counts(said, "src/main.blz")
    if not re.search(r"^LCMODEL verdict .* unkept=widened\b", said, re.M):
        return "", ["the compiler's own source is judged under the widened reading of `unkept` (tools/blzc.sh), and its verdict line does not say so"]
    # (The one program known where what a coarse walk left behind changed a line.)
    asked_for(said, always(), "src/main.blz")
    if n is None:
        return "", ["the compiler's own source under the model's check: the compiler printed no `LCMODEL check` line"]
    if 0 in n[1:]:
        return "", [f"the compiler's own source under the model's check walked {n[1]} edges, closed {n[2]} cycles, interned {n[3]} types, compared the heap {n[4]} times ended {n[5]} walks, compared {n[6]} classes and made {n[7]} of the passes a walk leaves out: nothing was asked"]
    return f"lc model check: the compiler's own source, {n[0]} heap edges between classes, {n[1]} walked, {n[2]} closing a cycle, {n[3]} types interned, the heap compared {n[4]} times, {n[5]} walks' ends checked, {n[6]} classes' members compared, {n[7]} passes a walk leaves out made", []


def word_rows():
    """{program: [verdict, run]} of tools/lc_model_word/CASES."""
    rows = {}
    for i, l in enumerate(open(os.path.join(WORD, "CASES")), 1):
        if l.startswith("#") or not l.strip():
            continue
        p = l.rstrip("\n").split("\t")
        if len(p) != 3 or p[1] not in ("ACCEPTED", "REJECTED") or p[2] not in ("SAFE", "UNSAFE") or p[0] in rows:
            fail(f"tools/lc_model_word/CASES:{i}: malformed or repeated row: {l.rstrip()}")
        rows[p[0]] = p[1:]
    return rows


def word_cases(compiler, tmp, ex):
    """The failures of tools/lc_model_word/: what a free with the word `unkept` answers for.

    A label of their own. A program the model accepts by the word may read freed memory when
    it is run, for the word says that what a callee kept is not used after the free, and here
    it is. Such a one is never counted as a safe program, and is no hole only where its twin says
    so: the same program with what a callee keeps made in an arena that lasts, whose run is
    clean. Anything else that fails when run is a hole."""
    rows, bad = word_rows(), []
    there = {os.path.basename(f)[:-4] for f in glob.glob(os.path.join(WORD, "*.blz"))}
    theirs = {n for n, (v, t) in rows.items() if (v, t) == ("ACCEPTED", "UNSAFE")}
    want = set(rows) | {os.path.basename(n) + "__l" for n in theirs}
    bad += [f"tools/lc_model_word: {n}.blz has no row in CASES, or is the lasting twin of none" for n in sorted(there - want)]
    bad += [f"tools/lc_model_word: {n}.blz is asked for and is not there" for n in sorted(want - there)]
    bad += [f"tools/lc_model_word: {n}: a program with its frees written plain is refused, and its row says {rows[n][0]}" for n in sorted(rows) if n.endswith("__p") and rows[n][0] != "REJECTED"]
    names = sorted(want & there)
    at = {n: os.path.normpath(os.path.join(WORD, n + ".blz")) for n in names}
    said = dict(zip(names, ex.map(lambda n: model_verdict(at[n], compiler), names)))
    runs = dict(zip(names, ex.map(lambda n: ran(at[n], os.path.dirname(at[n]), compiler, tmp), names)))
    for n in names:
        if n not in rows:
            if runs[n][0] != "SAFE":
                bad.append(f"tools/lc_model_word: {n[:-3]} is accepted and fails when run, and so does its twin whose keeper uses an arena that lasts ({runs[n][1]}): the word is not what let it through")
            continue
        if said[n] != rows[n][0]:
            bad.append(f"tools/lc_model_word: {n}: the model says {said[n]}, its row {rows[n][0]}")
        if runs[n][0] != rows[n][1]:
            bad.append(f"tools/lc_model_word: {n}: a run says {runs[n][0]} ({runs[n][1]}), its row {rows[n][1]}")
    # The wider reading is the compiler's own: asked for in another program, it is not given.
    kept = "handle__w"
    r = run([compiler, os.path.join(WORD, kept + ".blz"), "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_UNKEPT_HANDLES="1"))
    out = "" if r is None else r[1]
    if not re.search(r"^LCMODEL verdict REJECTED\b(?!.* unkept=widened)", out, re.M) or "E_UNKEPT_READING" not in out + (r[0] if r else ""):
        bad.append(f"tools/lc_model_word: {kept} with BLITZ_UNKEPT_HANDLES=1 is not the compiler's source, and was not refused under the strict reading")
    if not theirs or not any(v == "REJECTED" for v, _ in rows.values()):
        bad.append("tools/lc_model_word: no program is the word's, or none is refused: nothing was asked")
    acc = sum(1 for v, _ in rows.values() if v == "ACCEPTED")
    print(f"lc model the word's: {len(rows)} programs that free with `unkept` or are the plain twin of one: {len(rows) - acc} refused, {acc} accepted; {len(theirs)} of those fail when run, each by what a callee kept and by nothing else (their lasting twins run clean)")
    return bad


def many_returns(compiler, tmp):
    """What the walk of a function with 500 returns keeps: the failures."""
    path = os.path.join(tmp, "many_returns.blz")
    with open(path, "w") as fh:
        fh.write("fn f(a: *Arena, n: i64) -> i64\n"
                 + "".join(f'    if n == {i}\n        return "x".concat(a, "y").length\n    end\n' for i in range(500))
                 + "    return 0\nend\n\nfn main()\n    mut k = Arena.new(1024)\n    println(f(&k, 3))\n    k.destroy()\nend\n")
    r = run([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_COST="1"))
    m = re.search(r"^LCMODEL cost\tf\t.*\bstates_kb=(\d+)", r[1] if r else "", re.M)
    if not m:
        return ["a function of 500 returns: the model printed no cost for it"]
    if int(m.group(1)) > RETURNS_KB:
        return [f"a function of 500 returns: its walk keeps {m.group(1)} KB in its states, at most {RETURNS_KB}: a list moves at every return"]
    print(f"lc model check: a function of 500 returns keeps {m.group(1)} KB in the states of its walk, at most {RETURNS_KB}")
    return []


def cleanup_chain(compiler, tmp, depth=10, kinds=2):
    """What a chain of cleanups costs, each resetting the next arena and handing
    a slot on: the failures."""
    path = os.path.join(tmp, "cleanup_chain.blz")
    with open(path, "w") as fh:
        fh.write("struct Node\n    v: i64\nend\n\nstruct Slot\n    at: *Node\nend\n\n"
                 + "".join(f"@derive(Destroy)\nstruct T{j}\n    ar: *Arena\n    from: *Slot\n    to: *Slot\nend\n\n"
                           f"fn T{j}_destroy(self: *T{j}) -> Result<void>\n    self.to.at = self.from.at\n    self.ar.reset()\n    return Ok()\nend\n\n"
                           for j in range(kinds))
                 + "fn main()\n    mut k = Arena.new(1024)\n"
                 + "".join(f"    mut a{i} = Arena.new(1024)\n" for i in range(depth + 1))
                 + "".join(f"    mut s{i}: Slot = Slot {{ at: Node.alloc(&k) }}\n" for i in range(depth * kinds + 1))
                 + "".join(f"    mut m{i}_{j}: *T{j} = T{j}.allocTracked(&a{i})\n    m{i}_{j}.ar = &a{i + 1}\n"
                           f"    m{i}_{j}.from = &s{i * kinds + j}\n    m{i}_{j}.to = &s{i * kinds + j + 1}\n"
                           for i in range(depth) for j in range(kinds))
                 + f"    a0.reset()\n    println(s{depth * kinds}.at.v)\n"
                 + "".join(f"    a{i}.destroy()\n" for i in range(depth + 1)) + "    k.destroy()\nend\n")
    r = run([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1"))
    m = re.search(r"^LCMODEL verdict ACCEPTED\b.*\bapplies=(\d+)", r[1] if r else "", re.M)
    if not m:
        return ["a chain of cleanups over ten arenas: the model does not accept it in time"]
    if int(m.group(1)) > CHAIN_APPLIES:
        return [f"a chain of cleanups over ten arenas: {m.group(1)} applications of a summary, at most {CHAIN_APPLIES}: a trial runs under a trial"]
    print(f"lc model check: a chain of cleanups over ten arenas takes {m.group(1)} applications of a summary, at most {CHAIN_APPLIES}")
    return []


def many_loops(compiler, tmp):
    """How long a function with 800 loops takes: the failures."""
    path = os.path.join(tmp, "many_loops.blz")
    with open(path, "w") as fh:
        fh.write("struct Node\n    next: *Node\n    name: string\nend\n\nfn made(a: *Arena, after: *Node) -> *Node\n"
                 "    mut n: *Node = Node.alloc(a)\n    n.name = \"l\".clone(a)\n    n.next = after\n    return n\nend\n\n"
                 "fn main()\n    mut a = Arena.new(1024)\n    mut head: *Node = Node.alloc(&a)\n"
                 + "".join(f"    for t{i} in 0 .. 2\n        head = made(&a, head)\n    end\n" for i in range(800))
                 + "    println(head.name)\n    a.destroy()\nend\n")
    # Without BLITZ_LC_MODEL_CHECK, whose own comparisons are what would be timed.
    r, took = timed([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1"))
    if took > LOOPS_S:
        return [f"a function of 800 loops: judged in {took:.1f} s of CPU, at most {LOOPS_S}: reads walk the graph where nothing is stale"]
    if not r or not re.search(r"^LCMODEL verdict ACCEPTED\b", r[1], re.M):
        return ["a function of 800 loops: the model does not accept it"]
    print(f"lc model check: a function of 800 loops is judged in {took:.1f} s of CPU, at most {LOOPS_S}")
    return []


# A function as a generator writes one: so many of one statement in a row. What each took in CPU before #1865 and takes now, on
# 2026-12-26 (in M instructions): 3,200 `insert` 130,495 and 1,200, 3,200 `push` 74,968 and 870, 800 `push` of what a call
# makes 310,360 and 5,660, 3,200 `?` 6,751 and 2,493, 160 `with arena` inside each other, refused, 3,151 and 838. A chain of 400 `elif` in a loop took 24.7 s and takes 0.4: each arm
# had the loop passed again (lc_order.blz). 600 `for` inside each other took 9.7 s and take 0.2: each had all that are in it settled again (LcOrder_next).
# 160 pointers shifted by one place in a loop took 16.4 s and take 1.0: each edge of a store moved all that the state has behind it (Lcm_store_run).
# 1,000 adds to a list that the program links took 21.5 s and take 0.7: each asked all that the list had by then for a local's second name, and read
# it whole for what of the caller's it uses (Lcm_heap_leads, Lcm_uses_settled).
IN_A_ROW_S = 6
IN_A_ROW = {
    "insert": (3200, "ACCEPTED", "mut t: HashMap<string, i64> = HashMap.new(a, 64)", lambda i: f't.insert("N{i}", {i})', "return t.length"),
    "push": (3200, "ACCEPTED", "mut v: Vec<string> = Vec.new(a, 64)", lambda i: f'v.push("N{i}")', "return v.length"),
    "append": (3200, "ACCEPTED", "mut b: StringBuilder = StringBuilder.new(a, 64)", lambda i: f'b.append("N{i}")', "return b.length"),
    "push of what a call makes": (800, "ACCEPTED", "mut v: Vec<*P> = Vec.new(a, 4)", lambda i: f'v.push(mk(a, "N{i}"))', "return v.length"),
    "push, then a call that prints": (1600, "ACCEPTED", "mut v: Vec<string> = Vec.new(a, 4)", lambda i: f'v.push("N{i}")\n    show(&v)', "return v.length"),
    "return": (3200, "ACCEPTED", "const n: i64 = a.footprint()", lambda i: f"if n == {i} return {i} end", "return 0"),
    "with arena, inside each other": (160, "REJECTED", "mut n: i64 = 0", lambda i: f"with arena(64) as x{i}\n    n = n + x{i}.footprint()", "end\n    " * 160 + "return n"),
    "for, inside each other": (600, "ACCEPTED", "mut n: i64 = 0", lambda i: f"for k{i} in 0 .. 1", "n = n + 1\n    " + "end\n    " * 600 + "return n"),
    "pointer shifted by one place in a loop": (160, "ACCEPTED", "".join(f"mut y{i}: *P = P.alloc(a)\n    " for i in range(161)) + "for t in 0 .. 3",
                                               lambda i: f"y{i} = y{i + 1}", "end\n    println(y0.n)\n    return 1"),
    "add to a list that the program links": (1000, "ACCEPTED", "mut b = Arena.new(1024)\n    mut h: H = H { head: null, a: &b }", lambda i: f"add(&h, {i})",
                                             "println(h.head.v)\n    b.destroy()\n    return 1"),
    "elif in a loop": (400, "ACCEPTED", "".join(f'mut s{i}: string = ""\n    ' for i in range(400)) + 'mut k: i64 = 0\n    loop\n    if k == 400 break end\n    if k < 0 println(k)',
                       lambda i: f'elif k == {i} s{i} = "x".concat(a, "{i}")', "end\n    k = k + 1\n    end\n    " + "\n    ".join(f"println(s{i})" for i in range(400)) + "\n    return k"),
}


def many_in_a_row(compiler, tmp):
    """How long a function takes that says one thing many times, as a generator writes it: the failures."""
    bad, said = [], []
    for what, (n, want, first, one, last) in IN_A_ROW.items():
        path = os.path.join(tmp, "in_a_row.blz")
        with open(path, "w") as fh:
            fh.write("struct P\n    n: string\nend\n\nfn mk(a: *Arena, n: string) -> *P\n    const p: *P = P.alloc(a)\n    p.n = n.clone(a)\n    return p\nend\n\nfn show(v: *Vec<string>)\n    println(v.length)\nend\n\n"
                     "struct L\n    v: i64\n    next: *L\nend\n\nstruct H\n    head: *L\n    a: *Arena\nend\n\nfn add(h: *H, v: i64)\n    const l: *L = L.alloc(h.a)\n    l.v = v\n    l.next = h.head\n    h.head = l\nend\n\n"
                     f"fn row(a: *Arena) -> i64\n    {first}\n" + "".join(f"    {one(i)}\n" for i in range(n)) + f"    {last}\nend\n\n"
                     "fn main()\n    mut a = Arena.new(1024)\n    println(row(&a))\n    a.destroy()\nend\n")
        r, took = timed([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1"))
        m = re.search(r"^LCMODEL verdict (\S+)", r[1], re.M) if r else None
        if took > IN_A_ROW_S:
            bad.append(f"a function of {n} of `{what}`: judged in {took:.1f} s of CPU, at most {IN_A_ROW_S}: each is read against what all before it left (Lcm_runs)")
        elif not m or m[1] != want:
            bad.append(f"a function of {n} of `{what}` is {m[1] if m else 'NO-VERDICT'}, not {want}")
        said.append(f"{n} of `{what}` {took:.1f}")
    if not bad:
        print(f"lc model check: a function that says one thing many times is judged in at most {IN_A_ROW_S} s of CPU: {', '.join(said)}")
    return bad


# Bodies that call one function many times, each call joining other objects of theirs, so that each asks for a closer reading of its
# own. One that was made after the caller's walk had the next call ask for its own a walk later, and the caller was walked once for each
# call: 32 calls took 96,770 M instructions, and take 2,945 with the reading made where it is asked for (Lcm_blk_now).
#   flat   one body, 32 calls, 1 to 3 joins each        nest   three levels, 8 calls each, one join a call
#   gen    a generic at 3 types, 8 calls each           clo    a closure handed down two levels, 6 calls each
MANY_WAYS_S = 4
MANY_WAYS = {"flat": 32, "nest": 8, "gen": 8, "clo": 6}


def many_ways_program(shape):
    slots, calls, r = 7, MANY_WAYS[shape], random.Random(5)
    xs = [f"x{i}" for i in range(slots)]
    params = ", ".join(f"{x}: *H" for x in xs) + ", k: *Arena"

    def joined(level):
        ps = [p for p in itertools.combinations(range(slots), 2) if p != (0, slots - 1)]
        random.Random(level).shuffle(ps)
        for a, b in ps[:calls]:
            yield ", ".join(xs[a] if i == b else x for i, x in enumerate(xs))

    generic = "generic fn f0<T>" if shape == "gen" else "fn f0"
    out = ["struct N\n    v: string\n    l: *N\nend\n\nstruct H\n    p: *N\n    q: *N\nend\n",
           "fn mk(k: *Arena, i: i64) -> *N\n    const e: *N = N.alloc(k)\n    e.v = String.fromInt(k, i)\n    e.l = null\n    return e\nend\n",
           "fn rd(e: *N)\n    if e != null println(e.v) end\nend\n",
           f"{generic}({params}{', z: T' if shape == 'gen' else ''})\n" + "".join(f"    x{i + 1}.p = x{i}.p\n" for i in range(1, slots - 2))
           + f"    if x0.p != null x0.p.l = mk(k, 1) end\n    if x{slots - 1}.p != null x{slots - 1}.q = x{slots - 1}.p.l end\nend\n"]
    if shape == "flat":
        body = ""
        for _ in range(calls):
            args = list(xs)
            for _ in range(r.randint(1, 3)):
                p = r.sample(range(slots), 2)
                args[max(p)] = args[min(p)]
            if args[0] == args[-1]:
                args[-1] = xs[-1]
            body += f"    f0({', '.join(args)}, k)\n"
        out.append(f"fn go({params})\n{body}end\n")
    elif shape == "nest":
        for level in (1, 2, 3):
            out.append(f"fn {'go' if level == 3 else f'f{level}'}({params})\n" + "".join(f"    f{level - 1}({a}, k)\n" for a in joined(level)) + "end\n")
    elif shape == "gen":
        out += [f"struct T{i}\n    v: i64\nend\n" for i in range(3)]
        out.append(f"fn go({params})\n" + "".join(f"    f0<T{i}>({a}, k, T{i} {{ v: 1 }})\n" for i in range(3) for a in joined(i)) + "end\n")
    else:
        for level in (1, 2):
            call = "    f0({a}, k)\n" if level == 1 else "    c1({a}, k, fn(y: *H) -> i64 return g(y) + 1 end)\n"
            out.append(f"fn c{level}({params}, g: fn(*H) -> i64)\n    println(g(x0))\n" + "".join(call.replace("{a}", a) for a in joined(level)) + "end\n")
        out.append(f"fn go({params})\n    c2({', '.join(xs)}, k, fn(y: *H) -> i64\n        x1.p = y.p\n        return 1\n    end)\nend\n")
    out.append("fn main()\n    mut a = Arena.new(1024)\n    mut own = Arena.new(1024)\n" + "".join(f"    mut h{i}: H = H {{ p: mk(&a, {i}), q: null }}\n" for i in range(slots))
               + f"    go({', '.join(f'&h{i}' for i in range(slots))}, &own)\n" + "".join(f"    h{i}.p = null\n" for i in range(slots))
               + f"    own.destroy()\n    rd(h{slots - 1}.q)\n    a.destroy()\nend\n")
    return "\n".join(out)


def many_ways(compiler, tmp):
    """How long a body takes whose calls each join other objects of one function's: the failures."""
    bad, said = [], []
    for shape in MANY_WAYS:
        path = os.path.join(tmp, "many_ways.blz")
        with open(path, "w") as fh:
            fh.write(many_ways_program(shape))
        r, took = timed([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1"))
        m = re.search(r"^LCMODEL verdict (\S+)", r[1], re.M) if r else None
        if took > MANY_WAYS_S:
            bad.append(f"calls that each join other objects ({shape}): judged in {took:.1f} s of CPU, at most {MANY_WAYS_S}: the caller is walked again for each closer reading (Lcm_blk_now)")
        elif not m or m[1] != "ACCEPTED":
            bad.append(f"calls that each join other objects ({shape}) are {m[1] if m else 'NO-VERDICT'}, not ACCEPTED")
        said.append(f"{shape} {took:.1f}")
    if not bad:
        print(f"lc model check: calls that each join other objects are judged in at most {MANY_WAYS_S} s of CPU: {', '.join(said)}")
    return bad


# Programs whose verdict doesn't tell what they are there for, and the lines of what is found do: the last words of each.
FOUND_AT = {"filled_with_a_pointer_into_the_buffer_before_u": ["h.v.push(N { n: 2, p: w })", "println(g.n)"]}


def found_at(compiler, tmp):
    """Whether each program of FOUND_AT has a finding at its lines and at no other: the failures."""
    bad = []
    for name, want in FOUND_AT.items():
        path = os.path.join(TOOLS, "lc_model_unsafe", name + ".blz")
        with open(path) as fh:
            lines = fh.read().split("\n")
        r = run([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1")) or ("", "")
        got = [lines[int(n) - 1].strip() for n in re.findall(r"^LCMODEL L015\t\S+\tline (\d+)", r[1], re.M) if 0 < int(n) <= len(lines)]
        if got != want:
            bad.append(f"tools/lc_model_unsafe/{name}.blz: a finding at {got}, and wanted at {want}")
    if not bad:
        print(f"lc model check: {len(FOUND_AT)} program has its findings at the lines that it is there for")
    return bad


# What only Lcm_operands_age guards takes a function that std/ doesn't have: one that makes a container's buffer without copying
# the old one, so that it reads nothing of it, and stores what it is handed elsewhere. It is added to a copy of std/. Without
# the renaming at a site that calls share the unsafe program is accepted (seen on 2026-12-26): the pointer into the old buffer,
# which holds one into `k`, freed by then, is read as one into the buffer that the call made.
NO_COPY = """
pub generic fn Vec_first<T>(v: *Vec<T>) -> *T
    if v.length == 0 return null end
    return &raw(v.data[0])
end

pub generic fn Vec_pass_in<T>(v: *Vec<T>, k: *Arena, item: T, out: *T)
    v.data = __arena_alloc_uncleared(k, 1, T)
    v.capacity = 1
    v.length = 1
    *out = item
end
"""
NO_COPY_USE = """struct N
    n: i64
    p: *N
end

fn main()
    mut a = Arena.new(64)
    mut k = Arena.new(64)
    const g: *N = N.alloc(&k)
    g.n = 41
    const zero = N { n: 0, p: null }
    mut v: Vec<N> = Vec.empty(&a)
    mut x: *N = N.alloc(ambient)
    mut y: *N = N.alloc(ambient)
    v.pass_in(&a, zero, y)
    mut w: *N = v.first()
    w.n = 1
    w.p = g
    k.reset()
    v.pass_in(&a, N { n: 2, p: w }, x)
    println(READ)
    a.destroy()
    k.destroy()
end
"""


def fill_without_copy(compiler, tmp):
    """Whether what a call is handed leads to the buffer before, of a fill that doesn't copy it: the failures."""
    home, bad = os.path.join(tmp, "no_copy"), []
    for d in ("std", "lib"): shutil.copytree(os.path.join(REPO, d), os.path.join(home, d))
    with open(os.path.join(home, "std", "vec.blz"), "a") as fh:
        fh.write(NO_COPY)
    for read, want in (("x.p.p.n", "REJECTED"), ("x.p.n", "ACCEPTED")):
        path = os.path.join(home, "p.blz")
        with open(path, "w") as fh:
            fh.write(NO_COPY_USE.replace("READ", read))
        r = run([compiler, path, "/dev/null"], home, dict(clean_env(), BLITZ_HOME=home, BLITZ_LC_MODEL="1")) or ("", "")
        m = re.search(r"^LCMODEL verdict (\S+)", r[1], re.M)
        if not m or m[1] != want:
            bad.append(f"a fill that doesn't copy its old buffer (a copy of std/): reading `{read}` is {m[1] if m else 'NO-VERDICT'}, not {want}: its operand is not taken for one into the buffer before (Lcm_operands_age)")
    if not bad:
        print("lc model check: what a fill that doesn't copy is handed leads to the buffer before (2 programs, with a copy of std/)")
    return bad


def many_cleanups(compiler, tmp):
    """Whether a function that registers KINDS kinds of cleanup is judged, right and in bounds: the failures."""
    types = "".join(f"@derive(Destroy)\nstruct T{i}\n    from: *Slot\n    to: *Slot\nend\n\n"
                    f"fn T{i}_destroy(self: *T{i})\n    self.to.at = self.from.at\nend\n\n" for i in range(KINDS))
    slots = "".join(f"    mut s{i}: Slot = Slot {{ at: Node.alloc(&k) }}\n" for i in range(1, KINDS + 1))
    turns = "".join(f"        if q == {i % 2}\n            mut m{i}: *T{i} = T{i}.allocTracked(&a)\n"
                    f"            m{i}.from = &s{i}\n            m{i}.to = &s{i + 1}\n        end\n" for i in range(KINDS))
    failures = []
    for home, want in (("k", "ACCEPTED"), ("a", "REJECTED")):
        path = os.path.join(tmp, f"many_cleanups_{home}.blz")
        with open(path, "w") as fh:
            fh.write("struct Node\n    v: i64\nend\n\nstruct Slot\n    at: *Node\nend\n\n" + types
                     + "fn main()\n    mut k = Arena.new(1024)\n    mut a = Arena.new(1024)\n"
                     + f"    mut s0: Slot = Slot {{ at: Node.alloc(&{home}) }}\n" + slots
                     + "    for q in 0 .. 2\n" + turns + f"    end\n    a.reset()\n    println(s{KINDS}.at.v)\n    a.destroy()\n    k.destroy()\nend\n")
        r, took = timed([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1"), CLEANUPS_MB)
        m = re.search(r"^LCMODEL verdict (\S+)", r[1] if r else "", re.M)
        if not m or m.group(1) != want:
            failures.append(f"a function of {KINDS} kinds of cleanup, in {CLEANUPS_MB} MB: {m.group(1) if m else 'no verdict'}, not {want}")
        elif took > CLEANUPS_S:
            failures.append(f"a function of {KINDS} kinds of cleanup: judged in {took:.1f} s of CPU, at most {CLEANUPS_S}: their order is joined a pair at a time")
        else:
            print(f"lc model check: a function of {KINDS} kinds of cleanup is {want} in {took:.1f} s of CPU, at most {CLEANUPS_S}, in {CLEANUPS_MB} MB")
    # One more than a state keeps in order (LCM_REGS): not judged, never accepted.
    path = os.path.join(tmp, "too_many_cleanups.blz")
    with open(path, "w") as fh:
        fh.write("".join(f"@derive(Destroy)\nstruct T{i}\n    n: i64\nend\n\nfn T{i}_destroy(self: *T{i})\n    self.n = 1\nend\n\n" for i in range(ORDERED + 1))
                 + "fn main()\n    mut a = Arena.new(1024)\n" + "".join(f"    T{i}.allocTracked(&a)\n" for i in range(ORDERED + 1)) + "    a.destroy()\nend\n")
    r = run([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1"))
    if not r or "LCMODEL not-judged\tmain\tregisters more cleanups at once than the checker can order" not in r[1]:
        failures.append(f"a function of {ORDERED + 1} kinds of cleanup is past what a state orders, and is not said to be not judged")
    return failures


def many_kept(compiler, tmp):
    """Whether a function whose C keeps KEPT of its parameters ends in bounds, and is not said to be accepted: the failures."""
    path = os.path.join(tmp, "many_kept.blz")
    with open(path, "w") as fh:
        fh.write("struct Slot\n    at: *Slot\n    s: string\nend\n\n"
                 "@extern(header: \"<stdlib.h>\", symbol: \"lcm_keep\")\n@writes(none) @keeps(p) @frees(none)\nfn keep(p: *Slot) performs unsafe\nend\n\n"
                 "@extern(header: \"<stdlib.h>\", symbol: \"lcm_tick\")\n@frees(none)\nfn tick() performs unsafe\nend\n\n"
                 "fn host(" + ", ".join(f"p{i}: *Slot" for i in range(KEPT)) + ") performs unsafe\n"
                 + "".join(f"    keep(p{i})\n" for i in range(KEPT)) + "    tick()\nend\n\n"
                 "fn main() performs unsafe\n    mut a = Arena.new(1024)\n    host(" + ", ".join(["Slot.alloc(&a)"] * KEPT) + ")\n    a.destroy()\nend\n")
    r, took = timed([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1"), CLEANUPS_MB)
    if not r or "LCMODEL not-judged\thost\tcalls C that may store in more memory it holds than the checker follows" not in r[1]:
        return [f"a function whose C keeps {KEPT} parameters is past what a call of C is followed in, and is not said to be not judged in {CLEANUPS_MB} MB"]
    if took > KEPT_S:
        return [f"a function whose C keeps {KEPT} parameters: ended in {took:.1f} s of CPU, at most {KEPT_S}"]
    print(f"lc model check: a function whose C keeps {KEPT} parameters is not judged, in {took:.1f} s of CPU, at most {KEPT_S}, in {CLEANUPS_MB} MB")
    return []


def costly_frees(compiler, tmp):
    """Whether the frees whose cleanups or reads once cost a power of their number stay in bounds: the failures."""
    n = SHAPES
    node = "struct Node\n    v: i64\nend\n\nstruct Slot\n    at: *Node\nend\n\n"
    arenas = "    mut k = Arena.new(1024)\n    mut a = Arena.new(1024)\n"
    ends = "    a.destroy()\n    k.destroy()\nend\n"

    def kind(i, body):
        return f"@derive(Destroy)\nstruct T{i}\n    ar: *Arena\n    n: i64\nend\n\nfn T{i}_destroy(self: *T{i})\n{body}end\n\n"

    def on(i, v, pad="    "):
        return f"{pad}mut {v}: *T{i} = T{i}.allocTracked(&a)\n{pad}{v}.ar = &a\n"

    chain = kind(0, "    self.n = 1\n") + "".join(
        kind(i, f"    mut x: *T{i - 1} = T{i - 1}.allocTracked(self.ar)\n    x.ar = self.ar\n") for i in range(1, n))
    alone = kind(n, "    self.n = 1\n")
    flat = "".join(kind(i, "    self.n = 1\n") for i in range(n))
    half = n // 2
    hand = "".join(f"@derive(Destroy)\nstruct H{i}\n    from: *Slot\n    to: *Slot\nend\n\nfn H{i}_destroy(self: *H{i})\n    self.to.at = self.from.at\nend\n\n" for i in range(HANDS))
    shapes = {
        "each cleanup registers the next": (
            node + chain + "fn main()\n" + arenas + on(n - 1, "x") + ends, "ACCEPTED", ""),
        "each is registered before a call that may free": (
            node + flat + "fn rs(x: *Arena, z: i64)\n    if z == 1 x.reset() end\nend\n\nfn main()\n" + arenas + "    mut s: Slot = Slot { at: Node.alloc(&k) }\n"
            + "".join(on(i, f"x{i}") + "    rs(&a, s.at.v)\n" for i in range(n)) + ends, "ACCEPTED", ""),
        "each cleanup registers the next, in an order not known": (
            node + chain + alone + "fn main()\n" + arenas + "    mut s: Slot = Slot { at: Node.alloc(&k) }\n    if s.at.v == 0\n"
            + on(n - 1, "x", "        ") + on(n, "y", "        ") + "    else\n" + on(n, "u", "        ") + on(n - 1, "w", "        ") + "    end\n" + ends,
            "NOT-JUDGED", "main\tfrees an arena that runs more cleanups than the checker follows"),
        "each hands on what the last one handed it, in an order not known": (
            node + hand + "fn go(a: *Arena, b: *Arena)\n    a.reset()\n    b.reset()\nend\n\nfn main()\n" + arenas + "    mut b = Arena.new(1024)\n"
            + "".join(f"    mut s{i}: Slot = Slot {{ at: Node.alloc(&k) }}\n" for i in range(HANDS + 1))
            + "".join(f"    mut h{i}: *H{i} = H{i}.allocTracked(&a)\n    h{i}.from = &s{i}\n    h{i}.to = &s{i + 1}\n" for i in range(HANDS))
            + f"    go(&a, &b)\n    println(s{HANDS}.at.v)\n    b.destroy()\n" + ends, "ACCEPTED", ""),
        "a body that never returns reads each parameter after a free": (
            node + "fn go(a: *Arena, " + ", ".join(f"p{i}: *Slot" for i in range(half)) + ")\n"
            + "".join(f"    p{i}.at = Node.alloc(a)\n" for i in range(half)) + "    a.reset()\n" + "".join(f"    println(p{i}.at.v)\n" for i in range(half))
            + "    loop\n        exit(0)\n    end\nend\n\nfn main()\n" + arenas
            + "".join(f"    mut s{i}: Slot = Slot {{ at: Node.alloc(&k) }}\n" for i in range(half))
            + "    go(&a, " + ", ".join(f"&s{i}" for i in range(half)) + ")\nend\n",
            "REJECTED", "go\tmakes more reads after a free than the checker keeps"),
    }
    failures = []
    for what, (text, want, why) in shapes.items():
        path = os.path.join(tmp, "costly_frees.blz")
        with open(path, "w") as fh:
            fh.write(text)
        r, took = timed([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1"), COSTLY_MB)
        m = re.search(r"^LCMODEL verdict (\S+)", r[1] if r else "", re.M)
        if not m or m.group(1) != want:
            failures.append(f"{what}, {n} cleanups in {COSTLY_MB} MB: {m.group(1) if m else 'no verdict'}, not {want}")
        elif why and f"LCMODEL not-judged\t{why}" not in r[1]:
            failures.append(f"{what}: past what the model goes over, and is not said to be not judged")
        elif took > (most := COSTLY_S * (1 if want == "ACCEPTED" else 2)):    # (A refused program is walked again, to say why.)
            failures.append(f"{what}: judged in {took:.1f} s of CPU, at most {most}")
        else:
            print(f"lc model check: {what}: {want} in {took:.1f} s of CPU, at most {most}, in {COSTLY_MB} MB")
    return failures


def kept_reasons(compiler, tmp):
    """Why a body is not judged is what the last pass to give a reason gave, whether the walk made that pass or left it
    out as its block's last one again (Lcm_body): the failures."""
    # The new object's first arena is judged (#1457); the second, written over it, gives the reason.
    head = ("struct Own\n    a: Arena\nend\n\nfn main()\n    mut k = Arena.new(1024)\n    mut own: *Own = Own.alloc(&k)\n"
            "    own.a = Arena.new(1024)\n    own.a = Arena.new(1024)\n")
    loop = "    mut y: Vec<i64> = Vec.new(&own.a, 1)\n    for i in 0 .. 5\n        y.push(7)\n    end\n"
    tail = "    println(y[0])\n    own.a.destroy()\n    k.destroy()\nend\n"
    shapes = {
        # The blocks of the loop are passed after the one that writes the arena, and give no reason.
        "a reason, then blocks that give none": (head + loop + tail, "writes a value that holds an Arena over memory that may hold another"),
        # The block after the loop gives the last reason, and its last pass is left out while the first block's is made;
        # the blocks after it give none, and are not the return block (which is always passed).
        "a reason, then another in a block whose last pass is left out": (
            head + loop + "    mut cp: Own = *own\n"
            + "    if y.length > 3\n        println(y.length)\n    end\n" + tail,
            "copies a value that holds an Arena by value"),
    }
    failures = []
    for what, (text, why) in shapes.items():
        path = os.path.join(tmp, "kept_reason.blz")
        with open(path, "w") as fh:
            fh.write(text)
        r = run([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1"))
        # (Said once more where the walk that tells the author why comes after.)
        said = list(dict.fromkeys(re.findall(r"^LCMODEL not-judged\tmain\t(.*)$", r[1] if r else "", re.M)))
        left = re.search(r"^LCMODEL verdict .*\bpasses_same=(\d+)", r[1] if r else "", re.M)
        if said != [why]:
            failures.append(f"{what}: main is not judged because {said}, not because it {why}")
        elif not left or int(left.group(1)) == 0:
            failures.append(f"{what}: the walk left no pass out, so the case asks nothing")
        else:
            print(f"lc model check: {what}: main is not judged because it {why}, {left.group(1)} passes left out")
    return failures


# Its loop makes more of what the blocks share, so blocks are passed again, and some of those passes are left out.
TWO_WAYS_OUT = """struct Text
    s: string
    next: *Text
end
// Two ways out that leave different things behind; the loop makes more of what its blocks share, so they are passed again.
fn Text_fill(t: *Text, a: *Arena, n: i64) -> i64
    mut last: *Text = null
    for i in 0 .. n
        const x: *Text = Text.alloc(a)
        x.s = String.fromInt(a, i)
        x.next = last
        last = x
        if i > 5
            t.next = x
            return i
        end
    end
    t.next = null
    t.s = "none"
    return 0
end
fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut t = Text { s: "", next: null }
    println(t.fill(&a, 3))
    println(t.s)
end
"""


# One way out alone reaches the object, and both have freed an arena since it was made: what the other way brings to the exit state
# has to be the same the second time, whatever is there by then.
RETURN_BLOCK = """struct Node
    n: i64
    at: *i64
end
// `x` is handed back by one way out alone. Both have freed `s` since `x` was made; the other one has ended the scope of a
// local whose address was kept, too.
fn pick(a: *Arena, n: i64) -> *Node
    const x: *Node = Node.alloc(a)
    mut s = Arena.new(4096)
    const y: *Node = Node.alloc(&s)
    y.n = n
    if n > 3
        const h: *Node = Node.alloc(a)
        mut o: i64 = 1
        if n > 5
            mut v: i64 = n
            h.at = &v
            println(raw(h.at[0]))
            h.at = &o
        end
        println(raw(h.at[0]))
        s.destroy()
        println(x.n)
        return null
    end
    s.destroy()
    return x
end
fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    const p: *Node = pick(&a, 3)
    println(p.n)
end
"""


# Programs of tools/ whose return blocks bring the exit state something of their own. Beside each, parts of the state (LcmSt) that
# it tells: where the walk's join into the exit state loses that part alone, a pass left out of the program differs.
EXIT_CASES = (
    "lc_model_safe/serving_loop_callee_reads_both_s",  # gk/gp, zk, dl, mf, er
    "lc_model_unsafe/every_element_a_block_of_the_loop_ends",  # ek/es/lk/lp, dr, destroyed, fk/fv/mk/fe
    "lc_model_safe/error_dest_destroyed_before_s",  # em
    "lc_model_safe/recursion_registers_on_either_arena",  # rg, ro
    "lc_model_unsafe/exit_keeps_frame_task_and_channel_u",  # stale
    "lc_model_unsafe/ambient_end_test_fails_u",  # xk
    "lc_model_safe/tasks_yield_in_a_recursion_s",  # tk/tm/tp
    "lc_model_unsafe/error_left_test_row_arena_u",  # dg
    "lc_model_unsafe/flat_type_c_moves_pointer_member",  # ck
    "lc_model_unsafe/may_run_ensure_on_error",  # ef
    "lc_model_safe/every_element_task_ended_before",  # md
)


def exit_joins(compiler, tmp):
    """A return block's pass joins its state into the exit state (Lcm_exit), and the walk leaves that pass out as any other's: the
    same state joined again changes nothing. BLITZ_LC_MODEL_CHECK=1 makes each pass that was left out and compares the exit state
    too (Lcm_same_pass). Of each program here some pass is left out, and none may differ. With
    BLITZ_LC_MODEL_SELFTEST=leaving only the check's own pass joins into an exit state that is there: the check has to tell."""
    bad, made_all = [], 0
    shapes = []
    for name, text in (("two ways out of a loop", TWO_WAYS_OUT), ("two ways out, one of which reaches the object", RETURN_BLOCK)):
        path = os.path.join(tmp, f"exit_joins_{len(shapes)}.blz")
        with open(path, "w") as fh:
            fh.write(text)
        shapes.append((name, path, ("ACCEPTED",)))
    shapes += [(case, os.path.join(TOOLS, case + ".blz"), ("ACCEPTED",) if case.startswith("lc_model_safe/") else ("REJECTED", "NOT-JUDGED")) for case in EXIT_CASES]
    for name, path, want in shapes:
        for fault in ("", "leaving"):
            r = run([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_CHECK="1", BLITZ_LC_MODEL_SELFTEST=fault))
            v = re.search(r"^LCMODEL verdict (\S+)", r[1] if r else "", re.M)
            m = re.search(r" passes left out: made=(\d+) differ=(\d+) ", r[1] if r else "")
            got, made, differ = v[1] if v else "NO-VERDICT", int(m[1]) if m else 0, int(m[2]) if m else 0
            if fault and not differ:
                bad.append(f"self-test: {name}: with BLITZ_LC_MODEL_SELFTEST=leaving none of the {made} passes left out differs, so the check doesn't see the exit state")
            if not fault:
                made_all += made
                if got not in want or not made or differ:
                    bad.append(f"{name}: {got}, {made} passes left out, of which {differ} differ: {' or '.join(want)}, some and none are wanted")
    if not bad:
        print(f"lc model check: {len(shapes)} programs whose return blocks are left out: {made_all} passes made all the same, none differs; a changed exit state (BLITZ_LC_MODEL_SELFTEST=leaving) is told in each")
    return bad


def generic_readings(compiler, tmp):
    """Which body a generic function is read as (Vir_run): each instance the typechecker walked, under the instance's
    name; its template as written where the program writes it and nothing instantiates it, and whatever that body calls
    by its template; and no body at all for a standard-library template neither reaches: the failures."""
    late = ("generic fn late<T>(x: *T) -> *T\n    mut w = Arena.new(64)\n    const s: string = \"ab\".concat(&w, \"cd\")\n"
            "    w.destroy()\n    println(s)\n    return x\nend\n")
    tags = ("struct A\n    n: i64\nend\nstruct B\n    n: i64\nend\nfn A_tag(self: *A) -> i64\n    return 1\nend\n"
            "fn B_tag(self: *B) -> i64\n    return 2\nend\ngeneric fn tag<T>(x: *T) -> i64\n    return x.tag()\nend\n"
            "generic fn outer<T>(x: *T) -> i64\n    return tag<T>(x)\nend\n"
            "fn main()\n    mut a = A { n: 1 }\n    mut b = B { n: 2 }\n    println(tag<A>(&a) + tag<B>(&b))\nend\n")
    # (what, program, the lines that must be printed, the lines that must not)
    shapes = [
        ("a generic the program writes and nothing instantiates is read as written",
         late + "fn main()\n    println(1)\nend\n", [r"^LCMODEL L015\tlate\tline 5$"], [r"^LCMODEL cost\tVec_push\t"]),
        ("an instantiated generic is read as its instance, and not as written",
         late + "fn main()\n    mut n: i64 = 3\n    println(*late<i64>(&n))\nend\n",
         [r"^LCMODEL L015\tlate<i64>\tline 5$", r"^LCMODEL cost\tlate<i64>\t"], [r"^LCMODEL L015\tlate\t", r"^LCMODEL cost\tlate\t"]),
        ("a standard-library template is read as written where a generic read as written calls it",
         "generic fn put<T>(v: *Vec<T>, x: T)\n    v.push(x)\nend\nfn main()\n    println(1)\nend\n",
         [r"^LCMODEL cost\tput\t", r"^LCMODEL cost\tVec_push\t"], [r"^LCMODEL not-judged\tput\t"]),
        ("a template read as written whose call names one callee per instance is not judged",
         tags, [r"^LCMODEL not-judged\ttag\tcalls an unresolved callee$", r"^LCMODEL not-judged\touter\truns a body that is not judged$",
                r"^LCMODEL cost\ttag<A>\t", r"^LCMODEL cost\ttag<B>\t"], [r"^LCMODEL not-judged\ttag<"]),
        # The receiver form is the prefix call it names, so the model reads the instance `R` is bound in, and `main` with it.
        ("a receiver call that takes a closure is read as the instance it names",
         "generic struct Bx<T>\n    v: T\nend\ngeneric fn Bx_fold<T, R>(b: *Bx<T>, f: fn(*T) -> R) -> R\n    return f(&b.v)\nend\n"
         "fn main()\n    mut b = Bx<i64> { v: 3 }\n    b.fold(fn(m: *i64) -> i64\n        return *m\n    end)\nend\n",
         [r"^LCMODEL cost\tBx_fold<i64, i64>\t", r"^LCMODEL cost\tmain\t"], [r"^LCMODEL cost\tBx_fold\t", r"^LCMODEL not-judged\tmain\t"]),
        # The piped value's slot is recorded once for every instance: slot 0 of `both` in `send<A, B>`, slot 1 in
        # `send<B, A>` (the checker refuses the pipeline afterwards, L015).
        ("a pipeline whose instances fill different slots is not read with one instance's slot",
         "struct A\n    ar: *Arena\nend\nstruct B\n    n: i64\nend\nfn both(a: *A, b: *B) -> i64\n    a.ar.reset()\n    return b.n\nend\n"
         "generic fn send<T, U>(x: *T, y: *U) -> i64\n    return x |> both(y)\nend\n"
         "fn main()\n    mut w = Arena.new(64)\n    mut a = A { ar: &w }\n    mut b = B { n: 2 }\n    println(send<A, B>(&a, &b))\n"
         "    println(send<B, A>(&b, &a))\n    w.destroy()\nend\n",
         [r"^LCMODEL not-judged\tsend<A, B>\thas a statement that the checker doesn't support$", r"^LCMODEL not-judged\tsend<B, A>\thas a statement that the checker doesn't support$"], []),
        # A generic struct's checker is lowered per instance of the struct; a template nothing instantiates names
        # none, and runs the checker as written (Vir_template_checkers).
        ("a template read as written checks a generic struct as written",
         "struct Hold\n    ar: *Arena\nend\ngeneric struct Bx<T>\n    v: T\n    n: i64\n    h: *Hold\n    invariant n == 0 or chk(h)\nend\n"
         "fn chk(h: *Hold) -> bool\n    h.ar.reset()\n    return true\nend\ngeneric fn setn<T>(o: *Bx<T>)\n    o.n = 1\nend\n"
         "fn main()\n    println(1)\nend\n",
         [r"^LCMODEL cost\tsetn\t", r"^LCMODEL cost\tBx__check_invariants\t"], [r"^LCMODEL not-judged\tsetn\t"]),
        # A closure in an invariant that names a field: the checker's copy of the predicate rewrites no name in the
        # closure's body, so `p` is bound to nothing there (gcc refuses the program afterwards, #1575).
        ("a body that reads a name no frame declares is not judged",
         "fn ck2(a: *Arena) -> bool\n    a.reset()\n    return true\nend\nfn apx(f: fn(i64) -> bool) -> bool\n    return f(1)\nend\n"
         "struct D\n    n: i64\n    p: *Arena\n    invariant n == 0 or apx(fn(q: i64) -> bool return ck2(p) end)\nend\n"
         "fn main()\n    mut w = Arena.new(64)\n    mut d = D { n: 0, p: &w }\n    d.n = 1\n    w.destroy()\nend\n",
         [r"^LCMODEL not-judged\tmain\truns a body that is not judged$"], []),
        # A write to `o.v.n` checks `o.v` and then `o`: two instances of one generic struct's checker at one statement,
        # each lowered as a call of its own instance's body. Read off the lowered form: a callee's read of one of two
        # `*Hold` under `o` is taken as either (#1564), so no verdict tells one call from two.
        ("a write that checks two instances of one generic struct runs both checkers, the inner first",
         "struct Hold\n    ar: *Arena\nend\ngeneric struct Bx<T>\n    v: T\n    n: i64\n    h: *Hold\n    invariant n == 0 or chk(h)\nend\n"
         "fn chk(h: *Hold) -> bool\n    h.ar.reset()\n    return true\nend\nfn twice(o: *Bx<Bx<i64>>)\n    o.v.n = 1\nend\n"
         "fn main()\n    mut i = Arena.new(64)\n    mut a = Hold { ar: &i }\n"
         "    mut o = Bx<Bx<i64>> { v: Bx<i64> { v: 0, n: 0, h: &a }, n: 0, h: &a }\n    twice(&o)\n    i.destroy()\nend\n",
         [r"call Bx<i64>__check_invariants\(&\(\*%arg1:o#1\)\.v\) \[emitted\]  ; L15\n\s+%t\d+ = call Bx<Bx<i64>>__check_invariants\(%arg1:o#1\) \[emitted\]  ; L15$"],
         []),
        # The copy an intrinsic makes has its operand's type, in each instance: what the copy shares is read from that
        # type. Read off the lowered form's own record of the locals (BLITZ_VIR_DUMP): a channel's payload holds no
        # pointer (L007), so no verdict tells a copy of unknown type from a `string`'s; a container's clone does.
        ("the copy an intrinsic makes has its operand's type in each instance",
         "import \"std/concurrency.blz\"\nfn main()\n    mut a = Arena.new(4096)\n    mut ch: Channel<string> = Channel.new(&a, 2)\n"
         "    ch.send(\"ab\".concat(&a, \"cd\"))?\n    const r: string = ch.recv(&a)?\n    println(r)\n    a.destroy()\nend\n",
         [rf"^vir body Channel_{op}<string> .*\n(  local .*\n)*  local %t\d+: string\n  local %b\d+:copy#\d+: string$" for op in ("send", "recv")],
         [r"^vir body Channel_(send|recv)<string> .*\n(  local .*\n)*  local %t\d+: \?\n  local %b\d+:copy#\d+: string$"]),
    ]
    failures = []
    for what, text, must, must_not in shapes:
        path = os.path.join(tmp, "generic_reading.blz")
        with open(path, "w") as fh:
            fh.write(text)
        r = run([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_COST="1", BLITZ_VIR="addr", BLITZ_VIR_DUMP=":twice,:Channel_send<,:Channel_recv<"))
        out = r[1] if r else ""
        missing = [m for m in must if not re.search(m, out, re.M)]
        there = [m for m in must_not if re.search(m, out, re.M)]
        if not re.search(r"^LCMODEL verdict ", out, re.M):
            failures.append(f"{what}: the model printed no verdict")
        elif missing or there:
            failures.append(f"{what}: not printed {missing}, printed {there}")
        else:
            print(f"lc model check: {what}")
    return failures


def why_failures(stderr, what):
    """Each L015 the model reports with no reason, or with none at all: a report
    that names no rule tells neither the author nor a measurement which one fired
    (Lcm_report takes the rule from every caller; this holds it to that)."""
    said = {(b, n): w for b, n, w in re.findall(r"^LCMODEL why\t([^\t]*)\tline (\d+)\t(.*)$", stderr, re.M)}
    return [f"{what}: the L015 in {b} at line {n} has no reason (BLITZ_LC_MODEL_WHY=1)"
            for b, n in re.findall(r"^LCMODEL L015\t([^\t]*)\tline (\d+)$", stderr, re.M) if not said.get((b, n), "").strip()]


# How many programs were judged both ways (asked_for): one no run compares was not asked.
ASKED = []


def model_lines(stderr):
    """What the model says of each body: its lines, and why it is not judged."""
    return sorted(set(re.findall(r"^LCMODEL (?:L015|not-judged)\t.*$|^LCMODEL verdict \S+", stderr, re.M)))


def passing_order(what):
    """Which of the orders that say nothing of the graph a program's blocks are passed in: one for each program, the same each time."""
    return str(zlib.crc32(what.encode()) % 1000 + 1)


def asked_for(stderr, always, what):
    """A finer reading, and a split, is made only where a finding hangs on it (Lcm_refine):
    what is said of every body must be what is said where each is made, asked for or not. That run of a
    program passes the blocks of each body in an order that says nothing of its graph (passing_order): what is
    found may not hang on the order either."""
    ASKED.append(what)
    if always is None:
        CHECK_BAD.append(f"{what}: with every reading made (BLITZ_LC_MODEL_ALWAYS=1) it does not end in time, so what the ones asked for find was not compared")
        return
    here, there = model_lines(stderr), model_lines(always)
    # (Of a body that isn't judged either way, the lines are what was found until the walk gave up, and the reason is one of
    # those there were.)
    left = [set(re.findall(r"^LCMODEL not-judged\t([^\t]+)", "\n".join(x), re.M)) for x in (here, there)]
    here, there = ([x for x in lines if not (x.startswith("LCMODEL L015\t") and x.split("\t")[1] in left[0] & left[1])] for lines in (here, there))
    here, there = ([re.sub(r"^(LCMODEL not-judged\t[^\t]+).*", r"\1", x) for x in lines] for lines in (here, there))
    if here != there:
        odd = [f"only as asked for: {x}" for x in here if x not in there] + [f"only with every reading made: {x}" for x in there if x not in here]
        order = "" if what == "src/main.blz" else f" and the blocks passed in another order (BLITZ_LC_MODEL_ORDER={passing_order(what)})"
        CHECK_BAD.append(f"{what}: {len(odd)} lines of the model are not those it has with every reading made (BLITZ_LC_MODEL_ALWAYS=1){order}, the first: {odd[0]}")


def model_verdict(path, compiler, cwd=REPO):
    r = run([compiler, path, "/dev/null"], cwd, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_CHECK="1", BLITZ_LC_MODEL_WHY="1"))
    if r is None:
        return "TIMEOUT"
    # A block written out for the run is named by its file, which carries the block's name.
    inside = os.path.abspath(path).startswith(REPO + os.sep)
    named = os.path.relpath(path, REPO) if inside else os.path.basename(path)
    check_counts(r[1], named)
    CHECK_BAD.extend(why_failures(r[1], named))
    always = run([compiler, path, "/dev/null"], cwd, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_ALWAYS="1", BLITZ_LC_MODEL_ORDER=passing_order(named)))
    asked_for(r[1], always and always[1], named)
    m = re.search(r"^LCMODEL verdict (ACCEPTED|REJECTED|NOT-JUDGED)\b", r[1], re.M)
    return m.group(1) if m else "NO-VERDICT"


def installed(entry, tmp):
    """A project entry of rosetta/, installed into a scratch directory."""
    w = os.path.join(tmp, "proj_" + os.path.basename(entry))
    if os.path.isdir(os.path.join(w, "proj")):
        return os.path.join(w, "proj")
    os.makedirs(w, exist_ok=True)
    r = subprocess.run(["bash", "-c", '. "$1/tools/rosetta_project.sh"; rosetta_project "$2" "$3" "$1"', "_", REPO, entry, w],
                       capture_output=True, text=True, timeout=LIMIT)
    return os.path.join(w, "proj") if r.returncode == 0 else None


def case_program(case, tmp):
    """(the program's path, the directory it is compiled from), or None for a
    project entry that does not install."""
    cwd = REPO
    if " :: " in case:
        tf, name = case.split(" :: ", 1)
        path = os.path.join(tmp, re.sub(r"[^A-Za-z0-9]", "_", case)[-80:] + hashlib.sha1(case.encode()).hexdigest()[:8] + ".blz")
        with open(path, "w") as fh:
            fh.write(test_blocks(os.path.join(TOOLS, tf))[name])
    else:
        path = os.path.normpath(os.path.join(TOOLS, case))
        if os.path.exists(os.path.join(os.path.dirname(path), "blitz.toml")):
            cwd = installed(os.path.dirname(path), tmp)
            if cwd is None:
                return None
            path = os.path.join(cwd, os.path.basename(path))
    return path, cwd


def judge_case(case, compiler, tmp):
    """The model's verdict of a case."""
    at = case_program(case, tmp)
    return "NO-VERDICT" if at is None else model_verdict(at[0], compiler, at[1])


def ran(path, cwd, compiler, tmp):
    """What one run of the program shows, built with the lifetime family ablated
    and under AddressSanitizer: ("UNSAFE", the read of freed memory),
    ("SAFE", how it ended) or ("NO-RUN", why there is no run)."""
    import l015_soundness as sound
    with tempfile.TemporaryDirectory(dir=tmp) as work:
        return ran_in(path, cwd, compiler, work, sound, os.path.join(tmp, "headers"))


def turned_off(names):
    """BLITZ_ABLATE for @names, each a code of src/diag_codes.blz. With `quiet` first the compiler says nothing of its switch, nor
    of a name that is no code, which turns nothing off: the program is then refused, not built, and no run shows anything."""
    with open(os.path.join(REPO, "src", "diag_codes.blz"), encoding="utf-8") as fh:
        codes = set(re.findall(r'"([A-Z][A-Z0-9_]*(?:-[A-Z]+)?)"', fh.read()))
    none = [n for n in names.split(",") if n not in codes]
    if none or not codes:
        fail(f"BLITZ_ABLATE names what is no code of src/diag_codes.blz ({', '.join(none)}): it would turn nothing off")
    return "quiet," + names


def ran_in(path, cwd, compiler, work, sound, headers):
    out_c = os.path.join(work, "p.c")
    env = dict(clean_env(), BLITZ_ABLATE=turned_off(sound.ABLATE))
    r = run([compiler, "run", path, out_c], cwd, env)
    if r is None or not os.path.exists(out_c):
        why = "it did not answer" if r is None else ([l for l in (r[0] + r[1]).strip().splitlines() if not l.startswith("note: switch: ")] or ["no output"])[0][:160]
        return "NO-RUN", f"the ablated build does not compile: {why}"
    exes, why = asan_truth.build(out_c, os.path.join(work, "p"), includes=(os.path.join(REPO, "lib"), os.path.dirname(path)), headers=headers)
    if exes is None:
        return "NO-RUN", why[:160]
    # A rosetta entry runs where tools/rosetta.sh runs it: in a copy of its own
    # directory, beside its input.
    rundir = work
    if os.path.basename(path) == "main.blz":
        rundir = os.path.join(work, "run")
        shutil.copytree(os.path.dirname(path), rundir)
    kind, (cc, rc, out, err), runs = asan_truth.judge(exes, lambda r: bool(sound.READS_FREED_RE.search(r[3] + "\n" + r[2])),
                                                   lambda r: r[1] is not None, rundir, RUN_LIMIT, c_file=out_c)
    if kind == "report":
        said = err + "\n" + out
        return "UNSAFE", f"{cc}: " + said[sound.READS_FREED_RE.search(said).start():].splitlines()[0][:160]
    if kind == "other":
        return "NO-RUN", f"{cc}: it did not end in {RUN_LIMIT} s"
    unseen = asan_truth.never_ran(runs) if asan_truth.starts_task(out_c) else None
    return ("NO-RUN", unseen) if unseen else ("SAFE", f"ran to exit {rc}")


def truth_failures(case, label, run_result):
    """Why a program's label is not its truth: a SAFE label is a run that reads no freed memory."""
    kind, what = run_result
    if label != "SAFE" or kind == "SAFE":
        return []
    return [f"{case}: labelled SAFE, but its run reads freed memory: {what}" if kind == "UNSAFE" else f"{case}: labelled SAFE, and no run backs it: {what}"]


def pin_failures(counts, path=PINS):
    """Each source, counted or pinned, whose programs are not the number its line of @path
    says; a file with a line that is not `N source`, or two of one source, says none."""
    name = os.path.relpath(path, REPO)
    with open(path) as fh:
        lines = [l.split() for l in fh]
    pins = {l[1]: int(l[0]) for l in lines if len(l) == 2 and l[0].isdigit()}
    if len(pins) != len(lines):
        return [f"{name} is not one line `N source` for each source"]
    return [f"{k}: {counts.get(k, 0)} programs, " + (f"pinned at {pins[k]}: a case went or came — its line of {name} says the count it is" if k in pins else f"and {name} has no line for it")
            for k in sorted({*counts, *pins}) if counts.get(k, 0) != pins.get(k)]


def differs(mod, truth):
    return mod != WANT[truth]


def unsafe_accepted(mod, truth):
    """The one difference no row can list."""
    return mod == "ACCEPTED" and truth == "UNSAFE"


def read_known(path, what):
    """{program: the row's other columns}; a malformed or repeated row fails."""
    rows = {}
    fields, truth = COLUMNS[what]
    for i, l in enumerate(open(path), 1):
        if l.startswith("#") or not l.strip():
            continue
        p = l.rstrip("\n").split("\t")
        key = os.path.normpath(p[0])
        if len(p) != fields or not re.match(r"^#\d+( #\d+)*$", p[-1]):
            fail(f"{os.path.relpath(path, REPO)}:{i}: malformed row ({fields} columns, the last the open issues): {l.rstrip()}")
        if unsafe_accepted(p[1], p[truth]):
            fail(f"{os.path.relpath(path, REPO)}:{i}: no row can list an UNSAFE program the model ACCEPTS: {l.rstrip()}")
        if key in rows:
            fail(f"{os.path.relpath(path, REPO)}:{i}: listed twice: {p[0]}")
        rows[key] = p[1:]
    return rows


def unowned(known, path):
    """The failures of the rows of the list at @path whose issue is not open: a program the model judges wrongly, and
    nobody's (tools/l015_soundness.py asks). Each issue a row names is asked for: they close it together."""
    name = os.path.relpath(path, REPO)
    return l015_soundness.unowned([(f"{name}: {prog}", int(n), f"the row still excuses the program: the model says {row[0]}, the truth is {row[1]}")
                                   for prog, row in known.items() for n in re.findall(r"#(\d+)", row[-1])], f"{name}'s rows")[0]


def compare(results, known, what):
    """The failures: [(program, model, truth)] against the known rows {program: [model, truth, …]}."""
    bad, left = [], dict(known)
    for prog, mod, truth in results:
        row = left.pop(os.path.normpath(prog), None)
        if mod in NONE:
            bad.append(f"{prog}: no verdict ({mod}): the compiler did not answer, which is no agreement")
        elif unsafe_accepted(mod, truth):
            bad.append(f"{prog}: the model ACCEPTS an UNSAFE program{' (no row can list that)' if row else ''}")
        elif not differs(mod, truth):
            if row:
                bad.append(f"{prog}: the model now agrees ({mod}, {truth}); take its row off")
        elif row is None:
            bad.append(f"{prog}: the model says {mod}, the truth is {truth}, and no row lists it")
        elif row[:2] != [mod, truth]:
            bad.append(f"{prog}: listed as {' / '.join(row[:2])}, now {mod} / {truth}")
    bad += [f"{k}: listed, but no program of the {what} is it" for k in left]
    return bad


def report(results, known, what, t0, extra=()):
    bad = list(extra) + sorted(set(CHECK_BAD)) + compare(results, known, what)
    for b in bad:
        print(f"✗ {b}")
    mute = [r for r in results if r[1] in NONE]
    diff = [r for r in results if r[1] not in NONE and differs(r[1], r[2])]
    unsafe = [r for r in diff if unsafe_accepted(r[1], r[2])]
    nj = [r for r in diff if r[1] == "NOT-JUDGED"]
    print(f"lc model {what}: {len(results)} programs, {len(results) - len(diff) - len(mute)} agree with their truth; {len(mute)} gave no verdict;"
          f" {len(diff)} differ: {len(unsafe)} unsafe accepted, {len(diff) - len(unsafe) - len(nj)} safe rejected, {len(nj)} not judged"
          f" — {len(bad)} failures ({time.time() - t0:.0f}s)")
    return 1 if bad else 0


def script(tmp, name, body):
    path = os.path.join(tmp, name)
    with open(path, "w") as fh:
        fh.write("#!/bin/sh\n" + body + "\n")
    os.chmod(path, 0o755)
    return path


# A line of std/ that declares a struct's member, and what makes a fresh allocation.
MEMBER = re.compile(r"^\s+(\w+)\s*:\s*(\*[^=/]*)\s*(=.*)?(//.*)?$")
FRESH = re.compile(r"^(?:__arena_(?:try_)?alloc\w*|arena(?:Try)?Alloc\w*|Arena_(?:tryA|a)llocBytes|(?:\w+\.)+(?:tryA|a)llocBytes)\(")


def local_values(lines, name):
    """What @lines set the local @name to, a set inside a one-line `if` included."""
    at = re.compile(rf"(?<![\w.&]){re.escape(name)}(?:: [^=]+)? = (.+?)(?= else | elif | end$|$)")
    return [m[1].strip() for x in lines for m in at.finditer(x)]


def std_buffers(texts):
    """What the model takes for granted of std/'s structs (src/lc_model.blz, "one
    object by two names"): a pointer member but an `*Arena` leads to an allocation
    made for it alone, so it is set to null, to a fresh allocation, or to a local
    that is only ever one of the two and that no other member is set to; and std/
    takes the address of no such member. @texts: file name to text. The failures, and how many such
    members it saw set."""
    buffers, bad, seen = set(), [], 0
    for text in texts.values():
        inside = False
        for line in text.split("\n"):
            if re.match(r"^(pub |opaque |generic )*struct \w+", line):
                inside = True
            elif line.startswith("end"):
                inside = False
            m = MEMBER.match(line) if inside else None
            if m and m[2].strip() != "*Arena":
                buffers.add(m[1])
    for name, text in sorted(texts.items()):
        lines = [re.sub(r"\s*//.*$", "", x) for x in text.split("\n")]
        begin, struct, used = 0, False, {}
        for i, line in enumerate(lines):
            if re.match(r"^(pub |generic )*(fn|struct|union) ", line):
                begin, used, struct = i, {}, " fn " not in " " + line
            if struct or re.match(r"^(pub |generic )*fn ", line):
                continue
            for m in re.finditer(r"&\w+(?:\.\w+)*\.(\w+)\b(?!\s*[.(\[])", line):
                if m[1] in buffers:
                    bad.append(f"std/{name}:{i + 1}: takes the address of member `{m[1]}`: {line.strip()}")
            sets = [(m[1], m[2]) for m in re.finditer(r"\.(\w+) = (.+)$", line)]
            sets += [(m[1], m[2]) for m in re.finditer(r"(?:^\s*|[{,]\s*)(\w+): ((?:[^,(){}]|\([^()]*\))+)", line)]
            for member, value in sets:
                value = value.strip()
                if member not in buffers or value == "null" or FRESH.match(value):
                    seen += member in buffers
                    continue
                seen += 1
                made = local_values(lines[begin:i], value) if re.fullmatch(r"\w+", value) else []
                if not made or not all(x == "null" or FRESH.match(x) for x in made):
                    bad.append(f"std/{name}:{i + 1}: sets member `{member}` to what is no fresh allocation: {line.strip()}")
                elif used.setdefault(value, member) != member:
                    bad.append(f"std/{name}:{i + 1}: sets members `{used[value]}` and `{member}` to one allocation")
    return bad, seen


def check_std_buffers():
    d = os.path.join(REPO, "std")
    texts = {f: open(os.path.join(d, f)).read() for f in sorted(os.listdir(d)) if f.endswith(".blz")}
    head = "struct Bag\n    data: *Item\n    more: *Item\n    name: string\nend\n\nfn Bag_set(b: *Bag, o: *Bag, p: *Item, arena: *Arena)\n    const fresh: *Item = arenaAllocTyped(arena, 4, Item)\n"
    for line, want in (("b.data = fresh", 0), ("b.data = null", 0), ("b.data = arenaAllocTyped(arena, 4, Item)", 0),
                       ("b.data = __arena_try_alloc_uncleared(arena, 4, Item)", 0), ("b.data = o.arena.allocBytes(4)", 0), ("b.data = arena.tryAllocBytes(4)", 0),
                       ("b.data = p", 1), ("b.data = o.data", 1), ("b.data = &p[0]", 1), ("b.data = fresh\n    b.more = fresh", 1),
                       ("const x: Bag = Bag { data: p, more: null, name: \"\" }", 1), ("keep(&b.data)", 1), ("keep(&b.name)", 0),
                       ("mut y: *Item = null\n    if c y = arenaAllocTyped(arena, 4, Item) end\n    b.data = y", 0),
                       ("mut y: *Item = null\n    if c y = p end\n    b.data = y", 1), ("mut y: *Item = null\n    b.data = y", 0),
                       ("mut y: *Item = arenaAllocTyped(arena, 4, Item)\n    if c y = p end\n    b.data = y", 1),
                       ("mut y: *Item = null\n    if c y = arenaAllocTyped(arena, 4, Item) else y = p end\n    b.data = y", 1)):
        got, _ = std_buffers({"probe.blz": f"{head}    {line}\nend\n"})
        if len(got) != want:
            fail(f"self-test: std_buffers finds {len(got)} failures, not {want}, in `{line}`: {got}")
    bad, seen = std_buffers(texts)
    if seen == 0:
        bad.append("std/: no pointer member of a struct is set anywhere: the check read nothing")
    if not bad:
        print(f"lc model check: std/ sets a pointer member of its structs to null or an allocation of its own, {seen} times, and takes the address of none")
    return bad


# What makes an `Arena*` a pointer to bytes in C, or a number to make one of: a cast, or a `void*` it is assigned to.
BYTES_OF = r"(?:\(\s*(?:const\s+)?(?:unsigned\s+|signed\s+)?(?:char|void|u?int8_t|u8)\s*\*\s*\)|\(\s*(?:u?intptr_t|u?int64_t|size_t|unsigned long)\s*\)|\bvoid\s*\*\s*\w+\s*=)\s*\(?\s*"

# The calls that are handed an Arena's address as a number, each with why no bytes come of it.
ARENA_NUMBERS = {"__blitz_dangle_handle": "the report of a dangling handle keeps the number to name it by, and hands nothing back"}


def arena_bytes(texts):
    """What the model takes for granted of the runtime's C (src/lc_model.blz, Lcm_place_val): no function of it hands back an
    Arena's own storage as bytes. One can have the address of an Arena from a parameter, a local or a member of type
    `Arena*`, and C makes it one of bytes by BYTES_OF alone. @texts: file name to text. The failures, and how many functions
    with an `Arena*` it read."""
    bad, read, used = [], 0, set()
    for name, text in sorted(texts.items()):
        text = re.sub(r"/\*.*?\*/", lambda m: "\n" * m[0].count("\n"), text, flags=re.S)
        lines = [re.sub(r"//.*$", "", x) for x in text.split("\n")]
        members = set(re.findall(r"^\s+Arena\s*\*\s*(\w+)\s*;", "\n".join(lines), re.M))
        names, start = set(), 0
        for i, line in enumerate(lines):
            if re.match(r"\S", line) and not line.startswith(("}", "#")):
                names, start = set(), i
            new = set(re.findall(r"\bArena\s*\*\s*(?:const\s+)?(\w+)", line))
            read += bool(new) and not names
            names |= new
            what = [re.escape(n) + r"\b(?!\s*(?:->|\[|\())" for n in sorted(names)] + [r"\w+(?:->|\.)" + re.escape(n) + r"\b(?!\s*(?:->|\[))" for n in sorted(members)]
            for f in ARENA_NUMBERS:
                if re.search(rf"\b{f}\(\(uintptr_t\)\w+,", line):
                    used.add(f)
                    line = line.replace(f + "((uintptr_t)", f + "(")
            if what and re.search(BYTES_OF + "(?:" + "|".join(what) + ")", line):
                bad.append(f"lib/{name}:{i + 1}: an `Arena*` is made a pointer to bytes, or a number: {line.strip()[:100]}")
    return bad, read, set(ARENA_NUMBERS) - used


def check_arena_bytes():
    d = os.path.join(REPO, "lib")
    texts = {f: open(os.path.join(d, f)).read() for f in sorted(os.listdir(d)) if f.endswith(".h")}
    head = "typedef struct Bag {\n    Arena* arena;\n    char* data;\n} Bag;\nstatic inline string f(Arena* a, Bag* b) {\n"
    for line, want in (("return s((char*)a);", 1), ("return s((const uint8_t *) a);", 1), ("return s((char*)b->arena);", 1), ("void* p = a;", 1), ("uint64_t n = (uint64_t)a;", 1),
                       ("Arena* c = b->arena; return s((char*)c);", 1), ("return s((char*)a->head);", 0), ("return s((char*)b->data);", 0), ("char* p = (char*)arena_alloc(a, 8);", 0), ("__blitz_dangle_handle((uintptr_t)a, 1);", 0)):
        got, _, _ = arena_bytes({"probe.h": f"{head}    {line}\n}}\n"})
        if len(got) != want:
            fail(f"self-test: arena_bytes finds {len(got)} failures, not {want}, in `{line}`: {got}")
    bad, read, unused = arena_bytes(texts)
    bad += [f"ARENA_NUMBERS: {f} is handed no Arena's address in lib/ any more" for f in sorted(unused)]
    if read < 50:
        bad.append(f"lib/: {read} functions with an `Arena*` were read: the check read next to nothing")
    if not bad:
        print(f"lc model check: none of lib/'s {read} functions with an `Arena*` makes it a pointer to bytes")
    return bad


# The functions of src/lc_model.blz that read the heap's rows or handles and do not ask whether what they
# read is stored at another name of the node (Lcm_twins), each with why it need not ("the two readings of a
# body", step 2). The heap's own functions (Lcm_h_*) are the rows. One not listed is a question nobody asked.
HEAP_READERS = {
    "Lcm_outs_here": "the half of a read that is of one name: its callers ask for the other, or start from all",
    "Lcm_outs_row": "the same half, of the walk by marks",
    "Lcm_uses_settled": "goes on from objects of this body alone, which have one name: a class with a caller's cell ends it (Lcm_use_past)",
    "Lcm_row_into": "a row, copied: whoever calls it reads the heap, and is asked",
    "Lcm_stores_unused": "from every cell this body stored in, so what it stored at another name is met from there",
    "Lcm_adds": "what a class has that its twin has not: the question the twins' answer is made of",
    "Lcm_written": "the classes a body stored in: what the question is asked of",
    "Lcm_hd_set": "a store: it reads what is there to see it grow",
    "Lcm_heap_flat": "the rows as one list: a copy",
    "Lcm_heap_merged": "a merge: the rows of the classes that become one",
    "Lcm_heap_ref_add": "BLITZ_LC_MODEL_CHECK=1: the rows kept once more",
    "Lcm_heap_ref_whole": "BLITZ_LC_MODEL_CHECK=1: the rows compared",
    "Lcm_heap_points": "into a local's cells, from whichever node",
    "Lcm_alloc_heap": "the recency step: every edge into and out of one object, from whichever node",
    "Lcm_cycle_walk": "the order of the classes: it merges those on a cycle, and says nothing of a run",
    "Lcm_live_close": "with every node of the caller's a root: what is stored at any is met",
    "Lcm_reach_bad_cls": "at the exit, with every node of the caller's a root; elsewhere it asks",
    "Lcm_arenas_kept": "of every node of the caller's",
    "Lcm_dead_left": "at an end of the body, with every node of the caller's a root",
    "Lcm_one_arena": "of every handle of the heap",
    "Lcm_one_holder": "of every handle of the heap",
    "Lcm_handle_left": "of every handle of the heap",
    "Lcm_handle_held": "of every handle of the heap",
    "Lcm_site_again": "of every handle of the heap",
    "Lcm_exit": "of every handle of the heap",
    "Lcm_owed_end": "of every handle of the heap: what is owed is an arena's, by its own name, so an object by another name has nothing to add, and none of its own is taken for paid",
    "Lcm_owed_held": "the same, of the arenas a place gave up",
    "Lcm_owed_keep": "the same, at the end of the walk",
    "Lcm_in_last_object": "of every handle of the heap: one in any cell but that object's answers no",
    "Lcm_own_in_object": "of every handle of the heap: a second cell that holds one, by whatever name, answers none",
    "Lcm_jm_rows": "who stores into a cell, from whichever node: the sources' rows, whole",
    "Lcm_step_off": "a node with a pointer has an implicit edge, and one of those ends the walk with nothing known",
    "Lcm_has_edge": "of a value whose type holds no pointer: a node that may be one with it holds none either",
}
HEAP_READ = re.compile(r"\bLcm_(?:h_out|h_in|heap_hd|outs_here|outs_row|row_into)\(|\bf\.c_h(?:out|in)\[|\bf\.heap\.h[kv]\b")
HEAP_ASKS = re.compile(r"\bLcm_(?:twins|outs_twins)\(")


def heap_readers(text):
    """The functions of the model's source @text that read the heap and do not ask (HEAP_READERS)."""
    found, name, body = set(), None, []
    for line in text.split("\n"):
        m = re.match(r"fn (\w+)\(", line)
        if m:
            name, body = m[1], []
        elif line == "end" and name:
            code = "\n".join(re.sub(r"//.*$", "", x) for x in body)
            if HEAP_READ.search(code) and not HEAP_ASKS.search(code) and not name.startswith("Lcm_h_"):
                found.add(name)
            name = None
        elif name:
            body.append(line)
    return found


def shared_lists(text):
    """The lists of `struct LcmSum` in the model's source @text that Lcm_sum_copy leaves shared
    with the summary it copies: one that is added to would then grow the other's too."""
    struct = re.search(r"^struct LcmSum\n(.*?)^end$", text, re.M | re.S)
    copy = re.search(r"^fn Lcm_sum_copy\(.*?\n(.*?)^end$", text, re.M | re.S)
    if not struct or not copy:
        return None
    lists = re.findall(r"^    (\w+): Vec<", struct[1], re.M)
    return [f for f in lists if not re.search(rf"^    c\.{f} = ", copy[1], re.M)] if lists else None


def check_sum_copy():
    text = open(os.path.join(REPO, "src", "lc_model.blz")).read()
    left = shared_lists(text)
    if left is None:
        fail("self-test: src/lc_model.blz has no `struct LcmSum` with a list, or no Lcm_sum_copy")
    if shared_lists(text.replace("struct LcmSum\n", "struct LcmSum\n    one_more: Vec<i64>\n", 1)) != ["one_more"] + left:
        fail("self-test: a list more in LcmSum is not missed in Lcm_sum_copy")
    return [f"src/lc_model.blz: Lcm_sum_copy leaves LcmSum.{f} shared by the summary and its copy" for f in left]


# What an author is told of a body that is not judged (LcText_why_not, src/lc_text.blz): each reason that offers a form
# after `Fix:`, by the pair of programs in tools/lc_text/ that holds it to it: `<name>_bad.blz` is not judged for that reason,
# and `<name>_ok.blz`, mended as the message says, is accepted.
FIXES = {
    "moves a pointer to a member inside a value that holds a pointer": ["flat", "flat_here", "flat_name"],
    "writes a value that holds an Arena over memory that may hold another": ["over"],
    "copies a value that holds an Arena by value": ["copy"],
    "spawns a task that frees, keeps or allocates in its caller's memory": ["task", "copy_task"],
    "moves an arena while a task that was spawned on it may run": ["task_move", "task_move_stays"],
    "allocates in an arena while a task that allocates in it may run": ["task_beside", "task_beside_wait"],
    "frees an arena while an object is being built in it": ["fstr"],
    "calls a function that frees an arena it has no name for": ["callee_noname"],
    "hands on the arena of a block": ["arena_handed", "arena_handed_text"],
    "spawns a callee with no body": ["task_c"],
}


# The same of the refusals: each `Fix:` that src/lc_text.blz can tell of one is told of a program here, `<name>_bad.blz`, and
# each form it offers is a program that the model accepts, `<name>_ok<k>.blz`, and that compiles.
REFUSED = "read stored branch dead twice moved closure apart cleanup spawn left_below left_local left_message left_text left_into left_reset task_local task_arena ended ended_exit ended_temp exit_held b_two b_held runs error_arena forever".split()
# What another rule says of a mended program, whatever the message advised: L020, of a struct that holds an Arena, mended
# or not.
OTHER_RULE = {"copy_ok.blz": "L020"}


def refusal_fixes(text):
    """The literals of src/lc_text.blz's source @text that hold `Fix:`, from there on, those of a body not judged apart."""
    text = re.sub(r"^fn LcText_why_not\(.*?^end$", "", text, flags=re.M | re.S)
    text = "\n".join(line for line in text.split("\n") if not line.lstrip().startswith("//"))
    return {x[x.index("Fix:"):] for x in re.findall(r'"([^"\n]*Fix:[^"\n]*)"', text)}


def told_of(compiler, name):
    """(the verdict, the codes and texts told, the error codes the compile gives) for tools/lc_text/@name."""
    # (As `blz check` compiles a test: a warning is an error there.)
    env = dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_WHY="1", BLITZ_VERIFY_STRICT="1")
    out, err = run([compiler, os.path.join(TOOLS, "lc_text", name), "/dev/null"], REPO, env) or ("", "")
    m = re.search(r"^LCMODEL verdict (\S+)", err, re.M)
    told = re.findall(r"^LCMODEL told\t[^\t]*\t(\S+)\tline (\d+)\t(.*)$", err, re.M)
    # (`C<n>` are notes of a contract checked when it runs.)
    codes = set(re.findall(r"^(?:\w+ ?Error at \S+?: )?(E_[A-Z_]+|[A-BD-Z]\d{3}(?:-\w+)?): ", out + "\n" + err, re.M))
    return (m[1] if m else "NO-VERDICT"), told, codes


def fixes_told(text):
    """{reason: the literals of its sentences that hold `Fix:`} of LcText_why_not, in the source @text of src/lc_text.blz."""
    body = re.search(r"^fn LcText_why_not\(.*?\n(.*?)^end$", text, re.M | re.S)
    out = {}
    for m in re.finditer(r'if k\.(?:eq|startsWith)\("([^"]*)"\)(?: and [^"]*)? return (.*)$', body[1] if body else "", re.M):
        said = [x for x in re.findall(r'"([^"]*)"', m[2]) if "Fix:" in x]
        if said:
            out.setdefault(m[1], []).append(said[0])
    return out


def gives_up(text):
    """The functions of the model's source @text that stop judging a body (`f.judged = false`)."""
    out, name = set(), None
    for line in text.split("\n"):
        m = re.match(r"fn (\w+)\(", line)
        name = m[1] if m else name
        if re.search(r"\bf\.judged = false", line.split("//")[0]):
            out.add(name)
    return out


def check_fixes(compiler):
    text = open(os.path.join(REPO, "src", "lc_text.blz")).read()
    model = open(os.path.join(REPO, "src", "lc_model.blz")).read()
    bad = [f"src/lc_model.blz: {n} stops judging by itself: call Lcm_give_up, so that the reason has a sentence and a line" for n in sorted(gives_up(model) - {"Lcm_give_up"})]
    if gives_up("fn probe(f: *LcmF)\n    f.judged = false\nend\n") != {"probe"}:
        fail("self-test: gives_up does not find a `f.judged = false`")
    # A reason is said after "it": it starts with what the function does.
    keys = set(re.findall(r'(?:Lcm_give_up|Lcm_no_name_for)\(f, "([^"]+)"|f\.reason = "([^"]+)"', model))
    keys = {a or b for a, b in keys}
    if len(keys) < 30:
        fail("self-test: check_fixes finds no reason not to judge in src/lc_model.blz")
    bad += [f"src/lc_model.blz: the reason {k!r} is said after `it`: start it with what the function does (`runs …`, `has …`)" for k in sorted(keys) if not re.match(r"(?!cleanups\b)[a-z]+s\b", k)]
    # A rule that a finding is recorded under by its words, not by a constant (LCM_RULE_*), has its sentence by them.
    words = set(re.findall(r'Lcm_(?:report|arena_used)\(f, sh, t, [^\n]*?"([^"]+)"', model))
    if len(words) < 10:
        fail("self-test: check_fixes finds no rule recorded by its words in src/lc_model.blz")
    bad += [f"src/lc_text.blz: LcText_bare_said has no sentence for the rule {w!r} of src/lc_model.blz" for w in sorted(words) if f'"{w}"' not in text]
    told = fixes_told(text)
    bad += [f"src/lc_text.blz: {k!r} offers a fix, and no program in tools/lc_text/ holds it to it (FIXES)" for k in sorted(set(told) - set(FIXES))]
    bad += [f"FIXES: {k!r} offers no fix in src/lc_text.blz" for k in sorted(set(FIXES) - set(told))]
    files = {n + s for ns in FIXES.values() for n in ns for s in ("_bad.blz", "_ok.blz")}
    left = refusal_fixes(text)
    held = 0
    for name in REFUSED:
        oks = sorted(os.path.basename(p) for p in glob.glob(os.path.join(TOOLS, "lc_text", name + "_ok[0-9].blz")))
        files |= {name + "_bad.blz", *oks}
        got, told_, _ = told_of(compiler, name + "_bad.blz")
        said = [x for c, line, x in told_ if c != "L021" and line != "0" and "Fix:" in x]
        if got != "REJECTED" or not said:
            bad.append(f"tools/lc_text/{name}_bad.blz is {got}, and {len(said)} messages with a line and a fix are told of it")
        left -= {x for x in left if any(x in y for y in said)}
        if not oks:
            bad.append(f"tools/lc_text/{name}_bad.blz has no {name}_ok1.blz")
        for f in oks:
            got, _, codes = told_of(compiler, f)
            held += 1
            if got != "ACCEPTED" or codes - {OTHER_RULE.get(f)}:
                bad.append(f"tools/lc_text/{f} is {got}, {' '.join(sorted(codes)) or 'no code'}: a form that the message advises is refused")
    bad += [f"src/lc_text.blz: no program in tools/lc_text/ is told {x[:90]!r}" for x in sorted(left)]
    bad += [f"tools/lc_text/{f}: in no entry of FIXES, or named there and missing" for f in sorted(files ^ {os.path.basename(p) for p in glob.glob(os.path.join(TOOLS, "lc_text", "*.blz"))})]
    n = 0
    for key, names in FIXES.items():
        for name in names:
            for kind, want in (("bad", "NOT-JUDGED"), ("ok", "ACCEPTED")):
                path = os.path.join(TOOLS, "lc_text", f"{name}_{kind}.blz")
                r = run([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_WHY="1")) or ("", "")
                m = re.search(r"^LCMODEL verdict (\S+)", r[1], re.M)
                got = m[1] if m else "NO-VERDICT"
                n += 1
                codes = told_of(compiler, f"{name}_ok.blz")[2] - {OTHER_RULE.get(f"{name}_ok.blz")} if kind == "ok" else set()
                if codes:
                    bad.append(f"tools/lc_text/{name}_ok.blz does not compile: {' '.join(sorted(codes))}")
                if got != want:
                    bad.append(f"tools/lc_text/{name}_{kind}.blz is {got}, not {want}: " + ("the form that the message advises is not accepted" if kind == "ok" else "it no longer shows this reason"))
                elif kind == "bad" and not re.search(r"^LCMODEL told\t[^\t]*\tL021\tline [1-9]\d*\t.*(?:" + "|".join(map(re.escape, told.get(key, ["?"]))) + ")", r[1], re.M):
                    bad.append(f"tools/lc_text/{name}_bad.blz: no L021 with a line and the fix of {key!r} is told")
    if not bad:
        print(f"lc model check: each of the {len(FIXES)} reasons not to judge that advise another form has a program that is not judged and one, mended so, that is accepted ({n} programs); every fix told of a refusal is told of one of {len(REFUSED)} programs, and {held} mended ones are accepted")
    return bad


# The check of a copy's two types (Lcm_types_agree and Lcm_args_agree, src/lc_model.blz) acts only where a type was read
# wrong. No program is known that reads one wrong, so none tests it. BLITZ_LC_MODEL_SELFTEST reads one wrong on purpose:
# a union's payload by another variant's type (`variant`, the hole of #1119 the check was written for), or that payload
# and a Result's `value` by none (`untyped`). In the first two programs the arena goes on by an assignment, in this body
# and in a callee's; in the last it is handed to a parameter with no assignment between.
# Without the switch the model refuses each program; with it, none is judged. Seen to depend on the check alone, on
# 2026-12-25: a compiler without either function accepts all three with the switch and still refuses them without it; one
# without Lcm_args_agree accepts the last, and one without Lcm_types_agree the first two.
PLANTED = [("payload_variant_name_u", ("variant", "untyped")), ("payload_variant_name_whole_u", ("variant", "untyped")), ("payload_value_handed_u", ("untyped",))]


# WHAT A POINTER LEADS TO, BY ITS TYPE (src/lc_model.blz, "what a pointer leads to, by its type"): each place where a type
# doesn't say it is a question of its own, taken away by its value of BLITZ_LC_MODEL_SELFTEST. Each has a program here that reads
# freed memory, is refused, and is accepted where the question isn't asked.
TYPE_QUESTIONS = {
    "type-number": ("number_inside_an_object_kept_by_callee",),
    "type-text": ("text_placed_over_a_member_kept_by_callee", "text_placed_by_a_name_handed_to_a_callee", "text_placed_by_a_name_handed_through_a_generic"),
    "type-bytes": ("text_member_beside_other_type_kept_by_callee",),
    "type-c": ("callee_stores_through_kept_ring_c_made_lead_to_object",),
}


# WHERE AN EDGE WAS STORED (Lcm_tag_meet): an edge that was stored two ways is at the member that both are at or below, and at none
# that is known where one isn't. A label too deep takes the edge out at a store to that member, while the pointer is still in
# another one. Left out: that an unknown member stays unknown, and where two ways meet, the label of one or the other way, for the
# edges of locals and for those of objects.
LABEL_FAULTS = {
    "label-unknown": (
        "label_known_then_unknown_heap_u",
        "label_known_then_unknown_local_u",
        "label_unknown_in_a_loop_heap_u",
        "label_unknown_on_one_way_heap_u",
        "label_unknown_on_the_other_way_heap_u",
        "label_unknown_on_the_other_way_local_u",
        "label_unknown_then_known_heap_u",
        "label_unknown_then_known_local_u",
    ),
    "label-local-first": (
        "label_meets_if_bc_over_b_local_u",
        "label_meets_if_cb_over_c_local_u",
        "label_meets_loop_bc_over_b_local_u",
        "label_meets_loop_cb_over_c_local_u",
        "label_unknown_on_the_other_way_local_u",
    ),
    "label-local-second": (
        "label_meets_if_bc_over_c_local_u",
        "label_meets_if_cb_over_b_local_u",
        "label_meets_loop_bc_over_c_local_u",
        "label_meets_loop_cb_over_b_local_u",
        "label_unknown_in_a_loop_local_u",
        "label_unknown_on_one_way_local_u",
    ),
    "label-heap-first": (
        "label_meets_before_a_renewal_u",
        "label_meets_if_bc_over_b_heap_u",
        "label_meets_if_cb_over_c_heap_u",
        "label_meets_loop_bc_over_b_heap_u",
        "label_meets_loop_cb_over_c_heap_u",
        "label_unknown_on_the_other_way_heap_u",
    ),
    "label-heap-second": (
        "label_meets_if_bc_over_c_heap_u",
        "label_meets_if_cb_over_b_heap_u",
        "label_meets_loop_bc_over_c_heap_u",
        "label_meets_loop_cb_over_b_heap_u",
        "label_unknown_in_a_loop_heap_u",
        "label_unknown_on_one_way_heap_u",
    ),
}


def check_left_out(compiler, table, wrong, said):
    """Of each fault of `table`, {BLITZ_LC_MODEL_SELFTEST: programs of tools/lc_model_unsafe}: each program is refused, and accepted
    with the fault. wrong: what the model does where a program is accepted without it; said: what is told of them all."""
    bad = []
    for fault, names in table.items():
        for name in names:
            for f, want in (("", ("REJECTED", "NOT-JUDGED")), (fault, ("ACCEPTED",))):
                r = run([compiler, os.path.join(TOOLS, "lc_model_unsafe", name + ".blz"), "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_SELFTEST=f))
                m = r and re.search(r"^LCMODEL verdict (\S+)", r[1], re.M)
                got = m[1] if m else "NO-VERDICT"
                if got not in want:
                    bad.append(f"self-test: tools/lc_model_unsafe/{name}.blz with BLITZ_LC_MODEL_SELFTEST={f or '(unset)'} is {got}, not {' or '.join(want)}: " + ("the rule it needs is asked no more by this program" if f else wrong))
    if not bad:
        print(f"lc model check: each of the {len(table)} {said} (BLITZ_LC_MODEL_SELFTEST) is what refuses {sum(map(len, table.values()))} programs that read freed memory")
    return bad


def check_type_questions(compiler):
    return check_left_out(compiler, TYPE_QUESTIONS, "a pointer's type is believed where it doesn't say what is there", "questions where a type doesn't say what a pointer leads to")


def check_labels(compiler):
    return check_left_out(compiler, LABEL_FAULTS, "a store to one member takes out an edge that is at another", "rules of where an edge is that was stored two ways")


def check_types_agree(compiler, tmp):
    bad = []
    for name, faults in PLANTED:
        path, cwd = case_program(f"../test/test_lc_model_owner_payload_rejects.blz :: {name}", tmp)
        for fault in ("",) + faults:
            want = "NOT-JUDGED" if fault else "REJECTED"
            r = run([compiler, path, "/dev/null"], cwd, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_SELFTEST=fault))
            m = r and re.search(r"^LCMODEL verdict (\S+)", r[1], re.M)
            got = m[1] if m else "NO-VERDICT"
            if got != want:
                why = "the check of a copy's two types did not find the planted type" if got == "ACCEPTED" else "the switch plants nothing" if got == "REJECTED" else "the program is not judged by itself, or has no verdict"
                bad.append(f"self-test: {name} with BLITZ_LC_MODEL_SELFTEST={fault or '(unset)'} is {got}, not {want}: {why}")
    if not bad:
        print(f"lc model check: a type read wrong on purpose (BLITZ_LC_MODEL_SELFTEST) leaves {len(PLANTED)} programs not judged, which are refused without it")
    return bad


# An address that no `&` spells is an operand of the lowered form, and the model goes by the operands alone
# (Lcm_live_prep, LcmSplit_unstable). Vir_check counts them for each call. BLITZ_LC_MODEL_SELFTEST=address leaves out an
# arena's: `m.keys(a)` hands the map's address too, so a check that is content with one address of the two says nothing.
# Calls in `main` that hand an address no `&` spells, and how many of those there are: of an arena, of a receiver, of the two
# together, and each beside one that is spelled, which may not stand in for it.
ADDRESSES = {
    "an arena's": ("""fn show(a: *Arena, n: i64)
    println(String.fromInt(a, n))
end
fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    show(a, 7)
end
""", 1),
    "a receiver's": ("""struct Hold
    n: i64
end
fn Hold_put(h: *Hold, n: i64)
    h.n = n
end
fn main()
    mut h = Hold { n: 0 }
    h.put(7)
    println(h.n)
end
""", 1),
    "both": ("""fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut m: HashMap<string, i64> = HashMap.new(&a, 4)
    const ks: Vec<string> = m.keys(a)
    println(ks.length)
end
""", 2),
    "an arena's beside one that is spelled": ("""struct Hold
    s: string
end
fn hold(h: *Hold, a: *Arena)
    h.s = String.fromInt(a, 7)
end
fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut h = Hold { s: "" }
    hold(&h, a)
    println(h.s)
end
""", 1),
    "a receiver's beside one that is spelled": ("""struct Hold
    n: i64
end
fn Hold_take(h: *Hold, k: *i64)
    h.n = raw(k[0])
end
fn main()
    mut k: i64 = 7
    mut h = Hold { n: 0 }
    h.take(&k)
    println(h.n)
end
""", 1),
}


def check_addresses(compiler, tmp):
    path, bad = os.path.join(tmp, "implied_address.blz"), []
    for what, (src, many) in ADDRESSES.items():
        with open(path, "w") as fh:
            fh.write(src)
        for fault in ("", "address"):
            r = run([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_SELFTEST=fault))
            out = r[1] if r else ""
            m = re.search(r"^LCMODEL verdict (\S+)", out, re.M)
            found = len(set(re.findall(r"^VIRCHECK\t[^\t]*\tmain\timplicit address \d+ is operand \d+ of s\d+, which is no such address$", out, re.M)))      # (Said once more where the program is walked again to say why.)
            left = "LCMODEL not-judged\tmain\t" in out
            got = m[1] if m else "NO-VERDICT"
            if fault and not (found == many and left and got != "ACCEPTED"):
                bad.append(f"self-test: with BLITZ_LC_MODEL_SELFTEST=address `main` hands {many} values for addresses ({what}), and Vir_check tells {found}, the body is {'not judged' if left else 'judged'} and the program {got}")
            if not fault and (found or left or got != "ACCEPTED"):
                bad.append(f"self-test: the program of ADDRESSES for {what} is {got} by itself, not ACCEPTED, so the fault shows nothing")
    if not bad:
        print(f"lc model check: a value handed where an address that no `&` spells belongs (BLITZ_LC_MODEL_SELFTEST=address) is told in each of {len(ADDRESSES)} calls, and its body isn't judged")
    return bad


# Accepted by a walk made once more alone (Lcm_againSplit).
ONCE_MORE = "lc_model_safe/number_pushed_asked_twice_s.blz"


def check_cut_short(compiler):
    """A walk made once more for a finding that is cut short takes the finding back from nobody."""
    said = []
    for fault in ("", "short"):
        r = run([compiler, os.path.join(TOOLS, ONCE_MORE), "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_SELFTEST=fault))
        m = re.search(r"^LCMODEL verdict (\S+)", r[1] if r else "", re.M)
        said.append(m[1] if m else "NO-VERDICT")
    if said != ["ACCEPTED", "REJECTED"]:
        return [f"self-test: {ONCE_MORE} is {said[0]} by itself and {said[1]} with its walk made once more cut short (BLITZ_LC_MODEL_SELFTEST=short), not ACCEPTED and REJECTED"]
    print("lc model check: a walk made once more that is cut short (BLITZ_LC_MODEL_SELFTEST=short) takes no finding back")
    return []


# Drawn programs of each of these families of tools/lc_middle_gen.py, from one seed: those seen to find what they are for, on
# 2026-12-25. Of the 150 of each, the model of 883ca7e2, before #1842 was mended, accepts unsafe ones: 5, 15, 24 of the two
# with more Results, 11 and 11. (Of its other three, steps by pointers whose leaves are pointers, texts and Results, that
# model accepts none, so they would say nothing here.)
MIDDLE_FAMILIES = ("text", "arena", "text_result", "arena_result", "steps_arena", "linked")
MIDDLE = 150
MIDDLE_SEED = 1


def middle_pointers(compiler, tmp, ex):
    """No program with a pointer into the middle of a value is accepted that reads freed memory: each one the model accepts is run."""
    bad, said, ran_any = [], [], False
    for fam in MIDDLE_FAMILIES:
        paths = []
        for i, p in enumerate(lc_middle_gen.gen(MIDDLE_SEED, MIDDLE, fam)):
            paths.append(os.path.join(tmp, f"middle_{fam}_{i}.blz"))
            with open(paths[-1], "w") as fh:
                fh.write(lc_middle_gen.single(p))
        got = list(ex.map(lambda f: model_verdict(f, compiler, tmp), paths))
        taken = [f for f, v in zip(paths, got) if v == "ACCEPTED"]
        refused = sum(v in ("REJECTED", "NOT-JUDGED") for v in got)
        for f, res in zip(taken, ex.map(lambda f: ran(f, tmp, compiler, tmp), taken)):
            if res[0] != "SAFE":
                bad.append(f"tools/lc_middle_gen.py {fam}, seed {MIDDLE_SEED}, {os.path.basename(f)}: the model accepts it and its run is {res[0]} ({res[1]})")
        if len(paths) < MIDDLE or refused < MIDDLE // 2:
            bad.append(f"self-test: tools/lc_middle_gen.py {fam} drew {len(paths)} programs, {refused} of them refused: it asks nothing")
        ran_any = ran_any or bool(taken)
        said.append(f"{fam} {len(taken)} of {len(paths)}")
    if not ran_any:
        bad.append("self-test: of what tools/lc_middle_gen.py drew nothing was accepted, so nothing was run")
    if not bad:
        print(f"lc model check: programs drawn with a pointer into the middle of a value (accepted, each run and safe: {', '.join(said)})")
    return bad


# The memo of what a call's references name (Lcm_memo_at) is right in a body's last passes by an argument, and by the check
# that finds each of its answers again. No program is known that a wrong one gives another verdict, so none tests that check:
# BLITZ_LC_MODEL_SELFTEST=memo leaves the memo as it is where an edge changes, and the check has to find it.
MEMO_ASKED = """struct Node
    n: i64
    next: *Node
end
// Each store changes what `a.next` leads to, and it is asked before and after.
fn Node_turn(a: *Node, b: *Node)
    const was: *Node = a.next
    a.next = b.next
    b.next = was
    a.next.next = b
end
// `a` and `b` are asked again with no store between.
fn Node_tie(a: *Node, b: *Node)
    a.next = b
    a.next.n = 1
    b.next = a.next
end
fn main()
    mut c = Node { n: 0, next: null }
    mut d = Node { n: 0, next: null }
    mut a = Node { n: 0, next: &c }
    mut b = Node { n: 0, next: &d }
    a.turn(&b)
    c.tie(&d)
    println(c.n)
end
"""


def check_memo_planted(compiler, tmp):
    bad, seen, path = [], {}, os.path.join(tmp, "memo_asked.blz")
    with open(path, "w") as fh:
        fh.write(MEMO_ASKED)
    for fault in ("", "memo"):
        r = run([compiler, path, "/dev/null"], REPO, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_CHECK="1", BLITZ_LC_MODEL_SELFTEST=fault))
        m = r and re.search(r" memo: compared=(\d+) differ=(\d+) early=\d+ ", r[1])
        seen[fault] = (int(m[1]), int(m[2])) if m else (0, 0)
        if not seen[fault][0]:
            bad.append(f"self-test: the program of MEMO_ASKED with BLITZ_LC_MODEL_SELFTEST={fault or '(unset)'} compared no answer of a call's memo")
    if not bad and (seen[""][1] or not seen["memo"][1]):
        bad.append(f"self-test: of the answers of a call's memo {seen[''][1]} differ as it is, and {seen['memo'][1]} where it is not emptied for an edge: none and some are wanted")
    if not bad:
        print(f"lc model check: a call's memo left as it is where an edge changes (BLITZ_LC_MODEL_SELFTEST=memo) gives {seen['memo'][1]} wrong answers of {seen['memo'][0]}, each found")
    return bad


# A type is asked by a number kept at its node (Lcm_tid), and what is found of a type is kept by it. The check mode looks each up by
# its text and makes each kept answer again (Lcm_types_again). Each fault gives another type's, and has to be found.
NUMBER_FAULTS = {"type-stale": "a number kept at a type's node", "type-kept": "an answer kept by a type's number"}


def check_types_by_number(compiler, tmp):
    bad, seen = [], {}
    path, cwd = case_program(f"../test/test_lc_model_owner_payload_rejects.blz :: {PLANTED[0][0]}", tmp)
    for fault in ("", *NUMBER_FAULTS):
        r = run([compiler, path, "/dev/null"], cwd, dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_CHECK="1", BLITZ_LC_MODEL_SELFTEST=fault))
        m = r and re.search(r" types: new=(\d+) differ=(\d+) ", r[1])
        seen[fault] = (int(m[1]), int(m[2])) if m else (0, 0)
        if not seen[fault][0]:
            bad.append(f"self-test: {PLANTED[0][0]} with BLITZ_LC_MODEL_SELFTEST={fault or '(unset)'} compared no type")
        elif bool(seen[fault][1]) != bool(fault):
            bad.append(f"self-test: with BLITZ_LC_MODEL_SELFTEST={fault or '(unset)'} {seen[fault][1]} of {seen[fault][0]} types asked by number differ from what their text gives: {'some are' if fault else 'none is'} wanted")
    if not bad:
        print("lc model check: " + ", and ".join(f"{what} that is another type's (BLITZ_LC_MODEL_SELFTEST={f}) is found {seen[f][1]} times of {seen[f][0]}" for f, what in NUMBER_FAULTS.items()))
    return bad


# Programs in another order of their declarations (tools/lc_order.py): drawn ones, TOLD_FIRST, one case in so many,
# and those named. Seen to find what it is for, on 2026-12-25: the model of 2e84654b answers 18 of these otherwise, 14 of them drawn.
# With the bound on closer readings counted per function and not per reading, 10 drawn ones; with the functions walked as
# declared, two of TOLD_FIRST; with a recursion walked from the function met first, the last of those named.
ORDER_DRAWN = 40
ORDER_SEED = 21
ORDER_EACH = 3
ORDER_EVERY = 40
ORDER_NAMED = ("../test/test_lc_model_recursive_group_rejects.blz :: cleanups_of_a_recursion_past_the_bound_u", "../test/test_lc_model_two_readings_rejects.blz :: group_that_does_not_settle")


def any_order(compiler, all_of_them, tmp, ex):
    """A program is the same in any order of its declarations: verdict, findings and text. And what is found in it is the same
    with a function beside it that nothing calls (ORDER_NAMED)."""
    env = clean_env()
    todo = [(f"drawn_{i}", text, None) for i, text in enumerate(lc_order.gen(ORDER_SEED, ORDER_DRAWN))]
    todo += [(f"told_first_{i}", lc_order.TOLD_FIRST, None) for i in range(4)]
    cases = sorted(set(sorted(all_of_them)[::ORDER_EVERY]) | set(ORDER_NAMED))

    def one(x):
        name, text, _ = x
        with tempfile.TemporaryDirectory(dir=tmp) as w:
            if text is None:
                path, cwd = case_program(name, w)
                with open(os.path.join(cwd, path)) as fh:
                    text = fh.read()
                # (A case with files beside it is read where they are.)
                if re.search(r'^import "(?!std/)', text, re.M):
                    return name, "", 0
            return (name, *lc_order.differs(compiler, name, text, w, env, ORDER_EACH))

    def beside(name):
        with tempfile.TemporaryDirectory(dir=tmp) as w:
            path, cwd = case_program(name, w)
            with open(os.path.join(cwd, path)) as fh:
                return (name, *lc_order.enters(compiler, fh.read(), w, env))

    got = list(ex.map(one, todo + [(c, None, None) for c in cases]))
    more = list(ex.map(beside, ORDER_NAMED))
    bad = [f"tools/lc_order.py, {name}: {said}" for name, said, _ in got + more if said]
    asked = sum(1 for _, _, n in got if n)
    if asked < ORDER_DRAWN + len(cases) // 2:
        bad.append(f"self-test: any_order asked {asked} programs of {len(got)}: it asks nothing")
    if not bad and min(n for _, _, n in more) < 2:
        bad.append("self-test: any_order put too few functions beside a program of ORDER_NAMED")
    if not bad:
        print(f"lc model check: {asked} programs in {ORDER_EACH} other orders of their declarations are answered alike, and {len(more)} with a function beside that nothing calls ({sum(n for _, _, n in more)} of them)")
    return bad


# A path of a program has the number of the walk that asked for it first, and so has a type. Which walk that is follows from how
# the compiler goes about it (a result that is kept, two walks at once), so nothing it says may follow the number: not the
# verdict, not which of two findings at a line is told, not a count of its work. Of each of these the whole answer was seen to
# differ on 2026-12-28 with a summary's references sorted by number.
NUMBERS_NAMED = ("../test/test_lc_model_arena_remade_rejects.blz :: arena_remade_two_objects", "../test/test_lc_model_arena_remade_rejects.blz :: arena_remade_vec_of_first",
                 "../test/test_lc_model_join_reach_rejects.blz :: reach_vec_u", "../test/test_lc_model_join_reach_rejects.blz :: reach_nested_vec_u",
                 "../test/test_lc_model_on_ambient_rejects.blz :: on_ambient_made_again_u",
                 "../test/test_lc_model_recursive_group_rejects.blz :: cleanups_of_a_recursion_past_the_bound_u",
                 "../test/test_lc_model_cleanup_rejects.blz :: either_cleanup_by_member_u", "../test/test_lc_model_cleanup_rejects.blz :: either_cleanup_by_name_u")


def any_numbers(compiler, all_of_them, tmp, ex):
    """A program is answered alike, to the last count, with its paths and types numbered the other way (BLITZ_LC_MODEL_NUMBERS=down)."""
    cases = sorted(set(sorted(all_of_them)[::ORDER_EVERY]) | set(NUMBERS_NAMED))

    def said(path, cwd, **env):
        r = subprocess.run([compiler, path, "/dev/null"], cwd=cwd, env=dict(clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_MODEL_WHY="1", **env), capture_output=True, text=True, errors="replace", timeout=300)
        return [re.sub(r" ms=\d+", "", x) for x in (r.stdout + r.stderr).split("\n")]

    def one(x):
        name, fault = x
        with tempfile.TemporaryDirectory(dir=tmp) as w:
            at = case_program(name, w)
            if at is None:
                return name, None, False
            up, down = said(*at, BLITZ_LC_MODEL_SELFTEST=fault), said(*at, BLITZ_LC_MODEL_SELFTEST=fault, BLITZ_LC_MODEL_NUMBERS="down")
            asked = any(x.startswith("LCMODEL verdict") for x in up)
            return name, next((f"{b!r}, and was {a!r}" for a, b in zip(up + [""], down + [""]) if a != b), "" if len(up) == len(down) else "of another length"), asked

    got = list(ex.map(one, [(c, "") for c in cases]))
    planted = list(ex.map(one, [(c, "ref-number") for c in NUMBERS_NAMED]))
    bad = [f"with its paths and types numbered downwards (BLITZ_LC_MODEL_NUMBERS=down), {name} is answered {said}" for name, said, _ in got if said]
    asked, found = sum(1 for _, _, a in got if a), sum(1 for _, said, _ in planted if said)
    if asked < len(cases) * 3 // 4:
        bad.append(f"self-test: any_numbers asked {asked} programs of {len(cases)}: it asks nothing")
    if found < len(planted):
        bad.append(f"self-test: with BLITZ_LC_MODEL_SELFTEST=ref-number {len(planted) - found} of {len(planted)} programs are answered alike by the numbers, and any_numbers would pass over what they show")
    if not bad:
        print(f"lc model check: {asked} programs are answered alike, reasons and counts too, with their paths and types numbered downwards; with a summary's references in the order of their numbers (BLITZ_LC_MODEL_SELFTEST=ref-number) {found} of {len(planted)} are not")
    return bad


def calls_in(body):
    """Each call in @body, as its function and its arguments."""
    for m in re.finditer(r"\b(\w+)\(", body):
        depth, at, args = 1, m.end(), []
        for i in range(m.end(), len(body)):
            depth += (body[i] in "([{") - (body[i] in ")]}")
            if depth == 0 or (depth == 1 and body[i] == ","):
                args.append(body[at:i].strip())
                at = i + 1
            if depth == 0:
                break
        yield m[1], args


def summary_by_halves(text):
    """The calls in the model's source @text that ask a list of a summary (LcmSum) by halves. Such a list is in the order of what its
    references say (Lcm_ref_cmp) and not of their numbers, so a search by halves passes over what is there: of the arenas that a
    function hands back destroyed (hdead), a caller then knew of none, and used one with no finding.
    A function that hands a parameter on to such a search is one itself, for that parameter."""
    text = re.sub(r"//.*$", "", text, flags=re.M)
    fields = lambda n: set(re.findall(r"^    (\w+): Vec<i64>", re.search(rf"^struct {n}\n(.*?)^end", text, re.M | re.S)[1], re.M))
    mine, others = fields("LcmSum"), fields("LcmF") | fields("LcmSt")
    # (A name that a body's walk has too, LcmF or LcmSt, is the walk's in `f` and `st`.)
    of_a_summary = lambda on, field: field in mine and not (field in others and on in ("f", "st"))
    fns = []
    for m in re.finditer(r"^(?:pub )?fn (\w+)\(([^\n]*?)\)(?: ->[^\n]*)?\n(.*?)^end", text, re.M | re.S):
        copies = {x[1]: x[0] for x in re.finditer(r"\b(?:const|mut) (\w+): Vec<i64> = ([\w.\[\]]+)\.(\w+)$", m[3], re.M) if of_a_summary(x[2], x[3])}
        fns.append((m[1], [p.split(":")[0].strip() for p in m[2].split(",")], list(calls_in(m[3])), copies))
    halves = {(n, 0) for n in ("Lcm_in", "Lcm_has", "Lcm_ins", "Lcm_lower")}
    while True:
        more = {(name, params.index(a)) for name, params, calls, _ in fns for g, args in calls for k, a in enumerate(args) if (g, k) in halves and a in params} - halves
        if not more:
            break
        halves |= more
    found = []
    for name, _, calls, copies in fns:
        for g, args in calls:
            for k, a in enumerate(args):
                m = re.fullmatch(r"&([\w.\[\]]+)\.(\w+)", a)
                if (g, k) in halves and ((m and of_a_summary(m[1], m[2])) or a.lstrip("&") in copies):
                    found.append(f"{g}({', '.join(args[:k + 1])}")
    return found


def check_summary_by_halves():
    src = os.path.join(REPO, "src")
    text = "".join(open(os.path.join(src, n)).read() for n in sorted(os.listdir(src)) if re.fullmatch(r"(lc_model|lcm_\w+)\.blz", n))
    before = len(summary_by_halves(text))
    hand = "fn on(t: *Arena, v: *Vec<i64>) -> bool\n    return Lcm_in(v, 0)\nend\nfn further(w: *Vec<i64>, t: *Arena) -> bool\n    return on(t, w)\nend\n"
    for line, want in (("Lcm_in(&sum.hdead, 0)", 1), ("Lcm_ins(&to.hnone, x)", 1), ("Lcm_lower(&sh.sums[bi].uses, x)", 1), ("Lcm_listed(&sum.hdead, 0)", 0), ("Lcm_ins(&f.ran, k)", 0), ("Lcm_has(&st.kn, c)", 0),
                       ("on(t, &sum.hdead)", 1), ("further(&sum.hdead, t)", 1), ("further(&st.kn, t)", 0), ("Lcm_listed(&sum.hdead, on(t, &st.kn))", 0),
                       ("const d: Vec<i64> = sum.hdead\n    Lcm_in(&d, 0)", 1), ("const d: Vec<i64> = Lcm_sorted_set(t, &sum.hdead)\n    Lcm_in(&d, 0)", 0)):
        got = len(summary_by_halves(f"{text}\n{hand}fn probe()\n    {line}\nend\n")) - before
        if got != want:
            fail(f"self-test: summary_by_halves finds {got}, not {want}, in `{line}`")
    return [f"src/: `{x}, …)` asks a summary's list by halves, and the list is not in the order of its numbers: use Lcm_listed or Lcm_add_uniq" for x in summary_by_halves(text)]


def check_heap_readers():
    for line, want in (("const r: Vec<i64> = Lcm_h_out(f, c)", 1), ("m = Lcm_heap_hd(f.heap, r)", 1), ("// Lcm_h_out(f, c)", 0), ("Lcm_row_into(f, c, &ds)", 1),
                       ("Lcm_outs(f, sh, t, st, c, &ds, &ss)", 0), ("const r: Vec<i64> = Lcm_h_out(f, c)\n    const w: Vec<i64> = Lcm_twins(f, sh, t, c, 0)", 0)):
        got = heap_readers(f"fn probe(f: *LcmF)\n    {line}\nend\n")
        if len(got) != want:
            fail(f"self-test: heap_readers finds {len(got)}, not {want}, in `{line}`")
    found = heap_readers(open(os.path.join(REPO, "src", "lc_model.blz")).read())
    bad = [f"src/lc_model.blz: {n} reads the heap and does not ask Lcm_twins: ask, or say in HEAP_READERS why it need not" for n in sorted(found - set(HEAP_READERS))]
    bad += [f"HEAP_READERS: {n} is listed and reads the heap no more, or asks" for n in sorted(set(HEAP_READERS) - found)]
    if not bad:
        print(f"lc model check: {len(found)} functions read the heap and ask no question of another name, each with why")
    return bad


# The block whose first task is late, and the line that makes it so. Without it a sleep of the spawner hides the fault from
# a run of it as it is, and it was labelled SAFE by such runs (#1852).
SLEEPS = ("test_lc_model_running_task_rejects.blz", "task_arena_replaced_once_late", "if ms > 0 Time.sleepMillis(150) end\n")


def tasks_can_fire(tmp):
    """A program that starts a task is SAFE by a run of the task, held (asan_truth.judge): one that only a sleep keeps from
    freed memory is UNSAFE, a task that a reset would drop begins, and one that began in no run backs nothing."""
    native = os.path.join(REPO, "build", "blitzc")
    late = test_blocks(os.path.join(REPO, "test", SLEEPS[0])).get(SLEEPS[1], "")
    if late.count(SLEEPS[2]) != 1:
        fail(f"self-test: test/{SLEEPS[0]} has no block {SLEEPS[1]} with one line `{SLEEPS[2].strip()}`")
    task = ('fn t(n: i64)\n    println(n)\nend\nfn main()\n    mut w = Arena.new(1024)\n    mut go: bool = "a".eq("%s")\n'
            "    if go\n        spawn(&w) t(1)\n    end\n    w.reset()\n    w.destroy()\nend\n")
    # A free that a sleep, or 20 ms of work, puts after the task's read: nothing but the hold of a task, and the sleep that is
    # not slept, puts it before.
    read = ('struct N\n    v: i64\nend\nfn t(p: *N)\n    println(p.v)\nend\nfn main()\n'
            "    mut a = Arena.new(1024)\n    mut w = Arena.new(1024)\n    mut p: *N = N.alloc(&a)\n    spawn(&w) t(p)\n    const at: i64 = Time.monotonicMillis()\n    %s\n"
            "    println(at > 0)\n    a.destroy()\n    w.destroy()\nend\n")
    for name, text, want in (("a_sleep", f'import "std/concurrency.blz"\n{read % "Time.sleepMillis(400)"}', "UNSAFE"), ("some_work", read % "loop\n        if Time.monotonicMillis() - at > 20 break end\n    end", "UNSAFE"),
                             ("sleeps", late.replace(SLEEPS[2], ""), "UNSAFE"),
                             ("dropped", task % "a", "SAFE"), ("unasked", task % "b", "NO-RUN")):
        p = os.path.join(tmp, name + ".blz")
        with open(p, "w") as fh:
            fh.write(text)
        got = ran(p, tmp, native, tmp)
        if got[0] != want:
            fail(f"self-test: a run of the program `{name}`, whose task is what its truth hangs on, was read as {got[0]}, not {want} ({got[1]})")
    for said, want in ((("dropped: a:1", "dropped: a:1"), True), (("dropped: a:1", "begun: a:1"), False), (("begun: b:2", "dropped: a:1"), True), (("", ""), True)):
        if bool(asan_truth.never_ran([("cc", 0, "", f"task {s}\n") for s in said])) != want:
            fail(f"self-test: runs that say {said} of their tasks were read as {'ones that ran them' if want else 'ones that did not'}")


def can_fire(tmp, what):
    """In the mode that runs (@what, cases or grid): a compiler that does nothing
    and one that never answers must each be a failure, and so must one that
    accepts an UNSAFE program, whether the list names it or not; and the list's
    reader must refuse the row that names it."""
    global LIMIT, LOOPS_S
    prog = os.path.join(tmp, "probe.blz")
    with open(prog, "w") as fh:
        fh.write("fn main()\n    println(1)\nend\n")
    hang = script(tmp, "hang.sh", "exec sleep 60")
    line = "LCMODEL check order: edges=1 walked=1 cycles=1 differ={} types: new=1 differ=0 heap: compared=1 differ=0 ends: compared=1 differ=0 more=0 classes: compared=1 differ=0 passes left out: made=1 differ=0 memo: compared=1 differ={} early={} passing lines: 1 differ={} told by the whole reading alone: 0 unsaid: 0"
    held = f"; echo '{line.format(0, 0, 0, 0)}' >&2"
    yes = script(tmp, "yes.sh", "echo 'LCMODEL verdict ACCEPTED' >&2" + held)
    # A row's columns after the program and the model's verdict.
    row = {"cases": ["UNSAFE", "a cause", "#1"], "grid": ["UNSAFE", "#1"]}[what]
    limit, LIMIT = LIMIT, 1
    try:
        for comp, want in (("/bin/false", "NO-VERDICT"), (hang, "TIMEOUT")):
            got = model_verdict(prog, comp)
            if got != want or not compare([("probe.blz", got, "SAFE")], {}, what):
                fail(f"self-test: a compiler that gives {want} was read as {got} and was not a failure")
    finally:
        LIMIT = limit
    got = model_verdict(prog, yes)
    # The run asks for reasons and fails on an L015 without one: a compiler that
    # gives none must add a failure, and one that gives it only when asked, none.
    report_line = "echo 'LCMODEL L015\tf\tline 3' >&2; "
    asked = "[ \"$BLITZ_LC_MODEL_WHY\" = 1 ] && echo 'LCMODEL why\tf\tline 3\tfrees an arena destroyed before' >&2; "
    for name, body, want in (("bare.sh", report_line, True), ("asked.sh", report_line + asked, False)):
        before = len(CHECK_BAD)
        model_verdict(prog, script(tmp, name, body + "echo 'LCMODEL verdict REJECTED' >&2" + held))
        added = CHECK_BAD[before:]
        del CHECK_BAD[before:]
        if bool(added) != want:
            fail(f"self-test: a compiler that {'gives an L015 no reason' if want else 'gives the reason when asked'} "
                 f"{'added no failure' if want else 'added ' + str(added)}")
    # What is compared under the switch: a compiler that reports a difference is a failure, and so is one that gives its
    # verdict with no check line, or with one in another form. One that compares and finds none is not.
    for name, said, want in (("differs.sh", held.replace("differ=0", "differ=1", 1), "at 1 of 1 heap edges"), ("mute.sh", "", "with no `LCMODEL check` line"),
                             ("drifts.sh", held.replace("edges=", "edge="), "this gate does not read"), ("holds.sh", held, "")):
        before = len(CHECK_BAD)
        got = model_verdict(prog, script(tmp, name, "echo 'LCMODEL verdict ACCEPTED' >&2" + said))
        added = CHECK_BAD[before:]
        with contextlib.redirect_stdout(io.StringIO()):
            rc = report([("probe.blz", got, "SAFE")], {}, what, time.time())
        del CHECK_BAD[before:]
        if got != "ACCEPTED" or bool(rc) != bool(want) or len(added) != bool(want) or want not in "".join(added):
            fail(f"self-test: a compiler whose check line is {name[:-3]!r} was read as {got}, added {added} and ended in {rc}")
    # (An answer that differs in a pass that is made again is no failure, and is counted.)
    for memo, early, passing in ((0, 0, 0), (1, 0, 0), (0, 1, 0), (0, 0, 1)):
        before = len(CHECK_BAD)
        check_counts(line.format(0, memo, early, passing) + "\n", "probe.blz")
        if len(EARLY) != early:
            fail(f"self-test: a check line with {early} early answers of a memo was counted as {len(EARLY)}")
        EARLY.clear()
        added = CHECK_BAD[before:]
        del CHECK_BAD[before:]
        if len(added) != memo + passing:
            fail(f"self-test: a check line with {memo} memo answers and {passing} passing lines that differ added {len(added)} failures")
    said_here = "LCMODEL L015\tf\tline 3\nLCMODEL verdict REJECTED bodies=1\n"
    for there, want in ((said_here.replace("bodies=1", "bodies=2"), 0), (said_here.replace("line 3", "line 4"), 1), (None, 1), ("LCMODEL verdict ACCEPTED\n", 1)):
        before = len(CHECK_BAD)
        asked_for(said_here, there, "probe.blz")
        added = CHECK_BAD[before:]
        del CHECK_BAD[before:]
        ASKED.pop()
        if len(added) != want:
            fail(f"self-test: a program that says {there!r} with every reading made added {len(added)} failures, not {want}")
    for said in ("LCMODEL why\tf\tline 3\t\n", "", "LCMODEL why\tf\tline 4\tfrees an arena destroyed before\n"):
        if not why_failures(f"LCMODEL L015\tf\tline 3\n{said}LCMODEL verdict REJECTED\n", "probe.blz"):
            fail(f"self-test: an L015 with no reason is not a failure ({said.strip() or 'no why line'})")
    if why_failures("LCMODEL L015\tf\tline 3\nLCMODEL why\tf\tline 3\tfrees an arena destroyed before\n", "probe.blz"):
        fail("self-test: an L015 with its reason is a failure")
    for known in ({}, {"probe.blz": ["ACCEPTED"] + row}):
        with contextlib.redirect_stdout(io.StringIO()):
            rc = report([("probe.blz", got, "UNSAFE")], known, what, time.time())
        if got != "ACCEPTED" or rc == 0:
            fail(f"self-test: an UNSAFE program the model ACCEPTS is not a failure (read as {got}, {len(known)} rows)")
    # A row whose issue is open is no failure; one whose issue is closed is, also beside an open one.
    for issues, want in (("#1", []), ("#2", ["#2 is CLOSED"]), ("#1 #3", ["#3 is NOT FOUND"])):
        with l015_soundness.stand_in_gh():
            got = unowned({"probe.blz": ["REJECTED", "SAFE", issues]}, {"cases": KNOWN, "grid": GRID_KNOWN}[what])
        if [g.split(": ")[2].split(",")[0] for g in got] != want:
            fail(f"self-test: a row that names {issues}, of which the first is open and the others are not, gave {got}")
    if what == "cases":
        # A limit on work: a compiler that works past it fails, one that waits as long does not.
        limit, LOOPS_S = LOOPS_S, 0.5
        try:
            for name, body, want in (("works.sh", "import time\nwhile time.process_time() < 1: pass", True), ("waits.sh", "import time; time.sleep(1)", False)):
                slow = script(tmp, name, f"python3 -c '{body}'; echo 'LCMODEL verdict ACCEPTED' >&2")
                with contextlib.redirect_stdout(io.StringIO()):
                    got = many_loops(slow, tmp)
                if bool(got) != want or (want and "s of CPU" not in got[0]):
                    fail(f"self-test: a compiler that {'works' if want else 'waits'} for a second, where half a second of CPU is the limit, gave {got}")
        finally:
            LOOPS_S = limit
        uaf = os.path.join(tmp, "uaf.blz")
        with open(uaf, "w") as fh:
            fh.write('fn main()\n    mut a = Arena.new(1024)\n    const s: string = "x".concat(&a, "y")\n    a.reset()\n'
                     '    println(s)\n    a.destroy()\nend\n')
        for p, want in ((uaf, "UNSAFE"), (prog, "SAFE")):
            got = ran(p, tmp, os.path.join(REPO, "build", "blitzc"), tmp)
            if got[0] != want:
                fail(f"self-test: a run of a program that is {want} was read as {got[0]} ({got[1]})")
        tasks_can_fire(tmp)
        for res in (("UNSAFE", "stale: x"), ("NO-RUN", "x")):
            if not truth_failures("x.blz", "SAFE", res):
                fail(f"self-test: a program labelled SAFE whose run is {res[0]} is not a failure")
        for text in ('test "a" rejects "x"\n    b\nend\ntest "a" rejects "x"\nend\n', 'test "a"\n    b\nend\n'):
            at, said = os.path.join(tmp, f"blocks{len(text)}.blz"), io.StringIO()
            with open(at, "w") as fh:
                fh.write(text)
            with contextlib.redirect_stdout(said), contextlib.suppress(SystemExit):
                if test_blocks(at):
                    fail("self-test: two blocks of one name were read as one")
            if ("two blocks named" in said.getvalue()) != (text.count("test ") == 2):
                fail(f"self-test: the blocks of {text!r} were not read as they must be: {said.getvalue()}")
        if truth_failures("x.blz", "SAFE", ("SAFE", "ran")) or not pin_failures({}):
            fail("self-test: a backed SAFE label failed, or a moved count did not")
        pins = os.path.join(tmp, "x.pins")
        for text, want in (("3 a\n0 b\n", 0), ("3 a\n", 1), ("2 a\n0 b\n", 1), ("3 a\n0 b\n1 c\n", 1), ("3 a\n0 b\n3 a\n", 1), ("x a\n0 b\n", 1), ("", 2)):
            with open(pins, "w") as fh:
                fh.write(text)
            if len(pin_failures({"a": 3, "b": 0}, pins)) != want:
                fail(f"self-test: the pinned counts {text!r} of 3 a and 0 b do not give {want} failure(s)")
    listed = os.path.join(tmp, "listed.known")
    for mod, want in (("ACCEPTED", True), ("NOT-JUDGED", False)):
        with open(listed, "w") as fh:
            fh.write("\t".join(["probe.blz", mod] + row) + "\n")
        refused = False
        with contextlib.redirect_stdout(io.StringIO()):
            try:
                read_known(listed, what)
            except SystemExit:
                refused = True
        if refused != want:
            fail(f"self-test: a row of an UNSAFE program the model says {mod} of was {'refused' if refused else 'read'}")


def main_cases(compiler):
    t0 = time.time()
    cases = all_cases()
    counts = {}
    for c in cases:
        counts[source_of(c)] = counts.get(source_of(c), 0) + 1

    def backed(case):
        at = case_program(case, tmp)
        return ("NO-RUN", "the project entry does not install") if at is None else ran(at[0], at[1], compiler, tmp)

    spent, since = [], [time.time()]

    def took(what):
        now = time.time()
        spent.append(f"{what} {now - since[0]:.0f} s")
        since[0] = now

    jobs = fanout_jobs(mb=WORKER_MB)
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(jobs) as ex:
        can_fire(tmp, "cases")
        # The longest compile of the run by far, and one process: beside the cases, not after them. The checks of
        # @kept count the CPU of this process's children (timed), so they wait until every other one has ended.
        every = lambda: own_source(compiler, BLITZ_LC_MODEL_ALWAYS="1")   # noqa: E731
        beside = ex.submit(every) if jobs >= OWN_BESIDE else None
        own_run = ex.submit(check_own_source, compiler, beside.result if beside else every)
        took("planted")
        res = list(ex.map(lambda c: judge_case(c, compiler, tmp), cases))
        took("verdicts")
        safe = sorted(c for c, t in cases.items() if t == "SAFE")
        runs = dict(zip(safe, ex.map(backed, safe)))
        took("runs of the safe")
        words = word_cases(compiler, tmp, ex)
        lies, counts["lc_model_false_decl"] = false_declarations(compiler, tmp, ex)
        words += middle_pointers(compiler, tmp, ex)
        took("the word, false declarations, pointers into the middle")
        words += any_order(compiler, cases, tmp, ex)
        words += any_numbers(compiler, cases, tmp, ex)
        took("other orders")
        words += lc_attack.gate(compiler, tmp, ex, ran)
        took("the attack families")
        said, own_bad = own_run.result()
        took("then waited for the compiler's own source")
        fixes = check_fixes(compiler)
        planted = check_types_agree(compiler, tmp) + check_addresses(compiler, tmp) + check_cut_short(compiler) + check_memo_planted(compiler, tmp) + check_types_by_number(compiler, tmp) + check_type_questions(compiler) + check_labels(compiler)
        kept = words + many_returns(compiler, tmp) + cleanup_chain(compiler, tmp) + many_loops(compiler, tmp) + many_in_a_row(compiler, tmp) + many_ways(compiler, tmp) + found_at(compiler, tmp) + fill_without_copy(compiler, tmp) + many_cleanups(compiler, tmp) + many_kept(compiler, tmp) + costly_frees(compiler, tmp) + kept_reasons(compiler, tmp) + exit_joins(compiler, tmp) + generic_readings(compiler, tmp)
        took("the checks that count CPU, one at a time")
    print(f"lc model time, {jobs} at once: {', '.join(spent)}")
    print(f"lc model builds: {len(asan_truth.UNITS)} with the runtime's object, {len(asan_truth.WHOLE)} whole")
    results = [(c, m, t) for (c, t), m in zip(cases.items(), res)]
    extra = pin_failures(counts) + kept + check_std_buffers() + check_arena_bytes() + check_sum_copy() + check_heap_readers() + check_summary_by_halves() + planted + fixes + own_bad + lies
    if said:
        print(said)
    for c in safe:
        extra += truth_failures(c, "SAFE", runs[c])
    print(f"lc model cases: {', '.join(f'{n} {k}' for k, n in sorted(counts.items()))}; {len(safe)} of them labelled SAFE,"
          f" {sum(1 for v in runs.values() if v[0] == 'SAFE')} backed by a run that reads no freed memory")
    print(f"lc model false declarations: {counts['lc_model_false_decl']} programs that read freed memory behind a declaration that is false, each accepted: nothing on the Blitz side tells them from safe ones (#1593, #1352, #1765, #1388)")
    print(f"lc model check: a finding of a body of std/ that only the whole reading has was told in {len(TOLD)} programs{': ' + ', '.join(sorted(TOLD)[:8]) if TOLD else ''}")
    print(f"lc model check: {sum(n for n, _ in EARLY)} answers of a call's memo were behind in a pass that is made again, in {len(EARLY)} programs{': ' + ', '.join(f'{w} ({n})' for n, w in sorted(EARLY, reverse=True)[:4]) if EARLY else ''}; one in any other pass fails")
    known = read_known(KNOWN, "cases")
    return report(results, known, "cases", t0, extra + unowned(known, KNOWN))


def main_grid(compiler, rows_only):
    import l015_grid as grid
    t0 = time.time()
    cells = grid.cells()[0]
    if len(cells) < 1000:
        fail(f"tools/l015_grid.py generates {len(cells)} cells")

    def one(c):
        cid, truth = grid.cell_id(c), grid.derive(c)[0]
        d = os.path.join(tmp, cid.replace("/", "_"))
        os.makedirs(d)
        files = grid.render(c)
        for n, s in files.items():
            with open(os.path.join(d, n), "w") as fh:
                fh.write(s)
        return cid, model_verdict("main.blz" if "main.blz" in files else next(iter(files)), compiler, d), "SAFE" if truth == "BOUNDARY" else truth

    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(fanout_jobs(mb=WORKER_MB)) as ex:
        can_fire(tmp, "grid")
        results = list(ex.map(one, cells))
    if rows_only:
        for cid, mod, truth in results:
            if mod not in NONE and differs(mod, truth):
                print("\t".join((cid, mod, truth)))
        return 0
    known = read_known(GRID_KNOWN, "grid")
    return report(results, known, "grid", t0, unowned(known, GRID_KNOWN))


def main():
    args = sys.argv[1:]
    grid, rows = "--grid" in args, "--rows" in args
    rest = [a for a in args if not a.startswith("-")]
    unknown = [a for a in args if a.startswith("-") and a not in ("--grid", "--rows")]
    if unknown or len(rest) > 1:
        fail(f"usage: lc_model_gate.py [--grid [--rows]] [compiler]; not understood: {' '.join(unknown or rest[1:])}")
    native = os.path.join(REPO, "build", "blitzc")
    compiler = os.path.abspath(rest[0] if rest else native)
    if not os.path.exists(compiler):
        fail(f"no compiler to ask: {compiler} does not exist")
    if not grid and not os.path.exists(native):
        fail("build/blitzc does not exist: the cases install a project entry of rosetta/ with it; run ./blitz.sh rebuild first")
    sys.exit(main_grid(compiler, rows) if grid else main_cases(compiler))


if __name__ == "__main__":
    main()
