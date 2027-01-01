#!/usr/bin/env bash
# tools/src_cert.sh holds the compiler's own certificate (src/cert.json) to
# monotonicity (V12 §5, §6; #164): `blz check` fails when the committed
# certificate is stale, and fails a DECREASE against the base ref's certificate
# that no commit declares with a `Cert-decrease: <item>` trailer.
#
# What `blz check` on a green tree cannot show is that the gate FIRES, so every
# case here builds a tree (a git repository, with a base ref) and asks:
#
#   1. regenerating writes src/cert.json, pretty-printed, with its sections;
#      `--check` on the fresh tree passes
#   2. a clause dropped without regenerating       -> stale, naming the fix
#   3. a clause dropped and regenerated, against the base -> refused, naming
#      the item and the exact trailer line to add
#   4. the same decrease declared by a commit's trailer -> accepted, and said
#   5. a non-decrease (a clause added, a body changed) -> accepted
#   6. a declared item that is not the decreased one   -> still refused
#   7. no base ref                                     -> not compared, and said
#   8. THE REAL TREE: the repository's src/, std/ and lib/ copied, certified,
#      committed as the base; `ensure v.length <= v.capacity` dropped from
#      std/vec.blz (a clause of the compiler program's certificate — src/
#      declares no clause of its own today); the gate refuses it, naming
#      fn:Vec_push
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && [ ! -f "$BLITZC" ] && BLITZC="$REPO/build/blitzc.exe"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
export BLITZC
TOOL="$REPO/tools/src_cert.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_src_cert_test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
# The fixture trees are not the repository: a base ref only where a case names one.
export BLITZ_CERT_BASE=""
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
# (The tool reads the library of the tree that it certifies: a fixture's is a link to this one.)
export BLITZ_HOME="$REPO"

FX="$TMP/fx"
git_q() { git -C "$FX" -c commit.gpgsign=false "$@" > /dev/null 2>&1 || fail "git $*" ; }
write_main() {  # $1 = the clause lines of take
    cat > "$FX/src/main.blz" <<EOF
struct Shelf
    units: i64
end

fn take(s: *Shelf, n: i64) -> i64
$1
    s.units = s.units - n
    return s.units
end

fn main()
    mut s: Shelf = Shelf { units: 10 }
    println(take(&s, 3))
end
EOF
}
CLAUSES='    require n > 0
    require s.units >= n
    ensure s.units >= 0'
regen() { "$TOOL" "$FX" > "$TMP/regen.log" 2>&1 || fail "regenerating failed" "$(cat "$TMP/regen.log")"; }
check_ok() {
    OUT="$("$TOOL" --check "$FX" 2>&1)" || fail "$1: the gate refused a tree it must accept" "$OUT"
}
check_bad() {
    local what="$1"; shift
    OUT="$("$TOOL" --check "$FX" 2>&1)" && fail "$what: the gate accepted a tree it must refuse" "$OUT"
    local want
    for want in "$@"; do
        grep -qF -- "$want" <<< "$OUT" || fail "$what: the refusal does not say \`$want\`" "$OUT"
    done
}

mkdir -p "$FX/src"; ln -s "$REPO/std" "$REPO/lib" "$FX/"
write_main "$CLAUSES"

# ── 1. regenerate, and the fresh tree passes ─────────────────────────────────
regen
[ -f "$FX/src/cert.json" ] || fail "1: no src/cert.json written"
jq -e '.generated_by != null and .roots == ["src/main.blz"] and (.contracts | any(.fn == "take" and .clause == "ensure" and .status == "proven")) and (.effects | has("take"))' "$FX/src/cert.json" > /dev/null \
    || fail "1: the certificate's sections" "$(head -c 800 "$FX/src/cert.json")"
[ "$(wc -l < "$FX/src/cert.json")" -gt 20 ] || fail "1: the committed certificate is not pretty-printed"
check_ok "1 (fresh)"
grep -q "not compared: no base ref" <<< "$OUT" || fail "1: without a base ref the gate does not say so" "$OUT"

# ── 2. stale ─────────────────────────────────────────────────────────────────
write_main '    require n > 0
    require s.units >= n'
check_bad "2 (stale)" "src/cert.json is stale" "regenerate it:  tools/src_cert.sh"
write_main "$CLAUSES"
check_ok "2 (restored)"

# ── 3. a decrease against the base, undeclared ───────────────────────────────
git_q init -q
git_q add -A
git_q commit -q -m "base"
git_q tag base
export BLITZ_CERT_BASE=base
check_ok "3 (same as base)"
grep -q "compared with base" <<< "$OUT" || fail "3: the gate does not say it compared" "$OUT"
write_main '    require n > 0
    require s.units >= n'
regen
check_bad "3 (ensure dropped, uncommitted)" "decreases against base" "clause_removed" "fn:take" "Cert-decrease: fn:take" "not declared"
git_q add -A
git_q commit -q -m "drop the ensure

the body cannot meet it"
check_bad "3 (ensure dropped, committed without a trailer)" "clause_removed" "Cert-decrease: fn:take"

# ── 4. declared by a trailer ─────────────────────────────────────────────────
git_q commit -q --amend -m "drop the ensure

the body cannot meet it, and the owner accepted the weaker contract

Cert-decrease: fn:take"
check_ok "4 (declared)"
grep -q "1 declared decrease accepted" <<< "$OUT" || fail "4: the gate does not say the decrease was accepted" "$OUT"
grep -q "clause_removed" <<< "$OUT" || fail "4: the accepted decrease is not listed" "$OUT"

# ── 5. a non-decrease ────────────────────────────────────────────────────────
git_q checkout -q base
git_q checkout -q -b more
write_main '    require n > 0
    require s.units >= n
    ensure s.units >= 0
    ensure result == s.units'
regen
check_ok "5 (a clause added)"
write_main '    require n > 0
    require s.units >= n
    ensure s.units >= 0'
sed -i.bak 's/    s.units = s.units - n/    s.units = (s.units - n) + 0/' "$FX/src/main.blz" && rm -f "$FX/src/main.blz.bak"
regen
check_ok "5 (a body changed)"

# ── 6. a trailer naming another item does not cover it ──────────────────────
write_main '    require n > 0
    require s.units >= n'
regen
git_q add -A
git_q commit -q -m "drop the ensure

declared under the wrong name

Cert-decrease: fn:other"
check_bad "6 (wrong item declared)" "Cert-decrease: fn:take" "not declared"

# ── 7. a base ref the tree does not have ─────────────────────────────────────
BLITZ_CERT_BASE=nosuchref check_ok "7 (no such ref)"
grep -q "not compared" <<< "$OUT" || fail "7: a missing ref is not said to be skipped" "$OUT"
grep -q "NOT CHECKED: that src/cert.json loses nothing" <<< "$OUT" || fail "7: a missing ref is not said as what was not checked" "$OUT"
export BLITZ_CERT_BASE=""

# ── 8. the real tree: a clause of the compiler program's certificate dropped ─
RT="$TMP/real"
mkdir -p "$RT"
cp -r "$REPO/src" "$REPO/std" "$REPO/lib" "$RT/"
rm -f "$RT/src/cert.json"
FX="$RT"
export BLITZ_HOME="$RT"
regen
jq -e '.contracts | any(.fn == "Vec_push" and .predicate == "v.length <= v.capacity")' "$FX/src/cert.json" > /dev/null \
    || fail "8: the compiler's certificate does not carry Vec_push's ensure" "$(head -c 600 "$FX/src/cert.json")"
git_q init -q
git_q add -A
git_q commit -q -m "base"
git_q tag base
export BLITZ_CERT_BASE=base
check_ok "8 (the compiler's certificate, same as base)"
sed -i.bak '/^ *ensure v.length <= v.capacity$/d' "$FX/std/vec.blz" && rm -f "$FX/std/vec.blz.bak"
grep -q 'ensure v.length <= v.capacity' "$FX/std/vec.blz" && fail "8: the clause was not dropped"
check_bad "8 (a clause dropped from the compiler program, not regenerated)" "src/cert.json is stale"
regen
check_bad "8 (a clause dropped from the compiler program)" "clause_removed" "fn:Vec_push" "v.length <= v.capacity" "Cert-decrease: fn:Vec_push"

echo "src certificate gate: regenerate, stale, an undeclared decrease refused, a declared one accepted, non-decreases pass, the real tree with a clause dropped refused — ok"
exit 0
