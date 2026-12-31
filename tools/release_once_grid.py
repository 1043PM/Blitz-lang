#!/usr/bin/env python3
"""The grid of a release obligation discharged twice: every pair of ways a function
gives up a release-marked handle, on every kind of path that runs both.

    tools/release_once_grid.py <blitzc> [--jobs N] [--only TEXT] [--keep DIR] [--list] [--truth]
    tools/release_once_grid.py --self-test

L016 asks two things of a binding that takes a release-marked handle: that its
function gives the handle up — releases it, or hands it on — and that no path
does so twice. A handle is a value a program copies freely, so
the second one is easy to write and was never asked: `g = f` left two bindings
on one handle, and a release through each compiled (#1151). A release closes a
descriptor; the second one closes whatever has been given that number since.

One program per cell. A CONSUMER is one way to give the handle up (a release
call, a `defer` of one, a wrapper that releases its parameter, a rebinding, a
store through a pointer, a holder built around it, a call that makes one, a
container, a `return`), in one SPELLING of it: a consumer that is a call is
asked as the call with every operand written, with the handle as the receiver
of a dot call, with the handle piped into each slot it can fill, and with the
handle written beside a piped value — `x |> f(h)` puts `h` in the slot after
the one it is written in. A reader that counts a call's written arguments reads
one spelling and not the next; each spelling is a row so that it cannot (the
piped ones were accepted releasing twice until they were). A PATH is one way a
function runs two consumers one after the other (in sequence, the first under an `if`, an `else`, an `elif`, a
`match` arm, a loop that leaves by `break`; or one consumer on every turn of a
loop). The cell is the path with both: it must be refused with L016. Its
CONTROL is the same path with the first consumer alone: it must compile, link,
run, and its release log — every open and every release prints its handle's
number — must show each handle opened once and released once. A second table
does the same for an assignment over a binding that still holds a handle.

The cells are every pair in which at least one consumer is in its first-listed
spelling, and every spelled consumer paired with itself: a spelling changes how
ONE node is read as a consumer, and what two consumers on a path add up to is
asked of the first-listed spellings in full.

`--truth` asks the other direction of a refused cell: compiled with the rule
switched off (BLITZ_ABLATE=L016) it must run and its log must show a handle
released twice or never — the cell is refused because it is wrong, not because
the grid says so. It is asked of every cell of the first-listed spellings, and
of every cell of the path "in sequence"; a spelling's control, which every path
runs, is what shows that the spelling gives the handle up once.

KNOWN lists the cells that are open, each with the issue that owns it; a row no
cell needs fails, so the list cannot go stale. A new way to give a handle up is
one row of CONSUMERS, asked on every path; a new spelling of a call is one
entry of each consumer that is a call; a new shape of path is one row of
PATHS, asked of every pair.

OPEN lists whole programs, outside the product, that L016 reads wrong today —
one it refuses although it releases its handle once, one it accepts although it
never does — each with the issue that owns it. Each is asked for the verdict it
has today, and `--truth` runs it (the refused one with the rule off) to show
the verdict is the wrong one. A row whose verdict changed fails: the row goes,
and the program moves to the tests.
Run by test/api_test_release_once.sh.

The runtime's header is precompiled once per run, in the run's own scratch
(tools/pch.py): the object of each of the 1,024 programs a `--truth` run builds was
the same, byte for byte, with it and without (2026-12-25, gcc 15.2 and 16.2).
"""
import argparse
import collections
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
import pch  # noqa: E402  (beside this file)

PRE = """struct Handle
    fd: i64
end
struct Sink
    h: Handle
end
@release(h)
fn Handle_close(h: Handle)
    print("close ")
    println(h.fd)
end
fn Handle_open(n: i64) -> Result<Handle>
    if n < 0 return Error(NumberError.OutOfRange, "negative") end
    print("open ")
    println(n)
    return Ok(Handle { fd: n })
end
@release(h)
fn Handle_shut(n: i64, h: Handle)
    print("close ")
    println(h.fd)
end
fn Handle_finish(h: Handle)
    Handle_close(h)
end
fn Handle_done(h: Handle)
    h |> Handle_close()
end
fn Handle_wrap(h: Handle) -> Sink
    return Sink { h: h }
end
fn Handle_tag(n: i64, h: Handle) -> Sink
    return Sink { h: h }
end
fn Handle_pass(h: Handle) -> Result<Handle>
    return Ok(h)
end
generic fn stow<T>(v: *Vec<T>, x: T) -> i64
    v |> Vec_push<T>(x)
    return 0
end
generic fn stash<T>(v: *Vec<T>, x: T) -> i64
    x |> Vec_push<T>(v)
    return 0
end
"""

# What runs a cell: `run` is handed a holder and a container to give a handle to,
# and returns one; `main` releases what each of them ends up holding, as their
# owner does. `keep` starts holding none (number 0, which is never opened).
POST = """fn main()
    mut a = Arena.new(4096)
    mut keep: Sink = Sink { h: Handle { fd: 0 } }
    mut all: Vec<Handle> = Vec.new(&a, 4)
    const r: Result<Handle> = run(&keep, &all, 2)
    if r.ok Handle_close(r.value) end
    if keep.h.fd != 0 Handle_close(keep.h) end
    for i in 0 .. all.length
        Handle_close(all[i])
    end
    a.destroy()
end
"""

# What the release functions and the makers above are for: a marked parameter,
# and a parameter a result holds, in the first slot and in the second, so the
# handle can be piped into either and written beside a value piped into the
# other. `Handle_done` is a wrapper whose own body pipes; `stow` and `stash` are
# generics whose body pipes beside their parameter, and pipes it.

# consumer -> its spellings, each the statements that give `f` up once; `{k}` is
# the consumer's place in the cell (1 or 2), so two of a kind declare two names.
# Each leaves the handle with something that releases it exactly once by the
# time `main` ends. The first spelling listed is the one the pairs are asked in.
SPELLED = collections.OrderedDict([
    ("release call", [
        ("", ["Handle_close(f)"]),
        ("as a dot call", ["f.close()"]),
        ("piped", ["f |> Handle_close()"]),
        ("piped into the second slot", ["f |> Handle_shut(4)"]),
        ("written beside a piped value", ["4 |> Handle_shut(f)"]),
    ]),
    ("defer", [
        ("", ["defer f.close()"]),
        ("of a plain call", ["defer Handle_close(f)"]),
        ("of a piped call", ["defer f |> Handle_close()"]),
    ]),
    ("wrapper", [
        ("", ["Handle_finish(f)"]),
        ("as a dot call", ["f.finish()"]),
        ("piped", ["f |> Handle_finish()"]),
        ("whose body pipes", ["Handle_done(f)"]),
    ]),
    ("rebinding", [("", ["const g{k}: Handle = f", "g{k}.close()"])]),
    ("store", [("", ["keep.h = f"])]),
    ("holder", [("", ["const s{k}: Sink = Sink {{ h: f }}", "Handle_close(s{k}.h)"])]),
    ("maker", [
        ("", ["const m{k}: Sink = Handle_wrap(f)", "Handle_close(m{k}.h)"]),
        ("as a dot call", ["const m{k}: Sink = f.wrap()", "Handle_close(m{k}.h)"]),
        ("piped", ["const m{k}: Sink = f |> Handle_wrap()", "Handle_close(m{k}.h)"]),
        ("piped into the second slot", ["const m{k}: Sink = f |> Handle_tag(4)", "Handle_close(m{k}.h)"]),
        ("written beside a piped value", ["const m{k}: Sink = 4 |> Handle_tag(f)", "Handle_close(m{k}.h)"]),
        ("assigned", ["mut m{k}: Sink = Sink {{ h: Handle {{ fd: 0 }} }}", "m{k} = f |> Handle_wrap()", "Handle_close(m{k}.h)"]),
    ]),
    ("container", [
        ("", ["all.push(f)"]),
        ("as a plain call", ["Vec_push<Handle>(all, f)"]),
        ("piped into the second slot", ["f |> Vec_push<Handle>(all)"]),
        ("written beside a piped value", ["all |> Vec_push<Handle>(f)"]),
        ("through a generic that pipes beside it", ["stow<Handle>(all, f)"]),
        ("through a generic that pipes it", ["stash<Handle>(all, f)"]),
        ("piped into a generic", ["f |> stow<Handle>(all)"]),
    ]),
    ("return", [
        ("", ["return Ok(f)"]),
        ("through a call", ["return Handle_pass(f)"]),
        ("through a dot call", ["return f.pass()"]),
        ("through a piped call", ["return f |> Handle_pass()"]),
    ]),
])


def spelled(kind, how):
    return kind if not how else "%s %s" % (kind, how)


# name -> (the consumer it is a spelling of, its statements, is it the first listed?)
CONSUMERS = collections.OrderedDict(
    (spelled(kind, how), (kind, lines, n == 0)) for kind, hows in SPELLED.items() for n, (how, lines) in enumerate(hows))

# A consumer after which nothing on its path runs: only ever the second of a pair.
LEAVES = {"return"}

# The path every cell of every spelling is run on with the rule off (--truth).
TRUTH_PATH = "in sequence"

# A consumer that puts the handle in one fixed place. Twice in a row it leaves
# one copy there, released once: the compiler refuses the pair as it refuses
# every second hand-on (it does not read which place a store names), and no run
# can show it wrong, so the pair is no cell of a grid that asks both.
ONE_PLACE = {"store"}


def ind(lines, n):
    return [("    " * n) + l for l in lines]


def p_seq(a, b):
    return a + b


# (A path of the control that skips the first consumer has to give the handle up as well, since L016 asks every path: @c, there.)
def p_if(a, b, c=()):
    return ["if n == 2"] + ind(a, 1) + (["else"] + ind(c, 1) if c else []) + ["end"] + b


def p_else(a, b, c=()):
    return ["if n == 1", '    println("one")'] + ind(c, 1) + ["else"] + ind(a, 1) + ["end"] + b


def p_elif(a, b, c=()):
    return ["if n == 1", '    println("one")'] + ind(c, 1) + ["elif n == 2"] + ind(a, 1) + ["else", '    println("other")'] + ind(c, 1) + ["end"] + b


def p_match(a, b, c=()):
    return ["match n", "    case 2 =>"] + ind(a, 2) + ["    case _ =>", "        println(\"other\")"] + ind(c, 2) + ["end"] + b


def p_break(a, b):
    return ["loop"] + ind(a, 1) + ["    break", "end"] + b


def p_turns(a, b):
    # One consumer, on every turn: the second turn is the second consumer. The
    # control makes the handle anew on each turn.
    if b:
        return ["for i in 0 .. n"] + ind(a, 1) + ["end"]
    return None


# name -> what builds the path from the first consumer's statements and the second's
PATHS = collections.OrderedDict([
    ("in sequence",            p_seq),
    ("the first under an if",  p_if),
    ("the first under an else", p_else),
    ("the first under an elif", p_elif),
    ("the first in a match arm", p_match),
    ("the first in a loop left by break", p_break),
    ("one on every turn of a loop", p_turns),
])

# Those of them that a path passes by the first consumer on.
SKIPS = (p_if, p_else, p_elif, p_match)

# An assignment over the binding: (name, what holds when it is assigned, refused?)
OVER = collections.OrderedDict([
    ("over a held handle, from an origin",       (["f = Handle_open(3)?", "f.close()"], True)),
    ("over a held handle, from a piped origin",  (["f = (3 |> Handle_open())?", "f.close()"], True)),
    ("over a held handle, from a binding",       (["mut g: Handle = Handle_open(3)?", "f = g", "f.close()"], True)),
    ("over a handle a defer is to release",      (["defer f.close()", "f = Handle_open(3)?"], True)),
    ("over a handle released on one branch",     (["if n == 1", "    f.close()", "end", "f = Handle_open(3)?", "f.close()"], True)),
    ("over a held handle, on a later loop turn", (["for i in 0 .. n", "    f = Handle_open(3 + i)?", "end", "f.close()"], True)),
    ("over a released handle, from an origin",   (["f.close()", "f = Handle_open(3)?", "f.close()"], False)),
    ("over a released handle, from a piped origin", (["f |> Handle_close()", "f = (3 |> Handle_open())?", "f.close()"], False)),
    ("over a released handle, in a loop",        (["for i in 0 .. n", "    f.close()", "    f = Handle_open(3 + i)?", "end", "f.close()"], False)),
    ("over a handed-on handle",                  (["all.push(f)", "f = Handle_open(3)?", "f.close()"], False)),
])

# (first consumer, second consumer, path) -> issue. Empty: every cell is refused.
KNOWN = []

# A generic that hands its parameter only to calls that keep nothing of it —
# `HashMap.has` hashes its key and compares it, through two builtins the checker
# has no declaration to read — is counted as keeping it. {release} is the one
# release of the handle, or nothing.
HAS = """@derive(Equal, Hash)
struct Handle
    fd: i64
end
@release(h)
fn Handle_close(h: Handle)
    print("close ")
    println(h.fd)
end
fn Handle_open(n: i64) -> Result<Handle>
    if n < 0 return Error(NumberError.OutOfRange, "negative") end
    print("open ")
    println(n)
    return Ok(Handle {{ fd: n }})
end
fn run(a: *Arena) -> Result<i64>
    mut seen: HashMap<Handle, i64> = HashMap.new(a, 8)
    const f: Handle = Handle_open(1)?
    const known: bool = seen.has(f)
{release}    if known return Ok(1) end
    return Ok(0)
end
fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    println(run(&a) ?? -1)
end
"""

# (name, issue, the verdict today, the program). A program refused today is one
# that runs with every handle opened once and released once; one accepted today
# is one whose run leaves a handle released twice or never.
OPEN = []


def consumer(name, k):
    return [l.format(k=k) for l in CONSUMERS[name][1]]


def program(body, turns=False):
    lines = ["fn run(keep: *Sink, all: *Vec<Handle>, n: i64) -> Result<Handle>"]
    if turns:
        # The control of "one on every turn": a handle of its own per turn.
        lines += ["    for i in 0 .. n", "        mut f: Handle = Handle_open(10 + i)?"] + ind(body, 2) + ["    end"]
    else:
        lines += ["    mut f: Handle = Handle_open(1)?"] + ind(body, 1)
    if not any(l.strip().startswith("return ") for l in body[-1:]) or turns:
        lines += ["    return Handle_open(9)"]
    lines += ["end"]
    return PRE + "\n".join(lines) + "\n" + POST


def cells():
    out = []
    for pname, build in PATHS.items():
        for a, (akind, _, afirst) in CONSUMERS.items():
            if akind in LEAVES:
                continue
            for b, (bkind, _, bfirst) in CONSUMERS.items():
                if akind == bkind and akind in ONE_PLACE:
                    continue
                if not (afirst or bfirst or a == b):
                    continue
                if build is p_turns:
                    if a != b:
                        continue
                    bad = program(build(consumer(a, 1), True))
                    good = program(consumer(a, 1), turns=True)
                else:
                    bad = program(build(consumer(a, 1), consumer(b, 2)))
                    good = program(build(consumer(a, 1), [], ["Handle_close(f)"]) if build in SKIPS else build(consumer(a, 1), []))
                run = (afirst and bfirst) or pname == TRUTH_PATH
                out.append(("%s, then %s — %s" % (a, b, pname), (a, b, pname), bad, good, True, run))
    for name, (body, refused) in OVER.items():
        out.append(("assignment %s" % name, ("assignment", name, ""), program(body), None, refused, True))
    return out


CODE = re.compile(r"\b(L0\d\d(?:-[A-Z])?|E_[A-Z_]+|T0\d+|V00\d|C00\d)\b")


def compile_(blitzc, d, name, src, env=None):
    path = os.path.join(d, name + ".blz")
    with open(path, "w") as f:
        f.write(src)
    e = dict(os.environ, BLITZ_HOME=REPO)
    e.update(env or {})
    r = subprocess.run([blitzc, "run", path, os.path.join(d, name + ".c")], cwd=d, env=e, capture_output=True, text=True, errors="replace", timeout=120)
    text = r.stdout + r.stderr
    if r.returncode == 0:
        return "accepted", [], ""
    codes = sorted(set(CODE.findall("\n".join(l for l in text.splitlines() if not l.startswith("note:")))))
    first = next((l for l in text.splitlines() if l.strip() and not l.startswith("note:")), "")
    return "refused", codes, first[:200]


def log_of(d, name, headers):
    """Link and run the compiled cell; None if it fails to, else {handle: (opens, closes)}. @headers is the run's
    directory of precompiled headers (tools/pch.py)."""
    exe = os.path.join(d, name + ".bin")
    cc = os.environ.get("BLITZ_CC", "gcc")
    lib, c, flags = os.path.join(REPO, "lib"), os.path.join(d, name + ".c"), ["-O0", "-w"]
    r = subprocess.run([cc, "-fwrapv", "-ffp-contract=off", *flags, *pch.args("release-once", cc, lib, headers, c, flags), "-I", lib, c, "-o", exe, "-lm", "-lpthread"],
                       capture_output=True, text=True, errors="replace", timeout=300)
    if r.returncode != 0:
        return None, "does not link: " + (r.stderr.strip().splitlines() or [""])[0][:160]
    r = subprocess.run([exe], capture_output=True, text=True, errors="replace", timeout=60)
    if r.returncode != 0:
        return None, "exits %d: %s" % (r.returncode, (r.stdout + r.stderr).strip()[:160])
    log = collections.defaultdict(lambda: [0, 0])
    for l in r.stdout.splitlines():
        m = re.match(r"(open|close) (\d+)$", l)
        if m:
            log[int(m.group(2))][0 if m.group(1) == "open" else 1] += 1
    return log, ""


def wrong(log):
    """The handles of a release log that were not opened once and released once."""
    return sorted(h for h, (o, c) in log.items() if o != 1 or c != 1)


def control(args, d, i, src):
    """Compile, link and run one control: (verdict, what is wrong with its run or "")."""
    v = compile_(args.blitzc, d, "k%d" % i, src)
    if v[0] != "accepted":
        return v, ""
    log, why = log_of(d, "k%d" % i, args.headers)
    return v, why if log is None else ("" if not wrong(log) else "its log has handle(s) %s not opened once and released once" % wrong(log))


def one(args, d, i, cell, controls):
    name, key, bad, good, refused, run = cell
    res = {"name": name, "key": key, "refused": refused}
    res["bad"] = compile_(args.blitzc, d, "c%d" % i, bad)
    if good is not None or not refused:
        # A path with its first consumer alone is the control of every cell
        # that adds a second one to it: run once.
        res["good"], res["good_run"] = controls[good if good is not None else bad]
    if args.truth and refused and run:
        res["ran"] = True
        v = compile_(args.blitzc, d, "t%d" % i, bad, {"BLITZ_ABLATE": "L016"})
        if v[0] != "accepted":
            res["truth"] = "does not compile with L016 off: %s" % v[2]
        else:
            log, why = log_of(d, "t%d" % i, args.headers)
            res["truth"] = why if log is None else ("" if wrong(log) else "runs with every handle opened once and released once — the cell is refused and nothing is wrong with it")
    return res


def open_row(args, d, i, row):
    """Ask one OPEN row: "" when it still stands as listed, else what changed or what its run shows."""
    name, issue, today, src = row
    v = compile_(args.blitzc, d, "o%d" % i, src)
    if today == "refused":
        if v[0] != "refused" or "L016" not in v[1]:
            return "no longer refused with L016 (%s) — %s has moved: drop the row, and keep the program as a test" % (v[0], issue)
        if not args.truth:
            return ""
        v = compile_(args.blitzc, d, "o%d" % i, src, {"BLITZ_ABLATE": "L016"})
        if v[0] != "accepted":
            return "does not compile with L016 off: %s" % v[2]
        log, why = log_of(d, "o%d" % i, args.headers)
        if log is None:
            return why
        return "" if log and not wrong(log) else "its run with the rule off has handle(s) %s not opened once and released once — the refusal is right, and the row is not an open one" % wrong(log)
    if v[0] != "accepted":
        return "no longer accepted (%s) — %s has moved: drop the row, and keep the program as a test" % (",".join(v[1]) or "no code", issue)
    if not args.truth:
        return ""
    log, why = log_of(d, "o%d" % i, args.headers)
    if log is None:
        return why
    return "" if wrong(log) else "runs with every handle opened once and released once — nothing is wrong with it, and the row is not an open one"


def fanout_jobs():
    """The width every fan-out of the repository takes (tools/fanout.sh): what this machine's
    cores and memory allow next to the other heavy runs."""
    try:
        out = subprocess.run([os.path.join(REPO, "tools", "fanout.sh"), "jobs"], capture_output=True, text=True, errors="replace", timeout=300)
        return max(1, int(out.stdout.strip()))
    except (OSError, ValueError, subprocess.SubprocessError):
        return 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("blitzc", nargs="?", default="")
    ap.add_argument("--jobs", type=int, default=0)
    ap.add_argument("--only", default="")
    ap.add_argument("--keep", default="")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--truth", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    if args.self_test:
        ok = wrong({1: [1, 2]}) == [1] and wrong({1: [1, 1], 9: [1, 0]}) == [9] and wrong({1: [1, 1]}) == []
        print("ok: the release log's reader tells a second release and a missing one" if ok else "FAIL: the release log's reader")
        return 0 if ok else 1
    if not args.blitzc:
        ap.error("the compiler to ask is required")
    args.blitzc = os.path.abspath(args.blitzc)

    if args.jobs <= 0:
        args.jobs = fanout_jobs()
    todo = [c for c in cells() if args.only in c[0]]
    with tempfile.TemporaryDirectory(prefix="release_once_") as d, tempfile.TemporaryDirectory(prefix="release_once_pch.") as args.headers:
        if args.keep:
            os.makedirs(args.keep, exist_ok=True)
        return ask(args, todo, args.keep or d)


def ask(args, todo, d):
    """Ask every cell of @todo in the directory @d and print the verdict; 1 if any fails."""
    srcs = sorted(set((c[3] if c[3] is not None else c[2]) for c in todo if c[3] is not None or not c[4]))
    with ThreadPoolExecutor(args.jobs) as ex:
        controls = dict(zip(srcs, ex.map(lambda ic: control(args, d, ic[0], ic[1]), enumerate(srcs))))
        res = list(ex.map(lambda ic: one(args, d, ic[0], ic[1], controls), enumerate(todo)))

    fails, used, refused, admitted = [], set(), 0, 0
    for r in res:
        name, bad = r["name"], r["bad"]
        k = next((n for n, row in enumerate(KNOWN) if row[:3] == r["key"]), None)
        if "good" in r:
            if r["good"][0] != "accepted":
                fails.append("%s: its CONTROL is refused (%s) — %s" % (name, ",".join(r["good"][1]) or "no code", r["good"][2]))
            elif r.get("good_run"):
                fails.append("%s: its CONTROL %s" % (name, r["good_run"]))
            else:
                admitted += 1
        if not r["refused"]:
            continue
        if bad[0] == "refused" and "L016" in bad[1]:
            refused += 1
            if k is not None:
                fails.append("%s: refused, and KNOWN still excuses it (%s) — drop the row" % (name, KNOWN[k][3]))
        elif k is not None:
            used.add(k)
        elif bad[0] == "refused":
            fails.append("%s: refused, but not with L016 (%s): %s" % (name, ",".join(bad[1]) or "no code", bad[2]))
        else:
            fails.append("%s: ACCEPTED — the handle is given up twice, or dropped, on a path this function runs" % name)
        if r.get("truth"):
            fails.append("%s: %s" % (name, r["truth"]))
        if args.list:
            print("%-8s %s" % ("refused" if bad[0] == "refused" and "L016" in bad[1] else "OPEN", name))
    if not args.only:
        for n, row in enumerate(KNOWN):
            if n not in used:
                fails.append("KNOWN row %r excuses no cell — drop it" % (row,))
    rows = [(i, row) for i, row in enumerate(OPEN) if args.only in row[0]]
    with ThreadPoolExecutor(args.jobs) as ex:
        said = list(ex.map(lambda ir: open_row(args, d, ir[0], ir[1]), rows))
    for (i, row), why in zip(rows, said):
        if why:
            fails.append("OPEN row %r (%s): %s" % (row[0], row[1], why))
        if args.list:
            print("%-8s %s (%s)" % ("OPEN", row[0], row[1]))
    standing = sum(1 for why in said if not why)
    if not res and not rows:
        fails.append("no cell was asked")
    if res and not args.only and (refused == 0 or admitted == 0):
        fails.append("the grid needs cells refused and controls run: %d refused, %d controls run" % (refused, admitted))
    for f in fails:
        print("FAIL " + f)
    ran = sum(1 for r in res if r.get("ran"))
    print("%s: %d cells (%d consumers in %d spellings, %d paths, %d assignments), %d refused with L016, %d known open, %d distinct controls run with every handle opened once and released once%s"
          % ("FAILED" if fails else "ok", len(res), len(SPELLED), len(CONSUMERS), len(PATHS), len(OVER), refused, len(used) + standing, len(controls),
             ", %d refused cells run with the rule off and each wrong" % ran if args.truth and not fails else ""))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
