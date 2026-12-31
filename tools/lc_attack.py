#!/usr/bin/env python3
"""
ATTACKS ON THE LIFETIME MODEL — ten families of programs, each about one thing the model takes for granted.

WHY. A change of the model (src/lc_model.blz) can stop keeping a rule that no case asks about. The families of
tools/lc_attack_gen.py each start from such a rule, and draw programs that a model without it would accept: what a flag
says of a free, a free that happens on some paths only, each argument of each function of std/ gone stale, C that does
all its marks allow, everything a Channel or a spawn may carry, struct types that lead to each other, one member of an
object that a callee made, arguments that are one object,
an owner that holds what has a cleanup, and a program cut into several files.

WHAT IS HELD.
  - A program that the model ACCEPTS is built with the lifetime family ablated and run, by the rule of tools/asan_truth.py;
    one that reads freed memory is a hole. The families `flags` and `sometimes` run every value of their flags, `extern`
    runs EXT_SEEDS C's behind one declaration.
  - A program in several files has the verdict it has in one, and a private name is its own module's (`files`).
  - A program that is accepted and can't be built or run is a failure, and so is a family of which none was: a zero over
    nothing is no answer. So is one that declares a local twice: it never reaches the model.
  - A family that finds nothing says something only if it can find a thing. FAULTS: the model leaves one rule out
    (BLITZ_LC_MODEL_SELFTEST, Lcm_fault), and a program of the family is refused by the model, accepted by the model
    without the rule, and reads freed memory when it is run.
  - `types`, `member` and `joins` have no fault of their own in that table. Each finds `argument` (y5001, m5002, j5000).
    `joins` also found 10 of 120 on a tree that had a real hole (7238a627, #1912: a recursion below a reading made in the middle).
    `owners` has none and finds none of the 13: what it holds is that a cleanup's reads are all lowered (src/emitted_body.blz). In four
    copies of that which each forget one kind (a Result's value, a union's, a pool's, an element's) it finds an unsafe program accepted.

WHAT IS NOT SHOWN. A fault is asked for one program, so a rule kept in half is not seen by that alone. Some 55 rules of the
model were broken, each in a build of its own (2026-12-25), and for these no program was found that is accepted without the
rule and reads freed memory, here or among the gate's cases: that a flag a task has by value is not followed; that a store
between the read of a condition and its switch voids it; that the end of a scope forgets a local's value; that a running task may not
reach a local whose scope ends, and that none starts on a destroyed arena (another rule refuses the same programs). Silence
about those is no evidence. An accepted program that touches files, sockets or programs is counted and not run. What the C
of `extern` doesn't do: a callback, a thread, a `longjmp`. And each program of `tasks` is run in one order of its tasks, a
task running at every free: no other schedule is tried.

Usage:
    tools/lc_attack.py [family ...] [--seed N] [--n N] [--keep DIR]      N programs of each (all ten; 1; 200)
    tools/lc_attack.py --split FILE ...  [--seed N]                      the family `files`, of these programs
    tools/lc_attack.py --faults [name ...]                               each fault against its program
    tools/lc_attack.py --find NAME [--seed N] [--n N]                    a program that catches a fault, for FAULTS
    tools/lc_attack.py --show PROGRAM                                    a program by its name, as every message gives it
All take --compiler FILE (build/blitzc). tools/lc_model_gate.py runs GATE and FAULTS, inside `blz check`.
"""
import argparse
import os
import random
import re
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOLS = os.path.join(REPO, "tools")
STD = os.path.join(REPO, "std")
sys.path.insert(0, TOOLS)
import lc_attack_gen as gen  # noqa: E402

FAMILIES = ("flags", "sometimes", "stale", "extern", "tasks", "types", "member", "joins", "owners", "files")
# What the gate draws: how many programs of each family, under one seed.
GATE_SEED = 1
GATE = {"flags": 40, "sometimes": 40, "stale": 60, "extern": 60, "tasks": 24, "types": 24, "member": 60, "joins": 24, "owners": 30, "files": 24}
NAMES = 1000   # and how many of each it only reads (names)
# {what BLITZ_LC_MODEL_SELFTEST leaves out: a program that is accepted for it}. A family that changes draws other programs
# by the same names: --find gives another.
FAULTS = {
    "store": "f1003",
    "one-path": "t7061",
    "ended": "e3027",
    "maybe": "t1015",
    "either": "t1005",
    "argument": "std_String_clone_1S",
    "keeps": "x1024",
    "gives-back": "x1038",
    "writes": "x1014",
    "runs-on": "s_ptrstruct_loop_new_1000",
    "copy": "s_ptrstruct_loop_new_1000",
    "received": "c_vectext_here_same_1000",
    "other-file": "same_fn_m1_ab",
}
# Compiling one of these takes a tenth of a second.
LIMIT = 60


def said(path, compiler, fault=""):
    """(ACCEPTED, REJECTED, NOT-JUDGED or NONE, the first error, with its hint) of the model for one program."""
    env = {k: v for k, v in os.environ.items() if not k.startswith("BLITZ_")}
    env.update(BLITZ_HOME=REPO, BLITZ_LC_MODEL="1", **({"BLITZ_LC_MODEL_SELFTEST": fault} if fault else {}))
    try:
        r = subprocess.run([compiler, path, "/dev/null"], cwd=REPO, env=env, capture_output=True, text=True, errors="replace", timeout=LIMIT, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return "NONE", f"no answer in {LIMIT} s"
    m = re.search(r"^LCMODEL verdict (\S+)", r.stderr, re.M)
    if m:
        return m[1], ""
    text = r.stdout + r.stderr
    e = re.search(r"^.*rror.*$(\n  hint: .*$)?", text, re.M)
    return "NONE", e[0].replace("\n", "") if e else text.strip()[-300:] or f"exit {r.returncode}"


def write(files, root):
    """The files of a program under @root, with the C they bind beside each; the entry's path."""
    for p, text in files.items():
        at = os.path.join(root, p)
        os.makedirs(os.path.dirname(at), exist_ok=True)
        with open(at, "w") as fh:
            fh.write(text)
        if 'header: "attack.h"' in text:
            with open(os.path.join(os.path.dirname(at), "attack.h"), "w") as fh:
                fh.write(attack_c(text, 0))
    return os.path.join(root, "main.blz")


def attack_c(text, seed):
    """tools/lc_model_c/attack.h for a program with @text: which C it is, and which structs the program has."""
    with open(os.path.join(TOOLS, "lc_model_c", "attack.h")) as fh:
        c = fh.read()
    return f"#define LCA_SEED {seed}\n" + ("#define LCA_HO\n" if "c_ho(" in text else "") + ("#define LCA_VS\n" if "Vs {" in text else "") + c


def truth(p, root, compiler, tmp, ran):
    """("SAFE", "UNSAFE" or "NO-RUN", what a run said) of an accepted program: every way its run is asked."""
    path, text = os.path.join(root, "main.blz"), p.files["main.blz"]
    last = ("NO-RUN", "")
    for i in range(p.numbers):
        one = write({"main.blz": text.replace(gen.A_NUMBER, str(i))}, os.path.join(root, f"number{i}"))
        last = ran(one, REPO, compiler, tmp)
        if last[0] != "SAFE":
            return last[0], f"{last[1]} (the number is {i})"
    if p.numbers:
        return last
    for seed in range(p.seeds):
        if p.seeds > 1:
            with open(os.path.join(root, "attack.h"), "w") as fh:
                fh.write(attack_c(text, seed))
        last = ran(path, REPO, compiler, tmp)
        if last[0] != "SAFE":
            return last[0], last[1] + (f" (LCA_SEED {seed})" if p.seeds > 1 else "")
    if p.inputs and last[1] != "ran to exit 0":     # it stopped for another reason, which hides the inputs after it
        for i in range(p.inputs):
            one = write({"main.blz": gen.alone(text, i)}, os.path.join(root, f"input{i}"))
            got = ran(one, REPO, compiler, tmp)
            if got[0] != "SAFE":
                return got[0], f"{got[1]} (input {i} alone)"
    return last


def attack(family, seed, n, compiler, tmp, ex, ran):
    """([what is wrong], {verdict: how many}, how many were run) of @n programs of a family but `files`."""
    ps = gen.draw(family, seed, n, STD)
    paths = [write(p.files, os.path.join(tmp, p.name)) for p in ps]
    got = list(ex.map(lambda f: said(f, compiler), paths))
    count, bad = {}, []
    for p, (v, why) in zip(ps, got):
        count[v] = count.get(v, 0) + 1
        if v == "NONE" and not (family == "stale" and "T044" in why):      # (std/'s `min<T>` is of numbers, and text was asked)
            bad.append(f"{p.name}: the compiler gives no verdict: {why}")
    run = [(p, os.path.dirname(f)) for p, f, (v, _) in zip(ps, paths, got) if v == "ACCEPTED" and p.runs]
    for (p, _), (kind, what) in zip(run, ex.map(lambda x: truth(x[0], x[1], compiler, tmp, ran), run)):
        if kind != "SAFE":
            bad.append(f"{p.name}: the model accepts it and its run is {kind}: {what}")
    return bad, count, len(run)


def in_files(name, text, seed, compiler, tmp):
    """(what is wrong or None, the verdict in one file, in how many files it was put) of one program cut into two or three."""
    root = os.path.join(tmp, f"files_{name}")
    one, why = said(write({"main.blz": text}, os.path.join(root, "one")), compiler)
    if one == "NONE":
        return f"{name}: the compiler gives no verdict: {why}", one, 0
    r = random.Random(f"{seed} {name}")
    s = gen.Split(text, r, r.choice((2, 3, 3)))
    if len(s.used) < 2:
        return None, one, 1
    for _ in range(40):
        many, why = said(write(s.files(), os.path.join(root, "many")), compiler)
        if many != "NONE" or not s.told(why):
            break
    if many == one:
        return None, one, len(s.used)
    return f"{name}: {one} in one file and {many} in {len(s.used)} (--split, seed {seed}){': ' + why if why else ''}", one, len(s.used)


def files(texts, seed, compiler, tmp, ex, ran, named=()):
    """The same of the programs @texts ({name: text}) and of the two modules of one private name, @named."""
    count, bad = {}, []
    for wrong, one, k in ex.map(lambda x: in_files(x[0], x[1], seed, compiler, tmp), texts.items()):
        count[one if k > 1 or one == "NONE" else "one file"] = count.get(one if k > 1 or one == "NONE" else "one file", 0) + 1
        if wrong:
            bad.append(wrong)
    paths = [write(p.files, os.path.join(tmp, p.name)) for p in named]
    for p, (v, why) in zip(named, ex.map(lambda f: said(f, compiler), paths)):
        count[v] = count.get(v, 0) + 1
        if v != p.want:
            bad.append(f"{p.name}: {v}, not {p.want}: the private name of one module is taken for the other's{': ' + why if why else ''}")
    return bad, count, 0


def files_family(seed, n, compiler, tmp, ex, ran):
    """@n programs of the other families in several files, and as many of the same names in two modules, all of them past 100."""
    texts = {}
    for f in ("flags", "sometimes", "extern", "tasks"):
        texts.update({p.name: p.files["main.blz"] for p in gen.draw(f, seed + 50, (n + 3) // 4, STD)})
    named = gen.same_names()
    random.Random(f"same {seed}").shuffle(named)
    return files(texts, seed, compiler, tmp, ex, ran, named if n > 100 else named[:n])


def faults(names, compiler, tmp, ex, ran):
    """What is wrong of each fault's program: it is to be refused, accepted with the fault, and unsafe."""
    ps = {k: gen.program(FAULTS[k], STD) for k in names}
    at = {k: write(p.files, os.path.join(tmp, f"fault_{k}")) for k, p in ps.items()}
    whole = dict(zip(names, ex.map(lambda k: said(at[k], compiler)[0], names)))
    broken = dict(zip(names, ex.map(lambda k: said(at[k], compiler, k)[0], names)))
    runs = dict(zip(names, ex.map(lambda k: truth(ps[k], os.path.dirname(at[k]), compiler, tmp, ran), names)))
    bad = []
    for k in names:
        if whole[k] != "REJECTED":
            bad.append(f"fault {k}: {FAULTS[k]} is {whole[k]} by the model as it is, not REJECTED")
        elif broken[k] != "ACCEPTED":
            bad.append(f"fault {k}: {FAULTS[k]} is {broken[k]} with BLITZ_LC_MODEL_SELFTEST={k}, not ACCEPTED: the program doesn't need the rule, or the fault doesn't leave it out")
        elif runs[k][0] != "UNSAFE":
            bad.append(f"fault {k}: {FAULTS[k]} reads no freed memory ({runs[k][0]}: {runs[k][1]}), so accepting it is no mistake")
    return bad


def one_family(f, seed, n, compiler, tmp, ex, ran):
    t0 = time.time()
    bad, count, run = (files_family if f == "files" else lambda *a: attack(f, *a))(seed, n, compiler, tmp, ex, ran)
    if not (sum(v for k, v in count.items() if k not in ("NONE", "one file")) if f == "files" else run):
        bad.append(f"{f}: none of {sum(count.values())} programs was {'put in several files' if f == 'files' else 'accepted, built and run'} (--seed {seed}): it shows nothing, draw more")
    line = f"{f} {sum(count.values())} ({', '.join(f'{v} {k.lower()}' for k, v in sorted(count.items()))}{f'; {run} run' if run else ''})"
    return bad, count, line, time.time() - t0


def twice(text):
    """The locals that a program declares twice in one block: E_DUP_VAR, so the model is never asked of it."""
    blocks, out = [], []
    for line in filter(str.strip, text.split("\n")):
        at = len(line) - len(line.lstrip())
        while blocks and (blocks[-1][0] > at or at == 0):
            blocks.pop()
        m = re.match(r"\s+(?:mut|const) (\w+)", line)
        if m:
            if not blocks or blocks[-1][0] < at:
                blocks.append((at, set()))
            if m[1] in blocks[-1][1]:
                out.append(m[1])
            blocks[-1][1].add(m[1])
    return out


def names():
    """No program of NAMES of each family declares a local twice (#2138): read off the text, so many more than are compiled."""
    here, nested = "fn f()\n    mut v1 = 1\n    if c\n        mut v2 = 1\n    end\n    %s = 2\nend\n", "    if c\n        mut v1 = 1\n    end\n    if c\n        mut v1 = 1\n    end\n"
    if twice(here % "const v1") != ["v1"] or twice(here % "const v2") or twice(nested):
        return ["self-test: tools/lc_attack.py: a local declared twice in one block is not told, or one of two blocks is"]
    drawn = [(f, p) for f in FAMILIES if f != "files" for p in gen.draw(f, GATE_SEED, NAMES, STD)]
    return [f"tools/lc_attack.py {f}: {p.name} declares {', '.join(again)} twice: a step's locals take their names from `nid`"
            for f, p in drawn for again in [[x for t in p.files.values() for x in twice(t)]] if again]


def gate(compiler, tmp, ex, ran):
    """What tools/lc_model_gate.py holds: GATE and FAULTS, the failures."""
    t0, tmp = time.time(), os.path.join(tmp, "attack")
    os.makedirs(tmp)
    bad, lines = names() + faults(list(FAULTS), compiler, tmp, ex, ran), []
    for f in FAMILIES:
        wrong, count, line, _ = one_family(f, GATE_SEED, GATE[f], compiler, tmp, ex, ran)
        bad += [f"tools/lc_attack.py {f}: {w}" for w in wrong]
        if not count.get("ACCEPTED") or not count.get("REJECTED"):
            bad.append(f"self-test: tools/lc_attack.py {f} drew {line}: it asks nothing")
        lines.append(line)
    if not bad:
        print(f"lc model attacks: {'; '.join(lines)}: no accepted one reads freed memory; each of {len(FAULTS)} rules left out has a program of theirs accepted that does ({time.time() - t0:.0f} s)")
    return bad


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("families", nargs="*", metavar="family")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--n", type=int, default=200)
    ap.add_argument("--keep", metavar="DIR", help="write the programs there, and leave them")
    ap.add_argument("--compiler", default=os.path.join(REPO, "build", "blitzc"))
    ap.add_argument("--split", nargs="+", metavar="FILE")
    ap.add_argument("--faults", nargs="*", metavar="NAME")
    ap.add_argument("--find", metavar="NAME")
    ap.add_argument("--show", metavar="PROGRAM")
    a = ap.parse_args()
    unknown = [f for f in a.families if f not in FAMILIES] + [k for k in a.faults or [] if k not in FAULTS]
    if unknown:
        sys.exit(f"✗ not a family ({', '.join(FAMILIES)}) or a fault ({', '.join(FAULTS)}): {', '.join(unknown)}")
    if a.show:
        for path, text in gen.program(a.show, STD).files.items():
            print(f"// {path}\n{text}")
        return 0
    import lc_model_gate
    from l015_grid import fanout_jobs
    ran, compiler, bad = lc_model_gate.ran, os.path.abspath(a.compiler), []
    with tempfile.TemporaryDirectory() as scratch, ThreadPoolExecutor(fanout_jobs(mb=lc_model_gate.WORKER_MB)) as ex:
        tmp = os.path.abspath(a.keep) if a.keep else scratch
        if a.find:
            return find(a.find, a.seed, a.n, a.families or [f for f in FAMILIES if f != "files"], compiler, tmp, ex, ran)
        if a.faults is not None:
            bad = faults(a.faults or list(FAULTS), compiler, tmp, ex, ran)
            print(f"{len(a.faults or FAULTS)} faults, {len(bad)} with no program that shows it")
        elif a.split:
            texts = {}
            for f in a.split:
                with open(f) as fh:
                    texts[os.path.basename(f)[:-4]] = re.sub(r'(header: ")([^"<][^"]*)"', lambda m, f=f: m[1] + os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(f)), m[2])) + '"', fh.read())
            bad, count, _ = files(texts, a.seed, compiler, tmp, ex, ran)
            print(f"{len(texts)} programs: {', '.join(f'{v} {k.lower()}' for k, v in sorted(count.items()))}")
            if not bad and set(count) <= {"one file"}:
                bad = ["no program was put in several files: it shows nothing"]
        else:
            for f in a.families or FAMILIES:
                wrong, _, line, took = one_family(f, a.seed, a.n, compiler, tmp, ex, ran)
                print(f"{line}, {took:.0f} s", flush=True)
                bad += wrong
    for b in bad:
        print(f"✗ {b}")
    return 1 if bad else 0


def find(fault, seed, n, families, compiler, tmp, ex, ran):
    """The first program of each family that shows @fault, of the seed's @n; 1 where one could not be built or run, so its answer is not known."""
    unknown = 0
    for f in families:
        ps = gen.draw(f, seed, n, STD)
        paths = [write(p.files, os.path.join(tmp, p.name)) for p in ps]
        whole = list(ex.map(lambda x: said(x, compiler)[0], paths))
        left = [(p, x) for p, x, v in zip(ps, paths, whole) if v == "REJECTED" and p.runs]
        shows = [y for y, v in zip(left, ex.map(lambda y: said(y[1], compiler, fault)[0], left)) if v == "ACCEPTED"]
        shows.sort(key=lambda y: (y[0].seeds, y[0].inputs))
        hit, norun = None, 0
        for p, x in shows:
            kind = truth(p, os.path.dirname(x), compiler, tmp, ran)[0]
            norun += kind == "NO-RUN"
            if kind == "UNSAFE":
                hit = p
                break
        unknown += norun if hit is None else 0
        print(f"{f}: {len(left)} refused, {len(shows)} accepted without the rule{f', unsafe: {hit.name}' if hit else ''}{f', {norun} not built or not run' if norun else ''}", flush=True)
    return 1 if unknown else 0


if __name__ == "__main__":
    sys.exit(main())
