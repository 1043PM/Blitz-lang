#!/usr/bin/env python3
"""
WHAT A RUN CARRIES IS JUDGED — a soundness fuzzer for L015 on bodies that may
run again (#612).

WHY. A loop body and a closure literal's body run again after they have run,
and are left by more ways than their end. What a run leaves in a binding is
what the next run starts with, and what follows the body holds what any run
left at any way out of it — a `continue`, a `break`, a closure's `return`, or
nothing, when it never ran. L015 joined those ways for its stale marks alone:
`a.reset()`, `println(s)`, `s = "x".concat(&a, "!")` in a loop compiled and
read freed memory, and so did a value taken before a `break` and read after
the loop, and a callee whose own loop handed a parameter on. tools/l015_grid.py
holds each of those ways as one written cell (its carry axis); this draws
programs that cross them — a carry inside a branch, a `break` out of an inner
loop of a closure, a pointer aimed at the caller by one run and written through
by the next — which nobody writes a cell for until one fails.

WHAT. Random programs over strings, two holders, a box that points at one, a
pointer to a holder and the caller's holder, with loops (`for`, a counted
`loop`), `break` / `continue` / `return`, branches, closures a callee calls
twice, once or never, and callees whose own loops carry what they are handed
into the caller's memory or their result. A value may also be computed in an
operand that a later operand of the same node outlives by freeing an arena — a
call's argument, a method's receiver, a struct literal's field, with the free
under a call or not (R101: a free made while an expression is being
evaluated reaches every value a sub-expression evaluated before it produced).
Values live in two arenas the cell
resets and destroys, in the caller's arena, or nowhere (a literal). The
fragment leaves out what L015 is known not to see for other reasons
(R91, "What neither walk sees": the address of a part, a keep through
a receiver, a pattern binding with the name of a binding in scope — closed
since, R95, and held by the grid's alias axis and their fixtures, not
drawn here), so a program here that reads freed memory is one L015 must reject.

THE ORACLE. Every program the compiler ACCEPTS is built with the lifetime
checks ablated (the family tools/l015_grid.py ablates), under ASan with
poisoned resets, and run on every input of its parameters in one process —
the count `n` from 0 to 3 and both flags each way. A run that reads freed
memory — an ASan report, or the runtime's stop at a stale string — is an
accepted use-after-free: it fails, with the program cut down to the lines
without which it no longer stops at the same read (tools/l015_alias_fuzz.py's
core). A program rejected with anything outside the lifetime family is a
generator defect, and fails too.

NON-VACUITY, on every run. The sample must hold a program the compiler accepts
(it ran, clean) and one it rejects whose ablated run does read freed memory
(the oracle fires, on a program of this generator). A sample with neither
decides nothing and fails. What the gate's sample catches was measured on the
compiler before the fix (master `dbc38d5d`): of its 160 programs, that
compiler accepts 81, and 6 of those read freed memory — the gate fails there
six times over. The compiler with the fix accepts 67, each clean on every
input. Over 19,000 programs of five seeds, master accepts 561 that read freed
memory and the fix none of the 7,235 it accepts; and ten of the eleven parts of
the rule, each taken out of the compiler on its own, fail a fixture, the grid's
carry axis or this sample — the eleventh no known program needs (R93).
Those numbers are of the generator before it drew the operand frees; drawing
them changed every program after the first draw of a value. On the sample it
draws now, the compiler before the operand-order rule accepts 53 programs and
the compiler with it 50, each clean on every input: the three it newly rejects
hand a stale value on and never read it. The gate's runs are built by gcc
and by clang (tools/asan_truth.py), and a run of either that reads freed
memory makes the program unsafe. gcc evaluates a call's arguments last first,
so a value an earlier operand makes in the arena a later one frees is made
after the free in its binary (R101, "Found on the way"): over 20,000 programs
of seeds 1–5 the compiler before accepts 7 that read freed memory when built
by clang, which evaluates them in Blitz's order, and 3 of those when built by
gcc.

USAGE
  tools/l015_carry_fuzz.py                       the gate's sample
  tools/l015_carry_fuzz.py --count N --seed S    another one
  tools/l015_carry_fuzz.py --size 6,14           longer bodies (default 3,9)
  tools/l015_carry_fuzz.py --keep DIR            keep every failing program there, with its core
"""
# own tree: every compile is l015_grid.py's, which names it.
import argparse
import concurrent.futures
import os
import random
import shutil
import subprocess
import sys
import tempfile
from collections import Counter

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import l015_grid  # noqa: E402
import l015_alias_fuzz as rf  # noqa: E402

GATE_COUNT = 160
GATE_SEED = 612
# The rejected programs among the first PROBE * 4 are run, in order, until one
# reads freed memory: the oracle fires on a program of this generator.
PROBE = 24

PRELUDE = '''struct Holder
    s: string
    r: string
end

struct Box
    p: *Holder
    t: string
end

fn seth(h: *Holder, v: string)
    h.s = v
end

fn setp(b: *Box, h: *Holder)
    b.p = h
end

fn geth(h: *Holder) -> string
    return h.s
end

fn keep_prev(dst: *Holder, v: string, n: i64)
    mut prev: string = "lit"
    for i in 0 .. n
        dst.s = prev
        prev = v
    end
end

fn prev_of(v: string, n: i64) -> string
    mut prev: string = "lit"
    mut got: string = "lit"
    for i in 0 .. n
        got = prev
        prev = v
    end
    return got
end

fn left_with(v: string, w: string, n: i64) -> string
    mut got: string = "lit"
    for i in 0 .. n
        got = v
        if i == 1
            break
        end
        got = w
    end
    return got
end

fn twice(f: fn() -> i64) -> i64
    return f() + f()
end

fn once(f: fn() -> i64) -> i64
    return f()
end

fn never(f: fn() -> i64) -> i64
    return 0
end

fn second(v: string, n: i64) -> string
    return v
end

fn String_pick(v: string, n: i64) -> string
    return v
end

fn first(h: Holder) -> string
    return h.s
end

fn idn(n: i64) -> i64
    return n
end

fn freeit(a: *Arena) -> i64
    a.reset()
    return 0
end
'''

HEAD = '''
fn cell(out: *Holder, keep: *Arena, n: i64, f1: bool, f2: bool)
    mut a = Arena.new(4096)
    defer a.destroy()
    mut a2 = Arena.new(4096)
    defer a2.destroy()
    mut s0: string = "s0"
    mut s1: string = "s1"
    mut s2: string = "s2"
    mut h0: Holder = Holder { s: "h0", r: "r0" }
    mut h1: Holder = Holder { s: "h1", r: "r1" }
    mut b0: Box = Box { p: &h0, t: "t0" }
    mut ph: *Holder = &h0
'''

# Every input of `cell` in one run: a fresh caller's holder for each, read
# after the cell returns; the caller's arena lives to the end of `main`.
TAIL = '''end

fn run1(k: *Arena, n: i64, f1: bool, f2: bool)
    mut h: Holder = Holder { s: "h", r: "r" }
    cell(&h, k, n, f1, f2)
    println(h.s)
    println(h.r)
end

fn main()
    mut k = Arena.new(4096)
    defer k.destroy()
    for n in 0 .. 4
        run1(&k, n, true, true)
        run1(&k, n, true, false)
        run1(&k, n, false, true)
        run1(&k, n, false, false)
    end
end
'''

PLACES = ["s0", "s1", "s2", "h0.s", "h0.r", "h1.s", "b0.t", "b0.p.s", "b0.p.r", "ph.s", "ph.r", "out.s", "out.r"]
HOLDERS = ["&h0", "&h1", "ph", "out", "b0.p"]


class Gen:
    def __init__(self, rng, size):
        self.r = rng
        self.size = size
        self.uid = 0

    def n(self):
        self.uid += 1
        return self.uid

    def place(self):
        return self.r.choice(PLACES)

    def value(self):
        k = self.r.randrange(19)
        if k < 5: return '"x".concat(&a, "!")'
        if k < 7: return '"y".concat(&a2, "!")'
        if k < 9: return '"lit"'
        if k < 10: return '"k".concat(keep, "!")'
        if k < 11: return f"geth({self.r.choice(HOLDERS)})"
        if k < 15: return self.place()
        return self.operand_free(k - 15)

    def operand_free(self, k):
        # A later operand frees an arena while an earlier one's value is
        # still to be used: a call's argument, a
        # receiver, a struct literal's field — the free under a call or not,
        # the earlier value in the arena it frees or in another.
        r = self.r
        inner = r.choice(['"x".concat(&a, "!")', '"y".concat(&a2, "!")', '"lit"', '"k".concat(keep, "!")',
                          f"geth({r.choice(HOLDERS)})", self.place(), self.place()])
        free = r.choice(["freeit(&a)", "freeit(&a)", "freeit(&a2)"])
        if r.randrange(3) == 0: free = f"idn({free})"
        if k == 0: return f"second({inner}, {free})"
        if k == 1: return f"{inner}.pick({free})"
        if k == 2: return f'first(Holder {{ s: {inner}, r: second("r", {free}) }})'
        return f"second(second({inner}, 0), {free})"

    def cond(self):
        return self.r.choice(["f1", "f2", "not f1", "not f2", "n > 1", "n == 0", "n > 0"])

    def stmt(self, ind, depth, in_loop, in_closure, top):
        r = self.r
        pad = "    " * ind
        k = r.randrange(100)
        if k < 26:
            return [f"{pad}{self.place()} = {self.value()}"]
        if k < 38:
            return [f"{pad}println({self.place()})"]
        if k < 47:
            return [f"{pad}a.reset()"]
        if k < 49:
            return [f"{pad}a2.reset()"]
        if k < 57:
            c = r.randrange(3)
            if c == 0: return [f"{pad}ph = {r.choice(['&h0', '&h1', 'out', 'b0.p'])}"]
            if c == 1: return [f"{pad}b0.p = {r.choice(['&h0', '&h1', 'ph', 'out'])}"]
            return [f"{pad}setp(&b0, {r.choice(['&h0', '&h1', 'ph', 'out'])})"]
        if k < 65:
            c = r.randrange(4)
            if c == 0: return [f"{pad}seth({r.choice(HOLDERS)}, {self.value()})"]
            if c == 1: return [f"{pad}keep_prev({r.choice(HOLDERS)}, {self.value()}, n)"]
            if c == 2: return [f"{pad}{self.place()} = prev_of({self.value()}, n)"]
            return [f"{pad}{self.place()} = left_with({self.value()}, {self.value()}, n)"]
        if k < 75 and depth < 2:
            out = [f"{pad}if {self.cond()}"]
            out += self.block(ind + 1, depth + 1, in_loop, in_closure, r.randrange(1, 4))
            if r.randrange(2):
                out.append(f"{pad}else")
                out += self.block(ind + 1, depth + 1, in_loop, in_closure, r.randrange(1, 3))
            out.append(f"{pad}end")
            return out
        if k < 87 and depth < 2:
            return self.loop(ind, depth, in_closure)
        if k < 91 and in_loop:
            return [f"{pad}if {self.cond()}", f"{pad}    {r.choice(['break', 'continue'])}", f"{pad}end"]
        if k < 94 and depth < 2 and not in_closure:
            # A closure its callee calls twice, once or never: its body is a
            # frame of its own, left by `return`.
            u = self.n()
            out = [f"{pad}const rv{u}: i64 = {r.choice(['twice', 'twice', 'once', 'never'])}(fn() -> i64"]
            out += self.block(ind + 1, depth + 1, False, True, r.randrange(1, 5))
            out += [f"{pad}    return 2", f"{pad}end)", f"{pad}println(rv{u})"]
            return out
        if k < 96 and in_closure:
            return [f"{pad}if {self.cond()}", f"{pad}    return 1", f"{pad}end"]
        if k < 97 and top:
            return [f"{pad}if {self.cond()}", f"{pad}    return", f"{pad}end"]
        return [f"{pad}{self.place()} = {self.value()}"]

    def loop(self, ind, depth, in_closure):
        r = self.r
        pad = "    " * ind
        if r.randrange(4):
            out = [f"{pad}for it{self.n()} in 0 .. n"]
        else:
            u = self.n()
            out = [f"{pad}mut ct{u}: i64 = 0", f"{pad}loop", f"{pad}    if ct{u} >= n", f"{pad}        break", f"{pad}    end",
                   f"{pad}    ct{u} = ct{u} + 1"]
        out += self.block(ind + 1, depth + 1, True, in_closure, r.randrange(1, 5))
        out.append(f"{pad}end")
        return out

    def block(self, ind, depth, in_loop, in_closure, count):
        out = []
        for _ in range(count):
            out += self.stmt(ind, depth, in_loop, in_closure, False)
        return out

    def program(self):
        r = self.r
        body = []
        looped = False
        for _ in range(r.randrange(self.size[0], self.size[1])):
            s = self.stmt(1, 0, False, False, True)
            looped = looped or any(line.lstrip().startswith(("for ", "loop", "const rv")) for line in s)
            body += s
        # Every program has a body that may run again.
        if not looped:
            body += self.loop(1, 0, False)
        # A read at the end makes most programs observable.
        body += [f"    println({self.place()})" for _ in range(r.randrange(0, 3))]
        return PRELUDE + HEAD + "\n".join(body) + "\n" + TAIL


def probe_one(args):
    """Does rejected program @i of the sample read freed memory when run with
    the lifetime checks ablated?"""
    i, seed, size = args
    d = tempfile.mkdtemp(prefix=f"l015cp{i}.")
    try:
        return bool(rf.reads_freed(d, Gen(random.Random(seed * 1000003 + i), size).program()))
    finally:
        shutil.rmtree(d, ignore_errors=True)


def one(args):
    i, seed, size, keep = args
    src = Gen(random.Random(seed * 1000003 + i), size).program()
    d = tempfile.mkdtemp(prefix=f"l015cf{i}.")
    try:
        with open(os.path.join(d, "main.blz"), "w") as fh:
            fh.write(src)
        rc, text, _ = rf.compile_with(d)
        codes = l015_grid.codes_of(text)
        if rc != 0 and (not codes or any(c not in l015_grid.FAMILY for c in codes)):
            return "other", i, text[:300].replace("\n", " ")
        if rc != 0:
            return "R", i, ""
        f = rf.reads_freed(d, src)
        if f is None:
            return "other", i, "its ablated build did not compile or its run did not end"
        if not f:
            return "A", i, "clean"
        if keep:
            dst = os.path.join(keep, f"accepted.{seed}.{i}")
            os.makedirs(dst, exist_ok=True)
            with open(os.path.join(dst, "main.blz"), "w") as fh:
                fh.write(src)
            core = rf.core_of(d, src)
            if core is not None:
                with open(os.path.join(dst, "core.blz"), "w") as fh:
                    fh.write(core)
        return "A", i, "reads freed memory"
    finally:
        shutil.rmtree(d, ignore_errors=True)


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
    ap.add_argument("--count", type=int, default=GATE_COUNT)
    ap.add_argument("--seed", type=int, default=GATE_SEED)
    ap.add_argument("--size", default="3,9")
    ap.add_argument("--jobs", type=int, default=None,
                    help="parallel workers; lowered to what memory holds (tools/fanout.sh)")
    ap.add_argument("--keep")
    a = ap.parse_args()
    a.jobs = fanout_jobs(a.jobs)
    size = tuple(int(x) for x in a.size.split(","))
    if a.keep:
        os.makedirs(a.keep, exist_ok=True)
    if not os.access(l015_grid.compiler(), os.X_OK):
        print("✗ l015 carry fuzz: no compiler at build/blitzc — run ./blitz.sh rebuild", file=sys.stderr)
        return 1
    tally, bad = Counter(), []
    rejected = 0
    jobs = []
    with concurrent.futures.ProcessPoolExecutor(max_workers=a.jobs) as ex:
        jobs = [(i, a.seed, size, a.keep) for i in range(a.count)]
        probes = []
        for verdict, i, note in ex.map(one, jobs, chunksize=4):
            tally[verdict] += 1
            if note:
                tally[verdict + ": " + note] += 1
            if verdict == "R" and i < PROBE * 4:
                probes.append(i)
            if verdict == "A" and note == "reads freed memory":
                bad.append(f"program {i} (seed {a.seed}): L015 accepts it, and its run reads freed memory")
            if verdict == "other":
                bad.append(f"program {i} (seed {a.seed}): not judged — {note}")
        # The oracle's own check: does one of the first programs the compiler
        # rejects read freed memory when run ablated, on a program of this
        # generator? The question is whether ANY does, so they are asked in
        # their order, a batch of `jobs` at a time, and the asking stops at
        # the first batch that holds one: the answer asking all of them gives.
        probes.sort()
        asked = 0
        for b in range(0, len(probes), a.jobs):
            batch = [(i, a.seed, size) for i in probes[b:b + a.jobs]]
            asked += len(batch)
            if any(ex.map(probe_one, batch)):
                tally["R: reads freed memory"] = 1
                break
    status = 0
    for b in bad:
        print("✗", b)
        status = 1
    if bad and not a.keep:
        print("  rerun with --keep DIR to save the programs and their cores")
    if tally["A: clean"] == 0:
        print("✗ l015 carry fuzz: the compiler accepted no program of the sample — it decides nothing")
        status = 1
    if tally["R: reads freed memory"] == 0:
        print("✗ l015 carry fuzz: no rejected program of the sample read freed memory when run — the oracle decides nothing")
        status = 1
    print(f"  l015 carry fuzz: {a.count} programs (seed {a.seed}); accepted {tally['A']} — clean on every input {tally['A: clean']}, "
          f"reading freed memory {tally['A: reads freed memory']}; rejected {tally['R']} — "
          + (f"one of the first {len(probes)} reads freed memory when run ({asked} run to find it)"
             if tally["R: reads freed memory"] else f"none of the first {len(probes)} reads freed memory when run"))
    if status == 0:
        print("✅ L015 accepted no program whose run reads memory a body's run left freed")
    return status


if __name__ == "__main__":
    sys.exit(main())
