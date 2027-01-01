#!/usr/bin/env bash
#
# The lifetime model on programs that are large in one direction, where the walk before it took the cube of the size, doubled
# at each step, or ran out of stack: linked nodes of one function (#1257), a chain of calls (#1258), arenas with cleanups
# (#1321), cleanups that free in turn (#1327), and more arenas than a word of 32 bits has (#961): all of them since #902. Each is given 30 s of CPU and
# 1.5 GB, some ten times what it takes.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_lc_sizes.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0
python3 - "$TMP" <<'PY'
import sys
D = sys.argv[1]
def w(name, text): open(f"{D}/{name}.blz", "w").write(text)
NODE = "struct Node\n    next: *Node\n    name: string\nend\n\n"
n = 1600
w("nodes", NODE + "fn main()\n    mut a = Arena.new(65536)\n    mut p0: *Node = Node.alloc(&a)\n    p0.name = \"n0\"\n"
  + "".join(f"    mut p{i}: *Node = Node.alloc(&a)\n    p{i}.name = \"n\".clone(&a)\n    p{i}.next = p{i-1}\n" for i in range(1, n))
  + f"    println(p{n-1}.name)\n    a.destroy()\nend\n")
n = 1600
w("calls", NODE + "fn step0(a: *Arena, x: *Node) -> *Node\n    mut y: *Node = Node.alloc(a)\n    y.next = x\n    return y\nend\n"
  + "".join(f"fn step{i}(a: *Arena, x: *Node) -> *Node\n    const y: *Node = step{i-1}(a, x)\n    y.next = x\n    return y\nend\n" for i in range(1, n))
  + f"fn main()\n    mut a = Arena.new(65536)\n    mut head: *Node = Node.alloc(&a)\n    head = step{n-1}(&a, head)\n    if head.next != null println(1) end\n    a.destroy()\nend\n")
A, K = 60, 30
w("arenas", "".join(f"@derive(Destroy)\nstruct T{i}\n    n: i64\nend\n\nfn T{i}_destroy(self: *T{i})\n    self.n = 1\nend\n\n" for i in range(K))
  + "fn main()\n" + "".join(f"    mut a{j} = Arena.new(1024)\n" for j in range(A))
  + "".join(f"    mut m{j}_{i}: *T{i} = T{i}.allocTracked(&a{j})\n    m{j}_{i}.n = {i}\n" for j in range(A) for i in range(K))
  + "".join(f"    a{j}.destroy()\n" for j in range(A)) + "end\n")
N = 16
w("cleanups", "struct Slot\n    at: i64\nend\n\n"
  + "".join(f"@derive(Destroy)\nstruct T{i}\n    to: *Slot\n    from: *Slot\n    ar: *Arena\nend\n\nfn T{i}_destroy(self: *T{i})\n    self.to.at = self.from.at\n    self.ar.reset()\nend\n\n" for i in (0, 1))
  + "fn main()\n    mut k = Arena.new(1024)\n" + "".join(f"    mut a{j} = Arena.new(1024)\n" for j in range(N))
  + "".join(f"    mut m{j}_{i}: *T{i} = T{i}.allocTracked(&a{j})\n    m{j}_{i}.to = Slot.alloc(&k)\n    m{j}_{i}.from = Slot.alloc(&k)\n    m{j}_{i}.ar = &a{j+1}\n" for j in range(N - 1) for i in (0, 1))
  + "    a0.reset()\n" + "".join(f"    a{j}.destroy()\n" for j in range(N)) + "    k.destroy()\nend\n")
w("frame", "fn main()\n" + "".join(f"    mut a{i} = Arena.new(256)\n" for i in range(40)) + "".join(f"    println(\"x\".concat(&a{i}, \"y\"))\n" for i in range(40))
  + "".join(f"    a{i}.destroy()\n" for i in range(40)) + "end\n")
w("frame_u", "fn main()\n" + "".join(f"    mut a{i} = Arena.new(256)\n" for i in range(40)) + "".join(f"    a{i}.destroy()\n" for i in range(40))
  + "    println(\"x\".concat(&a35, \"y\"))\nend\n")
# (The message names the return that hands the memory back: it looks through each local that a value was copied from, once.)
V = 10
w("copies_u", "fn go(k: i64) -> string\n    mut a = Arena.new(64)\n    defer a.destroy()\n" + "".join(f"    mut v{i}: string = \"l\"\n" for i in range(V)) + "    for i in 0 .. k\n"
  + "".join(f"        if i % {i + j + 3} == {j} v{i} = v{j} end\n" for i in range(V) for j in range(V) if i != j)
  + "    end\n    const s: string = \"q\".concat(&a, \"r\")\n    if k > 3 return v0 end\n    return s\nend\nfn main()\n    println(go(2))\nend\n")
PY
# ask <program> <ok, or the code it is refused with>
ask() {
    local out rc
    out="$( (ulimit -t 30; ulimit -v 1500000; cd "$TMP" && BLITZ_HOME="$REPO" "$BLITZC" run "$1.blz" "$TMP/$1.c") 2>&1)"; rc=$?
    if [ "$2" = ok ]; then [ "$rc" -eq 0 ] && return; elif [ "$rc" -eq 1 ] && grep -q "^$2: " <<< "$out"; then return; fi
    echo "FAIL: $1: exit $rc, expected $2"; head -3 <<< "$out" | cut -c1-300; FAILS=$((FAILS + 1))
}
ask nodes ok; ask calls ok; ask arenas ok; ask cleanups L019; ask frame ok; ask frame_u L015; ask copies_u L015
if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed"; exit 1; fi
echo "OK: 1,600 linked nodes, 1,600 calls deep, 60 arenas of 30 cleanups, 16 cleanups that free in turn, 40 arenas in one function, 10 locals each copied from 9"
