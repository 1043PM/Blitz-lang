#!/usr/bin/env bash
# A name in a package module denotes what it denotes in the root (#2135, #2173).
#
# A module's private names are qualified in the emitted C, so the compiler decides at each
# place of a module what a name there is. Three oracles hold that decision to the language:
#
#   the root     the same declarations in the root module are accepted or refused alike;
#   a new name   a binding (a parameter, a local, a payload, …) that is given a name that
#                nothing else has changes neither the verdict nor what the program prints;
#   the owner    each declaration prints a number of its own.
#
# 1. Every binding there is, by the name of each kind of declaration that its module sees,
#    read in an expression and in a pattern; the two that have no node (`self` in an event's
#    clauses, `result` in an `ensure`); and a state's name in a clause, which binds nothing.
# 2. Every place a type's name stands in, for an import's type that has the name of a
#    function that the compiler makes for a private type of the module.
# 3. A name left of a dot, by who declares it.
# 4. The target of a `trace`, which is a declaration.
# 5. What is seen: another file of the module, two imports with one name, the prelude's
#    names, and a private name of the root. (Two declarations with one name:
#    test/api_test_module_pairs.sh.)
# 6. The names that the C output has already, which the root alone can't have.
# 7. A template that has the name of the allocator that the compiler makes for a struct.
# 8. A dot after a private type's name, for a function that another module declares.
set -euo pipefail
BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
python3 - "$BLITZC" "$REPO/lib" <<'PY'
import itertools, os, re, subprocess, sys
B, LIB, BAD, N = sys.argv[1], sys.argv[2], [], itertools.count()
CC = ["gcc", "-O0", "-w", "-fwrapv", "-ffp-contract=off", "-I", LIB]


def program(files, run=True):
    """(verdict, what it says): the sorted codes of a refusal, or what the program prints."""
    d = f"p{next(N)}"
    for path, text in files.items():
        os.makedirs(os.path.dirname(f"{d}/{path}"), exist_ok=True)
        with open(f"{d}/{path}", "w") as f:
            f.write(text)
    p = subprocess.run([B, "run", "main.blz", "out.c"], cwd=d, capture_output=True, text=True)
    said = p.stdout + p.stderr
    if p.returncode or not os.path.exists(f"{d}/out.c"):
        return ("refused", tuple(sorted(re.findall(r"Error at [^\n]*?:\d+: (\w+)", said)))), said
    g = subprocess.run(CC + (["out.c", "-o", "x", "-lm", "-lpthread"] if run else ["-fsyntax-only", "out.c"]), cwd=d, capture_output=True, text=True)
    if g.returncode:
        return ("gcc refuses", ()), g.stderr[:600]
    if not run:
        return ("accepted", ()), ""
    r = subprocess.run(["./x"], cwd=d, capture_output=True, text=True, timeout=30)
    return ("accepted", tuple(r.stdout.split()) + (r.returncode,)), r.stdout + r.stderr


def each(jobs, judge):
    for job in jobs:
        BAD.extend(judge(*job))


def module(decls, body, imported="", other=""):
    """The two programs of one text: it is module d1's, and it is the root's."""
    text = decls + "pub fn go() allocs\n" + body + "end\n"
    imp = 'import "%sd2/m.blz"\n' if imported else ""
    far = {"d2/m.blz": imported} if imported else {"d2/m.blz": other} if other else {}
    also = 'import "d2/m.blz"\n' if other else ""
    say = "    far_away()\n" if other else ""
    return ({"d1/m.blz": (imp % "../" if imp else "") + text, "main.blz": 'import "d1/m.blz"\n' + also + "fn main()\n    go()\n" + say + "end\n", **far},
            {"main.blz": (imp % "" if imp else "") + also + text + "fn main()\n    go()\n" + say + "end\n", **far})


# ── 1. Bindings ──
# (declarations, statements), with {B} for the bound name. A string is read by no pattern:
# gcc refuses a local one there, in the root as in a module.
TAKES = "fn takes_s(s: string) -> i64\n    return s.length\nend\nfn takes_i(n: i64) -> i64\n    return n\nend\n"
BINDER = {
    "a parameter": ("fn b1({B}: string) -> i64\n    require {B}.length > 0\n    ensure result == {B}.length * 2\n    return {B}.length + takes_s({B})\nend\nfn b17({B}: i64) -> i64\n    match 2\n        case {B} => println(\"is\")\n        case _ => println(\"no\")\n    end\n    return takes_i({B})\nend\n", "    println(b1(\"ab\"))\n    println(b17(2))\n"),
    "a parameter of a generic": ("generic fn b2<T>({B}: Vec<T>) -> i64\n    return {B}.length + 1\nend\n", "    mut v2: Vec<i64> = Vec.new(ambient, 2)\n    v2.push(1)\n    println(b2<i64>(v2))\n"),
    "a parameter of a closure": ("fn b3(f: fn(i64) -> i64) -> i64\n    return f(20)\nend\n", "    println(b3(fn({B}: i64) -> i64\n        match 20\n            case {B} => return {B} + 1\n            case _ => return 0\n        end\n    end))\n    println(b3(fn({B}: i64) -> i64\n        return {B} + takes_i({B})\n    end))\n"),
    "a `const`": ("fn b16(f: fn(i64) -> bool) -> bool\n    return f(6)\nend\n", "    if true\n        const {B} = \"xyz\"\n        println({B}.length + takes_s({B}))\n    end\n    if true\n        const {B}: i64 = 6\n        match 6\n            case 9 | {B} => println(\"is\")\n            case _ => println(\"no\")\n        end\n        println(b16(fn(n: i64) -> bool\n            match n\n                case {B} ..= 7 => return true\n                case _ => return false\n            end\n        end))\n    end\n"),
    "a `mut`": ("", "    if true\n        mut {B}: i64 = 5\n        {B} = {B} + 1\n        println({B})\n        if const {B} = 6 println(\"is\") end\n        while const {B} = 6\n            {B} = 7\n        end\n        println({B})\n    end\n"),
    "a `for`": ("", "    for {B} in 0 .. 2\n        println({B} + 30)\n        match 1\n            case {B} => println(\"is\")\n            case _ => println(\"no\")\n        end\n    end\n"),
    "a `with arena`": ("", "    with arena(4096) as {B}\n        println(String.fromInt(&{B}, 1234).length)\n    end\n"),
    "a destructure": ("struct B8\n    p: i64\n    q: i64\nend\n", "    if true\n        const b8 = B8 {{ p: 8, q: 9 }}\n        const {{ p: {B}, q }} = b8\n        println({B} * 10 + q)\n        match b8\n            case B8 {{ p: ({B} + 0), q: 9 }} => println(\"is\")\n            case _ => println(\"no\")\n        end\n    end\n"),
    "a payload": ("union B9\n    Some(i64)\n    None\nend\n", "    const b9: B9 = B9.Some(4)\n    match b9\n        case B9.Some({B}) if {B} > 3 =>\n            println({B})\n            match 4\n                case {B} => println(\"is\")\n                case _ => println(\"no\")\n            end\n        case B9.Some({B}) => println(0 - {B})\n        case B9.None => println(0)\n    end\n"),
    "a payload of two variants": ("union E9\n    A(i64)\n    B(i64)\nend\n", "    const e9: E9 = E9.B(7)\n    match e9\n        case E9.A({B}) | E9.B({B}) if {B} > 6 =>\n            if const {B} = 7 println({B}) end\n        case _ => println(0)\n    end\n"),
    "an error": ("enum K8\n    One\nend\nfn e8() -> Result<i64, K8>\n    return Error(K8.One, \"abc\")\nend\n", "    match e8()\n        case Ok({B}) => println({B})\n        case Error(K8.One, {B}) =>\n            println({B}.length)\n    end\n"),
    "an `if const`": ("union B10\n    Some(i64)\n    None\nend\n", "    const b10: B10 = B10.Some(41)\n    if const B10.Some({B}) = b10\n        println({B} + 1)\n        if const {B} = 41 println(\"is\") end\n    end\n"),
    "a pattern's field": ("struct B11\n    p: i64\n    q: i64\nend\n", "    const b11 = B11 {{ p: 11, q: 2 }}\n    match b11\n        case B11 {{ p: {B}, q: 2 }} =>\n            println({B} + 100)\n            if const {B} = 11 println(\"is\") end\n        case _ => println(0)\n    end\n"),
    "a field, in an invariant": ("struct B12\n    {B}: i64\n    invariant {B} > 1\nend\n", "    const b12 = B12 {{ {B}: 12 }}\n    println(b12.{B})\n"),
    "an event's parameter": ("machine B13\n    state On\n    state Off terminal\n    on stop({B}: i64): On -> Off\n        require {B} > 2\n    end\nend\n", "    mut b13 = B13 {{ state: B13.On }}\n    _ = b13.stop(3)\n    println(b13.state == B13.Off)\n"),
    "a composition's participant": ("machine B14\n    state Open\n    state Shut terminal\n    on shut: Open -> Shut\nend\nmachine C14\n    state Free\n    state Held terminal\n    on hold: Free -> Held\nend\n"
                                    "compose D14({B}: B14, lock: C14)\n    invariant not ({B}.Open and lock.Held)\n    on hold: lock.Free -> lock.Held when {B}.Shut\nend\n",
                                    "    mut b14 = D14 {{ {B}: B14 {{ state: B14.Open }}, lock: C14 {{ state: C14.Free }} }}\n    _ = b14.{B}.shut()\n    println(b14.{B}.state == B14.Shut)\n"),
}
# (the module's declarations, an import's, a use that says whose it is, one before it)
DOC = "struct Doc\n    n: i64\nend\n"
SIZED = "protocol Sized\n    fn it(self: *Self) -> i64\nend\n" + DOC + "implement Sized for Doc\n    fn it(self: *Doc) -> i64\n        return self.n * 100\n    end\nend\n"
OWNER = {
    "a private fn": ("fn Doc_it(n: i64) -> i64\n    return n + 1000\nend\n", "", "Doc_it(1)", ""),
    "a private generic fn": ("generic fn Doc_it<T>(n: T) -> T\n    return n\nend\n", "", "Doc_it<i64>(1001)", ""),
    "a private const": ("const Doc_it: i64 = 1002\n", "", "Doc_it", ""),
    "a private type's method": (SIZED, "", "Doc_it(&d0)", "    mut d0 = Doc { n: 3 }\n"),
    "a private struct": ("struct Doc_it\n    k: i64\nend\nfn k_of(x: Doc_it) -> i64\n    return x.k\nend\n", "", "k_of(Doc_it { k: 1003 })", ""),
    "a `pub` fn": ("pub fn Doc_it(n: i64) -> i64\n    return n + 1004\nend\n" + DOC, "", "Doc_it(1)", ""),
    "an import's fn": (DOC, "pub fn Doc_it(n: i64) -> i64\n    return n + 1005\nend\n", "Doc_it(1)", ""),
    "an import's const": (DOC, "pub const Doc_it: i64 = 1006\n", "Doc_it", ""),
    "an import's struct": (DOC, "pub struct Doc_it\n    k: i64\nend\npub fn k_of(x: Doc_it) -> i64\n    return x.k\nend\n", "k_of(Doc_it { k: 1007 })", ""),
    "a private type's method, and an import's fn": (SIZED, "pub fn Doc_it(n: i64) -> i64\n    return n\nend\npub fn aside() -> i64\n    return 1\nend\n", "Doc_it(&d0) + aside()", "    mut d0 = Doc { n: 3 }\n"),
}


# (An error's name begins with a small letter, so its owners' do.)
SMALL = "an error"


def bound(owner, names, bind):
    decls, far, use, first = OWNER[owner]
    if names == [SMALL]:
        decls, far, use, bind = (t.replace("Doc_it", "doc_it") for t in (decls, far, use, bind))
        bind = bind.replace("Fresh", "fresh")
    say = f"    println({use})\n"
    inner = "".join(BINDER[b][1] + say for b in names)
    fill = lambda t: t.replace("{B}", bind).replace("{{", "{").replace("}}", "}")
    return module(TAKES + decls + fill("".join(BINDER[b][0] for b in names)), first + say + fill(inner), far)


def judge_bound(owner, names):
    mod, root = bound(owner, names, "Doc_it")
    new, _ = bound(owner, names, "Fresh")
    what = f"{names[0] if len(names) == 1 else 'every binding'} by the name of {owner}"
    run = len(names) > 1
    (got, said), (want, _), (same, why) = program(mod, run), program(root, run), program(new, run)
    if same[0] != "accepted":
        return [f"{what}: the twin with a new name is {same}:\n{why}"]
    # (An import's fn of that name isn't beside the root's own.)
    bad = [] if got == want or "and an import's" in owner else [f"{what}: {got} in a module and {want} in the root:\n{said}"]
    # (A binding by a type's name is refused, whatever module it is in.)
    if "struct" not in owner and got != same:
        bad.append(f"{what}: {got}, and {same} by a new name:\n{said}")
    if "struct" in owner and got[0] != "refused" and names[0] not in ("a field, in an invariant", "a composition's participant"):
        bad.append(f"{what}: E_TYPE_VALUE_NAME is to be told, and it is {got}")
    return bad


each([(o, [b]) for o in OWNER for b in BINDER if b != SMALL or "type" not in o and "struct" not in o], judge_bound)
each([(o, [b for b in BINDER if b != SMALL]) for o in OWNER if "struct" not in o], judge_bound)

# A name that the language binds, and has no node: (what holds it, how it is used).
FIXED = {
    "`result` in an `ensure`": ("result", "fn f17() -> i64\n    ensure result == 2\n    return 2\nend\nfn g17(f: fn() -> i64) -> i64\n    return f()\nend\n", "    println(f17())\n    println(g17(fn() -> i64\n        ensure result == 3\n        return 3\n    end))\n"),
    "`self` in an event's clauses": ("self", "machine B18\n    state On\n    state Off terminal\n    on stop(n: i64): On -> Off\n        require self.state == B18.On\n        ensure self.state == B18.Off\n    end\nend\n", "    mut b18 = B18 { state: B18.On }\n    _ = b18.stop(3)\n    println(b18.state == B18.Off)\n"),
}


def judge_fixed(what, owner, far):
    name, decls, body = FIXED[what]
    own, _, use, _ = OWNER[owner]
    own = own.replace("Doc_it", name)
    use = f"    println({use.replace('Doc_it', name)})\n"
    text = (decls, use + body, "pub " + own) if far else (own + decls, use + body)
    mod, root = module(*text)
    (got, said), (want, _), (alone, why) = program(mod), program(root), program(module(decls, body)[0])
    if alone[0] != "accepted":
        return [f"{what}, alone: {alone}:\n{why}"]
    # (What the declaration itself prints is the first line.)
    if got == want and got[0] == "accepted" and got[1][1:] == alone[1]:
        return []
    return [f"{what}, by the name of {owner}{' of an import' if far else ''}: {got} in a module, {want} in the root, and {alone} alone:\n{said}"]


each([(w, o, far) for w in FIXED for o in ("a private fn", "a private generic fn", "a private const") for far in (False, True)], judge_fixed)

# A machine's states bind nothing: in its clauses their names are the module's, or an import's.
STATE = ("machine B19\n    state {S}\n    state Off terminal\n    on stop(n: i64): {S} -> Off\n        require n < {USE}\n    end\nend\n",
         "    mut b19 = B19 { state: B19.{S} }\n    _ = b19.stop(3)\n    println(b19.state == B19.Off)\n")


def judge_state(owner):
    decls, far, use, _ = OWNER[owner]
    say = lambda t, s: t.replace("{S}", s).replace("{USE}", use)
    make = lambda s: module(decls + say(STATE[0], s), say(STATE[1], s), far)
    (got, said), (want, _), (twin, why) = (program(p) for p in (make("Doc_it")[0], make("Doc_it")[1], make("Fresh")[0]))
    if twin[0] != "accepted":
        return [f"a state, beside {owner}: the twin with a new name is {twin}:\n{why}"]
    return [] if got == want == twin else [f"a clause of an event that reads {owner}, which has a state's name: {got} in a module, {want} in the root, and {twin} by a new name:\n{said}"]


each([(o,) for o in OWNER if "method" not in o], judge_state)

# ── 2. A type's name ──
# (an import's type, the module's declarations, its statements)
KIND = {
    "struct": "pub struct {T}\n    k: i64 = 5\nend\npub fn mk(k: i64) -> {T}\n    return {T} { k: k }\nend\npub fn {T}_size(x: {T}) -> i64\n    return x.k + 50\nend\n",
    "enum": "pub enum {T}\n    Up\n    Down\nend\npub fn mk(k: i64) -> {T}\n    if k > 0 return {T}.Up end\n    return {T}.Down\nend\n",
    "union": "pub union {T}\n    Up(i64)\n    Down\nend\npub fn mk(k: i64) -> {T}\n    return {T}.Up(k)\nend\n",
    "machine": "pub machine {T}\n    state On\n    state Off terminal\n    on stop: On -> Off\nend\npub fn mk(k: i64) -> i64\n    return k\nend\n",
    "generic struct": "pub generic struct {T}<A>\n    k: A\nend\npub generic fn {T}_make<A>(k: A) -> {T}<A>\n    return {T}<A> { k: k }\nend\npub fn mk(k: i64) -> i64\n    return k\nend\n",
}
PLACE = {
    "a parameter": ("struct", "fn f(x: {T}) -> i64\n    return x.k\nend\n", "    println(f(mk(3)))\n"),
    "a pointer parameter": ("struct", "fn f(x: *{T}) -> i64\n    return x.k\nend\n", "    mut a = mk(3)\n    println(f(&a))\n"),
    "a result": ("struct", "fn f() -> {T}\n    return mk(4)\nend\n", "    println(f().k)\n"),
    "a Result": ("struct", "fn f() -> Result<{T}>\n    return Ok(mk(4))\nend\n", "    match f()\n        case Ok(v) => println(v.k)\n        case Error(_) => println(0)\n    end\n"),
    "a field": ("struct", "struct H\n    x: {T}\nend\n", "    const h = H { x: mk(6) }\n    println(h.x.k)\n"),
    "a Vec": ("struct", "", "    mut v: Vec<{T}> = Vec.new(ambient, 2)\n    v.push(mk(8))\n    println(v[0].k)\n"),
    "a local": ("struct", "", "    const a: {T} = mk(7)\n    println(a.k)\n"),
    "a literal": ("struct", "", "    println(mk(1).k)\n    const a = {T} { k: 7 }\n    println(a.k)\n"),
    "a literal that spreads": ("struct", "", "    const a = {T} { ...mk(9) }\n    println(a.k)\n"),
    "a literal in an `alloc`": ("struct", "", "    const a = alloc {T} { k: 7 }\n    println(a.k + mk(1).k)\n"),
    "a pattern": ("struct", "", "    const a = mk(7)\n    match a\n        case {T} { k: 7 } => println(1)\n        case _ => println(2)\n    end\n"),
    "a type argument": ("struct", "generic fn same<A>(x: A) -> A\n    return x\nend\n", "    println(same<{T}>(mk(2)).k)\n"),
    "a closure": ("struct", "fn f(g: fn({T}) -> i64) -> i64\n    return g(mk(5))\nend\n", "    println(f(fn(x: {T}) -> i64\n        return x.k\n    end))\n"),
    "a payload": ("struct", "union U\n    One({T})\n    Two\nend\n", "    const u: U = U.One(mk(5))\n    match u\n        case U.One(x) => println(x.k)\n        case U.Two => println(0)\n    end\n"),
    "an event's parameter": ("struct", "machine M\n    state On\n    state Off terminal\n    on stop(x: {T}): On -> Off\n        require x.k > 0\n    end\nend\n", "    mut m = M { state: M.On }\n    _ = m.stop(mk(5))\n    println(m.state == M.Off)\n"),
    "a function of the type, by the dot": ("struct", "", "    println({T}.size(mk(5)))\n"),
    "a function of the type, by a value": ("struct", "", "    println(mk(5).size())\n"),
    "a function of the type, by its name": ("struct", "", "    println({T}_size(mk(5)))\n"),
    "its allocator": ("struct", "", "    const a = {T}.alloc(ambient)\n    println(a.k + mk(1).k)\n"),
    "an `implement`": ("struct", "protocol Wide\n    fn wide(self: *Self) -> i64\nend\nimplement Wide for {T}\n    fn wide(self: *{T}) -> i64\n        return self.k * 2\n    end\nend\n", "    mut a = mk(5)\n    println(a.wide())\n"),
    "a member": ("enum", "", "    println({T}.Down == mk(0))\n"),
    "a member's pattern": ("enum", "", "    match mk(1)\n        case {T}.Up => println(1)\n        case {T}.Down => println(2)\n    end\n"),
    "a set of errors": ("enum", "fn f() -> Result<i64, {T}>\n    return Error({T}.Down, \"ab\")\nend\n", "    match f()\n        case Ok(v) => println(v)\n        case Error({T}.Down) => println(4)\n        case Error({T}.Up) => println(5)\n    end\n    println(mk(1) == {T}.Up)\n"),
    "a variant": ("union", "", "    const u: {T} = {T}.Up(6)\n    if const {T}.Up(n) = u println(n) end\n    if const {T}.Up(n) = mk(7) println(n) end\n"),
    "a variant's pattern": ("union", "", "    match mk(6)\n        case {T}.Up(n) => println(n)\n        case {T}.Down => println(0)\n    end\n"),
    "a state": ("machine", "", "    mut m = {T} { state: {T}.On }\n    _ = m.stop()\n    println(m.state == {T}.Off)\n    println(mk(1))\n"),
    "a participant's type": ("machine", "machine O\n    state Free\n    state Held terminal\n    on hold: Free -> Held\nend\ncompose J(a: {T}, b: O)\n    invariant not (a.On and b.Held)\n    on hold: b.Free -> b.Held when a.Off\nend\n",
                             "    mut j = J { a: {T} { state: {T}.On }, b: O { state: O.Free } }\n    _ = j.a.stop()\n    println(j.a.state == {T}.Off)\n    println(mk(1))\n"),
    "a generic type": ("generic struct", "fn f(x: {T}<i64>) -> i64\n    return x.k\nend\n", "    println(f({T}<i64> { k: 6 }) + mk(1))\n"),
    "a function of a generic type": ("generic struct", "", "    const a: {T}<i64> = {T}_make<i64>(6)\n    println(a.k + mk(1))\n"),
}


def judge_place(what, private):
    kind, decls, body = PLACE[what]
    fill = lambda t, n: t.replace("{T}", n)
    make = lambda n: module(private + fill(decls, n), "    const own = Doc.alloc(ambient)\n    println(own.n)\n" + fill(body, n), fill(KIND[kind], n))
    want, why = program(make("Plank")[0])
    got, said = program(make("Doc_alloc")[0])
    if want[0] != "accepted":
        return [f"{what}: the twin is {want}:\n{why}"]
    return [] if got == want else [f"{what} of an import's {kind} `Doc_alloc`, beside a private `Doc`: {got}, and {want} by another name:\n{said}"]


each([(w, DOC) for w in PLACE], judge_place)

# ── 3. Left of a dot ──
FAR = "pub struct Doc_alloc\n    k: i64\nend\npub fn Doc_alloc_mk(k: i64) -> Doc_alloc\n    return Doc_alloc { k: k }\nend\n"
AWAY = FAR + "pub fn far_away()\n    println(99)\nend\n"
CONST = 'const Doc_alloc: string = "abcd"\n'
OWN = "struct Doc_alloc\n    k: i64\nend\nfn Doc_alloc_mk(k: i64) -> Doc_alloc\n    return Doc_alloc { k: k + 1 }\nend\n"
LEFT = {
    "a constant of the module": (CONST, "", "", "Doc_alloc.length", ("accepted", ("4", 0))),
    "a constant of the module, and a type in a module that isn't imported": (CONST, "", AWAY, "Doc_alloc.length", ("accepted", ("4", "99", 0))),
    "a constant of the module, and an import's type": (CONST, FAR + "pub fn aside() -> i64\n    return 1\nend\n", "", "Doc_alloc.length + aside()", ("accepted", ("5", 0))),
    "a type of the module": (OWN, "", "", "Doc_alloc.mk(5).k", ("accepted", ("6", 0))),
    "an import's type, and a private type's function": (DOC, FAR, "", "Doc_alloc.mk(5).k", ("accepted", ("5", 0))),
    "a private type's function, and a type in a module that isn't imported": (DOC, "", AWAY, "Doc_alloc.length", ("refused", ("E_NOT_IMPORTED",))),
    "a private type's function, and an import's constant": (DOC, 'pub const Doc_alloc: string = "x"\npub fn aside() -> i64\n    return 1\nend\n', "", "Doc_alloc.length + aside()", ("accepted", ("2", 0))),
}
for what, (decls, imported, other, use, want) in LEFT.items():
    got, said = program(module(decls, f"    println({use})\n", imported, other)[0])
    if got != want:
        BAD.append(f"left of a dot, {what}: {want} is to come, and it is {got}:\n{said}")

# What hides an import's name is told where its use fails.
got, said = program(module(DOC, "    println(Doc_alloc(1))\n", "pub fn Doc_alloc(n: i64) -> i64\n    return n\nend\n")[0])
for part in ("`Doc_alloc` is `Doc.alloc` here", "It hides the `Doc_alloc` of d2/m.blz"):
    if got[0] != "refused" or part not in said:
        BAD.append(f"a hidden import: the message is to say {part!r}, and it says:\n{said}")

# ── 4. The target of a `trace` ──
TARGET = {
    "machines": ("machine {T}\n    state On\n    state Off terminal\n    on stop: On -> Off\nend\n", "    mut t = {T} { state: {T}.On }\n    _ = t.stop()\n"),
    "contracts": ("fn {T}(n: i64) -> i64\n    require n > 0\n    return n\nend\n", "    println({T}(4))\n"),
}
ELSEWHERE = {
    "nothing": "",
    "a machine": "machine Doc\n    state Ajar\n    state Gone terminal\n    on go: Ajar -> Gone\nend\n",
    "a struct": DOC,
    "a fn": "fn Doc(n: i64) -> i64\n    return n\nend\n",
    "a const": "const Doc: i64 = 4\n",
}


def judge_target(mode, beside):
    decl, use = TARGET[mode]
    make = lambda n: module(f"trace {mode} {n}\n" + decl.replace("{T}", n), use.replace("{T}", n))[0]
    here, twin = make("Doc"), make("Fresh")
    here["main.blz"] += ELSEWHERE[beside]
    (got, said), (want, why) = program(here), program(twin)
    # (What is traced goes to stderr.)
    if want[0] != "accepted" or '"Fresh"' not in why:
        return [f"trace {mode}: the twin with a new name is {want}:\n{why}"]
    return [] if got == want and said == why.replace("Fresh", "Doc") else [f"trace {mode} Doc in a module, beside {beside} of the root: {got}:\n{said}and by a new name {want}:\n{why}"]


each([(m, b) for m in TARGET for b in ELSEWHERE], judge_target)

# ── 5. What is seen ──
# A file's own module comes first, then what its types have, then the `pub` names of others.
# A name of a file of the module that isn't imported is told of, and one that is private to
# another module, the root's too, is E_PRIVATE and nothing else, in every place.
def files_of(where, parts, body, use="", decls=""):
    """The program whose asking file is @body's, in a module or in the root: @parts are ({path: text}, is it of the asking module)."""
    here = "d1/" if where == "a module" else ""
    out, imports, others = {}, "", ""
    for path, (text, seen) in parts.items():
        beside = path.startswith("b")
        out[(here if beside else "") + path] = text + f"pub fn ends_{path[0]}()\n    return\nend\n"
        if seen:
            imports += f'import "{"" if beside else "../" if here else ""}{path}"\n'
            use += f"    ends_{path[0]}()\n"
        else:
            others += f'import "{(here if beside else "") + path}"\n'
    out[here + "a.blz"] = imports + decls + "pub fn go() allocs\n" + use + body + "end\n"
    last = "".join(f"    ends_{p[0]}()\n" for p, (_, seen) in parts.items() if not seen)
    out["main.blz"] = f'import "{here}a.blz"\n' + others + "fn main()\n    go()\n" + last + "end\n"
    return out


FN = ("fn foo(x: i64) -> i64\n    return x + {n}\nend\n", "    println(foo(1))\n")
GENERIC = ("generic fn foo<T>(x: T) -> i64\n    return 7\nend\n", "    println(foo<i64>(1))\n")
BOX = ("struct Foo\n    k: i64\nend\n", "    println((Foo { k: 4 }).k)\n")
CONST = ("const foo: i64 = 60\n", "    println(foo)\n")
SEEN = {}
for what, (decl, use) in {"a function": FN, "a type": BOX, "a constant": CONST, "a generic function": GENERIC}.items():
    for pub in ("", "pub "):
        own = pub + decl.replace("{n}", "1")
        SEEN[f"{pub}{what} of a file of the module that isn't imported"] = ({"b.blz": (own, False)}, use, "", "E_NOT_IMPORTED")
        SEEN[f"{pub}{what} of such a file, and a `pub` one that is imported"] = ({"b.blz": (own, False), "d2/m.blz": ("pub " + decl.replace("{n}", "2"), True)}, use, "", "E_NOT_IMPORTED" if not pub else None)
TWO = lambda a, b: {"d2/m.blz": ("pub " + a.replace("{n}", "1"), True), "e2/m.blz": ("pub " + b.replace("{n}", "2"), True)}
SEEN["a function that two imported files have"] = (TWO(FN[0], FN[0]), FN[1], "", "E_DUP_FN")
SEEN["a type that two imported files have"] = (TWO(BOX[0], BOX[0]), BOX[1], "", "E_DUP_TYPE")
SEEN["a function and a generic one of two imported files"] = (TWO(FN[0], GENERIC[0]), FN[1], "", "E_DUP_FN")
SEEN["a constant and a generic function of two imported files"] = (TWO(CONST[0], GENERIC[0]), CONST[1] + GENERIC[1], "", ("60", "7"))
SEEN["a private constant of the module and an imported generic function"] = ({"d2/m.blz": ("pub " + GENERIC[0], True)}, CONST[1] + GENERIC[1], CONST[0], ("60", "7"))
SEEN["a `String_trim` that is imported, beside the prelude's"] = ({"d2/m.blz": ("pub fn String_trim(s: string) -> i64\n    return 3\nend\n", True)}, "    println(1)\n", "", "E_DUP_FN")
for what, (parts, body, decls, want) in SEEN.items():
    # (Beside an imported `pub` one, the root's own is a second declaration of its name.)
    for where in ("a module", "the root")[:1 if "such a file" in what else 2] if want else ():
        got, said = program(files_of(where, parts, body, decls=decls))
        if got != (("accepted", want + (0,)) if isinstance(want, tuple) else ("refused", got[1])) or isinstance(want, str) and want not in got[1]:
            BAD.append(f"{what}, in {where}: {got}, not {want}:\n{said}")
# A private name of the prelude's is the module's own.
for decl, use, want in (("fn String_trim(s: string) -> i64\n    return 3\nend\n", 'String_trim(" x ") + " x ".trim()', "6"), ("struct Vec\n    k: i64\nend\n", "(Vec { k: 4 }).k", "4")):
    (got, said), (root, why) = (program(p) for p in module(decl, f"    println({use})\n"))
    if got != ("accepted", (want, 0)) or root[0] != "refused":
        BAD.append(f"{decl.split(chr(10))[0]}: {got} in a module, {root} in the root:\n{said}{why}")
# A call with a dot is a function's: a constant of that name is passed over for what an import has.
FAR_DOC = "pub " + DOC + "pub fn Doc_area(d: *Doc) -> i64\n    return 7\nend\n"
for what, (decls, use, want) in {
        "an import's type": ("const Doc_alloc: i64 = 4\nconst Doc_area: i64 = 5\n", "    mut a = Doc.alloc(ambient)\n    println(a.n + Doc_alloc)\n    println(Doc.area(a) + a.area() + Doc_area)\n", ("4", "19")),
        "a private type": ('import "std/path.blz"\nstruct Path\n    n: i64\nend\nconst Path_join: i64 = 4\n', '    println(Path.join(ambient, "a", "b"))\n    println(Path_join)\n', ("a/b", "4"))}.items():
    got, said = program(module(decls, use, imported="" if "std/" in decls else FAR_DOC)[0])
    if got != ("accepted", want + (0,)):
        BAD.append(f"a constant named as a function of {what}, and the function by a dot: {got}, not {want}:\n{said}")
# (what the root declares, the module's declarations, its use)
PRIVATE = {
    "a function": (FN[0], "", FN[1]), "a generic function": (GENERIC[0], "", GENERIC[1]), "a constant": (CONST[0], "", "    println(foo + 1)\n"),
    "a type": (BOX[0], "", BOX[1]), "a type in a signature": (BOX[0], "fn w(q: *Foo) -> i64\n    return 1\nend\n", "    println(1)\n"),
    "an enum": ("enum Foo\n    Up\nend\n", "", "    println(Foo.Up == Foo.Up)\n"),
    "a function, by a dot": ("fn Foo_x(n: i64) -> i64\n    return n\nend\n", "", "    println(Foo.x(1))\n"),
    "a method": ("fn Shape_area(s: *Shape) -> i64\n    return 1\nend\n", "pub struct Shape\n    k: i64\nend\n", "    mut s = Shape { k: 1 }\n    println(s.area())\n"),
    "a protocol": ("protocol Foo\n    fn it(self: *Self) -> i64\nend\n", "pub struct Box\n    k: i64\nend\nimplement Foo for Box\n    fn it(self: *Box) -> i64\n        return 1\n    end\nend\n", "    println(1)\n"),
}
for what, (decl, decls, use) in PRIVATE.items():
    got, said = program({"d1/m.blz": decls + "pub fn go()\n" + use + "end\n", "main.blz": 'import "d1/m.blz"\n' + decl.replace("{n}", "1") + "fn main()\n    go()\nend\n"})
    if got[0] != "refused" or set(got[1]) != {"E_PRIVATE"}:
        BAD.append(f"{what} that is private to the root, in a module: {got}:\n{said}")

# A `pub` cleanup of a private type is written: what is told of it is the leak.
LEAK = module("@derive(Destroy)\n" + DOC + "pub fn Doc_destroy(self: *Doc)\n    println(self.n)\nend\n", "    println(1)\n")
for where, files in zip(("a module", "the root"), LEAK):
    got, said = program(files)
    if got != ("refused", ("E_PRIV_LEAK",)):
        BAD.append(f"a `pub` cleanup of a private type, in {where}: {got}:\n{said}")

# ── 6. The C output's own names ──
OWNED = {"const main: i64 = 1\n": "main", "struct File\n    n: i64\nend\nfn n_of(f: File) -> i64\n    return f.n\nend\n": "n_of(File { n: 1 })", "const Vec_i64: i64 = 1\n": "Vec_i64", "fn StringBuilder(n: i64) -> i64\n    return n\nend\n": "StringBuilder(1)"}
for decl, use in OWNED.items():
    text = "    const v: Vec<i64> = Vec.new(ambient, 1)\n    println(v.length + " + use + ")\n"
    (got, said), (want, _) = (program(p) for p in module(decl, text))
    if got != ("accepted", ("1", 0)) or want[0] != "refused":
        BAD.append(f"{decl.split(chr(10))[0]}: {got} in a module and {want} in the root:\n{said}")

# ── 7. A template beside the allocator that the compiler makes ──
# A call with type arguments is the template's, whichever of the two is `pub`, and so is a call
# without them that fits it. Who sees the struct and not the template has the allocator.
PUB_DOC, MAKER = "pub " + DOC, "generic fn Doc_alloc<T>(x: T) -> i64\n    return 1\nend\n"
PUB_GENERIC = "pub generic struct Doc<T>\n    n: T\nend\n"
GO_ONE = "pub fn go() -> i64\n    return Doc_alloc<i64>(7)\nend\n"
TYPED, UNTYPED = "    println(Doc_alloc<i64>(4))\n", "    println(Doc.alloc(ambient).n)\n    println(Doc_alloc(ambient).n)\n"
CALLED = "    println(Doc_alloc(4) + Doc.alloc(5))\n"
IMPORT = 'import "%sd%d/m.blz"\n'
MAIN = "%sfn main()\n    println(go())\n%send\n"
WITH_TEMPLATE = {
    "the module's private template beside its `pub` struct, and the importer's allocator": (
        {"d1/m.blz": PUB_DOC + MAKER + GO_ONE, "main.blz": IMPORT % ("", 1) + MAIN % ("", UNTYPED)}, ("1", "0", "0")),
    "the same, and the importer's own template": (
        {"d1/m.blz": PUB_DOC + MAKER + GO_ONE, "main.blz": IMPORT % ("", 1) + MAIN % (MAKER.replace("return 1", "return 2"), TYPED)}, ("1", "2")),
    "the module's `pub` template beside its private struct": (
        {"d1/m.blz": DOC + "pub " + MAKER + GO_ONE, "main.blz": IMPORT % ("", 1) + MAIN % ("", TYPED)}, ("1", "1")),
    "an import's template beside the module's private struct": (
        {"d2/m.blz": "pub " + MAKER, "d1/m.blz": IMPORT % ("../", 2) + DOC + "pub fn go() -> i64 allocs\n" + TYPED + UNTYPED + "    return 5\nend\n",
         "main.blz": IMPORT % ("", 1) + MAIN % ("", "")}, ("1", "0", "0", "5")),
    "the module's private template beside its `pub` struct, called without type arguments": (
        {"d1/m.blz": PUB_DOC + MAKER + "pub fn go() -> i64\n" + CALLED + "    return 5\nend\n", "main.blz": IMPORT % ("", 1) + MAIN % ("", "")}, ("2", "5")),
    "the module's private template beside an import's struct": (
        {"d2/m.blz": PUB_DOC, "d1/m.blz": IMPORT % ("../", 2) + MAKER + "pub fn go() -> i64\n    const d = Doc { n: 1 }\n" + TYPED + CALLED + "    return d.n\nend\n",
         "main.blz": IMPORT % ("", 1) + MAIN % ("", "")}, ("1", "2", "1")),
    "the module's private template beside its `pub` generic struct": (
        {"d1/m.blz": PUB_GENERIC + MAKER.replace("(x: T)", "(x: *Arena)").replace("return 1", "return 7") + "pub fn go() -> i64 allocs\n    println(Doc_alloc<i64>(ambient))\n    return 5\nend\n",
         "main.blz": IMPORT % ("", 1) + MAIN % ("", "    println((Doc<i64> { n: 3 }).n)\n    println(Doc_alloc<i64>(ambient).n)\n")}, ("7", "5", "3", "0")),
}
for what, (files, prints) in WITH_TEMPLATE.items():
    got, said = program(files)
    if got != ("accepted", prints + (0,)):
        BAD.append(f"{what}: {got}, not {prints}:\n{said}")

# A template beside a function that the type has, whichever of the two is `pub` and first in the text. A call by
# the template's name is the template's, and the map asks the type's. One with a dot that fits the type's is refused.
HAS = {
    "a method": ("protocol Sized\n    fn it(self: *Self) -> i64\nend\n{t}struct Doc\n    n: i64\nend\nimplement Sized for Doc\n    fn it(self: *Doc) -> i64\n        return 300\n    end\nend\n", "it"),
    "a derived function": ("@derive(Equal, Hash)\n{t}struct Doc\n    n: i64\nend\n", "hash"),
}
MAP = """    mut m: HashMap<Doc, i64> = HashMap.new(ambient, 8)
    m.insert(Doc { n: 1 }, 10)
    m.insert(Doc { n: 2 }, 11)
    mut s: HashSet<Doc> = HashSet.new(ambient, 8)
    s.insert(Doc { n: 1 })
    println(f"{m.length} {m.get(Doc { n: 2 }) ?? 0} {s.contains(Doc { n: 1 })} {s.contains(Doc { n: 2 })}")
"""
for what, (decl, rest) in HAS.items():
    for t, o, par in itertools.product(("", "pub "), ("", "pub "), ("T", "*T")):
        twice = o + f"generic fn Doc_{rest}<T>(x: {par}) -> i64\n    return 50\nend\n"
        for text in (decl.format(t=t) + twice, twice + decl.format(t=t)):
            # (Of a template and a method one order is told of, #2162.)
            if rest == "it" and text.startswith(twice):
                continue
            typed = f"    println(Doc_{rest}<i64>(7))\n" if par == "T" else f"    mut w: i64 = 7\n    println(Doc_{rest}<i64>(&w))\n    mut a = Doc {{ n: 3 }}\n    println(Doc_{rest}(&a))\n"
            maps = MAP if rest == "hash" else ""
            for where, files in zip(("a module", "the root"), module(('import "std/hashset.blz"\n' if maps else '') + text, maps + typed)):
                got, said = program(files)
                if got != ("accepted", (("2", "11", "true", "false") if maps else ()) + ("50",) * (1 if par == "T" else 2) + (0,)):
                    BAD.append(f"{what} of a {t}type and a {o}template of its name on a {par}, in {where}: {got}:\n{said}")
            for use in (f"a.{rest}()",) + ((f"Doc.{rest}(&a)",) if par == "*T" else ()):
                for where, files in zip(("a module", "the root"), module(text, f"    mut a = Doc {{ n: 3 }}\n    println({use})\n")):
                    got, said = program(files)
                    if got != ("refused", ("E_TARG_CTX",)):
                        BAD.append(f"`{use}` beside {what} of a {t}type and a {o}template of its name on a {par}, in {where}: {got}:\n{said}")

# An instance is named from its declaration, whatever type of the module has the name that the template's begins with.
FAR_BX = "pub generic struct Bx<T>\n    n: T\nend\npub generic fn Bx_mk<T>(x: T) -> T\n    return x\nend\npub generic fn Bx_of<T>(b: *Bx<T>) -> T\n    return b.n\nend\npub fn far_bx() -> Bx<i64>\n    return Bx<i64> { n: 6 }\nend\n"
for own, lit in (("struct Bx\n    k: i64\nend\n", "Bx { k: 3 }"), ("generic struct Bx<T>\n    k: T\nend\n", "Bx<i64> { k: 3 }")):
    uses = f"    const d = {lit}\n    println(Bx_mk<i64>(3))\n    println(Bx.mk(4))\n    const f = far_bx()\n    println(Bx_of<i64>(&f))\n    println(f.of())\n    println(d.k)\n"
    got, said = program(module(own, uses, imported=FAR_BX)[0])
    if got != ("accepted", ("3", "4", "6", "6", "3", 0)):
        BAD.append(f"a private `{own.split(chr(10))[0]}` and an import's templates on its own `Bx<T>`: {got}:\n{said}")
# And of whoever calls a template: the root, and a module that has nothing private.
for kind in ("generic struct Bx<T>", "struct Bx"):
    far = f"{kind}\n    k: {'T' if '<' in kind else 'i64'}\nend\npub generic fn Bx_mk<T>(x: T) -> T\n    return x\nend\n"
    calls = "    println(Bx_mk<i64>(3))\n    println(Bx_mk(4))\n    println(Bx.mk(5))\n"
    for files in ({"d1/m.blz": far, "main.blz": f'import "d1/m.blz"\nfn main()\n{calls}end\n'},
                  {"d1/m.blz": far, "d2/m.blz": f'import "../d1/m.blz"\npub fn go()\n{calls}end\n', "main.blz": 'import "d2/m.blz"\nfn main()\n    go()\nend\n'}):
        got, said = program(files)
        if got != ("accepted", ("3", "4", "5", 0)):
            BAD.append(f"a template that is named after a module's private `{kind}`, called from {'the root' if len(files) == 2 else 'another module'}: {got}:\n{said}")
# (#2158: the template is the root's, and the struct that its name begins with a module's private one.)
got, said = program({"d1/m.blz": "generic struct Gate<T>\n    v: T\nend\npub fn go() -> i64\n    const g = Gate<i64> { v: 1 }\n    return g.v\nend\n",
                     "main.blz": 'import "d1/m.blz"\ngeneric fn Gate_mk<T>(x: T, n: i64) -> i64\n    return n + 1\nend\nfn main()\n    println(go() + Gate_mk<i64>(5, 1))\nend\n'})
if got != ("accepted", ("3", 0)):
    BAD.append(f"the root's template that is named after a module's private generic struct: {got}:\n{said}")
for name, head, put, out in (("Vec", "", "v.push(4)", "v[0]"), ("Deque", 'import "std/deque.blz"\n', "v.pushBack(4)", "v.length")):
    got, said = program(module(f"{head}generic struct {name}<T>\n    k: T\nend\n", f"    const d = {name}<i64> {{ k: 3 }}\n    mut v = {name}_new<i64>(ambient, 2)\n    {put}\n    println({out})\n    println(d.k)\n")[0])
    if got != ("accepted", ("4" if name == "Vec" else "1", "3", 0)):
        BAD.append(f"a private `generic struct {name}<T>` and `{name}_new<i64>(…)` of std/: {got}:\n{said}")

# ── 8. A dot of a private type, for a function that another module declares ──
# (its text, a member of its own and what that prints)
OWN_KIND = {
    "struct": ("struct {P}\n    k: i64\nend\n", "({P} {{ k: 3 }}).k", "3"),
    "generic struct": ("generic struct {P}<T>\n    k: T\nend\n", "({P}<i64> {{ k: 3 }}).k", "3"),
    "enum": ("enum {P}\n    Aa\n    Bb\nend\n", "{P}.Aa == {P}.Bb", "false"),
    "union": ("union {P}\n    Aa\n    Bb\nend\nfn at_of(p: {P}) -> i64\n    match p\n        case {P}.Aa => return 1\n        case {P}.Bb => return 2\n    end\nend\n", "at_of({P}.Bb)", "2"),
    "machine": ("machine {P}\n    state Aa\n    state Bb terminal\n    on turn: Aa -> Bb\nend\n", "({P} {{ state: {P}.Aa }}).state == {P}.Bb", "false"),
    "protocol": ("protocol {P}\n    fn k(self: *Self) -> i64\nend\n", "1", "1"),
}
STD = 'import "std/path.blz"\n'
PICK = "pub generic fn Far_pick<T>(x: T) -> T\n    return x\nend\npub fn Far_twice(n: i64) -> i64\n    return n * 2\nend\n"
for kind, (decl, own, prints) in OWN_KIND.items():
    for name, head, uses, far, want in (
            ("Path", STD, 'Path.join(ambient, "a", "b"); "a" |> Path.join(ambient, "c"); Path.basename(ambient, "a/d")', "", ("a/b", "a/c", "d")),
            ("Far", "", "Far.pick(4); Far_pick<i64>(5); Far.twice(3); Far_twice(4)", PICK, ("4", "5", "6", "8"))):
        body = "".join(f"    println({u})\n" for u in uses.split("; ") + [own.format(P=name)])
        for where, files in zip(("a module", "the root"), module(head + decl.format(P=name), body, imported=far)):
            got, said = program(files)
            if got != ("accepted", want + (prints, 0)):
                BAD.append(f"a private {kind} `{name}` and functions of its name's from an import, in {where}: {got}, not {want + (prints,)}:\n{said}")
    # Whatever types of that name the program's other modules have, and for a file of the prelude, which needs no import.
    for name, head, uses, far, want in (
            ("Path", STD, 'Path.join(ambient, "a", "b"); "a" |> Path.join(ambient, "c"); Path_basename(ambient, "a/d")', "pub struct Path\n    z: i64\nend\n", ("a/b", "a/c", "d")),
            ("File", "", 'File.exists(ambient, "/no/such") ?? true; File_exists(ambient, "/no/such") ?? true', "pub struct Aside\n    z: i64\nend\n", ("false", "false"))):
        body = "".join(f"    println({u})\n" for u in uses.split("; ") + [own.format(P=name)])
        got, said = program(module(head + decl.format(P=name), body, "", far + "pub fn far_away()\n    println(99)\nend\n")[0])
        if got != ("accepted", want + (prints, "99", 0)):
            BAD.append(f"a private {kind} `{name}` and functions of its name's from std/, beside another module's types: {got}, not {want + (prints,)}:\n{said}")
    # One that the file doesn't import, and one of the module's own first.
    for where, files in zip(("a module", "the root"), module(decl.format(P="Path"), '    println(Path.join(ambient, "a", "b"))\n')):
        got, said = program(files)
        if got[0] != "refused" or "E_NOT_IMPORTED" not in got[1]:
            BAD.append(f"a private {kind} `Path` and a function that the file doesn't import, in {where}: {got}:\n{said}")
    mine = STD + decl.format(P="Path") + "fn Path_join(n: i64) -> i64\n    return n\nend\n"
    got, said = program(module(mine, '    println(Path.join(5))\n    println(Path.basename(ambient, "a/d"))\n')[0])
    if got != ("accepted", ("5", "d", 0)):
        BAD.append(f"a private {kind} `Path` with a `Path_join` of the module's own: {got}:\n{said}")

for b in BAD:
    print("FAIL:", b)
if BAD:
    sys.exit(f"{len(BAD)} failed, of {next(N)} programs")
print(f"ok: a name in a module is what it is in the root ({next(N)} programs)")
PY
