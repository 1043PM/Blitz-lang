#!/usr/bin/env bash
# `graph patch` reads EVERY token of an op and EVERY `--op`, whatever their
# count. The opspec tokenizer kept its first 16 tokens and the command line its
# first 64 ops, dropping the rest unread: a 17th token was never judged (an
# unknown key there passed), and a 65th op was never applied while the patch
# reported success for the ones it saw.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$1"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_graph_nocap.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

# ── 1. A token past the 16th is judged: an unknown key there is rejected ──
APP="$DIR/app.blz"
printf 'fn twice(n: i64) -> i64\n    return n * 2\nend\n\nfn main()\n    println(twice(21))\nend\n' > "$APP"
H=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:twice'][0])")
printf 'fn twice(n: i64) -> i64\n    return n + n\nend\n' > "$DIR/p.blz"
SPEC="replace fn:twice payload=$DIR/p.blz"
for _ in $(seq 1 13); do SPEC="$SPEC expect=$H"; done
SPEC="$SPEC bogus=1"                              # token 17
[ "$(wc -w <<< "$SPEC")" -eq 17 ] || fail "fixture: the op must have 17 tokens"
OUT=$("$BLITZC" graph patch "$APP" --op "$SPEC" 2>&1) && RC=0 || RC=$?
[ "$RC" -ne 0 ] || fail "an op whose 17th token is an unknown key was applied" "$OUT"
grep -q 'unknown key: bogus' <<< "$OUT" || fail "the 17th token was not judged" "$OUT"
grep -q 'return n \* 2' "$APP" || fail "a rejected op changed the file"
# Control: the same op without the bad token applies.
OUT=$("$BLITZC" graph patch "$APP" --op "${SPEC% bogus=1}" 2>&1) || fail "the 16-token op was rejected" "$OUT"
grep -q 'return n + n' "$APP" || fail "the 16-token op did not apply"

# ── 2. Every --op is applied: 70 appended functions, all present ──
APP2="$DIR/many.blz"
printf 'fn main()\n    println(1)\nend\n' > "$APP2"
ARGS=()
for i in $(seq 1 70); do
    printf 'fn extra_%d() -> i64\n    return %d\nend\n' "$i" "$i" > "$DIR/e$i.blz"
    ARGS+=(--op "insert append payload=$DIR/e$i.blz")
done
OUT=$("$BLITZC" graph patch "$APP2" "${ARGS[@]}" 2>&1) || fail "70 appends were rejected" "$OUT"
grep -q '"applied":70' <<< "$OUT" || fail "not every op was applied" "$OUT"
[ "$(grep -c '^fn extra_' "$APP2")" -eq 70 ] || fail "the file does not hold all 70 appended functions"

echo "OK: graph patch reads every token and every --op"
