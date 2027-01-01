#!/usr/bin/env bash
# A `graph` command that stops because its input does not parse or typecheck
# reports the diagnostics that stopped it; a prelude that does not load is
# reported alone.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
#
# WHY THIS FILE EXISTS
#   `graph query` answered {"error":"parse failed"} / "typecheck failed" and
#   `graph surface` "<file> does not parse", with no code and no message, so an
#   agent could not tell a missing prelude (an environment problem: set
#   BLITZ_HOME) from a mistake in its file (#374). And after E_PRELUDE_MISSING
#   the parser went on into the file and reported a false E_TOPLEVEL_STATEMENT
#   on a line inside `fn main()`. Each command and each failure stage is
#   asserted on its own, with the JSON commands read as JSON.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
export BLITZC
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_graph_diagnostics.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && echo "$2"; exit 1; }

# ── 1. no std/ anywhere: E_PRELUDE_MISSING, alone, from every command ──
mkdir -p "$DIR/nostd"
cat > "$DIR/nostd/h.blz" <<'EOF'
fn main()
    println("hi")
end
EOF
cd "$DIR/nostd"
set +e
Q=$(BLITZ_HOME="$PWD" "$BLITZC" graph query h.blz effects main); QRC=$?
SF=$(BLITZ_HOME="$PWD" "$BLITZC" graph surface h.blz 2>&1); SRC=$?
RUN=$(BLITZ_HOME="$PWD" "$BLITZC" run h.blz h.c 2>&1); RRC=$?
set -e
[ $QRC -ne 0 ] || fail "graph query exited 0 without a prelude" "$Q"
[ $SRC -ne 0 ] || fail "graph surface exited 0 without a prelude" "$SF"
[ $RRC -ne 0 ] || fail "the compiler exited 0 without a prelude" "$RUN"
python3 - "$Q" <<'PY' || fail "graph query's report of a missing prelude" "$Q"
import json, sys
d = json.loads(sys.argv[1])
assert d["success"] is False and d["phase"] == "syntax", d
codes = [e["code"] for e in d["errors"]]
assert codes == ["E_PRELUDE_MISSING"], codes
PY
for out in "$SF" "$RUN"; do
    grep -q 'E_PRELUDE_MISSING' <<< "$out" || fail "a text command dropped E_PRELUDE_MISSING" "$out"
    grep -q 'E_TOPLEVEL_STATEMENT' <<< "$out" && fail "a false E_TOPLEVEL_STATEMENT follows the prelude failure" "$out"
done
[ "$(grep -c 'Error at' <<< "$RUN")" -eq 1 ] || fail "the prelude failure is not reported alone" "$RUN"
cd - > /dev/null

# ── 2. with the prelude: a syntax error and a type error, each by its code ──
cat > "$DIR/syn.blz" <<'EOF'
fn main()
    match 1
        1 => println("one")
    end
end
EOF
cat > "$DIR/sem.blz" <<'EOF'
pub fn f() -> i64
    return no_such_function(1)
end

fn main()
    println(f())
end
EOF
python3 - "$DIR" <<'PY' || fail "graph query's report of a file that does not parse or typecheck"
import json, os, subprocess, sys
d = sys.argv[1]
def q(f):
    r = subprocess.run([os.environ["BLITZC"], "graph", "query", os.path.join(d, f), "effects", "main"],
                       capture_output=True, text=True)
    assert r.returncode != 0, r.stdout
    return json.loads(r.stdout)
s = q("syn.blz")
assert s["phase"] == "syntax" and s["errors"], s
assert all(e["code"].startswith("E_") and e["message"] and e["line"] > 0 for e in s["errors"]), s
t = q("sem.blz")
assert t["phase"] == "typecheck", t
assert [e["code"] for e in t["errors"]] == ["E_UNKNOWN_FN"], t
assert t["errors"][0]["line"] == 2, t
PY
set +e
SS=$("$BLITZC" graph surface "$DIR/syn.blz" 2>&1); SSRC=$?
set -e
[ $SSRC -ne 0 ] || fail "graph surface exited 0 on a file that does not parse" "$SS"
CODE=$("$BLITZC" graph dump "$DIR/syn.blz" | python3 -c 'import json,sys; print(json.load(sys.stdin)["errors"][0]["code"])' || true)
[ -n "$CODE" ] || fail "graph dump reports no code for syn.blz — check 2 would be vacuous"
grep -q "syn.blz:3: $CODE" <<< "$SS" || fail "graph surface does not print the diagnostic graph dump reports ($CODE)" "$SS"

echo "PASS: graph query and graph surface report the diagnostics that stopped them; a missing prelude is reported alone"
