#!/usr/bin/env bash
#
# A function of std/ is in a program where something of the program names it (src/tc_named.blz), and only then does any pass
# judge it; what nothing names is judged by `verify` of its own file (test/api_test_std_every_body.sh, and
# test/api_test_std_compiles.sh down to the C). So a body that runs and that no name led to would be a mistake that nobody
# sees. Two ways to look for one:
#   - codegen as the witness: of every rosetta/ program, each function of std/ that the emitted C has is one the model walked;
#   - a copy of std/ with a mistake in one function, once for each way a program leads there: refused where the program
#     names it, accepted where it doesn't, and refused by `verify` of the file.
# And the saving itself: a program that prints a number walks none of them.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# EVIDENCE(src-std-named): what a program does not name of std/ is in it for no pass
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_std_named.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
REPO="$REPO" BLITZC="$BLITZC" TMP="$TMP" python3 - <<'PY'
import glob, os, re, shutil, subprocess, sys
REPO, BLITZC, TMP = os.environ["REPO"], os.environ["BLITZC"], os.environ["TMP"]
ENV = {k: v for k, v in os.environ.items() if not k.startswith("BLITZ_")}
bad = []

def compiled(path, home=REPO, mode="run", cost=True):
    """Compile @path: did it pass, what it said, the bodies that the model walked, the C with each function by its own name."""
    c = os.path.join(TMP, "out.c")
    if os.path.exists(c):
        os.remove(c)
    env = ENV | {"BLITZ_HOME": home} | ({"BLITZ_LC_MODEL": "1", "BLITZ_LC_MODEL_COST": "1"} if cost else {})
    r = subprocess.run([BLITZC, mode, os.path.basename(path)] + ([c] if mode == "run" else []), cwd=os.path.dirname(path), env=env, capture_output=True, text=True, timeout=120)
    out = r.stdout + r.stderr
    return r.returncode == 0, out, set(re.findall(r"^LCMODEL cost\t([^\t]+)\t", out, re.M)), open(c).read().replace("__blitz_own_", "") if os.path.exists(c) else ""

# The functions std/ declares with a body, by the name that the C has: a private one's carries its module.
plain, generic = set(), set()
for f in glob.glob(os.path.join(REPO, "std", "*.blz")):
    lines = open(f).read().split("\n")
    for i, l in enumerate(lines):
        m = re.match(r"(pub )?(generic )?fn (\w+)", l)
        if m and i + 1 < len(lines) and lines[i + 1].rstrip() != "end":
            (generic if m[2] else plain).add(m[3])
# (An instance's name writes a `_` of the template's own as `_0`, and ends in the number of a closure in it.)
module = lambda n: re.sub(r"^Std_m__", "", re.sub(r"__clo\d+$", "", n).replace("_0", "_"))

def witness(name, path):
    """How many functions of std/ the C of @path defines; each has to be walked."""
    ok, out, walked, c = compiled(path)
    if "N003" in out:
        return 0  # a package that this checkout has not installed
    if not ok:
        bad.append(f"{name} is refused: " + " / ".join(re.findall(r"^.*Error at .*$", out, re.M)[:2])[:300])
        return 0
    walked_plain = {module(w) for w in walked if "<" not in w}
    walked_generic = {module(w.split("<")[0]) for w in walked if "<" in w}
    n = 0
    for d in set(re.findall(r"^(?:static )?(?:inline )?[A-Za-z_][\w \*]*?\(?\b(\w+)\)?\([^;{}]*\) \{$", c, re.M)):
        x = module(d)
        if x in plain:
            n += 1
            if x not in walked_plain:
                bad.append(f"{name}: the program has std/'s '{x}', and the model did not walk it")
            continue
        # What the compiler makes for a type (`Vec_string__deep_clone`) is no function of std/.
        if "__" in x:
            continue
        # (`Vec_push` over i64 is `Vec_i64_push`, and `abs` over it `abs_i64`.)
        of = [g for g in generic if x.startswith(g + "_") or (x.startswith(g.split("_")[0] + "_") and x.endswith("_" + g.split("_", 1)[-1]))]
        if of:
            n += 1
            if max(of, key=len) not in walked_generic:
                bad.append(f"{name}: the program has an instance of std/'s '{max(of, key=len)}' ({x}), and the model walked none")
    return n

seen = 0
entries = sorted(glob.glob(os.path.join(REPO, "rosetta", "*", "main.blz")))
for e in entries:
    seen += witness(os.path.basename(os.path.dirname(e)), e)
if len(entries) < 60 or seen < 300:
    bad.append(f"{len(entries)} programs with {seen} functions of std/ by this test's reading of the C: it reads it wrong")

# Each way a program leads to a function of std/.
sys.path.insert(0, os.path.join(REPO, "tools")); sys.dont_write_bytecode = True
from std_named_ways import MAIN, WAYS
# A mistake for the lifetime model, and one for the typechecker.
WRONG = {"L015: ": '    mut zz_a = Arena.new(64)\n    const zz_p: *i64 = arenaAllocTyped(&zz_a, 1, i64)\n    zz_a.destroy()\n    const zz_n: i64 = raw(zz_p[0])\n', "T047: ": '    const zz_t: i64 = "x"\n'}
home, d = os.path.join(TMP, "home"), os.path.join(TMP, "p")
os.makedirs(d)
for x in ("std", "lib"):
    shutil.copytree(os.path.join(REPO, x), os.path.join(home, x))
open(os.path.join(d, "not.blz"), "w").write(MAIN.format("    println(1)\n"))
for way, (f, decl, text) in WAYS.items():
    p, s = os.path.join(home, "std", f), open(os.path.join(REPO, "std", f)).read()
    m = re.search(r"^" + re.escape(decl) + r".*\n(?:\s*(?:require|ensure) .*\n)*", s, re.M)
    if m is None:
        sys.exit(f"FAIL: std/{f} has no `{decl}`: name another function to break")
    open(os.path.join(d, "main.blz"), "w").write(text)
    ok, out, _, _ = compiled(os.path.join(d, "main.blz"), home)
    if not ok:
        bad.append(f"{way}: the program is refused with nothing wrong in std/: " + " / ".join(out.splitlines()[:3])[:300])
    for code, wrong in WRONG.items():
        open(p, "w").write(s[:m.end()] + wrong + s[m.end():])
        for name, wanted in (("main.blz", True), ("not.blz", False)):
            ok, out, _, _ = compiled(os.path.join(d, name), home, cost=False)
            told = not ok and code in out and f"std/{f}" in out
            if told != wanted or (ok == wanted):
                bad.append(f"{way}: {code}in `{decl}`, {name}: {'not told' if wanted else 'refused'}: " + " / ".join(out.splitlines()[:2])[:300])
        ok, out, _, _ = compiled(p, home, "verify", cost=False)
        if ok or code not in out:
            bad.append(f"{way}: {code}in `{decl}`: `verify` of std/{f} does not tell it")
    open(p, "w").write(s)

_, _, walked, _ = compiled(os.path.join(d, "not.blz"))
if walked - {"__key_eq", "__key_hash"} != {"main"}:  # (the two stand for the helpers of any key, and run in no program)
    bad.append(f"a program that prints 1: the model walked {sorted(walked)[:12]}, and not `main` alone")
if bad:
    print("\n".join("FAIL: " + b for b in bad)); print(f"{len(bad)} check(s) failed"); sys.exit(1)
print(f"OK: {seen} functions of std/ in the C of {len(entries)} programs, each walked; {len(WAYS)} ways to one with a mistake, told where the program has it")
PY
