#!/usr/bin/env bash
# blitz-fleet orchestrator self-test — deterministic, no LLM, no network.
# Runs the stats example with chaos_worker.sh (mode payload broken on round 1,
# fixed on round 2) and asserts the full SGPS loop:
#   round 1: median+range applied, mode rejected (a `while` parse error) — convoy avoided
#   round 2: mode applied with the SAME expect hash; acceptance check passes
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
FLEET="$HERE/../blitz_fleet.py"
EXAMPLE="$HERE/../examples/stats"

DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_fleet_selftest.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
cp "$EXAMPLE/stats.blz" "$DIR/"
python3 - "$EXAMPLE/manifest.json" "$DIR/manifest.json" "$HERE/chaos_worker.sh" <<'EOF'
import json, sys
m = json.load(open(sys.argv[1]))
m["worker_cmd"] = ["bash", sys.argv[3]]
json.dump(m, open(sys.argv[2], "w"))
EOF

fail() { echo "FAIL: $1"; exit 1; }

OUT=$(cd "$DIR" && python3 "$FLEET" manifest.json) || fail "fleet exited nonzero: $OUT"
echo "$OUT" | python3 -c "
import json, sys
d = json.load(sys.stdin)
assert d['success'] is True, d
assert d['rounds'] == 2, f'expected 2 rounds, got {d[\"rounds\"]}'
r1, r2 = d['timings']
assert r1['verdicts']['fn:stats_mode'] == 'rejected', r1
assert r1['verdicts']['fn:stats_median'] == 'applied', r1
assert r1['verdicts']['fn:stats_range'] == 'applied', r1
assert r2['verdicts'] == {'fn:stats_mode': 'applied'}, r2
assert d['check_passed'] is True, d
" || fail "summary shape wrong: $OUT"

RUN_DIR=$(echo "$OUT" | python3 -c "import json,sys; print(json.load(sys.stdin)['run_dir'])")
grep -q 'while' "$RUN_DIR/round2/fn_stats_mode.prompt.txt" \
    || fail "round-2 feedback prompt does not carry the while parse diagnostic"
grep -q 'MERGE GATE VERDICT: rejected' "$RUN_DIR/round2/fn_stats_mode.prompt.txt" \
    || fail "round-2 prompt missing the rejection header"

echo "fleet selftest: all checks passed"
