#!/usr/bin/env bash
# A `pub` name is never qualified, whatever private name of its module it begins with (#2135).
#
# Each program has a module with a private declaration `Load` (`load` for a function or a
# const) and a `pub` one, `Load_at`, that the module or one that it imports declares. The
# module names both and the root names the `pub` one. Its twin differs in the private name
# alone, `Zoad`, which `Load_at` doesn't begin with. The twin compiles, so the program does,
# and the C is the same but for that name.
#
# A member of a private type is the module's own, a function that the compiler makes for it
# too, and comes before a declaration of that name that another module has: `Load_equal(…)`
# beside a private `@derive(Equal) struct Load` is the derived one, whoever declares a
# `pub generic fn Load_equal`. Each program is held to a twin again, and where the two are in
# one module, or both are `pub`, neither is chosen: the clash is told, where the root tells it.
#
# What the root may not name stays so: the private declaration itself, by any of its spellings.
set -euo pipefail
BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
python3 - "$BLITZC" <<'PY'
import os, re, subprocess, sys
B, BAD, N = sys.argv[1], [], 0

# (what `{P}` is declared as in the module, the lines of a function that use it)
PRIVATE = {
    "generic fn": ("generic fn {p}<T>(x: T) -> T\n    return x\nend\n", "    s = s + {p}<i64>(1) + {p}(2)\n"),
    "fn": ("fn {p}(x: i64) -> i64\n    return x\nend\n", "    s = s + {p}(1)\n"),
    "const": ("const {p}: i64 = 7\n", "    s = s + {p}\n"),
    "struct": ("struct {P}\n    at: i64\n    n: i64 = 2\nend\nfn {P}_twice(v: *{P}) -> i64\n    return v.at * v.n\nend\n",
               "    mut a = {P} {{ at: 3 }}\n    s = s + a.at + a.twice() + {P}.twice(&a)\n"),
    "generic struct": ("generic struct {P}<T>\n    at: T\nend\ngeneric fn {P}_get<T>(v: *{P}<T>) -> T\n    return v.at\nend\n",
                       "    mut a = {P}<i64> {{ at: 3 }}\n    s = s + a.at + a.get()\n"),
    "union": ("union {P}\n    Dot(i64)\n    Bare\nend\n",
              "    const a: {P} = {P}.Dot(4)\n    match a\n        case {P}.Dot(n) => s = s + n\n        case {P}.Bare => s = s + 1\n    end\n"),
    "enum": ("enum {P}\n    One\n    Two\nend\n", "    const a: {P} = {P}.Two\n    match a\n        case {P}.One => s = s + 1\n        case {P}.Two => s = s + 2\n    end\n"),
    "machine": ("machine {P}\n    state On\n    state Off terminal\n    on stop: On -> Off\nend\n",
                "    mut a = {P} {{ state: {P}.On }}\n    if a.state == {P}.On s = s + 1 end\n    _ = a.stop()\n    if a.state == {P}.Off s = s + 2 end\n"),
}
# (what the `pub` one is, a use of it as an i64)
PUBLIC = {
    "fn": ("pub fn {p}_at(x: i64) -> i64\n    return x + 40\nend\n", "{p}_at(1)"),
    "generic fn": ("pub generic fn {p}_at<T>(x: T) -> T\n    return x\nend\n", "{p}_at<i64>(5)"),
    "struct": ("pub struct {P}_at\n    m: i64\nend\npub fn far(x: {P}_at) -> i64\n    return x.m\nend\n", "far({P}_at {{ m: 6 }})"),
    "struct with members": ("pub struct {P}_at\n    m: i64\nend\npub fn {P}_at_of(n: i64) -> {P}_at\n    return {P}_at {{ m: n }}\nend\npub fn {P}_at_size(c: {P}_at) -> i64\n    return c.m\nend\n",
                            "{P}_at.of(7).size()"),
    "generic struct": ("pub generic struct {P}_at<T>\n    m: T\nend\npub fn far(x: {P}_at<i64>) -> i64\n    return x.m\nend\n", "far({P}_at<i64> {{ m: 6 }})"),
    "enum": ("pub enum {P}_at\n    Up\n    Down\nend\npub fn far(x: {P}_at) -> i64\n    if x == {P}_at.Up return 8 end\n    return 9\nend\n", "far({P}_at.Down)"),
    "union": ("pub union {P}_at\n    Up(i64)\n    Down\nend\npub fn far(x: {P}_at) -> i64\n    match x\n        case {P}_at.Up(n) => return n\n        case {P}_at.Down => return 9\n    end\nend\n",
              "far({P}_at.Up(3))"),
    "const": ("pub const {p}_at: i64 = 11\n", "{p}_at"),
}


def fill(text, name):
    """@text with the private name @name; the `pub` one keeps `Load_at`."""
    text = re.sub(r"\{([Pp])\}_at\b", lambda m: ("Load" if m[1] == "P" else "load") + "_at", text)
    text = re.sub(r"\{P\}_at_(of|size)", r"Load_at_\1", text)
    return text.replace("{P}", name).replace("{p}", name.lower()).replace("{{", "{").replace("}}", "}")


def compiled(files):
    global N
    N += 1
    d = f"p{N}"
    for path, text in files.items():
        os.makedirs(os.path.dirname(f"{d}/{path}"), exist_ok=True)
        with open(f"{d}/{path}", "w") as f:
            f.write(text)
    p = subprocess.run([B, "run", "src/main.blz" if "blitz.toml" in files else "main.blz", "out.c"], cwd=d, capture_output=True, text=True)
    try:
        with open(f"{d}/out.c") as f:
            return f.read(), p.stdout + p.stderr
    except OSError:
        return "", p.stdout + p.stderr


def program(priv, pub, where, name):
    decl, use = PRIVATE[priv]
    shown, call = PUBLIC[pub]
    go = "pub fn go() -> i64\n    mut s: i64 = 0\n" + use + f"    return s + {call}\nend\n"
    main = f"\nfn main()\n    println(go() + {call})\nend\n"
    if where == "its own module":
        files = {"d1/m.blz": decl + shown + go, "main.blz": 'import "d1/m.blz"' + main}
    else:
        files = {"d2/m.blz": shown, "d1/m.blz": 'import "../d2/m.blz"\n' + decl + go, "main.blz": 'import "d1/m.blz"\nimport "d2/m.blz"' + main}
    return {k: fill(v, name) for k, v in files.items()}


for priv in PRIVATE:
    for pub in PUBLIC:
        for where in ("its own module", "a module that it imports"):
            want, said = compiled(program(priv, pub, where, "Zoad"))
            what = f"a private {priv} and a `pub` {pub} of {where}"
            if not want:
                BAD.append(f"{what}: the twin is refused:\n{said}")
                continue
            got, said = compiled(program(priv, pub, where, "Load"))
            if not got:
                BAD.append(f"{what} is refused:\n{said}")
            elif got != want.replace("Zoad", "Load").replace("zoad", "load"):
                BAD.append(f"{what}: the C is not the twin's")


def told(name, files, code):
    c, said = compiled(files)
    codes = re.findall(r"Error at [^\n]*?:\d+: (\w+)", said)
    if (codes or ["accepted"]) != code:
        BAD.append(f"{name}: {code} is to be told, and it says:\n{said}")


MOD = "struct Load\n    n: i64\nend\npub fn Load_all() -> i64\n    const l = Load { n: 3 }\n    return l.n\nend\ngeneric fn take<T>(x: T) -> T\n    return x\nend\n"
GO = "pub fn go() -> i64\n    return Load.all() + take<i64>(1) + take(2)\nend\n"
MAIN = 'import "d1/m.blz"\nfn main()\n    println(go())\n{}end\n'
told("a `pub` member of a private type, by its type in its module", {"d1/m.blz": MOD + GO, "main.blz": MAIN.format("")}, ["accepted"])
told("and by its name from the root", {"d1/m.blz": MOD + GO, "main.blz": MAIN.format("    println(Load_all() + Load.all())\n")}, ["accepted"])
told("another module's member of a type of the same name", {
    "d2/m.blz": "pub struct Load\n    k: i64\nend\npub fn Load_all() -> i64\n    return 5\nend\n",
    "d1/m.blz": 'import "../d2/m.blz"\n' + MOD.replace("pub fn Load_all() -> i64\n    const l = Load { n: 3 }\n    return l.n\nend\n", "") + GO,
    "main.blz": MAIN.format("")}, ["E_TYPE_UNRESOLVED", "E_UNKNOWN_FN"])
for call in ("take<i64>(1)", "take(1)"):
    told(f"`{call}` from the root", {"d1/m.blz": MOD + GO, "main.blz": MAIN.format(f"    println({call})\n")}, ["E_PRIVATE"])
told("a name that nothing declares and begins as a private generic's", {"d1/m.blz": MOD + GO, "main.blz": MAIN.format("    println(take_at(1))\n")}, ["E_UNKNOWN_FN"])

# ── What the compiler makes for a private type ──
# (the declarations of the module, lines that use the member by its flat name and by the
# dot, the member's name)
MEMBER = {
    "derived Equal": ("@derive(Equal)\nstruct {P}\n    n: i64\nend\n",
                      "    mut a = {P} {{ n: 3 }}\n    mut b = {P} {{ n: 3 }}\n    if {P}_equal(&a, &b) s = s + 1 end\n    if a.equal(&b) s = s + 2 end\n", "equal"),
    "derived Hash": ("@derive(Hash)\nstruct {P}\n    n: i64\nend\n", "    mut a = {P} {{ n: 3 }}\n    if {P}_hash(&a) == a.hash() s = s + 1 end\n", "hash"),
    "derived Show": ("@derive(Show)\nstruct {P}\n    n: i64\nend\n",
                     "    mut a = {P} {{ n: 3 }}\n    s = s + {P}_toString(&a, ambient).length + a.toString(ambient).length + f\"{{a}}\".length\n", "toString"),
    "derived Clone": ("@derive(Clone)\nstruct {P}\n    n: i64\nend\n", "    mut a = {P} {{ n: 3 }}\n    s = s + {P}_clone(&a, ambient).n + a.clone(ambient).n\n", "clone"),
    "allocator": ("struct {P}\n    n: i64\nend\n", "    const a = {P}_alloc(ambient)\n    const b = {P}.alloc(ambient)\n    s = s + a.n + b.n\n", "alloc"),
    "tracked allocator": ("@derive(Destroy)\nstruct {P}\n    n: i64\nend\nfn {P}_destroy(self: *{P})\n    println(self.n)\nend\n",
                          "    mut own = Arena.new(1024)\n    defer own.destroy()\n    const a = {P}_allocTracked(&own)\n    s = s + a.n\n", "allocTracked"),
    "method of an implement": ("protocol Sized\n    fn area(self: *Self) -> i64\nend\nstruct {P}\n    n: i64\nend\nimplement Sized for {P}\n    fn area(self: *{P}) -> i64\n        return self.n\n    end\nend\n",
                               "    mut a = {P} {{ n: 3 }}\n    s = s + {P}_area(&a) + a.area() + {P}.area(&a)\n", "area"),
    "event": ("machine {P}\n    state On\n    state Off terminal\n    on go: On -> Off\nend\n",
              "    mut a = {P} {{ state: {P}.On }}\n    _ = {P}_go(&a)\n    mut b = {P} {{ state: {P}.On }}\n    _ = b.go()\n    if a.state == {P}.Off and b.state == {P}.Off s = s + 1 end\n", "go"),
}
# (the declaration `{M}` of the other module, a use of it as an i64, one that the module of
# the private type may write as well: a type's name is no function's)
OTHER = {
    "fn": ("pub fn {M}(x: i64) -> i64\n    return x + 40\nend\n", "{M}(1)", ""),
    "generic fn": ("pub generic fn {M}<T>(x: *T) -> i64\n    return 41\nend\n", "{M}<i64>(&k)", ""),
    "generic fn of two": ("pub generic fn {M}<T, U>(x: *T, y: U) -> bool\n    return false\nend\n", "far({M}<i64, i64>(&k, 1))", ""),
    "const": ("pub const {M}: i64 = 11\n", "{M}", ""),
    "struct": ("pub struct {M}\n    m: i64 = 2\nend\npub fn {M}_size(c: {M}) -> i64\n    return c.m\nend\n", "{M}_size({M} {{ m: 6 }})", "    const o: {M} = {M} {{ m: 6 }}\n    const e = {M} {{}}\n    s = s + o.size() + {M}.size(e) + {M}_size(e)\n"),
    "generic struct": ("pub generic struct {M}<T>\n    m: T\nend\npub fn deep(x: {M}<i64>) -> i64\n    return x.m\nend\n", "deep({M}<i64> {{ m: 6 }})", "    const o: {M}<i64> = {M}<i64> {{ m: 6 }}\n    s = s + o.m\n"),
    "enum": ("pub enum {M}\n    Up\n    Down\nend\npub fn deep(x: {M}) -> i64\n    if x == {M}.Up return 8 end\n    return 9\nend\n", "deep({M}.Down)",
             "    match {M}.Down\n        case {M}.Up => s = s + 1\n        case {M}.Down => s = s + 2\n    end\n"),
    "union": ("pub union {M}\n    Up(i64)\n    Down\nend\npub fn deep(x: {M}) -> i64\n    match x\n        case {M}.Up(n) => return n\n        case {M}.Down => return 9\n    end\nend\n", "deep({M}.Up(3))",
              "    const o: {M} = {M}.Up(4)\n    if const {M}.Up(n) = o s = s + n end\n"),
    "protocol": ("pub protocol {M}\n    fn wide(self: *Self) -> i64\nend\nstruct Plank\n    w: i64\nend\nimplement {M} for Plank\n    fn wide(self: *Plank) -> i64\n        return self.w\n    end\nend\n"
                 "pub fn deep() -> i64\n    mut p = Plank {{ w: 6 }}\n    return p.wide()\nend\n", "deep()", ""),
}


APP = '[package]\nname = "app"\nversion = "0.1.0"\nblitz = "0.13"\n\n[deps]\ngreeter = "1.0.0"\n'
LOCK = '[greeter]\nversion = "1.0.0"\nsha256 = "deadbeef"\nsource = "https://example.test/greeter-1.0.0.tar.gz"\n'
GREETER = '[package]\nname = "greeter"\nversion = "1.0.0"\nblitz = "0.13"\n'
HOME = ".blitz/pkg/greeter-1.0.0/"


def member_program(own, other, where, name):
    decl, use, rest = MEMBER[own]
    theirs, call, typed = OTHER[other]
    m = f"Load_{rest}"
    far = "pub fn far(b: bool) -> i64\n    if b return 1 end\n    return 0\nend\n"
    go = "pub fn go() -> i64 allocs\n    mut s: i64 = 0\n" + use + (typed if where == "imported" else "")
    go += ("    s = s + far(true)\n" if where in ("imported", "private there") else "") + "    return s\nend\n"
    main = 'import "d1/m.blz"\nimport "d2/m.blz"\nfn main()\n    mut k: i64 = 1\n    k = k + go()\n    println(k + far(true) + ' + call + ")\nend\n"
    if where == "private there":
        theirs = theirs.replace("pub ", "")
        main = 'import "d1/m.blz"\nfn main()\n    println(go())\nend\n'
        far += "pub fn there() -> i64\n    mut k: i64 = 1\n    k = k + far(true)\n    return k + " + call + "\nend\n"
        go = go.replace("far(true)", "there()")
    if where in ("root", "package"):
        # The root has a private type of that name itself, and declares the other one. (An enum
        # where a struct's own function would be the other one.)
        module = "d1/m.blz" if where == "root" else "greeter/m.blz"
        own_type, price = "struct {P}\n    price: i64\nend\nfn cost(l: {P}) -> i64\n    return l.price\nend\n", "{P} {{ price: 2 }}"
        if rest not in ("area", "go", "allocTracked"):
            own_type, price = "enum {P}\n    Low\n    High\nend\nfn cost(l: {P}) -> i64\n    if l == {P}.Low return 1 end\n    return 2\nend\n", "{P}.High"
        main = f'import "{module}"\n' + own_type + theirs.replace("pub ", "") + far.replace("pub ", "")
        main += "fn main()\n    mut k: i64 = cost(" + price + ")\n    println(k + go() + far(true) + " + call + ")\nend\n"
        files = {"d1/m.blz": decl + go, "main.blz": main}
        if where == "package":
            files = {"blitz.toml": APP, "blitz.lock": LOCK, HOME + "blitz.toml": GREETER, HOME + "m.blz": decl + go, "src/main.blz": main}
        return {k: v.replace("{M}", m).replace("{P}", name).replace("{{", "{").replace("}}", "}") for k, v in files.items()}
    files = {"d2/m.blz": theirs + far, "d1/m.blz": ('import "../d2/m.blz"\n' if where != "elsewhere" else "") + decl + go, "main.blz": main}
    return {k: v.replace("{M}", m).replace("{P}", name).replace("{{", "{").replace("}}", "}") for k, v in files.items()}


for own in MEMBER:
    for other in OTHER:
        for where in ("imported", "elsewhere", "private there", "root", "package"):
            what = f"the {own} of a private type and a {other} of its name, {where}"
            want, said = compiled(member_program(own, other, where, "Zoad"))
            if not want:
                BAD.append(f"{what}: the twin is refused:\n{said}")
                continue
            got, said = compiled(member_program(own, other, where, "Load"))
            if not got:
                BAD.append(f"{what} is refused:\n{said}")
            elif got != want.replace("Zoad", "Load"):
                BAD.append(f"{what}: the C is not the twin's")

# ── Where neither comes first ──
# A state's name is one of its type's, in a module as in the root, whichever of the two is `pub`.
DOOR = "machine Door\n    state On\n    state At terminal\n    on go: On -> At\nend\n"
AT = "union Door_At\n    Bare\n    Some(i64)\nend\n"
ONE = "pub fn one() -> i64\n    return 1\nend\n"
for shape, decls in {"both private": DOOR + AT, "the type `pub`": "pub " + DOOR + AT, "the other `pub`": DOOR + "pub " + AT}.items():
    told(f"a machine's state and a union of its name, {shape}", {"d1/m.blz": decls + ONE, "main.blz": 'import "d1/m.blz"\nfn main()\n    println(one())\nend\n'}, ["E_DUP_MEMBER"])
told("the same in the root", {"main.blz": DOOR + AT + "fn main()\n    println(1)\nend\n"}, ["E_DUP_MEMBER"])
for own in MEMBER:
    decl, use, rest = MEMBER[own]
    decl = decl.replace("{P}", "Load").replace("{{", "{").replace("}}", "}")
    for other in OTHER:
        theirs = OTHER[other][0].replace("{M}", f"Load_{rest}").replace("{{", "{").replace("}}", "}")
        shown = re.sub(r"^(struct|fn|machine|protocol)", r"pub \1", decl, flags=re.M)
        places = {
            "in one module": {"d1/m.blz": decl + theirs + "pub fn go() -> i64\n    return 1\nend\n", "main.blz": 'import "d1/m.blz"\nfn main()\n    println(go())\nend\n'},
            "in the root": {"main.blz": decl + theirs + "fn main()\n    println(1)\nend\n"},
            "in one module, the type `pub` and the other private": {
                "d1/m.blz": shown + theirs.replace("pub ", "") + "pub fn go() -> i64\n    return 1\nend\n", "main.blz": 'import "d1/m.blz"\nfn main()\n    println(go())\nend\n'},
        }
        for seen in ("neither", "the type", "the other", "both"):
            imports = ('import "../x/m.blz"\n' if seen in ("the type", "both") else "") + ('import "../y/m.blz"\n' if seen in ("the other", "both") else "")
            calls = ("    x()\n" if seen in ("the type", "both") else "") + ("    y()\n" if seen in ("the other", "both") else "")
            places[f"each `pub` in a module, and a third sees {seen}"] = {
                "x/m.blz": shown + "pub fn x()\nend\n", "y/m.blz": theirs + "pub fn y()\nend\n",
                "d1/m.blz": imports + "pub fn go() -> i64\n" + calls + "    return 1\nend\n",
                "main.blz": 'import "d1/m.blz"\nimport "x/m.blz"\nimport "y/m.blz"\nfn main()\n    x()\n    y()\n    println(go())\nend\n'}
        for where, files in places.items():
            if own == "method of an implement" and other not in ("fn", "const", "generic struct", "protocol"):
                continue  # (A type is told of by the C compiler, and a generic function in one order only, as in the root.)
            c, said = compiled(files)
            codes = set(re.findall(r"Error at [^\n]*?:\d+: (\w+)", said))
            if other in ("generic struct", "protocol") or other.startswith("generic fn"):
                # (It has no symbol of its name, and stands beside the type's in the root too.)
                if codes:
                    BAD.append(f"the {own} of a type and a {other} of its name, {where}: they are two things, and it says:\n{said}")
            elif not codes & {"E_DUP_GENERATED", "E_DUP_FN", "E_DUP_VAR", "E_STANDIN_SIG"}:
                BAD.append(f"the {own} of a type and a {other} of its name, {where}: the clash is to be told, and it says:\n{said or 'nothing'}")

for b in BAD:
    print("FAIL:", b)
if BAD:
    sys.exit(f"{len(BAD)} failed of {N} programs")
print(f"ok: a `pub` name is kept whatever private name it begins with, and a private type's member is its own ({N} programs)")
PY
