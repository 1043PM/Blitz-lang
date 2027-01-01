#!/usr/bin/env bash
# What a program doesn't name of std/ is not in it, for any pass (src/tc_named.blz).
#
# That is a claim about every pass there is and every one to come, so it is asked of what they
# say: the compiler over all of std/ gives the same verdict, the same messages and the same C,
# byte for byte, as with nothing left out over a std/ whose TEXT no longer has the functions
# that were left out. A pass that still reads one of them, a fact made from who calls or who
# writes, says something else the second time.
#
# The text is cut by the compiler's own word of what it left out, so a function that it should
# have named is missing both times. That can't pass in silence: such a function has no body and
# no signature left, and a call of it is refused by the lifetime model or by the C compiler. The
# second part plants that miss for every way a program leads to a function (BLITZ_STD_MISS).
#
# Over each of those ways, the rosetta corpus, and tests of test/ drawn by a fixed seed.
#
# What a function says of a type (`@release`) is asked of a program that doesn't name it, so there
# the text without it is no witness: that part compares with a program that has every function.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:?usage: api_test_std_left_out.sh <blitzc> [tests]}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_left_out.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
unset BLITZ_VERIFY_STRICT BLITZ_STD_NAMED BLITZ_STD_MISS BLITZ_ABLATE
source "$REPO/tools/cflags.sh"
BLZ_CSEM="$BLZ_CSEM" python3 - "$BLITZC" "$REPO" "$TMP" "${2:-60}" <<'PY'
import collections, glob, hashlib, json, os, random, re, shutil, subprocess, sys, threading
from concurrent.futures import ThreadPoolExecutor
BLITZC, REPO, TMP, TESTS = sys.argv[1:4] + [int(sys.argv[4])]
sys.path.insert(0, os.path.join(REPO, "tools")); sys.dont_write_bytecode = True
from std_named_ways import WAYS

def compiler(home, cwd, *args, **env):
    return subprocess.run([BLITZC, *args], cwd=cwd, capture_output=True, text=True, errors="replace", env=dict(os.environ, BLITZ_HOME=home, **env), timeout=170)

# Where each declaration of std/ stands, its attributes and `end` included.
SPAN = {}
for f in sorted(glob.glob(REPO + "/std/*.blz")):
    d = json.loads(compiler(REPO, REPO, "graph", "dump", f).stdout)
    SPAN[os.path.basename(f)] = {x["name"]: (x["line"], x["end_line"]) for x in d["decls"] if x["kind"] != "import"}

homes, lock = {}, threading.Lock()
def home(out):
    """A checkout whose std/ has empty lines where the functions `out` were."""
    key = hashlib.md5("\n".join(out).encode()).hexdigest()[:12]
    with lock:
        if key in homes: return homes[key]
        h = homes[key] = os.path.join(TMP, "home_" + key); os.makedirs(h)
        for x in ("lib", "test", "rosetta"): os.symlink(os.path.join(REPO, x), os.path.join(h, x))
        shutil.copytree(REPO + "/std", h + "/std"); by = collections.defaultdict(list)
        for x in out: by[os.path.basename(x.split("\t")[0])].append(x.split("\t")[1])
        for f, names in by.items():
            text = open(f"{h}/std/{f}").read().split("\n")
            for n in names:
                a, b = SPAN[f][n]; text[a - 1:b] = [""] * (b - a + 1)
            open(f"{h}/std/{f}", "w").write("\n".join(text))
    return h

def said(h, f, mode, d, **env):
    # (std/ is looked for in the working folder first, and a program's own imports beside it.)
    inside = f.startswith(REPO + "/"); cwd = h if inside else d
    c = os.path.join(d, "p.c"); arg = os.path.relpath(f, REPO) if inside else os.path.basename(f)
    if os.path.exists(c): os.remove(c)
    r = compiler(h, cwd, mode, arg, *([c] if mode == "run" else []), **env)
    out = [l.replace(h + "/", "").replace(REPO + "/", "") for l in (r.stdout + r.stderr).split("\n")]
    # (`verified:` counts the clauses of std/ that the file has.)
    return {"verdict": r.returncode, "messages": [l for l in out if not l.startswith("STDNAMED") and "verified:" not in l],
            "C": open(c, errors="replace").read().replace(h + "/", "").replace(REPO + "/", "") if os.path.exists(c) else ""}, sorted({l[13:] for l in out if l.startswith("STDNAMED out")})

def same(a):
    i, (name, f) = a; d = os.path.join(TMP, f"s{i}"); os.makedirs(d, exist_ok=True); bad = []; n = 0
    for mode in ("run", "verify"):
        x, out = said(REPO, f, mode, d, BLITZ_STD_NAMED="tell"); n += len(out)
        # (What a file of std/ imports for a function that is gone, it doesn't use; and one that names it can't.)
        y, _ = said(home(out), f, mode, d, BLITZ_STD_NAMED="all", BLITZ_ABLATE="quiet,E_UNUSED_IMPORT,E_NOT_IMPORTED")
        for k in x:
            if x[k] != y[k]:
                p, q = (x[k], y[k]) if k == "messages" else ([str(x[k])], [str(y[k])] + y["messages"]) if k == "verdict" else (x[k].split("\n"), y[k].split("\n"))
                bad.append(f"{name}: {mode}: the {k} differ: {[l for l in p if l not in q][:2]} and without the text {[l for l in q if l not in p][:3]}"[:600]); break
    return n, bad

def missed(a):
    i, (way, (f, decl, src)) = a; d = os.path.join(TMP, f"m{i}"); os.makedirs(d); open(d + "/p.blz", "w").write(src)
    fn = re.search(r"fn (\w+)", decl)[1]
    r = compiler(REPO, d, "run", "p.blz", "p.c", BLITZ_STD_MISS=fn)
    if r.returncode: return ""
    g = subprocess.run(["gcc", *os.environ["BLZ_CSEM"].split(), "-w", "-I", REPO + "/lib", "p.c", "-o", "p", "-lm"], cwd=d, capture_output=True, text=True)
    if g.returncode: return ""
    # (Nobody instantiates the template that names it: it is not in the C either way, and nothing of it runs.)
    compiler(REPO, d, "run", "p.blz", "p.c")
    return "" if fn not in open(d + "/p.c").read() else f"{way}: the mark misses {fn}, and nothing says so"

# The parser leaves the body of such a function, and every `@doc`, unread where it knows the text (src/std_known.blz). With
# one comment more at its end a file is a text it doesn't know, and read in full: nothing said may change. Asked over
# programs that are refused as well: each type of the prelude declared again, and messages that list what std/ declares.
NEWS = {"struct": "struct {}\n    a: i64\nend\n", "enum": "enum {}\n    A\n    B\nend\n", "generic": "generic struct {}<T>\n    a: T\nend\n", "fn": "fn {}(a: i64) -> i64\n    return a\nend\n"}
SAYS = ['"a".cont("a")', 'String.lenght("a")', '"a".count()', '"a".count(1)', "Vec.nwe(ambient, 1)", "Container_minCapacity(1)"]
def refused():
    main = 'fn main()\n    println("a".count("a"))\nend\n'
    for f in ("io", "string", "vec", "hashmap"):
        t = open(f"{REPO}/std/{f}.blz").read()
        for n in re.findall(r"^(?:pub )?(?:generic )?(?:struct|enum|union) (\w+)", t, re.M):
            for k in ("struct", "enum", "generic"): yield f"{n} again, a {k}", NEWS[k].format(n) + main
        for n in re.findall(r"^(?:pub )?(?:generic )?fn (\w+)", t, re.M)[::12]: yield f"{n} again", NEWS["fn"].format(n) + main
    for e in SAYS: yield e, f"fn main()\n    println({e})\nend\n"
    for t, x in (("Vec<i64>", "Vec.new(ambient, 1)"), ("HashMap<string, i64>", "HashMap.new(ambient, 4)")): yield f"a write to a {t}", f"fn main()\n    mut v: {t} = {x}\n    v.length = 0\nend\n"

def unknown(a):
    i, (name, src) = a; d = os.path.join(TMP, f"u{i}"); os.makedirs(d); open(d + "/p.blz", "w").write(src); bad = []
    for mode in ("run", "verify"):
        # (Beside a text that it doesn't know the compiler reads all of std/, so the other does too: test/api_test_std_decls.sh has the rest.)
        x, y = said(REPO, d + "/p.blz", mode, d, BLITZ_STD_DECLS="all")[0], said(FULL, d + "/p.blz", mode, d)[0]
        bad += [f"{name}: {mode}: the {k} differ where the text of std/ is known: {str(x[k])[:200]} and {str(y[k])[:200]}" for k in x if x[k] != y[k]]
    return x["verdict"] != 0, bad

FULL = os.path.join(TMP, "full"); os.makedirs(FULL); os.symlink(REPO + "/lib", FULL + "/lib"); shutil.copytree(REPO + "/std", FULL + "/std")
for f in glob.glob(FULL + "/std/*.blz"): open(f, "a").write("// \n")

# A text of std/ is known by itself, and what it says is judged with what the files it imports declare. So where one file of
# std/ was changed, every other is read and judged as if its text weren't known: a program that names what a change
# breaks in ANOTHER file is refused, in the same words. (What is changed, in which file, and a program.)
CHANGED = {
    "a narrower parameter": ("net", {"fn Net_sendAll(arena: *Arena, sock: i64,": "fn Net_sendAll(arena: *Arena, sock: i32,"},
        'import "std/http.blz"\nfn main() performs net, stdio\n    mut r: HttpResponse = HttpResponse.new(ambient, 200, "OK", "hi")\n    const x: Result<void> = Http_sendResponse(ambient, 4294967299, &r)\n    println(x.ok)\nend\n'),
    "a narrower parameter, as its own file says": ("buffer", {"fn Buffer_slice(buf: *Buffer, start: i64, length: i64) ->": "fn Buffer_slice(buf: *Buffer, start: i64, n: u8) ->",
        "    if start < 0 or length < 0 or start > buf.writePos - length\n": "    const length: i64 = n\n    if start < 0 or start > buf.writePos - length\n", "return Buffer_slice(buf, 0, buf.writePos)": "return Buffer_slice(buf, 0, wrapping(buf.writePos))"},
        'import "std/ws.blz"\nfn main()\n    const f: string = Ws_encodeFrame(ambient, true, 1, "a".repeat(ambient, 300), 0, 0, 0, 0) ?? ""\n    println((Ws_decodeFrame(ambient, f) ?? "").length)\nend\n'),
    "an answer of another sign": ("string", {"fn String_indexOf(s: string, sub: string) -> i64": "fn String_indexOf(s: string, sub: string) -> u64"},
        'import "std/net.blz"\nfn main() performs net, stdio\n    println((Net_recvUntil(ambient, 0, "x", 8) ?? "").length)\nend\n'),
}
def changed(a):
    i, (name, (f, edits, src)) = a; d = os.path.join(TMP, f"c{i}"); os.makedirs(d); open(d + "/p.blz", "w").write(src); bad = []; hs = []
    for base in (REPO, FULL):
        h = os.path.join(TMP, f"c{i}_{len(hs)}"); os.makedirs(h); os.symlink(REPO + "/lib", h + "/lib"); shutil.copytree(base + "/std", h + "/std"); hs.append(h)
        t = open(f"{h}/std/{f}.blz").read()
        for was, now in edits.items():
            if t.count(was) != 1: return [f"{name}: std/{f}.blz has no `{was}` to change"]
            t = t.replace(was, now)
        open(f"{h}/std/{f}.blz", "w").write(t)
    for mode in ("run", "verify"):
        x, y = (said(h, d + "/p.blz", mode, d)[0] for h in hs)
        if y["verdict"] == 0: bad.append(f"{name}: {mode}: nothing is refused, so nothing is asked")
        bad += [f"{name}: {mode}: the {k} differ where the other files of std/ are known: {str(x[k])[:200]} and {str(y[k])[:200]}" for k in x if x[k] != y[k]]
    return bad

# What a declaration says of a TYPE is asked of a program that names no function of it. A type that a `@release` names has to
# be released, and the program that forgets to is the one that doesn't name the function (#2121). So each such type of std/ is
# taken and let go, and refused with the same words as when every function is there. (How to take one, by the type.)
RELEASED = [(m[2], m[1]) for f in sorted(glob.glob(REPO + "/std/*.blz"))
            for p, sig in re.findall(r"^@release\((\w+)\)[^\n]*\n(?:@[^\n]*\n)*(?:pub )?fn ([^\n]*)", open(f).read(), re.M) for m in [re.match(r"(\w+)\(.*?\b" + p + r": (\w+)", sig)]]
TAKES = {
    "File": 'allow stdio, fs path("p.txt")\nfn main()\n    const h: File = File.openWrite(ambient, "p.txt")?\n    println(1)\nend\n',
    "Dir": 'import "std/os.blz"\nfn main()\n    const h: Dir = Dir.open(ambient, ".")?\n    println(1)\nend\n',
    "Process": 'import "std/process.blz"\nallow stdio, proc exec("/usr/bin/true")\nfn main()\n    mut c: Command = Command.new(ambient, "/usr/bin/true")\n    const h: Process = c.start(ambient)?\n    println(1)\nend\n',
}
def let_go(a):
    i, (t, fn) = a; d = os.path.join(TMP, f"r{i}"); os.makedirs(d); open(d + "/p.blz", "w").write(TAKES.get(t, "")); bad = []
    if t not in TAKES: return [f"{fn} releases a {t}, and no program here takes one"]
    for mode in ("run", "verify"):
        x, y = said(REPO, d + "/p.blz", mode, d)[0], said(REPO, d + "/p.blz", mode, d, BLITZ_STD_NAMED="all")[0]
        if not any(l.startswith(f"L016: {t} handle 'h' taken in 'main' is not released") for l in y["messages"]): bad.append(f"a {t} let go: {mode}: L016 is not said where every function is there: {y['messages'][:2]}")
        bad += [f"a {t} let go: {mode}: the {k} differ: {str(x[k])[:200]}, and with every function {str(y[k])[:200]}" for k in x if x[k] != y[k]]
    return bad

ways = os.path.join(TMP, "ways"); os.makedirs(ways); progs = []
for i, (w, (_, _, src)) in enumerate(WAYS.items()):
    os.makedirs(f"{ways}/{i}"); open(f"{ways}/{i}/p.blz", "w").write(src); progs.append((w, f"{ways}/{i}/p.blz"))
progs += [(os.path.basename(os.path.dirname(f)), f) for f in sorted(glob.glob(REPO + "/rosetta/*/main.blz"))]
# (A file with a `rejects` block holds programs of their own, each with a set of its own.)
tests = [f for f in sorted(glob.glob(REPO + "/test/test_*.blz")) if "_bad" not in f and not re.search(r'^test ".*" rejects', open(f).read(), re.M) and "/../" not in open(f).read()]
progs += [(os.path.basename(f), f) for f in random.Random(1833).sample(tests, min(TESTS, len(tests)))]
bad, gone = [], 0
# What a later pass names by text, and not by a call of the program: every function of std/ with a
# body that a literal of it spells has a way above, so the walk is known to name it too.
BODIES = {m[1] for f in glob.glob(REPO + "/std/*.blz") for m in re.finditer(r"^(?:pub )?(?:generic )?fn (\w+)[^\n]*\n(?!end\b)", open(f).read(), re.M)}
ways_of = {re.search(r"fn (\w+)", decl)[1] for _, decl, _ in WAYS.values()}; spelled = collections.defaultdict(list)
for f in sorted(g for p in ("vir", "lc", "codegen", "ovf", "loop", "live", "emitted", "arena_hint", "intrinsics", "cg_") for g in glob.glob(f"{REPO}/src/{p}*.blz") if not g.endswith("_test.blz")):
    for n, l in enumerate(open(f), 1):
        for m in re.finditer(r'"(\w+)(?:"|\()', l.split("//")[0]):
            if m[1] in BODIES: spelled[m[1]].append(f"{os.path.basename(f)}:{n}")
bad += [f"{k} is spelled in {v[0]}, and no way in tools/std_named_ways.py leads to it" for k, v in spelled.items() if k not in ways_of]
if len(spelled) < 5: bad.append(f"{len(spelled)} functions of std/ spelled in src/: this test reads it wrong")
with ThreadPoolExecutor(2) as x:
    for n, b in x.map(same, enumerate(progs)): gone += n; bad += b
    bad += [b for b in x.map(missed, enumerate(WAYS.items())) if b]
    asked = [(w, src) for w, (_, _, src) in WAYS.items()] + list(refused()); told = 0
    for r, b in x.map(unknown, enumerate(asked)): told += r; bad += b
    for b in x.map(changed, enumerate(CHANGED.items())): bad += b
    for b in x.map(let_go, enumerate(RELEASED)): bad += b
marks = sum(len(re.findall(r"^@release\(", open(f).read(), re.M)) for f in glob.glob(REPO + "/std/*.blz"))
if len(RELEASED) != marks or marks < 3: bad.append(f"{len(RELEASED)} functions read off the {marks} `@release` of std/: this test reads them wrong")
if told < 40: bad.append(f"{told} of {len(asked)} programs are refused: the messages were not compared")
if gone < 100 * len(progs): bad.append(f"{gone} functions left out of {len(progs)} programs: nothing was compared")
if bad:
    print("\n".join("FAIL: " + b for b in bad)); print(f"{len(bad)} check(s) failed"); sys.exit(1)
print(f"OK: {len(progs)} programs say the same, and are the same C, over a std/ without the {gone} functions that `run` and `verify` leave out; {len(WAYS)} planted misses told; {len(asked)} programs, {told} of them refused, hear the same of a text of std/ that the parser knows and of one it reads in full; {len(CHANGED)} changes in one file of std/ are told in the others; a value of each of the {len(RELEASED)} types that a `@release` names is refused when it is let go")
PY
