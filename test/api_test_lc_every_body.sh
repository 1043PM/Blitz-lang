#!/usr/bin/env bash
#
# Every body has an answer (docs/ai/IDIOMS.md, "A body the checker can't follow — L021"):
#   - a body with a finding is told wherever it stands, by every command: uncalled, imported, in a generic that nothing
#     instantiates, in a contract, an event, a cleanup. One of std/ is told where the program names it, in a copy of std/ as in
#     this one (a path is no proof), and by `verify` of its file (test/api_test_std_named.sh);
#   - one that can't be followed is told by `verify` and `cert`, which are asked about the text, whatever reaches it;
#     and by `run` where a root reaches it: `main`, a `test`, and each `pub` function of a program with no `main`.
# The grid is a wrong function put in 21 places, of four kinds, and its safe twin.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_every_body.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
REPO="$REPO" BLITZC="$BLITZC" TMP="$TMP" python3 - <<'PY'
import os, re, shutil, subprocess, sys
REPO, BLITZC, TMP = os.environ["REPO"], os.environ["BLITZC"], os.environ["TMP"]
ENV = {k: v for k, v in os.environ.items() if not k.startswith("BLITZ_")} | {"BLITZ_HOME": REPO}
bad = []

def ask(d, mode, f, home=REPO):
    a = [BLITZC, mode, f] + (["/dev/null"] if mode == "run" else [])
    r = subprocess.run(a, cwd=d, env=ENV | {"BLITZ_HOME": home}, capture_output=True, text=True, timeout=120)
    out = r.stdout + r.stderr
    codes = sorted(set(re.findall(r"\b(L\d{3}|E_[A-Z_]+): ", out)))
    return ("ok" if r.returncode == 0 else " ".join(codes) or f"exit {r.returncode}"), out

def want(what, got, wanted):
    if got[0] != wanted:
        bad.append(f"{what}: {got[0]}, expected {wanted}\n    " + "\n    ".join(got[1].splitlines()[:3]))

# What is wrong with `bad`: nothing; a read after its arena's reset (L015); the address of a local handed back (L015); a free
# inside a text that is being built, which isn't followed (L021).
KIND = {
    "ok": 'fn bad(k: i64) -> i64\n    mut a = Arena.new(64)\n    const n: i64 = "q".concat(&a, "r").count("q")\n    a.destroy()\n    return n + k\nend\n',
    "read": 'fn bad(k: i64) -> i64\n    mut a = Arena.new(64)\n    const s: string = "q".concat(&a, "r")\n    a.reset()\n    const n: i64 = s.count("q")\n    a.destroy()\n    return n + k\nend\n',
    "frame": 'struct Fr\n    v: i64\nend\nfn at(k: i64) -> *Fr\n    mut f: Fr = Fr { v: k }\n    const p: *Fr = &f\n    return p\nend\nfn bad(k: i64) -> i64\n    const p: *Fr = at(k)\n    return p.v\nend\n',
    "unj": 'fn wipe(a: *Arena) -> i64\n    a.reset()\n    return 1\nend\nfn bad(k: i64) -> i64\n    mut a2 = Arena.new(64)\n    defer a2.destroy()\n    const s: string = f"n = {wipe(&a2)} and more"\n    return s.length + k\nend\n',
}
M = "fn main()\n    println(1)\nend\n"
T = 'test "one"\n    assertEq(1, 1)?\nend\n'
# Place: (its text, does a root reach `bad` there?). @ is the declarations of the kind, # the call of `bad`, `pub@` them with
# a `pub fn bad`.
PLACE = {
    "called": ("@fn main()\n    println(#)\nend\n", True),
    "uncalled": ("@" + M, False),
    "uncalled, pub": ("pub@" + M, False),
    "uncalled group": ("@fn r1(n: i64) -> i64\n    if n == 0 return # end\n    return r2(n - 1)\nend\nfn r2(n: i64) -> i64\n    return r1(n)\nend\n" + M, False),
    "imported, uncalled": ('import "util.blz"\nfn main()\n    println(fine(1))\nend\n', False),
    "a generic with no instance": ("@generic fn ge<T>(x: T) -> T\n    println(#)\n    return x\nend\n" + M, False),
    "a closure in an uncalled function": ("@fn ap(f: fn(i64) -> i64) -> i64\n    return f(1)\nend\nfn un() -> i64\n    return ap(fn(x: i64) -> i64 return x + # end)\nend\n" + M, False),
    "a require": ("@fn c(n: i64) -> i64\n    require n < # + 100\n    return n\nend\n" + M, False),
    "an ensure": ("@fn c(n: i64) -> i64\n    ensure result < # + 100\n    return n\nend\n" + M, False),
    "an invariant": ("@struct Iv\n    v: i64\n    invariant v < # + 100\nend\n" + M, False),
    "an event": ("@machine Do\n    state Op\n    state Of terminal\n    on fin(k: i64): Op -> Of\n        require k < # + 100\n    end\nend\n" + M, False),
    "a cleanup": ("@@derive(Destroy)\nstruct Rs\n    n: i64\nend\nfn Rs_destroy(self: *Rs)\n    println(#)\nend\n" + M, False),
    "a to_str": ("@struct Pt\n    x: i64\nend\nfn Pt_toString(self: *Pt, arena: *Arena) -> string\n    return String.fromInt(arena, #)\nend\n" + M, False),
    "a protocol's method": ("@struct Pt\n    x: i64\nend\nprotocol Me\n    fn size(self: *Self) -> i64\nend\nimplement Me for Pt\n    fn size(self: *Pt) -> i64\n        return self.x + #\n    end\nend\n" + M, False),
    "a task": ("@fn wk(n: i64)\n    println(n + #)\nend\nfn un(a: *Arena) performs sync\n    spawn(a) wk(1)\nend\n" + M, False),
    "a library's pub function": ("pub@", True),
    "what a library's pub function calls": ("@pub fn api(n: i64) -> i64\n    return # + n\nend\n", True),
    "a library with a test, pub": ("pub@" + T, True),
    "a library with a test, private": ("@" + T, False),
    "a library with no pub function": ("@", True),
    "what a test calls": ('@test "two"\n    assertTrue(# > 0)?\nend\n', True),
}
for place, (text, reached) in PLACE.items():
    for kind, decl in KIND.items():
        d = os.path.join(TMP, "p"); shutil.rmtree(d, ignore_errors=True); os.makedirs(d)
        first = text.startswith("@") or text.startswith("pub@")
        body = text[text.index("@") + 1:] if first else text
        decls = decl.replace("fn bad", "pub fn bad") if text.startswith("pub@") else decl
        with open(os.path.join(d, "main.blz"), "w") as fh:
            fh.write((decls if first else "") + body.replace("#", "bad(1)"))
        with open(os.path.join(d, "util.blz"), "w") as fh:
            fh.write(decl + "pub fn fine(n: i64) -> i64\n    return n\nend\n")
        library = "fn main" not in text and "test " not in text
        found = {"ok": "ok", "unj": "L021"}.get(kind, "L015")
        for mode in ("verify", "cert"):
            want(f"{kind}, {place}: {mode}", ask(d, mode, "main.blz"), found)
        run = found if kind != "unj" or reached else "ok"
        # (A program with no `main` is E_NO_MAIN once nothing is wrong with it.)
        want(f"{kind}, {place}: run", ask(d, "run", "main.blz"), "E_NO_MAIN" if run == "ok" and library else run)

# What only an instance can judge, and the text has none of: a function that takes a closure, one that hands it on, and a
# generic that hands C a value of its own type. That is a note of `verify` and a line of the certificate, and no error. With a
# mistake that doesn't wait for the closure it is one, and so is a call whose closure makes it one.
def closure(what, text, wanted, notes):
    d = os.path.join(TMP, "p"); shutil.rmtree(d, ignore_errors=True); os.makedirs(d)
    open(os.path.join(d, "main.blz"), "w").write(text)
    for mode in ("verify", "cert"):
        got = ask(d, mode, "main.blz")
        want(f"{what}: {mode}", got, wanted)
        for n in notes:
            if f"'{n}' is judged at each" not in got[1]:
                bad.append(f"{what}: {mode} does not say that '{n}' is judged at its calls alone")
        if not notes and "is judged at each" in got[1]:
            bad.append(f"{what}: {mode} notes a function that a call here has judged")
EACH = "pub fn each(v: *Vec<string>, f: fn(string) -> i64) -> i64\n    mut n: i64 = 0\n    for i in 0 .. v.length\n        n = n + f(v[i])\n    end\n    return n\nend\n"
closure("a closure taker with no call", EACH, "ok", ["each"])
closure("one that hands its closure on", EACH + "pub fn twice(v: *Vec<string>, f: fn(string) -> i64) -> i64\n    return each(v, fn(s: string) -> i64 return f(s) * 2 end)\nend\n", "ok", ["each", "twice"])
closure("a closure taker beside a main that calls it", EACH + "fn main()\n    mut v: Vec<string> = Vec.new(ambient, 2)\n    println(each(&v, fn(s: string) -> i64 return s.length end))\nend\n", "ok", [])
closure("a closure taker that reads freed memory", "pub fn each(f: fn(string) -> i64) -> i64\n    mut a = Arena.new(64)\n    const s: string = \"q\".concat(&a, \"r\")\n    a.destroy()\n    println(s)\n    return f(\"x\")\nend\n", "L015", [])
closure("one of a body that can't be followed for another reason", KIND["unj"] + EACH, "L021", [])
closure("a call whose closure frees what is read after", "fn run(a: *Arena, f: fn(*Arena) -> i64) -> i64\n    const s: string = \"q\".concat(a, \"r\")\n    const n: i64 = f(a)\n    println(s)\n    return n\nend\nfn main()\n    mut a = Arena.new(64)\n    println(run(&a, fn(x: *Arena) -> i64\n        x.reset()\n        return 1\n    end))\n    a.destroy()\nend\n", "L015", [])

# A copy of std/ with a function of its own wrong: the program that calls it, one that doesn't, and the file by itself.
home = os.path.join(TMP, "home"); shutil.copytree(os.path.join(REPO, "std"), os.path.join(home, "std")); shutil.copytree(os.path.join(REPO, "lib"), os.path.join(home, "lib"))
p = os.path.join(home, "std", "string.blz"); s = open(p).read()
at = re.search(r"^pub fn String_padLeft\(.*?\).*\n(?:    (?:require|ensure).*\n)*", s, re.M)
if at is None:
    sys.exit("FAIL: std/string.blz has no String_padLeft: name another function to break")
open(p, "w").write(s[:at.end()] + "    mut tmp = Arena.new(64)\n    defer tmp.destroy()\n    const t: string = s.clone(&tmp)\n    if width > 5 return t end\n" + s[at.end():])
d = os.path.join(TMP, "own"); os.makedirs(d)
open(os.path.join(d, "calls.blz"), "w").write('fn main()\n    println("ab".padLeft(ambient, 8, " "))\nend\n')
open(os.path.join(d, "not.blz"), "w").write(M)
for mode in ("run", "verify"):
    got = ask(d, mode, "calls.blz", home)
    want(f"a copy of std/ with a wrong String_padLeft, calls.blz: {mode}", got, "L015")
    if "std/string.blz" not in got[1]:
        bad.append(f"calls.blz: {mode} does not say that the line is of std/string.blz")
    want(f"a copy of std/ with a wrong String_padLeft, that nothing names: {mode}", ask(d, mode, "not.blz", home), "ok")
want("std/string.blz of that copy, by itself: verify", ask(home, "verify", "std/string.blz", home), "L015")
want("std/string.blz, by itself: verify", ask(REPO, "verify", "std/string.blz"), "ok")

if bad:
    print("\n".join("FAIL: " + b for b in bad)); print(f"{len(bad)} check(s) failed"); sys.exit(1)
print(f"OK: {len(PLACE)} places of {len(KIND)} kinds of function, by verify, cert and run, and a wrong function in a copy of std/")
PY
