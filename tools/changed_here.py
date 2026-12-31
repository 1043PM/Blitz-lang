#!/usr/bin/env python3
"""THE PROGRAMS A SAMPLE MAY NOT LEAVE OUT: the files of this tree that differ from master.

WHY. A check that samples its corpus draws a program by its path, so nine in ten of those a branch adds were
never looked at, and the check said nothing of it: `blz check --quick` was green on five programs whose
addresses the whole phase then refused in the merge train, 72 minutes later (#1732).

THE RULE. A sampled run takes what it draws and every program of its corpus that differs from the merge base
with origin/master, as it is in the work tree, staged or not, committed or not, and tracked or not; and its last
line says how many of each. Where the merge base isn't known, it says that instead.

NOT SEEN: a program that did not change and whose C did, by a change of the compiler, of std/ or of a file it
imports. The whole check reads that one.

Usage: tools/changed_here.py               the files, one a line
       tools/changed_here.py --self-test
"""
import os
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MASTER = "origin/master"


def changed(repo=REPO):
    """(the files, relative to @repo, that differ from the merge base with master, or None; what to say of it)."""
    def git(*args):
        r = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True)
        return r.stdout if r.returncode == 0 else None
    base = git("merge-base", "HEAD", MASTER)
    if base is None:
        return None, f"what the branch changed is not known here, where no {MASTER} is"
    names = [git("diff", "-z", "--name-only", "--no-renames", base.strip(), "--"), git("ls-files", "-z", "--others", "--exclude-standard")]
    if None in names:
        return None, "what the branch changed is not known here: git gave no answer"
    return {f for part in names for f in part.split("\0") if f and os.path.isfile(os.path.join(repo, f))}, ""


def beside(drawn, corpus, repo=REPO):
    """(@drawn and after it the programs of @corpus that the branch changed and the sample left out, what the last line
    says of them). All are paths from @repo."""
    names, why = changed(repo)
    if names is None:
        return list(drawn), f"{len(drawn)} sampled of {len(corpus)}; {why}"
    have = set(drawn)
    more = [f for f in corpus if f in names and f not in have]
    return list(drawn) + more, f"{len(drawn)} sampled of {len(corpus)}, and {len(more)} more that the branch changed"


def self_test():
    bad = []
    with tempfile.TemporaryDirectory(prefix="changed_here.") as d:
        def git(*args):
            subprocess.run(["git", "-C", d, "-c", "user.name=t", "-c", "user.email=t@localhost", "-c", "core.hooksPath=/dev/null", *args], check=True, capture_output=True)

        def write(name, text):
            with open(os.path.join(d, name), "w") as fh:
                fh.write(text)
        git("init", "-q", "-b", "master")
        for n in ("same", "edited", "staged", "loose", "gone", "moved"):
            write(n, n)
        write(".gitignore", "built\n")
        git("add", "-A")
        git("commit", "-qm", "base")
        corpus = ["same", "edited", "staged", "loose", "moved", "at another", "added", "untracked é", "built", "later"]
        got, said = beside(["same"], corpus, d)
        if got != ["same"] or "not known here" not in said:
            bad.append(f"with no {MASTER}: {got}, '{said}'")
        git("update-ref", "refs/remotes/" + MASTER, "HEAD")
        got, said = beside(["same"], corpus, d)
        if got != ["same"] or not said.endswith("and 0 more that the branch changed"):
            bad.append(f"on master itself: {got}, '{said}'")
        # What master did since is not the branch's.
        write("later", "later")
        git("add", "later")
        git("commit", "-qm", "later")
        git("update-ref", "refs/remotes/" + MASTER, "HEAD")
        git("checkout", "-q", "-B", "branch", "HEAD~1")
        write("edited", "x")
        write("added", "x")
        git("mv", "moved", "at another")
        git("rm", "-q", "gone")
        git("add", "-A")
        git("commit", "-qm", "work")
        write("staged", "x")
        git("add", "staged")
        write("loose", "x")
        write("untracked é", "x")
        write("built", "x")
        got, said = beside(["same", "edited"], corpus, d)
        want = ["same", "edited", "staged", "loose", "at another", "added", "untracked é"]
        if got != want or said != "2 sampled of 10, and 5 more that the branch changed":
            bad.append(f"the changed ones: {got}, want {want}; '{said}'")
    for b in bad:
        print("✗ changed_here self-test: " + b)
    if not bad:
        print("✓ changed_here self-test: a file edited, staged, committed, moved or untracked is taken once; one that is the same, ignored, gone or master's later one is not")
    return 1 if bad else 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    if sys.argv[1:]:
        sys.exit(__doc__)
    files, unknown = changed()
    if files is None:
        sys.exit("✗ changed_here: " + unknown)
    print("\n".join(sorted(files)))
