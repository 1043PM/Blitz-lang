#!/usr/bin/env bash
# What a name `Doc_<member>` denotes beside a type `Doc`, for every kind of type and of
# declaration, in the root and in a module (#2135, #2173, docs/ai/SYNTAX.md "A name in a module").
#
# api_test_module_pairs.sh <blitzc> [--all] [--show <file>]
#
# A pair is a type `Doc` and a declaration that has the name of one of its members. The
# language says which pairs may stand together (`refused`) and who answers each way to write
# the name (`who`): this file holds that table, and asks the compiler for every cell of it. A
# declaration prints `O!` when it is called, so an answer is read off a run.
#
#   beside it      the two are in one directory, either one `pub` or not;
#   the type far   the type is a third module's, which the one that is asked imports;
#   the other far  the declaration is.
#
# Each is asked of the root and of a module, whose answers are the same, letter by letter.
#
# Beside each pair stands its control, the same two with a name of its own for the
# declaration: what it prints is what the pair prints, and one that doesn't compile fails the
# test, since a pair of it would prove nothing.
#
# Many pairs are one program, each with names of its own. What the compiler refuses is taken
# out by its line and the rest is asked again, until the rest runs. A run without `--all` asks
# every pair with a generic function, where a module's lookup has most to tell apart, and a
# part of the others.
set -euo pipefail
BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
shift
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
python3 - "$BLITZC" "$REPO/lib" "$@" <<'PY'
import itertools, json, os, re, subprocess, sys
B, LIB, OPT = sys.argv[1], sys.argv[2], sys.argv[3:]
CC = ["gcc", "-O0", "-w", "-fwrapv", "-ffp-contract=off", "-I", LIB]

# ── The declarations ──
D = "struct Doc\n    n: i64\nend\n"
A = "    mut a = Doc { n: 3 }\n"
AB = A + "    mut b = Doc { n: 3 }\n"
Z = "    mut z = Arena.new(4096)\n    defer z.destroy()\n"
# A member: (what its call needs before it, the arguments by its name, those after a receiver).
CALL = {"equal": (AB, "&a, &b", "&b"), "hash": (A, "&a", ""), "toString": (A, "&a, ambient", "ambient"), "clone": (A, "&a, ambient", "ambient"),
        "alloc": ("", "ambient", None), "allocTracked": (Z, "&z", None), "newTracked": (Z, "&z", None), "destroy": (A, "&a", ""), "close": (A, "&a", ""),
        "area": (A, "&a", ""), "i64": (A, "&a", ""), "it": (A, "&a", ""), "wide": ("", "1", None), "": ("", "1", None)}
M = "    mut a = Doc { state: Doc.On }\n"
U, E = "    mut a: Doc = Doc.Bare\n", "    mut a: Doc = Doc.Up\n"
SIZED = "protocol ZzDoc\n    fn it(self: *Self) -> i64\nend\n"
# A type: (its text, a use of it, the members that are asked, a value `a` of it).
TYPE = {
    "struct": (D, A + "    println(a.n)\n", "alloc equal hash toString clone destroy allocTracked close area ", A),
    "struct derive": ("@derive(Equal, Hash, Show, Clone)\n" + D, AB + "    println(f\"{a}\".length)\n    println(a.equal(&b))\n", "alloc equal hash toString clone allocTracked ", A),
    "struct Destroy": ("@derive(Destroy)\n" + D + "fn Doc_destroy(self: *Doc)\n    println(\"bye\")\nend\n", Z + "    const t = Doc.allocTracked(&z)\n    println(t.n)\n", "alloc allocTracked equal ", A),
    "struct Destroy, owed": ("@derive(Destroy)\n" + D, None, "destroy", A),
    "generic struct": ("generic struct Doc<T>\n    n: T\nend\n", A.replace("Doc", "Doc<i64>") + "    println(a.n)\n", "alloc equal toString area i64 ", A.replace("Doc", "Doc<i64>")),
    "struct implement": (SIZED + D + "implement ZzDoc for Doc\n    fn it(self: *Doc) -> i64\n        return self.n * 100\n    end\nend\n", A + "    println(a.it())\n", "it", A),
    "union": ("union Doc\n    At(i64)\n    Bare\nend\n", "    const u: Doc = Doc.At(4)\n    match u\n        case Doc.At(n) => println(n)\n        case Doc.Bare => println(0)\n    end\n", "At Bare Bare_ toString ", U),
    "enum": ("enum Doc\n    At\n    Up\nend\n", "    println(Doc.Up == Doc.Up)\n", "At toString ", E),
    "machine": ("machine Doc\n    state On\n    state Off terminal\n    on stop: On -> Off\nend\n", M + "    _ = a.stop()\n    println(a.state == Doc.Off)\n", "stop On alloc ", M),
    "resource": ("resource Doc\n    n: i64\nend\nfn Doc_close(self: *Doc)\n    println(\"closed\")\nend\n", Z + "    mut r = Doc.newTracked(&z)\n    r.n = 5\n    println(r.n)\n", "newTracked alloc ", None),
    "resource, owed": ("resource Doc\n    n: i64\nend\n", None, "close", None),
    "protocol": ("protocol Doc\n    fn wide(self: *Self) -> i64\nend\n", None, "wide ", None),
}
SAYS = "\n    println(\"O!\")\n    return "
STAND = {"equal": "(a: *Doc, b: *Doc) -> bool" + SAYS + "false\nend\n", "hash": "(a: *Doc) -> u64" + SAYS + "1\nend\n", "toString": "(a: *Doc, x: *Arena) -> string" + SAYS + "\"hand\"\nend\n",
         "clone": "(a: *Doc, x: *Arena) -> Doc" + SAYS + "Doc { n: 9 }\nend\n", "alloc": "(x: *Arena) -> *Doc" + SAYS + "arenaAllocTyped(x, 1, Doc)\nend\n",
         "destroy": "(self: *Doc)\n    println(\"O!\")\nend\n", "close": "(self: *Doc)\n    println(\"O!\")\nend\n"}
KINDS = ["fn", "fn of it", "stand-in", "generic fn", "generic fn of it", "const", "struct", "generic struct", "enum", "union", "machine", "resource", "protocol", "foreign fn"]


def other(k, ty, m, name):
    """(the declaration `name`, a use of it, the arguments that it takes, those after a receiver), or None."""
    N, inst = name, ty == "generic struct"
    ret = SAYS + "41\nend\n"
    if k == "stand-in":
        return (f"fn {N}" + STAND[m], None, None, None) if m in STAND and not inst else None
    if "of it" in k and ty == "protocol":
        return None
    return {
        "fn": (f"fn {N}(x: i64) -> i64" + ret, f"    println({N}(1))\n", "1", None),
        "fn of it": (f"fn {N}(self: {'*Doc<i64>' if inst else '*Doc'}) -> i64" + ret, None, "&a", ""),
        "generic fn": (f"generic fn {N}<T>(x: T) -> i64" + ret, f"    println({N}<string>(\"x\"))\n", "1", None),
        "generic fn of it": (f"generic fn {N}<T>(self: {'*Doc<T>' if inst else '*Doc'}, y: T) -> i64" + ret, None, "&a, 1", "1"),
        "const": (f"const {N}: i64 = 60\n", f"    println({N} + 1)\n", None, None),
        "struct": (f"struct {N}\n    k: i64\nend\n", f"    const sx = {N} {{ k: 70 }}\n    println(sx.k)\n", None, None),
        "generic struct": (f"generic struct {N}<T>\n    k: T\nend\n", f"    const sx = {N}<i64> {{ k: 71 }}\n    println(sx.k)\n", None, None),
        "enum": (f"enum {N}\n    Aa\n    Bb\nend\n", f"    println({N}.Aa == {N}.Aa)\n", None, None),
        "union": (f"union {N}\n    Aa(i64)\n    Bb\nend\n", f"    const ux: {N} = {N}.Aa(1)\n    match ux\n        case {N}.Aa(q) => println(q)\n        case {N}.Bb => println(0)\n    end\n", None, None),
        "machine": (f"machine {N}\n    state Aa\n    state Bb terminal\n    on go: Aa -> Bb\nend\n", f"    mut mx = {N} {{ state: {N}.Aa }}\n    _ = mx.go()\n    println(mx.state == {N}.Bb)\n", None, None),
        "resource": (f"resource {N}\n    k: i64\nend\nfn {N}_close(self: *{N})\n    println(\"c\")\nend\n", Z + f"    mut rx = {N}.newTracked(&z)\n    rx.k = 5\n    println(rx.k)\n", None, None),
        "protocol": (f"protocol {N}\n    fn zz(self: *Self) -> i64\nend\n", None, None, None),
        "foreign fn": (f"@extern(header: \"<stdlib.h>\", symbol: \"labs\") @frees(none)\nfn {N}(x: i64) -> i64 performs unsafe\nend\n", f"    println({N}(0 - 41))\n", "0 - 41", None),
    }[k]


# ── What the language says ──
FN = {"fn", "fn of it", "foreign fn", "stand-in"}
TPL = {"generic fn", "generic fn of it"}
TY = {"struct", "enum", "union", "machine", "resource"}
WRITTEN = {("union", "At"), ("union", "Bare"), ("union", "Bare_"), ("enum", "At"), ("machine", "On")}
STRUCT = {"struct", "struct derive", "struct Destroy", "struct Destroy, owed", "struct implement"}
OWED = {("struct Destroy, owed", "destroy"), ("resource, owed", "close")}


def made(ty, m):
    """Has the type a function of that name without a declaration of it?"""
    return (ty in STRUCT and m == "alloc" or ty == "struct derive" and m in ("equal", "hash", "toString", "clone") or ty == "struct Destroy" and m == "allocTracked"
            or ty.startswith("resource") and m == "newTracked" or ty == "machine" and m == "stop" or ty == "struct implement" and m == "it")


def refused(ty, m, k):
    """May the two not stand in one directory?"""
    if k == "protocol":
        return (ty, m) in OWED
    if m == "":
        return ty != "protocol" and not (ty == "generic struct" and k in FN)
    if (ty, m) in WRITTEN:
        return True
    if (ty, m) in OWED:
        return k != "stand-in"
    if made(ty, m) and m != "alloc":
        return k not in TPL | {"generic struct"} and not (ty == "struct implement" and k in TY)
    if ty in STRUCT and m in ("alloc", "equal", "hash", "toString", "clone") and k in FN:
        return k != "stand-in"
    return made(ty, m) and k in TY | {"const"}


def who(ty, m, k, form, args, first=""):
    """The answers that are right for a way to write the name: O, the declaration; T, what the type has; -, a refusal. @first is whose the module is, if the other is another's: the "type" or the "declaration"."""
    has = made(ty, m)
    if form == "name<>":
        if k in TPL:
            return "T" if first == "type" and (ty, m) == ("generic struct", "alloc") else "O" if args == "o" else "O-"
        return "-" if (ty, m) != ("generic struct", "alloc") else "T-" if k != "generic struct" else "-"
    if form == "method" and k not in FN | TPL:
        return "T" if has else "-"
    if form == "method" and ty == "generic struct" and k in FN:
        return "-"
    if form == "dot" and first == "declaration" and has and k not in FN | TPL:
        # (A constant or a type is no function of the other module's type.)
        return "T"
    if k in TPL and has and first == "" and m != "alloc" and args == "t":
        # In one module a call that fits the type's function is never the template's in silence.
        return "-"
    if k in TPL and has:
        # A template beside a function that the type has: it answers the calls that fit it alone.
        return "T-" if first == "type" else "O-"
    if first == "type" and has:
        return "T" if args == "t" else "-"
    if k in FN | TPL:
        return "-" if first == "type" and m == "" and ty not in ("generic struct", "protocol") else "O" if args == "o" else "O-"
    return "T" if has and k in ("protocol", "generic struct") else "-"


def expected(rooted, where, ty, m, k, tp, op):
    """(is the pair refused, whose the module is, is the other half seen at all): of a layout, and of which of the two is `pub`."""
    clash, owed = refused(ty, m, k), (ty, m) in OWED
    if where == "beside it":
        # A cleanup that the type's module has to itself is none of a type that others have.
        return clash or not rooted and tp and not op and k == "stand-in" and (owed or m == "destroy" and made(ty, m)), "", True
    # The root's own half has the C name that it is written with, `pub` or not.
    tp, op = tp or rooted and where == "the other far", op or rooted and where == "the type far"
    if where == "the type far":
        # (A stand-in for the cleanup that the other module's type is owed.)
        return owed and not (op and k == "stand-in") or tp and op and clash, "declaration", bool(tp)
    return owed or tp and op and (clash or ty == "struct implement" and k in TPL), "type", bool(op)


def answers(rooted, where, pair, form):
    """`who`, in a layout."""
    ty, m, k, tp, op = pair
    ask, args = form.rsplit(" ", 1)
    _, first, seen = expected(rooted, where, *pair)
    if (ty, m) in WRITTEN:
        return None
    if not seen and first == "declaration":
        return {"o": "O", "t": "O-"}[args] if k in TPL or ask != "name<>" and k in FN else "-"
    if not seen:
        return "T-" if ask == "name<>" and (ty, m) == ("generic struct", "alloc") or ask != "name<>" and made(ty, m) and args == "t" else "-"
    return who(ty, m, k, ask, args, first)


# What the compiler does wrong in the root as well, and is no question of a name's: the
# generated C doesn't compile, or the compiler stops. A generic function that has the
# name of a function the type has, or may have (#2159, #2160), or whose name ends as a
# deriver's or the allocator, and is taken to return what those do; one whose name begins as another
# module's private generic struct (#2158); a generic type's name that is called; and a type
# here beside an imported function of its name.
def known(where, ty, m, k, form):
    if form == "refused":
        return ty == "struct derive" and k in TPL or ty == "generic struct" and m == "alloc" and k in FN | TPL or where == "the other far" and m == "" and k in FN
    return k in TPL and (ty in STRUCT or made(ty, m) or m in ("toString", "alloc", "equal") or ty == "generic struct" and where == "the type far") or ty == "generic struct" and m == "alloc" and k in FN or k == "generic struct"


def unasked(rooted, where, ty, m, k, tp, op):
    return (ty == "struct implement" and k in TY or m == "Bare_" and k == "resource"
            # (`Doc_i64` is the C name of `Doc<i64>` too: that clash is the instance's, no lookup's.)
            or m == "i64" and k not in TPL
            # A `pub` function of a private type gives it away (E_PRIV_LEAK).
            or where == "beside it" and not rooted and op and not tp and k in ("fn of it", "generic fn of it", "stand-in")
            # A type that isn't seen has no function.
            or where == "the type far" and not tp and (k in ("fn of it", "generic fn of it", "stand-in"))
            or where == "the other far" and k in ("fn of it", "generic fn of it", "stand-in"))


# ── Asking ──
def forms(ty, m, k, name):
    """{form: (statements, what follows it in the same function)}: `t` has the arguments of the type's member, `o` the declaration's."""
    F, o, dot = {}, other(k, ty, m, name), "Doc." + name[4:]
    value = TYPE[ty][3] or ""
    if (ty, m) not in WRITTEN:
        pre, plain, after = CALL[m] if m in CALL else (M, "&a", "")
        if "a" in re.findall(r"\w+", plain) and "mut a" in pre:
            pre = pre if m == "equal" and ty.startswith("struct") else value + ("" if m != "equal" else value.replace("mut a", "mut b"))
        keep = lambda e: "    " + ("" if m in ("destroy", "close") else "_ = " if m == "stop" else "const r = ") + e + "\n"
        if pre or "&" not in plain:
            F["name t"] = pre + keep(f"{name}({plain})")
            F["name<> t"] = pre + keep(f"{name}<i64>({plain})")
            if m:
                F["dot t"] = pre + keep(f"{dot}({plain})")
                if after is not None and value:
                    F["method t"] = pre + keep(f"a.{m}({after})")
    if o[2] is not None and (value or "&a" not in o[2]):
        pre = value if "&a" in o[2] else ""
        say = lambda e: f"    println({e})\n" if k == "foreign fn" else f"    const r = {e}\n"
        F["name o"] = pre + say(f"{name}({o[2]})")
        F["name<> o"] = pre + say(f"{name}<i64>({o[2]})")
        if m:
            F["dot o"] = pre + say(f"{dot}({o[2]})")
            if o[3] is not None:
                F["method o"] = pre + say(f"a.{m}({o[3]})")
    return F


CODE = re.compile(r"[A-Z]+_?\w+( [A-Z]+_?\w+)*")
REFUSED = re.compile(r"[A-Z]+_\w+|[A-Z]\d+|gcc|stops|stopped")
PUB = re.compile(r"^(struct|generic|machine|enum|union|protocol|resource|const|fn)\b", re.M)


class Pair:
    def __init__(self, n, where, ty, m, k, tp, op, control):
        # (Where only one order is told, #2162, it is the one that is asked.)
        self.turned = n % 3 == 1 and not (m == "" and k in FN or ty == "struct implement" and k in TPL)
        self.key, self.where, self.control = (ty, m, k, tp, op), where, control
        self.name = ("Zoc_" + m if m else "Zoc") if control else ("Doc_" + m if m else "Doc")
        self.letters = letters = "".join(chr(97 + n // 26 ** i % 26) for i in range(3))
        self.own = lambda s: re.sub(r"(Doc|Zoc)(?![a-z])", lambda g: g.group(1) + letters, s)
        t, o = TYPE[ty][0], other(k, ty, m, self.name)
        self.t = PUB.sub(r"pub \1", t) if tp else t
        self.o = PUB.sub(r"pub \1", o[0]) if op else o[0]
        self.uses = {"the type": TYPE[ty][1], "the other": o[1]}
        # A declaration that its module has to itself is used by nobody elsewhere.
        if where == "the type far" and not tp:
            self.uses["the type"] = None
        if where == "the other far" and not op:
            self.uses["the other"] = None
        if not control:
            self.uses.update(forms(ty, m, k, self.name))
        self.uses = {f: u for f, u in self.uses.items() if u is not None}
        self.said = {}


def program(pairs, rooted, where):
    """The files of @pairs, and of each file whose each line is: (the pair, the form or None for its declarations)."""
    here, far, whose = [], [], {}
    lines = {"here": [], "far": []}

    def put(file, text, p, form):
        for line in p.own(text).splitlines():
            lines[file].append((line, p, form))
    for i, p in enumerate(pairs):
        both = [("far" if where == "the type far" else "here", p.t), ("far" if where == "the other far" else "here", p.o)]
        for file, decl in reversed(both) if p.turned else both:
            put(file, decl, p, None)
    calls = []
    for p in pairs:
        for i, (form, body) in enumerate(p.uses.items()):
            if form in p.said:
                continue
            tag = f"{len(calls)}"
            put("here", f"fn zz{tag}() allocs performs unsafe, stdio\n    println(\"@@{tag}\")\n{body}end\n", p, form)
            calls.append((p, form))
    go = ["pub fn go() allocs performs unsafe, stdio"] + [f"    zz{i}()" for i in range(len(calls))] + ["    println(\"@@end\")", "end"]
    main = ["fn main()", "    go()", "end"]
    text = lambda ls: "\n".join(x[0] if isinstance(x, tuple) else x for x in ls) + "\n"
    files, inside = {}, lines["here"]
    if where != "beside it":
        go[1:1] = ["    seen()"]
        files["d2/m.blz"] = lines["far"] + ["pub fn seen()", "    return", "end"]
        inside = [f'import "{"" if rooted else "../"}d2/m.blz"'] + inside
    if rooted:
        files["main.blz"] = inside + go + main
    else:
        files.update({"d1/m.blz": inside + go, "main.blz": ['import "d1/m.blz"'] + main})
    return files, text, calls


COUNT = itertools.count()


def ask(pairs, rooted, where):
    """Fill `said` of each pair: {form: what it prints, or the codes that refuse it}, with "refused" for the declarations."""
    pairs = list(pairs)
    while True:
        files, text, calls = program(pairs, rooted, where)
        d = f"p{next(COUNT)}"
        for path, ls in files.items():
            os.makedirs(os.path.dirname(f"{d}/{path}"), exist_ok=True)
            with open(f"{d}/{path}", "w") as f:
                f.write(text(ls))
        p = subprocess.run([B, "run", "main.blz", "out.c"], cwd=d, capture_output=True, text=True, errors="replace")
        said, told = p.stdout + p.stderr, {}
        if p.returncode or not os.path.exists(f"{d}/out.c"):
            found = re.findall(r"Error at ([^\n]*?):(\d+): (\w+)([^\n]*)", said)
        else:
            g = subprocess.run(CC + ["out.c", "-o", "x", "-lm", "-lpthread"], cwd=d, capture_output=True, text=True, errors="replace")
            if g.returncode == 0:
                break
            said, found = g.stderr, [(f, n, "gcc", "") for f, n in re.findall(r"^([^\s:]+\.blz):(\d+):\d+: error", g.stderr, re.M)]
        for path, n, code, words in found:
            ls = files.get(os.path.normpath(path), [])
            at = ls[int(n) - 1] if 0 < int(n) <= len(ls) else None
            # (Some refusals name the file that is run: the names in them tell whose they are.)
            of = [q for q in pairs if re.search(rf"[DZ]oc{q.letters}(?![a-z])", words)]
            if isinstance(at, tuple) and (not of or at[1] in of):
                told.setdefault((id(at[1]), at[2]), (at[1], set()))[1].add(code)
                continue
            for q in of[:1]:
                told.setdefault((id(q), None), (q, set()))[1].add(code)
        if not told:
            # Nothing says whose it is: each half by itself, down to one.
            if len(pairs) == 1:
                q, word = pairs[0], "gcc" if "error:" in said else "stops"
                left = [f for f in q.uses if f not in q.said]
                if len(left) < 2:
                    q.said[left[0] if left else "refused"] = word
                    return
                # Each of its forms by itself: what stops the compiler is one of them, or its declarations.
                uses = q.uses
                for f in left:
                    q.uses = {f: uses[f]}
                    ask([q], rooted, where)
                q.uses = uses
                if all(q.said.get(f) == word for f in left):
                    q.said["refused"] = word
                return
            half = len(pairs) // 2
            ask(pairs[:half], rooted, where)
            ask(pairs[half:], rooted, where)
            return
        # Of a pair whose declarations are refused, nothing else is asked.
        for (_, form), (pair, codes) in told.items():
            pair.said["refused" if form is None else form] = " ".join(sorted(codes))
        pairs = [q for q in pairs if "refused" not in q.said]
        if not pairs:
            return
    r = subprocess.run(["./x"], cwd=d, capture_output=True, text=True, timeout=60)
    parts = re.split(r"@@(\d+|end)\n", r.stdout)
    got = {parts[i]: parts[i + 1] for i in range(1, len(parts) - 1, 2)}
    for i, (pair, form) in enumerate(calls):
        pair.said[form] = "|".join(got.get(str(i), "stopped\n").splitlines())


MEMBERS = list(dict.fromkeys(m for t in TYPE.values() for m in t[2].split(" ")))
ROOT = {}
WHERE = [(r, w) for w in ("beside it", "the type far", "the other far") for r in (True, False)]
PART = 1 if "--all" in OPT else 30
BAD, ROWS, asked = [], [], 0
for rooted, where in WHERE:
    cells = []
    for n, (ty, m, k) in enumerate(c for c in itertools.product(TYPE, MEMBERS, KINDS) if c[1] in TYPE[c[0]][2].split(" ")):
        if n % PART and k not in TPL or other(k, ty, m, "Doc") is None:
            continue
        cells += [(ty, m, k, tp, op) for tp in (0, 1) for op in (0, 1) if not unasked(rooted, where, ty, m, k, tp, op) and not (rooted and where == "beside it" and tp != op)]
    for at in range(0, len(cells), 90):
        here = [Pair(n, where, *c, False) for n, c in enumerate(cells[at:at + 90])]
        twin = [Pair(n + 90, where, *c, True) for n, c in enumerate(cells[at:at + 90])]
        # What is to be refused is asked apart: where a declaration is refused, the bodies may not be read.
        sure = [p for p in here if expected(rooted, where, *p.key)[0]]
        for group in (sure, [p for p in here if p not in sure], twin):
            if group:
                ask(group, rooted, where)
        for p, c in zip(here, twin):
            asked += 1
            ty, m, k, tp, op = p.key
            clash, first, seen = expected(rooted, where, *p.key)
            say = lambda what: BAD.append(f"{'the root' if rooted else 'a module'}, {where}: a {'pub ' * tp}{ty} `Doc` and a {'pub ' * op}{k} `{p.name}`: {what}")
            ROWS.append([rooted, where, *p.key, p.said])
            owed = (ty, m) in OWED
            if "refused" in c.said and not owed or any(REFUSED.match(v) for f, v in c.said.items() if f != "refused"):
                say(f"its control doesn't compile: {c.said}")
                continue
            if "refused" in p.said and not CODE.fullmatch(p.said["refused"]):
                if not known(where, ty, m, k, "refused"):
                    say(f"no word of the compiler's: {p.said['refused']}")
                continue
            if clash != ("refused" in p.said):
                say("accepted" if clash else f"refused, {p.said['refused']}")
                continue
            if clash:
                continue
            letters = {}
            for form, got in p.said.items():
                if form in c.said:
                    # A use of one half is the same beside the other, unless the other has its name and is nearer.
                    hidden = m == "" and where != "beside it" or (made(ty, m) or (ty, m) == ("generic struct", "alloc")) and (k in TPL or not seen or first)
                    wrong = ty == "generic struct" and k == "machine" or k in TPL and (m == "equal" or got in ("gcc", "stops")) and known(where, ty, m, k, form)
                    if got != c.said[form] and not hidden and not wrong:
                        say(f"a use of {form} prints {got!r}, and {c.said[form]!r} alone")
                    continue
                want = answers(rooted, where, p.key, form)
                is_ = "-" if CODE.fullmatch(got) else got if REFUSED.match(got) else "O" if "O!" in got or k == "foreign fn" and (got == "41" or not made(ty, m)) else "T"
                # (What a foreign function prints is what is written: of two that fit, nothing tells them apart.)
                is_ = "T" if k == "foreign fn" and is_ == "O" and "T" in (want or "") else is_
                letters[form] = is_
                if want is not None and is_ not in want and not (is_ in ("gcc", "stops") and known(where, ty, m, k, form)):
                    say(f"`{form}` is {is_} ({got}), not {want}")
            # A name is in a module what it is in the root, where a declaration of one directory is the same `pub` or not.
            at = (where, ty, m, k) + ((tp, op) if where != "beside it" else ())
            if rooted:
                ROOT[at] = letters
            # (But for a template beside a function that the type has: the root refuses more of its calls.)
            for form, was in ROOT.get(at, {}).items() if not rooted and not (k in TPL and made(ty, m)) else ():
                if letters[form] != was and was not in ("gcc", "stops"):
                    say(f"`{form}` is {letters[form]} ({p.said[form]}), and {was} in the root")
if "--show" in OPT:
    with open(OPT[OPT.index("--show") + 1], "w") as f:
        f.writelines(json.dumps(r) + "\n" for r in ROWS)
for b in BAD[:40] if "--every" not in OPT else BAD:
    print("FAIL", b)
if BAD:
    sys.exit(f"{len(BAD)} answers of {asked} pairs aren't the language's")
print(f"api module pairs: {asked} pairs answer as the language says, each beside its control")
PY
