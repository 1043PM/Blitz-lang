#!/usr/bin/env bash
# The project a source file belongs to is found by walking up from it to the
# filesystem root, however deep the file is (#98). The walk stopped after 64
# parent directories, so a file 70 levels below its blitz.toml was outside
# every project and nothing said so. The manifest here names a language line
# this compiler does not implement, so FINDING it is visible: E_PRELUDE_LINE.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC=$(realpath "$1")
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/blitz_probe_depth.XXXXXX")
trap 'rm -rf "$ROOT"' EXIT
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

# EVIDENCE(roadmap-manifest-line): a manifest names a line, and a compiler of another line refuses the program
printf '[package]\nname = "app"\nversion = "0.1.0"\nblitz = "0.99"\n' > "$ROOT/blitz.toml"
for n in 3 70; do
    d="$ROOT"
    for ((i = 0; i < n; i++)); do d="$d/d"; done
    mkdir -p "$d"
    printf 'fn main()\n    println(1)\nend\n' > "$d/main.blz"
    OUT=$("$BLITZC" run "$d/main.blz" "$ROOT/out.c" 2>&1) && RC=0 || RC=$?
    [ "$RC" -ne 0 ] || fail "depth $n: the manifest was not found — the program compiled" "$OUT"
    grep -q 'E_PRELUDE_LINE' <<< "$OUT" || fail "depth $n: expected E_PRELUDE_LINE from the manifest" "$OUT"
done
echo "OK: the manifest is found at depth 3 and at depth 70"
