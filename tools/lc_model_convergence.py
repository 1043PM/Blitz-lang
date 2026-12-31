#!/usr/bin/env python3
"""
HOW MANY UNSAFE PROGRAMS DOES THE LIFETIME MODEL ACCEPT? A share, over programs
drawn at random, that a fix of one known hole does not move by itself.

WHY. A manifest of known holes says whether each is closed. It cannot say how
many are left, and "the model converges on soundness" is a claim about those.
This draws programs that combine the features a lifetime depends on
(tools/lc_convergence_gen.py), RUNS each to know whether it reads freed memory,
and prints what share of the ones that do is accepted by the model
(BLITZ_LC_MODEL=1) and by the shipped checker. Measured again after a change,
by the same rule, it says where the model is going. (The shipped checker is what
the same compiler says without the variable: a walk of its own until #902, and
since then the model with the local rules beside it.)

TWO SETS, every run. The `yardstick` is one fixed seed: two compilers are
compared on the same programs. The `fresh` set is a seed nobody has seen: a
model made to pass the yardstick shows as a gap between the two, so the fresh
share is the one to believe. The yardstick's programs are named by a hash of
their text (YARD); a generator that changed says so out loud.

HOW LARGE. --unsafe N draws fresh programs until N UNSAFE ones are distinct up
to names, and not in the yardstick: 0 accepted of 10,000 says below 0.03% at
95%, and 0 of 100,000 below 0.003%. Such a run keeps counts and the few rows
worth reading, deletes each program once it is judged, and writes its state
after every chunk: stopped at any point, it goes on from its last whole chunk
when the same command is given again (the same --out; without --seed the seed is
the one it drew). It refuses to go on under another compiler, std/ or lib/,
another C compiler or another version of this tool: the halves would not be one
set.

THE TRUTH IS A RUN. A program is built with the lifetime family ablated, under
AddressSanitizer, as tools/lc_model_gate.py builds its own (the same flags, the
same pattern of a freed read), by gcc and by clang, because C leaves the order
of a call's arguments to the compiler. It runs on every input that can change
its path. UNSAFE: some run read freed memory (`freed`), used a destroyed arena
(`dead_handle`), read through a word it found in memory nobody had stored in
(`unwritten`: the program itself says that the word is not null, #1702), or was
stopped because an Error's message is in an arena its
exit frees (`error_text`: the runtime says there that the checker should have
rejected the program). SAFE: every run of every input ended clean. A program with the word `unkept`
(src/lc_model.blz, "the word `unkept`") has a third truth, the word's: it read freed memory,
and what it read is what the word answers for, so its author has answered for
it, and the compiler is to accept it. A second run says so: that of its twin, the
same program with what the word answers for made in an arena that nothing frees,
which ends clean (Truth.whose). Where the twin fails too, the program is UNSAFE.
It is in a column of its own and in no share. Anything else is UNCLEAR, counted and printed by its reason. The truth is the program's, not a
compiler's: it is run as the first --tree that emits it built it (the measured
trees first, the base last; the row's `tree`), and does not build only when no
tree emits it; trees whose C differs are each run, and runs that disagree on SAFE
or UNSAFE are said (`trees_disagree`), never taken, and count against every
model's conditions whatever it says, as a program that does not build does,
unless a measurement settles them: when only the --base's C is UNSAFE, the
program is SAFE if each measured tree's C runs its TWIN (the same row with its
read moved past the free) UNSAFE by every C compiler (#1471), or if each measured
tree's runtime, traced, REFUSES the std/ operation the base's C read freed memory
in, at the same line of the program (#1473), or if the base's C found an old word
in memory nobody stored in where every measured tree's C found null (#1702). The report lists
each disagreement and what settled it; --rejudge settles them again for a run
already on disk, measured by the same trees, whatever version of this tool made it. A run is asked again only past a
time limit, and where the C library itself failed to start. Before measuring,
the planted programs (PLANTED) must each be called what they are.

AN ANSWER is one verdict from a compiler that then ended by accepting or with a
diagnostic. No verdict, two that differ, or one before a crash is `no answer`:
in a column of its own, and in no share.

WHAT IT PRINTS. The headline share with its 95% interval (Wilson) over the
programs drawn at random, the `pairs` family apart (a census, not a sample);
every verdict by family; each axis value; how well the pairs of values are
covered; the pairs no program here holds, the ones the language forbids apart
from the ones not written; and the CAUSES (tools/lc_convergence_shrink.py): each
accepted unsafe program is shrunk to a smallest form, and forms are grouped by
the features left in them, a form that has a simpler form's features and more
under the simpler one. So the groups are a low count of the causes: two causes
in one group come apart when the first is fixed.

THE CONDITIONS the model was asked before it replaced the shipped checker (issue
#902) come last, MET or NOT MET, each with its number. An unsafe program
accepted anywhere in the run fails a round; so does one with no answer, one that
does not build, and one accepted whose run gave no truth. A program whose failure
is the word's asks an answer, whichever (one refused is a loss to who writes it,
and is printed), and a refusal of the same program with every free written plain. The safe programs are
compared with the compiler --base names, and both must answer on all.

WHAT A LOW SHARE DOES NOT SAY. A verdict is one bit, so a program refused for a
reason of its own hides a hole in the rest of it; the share of SAFE programs
refused, printed beside, says how thick that cover is. A feature no family has
is not measured: docs/ai/CLI.md lists them. Nothing here is a proof of soundness.

    tools/lc_model_convergence.py --out DIR                         # this checkout's compiler
    tools/lc_model_convergence.py --out DIR --tree old=A --tree new=B
    tools/lc_model_convergence.py --out DIR --tree old=A --tree new=B --base old --unsafe 10000
    tools/lc_model_convergence.py --out DIR --only fresh --n 0,20000,0 --shrink 0
    tools/lc_model_convergence.py --out DIR --only fresh --n 2000,0,0 --force carrier=pair_field --force form=two:1
    tools/lc_model_convergence.py --out DIR --tree old=A --tree new=B --base old --rejudge
    tools/lc_model_convergence.py --self-test                       # in `blz check`; --self-test STAGE asks one of its stages alone

It is a measurement, not a gate: it exits 0 whatever the share. It exits 1 when
its own truth side fails its planted programs, and when more than one program in
a thousand does not build (UNBUILT).
"""
import argparse
import contextlib
import fcntl
import hashlib
import io
import itertools
import json
import math
import os
import random
import re
import resource
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import types
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "tools"))
import asan_truth  # noqa: E402
import l015_soundness as sound  # noqa: E402
import lc_convergence_gen as gen  # noqa: E402
import lc_convergence_shrink as shrink  # noqa: E402

FAMILY = set(sound.ABLATE.split(",")) | {"E_UNKEPT_NOOP"}        # ... and what the lifetime check says of a word that answers for nothing
CODE_RE = re.compile(r"(?m)^(?:[\w ]+ at \S+: )?(E_[A-Z0-9_]+|[LTNEVCR]\d{3}(?:-[A-Z])?): ")
VERDICTS = ("ACCEPTED", "REJECTED", "NOT-JUDGED")       # what the model answers; TIMEOUT and NO-VERDICT are no answer
VERDICT_RE = re.compile(r"^LCMODEL verdict\b *(\S*)", re.M)
# A `test` block's stop is the same report behind the name of the test.
STOP = r"^(?:.*\bFAILED: )?"
DEAD_RE = re.compile(STOP + r"stale: .* at .* uses .*, which (?:was destroyed|moved out of it) at ", re.M)
STALE_RE = re.compile(STOP + r"stale: ", re.M)
# The runtime's own report of an Error's text it could not keep: the checker should have rejected the program.
ERROR_TEXT_RE = re.compile(STOP + r"error text: .*a compiler defect", re.M)
# What a program says of a place that nothing was stored in, whose word is not null (`keep=unwritten`), and the stop of a
# read through such a word: ASan's fill of new memory is no address, and no length.
OLD_RE, WILD_RE = re.compile(rf"^{gen.OLD}$", re.M), re.compile(r"AddressSanitizer: (?:SEGV|allocation-size-too-big)\b")
UNSET_RE = re.compile(rf"^{gen.UNSET}$", re.M)
OLD_WORD, NULL_WORD = ", past an old word in memory nobody stored in", "memory nobody stored in is null"
# The one failure of a program's start that is the machine's: the C library's, under load.
RSEQ_RE = re.compile(r"^Fatal glibc error: rseq registration failed", re.M)
BATCH = shrink.BATCH
WORDS = gen.ANSWERED
COMPILE_LIMIT, CC_LIMIT, RUN_LIMIT = 60, 240, 5
# How often a run is made again that a loaded machine may have stopped: past RUN_LIMIT, or at its start (RSEQ_RE). It is no
# fact of the program; anything else is.
LOST = {"timeout": 1, "rseq": 3}
KB = 1024


def capped(kb):
    def set_limits():
        resource.setrlimit(resource.RLIMIT_AS, (kb * KB, kb * KB))
        resource.setrlimit(resource.RLIMIT_FSIZE, (256 * KB * KB, 256 * KB * KB))
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    return set_limits


def run_capped():
    """A program under AddressSanitizer reserves its shadow, so its address space cannot be the cap: its memory is
    (ASAN_OPTIONS' hard_rss_limit_mb), with its time and its output."""
    resource.setrlimit(resource.RLIMIT_CPU, (RUN_LIMIT, RUN_LIMIT + 1))
    resource.setrlimit(resource.RLIMIT_FSIZE, (KB * KB, KB * KB))
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def call(argv, cwd, env, limit, setup, stdin=""):
    """(code, stderr + stdout), or (None, "") past the time limit. What it prints goes to files, where the limit that
    @setup sets on a file's size stops one that prints without end."""
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        try:
            rc = asan_truth.held(argv, limit, cwd=cwd, env=env, input=stdin.encode(), stdout=out, stderr=err, preexec_fn=setup).returncode
        except subprocess.TimeoutExpired:
            return None, ""
        said = []
        for fh in (err, out):
            fh.seek(0)
            said.append(fh.read().decode(errors="replace"))
    return rc, "\n".join(said)


def hashed(paths):
    h = hashlib.sha256()
    for p in paths:
        with open(p, "rb") as fh:
            h.update(hashlib.sha256(fh.read()).digest())
    return h.hexdigest()[:16]


class Tree:
    """One compiler, run from its own checkout: it resolves std/ from the working directory first."""

    def __init__(self, name, root):
        self.name, self.root = name, os.path.abspath(root)
        self.bin = os.path.join(self.root, "build", "blitzc")
        if not os.access(self.bin, os.X_OK):
            sys.exit(f"✗ {name}: no compiler at {self.bin}")
        self.sum = self.hash()

    def hash(self):
        """The compiler, its std/ and its lib/."""
        return hashed([self.bin] + [os.path.join(d, f) for sub in ("std", "lib") for d, _, fs in sorted(os.walk(os.path.join(self.root, sub))) for f in sorted(fs)])

    def unchanged(self):
        if self.hash() != self.sum:
            sys.exit(f"✗ {self.name}: {self.root} changed while it was measured (its compiler, its std/ or its lib/), so the run is of no one compiler")

    def env(self, **more):
        env = {k: v for k, v in os.environ.items() if not k.startswith("BLITZ_")}
        return dict(env, BLITZ_HOME=self.root, **more)

    def judge(self, path):
        """What the model says of the program, and what the shipped checker does: {model, shipped, codes}."""
        rc, out = call([self.bin, path, "/dev/null"], self.root, self.env(BLITZ_LC_MODEL="1", BLITZ_ABLATE="quiet,E_UNKEPT"), COMPILE_LIMIT, capped(6000000))
        if rc is None:
            return {"model": "TIMEOUT", "shipped": "TIMEOUT", "codes": []}
        said, codes = set(VERDICT_RE.findall(out)), sorted(set(CODE_RE.findall(out)))
        # A compiler ends by accepting or with a diagnostic. One that ended otherwise died, whatever it printed first.
        ended = rc == 0 or (rc == 1 and bool(codes))
        model = said.pop() if ended and len(said) == 1 else ""
        shipped = "NO-VERDICT" if not ended else "ACCEPTED" if rc == 0 else "REFUSED" if set(codes) - FAMILY else "REJECTED"
        return {"model": model if model in VERDICTS else "NO-VERDICT", "shipped": shipped, "codes": codes, "said": "" if model in VERDICTS else f"exit {rc}: {out.strip()[:300]}"}

    def emit(self, path, out_c, flags=()):
        """The C of the program with the lifetime family off, built with @flags: what the compiler said when it emits
        none, else None."""
        rc, out = call([self.bin, "run", path, out_c, *flags], self.root, self.env(BLITZ_ABLATE="quiet," + sound.ABLATE), COMPILE_LIMIT * 4, capped(6000000))
        return None if rc == 0 and os.path.exists(out_c) else (out.strip()[:400] or "no output")


# ── Truth: the run ──────────────────────────────────────────────────────────
# The builds, their flags, the ASan options and the rule are tools/asan_truth.py's; a run here adds a memory cap.
ASAN_EXTRA = "hard_rss_limit_mb=1024"


# A SEGV in the first page of memory.
NULL_RE = re.compile(r"AddressSanitizer: SEGV on unknown address 0x0*[0-9a-f]{1,3}\b")


def taken_away(out, frames):
    """Whether the ASan report @out, its first stack @frames (stack_of), is of the runtime's free of an arena whose handle
    was emptied while that free ran: a null address used by Arena_reset itself. It asks as it begins that the arena has a
    chunk (__blitz_arena_live), so one it finds null later was moved out by a cleanup it ran. Nothing freed is read there, and
    the program is not safe: its truth is UNCLEAR. Any other crash is `stopped`, and is one to look at."""
    return bool(NULL_RE.search(out) and frames and frames[0][0] == "Arena_reset" and os.path.basename(frames[0][1]) == "preamble.h")


UNSAFE = ("freed", "dead_handle", "error_text", "unwritten")        # the reports that make a program unsafe, the first one met standing for it


def one_file(programs):
    """One program that runs the one of @programs it is asked for, each behind its own names (Truth.batch)."""
    src, main = [], []
    for i, p in enumerate(programs):
        src.append(p.text(f"p{i}"))
        main.append(f"    if n == {i}\n        p{i}_main(g % 2 == 1, (g / 2) % 2 == 1)\n    end")
    src.append("fn main()" + gen.EFFECTS + "\n    const w: i64 = (Stdin.readLine(ambient, 16) ?? \"0\").toInt() ?? 0\n"
               "    const n: i64 = w / 10\n    const g: i64 = w % 10\n" + "\n".join(main) + "\nend\n")
    whole = "\n".join(src)
    return gen.imports(whole) + whole


class Truth:
    """Runs programs built with the lifetime family ablated, under AddressSanitizer, as tools/lc_model_gate.py does
    (its ablation list, its pattern of a freed read), on every input and by every build tools/asan_truth.py makes,
    read by its rule.

    A program's truth is the program's, not a compiler's: every tree is asked for its C, in the order given (main()
    puts the measured trees first and the base last), and the program is run as the first tree that emits it built it
    (the row's `tree`). It does not build (no_build) only when no tree emits C that compiles. A tree that stops where
    another emits is a fact about that tree (the row's `stopped`). Trees whose C and runtime are byte for byte the same
    build the same program, run once; where they differ, each is run, and a program whose runs disagree on SAFE or
    UNSAFE says so (kind trees_disagree) rather than taking either, each tree's truth in the run's `split`, until a
    measurement settles it (Truth.resolved).

    @base names the older tree, the one the others are measured against (main()'s --base)."""

    def __init__(self, trees, work, jobs, base=None):
        self.trees, self.work, self.base = list(trees), work, base
        self.ccs = asan_truth.compilers()
        self.versions = [subprocess.run([c, "--version"], capture_output=True, text=True, errors="replace").stdout.split("\n")[0] for c in self.ccs]
        self.runtime = {t.name: hashed([os.path.join(r, f) for r, _, fs in sorted(os.walk(os.path.join(t.root, "lib"))) for f in sorted(fs)]) for t in self.trees}
        os.makedirs(work, exist_ok=True)

    def build(self, src, d, trees=None, flags=()):
        """[(the trees that built it, [(cc, the binary)])], one for each different C and runtime, the first tree's
        first; with {tree: what stopped it} for the trees that built nothing. No build at all: ([], stopped). @trees
        are the ones asked, every tree by default; @flags, the compiler's (a trace, say)."""
        path = os.path.join(d, "p.blz")
        with open(path, "w") as fh:
            fh.write(src)
        with open(os.path.join(d, "lcv.h"), "w") as fh:
            fh.write(gen.HEADER)
        built, stopped, seen = [], {}, {}
        for i, tree in enumerate(trees or self.trees):
            out_c = os.path.join(d, f"p{i}.c")
            said = tree.emit(path, out_c, flags)
            if said:
                stopped[tree.name] = "refused: " + said
                continue
            with open(out_c, "rb") as fh:
                key = (hashlib.sha256(fh.read()).hexdigest(), self.runtime[tree.name])
            if key in seen:
                seen[key][0].append(tree.name)
                continue
            exes, why = asan_truth.build(out_c, os.path.join(d, f"p{i}"), includes=(os.path.join(tree.root, "lib"), d),
                                         debug="-g1", timeout=CC_LIMIT, cwd=d, setup=capped(6000000))
            if exes is None:
                stopped[tree.name] = why[:400]
            if exes:
                seen[key] = ([tree.name], exes)
                built.append(seen[key])
        return built, stopped

    def judged(self, built, stopped, d, inputs, prefix="", ends=False):
        """The program's truth from each build of it (Truth.build): the first's, unless two disagree on SAFE or UNSAFE."""
        got = [(names, self.program(exes, d, inputs, prefix, ends)) for names, exes in built]
        out = dict(got[0][1], tree=got[0][0][0], runs=sum(g["runs"] for _, g in got))
        if stopped:
            out["stopped"] = {t: why[:200] for t, why in stopped.items()}
        said = {g["truth"] for _, g in got} & {"SAFE", "UNSAFE"}
        if len(said) > 1:
            out.update(truth="UNCLEAR", kind="trees_disagree", split={n: g["truth"] for names, g in got for n in names},
                       kinds={n: g["kind"] for names, g in got for n in names}, words={n: g.get("word") for names, g in got for n in names},
                       why="; ".join(f"{', '.join(names)}: {g['truth']} {g['kind']} {g['why'][:120]}".strip() for names, g in got))
        return out

    def resolved(self, run, P, name):
        """@run, the truth of the program @P, with a disagreement of the trees' C settled where a measurement settles it,
        never by taking the newer tree's word. It is settled only when the older tree's (@base) C alone is UNSAFE and
        every measured tree's C runs it clean, and then by one of three measurements of the measured trees' own runs:
        - a twin (#1471): every measured tree's C runs the twin UNSAFE by every C compiler (lc_convergence_gen.twin: the
          program with its read moved past the free), so that C shows the freed read where the program has one;
        - a refusal (#1473): where the older C's freed read is inside an operation the program asks of std/ at one of
          its lines, every measured tree's runtime refuses that operation at that line every time it is asked there, by
          its trace's records (Truth.refusal), so the measured tree saw the event the older C mishandled, and did not miss it.
        - memory that is cleared (#1702): the older C's program said, before its report, that it found an old word in memory
          nobody had stored in, and every measured tree's C ran the same program saying that it found null there: the
          address the older C read through is one the measured tree's runtime does not hand out.
        In each case the older C's report is the older tree's own defect. Otherwise it stays UNCLEAR, the reasons first
        in its why: no base, a measured tree's C the unsafe one, a measured run not SAFE, no twin or a twin some
        measured C runs clean, and no refusal at the older report's line."""
        if run.get("kind") != "trees_disagree":
            return run
        split, base, older = run["split"], self.base, kind_of(run, self.base)
        measured = [t for t in split if t != base]
        mine = [t for t in measured if split[t] == "UNSAFE"]
        twin, why = gen.twin(P)
        if base is None:
            first = "no --base names the older tree"
        elif mine:
            first = f"{', '.join(mine)}'s C is the unsafe one, and the measured tree's own C is not overruled"
        elif split.get(base) != "UNSAFE":
            first = f"the older tree {base} built none of the C that is UNSAFE"
        elif any(split[t] != "SAFE" for t in measured):
            first = "; ".join(f"{t}'s run of it is {split[t]}" for t in measured if split[t] != "SAFE")
        else:
            first = None
        if first:
            return dict(run, why=f"unresolved, {first}: {run['why']}", unresolved=first, was=run["why"])
        if not why and older is None:
            why = f"the kind of {base}'s report is not known, so no twin can be asked to show the same"
        words = run.get("words", {})
        if words.get(base) == "old" and all(words.get(t) == "null" for t in measured):
            return dict(run, truth="SAFE", kind="clean", why="", resolved={"older": base, "was": run["why"], "cleared": measured})
        shown, runs = {}, run["runs"]
        for t in measured if not why else ():
            got, stopped, n = self.twin_runs(next(x for x in self.trees if x.name == t), twin.text(), os.path.join(self.work, name + "twin"))
            runs += n
            if stopped:
                why = f"its twin does not build by {t}: {stopped[:200]}"
                break
            if not got:
                why = f"no C compiler ran its twin by {t}"
                break
            clean = [f"{cc} {g['truth']} {g['kind']}" for cc, g in got.items() if g["truth"] != "UNSAFE" or g["kind"] != older]
            if clean:
                why = f"{t}'s C runs its twin {', '.join(clean)}, not UNSAFE {older} as {base}'s C runs the program, so it may hide the read {base}'s C shows"
                break
            shown[t] = {cc: g["why"][:160] for cc, g in got.items()}
        if not why:
            return dict(run, truth="SAFE", kind="clean", why="", runs=runs,
                        resolved={"older": base, "was": run["why"], "twin": twin.text(), "shown": shown})
        refused, not_refused, n = self.refusal(P.text(), base, measured, os.path.join(self.work, name + "refused"))
        runs += n
        if refused:
            return dict(run, truth="SAFE", kind="clean", why="", runs=runs,
                        resolved={"older": base, "was": run["why"], "refused": refused})
        why = f"{why}, and {not_refused}"
        return dict(run, why=f"unresolved, {why}: {run['why']}", unresolved=why, was=run["why"], runs=runs)

    def whose(self, runs, programs, name):
        """@runs, the truths of @programs, with the failures that are the word's told from the others. The word `unkept` is
        its author's: a program that reads freed memory is one to accept where what it reads is what the word answers for
        (IDIOMS.md, "What the word answers for"), and the run does not say which that is. The twin does (gen.lasting): the
        same program with what the word answers for made in an arena that nothing frees. Where it runs clean, that keep is
        what failed, and the truth is the word's; where it fails too, something else is read after its free, and the program is
        UNSAFE. A twin with no truth leaves its program without one."""
        ask = [(i, gen.lasting(P)) for i, (r, P) in enumerate(zip(runs, programs)) if r["truth"] == "UNSAFE"]
        ask, out = [(i, T) for i, T in ask if T], list(runs)
        for (i, _), g in zip(ask, self.batch([T for _, T in ask], name + "w") if ask else ()):
            r = dict(runs[i], runs=runs[i]["runs"] + g["runs"])
            out[i] = dict(r, truth=WORDS) if g["truth"] == "SAFE" else dict(r, twin=g["why"][:160]) if g["truth"] == "UNSAFE" else \
                dict(r, truth="UNCLEAR", kind="whose", why=f"{r['kind']}, and the twin that would say whose has no truth: {g['kind']} {g['why'][:160]}")
        return out

    def refusal(self, text, base, measured, d):
        """({op, at, input, records: {tree: the refusal}}, None, runs) when the older tree's C (@base) reads freed memory
        inside a std/ operation the program @text calls at one of its lines, and every tree of @measured, built traced
        (--trace=concurrency), refuses that operation at that line on the same input every time the program asks it
        there, by every C compiler (refuses): a `refused` record whose op the std/ function's name ends in and whose `at`
        is that line, and no record of that op made there. Else (None, what is missing, runs). The older report
        is read from its own access stack, never from the measured run's clean exit."""
        trees = {t.name: t for t in self.trees}
        if base not in trees or any(t not in trees for t in measured):
            return None, "no refusal is asked: a tree the trees' C split on is not one of this run's", 0
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)
        try:
            return self.refused_in(text, trees[base], [trees[t] for t in measured], d)
        finally:
            shutil.rmtree(d, ignore_errors=True)

    def refused_in(self, text, older, measured, d):
        program, runs = os.path.join(d, "p.blz"), 0
        built, stopped = self.build(text, d, [older])
        if not built:
            return None, f"the older tree {older.name} does not build it again: {stopped.get(older.name, '')[:200]}", 0
        found = None
        for cc, exe in built[0][1]:
            for g in inputs_of(text):
                rc, out = call([exe], d, asan_truth.env(ASAN_EXTRA), RUN_LIMIT, run_capped, f"{g}\n")
                runs += 1
                op, at = operation(stack_of(out, exe), program)
                if at:
                    found = (cc, g, op, at)
                    break
            if found:
                break
        if not found:
            return None, f"no run of {older.name}'s C reports a freed read at a line of the program", runs
        cc, g, op, at = found
        if op is None:
            return None, f"{older.name}'s C reads freed memory at {short_site(at)} in no std/ operation the program calls there", runs
        got = {}
        for tree in measured:
            built, stopped = self.build(text, d, [tree], ("--trace=concurrency",))
            if not built:
                return None, f"{tree.name} does not build it traced: {stopped.get(tree.name, '')[:200]}", runs
            for cc2, exe in built[0][1]:
                trace = os.path.join(d, f"trace.{tree.name}.{cc2}")
                rs, lost, n = traced(exe, d, trace, f"{g}\n")
                runs += n
                hit, nay = refuses(rs, op, at) if lost is None else (None, lost)
                if hit is None:
                    return None, f"{tree.name}'s runtime ({cc2}, input {g}) {nay}", runs
                got.setdefault(tree.name, hit)
        return {"op": op, "at": short_site(at), "input": g, "older_cc": cc, "records": got}, None, runs

    def twin_runs(self, tree, text, d):
        """({cc: truth}, None, runs) of @text built by @tree alone and run on every input by each C compiler apart, or
        (None, what stopped its build, 0)."""
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)
        built, stopped = self.build(text, d, [tree])
        got = {cc: self.program([(cc, exe)], d, inputs_of(text)) for cc, exe in built[0][1]} if built else None
        shutil.rmtree(d, ignore_errors=True)
        return got, stopped.get(tree.name), sum(g["runs"] for g in (got or {}).values())

    @staticmethod
    def no_build(stopped):
        return {"truth": "UNCLEAR", "kind": "no_build", "why": "no tree emits it: " + "; ".join(f"{t}: {why[:300]}" for t, why in stopped.items()), "runs": 0}

    @staticmethod
    def one_run(exe, d, stdin):
        rc, out = call([exe], d, asan_truth.env(ASAN_EXTRA), RUN_LIMIT, run_capped, stdin)
        if rc is None or rc == -signal.SIGXCPU:
            return "timeout", "no end"
        m = DEAD_RE.search(out)
        if m:
            return "dead_handle", m.group(0)[:160]
        m = sound.READS_FREED_RE.search(out) or STALE_RE.search(out)
        if m:
            return "freed", out[m.start():].splitlines()[0][:160] + OLD_WORD * bool(OLD_RE.search(out))
        m = ERROR_TEXT_RE.search(out)
        if m:
            return "error_text", m.group(0)[:160]
        if OLD_RE.search(out) and WILD_RE.search(out):
            return "unwritten", "a read through a word" + OLD_WORD
        if RSEQ_RE.search(out):
            return "rseq", "the C library's own start failed"
        if NULL_RE.search(out) and taken_away(out, stack_of(out, exe)):
            return "taken_away", "the arena's handle was emptied while its free ran"
        if rc != 0:
            lines = [l for l in out.splitlines() if l.strip()]
            return "stopped", f"exit {rc}: " + next((l for l in lines if "ERROR" in l or ":" in l), "")[:160]
        return "clean", NULL_WORD * bool(UNSET_RE.search(out))

    def program(self, exes, d, inputs, prefix="", ends=False):
        """{truth, kind, why, runs}: UNSAFE when one run reads freed memory, uses a dead arena or loses an Error's text
        to a free, SAFE only when every run of every input ended clean, UNCLEAR otherwise — tools/asan_truth.py's rule
        on each input, over every build. `word` is what the program found in memory nobody stored in, when it says so: old
        before the report that makes it UNSAFE, or null in a run that ended clean. With @ends, a run that does not end settles it: an edit that took a
        loop's way out is asked once, and not twice on every input by both compilers."""
        runs, seen, cleared = 0, {}, False
        for g in inputs:
            stdin = f"{prefix}{g}\n"

            def runner(cc, exe):
                nonlocal runs
                k, why = self.one_run(exe, d, stdin)
                runs += 1
                for _ in range(LOST.get(k, 0)):
                    if k in ("timeout", "rseq") and not (ends and k == "timeout"):
                        k, why = self.one_run(exe, d, stdin)
                        runs += 1
                return cc, k, why

            # A run that does not end stops the builds after it too, where @ends says it settles the program.
            _, _, made = asan_truth.judge(exes, lambda r: r[1] in ("freed", "dead_handle", "unwritten") or (ends and r[1] == "timeout"),
                                          lambda r: r[1] == "clean",
                                          d, RUN_LIMIT, runner=runner)
            for cc, k, why in made:
                if ends and k == "timeout":
                    return {"truth": "UNCLEAR", "kind": k, "why": why, "runs": runs}
                seen.setdefault(k, f"{cc}, input {g}: {why}")
                cleared = cleared or k == "clean" and bool(why)
        for k in UNSAFE:
            if k in seen:
                return {"truth": "UNSAFE", "kind": k, "why": seen[k], "runs": runs, **({"word": "old"} if seen[k].endswith(OLD_WORD) else {})}
        bad = sorted((k for k in seen if k != "clean"), key="taken_away".__eq__)        # a crash nobody knows is told first
        if bad:
            return {"truth": "UNCLEAR", "kind": bad[0], "why": seen[bad[0]], "runs": runs}
        return {"truth": "SAFE", "kind": "clean", "why": "", "runs": runs, **({"word": "null"} if cleared else {})}

    def single(self, text, name="one", ends=False):
        d = os.path.join(self.work, name)
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)
        built, stopped = self.build(text, d)
        if not built:
            shutil.rmtree(d, ignore_errors=True)
            return self.no_build(stopped)
        out = self.judged(built, stopped, d, inputs_of(text), ends=ends)
        shutil.rmtree(d, ignore_errors=True)
        return out

    def batch(self, programs, name, ends=False):
        """[truth] of programs put in one file, each behind its own names: one C compile for all of them. A batch
        that does not build is split until the program that stops it stands alone."""
        if len(programs) == 1:
            return [self.single(programs[0].text(), name, ends)]
        tests = [i for i, p in enumerate(programs) if p.cases]
        if tests:                 # a test's entry is the compiler's, so each is a file of its own
            rest = [p for p in programs if not p.cases]
            got = iter(self.batch(rest, name, ends) if rest else [])
            return [self.single(p.text(), name, ends) if p.cases else next(got) for p in programs]
        d = os.path.join(self.work, name)
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)
        built, stopped = self.build(one_file(programs), d)
        if stopped:       # a tree that stops on one program of the batch is asked of each program alone, so it emits the rest
            shutil.rmtree(d, ignore_errors=True)
            h = len(programs) // 2
            return self.batch(programs[:h], name + "l", ends) + self.batch(programs[h:], name + "r", ends)
        out = [self.judged(built, stopped, d, inputs_of(p.text()), str(i), ends) for i, p in enumerate(programs)]
        shutil.rmtree(d, ignore_errors=True)
        return out


FRAME_RE = re.compile(r"^\s*#(\d+) 0x[0-9a-f]+ .*\((.+?)\+(0x[0-9a-f]+)\)")


def stack_of(out, exe):
    """[(function, file, line)] of the access an AddressSanitizer report @out is about (its first stack), innermost
    first, a call inlined into another a frame of its own: read from @exe's own line table by addr2line, since this
    ASan's symbolizer reads none of a -g1 build. A return address is looked up one byte back, inside its call.
    A function of the runtime has its C name, whose linker's name (`__blitz_rt_<name>`) is the one clang's table holds;
    a function of the program's has `__blitz_own_<name>` in C (src/codegen_reach.blz), and is given by its name here.
    [] when @out holds no report, or its stack has no frame of @exe."""
    i = out.find("ERROR: AddressSanitizer")
    if i < 0:
        return []
    addrs, started = [], False
    for line in out[i:].splitlines()[1:]:
        m = FRAME_RE.match(line)
        if not m:
            if started:
                break
            continue
        started = True
        if os.path.realpath(m.group(2)) == os.path.realpath(exe):
            addrs.append(hex(int(m.group(3), 16) - (1 if m.group(1) != "0" else 0)))
    if not addrs:
        return []
    r = subprocess.run(["addr2line", "-a", "-f", "-i", "-e", exe, *addrs], capture_output=True, text=True)
    frames, lines, k = [], r.stdout.splitlines(), 0
    while k < len(lines):           # an address, then a function and its file:line for each call inlined there
        if lines[k].startswith("0x"):
            k += 1
            continue
        fn, loc = lines[k].removeprefix("__blitz_rt_").removeprefix("__blitz_own_"), lines[k + 1] if k + 1 < len(lines) else ""
        k += 2
        f, _, ln = loc.split(" ")[0].rpartition(":")
        if ln.isdigit():
            frames.append((fn, f, int(ln)))
    return frames


def operation(frames, program):
    """(the std/ function the program called, "file:line" of the program where it called it): the first of @frames in
    @program, and the frame inside it, None where that is no std/ function's. (None, None) where no frame is in
    @program."""
    for i, (fn, f, ln) in enumerate(frames):
        if os.path.realpath(f) == os.path.realpath(program):
            inner = frames[i - 1] if i else None
            std = inner is not None and f"{os.sep}std{os.sep}" in inner[1]
            return (inner[0] if std else None), f"{f}:{ln}"
    return None, None


def short_site(at):
    """@at with its file's name only: the path of a run's scratch directory says nothing."""
    f, _, ln = at.rpartition(":")
    return f"{os.path.basename(f)}:{ln}"


def records(trace):
    """The JSON records of the trace file @trace; [] when the run wrote none."""
    try:
        with open(trace) as fh:
            lines = fh.read().splitlines()
    except OSError:
        return []
    out = []
    for line in lines:
        try:
            out.append(json.loads(line))
        except ValueError:
            pass
    return out


def traced(exe, d, trace, stdin):
    """(the records of a run of @exe that writes the trace file @trace, None, the runs made), or (None, why, runs) where the
    machine let none end (LOST): a trace such a run left says nothing of what the runtime refuses."""
    left, runs = dict(LOST), 0
    while True:
        if os.path.exists(trace):
            os.unlink(trace)
        rc, out = call([exe], d, asan_truth.env(ASAN_EXTRA, BLITZ_TRACE_FILE=trace), RUN_LIMIT, run_capped, stdin)
        runs += 1
        k = "timeout" if rc is None or rc == -signal.SIGXCPU else "rseq" if RSEQ_RE.search(out) else None
        if k is None:
            return records(trace), None, runs
        if not left[k]:
            return None, f"ended no run when it was traced ({k}, {runs} runs)", runs
        left[k] -= 1


def executes(r, op, at):
    """Whether the trace record @r is an execution of the std/ function @op (its C name, `Channel_<T>_send`) at the
    program's line @at, made or refused: a record of the operation whose Blitz name @op ends in, at that file and line."""
    if not isinstance(r, dict) or not isinstance(r.get("op"), str) or not isinstance(r.get("at"), str):
        return False
    f, _, ln = r["at"].rpartition(":")
    g, _, ln2 = at.rpartition(":")
    return op.endswith("_" + r["op"]) and ln == ln2 and os.path.realpath(f) == os.path.realpath(g)


def refuses(rs, op, at):
    """(the refusal, None) when the runtime whose trace records are @rs refused the std/ function @op at the program's
    line @at every time the program asked it there, and at least once; else (None, why not). Which execution of the line
    the older C read freed memory in is not known, so one the runtime made is one it may have made unsafely."""
    ex = [r for r in rs if executes(r, op, at)]
    made = [r for r in ex if not r.get("refused")]
    if not ex:
        return None, f"refuses no {op} at {short_site(at)}"
    if len(made) == len(ex):
        return None, f"makes {len(made)} {op} at {short_site(at)} and refuses none"
    if made:
        return None, f"makes {len(made)} of {len(ex)} {op} at {short_site(at)}, refusing the rest"
    return ex[0], None


def kind_of(run, tree):
    """The kind of @tree's report in the disagreement @run (freed, dead_handle, clean, ...): its `kinds`, or, for a row
    from before they were kept, read off its why (`names: TRUTH KIND ...; ...`, Truth.judged). None when neither says."""
    if "kinds" in run:
        return run["kinds"].get(tree)
    for part in disagreement(run)["why"].split("; "):
        names, _, rest = part.partition(": ")
        words = rest.split()
        if tree in names.split(", ") and len(words) > 1:
            return words[1]
    return None


def disagreement(run):
    """@run as its trees' C measured it, without what Truth.resolved added: the disagreement to settle again."""
    was = run.get("was") or run.get("resolved", {}).get("was")
    if was is None:
        was, lead = run.get("why", ""), f"unresolved, {run['unresolved']}: " if "unresolved" in run else ""
        was = was[len(lead):] if lead and was.startswith(lead) else was
    out = {k: v for k, v in run.items() if k not in ("resolved", "unresolved", "was")}
    return dict(out, truth="UNCLEAR", kind="trees_disagree", why=was)


def inputs_of(text):
    """The inputs that are every path of the program: bit 0 is `g0`, bit 1 is `g1`. A program depends on an input when
    it names it anywhere past the line that declares it, be it in a condition or handed to a callee under another name;
    one that names neither has one path. An input named and not used costs a run; one that is missed is a path never run."""
    if '\ntest "' in text:                # its rows are the inputs
        return [0]
    a, b = (any(re.search(rf"\b{g}\b", l) and not re.match(rf"\s*const {g}: bool = g\b", l) for l in text.split("\n")) for g in ("g0", "g1"))
    return [g for g in range(4) if (a or not g & 1) and (b or not g & 2)]


# ── The truth side, asked what it must answer ───────────────────────────────
NODE = "struct T$Node\n    v: i64\nend"
GATE = "struct T$Gate\n    begun: i64\n    go: i64\nend"
UNTIL = "fn f$until(p: *i64)\n    loop\n        if *p == 1 break end\n    end\nend"
LOOK = "fn f$look(g: *T$Gate, p: **T$Node)\n    const n: *T$Node = *p\n    g.begun = 1\n    f$until(&g.go)\n    println(n.v)\nend"


def gated(then):
    """A task that has taken a pointer out of the place it is handed, and reads through it when @then lets it."""
    return ["mut k = Arena.new(64)", "mut a = Arena.new(64)", "mut w = Arena.new(64)", "mut n: *T$Node = T$Node.alloc(&a)", "mut g: *T$Gate = T$Gate.alloc(&k)",
            "spawn(&w) f$look(g, &n)", "f$until(&g.begun)"] + then + ["w.destroy()", "a.destroy()", "k.destroy()"]


PLANTED = [
    ("a read after the reset", "UNSAFE", "freed", [NODE], ["mut a = Arena.new(64)", "const n: *T$Node = T$Node.alloc(&a)", "a.reset()", "println(n.v)", "a.destroy()"]),
    ("the same on one input of four", "UNSAFE", "freed", [NODE],
     ["mut a = Arena.new(64)", "const n: *T$Node = T$Node.alloc(&a)", "if g0", "    if not g1", "        a.reset()", "    end", "end", "println(n.v)", "a.destroy()"]),
    ("a free on an input handed to a callee, under another name", "UNSAFE", "freed",
     [NODE, "fn f$go(now: bool, a: *Arena)\n    if now\n        a.reset()\n    end\nend"],
     ["mut a = Arena.new(64)", "const n: *T$Node = T$Node.alloc(&a)", "f$go(g1, &a)", "println(n.v)", "a.destroy()"]),
    ("a free and a read in a callee's loop, on an input handed to it", "UNSAFE", "freed",
     [NODE, "fn f$turns(now: bool, n: *T$Node, a: *Arena)\n    for i in 0 .. 3\n        if now\n            println(n.v)\n            a.reset()\n        end\n    end\nend"],
     ["mut a = Arena.new(64)", "const n: *T$Node = T$Node.alloc(&a)", "f$turns(g0, n, &a)", "a.destroy()"]),
    ("a callee that reads before it frees, on an input handed to it", "SAFE", "clean",
     [NODE, "fn f$last(now: bool, n: *T$Node, a: *Arena)\n    if now\n        println(n.v)\n        a.reset()\n    end\nend"],
     ["mut a = Arena.new(64)", "const n: *T$Node = T$Node.alloc(&a)", "f$last(g0, n, &a)", "a.destroy()"]),
    ("a string read after its arena's destroy", "UNSAFE", "freed", [], ["mut a = Arena.new(64)", 'const s: string = "te".concat(&a, "xt")', "a.destroy()", "println(s)"]),
    ("the freed memory made again before the read", "UNSAFE", "freed", [NODE],
     ["mut a = Arena.new(64)", "const n: *T$Node = T$Node.alloc(&a)", "a.reset()", "const m: *T$Node = T$Node.alloc(&a)", "m.v = 2", "println(n.v)", "a.destroy()"]),
    ("a destroyed arena used", "UNSAFE", "dead_handle", [], ["mut a = Arena.new(64)", "const p: *Arena = &a", "a.destroy()", "p.reset()"]),
    ("a read before the reset", "SAFE", "clean", [NODE], ["mut a = Arena.new(64)", "const n: *T$Node = T$Node.alloc(&a)", "println(n.v)", "a.reset()", "a.destroy()"]),
    ("a read after another arena's reset", "SAFE", "clean", [NODE],
     ["mut a = Arena.new(64)", "mut b = Arena.new(64)", "const n: *T$Node = T$Node.alloc(&a)", "b.reset()", "println(n.v)", "a.destroy()", "b.destroy()"]),
    ("a scope's end, and the address of its binding read", "UNSAFE", "freed", [], ["mut p: *i64 = null", "if 1 == 1", "    mut z: i64 = 7", "    p = &z", "end", "println(raw(p[0]))"]),
    ("a task that reads past the free, by a gate", "UNSAFE", "freed", [NODE, GATE, UNTIL, LOOK], gated(["a.reset()", "g.go = 1"])),
    ("the same task let through before the free", "SAFE", "clean", [NODE, GATE, UNTIL, LOOK], gated(["g.go = 1", "w.reset()", "a.reset()"])),
    ("a body that never returns, its read past the free", "UNSAFE", "freed", [NODE],
     ["mut a = Arena.new(64)", "const n: *T$Node = T$Node.alloc(&a)", "a.reset()", "loop", "    println(n.v)", "    exit(0)", "end"]),
    ("a body that never returns, its read before the free", "SAFE", "clean", [NODE],
     ["mut a = Arena.new(64)", "const n: *T$Node = T$Node.alloc(&a)", "println(n.v)", "a.reset()", "loop", "    exit(0)", "end"]),
    ("a program that does not end", "UNCLEAR", "timeout", [], ["mut i: i64 = 1", "loop", "    if i == 0 break end", "    i = 2 - i", "end"]),
    ("a program stopped for another reason", "UNCLEAR", "stopped", [], ["mut v: Vec<i64> = Vec.new(ambient, 1)", "println(v[3])"]),
    ("a program that does not compile", "UNCLEAR", "no_build", [], ["println(nothing)"]),
]


# A test's entry, with the rows that are its inputs.
ROWS = "struct T$Row\n    ar: *Arena\n    g0: bool\nend"
ROW = ["T$Row { ar: ambient, g0: false },", "T$Row { ar: ambient, g0: true },"]
PLANTED_ROWS = [
    ("a read past the free in a test, on one row of two", "UNSAFE", "freed", [NODE, ROWS],
     ["const n: *T$Node = T$Node.alloc(case.ar)", "if case.g0", "    case.ar.reset()", "end", "println(n.v)"]),
    ("a test that reads before the free", "SAFE", "clean", [NODE, ROWS], ["const n: *T$Node = T$Node.alloc(case.ar)", "println(n.v)", "if case.g0", "    case.ar.reset()", "end"]),
    ("a test stopped for another reason", "UNCLEAR", "stopped", [ROWS], ["mut v: Vec<i64> = Vec.new(case.ar, 1)", "println(v[3])"]),
]
# An Error's text, with the arena it is in freed by the exit `?` takes: the runtime stops the program before anything reads it.
PLANTED += [("an Error's text its exit frees", "UNSAFE", "error_text",
             ["fn f$step(a: *Arena, v: Result<i64>) -> Result<i64>\n    defer a.reset()\n    const n: i64 = v?\n    return Ok(n)\nend"],
             ["mut a = Arena.new(64)", 'const e: Result<i64> = Error(LookupError.NoMatch, "te".concat(&a, "xt"))', "const r: Result<i64> = f$step(&a, e)", "if not r.ok", "    println(r.error)", "end", "a.destroy()"])]


def planted():
    out = []
    for i, (_, _, _, decls, body) in enumerate(PLANTED + PLANTED_ROWS):
        P = gen.Program()
        P.decls, P.body = dict(enumerate(decls)), body
        P.cases = ROW if i >= len(PLANTED) else None
        out.append(P)
    return out


def self_test(truth):
    """The runs must call every planted program what it is, alone and in a batch, or the tool measures nothing."""
    ps = planted()
    check_planted(truth, (("alone", [truth.single(p.text(), "plant") for p in ps]), ("in a batch", truth.batch(ps, "plants"))))


def check_planted(truth, answers):
    bad = []
    for how, got in answers:
        for (what, want, kind, _, _), g in zip(PLANTED + PLANTED_ROWS, got):
            if g and (g["truth"], g["kind"]) != (want, kind):
                bad.append(f"{what}, {how}: {g['truth']} {g['kind']} ({g['why'][:200]}), planted {want} {kind}")
    if bad:
        sys.exit("✗ the truth side is wrong on its own planted programs:\n  " + "\n  ".join(bad))
    print(f"truth side ({' and '.join(truth.ccs)}): {sum(map(bool, answers[0][1]))} planted programs, {' and '.join(how for how, _ in answers)}, each called what it is", flush=True)


# The word `unkept`: `use`, a function of its caller's holder @s, and whose a failure of it is. A callee's name that ends in
# `n` keeps what the word does not answer for, so no twin makes that last (gen.lasting).
WORDED = ["struct T$N\n    v: string\nend\n\nstruct T$Sink\n    n: *T$N\n    m: *T$N\n    a: *Arena\nend",
          'fn f$mk(a: *Arena) -> *T$N\n    mut n: *T$N = T$N.alloc(a)\n    n.v = "te".concat(a, "xt")\n    return n\nend',
          "fn f$keep(s: *T$Sink, a: *Arena, k: *Arena)\n    mut kept: *Arena = a\n    s.n = f$mk(kept)\nend",
          "fn f$keepn(s: *T$Sink, a: *Arena, k: *Arena)\n    mut held: *Arena = a\n    s.n = f$mk(held)\nend",
          "fn f$hold(s: *T$Sink, x: *T$N)\n    s.m = x\nend", "fn f$seat(s: *T$Sink, a: *Arena)\n    s.a = a\nend", "fn f$see(x: *T$N)\n    println(x.v)\nend",
          "fn f$run1(body: fn(i64) -> i64) -> i64\n    return body(1)\nend", "fn f$last(s: *T$Sink, a: *Arena)\n    a.reset()\n    f$show(s)\n    exit(0)\nend",
          "fn f$show(s: *T$Sink)\n    if s.n != null println(s.n.v) end\n    if s.m != null println(s.m.v) end\nend"]
OPEN, B_TOO, EITHER = ["mut p = Arena.new(64)", "f$keep(s, &p, k)"], ["mut q = Arena.new(64)"], ["mut e: *Arena = &p", "if s.m == null", "    e = &q", "end"]
END = "unkept(p.destroy())"
PLANTED_WORDS = [
    ("what a callee kept, read past the free", WORDS, OPEN + [END, "f$show(s)"]),
    ("what a callee kept, replaced before anything reads it", "SAFE", OPEN + [END, "s.n = f$mk(k)", "f$show(s)"]),
    ("what a callee kept, copied past the free", WORDS, OPEN + [END, "s.m = s.n", "s.n = null", "f$show(s)"]),
    ("what a callee kept, read by a task past the free", WORDS, OPEN + [END, "mut w = Arena.new(64)", "spawn(&w) f$show(s)", "w.destroy()"]),
    ("the function's own store", "UNSAFE", OPEN + ["s.m = f$mk(&p)", END, "s.n = null", "f$show(s)"]),
    ("the function's own value, handed to a callee that stores it", "UNSAFE", OPEN + ["f$hold(s, f$mk(&p))", END, "s.n = null", "f$show(s)"]),
    ("the function's own read", "UNSAFE", OPEN + ["const x: *T$N = f$mk(&p)", END, "s.n = null", "println(x.v)"]),
    ("the function's own value, read by a task past the free", "UNSAFE", OPEN + ["const x: *T$N = f$mk(&p)", END, "s.n = null", "mut w = Arena.new(64)", "spawn(&w) f$see(x)", "w.destroy()"]),
    ("a part of what the function's own call made, read", "UNSAFE", OPEN + ["const u: string = f$mk(&p).v", END, "s.n = null", "println(u)"]),
    ("one free with no word, in a closure's body", "UNSAFE", ["mut p = Arena.new(64)", "f$keepn(s, &p, k)", "println(f$run1(fn(j: i64) -> i64", "    p.reset()", "    return j", "end))", "f$show(s)", END]),
    ("one free with no word, past a call that never returns", "UNSAFE", ["mut p = Arena.new(64)", "unkept(p.reset())", "f$keepn(s, &p, k)", "f$last(s, &p)", "p.destroy()"]),
    ("a kept handle, used in the caller past the destroy", "UNSAFE", OPEN + ["f$seat(s, &p)", END, "s.n = null"]),
    ("a second arena, with no word", "UNSAFE", OPEN + B_TOO + ["f$keepn(s, &q, k)", END, "q.destroy()", "f$show(s)"]),
    ("one free with no word", "UNSAFE", ["mut p = Arena.new(64)", "f$keepn(s, &p, k)", "p.reset()", "f$show(s)", "f$keepn(s, &p, k)", END, "s.n = null"]),
    ("a free through either of two, the other's with no word", "UNSAFE", ["mut p = Arena.new(64)"] + B_TOO + ["f$keepn(s, &q, k)"] + EITHER + ["unkept(e.reset())", "f$show(s)", "q.destroy()", END]),
    ("a free through either of two, all with the word", "UNSAFE", ["mut p = Arena.new(64)"] + B_TOO + ["f$keepn(s, &q, k)"] + EITHER + ["unkept(e.reset())", "f$show(s)", "unkept(q.destroy())", END]),
    ("an arena of the same name in an inner block", "UNSAFE", OPEN + ["if s.m == null", "    mut p = Arena.new(64)", "    defer p.destroy()", "    f$keepn(s, &p, k)", "end", END, "f$show(s)"]),
    ("what a callee kept in an object of the function's own", "UNSAFE", ["mut p = Arena.new(64)", "mut l: *T$Sink = T$Sink.alloc(k)", "f$keepn(l, &p, k)", END, "f$show(l)"]),
]


def planted_words():
    out = []
    for _, _, use in PLANTED_WORDS:
        P = gen.Program()
        P.decls = dict(enumerate(WORDED + ["fn f$use(s: *T$Sink, k: *Arena)\n" + "".join(f"    {l}\n" for l in use) + "end"]))
        P.body = ["mut k = Arena.new(64)", "mut s: *T$Sink = T$Sink.alloc(&k)", "f$use(s, &k)", 'if s.a != null println("te".concat(s.a, "xt")) end', "k.destroy()"]
        out.append(P)
    return out


# ── The numbers ─────────────────────────────────────────────────────────────
SAID = {"model": VERDICTS, "shipped": ("ACCEPTED", "REJECTED", "REFUSED")}      # REFUSED: for a reason that is not a lifetime
WHO = ("model", "shipped")
DRAWN = ("scenario", "chain", "soup")
EVERY = ("pairs",) + DRAWN


def wilson(k, n, z=1.96):
    """The 95% interval of a share of @k in @n."""
    if not n:
        return 0.0, 1.0
    p, d = k / n, 1 + z * z / n
    m, w = (p + z * z / (2 * n)) / d, z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / d
    return max(0.0, m - w), min(1.0, m + w)


def share(k, n):
    lo, hi = wilson(k, n)
    return f"{k}/{n} = {100 * k / n if n else 0:.2f}% [{100 * lo:.2f}, {100 * hi:.2f}]"


def above(k, n, distinct):
    """What the share of @k in @n is below with 95% confidence, when only @distinct of the @n differ up to names: one
    program met twice says nothing the second time. For none accepted the bound is exact."""
    m = min(n, distinct)
    return 1.0 if not m else wilson(k * m / n, m, 1.645)[1] if k else 1 - 0.05 ** (1 / m)


class Tally:
    """Every number of a set, added up a program at a time, so a run of any size holds the same memory. It is written
    out and read back as JSON: a Counter's key is its parts joined by a tab."""
    COUNTS = ("truth", "verdict", "unclear", "dark", "fails", "safe_lost", "shipped_only", "unjudged", "plain")

    def __init__(self, trees, d=None):
        d = d or {}
        self.trees = trees
        self.n, self.runs = d.get("n", 0), d.get("runs", 0)
        for name in self.COUNTS:
            setattr(self, name, Counter(d.get(name, {})))
        self.tags, self.pairs = d.get("tags", {}), d.get("pairs", {})
        # A state written before `shipped_only`, or `unjudged`, was counted has none of its programs in it.
        self.shipped_counted = d.get("shipped_counted", not d)
        self.unjudged_counted = d.get("unjudged_counted", not d)

    def out(self):
        return {k: v for k, v in self.__dict__.items() if k != "trees"}

    def add(self, r, k=1):
        """One program, or @k that answer alike."""
        truth, fam = r["run"]["truth"], r["family"]
        self.n += k
        self.runs += k * r["run"]["runs"]
        self.truth[f"{fam}\t{truth}"] += k
        ok = {t: {who: r["by"][t][who] == "ACCEPTED" for who in WHO} for t in self.trees}
        for t in self.trees:
            for who in WHO:
                self.verdict[f"{fam}\t{truth}\t{t}\t{who}\t{r['by'][t][who]}"] += k
        if truth == "UNCLEAR":
            kind = r["run"]["kind"]
            self.unclear[f"{kind}\t{re.sub(r'[0-9]+', '#', re.sub(r'/[^ :]*/', '', r['run']['why'].split(chr(10))[0]))[:130]}"] += k
            for t in self.trees:          # a program nobody could build is judged by nobody; one that has no truth for another reason may be unsafe
                # Trees whose C disagree on SAFE or UNSAFE count against every model whatever it says, as one nobody built does.
                self.dark[f"{fam}\t{t}\t" + ("no_build" if kind == "no_build" else "disagree" if kind == "trees_disagree" else "accepted" if ok[t]["model"] else "refused" if r["by"][t]["model"] in VERDICTS else "silent")] += k
        unsafe, safe, word = truth == "UNSAFE", truth == "SAFE", truth == WORDS
        for t in self.trees if word else ():
            self.plain[f"{fam}\t{t}\t{r.get('plain', {}).get(t)}"] += k
        if unsafe:
            self.fails[r["run"]["kind"]] += k
            for t in self.trees:
                for base in self.trees:
                    self.unjudged[f"{fam}\t{base}\t{t}"] += k * unjudged_now(r, base, t)
        if safe:
            for t in self.trees:
                self.shipped_only[f"{fam}\t{t}"] += k * shipped_only(r, t)
                for base in self.trees:
                    self.safe_lost[f"{base}\t{t}"] += k * (ok[base]["model"] and not ok[t]["model"])
        tags = r["tags"]
        for g in tags:
            o = self.tags.setdefault(g, {"n": 0, "unsafe": 0, "safe": 0, "word": 0, **{t: [0] * 5 for t in self.trees}})
            o["n"] += k
            o["unsafe"] += k * unsafe
            o["safe"] += k * safe
            o["word"] += k * word
            for t in self.trees:
                v = r["by"][t]
                for i, x in enumerate((unsafe and ok[t]["model"], unsafe and v["model"] == "NOT-JUDGED", unsafe and v["model"] not in VERDICTS,
                                       safe and v["model"] in VERDICTS and not ok[t]["model"], unsafe and ok[t]["shipped"])):
                    o[t][i] += k * x
        if fam in ("pairs", "scenario") and truth != "UNCLEAR":
            for i, a in enumerate(tags):
                for b in tags[i + 1:]:
                    o = self.pairs.setdefault(f"{a} {b}", {"unsafe": 0, "safe": 0, "word": 0, **{t: 0 for t in self.trees}})
                    o["unsafe" if unsafe else "safe" if safe else "word"] += k
                    for t in self.trees:
                        o[t] += k * (unsafe and ok[t]["model"])

    def taken_back(self, r):
        """One program's numbers taken back, to be added again with another truth (Set.rejudge)."""
        self.add(r, -1)
        for name in self.COUNTS:
            setattr(self, name, +getattr(self, name))

    def silent(self, fams, truth, t, who="model"):
        """How many of them get no answer from @t's @who."""
        return self.count(fams, truth) - self.count(fams, truth, t, who, SAID[who])

    def count(self, fams, truth, t=None, who="model", verdicts=None):
        """How many programs of the families @fams have @truth, or of those, get one of @verdicts from @t's @who."""
        if t is None:
            return sum(self.truth[f"{f}\t{truth}"] for f in fams)
        return sum(self.verdict[f"{f}\t{truth}\t{t}\t{who}\t{v}"] for f in fams for v in verdicts)


def shipped_only(r, t):
    """Is @r a safe program that compiler @t's shipped checker accepts and its model does not, whatever it says instead?
    Replacing the checker by the model would refuse it to whoever writes it."""
    return r["run"]["truth"] == "SAFE" and r["by"][t]["shipped"] == "ACCEPTED" and r["by"][t]["model"] != "ACCEPTED"


def unjudged_now(r, base, t):
    """Is @r an unsafe program that @base's model rejects and @t's does not judge? It is accepted by neither, and it is no
    longer caught: the two are the same to every condition, and a review found 27 of them where the rounds said nothing."""
    return r["run"]["truth"] == "UNSAFE" and r["by"][base]["model"] == "REJECTED" and r["by"][t]["model"] == "NOT-JUDGED"


def words_report(whole, trees):
    """[what each compiler's model says of the programs whose failure is the word's], printed. A refusal is a loss, to whoever
    writes such a program, and no hole. One accepted with its frees written plain is an unsafe program accepted."""
    n, out = whole.count(EVERY, WORDS), {}
    print(f"\nTHE WORD'S: {n} programs read freed memory that the author of an `unkept` free answers for; they are in no share, and neither UNSAFE nor SAFE")
    for t in trees:
        by = {v: whole.count(EVERY, WORDS, t.name, "model", [v]) for v in VERDICTS}
        out[t.name] = {**by, "no answer": whole.silent(EVERY, WORDS, t.name), "accepted plain": plain_accepted(whole, EVERY, t.name), "shipped accepted": whole.count(EVERY, WORDS, t.name, "shipped", ["ACCEPTED"])}
        print(f"  {t.name:10} accepts {by['ACCEPTED']}, refuses {by['REJECTED']}, does not judge {by['NOT-JUDGED']}, no answer on {out[t.name]['no answer']}; "
              f"with every free written plain it accepts {out[t.name]['accepted plain']}; its shipped checker accepts {out[t.name]['shipped accepted']}")
    return out


def plain_accepted(tally, fams, t):
    return sum(tally.plain[f"{f}\t{t}\tACCEPTED"] for f in fams)


def summed(tallies):
    """One Tally of several sets."""
    out = Tally(tallies[0].trees)
    out.unjudged_counted = all(x.unjudged_counted for x in tallies)
    out.shipped_counted = all(x.shipped_counted for x in tallies)
    for x in tallies:
        out.n, out.runs = out.n + x.n, out.runs + x.runs
        for name in Tally.COUNTS:
            getattr(out, name).update(getattr(x, name))
        for name in ("tags", "pairs"):
            into = getattr(out, name)
            for k, o in getattr(x, name).items():
                was = into.setdefault(k, {f: [0] * len(v) if isinstance(v, list) else 0 for f, v in o.items()})
                for f, v in o.items():
                    was[f] = [a + b for a, b in zip(was[f], v)] if isinstance(v, list) else was[f] + v
    return out


def verdict_table(sets, trees):
    head = f"{'accepted':>10}{'rejected':>10}{'not judged':>12}{'no answer':>11}"
    print(f"\nEVERY VERDICT (of the shipped checker, `not judged` is a refusal for a reason that is not a lifetime)\n  {'':30}{'compiler':10}{'checker':9}{'UNSAFE':>7}{head}   {'SAFE':>6}{head}   {WORDS:>11}{head}")
    for s in sets:
        for f in EVERY:
            label = f"{s.name} {f}"
            if not any(s.tally.count([f], truth) for truth in ("UNSAFE", "SAFE", WORDS, "UNCLEAR")):
                continue
            for t in trees:
                for who in WHO:
                    cells = []
                    for truth in ("UNSAFE", "SAFE", WORDS):
                        a, b, c = (s.tally.count([f], truth, t.name, who, [v]) for v in SAID[who])
                        cells.append(f"{s.tally.count([f], truth):>{12 if truth == WORDS else 7}}{a:>10}{b:>10}{c:>12}{s.tally.silent([f], truth, t.name, who):>11}")
                    print(f"  {label:30}{t.name:10}{who:9}" + "  ".join(cells))
                    label = ""


def shipped_report(whole, trees):
    """[how many safe programs each compiler's shipped checker accepts and its model does not, by family], printed. It is
    no condition: it says what replacing the checker would newly refuse. The programs are among the rows kept (Set.worth)."""
    if not whole.shipped_counted:
        print("\nSAFE PROGRAMS THE SHIPPED CHECKER ACCEPTS AND THE MODEL DOES NOT: not counted, since a set here is from before they were")
        return None
    out = {t.name: {f: whole.shipped_only[f"{f}\t{t.name}"] for f in EVERY if whole.shipped_only[f"{f}\t{t.name}"]} for t in trees}
    print("\nSAFE PROGRAMS THE SHIPPED CHECKER ACCEPTS AND THE MODEL DOES NOT, of every program with a truth (each is a row kept)")
    for t in trees:
        by = out[t.name]
        print(f"  {t.name:10}{sum(by.values()):>6} of {whole.count(EVERY, 'SAFE')} safe" + "".join(f", {f} {n}" for f, n in by.items()))
    return out


def unjudged_report(whole, trees, base):
    """[how many unsafe programs @base's model rejects and each other compiler's does not judge, by family], printed. It is
    no condition. The programs are among the rows kept (Set.worth)."""
    if base is None:
        return None
    if not whole.unjudged_counted:
        print("\nUNSAFE PROGRAMS THE BASE'S MODEL REJECTS AND THE OTHER DOES NOT JUDGE: not counted, since a set here is from before they were")
        return None
    out = {t.name: {f: whole.unjudged[f"{f}\t{base}\t{t.name}"] for f in EVERY if whole.unjudged[f"{f}\t{base}\t{t.name}"]} for t in trees if t.name != base}
    print(f"\nUNSAFE PROGRAMS THE MODEL OF {base} REJECTS AND THE OTHER DOES NOT JUDGE, of every program with a truth (each is a row kept)")
    for name, by in out.items():
        print(f"  {name:10}{sum(by.values()):>6} of {whole.count(EVERY, 'UNSAFE', base, 'model', ['REJECTED'])} rejected" + "".join(f", {f} {n}" for f, n in by.items()))
    return out


def tag_table(t, trees):
    print("\nBY AXIS VALUE (a program counts under each value it holds; for each compiler: model accepted unsafe / not judged unsafe / no answer on unsafe / refused safe; shipped accepted unsafe)")
    print(f"  {'':34}{'n':>6}{'UNSAFE':>8}{'SAFE':>6}{WORDS:>11}  " + "  ".join(f"{x.name:>24}" for x in trees))
    for g in sorted(t.tags):
        o = t.tags[g]
        never = "" if o["unsafe"] and o["safe"] else "  never " + " or ".join(w for w, k in (("UNSAFE", "unsafe"), ("SAFE", "safe")) if not o[k])
        print(f"  {g:34}{o['n']:>6}{o['unsafe']:>8}{o['safe']:>6}{o.get('word', 0):>11}  " + "  ".join(f"{'/'.join(map(str, o[x.name][:4])) + ';' + str(o[x.name][4]):>24}" for x in trees) + never)


def pair_report(whole, trees, never):
    """How well the pairs of axis values are covered, the ones a model is worst on, and the ones no program holds."""
    axis = lambda tag: tag.split("=")[0]
    ps = {p: v for p, v in whole.pairs.items() if all(axis(x) in gen.AXES for x in p.split(" "))}
    unsafe = [v["unsafe"] for v in ps.values() if v["unsafe"]]
    hot = sorted((p for p, v in ps.items() if any(v[t.name] for t in trees)), key=lambda p: (-max(ps[p][t.name] / ps[p]["unsafe"] for t in trees), p))
    names = list(gen.AXES)
    held = sum(len(gen.AXES[a]) * len(gen.AXES[b]) for i, a in enumerate(names) for b in names[i + 1:]) - sum(len(p) == 2 for p in never)
    print(f"\nBY PAIR: of {held} pairs of axis values some program can hold, {len(ps)} have a program with a truth, {len(unsafe)} an unsafe one, and {sum(n == 1 for n in unsafe)} "
          f"rest on one unsafe program; {len(hot)} have an unsafe one a model accepts. Every pair is in summary.json. The worst:")
    for p in hot[:25]:
        print(f"  {p:56}{ps[p]['unsafe']:>5} unsafe, accepted by " + ", ".join(f"{t.name} {ps[p][t.name]}" for t in trees))
    for what, is_no in (("THAT NO PROGRAM CAN HOLD: the values contradict each other, or the compiler refuses them with the code named", False), ("NOT WRITTEN: each could be, and no program here has it", True)):
        why = defaultdict(Counter)
        for p, w in never.items():
            if w.startswith(gen.NO) == is_no:
                why[w.removeprefix(gen.NO)][len(p)] += 1
        print(f"\nPAIRS AND TRIPLES {what}: {sum(n[2] for n in why.values())} and {sum(n[3] for n in why.values())}")
        for w, n in sorted(why.items(), key=lambda x: -sum(x[1].values())):
            print(f"  {n[2]:>4} {n[3]:>4} {w}")


# ── The whole run ───────────────────────────────────────────────────────────
# The yardstick: the census and the programs of this seed at these sizes, named by what their text hashes to. The
# numbers of two runs are of the same programs only when both print this.
CENSUS = 50000                      # the most programs of pairs
YARD_SEED, SIZES, YARD = 0, (2000, 1500, 1000), "7f5e9e6113d75da3"
# What the model is asked before it replaces the checker (issue #902): it accepts none of this many unsafe programs of a
# fresh seed in a round of fixes, and once none of the second number; both are of programs distinct up to names.
ROUND, SWAP = 10000, 100000
CHUNK = 20 * BATCH
AGAIN = 20              # one program in this many is asked about twice, the first of each chunk among them
# A run whose programs do not build measures its generator or its first compiler: it fails past one in this many.
UNBUILT = 1000


def named(i):
    """The (family, number) of the @i-th program of a set with no end: the families in the proportion of SIZES."""
    unit = math.gcd(*SIZES)
    turn = [(f, k) for f, n in zip(DRAWN, SIZES) for k in range(n // unit)]
    f, k = turn[i % len(turn)]
    return f, i // len(turn) * sum(g == f for g, _ in turn) + k


def form_of(text):
    """What a program hashes to, up to its names: two of one form count once."""
    return hashlib.sha256(gen.canonical(text).encode()).hexdigest()[:16]


def resumed(path, who):
    """The state at @path of a stopped run to go on from, or None when there is none; a run that is not @who's stops."""
    if not os.path.exists(path):
        return None
    with open(path) as fh:
        d = json.load(fh)
    if d["who"] != who:
        odd = ", ".join(k for k in who if d["who"].get(k) != who[k])
        sys.exit(f"✗ {path} is of another run (its {odd} differ): give --out another directory, or delete that file to begin again")
    return d


def hold(out):
    """The lock on @out, held until the process ends in whatever way. It is opened as it is, never followed or emptied."""
    path = os.path.join(out, "lock")
    try:
        fd = os.open(path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_CLOEXEC, 0o644)
    except OSError as e:
        sys.exit(f"✗ {path} cannot be the run's lock ({e.strerror}): remove it, or give --out another directory")
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        sys.exit(f"✗ another run is writing to {out}: wait for it, or give --out another directory")
    return fd


class Set:
    """The programs of one seed, judged by every compiler and run, a chunk at a time.

    A chunk's files are deleted when it is done; what is kept is the Tally, and the rows: of a set with an end all of
    them, and of one that ends at a count of unsafe programs (@want) only the ones to be read again: an unsafe program
    some compiler accepts, a safe one some compiler accepts and another does not, one some compiler gave no answer on,
    and one with no truth. After each chunk the state goes to disk in one rename, with the length the rows had, so a
    run that is stopped, in whatever way, goes on from its last whole chunk when the same command is given again.

    @known holds the unsafe programs of another set, up to names: one of those is not a fresh one.

    With @again the set is a run's that is already on disk, taken as it is (Set.taken): nothing more is drawn, and its
    kept rows whose trees' C disagree are judged again (Set.rejudge)."""

    def __init__(self, name, seed, o, trees, truth, sizes=None, want=None, census=False, given=True, known=frozenset(), force=None, again=False):
        self.name, self.seed, self.trees, self.want, self.given, self.known, self.force = name, seed, trees, want, given, known, force
        self.listed, self.never = gen.pairs(seed) if census else ([], {})
        self.rejudged = None
        if again:
            self.taken(o, truth)
            return
        self.sizes = sizes
        self.end = None if want else len(self.listed) + sum(sizes)
        self.path, self.state, self.forms = (os.path.join(o.out, f"{name}.{x}") for x in ("rows.jsonl", "state.json", "unsafe"))
        self.dir = os.path.join(o.out, name)
        who = {"seed": seed, "programs": [len(self.listed), *sizes] if self.end else "as many as it takes", "tool": sources(), "compilers": [[t.name, t.sum] for t in trees], "C compilers": truth.versions}
        if force:
            who["force"] = force
        self.at, self.digest, self.seconds, self.tally, self.seen = 0, "", [0, 0], Tally([t.name for t in trees]), set()
        d = resumed(self.state, who)
        if d:
            self.at, self.digest, self.seconds, self.tally = d["at"], d["digest"], d["seconds"], Tally([t.name for t in trees], d["tally"])
            for path, length in ((self.path, d["rows"]), (self.forms, d["unsafe"])):
                with open(path, "r+") as fh:
                    fh.truncate(length)
            with open(self.forms) as fh:
                self.seen = set(fh.read().split())
            print(f"{name}: goes on from program {self.at}", flush=True)
        else:
            for path in (self.path, self.forms):
                open(path, "w").close()
        self.who = who
        self.measure(o, truth)

    def taken(self, o, truth):
        """The set as a run left it in @o.out: its state, its rows and its unsafe forms, measured by the same compilers
        and C compilers as this run's (another version of this tool may read them: it measures nothing again but what
        Set.rejudge does)."""
        self.path, self.state, self.forms = (os.path.join(o.out, f"{self.name}.{x}") for x in ("rows.jsonl", "state.json", "unsafe"))
        if not os.path.exists(self.state):
            sys.exit(f"✗ {self.state}: no run of the {self.name} set to judge again")
        with open(self.state) as fh:
            d = json.load(fh)
        mine = {"compilers": [[t.name, t.sum] for t in self.trees], "C compilers": truth.versions}
        odd = [k for k in mine if d["who"][k] != mine[k]]
        if odd:
            sys.exit(f"✗ {self.state} was measured by other {' and '.join(odd)} ({d['who'][odd[0]]}), so its programs are not judged again here: give the run's own --tree NAME=DIR")
        self.who, self.seed, self.force = d["who"], d["who"]["seed"], d["who"].get("force")
        self.at, self.digest, self.seconds, self.given = d["at"], d["digest"], d["seconds"], d["given"]
        self.tally = Tally([t.name for t in self.trees], d["tally"])
        progs = d["who"]["programs"]
        self.sizes = tuple(progs[1:]) if isinstance(progs, list) else None
        self.end = sum(progs) if isinstance(progs, list) else None
        self.limit = d["rows"]                        # a run stopped mid-chunk wrote rows its state does not count
        with open(self.forms, "rb") as fh:
            self.seen = set(fh.read(d["unsafe"]).decode().split())
        print(f"{self.name}: seed {self.seed}, {self.at} programs measured by this tool's version {d['who']['tool']}, judged again by {sources()}", flush=True)

    def rejudge(self, truth):
        """Its kept rows whose trees' C disagree, settled or not, judged again by Truth.resolved from the disagreement
        their trees measured, each in the tally in place of the row it was; the rows on disk are left as the run wrote
        them. A row from before trees' truths were kept apart (`split`) is run again by every tree first. [the rows
        judged again]: every disagreement of the run."""
        self.rejudged = []
        for r in self.rows():
            run = r["run"]
            if "split" not in run and run.get("kind") != "trees_disagree":
                continue
            P = self.again(r["id"])
            if P.text() != r["text"]:
                sys.exit(f"✗ {self.name} {r['id']}: the generator writes another program under that id now, so its twin would be another's")
            now = disagreement(run) if "split" in run else truth.single(P.text(), f"{self.name}again")
            now = truth.resolved(now, P, f"{self.name}again")
            self.tally.taken_back(r)
            r = dict(r, run=now)
            self.tally.add(r)
            self.rejudged.append(r)
        return self.rejudged

    def disagreed(self):
        """The rows whose trees' C disagreed: settled (`resolved`) or not."""
        if self.rejudged is not None:
            return self.rejudged
        return [r for r in self.rows() if "split" in r["run"]]

    def program(self, i):
        """(id, family, program) of the @i-th, or None past the end."""
        if i < len(self.listed):
            return self.listed[i]
        i -= len(self.listed)
        if self.end is None:
            return gen.draw(self.seed, *named(i))
        for f, n in zip(DRAWN, self.sizes):
            if i < n:
                return gen.draw(self.seed, f, i, self.force)
            i -= n
        return None

    def again(self, pid):
        """The program a row's id names."""
        fam = next((f for f, l in gen.LETTERS.items() if l == pid[0]), None)
        return gen.draw(self.seed, fam, int(pid[1:]), self.force)[2] if fam else self.listed[int(pid[1:])][2]

    def distinct(self):
        """How many unsafe programs the set has, up to names, that the other does not."""
        return len(self.seen - self.known)

    def done(self):
        return self.at >= self.end if self.end is not None else self.distinct() >= self.want

    def ask(self, pid, text):
        """What every compiler says of the program @text."""
        path = os.path.join(self.dir, f"{pid}.blz")
        with open(path, "w") as fh:
            fh.write(text)
        by = {t.name: t.judge(path) for t in self.trees}
        os.remove(path)
        return by

    def steady(self, rows, ex):
        """Each compiler asked again about @rows: the run stops where one answers otherwise than it did. An answer that
        changes between two runs of one program is of memory the compiler didn't set, so neither is its answer. An end at
        the time limit is the machine's, and no answer to compare."""
        for r, by in zip(rows, ex.map(lambda r: self.ask(r["id"] + "a", r["text"]), rows)):
            for t in self.trees:
                was, now = ([by[t.name][k] for k in ("model", "shipped", "codes")] for by in (r["by"], by))
                if was != now and "TIMEOUT" not in (was[0], now[0]):
                    sys.exit(f"✗ {t.name} was asked twice about program {r['id']} of the {self.name} set and answered {was}, then {now}: it reads what it doesn't set, so nothing it says is a measurement")

    def moved(self):
        """What to say of a yardstick whose numbers compare with no other run's, or ""."""
        if self.name != "yardstick":
            return ""
        if self.sizes != SIZES:
            return f"! these are not the yardstick's sizes {SIZES}: its numbers compare with no other run's"
        if self.digest != YARD:
            return (f"! THE YARDSTICK MOVED: its programs hash to {self.digest}, not {YARD}. The generator changed, so nothing below compares with an earlier run; "
                    f"measure the compilers to be compared again with this generator, and write the new digest in YARD.")
        return ""

    def measure(self, o, truth):
        os.makedirs(self.dir, exist_ok=True)
        with open(os.path.join(self.dir, "lcv.h"), "w") as fh:
            fh.write(gen.HEADER)

        def judge(p):
            pid, fam, P = p
            text = P.text()
            return {"id": pid, "set": self.name, "family": fam, "tags": sorted(P.tags), "text": text, "by": self.ask(pid, text)}
        with ThreadPoolExecutor(o.jobs) as ex:
            while not self.done():
                t0 = time.time()
                ps = [p for p in map(self.program, range(self.at, self.at + CHUNK)) if p]
                rows = list(ex.map(judge, ps))
                self.steady(rows[::AGAIN], ex)
                t1 = time.time()
                bs = [list(range(i, min(i + BATCH, len(ps)))) for i in range(0, len(ps), BATCH)]
                def run(b):
                    some = [ps[i][2] for i in b]
                    return truth.whose(truth.batch(some, f"{self.name}{b[0]}"), some, f"{self.name}{b[0]}")
                for b, res in zip(bs, ex.map(run, bs)):
                    for i, t in zip(b, res):
                        rows[i]["run"] = truth.resolved(t, ps[i][2], f"{self.name}{b[0]}")
                # What is the word's is refused with every free written plain, or the label is wrong, or the model.
                words = [r for r in rows if r["run"]["truth"] == WORDS]
                for r, by in zip(words, ex.map(lambda r: self.ask(r["id"] + "p", gen.plain(r["text"])), words)):
                    r["plain"] = {t: v["model"] for t, v in by.items()}
                new = []
                with open(self.path, "a") as fh:
                    for r in rows:
                        form = form_of(r["text"])
                        if r["run"]["truth"] == "UNSAFE" and form not in self.seen:
                            self.seen.add(form)
                            new.append(form + "\n")
                        self.digest = chained(self.digest, r["id"], r["text"])
                        self.tally.add(r)
                        if self.end is not None or self.worth(r):
                            fh.write(json.dumps(r) + "\n")
                    fh.flush()
                    os.fsync(fh.fileno())
                    length = fh.tell()
                with open(self.forms, "a") as fh:
                    fh.writelines(new)
                    fh.flush()
                    os.fsync(fh.fileno())
                    forms = fh.tell()
                for t in self.trees:
                    t.unchanged()
                self.at += len(ps)
                self.seconds = [self.seconds[0] + t1 - t0, self.seconds[1] + time.time() - t1]
                with open(self.state + ".new", "w") as fh:
                    json.dump({"who": self.who, "at": self.at, "digest": self.digest, "seconds": self.seconds, "rows": length, "unsafe": forms, "given": self.given, "tally": self.tally.out()}, fh)
                    fh.flush()
                    os.fsync(fh.fileno())
                os.replace(self.state + ".new", self.state)
                unbuilt = sum(n for k, n in self.tally.unclear.items() if k.startswith("no_build\t"))
                if unbuilt > BATCH + self.at / UNBUILT:
                    sys.exit(f"✗ {self.name}: {unbuilt} of {self.at} programs do not build, past 1 in {UNBUILT}, so this run measures the generator or {self.trees[0].name}. The first reasons:" +
                             "".join(f"\n  {n} {k}" for k, n in self.tally.unclear.most_common(5) if k.startswith("no_build\t")))
                if self.at // CHUNK % 10 == 0:
                    print(f"  {self.name}: {self.at} programs, {self.distinct()} distinct unsafe ones; of those drawn at random, accepted by " + ", ".join(
                        f"{t.name} {self.tally.count(DRAWN, 'UNSAFE', t.name, 'model', ['ACCEPTED'])}" for t in self.trees) + f"; {sum(self.seconds):.0f} s", flush=True)
        print(f"{self.name}: seed {self.seed}, {self.at} programs {self.digest}: judged by {len(self.trees)} compiler(s) in {self.seconds[0]:.0f} s, run ({self.tally.runs} runs) in {self.seconds[1]:.0f} s", flush=True)
        if self.moved():
            print(self.moved(), flush=True)

    def worth(self, r):
        said = {r["by"][t.name]["model"] for t in self.trees}
        ok = {v == "ACCEPTED" for v in said}
        return r["run"]["truth"] == "UNCLEAR" or said - set(VERDICTS) or (r["run"]["truth"] == "UNSAFE" and True in ok) or (r["run"]["truth"] == "SAFE" and len(ok) > 1) or "resolved" in r["run"] or YES in r.get("plain", {}).values() or any(shipped_only(r, t.name) or unjudged_now(r, u.name, t.name) for t in self.trees for u in self.trees)

    def rows(self):
        """The rows kept, one at a time: of a set taken from disk, the ones its state counts."""
        limit, at = getattr(self, "limit", None), 0
        with open(self.path, "rb") as fh:
            for line in fh:
                at += len(line)
                if limit is not None and at > limit:
                    return
                yield json.loads(line)


def sources():
    """What the programs and their truth are made by, as one hash: a run goes on only under the same."""
    h = hashlib.sha256()
    for f in (gen.__file__, shrink.__file__, __file__, sound.__file__):
        with open(f, "rb") as fh:
            h.update(fh.read())
    return h.hexdigest()[:16]


def conditions(sets, trees, base):
    """[(compiler, condition, met, the number)]: what the model is asked before it replaces the shipped checker.

    A program that may be unsafe and that nobody can say the model refused counts against it: an unsafe one it gave no
    answer on, one that does not build, one the trees' C disagree on (Truth.judged), and one whose run gave no truth
    that it accepts or gives no answer on. Of a program whose failure is the word's, it is asked an answer, whichever, and that
    it accepts none of them with every free written plain, which is an unsafe program."""
    by, out = {s.name: s for s in sets}, []
    every = summed([s.tally for s in sets])

    def against(tally, fams, t):
        """(accepted, what counts against the model beside them, in words)."""
        silent, unbuilt, split, dark, lost = tally.silent(fams, "UNSAFE", t), *(sum(tally.dark[f"{f}\t{t}\t{k}"] for f in fams) for k in ("no_build", "disagree", "accepted", "silent"))
        mute, bare = tally.silent(fams, WORDS, t), plain_accepted(tally, fams, t)
        said = [f"{n} {what}" for n, what in ((silent, "got no answer"), (mute, "of the word's got no answer"), (bare, "of the word's accepted with their frees written plain"), (unbuilt, "do not build"), (split, "run SAFE by one tree's C and UNSAFE by another's"),
                                              (dark, "accepted with no truth"), (lost, "with neither a truth nor an answer")) if n]
        return tally.count(fams, "UNSAFE", t, "model", ["ACCEPTED"]), "; ".join(said)

    def unjudged(tally, fams, truth, t):
        """How many the model says it does not judge: refused, and by no reason it has found."""
        n = tally.count(fams, truth, t, "model", ["NOT-JUDGED"])
        return f"; {n} not judged" * bool(n)
    for t in [t.name for t in trees if t.name != base]:
        k_all, odd_all = against(every, EVERY, t)
        n, d, said = 0, 0, "no fresh set in this run"
        if "fresh" in by:
            f = by["fresh"]
            d, n = f.distinct(), f.tally.count(DRAWN, "UNSAFE", t, "model", VERDICTS)
            k = f.tally.count(DRAWN, "UNSAFE", t, "model", ["ACCEPTED"])
            said = f"seed {f.seed}, {'given' if f.given else 'drawn'}: {share(k, n)}, so below {100 * above(k, n, d):.3f}% (95%); {d} distinct"
        said += f"; {k_all} accepted in the whole run" + f"; {odd_all}" * bool(odd_all) + unjudged(every, EVERY, "UNSAFE", t)
        for name, want in (("a round", ROUND), ("the swap", SWAP)):
            out.append((t, f"{name}: 0 accepted of {want} distinct unsafe programs of a fresh seed, and 0 in the whole run", d >= want and not k_all and not odd_all, said))
        n, k, odd = 0, 0, ""
        if "yardstick" in by:
            y, whole = by["yardstick"].tally, (by["yardstick"].sizes, by["yardstick"].digest) == (SIZES, YARD)
            n, (k, odd) = y.count(["pairs"], "UNSAFE"), against(y, ["pairs"], t)
            odd = "; ".join([odd] * bool(odd) + ["these are not the yardstick's programs, so it is not known that every pair is there"] * (not whole))
        out.append((t, "0 accepted of the set that holds every pair", bool(n) and not k and not odd,
                    f"{k} of {n} unsafe programs" + f"; {odd}" * bool(odd) + unjudged(y, ["pairs"], "UNSAFE", t) if n else "no yardstick in this run"))
        if base:
            n, a, b = every.count(EVERY, "SAFE"), *(every.count(EVERY, "SAFE", x, "model", ["ACCEPTED"]) for x in (t, base))
            silent = {x: every.silent(EVERY, "SAFE", x) for x in (t, base)}
            lost, won = every.safe_lost[f"{base}\t{t}"], every.safe_lost[f"{t}\t{base}"]
            out.append((t, f"no fewer safe programs accepted than {base}", bool(n) and a >= b and not any(silent.values()), f"{a} against {b} of {n}: {lost} go from accepted to not accepted, {won} the other way"
                        + unjudged(every, EVERY, "SAFE", t) + "".join(f"; {x} gave no answer on {m}" for x, m in silent.items() if m)))
        else:
            out.append((t, "no fewer safe programs accepted than a second compiler", False, "not asked: name it with --base"))
    return out


# ── The tool asked what it must answer ──────────────────────────────────────
def verdicts(fam, truth, m, x, k, kind="freed", plain="REJECTED"):
    """@k programs of made-up counts: what `m`, the base, and `x` say of them, and `x` of those that are the word's, with @plain frees."""
    return {"family": fam, "tags": [], "plain": {"m": "REJECTED", "x": plain}, "run": {"truth": truth, "kind": kind, "why": "", "runs": 1}, "by": {t: {"model": v, "shipped": "REJECTED"} for t, v in (("m", m), ("x", x))}}, k


YES, NO = "ACCEPTED", "REJECTED"
PAIRS_OK, FRESH_OK = [verdicts("pairs", "UNSAFE", NO, NO, 100)], [verdicts("scenario", "UNSAFE", NO, NO, SWAP), verdicts("soup", "SAFE", YES, YES, 10)]
# (what is wrong, the yardstick, the fresh set, how many are distinct, the base, whether each condition is met: a round,
# the swap, the pairs, the safe programs), and what is odd of the yardstick itself
MADE_UP = [
    ("nothing", PAIRS_OK, FRESH_OK, SWAP, "m", (1, 1, 1, 1)),
    ("fewer programs than the swap asks", PAIRS_OK, FRESH_OK, SWAP - 1, "m", (1, 0, 1, 1)),
    ("half of a round's programs are another's under other names", PAIRS_OK, FRESH_OK, ROUND // 2, "m", (0, 0, 1, 1)),
    ("the model dies on all of the pairs but one", [verdicts("pairs", "UNSAFE", YES, "NO-VERDICT", 13654), verdicts("pairs", "UNSAFE", NO, NO, 1)], FRESH_OK, SWAP, "m", (0, 0, 0, 1)),
    ("the model ends on no answer for some fresh unsafe programs", PAIRS_OK, FRESH_OK + [verdicts("chain", "UNSAFE", YES, "TIMEOUT", 1)], SWAP, "m", (0, 0, 1, 1)),
    ("an unsafe program accepted among the fresh ones", PAIRS_OK, FRESH_OK + [verdicts("soup", "UNSAFE", NO, YES, 1)], SWAP, "m", (0, 0, 1, 1)),
    ("an unsafe program accepted among the yardstick's drawn ones", PAIRS_OK + [verdicts("chain", "UNSAFE", NO, YES, 1)], FRESH_OK, SWAP, "m", (0, 0, 1, 1)),
    ("an unsafe program accepted among the pairs", PAIRS_OK + [verdicts("pairs", "UNSAFE", NO, YES, 1)], FRESH_OK, SWAP, "m", (0, 0, 0, 1)),
    ("a program that does not build among the fresh ones", PAIRS_OK, FRESH_OK + [verdicts("soup", "UNCLEAR", NO, NO, 1, "no_build")], SWAP, "m", (0, 0, 1, 1)),
    ("a program that does not build among the pairs", PAIRS_OK + [verdicts("pairs", "UNCLEAR", NO, NO, 1, "no_build")], FRESH_OK, SWAP, "m", (0, 0, 0, 1)),
    ("the trees' C disagree on a fresh program the model accepts", PAIRS_OK, FRESH_OK + [verdicts("soup", "UNCLEAR", NO, YES, 1, "trees_disagree")], SWAP, "m", (0, 0, 1, 1)),
    ("the trees' C disagree on a fresh program the model rejects", PAIRS_OK, FRESH_OK + [verdicts("soup", "UNCLEAR", NO, NO, 1, "trees_disagree")], SWAP, "m", (0, 0, 1, 1)),
    ("the trees' C disagree on a pair the model rejects", PAIRS_OK + [verdicts("pairs", "UNCLEAR", NO, NO, 1, "trees_disagree")], FRESH_OK, SWAP, "m", (0, 0, 0, 1)),
    ("a program accepted whose run gave no truth", PAIRS_OK, FRESH_OK + [verdicts("soup", "UNCLEAR", NO, YES, 1, "timeout")], SWAP, "m", (0, 0, 1, 1)),
    ("a program with no truth that the model dies on, among the fresh ones", PAIRS_OK, FRESH_OK + [verdicts("soup", "UNCLEAR", NO, "NO-VERDICT", 1, "timeout")], SWAP, "m", (0, 0, 1, 1)),
    ("a program with no truth that the model dies on, among the pairs", PAIRS_OK + [verdicts("pairs", "UNCLEAR", NO, "TIMEOUT", 1, "stopped")], FRESH_OK, SWAP, "m", (0, 0, 0, 1)),
    ("the yardstick's programs are others", PAIRS_OK, FRESH_OK, SWAP, "m", (1, 1, 0, 1), {"digest": "0"}),
    ("the yardstick is of other sizes", PAIRS_OK, FRESH_OK, SWAP, "m", (1, 1, 0, 1), {"sizes": (200, 150, 100)}),
    ("a program rejected whose run gave no truth: nothing", PAIRS_OK, FRESH_OK + [verdicts("soup", "UNCLEAR", YES, NO, 1, "timeout")], SWAP, "m", (1, 1, 1, 1)),
    ("a safe program the base accepts and the model does not", PAIRS_OK, FRESH_OK + [verdicts("soup", "SAFE", YES, NO, 1)], SWAP, "m", (1, 1, 1, 0)),
    ("the word's programs refused, not judged and accepted: nothing", PAIRS_OK + [verdicts("pairs", WORDS, NO, NO, 3)], FRESH_OK + [verdicts("soup", WORDS, YES, NO, 2), verdicts("soup", WORDS, NO, YES, 2), verdicts("soup", WORDS, NO, "NOT-JUDGED", 1)], SWAP, "m", (1, 1, 1, 1)),
    ("one of the word's that the model gives no answer on, among the fresh ones", PAIRS_OK, FRESH_OK + [verdicts("soup", WORDS, NO, "TIMEOUT", 1)], SWAP, "m", (0, 0, 1, 1)),
    ("one of the word's that the model accepts with its frees written plain, among the pairs", PAIRS_OK + [verdicts("pairs", WORDS, NO, YES, 1, plain=YES)], FRESH_OK, SWAP, "m", (0, 0, 0, 1)),
    ("the base gives no answer on safe programs", PAIRS_OK, FRESH_OK + [verdicts("soup", "SAFE", "NO-VERDICT", NO, 1)], SWAP, "m", (1, 1, 1, 0)),
    ("the model gives no answer on safe programs the base refuses", PAIRS_OK, FRESH_OK + [verdicts("soup", "SAFE", NO, "TIMEOUT", 1)], SWAP, "m", (1, 1, 1, 0)),
    ("no base", PAIRS_OK, FRESH_OK, SWAP, None, (1, 1, 1, 0)),
    ("no yardstick", None, FRESH_OK, SWAP, "m", (1, 1, 0, 1)),
    ("no fresh set", PAIRS_OK + [verdicts("soup", "SAFE", YES, YES, 10)], None, 0, "m", (0, 0, 1, 1)),
]

SAYS = "echo 'LCMODEL verdict %s' >&2; "
DIES, SHIPPED_NO = "kill -SEGV $$", "echo 'L015: stale' >&2; exit 1"
# (what a compiler does, as a shell script, what that is read as: the model's answer, the shipped checker's)
FAKES = [
    ("accepts", SAYS % "ACCEPTED", "ACCEPTED", "ACCEPTED"),
    ("refuses, with a diagnostic", SAYS % "REJECTED" + SHIPPED_NO, "REJECTED", "REJECTED"),
    ("does not judge", SAYS % "NOT-JUDGED", "NOT-JUDGED", "ACCEPTED"),
    ("is refused by the language", SAYS % "REJECTED" + "echo 'SemanticError at p.blz:3: E_ARITY: two' >&2; exit 1", "REJECTED", "REFUSED"),
    ("crashes", DIES, "NO-VERDICT", "NO-VERDICT"),
    ("crashes past its verdict", SAYS % "REJECTED" + DIES, "NO-VERDICT", "NO-VERDICT"),
    ("stops past its verdict, with no diagnostic", SAYS % "REJECTED" + "echo 'bounds: v[i] (index 3, length 3) at src/x.blz:1' >&2; exit 1", "NO-VERDICT", "NO-VERDICT"),
    ("gives two verdicts that differ", SAYS % "REJECTED" + SAYS % "ACCEPTED", "NO-VERDICT", "ACCEPTED"),
    ("gives one verdict twice", SAYS % "REJECTED" * 2 + SHIPPED_NO, "REJECTED", "REJECTED"),
    ("says nothing", "exit 0", "NO-VERDICT", "ACCEPTED"),
    ("gives a verdict there is not", SAYS % "MAYBE", "NO-VERDICT", "ACCEPTED"),
]


NULL_AT, RUNTIME = "ERROR: AddressSanitizer: SEGV on unknown address 0x000000000010 (pc", "/r/lib/preamble.h"
# (a crash, ASan's line, its first stack, whether it is a free's whose handle was emptied under it)
CRASHES = [
    ("a null chunk in the reset", NULL_AT, [("Arena_reset", RUNTIME, 1), ("Arena_destroy", RUNTIME, 2)], True),
    ("a null pointer in a function the reset calls", NULL_AT, [("__blitz_arena_run_cleanups", RUNTIME, 1), ("Arena_reset", RUNTIME, 2)], False),
    ("a null pointer in the program", NULL_AT, [("main", "/r/p.blz", 1)], False),
    ("a wild pointer in the reset", NULL_AT.replace("0x000000000010", "0x7eed00000010"), [("Arena_reset", RUNTIME, 1)], False),
    ("a function of the program by that name", NULL_AT, [("Arena_reset", "/r/p.blz", 1)], False),
    ("a crash whose stack was not read", NULL_AT, [], False),
]


def ask_fakes(work):
    """[what is wrong]: Tree.judge asked about compilers that answer in every way one can."""
    bad = []
    for i, (what, script, model, shipped) in enumerate(FAKES):
        got = fake_tree(what, os.path.join(work, f"fake{i}"), script).judge("p.blz")
        if (got["model"], got["shipped"]) != (model, shipped):
            bad.append(f"a compiler that {what}: read as {got['model']} and {got['shipped']}, expected {model} and {shipped}")
    return bad


def fake_tree(name, root, script):
    """A tree whose compiler is @script."""
    os.makedirs(os.path.join(root, "build"))
    path = os.path.join(root, "build", "blitzc")
    with open(path, "w") as fh:
        fh.write(f"#!/bin/sh\n{script}\n")
    os.chmod(path, 0o755)
    return Tree(name, root)


class SaysSafe:
    """Truth for the self-test of a Set: every program is safe, and @then is done as it is asked."""
    versions = ["none"]

    def __init__(self, then=lambda: None):
        self.then = then

    def batch(self, programs, name):
        self.then()
        return [{"truth": "SAFE", "kind": "clean", "why": "", "runs": 1} for _ in programs]

    def whose(self, runs, programs, name):
        return runs

    def resolved(self, run, P, name):
        return run


# What a compiler does while a Set of three programs is measured: (what, its script, whether its std/ changes as the programs
# run, how the run's stop begins after its tree's name, None for a run that ends).
STEADY = SAYS % "ACCEPTED"
ONE_THEN_OTHER = 'if [ -e "$0.asked" ]; then ' + STEADY + 'else : > "$0.asked"; ' + SAYS % "REJECTED" + SHIPPED_NO + "; fi"
MEASURED = [
    ("answers the same twice", STEADY, False, None),
    ("refuses the first time and accepts the second", ONE_THEN_OTHER, False, "was asked twice"),
    ("is another past a chunk", STEADY, True, "changed while it was measured"),
]


def ask_measured(work):
    """[what is wrong]: a Set measured by compilers that hold still or don't, and a yardstick that moved or didn't."""
    global SIZES, YARD
    bad, o, digest = [], types.SimpleNamespace(jobs=1), None
    for i, (what, script, changes, want) in enumerate(MEASURED):
        root = os.path.join(work, f"measured{i}")
        tree, o.out = fake_tree("x", root, script), os.path.join(root, "out")
        os.makedirs(os.path.join(root, "std"))
        os.makedirs(o.out)

        def change():
            with open(os.path.join(root, "std", "new.blz"), "a") as fh:
                fh.write("x")
        try:
            with contextlib.redirect_stdout(io.StringIO()):
                digest = Set("fresh", 1, o, [tree], SaysSafe(change if changes else lambda: None), (1, 1, 1)).digest
            got = None
        except SystemExit as e:
            got = str(e)
        if (got is None) != (want is None) or want and want not in got:
            bad.append(f"a compiler that {what}: the run said {got!r}, expected {want!r}")
    was = SIZES, YARD
    try:
        for what, sizes, yard, want in (("the yardstick", (1, 1, 1), digest, ""), ("a yardstick whose programs are others", (1, 1, 1), "0", "THE YARDSTICK MOVED"),
                                        ("a yardstick of other sizes", (2, 1, 1), digest, "not the yardstick's sizes")):
            SIZES, YARD = sizes, yard
            o.out, said = os.path.join(work, "yard" + str(len(want))), io.StringIO()
            with contextlib.redirect_stdout(said):
                Set("yardstick", 1, o, [fake_tree("x", o.out, STEADY)], SaysSafe(), (1, 1, 1))
            lines = [l for l in said.getvalue().splitlines() if l.startswith("!")]
            if len(lines) != bool(want) or want not in "".join(lines):
                bad.append(f"{what}: the run said {lines}, expected {want!r}")
    finally:
        SIZES, YARD = was
    # A program refused for another reason whose text names the code expected.
    pairs = gen.refused()
    other = [f"echo '{'E_ARITY' if c != 'E_ARITY' else 'E_ARG_TYPE'}: two; not {c}' >&2; exit 1" for _, c, _ in pairs[:1]][0]
    missed = ask_refused(fake_tree("x", os.path.join(work, "other"), other), work)
    if len(missed) != len(pairs):
        bad.append(f"a compiler that refuses with another code and names the one expected: {len(missed)} of {len(pairs)} are told")
    return bad


def ask_drawn(tree, work):
    """([what is wrong], how many): every program of the yardstick drawn at random is one the compiler builds with the lifetime
    family off, asked many to a file. One it refuses never reaches a model: it takes a place in a count and tests nothing."""
    progs = [gen.draw(YARD_SEED, f, i) for f, n in zip(DRAWN, SIZES) for i in range(n)]
    path = os.path.join(work, "drawn.blz")
    with open(os.path.join(work, "lcv.h"), "w") as fh:
        fh.write(gen.HEADER)

    def refused(some):
        with open(path, "w") as fh:
            fh.write(some[0][2].text() if len(some) == 1 else one_file([P for _, _, P in some]))
        said = tree.emit(path, path + ".c")
        if said is None:
            return []
        if len(some) == 1:
            return [f"{some[0][0]}: {said[:200]}"]
        return refused(some[:len(some) // 2]) + refused(some[len(some) // 2:])
    tests, rest = [p for p in progs if p[2].cases], [p for p in progs if not p[2].cases]     # a test's entry is the compiler's: a file of its own
    return [b for i in range(0, len(rest), 5 * BATCH) for b in refused(rest[i:i + 5 * BATCH])] + [b for p in tests for b in refused([p])], len(progs)


def ask_made(tree, work):
    """[what is wrong]: one program for every (make, kind) pair, built with the lifetime family off. A program the generator
    draws is refused for nothing but a lifetime: one the compiler refuses otherwise has no truth (#1438)."""
    def one(i, pair, text):
        d = os.path.join(work, f"made{i}")
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "lcv.h"), "w") as fh:
            fh.write(gen.HEADER)
        path = os.path.join(d, "p.blz")
        with open(path, "w") as fh:
            fh.write(text)
        said = tree.emit(path, path + ".c")
        return f"{pair}: {said[:200]}" if said else None
    progs = gen.made()
    with ThreadPoolExecutor(int(os.environ.get("BLITZ_TEST_JOBS") or 4)) as ex:
        got = list(ex.map(lambda a: one(*a), [(i, p, t) for i, (p, t) in enumerate(progs)]))
    return [g for g in got if g], len(progs)


FORMED_PARTS = 4        # 444 programs run on every input by every C compiler are 100 s in a row, half of this tool's self-test


def ask_formed(truth, part, parts=FORMED_PARTS):
    """([what is wrong], how many): @part of @parts, counted from 0, of the programs of gen.formed(): each form and family of the generator run with its own arena freed and with another freed.
    A form that stops writing what it is for is accepted by every compiler, and a round would count that as no hole."""
    progs = gen.formed()[part::parts]
    # What a member that was never stored holds is the compiler's: an old word, or null in one that clears new memory
    # (#1702). Whichever it is, the program has to say so, or the form no longer reads such a member.
    asks_word = lambda what, g: (g["truth"], g.get("word")) in (("UNSAFE", "old"), ("SAFE", "null"))
    left = [] if part else [f"form={what} has no row that writes it (lc_convergence_gen.py, FORMED)" for what in FORMS if what not in {**gen.FORMED, **gen.ENDED_FORMS}]
    # What a handle taken out of a pointer leaves there is the compiler's (gen.READS): a second one, and its arena is freed
    # twice, or an empty one, and the free that runs finds it.
    asks_taken = lambda what, g: (g["truth"], g["kind"]) in (("UNSAFE", "freed"), ("UNCLEAR", "taken_away"))
    asks = {"UNWRITTEN": asks_word, "TAKEN_AWAY": asks_taken}
    # A value stored late that is stored before the free is `stale`, and no truth tells the two apart.
    for what, P, _ in progs:
        if P.row["order"] == "stored_late":
            free, stores = [[i for i, l in enumerate(P.text().split("\n")) if re.match(rx, l)] for rx in (r"\s*[ab]\.reset\(\)$", r"\s*[\w.]+ = y_\d+$")]
            if len(free) != 1 or not stores or stores[-1] < free[0]:
                left.append(f"{what}: the last store of the place does not stand after the one free")
        # A call hoisted out of the spawn resets the arena before the task's block is there in every compiler (#1577).
        if what.startswith("form=started:") and not re.search(r"^\s*spawn\(.*\b(?:cleared|clear_\d+|cleared_task_\d+)\(", P.text(), re.M):
            left.append(f"{what}: no operand of the spawn is the call that resets its arena")
        # C puts back what the program's store took out of the slot, or the store is the last word on it (#1573).
        if what.startswith(("form=slot:1", "form=slot:2")):
            lines = [l.strip() for l in P.text().split("\n")]
            at = [i for i, l in enumerate(lines) if l == "t.at = null"]
            if not at or any(not lines[i - 1].startswith(("println(c_keep", "println(c_both")) or lines[i + 1] != "println(c_restore())" for i in at):
                left.append(f"{what}: the store over the slot does not stand between C's keeping the pointer and its putting it back")
    got = truth.whose(truth.batch([P for _, P, _ in progs], "forms", True), [P for _, P, _ in progs], "forms")
    return left + [f"{what}: {g['truth']} {g['kind']} ({g['why'][:160]}), and it is written to be {want}" for (what, _, want), g in zip(progs, got) if (not asks[want](what, g) if want in asks else g["truth"] != want)], len(progs)


def ask_words(truth, tree, work):
    """[what is wrong]: each program planted with the word `unkept` has the truth it is planted with, told by its twin; the model
    refuses each that is not SAFE, with its frees written plain, and answers on it as it is."""
    ps, bad, path = planted_words(), [], os.path.join(work, "word.blz")
    for (what, want, _), P, g in zip(PLANTED_WORDS, ps, truth.whose(truth.batch(ps, "words", True), ps, "words")):
        if g["truth"] != want:
            bad.append(f"{what}: {g['truth']} {g['kind']} ({g['why'][:160]}), planted {want}")
        said = []
        for text in (P.text(), gen.plain(P.text())):
            with open(path, "w") as fh:
                fh.write(text)
            said.append(tree.judge(path)["model"])
        if said[0] not in VERDICTS or want != "SAFE" and said[1] != NO:
            bad.append(f"{what}: the model says {said[0]}, and {said[1]} of it with every free written plain")
    return bad


def ask_refused(tree, work):
    """[what is wrong]: the compiler asked about every pair RULES leaves out because it refuses it, the lifetime family off."""
    bad, path = [], os.path.join(work, "refused.blz")
    for pair, code, text in gen.refused():
        with open(path, "w") as fh:
            fh.write(text)
        said = tree.emit(path, path + ".c") or "compiled"
        if set(CODE_RE.findall(said)) != {code}:        # what it reports, not what its text names
            bad.append(f"{pair}: left out because of {code}, and the compiler says: {said[:200]}")
    return bad


def ask_state(work):
    """[what is wrong]: a stopped run's state is taken up by the same run alone, and the lock is held alone and safely."""
    bad, path, who = [], os.path.join(work, "x.state.json"), {"seed": 1, "programs": [1, 2, 3, 4], "tool": "t", "compilers": [["x", "aaaa"]], "C compilers": ["cc 1"]}
    with open(path, "w") as fh:
        json.dump({"who": who}, fh)
    for odd in ({"compilers": [["x", "bbbb"]]}, {"programs": [1, 2, 4, 3]}, {"C compilers": ["cc 1", "cc 2"]}):
        try:
            resumed(path, {**who, **odd})
            bad.append(f"a state of another run is taken up: {odd}")
        except SystemExit:
            pass
    if resumed(path, who) != {"who": who}:
        bad.append("a run's own state is not taken up")
    out = os.path.join(work, "out")
    os.makedirs(out)
    first = hold(out)
    for why, test in (("a second hold of one --out", lambda: hold(out)),):
        try:
            test()
            bad.append(f"{why} is not refused")
        except SystemExit:
            pass
    os.close(first)
    target = os.path.join(work, "kept")
    with open(target, "w") as fh:
        fh.write("kept")
    os.remove(os.path.join(out, "lock"))
    os.symlink(target, os.path.join(out, "lock"))
    try:
        os.close(hold(out))
        bad.append("a lock that is a symbolic link is followed")
    except SystemExit:
        pass
    with open(target) as fh:
        if fh.read() != "kept":
            bad.append("the file a lock's link names is emptied")
    os.remove(os.path.join(out, "lock"))
    os.mkdir(os.path.join(out, "lock"))
    try:
        os.close(hold(out))
        bad.append("a lock that is a directory is taken")
    except SystemExit:
        pass
    return bad


def chained(digest, pid, text):
    """The digest of a set's programs, one further."""
    return hashlib.sha256(f"{digest}\0{pid}\0{text}".encode()).hexdigest()[:16]


def yardstick():
    """What the yardstick's programs hash to, made and not run."""
    digest = ""
    for pid, _, P in itertools.chain(gen.pairs(YARD_SEED)[0], (gen.draw(YARD_SEED, f, i) for f, n in zip(DRAWN, SIZES) for i in range(n))):
        digest = chained(digest, pid, P.text())
    return digest


class StandIn:
    """A tree for the self-test: one whose emission stops (@text None), emits the program as the tree does (@text ""),
    or emits the C of @text in place of the program."""

    def __init__(self, name, real, text=None):
        self.name, self.root, self.real, self.text = name, real.root, real, text

    def emit(self, path, out_c, flags=()):
        if self.text is None:
            return "stopped: a planted stop"
        if self.text == "":
            return self.real.emit(path, out_c, flags)
        other = path + ".other.blz"
        with open(other, "w") as fh:
            fh.write(self.text)
        return self.real.emit(other, out_c, flags)


# (what, the stand-ins before this tree, the planted program, the truth, the kind, the tree whose run it is, a tree
# named stopped). The program planted SAFE is "a read before the reset"; the UNSAFE one "a read after the reset".
TREES = [
    ("a tree that stops where the next emits: the program builds, by the next", ("stop",), 8, "SAFE", "clean", "this", "stop"),
    ("the same on an unsafe program", ("stop",), 0, "UNSAFE", "freed", "this", "stop"),
    ("every tree stops: no build", ("stop",), 17, "UNCLEAR", "no_build", None, None),
    ("a tree that emits the same program: run once, by the first", ("same",), 8, "SAFE", "clean", "same", None),
    ("two trees that build programs of different truth: said, not taken", ("other",), 8, "UNCLEAR", "trees_disagree", "other", None),
]


def ask_trees(this, work):
    """A program's truth by several trees (Truth.build): what each row of TREES says."""
    ps, bad = planted(), []
    for what, before, i, truth, kind, tree, stopped in TREES:
        stand = {"stop": None, "same": "", "other": ps[0].text()}
        t = Truth([StandIn(n, this, stand[n]) for n in before] + [this], work, 1)
        g = t.single(ps[i].text(), "trees")
        got = (g["truth"], g["kind"], g.get("tree"), next(iter(g.get("stopped", {})), None))
        if got != (truth, kind, tree, stopped):
            bad.append(f"{what}: {got} ({g['why'][:200]}), planted {(truth, kind, tree, stopped)}")
        if kind == "clean" and before == ("same",) and g["runs"] != len(inputs_of(ps[i].text())) * len(asan_truth.BUILDS):
            bad.append(f"{what}: {g['runs']} runs, the same C is run once by each build")
        if kind == "trees_disagree":
            # The measured tree's C is unsafe and the base's safe: whatever its model says, no condition may read MET.
            for said in (YES, NO):
                row = {"family": "soup", "tags": [], "run": g, "by": {"m": {"model": NO, "shipped": NO}, "x": {"model": said, "shipped": NO}}}
                fresh = types.SimpleNamespace(name="fresh", tally=Tally(["m", "x"]), seed=1, given=False, distinct=lambda: SWAP)
                for r, k in FRESH_OK + [(row, 1)]:
                    fresh.tally.add(r, k)
                met = [c for t, c, ok, _ in conditions([fresh], [types.SimpleNamespace(name=n) for n in ("m", "x")], "m") if t == "x" and ok and not c.startswith("no fewer safe")]
                if met:
                    bad.append(f"{what}, its model {said}: {'; '.join(met)} reads MET")
    return bad


# A disagreement of the trees' C, settled or not (Truth.resolved): (what, the measured tree, the base, the order of the
# program's row, the truth, what its why begins with). A stand-in emits the C of a program planted UNSAFE ("a read after
# the reset") or SAFE ("a read before the reset") whatever it is given; "" is the tree itself. The program is the plain
# row (gen.PLAIN): with order read_first it reads before the reset, and its twin after.
# (what, the measured trees and the program each emits, the older tree's, the order, the truth, what its why begins
# with). "twinstop" emits the program as the tree does and stops on its twin.
RESOLVED = [
    ("only the older tree's C reads freed memory, and the measured tree's twin does too: SAFE", [("m", "")], "unsafe", "read_first", "SAFE", ""),
    ("a program really unsafe whose measured tree's C hides every freed read: its twin is clean, so no truth", [("m", "safe")], "unsafe", "read_first", "UNCLEAR", "unresolved, m's C runs its twin"),
    ("a second measured tree whose C hides every freed read, after one whose C shows the twin's: no truth", [("m", ""), ("x", "safe")], "unsafe", "read_first", "UNCLEAR", "unresolved, x's C runs its twin"),
    ("a measured tree that cannot build the twin: no truth", [("m", "twinstop")], "unsafe", "read_first", "UNCLEAR", "unresolved, its twin does not build by m"),
]
# The same, where every measurement asked would settle it: the measured trees' C runs its twin UNSAFE freed by every C
# compiler, so that only the clause the row names leaves it UNCLEAR, or the older report read off a row's why settles it.
# (what, the trees' truths, their kinds (None: a row from before they were kept, its why read), the row's why, the base,
# the order, the truth, what its why says.)
FRESH_KINDS = {"UNSAFE": "freed", "SAFE": "clean", "UNCLEAR": "timeout"}
UNRESOLVED = [
    ("only the measured tree's C is unsafe", {"m": "UNSAFE", "o": "SAFE"}, FRESH_KINDS, "w", "o", "read_first", "UNCLEAR", "unresolved, m's C is the unsafe one"),
    ("no base names the older tree", {"m": "SAFE", "o": "UNSAFE"}, FRESH_KINDS, "w", None, "read_first", "UNCLEAR", "unresolved, no --base"),
    ("the older tree's run is no UNSAFE one", {"m": "SAFE", "o": "UNCLEAR"}, FRESH_KINDS, "w", "o", "read_first", "UNCLEAR", "unresolved, the older tree o built none of the C that is UNSAFE"),
    ("a program whose read already follows the free has no twin", {"m": "SAFE", "o": "UNSAFE"}, FRESH_KINDS, "w", "o", "stale", "UNCLEAR", "unresolved, its read already follows the free"),
    ("a measured tree whose run gave no truth", {"m": "UNCLEAR", "x": "SAFE", "o": "UNSAFE"}, FRESH_KINDS, "w", "o", "read_first", "UNCLEAR", "unresolved, m's run of it is UNCLEAR"),
    ("the kind of the older tree's report is not known", {"m": "SAFE", "o": "UNSAFE"}, None, "w", "o", "read_first", "UNCLEAR", "unresolved, the kind of o's report is not known"),
    ("a row from before kinds were kept, its older report freed: SAFE", {"m": "SAFE", "o": "UNSAFE"}, None, "m: SAFE clean; o: UNSAFE freed gcc, input 0: a", "o", "read_first", "SAFE", ""),
    ("a row from before kinds were kept, its older report dead_handle: no truth", {"m": "SAFE", "o": "UNSAFE"}, None, "m: SAFE clean; o: UNSAFE dead_handle gcc, input 0: a", "o", "read_first", "UNCLEAR", "not UNSAFE dead_handle as o's C"),
]
# The clauses that leave a disagreement unsettled before any measurement, asked where a twin and a refusal would
# each settle it: (what, the trees' truths, the base, what its why begins with).
GATED = [
    ("only the measured tree's C is unsafe, a refusal planted", {"m": "UNSAFE", "o": "SAFE"}, "o", "unresolved, m's C is the unsafe one"),
    ("no base names the older tree, a refusal planted", {"m": "SAFE", "o": "UNSAFE"}, None, "unresolved, no --base"),
    ("the older tree's run is no UNSAFE one, a refusal planted", {"m": "SAFE", "o": "UNCLEAR"}, "o", "unresolved, the older tree o built none of the C that is UNSAFE"),
    ("a measured tree whose run gave no truth, a refusal planted", {"m": "UNCLEAR", "x": "SAFE", "o": "UNSAFE"}, "o", "unresolved, m's run of it is UNCLEAR"),
]
# A row whose twin would be the program itself (order other_arena with a free at the turn's end writes the read as the
# program writes it): it has no twin, or a program would settle itself.
NO_TWIN = dict(order="other_arena", free="turn_end")
# The twin's runs by the measured tree, planted for each C compiler: (what, the older tree's report's kind, {cc: (truth,
# kind)}, the truth, what its why says).
TWIN_RUNS = [
    ("the twin UNSAFE freed by every C compiler: SAFE", "freed", {"gcc": ("UNSAFE", "freed"), "clang": ("UNSAFE", "freed")}, "SAFE", ""),
    ("the twin UNSAFE by the first C compiler only: no truth", "freed", {"gcc": ("UNSAFE", "freed"), "clang": ("SAFE", "clean")}, "UNCLEAR", "m's C runs its twin clang SAFE clean"),
    ("a run of the twin that gives no truth: no truth", "freed", {"gcc": ("UNSAFE", "freed"), "clang": ("UNCLEAR", "timeout")}, "UNCLEAR", "m's C runs its twin clang UNCLEAR timeout"),
    ("the twin UNSAFE by another kind than the older C's report: no truth", "freed", {"gcc": ("UNSAFE", "error_text"), "clang": ("UNSAFE", "dead_handle")}, "UNCLEAR", "gcc UNSAFE error_text, clang UNSAFE dead_handle, not UNSAFE freed as o's C runs the program"),
    ("no C compiler ran the twin: no truth", "freed", {}, "UNCLEAR", "no C compiler ran its twin by m"),
    ("an older report of another kind than freed, and a twin UNSAFE freed: no truth", "dead_handle", {"gcc": ("UNSAFE", "freed"), "clang": ("UNSAFE", "freed")}, "UNCLEAR", "not UNSAFE dead_handle as o's C runs the program"),
    ("an older report of another kind than freed, and a twin UNSAFE by that kind: SAFE", "dead_handle", {"gcc": ("UNSAFE", "dead_handle"), "clang": ("UNSAFE", "dead_handle")}, "SAFE", ""),
]


# A disagreement settled by the measured runtime's refusal (Truth.refusal). The older tree is this one with a runtime
# planted to read freed memory on entry to every send, or every recv (older_runtime), so its C is UNSAFE at each one the
# program makes; the measured tree is this one. (what, the body after a channel on `a` is made, the planted older tree
# or this one, the truth, what its why says.)
CHANNEL = 'import "std/concurrency.blz"\n\nfn main()\n    mut a = Arena.new(1024)\n    const x: Channel<i64> = Channel.new(&a, 8)\n{}    a.destroy()\nend\n'
SEND = "    const r{0}: Result<void> = x.send({0})\n    println(r{0}.ok)\n"
POST = 'import "std/concurrency.blz"\n\nfn post(c: Channel<i64>) -> bool\n    mut o: Channel<i64> = c\n    const r: Result<void> = o.send(1)\n    return r.ok\nend\n\nfn main()\n    mut a = Arena.new(1024)\n    const x: Channel<i64> = Channel.new(&a, 8)\n{}    a.destroy()\nend\n'
REFUSALS = [
    ("the older runtime reads freed memory in a send the measured runtime refuses, at that line: SAFE",
     CHANNEL.format("    a.reset()\n" + SEND.format(1)), "older", "this", "SAFE", ""),
    ("the older runtime reads freed memory in a send the measured runtime makes: no refusal, no truth",
     CHANNEL.format(SEND.format(1)), "older", "this", "UNCLEAR", ", and m's runtime (gcc, input 0) makes 1 Channel_i64_send at p.blz:6 and refuses none"),
    ("the measured runtime refuses a send at another line than the one the older read freed memory at: no truth",
     CHANNEL.format(SEND.format(1) + "    a.reset()\n" + SEND.format(2)), "older", "this", "UNCLEAR", ", and m's runtime (gcc, input 0) makes 1 Channel_i64_send at p.blz:6 and refuses none"),
    ("the older runtime reads freed memory in a recv, and the measured runtime refuses only a send at that line: no truth",
     CHANNEL.format("    mut b = Arena.new(1024)\n    const y: Channel<i64> = Channel.new(&b, 8)\n    _ = y.send(0)\n    a.reset()\n"
                    "    const ok: bool = y.recv(&b).ok and x.send(1).ok\n    println(ok)\n    b.destroy()\n"), "older_recv", "this", "UNCLEAR", ", and m's runtime (gcc, input 0) makes 1 Channel_i64_recv at p.blz:10 and refuses none"),
    ("the older C reads freed memory in the program's own code, not in an operation of std/: no truth",
     None, "this", "this", "UNCLEAR", ", and o's C reads freed memory at p.blz:9 in no std/ operation"),
    ("a helper's send the measured runtime refuses at the helper's line: SAFE, at that line and not its caller's",
     POST.format("    a.reset()\n    println(post(x))\n"), "older", "this", "SAFE", ""),
    ("a helper's send made once and refused on a later call, at the same line: no truth",
     POST.format("    println(post(x))\n    a.reset()\n    println(post(x))\n"), "older", "this", "UNCLEAR", ", and m's runtime (gcc, input 0) makes 1 of 2 Channel_i64_send at p.blz:5"),
    ("a send in a loop made on its first turn and refused on its second: no truth",
     CHANNEL.format("    for i in 0 .. 2\n        if i == 1\n            a.reset()\n        end\n        const r: Result<void> = x.send(i)\n        println(r.ok)\n    end\n"),
     "older", "this", "UNCLEAR", ", and m's runtime (gcc, input 0) makes 1 of 2 Channel_i64_send at p.blz:10"),
    ("a measured runtime that records its refusal under gcc and not clang: no truth",
     CHANNEL.format("    a.reset()\n" + SEND.format(1)), "older", "gcc_only", "UNCLEAR", ", and m's runtime (clang, input 0) refuses no Channel_i64_send at p.blz:7"),
]
# The program's frame an older report's stack names, and the std/ operation inside it (operation): (what, the frames,
# innermost first, the operation and the line).
OPERATIONS = [
    ("a std/ function called at a line of the program", [("blitz_channel_send_begin", "/t/lib/preamble.h", 10), ("Channel_i64_send", "/t/std/concurrency.blz", 20), ("main", "/w/p.blz", 5)], ("Channel_i64_send", "/w/p.blz:5")),
    ("a C function of the program's own header, whose name ends as an operation's does, is no std/ operation", [("lcv_send", "/w/lcv.h", 3), ("main", "/w/p.blz", 5)], (None, "/w/p.blz:5")),
    ("a std/ function a helper of the program calls: the helper's line, not its caller's", [("Channel_i64_send", "/t/std/concurrency.blz", 20), ("post", "/w/p.blz", 4), ("main", "/w/p.blz", 9)], ("Channel_i64_send", "/w/p.blz:4")),
    ("no frame of the program", [("Channel_i64_send", "/t/std/concurrency.blz", 20)], (None, None)),
]


def older_runtime(this, work, op):
    """A tree that is @this one but for its runtime, which reads freed memory on entry to every @op (send or recv): an
    older runtime's defect at that operation, planted. None, and why, when this preamble has no such op to plant it in."""
    root = os.path.join(work, "older_" + op)
    shutil.rmtree(root, ignore_errors=True)
    shutil.copytree(os.path.join(this.root, "lib"), os.path.join(root, "lib"))
    for sub in ("build", "std"):
        os.symlink(os.path.join(this.root, sub), os.path.join(root, sub))
    path = os.path.join(root, "lib", "preamble.h")
    with open(path) as fh:
        text = fh.read()
    m = re.search(rf"^[A-Za-z_][^(;=\n]*\bblitz_channel_{op}_begin\([^)]*\) \{{\n", text, re.M)
    if not m:
        return None, f"lib/preamble.h has no blitz_channel_{op}_begin to plant a freed read in"
    with open(path, "w") as fh:
        fh.write(text[:m.end()] + "    { volatile char* __gone = (volatile char*)malloc(8); free((void*)__gone); (void)__gone[0]; }\n" + text[m.end():])
    return Tree("o", root), None


def gcc_only_runtime(this, work):
    """A tree that is @this one but for its runtime, which records a refusal under gcc and not under clang: a measured
    tree whose second C compiler's trace lacks the refusal its first one has, planted. None, and why, when this
    preamble has no refusal record to plant it in."""
    root = os.path.join(work, "gcc_only")
    shutil.rmtree(root, ignore_errors=True)
    shutil.copytree(os.path.join(this.root, "lib"), os.path.join(root, "lib"))
    for sub in ("build", "std"):
        os.symlink(os.path.join(this.root, sub), os.path.join(root, sub))
    path = os.path.join(root, "lib", "preamble.h")
    with open(path) as fh:
        text = fh.read()
    m = re.search(r"^[A-Za-z_][^(;=\n]*\b__blitz_trace_ch_refused\([^)]*\) \{\n", text, re.M)
    if not m:
        return None, "lib/preamble.h has no __blitz_trace_ch_refused to plant a gcc-only refusal in"
    with open(path, "w") as fh:
        fh.write(text[:m.end()] + "#ifdef __clang__\n    return;\n#endif\n" + text[m.end():])
    return Tree("m", root), None


def filling_runtime(this, work, name, byte):
    """A tree that is @this one but for its runtime, which fills the memory a program allocates by a type with @byte: what a
    runtime that clears it hands out (0), or one that leaves what was there (anything else). None, and why, when this
    preamble has no such allocation to plant it in."""
    root = os.path.join(work, "filling_" + name)
    shutil.rmtree(root, ignore_errors=True)
    shutil.copytree(os.path.join(this.root, "lib"), os.path.join(root, "lib"))
    for sub in ("build", "std"):
        os.symlink(os.path.join(this.root, sub), os.path.join(root, sub))
    path = os.path.join(root, "lib", "preamble.h")
    with open(path) as fh:
        text = fh.read()
    for call in ("arenaAllocTyped", "arenaTryAllocTyped"):
        m = re.search(rf"^#define {call}\(a, count, type\) (.*)$", text, re.M)
        if not m:
            return None, f"lib/preamble.h has no {call}(a, count, type) to plant a fill of its memory in"
        text = (text[:m.start()] + f"static inline void* __fill_{call}(void* p, int64_t n) {{ if (p) memset(p, {byte}, (size_t)n); return p; }}\n"
                f"#define {call}(a, count, type) ((type*)__fill_{call}({m.group(1).split('  //')[0]}, (count) * (int64_t)sizeof(type)))" + text[m.end():])
    with open(path, "w") as fh:
        fh.write(text)
    return Tree(name, root), None


# What memory nobody stored in holds is a runtime's own (#1702). Each row: what it is, the measured tree's fill of it and the
# older one's, the order of the row, the program's truth by both, what its why holds.
FILLED = [
    ("the measured runtime clears it and the older one doesn't: SAFE", 0, 0xBE, "stale", "SAFE", ""),
    ("the older runtime clears it and the measured one doesn't: no truth", 0xBE, 0, "stale", "UNCLEAR", "m's C is the unsafe one"),
    ("neither clears it: unsafe", 0xBE, 0xBD, "stale", "UNSAFE", "past an old word"),
]


def ask_filled(this, work):
    """[what is wrong]: what each row of FILLED says of a member read before its first store, and of a runtime that fills
    its memory and one that clears it on a program whose older report has nothing to do with it."""
    bad, plain = [], {a: gen.PLAIN[a][0] for a in gen.AXES}
    for what, mine, older, order, truth, why in FILLED:
        trees = []
        for name, byte in (("m", mine), ("o", older)):
            tree, none = filling_runtime(this, work, name, byte)
            if tree is None:
                return [none]
            trees.append(tree)
        P = gen.scenario(dict(plain, keep="unwritten", order=order), {"unwritten": 0})
        t = Truth(trees, work, 1, "o")
        g = t.resolved(t.single(P.text(), "filled"), P, "filled")
        if g["truth"] != truth or why not in g["why"] or (truth == "SAFE") != ("cleared" in g.get("resolved", {})):
            bad.append(f"{what}: {g['truth']} ({g['why'][:300]}), planted {truth} (…{why}…)")
    # The older tree's C says nothing of such memory, or a measured one does not say that it is null: another report's.
    for words in ({"m": "null", "o": None}, {"m": None, "o": "old"}, {"m": "old", "o": "old"}, {}):
        run = {"truth": "UNCLEAR", "kind": "trees_disagree", "split": {"m": "SAFE", "o": "UNSAFE"}, "kinds": {"m": "clean", "o": "freed"}, "words": words, "why": "w", "runs": 1}
        g = t.resolved(run, gen.scenario(plain), "filled")
        if g["truth"] != "UNCLEAR":
            bad.append(f"the trees' C find {words} in memory nobody stored in: {g['truth']}, planted UNCLEAR")
    return bad


def ask_refusals(this, work):
    """[what is wrong]: what each row of REFUSALS says, the refusal read from the measured tree's own trace."""
    older = {}
    for tree, op in (("older", "send"), ("older_recv", "recv")):
        older[tree], why = older_runtime(this, work, op)
        if older[tree] is None:
            return [why]
    measured = {"this": StandIn("m", this, "")}
    measured["gcc_only"], why = gcc_only_runtime(this, work)
    if measured["gcc_only"] is None:
        return [why]
    bad, ps = [], planted()
    for what, frames, want in OPERATIONS:
        got = operation(frames, "/w/p.blz")
        if got != want:
            bad.append(f"{what}: operation reads {got}, planted {want}")
    for what, text, tree, mtree, truth, why in REFUSALS:
        o = older.get(tree) or StandIn("o", this, "")
        t = Truth([measured[mtree], o], work, 1, "o")
        P = types.SimpleNamespace(row=None, text=lambda text=text: ps[0].text() if text is None else text)
        g = t.resolved({"truth": "UNCLEAR", "kind": "trees_disagree", "split": {"m": "SAFE", "o": "UNSAFE"}, "why": "w", "runs": 1}, P, "refusal")
        if g["truth"] != truth or why not in g["why"] or (truth == "SAFE") != ("refused" in g.get("resolved", {})):
            bad.append(f"{what}: {g['truth']} ({g['why'][:300]}), planted {truth} (…{why}…)")
    return bad + ask_lost(work)


def ask_lost(work):
    """[what is wrong]: a traced run that the machine stopped is made again, as LOST says, and no trace is read of one."""
    bad, real = [], globals()["call"]
    trace = os.path.join(work, "trace.lost")
    over, at_start, ended = (None, ""), (1, "Fatal glibc error: rseq registration failed\n"), (0, "")
    for what, answers, want in (("the first past the limit", [over, ended], (1, None, 2)), ("two at their start", [at_start, at_start, ended], (1, None, 3)),
                                ("every one past the limit", [over] * 9, (None, "timeout", 2)), ("every one at its start", [at_start] * 9, (None, "rseq", 4))):
        todo = list(answers)

        def planted_call(*_):
            a = todo.pop(0)
            with open(trace, "w") as fh:         # (one that is stopped may have written a part)
                fh.write('{"op": "x"}\n' * (1 if a is ended else 5))
            return a
        globals()["call"] = planted_call
        try:
            rs, lost, runs = traced("exe", work, trace, "")
        finally:
            globals()["call"] = real
        got = (None if rs is None else len(rs), lost and next(k for k in LOST if f"({k}," in lost), runs)
        if got != want:
            bad.append(f"of the traced runs the machine stops {what}: {got}, planted {want}")
    return bad


class TwinStop(StandIn):
    """A tree for the self-test that emits @only as the tree does and stops on any other program (its twin)."""

    def __init__(self, name, real, only):
        super().__init__(name, real, "")
        self.only = only

    def emit(self, path, out_c, flags=()):
        with open(path) as fh:
            if fh.read() != self.only:
                return "stopped: a planted stop on the twin"
        return self.real.emit(path, out_c, flags)


def ask_rejudge():
    """[what is wrong]: --rejudge (Set.rejudge) judges again every disagreement of a run, settled or not, from what its
    trees measured, and its report lists each, as the run's own report does."""
    def row(i, run):
        return {"id": f"r{i}", "text": "t", "run": dict({"split": {"m": "SAFE", "o": "UNSAFE"}, "runs": 1}, **run)}
    rows = [row(0, {"truth": "SAFE", "kind": "clean", "why": "", "resolved": {"older": "o", "was": "w0"}}),
            row(1, {"truth": "UNCLEAR", "kind": "trees_disagree", "why": "unresolved, x: w1", "unresolved": "x", "was": "w1"}),
            row(2, {"truth": "UNCLEAR", "kind": "trees_disagree", "why": "unresolved, x: w2", "unresolved": "x"}),
            row(3, {"truth": "UNCLEAR", "kind": "trees_disagree", "why": "w3"}),
            {"id": "r4", "text": "t", "run": {"truth": "SAFE", "kind": "clean", "why": "", "runs": 1}}]
    s = Set.__new__(Set)
    s.name, s.rejudged = "fresh", None
    s.rows = lambda: iter(rows)
    s.again = lambda pid: types.SimpleNamespace(text=lambda: "t")
    s.tally = types.SimpleNamespace(taken_back=lambda r: None, add=lambda r: None)
    asked = []
    truth = types.SimpleNamespace(resolved=lambda run, P, name: asked.append(run) or dict(run, truth="SAFE", kind="clean"))
    bad, before = [], len(s.disagreed())
    s.rejudge(truth)
    if (before, len(s.disagreed())) != (4, 4):
        bad.append(f"a run's report lists {before} disagreements and its --rejudge {len(s.disagreed())}, of 4")
    if [(r["kind"], r["why"], "resolved" in r or "unresolved" in r) for r in asked] != [("trees_disagree", f"w{i}", False) for i in range(4)]:
        bad.append(f"--rejudge does not settle again the disagreement each row's trees measured: {[(r['kind'], r['why']) for r in asked]}")
    return bad


def no_refusal(text, base, measured, d):
    """Truth.refusal for the cases that ask the twin alone: no refusal, measured by nothing (ask_refusals asks it)."""
    return None, "no refusal is asked of this case", 0


def ask_resolved(this, work):
    """[what is wrong]: what each row of RESOLVED, UNRESOLVED and TWIN_RUNS says, --rejudge judges every disagreement
    again, and a tally that takes a row back loses nothing."""
    ps, bad = planted(), []
    stand = {"unsafe": ps[0].text(), "safe": ps[8].text(), "": ""}
    plain = {a: gen.PLAIN[a][0] for a in gen.AXES}
    for what, measured, base, order, truth, why in RESOLVED:
        P = gen.scenario(dict(plain, order=order))
        trees = [TwinStop(n, this, P.text()) if m == "twinstop" else StandIn(n, this, stand[m]) for n, m in measured]
        t = Truth(trees + [StandIn("o", this, stand[base])], work, 1, "o")
        t.refusal = no_refusal
        g = t.resolved(t.single(P.text(), "resolved"), P, "resolved")
        if (g["truth"], g["why"][:len(why)]) != (truth, why) or (truth == "SAFE") != ("resolved" in g):
            bad.append(f"{what}: {g['truth']} ({g['why'][:200]}), planted {truth} ({why})")
    every = lambda tree, text, d: ({cc: {"truth": "UNSAFE", "kind": "freed", "why": "freed", "runs": 1} for cc in ("gcc", "clang")}, None, 2)
    for what, split, kinds, was, base, order, truth, why in UNRESOLVED:
        t = Truth([StandIn(n, this, "") for n in split], work, 1, base)
        t.twin_runs, t.refusal = every, no_refusal
        run = {"truth": "UNCLEAR", "kind": "trees_disagree", "split": split, "why": was, "runs": 1}
        if kinds is not None:
            run["kinds"] = {n: kinds[v] for n, v in split.items()}
        g = t.resolved(run, gen.scenario(dict(plain, order=order)), "resolved")
        if g["truth"] != truth or why not in g["why"] or (truth == "SAFE") != ("resolved" in g):
            bad.append(f"{what}: {g['truth']} ({g['why'][:200]}), planted {truth} (…{why}…)")
    settles = lambda text, base, measured, d: ({"op": "Channel_i64_send", "at": "p.blz:1", "records": {}}, None, 0)
    for what, split, base, why in GATED:
        t = Truth([StandIn(n, this, "") for n in split], work, 1, base)
        t.twin_runs, t.refusal = every, settles
        run = {"truth": "UNCLEAR", "kind": "trees_disagree", "split": split, "why": "w", "runs": 1, "kinds": {n: FRESH_KINDS[v] for n, v in split.items()}}
        g = t.resolved(run, gen.scenario(dict(plain, order="read_first")), "resolved")
        if g["truth"] != "UNCLEAR" or not g["why"].startswith(why):
            bad.append(f"{what}: {g['truth']} ({g['why'][:200]}), planted UNCLEAR ({why})")
    T, why = gen.twin(gen.scenario(dict(plain, **NO_TWIN)))
    if T is not None or "is not expressed" not in (why or ""):
        bad.append(f"a row whose twin is written as the program itself has a twin: {why}")
    t = Truth([StandIn("m", this, ""), StandIn("o", this, "")], work, 1, "o")
    t.refusal = no_refusal
    P = gen.scenario(dict(plain, order="read_first"))
    for what, older, got, truth, why in TWIN_RUNS:
        t.twin_runs = lambda tree, text, d, got=got: ({cc: {"truth": tr, "kind": k, "why": k, "runs": 1} for cc, (tr, k) in got.items()}, None, len(got))
        g = t.resolved({"truth": "UNCLEAR", "kind": "trees_disagree", "split": {"m": "SAFE", "o": "UNSAFE"}, "kinds": {"m": "clean", "o": older}, "why": "w", "runs": 1}, P, "resolved")
        if g["truth"] != truth or why not in g["why"] or (truth == "SAFE") != ("resolved" in g):
            bad.append(f"{what}: {g['truth']} ({g['why'][:200]}), planted {truth} (…{why}…)")
    bad += ask_rejudge()
    row = {"family": "scenario", "tags": ["order=stale"], "run": {"truth": "UNCLEAR", "kind": "trees_disagree", "why": "w", "runs": 3}, "by": {"m": {"model": YES, "shipped": NO}}}
    tally = Tally(["m"])
    tally.add(verdicts("soup", "SAFE", YES, YES, 1)[0] | {"by": {"m": {"model": YES, "shipped": NO}}})
    def held(x):
        """@x without what counts nothing: a count of 0, and what holds only those."""
        if isinstance(x, dict):
            x = {k: held(v) for k, v in x.items()}
            return {k: v for k, v in x.items() if v not in (0, {}) and not (isinstance(v, list) and not any(v))}
        return x
    was = held(tally.out())
    tally.add(row)
    tally.taken_back(row)
    if held(tally.out()) != was:
        bad.append("a tally that takes a row back is not the tally it was")
    return bad


# The ways a value is written that a census row is there in each of (lc_convergence_gen.py: a row's tag form=WHAT:I),
# and a forced draw that asks for one of them: a pair of arenas made in place, its second arena reached by an offset
# from the first (#1393), a heap owner of an arena that is a resource (#1394), and an arena named by a pointer moved
# onto it off the other member of its pair, in each way it is moved and from either member (#1435); what calls a
# type's helper that frees or that reads (#1311), and the copy whose dead part keeps its source's pointer (#1513),
# the made code that runs a free or does not (#1518), and one object handed to a callee under two names, or made there and stored by one of
# them (#1523, #1527, #1539); a generic's method at a struct and at a pointer to it (#1534), and a cleanup or a task that
# reads what an earlier turn of a loop made (#1536), on an arena of its own or on the one that is freed, and a task handed a place, or the object it is in; a spawn whose operand resets the
# arena it starts the task on (#1577), and a slot C fills again from what it kept, handed nothing (#1573); a
# literal that leaves a field with a default to its spread (#1625), a pointer copied as integers (#1632), and an arena a
# callee reaches by moving a pointer to its neighbour, with what it does there, where it starts and how it moves (#1628); a member
# read before its first store (#1702), a cleanup that a callee's own free runs and that changes what the callee reads after
# (#1711), an arena a loop's turn knows a turn late (#1714), what else the thing that holds a value is held in, whether
# it is taken out before the free or after, which member's address it is and which container (#1588), a ring of functions
# that call each other (#1695), an operand that a callee keeps in an object it registers (#1723), a
# value freed and then handed to a callee that stores it in what is given back (#1759), an object made between two frees of
# one arena (#1768), an object in an arena that its callee leaves alive (#1769), and an address in a frame of
# std's that a key's hash or equality keeps (#1726), and what the word `unkept` does not answer for, with where what it does
# answer for is read (#1588). The number is of the ways there are; a row that cannot be written in all of them says of how
# many it is (Program.pick).
FORMS = {"two": 2, "offset": len(gen.OFFSET), "heap": len(gen.HEAP), "moved": 5, "pair": 2, "helped": len(gen.HELPED_EQUAL), "shown": len(gen.SHOWN), "dead": 4,
         "asked": len(gen.ASKED), "names": len(gen.TWO_NAMES),
         "after": len(gen.AFTER), "turn": 2, "given": 2, "element": 2, "joins": len(gen.JOINS), "started": len(gen.STARTED), "slot": 3,
         "spread": len(gen.SPREAD), "words": len(gen.WAYS), "uses": len(gen.USES), "beside": len(gen.BESIDE), "moves": len(gen.MOVES),
         "unwritten": len(gen.UNWRITTEN), "rewired": len(gen.REWIRED), "late": len(gen.LATE), "within": len(gen.WITHIN), "taken": len(gen.TAKEN), "part": 2, "container": 3,
         "group": len(gen.GROUP), "keeps": len(gen.KEEPS), "past": len(gen.PAST), "between": len(gen.BETWEEN), "chain": len(gen.CHAIN), "told": len(gen.TOLD), "lies": len(gen.LIES), "boxed": len(gen.BOXED), "std_calls": len(gen.STD_CALLS), "own": len(gen.OWN), "plain": len(gen.PLAINLY), "on": len(gen.ON),
         "reader": len(gen.READER)}
FORCED = [["carrier=pair_field", "beside=twin_freed_first", "form=two:1"],
          ["carrier=pair_offset", "beside=twin_freed_first", "form=offset:3"],
          ["owner=heap_field", "form=heap:1"],
          ["owner=heap_field", "name_free=either", "host=owner", "form=heap:2"],
          ["owner=heap_field", "name_free=arena_element", "host=owner", "form=heap:2"],
          ["owner=heap_field", "name_free=holder_element", "host=owner", "form=heap:2"],
          ["name_free=offset", "form=moved:4"],
          ["free=helper", "form=helped:4"],
          ["make=dead_copy", "form=dead:1"],
          ["beside=asked_early", "form=asked:2"],
          ["free=helper", "form=helped:6"],
          ["around=in_two_names", "form=names:0"],
          ["around=in_two_names", "form=names:11"],
          ["order=stored_late", "read=cleanup", "owner=heap_field", "form=heap:1"],
          ["around=earlier_turn", "form=turn:1"],
          ["order=stored_late", "read=task_address", "keep=heap", "form=given:1"],
          ["read=task_address", "beside=joins_nothing", "form=joins:1"],
          ["read=task_address", "beside=joins_nothing", "form=joins:4"],
          ["keep=element", "form=element:1"],
          ["beside=started_cleared", "read=task_sends", "form=started:2"],
          ["keep=c_slot", "form=slot:2"],
          ["make=spread", "form=spread:5"],
          ["keep=as_number", "form=words:4"],
          ["around=moved_beside", "form=moves:1"],
          ["keep=unwritten", "form=unwritten:1"],
          ["beside=rewired", "form=rewired:7"],
          ["around=late_name", "form=late:3"],
          ["carry=in_result", "free=frame_end", "form=within:3"],
          ["carry=in_container", "form=container:1"],
          ["around=mutual", "form=group:4"],
          ["around=kept_on", "form=keeps:5"],
          ["carry=handed_past", "form=past:2"],
          ["around=between_frees", "form=between:2"],
          ["around=between_frees", "form=between:3"],
          ["read=callee_chain", "form=chain:1"],
          ["order=apart", "read=direct", "form=told:4"],
          ["around=branch", "order=stale", "read=direct", "beside=nothing", "free=reset", "form=lies:6"],
          ["carry=by_callee", "form=boxed:3"],
          ["free=std_frame_end", "form=std_calls:8"],
          ["word=own", "form=own:1"],
          ["word=on_other", "form=on:1"]]


def ask_generator():
    """[what is wrong]: each way of each part that is written in one of several (FORMS) stands in the census beside every axis
    value of the rows that can write it so, and in rows not written to be safe beside every one of theirs; every pair of axis
    values some program holds is in a row, and in one whose read is not of freed memory where one can hold it; a fresh
    scenario --force holds what it is given (FORCED), and what no program can hold is refused."""
    bad, wanted, held, of, two, safe = [], {}, {}, {}, set(), set()
    census = gen.pairs(YARD_SEED)[0]
    for _, _, P in census:
        safely = P.row["order"] in gen.SAFE_ORDERS
        for what, (i, n) in P.picked.items():
            of[what] = max(n, of.get(what, 0))
            for among in {"the census rows", "the census rows" if safely else "those of them not written to be safe"}:
                held.setdefault((what, gen.way_of(what, i), among), set()).update(P.row.items())
                for j in range(n):
                    wanted.setdefault((what, gen.way_of(what, j), among), set()).update(P.row.items())
        pairs = set(itertools.combinations(P.row.items(), 2))
        two |= pairs
        if safely:
            safe |= pairs
    for (what, i, among), values in wanted.items():
        gone = values - held.get((what, i, among), set())
        if gone:
            bad.append(f"form={what}:{i} stands beside {len(values) - len(gone)} of the {len(values)} axis values of {among} that write it: not {sorted(gone)[:3]}")
    bad += [f"form={what}: the census has {of.get(what, 0)} ways of it, and {n} are written" for what, n in FORMS.items() if of.get(what, 0) != n]
    for (a, x), (b, y) in itertools.combinations([(a, v) for a in gen.AXES for v in gen.AXES[a]], 2):
        if a == b or gen.why_not({a: x, b: y}):
            continue
        if ((a, x), (b, y)) not in two and gen.solve({a: x, b: y}):
            bad.append(f"{a}={x} {b}={y}: a program can hold both, and none of the census does")
        elif "order" not in (a, b) and ((a, x), (b, y)) not in safe and any(gen.solve({a: x, b: y, "order": o}) for o in gen.SAFE_ORDERS):
            bad.append(f"{a}={x} {b}={y}: a program can hold both and read nothing freed, and none of the census does")
    if len(census) >= CENSUS:
        bad.append(f"the census has {len(census)} programs, and a round of it is to end while someone waits: under {CENSUS} (gen.THIN, gen.GROUPS and the forms say what it is made of)")
    for given in FORCED:
        force, why = gen.forced(given)
        if why:
            bad.append(f"--force {' '.join(given)} is refused: {why}")
            continue
        axes = {g for g in given if not g.startswith("form=")}
        (form,) = [g for g in given if g.startswith("form=")]
        drawn = [gen.draw(1, "scenario", i, force)[2] for i in range(40)]
        held = [P for P in drawn if axes <= P.tags]
        made = [P for P in drawn if any(t.startswith(form.rpartition(":")[0] + ":") for t in P.tags)]
        if len(held) != len(drawn) or not made or any(form not in P.tags for P in made):
            bad.append(f"--force {' '.join(given)}: of 40 scenarios {len(held)} hold the values and {sum(form in P.tags for P in made)} of the {len(made)} that write {form.rpartition(':')[0]} write it as asked")
    a, x, b, y = next(iter(gen.FACTS))
    for odd in (["nothing=x"], ["kind=nothing"], ["form=two"], ["kind=string", "kind=object"], [f"{a}={x}", f"{b}={y}"]):
        if gen.forced(odd)[1] is None:
            bad.append(f"--force {' '.join(odd)} is taken, and no program holds it")
    return bad


# (what a safe or unsafe program is, its truth, what `x`'s model and shipped checker say, whether it is one of theirs)
SHIPPED_ONLY = [
    ("safe, refused by the model alone", "SAFE", NO, YES, 1),
    ("safe, not judged by the model", "SAFE", "NOT-JUDGED", YES, 1),
    ("safe, no answer from the model", "SAFE", "TIMEOUT", YES, 1),
    ("safe, accepted by both", "SAFE", YES, YES, 0),
    ("safe, refused by both", "SAFE", NO, NO, 0),
    ("safe, refused by the shipped checker for another reason", "SAFE", NO, "REFUSED", 0),
    ("unsafe, refused by the model alone", "UNSAFE", NO, YES, 0),
    ("of no truth, refused by the model alone", "UNCLEAR", NO, YES, 0),
]


def ask_shipped_only():
    """[what is wrong] with the count of the safe programs the shipped checker accepts and the model does not: each row
    above counted for its compiler and its family alone, kept as a row, summed over sets, taken back, and not claimed of a
    state from before it was counted."""
    bad, trees = [], [types.SimpleNamespace(name=n) for n in ("m", "x")]
    for what, truth, model, shipped, want in SHIPPED_ONLY:
        r, _ = verdicts("chain", truth, model, model, 1)
        r["by"]["x"]["shipped"] = shipped
        t = Tally(["m", "x"])
        t.add(r, 3)
        if dict(+t.shipped_only) != ({"chain\tx": 3} if want else {}):
            bad.append(f"{what}: counted {dict(t.shipped_only)}")
        if bool(Set.worth(types.SimpleNamespace(trees=trees), r)) != (bool(want) or truth == "UNCLEAR"):
            bad.append(f"{what}: its row is " + ("not kept" if want else "kept for nothing"))
        both = summed([t, t])
        if both.shipped_only["chain\tx"] != 6 * want or not both.shipped_counted:
            bad.append(f"{what}: {both.shipped_only['chain' + chr(9) + 'x']} in two sets")
        t.add(r, -2)
        t.taken_back(r)
        if +t.shipped_only:
            bad.append(f"{what}: taken back, {dict(t.shipped_only)} are left")
    was = Tally(["x"]).out()
    del was["shipped_counted"], was["shipped_only"]
    if Tally(["x"], was).shipped_counted or not Tally(["x"], Tally(["x"]).out()).shipped_counted or summed([Tally(["x"]), Tally(["x"], was)]).shipped_counted:
        bad.append("a state from before they were counted is read as one that counted none, or one that counted them as one that did not")
    return bad


def ask_unjudged():
    """[what is wrong] with the count of the unsafe programs one model rejects and another does not judge: counted for that
    pair of compilers and that family alone, kept as a row, summed over sets, taken back, not claimed of an older state."""
    bad, trees = [], [types.SimpleNamespace(name=n) for n in ("m", "x")]
    for what, truth, m, x, want in (("unsafe, rejected and then not judged", "UNSAFE", NO, "NOT-JUDGED", 1), ("unsafe, not judged by both", "UNSAFE", "NOT-JUDGED", "NOT-JUDGED", 0),
                                    ("unsafe, rejected by both", "UNSAFE", NO, NO, 0), ("safe, refused and then not judged", "SAFE", NO, "NOT-JUDGED", 0)):
        r, _ = verdicts("chain", truth, m, m, 1)
        r["by"]["x"]["model"] = x
        t = Tally(["m", "x"])
        t.add(r, 3)
        if dict(+t.unjudged) != ({"chain\tm\tx": 3} if want else {}):
            bad.append(f"{what}: counted {dict(t.unjudged)}")
        if bool(Set.worth(types.SimpleNamespace(trees=trees), r)) != bool(want):
            bad.append(f"{what}: its row is " + ("not kept" if want else "kept for nothing"))
        if summed([t, t]).unjudged["chain\tm\tx"] != 6 * want:
            bad.append(f"{what}: miscounted in two sets")
        t.add(r, -2)
        t.taken_back(r)
        if +t.unjudged:
            bad.append(f"{what}: taken back, {dict(t.unjudged)} are left")
    was = Tally(["x"]).out()
    del was["unjudged_counted"], was["unjudged"]
    if Tally(["x"], was).unjudged_counted or summed([Tally(["x"]), Tally(["x"], was)]).unjudged_counted or not Tally(["x"], Tally(["x"]).out()).unjudged_counted:
        bad.append("a state from before they were counted is read as one that counted none")
    return bad


def ask_conditions():
    """[what is wrong]: the conditions on made-up counts (MADE_UP), and what a set is drawn and counted by."""
    bad = []
    for what, yard, fresh, distinct, base, want, *odd in MADE_UP:
        sets = []
        for name, cells in (("yardstick", yard), ("fresh", fresh)):
            if cells is not None:
                sets.append(types.SimpleNamespace(name=name, tally=Tally(["m", "x"]), seed=1, given=False, sizes=SIZES, digest=YARD, distinct=lambda distinct=distinct: distinct))
                for row, k in cells:
                    sets[-1].tally.add(row, k)
                if name == "yardstick":
                    vars(sets[-1]).update(*odd)
                if not sets[-1].tally.n == sum(k for _, k in cells) == sum(sets[-1].tally.truth.values()):
                    bad.append(f"{what}: the tally lost programs")
        got = tuple(int(met) for t, _, met, _ in conditions(sets, [types.SimpleNamespace(name=n) for n in ("m", "x")], base) if t == "x")
        if got != want:
            bad.append(f"{what}: {got}, expected {want}")
    if Counter(named(i)[0] for i in range(sum(SIZES))) != dict(zip(DRAWN, SIZES)):
        bad.append("a fresh set does not draw its families in the proportion of SIZES")
    ps = planted()
    if len({form_of(p.text(x)) for p in ps for x in ("q", "r")}) != len(ps):
        bad.append("planted programs that differ in names alone, or in more, are not told apart as they must be")
    return bad


# ── What `blz check` asks, in stages ────────────────────────────────────────
# Each stage prints what holds and ends the process with what doesn't. None reads what another left, so each is a process
# with a directory of its own (self_tests).


def stop_on(bad, what):
    if bad:
        sys.exit(f"✗ {what}:\n  " + "\n  ".join(bad))


def stage_counts(this, work):
    stop_on(ask_conditions(), "the conditions, of a round, the swap, the pairs and the safe programs, on made-up counts")
    print(f"conditions: {len(MADE_UP)} made-up runs, each condition met or not as it must be")
    stop_on(ask_shipped_only(), "the safe programs the shipped checker accepts and the model does not are miscounted")
    stop_on(ask_unjudged(), "the unsafe programs one model rejects and another does not judge are miscounted")


def stage_generator(this, work):
    stop_on(ask_generator(), "the programs drawn are not the ones asked for (tools/lc_convergence_gen.py)")
    print(f"generator: every pair of axis values is in the census, and with nothing freed read where it can be; each way of writing a part stands beside every axis value it can ({', '.join(f'{w} {n}' for w, n in FORMS.items())}); --force holds what it is given and refuses what no program holds")


def stage_answers(this, work):
    stop_on(ask_state(work), "a run goes on from a state that is not its own, or is not held alone")
    print("state: a stopped run goes on from its own state alone; the lock is held alone, never followed or emptied")
    stop_on(ask_fakes(work), "what a compiler answers is misread")
    stop_on([f"{what}: read as {'one' if not want else 'none'}" for what, out, frames, want in CRASHES if taken_away(out, frames) != want],
            "a crash is misread as the free of an arena whose handle was emptied under it")
    stop_on(ask_measured(work), "a run goes on past a compiler that changes, or past one whose answer does, or its yardstick moves unsaid")
    print(f"measured: {len(MEASURED)} made-up compilers and 3 yardsticks, each run stopped or told as it must be")
    stop_on(ask_refused(this, work), "pairs left out because the compiler refuses them, and it does not (tools/lc_convergence_gen.py, RULES)")
    print(f"answers: {len(FAKES)} made-up compilers and {len(CRASHES)} crashes read as they must be; {len(gen.refused())} pairs left out as refused, each refused with its code")


def stage_made(this, work):
    bad, n = ask_made(this, work)
    stop_on(bad, "programs the generator draws that the compiler refuses for a reason that is not a lifetime (tools/lc_convergence_gen.py)")
    print(f"made: {n} (make, kind) pairs, each a program the compiler builds with the lifetime family off")


def stage_drawn(this, work):
    bad, n = ask_drawn(this, work)
    stop_on(bad[:20], f"{len(bad)} drawn programs that the compiler refuses for a reason that is not a lifetime (tools/lc_convergence_gen.py)")
    print(f"drawn: {n} programs of the yardstick, each one the compiler builds with the lifetime family off")


def stage_yardstick(this, work):
    digest = yardstick()
    if digest != YARD:
        sys.exit(f"✗ THE YARDSTICK MOVED: its programs hash to {digest}, not {YARD}. Compilers compared before have to be measured again; write the new digest in YARD.")
    print(f"yardstick: its programs hash to {digest}")


def stage_trees(this, work):
    stop_on(ask_trees(this, work), "a program's truth is one tree's, not the program's")
    print(f"trees: {len(TREES)} programs built by a tree that stops, one that emits another program, and the tree itself, each judged as it must be")


def stage_resolved(this, work):
    stop_on(ask_resolved(this, work), "a disagreement of the trees' C is settled where no measurement settles it, or left where one does (Truth.resolved)")
    print(f"resolved: {len(RESOLVED) + len(UNRESOLVED) + len(TWIN_RUNS) + len(GATED) + 1} disagreements of the trees' C, settled by a twin only where every measured tree's C shows the twin's freed read, of the older report's kind, by every C compiler; --rejudge judges every one again")


def stage_refusals(this, work):
    stop_on(ask_refusals(this, work), "a disagreement of the trees' C is settled by a refusal the measured runtime did not record at the older C's line, or left where it did (Truth.refusal)")
    print(f"refused: {len(REFUSALS)} disagreements of the trees' C and {len(OPERATIONS)} older stacks, settled by a refusal only where every measured runtime's trace records it for that operation at that line, every time it is asked there, by every C compiler")


def stage_filled(this, work):
    stop_on(ask_filled(this, work), "a member read before its first store is misread where one runtime clears new memory and another doesn't (Truth.resolved, #1702)")
    print(f"filled: {len(FILLED)} pairs of runtimes that clear the memory a program allocates by a type or don't, settled only where the older one alone hands out an old word")


def stage_plants(this, work):
    truth, ps = Truth([this], work, 1), planted()
    # One that does not build would split the batch at every half, so it stands alone.
    whole = [i for i, (_, _, kind, _, _) in enumerate(PLANTED + PLANTED_ROWS) if kind != "no_build"]
    got = dict(zip(whole, truth.batch([ps[i] for i in whole], "plants", True)))
    check_planted(truth, (("in a batch", [got.get(i) or truth.single(p.text()) for i, p in enumerate(ps)]),))


def stage_words(this, work):
    stop_on(ask_words(Truth([this], work, 1), this, work), "a failure that is the word's is not told from another (Truth.whose, gen.lasting)")
    print(f"words: {len(PLANTED_WORDS)} programs with `unkept`, each failure the word's or not as its twin says, and each refused with its frees written plain")


def stage_forms(part):
    def stage(this, work):
        bad, n = ask_formed(Truth([this], work, 1), part)
        stop_on(bad, "a form of the generator does not read what it is written to read (tools/lc_convergence_gen.py, formed)")
        print(f"forms, part {part + 1} of {FORMED_PARTS}: {n} programs, each way of each part with its own arena freed and with another, each what it is written to be")
    return stage


# What a stage holds, for the width they run at (tools/fanout.sh): its own interpreter and what it starts, whose largest
# process is 310 MB (2026-12-25).
STAGE_MB = 600
# In the order what they say is printed. The seconds of CPU each took (2026-12-25) are what they are started by, the longest first.
STAGES = {"counts": (stage_counts, 0), "generator": (stage_generator, 15), "answers": (stage_answers, 1), "made": (stage_made, 13), "drawn": (stage_drawn, 18),
          "yardstick": (stage_yardstick, 16), "trees": (stage_trees, 5), "resolved": (stage_resolved, 12), "refusals": (stage_refusals, 17), "filled": (stage_filled, 9),
          "plants": (stage_plants, 10), "words": (stage_words, 5), **{f"forms{i}": (stage_forms(i), 25) for i in range(FORMED_PARTS)}}


def self_tests(stage):
    """What `blz check` asks: the conditions on made-up counts, a verdict read out of made-up compilers, the pairs left
    out because the compiler refuses them, the yardstick's digest, and the planted programs in one batch by the first C
    compiler. A measurement asks the last again, alone too and by every C compiler. @stage is one of STAGES, asked in this
    process; "all" asks each in a process of its own, as many at once as the machine holds, and fails when one does."""
    if stage != "all":
        with tempfile.TemporaryDirectory(prefix="lc_convergence.") as work:
            return STAGES[stage][0](Tree("this", REPO), work)
    from l015_grid import fanout_jobs
    t0 = time.time()

    def ask(name):
        r = subprocess.run([sys.executable, os.path.abspath(__file__), "--self-test", name], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
        return r.returncode, r.stdout
    with ThreadPoolExecutor(fanout_jobs(mb=STAGE_MB)) as ex:
        got = {n: ex.submit(ask, n) for n in sorted(STAGES, key=lambda n: -STAGES[n][1])}
    failed = []
    for name in STAGES:
        rc, said = got[name].result()
        print(said, end="", flush=True)
        # A stage says what holds; one that ended without a word asked nothing.
        if rc != 0 or not said.strip():
            failed.append(f"{name} (exit {rc})")
    if failed:
        sys.exit(f"✗ lc_model_convergence self-test: {len(failed)} of {len(STAGES)} stages failed: {', '.join(failed)}; --self-test STAGE asks one alone")
    print(f"lc_model_convergence self-test: {len(STAGES)} stages passed in {time.time() - t0:.0f} s")


def write_json(o, summary):
    with open(os.path.join(o.out, "summary.rejudged.json" if o.rejudge else "summary.json"), "w") as fh:
        json.dump(summary, fh, indent=1)


def disagreements(sets, o):
    """[what is said of each program the trees' C disagreed on]: resolved SAFE, with the twin that settled it written
    beside the program in OUT/twins/, or still without a truth and why (Truth.resolved)."""
    out, d = [], os.path.join(o.out, "twins")
    for s in sets:
        for r in s.disagreed():
            run, stem = r["run"], os.path.join(d, f"{s.name}.{r['id']}")
            one = {"set": s.name, "id": r["id"], "truth": run["truth"], "split": run["split"]}
            if "resolved" in run and "twin" in run["resolved"]:
                os.makedirs(d, exist_ok=True)
                for path, text in ((stem + ".blz", r["text"]), (stem + ".twin.blz", run["resolved"]["twin"])):
                    with open(path, "w") as fh:
                        fh.write(text)
                one.update(older=run["resolved"]["was"], twin=stem + ".twin.blz", shown=run["resolved"]["shown"])
            elif "cleared" in run.get("resolved", {}):
                one.update(older=run["resolved"]["was"], cleared=run["resolved"]["cleared"])
            elif "resolved" in run:
                one.update(older=run["resolved"]["was"], refused=run["resolved"]["refused"])
            else:
                one.update(why=run.get("unresolved", "not judged again: " + run["why"]))
            out.append(one)
    n = sum(x["truth"] == "SAFE" for x in out)
    print(f"\nTREES THAT DISAGREE: {len(out)} programs run SAFE by one tree's C and UNSAFE by another's; {n} resolved SAFE (Truth.resolved): "
          f"by a twin, the program with its read moved past the free that the measured tree's C runs UNSAFE by every C compiler, or by the "
          f"measured tree's runtime refusing the operation the older C read freed memory in, at its line, or by the measured tree's C finding null "
          f"where the older C found an old word in memory nobody stored in; {len(out) - n} without a truth")
    for x in out:
        if x["truth"] == "SAFE":
            print(f"  {x['set']} {x['id']} SAFE: {x['older'][:200]}")
            for t, by in x.get("shown", {}).items():
                print(f"      {t}'s C on its twin {x['twin']}: " + "; ".join(f"{w[:110]}" for cc, w in by.items()))
            if "cleared" in x:
                print(f"      the C of {', '.join(x['cleared'])} finds null in the memory nobody stored in")
            if "refused" in x:
                ref = x["refused"]
                for t, rec in ref["records"].items():
                    print(f"      {t}'s runtime refuses {ref['op']} at {ref['at']} (input {ref['input']}): {json.dumps(rec)[:160]}")
        else:
            print(f"  {x['set']} {x['id']} UNCLEAR: {x['why'][:300]}")
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[1], formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--tree", action="append", default=[], metavar="NAME=DIR", help="a checkout with its build/blitzc (default: this one); a program is run as the first tree that emits it built it, the --base last")
    ap.add_argument("--base", metavar="NAME", help="the --tree whose accepted safe programs the others are compared with")
    ap.add_argument("--seed", type=int, help="the fresh programs' seed (default: drawn, and printed)")
    ap.add_argument("--n", default=",".join(map(str, SIZES)), metavar="SCENARIO,CHAIN,SOUP", help="programs drawn per family, in each of the two sets")
    ap.add_argument("--unsafe", type=int, metavar="N", help=f"the fresh set goes on until every model has answered for N unsafe programs ({ROUND} for a round, {SWAP} before the swap), and keeps only the rows worth reading")
    ap.add_argument("--only", choices=("yardstick", "fresh"), help="one set alone")
    ap.add_argument("--force", action="append", default=[], metavar="AXIS=VALUE", help="the fresh scenarios hold this axis value, or with form=WHAT:I this way of writing WHAT (a row's tag); with --only fresh and no chain or soup programs")
    ap.add_argument("--shrink", type=int, default=60, help="how many accepted unsafe programs to shrink per compiler")
    ap.add_argument("--self-test", nargs="?", const="all", choices=("all", *STAGES), metavar="STAGE", help=f"ask the truth side and the conditions what they must answer, and measure nothing; one stage alone: {', '.join(STAGES)}")
    ap.add_argument("--out", metavar="DIR", help="where the rows, the state and the causes go; a run that was stopped goes on when it is given again")
    ap.add_argument("--rejudge", action="store_true", help="the run in --out, judged again with its own --tree and --base and nothing more drawn: the programs its trees' C disagree on are settled where a twin or a refusal settles them, and the report is printed again into summary.rejudged.json")
    ap.add_argument("--jobs", type=int, default=2)
    o = ap.parse_args()
    t0 = time.time()
    if o.self_test:
        return self_tests(o.self_test)
    if not o.out:
        ap.error("--out DIR is needed: the rows, the state and the causes go there")
    named_trees = [t.partition("=")[::2] for t in (o.tree or [f"this={REPO}"])]
    names = [n for n, _ in named_trees]
    if len(set(names)) < len(names) or not all(n and d for n, d in named_trees):
        ap.error(f"every --tree is NAME=DIR, each with a name of its own: {', '.join(o.tree)}")
    if o.seed == YARD_SEED:
        ap.error(f"--seed {YARD_SEED} is the yardstick's, so its programs are not fresh")
    trees = [Tree(n, d) for n, d in named_trees]
    if o.base and o.base not in [t.name for t in trees]:
        sys.exit(f"✗ --base {o.base} is no --tree")
    sizes = tuple(map(int, o.n.split(",")))
    force, why = gen.forced(o.force)
    if why:
        ap.error(f"--force {why}")
    if force and (o.only != "fresh" or o.unsafe or any(sizes[1:])):
        ap.error("--force holds the fresh scenarios alone: give it with --only fresh and --n N,0,0")
    o.out = os.path.abspath(o.out)
    os.makedirs(o.out, exist_ok=True)
    lock = hold(o.out)
    # A program's C is asked first of the trees measured, in the order given, and of the base last (Truth).
    truth = Truth([t for t in trees if t.name != o.base] + [t for t in trees if t.name == o.base], os.path.join(o.out, "work"), o.jobs, o.base)
    self_test(truth)
    sets = []
    if o.rejudge:
        for name, seed in (("yardstick", YARD_SEED), ("fresh", None)):
            if os.path.exists(os.path.join(o.out, f"{name}.state.json")):
                sets.append(Set(name, seed, o, trees, truth, census=name == "yardstick", known=frozenset(sets[0].seen) if sets else frozenset(), again=True))
                sets[-1].rejudge(truth)
        if not sets:
            sys.exit(f"✗ {o.out}: no run to judge again")
    if o.only != "fresh" and not o.rejudge:
        sets.append(Set("yardstick", YARD_SEED, o, trees, truth, SIZES if o.unsafe else sizes, census=True))
    if o.only != "yardstick" and not o.rejudge:
        seed, given, was = o.seed, o.seed is not None, os.path.join(o.out, "fresh.state.json")
        if os.path.exists(was):
            with open(was) as fh:
                d = json.load(fh)
            seed = d["who"]["seed"] if seed is None else seed
            given = d["given"] if seed == d["who"]["seed"] else given
        seed = seed if seed is not None else random.SystemRandom().randrange(1, 1 << 31)
        print(f"fresh: seed {seed}, {'given' if given else 'drawn'}", flush=True)
        sets.append(Set("fresh", seed, o, trees, truth, None if o.unsafe else sizes, o.unsafe, given=given, known=frozenset(sets[0].seen) if sets else frozenset(), force=force))
    whole = summed([s.tally for s in sets])
    summary = {"compilers": {t.name: t.root for t in trees}, "C compilers": truth.versions, "sets": {s.name: {"seed": s.seed, "programs": s.at, "digest": s.digest, "given": s.given, "distinct": s.distinct(), "seconds": [round(x) for x in s.seconds]} for s in sets}, "headline": {}}

    print("\nHEADLINE: the share of the unsafe programs drawn at random that is accepted, of those the compiler gave an answer on, with its 95% interval")
    for t in trees:
        for who in WHO:
            cells = []
            for s in sets:
                n, k = (s.tally.count(DRAWN, "UNSAFE", t.name, who, v) for v in (SAID[who], ["ACCEPTED"]))
                none = s.tally.silent(DRAWN, "UNSAFE", t.name, who)
                summary["headline"].setdefault(t.name, {}).setdefault(who, {})[s.name] = {"accepted": k, "unsafe": n, "no answer": none, "interval": wilson(k, n)}
                cells.append(f"{s.name} {share(k, n)}, {none} with no answer")
            print(f"  {t.name:10}{who:9}" + "   ".join(cells))
    for s in sets:
        print(f"  {s.name}: {s.tally.count(EVERY, 'UNSAFE')} unsafe programs, {len(s.seen)} distinct up to names" + f", {len(s.seen) - s.distinct()} of them in the yardstick too" * bool(s.known))
    verdict_table(sets, trees)
    summary["shipped only"] = shipped_report(whole, trees)
    summary["the word's"] = words_report(whole, trees)
    summary["no longer judged"] = unjudged_report(whole, trees, o.base)
    reasons = whole.unclear.most_common()
    print(f"\nNO TRUTH: {sum(whole.unclear.values())} of {whole.n} programs, in none of the counts above" + "".join(f"\n  {n:>4} {k.replace(chr(9), ': ')}" for k, n in reasons[:40]))
    if reasons[40:]:
        print(f"  {sum(n for _, n in reasons[40:]):>4} for {len(reasons) - 40} reasons more, each in summary.json")
    for t in trees:
        print(f"  of these, the model of {t.name} accepts {sum(n for k, n in whole.dark.items() if k.endswith(f'{chr(9)}{t.name}{chr(9)}accepted'))} that were built")
    summary["no truth"] = dict(reasons)
    print("HOW THE UNSAFE ONES FAIL: " + ", ".join(f"{n} {k}" for k, n in whole.fails.most_common()))
    tag_table(whole, trees)
    summary["tags"], summary["pairs"] = whole.tags, whole.pairs
    never = next((s.never for s in sets if s.never), {})
    pair_report(whole, trees, never)
    summary["never"] = {" ".join(p): w for p, w in never.items()}
    rows = [P.row for s in sets for _, _, P in s.listed]
    if rows:
        held, asked = gen.triples_held(rows)
        summary["triples"] = {"held": held, "asked": asked}
        print(f"BY TRIPLE: of {asked} of three axis values drawn among those a program can hold, the set of pairs holds {held} ({100 * held / asked:.0f}%). A hole that needs "
              f"three is looked for in {', '.join(' x '.join(g) for g in gen.GROUPS)}; any other is met by chance")
    summary["disagree"] = disagreements(sets, o)
    asked = conditions(sets, trees, o.base)
    summary["conditions"] = [dict(zip(("compiler", "condition", "met", "number"), c)) for c in asked]
    summary["seconds"] = round(sum(sum(s.seconds) for s in sets))
    write_json(o, summary)
    if o.rejudge:          # the causes are of accepted unsafe programs, which judging the disagreements again leaves as they are
        was = os.path.join(o.out, "summary.json")
        if os.path.exists(was):
            with open(was) as fh:
                summary["causes"] = json.load(fh).get("causes")
        write_json(o, summary)
    elif o.shrink:
        print(flush=True)
        summary["causes"] = shrink.causes(sets, trees, truth, o)
        for t in trees:
            t.unchanged()
        shrink.cause_report(summary["causes"], trees, o)
        write_json(o, summary)
    print(f"\n{whole.n} programs, {len(trees)} compiler(s): {summary['seconds']} s to judge and run them, {time.time() - t0:.0f} s in this start; the rows, the states, summary.json and causes/ are in {o.out}")
    print("\nTHE CONDITIONS (that the generator covers what is known to be a hole is not one a run can say)")
    for name, what, met, number in asked:
        print(f"  {name:10}{'MET' if met else 'NOT MET':9}{what}: {number}")


if __name__ == "__main__":
    main()
