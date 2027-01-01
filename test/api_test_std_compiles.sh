#!/usr/bin/env bash
#
# Every function of std/ reaches the C compiler, named by a program that this test
# writes, and each file of std/ is accepted by itself.
#
# A program has every body of std/ checked today whether it names it or not, so any
# compile finds a mistake in one. That is what lets a compile leave out what nothing
# names (#1833): this test is where such a mistake is told instead.
#
#   1. `verify` of each file by itself ends with 0. (api_test_std_every_body.sh asks
#      the lifetime model, of the same runs, that it walked each body.)
#   2. A program for each file calls every `pub` function of it, with arguments of
#      the types `graph surface` prints, and every template with two sets of type
#      arguments. It is never run. Its C is compiled as `blz check` compiles C, and
#      holds each function the file declares with a body, the private ones too: one
#      that no public function leads to is dead, and is told.
#   3. The test can fail: a mistake of each kind, planted in a copy, is told.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# EVIDENCE(arch-std): every function of std/ is compiled and each file of it is accepted by itself
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_std_compiles.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
source "$REPO/tools/cflags.sh"
REPO="$REPO" BLITZC="$BLITZC" TMP="$TMP" CSEM="$BLZ_CSEM" python3 - <<'PY'
import glob, os, re, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
REPO, BLITZC, TMP = os.environ["REPO"], os.environ["BLITZC"], os.environ["TMP"]
ENV = {k: v for k, v in os.environ.items() if not k.startswith("BLITZ_")}
CC = ["gcc", *os.environ["CSEM"].split(), "-O0", "-c", "-Wall", "-Werror=implicit-function-declaration", "-Werror=int-conversion",
      "-Werror=incompatible-pointer-types", "-Werror=return-type", "-Werror=format", "-Wno-format-truncation", "-Wno-unused"]

def blitzc(home, *args):
    r = subprocess.run([BLITZC, *args], cwd=home, env=ENV | {"BLITZ_HOME": home}, capture_output=True, text=True, timeout=170)
    return r.returncode, r.stdout, r.stdout + r.stderr

def told(out):
    return " / ".join([l for l in out.splitlines() if re.search(r"rror at |^[EL]_?[A-Z0-9_]*\d*: |rror: ", l)][:3])[:500] or " / ".join(out.splitlines()[:2])[:300]

def parts(text):
    """@text cut at its top-level commas."""
    out, depth, cur, prev = [], 0, "", ""
    for ch in text:
        if ch in "(<": depth += 1
        if ch == ")" or (ch == ">" and prev != "-"): depth -= 1
        if ch == "," and depth == 0:
            out.append(cur.strip()); cur = ""
        else:
            cur += ch
        prev = ch
    return out + [cur.strip()] if cur.strip() else out

def closing(text, at):
    depth = 0
    for i in range(at, len(text)):
        depth += {"(": 1, ")": -1}.get(text[i], 0)
        if depth == 0:
            return i

def surface(home, rel):
    """The public functions of @rel: (name, type parameters, parameter types, return type)."""
    rc, out, both = blitzc(home, "graph", "surface", rel)
    fns = []
    for l in out.splitlines():
        m = re.match(re.escape(rel) + r" fn (\S+)\t(?:<([^(]*)>)?\(", l)
        if m:
            end = closing(l, m.end() - 1)
            r = re.match(r" -> (.*?)(?: performs .*| @.*| allocs.*)?$", l[end + 1:])
            fns.append((m[1], parts(m[2] or ""), [re.sub(r"^(?:@\w+(?:\([^)]*\))? )+", "", p) for p in parts(l[m.end():end])], r[1].strip() if r else ""))
    return fns

# What a template is instantiated with: a type parameter that keys a map has a hash,
# and one of std/math.blz is a number.
ARGS = {"": [{"K": "string", "": "i64"}, {"K": "i64", "": "Held"}], "std/math.blz": [{"": "i64"}, {"": "f64"}]}
PRELUDE = ("std/error.blz", "std/io.blz", "std/string.blz", "std/vec.blz", "std/hashmap.blz")
# Forms of the language, or read by the type of the argument they are given.
FORMS = ("displace", "print", "println", "eprint", "eprintln")

def value(t):
    """An expression of the type @t; no line of it is ever run."""
    if t.startswith("fn("):
        end = closing(t, 2)
        ps, ret = parts(t[3:end]), t[end + 1:].replace("->", "", 1).strip()
        body = "        println(1)\n" if ret in ("", "void") else f"        return {value(ret)}\n"
        return f"fn({', '.join(f'a{i}: {p}' for i, p in enumerate(ps))}) -> {ret or 'void'}\n{body}    end"
    if t == "*Arena":
        return "ambient"
    return f"any<{t[1:]}>()" if t.startswith("*") else f"raw(any<{t}>()[0])"

def home_types(home):
    """The types std/ declares: name -> its file."""
    return {m: os.path.relpath(f, home) for f in glob.glob(os.path.join(home, "std", "*.blz")) for m in re.findall(r"^pub (?:generic )?(?:struct|enum|union|machine|resource) (\w+)", open(f).read(), re.M)}

def program(home, rel, only=None):
    """A program that names every public function of @rel (or its @only-th call alone), and its calls."""
    fns, uses, n = surface(home, rel), [], 0
    for name, tps, ps, ret in fns:
        if name in FORMS:
            continue
        for args in ARGS.get(rel, ARGS[""])[:2 if tps else 1]:
            sub = lambda t: re.sub(r"\b\w+\b", lambda m: args.get(m[0], args[""]) if m[0] in tps else m[0], t)
            call = f"{name}{'<' + ', '.join(sub(p) for p in tps) + '>' if tps else ''}({', '.join(value(sub(p)) for p in ps)})"
            uses.append(f"fn use_{n}() allocs\n    {'_ = ' if sub(ret).startswith('Result<') else ''}{call}\nend\n"); n += 1
    if only is not None: uses, n = [re.sub(r"^fn use_\d+", "fn use_0", uses[only])], 1
    body = "\n".join(uses)
    needs = {rel} | {f for t, f in home_types(home).items() if re.search(rf"\b{t}\b", body)}
    return "".join(f'import "{f}"\n' for f in sorted(needs - set(PRELUDE))) + 'allow fs path("**"), net host("**"), proc exec("/usr/bin/**"), env, rng, stdio, sync, time, unsafe\n\n@derive(Hash, Equal)\nstruct Held\n    text: string\n    at: i64\nend\n\n' \
        "generic fn any<T>() -> *T\n    return null\nend\n\n" + body + "\nfn main() performs env, fs, net, proc, rng, stdio, sync, time, unsafe\n    const n: i64 = (Stdin.readLine(ambient, 9) ?? \"\").toInt() ?? 0\n" \
        + "".join(f"    if n == {i + 1} use_{i}() end\n" for i in range(n)) + "end\n", len(uses)

def declared(path):
    """The functions @path declares with a body: name -> is it a template."""
    lines, out = open(path).read().split("\n"), {}
    for i, l in enumerate(lines):
        m = re.match(r"(?:pub )?(generic )?fn (\w+)", l)
        if m:
            j = i + 1
            while not lines[j].strip() or lines[j].strip().startswith("//"): j += 1
            if lines[j].rstrip() != "end": out[m[2]] = bool(m[1])
    return out

def alone(a):
    """A program that calls one public function and nothing else of std/: is there C for all that it needs?"""
    home, rel, k = a
    text, _ = program(home, rel, k); d = os.path.join(TMP, "alone", re.sub(r"\W", "_", rel) + str(k)); os.makedirs(d)
    open(d + "/a.blz", "w").write(text); fn = re.search(r"^fn use_0\(\) allocs\n    (?:_ = )?(\w+)", text, re.M)[1]
    # (`compiled` runs where std/ is: a file of std/ is looked for in the working folder first.)
    rc, _, both = blitzc(home, "run", d + "/a.blz", d + "/a.c")
    if rc != 0: return f"{rel}: `{fn}` called alone is refused: {told(both)}"
    g = subprocess.run(SYNTAX + ["-fsyntax-only", "-I", os.path.join(TMP, "pch"), "-I", os.path.join(home, "lib"), d + "/a.c"], capture_output=True, text=True)
    return f"{rel}: the C of a program that calls `{fn}` alone: {told(g.stderr)}" if g.returncode else ""

def judge(home, rels):
    """What is wrong with the files @rels of the std/ of @home, and how many functions and calls were seen."""
    bad, nf, nc = [], 0, 0
    for rel in rels:
        rc, _, both = blitzc(home, "verify", rel)
        if rc != 0:
            bad.append(f"verify {rel}: exit {rc}: {told(both)}")
            continue
        text, calls = program(home, rel)
        src, c = os.path.join(TMP, "use.blz"), os.path.join(TMP, "use.c")
        open(src, "w").write(text)
        rc, _, both = blitzc(home, "run", src, c)
        if rc != 0:
            bad.append(f"{rel}: the program that names it all is refused: {told(both)}")
            continue
        g = subprocess.run(CC + ["-I", os.path.join(home, "lib"), c, "-o", os.path.join(TMP, "use.o")], capture_output=True, text=True)
        if g.returncode != 0:
            bad.append(f"{rel}: the C compiler refuses it: {told(g.stderr)}")
            continue
        code = open(c).read().replace("__blitz_own_", "")  # what the C puts before a function's own name
        names = set(re.findall(r"^(?!#|typedef|\s)[^\n;=]*?\(?\b(\w+)\)?\([^;\n]*\) \{", code, re.M))
        # An instance's name writes a `_` of the template's own as `_0`, and one with a
        # closure in it ends in its number.
        plain = {re.sub(r"^Std_m__", "", re.sub(r"__clo\d+$", "", x).replace("_0", "_")) for x in names}
        for f, tmpl in declared(os.path.join(home, rel)).items():
            if f in FORMS:
                continue
            nf += 1
            stem = f.split("_", 1)
            seen = f in plain if not tmpl else any(x.startswith(f + "_") or (len(stem) == 2 and x.startswith(stem[0] + "_") and x.endswith("_" + stem[1])) for x in plain)
            if not seen:
                bad.append(f"{rel}: '{f}' has a body and is not in the C of a program that names every public function")
        nc += calls
    return bad, nf, nc

FILES = sorted(os.path.relpath(f, REPO) for f in glob.glob(os.path.join(REPO, "std", "*.blz")))
bad, nf, nc = judge(REPO, FILES)
if nf < 200 or nc < 300:
    bad.append(f"{nf} functions and {nc} calls by this test's reading of std/: it reads it wrong")

# (The runtime's header, first in every program's C, is read once and kept as gcc has it.)
SYNTAX = [c for c in CC if c != "-c"]; os.makedirs(TMP + "/pch")
subprocess.run(SYNTAX + ["-w", "-x", "c-header", "-I", REPO + "/lib", REPO + "/lib/preamble.h", "-o", TMP + "/pch/preamble.h.gch"], check=True)
with ThreadPoolExecutor(2) as x:
    each = [(REPO, f, k) for f in FILES for k in range(program(REPO, f)[1])]
    bad += [b for b in x.map(alone, each) if b]

# A mistake of each kind: (the file, where it goes, what goes there, what has to be told).
def after(decl, text):
    """Into the body of the function whose declaration starts so."""
    return lambda s: (lambda m: s[:m.end()] + text + s[m.end():])(re.search(r"^" + re.escape(decl) + r".*\n(?:\s*(?:require|ensure) .*\n)*", s, re.M))
# The first private function of std/ that has a body.
PRIVATE = next((f, after(f"fn {m[1]}(", '    const zz: i64 = "x"\n')) for f in FILES for m in re.finditer(r"^fn (\w+)\(", open(os.path.join(REPO, f)).read(), re.M) if declared(os.path.join(REPO, f)).get(m[1]) is False)
KINDS = {
    "a type error in a plain function": ("std/string.blz", after("pub fn String_padLeft(", '    const zz: i64 = "x"\n'), "T047"),
    "a type error in a private one": (*PRIVATE, "T047"),
    "a type error in a template": ("std/vec.blz", after("pub generic fn Vec_removeAt<", '    const zz: i64 = "x"\n'), "T047"),
    "one that only an instance has": ("std/vec.blz", after("pub generic fn Vec_push<", "    const zz: i64 = item\n"), "T047"),
    "memory read after its arena": ("std/string.blz", after("pub fn String_padLeft(", "    mut zz_a = Arena.new(64)\n    const zz_p: *StringBuilder = StringBuilder.alloc(&zz_a)\n    zz_a.destroy()\n    const zz_n: i64 = zz_p.length\n"), "L015"),
    "a private function that nothing leads to": ("std/path.blz", lambda s: s + "\nfn Path_zz() -> i64\n    return 1\nend\n", "'Path_zz' has a body and is not in the C"),
    "a C function that the runtime lost": ("lib/preamble.h", lambda s: s.replace("Time_monotonicMillis", "Time_monotonicZz"), "the C compiler refuses it"),
}
home = os.path.join(TMP, "home")
for x in ("std", "lib"):
    shutil.copytree(os.path.join(REPO, x), os.path.join(home, x))
for kind, (f, plant, says) in KINDS.items():
    p, was = os.path.join(home, f), open(os.path.join(REPO, f)).read()
    now = plant(was)
    if now == was:
        sys.exit(f"FAIL: {kind}: nothing was planted in {f}")
    open(p, "w").write(now)
    said, _, _ = judge(home, [f if f.startswith("std/") else "std/io.blz"])
    if not any(says in b for b in said):
        bad.append(f"{kind}, planted in {f}: not told: {said[:1]}")
    open(p, "w").write(was)
if bad:
    print("\n".join("FAIL: " + b for b in bad)); print(f"{len(bad)} check(s) failed"); sys.exit(1)
print(f"OK: {nf} functions of {len(FILES)} files of std/ in the C of programs that make {nc} calls, and {len(KINDS)} kinds of mistake told; {len(each)} calls compile each alone")
PY
