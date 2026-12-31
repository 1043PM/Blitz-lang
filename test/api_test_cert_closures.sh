#!/usr/bin/env bash
# Every contract clause a program checks at run time is a row of its
# certificate, and a closure's `require`/`ensure` are checked in its helper like
# a function's (#431). A closure has no name of its own, so its rows go under
# the name its stop reports — what it is passed to (`the closure passed to
# apply`, `… to gapply` for `gapply<i64>(...)`, `… to .map`), or `the spawned
# task` — so a stop and its row name one clause: by that name and the line.
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$1"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
unset BLITZ_VERIFY_STRICT
fail() { echo "FAIL: $*"; exit 1; }
cd "$TMP"

cat > clo.blz <<'BLZ'
fn apply(x: i64, f: fn(i64) -> i64) -> i64
    return f(x)
end

generic fn gapply<T>(x: T, f: fn(T) -> T) -> T
    return f(x)
end

fn launch(arena: *Arena, k: i64) performs sync
    spawn(arena) fn()
        require k > 0
        if k < 0 println("unreachable") end
    end
end

fn main() performs sync
    println(apply(4, fn(n: i64) -> i64
        require n >= 0
        ensure result >= 0
        return n
    end))
    println(apply(5, fn(n: i64) -> i64
        ensure result >= 0
        return n + 1
    end))
    println(gapply<i64>(4, fn(n: i64) -> i64
        ensure result > n
        return n + 1
    end))
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(3)
    println(v.iter().map(fn(n: i64) -> i64
        ensure result != 0
        return n * 2
    end).sum())
    mut a = Arena.new(4096)
    defer a.destroy()
    launch(&a, 3)
end
BLZ

OUT=$(echo '{"mode": "full", "source": "'"$TMP"'/clo.blz"}' | "$BLITZC" api)
jq -e '.success == true' <<< "$OUT" > /dev/null || fail "api full failed: $OUT"
ROWS=$(jq -c --arg f "$TMP/clo.blz" '[.certificate.contracts[] | select(.file == $f) | [.fn, .clause, .predicate, .status, .line]]' <<< "$OUT")
EXPECTED='[["the spawned task","require","k > 0","caller_enforced",11],["the closure passed to apply","require","n >= 0","caller_enforced",18],["the closure passed to apply","ensure","result >= 0","proven",19],["the closure passed to apply","ensure","result >= 0","runtime",23],["the closure passed to gapply","ensure","result > n","proven",27],["the closure passed to .map","ensure","result != 0","runtime",33]]'
[ "$ROWS" = "$EXPECTED" ] || fail "closure rows: got $ROWS, expected $EXPECTED"

# The stop names the clause by the row's name and line — the generic HOF by
# its template, as the row does.
cat > stop.blz <<'BLZ'
generic fn gapply<T>(x: T, f: fn(T) -> T) -> T
    return f(x)
end
fn main()
    println(gapply<i64>(4, fn(n: i64) -> i64
        ensure result >= 0
        return 0 - n
    end))
end
BLZ
SC=$(echo '{"mode": "full", "source": "'"$TMP"'/stop.blz"}' | "$BLITZC" api)
ROW=$(jq -r --arg f "$TMP/stop.blz" '.certificate.contracts[] | select(.file == $f) | "\(.fn) at stop.blz:\(.line)"' <<< "$SC")
[ "$ROW" = "the closure passed to gapply at stop.blz:6" ] || fail "the row is '$ROW'"
if R=$("$REPO/blitz.sh" run stop.blz 2>&1); then fail "stop.blz must stop: $R"; fi
grep -q "^postcondition: result >= 0 (-4 >= 0) — $ROW$" <<< "$R" || fail "the stop does not name the row '$ROW': $R"

echo "PASS: api_test_cert_closures"
exit 0
