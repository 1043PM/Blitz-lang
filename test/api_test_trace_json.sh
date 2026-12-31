#!/usr/bin/env bash
# Every line a trace writes is one JSON object, whatever the strings it carries
# are spelled with — and each string decodes back to exactly the text it names.
#
# The defect this pins (2026-09-29): `_blitz_trace_contract` printed the
# predicate inside quotes of its own format string, so `require s.eq("x")`
# wrote `"expr":"s.eq("x")"`, a line no JSON parser accepts. The rule now: every
# string a trace event prints is a finished JSON token that codegen encoded
# (CodeGen_trace_json, over std/json.blz's JSON_appendEscaped), and the runtime
# prints the token as it is.
#
# Rows, one program traced in all four modes:
#   - a require whose predicate holds a string literal (the reported repro),
#     and an `ensure result ...` checked at that function's `return`;
#   - a generic instance's require and its `ensure result ...` at a `return`,
#     named `pick` as the author wrote it, not the instance `pick_i64` (every
#     site that checks a clause, and the name it reports, is pinned by
#     api_test_trace_contract_coverage.sh);
#   - a predicate with a quote, a backslash, a tab escape and a trigraph
#     (`??=`), and a fall-through `ensure` with an escaped quote;
#   - a transition's require and ensure (the second emission shape), and a
#     multi-origin transition, whose `from` is chosen at run time;
#   - a spawn from a FILE whose name holds a quote and a backslash, so the
#     concurrency event's `at` carries both;
#   - the arena events, which carry numbers only (the control: they parsed
#     before the fix too).
# Then a second program: a require that fails is traced `"passed":false` BEFORE
# the violation stops the program (R69), so the trace names the clause
# the stop names.
# Then, structurally: no trace format string in lib/ wraps a conversion in
# quotes of its own — the shape the defect had, whatever the value.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_trace_json.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
command -v jq >/dev/null || fail "jq is required to parse the trace"

SRC='tj"q\b.blz'
cat > "$SRC" <<'EOF'
import "std/concurrency.blz"

struct Box
    label: string
end

machine Gate
    state Shut
    state Ajar
    state Gone terminal
    on open(note: string): Shut -> Ajar
        require note.eq("key \"7\"")
        ensure note.length > 0
    end
    on scrap: Shut | Ajar -> Gone
end

fn named(s: string) -> Result<i64>
    require s.eq("x")
    ensure result > 0
    return Ok(1)
end

generic fn pick<T>(x: T, lo: T) -> Result<T>
    require x >= lo
    ensure result >= lo
    return Ok(x)
end

fn stamp(b: *Box, tag: string) -> Result<void>
    require tag.eq("a\\b\"c\td??=")
    ensure b.label.eq("say \"hi\"")
    b.label = "say \"hi\""
end

fn worker(ch: Channel<i64>) -> Result<void> performs sync
    ch.send(7)?
    return Ok()
end

fn main() performs sync
    mut arena = Arena.new(4096)
    defer arena.destroy()

    println(named("x") ?? 0)
    println(pick<i64>(5, 1) ?? 0)

    mut b = Box { label: "" }
    stamp(&b, "a\\b\"c\td??=")?
    println(b.label)

    mut g = Gate { state: Gate.Shut }
    g.open("key \"7\"")?
    g.scrap()?

    mut ch: Channel<i64> = Channel.new(&arena, 1)
    spawn(&arena) worker(ch)
    const v: i64 = ch.recv(&arena)?
    println(v)
end
EOF

err="$("$BLITZC" run "$SRC" tj.c --trace=machines --trace=contracts --trace=arenas --trace=concurrency 2>&1)" \
    || fail "blitzc rejected the traced program" "$err"
gcc $BLZ_CSEM -I "$REPO/lib" tj.c -o tj.bin -O0 -lm -lpthread -w 2>&1 || fail "gcc rejected the traced program"
./tj.bin > out.txt 2> err.txt || fail "the traced program exited non-zero" "$(cat err.txt)"

[ "$(cat out.txt)" = '1
5
say "hi"
7' ] || fail "the program's own output changed" "$(cat out.txt)"

# ── every stderr line is one JSON object with a "trace" key ─────────────────
[ -s err.txt ] || fail "the program traced nothing"
n=0
while IFS= read -r line; do
    n=$((n + 1))
    printf '%s' "$line" | jq -e 'type == "object" and has("trace")' >/dev/null 2>&1 \
        || fail "trace line $n is not a JSON object" "$line"
done < err.txt

# ── each string decodes to exactly the source text it names ─────────────────
CONTRACTS="$(jq -r 'select(.trace == "contract") | "\(.fn)|\(.kind)|\(.passed)|\(.expr)"' err.txt)"
EXPECTED_CONTRACTS='named|require|true|s.eq("x")
named|ensure|true|result > 0
pick|require|true|x >= lo
pick|ensure|true|result >= lo
stamp|require|true|tag.eq("a\\b\"c\td??=")
stamp|ensure|true|b.label.eq("say \"hi\"")
Gate.open|require|true|note.eq("key \"7\"")
Gate.open|ensure|true|note.length > 0'
[ "$CONTRACTS" = "$EXPECTED_CONTRACTS" ] || fail "contract events do not decode to their source text" \
    "$(diff <(printf '%s\n' "$EXPECTED_CONTRACTS") <(printf '%s\n' "$CONTRACTS"))"

TRANSITIONS="$(jq -r 'select(.trace == "transition") | "\(.machine)|\(.event)|\(.from)|\(.to)"' err.txt)"
EXPECTED_TRANSITIONS='Gate|open|Shut|Ajar
Gate|scrap|Ajar|Gone'
[ "$TRANSITIONS" = "$EXPECTED_TRANSITIONS" ] || fail "transition events differ" \
    "$(diff <(printf '%s\n' "$EXPECTED_TRANSITIONS") <(printf '%s\n' "$TRANSITIONS"))"

AT="$(jq -r 'select(.trace == "concurrency" and .op == "spawn") | .at' err.txt)"
SPAWN_LINE="$(grep -n 'spawn(&arena)' "$SRC" | cut -d: -f1)"
[ "$AT" = "$SRC:$SPAWN_LINE" ] || fail "the spawn site does not decode to the file it names" "$AT"

[ "$(jq -r 'select(.trace == "arena") | .op' err.txt | head -1)" = "create" ] \
    || fail "the arena trace is missing" "$(cat err.txt)"

# ── a failing require is traced, then stops ─────────────────────────────────
cat > stop.blz <<'BLZ'
fn named(s: string) -> Result<i64>
    require s.eq("x")
    return Ok(1)
end

fn main()
    println(named("y") ?? 0)
end
BLZ
err="$("$BLITZC" run stop.blz stop.c --trace=contracts 2>&1)" || fail "blitzc rejected the failing-require program" "$err"
gcc $BLZ_CSEM -I "$REPO/lib" stop.c -o stop.bin -O0 -lm -w 2>&1 || fail "gcc rejected the failing-require program"
./stop.bin > stop_out.txt 2> stop_err.txt && fail "a violated require must stop the program" "$(cat stop_out.txt)"
[ -s stop_out.txt ] && fail "the stopped program printed a result" "$(cat stop_out.txt)"
EVENTS="$(grep '^{' stop_err.txt | jq -r 'select(.trace == "contract") | "\(.fn)|\(.kind)|\(.passed)|\(.expr)"')"
[ "$EVENTS" = 'named|require|false|s.eq("x")' ] || fail "the failing require was not traced once, as failed" "$(cat stop_err.txt)"
[ "$(tail -n 1 stop_err.txt)" = 'precondition: s.eq("x") — named("y") at stop.blz:7' ] \
    || fail "the traced require must stop with its precondition report, after the event" "$(cat stop_err.txt)"

# ── no trace format prints a string inside quotes of its own ────────────────
# A `\"%` in a format that writes a `"trace"` line is a conversion wrapped in
# the format's quotes: a value printed there is JSON only while it happens to
# hold no quote or backslash.
bad="$(grep -nF '\"trace\"' "$REPO"/lib/*.h | grep -F '\"%' || true)"
[ -z "$bad" ] || fail "a trace format prints a value inside quotes of its own — pass a JSON token instead (CodeGen_trace_json)" "$bad"

echo "ok: every trace line is JSON, and every string in it decodes to its source text"
