#!/usr/bin/env bash
# Foreign C that follows a pointer the program STORED, in the build `blz run`
# makes (lib/preamble.h, "Pointer tags"). There a pointer into an arena keeps
# the generation of its page in its high bits, which is no address C can use;
# so the places an `@extern` binding reaches by type hold addresses
# (src/tc_ffi.blz, TC_extern_reach; CodeGen_emit_stored), and every other
# place keeps its check.
#
# THE GRID. A cell is one program crossing
#   REACH  how the C comes by the pointer — a struct by value, a pointer to a
#          struct, a buffer of pointers, the address of a pointer (a local's, a
#          field's), a `ptr`, a struct inside a struct, a pointer inside a
#          struct behind a pointer, a union's payload, a Vec inside a struct,
#          a Result inside a struct;
#   STORE  how the pointer came to be there — a struct literal, `alloc T {}`,
#          a spread, a field assignment (in the function, in a callee), a
#          derived clone, `Vec_push`, an element assignment, a store through a
#          pointer, an assignment after the address was taken, a variant
#          constructor, `Ok(…)`.
# Each cell must
#   1. be emitted WITH pointer tags (the rule is the precise one, not the
#      whole unit going without);
#   2. print 7, the number the C read through the stored pointer;
#   3. not print it once the emitted C stores the pointer as it is — the same
#      C with every `__BLZ_SLOT` form taken out. A cell that still prints 7
#      there proves nothing, and is reported as such.
# And the controls: in a unit with such a binding, a pointer C cannot reach is
# still checked — a read of it after an `unkept` free stops, naming the free;
# and no struct's bytes reach a byte copy (the pin rows below).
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
    *) blz_not_here "api_test_ptr_tags_extern_slots.sh" "Linux on x86-64 or AArch64, and this is $(uname -s)/$(uname -m)" ;;
esac
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_ptr_tags_slots.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
# (A program can't write `unkept`, E_UNKEPT. The compiler's own source still does, so what the runtime does for it is asked.)
export BLITZ_ABLATE=quiet,E_UNKEPT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -12 <<< "$2"; FAILS=$((FAILS + 1)); }

python3 - "$TMP" <<'PY'
import os, sys
out = sys.argv[1]
TYPES = '''@derive(Clone)
struct N
    v: i64
end

@derive(Clone)
struct Box
    p: *N
end

struct Outer
    inner: Box
end

struct Box2
    b: *Box
end

union U
    Ref(*N)
    Num(i64)
end

struct Bag
    items: Vec<*N>
end

struct Res
    r: Result<*N>
end

struct Hold
    p: *N
end

fn fill(b: *Box, n: *N)
    b.p = n
end

machine Door
    state Closed
    state Open
    state Off terminal
    on open: Closed -> Open
    on shutdown: Closed | Open -> Off
end

struct Room
    door: Door
    p: *N
end

resource Conn
    fd: i64
    p: *N
end

implement Disposable for Conn
    fn close(self: *Conn)
        self.fd = 0
    end
end

struct Desk
    scratch: Arena
    p: *N
end
'''
# reach -> (C function, Blitz binding)
REACH = {
    "value":  ("static inline int64_t see(Box b) { return b.p->v; }", "@writes(none) @keeps(none)\nfn see(b: Box) -> i64 performs unsafe\nend"),
    "struct": ("static inline int64_t see(Box* b) { return b->p->v; }", "@writes(none) @keeps(none)\nfn see(b: *Box) -> i64 performs unsafe\nend"),
    "buffer": ("static inline int64_t see(N** ps, int64_t n) { int64_t s = 0; for (int64_t i = 0; i < n; i++) s += ps[i]->v; return s; }", "@writes(none) @keeps(none)\nfn see(ps: **N, n: i64) -> i64 performs unsafe\nend"),
    "addr":   ("static inline int64_t see(N** pp) { return (*pp)->v; }", "@writes(none) @keeps(none)\nfn see(pp: **N) -> i64 performs unsafe\nend"),
    "any":    ("static inline int64_t see(void* p) { return ((Box*)p)->p->v; }", "@writes(none) @keeps(none) @frees(none)\nfn see(p: ptr) -> i64 performs unsafe\nend"),
    "nested": ("static inline int64_t see(Outer* o) { return o->inner.p->v; }", "@writes(none) @keeps(none)\nfn see(o: *Outer) -> i64 performs unsafe\nend"),
    "behind": ("static inline int64_t see(Box2* b) { return b->b->p->v; }", "@writes(none) @keeps(none)\nfn see(b: *Box2) -> i64 performs unsafe\nend"),
    "union":  ("static inline int64_t see(U* u) { return u->payload.Ref->v; }", "@writes(none) @keeps(none)\nfn see(u: *U) -> i64 performs unsafe\nend"),
    "vec":    ("static inline int64_t see(Bag* b) { return b->items.data[0]->v; }", "@writes(none) @keeps(none) @frees(none)\nfn see(b: *Bag) -> i64 performs unsafe\nend"),
    "result": ("static inline int64_t see(Res* r) { return r->r.value->v; }", "@writes(none) @keeps(none) @frees(none)\nfn see(r: *Res) -> i64 performs unsafe\nend"),
    # A machine (its state: an enumeration), a resource (laid out like a
    # struct) and a runtime type held by value (an Arena: the preamble's
    # typedef, an opaque handle) beside the pointer C reads.
    "machine":  ("static inline int64_t see(Room* r) { return r->p->v; }", "@writes(none) @keeps(none) @frees(none)\nfn see(r: *Room) -> i64 performs unsafe\nend"),
    "resource": ("static inline int64_t see(Conn* c) { return c->p->v; }", "@writes(none) @keeps(none) @frees(none)\nfn see(c: *Conn) -> i64 performs unsafe\nend"),
    "runtime":  ("static inline int64_t see(Desk* d) { return d->p->v; }", "@writes(none) @keeps(none) @frees(none)\nfn see(d: *Desk) -> i64 performs unsafe\nend"),
}
# (reach, store, body of main after `n` is a node holding 7 in arena `a`)
CELLS = [
    ("value", "literal", "println(see(Box { p: n }))"),
    ("value", "assign", "mut b: Box = Box { p: null }\n    b.p = n\n    println(see(b))"),
    ("value", "spread", "const base: Box = Box { p: null }\n    println(see(Box { ...base, p: n }))"),
    ("value", "clone", "const b: Box = Box { p: n }\n    println(see(Box_clone(&b, &a)))"),
    ("value", "callee", "mut b: Box = Box { p: null }\n    fill(&b, n)\n    println(see(b))"),
    ("struct", "alloc_literal", "const b: *Box = alloc Box { p: n }\n    println(see(b))"),
    ("struct", "assign", "mut b: *Box = Box.alloc(&a)\n    b.p = n\n    println(see(b))"),
    ("struct", "local", "mut b: Box = Box { p: n }\n    println(see(&b))"),
    ("struct", "clone", "const b: Box = Box { p: n }\n    mut c: Box = Box_clone(&b, &a)\n    println(see(&c))"),
    ("buffer", "push", "mut v: Vec<*N> = Vec.new(&a, 4)\n    Vec_push<*N>(&v, n)\n    println(see(v.data, v.length))"),
    ("buffer", "element", "mut v: Vec<*N> = Vec.new(&a, 4)\n    Vec_push<*N>(&v, null)\n    v[0] = n\n    println(see(v.data, v.length))"),
    ("addr", "local", "println(see(&n))"),
    ("addr", "field", "mut h: Hold = Hold { p: n }\n    println(see(&h.p))"),
    ("addr", "assign_after", "mut m: *N = null\n    const pp: **N = &m\n    m = n\n    println(see(pp))"),
    ("addr", "through_pointer", "mut m: *N = null\n    const pp: **N = &m\n    raw(pp[0]) = n\n    println(see(pp))"),
    ("any", "literal", "mut b: Box = Box { p: n }\n    println(see(&b))"),
    ("nested", "literal", "mut o: Outer = Outer { inner: Box { p: n } }\n    println(see(&o))"),
    ("nested", "assign", "mut o: Outer = Outer { inner: Box { p: null } }\n    o.inner.p = n\n    println(see(&o))"),
    ("behind", "literal", "mut b: Box = Box { p: n }\n    mut b2: Box2 = Box2 { b: &b }\n    println(see(&b2))"),
    ("union", "variant", "mut u: U = U.Ref(n)\n    println(see(&u))"),
    ("vec", "push", "mut bag: Bag = Bag { items: Vec.new(&a, 2) }\n    Vec_push<*N>(&bag.items, n)\n    println(see(&bag))"),
    ("result", "ok", "mut r: Res = Res { r: Ok(n) }\n    println(see(&r))"),
    ("machine", "literal", "mut r: Room = Room { door: Door { state: Door.Closed }, p: n }\n    println(see(&r))"),
    ("machine", "assign", "mut r: Room = Room { door: Door { state: Door.Closed }, p: null }\n    r.p = n\n    println(see(&r))"),
    ("resource", "literal", "mut c: Conn = Conn { fd: 3, p: n }\n    println(see(&c))"),
    ("runtime", "assign", "mut d: *Desk = Desk.alloc(&a)\n    d.p = n\n    println(see(d))"),
]
names = []
for reach, store, body in CELLS:
    name = reach + "_" + store
    names.append(name)
    d = os.path.join(out, name)
    os.makedirs(d)
    c_fn, binding = REACH[reach]
    open(os.path.join(d, "see.h"), "w").write(c_fn + "\n")
    open(os.path.join(d, "main.blz"), "w").write(TYPES + '\n@extern(header: "see.h")\n' + binding + '''

fn main() performs unsafe
    mut a = Arena.new(4096)
    defer a.destroy()
    mut n: *N = N.alloc(&a)
    n.v = 7
    ''' + body + "\nend\n")
open(os.path.join(out, "cells.txt"), "w").write("\n".join(names) + "\n")
PY

TAGS="-DBLITZ_UNKEPT_RETIRE=1 -DBLITZ_PTR_TAGS=1"
VACUOUS=""
while read -r cell; do
    d="$TMP/$cell"
    # The `runtime` cell's `Desk` keeps an `Arena` by value in a field, which
    # L020 refuses; what is measured here is the C layout of such a struct, so
    # every cell is emitted with L020 ablated (no other cell holds one).
    if ! (cd "$d" && BLITZ_ABLATE=quiet,L015,L018,L020,L021,E_UNKEPT BLITZ_HOME="$REPO" "$BLITZC" main.blz "$d/main.c" --checked) > "$d/emit.log" 2>&1; then
        fail "$cell: did not compile" "$(cat "$d/emit.log")"; continue
    fi
    grep -q '__blitz_unit_is_checked' "$d/main.c" || { fail "$cell: emitted without pointer tags"; continue; }
    if ! "$CC_EDIT" $BLZ_CSEM -w -O0 $TAGS -I "$REPO/lib" -I "$d" "$d/main.c" -o "$d/run" -lm -lpthread 2> "$d/cc.log"; then
        fail "$cell: $CC_EDIT rejected its C" "$(tail -5 "$d/cc.log")"; continue
    fi
    got=$("$d/run" 2> "$d/run.err"); rc=$?
    { [ "$rc" -eq 0 ] && [ "$got" = "7" ]; } || { fail "$cell: printed '$got' (exit $rc), not 7" "$(cat "$d/run.err")"; continue; }
    # 3. The same C with the pointer stored as it is.
    sed -e 's/__BLZ_ADDR_SLOT(/\&(/g' -e 's/__BLZ_RESLOT(/__BLZ_RETAG(/g' -e 's/__blitz_slot_arena(/(/g' -e 's/__BLZ_SLOT(/(/g' "$d/main.c" > "$d/plain.c"
    if "$CC_EDIT" $BLZ_CSEM -w -O0 $TAGS -I "$REPO/lib" -I "$d" "$d/plain.c" -o "$d/plain" -lm -lpthread 2> "$d/cc2.log"; then
        got=$("$d/plain" 2> /dev/null); rc=$?
        { [ "$rc" -eq 0 ] && [ "$got" = "7" ]; } && VACUOUS="$VACUOUS $cell"
    else
        fail "$cell: its C with the forms taken out did not compile" "$(tail -5 "$d/cc2.log")"
    fi
done < "$TMP/cells.txt"
[ -z "$VACUOUS" ] || fail "these cells print 7 with the pointer stored as it is, so they prove nothing:$VACUOUS"

# The control: a pointer C cannot reach is still checked in such a unit.
mkdir -p "$TMP/control"
cat > "$TMP/control/see.h" <<'C'
static inline int64_t see(Box* b) { return b->p->v; }
C
cat > "$TMP/control/main.blz" <<'B'
struct N
    v: i64
end

struct Box
    p: *N
end

struct M
    v: i64
end

struct Keeps
    m: *M
end

@extern(header: "see.h")
@writes(none) @keeps(none)
fn see(b: *Box) -> i64 performs unsafe
end

fn set_m(k: *Keeps, m: *M)
    k.m = m
end

fn keep(k: *Keeps, a: *Arena)
    mut m: *M = M.alloc(a)
    m.v = 3
    set_m(k, m)
end

fn fill(k: *Keeps)
    mut sc = Arena.new(4096)
    defer unkept(sc.destroy())
    keep(k, &sc)
end

fn main() performs unsafe
    mut a = Arena.new(4096)
    defer a.destroy()
    mut n: *N = N.alloc(&a)
    n.v = 7
    mut b: Box = Box { p: n }
    println(see(&b))
    mut k: Keeps = Keeps { m: null }
    fill(&k)
    println(k.m.v)
end
B
(cd "$TMP/control" && "$REPO/blitz.sh" run main.blz > out.txt 2> err.txt); RC=$?
{ [ "$RC" -ne 0 ] && grep -qF "stale: memory freed by unkept(sc.destroy())" "$TMP/control/err.txt"; } \
    || fail "control: a pointer foreign C cannot reach was not checked (exit $RC)" "$(cat "$TMP/control/out.txt" "$TMP/control/err.txt")"

# Nothing a program declares leaves the walk undecided: a machine is its state,
# a resource lays out like a struct, a runtime type is its preamble typedef (the
# machine, resource and runtime cells above). And on the Blitz side no struct's
# bytes can land on another's: there is no pointer cast — a `*T` meets a `*u8`
# slot only when T is u8, and a `ptr` meets none — so Memcpy, and std/'s own
# byte copies, move bytes and never a struct C cannot reach onto one it can.
# The one way an address reaches C untyped is a `ptr`, and a type converted to
# one is C-reachable exactly when C reads a `ptr` (TC_note_ptr_conversion).
# IF A POINTER CAST IS EVER ADDED, the rejection rows below must fail, and the
# rule that decides what C can reach (src/tc_ffi.blz, TC_extern_reach) must be
# revisited: a struct's bytes copied over a C-readable one would carry tagged
# pointers into memory C reads.
PIN_TYPES='struct N
    v: i64
end

struct Box
    p: *N
end
'
# pin_reject <name> <expected text> <body of main, a and n in scope>
pin_reject() {
    mkdir -p "$TMP/pin_$1"
    { printf '%s\n' "$PIN_TYPES"; printf '%s\n' "${4:-}"; printf 'fn main() performs unsafe\n    mut a = Arena.new(4096)\n    defer a.destroy()\n    mut n: *N = N.alloc(&a)\n    %s\nend\n' "$3"; } > "$TMP/pin_$1/main.blz"
    local out
    if out=$(cd "$TMP/pin_$1" && BLITZ_HOME="$REPO" "$BLITZC" main.blz main.c --checked 2>&1); then
        fail "pin $1: compiled — a struct's bytes reached a byte copy" "$out"
    elif ! grep -qF -- "$2" <<< "$out"; then
        fail "pin $1: rejected, but not with '$2'" "$out"
    fi
}
pin_reject plain "E_ARG_TYPE: argument 1 of 'Memcpy' is declared '*u8' but got '*Box'" 'mut b1: Box = Box { p: n }
    mut b2: Box = Box { p: null }
    Memcpy(&b2, &b1, 16)'
pin_reject generic "E_ARG_TYPE: in \`copy_into<Box>\`" 'mut b1: Box = Box { p: n }
    mut b2: Box = Box { p: null }
    copy_into<Box>(&b2, &b1)' 'generic fn copy_into<T>(dst: *T, src: *T)
    Memcpy(dst, src, sizeof(T))
end
'
pin_reject via_ptr "E_ARG_TYPE: argument 1 of 'Memcpy' is declared '*u8' but got 'ptr'" 'mut b1: Box = Box { p: n }
    mut b2: Box = Box { p: null }
    const s: ptr = &b1
    const d: ptr = &b2
    Memcpy(d, s, 16)'
pin_reject raw_copy "Mem_rawCopy" 'mut b1: Box = Box { p: n }
    mut b2: Box = Box { p: null }
    Mem_rawCopy(&b2, &b1, 16)'

# A `ptr` conversion makes its type C-reachable exactly when C reads a `ptr`:
# the same program stores Box's pointer as an address (__BLZ_SLOT) when a
# binding takes a `ptr`, and keeps its tag when none does.
pin_ptr() {  # <name> <binding>
    mkdir -p "$TMP/pin_$1"
    printf 'static inline int64_t see(void* p) { return p != 0; }\nstatic inline int64_t count(int64_t k) { return k; }\n' > "$TMP/pin_$1/see.h"
    { printf '%s\n' "$PIN_TYPES"; printf '@extern(header: "see.h")\n%s\n\n' "$2"
      printf 'fn main() performs unsafe\n    mut a = Arena.new(4096)\n    defer a.destroy()\n    mut n: *N = N.alloc(&a)\n    mut b: Box = Box { p: null }\n    b.p = n\n    const q: ptr = &b\n    println(q != null)\n    println(%s)\nend\n' "$3"; } > "$TMP/pin_$1/main.blz"
    (cd "$TMP/pin_$1" && BLITZ_HOME="$REPO" "$BLITZC" main.blz main.c --checked) > "$TMP/pin_$1/emit.log" 2>&1 \
        || { fail "pin $1: did not compile" "$(cat "$TMP/pin_$1/emit.log")"; return 1; }
    grep -q '__blitz_unit_is_checked' "$TMP/pin_$1/main.c" || fail "pin $1: emitted without pointer tags"
}
if pin_ptr ptr_read '@writes(none) @keeps(none) @frees(none)
fn see(p: ptr) -> i64 performs unsafe
end' 'see(q)'; then
    grep -q '__BLZ_SLOT(' "$TMP/pin_ptr_read/main.c" || fail "pin ptr_read: C reads a ptr made from a *Box, and Box's pointer was not stored as an address"
fi
if pin_ptr ptr_unread 'fn count(k: i64) -> i64 performs unsafe
end' 'count(1)'; then
    grep -q '__BLZ_SLOT(' "$TMP/pin_ptr_unread/main.c" && fail "pin ptr_unread: no binding reads a ptr, yet Box's pointer was stored as an address"
fi

N=$(wc -l < "$TMP/cells.txt")
if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed over $N cells"; exit 1; fi
echo "OK: $N cells — foreign C reads the address of every pointer the program stored where it can reach, each cell fails without the rule, and other pointers stay checked"
