#!/usr/bin/env python3
"""
WHAT A PLACE NAMED TWICE HOLDS IS JUDGED — a soundness fuzzer for L015 on
programs whose places alias, branch and are left early.

WHY. L015 reads every value whole (R89 §8, R2), but for an arena's handle
apart from its memory: a store into any part of a binding is a store into all
of it, and a free on one branch reaches every read after the join. Whole is
sound only if every way two names reach one place is seen. tools/l015_grid.py
cannot show that it is: its random programs are straight lines over two struct
types. The ways it fails are what those leave out — a place named by two paths,
a pointer back into the value, a copy, a name bound twice, a body that runs
again or is left at a `break` — and each of those was a use-after-free a walk
of this checker once accepted (R91, the audit of the walk by part this file
was written for, removed by #924).

WHAT. Random programs over types that alias (two pointer fields, a struct held
by value and pointed into, a list node, two `Vec`s that may share a buffer),
with branches, loops, `break`/`continue`/`return`, helper calls that keep,
replace, relay, read and move a pointer between two fields, value and pointer
copies, pattern bindings that reuse a name in scope, and stores whose value is
read out of the place they write or out of another place — the place itself,
handed back by a callee, a view of it, a copy of its bytes (#619: the right
side runs before the store, so what it reads is the value the store replaces).

THE CONDITIONS FAMILY (--conditions). Locals the body writes (`g0`, `g1`,
`m0`, and `s0` for its length), conditions over them, writes of them, and the
shape authors write: a place given the arena's memory, a free under one
condition, a read under a condition no value satisfies with the first. Most
draws then add the one thing that puts the free behind the read: a write of the
binding between the two, or at the end of a loop's body around them; the
condition, the free or the read on the other side of a loop; the loop's own
counter for the condition; a second free; a binding stale already; a sibling
branch or a `match` arm that leaves it stale; an `or` that held or an `and`
that did not. (It was the guard family of R92, written for the guards #924
removed; the programs are the same.)

THE ORACLE, the one tools/l015_carry_fuzz.py has. Every program the compiler
ACCEPTS is built with the lifetime checks ablated (the family
tools/l015_grid.py ablates), under ASan with poisoned resets, and run on every
input of its parameters (one build, one process per input). A run that reads
freed memory — an ASan report, or the runtime's stop at a stale string — is an
accepted use-after-free: it fails, with the program cut down to the lines
without which it no longer stops at the same read (its core). A program
rejected with anything outside L015 is not judged.

NON-VACUITY, on every run. Each family's sample must hold a program the
compiler accepts (it ran, clean) and one it rejects whose ablated run does read
freed memory (the oracle fires). A sample with neither decides nothing and
fails. Measured on the compiler of #924 with the lifetime family ablated
(BLITZ_ABLATE through BLITZ_L015_COMPILER): of the first 60 programs of the
aliases sample it accepts all 60, and the gate fails on the 15 whose runs read
freed memory. With the family on, it accepts 129 of the 240 aliases programs
and 76 of the 260 conditions programs, each clean on every input.

USAGE
  tools/l015_alias_fuzz.py                        the gate: one sample of each family
  tools/l015_alias_fuzz.py --conditions           the gate's sample of the conditions family alone
  tools/l015_alias_fuzz.py --count N --seed S     another sample (of the conditions family with --conditions)
  tools/l015_alias_fuzz.py --size 6,16            longer bodies (default 3,10)
  tools/l015_alias_fuzz.py --keep DIR             keep every failing program there, with its core
"""
import argparse
import concurrent.futures
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
from collections import Counter

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asan_truth  # noqa: E402
import l015_grid  # noqa: E402

REPO = l015_grid.REPO
FAMILY = ",".join(l015_grid.FAMILY)
GATE_COUNT = 240
GATE_SEED = 527
# The conditions family's sample (--conditions).
COND_COUNT = 260
COND_SEED = 51
PROBE = 96
INPUTS = [(n, f1, f2, res) for n in range(4) for f1 in ("true", "false") for f2 in ("true", "false")
          for res in ("Ok<*Box>(&ob)", 'Error<*Box>(LookupError.NoMatch, "e")')]

PRELUDE = '''struct Holder
    s: string
    r: string
end

struct In
    s: string
end

struct Box
    p: *Holder
    q: *Holder
    t: string
    u: string
    inn: In
end

struct Node
    next: *Node
    s: string
end

struct Chk
    names: Vec<string>
    other: Vec<string>
    tag: string
    inner: In
end

fn seth(h: *Holder, v: string)
    h.s = v
end

fn setr(h: *Holder, v: string)
    h.r = v
end

fn sett(b: *Box, v: string)
    b.t = v
end

fn setps(b: *Box, v: string)
    b.p.s = v
end

fn setp(b: *Box, h: *Holder)
    b.p = h
end

fn pickp(b: *Box) -> *Holder
    return b.p
end

fn same(b: *Box) -> *Box
    return b
end

fn pushn(c: *Chk, v: string)
    c.names.push(v)
end

fn settwo(b: *Box, v: string)
    b.t = v
    b.t = "w"
end

fn relay(b: *Box, v: string)
    sett(b, v)
end

struct Wrap
    r: *Box
    w: string
end

fn geth(h: *Holder) -> string
    return h.s
end

fn pick(b: *Box, first: bool) -> *Holder
    if first
        return b.p
    end
    return b.q
end

fn swap(b: *Box)
    const k: *Holder = b.p
    b.p = b.q
    b.q = k
end

fn copyt(dst: *Box, src: *Box)
    dst.t = src.t
end

fn seti(i: *In, v: string)
    i.s = v
end

fn setinn(b: *Box, v: string)
    const q: *In = &b.inn
    q.s = v
end

fn setvia(b: *Box, v: string)
    const r: *Box = b
    r.t = v
end

fn setloop(b: *Box, v: string, n: i64)
    for i in 0 .. n
        b.u = v
    end
end

fn setq(b: *Box, v: string)
    const h: *Holder = b.q
    h.r = v
end

fn movep(b: *Box)
    b.p = b.q
end

fn moveq(b: *Box)
    const r: *Box = b
    r.q = r.p
end

fn swap2(b: *Box)
    swap(b)
end

fn ids(x: string) -> string
    return x
end
'''



class Gen:
    def __init__(self, rng, size, guards=False):
        self.r = rng
        self.size = size
        # The conditions family: conditions over locals the body also
        # writes, beside the ones over parameters. Off, the programs are the
        # ones the alias family always drew.
        self.guards = guards
        self.uid = 0
        self.ptr_boxes = ["pb"]
        self.ptr_holders = ["ph"]
        self.val_boxes = ["b0", "b1"]
        self.lines = []

    def n(self):
        self.uid += 1
        return self.uid

    def holder(self):
        return self.r.choice(["h0", "h1", "h2"])

    def box_ptr_expr(self):
        return self.r.choice(["&b0", "&b1"] + self.ptr_boxes)

    def holder_ptr_expr(self):
        return self.r.choice(["&h0", "&h1", "&h2"] + self.ptr_holders + ["out"])

    def str_place(self):
        r = self.r
        k = r.randrange(12)
        if k == 0: return f"{self.holder()}.{r.choice('sr')}"
        if k == 1: return f"{r.choice(self.val_boxes)}.{r.choice('tu')}"
        if k == 2: return f"{r.choice(self.val_boxes)}.{r.choice('pq')}.{r.choice('sr')}"
        if k == 3: return f"{r.choice(self.ptr_boxes)}.{r.choice('tu')}"
        if k == 4: return f"{r.choice(self.ptr_boxes)}.{r.choice('pq')}.{r.choice('sr')}"
        if k == 5: return f"{r.choice(self.ptr_holders)}.{r.choice('sr')}"
        if k == 6: return f"{r.choice(['n0', 'n1'])}.s"
        if k == 7: return f"{r.choice(['n0', 'n1'])}.next.s"
        if k == 8: return r.choice(["c0.tag", "c0.inner.s"])
        if k == 9: return f"c0.{r.choice(['names', 'other'])}[{r.randrange(2)}]"
        if k == 10: return f"out.{r.choice('sr')}"
        k2 = r.randrange(6)
        if k2 == 0: return r.choice(["s0", "s1", "pi.s", "pi.s"])
        if k2 == 3: return f"{r.choice(self.val_boxes)}.inn.s"
        if k2 == 4: return f"{r.choice(self.ptr_boxes)}.inn.s"
        if k2 == 1: return r.choice(["w0.w", "w0.r.t", "w0.r.u"])
        if k2 == 2: return f"w0.r.{r.choice('pq')}.{r.choice('sr')}"
        return f"{self.holder()}.s"

    def str_val(self, target=None):
        k = self.r.randrange(16)
        if k < 5: return '"x".concat(&a, "!")'
        if k < 7: return '"lit"'
        if k < 8: return '"k".concat(keep, "!")'
        if k < 10: return '"y".concat(&a2, "!")'
        if k < 11: return f"geth({self.holder_ptr_expr()})"
        if k < 14 or target is None: return self.str_place()
        # A value read out of the place the store writes, or out of another
        # place: itself, through a callee that hands it back, a view of it, a
        # copy of its bytes — what the store holds is what was read (#619).
        t = target if self.r.randrange(3) else self.str_place()
        return self.r.choice([t, t, f"ids({t})", f"{t}.view(0, {t}.length)", f'{t}.concat(&a2, "?")'])

    def cond(self):
        if self.guards:
            return self.r.choice(["f1", "not f1", "f2", "not f2", "n > 1", "n == 0", "n > 0", "n < 2",
                                  "g0", "not g0", "g0", "not g0", "g1", "not g1",
                                  "m0 == 0", "m0 > 0", "m0 > 1", "m0 < 2", "m0 != 1", "1 < m0",
                                  "s0.length == 0", "s0.length > 0", "s0.length > 2",
                                  "g0 and f2", "g0 or g1", "not (g0 or f1)", "not g0 and m0 > 0"])
        return self.r.choice(["f1", "f2", "not f1", "not f2", "n > 1", "n == 0", "n > 0"])

    # Two conditions of one binding that no value satisfies together, and the
    # binding (none for a parameter, which nothing writes).
    APART = [("g0", "not g0", "g0"), ("not g0", "g0", "g0"), ("g1", "not g1", "g1"), ("not g1", "g1", "g1"),
             ("m0 == 0", "m0 > 0", "m0"), ("m0 > 1", "m0 < 2", "m0"), ("m0 > 0", "m0 == 0", "m0"), ("m0 < 2", "1 < m0", "m0"),
             ("s0.length == 0", "s0.length > 0", "s0"), ("s0.length > 2", "s0.length == 0", "s0"),
             ("f1", "not f1", ""), ("not f2", "f2", ""), ("n == 0", "n > 0", ""), ("n > 1", "n < 2", "")]

    def write_of(self, root):
        r = self.r
        if root == "g0": return r.choice(["g0 = not g0", "g0 = true", "g0 = false", "g0 = f2"])
        if root == "g1": return r.choice(["g1 = not g1", "g1 = true", "g1 = false"])
        if root == "m0": return r.choice(["m0 = m0 + 1", "m0 = 0", "m0 = 1", "m0 = 2"])
        if root == "s0": return r.choice(['s0 = ""', 's0 = "lit"', 's0 = s1'])
        return ""

    def guarded(self, pad, depth):
        """A free under one condition and a read under its contradiction, of a
        place that holds the arena's memory — safe as it stands, and rejected
        by L015, which reads no condition. Most draws then add the one thing
        that puts the free behind the read, each of them something a reader of
        conditions would have to see: a write of the binding the conditions ask, between them or at the
        end of a loop's body around them; a guard, a free or a read on the
        other side of a loop; the loop's own counter for the condition; a
        second free; a binding stale already; a sibling branch or a `match` arm
        that leaves it stale; an `or` or an `and` that says nothing of one
        side alone."""
        r = self.r
        cond, anti, root = r.choice(self.APART)
        write = self.write_of(root) if root and r.randrange(2) == 0 else ""
        place = self.str_place()
        arena, val = r.choice([("a", '"x".concat(&a, "!")'), ("a", '"x".concat(&a, "!")'), ("a2", '"y".concat(&a2, "!")')])
        other = r.choice(["f1", "f2", "not f1", "n > 0", "n == 0"])
        p1, p2 = pad + "    ", pad + "        "
        u = self.n()
        out = [f"{pad}{place} = {val}"]
        kind = r.randrange(16) if depth < 2 else r.choice([0, 6, 7, 8, 9, 12, 13])
        free = lambda q, c=cond: [f"{q}if {c}", f"{q}    {arena}.reset()", f"{q}end"]
        read = lambda q, c=anti: [f"{q}if {c}", f"{q}    println({place})", f"{q}end"]
        tail = lambda q: [f"{q}{write}"] if write else []
        loop = lambda body: [f"{pad}for i{u} in 0 .. n"] + body + [f"{pad}end"]
        if kind <= 1:
            return out + free(pad) + tail(pad) + read(pad)
        if kind == 2:
            return out + loop(free(p1) + read(p1) + tail(p1))
        if kind == 3:
            return out + [f"{pad}if {anti}", f"{p1}for i{u} in 0 .. n"] + free(p2) + [f"{p2}println({place})"] + tail(p2) + [f"{p1}end", f"{pad}end"]
        if kind == 4:
            return out + free(pad) + loop(read(p1) + tail(p1))
        if kind == 5:
            return out + loop(read(p1) + free(p1) + tail(p1))
        if kind == 6:
            # Stale before the conditional free.
            return out + [f"{pad}{arena}.reset()"] + free(pad) + read(pad)
        if kind == 7:
            # Both branches free.
            return out + [f"{pad}if {cond}", f"{p1}{arena}.reset()", f"{pad}else", f"{p1}{arena}.reset()", f"{pad}end"] + read(pad)
        if kind == 8:
            # A second free, in the branch that reads or between the two.
            if r.randrange(2):
                return out + free(pad) + [f"{pad}if {anti}", f"{p1}{arena}.reset()", f"{p1}println({place})", f"{pad}end"]
            return out + free(pad) + [f"{pad}{arena}.reset()"] + read(pad)
        if kind == 9:
            # `a or b` that held, `a and b` that did not.
            if r.randrange(2):
                return out + free(pad, f"{cond} or {other}") + read(pad)
            return out + [f"{pad}if {anti} and {other}", f"{p1}println(0)", f"{pad}else", f"{p1}{arena}.reset()", f"{pad}end"] + read(pad)
        if kind == 10:
            # A sibling branch leaves it stale with no condition on it.
            return out + [f"{pad}{arena}.reset()", f"{pad}if {other}", f"{p1}{place} = {val}"] + free(p1) + [f"{pad}end"] + read(pad)
        if kind == 11:
            # The same through a `match` arm.
            return (out + [f"{pad}{arena}.reset()", f"{pad}match o", f"{p1}case Ok(xg{u}) =>", f"{p2}{place} = {val}"] + free(p2)
                    + [f"{p1}case Error(_) =>", f"{p2}println(0)", f"{pad}end"] + read(pad))
        if kind == 12:
            # The loop's own counter: the two never hold in one run, and do in two.
            first, later = r.choice([(f"i{u} == 0", f"i{u} > 0"), (f"i{u} < 1", f"0 < i{u}"), (f"i{u} == 1", f"i{u} > 1")])
            body = free(p1, first) + read(p1, later)
            if r.randrange(2): body = read(p1, later) + free(p1, first)
            return out + loop(body)
        if kind == 13:
            # The value is made again each run: safe with the loop's counter too.
            return [f"{pad}for i{u} in 0 .. n", f"{p1}{place} = {val}"] + free(p1, f"i{u} == 1") + read(p1, f"i{u} != 1") + [f"{pad}end"]
        # The plain shape, nested once more.
        return out + [f"{pad}if {other}"] + free(p1) + tail(p1) + read(p1) + [f"{pad}end"]

    def guard_write(self, pad):
        r = self.r
        c = r.randrange(7)
        if c == 0: return [f"{pad}g0 = {self.cond()}"]
        if c == 1: return [f"{pad}g1 = not g1"]
        if c == 2: return [f"{pad}m0 = m0 + 1"]
        if c == 3: return [f"{pad}m0 = {r.randrange(3)}"]
        if c == 4: return [f"{pad}g0 = {r.choice(['true', 'false'])}"]
        if c == 5: return [f"{pad}s0 = {r.choice(['\"\"', '\"lit\"', 's1'])}"]
        return [f"{pad}g1 = {self.cond()}"]

    def stmt(self, ind, depth, in_loop, top):
        r = self.r
        pad = "    " * ind
        if self.guards:
            g = r.randrange(100)
            if g < 7:
                return self.guard_write(pad)
            if g < 13:
                # The shape itself: a free one branch makes, a read another
                # makes, and whatever falls between them.
                out = [f"{pad}if {self.cond()}", f"{pad}    {r.choice(['a.reset()', 'a.reset()', 'a2.reset()'])}", f"{pad}end"]
                if r.randrange(3) == 0:
                    out += self.stmt(ind, depth, in_loop, False) if depth < 2 else self.guard_write(pad)
                out += [f"{pad}if {self.cond()}", f"{pad}    println({self.str_place()})", f"{pad}end"]
                return out
            if g < 22:
                return self.guarded(pad, depth)
        k = r.randrange(100)
        if k < 30:
            place = self.str_place()
            return [f"{pad}{place} = {self.str_val(place)}"]
        if k < 42:
            return [f"{pad}println({self.str_place()})"]
        if k < 50:
            return [f"{pad}a.reset()"]
        if k < 52:
            return [f"{pad}a2.reset()"]
        if k < 62:
            c = r.randrange(7)
            if c == 0: return [f"{pad}{r.choice(self.val_boxes)}.{r.choice('pq')} = {self.holder_ptr_expr()}"]
            if c == 1: return [f"{pad}pb = {r.choice(['&b0', '&b1', 'same(&b0)', 'same(pb)'])}"]
            if c == 2: return [f"{pad}ph = {r.choice(['&h0', '&h1', '&h2', 'pickp(&b0)', 'pickp(pb)', 'b1.q', 'out'])}"]
            if c == 3: return [f"{pad}{r.choice(['n0', 'n1'])}.next = {r.choice(['&n0', '&n1'])}"]
            if c == 4: return [f"{pad}{r.choice(self.ptr_boxes)}.{r.choice('pq')} = {self.holder_ptr_expr()}"]
            if c == 5: return [f"{pad}b1 = b0"]
            c2 = r.randrange(5)
            if c2 == 0: return [f"{pad}ph = pick({self.box_ptr_expr()}, {r.choice(['f1', 'f2', 'true'])})"]
            if c2 == 1: return [f"{pad}swap({self.box_ptr_expr()})"]
            if c2 == 2: return [f"{pad}w0.r = {r.choice(['&b0', '&b1', 'pb'])}"]
            if c2 == 3: return [f"{pad}copyt({self.box_ptr_expr()}, {self.box_ptr_expr()})"]
            c3 = r.randrange(3)
            if c3 == 0: return [f"{pad}pi = {r.choice(['&b0.inn', '&b1.inn', '&c0.inner', '&pb.inn'])}"]
            return [f"{pad}h2 = h0"]
        if k < 74:
            c = r.randrange(8)
            v = self.str_val()
            if c == 0: return [f"{pad}seth({self.holder_ptr_expr()}, {v})"]
            if c == 1: return [f"{pad}setr({self.holder_ptr_expr()}, {v})"]
            if c == 2: return [f"{pad}sett({self.box_ptr_expr()}, {v})"]
            if c == 3: return [f"{pad}setps({self.box_ptr_expr()}, {v})"]
            if c == 4: return [f"{pad}setp({self.box_ptr_expr()}, {self.holder_ptr_expr()})"]
            if c == 5: return [f"{pad}pushn(&c0, {v})"]
            if c == 6: return [f"{pad}settwo({self.box_ptr_expr()}, {v})"]
            c4 = r.randrange(12)
            if c4 == 0: return [f"{pad}seti({r.choice(['&b0.inn', '&b1.inn', 'pi', '&c0.inner', '&pb.inn'])}, {v})"]
            if c4 == 1: return [f"{pad}setinn({self.box_ptr_expr()}, {v})"]
            if c4 == 2: return [f"{pad}setvia({self.box_ptr_expr()}, {v})"]
            if c4 == 3: return [f"{pad}setloop({self.box_ptr_expr()}, {v}, n)"]
            if c4 == 4: return [f"{pad}setq({self.box_ptr_expr()}, {v})"]
            # A callee that moves a pointer between two fields of one box: the
            # box holds what it held, somewhere else.
            if c4 == 5: return [f"{pad}movep({self.box_ptr_expr()})"]
            if c4 == 6: return [f"{pad}moveq({self.box_ptr_expr()})"]
            if c4 == 7: return [f"{pad}swap({self.box_ptr_expr()})"]
            if c4 == 8: return [f"{pad}swap2({self.box_ptr_expr()})"]
            if c4 == 9: return [f"{pad}{r.choice(self.val_boxes)}.{r.choice('pq')} = out"]
            return [f"{pad}relay({self.box_ptr_expr()}, {v})"]
        if k < 84 and depth < 2:
            out = [f"{pad}if {self.cond()}"]
            out += self.block(ind + 1, depth + 1, in_loop, r.randrange(1, 4))
            if r.randrange(2):
                out.append(f"{pad}else")
                out += self.block(ind + 1, depth + 1, in_loop, r.randrange(1, 3))
            out.append(f"{pad}end")
            return out
        if k < 91 and depth < 2:
            out = [f"{pad}for i{self.n()} in 0 .. n"]
            out += self.block(ind + 1, depth + 1, True, r.randrange(1, 5))
            out.append(f"{pad}end")
            return out
        if k < 93 and in_loop:
            return [f"{pad}if {self.cond()}", f"{pad}    {r.choice(['break', 'continue'])}", f"{pad}end"]
        if k < 94 and top:
            return [f"{pad}if {self.cond()}", f"{pad}    return", f"{pad}end"]
        if k < 95 and depth < 2:
            u = self.n()
            out = [f"{pad}mut j{u}: i64 = 0", f"{pad}loop", f"{pad}    if j{u} >= n", f"{pad}        break", f"{pad}    end", f"{pad}    j{u} = j{u} + 1"]
            out += self.block(ind + 1, depth + 1, True, r.randrange(1, 4))
            out.append(f"{pad}end")
            return out
        if k < 97 and top:
            u = self.n()
            c = r.randrange(4)
            if c == 0:
                self.ptr_boxes.append(f"cb{u}")
                return [f"{pad}const cb{u}: *Box = {r.choice(self.ptr_boxes[:-1])}"]
            if c == 1:
                self.ptr_holders.append(f"ch{u}")
                return [f"{pad}const ch{u}: *Holder = {r.choice(self.ptr_holders[:-1])}"]
            if c == 2:
                self.val_boxes.append(f"vb{u}")
                return [f"{pad}{r.choice(['mut', 'const'])} vb{u}: Box = {r.choice(self.val_boxes[:-1])}"]
            self.ptr_boxes.append(f"rb{u}")
            return [f"{pad}const rb{u}: *Box = {r.choice(['&b0', '&b1'])}"]
        if k < 98 and depth < 2:
            name = r.choice(self.ptr_boxes + ["mb"])
            saved = list(self.ptr_boxes)
            out = [f"{pad}if {r.choice(['mut', 'const'])} Ok({name}) = o", f"{pad}    {name}.{r.choice('tu')} = {self.str_val()}"]
            if name not in self.ptr_boxes: self.ptr_boxes.append(name)
            out += self.block(ind + 1, depth + 1, in_loop, r.randrange(0, 3))
            self.ptr_boxes = saved
            out.append(f"{pad}end")
            return out
        if k < 100 and depth < 2:
            # A pattern binding, sometimes with the name of a binding in scope.
            name = r.choice(self.ptr_boxes + ["xb"])
            out = [f"{pad}match o", f"{pad}    case Ok({name}) =>"]
            saved = list(self.ptr_boxes)
            if name not in self.ptr_boxes: self.ptr_boxes.append(name)
            only = self.ptr_boxes
            self.ptr_boxes = [name]
            out += [f"{pad}        {name}.{r.choice('tu')} = {self.str_val()}"]
            self.ptr_boxes = only
            out += self.block(ind + 2, depth + 1, in_loop, r.randrange(0, 2))
            self.ptr_boxes = saved
            out += [f"{pad}    case Error(_) =>", f"{pad}        {r.choice(['println(0)', 'return']) if not in_loop else 'println(0)'}", f"{pad}end"]
            return out
        place = self.str_place()
        return [f"{pad}{place} = {self.str_val(place)}"]

    def block(self, ind, depth, in_loop, count):
        out = []
        for _ in range(count):
            out += self.stmt(ind, depth, in_loop, False)
        return out

    def program(self, inputs=None, table=None):
        """The program, run on @inputs (n, f1, f2, the Result) or on ones drawn
        with it; the body is the same for every input of one generator.

        With @table (a list of inputs) `main` makes the call of one of them, the
        one whose index L015_INPUT names: one build runs every input, each in a
        process of its own. `cell` and every other declaration are the same
        text either way, and the call `main` makes for input i is the call the
        program for input i makes, argument for argument (first_faulting_input)."""
        r = self.r
        body = []
        for _ in range(r.randrange(self.size[0], self.size[1])):
            body += self.stmt(1, 0, False, True)
        # A read at the end makes most programs observable.
        body += [f"    println({self.str_place()})" for _ in range(r.randrange(0, 3))]
        n, f1, f2 = r.randrange(0, 4), r.choice(["true", "false"]), r.choice(["true", "false"])
        res = r.choice(["Ok<*Box>(&ob)", "Ok<*Box>(&ob)", "Error<*Box>(LookupError.NoMatch, \"e\")"])
        self.shared = r.choice(["vs", "ws"])
        if inputs is not None:
            n, f1, f2, res = inputs
        self.template = (body, self.shared)
        # The table's `main` reads L015_INPUT (OS.getenv, std/os.blz); nothing
        # else of the program uses what the import adds.
        src = ('import "std/os.blz"\n' if table is not None else "") + PRELUDE + '''
fn cell(out: *Holder, keep: *Arena, n: i64, f1: bool, f2: bool, o: Result<*Box>)
    mut a = Arena.new(4096)
    defer a.destroy()
    mut a2 = Arena.new(4096)
    defer a2.destroy()
    mut s0: string = "s0"
    mut s1: string = "s1"
    mut h0: Holder = Holder { s: "h0", r: "r0" }
    mut h1: Holder = Holder { s: "h1", r: "r1" }
    mut h2: Holder = Holder { s: "h2", r: "r2" }
    mut b0: Box = Box { p: &h0, q: &h1, t: "t0", u: "u0", inn: In { s: "i0" } }
    mut b1: Box = Box { p: &h1, q: &h1, t: "t1", u: "u1", inn: In { s: "i1" } }
    mut n0: Node = Node { next: null, s: "n0" }
    mut n1: Node = Node { next: null, s: "n1" }
    n0.next = &n1
    n1.next = &n0
    mut vs: Vec<string> = Vec.new(keep, 8)
    vs.push("e0")
    vs.push("e1")
    mut ws: Vec<string> = Vec.new(keep, 8)
    ws.push("w0")
    ws.push("w1")
    mut c0: Chk = Chk { names: vs, other: ''' + self.shared + ''', tag: "tag", inner: In { s: "in" } }
    mut pb: *Box = &b0
    mut ph: *Holder = &h0
    mut w0: Wrap = Wrap { r: &b1, w: "w" }
    mut pi: *In = &b0.inn
''' + ("    mut g0: bool = f1\n    mut g1: bool = f2\n    mut m0: i64 = n\n" if self.guards else "") + "\n".join(body) + '''
end

fn main()
''' + (self.dispatch_head() if table is not None else "") + '''    mut k = Arena.new(4096)
    defer k.destroy()
    mut h: Holder = Holder { s: "h", r: "r" }
    mut oh: Holder = Holder { s: "oh", r: "or" }
    mut ob: Box = Box { p: &oh, q: &oh, t: "ot", u: "ou", inn: In { s: "oi" } }
''' + (self.dispatch(table) if table is not None else f"    cell(&h, &k, {n}, {f1}, {f2}, {res})\n") + '''    println(h.s)
    println(h.r)
    println(ob.t)
    println(ob.u)
    println(oh.s)
    println(ob.inn.s)
end
'''
        return src

    @staticmethod
    def dispatch_head():
        # Read before anything `cell` is handed exists, into an arena of its own.
        return ("    mut inputs_arena = Arena.new(64)\n    defer inputs_arena.destroy()\n"
                "    const which: i64 = String_toInt(OS.getenv(&inputs_arena, \"L015_INPUT\")) ?? -1\n")

    @staticmethod
    def dispatch(table):
        out = []
        for i, (n, f1, f2, res) in enumerate(table):
            out.append(f"    {'if' if i == 0 else 'elif'} which == {i}")
            out.append(f"        cell(&h, &k, {n}, {f1}, {f2}, {res})")
        out += ["    else", f'        eprintln("{NO_INPUT}")', "    end"]
        return "\n".join(out) + "\n"


# What the table program prints when L015_INPUT names no input of it: a run
# that made no call is no verdict, and first_faulting_input refuses it.
NO_INPUT = "l015 fuzz: L015_INPUT names no input"


def compile_with(d, ablate=False):
    env = dict(os.environ, BLITZ_HOME=REPO)
    for k in ("BLITZ_DIAG_LOG", "BLITZ_ABLATE"):
        env.pop(k, None)
    if ablate:
        env["BLITZ_ABLATE"] = FAMILY
    out_c = os.path.join(d, "abl.c" if ablate else "o.c")
    try:
        p = subprocess.run([l015_grid.compiler(), "run", "main.blz", out_c], cwd=d, env=env,
                           capture_output=True, text=True, errors="replace", timeout=120)
    except subprocess.TimeoutExpired:
        return 124, "timeout", out_c
    return p.returncode, p.stdout + p.stderr, out_c


# How long a run cut down by `core_of` may take. A program of the generator
# ends in milliseconds; one that lost the line that ends its loop never does,
# and a core has hundreds of such trials.
TRIAL_SECONDS = 5


def ablated_build(d, src):
    """The program built with the lifetime checks ablated, under ASan with
    poisoned resets, every way tools/asan_truth.py builds it: its builds, or
    None when it could not be built."""
    with open(os.path.join(d, "main.blz"), "w") as fh:
        fh.write(src)
    rc, _, c_file = compile_with(d, ablate=True)
    if rc != 0:
        return None
    exes, _ = asan_truth.build(c_file, os.path.join(d, "abl"), includes=(os.path.join(REPO, "lib"),))
    return exes


def run_built(d, exes, limit=60, extra_env=None):
    """What a built program prints, (stdout, stderr): the run of the first build that faults,
    else the first build's when every build ran to its end (tools/asan_truth.py); None past
    @limit seconds."""
    kind, (_, rc, out, err), _ = asan_truth.judge(exes, lambda r: r[1] is not None and faulted(r[2:]), lambda r: r[1] is not None,
                                               d, limit, asan_truth.env(**(extra_env or {})))
    return None if rc is None else (out, err)


def ablated_run(d, src, limit=60):
    """What the program prints when it runs with the lifetime checks ablated,
    (stdout, stderr); None when it could not be built or did not end within
    @limit seconds."""
    exes = ablated_build(d, src)
    return None if exes is None else run_built(d, exes, limit)


def first_faulting_input(d, key, size, conds):
    """The index into INPUTS of the first input on which the program of @key
    reads freed memory when run with the lifetime checks ablated; None when it
    reads none on any.

    The question a program per input answers — build input i's program, run
    it, go on to the next — asked of ONE build: the table program
    (Gen.program(table=)), whose `main` makes input i's call when L015_INPUT is
    i, run once per input, each run a process of its own as each program per
    input was. The builds were the cost: 64 compilations and 64 ASan links of
    one `cell` for every program the compiler accepts. The program it is
    asked of was accepted, so its table builds: one that does not is a defect
    of the table, and stops the run rather than leave 64 inputs unasked."""
    exes = ablated_build(d, Gen(random.Random(key), size, conds).program(table=INPUTS))
    if exes is None:
        raise RuntimeError(f"the table program of {key} (Gen(random.Random({key}), {size}, {conds})"
                           ".program(table=INPUTS)) does not build with the lifetime checks ablated")
    for idx in range(len(INPUTS)):
        out = run_built(d, exes, extra_env={"L015_INPUT": str(idx)})
        if out is not None and NO_INPUT in out[1]:
            raise RuntimeError(f"the table program of {key} ran no input for L015_INPUT={idx}")
        if faulted(out):
            return idx
    return None


def faulted(out):
    return out is not None and ("stale:" in out[1] or "AddressSanitizer" in out[1])


def reads_freed(d, src):
    """Does the program read freed memory when it runs with the lifetime
    checks ablated? None when it could not be built."""
    out = ablated_run(d, src)
    return None if out is None else faulted(out)


BODY = "\nfn cell("
PRINT = re.compile(r"^(\s*)println\(")
MARK = re.compile(r"^@(\d+)$", re.M)


def marked(src):
    """The program with a marker printed before every `println` of `cell` and
    `main`: which one a faulting run stopped at."""
    head, sep, tail = src.partition(BODY)
    out, k = [], 0
    for line in tail.split("\n"):
        m = PRINT.match(line)
        if m:
            k += 1
            out.append(f'{m.group(1)}println("@{k}")')
        out.append(line)
    return head + sep + "\n".join(out)


def stops_after(d, src, limit=60):
    """The marker a faulting run of the marked program printed last; None when
    the run does not read freed memory."""
    out = ablated_run(d, src, limit)
    if not faulted(out):
        return None
    seen = MARK.findall(out[0])
    return seen[-1] if seen else "0"


def core_of(d, src):
    """The core of a program whose run reads freed memory: the program, marked,
    less every line of `cell` and `main` it can lose and still stop after the
    same marker (delta debugging, down to single lines). None when the marked
    program does not fault."""
    src = marked(src)
    pin = stops_after(d, src)
    if pin is None:
        return None
    head, sep, tail = src.partition(BODY)
    lines = tail.split("\n")
    parts = 2
    while len(lines) > 1:
        chunk = max(1, len(lines) // parts)
        cut, i = False, 0
        while i < len(lines):
            trial = lines[:i] + lines[i + chunk:]
            if trial and stops_after(d, head + sep + "\n".join(trial), TRIAL_SECONDS) == pin:
                lines, cut = trial, True
            else:
                i += chunk
        if not cut:
            if chunk == 1:
                break
            parts = min(len(lines), parts * 2)
    return head + sep + "\n".join(lines)


def probe_one(args):
    """Does rejected program @i of the sample read freed memory when run with
    the lifetime checks ablated?"""
    i, seed, size, conds = args
    d = tempfile.mkdtemp(prefix=f"l015ap{i}.")
    try:
        return bool(reads_freed(d, Gen(random.Random(seed * 1000003 + i), size, conds).program()))
    finally:
        shutil.rmtree(d, ignore_errors=True)


def one(args):
    i, seed, size, keep, conds = args
    key = seed * 1000003 + i
    src = Gen(random.Random(key), size, conds).program()
    d = tempfile.mkdtemp(prefix=f"l015af{i}.")
    try:
        with open(os.path.join(d, "main.blz"), "w") as fh:
            fh.write(src)
        rc, text, _ = compile_with(d)
        if rc != 0:
            if l015_grid.codes_of(text) != ["L015"]:
                return "skip", i, None
            return "rejected", i, None
        # Accepted: the verdict is for every input, so the body runs on each.
        hit = first_faulting_input(d, key, size, conds)
        if hit is None:
            return "clean", i, None
        src = Gen(random.Random(key), size, conds).program(INPUTS[hit])
        if keep:
            core = core_of(d, src)
            dst = os.path.join(keep, f"uaf.{seed}.{i}")
            os.makedirs(dst, exist_ok=True)
            with open(os.path.join(dst, "main.blz"), "w") as fh:
                fh.write(src)
            if core is not None:
                with open(os.path.join(dst, "core.blz"), "w") as fh:
                    fh.write(core)
        return "uaf", i, INPUTS[hit]
    finally:
        shutil.rmtree(d, ignore_errors=True)


def sample(seed, count, size, conds, jobs, keep):
    """One sample of one family, judged and printed; 0 when nothing in it fails."""
    tally, bad = Counter(), []
    oracle_fired = False
    family = "conditions" if conds else "aliases"
    with concurrent.futures.ProcessPoolExecutor(max_workers=jobs) as ex:
        todo = [(i, seed, size, keep, conds) for i in range(count)]
        probes = []
        for verdict, i, inp in ex.map(one, todo, chunksize=4):
            tally[verdict] += 1
            if verdict == "rejected" and i < PROBE:
                probes.append(i)
            if verdict == "uaf":
                bad.append(f"program {i} ({family}, seed {seed}): accepted, and its run on input {inp} reads freed memory")
        # The oracle's own check: does one of the first programs the compiler
        # rejects read freed memory when run ablated? They are asked in their
        # order, a batch of `jobs` at a time, and the asking stops at the first
        # batch that holds one: the answer is the one asking all of them gives,
        # without building the rest.
        probes.sort()
        for b in range(0, len(probes), jobs):
            batch = [(i, seed, size, conds) for i in probes[b:b + jobs]]
            if any(ex.map(probe_one, batch)):
                oracle_fired = True
                break
    status = 0
    for b in bad:
        print("✗", b)
        status = 1
    if bad and not keep:
        print("  rerun with --keep DIR to save the programs and their cores")
    if tally["clean"] == 0:
        print(f"✗ l015 alias fuzz: the compiler accepted no program of the {family} sample that ran clean — it decides nothing")
        status = 1
    if not oracle_fired:
        print(f"✗ l015 alias fuzz: no rejected program of the {family} sample read freed memory when run — the oracle decides nothing")
        status = 1
    print(f"  l015 alias fuzz, {family}: {count} programs (seed {seed}); accepted {tally['clean'] + tally['uaf']} — "
          f"clean on every input {tally['clean']}, reading freed memory {tally['uaf']}; rejected {tally['rejected']}; "
          f"not judged (rejected by another check) {tally['skip']}")
    return status


def fanout_jobs(cap=None):
    """The width of a fan-out: the jobs setting (`cap`, else BLITZ_TEST_JOBS,
    else the cores) lowered to what the memory this process may take holds at
    one worker's measured peak — tools/fanout.sh, the bound every fan-out of
    this tree shares (#708). The jobs setting alone where that cannot run."""
    env = dict(os.environ)
    if cap is not None:
        env["BLITZ_TEST_JOBS"] = str(cap)
    setting = int(env.get("BLITZ_TEST_JOBS") or os.cpu_count() or 4)  # fanout: the fallback where fanout.sh cannot run
    try:
        out = subprocess.run([os.path.join(os.path.dirname(os.path.abspath(__file__)), "fanout.sh"), "jobs"],
                             env=env, capture_output=True, text=True, errors="replace", timeout=300).stdout.strip()
        return max(1, int(out))
    except (OSError, ValueError, subprocess.SubprocessError):
        return setting


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--count", type=int)
    ap.add_argument("--seed", type=int)
    ap.add_argument("--size", default="3,10")
    ap.add_argument("--jobs", type=int, default=None,
                    help="parallel workers; lowered to what memory holds (tools/fanout.sh)")
    ap.add_argument("--keep")
    ap.add_argument("--conditions", action="store_true")
    a = ap.parse_args()
    a.jobs = fanout_jobs(a.jobs)
    size = tuple(int(x) for x in a.size.split(","))
    if a.keep:
        os.makedirs(a.keep, exist_ok=True)
    if not os.access(l015_grid.compiler(), os.X_OK):
        print("✗ l015 alias fuzz: no compiler at build/blitzc — run ./blitz.sh rebuild", file=sys.stderr)
        return 1
    if a.count is None and a.seed is None and not a.conditions:
        # The gate: one sample of each family.
        status = sample(GATE_SEED, GATE_COUNT, size, False, a.jobs, a.keep)
        status |= sample(COND_SEED, COND_COUNT, size, True, a.jobs, a.keep)
    else:
        seed = a.seed if a.seed is not None else (COND_SEED if a.conditions else GATE_SEED)
        count = a.count if a.count is not None else (COND_COUNT if a.conditions else GATE_COUNT)
        status = sample(seed, count, size, a.conditions, a.jobs, a.keep)
    if status == 0:
        print("✅ every program L015 accepted read no freed memory on any input")
    return status


if __name__ == "__main__":
    sys.exit(main())
