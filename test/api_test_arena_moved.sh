#!/usr/bin/env bash
# A binding an arena was moved out of is a dead handle in a checked build
# (lib/preamble.h, "A moved arena"). The grid: one row per position a value that
# holds an `Arena` is handed on from, and per shape that holds one — each a
# program that then uses the binding it left, with the lifetime family ablated
# (L004, L015 and L020 refuse most of them; this is the runtime's half). A `u` row
# must stop (status 1) naming the move's line, which its program marks `// move`.
# An `s` row takes nothing from the binding it reads after, and must print the
# same in the checked and the release build, with no stop. An arm's binding is the
# payload in its place, so what KEEP allocates through it is there after USE has
# allocated through the scrutinee: the row prints 77.
# test/test_moved_arena_stops.blz holds the programs the compiler accepts.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
export LC_ALL=C
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_arena_moved.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -8 <<< "$2"; FAILS=$((FAILS + 1)); }
ABLATE="L015,L018,L021,L001,L004,L019,L020"

# <u|s> <position> | statements of main (`;` between). USE(p) allocates through
# the place p and prints; `a` and `b` are arenas made first.
ROWS='u declaration|mut c: Arena = a // move;USE(a)
u declaration with no type|mut c = a // move;USE(a)
u assignment|b.destroy();b = a // move;USE(a)
u argument|println(eat(a)) // move;USE(a)
u receiver|println(a.eaten()) // move;USE(a)
u pipe|println(a |> eat()) // move;USE(a)
u task argument|spawn(&b) gone(a) // move;USE(a)
u closure|println(run(fn(j: i64) -> i64;    return eat(a) // move;end));USE(a)
u generic|mut c: Arena = same<Arena>(a) // move;USE(a)
u element|mut v: Vec<Arena> = Vec.new(&b, 2);v.push(a) // move;USE(a)
u literal field|mut h: H = H { a: a, n: 1 } // move;USE(a)
u payload|mut s: S = S.Full(a) // move;USE(a)
u destroy|mut c: Arena = a // move;a.destroy()
u reset|mut c: Arena = a // move;a.reset()
u moved twice|mut c: Arena = a // move;mut d: Arena = a;d.destroy()
u struct|mut h: H = H { a: a, n: 1 };mut k: H = h // move;USE(h.a)
u struct with no type|mut h: H = H { a: a, n: 1 };mut k = h // move;USE(h.a)
u struct in a struct|mut g: G = G { h: H { a: a, n: 1 }, b: b };mut k: G = g // move;USE(g.h.a)
u second arena of a struct|mut g: G = G { h: H { a: a, n: 1 }, b: b };mut k: G = g // move;USE(g.b)
u resource|mut r: R = R { a: a };mut k: R = r // move;USE(r.a)
u union|mut s: S = S.Full(a);mut k: S = s // move;match s;case S.Full(p) => println(use_(&p));case S.Empty(_) => println(0);end
u union in a struct|mut w: W = W { s: S.Full(a) };mut k: W = w // move;match w.s;case S.Full(p) => println(use_(&p));case S.Empty(_) => println(0);end
u spread|mut h: H = H { a: a, n: 1 };mut k: H = H { ...h, n: 2 } // move;USE(h.a)
u last spread|mut h: H = H { a: a, n: 1 };mut k: H = H { a: b, n: 2 };mut m: H = H { ...h, ...k } // move;USE(k.a)
u field|mut h: H = H { a: a, n: 1 };mut c: Arena = h.a // move;USE(h.a)
u field with no type|mut h: H = H { a: a, n: 1 };mut c = h.a // move;USE(h.a)
u field that is a struct|mut g: G = G { h: H { a: a, n: 1 }, b: b };mut k: H = g.h // move;USE(g.h.a)
u field as an argument|mut h: H = H { a: a, n: 1 };println(eat(h.a)) // move;USE(h.a)
u field through a pointer|mut h: H = H { a: a, n: 1 };const p: *H = &h;mut c: Arena = p.a // move;USE(h.a)
u what a pointer points to|const p: *Arena = &a;mut c: Arena = *p // move;USE(a)
u element read|mut v: Vec<Arena> = Vec.new(&b, 2);v.push(a);mut c: Arena = v[0] // move;USE(v[0])
u element that is a struct|mut v: Vec<H> = Vec.new(&b, 2);v.push(H { a: a, n: 1 });mut k = v[0] // move;USE(v[0].a)
u value of a Result|mut r: Result<Arena> = Ok(a);mut c: Arena = r.value // move;USE(r.value)
u value of a Result with no type|mut r: Result<H> = Ok(H { a: a, n: 1 });mut k = r.value // move;USE(r.value.a)
u whole Result|mut r: Result<Arena> = Ok(a);mut q: Result<Arena> = r // move;println(q.ok);USE(r.value)
u Result unwrapped|mut r: Result<Arena> = Ok(a);mut c = r? // move;USE(r.value)
u Result defaulted|mut r: Result<Arena> = Ok(a);mut c = r ?? b // move;USE(r.value)
s arm that allocates|mut s: S = S.Full(a);match s;case S.Full(p) => KEEP(p);case S.Empty(_) => println(0);end;match s;case S.Full(q) => USE(q);case S.Empty(_) => println(0);end;println(KEPT)
s arm of a union in a field|mut w: W = W { s: S.Full(a) };match w.s;case S.Full(p) => KEEP(p);case S.Empty(_) => println(0);end;match w.s;case S.Full(q) => USE(q);case S.Empty(_) => println(0);end;println(KEPT)
s arm of an element|mut v: Vec<S> = Vec.new(&b, 2);v.push(S.Full(a));match v[0];case S.Full(p) => println(p.peak() >= 0);case S.Empty(_) => println(0);end;match v[0];case S.Full(q) => USE(q);case S.Empty(_) => println(0);end
s arm of a Result|mut r: Result<Arena> = Ok(a);match r;case Ok(p) => KEEP(p);case Error(e) => println(e);end;USE(r.value);println(KEPT)
s guarded arm|mut s: S = S.Full(a);match s;case S.Full(p) if grab(&p) => println(1);case _ => println(0);end;match s;case S.Full(q) => USE(q);case S.Empty(_) => println(0);end
s arm of two variants|mut t: T2 = T2.R(a);match t;case T2.L(p) | T2.R(p) => KEEP(p);case T2.No(_) => println(0);end;match t;case T2.R(q) => USE(q);case _ => println(0);end;println(KEPT)
s arm of a struct|mut h: H = H { a: a, n: 1 };match h;case H { a: p, n: _ } => KEEP(p);end;USE(h.a);println(KEPT)
u arm that moves it on|mut s: S = S.Full(a);match s;case S.Full(p) => println(eat(p)) // move;case S.Empty(_) => println(0);end;match s;case S.Full(q) => USE(q);case S.Empty(_) => println(0);end
u arm that writes the union|mut s: S = S.Full(a);match s;case S.Full(p) => // move;if n_of(&s) > 0 USE(p) end;case S.Empty(_) => println(0);end;match s;case S.Full(q) => USE(q);case S.Empty(_) => println(0);end
u binding that the arm may write|mut s: S = S.Full(a);if mut S.Full(p) = s // move;USE(p);end;match s;case S.Full(q) => USE(q);case S.Empty(_) => println(0);end
u arm of an element that allocates|mut v: Vec<S> = Vec.new(&b, 2);v.push(S.Full(a));match v[0];case S.Full(p) => USE(p);case S.Empty(_) => println(0);end;mut c: S = v[0] // move;match v[0];case S.Full(q) => USE(q);case S.Empty(_) => println(0);end;println(n_of(&c))
s arm that gives the union another|mut s: S = S.Full(a);match s;case S.Full(p) =>;s = S.Empty(4);USE(p);case S.Empty(_) => println(0);end;println(n_of(&s))
s arm with a closure|mut s: S = S.Full(a);match s;case S.Full(p) => println(run(fn(j: i64) -> i64 return j + p.peak() - p.peak() end));case S.Empty(_) => println(0);end
s arm that prints and copies its fields|mut g: G = G { h: H { a: a, n: 7 }, b: b };mut o: O = O.One(g.h);match o;case O.One(d) =>;println(f"{d.n}");mut k: H = d;USE(k.a);USE(k.a);case O.Two => println(0);end
s arm that binds nothing|mut s: S = S.Full(a);match s;case S.Full(_) => println(1);case S.Empty(_) => println(0);end;match s;case S.Full(q) => USE(q);case S.Empty(_) => println(0);end
s arm not taken|mut s: S = S.Empty(3);match s;case S.Full(p) => USE(p);case S.Empty(n) => println(n);end;USE(a)
s guard that fails|mut s: S = S.Full(a);match s;case S.Full(p) if p.peak() < 0 => USE(p);case _ => println(0);end;match s;case S.Full(q) => USE(q);case S.Empty(_) => println(0);end
s arm of a pointer payload|mut h: H = H { a: a, n: 1 };mut r: Result<*H> = Ok(&h);match r;case Ok(p) => println(p.n);case Error(e) => println(e);end;USE(h.a)
s other field of it|mut g: G = G { h: H { a: a, n: 1 }, b: b };mut c: Arena = g.b;USE(g.h.a);USE(c)
s elements exchanged|mut v: Vec<Arena> = Vec.new(ambient, 2);v.push(a);v.push(b);mut t: Arena = v[0];v[0] = v[1];v[1] = t;USE(v[0]);USE(v[1])
s field of an unwrapped Result|mut r: Result<H> = Ok(H { a: a, n: 1 });println((r?).n + (r ?? H { a: b, n: 2 }).n);USE(r.value.a)
s other arena of an unwrapped Result|mut r: Result<G> = Ok(G { h: H { a: a, n: 1 }, b: b });mut c = (r?).b;USE(r.value.h.a);USE(c)
u arena of an unwrapped Result|mut r: Result<G> = Ok(G { h: H { a: a, n: 1 }, b: b });mut c = (r?).h.a // move;USE(r.value.h.a)
s field that a pattern takes|mut v: Vec<H> = Vec.new(&b, 2);v.push(H { a: a, n: 1 });const { n } = v[0];println(n);USE(v[0].a)
u arena that a pattern takes|mut v: Vec<H> = Vec.new(&b, 2);v.push(H { a: a, n: 1 });mut { a: c, n } = v[0] // move;println(n);USE(v[0].a)
s arm that calls a closure parameter|mut q: Q = Q { o: O.One(H { a: a, n: 77 }) };calls(&q, fn(j: i64) -> i64;    q.o = O.One(H { a: b, n: 9 });    return j;end) // KEPT
s guard that calls a closure parameter|mut q: Q = Q { o: O.One(H { a: a, n: 77 }) };asks(&q, fn(j: i64) -> i64;    q.o = O.One(H { a: b, n: 9 });    return j;end) // KEPT
s arm that calls a function that resets the arena it is in|with arena(1024) as c;    const q: *Q = alloc Q { o: O.One(H { a: a, n: 77 }) };    match q.o;    case O.One(d) =>;        resets();        println(d.n) // KEPT;    case O.Two => println(0);    end;end
s place read by address|mut h: H = H { a: a, n: 1 };const p: *Arena = &h.a;println(h.a.peak() >= 0);USE(*p)
s two moves of one binding|println(first(a, a))
s a literal then the binding|println(first_of(H { a: a, n: 1 }, a))
s the binding then a literal|println(first_then(a, H { a: a, n: 1 }))
s a field moved twice|mut h: H = H { a: a, n: 1 };println(first(h.a, h.a))
s spread that writes the arena|mut h: H = H { a: a, n: 1 };mut k: H = H { ...h, a: b };USE(h.a)
s spread written over by a spread|mut h: H = H { a: a, n: 1 };mut k: H = H { a: b, n: 2 };mut m: H = H { ...h, ...k };USE(h.a)
s other fields|mut h: H = H { a: a, n: 3 };mut k: H = h;println(h.n);USE(k.a)
s union with no arena in it|mut s: S = S.Empty(7);mut k: S = s;match s;case S.Full(_) => println(0);case S.Empty(n) => println(n);end
s assigned to itself|a = a;USE(a)
s given back|a = same<Arena>(a);USE(a)
s given a new one|mut c: Arena = a;a = Arena.new(1024);USE(a);USE(c)
s pointer passed|const p: *Arena = &a;USE(*p)
s operand before the move|println(both(use_(&a), a))
s method on it|println(a.peak() >= 0);USE(a)'

write() {   # <file> <statements>
    {
        cat <<'B'
struct N
    v: i64
end

struct H
    a: Arena
    n: i64
end

struct G
    h: H
    b: Arena
end

resource R
    a: Arena
end

fn R_close(r: *R)
end

union S
    Full(Arena)
    Empty(i64)
end

struct W
    s: S
end

union O
    One(H)
    Two
end

union T2
    L(Arena)
    R(Arena)
    No(i64)
end

fn use_(a: *Arena) -> i64
    const x: *N = N.alloc(a)
    x.v = 5
    return x.v
end

fn seven(a: *Arena) -> *N
    const x: *N = N.alloc(a)
    x.v = 77
    return x
end

// Is what was allocated here still there after another allocation?
fn grab(a: *Arena) -> bool
    const x: *N = seven(a)
    return use_(a) == 5 and x.v == 77
end

fn n_of(s: *S) -> i64
    match *s
        case S.Full(_) => return 1
        case S.Empty(n) => return n
    end
end

fn eat(x: Arena) -> i64
    x.destroy()
    return 1
end

fn first(x: Arena, y: Arena) -> i64
    return use_(&x)
end

fn first_of(x: H, y: Arena) -> i64
    return use_(&x.a)
end

fn first_then(x: Arena, y: H) -> i64
    return use_(&x)
end

fn both(n: i64, x: Arena) -> i64
    x.destroy()
    return n
end

fn gone(x: Arena)
    x.destroy()
end

fn Arena_eaten(x: Arena) -> i64
    return eat(x)
end

generic fn same<T>(x: T) -> T
    return x
end

fn run(f: fn(i64) -> i64) -> i64
    return f(1)
end

struct Q
    o: O
end

// What the arm bound is what it was after the closure has written its scrutinee.
fn calls(q: *Q, f: fn(i64) -> i64)
    match q.o
        case O.One(d) =>
            println(f(1))
            println(d.n)
        case O.Two => println(0)
    end
end

fn asks(q: *Q, f: fn(i64) -> i64)
    match q.o
        case O.One(d) if f(1) + d.n == 78 => println(77)
        case _ => println(0)
    end
end

fn resets() allocs
    ambient.reset()
    const q: *Q = alloc Q { o: O.One(H { a: Arena.new(64), n: 9 }) }
    println(q.o.tag == 0)
end

fn main()
    mut a = Arena.new(1024)
    mut b = Arena.new(1024)
    mut kept: *N = null
B
        tr ';' '\n' <<< "$2" | sed -E 's/^/    /; s/USE\(([^)]*)\)/println(use_(\&\1))/; s/KEEP\(([^)]*)\)/kept = seven(\&\1)/; s/KEPT/kept.v/; s/&\*p/p/'
        printf 'end\n'
    } > "$1"
}

n=0
while IFS= read -r row; do
    n=$((n + 1))
    key="${row%%|*}" stmts="${row#*|}" prog="mv_$n.blz"
    write "$TMP/$prog" "$stmts"
    run() { (cd "$TMP" && BLITZ_ABLATE="$ABLATE" "$REPO/blitz.sh" run "$prog" "$@" < /dev/null > "$TMP/out" 2> "$TMP/err"); }
    run; rc=$?
    if [ "${key%% *}" = u ]; then
        line=$(grep -n '// move' "$TMP/$prog" | cut -d: -f1)
        { [ "$rc" = 1 ] && grep -qE "^stale: .* at [^ ]+ uses the binding of the arena made at $prog:[0-9]+, which moved out of it at $prog:$line\$" "$TMP/err"; } \
            || fail "$key: the use of the binding ran on, or its stop does not name the move at $prog:$line (exit $rc)" "$(cat "$TMP/err" "$TMP/out")"
        grep '^stale:' "$TMP/err" >> "$TMP/stops"
    else
        [[ "$stmts" != *KEPT* ]] || grep -qx 77 "$TMP/out" || fail "$key: what the arm allocated was written over" "$(cat "$TMP/out")"
        { [ "$rc" = 0 ] && [ -s "$TMP/out" ]; } || fail "$key: a program that uses no moved arena stopped (exit $rc)" "$(cat "$TMP/err" "$TMP/out")"
        mv "$TMP/out" "$TMP/checked"
        run --release; rc=$?
        { [ "$rc" = 0 ] && cmp -s "$TMP/checked" "$TMP/out"; } || fail "$key: the release build prints something else (exit $rc)" "$(diff "$TMP/checked" "$TMP/out")"
    fi
done <<< "$ROWS"

# The tools that read a run for a use of freed memory read this stop as one.
python3 - "$REPO/tools" "$TMP/stops" <<'PY' || fail "a tool does not read the stop on a moved arena as the stale stop it is"
import sys
sys.path.insert(0, sys.argv[1])
import l015_grid as g
import lc_model_convergence as c
lines = open(sys.argv[2]).read().splitlines()
bad = [ln for ln in lines if g.run_result(1, ln + "\n")[0] != g.STOP_STALE or not c.DEAD_RE.search(ln)]
print("\n".join(bad))
sys.exit(1 if bad or not lines else 0)
PY

if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed over $n rows"; exit 1; fi
echo "OK: over $n rows, a use of a binding its arena was moved out of stops naming the move, and a program with none runs as its release build does"
