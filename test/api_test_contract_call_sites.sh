#!/usr/bin/env bash
# Every summary counts each contract clause once, and a `require` is accounted
# for where it is checked: at each call (#685). Before the fix `blz verify`'s
# verdict line counted the C001/C002 notes, which a `require` never gets, so it
# reported 1 clause where `blz doc` and the certificate reported 3; and a
# require's row said `caller_enforced` whether a call met it by arithmetic or
# stopped the program at run time.
#
# The rule: the verify line, `blz doc` and the certificate count the same
# buckets (proven, runtime, caller-enforced, vacuous), and each call of a
# function with a `require` gets one obligation per clause, `proven` when the
# clause — its parameters read as the call's operands in the state the body's
# model holds at the call — follows from what the caller knows there on every
# path that reaches it (its requires, the branch conditions of the path, a
# leading guard among them, the callee's earlier clauses), `runtime`
# otherwise (api_test_contract_path_sites.sh pins the paths). `blz cert diff` reports one going proven -> runtime as
# `obligation_lowered`, and an old certificate with no `call_sites` as no
# decrease.
#
# The true_* callers meet the obligation provably and must be C001 — a leading
# `if c return … end` of any kind is a fact for the calls after it; the
# false_* callers can break it and must be C002: a guard that rules out the
# wrong side, a name written in a loop, a
# `for` binding or a block local shadowing the parameter the fact is about, a
# write through a pointer a call holds, a write after the facts, a piped value,
# and a clause over a value of a type parameter.
#
# Needs the api_test shape: the subject is the verifier's report and the
# certificate, which a `test` block never sees.
# EVIDENCE(arch-contracts): clauses the verifier proves are told C001, and the ones it cannot C002
# EVIDENCE(src-contracts): C001 where proven, C002 where checked at run time
# EVIDENCE(readme-contract-proven): a clause the compiler can prove is reported C001, and its neighbour that it cannot is C002
# EVIDENCE(roadmap-says-three): each clause at a call is reported as proven or as checked while the program runs
# EVIDENCE(readme-proven-note): C001 is the line that says a clause was proven
# EVIDENCE(readme-verify-lists): an obligation a caller can break is listed C002 at its call
# EVIDENCE(readme-contracts-verify-tells): each obligation is printed as proven or as a runtime check
set -uo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="${1:?usage: api_test_contract_call_sites.sh <blitzc>}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$TMP" || exit 1

# ── the reproduction: verify, doc and the certificate count alike ──────────
cat > r.blz <<'EOF'
fn halve(n: i64) -> i64
    require n >= 0
    require n % 2 == 0
    ensure result + result == n
    return n / 2
end

fn main()
    println(halve(10))
    const k: i64 = "7".toInt() ?? 7
    println(halve(k))
end
EOF
OUT=$("$BLITZC" verify r.blz 2>&1) || fail "r.blz must verify: $OUT"
grep -qx "OK: r.blz verified: 0 state machines, 0 compositions, 3 contract clauses (0 proven, 1 checked at runtime, 2 caller-enforced), 4 call-site obligations (2 proven, 2 checked at runtime), no lifetime errors" <<< "$OUT" \
    || fail "the verdict line does not count every clause and call site: $OUT"
for want in "C001: Proven: require n >= 0 of 'halve' at halve(10) in 'main' [symbolic]" \
            "C001: Proven: require n % 2 == 0 of 'halve' at halve(10) in 'main' [symbolic]" \
            "C002: Runtime check: require n >= 0 of 'halve' at halve(k) in 'main'" \
            "C002: Runtime check: require n % 2 == 0 of 'halve' at halve(k) in 'main'"; do
    grep -qxF -- "$want" <<< "$OUT" || fail "missing call-site note [$want] in: $OUT"
done
DOC=$("$BLITZC" doc r.blz 2>/dev/null) || fail "blz doc failed: $DOC"
grep -qF "**Shape.** 3 contract clauses (0 proven, 1 runtime-checked, 2 caller-enforced) · 4 call-site obligations (2 proven, 2 runtime-checked)" <<< "$DOC" \
    || fail "blz doc does not count what verify counts: $DOC"
grep -qF -- "- \`require n >= 0\` — caller-enforced (1 of 2 call sites proven)" <<< "$DOC" || fail "the require's badge does not say how its calls discharge it: $DOC"
CERT=$("$BLITZC" cert r.blz) || fail "blz cert failed: $CERT"
[ "$(jq '[.contracts[] | select(.fn == "halve")] | length' <<< "$CERT")" = 3 ] || fail "the certificate lists halve's 3 clauses: $CERT"
jq -e '[.call_sites[] | select(.fn == "halve") | [.call, .predicate, .status]] == [["halve(10)","n >= 0","proven"],["halve(10)","n % 2 == 0","proven"],["halve(k)","n >= 0","runtime"],["halve(k)","n % 2 == 0","runtime"]]' <<< "$CERT" > /dev/null \
    || fail "the certificate's call_sites rows are not the four obligations: $(jq -c .call_sites <<< "$CERT")"
API=$(printf '{"mode":"verify","source":"r.blz"}\n' | "$BLITZC" api) || fail "api verify failed: $API"
[ "$(jq '.certificate.call_sites | length' <<< "$API")" = 4 ] || fail "the api certificate carries no call_sites: $API"

# ── true/false pairs: what a caller knows at the call ──────────────────────
cat > s.blz <<'EOF'
struct Counter
    value: i64
end

fn need(n: i64) -> i64
    require n >= 0
    return n
end

fn need_val(c: Counter) -> i64
    require c.value >= 0
    return c.value
end

fn need_ptr(c: *Counter) -> i64
    require c.value >= 0
    return c.value
end

fn two(a: i64, b: i64) -> i64
    require a >= 0
    require a + b >= 5
    return a + b
end

generic fn gneed<T>(x: T) -> T
    require x > x - 1
    return x
end

fn zap(c: *Counter)
    c.value = 0 - 1
end

fn true_from_require(n: i64) -> i64
    require n > 0
    return need(n)
end

fn true_from_guard(n: i64) -> Result<i64>
    if n < 0 return Error(NumberError.OutOfRange, "neg") end
    return Ok(need(n))
end

fn true_from_plain_guard(n: i64) -> i64
    if n <= 0 return 0 end
    return need(n - 1)
end

fn false_guard_inverted(n: i64) -> i64
    if n > 0 return 0 end
    return need(n - 1)
end

fn true_after_write(n: i64) -> i64
    require n >= 0
    n = n + 1
    return need(n)
end

fn true_nested_unwritten(n: i64, c: bool) -> i64
    require n >= 0
    if c
        return need(n)
    end
    return 0
end

fn true_field(c: Counter) -> i64
    require c.value >= 1
    return need_val(c)
end

fn true_later_clause(k: i64) -> i64
    return two(k, 5)
end

fn false_written_in_loop(n: i64) -> i64
    require n >= 0
    mut s: i64 = 0
    for i in 0 .. 3
        n = n - 5
        s = s + need(n)
    end
    return s
end

fn false_for_shadow(i: i64) -> i64
    require i >= 0
    mut s: i64 = 0
    for i in 0 - 3 .. 0
        s = s + need(i)
    end
    return s
end

fn false_block_shadow(n: i64) -> i64
    require n >= 0
    if n > 1
        const n: i64 = 0 - 4
        return need(n)
    end
    return 0
end

fn false_zapped(c: *Counter) -> i64
    require c.value >= 1
    zap(c)
    return need_ptr(c)
end

fn false_written_after_facts(n: i64) -> i64
    require n >= 0
    n = n - 10
    return need(n)
end

fn false_pipeline(n: i64) -> i64
    require n >= 0
    return n |> need()
end

fn false_generic(n: i64) -> i64
    require n >= 0
    return gneed(n)
end

fn main()
    const c = Counter { value: 2 }
    println(true_from_require(1) + true_after_write(0) + true_nested_unwritten(1, true) + true_field(c) + true_later_clause(1))
    println(false_written_in_loop(20) + false_for_shadow(0) + false_block_shadow(0) + false_written_after_facts(20) + false_pipeline(1) + false_generic(1))
    println(true_from_guard(2) ?? 0)
    println(true_from_plain_guard(3) + false_guard_inverted(4))
end
EOF
OUT=$("$BLITZC" verify s.blz 2>&1) || fail "s.blz must verify: $OUT"
site() {   # site <caller> → the codes of its call-site notes
    grep -E "^C00[12]: .* of '[^']+' at .* in '$1'( \[symbolic\])?$" <<< "$OUT" | cut -d: -f1 | sort -u | tr '\n' ' '
}
# true_later_clause: `k >= 0` is a runtime check, and `k + 5 >= 5` follows from it.
[ "$(site true_later_clause)" = "C001 C002 " ] || fail "true_later_clause: the second clause follows from the first at the call, got: $(site true_later_clause)"
for f in true_from_require true_from_guard true_from_plain_guard true_after_write true_nested_unwritten true_field; do
    [ "$(site "$f")" = "C001 " ] || fail "$f: a met obligation must be proven at the call, got: $(site "$f")"
done
for f in false_guard_inverted false_written_in_loop false_for_shadow false_block_shadow false_zapped false_written_after_facts false_pipeline false_generic; do
    [ "$(site "$f")" = "C002 " ] || fail "$f: an obligation the call can break must be a runtime check, got: $(site "$f")"
done

# A `test` block's calls are call sites too.
cat > t.blz <<'EOF'
fn need(n: i64) -> i64
    require n >= 0
    return n
end

test "a test calls"
    assertEq(need(3), 3)?
end
EOF
OUT=$("$BLITZC" verify t.blz 2>&1) || fail "t.blz must verify: $OUT"
grep -qxF "C001: Proven: require n >= 0 of 'need' at need(3) in 'test \"a test calls\"' [symbolic]" <<< "$OUT" || fail "a test block's call is not judged, or not named as a test is: $OUT"

# ── a clause's free name is the callee's declaration, not the caller's ─────
# lib.blz's `LIM` is 100; main.blz's `MIN` is 0, and `caller` binds a
# parameter `LIM`. Read with the caller's own names, `require n >= LIM` at
# `lh(n)` could follow from a caller's fact about another binding — a proof
# about one value of a clause that checks another. In the callee's own file a
# global name is one declaration, unless something in scope at the call binds
# it; across files it is a runtime check (two of the program's own files cannot
# both declare `LIM` — E_DUP_VAR — but two packages' private names may).
mkdir -p fx && cd fx || exit 1
cat > lib.blz <<'EOF'
const LIM: i64 = 100

pub fn lh(n: i64) -> i64
    require n >= LIM
    return n
end
EOF
cat > main.blz <<'EOF'
import "lib.blz"

const MIN: i64 = 0

fn need_min(n: i64) -> i64
    require n >= MIN
    return n
end

fn caller(n: i64, LIM: i64) -> i64
    require n >= LIM
    return lh(n)
end

fn same_file(n: i64) -> i64
    require n >= MIN
    return need_min(n)
end

fn shadowed(n: i64) -> i64
    require n >= MIN
    if n > 1
        const MIN: i64 = 50
        return need_min(n)
    end
    return 0
end

fn main()
    println(caller(200, 0) + same_file(1) + shadowed(0))
end
EOF
OUT=$("$BLITZC" verify main.blz 2>&1)
grep -qxF "C002: Runtime check: require n >= LIM of 'lh' at lh(n) in 'caller'" <<< "$OUT" \
    || fail "a callee's global read with the caller's spelling must be a runtime check: $OUT"
grep -qxF "C001: Proven: require n >= MIN of 'need_min' at need_min(n) in 'same_file' [symbolic]" <<< "$OUT" \
    || fail "a global of the caller's own file is the same declaration: $OUT"
grep -qxF "C002: Runtime check: require n >= MIN of 'need_min' at need_min(n) in 'shadowed'" <<< "$OUT" \
    || fail "a local shadowing the global at the call is not the global: $OUT"
cd .. || exit 1

# ── cert diff: a proven obligation lowered is a decrease (counted per caller,
# callee and clause, so `halve(10)` becoming `halve(k)` is seen whatever the
# call's text); a reorder and a new section are not
"$BLITZC" cert r.blz > new.json || fail "cert r.blz"
jq '.call_sites |= map(if .call == "halve(k)" then .status = "proven" else . end)' new.json > old.json
DIFF=$("$BLITZC" cert diff old.json new.json 2>&1) && fail "a lowered obligation must fail cert diff: $DIFF"
grep -q "obligation_lowered" <<< "$DIFF" || fail "cert diff does not name the lowered obligation: $DIFF"
jq '.call_sites |= reverse' new.json > reordered.json
DIFF=$("$BLITZC" cert diff new.json reordered.json 2>/dev/null) || fail "reordered calls are not a decrease: $DIFF"
jq 'del(.call_sites)' new.json > nosites.json
DIFF=$("$BLITZC" cert diff nosites.json new.json 2>/dev/null) || fail "a certificate gaining call_sites is not a decrease: $DIFF"
jq -e '[.information[] | select(.kind == "call_site_added")] == []' <<< "$DIFF" > /dev/null || fail "a side with no call_sites section says nothing about its calls: $DIFF"
exit 0
