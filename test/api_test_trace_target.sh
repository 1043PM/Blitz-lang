#!/usr/bin/env bash
# `trace <mode> <target>`: a target scopes the mode to the one declaration it
# names, and a target that cannot name one is E_TRACE_TARGET.
#
# The defect this pins: the target was parsed (and `graph` ids carried it,
# `trace:machines:Door`) but codegen ignored it — `trace machines Door` traced
# every machine, and `trace machines Lite` compiled and traced every machine
# too, a typo nobody was told about.
#
# Rows, traced: a machine target (Door traced, Pump not); a contracts target for
# each kind of declaration that carries a clause — a function (`halve`, while
# `twice` is not traced), a generic template (`pick`), a machine's event
# (`Account.withdraw`) and a struct's invariant (`Acct`). Control: the
# `--trace=machines` flag traces every machine whatever a target says, as it
# did before.
#
# Rows, rejected: a name that is no declaration, a declaration of the wrong
# kind, a declaration with no contract, and a target on each mode that takes
# none (`arenas`, `concurrency`, `all`).
#
# Trace events go to stderr, which is why this is an API test and not a `test`
# block. Receives the compiler binary as $1 (same harness contract as
# api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_trace_target.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

BODY='machine Door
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

machine Account
    state Active
    state Closed terminal
    on withdraw(amount: i64): Active -> Active
        require amount > 0
    end
    on close: Active -> Closed
end

struct Acct
    balance: i64
    invariant balance >= 0
end

fn halve(n: i64) -> i64
    require n % 2 == 0
    return n / 2
end

fn twice(n: i64) -> i64
    require n < 1000
    return n * 2
end

fn plain(n: i64) -> i64
    return n
end

generic fn pick<T>(a: T, b: T, first: bool) -> T
    require a != b
    if first return a end
    return b
end

fn main()
    mut d = Door { state: Door.Closed }
    d.open()?
    mut p = Pump { state: Pump.Idle }
    p.stop()?
    mut c = Account { state: Account.Active }
    c.withdraw(5)?
    c.close()?
    mut a = Acct { balance: 3 }
    a.balance = 4
    println(halve(4) + twice(3) + plain(0) + pick<i64>(1, 2, true))
end'

# trace_of <header> [flag...] — run the program with <header> on top; its
# stderr lands in trace.err. Not called in a subshell, so a `fail` exits.
trace_of() {
    local hdr="$1"; shift
    printf '%s\n\n%s\n' "$hdr" "$BODY" > t.blz
    "$BLITZC" run t.blz t.c "$@" 2>/dev/null || fail "the traced program was rejected under: $hdr" "$("$BLITZC" run t.blz t.c "$@" 2>&1)"
    gcc $BLZ_CSEM -I "$REPO/lib" t.c -o t.bin -O0 -lm -w || fail "gcc rejected the traced program under: $hdr"
    [ "$(./t.bin 2>/dev/null)" = "9" ] || fail "the program's own output changed under: $hdr"
    ./t.bin 2>trace.err >/dev/null
}

trace_of 'trace machines Door
trace contracts halve
trace contracts pick
trace contracts Account
trace contracts Acct'
GOT="$(cat trace.err)"
EXPECTED='{"trace":"transition","machine":"Door","event":"open","from":"Closed","to":"Open"}
{"trace":"contract","fn":"Account.withdraw","kind":"require","expr":"amount > 0","passed":true,"at":"t.blz:25","lhs":5,"rhs":0}
{"trace":"contract","fn":"Acct","kind":"invariant","expr":"balance >= 0","passed":true,"at":"t.blz:32","lhs":3,"rhs":0}
{"trace":"contract","fn":"Acct","kind":"invariant","expr":"balance >= 0","passed":true,"at":"t.blz:32","lhs":4,"rhs":0}
{"trace":"contract","fn":"halve","kind":"require","expr":"n % 2 == 0","passed":true,"at":"t.blz:36","lhs":0,"rhs":0}
{"trace":"contract","fn":"pick","kind":"require","expr":"a != b","passed":true,"at":"t.blz:50","lhs":1,"rhs":2}'
[ "$GOT" = "$EXPECTED" ] || fail "a scoped trace traced other than the declarations it names" \
    "$(diff <(printf '%s\n' "$EXPECTED") <(printf '%s\n' "$GOT"))"

# Control: the program-wide flag traces every machine, a target notwithstanding.
trace_of 'trace machines Door' --trace=machines
GOT="$(cat trace.err)"
EXPECTED='{"trace":"transition","machine":"Door","event":"open","from":"Closed","to":"Open"}
{"trace":"transition","machine":"Pump","event":"stop","from":"Idle","to":"Off"}
{"trace":"transition","machine":"Account","event":"withdraw","from":"Active","to":"Active"}
{"trace":"transition","machine":"Account","event":"close","from":"Active","to":"Closed"}'
[ "$GOT" = "$EXPECTED" ] || fail "--trace=machines no longer traces every machine" \
    "$(diff <(printf '%s\n' "$EXPECTED") <(printf '%s\n' "$GOT"))"

# rejects <header> <expected substring>
rejects() {
    printf '%s\n\n%s\n' "$1" "$BODY" > r.blz
    local out
    out="$("$BLITZC" run r.blz r.c 2>&1)" && fail "\`$1\` compiled" "$out"
    case "$out" in
        *"r.blz:1: E_TRACE_TARGET: $2"*) ;;
        *) fail "\`$1\` was not E_TRACE_TARGET on its line: $2" "$out" ;;
    esac
}
rejects 'trace machines Lite' "'Lite' is not a machine, so \`trace machines Lite\` would trace nothing. The machines are: Door, Pump, Account."
rejects 'trace machines halve' "'halve' is not a machine"
rejects 'trace contracts nothing' "'nothing' is not a function, machine or struct that declares a contract"
rejects 'trace contracts plain' "'plain' declares no \`require\`, \`ensure\` or \`invariant\`"
rejects 'trace contracts Pump' "'Pump' declares no \`require\`, \`ensure\` or \`invariant\`"
rejects 'trace arenas Door' "\`trace arenas\` takes no target"
rejects 'trace concurrency main' "\`trace concurrency\` takes no target"
rejects 'trace all Door' "\`trace all\` takes no target"

echo "ok: a trace target scopes its mode to the declaration it names, and one that names none is rejected"
