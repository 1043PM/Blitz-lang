#!/usr/bin/env bash
# Codegen error hints (#1482): `CodeGen_tell` adds `"  hint: "` in prose output
# and keeps bare text in `--json`'s `fix.explanation`, matching
# `TypeChecker_error_with_fix`. Callers pass bare text (checked statically by
# `tools/lint_codegen_hints.sh` and at run time by `CodeGen_tell`'s `require`).
#
#   1. `E_FSTRING_ARENA` under `--json`: bare explanation (no leading `hint:`).
#   2. `E_FSTRING_ARENA` in prose: exactly one `  hint: ` prefix.
#   3. A `rejects` block failing on `E_FSTRING_ARENA`: `    hint: `, never
#      `hint:   hint: `.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:-$REPO/build/blitzc}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_cg_hints.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

cat > "$TMP/fstr.blz" <<'EOF'
fn f() -> string
    return f"{1}"
end

fn main()
    println(f())
end
EOF

# 1. --json: explanation must be bare text starting with "an f-string allocates".
JSON="$("$BLITZC" run "$TMP/fstr.blz" "$TMP/fstr.c" --json 2>&1)"
RC=$?
[ "$RC" -ne 0 ] || fail "expected E_FSTRING_ARENA failure in --json" "$JSON"
python3 - "$JSON" <<'PY' || exit 1
import json, re, sys
doc = json.loads(sys.argv[1])
errs = doc.get("errors", [])
if not errs:
    print("FAIL: no errors in --json response", file=sys.stderr)
    sys.exit(1)
expl = errs[0].get("fix", {}).get("explanation", "")
if re.match(r"^[ \t]*[Hh]int:", expl):
    print(f"FAIL: --json explanation still has hint label: {expl!r}", file=sys.stderr)
    sys.exit(1)
if not expl.startswith("an f-string allocates"):
    print(f"FAIL: unexpected --json explanation: {expl!r}", file=sys.stderr)
    sys.exit(1)
PY

# 2. Prose: must have single `  hint: an f-string allocates`.
PROSE="$("$BLITZC" run "$TMP/fstr.blz" "$TMP/fstr.c" 2>&1)"
RC=$?
[ "$RC" -ne 0 ] || fail "expected E_FSTRING_ARENA failure in prose" "$PROSE"
grep -q "^  hint: an f-string allocates" <<< "$PROSE" || fail "prose missing '  hint: ' label" "$PROSE"
if grep -qi "hint:[[:space:]]*hint:" <<< "$PROSE"; then
    fail "prose doubled hint label" "$PROSE"
fi

# 3. `rejects` block failing on E_FSTRING_ARENA renders single `    hint: `.
cat > "$TMP/rej.blz" <<'EOF'
test "mismatch triggers rejects diagnostic dump" rejects "TEXT_THAT_WILL_NOT_MATCH"
    fn f() -> string
        return f"{1}"
    end
end
EOF
if ! "$BLITZC" "$TMP/rej.blz" "$TMP/rej.c" > "$TMP/rej_compile.log" 2>&1; then
    fail "rejects probe compile failed" "$(cat "$TMP/rej_compile.log")"
fi
if ! gcc $BLZ_CSEM $BLZ_CSIZE -I "$REPO/lib" "$TMP/rej.c" -o "$TMP/rej.bin" -O0 -lm -w > "$TMP/rej_gcc.log" 2>&1; then
    fail "rejects probe gcc failed" "$(cat "$TMP/rej_gcc.log")"
fi
REJ_OUT="$("$TMP/rej.bin" 2>&1)"
RC=$?
[ "$RC" -ne 0 ] || fail "expected rejects block to fail and print diagnostic" "$REJ_OUT"
grep -q "    hint: an f-string allocates" <<< "$REJ_OUT" || fail "rejects output missing single '    hint: ' label" "$REJ_OUT"
if grep -qi "hint:[[:space:]]*hint:" <<< "$REJ_OUT"; then
    fail "rejects output doubled hint label" "$REJ_OUT"
fi

echo "codegen hints: bare in --json, single 'hint:' in prose and rejects — ok"
exit 0
