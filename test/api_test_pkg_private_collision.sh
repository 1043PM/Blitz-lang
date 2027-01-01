#!/usr/bin/env bash
# Two packages — and a path dependency — that declare the SAME private surface
# coexist in one program.
#
# Blitz's namespace is flat and a name is its C symbol, so each package's
# private `helper`, `Acc`, `Acc_add`, `Shape`, `Level`, `Light`, `Box<T>`,
# `pick<T>` and `LIMIT` used to collide: E_DUP_FN / E_DUP_TYPE against names the
# consuming author never wrote and cannot rename. A package's private
# declarations are now emitted under names qualified by the package's identity
# (pkg_qualify.blz); the public API keeps its clean names.
#
# End to end: a file:// registry (the reference implementation `blitz install`
# reads), `blitz install`, then compile, link and RUN. Also asserted: the
# program's own `helper` coexists with both; a package private named from
# outside is still E_PRIVATE, naming the original; and what reaches the running
# program's output — @derive(Show), a contract violation — names what the
# package author wrote, not the qualified C name.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(pwd)"
ENGINE="$REPO/blitz.sh"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_pkg_private.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

fail() { echo "FAIL: $1"; exit 1; }

REG="$DIR/registry"

# One package source, the same private surface under every name; `k` makes the
# packages' results differ so a wrong binding shows up in the sum.
pkg_src() { # dir name version k
    local src="$1" name="$2" ver="$3" k="$4"
    mkdir -p "$src/util"
    printf '[package]\nname = "%s"\nversion = "%s"\nblitz = "0.13"\n' "$name" "$ver" > "$src/blitz.toml"
    # A second module inside the package, with a private of its own.
    cat > "$src/util/tools.blz" <<EOF
fn twice(n: i64) -> i64
    return n * 2
end

pub fn ${name}_tool(n: i64) -> i64
    return twice(n) + $k
end
EOF
    cat > "$src/$name.blz" <<EOF
import "util/tools.blz"

@derive(Show, Clone, Equal)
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

fn nonzero(n: i64) -> bool
    return n != 0
end

fn divide(a: i64, b: i64) -> Result<i64>
    require nonzero(b)
    return Ok(a / b)
end

fn helper() -> i64
    mut a: Acc = Acc { n: $k, tag: "t" }
    a.add(1)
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
    return a.n + area + lvn + on + g + p + v.length + ${name}_tool(1)
end

pub fn ${name}_num() -> i64
    return helper() + LIMIT
end

pub fn ${name}_show(arena: *Arena) -> string
    const a: Acc = Acc { n: $k, tag: "t" }
    return f"{a}"
end

pub fn ${name}_div(n: i64) -> Result<i64>
    return divide(n, 0)
end

fn risky(n: i64) -> Result<i64, Level.High | Level.Low>
    if n > 1 return Error(Level.High) end
    if n > 0 return Error(Level.Low, "low") end
    return Ok(n)
end

pub fn ${name}_risk(n: i64) -> Result<i64, NumberError.OutOfRange> allocs
    match risky(n)
        case Ok(v) => return Ok(v)
        case Error(Level.High, e) => return Error(NumberError.OutOfRange, "high: $name ".concat(ambient, e))
        case Error(Level, e) => return Error(NumberError.OutOfRange, e.text)
        case Error(_) => return Ok(-1)
    end
end
EOF
}

mk_pkg() { # name version k
    local name="$1" ver="$2" k="$3"
    local src="$DIR/build-$name"
    pkg_src "$src" "$name" "$ver" "$k"
    mkdir -p "$REG/$name/$ver"
    cp "$src/blitz.toml" "$REG/$name/$ver/blitz.toml"
    tar -czf "$REG/$name/$ver/$name-$ver.tar.gz" -C "$src" .
}
mk_pkg alpha 1.0.0 10
mk_pkg beta 2.1.0 20
# A path dependency OUTSIDE the project's tree, with the same privates again.
pkg_src "$DIR/gamma" gamma 0.3.0 30

PROJ="$DIR/proj"
mkdir -p "$PROJ/src" "$PROJ/.git"
cat > "$PROJ/blitz.toml" <<EOF
[package]
name = "app"
version = "0.1.0"
blitz = "0.13"

[deps]
alpha = "1.0.0"
beta = "2.1.0"

[deps.paths]
gamma = "../gamma"

[registry]
mirrors = ["file://$REG"]
EOF
OUT=$(cd "$PROJ" && "$ENGINE" install 2>&1) || fail "install failed: $OUT"

cat > "$PROJ/src/main.blz" <<'EOF'
import "alpha/alpha.blz"
import "beta/beta.blz"
import "gamma/gamma.blz"

// The program's own `helper`, beside three packages' private ones.
fn helper() -> i64
    return 1000
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    println(alpha_num() + beta_num() + gamma_num() + helper())
    println(alpha_show(&arena))
    println(alpha_risk(2).error)
    println(beta_risk(1).error)
    println(beta_div(4).error)
end
EOF
(cd "$PROJ" && BLITZ_HOME="$REPO" "$BLITZC" src/main.blz out.c > build.log 2>&1) \
    || fail "three packages with the same private names did not compile: $(grep -v '^C00' "$PROJ/build.log" | head -5)"
gcc -fwrapv -ffp-contract=off -I "$REPO/lib" "$PROJ/out.c" -o "$PROJ/app" -lm -w -lpthread 2> "$PROJ/gcc.log" \
    || fail "gcc rejected the emitted C: $(head -5 "$PROJ/gcc.log")"
# The third line violates a package's private precondition, which stops the
# program (R69 D1): the report goes to stderr and the exit is non-zero.
RUN=$("$PROJ/app" 2> "$PROJ/stop.txt") && fail "the violated precondition must stop the program"
# alpha: 11+6+1+1+5+9+1+12 = 46, +10 = 56; beta: 66 + 20 = 86; gamma: 86 + 30 = 116.
[ "$(echo "$RUN" | sed -n 1p)" = "1258" ] || fail "each package must run its OWN privates (got: $RUN)"
[ "$(echo "$RUN" | sed -n 2p)" = 'Acc { n: 10, tag: "t" }' ] || fail "@derive(Show) must print the name the author wrote (got: $(echo "$RUN" | sed -n 2p))"
# The kind of an Error is a member of a package's private enum, as the author wrote it.
[ "$(echo "$RUN" | sed -n 3p)" = 'high: alpha Level.High' ] || fail "a kind of a private enum must match its arm and print its source name (got: $(echo "$RUN" | sed -n 3p))"
[ "$(echo "$RUN" | sed -n 4p)" = 'low' ] || fail "a whole private enum must match its members (got: $(echo "$RUN" | sed -n 4p))"
STOP=$(cat "$PROJ/stop.txt")
case "$STOP" in
    "precondition: nonzero(b) — divide(n, 0) at .blitz/pkg/beta-2.1.0/beta.blz:92") ;;
    *) fail "a contract report must read the source names — the predicate and the call, as written (got: $STOP)" ;;
esac
# A public function's C name says no package; privates are qualified by identity.
grep -q '^i64 __blitz_own_alpha_num(' "$PROJ/out.c" || fail "a public function's C name must be its own name"
grep -q 'pkg_alpha_v1_p0_p0_m__helper' "$PROJ/out.c" || fail "alpha's private helper must be qualified by alpha's identity"
grep -q 'pkg_beta_v2_p1_p0_m__helper' "$PROJ/out.c" || fail "beta's private helper must be qualified by beta's identity"
grep -q 'pkg_gamma_v0_p3_p0_m__helper' "$PROJ/out.c" || fail "a path dependency's private helper must be qualified by its manifest's identity"
grep -q 'pkg_alpha_v1_p0_p0_mutil__twice' "$PROJ/out.c" || fail "a package's sub-directory module must carry its own qualifier"

# ── A package private named from OUTSIDE is still E_PRIVATE, naming the original ──
cat > "$PROJ/src/outside.blz" <<'EOF'
import "alpha/alpha.blz"

fn main()
    println(twice(2))
    const a: Acc = Acc { n: 1, tag: "x" }
end
EOF
OUT2=$(cd "$PROJ" && BLITZ_HOME="$REPO" "$BLITZC" src/outside.blz out2.c 2>&1) && fail "naming a package private from outside must not compile"
grep -q "E_PRIVATE: 'twice' is private" <<< "$OUT2" || fail "a private function named from outside must be E_PRIVATE (got: $OUT2)"
grep -q "E_PRIVATE: 'Acc' is private" <<< "$OUT2" || fail "a private type named from outside must be E_PRIVATE (got: $OUT2)"
if grep -q "kg_" <<< "$OUT2"; then fail "a diagnostic must never name the qualified spelling (got: $OUT2)"; fi

echo "pkg private collision: ok"
