#!/usr/bin/env bash
# `blitzc graph patch` refuses a request it cannot carry out, each refusal by
# its code (src/graph.blz): G009 no op or a malformed one, G006 a payload that
# is not there, G005 two ops on one declaration, G003 an ambiguous id, G004 a
# target that does not parse, G011 no scratch folder to compile in, G007 a
# splice that would take a same-line neighbour, and G012 when a patch leaves a
# broken file broken. G001/G002/G008/G010, and what a patch DOES, are
# test/api_test_graph.sh.
#
# These seven had no coverage anywhere once — the code existed and nothing
# proved it fired, so a refactor could have stopped rejecting the malformed
# input each names. They sit apart from api_test_graph.sh because each refusal
# is reached in well under a second here, and a code's check, disabled, is
# shown live by the first test that fails without it
# (tools/verifier_ablation.py): that costs the test's run up to its assertion,
# which in the protocol walk-through is most of it.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# Runs from the repo root, so `std/...` imports resolve CWD-relative.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$1"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_graph_pre.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

APP="$DIR/app.blz"
cat > "$APP" <<'EOF'
import "std/math.blz"

fn twice(n: i64) -> i64
    return n * 2
end

fn main()
    println(twice(abs(21)))
end
EOF

fail() { echo "FAIL: $1"; exit 1; }

# G009 — no --op at all, and a malformed opspec.
OUT=$("$BLITZC" graph patch "$APP" 2>&1 || true)
grep -q '"code":"G009"' <<< "$OUT"      || fail "missing --op not G009: $OUT"
OUT=$("$BLITZC" graph patch "$APP" --op "this is not an opspec" 2>&1 || true)
grep -q '"code":"G009"' <<< "$OUT"      || fail "malformed opspec not G009: $OUT"

# G006 — payload file does not exist.
H19=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:twice'][0])")
OUT=$("$BLITZC" graph patch "$APP" --op "replace fn:twice expect=$H19 payload=$DIR/does_not_exist.blz" 2>&1 || true)
grep -q '"code":"G006"' <<< "$OUT"      || fail "missing payload not G006: $OUT"

# G005 — two ops aimed at the same decl (at most one destructive op per target).
printf 'fn twice(n: i64) -> i64\n    return n + n\nend\n' > "$DIR/p19.blz"
OUT=$("$BLITZC" graph patch "$APP" \
        --op "replace fn:twice expect=$H19 payload=$DIR/p19.blz" \
        --op "delete fn:twice expect=$H19" 2>&1 || true)
grep -q '"code":"G005"' <<< "$OUT"      || fail "duplicate target not G005: $OUT"

# G003 — the target file declares the same id twice, so the id is ambiguous.
DUP="$DIR/dup.blz"
printf 'fn dup(n: i64) -> i64\n    return n\nend\n\nfn dup(n: i64) -> i64\n    return n + 1\nend\n\nfn main()\n    println(dup(1))\nend\n' > "$DUP"
OUT=$("$BLITZC" graph patch "$DUP" --op "delete fn:dup expect=0000000000000000" 2>&1 || true)
grep -q '"code":"G003"' <<< "$OUT"      || fail "duplicate decl id not G003: $OUT"

# G004 — the target file does not parse, so no index can be built.
BROKEN="$DIR/unparsed.blz"
printf 'fn oops(\n' > "$BROKEN"
OUT=$("$BLITZC" graph patch "$BROKEN" --op "delete fn:oops expect=0000000000000000" 2>&1 || true)
grep -q '"code":"G004"' <<< "$OUT"      || fail "unparseable target not G004: $OUT"
# `graph dump` of the same file lists the parse errors themselves: the stage is
# `phase`, and each entry carries the code its message reports, not G004.
OUT=$("$BLITZC" graph dump "$BROKEN" 2>&1 || true)
jq -e '.success == false and .phase == "parse" and (.errors | length) > 0
       and all(.errors[]; .code == "E_SYNTAX" and (.message | startswith("E_SYNTAX:")))' <<< "$OUT" > /dev/null \
    || fail "graph dump parse errors not coded with their own codes: $OUT"

# No shell runs the gcc gate, so a path that a shell would split is one like any
# other: the source's, and the scratch file's, which lives under $TMPDIR.
META="$DIR/me\$ta;rm.blz"
cp "$APP" "$META"
OUT=$("$BLITZC" graph patch "$META" --dry-run --op "replace fn:twice expect=$H19 payload=$DIR/p19.blz" 2>&1 || true)
grep -q '"success":true' <<< "$OUT"  || fail "a source path with shell metacharacters was refused: $OUT"
METADIR="$DIR/me\$tadir; rm 'q"
mkdir -p "$METADIR"
OUT=$(TMPDIR="$METADIR" "$BLITZC" graph patch "$APP" --dry-run --op "replace fn:twice expect=$H19 payload=$DIR/p19.blz" 2>&1 || true)
grep -q '"success":true' <<< "$OUT"  || fail "a scratch path with shell metacharacters was refused: $OUT"

# G011 — nowhere to write the C that the gcc gate compiles.
OUT=$(TMPDIR="$DIR/no_such_dir" "$BLITZC" graph patch "$APP" --dry-run --op "replace fn:twice expect=$H19 payload=$DIR/p19.blz" 2>&1 || true)
grep -q '"code":"G011"' <<< "$OUT"  || fail "a scratch folder that is not there is not G011: $OUT"

# G007 — line-grain splice must not destroy a same-line neighbour. Two decls
# share one physical line, so replacing either would take the other with it.
SAME="$DIR/sameline.blz"
# The fixture really puts both on line 1: an earlier one wrote them on two lines
# and accepted a successful patch as "vacuous", so G007 was never reported by
# any test (tools/verifier_ablation.py --gate found it).
printf 'fn a() -> i64 return 1 end fn b() -> i64 return 2 end\nfn main() println(a() + b()) end\n' > "$SAME"
SH=$("$BLITZC" graph dump "$SAME" 2>/dev/null | python3 -c "
import json,sys
d=json.load(sys.stdin)
print([x['hash'] for x in d['decls'] if x['id']=='fn:a'][0])
") || fail "graph dump of the same-line fixture failed"
printf 'fn a() -> i64\n    return 11\nend\n' > "$DIR/p_a.blz"
OUT=$("$BLITZC" graph patch "$SAME" --op "replace fn:a expect=$SH payload=$DIR/p_a.blz" 2>&1 || true)
grep -q '"code":"G007"' <<< "$OUT" || fail "same-line neighbour not G007: $OUT"

# ── A BROKEN file stays patchable; G012 only when the patch does not fix it ───
# The baseline check exists to EXPLAIN a failure, never to refuse outright: a
# patch may be the fix. So the candidate is judged on its own result first, and
# the baseline only decides how a FAILURE is reported.
cat > "$DIR/broken.blz" <<'BEOF'
fn helper() -> i64
    return does_not_exist()
end
fn main()
    println(helper())
end
BEOF
BH=$("$BLITZC" graph dump "$DIR/broken.blz" 2>/dev/null | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    print([x['hash'] for x in d['decls'] if x['id']=='fn:helper'][0])
except Exception: print('')
" || echo "")
[ -n "$BH" ] || fail "graph dump of the broken fixture lists no fn:helper"
# (a) the patch FIXES it — must be accepted
printf 'fn helper() -> i64\n    return 42\nend\n' > "$DIR/fix.blz"
OUT=$("$BLITZC" graph patch "$DIR/broken.blz" --op "replace fn:helper expect=$BH payload=$DIR/fix.blz" --dry-run 2>&1 || true)
grep -q '"success":true' <<< "$OUT" || fail "a patch that repairs a broken file was refused: $OUT"

# (b) the patch does NOT fix it — G012, so the errors are not blamed on the edit
printf 'fn helper() -> i64\n    return still_broken()\nend\n' > "$DIR/nofix.blz"
OUT=$("$BLITZC" graph patch "$DIR/broken.blz" --op "replace fn:helper expect=$BH payload=$DIR/nofix.blz" --dry-run 2>&1 || true)
grep -q '"code":"G012"' <<< "$OUT" || fail "unfixed broken file not G012: $OUT"
grep -q 'may be pre-existing' <<< "$OUT" || fail "G012 does not disclaim the ops: $OUT"

# No path above may leave a lock behind.
for f in "$APP" "$DUP" "$SAME" "$DIR/broken.blz"; do
    [ ! -f "$f.tmp~" ] || fail "lock leaked beside $f"
done

echo "all graph precondition checks passed"
exit 0
