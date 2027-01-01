#!/usr/bin/env python3
"""Where do this project's agent sessions actually spend tool-output tokens?

Replays every tool_use / tool_result pair out of the Claude Code transcripts for
this project and attributes each result byte to the tool that produced it.

This exists because R41 states kill criteria in terms of these
numbers ("if doc-orientation spend has not fallen below 6% within 20 post-change
sessions..."), and a criterion nobody can re-run is an assertion, not a
criterion. Run this to re-run it.

    tools/session_replay/replay.py                # both populations
    tools/session_replay/replay.py --main-only    # main tree, no worktrees
    tools/session_replay/replay.py --since 2026-08-09   # after a change landed

Tokens are estimated as bytes/4, the same convention as R39 and
benchmark/def_quality.sh. It is an estimate; the ratios are what the criteria
are written against, and those are stable under it.
"""

# own tree: it reads recorded commands, and runs none.
import argparse
import collections
import glob
import json
import os
import re
import subprocess
import sys

PROJECT_GLOB = "~/.claude/projects/*[Bb]litz*/*.jsonl"


def main_dir():
    """The transcripts' folder of this checkout's main tree, whoever cloned it and
    where: Claude Code names it by the path, each character that isn't a letter or
    a digit written as a dash. A linked worktree answers with its main tree's."""
    here = os.path.dirname(os.path.abspath(__file__))
    asked = subprocess.run(
        ["git", "-C", here, "rev-parse", "--path-format=absolute", "--git-common-dir"],
        capture_output=True, text=True)
    if asked.returncode != 0:
        sys.exit("replay.py: not in a git checkout, so its main tree is not known: " + asked.stderr.strip())
    common = asked.stdout.strip()
    name = re.sub(r"[^A-Za-z0-9]", "-", os.path.dirname(common))
    return os.path.expanduser("~/.claude/projects/" + name)


# Command families, matched against the command with wrappers stripped. Order
# matters: the first match wins.
BUCKETS = [
    ("blz check / rebuild",  r"^(\./)?(blitz\.sh|blz|bin/blz)\s+(check|rebuild|test|recover)"),
    ("blz other subcommand", r"^(\./)?(blitz\.sh|blz|bin/blz)\b"),
    ("compiler direct",      r"^(\./)?build/blitzc\w*"),
    ("bgrep",                r"^bgrep\b"),
    ("grep / rg",            r"^(grep|rg|egrep|fgrep)\b"),
    ("git",                  r"^git\b"),
    ("python3 inline",       r"^python3?\b"),
    ("read-ish file ops",    r"^(cat|head|tail|sed|awk|less)\b"),
    ("list/stat/find",       r"^(ls|find|stat|wc|du|tree)\b"),
    ("mutate fs",            r"^(cp|mv|rm|mkdir|chmod|ln|touch)\b"),
    ("diff/cmp",             r"^(diff|cmp)\b"),
    ("shell builtins",       r"^(echo|printf|for|while|if|set|export|true|:)\b"),
    ("test harness / .sh",   r"^(\./)?(tools|test|benchmark)/\S+\.sh\b"),
]

WRAPPER = re.compile(
    r"^\s*(?:cd\s+\S+\s*&&\s*|timeout\s+\d+\s+|[A-Z_]+=\S+\s+|sudo\s+|nohup\s+)+")

DOCISH = re.compile(r"docs/|\.md\b|CLAUDE\.md|ROADMAP|SESSION_HANDOFF|SYNTAX|STDLIB|INTERACTIONS")


def content_len(c):
    if isinstance(c, str):
        return len(c)
    if isinstance(c, list):
        return sum(len(b.get("text", "")) if isinstance(b, dict) else 0 for b in c)
    return 0


def core(cmd):
    """First real command, wrappers (cd/timeout/env/sudo) stripped."""
    c = cmd.strip().lstrip("(").strip()
    prev = None
    while prev != c:
        prev, c = c, WRAPPER.sub("", c)
    return c


def load(paths, since):
    """-> (per_tool, bash_rows, read_rows, n_sessions)"""
    per_tool = collections.defaultdict(lambda: [0, 0])   # calls, chars
    bash, reads, sessions = [], [], 0
    for path in paths:
        calls, used = {}, False
        for line in open(path, encoding="utf-8", errors="replace"):
            try:
                ev = json.loads(line)
            except Exception:
                continue
            if since:
                ts = ev.get("timestamp") or ""
                if ts and ts[:10] < since:
                    continue
            c = (ev.get("message") or {}).get("content")
            if not isinstance(c, list):
                continue
            for b in c:
                if not isinstance(b, dict):
                    continue
                if b.get("type") == "tool_use":
                    calls[b.get("id")] = (b.get("name"), b.get("input") or {})
                elif b.get("type") == "tool_result":
                    tool, inp = calls.get(b.get("tool_use_id"), ("<unmatched>", {}))
                    n = content_len(b.get("content"))
                    per_tool[tool][0] += 1
                    per_tool[tool][1] += n
                    used = True
                    if tool == "Bash":
                        bash.append((inp.get("command", ""), n))
                    elif tool == "Read":
                        reads.append((inp.get("file_path", "?"), n,
                                      bool(inp.get("offset") or inp.get("limit"))))
        if used:
            sessions += 1
    return per_tool, bash, reads, sessions


def report(label, per_tool, bash, reads, sessions):
    total = sum(v[1] for v in per_tool.values())
    if total == 0:
        print(f"\n### {label}: no tool output found")
        return
    k = lambda n: n / 4 / 1000
    print(f"\n{'='*66}\n{label}: {sessions} sessions, "
          f"{sum(v[0] for v in per_tool.values())} tool results, {k(total):.0f}k tokens\n{'='*66}")

    print(f"\n{'tool':<22}{'calls':>7}{'ktok':>9}{'share':>8}")
    for tool, (n, ch) in sorted(per_tool.items(), key=lambda kv: -kv[1][1])[:8]:
        print(f"{str(tool):<22}{n:>7}{k(ch):>9.1f}{100*ch/total:>7.1f}%")

    # --- the four numbers the kill criteria are written against -------------
    def bsum(pred):
        return sum(n for c, n in bash if pred(c))
    search = bsum(lambda c: re.search(r"^\s*(grep|rg|egrep|fgrep|bgrep)\b", c))
    bg = bsum(lambda c: re.search(r"^\s*bgrep\b", c))
    orient = bsum(lambda c: re.search(r"\b(head|tail|ls)\b", c) and DOCISH.search(c))
    span = bsum(lambda c: re.search(r"^\s*sed -n", c) and DOCISH.search(c))
    by_file = collections.Counter(f for f, _, _ in reads)
    rere = sum(n for f, n, _ in reads if by_file[f] > 1)
    ranged = sum(1 for _, _, r in reads if r)

    print(f"\n{'KILL-CRITERION METRIC':<34}{'ktok':>9}{'share':>8}")
    for name, v in (("doc orientation (head/ls on md)", orient),
                    ("targeted doc spans (sed -n)", span),
                    ("Read re-reads (same file again)", rere),
                    ("all code search", search),
                    ("  of which bgrep", bg)):
        print(f"{name:<34}{k(v):>9.1f}{100*v/total:>7.1f}%")
    print(f"{'Reads using offset/limit':<34}{ranged:>9}{100*ranged/max(1,len(reads)):>7.0f}%")

    # --- purpose-built tool adoption ---------------------------------------
    print("\nadoption of the purpose-built verbs:")
    for name, pat in (("bgrep --def/--head", r"^\s*bgrep\b.*(--def|--symbol|--head)"),
                      ("bgrep --outline", r"^\s*bgrep\b.*--outline"),
                      ("bgrep --section", r"^\s*bgrep\b.*--section"),
                      ("bgrep --body/--in", r"^\s*bgrep\b.*(--body|--in\b)"),
                      ("graph query", r"graph\s+query"),
                      ("graph query body", r"graph\s+query\s+\S+\s+body\b")):
        rx = re.compile(pat)
        hits = [(c, n) for c, n in bash if rx.search(c)]
        print(f"  {name:<20}{len(hits):>4} calls{k(sum(n for _, n in hits)):>8.1f}k tok")

    # --- Bash by command family --------------------------------------------
    assigned, rows = set(), []
    for name, pat in BUCKETS:
        rx = re.compile(pat)
        sel = [(i, n) for i, (c, n) in enumerate(bash)
               if i not in assigned and rx.search(core(c))]
        assigned |= {i for i, _ in sel}
        if sel:
            rows.append((name, len(sel), sum(n for _, n in sel)))
    rest = [(c, n) for i, (c, n) in enumerate(bash) if i not in assigned]
    rows.append(("(composite / unclassified)", len(rest), sum(n for _, n in rest)))
    bt = sum(r[2] for r in rows) or 1
    print(f"\nBash by family ({len(bash)} calls, {k(bt):.0f}k tokens):")
    for name, cnt, ch in sorted(rows, key=lambda r: -r[2])[:8]:
        print(f"  {name:<28}{cnt:>5} calls{k(ch):>8.1f}k{100*ch/bt:>7.1f}%")

    # The finding that kills naive hooks: expensive Bash is COMPOSITE.
    simple = sum(1 for c, _ in bash if not re.search(r"[|;&<>\n`]|\$\(", c))
    print(f"\n  simple (single, unpiped) commands: {simple}/{len(bash)} "
          f"= {100*simple/max(1,len(bash)):.0f}%  "
          f"-- a hook matching whole commands can reach no more than this")


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--main-only", action="store_true",
                    help="skip worktree sessions (they are a separate population)")
    ap.add_argument("--since", metavar="YYYY-MM-DD",
                    help="only events on or after this date")
    ap.add_argument("--split", action="store_true",
                    help="report main tree and worktrees separately as well")
    a = ap.parse_args()

    all_paths = sorted(glob.glob(os.path.expanduser(PROJECT_GLOB)))
    main_at = main_dir()
    main_paths = [p for p in all_paths if os.path.dirname(p) == main_at]
    wt_paths = [p for p in all_paths if os.path.dirname(p) != main_at]
    if not all_paths:
        print("no transcripts found under " + PROJECT_GLOB, file=sys.stderr)
        return 2

    if a.main_only:
        report("MAIN TREE", *load(main_paths, a.since))
        return 0
    if a.split:
        report("MAIN TREE", *load(main_paths, a.since))
        report("WORKTREES", *load(wt_paths, a.since))
    report("COMBINED", *load(all_paths, a.since))
    return 0


if __name__ == "__main__":
    sys.exit(main())
