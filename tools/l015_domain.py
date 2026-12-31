#!/usr/bin/env python3
"""
THE L015 DOMAIN CELLS — the grid's axes generated from the abstract domain's
constructs (R89, the domain spec), not from the bugs found so far.

WHY. tools/l015_grid.py's first axes (free x use x value x path) were chosen
from the shapes the use-after-frees already found had; each later axis (part,
kept, hand) was added after an issue. A shape nobody had met yet was a shape no
cell held — R89 §7 D4 (a store through `r = &loc` not seen by `loc`)
had no cell until R4 (#510) looked for it. The spec names what a verdict
depends on, so the cells here cross those constructs instead:

  STORE   the place versus the content of a store (§3): `X.t = v` writes the
          box `X` reaches; `X.p.s = v` writes what the box points to; and the
          content through a pointer a callee read out of the box
          (`q = pickp(X); q.s = v`), one level below what it was handed;
  HOLDER  the pointer path to the place (§3 `mem`, §7 D4): the box itself
          (`bx`), `&bx` (`r = &bx`), a copy of that pointer, a holder of it
          (`w.r`), a call's result (`same(&bx)`), a callee's keep
          (`v.push(&bx)`, `v[0]`), a box allocated in the caller's arena,
          a copy of that pointer, and a box the caller owns;
  LINK    which binding of the holder points the box at its target, and which
          writes through it: the same one, or the alias forward or backward;
  TARGET  whose memory the content store lands in: the caller's or this
          frame's (§2 `C` against `FRAME`);
  VALUE   how the stored value derives from an arena (§4): a bodiless callee's
          result (`String.fromFloat`), a summarised callee's result, a callee's
          keep (`fill(&tmp, a)`), `T.alloc`, an element (`vs[0]`);
  ARENA   the arena operand by spelling (§7 C1): `&a`, a field `w.arena`, a
          returned `*Arena`, a `*Arena` alias;
  WHICH   the arena that dies here (`a`, UNSAFE when the value reaches a read
          past its free) or the caller's (`keep`, SAFE);
  WRITER  the store written in the body, or by a summarised callee;
  SINK    escape (main reads the caller's objects after `cell` returns) or a
          stale read (`a.reset()`, then a read through the holder's other
          binding).

Every program is straight-line, so it has one path and its run decides it.
THE VERDICT IS DERIVED by executing the program's statements here (`Sim`:
objects, pointers, an arena generation per reset, the destroy at the cell's
exit), never written per cell; `--full` confirms it at run time on the build
with the lifetime checks off, exactly as for the grid's other cells.

THE FUZZER (`fuzz_cells`). The same statements, drawn at random — several
holders and aliases, links, stores of every kind, resets and reads in any
order a well-formed program allows — from a fixed seed, so a cell id
(`fuzz.<seed>.<n>`) names one program forever. The derivation is the same
execution, so the gate needs no ASan; `--full` runs it. A cell the checker
accepts and the execution finds unsafe is a false negative; one it rejects
that no execution reads freed is a false positive, and each is listed in
tools/l015_grid.known with its issue or fails the gate like any other cell.
"""

import itertools
import random

STORES = ["content", "place", "pick"]
HOLDERS = ["local", "addr", "copy", "wrap", "callret", "vec", "alloc", "heapcopy", "caller"]
LINKS = ["same", "fwd", "rev"]
TARGETS = ["caller", "frame"]
VALUES = ["ffi", "body", "keep", "alloc", "element"]
ARENAS = ["amp", "field", "returned", "alias"]
WHICHS = ["scratch", "live"]
WRITERS = ["direct", "callee"]
SINKS = ["escape", "stale"]
DOM_AXES = [STORES, HOLDERS, LINKS, TARGETS, VALUES, ARENAS, WHICHS, WRITERS, SINKS]
DOM_NAMES = ["store", "holder", "link", "target", "value", "arena", "which", "writer", "sink"]

# Holders with two bindings for one box: an alias to link through and one to
# write through. The others have one.
TWO_NAMES = {"addr", "copy", "wrap", "callret", "vec", "heapcopy"}

PRELUDE = """struct Holder
    s: string
end

struct Box
    p: *Holder
    t: string
end

struct Wrap
    r: *Box
end

struct W
    arena: *Arena
end

fn same(b: *Box) -> *Box
    return b
end

fn pickp(b: *Box) -> *Holder
    return b.p
end

fn setp(b: *Box, h: *Holder)
    b.p = h
end

fn sets(b: *Box, v: string)
    b.p.s = v
end

fn sett(b: *Box, v: string)
    b.t = v
end

fn seth(h: *Holder, v: string)
    h.s = v
end

fn made(a: *Arena) -> string
    return "m".concat(a, "!")
end

fn fill(h: *Holder, a: *Arena)
    h.s = "f".concat(a, "!")
end

fn pick(w: *W) -> *Arena
    return w.arena
end
"""

MAIN = """
fn main()
    mut k = Arena.new(4096)
    defer k.destroy()
    mut h: Holder = Holder { s: "h" }
    mut hh: Holder = Holder { s: "hh" }
    mut b: Box = Box { p: &hh, t: "b" }
    cell(&h, &b, &k)
    println(h.s)
    println(b.t)
    println(b.p.s)
end
"""


# ── the execution (the derived verdict) ─────────────────────────────────────

class Sim:
    """The program's one path: objects by name, each field a pointer (an object
    name) or a string (the arena it lives in and that arena's generation)."""

    def __init__(self):
        self.objs = {
            "H": {"kind": "Holder", "mem": "caller", "s": ("static",)},
            "HH": {"kind": "Holder", "mem": "caller", "s": ("static",)},
            "OB": {"kind": "Box", "mem": "caller", "p": "HH", "t": ("static",)},
            "d0": {"kind": "Holder", "mem": "frame", "s": ("static",)},
            "d1": {"kind": "Holder", "mem": "frame", "s": ("static",)},
            "tmp": {"kind": "Holder", "mem": "frame", "s": ("static",)},
            "bx0": {"kind": "Box", "mem": "frame", "p": "d0", "t": ("static",)},
        }
        self.gen = 0
        self.dead = False
        self.why = []

    def value(self, which):
        return ("a", self.gen) if which == "scratch" else ("keep",)

    def check(self, v, where):
        if v[0] == "a" and (self.dead or v[1] != self.gen):
            self.why.append(f"{where} reads memory of `a` freed since it was allocated")

    def finish(self):
        # `defer a.destroy()` at the cell's exit; then main reads h.s, b.t, b.p.s.
        self.dead = True
        self.check(self.objs["H"]["s"], "main's `h.s`")
        self.check(self.objs["OB"]["t"], "main's `b.t`")
        self.check(self.objs[self.objs["OB"]["p"]]["s"], "main's `b.p.s`")
        return ("UNSAFE" if self.why else "SAFE"), self.why


# ── the statements ──────────────────────────────────────────────────────────
#
# A program is a list of statements, each a dict with `op`. A box ROUTE is an
# expression that reaches a box: `bx0` (this frame's), `ob` (the caller's), a
# `*Box` binding, `w.r`, `v[0]`. `boxes` maps each route to its box's name.

def arena_expr(spell, which, setup, uid):
    """The `*Arena` operand spelled `spell` for the arena `which`, with the
    statements that make it."""
    base = "&a" if which == "scratch" else "keep"
    if spell == "amp":
        return base
    if spell == "field":
        setup.append(f"    const w{uid}: W = W {{ arena: {base} }}")
        return f"w{uid}.arena"
    if spell == "returned":
        setup.append(f"    const w{uid}: W = W {{ arena: {base} }}")
        return f"pick(&w{uid})"
    setup.append(f"    const aa{uid}: *Arena = {base}")
    return f"aa{uid}"


def value_expr(value, spell, which, setup, uid):
    """A string of the arena `which`, derived as `value`; its setup."""
    a = arena_expr(spell, which, setup, uid)
    if value == "ffi":
        return f"String.fromFloat({a}, 1.5)"
    if value == "body":
        return f"made({a})"
    if value == "keep":
        setup.append(f"    fill(&tmp, {a})")
        return "tmp.s"
    if value == "alloc":
        setup.append(f"    const hn{uid}: *Holder = Holder.alloc({a})")
        setup.append(f'    hn{uid}.s = "n".concat({a}, "!")')
        return f"hn{uid}.s"
    setup.append(f"    mut vs{uid}: Vec<string> = Vec.new(keep, 2)")
    setup.append(f'    vs{uid}.push("e".concat({a}, "!"))')
    return f"vs{uid}[0]"


def box_ptr(route):
    """A `*Box` expression for the box a route reaches."""
    return "&bx0" if route == "bx0" else route


def holder_ptr(sim, hp):
    """The holder a `*Holder` expression points to."""
    return {"out": "H", "&d0": "d0", "&d1": "d1"}[hp]


class Prog:
    """A program under construction: its lines, executed as they are added."""

    def __init__(self):
        self.lines = []
        self.sim = Sim()
        self.boxes = {"bx0": "bx0", "ob": "OB"}
        self.n = 0

    def uid(self):
        self.n += 1
        return self.n

    # Holders of a box -------------------------------------------------------

    def holder(self, kind):
        """Bindings for one box made as `kind`; returns its routes, the
        original first."""
        u = self.uid()
        if kind == "local":
            return ["bx0"]
        if kind == "caller":
            return ["ob"]
        if kind in ("alloc", "heapcopy"):
            self.lines += [f"    const h{u}: *Box = Box.alloc(keep)", f"    h{u}.p = &d0", f'    h{u}.t = "t"']
            self.sim.objs[f"heap{u}"] = {"kind": "Box", "mem": "keep", "p": "d0", "t": ("static",)}
            self.boxes[f"h{u}"] = f"heap{u}"
            if kind == "alloc":
                return [f"h{u}"]
            self.lines.append(f"    const g{u}: *Box = h{u}")
            self.boxes[f"g{u}"] = f"heap{u}"
            return [f"h{u}", f"g{u}"]
        return ["bx0", self.alias_of("bx0", kind)]

    def alias_of(self, route, kind):
        """A second route to the box `route` reaches, made as `kind`."""
        u = self.uid()
        box = self.boxes[route]
        p = box_ptr(route)
        if kind == "addr":
            self.lines.append(f"    const r{u}: *Box = {p}")
            name = f"r{u}"
        elif kind == "copy":
            self.lines.append(f"    const r{u}: *Box = {p}")
            self.lines.append(f"    const c{u}: *Box = r{u}")
            name = f"c{u}"
        elif kind == "wrap":
            self.lines.append(f"    mut w{u}: Wrap = Wrap {{ r: {p} }}")
            name = f"w{u}.r"
        elif kind == "callret":
            self.lines.append(f"    const r{u}: *Box = same({p})")
            name = f"r{u}"
        else:
            self.lines.append(f"    mut v{u}: Vec<*Box> = Vec.new(keep, 2)")
            self.lines.append(f"    Vec_push<*Box>(&v{u}, {p})")
            name = f"v{u}[0]"
        self.boxes[name] = box
        return name

    # Stores -----------------------------------------------------------------

    def link(self, route, hp, writer):
        """Point the box `route` reaches at the holder `hp`."""
        if writer == "direct":
            self.lines.append(f"    {route}.p = {hp}")
        else:
            self.lines.append(f"    setp({box_ptr(route)}, {hp})")
        self.sim.objs[self.boxes[route]]["p"] = holder_ptr(self.sim, hp)

    def store(self, store, route, value, spell, which, writer):
        u = self.uid()
        setup = []
        v = value_expr(value, spell, which, setup, u)
        self.lines += setup
        box = self.sim.objs[self.boxes[route]]
        if store == "content":
            if writer == "direct":
                self.lines.append(f"    {route}.p.s = {v}")
            else:
                self.lines.append(f"    sets({box_ptr(route)}, {v})")
            self.sim.objs[box["p"]]["s"] = self.sim.value(which)
        elif store == "pick":
            self.lines.append(f"    const q{u}: *Holder = pickp({box_ptr(route)})")
            if writer == "direct":
                self.lines.append(f"    q{u}.s = {v}")
            else:
                self.lines.append(f"    seth(q{u}, {v})")
            self.sim.objs[box["p"]]["s"] = self.sim.value(which)
        else:
            if writer == "direct":
                self.lines.append(f"    {route}.t = {v}")
            else:
                self.lines.append(f"    sett({box_ptr(route)}, {v})")
            box["t"] = self.sim.value(which)
        if value == "keep":
            self.sim.objs["tmp"]["s"] = self.sim.value(which)

    def reset(self):
        self.lines.append("    a.reset()")
        self.sim.gen += 1

    def read(self, route, part):
        box = self.sim.objs[self.boxes[route]]
        if part in ("content", "pick"):
            self.lines.append(f"    println({route}.p.s)")
            self.sim.check(self.sim.objs[box["p"]]["s"], f"`{route}.p.s`")
        else:
            self.lines.append(f"    println({route}.t)")
            self.sim.check(box["t"], f"`{route}.t`")

    def render(self, head):
        body = [
            "fn cell(out: *Holder, ob: *Box, keep: *Arena)",
            "    mut a = Arena.new(1024)",
            "    defer a.destroy()",
            '    mut d0: Holder = Holder { s: "d0" }',
            '    mut d1: Holder = Holder { s: "d1" }',
            '    mut tmp: Holder = Holder { s: "tmp" }',
            '    mut bx0: Box = Box { p: &d0, t: "t" }',
        ] + self.lines + ["end"]
        return {"main.blz": head + PRELUDE + "\n" + "\n".join(body) + "\n" + MAIN}


# ── the domain cells ────────────────────────────────────────────────────────

def dom_feasible(combo):
    """Why no well-formed program holds this combination, or None."""
    store, holder, link, target, value, arena, which, writer, sink = combo
    if link != "same" and holder not in TWO_NAMES:
        return "a holder with one binding has no alias to link or write through"
    if store == "place" and target == "frame" and holder == "caller":
        return "a place store into the caller's box writes the caller's memory"
    if store == "place" and target == "caller" and holder != "caller":
        return "a place store writes the box itself, which only the caller's box puts in the caller's memory"
    if store != "place" and holder == "caller" and target == "frame":
        return "pointing the caller's box at this frame's holder dangles it past the return"
    return None


def dom_build(combo):
    store, holder, link, target, value, arena, which, writer, sink = combo
    p = Prog()
    routes = p.holder(holder)
    lr, wr = routes[-1], routes[-1]
    if link == "fwd":
        lr, wr = routes[0], routes[-1]
    elif link == "rev":
        lr, wr = routes[-1], routes[0]
    if store != "place":
        p.link(lr, "out" if target == "caller" else "&d1", "direct" if link == "same" else writer)
    p.store(store, wr, value, arena, which, writer)
    if sink == "stale":
        p.reset()
        p.read(routes[0], store)
    return p


def dom_id(combo):
    return "dom." + ".".join(combo)


def dom_cells():
    """The feasible combinations, pairwise covered: every pair of axis values
    some well-formed program holds appears in at least one cell (greedy,
    deterministic)."""
    ok = [c for c in itertools.product(*DOM_AXES) if dom_feasible(c) is None]
    n = len(DOM_AXES)
    pairs = lambda c: [((i, c[i]), (j, c[j])) for i in range(n) for j in range(i + 1, n)]
    by_pair = {}
    for c in ok:
        for pr in pairs(c):
            by_pair.setdefault(pr, []).append(c)
    covered, chosen = set(), []
    for pr in sorted(by_pair, key=lambda q: (q[0][0], DOM_AXES[q[0][0]].index(q[0][1]), q[1][0], DOM_AXES[q[1][0]].index(q[1][1]))):
        if pr in covered:
            continue
        best = max(by_pair[pr], key=lambda c: sum(1 for q in pairs(c) if q not in covered))
        chosen.append(best)
        covered.update(pairs(best))
    # The axes against each other matter most where a value of the arena
    # that dies reaches the caller: the full HOLDER x LINK x WRITER plane of
    # content stores into the caller's memory — through the box, and through
    # a pointer a callee read out of it — both sinks. Each with its control:
    # the same program, the value in the caller's arena.
    for store, holder, link, writer, sink in itertools.product(("content", "pick"), HOLDERS, LINKS, WRITERS, SINKS):
        for which in WHICHS:
            c = (store, holder, link, "caller", "body", "amp", which, writer, sink)
            if dom_feasible(c) is None and c not in chosen:
                chosen.append(c)
    return [dom_cell(c) for c in chosen], len(by_pair)


def dom_cell(combo):
    d = dict(zip(DOM_NAMES, combo))
    # The grid's five columns, for its tsv and its listing.
    d.update(kind="dom", free=d["sink"], use=d["store"], value=d["which"], path=d["holder"], control=d["link"],
             combo=combo)
    return d


# ── the fuzzer ──────────────────────────────────────────────────────────────

def fuzz_build(seed, n):
    """Program `n` of seed `seed`: a random well-formed straight-line body."""
    rng = random.Random(f"l015-fuzz/{seed}/{n}")
    p = Prog()
    routes = []
    for _ in range(rng.randint(1, 3)):
        kind = rng.choice(HOLDERS)
        for r in p.holder(kind):
            if r not in routes:
                routes.append(r)
        # Sometimes an alias of an alias.
        if rng.random() < 0.3:
            r = rng.choice(routes)
            if r != "ob":
                routes.append(p.alias_of(r, rng.choice(["addr", "copy", "wrap", "callret", "vec"])))
    for _ in range(rng.randint(2, 6)):
        r = rng.choice(routes)
        box = p.sim.objs[p.boxes[r]]
        op = rng.random()
        writer = rng.choice(WRITERS)
        if op < 0.35:
            # Point the box at a holder: the caller's box only at the
            # caller's holder (anything else dangles past the return).
            hp = "out" if box["mem"] == "caller" else rng.choice(["out", "out", "&d0", "&d1"])
            p.link(r, hp, writer)
        elif op < 0.75:
            store = rng.choice(STORES)
            p.store(store, r, rng.choice(VALUES), rng.choice(ARENAS), rng.choice(WHICHS), writer)
        elif op < 0.85:
            p.reset()
        else:
            p.read(r, rng.choice(STORES))
    # Half the programs end on a free and a read through another binding.
    if rng.random() < 0.5:
        p.reset()
        p.read(rng.choice(routes), rng.choice(STORES))
    return p


def fuzz_cells(seed, count):
    return [dict(kind="fuzz", seed=seed, n=i, free="fuzz", use=str(seed), value=str(i), path="random", control="none")
            for i in range(count)]


# ── the grid's interface ────────────────────────────────────────────────────

def program(cell):
    if cell["kind"] == "dom":
        return dom_build(cell["combo"])
    return fuzz_build(cell["seed"], cell["n"])


def cell_id(cell):
    if cell["kind"] == "dom":
        return dom_id(cell["combo"])
    return f"fuzz.{cell['seed']}.{cell['n']}"


def derive(cell):
    return program(cell).sim.finish()


def head(cell):
    return f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}\n"


def render(cell):
    return program(cell).render(head(cell))
