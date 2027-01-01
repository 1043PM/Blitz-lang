#!/usr/bin/env bash
# Round 24 — end-to-end test for the native `blitzc fleet` SGPS orchestrator.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# Deterministic and offline: the worker is selftest/chaos_worker.sh (no LLM),
# which emits a broken `while` payload for fn:stats_mode on round 1 and the
# `for` fix on round 2 — exercising the full loop: parallel fan-out → one
# --partial merge → rejected-with-proof → feedback prompt → retry → applied.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC=$(realpath "$1")
ROOT=$(pwd)
. "$ROOT/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_fleet_test.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

fail() { echo "FAIL: $1"; exit 1; }

cp "$ROOT/tools/fleet/examples/stats/stats.blz" "$DIR/"
python3 - "$ROOT/tools/fleet/examples/stats/manifest.json" "$DIR/manifest.json" \
          "$ROOT/tools/fleet/selftest/chaos_worker.sh" "$BLITZC" "$ROOT" <<'EOF'
import json, sys
m = json.load(open(sys.argv[1]))
m["worker_cmd"] = ["bash", sys.argv[3]]
# Point the convergence check at THIS checkout's driver. The shipped manifest
# says `blz`, which a PATH lookup resolves to whatever install the developer
# happens to have, so the test could pass or fail on an unrelated tree. The
# driver (not the raw compiler) is the right target: the check expects the
# program's OUTPUT, and only the driver compiles-and-runs.
m["check"]["cmd"] = [sys.argv[5] + "/blitz.sh"] + m["check"]["cmd"][1:]
json.dump(m, open(sys.argv[2], "w"))
EOF

# ── 1. converge in 2 rounds with per-round verdicts ──
OUT=$(cd "$DIR" && BLITZ_HOME="$ROOT" "$BLITZC" fleet manifest.json) \
    || fail "fleet exited nonzero: $OUT"
echo "$OUT" | python3 -c "
import json, sys
d = json.load(sys.stdin)
assert d['success'] is True, d
assert d['rounds'] == 2, d
r1, r2 = d['timings']
assert r1['verdicts'] == {'fn:stats_median': 'applied',
                          'fn:stats_mode': 'rejected',
                          'fn:stats_range': 'applied'}, r1
assert r2['verdicts'] == {'fn:stats_mode': 'applied'}, r2
assert d['check_passed'] is True, d
assert d['unresolved'] == [], d
" || fail "summary shape wrong: $OUT"

# ── 2. the merged file is real: no while survived, program output correct ──
grep -q 'while' "$DIR/stats.blz" && fail "broken round-1 payload leaked into the file"
RES=$(cd "$ROOT" && "$BLITZC" run "$DIR/stats.blz" "$DIR/out.c" >/dev/null \
      && gcc $BLZ_CSEM -I lib "$DIR/out.c" -o "$DIR/out.exe" -O0 -w -lm && "$DIR/out.exe" | tr '\n' ' ')
[ "$RES" = "5 3 6 " ] || fail "program output wrong: '$RES'"

# ── 3. audit trail persisted: prompts, payloads, merge responses per round ──
RUN_DIR=$(echo "$OUT" | python3 -c "import json,sys; print(json.load(sys.stdin)['run_dir'])")
[ -f "$DIR/${RUN_DIR#./}/round1_fn_stats_mode.prompt.txt" ] || fail "round-1 prompt not persisted"
[ -f "$DIR/${RUN_DIR#./}/round1_merge.json" ]               || fail "round-1 merge response not persisted"
grep -q 'MERGE GATE VERDICT: rejected' "$DIR/${RUN_DIR#./}/round2_fn_stats_mode.prompt.txt" \
    || fail "round-2 prompt missing the rejection feedback"
grep -q 'while' "$DIR/${RUN_DIR#./}/round2_fn_stats_mode.prompt.txt" \
    || fail "round-2 prompt missing the while parse diagnostic"

# ── 4. all-bad manifest: rc 2, unresolved listed, target untouched ──
cp "$ROOT/tools/fleet/examples/stats/stats.blz" "$DIR/stats2.blz"
cat > "$DIR/badworker.sh" <<'EOF'
#!/usr/bin/env bash
cat > /dev/null
echo "this is not blitz code at all ("
EOF
chmod +x "$DIR/badworker.sh"
python3 - "$DIR/manifest.json" "$DIR/manifest2.json" "$DIR/badworker.sh" <<'EOF'
import json, sys
m = json.load(open(sys.argv[1]))
m["file"] = "stats2.blz"
m["worker_cmd"] = ["bash", sys.argv[3]]
m["max_rounds"] = 2
json.dump(m, open(sys.argv[2], "w"))
EOF
cp "$DIR/stats2.blz" "$DIR/snap2"
set +e
OUT2=$(cd "$DIR" && BLITZ_HOME="$ROOT" "$BLITZC" fleet manifest2.json)
RC2=$?
set -e
[ "$RC2" -eq 2 ] || fail "all-bad fleet should exit 2, got $RC2"
echo "$OUT2" | python3 -c "
import json, sys
d = json.load(sys.stdin)
assert d['success'] is False and len(d['unresolved']) == 3, d
" || fail "all-bad summary wrong: $OUT2"
diff -q "$DIR/stats2.blz" "$DIR/snap2" >/dev/null || fail "all-bad fleet modified the target"

echo "all fleet orchestrator checks passed"
exit 0
