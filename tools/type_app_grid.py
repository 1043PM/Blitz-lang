#!/usr/bin/env python3
"""The grid of type applications: a rule on an instantiation is asked wherever the
program makes the instantiation.

    tools/type_app_grid.py <blitzc> [--jobs N] [--only TEXT] [--keep DIR] [--list]

A rule on a type application reads what a generic type is applied to:
`Channel<T>`'s payload must be transit-safe (L007), and no type argument holds an
`Arena` by value (L020). Such a rule is true of the INSTANCE, and a program makes
an instance in many more places than it writes one at the root of an annotation:
in a field, inside another type's arguments, by a call's type argument, by a
generic's body once its parameter is bound, by a generic struct's field, two
templates deep. A rule asked only at some of those is a rule the others get past
(#1148: L007 was asked at the root of a parameter, a return and an annotation,
and at no other).

One program per cell: a ROW (a rule, the generic it reads, an argument it
refuses and one it admits) at a POSITION (one way a program makes the
instantiation — and the only place in the program that does). The cell is the
program with the refused argument: it must be refused with the row's code. Its
CONTROL is the same text with the admitted argument: it must compile, link and
run. A position whose control fails is a generator bug and fails the run.

KNOWN lists the cells that are open, each with the issue that owns it; a row no
cell needs any more fails, so the list cannot go stale. A new rule on a type
application is one row of ROWS, asked at every position; a new way to make an
instantiation is one row of POSITIONS, asked of every rule.
Run by test/api_test_instance_grid.sh.
"""
import argparse
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

IMPORTS = {"Channel": 'import "std/concurrency.blz"\n'}

PRE = """struct S
    n: i64
end
struct Hp
    p: *S
end
struct Hv
    n: i64
end
resource Res
    n: i64
end
fn Res_close(self: *Res)
    println(self.n)
end
union Up
    Some(*S)
    None
end
generic struct Box<A>
    v: A
end
"""

# argument -> an expression of that type, given the arena `a` (a `*Arena`)
VAL = {
    "i64": "7",
    "*S": "S.alloc(a)",
    "Hp": "Hp { p: S.alloc(a) }",
    "Hv": "Hv { n: 7 }",
    "Up": "Up.None",
    "Res": "Res { n: 7 }",
    "Arena": "Arena.new(64)",
    "*Arena": "a",
}

# (code, generic, refused argument, admitted argument, what the row asks)
ROWS = [
    ("L007", "Channel", "*S", "i64", "a channel of raw pointers"),
    ("L007", "Channel", "Hp", "Hv", "a channel of a struct that holds a pointer"),
    ("L007", "Channel", "Up", "Hv", "a channel of a union with a pointer payload"),
    ("L007", "Channel", "Res", "Hv", "a channel of a resource"),
    ("L020", "Vec", "Arena", "*Arena", "a Vec of arenas by value"),
]

# position -> (declarations, statements of `fn run(a: *Arena)`), over:
#   {G} the generic, {X} its argument, {P} = {G}<{X}>, {K} = {G}.new(a, 2), {V} a value of {X}
POSITIONS = {
    # written at the root of a declared type
    "an annotation": ("", "mut c: {P} = {K}"),
    "a parameter": ("fn f(c: {P})\n    println(1)\nend", ""),
    "a parameter, behind a pointer": ("fn f(c: *{P})\n    println(1)\nend", ""),
    "a return": ("fn mk(a: *Arena) -> {P}\n    return {K}\nend", ""),
    # written in a declaration's member
    "a struct's field": ("struct W\n    c: {P}\nend", ""),
    "a union's payload": ("union W\n    Has({P})\n    Not\nend", ""),
    "a resource's field": ("resource W\n    c: {P}\nend\nfn W_close(self: *W)\n    println(1)\nend", ""),
    "a generic struct's field": ("generic struct W<B>\n    c: {P}\n    b: B\nend", ""),
    # written inside another type's arguments
    "inside Vec<…>": ("", "mut v: Vec<{P}> = Vec.new(a, 2)"),
    "inside Result<…>": ("fn mk(a: *Arena) -> Result<{P}>\n    return Ok({K})\nend", ""),
    "inside a user generic": ("fn f(b: *Box<{P}>)\n    println(1)\nend", ""),
    "inside a closure's type": ("fn f(g: fn({P}) -> i64)\n    println(1)\nend", ""),
    "a closure's parameter": ("fn each(g: fn(*{P}) -> i64) -> i64\n    return 1\nend",
                              "println(each(fn(c: *{P}) -> i64\n        return 1\n    end))"),
    # made with no type written for it
    "a call's type argument": ("", "mut c = {G}_new<{X}>(a, 2)"),
    "a call's result, bound with no annotation": ("fn mk(a: *Arena) -> {P}\n    return {K}\nend", "mut c = mk(a)"),
    "a test block": ('test "t"\n    mut b = Arena.new(4096)\n    defer b.destroy()\n    const a: *Arena = &b\n    mut c = {G}_new<{X}>(a, 2)\n    assertEq(1, 1)?\nend', None),
    # made by a generic once its parameter is bound: only the template names {G}
    "a generic's annotation": ("generic fn g<T>(a: *Arena)\n    mut c: {G}<T> = {G}.new(a, 2)\n    println(1)\nend", "g<{X}>(a)"),
    "a generic's return": ("generic fn mk<T>(a: *Arena) -> {G}<T>\n    return {G}.new(a, 2)\nend", "mut c = mk<{X}>(a)"),
    "a generic's call, its own parameter the argument": ("generic fn g<T>(a: *Arena)\n    mut c = {G}_new<T>(a, 2)\n    println(1)\nend", "g<{X}>(a)"),
    "a generic's annotation, the argument deduced": ("generic fn g<T>(x: T) -> T\n    mut b = Arena.new(64)\n    mut c: {G}<T> = {G}.new(&b, 2)\n    b.destroy()\n    return x\nend",
                                                     "const x: {X} = {V}\n    const y: {X} = g(x)"),
    "a generic's annotation, inside another type": ("generic fn g<T>(a: *Arena)\n    mut v: Vec<{G}<T>> = Vec.new(a, 2)\n    println(1)\nend", "g<{X}>(a)"),
    "a generic two templates deep": ("generic fn inner<U>(a: *Arena)\n    mut c: {G}<U> = {G}.new(a, 2)\n    println(1)\nend\n"
                                     "generic fn outer<T>(a: *Arena)\n    inner<T>(a)\nend", "outer<{X}>(a)"),
    "a generic struct's field, by a written instance": ("generic struct W<T>\n    c: {G}<T>\nend\nfn f(w: *W<{X}>)\n    println(1)\nend", ""),
    "a generic struct's field, by a literal": ("generic struct W<T>\n    c: {G}<T>\nend", "mut w = W<{X}> {{ c: {G}.new(a, 2) }}"),
    "a generic struct's field, by a generic's instance": ("generic struct W<T>\n    c: {G}<T>\nend\n"
                                                          "generic fn g<T>(a: *Arena)\n    mut w: W<T> = W<T> {{ c: {G}.new(a, 2) }}\n    println(1)\nend", "g<{X}>(a)"),
    # The application is made by a field of a generic struct that the written
    # type reaches only through two more generic structs' fields.
    "a generic struct's field, three generic structs deep": ("generic struct W<T>\n    c: *{G}<T>\nend\n"
                                                             "generic struct Mid<T>\n    ws: Vec<W<T>>\nend\n"
                                                             "generic struct Top<T>\n    m: *Mid<T>\nend\n"
                                                             "fn f(t: *Top<{X}>)\n    println(1)\nend", ""),
    # The generic struct's own parameter is the application's whole type.
    "a generic struct's argument": ("generic struct Cell<T>\n    v: *T\nend\nfn f(c: *Cell<{P}>)\n    println(1)\nend", ""),
}

# (row regex over "code generic<arg>", position regex, issue) — a cell that is open.
KNOWN = [
]

CODE = re.compile(r"\b(L0\d{2}(?:-[A-Z])?|E_[A-Z_]+|T0\d+|V00\d|C00\d|R00\d|E00\d)\b")


def program(row, pos, arg):
    code, g, bad, good, _ = row
    decls, stmts = POSITIONS[pos]
    fill = {"G": g, "X": arg, "P": "%s<%s>" % (g, arg), "K": "%s.new(a, 2)" % g, "V": VAL[arg]}
    out = [IMPORTS.get(g, "") + PRE.rstrip("\n")]
    if decls:
        out.append(decls.format(**fill))
    if stmts is None:
        return "\n".join(out) + "\n"
    out.append("fn run(a: *Arena)")
    if stmts:
        out.append("    " + stmts.format(**fill))
    out += ["    println(2)", "end", "fn main()", "    mut top = Arena.new(4096)", "    run(&top)", "    top.destroy()", "end"]
    return "\n".join(out) + "\n"


def judge(blitzc, src, text, run):
    """('refused', codes) | ('accepted', detail) — for an accepted program, whether its C links and it runs."""
    with open(src, "w") as f:
        f.write(text)
    c = src[:-4] + ".c"
    env = dict(os.environ, BLITZ_HOME=REPO)
    r = subprocess.run([blitzc, "run", src, c], cwd=os.path.dirname(src), env=env, capture_output=True, text=True, errors="replace", timeout=120)
    if r.returncode != 0 or not os.path.exists(c):
        return "refused", sorted(set(CODE.findall(r.stderr + r.stdout))), (r.stderr + r.stdout).strip().split("\n")[0][:200]
    if not run:
        return "accepted", [], ""
    exe = src[:-4] + ".bin"
    g = subprocess.run(["gcc", "-fwrapv", "-ffp-contract=off", "-w", "-I", os.path.join(REPO, "lib"), c, "-o", exe, "-lm", "-lpthread"],
                       capture_output=True, text=True, timeout=300)
    if g.returncode != 0:
        return "accepted", ["C-REJECTS"], g.stderr.strip().split("\n")[0][:200]
    x = subprocess.run([exe], capture_output=True, text=True, errors="replace", timeout=60, cwd=os.path.dirname(src), env=dict(env, BLITZC=blitzc))
    if x.returncode != 0:
        return "accepted", ["RUN-FAILS"], (x.stderr + x.stdout).strip().split("\n")[-1][:200]
    return "accepted", [], ""


def known(row, pos):
    name = "%s %s<%s>" % (row[0], row[1], row[2])
    for n, (rr, pr, _) in enumerate(KNOWN):
        if re.search(rr, name) and re.search(pr, pos):
            return n
    return None


def cell(job):
    blitzc, work, row, pos = job
    tag = re.sub(r"\W+", "_", "%s_%s_%s__%s" % (row[0], row[1], row[2], pos))
    bad = judge(blitzc, os.path.join(work, tag + ".bad.blz"), program(row, pos, row[2]), False)
    ok = judge(blitzc, os.path.join(work, tag + ".ok.blz"), program(row, pos, row[3]), True)
    return row, pos, bad, ok


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("blitzc")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--only", default="", help="a substring of the row (`L007 Channel<*S>`) or of the position")
    ap.add_argument("--keep", default="")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--matrix", action="store_true", help="print the grid: R refused with the code, r refused otherwise, A accepted")
    args = ap.parse_args()
    blitzc = os.path.abspath(args.blitzc)
    jobs = []
    with tempfile.TemporaryDirectory(prefix="type_app_grid_") as tmp:
        work = args.keep or tmp
        os.makedirs(work, exist_ok=True)
        for row in ROWS:
            for pos in POSITIONS:
                name = "%s %s<%s> @ %s" % (row[0], row[1], row[2], pos)
                if args.only and args.only not in name:
                    continue
                jobs.append((blitzc, work, row, pos))
        with ThreadPoolExecutor(max_workers=args.jobs) as ex:
            res = list(ex.map(cell, jobs))
    fails = []
    cells = {}
    used = set()
    refused = 0
    for row, pos, bad, ok in res:
        name = "[%s %s<%s>] @ [%s]" % (row[0], row[1], row[2], pos)
        if ok[0] != "accepted" or ok[1]:
            fails.append("%s: the CONTROL (%s<%s>) is not a program that runs — %s %s: %s" % (name, row[1], row[3], ok[0], ",".join(ok[1]), ok[2]))
            continue
        k = known(row, pos)
        if bad[0] == "refused" and row[0] in bad[1]:
            refused += 1
            if k is not None:
                fails.append("%s: listed in KNOWN (%s) and refused with %s — drop the row" % (name, KNOWN[k][2], row[0]))
        elif k is not None:
            used.add(k)
        elif bad[0] == "refused":
            fails.append("%s: refused, but not with %s (%s): %s" % (name, row[0], ",".join(bad[1]) or "no code", bad[2]))
        else:
            fails.append("%s: ACCEPTED — %s is never asked of the instantiation this position makes" % (name, row[0]))
        if args.list:
            print("%-8s %s" % ("refused" if bad[0] == "refused" and row[0] in bad[1] else "OPEN", name))
        cells[(row[1] + "<" + row[2] + ">", pos)] = "R" if bad[0] == "refused" and row[0] in bad[1] else ("r" if bad[0] == "refused" else "A")
    if not args.only:
        for n, k in enumerate(KNOWN):
            if n not in used:
                fails.append("KNOWN row %r @ %r (%s) excuses no cell — drop it" % k)
    if not res:
        fails.append("no cell was asked")
    if args.matrix:
        cols = sorted(set(k[0] for k in cells))
        print("%-52s %s" % ("", "  ".join(cols)))
        for pos in POSITIONS:
            if any((c, pos) in cells for c in cols):
                print("%-52s %s" % (pos, "  ".join(cells.get((c, pos), "-").center(len(c)) for c in cols)))
    for f in fails:
        print("FAIL " + f)
    print("%s: %d cells (%d rules on a type application, %d positions), %d refused with the rule's code, %d known open, every control runs"
          % ("FAILED" if fails else "ok", len(res), len(set(r[0] for r in res)), len(set(r[1] for r in res)), refused, len(used)))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
