#!/usr/bin/env bash
# `--trace=contracts` emits one event per contract check the program runs, at
# every kind of site that checks one, naming the declaration that carries the
# clause as its author wrote it.
#
# The defect this pins (the trace-contract-coverage debt): the trace was emitted
# by each check SITE, so a site that forgot it checked a clause silently — every
# `ensure` at a `return` and a generic instance's `require` went untraced. Once
# those were patched, each site still chose its own name for the event: a
# closure's `ensure` at a `return` reported `""`, or the name of a DIFFERENT
# function (whichever one codegen had emitted last); closures, spawn literals
# and generic instances reported C symbols the author never wrote (`__clo_0`,
# `lit_57`, `gen_i64`); machine events the flat `Door_open`; and a struct
# `invariant` — a contract too — was never traced at all. The rule now: the one
# emitter of a check (CodeGen_emit_contract_check) emits its event, naming
# cg.site.contract_fn — the name a violation's stop reports.
#
# Two oracles, independent of each other:
#   1. BEHAVIOURAL — one program with a clause at every site that checks one
#      (a function's require, its ensure at a `return` and at the fall-through;
#      the same for a generic instance; a machine event; a closure passed to a
#      HOF, which runs twice; a closure whose ensure is checked at its
#      fall-through; an iterator-chain closure, which runs once per element; a
#      spawn literal; a struct invariant at its construction, a value write
#      and a pointer write). The
#      expected events are counted from the source by hand: a site that
#      checks without tracing, traces twice, or names the wrong declaration
#      changes the multiset.
#   2. STRUCTURAL — in the C emitted under --trace=contracts, the number of
#      trace calls equals the number of contract stops, stdlib bodies included.
#      This does not depend on which sites the program above thought to use.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_trace_cov.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
command -v jq >/dev/null || fail "jq is required to parse the trace"

# Each predicate's constant is unique, so an event names its clause unambiguously.
cat > cov.blz <<'EOF'
struct Counter
    value: i64
    invariant value >= 0
end

machine Door
    state Shut
    state Open
    state Off terminal
    on open(k: i64): Shut -> Open
        require k > 10
        ensure k > 11
    end
    on shutdown: Shut | Open -> Off
end

fn plain(n: i64) -> Result<i64>
    require n > 20
    ensure result > 21
    ensure n > 22
    if n > 1000 return Ok(n) end
    return Ok(n)
end

fn plain_fall(n: i64) -> Result<void>
    require n > 30
    ensure n > 31
end

generic fn gen<T>(x: T) -> Result<T>
    require x > 40
    ensure result > 41
    return Ok(x)
end

generic fn gen_fall<T>(x: T)
    require x > 50
    ensure x > 51
end

fn hof(x: i64, body: fn(i64) -> i64) -> i64
    require x > 60
    ensure result > 61
    return body(body(x))
end

fn each(x: i64, body: fn(i64)) -> i64
    body(x)
    return x
end

fn bump(c: *Counter)
    c.value = c.value + 1
end

// A program function whose name begins like a std one: its clause is the
// program's, and only its `at` says so.
fn Vec_total(n: i64) -> i64
    require n > 110
    return n
end

fn launch(arena: *Arena, k: i64) performs sync
    spawn(arena) fn()
        require k > 70
        ensure k > 71
        println(k)
    end
end

fn main() performs sync
    mut arena = Arena.new(4096)
    defer arena.destroy()
    println(plain(100) ?? 0)
    plain_fall(100)?
    println(gen<i64>(100) ?? 0)
    gen_fall<i64>(100)
    println(hof(100, fn(n: i64) -> i64
        require n > 80
        ensure result > 81
        return n + 1
    end))
    println(each(100, fn(n: i64)
        require n > 90
        ensure n > 91
        println(n)
    end))
    mut v: Vec<i64> = Vec.new(&arena, 4)
    v.push(200)
    v.push(300)
    v.push(400)
    println(v.iter().map(fn(x: i64) -> i64
        require x > 100
        ensure result > 101
        return x + 1
    end).sum())
    mut c = Counter { value: 1 }
    c.value = 2
    bump(&c)
    mut d = Door { state: Door.Shut }
    d.open(100)?
    d.shutdown()?
    println(Vec_total(200))
    launch(&arena, 100)
end
EOF

err="$("$BLITZC" run cov.blz cov.c --trace=contracts 2>&1)" || fail "blitzc rejected the coverage program" "$err"
gcc $BLZ_CSEM -I "$REPO/lib" cov.c -o cov.bin -O0 -lm -lpthread -w 2>&1 || fail "gcc rejected the coverage program"
./cov.bin > out.txt 2> err.txt || fail "the coverage program exited non-zero" "$(cat err.txt)"

# ── 1. one event per check, naming the declaration ──────────────────────────
# The stdlib's own clauses (the ensures of the `push` this program calls) are
# traced too — the program-wide mode traces every check, std's included (owner
# decision E1, R76 V0.6). They are left out of THIS list only so that a
# change to the stdlib's contracts does not fail a test about this program's;
# oracle 2 counts them. What separates them is the record's own `at`: a std
# clause is at `std/<file>.blz:<line>`. It used to be a `Vec_` prefix on `fn` —
# a list of one name, which a std clause in any other module walked past, and
# which a program function named `Vec_anything` fell into.
PROGRAM='select(.trace == "contract") | select(.at | startswith("std/") | not)'
STD='select(.trace == "contract") | select(.at | startswith("std/"))'
EVENTS="$(jq -r "$PROGRAM | \"\(.fn)|\(.kind)|\(.passed)|\(.expr)\"" err.txt | LC_ALL=C sort | uniq -c | sed 's/^ *//' | LC_ALL=C sort)"
# Non-vacuity, both ways: the filter keeps std's events out because they ARE
# there (three pushes ran std clauses), and every event left names this file.
[ "$(jq -r "$STD | .fn" err.txt | wc -l)" -gt 0 ] || fail "no std clause was traced — the program-wide mode must trace std's checks too" "$(cat err.txt)"
[ "$(jq -r "$PROGRAM | .at | sub(\":[0-9]+\$\"; \"\")" err.txt | LC_ALL=C sort -u)" = "cov.blz" ] \
    || fail "an event outside std/ names a file other than the program's" "$(jq -r "$PROGRAM | .at" err.txt | LC_ALL=C sort -u)"
EXPECTED="$(LC_ALL=C sort <<'EOF'
1 plain|require|true|n > 20
1 plain|ensure|true|result > 21
1 plain|ensure|true|n > 22
1 plain_fall|require|true|n > 30
1 plain_fall|ensure|true|n > 31
1 gen|require|true|x > 40
1 gen|ensure|true|result > 41
1 gen_fall|require|true|x > 50
1 gen_fall|ensure|true|x > 51
1 hof|require|true|x > 60
1 hof|ensure|true|result > 61
2 the closure passed to hof|require|true|n > 80
2 the closure passed to hof|ensure|true|result > 81
1 the closure passed to each|require|true|n > 90
1 the closure passed to each|ensure|true|n > 91
3 the closure passed to .map|require|true|x > 100
3 the closure passed to .map|ensure|true|result > 101
3 Counter|invariant|true|value >= 0
1 Door.open|require|true|k > 10
1 Door.open|ensure|true|k > 11
1 Vec_total|require|true|n > 110
1 the spawned task|require|true|k > 70
1 the spawned task|ensure|true|k > 71
EOF
)"
[ "$EVENTS" = "$EXPECTED" ] || fail "the contract events are not one per check, naming the declaration (< expected, > traced)" \
    "$(diff <(printf '%s\n' "$EXPECTED") <(printf '%s\n' "$EVENTS"))"

# ── 2. every check the compiler emits carries its trace ─────────────────────
traces="$(grep -oE '_blitz_trace_contract(_vals)?\(' cov.c | wc -l)"
checks="$(grep -oE '__blitz_contract_stop(_vals)?\(' cov.c | wc -l)"
[ "$checks" -gt 0 ] || fail "the emitted C holds no contract check — oracle 2 would be vacuous"
[ "$traces" = "$checks" ] || fail "the emitted C has $checks contract checks but $traces trace calls" \
    "$(grep -nE '_blitz_trace_contract(_vals)?\(|__blitz_contract_stop(_vals)?\(' cov.c)"

echo "ok: every contract check is traced once, naming the declaration that carries it ($checks checks emitted)"
