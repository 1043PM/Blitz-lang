#!/usr/bin/env bash
# Every report that names a `test` block names it the way its source spells
# it — `test "say \"hi\""`, the quotes once, escapes as written — whichever
# reporter it is and whichever form of the name it holds: a TestDef's lexeme
# (the literal, quotes included) or the name an id or a certificate carries
# (without them). One reporter per row:
#
#   E_TARGET_EFFECT   a test block reaching an effect --target lacks
#   E_GRANT_REQUIRED  a test block writing a file no grant covers
#   E002              a test block's declared row, and its inferred row, outside `allow`
#   E001              a test block's declared row hiding an effect (the block as
#                     the enclosing function)
#   E_SPEC_LOCK       a pinned test block that is gone
#   cert diff         test_removed / test_added
#   mutate            the per-test lines, a row of a table test included (named
#                     `test "rows" case[1]`: the row is not part of the name)
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_test_label.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
export XDG_CACHE_HOME="$TMP/cache"   # where mutate saves results
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

# The label every row expects, for a name holding escaped quotes.
LABEL='test "say \"hi\""'

# has <case> <out> <text>: <out> names the block as <text>, and nowhere with a
# second pair of quotes or none.
has() {
    grep -qF -- "$3" <<< "$2" || fail "$1: the report does not name the block as $3" "$2"
    ! grep -qF -- 'test ""' <<< "$2" || fail "$1: the block is named with doubled quotes" "$2"
    ! grep -qE -- 'test say|test plain|test rows' <<< "$2" || fail "$1: the block is named without its quotes" "$2"
}

cat > target.blz <<'EOF'
import "std/net.blz"

test "say \"hi\""
    const s: i64 = Net.socket() ?? 0
    println(s)
end
EOF
out=$("$BLITZC" target.blz target.c --target=wasm32-wasip1 2>&1) && fail "E_TARGET_EFFECT: the module was built" "$out"
has E_TARGET_EFFECT "$out" "E_TARGET_EFFECT: $LABEL performs 'net', which the wasm32-wasip1 target does not provide: $LABEL → Net_socket"

cat > grant.blz <<'EOF'
test "say \"hi\""
    File.write("out/x.txt", "hi")?
end
EOF
out=$("$BLITZC" grant.blz grant.c 2>&1) && fail "E_GRANT_REQUIRED: the program was built" "$out"
has E_GRANT_REQUIRED "$out" "E_GRANT_REQUIRED: $LABEL writes a file through File_write, and no \`path(...)\` grant covers the call: $LABEL → File_write"

cat > declared.blz <<'EOF'
allow fs

test "say \"hi\"" performs net
    println("x")
end
EOF
out=$("$BLITZC" declared.blz declared.c 2>&1) && fail "E002 (declared): the program was built" "$out"
has "E002 (declared)" "$out" "E002: $LABEL declares effect 'net' not allowed by module"

cat > inferred.blz <<'EOF'
allow fs
import "std/net.blz"

test "say \"hi\""
    const s: i64 = Net.socket() ?? 0
    println(s)
end
EOF
out=$("$BLITZC" inferred.blz inferred.c 2>&1) && fail "E002 (inferred): the program was built" "$out"
has "E002 (inferred)" "$out" "E002: $LABEL performs 'net' (inferred: it calls 'Net_socket'"

cat > hides.blz <<'EOF'
allow fs path("out/*")

test "say \"hi\"" performs sync
    File.write("out/x.txt", "hi")?
end
EOF
out=$("$BLITZC" hides.blz hides.c 2>&1) && fail "E001: the program was built" "$out"
has E001 "$out" "E001: Function '$LABEL' calls 'File_write' which performs 'fs', but '$LABEL' does not declare this effect"

mkdir spec && cd spec || exit 1
printf '%s\n' 'test "say \"hi\""' '    assertEq(1, 1)?' 'end' '' 'test "other"' '    assertEq(2, 2)?' 'end' > m.blz
out=$("$BLITZC" spec pin m.blz 'test:say \"hi\"' 2>&1) || fail "spec pin: refused" "$out"
printf '%s\n' 'test "other"' '    assertEq(2, 2)?' 'end' > m.blz
out=$("$BLITZC" m.blz m.c 2>&1) && fail "E_SPEC_LOCK: the program was built" "$out"
has E_SPEC_LOCK "$out" "no file of the program declares $LABEL."
cd "$TMP" || exit 1

cat > old.json <<'EOF'
{"tool":"blitz","version":"0.9.0","schema":1,"roots":["m.blz"],"tests":[{"file":"m.blz","name":"say \\\"hi\\\"","hash":"1111111111111111"}]}
EOF
cat > new.json <<'EOF'
{"tool":"blitz","version":"0.9.0","schema":1,"roots":["m.blz"],"tests":[{"file":"m.blz","name":"plain","hash":"2222222222222222"}]}
EOF
# The text report lists decreases only; the document carries both.
out=$("$BLITZC" cert diff old.json new.json 2> /dev/null | jq -r '.decreases[].detail, .information[].detail')
has "cert diff (removed)" "$out" "$LABEL removed"
has "cert diff (added)" "$out" 'test "plain" added'

cat > sq.blz <<'EOF'
fn square(n: i64) -> i64
    return n * n
end

struct SqCase
    input: i64
    want: i64
end

test "rows" cases [
    SqCase { input: 0, want: 0 },
    SqCase { input: 5, want: 25 },
]
    assertEq(square(case.input), case.want)?
end

test "plain"
    assertEq(square(2), 4)?
end
EOF
out=$("$BLITZC" mutate sq.blz --fresh 2>&1)
has "mutate (row)" "$out" '  test "rows" case[1] killed'
has "mutate (plain)" "$out" '  test "plain" killed'

echo "PASS: api_test_test_label"
