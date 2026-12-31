#!/usr/bin/env bash
# The four facts the prover gained (R88 §6), each with the clauses it
# must NOT prove:
#   frame   a name the body never writes keeps its entry value: `v.b == old(v.b)`.
#           Not when it is written under `if`, or by a writer that reaches it.
#   result  `result` is the value of a single final `return`, and top-level locals
#           are values (`const t = n + 1; return t`). Not after several exits, not
#           a local some loop rewrites, not a field read into a local and then
#           overwritten (the local keeps the old value), and never a local
#           shadowing a global the ensure reads.
#   guard   a leading `if c return Error(..) end` gives every checked exit `not c`;
#           `a or b` gives both. Not an `and`, and not a guard after a write (its
#           condition reads values the model would have to place in time).
#   scale   a goal that is a whole multiple of one hypothesis (`2n >= 0` from
#           `n >= 0`, `3n >= 3` from `n > 0`). Not one bound too far.
# The two false_result_* capture shapes are the two ways the first drafts of the
# `result` model were unsound (R88 §6).
#
# Needs the api_test shape: the subject is the verifier's verdict.
set -uo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="${1:?usage: api_test_contract_extensions.sh <blitzc>}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/c.blz" <<'EOF'
const CAP: i64 = 10

struct P
    a: i64
    b: i64
end

fn zero(q: *P)
    q.b = 0
end

fn true_frame(v: *P) -> i64
    ensure v.b == old(v.b)
    v.a = v.a + 1
    return 0
end

fn false_frame_nested(v: *P, flag: bool) -> i64
    ensure v.b == old(v.b)
    if flag
        v.b = 0
    end
    return 0
end

fn false_frame_writer(v: *P, q: *P) -> i64
    ensure v.b == old(v.b)
    v.a = v.a + 1
    zero(q)
    return 0
end

fn true_result(n: i64) -> i64
    require n > 0
    ensure result > 0
    return n + 1
end

fn true_result_local(n: i64) -> Result<i64>
    require n >= 0
    ensure result >= 1
    const t: i64 = n + 1
    return Ok(t)
end

fn true_swap(p: *P)
    ensure p.a == old(p.b)
    ensure p.b == old(p.a)
    mut t: i64 = p.a
    p.a = p.b
    p.b = t
end

fn false_result_loop(n: i64) -> i64
    ensure result == 0
    mut t: i64 = 0
    for i in 0 .. n
        t = t + 1
    end
    return t
end

fn false_result_capture(p: *P) -> i64
    ensure result == p.a
    const t: i64 = p.a
    p.a = 7
    return t
end

// false at n = 20: CAP is the global 10, not the local
fn false_result_shadow(n: i64) -> i64
    require n < 50
    ensure result < CAP
    const CAP: i64 = 100
    return n + CAP - 100
end

fn false_multi_exit(n: i64) -> Result<i64>
    ensure result >= 0
    if n < 0
        return Ok(0 - 1)
    end
    return Ok(n)
end

fn true_guard(p: *P) -> Result<i64>
    ensure p.a <= p.b
    if p.a >= p.b
        return Error(LimitError.PoolFull, "full")
    end
    p.a = p.a + 1
    return Ok(p.a)
end

fn true_guard_or(n: i64) -> Result<i64>
    ensure result >= 0
    if n < 0 or n > 100
        return Error(NumberError.OutOfRange, "out of range")
    end
    return Ok(n)
end

fn false_guard_and(n: i64, m: i64) -> Result<i64>
    ensure result >= 0
    if n < 0 and m < 0
        return Error(NumberError.OutOfRange, "both negative")
    end
    return Ok(n)
end

// false at n = 5: result is -5; read as an entry fact, the guard would say n >= 0
fn false_guard_after_write(n: i64) -> Result<i64>
    ensure result <= 0
    n = 0 - n
    if n < 0
        return Error(NumberError.OutOfRange, "negative")
    end
    return Ok(n)
end

fn true_scale(n: i64) -> i64
    require n >= 0
    ensure result >= 0
    return n * 2
end

fn true_scale_strict(n: i64) -> i64
    require n > 0
    ensure result >= 3
    return n * 3
end

fn false_scale(n: i64) -> i64
    require n >= 0
    ensure result > 0
    return n * 2
end

fn false_scale_strict(n: i64) -> i64
    require n > 0
    ensure result >= 4
    return n * 3
end

fn main()
end
EOF

OUT=$("$BLITZC" "$TMP/c.blz" "$TMP/c.c" 2>&1) || fail "the fixture did not compile: $OUT"

verdict() {   # verdict <fn> <clause text> → C001 | C002 | vacuous | none
    local line
    line=$(printf '%s\n' "$OUT" | grep -F "ensure $2 in '$1'" | head -1)
    case "$line" in
        C001:*) echo C001 ;;
        C002:*) echo C002 ;;
        *E_CONTRACT_VACUOUS*) echo vacuous ;;
        *)      echo none ;;
    esac
}
check() {   # check <want> <fn> <clause text>
    [ "$(verdict "$2" "$3")" = "$1" ] || fail "$2: ensure $3 must be $1, got $(verdict "$2" "$3")"
}

check C001 true_frame "v.b == old(v.b)"
check C002 false_frame_nested "v.b == old(v.b)"
check C002 false_frame_writer "v.b == old(v.b)"
check C001 true_result "result > 0"
check C001 true_result_local "result >= 1"
check C001 true_swap "p.a == old(p.b)"
check C001 true_swap "p.b == old(p.a)"
check C002 false_result_loop "result == 0"
check C002 false_result_capture "result == p.a"
check C002 false_result_shadow "result < CAP"
check C002 false_multi_exit "result >= 0"
check C001 true_guard "p.a <= p.b"
check C001 true_guard_or "result >= 0"
check C002 false_guard_and "result >= 0"
check C002 false_guard_after_write "result <= 0"
check C001 true_scale "result >= 0"
check C001 true_scale_strict "result >= 3"
check C002 false_scale "result > 0"
check C002 false_scale_strict "result >= 4"
exit 0
