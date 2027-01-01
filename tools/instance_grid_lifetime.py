#!/usr/bin/env python3
"""The lifetime plane of the instance grid: a generic body that copies, moves or
hands back a whole `T` gets, in every instance, the verdict the same body gets
with the type written out — asked of type arguments that ARE, HOLD or POINT INTO
an arena.

    tools/instance_grid_lifetime.py <blitzc> [--jobs N] [--run] [--body TEXT] [--leaf TEXT] [--keep DIR]

The lifetime passes walk a generic's body once, with its type parameters
unbound, so a rule of theirs that reads a type reads `T` there. `*d = *s` over
`*T` copied an arena's handle in the instance where `T` is `Arena`, and two
bindings each destroyed one arena (#1125): no grid cell instantiated a generic
with a handle, so nothing asked. This asks, for every BODY (a way a generic
handles a whole `T`) and every LEAF (a type argument), twice — the value read
after the source's arena is freed (`free`), and read before it (`keep`):

  - the GENERIC program and the WRITTEN-OUT one are one text, the second derived
    from the first by writing the leaf where `T` stands, so they have the same
    lines and nothing is restated;
  - a cell ACCEPTED ONLY AS A GENERIC fails, always: that is the defect;
  - a cell refused only as a generic is listed in KNOWN with its reason — the
    cost of a rule that refuses an instantiation whatever its body does (L020);
  - with --run, every program the compiler accepts is built with the address
    sanitizer and the runtime's poisoning and run: a `stale:` stop or a sanitizer
    report is a use-after-free the checker accepted, and fails unless the cell is
    listed in TRUTH_KNOWN with the issue that owns it.

A new handle-like type is one row of LEAVES and is then asked of every body; a
new way to handle a `T` is one row of BODIES. A row of KNOWN or TRUTH_KNOWN that
no cell needs fails, so neither list goes stale. Run by
test/api_test_instance_grid.sh, which also requires that the grid FAILS a
compiler with L020 dropped (BLITZ_ABLATE=L020).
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
sys.path.insert(0, os.path.join(REPO, "tools"))
import asan_truth  # noqa: E402

# One body: declarations, the call, and the expression that holds what the body
# handed on. {G} `generic ` or nothing, {P} `<T>` or nothing, {T} `T` or the leaf,
# {A} the call's written type argument or nothing, {L} the leaf.
BODIES = {
    "*d = *s": ("""{G}fn g{P}(d: *{T}, s: *{T})
    *d = *s
end""", "g{A}(&vx, &vy)", "vx"),
    "return *s": ("""{G}fn g{P}(s: *{T}) -> {T}
    return *s
end""", "vx = g{A}(&vy)", "vx"),
    "*d = x": ("""{G}fn g{P}(d: *{T}, x: {T})
    *d = x
end""", "g{A}(&vx, vy)", "vx"),
    "return x": ("""{G}fn g{P}(x: {T}) -> {T}
    return x
end""", "vx = g{A}(vy)", "vx"),
    "return x, deduced": ("""{G}fn g{P}(x: {T}) -> {T}
    return x
end""", "vx = g(vy)", "vx"),
    "swap": ("""{G}fn g{P}(d: *{T}, s: *{T})
    const t: {T} = *d
    *d = *s
    *s = t
end""", "g{A}(&vx, &vy)", "vx"),
    "through a local": ("""{G}fn g{P}(d: *{T}, s: *{T})
    const t: {T} = *s
    *d = t
end""", "g{A}(&vx, &vy)", "vx"),
    "through another instance": ("""{G}fn h{P}(d: *{T}, s: *{T})
    *d = *s
end
{G}fn g{P}(d: *{T}, s: *{T})
    h{A2}(d, s)
end""", "g{A}(&vx, &vy)", "vx"),
    "into a generic struct": ("""{G}fn g{P}(s: *{T}) -> Box<{T}>
    return Box<{T}> {{ v: *s }}
end""", "vx = g{A}(&vy).v", "vx"),
    "into a Vec": ("""{G}fn g{P}(v: *Vec<{T}>, s: *{T})
    v.push(*s)
end""", "mut vv: Vec<{L}> = Vec.new(&a, 2)\n    g{A}(&vv, &vy)", "vv[0]"),
    "by a closure it is handed": ("""{G}fn g{P}(d: *{T}, s: *{T}, f: fn(*{T}, *{T}))
    f(d, s)
end""", "g{A}(&vx, &vy, fn(d: *{L}, s: *{L}) *d = *s end)", "vx"),
    "return x: *T": ("""{G}fn g{P}(x: *{T}) -> *{T}
    return x
end""", "const pz: *{L} = g{A}(&vy)", "(*pz)"),
}

# Bodies that use the parameter as what one leaf IS — the arena to allocate in
# or to reset, a struct with a field, a Result, a channel's element, a value
# stored into or read out of a slot of the leaf's own type — each asked of the
# leaves it can be written for: (the body, its leaves, what is read after
# it or None for the leaf's own read, an import it needs).
ONLY = {
    "allocate in x: T": (("""{G}fn g{P}(x: {T}, s: string) -> string
    return s.concat(x, "!")
end""", 'const t: string = g{A}(vy, "x")', "t"), ["*Arena"], ["println(t)"], ""),
    "reset x: T": (("""{G}fn g{P}(x: {T})
    x.reset()
end""", 'const t: string = "x".concat(vy, "y")\n    g{A}(vy)', "t"), ["*Arena"], ["println(t)"], ""),
    "reset x.a, x: T": (("""{G}fn g{P}(x: {T})
    x.a.reset()
end""", 'const t: string = "x".concat(vy.a, "y")\n    g{A}(vy)', "t"), ["Ctx"], ["println(t)"], ""),
    "d.s = s.s": (("""{G}fn g{P}(d: *{T}, s: *{T})
    d.s = s.s
end""", "g{A}(&vx, &vy)", "vx"), ["Hs"], None, ""),
    "(*s)?": (("""{G}fn g{P}(s: *{T}) -> Result<string>
    const v: string = (*s)?
    return Ok(v)
end""", "vx = g{A}(&vy)", "vx"), ["Result<string>"], None, ""),
    "h.s = v, v: T": (("""{G}fn g{P}(h: *Hs, v: {T})
    h.s = v
end""", 'mut hx: Hs = Hs {{ s: "x".concat(&a, "y") }}\n    g{A}(&hx, vy)', "hx.s"), ["string"], None, ""),
    "return h.s, as T": (("""{G}fn g{P}(h: *Hs) -> {T}
    return h.s
end""", 'mut hy: Hs = Hs {{ s: "x".concat(&b, "y") }}\n    vx = g{A}(&hy)', "vx"), ["string"], None, ""),
    "v.push(x), x: T": (("""{G}fn g{P}(v: *Vec<string>, x: {T})
    v.push(x)
end""", "mut vv: Vec<string> = Vec.new(&a, 2)\n    g{A}(&vv, vy)", "vv[0]"), ["string"], None, ""),
    "x: T bound as *Arena, reset": (("""{G}fn g{P}(x: {T})
    const p: *Arena = x
    p.reset()
end""", 'const t: string = "x".concat(vy, "y")\n    g{A}(vy)', "t"), ["*Arena"], ["println(t)"], ""),
    "a Channel<T> made": (("""{G}fn g{P}(a: *Arena) -> Channel<{T}>
    return Channel.new(a, 2)
end""", "mut ch: Channel<{L}> = g{A}(&a)", "vx"), ["i64", "*S", "string"], ["println(1)"], 'import "std/concurrency.blz"\n'),
}
for _name, (_body, _leaves, _read, _imp) in ONLY.items():
    BODIES[_name] = _body

PRE = """struct S
    n: i64
end
struct Hs
    s: string
end
struct Ctx
    a: *Arena
end
union Us
    Some(string)
    None
end
generic struct Box<A>
    v: A
end
"""

# A declaration that holds an `Arena` by value is refused where it is written
# (L020), so each such leaf brings its own: declared for every cell, no program
# of the grid would be accepted.
SLOT_DECL = """union Slot
    Full(Arena)
    Empty
end
"""

FREE_B = ["b.destroy()"]


def leaf(ty, mk, read, free=None, tail_free=None, tail_keep=None, decl=""):
    return {"ty": ty, "mk": mk, "read": read, "free": free or FREE_B, "decl": decl,
            "tail_free": tail_free or ["a.destroy()"], "tail_keep": tail_keep or ["b.destroy()", "a.destroy()"]}


SLOT_READ = ["match $", "    case Slot.Full(h) =>", "        mut c = h", '        println("p".concat(&c, "q"))',
             "    case Slot.Empty => println(0)", "end"]
SLOT_FREE = ["match %s", "    case Slot.Full(h) =>", "        mut c = h", "        c.destroy()",
             "    case Slot.Empty => println(0)", "end"]

# leaf -> how a value of it is made in the arena `@` under the name `$`, how the
# expression `$` is read, and what frees the SOURCE's memory.
LEAVES = {
    # points nowhere: the control every body must be accepted on, both ways
    "i64": leaf("i64", ["mut $: i64 = 7"], ["println($)"]),
    # points INTO an arena
    "string": leaf("string", ['mut $: string = "x".concat(&@, "y")'], ["println($)"]),
    "*S": leaf("*S", ["mut $: *S = S.alloc(&@)", "$.n = 3"], ["println($.n)"]),
    "Hs": leaf("Hs", ['mut $: Hs = Hs { s: "x".concat(&@, "y") }'], ["println($.s)"]),
    "Vec<i64>": leaf("Vec<i64>", ["mut $: Vec<i64> = Vec.new(&@, 2)", "$.push(7)"], ["println($[0])"]),
    "Vec<string>": leaf("Vec<string>", ["mut $: Vec<string> = Vec.new(&@, 2)", '$.push("x".concat(&@, "y"))'], ["println($[0])"]),
    "Result<string>": leaf("Result<string>", ['mut $: Result<string> = Ok("x".concat(&@, "y"))'], ['println($ ?? "none")']),
    "Us": leaf("Us", ['mut $: Us = Us.Some("x".concat(&@, "y"))'],
               ["match $", "    case Us.Some(t) => println(t)", "    case Us.None => println(0)", "end"]),
    # points AT an arena: a borrow of the handle
    "*Arena": leaf("*Arena", ["mut $: *Arena = &@"], ['println("p".concat($, "q"))']),
    "Ctx": leaf("Ctx", ["mut $: Ctx = Ctx { a: &@ }"], ['println("p".concat($.a, "q"))']),
    # IS, or holds by value, an arena's handle
    "Arena": leaf("Arena", ["mut $ = Arena.new(64)"], ['println("p".concat(&$, "q"))'],
                  free=["vy.destroy()"], tail_free=["vx.destroy()", "b.destroy()", "a.destroy()"],
                  tail_keep=["vy.destroy()", "vx.destroy()", "b.destroy()", "a.destroy()"]),
    "Slot": leaf("Slot", ["mut $: Slot = Slot.Full(Arena.new(64))"], SLOT_READ,
                 free=[l % "vy" if "%s" in l else l for l in SLOT_FREE], decl=SLOT_DECL,
                 tail_free=["b.destroy()", "a.destroy()"], tail_keep=["b.destroy()", "a.destroy()"]),
    "Box<Arena>": leaf("Box<Arena>", ["mut $: Box<Arena> = Box<Arena> { v: Arena.new(64) }"], ['println("p".concat(&$.v, "q"))'],
                       free=["vy.v.destroy()"], tail_free=["b.destroy()", "a.destroy()"], tail_keep=["b.destroy()", "a.destroy()"]),
}

def holds_slot(ty, mk, decl):
    """A leaf whose value holds a `Slot` in its field `s`: one per kind of
    declaration that holds a member by value."""
    return leaf(ty, [mk], [l.replace("$", "$.s") for l in SLOT_READ],
                free=[l % "vy.s" if "%s" in l else l for l in SLOT_FREE], decl=SLOT_DECL + decl,
                tail_free=["b.destroy()", "a.destroy()"], tail_keep=["b.destroy()", "a.destroy()"])


LEAVES["Rs"] = holds_slot("Rs", "mut $: Rs = Rs { s: Slot.Full(Arena.new(64)) }", "struct Rs\n    s: Slot\nend\n")
LEAVES["Res"] = holds_slot("Res", "mut $: Res = Res { s: Slot.Full(Arena.new(64)) }",
                           "resource Res\n    s: Slot\nend\nfn Res_close(self: *Res)\n    println(0)\nend\n")
LEAVES["Gs<i64>"] = holds_slot("Gs<i64>", "mut $: Gs<i64> = Gs<i64> { s: Slot.Full(Arena.new(64)), t: 7 }",
                               "generic struct Gs<A>\n    s: Slot\n    t: A\nend\n")
# A generic struct with an `Arena` field of its own, whatever its argument.
LEAVES["Ga<i64>"] = leaf("Ga<i64>", ["mut $: Ga<i64> = Ga<i64> { a: Arena.new(64), t: 7 }"], ['println("p".concat(&$.a, "q"))'],
                         free=["vy.a.destroy()"], decl="generic struct Ga<A>\n    a: Arena\n    t: A\nend\n",
                         tail_free=["b.destroy()", "a.destroy()"], tail_keep=["b.destroy()", "a.destroy()"])
# The leaves that are, or hold by value, a handle — the handle itself, and one
# holder per kind of declaration that holds a member by value (a union, a
# struct, a resource, a generic struct by a field of its own and by its
# argument): the grid is vacuous unless every one of them is refused as a
# generic somewhere. A holder's declaration is refused written out as well
# (#1142: a union's payload and a generic struct's own field were not), so
# its cells are refused both ways.
HANDLES = ["Arena", "Slot", "Rs", "Res", "Gs<i64>", "Ga<i64>", "Box<Arena>"]

SCENARIOS = ["free", "keep"]

GENERIC_REFUSES = "generic refuses"
# (leaf regex, body regex, scenario regex, direction, why) — what differs on purpose.
KNOWN = [
    ("Arena", r"^return x: \*T$", r"keep", GENERIC_REFUSES,
     "L020 refuses every instantiation with an `Arena`, whatever the body does; one that only hands the "
     "pointer back is safe written out, and is written `g<*Arena>` as a generic"),
]
# (leaf regex, body regex, scenario, spelling, issue) — a use-after-free the checker accepts, open.
TRUTH_KNOWN = []
# What a closure literal stores through its own parameters is not met with what
# its caller holds (#1084) — as a generic and written out alike.
TRUTH_KNOWN += [(r"string|\*S|Hs|Vec<i64>|Vec<string>|Result<string>|Us|\*Arena|Ctx", r"^by a closure it is handed$", "free", _k, "#1084")
                for _k in ("generic", "written")]

DIAG = re.compile(r"^(?:\w+ ?Error at [^:]+:(\d+): |L\d+[^:]*: .*\(at line (\d+)\)$)")
CODE = re.compile(r"\b(L0\d{2}(?:-[A-Z])?|E_[A-Z_]+|T0\d+|V00\d|C00\d|R00\d|E00\d)\b")
UAF = re.compile(r"^stale: |AddressSanitizer: (?:heap-use-after-free|stack-use-after-return|stack-use-after-scope|attempting double-free)\b", re.M)


def asked(body, lf):
    """Is the body written for this leaf?"""
    return body not in ONLY or lf in ONLY[body][1]


def program(body, lf, scenario, generic):
    decls, call, target = BODIES[body]
    L = dict(LEAVES[lf])
    imp = ""
    if body in ONLY:
        imp = ONLY[body][3]
        if ONLY[body][2] is not None:
            L["read"] = ONLY[body][2]
    fill = {"G": "generic " if generic else "", "P": "<T>" if generic else "", "T": "T" if generic else L["ty"],
            "A": "<%s>" % L["ty"] if generic else "", "A2": "<T>" if generic else "", "L": L["ty"]}
    out = [imp + (PRE + L["decl"]).rstrip("\n"), decls.format(**fill), "fn main()", "    mut a = Arena.new(4096)", "    mut b = Arena.new(4096)"]

    def put(lines, name="", arena=""):
        for l in lines:
            out.append("    " + l.replace("$", name).replace("@", arena))
    put(L["mk"], "vx", "a")
    put(L["mk"], "vy", "b")
    out.append("    " + call.format(**fill))
    if scenario == "free":
        put(L["free"])
    put(L["read"], target)
    put(L["tail_free"] if scenario == "free" else L["tail_keep"])
    out.append("end")
    return "\n".join(out) + "\n"


def compile_(blitzc, src, text):
    """None when accepted, else the sorted set of codes."""
    with open(src, "w") as f:
        f.write(text)
    c = src[:-4] + ".c"
    if os.path.exists(c):
        os.remove(c)
    r = subprocess.run(["timeout", "120", blitzc, "run", src, c], cwd=REPO, capture_output=True, text=True, errors="replace")
    if r.returncode == 0:
        return None
    codes = sorted(set(CODE.findall(r.stdout + r.stderr)))
    return codes or ["compiler exit %d: %s" % (r.returncode, (r.stdout + r.stderr).strip()[:120])]


def execute(src):
    """None when the accepted program runs clean, else what stopped it."""
    c = src[:-4] + ".c"
    exes, why = asan_truth.build(c, src[:-4] + ".bin", includes=(os.path.join(REPO, "lib"),), libs=("-lm",))
    if exes is None:
        return why[:160]
    kind, (cc, rc, _, err), _ = asan_truth.judge(exes, lambda r: bool(UAF.search(r[3])), lambda r: r[1] == 0, None, 60)
    asan_truth.remove(exes)
    if kind == "report":
        return "use-after-free (%s, %s)" % (UAF.search(err).group(0).strip().replace("AddressSanitizer: ", ""), cc)
    if rc is None:
        return "%s: no end in 60 s" % cc
    if rc != 0:
        return "exit %d (%s): %s" % (rc, cc, (err.strip().splitlines() or [""])[0][:120])
    return None


def row(rows, lf, body, scenario, extra=None):
    for n, k in enumerate(rows):
        if re.fullmatch(k[0], lf) and re.search(k[1], body) and re.search(k[2], scenario) and (extra is None or k[3] == extra):
            return n
    return None


def cell(job):
    blitzc, work, run, body, lf, scenario = job
    tag = re.sub(r"\W+", "_", "%s__%s__%s" % (lf, body, scenario))
    got = {}
    truth = {}
    for kind in ("generic", "written"):
        src = os.path.join(work, "%s.%s.blz" % (tag, kind))
        got[kind] = compile_(blitzc, src, program(body, lf, scenario, kind == "generic"))
        if run and got[kind] is None:
            truth[kind] = execute(src)
    return body, lf, scenario, got, truth


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("blitzc")
    ap.add_argument("--jobs", type=int, default=int(os.environ.get("BLITZ_TEST_JOBS", "4")))
    ap.add_argument("--run", action="store_true")
    ap.add_argument("--body", default="")
    ap.add_argument("--leaf", default="")
    ap.add_argument("--keep", default="")
    args = ap.parse_args()
    blitzc = os.path.abspath(args.blitzc)
    whole = not args.body and not args.leaf
    if args.keep:
        os.makedirs(args.keep, exist_ok=True)
        return grid(args, blitzc, whole, args.keep)
    with tempfile.TemporaryDirectory(prefix="instance_grid_lifetime_") as work:
        return grid(args, blitzc, whole, work)


def grid(args, blitzc, whole, work):
    """Every asked cell compiled both ways under @work, and the verdict over them."""
    jobs = [(blitzc, work, args.run, b, l, s) for b in BODIES for l in LEAVES for s in SCENARIOS
            if args.body in b and (not args.leaf or args.leaf == l) and asked(b, l)]
    with ThreadPoolExecutor(args.jobs) as ex:
        res = list(ex.map(cell, jobs))

    fails = []
    used, tused = set(), set()
    both_ok = both_no = ran = 0
    refused_generic = set()
    for body, lf, scenario, got, truth in res:
        g, w = got["generic"], got["written"]
        name = "[%s] × [%s] × %s" % (body, lf, scenario)
        if g is not None:
            refused_generic.add(lf)
        if g is None and w is not None:
            fails.append("%s: ACCEPTED ONLY AS A GENERIC — written out it is %s" % (name, ",".join(w)))
        elif g is not None and w is None:
            n = row(KNOWN, lf, body, scenario)
            if n is None:
                fails.append("%s: refused only as a generic (%s), and no KNOWN row says why" % (name, ",".join(g)))
            else:
                used.add(n)
        elif g is None:
            both_ok += 1
        else:
            both_no += 1
        for kind, t in truth.items():
            ran += 1
            if t is None:
                continue
            n = row(TRUTH_KNOWN, lf, body, scenario, kind)
            if n is None:
                fails.append("%s: the %s program is ACCEPTED and is a %s" % (name, kind, t))
            else:
                tused.add(n)
    if whole:
        for n, k in enumerate(KNOWN):
            if n not in used:
                fails.append("KNOWN row %r is needed by no cell: delete it" % (k[:3],))
        if args.run:
            for n, k in enumerate(TRUTH_KNOWN):
                if n not in tused:
                    fails.append("TRUTH_KNOWN row %r is needed by no cell: delete it" % (k[:4],))
        for h in HANDLES:
            if h not in refused_generic:
                fails.append("no instantiation with the handle `%s` was refused: the grid asks nothing of it" % h)
        if both_ok == 0 or both_no == 0:
            fails.append("vacuous: %d cells accepted both ways, %d refused both ways" % (both_ok, both_no))
    for f in fails:
        print("FAIL " + f)
    print("%s: %d cells (%d bodies, %d leaves, %d scenarios), %d accepted both ways, %d refused both ways, %d known differences, "
          "%d accepted programs run%s" % ("FAILED" if fails else "ok", len(res), len(set(r[0] for r in res)),
                                         len(set(r[1] for r in res)), len(SCENARIOS), both_ok, both_no,
                                         len(res) - both_ok - both_no - sum(1 for f in fails if "ONLY AS A GENERIC" in f or "refused only" in f),
                                         ran, "" if args.run else " (--run executes them)"))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
