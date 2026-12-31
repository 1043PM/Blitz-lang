#!/usr/bin/env bash
# `@extern` with a header written for the program: the wrapper shape that
# docs/ai/skills/05_c_library_wrapping.md teaches for a C function whose types
# do not cross on their own.
#   1. a `static inline` wrapper in a header next to the .blz file sees the
#      runtime's `string`, `Arena`, `arena_alloc`, `String_from` and `BLZ_LEN`;
#   2. it can hand Blitz a string copied out of memory the C library owns
#      (`strerror`'s buffer) into the caller's arena — a binding that takes the
#      `*Arena` and only allocates in it states `@writes(none)`;
#   3. it can read a Blitz string's bytes through `BLZ_LEN`, which is not
#      NUL-terminated.
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/blitz_extern_wrapper.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

# The header is the C block of the skill page that teaches it, taken from there.
awk '/^\/\/ errtext.h/{f=1} f&&/^```$/{exit} f' "$REPO/docs/ai/skills/05_c_library_wrapping.md" > "$WORK/errtext.h"
grep -q 'count_vowels' "$WORK/errtext.h" || fail "the skill page has no errtext.h block"

cat > "$WORK/main.blz" <<'B'
@extern(header: "errtext.h")
@writes(none) @keeps(none) @frees(none)
fn errtext(a: *Arena, code: i32) -> string performs unsafe
end

@extern(header: "errtext.h")
@keeps(none)
fn count_vowels(s: string) -> i64 performs unsafe
end

fn main() performs unsafe
    const a: *Arena = ambient
    const msg: string = errtext(a, 2)
    println(msg.length > 0)
    println(count_vowels("extern binding"))
end
B

cd "$WORK"
OUT=$("$REPO/blitz.sh" run main.blz 2>&1) || fail "blz run did not build or run the program" "$OUT"
# EVIDENCE(cwrap-header-quoted): a quoted header next to the .blz file
# EVIDENCE(cwrap-wrapper): the glue sees the runtime names and the program runs
# EVIDENCE(cwrap-string-from): a C string comes back through String_from
# EVIDENCE(cwrap-wrapper-shape): glue that reads BLZ_LEN bytes
# EVIDENCE(cwrap-wrapper-runs): the program of this shape
# EVIDENCE(cwrap-cross-string): a string crosses with its bytes and BLZ_LEN
# EVIDENCE(cwrap-cross-arena): an arena crosses
# EVIDENCE(cwrap-link-found): a header-only library is bound with no `link:`
[ "$(tail -2 <<< "$OUT")" = "$(printf 'true\n4')" ] || fail "the wrapper header's functions returned the wrong values" "$OUT"
echo "OK: a program's own header wraps a C function: a string out through the arena, a string in through BLZ_LEN"
