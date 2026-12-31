#!/usr/bin/env bash
# `@from(none)` (#1593) is part of what a binding declares, so what prints a
# declaration's marks prints it: `graph dump`, `graph surface` and `blz doc`. A
# package whose binding stops saying it has another surface.
set -u

REPO="$(cd "$(dirname "$0")/.." && pwd)"
BLITZC="${1:-$REPO/build/blitzc}"
export BLITZ_HOME="$REPO"
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

cat > "$TMP/m.blz" <<'B'
@extern(header: "<string.h>", symbol: "strerror")
@from(none) @frees(none)
pub fn c_message(code: i32) -> *u8 performs unsafe
end

@extern(header: "<stdlib.h>", symbol: "abs")
pub fn c_abs(n: i32) -> i32 performs unsafe
end

fn main() performs unsafe
    println(*c_message(0))
    println(c_abs(1))
end
B

D=$("$BLITZC" graph dump "$TMP/m.blz" 2>&1) || fail "graph dump failed" "$D"
grep -q '"marks":\["@frees(none)","@from(none)"\]' <<< "$D" || fail "graph dump does not print @from(none)" "$D"
[ "$(grep -o '@from(none)' <<< "$D" | wc -l)" -eq 1 ] || fail "graph dump prints @from(none) for a binding that does not say it" "$D"
S=$("$BLITZC" graph surface "$TMP/m.blz" 2>&1) || fail "graph surface failed" "$S"
grep -q 'fn c_message\s(i32) -> \*u8 performs unsafe @frees(none) @from(none)$' <<< "$S" || fail "graph surface does not print @from(none)" "$S"
grep -q 'fn c_abs\s(i32) -> i32 performs unsafe$' <<< "$S" || fail "graph surface prints a mark c_abs does not say" "$S"
O=$("$BLITZC" doc "$TMP/m.blz" 2>&1) || fail "doc failed" "$O"
grep -qF '**Marks.** `@frees(none)` `@from(none)`' <<< "$O" || fail "blz doc does not print @from(none)" "$O"

# A mark that is refused is reported once: the binding is not also told that it
# says nothing.
for m in '@from()' '@from(i)' '@from(static)' '@from(none) @from(none)'; do
    printf '@extern(header: "<string.h>", symbol: "strerror")\n%s\nfn c_message(i: i32) -> *u8 performs unsafe\nend\n\nfn main() performs unsafe\n    println(*c_message(0))\nend\n' "$m" > "$TMP/bad.blz"
    R=$("$BLITZC" "$TMP/bad.blz" "$TMP/bad.c" 2>&1) && fail "$m compiles"
    grep -q 'E_FROM_PARAM' <<< "$R" || fail "$m is not E_FROM_PARAM" "$R"
    grep -q 'E_EXTERN_ATTR' <<< "$R" && fail "$m is reported a second time, as a missing mark" "$R"
done

echo "PASS: graph dump, graph surface and blz doc print @from(none), and a refused mark is reported once"
