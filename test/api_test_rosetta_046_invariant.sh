#!/usr/bin/env bash
# Regression test for #1501: rosetta/046_doc_annotation's Account declares
# `invariant balance >= 0` so a negative balance fails at construction rather
# than violating deposit's `ensure result > 0`.
set -euo pipefail
BLITZC="$1"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# 1. cert.json records Account's invariant in its doc projection.
python3 - "$REPO/rosetta/046_doc_annotation/cert.json" <<'PY'
import json, sys
cert = json.load(open(sys.argv[1]))
doc = cert["doc"]
try:
    idx = doc.index("## struct Account")
except ValueError:
    sys.exit("FAIL: cert.json doc missing '## struct Account'")
section = []
for line in doc[idx + 1:]:
    if line.startswith("## "):
        break
    section.append(line)
want = "- `invariant balance >= 0` — runtime-checked"
if want not in section:
    sys.exit(f"FAIL: cert.json Account section missing {want!r}: {section}")
PY

# 2. Constructing Account with balance: -1000 stops on the invariant, not on
#    deposit's postcondition.
sed 's/balance: 0,/balance: -1000,/' "$REPO/rosetta/046_doc_annotation/main.blz" > "$WORK/neg.blz"
if cmp -s "$REPO/rosetta/046_doc_annotation/main.blz" "$WORK/neg.blz"; then
    echo "FAIL: sed did not replace balance: 0 in copy of 046_doc_annotation/main.blz" >&2
    exit 1
fi
"$BLITZC" "$WORK/neg.blz" "$WORK/neg.c" > /dev/null 2>&1 || {
    echo "FAIL: compiler rejected neg.blz" >&2
    "$BLITZC" "$WORK/neg.blz" "$WORK/neg.c" >&2
    exit 1
}
gcc $BLZ_CSEM -I "$REPO/lib" "$WORK/neg.c" -o "$WORK/neg" -lm -w || {
    echo "FAIL: gcc rejected neg.c" >&2
    exit 1
}
set +e
OUT=$("$WORK/neg" 2>&1)
RC=$?
set -e
if [ "$RC" -eq 0 ]; then
    echo "FAIL: negative balance account did not stop: $OUT" >&2
    exit 1
fi
grep -q "invariant" <<< "$OUT" || {
    echo "FAIL: stop did not mention invariant: $OUT" >&2
    exit 1
}
grep -q "balance >= 0" <<< "$OUT" || {
    echo "FAIL: stop did not name balance >= 0: $OUT" >&2
    exit 1
}
if grep -q "postcondition: result > 0" <<< "$OUT"; then
    echo "FAIL: stop blamed deposit postcondition instead of Account invariant: $OUT" >&2
    exit 1
fi

echo "rosetta 046 invariant: ok"
