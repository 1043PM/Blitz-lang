#!/usr/bin/env bash
# DEBT(contract-subst-model), CLOSED: build_subst_from_body used to turn a
# body into a var -> post-state map by reading its top-level assignments one
# at a time, which is exact only when each variable is assigned once, at top
# level, and nothing else can write it. Three shapes broke that and each used
# to report `C001: Proven` for a FALSE `ensure` (the runtime guard still fired,
# so the certificate — not the binary — was wrong):
#   false_repeated_write   a second top-level assignment to the SAME target
#                          kept the FIRST mapping (lookup was first-match), so
#                          `c.value = c.value + 1` twice proved "+1" for a body
#                          that actually adds 2.
#   false_nested_write     an assignment inside `if`/`loop`/`match` was never
#                          scanned, so its target read as unchanged.
#   false_pointer_write    a callee holding a pointer (`zap(c)`) can rewrite
#                          the pointee invisibly to the flat top-level scan.
# Shapes found later by mutation testing (each its own fix, each a false
# contract the prover proved, or called vacuous, before it):
#   false_opaque_write     a top-level write of a value the engine cannot lower
#                          (`c.value = neg()`) was skipped, so its target read
#                          as unchanged; it is marked unknown like (b) below.
#   false_early_exit       a `return` the ensures are checked at, nested before
#                          a top-level write, left without it while the model
#                          read the write as done; every top-level write after
#                          the statement holding such an exit is unknown (a
#                          return built by `Error(...)` is not checked there).
#   false_rebind           a receiver rebound as a whole (`c = d`) made
#                          `c.value` a field of another object, read as the
#                          entry object's; every field off a rebound name is
#                          unknown.
#   false_alias            a field written through one receiver (`b.value`)
#                          may be the field another receiver names
#                          (`a.value`): two pointers can name one object, so
#                          the write declines every other receiver's field of
#                          that name.
#
# The fix: (a) sequential substitution composes a REPEATED top-level
# assignment onto the prior one instead of losing it (exact, so the true
# control below is now provable where it used to require runtime checking);
# (b) a write reachable only through nested control flow, or through a
# pointer a call receives, is marked UNKNOWN, so any ensure mentioning it (or
# a field reached off it) declines to a runtime check rather than reusing a
# stale mapping. The true_* controls confirm the decline is scoped to the
# affected variable, not the whole function: each proves an ensure about a
# variable the body writes at top level (`n = n + 1`) beside the unmodeled
# write — a clause a require already holds on an input the body never writes
# is E_CONTRACT_VACUOUS (R70 R7.3), not a proof the control could use.
#
# Needs the api_test shape: the subject is the verifier's verdict, which a
# `test` block never sees (a runtime guard is emitted either way).
set -uo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="${1:?usage: api_test_contract_subst_model.sh <blitzc>}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

{
    echo 'struct Counter'
    echo '    value: i64'
    echo 'end'
    echo
    echo '// --- shape 1: a repeated top-level assignment to the SAME target ---'
    echo
    echo 'fn false_repeated_write(c: *Counter) -> Result<i64>'
    echo '    require c.value >= 0'
    echo '    ensure c.value == old(c.value) + 1'
    echo '    c.value = c.value + 1'
    echo '    c.value = c.value + 1'
    echo '    return Ok(c.value)'
    echo 'end'
    echo
    echo 'fn true_repeated_write(c: *Counter) -> Result<i64>'
    echo '    require c.value >= 0'
    echo '    ensure c.value == old(c.value) + 2'
    echo '    c.value = c.value + 1'
    echo '    c.value = c.value + 1'
    echo '    return Ok(c.value)'
    echo 'end'
    echo
    echo '// --- shape 2: an assignment reachable only inside nested control flow ---'
    echo
    echo 'fn false_nested_write(flag: bool, n: i64) -> Result<i64>'
    echo '    require n >= 0'
    echo '    ensure n >= 0'
    echo '    if flag'
    echo '        n = 0 - 1'
    echo '    end'
    echo '    return Ok(n)'
    echo 'end'
    echo
    echo 'fn true_nested_write(flag: bool, n: i64, m: i64) -> Result<i64>'
    echo '    require n >= 0'
    echo '    ensure n >= 1'
    echo '    if flag'
    echo '        m = 0 - 1'
    echo '    end'
    echo '    n = n + 1'
    echo '    return Ok(n + m - m)'
    echo 'end'
    echo
    echo '// --- shape 3: a write through a callee holding a pointer ---'
    echo
    echo 'fn zap(c: *Counter)'
    echo '    c.value = 0 - 1'
    echo 'end'
    echo
    echo 'fn false_pointer_write(c: *Counter) -> Result<i64>'
    echo '    require c.value >= 0'
    echo '    ensure c.value >= 0'
    echo '    zap(c)'
    echo '    return Ok(c.value)'
    echo 'end'
    echo
    echo 'fn true_pointer_write(c: *Counter, n: i64) -> Result<i64>'
    echo '    require n >= 0'
    echo '    ensure n >= 1'
    echo '    zap(c)'
    echo '    n = n + 1'
    echo '    return Ok(n)'
    echo 'end'
    echo
    echo '// --- shape 4: a write whose value the engine cannot lower ---'
    echo
    echo 'fn neg() -> i64'
    echo '    return 0 - 7'
    echo 'end'
    echo
    echo '// false at c.value = 0, n = 0: c.value + n is -6'
    echo 'fn false_opaque_write(c: *Counter, n: i64) -> Result<i64>'
    echo '    require c.value >= 0'
    echo '    require n >= 0'
    echo '    ensure c.value + n >= 1'
    echo '    n = n + 1'
    echo '    c.value = neg()'
    echo '    return Ok(n)'
    echo 'end'
    echo
    echo 'fn true_opaque_write(c: *Counter, n: i64) -> Result<i64>'
    echo '    require n >= 0'
    echo '    ensure n >= 1'
    echo '    c.value = neg()'
    echo '    n = n + 1'
    echo '    return Ok(n)'
    echo 'end'
    echo
    echo '// --- shape 5: an exit the ensures are checked at, before a write ---'
    echo
    echo '// false at stop = true, c.value = 0: the write never runs'
    echo 'fn false_early_exit(c: *Counter, stop: bool) -> Result<i64>'
    echo '    ensure c.value == 5'
    echo '    if stop'
    echo '        return Ok(0)'
    echo '    end'
    echo '    c.value = 5'
    echo '    return Ok(c.value)'
    echo 'end'
    echo
    echo '// an exit built by Error(...) is not checked'
    echo 'fn true_error_exit(c: *Counter, stop: bool) -> Result<i64>'
    echo '    ensure c.value == 5'
    echo '    if stop'
    echo '        return Error(LookupError.NoMatch, "stopped")'
    echo '    end'
    echo '    c.value = 5'
    echo '    return Ok(c.value)'
    echo 'end'
    echo
    echo '// a write before an exit has run on every path'
    echo 'fn true_write_before_exit(n: i64, stop: bool) -> Result<i64>'
    echo '    require n >= 0'
    echo '    ensure n >= 1'
    echo '    n = n + 1'
    echo '    if stop'
    echo '        return Ok(n)'
    echo '    end'
    echo '    return Ok(n + 1)'
    echo 'end'
    echo
    echo '// --- shape 6: a receiver rebound as a whole ---'
    echo
    echo '// false at c.value = 1, d.value = -7: c names d after the write'
    echo 'fn false_rebind(c: *Counter, d: *Counter) -> Result<i64>'
    echo '    require c.value >= 0'
    echo '    ensure c.value >= 0'
    echo '    c = d'
    echo '    return Ok(0)'
    echo 'end'
    echo
    echo '// the same for a struct held by value: false at s.value = 1, t.value = -7'
    echo 'fn false_rebind_value(s: Counter, t: Counter) -> Result<i64>'
    echo '    require s.value >= 0'
    echo '    ensure s.value >= 0'
    echo '    s = t'
    echo '    return Ok(s.value)'
    echo 'end'
    echo
    echo 'fn true_rebind(c: *Counter, d: *Counter, n: i64) -> Result<i64>'
    echo '    require n >= 0'
    echo '    ensure n >= 1'
    echo '    c = d'
    echo '    n = n + 1'
    echo '    return Ok(n)'
    echo 'end'
    echo
    echo '// --- shape 7: a field written through another receiver ---'
    echo
    echo 'struct Pair'
    echo '    value: i64'
    echo '    other: i64'
    echo 'end'
    echo
    echo '// false for false_alias(&x, &x): a.value is 3'
    echo 'fn false_alias(a: *Counter, b: *Counter) -> Result<i64>'
    echo '    ensure a.value == 5'
    echo '    a.value = 5'
    echo '    b.value = 3'
    echo '    return Ok(0)'
    echo 'end'
    echo
    echo '// false for false_alias_kept(&x, &x) at x.value = 0: a.value is -1'
    echo 'fn false_alias_kept(a: *Counter, b: *Counter, n: i64) -> Result<i64>'
    echo '    require a.value >= 0'
    echo '    require n >= 0'
    echo '    ensure a.value + n >= 1'
    echo '    n = n + 1'
    echo '    b.value = 0 - 1'
    echo '    return Ok(n)'
    echo 'end'
    echo
    echo '// a field of another name is another location'
    echo 'fn true_alias(a: *Pair, b: *Pair) -> Result<i64>'
    echo '    ensure a.value == 5'
    echo '    a.value = 5'
    echo '    b.other = 3'
    echo '    return Ok(0)'
    echo 'end'
    echo
    echo 'fn main()'
    echo 'end'
} > "$TMP/c.blz"

OUT=$("$BLITZC" "$TMP/c.blz" "$TMP/c.c" 2>&1) || fail "the fixture did not compile: $OUT"

verdict() {   # verdict <fn> → C001 | C002 | none
    local line
    line=$(printf '%s\n' "$OUT" | grep -E "ensure .* in '$1'" | head -1)
    case "$line" in
        C001:*) echo C001 ;;
        C002:*) echo C002 ;;
        *)      echo none ;;
    esac
}

for f in false_repeated_write false_nested_write false_pointer_write false_opaque_write false_early_exit false_rebind false_rebind_value false_alias false_alias_kept; do
    [ "$(verdict "$f")" = "C002" ] || fail "$f: a false contract must be a runtime check, got $(verdict "$f")"
done
for f in true_repeated_write true_nested_write true_pointer_write true_opaque_write true_error_exit true_write_before_exit true_rebind true_alias; do
    [ "$(verdict "$f")" = "C001" ] || fail "$f: a provable contract must stay proven, got $(verdict "$f")"
done
exit 0
