#!/usr/bin/env bash
# An import diagnostic's verdict does not depend on the working directory (#555).
# `import "std/iter"` — a module path without its `.blz` — is E_IMPORT_EXT when
# `import "std/iter.blz"` would reach a file by the roots an import is read with
# (source-relative, package root, working directory, $BLITZ_HOME). The probe used
# to try the raw spelling against the working directory alone, so the same input
# was E_IMPORT_EXT from a Blitz checkout and E_IMPORT_NOT_FOUND from anywhere else.
#   1. a std/ path, from a directory with no std/: E_IMPORT_EXT, through $BLITZ_HOME;
#   2. a source-relative path, from another directory: E_IMPORT_EXT;
#   3. a path one `.blz` away from nothing: still E_IMPORT_NOT_FOUND (the control);
#   4. the suite's own `rejects "E_IMPORT_EXT"` block passes from outside the
#      checkout (test/test_prior_rejects_1.blz).
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_import_ext.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

mkdir -p "$TMP/proj/lib" "$TMP/elsewhere"
printf 'import "std/iter"\n\nfn main()\n    println(1)\nend\n' > "$TMP/proj/std_imp.blz"
printf 'pub fn helper() -> i64\n    return 7\nend\n' > "$TMP/proj/lib/helpers.blz"
printf 'import "lib/helpers"\n\nfn main()\n    println(helper())\nend\n' > "$TMP/proj/rel_imp.blz"
printf 'import "lib/nothing"\n\nfn main()\n    println(1)\nend\n' > "$TMP/proj/none_imp.blz"

cd "$TMP/elsewhere" || fail "cannot enter $TMP/elsewhere"
[ -e std ] && fail "the fixture's working directory must hold no std/"

# 1. std/ through $BLITZ_HOME.
OUT=$(BLITZ_HOME="$REPO" "$BLITZC" "$TMP/proj/std_imp.blz" "$TMP/a.c" 2>&1)
grep -q "E_IMPORT_EXT: import path 'std/iter' is missing its \`.blz\` extension" <<< "$OUT" \
    || fail "a std/ path without .blz is not E_IMPORT_EXT outside a checkout" "$OUT"

# 2. Source-relative, from another directory.
OUT=$(BLITZ_HOME="$REPO" "$BLITZC" "$TMP/proj/rel_imp.blz" "$TMP/b.c" 2>&1)
grep -q "E_IMPORT_EXT: import path 'lib/helpers' is missing its \`.blz\` extension" <<< "$OUT" \
    || fail "a source-relative path without .blz is not E_IMPORT_EXT from another directory" "$OUT"

# 3. The control: nothing one .blz away.
OUT=$(BLITZ_HOME="$REPO" "$BLITZC" "$TMP/proj/none_imp.blz" "$TMP/c.c" 2>&1)
grep -q "E_IMPORT_NOT_FOUND" <<< "$OUT" || fail "a path no root has is not E_IMPORT_NOT_FOUND" "$OUT"
grep -q "E_IMPORT_EXT" <<< "$OUT" && fail "a path no root has was reported as E_IMPORT_EXT" "$OUT"

# 4. The suite's rejects block, judged from outside the checkout.
OUT=$("$REPO/blitz.sh" test "$REPO/test/test_prior_rejects_1.blz" 2>&1)
grep -q "missing its \`.blz\` extension.* \.\.\. ok\|(no \`.blz\`) resolves to a path that does not exist.* \.\.\. ok" <<< "$OUT" \
    || fail "the E_IMPORT_EXT rejects block fails outside the checkout" "$(grep -n 'E_IMPORT_EXT\|FAILED' <<< "$OUT" | head -5)"

echo "PASS: E_IMPORT_EXT is judged by the import roots, not the working directory"
