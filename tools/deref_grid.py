#!/usr/bin/env python3
"""The grid of `*e`: every position it stands in, crossed with what `e` is.

    tools/deref_grid.py <blitzc> [--jobs N] [--only TEXT] [--keep DIR]

Each cell is one program. `*` is defined on a pointer to a type that has values
(T044, src/tc_operators.blz), so a cell's verdict follows from its kind alone:

  - `*i64` compiles, links and runs, and prints the position's value where the
    position prints one;
  - every other kind is rejected with T044 and nothing else, once.

PLAIN positions hold `e` in a binding of the kind. GENERIC positions reach it
through a type parameter: in `generic fn`, `*x`, `x.f`, `x[i]` and `x?` have a
type only in an instance, where a kind is judged as a plain one is. A position
whose verdict differs says so in its own row (`ptr=`, `bad=`), with the reason.
A compiler crash, a cell gcc refuses and a diagnostic reported twice all fail.

A new position is one `P(...)` row: it is then asked of every kind. Run by
test/api_test_deref_grid.sh, which also runs it on a compiler whose T044 is off.
"""
import argparse
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.environ["BLITZ_HOME"] = REPO  # The library of this tree, whatever the caller's shell says.
CODE = re.compile(r"\b((?:E_[A-Z_]+|[TLVCNR]\d{3}|E\d{3})(?:-[A-Z])?): ")

PRE = """struct S
    x: i64
end
enum Color
    Red
    Blue
end
union U
    A(i64)
    B
end
machine M
    state On
    state Off terminal
    on stop: On -> Off
end
fn mk(x: i64) -> Result<i64>
    return Ok(x)
end
fn id(x: i64) -> i64
    return x
end
fn run1(f: fn(i64) -> i64) -> i64
    return f(1)
end
"""

# kind -> (type, initializer). `cell` is an i64 holding 3, `a` the arena.
KINDS = {
    "*i64": ("*i64", "&cell"),
    "i64": ("i64", "3"),
    "f64": ("f64", "1.5"),
    "bool": ("bool", "true"),
    "enum": ("Color", "Color.Red"),
    "struct": ("S", "S { x: 1 }"),
    "union": ("U", "U.A(1)"),
    "machine": ("M", "M { state: M.On }"),
    "string": ("string", '"ab"'),
    "Vec<i64>": ("Vec<i64>", "Vec.new(a, 4)"),
    "Result<i64>": ("Result<i64>", "mk(3)"),
    "*void": ("*void", "null"),
    "ptr": ("ptr", "&cell"),
}

ROWS = []


def P(name, body, decls="", out=None, ptr=None, bad=("T044",), points_at=None, init=None):
    """One position. In @body and @decls, `{K}` is the kind's type; @body is the
    statements of a function that binds `e`, `cell` and `a`. @out: what the
    pointer's cell prints; @ptr: the codes it is rejected with instead of
    running; @bad: those of every other kind; @points_at, @init: a pointer row
    whose pointer is to another type than i64, and what `e` is bound to."""
    ROWS.append((name, body, decls, out, ptr, bad, points_at, init))


# ── targets ──────────────────────────────────────────────────────────────────
SHOW = "\nprintln(cell)"
P("*e = v", "*e = 7" + SHOW, out="7")
P("*e = v, after a line that ends in a value", "const k: i64 = cell\n*e = k + 1" + SHOW, out="4")
P("*(e) = v", "*(e) = 7" + SHOW, out="7")
P("**p = v, p: *K", "mut p: *{K} = &e\n**p = 7" + SHOW, out="7")
P("**e = v", "**e = 7", ptr=("T044",))                     # `*e` is the i64
P("*e += v", "*e += 7", ptr=("E_COMPOUND_ASSIGN",), bad=("E_COMPOUND_ASSIGN",))
# A `const` value protects what it names to any depth, through `*` as through `.`.
P("*h.f = v, h const", "const h = H { f: e }\n*h.f = 7" + SHOW, "struct H\n    f: {K}\nend\n", ptr=("E_ASSIGN_CONST",))
P("*h.f = v, h mut", "mut h = H { f: e }\n*h.f = 7" + SHOW, "struct H\n    f: {K}\nend\n", out="7")
# A `const` that IS a pointer names the pointer, so writing what it points to
# through `&c` stays legal.
P("**p = v, p = &c, c a const K", "const c: {K} = e\nconst p = &c\n**p = 7" + SHOW, out="7")
P("(*e)[0] = v", "(*e)[0] = 7\nprintln((*e)[0])", out="7", points_at="Vec<i64>", init="filled(a)", bad=("T044", "T044"))  # two `*e`
P("*f() = v", "*me(e) = 7" + SHOW, "fn me(x: {K}) -> {K}\n    return x\nend\n", out="7")
P("*v[i] = v", "mut v: Vec<{K}> = Vec.new(a, 1)\nv.push(e)\n*v[0] = 7" + SHOW, out="7")
P("*e = v, in a closure, e captured",
  "println(run1(fn(i: i64) -> i64\n    *e = i\n    return 5\nend))" + SHOW, out="5 1")
P("*e = v, in a closure, e its parameter", "on(e, fn(q: {K})\n    *q = 7\nend)" + SHOW,
  "fn on(x: {K}, f: fn({K}))\n    f(x)\nend\n", out="7")
P("*self.f = v, in a method", "mut h = H { f: e }\nh.poke()" + SHOW,
  "struct H\n    f: {K}\nend\nprotocol Poke\n    fn poke(self: *Self)\nend\nimplement Poke for H\n"
  "    fn poke(self: *H)\n        *self.f = 7\n    end\nend\n", out="7")
P("*e = v, in a nested block", "for i in 0 .. 1\n    if i == 0\n        *e = 7\n    end\nend" + SHOW, out="7")

# ── values ───────────────────────────────────────────────────────────────────
P("const x: i64 = *e", "const x: i64 = *e\nprintln(x)", out="3")
P("const x = *e", "const x = *e\nprintln(x)", out="3")
P("x = *e", "mut x: i64 = 0\nx = *e\nprintln(x)", out="3")
P("*e + 1", "println(*e + 1)", out="4")
P("*e == 3", "if *e == 3\n    println(1)\nend", out="1")
P("-*e", "println(-*e)", out="-3")
P("&*e", "const q: *i64 = &*e\nprintln(*q)", out="3")
P("**e", "const q: i64 = **e\nprintln(q)", ptr=("T044",))  # `*e` is the i64
P("g(*e)", "println(id(*e))", out="3")
P("println(*e)", "println(*e)", out="3")
P("f-string", 'println(f"{*e}")', out="3")
P("0 .. *e", "for i in 0 .. *e\n    println(i)\nend", out="0 1 2")
P("match *e", "match *e\n    case 3 => println(1)\n    case _ => println(2)\nend", out="1")
P("defer println(*e)", "defer println(*e)", out="3")
P("checked(*e + 1)", "println(checked(*e + 1) ?? 0)", out="4")
P("wrapping(*e + 1)", "println(wrapping(*e + 1))", out="4")
P("*e |> f()", "println(*e |> id())", out="3")
P("struct literal's field", "const s = S { x: *e }\nprintln(s.x)", out="3")
P("*h.f", "const h = H { f: e }\nprintln(*h.f)", "struct H\n    f: {K}\nend\n", out="3")
P("v[*e]", "mut v: Vec<i64> = Vec.filled(a, 4, 9)\nprintln(v[*e])", out="9")
P("with arena(*e)", "with arena(*e) as w\n    println(1)\nend", out="1")
P("(*e).x", "println((*e).x)", out="1", points_at="S", init="S { x: 1 }")
P("(*e).m()", "(*e).push(2)\nprintln((*e).length)", out="2", points_at="Vec<i64>", init="filled(a)", bad=("T044", "T044"))  # two `*e`
P("return *e", "println(rd(e))", "fn rd(e: {K}) -> i64\n    return *e\nend\n", out="3")
P("closure's return *e", "println(run1(fn(i: i64) -> i64 return *e end))", out="3")
P("require", "println(rd(e))", "fn rd(e: {K}) -> i64\n    require *e > 0\n    return 1\nend\n", out="1")
P("ensure old(*e)", "println(rd(e))",
  "fn rd(e: {K}) -> i64\n    ensure old(*e) == 3\n    return 1\nend\n", out="1")
P("invariant", "const h = H { f: e }\nprintln(one(h))",
  "struct H\n    f: {K}\n    invariant *f > 0\nend\nfn one(h: H) -> i64\n    return 1\nend\n", out="1")
P("*e ?? 1", "println(*e ?? 1)", ptr=("E_COALESCE_LHS",))  # an i64 is never missing
P("_ = *e", "_ = *e", ptr=("E_DISCARD_TYPE",))             # an i64 is no Result
P("*e, as a statement", "if true\n    println(1)\nend\n*e", ptr=("E_EXPR_STMT",), bad=("E_EXPR_STMT", "T044"))

# ── through a type parameter ─────────────────────────────────────────────────
H = "struct H\n    f: {K}\nend\n"


def G(name, sig, stmt, call, decls="", **kw):
    P("generic " + name, call, decls + "generic fn g<T>(%s\n    %s\nend\n" % (sig, stmt), **kw)


G("*x = v", "x: T)", "*x = 7", "g<{K}>(e)" + SHOW, out="7")
G("**x = v", "x: T)", "**x = 7", "mut m: {K} = e\ng<*{K}>(&m)" + SHOW, out="7")
G("*x.f = v", "x: T)", "*x.f = 7", "g<H>(H {{ f: e }})" + SHOW, H, out="7")
G("*b.v = v, b: *Box<T>", "b: *Box<T>)", "*b.v = 7", "mut b = Box<{K}> {{ v: e }}\ng<{K}>(&b)" + SHOW,
  "generic struct Box<T>\n    v: T\nend\n", out="7")
G("*x", "x: T) -> i64", "return *x", "println(g<{K}>(e))", out="3")
G("**x", "x: T) -> i64", "return **x", "println(g<*{K}>(&e))", out="3")
G("*(*x)", "x: T) -> i64", "const y: i64 = *(*x)\n    return y", "println(g<*{K}>(&e))", out="3")
G("*x.f", "x: T) -> i64", "return *x.f", "println(g<H>(H {{ f: e }}))", H, out="3")
G("*x.f, x: *T", "x: *T) -> i64", "return *x.f", "const h = H {{ f: e }}\nprintln(g<H>(&h))", H, out="3")
G("*x[i]", "x: T, i: i64) -> i64", "return *x[i]",
  "mut v: Vec<{K}> = Vec.new(a, 1)\nv.push(e)\nprintln(g<Vec<{K}>>(v, 0))", out="3")
G("*x?", "x: T) -> Result<i64>", "return Ok(*x?)", "const r: Result<{K}> = Ok(e)\nprintln(g<Result<{K}>>(r) ?? 0)", out="3")
G("*x + 1", "x: T) -> i64", "return *x + 1", "println(g<{K}>(e))", out="4")
G("*x + *x", "x: T) -> i64", "return *x + *x", "println(g<{K}>(e))", out="6")
G("-*x", "x: T) -> i64", "return -*x", "println(g<{K}>(e))", out="-3")
G("*x > 0", "x: T) -> bool", "return *x > 0", "println(g<{K}>(e))", out="true")
G("const y = *x", "x: T) -> i64", "const y = *x\n    return y + 1", "println(g<{K}>(e))", out="4")
G("println(*x)", "x: T)", "println(*x)", "g<{K}>(e)", out="3")
G("require *x > 0", "x: T) -> i64", "require *x > 0\n    return 1", "println(g<{K}>(e))", out="1")


def program(row, kind):
    name, body, decls, out, ptr, bad, points_at, init = row
    ty, val = KINDS[kind]
    cell = "mut cell: i64 = 3"
    if kind == "*i64" and points_at is not None:
        ty = "*" + points_at
        cell = "mut cell: %s = %s" % (points_at, init)
    generic = name.startswith("generic ")

    def fill(s):
        s = s.replace("{K}", ty)
        return s.replace("{{", "{").replace("}}", "}") if generic else s

    lines = ["const a: *Arena = ambient", cell, "const e: %s = %s" % (ty, val)]
    lines += fill(body).split("\n")
    filled = "fn filled(a: *Arena) -> Vec<i64>\n    mut v: Vec<i64> = Vec.new(a, 1)\n    v.push(1)\n    return v\nend\n"
    head = PRE + (filled if init == "filled(a)" else "") + fill(decls)
    return head + "fn main()\n" + "".join("    %s\n" % l for l in lines) + "end\n"


def expected(row, kind):
    """(codes) it is rejected with, sorted; or the output it prints."""
    _, _, _, out, ptr, bad, _, _ = row
    if kind != "*i64":
        return sorted(bad)
    return sorted(ptr) if ptr is not None else out


def cell(blitzc, work, n, row, kind):
    src = os.path.join(work, "c%d.blz" % n)
    c, exe = src[:-4] + ".c", src[:-4] + ".bin"
    with open(src, "w") as f:
        f.write(program(row, kind))
    r = subprocess.run(["timeout", "60", blitzc, "run", src, c], cwd=REPO, capture_output=True, text=True, errors="replace")
    if r.returncode not in (0, 1):
        return "compiler exit %d" % r.returncode
    if r.returncode == 1:
        lines = [l for l in (r.stdout + r.stderr).splitlines() if "Error at " in l]
        return sorted(m.group(1) for m in (CODE.search(l) for l in lines) if m) or (r.stdout + r.stderr).strip()[:300]
    # The semantic flags every compile of emitted C carries (tools/cflags.sh).
    cc = subprocess.run(["bash", "-c", '. tools/cflags.sh; exec gcc $BLZ_CSEM -w -O0 -I lib "$1" -o "$2" -lm', "cc", c, exe],
                        cwd=REPO, capture_output=True, text=True)
    if cc.returncode != 0:
        m = re.search(r"error: (.*)", cc.stderr)
        return "gcc refuses the generated C: " + (m.group(1) if m else cc.stderr[:200])
    x = subprocess.run(["timeout", "20", exe], capture_output=True, text=True, errors="replace")
    os.remove(exe)
    if x.returncode != 0:
        return "exit %d: %s" % (x.returncode, (x.stdout + x.stderr).strip()[:200])
    return " ".join(x.stdout.split())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("blitzc")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--only", default="", help="positions whose name contains this text")
    ap.add_argument("--keep", default="", help="write the programs here and leave them")
    args = ap.parse_args()
    blitzc = os.path.abspath(args.blitzc)
    jobs = [(row, k) for row in ROWS if args.only in row[0] for k in KINDS]
    if args.keep:
        os.makedirs(args.keep, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="blitz-deref-grid.") as tmp, ThreadPoolExecutor(args.jobs) as ex:
        got = list(ex.map(lambda j: cell(blitzc, args.keep or tmp, j[0], *j[1]), enumerate(jobs)))
    wrong = 0
    for n, ((row, kind), g) in enumerate(zip(jobs, got)):
        want = expected(row, kind)
        if g != want:
            wrong += 1
            print("✗ c%d  %s  ×  %s: expected %s, got %s" % (n, row[0], kind, want, g))
    ran = sum(1 for (row, k), g in zip(jobs, got) if isinstance(g, str) and g == expected(row, k))
    print("deref grid: %d cells (%d positions x %d kinds), %d run, %d rejected as expected, %d wrong"
          % (len(jobs), len(jobs) // len(KINDS), len(KINDS), ran, len(jobs) - ran - wrong, wrong))
    sys.exit(1 if wrong or not jobs else 0)


main()
