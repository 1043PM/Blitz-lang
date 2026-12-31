#!/usr/bin/env python3
"""Every cycle of the parser's calls enters a level (src/parser_depth.blz).

The parser reads what is nested by calling itself, a frame of the compiler's
stack each time, and Parser_deeper is what bounds how often. A production that
calls back into the grammar by a way that asks nobody is a segmentation fault at
some depth, and nothing else shows it: the programs people write are not deep.

A function GUARDS when it calls Parser_deeper before it calls any function of a
cycle. The rule: no cycle of the calls between the functions of src/parser*.blz
is reached from Parser_parseProgram but through a function that guards it, or
after a call of Parser_check_depth in the same function, which asks a finished
part of the tree. So it covers the grammar, and the walks that the parser makes
over what it has just read.

It reads src/parser*.blz alone: a walk of another file that the parser called
before Parser_check_depth would not be seen.

Usage: lint_parser_cycles.py [src folder] | --self-test
"""
import glob
import os
import re
import sys

DECL = re.compile(r"^(?:pub )?fn (\w+)\(", re.M)
CALL = re.compile(r"\b(\w+)\(")
ROOT = "Parser_parseProgram"
# A cycle that enters no level, and why it may: the function named and its reason.
FREE = {
    "Parser_inject_prelude": "it parses the prelude's modules, and a file of std/ is given no prelude; each file is parsed once, so it is no deeper than the prelude has modules",
    "Ty_of_node": "it walks a type, which Parser_parseTypeExpr alone reads, a level each",
}
# What reads a line and says nothing: comments, and the text of strings.
QUIET = re.compile(r'"(?:\\.|[^"\\])*"|//[^\n]*')


def functions(text):
    """name -> the names it calls, in order, of the functions declared at column 1."""
    out = {}
    for m in DECL.finditer(text):
        end = re.compile(r"^end$", re.M).search(text, m.end())
        body = text[text.index("\n", m.end()):end.start() if end else len(text)]
        out[m[1]] = CALL.findall(QUIET.sub('""', body))
    return out


def cycles(calls):
    """The strongly connected groups of `calls` that a call can go round in."""
    index, low, on, stack, out = {}, {}, set(), [], []
    for root in calls:
        if root in index:
            continue
        work = [(root, iter(calls[root]))]
        index[root] = low[root] = len(index)
        stack.append(root)
        on.add(root)
        while work:
            node, rest = work[-1]
            step = next((c for c in rest if c in calls and (c not in index or c in on)), None)
            if step is None:
                work.pop()
                if work:
                    low[work[-1][0]] = min(low[work[-1][0]], low[node])
                if low[node] == index[node]:
                    group = []
                    while not group or group[-1] != node:
                        group.append(stack.pop())
                        on.discard(group[-1])
                    if len(group) > 1 or node in calls[node]:
                        out.append(sorted(group))
            elif step in index:
                low[node] = min(low[node], index[step])
            else:
                index[step] = low[step] = len(index)
                stack.append(step)
                on.add(step)
                work.append((step, iter(calls[step])))
    return out


def judge(text, root=ROOT):
    """(the functions that guard, the cycles reached that no guard is on)."""
    calls = functions(text)
    in_cycle = {f for group in cycles(calls) for f in group}
    guards = set()
    for name, called in calls.items():
        first = next((c for c in called if c == "Parser_deeper" or c in in_cycle), None)
        if first == "Parser_deeper":
            guards.add(name)
    # What each calls before it has the depth checked.
    early = {f: c[:c.index("Parser_check_depth")] if "Parser_check_depth" in c else c for f, c in calls.items()}
    reached, todo = set(), [root]
    while todo:
        f = todo.pop()
        if f in early and f not in reached:
            reached.add(f)
            todo += early[f]
    left = {f: [c for c in early[f] if c not in guards] for f in reached if f not in guards and f not in FREE}
    return guards & reached, cycles(left)


def self_test():
    top = "fn Parser_parseProgram(p: i64)\n    a(p)\nend\n"
    fine = top + 'fn a(p: i64)\n    if Parser_deeper(p) return end\n    b(p)\nend\nfn b(p: i64)\n    a(p)   // b(p)\n    say("b(p)")\nend\n'
    cases = [
        ("a cycle by a guard", fine, 0),
        ("a second way round", fine.replace("say(", "c(") + "fn c(p: i64)\n    d(p)\nend\nfn d(p: i64)\n    a(p)\n    c(p)\nend\n", 1),
        ("one that nothing calls", fine + "fn c(p: i64)\n    d(p)\nend\nfn d(p: i64)\n    c(p)\nend\n", 0),
        ("a walk after the check", fine.replace("say(", "Parser_check_depth(p)\n    w(") + "fn w(p: i64)\n    w(p)\nend\n", 0),
        ("a walk before the check", fine.replace("say(", "w(p)\n    Parser_check_depth(") + "fn w(p: i64)\n    w(p)\nend\n", 1),
        ("a guard that asks after it called", top + "fn a(p: i64)\n    b(p)\n    if Parser_deeper(p) return end\nend\nfn b(p: i64)\n    a(p)\nend\n", 1),
    ]
    bad = [name for name, text, want in cases if len(judge(text)[1]) != want]
    for name in bad:
        print(f"✗ lint_parser_cycles self-test: {name}")
    if not bad:
        print(f"✓ lint_parser_cycles self-test: {len(cases)} sets of calls judged")
    return 1 if bad else 0


def main():
    if sys.argv[1:] == ["--self-test"]:
        return self_test()
    src = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "src")
    text = ""
    for path in sorted(glob.glob(os.path.join(src, "parser*.blz"))):
        if not path.endswith("_test.blz"):
            with open(path, encoding="utf-8") as f:
                text += f.read() + "\n"
    guards, left = judge(text)
    if not guards:
        print("✗ no function of the parser calls Parser_deeper: nothing bounds how deep it goes")
        return 1
    for group in left:
        print("✗ the parser can call round by " + ", ".join(group) + " and enter no level:")
        print("    one of them has to call Parser_deeper before it calls on (src/parser_depth.blz)")
    if left:
        return 1
    print(f"✓ every cycle of the parser's calls enters a level: {', '.join(sorted(guards))}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
