#!/usr/bin/env bash
# A type of std/ whose cleanup the compiler calls: a resource's `_close`, and the
# `_destroy` of a struct that derives Destroy. A body of std/ takes the site of
# its caller, so the call the compiler writes hands one over (#1951). std/
# declares no such type today, so the program is compiled against a copy of std/
# that has them. Each kind of site is a row: a body that can stop (takes the
# place), one with a `require` (takes the text), one that can do neither.
set -euo pipefail
BLITZC="$(cd -- "$(dirname -- "${1:?usage: $0 <blitzc>}")" && pwd)/$(basename -- "$1")"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/blitz_std_resource.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

cp -r "$REPO/std" "$REPO/lib" "$WORK/"
cat > "$WORK/std/hub.blz" <<'B'
pub resource Stops
    n: i64
end

pub fn Stops_close(self: *Stops)
    const s: string = "stops closed"
    println(s)
end

pub resource Asks
    n: i64
end

pub fn Asks_close(self: *Asks)
    require self.n >= 0
    println("asks closed")
end

@derive(Destroy)
pub struct Part
    n: i64
end

pub fn Part_destroy(self: *Part)
    const s: string = "part destroyed"
    println(s)
end

pub resource Holds
    part: Part
end

pub fn Holds_close(self: *Holds)
    println("holds closed")
end

pub resource Empty
    n: i64
end

pub fn Empty_close(self: *Empty)
end
B
cat > "$WORK/p.blz" <<'B'
import "std/hub.blz"

fn main()
    const e: *Empty = Empty.newTracked(ambient)
    const h: *Holds = Holds.newTracked(ambient)
    const p: *Part = Part.allocTracked(ambient)
    const a: *Asks = Asks.newTracked(ambient)
    const s: *Stops = Stops.newTracked(ambient)
    println(e.n + h.part.n + p.n + a.n + s.n)
end
B
cd "$WORK"
export BLITZ_HOME="$WORK"
"$BLITZC" run p.blz out.c > log 2>&1 || fail "the program was refused" "$(cat log)"
# shellcheck disable=SC2086
gcc $BLZ_CSEM -I "$REPO/lib" out.c -o p -lm -w 2> gcc.log || fail "gcc refused the C" "$(cat gcc.log)"
got=$(./p)
want=$(printf '0\nstops closed\nasks closed\npart destroyed\nholds closed\npart destroyed')
[ "$got" = "$want" ] || fail "the cleanups ran otherwise" "$got"
echo "PASS: a cleanup of std/ is called with the site it takes"
