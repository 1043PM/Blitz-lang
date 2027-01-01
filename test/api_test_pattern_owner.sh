#!/usr/bin/env bash
# A type's or const's name in a pattern denotes the file's own declaration
# first, whatever the root or another module declares under that name.
#
# A module's private enum was looked up by the text of `Lvl.High`, which the
# root's `const Lvl` or `enum Lvl` answered for (#2291): the module that was
# right alone was refused in a program that had such a name.
#
# Asserted, end to end (compile, link, run):
#   1. a grid: what the module declares (enum, union, machine, const) x where
#      the pattern stands (an arm, `|`, a guard, `( )`, `if const`, `while const`, a
#      struct pattern's field, an error's kind and its whole enum, a template),
#      and `==` beside them x what declares the name elsewhere (a const of a
#      number or a string, an enum with the same members in another order, an
#      enum with others, a union, a machine, a struct) x where (the root, a file
#      the module doesn't import, `pub` there or not, an application beside a
#      package);
#   2. what stays refused: another file's private name in a pattern, and a
#      member that the module's own enum hasn't and the root's has.
set -euo pipefail

BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(pwd)"
export BLITZ_HOME="$REPO"
# The flags that define what emitted C means (BLZ_CSEM), as every build passes them.
# shellcheck source=tools/cflags.sh
. "$REPO/tools/cflags.sh"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_pattern_owner.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

BLITZC="$BLITZC" REPO="$REPO" CSEM="$BLZ_CSEM" DIR="$DIR" python3 - <<'PY'
import os, re, subprocess, sys

BLITZC, REPO, DIR = os.environ["BLITZC"], os.environ["REPO"], os.environ["DIR"]
LINE = ".".join(re.search(r'Blitz_version[^"]*"([0-9.]+)', open(f"{REPO}/src/pkg.blz").read(), re.S).group(1).split(".")[:2])

# What the module declares as N: its text, the value a pattern meets, a member that it is and one that it isn't.
OWN = {
    "enum": ("enum N\n    Low\n    High\nend\n", "N.High", "N.High", "N.Low"),
    "union": ("union N\n    Low\n    High\n    Big(i64)\nend\n", "N.High", "N.High", "N.Low"),
    "machine": ("machine N\n    state Low\n    state High terminal\n    on up: Low -> High\nend\n", "(N { state: N.High }).state", "N.High", "N.Low"),
    "const": ('const N: string = "abcdefg"\n', "7", "N.length", "1"),
}
# What declares N elsewhere: its text, and an expression that reads it, with its value.
OTHER = {
    "const": ("const N: i64 = 4\n", "N", "4"),
    "string const": ('const N: string = "zz"\n', "N", "zz"),
    "enum": ("enum N\n    High\n    Low\n    Top\nend\n", "N.Top == N.Low", "false"),
    "enum of others": ("enum N\n    Red\n    Blue\nend\n", "N.Red == N.Red", "true"),
    "union": ("union N\n    Red(i64)\n    Low\nend\nfn read_N(l: N) -> i64\n    match l\n        case N.Red(n) => return n\n        case N.Low => return 5\n    end\nend\n", "read_N(N.Low)", "5"),
    "machine": ("machine N\n    state Off\n    state Low terminal\n    on z: Off -> Low\nend\n", "(N { state: N.Off }).state == N.Low", "false"),
    "struct": ("struct N\n    High: i64\nend\n", "(N { High: 6 }).High", "6"),
}

def positions(own):
    """Each position's body, which returns 7, with the helpers it needs."""
    _, value, yes, no = OWN[own]
    ty = {"enum": "N", "union": "N", "const": "i64"}.get(own)
    rest = {"const": "        case _ => return 1\n", "union": "        case N.Big(n) => return n\n"}.get(own, "")
    k = f"    mut k = {value}\n"
    out = {
        "an arm": ("", f"{k}    match k\n        case {no} => return 2\n        case {yes} => return 7\n{rest}    end\n"),
        "`|`": ("", f"{k}    match k\n        case {no} | {yes} => return 7\n{rest}    end\n"),
        "a guard": ("", f"{k}    match k\n        case {no} if one() == 1 => return 2\n        case {yes} if one() == 2 => return 3\n        case {yes} if one() == 1 => return 7\n        case _ => return 1\n    end\n"),
        "( )": ("", f"{k}    match k\n        case ({no}) => return 2\n        case _ => return 7\n    end\n"),
        "if const": ("", f"{k}    if const {yes} = k return 7 end\n    return 1\n"),
        "while const": ("", f"{k}    while const {yes} = k\n        return 7\n    end\n    return 1\n"),
    }
    if own != "union":
        out["=="] = ("", f"{k}    if k == {yes} return 7 end\n    return 1\n")
    if own in ("enum", "const"):
        out["a field"] = (f"struct HasN\n    k: {ty}\n    n: i64\nend\n", f"    match HasN {{ k: {value}, n: 1 }}\n        case HasN {{ k: {no} }} => return 2\n        case HasN {{ k: {yes} }} => return 7\n        case _ => return 1\n    end\n")
    if own in ("enum", "union"):
        out["a template"] = (f"generic fn pick_N<T>(x: T, k: N) -> i64\n    match k\n        case {no} => return 2\n        case {yes} => return 7\n{rest}    end\nend\n", f"    return pick_N<i64>(1, {value})\n")
    if own == "enum":
        fails = 'fn fails_N(n: i64) -> Result<i64>\n    if n > 1 return Error(N.Low, "low") end\n    return Error(N.High, "high")\nend\n'
        out["an error's kind"] = (fails, "    match fails_N(1)\n        case Error(N.Low) => return 2\n        case Error(N.High) => return 7\n        case _ => return 1\n    end\n")
        out["an error's enum"] = ("", "    match fails_N(1)\n        case Error(N) => return 7\n        case _ => return 1\n    end\n")
    return out

def write(root, files):
    for name, text in files.items():
        path = f"{root}/{name}"
        os.makedirs(os.path.dirname(path), exist_ok=True)
        open(path, "w").write(text)

def compiled(root, main):
    r = subprocess.run([BLITZC, "run", main, "out.c"], cwd=root, env={**os.environ, "BLITZ_HOME": REPO}, capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr

bad = []
def check(cond, what):
    if not cond: bad.append(what)

module, other, reads, rows, seen = "fn one() -> i64\n    return 1\nend\n", "", "", [], []
for own in OWN:
    for els in OTHER:
        name = f"Lvl{len(seen):02}"
        seen.append(name)
        named = lambda t: re.sub(r"\bN\b|(?<=Has)N\b|(?<=_)N\b", name, t)
        module += named(OWN[own][0])
        other += named(OTHER[els][0])
        reads += f"    println({named(OTHER[els][1])})\n"
        for i, (where, (helpers, body)) in enumerate(positions(own).items()):
            module += named(helpers) + f"pub fn go_{name}_{i}() -> i64\n{named(body)}end\n"
            rows.append((f"go_{name}_{i}", f"{own} | {where} | {els}"))
want = ["7"] * len(rows) + [OTHER[e][2] for _ in OWN for e in OTHER]
asks = "".join(f"    println({fn}())\n" for fn, _ in rows)

SHOWN = re.sub(r"^(const|enum|union|machine|struct|fn)\b", r"pub \1", other, flags=re.M)
HOME = ".blitz/pkg/greeter-1.0.0"
TOML = '[package]\nname = "{}"\nversion = "1.0.0"\nblitz = "' + LINE + '"\n'
PLACES = {
    "root": ("main.blz", {"d1/m.blz": module, "main.blz": f'import "d1/m.blz"\n{other}fn main()\n{asks}{reads}end\n'}),
    "a file it doesn't import": ("main.blz", {"d1/m.blz": module, "d2/m.blz": f"{other}pub fn others()\n{reads}end\n", "main.blz": f'import "d1/m.blz"\nimport "d2/m.blz"\nfn main()\n{asks}    others()\nend\n'}),
    "a file it doesn't import, `pub`": ("main.blz", {"d1/m.blz": module, "d2/m.blz": f"{SHOWN}pub fn others()\n{reads}end\n", "main.blz": f'import "d1/m.blz"\nimport "d2/m.blz"\nfn main()\n{asks}    others()\nend\n'}),
    "an application": ("src/main.blz", {
        "blitz.toml": TOML.format("app") + '\n[deps]\ngreeter = "1.0.0"\n',
        "blitz.lock": '[greeter]\nversion = "1.0.0"\nsha256 = "deadbeef"\nsource = "https://example.test/greeter-1.0.0.tar.gz"\n',
        f"{HOME}/blitz.toml": TOML.format("greeter"), f"{HOME}/m.blz": module,
        "src/main.blz": f'import "greeter/m.blz"\n{other}fn main()\n{asks}{reads}end\n'}),
}
for i, (place, (main, files)) in enumerate(PLACES.items()):
    root = f"{DIR}/p{i}"
    write(root, files)
    code, said = compiled(root, main)
    if code != 0:
        bad.append(f"{place}: refused\n" + "\n".join([l for l in said.splitlines() if "Error at" in l][:12]))
        continue
    g = subprocess.run(["gcc", *os.environ["CSEM"].split(), "-I", f"{REPO}/lib", "out.c", "-o", "app", "-lm", "-lpthread", "-w"], cwd=root, capture_output=True, text=True)
    if g.returncode != 0:
        bad.append(f"{place}: gcc rejected the C: {g.stderr[:400]}")
        continue
    got = subprocess.run(["./app"], cwd=root, capture_output=True, text=True).stdout.split("\n")[:-1]
    check(len(got) == len(want), f"{place}: {len(got)} lines, not {len(want)}")
    for (g1, w1, what) in zip(got, want, [r[1] for r in rows] + ["what the other file reads"] * len(want)):
        check(g1 == w1, f"{place}: {what}: {g1}, not {w1}")

ENUM = "enum Lvl\n    Low\n    High\nend\n"
GO = "pub fn go() -> i64\n    return 7\nend\n"
def asks_for(pattern, value="3", head="fn main()"):
    return f"{head}\n    const k = {value}\n    match k\n        case {pattern} => println(1)\n        case _ => println(2)\n    end\nend\n"
IMPORT = 'import "d1/m.blz"\n'
CALL = "fn main()\n    go()\nend\n"
REFUSED = [
    ("the importer names the module's enum", {"d1/m.blz": ENUM + GO, "main.blz": IMPORT + asks_for("Lvl.High")}, "main.blz:5: E_ARM_UNKNOWN"),
    ("the importer names the module's const", {"d1/m.blz": 'const Lvl: string = "abc"\n' + GO, "main.blz": IMPORT + asks_for("Lvl.length")}, "main.blz:5: E_ARM_UNKNOWN"),
    ("a module names the root's enum", {"d1/m.blz": asks_for("Lvl.High", head="pub fn go()"), "main.blz": IMPORT + ENUM + CALL}, "d1/m.blz:4: E_NOT_IMPORTED"),
    ("a module names the root's const", {"d1/m.blz": asks_for("Lvl.length", head="pub fn go()"), "main.blz": IMPORT + 'const Lvl: string = "abc"\n' + CALL}, "d1/m.blz:4: E_PRIVATE"),
    ("a member that the root's enum has", {"d1/m.blz": ENUM + asks_for("Lvl.Top", "Lvl.High", "pub fn go()"), "main.blz": IMPORT + "enum Lvl\n    Top\nend\n" + CALL}, "d1/m.blz:8: E_UNKNOWN_MEMBER: enum 'Lvl' has no member 'Top'."),
]
for i, (what, files, says) in enumerate(REFUSED):
    root = f"{DIR}/r{i}"
    write(root, files)
    code, said = compiled(root, "main.blz")
    said = " ".join(said.split())
    check(code != 0 and says in said, f"{what}: not `{says}` but {said[:300]}")

if bad:
    print("FAIL:", *bad[:20], sep="\n  ")
    sys.exit(1)
print(f"PASS: {len(rows)} patterns in {len(PLACES)} programs, {len(REFUSED)} refused")
PY
