#!/usr/bin/env bash
# `graph query calls` and `callers` read one edge set: a callee is in `calls f`
# exactly when `f` is in `callers` of that callee, for every callee kind.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# Runs from the repo root, so `std/...` imports resolve CWD-relative.
#
# WHY THIS FILE EXISTS
#   `calls` walked the declared functions only, while `callers` asks of any
#   name, so a machine event (`Door_open`) or a generated function
#   (`@derive(Equal)` -> `P_equal`) was a callee of `main` in `callers` and
#   absent from `main`'s `calls` (#369): blast radius computed from `calls`
#   missed every transition a function fires. The transposition is checked over
#   the whole matrix — every caller the fixture declares against every callee
#   kind (fn, generic, machine event, generated, implement method, struct, a
#   function of an imported file) — so a kind left out of either side fails,
#   and each kind is also asserted present, so the matrix cannot pass empty.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$1"
export BLITZC
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_graph_edges_inverse.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

cat > "$DIR/lib.blz" <<'EOF'
pub fn lib_twice(n: i64) -> i64
    return n * 2
end

pub fn lib_calls_back(n: i64) -> i64
    return lib_twice(n) + 1
end
EOF

cat > "$DIR/app.blz" <<'EOF'
import "lib.blz"

machine Door
    state Closed
    state Open
    state Off terminal
    on open: Closed -> Open
    on shutdown: Closed | Open -> Off
end

@derive(Equal)
struct P
    x: i64
end

protocol Printable
    fn show(self: *Self)
end

implement Printable for P
    fn show(self: *P)
        println(helper(self.x))
    end
end

generic fn ident<T>(x: T) -> T
    return x
end

fn helper(n: i64) -> i64
    return lib_twice(n)
end

fn drive()
    mut m = Door { state: Door.Closed }
    m.open()?
    m.shutdown()?
    const a: P = P { x: 1 }
    const b: P = P { x: ident(1) }
    println(P_equal(&a, &b))
    a.show()
    println(helper(2))
end

test "helper doubles"
    assertEq(helper(2), 4)?
end
EOF

python3 - "$DIR" <<'PY' || { echo "FAIL: calls and callers are not each other's inverse"; exit 1; }
import json, os, subprocess, sys
d = sys.argv[1]
app = os.path.join(d, "app.blz")

def q(verb, name):
    r = subprocess.run([os.environ["BLITZC"], "graph", "query", app, verb, name],
                       capture_output=True, text=True)
    assert r.returncode == 0, (verb, name, r.stdout, r.stderr)
    return json.loads(r.stdout)

def key(e):
    # A bare name is the target file's; an object names its file.
    if isinstance(e, str):
        return (e, "")
    (k, v), = [(k, v) for k, v in e.items() if k != "file"]
    name = "test:" + v if k == "test" else v
    return (name, os.path.basename(e["file"]))

def norm(name, file):
    return (name, "" if file in ("", "app.blz") else file)

callers_side = [("drive", "app.blz"), ("helper", "app.blz"), ("test:helper doubles", "app.blz"),
                ("lib_calls_back", "lib.blz")]
callees = {"fn": [("helper", "app.blz"), ("lib_twice", "lib.blz")],
           "generic": [("ident", "app.blz")],
           "machine event": [("Door_open", "app.blz"), ("Door_shutdown", "app.blz")],
           "generated fn": [("P_equal", "")],
           "struct": [("P", "app.blz")]}

calls = {c: {key(e) for e in q("calls", c[0])["calls"]} for c in callers_side}
callers = {}
for kind, names in callees.items():
    for n in names:
        callers[n] = {key(e) for e in q("callers", n[0])["callers"]}

# Every kind is a callee of drive (or helper) on both sides — the matrix is not empty.
for kind, names in callees.items():
    for n in names:
        nk = norm(*n)
        assert any(nk in calls[c] for c in callers_side), ("absent from every `calls`", kind, n, calls)
        assert callers[n], ("no callers", kind, n)

# The transposition, over every pair.
for c in callers_side:
    ck = norm(*c)
    for n, cs in callers.items():
        nk = norm(*n)
        assert (nk in calls[c]) == (ck in cs), ("not inverse", c, n, sorted(calls[c]), sorted(cs))

# And every `calls` answer is read back by `callers`: nothing in `calls` is a
# name `callers` cannot see.
for c in callers_side:
    for (name, f) in calls[c]:
        back = {key(e) for e in q("callers", name)["callers"]}
        assert norm(*c) in back, ("calls lists a callee whose callers omit the caller", c, name, back)

# The implement method is a callee too, under the name the grant index holds.
assert ("P_show", "") in calls[("drive", "app.blz")], calls[("drive", "app.blz")]
assert ("drive", "") in {key(e) for e in q("callers", "P_show")["callers"]}
PY
echo "PASS: graph query calls and callers are each other's inverse for every callee kind"
