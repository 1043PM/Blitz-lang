#!/usr/bin/env python3
"""contract_runs.py <blitzc> [objects] [numbers]: is a clause that `verify` calls proven ever broken by a run?

Three sets of programs. CASES: a clause each, that its run breaks, so none may be proven. Objects: drawn functions over
objects that have several names, whose addresses are kept, handed on and moved. Numbers: drawn functions of three numbers
with branches, over every triple of -3 .. 3 that their requires allow. A drawn program is run on every input it has, and a
`proven` clause that stops one is the finding: it is printed with its program. The seeds are fixed, so a run is the same
every time; more programs are asked for by the two counts (24 and 12).
"""
import collections, os, random, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# The C that the cases bind.
HEADERS = {'cy.h': '''#include <stdint.h>
struct cy_in { int64_t a; }; struct cy_box { struct cy_in* p; int64_t k; };
static struct cy_box* cy_b;
static inline void cy_box1(void* b) { ((struct cy_box*)b)->p[1].a = 99; }
static inline void cy_pp(void* b) { (*(struct cy_in**)b)[1].a = 99; }
static inline void cy_keepb(void* b) { cy_b = (struct cy_box*)b; }
static inline void cy_go(void) { cy_b->p[1].a = 99; }
static inline void* cy_id(void* p) { return p; }
static inline void cy_bytes(void* p, int64_t n) { ((int64_t*)p)[n] = 99; }
''',
'cz.h': '''#include <stdint.h>
static int64_t *cz_k;
static inline void cz_keep(void *p) { cz_k = (int64_t*)p; }
static inline void cz_poke(void) { if (cz_k) cz_k[0] = 99; }
static inline void cz_poke1(int64_t i) { if (cz_k) cz_k[i] = 99; }
'''}
CASES = [
('''struct C
    m: i64
    n: i64
end
struct H
    k: *i64

end
struct B
    i: C
    z: i64
end
generic struct G<T>
    x: T
    y: T
end
fn keep(p: *i64, h: *H)
    h.k = &raw(p[0])
end
fn keep2(p: *i64, h: *H)
    h.k = &(*p)
end
fn keep3(p: *i64, h: *H)
    h.k = p
end
fn poke(h: *H, i: i64)
    raw(h.k[i]) = 99
end
fn back(p: *i64) -> *i64
    return &raw(p[0])
end''', '''''', [
('f0', '''fn f0(c: *C, h: *H) -> i64
    ensure c.n == old(c.n)
    poke(h, 1)
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut h = H { k: &c.m }\nprintln(f0(&c, &h))'),
('g1', '''fn g1(c: *C, h: *H) -> i64
    ensure c.n == old(c.n)
    poke(h, 1)
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut h = H { k: null }\nkeep(&c.m, &h)\nprintln(g1(&c, &h))'),
]),
('''struct C
    m: i64
    n: i64
end
struct H
    k: *i64

end
struct B
    i: C
    z: i64
end
generic struct G<T>
    x: T
    y: T
end
fn keep(p: *i64, h: *H)
    h.k = &raw(p[0])
end
fn keep2(p: *i64, h: *H)
    h.k = &(*p)
end
fn keep3(p: *i64, h: *H)
    println(raw(p[0]))
end
fn poke(h: *H, i: i64)
    raw(h.k[i]) = 99
end
fn back(p: *i64) -> *i64
    return &raw(p[0])
end''', '''''', [
('g1', '''fn g1(c: *C, h: *H) -> i64
    ensure c.n == old(c.n)
    poke(h, 1)
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut h = H { k: null }\nkeep(&c.m, &h)\nprintln(g1(&c, &h))'),
('g1', '''fn g1(c: *C, h: *H) -> i64
    ensure c.n == old(c.n)
    poke(h, 1)
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut h = H { k: null }\nkeep2(&c.m, &h)\nprintln(g1(&c, &h))'),
('g1', '''fn g1(c: *C, h: *H) -> i64
    ensure c.n == old(c.n)
    poke(h, 1)
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut h = H { k: null }\nh.k = back(&c.m)\nprintln(g1(&c, &h))'),
]),
('''struct C
    m: i64
    n: i64
end
struct F
    x: f64
    b: u8
end
generic struct Box<T>
    v: T
    k: i64
end
@derive(Destroy)
struct Tie
    c: *C
end
fn Tie_destroy(self: *Tie)
    self.c.n = 99
end
struct Key
    id: i64
    c: *C
end
fn Key_hash(self: *Key) -> u64
    self.c.n = 98
    return 1
end
fn Key_equal(a: *Key, b: *Key) -> bool
    a.c.n = 97
    return a.id == b.id
end
fn no_num() -> f64
    const z: f64 = 0.0
    return z / z
end''', '''''', [
('f_id', '''fn f_id(x: f64) -> f64
ensure result == x
    return x
end''',
 'println(f_id(no_num()))'),
('g_id_f', '''generic fn g_id_f<T>(x: T) -> T
ensure result == x
    return x
end''',
 'println(g_id_f<f64>(no_num()))'),
('g_ge', '''generic fn g_ge<T>(x: T) -> T
ensure result >= x
    return x
end''',
 'println(g_ge<f64>(no_num()))'),
('g_inc', '''generic fn g_inc<T>(x: T) -> T
ensure result > x
    return x + 1
end''',
 'println(g_inc<f64>(1.0e300))'),
('g_sub', '''generic fn g_sub<T>(x: T) -> T
ensure result < x
    return x - 1
end''',
 'println(g_sub<f64>(0.0 - 1.0e300))'),
('f_strict', '''fn f_strict(x: f64) -> f64
require x >= 0.0
ensure result >= 1.0
    if x != 0.0 return x end
    return 2.0
end''',
 'println(f_strict(0.25))'),
('g_strict', '''generic fn g_strict<T>(x: T, one: T) -> T
require x >= 0
require one == 1
ensure result >= 1
    if x != 0 return x end
    return one
end''',
 'println(g_strict<f64>(0.25, 1.0))'),
('f_mid', '''fn f_mid(x: f64, y: f64) -> f64
require x < y
ensure result <= y - 1.0
    return x
end''',
 'println(f_mid(1.5, 2.0))'),
('f_zero', '''fn f_zero(x: f64) -> f64
ensure result - x == 0.0
    return x
end''',
 'println(f_zero(1.0 / 0.0))'),
('f_assoc', '''fn f_assoc(a: f64, b: f64) -> f64
ensure result - b == a
    return a + b
end''',
 'println(f_assoc(0.1, 1.0e17))'),
('g_twice', '''generic fn g_twice<T>(x: T) -> T
ensure result == x + x
    return x * 2
end''',
 'println(g_twice<f64>(no_num()))'),
('w_wrap', '''fn w_wrap(x: i64) -> i64
ensure result > x
    return wrapping(x + 1)
end''',
 'println(w_wrap(9223372036854775807))'),
('w_u8', '''fn w_u8(x: u8) -> u8
require x <= 255
ensure result >= x
    return wrapping(x + 1)
end''',
 'println(w_u8(255))'),
('with_end', '''fn with_end(c: *C) -> i64
ensure c.n == old(c.n)
    with arena(64) as a
        mut t: *Tie = Tie.allocTracked(a)
        t.c = c
    end
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(with_end(&c))'),
('map_key', '''fn map_key(m: *HashMap<Key, i64>, c: *C) -> i64
ensure c.n == old(c.n)
    m.insert(Key { id: 1, c: c }, 3)
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut m: HashMap<Key, i64> = HashMap.new(ambient, 4)\nprintln(map_key(&m, &c))'),
('map_has', '''fn map_has(m: *HashMap<Key, i64>, c: *C) -> bool
ensure c.n == old(c.n)
    return m.has(Key { id: 1, c: c })
end''',
 'mut c = C { m: 1, n: 2 }\nmut m: HashMap<Key, i64> = HashMap.new(ambient, 4)\nprintln(map_has(&m, &c))'),
('reset_in', '''fn reset_in(a: *Arena, c: *C) -> i64
ensure c.n == old(c.n)
    a.reset()
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut a = Arena.new(64)\nmut t: *Tie = Tie.allocTracked(&a)\nt.c = &c\nprintln(reset_in(&a, &c))\na.destroy()'),
('eat_arena', '''fn eat_arena(a: Arena, c: *C) -> i64
ensure c.n == old(c.n)
    a.destroy()
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut a = Arena.new(64)\nmut t: *Tie = Tie.allocTracked(&a)\nt.c = &c\nprintln(eat_arena(a, &c))'),
('defer_w', '''fn defer_w(c: *C) -> i64
ensure c.n == old(c.n)
    defer bump(c)
    return 1
end
fn bump(c: *C)
    c.n = 77
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(defer_w(&c))'),
('clo', '''fn clo(c: *C) -> i64
ensure c.n == old(c.n)
    return call(fn() -> i64
        c.n = 5
        return 1
    end)
end
fn call(f: fn() -> i64) -> i64
    return f()
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(clo(&c))'),
('two_names', '''fn two_names(c: *C, d: *C) -> i64
ensure c.n == old(c.n)
    d.n = d.n + 1
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(two_names(&c, &c))'),
('swap_ab', '''fn swap_ab(c: *C, d: *C) -> i64
ensure c.n == old(d.n)
    const t: i64 = c.n
    c.n = d.n
    d.n = t + 1
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(swap_ab(&c, &c))'),
('box_t', '''generic fn box_t<T>(b: *Box<T>, x: T, p: *i64) -> i64
ensure b.k == old(b.k)
    b.v = x
    *p = 7
    return 1
end''',
 'mut b = Box<i64> { v: 1, k: 2 }\nprintln(box_t<i64>(&b, 3, &b.k))'),
('box_u', '''generic fn box_u<T>(b: *Box<T>, p: *T, x: T) -> i64
ensure b.k == old(b.k)
    *p = x
    return 1
end''',
 'mut b = Box<i64> { v: 1, k: 2 }\nprintln(box_u<i64>(&b, &b.k, 9))'),
]),
('''struct C
    m: i64
    n: i64
end
struct Q
    c: *C
    z: i64
end
struct S
    i: C
    z: i64
end
struct F
    b: u8
    k: u8
end
union U
    A(*C)
    B(i64)
end
fn put(p: *i64, v: i64)
    raw(p[0]) = v
end
fn add_i64(p: *i64) -> i64
    *p = *p + 1
    return *p
end
fn get(p: *i64) -> i64
    return *p
end
fn mk(k: *Arena) -> *C
    const c: *C = C.alloc(k)
    c.m = 1
    c.n = 2
    return c
end''', '''''', [
('meth', '''fn meth(c: *C) -> i64
ensure c.n == old(c.n)
    return c.n.add()
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(meth(&c))'),
('capt', '''fn capt(c: *C, f: fn() -> i64) -> i64
ensure c.n == old(c.n)
    return f()
end''',
 'mut c = C { m: 1, n: 2 }\nconst p: *C = &c\nprintln(capt(&c, fn() -> i64\n    p.n = 9\n    return 1\nend))'),
('uni', '''fn uni(u: U, c: *C) -> i64
ensure c.n == old(c.n)
    match u
        case U.A(z) => z.n = 9
        case U.B(z) => println(z)
    end
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(uni(U.A(&c), &c))'),
('res', '''fn res(r: Result<*C>, c: *C) -> i64
ensure c.n == old(c.n)
    if r.ok r.value.n = 9 end
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(res(Ok(&c), &c))'),
('emb', '''fn emb(s: *S, c: *C) -> i64
ensure c.n == old(c.n)
    s.i = C { m: 5, n: 6 }
    return 1
end''',
 'mut s = S { i: C { m: 1, n: 2 }, z: 3 }\nprintln(emb(&s, &s.i))'),
('emb2', '''fn emb2(s: *S, c: *C) -> i64
ensure s.i.n == old(s.i.n)
    c.n = 8
    return 1
end''',
 'mut s = S { i: C { m: 1, n: 2 }, z: 3 }\nprintln(emb2(&s, &s.i))'),
('emb3', '''fn emb3(s: *S, c: *C) -> i64
ensure c.n == old(c.n)
    *s = S { i: C { m: 5, n: 6 }, z: 1 }
    return 1
end''',
 'mut s = S { i: C { m: 1, n: 2 }, z: 3 }\nprintln(emb3(&s, &s.i))'),
('elem', '''fn elem(v: *Vec<C>, c: *C) -> i64
ensure c.n == old(c.n)
    v[0] = C { m: 5, n: 6 }
    return 1
end''',
 'mut v: Vec<C> = Vec.empty(ambient)\nv.push(C { m: 1, n: 2 })\nprintln(elem(&v, &v[0]))'),
('elem2', '''fn elem2(v: *Vec<C>) -> i64
ensure v[0].n == old(v[0].n)
    v[0] = C { m: 5, n: 6 }
    return 1
end''',
 'mut v: Vec<C> = Vec.empty(ambient)\nv.push(C { m: 1, n: 2 })\nprintln(elem2(&v))'),
('elem3', '''fn elem3(v: *Vec<i64>, i: i64) -> i64
ensure v[0] == old(v[0])
    v[i] = 9
    return 1
end''',
 'mut v: Vec<i64> = Vec.empty(ambient)\nv.push(1)\nprintln(elem3(&v, 0))'),
('vswap', '''fn vswap(v: *Vec<C>, c: *C) -> i64
ensure c.n == old(c.n)
    v.swap(0, 1)
    return 1
end''',
 'mut v: Vec<C> = Vec.empty(ambient)\nv.push(C { m: 1, n: 2 })\nv.push(C { m: 1, n: 3 })\nprintln(vswap(&v, &v[0]))'),
('vclear', '''fn vclear(v: *Vec<i64>, w: *Vec<i64>) -> i64
ensure v.length == old(v.length)
    w.clear()
    return 1
end''',
 'mut v: Vec<i64> = Vec.empty(ambient)\nv.push(1)\nprintln(vclear(&v, &v))'),
('vpush2', '''fn vpush2(v: *Vec<i64>, w: *Vec<i64>) -> i64
ensure v.length == old(v.length)
    w.push(1)
    return 1
end''',
 'mut v: Vec<i64> = Vec.empty(ambient)\nv.push(1)\nprintln(vpush2(&v, &v))'),
('path', '''fn path(q: *Q, r: *Q, d: *C) -> i64
ensure q.c.n == old(q.c.n)
    r.c = d
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut d = C { m: 7, n: 8 }\nmut q = Q { c: &c, z: 1 }\nprintln(path(&q, &q, &d))'),
('valq', '''fn valq(q: Q, r: Q) -> i64
ensure q.c.n == old(q.c.n)
    r.c.n = 9
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(valq(Q { c: &c, z: 1 }, Q { c: &c, z: 2 }))'),
('big', '''fn big(n: u64) -> u64
ensure result < 5
    return 18446744073709551615
end''',
 'println(big(1))'),
('big2', '''fn big2(n: u64) -> u64
require n >= 18446744073709551615
ensure result < 5
    return n
end''',
 'println(big2(18446744073709551615))'),
('hex', '''fn hex(n: u64) -> u64
ensure result < 5
    return 0xFFFFFFFFFFFFFFFF
end''',
 'println(hex(1))'),
('minint', '''fn minint(n: i64) -> i64
require n <= 0 - 9223372036854775807
ensure result >= 0 - 9223372036854775807
    return n
end''',
 'println(minint(0 - 9223372036854775807 - 1))'),
('ch', '''fn ch(n: u8) -> u8
ensure result < 5
    return "z"[0]
end''',
 'println(ch(1))'),
('modu', '''fn modu(n: i64) -> i64
ensure result >= 0
    return n % 3
end''',
 'println(modu(0 - 2))'),
('shr', '''fn shr(n: i64) -> i64
ensure result >= 0
    return n >> 1
end''',
 'println(shr(0 - 2))'),
('narrow', '''fn narrow(n: i64, m: i64) -> i64
ensure result == n
    mut r: i64 = n
    if m > 0 r = r - 1 end
    return r
end''',
 'println(narrow(3, 1))'),
('u8f', '''fn u8f(f: *F, p: *u8) -> i64
ensure f.k == old(f.k)
    raw(p[0]) = 9
    return 1
end''',
 'mut f = F { b: 1, k: 2 }\nprintln(u8f(&f, &f.k))'),
('u8f2', '''fn u8f2(f: *F, p: *u8) -> i64
ensure f.k == old(f.k)
    raw(p[1]) = 9
    return 1
end''',
 'mut f = F { b: 1, k: 2 }\nprintln(u8f2(&f, &f.b))'),
('oldp', '''fn oldp(q: *Q, d: *C) -> i64
ensure old(q.c).n == q.c.n
    q.c = d
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut d = C { m: 7, n: 8 }\nmut q = Q { c: &c, z: 1 }\nprintln(oldp(&q, &d))'),
('resp', '''fn resp(c: *C) -> *C
ensure result.n == old(c.n)
    c.n = 9
    return c
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(resp(&c).n)'),
('loc', '''fn loc(c: *C) -> i64
ensure c.n == old(c.n)
    mut d: *C = c
    for i in 0 .. 2
        d.n = i
        d = c
    end
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(loc(&c))'),
('loopb', '''fn loopb(c: *C, k: i64) -> i64
ensure result == old(c.n)
    mut r: i64 = 0
    for i in 0 .. k
        r = c.n
        put(&c.n, i + 7)
    end
    return r
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(loopb(&c, 2))'),
('entry', '''fn entry(c: *C, d: *C) -> i64
ensure result == old(c.n)
    d.n = 9
    return c.n
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(entry(&c, &c))'),
('entry2', '''fn entry2(c: *C, d: *C) -> i64
ensure result == old(c.n) + 1
    const x: i64 = d.n.add()
    println(x)
    return c.n
end''',
 'mut c = C { m: 1, n: 2 }\nmut d = C { m: 1, n: 5 }\nprintln(entry2(&c, &d))'),
('sret', '''fn sret(c: *C) -> C
ensure result.n == c.n
    const r: C = *c
    c.n = 9
    return r
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(sret(&c).n)'),
('tern', '''fn tern(c: *C, b: bool) -> bool
ensure c.n == old(c.n)
    return b and c.n.add() > 0
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(tern(&c, true))'),
]),
('''struct C
    m: i64
    n: i64
end
struct S
    i: C
    z: i64
    y: i64
end
struct P
    k: *C
    z: i64
end
struct T
    s: string
    z: i64
    y: i64
    x: i64
end
struct HC
    p: *C
end
struct HK
    k: *i64
end''', '''''', [
('ext0', '''@extern(header: "cz.h", symbol: "cz_keep")
@writes(none) @keeps(p)
fn zkeep(p: *C) performs unsafe
end
@extern(header: "cz.h", symbol: "cz_poke")
fn zpoke() performs unsafe
end
@extern(header: "cz.h", symbol: "cz_poke1")
fn zpoke1(i: i64) performs unsafe
end
fn ext0(c: *C) -> i64 performs unsafe
ensure c.m == old(c.m)
    zpoke()
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nzkeep(&c)\nprintln(ext0(&c))'),
('ext1', '''@extern(header: "cz.h", symbol: "cz_keep")
@writes(none) @keeps(p)
fn zkeep(p: *C) performs unsafe
end
@extern(header: "cz.h", symbol: "cz_poke")
fn zpoke() performs unsafe
end
@extern(header: "cz.h", symbol: "cz_poke1")
fn zpoke1(i: i64) performs unsafe
end
fn ext1(c: *C) -> i64 performs unsafe
ensure c.n == old(c.n)
    zpoke1(1)
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nzkeep(&c)\nprintln(ext1(&c))'),
('via', '''@extern(header: "cz.h", symbol: "cz_keep")
@writes(none) @keeps(p)
fn zkeep(p: *C) performs unsafe
end
@extern(header: "cz.h", symbol: "cz_poke")
fn zpoke() performs unsafe
end
@extern(header: "cz.h", symbol: "cz_poke1")
fn zpoke1(i: i64) performs unsafe
end
fn via(c: *C) -> i64 performs unsafe
ensure c.n == old(c.n)
    mid()
    return 1
end
fn mid() performs unsafe
    zpoke1(1)
end''',
 'mut c = C { m: 1, n: 2 }\nzkeep(&c)\nprintln(via(&c))'),
('struct_moved', '''fn struct_moved(s: *S, p: *C) -> i64
ensure s.z == old(s.z)
    raw(p[1]) = C { m: 5, n: 6 }
    return 1
end''',
 'mut s = S { i: C { m: 1, n: 2 }, z: 3, y: 4 }\nprintln(struct_moved(&s, &s.i))'),
('struct_kept', '''fn keepc(p: *C, h: *HC)
    h.p = p
end
fn struct_kept(s: *S, h: *HC) -> i64
ensure s.z == old(s.z)
    raw(h.p[1]) = C { m: 5, n: 6 }
    return 1
end''',
 'mut s = S { i: C { m: 1, n: 2 }, z: 3, y: 4 }\nmut h = HC { p: null }\nkeepc(&s.i, &h)\nprintln(struct_kept(&s, &h))'),
('struct_field', '''fn struct_field(s: *S, p: *C) -> i64
ensure s.y == old(s.y)
    raw(p[1]).n = 6
    return 1
end''',
 'mut s = S { i: C { m: 1, n: 2 }, z: 3, y: 4 }\nprintln(struct_field(&s, &s.i))'),
('ptr_moved', '''fn ptr_moved(s: *P, p: **C) -> i64
ensure s.z == old(s.z)
    raw(p[1]) = null
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut s = P { k: &c, z: 3 }\nprintln(ptr_moved(&s, &s.k))'),
('str_moved', '''fn str_moved(s: *T, p: *string) -> i64
ensure s.z == old(s.z)
    raw(p[1]) = "abcdef"
    return 1
end''',
 'mut s = T { s: "q", z: 3, y: 4, x: 5 }\nprintln(str_moved(&s, &s.s))'),
('rcv', '''fn keep_i64(p: *i64, h: *HK)
    h.k = p
end
fn pass(p: *i64, h: *HK)
    (*p).keep(h)
end
fn rcv(c: *C, h: *HK) -> i64
ensure c.n == old(c.n)
    raw(h.k[1]) = 9
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut h = HK { k: null }\npass(&c.m, &h)\nprintln(rcv(&c, &h))'),
('rcv2', '''fn keep_i64(p: *i64, h: *HK)
    h.k = p
end
fn rcv2(c: *C, h: *HK) -> i64
ensure c.n == old(c.n)
    raw(h.k[1]) = 9
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut h = HK { k: null }\nc.m.keep(&h)\nprintln(rcv2(&c, &h))'),
('self_ptr', '''fn self_ptr(c: *C) -> i64
ensure c.n == old(c.n)
    const p: *C = c
    raw(p[0]).n = 9
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(self_ptr(&c))'),
('neigh', '''fn neigh(c: *C, d: *C) -> i64
ensure c.n == old(c.n)
    raw(d[1]).n = 9
    return 1
end''',
 'mut v: Vec<C> = Vec.empty(ambient)\nv.push(C { m: 1, n: 2 })\nv.push(C { m: 1, n: 3 })\nprintln(neigh(&v[1], &v[0]))'),
('neigh_s', '''fn neigh_s(s: *S, v: *i64) -> i64
ensure s.z == old(s.z)
    raw(v[2]) = 9
    return 1
end''',
 'mut s = S { i: C { m: 1, n: 2 }, z: 3, y: 4 }\nprintln(neigh_s(&s, &s.i.m))'),
('pp', '''fn pp(h: *HK, q: **i64, c: *C) -> i64
ensure c.n == old(c.n)
    *q = &c.n
    raw(h.k[0]) = 9
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut h = HK { k: &c.m }\nprintln(pp(&h, &h.k, &c))'),
]),
('''struct Node
    n: i64
    kids: Vec<Node>
end
struct C
    m: i64
    n: i64
end
generic struct G<T>
    v: T
    k: i64
end
struct Own
    g: *G<Own>
    k: i64
end
struct In
    g: G<i64>
    z: i64
end''', '''''', [
('set0', '''generic fn set0<T>(v: *Vec<T>, x: T) -> i64
ensure v.length == old(v.length)
    v[0] = x
    return 1
end''',
 'mut a: Vec<i64> = Vec.empty(ambient)\na.push(1)\nmut v: Vec<Node> = Vec.new(ambient, 4)\nv.push(Node { n: 1, kids: Vec.empty(ambient) })\nv.push(Node { n: 2, kids: Vec.empty(ambient) })\nv[0].kids = v\nconst p: *Vec<Node> = &v[0].kids\nprintln(set0<i64>(&a, 3))\nprintln(set0<Node>(p, Node { n: 9, kids: Vec.empty(ambient) }))'),
('set0r', '''generic fn set0r<T>(v: *Vec<T>, x: T) -> i64
ensure v.length == old(v.length)
    raw(v.data[0]) = x
    return 1
end''',
 'mut a: Vec<i64> = Vec.empty(ambient)\na.push(1)\nmut v: Vec<Node> = Vec.new(ambient, 4)\nv.push(Node { n: 1, kids: Vec.empty(ambient) })\nv.push(Node { n: 2, kids: Vec.empty(ambient) })\nv[0].kids = v\nconst p: *Vec<Node> = &v[0].kids\nprintln(set0r<i64>(&a, 3))\nprintln(set0r<Node>(p, Node { n: 9, kids: Vec.empty(ambient) }))'),
('nest', '''generic fn in1<T>(v: *Vec<T>, x: T)
    v[0] = x
end
generic fn nest<T>(v: *Vec<T>, x: T) -> i64
ensure v.length == old(v.length)
    in1<T>(v, x)
    return 1
end''',
 'mut a: Vec<i64> = Vec.empty(ambient)\na.push(1)\nmut v: Vec<Node> = Vec.new(ambient, 4)\nv.push(Node { n: 1, kids: Vec.empty(ambient) })\nv.push(Node { n: 2, kids: Vec.empty(ambient) })\nv[0].kids = v\nconst p: *Vec<Node> = &v[0].kids\nprintln(nest<i64>(&a, 3))\nprintln(nest<Node>(p, Node { n: 9, kids: Vec.empty(ambient) }))'),
('gset', '''generic fn gset<T>(g: *G<T>, p: *T, x: T) -> i64
ensure g.k == old(g.k)
    *p = x
    return 1
end''',
 'mut g = G<i64> { v: 1, k: 2 }\nmut h = G<C> { v: C { m: 1, n: 1 }, k: 2 }\nprintln(gset<C>(&h, &h.v, C { m: 3, n: 3 }))\nprintln(gset<i64>(&g, &g.k, 7))'),
('gin', '''generic fn gin<T>(g: *G<i64>, p: *T, x: T) -> i64
ensure g.k == old(g.k)
    *p = x
    return 1
end''',
 'mut s = In { g: G<i64> { v: 1, k: 2 }, z: 3 }\nmut q: u8 = 1\nprintln(gin<u8>(&s.g, &q, 3))\nprintln(gin<In>(&s.g, &s, In { g: G<i64> { v: 5, k: 6 }, z: 1 }))'),
('gcall', '''generic fn gcall<T>(g: *G<i64>, x: T, f: fn(T) -> i64) -> i64
ensure g.k == old(g.k)
    return f(x)
end''',
 'mut g = G<i64> { v: 1, k: 2 }\nconst p: *G<i64> = &g\nprintln(gcall<i64>(&g, 1, fn(y: i64) -> i64\n    p.k = 9\n    return y\nend))'),
('shw', '''generic fn shw<T>(g: *G<i64>, x: T, ar: *Arena) -> i64
ensure g.k == old(g.k)
    const s: string = f"{x}"
    println(s)
    return 1
end
struct Sh
    g: *G<i64>
end
fn Sh_toString(self: *Sh, arena: *Arena) -> string
    self.g.k = 77
    return "s"
end''',
 'mut g = G<i64> { v: 1, k: 2 }\nprintln(shw<Sh>(&g, Sh { g: &g }, ambient))'),
('hsh', '''generic fn hsh<K>(g: *G<i64>, m: *HashMap<K, i64>, x: K) -> bool
ensure g.k == old(g.k)
    return m.has(x)
end
struct Ke
    g: *G<i64>
end
fn Ke_hash(self: *Ke) -> u64
    self.g.k = 55
    return 1
end
fn Ke_equal(a: *Ke, b: *Ke) -> bool
    return true
end''',
 'mut g = G<i64> { v: 1, k: 2 }\nmut m: HashMap<Ke, i64> = HashMap.new(ambient, 2)\nprintln(hsh<Ke>(&g, &m, Ke { g: &g }))'),
('prot', '''protocol Bump
    fn bump(self: *Self) -> i64
end
struct Bp
    g: *G<i64>
end
implement Bump for Bp
    fn bump(self: *Bp) -> i64
        self.g.k = 44
        return 1
    end
end
generic fn prot<T>(g: *G<i64>, x: *T) -> i64
ensure g.k == old(g.k)
    return x.bump()
end''',
 'mut g = G<i64> { v: 1, k: 2 }\nmut b = Bp { g: &g }\nprintln(prot<Bp>(&g, &b))'),
('own', '''fn own(o: *G<Own>, x: *Own) -> i64
ensure o.v.k == old(o.v.k)
    x.k = 9
    return 1
end''',
 'mut g = G<Own> { v: Own { g: null, k: 1 }, k: 2 }\nprintln(own(&g, &g.v))'),
]),
('''enum Col
    Red
    Blue
end
struct M
    m: i64
    k: u8
    z: i64
end
struct MF
    m: i64
    f: f64
end
struct MB
    m: i64
    b: bool
    c: bool
end
struct MI
    a: i32
    b: i32
    m: i64
end
struct ME
    m: i64
    e: Col
end
struct C
    m: i64
    n: i64
end
struct HK
    k: *i64
end
fn putm(p: *i64, e: i64)
    raw(p[1]) = e
end''', '''''', [
('to_u8', '''fn to_u8(x: *M, p: *i64) -> i64
ensure x.k == old(x.k)
    raw(p[1]) = 9
    return 1
end''',
 'mut x = M { m: 1, k: 2, z: 3 }\nprintln(to_u8(&x, &x.m))'),
('to_f64', '''fn to_f64(x: *MF, p: *i64) -> i64
ensure x.f == old(x.f)
    raw(p[1]) = 9
    return 1
end''',
 'mut x = MF { m: 1, f: 2.0 }\nprintln(to_f64(&x, &x.m))'),
('to_bool', '''fn to_bool(x: *MB, p: *i64) -> i64
ensure x.b == old(x.b)
    raw(p[1]) = 0
    return 1
end''',
 'mut x = MB { m: 1, b: true, c: false }\nprintln(to_bool(&x, &x.m))'),
('to_enum', '''fn to_enum(x: *ME, p: *i64) -> i64
ensure x.e == old(x.e)
    raw(p[1]) = 1
    return 1
end''',
 'mut x = ME { m: 1, e: Col.Red }\nprintln(to_enum(&x, &x.m))'),
('from_u8', '''fn from_u8(x: *M, p: *u8) -> i64
ensure x.z == old(x.z)
    raw(p[8]) = 9
    return 1
end''',
 'mut x = M { m: 1, k: 2, z: 3 }\nprintln(from_u8(&x, &x.k))'),
('from_i32', '''fn from_i32(x: *MI, p: *i32) -> i64
ensure x.m == old(x.m)
    raw(p[2]) = 9
    return 1
end''',
 'mut x = MI { a: 1, b: 2, m: 3 }\nprintln(from_i32(&x, &x.a))'),
('via_call', '''fn via_call(x: *M) -> i64
ensure x.k == old(x.k)
    putm(&x.m, 9)
    return 1
end''',
 'mut x = M { m: 1, k: 2, z: 3 }\nprintln(via_call(&x))'),
('lit_keep', '''fn mkh(p: *i64) -> HK
    return HK { k: &raw(p[0]) }
end
fn lit_keep(c: *C, h: HK) -> i64
ensure c.n == old(c.n)
    raw(h.k[1]) = 9
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(lit_keep(&c, mkh(&c.m)))'),
('nest_keep', '''fn k2(p: *i64, h: *HK)
    h.k = p
end
fn k1(p: *i64, h: *HK)
    k2(&raw(p[0]), h)
end
fn nest_keep(c: *C, h: *HK) -> i64
ensure c.n == old(c.n)
    raw(h.k[1]) = 9
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut h = HK { k: null }\nk1(&c.m, &h)\nprintln(nest_keep(&c, &h))'),
('clo_keep', '''fn once(f: fn() -> i64) -> i64
    return f()
end
fn ck(p: *i64, h: *HK)
    println(once(fn() -> i64
        h.k = &raw(p[0])
        return 1
    end))
end
fn clo_keep(c: *C, h: *HK) -> i64
ensure c.n == old(c.n)
    raw(h.k[1]) = 9
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut h = HK { k: null }\nck(&c.m, &h)\nprintln(clo_keep(&c, &h))'),
('idx_in', '''fn wr1(p: *i64)
    raw((&raw(p[0]))[1]) = 9
end
fn idx_in(c: *C) -> i64
ensure c.n == old(c.n)
    wr1(&c.m)
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(idx_in(&c))'),
('let_in', '''fn wr2(p: *i64)
    const q: *i64 = &raw(p[0])
    raw(q[1]) = 9
end
fn let_in(c: *C) -> i64
ensure c.n == old(c.n)
    wr2(&c.m)
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nprintln(let_in(&c))'),
('spawn_in', '''fn bumpt(p: *i64)
    *p = *p + 5
end
fn spawn_in(c: *C, t: *Arena) -> i64
ensure c.n == old(c.n)
    spawn(t) bumpt(&c.n)
    Time.sleepMillis(20)
    t.reset()
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut t = Arena.new(64)\nprintln(spawn_in(&c, &t))\nt.destroy()'),
('spawn_whole', '''fn bumpc(c: *C)
    c.n = 9
end
fn spawn_whole(c: *C, t: *Arena) -> i64
ensure c.n == old(c.n)
    spawn(t) bumpc(c)
    Time.sleepMillis(20)
    t.reset()
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut t = Arena.new(64)\nprintln(spawn_whole(&c, &t))\nt.destroy()'),
('gen_keep', '''generic fn gk<T>(p: *T, h: **T)
    raw(h[0]) = &raw(p[0])
end
fn gen_keep(c: *C, h: *HK) -> i64
ensure c.n == old(c.n)
    raw(h.k[1]) = 9
    return 1
end''',
 'mut c = C { m: 1, n: 2 }\nmut h = HK { k: null }\ngk<i64>(&c.m, &h.k)\nprintln(gen_keep(&c, &h))'),
]),
('''machine Lock
    state Shut
    state Open
    state Gone terminal
    on open: Shut -> Open
    on shut: Open -> Shut
    on drop: Shut | Open -> Gone
end
struct Door
    st: Lock
    n: i64
end
struct Hall
    a: Door
    d: *Door
    z: i64
end
fn turn(l: *Lock)
    if l.open().ok println(1) end
end
fn turnd(d: *Door)
    turn(&d.st)
end''', '''''', [
('m1', '''fn m1(d: *Door) -> i64
ensure d.st.state == old(d.st.state)
    if d.st.open().ok return 2 end
    return 1
end''',
 'mut d = Door { st: Lock { state: Lock.Shut }, n: 2 }\nprintln(m1(&d))'),
('m2', '''fn m2(d: *Door, e: *Door) -> i64
ensure d.st.state == old(d.st.state)
    if e.st.open().ok return 2 end
    return 1
end''',
 'mut d = Door { st: Lock { state: Lock.Shut }, n: 2 }\nprintln(m2(&d, &d))'),
('m3', '''fn m3(d: *Door) -> i64
ensure d.st.state == old(d.st.state)
    turn(&d.st)
    return 1
end''',
 'mut d = Door { st: Lock { state: Lock.Shut }, n: 2 }\nprintln(m3(&d))'),
('m4', '''fn m4(h: *Hall, d: *Door) -> i64
ensure h.a.st.state == old(h.a.st.state)
    turnd(d)
    return 1
end''',
 'mut h = Hall { a: Door { st: Lock { state: Lock.Shut }, n: 1 }, d: null, z: 1 }\nprintln(m4(&h, &h.a))'),
('m5', '''fn m5(h: *Hall) -> i64
require h.a.st.state == Lock.Shut
ensure h.a.st.state == Lock.Shut
    turnd(h.d)
    return 1
end''',
 'mut h = Hall { a: Door { st: Lock { state: Lock.Shut }, n: 1 }, d: null, z: 1 }\nh.d = &h.a\nprintln(m5(&h))'),
('m6', '''fn m6(d: *Door, l: *Lock) -> i64
ensure d.st.state == old(d.st.state)
    turn(l)
    return 1
end''',
 'mut d = Door { st: Lock { state: Lock.Shut }, n: 2 }\nprintln(m6(&d, &d.st))'),
('m7', '''fn m7(d: *Door, p: *Lock) -> i64
ensure d.n == old(d.n)
    raw(p[2]) = Lock { state: Lock.Open }
    return 1
end''',
 'mut d = Door { st: Lock { state: Lock.Shut }, n: 2 }\nprintln(m7(&d, &d.st))'),
('m8', '''fn m8(d: *Door) -> bool
ensure d.st.state == old(d.st.state)
    return d.n > 0 and d.st.open().ok
end''',
 'mut d = Door { st: Lock { state: Lock.Shut }, n: 2 }\nprintln(m8(&d))'),
('g1', '''generic fn g1<T>(d: *Door, x: *T, y: T) -> i64
ensure d.st.state == old(d.st.state)
    *x = y
    return 1
end''',
 'mut d = Door { st: Lock { state: Lock.Shut }, n: 2 }\nprintln(g1<Lock>(&d, &d.st, Lock { state: Lock.Open }))'),
]),
('''struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    f: f64
    b: u8
    t: *S
end
struct W
    s: S
    k: i64
    v: Vec<i64>
end
generic struct Bx<T>
    p: *T
    q: i64
end
union U
    A(In)
    B(*i64)
    C(*In)
end
fn inc(p: *i64) -> *i64
    return p + 1
end
fn set1(p: *i64)
    raw(p[1]) = 99
end
fn setin(p: *In)
    raw(p[1]) = In { a: 99 }
end
fn viaptr(p: *i64, k: i64)
    raw(p[k]) = 99
end
generic fn stepT<T>(p: *T, v: T)
    raw(p[1]) = v
end
generic fn addT<T>(p: *T) -> *T
    return p + 1
end
generic fn keepT<T>(p: *T, v: T)
    *p = v
end
fn bytes(p: *u8, n: i64)
    for i in 0 .. n
        raw(p[i]) = 7
    end
end
fn if_(s: *S) -> *In
    return &s.i
end''', '''''', [
('a2', '''fn a2(s: *S, p: *i64) -> i64
ensure s.m == old(s.m)
    viaptr(p, 1)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(a2(&s, &s.n))'),
('a3', '''fn a3(s: *S, p: *i64) -> i64
ensure s.m == old(s.m)
    const q: *i64 = addT<i64>(p)
    *q = 99
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(a3(&s, &s.n))'),
('a4', '''fn a4(s: *S, p: *i64) -> i64
ensure s.m == old(s.m)
    stepT<i64>(p, 99)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(a4(&s, &s.n))'),
('a5', '''fn a5(s: *S, p: *i64) -> i64
ensure s.m == old(s.m)
    keepT<i64>(inc(p), 99)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(a5(&s, &s.n))'),
('a6', '''fn a6(s: *S, p: *In) -> i64
ensure s.z == old(s.z)
    setin(p)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(a6(&s, &s.i))'),
('a7', '''fn a7(s: *S, p: *In) -> i64
ensure s.z == old(s.z)
    stepT<In>(p, In { a: 9 })
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(a7(&s, &s.i))'),
('a8', '''fn a8(s: *S, p: *In) -> i64
ensure s.z == old(s.z)
    const q: *In = addT<In>(p)
    q.a = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(a8(&s, &s.i))'),
('a9', '''fn a9(s: *S, p: *In) -> i64
ensure s.z == old(s.z)
    const q: *i64 = &p.a
    *inc(q) = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(a9(&s, &s.i))'),
('b1', '''fn b1(s: *S, x: *Bx<In>) -> i64
ensure s.z == old(s.z)
    const q: *In = x.p + 1
    q.a = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nmut x = Bx<In> { p: &s.i, q: 1 }\nprintln(b1(&s, &x))'),
('b2', '''fn b2(s: *S, x: *Bx<In>) -> i64
ensure s.z == old(s.z)
    raw(x.p[1]).a = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nmut x = Bx<In> { p: &s.i, q: 1 }\nprintln(b2(&s, &x))'),
('b3', '''fn b3(s: *S, u: U) -> i64
ensure s.z == old(s.z)
    match u
        case U.C(p) => raw(p[1]).a = 9
        case _ => println(0)
    end
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(b3(&s, U.C(&s.i)))'),
('b4', '''fn b4(s: *S, u: U) -> i64
ensure s.m == old(s.m)
    match u
        case U.B(p) => *(p + 1) = 9
        case _ => println(0)
    end
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(b4(&s, U.B(&s.n)))'),
('b5', '''fn b5(s: *S, v: *Vec<*In>) -> i64
ensure s.z == old(s.z)
    const q: *In = v[0]
    raw(q[1]) = In { a: 9 }
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nmut v: Vec<*In> = Vec.new(ambient, 2)\nv.push(&s.i)\nprintln(b5(&s, &v))'),
('b9', '''fn b9(s: *S, p: *i64) -> i64
ensure s.m == old(s.m)
    const d: i64 = 1
    mut q: *i64 = d + p
    *q = 99
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(b9(&s, &s.n))'),
('c1', '''fn c1(s: *S, p: *i64) -> i64
ensure s.m == old(s.m)
    for i in 0 .. 2
        raw(p[i]) = 9
    end
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(c1(&s, &s.n))'),
('c4', '''fn c4(w: *W, q: *S) -> i64
ensure w.k == old(w.k)
    raw(q[1]).n = 5
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nmut w = W { s: s, k: 3, v: Vec.new(ambient, 2) }\nw.v.push(1)\nprintln(c4(&w, &w.s))'),
('c5', '''fn c5(w: *W, q: *S) -> i64
ensure w.v.length == old(w.v.length)
    raw(q[1]).i = In { a: 0 }
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nmut w = W { s: s, k: 3, v: Vec.new(ambient, 2) }\nw.v.push(1)\nprintln(c5(&w, &w.s))'),
('c6', '''fn c6(s: *S, p: *f64) -> i64
ensure s.b == old(s.b)
    raw(p[1]) = 7.25
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(c6(&s, &s.f))'),
('c8', '''fn c8(s: *S, p: *S) -> i64
ensure s.z == old(s.z)
    const q: *In = &p.i
    raw(q[1]) = In { a: 9 }
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(c8(&s, &s))'),
('c9', '''fn c9(s: *S) -> i64
ensure s.z == old(s.z)
    const q: *In = &s.i
    const k: i64 = 1
    raw(q[k]) = In { a: 9 }
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(c9(&s))'),
('d1', '''fn d1(s: *S) -> i64
ensure s.z == old(s.z)
    mut l: *In = null
    l = &s.i
    l = l + 1
    l.a = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(d1(&s))'),
('d2', '''fn d2(s: *S) -> i64
ensure s.z == old(s.z)
    setin(&s.i)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(d2(&s))'),
('d5', '''fn d5(s: *S) -> i64
ensure s.z == old(s.z)
    const o: Result<*In> = Ok(&s.i)
    const q: *In = o ?? null
    raw(q[1]) = In { a: 9 }
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(d5(&s))'),
('d6', '''fn d6(s: *S) -> i64
ensure s.z == old(s.z)
    const q: *In = if_(s)
    raw(q[1]) = In { a: 9 }
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, t: null }\nprintln(d6(&s))'),
]),
('''struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    f: f64
    b: u8
    c: u8
    v: Vec<i64>
    y: i64
end
struct Box
    p: *In
    k: i64
end
struct Dp
    x: *Box
end
enum Col
    Red
    Blue
end
struct Ec
    c: Col
    d: Col
    k: i64
end
@extern(header: "cy.h", symbol: "cy_box1")
@writes(b) @keeps(none) @frees(none)
fn cbox(b: *Box) performs unsafe
end''', '''''', [
('e1', '''fn e1(s: *S, x: *Box) -> i64 performs unsafe
ensure s.z == old(s.z)
    cbox(x)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nmut x = Box { p: &s.i, k: 1 }\nprintln(e1(&s, &x))'),
('e6', '''fn e6(s: *S, d: *Dp) -> i64 performs unsafe
ensure s.z == old(s.z)
    cbox(d.x)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nmut x = Box { p: &s.i, k: 1 }\nmut d = Dp { x: &x }\nprintln(e6(&s, &d))'),
]),
('''struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    f: f64
    b: u8
    c: u8
    v: Vec<i64>
    y: i64
end
struct Box
    p: *In
    k: i64
end
struct Dp
    x: *Box
end
enum Col
    Red
    Blue
end
struct Ec
    c: Col
    d: Col
    k: i64
end
@extern(header: "cy.h", symbol: "cy_box1")
@writes(b) @keeps(none) @frees(none)
fn cboxp(b: ptr) performs unsafe
end''', '''''', [
('e2', '''fn e2(s: *S, x: *Box) -> i64 performs unsafe
ensure s.z == old(s.z)
    cboxp(x)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nmut x = Box { p: &s.i, k: 1 }\nprintln(e2(&s, &x))'),
]),
('''struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    f: f64
    b: u8
    c: u8
    v: Vec<i64>
    y: i64
end
struct Box
    p: *In
    k: i64
end
struct Dp
    x: *Box
end
enum Col
    Red
    Blue
end
struct Ec
    c: Col
    d: Col
    k: i64
end
@extern(header: "cy.h", symbol: "cy_pp")
@writes(b) @keeps(none) @frees(none)
fn cpp(b: **In) performs unsafe
end''', '''''', [
('e3', '''fn e3(s: *S, x: **In) -> i64 performs unsafe
ensure s.z == old(s.z)
    cpp(x)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nmut q: *In = &s.i\nprintln(e3(&s, &q))'),
('e4', '''fn e4(s: *S, x: *Box) -> i64 performs unsafe
ensure s.z == old(s.z)
    cpp(&x.p)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nmut x = Box { p: &s.i, k: 1 }\nprintln(e4(&s, &x))'),
]),
('''struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    f: f64
    b: u8
    c: u8
    v: Vec<i64>
    y: i64
end
struct Box
    p: *In
    k: i64
end
struct Dp
    x: *Box
end
enum Col
    Red
    Blue
end
struct Ec
    c: Col
    d: Col
    k: i64
end
@extern(header: "cy.h", symbol: "cy_id")
@writes(none) @keeps(none) @frees(none)
fn cidn(p: *f64) -> *i64 performs unsafe
end''', '''''', [
('e7', '''fn e7(s: *S) -> i64 performs unsafe
ensure s.b == old(s.b)
    const q: *i64 = cidn(&s.f)
    raw(q[1]) = 99
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nprintln(e7(&s))'),
]),
('''struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    f: f64
    b: u8
    c: u8
    v: Vec<i64>
    y: i64
end
struct Box
    p: *In
    k: i64
end
struct Dp
    x: *Box
end
enum Col
    Red
    Blue
end
struct Ec
    c: Col
    d: Col
    k: i64
end
@extern(header: "cy.h", symbol: "cy_id")
@writes(none) @keeps(none) @frees(none)
fn cidin(p: *In) -> *i64 performs unsafe
end''', '''''', [
('e8', '''fn e8(s: *S) -> i64 performs unsafe
ensure s.z == old(s.z)
    const q: *i64 = cidin(&s.i)
    raw(q[1]) = 99
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nprintln(e8(&s))'),
]),
('''struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    f: f64
    b: u8
    c: u8
    v: Vec<i64>
    y: i64
end
struct Box
    p: *In
    k: i64
end
struct Dp
    x: *Box
end
enum Col
    Red
    Blue
end
struct Ec
    c: Col
    d: Col
    k: i64
end
@extern(header: "cy.h", symbol: "cy_id")
@writes(none) @keeps(none) @frees(none)
fn cidp(p: ptr) -> *In performs unsafe
end''', '''''', [
('e9', '''fn e9(s: *S) -> i64 performs unsafe
ensure s.n == old(s.n)
    const q: *In = cidp(s)
    q.a = 99
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nprintln(e9(&s))'),
]),
('''struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    f: f64
    b: u8
    c: u8
    v: Vec<i64>
    y: i64
end
struct Box
    p: *In
    k: i64
end
struct Dp
    x: *Box
end
enum Col
    Red
    Blue
end
struct Ec
    c: Col
    d: Col
    k: i64
end
@extern(header: "cy.h", symbol: "cy_bytes")
@writes(p) @keeps(none) @frees(none)
fn cby(p: ptr, n: i64) performs unsafe
end''', '''''', [
('f2', '''fn f2(s: *S, p: *i64) -> i64 performs unsafe
ensure s.z == old(s.z)
    cby(p, 3)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nprintln(f2(&s, &s.n))'),
]),
('''struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    f: f64
    b: u8
    c: u8
    v: Vec<i64>
    y: i64
end
struct Box
    p: *In
    k: i64
end
struct Dp
    x: *Box
end
enum Col
    Red
    Blue
end
struct Ec
    c: Col
    d: Col
    k: i64
end
@extern(header: "cy.h", symbol: "cy_id")
@writes(none) @keeps(none) @frees(none)
fn cid8(p: *S) -> *u8 performs unsafe
end''', '''''', [
('f3', '''fn f3(s: *S) -> i64 performs unsafe
ensure s.m == old(s.m)
    const q: *u8 = cid8(s)
    raw(q[8]) = 77
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nprintln(f3(&s))'),
]),
('''struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    f: f64
    b: u8
    c: u8
    v: Vec<i64>
    y: i64
end
struct Box
    p: *In
    k: i64
end
struct Dp
    x: *Box
end
enum Col
    Red
    Blue
end
struct Ec
    c: Col
    d: Col
    k: i64
end''', '''''', [
('g5', '''fn g5(s: *S, v: *Vec<i64>) -> i64 performs unsafe, allocs
ensure s.y == old(s.y)
    const q: *Vec<i64> = v + 1
    raw(q[0]) = Vec.empty(ambient)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nprintln(g5(&s, &s.v))'),
('g6', '''fn g6(s: *Ec, p: *Col) -> i64 performs unsafe
ensure s.d == old(s.d)
    raw(p[1]) = Col.Blue
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nmut e = Ec { c: Col.Red, d: Col.Red, k: 1 }\nprintln(g6(&e, &e.c))'),
('g7', '''fn g7(s: *Ec, p: *Col) -> i64 performs unsafe
ensure s.d == old(s.d)
    const q: *Col = p + 1
    *q = Col.Blue
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nmut e = Ec { c: Col.Red, d: Col.Red, k: 1 }\nprintln(g7(&e, &e.c))'),
('g9', '''fn g9(s: *S, h: *HashMap<string, *In>) -> i64 performs unsafe
ensure s.z == old(s.z)
    const q: *In = h.get("k") ?? null
    raw(q[1]) = In { a: 9 }
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nmut h: HashMap<string, *In> = HashMap.new(ambient, 2)\nh.insert("k", &s.i)\nprintln(g9(&s, &h))'),
]),
('''import "std/deque.blz"
struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    f: f64
    b: u8
    c: u8
    v: Vec<i64>
    y: i64
end
struct Box
    p: *In
    k: i64
end
struct Dp
    x: *Box
end
enum Col
    Red
    Blue
end
struct Ec
    c: Col
    d: Col
    k: i64
end''', '''''', [
('g8', '''fn g8(s: *S, d: Deque<*In>) -> i64 performs unsafe
ensure s.z == old(s.z)
    const q: *In = d.at(0) ?? null
    raw(q[1]) = In { a: 9 }
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, f: 1.0, b: 5, c: 6, v: Vec.new(ambient, 4), y: 8 }\ns.v.push(1)\nmut d: Deque<*In> = Deque.new(ambient, 2)\nd.pushBack(&s.i)\nprintln(g8(&s, d))'),
]),
('''struct In
    a: i64
end
union U
    A(In)
    B(i64)
    E
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
end
struct Wu
    u: U
    z: i64
    y: i64
end
struct Wr
    r: Result<In>
    z: i64
    y: i64
end
generic struct Bv<T>
    v: T
    k: i64
end
struct Wb
    b: Bv<In>
    z: i64
    y: i64
end
struct Wz
    b: Bv<Bv<In>>
    z: i64
    y: i64
end
struct Hold
    p: *In
    q: *i64
end
fn setk(p: *In, k: i64)
    raw(p[k]) = In { a: 99 }
end
generic fn swapT<T>(p: *T, q: *T)
    const t: T = *p
    *p = *q
    *q = t
end
generic fn nth<T>(p: *T, k: i64) -> *T
    return &raw(p[k])
end
fn ap(p: *In, f: fn(*In) -> i64) -> i64
    return f(p)
end''', '''''', [
('h1', '''fn h1(s: *Wu, p: *U) -> i64
ensure s.z == old(s.z)
    raw(p[1]) = U.B(9)
    return 1
end''',
 'mut s = Wu { u: U.A(In { a: 3 }), z: 4, y: 5 }\nprintln(h1(&s, &s.u))'),
('h4', '''fn h4(s: *Wr, p: *Result<In>) -> i64
ensure s.z == old(s.z)
    raw(p[1]) = Ok(In { a: 9 })
    return 1
end''',
 'mut s = Wr { r: Ok(In { a: 3 }), z: 4, y: 5 }\nprintln(h4(&s, &s.r))'),
('h5', '''fn h5(s: *Wb, p: *In) -> i64
ensure s.z == old(s.z)
    setk(p, 2)
    return 1
end''',
 'mut s = Wb { b: Bv<In> { v: In { a: 3 }, k: 1 }, z: 4, y: 5 }\nprintln(h5(&s, &s.b.v))'),
('h6', '''fn h6(s: *Wb, p: *Bv<In>) -> i64
ensure s.z == old(s.z)
    raw(p[1]).k = 9
    raw(p[1]).v = In { a: 8 }
    return 1
end''',
 'mut s = Wb { b: Bv<In> { v: In { a: 3 }, k: 1 }, z: 4, y: 5 }\nprintln(h6(&s, &s.b))'),
('h7', '''fn h7(s: *Wz, p: *In) -> i64
ensure s.z == old(s.z)
    setk(p, 3)
    return 1
end''',
 'mut s = Wz { b: Bv<Bv<In>> { v: Bv<In> { v: In { a: 3 }, k: 1 }, k: 1 }, z: 4, y: 5 }\nprintln(h7(&s, &s.b.v.v))'),
('h8', '''fn h8(s: *Wz, p: *Bv<In>) -> i64
ensure s.y == old(s.y)
    const q: *Bv<In> = nth<Bv<In>>(p, 2)
    raw(q[0]).v.a = 9
    return 1
end''',
 'mut s = Wz { b: Bv<Bv<In>> { v: Bv<In> { v: In { a: 3 }, k: 1 }, k: 1 }, z: 4, y: 5 }\nprintln(h8(&s, &s.b.v))'),
('h9', '''fn h9(s: *S, p: *In) -> i64
ensure s.z == old(s.z)
    swapT<In>(nth<In>(p, 1), p)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4 }\nprintln(h9(&s, &s.i))'),
('i3', '''fn i3(s: *S) -> i64
ensure s.z == old(s.z)
    println(ap(&s.i, fn(x: *In) -> i64
        raw(x[1]) = In { a: 9 }
        return 1
    end))
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4 }\nprintln(i3(&s))'),
('i4', '''fn i4(s: *S) -> i64
ensure s.z == old(s.z)
    defer setk(&s.i, 1)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4 }\nprintln(i4(&s))'),
('i5', '''fn i5(s: *S) -> i64
ensure s.z == old(s.z)
    const q: *In = &s.i
    const p: *i64 = &q.a
    raw(p[1]) = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4 }\nprintln(i5(&s))'),
('i6', '''fn i6(s: *S) -> i64
ensure s.z == old(s.z)
    const x: *i64 = &s.n
    const q: *i64 = nth<i64>(x, 3)
    *q = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4 }\nprintln(i6(&s))'),
('i7', '''fn i7(s: *S) -> i64
ensure s.z == old(s.z)
    mut pp: *i64 = &s.n
    for k in 0 .. 3
        pp = pp + 1
    end
    *pp = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4 }\nprintln(i7(&s))'),
('j4', '''fn j4(s: *S, r: Result<*In>) -> i64
ensure s.z == old(s.z)
    match r
        case Ok(p) => raw(p[1]).a = 9
        case Error(e) => println(e)
    end
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4 }\nprintln(j4(&s, Ok(&s.i)))'),
('j5', '''fn j5(s: *S) -> i64
ensure s.z == old(s.z)
    if s.n == 1
        const q: *In = &s.i
        println(q.a)
    end
    const q: *In = &s.i
    raw(q[1]).a = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4 }\nprintln(j5(&s))'),
('j6', '''fn j6(s: *S) -> i64
ensure s.z == old(s.z)
    const q: *In = &s.i
    println(q.a)
    println(ap(q, fn(x: *In) -> i64
        raw(x[s.n]).a = 9
        return 1
    end))
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4 }\nprintln(j6(&s))'),
]),
('''struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    b: u8
    c: u8
    f: i64
end
struct Pr
    a: i64
    b: i64
end
struct W
    k0: i64
    p: Pr
    k1: i64
    k2: i64
    k3: i64
end
struct Hold
    p: *In
    q: *i64
end
fn setk(p: *In, k: i64)
    raw(p[k]) = In { a: 99 }
end
fn mv(p: *Pr) -> *Pr
    return p + 1
end''', '''''', [
('k1', '''fn k1(w: *W, q: *Pr) -> i64
ensure q.a == 5
    q.a = 5
    w.k1 = 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(k1(&w, q))'),
('k2', '''fn k2(w: *W, q: *Pr) -> i64
ensure w.k1 == 5
    w.k1 = 5
    q.a = 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(k2(&w, q))'),
('k3', '''fn k3(w: *W, q: *Pr) -> i64
ensure w.k2 == old(w.k2)
    q.b = 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(k3(&w, q))'),
('k4', '''fn k4(w: *W, q: *Pr) -> i64
ensure w.k1 == 5 and q.a == 9
    w.k1 = 5
    if w.k3 == 6
        q.a = 9
    end
    q.a = 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(k4(&w, q))'),
('k5', '''fn k5(w: *W, q: *Pr) -> i64
ensure w.p.a == old(w.p.a)
    const t: *Pr = q - 1
    t.a = 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(k5(&w, q))'),
('k6', '''fn k6(w: *W, q: *Pr) -> i64
ensure q.b == old(q.b)
    w.k2 = 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(k6(&w, q))'),
('k8', '''fn k8(w: *W, q: *Pr) -> i64
ensure w.k1 == old(w.k1) + 1
    w.k1 = w.k1 + 1
    q.a = w.k1 + 1
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(k8(&w, q))'),
('k9', '''fn k9(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    w.k1 = w.k1 + 1
    w.k2 = 0
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(k9(&w, q))'),
('l1', '''fn l1(w: *W) -> i64
ensure w.k1 == 7
    w.k1 = 7
    const q: *Pr = mv(&w.p)
    q.a = 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(l1(&w))'),
('l2', '''fn l2(w: *W, q: *Pr) -> i64
ensure w.k1 == 5
    w.k1 = 5
    *q = Pr { a: 8, b: 8 }
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(l2(&w, q))'),
('l3', '''fn l3(w: *W, q: *Pr, x: *Pr) -> i64
ensure q.a == 5
    for i in 0 .. 2
        q.a = 5
        w.k1 = i
    end
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(l3(&w, q, q))'),
('n1', '''fn n1(s: *S, p: *u8, t: string) -> i64
ensure s.c == old(s.c)
    Memcpy(p, t.data, 2)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, b: 5, c: 6, f: 7 }\nprintln(n1(&s, &s.b, "abcd"))'),
('n2', '''fn n2(s: *S, p: *u8, t: string) -> i64
ensure s.f == old(s.f)
    Memcpy(p, t.data, 9)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, b: 5, c: 6, f: 7 }\nprintln(n2(&s, &s.b, "abcdefghijklmn"))'),
('n3', '''fn n3(s: *S, t: string) -> i64
ensure s.f == old(s.f)
    Memcpy(&s.b, t.data, 9)
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, b: 5, c: 6, f: 7 }\nprintln(n3(&s, "abcdefghijklmn"))'),
('n6', '''fn n6(s: *S) -> i64
ensure s.z == old(s.z)
    mut t: Hold = Hold { p: &s.i, q: null }
    raw(t.p[1]).a = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, b: 5, c: 6, f: 7 }\nprintln(n6(&s))'),
('n7', '''fn n7(s: *S) -> i64 performs allocs
ensure s.z == old(s.z)
    mut v: Vec<*In> = Vec.new(ambient, 2)
    v.push(&s.i)
    const q: *In = v[0]
    raw(q[1]).a = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, b: 5, c: 6, f: 7 }\nprintln(n7(&s))'),
('n8', '''fn n8(s: *S, h: Hold) -> i64
ensure s.z == old(s.z)
    const {p, q} = h
    raw(p[1]).a = 9
    *q = 2
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, b: 5, c: 6, f: 7 }\nprintln(n8(&s, Hold { p: &s.i, q: &s.n }))'),
('n9', '''fn n9(s: *S) -> i64
ensure s.c == old(s.c)
    mut t: string = "ab"
    mut d: *u8 = &s.b
    d = d + 1
    *d = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, b: 5, c: 6, f: 7 }\nprintln(n9(&s))'),
('q2', '''fn q2(s: *S, h: *Hold) -> i64
ensure s.z == old(s.z)
    const p: *In = (h?.p) ?? null
    raw(p[1]).a = 9
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, b: 5, c: 6, f: 7 }\nmut h = Hold { p: &s.i, q: null }\nprintln(q2(&s, &h))'),
('q3', '''fn q3(s: *S, p: *In) -> i64
ensure s.z == old(s.z)
    with arena(64) as t
        const q: *Hold = Hold.alloc(t)
        q.p = p
        raw(q.p[1]).a = 9
    end
    return 1
end''',
 'mut s = S { n: 1, m: 2, i: In { a: 3 }, z: 4, b: 5, c: 6, f: 7 }\nprintln(q3(&s, &s.i))'),
]),
('''struct In
    a: i64
end
struct S
    n: i64
    m: i64
    i: In
    z: i64
    b: u8
    c: u8
    f: i64
end
struct Pr
    a: i64
    b: i64
end
struct W
    k0: i64
    p: Pr
    k1: i64
    k2: i64
    k3: i64
end
struct Hold
    p: *In
    q: *i64
end
fn setk(p: *In, k: i64)
    raw(p[k]) = In { a: 99 }
end
fn mv(p: *Pr) -> *Pr
    return p + 1
end
struct Two
    w: W
    e: i64
    f: i64
end
fn poke(p: *i64)
    *p = 9
end
fn pokew(w: *W)
    w.k1 = 9
end''', '''''', [
('k1', '''fn k1(w: *W, q: *Pr) -> i64
ensure q.a == 5
    q.a = 5
    w.k1 = 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(k1(&w, q))'),
('k6', '''fn k6(w: *W, q: *Pr) -> i64
ensure q.b == old(q.b)
    w.k2 = 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(k6(&w, q))'),
('k9', '''fn k9(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    w.k1 = w.k1 + 1
    w.k2 = 0
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(k9(&w, q))'),
('r1', '''fn r1(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    poke(&w.k1)
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(r1(&w, q))'),
('r2', '''fn r2(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    pokew(w)
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(r2(&w, q))'),
('r3', '''fn r3(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    const x: *W = w
    x.k1 = 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(r3(&w, q))'),
('r4', '''fn r4(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    raw(w[0]).k1 = 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(r4(&w, q))'),
('r5', '''fn r5(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    *w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 9, k2: 5, k3: 6 }
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(r5(&w, q))'),
('r6', '''fn r6(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    const x: *i64 = &w.k1
    *x = 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(r6(&w, q))'),
('r7', '''fn r7(w: *W, q: *Pr) -> i64
ensure q.a == 5
    q.a = 5
    if w.k3 == 6
        w.k1 = 9
    end
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(r7(&w, q))'),
('r8', '''fn r8(w: *W, q: *Pr) -> i64
ensure q.a > 0
    if q.a <= 0 return 0 end
    w.k1 = 0 - 9
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(r8(&w, q))'),
('r9', '''fn r9(t: *Two, q: *W) -> i64
ensure q.k0 == old(q.k0)
    t.e = 9
    return 1
end''',
 'mut t = Two { w: W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }, e: 7, f: 8 }\nmut w: *W = &t.w\nconst q: *Pr = mv(&w.p)\nprintln(r9(&t, w + 1))'),
('s1', '''fn s1(t: *Two, q: *Pr) -> i64
ensure q.a == old(q.a)
    t.w.k1 = 9
    return 1
end''',
 'mut t = Two { w: W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }, e: 7, f: 8 }\nmut w: *W = &t.w\nconst q: *Pr = mv(&w.p)\nprintln(s1(&t, q))'),
('s2', '''fn s2(v: *Vec<W>, q: *Pr) -> i64
ensure q.a == old(q.a)
    v[0].k1 = 9
    return 1
end''',
 'mut v: Vec<W> = Vec.new(ambient, 2)\nv.push(W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 })\nprintln(s2(&v, mv(&v[0].p)))'),
]),
('''struct Pr
    a: i64
    b: i64
end
struct W
    k0: i64
    p: Pr
    k1: i64
    k2: i64
    k3: i64
end
struct Nd
    v: i64
    a: i64
    next: *Nd
end
struct Ch
    x: Nd
    y: Nd
    z: i64
    e: *Nd
end
struct Bx
    q: *Pr
    n: i64
end
struct Two
    s: W
    e: i64
    f: i64
    g: i64
end
generic struct Gp<T>
    v: T
    k: i64
    j: i64
end
fn mv(p: *Pr) -> *Pr
    return p + 1
end
fn mvn(p: *Nd) -> *Nd
    return p + 1
end
fn mvi(p: *i64, n: i64) -> *i64
    return p + n
end
generic fn mvg<T>(p: *T) -> *T
    return p + 1
end
fn bumpk(w: *W)
    w.k1 = w.k1 + 1
end
fn getq(b: *Bx) -> *Pr
    return b.q
end''', '''''', [
('aa1', '''fn aa1(w: *W, q: *Pr) -> i64
ensure result == q.a
    const x: i64 = q.a
    w.k1 = 9
    return x
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(aa1(&w, q))'),
('aa2', '''fn aa2(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    const x: *i64 = &q.a
    w.k1 = 9
    println(*x)
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(aa2(&w, q))'),
('aa3', '''fn aa3(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    const x: *Pr = q
    const y: *W = w
    y.k1 = x.a + 1
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(aa3(&w, q))'),
('aa4', '''fn aa4(w: *W, q: *Pr) -> i64
ensure result == 0
    const x: i64 = q.a
    w.k1 = x + 1
    return q.a - x
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(aa4(&w, q))'),
('aa5', '''fn aa5(w: *W, q: *Pr) -> i64
ensure result == 1
    const x: i64 = w.k1
    q.a = x + 5
    return w.k1 - x + 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(aa5(&w, q))'),
('aa6', '''fn aa6(w: *W, q: *Pr) -> i64
ensure result == 1
    const x: i64 = q.a
    w.k1 = x + 5
    if q.a == x return 1 end
    return 2
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(aa6(&w, q))'),
('bb1', '''fn bb1(c: *Ch, h: *Nd) -> i64
ensure h.next.v == old(h.next.v)
    c.y.v = 77
    return 1
end''',
 'mut c = Ch { x: Nd { v: 1, a: 2, next: null }, y: Nd { v: 3, a: 4, next: null }, z: 5, e: null }\nmut h = Nd { v: 7, a: 8, next: null }\nh.next = &c.y\nc.x.next = &c.x\nc.y.next = &c.y\nconst m: *Nd = mvn(&c.x)\nprintln(bb1(&c, &h))'),
('bb2', '''fn bb2(c: *Ch, m: *Nd) -> i64
ensure m.next.v == old(m.next.v)
    c.y.v = 77
    return 1
end''',
 'mut c = Ch { x: Nd { v: 1, a: 2, next: null }, y: Nd { v: 3, a: 4, next: null }, z: 5, e: null }\nmut h = Nd { v: 7, a: 8, next: null }\nh.next = &c.y\nc.x.next = &c.x\nc.y.next = &c.y\nconst m: *Nd = mvn(&c.x)\nprintln(bb2(&c, m))'),
('bb3', '''fn bb3(c: *Ch, m: *Nd) -> i64
ensure m.v == old(m.v)
    c.y.v = 77
    return 1
end''',
 'mut c = Ch { x: Nd { v: 1, a: 2, next: null }, y: Nd { v: 3, a: 4, next: null }, z: 5, e: null }\nmut h = Nd { v: 7, a: 8, next: null }\nh.next = &c.y\nc.x.next = &c.x\nc.y.next = &c.y\nconst m: *Nd = mvn(&c.x)\nprintln(bb3(&c, m))'),
('bb4', '''fn bb4(c: *Ch, m: *Nd) -> i64
ensure c.z == old(c.z)
    const k: *Nd = m + 1
    k.v = 77
    return 1
end''',
 'mut c = Ch { x: Nd { v: 1, a: 2, next: null }, y: Nd { v: 3, a: 4, next: null }, z: 5, e: null }\nmut h = Nd { v: 7, a: 8, next: null }\nh.next = &c.y\nc.x.next = &c.x\nc.y.next = &c.y\nconst m: *Nd = mvn(&c.x)\nprintln(bb4(&c, m))'),
('bb5', '''fn bb5(c: *Ch, m: *Nd) -> i64
ensure c.y.next.a == old(c.y.next.a)
    m.a = 77
    return 1
end''',
 'mut c = Ch { x: Nd { v: 1, a: 2, next: null }, y: Nd { v: 3, a: 4, next: null }, z: 5, e: null }\nmut h = Nd { v: 7, a: 8, next: null }\nh.next = &c.y\nc.x.next = &c.x\nc.y.next = &c.y\nconst m: *Nd = mvn(&c.x)\nprintln(bb5(&c, m))'),
('bb6', '''fn bb6(c: *Ch, m: *Nd) -> i64
ensure m.next.a == 5
    m.next.a = 5
    c.y.a = 6
    return 1
end''',
 'mut c = Ch { x: Nd { v: 1, a: 2, next: null }, y: Nd { v: 3, a: 4, next: null }, z: 5, e: null }\nmut h = Nd { v: 7, a: 8, next: null }\nh.next = &c.y\nc.x.next = &c.x\nc.y.next = &c.y\nconst m: *Nd = mvn(&c.x)\nprintln(bb6(&c, m))'),
('bb7', '''fn bb7(c: *Ch, m: *Nd) -> i64
ensure m.v == old(m.v)
    c.y = Nd { v: 77, a: 1, next: null }
    return 1
end''',
 'mut c = Ch { x: Nd { v: 1, a: 2, next: null }, y: Nd { v: 3, a: 4, next: null }, z: 5, e: null }\nmut h = Nd { v: 7, a: 8, next: null }\nh.next = &c.y\nc.x.next = &c.x\nc.y.next = &c.y\nconst m: *Nd = mvn(&c.x)\nprintln(bb7(&c, m))'),
('cc1', '''fn cc1(p: *Pr, q: *Pr) -> i64
ensure p.a == old(p.a)
    const s: *Pr = q - 1
    s.a = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(cc1(&w.p, q))'),
('cc3', '''fn cc3(q: *Pr, r: *W) -> i64
ensure r.k0 == old(r.k0)
    q.a = 77
    q.b = 78
    return 1
end''',
 'mut t = Two { s: W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }, e: 7, f: 8, g: 9 }\nconst q: *Pr = mv(&t.s.p)\nconst r: *W = &t.s + 1\nprintln(cc3(q + 1, r))'),
('cc4', '''fn cc4(q: *Pr, r: *W, t: *Two) -> i64
ensure r.p.a == old(r.p.a)
    t.f = 77
    return 1
end''',
 'mut t = Two { s: W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }, e: 7, f: 8, g: 9 }\nconst q: *Pr = mv(&t.s.p)\nconst r: *W = &t.s + 1\nprintln(cc4(q, r, &t))'),
('cc5', '''fn cc5(x: *i64, r: *W) -> i64
ensure r.k0 == old(r.k0)
    *x = 77
    return 1
end''',
 'mut t = Two { s: W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }, e: 7, f: 8, g: 9 }\nconst q: *Pr = mv(&t.s.p)\nconst r: *W = &t.s + 1\nprintln(cc5(mvi(&t.s.k1, 3), r))'),
('cc6', '''fn cc6(q: *Pr, x: *i64) -> i64
ensure q.b == old(q.b)
    raw(x[0]) = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(cc6(q, mvi(&w.k0, 4)))'),
('cc7', '''fn cc7(q: *Pr, x: *i64) -> i64
ensure q.a == 5
    q.a = 5
    raw(x[0]) = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(cc7(q, mvi(&w.k0, 3)))'),
('dd1', '''fn dd1(w: *W, b: *Bx) -> i64
ensure b.q.a == old(b.q.a)
    w.k1 = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nmut b = Bx { q: q, n: 0 }\nprintln(dd1(&w, &b))'),
('dd2', '''fn dd2(w: *W, b: *Bx) -> i64
ensure w.k1 == old(w.k1)
    b.q.a = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nmut b = Bx { q: q, n: 0 }\nprintln(dd2(&w, &b))'),
('dd3', '''fn dd3(w: *W, b: Bx) -> i64
ensure b.q.a == 5
    b.q.a = 5
    w.k1 = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nmut b = Bx { q: q, n: 0 }\nprintln(dd3(&w, b))'),
('dd4', '''fn dd4(w: *W, b: *Bx) -> i64
ensure result == 0
    const x: *Pr = getq(b)
    const y: i64 = x.a
    w.k1 = 77
    return x.a - y
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nmut b = Bx { q: q, n: 0 }\nprintln(dd4(&w, &b))'),
('dd5', '''fn dd5(w: *W, b: *Bx) -> i64
ensure b.q.b == old(b.q.b)
    w.k2 = 77
    b.n = 1
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nmut b = Bx { q: q, n: 0 }\nprintln(dd5(&w, &b))'),
('ee1', '''fn ee1(w: *W, v: *Vec<Bx>) -> i64
ensure v[0].q.a == old(v[0].q.a)
    w.k1 = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nmut v: Vec<Bx> = Vec.new(ambient, 2)\nv.push(Bx { q: q, n: 0 })\nprintln(ee1(&w, &v))'),
('ee2', '''fn ee2(w: *W, v: *Vec<Bx>) -> i64
ensure w.k1 == old(w.k1)
    v[0].q.a = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nmut v: Vec<Bx> = Vec.new(ambient, 2)\nv.push(Bx { q: q, n: 0 })\nprintln(ee2(&w, &v))'),
('ee3', '''fn ee3(w: *W, v: *Vec<*Pr>) -> i64
ensure v[0].a == old(v[0].a)
    w.k1 = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nmut v: Vec<*Pr> = Vec.new(ambient, 2)\nv.push(q)\nprintln(ee3(&w, &v))'),
('ee4', '''fn ee4(w: *W, v: *Vec<*Pr>) -> i64
ensure w.k1 == 5
    w.k1 = 5
    v[0].a = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nmut v: Vec<*Pr> = Vec.new(ambient, 2)\nv.push(q)\nprintln(ee4(&w, &v))'),
('ee5', '''fn ee5(w: *W, v: *Vec<Bx>, b: *Bx) -> i64
ensure b.q.a == old(b.q.a)
    *b = v[0]
    w.k1 = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nmut b = Bx { q: q, n: 0 }\nmut v: Vec<Bx> = Vec.new(ambient, 2)\nv.push(Bx { q: q, n: 0 })\nprintln(ee5(&w, &v, &b))'),
('ff1', '''fn ff1(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a) + 1
    q.a = q.a + 1
    w.k1 = w.k1 + 1
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(ff1(&w, q))'),
('ff2', '''fn ff2(w: *W, q: *Pr) -> i64
ensure w.k1 == old(q.a) + 1 or w.k2 == old(w.k2)
    w.k1 = w.k1 + 2
    q.b = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(ff2(&w, q))'),
('ff3', '''fn ff3(w: *W, q: *Pr) -> i64
ensure old(q.a) == q.a
    bumpk(w)
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(ff3(&w, q))'),
('ff4', '''fn ff4(w: *W, q: *Pr) -> i64
ensure q.a >= old(q.a)
    w.k1 = w.k1 - 1
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(ff4(&w, q))'),
('ff5', '''fn ff5(w: *W, q: *Pr) -> i64
ensure q.b - old(q.b) == 0
    w.k2 = 0
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(ff5(&w, q))'),
('gg1', '''fn gg1(g: *Gp<Pr>, q: *Pr) -> i64
ensure q.a == old(q.a)
    g.k = 77
    return 1
end''',
 'mut g = Gp<Pr> { v: Pr { a: 1, b: 2 }, k: 3, j: 4 }\nconst q: *Pr = mvg<Pr>(&g.v)\nprintln(gg1(&g, q))'),
('gg2', '''fn gg2(g: *Gp<Pr>, q: *Pr) -> i64
ensure g.j == old(g.j)
    q.b = 77
    return 1
end''',
 'mut g = Gp<Pr> { v: Pr { a: 1, b: 2 }, k: 3, j: 4 }\nconst q: *Pr = mvg<Pr>(&g.v)\nprintln(gg2(&g, q))'),
('gg3', '''generic fn gg3<T>(g: *Gp<T>, q: *Pr) -> i64
ensure q.a == old(q.a)
    g.k = 77
    return 1
end''',
 'mut g = Gp<Pr> { v: Pr { a: 1, b: 2 }, k: 3, j: 4 }\nconst q: *Pr = mvg<Pr>(&g.v)\nprintln(gg3<Pr>(&g, q))'),
('gg4', '''fn gg4(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    for i in 0 .. 2
        w.k1 = w.k1 + i
    end
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(gg4(&w, q))'),
('gg5', '''fn gg5(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    defer bumpk(w)
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(gg5(&w, q))'),
('gg6', '''fn gg6(w: *W, q: *Pr) -> i64
ensure q.a == old(q.a)
    match w.k3
        case 6 => w.k1 = 77
        case _ => println(0)
    end
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(gg6(&w, q))'),
('gg7', '''fn gg7(w: *W) -> i64
ensure w.k1 == old(w.k1)
    const q: *Pr = mv(&w.p)
    const z: *Pr = q
    z.a = 77
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(gg7(&w))'),
('hh1', '''fn hh1(w: *W, q: *Pr) -> i64
ensure result == 0
    const x: i64 = q.a
    w.k1 = x + 1
    const y: i64 = q.a
    return y - x
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(hh1(&w, q))'),
('hh2', '''fn hh2(w: *W, q: *Pr) -> i64
ensure result == 1
    const x: i64 = q.a
    w.k1 = x + 1
    if q.a != x return 2 end
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(hh2(&w, q))'),
('hh3', '''fn hh3(w: *W, q: *Pr) -> i64
ensure result == 7
    q.a = 7
    w.k1 = 9
    return q.a
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(hh3(&w, q))'),
('hh4', '''fn hh4(w: *W, q: *Pr) -> i64
ensure result == 7
    w.k1 = 7
    q.a = 9
    return w.k1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(hh4(&w, q))'),
('hh5', '''fn hh5(w: *W, q: *Pr) -> i64
ensure w.k3 == 7
    q.a = 7
    w.k1 = 9
    w.k3 = q.a
    return 1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(hh5(&w, q))'),
('hh6', '''fn hh6(w: *W, q: *Pr) -> i64
ensure result == old(q.a)
    w.k1 = 9
    return q.a
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(hh6(&w, q))'),
('hh7', '''fn hh7(w: *W, q: *Pr) -> i64
ensure result == old(q.a)
    bumpk(w)
    return q.a
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(hh7(&w, q))'),
('hh8', '''fn hh8(w: *W, q: *Pr) -> i64
ensure result == 0
    const x: i64 = q.a
    bumpk(w)
    return q.a - x
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nprintln(hh8(&w, q))'),
('hh9', '''fn hh9(w: *W, b: *Bx) -> i64
ensure result == 0
    const x: i64 = b.q.a
    w.k1 = x + 1
    return b.q.a - x
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nconst q: *Pr = mv(&w.p)\nmut b = Bx { q: q, n: 0 }\nprintln(hh9(&w, &b))'),
('kk1', '''fn kk1(w: *W, u: *W) -> i64
ensure result == 0
    const x: i64 = u.k1
    w.k1 = x + 1
    return u.k1 - x
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nprintln(kk1(&w, &w))'),
('kk2', '''fn kk2(w: *W, q: *Pr) -> i64
ensure result == 0
    const x: i64 = q.a
    w.p.a = x + 1
    return q.a - x
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nprintln(kk2(&w, &w.p))'),
('kk3', '''fn kk3(w: *W, q: *i64) -> i64
ensure result == 0
    const x: i64 = raw(q[0])
    w.k1 = x + 1
    return raw(q[0]) - x
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nprintln(kk3(&w, &w.k1))'),
('kk4', '''fn kk4(w: *W, q: *i64) -> i64
ensure result == 0
    const x: i64 = w.k1
    raw(q[0]) = x + 1
    return w.k1 - x
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nprintln(kk4(&w, &w.k1))'),
('kk5', '''fn kk5(w: *W, u: *W) -> i64
ensure result == 7
    u.k1 = 7
    w.k1 = 9
    return u.k1
end''',
 'mut w = W { k0: 1, p: Pr { a: 2, b: 3 }, k1: 4, k2: 5, k3: 6 }\nprintln(kk5(&w, &w))'),
]),
('''struct C
    n: i64
    m: i64
end
fn bump(c: *C)
    c.n = c.n + 1
end
fn put(p: *i64, v: i64)
    raw(p[0]) = v
end
generic fn wr<T>(p: *T, v: T)
    *p = v
end''', '''''', [
('ma1', '''fn ma1(c: *C) -> i64
ensure result == 0
    const x: i64 = c.n
    bump(c)
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(ma1(&c))'),
('ma2', '''fn ma2(c: *C, d: *C) -> i64
ensure result == 0
    const x: i64 = d.n
    bump(c)
    return d.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(ma2(&c, &c))'),
('ma3', '''fn ma3(c: *C, q: *i64) -> i64
ensure result == 0
    const x: i64 = c.n
    raw(q[0]) = x + 1
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(ma3(&c, &c.n))'),
('ma4', '''fn ma4(c: *C, q: *i64) -> i64
ensure result == 0
    const x: i64 = c.n
    *q = x + 1
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(ma4(&c, &c.n))'),
('ma5', '''fn ma5(c: *C, q: *i64) -> i64
ensure result == 0
    const x: i64 = c.n
    put(q, 9)
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(ma5(&c, &c.n))'),
('ma6', '''fn ma6(c: *C) -> i64
ensure result == 0
    const x: i64 = c.n
    put(&c.n, 9)
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(ma6(&c))'),
('ma7', '''fn ma7(c: *C, v: *Vec<C>) -> i64
ensure result == 0
    const x: i64 = c.n
    v[0] = C { n: 9, m: 9 }
    return c.n - x
end''',
 'mut v: Vec<C> = Vec.new(ambient, 2)\nv.push(C { n: 1, m: 2 })\nprintln(ma7(&v[0], &v))'),
('ma8', '''fn ma8(c: *C, d: *C) -> i64
ensure result == 0
    const x: i64 = c.n
    d.n = 9
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(ma8(&c, &c))'),
('ma9', '''fn ma9(v: *Vec<i64>) -> i64
ensure result == 0
    const x: i64 = v.length
    v.push(1)
    return v.length - x
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 2)\nprintln(ma9(&v))'),
('mb1', '''fn mb1(c: *C) -> i64
ensure result == 1
    const x: i64 = c.n
    bump(c)
    return c.n / x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(mb1(&c))'),
('mb2', '''fn mb2(c: *C) -> i64
ensure result == 1
    const x: i64 = c.n
    bump(c)
    return c.n - x + 1
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(mb2(&c))'),
('mb3', '''fn mb3(c: *C) -> i64
ensure result <= 0
    const x: i64 = c.n
    bump(c)
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(mb3(&c))'),
('mb4', '''fn mb4(c: *C) -> i64
ensure c.m == 0
    const x: i64 = c.n
    bump(c)
    c.m = c.n - x
    return 1
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(mb4(&c))'),
('mb5', '''fn mb5(c: *C, q: *i64) -> i64
ensure c.m == 0
    const x: i64 = c.n
    *q = x + 1
    c.m = c.n - x
    return 1
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(mb5(&c, &c.n))'),
('mb6', '''fn mb6(c: *C, q: *i64) -> i64
ensure result == 0
    const x: i64 = c.n
    if c.m == 2
        *q = x + 1
    end
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(mb6(&c, &c.n))'),
('mb7', '''fn mb7(c: *C, q: *i64) -> i64
ensure result == 0
    mut x: i64 = 0
    x = c.n
    *q = x + 1
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(mb7(&c, &c.n))'),
('mb8', '''fn mb8(c: *C, q: *i64) -> i64
ensure result == 0
    const x: i64 = c.n
    wr<i64>(q, 9)
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(mb8(&c, &c.n))'),
('mb9', '''fn mb9(c: *C, q: *i64) -> i64
ensure result == 2
    const x: i64 = c.n + c.m
    *q = 9
    return c.n + c.m - x + 2
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(mb9(&c, &c.n))'),
('mc1', '''fn mc1(c: *C, q: *i64) -> bool
ensure result == true
    const x: i64 = c.n
    *q = x + 1
    return c.n == x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(mc1(&c, &c.n))'),
('mc2', '''fn mc2(c: *C) -> bool
ensure result == true
    const x: i64 = c.n
    bump(c)
    return c.n == x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(mc2(&c))'),
]),
('''struct C
    n: i64
    m: i64
end
struct Q
    c: C
    s: string
    v: Vec<i64>
    k: i64
end
enum E
    A
    B
end
fn put(p: *i64, v: i64)
    raw(p[0]) = v
end
fn puts_(p: *string, v: string)
    *p = v
end
fn get(c: *C) -> i64
    return c.n
end
fn twice(c: *C) -> i64
ensure result == c.n * 2
    return c.n * 2
end
fn at0(v: *Vec<i64>) -> i64
    return v[0]
end
fn len_(q: *Q) -> i64
    return q.s.length
end
fn setall(c: *C, d: C)
    *c = d
end
fn dbl(x: i64) -> i64
ensure result == x * 2
    return x * 2
end''', '''''', [
('sa1', '''fn sa1(c: *C) -> i64
ensure result == 0
    const x: i64 = get(c)
    put(&c.n, 9)
    return get(c) - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sa1(&c))'),
('sa2', '''fn sa2(c: *C) -> i64
ensure result == 0
    const x: i64 = twice(c)
    put(&c.n, 9)
    return twice(c) - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sa2(&c))'),
('sa3', '''fn sa3(c: *C, p: *i64) -> i64
ensure result == 0
    const x: i64 = twice(c)
    *p = 9
    return twice(c) - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sa3(&c, &c.n))'),
('sa4', '''fn sa4(c: *C, p: *i64) -> i64
ensure result == 0
    const x: i64 = dbl(c.n)
    *p = 9
    return dbl(c.n) - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sa4(&c, &c.n))'),
('sa5', '''fn sa5(c: *C, p: *i64) -> i64
ensure result == 0
    const x: i64 = twice(c)
    *p = 9
    return c.n * 2 - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sa5(&c, &c.n))'),
('sa6', '''fn sa6(c: *C, d: *C) -> i64
ensure result == 0
    const x: i64 = twice(d)
    c.n = 9
    const y: i64 = twice(d)
    return y - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sa6(&c, &c))'),
('sb1', '''fn sb1(q: *Q, p: *string) -> i64
ensure result == 0
    const x: i64 = q.s.length
    *p = "abcdef"
    return q.s.length - x
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nmut q = Q { c: C { n: 1, m: 2 }, s: "abc", v: v, k: 0 }\nprintln(sb1(&q, &q.s))'),
('sb2', '''fn sb2(q: *Q) -> i64
ensure result == 0
    const x: i64 = q.s.length
    puts_(&q.s, "abcdef")
    return q.s.length - x
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nmut q = Q { c: C { n: 1, m: 2 }, s: "abc", v: v, k: 0 }\nprintln(sb2(&q))'),
('sb3', '''fn sb3(q: *Q, p: *string) -> i64
ensure result == 0
    const x: i64 = len_(q)
    *p = "abcdef"
    return len_(q) - x
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nmut q = Q { c: C { n: 1, m: 2 }, s: "abc", v: v, k: 0 }\nprintln(sb3(&q, &q.s))'),
('sb4', '''fn sb4(q: *Q, p: *string) -> i64
ensure result == 0
    const t: string = q.s
    *p = "abcdef"
    return q.s.length - t.length
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nmut q = Q { c: C { n: 1, m: 2 }, s: "abc", v: v, k: 0 }\nprintln(sb4(&q, &q.s))'),
('sc1', '''fn sc1(v: *Vec<i64>) -> i64
ensure result == 0
    const x: i64 = v[0]
    v[0] = 9
    return v[0] - x
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nprintln(sc1(&v))'),
('sc2', '''fn sc2(v: *Vec<i64>, w: *Vec<i64>) -> i64
ensure result == 0
    const x: i64 = v[0]
    w[0] = 9
    return v[0] - x
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nprintln(sc2(&v, &v))'),
('sc3', '''fn sc3(v: *Vec<i64>) -> i64
ensure result == 0
    const x: i64 = v[0]
    v.swap(0, 1)
    return v[0] - x
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nprintln(sc3(&v))'),
('sc4', '''fn sc4(v: *Vec<i64>, w: *Vec<i64>) -> i64
ensure result == 0
    const x: i64 = v.length
    w.push(3)
    return v.length - x
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nprintln(sc4(&v, &v))'),
('sc5', '''fn sc5(v: *Vec<i64>) -> i64
ensure result == 0
    const x: i64 = at0(v)
    v[0] = 9
    return at0(v) - x
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nprintln(sc5(&v))'),
('sc6', '''fn sc6(v: *Vec<i64>, i: i64) -> i64
ensure result == 0
    const x: i64 = v[i]
    v[0] = 9
    return v[i] - x
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nprintln(sc6(&v, 0))'),
('sc7', '''fn sc7(v: *Vec<i64>, p: *i64) -> i64
ensure result == 0
    const x: i64 = v[0]
    *p = 9
    return v[0] - x
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nprintln(sc7(&v, &v[0]))'),
('sc8', '''fn sc8(v: *Vec<i64>) -> i64
ensure result == 0
    const x: i64 = v[v.length - 1]
    v.push(9)
    return v[v.length - 1] - x
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nprintln(sc8(&v))'),
('sd1', '''fn sd1(c: *C, p: *i64) -> i64
ensure result == 0
    const k: C = *c
    *p = 9
    return c.n - k.n
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sd1(&c, &c.n))'),
('sd2', '''fn sd2(c: *C, d: *C) -> i64
ensure result == 0
    const k: C = *c
    d.n = 9
    return c.n - k.n
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sd2(&c, &c))'),
('sd3', '''fn sd3(q: *Q, d: *C) -> i64
ensure result == 0
    const k: C = q.c
    d.n = 9
    return q.c.n - k.n
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nmut q = Q { c: C { n: 1, m: 2 }, s: "abc", v: v, k: 0 }\nprintln(sd3(&q, &q.c))'),
('sd4', '''fn sd4(q: *Q, p: *i64) -> i64
ensure result == 0
    const k: C = q.c
    *p = 9
    const j: C = q.c
    return j.n - k.n
end''',
 'mut v: Vec<i64> = Vec.new(ambient, 1)\nv.push(1)\nv.push(5)\nmut q = Q { c: C { n: 1, m: 2 }, s: "abc", v: v, k: 0 }\nprintln(sd4(&q, &q.c.n))'),
('sd5', '''fn sd5(c: *C) -> i64
ensure result == 0
    const k: C = *c
    setall(c, C { n: 9, m: 9 })
    return c.n - k.n
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sd5(&c))'),
('sd6', '''fn sd6(c: *C, p: *i64) -> i64
ensure result == 0
    const k: C = C { n: c.n, m: 1 }
    *p = 9
    return c.n - k.n
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sd6(&c, &c.n))'),
('sd7', '''fn sd7(c: *C, d: *C) -> i64
ensure result == 0
    const k: C = *c
    *d = C { n: 9, m: 1 }
    *c = k
    d.m = 3
    return c.m - k.m
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sd7(&c, &c))'),
('se1', '''fn se1(c: *C, p: *i64) -> i64
ensure result == 0
    mut x: i64 = 0
    if c.m == 2
        x = c.n
    else
        x = c.n
    end
    *p = 9
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(se1(&c, &c.n))'),
('se2', '''fn se2(c: *C, p: *i64) -> i64
ensure result == 0
    mut x: i64 = 1
    if c.m == 2 x = c.n end
    *p = 9
    if c.m != 2 return 0 end
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(se2(&c, &c.n))'),
('se3', '''fn se3(c: *C, p: *i64) -> i64
ensure result == 0
    mut x: i64 = 0
    match c.m
        case 2 => x = c.n
        case _ => x = c.n
    end
    *p = 9
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(se3(&c, &c.n))'),
('se4', '''fn se4(c: *C, p: *i64) -> i64
ensure result == 0
    mut x: i64 = 0
    if c.m == 2
        x = c.n
        *p = 9
    else
        x = c.n
    end
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(se4(&c, &c.n))'),
('se5', '''fn se5(c: *C, p: *i64) -> i64
ensure result == 0
    const x: i64 = c.n
    if c.m == 2
        *p = 9
        return c.n - x
    end
    return 0
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(se5(&c, &c.n))'),
('se6', '''fn se6(c: *C, p: *i64) -> i64
ensure result == 0
    const x: i64 = c.n
    if c.n != x return 0 end
    *p = 9
    if c.n == x return 0 end
    return 1
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(se6(&c, &c.n))'),
('sf1', '''fn sf1(c: *C, p: *i64) -> i64
ensure result == 0
    const x: i64 = c.n
    const y: i64 = x
    *p = 9
    return c.n - y
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sf1(&c, &c.n))'),
('sf2', '''fn sf2(c: *C, p: *i64) -> i64
ensure result == 0
    const x: i64 = c.n + c.m
    *p = 9
    const y: i64 = c.n + c.m
    return y - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sf2(&c, &c.n))'),
('sf3', '''fn sf3(c: *C, p: *i64) -> i64
ensure result == 0
    const x: i64 = *p
    c.n = 9
    return *p - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sf3(&c, &c.n))'),
('sf4', '''fn sf4(c: *C, p: *i64) -> i64
ensure result == 0
    const x: i64 = c.n
    defer put(p, 7)
    *p = 9
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sf4(&c, &c.n))'),
('sf5', '''fn sf5(c: *C, p: *i64) -> i64
ensure result == 0
    mut x: i64 = c.n
    for i in 0 .. 2
        *p = x + 1
        x = x + 0
    end
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sf5(&c, &c.n))'),
('sf6', '''fn sf6(c: *C, p: *i64) -> i64
ensure result == 0
    const x: i64 = c.n
    *p = 9
    return (c.n - x) * 3 + 0
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sf6(&c, &c.n))'),
('sf7', '''fn sf7(c: *C, p: *i64) -> i64
ensure result == 0
    const x: i64 = c.n
    *p = 9
    return 0 - x + c.n
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sf7(&c, &c.n))'),
('sf8', '''fn sf8(c: *C, p: *i64) -> i64
ensure result == old(c.n)
    const x: i64 = c.n
    *p = 9
    return c.n
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sf8(&c, &c.n))'),
('sf9', '''fn sf9(c: *C, p: *i64) -> i64
ensure result + old(c.n) == old(c.n)
    const x: i64 = c.n
    *p = 9
    return c.n - x
end''',
 'mut c = C { n: 1, m: 2 }\nprintln(sf9(&c, &c.n))'),
]),
# A match whose `case _` does nothing: what holds after it holds on that path too (#2203).
('''struct C
    k: i64
end''', '''''', [
('mr1', '''fn mr1(c: C) -> i64
    ensure result > 0
    mut r: i64 = 0 - 1
    match c
        case C { k: 1 } => r = 1
        case C { k: 2 } => r = 2
        case _ =>
    end
    return r
end''',
 'println(mr1(C { k: 9 }))'),
('mr2', '''fn mr2(p: *i64) -> i64
    ensure result > 0
    mut r: i64 = 0 - 1
    match p
        case null => r = 1
        case _ =>
    end
    return r
end''',
 'mut n: i64 = 3\nprintln(mr2(&n))'),
('mr3', '''fn mr3(n: i64) -> i64
    require n > 0
    return n
end''',
 'mut r: i64 = 0 - 1\nmatch C { k: 9 }\n    case C { k: 1 } => r = 1\n    case C { k: 2 } => r = 2\n    case _ =>\nend\nprintln(mr3(r))'),
]),
]

OBJECTS = '''struct C
    m: i64
    n: i64
end
struct Q
    c: *C
    z: i64
    d: *C
end
struct S
    i: C
    z: i64
    y: i64
    u: u64
    t: i64
end
struct HK
    k: *i64
end
struct HC
    k: *C
end
generic struct G<T>
    v: T
    k: i64
    w: T
end
fn put(p: *i64, e: i64)
    raw(p[0]) = e
end
fn bump(p: *i64) -> i64
    *p = *p + 1
    return *p
end
fn setc(c: *C, e: i64)
    c.n = e
end
fn wholec(c: *C, e: i64)
    *c = C { m: e, n: e + 1 }
end
fn farc(p: *C, e: i64)
    raw(p[1]) = C { m: e, n: e }
end
fn farn(p: *C, e: i64)
    const q: *C = p + 1
    q.n = e
end
fn mvc(p: *C) -> *C
    return p + 1
end
fn keepc(p: *C, h: *HC)
    h.k = p
end
fn setz(s: *S, e: i64)
    s.z = e
end
fn sets(s: *S, e: i64)
    s.i = C { m: e, n: e }
end
fn setq(q: *Q, e: i64)
    q.c.n = e
end
fn once(f: fn() -> i64) -> i64
    return f()
end
fn peek(c: *C) -> i64
    return c.n + c.m
end
generic fn setg<T>(g: *G<T>, e: T)
    g.v = e
end
generic fn wr<T>(p: *T, e: T)
    *p = e
end
generic fn fill<T>(p: *T, e: T, n: i64)
    for i in 0 .. n
        raw(p[i]) = e
    end
end
'''
KEEP={'none':'','plain':'fn keep(p: *i64, h: *HK)\n    h.k = p\nend\n','sub':'fn keep(p: *i64, h: *HK)\n    h.k = &raw(p[0])\nend\n','der':'fn keep(p: *i64, h: *HK)\n    h.k = &(*p)\nend\n','ret':'fn at(p: *i64) -> *i64\n    return p\nend\nfn keep(p: *i64, h: *HK)\n    h.k = at(p)\nend\n','if':'fn keep(p: *i64, h: *HK)\n    const t: *i64 = p\n    if *t > 0 - 99 h.k = t end\nend\n'}
ind=lambda L:['    '+l for l in L]
class Objects:
    def __init__(s,seed): s.r=random.Random(f'cv{seed}'); r=s.r; s.keep=r.choice(['none','none','none','none','plain','ret','if','sub','der']); s.moves=r.choice(['','','struct','number','root']); s.keep='none' if s.moves in ('struct','root') else s.keep; s.k=0; s.apart=s.moves=='' and s.keep=='none' and r.random()<.7  # (one kind of move to a program: each hides what the other would show)
    def c(s,*x): return s.r.choice(x)
    LOC=['c.n','c.m','d.n','d.m','q.c.n','q.c.m','q.z','q.d.n','s.i.n','s.i.m','s.z','s.y','g.k','g.v','v.length','w.length']
    def e(s):
        r=s.r.random()
        if r<.3: return str(s.r.randint(0,6))
        if r<.5: return 'x'
        a=s.r.choice(s.LOC[:14]+s.T); return s.c(a,a,f'{a} + 1',f'{a} - 1','x + 1')
    def st(s,deep):
        r=s.r.random(); e=s.e()
        if s.moves=='struct' and s.r.random()<.2: return s.c([f'farc(&s.i, {e})'],[f'farn(&s.i, {e})'],['const lp%d: *C = &s.i'%s.nk(),f'raw(lp{s.k}[1]).m = {e}'])
        if s.moves=='number' and s.r.random()<.2: return [f'fill<i64>(&s.y, {e}, 2)']
        if s.moves=='root' and s.r.random()<.4: return [s.c(f's.z = {e}',f's.y = {e}',f'setz(s, {e})')]
        if r<.30: return [f'{s.r.choice(s.LOC[:14])} = {e}']
        if r<.36: s.k+=1; t=f't{s.k}'; L=[f'const {t}: i64 = {e}']; s.T=s.T+[t]; return L
        a=s.c('c.n','c.m','d.n','s.i.n','s.z','s.y','q.c.n','g.k')
        if r<.62:
            Z=[[f'put(&{a}, {e})'],[f'const uu{s.nk()}: i64 = bump(&{a})',f'println(uu{s.k})'],['setc('+s.c('c','d','q.c','&s.i','&v[0]')+f', {e})'],['wholec('+s.c('c','d','q.d')+f', {e})'],[f'setz(s, {e})'],[f'sets(s, {e})'],[f'setq(q, {e})'],[f'setg<i64>(g, {e})'],[f'println(peek({s.c("c","d")}))'],[f'raw(h.k[0]) = {e}'],[f'*h.k = {e}'],[f'put(h.k, {e})']]
            if s.keep!='none': Z+=[[f'keep(&{a}, h)']]*3
            Z+=[[f'raw(h.k[1]) = {e}']]*2
            if s.moves=='number': Z+=[[f'wr<i64>(&{a}, {e})'],[f'fill<i64>(&{s.c("c.m","s.z","s.i.m")}, {e}, 2)'],[f'h.k = &{a}']]
            return s.r.choice(Z)
        if r<.76: return s.c([f'q.c = {s.c("c","d","q.d","q.d" if s.apart else "&s.i")}'],[f'q.d = {s.c("c","d","q.c")}'],['*c = *d'],[f's.i = C {{ m: {e}, n: 1 }}'],[f'*s = S {{ i: C {{ m: 1, n: {e} }}, z: 5, y: 6, u: 7, t: 8 }}'],[f'v[0] = C {{ m: {e}, n: 3 }}'],[f'v[0].n = {e}'],['v.push(*c)'],[f'w.push({e})'],[f'w[0] = {e}'],['v.swap(0, 1)'],['w.clear()','w.push(1)'],['const z%d: i64 = w.pop() ?? 0'%s.nk(),f'w.push(z{s.k})'])
        if deep>1: return [f'c.m = {e}']
        T=s.T; k=s.nk()
        if r<.86: L=[s.c(f'if x > {s.r.randint(0,4)}',f'if c.n {s.c("==","!=",">","<")} {s.e()}',f'if x != 0')]+ind(s.sts(s.r.randint(1,2),deep+1)); s.T=T; L+=(['else']+ind(s.sts(1,deep+1)) if s.r.random()<.35 else []); s.T=T; return L+['end']
        if r<.92: L=[f'for it{k} in 0 .. {s.c("2","x")}']+ind(s.sts(s.r.randint(1,2),deep+1))+['end']; s.T=T; return L
        if r<.96: L=['println(once(fn() -> i64']+ind(s.sts(1,deep+1)+['return 1'])+['end))']; s.T=T; return L
        return [f'defer {s.c(f"put(&{a}, {e})",f"setc(d, {e})")}']
    def nk(s): s.k+=1; return s.k
    def sts(s,n,deep=0): return [l for _ in range(n) for l in s.st(deep)]
    def clause(s):
        a=s.r.choice(s.LOC); r=s.r.random()
        if s.moves=='root' and r<.5: return s.c('c.m == old(c.m)','c.n == old(c.n)','c.m >= old(c.m)')
        if s.moves and r<.4: return s.c('s.u == old(s.u)','s.u == old(s.u)','s.z == old(s.z)','s.y == old(s.y)')
        if r<.5: return f'{a} == old({a})'
        if r<.62: return f'{a} {s.c(">=","<=")} old({a})'
        if r<.72: return f'{a} == old({a}) + 1'
        if r<.82: return f'result == {s.c(a,f"old({a})","x")}'
        if r<.9: return f'{a} == {s.r.randint(0,6)}'
        return f'{a} {s.c("==",">=")} {s.r.choice(s.LOC)}'
    def fn(s,i):
        s.T=[]; b=s.sts(s.r.randint(1,4)); req=s.c([],[],['require x >= 0'],['require c.n == 2']); ret=s.c('1','x',s.e()); ens=s.clause()
        # A read of a place beside one from before: the same value only where nothing wrote between.
        if s.r.random()<.25: a=s.r.choice(s.LOC[:14]); b=[f'const was: i64 = {a}']+b; o=s.r.choice(s.LOC[:14]); ret=s.c(f'{a} - was',f'{a} - was',f'was - {a}',f'{a} + {o} - was',f'2 * {a} - was'); ens=s.c('result == 0','result == 0','result <= 0','result >= 0',f'result == old({a})',f'result == {a}')
        return [f'fn f{i}(c: *C, d: *C, q: *Q, s: *S, h: *HK, v: *Vec<C>, w: *Vec<i64>, g: *G<i64>, x: i64) -> i64']+req+['ensure '+ens]+ind(b+[f'return {ret}'])+['end']
    def text(s,nf=8):
        F=[l for i in range(nf) for l in s.fn(i)]
        return OBJECTS+KEEP[s.keep]+'\n'.join(F)+'''
fn main()
    const o: *Arena = ambient
    const g_: i64 = (Stdin.readLine(o, 8) ?? "0").toInt() ?? 0
    const fi: i64 = g_ / 32
    const al: i64 = g_ % 32
    mut c0 = C { m: 1, n: 2 }
    mut d0 = C { m: 3, n: 4 }
    mut s0 = S { i: C { m: 5, n: 2 }, z: 7, y: 8, u: 9, t: 10 }
    mut v0: Vec<C> = Vec.new(o, 4)
    v0.push(C { m: 9, n: 2 })
    v0.push(C { m: 11, n: 12 })
    mut w0: Vec<i64> = Vec.new(o, 4)
    w0.push(3)
    mut g0 = G<i64> { v: 13, k: 14, w: 15 }
    mut c: *C = &c0
'''+('' if s.apart else '    if al % 4 == 1 c = &s0.i end\n')+'''    if al % 4 == 2 c = &v0[0] end
'''+('    if al % 4 == 3 c = mvc(&s0.i) end\n' if s.moves=='root' else '')+'''    mut d: *C = &d0
    if al / 4 % 2 == 1 d = c end
    mut q0 = Q { c: &d0, z: 16, d: c }
    if al / 8 % 2 == 1 q0.c = c end
    mut cell: Vec<i64> = Vec.new(o, 8)
    for z in 0 .. 6
        cell.push(20 + z)
    end
    mut h0 = HK { k: cell.data }
'''+("    if al / 16 % 2 == 1 keep(&c.m, &h0) end\n    if al / 16 % 2 == 1 and al % 3 == 0 keep(&s0.z, &h0) end\n" if s.keep!='none' else '')+'''    const x: i64 = al % 3
'''+''.join(f'    if fi == {i} println(f{i}(c, d, &q0, &s0, &h0, &v0, &w0, &g0, x)) end\n' for i in range(nf))+'end\n'

class Numbers:
    def __init__(s,seed,ty): s.r=random.Random(f'ci{seed}'); s.ty=ty
    def c(s,*x): return s.r.choice(x)
    def lin(s,V):
        a=s.r.choice(V); r=s.r.random()
        if r<.35: return a
        if r<.5: return str(s.r.randint(0,4))
        if r<.7: return f'{a} {s.c("+","-")} {s.r.randint(1,3)}'
        if r<.9: return f'{a} {s.c("+","-")} {s.r.choice(V)}'
        return f'2 * {a}' if s.r.random()<.5 else f'{a} + {s.r.choice(V)} - {s.r.randint(0,2)}'
    def rel(s,V): return f'{s.lin(V)} {s.c("==","!=","<","<=",">",">=","!=")} {s.lin(V)}'
    def body(s,V,d):
        r=s.r.random()
        if d>2 or r<.30: return [f'return {s.lin(V)}']
        if r<.65: return [f'if {s.rel(V)}{s.c("",""," and "+s.rel(V)," or "+s.rel(V))}']+['    '+l for l in s.body(V,d+1)]+['end']+s.body(V,d+1)
        if r<.85: t=f't{d}{s.r.randint(0,99)}'; return [f'mut {t}: {s.ty} = {s.lin(V)}']+([f'if {s.rel(V)} {t} = {s.lin(V+[t])} end'] if s.r.random()<.7 else [])+s.body(V+[t],d+1)
        if r<.93: return [f'if not ({s.rel(V)}) return {s.lin(V)} end']+s.body(V,d+1)
        return [f'const w{d}: {s.ty} = help({s.r.choice(V)})']+s.body(V+[f'w{d}'],d+1)
    def fn(s,i):
        V=['x','y','z']; req=[s.rel(V) for _ in range(s.c(0,1,1,2,2))]; ens=f'result {s.c("==","!=","<=",">=",">","<",">=")} {s.lin(V)}'; B=s.body(V,0); E=[l.split('return ')[1].replace(' end','') for l in B if 'return ' in l]; E=[e for e in E if not re.search(r't\d|w\d',e)]
        if E and s.r.random()<.7: ens=f'result {s.c("==",">=","<=","!=",">","<")} {s.r.choice(E)}{s.c("",""," + 1"," - 1"," + 2"," - 2")}'
        return req,[f'fn f{i}(x: {s.ty}, y: {s.ty}, z: {s.ty}) -> {s.ty}']+['require '+q for q in req]+['ensure '+ens]+['    '+l for l in B]+['end']

SKIP = set()
# The clauses proven in the 24 and 12 programs that the check draws. Fewer is a rule that has lost
# proofs: no false one shows in the runs of a compiler that proves nothing.
PROVEN = 37
def numbers(seed, nf=10):
    ty=['i64','i64','i32'][seed%3]; g=Numbers(seed,ty); F=[]; M=[]
    lo,step=('0 - 3','')if ty!='f64' else ('0 - 3','')
    conv={'i64':'{}','f64':'({}.toF64() * 0.5)','i32':'{}.toI32()'}
    for i in range(nf):
        q,t=g.fn(i)
        if (seed,i) in SKIP: continue
        F+=t; cond=' and '.join(f'({x})' for x in q) or 'true'; M+=[f'    if g == {i}','        for a in 0 .. 7','            for b in 0 .. 7','                for e in 0 .. 7',f'                    const x: {ty} = cv(a)',f'                    const y: {ty} = cv(b)',f'                    const z: {ty} = cv(e)',f'                    if {cond} n = n + (if_(f{i}(x, y, z))) end','                end','            end','        end','    end']
    cv={'i64':'return n - 3','f64':'return (n - 3).toFloat() / 2.0','i32':'mut r: i32 = 0 - 3\n    for i in 0 .. n\n        r = r + 1\n    end\n    return r'}[ty]
    return ('import "std/math.blz"\n' if ty=='f64' else '')+f'fn cv(n: i64) -> {ty}\n    {cv}\nend\nfn if_(v: {ty}) -> i64\n    return 1\nend\nfn help(p: {ty}) -> {ty}\nensure result >= p\n    return p + 1\nend\n'+'\n'.join(F)+'\nfn main()\n    const g: i64 = (Stdin.readLine(ambient, 8) ?? "0").toInt() ?? 0\n    mut n: i64 = 0\n'+'\n'.join(M)+'\n    println(n)\nend\n'


# The lifetime checker's word on these programs isn't asked: they keep and move addresses on purpose.
ENV = dict(os.environ, BLITZ_HOME=REPO, BLITZ_ABLATE="L015,L018,L020,L021,L019,L004")
def sh(d, *a, **k):
    return subprocess.run(a, cwd=d, capture_output=True, text=True, errors="replace", env=ENV, timeout=120, **k)
def verdicts(d, src):
    open(d + "/p.blz", "w").write(src)
    for h in HEADERS: open(f"{d}/{h}", "w").write(HEADERS[h])
    r = sh(d, BLITZC, "verify", "p.blz")
    return r.stdout + r.stderr
def built(d):
    sh(d, BLITZC, "run", "p.blz", "p.c")
    return sh(d, "gcc", "-fwrapv", "-ffp-contract=off", "-w", "-O1", "-DBLITZ_UNCONTAINED", "-I", REPO + "/lib", "p.c", "-o", "p", "-lm", "-lpthread").returncode == 0

def case(a):
    d0, x, f, t, c = a
    imp = 'import "std/concurrency.blz"\n' if "Time.sleepMillis" in t else ""
    src = imp + d0 + "\n" + t + "\n" + x + "fn main() performs env, fs, stdio, sync, time, unsafe\n" + "".join("    " + l + "\n" for l in c.split("\n")) + "end\n"
    with tempfile.TemporaryDirectory() as d:
        # (Of a function with no `ensure`, the clause is the `require` that its call breaks.)
        clause = "ensure .* in '" + f + "'" if "ensure " in t else "require .* of '" + f + "' at "
        out = verdicts(d, src); said = re.findall(r"^(C00[12]): .*" + clause, out, re.M)
    if said and "C001" not in said: return ""
    return f"a clause that its run breaks is {'proven' if said else 'not judged'}: {out[:200] if not said else ''}\n{src}"

def drawn(a):
    kind, seed = a
    with tempfile.TemporaryDirectory() as d:
        while True:
            src = Objects(seed).text(8) if kind == "objects" else numbers(seed)
            out = verdicts(d, src); m = re.search(r"E_CONTRACT_VACUOUS.* in 'f(\d)'", out)
            if m is None or kind == "objects" or (seed, int(m[1])) in SKIP: break
            SKIP.add((seed, int(m[1])))
        n = collections.Counter()
        if m: n["vacuous"] = 1; return n, ""
        V = {int(b): a == "C001" for a, b in re.findall(r"^(C00[12]): .*ensure .* in 'f(\d)'", out, re.M)}
        if not V or not built(d): return n, f"{kind} {seed} does not compile: {out[:300]}"
        n["proven"] = sum(V.values()); bad = ""
        for i in V:
            for k in ([32 * i + j for j in (range(24) if V[i] else (0, 5, 13, 18))] if kind == "objects" else [i]):
                r = sh(d, "./p", input=str(k)); m = re.search(r"postcondition: (.*?) — f(\d)", r.stderr) if r.returncode else None
                if m and int(m[2]) == i:
                    n["broken"] += 1
                    if V[i]: bad = f"{kind} {seed}: `{m[1]}` of f{i} is proven, and input {k} breaks it\n{src}"
    return n, bad

if __name__ == "__main__":
    BLITZC = os.path.abspath(sys.argv[1]); no, nn = [int(x) for x in sys.argv[2:4]] if len(sys.argv) > 3 else (24, 12)
    cases = [(d, x, f, t, c) for d, x, rows in CASES for f, t, c in rows]; total = collections.Counter(); bad = []
    with ThreadPoolExecutor(2) as x:
        bad += [b for b in x.map(case, cases) if b]
        for n, b in x.map(drawn, [("objects", s) for s in range(no)] + [("numbers", s) for s in range(nn)]):
            total += n
            if b: bad.append(b)
    if bad: print("\n".join("FAIL: " + b for b in bad)); print(f"{len(bad)} failed"); sys.exit(1)
    if total["broken"] < 4 * no: sys.exit(f"FAIL: {dict(total)}: too few stops to say anything")
    if (no, nn) == (24, 12) and total["proven"] < PROVEN: sys.exit(f"FAIL: {total['proven']} clauses proven, and there were {PROVEN}")
    print(f"OK: {len(cases)} clauses that a run breaks are not proven; {no} + {nn} drawn programs: {total['proven']} proven clauses that no run breaks, {total['broken']} stops at others")
