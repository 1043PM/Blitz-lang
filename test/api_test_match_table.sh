#!/usr/bin/env bash
# A constant table written as a match on an integer reaches C as a `static
# const` array read by index (CodeGen_match_table, src/codegen_match.blz): every
# arm but the last `case _` maps keys that fill a range to a `return` of a
# constant. The table must return exactly what each arm's `return` returned —
# through the same `return`, so an `ensure` and a `defer` still apply — and
# every index outside the keys must run the `case _` arm. Any other match keeps
# its chain of tests: a gap in the keys, a value that is not a constant, a
# guard, a binding, an arm of two statements, a struct whose literal runs an
# invariant check, a range pattern, a single key. A value naming a top-level
# const is a constant — its folded value — but a parameter or a local of the
# same name is not, and keeps the chain.
#
# Read off the source: a function marked `// TABLE` holds a static table in the
# emitted C and one marked `// CHAIN` holds none; then every key and the indices
# just outside them print the value the arm returns, at -O0 and at -O2.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

SRC="$TMP/table.blz"
cat > "$SRC" <<'EOF'
struct P
    x: f32
    y: i64 = 7
end

struct Q
    v: i64
    invariant v >= 0
end

const TEN: i64 = 10
const NEG: i64 = -30
const BIG: i64 = 4000000000 * 3
const ON: bool = true

fn arg(arena: *Arena) -> i64
    const line: string = Stdin.readLine(arena, 64) ?? "0"
    return line.trim(arena).toInt() ?? 0
end

fn bump(p: *i64)
    raw(p[0]) = raw(p[0]) + 1
end

fn t_struct(i: u32) -> P // TABLE
    match i
        case 0 => return P { x: 0.5, y: 1 }
        case 1 => return P { x: 1.5 }
        case 2 => return P { x: -2.5, y: -3 }
        case _ =>
            eprintln("index out of range")
            exit(2)
    end
end

fn t_signed(k: i64) -> i64 // TABLE
    match k
        case 5 => return 10
        case 6 | 7 => return 20
        case 8 => return -30
        case _ => return 99
    end
end

fn t_order(k: u8) -> u8 // TABLE
    match k
        case 12 => return 3
        case 10 => return 1
        case 11 => return 2
        case _ => return 0
    end
end

fn t_bool(k: i32) -> bool // TABLE
    match k
        case 0 => return true
        case 1 => return false
        case 2 => return true
        case _ => return false
    end
end

fn t_ensure(k: u32) -> u32 // TABLE
    ensure result < 100
    match k
        case 0 => return 5
        case 1 => return 150
        case 2 => return 7
        case _ => return 0
    end
end

fn t_defer(k: u32, c: *i64) -> i64 // TABLE
    defer bump(c)
    match k
        case 0 => return 1
        case 1 => return 2
        case _ => return 3
    end
end

fn t_u16(k: u16) -> i64 // TABLE
    match k
        case 0 => return 1
        case 1 => return 2
        case _ => return 3
    end
end

fn t_i8(k: i8) -> i8 // TABLE
    match k
        case 126 => return 1
        case 127 => return 2
        case _ => return 3
    end
end

fn c_gap(k: i64) -> i64 // CHAIN
    match k
        case 0 => return 1
        case 2 => return 3
        case _ => return 0
    end
end

fn c_var(k: i64, v: i64) -> i64 // CHAIN
    match k
        case 0 => return v
        case 1 => return 2
        case _ => return 0
    end
end

fn c_guard(k: i64, v: i64) -> i64 // CHAIN
    match k
        case 0 if v > 0 => return 1
        case 1 => return 2
        case _ => return 0
    end
end

fn c_stmts(k: i64) -> i64 // CHAIN
    match k
        case 0 =>
            println("zero")
            return 1
        case 1 => return 2
        case _ => return 0
    end
end

fn c_invariant(k: i64) -> Q // CHAIN
    match k
        case 0 => return Q { v: 1 }
        case 1 => return Q { v: 2 }
        case _ => return Q { v: 0 }
    end
end

fn c_range(k: i64) -> i64 // CHAIN
    match k
        case 0 ..= 3 => return 1
        case 4 => return 2
        case _ => return 0
    end
end

fn t_const(k: i64) -> i64 // TABLE
    match k
        case 0 => return TEN
        case 1 => return NEG
        case 2 => return BIG
        case 3 => return 4
        case _ => return 0
    end
end

fn t_const_struct(k: u8) -> P // TABLE
    match k
        case 0 => return P { x: 1.5, y: NEG }
        case 1 => return P { x: 2.5, y: TEN }
        case _ => return P { x: 0.0, y: 0 }
    end
end

fn t_const_bool(k: u8) -> bool // TABLE
    match k
        case 0 => return ON
        case 1 => return false
        case _ => return false
    end
end

// A parameter named like the const: its value, not the const's.
fn c_shadow_param(k: i64, TEN: i64) -> i64 // CHAIN
    match k
        case 0 => return TEN
        case 1 => return 2
        case _ => return 3
    end
end

// A local named like the const.
fn c_shadow_local(k: i64, v: i64) -> i64 // CHAIN
    const NEG: i64 = v + 1
    match k
        case 0 => return NEG
        case 1 => return 2
        case _ => return 3
    end
end

// A local whose initializer reads the const it shadows: the table's name is
// the local (15), which its own C name carries.
fn c_shadow_self(k: i64) -> i64 // CHAIN
    const TEN: i64 = TEN + 5
    match k
        case 0 => return TEN
        case 1 => return 2
        case _ => return 3
    end
end

// A local of the same name in a sibling block shadows nothing where the
// table reads the name: it is the const (10).
fn t_shadow_sibling(k: i64, c: bool) -> i64 // TABLE
    if c
        const TEN: i64 = 1
        println(TEN)
    end
    match k
        case 0 => return TEN
        case 1 => return 2
        case _ => return 3
    end
end

fn c_one(k: i64) -> i64 // CHAIN
    match k
        case 0 => return 1
        case _ => return 0
    end
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    const op: i64 = arg(&arena)
    const x: i64 = arg(&arena)
    match op
        case 1 =>
            const p: P = t_struct(wrapping(x))
            println(p.x)
            println(p.y)
        case 2 => println(t_signed(x))
        case 3 => println(t_order(wrapping(x)))
        case 4 => println(t_bool(wrapping(x)))
        case 5 => println(t_ensure(wrapping(x)))
        case 6 =>
            mut c: i64 = 0
            println(t_defer(wrapping(x), &c))
            println(c)
        case 7 => println(t_u16(wrapping(x)))
        case 8 => println(t_i8(wrapping(x)))
        case 9 => println(c_gap(x) + c_var(x, 4) + c_guard(x, 1) + c_stmts(x) + c_invariant(x).v + c_range(x) + c_one(x))
        case 10 => println(t_const(x))
        case 11 =>
            const p: P = t_const_struct(wrapping(x))
            println(p.x)
            println(p.y)
        case 12 => println(t_const_bool(wrapping(x)))
        case 13 => println(c_shadow_param(x, 77))
        case 14 => println(c_shadow_local(x, 40))
        case 15 => println(c_shadow_self(x))
        case 16 => println(t_shadow_sibling(x, x == 0))
        case _ => println("no such case")
    end
end
EOF

"$BLITZC" "$SRC" "$TMP/table.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected the program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/table.c" -o "$TMP/t_O0" -O0 -lm -w -Werror=return-type || fail "gcc -O0 rejected the program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/table.c" -o "$TMP/t_O2" -O2 -lm -w -Werror=return-type || fail "gcc -O2 rejected the program"

# ── The emitted C: a table in every TABLE function, none in a CHAIN one ──────
tables=0; chains=0
while read -r name kind; do
    body=$(awk -v fn="$name" '$0 ~ "^[A-Za-z_][A-Za-z0-9_]* __blitz_own_" fn "\\(" && $0 ~ /\{$/ { inside = 1 } inside { print } inside && /^}/ { exit }' "$TMP/table.c")
    [ -n "$body" ] || fail "no C function $name in the emitted program"
    if [ "$kind" = TABLE ]; then
        grep -q 'static const .* __blitz_tab_' <<< "$body" || fail "$name is marked TABLE but was emitted as a chain"
        tables=$((tables + 1))
    else
        grep -q '__blitz_tab_' <<< "$body" && fail "$name is marked CHAIN but was emitted as a table"
        chains=$((chains + 1))
    fi
done < <(sed -nE 's/^fn ([a-z_0-9]+)\(.*\/\/ (TABLE|CHAIN)$/\1 \2/p' "$SRC")
[ "$tables" -ge 12 ] && [ "$chains" -ge 10 ] || fail "the marked functions were not all found ($tables tables, $chains chains)"

checks=0
# expect <op> <x> <printed>
expect() {
    local out rc bin
    for bin in "$TMP/t_O0" "$TMP/t_O2"; do
        out=$(printf '%s\n' "$1" "$2" | "$bin" 2>&1); rc=$?
        [ "$rc" -eq 0 ] || fail "case $1 ($2) stopped ($(basename "$bin")): $out"
        [ "$out" = "$3" ] || fail "case $1 ($2) ($(basename "$bin")): got $(printf %q "$out"), want $(printf %q "$3")"
        checks=$((checks + 1))
    done
}
# expect_stop <op> <x> <status> <text>: the run stops with <status>, stderr holding <text>.
expect_stop() {
    local rc bin
    for bin in "$TMP/t_O0" "$TMP/t_O2"; do
        printf '%s\n' "$1" "$2" | "$bin" > "$TMP/out" 2> "$TMP/err"; rc=$?
        [ "$rc" -eq "$3" ] || fail "case $1 ($2) ($(basename "$bin")): status $rc, want $3; stderr: $(cat "$TMP/err")"
        grep -qF "$4" "$TMP/err" || fail "case $1 ($2) ($(basename "$bin")): stderr has no '$4': $(cat "$TMP/err")"
        checks=$((checks + 1))
    done
}

expect 1 0 "0.5
1"
expect 1 1 "1.5
7"
expect 1 2 "-2.5
-3"
expect_stop 1 3 2 "index out of range"
expect_stop 1 -1 2 "index out of range"
expect 2 -5 99
expect 2 4 99
expect 2 5 10
expect 2 6 20
expect 2 7 20
expect 2 8 -30
expect 2 9 99
expect 3 9 0
expect 3 10 1
expect 3 11 2
expect 3 12 3
expect 3 13 0
expect 4 -1 false
expect 4 0 true
expect 4 1 false
expect 4 2 true
expect 4 3 false
expect 5 0 5
expect 5 2 7
expect 5 3 0
expect_stop 5 1 1 "postcondition"
expect 6 0 "1
1"
expect 6 1 "2
1"
expect 6 9 "3
1"
expect 7 1 2
expect 7 -1 3
expect 8 -128 3
expect 8 125 3
expect 8 126 1
expect 8 127 2
expect 9 0 "zero
10"
expect 9 1 9
expect 9 4 2
# Values that name a top-level const.
expect 10 -1 0
expect 10 0 10
expect 10 1 -30
expect 10 2 12000000000
expect 10 3 4
expect 10 4 0
expect 11 0 "1.5
-30"
expect 11 1 "2.5
10"
expect 11 2 "0
0"
expect 12 0 true
expect 12 1 false
expect 12 2 false
# A parameter or a local that shadows the const keeps its own value.
expect 13 0 77
expect 13 1 2
expect 14 0 41
expect 14 5 3
expect 15 0 15
expect 15 1 2
expect 16 0 "1
10"
expect 16 1 2

echo "PASS api_test_match_table.sh ($tables tables + $chains chains, $checks runs)"
