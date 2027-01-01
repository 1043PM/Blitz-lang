#!/usr/bin/env bash
# An ensure is proven only from code the model reads. Each false_* shape
# below reported `C001: Proven` (or `vacuous`) for an ensure the program then
# violated. The runtime check fired, so the certificate was wrong. In each one,
# the model read a name or a value differently from the program:
#   false_require_call     a call in a `require` writes the location an ensure reads
#   false_ensure_call      a call in an earlier `ensure` does, at exit
#   false_old_call         a call inside `old(...)` does, at entry
#   false_invariant_write  a field write runs an invariant that calls a writer
#   false_invariant_lit    so does a struct literal
#   false_render           `f"{c}"` runs a hand-written `_toString(self: *R, ...)`
#   false_render_value     ...which takes the address of a struct held by value
#   false_param_result     a parameter spelled `result` is not the returned value
#   false_local_result     nor is a local spelled `result`
#   false_template_float   a `generic fn`'s T may be f64, where `x + y > x` fails
# The rules (src/contract_verifier.blz):
#   - every piece of code the function runs is a writer: the body, its
#     contract predicates, the invariant checks its literals and writes
#     trigger, and the `_toString` an f-string calls;
#   - a binding spelled `result` makes `result` unknown;
#   - a value whose type is a template parameter is not modeled as an integer.
# The true_* controls check that each rule stays scoped. A pure call in a
# require, an invariant that calls nothing, an f-string of a scalar, and a
# template's i64 parameter each leave the proof standing.
#
# Needs the api_test shape: the subject is the verifier's verdict.
set -uo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="${1:?usage: api_test_contract_unseen_code.sh <blitzc>}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/c.blz" <<'EOF'
struct C
    n: i64
end

struct D
    n: i64
end

struct Holder
    m: i64
    peer: *D
    invariant touch(peer) >= 0
end

struct Plain
    m: i64
    invariant m >= 0
end

struct R
    n: i64
end

fn bump(c: *C) -> i64
    c.n = 0 - 5
    return 0
end

fn small(n: i64) -> bool
    return n < 100
end

fn touch(d: *D) -> i64
    d.n = 0 - 5
    return 0
end

fn R_toString(self: *R, arena: *Arena) -> string
    self.n = 0 - 5
    return "R"
end

fn false_require_call(c: *C) -> i64
    require c.n >= 0
    require bump(c) >= 0
    ensure c.n > 0
    c.n = c.n + 1
    return 0
end

fn false_ensure_call(c: *C) -> i64
    require c.n >= 0
    ensure bump(c) >= 0
    ensure c.n > 0
    c.n = c.n + 1
    return 0
end

fn false_old_call(c: *C) -> i64
    require c.n >= 0
    ensure old(bump(c)) == 0
    ensure c.n > 0
    c.n = c.n + 1
    return 0
end

fn false_invariant_write(h: *Holder, d: *D) -> i64
    require d.n >= 0
    ensure d.n > 0
    d.n = d.n + 1
    h.m = 3
    return 0
end

fn false_invariant_lit(d: *D) -> i64
    require d.n >= 0
    ensure d.n > 0
    d.n = d.n + 1
    const tmp: Holder = Holder { m: 0, peer: d }
    return tmp.m
end

fn false_render(r: *R, a: *Arena) -> i64
    require r.n >= 0
    ensure r.n > 0
    r.n = r.n + 1
    const s: string = f"{r}"
    return s.length
end

fn false_render_value(r: R, n: i64, a: *Arena) -> i64
    require r.n >= 0
    ensure n >= 0
    const s: string = f"{r}"
    n = r.n
    return n + s.length
end

fn false_param_result(result: i64) -> i64
    require result >= 0
    ensure result >= 0
    return 0 - 1
end

fn false_local_result(x: i64) -> i64
    ensure result == 5
    mut result: i64 = 0
    result = 5
    return 0 - 1
end

generic fn false_template_float<T>(x: T, y: T) -> T
    require y > 0
    ensure x > old(x)
    x = x + y
    return x
end

fn true_pure_require_call(c: *C, n: i64) -> i64
    require c.n >= 0
    require small(n)
    ensure c.n > 0
    c.n = c.n + 1
    return 0
end

fn true_invariant_plain(p: *Plain, c: *C) -> i64
    require c.n >= 0
    ensure c.n > 0
    c.n = c.n + 1
    p.m = 3
    return 0
end

fn true_render_scalar(c: *C, a: *Arena) -> i64
    require c.n >= 0
    ensure c.n > 0
    c.n = c.n + 1
    const s: string = f"{c.n}"
    return s.length
end

generic fn true_template_int<T>(x: T, n: i64) -> T
    require n >= 0
    ensure n >= 1
    n = n + 1
    return x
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

check C002 false_require_call "c.n > 0"
check C002 false_ensure_call "c.n > 0"
check C002 false_old_call "c.n > 0"
check C002 false_invariant_write "d.n > 0"
check C002 false_invariant_lit "d.n > 0"
check C002 false_render "r.n > 0"
check C002 false_render_value "n >= 0"
check C002 false_param_result "result >= 0"
check C002 false_local_result "result == 5"
check C002 false_template_float "x > old(x)"
check C001 true_pure_require_call "c.n > 0"
check C001 true_invariant_plain "c.n > 0"
check C001 true_render_scalar "c.n > 0"
check C001 true_template_int "n >= 1"
exit 0
