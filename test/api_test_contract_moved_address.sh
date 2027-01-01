#!/usr/bin/env bash
# What a pointer reaches that was moved in the object it was taken in (#1921), and what
# C reaches that kept one (#1920): src/cv_alias.blz, "A POINTER INTO AN OBJECT" and
# "C WRITES WHAT IT KEPT".
#
#   - an address of a field that is indexed, moved, kept or handed on may land on any
#     field of that object, of any type; one that is only read and written through
#     reaches the field alone;
#   - a call that may run a C function whose binding does not say `@writes(none)` writes
#     what the program's C may have kept or handed out, whatever way leads to it.
#
# An `X` row is a clause that its run breaks, so it must be a runtime check, and the run
# must stop at it. A `T` row is its neighbour that nothing breaks, and stays proven. An
# `L` row is one that costs a proof, or that another rule refuses: it must not be proven.
#
# Needs the api_test shape: the subject is the verifier's verdict.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:?usage: api_test_contract_moved_address.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
unset BLITZ_VERIFY_STRICT
BLITZ_HOME="$REPO" python3 - "$BLITZC" "$REPO" "$TMP" <<'PY'
import os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
BLITZC, REPO, TMP = sys.argv[1:4]
KEPT_H = r"""#include <stdint.h>
#include <stdlib.h>
static int64_t* kept; static int64_t given[2]={1,1};
static inline void kept_take(void* p) { kept = (int64_t*)p; }
static inline void kept_read(void* p) { (void)p; }
static inline void kept_write(void) { if (kept) kept[0] = 99; given[0] = 99; }
static inline int64_t kept_num(int64_t x) { if (kept) kept[0] = 99; return x; }
static inline void kept_other(void* o) { ((int64_t*)o)[0] = 5; if (kept) kept[0] = 99; }
static inline void kept_far(void* h) { (*(int64_t**)h)[1] = 99; }
static inline void* kept_box(void) { return given; }
static inline int64_t kept_pure(int64_t x) { return x + 1; }
"""
DECL="struct C\n    m: i64\n    n: i64\nend\nstruct S\n    i: C\n    z: i64\n    y: i64\nend\nstruct M\n    m: i64\n    u: u64\n    f: i32\n    g: i32\nend\nstruct H\n    p: *C\nend\n"
def moved(sig,ens,body,call,more="",setup=""): return DECL+more+f"fn f({sig}) -> i64\nensure {ens}\n{body}    return 1\nend\nfn main()\n    mut s = S {{ i: C {{ m: 1, n: 2 }}, z: 3, y: 4 }}\n    mut m = M {{ m: 1, u: 2, f: 3, g: 4 }}\n    mut h = H {{ p: null }}\n{setup}    println(f({call}))\nend\n"
MOVED={
"X 1921 whole":moved("s: *S, p: *C","s.z == old(s.z)","    raw(p[1]) = C { m: 5, n: 6 }\n","&s, &s.i"),
"X 1921 member":moved("s: *S, p: *C","s.y == old(s.y)","    raw(p[1]).n = 6\n","&s, &s.i"),
"X 1921 kept":moved("s: *S, h: *H","s.z == old(s.z)","    raw(h.p[1]).m = 6\n","&s, &h",more="fn keep(p: *C, h: *H)\n    h.p = p\nend\n",setup="    keep(&s.i, &h)\n"),
"X 1921 plus":moved("s: *S, p: *C","s.z == old(s.z)","    const q: *C = p + 1\n    q.m = 6\n","&s, &s.i"),
"X 1921 local":moved("s: *S","s.z == old(s.z)","    const p: *C = &s.i\n    raw(p[1]).m = 9\n","&s"),
"X 1921 callee":moved("s: *S","s.z == old(s.z)","    far(&s.i)\n","&s",more="fn far(p: *C)\n    raw(p[1]).m = 9\nend\n"),
"X i64 on u64":moved("m: *M, p: *i64","m.u == old(m.u)","    raw(p[1]) = 9\n","&m, &m.m"),
"X i64 on i32":moved("m: *M, p: *i64","m.f == old(m.f)","    raw(p[2]) = 9\n","&m, &m.m"),
"T struct stays":moved("s: *S, t: *S","s.z == old(s.z)","    set(&t.i, 4)\n","&s, &s",more="fn set(p: *C, x: i64)\n    p.m = x\nend\n"),
"T struct method":moved("s: *S, t: *S","s.z == old(s.z)","    t.i.set(4)\n","&s, &s",more="fn C_set(p: *C, x: i64)\n    p.m = x\nend\n"),
"T struct whole":moved("s: *S, t: *S","s.z == old(s.z)","    set(&t.i)\n","&s, &s",more="fn set(p: *C)\n    raw(p[0]) = C { m: 1, n: 2 }\nend\n"),
"T kept and never moved":moved("s: *S, h: *H","s.z == old(s.z)","    h.p.m = 4\n","&s, &h",more="fn keep(p: *C, h: *H)\n    h.p = p\nend\n",setup="    keep(&s.i, &h)\n"),
"X stepped in another function":moved("s: *S, h: *H","s.z == old(s.z)","    late(h)\n","&s, &h",more="fn keep(p: *C, h: *H)\n    h.p = p\nend\nfn late(h: *H)\n    const n: i64 = 1\n    h.p = h.p + n\n    h.p.m = 9\nend\n",setup="    keep(&s.i, &h)\n"),
"X stepped by a template":moved("s: *S, h: *H","s.z == old(s.z)","    set<C>(h.p, C { m: 9, n: 9 })\n","&s, &h",more="fn keep(p: *C, h: *H)\n    h.p = p\nend\ngeneric fn set<T>(p: *T, v: T)\n    raw(p[1]) = v\nend\n",setup="    keep(&s.i, &h)\n"),
"X stepped in a closure":moved("s: *S, h: *H","s.z == old(s.z)","    app(fn() raw(h.p[1]).m = 9 end)\n","&s, &h",more="fn keep(p: *C, h: *H)\n    h.p = p\nend\nfn app(g: fn())\n    g()\nend\n",setup="    keep(&s.i, &h)\n"),
"T by its own name":moved("p: *C","p.n == old(p.n)","    p.m = 4\n","&s.i",more="fn far(p: *C)\n    raw(p[1]).m = 9\nend\n",setup="    far(&s.i)\n"),
"X beside the name":moved("s: *S, p: *C","s.z == old(s.z)","    p.m = 9\n","&s, &raw((&s.i)[1])"),
"X the name in a closure":moved("s: *S, p: *S","s.z == old(s.z)","    app(&p.i, fn(s: *C) s.m = 9 end)\n","&s, &s",more="fn app(p: *C, g: fn(*C))\n    g(p + 1)\nend\n"),
"X the name shadowed":moved("s: *S","s.z == old(s.z)","    const p: *C = &s.i\n    if s.y > 0\n        const s: *C = p + 1\n        s.m = 9\n    end\n","&s"),
"X the name bound anew":moved("q: *C, s: *S","s.z == old(s.z)","    mut p: *C = q\n    p = p + 1\n    p.m = 9\n","&s.i, &s"),
"X a part of what moved":moved("s: *W2, p: *S2","s.b == old(s.b)","    raw(p[1]).c.n = 9\n","&w, &w.s",more="struct S2\n    c: C\n    z: i64\nend\nstruct W2\n    s: S2\n    a: i64\n    b: i64\n    d: i64\nend\n",setup="    mut w = W2 { s: S2 { c: C { m: 1, n: 2 }, z: 3 }, a: 4, b: 5, d: 6 }\n"),
"X a part by a name":moved("s: *W2, p: *S2","s.b == old(s.b)","    const q: *S2 = p + 1\n    q.c.n = 9\n","&w, &w.s",more="struct S2\n    c: C\n    z: i64\nend\nstruct W2\n    s: S2\n    a: i64\n    b: i64\n    d: i64\nend\n",setup="    mut w = W2 { s: S2 { c: C { m: 1, n: 2 }, z: 3 }, a: 4, b: 5, d: 6 }\n"),
"X a part's address":moved("s: *W2, p: *S2","s.b == old(s.b)","    set(&raw(p[1]).c)\n","&w, &w.s",more="struct S2\n    c: C\n    z: i64\nend\nstruct W2\n    s: S2\n    a: i64\n    b: i64\n    d: i64\nend\nfn set(c: *C)\n    c.n = 9\nend\n",setup="    mut w = W2 { s: S2 { c: C { m: 1, n: 2 }, z: 3 }, a: 4, b: 5, d: 6 }\n"),
"X a part's method":moved("s: *W2, p: *S2","s.b == old(s.b)","    raw(p[1]).c.set()\n","&w, &w.s",more="struct S2\n    c: C\n    z: i64\nend\nstruct W2\n    s: S2\n    a: i64\n    b: i64\n    d: i64\nend\nfn C_set(c: *C)\n    c.n = 9\nend\n",setup="    mut w = W2 { s: S2 { c: C { m: 1, n: 2 }, z: 3 }, a: 4, b: 5, d: 6 }\n"),
"X the clause's root moved":moved("w: *W, q: *C","q.m == old(q.m)","    w.k1 = 9\n","&w, mv(&w.p)",more="struct W\n    k0: i64\n    p: C\n    k1: i64\n    k2: i64\nend\nfn mv(p: *C) -> *C\n    return p + 1\nend\nfn poke(p: *i64)\n    raw(p[0]) = 9\nend\nstruct Q\n    z: i64\nend\n",setup="    mut w = W { k0: 1, p: C { m: 2, n: 3 }, k1: 4, k2: 5 }\n    mut o = Q { z: 1 }\n    println(o.z)\n"),
"X it, written by a callee":moved("w: *W, q: *C","q.m == old(q.m)","    poke(&w.k1)\n","&w, mv(&w.p)",more="struct W\n    k0: i64\n    p: C\n    k1: i64\n    k2: i64\nend\nfn mv(p: *C) -> *C\n    return p + 1\nend\nfn poke(p: *i64)\n    raw(p[0]) = 9\nend\nstruct Q\n    z: i64\nend\n",setup="    mut w = W { k0: 1, p: C { m: 2, n: 3 }, k1: 4, k2: 5 }\n    mut o = Q { z: 1 }\n    println(o.z)\n"),
"X it, by another name":moved("w: *W, q: *C","q.m == old(q.m)","    const x: *W = w\n    x.k1 = 9\n","&w, mv(&w.p)",more="struct W\n    k0: i64\n    p: C\n    k1: i64\n    k2: i64\nend\nfn mv(p: *C) -> *C\n    return p + 1\nend\nfn poke(p: *i64)\n    raw(p[0]) = 9\nend\nstruct Q\n    z: i64\nend\n",setup="    mut w = W { k0: 1, p: C { m: 2, n: 3 }, k1: 4, k2: 5 }\n    mut o = Q { z: 1 }\n    println(o.z)\n"),
"X it, bound before the write":moved("w: *W, q: *C","q.m == 5","    q.m = 5\n    if w.k0 == 1 w.k1 = 9 end\n","&w, mv(&w.p)",more="struct W\n    k0: i64\n    p: C\n    k1: i64\n    k2: i64\nend\nfn mv(p: *C) -> *C\n    return p + 1\nend\nfn poke(p: *i64)\n    raw(p[0]) = 9\nend\nstruct Q\n    z: i64\nend\n",setup="    mut w = W { k0: 1, p: C { m: 2, n: 3 }, k1: 4, k2: 5 }\n    mut o = Q { z: 1 }\n    println(o.z)\n"),
"X it, known by a branch":moved("w: *W, q: *C","q.m > 0","    if q.m <= 0 return 1 end\n    w.k1 = 0 - 9\n","&w, mv(&w.p)",more="struct W\n    k0: i64\n    p: C\n    k1: i64\n    k2: i64\nend\nfn mv(p: *C) -> *C\n    return p + 1\nend\nfn poke(p: *i64)\n    raw(p[0]) = 9\nend\nstruct Q\n    z: i64\nend\n",setup="    mut w = W { k0: 1, p: C { m: 2, n: 3 }, k1: 4, k2: 5 }\n    mut o = Q { z: 1 }\n    println(o.z)\n"),
"X its root in a struct":moved("w: *W, h: *H","h.p.m == old(h.p.m)","    w.k1 = 9\n","&w, &h",more="struct W\n    k0: i64\n    p: C\n    k1: i64\n    k2: i64\nend\nfn mv(p: *C) -> *C\n    return p + 1\nend\nfn poke(p: *i64)\n    raw(p[0]) = 9\nend\nstruct Q\n    z: i64\nend\n",setup="    mut w = W { k0: 1, p: C { m: 2, n: 3 }, k1: 4, k2: 5 }\n    mut o = Q { z: 1 }\n    println(o.z)\n    h.p = mv(&w.p)\n"),
"T two fields of one moved root":moved("w: *W, q: *C","q.m == old(q.m)","    q.n = 9\n","&w, mv(&w.p)",more="struct W\n    k0: i64\n    p: C\n    k1: i64\n    k2: i64\nend\nfn mv(p: *C) -> *C\n    return p + 1\nend\nfn poke(p: *i64)\n    raw(p[0]) = 9\nend\nstruct Q\n    z: i64\nend\n",setup="    mut w = W { k0: 1, p: C { m: 2, n: 3 }, k1: 4, k2: 5 }\n    mut o = Q { z: 1 }\n    println(o.z)\n"),
"T moved in another object":moved("q: *C, o: *Q","q.m == old(q.m)","    o.z = 9\n","mv(&w.p), &o",more="struct W\n    k0: i64\n    p: C\n    k1: i64\n    k2: i64\nend\nfn mv(p: *C) -> *C\n    return p + 1\nend\nfn poke(p: *i64)\n    raw(p[0]) = 9\nend\nstruct Q\n    z: i64\nend\n",setup="    mut w = W { k0: 1, p: C { m: 2, n: 3 }, k1: 4, k2: 5 }\n    mut o = Q { z: 1 }\n    println(o.z)\n"),
"T a template that steps another type":moved("s: *S, h: *H","s.z == old(s.z)","    h.p.m = 4\n","&s, &h",more="fn keep(p: *C, h: *H)\n    h.p = p\nend\ngeneric fn next<T>(p: *T, e: T)\n    raw(p[1]) = e\nend\n",setup="    keep(&s.i, &h)\n    mut b: Vec<i64> = Vec.filled(ambient, 3, 1)\n    next<i64>(&b[0], 2)\n"),
"X a template made for it":moved("s: *S, h: *H","s.z == old(s.z)","    next<C>(h.p, C { m: 9, n: 9 })\n","&s, &h",more="fn keep(p: *C, h: *H)\n    h.p = p\nend\ngeneric fn next<T>(p: *T, e: T)\n    raw(p[1]) = e\nend\n",setup="    keep(&s.i, &h)\n"),
"X one made for it by another":moved("s: *S, h: *H","s.z == old(s.z)","    over<C>(h.p, C { m: 9, n: 9 })\n","&s, &h",more="fn keep(p: *C, h: *H)\n    h.p = p\nend\ngeneric fn next<T>(p: *T, e: T)\n    raw(p[1]) = e\nend\ngeneric fn over<U>(q: *U, e: U)\n    next<U>(q, e)\nend\n",setup="    keep(&s.i, &h)\n"),
"T a generic struct of a number":moved("q: *C, g: *G<i64>","q.m == old(q.m)","    g.v = 9\n","mv(&s.i), &g",more="generic struct G<T>\n    v: T\n    k: i64\n    j: i64\nend\nfn mv(p: *C) -> *C\n    return p + 1\nend\n",setup="    mut g: G<i64> = G<i64> { v: 1, k: 2, j: 3 }\n"),
"X one that holds what moved":moved("q: *C, g: *G<C>","q.m == old(q.m)","    g.k = 9\n","mv(&g.v), &g",more="generic struct G<T>\n    v: T\n    k: i64\n    j: i64\nend\nfn mv(p: *C) -> *C\n    return p + 1\nend\n",setup="    mut g: G<C> = G<C> { v: C { m: 1, n: 2 }, k: 3, j: 4 }\n"),
"X one that a template makes":moved("q: *C, g: *G<C>","q.m == old(q.m)","    g.k = 9\n","mv(&g.v), &g",more="generic struct G<T>\n    v: T\n    k: i64\n    j: i64\nend\nfn mv(p: *C) -> *C\n    return p + 1\nend\ngeneric fn made<U>(x: U) -> G<U>\n    return G<U> { v: x, k: 3, j: 4 }\nend\n",setup="    mut g = made<C>(C { m: 1, n: 2 })\n"),
"L a task that was handed what moved":moved("s: *S","s.z == old(s.z)","    Time.sleepMillis(1)\n","&s",more="fn wk(p: *C)\n    raw(p[1]).m = 9\nend\n",setup="    mut a = Arena.new(4096)\n    defer a.destroy()\n    spawn(&a) wk(&s.i)\n").replace("struct C\n",'import "std/concurrency.blz"\nstruct C\n',1).replace("fn main()","fn main() performs sync, time").replace("-> i64\nensure","-> i64 performs time\nensure"),
"T local bound anew":moved("s: *S, t: *S","s.z == old(s.z)","    mut c = C { m: 1, n: 2 }\n    mut p: *C = &c\n    if t.y > 0 p = &t.i end\n    p.m = 4\n","&s, &s"),
"X local copied":moved("s: *S","s.z == old(s.z)","    const p: *C = &s.i\n    const q: *C = p\n    raw(q[1]).m = 9\n","&s"),
"X local in a closure":moved("s: *S","s.z == old(s.z)","    const p: *C = &s.i\n    app(fn() raw(p[1]).m = 9 end)\n","&s",more="fn app(g: fn())\n    g()\nend\n"),
"X local handed on":moved("s: *S","s.z == old(s.z)","    const p: *C = &s.i\n    far(p)\n","&s",more="fn far(p: *C)\n    raw(p[1]).m = 9\nend\n"),
"X local moved itself":moved("s: *S","s.z == old(s.z)","    mut p: *C = &s.i\n    p = p + 1\n    p.m = 9\n","&s"),
"T struct local":moved("s: *S, t: *S","s.z == old(s.z)","    const p: *C = &t.i\n    p.m = 4\n","&s, &s"),
"T struct deeper":moved("s: *S, t: *S","s.z == old(s.z)","    one(&t.i)\n","&s, &s",more="fn two(p: *C, k: i64)\n    p.m = k\n    if k > 0 one(p) end\nend\nfn one(p: *C)\n    two(p, 0)\nend\n"),
"X method keeps":moved("s: *S, h: *H","s.z == old(s.z)","    raw(h.p[1]).m = 6\n","&s, &h",more="fn C_keep(p: *C, h: *H)\n    h.p = p\nend\n",setup="    s.i.keep(&h)\n"),
"X method far":moved("s: *S, t: *S","s.y == old(s.y)","    t.i.far()\n","&s, &s",more="fn C_far(p: *C)\n    raw(p[1]).n = 9\nend\n"),
"X (*p) receiver":moved("s: *S, h: *H","s.z == old(s.z)","    raw(h.p[1]).m = 6\n","&s, &h",more="fn C_keep(p: *C, h: *H)\n    h.p = p\nend\nfn pass(p: *C, h: *H)\n    (*p).keep(h)\nend\n",setup="    pass(&s.i, &h)\n"),
"X inner of moved":moved("s: *S, p: *C","s.z == old(s.z)","    set(&raw(p[1]).m)\n","&s, &s.i",more="fn set(q: *i64)\n    raw(q[0]) = 9\nend\n"),
"X out of the inner":moved("s: *S","s.z == old(s.z)","    s.i.top()\n","&s",more="fn far(q: *i64)\n    raw(q[2]) = 9\nend\nfn C_top(p: *C)\n    far(&p.m)\nend\n"),
"L text":moved("t: *TT","t.z == old(t.z)","    far(&t.s)\n","&tt",more="struct TT\n    s: string\n    z: i64\n    y: i64\nend\nfn far(p: *string)\n    raw(p[1]) = \"abc\"\nend\n",setup="    mut tt = TT { s: \"q\", z: 3, y: 4 }\n"),
"L author Show keeps":moved("s: *SH, h: *HD","s.z == old(s.z)","    raw(h.p[1]).m = 6\n","&sh, &h2",more="struct HD\n    p: *D\nend\nstruct D\n    m: i64\n    to: *HD\nend\n@derive(Show)\nstruct SH\n    d: D\n    z: i64\n    y: i64\nend\nfn D_toString(self: *D, arena: *Arena) -> string\n    self.to.p = self\n    return \"d\"\nend\n",setup="    mut h2 = HD { p: null }\n    mut sh = SH { d: D { m: 1, to: &h2 }, z: 3, y: 4 }\n    println(f\"{sh}\")\n"),
"X mutual":moved("s: *S","s.z == old(s.z)","    one(&s.i, 1)\n","&s",more="fn two(p: *C, k: i64)\n    if k > 0 one(p, 0) else raw(p[1]).m = 9 end\nend\nfn one(p: *C, k: i64)\n    two(p, k)\nend\n"),
"X generic":moved("s: *S","s.z == old(s.z)","    far<C>(&s.i, C { m: 9, n: 9 })\n","&s",more="generic fn far<T>(p: *T, v: T)\n    raw(p[1]) = v\nend\n"),
"X generic owner":moved("b: *Bx<C>","b.z == old(b.z)","    far(&b.v)\n","&bx",more="generic struct Bx<T>\n    v: T\n    z: i64\n    y: i64\nend\nfn far(p: *C)\n    raw(p[1]).m = 9\nend\n",setup="    mut bx: Bx<C> = Bx<C> { v: C { m: 1, n: 2 }, z: 3, y: 4 }\n"),
"X closure":moved("s: *S, t: *S","s.z == old(s.z)","    app(fn() far(&t.i) end)\n","&s, &s",more="fn far(p: *C)\n    raw(p[1]).m = 9\nend\nfn app(g: fn())\n    g()\nend\n"),
"T scalar out":moved("s: *S, t: *S","s.z == old(s.z)","    set(&t.y)\n","&s, &s",more="fn set(q: *i64)\n    raw(q[0]) = 9\nend\n"),
"T copy of the cell":moved("s: *S, t: *S","s.z == old(s.z)","    get(&t.i)\n","&s, &s",more="fn take(c: C) -> i64\n    return c.m\nend\nfn get(p: *C)\n    const c: C = raw(p[0])\n    println(c.m + take(raw(p[0])))\nend\n"),
"T other object":moved("s: *Q, u: *S","s.z == old(s.z)","    far(&u.i)\n","&q, &s",more="struct Q\n    z: u64\nend\nfn far(p: *C)\n    raw(p[1]).m = 9\nend\n",setup="    mut q = Q { z: 1 }\n"),
}

X=lambda marks,sig:f'@extern(header: "kept.h", symbol: "{sig.split("(")[0]}")\n{marks}fn {sig} performs unsafe\nend\n'
TAKE=X("@writes(p) @keeps(p)\n","kept_take(p: *C)"); W=X("","kept_write()"); WN=X("@frees(none)\n","kept_write()")
def held(body,ens="c.n == old(c.n)",ext=TAKE+W,more="",pre="    kept_take(&c)\n",sig="c: *C",call="&c",eff="performs stdio, unsafe"): return "@derive(Hash, Equal)\nstruct C\n    n: i64\nend\nstruct O\n    o: i64\nend\n"+ext+more+f"fn f({sig}) -> i64 {eff}\nensure {ens}\n{body}    return 1\nend\nfn main() performs stdio, unsafe\n    mut c = C {{ n: 1 }}\n    mut o = O {{ o: 1 }}\n{pre}    println(f({call}))\n    println(o.o)\nend\n"
HELD={
"X no operand":held("    kept_write()\n"),
"X number":held("    println(kept_num(3))\n",ext=TAKE+X("","kept_num(x: i64) -> i64")),
"X other operand":held("    kept_other(o)\n",ext=TAKE+X("@writes(o) @keeps(none)\n","kept_other(o: *O)"),sig="c: *C, o: *O",call="&c, &o"),
"X through one":held("    deep()\n",more="fn deep()\n    kept_write()\nend\n"),
"X through two":held("    deeper()\n",more="fn deep()\n    kept_write()\nend\nfn deeper()\n    deep()\nend\n"),
"X closure":held("    app(fn()\n        kept_write()\n        println(1)\n    end)\n",more="fn app(g: fn())\n    g()\nend\n"),
"X defer":held("    defer kept_write()\n"),
"X in an if":held("    if c.n > 0 kept_write() end\n"),
"X in the return":held("    println(kept_num(4))\n",ext=TAKE+X("","kept_num(x: i64) -> i64")),
"X show":held('    println(f"{o}")\n',more="fn O_toString(o: *O, arena: *Arena) -> string\n    kept_write()\n    return \"o\"\nend\n",sig="c: *C, o: O",call="&c, o",eff="performs stdio, unsafe, allocs"),
"X derived show":held('    println(f"{q}")\n',more="fn O_toString(o: *O, arena: *Arena) -> string\n    kept_write()\n    return \"o\"\nend\n@derive(Show)\nstruct Q\n    o: O\nend\n",sig="c: *C, q: Q",call="&c, Q { o: o }",eff="performs stdio, unsafe, allocs"),
"X key hash":held("    println(m.has(K { k: 1 }))\n",more="struct K\n    k: i64\nend\nfn K_hash(self: *K) -> u64\n    kept_write()\n    return 1\nend\nfn K_equal(self: *K, b: *K) -> bool\n    return self.k == b.k\nend\n",sig="c: *C, m: *HashMap<K, i64>",call="&c, &m",pre="    kept_take(&c)\n    mut m: HashMap<K, i64> = HashMap.new(ambient, 4)\n"),
"X invariant":held("    const v: V = V { k: 1 }\n    println(v.k)\n",more="struct V\n    k: i64\n    invariant kept_num(k) > 0\nend\n",ext=TAKE+X("","kept_num(x: i64) -> i64")),
"L C steps what a struct holds":held("    kept_far(h)\n",ext=X("@writes(h) @keeps(none)\n","kept_far(h: *HP)"),more="struct S\n    i: C\n    z: i64\nend\nstruct HP\n    p: *C\nend\nfn put(p: *C, h: *HP)\n    h.p = p\nend\n",ens="s.z == old(s.z)",sig="s: *S, h: *HP",call="&s, &h",pre="    mut s = S { i: C { n: 1 }, z: 2 }\n    mut h = HP { p: null }\n    put(&s.i, &h)\n"),
"X invariant write":held("    o2.k = 5\n",more="struct V\n    k: i64\n    invariant kept_num(k) > 0\nend\n",ext=TAKE+X("","kept_num(x: i64) -> i64"),sig="c: *C, o2: *V",call="&c, &v",pre="    mut v = V { k: 1 }\n    kept_take(&c)\n"),
"X method":held("    o.poke()\n",more="fn O_poke(o: *O)\n    kept_write()\nend\n",sig="c: *C, o: *O",call="&c, &o"),
"X template":held("    poke<i64>(1)\n",more="generic fn poke<T>(x: T)\n    kept_write()\nend\n"),
"X handed out":held("    kept_write()\n",ext=X("@writes(none) @from(none)\n","kept_box() -> *C")+WN,pre="    const g: *C = kept_box()\n",call="g"),
"X requires":held("    kept_write()\n",ens="result == c.n").replace("ensure result","require c.n == 1\nensure result"),
"X kept inside":held("    kept_write()\n",ext=X("@writes(p) @keeps(p)\n","kept_take(p: *C)")+W,more="struct S\n    i: C\n    z: i64\nend\n",ens="s.i.n == old(s.i.n)",sig="s: *S",call="&s",pre="    mut s = S { i: C { n: 1 }, z: 2 }\n    kept_take(&s.i)\n"),
"T writes none":held("    println(kept_pure(3))\n",ext=TAKE+X("@writes(none)\n","kept_pure(x: i64) -> i64")),
"T keeps none":held("    kept_write()\n",ext=X("@writes(none) @keeps(none)\n","kept_read(p: *C)")+W,pre="    kept_read(&c)\n"),
"T no C":held("    println(o.o)\n",sig="c: *C, o: *O",call="&c, &o"),
"T other type kept":held("    kept_write()\n",ext=X("@writes(p) @keeps(p)\n","kept_take(p: *O)")+W,pre="    kept_take(&o)\n",more="").replace("struct C\n    n: i64\nend","struct C\n    n: u64\nend"),
"T own frame":held("    kept_write()\n",ens="result == 1"),
}

def ask(row):
    name, src = row
    d = os.path.join(TMP, re.sub(r"\W", "_", name)); os.makedirs(d)
    open(d + "/kept.h", "w").write(KEPT_H); open(d + "/p.blz", "w").write(src)
    sh = lambda *a: subprocess.run(a, cwd=d, capture_output=True, text=True, errors="replace")
    v = sh(BLITZC, "verify", "p.blz"); out = v.stdout + v.stderr
    said = re.search(r"^(C00[12]): .*ensure .* in 'f'", out, re.M)
    said = said[1] if said else ""
    if name[0] == "L":
        return "" if said != "C001" and (said or "L021" in out) else f"{name}: must not be proven, and be told: {out[:300]}"
    if said != ("C001" if name[0] == "T" else "C002"):
        return f"{name}: {said or 'no verdict'}: {out[:300]}"
    sh(BLITZC, "run", "p.blz", "p.c")
    if sh("gcc", "-fwrapv", "-I", REPO + "/lib", "-I", ".", "p.c", "-o", "p", "-lm", "-w").returncode:
        return f"{name}: does not build"
    r = sh("./p")
    if name[0] == "X" and "postcondition: " not in r.stderr or name[0] == "T" and r.returncode:
        return f"{name}: the run {'keeps' if name[0] == 'X' else 'breaks'} the clause: {(r.stdout + r.stderr)[:200]}"
    return ""
rows = [("%s (moved)" % k, s) for k, s in MOVED.items()] + [("%s (C)" % k, s) for k, s in HELD.items()]
with ThreadPoolExecutor(2) as x:
    bad = [b for b in x.map(ask, rows) if b]
if bad:
    print("\n".join("FAIL: " + b for b in bad)); sys.exit(1)
print(f"OK: {sum(k[0] == 'X' for k, _ in rows)} clauses that a moved or a kept pointer breaks are runtime checks, {sum(k[0] == 'T' for k, _ in rows)} beside them stay proven")
PY
