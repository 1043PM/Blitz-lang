#!/usr/bin/env bash
# Programs whose subject is `fn main` itself: its return type, its effect row,
# its ambient arena, its `?` lowering, the names the compiler declares in its
# scope, and what `println` writes to the process's streams.
#
# A `test` block cannot hold them: the test harness writes its own `main`, a
# test file may not define one (the main-collision guard), and a test body is a
# `Result<void>` function, so `main`'s `?`, its exit status and its C scope are
# not what a block runs in. The subject is the whole process, so each program is
# compiled, linked and run here, and the check is its exit status and its
# stdout. (A positive test with no expectation at all is the defect that
# tools/lint_test_framework.sh refuses in test/test_*.blz.)
#
# The programs live in test/main_programs/ and are named below, once each; the
# runner's orphan check (blitz.sh lint-docs) fails a file here that this file
# does not name.
#
# Receives the compiler binary as $1 (same harness contract as the other
# api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && [ ! -f "$BLITZC" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_main_programs.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

# check <main_programs/NAME.blz> <expected stdout> <expected stderr>
# Builds test/<path> exactly as `blz run` does and requires exit status 0, the
# stdout and the stderr given. A program that checks itself exits non-zero on a
# failed check, so its status is part of the verdict. The path is written whole
# at each call so the orphan check (blitz.sh lint-docs) finds the file named.
check() {
    local path="$1" want_out="$2" want_err="$3" rc=0 got_out got_err prog
    prog="$(basename "$path" .blz)"
    local src="$REPO/test/$path"
    # (TMPDIR is private to this run, so the program's scratch files are too.)
    "$BLITZC" run "$src" "$TMP/$prog.c" > "$TMP/$prog.compile" 2>&1 \
        || fail "$prog: compile failed: $(tail -n 5 "$TMP/$prog.compile")"
    gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/$prog.c" -o "$TMP/$prog.exe" -O0 -lm -lpthread -w \
        || fail "$prog: gcc failed on the emitted C"
    got_out=$(TMPDIR="$TMP" "$TMP/$prog.exe" 2> "$TMP/$prog.err") || rc=$?
    got_err=$(cat "$TMP/$prog.err")
    [ "$rc" = 0 ] || fail "$prog: exited $rc (stdout: [$got_out] stderr: [$got_err])"
    [ "$got_out" = "$want_out" ] || fail "$prog: stdout differs. want: [$want_out] got: [$got_out]"
    [ "$got_err" = "$want_err" ] || fail "$prog: stderr differs. want: [$want_err] got: [$got_err]"
}

# `main` -> i64 is an exit code: 0 here, after printing the value it computed.
check "main_programs/main_return_ok.blz" "42" ""

# `?` in main, success path: the unwrap yields the value and no defer fires at
# the `?` site; at main's end the defers fire in LIFO order and the last one to
# run fails the process unless the count is what that order produces.
check "main_programs/main_q_defer.blz" "42" ""

# main's ambient arena: written `ambient`, an f-string, `alloc T {}`, an `allocs`
# call, a closure literal and a spawned task all use the arena the start of the
# program made; its exit code is read before the arena's destroy, which runs
# after the program's own defers.
check "main_programs/main_ambient.blz" "n.v = 7, hi bob, 2 items
closure 5
3
0
1
2
7" ""

# A row on `main` naming every effect it reaches is accepted, and it runs.
check "main_programs/main_row_checked_ok.blz" "absent
ran" ""

# `allow` granting the `net` that `main` reaches: compiles and runs.
check "main_programs/allow_entry_main_ok.blz" "closed" ""

# Names the compiler once declared in main's C scope (argc, argv, `_c`, `_res`,
# a spawn wrapper's `raw`) are the author's own; the program exits 1 itself, and
# says so on stderr, when one of them was captured.
check "main_programs/compiler_names_ok.blz" "40" ""

# A bool-valued EXPRESSION prints as a bool. C types `==`, `<`, `&&` and `!` as
# `int`, and `println` dispatches on the C type, so `println(x == 3)` printed
# `1` while printing the same value through a `bool` binding printed `true`.
# Stdout carries the six lines; the `eprintln` of one lands on stderr.
check "main_programs/print_bool_expr.blz" "true
false
false
true
false
true" "true"

# A program with no `fn main` and no `test` block has no entry point to link:
# the compiler refuses it with E_NO_MAIN, naming the source, where it used to
# reach the linker as `undefined reference to main`. A `rejects` block cannot
# state this (its unit is judged without an entry point by design), so the
# refusal of the whole process is checked here.
refused() {
    local path="$1" want="$2" out
    if out=$("$BLITZC" run "$REPO/test/$path" "$TMP/refused.c" 2>&1); then
        fail "$path: compiled, but it has no entry point"
    fi
    grep -qF "$want" <<< "$out" || fail "$path: refused, but not with [$want]: $out"
}
refused "main_programs/no_entry_point_bad.blz" "E_NO_MAIN: this program has no entry point"

echo "ok: main's return, row, ambient arena, ? lowering, compiler names and bool printing hold as processes, and a program with no entry point is refused"

# An arena that is there where the process ends: its memory goes with the process. `exit(0)` runs neither the `defer` nor the cleanup
# of the last one.
check "main_programs/main_ends_with_an_arena_ok.blz" "ab
4
5
6
cd" ""

# A `File` that a `?` of main leaves open: the process closes it.
check "main_programs/main_ends_with_an_open_file_ok.blz" "kept" ""
