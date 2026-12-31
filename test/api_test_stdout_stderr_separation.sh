#!/usr/bin/env bash
# `blz run`/`blz test` must put ONLY the compiled program's own output on
# stdout — every compiler diagnostic (the verifier's informational C001/C002
# notes included) goes to stderr, and so does the compiled program's own
# report of a stop it did not choose (a `?` out of main), so
# `blz run foo.blz | diff expected.txt` is reliable regardless of what the
# compiler or the runtime had to say.
#
# `blz verify <file>` is the one exception: its stdout IS that same verifier
# text, because reporting it is the whole point of the command — so this test
# also pins that the split is BY MODE, not a blanket "verifier text is always
# stderr" rule that would have broken `verify`'s own report.
#
# Needs the api_test shape: the subject is which OS stream a line landed on,
# which an in-process `test` block has no way to observe.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && [ ! -f "$BLITZC" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

# The program's own `ensure` guarantees at least one C001/C002 note fires
# during compilation (the standard library's notes are shown only when a std/
# file is the one compiled), and the program's own output is a single
# distinctive line nothing else in the pipeline would print.
cat > "$TMP/prog.blz" <<'EOF'
fn bump(n: i64) -> Result<i64>
    require n >= 0
    ensure result > n
    return Ok(n + 1)
end

fn main()
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut v: Vec<i64> = Vec.new(&arena, 4)
    v.push(bump(7) ?? 0)
    println("PROGRAM_OUTPUT_MARKER")
    eprintln("PROGRAM_STDERR_MARKER")
end
EOF

# --- Compile step (what `blz run` does before executing the binary) ---
COMPILE_STDOUT=$("$BLITZC" run "$TMP/prog.blz" "$TMP/prog.c" 2>"$TMP/compile.stderr") \
    || fail "compile failed: $(cat "$TMP/compile.stderr")"
COMPILE_STDERR="$(cat "$TMP/compile.stderr")"

grep -q "C00" <<< "$COMPILE_STDERR" \
    || fail "expected a C001/C002 verifier note on stderr during compile, got none: [$COMPILE_STDERR]"
[ -z "$COMPILE_STDOUT" ] \
    || fail "compile step wrote to stdout — expected it silent (diagnostics belong on stderr): [$COMPILE_STDOUT]"

# --- Execute the compiled binary and check BOTH streams ---
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/prog.c" -o "$TMP/prog.exe" -O0 -lm -w \
    || fail "gcc failed to build the compiled program"
RUN_STDOUT=$("$TMP/prog.exe" 2>"$TMP/run.stderr") || fail "compiled program exited non-zero"
RUN_STDERR="$(cat "$TMP/run.stderr")"

[ "$RUN_STDOUT" = "PROGRAM_OUTPUT_MARKER" ] \
    || fail "program's stdout must be EXACTLY its own println output, got: [$RUN_STDOUT]"
grep -q "PROGRAM_STDERR_MARKER" <<< "$RUN_STDERR" \
    || fail "the program's own eprintln must still reach stderr: [$RUN_STDERR]"

# --- A `?` that propagates out of main: the report is stderr, never stdout ---
# main has no caller, so a `?` there that meets an Error stops the program.
# That report used to be a printf — on STDOUT, mixed into the program's own
# output (a grader read "Fatal error propagating to main: key not found" as the
# program's answer). One lowering reaches it: an inline form that runs the
# pending defers first — main always has one, the destroy of its ambient arena.
# It is checked with and without defers of the program's own, with the message
# in an arena a defer frees and in main's ambient arena, and so is ORDER when
# both streams land on one pipe: what the program
# printed before the stop must come out ahead of the report. (stdout is fully
# buffered on a pipe, R70 D8, so it is the flush the report does first
# that keeps this true; test/api_test_stdout_buffering.sh pins the same for the
# other stops and for the buffer itself.)
cat > "$TMP/main_q.blz" <<'EOF'
enum Failure
    Boom
end

fn fail() -> Result<i64>
    return Error(Failure.Boom, "boom")
end

fn main()
    println("before")
    const n: i64 = fail()?
    println(n)
end
EOF
cat > "$TMP/main_q_defer.blz" <<'EOF'
enum Failure
    Boom
end

fn fail() -> Result<i64>
    return Error(Failure.Boom, "boom")
end

fn main()
    defer println("cleanup")
    println("before")
    const n: i64 = fail()?
    println(n)
end
EOF
# The report is printed after the defers run, so it must survive one that
# frees the arena the message was formatted in: main has no caller to hand the
# text to, and the exit report owns it until it is printed. `churn` reallocates
# a chunk of the same size and fills it, so a message left pointing into the
# freed arena would print as X's instead of "boom".
cat > "$TMP/main_q_arena.blz" <<'EOF'
enum Failure
    Boom
end

fn fail_in(a: *Arena, s: string) -> Result<i64>
    return Error(Failure.Boom, s.concat(a, "om"))
end

fn churn()
    mut j = Arena.new(256)
    defer j.destroy()
    const fill: string = "X".repeat(&j, 248)
end

fn main()
    defer churn()
    mut a = Arena.new(256)
    defer a.destroy()
    println("before")
    const n: i64 = fail_in(&a, "bo")?
    println(n)
end
EOF
# The message formatted into main's own ambient arena, which is destroyed after
# the defers and before the report is printed: the report holds the text.
cat > "$TMP/main_q_ambient.blz" <<'EOF'
enum Failure
    Boom
end

fn fail_in(a: *Arena, s: string) -> Result<i64>
    return Error(Failure.Boom, s.concat(a, "om"))
end

fn main()
    println("before")
    const n: i64 = fail_in(ambient, "bo")?
    println(n)
end
EOF
for prog in main_q main_q_defer main_q_arena main_q_ambient; do
    "$BLITZC" run "$TMP/$prog.blz" "$TMP/$prog.c" 2>"$TMP/$prog.cstderr" >/dev/null \
        || fail "$prog: compile failed: $(cat "$TMP/$prog.cstderr")"
    gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/$prog.c" -o "$TMP/$prog.exe" -O0 -lm -w \
        || fail "$prog: gcc failed"
    rc=0
    OUT=$("$TMP/$prog.exe" 2>"$TMP/$prog.stderr") || rc=$?
    [ "$rc" -eq 1 ] || fail "$prog: a \`?\` out of main must exit 1, got $rc"
    WANT="before"
    [ "$prog" = "main_q_defer" ] && WANT=$'before\ncleanup'
    [ "$OUT" = "$WANT" ] \
        || fail "$prog: stdout must be ONLY the program's own output [$WANT], got: [$OUT]"
    # EVIDENCE(errors-main-try): `?` in main: defers run, the report is on stderr, stdout holds the output
    grep -qx "Fatal error propagating to main: boom" "$TMP/$prog.stderr" \
        || fail "$prog: the report must reach stderr, got: [$(cat "$TMP/$prog.stderr")]"
    MERGED=$("$TMP/$prog.exe" 2>&1) || true
    [ "$(printf '%s\n' "$MERGED" | head -1)" = "before" ] \
        && [ "$(printf '%s\n' "$MERGED" | tail -1)" = "Fatal error propagating to main: boom" ] \
        || fail "$prog: with both streams on one pipe the report must come AFTER the output printed before it: [$MERGED]"
done

# --- A FAILING compile: every diagnostic source keeps stdout empty ---
# The successful compile above only exercises the verifier's notes. A
# diagnostic is printed by the lexer, the parser (two paths: one pinned to the
# current token, one to a declaration's line), the typechecker, the lifetime
# checker and codegen — and the lexer and line-level parser paths printed to
# STDOUT, so `blz run bad.blz | diff expected.txt` compared the diagnostic.
# One program per source; each must fail with stderr text and an empty stdout.
printf 'fn main()\n    const s: string = "abc\n    println(1)\nend\n' > "$TMP/bad_lex.blz"
printf 'machine M\n    state A\n    state B terminal\n    on go: A -> B\n    on go: A -> B\nend\nfn main()\nend\n' > "$TMP/bad_line.blz"
printf 'fn main()\n    const x: i64 = (1\nend\n' > "$TMP/bad_token.blz"
printf 'import "std/io.blz"\nfn main()\n    println(nope)\nend\n' > "$TMP/bad_semantic.blz"
printf 'fn main()\n    mut a = Arena.new(64)\nend\n' > "$TMP/bad_lifetime.blz"
printf 'import "std/io.blz"\nimport "std/string.blz"\nfn f(n: string) -> string\n    return f"x{n}"\nend\nfn main()\nend\n' > "$TMP/bad_codegen.blz"
printf 'import "std/io.blz"\nimport "std/string.blz"\nfn main()\n    mut a = Arena.new(64)\n    defer a.destroy()\n    println(f"{(\"x}")\nend\n' > "$TMP/bad_fstring_lex.blz"
for bad in bad_lex bad_line bad_token bad_semantic bad_lifetime bad_codegen bad_fstring_lex; do
    BAD_STDOUT=$(cd "$REPO" && "$BLITZC" run "$TMP/$bad.blz" "$TMP/$bad.c" 2>"$TMP/$bad.stderr") \
        && fail "$bad: expected the compile to FAIL, it succeeded"
    [ -s "$TMP/$bad.stderr" ] || fail "$bad: the diagnostic did not reach stderr"
    [ -z "$BAD_STDOUT" ] || fail "$bad: a diagnostic was written to STDOUT: [$BAD_STDOUT]"
done

# --- `blz verify` is the named exception: its report IS stdout ---
VERIFY_STDOUT=$("$BLITZC" verify "$TMP/prog.blz" 2>"$TMP/verify.stderr") \
    || fail "verify failed: $(cat "$TMP/verify.stderr")"
grep -q "C00" <<< "$VERIFY_STDOUT" \
    || fail "blz verify's own report must carry the C001/C002 notes on STDOUT: [$VERIFY_STDOUT]"

exit 0
