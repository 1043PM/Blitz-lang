#!/usr/bin/env python3
"""REVIEW A LIFETIME-MODEL CHANGE BY EXECUTION: the fixed part of every review, written once.

A reviewer of a change to the lifetime model asks three things, and every brief used to spell out how to
ask them: build a compiler for master and one for the change; for each program of the reviewer's, what the
program does when it runs (the truth) and what each compiler says of it; and whether each guard of the change
is load-bearing (remove it, and some program's verdict moves). This tool is those three, so a brief carries
only what is particular to its change: the risk, the shapes to attack, the claims to check
(docs/ai/skills/12_review_by_execution.md).

THE TRUTH IS THE ROUND'S. It is not computed here: a program is built and run by tools/lc_model_convergence.py's
Truth (the lifetime family ablated as tools/l015_soundness.py's ABLATE lists it, AddressSanitizer under gcc and
clang as tools/asan_truth.py builds, UNSAFE when a run reports one of that tool's UNSAFE kinds), and a model
verdict is that tool's Tree.judge. Nothing here holds a copy of either list, and --self-test fails if one appears.

    setup <rev>              a compiler for <rev> (a sha, a ref, or a pull request number), cached by commit
    judge <dir> --base <rev> --pr <rev> [--inputs 0,1,2,3,7] [--json out.json]
                             every .blz in <dir>: name | truth (kind) | base verdict | PR verdict, NOT-JUDGED
                             apart from REJECTED; exits 1 on an UNSAFE program the PR ACCEPTS and base does not,
                             else 3 on an UNSAFE program both accept (said on a line of its own), else 0
    mutant <patch> --guard "<what the patch removes>" --pr <rev> <dir> [--inputs …]
                             the PR's compiler with the patch applied, against the PR's own, on <dir>: load-bearing
                             only when an UNSAFE program moves from a verdict to ACCEPTED; else "guard not shown
                             load-bearing", exit 2 (a move to no answer is a broken compiler, said apart)
    cache [--remove ENTRY]... [--all]
                             the cached compilers, most recently used first, after dropping those named
    --self-test              the kit's own rules, with no compiler built

A COMPILER is built from the commit's own tree: `git archive` of it, seeded by origin's `blitz-checkpoint`
output.c linked against that snapshot's own lib/, then self-compiled until its C stops changing, the last
generation linked at -O2. The cache (~/.cache/blitzc/<sha>, BLITZ_COMPILER_CACHE to move it) keeps
build/blitzc, std/ and lib/ — what a compile and a truth run read — and at most BLITZ_COMPILER_KEEP
compilers (6), dropping the least recently used; it builds nothing that would leave the disk under 10 GB free.
A tree whose std/ the seed cannot compile (the bootstrap dance) is refused, naming `./blitz.sh rebuild`.

EVERY BUILD AND JUDGE RUNS IN A HEAVY SLOT under a memory cap: a command that is not already in one re-runs
itself through ~/.cache/blitz-heavy-run.sh and `systemd-run --user --scope -p MemoryMax=4G -p
MemorySwapMax=0`, so a brief cannot forget either.
"""

import argparse
import ast
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "tools"))
import lc_model_convergence as conv  # noqa: E402
import l015_soundness as sound  # noqa: E402

CACHE = os.path.realpath(os.path.expanduser(os.environ.get("BLITZ_COMPILER_CACHE", "~/.cache/blitzc")))
KEEP = int(os.environ.get("BLITZ_COMPILER_KEEP", "6"))
MIN_FREE = 10 * 1024 ** 3
HEAVY = os.path.expanduser(os.environ.get("BLITZ_HEAVY_RUN", "~/.cache/blitz-heavy-run.sh"))
IN_SLOT = "BLITZ_REVIEW_KIT_IN_SLOT"
ROUND_INPUTS = [0, 1, 2, 3]                     # the round's inputs: bit 0 is g0, bit 1 is g1 (conv.inputs_of)
ENTRY_RE = re.compile(r"^[0-9a-f]{40}(-m[0-9a-f]{12})?$")

Tree, Truth, UNSAFE = conv.Tree, conv.Truth, conv.UNSAFE


def say(*a):
    print(*a, flush=True)


def die(msg):
    sys.exit(f"✗ review_kit: {msg}")


def git(*args, check=True, cwd=REPO):
    r = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True)
    if check and r.returncode != 0:
        die(f"git {' '.join(args)}: {r.stderr.strip()[:300]}")
    return r.stdout.strip()


# ── the slot: every build and judge runs in one, under the cap ───────────────
def in_slot(argv, what):
    """Re-run this command through the heavy queue under the memory cap, unless it already runs in a slot."""
    if os.environ.get(IN_SLOT):
        return
    if not os.access(HEAVY, os.X_OK):
        die(f"{HEAVY} is missing: every build and judge runs through the heavy queue")
    unit = f"review-kit-{what}-{os.getpid()}-{time.time_ns()}"
    cmd = [HEAVY, "systemd-run", "--user", "--scope", "-q", f"--unit={unit}", "-p", "MemoryMax=4G",
           "-p", "MemorySwapMax=0", sys.executable, os.path.abspath(__file__), *argv]
    os.environ[IN_SLOT] = "1"
    os.execv(HEAVY, cmd)


# ── the cache ─────────────────────────────────────────────────────────────────
def entry_path(name):
    """The cache entry <name>, refused unless it is a direct child of the cache named as an entry is named."""
    if not ENTRY_RE.match(name):
        die(f"not a cache entry name: {name!r}")
    p = os.path.realpath(os.path.join(CACHE, name))
    if os.path.dirname(p) != CACHE:
        die(f"{p} is not directly under {CACHE}")
    return p


def safe_remove(path):
    """rmtree, only of a cache entry or of the kit's own work directory under the cache."""
    real = os.path.realpath(path)
    base = os.path.basename(real)
    if os.path.dirname(real) != CACHE or not (ENTRY_RE.match(base) or base.startswith(".work-")):
        die(f"refusing to remove {real}: not an entry or a work directory directly under {CACHE}")
    shutil.rmtree(real)


def entries():
    """[(last used, name)] of complete entries, most recent first."""
    if not os.path.isdir(CACHE):
        return []
    out = []
    for n in os.listdir(CACHE):
        p = os.path.join(CACHE, n)
        if ENTRY_RE.match(n) and os.path.exists(os.path.join(p, ".complete")):
            used = os.path.join(p, ".used")
            out.append((os.path.getmtime(used if os.path.exists(used) else p), n))
    return sorted(out, reverse=True)


def make_room(keep_for_new=1):
    """Drop the least recently used entries until KEEP - keep_for_new remain; then require MIN_FREE on the disk."""
    have = entries()
    for _, n in have[max(KEEP - keep_for_new, 0):]:
        say(f"  cache: dropping {n} (least recently used; at most {KEEP} kept)")
        safe_remove(entry_path(n))
    os.makedirs(CACHE, exist_ok=True)
    free = shutil.disk_usage(CACHE).free
    if free < MIN_FREE + 512 * 1024 ** 2:
        die(f"{free / 1024 ** 3:.1f} GB free under {CACHE}; a build needs the disk to stay above {MIN_FREE // 1024 ** 3} GB")


def touch(p):
    with open(os.path.join(p, ".used"), "w") as fh:
        fh.write(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()))


# ── setup: a compiler for one commit ─────────────────────────────────────────
def fetch(*what):
    """Objects from origin, with no ref and no FETCH_HEAD written in the shared repository."""
    subprocess.run(["git", "fetch", "-q", "--no-write-fetch-head", "--refmap=", "origin", *what], cwd=REPO, capture_output=True, text=True)


def checkpoint():
    """origin's blitz-checkpoint commit, by its id: a local rebuild moves the local tag, and the kit writes no ref."""
    out = git("ls-remote", "origin", "refs/tags/blitz-checkpoint", "refs/tags/blitz-checkpoint^{}")
    ids = {f[1]: f[0] for f in (l.split() for l in out.splitlines()) if len(f) == 2}
    sha = ids.get("refs/tags/blitz-checkpoint^{}") or ids.get("refs/tags/blitz-checkpoint")
    if not sha:
        die("origin has no blitz-checkpoint tag to seed a build with")
    fetch(sha)
    return sha


def resolve(rev):
    """The full sha of <rev>; a pull request number is its head, fetched."""
    if re.fullmatch(r"\d{1,6}", rev):
        head = subprocess.run(["gh", "pr", "view", rev, "--json", "headRefOid", "-q", ".headRefOid"],
                              cwd=REPO, capture_output=True, text=True)
        if head.returncode != 0 or not head.stdout.strip():
            die(f"pull request {rev}: {head.stderr.strip()[:200]}")
        fetch(f"pull/{rev}/head")
        rev = head.stdout.strip()
    sha = git("rev-parse", "-q", "--verify", f"{rev}^{{commit}}", check=False)
    if not sha:
        fetch(rev)
        sha = git("rev-parse", "-q", "--verify", f"{rev}^{{commit}}", check=False)
    if not sha:
        die(f"{rev} names no commit here or on origin")
    return sha


BUILD = r'''
set -uo pipefail
tree=$1 seed_c=$2 seed_lib=$3
cd "$tree" || exit 1
. tools/cflags.sh
. tools/blz_emit.sh
gcc $BLZ_CSEM $BLZ_CSIZE -I "$seed_lib" "$seed_c" -o build/gen0 -O0 -lm -w || { echo "the checkpoint's C does not link against its own lib/"; exit 3; }
prev=build/gen0
for g in 1 2 3 4; do
    if ! blz_emit build/out$g.c tools/blzc.sh "$prev" run src/main.blz; then
        echo "generation $((g - 1)) cannot compile this tree's src/main.blz"
        [ "$g" = 1 ] && echo "(the seed predates this tree's std/ or lib/: build it with ./blitz.sh rebuild, whose bootstrap dance the kit does not do)"
        exit 4
    fi
    if [ "$g" -ge 2 ] && cmp -s build/out$g.c build/out$((g - 1)).c; then
        gcc $BLZ_CSEM $BLZ_CSIZE -I lib build/out$g.c -o build/blitzc -O2 -lm -w || exit 5
        echo "fixpoint at generation $g"
        exit 0
    fi
    gcc $BLZ_CSEM $BLZ_CSIZE -I lib build/out$g.c -o build/gen$g -O0 -lm -w || { echo "generation $g's C does not link"; exit 5; }
    prev=build/gen$g
done
echo "no fixpoint in 4 generations"
exit 6
'''


def build_entry(sha, name, patch=None):
    """Build the compiler of <sha> (with <patch> applied) into the cache entry <name>; its path."""
    dest = entry_path(name)
    if os.path.exists(os.path.join(dest, ".complete")):
        touch(dest)
        say(f"  cache: {name} reused")
        return dest
    make_room()
    work = os.path.join(CACHE, f".work-{name}-{os.getpid()}")
    os.makedirs(work)
    try:
        tree = os.path.join(work, "tree")
        os.makedirs(os.path.join(tree, "build"))
        subprocess.run(f"git archive {sha} src std lib tools | tar -x -C {tree}", shell=True, cwd=REPO, check=True)
        if patch:
            r = subprocess.run(["git", "apply", "--verbose", os.path.abspath(patch)], cwd=tree, capture_output=True, text=True)
            if r.returncode != 0:
                die(f"{patch} does not apply to {sha[:12]}: {r.stderr.strip()[:300]}")
        seed_commit = checkpoint()
        seed_c = os.path.join(work, "seed.c")
        with open(seed_c, "w") as fh:
            fh.write(git("show", f"{seed_commit}:build/output.c"))
        seed = os.path.join(work, "seed")
        os.makedirs(seed)
        # The snapshot holds build/output.c alone; its subject names the commit it was emitted from, whose lib/ it
        # links against (tools/checkpoint_snapshot.sh writes it, .github/workflows/checkpoint-health.yml reads it).
        m = re.search(r"\(src @ ([0-9a-f]+)\)", git("log", "-1", "--format=%s", seed_commit))
        if not m:
            die(f"origin's blitz-checkpoint names no source commit in its subject: cannot tell which lib/ its C links against")
        src = git("rev-parse", "-q", "--verify", f"{m.group(1)}^{{commit}}", check=False)
        if not src:
            fetch("master")      # the snapshot names its source by a short id, which a fetch cannot ask for
            src = git("rev-parse", "--verify", f"{m.group(1)}^{{commit}}")
        subprocess.run(f"git archive {src} lib | tar -x -C {seed}", shell=True, cwd=REPO, check=True)
        say(f"  building {name} from {sha[:12]}, seeded by checkpoint {git('rev-parse', '--short', seed_commit)} (src @ {src[:12]})")
        r = subprocess.run(["bash", "-c", BUILD, "build", tree, seed_c, os.path.join(seed, "lib")],
                           capture_output=True, text=True, env=dict(os.environ, BLITZ_HOME=tree))
        if r.returncode != 0:
            die(f"building {sha[:12]}: {(r.stdout + r.stderr).strip()[-600:]}")
        say(f"  {r.stdout.strip().splitlines()[-1]}")
        tmp_dest = os.path.join(work, "entry")
        os.makedirs(os.path.join(tmp_dest, "build"))
        shutil.copy2(os.path.join(tree, "build", "blitzc"), os.path.join(tmp_dest, "build", "blitzc"))
        for sub in ("std", "lib"):
            shutil.copytree(os.path.join(tree, sub), os.path.join(tmp_dest, sub))
        with open(os.path.join(tmp_dest, "meta.json"), "w") as fh:
            json.dump({"sha": sha, "patch": os.path.abspath(patch) if patch else None,
                       "patch_sha256": hashlib.sha256(open(patch, "rb").read()).hexdigest() if patch else None,
                       "seed": git("rev-parse", seed_commit), "seed_src": src, "built": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}, fh)
        open(os.path.join(tmp_dest, ".complete"), "w").close()
        os.rename(tmp_dest, dest)
        touch(dest)
        return dest
    finally:
        safe_remove(work)


def compiler(rev, patch=None):
    sha = resolve(rev)
    name = sha if not patch else f"{sha}-m{hashlib.sha256(open(patch, 'rb').read()).hexdigest()[:12]}"
    return sha, build_entry(sha, name, patch)


# ── judge: the truth and both verdicts, per program ───────────────────────────
def judge_dir(src_dir, trees, inputs):
    """[{name, truth, kind, why, verdicts: {tree: model verdict}, shipped: {tree: …}}] for every .blz in src_dir.
    trees[0] is asked first for the program's C (Truth's rule: the measured tree first, the base last). The verdicts
    are asked about the file that Truth.build wrote and ran, with the round's header beside it, never about the
    program where it sits: one file, or what it is and what is said of it could be of two programs."""
    files = sorted(f for f in os.listdir(src_dir) if f.endswith(".blz"))
    if not files:
        die(f"no .blz in {src_dir}")
    rows = []
    with tempfile.TemporaryDirectory(prefix="review-kit-") as work:
        truth = Truth(trees, work, 1)
        for f in files:
            text = open(os.path.join(src_dir, f)).read()
            d = os.path.join(work, f[:-4])
            os.makedirs(d)
            built, stopped = truth.build(text, d)
            t = truth.judged(built, stopped, d, inputs) if built else Truth.no_build(stopped)
            said = {tr.name: tr.judge(os.path.join(d, "p.blz")) for tr in trees}
            rows.append({"name": f, "truth": t["truth"], "kind": t["kind"], "why": t["why"][:200],
                         "verdicts": {n: s["model"] for n, s in said.items()},
                         "shipped": {n: s["shipped"] for n, s in said.items()}})
            shutil.rmtree(d, ignore_errors=True)
    return rows


def classify(rows, new, old):
    """(new holes, holes both share, unclear): UNSAFE programs <new> ACCEPTS and <old> does not; UNSAFE programs
    both ACCEPT; programs with no truth."""
    holes = [r for r in rows if r["truth"] == "UNSAFE" and r["verdicts"][new] == "ACCEPTED" and r["verdicts"][old] != "ACCEPTED"]
    both = [r for r in rows if r["truth"] == "UNSAFE" and r["verdicts"][new] == "ACCEPTED" and r["verdicts"][old] == "ACCEPTED"]
    unclear = [r for r in rows if r["truth"] not in ("SAFE", "UNSAFE")]
    return holes, both, unclear


def table(rows, old, new):
    w = max([len(r["name"]) for r in rows] + [4])
    say(f"{'name':<{w}}  {'truth':<22}  {old:<11}  {new:<11}  shipped {old}/{new}")
    for r in rows:
        mark = "  ◀ moved" if r["verdicts"][old] != r["verdicts"][new] else ""
        say(f"{r['name']:<{w}}  {r['truth'] + ' (' + r['kind'] + ')':<22}  {r['verdicts'][old]:<11}  {r['verdicts'][new]:<11}  "
            f"{r['shipped'][old]}/{r['shipped'][new]}{mark}")
    say("")
    for t in ("UNSAFE", "SAFE"):
        for n in (old, new):
            c = {v: sum(1 for r in rows if r["truth"] == t and r["verdicts"][n] == v) for v in conv.VERDICTS + ("TIMEOUT", "NO-VERDICT")}
            say(f"{t:<6} {n:<5}: " + ", ".join(f"{v} {k}" for v, k in ((c[v], v) for v in c) if v))


def report(rows, old, new, out_json=None):
    table(rows, old, new)
    holes, both, unclear = classify(rows, new, old)
    for r in both:
        say(f"UNSAFE ACCEPTED BY BOTH: {r['name']} ({r['kind']}: {r['why']})")
    for r in unclear:
        say(f"NO TRUTH: {r['name']} ({r['kind']}: {r['why']})")
    for r in holes:
        say(f"✗ NEW HOLE: {r['name']} is UNSAFE ({r['kind']}: {r['why']}); {new} ACCEPTS it, {old} says {r['verdicts'][old]}")
    if out_json:
        with open(out_json, "w") as fh:
            json.dump(rows, fh, indent=1)
    return holes


def flips(rows, a, b):
    return [r for r in rows if r["verdicts"][a] != r["verdicts"][b]]


def bearing(rows, kept, mut):
    """(the moves that show the guard bears load, the programs the mutant broke the compiler on). A guard bears load
    when, without it, an UNSAFE program goes from a verdict that is not ACCEPTED to ACCEPTED: the hole it closed opens.
    Only a move between two answers counts. A move to or from no answer (a timeout, a crash, a verdict word the
    compiler no longer prints) says the mutant broke the compiler, not that the guard bore anything; a move of a SAFE
    program, or of one with no truth, says nothing about what the guard keeps out."""
    opened, broke = [], []
    for r in rows:
        a, b = r["verdicts"][kept], r["verdicts"][mut]
        if a == b:
            continue
        if a not in conv.VERDICTS or b not in conv.VERDICTS:
            broke.append(r)
        elif r["truth"] == "UNSAFE" and b == "ACCEPTED":
            opened.append(r)
    return opened, broke


def copies(text):
    """What in the Python source @text holds a copy of the round's ablation list or UNSAFE kinds, whole or in part.
    Every string literal of one statement is read together, however it is written (joined by commas or spaces,
    concatenated, in a list, tuple, set or frozenset, combined with `|`), and the codes and kinds found in it are
    counted: three codes of the ablation list, or two of the UNSAFE kinds, are a copy, since a copy one entry short is
    exactly the drift a copy is refused for. A docstring is prose, not a list; it is not read."""
    codes = set(sound.ABLATE.split(","))
    kinds = set(UNSAFE)
    tree = ast.parse(text)
    docs = set()
    for n in ast.walk(tree):
        body = getattr(n, "body", None)
        if isinstance(body, list) and body and isinstance(body[0], ast.Expr) and isinstance(body[0].value, ast.Constant) \
                and isinstance(body[0].value.value, str):
            docs.add(id(body[0]))
    found = []
    for stmt in ast.walk(tree):
        if not isinstance(stmt, ast.stmt) or id(stmt) in docs or isinstance(stmt, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef,
                                                                                     ast.If, ast.For, ast.While, ast.With, ast.Try)):
            continue
        words = set()
        for n in ast.walk(stmt):
            if isinstance(n, ast.Constant) and isinstance(n.value, str):
                words |= set(re.split(r"[\s,;|]+", n.value))
        if len(words & codes) >= 3:
            found.append(f"line {stmt.lineno}: the ablation list")
        if len(words & kinds) >= 2:
            found.append(f"line {stmt.lineno}: the UNSAFE kinds")
    return found


# ── self-test ─────────────────────────────────────────────────────────────────
def self_test():
    bad = []
    me = open(os.path.abspath(__file__)).read()
    # 1. one source of truth: nothing here copies the round's lists, and the round's tools read theirs from one place
    for c in copies(me):
        bad.append(f"review_kit.py holds a copy of {c.split(': ')[1]} ({c.split(':')[0]}); it must come from the round's tools")
    codes = sound.ABLATE.split(",")
    for planted in ('A = "' + ",".join(reversed(codes)) + '"', "A = " + repr(codes), "A = " + repr(tuple(reversed(codes))),
                    "U = " + repr(list(UNSAFE)), "U = " + repr(tuple(reversed(UNSAFE))), "U = " + repr(set(UNSAFE)),
                    'A = "' + " ".join(codes) + '"', 'A = "' + ",".join(codes[:2]) + '," + "' + ",".join(codes[2:]) + '"',
                    "A = frozenset(" + repr(codes[:2]) + ") | " + repr(set(codes[2:])), "A = " + repr(codes[:-1]),
                    "U = " + repr(list(UNSAFE)[:2])):
        if not copies(planted):
            bad.append(f"a copy written as {planted[:60]}… is not found")
    if copies("X = ('freed',)\nY = 'L015'"):
        bad.append("one kind or one code alone is taken for a copy")
    if Truth is not conv.Truth or Tree is not conv.Tree or UNSAFE is not conv.UNSAFE:
        bad.append("the kit's Truth, Tree or UNSAFE is not the round tool's")
    for tool in ("lc_model_convergence.py", "lc_model_gate.py"):
        src = open(os.path.join(REPO, "tools", tool)).read()
        if any("ablation" in c for c in copies(src)) or "sound.ABLATE" not in src:
            bad.append(f"tools/{tool} does not read the ablation list from tools/l015_soundness.py")
    seen_env = {}
    real_call = conv.call
    try:
        conv.call = lambda argv, cwd, env, *a, **k: (seen_env.update(env), (1, ""))[1]
        with tempfile.TemporaryDirectory() as t:
            os.makedirs(os.path.join(t, "build"))
            b = os.path.join(t, "build", "blitzc")
            open(b, "w").close()
            os.chmod(b, 0o755)
            Tree("probe", t).emit(os.path.join(t, "p.blz"), os.path.join(t, "p.c"))
    finally:
        conv.call = real_call
    if seen_env.get("BLITZ_ABLATE") != "quiet," + sound.ABLATE:
        bad.append(f"the truth build ablates {seen_env.get('BLITZ_ABLATE')!r}, not tools/l015_soundness.py's {sound.ABLATE!r}")
    # A program of the round that names its header is judged as in the round, with nothing beside it (#1451). The
    # compiler here is a script that refuses it, as E_EXTERN_ATTR does, unless lcv.h is where the program is.
    with tempfile.TemporaryDirectory() as t:
        os.makedirs(os.path.join(t, "tree", "build"))
        os.makedirs(os.path.join(t, "programs"))
        b = os.path.join(t, "tree", "build", "blitzc")
        with open(b, "w") as fh:
            fh.write('#!/bin/sh\n[ "$1" = run ] && { echo "E_PROBE: builds nothing"; exit 1; }\n'
                     'grep -q lcv.h "$1" && ! [ -s "$(dirname "$1")/lcv.h" ] && { echo "error[E_EXTERN_ATTR]: no header"; exit 1; }\n'
                     'echo "LCMODEL verdict ACCEPTED" >&2\n')
        os.chmod(b, 0o755)
        for name, text in (("names_it.blz", '@extern(header: "lcv.h", symbol: "lcv_probe")\nfn probe() performs unsafe\nend\n'), ("plain.blz", "fn main()\nend\n")):
            with open(os.path.join(t, "programs", name), "w") as fh:
                fh.write(text)
        got = {r["name"]: r["verdicts"]["probe"] for r in judge_dir(os.path.join(t, "programs"), [Tree("probe", os.path.join(t, "tree"))], (0,))}
        if got != {"names_it.blz": "ACCEPTED", "plain.blz": "ACCEPTED"}:
            bad.append(f"a program with the round's header is not judged as the round does: {got}")
    # 2. the verdicts: a new hole fails, a shared one is said, NOT-JUDGED is not REJECTED
    rows = [
        {"name": "hole.blz", "truth": "UNSAFE", "kind": UNSAFE[0], "why": "", "verdicts": {"base": "REJECTED", "pr": "ACCEPTED"}, "shipped": {"base": "-", "pr": "-"}},
        {"name": "hole_nj.blz", "truth": "UNSAFE", "kind": UNSAFE[0], "why": "", "verdicts": {"base": "NOT-JUDGED", "pr": "ACCEPTED"}, "shipped": {"base": "-", "pr": "-"}},
        {"name": "both.blz", "truth": "UNSAFE", "kind": UNSAFE[1], "why": "", "verdicts": {"base": "ACCEPTED", "pr": "ACCEPTED"}, "shipped": {"base": "-", "pr": "-"}},
        {"name": "gain.blz", "truth": "SAFE", "kind": "clean", "why": "", "verdicts": {"base": "NOT-JUDGED", "pr": "ACCEPTED"}, "shipped": {"base": "-", "pr": "-"}},
        {"name": "kept.blz", "truth": "UNSAFE", "kind": UNSAFE[0], "why": "", "verdicts": {"base": "REJECTED", "pr": "NOT-JUDGED"}, "shipped": {"base": "-", "pr": "-"}},
        {"name": "dark.blz", "truth": "UNCLEAR", "kind": "no_build", "why": "", "verdicts": {"base": "REJECTED", "pr": "REJECTED"}, "shipped": {"base": "-", "pr": "-"}},
    ]
    holes, both, unclear = classify(rows, "pr", "base")
    if [r["name"] for r in holes] != ["hole.blz", "hole_nj.blz"]:
        bad.append(f"new holes read as {[r['name'] for r in holes]}, not hole.blz and hole_nj.blz")
    if [r["name"] for r in both] != ["both.blz"]:
        bad.append("an UNSAFE program both accept is not said apart")
    if [r["name"] for r in unclear] != ["dark.blz"]:
        bad.append("a program with no truth is not said apart")
    if "kept.blz" in [r["name"] for r in holes]:
        bad.append("NOT-JUDGED was read as ACCEPTED")
    if [r["name"] for r in flips(rows, "base", "pr")] != ["hole.blz", "hole_nj.blz", "gain.blz", "kept.blz"]:
        bad.append("verdict moves are miscounted")
    def row(name, truth, kept, mut):
        return {"name": name, "truth": truth, "kind": "", "why": "", "verdicts": {"pr": kept, "mutant": mut}}
    opened, broke = bearing([row("opens", "UNSAFE", "REJECTED", "ACCEPTED"), row("opens_nj", "UNSAFE", "NOT-JUDGED", "ACCEPTED")], "pr", "mutant")
    if [r["name"] for r in opened] != ["opens", "opens_nj"]:
        bad.append("an UNSAFE program moving to ACCEPTED does not show the guard load-bearing")
    for rows_, why in (([row("word", "SAFE", "ACCEPTED", "NO-VERDICT")], "a move to no answer"),
                       ([row("slow", "UNSAFE", "REJECTED", "TIMEOUT")], "a move to a timeout"),
                       ([row("safe", "SAFE", "ACCEPTED", "REJECTED"), row("safe2", "SAFE", "NOT-JUDGED", "ACCEPTED")], "a move of SAFE programs only"),
                       ([row("dark", "UNCLEAR", "REJECTED", "ACCEPTED")], "a move of a program with no truth"),
                       ([row("tighter", "UNSAFE", "NOT-JUDGED", "REJECTED")], "an UNSAFE program moving away from ACCEPTED")):
        if bearing(rows_, "pr", "mutant")[0]:
            bad.append(f"{why} is taken for a load-bearing guard")
    if [r["name"] for r in bearing([row("word", "SAFE", "ACCEPTED", "NO-VERDICT")], "pr", "mutant")[1]] != ["word"]:
        bad.append("a move to no answer is not said as a broken compiler")
    # 3. the cache: least recently used dropped, a path outside it refused, an entry reused without a build
    global CACHE
    real_cache = CACHE
    with tempfile.TemporaryDirectory() as t:
        CACHE = os.path.realpath(t)
        try:
            names = [hashlib.sha1(str(i).encode()).hexdigest() for i in range(4)]
            for i, n in enumerate(names):
                p = os.path.join(CACHE, n)
                os.makedirs(p)
                open(os.path.join(p, ".complete"), "w").close()
                open(os.path.join(p, ".used"), "w").close()
                os.utime(os.path.join(p, ".used"), (1000 + i, 1000 + i))
            keep = globals()["KEEP"]
            globals()["KEEP"] = 3
            try:
                make_room()
            except SystemExit as e:
                if "free under" not in str(e):
                    raise
            finally:
                globals()["KEEP"] = keep
            left = sorted(n for _, n in entries())
            if left != sorted(names[2:]):
                bad.append(f"eviction kept {left}, not the two most recently used")
            for victim in ("/tmp", os.path.join(CACHE, ".."), os.path.join(CACHE, "not-an-entry")):
                try:
                    safe_remove(victim)
                    bad.append(f"safe_remove removed {victim}")
                except SystemExit:
                    pass
            reused = names[3]
            try:
                globals()["make_room"], real_make_room = (lambda *a: bad.append("a cached entry was rebuilt")), make_room
                if build_entry("0" * 40, reused) != entry_path(reused):
                    bad.append("a cached entry was not returned")
            finally:
                globals()["make_room"] = real_make_room
        finally:
            CACHE = real_cache
    for b in bad:
        say(f"✗ review_kit self-test: {b}")
    if not bad:
        say("✓ review_kit self-test: the truth is the round's, new holes fail, shared ones are said, the cache is bounded")
    return 0 if not bad else 1


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "--self-test":
        sys.exit(self_test())
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("setup")
    s.add_argument("rev")
    j = sub.add_parser("judge")
    j.add_argument("dir")
    j.add_argument("--base", required=True)
    j.add_argument("--pr", required=True)
    j.add_argument("--inputs", default="")
    j.add_argument("--json")
    m = sub.add_parser("mutant")
    m.add_argument("patch")
    m.add_argument("dir")
    m.add_argument("--guard", required=True)
    m.add_argument("--pr", required=True)
    m.add_argument("--inputs", default="")
    m.add_argument("--json")
    c = sub.add_parser("cache")
    c.add_argument("--remove", action="append", default=[], metavar="ENTRY", help="drop this entry (a name `cache` lists)")
    c.add_argument("--all", action="store_true", help="drop every entry")
    a = ap.parse_args()
    if a.cmd == "cache":
        for n in ([n for _, n in entries()] if a.all else a.remove):
            p = entry_path(n)
            if not os.path.isdir(p):
                die(f"no cache entry {n}")
            safe_remove(p)
            say(f"  cache: removed {n}")
        for used, n in entries():
            say(f"{time.strftime('%Y-%m-%d %H:%M', time.localtime(used))}  {n}")
        return 0
    if a.cmd == "setup":
        sha = resolve(a.rev)
        done = entry_path(sha)
        if os.path.exists(os.path.join(done, ".complete")):       # a cached compiler needs no slot
            touch(done)
            say(f"{sha}  {done}")
            return 0
    in_slot(sys.argv[1:], a.cmd)
    if a.cmd == "setup":
        sha, path = compiler(a.rev)
        say(f"{sha}  {path}")
        return 0
    inputs = sorted(set(ROUND_INPUTS + [int(x) for x in a.inputs.split(",") if x.strip()]))
    if a.cmd == "judge":
        _, base = compiler(a.base)
        _, pr = compiler(a.pr)
        rows = judge_dir(a.dir, [Tree("pr", pr), Tree("base", base)], inputs)
        holes = report(rows, "base", "pr", a.json)
        return 1 if holes else 3 if classify(rows, "pr", "base")[1] else 0
    sha, pr = compiler(a.pr)
    _, mut = compiler(a.pr, a.patch)
    say(f"guard removed: {a.guard}")
    rows = judge_dir(a.dir, [Tree("mutant", mut), Tree("pr", pr)], inputs)
    report(rows, "pr", "mutant", a.json)
    opened, broke = bearing(rows, "pr", "mutant")
    for r in broke:
        say(f"MUTANT BROKE THE COMPILER: {r['name']} {r['verdicts']['pr']} → {r['verdicts']['mutant']} (no answer is no verdict)")
    if not opened:
        say(f"✗ guard not shown load-bearing: with '{a.guard}' removed, no UNSAFE program moves to ACCEPTED "
            f"({len(flips(rows, 'pr', 'mutant'))} verdict(s) moved in all)")
        return 2
    say(f"guard load-bearing: with '{a.guard}' removed, {len(opened)} UNSAFE program(s) move to ACCEPTED: "
        + ", ".join(f"{r['name']} {r['verdicts']['pr']} → ACCEPTED" for r in opened))
    return 0


if __name__ == "__main__":
    sys.exit(main())
