#!/usr/bin/env bash
# `blz check --quick` runs every cheap phase to its end and reports each that
# fails (#1562), in a copy of the checkout whose phases are broken on purpose:
#   1. a red phase does not stop the ones after it, and every red one is named;
#   2. it exits 1 then, and 0 when all pass, saying either way what it did not
#      run or that it is not the gate;
#   3. a source newer than the compiler is said;
#   4. its limit is a number of seconds, and only `check` takes it.
# And a whole `blz check` that stops leaves the phase it stopped in, one that was
# killed too, in the file BLITZ_RED_FILE names (#1856).
# Which phases a limit takes is tools/check_order.py --self-test's.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_check_quick.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

T="$TMP/tree"
mkdir -p "$T/build"
cp -r "$REPO/blitz.sh" "$REPO/src" "$REPO/std" "$REPO/lib" "$REPO/bin" "$REPO/tools" "$T/"
cp "$BLITZC" "$T/build/blitzc"
git -C "$T" init -q      # check configures a merge driver in the repository it is in

# The commit hook's self-test reads the repository; it is not what is asked here.
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/tools/hooks/commit-msg"

# Three phases cost a second in this copy's table and the others 999, so what a
# re-measured table says does not move the test. Each one's script is a stand-in.
awk -F'\t' -v OFS='\t' '/^#/ || NF < 7 {print; next} {$7 = ($1 == "json-ident" || $1 == "unkept-self" || $1 == "wasm") ? 1 : 999; print}' \
    "$REPO/tools/check_order.tsv" > "$T/tools/check_order.tsv"
phase() { printf '#!/usr/bin/env bash\necho "ran %s"\nexit %s\n' "$1" "$2" > "$T/tools/$1"; chmod +x "$T/tools/$1"; }
quick() { (cd "$T" && ./blitz.sh check "$@") > "$TMP/out" 2>&1; }
said() { grep -qF -- "$1" "$TMP/out" || fail "$2" "$(tail -20 "$TMP/out")"; }

# 2. All pass.
for p in lint_json_ident.sh unkept_scan.sh lint_wasm_target.sh; do phase "$p" 0; done
touch "$T/build/blitzc"
quick --quick=1 || fail "three phases that pass do not pass" "$(tail -20 "$TMP/out")"
[ "$(grep -c '^ran ' "$TMP/out")" = 3 ] || fail "--quick=1 did not run the three phases of a second" "$(cat "$TMP/out")"
said "This is not the gate" "a passing --quick does not say it is not the gate"
grep -qE 'not run:.*\brebuild\b' "$TMP/out" || fail "--quick does not name what it left out" "$(tail -20 "$TMP/out")"
grep -q "WARN" "$TMP/out" && fail "a compiler newer than its sources is called stale" "$(cat "$TMP/out")"

# 1. Two of the three fail: each runs, both are named, the third passes.
phase lint_json_ident.sh 1
phase lint_wasm_target.sh 1
quick --quick=1 && fail "two red phases pass" "$(tail -20 "$TMP/out")"
[ "$(grep -c '^ran ' "$TMP/out")" = 3 ] || fail "a red phase stopped the ones after it" "$(cat "$TMP/out")"
for p in json-ident wasm; do grep -qE "failed:.* $p\b" "$TMP/out" || fail "red phase $p is not named" "$(tail -20 "$TMP/out")"; done
grep -qE "failed:.* unkept-self\b" "$TMP/out" && fail "a phase that passed is named as failed" "$(tail -20 "$TMP/out")"

# 3. A source newer than the compiler.
touch -d '+1 minute' "$T/src/main.blz"
quick --quick=1 && fail "two red phases pass" "$(tail -20 "$TMP/out")"
said "src/main.blz is newer than the compiler" "a stale compiler is not said"

# 4. The flag.
for bad in 0 x -3 ''; do
    quick "--quick=$bad" && fail "--quick=$bad is accepted"
    said "E_FLAG_VALUE: --quick takes a positive integer of seconds" "--quick=$bad is not refused by its code"
done
(cd "$T" && ./blitz.sh rebuild --quick) > "$TMP/out" 2>&1 && fail "rebuild takes --quick"
said "E_UNKNOWN_FLAG: '--quick'" "rebuild --quick is not refused by its code"

# 5. The phases named, and what they are asked of: the C compiler a phase read
#    the runtime's header precompiled under has a row in tools/pch_same.tsv.
for p in lint_json_ident.sh unkept_scan.sh lint_wasm_target.sh; do phase "$p" 0; done
touch -d '-1 minute' "$T/src/main.blz"
quick --only=wasm || fail "--only=wasm does not pass" "$(tail -20 "$TMP/out")"
grep -qF "Only this ran: wasm. It is not the gate" <<< "$(tail -n 1 "$TMP/out")" || fail "--only=wasm does not end by saying that only wasm ran" "$(tail -5 "$TMP/out")"
[ "$(grep '^ran ' "$TMP/out")" = "ran lint_wasm_target.sh" ] || fail "--only=wasm ran other phases" "$(cat "$TMP/out")"
for bad in nothing rebuild ablation wasm,nothing ''; do
    quick "--only=$bad" && fail "--only=$bad is accepted"
    said "E_FLAG_VALUE: --only takes phases of the check" "--only=$bad is not refused by its code"
done
quick --only=wasm --quick && fail "--only and --quick are taken together"
said "E_FLAG_VALUE: --only names the phases" "--only with --quick is not refused by its code"
printf '#!/usr/bin/env bash\nprintf "a-new-gate\\tgcc\\n" >> "$BLZ_PCH_USED"\n' > "$T/tools/lint_wasm_target.sh"
quick --only=wasm && fail "a gate that reads the header precompiled under a compiler nothing measured passes" "$(tail -20 "$TMP/out")"
said "never compared with its text under it, for a-new-gate" "the gate with no row is not named"
grep -qF "Only this ran: wasm. It is not the gate" <<< "$(tail -n 1 "$TMP/out")" || fail "a failing --only=wasm does not end by saying that only wasm ran" "$(tail -5 "$TMP/out")"

# 6. BLITZ_RED_FILE: the phase a whole check stopped in, which here is its first.
awk -F'\t' -v OFS='\t' '$1 == "wasm" {$2 = "text"; $6 = 999; $7 = 1} {print}' "$T/tools/check_order.tsv" > "$TMP/table" && cp "$TMP/table" "$T/tools/check_order.tsv"
for how in 'exit 1' 'kill -9 $$'; do
    printf '#!/usr/bin/env bash\n%s\n' "$how" > "$T/tools/lint_wasm_target.sh"
    echo "of an earlier run" > "$TMP/red"
    (cd "$T" && BLITZ_RED_FILE="$TMP/red" ./blitz.sh check) > "$TMP/out" 2>&1 && fail "a check whose first phase fails passes" "$(tail -20 "$TMP/out")"
    [ "$(cat "$TMP/red")" = "phase wasm" ] || fail "BLITZ_RED_FILE does not name the phase that stopped the check ($how)" "$(cat "$TMP/red"; tail -20 "$TMP/out")"
done

echo "check --quick: every cheap phase runs to its end, every red one is named, a stale compiler is said; --only: the phases named, and a compiler the precompiled header was not measured with fails; a whole check that stops names its phase to who asked"
