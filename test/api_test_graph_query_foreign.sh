#!/usr/bin/env bash
# `graph query` on a name declared in an IMPORTED file answers about that file.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# Runs from the repo root, so `std/...` imports resolve CWD-relative.
#
# WHY THIS FILE EXISTS
#   Every verb resolves a name through the target's whole import closure, but
#   `body` printed the TARGET file's lines at the span it read from the
#   declaring file — unrelated code with a plausible span — and no answer named
#   the file the declaration was in. The rule: every verb's answer about a
#   declaration outside the target file carries `"file"`, and every line it
#   reports (span, source) is that file's. Each verb is asserted on its own, and
#   the declaring file sits in a subdirectory so a path read relative to the
#   wrong place cannot pass.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$1"
export BLITZC
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_graph_query_foreign.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
mkdir -p "$DIR/sub"

cat > "$DIR/sub/lib.blz" <<'EOF'
// Padding, so the declaration's span in this file is past the end of app.blz.
//
//
//
//
//
//
//
//
//

@doc(
    purpose: "Halve an even number."
)
pub fn lib_half(n: i64) -> i64
    require n % 2 == 0
    return n / 2
end

pub struct LibPair
    a: i64
    b: i64
end

pub fn lib_quarter(n: i64) -> i64
    require n % 4 == 0
    return lib_half(lib_half(n))
end
EOF

cat > "$DIR/app.blz" <<'EOF'
import "sub/lib.blz"

fn main()
    println(lib_half(4))
end
EOF

fail() { echo "FAIL: $1"; exit 1; }

python3 - "$DIR" <<'PY' || fail "foreign-file answers"
import json, os, subprocess, sys
d = sys.argv[1]
app = os.path.join(d, "app.blz")
lib_lines = open(os.path.join(d, "sub", "lib.blz")).read().split("\n")

def q(verb, name):
    r = subprocess.run([os.environ["BLITZC"], "graph", "query", app, verb, name],
                       capture_output=True, text=True)
    assert r.returncode == 0, (verb, name, r.stdout, r.stderr)
    return json.loads(r.stdout)

def is_lib(path):
    return os.path.realpath(path) == os.path.realpath(os.path.join(d, "sub", "lib.blz"))

# body: the declaring file's lines at the declaring file's span, and its name.
for name in ("lib_half", "LibPair", "fn:lib_half"):
    b = q("body", name)
    assert is_lib(b.get("file", "")), ("body names no declaring file", name, b)
    assert b["body"] == lib_lines[b["line"] - 1 : b["end_line"]], ("body is not lib.blz's text", name, b)
assert any("pub fn lib_half" in ln for ln in q("body", "lib_half")["body"])

# Every other verb that answers for a foreign declaration names its file too.
# EVIDENCE(tour-graph-query): a query over an import answers from both files: the caller in one of a function of the other
for verb in ("decl", "contracts", "callers", "calls", "effects"):
    a = q(verb, "lib_half")
    assert is_lib(a.get("file", "")), ("no declaring file", verb, a)
# a caller in the file that imports the declaring one is found
assert "main" in json.dumps(q("callers", "lib_half")["callers"])
# and so is a caller in an imported file, which the answer names
inside = [x for x in q("callers", "lib_half")["callers"] if "lib_quarter" in json.dumps(x)]
assert inside, q("callers", "lib_half")
# decl's line and contracts' clause line are positions in lib.blz.
assert lib_lines[q("decl", "lib_half")["line"] - 1].startswith("pub fn lib_half")
c = q("contracts", "lib_half")["contracts"]
assert len(c) == 1 and "require n % 2 == 0" in lib_lines[c[0]["line"] - 1], c

# A hit in the target file is not tagged: "file" means "elsewhere".
for verb in ("decl", "body", "calls", "effects"):
    assert "file" not in q(verb, "main"), (verb, q(verb, "main"))

# A std/ declaration reads std/'s source, wherever std/ resolved from.
s = q("body", "println")
assert "file" in s, s
assert os.path.basename(s["file"]) == "io.blz", s
assert any("println" in ln for ln in s["body"]), s
PY

echo "PASS: graph query answers about a foreign declaration from its own file"
