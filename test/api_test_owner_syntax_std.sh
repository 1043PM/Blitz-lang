#!/usr/bin/env bash
# The ownership syntax std/ will use, in a std/ file (#1208):
#   1. `__move_out(place)` reads the place, whichever kind it is, and a program
#      over it prints what the plain read prints;
#   2. around anything but one place it is E_MOVE_OUT;
#   3. std/ may use `displace`, and its marks: `graph surface` prints `@owner`,
#      `@owner(noclone)` and `@takes`, and `graph dump` the parameter's mark.
# The std/ tree is a copy of the checkout's with one file added, read through
# $BLITZ_HOME. Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/cflags.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_owner_std.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

mkdir -p "$TMP/home" "$TMP/run"
cp -r "$REPO/std" "$REPO/lib" "$TMP/home/"
cat > "$TMP/run/main.blz" <<'EOF2'
import "std/shift.blz"

fn main()
    println(shift(ambient))
end
EOF2
cd "$TMP/run" || fail "cannot enter $TMP/run"

# shift_file FORM: std/shift.blz, each of its reads spelled with FORM.
shift_file() {
    cat > "$TMP/home/std/shift.blz" <<EOF2
import "std/string.blz"
import "std/vec.blz"

@owner
pub struct Cell
    items: Vec<string>
end

@owner(noclone)
pub generic struct Pipe<T>
    buf: *T
end

@takes(items)
pub fn Cell_put(c: *Cell, items: Vec<string>) -> Vec<string>
    return displace(c.items, items)
end

pub fn shift(a: *Arena) -> string
    mut c: Cell = Cell { items: Vec.new(a, 2) }
    c.items.push("x")
    c.items.push("y")
    const p: *string = c.items.data
    raw(p[0]) = $1(raw(p[1]))
    const f: Vec<string> = $1(c.items)
    const g: Vec<string> = $1(f)
    const q: *string = &raw(g.data[1])
    const last: string = $1(*q)
    return g[0].concat(a, last)
end
EOF2
}

# 1. The same program, moved out and read plainly.
for form in __move_out ""; do
    shift_file "$form"
    OUT=$(BLITZ_HOME="$TMP/home" "$BLITZC" main.blz out.c 2>&1) || fail "std/shift.blz does not compile with '$form'" "$OUT"
    gcc $BLZ_CSEM -I "$TMP/home/lib" out.c -o prog -O0 -lm -w -lpthread || fail "gcc rejected the program with '$form'"
    GOT=$(./prog 2>&1)
    [ "$GOT" = "yy" ] || fail "with '$form' the program printed '$GOT', not 'yy'"
    cp out.c "out_${form:-plain}.c"
done
cmp -s <(grep -v '^#line' out___move_out.c) <(grep -v '^#line' out_plain.c) || fail "__move_out(place) does not lower to the plain read" "$(diff out___move_out.c out_plain.c | head -20)"

# 2. Not a place, or not one.
for bad in '__move_out(f.length + 1)' '__move_out(1)' '__move_out(shift(a))' '__move_out(f, f)' '__move_out()'; do
    shift_file __move_out
    sed -i "s/^    const last: string = .*/&\n    const n = $bad/" "$TMP/home/std/shift.blz"
    OUT=$(BLITZ_HOME="$TMP/home" "$BLITZC" main.blz out.c 2>&1)
    grep -q 'E_MOVE_OUT: `__move_out(...)` takes one place' <<< "$OUT" || fail "'$bad' is not E_MOVE_OUT" "$OUT"
done

# 2b. What it yields is a value: no store, no address, no displace.
for bad in '__move_out(c.items) = f' 'const n = \&__move_out(c.items)' 'const n = displace(__move_out(c.items), f)' '__move_out(c).items = f'; do
    shift_file __move_out
    sed -i "s/^    const last: string = .*/&\n    $bad/" "$TMP/home/std/shift.blz"
    OUT=$(BLITZ_HOME="$TMP/home" "$BLITZC" main.blz out.c 2>&1)
    grep -q 'E_MOVE_OUT: `__move_out(.*)` is a value' <<< "$OUT" || fail "'$bad' is not E_MOVE_OUT" "$OUT"
done

# 2c. Nor is it a receiver its method takes by address, which is that `&` unwritten:
# a generic method, a field under the mark, a method of a plain struct.
for bad in '__move_out(c.items).push("z")' '__move_out(c).items.push("z")' 'const n = __move_out(c).put(f)'; do
    shift_file __move_out
    sed -i "s/^    const last: string = .*/&\n    $bad/" "$TMP/home/std/shift.blz"
    OUT=$(BLITZ_HOME="$TMP/home" "$BLITZC" main.blz out.c 2>&1)
    grep -q 'E_MOVE_OUT: `__move_out(.*)` is a value' <<< "$OUT" || fail "'$bad' is not E_MOVE_OUT" "$OUT"
done
# One it takes by value is a read, and one under a pointer is that pointer's place.
for good in 'const n = __move_out(*q).concat(a, last)' 'const n = __move_out(g[0]).length' 'const h: *Cell = \&c\n    __move_out(h).items.push("z")'; do
    shift_file __move_out
    sed -i "s/^    const last: string = .*/&\n    $good/" "$TMP/home/std/shift.blz"
    OUT=$(BLITZ_HOME="$TMP/home" "$BLITZC" main.blz out.c 2>&1)
    grep -q 'E_MOVE_OUT' <<< "$OUT" && fail "'$good' is E_MOVE_OUT" "$OUT"
done

# 3. The marks in the projections.
shift_file __move_out
SURF=$(BLITZ_HOME="$TMP/home" "$BLITZC" graph surface "$TMP/home/std/shift.blz" 2>&1)
grep -q 'struct Cell.*} @owner$' <<< "$SURF" || fail "graph surface does not print @owner" "$SURF"
grep -q 'struct Pipe.*} @owner(noclone)$' <<< "$SURF" || fail "graph surface does not print @owner(noclone)" "$SURF"
grep -q 'fn Cell_put.*(\*Cell, @takes Vec<string>)' <<< "$SURF" || fail "graph surface does not print @takes" "$SURF"
DUMP=$(BLITZ_HOME="$TMP/home" "$BLITZC" graph dump "$TMP/home/std/shift.blz" 2>&1)
grep -q '"@takes(items)"' <<< "$DUMP" || fail "graph dump does not carry @takes" "$DUMP"

echo "PASS: std/ reads __move_out(place) as the place, and its ownership marks are projected"
