#!/usr/bin/env python3
"""
POINTERS INTO THE MIDDLE OF A VALUE — programs where a pointer leads to a part of a struct or of a Result, and a member it
reaches has the name of a member of the whole.

WHY. The lifetime model keeps some members of a value in cells of their own: a Result's error, and each Arena of a value that
holds several. Which cell a member is in is a question of its path from the value's start. Asked by the member's last step
alone, or by the path from where a pointer leads, it takes one for another: `p.x`, `p` a pointer to `s.b`, for `s.x`
(#1842). No case had two members of one name at two depths, so nothing said it.

A program is a tree of structs and Results whose member names repeat at different depths (NAMES), one leaf of it the one
that matters; a pointer to some part above that leaf, got in one of many ways (a callee, a generic, one of two, a holder,
a Vec, a parameter, a closure); then a write, a free and a read, each by the whole's name or through the pointer.
  text    the leaf is text, or a Result with a text, and its arena is freed
  arena   the leaf is an Arena, and what is made in it is read after one of the tree's arenas is reset
  text_result, arena_result
          the same with more Results on the way, Arenas in them too, and members named as a Result's own, a string's
          and a Vec's
  steps_arena, steps_pointer, steps_text, steps_error
          several pointers to parts of one value, several of one type, and a few steps by any of them; the leaves are Arenas,
          pointers to arenas, texts, or Results with a text
  linked  two objects that point at each other, not drawn but every pair of a making and a free, in the seed's order

NOTHING HERE SAYS SAFE OR UNSAFE: tools/lc_model_gate.py (middle_pointers) runs each one that the model accepts. By hand:
    tools/lc_middle_gen.py <seed> <n>        # n programs of each family, printed
"""
import itertools
import random
import re
import sys

MAIN = """fn main()
    mut k = Arena.new(1024)
    match @run(&k)
        case Ok => println("end")
        case Error(m) => println(m)
    end
    k.destroy()
end
"""


def named(src, pre):
    """Types and functions of one program, behind names of its own."""
    return re.sub("@(?=[a-z])", pre + "_", re.sub("@(?=[A-Z])", pre.upper() + "_", src))


def single(p):
    return named(p.src + "\n" + MAIN, "z")


# Set for each family (make): a member's names, and how often a tree's step is a Result, of text and of arenas.
NAMES, OK_TEXT, OK_ARENA = ("x", "y", "q"), 0.35, 0.0

class T:       # a type: leaf (str, resi, ress, arena), struct (fields) or ok (a Result of a type)
    n = 0
    def __init__(s, k, kids=None): s.k, s.kids, s.name = k, kids or [], None
    def ty(s): return {"str": "string", "resi": "Result<i64>", "ress": "Result<string>", "arena": "Arena"}.get(s.k) or (s.name if s.k == "st" else f"Result<{s.kids[0][1].ty()}>")

def tree(r, depth, leaf, arenas):
    """(type, path to the leaf that matters)"""
    if depth == 0: return T(leaf), []
    if r.random() < (OK_ARENA if arenas else OK_TEXT):
        t, p = tree(r, depth - 1, leaf, arenas)
        return T("ok", [("value", t)]), ["value"] + p
    names = list(NAMES); r.shuffle(names); n = r.choice((2, 2, 3)); at = r.randrange(n); kids = []; path = None
    for i in range(n):
        if i == at: t, p = tree(r, depth - 1, leaf, arenas); path = [names[i]] + p
        else:
            t = T(leaf) if r.random() < 0.7 else (tree(r, 1, leaf, arenas)[0] if depth > 1 else T(leaf))
        kids.append((names[i], t))
    return T("st", kids), path

def decl(t, out):
    for _, k in t.kids: decl(k, out)
    if t.k == "st":
        t.name = f"@S{len(out)}"; out.append(f"struct {t.name}\n" + "\n".join(f"    {n}: {k.ty()}" for n, k in t.kids) + "\nend")

LIVE = '"l".concat(k, "m")'
def val(t, path, dead):
    """an expression; dead is what stands at the path, None for something live"""
    here = path == []
    if t.k == "str": return dead if here and dead else LIVE
    if t.k == "resi": return f"Error(LookupError.NoMatch, {dead if here and dead else LIVE})"
    if t.k == "ress": return f"{'Ok' if (here and t.good) else 'Error'}({dead if here and dead else LIVE})"
    if t.k == "arena": return "Arena.new(64)"
    sub = lambda n: path[1:] if path and path[0] == n else None
    if t.k == "ok": return f"Ok({val(t.kids[0][1], sub('value'), dead)})"
    return f"{t.name} {{ " + ", ".join(f"{n}: {val(k, sub(n), dead)}" for n, k in t.kids) + " }"

def at(t, path):
    for p in path: t = dict(t.kids)[p]
    return t
def arenas_of(t, pre):
    if t.k == "arena": return [pre]
    return [a for n, k in t.kids for a in arenas_of(k, pre + "." + n)]

class Prog: pass

def mark(t):
    t.good = False
    for _, k in t.kids: mark(k)

def make(r, fam):
    global OK_TEXT, OK_ARENA, NAMES
    OK_TEXT, OK_ARENA = {"text": (0.35, 0.0), "arena": (0.35, 0.0), "text_result": (0.7, 0.0), "arena_result": (0.35, 0.4)}[fam]
    # (The names that a Result, a string and a Vec have themselves.)
    NAMES = ("x", "y", "q") if fam in ("text", "arena") else r.choice((("x", "y", "q"), ("value", "error", "ok"), ("length", "data", "arena")))
    ar = fam in ("arena", "arena_result")
    leaf = "arena" if ar else r.choice(("str", "resi", "resi", "ress"))
    t, path = tree(r, r.choice((1, 2, 2, 2, 3)), leaf, ar)
    if t.k not in ("st", "ok"): return None
    mark(t); L = at(t, path); L.good = leaf == "ress" and r.random() < 0.4
    ds = []; decl(t, ds); helpers = []; T0 = t.ty()
    cut = r.randrange(1, len(path) + 1); up, rest = path[:cut], path[cut:]
    if ar and r.random() < 0.6 and len(path) > 1: cut = r.randrange(1, len(path)); up, rest = path[:cut], path[cut:]
    part = at(t, up); PT = part.ty(); ro = "value" in up
    body = ["    mut t = Arena.new(64)"] if not ar else []
    rootk = r.choice(("local", "local", "local", "vec", "heap", "param"))
    if t.k != "st" and rootk == "heap": rootk = "local"
    if ar and rootk == "vec": rootk = "local"
    dead = '"x".concat(&t, "y")'
    plan = r.choice(("built", "built", "wrp", "wrroot", "over", "oversib")) if not ar else r.choice(("freep", "freep", "freeroot", "allocp", "sib"))
    if plan == "wrroot" and "value" in path: plan = "wrp"
    init = val(t, path, dead if plan in ("built", "over", "oversib") else None)
    root = "s"
    if rootk == "vec": body += [f"    mut v: Vec<{T0}> = Vec.new(k, 1)", f"    v.push({init})"]; root = "v[0]"
    elif rootk == "heap": body += [f"    mut s = {t.name}.alloc(k)", f"    *s = {init}"]
    else: body.append(f"    mut s: {T0} = {init}")
    R = root + "".join("." + p for p in up); leafroot = root + "".join("." + p for p in path)
    whole = {"vec": "&v[0]", "heap": "s"}.get(rootk, "&s")
    ways = ["id", "gen", "at", "keep", "pick", "two", "vecp", "param", "clos"] + ([] if ro else ["dir", "lit", "flag"]) 
    # (An address in a Result's payload goes to a callee that only reads it: E_READONLY_FIELD.)
    if ro: ways = ["param", "clos"]
    way = r.choice(ways); P = "p"; ap = f"&{R}"
    ID = f"fn @id(p: *{PT}) -> *{PT}\n    return p\nend"
    other = None
    if way in ("flag", "pick", "lit", "keep") : other = f"    mut z: {PT} = {val(part, None, None)}"
    if way == "dir": body.append(f"    const p: *{PT} = {ap}")
    if way == "id": helpers.append(ID); body.append(f"    const p = @id({ap})")
    if way == "gen": helpers.append(f"generic fn @Id<A>(p: *A) -> *A\n    return p\nend".replace("@Id", "@idg")); body.append(f"    const p = @idg<{PT}>({ap})")
    if way == "two": helpers.append(ID); helpers.append(f"fn @id2(p: *{PT}) -> *{PT}\n    return @id(p)\nend"); body.append(f"    const p = @id2({ap})")
    if way == "at": helpers.append(f"fn @at(s: *{T0}) -> *{PT}\n    return &s{''.join('.' + p for p in up)}\nend"); body.append(f"    const p = @at({whole})")
    if way == "pick":
        helpers.append(f"fn @pick(c: bool, a: *{PT}, b: *{PT}) -> *{PT}\n    if c return a end\n    return b\nend")
        body += [other, f"    const p = @pick(k.footprint() >= 0, {ap}, &z)" if r.random() < 0.5 else f"    const p = @pick(k.footprint() < 0, &z, {ap})"]
    if way == "flag": body += [other, f"    mut p: *{PT} = &z", f"    if k.footprint() >= 0 p = {ap} end"]
    if way == "vecp": body += [f"    mut w: Vec<*{PT}> = Vec.new(k, 1)", f"    w.push({ap})"]; P = "w[0]"
    if way in ("lit", "keep"):
        ds.append(f"struct @H\n    m: i64\n    p: *{PT}\nend"); P = "h.p"
        if way == "lit": body.append(f"    mut h = @H {{ m: 1, p: {ap} }}"); other = None
        else: helpers.append(f"fn @keep(h: *@H, p: *{PT})\n    h.p = p\nend"); body += [other, "    mut h = @H { m: 1, p: &z }", f"    @keep(&h, {ap})"]
    leafp = P + "".join("." + p for p in rest); star = not rest
    PL = f"*{P}" if star else leafp                   # the leaf through the pointer
    in_callee = way in ("param", "clos")
    def lv(x): return x
    def wr(place, dd): return f"{place} = " + (dd if L.k == "str" else (f"Ok({dd})" if L.good else f"Error(LookupError.NoMatch, {dd})"))
    def rd(place, isp, ind="    "):
        """prints the leaf's text"""
        if L.k == "str": return [f"println({place})"]
        f = ".value" if L.good and L.k == "ress" else ".error"
        st = r.choice(("f", "f", "f", "c", "m"))
        base = P if (isp and star) else (place)
        if st == "f": return [f"println({base}{f})"]
        if st == "c": return [f"const c = {place}", f"println(c{f})"]
        good = L.good and L.k == "ress"
        return [f"match {place}"] + (["    case Ok(e) => println(e)", '    case Error(_) => println("-")'] if good else ["    case Error(e) => println(e)", '    case Ok(_) => println("-")']) + ["end"]
    if ar:
        ref = lambda pl, isp: (P if (isp and star) else "&" + pl)
        res = lambda pl, isp: (P if (isp and star) else pl)
        a, b = {"freep": (("root", "p")), "freeroot": ("root", "root"), "allocp": ("p", "root"), "sib": ("root", "sib")}[plan]
        pl = {"root": (leafroot, False), "p": (leafp, True)}
        sibs = [x for x in arenas_of(t, root) if x != leafroot]
        ops1 = [f'const u = "x".concat({ref(*pl[a])}, "y")']
        ops2 = [f"{r.choice(sibs)}.reset()" if b == "sib" and sibs else f"{res(*pl['root' if b == 'sib' else b])}.reset()"]
        ops3 = ["println(u)"]; seq = ops1 + ops2 + ops3
        free = []
    else:
        free = [r.choice(("t.reset()", "t.reset()", "@kill(&t)"))]
        if "@kill" in free[0]: helpers.append("fn @kill(a: *Arena)\n    a.reset()\nend")
        by = r.choice(("p", "root"))
        read = rd(PL, True) if by == "p" else rd(leafroot, False)
        early = r.random() < 0.2 and L.k != "str"
        sib = None
        if plan == "wrp": seq = [wr(PL, dead)] + free + read
        elif plan == "wrroot": seq = [wr(leafroot, dead)] + free + (rd(PL, True) if r.random() < 0.8 else read)
        elif plan == "over": seq = [wr(PL if r.random() < 0.6 or "value" in path else leafroot, LIVE)] + free + read
        elif plan == "oversib":
            sb = [(n, x) for n, x in part.kids if rest and n != rest[0]] if part.k == "st" else []
            if sb: n, x = r.choice(sb); seq = [f"{P}.{n} = {val(x, None, None)}"] + free + read
            else: seq = free + read
        else: seq = free + read
        if early and plan == "built":
            f = ".value" if L.good and L.k == "ress" else ".error"
            seq = [f"const u = {(P if star else leafp) if by == 'p' else leafroot}{f}"] + free + ["println(u)"]
    tags = [leaf, rootk, way, plan, ".".join(path), f"cut{cut}", "col" if len(set(path)) < len(path) or path[-1] in dict(t.kids) and len(path) > 1 else "-"]
    if in_callee:
        # the pointer is the parameter; what the callee does not see it is handed or done by the caller
        P0 = "p"
        cal = [l for l in seq]
        joined = "\n".join(seq)
        if leafroot in joined or re.search(r"(?<!\w)(s|v)(\.|\[)", joined.replace(leafp, "").replace("*p", "")):
            # split: the last block that names the root stays in the caller
            i = next(i for i, l in enumerate(seq) if re.search(r"(?<!\w)(s|v)(\.|\[)", l) or leafroot in l)
            pre, post = seq[:i], seq[i:]
            if any(re.search(r"(?<!\w)p\b", l) for l in post): return None if way == "clos" else make(r, fam)
            cal, after = pre, post
            if any("const u" in l for l in pre) and any("(u)" in l for l in post): return make(r, fam)
        else: after = []
        if way == "clos":
            helpers.append(f"fn @app(f: fn(*{PT}), p: *{PT})\n    f(p)\nend")
            body += [f"    @app(fn(p: *{PT})"] + ["        " + l for l in cal or ["println(1)"]] + [f"    end, {ap})"] + ["    " + l for l in after]
        else:
            sig = "p: *%s, k: *Arena" % PT + ("" if ar else ", t: *Arena")
            helpers.append(f"fn @act({sig})\n" + "\n".join("    " + l.replace("&t", "t") for l in cal or ["println(1)"]) + "\nend")
            body += [f"    @act({ap}, k{'' if ar else ', &t'})"] + ["    " + l for l in after]
    else: body += ["    " + l for l in seq]
    if ar:
        body += [f"    {a}.destroy()" for a in arenas_of(t, root)]
        if other: body += [f"    {a}.destroy()" for a in arenas_of(part, "z")]
    else: body.append("    t.destroy()")
    if rootk == "param":
        # the tree is the caller's: it is handed by address
        i = next(i for i, l in enumerate(body) if l.startswith("    mut s: "))
        after = [l for l in body[i + 1:]]
        fx = lambda l: re.sub(r"&s\b(?!\.)", "s", l)
        a_end = [l for l in after if ".destroy()" in l and not ar] ; mid = [fx(l) for l in after if l not in a_end]
        if any("match" in l for l in mid) and False: return None
        helpers.append(f"fn @body(s: *{T0}, k: *Arena{'' if ar else ', t: *Arena'})\n" + "\n".join(l.replace("&t", "t") for l in mid) + "\nend")
        body = body[:i + 1] + [f"    @body(&s, k{'' if ar else ', &t'})"] + a_end
    p = Prog(); uniq = []
    for h in helpers:
        if h not in uniq: uniq.append(h)
    p.src = "\n".join(ds + uniq + ["fn @run(k: *Arena) -> Result<void>"] + body + ["    return Ok()", "end"])
    p.tags = tags
    return p

# Trees of structs, by number: the members of each, '' a leaf.
SHAPES = {
 1: {"D": [("x", ""), ("y", "")], "S": [("x", ""), ("b", "D"), ("c", "D")]},
 2: {"D": [("y", ""), ("x", "")], "S": [("b", "D"), ("x", ""), ("y", "")]},
 3: {"D": [("x", ""), ("y", "")], "M": [("x", "D"), ("y", "")], "S": [("y", ""), ("x", "M"), ("b", "D")]},
 4: {"D": [("x", ""), ("b", "")], "M": [("b", "D"), ("x", "")], "S": [("b", "M"), ("c", "M"), ("x", "")]},
}
def paths(sh, t, pre=()):
    out = [(pre, t)]
    if t:
        for n, k in sh[t]:
            out += paths(sh, k, pre + (n,))
    return out


def make_steps(r, fam):
    """Several pointers to parts of one value, several of one type; then stores, a making, a free and a read, each by the
    whole's name, by a pointer, in a callee, two callees deep, through a holder, or by two pointers handed at once."""
    kind = {"steps_arena": "arena", "steps_pointer": "aptr", "steps_text": "str", "steps_error": "resi"}[fam]
    sh = SHAPES[r.choice((1, 1, 2, 3, 3, 4))]; LT = {"arena": "Arena", "aptr": "*Arena", "str": "string", "resi": "Result<i64>"}[kind]
    T = lambda t: f"@{t}" if t else LT
    ds = [f"struct @{n}\n" + "\n".join(f"    {f}: {T(k)}" for f, k in fs) + "\nend" for n, fs in sh.items()]
    allp = paths(sh, "S"); leaves = [p for p, k in allp if not k]
    helpers = []; body = []
    if kind == "aptr": body += ["    mut a0 = Arena.new(64)", "    mut a1 = Arena.new(64)", "    mut a2 = Arena.new(64)"]
    if kind in ("str", "resi"): body += ["    mut t = Arena.new(64)"]
    def init(t):
        if not t: return {"arena": "Arena.new(64)", "aptr": f"&a{r.randrange(3)}", "str": '"l".concat(k, "m")', "resi": 'Error(LookupError.NoMatch, "l".concat(k, "m"))'}[kind]
        return f"@{t} {{ " + ", ".join(f"{n}: {init(k)}" for n, k in sh[t]) + " }"
    rootk = r.choice(("local", "local", "local", "heap", "param"))
    root = "s"
    if rootk == "heap": body += ["    mut s = @S.alloc(k)", f"    *s = {init('S')}"]
    else: body.append(f"    mut s: @S = {init('S')}")
    start = len(body)
    # pointers to parts, several of one type ------------------------------
    parts = [(p, t) for p, t in allp if p]
    ptrs = []; tags = []
    def h(x):
        if x not in helpers: helpers.append(x)
    nm = lambda t: t or "L"
    want = r.choice([t for p, t in parts if t])
    for i in range(r.choice((1, 2, 2, 3))):
        cands = [p for p, t in parts if t == want] if r.random() < 0.8 else None
        if cands: p, t = r.choice(cands), want
        else: p, t = r.choice(parts)
        A = "&s." + ".".join(p); PT = T(t); w = r.choice(("dir", "id", "at", "keep", "two", "re", "lit", "gen"))
        if w == "dir": body.append(f"    mut p{i}: *{PT} = {A}")
        elif w == "id": h(f"fn @id{nm(t)}(p: *{PT}) -> *{PT}\n    return p\nend"); body.append(f"    mut p{i} = @id{nm(t)}({A})")
        elif w == "two": h(f"fn @id{nm(t)}(p: *{PT}) -> *{PT}\n    return p\nend"); h(f"fn @jd{nm(t)}(p: *{PT}) -> *{PT}\n    return @id{nm(t)}(p)\nend"); body.append(f"    mut p{i} = @jd{nm(t)}({A})")
        elif w == "gen": h("generic fn @idg<A>(p: *A) -> *A\n    return p\nend"); body.append(f"    mut p{i} = @idg<{PT}>({A})")
        elif w == "at": n = "_".join(p); h(f"fn @at_{n}(s: *@S) -> *{PT}\n    return &s.{'.'.join(p)}\nend"); body.append(f"    mut p{i} = @at_{n}({'s' if rootk == 'heap' else '&s'})")
        elif w in ("keep", "lit"):
            o = r.choice([q for q, u in parts if u == t]); D = f"@H{nm(t)}"
            if not any(d.startswith(f"struct {D}\n") for d in ds): ds.append(f"struct {D}\n    m: i64\n    p: *{PT}\n    q: *{PT}\nend")
            body.append(f"    mut h{i} = {D} {{ m: 1, p: {'&s.' + '.'.join(o) if w == 'keep' else A}, q: &s.{'.'.join(o)} }}")
            if w == "keep": h(f"fn @keep{nm(t)}(h: *{D}, p: *{PT})\n    h.p = p\nend"); body.append(f"    @keep{nm(t)}(&h{i}, {A})")
            ptrs.append((f"h{i}.p", p, t, f"h{i}")); ptrs.append((f"h{i}.q", o, t, f"h{i}")); tags.append(w); continue
        elif w == "re":
            o = r.choice([q for q, u in parts if u == t]); body.append(f"    mut p{i}: *{PT} = &s.{'.'.join(o)}")
            c = r.choice(("k.footprint() >= 0", "k.footprint() < 0", None))
            body.append(f"    p{i} = {A}" if c is None else f"    if {c} p{i} = {A} end")
            if c == "k.footprint() < 0": p = o
        ptrs.append((f"p{i}", p, t, None)); tags.append(w)
    # a way to a leaf ------------------------------------------------------
    def way(leaf=None):
        """(expression of the leaf's place, is it a pointer to it, the leaf's true path, the pointer it goes by)"""
        if r.random() < 0.4 or (leaf and r.random() < 0.5):
            q = leaf or r.choice(leaves); return "s." + ".".join(q), False, q, None
        c = [x for x in ptrs if leaf is None or leaf[:len(x[1])] == x[1]]
        if not c: q = leaf or r.choice(leaves); return "s." + ".".join(q), False, q, None
        e, p, t, hd = r.choice(c); subs = [q for q, k in paths(sh, t) if not k] if t else [()]
        q = leaf[len(p):] if leaf else r.choice(subs)
        return (e + "".join("." + n for n in q)) if q else f"*{e}", not q, p + q, (e, t, q, hd)
    def ref(w):       # an *Arena of the leaf
        e, star, q, by = w
        if kind == "aptr": return e
        return e[1:] if star else "&" + e
    n = [0]
    def act(w, stmt, args="", argt="", vals=""):
        """the statement over the place X and the *Arena A, here or in a callee that is handed the pointer"""
        e, star, q, by = w; how = r.choice(("here", "here", "callee", "deep", "hold", "pair")) if by else r.choice(("here", "here", "here", "leaf"))
        X, A = e, ref(w)
        if how == "here" or (how == "hold" and not by[3]) or (how == "pair" and len([x for x in ptrs if by and x[2] == by[1]]) < 2 and by):
            return [re.sub(r"\bv\b", lambda m: vals[2:], stmt).replace("X", X).replace("A_", A)]
        n[0] += 1; N = f"@op{n[0]}"
        if how == "leaf":
            if kind == "aptr" or "X" in stmt: helpers.append(f"fn {N}(p: *{LT}{argt})\n    {stmt.replace('X', '*p').replace('A_', '*p' if kind == 'aptr' else 'p')}\nend"); tags.append("leaf"); return [f"{N}(&{e}{vals})"]
            helpers.append(f"fn {N}(p: *Arena{argt})\n    {stmt.replace('A_', 'p')}\nend"); tags.append("leaf"); return [f"{N}({A}{vals})"]
        pe, t, sub, hd = by; PT = T(t)
        inner = lambda v: (v + "".join("." + x for x in sub)) if sub else f"*{v}"
        iref = lambda v: inner(v) if kind == "aptr" else (v if not sub else "&" + inner(v))
        tags.append(how)
        if how == "callee": helpers.append(f"fn {N}(p: *{PT}{argt})\n    {stmt.replace('X', inner('p')).replace('A_', iref('p'))}\nend"); return [f"{N}({pe}{vals})"]
        if how == "deep":
            helpers.append(f"fn {N}i(p: *{PT}{argt})\n    {stmt.replace('X', inner('p')).replace('A_', iref('p'))}\nend"); helpers.append(f"fn {N}(p: *{PT}{argt})\n    {N}i(p{args})\nend"); return [f"{N}({pe}{vals})"]
        if how == "hold": 
            fld = pe.split(".")[1]; helpers.append(f"fn {N}(h: *@H{nm(t)}{argt})\n    {stmt.replace('X', inner('h.' + fld)).replace('A_', iref('h.' + fld))}\nend"); return [f"{N}(&{hd}{vals})"]
        o = r.choice([x for x in ptrs if x[2] == t and x[0] != pe] or [ptrs[0]])
        if o[2] != t: o = (pe,)
        helpers.append(f"fn {N}(c: bool, p: *{PT}, q: *{PT}{argt})\n    mut z = q\n    if c z = p end\n    {stmt.replace('X', inner('z')).replace('A_', iref('z'))}\nend"); return [f"{N}(k.footprint() >= 0, {pe}, {o[0]}{vals})"]
    LIT = '"z".concat(k, "w")' if kind == "str" else 'Error(LookupError.NoMatch, "z".concat(k, "w"))'
    def act2(w, stmt, a, at, vals):
        if w[3] is None:
            return [re.sub(r"\bv\b", lambda m: vals[2:], stmt).replace("X", w[0])]
        return act(w, stmt, a, at, vals)
    def store():
        if r.random() < 0.3 and kind != "arena":
            c = [x for x in ptrs if x[2]]
            flat = lambda t: all(not u for _, u in sh[t])
            if c and r.random() < 0.7:
                e, p, t, hd = r.choice(c); w = (f"*{e}", True, p, (e, t, (), hd))
            else:
                p, t = r.choice([(p, t) for p, t in parts if t]); w = ("s." + ".".join(p), False, p, None)
            lit = lambda t: f"@{t} {{ " + ", ".join(f"{n}: " + (lit(u) if u else "v") for n, u in sh[t]) + " }"
            tags.append("whole")
            if kind == "aptr": v = f"a{r.randrange(3)}"; return act2(w, f"X = {lit(t)}", ", v", ", v: *Arena", f", &{v}")
            return act2(w, f"X = {lit(t)}", ", v", f", v: {LT}", ", " + LIT)
        w = way()
        if kind == "aptr":
            v = f"a{r.randrange(3)}"; return act(w, "X = v", ", v", ", v: *Arena", f", &{v}")
        if kind in ("str", "resi"): return act(w, "X = v", ", v", f", v: {LT}", ", " + LIT)
        return []
    seq = []
    target = r.choice(leaves)
    if kind in ("str", "resi"):
        for _ in range(r.choice((0, 1))): seq += store()
        w = way(target); seq += act(w, "X = v", ", v", f", v: {LT}", ', "x".concat(&t, "y")' if kind == "str" else ', Error(LookupError.NoMatch, "x".concat(&t, "y"))')
        for _ in range(r.choice((0, 1, 1, 2))): seq += store()
        seq.append("t.reset()")
        for _ in range(r.choice((0, 0, 0, 1))): seq += store()
        seq += act(way(target), "println(X)" if kind == "str" else r.choice(("const c = X\n    println(c.error)", "match X\n        case Error(e) => println(e)\n        case Ok(_) => println(\"-\")\n    end")))
    else:
        for _ in range(r.choice((0, 1, 2)) if kind == "aptr" else 0): seq += store()
        w = way(target)
        if r.random() < 0.35 and w[3]:
            e, star, q, (pe, t, sub, hd) = w; n[0] += 1; PT = T(t); i2 = "p" + "".join("." + x for x in sub) if sub else "p"
            i2 = (i2 if sub else "*p") if kind == "aptr" else ("&" + i2 if sub else "p")
            helpers.append(f"fn @mk{n[0]}(p: *{PT}) -> string\n    return \"x\".concat({i2}, \"y\")\nend"); seq.append(f"const u = @mk{n[0]}({pe})"); tags.append("mk")
        else: seq.append(f'const u = "x".concat({ref(w)}, "y")')
        for _ in range(r.choice((0, 0, 1, 2)) if kind == "aptr" else 0): seq += store()
        free = act(way(target if r.random() < (0.4 if kind == "aptr" else 0.8) else None), "A_.reset()" )
        free = [l.replace("&s.", "s.", 1) if l.endswith(".reset()") else l for l in free]
        free = [l[1:] if l.startswith("&") and l.endswith(".reset()") else l for l in free]
        if any(l.startswith("*") and l.endswith(".reset()") for l in free): free = [f"({l[:-8]}).reset()" for l in free]
        seq += free + ["println(u)"]
    hs = []
    for x in helpers:
        x = x.replace("    &p", "    p") if ".reset()" in x else x
        x = re.sub(r"^    \*(\w[\w.]*)\.reset\(\)", r"    (*\1).reset()", x, flags=re.M); x = re.sub(r"^    &(\w[\w.]*)\.reset\(\)", r"    \1.reset()", x, flags=re.M)
        hs.append(x)
    body += ["    " + l for l in seq]
    if kind == "arena": body += ["    s." + ".".join(p) + ".destroy()" for p in leaves]
    if kind == "aptr": body += [f"    a{i}.destroy()" for i in range(3)]
    if kind in ("str", "resi"): body.append("    t.destroy()")
    if rootk == "param":
        mid = body[start:]; tail = []
        keepn = {"arena": 0, "aptr": 3, "str": 1, "resi": 1}[kind]
        if keepn: mid, tail = mid[:-keepn], mid[-keepn:]
        ex = {"arena": "", "aptr": ", a0: *Arena, a1: *Arena, a2: *Arena", "str": ", t: *Arena", "resi": ", t: *Arena"}[kind]
        fx = lambda l: re.sub(r"&(s|t|a\d)\b(?!\.)", r"\1", l)
        hs.append(f"fn @body(s: *@S, k: *Arena{ex})\n" + "\n".join(fx(l) for l in mid) + "\nend")
        body = body[:start] + ["    @body(&s, k" + {"arena": "", "aptr": ", &a0, &a1, &a2", "str": ", &t", "resi": ", &t"}[kind] + ")"] + tail
    p = Prog(); p.tags = [kind, rootk, ".".join(target)] + tags
    p.src = "\n".join(ds + hs + ["fn @run(k: *Arena) -> Result<void>"] + body + ["    return Ok()", "end"])
    return p


# The arenas of two objects that point at each other, by every way that is written.
LINKED = ("s.x", "s.b.x", "s.b.y", "q.x", "q.y", "s.link.x", "q.up.b.x", "q.up.x", "s.b.up.x", "s.link.up.b.x")
LINKED_DECLS = """struct @D
    x: Arena
    y: Arena
    up: *@S
end
struct @S
    x: Arena
    b: @D
    link: *@D
end
fn @cl(p: *@D)
    p.x.reset()
end
fn @cy(p: *@D)
    p.y.reset()
end
fn @cs(p: *@S)
    p.x.reset()
end
fn @csb(p: *@S)
    p.b.x.reset()
end
fn @clu(p: *@D)
    p.up.b.x.reset()
end
fn @cll(p: *@S)
    p.link.x.reset()
end
fn @id(p: *@D) -> *@D
    return p
end
fn @mk(p: *@D) -> string
    return "x".concat(&p.x, "y")
end
"""


def linked():
    """Every making at one place of the two and every free at another, by name, in a callee, or by a pointer that came back;
    the objects handed to a body or held by it, linked before the making or after it; the second one the first's own part, or not."""
    out = []
    frees = [f"{p}.reset()" for p in LINKED] + ["@cl(&s.b)", "@cl(q)", "@cl(s.link)", "@cl(&q.up.b)", "@cy(&s.b)", "@cy(q)", "@cs(s)", "@cs(q.up)", "@csb(s)", "@csb(q.up)", "@clu(q)", "@clu(&s.b)", "@cll(s)", "@cll(q.up)", "@cl(@id(&s.b))", "@cl(@id(q))", "p = @id(&s.b)|p.x.reset()", "p = @id(s.link)|p.x.reset()", "p = @id(&q.up.b)|p.up.b.x.reset()"]
    makes = [f'"x".concat(&{p}, "y")' for p in LINKED] + ["@mk(&s.b)", "@mk(q)", "@mk(@id(&s.b))", "@mk(s.link)"]
    for mk, fr, where, qis, when in itertools.product(makes, frees, ("param", "main"), ("other", "part"), ("before", "after")):
        if where == "main" and when == "after": continue
        link = ["q.up = s", "s.link = q", "s.b.up = s"]
        ops = [f"const w = {mk}"] + [("const " if l.startswith("p =") else "") + l for l in fr.split("|")] + ["println(w)"]
        if when == "after" and any(z in mk for z in ("link", "up")): continue
        seq = link + ops if when == "before" else ops[:1] + link + ops[1:]
        body = ["mut so = @S { x: Arena.new(64), b: @D { x: Arena.new(64), y: Arena.new(64), up: null }, link: null }", "mut zo = @D { x: Arena.new(64), y: Arena.new(64), up: null }"]
        ends = ["so.x.destroy()", "so.b.x.destroy()", "so.b.y.destroy()", "zo.x.destroy()", "zo.y.destroy()"]
        if where == "param" and when == "after": body += ["so.link = &zo", "so.b.up = &so", "zo.up = &so"]
        q = "&zo" if qis == "other" else "&so.b"
        p = Prog(); p.tags = [mk, fr, where, qis, when]
        if where == "param": p.src = LINKED_DECLS + "fn @work(s: *@S, q: *@D)\n" + "\n".join("    " + l for l in seq) + "\nend\n"; body.append(f"@work(&so, {q})")
        else: p.src = LINKED_DECLS; body += ["const s: *@S = &so", f"const q: *@D = {q}"] + seq
        body += ends
        p.src += "fn @run(k: *Arena) -> Result<void>\n" + "\n".join("    " + l for l in body) + "\n    return Ok()\nend"
        out.append(p)
    return out


FAMILIES = ("text", "arena", "text_result", "arena_result", "steps_arena", "steps_pointer", "steps_text", "steps_error", "linked")


def gen(seed, n, fam):
    r = random.Random(f"{seed}/{fam}")
    if fam == "linked":
        ps = linked()
        r.shuffle(ps)
        return ps[:n]
    draw = make_steps if fam.startswith("steps_") else make
    seen, out, tries = set(), [], 0
    while len(out) < n and tries < n * 60:
        tries += 1
        p = draw(r, fam)
        if p is None or p.src in seen:
            continue
        seen.add(p.src)
        out.append(p)
    return out


if __name__ == "__main__":
    for f in FAMILIES:
        for p in gen(int(sys.argv[1]), int(sys.argv[2]), f):
            print("//", f, p.tags)
            print(single(p))
