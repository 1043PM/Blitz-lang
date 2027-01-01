#!/usr/bin/env bash
# A check that did not look is no pass (tools/unchecked.sh), in a copy of the
# checkout whose phases and tests are stand-ins:
#   1. `blz check --only` of a phase that could not look names what it did not
#      check and exits 3; the same phase that looked exits 0; one that ends with
#      a 3 and says nothing has failed;
#   2. a whole `blz check` with one such phase says so at its end, not "All checks
#      passed", and exits 3;
#   3. under CI what is missing is a failure;
#   4. the suite counts such a test as not run, passes with the others, and keeps
#      a 3 that says nothing as the failure it is, and so a 3 after a part that
#      was not checked, whatever a tool the test ran could not look at; under CI
#      it is a failure; and of tests picked by BLITZ_TEST_ONLY it is no pass;
#   5. two checks at once in one tree do not share what each could not look at;
#   6. a lint run by itself ends with 3 as well.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_unchecked_test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
unset CI BLITZ_UNCHECKED

T="$TMP/tree"
mkdir -p "$T/build" "$T/test"
cp -r "$REPO/blitz.sh" "$REPO/src" "$REPO/std" "$REPO/lib" "$REPO/bin" "$REPO/tools" "$T/"
cp "$BLITZC" "$T/build/blitzc"
# How much memory a compile of the compiler takes, where it was measured (tools/fanout.sh): the suite asks for it.
[ ! -f "$BLITZC.peak" ] || cp "$BLITZC.peak" "$T/build/blitzc.peak"
[ ! -x "$REPO/build/blz_run" ] || cp "$REPO/build/blz_run" "$T/build/"
git -C "$T" init -q      # check configures a merge driver in the repository it is in
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/tools/hooks/commit-msg"

wasm() { printf '#!/usr/bin/env bash\n. "$(dirname "$0")/unchecked.sh"\n%s\n' "$1" > "$T/tools/lint_wasm_target.sh"; chmod +x "$T/tools/lint_wasm_target.sh"; }
blitz() { RC=0; (cd "$T" && "$@") > "$TMP/out" 2>&1 || RC=$?; }
is() { [ "$RC" -eq "$1" ] || fail "$2: status $RC, not $1" "$(tail -20 "$TMP/out")"; }
said() { grep -qF -- "$1" "$TMP/out" || fail "$2" "$(tail -20 "$TMP/out")"; }
MISSING='blz_unchecked "the toy target" "a toy compiler"'

# 1.
wasm "$MISSING"
blitz ./blitz.sh check --only=wasm; is 3 "--only of a phase that did not look"
said "- the toy target — it needs a toy compiler" "what was not checked is not named"
grep -qE 'wasm +NOT CHECKED' "$TMP/out" || fail "the table calls the phase ok" "$(tail -20 "$TMP/out")"
wasm 'exit 0'; blitz ./blitz.sh check --only=wasm; is 0 "--only of a phase that looked"
wasm 'exit 3'; blitz ./blitz.sh check --only=wasm; is 1 "a 3 that says nothing"
wasm 'blz_part_not_here "a part" "b"; exit 3'; blitz ./blitz.sh check --only=wasm; is 1 "a 3 after a part that was not checked"
wasm 'blz_part_not_here "a part" "b"; exit 0'; blitz ./blitz.sh check --only=wasm; is 3 "a phase that did not look at a part"
# 3.
wasm "$MISSING"; blitz env CI=true ./blitz.sh check --only=wasm; is 1 "something missing under CI"

# 2. Every phase but one is replaced by nothing; how the check ends is its own.
awk '/^    CHECK_KNOWN=/ { print "    for f in $(compgen -A function ck_); do [ $f = ck_wasm ] || eval \"$f() { :; }\"; done" } { print }' "$REPO/blitz.sh" > "$T/blitz.sh"
grep -q 'compgen -A function ck_' "$T/blitz.sh" || fail "fixture: the phases could not be replaced"
blitz ./blitz.sh check; is 3 "a whole check with a phase that did not look"
said "- the toy target — it needs a toy compiler" "the whole check does not name what it did not check"
grep -q "All checks passed" "$TMP/out" && fail "a check that did not look at everything says that all passed" "$(tail -5 "$TMP/out")"
wasm 'exit 0'; blitz ./blitz.sh check; is 0 "a whole check that looked at everything"
said "All checks passed" "a check that looked at everything does not say so"
cp "$REPO/blitz.sh" "$T/blitz.sh"

# 4. The modules' own tests are the real suite's.
grep -rlZ --include='*.blz' '^test "' "$T/src" "$T/std" | xargs -0 rm -f
printf 'test "one"\n    assertEq(1, 1)?\nend\n' > "$T/test/test_one.blz"
toy() { printf '#!/usr/bin/env bash\n. "%s/tools/unchecked.sh"\n%s\n' "$T" "$2" > "$T/test/api_test_$1.sh"; }
toy sees 'exit 0'; toy blind "$MISSING"
blitz ./blitz.sh test; is 0 "a suite with a test that did not look"
said "NOT RUN api_test_blind.sh" "the test that did not look is not said to be not run"
said "- the toy target — it needs a toy compiler" "the suite does not name what it did not check"
said "API certificate tests: 1 passed" "the test that did not look is counted as passed"
grep -q "All tests passed" "$TMP/out" && fail "the suite says that all passed" "$(tail -5 "$TMP/out")"
toy blind 'exit 3'; blitz ./blitz.sh test; is 1 "a test that ends with a 3 and says nothing"
toy blind 'blz_part_not_here "a part" "b"; exit 3'; blitz ./blitz.sh test; is 1 "a test that fails with a 3 after a part it did not look at"
toy blind '(blz_not_here "a part" "b"); exit 3'; blitz ./blitz.sh test; is 1 "a test that fails with a 3 after a subshell that did not look"
wasm "$MISSING"
toy blind "\"$T/tools/lint_wasm_target.sh\"; exit 3"; blitz ./blitz.sh test; is 1 "a test that fails with a 3 after a tool that did not look"
toy blind '[ "${1:-}" = child ] && blz_not_here "a child" "b"; bash "$0" child; exit 3'; blitz ./blitz.sh test; is 1 "a test that fails with a 3 after a run of itself that did not look"
toy blind "\"$T/tools/lint_wasm_target.sh\" || true; exit 0"; blitz env CI=true ./blitz.sh test; is 0 "a test whose tool did not look, at a fixture"
wasm 'blz_part_not_here "the toy fixture" "b"'
blitz env BLITZ_UNCHECKED="$TMP/outer" ./blitz.sh test; is 0 "a suite inside a check"
[ ! -s "$TMP/outer" ] || fail "what a tool says of a test's fixture goes to the check's record" "$(cat "$TMP/outer")"
said "All tests passed" "what a tool says of a test's fixture is the suite's"
toy blind 'blz_not_here "the toy platform" "a toy"'; blitz env CI=true BLITZ_REBUILD_CHECKPOINT=1 BLITZ_RED_FILE="$TMP/red" ./blitz.sh test; is 1 "a test that did not run under CI"
said "1 test(s) did not run, and CI has to run them all" "CI's suite does not say why it fails"
[ "$(cat "$TMP/red" 2>&1)" = "test api_test_blind.sh" ] || fail "the merge train is not told which test did not run" "$(cat "$TMP/red" 2>&1)"
echo api_test_blind.sh > "$TMP/only"
blitz env BLITZ_TEST_ONLY="$TMP/only" ./blitz.sh test; is 3 "a picked test that did not look"
echo api_test_sees.sh > "$TMP/only"
blitz env BLITZ_TEST_ONLY="$TMP/only" ./blitz.sh test; is 0 "a picked test that looked"

# 5. The first waits in its phase until the second has begun and ended.
wasm "blz_part_not_here \"the toy target\" \"a toy compiler\"; touch \"$TMP/first\"; for i in \$(seq 600); do [ ! -e \"$TMP/second\" ] || exit 0; sleep 0.1; done; exit 1"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/tools/lint_fp_contract.sh"
(cd "$T" && ./blitz.sh check --only=wasm) > "$TMP/first.out" 2>&1 & first=$!
for _ in $(seq 600); do [ ! -e "$TMP/first" ] || break; sleep 0.1; done
blitz ./blitz.sh check --only=fp; is 0 "a check that looked, beside one that did not"
touch "$TMP/second"; RC=0; wait "$first" || RC=$?; cp "$TMP/first.out" "$TMP/out"
is 3 "a check that did not look, beside one that did"

# 6.
printf '#!/usr/bin/env bash\n. "$(dirname "$0")/unchecked.sh"\nblz_not_here "the toy lengths" "a toy"\n' > "$T/tools/lint_narrowed_lengths.sh"
# (The lint's other tools are the real run's, and slow.)
for l in $(sed -n '/^if \$IS_LINT_PREAMBLE/,/^fi$/p' "$T/blitz.sh" | grep -oE 'tools/[a-z_0-9]+\.(sh|py)' | sort -u); do
    case "$l" in */lint_narrowed_lengths.sh | */unchecked.sh) ;; *.py) echo > "$T/$l" ;; *) printf '#!/usr/bin/env bash\nexit 0\n' > "$T/$l" ;; esac
done
blitz ./blitz.sh lint-preamble; is 3 "a lint run by itself"
said "- the toy lengths — it needs a toy" "the lint does not name what it did not check"

echo "ok: a check that did not look is named and is no pass, in a phase, in a whole check and in the suite; under CI it fails"
