#!/usr/bin/env bash
# An arena that an object holds (`&d.mem`) is an arena like any other to the
# runtime, in the build with pointer tags too (#1925). There its address carries
# the tag of the page the object is in. The runtime checks it where it is handed
# one (__BLZ_ARENA_IN; tools/lint_arena_param.py says which functions), so a good
# handle works, and one kept past the object's memory stops, naming the author's
# line. Before, every form but `footprint` crashed at its first use.
#   1. every form that hands one to the runtime prints the same with tags and without;
#   2. a handle kept past a reset or a destroy of the memory it lies in stops at
#      its next use, by name; so does one whose memory was used again, and an
#      object read through a stale pointer.
#   3. a program of three files says the same built from units (tools/units.sh): the check of a generated
#      allocator is a macro of its name, which each unit that calls it needs after the prototype.
# `println(…)` of each form is compared as one line, so a form that is left out shows as well.
#
# These programs wait for L020 to let a field `mem: Arena` (#1517): it is turned
# off here, and with it the rules that say the same as the stop. Once the field
# compiles, L020 goes from the list, and the stale programs are L015's to refuse.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/cflags.sh"
CC_EDIT="${BLZ_EDIT_CC:-gcc}"
. "$REPO/tools/unchecked.sh"
case "$(uname -s)/$(uname -m)" in
    Linux/x86_64|Linux/aarch64) ;;
    *) blz_not_here "api_test_arena_in_memory.sh" "Linux on x86-64 or AArch64, and this is $(uname -s)/$(uname -m)" ;;
esac
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_arena_in_memory.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_ABLATE=quiet,L004,L015,L020,L021
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -8 <<< "$2"; FAILS=$((FAILS + 1)); }

# build <name> <flags of blitzc> <flags of cc>: $TMP/<name>.blz to $TMP/<name>.exe
build() {
    "$BLITZC" run "$TMP/$1.blz" "$TMP/$1.c" $2 > "$TMP/$1.log" 2>&1 || { fail "$1: blitzc refused it" "$(cat "$TMP/$1.log")"; return 1; }
    "$CC_EDIT" $BLZ_CSEM $3 -I "$REPO/lib" "$TMP/$1.c" -o "$TMP/$1.exe" -O0 -lm -lpthread -w 2> "$TMP/$1.log" \
        || { fail "$1: the C did not compile" "$(cat "$TMP/$1.log")"; return 1; }
}
TAGS="-DBLITZ_UNKEPT_RETIRE=1 -DBLITZ_PTR_TAGS=1"

cat > "$TMP/head" <<'B'
struct Node
    v: i64
end

struct Doc
    mem: Arena
    root: *Node
end

struct Ref
    m: *Arena
end

fn doc(k: *Arena) -> *Doc
    mut d: *Doc = Doc.alloc(k)
    d.mem = Arena.new(64)
    return d
end

fn node(k: *Arena, v: i64) -> *Node
    mut n: *Node = Node.alloc(k)
    n.v = v
    return n
end

fn once(f: fn() -> i64) -> i64
    return f()
end

B

# 1. The forms, each on a document of its own.
{ cat "$TMP/head"; cat <<'B'
fn main()
    mut d: *Doc = doc(ambient)
    println(Node.alloc(&d.mem).v)                        // a generated allocator
    println(node(&d.mem, 3).v)                           // handed on by a parameter
    println("a".concat(&d.mem, "b"))                     // a string of std/
    mut v: Vec<i64> = Vec.new(&d.mem, 2)                 // a container, which keeps it and grows in it
    for i in 0 .. 9
        v.push(i)
    end
    println(v[8])
    mut h: HashMap<string, i64> = HashMap.new(&d.mem, 4)
    h.insert("k", 8)
    println(h.get("k") ?? 0)
    mut b: StringBuilder = StringBuilder.new(&d.mem, 16)
    b.append("e")
    println(b.build())
    mut r: Ref = Ref { m: &d.mem }                       // kept in a value
    println("c".concat(r.m, "d"))
    println(once(fn() -> i64                             // captured
        return node(&d.mem, 6).v
    end))
    println(d.mem.footprint() > 0)
    d.mem.reset()                                        // the receiver of a method
    println(node(&d.mem, 4).v)
    Arena.reset(&d.mem)                                  // the same, written as a static
    const m: *Arena = &d.mem                             // under a name
    println(node(m, 5).v)
    m.reset()
    d.mem.destroy()
end
B
} > "$TMP/forms.blz"
WANT="0 3 ab 8 8 e cd 6 true 4 5"
for how in tags plain; do
    if [ $how = tags ]; then build forms --checked "$TAGS" || continue; else build forms "" "" || continue; fi
    rc=0; got=$("$TMP/forms.exe" 2>&1) || rc=$?
    [ $rc = 0 ] && [ "$(tr '\n' ' ' <<< "$got" | sed 's/ $//')" = "$WANT" ] || fail "forms ($how): exit $rc, want [$WANT]" "$got"
done

# 2. A handle kept past the memory it lies in. The line it stops at is marked.
stale() {   # <name> <what comes between>
    { cat "$TMP/head"; cat <<B
fn main()
    mut k = Arena.new(256)
    mut d: *Doc = doc(&k)
    const m: *Arena = &d.mem
    println(node(m, 1).v)
$2
end
B
    } > "$TMP/$1.blz"
    build "$1" --checked "$TAGS" || return
    local rc=0 got line
    # (`node` hands its parameter to the generated allocator: that call is the use.)
    line=$(grep -n "$3" "$TMP/$1.blz" | tail -1 | cut -d: -f1)
    got=$("$TMP/$1.exe" 2>&1) || rc=$?
    if [ $rc != 1 ] || ! grep -q "stale: a pointer used at .*$1.blz:$line points" <<< "$got"; then
        fail "$1: want the stop at $1.blz:$line, got exit $rc" "$got"
    fi
}
ALLOC="Node.alloc(k)"
stale after_reset     $'    k.reset()\n    println(node(m, 5).v)\n    k.destroy()' "$ALLOC"
stale after_destroy   $'    k.destroy()\n    println(node(m, 5).v)' "$ALLOC"
stale after_reuse     $'    k.reset()\n    for z in 0 .. 40\n        node(&k, 77)\n    end\n    println(node(m, 5).v)\n    k.destroy()' "$ALLOC"
stale through_object  $'    k.reset()\n    println(node(&d.mem, 5).v)\n    k.destroy()' "node(&d.mem, 5)"
stale handed_to_std   $'    k.reset()\n    println("a".concat(m, "b"))\n    k.destroy()' 'concat(m'

# 3. Declared in one file and called in two others, from units: an allocator, one that tracks a cleanup, one with its line for an
# invariant. (BLITZ_UNITS_LOG says that the units were built, and not the one unit after a failure of theirs.)
HOME3="$TMP/home"; P="$TMP/three"
mkdir -p "$HOME3/build" "$P/app"
for d in lib std tools; do ln -s "$REPO/$d" "$HOME3/$d"; done
cp "$REPO/blitz.sh" "$HOME3/blitz.sh"; ln -s "$BLITZC" "$HOME3/build/blitzc"
[ ! -x "$REPO/build/blz_run" ] || ln -s "$REPO/build/blz_run" "$HOME3/build/blz_run"
cat > "$P/app/doc.blz" <<'B'
pub struct Node
    v: i64
end

pub struct Even
    n: i64
    invariant n % 2 == 0
end

@derive(Destroy)
pub struct Kept
    v: i64
end

pub fn Kept_destroy(self: *Kept)
    println(self.v)
end

pub struct Doc
    mem: Arena
end

pub fn Doc_open(k: *Arena) -> *Doc
    mut d: *Doc = Doc.alloc(k)
    d.mem = Arena.new(64)
    return d
end
B
cat > "$P/app/use.blz" <<'B'
import "app/doc.blz"

pub fn uses(k: *Arena) -> i64
    mut n: *Node = Node.alloc(k)
    n.v = 4
    mut c: *Kept = Kept.allocTracked(k)
    c.v = 5
    return n.v + Even.alloc(k).n
end
B
three() {   # <main's last lines>
    { printf 'import "app/doc.blz"\nimport "app/use.blz"\n\n'; cat <<B
fn main()
    mut k = Arena.new(256)
    mut d: *Doc = Doc_open(&k)
    mut n: *Node = Node.alloc(&d.mem)
    n.v = 3
    println(n.v + Even.alloc(&d.mem).n)
    println(uses(&d.mem))
$1
end
B
    } > "$P/main.blz"
    rm -f "$TMP/units.log"
    rc=0; got=$(cd "$P" && BLITZ_UNITS=1 BLITZ_UNIT_CACHE="$TMP/cache" BLITZ_UNITS_LOG="$TMP/units.log" BLITZ_CC=clang bash "$HOME3/blitz.sh" run main.blz 2>&1) || rc=$?
    grep -q " units, compiled: " "$TMP/units.log" 2> /dev/null || fail "three files: not built from units" "$(cat "$TMP/units.log" 2>&1)"
}
if command -v clang > /dev/null 2>&1 && [ "$(uname -s)" = Linux ]; then
    three $'    d.mem.destroy()\n    k.destroy()'
    [ $rc = 0 ] && [ "$(grep -xE '[0-9]+' <<< "$got" | tr '\n' ' ')" = "3 4 5 " ] || fail "three files, from units: exit $rc, want 3 4 5" "$got"
    three $'    const m: *Arena = &d.mem\n    d.mem.destroy()\n    k.reset()\n    println(uses(m))\n    k.destroy()'
    [ $rc != 0 ] && grep -q "stale: a pointer used at .*app/use.blz:4 points" <<< "$got" || fail "three files, from units, stale: exit $rc, want the stop at app/use.blz:4" "$got"
else
    blz_part_unchecked "three files built from units by clang (api_test_arena_in_memory.sh)" "clang" || exit 1
fi

[ $FAILS = 0 ] || exit 1
echo "ok: an arena in an object is handed to the runtime in every form, with pointer tags and without, and one kept past its memory stops at the author's line"
