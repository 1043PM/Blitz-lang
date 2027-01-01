#!/usr/bin/env bash
# The range pass, loop versioning and live-read elision key what they learn by
# the binding (ASTNode.binding_id), not by its name: a function that counts two
# loops with `i` is planned exactly as the same function counting the second
# with `j`. Before the passes read the identity, a name bound twice lost every
# fact (#893): `work` below kept all six overflow checks as written and
# versioned neither loop, while the `j` spelling versioned both.
#
# Each spelling is compiled, and `work`'s C body is read for its plans (a
# versioned loop sets `__lv<id>_ok = 1`) and its overflow checks (one string
# per site, `overflow: <expr> at <file>:<line>`): the two spellings must agree
# on both counts, both loops must be versioned, and both programs must print
# the same value. A nested shadow is pinned beside it: an inner `i` bound in
# the loop body is another variable, so the loop's fact about its counter
# does not reach it — its element access still stops where it always did.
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

# work(<second counter>): the program of #893, its second loop counting with $1.
program() {
    cat <<EOF
fn work(v: *Vec<i64>) -> i64
    mut s: i64 = 0
    for i in 0 .. 100
        s = s + (i + 1) * 2
    end
    for $1 in 0 .. 100
        s = s + ($1 + 3) * 2
    end
    return s
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut v: Vec<i64> = Vec.new(&a, 4)
    println(work(&v))
end
EOF
}

# The C body of function <name> in <file>.
c_body() {
    awk -v fn="$2" '
        !inside && $0 ~ ("^[A-Za-z_][A-Za-z0-9_* ]* __blitz_own_" fn "\\(") && $0 ~ /\{$/ { inside = 1 }
        inside { print }
        inside && /^}/ { exit }' "$1"
}

for spelling in i j; do
    program "$spelling" > "$TMP/$spelling.blz"
    "$BLITZC" "$TMP/$spelling.blz" "$TMP/$spelling.c" > "$TMP/$spelling.log" 2>&1 \
        || { cat "$TMP/$spelling.log"; fail "the $spelling spelling did not compile"; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/$spelling.c" -o "$TMP/$spelling" -O0 -lm -w || fail "gcc rejected the $spelling spelling"
    body="$(c_body "$TMP/$spelling.c" work)"
    [ -n "$body" ] || fail "no C body for work in the $spelling spelling"
    plans="$(grep -oE '__lv[0-9]+_ok = 1' <<< "$body" | sort -u | wc -l)"
    checks="$(grep -oE '"overflow: [^"]* at [^"]*:[0-9]+"' <<< "$body" | sort -u | wc -l)"
    out="$("$TMP/$spelling")" || fail "the $spelling spelling stopped: $out"
    eval "plans_$spelling=$plans checks_$spelling=$checks out_$spelling=$out"
done
[ "$plans_i" -eq 2 ] || fail "two loops counting with \`i\`: $plans_i of them versioned, want 2"
[ "$plans_i" -eq "$plans_j" ] || fail "versioned loops: $plans_i with \`i\` twice, $plans_j with \`i\` and \`j\`"
[ "$checks_i" -eq "$checks_j" ] || fail "overflow check sites: $checks_i with \`i\` twice, $checks_j with \`i\` and \`j\`"
[ "$out_i" = "$out_j" ] || fail "the spellings print $out_i and $out_j"

# A nested shadow: the inner `i` is a variable of its own, never the counter.
cat > "$TMP/shadow.blz" <<'EOF'
fn pick(v: *Vec<i64>, n: i64, at: i64) -> i64
    mut s: i64 = 0
    for i in 0 .. n
        s = s + v[i]
        if i == 0
            const i: i64 = at
            s = s + v[i]
        end
    end
    return s
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut v: Vec<i64> = Vec.new(&a, 4)
    for k in 0 .. 10
        v.push(k)
    end
    println(pick(&v, 10, 3))
    println(pick(&v, 10, 10))
end
EOF
"$BLITZC" "$TMP/shadow.blz" "$TMP/shadow.c" > "$TMP/shadow.log" 2>&1 || { cat "$TMP/shadow.log"; fail "the shadow program did not compile"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/shadow.c" -o "$TMP/shadow" -O0 -lm -w || fail "gcc rejected the shadow program"
"$TMP/shadow" > "$TMP/shadow.out" 2> "$TMP/shadow.err" && fail "the inner \`v[i]\` with i = 10 did not stop"
[ "$(head -1 "$TMP/shadow.out")" = "48" ] || fail "pick(&v, 10, 3) printed '$(head -1 "$TMP/shadow.out")', want 48"
grep -qF "bounds: v[i] (index 10, length 10) at $TMP/shadow.blz:7" "$TMP/shadow.err" \
    || fail "the inner \`v[i]\` stopped elsewhere: $(cat "$TMP/shadow.err")"

echo "PASS api_test_range_binding_identity.sh (both spellings: $plans_i versioned loops, $checks_i overflow sites)"
