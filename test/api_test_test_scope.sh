#!/usr/bin/env bash
# `blitz.sh test` reads what its subject owns, and reports whatever it finds.
#
# Two defects this pins (2026-09-29):
#
#   1. `test <file>` is about the CALLER's file, yet it compared the program's
#      stdout against "$SCRIPT_DIR/test/golden/<basename>.out" — a golden of the
#      compiler's own checkout, found by the file's NAME. A user's
#      test_generic_bound_args_ok.blz printing its own text FAILED with "stdout
#      differs from test/golden/test_generic_bound_args_ok.out". A file's golden
#      lives beside it (<dir>/golden/<name>.out) — the same path for test/*.blz
#      run from this repo — and it pins only a file that does not self-assert,
#      the rule the suite already applied.
#
#   2. The suite's discovery ran `grep` for in-module tests (src/, std/) as a
#      pipeline stage under set -euo pipefail. A tree with none — grep exit 1 —
#      or without src/ — exit 2 — ended the script right after the per-test
#      lines: no summary, no message, a non-zero status. No in-module tests is a
#      legitimate tree; a grep that cannot read the tree is an error, and says so.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_test_scope.XXXXXX")"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
unset BLITZ_HOME
export GIT_CEILING_DIRECTORIES="$TMP"

# ── The fixture: a checkout with no src/, and a caller's directory ───────────
TREE="$TMP/tree"
USER_DIR="$TMP/user"
mkdir -p "$TREE/build" "$TREE/test/golden" "$TREE/tools" "$USER_DIR"
cp "$REPO/blitz.sh" "$TREE/"
cp "$REPO/tools/cflags.sh" "$REPO/tools/blz_emit.sh" "$REPO/tools/stop_chain.sh" "$REPO/tools/blzc.sh" "$REPO/tools/units.sh" "$TREE/tools/"
cp -r "$REPO/lib" "$REPO/std" "$TREE/"
cp "$BLITZC" "$TREE/build/blitzc"
[ ! -x "$REPO/build/blz_run" ] || cp "$REPO/build/blz_run" "$TREE/build/blz_run"
mkdir -p "$TREE/tools/run"
cp "$REPO"/tools/run/*.sh "$TREE/tools/run/"

# A golden-output test of the checkout, and a caller's file of the same NAME.
cat > "$TREE/test/test_same_name.blz" <<'EOF'
fn main()
    println("the checkout's program")
end
EOF
printf "the checkout's program\n" > "$TREE/test/golden/test_same_name.out"
cat > "$USER_DIR/test_same_name.blz" <<'EOF'
fn main()
    println("my own program")
end
EOF

# run_in <dir> <name> <args...>: run TREE's blitz.sh from <dir>; stdout, stderr
# and the exit status land in $TMP/<name>.{out,err,rc}.
run_in() {
    local dir="$1" name="$2"; shift 2
    local rc=0
    (cd "$dir" && "$TREE/blitz.sh" "$@") > "$TMP/$name.out" 2> "$TMP/$name.err" || rc=$?
    echo "$rc" > "$TMP/$name.rc"
}
show() { printf -- '--- stdout\n%s\n--- stderr\n%s\n' "$(tail -n 20 "$TMP/$1.out")" "$(tail -n 20 "$TMP/$1.err")"; }
rc_of() { cat "$TMP/$1.rc"; }

# ── 1. test <file>: the golden beside the file, never the checkout's ─────────
run_in "$USER_DIR" own test test_same_name.blz
[ "$(rc_of own)" = 0 ] \
    || fail "'test test_same_name.blz' in the caller's directory compared against the checkout's golden of the same name" "$(show own)"
grep -qxF "my own program" "$TMP/own.out" || fail "'test <file>' did not run the caller's file" "$(show own)"

# The golden beside the file IS read: a differing one fails, a matching one passes.
mkdir -p "$USER_DIR/golden"
printf 'something else\n' > "$USER_DIR/golden/test_same_name.out"
run_in "$USER_DIR" own_bad test test_same_name.blz
[ "$(rc_of own_bad)" != 0 ] && grep -qF "stdout differs from golden/test_same_name.out" "$TMP/own_bad.out" \
    || fail "'test <file>' ignored the golden beside the file" "$(show own_bad)"
printf 'my own program\n' > "$USER_DIR/golden/test_same_name.out"
run_in "$USER_DIR" own_ok test test_same_name.blz
[ "$(rc_of own_ok)" = 0 ] || fail "'test <file>' failed against a matching golden beside it" "$(show own_ok)"

# A checkout's test/*.blz keeps test/golden — its golden is beside it too — by
# a relative path from the checkout and by an absolute one from anywhere.
run_in "$TREE" tree_rel test test/test_same_name.blz
[ "$(rc_of tree_rel)" = 0 ] || fail "'test test/<file>' from the checkout failed against its own golden" "$(show tree_rel)"
printf 'drifted\n' > "$TREE/test/golden/test_same_name.out"
run_in "$USER_DIR" tree_abs test "$TREE/test/test_same_name.blz"
[ "$(rc_of tree_abs)" != 0 ] && grep -qF "stdout differs from $TREE/test/golden/test_same_name.out" "$TMP/tree_abs.out" \
    || fail "'test <abs path>/test/<file>' did not read the golden beside that file" "$(show tree_abs)"
printf "the checkout's program\n" > "$TREE/test/golden/test_same_name.out"

# A file with `test` blocks self-asserts, so no golden pins it — in the single
# run as in the suite (one rule): a stale one beside it changes nothing.
cat > "$USER_DIR/self_test.blz" <<'EOF'
test "self-asserting"
    assertEq(2 + 2, 4)?
end
EOF
printf 'not the reporter output\n' > "$USER_DIR/golden/self_test.out"
run_in "$USER_DIR" self test self_test.blz
[ "$(rc_of self)" = 0 ] || fail "'test <file>' pinned a self-asserting file's report with a golden" "$(show self)"

# ── 2. the suite: no in-module tests is a tree like any other ────────────────
SUMMARY="Native tests: 1 passed"
run_in "$TMP" no_src test
[ "$(rc_of no_src)" = 0 ] && grep -qF "$SUMMARY" "$TMP/no_src.out" \
    || fail "'test' on a checkout without src/ stopped without its summary" "$(show no_src)"

mkdir -p "$TREE/src"
printf 'fn helper() -> i64\n    return 1\nend\n' > "$TREE/src/helper.blz"
run_in "$TMP" no_module_tests test
[ "$(rc_of no_module_tests)" = 0 ] && grep -qF "$SUMMARY" "$TMP/no_module_tests.out" \
    || fail "'test' on a checkout whose src/ and std/ hold no test block stopped without its summary" "$(show no_module_tests)"

# The in-module half still runs when there is something to find.
cat > "$TREE/src/helper_test.blz" <<'EOF'
test "an in-module test is discovered"
    assertEq(1 + 1, 2)?
end
EOF
run_in "$TMP" module_test test
[ "$(rc_of module_test)" = 0 ] && grep -qF "pass helper_test.blz" "$TMP/module_test.out" \
    && grep -qF "Native tests: 2 passed" "$TMP/module_test.out" \
    || fail "'test' did not run the in-module test in src/" "$(show module_test)"
rm -f "$TREE/src/helper_test.blz"

# ── 3. BLITZ_RED_FILE: the tests that fail, for the check that runs the suite ─
printf 'test "red"\n    assertEq(1 + 1, 3)?\nend\n' > "$TREE/test/test_red.blz"
printf 'fn main()\n    println(no_such_name)\nend\n' > "$TREE/test/test_red_too.blz"
echo "phase rebuild" > "$TMP/red"
BLITZ_REBUILD_CHECKPOINT=1 BLITZ_RED_FILE="$TMP/red" run_in "$TMP" red test
[ "$(rc_of red)" != 0 ] && [ "$(cat "$TMP/red")" = $'phase rebuild\ntest test_red.blz\ntest test_red_too.blz' ] \
    || fail "BLITZ_RED_FILE does not hold the native tests that failed" "$(cat "$TMP/red"; show red)"
rm "$TREE/test/test_red.blz" "$TREE/test/test_red_too.blz"
# An api test, whose own runs of a check or a suite write nothing there.
printf '#!/usr/bin/env bash\n[ -z "${BLITZ_RED_FILE:-}" ] || echo "inherited" >> "$BLITZ_RED_FILE"\nexit 1\n' > "$TREE/test/api_test_red.sh"
echo "phase rebuild" > "$TMP/red"
BLITZ_REBUILD_CHECKPOINT=1 BLITZ_RED_FILE="$TMP/red" run_in "$TMP" red_api test
[ "$(rc_of red_api)" != 0 ] && [ "$(cat "$TMP/red")" = $'phase rebuild\ntest api_test_red.sh' ] \
    || fail "BLITZ_RED_FILE does not hold the api test that failed, and it alone" "$(cat "$TMP/red"; show red_api)"
# A suite that no check runs says nothing: a later phase may run one that is meant to fail.
echo "phase ablation" > "$TMP/red"
BLITZ_RED_FILE="$TMP/red" run_in "$TMP" red_other test
[ "$(rc_of red_other)" != 0 ] && [ "$(cat "$TMP/red")" = "phase ablation" ] || fail "a suite outside a check's rebuild wrote to BLITZ_RED_FILE" "$(cat "$TMP/red")"
rm "$TREE/test/api_test_red.sh"

# A tree the search cannot read is not a tree with no tests: it fails, and says
# why. (root reads a mode-000 directory anyway, so there is nothing to show.)
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$TREE/src/locked"
    chmod 000 "$TREE/src/locked"
    run_in "$TMP" unreadable test
    chmod 755 "$TREE/src/locked"
    [ "$(rc_of unreadable)" != 0 ] || fail "'test' passed although it could not search src/ for in-module tests" "$(show unreadable)"
    grep -qF "locked" "$TMP/unreadable.err" && grep -qF "in-module tests" "$TMP/unreadable.err" \
        || fail "'test' failed on an unreadable src/ without saying why" "$(show unreadable)"
fi

echo "ok: test <file> reads the golden beside the file; the suite reports a tree with no in-module tests, and names those that fail to the check that runs it"
