#!/usr/bin/env bash
# What the verifier may say of an `ensure` once it knows what a writer writes
# (#1234): the verdict of a template is that of the instances the program makes
# of it (CV_judge_instances), a call that only takes memory from an arena writes
# no object of the program (CVTypes_takes_memory), and a function that only fills
# slots of what it is handed writes those slots (CVTypes_fills_slots). A pointer to
# a number reaches a field only where its address was taken and stayed
# (CVTypes_take_all).
#
# Pinned both ways. Every proven row has a neighbour the same writer reaches,
# which must stay a runtime check; each neighbour that a program can run is run,
# and stops where its clause is false. A `Vec` whose header lies in its own buffer
# (#423) needs nothing unsafe to be written, and is the instance `push` is not
# proven in.
#
# The certificate says of how many instances it speaks, and one over several
# programs says `proven` only where each of them does.
#
# Needs the api_test shape: the subject is the verifier's verdict, which a `test`
# block never sees (the check is emitted either way).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_contract_instances.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
export BLITZ_HOME="$REPO"
unset BLITZ_VERIFY_STRICT
source "$REPO/tools/cflags.sh"
fail() { echo "FAIL: $*"; exit 1; }

# note <fn>: what the verdict of its first ensure reads, in OUT.
note() { grep -E "^C00[12]: .*: ensure .* in '$1'" <<< "$OUT" | head -1 || true; }
proven() { [[ "$(note "$1")" == C001* ]] || fail "$1 must be proven, got: $(note "$1")"; }
runtime() { [[ "$(note "$1")" == C002* ]] || fail "$1 must stay a runtime check, got: $(note "$1")"; }
# build <file>: its verdicts in OUT, and the program itself as ./prog.
build() {
    OUT=$("$BLITZC" verify "$1" 2>&1) || fail "$1 must verify: $OUT"
    "$BLITZC" run "$1" prog.c > run.out 2>&1 || fail "$1 must compile: $(cat run.out)"
    gcc $BLZ_CSEM -I "$REPO/lib" -I . prog.c -o prog -w -lm || fail "$1 must link"
}
# stops <case> <text>: the program, asked for that case, stops saying so.
stops() {
    local o; o=$(./prog 2>&1 <<< "$1") && fail "$1 must stop, and ran: $o"
    grep -qF -- "$2" <<< "$o" || fail "$1 must stop with '$2', got: $o"
}
runs() { local o; o=$(./prog 2>&1 <<< "$1") || fail "$1 must run: $o"; }

# --- A template's clause, over the types the program gives it
cat > lib.txt <<'BLZ'
struct Node
    id: i64
    kids: Vec<Node>
end

struct Deep
    inner: Node
end

generic fn put_first<T>(v: *Vec<T>, x: T)
    ensure v.length == old(v.length)
    if v.length > 0 v[0] = x end
end

generic fn grow<T>(v: *Vec<T>, x: T) -> Result<void>
    ensure v.length == old(v.length) + 1
    v.push(x)?
    return Ok()
end

// A push that failed left the Vec as it was, and nobody asked it.
generic fn grow_unasked<T>(v: *Vec<T>, x: T)
    ensure v.length == old(v.length) + 1
    v.push(x)
end

generic fn unused<T>(v: *Vec<T>, x: T)
    ensure v.length == old(v.length)
    if v.length > 0 v[0] = x end
end
BLZ
cat lib.txt - > apart.blz <<'BLZ'

fn main()
    mut a: Vec<i64> = Vec.new(ambient, 2)
    mut b: Vec<string> = Vec.new(ambient, 2)
    mut c: Vec<Vec<i64>> = Vec.new(ambient, 2)
    mut d: Vec<Deep> = Vec.new(ambient, 2)
    _ = grow<i64>(&a, 1)
    _ = grow<string>(&b, "x")
    _ = grow<Vec<i64>>(&c, a)
    _ = grow<Deep>(&d, Deep { inner: Node { id: 1, kids: Vec.new(ambient, 1) } })
    grow_unasked<i64>(&a, 3)
    put_first<i64>(&a, 2)
    put_first<string>(&b, "y")
    put_first<Vec<i64>>(&c, a)
    put_first<Deep>(&d, d[0])
    println(a.length + b.length + c.length + d.length)
end
BLZ
build apart.blz
[[ "$(note put_first)" == "C001: Proven: ensure v.length == old(v.length) in 'put_first' [symbolic, in each of the program's instances: 4]" ]] || fail "put_first over four types apart from their own header: $(note put_first)"
proven grow
runtime grow_unasked
runtime unused
runs any

# The same, with an element that holds a header of its own type by value.
cat lib.txt - > own.blz <<'BLZ'

fn main()
    const k: string = (Stdin.readLine(ambient, 40) ?? "").trim(ambient)
    mut a: Vec<i64> = Vec.new(ambient, 2)
    _ = grow<i64>(&a, 1)
    put_first<i64>(&a, 2)
    mut c: Vec<Node> = Vec.new(ambient, 8)
    _ = grow<Node>(&c, Node { id: 0, kids: Vec.new(ambient, 4) })
    const saved: Vec<Node> = c
    _ = grow<Node>(&c, Node { id: 1, kids: Vec.new(ambient, 4) })
    c[0].kids = saved
    c[1].kids = saved
    // The header of `c[0].kids` lies in the slot it is asked to write.
    if k.eq("put") put_first<Node>(&c[0].kids, Node { id: 7, kids: Vec.new(ambient, 4) }) end
    // The header of `c[1].kids` lies in the slot the next element goes to.
    if k.eq("push") c[1].kids.push(Node { id: 7, kids: Vec.new(ambient, 4) }) end
end
BLZ
build own.blz
[[ "$(note put_first)" == "C002: Runtime check: ensure v.length == old(v.length) in 'put_first' [proven in 1 of its 2 instances; checked in put_first<Node>]" ]] || fail "put_first with a Node among its instances: $(note put_first)"
runs none
stops put "postcondition: v.length == old(v.length) (0 == 1) — put_first"
stops push "postcondition: v.length == old(v.length) + 1 (1 == 2) — Vec_push"

# The certificate's rows: one program's, and both programs'.
"$BLITZC" cert apart.blz > one.json 2> one.err || fail "the certificate of apart.blz: $(cat one.err)"
"$BLITZC" cert apart.blz own.blz > two.json 2> two.err || fail "the certificate of both: $(cat two.err)"
"$BLITZC" cert own.blz apart.blz > two2.json 2> two.err || fail "the certificate of both: $(cat two.err)"
python3 - <<'PY' || fail "the certificate's rows"
import json
def row(f, fn, pred):
    r = [c for c in json.load(open(f))["contracts"] if c["fn"] == fn and c["predicate"] == pred and c["clause"] == "ensure"]
    assert len(r) == 1, (f, fn, r)
    return r[0]["status"], r[0].get("proven_in"), r[0].get("instances")
bad = 0
def want(got, w):
    global bad
    if got != w: print("got", got, "want", w); bad = 1
P = "v.length == old(v.length) + 1"
want(row("one.json", "Vec_push", P), ("proven", 4, 4))
want(row("one.json", "put_first", "v.length == old(v.length)"), ("proven", 4, 4))
# No instance, and a clause whose one verdict speaks for the declaration.
want(row("one.json", "unused", "v.length == old(v.length)"), ("runtime", None, None))
want(row("one.json", "Vec_pop", "v.length == old(v.length) - 1"), ("proven", None, None))
# In either order, one program's runtime check is the certificate's. (own.blz has
# three: i64, Node, and the string that the prelude's own functions push.)
for f in ("two.json", "two2.json"):
    want(row(f, "Vec_push", P), ("runtime", 6, 7))
raise SystemExit(bad)
PY

# A program whose own types lower a clause of std/ is told which did it.
cp apart.blz p.blz; "$BLITZC" cert p.blz > before.json 2>/dev/null; cp own.blz p.blz; "$BLITZC" cert p.blz > after.json 2>/dev/null
SAID=$("$BLITZC" cert diff before.json after.json 2>&1) && fail "a clause that is no longer proven is a decrease: $SAID"
grep -qF "ensure \`v.length == old(v.length) + 1\` of Vec_push: proven -> runtime (proven in 2 of 3 instances; checked in Vec_push<Node>)" <<< "$SAID" || fail "the diff must name the instance: $SAID"

# --- Memory taken from an arena, and a call that does more
cat > mem.blz <<'BLZ'
struct Buf
    n: i64
    arena: *Arena
end

@derive(Destroy)
struct Res
    at: *Buf
end

fn Res_destroy(self: *Res)
    self.at.n = 9
end

fn t_take(b: *Buf, k: i64)
ensure b.n == old(b.n)
    mut d: *u8 = b.arena.allocBytes(k + 1)
    raw(d[0]) = 0
end

fn mk(a: *Arena, b: *Buf) -> *u8
    b.n = 7
    return a.allocBytes(8)
end

fn f_helper(b: *Buf, a: *Arena) -> i64
ensure b.n == old(b.n)
    const p: *u8 = mk(a, b)
    return 0
end

fn f_reset(b: *Buf, a: *Arena) -> i64
ensure b.n == old(b.n)
    a.reset()
    return 0
end

fn main()
    const k: string = (Stdin.readLine(ambient, 40) ?? "").trim(ambient)
    mut b: Buf = Buf { n: 1, arena: ambient }
    if k.eq("t_take") t_take(&b, 3) end
    if k.eq("f_helper") println(f_helper(&b, ambient)) end
    if k.eq("f_reset")
        mut a = Arena.new(4096)
        defer a.destroy()
        mut r: *Res = alloc_res(&a, &b)
        println(f_reset(&b, &a))
    end
end

fn alloc_res(a: *Arena, b: *Buf) -> *Res
    mut r: *Res = Res_allocTracked(a)
    r.at = b
    return r
end
BLZ
build mem.blz
proven t_take
runs t_take
runtime f_helper
stops f_helper "postcondition: b.n == old(b.n) (7 == 1) — f_helper"
# A reset runs the cleanups of what the arena holds, which are the program's.
runtime f_reset
stops f_reset "postcondition: b.n == old(b.n) (9 == 1) — f_reset"

# --- A callee that fills slots of what it is handed, and callees that do not
cat > slots.blz <<'BLZ'
struct C
    n: i64
    p: *C
    v: Vec<i64>
end
struct E
    n: i64
    v: Vec<i64>
end
generic fn fill<T>(p: *T, x: T, k: i64)
    for i in 0 .. k
        raw(p[i]) = x
    end
end
generic fn walk<T>(p: *T, q: *T, x: T)
    mut r: *T = p
    r = q
    raw(r[0]) = x
end
fn deep(p: *C, x: i64)
    raw(p[0]).p.n = x
end
generic fn disp<T>(p: *T, x: T)
    const o: T = displace(raw(p[0]), x)
end
fn t_other(c: *C, d: **C, x: *C) -> i64
ensure c.n == old(c.n)
    fill<*C>(d, x, 1)
    return 0
end
fn t_vec(c: *C, d: *Vec<string>, x: Vec<string>) -> i64
ensure c.v.length == old(c.v.length)
    fill<Vec<string>>(d, x, 1)
    return 0
end
fn f_same(c: *C, d: *C, x: C) -> i64
ensure c.n == old(c.n)
    fill<C>(d, x, 1)
    return 0
end
fn f_embedded(c: *E, d: *Vec<i64>, x: Vec<i64>) -> i64
ensure c.v.length == old(c.v.length)
    fill<Vec<i64>>(d, x, 1)
    return 0
end
struct S
    p: *C
end
fn f_swung(c: *S, d: **C, x: *C) -> i64
ensure c.p.n == old(c.p.n)
    fill<*C>(d, x, 1)
    return 0
end
fn f_walk(c: *C, d: *C, x: C) -> i64
ensure c.n == old(c.n)
    walk<C>(d, d, x)
    return 0
end
fn f_deep(c: *C, d: *C) -> i64
ensure c.n == old(c.n)
    deep(d, 55)
    return 0
end
fn f_disp(c: *C, d: *C, x: C) -> i64
ensure c.n == old(c.n)
    disp<C>(d, x)
    return 0
end
fn f_displace(c: *C, w: Vec<i64>) -> i64
ensure c.v.length == old(c.v.length)
    const o: Vec<i64> = displace(c.v, w)
    return o.length
end
fn f_emb(w: Vec<i64>) allocs
    mut e: E = E { n: 1, v: Vec.new(ambient, 2) }
    println(w.length)
end
fn f_sw(z: *C) allocs
    mut b: C = C { n: 2, p: null, v: Vec.new(ambient, 2) }
    mut e: S = S { p: &b }
    println(z.n)
end
fn main()
    mut b: C = C { n: 2, p: null, v: Vec.new(ambient, 2) }
    mut c: C = C { n: 1, p: &b, v: Vec.new(ambient, 2) }
    mut z: C = C { n: 77, p: &c, v: Vec.new(ambient, 2) }
    c.p = &b
    b.p = &c
    z.v.push(3)
    mut s: Vec<string> = Vec.new(ambient, 2)
    const k: string = (Stdin.readLine(ambient, 40) ?? "").trim(ambient)
    if k.eq("t_other")
        mut q: *C = &b
        println(t_other(&c, &q, &z))
    end
    if k.eq("t_vec") println(t_vec(&c, &s, s)) end
    if k.eq("f_same") println(f_same(&c, &c, z)) end
    if k.eq("f_embedded") f_emb(z.v) end
    if k.eq("f_swung") f_sw(&z) end
    if k.eq("f_walk") println(f_walk(&c, &c, z)) end
    if k.eq("f_deep") println(f_deep(&c, &b)) end
    if k.eq("f_disp") println(f_disp(&c, &c, z)) end
    if k.eq("f_displace") println(f_displace(&c, z.v)) end
end
BLZ
build slots.blz
for f in t_other t_vec; do proven $f; runs $f; done
# (No program can hand the address these two ask about: L021. The verdict does
# not lean on that.)
runtime f_embedded
runtime f_swung
runtime f_same;     stops f_same "postcondition: c.n == old(c.n) (77 == 1) — f_same"
runtime f_walk;     stops f_walk "postcondition: c.n == old(c.n) (77 == 1) — f_walk"
runtime f_deep;     stops f_deep "postcondition: c.n == old(c.n) (55 == 1) — f_deep"
runtime f_disp;     stops f_disp "postcondition: c.n == old(c.n) (77 == 1) — f_disp"
runtime f_displace; stops f_displace "postcondition: c.v.length == old(c.v.length) (1 == 0) — f_displace"

# --- An address of a field that is a number. Handed to a function that leaves it
# where it is, it reaches that field, in whatever function; one that moves, or is kept, may land on the
# field beside it, so one of those in a program puts every such field in reach.
cat > stays.blz <<'BLZ'
struct C
    n: i64
    m: i64
end

fn out(p: *i64)
    raw(p[0]) = 5
end

fn out2(p: *i64)
    out(p)
end

fn star(p: *i64)
    *p = 5
end

fn t_out(c: *C, q: *C) -> i64
    ensure c.n == old(c.n)
    out(&q.m)
    return 0
end

fn t_out2(c: *C, q: *C) -> i64
    ensure c.n == old(c.n)
    out2(&q.m)
    return 0
end

fn t_star(c: *C, q: *C) -> i64
    ensure c.n == old(c.n)
    star(&q.m)
    return 0
end

fn t_two(c: *C, q: *C) -> i64
    ensure c.n == old(c.n)
    out(&q.m)
    mut x: i64 = 0
    out(&x)
    return x
end

fn main()
    const k: string = (Stdin.readLine(ambient, 40) ?? "").trim(ambient)
    mut c: C = C { n: 1, m: 2 }
    if k.eq("t_out") println(t_out(&c, &c)) end
    if k.eq("t_out2") println(t_out2(&c, &c)) end
    if k.eq("t_star") println(t_star(&c, &c)) end
    if k.eq("t_two") println(t_two(&c, &c)) end
end
BLZ
build stays.blz
for f in t_out t_out2 t_star t_two; do proven $f; runs $f; done

cat > moves.txt <<'BLZ'
struct C
    n: i64
    m: i64
end

fn out(p: *i64)
    raw(p[0]) = 5
end

fn out2(p: *i64)
    out(p)
end

fn star(p: *i64)
    *p = 5
end

fn nextdoor(p: *i64)
    raw(p[0 - 1]) = 99
end

fn var(p: *i64, i: i64)
    raw(p[i]) = 99
end

struct Keep
    p: *i64
end

fn kept(k: *Keep, p: *i64)
    k.p = p
end

fn back(p: *i64) -> *i64
    return p
end

fn loc(p: *i64)
    const r: *i64 = p
    raw(r[0 - 1]) = 99
end

fn rec(p: *i64, k: i64)
    if k > 0 rec(p, k - 1) end
    raw(p[0]) = 1
end

fn down(p: *i64, k: i64)
    if k > 0 down(p - 1, k - 1) else raw(p[0]) = 99 end
end

fn f(c: *C, q: *C) -> i64
    ensure c.n == old(c.n)
BLZ
# moves <name> <body>: the program whose `f` does that.
moves() {
    { cat moves.txt; printf '%s\n' "$2" "end" "" "fn main()" "    mut c: C = C { n: 1, m: 2 }" "    println(f(&c, &c))" "end"; } > "$1.blz"
    build "$1.blz"
    runtime f
}
moves same '    out(&q.n)
    return 0'
stops any "postcondition: c.n == old(c.n) (5 == 1) — f"
moves displace '    return displace(q.n, 99)'
stops any "postcondition: c.n == old(c.n) (99 == 1) — f"
moves next '    nextdoor(&q.m)
    return 0'
stops any "postcondition: c.n == old(c.n) (99 == 1) — f"
moves var '    var(&q.m, 0 - 1)
    return 0'
stops any "postcondition: c.n == old(c.n) (99 == 1) — f"
moves local '    const p: *i64 = &q.m
    raw(p[0 - 1]) = 99
    return 0'
stops any "postcondition: c.n == old(c.n) (99 == 1) — f"
moves loc '    loc(&q.m)
    return 0'
stops any "postcondition: c.n == old(c.n) (99 == 1) — f"
moves back '    const p: *i64 = back(&q.m)
    raw(p[0 - 1]) = 99
    return 0'
stops any "postcondition: c.n == old(c.n) (99 == 1) — f"
moves kept '    mut k: Keep = Keep { p: null }
    kept(&k, &q.m)
    raw(k.p[0 - 1]) = 99
    return 0'
stops any "postcondition: c.n == old(c.n) (99 == 1) — f"
# One that hands the address to itself and writes only there leaves it.
{ cat moves.txt; printf '%s\n' "    rec(&q.m, 2)" "    return 0" "end" "" "fn main()" "    mut c: C = C { n: 1, m: 2 }" "    println(f(&c, &c))" "end"; } > rec.blz
build rec.blz
proven f
runs any
moves down '    down(&q.m, 1)
    return 0'
stops any "postcondition: c.n == old(c.n) (99 == 1) — f"

# What a callee does with the address it is handed: a closed list leaves it where it
# is, and everything else hands it on, though it reads `p[0]` and no other cell. Each
# of these keeps it, and another function writes the field beside through it.
cat > keep1.txt <<'BLZ'
struct C
    m: i64
    n: i64
end
struct H
    k: *i64
end
struct W
    a: i64
end
generic struct G<T>
    p: *T
end
fn back(p: *i64) -> *i64
    return p
end
fn i64_note(self: *i64, h: *H)
    h.k = self
end
fn note_i64(self: *i64, h: *H)
    h.k = self
end
fn apply(f: fn(i64) -> i64) -> i64
    return f(1)
end
fn plus(x: i64) -> i64
    return x + 1
end
generic fn same<T>(p: *T) -> *T
    return &raw(p[0])
end
BLZ
cat > keep2.txt <<'BLZ'
fn poke(h: *H)
    if h.k != null raw(h.k[1]) = 99 end
end
fn f(c: *C, h: *H) -> i64
ensure c.n == old(c.n)
    poke(h)
    return 1
end
fn main() performs stdio
    mut c = C { m: 1, n: 2 }
    mut h = H { k: null }
    keep(&c.m, &h)
    println(f(&c, &h))
end
BLZ
# keeps <leaves|hands> <body of the callee>
keeps() {
    { cat keep1.txt; printf '%s\n' "fn keep(p: *i64, h: *H) allocs" "$2" "end"; cat keep2.txt; } > keep.blz
    build keep.blz
    if [ "$1" = leaves ]; then proven f; runs any; else runtime f; stops any "postcondition: c.n == old(c.n) (99 == 2) — f"; fi
}
keeps hands '    h.k = &raw(p[0])'
keeps hands '    h.k = &(*p)'
keeps hands '    h.k = &*p'
keeps hands '    const q: *i64 = &raw(p[0])
    h.k = q'
keeps hands '    h.k = back(&raw(p[0]))'
keeps hands '    h.k = p'
keeps hands '    h.k = p + 0'
keeps hands '    raw(p[0]).note(h)'
keeps hands '    (*p).note(h)'
keeps hands '    raw(h[0]) = H { k: &raw(p[0]) }'
keeps hands '    raw(h[0]) = H { k: p }'
keeps hands '    println(apply(fn(x: i64) -> i64
        h.k = p
        return x
    end))'
keeps hands '    println(apply(fn(x: i64) -> i64
        h.k = &raw(p[0])
        return x
    end))'
keeps hands '    h.k = same<i64>(p)'
keeps hands '    mut q: *i64 = null
    if raw(p[0]) == 1 q = p end
    h.k = q'
keeps hands '    const g: G<i64> = G<i64> { p: p }
    h.k = g.p'
keeps hands '    h.k = &raw(p[0 + 0])'
keeps leaves '    raw(p[0]) = 5'
keeps leaves '    *p = 5'
keeps leaves '    println(raw(p[0]) + 1)'
keeps leaves '    const x: i64 = raw(p[0])
    println(x)'
keeps leaves '    println(plus(raw(p[0])))'
keeps leaves '    if raw(p[0]) > 0 println(1) end'
keeps leaves '    println(f"{raw(p[0])} {raw(p[0]):>4}")'
keeps leaves '    const w: W = W { a: raw(p[0]) }
    println(w.a)'
keeps leaves '    for i in 0 .. raw(p[0])
        println(i)
    end'
keeps leaves '    if p != null raw(p[0]) = raw(p[0]) + 1 end'
keeps leaves '    match raw(p[0])
        case 1 => println(1)
        case _ => println(2)
    end'
keeps leaves '    println(raw(p[0]))'
keeps leaves '    println(apply(fn(x: i64) -> i64
        return raw(p[0]) + x
    end))'

# A function of a C library may hand out the address of a field: no `&` says so.
cat > hand.h <<'H'
#ifndef HAND_H
#define HAND_H
#include <stdint.h>
static inline int64_t *hand_out(void *c) { return (int64_t *)c; }
#endif
H
cat > ext.blz <<'BLZ'
struct C
    n: i64
    m: i64
end

@extern(header: "hand.h", symbol: "hand_out")
@writes(none) @keeps(none)
fn hand_out(c: *C) -> *i64 performs unsafe
end

fn f(c: *C, p: *i64) -> i64
    ensure c.n == old(c.n)
    raw(p[0]) = 99
    return 0
end

fn main()
    mut c: C = C { n: 1, m: 2 }
    const p: *i64 = hand_out(&c)
    println(f(&c, p))
end
BLZ
build ext.blz
runtime f
stops any "postcondition: c.n == old(c.n) (99 == 1) — f"

echo "PASS: api_test_contract_instances"
exit 0
