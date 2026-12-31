#!/usr/bin/env python3
"""
THE ESCAPE LEDGER — which gate did each defect that reached master get through?

WHY. A defect filed against master passed every gate. The fix adds a test for
the instance, but nothing recorded WHICH gate the defect went through, so a
gate that keeps letting one class through — extended five times for five
instances — looks exactly like five unrelated bugs
(V13 §2). The `commit-msg` hook makes every code
commit that closes an issue say where the defect got through, in an `Escape:`
trailer; this reads those trailers back off the history. The hook holds each such
line to its commit, whatever the commit closes, so what it accepts reads well here.

WHAT IT REPORTS, per gate (the path an `Escape:` names):
  escapes     how many closed issues name this gate
  created     the escape's commit added the gate's file (no gate covered it)
  extended    the commit modified an existing gate
  re-escapes  escapes after the first: the gate was already changed for an
              escape once, and a defect still got through it — the level-2
              signal (§3) that the gate needs a redesign, not one more case
and, outside the gates, every `none DEBT(<slug>)` (a defect no gate catches
yet) and the count of `not-a-defect`.

Added vs modified is read off git (`git diff-tree --name-status`), never off
the trailer, so the author cannot get it wrong. The history is git's only, so
the answer is the same offline and on every machine.

USAGE
  tools/escape_ledger.py [<rev>] [--json]     default rev: HEAD
  tools/escape_ledger.py --self-test          a synthetic history with known counts
"""
import json
import os
import re
import subprocess
import sys
import tempfile

ESCAPE = re.compile(r"^[Ee]scape:\s*(.*?)\s*\(#(\d+)\)\s*$")
NONE_DEBT = re.compile(r"^none\s+DEBT\(([a-z0-9-]+)\)$")


def git(repo, *args):
    return subprocess.run(["git", "-C", repo, *args], check=True,
                          capture_output=True, text=True).stdout


def read_history(repo, rev):
    """Every commit reachable from rev, oldest first: (sha, date, message)."""
    out = git(repo, "log", "--reverse", "--no-merges", "--format=%H%x00%cs%x00%B%x1e", rev)
    for rec in out.split("\x1e"):
        rec = rec.strip("\n")
        if not rec:
            continue
        sha, date, body = rec.split("\x00", 2)
        yield sha, date, body


def change_kind(repo, sha, path):
    """'created' when the commit added path, 'extended' when it modified it, else None."""
    out = git(repo, "diff-tree", "--no-commit-id", "--root", "--name-status", "-r", sha)
    for line in out.splitlines():
        parts = line.split("\t")
        if len(parts) >= 2 and parts[-1] == path:
            return "created" if parts[0].startswith("A") else "extended"
    return None


def ledger(repo, rev):
    gates = {}
    debts = []
    not_defect = []
    unmatched = []
    for sha, date, body in read_history(repo, rev):
        for line in body.splitlines():
            m = ESCAPE.match(line.strip())
            if not m:
                continue
            value, issue = m.group(1), int(m.group(2))
            if value == "not-a-defect":
                not_defect.append({"issue": issue, "commit": sha[:10], "date": date})
                continue
            d = NONE_DEBT.match(value)
            if d:
                debts.append({"issue": issue, "slug": d.group(1), "commit": sha[:10], "date": date})
                continue
            kind = change_kind(repo, sha, value)
            if kind is None:
                # The hook refuses this at commit time (escape_check). One is here by a
                # commit made without the hook, or by a history rewritten around it.
                unmatched.append({"issue": issue, "gate": value, "commit": sha[:10], "date": date})
                continue
            g = gates.setdefault(value, {"gate": value, "escapes": 0, "created": 0,
                                         "extended": 0, "re_escapes": 0, "issues": []})
            if g["escapes"] > 0:
                g["re_escapes"] += 1
            g["escapes"] += 1
            g[kind] += 1
            g["issues"].append({"issue": issue, "commit": sha[:10], "date": date, "change": kind})
    rows = sorted(gates.values(), key=lambda g: (-g["re_escapes"], -g["escapes"], g["gate"]))
    return {"rev": rev, "gates": rows, "none": debts, "not_a_defect": not_defect,
            "unmatched": unmatched,
            "escapes": sum(g["escapes"] for g in rows) + len(debts)}


def print_table(led):
    print(f"escape ledger at {led['rev']}: {led['escapes']} escape(s) recorded, "
          f"{len(led['not_a_defect'])} not-a-defect")
    if led["gates"]:
        print(f"  {'escapes':>7} {'created':>7} {'extended':>8} {'re-esc':>6}  gate")
        for g in led["gates"]:
            print(f"  {g['escapes']:>7} {g['created']:>7} {g['extended']:>8} {g['re_escapes']:>6}  {g['gate']}")
    for d in led["none"]:
        print(f"  no gate yet: #{d['issue']} DEBT({d['slug']}) in {d['commit']}")
    for u in led["unmatched"]:
        print(f"  ✗ #{u['issue']} names {u['gate']}, which {u['commit']} does not change")


def self_test():
    """A history whose counts are known, read back. Each case would read wrong
    if the part of the ledger it names were missing."""
    with tempfile.TemporaryDirectory() as repo:
        env = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t",
                   GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")

        def run(*a):
            subprocess.run(["git", "-C", repo, *a], check=True, capture_output=True, env=env)

        def commit(path, text, message):
            full = os.path.join(repo, path)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "a") as f:
                f.write(text)
            run("add", path)
            run("commit", "-q", "-m", message)

        run("init", "-q")
        commit("src/a.blz", "x\n", "base")
        commit("tools/grid.py", "g1\n", "fix one\n\nbody\n\nEscape: tools/grid.py (#1)")
        commit("tools/grid.py", "g2\n", "fix two\n\nbody\n\nEscape: tools/grid.py (#2)")
        commit("tools/grid.py", "g3\n", "fix three\n\nbody\n\nEscape: tools/grid.py (#3)")
        commit("test/t.blz", "t\n", "fix four\n\nbody\n\nEscape: test/t.blz (#4)\nEscape: none DEBT(some-gap) (#5)")
        commit("src/a.blz", "y\n", "feature\n\nbody\n\nEscape: not-a-defect (#6)")
        commit("src/a.blz", "z\n", "rewritten\n\nbody\n\nEscape: tools/other.py (#7)")
        led = ledger(repo, "HEAD")

    grid = next((g for g in led["gates"] if g["gate"] == "tools/grid.py"), None)
    test = next((g for g in led["gates"] if g["gate"] == "test/t.blz"), None)
    cases = [
        ("a gate's escapes are counted", grid is not None and grid["escapes"] == 3),
        ("the commit that adds a gate created it", grid is not None and grid["created"] == 1),
        ("a commit that modifies a gate extended it", grid is not None and grid["extended"] == 2),
        ("every escape after the first is a re-escape", grid is not None and grid["re_escapes"] == 2),
        ("a gate with one escape has none", test is not None and test["re_escapes"] == 0),
        ("two trailers in one commit are two records", test is not None and len(led["none"]) == 1),
        ("none DEBT keeps its slug", led["none"] and led["none"][0]["slug"] == "some-gap"),
        ("not-a-defect is not an escape", len(led["not_a_defect"]) == 1 and led["escapes"] == 5),
        ("a gate the commit does not change is reported", len(led["unmatched"]) == 1
         and led["unmatched"][0]["issue"] == 7),
        ("the most re-escaped gate leads", led["gates"][0]["gate"] == "tools/grid.py"),
    ]
    # The hook reads the same lines as this file, so that none passes there and fails here.
    lines = ["Escape: a/b.py (#1)", "escape:a/b.py(#2)", "  Escape: none DEBT(x-y) (#3)  ", "Escape: not-a-defect (#4)", "Escape: a (#5) (#6)",
             "ESCAPE: a/b.py (#7)", "Escape: a/b.py", "An Escape: a/b.py (#8)", "Escape: (#9)", "Escape: a b (#10).", "\tEscape:\ta (#11)", "Escape: a (#)"]
    hook = os.path.join(os.path.dirname(os.path.abspath(__file__)), "hooks", "commit-msg")
    theirs = subprocess.run(["bash", hook, "--escapes"], input="\n".join(lines) + "\n", capture_output=True, text=True).stdout.splitlines()
    ours = ["\t".join((m.group(2), m.group(1))) for m in (ESCAPE.match(l.strip()) for l in lines) if m]
    cases.append((f"the hook reads the lines this does ({len(ours)} of {len(lines)})", ours == theirs and len(ours) == 7))
    if ours != theirs:
        print(f"  here: {ours}\n  hook: {theirs}")
    failed = 0
    for name, ok in cases:
        print(f"  {'✓' if ok else '✗'} {name}")
        failed += 0 if ok else 1
    print(f"  {len(cases) - failed}/{len(cases)}")
    return failed == 0


def main(argv):
    if "--self-test" in argv:
        print("escape ledger self-test:")
        return 0 if self_test() else 1
    as_json = "--json" in argv
    revs = [a for a in argv if not a.startswith("--")]
    rev = revs[0] if revs else "HEAD"
    repo = git(os.getcwd(), "rev-parse", "--show-toplevel").strip()
    led = ledger(repo, rev)
    if as_json:
        print(json.dumps(led, indent=2))
    else:
        print_table(led)
    return 1 if led["unmatched"] else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
