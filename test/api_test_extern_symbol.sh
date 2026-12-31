#!/usr/bin/env bash
#
# The C function that an `@extern` binds is none that the emitted program defines itself
# (TC_check_extern_symbol, CodeGen_check_extern_symbols, #2146): the call would reach that one, in silence where the two
# signatures agree. Asked of every name, and of no list:
#   - each name that lib/ defines (tools/extern_known.py --list), by `symbol:` and, where Blitz
#     can write it, under its own name;
#   - each name that the emitted C of a program with one of every declaration defines, read off
#     that C, by `symbol:`.
# A function of the program's is none of them: it is `__blitz_own_<name>` in C (#2109), so its
# name beside a `symbol:` is the library's, and both run. In a file with no `main` a `pub` one keeps its name.
# And the other direction: a library's own name is bound and called, one too that has the first
# word of a name that the compiler makes (`Pt__pack` beside `Pt__check_invariants`), and so is
# each function of the C library that std/ binds under its own name (`exit`).
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_extern_symbol.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
python3 "$REPO/tools/extern_known.py" --list "$REPO" > "$TMP/list" || { echo "FAIL: no list of the names"; exit 1; }
cd "$TMP" || exit 1
cat > names.py <<'PY'
import os, re, subprocess, sys
repo, blitzc = sys.argv[1:3]
sys.path.insert(0, os.path.join(repo, 'tools'))
import extern_known
bad = 0

def fail(text):
    global bad
    bad = 1
    print('FAIL: ' + text)

def compiled(src):
    with open('t.blz', 'w') as f:
        f.write(src)
    p = subprocess.run([blitzc, 'run', 't.blz', 't.c'], capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr

def not_refused(names, own):
    """The names of @names for which no error stands at the line of a binding: by `symbol:`, or under its own name."""
    src, line = ['allow unsafe', ''], {}
    for i, n in enumerate(names):
        src += ['@extern(header: "lib.h")' if own else f'@extern(header: "lib.h", symbol: "{n}")',
                f'fn {n if own else "bound_x" + str(i)}() -> f64 performs unsafe', 'end']
        line[len(src) - 1] = n
    rc, out = compiled('\n'.join(src + ['fn main()', '    println(1)', 'end', '']))
    said = {line[int(l)] for l in re.findall(r':(\d+): [A-Z]\w+: ', out) if int(l) in line}
    return [n for n in names if n not in said] if rc else names

open('lib.h', 'w').write('double lib_one(void);\n')
open('lib.c', 'w').write('double lib_one(void) { return 42.5; }\n')
names = [l[4:].split(',')[0].strip() for l in open('list') if l.startswith('own ')]
if len(names) < 1000:
    fail(f'{len(names)} names of lib/: the list broke')
left = not_refused(names, False)
if left:
    fail(f'a `symbol:` may name {len(left)} of what lib/ defines: ' + ' '.join(left[:20]))
# Names that no declaration of Blitz's may have stop the parser, each with its own error.
plain = [n for n in names if re.fullmatch(r'[A-Za-z](_?[A-Za-z0-9])*', n) and n not in ('null', 'ptr', 'string') and not re.fullmatch(r'[iuf]\d+', n)]
left = not_refused(plain, True)
if left:
    fail(f'a binding may be named as {len(left)} of what lib/ defines: ' + ' '.join(left[:20]))

BODY = '''allow unsafe
allow stdio

const LIMIT: i64 = 3
enum K
    A
    B
end
union U
    X(i64)
    N
end
machine M
    state On
    state Off terminal
    on stop: On -> Off
end
@derive(Equal, Show)
struct Pt
    x: i64
    invariant x >= 0
end
protocol Sized
    fn area(self: *Self) -> i64
end
implement Sized for Pt
    fn area(self: *Pt) -> i64
        return self.x
    end
end
generic struct Box<T>
    v: T
end
generic fn biggest<T>(a: T, b: T) -> T
    if a > b return a end
    return b
end
fn helper() -> f64 return 1.5 end
fn twice(n: i64, f: fn(i64) -> i64) -> i64 return f(f(n)) end
fn of_enum(k: K) -> i64
    match k
        case K.A => return 1
        case K.B => return 2
    end
end
fn of_union(u: U) -> i64
    match u
        case U.X(x) => return x
        case U.N => return 0
    end
end
@extern(header: "lib.h", symbol: "NAME")
fn mine() -> f64 performs unsafe
end
fn main() performs unsafe, stdio
    const p = Pt { x: LIMIT }
    const b = Box<i64> { v: 3 }
    mut v: Vec<i64> = Vec.new(ambient, 1)
    v.push(1)
    mut m = M { state: M.On }
    m.stop()?
    mut names: HashMap<string, i64> = HashMap.new(ambient, 2)
    names.insert(" a ".trim(ambient), 1)
    println(helper())
    println(biggest(1, 2) + p.area() + b.v + v.length + of_enum(K.B) + of_union(U.X(2)) + of_union(U.N))
    println(twice(1, fn(x) -> i64 return x + 1 end))
    println(f"{p}")
    println(p.equal(&p))
    println(mine())
end
'''
rc, out = compiled(BODY.replace('NAME', 'lib_one'))
if rc:
    fail('a library\'s own name is refused: ' + out[:400])
else:
    c = open('t.c').read()
    flags = os.environ['BLZ_CSEM'].split()
    p = subprocess.run(['gcc', *flags, '-w', '-DBLITZ_UNCONTAINED', '-I', os.path.join(repo, 'lib'), 't.c', 'lib.c', '-o', 't', '-lm', '-lpthread'], capture_output=True, text=True)
    ran = '' if p.returncode else subprocess.run(['./t'], capture_output=True, text=True).stdout
    if ran.split()[-1:] != ['42.5']:
        fail('the library\'s function is not the one called: ' + p.stderr[:300] + ran)
    own = c[c.index('// --- Global Structs'):]
    open('own.c', 'w').write(own)
    made = set()
    extern_known.lib_names('own.c', made, set())
    # (`mine` is the binding itself, and `lib_one` the library's.)
    made = sorted(made - set(names) - {'mine', 'lib_one'})
    if len(made) < 40 or '__blitz_own_helper' not in made or 'LIMIT' not in made or 'helper' in made:
        fail(f'{len(made)} names of the emitted C: the reading broke')
    passed = [n for n in made if compiled(BODY.replace('NAME', n))[0] == 0]
    if passed:
        fail('a `symbol:` may name what the program defines: ' + ' '.join(passed))
rc, out = compiled('allow unsafe, stdio\n@extern(header: "lib.h")\nfn lib_one() -> f64 performs unsafe\nend\n'
                   '@extern(header: "lib.h", symbol: "lib_one")\nfn mine() -> f64 performs unsafe\nend\n'
                   'fn main() performs unsafe, stdio\n    println(lib_one() + mine())\nend\n')
if rc:
    fail('a library\'s function is refused to a binding under its own name, or to a second one: ' + out[:400])
# The program's function and the library's of one name: each call reaches its own.
open('twice.h', 'w').write('double helper(double);\n')
open('twice.c', 'w').write('double helper(double x) { return x + 40.5; }\n')
TWICE = '''allow unsafe, stdio
@extern(header: "twice.h", symbol: "helper")
fn library(x: f64) -> f64 performs unsafe
end
pub fn helper(x: f64) -> f64 return x * 2.0 end
pub fn both() performs unsafe, stdio
    println(helper(4.0))
    println(library(4.0))
end
'''
rc, out = compiled(TWICE + 'fn main() performs unsafe, stdio\n    both()\nend\n')
if rc:
    fail('a library\'s `helper` is refused beside the program\'s: ' + out[:400])
else:
    p = subprocess.run(['gcc', *flags, '-w', '-DBLITZ_UNCONTAINED', '-I', os.path.join(repo, 'lib'), 't.c', 'twice.c', '-o', 't', '-lm', '-lpthread'], capture_output=True, text=True)
    ran = p.stderr[:300] if p.returncode else subprocess.run(['./t'], capture_output=True, text=True).stdout
    if ran.split() != ['8.0', '44.5'] and ran.split() != ['8', '44.5']:
        fail('the program\'s `helper` and the library\'s: ' + ran)
with open('t.blz', 'w') as f:
    f.write(TWICE)
p = subprocess.run([blitzc, 't.blz', 't.c'], capture_output=True, text=True)
rc, out = p.returncode, p.stdout + p.stderr
if rc == 0 or 'E_FFI_REDECL: the `@extern` `library` binds' not in out:
    fail('a `symbol:` may name a `pub` function of a file with no `main`: ' + out[:300])
# A name that the compiler makes is refused, and not every name of its shape.
heads = sorted({n.split('__')[0] for n in (m.removeprefix('__blitz_own_') for m in made) if '__' in n.strip('_')})
if len(heads) < 4:
    fail('the names that the compiler makes of a declaration: ' + ' '.join(heads))
for h in heads:
    rc, out = compiled(BODY.replace('NAME', h + '__pack'))
    if rc:
        fail(f'a library\'s `{h}__pack` is refused beside a declaration `{h}`: ' + out[:300])
# std/'s bindings of the platform's own functions: an empty body that lib/ does not define.
RUN = {'exit': ('stdlib', 'c_exit(code: i32)', 'c_exit(3)', 3, ''),
       'sleep': ('unistd', 'c_sleep(s: u32) -> u32', 'println(c_sleep(0))', 0, '0\n')}
registry = set(re.findall(r'"([A-Za-z_]\w*)"', open(os.path.join(repo, 'src/ffi_registry.blz')).read()))
std = os.path.join(repo, 'std')
platform = {m[1] for f in os.listdir(std) if f.endswith('.blz')
            for m in re.finditer(r'^(?:pub )?fn (\w+)\(', open(os.path.join(std, f)).read(), re.M)} & registry - set(names)
if not platform or platform - set(RUN):
    fail('a function of the platform\'s that std/ binds has no program here: ' + ' '.join(platform - set(RUN)))
for n in sorted(platform & set(RUN)):
    header, sig, call, want_rc, want = RUN[n]
    rc, out = compiled(f'allow unsafe, stdio\n@extern(header: "<{header}.h>", symbol: "{n}")\nfn {sig} performs unsafe\nend\nfn main() performs unsafe, stdio\n    {call}\nend\n')
    if rc:
        fail(f'`{n}`, which std/ binds from the C library, is refused to a program: ' + out[:300])
        continue
    p = subprocess.run(['gcc', *flags, '-w', '-DBLITZ_UNCONTAINED', '-I', os.path.join(repo, 'lib'), 't.c', '-o', 't', '-lm', '-lpthread'], capture_output=True, text=True)
    r = subprocess.run(['./t'], capture_output=True, text=True) if p.returncode == 0 else None
    if r is None or (r.returncode, r.stdout) != (want_rc, want):
        fail(f'the binding of `{n}`: ' + (p.stderr[:300] if r is None else f'{r.returncode} {r.stdout!r}'))
if bad == 0:
    print(f'OK: {len(names)} names of lib/ by `symbol:`, {len(plain)} under their own, and {len(made)} of the emitted C, each refused; a library\'s own name runs')
sys.exit(bad)
PY
# shellcheck source=/dev/null
. "$REPO/tools/cflags.sh"
export BLZ_CSEM
python3 names.py "$REPO" "$BLITZC" || exit 1

# What the emitted C defines is known once it is written, so each way that writes C tells it, at
# the line of the `@extern`, and both of the two that are wrong.
cat > lib.h <<'H'
double Shape__Tag(double);
double limit(double);
H
cat > ways.blz <<'B'
union Shape
    Dot(i64)
end
const limit: i64 = 1
@extern(header: "lib.h", symbol: "Shape__Tag")
fn lib_tag(x: f64) -> f64 performs unsafe
end
@extern(header: "lib.h", symbol: "limit")
fn lib_limit(x: f64) -> f64 performs unsafe
end
fn both() -> f64 performs unsafe
    match Shape.Dot(limit)
        case Shape.Dot(n) =>
            if n > 1 return lib_tag(1.0) end
            return lib_limit(1.0)
    end
end
B
{ cat ways.blz; printf 'test "t"\n    assertEq(both(), 1.0)?\nend\n'; } > tests.blz
printf 'fn main() performs unsafe\n    println(both())\nend\n' >> ways.blz
printf 'fn more() -> i64 return 1 end\n' > pay.blz
FAILED=0
way() {
    local out n
    out="$("$@" 2>&1)"
    n="$(grep -oE "E_FFI_REDECL: the .@extern. .lib_(tag|limit). binds" <<< "$out" | sort -u | wc -l)"
    [ "$n" -eq 2 ] && grep -qE '(blz:|"line":) ?6' <<< "$out" && grep -qE '(blz:|"line":) ?9' <<< "$out" && return
    echo "FAIL: $n of the two wrong bindings told, or not at their lines, by: $*"; head -5 <<< "$out"; FAILED=1
}
api() { printf '{"mode": "full", "source": "ways.blz"}\n' | "$BLITZC" api; }
way "$REPO/blitz.sh" run ways.blz
way "$REPO/blitz.sh" run ways.blz --release
way "$REPO/blitz.sh" run ways.blz --target=wasm32-wasip1
way env BLITZ_UNITS=1 "$REPO/blitz.sh" run ways.blz
way env BLITZ_UNITS=0 "$REPO/blitz.sh" run ways.blz
way "$REPO/blitz.sh" test tests.blz
way "$BLITZC" run ways.blz ways.c --json
way api
# (graph patch tells the first failure of a file that has one before the edit.)
OUT="$("$REPO/blitz.sh" graph patch ways.blz --op "insert append payload=pay.blz" --dry-run 2>&1)"
grep -qF 'E_FFI_REDECL: the `@extern` `lib_tag` binds' <<< "$OUT" \
    || { echo "FAIL: graph patch takes the file"; FAILED=1; }
[ "$FAILED" -eq 0 ] && echo "OK: each way that writes C tells both"
exit "$FAILED"
