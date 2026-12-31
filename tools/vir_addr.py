#!/usr/bin/env python3
"""tools/vir_addr.py — every address the emitted C takes, against the lowered form.

WHY. The verifiers read the lowered form (src/vir.blz, src/vir_lower.blz,
src/vir_clo.blz); the program that runs is the C that src/codegen*.blz emits by
another way. The lifetime model's proof assumes that the form states every address
the program takes, and that one the C takes by itself, of a temporary for a helper,
is dead when the statement ends. An address the C keeps and the form does not state
is memory the model never sees a pointer to: it would accept an unsafe program and
say nothing. This holds each program's C to its form.

THE C. gcc's own reading of it: the GIMPLE of the whole unit, macros expanded,
printed as operations (`-fdump-tree-gimple-raw-lineno`). There each address is an
operand by itself: `&x`, `&x.f`, `&p->f`, an array that decays, a compound literal's
(it is a named temporary), and an element's as a pointer moved (`v.data + n`). The
line of each is the emitted `#line`. A text match over the C would miss what a macro
of the runtime takes, and clang's tree of one small program, as JSON, is 149 MB where
this is half a megabyte. `-flto` ends the compile after GIMPLE: some 90 ms a program
with the runtime's header precompiled.

THE FORM. The bodies as the lifetime model is handed them, an instance each and the
closures converted: `BLITZ_VIR=addr` (src/vir_addr.blz) prints their address operands.

THE RULE, for each address the C of a program takes of a local, a parameter or a
temporary, or of a part of one, or of what a pointer in one leads to:
  - of the program's own variable: the form has an address operand of the same
    variable and the same part, on the same line. Where the C hands it to a function
    that the form has a body for, or calls by its C name, that operand is of a call of
    that function. Or nothing but the C's own reads follow it (a comparison, a
    dereference through a temporary), so that no call, store or variable has it.
  - of a temporary: so stated, as one temporary's, for each function it is handed to and
    as that operand of it; or it is dead with its statement: it is stored nowhere but in other
    temporaries, and no function it is handed to keeps it. Where the form calls that
    function there and states another place, a variable whose value the C copied, one
    that keeps it is a finding: the model follows a pointer to the variable, which lives
    on, and the program has one to the copy (#1724). That it is kept is read off the
    function's own C, the runtime's as the program's, through every call it makes
    (Unit.param), and not taken from a list of names.
  - of an element, which gcc writes `p + n`: the same, or the form has a sum with that p
    on the line: a pointer the program moves itself.
  - the arena the runtime makes for `main` or a test is the form's ambient local.
And no two bodies of a program's form have one name.
Anything else is a finding, and so is a function of the program with no body in the
form, a form cut short, and a unit gcc does not take.

THE LISTS. What the C can't answer for itself is listed with its reason: the C
library's functions (LIBC), the places where the runtime puts what it was handed and
takes it away again (STORES, HELD), and a few names of the emitted C. A function on no
list is a finding, and so is a listed name that lib/ no longer has.

WHERE A LINE DIFFERS. The C of an expression of several lines, a match's guard or a
contract is all at one line, and the form's nodes each at their own. So an address no
operand on its line states may be stated by one that no line of the C has asked for,
in the same body, of the same place and for the same callee; each answers for one line.

WHAT IT DOES NOT SEE.
  - Order, and which path an address is taken on: it compares sets, a line at a time.
    Two equal addresses on one line for one callee are one.
  - `&*p`, `&p[0]`: gcc reads them as p, so the C takes no address there. The same goes
    for the first member of what an element or a pointer leads to, read as the whole.
  - What becomes of an address once it is in the program's own variable: the form
    says where that goes, and the two are not compared there.
  - What a variable holds that is copied, freed or registered: only addresses are
    compared, not the calls that have none.
  - Whether a temporary is still alive where its address is read
    (tools/dangle_scan.sh), whether the form ends it where the C does, and the address gcc itself passes for a struct returned.
  - What an `@extern` binding's C does with what it is handed, a macro of its header too: that is as its marks say.
  - A build with other flags than a plain compile's (`--release`, `--trace`).
  - The compiler's source but by src/main.blz, which has all of it but a few tests.

PROVES IT CAN FIRE, on every run, with tools/vir_addr_selftest.blz: as it is it has
no finding; with any one of its form's address operands taken away it has one; and
so it has with an address kept by a line added to its C, with the address of a copy
in the place of a variable's, with a form cut short and with a C library function
taken off the list.

Usage: tools/vir_addr.py [--blitzc <bin>] [--sample <n>] [--jobs <n>] [<file.blz>...]
  With no file: every program of the corpus pass (tools/corpus_emit.sh, which compiles
  each with BLITZ_VIR=addr), and those only the lifetime rules reject, compiled here
  with the rules off. --sample <n>: one in n of them, src/main.blz left out, and every one that the
  branch changed (tools/changed_here.py); the last line says how many of each.
"""
# EVIDENCE(src-vir-addr): every address the emitted C takes, against the lowered form
import bisect
import collections
import functools
import hashlib
import multiprocessing
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

import changed_here

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FIXTURE = "tools/vir_addr_selftest.blz"
TITLES = "tools/vir_addr_titles.blz"
# The lifetime family: what these rules reject is a program all the same.
ABLATE = "L015,L018,L021,L001,L001-C,L004,L019,L020"
GCC = ["gcc", "-O0", "-w", "-fwrapv", "-ffp-contract=off", "-flto", "-fno-fat-lto-objects", "-I", "lib"]

# ── The lists ────────────────────────────────────────────────────────────────
# The C library's: it has no body here. What it does with a pointer it is handed:
# nothing past the call, or, in the second list, hand it back.
LIBC = {
    "reads or writes through it, and returns": """memcmp strlen memchr memmem snprintf fprintf printf fputs fwrite
        nanosleep clock_gettime __atomic_load_n __atomic_store_n __builtin_expect""",
    "locks, waits on or ends what it is handed, whose object the runtime owns": """pthread_mutex_lock
        pthread_mutex_unlock pthread_mutex_destroy pthread_cond_destroy pthread_cond_timedwait""",
    "takes a number: a size that was read off the object": "malloc mmap",
}
LIBC_BACK = {"copies through it and returns it": "memcpy memmove memset"}
# Where the runtime puts a pointer it was handed, and why no one reads it there once
# the call is over: (the function, what it stores in).
STORES = {
    ("__blitz_arena_run_cleanups", "__blitz_freeing"):
        "the list of the frees running on this thread, its record on the function's own frame: taken off before it returns",
}
# A runtime function that keeps the record it is handed, and what the record names,
# until another is handed the record or what the first returned: `closed` looks for that
# call on every way out.
HELD = {
    "__blitz_err_hold": "__blitz_err_release",
    "__blitz_grants_enter": "__blitz_grants_leave",
}
# A variable number of arguments, each printed.
PRINTS = {"__blitz_stopf"}
# The runtime's checked reads of a string's bytes, and which argument the string is.
BYTES_OF = {"__blitz_live_data": 0, "__blitz_live_data_if": 1}
# The arena the runtime makes for `main` and for a test, and the pointer to it that the
# emitted C hands on (src/codegen*.blz): the form's ambient local is that pointer.
AMBIENT = {"__blitz_main_arena": "__blitz_arena", "__a": "__blitz_arena"}
AMBIENT_PARAMS = {"__blitz_arena", "__blitz_ambient", "__blitz_cap___blitz_ambient"}
# The functions of std/ that the C of an f-string calls: the form has one operation.
FSTRING = {"StringBuilder_new", "StringBuilder_append", "StringBuilder_build", "String_fromInt"}
BUILDER = "__sb"


def libc_names(table):
    return {n for names in table.values() for n in names.split()}


LIBC_ENDS, LIBC_HANDS = libc_names(LIBC), libc_names(LIBC_BACK)


def libc_name(name):
    """`__atomic_load_8` is what gcc makes of `__atomic_load_n`."""
    return re.sub(r"^(__atomic_\w+)_\d+$", r"\1_n", name)


def check_lists():
    """The listed names lib/ and std/ no longer have."""
    lib = "".join(open(os.path.join(REPO, "lib", f), encoding="utf-8").read()
                  for f in sorted(os.listdir(os.path.join(REPO, "lib"))) if f.startswith("preamble"))
    std = open(os.path.join(REPO, "std/string.blz"), encoding="utf-8").read()
    want = LIBC_ENDS | LIBC_HANDS | set(HELD) | set(HELD.values()) | PRINTS | set(BYTES_OF)
    want |= {n for pair in STORES for n in pair}
    gone = [n for n in sorted(want) if not re.search(r"\b%s\b" % n, lib)]
    return gone + [n for n in sorted(FSTRING) if not re.search(r"\bfn %s\b" % n, std)]


# ── The C: gcc's GIMPLE ──────────────────────────────────────────────────────
LOC_LEAD = re.compile(r'^\[([^\[\]"]*):(\d+):\d+\] ')
LOC_ANY = re.compile(r'\[[^\[\]"]*:\d+:\d+\] ')
STR = re.compile(r'"(?:[^"\\]|\\.)*"')
HEAD = re.compile(r'^(?:[A-Za-z_].*[ *])?(\w+) \((.*)\)\n(?:\[([^\[\]"]*):(\d+):\d+\] )?gimple_bind <\n', re.M)
NAME = re.compile(r'[A-Za-z_]\w*(?:\.\d\w*)*')
DECL = re.compile(r'^\s*(.*[ *])([A-Za-z_]\w*(?:\.\d+)*)((?: ?\[[^\]]*\])*)(?: = .*)?;?$')
JUMPS = ("label", "goto", "cond", "switch")
COMPARES = {"eq_expr", "ne_expr", "lt_expr", "le_expr", "gt_expr", "ge_expr", "pointer_diff_expr",
            "truth_and_expr", "truth_or_expr", "truth_not_expr", "bit_not_expr", "ordered_expr", "unordered_expr"}


class Fn:
    """One function: its parameters, its variables (name -> is it static), its
    statements (file, line, operation, operands); per statement the `try`s it is
    inside, and per `try` the statements that run on every way out of it."""
    __slots__ = ("name", "params", "file", "line", "vars", "stmts", "within", "cleanups", "defs", "labels", "by_var")


def split_args(s):
    out, depth, at = [], 0, 0
    for i, c in enumerate(s):
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == "," and depth == 0:
            out.append(s[at:i].strip())
            at = i + 1
    out.append(s[at:].strip())
    return out


def param_names(text):
    names = []
    for p in split_args(text):
        if p not in ("void", "", "..."):
            found = NAME.findall(p)
            names.append(found[-1] if found else p)
    return names


def chunks(text):
    """name -> (its header's match, its text) of each function of a dump."""
    out = {}
    for part in text.split("\n>\n"):
        m = None
        for m in HEAD.finditer(part):
            break
        if m:
            out[m.group(1)] = (m, part)
    return out


def parse_fn(m, part):
    fn = Fn()
    fn.name, fn.params = m.group(1), param_names(m.group(2))
    fn.file, fn.line = m.group(3) or "", int(m.group(4) or 0)
    fn.vars = {p: False for p in fn.params}
    fn.stmts, fn.within, fn.cleanups = [], [], {}
    fn.defs = fn.labels = fn.by_var = None
    kinds, tries, n_try, members = [], [], 0, False
    for raw in part[m.end():].split("\n"):
        # (A struct with no name is printed whole where a variable is of it.)
        if members:
            if not raw.startswith("} "):
                continue
            members, raw = False, "  struct " + raw[2:]
        if raw == "{":
            members = True
            continue
        body = raw.strip()
        if not body:
            continue
        if body == ">":
            if kinds and kinds.pop() == "try":
                tries.pop()
            continue
        file, line = "", 0
        lead = LOC_LEAD.match(body)
        if lead:
            file, line = lead.group(1), int(lead.group(2))
            body = body[lead.end():]
            if not fn.file:
                fn.file, fn.line = file, line
        if not body.startswith(("gimple_", "EVAL <", "CLEANUP <", "CATCH <")):
            d = None if lead or not (body.endswith(";") or " = " in body) else DECL.match(STR.sub('"s"', body))
            if d and "<<<" not in body.split(" = ")[0]:
                still = body.startswith(("static ", "extern "))
                fn.vars[d.group(2)] = still and fn.vars.get(d.group(2), True)
            continue
        if body.startswith("gimple_try <"):
            n_try += 1
            kinds.append("try")
            tries.append([n_try, "EVAL"])
            continue
        if body.endswith("<"):
            kinds.append("")
            if tries and body in ("EVAL <", "CLEANUP <"):
                tries[-1][1] = body[:-2]
            continue
        i = body.find(" <")
        op = body[7:i]
        if op in ("predict", "nop"):
            continue
        end = body.rfind(">")
        if op in ("label", "goto"):
            fn.stmts.append(("", 0, op, (body[i + 3:end - 1],)))
            fn.within.append(())
            continue
        inner = LOC_ANY.sub("", STR.sub('"s"', body[i + 2:end]))
        if "CLOBBER" in inner:
            continue
        fn.stmts.append((file, line, op, split_args(inner)))
        fn.within.append(tuple(t[0] for t in tries if t[1] == "EVAL"))
        for t in tries:
            if t[1] == "CLEANUP":
                fn.cleanups.setdefault(t[0], []).append(len(fn.stmts) - 1)
    return fn


# A place: the variable it starts at (None: a constant), what it steps through ('*' a
# pointer, '.f' a member, '[]' an element, '?' bytes at an offset), and whether the
# operand is its address.
Place = collections.namedtuple("Place", "root path addr")
_places = {}


def place(s):
    r = _places.get(s, 0)
    if r == 0:
        if len(_places) > 200000:
            _places.clear()
        r = _places[s] = _place(s)
    return r


def closing(s, k, a, b):
    depth = 0
    for i in range(k, len(s)):
        depth += (s[i] == a) - (s[i] == b)
        if depth == 0:
            return i
    return len(s)


def _place(s):
    addr = s.startswith("&")
    if addr:
        s = s[1:]
    if not s or s.startswith('"'):
        return None
    stars = len(s) - len(s.lstrip("*"))
    s = s[stars:]
    path = []
    w = re.match(r"(VIEW_CONVERT_EXPR|REALPART_EXPR|IMAGPART_EXPR|BIT_FIELD_REF) ?<", s)
    if w:
        k = closing(s, w.end() - 1, "<", ">")
        inner, rest = s[w.end():k], s[k + 1:]
        if rest.startswith("("):
            k = closing(rest, 0, "(", ")")
            inner, rest = rest[1:k], rest[k + 1:]
        p = _place(split_args(inner)[0])
        if p is None:
            return None
        root, path, addr, s = p.root, list(p.path) + ["?"], addr or p.addr, rest
    elif s.startswith("MEM"):
        k = s.find("[")
        e = closing(s, k, "[", "]")
        inner, s = s[k + 1:e], s[e + 1:]
        while inner.startswith("("):
            inner = inner[closing(inner, 0, "(", ")") + 1:].strip()
        p = _place(inner.split(" + ")[0].strip())
        if p is None:
            return None
        root, path = p.root, list(p.path)
        if not p.addr:
            path.append("*")
        if " + " in inner:
            path.append("?")
    else:
        m = NAME.match(s)
        if m:
            root, s = m.group(0), s[m.end():]
        elif s.startswith("<retval>"):
            root, s = "<retval>", s[8:]
        else:
            return None
    while s:
        if s.startswith("->"):
            path.append("*")
            s = "." + s[2:]
        m = re.match(r"\.([A-Za-z_]\w*)", s)
        if m:
            path.append(m.group(0))
            s = s[m.end():]
        elif s.startswith("["):
            path.append("[]")
            s = s[closing(s, 0, "[", "]") + 1:]
        else:
            break
    return Place(root, tuple(path) + ("*",) * stars, addr)


def local(fn, name):
    """Is it a variable of the function's own frame, or a value gcc made?"""
    if name in fn.vars:
        return not fn.vars[name]
    return name == "<retval>" or re.match(r"^(_\d+|D\.\d+|.*\.\d+_\d+)$", name) is not None


def defs(fn):
    """variable -> the statements that write the whole of it."""
    if fn.defs is None:
        fn.defs = {}
        for k, st in enumerate(fn.stmts):
            if st[2] in ("assign", "call"):
                fn.defs.setdefault(st[3][1], []).append(k)
    return fn.defs


def after(fn, k, stop):
    """The statements a run may get to from statement k, not past one that `stop`
    is true of; and whether one may leave the function first."""
    if fn.labels is None:
        fn.labels = {st[3][0]: j for j, st in enumerate(fn.stmts) if st[2] == "label"}
    seen, todo, left = set(), [k + 1], False
    while todo:
        j = todo.pop()
        while j not in seen:
            if j >= len(fn.stmts):
                left = True
                break
            seen.add(j)
            op, args = fn.stmts[j][2], fn.stmts[j][3]
            if op == "return":
                left = True
                break
            if op not in JUMPS and stop(j):
                break
            if op == "goto":
                j = fn.labels[args[0]]
            elif op == "cond":
                todo.append(fn.labels[args[-2][1:-1]])
                j = fn.labels[args[-1][1:-1]]
            elif op == "switch":
                todo += fn.labels.values()
                break
            else:
                j += 1
    return seen, left


def closed(fn, k):
    """Is the call at statement k of a HELD function followed, on each way out of the
    function, by the one that lets the record go?"""
    args = fn.stmts[k][3]
    lets, rec = HELD[args[0]], {args[2], "&" + args[1]}
    for st in fn.stmts[k + 1:k + 3]:
        if st[2] == "assign" and st[3][2] == args[1]:
            rec.add("&" + st[3][1])

    def closes(j):
        op, a = fn.stmts[j][2:4]
        return op == "call" and a[0] == lets and a[2] in rec

    # (A statement whose way out runs it, too: `__attribute__((cleanup))`.)
    def stop(j):
        return closes(j) or any(closes(c) for t in fn.within[j] for c in fn.cleanups.get(t, ()))
    return stop(k) or not after(fn, k, stop)[1]


# ── What becomes of an address ───────────────────────────────────────────────
# Who has it: a variable, the member of it, whether it is reached only through a
# pointer there (`deep`), the statements that may read it there (None: any), and
# whether a function handed it back on the way.
Holder = collections.namedtuple("Holder", "var path deep where back")
# Where it goes: "call" (a function handed it), "with" (handed a struct it is in, or a
# pointer to where it is), "store", "return", "var" (the program's own variable),
# "odd" (nothing here can say).
Sink = collections.namedtuple("Sink", "kind what arg stmt")


class Unit:
    """The functions of one program's C, and what each does with what it is handed.
    `runtime`, a Unit of the runtime's functions alone, is shared by the programs with
    the same precompiled header, for its answers are the same in each."""

    def __init__(self, runtime=None):
        self.runtime, self.raw, self.parsed, self.params = runtime, {}, {}, {}
        self.asked = None

    def fn(self, name):
        f = self.parsed.get(name)
        if f is None and name in self.raw:
            f = self.parsed[name] = parse_fn(*self.raw.pop(name))
        if f is None and self.runtime is not None:
            f = self.runtime.fn(name)
        return f

    def param(self, name, i):
        """What function `name` does with the pointer it is handed as argument i: the
        sinks that outlive the call, each named by where it is, not by the calls to it."""
        if self.runtime is not None and self.fn(name) is not None and name not in self.parsed:
            return self.runtime.param(name, i)
        key = (name, i)
        if self.asked is not None:
            self.asked.add(key)
        elif key not in self.params:
            self.solve(key)
        return self.params.get(key, frozenset())

    def solve(self, key):
        """The answers `key` needs, functions that call each other among them: each asked
        again whenever one it read has grown, until none does."""
        todo, readers = [key], {}
        while todo:
            k = todo.pop()
            self.asked = set()
            r = self.one(*k)
            asked, self.asked = self.asked, None
            for q in asked:
                readers.setdefault(q, set()).add(k)
                if q not in self.params:
                    self.params[q] = frozenset()
                    todo.append(q)
            if r != self.params.get(k):
                self.params[k] = r
                todo.extend(readers.get(k, ()))

    def one(self, name, i):
        fn, r = self.fn(name), set()
        if fn is None:
            lib = libc_name(name)
            if lib in LIBC_HANDS:
                r.add(Sink("return", "", 0, 0))
            elif lib not in LIBC_ENDS and not name.startswith("."):   # (`.ADD_OVERFLOW`: gcc's own, on numbers)
                r.add(Sink("odd", name + ", which is on no list", 0, 0))
        elif i >= len(fn.params):
            if name not in PRINTS:
                r.add(Sink("odd", name + ", of a variable number of arguments", 0, 0))
        else:
            for s in self.follow(fn, [Holder(fn.params[i], (), False, None, False)]):
                if s.kind in ("call", "with"):
                    if s.what in HELD and closed(fn, s.stmt):
                        continue
                    r |= {t for t in self.param(s.what, s.arg) if t.kind != "return"}
                elif s.kind == "return":
                    r.add(Sink("return", "", 0, 0))
                elif s.kind != "store" or (name, s.what) not in STORES:
                    r.add(Sink(s.kind, name + ": " + s.what, 0, 0))
        return frozenset(r)

    def back(self, name, i):
        return any(s.kind == "return" for s in self.param(name, i))

    def kept(self, name, i):
        return sorted(s.kind + " " + s.what for s in self.param(name, i) if s.kind != "return")

    def unread(self, name, i, seen=()):
        """Does C function `name` do nothing with argument i but hand it on to one that
        does nothing with it?"""
        fn = self.fn(name)
        if fn is None or i >= len(fn.params) or (name, i) in seen:
            return False
        return all(s.kind == "call" and self.unread(s.what, s.arg, seen + ((name, i),))
                   for s in self.follow(fn, [Holder(fn.params[i], (), False, None, False)]))

    def follow(self, fn, holders, sinks=(), own=frozenset()):
        """The sinks of the address the holders have. `own`: the program's variables,
        where it is left to the form."""
        if fn.by_var is None:
            fn.by_var = {}
            for k, st in enumerate(fn.stmts):
                for v in {n for a in st[3] for n in self.names(a)}:
                    fn.by_var.setdefault(v, []).append(k)
        out, todo, done = set(sinks), list(holders), set()
        while todo:
            h = todo.pop()
            if h in done:
                continue
            done.add(h)
            if h.var in own:
                out.add(Sink("var", h.var, 0, 0))
                continue
            if len(done) > 2000:
                out.add(Sink("odd", "too many variables have it", 0, 0))
                break
            for k in fn.by_var.get(h.var, ()):
                if h.where is None or k in h.where:
                    self.step(fn, k, h, out, todo)
        return out

    @staticmethod
    def names(a):
        if a.startswith("{"):
            return NAME.findall(a)
        p = place(a)
        return () if p is None else (p.root,)

    @staticmethod
    def reads(a, h):
        """What operand `a` has of what holder h has: None, or (the member of it, deep)."""
        if a.startswith("{"):
            return ((), h.deep) if h.var in NAME.findall(a) else None
        p = place(a)
        if p is None or p.root != h.var:
            return None
        if "*" in p.path:
            # Through a pointer. Its address is one into the same object; a read is of
            # that object, which has the address only where the holder is deep.
            k = min(p.path.index("*"), len(h.path))
            if p.path[:k] != h.path[:k]:
                return None
            return ((), h.deep) if p.addr else ((), True) if h.deep else None
        n = min(len(p.path), len(h.path))
        if p.path[:n] != h.path[:n]:
            return None
        return ((), True) if p.addr else (h.path[n:], h.deep)

    def step(self, fn, k, h, out, todo):
        op, args = fn.stmts[k][2:4]
        if op in JUMPS or op == "assign" and args[0] in COMPARES:
            return
        ops = args[2:] if op in ("assign", "call") else args
        for i, a in enumerate(ops):
            r = self.reads(a, h)
            if r is None:
                continue
            if op == "assign":
                self.into(fn, k, args[1], r[0], r[1], h.back, out, todo)
            elif op == "call":
                self.call(fn, k, i, r[1], not r[0] and not r[1] and not h.back, h.back, out, todo)
            elif op == "return":
                out.add(Sink("return", "", 0, k))
            else:
                out.add(Sink("odd", "gimple_" + op, 0, k))

    def call(self, fn, k, i, deep, whole, back, out, todo):
        args = fn.stmts[k][3]
        out.add(Sink("call" if whole else "with", args[0], i, k))
        if args[1] != "NULL" and self.back(args[0], i):
            self.into(fn, k, args[1], (), deep, True, out, todo)

    def into(self, fn, k, lhs, member, deep, back, out, todo):
        """Statement k puts it in the place `lhs`."""
        p = place(lhs)
        if p is None:
            out.add(Sink("odd", lhs, 0, k))
        elif p.root == "<retval>":
            out.add(Sink("return", "", 0, k))
        elif "*" in p.path:
            to = self.points_to(fn, p.root, k) if p.path[0] == "*" and "*" not in p.path[1:] else None
            if to is None:
                out.add(Sink("store", re.sub(r"\b_\d+\b", "_", lhs), 0, k))
            else:
                todo.append(Holder(to.root, to.path + p.path[1:] + member, deep, None, back))
        elif not local(fn, p.root):
            out.add(Sink("store", lhs, 0, k))
        else:
            where = None
            if not p.path and len(defs(fn).get(p.root, ())) > 1:
                where = frozenset(after(fn, k, lambda j: j in defs(fn)[p.root])[0])
            todo.append(Holder(p.root, p.path + member, deep, where, back))

    @staticmethod
    def points_to(fn, var, at):
        """The place in the frame whose address `var` has at statement `at`: put there
        by the one assignment of it, or by the last with no jump between."""
        ks = defs(fn).get(var, ())
        k = ks[0] if len(ks) == 1 else None
        for j in range(at - 1, -1, -1):
            if k is not None or fn.stmts[j][2] in JUMPS:
                break
            if j in ks:
                k = j
        if k is None or fn.stmts[k][2] != "assign" or fn.stmts[k][3][0] != "addr_expr":
            return None
        p = place(fn.stmts[k][3][2])
        return p if p is not None and "*" not in p.path and local(fn, p.root) else None


# ── The form ─────────────────────────────────────────────────────────────────
L_RET, L_TEMP = 1, 4
# What the C holds the returned value in where an `ensure` reads it: the form's `ret`.
RESULT = "__blitz_result"
# An address operand (src/vir_addr.blz): its statement's line and callee, which of the
# callee's operands it is (-1: of a callee specialized by its closures, whose captures
# the C and the form hand on in different places), its local's kind and name, what is projected from it, and whether a temporary is all it is put in
# (one side of a `??`), for a later statement to hand on.
Row = collections.namedtuple("Row", "line callee arg kind local steps held")


class Body:
    # `of`: the declaration it is of, by its body's name; `base`: its own name before it was an instance; `within`: what
    # `base` has past `of`, `$fn1` or `$chain2`. Read from the print: a title holds any character, so no name is cut.
    __slots__ = ("name", "file", "line", "of", "base", "within", "params", "locals", "calls", "addrs", "moved", "defers")


def canonical(steps, emitted=False):
    """An element of a container and one of its buffer are one place. In a body that the compiler writes that is so of
    every container's buffer; one of std/'s own says which of them it means."""
    return re.sub(r"\.(data|slots|keys|values)\[\]" if emitted else r"\.data\[\]", "[]", steps)


def form(text):
    """The bodies a compile printed, and the names it binds to functions of C; None where it did not print them all."""
    bodies, bound, b, n, end = [], set(), None, 0, None
    of = {p[3]: p[8] for p in (l.split("\t") for l in text.split("\n") if l.startswith("VIRADDR\tB\t"))}
    for l in text.split("\n"):
        if not l.startswith("VIRADDR\t"):
            continue
        p = l.split("\t")
        if p[1] == "E":
            end = int(p[2])
            continue
        n += 1
        if p[1] == "B":
            b = Body()
            b.name, b.file, b.line, b.of, b.base = p[3], p[4], int(p[5]), p[8], p[9]
            b.within = b.base[len(b.of):]
            b.params, b.locals, b.calls, b.addrs, b.moved, b.defers = [], set(), set(), [], [], set()
            bodies.append(b)
        elif p[1] == "P":
            b.params = p[2:]
        elif p[1] == "L":
            b.locals = set(p[2:])
        elif p[1] == "C":
            b.calls = {(int(l), parted(of.get(g, g))[0]) for l, g in (c.split(":", 1) for c in p[2:])}
        elif p[1] == "A":
            b.addrs.append(Row(int(p[2]), of.get(p[4], p[4]), -1 if of.get(p[4], p[4]) != p[4] else int(p[5]), int(p[6]), p[7], canonical(p[8], b.file == "<emitted>"), not p[4] and p[9][:1] == "%" and not p[10]))
        elif p[1] == "M":
            b.moved.append((int(p[2]), p[4], canonical(p[5])))
        elif p[1] == "D":
            b.defers.add(int(p[2]))
        elif p[1] == "X":
            bound.add(p[2])
    return (bodies, bound) if end is not None and end == n else None


def parted(of):
    """`Vec_push<i64>`, the declaration that a body is of -> its name, its type arguments."""
    m = re.match(r"^([^<]+)<(.*)>", of)
    return (m.group(1), m.group(2)) if m else (of.split("<")[0], "")


# ── The two compared ─────────────────────────────────────────────────────────
FRAME = re.compile(r'^    "(\w+)\\t(.*)\\n"$', re.M)
# The C of a closure's literal, of one a fused chain runs, of a task's.
LITERAL = re.compile(r"__clo_|__iter_clo_|__blitz_spawn_body_lit")
TASK = "__blitz_spawn_body_lit"
# What the emitted C has at file scope (a top-level `const`, a table of its own).
UNIT_WIDE = re.compile(r"^(?:static |const )*[A-Za-z_][\w *]*?\b(\w+)(?:\[\w*\])* = ", re.M)
SHADOW = re.compile(r"^(.+)__s\d+$")
# What a match arm binds in its place (CodeGen_arm_in_place): the C holds the payload's
# address where the form holds a copy of the payload, `d__in` for `d`. Nothing in such an
# arm writes the payload by another name, so `*d__in` is `d`, and an address of a part of
# it is judged as one of `d`'s. The address itself is read through and never handed on.
IN_PLACE = re.compile(r"^(.+)__in$")
# A value gcc, or the compiler, holds for a moment, and what hands a value on.
VALUE = re.compile(r"^(_\d+|D\.\d+|__\w+|.*\.\d+_\d+)$")
READS = {"component_ref", "mem_ref", "array_ref", "var_decl", "parm_decl", "ssa_name", "nop_expr", "addr_expr",
         "pointer_plus_expr"}
# One address the C takes: the statement, the operand, the place, and its steps as the
# form writes them.
Taken = collections.namedtuple("Taken", "k i root steps")


class Judge:
    def __init__(self, unit, bodies, bound, text):
        self.u, self.bodies, self.externs = unit, bodies, bound
        at = text.rfind("__blitz_frames[")
        self.frames = dict(FRAME.findall(text[at:])) if at >= 0 else {}
        self.unit_wide = {"__func__", *UNIT_WIDE.findall(text)}
        self.at, self.of_fn, self.callees = {}, {}, set()
        for b in bodies:
            if b.line > 0 and b.file != "<emitted>" and not b.within:
                self.at.setdefault((self.path(b.file), b.line), []).append(b)
            self.callees |= {r.callee for r in b.addrs}
        self.literals = [b for b in bodies if re.search(r"\$fn\d+$", b.within)]
        self.bound, self.other = {}, {}       # an address not settled -> the operands of its callee there, of other places
        self.count, self.found = collections.Counter(), []

    @staticmethod
    @functools.lru_cache(maxsize=4096)
    def path(f):
        return os.path.realpath(os.path.join(REPO, f))

    def in_c(self, fn):
        """Is it written in C: the runtime's, or a library's the program is linked with? So is the function that stands
        for an `@extern` binding: it is one call of the C name with its own parameters (CodeGen_emit_extern_wrapper), and
        where the header defines that name as a macro, the macro's code is in it. The model reads neither: what C does
        with what it is handed is what the binding says (`@writes`, `@keeps`, `@frees`, `@from`). It stands on the binding's
        own line, so its name tells it: `__blitz_extern_`, a word for its kind, and a binding's name."""
        return re.sub("^__blitz_extern_[a-z]+_", "", fn.name) in self.externs or not (fn.file.endswith(".blz") or fn.file == "<generated>")

    def of(self, name):
        """The bodies of the form that C function `name` is made of; none for one in C, or
        one the compiler writes itself."""
        if name in self.of_fn:
            return self.of_fn[name]
        fn, got = self.u.fn(name), []
        if fn is not None and not self.in_c(fn):
            shown = self.frames.get(name, "")
            if fn.file != "<generated>":
                got = self.at.get((self.path(fn.file), fn.line), [])
                args = re.search(r"<(.*)>", shown)
                got = [b for b in got if parted(b.of)[1] == (args.group(1) if args else "")] or got
            if not got and LITERAL.match(name):
                got = self.literal(fn)
            if not got:
                if shown.startswith("the invariant of "):
                    shown = shown[17:] + "__check_invariants"
                got = [b for b in self.bodies if b.name in (name, shown)]
        self.of_fn[name] = got
        return got

    def literal(self, fn):
        """The bodies of the literal a C function is of: it is at no line of its own, so
        the last one written before its statements, of its parameters."""
        at = [(self.path(st[0]), st[1]) for st in fn.stmts if st[0].endswith(".blz")]
        if not at:
            return []
        ps = [SHADOW.sub(r"\1", p) for p in fn.params if not p.startswith("__blitz_")]
        first, files = min(l for _, l in at), {f for f, _ in at}
        got = [b for b in self.literals if b.line <= first and self.path(b.file) in files
               and ps[:len(b.params)] == b.params and set(ps) <= b.locals]
        last = max((b.line for b in got), default=0)
        return [b for b in got if b.line == last]

    def note(self, what, fn=None, line=0, why=""):
        self.count[what] += 1
        if fn is not None:
            self.found.append("%s:%d: in the C of %s: %s" % (re.sub(r"^\./", "", fn.file), line, self.frames.get(fn.name, fn.name), why))

    def judge(self):
        for name in list(self.u.raw) + list(self.u.parsed):
            fn = self.u.fn(name)
            if not self.in_c(fn):
                self.body(fn)

    def body(self, fn):
        forms = self.of(fn.name)
        # (The program of a `rejects` block is not this one: its function calls nothing of it.)
        if not forms and (fn.file.endswith(".blz") or LITERAL.match(fn.name)) \
                and (not self.frames.get(fn.name, "").startswith("test ") or any(s[2] == "call" and self.of(s[3][0]) for s in fn.stmts)):
            self.note("finding", fn, fn.line, "the form has no body for it")
        emitted = bool(forms) and forms[0].file == "<emitted>"
        names = set().union(*(b.locals for b in forms)) if forms else set()
        lines = sorted({s[1] for s in fn.stmts if s[1] and s[0] != "<generated>"})
        # Per line, the address operands of the form; what a `defer` runs is at its line,
        # wherever the C runs it.
        rows, late, moved = {}, [], set()
        for b in forms:
            for r in b.addrs:
                rows.setdefault(0 if emitted else r.line, []).append(r)
                if r.line in b.defers:
                    late.append(r)
            for l, var, steps in b.moved:
                k = bisect.bisect_left(lines, l)
                near = (0,) if emitted else (l,) if l in lines[k:k + 1] else lines[max(k - 1, 0):k + 1]
                moved |= {(at, "" if var.startswith("%") else var, steps) for at in near}
        # A task has what its literal captures by value; the form reads it, as any
        # closure's, through a parameter.
        held = set(fn.params) - set(forms[0].params) if forms and fn.name.startswith(TASK) else ()
        used, again = {}, []
        self.bound = {}       # a temporary of the form -> the C's that it states
        for t in self.taken(fn, names, moved, emitted):
            if t.root in held:
                t = t._replace(steps="*" + t.steps)
            st = fn.stmts[t.k]
            here = rows.get(0 if emitted else st[1], [])
            here = here + [r for r in late if st[2] == "call" and r.callee == st[3][0]]
            if not self.address(fn, forms, names, t, here, used, False):
                again.append(t)
        spare = [r for rs in rows.values() for r in rs if id(r) not in used]
        for t in again:
            line = fn.stmts[t.k][1]
            here = sorted((r for r in spare if used.get(id(r), line) == line), key=lambda r: abs(r.line - line))
            self.address(fn, forms, names, t, here, used, True)

    def taken(self, fn, names, moved, emitted):
        """Every address the function takes of a variable of its frame, or through one."""
        for k, (_, line, op, args) in enumerate(fn.stmts):
            if op not in ("assign", "call", "return"):
                continue
            for i, a in enumerate(args):
                # (`&x.f + n` takes the address of x.f, which the program's sum then moves.)
                element = op == "assign" and args[0] == "pointer_plus_expr" and i == 2 and not a.startswith("&")
                if not element and not a.startswith("&"):
                    continue
                p = place(a)
                if not element and (p is None or not local(fn, p.root)):
                    # A text, a static variable, or one of the emitted unit's own: for ever.
                    if not a.startswith('&"') and not (p and (fn.vars.get(p.root) or p.root in self.unit_wide)):
                        self.note("finding", fn, line, "%s: an address this does not read, or of a name it does not know" % a)
                    continue
                if p is None:
                    continue
                root, path = p.root, p.path
                if element or "*" in path:       # (else it is of the variable itself, a copy or not)
                    root, path = self.named(fn, root, path)
                if IN_PLACE.match(root) and path[:1] == ("*",):
                    root, path = IN_PLACE.sub(r"\1", root), path[1:]
                if root not in names and SHADOW.sub(r"\1", root) in names:
                    root = SHADOW.sub(r"\1", root)
                if element:
                    # `p + n` is an element of what p leads to, or the program's own sum.
                    known = root in names
                    whole = canonical(self.steps(path))
                    if (0 if emitted else line, root if known else "", whole if known else "") in moved:
                        self.note("moved by the program's own sum")
                        continue
                    path = (path[:-1] if path[-1:] == (".data",) else path) + ("[]",)
                steps = canonical(self.steps(path), emitted)
                yield Taken(k, i, root, steps)

    @staticmethod
    def steps(path):
        return re.sub(r"\.payload\.(\w+)", r"!\1", "".join(path))

    @staticmethod
    def named(fn, root, path):
        """The place from a variable that has a name: a value gcc made on the way (`_3`)
        is what its one assignment reads."""
        for _ in range(12):
            ks = defs(fn).get(root, ())
            if len(ks) != 1 or not VALUE.match(root):
                break
            op, args = fn.stmts[ks[0]][2:4]
            if op == "call" and args[0] in BYTES_OF and not path:
                q, add = place(args[2 + BYTES_OF[args[0]]]), (".data",)
            elif op == "assign" and args[0] in READS:
                q, add = place(args[2]), path
            else:
                break
            if q is None:
                break
            if op == "assign" and args[0] == "pointer_plus_expr":
                if path[:1] != ("*",):
                    break
                add = ("[]",) + path[1:]
            elif q.addr:
                if path[:1] != ("*",):
                    break
                add = path[1:]
            root, path = q.root, q.path + add
        return root, path

    def address(self, fn, forms, names, t, rows, used, last):
        """Judge one address by the operands `rows`. False: not settled by them."""
        _, line, op, args = fn.stmts[t.k]
        ours = t.root in names and not t.root.startswith("__")
        sinks, todo, into = set(), [], None
        if op == "call":
            self.u.call(fn, t.k, t.i - 2, False, True, False, sinks, todo)
        elif op == "return":
            sinks.add(Sink("return", "", 0, t.k))
        elif args[0] not in COMPARES:
            into = place(args[1])
            root = into.root if into else ""
            root = root if root in names else SHADOW.sub(r"\1", root)
            if IN_PLACE.match(root) and not into.path:
                self.note("an arm's binding, in its place")
                return True
            if root in names and "*" not in into.path:
                sinks.add(Sink("var", root, 0, t.k))
            else:
                self.u.into(fn, t.k, args[1], (), False, False, sinks, todo)
        sinks = self.u.follow(fn, todo, sinks, names | {v for v in defs(fn) if IN_PLACE.match(v)})
        # (By way of the scrutinee's own, `__blitz_scrut_0_at`.)
        if any(s.kind == "var" and IN_PLACE.match(s.what) for s in sinks):
            sinks = {s for s in sinks if not (s.kind == "var" and IN_PLACE.match(s.what))}
            if not sinks:
                self.note("an arm's binding, in its place")
                return True
        # Whom the C hands it to that the form calls by name, and as which operand.
        want, slots = set(), set()
        for s in sinks:
            if s.kind == "call":
                called = {parted(b.of)[0] for b in self.of(s.what)} or ({s.what} & self.callees)
                want |= called
                slots |= {(g, s.arg) for g in called}
        # (The returned value, where the program's own code is handed it.)
        result = t.root == RESULT and bool(want)
        ours = ours or result
        # A temporary's is stated of a temporary: which one, the names can't say.
        near = [r for r in rows if ((r.kind == L_RET if result else r.local == t.root) and self.same(r.steps, t.steps)
                                    or not ours and r.kind == L_TEMP and r.steps == t.steps)]
        # Of each function it is handed to, as that operand; a temporary's, all of one
        # temporary of the form, which no other of the C has.
        good = [r for r in near if not want or r.held or r.callee == "~fstring" and want <= FSTRING]
        if not good:
            for local in [None] if ours else sorted({r.local for r in near}):
                if local is not None and self.bound.get(local, t.root) != t.root:
                    continue
                told = [self.telling(near, local, s) for s in slots]
                # (A pointer of the C's own to it, `p = &o`, is what gcc makes of `&p->c`
                # where c is the first member: an owner's check and its part's have one.)
                if ours and op == "assign" and any(told) and not all(told):
                    part = [r for r in rows if r.local == t.root and self.member(r.steps, t.steps)]
                    told = [rs or self.telling(part, None, s) for rs, s in zip(told, slots)]
                if all(told):
                    good = [r for rs in told for r in (rs[:1] if last else rs)]
                    self.bound.setdefault(local, t.root)
                    break
        if good:
            for r in good if want or not last else good[:1]:
                used[id(r)] = line
            self.note("stated")
            return True
        if into is not None and AMBIENT.get(t.root) == into.root and "ambient" in names:
            self.note("the ambient arena")
            return True
        if op == "call" and self.of(args[0]) and self.u.fn(args[0]).params[t.i - 2:][:1] and self.u.fn(args[0]).params[t.i - 2] in AMBIENT_PARAMS:
            if not ours and any("ambient" in b.locals for b in self.of(args[0])) or self.u.unread(args[0], t.i - 2):
                self.note("the ambient arena")
                return True
        if ours:
            if not sinks:
                self.note("read by the C alone")
                return True
            # A function the compiler writes (a composition's event) is no call of the
            # form's: what it hands on is.
            if all(s.kind == "call" and not self.of(s.what) and self.u.fn(s.what) and not self.in_c(self.u.fn(s.what))
                   and not self.u.kept(s.what, s.arg) for s in sinks) \
                    and any(r.local == t.root and r.steps.startswith(t.steps) for r in rows):
                self.note("handed on by the compiler's own")
                return True
            bad = {{"call": "handed to ", "with": "handed on in a struct to ", "store": "stored in ", "var": "put in ",
                    "return": "returned", "odd": "lost at "}[s.kind] + self.frames.get(s.what, s.what) for s in sinks}
        else:
            # (A temporary the program's own call is handed: a receiver with no place.)
            line_of = 0 if forms and forms[0].file == "<emitted>" else line
            bad = {"handed to %s, which the form calls there without it" % g for b in forms for l, g in b.calls
                   if g in want and (l == line_of or not line_of) and t.root not in AMBIENT
                   and not (line_of and g in FSTRING and t.root == BUILDER)}
            # The form has that call, of another place than this temporary (a variable
            # whose value the C copied): the same to a callee that does not keep it.
            others = [r for r in rows if r.callee and parted(r.callee)[0] in want and t.root not in AMBIENT and t.root != BUILDER]
            if others:
                bad = set()
            for s in sinks:
                if s.kind not in ("call", "with"):
                    bad.add(s.kind + " " + s.what)
                elif not (s.what in HELD and closed(fn, s.stmt)):
                    bad |= {"handed to %s, which keeps it: %s" % (s.what, x) for x in self.u.kept(s.what, s.arg)}
        if not bad and not ours and others:
            for r in others[:1] if last else others:
                used[id(r)] = line
            self.note("a copy its callee does not keep")
            return True
        if not bad:
            self.note("dead with its statement")
            return True
        if not last:
            self.other[t] = [] if ours else others
            return False
        others = [] if ours else self.other[t]
        why = "stated on that line for another callee only" if near else "stated nowhere in the form"
        if others:
            why = "a temporary, where the form states &%s%s" % (others[0].local, others[0].steps)
        self.note("finding", fn, line, "&%s%s, %s: %s" % (t.root, t.steps, why, "; ".join(sorted(bad))[:500]))
        return True

    @staticmethod
    def telling(rows, local, slot):
        """The rows that state operand `slot` = (callee, which), of `local` where one is named."""
        return [r for r in rows if local in (None, r.local) and
                ((parted(r.callee)[0], r.arg) == slot or r.arg < 0 and parted(r.callee)[0] == slot[0])]

    @staticmethod
    def member(stated, taken):
        """Is the place stated a member, at any depth, of the one taken?"""
        return stated.startswith(taken) and re.match(r"^(\.\w+)+$", stated[len(taken):]) is not None

    @staticmethod
    def same(stated, taken):
        """gcc writes the first member of what an element or a pointer leads to as the whole."""
        return stated == taken or taken[-1:] in ("]", "*") and Judge.member(stated, taken)


# ── One program ──────────────────────────────────────────────────────────────
def clean_env(**more):
    env = {k: v for k, v in os.environ.items() if not k.startswith("BLITZ_")}
    env.update(BLITZ_HOME=REPO, **more)
    return env


def compile_program(blitzc, src, out):
    """Its C at `out`, the lifetime rules off, and the form's addresses; None: rejected."""
    cmd = ["tools/blzc.sh", blitzc, src, out]
    p = subprocess.run(cmd, cwd=REPO, env=clean_env(BLITZ_VIR="addr", BLITZ_ABLATE=ABLATE), stdin=subprocess.DEVNULL,
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=300)
    return p.stderr.decode("utf-8", "replace") if p.returncode == 0 and os.path.exists(out) else None


class Fault(Exception):
    pass


class Refused(Exception):
    """The C compiler told the program one of Blitz's own codes, and nothing else."""


def refused(said):
    """Does each error of the C compiler's `said` answer a check of codegen's, which carries a code (an
    assertion's text, E_EXTERN_MACRO, or a type's name, E_EXTERN_SIGNATURE)? Such a program is refused, as one that the Blitz
    compiler refuses is."""
    errors = [l for l in said.split("\n") if re.search(r"(^|[: ])error:", l)]
    return bool(errors) and all(re.search(r'error: (static assertion failed: "[EL]_?[A-Z0-9_]+: |.*\bE_EXTERN_SIGNATURE__)', l) for l in errors)


HEADERS = {}     # a unit's text up to the runtime's header -> (its precompiled copy, the runtime's functions)


def gimple(text, work):
    """The Unit of the emitted C `text`."""
    m = re.search(r"^#include <preamble\.h>\n", text, re.M)
    if not m:
        raise Fault("its C has no `#include <preamble.h>`")
    head, rest = text[:m.end()], text[m.end():]
    if head not in HEADERS:
        h = os.path.join(work, "%d_%s.h" % (os.getpid(), hashlib.sha1(head.encode()).hexdigest()[:12]))
        with open(h, "w", encoding="utf-8") as f:
            f.write(head)
        subprocess.run(GCC + ["-x", "c-header", h, "-o", h + ".gch"], cwd=REPO, check=True)
        HEADERS[head] = (h, Unit())
    h, runtime = HEADERS[head]
    dump = os.path.join(work, "%d.gimple" % os.getpid())
    p = subprocess.run(GCC + ["-include", h, "-S", "-o", os.devnull, "-fdump-tree-gimple-raw-lineno=" + dump, "-x", "c", "-"],
                       input=rest.encode("utf-8", "surrogateescape"), cwd=REPO, stderr=subprocess.PIPE)
    if p.returncode != 0:
        told = p.stderr.decode("utf-8", "replace")
        raise Refused() if refused(told) else Fault("gcc: " + told[:400])
    with open(dump, encoding="utf-8", errors="replace") as f:
        # (A function of the program's by the name that the form and the frame table have: src/codegen_reach.blz.)
        dumped = f.read().replace("__blitz_own_", "")
    os.unlink(dump)
    unit = Unit(runtime)
    for name, (m, part) in chunks(dumped).items():
        if "/preamble" in "/" + (m.group(3) or ""):
            if name not in runtime.parsed:
                runtime.raw.setdefault(name, (m, part))
        else:
            unit.raw[name] = (m, part)
    return unit


def judged(text, said, work, unit=None):
    """The Judge of the C `text` by the form the compiler `said`."""
    stated = form(said)
    if stated is None:
        raise Fault("the form was not printed whole (BLITZ_VIR=addr)")
    j = Judge(unit or gimple(text, work), *stated, text)
    j.judge()
    j.found += twins(stated[0])
    return j


def twins(bodies):
    """The names that two bodies have. An instance made for closures is called by its name alone; two files may each have
    a test of one name (tools/instance_names.py: what the names are)."""
    n = collections.Counter(b.name if b.name != b.base or "$chain" in b.within else (b.name, b.file) for b in bodies)
    return ["%d bodies of the form are named %s" % (k, x) for x, k in n.items() if k > 1]


def read(path):
    with open(path, encoding="utf-8", errors="surrogateescape") as f:
        return f.read()


def program(job):
    src, c, err, blitzc, work = job
    try:
        if c is None:
            c = os.path.join(work, "%d.c" % os.getpid())
            said = compile_program(blitzc, src, c)
            if said is None:
                return src, "rejected", {}, []
        else:
            said = read(err)
        j = judged(read(c), said, work)
        return src, "read", j.count, j.found
    except Refused:
        return src, "rejected", {}, []
    except Fault as e:
        return src, "read", {"finding": 1}, ["%s: %s" % (src, e)]
    except Exception:
        import traceback
        return src, "read", {"finding": 1}, ["%s: tools/vir_addr.py failed on it: %s" % (src, traceback.format_exc()[-1500:])]


# ── The self-test ────────────────────────────────────────────────────────────
def missed(blitzc, src, work, least):
    """Of fixture `src`: its C, its form, what was read of the C, how many address operands its own bodies have, and what is
    wrong: a finding as it is, or one that is not missed when it is taken away. One form that states it twice, on two ways
    out, loses both."""
    out = os.path.join(work, "selftest.c")
    said = compile_program(blitzc, src, out)
    if said is None:
        return None, None, None, 0, src + " does not compile"
    text = read(out)
    clean = judged(text, said, work)
    if clean.found:
        return text, said, clean, 0, src + " has a finding as it is:\n    " + "\n    ".join(clean.found)
    lines, own, rows = said.split("\n"), False, collections.OrderedDict()
    base = {p[3]: p[9] for p in (l.split("\t") for l in lines if l.startswith("VIRADDR\tB\t"))}
    for n, l in enumerate(lines):
        p = l.split("\t")
        if l.startswith("VIRADDR\tB\t"):
            own, body = p[4].endswith(src) or p[4] == "<emitted>", parted(p[8]) + (p[9],)
            own = own and not p[3].startswith("__")      # (a key's helper: no C function is made of it)
        elif l.startswith("VIRADDR\tA\t") and own:
            rows.setdefault((body, p[2], base.get(p[4], p[4])) + tuple(p[7:9]), []).append(n)
    blind = []
    for key, ns in rows.items():
        cut = [l for n, l in enumerate(lines) if n not in ns]
        cut = [re.sub(r"^(VIRADDR\tE\t)(\d+)", lambda m: m.group(1) + str(int(m.group(2)) - len(ns)), l) for l in cut]
        if not judged(text, "\n".join(cut), work, clean.u).found:
            blind.append("%s line %s: &%s%s for %r" % (key[0][2], key[1], key[3], key[4], key[2]))
    if blind or len(rows) < least:
        return text, said, clean, len(rows), "of the %d address operands of %s, one taken away is not missed:\n    %s" % (len(rows), src, "\n    ".join(blind))
    return text, said, clean, len(rows), ""


def self_test(blitzc, work):
    """What is wrong with the tool on its fixtures: "" for nothing; and what it was asked."""
    *_, titled, bad = missed(blitzc, TITLES, work, 7)
    if bad:
        return bad, ""
    text, said, clean, rows, bad = missed(blitzc, FIXTURE, work, 25)
    if bad:
        return bad, ""
    lines = said.split("\n")
    # A body under another's name.
    names = [n for n, l in enumerate(lines) if l.startswith("VIRADDR\tB\t")]
    twin = lines[names[1]].split("\t")
    of = lines[names[0]].split("\t")
    twin[3:5], twin[8:] = of[3:5], of[8:]
    if not any(x.startswith("2 bodies") for x in judged(text, "\n".join(lines[:names[1]] + ["\t".join(twin)] + lines[names[1] + 1:]), work, clean.u).found):
        return "two bodies of one name are not found", ""
    # A copy of the variable whose address the form states, handed in its place to the
    # program's own code: found where that keeps it, and the key of a map as an operand
    # of an assertion.
    for was, now in ((r"Kept\* __blitz_al = &(\w+); ", r"Kept __c = \1; Kept* __blitz_al = &__c; "),
                     (r"Kept\* __bk = &(\w+); ", r"Kept __c = \1; Kept* __bk = &__c; ")):
        swapped, n = re.subn(was, now, text)
        if not n:
            return "the fixture's C hands no address of a place as `%s`" % was, ""
        if not any("a temporary, where the form states &" in x for x in judged(swapped, said, work).found):
            return "the address of a copy, where the form states the variable's, is not found: " + now, ""
    # An address the C keeps by itself, of a variable and of a temporary.
    mark = "    println(marker);\n"
    for line in ("{ static void* kept; kept = &marker; }", "{ i64 __t = 1; static i64* kept; kept = &__t; }",
                 "{ extern void lcm_keep(void*); i64 __t = 1; lcm_keep(&__t); }",
                 "{ struct { i64* p; } __s; __s.p = &marker; memcpy(__blitz_arena->memory, &__s, sizeof __s); }"):
        if text.count(mark) != 1:
            return "the fixture's C has no line `println(marker);`", ""
        if not judged(text.replace(mark, line + "\n" + mark), said, work).found:
            return "an address kept by a line of the C is not found: " + line, ""
    try:
        judged(text, said[:said.rfind("VIRADDR\tE")], work)
        return "a form cut short is read as whole", ""
    except Fault:
        pass
    # An assertion with a code refuses the program; one without, or with another error beside it, is a finding.
    coded = '_Static_assert(0, "E_EXTERN_MACRO: said");\n'
    for line, want in ((coded, Refused), ('_Static_assert(0, "said");\n', Fault), (coded + "int x = nothing;\n", Fault)):
        try:
            judged(text + line, said, work)
            return "C that the C compiler refuses is read: " + line, ""
        except (Refused, Fault) as e:
            if type(e) is not want:
                return "C that ends with `%s` is taken for %s" % (line.strip(), type(e).__name__), ""
    LIBC_HANDS.discard("memcpy")
    HEADERS.clear()
    try:
        if not judged(text.replace(mark, "{ i64 __t; memcpy(&__t, &marker, 8); }\n" + mark), said, work).found:
            return "a function on no list is taken for one that keeps nothing", ""
    finally:
        LIBC_HANDS.add("memcpy")
        HEADERS.clear()
    return "", "each of the fixtures' %d address operands is missed when it is gone (%d in tests of odd titles), and 4 kept addresses, a copy handed in place of a variable (an assertion's operand, a map's key), a form cut short and a function on no list are found" % (rows + titled, titled)


def corpus(blitzc, work, sample):
    """The jobs of every program: (its path, its C and its compile's stderr, or None for
    one to compile here); the folder to remove; and what a sample took."""
    out = subprocess.run(["tools/corpus_emit.sh", "--for", blitzc], cwd=REPO, stdout=subprocess.PIPE, text=True)
    if out.returncode != 0:
        sys.exit("✗ vir_addr: no corpus pass (tools/corpus_emit.sh --for)")
    made = out.stdout.strip()
    jobs = []
    for l in read(os.path.join(made, "index.tsv")).split("\n"):
        if not l:
            continue
        key, rc, src = l.split("\t")
        src = re.sub(r"^\./", "", src)
        if src.startswith("src/") and src != "src/main.blz":
            continue
        base = os.path.join(made, "u", key)
        jobs.append((src, base + ".c", base + ".err") if rc == "0" else (src, None, None))
    taken = ""
    if sample > 1:
        by = {j[0]: j for j in jobs if j[0] != "src/main.blz"}
        names, taken = changed_here.beside([f for f in by if int(hashlib.sha1(f.encode()).hexdigest(), 16) % sample == 0], list(by))
        jobs = [by[f] for f in names]
    # The largest first: it is the one the others are done beside.
    jobs.sort(key=lambda j: j[0] != "src/main.blz")
    return [(s, c, e, blitzc, work) for s, c, e in jobs], None if made == os.environ.get("BLITZ_CORPUS_EMIT") else made, taken


def main(argv):
    blitzc, sample, jobs, files = os.path.join(REPO, "build/blitzc"), 1, int(os.environ.get("BLITZ_TEST_JOBS") or 4), []
    while argv:
        a = argv.pop(0)
        if a in ("--blitzc", "--sample", "--jobs") and argv:
            v = argv.pop(0)
            if a == "--blitzc":
                blitzc = os.path.abspath(v)
            elif a == "--sample":
                sample = int(v)
            else:
                jobs = int(v)
        elif a.startswith("-"):
            sys.exit(__doc__)
        else:
            files.append(os.path.relpath(os.path.abspath(a), REPO))
    if not os.access(blitzc, os.X_OK):
        sys.exit("✗ vir_addr: no compiler at " + blitzc)
    t0 = time.time()
    gone = check_lists()
    if gone:
        sys.exit("✗ vir_addr: listed here, and lib/ (or std/string.blz) has it no more: " + ", ".join(gone))
    count, how, found, made = collections.Counter(), collections.Counter(), collections.OrderedDict(), None
    taken = ""
    with tempfile.TemporaryDirectory(prefix="blitz_vir_addr.") as work:
        bad, asked = self_test(blitzc, work)
        if bad:
            sys.exit("✗ vir_addr self-test: " + bad)
        print("✓ vir_addr self-test: " + asked)
        try:
            if files:
                todo = [(f, None, None, blitzc, work) for f in files]
            else:
                todo, made, taken = corpus(blitzc, work, sample)
            with multiprocessing.Pool(jobs) as pool:
                for src, was, n, f in pool.imap_unordered(program, todo, 1 if files else 4):
                    how[was] += 1
                    count.update(n)
                    for x in f:
                        found.setdefault(x, src)      # (one of std/ is in every program)
        finally:
            if made:
                shutil.rmtree(made, ignore_errors=True)
    if not how["read"] or not count["stated"]:
        sys.exit("✗ vir_addr: %d programs read, %d addresses stated: nothing was compared" % (how["read"], count["stated"]))
    total = sum(count.values())
    said = ", ".join("%d %s" % (n, k) for k, n in sorted(count.items()) if k != "finding")
    if found:
        print("✗ vir_addr: %d addresses that the emitted C takes and the lowered form does not state:" % len(found))
        for x, src in list(found.items())[:60]:
            print("    %s   [%s]" % (x, src))
        if len(found) > 60:
            print("    … and %d more" % (len(found) - 60))
        print("  Either the lowering (src/vir_lower.blz) leaves the address out: state it. Or the C holds it past its")
        print("  statement by itself: src/codegen*.blz. Or a name is new: a list of tools/vir_addr.py, with its reason.")
        return 1
    print("✓ vir_addr: %d programs%s, %d addresses the emitted C takes: %s (%d s)" % (how["read"], taken and " (" + taken + ")", total, said, time.time() - t0))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
