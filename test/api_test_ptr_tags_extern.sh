#!/usr/bin/env bash
# Pointers that cross to foreign C, in the build `blz run` makes (lib/preamble.h,
# "Pointer tags") against a release build. A correct program answers the same
# in both; a program whose C reads freed memory stops in the first.
#   1. a pointer argument reaches C as an address, and a pointer C hands back
#      (no generation in its high bits) is the same value as the program's own
#      pointer to that address: `==`, `p + n`, a derived Equal and Hash,
#      and a derived clone's memo of the nodes it has copied;
#   2. C that follows a pointer the program stored — in a struct passed by
#      value, behind a pointer to a struct, in a buffer of pointers — reads an
#      address, in a unit that keeps its tags (the grid of such stores is
#      api_test_ptr_tags_extern_slots.sh);
#   3. C that allocates in the program's arena hands back memory the program
#      reads;
#   4. C that kept an address reads it after an `unkept` free of its arena, and
#      stops naming the free: the pointer's page was published at the call;
#   5. the same for memory C allocated in an arena it was handed: the arena
#      was marked at the call.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/unchecked.sh"
case "$(uname -s)/$(uname -m)" in
    Linux/x86_64|Linux/aarch64) ;;
    *) blz_not_here "api_test_ptr_tags_extern.sh" "Linux on x86-64 or AArch64, and this is $(uname -s)/$(uname -m)" ;;
esac
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_ptr_tags_extern.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -12 <<< "$2"; FAILS=$((FAILS + 1)); }

cat > "$TMP/cross.h" <<'C'
#include <stddef.h>
// The bits of a pointer above a user address: 0 for an address.
static inline int64_t high_bits(int64_t* p) { return (int64_t)((uint64_t)(uintptr_t)p >> 47); }
static inline int64_t* same_pointer(int64_t* p) { return p; }
// A node from the address of its `n` field, as C with the struct's layout does.
static inline Node* node_of(int64_t* n) { return (Node*)((char*)n - offsetof(Node, n)); }
C

cat > "$TMP/value.blz" <<'B'
@derive(Clone)
struct Node
    next: *Node
    n: i64
end

@derive(Equal, Hash)
struct ByAddr
    p: *i64
end

@extern(header: "cross.h")
@writes(none) @keeps(none)
fn high_bits(p: *i64) -> i64 performs unsafe
end

@extern(header: "cross.h")
@writes(none) @keeps(none)
fn same_pointer(p: *i64) -> *i64 performs unsafe
end

@extern(header: "cross.h")
@writes(none) @keeps(none)
fn node_of(n: *i64) -> *Node performs unsafe
end

fn main() performs unsafe
    mut a = Arena.new(4096)
    defer a.destroy()
    mut xs: Vec<i64> = Vec.new(&a, 4)
    xs.push(7)
    xs.push(9)
    const p: *i64 = &xs[0]
    println(high_bits(p))
    const q: *i64 = same_pointer(p)
    println(q == p)
    println(p != q)
    println(q + 1 == &xs[1])
    println(*q)
    const mine: ByAddr = ByAddr { p: p }
    const theirs: ByAddr = ByAddr { p: q }
    println(ByAddr_equal(&mine, &theirs))
    println(ByAddr_hash(&mine) == ByAddr_hash(&theirs))
    // A cycle of two nodes, the second linked back through the pointer C made:
    // its clone is a cycle of two.
    mut first: *Node = Node.alloc(&a)
    mut second: *Node = Node.alloc(&a)
    first.n = 1
    second.n = 2
    first.next = second
    second.next = node_of(&first.n)
    const copy: Node = Node_clone(first, &a)
    println(copy.next.next.next == copy.next)
    println(copy.next.next.n)
end
B
VALUE_WANT=$(printf '0\ntrue\nfalse\ntrue\n7\ntrue\ntrue\ntrue\n1')

cat > "$TMP/stored.h" <<'C'
static inline int64_t through_value(Box b) { return b.p->v; }
static inline int64_t through_pointer(Box* b) { return b->p->v; }
static inline int64_t through_buffer(N** ps, int64_t n) { int64_t s = 0; for (int64_t i = 0; i < n; i++) s += ps[i]->v; return s; }
C

cat > "$TMP/stored.blz" <<'B'
struct N
    v: i64
end

struct Box
    p: *N
end

@extern(header: "stored.h")
@writes(none) @keeps(none)
fn through_value(b: Box) -> i64 performs unsafe
end

@extern(header: "stored.h")
@writes(none) @keeps(none)
fn through_pointer(b: *Box) -> i64 performs unsafe
end

@extern(header: "stored.h")
@writes(none) @keeps(none)
fn through_buffer(ps: **N, n: i64) -> i64 performs unsafe
end

fn main() performs unsafe
    mut a = Arena.new(4096)
    defer a.destroy()
    mut n: *N = N.alloc(&a)
    n.v = 7
    println(through_value(Box { p: n }))
    mut b: *Box = Box.alloc(&a)
    b.p = n
    println(through_pointer(b))
    mut v: Vec<*N> = Vec.new(&a, 4)
    Vec_push(&v, n)
    Vec_push(&v, n)
    println(through_buffer(v.data, v.length))
end
B
STORED_WANT=$(printf '7\n7\n14')

cat > "$TMP/made.h" <<'C'
static M* made_last = NULL;
static inline M* made_in(Arena* a, int64_t v) { M* m = (M*)arena_alloc(a, (int64_t)sizeof(M)); m->v = v; made_last = m; return m; }
static inline int64_t read_made(void) { return made_last->v; }
C

cat > "$TMP/made.blz" <<'B'
struct M
    v: i64
end

@extern(header: "made.h")
@writes(none) @keeps(a) @frees(none)
fn made_in(a: *Arena, v: i64) -> *M performs unsafe
end

@extern(header: "made.h")
fn read_made() -> i64 performs unsafe
end

fn main() performs unsafe
    mut sc = Arena.new(4096)
    defer sc.destroy()
    const m: *M = made_in(&sc, 5)
    println(m.v)
    println(read_made())
end
B

# The same memory, read by the C that made it after an `unkept` free of the
# arena it was made in. The word is false: `keep` stored it in the caller's
# holder too.
cat > "$TMP/made_stale.blz" <<'B'
struct M
    v: i64
end

struct Hold
    m: *M
end

@extern(header: "made.h")
@writes(none) @keeps(a) @frees(none)
fn made_in(a: *Arena, v: i64) -> *M performs unsafe
end

@extern(header: "made.h")
fn read_made() -> i64 performs unsafe
end

fn set_m(h: *Hold, m: *M)
    h.m = m
end

fn keep(h: *Hold, a: *Arena) performs unsafe
    set_m(h, made_in(a, 5))
end

fn fill(h: *Hold) performs unsafe
    mut sc = Arena.new(4096)
    defer unkept(sc.destroy())
    keep(h, &sc)
    println(read_made())
end

fn main() performs unsafe
    mut h = Hold { m: null }
    fill(&h)
    println(read_made())
end
B
MADE_WANT=$(printf '5\n5')

cat > "$TMP/kept.h" <<'C'
static int64_t* kept_ptr = NULL;
static inline void keeper_keep(int64_t* p) { kept_ptr = p; }
static inline int64_t keeper_read(void) { return *kept_ptr; }
C

cat > "$TMP/kept.blz" <<'B'
@extern(header: "kept.h")
@writes(none) @keeps(p)
fn keeper_keep(p: *i64) performs unsafe
end

@extern(header: "kept.h")
fn keeper_read() -> i64 performs unsafe
end

struct Hold
    p: *i64
end

fn set_p(h: *Hold, n: *i64)
    h.p = n
end

fn keep(h: *Hold, a: *Arena) performs unsafe
    mut n: *i64 = arenaAllocTyped(a, 1, i64)
    raw(n[0]) = 41
    set_p(h, n)
    keeper_keep(n)
end

fn fill(h: *Hold) performs unsafe
    mut sc = Arena.new(4096)
    defer unkept(sc.destroy())
    keep(h, &sc)
    println(keeper_read())
end

fn main() performs unsafe
    mut h = Hold { p: null }
    fill(&h)
    println(keeper_read())
end
B

cd "$TMP"
# What is asked here is the runtime's own answer. The word `unkept` is false in two of the programs, whose C reads
# what its library keeps past the free (L015), and in one C is handed the address of a value's field beside
# pointers, which the lifetime checker doesn't judge (L021): that family is ablated.
export BLITZ_ABLATE=quiet,L015,L018,L021,E_UNKEPT
# both <program> <expected stdout> [args...]: the program in the two builds.
both() {
    local prog="$1" want="$2"; shift 2
    local got
    got=$("$REPO/blitz.sh" run "$prog" "$@" 2> "$TMP/$prog.err") || { fail "blz run $prog did not build or run" "$(cat "$TMP/$prog.err")"; return; }
    [ "$got" = "$want" ] || fail "$prog, in the build blz run makes, printed something else" "$got"
    got=$("$REPO/blitz.sh" run "$prog" --release "$@" 2> "$TMP/$prog.rel.err") || { fail "blz run --release $prog did not build or run" "$(cat "$TMP/$prog.rel.err")"; return; }
    [ "$got" = "$want" ] || fail "$prog, in a release build, printed something else" "$got"
}
# tagged <program> <yes|no>: whether the unit is emitted with pointer tags.
tagged() {
    (BLITZ_HOME="$REPO" "$BLITZC" "$1" "$TMP/$1.c" --checked) > "$TMP/$1.emit" 2>&1 || { fail "$1 did not compile" "$(cat "$TMP/$1.emit")"; return; }
    local has=no
    grep -q '__blitz_unit_is_checked' "$TMP/$1.c" && has=yes
    [ "$has" = "$2" ] || fail "$1 emitted with pointer tags: $has (expected $2)"
}

# 1. A pointer is its address on both sides of the call.
tagged value.blz yes
both value.blz "$VALUE_WANT"

# 2. C follows pointers the program stored.
tagged stored.blz yes
both stored.blz "$STORED_WANT"

# 3. C allocates in the program's arena.
tagged made.blz yes
both made.blz "$MADE_WANT"

# stops <program> <text> [args...]: in the build blz run makes, the program
# stops with <text> on stderr.
stops() {
    local prog="$1" text="$2"; shift 2
    "$REPO/blitz.sh" run "$prog" "$@" > "$TMP/$prog.out" 2> "$TMP/$prog.err"
    local rc=$?
    { [ "$rc" -ne 0 ] && grep -qF "$text" "$TMP/$prog.err" && grep -qF "was used after it at $prog:" "$TMP/$prog.err"; } \
        || fail "$prog did not stop naming the free and the use (exit $rc)" "$(cat "$TMP/$prog.out" "$TMP/$prog.err")"
}

# 4. C kept an address the program handed it.
tagged kept.blz yes
stops kept.blz "stale: memory freed by unkept(sc.destroy())"

# 5. C kept memory it allocated in the program's arena.
tagged made_stale.blz yes
stops made_stale.blz "stale: memory freed by unkept(sc.destroy())"

if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed"; exit 1; fi
echo "OK: pointers that cross to foreign C are addresses in both builds, and C's read of freed memory stops naming the free"
