#!/usr/bin/env bash
# A command line the compiler cannot apply in full is rejected before anything
# is compiled, written or run — and the driver never links or runs C that the
# current invocation did not produce.
#
# The defect this pins (2026-09-29): `blz run B.blz --trace=machine` (a typo for
# `machines`) ran the PREVIOUSLY compiled program and exited 0. Two layers:
#   (a) blitzc took any argument that matched no flag as the output path, so the
#       C for B was written to a file named `--trace=machine`;
#   (b) blitz.sh then linked build/user_output.c, which this invocation never
#       wrote — the program an earlier `blz run A.blz` had left there.
# Each layer is tested on its own: (a) against the real compiler, and (b)
# against a stub compiler that exits 0 without writing, which is the one input
# (b) exists for and which (a) can no longer produce.
#
# Also pinned: `trace <mode>` in source reads the same mode table as the flag.
# The declaration used to accept only `machine`/`arena` and drop every other
# word in silence — including the documented `trace machines`.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_cli_args.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

cat > cli_args_a.blz <<'EOF'
fn main()
    println("I am program A")
end
EOF
cat > cli_args_b.blz <<'EOF'
fn main()
    println("I am program B")
end
EOF

# ── (a) the compiler: every argument is applied or reported ──────────────────
# expect_usage <code> <needle> <args...>: exits non-zero, names <code> and
# <needle> on stderr, and writes nothing — not the output path, and not a file
# named after the argument it failed to recognize.
expect_usage() {
    local code="$1" needle="$2"; shift 2
    rm -f out.c ./-* 2>/dev/null
    local err rc=0
    err="$("$BLITZC" "$@" 2>&1 >/dev/null)" || rc=$?
    [ "$rc" -ne 0 ] || fail "blitzc $* exited 0; expected $code" "$err"
    grep -qF "$code" <<< "$err" || fail "blitzc $*: expected $code" "$err"
    grep -qF -- "$needle" <<< "$err" || fail "blitzc $*: expected '$needle' in the message" "$err"
    [ ! -e out.c ] || fail "blitzc $*: wrote out.c although the command line was rejected"
    [ -z "$(ls -A | grep '^-')" ] || fail "blitzc $*: created a file named after an argument: $(ls -A | grep '^-')"
}

MODES="machines, contracts, arenas, concurrency, all"
expect_usage E_TRACE_MODE "'machine' is not a trace mode. The modes are: $MODES" run cli_args_b.blz out.c --trace=machine
expect_usage E_TRACE_MODE "write --trace=machines --trace=contracts" run cli_args_b.blz out.c --trace=machines,contracts
expect_usage E_TRACE_MODE "'machine' is not a trace mode" run cli_args_b.blz out.c --trace=machine,contracts
expect_usage E_TRACE_MODE "no trace mode given" run cli_args_b.blz out.c --trace=
expect_usage E_UNKNOWN_FLAG "'--bogus' is not a blitzc flag" run cli_args_b.blz out.c --bogus
expect_usage E_UNKNOWN_FLAG "--trace=<mode>" run cli_args_b.blz out.c --trace
expect_usage E_UNKNOWN_FLAG "'-O3' is not a blitzc flag" run cli_args_b.blz out.c -O3
expect_usage E_FLAG_VALUE "--verify-limit=<n> takes a positive integer, not '5O'" run cli_args_b.blz out.c --verify-limit=5O
expect_usage E_FLAG_VALUE "not '0'" run cli_args_b.blz out.c --verify-limit=0
expect_usage E_FLAG_VALUE "takes an integer, not 'soon'" run cli_args_b.blz out.c --task-grace-ms=soon
expect_usage E_UNKNOWN_FLAG "'--cancel-policy=abort' is not a blitzc flag" run cli_args_b.blz out.c --cancel-policy=abort
expect_usage E_FLAG_VALUE "--arena-mb=<n> takes a positive integer" run cli_args_b.blz out.c --arena-mb=-4
expect_usage E_EXTRA_ARG "unexpected argument 'extra'" run cli_args_b.blz out.c extra
expect_usage E_EXTRA_ARG "unexpected argument 'extra'" verify cli_args_b.blz extra
expect_usage E_EXTRA_ARG "reads its requests from stdin" api cli_args_b.blz

# A usage error under --json is one JSON document carrying the code, whichever
# side of the bad argument --json was written on.
for order in "--json --bogus" "--bogus --json"; do
    # shellcheck disable=SC2086
    J="$("$BLITZC" run cli_args_b.blz out.c $order 2>/dev/null)" && fail "--json usage error exited 0"
    printf '%s' "$J" | jq -e '.success == false and .tool == "blitz" and .error.type == "UsageError" and .error.code == "E_UNKNOWN_FLAG"' >/dev/null \
        || fail "--json usage error has the wrong shape ($order)" "$J"
done

# Every command that reads its own argv reads it through the same flag table
# (src/cli_flags.blz): an argument it does not take is refused, never dropped.
# Each command reports on its own channel (stdout JSON for graph/cert/fleet,
# stderr for the rest), so both are read. Each row is one command; a new
# command dispatched before main's argument loop gets a row here.
expect_refused() {  # expect_refused <code> <needle> <blitzc args...>
    local code="$1" needle="$2"; shift 2
    local out rc=0
    out="$("$BLITZC" "$@" 2>&1)" || rc=$?
    [ "$rc" -ne 0 ] || fail "blitzc $* exited 0; expected $code" "$out"
    grep -qF "$code" <<< "$out" || fail "blitzc $*: expected $code" "$out"
    grep -qF -- "$needle" <<< "$out" || fail "blitzc $*: expected '$needle' in the message" "$out"
}
B=cli_args_b.blz
for cmd in "graph query $B grant main" "graph query $B callers main" "graph dump $B" "graph patch $B" \
           "graph surface $B" "cert $B" "cert diff a.json b.json" "spec status $B" "mutate $B" \
           "fleet m.json" "version" "--version" "gcc-report" "extern-question" "extern-answers" "api" "doc $B"; do
    # shellcheck disable=SC2086
    expect_refused E_UNKNOWN_FLAG "'--bogus' is not a" $cmd --bogus
done
for cmd in "graph query $B grant main" "graph dump $B" "graph patch $B" "cert diff a.json b.json" \
           "spec status $B" "mutate $B" "fleet m.json" "version" "gcc-report g.log" "extern-question g.c" "extern-answers g.c 0" "pkg sha256 $B"; do
    # shellcheck disable=SC2086
    expect_refused E_EXTRA_ARG "unexpected argument 'extra'" $cmd extra
done
# EVIDENCE(arch-entry): each subcommand is dispatched: a word that is none is taken for the name of a file.
for cmd in run api verify testgen doc graph cert mutate spec version fleet pkg gcc-report extern-question extern-answers mutant nosuch; do
    out=$("$BLITZC" $cmd nofile.blz < /dev/null 2>&1) || true
    if [ $cmd = nosuch ]; then
        grep -qF "cannot read input 'nosuch'" <<< "$out" || fail "a word that is no command isn't taken for a file" "$out"
    elif grep -qF "cannot read input '$cmd'" <<< "$out"; then
        fail "blitzc $cmd is not a command" "$out"
    fi
done
# The list a refusal names is the command's own, read off the same table.
expect_refused E_UNKNOWN_FLAG "The flags are: --target=<triple>" graph query $B grant main --bogus
expect_refused E_UNKNOWN_FLAG "which takes no flags" graph dump $B --bogus
expect_refused E_UNKNOWN_FLAG "The flags are: --mutation" cert $B --bogus
# A flag's value is judged as the compiling commands judge it.
expect_refused E_FLAG_VALUE "--target=<triple> takes one of" graph query $B grant main --target=wasm32
expect_refused E_FLAG_VALUE "--verify-limit=<n> takes a positive integer, not '5O'" graph patch $B --verify-limit=5O --op x
expect_refused E_FLAG_VALUE "--op <opspec> takes a value" graph patch $B --op
expect_refused E_FLAG_VALUE "--timeout=<s> takes a positive integer" mutate $B --timeout=0
# `--name=<v>` is not a second spelling of a `--name <v>` flag.
expect_refused E_UNKNOWN_FLAG "'--decl=main'" mutate $B --decl=main
# A `--json` after the bad argument still selects the JSON refusal.
J="$("$BLITZC" spec status $B --bogus --json 2>/dev/null)" && fail "spec --bogus --json exited 0"
jq -e '.error.code == "E_UNKNOWN_FLAG"' <<< "$J" >/dev/null || fail "spec --bogus --json: no coded JSON refusal" "$J"

# Every accepted form is still accepted: one mode per flag, repeated, and `all`.
"$BLITZC" run cli_args_b.blz out.c --trace=machines --trace=contracts --trace=all --task-grace-ms=100 --json >/dev/null 2>&1 \
    || fail "valid flags were rejected"
[ -s out.c ] || fail "valid flags compiled but out.c is missing"

# ── the source declaration reads the same table ──────────────────────────────
cat > traced.blz <<'EOF'
trace machines

machine Door
    state Closed
    state Open terminal
    on open: Closed -> Open
end

fn main()
    mut d = Door { state: Door.Closed }
    d.open()?
    println("opened")
end
EOF
"$BLITZC" run traced.blz traced.c 2>/dev/null || fail "'trace machines' was rejected"
gcc $BLZ_CSEM -I "$REPO/lib" traced.c -o traced.bin -O0 -lm -w || fail "gcc rejected the traced program"
TRACE_ERR="$(./traced.bin 2>&1 >/dev/null)"
grep -qF '"trace":"transition","machine":"Door","event":"open"' <<< "$TRACE_ERR" \
    || fail "'trace machines' compiled but traced nothing — the documented spelling is dropped again" "$TRACE_ERR"

sed 's/^trace machines$/trace machine/' traced.blz > traced_bad.blz
ERR="$("$BLITZC" run traced_bad.blz traced_bad.c 2>&1)" && fail "'trace machine' compiled; expected E_TRACE_MODE"
grep -qF "E_TRACE_MODE: 'machine' is not a trace mode. The modes are: $MODES" <<< "$ERR" \
    || fail "'trace machine' did not report E_TRACE_MODE with the mode list" "$ERR"

# The modes the reference documents are the modes the compiler accepts: the
# list is read off the compiler's own diagnostic, not typed a second time here.
LISTED="$("$BLITZC" run cli_args_b.blz out.c --trace=x 2>&1 | sed -n 's/.*The modes are: //p')"
[ "$LISTED" = "$MODES" ] || fail "the compiler's mode list changed — update MODES and docs/ai/CLI.md" "$LISTED"
grep -qF "$MODES" "$REPO/docs/ai/CLI.md" \
    || fail "docs/ai/CLI.md does not list the trace modes as the compiler does ($MODES)"
# …and every usage line that documents the flag names every one of them.
for f in "$REPO/CLAUDE.md" "$REPO/bin/blz"; do
    LINES="$(grep -F -- '--trace=<mode>' "$f")"
    [ -n "$LINES" ] || fail "$f no longer documents --trace=<mode>"
    for m in ${MODES//,/}; do
        grep -qw -- "$m" <<< "$LINES" || fail "$f documents --trace=<mode> without the mode '$m'" "$LINES"
    done
done

# ── (b) the driver: a misspelled flag cannot run the previous program ────────
# The driver writes its C and its binary under its own build/, so it runs from a
# private copy of itself (a build/ of its own, the checkout's compiler, lib and
# std linked in): two concurrent runs of this test, or of this and a suite, would
# otherwise share build/user_output.c and build/cli_args_*.
DRV="$TMP/driver"
mkdir -p "$DRV/tools" "$DRV/build"
cp "$REPO/blitz.sh" "$DRV/"
cp "$REPO/tools/cflags.sh" "$REPO/tools/blz_emit.sh" "$REPO/tools/stop_chain.sh" "$REPO/tools/blzc.sh" "$REPO/tools/pch.sh" "$DRV/tools/"
cp -r "$REPO/tools/run" "$DRV/tools/"
ln -s "$REPO/lib" "$DRV/lib"
ln -s "$REPO/std" "$DRV/std"
ln -s "$BLITZC" "$DRV/build/blitzc"
[ ! -x "$REPO/build/blz_run" ] || ln -s "$REPO/build/blz_run" "$DRV/build/blz_run"
export BLITZ_HOME="$DRV"
"$DRV/blitz.sh" run cli_args_a.blz >/dev/null 2>&1 || fail "blz run cli_args_a.blz failed"
OUT="$("$DRV/blitz.sh" run cli_args_b.blz --trace=machine 2>&1)" && fail "blz run with --trace=machine exited 0" "$OUT"
grep -qF "program A" <<< "$OUT" && fail "blz run cli_args_b.blz ran program A — the stale C was linked" "$OUT"
grep -qF "E_TRACE_MODE" <<< "$OUT" || fail "blz run --trace=machine did not report E_TRACE_MODE" "$OUT"
[ ! -e ./--trace=machine ] || fail "blz run wrote a file named --trace=machine"

# A stub compiler that exits 0 and writes nothing, under a copy of the driver.
# Whatever the reason a compiler might do that, the driver must not link the C
# an earlier run left at the path it asked for.
STUB="$TMP/stubrepo"
mkdir -p "$STUB/tools" "$STUB/build/test_c"
cp "$REPO/blitz.sh" "$STUB/"
cp "$REPO/tools/cflags.sh" "$REPO/tools/blz_emit.sh" "$REPO/tools/stop_chain.sh" "$REPO/tools/blzc.sh" "$STUB/tools/"
ln -s "$REPO/lib" "$STUB/lib"
ln -s "$REPO/std" "$STUB/std"
[ ! -x "$REPO/build/blz_run" ] || ln -s "$REPO/build/blz_run" "$STUB/build/blz_run"
printf '#!/bin/sh\nexit 0\n' > "$STUB/build/blitzc"
chmod +x "$STUB/build/blitzc"
STALE='#include <stdio.h>
int main(void) { puts("STALE PROGRAM"); return 0; }'
printf '%s\n' "$STALE" > "$STUB/build/user_output.c"
printf '%s\n' "$STALE" > "$STUB/build/test_c/cli_args_b.single.c"

OUT="$(BLITZ_HOME="$STUB" "$STUB/blitz.sh" run cli_args_b.blz 2>&1)" && fail "stub: blz run exited 0" "$OUT"
grep -qF "STALE PROGRAM" <<< "$OUT" && fail "stub: blz run linked C the compiler never wrote" "$OUT"
grep -qF "wrote no C" <<< "$OUT" || fail "stub: blz run did not say the compiler wrote nothing" "$OUT"
# With --json that is a document, from build/blz_run and from the script alike.
OUT="$(BLITZ_HOME="$STUB" "$STUB/blitz.sh" run cli_args_b.blz --json 2>/dev/null)" && fail "stub: blz run --json exited 0" "$OUT"
python3 -c 'import json, sys; assert "wrote no C" in json.loads(sys.argv[1])["error"]' "$OUT" || fail "stub: blz run --json gave no document saying that the compiler wrote nothing" "$OUT"
OUT="$(BLITZ_HOME="$STUB" "$STUB/blitz.sh" run cli_args_b.blz --json --target=wasm32-wasi 2>/dev/null)" && fail "stub: blz run --target --json exited 0" "$OUT"
python3 -c 'import json, sys; json.loads(sys.argv[1])' "$OUT" || fail "stub: blz run --target --json gave no document" "$OUT"

OUT="$(BLITZ_HOME="$STUB" "$STUB/blitz.sh" test cli_args_b.blz 2>&1)" && fail "stub: blz test exited 0" "$OUT"
grep -qF "STALE PROGRAM" <<< "$OUT" && fail "stub: blz test linked C the compiler never wrote" "$OUT"

# The launcher's own command line: a `-` argument reaches the compiler (a
# single-dash one used to be taken as a file name and dropped), and an argument
# the command has no use for is reported. Run against the stub, so a regression
# cannot start a real suite or rebuild from inside the suite.
stub_usage() {  # stub_usage <code> <needle> <blz args...>
    local code="$1" needle="$2"; shift 2
    local out rc=0
    out="$(BLITZ_HOME="$STUB" "$STUB/blitz.sh" "$@" 2>&1)" || rc=$?
    [ "$rc" -ne 0 ] || fail "blz $* exited 0; expected $code" "$out"
    grep -qF "$code" <<< "$out" || fail "blz $*: expected $code" "$out"
    grep -qF -- "$needle" <<< "$out" || fail "blz $*: expected '$needle'" "$out"
}
stub_usage E_EXTRA_ARG "unexpected argument 'cli_args_a.blz'" run cli_args_b.blz cli_args_a.blz
stub_usage E_EXTRA_ARG "unexpected argument 'x.c'" verify cli_args_b.blz x.c
stub_usage E_EXTRA_ARG "takes no file" lint-stdlib cli_args_b.blz
stub_usage E_UNKNOWN_FLAG "'--trace=machines'" test --trace=machines
OUT="$("$DRV/blitz.sh" run cli_args_b.blz -O3 2>&1)" && fail "blz run -O3 exited 0" "$OUT"
grep -qF "E_UNKNOWN_FLAG: '-O3'" <<< "$OUT" || fail "blz run -O3 did not reach the compiler's E_UNKNOWN_FLAG" "$OUT"

# A compiler that fails leaves the previous file in place (it is what `recover`
# relinks from, for build/output.c) and the driver still stops before gcc.
printf '#!/bin/sh\nexit 3\n' > "$STUB/build/blitzc"
RC=0; OUT="$(BLITZ_HOME="$STUB" "$STUB/blitz.sh" run cli_args_b.blz 2>&1)" || RC=$?
[ "$RC" -eq 3 ] || fail "stub: a failing compiler's status was not passed through (got $RC)" "$OUT"
grep -qF "STALE PROGRAM" "$STUB/build/user_output.c" || fail "stub: a failed compile removed the previous C"

echo "PASS: api_test_cli_args"
