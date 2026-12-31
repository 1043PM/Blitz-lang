#!/usr/bin/env bash
# A `--trace=contracts` event says WHERE its clause is and WHAT it compared:
#   "at"         the clause's own <file>:<line>; a std file reads std/<file>.blz,
#                the way an import names it, on whatever machine compiled it
#   "lhs","rhs"  the two integer operands, when the predicate compares two
#                integers — the values its check compared and its stop prints
#
# The defect this pins (R76 V0.5): the event carried `passed` and
# nothing a reader could act on — not the clause's place, so the program's
# clauses could not be told from std's except by guessing at names, and not the
# operands, so a false predicate said only that it was false.
#
# Oracles:
#   1. every event's `at` is the line of the source that holds the clause — read
#      back out of the named FILE and compared with the event's `expr`, for the
#      program's file, a file it imports, and std's; no path is pinned by hand.
#   2. operands: the pair is exact (beyond 2^53, negative), is absent on a
#      predicate that is not an integer comparison, and on a FAILING check is
#      the pair the stop prints.
#   3. a stop INSIDE a struct invariant's predicate names the struct's file —
#      the checker is emitted outside any file's pass, and named `<unknown>`.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_trace_at.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
command -v jq >/dev/null || fail "jq is required to parse the trace"
build() {
    local name="$1"; shift
    local err
    err="$("$BLITZC" run "$name.blz" "$name.c" "$@" 2>&1)" || fail "blitzc rejected $name.blz" "$err"
    gcc $BLZ_CSEM -I "$REPO/lib" "$name.c" -o "$name.bin" -O0 -lm -lpthread -w 2>&1 || fail "gcc rejected $name.c"
}

mkdir -p helpers
cat > helpers/shape.blz <<'EOF'
pub struct Span
    lo: i64
    hi: i64
    invariant lo <= hi
end

pub fn clamp(n: i64, top: i64) -> i64
    require top >= 0
    ensure result <= top
    if n > top return top end
    return n
end
EOF

cat > at.blz <<'EOF'
import "helpers/shape.blz"

struct Counter
    value: i64
    invariant value >= 0
end

generic struct Pair<T>
    a: T
    b: T
    invariant a != b
end

fn half(n: i64) -> i64
    require n % 2 == 0
    ensure result * 2 == n
    return n / 2
end

fn named(s: string) -> bool
    require s.length > 0 and s.eq("x") == false
    return true
end

generic fn pick<T>(a: T, b: T) -> T
    require a != b
    return a
end

fn apply(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    println(half(10))
    println(named("abc"))
    println(pick<i64>(3, 4))
    mut v: Vec<i64> = Vec.new(&arena, 4)
    v.push(200)
    mut c = Counter { value: 1 }
    c.value = 2
    mut p = Pair<i64> { a: 5, b: 6 }
    p.a = 7
    const big: i64 = 9223372036854775807
    println(pick<i64>(big, 0 - big))
    println(apply(41, fn(n: i64) -> i64
        require n > 40
        return n + 1
    end))
    println(clamp(9, 5))
    mut s = Span { lo: 1, hi: 2 }
    s.hi = 3
end
EOF
build at --trace=contracts
./at.bin > out.txt 2> err.txt || fail "the traced program exited non-zero" "$(cat err.txt)"
jq -e . err.txt >/dev/null 2>&1 || fail "a trace line is not JSON" "$(cat err.txt)"

# ── 1. `at` is the line that holds the clause ───────────────────────────────
# A file the event names is opened where its spelling says it is: `std/…` under
# the checkout, anything else beside the program. The line it names must be the
# clause — its kind and its predicate, as the event reports them.
N=0
while IFS=$'\t' read -r at kind expr; do
    file="${at%:*}"; line="${at##*:}"
    case "$file" in
        std/*) path="$REPO/$file" ;;
        /*)    fail "an event names an absolute path" "$at" ;;
        *)     path="$TMP/$file" ;;
    esac
    [ -f "$path" ] || fail "an event's \`at\` names no file the program was compiled from" "$at"
    src="$(sed -n "${line}p" "$path" | sed 's/^[[:space:]]*//')"
    [ "$src" = "$kind $expr" ] || fail "an event's \`at\` is not the line of its clause" \
        "$(printf 'at:     %s\nevent:  %s %s\nsource: %s' "$at" "$kind" "$expr" "$src")"
    N=$((N + 1))
done < <(jq -r 'select(.trace == "contract") | [.at, .kind, .expr] | @tsv' err.txt | LC_ALL=C sort -u)
[ "$N" -ge 11 ] || fail "only $N distinct clauses were traced — the walk above checked too little" "$(cat err.txt)"
# Each of the three kinds of file is among them, so none of the cases above is vacuous.
FILES="$(jq -r 'select(.trace == "contract") | .at | sub(":[0-9]+$"; "")' err.txt | LC_ALL=C sort -u | tr '\n' ' ')"
[ "$FILES" = "at.blz helpers/shape.blz std/vec.blz " ] || fail "the events do not name the three files that hold the clauses" "$FILES"
[ "$(jq -r 'select(.trace == "contract") | select(has("at") | not) | .fn' err.txt | wc -l)" = "0" ] \
    || fail "a contract event carries no \`at\`" "$(cat err.txt)"

# ── 2. the operands ─────────────────────────────────────────────────────────
# Read as text: jq rounds an integer past 2^53, and the record must not.
line_of() { grep -F "\"expr\":\"$1\"" err.txt | sed -n "${2:-1}p"; }
has() { case "$1" in *"$2"*) ;; *) fail "$3" "$1" ;; esac; }
has "$(line_of 'result * 2 == n')"  '"lhs":10,"rhs":10}'  "an ensure's operands are not the values it compared"
has "$(line_of 'n % 2 == 0')"       '"lhs":0,"rhs":0}'    "a require's operands are not the values it compared"
has "$(line_of 'a != b' 4)"         '"lhs":9223372036854775807,"rhs":-9223372036854775807}' "an operand beyond 2^53 is not exact"
has "$(line_of 'value >= 0' 2)"     '"lhs":2,"rhs":0}'    "an invariant's operands are not the values it compared"
has "$(line_of 'v.length <= v.capacity')" '"lhs":1,"rhs":4}' "a std clause's operands are not the values it compared"
NOINT="$(grep -F '"fn":"named"' err.txt)"
case "$NOINT" in *'"lhs"'*|*'"rhs"'*) fail "a predicate that compares no integers carries operands" "$NOINT" ;; esac
has "$NOINT" '"passed":true,"at":"at.blz:21"}' "the non-integer predicate's event is not the plain record"

# A failing check: the event's operands are the ones the stop prints.
cat > stop.blz <<'EOF'
fn withdraw(balance: i64, amount: i64) -> i64
    require amount <= balance
    return balance - amount
end

fn main()
    println(withdraw(100, 30))
    println(withdraw(70, 250))
end
EOF
build stop --trace=contracts
./stop.bin > stop_out.txt 2> stop_err.txt && fail "a false require did not stop the program"
LAST="$(grep -F '"trace":"contract"' stop_err.txt | tail -1)"
[ "$LAST" = '{"trace":"contract","fn":"withdraw","kind":"require","expr":"amount <= balance","passed":false,"at":"stop.blz:2","lhs":250,"rhs":70}' ] \
    || fail "the failing check's event does not carry its place and operands" "$(cat stop_err.txt)"
grep -qF '(250 <= 70)' stop_err.txt || fail "the stop does not print the operands the event carries" "$(cat stop_err.txt)"

# ── 3. a stop inside an invariant's predicate names the struct's file ───────
cat > inv.blz <<'EOF'
struct Bag
    items: Vec<i64>
    n: i64
    invariant items[n] >= 0
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    mut v: Vec<i64> = Vec.new(&arena, 4)
    v.push(1)
    mut b = Bag { items: v, n: 0 }
    b.n = 7
    println(b.n)
end
EOF
build inv
./inv.bin > inv_out.txt 2> inv_err.txt && fail "an out-of-range index in an invariant did not stop the program"
grep -qF 'at inv.blz:4' inv_err.txt || fail "a stop inside an invariant's predicate does not name the struct's file" "$(cat inv_err.txt)"

echo "ok: every contract event names its clause's line ($N clauses, 3 files) and its integer operands"
