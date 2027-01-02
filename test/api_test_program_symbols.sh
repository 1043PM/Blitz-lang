#!/usr/bin/env bash
# A function that the program defines has a C identifier that only the compiler writes (#2109, #2118), wherever the C
# names it: `__blitz_own_<name>` (src/codegen_reach.blz). C gives the author's name a meaning of its own. The linker
# takes the name that a library asks for from whoever has it (with a `fn crc32` in the program, libpng wrote pictures
# with a wrong CRC), a header's macro or `__asm__` label turns it into another, and the C compiler puts its own function
# in the place of one that is called `isdigit`. All of it is silent, and so would be a use that the compiler misses,
# where C has something under that name. So this reads what is written, with a reader of its own.
#   1. The corpus, and each program of it with functions added that are named like its fields, its locals and std/'s
#      fields; in one unit and in units. The name of a function of the program's stands nowhere but after `.` or `->`, in
#      an aggregate's definition, in a string, and in what is the bound headers'. The object defines no such name for the
#      linker and asks for none. No macro of the runtime's makes a text of the compiler's name.
#   2. Functions named like each one the C compiler says it has its own of, by three signatures: ours is what runs.
#   3. A library, a header and a binding that have the program's name: each program four ways (one unit, units,
#      `--release`, one unit by gcc -O0). A header that calls a function of the program's isn't linked, and the message
#      names the function.
#   4. What the runtime prints of a C function's name is the author's.
#   5. The other direction, a prefix where none belongs: the word that names an attribute and the words of a `#pragma`
#      are the C compiler's, which ignores an attribute it doesn't know. Functions named like each such word of the
#      emitted C, in the programs whose C has them: they say what they said without, and -Werror=attributes builds them.
#   6. A C library that is linked in whole asks itself for names: a program for wasm32-wasip1 with a `fn writev` prints.
set -uo pipefail
BLITZC=$(realpath "$1")
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
export BLITZ_HOME="$REPO"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/blitz_symbols.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
FAILED=0
fail() { echo "  ✗ $1"; [ $# -lt 2 ] || head -12 <<< "$2"; FAILED=1; }
JOBS="$(. "$REPO/tools/fanout.sh" && blz_fanout_jobs 300 2> /dev/null)" || JOBS=2

# Each form of an Error with a kind and of what reads one, beside functions of the words that C writes for them.
# (`Error_<a type>` itself is refused: E_DUP_GENERATED.)
cat > "$WORK/errors.blz" <<'B'
enum LoadKind
    Missing
    Malformed
end
enum TextKind
    Empty
end
struct Point
    x: i64
end
fn kind(n: i64) -> i64
    return n + 1
end
fn error(n: i64) -> i64
    return n + 2
end
fn ok(n: i64) -> i64
    return n + 3
end
fn load(n: i64) -> Result<i64, LoadKind> allocs
    if n == 0 return Error(LoadKind.Missing) end
    if n == 1 return Error(LoadKind.Malformed, "one") end
    if n == 2 return Error(LoadKind.Malformed, f"two {kind(n)}") end
    if n == 3 return Error(LoadKind.Malformed, "three") end
    return Ok(ok(n))
end
fn Missing(n: i64) -> i64
    return n + 4
end
fn Error_kind(n: i64) -> i64
    return n + 5
end
fn Ok_kind(n: i64) -> i64
    return n + 6
end
fn place(n: i64) -> Result<Point, LoadKind | TextKind.Empty>
    if n == 0 return Error(TextKind.Empty) end
    if n == 1 return Error(LoadKind.Missing, "no place") end
    return Ok(Point { x: Missing(n) + Error_kind(n) + Ok_kind(n) })
end
fn chosen(k: LoadKind) -> Result<void>
    if k == LoadKind.Missing return Error(k) end
    return Error(k, "chosen")
end
fn again(n: i64) -> Result<i64> allocs
    match load(n)
        case Ok(v) => return Ok(kind(v))
        case Error(LoadKind.Missing) => return Ok(error(n))
        case Error(LoadKind.Malformed, e) => return Error(e, e.text)
        case Error(e) => return Error(e)
    end
end
fn handed(n: i64) -> Result<i64> allocs
    const v: i64 = again(n)?
    return Ok(v)
end
fn main() performs stdio
    for i in 0 .. 5
        match handed(i)
            case Ok(v) => println(v)
            case Error(LoadKind, e) => println(e.text)
            case Error(e) => println(e)
        end
    end
    for i in 0 .. 3
        match place(i)
            case Ok(p) => println(p.x)
            case Error(TextKind.Empty) => println("empty")
            case Error(e) => println(e)
        end
    end
    if const Error(LoadKind.Missing, e) = chosen(LoadKind.Missing) println(e) else println("another") end
    if const Error(e) = chosen(LoadKind.Malformed) println(e) end
end
B
cat > "$WORK/kinds.blz" <<'B'
@derive(Equal, Hash, Show, Clone)
struct Point
    x: i64
    name: string
end
generic struct Box<T>
    v: T
end
generic fn wrapped<T>(v: T) -> Box<T>
    return Box<T> { v: v }
end
protocol Area
    fn area(self: *Self) -> i64
end
implement Area for Point
    fn area(self: *Point) -> i64
        return self.x * 2
    end
end
struct Same
    same: i64
end
fn same(same: i64) -> i64
    return same * 2
end
fn apply(f: fn(i64) -> i64, n: i64) -> i64
    return f(n)
end
const LIMIT: i64 = 7
fn crc32(n: i64) -> i64
    require n < 100
    return n * LIMIT
end
fn main()
    const p: *Point = alloc Point { x: 4, name: "p" }
    const k: i64 = 3
    mut s = Same { same: 5 }
    s.same = same(s.same) + s.same
    println(apply(fn(n: i64) -> i64 return n + k end, 1) + wrapped(5).v + p.area() + crc32(6) + s.same)
    println(f"{p.clone(ambient)}")
end
B

cat > "$WORK/reader.py" <<'P'
"""The reader of the emitted C: the names of the program's functions, and where one stands plain."""
import re
OWN = "__blitz_own_"
TOKEN = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'|[A-Za-z_]\w*|\.?\d(?:[eEpP][+-]|[\w.])*|->|\\\n|\n|[ \t\r]+|.', re.S)


def plain(c):
    """(the names of the functions the program defines, [each function's name that stands where only its own name may, and
    each own name where a word is the C compiler's], [functions defined by a plain name])."""
    # What is C's: the bound headers, and what calls their functions. It ends where the options that a header may leave are put back.
    c_to = c.rfind("\n#pragma GCC pop_options\n")
    c_from = c.find("// --- @extern bindings ---")
    if c_from < 0:
        c_to = c_from
    names = set(re.findall(r"\b" + OWN + r"(\w+)", c))
    bad, heads = [], []
    attribute = -1             # the open parentheses of an `__attribute__`: its own words stand in two
    depth, directive, start, last, aggregate, head = 0, "", True, "", 0, []
    for m in TOKEN.finditer(c):
        t, at = m[0], m.start()
        if t == "\n":
            directive, start = "", True
            continue
        if t.isspace() or t == "\\\n" or t.startswith(("//", "/*")):
            continue
        if t == "#" and start:
            directive = t
        elif directive == "#":
            directive = t          # `define`: what follows is C; `line`, `include` and `pragma`: it is none
            continue
        if t == "__attribute__":
            attribute = 0
        elif attribute >= 0 and t in "()":
            attribute += 1 if t == "(" else -1
            attribute = attribute or -1
        start = False
        theirs = c_from <= at < c_to
        if t[0].isalpha() or t[0] == "_":
            if attribute == 2 or directive == "pragma":
                if t.startswith(OWN):
                    bad.append("a word of the C compiler's, " + t + ": " + c[c.rfind("\n", 0, at) + 1:c.find("\n", at)].strip()[:120])
            elif t in names and not theirs and not aggregate and directive not in ("line", "include") and last not in (".", "->"):
                bad.append(t + ": " + c[c.rfind("\n", 0, at) + 1:c.find("\n", at)].strip()[:120])
        last = t
        if directive:
            continue
        if depth == 0 and t not in "{};":
            head.append(t)
        if t == ";" and depth == 0:
            head = []
        if t == "{":
            if depth == 0:
                text = " ".join(head)
                # An aggregate's definition, or a function's: `<type> <name> ( … )` with no `=`, its name bare or in parentheses.
                aggregate = int(re.match(r"(?:typedef |static |const )*(?:struct|union|enum)\b[^()=]*(?:__attribute__ \( .* \) )?[^()=]*$", text) is not None)
                text = re.sub(r"__attribute__ \( \( .*? \) \) ", "", text)
                f = None if aggregate or "=" in head else re.search(r" \( (\w+) \) \(", text) or re.search(r"(\w+) \(", text)
                if f and not theirs and f[1] != "main" and not f[1].startswith("__blitz_"):
                    heads.append(f[1])
                head = []
            depth += 1
        elif t == "}":
            depth -= 1
            if depth == 0:
                aggregate = 0
    return names, bad, heads


def compilers(c):
    """The words that the C hands to the C compiler: in each `__attribute__((…))` and each `#pragma`, but the runtime's names.
    What it asks about a binding is a C text too, as comments (tools/cflags.sh, blz_extern_ask)."""
    c = re.sub(r"^//\? ", "", c, flags=re.M)
    c = re.sub(r'"(?:\\.|[^"\\\n])*"', '""', c)
    text = " ".join([*re.findall(r"^\s*#\s*pragma\b(.*)", c, re.M), *re.findall(r"__attribute__\s*\(\((.*?)\)\)", c)])
    return {w for w in re.findall(r"[A-Za-z_]\w*", text) if not w.startswith("__")}
P

cat > "$WORK/added.py" <<'P'
"""A program with functions added, and what the compiler makes of it."""
import os, re, subprocess, sys
BLITZC, REPO = sys.argv[1:3]
ENV = dict(os.environ, BLITZ_HOME=REPO)
STD = "length data value ok error capacity arena keys status stdout size mtime kind next items".split()
FN = re.compile(r"^fn main\([^\n]*\n", re.M)


def run(cmd, **more):
    return subprocess.run(cmd, capture_output=True, text=True, errors="replace", **more)


def emit(path, src, d, *flags, to="one.c"):
    more = {} if flags else {"BLITZ_UNITS_DIR": d + "/u"}
    r = run([BLITZC, *(["run"] if "fn main" in src else []), *flags, path, d + "/" + to], cwd=REPO, env=dict(ENV, **more))
    return r.stdout + r.stderr if r.returncode or not os.path.exists(d + "/" + to) else ""


def named_in(src):
    """The names of the program's fields, payloads and locals, and of std/'s fields."""
    return [*re.findall(r"^\s+(\w+): ", src, re.M), *re.findall(r"\((\w+)\) =>", src), *re.findall(r"\b(?:const|mut) (\w+)", src), *STD]


def hostile(src, words, d, file="hostile.blz"):
    """(the names of the functions that the program got, one of each of the words and a call of each; what the compiler refuses)."""
    m = FN.search(src)
    have = set(re.findall(r"\bfn (\w+)", src))
    names = [n for n in dict.fromkeys(words) if n not in have and n[0].islower()][:50]
    q = d + "/" + file
    for _ in range(12):
        text = (src[:m.start()] + "".join(f"fn {n}(nqz: i64) -> i64\n    return nqz + {i}\nend\n" for i, n in enumerate(names)) + m[0]
                + "".join(f'    if {n}(1) != {i + 1} println("{n} is not ours") end\n' for i, n in enumerate(names)) + src[m.end():])
        with open(q, "w") as f:
            f.write(text)
        said = emit(q, text, d)
        if not said:
            return names, ""
        if "E_IMPORT_NOT_FOUND" in said:
            return [], ""          # (its other files are beside it: the program as it is was read)
        # A name that the language keeps is refused, by name.
        left = [n for n in names if n not in set(re.findall(r"['`](\w+)", said))]
        if len(left) == len(names):
            return names, said
        names = left
    return names, "refused twelve times"
P

cat > "$WORK/corpus.py" <<'P'
import concurrent.futures, glob, os, re, sys
BLITZC, REPO, WORK, JOBS = sys.argv[1:5]
FLAGS = sys.argv[5:] + ["-O0", "-w", "-I", REPO + "/lib"]
sys.path.insert(0, WORK)
from added import emit, hostile, named_in, run
from reader import OWN, plain


def judged(cc, c, flags):
    r = run([cc, *FLAGS, *flags, "-c", c, "-o", c + ".o"])
    if r.returncode:
        return [f"{cc} doesn't compile {os.path.basename(c)}: {next((l for l in r.stderr.splitlines() if 'error' in l), '')[:300]}"]
    with open(c, encoding="utf-8", errors="replace") as f:
        names, bad, heads = plain(f.read())
    bad = [f"{os.path.basename(c)}: a function's own name, {b}" for b in bad] + [f"{os.path.basename(c)}: a function defined as {h}" for h in heads]
    said = [l.split() for l in run(["nm", "-g", c + ".o"]).stdout.splitlines()]
    defined, asked = [s[-1] for s in said if s[-2] != "U"], [s[-1] for s in said if s[-2] == "U"]
    if not said:
        bad.append("nm says nothing of " + os.path.basename(c))
    bad += [f"{os.path.basename(c)}: {n} is a name that a library can find" for n in defined if n != "main" and not n.startswith(("__blitz_", "___blitz_"))]
    bad += [f"{os.path.basename(c)}: asks another object for {n}" for n in asked if n in names or n.startswith(OWN) and os.path.basename(c) == "one.c"]
    # (`__func__` is no text yet: part 4.)
    text = run([cc, *FLAGS, *flags, "-E", "-P", c]).stdout
    bad += [f"{os.path.basename(c)}: a text says {s[:80]}" for s in re.findall(r'"(?:\\.|[^"\\\n])*"', text) if OWN in s and s != f'"{OWN}"']
    return bad


def one(job):
    path, more = job
    d = os.path.join(WORK, ("h_" if more else "") + os.path.relpath(path, "/").replace("/", "_"))
    os.makedirs(d + "/u")
    with open(path, encoding="utf-8") as f:
        src = f.read()
    names, said = hostile(src, named_in(src), d) if more else ([], emit(path, src, d))
    if said or not os.path.exists(d + "/one.c"):
        return None, 0, [said[:300]] if more and said else []
    inc = ["-I", os.path.dirname(path)]
    units, bad = sorted(glob.glob(d + "/u/u*.c")), judged("gcc" if more else "clang", d + "/one.c", inc)
    for c in units:
        bad += judged("clang", c, inc + ["-DBLITZ_UNIT_PROGRAM", "-include", d + "/u/prefix.h"])
    return len(units), len(names), bad


paths = [WORK + "/kinds.blz", WORK + "/errors.blz"] + sorted(glob.glob(REPO + "/rosetta/*/main.blz")) + sorted(glob.glob(REPO + "/test/test_extern*.blz")) + sorted(glob.glob(REPO + "/tools/lc_model_safe/resource_*.blz"))
jobs = [(p, False) for p in paths] + [(p, True) for p in paths[:1] + paths[1:70:3]]
with concurrent.futures.ThreadPoolExecutor(int(JOBS)) as pool:
    got = list(pool.map(one, jobs))
failed = 0
for (p, more), (cut, _, bad) in zip(jobs, got):
    if bad:
        failed = 1; print(f"  ✗ {os.path.relpath(p, REPO)}{', functions added' if more else ''}: " + "; ".join(bad[:4]))
built, cut, added = sum(g[0] is not None for g in got), sum(bool(g[0]) for g in got), sum(g[1] for g in got)
if not got[0][0]:
    failed = 1; print("  ✗ the program with one function of each kind is not built and cut")
if built < 80 or cut < 70 or added < 500:
    failed = 1; print(f"  ✗ only {built} programs were built, {cut} cut and {added} functions added: this test reads less than it says")
print(f"  {built} programs, {cut} of them in units too; {added} functions added")
sys.exit(failed)
P
python3 "$WORK/corpus.py" "$BLITZC" "$REPO" "$WORK" "$JOBS" $BLZ_CSEM || FAILED=1

# The reader sees a name that was missed: one call of each kind put back.
python3 - "$WORK" <<'P' || fail "the reader of the emitted C does not see a name that the compiler missed"
import glob, sys
sys.path.insert(0, sys.argv[1])
from reader import plain
with open(glob.glob(sys.argv[1] + "/tmp*kinds.blz/one.c")[0] if glob.glob(sys.argv[1] + "/tmp*kinds.blz/one.c") else glob.glob(sys.argv[1] + "/*_kinds.blz/one.c")[0]) as f:
    c = f.read()
assert plain(c)[1:] == ([], [])
for own, its in (("__blitz_own_crc32(6", "crc32(6"), ("i64 __blitz_own_same(", "i64 same("), ("#define __blitz_own_", "#define ")):
    assert own in c, own
    assert plain(c.replace(own, its, 1))[1], own
# And one too many, on the word of an attribute and in a pragma; the plain word there is right.
for right, wrong in (("cleanup(left)", "__blitz_own_cleanup(left)"), ("used", "__blitz_own_used")):
    line = "void f(void) {\n#pragma GCC %s\n    int a __attribute__((%s)) = 1;\n}\n"
    more = c + "int __blitz_own_cleanup(int), __blitz_own_used(int);\n"
    assert plain(more + line % ("push", right))[1:] == ([], []) or plain(more + line % ("push", right))[1] == [], right
    assert plain(more + line % ("push", wrong))[1] and plain(more + line % (wrong, right))[1], wrong
P

# 2. The names are the C compilers' own: each says which of the C library's names it has a function of.
cat > "$WORK/builtins.py" <<'P'
import os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
BLITZC, REPO, WORK, JOBS = sys.argv[1:5]
SEM = sys.argv[5:]
KINDS = {"i32": ("(c: i32) -> i32", "c * 1000 + {i}", "(65)", "65000 + {i}"), "i64": ("(c: i64) -> i64", "c * 1000 + {i}", "(-65)", "{i} - 65000"),
         "f64": ("(x: f64) -> f64", "x * 1000.0 + {i}.0", "(0.5)", "500.0 + {i}.0"), "f64f64": ("(x: f64, y: f64) -> f64", "x * 1000.0 + y + {i}.0", "(0.5, 2.0)", "502.0 + {i}.0")}


def run(cmd, **more):
    return subprocess.run(cmd, capture_output=True, text=True, errors="replace", **more)


names = set()
for lib in ("libc.so.6", "libm.so.6"):
    names |= set(re.findall(r" [TWi] ([a-z][a-z0-9_]*)\b", run(["nm", "-D", "--defined-only", run(["gcc", "-print-file-name=" + lib]).stdout.strip()]).stdout))
with open(WORK + "/ask.c", "w") as f:
    f.write("struct q { int a; };\n" + "".join(f"struct q {n}(struct q);\n" for n in sorted(names)))
known = set()
for cc in (["gcc", "-Wbuiltin-declaration-mismatch"], ["clang", "-Wincompatible-library-redeclaration", "-ferror-limit=0"]):
    said = run([*cc, "-fsyntax-only", WORK + "/ask.c"]).stderr
    own = {n for l in said.splitlines() if "built-in function" in l or "library function" in l for n in re.findall(r"['‘](\w+)['’]", l)} & names
    if len(own) < 100:
        sys.exit(f"  ✗ {cc[0]} names {len(own)} functions of its own: the test reads less than it says")
    known |= own


def one(kind):
    sig, body, args, want = KINDS[kind]
    left, d = sorted(known), f"{WORK}/b_{kind}"
    for _ in range(40):
        with open(d + ".blz", "w") as f:
            f.write("".join(f"fn {n}{sig}\n    return {body.format(i=i)}\nend\n" for i, n in enumerate(left)) + "fn main()\n"
                    + "".join(f'    if {n}{args} != {want.format(i=i)} println("{n}") end\n' for i, n in enumerate(left)) + '    println("end")\nend\n')
        r = run([BLITZC, "run", d + ".blz", d + ".c"], cwd=REPO)
        if r.returncode == 0:
            break
        said = set(re.findall(r"['`](\w+)['`(]", r.stdout + r.stderr))
        if not said & set(left):
            return 0, [f"{kind}: {(r.stdout + r.stderr)[:300]}"]
        left = [n for n in left if n not in said]
    bad = []
    for cc, opt in (("clang", "-O0"), ("clang", "-O3"), ("gcc", "-O0"), ("gcc", "-O3")):
        exe = f"{d}_{cc}{opt}"
        r = run([cc, *SEM, opt, "-w", "-I", REPO + "/lib", d + ".c", "-o", exe, "-lm"])
        got = r.stderr[:300] if r.returncode else run([exe]).stdout
        if got != "end\n":
            bad.append(f"{kind}, {cc} {opt}: these are not ours: {' '.join(got.split()[:12])}")
    return len(left), bad


with ThreadPoolExecutor(int(JOBS)) as pool:
    got = list(pool.map(one, KINDS))
bad = [b for _, m in got for b in m]
for b in bad:
    print("  ✗", b)
print(f"  {len(known)} names of functions that a C compiler has its own of; {', '.join(f'{n} by {k}' for k, (n, _) in zip(KINDS, got))}")
sys.exit(1 if bad or min(n for n, _ in got) < 60 else 0)
P
python3 "$WORK/builtins.py" "$BLITZC" "$REPO" "$WORK" "$JOBS" $BLZ_CSEM || FAILED=1

# 3. The library has a function of the name of each of the program's, and does something else.
cat > "$WORK/names.c" <<'C'
#include <ctype.h>
#undef toupper
long same(long n) { return n + 100; }
long lib_sum(long a, long b) { return a + b; }
long lib_total(long n) { return lib_sum(n, 1000); }
long v2_twice(long n) { return n * 3; }
long same_sum(long a, long b);
long asks(long n) { return same_sum(n, 1000); }
long shout(long c) { return toupper((int)c); }
long Held_destroy(long n) { return n + 7; }
C
printf 'long same_sum(long a, long b) { return a + b; }\n' > "$WORK/more.c"
for f in names more; do gcc $BLZ_CSEM -O1 -c "$WORK/$f.c" -o "$WORK/$f.o" || fail "$f.c does not compile"; done
ar rcs "$WORK/libblznames.a" "$WORK/names.o" "$WORK/more.o"
mkdir "$WORK/shared"
gcc -shared -fPIC $BLZ_CSEM -O1 "$WORK/names.c" "$WORK/more.c" -o "$WORK/shared/libblznames.so" || fail "the shared library does not link"
cat > "$WORK/names.h" <<'C'
#include <stdint.h>
int64_t same(int64_t n);
/* As clang writes them where it reads them: a constructor, a table, a function that is not static; and an inline one. */
static int64_t early_v = 0;
__attribute__((constructor)) static void early(void) { early_v = same(1); }
int64_t (*open_table[])(int64_t) = { same };
int64_t open_function(int64_t n) { return same(n); }
static inline int64_t by_each(int64_t n) { return (early_v == 101) + (open_table[0](n) == n + 100) + (open_function(n) == n + 100) + (same(n) == n + 100); }
/* A macro of the name, a label of the name, and names that only the library's own code asks for. */
long lib_sum(long a, long b);
#define sum lib_sum
long lib_total(long n);
static inline int64_t total(int64_t n) { return lib_total((long)n); }
int64_t twice(int64_t n) __asm__("v2_twice");
static inline int64_t labelled(int64_t n) { return twice(n); }
long asks(long n);
long shout(long c);
static inline int64_t library_asks(int64_t n) { return asks((long)n); }
static inline int64_t lib_shout(int64_t c) { return shout((long)c); }
#include <ctype.h>
long Held_destroy(long n);
C
{
    for b in by_each total labelled library_asks lib_shout; do
        printf '@extern(header: "names.h", link: "blznames")\nfn %s(n: i64) -> i64 performs unsafe\nend\n' $b
    done
    printf '@extern(header: "names.h", link: "blznames", symbol: "same")\nfn lib_same(n: i64) -> i64 performs unsafe\nend\n'
    # `symbol:` beside a function of the program's with a macro's name, with a C compiler's own, and with one that the runtime is handed a pointer to.
    printf '@extern(header: "names.h", link: "blznames", symbol: "sum")\nfn by_macro(a: i64, b: i64) -> i64 performs unsafe\nend\n'
    printf '@extern(header: "names.h", symbol: "toupper")\nfn c_upper(c: i32) -> i32 performs unsafe\nend\n'
    printf '@extern(header: "names.h", link: "blznames", symbol: "Held_destroy")\nfn lib_held(n: i64) -> i64 performs unsafe\nend\n'
    printf '@derive(Destroy)\nstruct Held\n    n: i64\nend\nfn Held_destroy(self: *Held)\n    println(self.n)\nend\n'
    printf 'fn holds()\n    mut a = Arena.new(1024)\n    defer a.destroy()\n    mut h: *Held = Held_allocTracked(&a)\n    h.n = 77\nend\n'
    for f in same sum twice same_sum toupper; do printf 'fn %s(n: i64) -> i64\n    return n * 2000\nend\n' $f; done
    printf 'fn main() performs stdio, unsafe\n'
    for f in same sum twice same_sum toupper; do printf '    println(%s(1))\n' $f; done
    printf '    println(by_each(5))\n    println(total(5))\n    println(labelled(5))\n    println(library_asks(5))\n    println(lib_shout(97))\n    println(lib_same(5))\n    println(by_macro(5, 6))\n    println(c_upper(98))\n    println(lib_held(5))\n    holds()\nend\n'
} > "$WORK/names.blz"
WANT="2000 2000 2000 2000 2000 4 1005 15 1005 65 105 11 66 12 77 "
cat > "$WORK/calls.h" <<'C'
#include <stdint.h>
int64_t ours(int64_t n);
static inline int64_t header_calls(int64_t n) { return ours(n); }
C
printf '@extern(header: "calls.h")\nfn header_calls(n: i64) -> i64 performs unsafe\nend\nfn ours(n: i64) -> i64\n    return n\nend\nfn main() performs stdio, unsafe\n    println(ours(1) + header_calls(1))\nend\n' > "$WORK/calls.blz"
cd "$WORK" || exit 1
export LIBRARY_PATH="$WORK"
four_ways() {   # <program> <way> — what it prints: one unit, units, --release, one unit by gcc -O0
    case $2 in
        "one unit") BLITZ_UNITS=0 "$REPO/blitz.sh" run "$1.blz" ;;
        units) BLITZ_UNITS=1 "$REPO/blitz.sh" run "$1.blz" ;;
        --release) "$REPO/blitz.sh" run --release "$1.blz" ;;
        *) "$BLITZC" run "$1.blz" "$1.c" > /dev/null && gcc $BLZ_CSEM -O0 -w -I "$REPO/lib" -I . "$1.c" -o "$1.gcc" -lblznames -lm && "./$1.gcc" ;;
    esac 2>&1
}
for how in "one unit" units --release "gcc -O0"; do
    out=$(four_ways names "$how")
    [ "$(tr '\n' ' ' <<< "$out")" = "$WANT" ] || fail "$how: a name went to the wrong function: want $WANT" "$out"
    out=$(four_ways calls "$how")
    grep -q "undefined reference to [\`']ours'\|undefined symbol: ours" <<< "$out" || fail "$how: a header that calls a function of the program's is not refused by the function's name" "$out"
done
# The same library shared: its calls to itself are looked up as the program starts, in the program first.
for how in "one unit" units --release "gcc -O0"; do
    out=$(LIBRARY_PATH="$WORK/shared" LD_LIBRARY_PATH="$WORK/shared" four_ways names "$how")
    [ "$(tr '\n' ' ' <<< "$out")" = "$WANT" ] || fail "$how, a shared library: a name went to the wrong function: want $WANT" "$out"
done

# 4. The runtime is handed the name of a C function (`__func__`) for two reports: a string too long to say, and the
# dangling-pointer scan. What it hands on is the author's.
cat > said.c <<'C'
#include <preamble.h>
int main(void) {
    printf("%s %s %s\n", __blitz_said_fn("__blitz_own_crc32"), __blitz_said_fn("main"), __blitz_said_fn("__blitz_test_0"));
    __blitz_len_stop(1, "__blitz_own_crc32", "a.blz", 3);
}
C
gcc $BLZ_CSEM -O0 -w -I "$REPO/lib" said.c -o said -lm || fail "said.c does not compile"
out=$(./said 2>&1)
{ [ "$(head -1 <<< "$out")" = "crc32 main __blitz_test_0" ] && grep -q "built in crc32 (a.blz:3)" <<< "$out"; } || fail "the runtime prints the compiler's name of a function" "$out"
# (Each function that is handed one takes the word off: one more is seen here.)
taken=$(grep -v '^ *//' "$REPO/lib/preamble.h" | grep -c '__func__')
[ "$taken" -eq 5 ] || fail "lib/preamble.h hands on \`__func__\` in $taken places, not 5: does the new one print it by __blitz_said_fn?" "$(grep -n '__func__' "$REPO/lib/preamble.h")"
"$REPO/blitz.sh" run --trace=all --checked kinds.blz > trace.out 2>&1
{ grep -q "Point { x: 4" trace.out && ! grep -q "__blitz_own_" trace.out; } || fail "a trace says the compiler's name of a function" "$(grep -m4 __blitz_own_ trace.out || tail -5 trace.out)"

for how in "one unit" units --release; do
    out=$(four_ways errors "$how")
    [ "$(tr '\n' '|' <<< "$out")" = "2|one|two 3|three|8|empty|no place|21|LoadKind.Missing|chosen|" ] || fail "$how: an Error with a kind, beside functions of its constructors' words" "$out"
done

# 5. A grant is left by an attribute's function: it is the program's `fn cleanup` that must not become the attribute.
mkdir -p "$WORK/grants/data"
printf 'allow fs path("data/*")\n\npub fn quiet(n: i64) -> i64\n    return n + 1\nend\n' > "$WORK/grants/lib.blz"
cat > "$WORK/grants/main.blz" <<'B'
import "lib.blz"

fn main()
    println(quiet(1))
    const p = "ma".concat(ambient, "in.blz")
    match File.read(ambient, p)
        case Ok(t) => println(t.length > 0)
        case Error(e) => println(e.text)
    end
end
B
# (The wrapper of a binding that takes bytes stands between pragmas of its own.)
mkdir "$WORK/bytes"
printf 'static inline long first_byte(const char* p) { return p[0]; }\n' > "$WORK/bytes/bytes.h"
printf '@extern(header: "bytes.h")\n@writes(none) @keeps(none)\nfn first_byte(p: *u8) -> i64 performs unsafe\nend\nfn main() performs stdio, unsafe\n    println(first_byte("A".data))\nend\n' > "$WORK/bytes/bytes.blz"
cat > "$WORK/words.py" <<'P'
import concurrent.futures, glob, os, re, shutil, sys
BLITZC, REPO, WORK, JOBS = sys.argv[1:5]
SEM = sys.argv[5:]
sys.path.insert(0, WORK)
from added import FN, emit, hostile, run
from reader import OWN, compilers, plain


def text(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


# The words that the emitter's own source writes there: each has to be in some C that part 1 read, so that none is left out unseen.
source = ""
for path in glob.glob(REPO + "/src/codegen*.blz"):
    if not path.endswith("_test.blz"):
        source += "\n".join(l for l in text(path).splitlines() if re.search(r'"[^"]*(?:__attribute__|#pragma)', l) and re.search(r"emit|append", l)
                            and not l.lstrip().startswith("//")).replace('"', "\n").replace("\\", "\n") + "\n"
written = compilers(source)
read = set()
for c in glob.glob(WORK + "/*/one.c"):
    read |= compilers(text(c))
grants = WORK + "/grants/main.blz"
said = emit(grants, text(grants), WORK + "/grants", "--checked", to="checked.c")
if said:
    sys.exit(f"  ✗ the program with a grant is refused: {said[:300]}")
read |= compilers(text(WORK + "/grants/checked.c"))
if len(written) < 8 or written - read:
    sys.exit(f"  ✗ the emitter writes {len(written)} words to the C compiler, and no program that was read has {sorted(written - read)}")

# The fewest programs whose C has them all, the one with a grant first.
left, chosen = read - compilers(text(WORK + "/grants/checked.c")), []
for path in [grants, WORK + "/bytes/bytes.blz", WORK + "/names.blz", WORK + "/kinds.blz"] + sorted(glob.glob(REPO + "/rosetta/*/main.blz")):
    d = f"{WORK}/w{len(chosen)}"
    shutil.rmtree(d, ignore_errors=True)
    shutil.copytree(os.path.dirname(path), d, ignore=lambda at, names: [n for n in names if at == WORK and not n.startswith("names.") or n.startswith("lib") and not n.endswith(".blz")])
    if path == WORK + "/kinds.blz":
        shutil.copy(path, d)
    os.makedirs(d + "/u")
    refused = emit(path, text(path), d)
    if refused and path.startswith(REPO):
        continue                  # (it needs more than its own folder)
    if refused:
        sys.exit(f"  ✗ {os.path.basename(path)} is refused: {refused[:300]}")
    has = compilers(text(d + "/one.c")) & left
    if has or not chosen:
        left -= has; chosen.append((path, d))
    if not left:
        break
if left:
    sys.exit(f"  ✗ no program that runs has {sorted(left)}")


def said(d, file, c):
    """What the program says: by the launcher in units, with --release and with --checked, and built with no warning about an attribute."""
    env, got = dict(os.environ, BLITZ_UNITS="1"), []
    for how in ([], ["--release"], ["--checked"]):
        r = run([REPO + "/blitz.sh", "run", *how, file], cwd=d, env=env)
        got.append((r.stdout, r.returncode) if r.returncode == 0 else (r.stdout + r.stderr[-300:], r.returncode))
    for cc, opt in (("clang", "-O0"), ("gcc", "-O3")):
        # (Without `-w`, which would silence the error too. The runtime's own warnings are not the question: a system's header.)
        r = run([cc, *SEM, opt, "-Werror=attributes", "-isystem", REPO + "/lib", "-I", d, c, "-o", d + "/x_" + cc, "-lm", "-lblznames"])
        if r.returncode:
            got.append(next((l for l in r.stderr.splitlines() if "error:" in l), r.stderr[-300:]))
        else:
            r = run([d + "/x_" + cc], cwd=d)
            got.append((r.stdout, r.returncode))
    return got


def one(job):
    path, d = job
    file = os.path.basename(path)
    src = text(path)
    want = said(d, file, d + "/one.c")
    h = d + "/h"
    shutil.copytree(d, h, ignore=lambda at, names: [n for n in names if n in ("one.c", "checked.c", "u")])
    os.makedirs(h + "/u")
    names, refused = hostile(src, sorted(read), h, file)
    refused = refused or emit(h + "/" + file, src, h, "--checked", to="checked.c")
    if refused or not names:
        return 0, [f"{file}: {refused[:300] or 'no function was added'}"]
    bad = [b for c in [h + "/one.c", h + "/checked.c", *sorted(glob.glob(h + "/u/u*.c"))] for b in plain(text(c))[1]]
    got = said(h, file, h + "/one.c")
    for how, w, g in zip(("in units", "--release", "--checked", "clang -O0", "gcc -O3"), want, got):
        if w != g or not isinstance(w, tuple):
            bad.append(f"{how}: said {w!r:.200} without the functions, and {g!r:.300} with them")
    return len(names), bad


with concurrent.futures.ThreadPoolExecutor(int(JOBS)) as pool:
    got = list(pool.map(one, chosen))
failed = 0
for (path, _), (_, bad) in zip(chosen, got):
    if bad:
        failed = 1; print(f"  ✗ {os.path.relpath(path, REPO) if path.startswith(REPO) else path[len(WORK) + 1:]}, a function of each word of an attribute or a pragma: " + "; ".join(bad[:4]))
print(f"  {len(read)} words that the C compiler is handed in an attribute or a pragma, {sum(n for n, _ in got)} functions of their names in {len(chosen)} programs")
sys.exit(failed)
P
python3 "$WORK/words.py" "$BLITZC" "$REPO" "$WORK" "$JOBS" $BLZ_CSEM || FAILED=1

# 6. wasi-libc's stdout is written by its own `writev`.
. "$REPO/tools/wasi_toolchain.sh"
blz_wasi_toolchain 1
if [ -z "$WASI_MISSING" ]; then
    printf 'fn writev(n: i64) -> i64\n    return n + 1\nend\nfn main()\n    println(writev(1))\nend\n' > own.blz
    out=$("$REPO/blitz.sh" run --target=wasm32-wasip1 own.blz 2>&1)
    [ "$(tail -1 <<< "$out")" = 2 ] || fail "a program with a \`fn writev\` does not print on wasm32-wasip1" "$out"
else
    echo "  (wasm32-wasip1 was not run: $WASI_MISSING)"
fi

[ $FAILED -eq 0 ] && echo "✓ every function that a program defines has a name in C that only the compiler writes"
exit $FAILED
