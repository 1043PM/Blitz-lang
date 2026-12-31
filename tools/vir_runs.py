#!/usr/bin/env python3
"""tools/vir_runs.py — what a program does when it runs, against the lowered form.

WHY. The verifiers read the lowered form (src/vir.blz, src/vir_lower.blz, src/vir_clo.blz);
the program that runs is the C that src/codegen*.blz emits by another way. What is proven of
a program is proven of its form. tools/vir_addr.py holds the addresses that the C takes to
those the form states. This holds what the program does, and in which order, to the form's
statements and edges.

THE RUN. The program is built with a hook on the entry and the exit of each C function
(-finstrument-functions) and run. For each activation of a function that the form has a body
for, the run gives the calls it made, in order, of functions that the form has a body for.
Which body a C function is made of is tools/vir_addr.py's answer (Judge.of).

THE FORM. The bodies as the lifetime model is handed them, with their blocks:
`BLITZ_VIR=runs` (src/vir_addr.blz).

THE RULE. The calls of an activation are those of one path through its body. And where the
form settles a branch, by constants that it stores itself, the path takes that side: what a
reader of the form may conclude of a value, the program does. So a value is followed here as
far as any reader could: `true`, `false`, the numbers 0 to 127, a member of an enum or a state,
a Result's `ok`, the variant of a union; through locals, their fields, and what a callee's own
form stores through a pointer or returns. A place whose address goes where the form doesn't
say is followed no more.

By design the form and the C differ in these, which count for nothing:
  - an f-string, a derived Show: the C builds the text by calls, the form by one operation;
  - a read of a string in a derived helper, its hash too, which the form states as `String_eq(x, x)`;
  - a derived copy and `__deep_clone_into`, each one operation in the form: what its C calls to copy the
    members is its own (a type of std/ has a copy of its own; a program's is refused, E_NO_COPY);
  - the invariants of a zero value, which an allocator makes or a literal leaves (#1955): the form has one
    check for each type on a literal, and none on an allocator. They are handed zeros alone;
  - a container's hash and comparison of a key, one call for whichever the key's type has;
  - a test with rows: each row is a run of its own, and the form builds them all first;
  - a program that stops: an assertion that fails ends the run, and the form goes on.

WHAT IT CAN'T SHOW.
  - A path that no run took. A run says nothing of the sides it doesn't take.
  - What a free runs: the cleanups are the lifetime model's to order (Lcm_run_cleanups), and
    tools/lint_effect_edges.sh holds which of them each function answers for to the C. Calls
    made under a free are left out here.
  - What is handed to a call, copied or freed: only which calls are made. The addresses
    among them are tools/vir_addr.py's.
  - A call of a function with no body in the form, C's or a library's.
  - What a body with too many states settles (STATES, VALUES_S): its calls are held to a path, its
    branches aren't. The last line counts them.

PROVES IT CAN FIRE, on every run: each program of tools/vir_runs/ has no finding as it is. With any
branch of the function `walk` cut to the side not taken, or with its two sides turned round, there
is one; and a form cut short is not read as whole. A finding that KNOWN has no row for fails.

Usage: tools/vir_runs.py [--blitzc <bin>] [--jobs <n>] [--seed <s>] [--programs <n>] [--drawn <n>] [--changed] [--all] [<file.blz>...]
  With no file: a sample of the tree's programs (rosetta/, test/, tools/lc_model_safe/) and of
  programs drawn here, whose conditions are all settled by the form. --changed:
  beside the sample, every one that the branch changed (tools/changed_here.py). --all: every one of the tree.
  tools/vir_runs.py --draw <seed>     prints a drawn program
"""
import collections
import glob
import hashlib
import multiprocessing
import os
import random
import re
import struct
import subprocess
import sys
import tempfile
import time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(REPO, "tools"))
import changed_here  # noqa: E402
import vir_addr as addr  # noqa: E402
# own tree: every compile's environment is vir_addr.py's clean_env, which names it.

FIXTURES = "tools/vir_runs"
FAULTS, IN = FIXTURES + "/branches.blz", "walk"
# What `blz check` draws: programs of the tree, and drawn ones, under one seed.
SEED, PROGRAMS, DRAWN = 1, 100, 30
TREE = ("rosetta/*/main.blz", "test/test_*.blz", "tools/lc_model_safe/*.blz")
STATES = 4000       # of one step of a run, before its values are given up
STEPS = 1500        # of one call read for what it stores, before that is given up
VALUES_S = 8        # of one program whose values are followed; past them its calls are held to a path alone
CALLS = 3000        # of one activation that are held to its form
RUN_S = 5           # a run stopped there is held to what it did until then
EVENTS = 1 << 21    # entries and exits kept of one run

# A place where the form is known not to be what the program does: a regular expression that all of a
# finding's text matches -> why, and the issue. A program of tools/vir_runs/ has each; a row that none
# meets any more is taken out.
KNOWN = {
}

HOOKS = r"""
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <unistd.h>
#define BARE __attribute__((no_instrument_function))
typedef struct { uint64_t v; uint32_t t; uint32_t none; } Event;
/* The first entry counts the others. The file is shared: each test runs in a process of its own. */
static Event* events; static __thread uint32_t me;
BARE static void child(void) { me = 0; }
BARE __attribute__((constructor)) static void start(void) {
    const char* p = getenv("VIR_RUNS_OUT"); if (!p) return;
    int fd = open(p, O_RDWR | O_CREAT | O_TRUNC, 0600);
    if (fd < 0 || ftruncate(fd, (off_t)EVENTS * sizeof(Event))) return;
    events = mmap(0, (size_t)EVENTS * sizeof(Event), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (events == MAP_FAILED) events = 0;
    close(fd);
    pthread_atfork(0, 0, child);
}
BARE static void put(uint64_t v) {
    if (!events) return;
    if (!me) me = (uint32_t)syscall(SYS_gettid);
    uint64_t i = __atomic_load_n(&events[0].v, __ATOMIC_RELAXED) >= EVENTS ? EVENTS : __atomic_add_fetch(&events[0].v, 1, __ATOMIC_RELAXED);
    if (i < EVENTS) { events[i].t = me; events[i].v = v; }
}
BARE void __cyg_profile_func_enter(void* f, void* c) { (void)c; put((uint64_t)(uintptr_t)f << 1 | 1); }
BARE void __cyg_profile_func_exit(void* f, void* c) { (void)c; put((uint64_t)(uintptr_t)f << 1); }
"""
GCC = ["gcc", "-O0", "-g0", "-w", "-no-pie", "-fno-pie", "-fwrapv", "-ffp-contract=off", "-finstrument-functions", "-I", "lib"]

# ── The form ─────────────────────────────────────────────────────────────────
# src/vir.blz's codes.
L_RET, L_PARAM, L_AMBIENT = 1, 2, 6
S_ASSIGN, S_CALL, S_ASSERT, S_ASSUME, S_SPAWN, S_DEAD = 1, 2, 5, 6, 7, 12
R_USE, R_UNARY, R_BINARY, R_AGG, R_TEST = 1, 2, 3, 4, 6
C_DIRECT, C_INTRINSIC = 1, 4
A_BOUNDS, A_OVF = 3, 4
F_AMBIENT, F_CLEANUP, ROWS = 2, 4, 1024
T_GOTO, T_SWITCH, T_RETURN = 1, 2, 3
STEP = re.compile(r"\.\w+|\*|\[\]|![\w.]+")

Stmt = collections.namedtuple("Stmt", "kind sub flags text into ops")
End = collections.namedtuple("End", "kind yes no op")


class Flow:
    """A body: its locals' kinds, its blocks (its statements, how it ends)."""
    __slots__ = ("name", "file", "chain", "whole", "kinds", "blocks", "builds_text", "copies", "params", "ret", "ambient")


def split_place(p):
    """`3.state*` -> (3, (".state", "*"))."""
    m = re.match(r"\d+", p)
    return int(m.group(0)), tuple(STEP.findall(p[m.end():]))


def operand(o):
    if o[:1] in "=&":
        return (o[0],) + split_place(o[1:])
    return (o[:1], o[1:])


def flows(text):
    """The bodies a compile printed, in the order of addr.form's."""
    out, b = [], None
    for l in text.split("\n"):
        if not l.startswith("VIRADDR\t"):
            continue
        p = l.split("\t")
        if p[1] == "B":
            b = Flow()
            b.name, b.file, b.whole, b.kinds, b.blocks = p[3], p[4], p[6] == "1", {}, []
            b.chain = "$chain" in p[9][len(p[8]):]
            out.append(b)
        elif p[1] == "N":
            b.kinds[int(p[2])] = int(p[3])
        elif p[1] == "K":
            b.blocks.append([[], None])
        elif p[1] == "S":
            into = None if p[6] == "_" else split_place(p[6])
            b.blocks[-1][0].append(Stmt(int(p[2]), int(p[3]), int(p[4]), p[5], into, tuple(operand(o) for o in p[7:])))
        elif p[1] == "T":
            b.blocks[-1][1] = End(int(p[2]), int(p[3]), int(p[4]), operand(p[5]))
    for b in out:
        b.params = [l for l, k in sorted(b.kinds.items()) if k == L_PARAM]
        b.ret = next((l for l, k in b.kinds.items() if k == L_RET), None)
        b.ambient = next((l for l, k in b.kinds.items() if k == L_AMBIENT), None)
        b.copies = any(s.text == "__deep_clone_into" for ss, _ in b.blocks for s in ss)
        b.builds_text = b.file == "<emitted>" or any(s.kind == S_CALL and s.text == "fstring" for ss, _ in b.blocks for s in ss)
    return out


# ── What the form settles ────────────────────────────────────────────────────
# A store: (frame, local, steps) -> what is there, for the places that hold a value the form
# settles; (frame, local) -> LOST for a local whose address went where the form doesn't say.
LOST = "lost"
NULL = "null"
Ref = collections.namedtuple("Ref", "frame local steps")
Name = collections.namedtuple("Name", "name")        # a member of an enum, a state, a `const`


class GiveUp(Exception):
    pass


class Form:
    def __init__(self, bodies, members):
        self.bodies, self.members = bodies, members
        self.by_name = {}
        for i, b in enumerate(bodies):
            self.by_name.setdefault(b.name, i)
        self.left, self.until = 0, float("inf")
        self.summaries = {}

    # -- Places
    @staticmethod
    def at(store, frame, local, steps):
        """Where a place is, past the pointers the store knows; None where it doesn't."""
        here = ()
        for i, s in enumerate(steps):
            if s == "[]":
                return None
            if s == "*":
                r = store.get((frame, local, here))
                if not isinstance(r, Ref):
                    return None
                frame, local, here = r
                continue
            here += (s,)
        return None if store.get((frame, local)) == LOST else (frame, local, here)

    def forget(self, store, frame, local, steps):
        """A store in an element: all of the value that it is in, or that the pointer leads to, is not known."""
        for i, s in enumerate(steps):
            if s == "[]":
                p = self.at(store, frame, local, steps[:i])
                r = store.get(p) if p else None
                p = Ref(r.frame, r.local, ()) if isinstance(r, Ref) else p
                for k in self.under(store, p) if p else []:
                    del store[k]
                return

    @staticmethod
    def under(store, place):
        n = len(place[2])
        return [k for k in store if len(k) == 3 and k[0] == place[0] and k[1] == place[1] and k[2][:n] == place[2]]

    @staticmethod
    def lose(store, tree):
        """The pointers in `tree` went where the form doesn't say: what they lead to is followed no more."""
        todo = [r for r in tree.values() if isinstance(r, Ref)]
        while todo:
            r = todo.pop()
            if store.get((r.frame, r.local)) == LOST:
                continue
            for k in [k for k in store if len(k) == 3 and k[0] == r.frame and k[1] == r.local]:
                v = store.pop(k)
                if isinstance(v, Ref):
                    todo.append(v)
            store[(r.frame, r.local)] = LOST

    def read(self, store, frame, op):
        """What an operand is: {steps: value} of what is known in it."""
        k = op[0]
        if k == "=":
            p = self.at(store, frame, op[1], op[2])
            if p is None:
                return {}
            # (A member of an enum is a field of the enum's name.)
            of = store.get(p[:2] + (p[2][:-1],)) if p[2] else None
            if isinstance(of, Name):
                return {(): Name(of.name + "_" + p[2][-1][1:])}
            return {q[2][len(p[2]):]: store[q] for q in self.under(store, p)}
        if k == "&":
            p = self.at(store, frame, op[1], op[2])
            return {} if p is None else {(): Ref(*p)}
        if k == "#":
            t = op[1]
            if t in ("true", "false"):
                return {(): t == "true"}
            if t == "null":
                return {(): NULL}
            if t.isdigit() and len(t) <= 3 and int(t) <= 127:
                return {(): int(t)}
            return {}
        if k == "@":
            return {(): Name(op[1])}
        return {}

    def write(self, store, frame, into, tree):
        if into is None:
            self.lose(store, tree)
            return
        p = self.at(store, frame, *into)
        if p is None:
            self.lose(store, tree)
            self.forget(store, frame, *into)
            return
        for q in self.under(store, p):
            del store[q]
        for s, v in tree.items():
            store[(p[0], p[1], p[2] + s)] = v

    # -- Values
    def same(self, a, b):
        if a is None or b is None:
            return None
        if isinstance(a, Name) and isinstance(b, Name):
            if a == b:
                return True
            return False if a.name in self.members and b.name in self.members else None
        if isinstance(a, (Name, Ref)) or isinstance(b, (Name, Ref)) or type(a) is not type(b):
            return None
        return a == b

    def binary(self, op, a, b):
        if op in ("==", "!="):
            s = self.same(a, b)
            return s if s is None or op == "==" else not s
        if type(a) is bool and type(b) is bool:
            return {"and": a and b, "or": a or b}.get(op)
        if type(a) is not int or type(b) is not int:
            return None
        if op in ("<", ">", "<=", ">="):
            return {"<": a < b, ">": a > b, "<=": a <= b, ">=": a >= b}[op]
        r = {"+": a + b, "-": a - b}.get(op)
        return r if r is not None and 0 <= r <= 127 else None

    def test(self, what, trees):
        t = trees[0]
        if what == "ok":
            return t.get((".ok",))
        if what == "nonnull":
            v = t.get(())
            return True if isinstance(v, Ref) else False if v == NULL else None
        if what.startswith("is "):
            w = what[3:]
            if w in ("Ok", "Error"):
                ok = t.get((".ok",))
                return None if ok is None else ok == (w == "Ok")
            tag, v = t.get(("#variant",)), t.get(())
            if tag is not None:
                return tag == w.split(".")[-1]
            return self.same(v, Name(w.replace(".", "_"))) if isinstance(v, Name) else None
        vs = [x.get(()) for x in trees]
        if what == "==":
            return self.same(vs[0], vs[1])
        if what == "range" and all(type(v) is int for v in vs):
            return vs[1] <= vs[0] <= vs[2]
        return None

    def rvalue(self, store, frame, s):
        trees = [self.read(store, frame, o) for o in s.ops]
        if s.sub == R_USE:
            return trees[0] if trees else {}
        if s.sub == R_AGG:
            for t in trees[1:]:
                self.lose(store, t)
            first = trees[0] if trees else {}
            if s.text in ("Ok", "Error"):
                got = {(".ok",): s.text == "Ok"}
            elif trees or "." in s.text:
                got = {("#variant",): s.text.split(".")[-1]}
            else:
                return {}
            got.update({("!" + s.text.split(".")[-1],) + k: v for k, v in first.items()})
            return got
        v = None
        if s.sub == R_UNARY:
            a = trees[0].get(())
            v = not a if s.text == "not" and type(a) is bool else None
        elif s.sub == R_BINARY:
            v = self.binary(s.text, trees[0].get(()), trees[1].get(()))
        elif s.sub == R_TEST:
            v = self.test(s.text, trees)
        else:
            for t in trees:
                self.lose(store, t)
        return {} if v is None else {(): v}

    # -- Steps
    def callee(self, s):
        """The body a call runs, by its place in the form; None for one with none there."""
        return self.by_name.get(s.text) if s.kind == S_CALL and s.sub == C_DIRECT and not s.flags & F_CLEANUP else None

    def enter(self, store, frame, s, t, to):
        """The callee's parameters in frame `to`; False where the operands aren't its."""
        b, ops = self.bodies[t], list(s.ops)
        slots = list(b.params)
        if b.ambient is not None and len(ops) == len(slots) + 1:
            ops = ops[1:]
        if len(ops) != len(slots):
            return False
        for l, o in zip(slots, ops):
            self.write(store, to, (l, ()), self.read(store, frame, o))
        return True

    def leave(self, store, frame, t):
        """What the callee in `frame` returns, its frame taken away."""
        b = self.bodies[t]
        got = {} if b.ret is None else {k[2]: store[k] for k in self.under(store, (frame, b.ret, ()))}
        for k in [k for k in store if k[0] == frame]:
            del store[k]
        gone = lambda v: isinstance(v, Ref) and v.frame == frame
        for k in [k for k, v in store.items() if gone(v)]:
            del store[k]
        return {k: v for k, v in got.items() if not gone(v)}

    def unknown(self, store, frame, s):
        """A call whose callee the form says nothing of."""
        for o in s.ops:
            self.lose(store, self.read(store, frame, o))
        if s.kind == S_CALL and s.sub == C_INTRINSIC and s.text == "assert" and s.ops:
            v = self.read(store, frame, s.ops[0]).get(())
            self.write(store, frame, s.into, {} if v is None else {(".ok",): v})
        else:
            self.write(store, frame, s.into, {})

    def after(self, store, frame, s, depth=1):
        """The stores a call may leave: what the callee's own form stores and returns."""
        t = self.callee(s)
        if t is None or depth > 6:
            self.unknown(store, frame, s)
            return [store]
        # What the callee can see: what its operands lead to.
        seen, todo = set(), [self.read(store, frame, o) for o in s.ops]
        while todo:
            for v in todo.pop().values():
                if isinstance(v, Ref) and (v.frame, v.local) not in seen:
                    seen.add((v.frame, v.local))
                    todo.append({k: store[k] for k in store if len(k) == 3 and k[:2] == (v.frame, v.local)})
        full = dict(store)
        if not self.enter(full, frame, s, t, ("in", depth)):
            self.unknown(store, frame, s)
            return [store]
        key = (t, depth, frozenset(kv for kv in full.items() if kv[0][0] == ("in", depth) or kv[0][:2] in seen))
        if key not in self.summaries:
            start = dict(key[2])
            try:
                self.summaries[key] = self.outcomes(t, start, ("in", depth), depth)
            except GiveUp:
                self.summaries[key] = None
        got = self.summaries[key]
        if got is None:
            self.unknown(store, frame, s)
            return [store]
        out = []
        for ret, left in got:
            now = {k: v for k, v in store.items() if k[:2] not in seen}
            now.update(left)
            self.write(now, frame, s.into, dict(ret))
            out.append(now)
        return out

    def spend(self):
        self.left -= 1
        if self.left < 0 or time.time() > self.until:
            raise GiveUp

    def outcomes(self, t, store, frame, depth):
        """Every (what it returns, what is left) of body `t`, joined past a few."""
        if depth == 1:
            self.left = STEPS
        done, todo, met = [], [(0, 0, store)], set()
        while todo:
            blk, i, st = todo.pop()
            key = (blk, i, frozenset(st.items()))
            if key in met:
                continue
            met.add(key)
            self.spend()
            ss, end = self.bodies[t].blocks[blk]
            alive = True
            while i < len(ss):
                s = ss[i]
                i += 1
                self.spend()
                if s.kind == S_CALL and not s.flags & F_CLEANUP:
                    nexts = self.after(st, frame, s, depth + 1)
                    if len(nexts) != 1:
                        todo += [(blk, i, n) for n in nexts]
                        alive = False
                        break
                    st = nexts[0]
                elif not self.plain(st, frame, s):
                    alive = False
                    break
            if not alive:
                continue
            if end.kind == T_RETURN:
                ret = self.leave(st, frame, t)
                done.append((ret, st))
            for n in self.nexts(st, frame, end):
                todo.append((n, 0, dict(st)))
        if len(done) > 4:
            done = [self.join(done)]
        return [(tuple(r.items()), s) for r, s in done]

    def join(self, done):
        ret, left = dict(done[0][0]), dict(done[0][1])
        lost = {k for _, s in done for k, v in s.items() if v == LOST}
        for r, s in done[1:]:
            ret = {k: v for k, v in ret.items() if r.get(k, None) == v and type(r.get(k)) is type(v)}
            left = {k: v for k, v in left.items() if s.get(k, None) == v and type(s.get(k)) is type(v)}
        # (A pointer returned on some paths only leads somewhere all the same.)
        for r, _ in done:
            self.lose(left, {k: v for k, v in r.items() if k not in ret})
        for k in lost:
            self.lose(left, {(): Ref(k[0], k[1], ())})
        return ret, left

    def plain(self, store, frame, s):
        """Do a statement that is no call of a body; False where the program stops in it."""
        if s.kind == S_ASSIGN:
            self.write(store, frame, s.into, self.rvalue(store, frame, s))
        elif s.kind == S_DEAD:
            l = int(s.text)
            for k in [k for k in store if k[0] == frame and k[1] == l]:
                del store[k]
        elif s.kind in (S_ASSERT, S_ASSUME):
            if s.sub not in (A_BOUNDS, A_OVF) and s.ops and self.read(store, frame, s.ops[0]).get(()) is False:
                return False
        elif s.kind == S_SPAWN or (s.kind == S_CALL and not s.flags & F_CLEANUP):
            self.unknown(store, frame, s)
        elif s.into is not None:
            self.write(store, frame, s.into, {})
        return True

    def nexts(self, store, frame, end):
        if end.kind == T_GOTO:
            return [end.yes]
        if end.kind == T_SWITCH:
            v = self.read(store, frame, end.op).get(())
            return [end.yes, end.no] if type(v) is not bool else [end.yes if v else end.no]
        return []


# ── A run against it ─────────────────────────────────────────────────────────
# What the compiler writes and the form states as an operation, with no body: an object made in an arena, and a copy,
# whose members the model reads off the type (Lcm_copy_shares).
OPERATIONS = re.compile(r"_(alloc|allocTracked|newTracked|clone)$")
EXTERN = re.compile(r"^\s*@extern\b.*\n(?:\s*@.*\n)*\s*(?:pub )?fn (\w+)", re.M)
STD = re.compile(r"(^|/)std/[^/]+\.blz$")
TEXT = re.compile(r"^StringBuilder_|^String_from")
KEYED = {"__key_hash": re.compile(r"(_keyHash|_hash)$"), "__key_eq": re.compile(r"(_eq|_equal)$")}


STOPPED = (), frozenset()


class Walk:
    """The paths of one body that agree with the calls met so far. A state: the bodies it is in
    (a fused chain's loop is a body of the form, and lines of its caller in the C), each with its
    block and its next statement, and what the form settles there."""

    def __init__(self, form, values=True):
        self.form, self.values, self.known, self.settled = form, values, {}, 0

    def freeze(self, stack, store):
        return stack, frozenset(store.items()) if self.values else frozenset()

    def spread(self, states):
        """(may it have returned, {what may be called next: the states past it})."""
        form, seen, todo = self.form, set(states), list(states)
        ends, asks = False, collections.defaultdict(set)
        while todo:
            if self.values and (len(seen) > STATES or time.time() > form.until):
                raise GiveUp
            stack, frozen = todo.pop()
            if not stack:
                ends = True     # (the form stops here; a test that is to stop returns all the same)
                continue
            store, frame = dict(frozen), len(stack) - 1
            t, blk, i = stack[-1]
            b = form.bodies[t]
            ss, end = b.blocks[blk]
            out = []
            past = lambda n: stack[:-1] + ((t, blk, n),)
            if i < len(ss):
                s = ss[i]
                to = form.callee(s)
                keyed = KEYED.get(s.text) if s.kind == S_CALL else None
                if to is not None and keyed is None and form.bodies[to].chain and len(stack) < 5:
                    if not self.values or form.enter(store, frame, s, to, frame + 1):
                        out.append(self.freeze(past(i) + ((to, 0, 0),), store))
                elif to is not None or keyed:
                    left = [store]
                    if self.values:
                        left = form.after(store, frame, s) if to is not None else [form.unknown(store, frame, s) or store]
                    for n in [self.freeze(past(i + 1), st) for st in left] or [STOPPED]:
                        asks[s.text if keyed else to].add(n)
                        # (Not every key's type has a function; a string's read is no call; a row's is another run's; a zero's.)
                        if keyed or s.flags & ROWS or (s.text.endswith("__check_invariants") and s.ops == (("#", "0"),)) or (b.file == "<emitted>" and s.text == "String_eq"):
                            out.append(n)
                elif not self.values or form.plain(store, frame, s):
                    out.append(self.freeze(past(i + 1), store))
                else:
                    out.append(STOPPED)
            elif end.kind == T_RETURN:
                if len(stack) == 1:
                    ends = True
                else:
                    up, ublk, ui = stack[-2]
                    if self.values:
                        got = form.leave(store, frame, t)
                        form.write(store, frame - 1, form.bodies[up].blocks[ublk][0][ui].into, got)
                    out.append(self.freeze(stack[:-2] + ((up, ublk, ui + 1),), store))
            else:
                n = form.nexts(store, frame, end) if self.values else [end.yes, end.no][:end.kind if end.kind < 3 else 0]
                if self.values and end.kind == T_SWITCH and len(n) == 1:
                    self.settled += 1
                out += [self.freeze(stack[:-1] + ((t, k, 0),), store) for k in n]
            for x in out:
                if x not in seen:
                    seen.add(x)
                    todo.append(x)
        return ends, dict(asks)

    def step(self, states):
        if states not in self.known:
            self.known[states] = self.spread(states)
        return self.known[states]

    def holds(self, t, calls, done):
        """None: a path; else (which call isn't on one, what the form has there)."""
        states, b = frozenset([(((t, 0, 0),), frozenset())]), self.form.bodies[t]
        name = lambda x: x if isinstance(x, str) else self.form.bodies[x].name
        for n, bs in enumerate(calls):
            ends, asks = self.step(states)
            nxt = set()
            for x in bs:
                nxt |= asks.get(x, set())
                base = self.form.bodies[x].name.split("<")[0]
                for k, r in KEYED.items():
                    if r.search(base):
                        nxt |= asks.get(k, set())
                if b.file == "<emitted>" and base == "String_keyHash":
                    nxt |= asks.get(self.form.by_name.get("String_eq"), set())
            # (A call that the text's own C may make, or that the body does: either.)
            if b.builds_text and any(TEXT.search(self.form.bodies[x].name) for x in bs):
                nxt |= states
            if b.copies and self.form.bodies[bs[0]].name.endswith("_clone") and STD.search(self.form.bodies[bs[0]].file):
                nxt |= states
            if not nxt:
                return n, name(bs[0]), sorted({name(a) for a in asks}) + ["its end"] * ends
            states = frozenset(nxt)
        ends, asks = self.step(states)
        return (len(calls), "its end", sorted({name(a) for a in asks})) if done and not ends else None


# ── A program ────────────────────────────────────────────────────────────────
FREES = re.compile(r"Arena_reset|Arena_destroy|run_cleanups")
MEMBERS = re.compile(r"\benum\b[^{;]*\{([^}]*)\}")


def activations(path, names, of):
    """(function, its bodies, the calls it made, did it return) of each activation of a run."""
    with open(path, "rb") as f:
        data = f.read()
    stacks, acts = collections.defaultdict(list), []
    n = struct.unpack_from("<Q", data)[0] if data else 0
    for v, t, _ in struct.iter_unpack("<QII", data[16:16 * min(n + 1, EVENTS)]):
        st = stacks[t]
        if v & 1:
            fn = names.get(v >> 1, "")
            bodies, act = of(fn), None
            if bodies:
                free = False
                for up, a in reversed(st):
                    if a is not None:
                        if not free:
                            a[2].append(bodies)
                        break
                    free = free or bool(FREES.search(up) or OPERATIONS.search(up) or up.endswith("__check_deep"))
                act = [fn, bodies, [], False]
                acts.append(act)
            st.append((fn, act))
        elif st:
            _, act = st.pop()
            if act is not None:
                act[3] = True
    if n + 1 >= EVENTS:
        for a in acts:
            a[3] = False
    return acts


def held(form, acts, count):
    """What each activation did that its form doesn't."""
    walk, bare, found, judged = Walk(form), None, collections.OrderedDict(), {}
    form.until = time.time() + VALUES_S
    for fn, bodies, calls, done in acts:
        count["activations"] += 1
        done, calls = done and len(calls) <= CALLS, tuple(calls[:CALLS])
        key = (bodies, calls, done)
        if key not in judged:
            judged[key] = None
            for t in bodies:
                try:
                    w = walk.holds(t, calls, done)
                except GiveUp:
                    count["held to a path alone"] += 1
                    bare = bare or Walk(form, values=False)
                    w = bare.holds(t, calls, done)
                judged[key] = w and (t, w)
                if w is None:
                    break
        if judged[key]:
            t, (n, ran, had) = judged[key]
            b = form.bodies[t]
            found.setdefault((b.name, ran, tuple(had)), "%s (%s): call %d of %d is %s, where its form has %s"
                             % (b.name, os.path.relpath(b.file, REPO) if b.file.startswith("/") else b.file, n + 1, len(calls), ran, ", ".join(had[:6]) or "nothing"))
    count["branches settled"] += walk.settled
    return list(found.values())


def compile_form(blitzc, src, out):
    p = subprocess.run(["tools/blzc.sh", blitzc, src, out], cwd=REPO, env=addr.clean_env(BLITZ_VIR="runs", BLITZ_ABLATE=addr.ABLATE),
                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=300)
    return p.stderr.decode("utf-8", "replace") if p.returncode == 0 and os.path.exists(out) else None


def functions(exe):
    """{address: name} of the functions in the symbol table of a 64-bit ELF file: the program's by the name that the
    form has (the C's is another: src/codegen_reach.blz)."""
    with open(exe, "rb") as f:
        e = f.read()
    at, size, n = struct.unpack_from("<Q", e, 40)[0], *struct.unpack_from("<HH", e, 58)
    # (name, type, flags, address, offset, size, link, info, align, entry size)
    sections, names = [struct.unpack_from("<IIQQQQIIQQ", e, at + i * size) for i in range(n)], {}
    for x in sections:
        if x[1] == 2:       # SHT_SYMTAB
            text = sections[x[6]][4]
            for i in range(0, x[5], 24):
                name, info, _, _, value, _ = struct.unpack_from("<IBBHQQ", e, x[4] + i)
                if info & 15 == 2:      # STT_FUNC
                    names[value] = e[text + name:e.index(b"\0", text + name)].decode().removeprefix("__blitz_own_")
    return names


def built(text, work):
    """The program of the C `text`, hooked, and the names of its functions."""
    hooks, exe = os.path.join(work, "hooks.o"), os.path.join(work, "%d.run" % os.getpid())
    if not os.path.exists(hooks):
        own = "%s.%d" % (hooks, os.getpid())
        subprocess.run(["gcc", "-O1", "-DEVENTS=%d" % EVENTS, "-x", "c", "-", "-c", "-o", own], input=HOOKS.encode(), check=True)  # cflags: not Blitz-emitted C
        os.replace(own, hooks)
    p = subprocess.run(GCC + ["-x", "c", "-", "-x", "none", hooks, "-o", exe, "-lm", "-lpthread"], cwd=REPO,
                       input=text.encode("utf-8", "surrogateescape"), stderr=subprocess.PIPE)
    if p.returncode != 0:
        return None, None
    return exe, functions(exe)


def ran(exe, cwd, work, stdin):
    out = os.path.join(work, "%d.events" % os.getpid())
    env = addr.clean_env(VIR_RUNS_OUT=out)
    try:
        subprocess.run([exe], cwd=cwd, env=env, input=stdin, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=RUN_S)
    except subprocess.TimeoutExpired:
        pass
    return out


class Program:
    """A program's form, its C, and what its runs did."""

    def __init__(self, blitzc, src, work, drawn=None):
        self.acts, c = None, os.path.join(work, "%d.c" % os.getpid())
        path = src
        if drawn is not None:
            path = os.path.join(work, "%d.blz" % os.getpid())
            with open(path, "w") as f:
                f.write(drawn)
        self.said = compile_form(blitzc, path, c)
        if self.said is None:
            return
        text = addr.read(c)
        os.unlink(c)
        stated = addr.form(self.said)
        if stated is None:
            raise addr.Fault("the form was not printed whole (BLITZ_VIR=runs)")
        bodies, bound = stated
        judge = addr.Judge(addr.gimple(text, work), bodies, bound, text)
        place = {id(b): i for i, b in enumerate(bodies)}
        self.members = {w.split("=")[0].strip() for m in MEMBERS.findall(text) for w in m.split(",")}
        self.bodiless, externs = [], set(EXTERN.findall(drawn or addr.read(os.path.join(REPO, path))))
        have = {b.name for b in bodies}
        for b in flows(self.said):
            if not b.whole:
                self.bodiless.append("%s: the lowering left out some of it" % b.name)
            for s in (s for ss, _ in b.blocks for s in ss):
                if s.kind != S_CALL or s.sub != C_DIRECT or s.text in have or s.text in externs or OPERATIONS.search(s.text):
                    continue
                fn = judge.u.fn(s.text)
                if fn is not None and fn.file == "<generated>":
                    self.bodiless.append("%s: called in %s, and the form has no body of it" % (s.text, b.name))
        exe, names = built(text, work)
        if exe is None:
            return
        of_fn, literals = {}, collections.defaultdict(list)
        for b in bodies:
            literals[b.base].append(b)

        def of(fn):
            if fn not in of_fn:
                # (The `main` of a file of tests is the harness's, at the line of the last one.)
                got = [b for b in judge.of(fn) if fn != "main" or b.name == "main"]
                # (A literal's C is at no line of its own: it is the last literal before its first statement, or the
                # one around that where both start on one line. The run is of either.)
                if addr.LITERAL.match(fn):
                    got += [b for g in got for b in literals[g.base.rpartition("$fn")[0]] if b.params == g.params and "$fn" in b.within]
                of_fn[fn] = tuple(dict.fromkeys(place[id(b)] for b in got))
            return of_fn[fn]
        self.acts = []
        for stdin in (b"", b"1\n2\n3\n"):
            out = ran(exe, os.path.dirname(os.path.join(REPO, path)), work, stdin)
            if os.path.exists(out):
                self.acts += activations(out, names, of)
                os.unlink(out)
        os.unlink(exe)

    def judged(self, count, change=None):
        bodies = flows(self.said)
        if change:
            change(bodies)
        return self.bodiless + held(Form(bodies, self.members), self.acts, count)


def programs_of_the_tree():
    """Those that do something when run: a `rejects` block is a program that no one runs."""
    fs = (os.path.relpath(f, REPO) for p in TREE for f in glob.glob(os.path.join(REPO, p)))
    return sorted(f for f in fs if "_rejects" not in f)


def program(job):
    src, drawn, blitzc, work = job
    count = collections.Counter()
    try:
        p = Program(blitzc, src, work, drawn)
        if p.acts is None:
            return src, "not built", count, []
        return src, "read", count, p.judged(count)
    except addr.Fault as e:
        return src, "read", count, ["%s: %s" % (src, e)]
    except Exception:
        import traceback
        return src, "read", count, ["%s: tools/vir_runs.py failed on it: %s" % (src, traceback.format_exc()[-1500:])]


# ── Drawn programs ───────────────────────────────────────────────────────────
class Draw:
    """A program each of whose conditions the form settles: every call that is a condition is handed its answer."""

    HEAD = """fn ev(s: string, b: bool) -> bool
    return b
end
fn say(s: string)
    return
end
fn num(n: i64)
    return
end
fn alt(s: string) -> i64
    return 1
end
fn res(s: string, b: bool) -> Result<i64>
    if b return Ok(1) end
    return Error(LookupError.NoMatch, "no")
end
"""

    def __init__(self, seed):
        self.r, self.n = random.Random(seed), 0

    def name(self):
        self.n += 1
        return "e%d" % self.n

    def yes(self):
        return self.r.choice(["true", "false"])

    def cond(self, d=0):
        k = self.r.random()
        if d > 2 or k < .4:
            return 'ev("%s", %s)' % (self.name(), self.yes())
        if k < .8:
            return "(%s %s %s)" % (self.cond(d + 1), "and" if k < .6 else "or", self.cond(d + 1))
        if k < .9:
            return "not " + self.cond(d + 1)
        return "%s == %s" % (self.cond(3), self.yes())

    def some(self, i, d, loop, res):
        return [l for _ in range(self.r.randint(1, 3)) for l in self.one(i, d, loop, res)]

    def one(self, i, d, loop, res):
        p, k = "    " * i, self.r.random()
        if d > 3 or k < .2:
            return [p + 'say("%s")' % self.name()]
        if k < .45:
            o = [p + "if " + self.cond()] + self.some(i + 1, d + 1, loop, res)
            if self.r.random() < .4:
                o += [p + "elif " + self.cond()] + self.some(i + 1, d + 1, loop, res)
            if self.r.random() < .5:
                o += [p + "else"] + self.some(i + 1, d + 1, loop, res)
            return o + [p + "end"]
        if k < .5:
            return [p + "loop"] + self.some(i + 1, d + 1, True, res) + [p + "    break", p + "end"]
        if k < .55:
            return [p + "for %s in 0 .. %d" % (self.name(), self.r.randint(0, 3))] + self.some(i + 1, d + 1, True, res) + [p + "end"]
        if k < .63:
            return [p + 'num(res("%s", %s) ?? alt("%s"))' % (self.name(), self.yes(), self.name())]
        if k < .71 and res:
            return [p + 'num(res("%s", %s)?)' % (self.name(), self.yes())]
        if k < .8:
            return [p + 'defer say("%s")' % self.name()]
        if k < .92:
            return [p + 'match res("%s", %s)' % (self.name(), self.yes()), p + '    case Ok(v) if %s => say("%s")' % (self.cond(2), self.name()),
                    p + '    case Ok(v) => say("%s")' % self.name(), p + '    case Error(e) => say("%s")' % self.name(), p + "end"]
        if loop:
            return [p + "if %s break end" % self.cond()]
        return [p + "if %s %s end" % (self.cond(), "return Ok(1)" if res else "return")]

    def text(self):
        f = "\n".join(self.some(1, 0, False, False) + self.some(1, 0, False, False))
        g = "\n".join(self.some(1, 0, False, True) + self.some(1, 0, False, True))
        return self.HEAD + "fn f()\n%s\nend\nfn g() -> Result<i64>\n%s\n    return Ok(2)\nend\nfn main()\n    f()\n    println(g().ok)\nend\n" % (f, g)


# ── The self-test ────────────────────────────────────────────────────────────
def self_test(blitzc, work):
    """What is wrong with the tool on its fixtures: "" for nothing; and what it was asked."""
    cut, turned, asked, n, met = 0, 0, 0, 0, set()
    for src in sorted(glob.glob(os.path.join(REPO, FIXTURES, "*.blz"))):
        src, n = os.path.relpath(src, REPO), n + 1
        p = Program(blitzc, src, work)
        if p.acts is None:
            return src + " does not compile, or gcc does not take its C", ""
        found, had = [], p.judged(collections.Counter())
        for x in had:
            row = next((k for k in KNOWN if re.fullmatch(k, x)), None)
            found += [x] if row is None else []
            met.add(row)
        if found:
            return "%s has a finding as it is:\n    %s" % (src, "\n    ".join(found)), ""
        ran_in = {t for a in p.acts for t in a[1]}
        for t, b in enumerate(flows(p.said)):
            if t not in ran_in or src != FAULTS or b.name != IN:
                continue
            for k, (_, end) in enumerate(b.blocks):
                if end.kind != T_SWITCH:
                    continue
                asked += 1

                def to(e):
                    def change(bodies):
                        bodies[t].blocks[k][1] = e
                    return change
                cut += any(p.judged(collections.Counter(), to(End(T_GOTO, x, -1, end.op))) != had for x in (end.yes, end.no))
                turned += p.judged(collections.Counter(), to(End(T_SWITCH, end.no, end.yes, end.op))) != had
        try:
            addr.judged("", p.said[:p.said.rfind("VIRADDR\tE")], work, unit=addr.Unit())
            return "a form cut short is read as whole", ""
        except addr.Fault:
            pass
    old = [k for k in KNOWN if k not in met]
    if old:
        return "no program of %s has this any more, so its row in KNOWN goes: %s" % (FIXTURES, "; ".join(old)), ""
    if not asked or cut < asked or turned < asked:
        return "of %d branches in %s, one side cut is missed for %d and the sides turned round for %d" % (asked, FAULTS, asked - cut, asked - turned), ""
    return "", "%d fixtures; for each of %d branches, one side cut and the sides turned round; and a form cut short" % (n, asked)


def main(argv):
    blitzc, jobs, files = os.path.join(REPO, "build/blitzc"), int(os.environ.get("BLITZ_TEST_JOBS") or 4), []
    seed, programs, drawn, every, beside, taken = SEED, PROGRAMS, DRAWN, False, False, ""
    while argv:
        a = argv.pop(0)
        if a in ("--blitzc", "--jobs", "--seed", "--programs", "--drawn", "--draw") and argv:
            v = argv.pop(0)
            if a == "--draw":
                print(Draw(int(v)).text(), end="")
                return 0
            if a == "--blitzc":
                blitzc = os.path.abspath(v)
            elif a == "--jobs":
                jobs = int(v)
            elif a == "--seed":
                seed = int(v)
            elif a == "--programs":
                programs = int(v)
            else:
                drawn = int(v)
        elif a == "--all":
            every = True
        elif a == "--changed":
            beside = True
        elif a.startswith("-"):
            sys.exit(__doc__)
        else:
            files.append(os.path.relpath(os.path.abspath(a), REPO))
    if not os.access(blitzc, os.X_OK):
        sys.exit("✗ vir_runs: no compiler at " + blitzc)
    t0, count, how, found = time.time(), collections.Counter(), collections.Counter(), collections.OrderedDict()
    with tempfile.TemporaryDirectory(prefix="blitz_vir_runs.") as work:
        bad, asked = self_test(blitzc, work)
        if bad:
            sys.exit("✗ vir_runs self-test: " + bad)
        print("✓ vir_runs self-test: %s (%d s)" % (asked, time.time() - t0))
        todo = [(f, None, blitzc, work) for f in files]
        if not files:
            tree = whole = programs_of_the_tree()
            if not every:
                tree = sorted(tree, key=lambda f: hashlib.sha256(("%d %s" % (seed, f)).encode()).hexdigest())[:programs]
                taken = "%d sampled of %d" % (len(tree), len(whole))
                if beside:
                    tree, taken = changed_here.beside(tree, whole)
            todo = [(f, None, blitzc, work) for f in tree]
            todo += [("--draw %d" % (seed * 100000 + i), Draw(seed * 100000 + i).text(), blitzc, work) for i in range(drawn)]
        with multiprocessing.get_context("fork").Pool(jobs) as pool:
            for src, was, n, f in pool.imap_unordered(program, todo):
                how[was] += 1
                count.update(n)
                for x in f:
                    if not any(re.fullmatch(k, x) for k in KNOWN):
                        found.setdefault(x, src)
    if not how["read"] or not count["activations"]:
        sys.exit("✗ vir_runs: %d programs read, %d activations: nothing was compared" % (how["read"], count["activations"]))
    if found:
        print("✗ vir_runs: %d activations did what the lowered form doesn't say:" % len(found))
        for x, src in list(found.items())[:60]:
            print("    %s   [%s]" % (x, src))
        if len(found) > 60:
            print("    … and %d more" % (len(found) - 60))
        print("  The program that runs is the C's: state in the form what it does (src/vir_lower.blz, src/vir_clo.blz,")
        print("  src/emitted_body.blz). Or the C runs what the program doesn't say: src/codegen*.blz.")
        return 1
    print("✓ vir_runs: %d programs%s (%d not built): %s (%d s)" % (how["read"], taken and " (" + taken + ")", how["not built"],
          ", ".join("%d %s" % (n, k) for k, n in sorted(count.items())), time.time() - t0))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
