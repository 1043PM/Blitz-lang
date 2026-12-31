#!/usr/bin/env python3
"""closing_issues.py — no manifest row waits on an issue this change closes.

WHY
    A row of a manifest (tools/lc_model.known, tools/l015_soundness.known, ...)
    excuses a known defect by the OPEN issue that owns it, and the gates refuse a
    row whose issue is closed. They ask GitHub for the state as it is now, and a
    pull request's closing lines act later, when it lands: #1237 said it fixed
    #926 while five notes still waited on #926, its own check passed, and master
    failed its gate from the moment it landed (#1256; #952 broke the same way).

THE RULE
    An issue a change closes on landing is closed for every check of that change:
    on the tree that would land, no row that waits on an open issue names one.
    Nothing here asks GitHub, so it holds in the merge train, whose gate step has
    no token.

WHAT THE CHANGE CLOSES
    The closing references to issues of this repository in the commit messages of
    the range and in the descriptions (--body), as the commit-msg hook reads them
    (--closing-here: the one copy of the grammar, and of which repository is this
    one); and what GitHub itself says a pull request closes (--closes: its
    closingIssuesReferences, which hold an issue linked by hand, that no text
    names). The set is the union: GitHub's answer does not cover commit messages,
    and the grammar is no larger than what its authors have seen GitHub honour.

WHICH ROWS WAIT ON AN OPEN ISSUE
    The manifest's own rule, per file (FORMATS): an `accepts` row and not a
    `rejects` one, the issues' column and neither the program's name nor the cause. Two things fail `blz check`, so this list cannot fall behind
    in silence: a row its file's format does not describe; and any tracked file,
    wherever it is and whatever its name, that is neither code nor prose (CODE,
    PROSE, a `#!` line), names an issue in a row, and is in neither FORMATS nor
    NOT_MANIFESTS. A kind of file not seen before is read, not skipped.

WHERE IT RUNS
    `blz check`       origin/master..HEAD, the messages of the commits to land. A
                      description is not in the tree, so one that closes more than
                      its commits do is the train's to catch.
    the merge train   as each pull request is merged into the batch
                      (merge_train.sh, merge_onto): the messages, descriptions and
                      GitHub's lists of everything that would land with it, on the merged tree,
                      with master's copy of this file. --closing-only: a file or
                      format only the pull request's own copy knows is that copy's
                      to judge, in its gate. At the landing it asks again what
                      each pull request closes (--list): a description edited
                      since it was judged does not land.

WHAT IT CANNOT CHECK
    An issue closed by hand, or one closed by a change that landed before the row
    was written: those states are GitHub's, and the gates that can read them do.

USAGE
    closing_issues.py [--commits RANGE] [--body NAME FILE]... [--closes NAME "N N"]...
                      [--closing-only] [--root DIR] [--hook FILE]
        Exit 0 when no row waits on a closing issue; 1 naming each row (the first
        line is the refusal); 3 when the check could not be made.
    closing_issues.py --list [--commits ...] [--body ...] [--closes ...]
        The issues that would close, in order, on one line; 3 when they cannot be read.
    closing_issues.py --gates [--root DIR]
        Whether every gate whose list excuses a program by an issue asks if it is open: 0, or 1 naming each that doesn't.
    closing_issues.py --self-test
        Reads nothing of the repository: the merge train runs it from a copy.
"""

import argparse
import ast
import bisect
import fnmatch
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_HOOK = os.path.join(HERE, "hooks", "commit-msg")
REFUSAL = "This change closes an issue that a manifest row still waits on"

# `#77` or `GH-77`, the two ways a row names an issue without a link.
ISSUE = re.compile(r"(?:#|\bGH-)([0-9]+)\b", re.I)


class Fault(Exception):
    """The check could not be made: no verdict."""


class Unread(Exception):
    """A row the file's format does not describe."""


def soundness(row):
    m = re.match(r"#(\d+)\s+uaf\s+(accepts|rejects)\s+\S", row)
    if not m:
        raise Unread
    return [m.group(1)] if m.group(2) == "accepts" else []


def last_column(row):
    last = row.split("\t")[-1]
    if not re.fullmatch(r"#\d+( #\d+)*", last):
        raise Unread
    return ISSUE.findall(last)


def l015_grid(row):
    p = row.split()
    if len(p) != 3 or p[1] not in ("FN", "FP", "FB") or not ISSUE.fullmatch(p[2]):
        raise Unread
    return ISSUE.findall(p[2])


def tc_grid(row):
    p = row.split()
    if len(p) != 5:
        raise Unread
    if p[3] == "n/a":
        return []
    if not ISSUE.fullmatch(p[4]):
        raise Unread
    return ISSUE.findall(p[4])


# Manifest -> (the issues a row of it waits on, as the gate that reads it says; that gate). An issue can be
# closed by hand, with no change: so the gate asks GitHub whether each is open (l015_soundness.unowned).
FORMATS = {
    "tools/l015_soundness.known": (soundness, "tools/l015_soundness.py"),
    "tools/lc_model*.known": (last_column, "tools/lc_model_gate.py"),
    "tools/l015_grid.known": (l015_grid, "tools/l015_grid.py"),
    "tools/tc_position_grid.known": (tc_grid, "tools/tc_position_grid.py"),
}
# What is not read for rows: source in a language, and prose. Everything else is.
CODE = (".blz", ".sh", ".py", ".c", ".h", ".js", ".rs", ".ps1", ".cmd")
PROSE = (".md",)
# Files that are neither and name an issue, and excuse nothing by it.
NOT_MANIFESTS = {
    "*.html": "a page: `#555` is a colour",
    "*.svg": "an image: `#555` is a colour",
    "*.claims": "the sentences of a document and their tags (tools/claims): prose",
    "rosetta/*/expected.txt": "a program's output",
    ".claude/*": "the agent harness's settings",
    ".github/ISSUE_TEMPLATE/*": "a form's own words",
    "benchmark/ai_authoring/weakening/tasks.json": "a task set whose notes say which issue a missing command is; no task is excused by one",
}


def is_comment(line):
    """`# text` or a bare `#`; a row may open with `#926`."""
    return not line.strip() or bool(re.match(r"\s*#(?!\d)", line))


def data_files(root):
    """The tracked files that are neither code nor prose, as text."""
    r = subprocess.run(["git", "-C", root, "ls-files", "-z"], capture_output=True)
    if r.returncode != 0:
        raise Fault(f"git ls-files: {r.stderr.decode('utf-8', 'replace').strip()}")
    for path in sorted(p.decode("utf-8", "surrogateescape") for p in r.stdout.split(b"\0") if p):
        full = os.path.join(root, path)
        if path.endswith(CODE + PROSE) or os.path.islink(full) or not os.path.isfile(full):
            continue
        with open(full, "rb") as f:
            data = f.read()
        if data.startswith(b"#!") or b"\0" in data[:8192]:
            continue
        yield path, data.decode("utf-8", "replace")


def waiting_rows(root):
    """[(path, line number, issue, row)] of every row that waits on an open issue,
    and the rows and files nothing here can read."""
    rows, unread = [], []
    for path, text in data_files(root):
        if any(fnmatch.fnmatch(path, g) for g in NOT_MANIFESTS):
            continue
        reader = next((f for g, (f, _) in FORMATS.items() if fnmatch.fnmatch(path, g)), None)
        if reader is None and not ISSUE.search(text):
            continue
        for i, line in enumerate(text.split("\n"), 1):
            if is_comment(line):
                continue
            if reader is None:
                if ISSUE.search(line):
                    unread.append(f"{path}:{i} names an issue in a row, and tools/closing_issues.py does not say which "
                                  f"of its rows wait on an open one (FORMATS) or that none does (NOT_MANIFESTS)")
                    break
                continue
            try:
                rows += [(path, i, int(n), line) for n in reader(line)]
            except Unread:
                unread.append(f"{path}:{i} is no row of the format tools/closing_issues.py (FORMATS) reads "
                              f"this file with: {line[:100]}")
    return rows, unread


def asks_github(source):
    """Whether the gate of this text calls `unowned`, its own or l015_soundness's: what its own calls in turn doesn't
    count, nor what a self-test asks a stand-in for gh."""
    def name(call):
        return getattr(call.func, "attr", None) or getattr(call.func, "id", None) if isinstance(call, ast.Call) else None

    def calls(node):
        for n in ast.iter_child_nodes(node):
            if isinstance(n, ast.FunctionDef) and n.name == "unowned" or isinstance(n, ast.With) and any(name(i.context_expr) == "stand_in_gh" for i in n.items):
                continue
            if name(n) == "unowned":
                yield n
            yield from calls(n)
    return any(calls(ast.parse(source)))


def unasked_gates(root):
    """The gates of FORMATS that don't ask whether their rows' issues are open. A question about the tree, so the
    lint phase asks it there (--gates), and not the self-test."""
    def text(gate):
        with open(os.path.join(root, gate), encoding="utf-8") as f:
            return f.read()
    return [g for g in sorted({g for _, g in FORMATS.values()}) if not asks_github(text(g))]


def commit_messages(root, rng):
    """[(name, bytes)] of the commits of the range."""
    r = subprocess.run(["git", "-C", root, "log", "-z", "--format=%h%n%B", rng, "--"], capture_output=True)
    if r.returncode != 0:
        raise Fault(f"git log {rng}: {r.stderr.decode('utf-8', 'replace').strip()}")
    out = []
    for c in r.stdout.split(b"\0"):
        if c:
            sha, _, body = c.partition(b"\n")
            out.append((f"commit {sha.decode()}", body))
    return out


def closing_set(root, sources, hook):
    """{issue: [the sources that close it]}, as the hook reads them. One call over all
    of them: a closing reference never spans lines, and each source ends its own."""
    data, starts = b"", []
    for _, text in sources:
        starts.append(len(data))
        data += text + b"\n"
    if not sources:
        return {}
    try:
        r = subprocess.run(["bash", os.path.abspath(hook), "--closing-here"], input=data, capture_output=True,
                           cwd=root, env=dict(os.environ, LC_ALL="C"), timeout=60)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Fault(f"commit-msg --closing-here: {e}")
    if r.returncode not in (0, 1) or (r.returncode == 1) != (not r.stdout):
        raise Fault(f"commit-msg --closing-here: exit {r.returncode}: {r.stderr.decode('utf-8', 'replace').strip()[:300]}")
    closing = {}
    for ref in r.stdout.split():
        m = re.fullmatch(rb"(\d+):(\d+)", ref)
        if not m:
            raise Fault(f"commit-msg --closing-here answered {ref[:100]!r}")
        name = sources[bisect.bisect_right(starts, int(m.group(1))) - 1][0]
        names = closing.setdefault(int(m.group(2)), [])
        if name not in names:
            names.append(name)
    return closing


def closing_of(root, commits, bodies, closes, hook):
    """closing_set over everything a change closes by, with what GitHub says it closes."""
    closing = closing_set(root, (commit_messages(root, commits) if commits else []) + bodies, hook)
    for name, numbers in closes:
        if not re.fullmatch(r"[\d\s]*", numbers):
            raise Fault(f"--closes {name}: {numbers[:100]!r} is no list of issue numbers")
        for n in numbers.split():
            closing.setdefault(int(n), []).append(name)
    return closing


def check(root, commits, bodies, closes, hook, closing_only=False):
    """The lines of the refusal, [] when the change passes; what closes; the waiting rows."""
    closing = closing_of(root, commits, bodies, closes, hook)
    rows, unread = waiting_rows(root)
    errs = []
    for path, i, n, row in rows:
        if n in closing:
            errs.append(f"{path}:{i} waits on #{n}, closed by {', '.join(closing[n][:3])}: {row[:100]}")
    if errs:
        errs.append("A row is excused by an open issue. In the change that closes it, take the row off or name the "
                    "open issue that owns it now; if the issue is not finished, write `Refs #N` in place of the closing line.")
    return errs + ([] if closing_only else unread), closing, rows


def self_test():
    ok = total = 0

    def row(name, good, why=""):
        nonlocal ok, total
        total += 1
        ok += bool(good)
        print(f"  {'✓' if good else '✗'} {name}{'' if good else f' — {why}'}")

    os.environ["GITHUB_REPOSITORY"] = "o/r"
    with tempfile.TemporaryDirectory(prefix="closing_issues.") as tmp:
        g = ["git", "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "-C", tmp]

        def git(*cmd):
            subprocess.run(g + list(cmd), check=True, capture_output=True)

        git("init", "-q")

        def put(name, text, folder="tools"):
            path = os.path.join(tmp, folder, name)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8") as f:
                f.write(text)
            git("add", "--", path)

        # One waiting row per manifest, each beside what must not count in it.
        put("l015_soundness.known", "#905  uaf  accepts  tools/l015_soundness/905_x.blz\n"
                                    "#929  uaf  rejects  test/t.blz :: closed (#929)\n")
        put("lc_model.known", "# #928 in a comment\n"
                              "a.blz\tNOT-JUDGED\tSAFE\tits cause was #930\t#1119 #1120\n"
                              "../test/t.blz :: #927: a program named after an issue\tREJECTED\tSAFE\ta cause\t#926\n")
        put("lc_model_grid.known", "cell.x\tREJECTED\tSAFE\t#1302\n")
        put("lc_model_x.known", "# a comment (#946)\ncandidate stale x.blz:18\t#946\n")
        put("l015_grid.known", "cell.a.b  FP  #1062\n")
        put("tc_position_grid.known", "arg local deref n/a E_FN_TYPE_POS\narg local field runs #1200\n")
        put("notes.txt", "no issue here\n")

        def run(*bodies, only=False, hook=DEFAULT_HOOK, commits=None, closes=()):
            return check(tmp, commits, [(f"body {i}", b.encode()) for i, b in enumerate(bodies, 1)], closes, hook, only)[0]

        def refuses(name, where, *bodies, **kw):
            errs = run(*bodies, **kw)
            row(name, len(errs) == 2 and errs[0].startswith(where), errs)

        def passes(name, *bodies, **kw):
            errs = run(*bodies, **kw)
            row(name, not errs, errs)

        refuses("#1256: a row that waits on the issue the description closes", "tools/lc_model.known:3 waits on #926, closed by body 1",
                "Text.\n\nFixes #926\nRefs #1084\n")
        refuses("an `accepts` row", "tools/l015_soundness.known:1 waits on #905", "closes: #905")
        refuses("a lifetime-model row's last column", "tools/lc_model.known:2 waits on #1120", "Resolves #1120")
        refuses("a lifetime-model grid row", "tools/lc_model_grid.known:1 waits on #1302", "Fixes #1302")
        refuses("another lifetime-model row", "tools/lc_model_x.known:2 waits on #946", "fixed #946")
        refuses("an L015 grid cell", "tools/l015_grid.known:1 waits on #1062", "Fixes o/r#1062")
        refuses("a typechecker grid cell", "tools/tc_position_grid.known:2 waits on #1200", "Fixes https://github.com/O/R/issues/1200")
        refuses("a closing line of another pull request of the batch", "tools/lc_model_x.known:2 waits on #946, closed by body 2",
                "Nothing closed here.", "Fixes #946")
        for kw in ("fix", "fixes", "fixed", "close", "closes", "closed", "resolve", "resolves", "resolved"):
            refuses(f"the keyword `{kw}`", "tools/lc_model_x.known:2 waits on #946", f"{kw} #946")
        for form in ("Fixes GH-946", "Fixes : #946", "Closes [#946](https://github.com/o/r/issues/946)",
                     "Closes [the bug](https://github.com/o/r/issues/946)"):
            refuses(f"the form `{form}`", "tools/lc_model_x.known:2 waits on #946", form)
        refuses("an issue only GitHub says it closes (linked by hand)", "tools/lc_model_x.known:2 waits on #946, closed by GitHub's list",
                "Nothing closed here.", closes=[("GitHub's list", "1256 946")])
        passes("GitHub's list names no waiting issue, or none at all", "", closes=[("a", "1256"), ("b", "")])
        passes("an issue no row names", "Fixes #1256")
        passes("an issue only referred to", "Refs #926, #905. This is about #946.")
        passes("issues named where no row waits on them: a program's name, a comment, a `rejects` row, a cause",
               "Fixes #927\nFixes #928\nFixes #929\nFixes #930")
        passes("another repository's issue", "Fixes other/repo#926\nFixes [#926](https://github.com/other/repo/issues/926)")
        passes("a number that only begins like a waiting one", "Fixes #92\nFixes #9260")
        passes("no closing line at all", "")

        # Commit messages, from a repository.
        git("commit", "-qm", "base, Fixes #905")
        git("tag", "base")
        git("commit", "-q", "--allow-empty", "-m", "one\n\nFixes #926")
        git("commit", "-q", "--allow-empty", "-m", "two")
        refuses("a commit message of the range, though a later commit says nothing",
                "tools/lc_model.known:3 waits on #926, closed by commit ", commits="base..HEAD")
        passes("a commit outside the range", commits="HEAD~1..HEAD")

        # What this file cannot read fails `blz check`, and is not the train's refusal.
        for folder, name in (("tools", "new.known"), ("tools", "new.rules"), ("tools", "new.list"), ("tools", "new.csv"), ("tools", "new.allow"),
                             ("tools", "new"), ("tools/dangle_scan", "new.known"), ("test", "new.known"), ("test", "new.never_seen")):
            put(name, "# waits\ncell #77\n", folder)
            errs = run("")
            row(f"{folder}/{name} names an issue and has no format", len(errs) == 1 and errs[0].startswith(f"{folder}/{name}:2 names an issue"), errs)
            passes("... is left to the tree's own copy with --closing-only", "", only=True)
            git("rm", "-qf", "--", f"{folder}/{name}")
        for name, text in (("new.known", "cell GH-77\n"), ("new.txt", "cell #77\n")):
            put(name, text)
            errs = run("")
            row(f"tools/{name}: `{text.strip()}`", len(errs) == 1 and errs[0].startswith(f"tools/{name}:1 names an issue"), errs)
            git("rm", "-qf", "--", f"tools/{name}")
        put("new.json", '{"cell": "#77"}\n')
        errs = run("")
        row("tools/new.json names an issue and has no format", len(errs) == 1 and errs[0].startswith("tools/new.json:1 names an issue"), errs)
        git("rm", "-qf", "--", "tools/new.json")
        put("tool", "#!/bin/sh\necho '#77'\n")
        put("tool.py", "x = '#77'\n")
        put("page.md", "see #77\n", "docs")
        put("expected.txt", "#77: done\n", "rosetta/1_x")
        put("untracked.known", "cell #77\n")
        git("rm", "-q", "--cached", "--", "tools/untracked.known")
        passes("code, prose, a program's output and an untracked file hold no rows", "")
        put("lc_model_x.known", "946 candidate\n")
        errs = run("")
        row("a row its format does not describe", len(errs) == 1 and errs[0].startswith("tools/lc_model_x.known:1 is no row"), errs)

        # What this test reads is made here: the merge train runs it from a copy with no repository beside it.
        row("a gate that asks", asks_github("import l015_soundness as l\nbad = l.unowned(rows)\n"))
        row("a gate that has the question and doesn't ask it", not asks_github(
            "def unowned(rows):\n    return l.unowned(rows)\nwith l.stand_in_gh():\n    unowned(1)\n# unowned(rows)\n'unowned(rows)'\n"))

        # No verdict is never a pass.
        def faults(name, **kw):
            try:
                run("Fixes #926", **kw)
                row(name, False, "it gave a verdict")
            except Fault:
                row(name, True)

        faults("a missing hook is a fault", hook=os.path.join(tmp, "none"))
        bad = os.path.join(tmp, "hook")
        with open(bad, "w") as f:
            f.write("exit 1\n")
        row("(a hook that finds nothing finds nothing)", run("Fixes #926", hook=bad, only=True) == [])
        with open(bad, "w") as f:
            f.write("echo nonsense\n")
        faults("a hook whose answer cannot be read is a fault", hook=bad)
        faults("a range git does not know is a fault", commits="nowhere..HEAD")
        me = os.path.abspath(__file__)
        body = os.path.join(tmp, "body.md")
        with open(body, "w") as f:
            f.write("Fixes #926\n")
        put("lc_model_x.known", "candidate stale x.blz:18\t#946\n")
        other = os.path.join(tmp, "other.md")
        with open(other, "w") as f:
            f.write("Fixes #1256\n")
        for name, args, want in (("a refusal exits 1", ["--body", "it", body], 1),
                                 ("the second of several --body is read", ["--body", "a", other, "--body", "b", body], 1),
                                 ("the first of several --body is read", ["--body", "a", body, "--body", "b", other], 1),
                                 ("the second of several --closes is read", ["--closes", "a", "1256", "--closes", "b", "926"], 1),
                                 ("a --closes that is no list of numbers is a fault", ["--closes", "a", "null"], 3),
                                 ("a fault exits 3", ["--body", "it", body + ".none"], 3),
                                 ("a pass exits 0", ["--commits", "HEAD~1..HEAD"], 0)):
            r = subprocess.run([sys.executable, me, "--root", tmp] + args, capture_output=True, text=True)
            row(name, r.returncode == want and r.stdout.startswith(REFUSAL) == (want == 1), f"exit {r.returncode}: {r.stdout[:200]}{r.stderr[:200]}")
        r = subprocess.run([sys.executable, me, "--root", tmp, "--list", "--body", "a", body, "--body", "b", other, "--closes", "c", "7 926"],
                           capture_output=True, text=True)
        row("--list prints the union, in order", (r.returncode, r.stdout) == (0, "7 926 1256\n"), f"exit {r.returncode}: {r.stdout}{r.stderr}")
    print(f"  {ok}/{total}")
    return ok == total


def main():
    ap = argparse.ArgumentParser(description="No manifest row waits on an issue this change closes.")
    ap.add_argument("--commits", metavar="RANGE")
    ap.add_argument("--body", nargs=2, action="append", default=[], metavar=("NAME", "FILE"))
    ap.add_argument("--closes", nargs=2, action="append", default=[], metavar=("NAME", "ISSUES"))
    ap.add_argument("--closing-only", action="store_true")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--root", default=".")
    ap.add_argument("--hook", default=DEFAULT_HOOK)
    ap.add_argument("--gates", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    a = ap.parse_args()
    if a.self_test:
        return 0 if self_test() else 1
    try:
        if a.gates:
            silent = unasked_gates(a.root)
            for g in silent:
                print(f"  ✗ {g} never calls l015_soundness.unowned: a row of its list can wait on an issue that is closed")
            if not silent:
                print("✓ every gate whose list excuses a program by an issue asks whether it is open")
            return 1 if silent else 0
        bodies = []
        for name, path in a.body:
            with open(path, "rb") as f:
                bodies.append((name, f.read()))
        if a.list:
            print(*sorted(closing_of(a.root, a.commits, bodies, a.closes, a.hook)))
            return 0
        errs, closing, rows = check(a.root, a.commits, bodies, a.closes, a.hook, a.closing_only)
    except Exception as e:  # no verdict, whatever the reason: never a refusal, never a pass
        print(f"closing_issues.py could not judge: {type(e).__name__}: {e}", file=sys.stderr)
        return 3
    if errs:
        print(REFUSAL + ":" if closing and " waits on #" in errs[0] else "tools/closing_issues.py cannot read a manifest:")
        for e in errs:
            print(f"  ✗ {e}")
        return 1
    print(f"✓ no manifest row waits on an issue this change closes ({len(closing)} closed"
          f"{': ' + ', '.join(f'#{n}' for n in sorted(closing)[:12]) if closing else ''}; {len(rows)} waiting rows read)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
