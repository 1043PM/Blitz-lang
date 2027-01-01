#!/usr/bin/env bash
# Author text is never a printf FORMAT. A test's name, a `stops` text, a case
# table's name, an assert's operands, a contract's predicate text, an f-string's
# literal parts and a file's path all reach the program's output through `%s`
# arguments or by length, so a `%s`, `%d`, `%n` or `%%` inside any of them
# renders verbatim: no conversion is read, no argument is consumed, nothing is
# written through a pointer that was never passed.
#
# Needs the api_test shape: a harness line is compared byte for byte, and one
# test here must FAIL for its diff to be on the line. Every position is paired
# with a control — the same text without a `%`.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

# A path that is itself format-shaped: the stop's `at <file>:<line>` names it.
DIR="$TMP/dir%s%n"
mkdir -p "$DIR" || fail "cannot make $DIR"

cat > "$DIR/fmt%s.blz" <<'EOT'
struct Row
    n: i64
end

fn check(tag: string) -> i64
    require not tag.eq("100%s %d %n %%")
    return tag.length
end

test "100%s done"
    assertTrue(true)?
end

test "pct %d %n %% x"
    assertTrue(true)?
end

test "a name without a percent"
    assertTrue(true)?
end

test "row %s %n %%" cases [
    Row { n: 1 },
    Row { n: 2 },
]
    assertTrue(case.n > 0)?
end

test "stops text %s %d %n" stops "100%s %d %n %%"
    println(check("100%s %d %n %%"))
end

test "stops text control" stops "tag.eq"
    println(check("100%s %d %n %%"))
end

test "diff of strings %s"
    assertEq("a%sb%n", "c%dd%%")?
end

test "f-string literal parts"
    const n: i64 = 5
    const s: string = f"100%s {n}%d %n %%"
    assertEq(s, "100%s 5%d %n %%")?
end
EOT

"$BLITZC" "$DIR/fmt%s.blz" "$TMP/fmt.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected the format-text tests"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/fmt.c" -o "$TMP/fmt" -O0 -lm -w || fail "gcc rejected the format-text tests"
OUT=$("$TMP/fmt" 2>&1); RC=$?
[ "$RC" -eq 1 ] || fail "the suite has one failing test and exits 1 (got $RC)
$OUT"

has() { grep -qxF -- "$1" <<< "$OUT" || fail "missing line: $1
--- output ---
$OUT"; }
has "running 8 tests"
has "test 100%s done ... ok"
has "test pct %d %n %% x ... ok"
has "test a name without a percent ... ok"
has "test row %s %n %%"
has "test stops text %s %d %n ... ok"
has "test stops text control ... ok"
has 'test diff of strings %s ... FAILED: assertion failed: expected "c%dd%%", got "a%sb%n"'
has "test f-string literal parts ... ok"
has "test result: FAILED. 7 passed; 1 failed"
[ "$(sed -n '/^test row %s %n %%$/,/^test stops text %s/p' <<< "$OUT" | grep -c 'case\[[01]\] ... ok')" = 2 ] \
    || fail "both rows of the table pass
$OUT"

# The failing report of a `stops` test that does NOT match names the file and the text.
cat > "$DIR/miss.blz" <<'EOT'
fn f(n: i64) -> i64
    require n < 0
    return n
end

test "a stop that misses %s" stops "no %s %n here"
    println(f(5))
end
EOT
"$BLITZC" "$DIR/miss.blz" "$TMP/miss.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected miss.blz"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/miss.c" -o "$TMP/miss" -O0 -lm -w || fail "gcc rejected miss.blz"
MISS=$("$TMP/miss" 2>&1)
grep -qF 'which does not contain "no %s %n here"' <<< "$MISS" || fail "the wanted text of a missed stop is verbatim
$MISS"
grep -qF "$DIR/miss.blz:7" <<< "$MISS" || fail "the stop names its file verbatim
$MISS"

# A program's own output: print / println / eprintln of format-shaped text.
cat > "$DIR/out.blz" <<'EOT'
fn main()
    println("100%s %d %n %%")
    print("a%sb")
    println("")
    eprintln("err %s %n %%")
end
EOT
"$BLITZC" "$DIR/out.blz" "$TMP/out.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected out.blz"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/out.c" -o "$TMP/out" -O0 -lm -w || fail "gcc rejected out.blz"
"$TMP/out" > "$TMP/out.stdout" 2> "$TMP/out.stderr" || fail "out.blz exited nonzero"
[ "$(cat "$TMP/out.stdout")" = "$(printf '100%%s %%d %%n %%%%\na%%sb')" ] || fail "println/print output is verbatim
$(cat "$TMP/out.stdout")"
[ "$(cat "$TMP/out.stderr")" = 'err %s %n %%' ] || fail "eprintln output is verbatim"

echo "PASS api_test_format_text.sh"
