#!/usr/bin/env bash
# E_CONTRACT_VACUOUS says a clause can never fail, so it may be said only of a
# clause that holds on every path into the point it is checked. Clauses are code
# the program runs in order, and the first false one stops it, so:
#   - a clause is judged against the clauses checked BEFORE it, never a later one
#     (`require n >= 0` before `require n >= 1` is the one that stops at n = -1);
#   - a fact does not survive a clause that calls a function which may write what
#     the fact read (`require c.n >= 1`, `require zap(c)`, `require c.n >= 0`);
#   - a machine event's own state change, and a call in any of its clauses, are
#     writes its ensures see (`ensure o.state == Door.Open` with `o` the machine).
# Each shape below was certified `vacuous` and then stopped at run time (#427).
# The controls are the same shapes with nothing in between that can change the
# fact, and stay vacuous: the rule is narrowed, not switched off.
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$1"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
unset BLITZ_VERIFY_STRICT
fail() { echo "FAIL: $*"; exit 1; }
cd "$TMP"

cat > order.blz <<'BLZ'
// clause order and writers between clauses
struct Counter
    n: i64
end

struct Tally
    total: i64
end

fn zap(c: *Counter) -> bool
    c.n = 0 - 1
    return true
end

fn set5(c: *Counter) -> bool
    c.n = 5
    return true
end

fn drain(t: *Tally) -> bool
    t.total = 0 - 1
    return true
end

fn later_implies(n: i64) -> i64
    require n >= 0
    require n >= 1
    return n
end

fn call_between(c: *Counter) -> i64
    require c.n >= 1
    require zap(c)
    require c.n >= 0
    return 0
end

fn call_meets_all(c: *Counter) -> i64
    require c.n == 0
    require set5(c)
    require c.n == 5
    return 0
end

struct Ordered
    x: i64
    invariant x >= 0
    invariant x >= 1
end

machine Meter
    state Idle
    state Busy
    state Off terminal
    on start(acc: *Tally, n: i64): Idle -> Busy
        require acc.total >= 0
        require drain(acc)
        ensure acc.total >= 0
    end
    on go(n: i64, t: *Tally): Idle -> Busy
        require n >= 0
        require t.total >= 0
        ensure n >= 0
        ensure t.total >= 0
    end
    on shutdown: Idle | Busy -> Off
end

machine Door
    state Open
    state Closed
    state Off terminal
    on close(o: *Door): Open -> Closed
        require o.state == Door.Open
        ensure o.state == Door.Open
    end
    on shutdown: Open | Closed -> Off
end

fn earlier_implies(n: i64) -> i64
    require n > 0
    require n >= 0
    return n
end

fn call_after(c: *Counter) -> i64
    require c.n >= 1
    require c.n >= 0
    require zap(c)
    return 0
end

fn call_elsewhere(c: *Counter, t: *Tally) -> i64
    require c.n >= 1
    require drain(t)
    require c.n >= 0
    return 0
end

fn rules_out(n: i64) -> i64
    require n > 0
    require n < 0
    return n
end

struct Held
    x: i64
    invariant x > 0
    invariant x >= 0
end

fn main()
    println(later_implies(1))
end
BLZ

OUT=$(echo '{"mode": "full", "source": "'"$TMP"'/order.blz"}' | "$BLITZC" api)
jq -e '.success == true' <<< "$OUT" > /dev/null || fail "api full failed: $OUT"
status() {
    jq -r --arg f "$TMP/order.blz" --arg fn "$1" --arg p "$2" '[.certificate.contracts[] | select(.file == $f and .fn == $fn and .predicate == $p) | .status] | join(",")' <<< "$OUT"
}
expect() {
    local got; got=$(status "$1" "$2")
    [ "$got" = "$3" ] || fail "$1 '$2' is '$got', expected '$3'"
}

# The shapes that stop at run time: none is vacuous.
expect later_implies "n >= 0" caller_enforced
expect later_implies "n >= 1" caller_enforced
expect call_between "c.n >= 0" caller_enforced
expect call_meets_all "c.n == 5" caller_enforced
expect Ordered "x >= 0" runtime
expect Ordered "x >= 1" runtime
expect Meter.start "acc.total >= 0" "runtime,runtime"
expect Door.close "o.state == Door.Open" "runtime,runtime"

# The controls: nothing between the fact and the clause can change it.
expect earlier_implies "n >= 0" vacuous
expect call_after "c.n >= 0" vacuous
expect call_elsewhere "c.n >= 0" vacuous
expect rules_out "n < 0" vacuous
expect Held "x >= 0" vacuous
expect Meter.go "n >= 0" "runtime,vacuous"
expect Meter.go "t.total >= 0" "runtime,vacuous"
N=$(jq --arg f "$TMP/order.blz" '[.certificate.contracts[] | select(.file == $f and .status == "vacuous")] | length' <<< "$OUT")
[ "$N" -eq 7 ] || fail "expected exactly the 7 control clauses vacuous, got $N: $OUT"

# The rows keep the order of the clauses, vacuous ones included.
ROWS=$(jq -c --arg f "$TMP/order.blz" '[.certificate.contracts[] | select(.file == $f and .fn == "call_after") | .line]' <<< "$OUT")
[ "$ROWS" = "[87,88,89]" ] || fail "call_after's rows are not in clause order: $ROWS"

# Two of the shapes, run: the clause once certified unable to fail is the one
# that stops.
cat > first.blz <<'BLZ'
fn later_implies(n: i64) -> i64
    require n >= 0
    require n >= 1
    return n
end
fn main()
    println(later_implies(0 - 1))
end
BLZ
if R=$("$REPO/blitz.sh" run first.blz 2>&1); then fail "first.blz must stop: $R"; fi
grep -q "^precondition: n >= 0 (-1 >= 0)" <<< "$R" || fail "the first clause is not the one that stops: $R"

cat > event.blz <<'BLZ'
machine Door
    state Open
    state Closed
    state Off terminal
    on close(o: *Door): Open -> Closed
        require o.state == Door.Open
        ensure o.state == Door.Open
    end
    on shutdown: Open | Closed -> Off
end
fn main()
    mut d = Door { state: Door.Open }
    d.close(&d)?
    println(d.state == Door.Closed)
end
BLZ
if R=$("$REPO/blitz.sh" run event.blz 2>&1); then fail "event.blz must stop: $R"; fi
grep -q "^postcondition: o.state == Door.Open" <<< "$R" || fail "the event's ensure does not stop: $R"

echo "PASS: api_test_contract_vacuous_order"
exit 0
