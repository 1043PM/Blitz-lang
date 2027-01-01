#!/usr/bin/env bash
# benchmark/autofix/autofix.blz is broken ON PURPOSE — and ONLY on purpose.
#
# Its header declares five errors, each marked `// ERROR N:` above the
# function that carries it: four the front end rejects, and ERROR 4, a wrong
# operator that only the function's `ensure` catches at run time. The file is
# excluded from the shipped-.blz compile gate (tools/blz_corpus.sh) because
# those errors ARE the benchmark. An exclusion is also where rot hides: with
# the gate looking away, the file had drifted so that fixing all five
# declared errors still did not build — three functions took an `i64` where
# they matched `Shape.*`/`Color.*` union variants, which GCC rejected
# (`request for member 'tag' in something not a structure`). A model scored on
# this benchmark could fix everything it was asked to and still fail.
#
# So the corpus is checked for what it claims instead of being skipped:
#   1. as shipped, it is rejected, and EVERY diagnostic sits inside a function
#      marked `// ERROR N:` — covering exactly ERRORs 1, 2, 3 and 5;
#   2. with those four fixed, it compiles, links, and ERROR 4's contract
#      fires at run time;
#   3. with all five fixed, it runs to completion.
# Each fix below must change the text it names; one that stops matching fails
# loudly rather than testing an unfixed file.
set -uo pipefail
BLITZC="${1:?usage: api_test_autofix_corpus.sh <blitzc>}"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
SRC="$REPO/benchmark/autofix/autofix.blz"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

# ── 1. The shipped file fails, and only where it says it does ─────────────
OUT=$("$BLITZC" "$SRC" "$TMP/as_shipped.c" 2>&1) && fail "the autofix corpus compiled — its declared errors are gone"
LINES=$(printf '%s\n' "$OUT" | sed -n 's/^[A-Za-z]*Error at [^:]*autofix\.blz:\([0-9][0-9]*\):.*/\1/p' | sort -un)
[ -n "$LINES" ] || fail "no located diagnostics to check: $OUT"
# For each diagnostic line: the nearest `// ERROR N:` above it, provided no
# column-0 `end` (the close of a function) separates the two.
HIT=$(awk -v lines="$LINES" '
    BEGIN { n = split(lines, want, "\n"); for (i = 1; i <= n; i++) need[want[i]] = 1 }
    /^[[:space:]]*\/\/ ERROR [0-9]+:/ { cur = $3; sub(":", "", cur); next }
    /^end/                { if (NR in need) print NR ":" cur; cur = ""; next }
    NR in need            { print NR ":" cur }
' "$SRC")
STRAY=$(printf '%s\n' "$HIT" | awk -F: '$2 == "" { print $1 }')
[ -z "$STRAY" ] || fail "diagnostics outside every ERROR-marked function (undeclared breakage) at line(s): $STRAY
$OUT"
COVERED=$(printf '%s\n' "$HIT" | cut -d: -f2 | sort -un | tr '\n' ' ')
[ "$COVERED" = "1 2 3 5 " ] || fail "declared compile errors covered: '$COVERED', want '1 2 3 5 '"

# ── 2 & 3. The declared fixes, applied one at a time ──────────────────────
cp "$SRC" "$TMP/fixed.blz"
fix() {   # fix <label> <sed-expression>
    local before
    before=$(cksum < "$TMP/fixed.blz")
    sed -i "$2" "$TMP/fixed.blz"
    [ "$(cksum < "$TMP/fixed.blz")" != "$before" ] || fail "fix for $1 no longer matches the file — update this test with the corpus"
}
fix "ERROR 1" 's/^    area = w \* h$/    mut area: i64 = w * h/'
fix "ERROR 2" 's/^        if arr\[i\] > max_val$/        if arr[i] > current/'
fix "ERROR 3" '/^        case Shape\.Rectangle =>$/{n;s/^            return 2$/            return 2\n        case Shape.Triangle =>\n            return 3/;n;n;/^    return 0$/d}'
fix "ERROR 5" 's/^    return a$/    return Ok(result)/'

build() {   # build <name> → binary path; fails the test on any compile error
    "$BLITZC" "$TMP/fixed.blz" "$TMP/$1.c" > "$TMP/$1.log" 2>&1 || fail "$1: blitzc rejected it: $(grep -v '^C00' "$TMP/$1.log" | head -5)"
    gcc $BLZ_CSEM -I lib "$TMP/$1.c" -o "$TMP/$1" -O0 -lm -w 2> "$TMP/$1.gcc" || fail "$1: gcc rejected it: $(head -5 "$TMP/$1.gcc")"
}
build four_fixed
RUN=$("$TMP/four_fixed" 2>&1) && fail "with ERROR 4 still in place the run must fail on its contract"
grep -q "^postcondition: v.x == old(v.x) \* s (5 == 6) — vec2_scale at " <<< "$RUN" \
    || fail "ERROR 4 must surface as its ensure, got: $(printf '%s\n' "$RUN" | tail -3)"

fix "ERROR 4" 's/^    v\.\([xy]\) = v\.\([xy]\) + s$/    v.\1 = v.\2 * s/'
build all_fixed
RUN=$("$TMP/all_fixed" 2>&1) || fail "with all five fixed the benchmark must run clean: $(printf '%s\n' "$RUN" | tail -3)"
[ "$(tail -n 1 <<< "$RUN")" = "benchmark done" ] || fail "the fixed benchmark did not finish: $(printf '%s\n' "$RUN" | tail -3)"
exit 0
