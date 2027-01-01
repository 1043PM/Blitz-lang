#!/usr/bin/env bash
# Two modules of ONE program that declare the same private surface coexist.
#
# A module is a directory, and a private name is the module's own business
# (IDIOMS "Visibility"). The program's modules shared one C namespace, so a
# private `helper`, `LIMIT` or `Acc` in one directory forbade the same name in
# any other (E_DUP_FN / E_DUP_TYPE / E_DUP_VAR). Every module but the program's
# root module now emits its private declarations under C names qualified by the
# module's directory (src/pkg_qualify.blz, PkgQ_qualifies) — the same mechanism
# that qualifies a package's privates.
#
# Asserted, end to end (compile, link, RUN):
#   1. the coverage grid — every declaration kind (fn, const, struct, union,
#      enum, machine, generic fn, generic struct, protocol + implement,
#      resource, compose, @derive'd helpers, a closure's HOF, @extern bindings)
#      used in every position (call, value, type, pattern, constructor, method,
#      generic instance, closure, machine event, test block) — in two modules
#      AND the root, each running its own;
#   2. the C: privates carry their module's qualifier, read off the directory
#      (`mod_a__`, `mod_lib_sb__` for lib/b/), the root's and every `pub` name
#      keep their clean spellings;
#   3. the control rows: a duplicate within ONE module is still E_DUP_FN /
#      E_DUP_VAR, a private named from another module is still E_PRIVATE, a C
#      or runtime name is T046 in any module, and a `pub` name clashes
#      program-wide (a private MEMBER of a shared type in two modules is
#      test/api_test_module_private_members.sh);
#   4. no text that leaves the compiler names a qualified spelling: diagnostics,
#      the running program's output (@derive(Show), a contract stop, a machine's
#      refusal), `cert`, `verify --json`, `graph query`, `doc`, `mutate --list`.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(pwd)"
# The flags that define what emitted C means (BLZ_CSEM), as every build passes them.
# shellcheck source=tools/cflags.sh
. "$REPO/tools/cflags.sh"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_mod_private.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

fail() { echo "FAIL: $1"; exit 1; }
# A qualified spelling: `mod_<path>__`, `std_m<dir>__` or `pkg_…__`, either case.
QUALIFIED='(^|[^A-Za-z0-9_])([Mm]od_[a-z0-9_]*__|[Ss]td_m[a-z0-9_]*__|[Pp]kg_[a-z0-9_]*__)[A-Za-z]'
no_leak() { # what text
    if grep -qE "$QUALIFIED" <<< "$2"; then
        fail "$1 names a module-qualified C spelling: $(grep -oE "$QUALIFIED[A-Za-z0-9_]*" <<< "$2" | head -3 | tr '\n' ' ')"
    fi
}
compile() { # dir -> out.c; prints diagnostics
    (cd "$1" && BLITZ_HOME="$REPO" "$BLITZC" main.blz out.c 2>&1 | grep -v '^C00' || true)
}
link() { # dir
    # shellcheck disable=SC2086  # BLZ_CSEM is a word list
    gcc $BLZ_CSEM -I "$REPO/lib" "$1/out.c" -o "$1/app" -lm -w -lpthread 2> "$1/gcc.log" \
        || fail "gcc rejected the emitted C of $1: $(head -5 "$1/gcc.log")"
}

# One module's source: the same private surface under every name; `k` makes
# the modules' results differ, so a wrong binding shows up in the sum.
mod_src() { # file tag k tests(0|1)
    local f="$1" tag="$2" k="$3"
    mkdir -p "$(dirname "$f")"
    cat > "$f" <<EOF
@derive(Show, Clone, Equal, Hash)
struct Acc
    n: i64
    tag: string
end

fn Acc_add(a: *Acc, k: i64)
    a.n = a.n + k
end

union Shape
    Circle(i64)
    Square(i64)
    Empty
end

enum Level
    Low
    High
end

machine Light
    state Off terminal
    state On
    on flip: Off -> On
    on shutdown: On -> Off
end

generic struct Box<T>
    v: T
end

generic fn Box_get<T>(b: *Box<T>) -> T
    return b.v
end

generic fn pick<T>(a: T, b: T) -> T
    return b
end

const LIMIT: i64 = $k

fn twice(n: i64) -> i64
    return n * 2
end

fn apply(x: i64, f: fn(i64) -> i64) -> i64
    return f(x)
end

fn nonzero(n: i64) -> bool
    return n != 0
end

fn divide(a: i64, b: i64) -> Result<i64>
    require nonzero(b)
    return Ok(a / b)
end

struct Meters
    n: i64
end

protocol Measured
    fn size(self: *Self) -> i64
end

implement Measured for Meters
    fn size(self: *Meters) -> i64
        return self.n
    end
end

resource Handle
    n: i64
end

implement Disposable for Handle
    fn close(self: *Handle)
        self.n = 0
    end
end

machine Door
    state Closed
    state Open
    state Off terminal
    on open: Closed -> Open
    on close: Open -> Closed
    on shutdown: Closed -> Off
end

machine Lock
    state Locked
    state Unlocked
    state Off terminal
    on unlock: Locked -> Unlocked
    on lock: Unlocked -> Locked
    on shutdown: Locked -> Off
end

compose DoorLock(door: Door, lock: Lock)
    invariant not (door.Open and lock.Locked)
    on open: door.Closed -> door.Open when lock.Unlocked
    on lock: lock.Unlocked -> lock.Locked when not door.Open
end

@extern(header: "<math.h>", link: "m", symbol: "cbrt")
fn cube_root(x: f64) -> f64 performs unsafe
end

@extern(header: "<ctype.h>")
fn isxdigit(c: i32) -> i32 performs unsafe
end

fn helper() -> i64
    mut a: Acc = Acc { n: $k, tag: "t" }
    a.add(1)
    Acc_add(&a, 1)
    const s = Shape.Circle(2)
    mut area: i64 = 0
    match s
        case Shape.Circle(r) => area = r * 3
        case Shape.Square(x) => area = x
        case Shape.Empty => area = 0
    end
    const lv: Level = Level.High
    mut l = Light { state: Light.Off }
    if l.flip().ok == false return -1 end
    mut b: Box<i64> = Box<i64> { v: 5 }
    const g: i64 = Box_get<i64>(&b)
    const p: i64 = pick(7, 9)
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const c: Acc = Acc_clone(&a, &arena)
    mut v: Vec<Acc> = Vec.new(&arena, 2)
    v.push(c)
    mut lvn: i64 = 0
    if lv == Level.High lvn = 1 end
    mut on: i64 = 0
    if l.state == Light.On on = 1 end
    const cl: i64 = apply(3, fn(n: i64) -> i64 return twice(n) + LIMIT end)
    mut eqn: i64 = 0
    if Acc_equal(&a, &a) eqn = 1 end
    const m = Meters { n: 4 }
    return a.n + area + lvn + on + g + p + v.length + cl + eqn + m.size()
end

pub fn ${tag}_num() -> i64
    return helper() + LIMIT
end

pub fn ${tag}_show(arena: *Arena) -> string
    const a: Acc = Acc { n: $k, tag: "t" }
    mut h: HashMap<Acc, i64> = HashMap.new(arena, 4)
    h.insert(a, LIMIT)
    mut l = Light { state: Light.Off }
    const refused = l.shutdown()
    mut dl = DoorLock { door: Door { state: Door.Closed }, lock: Lock { state: Lock.Locked } }
    mut opened: i64 = 0
    if dl.door.open().ok opened = 1 end
    if dl.lock.unlock().ok and dl.door.open().ok opened = opened + 10 end
    const hd = Handle { n: 5 }
    return f"{a} {h.get(a) ?? 0} {opened} {hd.n} {refused.error}"
end

pub fn ${tag}_c() -> f64 performs unsafe
    mut hex: f64 = 0.0
    if isxdigit(65) != 0 hex = 1.0 end
    return cube_root(27.0) + hex
end

pub fn ${tag}_div(n: i64) -> Result<i64>
    return divide(n, 0)
end
EOF
    if [ "$4" = 1 ]; then cat >> "$f" <<EOF

test "$tag runs its own privates"
    assertEq(twice(LIMIT), $k * 2)?
    mut a: Acc = Acc { n: 1, tag: "x" }
    a.add(LIMIT)
    assertEq(a.n, $k + 1)?
    assertEq(pick<i64>(1, LIMIT), LIMIT)?
end
EOF
    fi
}

# ── 1+2. The grid: two modules and the root, the same private names ──────────
P="$DIR/prog"
mod_src "$P/a/lib.blz" alpha 10 0
mod_src "$P/lib/b/lib.blz" beta 20 0
cat > "$P/main.blz" <<'EOF'
import "a/lib.blz"
import "lib/b/lib.blz"

// The root module's own private `helper` and `LIMIT`, beside both modules'.
const LIMIT: i64 = 5

fn helper() -> i64
    return 1000
end

fn main() performs unsafe
    mut arena = Arena.new(4096)
    defer arena.destroy()
    println(alpha_num() + beta_num() + helper() + LIMIT)
    println(alpha_show(&arena))
    println(beta_show(&arena))
    println(alpha_c() + beta_c())
    println(beta_div(4).error)
end
EOF
DIAG=$(compile "$P")
[ -f "$P/out.c" ] || fail "two modules with the same private names did not compile: $(head -5 <<< "$DIAG")"
no_leak "a build's diagnostics" "$DIAG"
link "$P"
RUN=$("$P/app" 2> "$P/stop.txt") && fail "the violated precondition must stop the program"
# helper: (k+2) + 6 + 1 + 1 + 5 + 9 + 1 + (6+k) + 1 + 4 = 2k + 36; num adds k.
# alpha 3*10+36 = 66, beta 3*20+36 = 96, root 1000 + 5.
[ "$(sed -n 1p <<< "$RUN")" = "1167" ] || fail "each module must run its OWN privates (got: $RUN)"
SHOW_A='Acc { n: 10, tag: "t" } 10 10 5 Invalid transition: shutdown cannot fire from the current state of Light'
[ "$(sed -n 2p <<< "$RUN")" = "$SHOW_A" ] || fail "module a's derived Show, hash map, composition, resource and machine refusal (got: $(sed -n 2p <<< "$RUN"))"
SHOW_B='Acc { n: 20, tag: "t" } 20 10 5 Invalid transition: shutdown cannot fire from the current state of Light'
[ "$(sed -n 3p <<< "$RUN")" = "$SHOW_B" ] || fail "module b's must be its own (got: $(sed -n 3p <<< "$RUN"))"
[ "$(sed -n 4p <<< "$RUN")" = "8" ] || fail "each module's @extern bindings must call their C functions (got: $(sed -n 4p <<< "$RUN"))"
STOP=$(cat "$P/stop.txt")
case "$STOP" in
    "precondition: nonzero(b) — divide(n, 0) at lib/b/lib.blz:"*) ;;
    *) fail "a contract stop must read the source names (got: $STOP)" ;;
esac
no_leak "the running program's output" "$RUN$STOP"

C="$P/out.c"
grep -q '^i64 __blitz_own_mod_a__helper(' "$C" || fail "module a's private helper must be qualified by its directory"
grep -q '^i64 __blitz_own_mod_lib_sb__helper(' "$C" || fail "module lib/b's private helper must be qualified by its path (lib/b -> lib_sb)"
grep -q '^i64 __blitz_own_helper(' "$C" || fail "the root module's private has no module in its C name"
grep -q '^i64 __blitz_own_alpha_num(' "$C" || fail "a pub function has no module in its C name"
grep -q 'Mod_a__Acc' "$C" || fail "a private type is qualified with an uppercase lead, as a type namespace"
grep -q 'Mod_lib_sb__Light_flip' "$C" || fail "a private machine's events follow their machine"
grep -q 'Mod_a__Meters_size' "$C" || fail "an implement method of a private type follows its type"
grep -q 'mod_0a_0_0pick_i64' "$C" || fail "a private generic's instances carry the qualifier, as a segment of their C name (Ty_instance_name)"
grep -q 'Mod_a__LIMIT' "$C" || fail "a private const is qualified"

# ── test blocks in two modules beside the root's ─────────────────────────────
T="$DIR/tests"
mod_src "$T/a/lib.blz" alpha 10 1
mod_src "$T/lib/b/lib.blz" beta 20 1
cat > "$T/main.blz" <<'EOF'
import "a/lib.blz"
import "lib/b/lib.blz"

fn helper() -> i64
    return 1000
end

test "the root sees both modules' publics"
    assertEq(helper(), 1000)?
    assertEq(beta_num() - alpha_num(), 30)?
end
EOF
DIAG=$(compile "$T")
[ -f "$T/out.c" ] || fail "test blocks in two modules did not compile: $(head -5 <<< "$DIAG")"
link "$T"
TRUN=$("$T/app" 2>&1) || fail "the test blocks failed: $TRUN"
grep -q "3 passed" <<< "$TRUN" || fail "every module's test block must run (got: $TRUN)"

# ── 3. Control rows ──────────────────────────────────────────────────────────
row() { # name dir pattern
    local out; out=$(compile "$DIR/$2")
    grep -q -- "$3" <<< "$out" || fail "$1 (got: $(head -3 <<< "$out"))"
    no_leak "$1" "$out"
}
mk() { mkdir -p "$DIR/$1/$(dirname "$2")"; cat > "$DIR/$1/$2"; }

mk r1 a/x.blz <<'EOF'
fn helper() -> i64
    return 1
end

pub fn ax() -> i64
    return helper()
end
EOF
mk r1 a/y.blz <<'EOF'
fn helper() -> i64
    return 2
end

const LIM: i64 = 1
const LIM: i64 = 2
EOF
mk r1 main.blz <<'EOF'
import "a/x.blz"
import "a/y.blz"

fn main()
    println(ax())
end
EOF
row "a duplicate within one module is still E_DUP_FN" r1 "E_DUP_FN: duplicate definition of function 'helper'"
row "a duplicate const within one module is still E_DUP_VAR" r1 "E_DUP_VAR: const 'LIM' is already declared"

mk r2 a/x.blz <<'EOF'
fn helper() -> i64
    return 1
end

struct Cursor
    at: i64
end

pub fn ax() -> i64
    return helper()
end
EOF
mk r2 main.blz <<'EOF'
import "a/x.blz"

fn main()
    const c = Cursor { at: 1 }
    println(ax() + helper() + c.at)
end
EOF
row "a private fn named from another module is still E_PRIVATE" r2 "E_PRIVATE: 'helper' is private to module"
row "a private type named from another module is still E_PRIVATE" r2 "E_PRIVATE: 'Cursor' is private to module"

mk r3 a/x.blz <<'EOF'
fn socket(n: i64) -> i64
    return n
end

struct Result
    v: i64
end

pub fn ax() -> i64
    return 1
end
EOF
mk r3 main.blz <<'EOF'
import "a/x.blz"

fn main()
    println(ax())
end
EOF
row "a libc name is T046 in a qualified module, as in the root" r3 "T046: function name 'socket'"
row "a runtime type name is T046 in a qualified module, as in the root" r3 "T046: struct name 'Result'"

mk r4 a/x.blz <<'EOF'
pub fn helper() -> i64
    return 1
end
EOF
mk r4 main.blz <<'EOF'
import "a/x.blz"

fn helper() -> i64
    return 2
end

fn main()
    println(helper())
end
EOF
row "a pub name keeps its program-wide C name" r4 "E_DUP_FN: duplicate definition of function 'helper'"

# ── 4. Tool output names the source spelling ─────────────────────────────────
cd "$P"
for cmd in "cert main.blz" "verify main.blz --json" "doc main.blz" "mutate main.blz --list" \
           "graph query main.blz callers twice" "graph query main.blz calls alpha_num" \
           "graph query main.blz decl alpha_num" "graph query main.blz contracts divide" \
           "graph query main.blz decl Light.flip"; do
    # shellcheck disable=SC2086
    OUT=$(BLITZ_HOME="$REPO" "$BLITZC" $cmd 2>&1 || true)
    [ -n "$OUT" ] || fail "\`$cmd\` printed nothing"
    no_leak "\`$cmd\`" "$OUT"
done
# A query by the source name finds a module's private, and names it so.
OUT=$(BLITZ_HOME="$REPO" "$BLITZC" graph query main.blz callers twice 2>&1)
grep -q '"callers":\[{"fn":"helper","file":"a/lib.blz"}\]' <<< "$OUT" || fail "graph query must resolve a private by its source name (got: $OUT)"
# The certificate keys a module's private by `<module>/<name>`: two modules'
# `helper` are two rows, beside the root's.
CERT=$(BLITZ_HOME="$REPO" "$BLITZC" cert main.blz 2>&1)
for k in '"helper":' '"a/helper":' '"lib/b/helper":'; do
    grep -qF "$k" <<< "$CERT" || fail "the certificate's effects must key $k (got: $(grep -o '"effects":{[^}]*' <<< "$CERT" | head -c 300))"
done

echo "module private collision: ok"
