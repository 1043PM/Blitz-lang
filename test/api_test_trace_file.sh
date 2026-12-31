#!/usr/bin/env bash
# The trace file (R76 V1): `--trace-file=<path>` sends every trace
# record to one regular file, written whole per record and flushed, that ends
# with the stop record when the program stops; `--trace=<mode>:<target>` is the
# flag form of a declaration's target; under `blz test` every record names its
# test and its row.
#
# Rows:
#   1. the file gets every record and stderr none; a second `blz run` starts
#      the file over, and a binary run on its own (BLITZ_TRACE_FILE) appends;
#   2. `--trace-file` is refused for a FIFO and for a device (E_TRACE_FILE),
#      for a path that cannot be made, for an empty value (E_FLAG_VALUE), and
#      for a program that traces nothing — through blitzc and through blz, and
#      as one JSON object under --json;
#   3. `--trace=machines:Door` traces Door and no other machine, exactly as
#      `trace machines Door` does; a target that would trace nothing is
#      E_TRACE_TARGET in the flag's own spelling, a mode that takes none too,
#      a colon with nothing after it, and a misspelled mode stays E_TRACE_MODE;
#   4. under `blz test` every record carries `test`, a table row `case` too,
#      and a row's stop record carries both and precedes the next row's records;
#   5. the stop record is the file's last for a contract stop, a bounds stop
#      (the formatted report) and an Error out of main, in `run` and in a test
#      child; a signal stop leaves a file with no stop record;
#   6. a write that fails is reported once on stderr and tracing stops: the
#      program is pointed at /dev/full, where every flush fails with ENOSPC;
#      a file that cannot be opened is reported once and the records go to
#      stderr;
#   7. a record longer than PIPE_BUF, made by eight tasks at once, is written
#      whole: every line of the file is one JSON object.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_trace_file.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
command -v jq >/dev/null || fail "jq is required to parse the trace"

# build <name> [flag...]: compile <name>.blz with the flags into <name>.bin.
build() {
    local name="$1"; shift
    local err
    err="$("$BLITZC" run "$name.blz" "$name.c" "$@" 2>&1)" || fail "blitzc rejected $name.blz $*" "$err"
    gcc $BLZ_CSEM -I "$REPO/lib" "$name.c" -o "$name.bin" -O0 -lm -lpthread -w || fail "gcc rejected $name.c"
}
# every_line_is_json <file>: each line parses as one object with a "trace" key.
every_line_is_json() {
    local n=0 line
    while IFS= read -r line; do
        n=$((n + 1))
        printf '%s' "$line" | jq -e 'type == "object" and has("trace")' >/dev/null 2>&1 \
            || fail "$1 line $n is not one JSON object" "$line"
    done < "$1"
}
# last_is_stop <file> <report substring>
last_is_stop() {
    [ "$(tail -n 1 "$1" | jq -r '.trace')" = "stop" ] || fail "$1 does not end with the stop record" "$(tail -n 2 "$1")"
    [ "$(tail -n 1 "$1" | jq -r '.open_calls | length')" = "0" ] || fail "the stop record's open_calls is not []" "$(tail -n 1 "$1")"
    case "$(tail -n 1 "$1" | jq -r '.report')" in
        *"$2"*) ;;
        *) fail "the stop record's report does not name the stop" "$(tail -n 1 "$1")" ;;
    esac
}

cat > app.blz <<'EOF'
machine Door
    state Closed
    state Open
    state Off terminal
    on open: Closed -> Open
    on shutdown: Closed | Open -> Off
end

machine Pump
    state Idle
    state Off terminal
    on stop: Idle -> Off
end

fn halve(n: i64) -> i64
    require n % 2 == 0
    return n / 2
end

fn main()
    mut d = Door { state: Door.Closed }
    d.open()?
    mut p = Pump { state: Pump.Idle }
    p.stop()?
    println(halve(4))
end
EOF

# ── 1. the file gets every record, stderr none; blz starts it over ──────────
build app --trace=machines --trace=contracts
BLITZ_TRACE_FILE=t1.jsonl ./app.bin > out.txt 2> err.txt || fail "the traced program failed" "$(cat err.txt)"
[ "$(cat out.txt)" = "2" ] || fail "the program's own output changed" "$(cat out.txt)"
[ ! -s err.txt ] || fail "records reached stderr although a trace file was named" "$(cat err.txt)"
every_line_is_json t1.jsonl
[ "$(jq -r '.trace' t1.jsonl | tr '\n' ' ')" = "transition transition contract " ] \
    || fail "the file does not hold every record" "$(cat t1.jsonl)"
BLITZ_TRACE_FILE=t1.jsonl ./app.bin > /dev/null 2>&1
[ "$(wc -l < t1.jsonl)" -eq 6 ] || fail "a binary run on its own must append to the file" "$(cat t1.jsonl)"

"$REPO/blitz.sh" run app.blz --trace=machines --trace=contracts --trace-file=t2.jsonl > out.txt 2> err.txt \
    || fail "blz run --trace-file failed" "$(cat err.txt)"
[ ! -s err.txt ] || fail "blz run: records reached stderr" "$(cat err.txt)"
[ "$(wc -l < t2.jsonl)" -eq 3 ] || fail "blz run: the file does not hold the run's records" "$(cat t2.jsonl)"
"$REPO/blitz.sh" run app.blz --trace=machines --trace-file=t2.jsonl > /dev/null 2>&1 || fail "the second blz run failed"
[ "$(jq -r '.trace' t2.jsonl | tr '\n' ' ')" = "transition transition " ] \
    || fail "a second blz run must start the file over, not append" "$(cat t2.jsonl)"

# ── 2. what cannot be the trace file ────────────────────────────────────────
# rejects <code> <needle> <args...>: blitzc refuses with <code>, naming <needle>.
rejects() {
    local code="$1" needle="$2"; shift 2
    local err rc=0
    err="$("$BLITZC" run app.blz r.c "$@" 2>&1 >/dev/null)" || rc=$?
    [ "$rc" -ne 0 ] || fail "blitzc $* exited 0; expected $code" "$err"
    case "$err" in
        *"$code"*"$needle"*) ;;
        *) fail "blitzc $*: expected $code with '$needle'" "$err" ;;
    esac
}
mkfifo pipe.fifo
rejects E_TRACE_FILE "'pipe.fifo' is not a regular file" --trace=machines --trace-file=pipe.fifo
rejects E_TRACE_FILE "'/dev/null' is not a regular file" --trace=machines --trace-file=/dev/null
rejects E_TRACE_FILE "'no_such_dir/t.jsonl' cannot be made" --trace=machines --trace-file=no_such_dir/t.jsonl
rejects E_FLAG_VALUE "--trace-file=<path> takes a path" --trace=machines --trace-file=
rejects E_TRACE_FILE "nothing is traced" --trace-file=t3.jsonl
[ -f t3.jsonl ] && [ ! -s t3.jsonl ] || fail "the compiler must make the trace file it accepts"
err="$("$REPO/blitz.sh" run app.blz --trace=machines --trace-file=pipe.fifo 2>&1)" && fail "blz run accepted a FIFO as the trace file"
case "$err" in *"E_TRACE_FILE: 'pipe.fifo' is not a regular file"*) ;; *) fail "blz run: a FIFO is not E_TRACE_FILE" "$err" ;; esac
out="$("$BLITZC" run app.blz r.c --trace=machines --trace-file=pipe.fifo --json 2>/dev/null)" && fail "--json accepted the FIFO"
[ "$(printf '%s' "$out" | jq -r '.error.code')" = "E_TRACE_FILE" ] || fail "--json: the error is not one object coded E_TRACE_FILE" "$out"
# A trace declaration in source is the other way a program is traced.
{ printf 'trace machines\n\n'; cat app.blz; } > decl.blz
"$BLITZC" run decl.blz decl.c --trace-file=t4.jsonl 2>&1 >/dev/null || fail "a `trace` declaration must satisfy --trace-file"

# ── 3. `--trace=<mode>:<target>` ────────────────────────────────────────────
build app --trace=machines:Door
BLITZ_TRACE_FILE=t5.jsonl ./app.bin > /dev/null 2> err.txt || fail "the scoped program failed" "$(cat err.txt)"
[ "$(jq -c '[.trace, .machine]' t5.jsonl | tr '\n' ' ')" = '["transition","Door"] ' ] \
    || fail "--trace=machines:Door traced other than Door" "$(cat t5.jsonl)"
build app --trace=contracts:halve
./app.bin > /dev/null 2> err.txt || fail "the contract-scoped program failed" "$(cat err.txt)"
[ "$(jq -r '.fn' err.txt)" = "halve" ] || fail "--trace=contracts:halve traced other than halve" "$(cat err.txt)"
rejects E_TRACE_TARGET "'Lite' is not a machine, so \`--trace=machines:Lite\` would trace nothing. The machines are: Door, Pump." --trace=machines:Lite
rejects E_TRACE_TARGET "'main' declares no \`require\`, \`ensure\` or \`invariant\`, so \`--trace=contracts:main\` would trace nothing." --trace=contracts:main
rejects E_TRACE_TARGET "\`--trace=arenas\` takes no target" --trace=arenas:Door
rejects E_TRACE_TARGET "\`--trace=all\` takes no target" --trace=all:Door
rejects E_TRACE_TARGET "\`--trace=machines:\` names no target after the colon" --trace=machines:
rejects E_TRACE_MODE "'machine' is not a trace mode" --trace=machine:Door
out="$("$BLITZC" run app.blz r.c --trace=machines:Lite --json 2>/dev/null)" && fail "--json accepted the target"
[ "$(printf '%s' "$out" | jq -r '.error.code')" = "E_TRACE_TARGET" ] || fail "--json: the flag's target error is not coded E_TRACE_TARGET" "$out"

# ── 4. `blz test`: every record names its test, a row its case ──────────────
cat > unit.blz <<'EOF'
struct Row
    n: i64
end

fn halve(n: i64) -> i64
    require n % 2 == 0
    return n / 2
end

test "a \"quoted\" name"
    assertEq(halve(4), 2)?
end

test "table" cases [
    Row { n: 2 },
    Row { n: 3 },
    Row { n: 6 }
]
    assertEq(halve(case.n), case.n / 2)?
end
EOF
"$REPO/blitz.sh" test unit.blz --trace=contracts --trace-file=unit.jsonl > unit_out.txt 2>&1 && fail "the table's odd row must fail its test"
every_line_is_json unit.jsonl
[ "$(jq -r '[.trace, .test, (.case // "-" | tostring)] | join("|")' unit.jsonl | tr '\n' ' ')" = \
  'contract|a "quoted" name|- contract|table|0 contract|table|1 stop|table|1 contract|table|2 ' ] \
    || fail "the records do not name their test and row, with the row's stop record between its records and the next row's" "$(cat unit.jsonl)"
[ "$(jq -r 'select(.trace == "stop") | .report' unit.jsonl)" = 'precondition: n % 2 == 0 (1 == 0) — halve(case.n) at unit.blz:19' ] \
    || fail "the test child's stop record does not carry the stop's report" "$(cat unit.jsonl)"

# ── 5. the stop record is the file's last; a signal leaves none ─────────────
cat > bounds.blz <<'EOF'
fn main()
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    println(v[3])
end
EOF
"$REPO/blitz.sh" run bounds.blz --trace=arenas --trace-file=bounds.jsonl > /dev/null 2> err.txt && fail "the bounds program exited 0"
every_line_is_json bounds.jsonl
last_is_stop bounds.jsonl "bounds: v[3] (index 3, length 1) at bounds.blz:4"
[ "$(jq -r '.trace' bounds.jsonl | tr '\n' ' ')" = "arena stop " ] || fail "a bounds stop: expected main's arena's create, then the stop" "$(cat bounds.jsonl)"

cat > main_err.blz <<'EOF'
fn parse(n: i64) -> Result<i64>
    if n < 0 return Error(NumberError.OutOfRange, "negative \"seven\"") end
    return Ok(n)
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    const v: i64 = parse(0 - 7)?
    println(v)
end
EOF
"$REPO/blitz.sh" run main_err.blz --trace=arenas --trace-file=main_err.jsonl > /dev/null 2> err.txt && fail "an Error out of main exited 0"
every_line_is_json main_err.jsonl
last_is_stop main_err.jsonl 'Fatal error propagating to main: negative "seven"'

cat > list.blz <<'EOF'
struct Node
    value: i64
    next: *Node
end

fn second_value(n: *Node) -> i64
    const nx: *Node = n.next
    return nx.value
end

fn main()
    mut n: *Node = Node.alloc(ambient)
    println(second_value(n))
end
EOF
rc=0
"$REPO/blitz.sh" run list.blz --trace=arenas --trace-file=list.jsonl > /dev/null 2> err.txt || rc=$?
[ "$rc" -eq 139 ] || fail "the null dereference did not end in its signal (status $rc)" "$(cat err.txt)"
every_line_is_json list.jsonl
[ "$(jq -r '.trace' list.jsonl | tr '\n' ' ')" = "arena " ] \
    || fail "a signal stop cannot write a stop record: the file must end with the last ordinary record" "$(cat list.jsonl)"

# ── 6. a failed write is reported once; an unopenable file, once ────────────
cat > many.blz <<'EOF'
machine Tick
    state A
    state B
    state Off terminal
    on flip: A | B -> B
    on stop: A | B -> Off
end

fn main()
    mut t = Tick { state: Tick.A }
    for i in 0 .. 50
        t.flip()?
    end
    t.stop()?
    println("done")
end
EOF
build many --trace=machines
BLITZ_TRACE_FILE=/dev/full ./many.bin > out.txt 2> err.txt || fail "a failed trace write must not stop the program" "$(cat err.txt)"
[ "$(cat out.txt)" = "done" ] || fail "the program's output changed under a failing trace file" "$(cat out.txt)"
[ "$(cat err.txt)" = "trace: write to /dev/full failed: No space left on device; later records are lost" ] \
    || fail "the failed write must be reported exactly once, as that line" "$(cat err.txt)"
BLITZ_TRACE_FILE=no_such_dir/t.jsonl ./many.bin > out.txt 2> err.txt || fail "an unopenable trace file must not stop the program"
[ "$(head -n 1 err.txt)" = "trace: cannot open no_such_dir/t.jsonl: No such file or directory; records go to stderr" ] \
    || fail "an unopenable trace file is reported once, then the records go to stderr" "$(head -n 3 err.txt)"
[ "$(tail -n +2 err.txt | wc -l)" -eq 51 ] || fail "after the open failure the records must reach stderr" "$(wc -l < err.txt)"

# ── 7. a record longer than PIPE_BUF, from eight tasks at once, is whole ────
LONG="$(head -c 5000 /dev/zero | tr '\0' 'a')"
cat > long.blz <<EOF
fn tagged(tag: string) -> i64
    require tag.eq("$LONG")
    return tag.length
end

enum Failure
    Never
end

fn worker(n: i64) -> Result<void>
    for i in 0 .. n
        if tagged("$LONG") < 0 return Error(Failure.Never, "never") end
    end
    return Ok()
end

fn main() performs sync
    mut arena = Arena.new(65536)
    defer arena.destroy()
    for t in 0 .. 8
        spawn(&arena) worker(40)
    end
end
EOF
build long --trace=contracts --trace=concurrency
BLITZ_TRACE_FILE=long.jsonl ./long.bin > /dev/null 2> err.txt || fail "the long-record program failed" "$(cat err.txt)"
[ ! -s err.txt ] || fail "long records: stderr got records" "$(head -c 300 err.txt)"
every_line_is_json long.jsonl
[ "$(jq -r 'select(.trace == "contract") | .expr | length' long.jsonl | sort -u)" = "5010" ] \
    || fail "every contract record must carry the whole 5,010-character predicate" "$(jq -r 'select(.trace == "contract") | .expr | length' long.jsonl | sort -u | head)"
[ "$(jq -r 'select(.trace == "contract") | .fn' long.jsonl | wc -l)" -eq 320 ] \
    || fail "320 contract records were made (8 tasks × 40), and the file must hold every one" "$(wc -l < long.jsonl)"
[ "$(awk 'length($0) > 4096' long.jsonl | wc -l)" -eq 320 ] || fail "the contract records are longer than PIPE_BUF (4096) — or the test no longer tests that"

echo "ok: the trace file holds every record whole and ends with the stop record; a target on the flag is a target; a test's records name it"
