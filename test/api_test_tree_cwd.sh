#!/usr/bin/env bash
# A command whose subject is this checkout reads THIS checkout, whatever
# directory it is run from; a command whose subject is the caller's file reads
# the caller's directory.
#
# The defect this pins (2026-09-29): the compiler resolves an import against the
# importing file's directory, then the WORKING directory, then $BLITZ_HOME, and
# took the prelude from the working directory's std/ first. `rebuild`
# self-compiled "$SCRIPT_DIR/src/main.blz" without entering $SCRIPT_DIR, so from
# a working directory that was another checkout (a worktree under
# .claude/worktrees/) main.blz's `import "src/lexer.blz"` took THAT checkout's
# module: 60 E_PRIVATE where the two trees' private names differed, a mixed
# compiler with no diagnostic wherever they did not. The suite run of `test` had
# the same exposure through every test file's `import "std/..."` and the prelude.
#
# The fixture: TREE, a copy of this checkout, is driven from DECOY, a directory
# laid out as another checkout whose src/ and std/ still COMPILE but differ —
#   std/  a constant planted in both (1 in TREE, 2 in DECOY), in a prelude module
#         and in an imported one, so reading DECOY's is a wrong value at run
#         time, not a compile error. std/ is the compiler's, from any directory,
#         so TREE's is read for the caller's file too.
#   src/  DECOY's Blitz_version() reports a different string, so a self-compile
#         that read it emits different C from the reference TREE emits alone.
# TREE's lib/*.h are replaced before the self-compiling commands run by an
# #include of a file that does not exist: the link at -O2 is a minute of gcc and
# proves nothing here, so reaching it — and stopping at once, which #error would
# not do — is the evidence that the self-compile before it passed.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_tree_cwd.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

# The fixture is no git work tree, and must not find one above it: `rebuild`
# moves the blitz-checkpoint tag of whatever repository it is in.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export GIT_CEILING_DIRECTORIES="$TMP"
unset BLITZ_HOME
TREE="$TMP/tree"
DECOY="$TMP/other/decoy"   # one level deeper than TREE: see the `check` step

# ── Every command blitz.sh accepts is classified ─────────────────────────────
# The rule has to reach the NEXT command too, so the list of commands is read
# off blitz.sh (tools/blitz_commands.sh — the scan `blz help` is held to as
# well), and one this table does not name fails here until its author
# decides which kind it is. TREE: its subject is the checkout (it takes no file),
# so it runs in $SCRIPT_DIR with BLITZ_HOME pointing there. CALLER: it takes the
# caller's paths or project, so it keeps the caller's directory. NEITHER: it reads
# nothing by a relative path and nothing of BLITZ_HOME, so there is no tree to mistake.
# EVIDENCE(readme-no-tooling): these are all the commands blitz.sh accepts, and none formats or serves an editor
TREE_CMDS="rebuild check recover test lint-docs lint-preamble lint-stdlib rosetta regen"
CALLER_CMDS="run verify testgen doc graph spec cert mutate api fleet install add remove registry-add keygen publish pkg version --version"
NEITHER_CMDS="units-runtime"
WORDS="$("$REPO/tools/blitz_commands.sh" "$REPO/blitz.sh")" || fail "tools/blitz_commands.sh could not read blitz.sh's dispatch"
for w in $WORDS; do
    case " $TREE_CMDS $CALLER_CMDS $NEITHER_CMDS " in
        *" $w "*) ;;
        *) fail "blitz.sh accepts '$w', which this test does not classify: add it to TREE_CMDS if its subject is the checkout (and to IS_TREE_CMD in blitz.sh), else to CALLER_CMDS" ;;
    esac
done
for w in $TREE_CMDS $CALLER_CMDS $NEITHER_CMDS; do
    grep -qxF -- "$w" <<< "$WORDS" || fail "'$w' is classified here but blitz.sh no longer accepts it (or the scan above stopped reading its dispatch)"
done

# ── The fixture ──────────────────────────────────────────────────────────────
mkdir -p "$TREE/build" "$TREE/test" "$TREE/src" "$TREE/tools" "$DECOY/app"
cp "$REPO/blitz.sh" "$TREE/"
cp "$REPO/tools/cflags.sh" "$REPO/tools/blz_emit.sh" "$REPO/tools/stop_chain.sh" "$REPO/tools/build_id.sh" "$REPO/tools/blzc.sh" "$REPO/tools/units.sh" "$TREE/tools/"
cp "$REPO/tools/check_order.py" "$REPO/tools/check_order.tsv" "$REPO/tools/unchecked.sh" "$TREE/tools/"
cp -r "$REPO/lib" "$REPO/std" "$TREE/"
cp "$BLITZC" "$TREE/build/blitzc"
[ ! -x "$REPO/build/blz_run" ] || cp "$REPO/build/blz_run" "$TREE/build/blz_run"
mkdir -p "$TREE/tools/run"
cp "$REPO"/tools/run/*.sh "$TREE/tools/run/"
cp -r "$REPO/std" "$REPO/src" "$DECOY/"
cp "$REPO/blitz.sh" "$DECOY/"

printf '\npub const TREE_PROBE_PRELUDE: i64 = 1\n' >> "$TREE/std/io.blz"
printf '\npub const TREE_PROBE_IMPORT: i64 = 1\n'  >> "$TREE/std/math.blz"
printf '\npub const TREE_PROBE_PRELUDE: i64 = 2\n' >> "$DECOY/std/io.blz"
printf '\npub const TREE_PROBE_IMPORT: i64 = 2\n'  >> "$DECOY/std/math.blz"
sed -i -E '/^(pub )?fn Blitz_version\(/,/^end/ s/return "([^"]*)"/return "\1-decoy"/' "$DECOY/src/pkg.blz"
grep -q -- '-decoy"' "$DECOY/src/pkg.blz" || fail "fixture: could not plant the decoy version in src/pkg.blz — the src/ half of this test would be vacuous"

# One probe per way the suite finds a test: test/test_*.blz by name, and a
# module's own <dir>/*_test.blz by its `test` block. Both compile the same way,
# so both carry the exposure.
for probe in "$TREE/test/test_tree_probe.blz" "$TREE/src/tree_probe_test.blz"; do
    cat > "$probe" <<'EOF'
import "std/math.blz"

// Planted by test/api_test_tree_cwd.sh: 1 in the tree under test, 2 in the decoy.
test "the suite compiles against its own checkout's std/"
    assertEq(TREE_PROBE_PRELUDE, 1)?
    assertEq(TREE_PROBE_IMPORT, 1)?
end
EOF
done
# planted/ is no library's: a file of that name in each, found from the working directory.
mkdir "$TREE/planted" "$DECOY/planted"
printf 'pub const PLANTED: i64 = 1\n' > "$TREE/planted/probe.blz"
printf 'pub const PLANTED: i64 = 2\n' > "$DECOY/planted/probe.blz"
cat > "$DECOY/app/probe.blz" <<'EOF'
import "planted/probe.blz"

fn main()
    println(TREE_PROBE_PRELUDE)
    println(PLANTED)
end
EOF

# drive <name> <args...>: run TREE's blitz.sh from DECOY; stdout, stderr and the
# exit status land in $TMP/<name>.{out,err,rc}.
drive() {
    local name="$1"; shift
    local rc=0
    (cd "$DECOY" && "$TREE/blitz.sh" "$@") > "$TMP/$name.out" 2> "$TMP/$name.err" || rc=$?
    echo "$rc" > "$TMP/$name.rc"
}
show() { printf -- '--- stdout\n%s\n--- stderr\n%s\n' "$(tail -n 20 "$TMP/$1.out")" "$(tail -n 20 "$TMP/$1.err")"; }
NOTICE="operates on the checkout at $TREE"
entered() {    # entered <name> <cmd>: the command named the tree it runs in
    grep -qF "$NOTICE" "$TMP/$1.err" && grep -qF "not on $DECOY" "$TMP/$1.err" \
        || fail "'$2' run from another checkout did not say which checkout it operates on" "$(show "$1")"
}

# ── test: the suite reads TREE's std/, prelude included ──────────────────────
drive suite test
[ "$(cat "$TMP/suite.rc")" = 0 ] || fail "'test' from another checkout failed (a probe that read that checkout's std/ fails its assertEq)" "$(show suite)"
for probe in test_tree_probe.blz tree_probe_test.blz; do
    grep -qF "pass $probe" "$TMP/suite.out" || fail "'test' passed without running $probe" "$(show suite)"
done
entered suite test

# std/ is $BLITZ_HOME's. An inherited one (a shell that exports it, a `blz` from another checkout further
# up the process tree) must not lend that checkout's modules to this tree's suite.
printf 'pub const DECOY_ONLY: i64 = 2\n' > "$DECOY/std/decoy_only.blz"
cat > "$TREE/test/test_tree_home_probe.blz" <<'EOF'
import "std/decoy_only.blz"

test "a module only the other checkout has is not found"
    assertEq(DECOY_ONLY, 2)?
end
EOF
rc=0
(cd "$DECOY" && BLITZ_HOME="$DECOY" "$TREE/blitz.sh" test) > "$TMP/home.out" 2> "$TMP/home.err" || rc=$?
echo "$rc" > "$TMP/home.rc"
grep -qF "FAIL test_tree_home_probe.blz (blitzc)" "$TMP/home.out" \
    || fail "'test' with BLITZ_HOME pointing at another checkout found a module only that checkout has" "$(show home)"
rm -f "$TREE/test/test_tree_home_probe.blz"

# ── the caller's commands keep the caller's directory ────────────────────────
# app/probe.blz is a path relative to DECOY, and so is the module it imports from
# the working directory. std/ is TREE's, whose blitz.sh it is, and a line that names
# a module DECOY's std/ has too is refused.
drive run run app/probe.blz
[ "$(cat "$TMP/run.rc")" = 0 ] || fail "'run app/probe.blz' from the caller's directory failed" "$(show run)"
[ "$(cat "$TMP/run.out")" = "$(printf '1\n2')" ] \
    || fail "'run' did not take the prelude from its own tree and the caller's CWD-relative import from the caller's directory" "$(show run)"
drive verify verify app/probe.blz
[ "$(cat "$TMP/verify.rc")" = 0 ] || fail "'verify app/probe.blz' from the caller's directory failed" "$(show verify)"
printf 'import "std/math.blz"\n\nfn main()\n    println(TREE_PROBE_IMPORT)\nend\n' > "$DECOY/app/two.blz"
drive two run app/two.blz
[ "$(cat "$TMP/two.rc")" != 0 ] && grep -qh "two.blz:1: E_IMPORT_TWO_FILES" "$TMP/two.err" "$TMP/two.out" \
    || fail "a line that names a module of the library and a file of the program was given one of the two in silence" "$(show two)"
for c in run verify; do
    ! grep -qF "operates on the checkout" "$TMP/$c.err" || fail "'$c' takes the caller's file, yet reported entering the checkout" "$(show "$c")"
done

# ── rebuild / recover / check: the self-compile reads TREE's src/ ────────────
cp -r "$REPO/src/." "$TREE/src/"
(cd "$TREE" && BLITZ_HOME="$TREE" "$REPO/tools/blzc.sh" "$BLITZC" run "$TREE/src/main.blz" "$TMP/reference.c") > "$TMP/reference.log" 2>&1 \
    || fail "fixture: the compiler cannot self-compile the copied tree from inside it" "$(tail -n 20 "$TMP/reference.log")"
LINK_STOP="api_test_tree_cwd_link_step_reached.h"
for h in "$TREE"/lib/*.h; do printf '#include "%s"\n' "$LINK_STOP" > "$h"; done

# reached_link <name> <cmd>: the self-compile passed and emitted exactly what
# TREE emits alone, and the command stopped at the fixture's missing header.
reached_link() {
    grep -qF "$LINK_STOP" "$TMP/$1.err" \
        || fail "'$2' from another checkout did not get past its self-compile" "$(show "$1")"
    cmp -s "$TREE/build/output.c" "$TMP/reference.c" \
        || fail "'$2' from another checkout emitted a compiler that differs from the tree's own self-compile"
    ! grep -qF -- '-decoy"' "$TREE/build/output.c" || fail "'$2' compiled the other checkout's src/pkg.blz"
}

(unset BLITZ_UNITS; export BLITZ_UNIT_CACHE="$TMP/units"; drive rebuild rebuild)
reached_link rebuild rebuild
entered rebuild rebuild
# Beside its link `rebuild` compiles the runtime of a build from units, by TREE's lib/
# too: here it cannot, which it says once, and the link's verdict is still its own.
if [ "$(uname -s)" = Linux ] && command -v clang > /dev/null 2>&1; then
    [ "$(grep -c 'the runtime was not compiled ahead' "$TMP/rebuild.err")" = 1 ] \
        || fail "'rebuild' did not ask for the runtime of a build from units, or did not say once that it has none" "$(show rebuild)"
    grep -qF "GCC linking failed" "$TMP/rebuild.out" || fail "the runtime of a build from units ended 'rebuild' before its link's verdict" "$(show rebuild)"
fi

rm -f "$TREE/build/output.c"
cp "$BLITZC" "$TREE/build/blitzc.checkpoint"
drive recover recover
grep -qF "Checkpoint binary restored" "$TMP/recover.out" \
    || fail "'recover' from another checkout found its checkpoint binary unable to self-compile" "$(show recover)"
reached_link recover recover
entered recover recover

# `check` re-execs blitz.sh once per phase after it has entered TREE, so invoke
# it by a path relative to the caller — ../../tree/blitz.sh, which from inside
# TREE names a file outside the fixture: the re-exec has to know where the
# script really is. Its first phase is lint-docs (tools/check_order.tsv: a text
# phase runs before the rebuild), which this fixture, with no docs/, fails in its
# own body: what is asserted is that the re-exec reached that body inside TREE.
# The self-compile behind a relative path is `rebuild`'s, asserted above.
rm -f "$TREE/build/output.c"
REL_SELF="$(realpath --relative-to="$DECOY" "$TREE/blitz.sh")"
rc=0
(cd "$DECOY" && "$REL_SELF" check) > "$TMP/check.out" 2> "$TMP/check.err" || rc=$?
echo "$rc" > "$TMP/check.rc"
grep -qF "check phase: lint-docs" "$TMP/check.out" && grep -qF "Linting documentation for stale references" "$TMP/check.out" \
    || fail "'check (as $REL_SELF)' from another checkout did not re-exec its first phase in its own checkout" "$(show check)"
entered check check

# ── the rest of the tree commands enter the tree before doing anything ───────
# Their bodies need the whole repository (docs, tools/), which this fixture does
# not copy, so what is asserted is the entry itself; the four above show what
# entering buys.
for c in lint-docs lint-preamble lint-stdlib rosetta regen; do
    drive "$c" "$c"
    entered "$c" "$c"
done

echo "ok: every tree command runs in its own checkout from another one's directory; run/verify keep the caller's"
