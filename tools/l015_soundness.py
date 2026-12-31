#!/usr/bin/env python3
"""
THE LIFETIME CHECKER'S SOUNDNESS PROGRAMS OUTSIDE THE GRID, held to the
compiler — the second half of the `l015 grid` phase of `blz check`.

WHY. The grid (tools/l015_grid.py) generates its programs, so a shape the
generator does not make is no row of it. The shapes found otherwise — an
issue's reproduction, a hole a research note names — were prose: a paragraph
of ROADMAP said what the checker accepted, with no program and no issue, and
nothing failed when a line of it went stale or when an issue closed with its
program still accepted. tools/l015_soundness.known makes each a row: the
program, its issue, the verdict executing it gives, and whether the compiler
accepts it today.

THE RULE. A row is `#<issue> uaf accepts|rejects <program>`:
  - `accepts`: the program is tools/l015_soundness/<name>.blz, the compiler
    accepts it, and its issue is open. A program the compiler now rejects is
    an error: its fix pins it as a `rejects` block in test/ and rewrites the
    line, in the same commit — the grid's "now agrees, take it off" rule. An
    issue closed while the compiler still accepts its program is an error: the
    hole is open whatever the issue says.
  - `rejects`: the program is a `rejects` block of test/, written
    `test/<file>.blz :: <name>`; the block must exist and be a `rejects` block.
    The suite runs it. A use-after-free the compiler accepts is never pinned in
    test/ as a passing test.
  - every file under tools/l015_soundness/ is a row's program: any other file,
    whatever its extension (an emitted .c, a built binary), fails. The tool
    builds in a temporary work directory and writes nothing beside them.

  --run builds each `accepts` program with the lifetime family ablated, under
  AddressSanitizer, and requires that it read memory after its free — an
  arena's (the stale-read stop, ASan's heap-use-after-free) or a local's, after
  its frame returned or its block ended (ASan's stack-use-after-return and
  stack-use-after-scope) — so its `uaf` is measured again. It is not
  part of `blz check` (an ASan build per row); the scoreboard runs it.

  The issue states are asked of GitHub (issue_states), and every run first proves how
  it reads the answers, on a `gh` of its own.

Usage: tools/l015_soundness.py [--run] [--compiler <blitzc>]
"""
import contextlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "tools"))
import asan_truth  # noqa: E402
KNOWN = os.path.join(REPO, "tools", "l015_soundness.known")
PROGRAMS = os.path.join("tools", "l015_soundness")
ROW_RE = re.compile(r"^#(\d+)\s+(uaf)\s+(accepts|rejects)\s+(\S.*)$")
TEST_RE = re.compile(r'^test "((?:[^"\\]|\\.)*)"(?:\s+(rejects|stops)\b|\s*$)')
# (And E_UNKEPT: a program may not write `unkept`, but the compiler does, so the model is asked of programs that do.)
ABLATE = "L015,L018,L021,L001,L001-C,L004,L019,L020,E_UNKEPT"
# A read of memory after its free, as the ablated ASan build reports it: an
# arena's (the runtime's own stale stop, ASan's poisoned chunk) or a local's,
# whose storage is freed when its frame returns or its block ends.
READS_FREED_RE = re.compile(
    # A `test` block's stop is told by its harness, on the block's line.
    r"(?:^|\bFAILED: )stale: |AddressSanitizer: (?:heap-use-after-free|stack-use-after-return|stack-use-after-scope)\b", re.M)


def compiler(arg):
    if arg:
        return arg
    b = os.path.join(REPO, "build", "blitzc")
    return b if os.access(b, os.X_OK) else b + ".exe"


def load():
    rows, errs = [], []
    with open(KNOWN) as fh:
        for i, ln in enumerate(fh, 1):
            ln = ln.rstrip("\n")
            if not ln.strip() or ln.startswith("# ") or ln == "#":
                continue
            m = ROW_RE.match(ln)
            if not m:
                errs.append(f"l015_soundness.known:{i}: malformed line: {ln}")
                continue
            rows.append((i, int(m.group(1)), m.group(2), m.group(3), m.group(4).strip()))
    return rows, errs


def test_blocks(path, cache={}):
    if path not in cache:
        blocks = {}
        with open(os.path.join(REPO, path)) as fh:
            for ln in fh:
                m = TEST_RE.match(ln)
                if m:
                    blocks[m.group(1)] = m.group(2) or "plain"
        cache[path] = blocks
    return cache[path]


def compile_prog(blitzc, rel, work, ablate=None):
    out_c = os.path.join(work, os.path.basename(rel)[:-4] + (".ablated.c" if ablate else ".c"))
    env = dict(os.environ, BLITZ_HOME=REPO)
    env.pop("BLITZ_DIAG_LOG", None)
    env.pop("BLITZ_ABLATE", None)
    if ablate:
        env["BLITZ_ABLATE"] = "quiet," + ablate
    p = subprocess.run([blitzc, "run", os.path.join(REPO, rel), out_c], cwd=work, env=env,
                       capture_output=True, text=True, errors="replace", timeout=120)
    # (That a switch is on is said first, and is no part of why a program is refused.)
    return p.returncode, re.sub(r"(?m)^note: switch: .*\n?", "", p.stdout + p.stderr).strip(), out_c


def reads_freed(blitzc, rel, work):
    rc, text, out_c = compile_prog(blitzc, rel, work, ABLATE)
    if rc != 0:
        return False, f"the ablated build does not compile: {text.splitlines()[:1]}"
    exes, why = asan_truth.build(out_c, out_c[:-2], includes=(os.path.join(REPO, "lib"),), libs=("-lm",))
    if exes is None:
        return False, why
    kind, (cc, rc, _, _), _ = asan_truth.judge(exes, lambda r: bool(READS_FREED_RE.search(r[3])), lambda r: r[1] is not None, work, 60)
    if kind == "report":
        return True, ""
    if kind == "other":
        return False, f"{cc}: it did not end in 60 s"
    return False, f"ran to exit {rc} without reading freed memory, built by {' and '.join(c for c, _ in exes)}"


def issue_states(numbers):
    """{n: state} from GitHub, where a state is 'OPEN', 'CLOSED', 'NOT FOUND' (no issue has the
    number) or 'A PULL REQUEST' (the number is a pull request's, which owns no hole); or None
    when gh cannot answer here at all — no gh, no token, no network. One probe of the repository
    tells the two apart: once gh answers it, a number that does not resolve is that number's
    state, its own row's failure, and never turns the check off for every row."""
    if not shutil.which("gh"):
        return None
    probe = subprocess.run(["gh", "api", "repos/{owner}/{repo}", "--jq", ".full_name"],
                           cwd=REPO, capture_output=True, text=True, timeout=60)
    if probe.returncode != 0:
        return None
    states = {}

    def asked(n):
        return n, subprocess.run(["gh", "api", f"repos/{{owner}}/{{repo}}/issues/{n}",
                                  "--jq", '[.state, (.pull_request != null)] | @tsv'],
                                 cwd=REPO, capture_output=True, text=True, timeout=60)
    with ThreadPoolExecutor(8) as ex:
        said = list(ex.map(asked, sorted(numbers)))
    for n, p in said:
        if p.returncode != 0:
            # GitHub's answer that the number is no issue (410: one deleted); anything else
            # is gh failing to answer, after the probe did
            if re.search(r"\(HTTP (404|410)\)", p.stderr):
                states[n] = "NOT FOUND"
                continue
            return None
        state, is_pr = (p.stdout.strip().split("\t") + [""])[:2]
        states[n] = "A PULL REQUEST" if is_pr == "true" else state.upper()
    return states


def not_open(rows, states):
    """The failures of @rows, each (where, issue, why it is still needed), whose issue is not an open one."""
    return [f"{where}: #{n} is {states.get(n, 'unknown')}, and {why} — reopen it, or name the issue that tracks it"
            for where, n, why in rows if states.get(n) != "OPEN"]


def unowned(rows, what):
    """(the failures of the rows of a known list, each (where, issue, why it is still needed), whose issue is not
    open; whether GitHub was asked). The question is the same for every list that excuses a program by an issue:
    tools/closing_issues.py (FORMATS) names each with the gate that asks, and fails for one whose gate doesn't."""
    states = issue_states({n for _, n, _ in rows})
    if states is None:
        # DEBT(l015-rows-issue-state): where `gh` cannot read the issues (the
        # merge train's gate step has no token), whether a row's issue is
        # still open is not asked; this line says so.
        print(f"  ! the issue states of {what} are NOT checked here: gh cannot read the issues (DEBT(l015-rows-issue-state))")
        return [], False
    return not_open(rows, states), True


@contextlib.contextmanager
def stand_in_gh(says=""):
    """A `gh` that answers issue 1 open, 2 closed, 3 not there and 4 a pull request, and fails for any other; with
    @says `none`, one that has no access. Every list that is read by `unowned` proves itself through it."""
    answers = """#!/bin/sh
case "$2" in
    "repos/{owner}/{repo}") [ "$GH_SAYS" != none ] && echo o/r ;;
    */1) printf 'open\\tfalse\\n' ;;
    */2) printf 'closed\\tfalse\\n' ;;
    */3) echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
    */4) printf 'closed\\ttrue\\n' ;;
    *) echo 'gh: connection reset' >&2; exit 1 ;;
esac
"""
    path, said = os.environ["PATH"], os.environ.get("GH_SAYS")
    with tempfile.TemporaryDirectory(prefix="l015_soundness_gh.") as d:
        with open(os.path.join(d, "gh"), "w") as fh:
            fh.write(answers)
        os.chmod(os.path.join(d, "gh"), 0o755)
        os.environ.update(PATH=d + os.pathsep + path, GH_SAYS=says)
        try:
            yield
        finally:
            os.environ["PATH"] = path
            os.environ.pop("GH_SAYS", None)
            if said is not None:
                os.environ["GH_SAYS"] = said


def issue_states_proved():
    """What is wrong with issue_states and not_open: asked through a `gh` that answers one issue open, one closed, one that is not there and
    one that is a pull request; one that fails after the probe; and one that has no access."""
    bad = []
    for says, asked, want in (("", (1, 2, 3, 4), {1: "OPEN", 2: "CLOSED", 3: "NOT FOUND", 4: "A PULL REQUEST"}), ("", (1, 5), None), ("none", (1,), None)):
        with stand_in_gh(says):
            got = issue_states(asked)
        if got != want:
            bad.append(f"self-test: the states of {asked} are read as {got}, not {want}")
        elif want:
            failed = [e.split(": ")[1].split(",")[0] for e in not_open([("x.known:1", n, "x.blz is still accepted") for n in asked], got)]
            if failed != ["#2 is CLOSED", "#3 is NOT FOUND", "#4 is A PULL REQUEST"]:
                bad.append(f"self-test: of four `accepts` rows, one of an open issue, these fail: {failed}")
    return bad


def main():
    args = sys.argv[1:]
    run = "--run" in args
    blitzc = None
    if "--compiler" in args:
        blitzc = args[args.index("--compiler") + 1]
    blitzc = compiler(blitzc)
    rows, errs = load()
    errs += issue_states_proved()
    named = set()
    accepts = [r for r in rows if r[3] == "accepts"]
    work = tempfile.mkdtemp(prefix="l015_soundness.")
    try:
        for line, n, verdict, today, prog in rows:
            where = f"l015_soundness.known:{line} (#{n})"
            if today == "accepts":
                if os.path.dirname(prog) != PROGRAMS or not prog.endswith(".blz"):
                    errs.append(f"{where}: an `accepts` program is a file of {PROGRAMS}/, not {prog}")
                    continue
                if not os.path.isfile(os.path.join(REPO, prog)):
                    errs.append(f"{where}: {prog} does not exist")
                    continue
                named.add(prog)
                rc, text, _ = compile_prog(blitzc, prog, work)
                if rc != 0:
                    first = text.splitlines()[0] if text else f"exit {rc}"
                    errs.append(f"{where}: {prog} is now REJECTED ({first[:160]}) — pin it as a "
                                f"`rejects` block in test/, delete the file and make its line a "
                                f"`rejects` row")
                elif run:
                    ok, why = reads_freed(blitzc, prog, work)
                    if not ok:
                        errs.append(f"{where}: {prog} is listed `uaf`, but {why}")
            else:
                f, sep, name = prog.partition(" :: ")
                if not sep or not f.startswith("test/") or not f.endswith(".blz"):
                    errs.append(f"{where}: a `rejects` program is `test/<file>.blz :: <block name>`, not {prog}")
                    continue
                if not os.path.isfile(os.path.join(REPO, f)):
                    errs.append(f"{where}: {f} does not exist")
                    continue
                kind = test_blocks(f).get(name)
                if kind is None:
                    errs.append(f"{where}: {f} has no block named \"{name}\"")
                elif kind != "rejects":
                    errs.append(f"{where}: \"{name}\" in {f} is not a `rejects` block")
        # The files of the directory a commit would carry — tracked, or untracked
        # and not ignored, as tools/blz_corpus.sh reads "ours": a build product
        # git ignores is no program, and an untracked file nothing ignores is one.
        listed = subprocess.run(["git", "ls-files", "--cached", "--others", "--exclude-standard", "--", PROGRAMS],
                                cwd=REPO, capture_output=True, text=True)
        if listed.returncode != 0:
            errs.append(f"{PROGRAMS}/: `git ls-files` failed — {listed.stderr.strip()}")
        for rel in sorted(set(listed.stdout.split("\n")) - {""}):
            # A tracked file deleted from the work tree is no program of the
            # directory: its row, if any, is reported missing above.
            if not os.path.isfile(os.path.join(REPO, rel)):
                continue
            if rel not in named:
                errs.append(f"{rel}: no line of l015_soundness.known names it — every file of "
                            f"{PROGRAMS}/ is a row's program, and nothing else (a build product "
                            f"belongs in a work directory, or in .gitignore)")
        closed, asked = unowned([(f"l015_soundness.known:{line}", n, f"the compiler still accepts {prog}: the hole is open")
                                 for line, n, _, _, prog in accepts], "the `accepts` rows")
        errs += closed
    finally:
        shutil.rmtree(work, ignore_errors=True)
    if errs:
        for e in errs:
            print(f"✗ {e}")
        return 1
    n_rej = len(rows) - len(accepts)
    print(f"✓ l015 soundness rows: {len(accepts)} accepted use-after-frees"
          f"{', each with an open issue' if asked else ''}"
          f"{' and read freed memory when run' if run else ''}; {n_rej} closed ones rejected and pinned "
          f"in test/ ({len({r[1] for r in rows})} issues)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
