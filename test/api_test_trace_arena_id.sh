#!/usr/bin/env bash
# Every `--trace=arenas` event names its arena (R76 V0.4):
#   "id"       a per-process number kept IN the arena, so it survives a by-value
#              move — an arena returned from a function, stored in a struct
#   "site"     where it was made, <file>:<line>; null when no statement made it
#   "task"     the task that made it (0 = the main thread)
#   "runtime"  true, present only when the runtime owns the arena: a channel's
#              slab, a `test` block's arena, `main`'s ambient arena, the arena
#              main's `?` reports from
#
# The defect this pins: the events were `{"op":"create","capacity":N}`,
# `{"op":"reset","bytes_freed":N}` and `{"op":"destroy"}` — none said WHICH
# arena, so a program with two arenas could not match a reset to a create, and a
# channel's slab resets (one per recv) were indistinguishable from the program's.
#
# Oracles:
#   1. LIFECYCLE — per id: exactly one create, first; at most one destroy, last;
#      the same site and task on every event. An arena that moved by value
#      (returned, stored in a field, reset and destroyed through the copy) keeps
#      its id; two arenas made at one site have two ids.
#   2. SITE — each site is opened and the line it names must be a statement that
#      makes an arena (`Arena.new(`, `with arena(`, a `test`, a `?`); no line
#      number is pinned by hand.
#   3. TASK and RUNTIME — an arena a spawned task makes names that task; slabs
#      are `runtime`, with as many of them as the channel has slots; no arena
#      the program made is.
#   4. STRUCTURAL — in the C emitted under --trace=arenas, every arena made
#      (`Arena_new(`) is inside the wrapper that writes its create event and
#      records its site; untraced, every arena is still inside it — a budget
#      report names the site in every build (R70 R3) — and no trace
#      code is emitted, nor any event written.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_trace_arena.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
command -v jq >/dev/null || fail "jq is required to parse the trace"
ARENA='select(.trace == "arena")'

# lifecycle <file>: empty when every id's events are create, resets…, [destroy]
# with one site and one task; else one line per id that is not.
lifecycle() {
    jq -rs "[ .[] | $ARENA ] | group_by(.id)[]
        | select( (.[0].op != \"create\")
               or ([ .[] | select(.op == \"create\") ] | length) != 1
               or ([ .[] | select(.op == \"destroy\") ] | length) > 1
               or (([ .[] | select(.op == \"destroy\") ] | length) == 1 and .[-1].op != \"destroy\")
               or ([ .[] | [.site, .task, (.runtime // false)] ] | unique | length) != 1 )
        | \"id \(.[0].id): \([ .[] | .op ] | join(\" \"))\"" "$1"
}
# sites_are <file> <pattern>: every non-null site of the file's events names a
# line of a file in this directory that matches the pattern.
sites_are() {
    local at file line src
    while IFS= read -r at; do
        file="${at%:*}"; line="${at##*:}"
        [ -f "$file" ] || fail "an arena's site names no file the program was compiled from" "$at"
        src="$(sed -n "${line}p" "$file")"
        grep -qE "$2" <<< "$src" || fail "an arena's site is not a line that makes an arena" "$(printf 'site: %s\nline: %s' "$at" "$src")"
    done < <(jq -r "$ARENA | .site // empty" "$1" | LC_ALL=C sort -u)
}

cat > arenas.blz <<'EOF'
import "std/concurrency.blz"

struct Holder
    arena: Arena
    n: i64
end

fn make(size: i64) -> Arena
    return Arena.new(size)
end

fn worker(ch: Channel<string>) -> Result<void> performs sync
    mut mine = Arena.new(2048)
    defer mine.destroy()
    ch.send("one")?
    ch.send("two")?
    return Ok()
end

fn main() performs sync
    mut arena = Arena.new(4096)
    defer arena.destroy()
    mut moved = make(1024)
    mut h = Holder { arena: make(512), n: 1 }
    h.arena.reset()
    h.arena.destroy()
    moved.reset()
    moved.destroy()
    with arena(8192) as scratch
        mut v: Vec<i64> = Vec.new(&scratch, 4)
        v.push(1)
    end
    mut ch: Channel<string> = Channel.new(&arena, 3)
    spawn(arena) worker(ch)
    const a: string = ch.recv(&arena)?
    const b: string = ch.recv(&arena)?
    println(a.length + b.length)
end
EOF
# `Holder` keeps an `Arena` by value in a field, which L020 refuses (an arena
# the checker knows only by a binding); the runtime still has to keep the id
# in the arena through that copy, for a program the checker does not see, so
# this program is compiled with L020 ablated.
err="$(BLITZ_ABLATE=L015,L018,L020,L021 "$BLITZC" run arenas.blz arenas.c --trace=arenas 2>&1)" || fail "blitzc rejected the program" "$err"
gcc $BLZ_CSEM -I "$REPO/lib" arenas.c -o arenas.bin -O0 -lm -lpthread -w 2>&1 || fail "gcc rejected the program"
OUT="$(./arenas.bin 2> err.txt)" || fail "the traced program exited non-zero" "$(cat err.txt)"
[ "$OUT" = "6" ] || fail "the program's own output is wrong" "$OUT"
jq -e . err.txt >/dev/null 2>&1 || fail "a trace line is not JSON" "$(cat err.txt)"

# Every event names its arena.
[ "$(jq -r "$ARENA | select((has(\"id\") and has(\"site\") and has(\"task\")) | not) | .op" err.txt | wc -l)" = "0" ] \
    || fail "an arena event does not carry id, site and task" "$(cat err.txt)"

# ── 1. lifecycle ────────────────────────────────────────────────────────────
[ -z "$(lifecycle err.txt)" ] || fail "an arena's events are not create, resets, destroy under one id" "$(printf '%s\n%s' "$(lifecycle err.txt)" "$(cat err.txt)")"
# main's ambient arena (the runtime's, made before main's body), 5 arenas the
# program made (main's owner, two from make(), the with-block's, the worker's)
# and 2 slabs: the channel has 3 slots, and a slot's slab is made by the first
# send into it — the worker's two sends reach two.
[ "$(jq -r "$ARENA | select(.op == \"create\") | .id" err.txt | LC_ALL=C sort -un | tr '\n' ' ')" = "1 2 3 4 5 6 7 8 " ] \
    || fail "the arenas are not numbered 1..8, one id each" "$(jq -c "$ARENA | select(.op == \"create\")" err.txt)"
[ "$(jq -r "$ARENA | select(.op == \"destroy\") | .id" err.txt | wc -l)" = "8" ] || fail "not every arena's destroy was traced" "$(cat err.txt)"
# The two arenas make() returned by value: one site, two ids, each reset and
# destroyed through the copy that received it — under the id it was made with.
MAKE_LINE="$(grep -n 'return Arena.new(size)' arenas.blz | cut -d: -f1)"
MOVED="$(jq -c "$ARENA | select(.site == \"arenas.blz:$MAKE_LINE\") | [.id, .op, (.capacity // -1)]" err.txt | tr '\n' ' ')"
case "$MOVED" in
    '[3,"create",1024] [4,"create",512] [4,"reset",-1] '*'[4,"destroy",-1] [3,"reset",-1] '*'[3,"destroy",-1] ') ;;
    *) fail "an arena moved by value did not keep its id" "$MOVED" ;;
esac

# ── 2. site ─────────────────────────────────────────────────────────────────
sites_are err.txt 'Arena\.new\(|with arena\(|^fn main\('

# ── 3. task and runtime ─────────────────────────────────────────────────────
WORKER_LINE="$(grep -n 'mut mine = Arena.new(2048)' arenas.blz | cut -d: -f1)"
[ "$(jq -c "$ARENA | select(.site == \"arenas.blz:$WORKER_LINE\") | .task" err.txt | LC_ALL=C sort -u)" = "1" ] \
    || fail "the arena a spawned task made does not name that task" "$(jq -c "$ARENA | select(.site == \"arenas.blz:$WORKER_LINE\")" err.txt)"
[ "$(jq -c "$ARENA | select(.site != null and .site != \"arenas.blz:$WORKER_LINE\") | .task" err.txt | LC_ALL=C sort -u)" = "0" ] \
    || fail "an arena the main thread made does not name task 0"
# The runtime's arenas: main's ambient one, at main's line, and — two sends
# reached two of the channel's 3 slots — 2 slab arenas made by no statement.
MAIN_LINE="$(grep -n '^fn main(' arenas.blz | cut -d: -f1)"
[ "$(jq -c "$ARENA | select(.op == \"create\" and .runtime == true) | [.site, .capacity > 0]" err.txt | tr '\n' ' ')" = "[\"arenas.blz:$MAIN_LINE\",true] [null,true] [null,true] " ] \
    || fail "main's ambient arena and a channel's slab arenas are not the three runtime arenas of the trace" "$(jq -c "$ARENA | select(.runtime == true)" err.txt)"
[ "$(jq -r "$ARENA | select(.site != null and .site != \"arenas.blz:$MAIN_LINE\") | select(has(\"runtime\")) | .id" err.txt | wc -l)" = "0" ] \
    || fail "an arena the program made is marked runtime"
# The two recvs each reset one slab: those resets are the runtime's, by id.
[ "$(jq -r "$ARENA | select(.op == \"reset\" and .runtime == true and .bytes_freed > 0) | .id" err.txt | wc -l)" = "2" ] \
    || fail "the slab resets of the two recvs are not attributed to runtime arenas" "$(jq -c "$ARENA | select(.op == \"reset\")" err.txt)"

# ── a `test` block's arena, and the arena main's `?` reports from ───────────
cat > unit.blz <<'EOF'
struct Row
    n: i64
end

fn twice(n: i64) -> i64
    return n * 2
end

test "doubles"
    assertEq(twice(2), 4)?
end

test "table" cases [
    Row { n: 1 },
    Row { n: 2 }
]
    assertEq(twice(case.n), case.n + case.n)?
end
EOF
err="$("$BLITZC" unit.blz unit.c --trace=arenas 2>&1)" || fail "blitzc rejected the test file" "$err"
gcc $BLZ_CSEM -I "$REPO/lib" unit.c -o unit.bin -O0 -lm -lpthread -w 2>&1 || fail "gcc rejected the test file"
./unit.bin > unit_out.txt 2> unit_err.txt || fail "the traced tests failed" "$(cat unit_out.txt unit_err.txt)"
# Each test (and each row) runs in a process of its own, and the id is a
# per-process number: every one of them is arena 1 of its process, and the
# stream is three whole lifecycles one after another.
[ "$(jq -r "$ARENA | \"\(.id) \(.op)\"" unit_err.txt | tr '\n' ' ')" = "1 create 1 reset 1 destroy 1 create 1 reset 1 destroy 1 create 1 reset 1 destroy " ] \
    || fail "the tests' arenas are not three lifecycles, each arena 1 of its own process" "$(cat unit_err.txt)"
sites_are unit_err.txt '^test "'
[ "$(jq -c "$ARENA | select(.op == \"create\") | [.site, .runtime]" unit_err.txt | LC_ALL=C sort | uniq -c | tr -s ' \n' ' ')" = ' 2 ["unit.blz:13",true] 1 ["unit.blz:9",true] ' ] \
    || fail "the tests' arenas are not one per test and per row, the harness's, at the test's line" "$(jq -c "$ARENA | select(.op == \"create\")" unit_err.txt)"

cat > report.blz <<'EOF'
fn parse(n: i64) -> Result<i64>
    if n < 0 return Error(NumberError.OutOfRange, "negative") end
    return Ok(n)
end

fn main()
    mut arena = Arena.new(64)
    defer arena.destroy()
    const v: i64 = parse(0 - 1)?
    println(v)
end
EOF
# main's ambient arena is destroyed when it exits, so its `?` keeps the
# Error's text in an arena made for the report while that and the defers run.
err="$("$BLITZC" run report.blz report.c --trace=arenas 2>&1)" || fail "blitzc rejected the report program" "$err"
gcc $BLZ_CSEM -I "$REPO/lib" report.c -o report.bin -O0 -lm -lpthread -w 2>&1 || fail "gcc rejected the report program"
./report.bin > report_out.txt 2> report_err.txt && fail "an Error out of main exited 0"
grep '^{' report_err.txt > report_trace.txt
sites_are report_trace.txt 'Arena\.new\(|\)\?$|^fn main\('
[ "$(jq -c "$ARENA | select(.op == \"create\" and .runtime == true) | .site" report_trace.txt | tr '\n' ' ')" = "\"report.blz:$(grep -n '^fn main(' report.blz | cut -d: -f1)\" \"report.blz:$(grep -n 'parse(0 - 1)?' report.blz | cut -d: -f1)\" " ] \
    || fail "the arena main's \`?\` reports from is not the runtime's, at the \`?\`" "$(cat report_err.txt)"

# ── 4. structural: no arena is made without its event ───────────────────────
for c in arenas.c unit.c report.c; do
    made="$(grep -o 'Arena_new\(_ex\)\?(' "$c" | wc -l)"
    wrapped="$(grep -o '__blitz_arena_created(Arena_new\(_ex\)\?(' "$c" | wc -l)"
    [ "$made" -gt 0 ] || fail "$c makes no arena — the structural oracle would be vacuous"
    [ "$made" = "$wrapped" ] || fail "$c makes $made arenas but wraps $wrapped in the create event" "$(grep -n 'Arena_new' "$c")"
done
# The runtime's own: every Arena_new call in lib/ outside the constructors is wrapped.
BARE="$(grep -n 'Arena_new\(_ex\)\?(' "$REPO"/lib/*.h | grep -vE '^[^:]+:[0-9]+:[A-Za-z_][^(;=]* Arena_new(_ex)?\(' | grep -v 'Arena a = Arena_new(size);' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -v '__BLITZ_ARENA_RUNTIME(Arena_new' || true)"
[ -z "$BARE" ] || fail "lib/ makes an arena outside __BLITZ_ARENA_RUNTIME — it would have no create event" "$BARE"

# Untraced: the same program records every arena's site, emits no trace code,
# and writes no event.
err="$(BLITZ_ABLATE=L015,L018,L020,L021 "$BLITZC" run arenas.blz arenas_off.c 2>&1)" || fail "blitzc rejected the untraced program" "$err"
grep -q 'BLITZ_TRACE' arenas_off.c && fail "an untraced program emits trace code" "$(grep -n 'BLITZ_TRACE' arenas_off.c)"
made="$(grep -o 'Arena_new\(_ex\)\?(' arenas_off.c | wc -l)"
wrapped="$(grep -o '__blitz_arena_created(Arena_new\(_ex\)\?(' arenas_off.c | wc -l)"
[ "$made" = "$wrapped" ] || fail "the untraced program makes $made arenas but records the site of $wrapped" "$(grep -n 'Arena_new' arenas_off.c)"
gcc $BLZ_CSEM -I "$REPO/lib" arenas_off.c -o arenas_off.bin -O0 -lm -lpthread -w 2>&1 || fail "gcc rejected the untraced program"
./arenas_off.bin > /dev/null 2> off_err.txt || fail "the untraced program exited non-zero"
[ ! -s off_err.txt ] || fail "an untraced program wrote to stderr" "$(cat off_err.txt)"

echo "ok: every arena event names its arena — id across a by-value move, creation site, task, runtime"
