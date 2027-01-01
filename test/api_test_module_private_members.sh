#!/usr/bin/env bash
# A private MEMBER of a type every module shares is the module's own (#740's
# DEBT(module-private-members), closed). Two modules may each add a private
# `Box_peek` to a pub `Box`, a `String_shout`, a `double_i64`, a generic
# `Vec_total<T>` and a bare generic `twice2<T>` used through a number, and each
# module's calls — `bx.peek()`, `Box_peek(&bx)`, `Box.peek(&bx)`, `s.shout()`,
# `n.double()`, `v.total()`, `Vec_total<i64>(&v)`, `n.twice2()` — reach its own.
# A receiver call builds its symbol from the receiver's type, so resolution asks
# for the calling module's member (TC_module_member); codegen asks the same
# question only where the checker records no callee — a receiver typed by a
# template's parameter (`peek_any<T>`), resolved in the TEMPLATE's module even
# when another module instantiates it (`a_peek_pub<Box>` from the root).
#
# Control rows: a `pub` member in two modules is still E_DUP_FN; a private
# member declared twice in one module is still E_DUP_FN; a third module that
# declares none is E_PRIVATE; the root's own private member and a module's each
# answer for their own calls.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(pwd)"
# shellcheck source=tools/cflags.sh
. "$REPO/tools/cflags.sh"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_mod_members.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
compile() { (cd "$1" && BLITZ_HOME="$REPO" "$BLITZC" main.blz out.c 2>&1 | grep -v '^C00' || true); }
run() { # dir -> program output, one line per value
    local diag; diag=$(compile "$1")
    [ -f "$1/out.c" ] || fail "$2 did not compile: $(head -3 <<< "$diag")"
    # shellcheck disable=SC2086  # BLZ_CSEM is a word list
    gcc $BLZ_CSEM -I "$REPO/lib" "$1/out.c" -o "$1/app" -lm -w -lpthread 2> "$1/gcc.log" || fail "$2: gcc: $(head -3 "$1/gcc.log")"
    "$1/app"
}

# ── The grid: modules a and b, each with the same private members ───────────
G="$DIR/grid"
mkdir -p "$G/shared"
cat > "$G/shared/box.blz" <<'EOF'
pub struct Box
    v: i64
end

pub fn Box_make(v: i64) -> Box
    return Box { v: v }
end
EOF
k=1
for m in a b; do
mkdir -p "$G/$m"
cat > "$G/$m/lib.blz" <<EOF
import "../shared/box.blz"

// Private members of types this module does not own.
fn Box_peek(b: *Box) -> i64
    return b.v * $k
end

fn String_shout(s: string) -> i64
    return s.length * $k
end

fn double_i64(n: i64) -> i64
    return n * 2 * $k
end

generic fn Vec_total<T>(v: *Vec<T>) -> i64
    return v.length * $k
end

generic fn twice2<T>(x: T) -> T
    return x
end

// A receiver typed by a template parameter: resolved per instance.
generic fn peek_any<T>(x: *T) -> i64
    return x.peek()
end

// Public, so another module may instantiate it: its member call still
// resolves in THIS module, where the template is written.
pub generic fn ${m}_peek_pub<T>(x: *T) -> i64
    return x.peek()
end

pub fn ${m}_run(arena: *Arena) -> i64
    mut bx: Box = Box_make(10)
    const s: string = "abc"
    const n: i64 = 5
    mut v: Vec<i64> = Vec.new(arena, 2)
    v.push(1)
    v.push(2)
    const r1: i64 = bx.peek() + Box_peek(&bx) + Box.peek(&bx)
    const r2: i64 = s.shout() + String_shout(s) + String.shout(s)
    const r3: i64 = n.double() + double_i64(n)
    const r4: i64 = v.total() + Vec_total<i64>(&v)
    const r5a: i64 = n.twice2()
    const r5b: i64 = twice2(n)
    const r6: i64 = peek_any<Box>(&bx)
    return r1 + r2 + r3 + r4 + r5a + r5b + r6
end
EOF
k=$((k * 100))
done
cat > "$G/main.blz" <<'EOF'
import "a/lib.blz"
import "b/lib.blz"
import "shared/box.blz"

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    println(a_run(&arena))
    println(b_run(&arena))
    mut bx: Box = Box_make(10)
    // Each module's public template, instantiated here: its x.peek() is the
    // member of the module the template is written in.
    println(a_peek_pub<Box>(&bx))
    println(b_peek_pub<Box>(&bx))
end
EOF
# a (k=1): 30 + 9 + 20 + 4 + 10 + 10 = 83; b (k=100): 3000 + 900 + 2000 + 400 + 10 + 1000 = 7310.
OUT=$(run "$G" "two modules with the same private members" | tr '\n' ' ')
[ "$OUT" = "83 7310 10 1000 " ] || fail "each module must call its own members, in every call form (got: $OUT)"
grep -q 'Mod_a__Box_peek' "$G/out.c" || fail "a's private member must be qualified by its module"
grep -q 'Mod_b__Box_peek' "$G/out.c" || fail "b's private member must be qualified by its module"
grep -q 'Mod_0a_0_0Vec_0total_i64' "$G/out.c" || fail "a's generic member's instance carries the qualifier, as a segment of its C name (Ty_instance_name)"
grep -q 'mod_a__double_i64' "$G/out.c" || fail "a's number member is qualified"
grep -q 'mod_0a_0_0twice2_i64' "$G/out.c" || fail "a's bare generic, used through a number, is qualified"

# ── Control rows ─────────────────────────────────────────────────────────────
mk() { mkdir -p "$DIR/$1/$(dirname "$2")"; cat > "$DIR/$1/$2"; }
row() { # name dir pattern
    local out; out=$(compile "$DIR/$2")
    grep -qE -- "$3" <<< "$out" || fail "$1 (got: $(head -3 <<< "$out"))"
}
box() { mk "$1" shared/box.blz <<'EOF'
pub struct Box
    v: i64
end
EOF
}

box r1
for m in a b; do mk r1 "$m/x.blz" <<EOF
import "../shared/box.blz"

pub fn Box_peek(b: *Box) -> i64
    return b.v
end
EOF
done
mk r1 main.blz <<'EOF'
import "a/x.blz"
import "b/x.blz"

fn main()
    println(1)
end
EOF
row "a pub member in two modules is still E_DUP_FN" r1 "E_DUP_FN: duplicate definition of function 'Box_peek'"

box r2
mk r2 a/x.blz <<'EOF'
import "../shared/box.blz"

fn Box_peek(b: *Box) -> i64
    return b.v
end

pub fn ax(b: *Box) -> i64
    return b.peek()
end
EOF
mk r2 a/y.blz <<'EOF'
import "../shared/box.blz"

fn Box_peek(b: *Box) -> i64
    return b.v + 1
end
EOF
mk r2 main.blz <<'EOF'
import "a/x.blz"
import "a/y.blz"

fn main()
    println(1)
end
EOF
row "a private member declared twice in one module is still E_DUP_FN" r2 "E_DUP_FN: duplicate definition of function 'Box_peek'"

box r3
for m in a b; do mk r3 "$m/x.blz" <<EOF
import "../shared/box.blz"

fn Box_peek(b: *Box) -> i64
    return b.v
end

pub fn ${m}x(b: *Box) -> i64
    return b.peek()
end
EOF
done
mk r3 c/x.blz <<'EOF'
import "../shared/box.blz"

pub fn cx(b: *Box) -> i64
    return b.peek()
end
EOF
mk r3 main.blz <<'EOF'
import "a/x.blz"
import "b/x.blz"
import "c/x.blz"
import "shared/box.blz"

fn main()
    mut b = Box { v: 1 }
    println(ax(&b) + bx(&b) + cx(&b))
end
EOF
OUT=$(compile "$DIR/r3")
grep -q "c/x.blz:4: E_PRIVATE: 'Box_peek' is private to module" <<< "$OUT" || fail "a third module that declares no such member must be E_PRIVATE at its call (got: $(head -3 <<< "$OUT"))"
if grep -qE "^[A-Za-z]+Error at [ab]/" <<< "$OUT"; then fail "the modules that declare the member must compile (got: $OUT)"; fi

box r4
mk r4 a/x.blz <<'EOF'
import "../shared/box.blz"

fn Box_peek(b: *Box) -> i64
    return b.v * 10
end

pub fn ax(b: *Box) -> i64
    return b.peek()
end
EOF
mk r4 main.blz <<'EOF'
import "a/x.blz"
import "shared/box.blz"

fn Box_peek(b: *Box) -> i64
    return b.v * 100
end

fn main()
    mut b = Box { v: 1 }
    println(ax(&b))
    println(b.peek())
    println(Box.peek(&b))
end
EOF
OUT=$(run "$DIR/r4" "the root's private member beside a module's" | tr '\n' ' ')
[ "$OUT" = "10 100 100 " ] || fail "the root's member and a module's each answer for their own calls (got: $OUT)"

echo "module private members: ok"
