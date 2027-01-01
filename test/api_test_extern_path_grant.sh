#!/usr/bin/env bash
# An `@extern` binding that takes a `@path` is a leaf of the containment table
# like a std/ leaf (#538). The table ORs in what each leaf a grant covers needs
# from the kernel; a std/ leaf declares that beside its C body
# (`__BLZ_FS_<leaf>`), but the C of an `@extern` is the program's, so its needs
# come from its declaration: read for a `@path`, read and write for one marked
# `@writes(<param>)` (`__BLZ_LL_EXTERN_READ` / `__BLZ_LL_EXTERN_WRITE`,
# lib/preamble.h). Before, the table named `__BLZ_FS_<binding>`, which nothing
# defines, and every such program failed in the C compiler.
#   1. a write binding under `allow fs path("out/*")`: `blz run` builds it, the
#      C function really writes the file, and the pattern's rights are the
#      declared write rights;
#   2. a read binding no grant covers: its rights land on the whole filesystem
#      (the table's open rights), and the program runs;
#   3. `blz test` builds the same binding into a test block's table;
#   4. a std/ leaf beside them still names its own `__BLZ_FS_<leaf>`.
# Its system-call families are those of the `fs` it performs, `__BLZ_SC_EFFECT_fs`
# for a writer and `__BLZ_SC_EFFECT_fs_READ` otherwise (#564,
# api_test_extern_families.sh).
set -euo pipefail
BLITZC=$(realpath "$1")
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/blitz_extern_path.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

cat > "$WORK/wr.h" <<'C'
#include <stdio.h>
#include <string.h>
// Writes "hi" to the file `path` names; 0 on success.
static inline int blzx_put(string path) {
    char name[256];
    if (BLZ_LEN(path) >= (int64_t)sizeof name) return 1;
    memcpy(name, path.data, (size_t)BLZ_LEN(path));
    name[BLZ_LEN(path)] = 0;
    FILE* f = fopen(name, "w");
    if (!f) return 1;
    fputs("hi", f);
    return fclose(f) == 0 ? 0 : 1;
}
// Whether the file `path` names can be opened for reading: 1 yes, 0 no.
static inline int blzx_can_read(string path) {
    char name[256];
    if (BLZ_LEN(path) >= (int64_t)sizeof name) return 0;
    memcpy(name, path.data, (size_t)BLZ_LEN(path));
    name[BLZ_LEN(path)] = 0;
    FILE* f = fopen(name, "r");
    if (!f) return 0;
    fclose(f);
    return 1;
}
C

cat > "$WORK/put.blz" <<'B'
allow fs path("out/*")
allow unsafe

@extern(header: "wr.h", symbol: "blzx_put")
@path(path) @writes(path) @keeps(none)
fn put(path: string) -> i32 performs unsafe, fs
end

fn main() performs unsafe, fs
    println(put("out/a.txt"))
end
B

cat > "$WORK/look.blz" <<'B'
@extern(header: "wr.h", symbol: "blzx_can_read")
@path(path) @keeps(none)
fn can_read(path: string) -> i32 performs unsafe, fs
end

fn main() performs unsafe, fs
    println(can_read("look.blz"))
end
B

cat > "$WORK/put_test.blz" <<'B'
allow fs path("out/*")
allow unsafe

@extern(header: "wr.h", symbol: "blzx_put")
@path(path) @writes(path) @keeps(none)
fn put(path: string) -> i32 performs unsafe, fs
end

test "a write binding runs under the grant that covers it" performs unsafe, fs
    assertEq(put("out/b.txt"), 0)?
end
B

cat > "$WORK/mixed.blz" <<'B'
allow fs path("out/*")
allow unsafe

@extern(header: "wr.h", symbol: "blzx_put")
@path(path) @writes(path) @keeps(none)
fn put(path: string) -> i32 performs unsafe, fs
end

fn main() performs unsafe, fs
    println(put("out/c.txt"))
    _ = File.write("out/d.txt", "x")
end
B

cd "$WORK"
mkdir -p out

# 1. A write binding under a path grant.
OUT=$("$REPO/blitz.sh" run put.blz 2>&1) || fail "blz run did not build or run the write binding" "$OUT"
[ "$(tail -1 <<< "$OUT")" = "0" ] || fail "the write binding did not write its file" "$OUT"
[ "$(cat out/a.txt)" = "hi" ] || fail "out/a.txt does not hold what the binding wrote"
# EVIDENCE(cwrap-path): a @path on an @extern is under the grants
BLITZ_HOME="$REPO" "$BLITZC" run put.blz "$WORK/put.c" > /dev/null 2>&1 || fail "the compiler rejected put.blz"
grep -q '{ "out/\*", "put.blz", "out", 0, (__BLZ_LL_EXTERN_WRITE | 0ULL) },' "$WORK/put.c" \
    || fail "the pattern does not carry the binding's declared write rights" "$(grep -n '"out/\*"' "$WORK/put.c")"
if grep -q '__BLZ_FS_put' "$WORK/put.c"; then fail "the table still names __BLZ_FS_put, which nothing defines"; fi
# Its system calls are fs's, at the width a writing leaf asks (#564).
grep -q '__blitz_contain_main = .*__BLZ_SC_EFFECT_fs | ' "$WORK/put.c" \
    || fail "the write binding's families are not fs's" "$(grep -n '__blitz_contain_main =' "$WORK/put.c")"

# 2. A read binding no grant covers: its rights hold on the whole filesystem.
OUT=$("$REPO/blitz.sh" run look.blz 2>&1) || fail "blz run did not build or run the read binding" "$OUT"
[ "$(tail -1 <<< "$OUT")" = "1" ] || fail "the read binding could not read its file" "$OUT"
BLITZ_HOME="$REPO" "$BLITZC" run look.blz "$WORK/look.c" > /dev/null 2>&1 || fail "the compiler rejected look.blz"
grep -q '__blitz_contain_main = .*(__BLZ_LL_EXTERN_READ | 0ULL), 0, NULL' "$WORK/look.c" \
    || fail "the open rights do not carry the binding's declared read rights" "$(grep -n '__blitz_contain_main =' "$WORK/look.c")"
grep -q '__blitz_contain_main = .*__BLZ_SC_EFFECT_fs_READ | ' "$WORK/look.c" \
    || fail "the read binding's families are not fs's reading ones" "$(grep -n '__blitz_contain_main =' "$WORK/look.c")"

# 3. The table of a test block.
OUT=$("$REPO/blitz.sh" test put_test.blz 2>&1) || fail "blz test did not build or run the write binding" "$OUT"
[ "$(cat out/b.txt)" = "hi" ] || fail "the test block's binding did not write out/b.txt" "$OUT"

# 4. A std/ leaf beside a binding keeps its own declared rights.
BLITZ_HOME="$REPO" "$BLITZC" run mixed.blz "$WORK/mixed.c" > /dev/null 2>&1 || fail "the compiler rejected mixed.blz"
grep -q '__BLZ_LL_EXTERN_WRITE' "$WORK/mixed.c" || fail "mixed.blz lost the binding's rights"
grep -q '__BLZ_FS_File_' "$WORK/mixed.c" || fail "mixed.blz lost the std/ leaf's own rights" "$(grep -n '"out/\*"' "$WORK/mixed.c")"
OUT=$("$REPO/blitz.sh" run mixed.blz 2>&1) || fail "blz run did not build or run mixed.blz" "$OUT"
[ "$(cat out/d.txt)" = "x" ] || fail "the std/ leaf did not write out/d.txt" "$OUT"

echo "PASS: an @extern @path binding's containment rights come from its declaration"
