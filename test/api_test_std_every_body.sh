#!/usr/bin/env bash
#
# The lifetime model judges every function of std/, with no program that calls it: `verify` of each module by itself walks each
# body it declares, a generic's template as it is written. What only an instance can say, of a template that takes a closure or
# hands C a value of its own type, is asked of an instance: a program here makes one of each, and it is accepted.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_std_bodies.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
REPO="$REPO" BLITZC="$BLITZC" TMP="$TMP" python3 - <<'PY'
import glob, os, re, subprocess, sys
REPO, BLITZC, TMP = os.environ["REPO"], os.environ["BLITZC"], os.environ["TMP"]
ENV = {k: v for k, v in os.environ.items() if not k.startswith("BLITZ_")} | {"BLITZ_HOME": REPO, "BLITZ_LC_MODEL": "1", "BLITZ_LC_MODEL_COST": "1"}

# The templates that can't be judged as written, and what a program writes for an instance of each.
CLOSURE = "it calls a closure that it is handed"
OWN_TYPE = "C is handed the address of a value of its type parameter, which may hold any pointer"
INSTANCE = {
    "Vec_retain": (CLOSURE, "Vec_retain(&v, fn(x: i64) -> bool return x > 1 end)"),
    "Vec_sort": (CLOSURE, "Vec_sort(&v, fn(x: i64, y: i64) -> i64 return x - y end)"),
    "Vec_map": (CLOSURE, "println(Vec_map<i64, i64>(&v, fn(x: i64) -> i64 return x + 1 end).length)"),
    "Vec_filter": (CLOSURE, "println(Vec_filter<i64>(&v, fn(x: i64) -> bool return x > 1 end).length)"),
    "Vec_fold": (CLOSURE, "println(Vec_fold<i64, i64>(&v, 0, fn(s: i64, x: i64) -> i64 return s + x end))"),
    "Vec_find": (CLOSURE, "println(Vec_find<i64>(&v, fn(x: i64) -> bool return x > 1 end) ?? 0)"),
    "Pool_with": (CLOSURE, "println(Pool_with<i64, i64>(&p, k, fn(x: *i64) -> i64 return *x end) ?? 0)"),
    "Channel_send": (OWN_TYPE, "ch.send(\"text\")?"),
    "Channel_recv": (OWN_TYPE, "println(ch.recv(ambient)?)"),
}
PROGRAM = """import "std/concurrency.blz"
import "std/iter.blz"
import "std/pool.blz"
fn use() -> Result<void> performs sync, stdio, allocs
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(3)
    mut p: Pool<i64> = Pool.new(ambient, 4)
    const k = p.insert(7)?
    mut ch: Channel<string> = Channel.new(ambient, 2)
@    return Ok()
end
fn main() performs sync, stdio
    println(use().ok)
end
"""

def model(mode, path):
    r = subprocess.run([BLITZC, mode, path] + (["/dev/null"] if mode == "run" else []), cwd=REPO, env=ENV, capture_output=True, text=True, timeout=120)
    out = r.stdout + r.stderr
    # (A private function's name carries its module: `Std_m__Deque_slot`.)
    plain = lambda n: re.sub(r"^.*_m__", "", n.split("<")[0])
    walked = {plain(m) for m in re.findall(r"^LCMODEL cost\t([^\t]+)\t", out, re.M)}
    insts = {plain(m) for m in re.findall(r"^LCMODEL cost\t([^\t<]+<[^\t]*)\t", out, re.M)}
    said = {plain(m) for m in re.findall(r"^LCMODEL (?:not-judged|L015)\t([^\t]+)\t", out, re.M)}
    return out, walked, insts, said

def declared(path):
    """The functions of std/ file @path that have a body (an FFI declaration has none)."""
    names, lines = [], open(path).read().split("\n")
    for i, l in enumerate(lines):
        m = re.match(r"(?:pub )?(?:generic )?fn (\w+)", l)
        if not m:
            continue
        j = i + 1
        while j < len(lines) and (not lines[j].strip() or lines[j].strip().startswith("//")):
            j += 1
        if j < len(lines) and lines[j].rstrip() != "end":
            names.append(m[1])
    return names

bad, n, left = [], 0, set()
files = sorted(glob.glob(os.path.join(REPO, "std", "*.blz")))
for f in files:
    rel = os.path.relpath(f, REPO)
    out, walked, _, said = model("verify", rel)
    if re.search(r"^L0\d\d: ", out, re.M):
        bad.append(f"verify {rel}: " + re.search(r"^L0\d\d: .*$", out, re.M)[0][:200])
    names = declared(f)
    n += len(names)
    if not re.search(r"^LCMODEL verdict ", out, re.M):
        bad.append(f"{rel}: the model gave no verdict: {out.splitlines()[:2]}")
        continue
    bad += [f"{rel}: '{x}' has a body, and the model did not walk it" for x in names if x not in walked]
    mine = said & set(names)
    left |= mine
    bad += [f"{rel}: '{x}' has a finding, or is not judged, by itself, and is not of INSTANCE" for x in sorted(mine - set(INSTANCE))]
bad += [f"INSTANCE: '{x}' is judged as written: take its row away" for x in sorted(set(INSTANCE) - left)]
if n < 200:
    bad.append(f"std/ has {n} functions with a body by this test's reading: it reads them wrong")
p = os.path.join(TMP, "instances.blz")
with open(p, "w") as fh:
    fh.write(PROGRAM.replace("@", "".join(f"    {code}\n" for _, code in INSTANCE.values())))
out, _, insts, said = model("run", p)
if not re.search(r"^LCMODEL verdict ACCEPTED", out, re.M):
    bad.append("the program of the instances is not accepted: " + " / ".join([l for l in out.splitlines() if re.search(r"Error at|^[EL]_?[A-Z0-9_]+: ", l)][:3])[:600])
bad += [f"the program of the instances has none of '{x}' that the model walked" for x in sorted(set(INSTANCE) - insts)]
bad += [f"an instance of '{x}' has a finding, or is not judged" for x in sorted(said)]
if bad:
    print("\n".join("FAIL: " + b for b in bad)); print(f"{len(bad)} check(s) failed"); sys.exit(1)
print(f"OK: {n} functions of {len(files)} modules of std/, each judged by itself, and {len(INSTANCE)} of them by an instance")
PY
