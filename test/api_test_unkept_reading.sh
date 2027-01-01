#!/usr/bin/env bash
# fanout-worker: heavy — compiles a copy of the compiler's whole source (one self-compile, ~400 MB)
#
# No program may write `unkept(...)` on a free (E_UNKEPT). The compiler's own source does, on four
# (DEBT(unkept-handles-self-compile)): BLITZ_UNKEPT_HANDLES asks for it, and the compiler honours it
# only for the value 1 and only for the compiler's source: an entry file in `<R>/src/`, beside
# `<R>/src/lc_unkept.blz`, where `<R>/std` is the std/ the compile reads its prelude from
# (LcUnkept_compiler_source). Each row below is a way the word could leak to a program, or a place
# the compiler must still build:
#
#   - a program that writes the word, unsafe, the variable set to 1 or to 0 by hand, or unset:
#     refused, E_UNKEPT; the same with its free written plain, L015, and E_UNKEPT_READING where
#     the variable is set: never accepted;
#   - a user project with `blitz.sh` and even `src/lc_unkept.blz` beside its `src/main.blz`,
#     compiled through tools/blzc.sh from its own directory: refused, no variable set, no note;
#   - a tree whose std/ the compile reads, its entry in src/ beside lc_unkept.blz: the word is
#     read, and every command says so: the compile's stderr note, `verify`'s verdict, the
#     certificate's guarantee and its `not_checked` rows, the free's among them; none says the
#     program has no lifetime errors unqualified. A word there that answers for nothing is
#     E_UNKEPT_NOOP;
#   - a copy of the compiler's tree elsewhere (a worktree, a gate's tree): builds through
#     tools/blzc.sh, and says so.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
BLITZC="$(cd "$(dirname "$BLITZC")" && pwd)/$(basename "$BLITZC")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_unkept_reading.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -8 <<< "$2"; FAILS=$((FAILS + 1)); }

# A callee keeps the scratch's handle in memory the
# caller owns; the caller then allocates through it after the destroy, which
# is written `unkept(...)`. Unsafe: it reads freed bookkeeping.
write_unsafe() {
    cat > "$1" <<'EOF'
struct Inner
    a: *Arena
end
struct Out
    inner: Inner
end
fn put(o: *Out, a: *Arena)
    o.inner.a = a
end
fn fill(o: *Out)
    mut s = Arena.new(1024)
    defer unkept(s.destroy())
    put(o, &s)
end
fn main()
    mut o: Out = Out { inner: Inner { a: ambient } }
    fill(&o)
    println("x".concat(o.inner.a, "y"))
end
EOF
}

# ── 1. A program that is not the compiler, the variable set by hand or not ──
mkdir -p "$TMP/prog"
write_unsafe "$TMP/prog/main.blz"
sed 's/unkept(s.destroy())/s.destroy()/' "$TMP/prog/main.blz" > "$TMP/prog/plain.blz"
for v in 1 0 ""; do
    for cmd in run verify; do
        for f in main plain; do
            out=$( (cd "$TMP/prog" && BLITZ_HOME="$REPO" BLITZ_UNKEPT_HANDLES=$v "$BLITZC" $cmd $f.blz) 2>&1 ); rc=$?
            [ "$rc" -ne 0 ] || fail "$cmd, BLITZ_UNKEPT_HANDLES='$v': the unsafe program $f passed (exit 0)" "$out"
            if [ $f = main ]; then grep -q 'E_UNKEPT: ' <<< "$out" || fail "$cmd, BLITZ_UNKEPT_HANDLES='$v': the word is not refused as E_UNKEPT" "$out"
            else grep -q 'L015' <<< "$out" || fail "$cmd, BLITZ_UNKEPT_HANDLES='$v': the free written plain is not L015" "$out"; fi
            if [ $f = plain ] && [ -n "$v" ]; then grep -q 'E_UNKEPT_READING' <<< "$out" || fail "$cmd, BLITZ_UNKEPT_HANDLES='$v': no E_UNKEPT_READING refusing the variable" "$out"
            else grep -q 'E_UNKEPT_READING' <<< "$out" && fail "$cmd, BLITZ_UNKEPT_HANDLES='$v', $f: E_UNKEPT_READING reported" "$out"; fi
            grep -q 'note: unkept-reading\|no lifetime errors' <<< "$out" && fail "$cmd, BLITZ_UNKEPT_HANDLES='$v', $f: the word's note, or a clean verdict, on a program it is refused to" "$out"
        done
    done
done

# ── 2. A user project shaped like the compiler's tree ───────────────────────
# blitz.sh beside src/main.blz, and the switch's own file name in src/: the
# compile still reads $BLITZ_HOME/std, so this src/ is not that tree's.
mkdir -p "$TMP/user/src"
: > "$TMP/user/blitz.sh"
write_unsafe "$TMP/user/src/main.blz"
cp "$REPO/src/lc_unkept.blz" "$TMP/user/src/lc_unkept.blz"
out=$( (cd "$TMP/user" && BLITZ_HOME="$REPO" "$REPO/tools/blzc.sh" "$BLITZC" run src/main.blz "$TMP/user/out.c") 2>&1 ); rc=$?
[ "$rc" -ne 0 ] && grep -q 'E_UNKEPT: ' <<< "$out" || fail "a user project shaped like the compiler's tree: the word is not refused through tools/blzc.sh" "$out"
grep -q 'E_UNKEPT_READING\|note: unkept-reading' <<< "$out" && fail "a user project shaped like the compiler's tree: tools/blzc.sh asked for the widened reading" "$out"
out=$( (cd "$TMP/user" && BLITZ_HOME="$REPO" BLITZ_UNKEPT_HANDLES=1 "$BLITZC" run src/main.blz "$TMP/user/out.c") 2>&1 ); rc=$?
[ "$rc" -ne 0 ] && grep -q 'E_UNKEPT: ' <<< "$out" || fail "a user project shaped like the compiler's tree, the variable set by hand: not refused" "$out"

# ── 3. A tree whose std/ the compile reads: the reading on, and said ───────
mkdir -p "$TMP/tree/src"
cp -R "$REPO/std" "$REPO/lib" "$TMP/tree/"
write_unsafe "$TMP/tree/src/main.blz"
: > "$TMP/tree/src/lc_unkept.blz"
out=$( (cd "$TMP/tree" && BLITZ_HOME="$TMP/tree" "$REPO/tools/blzc.sh" "$BLITZC" run src/main.blz "$TMP/tree/out.c") 2>&1 ); rc=$?
[ "$rc" -eq 0 ] || fail "a tree whose std/ the compile reads: not compiled under the widened reading" "$out"
grep -q '^note: unkept-reading: ' <<< "$out" || fail "a tree whose std/ the compile reads: the compile is silent about the widened reading" "$out"
out=$( (cd "$TMP/tree" && BLITZ_HOME="$TMP/tree" "$REPO/tools/blzc.sh" "$BLITZC" verify src/main.blz) 2>/dev/null ); rc=$?
grep -q 'no lifetime errors under the widened unkept reading' <<< "$out" || fail "verify's verdict does not name the widened reading" "$out"
grep -qE 'no lifetime errors$' <<< "$out" && fail "verify says 'no lifetime errors' unqualified under the widened reading" "$out"
out=$( (cd "$TMP/tree" && BLITZ_HOME="$TMP/tree" "$REPO/tools/blzc.sh" "$BLITZC" verify src/main.blz --json) 2>/dev/null )
grep -q '"No arena lifetime violations detected"' <<< "$out" && fail "verify --json's certificate states no lifetime violations unqualified" "$out"
grep -q 'No arena lifetime violations detected under the widened unkept reading' <<< "$out" || fail "verify --json's certificate does not name the widened reading" "$out"
out=$( (cd "$TMP/tree" && BLITZ_HOME="$TMP/tree" "$REPO/tools/blzc.sh" "$BLITZC" cert src/main.blz) 2>/dev/null )
grep -q '"No arena lifetime violations detected"' <<< "$out" && fail "the certificate states no lifetime violations unqualified" "$out"
grep -q 'No arena lifetime violations detected under the widened unkept reading' <<< "$out" || fail "the certificate's guarantee does not name the widened reading" "$out"
grep -q 'unkept reading: the word answers' <<< "$out" || fail "the certificate does not list the widened reading under not_checked" "$out"
grep -q 'unkept: fill: ' <<< "$out" || fail "the certificate does not list the free written with the word under not_checked" "$out"
# A word that answers for nothing there: the arena is handed to no callee.
cat > "$TMP/tree/src/main.blz" <<'EOF'
fn main()
    mut s = Arena.new(1024)
    defer unkept(s.destroy())
    println("x".concat(&s, "y"))
end
EOF
out=$( (cd "$TMP/tree" && BLITZ_HOME="$TMP/tree" "$REPO/tools/blzc.sh" "$BLITZC" run src/main.blz "$TMP/tree/out.c") 2>&1 ); rc=$?
[ "$rc" -ne 0 ] && grep -q 'E_UNKEPT_NOOP: `unkept(s.destroy())` answers for nothing' <<< "$out" || fail "a word that answers for nothing in the compiler's source is not E_UNKEPT_NOOP" "$out"

# ── 4. A copy of the compiler's tree builds ─────────────────────────────────
mkdir -p "$TMP/copy"
cp -R "$REPO/src" "$REPO/std" "$REPO/lib" "$TMP/copy/"
out=$( (cd "$TMP/copy" && BLITZ_HOME="$TMP/copy" "$REPO/tools/blzc.sh" "$BLITZC" run src/main.blz "$TMP/copy/out.c") 2>&1 ); rc=$?
[ "$rc" -eq 0 ] && [ -s "$TMP/copy/out.c" ] || fail "a copy of the compiler's tree does not build through tools/blzc.sh" "$out"
grep -q '^note: unkept-reading: ' <<< "$out" || fail "the compiler's self-compile is silent about the widened reading" "$out"

if [ "$FAILS" -ne 0 ]; then echo "api_test_unkept_reading: $FAILS failure(s)"; exit 1; fi
echo "api_test_unkept_reading: the word is refused to every program but the compiler's source, said wherever it is read, and the compiler builds in a copy of its tree"
