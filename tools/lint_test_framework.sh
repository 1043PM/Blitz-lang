#!/usr/bin/env bash
# lint_test_framework.sh — every test file is written in the test framework.
#
# A test/test_*.blz is a program the runner compiles, links and runs, and the
# only verdict it can give is "exit status 0" unless the file states what it
# expects. A `fn main` that prints a number states nothing: mutate the code under
# test and it still exits 0 (the runner's comment above "Run and KEEP stdout" has
# the measured case — 112 positive tests held no assertion, and flipping `^` to
# `&` in test_bitwise.blz stayed green). The framework is how a file states it:
# column-0 `test "name" ... end` blocks whose `assert_*` calls are values that
# fail the test.
#
# A test of a REJECTION is written in it too: `test "name" rejects "<text>"`,
# whose body is the compilation unit that must be rejected. There is no class
# of test/test_*.blz judged by its file name (`*_bad.blz`) or by a marker
# comment (`// EXPECT-DIAGNOSTIC:`) — that was a second way to state a
# verdict, held by a rule the runner and this lint had to share. A file named
# `_bad` that holds no block is a rejection stated outside the framework, and is
# reported like any other.
#
# So every test/test_*.blz carries at least one such block. Found by content,
# the same way the runner and the compiler find a test file ("a file with >=1
# test block is a test file"). A file with a `fn main` cannot hold one (a test
# file may not define `main`); a program whose SUBJECT is `main` — its return,
# its effect row, its ambient arena, its `?` — is not a test/test_*.blz but a
# fixture in test/main_programs/, run and checked as a process by
# test/api_test_main_programs.sh. There is deliberately no marker that excuses a
# file here: a marker is the ignore list this rule exists to not have.
#
# Usage: tools/lint_test_framework.sh [repo-root]   (exit 1 on a violation)
#        tools/lint_test_framework.sh --self-test   (prove it fires and admits)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# scan <root> <floor>: print one line per offending file; the exit status is the
# number of offenders capped at 1. <floor> is the fewest test files the root may
# hold: the suite has hundreds, and finding a handful means the glob broke, which
# would check nothing in silence.
scan() {
    local root="$1" floor="$2" f n=0 bad=0
    if [ ! -d "$root/test" ]; then
        echo "✗ lint_test_framework: $root/test does not exist — the suite moved; update this gate." >&2
        return 2
    fi
    for f in "$root"/test/test_*.blz; do
        [ -f "$f" ] || continue
        n=$((n + 1))
        if ! grep -qE '^test[[:space:]]+"' "$f"; then
            if [ "$bad" -eq 0 ]; then
                echo "✗ A test file is not written in the test framework (its only verdict is 'exits 0'):"
            fi
            bad=1
            echo "    test/$(basename "$f")"
        fi
    done
    if [ "$n" -lt "$floor" ]; then
        echo "✗ lint_test_framework: found only $n test/test_*.blz files (expected at least $floor) — the discovery broke." >&2
        return 2
    fi
    if [ "$bad" -ne 0 ]; then
        echo "    Write the file's checks as column-0 \`test \"name\" ... end\` blocks with assertEq / assertTrue,"
        echo "    keeping the declarations it exists to protect; a program that must be REJECTED is a"
        echo "    \`test \"name\" rejects \"<text>\"\` block whose body is that program. A program whose subject is"
        echo "    \`fn main\` itself goes to test/main_programs/ and is named, with its expected output, in"
        echo "    test/api_test_main_programs.sh."
        return 1
    fi
    return 0
}

if [ "${1:-}" = "--self-test" ]; then
    T="$(mktemp -d "${TMPDIR:-/tmp}/lint_test_framework.XXXXXX")"
    trap 'rm -rf "$T"' EXIT
    mkdir -p "$T/test"
    # Admitted: a file with a run block, and one with a rejects block — whatever
    # its name says.
    printf 'test "ok"\n    assertEq(1, 1)?\nend\n' > "$T/test/test_has_block.blz"
    printf 'test "refused" rejects "E_X"\n    fn f()\n    end\nend\n' > "$T/test/test_has_rejects_bad.blz"
    # A block only mentioned in a comment, or indented, is not a block.
    out=$(scan "$T" 1) || fail=$?
    [ "${fail:-0}" = 0 ] || { echo "✗ lint_test_framework self-test: admitted files were reported:" >&2; echo "$out" >&2; exit 1; }
    # Reported: a file with a main and nothing else, a file named for a
    # rejection (or marked as one) that holds no block, a file whose only
    # `test "` is indented or in a comment, and a floor the tree does not reach.
    printf 'fn main()\nend\n' > "$T/test/test_rejects_bad.blz"
    printf 'fn main()\nend\n' > "$T/test/test_some_error_case.blz"
    printf '// EXPECT-DIAGNOSTIC: E_X\nfn main()\nend\n' > "$T/test/test_marked.blz"
    printf 'fn main()\n    println(1)\nend\n' > "$T/test/test_main_only_ok.blz"
    printf '// test "in a comment"\nfn main()\n    const s = "x"\n    println("  test \\"inside\\"")\nend\n' > "$T/test/test_comment_only.blz"
    printf 'fn helper()\n    test "indented"\nend\n' > "$T/test/test_indented.blz"
    fail=0
    out=$(scan "$T" 1) || fail=$?
    [ "$fail" = 1 ] || { echo "✗ lint_test_framework self-test: offenders were not reported (status $fail)" >&2; exit 1; }
    for want in test_main_only_ok test_comment_only test_indented test_rejects_bad test_some_error_case test_marked; do
        grep -qF "test/$want.blz" <<< "$out" \
            || { echo "✗ lint_test_framework self-test: $want.blz was not named:" >&2; echo "$out" >&2; exit 1; }
    done
    for not in test_has_block test_has_rejects_bad; do
        if grep -qF "test/$not.blz" <<< "$out"; then
            echo "✗ lint_test_framework self-test: $not.blz was reported but is admitted:" >&2
            echo "$out" >&2
            exit 1
        fi
    done
    fail=0
    scan "$T" 100 >/dev/null 2>&1 || fail=$?
    [ "$fail" = 2 ] || { echo "✗ lint_test_framework self-test: a tree below the floor passed (status $fail)" >&2; exit 1; }
    echo "✅ lint_test_framework self-test: files without a column-0 test block reported, whatever their name or marker; files with a run or rejects block admitted; a broken glob fails"
    exit 0
fi

ROOT="${1:-$(cd "$HERE/.." && pwd)}"
status=0
scan "$ROOT" 200 || status=$?
exit "$status"
