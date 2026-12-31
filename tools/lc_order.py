#!/usr/bin/env python3
"""
A PROGRAM AND ITS DECLARATIONS IN ANOTHER ORDER — the lifetime model has to answer both alike.

WHY. Blitz reads a file's declarations in any order, so two orders are one program: the same verdict, the same findings in
the same functions, the same text. Two things in the model went by the order, and no gate asked (#1695): how many closer
readings a function has, which had a bound and went to the callers judged first (it has none now), and the order in which
the functions of a recursion are walked, which went by the one met first. What a program doesn't run says nothing of the
rest of it either: a function that nothing calls, and that calls one of a recursion, was the first to meet it.

    shuffled(text, r)    the text with its top-level declarations in another order, and each new line's old one
    gen(seed, n)         programs where many callers hand one function some of its objects as one, each in its own way:
                         they ask for many closer readings of it
    entered(text)        the text with one more function, that nothing calls and that calls one of its own, for each of them
    answer(...)          what the compiler says of one text, its lines read back as those of the first order

    tools/lc_order.py gen <seed> <n>                    # the programs, printed
    tools/lc_order.py <compiler> <file.blz>... [-n K]   # each file in K other orders (3): what differs
"""
import os
import re
import subprocess
import sys
import random

SLOTS = 6
HEAD = ["struct N\n    v: string\n    l: *N\nend", "struct H\n    p: *N\n    q: *N\nend",
        "fn mk(k: *Arena, i: i64) -> *N\n    const e: *N = N.alloc(k)\n    e.v = String.fromInt(k, i)\n    e.l = null\n    return e\nend",
        "fn rd(e: *N)\n    if e != null println(e.v) end\nend"]


def make(r, callers=(11, 16)):
    """(the declarations, `main`) of one program: `f` copies what its objects hold from one to another, gives memory of
    the arena it is handed to what one holds, and takes on what another leads to; each caller joins two or three of them."""
    xs = [f"x{i}" for i in range(SLOTS)]
    body = []
    for _ in range(r.randrange(3, 6)):
        a, b = r.sample(xs, 2)
        body.append(f"    {a}.p = {b}.p")
    body.insert(r.randrange(len(body) + 1), "    if {0}.p != null {0}.p.l = mk(k, 1) end".format(r.choice(xs)))
    body += ["    if {0}.p != null {0}.q = {0}.p.l end".format(z) for z in r.sample(xs, 2)]
    decls = HEAD + [f"fn f({', '.join(x + ': *H' for x in xs)}, k: *Arena)\n" + "\n".join(body) + "\nend"]
    # half of the time through a function between: its readings are made for its callers, and ask in turn
    to = "f"
    if r.random() < 0.5:
        to = "g"
        ys = r.sample(xs, SLOTS)
        decls.append(f"fn g({', '.join(x + ': *H' for x in xs)}, k: *Arena)\n    f({', '.join(ys)}, k)\nend")
    n = r.randrange(*callers)
    for c in range(n):
        one = r.sample(range(SLOTS), r.choice((2, 2, 3)))
        hs = [min(one) if i in one else i for i in range(SLOTS)]
        own = sorted(set(hs))
        L = [f"fn c{c}(a: *Arena)", "    mut own = Arena.new(1024)"]
        L += [f"    mut h{h}: H = H {{ p: mk(a, {h}), q: null }}" for h in own]
        L += [f"    {to}({', '.join(f'&h{h}' for h in hs)}, &own)"]
        if r.random() < 0.4:
            # a second call, of others that nothing is read from: it asks for a reading that this caller can do without
            two = r.sample(range(SLOTS), r.choice((2, 2, 3)))
            gs = [min(two) if i in two else i for i in range(SLOTS)]
            L += [f"    mut g{h}: H = H {{ p: mk(a, {h}), q: null }}" for h in sorted(set(gs))]
            L += [f"    {to}({', '.join(f'&g{h}' for h in gs)}, &own)"]
        L += [f"    h{h}.p = null" for h in own]
        L += ["    own.destroy()", f"    rd(h{r.choice(own)}.q)", "end"]
        decls.append("\n".join(L))
    main = "fn main()\n    mut a = Arena.new(1024)\n" + "".join(f"    c{c}(&a)\n" for c in range(n)) + "    a.destroy()\nend"
    return decls, main


def program(decls, main):
    return "\n\n".join(decls + [main]) + "\n"


def gen(seed, n, callers=(11, 16)):
    r = random.Random(seed)
    return [program(*make(r, callers)) for _ in range(n)]


CLAUSE = re.compile(r"(require|ensure|invariant)\b")


def declarations(lines):
    """(how many lines the imports take, the span of each top-level declaration with what is written above it)."""
    i = 0
    while i < len(lines) and (not lines[i].strip() or lines[i].startswith(("import ", "allow ")) or (lines[i].startswith("//") and any(x.startswith("import ") for x in lines[i:i + 6]))):
        i += 1
    head, spans = i, []
    while i < len(lines):
        start = i
        while i < len(lines) and (not lines[i].strip() or lines[i].startswith("//")):
            i += 1
        # attributes, each over one line or more
        while i < len(lines) and lines[i].startswith("@") and not re.search(r"\bfn \w+", lines[i]):
            deep = 0
            while i < len(lines):
                deep += lines[i].count("(") - lines[i].count(")")
                i += 1
                if deep <= 0:
                    break
        if i >= len(lines):
            spans.append((start, len(lines)))
            break
        i += 1
        # what follows and is not at the margin is its body, and `end` at the margin closes it
        j = i
        while j < len(lines) and (not lines[j].strip() or lines[j][0] in " \t/)]" or CLAUSE.match(lines[j])):
            j += 1
        if j < len(lines) and re.match(r"end\b", lines[j]):
            i = j + 1
        else:
            while i < len(lines) and (CLAUSE.match(lines[i]) or lines[i][:1] in tuple(" \t)]")):
                i += 1
        spans.append((start, i))
    return head, spans


# Two stores leave the same pointer behind, and one of them is told: which one went by the numbers of the paths, and those by
# which function was walked first.
TOLD_FIRST = """\
struct N
    v: i64
end

struct H
    p: *N
    q: *N
    h: *H
end

struct W
    x: *H
end

@derive(Destroy)
struct T
    y: *H
    w: *W
    a: *Arena
end

fn T_destroy(self: *T)
    self.w.x.p = self.y.p
end

struct K
    y: *H
    w: *W
    a: *Arena
end

fn K_hash(self: *K) -> u64
    mut s: H = H { p: null, q: null, h: null }
    f0(self.w.x, self.y, &s, self.a, self.a, 0)
    return 1
end

fn f0(x: *H, y: *H, z: *H, a: *Arena, k: *Arena, d: i64)
    mut m0: *N = null
    m0 = N.alloc(a)
    y.p = m0
    if d == 1
        const w1: *T = T.allocTracked(k)
        w1.a = a
    end
end

fn f2(x: *H, y: *H, z: *H, a: *Arena, k: *Arena, d: i64)
    mut v1a = Arena.new(1024)
    const v1w: *W = W.alloc(&v1a)
    v1w.x = y
    mut v1m: HashMap<K, i64> = HashMap.new(&v1a, 4)
    println(v1m.has(K { y: y, w: v1w, a: k }))
    v1a.destroy()
end
"""


def shuffled(text, r):
    """(the text in another order, {line there: line here}), or None where it has fewer than three declarations."""
    lines = text.split("\n")
    head, spans = declarations(lines)
    if len(spans) < 3:
        return None
    r.shuffle(spans)
    out, back = lines[:head], {i + 1: i + 1 for i in range(head)}
    for a, b in spans:
        for i in range(a, b):
            out.append(lines[i])
            back[len(out)] = i + 1
        out.append("")
    return "\n".join(out) + "\n", back


def entered(text):
    """[(function, the text with `a0a` after it, which nothing calls and which calls that function)], for each that has a caller."""
    out = []
    for m in re.finditer(r"^fn (\w+)\(([^()]*)\)", text, re.M):
        if m[1] == "main" or len(re.findall(rf"\b{m[1]}\(", text)) < 2:
            continue
        names = [x.split(":")[0].strip() for x in m[2].split(",") if ":" in x]
        out.append((m[1], f"{text}\nfn a0a({m[2]})\n    {m[1]}({', '.join(names)})\nend\n"))
    return out


def enters(compiler, text, cwd, env):
    """(what the compiler finds otherwise in the rest of @text with one more function that nothing calls, how many were asked)."""
    path, asked = os.path.join(cwd, "entered.blz"), 0
    with open(path, "w") as fh:
        fh.write(text)
    first = answer(compiler, path, cwd, env)
    for name, other in entered(text):
        with open(path, "w") as fh:
            fh.write(other)
        got = answer(compiler, path, cwd, env)
        # (One whose result has to be used does not compile so.)
        if got[0] == "NO-VERDICT":
            continue
        asked += 1
        apart = [x for x in sorted(set(first[1]) ^ set(got[1])) if "\ta0a\t" not in x]
        if apart:
            return f"with a function that calls {name} and that nothing calls, {'found no more' if apart[0] in first[1] else 'found besides'}: {apart[0]!r}", asked
    return "", asked


def answer(compiler, path, cwd, env, back=None):
    """(verdict, findings, what is not judged and the cleanups that frees run, the text shown), with no path in them and with the lines of the first order."""
    r = subprocess.run([compiler, path, "/dev/null"], cwd=cwd, env=dict(env, BLITZ_LC_MODEL="1"), capture_output=True, text=True, errors="replace", timeout=300)
    out = r.stdout + r.stderr
    m = re.search(r"^LCMODEL verdict (\S+)", out, re.M)
    base = os.path.basename(path)
    said = []
    for line in out.split("\n"):
        line = re.sub(re.escape(os.path.dirname(os.path.abspath(path))) + "/|" + re.escape(base), lambda x: "" if x[0].endswith("/") else "FILE.blz", line)
        said.append(re.sub(r"(\blines? |\.blz:|_L|@L)(\d+)", lambda x: x[1] + str((back or {}).get(int(x[2]), int(x[2]))), line))
    found = sorted({x for x in said if re.match(r"LCMODEL (L015|not-judged|ran)\t", x)})
    return m[1] if m else "NO-VERDICT", found, sorted(x for x in said if x.strip() and not x.startswith("LCMODEL"))


def differs(compiler, name, text, cwd, env, n):
    """What the compiler answers otherwise of @text in one of n other orders: ("", 0 orders) where it has too few declarations."""
    path = os.path.join(cwd, "order_" + re.sub(r"\W", "_", name)[-60:] + ".blz")
    first, asked = None, 0
    try:
        for k in range(n):
            other = shuffled(text, random.Random(f"{name}/{k}"))
            if other is None:
                return "", 0
            if first is None:
                with open(path, "w") as fh:
                    fh.write(text)
                first = answer(compiler, path, cwd, env)
            with open(path, "w") as fh:
                fh.write(other[0])
            got = answer(compiler, path, cwd, env, other[1])
            asked += 1
            for what, a, b in zip(("verdict", "findings", "text"), first, got):
                if a != b:
                    return f"order {k}: the {what} is {b if what == 'verdict' else [x for x in b if x not in a][:2]}, and was {a if what == 'verdict' else [x for x in a if x not in b][:2]}", asked
        return "", asked
    finally:
        if os.path.exists(path):
            os.remove(path)


def main(args):
    if args[:1] == ["gen"] and len(args) == 3:
        for text in gen(int(args[1]), int(args[2])):
            print("// ----\n" + text)
        return 0
    n = int(args.pop(args.index("-n") + 1)) if "-n" in args else 3
    args = [a for a in args if a != "-n"]
    if len(args) < 2:
        print(__doc__)
        return 2
    home, bad = os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 0
    for f in args[1:]:
        with open(f) as fh:
            text = fh.read()
        said, asked = differs(os.path.abspath(args[0]), f, text, os.path.dirname(os.path.abspath(f)), dict(os.environ, BLITZ_HOME=home), n)
        bad += said != ""
        print(f"{f}: {said or ('the same in ' + str(asked) + ' orders' if asked else 'fewer than three declarations')}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
