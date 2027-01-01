#!/usr/bin/env bash
# What a compile costs grows with the size of the program, not with its square
# (#1833). Each program below is one shape many times over, at a size where a
# compiler that walks the whole for each part needs several times the CPU
# seconds or the memory it is given here, and one that does not, a quarter at the
# most.
#
# CPU seconds and not the clock, so a loaded machine changes nothing. The sizes
# are large on purpose, so that a machine half as fast still tells the two apart.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/unchecked.sh"
command -v python3 > /dev/null 2>&1 || { blz_unchecked "api_test_shape_growth.sh" "python3, which writes its programs"; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_shape_growth.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
ulimit -c 0
cat > "$TMP/grow.py" <<'P'
import os, resource, subprocess, sys
blitzc, tmp = sys.argv[1:3]
J = "".join
main = lambda body, before="": before + "fn main()\n" + body + "end\n"
def sums(n):
    return main("    println(s0(1) + s1(1) + s2(1))\n", J(f"fn s{k}(a: i64) -> i64\n    return " + " + ".join(["a"] * n) + "\nend\n" for k in range(3)))
def ifs(n):
    return main("    mut s: i64 = 0\n" + J(f"    if s > {i} s = s + {i % 7} end\n" for i in range(n)) + "    println(s)\n")
def writes(n):
    return main("    mut s: i64 = 0\n" + J(f"    s = s + {i % 7}\n" for i in range(n)) + "    println(s)\n")
def closures(n):
    return main(J(f"    println(ap(fn(x: i64) -> i64 return x + {i} end))\n" for i in range(n)), "fn ap(f: fn(i64) -> i64) -> i64\n    return f(1)\nend\n")
def members(n):
    return main("    println(e(E.M0))\n", "enum E\n" + J(f"    M{i}\n" for i in range(n)) + "end\nfn e(e: E) -> i64\n    match e\n" + J(f"        case E.M{i} => return {i}\n" for i in range(n)) + "    end\nend\n")
def structs(n):
    return main("    println(1)\n", "struct S0\n    v: i64\nend\n" + J(f"struct S{i}\n    v: S{i - 1}\nend\n" for i in range(1, n)))
def clauses(n):
    return main("    println(f(" + ", ".join("1" for _ in range(n)) + "))\n", "fn f(" + ", ".join(f"a{i}: i64" for i in range(n)) + ") -> i64\n" + J(f"require a{i} > 0\n" for i in range(n)) + "    return a0\nend\n")
def states(n):
    return main("    println(1)\n", "machine M\n" + J(f"    state S{i}\n" for i in range(n - 1)) + f"    state S{n - 1} terminal\n" + J(f"    on e{i}: S{i} -> S{i + 1}\n" for i in range(n - 1)) + "end\n")
# The shape, its size, and the CPU seconds and MB one compile of it may take.
SHAPES = [
    ("terms of a sum", sums, 990, 5, 1500),
    ("`if`s of one function", ifs, 8000, 5, 1500),
    ("writes of one local", writes, 16000, 5, 1500),
    ("closures of one function", closures, 2400, 5, 2500),
    ("members of an enum", members, 8000, 5, 700),
    ("structs one inside the other", structs, 1600, 5, 1500),
    ("clauses of one contract", clauses, 400, 5, 1500),
    ("states of a machine", states, 800, 5, 1500),
]
bad = []
for name, make, n, seconds, mb in SHAPES:
    path = os.path.join(tmp, "p.blz")
    open(path, "w").write(make(n))
    def limits():
        resource.setrlimit(resource.RLIMIT_CPU, (seconds, seconds + 1))
        resource.setrlimit(resource.RLIMIT_AS, (mb << 20, mb << 20))
    before = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime
    r = subprocess.run([blitzc, "run", path, os.path.join(tmp, "p.c")], capture_output=True, text=True, errors="replace", preexec_fn=limits)
    took = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime - before
    if r.returncode: bad.append(f"{n} {name}: exit {r.returncode} after {took:.1f} CPU s, with {seconds} s and {mb} MB to use: {(r.stdout + r.stderr)[:160]}")
    elif "-v" in sys.argv: print(f"{n} {name}: {took:.2f} CPU s")
for b in bad: print("FAIL:", b)
print(f"ok: {len(SHAPES)} shapes compile in the CPU and memory that their size asks" if not bad else f"{len(bad)} failed")
sys.exit(1 if bad else 0)
P
BLITZ_HOME="$REPO" python3 "$TMP/grow.py" "$BLITZC" "$TMP" "${@:2}"
