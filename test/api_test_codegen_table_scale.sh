#!/usr/bin/env bash
# The codegen's per-program name tables are sized from the program, not capped.
#
# Three walks in the clone and generic-struct paths used to collect names into a
# fixed-size table:
#   - the set of structs a `Channel<T>` payload reaches, which decides which
#     `<S>_deep_clone` prototypes and bodies exist — 256 entries, then the rest
#     were dropped, so a payload reaching a 257th struct emitted a call to a
#     function nobody defined (GCC: implicit declaration);
#   - the `@derive(Clone)` pointer-cycle detector's visited set — 256 entries
#     with no check, so a walk reaching a 257th struct stopped the COMPILER on
#     a bounds error;
#   - a generic struct's value-field dependencies, which order the emitted
#     instantiations — 64 entries, then dropped, so a 65th field of a generic
#     struct type was emitted before its definition (GCC: incomplete type).
# Each fixture sits past the old limit. The same walk also used to follow a
# `Vec<E>` field one level only, so `Vec<Vec<S>>` named an `S_deep_clone` that
# was never collected; the second fixture pins that.
#
# The deep-clone fixtures check that the received value is a COPY — its string
# lives at another address than the sent one's — not merely that it compiles.
set -euo pipefail
BLITZC="$1"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

# build <name> — compile $TMP/<name>.blz through the front end and gcc, run it,
# and leave its stdout in $OUT.
build() {
    "$BLITZC" "$TMP/$1.blz" "$TMP/$1.c" > "$TMP/$1.fe.log" 2>&1 \
        || { cat "$TMP/$1.fe.log"; fail "$1: the front end rejected it"; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/$1.c" -o "$TMP/$1" -O0 -lm -w -lpthread 2> "$TMP/$1.gcc.log" \
        || { head -20 "$TMP/$1.gcc.log"; fail "$1: gcc rejected the emitted C"; }
    OUT=$("$TMP/$1")
}

# --- 1. A Channel payload reaching 300 distinct structs. ---------------------
N=300
{
    echo 'import "std/concurrency.blz"'
    for i in $(seq 0 $((N - 1))); do printf 'struct Leaf%d\n    s: string\nend\n\n' "$i"; done
    echo 'struct Root'
    for i in $(seq 0 $((N - 1))); do printf '    fld%d: Leaf%d\n' "$i" "$i"; done
    echo 'end'
    cat <<BLZ

fn main() performs sync
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut r: Root
    r.fld0 = Leaf0 { s: "first" }
    r.fld$((N - 1)) = Leaf$((N - 1)) { s: "last" }
    mut ch: Channel<Root> = Channel.new(&arena, 1)
    ch.send(r)?
    const got: Root = ch.recv(&arena)?
    println(got.fld0.s)
    println(got.fld$((N - 1)).s)
    if got.fld$((N - 1)).s.data == r.fld$((N - 1)).s.data println("aliased") end
end
BLZ
} > "$TMP/wide_payload.blz"
build wide_payload
[ "$OUT" = "$(printf 'first\nlast')" ] || fail "wide_payload printed '$OUT', want 'first' and 'last', each a copy"

# --- 2. A payload reaching its struct through Vec<Vec<S>>. -------------------
cat > "$TMP/nested_vec.blz" <<'BLZ'
import "std/concurrency.blz"

struct Leaf
    s: string
end

struct Grid
    rows: Vec<Vec<Leaf>>
end

fn main() performs sync
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut inner: Vec<Leaf> = Vec.new(&arena, 2)
    inner.push(Leaf { s: "deep" })
    mut rows: Vec<Vec<Leaf>> = Vec.new(&arena, 2)
    rows.push(inner)
    const g: Grid = Grid { rows: rows }
    mut ch: Channel<Grid> = Channel.new(&arena, 1)
    ch.send(g)?
    const got: Grid = ch.recv(&arena)?
    println(got.rows[0][0].s)
    if got.rows[0][0].s.data == g.rows[0][0].s.data println("aliased") end
end
BLZ
build nested_vec
[ "$OUT" = "deep" ] || fail "nested_vec printed '$OUT', want 'deep', a copy"

# --- 3. A @derive(Clone) pointer chain of 300 structs. -----------------------
# Node<i> points back at Node<i-1>, and Node0 at itself, so asking whether the
# last node is cyclic walks all 300 before it can answer no. Only Node0 reaches
# itself, so exactly one struct gets the memo-threaded variant.
N=300
{
    printf '@derive(Clone)\nstruct Node0\n    tag: i64\n    next: *Node0\nend\n\n'
    for i in $(seq 1 $((N - 1))); do
        printf '@derive(Clone)\nstruct Node%d\n    tag: i64\n    next: *Node%d\nend\n\n' "$i" $((i - 1))
    done
    cat <<BLZ
fn main()
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    mut z: Node0 = Node0 { tag: 1, next: null }
    mut a: Node$((N - 1)) = Node$((N - 1)) { tag: 7, next: null }
    const b: Node$((N - 1)) = Node$((N - 1))_clone(&a, &arena)
    const c: Node0 = Node0_clone(&z, &arena)
    println(b.tag + c.tag)
end
BLZ
} > "$TMP/clone_chain.blz"
build clone_chain
[ "$OUT" = "8" ] || fail "clone_chain printed '$OUT', want '8'"
# A generated helper's head is spelled `(name)(...)` and takes its caller's
# site last (src/codegen_contract.blz, CodeGen_gen_head).
MEMO=$(grep -cE '__clone_m\)?\(Node[0-9]*\* src, Arena\* arena, CloneMemo\* memo(, const char\* __blitz_site)?\) \{' "$TMP/clone_chain.c" || true)
[ "$MEMO" -eq 1 ] || fail "clone_chain: $MEMO structs got a memo-threaded clone, want 1 (Node0)"

# --- 4. A generic struct whose 100th value field is another generic. ---------
FIELDS=99
{
    printf 'generic struct Inner<T>\n    v: T\nend\n\n'
    echo 'generic struct Wide<T>'
    for i in $(seq 1 "$FIELDS"); do printf '    x%d: i64\n' "$i"; done
    printf '    last: Inner<T>\nend\n\n'
    cat <<'BLZ'
fn main()
    mut w: Wide<i64> = Wide<i64> { x1: 1, last: Inner<i64> { v: 42 } }
    println(w.last.v)
end
BLZ
} > "$TMP/wide_generic.blz"
build wide_generic
[ "$OUT" = "42" ] || fail "wide_generic printed '$OUT', want '42'"

exit 0
