#!/usr/bin/env bash
# A checked element access `v[i]` / `s[i]` is a call of the runtime's
# `__blitz_bounds_index(index, length, expr, site)`, which returns the index or
# stops with the access's report (#391 rule 3) — never an inline test and stop.
# The receiver is evaluated once and before the index, and the length and the
# element are read after the index ran:
#   - a receiver that only reads (a name, a field chain through names) and an
#     index that writes nothing need no temporary — reading the receiver twice
#     yields the same container, and with nothing written no order is
#     observable;
#   - any other receiver is bound once, first, into a temporary;
#   - an index that may write (a call) is bound next, into a temporary, before
#     the length and the data are read.
#
# Each access line of the program below carries what its C must be:
#   `// DIRECT`  one call, and no temporary for the site;
#   `// BOUND`   one call, the receiver in a temporary, the index passed as is;
#   `// INDEX`   one call, the receiver and the index each in a temporary.
# An element access is also an operand. `+` and the other checked operators keep
# Blitz's left-to-right order with a temporary for the left operand where the
# order can be observed (CodeGen_ovf_order_free): an operand that writes, or
# two that can each stop. A line marked `// LEFT n` holds n such temporaries per
# instance — `s + v[i]` none, since `s` can neither write nor stop.
# The C is read for that; then the program runs at -O0 and -O2 and prints the
# element, or stops with the report `bounds: <expr> (index I, length N) at
# <file>:<line>` — the one the inline form printed (api_test_bounds_abort.sh
# pins its text too) — or, where an operand stops first, that operand's report.
# Inputs are read from stdin so the C compiler cannot fold a check away.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

SRC="$TMP/lowering.blz"
cat > "$SRC" <<'EOF'
struct Holder
    v: Vec<i64>
end

fn arg(arena: *Arena) -> i64
    const line: string = Stdin.readLine(arena, 64) ?? "0"
    return line.trim(arena).toInt() ?? 0
end

fn name(v: Vec<i64>, i: i64) -> i64
    return v[i]                                 // DIRECT
end

fn through(v: *Vec<i64>, i: i64) -> i64
    return v[i]                                 // DIRECT
end

fn field(h: *Holder, i: i64) -> i64
    return h.v[i]                               // DIRECT
end

fn byte(s: string, i: i64) -> i64
    return s[i]                                 // DIRECT
end

fn arith(v: Vec<i64>, i: i64) -> i64
    return v[i * 2 + 1]                         // DIRECT
end

fn put(v: *Vec<i64>, i: i64) -> i64
    v[i] = 40                                   // DIRECT
    return v[i] + 2                             // DIRECT
end

fn make(arena: *Arena) -> Vec<i64>
    return Vec.filled(arena, 2, 6)
end

fn call_recv(arena: *Arena, i: i64) -> i64
    return make(arena)[i]                       // BOUND
end

fn grid_at(g: Vec<Vec<i64>>, i: i64, j: i64) -> i64
    return g[i][j]                              // BOUND
end

fn grow(v: *Vec<i64>) -> i64
    for q in 0 .. 40
        v.push(q)
    end
    return 3
end

fn index_writes(v: *Vec<i64>) -> i64
    return v[grow(v)]                           // INDEX
end

fn wrap_index(v: Vec<i64>, i: i64) -> i64
    return v[wrapping(i + 1)]                   // INDEX
end

fn apply(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end

generic fn elem<T>(v: *Vec<T>, i: i64) -> T
    return v[i]                                 // DIRECT
end

fn sum_read(v: Vec<i64>, s: i64, i: i64) -> i64
    return s + v[i]                             // LEFT 0
end

fn sum_two(v: Vec<i64>, i: i64, j: i64) -> i64
    return v[i] + v[j]                          // LEFT 1
end

fn bump(v: *Vec<i64>) -> i64
    v[0] = 100
    return 1
end

fn sum_call(v: *Vec<i64>) -> i64
    return v[0] + bump(v)                       // LEFT 1
end

fn sum_len(v: *Vec<i64>) -> i64
    return v.length + v[grow(v)]                // LEFT 1
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    const op: i64 = arg(&arena)
    const i: i64 = arg(&arena)
    const j: i64 = arg(&arena)
    mut v: Vec<i64> = Vec.new(&arena, 3)
    v.push(10)
    v.push(11)
    v.push(12)
    mut h: Holder = Holder { v: v }
    mut g: Vec<Vec<i64>> = Vec.new(&arena, 2)
    g.push(v)
    match op
        case 1 => println(name(v, i))
        case 2 => println(through(&v, i))
        case 3 => println(field(&h, i))
        case 4 => println(byte("abc", i))
        case 5 => println(arith(v, i))
        case 6 => println(put(&v, i))
        case 7 => println(call_recv(&arena, i))
        case 8 => println(grid_at(g, i, j))
        case 9 => println(index_writes(&v))
        case 10 => println(wrap_index(v, i))
        case 11 => println(apply(i, fn(k: i64) -> i64
                return v[k]                     // DIRECT
            end))
        case 12 => println(elem<i64>(&v, i))
        case 13 => println(sum_read(v, j, i))
        case 14 => println(sum_two(v, i, j))
        case 15 => println(sum_call(&v))
        case 16 => println(sum_len(&v))
        case _ => println("no such case")
    end
end
EOF

"$BLITZC" "$SRC" "$TMP/l.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "the front end rejected the program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/l.c" -o "$TMP/l_O0" -O0 -lm -w || fail "gcc -O0 rejected the program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/l.c" -o "$TMP/l_O2" -O2 -lm -w || fail "gcc -O2 rejected the program"

# ── The emitted C: what each line's marker says ──────────────────────────
# A line's C is every emitted line that carries its site text, `"<file>:<line>")`
# — one per instance: a generic body is emitted per instance. Each instance
# holds one call per subscript the source line writes; the marker names the
# temporaries of its OUTERMOST access (an inner `g[i]` is its own direct access).
grep -qF "__blitz_bounds_abort(" "$TMP/l.c" && fail "an access still carries an inline test and stop:
$(grep -m3 -F "__blitz_bounds_abort(" "$TMP/l.c")"
lines=0
while IFS=: read -r line text; do
    site="\"$SRC:$line\")"
    inst=$(grep -cF "$site" "$TMP/l.c")
    [ "$inst" -ge 1 ] || fail "line $line emits no bounds call:$text"
    code=${text%%//*}
    subs=$(grep -oF "[" <<< "$code" | wc -l)
    c=$(grep -F "$site" "$TMP/l.c")
    calls=$(grep -oF "__blitz_bounds_index(" <<< "$c" | wc -l)
    [ "$calls" -eq $((inst * subs)) ] || fail "line $line: $inst instance(s) of $subs access(es), but $calls calls:$text
  $c"
    temps=$(grep -oE "__auto_type __exact_bv[0-9]+" <<< "$c" | wc -l)
    itemps=$(grep -oE "int64_t __blz_bi[0-9]+ =" <<< "$c" | wc -l)
    mark=$(sed -E 's|.*// ||' <<< "$text")
    case "$mark" in
        DIRECT) want="0 0" ;;
        BOUND)  want="$inst 0" ;;
        INDEX)  want="$inst $inst" ;;
        *) fail "line $line has an unknown marker: $mark" ;;
    esac
    [ "$temps $itemps" = "$want" ] || fail "line $line is marked $mark but binds $temps receiver and $itemps index temporaries:$text
  $c"
    lines=$((lines + 1))
done < <(grep -nE '// (DIRECT|BOUND|INDEX)$' "$SRC")
[ "$lines" -eq 13 ] || fail "the marked lines were not all found ($lines of 13)"
order=0
while IFS=: read -r line text; do
    c=$(grep -F "\"$SRC:$line\")" "$TMP/l.c")
    [ -n "$c" ] || fail "line $line emits no bounds call:$text"
    want=${text##*// LEFT }
    got=$(grep -oE "__blz_l[0-9]+ = " <<< "$c" | wc -l)
    [ "$got" -eq "$want" ] || fail "line $line binds $got left operand(s), its marker says $want:$text
  $c"
    order=$((order + 1))
done < <(grep -nE '// LEFT [0-9]+$' "$SRC")
[ "$order" -eq 4 ] || fail "the LEFT lines were not all found ($order of 4)"

checks=0
# expect_value <op> <i> <j> <printed>
expect_value() {
    local out rc bin
    for bin in "$TMP/l_O0" "$TMP/l_O2"; do
        out=$(printf '%s\n' "$1" "$2" "$3" | "$bin" 2>&1); rc=$?
        [ "$rc" -eq 0 ] || fail "case $1 ($2, $3) stopped ($(basename "$bin")): $out"
        [ "$out" = "$4" ] || fail "case $1 ($2, $3) ($(basename "$bin")): got $out, want $4"
        checks=$((checks + 1))
    done
}
# expect_stop <op> <i> <j> <report without its site> <line>
expect_stop() {
    local err rc bin
    for bin in "$TMP/l_O0" "$TMP/l_O2"; do
        printf '%s\n' "$1" "$2" "$3" | "$bin" > /dev/null 2> "$TMP/err"; rc=$?
        err=$(cat "$TMP/err")
        [ "$rc" -ne 0 ] || fail "case $1 ($2, $3) did not stop ($(basename "$bin"))"
        [ "$err" = "$4 at $SRC:$5" ] || fail "case $1 ($2, $3) ($(basename "$bin")): stderr
  got:  $err
  want: $4 at $SRC:$5"
        checks=$((checks + 1))
    done
}
at() { grep -nF -m1 "$1" "$SRC" | cut -d: -f1; }
body() { echo $(( $(at "$1") + 1 )); }   # the line after a function's header

MAX=9223372036854775807
expect_value 1 2 0 12
expect_stop 1 3 0 "bounds: v[i] (index 3, length 3)" "$(body 'fn name(')"
expect_stop 1 -1 0 "bounds: v[i] (index -1, length 3)" "$(body 'fn name(')"
expect_value 2 0 0 10
expect_stop 2 3 0 "bounds: v[i] (index 3, length 3)" "$(body 'fn through(')"
expect_value 3 1 0 11
expect_stop 3 -7 0 "bounds: h.v[i] (index -7, length 3)" "$(body 'fn field(')"
expect_value 4 2 0 99
expect_stop 4 3 0 "bounds: s[i] (index 3, length 3)" "$(body 'fn byte(')"
expect_value 5 0 0 11
expect_stop 5 1 0 "bounds: v[i * 2 + 1] (index 3, length 3)" "$(body 'fn arith(')"
# the index's own stop comes first
expect_stop 5 $MAX 0 "overflow: i * 2" "$(body 'fn arith(')"
# an element access is a place: the store lands in the caller's Vec
expect_value 6 1 0 42
expect_stop 6 5 0 "bounds: v[i] (index 5, length 3)" "$(body 'fn put(')"
expect_value 7 1 0 6
expect_stop 7 2 0 "bounds: make(arena)[i] (index 2, length 2)" "$(body 'fn call_recv(')"
expect_value 8 0 2 12
expect_stop 8 0 3 "bounds: g[i][j] (index 3, length 3)" "$(body 'fn grid_at(')"
# the receiver's stop comes before the index is looked at
expect_stop 8 1 9 "bounds: g[i] (index 1, length 1)" "$(body 'fn grid_at(')"
# the index grows the Vec past its capacity: the length checked and the data
# read are the grown ones — index 3 of a 43-element Vec is the first pushed
expect_value 9 0 0 0
expect_value 10 1 0 12
expect_stop 10 2 0 "bounds: v[wrapping(i + 1)] (index 3, length 3)" "$(body 'fn wrap_index(')"
expect_value 11 1 0 11
expect_stop 11 3 0 "bounds: v[k] (index 3, length 3)" "$(at 'return v[k]')"
expect_value 12 2 0 12
expect_stop 12 -1 0 "bounds: v[i] (index -1, length 3)" "$(body 'generic fn elem')"
# an operand that cannot stop or write leaves the order free; the access's own
# stop still comes before the addition's
expect_value 13 2 1 13
expect_stop 13 5 1 "bounds: v[i] (index 5, length 3)" "$(body 'fn sum_read(')"
expect_stop 13 0 $MAX "overflow: s + v[i]" "$(body 'fn sum_read(')"
# of two operands that can each stop, the left one's stop is reported
expect_value 14 0 1 21
expect_stop 14 5 7 "bounds: v[i] (index 5, length 3)" "$(body 'fn sum_two(')"
expect_stop 14 0 7 "bounds: v[j] (index 7, length 3)" "$(body 'fn sum_two(')"
# the left operand is read before a call on the right writes it — even one
# that only reads, and so could neither write nor stop itself
expect_value 15 0 0 11
expect_value 16 0 0 3

echo "PASS: $lines access lines are each one __blitz_bounds_index call with the temporaries their receiver and index need, $order keep their operands' order exactly where it is observable; $checks runs print the element or stop with the access's report"
