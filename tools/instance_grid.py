#!/usr/bin/env python3
"""The differential grid of generic bodies: an instance gets the verdict the same
body gets with the type written out.

    tools/instance_grid.py <blitzc> [--jobs N] [--run] [--part TEXT] [--leaf TEXT] [--keep DIR]

For each PART of a value (`x`, `*x`, `x.f`, `x[0]`, `x?`, ...) and each LEAF type
that part can have, one program holds every RULE of the expression checker as one
function: `generic fn g7<T>(x: T, ...)`, its statement on the line below it, and
its one instantiation. The MONOMORPHIC program is the same text with the type
written in — `fn g7(x: H, ...)` — so it is derived, never restated, and has the
same lines. A cell agrees when both compilers' answers carry the same diagnostic
codes on that line. With --run, the cells both accept are compiled into one
program of each kind and executed, and what each prints — a value, or the stop
that ends it — must agree too.

The rules that write (WRITES) are asked again of each CALLER: the storage the part
is read from bound by `mut` and by `const`, handed directly and through a function
that forwards its parameter, and written by the body through its own name or
through a local that holds it (ALIASES: `const y = x`, `mut y = x`, two bindings
deep, `const q = &part`, a copy of what it points to), or after it has left the
body's bindings and come back: returned by a call, held by a literal, a Result's
payload, a Vec's element. Every caller must be accepted both ways in some cell, or
it asks nothing. On a `const` caller the truth is execution: a cell both
spellings accept must leave what the caller prints of its storage as a run that
makes no call prints it, whichever spelling it is. Every caller is in the program
of its part and leaf — its rules functions of their own, its storage a block of
`main` that GRP selects — so a part and a leaf are two compiles, whatever the
number of callers.

A truth-column hole that is open is listed in TRUTH_KNOWN with the issue or debt
that owns it. What differs on purpose is listed in KNOWN, each row with its issue or its reason
and its direction: the generic body refused where the written-out one is accepted,
or both refused with other codes. A cell ACCEPTED only as a generic is never known.
A row that no cell needs any more fails, so the list cannot go stale.

A new rule is one row of RULES, and is then asked of every part and every leaf; a
new kind of part is one row of PARTS. Run by test/api_test_instance_grid.sh.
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

PRE = """import "std/math.blz"
import "std/os.blz"
struct S
    n: i64
end
enum Color
    Red
    Blue
end
struct H
    f: {L}
end
struct HH
    h: H
end
fn S_me(s: S) -> S
    return s
end
fn H_get(h: *H) -> {L}
    return h.f
end
fn mk(x: {L}) -> Result<{L}>
    return Ok(x)
end
generic fn same<A>(x: A) -> A
    return x
end
fn t_i8(x: i8) -> i64
    return 1
end
fn t_u8(x: u8) -> i64
    return 1
end
fn t_i64(x: i64) -> i64
    return 1
end
fn t_u64(x: u64) -> i64
    return 1
end
fn t_f64(x: f64) -> i64
    return 1
end
fn t_bool(x: bool) -> i64
    return 1
end
fn t_str(x: string) -> i64
    return 1
end
fn t_ptr(x: *i64) -> i64
    return 1
end
generic struct Box<A>
    v: A
end
"""

# leaf type -> a value of it at the edge of what it holds
LEAVES = {
    "i8": "-1",
    "u8": "200",
    "i32": "-1",
    "u32": "4000000000",
    "i64": "-1",
    "u64": "18446744073709551615",
    "f64": "1.5",
    "bool": "true",
    "string": '"ab"',
    "*i64": "&cell",
    "S": "S {{ n: 3 }}",
    "Color": "Color.Blue",
    "Vec<i64>": "vec(a)",
    "Result<i64>": "Ok(4)",
}

# part -> (the expression, the type bound to T, T's value, the parameter's type)
PARTS = {
    "x": ("x", "{L}", "v", "T"),
    "*x": ("(*x)", "*{L}", "&v", "T"),
    "**x": ("(**x)", "**{L}", "&pv", "T"),
    "x.f": ("x.f", "H", "H {{ f: v }}", "T"),
    "x.f, T = *H": ("x.f", "*H", "&h", "T"),
    "x.f, x: *T": ("x.f", "H", "&h", "*T"),
    "x.h.f": ("x.h.f", "HH", "HH {{ h: h }}", "T"),
    "x.h.f, T = *HH": ("x.h.f", "*HH", "&hh", "T"),
    "x[0]": ("x[0]", "Vec<{L}>", "vl", "T"),
    "x[0], T = *Vec": ("x[0]", "*Vec<{L}>", "&vl", "T"),
    "x?": ("x?", "Result<{L}>", "mk(v)", "T"),
    "x.value": ("x.value", "Result<{L}>", "mk(v)", "T"),
    "x ?? d": ("(x ?? d)", "Result<{L}>", "mk(v)", "T"),
    "x.get()": ("x.get()", "*H", "&h", "T"),
    "x.at(0)?": ("x.at(0)?", "Vec<{L}>", "vl", "T"),
    "b.v, b: *Box<T>": ("x.v", "{L}", "&bx", "*Box<T>"),
    "const y = x.f": ("y", "H", "H {{ f: v }}", "T"),
}
BIND = {"const y = x.f": "const y = x.f"}

# operand -> its name in the function; every one is a parameter
OPERANDS = {"i64": "i", "u64": "u", "u8": "b", "i32": "w", "f64": "f", "bool": "t", "string": "s", "*i64": "p",
            "S": "r", "Color": "c"}
OPS = ["+", "-", "*", "/", "%", "&", "|", "^", "<<", ">>", "<", "<=", ">", ">=", "==", "!=", "and", "or"]

RULES = []
for _op in OPS:
    for _k, _n in OPERANDS.items():
        RULES.append("println($ %s %s)" % (_op, _n))
    RULES.append("println($ %s $)" % _op)
for _op in ["+", "-", "*", "/", "%", "<", "==", "&", "<<", ">>"]:
    RULES += ["println(%s %s $)" % (n, _op) for n in ("i", "u", "b", "f")]
    RULES += ["println($ %s %s)" % (_op, k) for k in ("1", "300", "-1", "1.5", "0", "70", "null")]
RULES += ["println(-$)", "println(not $)", "println(*$)", "println(&$)", "println(-(-$))"]
for _t in ["i8", "u8", "i32", "u32", "i64", "u64", "f64", "bool", "string", "*i64", "S", "Color", "Vec<i64>", "Result<i64>"]:
    RULES += ["const z: %s = $" % _t, "const z: %s = $ + 1" % _t]
for _t in ["i8", "u64", "i64", "f64"]:
    RULES += ["const z: %s = -$" % _t, "const z: %s = $ * $" % _t, "const z: %s = $ & 1" % _t,
              "const z: %s = checked($)?" % _t, "const z: %s = wrapping($)" % _t,
              "const z: %s = wrapping($ + 1)" % _t, "const z: %s = checked($ + 1) ?? 0" % _t]
RULES += ["_ = t_%s($)" % _t if False else "println(t_%s($))" % _t
          for _t in ["i8", "u8", "i64", "u64", "f64", "bool", "str", "ptr"]]
RULES += [
    "println($)", 'println(f"{$}")', 'println(f"{$:x}")', 'println(f"{$:.2}")',
    "if $ println(1) end", "if not $ println(1) end", "for k in 0 .. $ exit(5) end",
    "const z = $", "const z = $ + $", "mut z = $", "_ = $", "$",
    "println(checked($ + $).ok)", "println(wrapping($ + $))", "println(checked($).ok)", "println(checked($ * 2.5).ok)",
    "println($ ?? 1)", "println($.n)", "println($.nope)", "println($.nope())", "println($.length)", "println($[0])",
    "println($[i])", "$.n = 3", "$ = $", "$ = i", "println(v9[$])", "println(v9[$ + 1])", "v9.push($)", "v9[0] = $",
    "i9 = $", "i9 = $ + 1", "u9 = $", "println(($ |> t_i64()))", "println(S { n: $ }.n)", "const z = alloc S { n: $ }",
    "println($ == Color.Red)", "println($.eq(s))", "println($.abs())", "println($ == null)",
    "with arena($) as w9 println(1) end", "exit($)",
    "match $ case 1 => println(1) case _ => println(2) end",
    "match $ case true => println(1) case false => println(2) end",
    "match $ case \"ab\" => println(1) case _ => println(2) end",
    "match $ case Color.Red => println(1) case Color.Blue => println(2) end",
    "match $ case 0 ..= 9 => println(1) case _ => println(2) end",
    "match $ case -1 => println(1) case _ => println(2) end",
    "match $ case 300 => println(1) case _ => println(2) end",
    "match $ case Ok(k) => println(k) case Error(_) => println(2) end",
    "match $ case S { n } => println(n) case _ => println(2) end",
    "match $ case S { n: 3 } => println(1) case _ => println(2) end",
    "match $ case _ => println(2) end",
    "println($?)", "println(same($))", "const z = same($)", "const z: {L} = same($)", "println(run(fn(k: i64) -> i64 return $ end))", "defer println($)", "println(raw($[0]))",
    "println(m9.get($) ?? 0)", "assertEq($, 1)?", "assertEq($, $)?",
    # An operator the instance refuses, wherever its value is read: the template has no type for it, and the
    # instance's error is the one error (#1752). A shifted enum is an `i64`, and is accepted.
    "assertEq(f << $, 1.5)?", "assertEq(1.5, f << $)?", "const z = f << $", "const z: f64 = f << $",
    "match f << $ case _ => println(2) end", "v9.push(f << $)", "println(v9[f << $])", 'println(f"{f << $}")',
    "println((f << $) + 1)", "println(c << $)", "const z = c << $", "const z: i64 = c << $",
    # A discard of what the instance refuses is that one error, and of what it does not refuse is E_DISCARD_TYPE.
    "_ = not (f << $)", "_ = i << $", "_ = v9[$]", "_ = t_i64($)",
]

# The rules that write: through the part, into it, or by handing its address on.
# Asked again of every CALLER, since what they may reach is the caller's storage.
WRITES = ["$ = $", "$ = i", "$ = $ + 1", "$.n = 3", "$.n = $.n + 1", "*$ = 5", "$[0] = 5", "raw($[0]) = 5", "$.push(1)",
          "zero(&$, d)", "zeron(&$, d)", "poke($)", "poke(&$)", "pokev($)", "pokev(&$)", "(&$) |> zeron(d)"]
RULES += [w for w in WRITES if w not in RULES]
PRE += """generic fn zero<A>(p: *A, v: A)
    *p = v
end
fn zeron(p: *{L}, v: {L})
    *p = v
end
fn poke(p: *i64)
    *p = 5
end
fn pokev(p: *Vec<i64>)
    p.push(5)
end
"""

# How the body reaches the part before it writes: by the parameter's own name, or
# through a local that holds it. alias -> (its lines, with {r} the name the part is
# rooted at and {e} the part; the part as written through it).
ALIASES = {
    "": None,
    "const y = x": (["const y9 = {r}"], "{r}->y9"),
    "mut y = x": (["mut y9 = {r}", "y9 = {r}"], "{r}->y9"),
    "two hops": (["const y9 = {r}", "const y8 = y9"], "{r}->y8"),
    "q = &part": (["const q9 = &{e}"], "(*q9)"),
    # A copy of what the parameter points to, and of a part of it: the copy is
    # the body's own, and what it points to is the caller's.
    "copy": "copy",
    "field copy": "field copy",
    "destructure": "destructure",
    "field destructure": "field destructure",
    # A local of the same name as an unrelated one declared earlier in a sibling
    # block, given the parameter by an assignment.
    "same name": (["if true", "    const y9: i64 = i", "    if y9 == 99 println(y9) end", "end",
                   "mut y9 = same<{P}>({r})", "y9 = {r}"], "{r}->y9"),
    # The parameter's value after it has left the body's bindings and come back:
    # returned by a call, held by a literal, as a Result's payload, as a Vec's
    # element ({P} is the parameter's type). The write summary follows none of
    # them (DEBT(write-mask-escapes)).
    "returned": (["const y9 = same<{P}>({r})"], "{r}->y9"),
    "in literal": (["mut b9 = Box<{P}> { v: {r} }"], "{r}->b9.v"),
    "in Result": (["const r9: Result<{P}> = Ok({r})", "const y9 = r9?"], "{r}->y9"),
    "in Vec": (["mut e9: Vec<{P}> = Vec.new(a, 1)", "e9.push({r})", "const y9 = e9[0]"], "{r}->y9"),
}

# caller -> (how the storage the part is read from is bound, does a function
# forward its parameter to the one that writes, the alias it writes through, is
# the address handed through a local of the caller's that holds it). None: the
# program of every rule.
CALLERS = {
    "": None,
    "a mut": ("mut", False, "", False),
    "a const": ("const", False, "", False),
    "a mut, forwarded": ("mut", True, "", False),
    "a const, forwarded": ("const", True, "", False),
}
for _a in ALIASES:
    if _a:
        CALLERS["a mut, " + _a] = ("mut", False, _a, False)
        CALLERS["a const, " + _a] = ("const", False, _a, False)

# (part or "*", leaf or "*", a regex over the rule, "generic refuses" or "both
# refuse", why). The direction is held: a cell the generic body is ACCEPTED in and
# the written-out one is not is wrong whatever row it sits under (known()).
KNOWN = [
    ("*", "Result<i64>", r"^match \$ case Ok", "generic refuses", "#1082: a Result arm over a type parameter's scrutinee"),
    ("*", "*", r"^\$\.n = ", "both refuse", "the template adds E_ASSIGN_TEMP or E_ASSIGN_CONST past an error its written-out twin stops at (#1240)"),
]


# The truth column's open holes: (part, a regex over the caller, why). A cell
# both spellings accept that changes a `const` caller's storage is wrong unless a
# row names the hole it is, with the issue or debt that owns it. Each row must be
# needed, so a hole that closes fails the grid until its row goes.
TRUTH_KNOWN = [
    ("**x", r"^a const", "the caller's `const pv: *K = &v` holds a const's address; a write through it is not judged "
     "(#1092, DEBT(const-held-address))"),
]
# A pointer the body holds, once it has left its bindings and come back (ALIASES):
# a write through it is not counted as the parameter's, in either spelling.
TRUTH_KNOWN += [(_p, r"^a const, (returned|in literal|in Result|in Vec)$",
                 "an address the parameter holds, returned by a call, held by a literal, a Result's payload or a Vec's "
                 "element, is not followed (#1092, DEBT(write-mask-escapes))")
                for _p in ("x.f, T = *H", "*x", "x.f, x: *T", "x.h.f, T = *HH", "b.v, b: *Box<T>", "x[0], T = *Vec")]
# A by-value Vec: returned, in a Result or in a Vec, the alias binds a `const`
# whose element write is refused where it is written, in both spellings; held by a
# `mut` literal, it changes the caller's buffer.
TRUTH_KNOWN += [("x[0]", r"^a const, in literal$", "a by-value Vec held by a literal shares the caller's buffer, and the "
                 "literal is not followed (#1092, DEBT(write-mask-escapes))")]


# What a template's body may say and its written-out twin may not, by a rule of the language: `_ = e` in a template drops
# a T that may hold a Result, which only an instance knows, so it is accepted in every one (#2148). (rule, the twin's
# codes.) A discard reads and writes nothing, so no hole hides here; any other cell accepted only as a generic is wrong.
BY_RULE = [("_ = $", ["E_DISCARD_TYPE"])]


def truth_known(part, caller):
    return [n for n, (kp, kc, _) in enumerate(TRUTH_KNOWN) if kp == part and re.search(kc, caller)]


def known(part, leaf, rule, generic, written):
    """The KNOWN rows that answer for a cell refused with the codes @generic and
    @written ([] for accepted). A generic body accepted where its written-out twin
    is refused is answered by none."""
    if not generic:
        return []
    way = "both refuse" if written else "generic refuses"
    return [n for n, (kp, kl, kr, kw, _) in enumerate(KNOWN)
            if kp in ("*", part) and kl in ("*", leaf) and kw == way and re.search(kr, rule)]


def self_test():
    """Every row, flipped to the unsound side, is answered by no row; every
    TRUTH_KNOWN row names a part and a caller the grid has."""
    for part, rx, _ in TRUTH_KNOWN:
        if part not in PARTS or not any(re.search(rx, c) for c in CALLERS if c):
            return "the TRUTH_KNOWN row %r names no part and caller of the grid" % part
    for rule, codes in BY_RULE:
        if rule not in RULES or not codes:
            return "the BY_RULE row %r names no rule of the grid" % rule
    for part, leaf, rx, way, _ in KNOWN:
        p = "x" if part == "*" else part
        l = "i64" if leaf == "*" else leaf
        rule = next(r for r in RULES if re.search(rx, r))
        a, b = ["E_X"], (["E_Y"] if way == "both refuse" else [])
        if not known(p, l, rule, a, b):
            return "the row %r does not answer for its own direction" % rx
        if known(p, l, rule, [], ["E_Y"]):
            return "the row %r answers for a cell accepted only as a generic" % rx
        if known(p, l, rule, a, [] if b else ["E_Y"]):
            return "the row %r answers for the other direction" % rx
    return ""


def spell(s, leaf):
    return s.replace("{{", "{").replace("}}", "}").replace("{L}", leaf)


def cells_of(caller_index):
    """The cells (caller index, rule) a caller asks: every rule, or those that write."""
    caller = list(CALLERS)[caller_index]
    return [(caller_index, n) for n, r in enumerate(RULES) if not caller or r in WRITES]


ALL_CELLS = [c for ci in range(len(CALLERS)) for c in cells_of(ci)]


def program(part, leaf, kind, keep):
    """(text, {line: cell}). kind: 'generic' or 'plain'. keep: the cells (caller
    index, rule) to emit; the others' lines stay, empty, so lines agree. Every
    CALLER is in the one program: its rules are functions of their own, and main
    binds its storage in a block that GRP selects, so one compile judges them all."""
    expr0, bound, value, param = PARTS[part]
    bound = spell(bound, leaf)
    ptype = param if kind == "generic" else re.sub(r"\bT\b", lambda m: bound, param)
    out = (PRE.replace("{L}", leaf) + "fn run(f: fn(i64) -> i64) -> i64\n    return f(1)\nend\nfn vec(a: *Arena) -> Vec<i64>\n"
           "    mut v: Vec<i64> = Vec.new(a, 1)\n    v.push(5)\n    return v\nend\n").split("\n")[:-1]
    at, calls = {}, {}
    sig = ", ".join("%s: %s" % (n, k) for k, n in OPERANDS.items())
    args = ", ".join(OPERANDS.values())
    for ci, caller in enumerate(CALLERS):
        owner, forwards, alias, held = CALLERS[caller] or (None, False, "", False)
        expr, prelude = aliased(expr0, alias, ptype)
        name = "g%d" + ("c%d" % ci if ci else "")
        for _, n in cells_of(ci):
            body = statement(RULES[n].replace("{L}", leaf), expr)
            head = "generic fn " + name % n + "<T>" if kind == "generic" else "fn " + name % n
            lines = [head + "(a: *Arena, x: %s, d: %s, %s) -> Result<void>" % (ptype, leaf, sig)]
            lines += ["    " + l for l in SETUP.get(n, [])]
            if part in BIND:
                lines.append("    " + BIND[part])
            lines += ["    " + l for l in prelude]
            lines += ["    " + l for l in body]
            lines += ["    return Ok()", "end"]
            if forwards:
                lines += [lines[0].replace(" " + name % n, " w" + name % n),
                          "    return %s%s(a, x, d, %s)" % (name % n, "<T>" if kind == "generic" else "", args), "end"]
            if (ci, n) in keep:
                for k in range(len(lines)):
                    at[len(out) + k + 1] = (ci, n)
                out += lines
                calls.setdefault(ci, []).append(n)
            else:
                out += [""] * len(lines)
    out.append("fn main()")
    out += ["    const a: *Arena = ambient", "    mut cell: i64 = 3",
            "    const i: i64 = 1", "    const u: u64 = 1", "    const b: u8 = 1", "    const w: i32 = 1", "    const f: f64 = 1.5",
            "    const t: bool = true", '    const s: string = "s"', "    const p: *i64 = &cell", "    const r: S = S { n: 1 }",
            "    const c: Color = Color.Red", "    const at: i64 = OS.getenv(a, \"CELL\").length + i.abs() - 1",
            "    const grp: i64 = OS.getenv(a, \"GRP\").length + i.abs() - 1"]
    inst = "<%s>" % bound if kind == "generic" else ""
    for ci, caller in enumerate(CALLERS):
        if ci not in calls:
            continue
        owner, forwards, alias, held = CALLERS[caller] or (None, False, "", False)
        name = ("w" if forwards else "") + "g%d" + ("c%d" % ci if ci else "")
        out.append("    if grp == %d" % ci)
        out += ["        %s v: %s = %s" % (owner or "mut", leaf, spell(LEAVES[leaf], leaf)),
                "        const pv: *%s = &v" % leaf, "        %s h: H = H { f: v }" % (owner or "const"),
                "        %s hh: HH = HH { h: h }" % (owner or "const"),
                "        %s bx: Box<%s> = Box<%s> { v: v }" % (owner or "const", leaf, leaf),
                "        %s vl: Vec<%s> = Vec.filled(a, 1, v)" % (owner or "mut", leaf)]
        arg = spell(value, leaf)
        if held and arg.startswith("&"):
            # The address goes to the call through a local that holds it.
            out.append("        const r9 = %s" % arg)
            arg = "r9"
        for n in calls[ci]:
            at[len(out) + 1] = (ci, n)
            out.append("        if at == %d _ = %s%s(a, %s, v, %s) end" % (n + 1, name % n, inst, arg, args))
        # What the call left in the caller's storage.
        if owner and leaf in ("i8", "u8", "i32", "u32", "i64", "u64", "f64", "bool", "string"):
            out += ["        println(%s)" % e for e in ("v", "h.f", "hh.h.f", "bx.v", "vl[0]")]
        if leaf.startswith("Result<"):
            # What holds a Result is must-use as the Result is, and a rule reads one of the five at most.
            out += ["        _ = %s" % e for e in ("v", "h", "hh", "bx", "vl")]
        out.append("    end")
    out.append("end")
    return "\n".join(out) + "\n", at


def aliased(expr, alias, ptype):
    """(the part as the body writes it, the lines that bind what it is written
    through) for the alias @alias of the part @expr, whose parameter has the type
    @ptype. A part rooted at a local of its own (`y`) has no type to name, and is
    written as it is by an alias that names one."""
    if not alias:
        return expr, []
    if isinstance(ALIASES[alias], str):
        return copied(expr, ALIASES[alias])
    lines, through = ALIASES[alias]
    root = re.search(r"\b[xy]\b", expr).group(0)
    if root != "x" and any("{P}" in l for l in lines):
        return expr, []
    lines = [l.replace("{r}", root).replace("{e}", expr).replace("{P}", ptype) for l in lines]
    if "->" in through:
        to = through.split("->")[1]
        return re.sub(r"\b%s\b" % root, to, expr, count=1), lines
    return through, lines


def copied(expr, how):
    """The part @expr written through a copy (ALIASES): of what its root points
    to (`mut c9 = *x`, `mut { f } = *x`), or of its root's first member
    (`mut c9 = x.h`, `mut { f } = x.h`). A part with no such member is written
    as it is."""
    if how in ("copy", "destructure"):
        if expr.startswith("(*"):
            # `(*x)` is the copy itself, `(**x)` what it points to.
            body = "(" + expr[2:]
            body = body.replace("(x)", "c9").replace("x)", "c9)")
        elif expr.startswith("x.") or expr.startswith("x["):
            body = "c9" + expr[1:]
        else:
            return expr, []
        if how == "copy":
            return body, ["mut c9 = *x"]
        f = re.match(r"^c9\.(\w+)(.*)$", body)
        if not f or f.group(2).startswith("("):
            return expr, []
        return f.group(1) + f.group(2), ["mut { %s } = *x" % f.group(1)]
    f = re.match(r"^x(\.\w+|\[0\])(.*)$", expr)
    if not f or f.group(2).startswith("("):
        return expr, []
    if how == "field copy":
        return "c9" + f.group(2), ["mut c9 = x" + f.group(1)]
    g = re.match(r"^\.(\w+)(.*)$", f.group(2))
    if not f.group(1).startswith(".") or not g:
        return expr, []
    return g.group(1) + g.group(2), ["mut { %s } = x%s" % (g.group(1), f.group(1))]


SETUP = {}
for _n, _r in enumerate(RULES):
    _s = []
    if "v9" in _r:
        _s += ["mut v9: Vec<i64> = Vec.new(a, 1)", "v9.push(7)"]
    if "m9" in _r:
        _s += ["mut m9: HashMap<i64, i64> = HashMap.new(a, 4)"]
    if "i9" in _r:
        _s += ["mut i9: i64 = 0"]
    if "u9" in _r:
        _s += ["mut u9: u64 = 0"]
    SETUP[_n] = _s


def statement(rule, expr):
    """A rule's lines: a block written on one line is laid out."""
    s = rule.replace("$", expr)
    m = re.match(r"^(if .*?|for .*? \.\. .*?|with .*? as w9) (println\(.*\)|exit\(5\)) end$", s)
    if m:
        return [m.group(1), "    " + m.group(2), "end"]
    if s.startswith("match "):
        parts = s[:-4].split(" case ")
        return [parts[0]] + ["    case " + p for p in parts[1:]] + ["end"]
    return [s]


DIAG = re.compile(r"^\w+(?: \w+)? at .*?:(\d+): (.*)$")
CODE = re.compile(r"\b((?:E_[A-Z_]+|[TLVCNR]\d{3}|E\d{3})(?:-[A-Z])?)\b")


def compile_(blitzc, src, text):
    """None when accepted; else [(line, code)]."""
    with open(src, "w") as f:
        f.write(text)
    c = src[:-4] + ".c"
    if os.path.exists(c):
        os.remove(c)
    r = subprocess.run(["timeout", "120", blitzc, "run", src, c], cwd=REPO, capture_output=True, text=True, errors="replace")
    if r.returncode == 0:
        return None
    if r.returncode != 1:
        return [(0, "compiler exit %d" % r.returncode)]
    got = []
    for line in (r.stdout + r.stderr).splitlines():
        m = DIAG.match(line)
        if m:
            k = CODE.search(m.group(2))
            got.append((int(m.group(1)), k.group(1) if k else m.group(2)[:60]))
    return got or [(0, (r.stdout + r.stderr)[:200])]


def verdicts(blitzc, work, tag, part, leaf, kind):
    """{cell: sorted codes} for the cells rejected; what is left compiles, or is
    reported under None."""
    keep = set(ALL_CELLS)
    bad = {}
    # A stage past the typechecker runs only once it is clean, so what it rejects
    # is found by compiling again without the rejected cells.
    for turn in range(6):
        text, at = program(part, leaf, kind, keep)
        d = compile_(blitzc, os.path.join(work, "%s_%s.blz" % (tag, kind)), text)
        if d is None:
            return bad, keep
        hit = False
        for line, code in d:
            c = at.get(line)
            if c is None:
                bad.setdefault(None, []).append("line %d: %s" % (line, code))
                continue
            bad.setdefault(c, []).append(code)
            hit = True
            keep.discard(c)
        if not hit:
            return bad, keep
    bad.setdefault(None, []).append("no clean program after 6 compiles")
    return bad, keep


def execute(blitzc, work, tag, part, leaf, kind, keep):
    """{cell: what it did}: what it printed and its exit, or that gcc refuses its
    C; (caller index, -1): what a run of that caller that makes no call prints. A
    text when no program builds at all."""
    got = {}
    src = os.path.join(work, "%s_%s.blz" % (tag, kind))
    exe = src[:-4] + ".bin"
    # gcc may stop before it has named every cell it refuses.
    for turn in range(12):
        text, at = program(part, leaf, kind, keep)
        d = compile_(blitzc, src, text)
        if d is not None:
            return "refused once run: %s" % d[:3]
        cc = subprocess.run(["bash", "-c", '. tools/cflags.sh; exec gcc $BLZ_CSEM -w -O0 -I lib "$1" -o "$2" -lm', "cc", src[:-4] + ".c", exe],
                            cwd=REPO, capture_output=True, text=True)
        if cc.returncode == 0:
            break
        bad = {at.get(int(m.group(1))) for m in re.finditer(r"%s:(\d+):\d+: error" % re.escape(src), cc.stderr)} - {None}
        bad &= keep
        if not bad:
            return "gcc: " + cc.stderr[:300]
        for c in bad:
            got[c] = "gcc refuses the generated C"
        keep = keep - bad
    else:
        return "gcc refuses cells after 12 builds"
    for c in sorted({(ci, -1) for ci, _ in keep} | keep):
        try:
            # A cell runs at the edge of its type: 4 billion turns, a 4 GB
            # arena. Its memory and what it prints are bounded, or one cell takes
            # the machine's.
            x = subprocess.run(["bash", "-c", 'ulimit -v 1000000; "$1" 2>&1 | head -c 20000; exit "${PIPESTATUS[0]}"', "cell", exe],
                               env={"GRP": "a" * c[0], "CELL": "a" * (c[1] + 1), "PATH": os.environ.get("PATH", "/usr/bin:/bin")},
                               capture_output=True, text=True, errors="replace", timeout=20)
            # -1: no cell's call runs (CELL is empty), so what the caller prints
            # is what its storage held before any call.
            got[c] = "exit %d: %s" % (x.returncode, x.stdout.replace("_%s.blz" % kind, ""))
        except subprocess.TimeoutExpired:
            got[c] = "timeout"
    os.remove(exe)
    return got


def changed(before, after):
    """Does a run that ended normally (@after) print, in the lines the caller
    prints of its storage, other than the run that made no call (@before)?"""
    if not after.startswith("exit 0:") or not before.startswith("exit 0:"):
        return False
    k = len(before.split(": ", 1)[1].splitlines())
    if k == 0:
        return False
    return after.split(": ", 1)[1].splitlines()[-k:] != before.split(": ", 1)[1].splitlines()[-k:]


def cell(job):
    """Every caller's cells of one part and leaf: {caller: (wrong, executed,
    accepted both ways)}, and the TRUTH_KNOWN rows used."""
    blitzc, work, tag, part, leaf, run = job
    names = list(CALLERS)
    per = {c: ([], 0, 0) for c in CALLERS}
    wrong = per[""][0]  # a report about the whole program is the base caller's
    truth_used = set()
    g, gk = verdicts(blitzc, work, tag, part, leaf, "generic")
    p, pk = verdicts(blitzc, work, tag, part, leaf, "plain")
    # Two programs no stage can judge agree about nothing: a report on no cell's
    # line, or a compiler that did not answer, is wrong whatever the other says.
    for kind, d in (("generic", g), ("written out", p)):
        if None in d:
            wrong.append((part, leaf, "(program)", "%s: %s" % (kind, d[None]), [], []))
    for c in ALL_CELLS:
        a, b = sorted(set(g.get(c, []))), sorted(set(p.get(c, [])))
        if a != b and not (not a and (RULES[c[1]], b) in BY_RULE):
            per[names[c[0]]][0].append((part, leaf, RULES[c[1]], "generic %s, written out %s" % (a or "accepted", b or "accepted"), a, b))
    both = gk & pk
    for ci, n in both:
        w, r, k = per[names[ci]]
        per[names[ci]] = (w, r, k + 1)
    if run and both and None not in g and None not in p:
        res = [execute(blitzc, work, tag, part, leaf, kind, set(both)) for kind in ("generic", "plain")]
        if isinstance(res[0], str) or isinstance(res[1], str):
            wrong.append((part, leaf, "(program)", "build: generic %s, written out %s" % tuple(
                r if isinstance(r, str) else "builds" for r in res), [], []))
            return per, truth_used
        for ci, n in sorted(both):
            caller = names[ci]
            w, r, k = per[caller]
            per[caller] = (w, r + 1, k)
            if res[0][(ci, n)] != res[1][(ci, n)]:
                w.append((part, leaf, RULES[n], "runs: generic %r, written out %r" % (res[0][(ci, n)][:120], res[1][(ci, n)][:120]), [], []))
            # The truth column: a call accepted on a `const` caller leaves what the
            # caller prints of its storage as it was, in either spelling.
            owner = (CALLERS[caller] or (None,))[0]
            for kind, out in zip(("generic", "written out"), res):
                if owner == "const" and changed(out[(ci, -1)], out[(ci, n)]):
                    tk = truth_known(part, caller)
                    if tk:
                        truth_used.update(tk)
                        continue
                    w.append((part, leaf, RULES[n], "%s: accepted, and the caller's const changed: %r, before the call %r"
                              % (kind, out[(ci, n)][-60:], out[(ci, -1)][-60:]), [], []))
    return per, truth_used


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("blitzc")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--run", action="store_true", help="also link and execute what both accept")
    ap.add_argument("--part", default="", help="only this part, spelled as its row is")
    ap.add_argument("--leaf", default="", help="only this leaf type")
    ap.add_argument("--keep", default="", help="write the programs here and leave them")
    ap.add_argument("--self-test", action="store_true", help="only: no KNOWN row answers for a cell flipped to the unsound side")
    args = ap.parse_args()
    if args.self_test:
        bad = self_test()
        print("✗ " + bad if bad else "instance grid self-test: %d KNOWN rows answer for their own direction and no other" % len(KNOWN))
        sys.exit(1 if bad else 0)
    blitzc = os.path.abspath(args.blitzc)
    if args.keep:
        os.makedirs(args.keep, exist_ok=True)
    jobs = []
    for pi, part in enumerate(PARTS):
        for li, leaf in enumerate(LEAVES):
            if args.part in ("", part) and args.leaf in ("", leaf):
                jobs.append(("p%dl%d" % (pi, li), part, leaf))
    with tempfile.TemporaryDirectory(prefix="blitz-instance-grid.") as tmp, ThreadPoolExecutor(args.jobs) as ex:
        work = os.path.abspath(args.keep or tmp)
        got = list(ex.map(lambda j: cell((blitzc, work) + j + (args.run,)), jobs))
    used, wrong = set(), 0
    truth_used = set().union(*[g[1] for g in got]) if got else set()
    cells = len(jobs) * len(ALL_CELLS)
    for per, _ in got:
        for caller, (w, _, _) in per.items():
            for part, leaf, rule, what, a, b in w:
                k = known(part, leaf, rule, a, b)
                if k:
                    used.update(k)
                    continue
                wrong += 1
                print("✗ %s  =  %s  ×  %s%s: %s" % (part, leaf, rule, caller and "  (%s)" % caller, what))
    # Non-vacuous: the compiler accepts some cells both ways, and rejects some.
    accepted = sum(k for per, _ in got for _, _, k in per.values())
    if jobs and not 0 < accepted < cells:
        wrong += 1
        print("✗ %d of %d cells accepted: the grid compared nothing" % (accepted, cells))
    if not args.part and not args.leaf:
        # Non-vacuous per caller: an alias whose every cell is refused both ways
        # asks nothing of the rule it was added for.
        for c in CALLERS:
            if c and sum(per[c][2] for per, _ in got) == 0:
                wrong += 1
                print("✗ the caller %r is accepted both ways in no cell: it asks nothing" % c)
        for n, row in enumerate(KNOWN):
            if n not in used:
                wrong += 1
                print("✗ KNOWN row no cell needs: %r" % (row,))
        if args.run:
            for n, row in enumerate(TRUTH_KNOWN):
                if n not in truth_used:
                    wrong += 1
                    print("✗ TRUTH_KNOWN row no cell needs: %r" % (row,))
    print("instance grid: %d cells (%d parts x %d types x %d rules, %d of them asked of %d callers more), %d accepted both ways, %d of them executed, %d disagree"
          % (cells, len({j[1] for j in jobs}), len({j[2] for j in jobs}), len(RULES), len(WRITES), len(CALLERS) - 1, accepted,
             sum(r for per, _ in got for _, r, _ in per.values()), wrong))
    sys.exit(1 if wrong or not jobs else 0)


if __name__ == "__main__":
    main()
