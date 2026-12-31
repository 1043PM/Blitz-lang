#!/usr/bin/env python3
"""Would this hook ever have fired? Ask before building it, not after.

Replays every historical Bash command from this project's agent transcripts
through a candidate PreToolUse hook and reports how many it would intercept,
plus WHY the rest passed.

    tools/session_replay/hook_replay.py path/to/candidate-hook.py

WHY THIS EXISTS
  Two PreToolUse hooks were built here and both deleted. The first (grep ->
  bgrep) intercepted 0 of 626 searcher commands; the proposed second (head ->
  bgrep --outline) would have intercepted 5 of 425. Neither was a tuning miss:
  an agent's expensive Bash is overwhelmingly COMPOSITE -- multi-line scripts
  and pipelines -- and a hook can only safely rewrite a whole simple command.
  A `head` feeding a pipe cannot become a JSON document at all.

  Both numbers took minutes to obtain and would have saved the building. Run
  this first. If the fire count is not worth a permanent gate, the answer is
  documentation (which measurably works here -- see R41) or
  nothing.

CONTRACT
  The candidate must behave like a Claude Code PreToolUse hook: read the
  payload JSON on stdin, write a decision object to stdout to intercept, and
  write nothing to let the call through. Exit code is ignored, matching the
  harness.
"""

import argparse
import collections
import glob
import json
import os
import re
import subprocess
import sys

PROJECT_GLOB = "~/.claude/projects/*blitz*/*.jsonl"


def bash_commands(paths):
    out = []
    for path in paths:
        for line in open(path, encoding="utf-8", errors="replace"):
            try:
                ev = json.loads(line)
            except Exception:
                continue
            c = (ev.get("message") or {}).get("content")
            if not isinstance(c, list):
                continue
            for b in c:
                if (isinstance(b, dict) and b.get("type") == "tool_use"
                        and b.get("name") == "Bash"):
                    cmd = (b.get("input") or {}).get("command")
                    if cmd:
                        out.append(cmd)
    return out


def shape(cmd):
    s = cmd.strip()
    if "\n" in s:
        return "multi-line script"
    if re.search(r"\bfor\b.*\bdo\b", s):
        return "for-loop"
    if "|" in s:
        return "pipeline"
    if "&&" in s or ";" in s:
        return "chained"
    if ">" in s or "<" in s:
        return "redirect"
    return "SIMPLE (a hook can reach this)"


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("hook", help="the candidate hook script")
    ap.add_argument("--filter", metavar="REGEX", default="",
                    help="only replay commands matching this (e.g. '^\\s*head\\b')")
    ap.add_argument("--root", default=os.getcwd(),
                    help="CLAUDE_PROJECT_DIR the hook should see")
    ap.add_argument("--show", type=int, default=10, help="sample size to print")
    a = ap.parse_args()

    if not os.path.exists(a.hook):
        print(f"no such hook: {a.hook}", file=sys.stderr)
        return 2

    paths = sorted(glob.glob(os.path.expanduser(PROJECT_GLOB)))
    cmds = bash_commands(paths)
    if a.filter:
        rx = re.compile(a.filter)
        cmds = [c for c in cmds if rx.search(c)]
    if not cmds:
        print("no commands matched the filter", file=sys.stderr)
        return 2

    env = dict(os.environ, CLAUDE_PROJECT_DIR=a.root)
    runner = [sys.executable, a.hook] if a.hook.endswith(".py") else ["bash", a.hook]
    fired, passed = [], []
    for c in cmds:
        payload = json.dumps({"tool_name": "Bash", "cwd": a.root,
                              "tool_input": {"command": c}})
        r = subprocess.run(runner, input=payload, capture_output=True,
                           text=True, errors="replace", env=env, cwd=a.root)
        (fired if r.stdout.strip() else passed).append(c)

    print(f"corpus     : {len(paths)} transcripts, {len(cmds)} commands replayed")
    print(f"WOULD FIRE : {len(fired)}")
    print(f"would pass : {len(passed)}")
    print(f"fire rate  : {100*len(fired)/len(cmds):.1f}%")

    print("\nshape of the commands that PASSED "
          "(is the ceiling the hook's logic, or the corpus?):")
    for k, v in collections.Counter(shape(c) for c in passed).most_common():
        print(f"  {v:5d}  {k}")

    if fired:
        print("\nsample INTERCEPTED:")
        for c in list(dict.fromkeys(fired))[:a.show]:
            print("  FIRE  " + " ".join(c.split())[:100])
    else:
        print("\nNothing intercepted. Before tuning the hook, check the shape table "
              "above:\nif SIMPLE is a small slice, the ceiling is the corpus and no "
              "amount of\nparser work reaches it.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
