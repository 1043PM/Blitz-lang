#!/usr/bin/env python3
"""
THE CLOSURE FORMS GRID — a type left out, the receiver dot, and a function's
name in place of the closure that calls it, change nothing.

CLAIM. A call that takes a closure may be written with or without the receiver
dot, the callee's type arguments, each closure parameter's type and the closure's
return type (#1813). Every one of those spellings is the SAME program.

A function's name as the argument, `v.map(f)`, is the program of the closure that
only calls it, `v.map(fn(x) return f(x) end)` (#1834). That closure is refused
where the name can stand (E_FN_WRAPPED), so the two are compared with the refusal
dropped (BLITZ_ABLATE), and without it every one of those closures has to be
refused, by that code and no other (NAMED: way of naming a function x call shape
x element type).

A lazy chain that ends in `collect()` is the `fold` that pushes each element on a
new Vec in the site's arena, and gives what the loop an author would write gives
(COLLECT: chain x place it is written in x element type).

HOW IT IS DECIDED. Not by running them: by the C. For each cell (operation x
element type x receiver x context x body) the fully written prefix form is
compiled, and so is every other subset of the optional parts, on the same line of
the same file; so is every subset of the parts a pipeline, a lazy chain and
each source of a left-out type may leave out (LINES). The emitted C must be the full form's: byte for byte, but for the
name of the function instance made for a call (`Vec_i64_sort__clo0` where the type
argument is written, `Vec_sort__clo0` where it is not), and that by one renaming
of those names, one to one, onto names the other text does not otherwise hold
(same_c). Such a renaming changes no meaning, and neither does an equal text,
whatever the C compiler does, so for the cells below the equivalence is decided
and not sampled. A refused program has no C: there the
diagnostics must be the same codes on the same lines, for every subset. A loop is
other C than a chain: there both are run, and what they build is compared.

WHAT IT DOES NOT PROVE. The cells are finite and the language is not. That the
next cell agrees rests on the design: src/tc_closure_types.blz writes the parts
left out on the tree before any check reads the call, so what follows is one
function of one tree. The grid is the evidence that it does write the same tree.

  tools/closure_forms_grid.py [--compiler BIN] [--jobs N]   the grid; exit 1 on a difference
  tools/closure_forms_grid.py --self-test [...]             a planted difference is reported
"""
import argparse, itertools, os, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

IMPORTS = {"Pool": 'import "std/pool.blz"\n', "Cell": "", "Vec": 'import "std/iter.blz"\n'}

PRELUDE = '''
struct Pt
    n: i64
    w: f64
    s: string
end

union Shape
    Dot(i64)
    Tag(string)
end

struct Bag<T>
    items: Vec<T>
end

struct Cell<T>
    v: T
end

generic fn Cell_apply<T, R>(c: *Cell<T>, f: fn(T) -> R) -> R
    return f(c.v)
end

generic fn Cell_labelled<T, R>(a: *Arena, c: *Cell<T>, f: fn(T) -> R) -> R
    return f(c.v)
end
'''.replace("struct Bag<T>", "generic struct Bag<T>").replace("struct Cell<T>", "generic struct Cell<T>")

# element type -> (an i64 read off x, a bool read off x)
TYPES = {
    "i64": ("x", "x > 1"),
    "u8": ("3", "x > 1"),
    "f64": ("3", "x > 1.5"),
    "bool": ("7", "x"),
    "string": ("x.length", 'x.eq("a")'),
    "Pt": ("x.n", "x.w > 1.5"),
    "*Pt": ("x.n", "x.w > 1.5"),
    "Vec<i64>": ("x.length", "x.length > 1"),
    "Cell<string>": ("x.v.length", 'x.v.eq("a")'),
    "Shape": ("3", "true"),
}

# operation -> (container, callee, type args, other arguments, closure parameters, return type, body)
# `{T}` the element, `{I}` / `{B}` its i64 and bool readings of x.
OPS = {
    "sort": ("Vec", "Vec_sort", ["{T}"], "", [("x", "{T}"), ("y", "{T}")], "i64", "return {I}", None),
    "find": ("Vec", "Vec_find", ["{T}"], "", [("x", "{T}")], "bool", "return {B}", "Result<i64>"),
    "filter": ("Vec", "Vec_filter", ["{T}"], "", [("x", "{T}")], "bool", "return {B}", "Vec<{T}>"),
    "retain": ("Vec", "Vec_retain", ["{T}"], "", [("x", "{T}")], "bool", "return {B}", None),
    "map_same": ("Vec", "Vec_map", ["{T}", "{T}"], "", [("x", "{T}")], "{T}", "return x", "Vec<{T}>"),
    "map_i64": ("Vec", "Vec_map", ["{T}", "i64"], "", [("x", "{T}")], "i64", "return {I}", "Vec<i64>"),
    "map_bool": ("Vec", "Vec_map", ["{T}", "bool"], "", [("x", "{T}")], "bool", "return {B}", "Vec<bool>"),
    "fold": ("Vec", "Vec_fold", ["{T}", "i64"], "0, ", [("x", "i64"), ("y", "{T}")], "i64", "return x + 1", "i64"),
    "with": ("Pool", "Pool_with", ["{T}", "i64"], "k, ", [("x", "*{T}")], "i64", "return 5", "Result<i64>"),
    "apply": ("Cell", "Cell_apply", ["{T}", "i64"], "", [("x", "{T}")], "i64", "return {I}", "i64"),
    "labelled": ("Cell", "Cell_labelled", ["{T}", "i64"], "", [("x", "{T}")], "i64", "return {I}", "i64"),
}

# receiver -> (parameters of the function around it, the receiver's text, its prefix-form argument)
RECEIVERS = {
    "pointer": ("r: *{C}", "r", "r"),
    "field": ("h: *Hold_{N}", "h.c", "&h.c"),
    "local": ("p: *{C}", "l", "&l"),
}

BODIES = {
    "plain": ("", "{body}"),
    "capture": ("cap: i64, ", "if cap > 3 {body} end\n        {body}"),
    "write": ("", "seen = seen + 1\n        {body}"),
    "local": ("", "const kept = x\n        {body}"),
}

CONTEXTS = ["statement", "binding", "return", "nested"]


def mangle(t):
    return re.sub(r"\W+", "_", t.replace("*", "ptr_")).strip("_")


def call(op, T, recv, mask, body):
    """The call written with the optional parts @mask names."""
    cont, callee, targs, extra, params, ret, _, _ = OPS[op]
    f = lambda s: s.replace("{T}", T)
    dot, wt, wr, wp = mask[0], mask[1], mask[2], mask[3:]
    ps = ", ".join(n + (": " + f(t) if wp[i] else "") for i, (n, t) in enumerate(params))
    lit = f"fn({ps})" + (f" -> {f(ret)}" if wr else "") + "\n        " + body + "\n    end"
    _, text, arg = RECEIVERS[recv]
    if dot:
        return f"{text}.{callee.split('_', 1)[1]}({extra}{lit})"
    ta = "<" + ", ".join(f(t) for t in targs) + ">" if wt else ""
    first = "ambient, " if op == "labelled" else ""
    return f"{callee}{ta}({first}{arg}, {extra}{lit})"


def dot_labelled(text):
    return text.replace(".labelled(", ".labelled(ambient, ")


def cell(i, op, T, recv, ctx, bodyk, mask):
    cont, _, _, _, params, ret, body, gives = OPS[op]
    I, B = TYPES[T]
    f = lambda s: s.replace("{T}", T).replace("{I}", I).replace("{B}", B)
    C = f"{cont}<{T}>"
    pre, wrap = BODIES[bodyk]
    b = wrap.replace("{body}", f(body))
    c = call(op, T, recv, mask, b)
    if op == "labelled" and mask[0]:
        c = dot_labelled(c)
    ps = RECEIVERS[recv][0].replace("{C}", C).replace("{N}", mangle(C))
    key = f"k: PoolKey<{T}>, " if cont == "Pool" else ""
    out = f"-> {f(gives)} " if ctx == "return" else ""
    head = f"fn c{i}({pre}{key}{ps}) {out}allocs\n"
    lines = "    mut seen: i64 = 0\n"
    if recv == "local":
        lines += "    mut l = *p\n"
    if ctx == "return":
        return head + lines + f"    return {c}\nend\n"
    if ctx == "nested":
        inner = c.replace("\n", "\n    ")
        use = f"const got = {inner}" if gives else inner
        if gives and gives.startswith("Result"):
            use += "\n        println(got.ok)"
        return (head + lines + "    const n = Cell_apply<i64, i64>(&Cell<i64> { v: 1 }, fn(q: i64) -> i64\n        "
                + use + "\n        return q\n    end)\n    println(n + seen)\nend\n")
    if gives and gives.startswith("Result"):
        return head + lines + f"    const got = {c}\n    println(got.ok)\n    println(seen)\nend\n"
    if ctx == "binding":
        return head + lines + f"    const got = {c}\n    println(seen)\nend\n"
    return head + lines + f"    {c}\n    println(seen)\nend\n"


def cells():
    for op, T, recv, ctx, b in itertools.product(OPS, TYPES, RECEIVERS, CONTEXTS, BODIES):
        gives = OPS[op][7]
        if gives is None and ctx in ("return", "binding"):
            continue                    # it returns nothing
        if ctx == "statement" and gives and gives.startswith("Result"):
            continue                    # a Result dropped is refused: REFUSED below
        yield op, T, recv, ctx, b


def masks(op):
    """Every subset of the optional parts; a dot call has no place for type arguments."""
    n = len(OPS[op][4])
    for m in itertools.product([False, True], repeat=3 + n):
        if m[0] and m[1]:
            continue
        yield m


def full(op):
    return (False, True, True) + (True,) * len(OPS[op][4])


def program(cs, pick):
    kinds = sorted({f"{OPS[c[0]][0]}<{c[1]}>" for c in cs})
    lib = "" if cs[0][0] == "retain" else IMPORTS[OPS[cs[0][0]][0]]     # Vec_retain is the prelude's
    out = lib + PRELUDE + "".join(f"\nstruct Hold_{mangle(k)}\n    c: {k}\nend\n" for k in kinds)
    for i, c in enumerate(cs):
        out += "\n" + cell(i, *c, pick(c))
    # Naming each cell in `main` keeps it: an unreachable function is not emitted.
    out += "\nfn main()\n    mut on = false\n    if on\n"
    for i, (op, T, recv, ctx, b) in enumerate(cs):
        C = f"{OPS[op][0]}<{T}>"
        ty = f"Hold_{mangle(C)}" if recv == "field" else C
        args = ("4, " if b == "capture" else "") + ("PoolKey.none(), " if OPS[op][0] == "Pool" else "")
        made = f"c{i}({args}z{i})"
        if ctx == "return" and OPS[op][7].startswith("Result"):
            made = f"println({made}.ok)"
        out += f"        mut z{i}: *{ty} = null\n        {made}\n"
    return out + "    end\nend\n"


INSTANCE = re.compile(rb"\b[A-Za-z_]\w*__clo\d+\b")
TEXT = re.compile(rb'"(?:[^"\\\n]|\\.)*"')

SYMBOL_ROW = re.compile(rb'"[A-Za-z_]\w*__clo\d+\\t(?:(?!__clo)[^"\\])*\\n"')
# The text of a stop that an overflow gives, and a closure as such a text quotes it
# (`fn(x: i64) -> i64 … end`, the ellipsis in C's octal).
OVERFLOW = re.compile(rb'"overflow: (?:[^"\\\n]|\\.)*"')
QUOTED = re.compile(rb'fn\((?:(?!fn\()[^"])*? \\342\\200\\246 end')


def same_c(a, b):
    """Is @b the text @a under a one-to-one renaming of the closure instances' names?"""
    if a == b:
        return True
    if INSTANCE.split(a) != INSTANCE.split(b):
        return False
    to, back = {}, {}
    for x, y in zip(INSTANCE.findall(a), INSTANCE.findall(b)):
        if to.setdefault(x, y) != y or back.setdefault(y, x) != x:
            return False
    # A name in a string literal is data and may not differ, but for the table a
    # stack trace reads a symbol's Blitz name from: its key is the symbol.
    return all(t == u or SYMBOL_ROW.fullmatch(t) and SYMBOL_ROW.fullmatch(u) for t, u in zip(TEXT.findall(a), TEXT.findall(b)))


def as_named(name_c, closure_c, text):
    """@closure_c with the name in the place of each closure that an overflow message
    quotes, where @name_c quotes the name there and @text, the program that hands it
    over, has that name as an argument on the line the message gives. A message quotes
    the program as it is written, so the two spellings differ there and nowhere else."""
    lines, quoted = text.encode().split(b"\n"), iter(OVERFLOW.findall(name_c))

    def one(m):
        said, parts = next(quoted, b""), QUOTED.split(m.group(0))
        if len(parts) == 1:
            return m.group(0)
        names = re.fullmatch(rb"([A-Za-z_][\w.]*)".join(map(re.escape, parts)), said)
        at = re.search(rb":(\d+)\"$", said)
        if not names or not at or not 0 < int(at.group(1)) <= len(lines):
            return m.group(0)
        line = lines[int(at.group(1)) - 1]
        there = all(re.search(rb"[(,] ?" + re.escape(n) + rb"[,)]", line) for n in names.groups())
        return said if there else m.group(0)
    return OVERFLOW.sub(one, closure_c)


def compile_(compiler, d, text, ablate=""):
    return judged(compiler, d, text, ablate)[0]


def judged(compiler, d, text, ablate="", model=""):
    """What the compiler makes of @text — its C, or its diagnostics' codes and lines —
    and, with @model=1, what the lifetime model reports of it, its walks counted."""
    src, c = os.path.join(d, "p.blz"), os.path.join(d, "p.c")
    if os.path.exists(c):
        os.remove(c)
    open(src, "w").write(text)
    # (`quiet`: a compiler with a code turned off says so on stderr, and names the code.)
    off = "quiet," + ablate if ablate else ""
    r = subprocess.run([compiler, "run", src, c], capture_output=True, text=True, errors="replace", env=dict(os.environ, BLITZ_HOME=ROOT, BLITZ_ABLATE=off, BLITZ_LC_MODEL=model))
    said_by_model = re.sub(r" ms=\d+", "", "\n".join(re.findall(r"^LCMODEL.*", r.stderr, re.M)))
    if r.returncode == 0 and os.path.exists(c):
        return ("c", open(c, "rb").read()), said_by_model
    said = r.stdout + r.stderr
    # A lifetime diagnostic names its lines in the sentence, not in a prefix.
    codes = re.findall(r"(?:^|[\s:])((?:[LTVCRN]\d{3}(?:-[A-Z])?)|E_[A-Z0-9_]+|E\d{3}):", said)
    lines = re.findall(r"p\.blz:(\d+)|\bon line (\d+)", said)
    if r.returncode == 0 or not codes or "internal:" in said:
        return ("broken", said[:300]), said_by_model
    return ("refused", (tuple(sorted(codes)), tuple(sorted(x or y for x, y in lines)))), said_by_model


# Programs the language refuses: a line `@` is the call, in the full form and then in each other one.
R = "struct Pt\n    n: i64\nend\n"
REFUSED = {
    "const receiver": ("fn main()\n    const v: Vec<i64> = Vec.new(ambient, 2)\n    @\nend\n", "sort", "i64", "return x - y", "v", "&v"),
    "after reset": ("fn main()\n    mut a = Arena.new(64)\n    defer a.destroy()\n    mut v: Vec<i64> = Vec.new(&a, 2)\n    v.push(1)\n    a.reset()\n    @\nend\n", "sort", "i64", "return x - y", "v", "&v"),
    "escape": ("fn bad() -> Vec<string>\n    mut a = Arena.new(64)\n    defer a.destroy()\n    mut v: Vec<string> = Vec.new(&a, 2)\n    return @\nend\nfn main()\n    println(bad().length)\nend\n", "map_same", "string", "return x", "v", "&v"),
    "escape filter": ("fn bad() -> Vec<string>\n    mut a = Arena.new(64)\n    defer a.destroy()\n    mut v: Vec<string> = Vec.new(&a, 2)\n    return @\nend\nfn main()\n    println(bad().length)\nend\n", "filter", "string", "return x.length > 1", "v", "&v"),
    "borrow kept": (R + "fn main()\n    mut p: Pool<Pt> = Pool.new(ambient, 2)\n    const k = p.insert(Pt { n: 1 })?\n    mut kept: *Pt = null\n    const g = @\n    println(kept.n)\nend\n", "with", "Pt", "kept = x\n        return 5", "p", "&p"),
    "result dropped": ("fn main()\n    mut v: Vec<i64> = Vec.new(ambient, 2)\n    @\nend\n", "find", "i64", "return x > 1", "v", "&v"),
    "wrong return": ("fn main()\n    mut v: Vec<i64> = Vec.new(ambient, 2)\n    const w = @\n    println(w.length)\nend\n", "filter", "i64", "return x", "v", "&v"),
    "missing return": ("fn main()\n    mut v: Vec<i64> = Vec.new(ambient, 2)\n    const w = @\n    println(w.length)\nend\n", "filter", "i64", "if x > 1 return true end", "v", "&v"),
    "assigned const": ("fn main()\n    mut v: Vec<i64> = Vec.new(ambient, 2)\n    const c: i64 = 1\n    v.push(c)\n    const w = @\n    println(w.length)\nend\n", "filter", "i64", "c = 2\n        return x > 1", "v", "&v"),
    "handed arena freed": ("fn main()\n    mut a = Arena.new(64)\n    defer a.destroy()\n    mut v: Vec<string> = Vec.new(&a, 2)\n    const w = @\n    println(w.length)\nend\n", "filter", "string", "a.reset()\n        return x.length > 1", "v", "&v"),
    "pure body waits": ("import \"std/concurrency.blz\"\nfn f(v: *Vec<i64>) -> i64 performs\n    return @\nend\nfn main()\n    mut v: Vec<i64> = Vec.new(ambient, 2)\n    println(f(&v))\nend\n", "fold", "i64", "Time.sleepMillis(1)\n        return x + 1", "v", "v"),
}


# Pipelines, lazy chains, and each source a left-out type is read from (the slot, an
# initial value, every shape of body): each `[...]` is a part that may be left out, and
# every subset of them is written. {T} the element, {I} / {B} readings of x.
LINES = {
    "pipe filter": "const got = r |> Vec_filter[<{T}>](fn(x[: {T}])[ -> bool]\n        return {B}\n    end)\n    println(got.length)",
    "pipe map": "const got = r |> Vec_map[<{T}, i64>](fn(x[: {T}])[ -> i64]\n        return {I}\n    end)\n    println(got.length)",
    "pipe fold": "const got = r |> Vec_fold[<{T}, i64>](0, fn(a[: i64], x[: {T}])[ -> i64]\n        return a + 1\n    end)\n    println(got)",
    "dot twice": "const got = r.filter(fn(x[: {T}])[ -> bool]\n        return {B}\n    end).map(fn(x[: {T}])[ -> i64]\n        return {I}\n    end)\n    println(got.length)",
    "chain map sum": "const got = r.iter().map(fn(x[: {T}])[ -> i64]\n        return {I}\n    end).sum()\n    println(got)",
    "chain filter count": "const got = r.iter().filter(fn(x[: {T}])[ -> bool]\n        return {B}\n    end).count()\n    println(got)",
    "chain any": "const got = r.iter().any(fn(x[: {T}])[ -> bool]\n        return {B}\n    end)\n    println(got)",
    "chain all": "const got = r.iter().all(fn(x[: {T}])[ -> bool]\n        return {B}\n    end)\n    println(got)",
    "chain three": "const got = r.iter().filter(fn(x[: {T}])[ -> bool]\n        return {B}\n    end).map(fn(x[: {T}])[ -> i64]\n        return {I}\n    end).fold(0, fn(a[: i64], y[: i64])[ -> i64]\n        return a + y\n    end)\n    println(got)",
    "chain fold": "const got = r.iter().fold(0, fn(a[: i64], y[: {T}])[ -> i64]\n        return a + 1\n    end)\n    println(got)",
    "chain fold f64": "const got = r.iter().fold(0.5, fn(a[: f64], y[: {T}])[ -> f64]\n        return a + 1.0\n    end)\n    println(got)",
    "chain fold slot": "const got: f64 = r.iter().fold(0, fn(a[: f64], y[: {T}])[ -> f64]\n        return a + 1.0\n    end)\n    println(got)",
    "chain fold text": "const from: string = \"a\"\n    const got = r.iter().fold(from, fn(a[: string], y[: {T}])[ -> string]\n        return a\n    end)\n    println(got)",
    "chain each": "mut n: i64 = 0\n    r.iter().for_each(fn(x[: {T}])\n        n = n + 1\n    end)\n    println(n)",
    "fold f64": "const got = r.fold(0.5, fn(a[: f64], y[: {T}])[ -> f64]\n        return a + 1.0\n    end)\n    println(got)",
    "fold slot": "const got: f64 = r.fold(0, fn(a[: f64], y[: {T}])[ -> f64]\n        return a + 1.0\n    end)\n    println(got)",
    "fold negative slot": "const got: f64 = r.fold(-1, fn(a[: f64], y[: {T}])[ -> f64]\n        return a + 1.0\n    end)\n    println(got)",
    "fold negative": "const got = r.fold(-1, fn(a[: i64], y[: {T}])[ -> i64]\n        return a + 1\n    end)\n    println(got)",
    "body binding": "const got = r.map(fn(x[: {T}])[ -> i64]\n        const k = {I}\n        return k\n    end)\n    println(got.length)",
    "body for": "const i: string = \"a\"\n    println(i)\n    const got = r.map(fn(x[: {T}])[ -> i64]\n        for i in 0 .. 3\n            if i > 1 return i end\n        end\n        return 0\n    end)\n    println(got.length)",
    "body literal first": "const got = r.map(fn(x[: {T}])[ -> f64]\n        if {B} return 1 end\n        const w: f64 = 2.5\n        return w\n    end)\n    println(got.length)",
    "body null first": "const keep: *Pt = null\n    const got = r.map(fn(x[: {T}])[ -> *Pt]\n        if {B} return null end\n        const w: *Pt = keep\n        return w\n    end)\n    println(got.length)",
    "body else": "const got = r.map(fn(x[: {T}])[ -> string]\n        if {B}\n            return \"a\"\n        else\n            return \"b\"\n        end\n    end)\n    println(got.length)",
    "body match": "const s: Shape = Shape.Dot(4)\n    const got = r.map(fn(x[: {T}])[ -> i64]\n        match s\n            case Shape.Dot(m) => return m\n            case Shape.Tag(m) => return m.length\n        end\n    end)\n    println(got.length)",
    "body match one name": "const s: Shape = Shape.Dot(4)\n    const m: i64 = 7\n    println(m)\n    const got = r.map(fn(x[: {T}])[ -> string]\n        match s\n            case Shape.Dot(m) => println(m)\n            case Shape.Tag(m) => return m\n        end\n        return \"n\"\n    end)\n    println(got.length)",
    "body closure inside": "const got = r.map(fn(x[: {T}])[ -> i64]\n        const q = Cell_apply(&Cell<i64> { v: 1 }, fn(z: i64) -> bool\n            return z > 0\n        end)\n        println(q)\n        return {I}\n    end)\n    println(got.length)",
    "body scratch": "const got = r.map(fn(x[: {T}])[ -> i64]\n        with arena(64) as sc\n            const k = {I}\n            return k\n        end\n    end)\n    println(got.length)",
    "chain prefix head": "const got = Vec_iter<{T}>(r).map(fn(x[: {T}])[ -> i64]\n        return {I}\n    end).sum()\n    println(got)",
}


# A call that takes a function -> (its text, the parameters it hands the function,
# what it takes back); `@` is the argument.
SHAPES = {
    "map": ("println(r.map(@).length)", ["{T}"], "i64"),
    "filter": ("println(r.filter(@).length)", ["{T}"], "bool"),
    "retain": ("mut l = *r\n    l.retain(@)", ["{T}"], "bool"),
    "find": ("const got = r.find(@)\n    println(got.ok)", ["{T}"], "bool"),
    "sort": ("mut l = *r\n    l.sort(@)", ["{T}", "{T}"], "i64"),
    "fold": ("println(r.fold(0, @))", ["i64", "{T}"], "i64"),
    "prefix": ("println(Vec_map(r, @).length)", ["{T}"], "i64"),
    "written": ("println(Vec_map<{T}, i64>(r, @).length)", ["{T}"], "i64"),
    "pipe": ("const got = r |> Vec_map(@)\n    println(got.length)", ["{T}"], "i64"),
    "slot": ("const got: Vec<i64> = r.map(@)\n    println(got.length)", ["{T}"], "i64"),
    "plain": ("each_{N}(r, @)", ["{T}"], "void"),
    "chain map": ("println(r.iter().map(@).sum())", ["{T}"], "i64"),
    "chain map then": ("println(r.iter().map(@).filter(fn(z) return z > 0 end).map(fn(z) return z + 1 end).count())", ["{T}"], "i64"),
    "chain filter": ("println(r.iter().filter(@).count())", ["{T}"], "bool"),
    "chain any": ("println(r.iter().any(@))", ["{T}"], "bool"),
    "chain fold": ("println(r.iter().fold(0, @))", ["i64", "{T}"], "i64"),
    "chain each": ("r.iter().for_each(@)", ["{T}"], "void"),
    "nested": ("println(Cell_apply(&Cell<i64> { v: 1 }, fn(q) return r.map(@).length end))", ["{T}"], "i64"),
}

# How the function is named -> (its declaration, its name, the name a call of it
# writes, how the function around the call is declared and called). `{P}` the
# function's parameters, `{R}` its return, `{B}` its body, `{i}` the cell.
NAMED = {
    "declared": ("fn fn_{i}({P}){R}\n    {B}\nend\n", "fn_{i}", "fn_{i}", ""),
    "allocates": ("fn fn_{i}({P}){R} allocs\n    println(\"a\".concat(ambient, \"b\"))\n    {B}\nend\n", "fn_{i}", "fn_{i}", ""),
    "member": ("fn Pt_do_{i}({P}){R}\n    {B}\nend\n", "Pt.do_{i}", "Pt.do_{i}", ""),
    "generic": ("generic fn fn_{i}<E>({G}){R}\n    {C}\nend\n", "fn_{i}", "fn_{i}<{T}>", ""),
    "parameter": ("fn given_{i}({P}){R}\n    {B}\nend\n", "f", "f", "f"),
    "parameter two deep": ("fn given_{i}({P}){R}\n    {B}\nend\n", "f", "f", "ff"),
    "parameter of a generic": ("fn given_{i}({P}){R}\n    {B}\nend\n", "f", "f", "<f>"),
}


def named_program(T, form):
    """Every way of naming a function in every call shape; @form writes the argument:
    the name, the closure that calls it, or that closure with its types."""
    I, B = TYPES[T]
    fill = lambda s: s.replace("{T}", T).replace("{N}", mangle(T))
    out = IMPORTS["Vec"] + PRELUDE + fill("\nfn each_{N}(r: *Vec<{T}>, body: fn({T}))\n    body(r[0])\nend\n")
    calls, n = "", 0
    for (kind, (decl, name, callee, around)), (shape, (text, params, ret)) in itertools.product(NAMED.items(), SHAPES.items()):
        n += 1
        names = ["y", "x"] if len(params) == 2 else ["x"]
        T_in = "E" if around == "<f>" else T
        ts = [p.replace("{T}", T) for p in params]
        inner = [p.replace("{T}", T_in) for p in params]
        gives = {"i64": I, "bool": B, "void": "println(1)"}[ret]
        fixed = {"i64": "3", "bool": "true", "void": "println(1)"}[ret]
        back = lambda e: e if ret == "void" else "return " + e
        to = "" if ret == "void" else " -> " + ret
        cell = lambda s: fill(s.replace("{P}", ", ".join(f"{a}: {t}" for a, t in zip(names, ts)))
                              .replace("{G}", ", ".join(f"{a}: {'E' if p == '{T}' else p}" for a, p in zip(names, params)))
                              .replace("{R}", to).replace("{B}", back(gives)).replace("{C}", back(fixed)).replace("{i}", str(n)))
        out += "\n" + cell(decl)
        # A closure parameter has no parameter names of its own to give the closure.
        ps = names if not around else ["x"] if len(params) == 1 else ["x1", "x2"]
        arg = cell(name)
        if form != "name":
            head = ", ".join(f"{a}: {t}" for a, t in zip(ps, inner)) + ")" + to if form == "typed" else ", ".join(ps) + ")"
            arg = f"fn({head} {back(cell(callee) + '(' + ', '.join(ps) + ')')} end"
        sig = f"fn({', '.join(inner)}){to}"
        body = fill(text).replace("@", arg)
        generic = ""
        if around == "<f>":
            # Its own type parameter where the call reads nothing of the element.
            generic, body = "generic ", fill(text.replace("{T}", "E").replace("each_{N}", "each_any")).replace("@", arg)
        targ = "<E>" if generic else ""
        out += f"\n{generic}fn c{n}{targ}(r: *Vec<{T_in}>{', f: ' + sig if around else ''}) allocs\n    {body}\nend\n"
        if around == "ff":
            out += f"\nfn d{n}(r: *Vec<{T}>, h: {sig}) allocs\n    c{n}(r, h)\nend\n"
        targs = f"<{T}>" if generic else ""
        calls += f"        {'d' if around == 'ff' else 'c'}{n}{targs}(z{', given_' + str(n) if around else ''})\n"
    out += "\ngeneric fn each_any<E>(r: *Vec<E>, body: fn(E))\n    body(r[0])\nend\n"
    return out + f"\nfn main()\n    mut on = false\n    if on\n        mut z: *Vec<{T}> = null\n{calls}    end\nend\n", n


# Programs refused for what the function named does -> (the text, where `@` is the
# argument; the parameters the closure that calls it has).
NAMED_REFUSED = {
    "frees the arena": ("fn f(x: *Arena)\n    x.reset()\nend\nfn make(a: *Arena, g: fn(*Arena)) -> string\n    const s = \"a\".concat(a, \"b\")\n    g(a)\n    return s\nend\nfn main()\n    mut a = Arena.new(64)\n    defer a.destroy()\n    println(make(&a, @))\nend\n", "x"),
    "a parameter that frees": ("fn low(a: *Arena, g: fn(*Arena)) -> string\n    const s = \"a\".concat(a, \"b\")\n    g(a)\n    return s\nend\nfn make(a: *Arena, f: fn(*Arena)) -> string\n    const t = \"a\".concat(a, \"b\")\n    println(low(a, @))\n    return t\nend\nfn main()\n    mut a = Arena.new(64)\n    defer a.destroy()\n    println(make(&a, fn(x) x.reset() end))\nend\n", "x"),
    "keeps what it is handed": ("struct K\n    s: string\nend\nstruct H\n    p: *K\nend\nfn f(h: H, s: string) -> i64\n    h.p.s = s\n    return s.length\nend\nfn lend(h: H, g: fn(H, string) -> i64) -> i64\n    mut a = Arena.new(64)\n    defer a.destroy()\n    const t: string = \"a\".concat(&a, \"b\")\n    return g(h, t)\nend\nfn relay(h: H, g: fn(H, string) -> i64) -> i64\n    return lend(h, g)\nend\nfn outer(h: H) -> i64\n    return relay(h, @)\nend\nfn main()\n    mut k: K = K { s: \"\" }\n    mut h: H = H { p: &k }\n    println(outer(h))\n    println(k.s)\nend\n", "h, s"),
    "returns its argument": ("fn f(s: string) -> string\n    return s\nend\nfn lend(g: fn(string) -> string) -> string\n    mut a = Arena.new(64)\n    defer a.destroy()\n    return g(\"a\".concat(&a, \"b\"))\nend\nfn main()\n    println(lend(@))\nend\n", "s"),
    "an effect in a function declared to have none": ("import \"std/concurrency.blz\"\nfn f(x: i64) -> i64\n    Time.sleepMillis(x)\n    return x\nend\nfn app(g: fn(i64) -> i64) -> i64\n    return g(1)\nend\nfn calm() -> i64 performs\n    return app(@)\nend\nfn main()\n    println(calm())\nend\n", "x"),
    "an effect the file does not allow": ("allow stdio\nfn f(x: i64) -> i64 performs fs allocs\n    println(File.exists(ambient, \"a\") ?? false)\n    return x\nend\nfn app(g: fn(i64) -> i64) -> i64\n    return g(1)\nend\nfn main()\n    println(app(@))\nend\n", "x"),
    "allocates with no ambient": ("fn f(x: i64) -> string allocs\n    return f\"{x}\"\nend\nfn app(g: fn(i64) -> string) -> i64\n    return g(1).length\nend\nfn plain() -> i64\n    return app(@)\nend\nfn main()\n    println(plain())\nend\n", "x"),
    "another type": ("fn f(x: string) -> i64\n    return x.length\nend\nfn app(g: fn(i64) -> i64) -> i64\n    return g(1)\nend\nfn main()\n    println(app(@))\nend\n", "x"),
    "another return": ("fn f(x: i64) -> string\n    return \"a\"\nend\nfn app(g: fn(i64) -> i64) -> i64\n    return g(1)\nend\nfn main()\n    println(app(@))\nend\n", "x"),
    "itself without end": ("fn rec(n: i64, f: fn(i64) -> i64) -> i64\n    if n == 0 return f(0) end\n    return rec(n - 1, @)\nend\nfn main()\n    println(rec(3, fn(x) return x + 1 end))\nend\n", "x"),
    "no closure goes there": ("import \"std/iter.blz\"\nfn f(x: i64) -> i64\n    return x\nend\nfn main()\n    mut v: Vec<i64> = Vec.new(ambient, 1)\n    v.push(1)\n    println(v.map(@)[0] + nothing)\nend\n", "x"),
}


# A chain that ends in a Vec -> (its links, the loop that does the same for one
# element `x` of `r`, pushing on `w`). {U} what it holds, {T} / {I} / {B} as above.
COLLECT = {
    "none": ("", "w.push(x)", "{T}"),
    "filter": (".filter(fn(x) return {B} end)", "if {B} w.push(x) end", "{T}"),
    "map": (".map(fn(x) return {I} end)", "w.push({I})", "i64"),
    "map text": (".map(fn(x) return \"n\".concat({A}, \"!\") end)", "w.push(\"n\".concat({A}, \"!\"))", "string"),
    "filter map": (".filter(fn(x) return {B} end).map(fn(x) return {I} end)", "if {B} w.push({I}) end", "i64"),
    "map filter": (".map(fn(x) return {I} end).filter(fn(k) return k > 1 end)", "const k: i64 = {I}\n        if k > 1 w.push(k) end", "i64"),
    "by name": (".map(read_{N})", "w.push(read_{N}(x))", "i64"),
}
# Where it is written -> (the function around it, `@` the chain or a call of the
# loop; the arena it allocates in there).
PLACES = {
    "allocs": ("fn {f}(r: *Vec<{T}>) -> i64 allocs\n    const got = @\n    return seen_{M}(&got)\nend\n", "ambient"),
    "returned": ("fn {f}_v(r: *Vec<{T}>) -> Vec<{U}> allocs\n    return @\nend\nfn {f}(r: *Vec<{T}>) -> i64 allocs\n    const got = {f}_v(r)\n    return seen_{M}(&got)\nend\n", "ambient"),
    "parameter": ("fn {f}_a(a: *Arena, r: *Vec<{T}>) -> Vec<{U}>\n    return @\nend\nfn {f}(r: *Vec<{T}>) -> i64 allocs\n    const got = {f}_a(ambient, r)\n    return seen_{M}(&got)\nend\n", "a"),
    "own arena": ("fn {f}(r: *Vec<{T}>) -> i64\n    mut own = Arena.new(4096)\n    defer own.destroy()\n    const got = @\n    return seen_{M}(&got)\nend\n", "&own"),
    "block": ("fn {f}(r: *Vec<{T}>) -> i64\n    mut n: i64 = 0\n    with arena(4096) as b\n        const got = @\n        n = seen_{M}(&got)\n    end\n    return n\nend\n", "ambient"),
    "closure": ("fn {f}(r: *Vec<{T}>) -> i64 allocs\n    return Cell_apply(&Cell<i64> { v: 1 }, fn(q)\n        const got = @\n        return q + seen_{M}(&got)\n    end)\nend\n", "ambient"),
}
# Two values of each element type, the second one kept by {B} where any is.
VALUES = {
    "i64": "1|2", "u8": "1|2", "f64": "1.0|2.5", "bool": "false|true", "string": '"bc"|"a"',
    "Pt": 'Pt { n: 1, w: 1.0, s: "a" }|Pt { n: 7, w: 2.0, s: "b" }', "*Pt": 'alloc Pt { n: 1, w: 1.0, s: "a" }|alloc Pt { n: 7, w: 2.0, s: "b" }',
    "Vec<i64>": "one|two", "Cell<string>": 'Cell<string> { v: "bc" }|Cell<string> { v: "a" }', "Shape": 'Shape.Dot(4)|Shape.Tag("a")',
}


FOLD = ".fold(Vec_new<{U}>({A}, 8), fn(sofar: Vec<{U}>, x: {U}) -> Vec<{U}>\nmut out = sofar\nout.push(x)\nreturn out\nend)"


def ends(form, U, arena):
    """The end of a chain: `collect`, or the `fold` it is. The two take the same lines."""
    return ".collect()" if form == "collect" else FOLD.replace("{U}", U).replace("{A}", arena)


def pad(form, text):
    return text.replace("@@", "\n" * FOLD.count("\n") if form == "collect" else "")


def unlined(text):
    """@text without the line numbers of its sites: the lines inside a written-out fold are not the `collect`'s."""
    return re.sub(rb"(?m)^#line .*\n|(?<=\.blz:)\d+", b"", text) if isinstance(text, bytes) else re.sub(r"\bline \d+|\.blz:\d+", "", text)


def collect_cells():
    """Chain x place x element type."""
    return ((T, chain, place) for T, chain, place in itertools.product(TYPES, COLLECT, PLACES))


def collect_program(form):
    """Every chain in every place over every element type, each printing what it built;
    @form ends it: `collect`, the `fold` it is, or a loop with no chain."""
    out, calls, n = PRELUDE, "", 0
    for T in TYPES:
        I, B = TYPES[T]
        fill = lambda s, U: s.replace("{T}", T).replace("{I}", I).replace("{B}", B).replace("{U}", U.replace("{T}", T)).replace("{N}", mangle(T)).replace("{M}", mangle(U.replace("{T}", T)))
        out += fill("\nfn read_{N}(x: {T}) -> i64\n    return {I}\nend\n", T)
        # The length, the capacity and every element: what tells two Vecs apart.
        out += fill("\nfn seen_{N}(v: *Vec<{T}>) -> i64\n    mut n: i64 = v.length * 1000 + v.capacity\n    for i in 0 .. v.length\n        const x: {T} = v[i]\n        n = n * 3 + {I}\n        if {B} n = n + 1 end\n    end\n    return n\nend\n", T)
        two = VALUES[T].split("|")
        calls += f"    mut z_{mangle(T)}: Vec<{T}> = Vec.new(ambient, 4)\n" + "".join(f"    z_{mangle(T)}.push({two[k % 2]})\n" for k in range(11))
        for _, chain, where in (c for c in collect_cells() if c[0] == T):
            (links, step, U), (place, arena) = COLLECT[chain], PLACES[where]
            links, step = links.replace("{A}", arena), step.replace("{A}", "ambient")
            n += 1
            if form == "loop":
                out += fill(f"\nfn loop{n}(r: *Vec<{{T}}>) -> Vec<{{U}}> allocs\n    mut w: Vec<{{U}}> = Vec.new(ambient, 8)\n    for i in 0 .. r.length\n        const x: {{T}} = r[i]\n        {step}\n    end\n    return w\nend\n", U)
                made = f"loop{n}(r)"
            else:
                made = f"r.iter(){fill(links, U)}{ends(form, U.replace('{T}', T), arena)}"
            out += "\n" + pad(form, fill(place, U).replace("{f}", f"c{n}").replace("@\n", made + "@@\n"))
            calls += f"    println(c{n}(&z_{mangle(T)}))\n"
    return out + "\nfn main()\n    mut one: Vec<i64> = Vec.new(ambient, 2)\n    one.push(1)\n    mut two: Vec<i64> = Vec.new(ambient, 2)\n    two.push(1)\n    two.push(2)\n" + calls + "end\n", n


# Programs with a chain that ends in a Vec, refused for where that Vec goes.
COLLECT_REFUSED = {
    "after its arena": ("string", "ambient", "fn main()\n    mut a = Arena.new(64)\n    mut v: Vec<i64> = Vec.new(ambient, 2)\n    const w = v.iter().map(fn(x) return String.fromInt(&a, x) end)@\n    a.destroy()\n    println(w[0])\nend\n"),
    "kept past its block": ("i64", "ambient", "fn main()\n    mut v: Vec<i64> = Vec.new(ambient, 2)\n    mut w: Vec<i64> = Vec.new(ambient, 2)\n    with arena(64) as b\n        w = v.iter()@\n    end\n    println(w[0])\nend\n"),
    "returned from its block": ("i64", "ambient", "fn f(v: *Vec<i64>) -> Vec<i64>\n    with arena(64) as b\n        return v.iter()@\n    end\nend\nfn main()\n    mut v: Vec<i64> = Vec.new(ambient, 2)\n    println(f(&v).length)\nend\n"),
    "a link frees its arena": ("string", "ambient", "fn main()\n    mut a = Arena.new(64)\n    defer a.destroy()\n    mut v: Vec<string> = Vec.new(&a, 2)\n    const w = v.iter().filter(fn(x)\n        a.reset()\n        return true\n    end)@\n    println(w[0])\nend\n"),
}


def line_program(name, T, keep):
    I, B = TYPES[T]
    parts = re.split(r"\[([^\]]*)\]", LINES[name])
    out = "".join(p if i % 2 == 0 else (p if keep[i // 2] else "") for i, p in enumerate(parts))
    out = out.replace("{T}", T).replace("{I}", I).replace("{B}", B)
    # A lazy chain is the compiler's own and imports nothing.
    return ((IMPORTS["Vec"] if not name.startswith("chain") else "") + PRELUDE + f"\nfn c(r: *Vec<{T}>) allocs\n    {out}\nend\n\n"
            f"fn main()\n    mut on = false\n    if on\n        mut z: *Vec<{T}> = null\n        c(z)\n    end\nend\n")


def line_parts(name):
    return len(re.findall(r"\[[^\]]*\]", LINES[name]))


def refused_text(name, mask):
    tmpl, op, T, body, text, arg = REFUSED[name]
    RECEIVERS["_"] = ("", text, arg)
    imp = 'import "std/pool.blz"\n' if op == "with" else 'import "std/iter.blz"\n'
    return imp + tmpl.replace("@", call(op, T, "_", mask, body))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--compiler", default=os.path.join(ROOT, "build", "blitzc"))
    ap.add_argument("--jobs", type=int, default=2)
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--lines", action="store_true", help="only LINES, NAMED and the refused programs")
    ap.add_argument("--named", action="store_true", help="only NAMED and NAMED_REFUSED")
    ap.add_argument("--collect", action="store_true", help="only COLLECT and COLLECT_REFUSED")
    a = ap.parse_args()
    all_cells = list(cells())
    groups = {}
    for c in all_cells:
        groups.setdefault((c[0], c[1]), []).append(c)
    bad, compared, ncells = [], 0, 0
    with tempfile.TemporaryDirectory() as tmp:
        def group(item):
            n, ((op, T), cs) = item
            d = os.path.join(tmp, str(n)); os.mkdir(d)
            want = compile_(a.compiler, d, program(cs, lambda c: full(op)))
            if want[0] != "c":
                return [f"{op} {T}: the full form is refused: {want[1]}"], 0, len(cs)
            out, k = [], 0
            for m in masks(op):
                if m == full(op):
                    continue
                got = compile_(a.compiler, d, program(cs, lambda c: m))
                if a.self_test and k == 0:
                    got = ("c", got[1] + b" ") if got[0] == "c" else got
                k += 1
                if got[0] != "c" or not same_c(want[1], got[1]):
                    out.append(f"{op} {T} {m}: " + (str(got[1])[:300] if got[0] != "c" else "another C"))
            return out, k * len(cs), len(cs)

        def line(item):
            n, (name, T) = item
            d = os.path.join(tmp, f"l{n}"); os.mkdir(d)
            k = line_parts(name)
            want = compile_(a.compiler, d, line_program(name, T, (True,) * k))
            if want[0] != "c":
                return [f"{name} {T}: the full form is refused: {want[1]}"], 0, 1
            out = []
            for m in itertools.product([False, True], repeat=k):
                got = compile_(a.compiler, d, line_program(name, T, m)) if not all(m) else want
                if got[0] != "c" or not same_c(want[1], got[1]):
                    out.append(f"{name} {T} {m}: " + (str(got[1])[:300] if got[0] != "c" else "another C"))
            return out, 2 ** k - 1, 1

        def refusal(item):
            n, name = item
            d = os.path.join(tmp, "r" + str(n)); os.mkdir(d)
            op = REFUSED[name][1]
            want = compile_(a.compiler, d, refused_text(name, full(op)))
            if want[0] != "refused":
                return [f"refused/{name}: the full form gave no diagnostic: {want[1][:200]!r}"], 0, 1
            out, k = [], 0
            for m in masks(op):
                if m == full(op):
                    continue
                k += 1
                got = compile_(a.compiler, d, refused_text(name, m))
                if got != want:
                    out.append(f"refused/{name} {m}: {got[1] if got[0] != 'c' else 'ACCEPTED'}, and the full form {want[1]}")
            return out, k, 1

        def named(item):
            n, T = item
            d = os.path.join(tmp, f"n{n}"); os.mkdir(d)
            by_name, k = named_program(T, "name")
            want, model = judged(a.compiler, d, by_name, model="1")
            if want[0] != "c":
                return [f"named {T}: a function's name is refused: {want[1]}"], 0, k
            out = []
            for form in ("closure", "typed"):
                text = named_program(T, form)[0]
                got, said = judged(a.compiler, d, text, "E_FN_WRAPPED", "1")
                if said != model or "LCMODEL verdict" not in said:
                    out.append(f"named {T} {form}: the lifetime model says {said[-300:]}, and of the name {model[-300:]}")
                if got[0] != "c" or not same_c(want[1], as_named(want[1], got[1], by_name)):
                    out.append(f"named {T} {form}: " + (str(got[1])[:300] if got[0] != "c" else "another C"))
                got = compile_(a.compiler, d, text)
                if got[0] != "refused" or got[1][0] != ("E_FN_WRAPPED",) * k:
                    out.append(f"named {T} {form}: {k} closures only call a function, and the compiler says {str(got[1])[:300]}")
            return out, 2 * k, k

        def named_refusal(item):
            n, name = item
            d = os.path.join(tmp, f"m{n}"); os.mkdir(d)
            text, ps = NAMED_REFUSED[name]
            back = "return " if re.search(r"fn f\([^)]*\) ->|f: fn\([^)]*\) ->", text) else ""
            want = judged(a.compiler, d, text.replace("@", "f"), model="1")
            got = judged(a.compiler, d, text.replace("@", f"fn({ps}) {back}f({ps}) end"), "E_FN_WRAPPED", "1")
            # What the shipped checker does not see is the model's to refuse (#1084).
            refused = want[0][0] == "refused" or re.search(r"^LCMODEL L\d", want[1], re.M)
            if not refused or got != want and not (want[0][0] == got[0][0] == "c" and same_c(want[0][1], got[0][1]) and want[1] == got[1]):
                return [f"named refused/{name}: the name gives {want[0][0], want[0][1][:200], want[1][:300]}, and the closure {got[0][0], got[0][1][:200], got[1][:300]}"], 1, 1
            return [], 1, 1

        def collected(what):
            d = os.path.join(tmp, "c" + what.replace(" ", "_")); os.mkdir(d)
            if what in COLLECT_REFUSED:
                U, arena, text = COLLECT_REFUSED[what]
                # A message names the end as the author wrote it, so there alone the two differ.
                got, want = (judged(a.compiler, d, pad(form, text.replace("@\n", ends(form, U, arena) + "@@\n")), model="1") for form in ("collect", "fold"))
                if want[0][0] != "refused" or got[0][1][0] != want[0][1][0] or unlined(got[1]) != unlined(want[1]).replace(".fold(…)", ".collect()"):
                    return [f"collect refused/{what}: collect gives {got[0][1][:200], got[1][:300]}, and the fold {want[0][1][:200], want[1][:300]}"], 1, 1
                return [], 1, 1
            text, k = collect_program(what)
            got, said = judged(a.compiler, d, text, model="1")
            if got[0] != "c":
                return [f"{what}: refused: {got[1]}"], 0, k
            got = got[0], got[1].replace(d.encode(), b"")
            if what == "fold":
                return (got[1], said), k, 0
            exe = os.path.join(d, "p")
            r = subprocess.run(["bash", "-c", '. tools/cflags.sh; exec gcc $BLZ_CSEM -w -O0 -I lib "$1" -o "$2" -lm', "cc", os.path.join(d, "p.c"), exe], cwd=ROOT, capture_output=True, text=True)
            r = subprocess.run([exe], capture_output=True, text=True, errors="replace") if r.returncode == 0 else r
            return (got[1], said, r.returncode, r.stdout + r.stderr), k, k if what == "collect" else 0

        def judge_collect(res):
            """The three programs' C, model and output, compared; the rest as they are."""
            three, rest = res[:3], res[3:]
            broken = [r for r in three if isinstance(r[0], list)]
            if broken:
                return broken + rest
            (c, model, code, printed), (c2, model2), (_, _, code3, printed3) = (r[0] for r in three)
            out = []
            if unlined(c) != unlined(c2): out.append("collect: another C than the fold it is")
            if unlined(model) != unlined(model2) or "LCMODEL verdict" not in model: out.append(f"collect: the lifetime model says {model[-300:]}, and of the fold {model2[-300:]}")
            if code != 0 or code3 != 0 or len(printed.split()) != three[0][1]: out.append(f"collect: a program did not run: {code} {code3} {printed[-200:]}")
            if printed != printed3: out.append("collect: builds another Vec than the loop: cells " + str([i + 1 for i, (x, y) in enumerate(zip(printed.split(), printed3.split())) if x != y][:20]))
            return [(out, three[1][1] + three[2][1], three[0][1])] + rest

        only = a.lines or a.named or a.collect
        with ThreadPoolExecutor(a.jobs) as ex:
            accepted = [] if only else list(ex.map(group, enumerate(groups.items())))
            lines = [] if a.self_test or a.named or a.collect else list(ex.map(line, enumerate(itertools.product(LINES, TYPES))))
            refused = [refusal(x) for x in enumerate(REFUSED)]
            by_name = [] if a.self_test or a.collect else list(ex.map(named, enumerate(TYPES))) + list(ex.map(named_refusal, enumerate(NAMED_REFUSED)))
            by_name += [] if a.self_test or a.named else judge_collect(list(ex.map(collected, ["collect", "fold", "loop"] + list(COLLECT_REFUSED))))
    for res in accepted + lines + refused + by_name:
        bad += res[0]; compared += res[1]; ncells += res[2]
    if a.self_test:
        for x, y, ok in ((b"f__clo0 g__clo1 f__clo0", b"h__clo0 g__clo1 h__clo0", True), (b"f__clo0 g__clo1", b"h__clo0 h__clo0", False),
                         (b"f__clo0 f__clo0", b"f__clo0 h__clo0", False), (b"f__clo0(1)", b"h__clo0(2)", False), (b'"f__clo0"', b'"h__clo0"', False),
                         (rb'"f__clo0\tf\n"', rb'"h__clo0\tf\n"', True), (rb'"f__clo0\tf\n"', rb'"h__clo0\th\n"', False)):
            if same_c(x, y) != ok:
                print(f"✗ closure forms self-test: same_c({x}, {y}) is not {ok}"); return 1
        # A name and the closure that calls it, quoted by a message: only that quote may differ.
        by_name, elided = 'add(a, b, "overflow: r.map(f).sum() at p.blz:1")', "fn(x: i64) -> i64 \\342\\200\\246 end"
        by_closure = by_name.replace("(f)", f"({elided})")
        for x, y, ok in ((by_name, by_closure, True), (by_name.replace("(f)", "(g)"), by_closure, False),
                         (by_name, by_closure.replace("p.blz:1", "p.blz:2"), False), (by_name, by_closure.replace("sum()", "count()"), False),
                         (by_name, by_closure.replace("r.map", "s.map"), False), (by_name, by_closure.replace("add(a, b", "sub(a, b"), False),
                         (by_name, by_closure.replace("add(a, b", "add(b, a"), False), (by_name, by_closure + " ", False),
                         (by_name.replace("overflow: ", ""), by_closure.replace("overflow: ", ""), False)):
            if same_c(x.encode(), as_named(x.encode(), y.encode(), "r.map(f).sum()\n")) != ok:
                print(f"✗ closure forms self-test: {x} and {y} are not judged {ok}"); return 1
        if len([b for b in bad if b.endswith("another C")]) != len(groups):
            print("✗ closure forms self-test: a planted byte was not reported in every group"); return 1
        print(f"✓ closure forms self-test: one byte planted in each of {len(groups)} groups is reported"); return 0
    for b in bad[:40]:
        print("  ✗ " + b)
    print(f"{'✗' if bad else '✓'} closure forms: {ncells} calls, {compared} other spellings of them, {len(bad)} difference(s); "
          f"{len(NAMED) * len(SHAPES) * len(TYPES)} functions handed over by name, each the closure that calls it; "
          f"{len(list(collect_cells()))} chains that end in a Vec, each the loop that builds it; "
          f"{len(REFUSED) + len(NAMED_REFUSED) + len(COLLECT_REFUSED)} refused programs keep their diagnostics in every spelling")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
