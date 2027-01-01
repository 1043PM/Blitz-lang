#!/usr/bin/env bash
# Round 19 — end-to-end test for `blitzc graph dump|patch`.
# fanout-worker: heavy — `graph patch` runs the full pipeline and a gcc probe on the whole compiler, so it holds what the self-build holds and more as the compiler grows (tools/fanout.sh)
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# Runs from the repo root, so `std/...` imports and the `lib/` GCC include
# resolve CWD-relative.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$1"
. tools/cflags.sh             # BLZ_CSEM: flags every compile of emitted C carries (CWD = repo root)
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_graph_test.XXXXXX")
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

# ── 1. dump: semantic ids + spans + hashes ──
DUMP=$("$BLITZC" graph dump "$APP")
grep -q '"id":"fn:twice"' <<< "$DUMP"          || fail "dump missing fn:twice"
grep -q '"id":"import:std/math.blz"' <<< "$DUMP" || fail "dump missing import id"
grep -q '"file_hash"' <<< "$DUMP"               || fail "dump missing file_hash"
H=$(echo "$DUMP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:twice'][0])")

# ── 2. happy-path replace: applied, surgical diff, fresh decls in response ──
printf 'fn twice(n: i64) -> i64\n    return n + n\nend\n' > "$DIR/p_good.blz"
cp "$APP" "$DIR/before"
OUT=$("$BLITZC" graph patch "$APP" --op "replace fn:twice expect=$H payload=$DIR/p_good.blz")
grep -q '"success":true' <<< "$OUT"  || fail "valid patch rejected: $OUT"
grep -q '"applied":1' <<< "$OUT"     || fail "applied != 1"
# DEFAULT response is the compact `changed` delta — the touched decl with status + new hash, NOT the full index
grep -q '"changed"' <<< "$OUT"        || fail "default success JSON missing changed delta"
grep -q '"status":"changed"' <<< "$OUT" || fail "changed delta missing status"
grep -q '"decls"' <<< "$OUT"          && fail "default response should NOT carry the full decls index"
echo "$OUT" | python3 -c "import json,sys; d=json.load(sys.stdin); assert [c for c in d['changed'] if c['id']=='fn:twice'], 'fn:twice not in changed'" || fail "changed delta wrong shape: $OUT"
grep -q 'return n + n' "$APP"            || fail "patch not written"
[ "$(diff "$DIR/before" "$APP" | grep -c '^[<>]')" -eq 2 ] || fail "diff not surgical (expected exactly 1 changed line)"

# ── 2b. --with-index opts into the full fresh decls map ──
H1b=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:twice'][0])")
printf 'fn twice(n: i64) -> i64\n    return n + n + 0\nend\n' > "$DIR/p_idx.blz"
OUT=$("$BLITZC" graph patch "$APP" --with-index --op "replace fn:twice expect=$H1b payload=$DIR/p_idx.blz")
grep -q '"decls"' <<< "$OUT"          || fail "--with-index missing full decls map"
grep -q '"changed"' <<< "$OUT"        && fail "--with-index should NOT carry the changed delta"
# reset to the canonical body for the rest of the suite
H1c=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:twice'][0])")
"$BLITZC" graph patch "$APP" --op "replace fn:twice expect=$H1c payload=$DIR/p_good.blz" >/dev/null

# ── 3. stale hash → G001 with current_source, NO current hash, file untouched ──
# EVIDENCE(tour-patch): a stale hash or a failed gate leaves the file untouched, and several ops land together
cp "$APP" "$DIR/snap"
OUT=$("$BLITZC" graph patch "$APP" --op "replace fn:twice expect=$H payload=$DIR/p_good.blz" || true)
grep -q '"code":"G001"' <<< "$OUT"      || fail "stale hash not G001: $OUT"
grep -q '"current_source"' <<< "$OUT"    || fail "G001 missing current_source"
diff -q "$APP" "$DIR/snap" >/dev/null       || fail "G001 modified the file"

# ── 4. gate rejection (undeclared fn → GCC backstop), file untouched, lock cleaned ──
H2=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:twice'][0])")
printf 'fn twice(n: i64) -> i64\n    return undeclared_helper(n)\nend\n' > "$DIR/p_bad.blz"
OUT=$("$BLITZC" graph patch "$APP" --op "replace fn:twice expect=$H2 payload=$DIR/p_bad.blz" || true)
grep -q '"success":false' <<< "$OUT"    || fail "gate accepted an undeclared fn call"
diff -q "$APP" "$DIR/snap" >/dev/null       || fail "rejected patch modified the file"
[ ! -f "$APP.tmp~" ]                        || fail "lock leaked after gate rejection"

# ── 4b. a patch the verifier refuses (a state with no way out), file untouched ──
printf '\nmachine Door\n    state Open\n    state Stuck\n    state Off terminal\n    on jam: Open -> Stuck\n    on shut: Open -> Off\nend\n' > "$DIR/p_stuck.blz"
OUT=$("$BLITZC" graph patch "$APP" --op "insert after=fn:twice payload=$DIR/p_stuck.blz" || true)
grep -q '"phase":"verify"' <<< "$OUT"    || fail "a machine that cannot finish was not refused by the verifier: $OUT"
diff -q "$APP" "$DIR/snap" >/dev/null       || fail "a patch the verifier refused modified the file"

# ── 5. unknown id → G002 with same-kind hints ──
OUT=$("$BLITZC" graph patch "$APP" --op "replace fn:nope expect=$H2 payload=$DIR/p_good.blz" || true)
grep -q '"code":"G002"' <<< "$OUT"      || fail "unknown id not G002"
grep -q 'fn:twice' <<< "$OUT"            || fail "G002 missing same-kind hints"

# ── 6. multi-op transaction: replace + insert that only verify TOGETHER ──
printf 'fn twice(n: i64) -> i64\n    return helper(n)\nend\n' > "$DIR/p_call.blz"
printf '\nfn helper(n: i64) -> i64\n    return n + n\nend\n' > "$DIR/p_help.blz"
OUT=$("$BLITZC" graph patch "$APP" --op "replace fn:twice expect=$H2 payload=$DIR/p_call.blz" --op "insert after=fn:twice payload=$DIR/p_help.blz")
grep -q '"applied":2' <<< "$OUT"        || fail "multi-op transaction failed: $OUT"
grep -q 'fn helper' "$APP"                  || fail "insert not applied"

# ── 7. dry-run: success reported, nothing written, lock cleaned ──
H3=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:helper'][0])")
cp "$APP" "$DIR/snap2"
printf 'fn helper(n: i64) -> i64\n    return n * 2\nend\n' > "$DIR/p_dry.blz"
OUT=$("$BLITZC" graph patch "$APP" --dry-run --op "replace fn:helper expect=$H3 payload=$DIR/p_dry.blz")
grep -q '"dry_run":true' <<< "$OUT"     || fail "dry-run flag not reported"
diff -q "$APP" "$DIR/snap2" >/dev/null      || fail "dry-run wrote to the file"
[ ! -f "$APP.tmp~" ]                        || fail "lock leaked after dry-run"

# ── 7b. dry-run releases the lock BEFORE emitting JSON. stdout is unbuffered,
#        so a consumer that stops reading (head -c 1) SIGPIPE-kills the process
#        mid-emission and the deferred cleanup never runs — the release must
#        precede the first output byte, or the next patch G008s for 300 s.
#        Two consecutive dry-runs must both succeed even under such a consumer.
"$BLITZC" graph patch "$APP" --dry-run --op "replace fn:helper expect=$H3 payload=$DIR/p_dry.blz" | head -c 1 >/dev/null || true
[ ! -f "$APP.tmp~" ]                        || fail "lock leaked after truncated-pipe dry-run"
OUT=$("$BLITZC" graph patch "$APP" --dry-run --op "replace fn:helper expect=$H3 payload=$DIR/p_dry.blz")
grep -q '"success":true' <<< "$OUT"     || fail "second consecutive dry-run failed: $OUT"

# ── 7c. failure JSON under a truncating consumer: the patch run ignores
#        SIGPIPE, so error emission to a dead pipe fails with EPIPE instead of
#        killing the process — the deferred lock cleanup still runs. G010 fires
#        after the (slow) gate, so the consumer is long gone by emission time.
"$BLITZC" graph patch "$APP" --dry-run --strict-docs --op "replace fn:helper expect=$H3 payload=$DIR/p_dry.blz" | head -c 1 >/dev/null || true
[ ! -f "$APP.tmp~" ]                        || fail "lock leaked after truncated-pipe failure"
OUT=$("$BLITZC" graph patch "$APP" --dry-run --op "replace fn:helper expect=$H3 payload=$DIR/p_dry.blz")
grep -q '"success":true' <<< "$OUT"     || fail "patch after truncated-pipe failure blocked"

# ── 8. lock contention → G008 (and a live foreign lock is NOT deleted) ──
touch "$APP.tmp~"
OUT=$("$BLITZC" graph patch "$APP" --op "replace fn:helper expect=$H3 payload=$DIR/p_dry.blz" || true)
grep -q '"code":"G008"' <<< "$OUT"      || fail "lock contention not G008"
[ -f "$APP.tmp~" ]                          || fail "foreign lock was deleted"
rm -f "$APP.tmp~"

# ── 9. api mode: graph_dump + graph_patch via plan file ──
H4=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:helper'][0])")
printf '# round 19 plan\nreplace fn:helper expect=%s payload=%s\n' "$H4" "$DIR/p_dry.blz" > "$DIR/plan.txt"
OUT=$(printf '{"mode": "graph_dump", "source": "%s"}\n{"mode": "graph_patch", "source": "%s", "plan": "%s"}\n' "$APP" "$APP" "$DIR/plan.txt" | "$BLITZC" api)
grep -q '"decls"' <<< "$(head -n 1 <<< "$OUT")"     || fail "api graph_dump missing decls"
grep -q '"applied":1' <<< "$(tail -n 1 <<< "$OUT")" || fail "api graph_patch failed: $OUT"
grep -q 'return n \* 2' "$APP"              || fail "api plan patch not written"

# ── 10. the patched file still builds and runs ──
"$BLITZC" run "$APP" "$DIR/out.c" >/dev/null || fail "patched file does not compile"
gcc $BLZ_CSEM -I lib "$DIR/out.c" -o "$DIR/out.exe" -O0 -w || fail "patched file fails GCC"
RES=$("$DIR/out.exe")
[ "$RES" = "42" ] || fail "patched program output wrong: $RES"

# ── 11. doc-presence gate: undocumented fn payload warns by default, fails --strict-docs ──
H5=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:helper'][0])")
printf 'fn helper(n: i64) -> i64\n    return n * 2\nend\n' > "$DIR/p_nodoc.blz"
OUT=$("$BLITZC" graph patch "$APP" --op "replace fn:helper expect=$H5 payload=$DIR/p_nodoc.blz" --dry-run)
grep -q '"doc_warnings":\[0\]' <<< "$OUT" || fail "undocumented payload missing doc_warnings"
OUT=$("$BLITZC" graph patch "$APP" --op "replace fn:helper expect=$H5 payload=$DIR/p_nodoc.blz" --dry-run --strict-docs) || true
grep -q '"code":"G010"' <<< "$OUT"       || fail "strict-docs did not fail with G010"
printf '@doc(purpose: "Doubles n.")\nfn helper(n: i64) -> i64\n    return n * 2\nend\n' > "$DIR/p_doc.blz"
OUT=$("$BLITZC" graph patch "$APP" --op "replace fn:helper expect=$H5 payload=$DIR/p_doc.blz" --dry-run --strict-docs)
grep -q '"doc_warnings":\[\]' <<< "$OUT"  || fail "documented payload should have empty doc_warnings"

# ── 12. per-op attribution: a default-mode gate failure names the culprit op ──
H6=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:helper'][0])")
H7=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:twice'][0])")
printf '@doc(purpose: "Doubles n.")\nfn helper(n: i64) -> i64\n    return n * 2\nend\n' > "$DIR/p_ok12.blz"
printf '@doc(purpose: "Doubles n.")\nfn twice(n: i64) -> i64\n    return nonexistent_var + n\nend\n' > "$DIR/p_bad12.blz"
OUT=$("$BLITZC" graph patch "$APP" --dry-run --op "replace fn:helper expect=$H6 payload=$DIR/p_ok12.blz" --op "replace fn:twice expect=$H7 payload=$DIR/p_bad12.blz" || true)
echo "$OUT" | python3 -c "
import json,sys
d=json.load(sys.stdin)
assert d['success'] is False
assert all('op' in e for e in d['errors']), 'gate error missing op attribution'
assert d['errors'][0]['op'] == 1, 'culprit should be op 1, got %r' % d['errors'][0]['op']
" || fail "per-op attribution wrong: $OUT"

# ── 13. --partial: the good op lands, the bad op is rejected with proof, rc 0 ──
cp "$APP" "$DIR/snap13"
OUT=$("$BLITZC" graph patch "$APP" --partial --op "replace fn:helper expect=$H6 payload=$DIR/p_ok12.blz" --op "replace fn:twice expect=$H7 payload=$DIR/p_bad12.blz")
echo "$OUT" | python3 -c "
import json,sys
d=json.load(sys.stdin)
assert d['success'] is True and d['applied'] == 1 and d['partial'] is True
st={o['op']: o['status'] for o in d['ops']}
assert st == {0: 'applied', 1: 'rejected'}, st
rej=[o for o in d['ops'] if o['op']==1][0]
assert rej['errors'] and rej['errors'][0]['op'] == 1, 'rejected op missing its error proof'
" || fail "--partial verdicts wrong: $OUT"
diff -q "$APP" "$DIR/snap13" >/dev/null && fail "--partial did not write the good op"
grep -q 'return nonexistent_var' "$APP" && fail "--partial wrote the BAD op"

# ── 14. --partial conflict: two inserts of the same helper — first wins, second skipped ──
printf '@doc(purpose: "A")\nfn dup_h(n: i64) -> i64\n    return n + 1\nend\n' > "$DIR/p_dupA.blz"
printf '@doc(purpose: "B")\nfn dup_h(n: i64) -> i64\n    return n + 2\nend\n' > "$DIR/p_dupB.blz"
OUT=$("$BLITZC" graph patch "$APP" --partial --op "insert after=fn:helper payload=$DIR/p_dupA.blz" --op "insert after=fn:helper payload=$DIR/p_dupB.blz")
echo "$OUT" | python3 -c "
import json,sys
d=json.load(sys.stdin)
st={o['op']: o['status'] for o in d['ops']}
assert st == {0: 'applied', 1: 'skipped_conflict'}, st
" || fail "--partial conflict verdicts wrong: $OUT"
grep -q 'return n + 1' "$APP" || fail "conflict winner not written"
grep -q 'return n + 2' "$APP" && fail "conflict loser was written"

# ── 15. --partial with EVERY op bad: nothing lands, success false, rc 1 ──
H8=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:twice'][0])")
cp "$APP" "$DIR/snap15"
set +e
OUT=$("$BLITZC" graph patch "$APP" --partial --op "replace fn:twice expect=$H8 payload=$DIR/p_bad12.blz")
RC=$?
set -e
[ "$RC" -ne 0 ] || fail "--partial all-bad should exit nonzero"
echo "$OUT" | python3 -c "
import json,sys
d=json.load(sys.stdin)
assert d['success'] is False and d['applied'] == 0
assert d['ops'][0]['status'] == 'rejected'
" || fail "--partial all-bad shape wrong: $OUT"
diff -q "$APP" "$DIR/snap15" >/dev/null || fail "--partial all-bad modified the file"
[ ! -f "$APP.tmp~" ]                     || fail "lock leaked after --partial all-bad"

# ── 16. --partial + --strict-docs: undocumented op rejected per-op (phase docs), documented op lands ──
H9=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:helper'][0])")
printf 'fn helper(n: i64) -> i64\n    return n * 2\nend\n' > "$DIR/p_nodoc16.blz"
printf '@doc(purpose: "Doubles n, documented.")\nfn twice(n: i64) -> i64\n    return n + n\nend\n' > "$DIR/p_doc16.blz"
H10=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:twice'][0])")
OUT=$("$BLITZC" graph patch "$APP" --partial --strict-docs --op "replace fn:helper expect=$H9 payload=$DIR/p_nodoc16.blz" --op "replace fn:twice expect=$H10 payload=$DIR/p_doc16.blz")
echo "$OUT" | python3 -c "
import json,sys
d=json.load(sys.stdin)
st={o['op']: o['status'] for o in d['ops']}
assert st == {0: 'rejected', 1: 'applied'}, st
rej=[o for o in d['ops'] if o['op']==0][0]
assert rej['phase'] == 'docs' and rej['errors'][0]['code'] == 'G010', rej
" || fail "--partial --strict-docs verdicts wrong: $OUT"

# ── 17. --partial precondition rejection is per-op: stale hash rejects ONE op, the other lands ──
H11=$("$BLITZC" graph dump "$APP" | python3 -c "import json,sys; print([d['hash'] for d in json.load(sys.stdin)['decls'] if d['id']=='fn:helper'][0])")
OUT=$("$BLITZC" graph patch "$APP" --partial --op "replace fn:twice expect=deadbeefdeadbeef payload=$DIR/p_doc16.blz" --op "replace fn:helper expect=$H11 payload=$DIR/p_ok12.blz")
echo "$OUT" | python3 -c "
import json,sys
d=json.load(sys.stdin)
st={o['op']: o['status'] for o in d['ops']}
assert st == {0: 'rejected', 1: 'applied'}, st
rej=[o for o in d['ops'] if o['op']==0][0]
assert rej['errors'][0]['code'] == 'G001', rej
" || fail "--partial stale-hash verdicts wrong: $OUT"

# ── 18. the file still builds after the partial-mode sequence ──
"$BLITZC" run "$APP" "$DIR/out18.c" >/dev/null || fail "file broken after partial sequence"

# ── 19. The precondition codes G009, G006, G005, G003, G004, G011 and G007,
#        and G012 for a patch that leaves a broken file broken, are
#        test/api_test_graph_preconditions.sh.

# ── A FRAGMENT verifies STANDALONE ────────────────────────────────────────────
# A file sees the prelude and its OWN imports, nothing its importer imports, so
# it means the same thing in every program — and the gate, which compiles the
# target alone, is complete for it. A src/ fragment imports its host like any
# other file it names, and the host's import of it back is only an edge: the
# candidate is the one copy parsed. This used to need a host-rooted fallback,
# because a fragment's symbols came from whatever imported it.
# `graph patch` takes a lock file BESIDE its target, even under --dry-run, so
# patching the checkout's own src/ file would make two concurrent runs of this
# test (two worktrees, or a gate running it twice) fail each other with G008.
# The fragment is exercised in a private tree under $DIR instead: a copy of
# src/ and std/ plus a link to the lib/ it imports, with the compiler run from
# there so every CWD-relative `import "src/..."` lands on the copy. std/ is a
# copy, not a link: the compiler's own source is the src/ beside the std/ the
# compile reads (LcUnkept_compiler_source), and a link resolves to the checkout's.
REPO_ROOT="$PWD"
TREE="$DIR/tree"
mkdir -p "$TREE"
cp -r "$REPO_ROOT/src" "$TREE/src"
cp -r "$REPO_ROOT/std" "$TREE/std"
ln -s "$REPO_ROOT/lib" "$TREE/lib"
BLITZC_ABS=$(realpath "$BLITZC")
cd "$TREE"; export BLITZ_HOME="$TREE"
BLZC_SH="$REPO_ROOT/tools/blzc.sh"
FRAG="src/codegen_typeresolve.blz"
FFN="CodeGen_expr_is_result"
[ -f "$FRAG" ] || fail "fragment fixture $FRAG is gone — point this case at another src/ fragment"
read -r FH FL FE < <("$BLZC_SH" "$BLITZC_ABS" graph dump "$FRAG" 2>/dev/null | python3 -c "
import json,sys
try:
    x=[x for x in json.load(sys.stdin)['decls'] if x['id']=='fn:$FFN'][0]
    print(x['hash'], x['line'], x['end_line'])
except Exception: print('')
" || echo "") || true
[ -n "${FH:-}" ] || fail "fn:$FFN not found in $FRAG — point this case at another fragment fn"

# (a) a byte-identical no-op replace SUCCEEDS on the fragment alone
sed -n "${FL},${FE}p" "$FRAG" > "$DIR/frag_noop.blz"
OUT=$("$BLZC_SH" "$BLITZC_ABS" graph patch "$FRAG" --op "replace fn:$FFN expect=$FH payload=$DIR/frag_noop.blz" --dry-run 2>&1 || true)
grep -q '"success":true' <<< "$OUT" || fail "fragment no-op rejected standalone: $OUT"

# (b) …and a BROKEN candidate is caught, attributed to the fragment's own line,
#     as exactly ONE diagnostic — its imports (the host included) add none, and
#     the disk copy of the fragment is not parsed beside the candidate.
printf 'fn %s(cg: *CodeGen, node: *ASTNode) -> bool\n    if node == null return false end\n    graph_probe_undefined()\n    return false\nend\n' "$FFN" > "$DIR/frag_bad.blz"
OUT=$("$BLZC_SH" "$BLITZC_ABS" graph patch "$FRAG" --op "replace fn:$FFN expect=$FH payload=$DIR/frag_bad.blz" --dry-run 2>&1 || true)
grep -q '"success":false' <<< "$OUT"            || fail "broken fragment patch accepted: $OUT"
grep -q 'graph_probe_undefined' <<< "$OUT"     || fail "broken fragment patch not attributed: $OUT"
grep -q '"code":"G012"' <<< "$OUT"               && fail "fragment baseline failed standalone (G012): $OUT"
N=$(echo "$OUT" | grep -o '"id":"g_sem_' | wc -l)
[ "$N" -eq 1 ] || fail "fragment patch reported $N diagnostics, expected the one it caused: $OUT"
# …carrying the code it was reported with: the stage is the document's
# `phase`, never a code of its own.
grep -q '"code":"E_UNKNOWN_FN"' <<< "$OUT"     || fail "fragment patch diagnostic not coded E_UNKNOWN_FN: $OUT"

# Back at the checkout: the private copy took the lock, the real file did not.
cd "$REPO_ROOT"; export BLITZ_HOME="$REPO_ROOT"
[ ! -f "$FRAG.tmp~" ] || fail "a lock was left beside the checkout's own $FRAG"

# Terminal invariant: no code path above may leave the lock behind.
[ ! -f "$APP.tmp~" ]                        || fail "lock leaked by the end of the suite"

echo "all graph protocol checks passed"
exit 0
