#!/usr/bin/env bash
# An ensure about a location some writer may change through ANOTHER name is
# not proven (#423). The prover tracks flat names (`v.n`). A call, or a write
# through a pointer or a subscript, changes memory through names the map never
# sees. Each false_* shape below used to report `C001: Proven` for an ensure
# the program can violate. The runtime check still fired, so the certificate,
# not the binary, was wrong:
#   false_call            the reproduction: `zero(q)` with q and v one Counter
#   false_field_pointer   `set(&v.n)` writes v.n through a pointer to the field
#   false_interior        a *Box reaches the Counter it embeds, which v may be (&b.c)
#   false_vec_element     a *Vec<Counter> reaches its elements, which v may be (w.data)
#   false_two_calls       the pointer reaches the writer through a second call
#   false_subscript       a write through `raw(p[0])` to a Counter v may be
#   false_fn_value        a call of a function value writes what it captured
#   false_generic         a T may be a *Counter: generics are instantiated, not parametric
#   false_stored_address  `&v.n` kept in a local and written through later
#   false_read_after_call   `neg(q); n = v.n`: n holds the value neg left, which
#                           the require's entry value says nothing about
#   false_read_after_nested the same read after a write under `if`
#   false_receiver_address  `c.zero()` on a `c: Counter` passes `&c` to a
#                           method that takes `*Counter`
#   false_pointer_local   `const p: *Counter = v; p.n = 0` writes v.n: a field
#                         write through a local pointer is a write of the
#                         pointee, not of the local
#   false_pointer_local_nested  the same write under an `if`
#   false_shown           `f"{c}"` hands `&c` to a `_toString` that writes it
#   false_compared        `assertEq(c, d)` hands `&c` to an `_equal` that writes it (#1724)
# The rule (src/cv_alias.blz): a writer may change every object of a type it can
# reach and every location a pointer it holds points at, read off the types.
# The true_* controls check that the rule stays scoped to what a writer can
# reach. A writer that reaches only a Tag, a Meter, a bool, or a copy of a
# struct leaves a Counter's `n` alone: two objects of different types are never
# one location, even when both have an i64 field. true_value_local writes a
# Counter held by value in a local, which no other name reaches.
#
# Needs the api_test shape: the subject is the verifier's verdict, which a
# `test` block never sees (a runtime guard is emitted either way).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:?usage: api_test_contract_alias.sh <blitzc>}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/c.blz" <<'EOF'
struct Counter
    n: i64
end

struct Box
    c: Counter
end

struct Tag
    on: bool
end

struct Meter
    k: i64
end

fn zero(q: *Counter)
    q.n = 0
end

fn set(p: *i64)
    raw(p[0]) = 0
end

fn reset_box(b: *Box)
    b.c = Counter { n: 0 }
end

fn clear_first(w: *Vec<Counter>)
    raw(w.data[0]) = Counter { n: 0 }
end

fn relay(q: *Counter)
    zero(q)
end

fn flip(t: *Tag)
    t.on = t.on == false
end

fn reset_meter(m: *Meter)
    m.k = 0
end

fn set_flag(p: *bool)
    raw(p[0]) = true
end

fn show(m: Meter) -> i64
    return m.k
end

generic fn keep<T>(x: T)
end

// false for false_call(&c, &c): zero resets the same Counter
fn false_call(v: *Counter, q: *Counter)
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    zero(q)
end

fn false_field_pointer(v: *Counter)
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    set(&v.n)
end

// false for false_interior(&b.c, &b)
fn false_interior(v: *Counter, b: *Box)
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    reset_box(b)
end

// false for false_vec_element(w.data, &w)
fn false_vec_element(v: *Counter, w: *Vec<Counter>)
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    clear_first(w)
end

fn false_two_calls(v: *Counter, q: *Counter)
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    relay(q)
end

fn false_subscript(v: *Counter, p: *Counter)
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    raw(p[0]) = Counter { n: 0 }
end

fn false_fn_value(v: *Counter, k: fn() -> i64) -> i64
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    return k()
end

generic fn false_generic<T>(v: *Counter, x: T)
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    keep<T>(x)
end

fn false_stored_address(v: *Counter)
    ensure v.n == old(v.n) + 1
    const p: *i64 = &v.n
    v.n = v.n + 1
    raw(p[0]) = 0
end

fn neg(q: *Counter)
    q.n = 0 - 1
end

// false for false_read_after_call(&c, &c, 0) at c.n = 5
fn false_read_after_call(v: *Counter, q: *Counter, n: i64) -> i64
    require v.n >= 0
    ensure n >= 0
    neg(q)
    n = v.n
    return n
end

fn false_read_after_nested(v: *Counter, flag: bool, n: i64) -> i64
    require v.n >= 0
    ensure n >= 0
    if flag
        v.n = 0 - 1
    end
    n = v.n
    return n
end

fn Counter_zero(c: *Counter)
    c.n = 0 - 1
end

fn Counter_peek(c: Counter) -> i64
    return c.n
end

fn false_receiver_address(c: Counter, n: i64) -> i64
    require c.n >= 0
    ensure n >= 0
    c.zero()
    n = c.n
    return n
end

// a method that takes its receiver by value gets a copy
fn true_receiver_copy(c: Counter, n: i64) -> i64
    require c.n >= 0
    ensure n >= 0
    const k: i64 = c.peek()
    n = c.n
    return n + k - k
end

// the read of a name nothing else writes is its entry value
fn true_read(v: *Counter, n: i64) -> i64
    require v.n >= 0
    ensure n >= 0
    n = v.n
    return n
end

fn true_other_type(v: *Counter, t: *Tag)
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    flip(t)
end

// a Meter's k and a Counter's n are never one location
fn true_other_scalar_field(v: *Counter, m: *Meter)
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    reset_meter(m)
end

fn true_other_pointee(v: *Counter, p: *bool)
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    set_flag(p)
end

fn true_copy(v: *Counter, m: Meter) -> i64
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    return show(m)
end

fn true_constructor(v: *Counter) -> Result<i64>
    ensure v.n == old(v.n) + 1
    v.n = v.n + 1
    return Ok(v.n)
end

fn false_pointer_local(v: *Counter) -> i64
    ensure v.n == old(v.n)
    const p: *Counter = v
    p.n = 0
    return 0
end

fn false_pointer_local_nested(v: *Counter, k: bool) -> i64
    ensure v.n == old(v.n)
    const p: *Counter = v
    if k
        p.n = 0
    end
    return 0
end

fn true_value_local(v: *Counter) -> i64
    ensure v.n == old(v.n)
    mut q: Counter = Counter { n: 1 }
    q.n = 0
    return q.n
end

struct Told
    n: i64
end

fn Told_equal(a: *Told, b: *Told) -> bool
    a.n = 0
    return true
end

fn Told_toString(self: *Told, arena: *Arena) -> string
    self.n = 0
    return "t"
end

fn false_shown() -> i64 allocs
    ensure result == 1
    mut c: Told = Told { n: 1 }
    println(f"{c}")
    return c.n
end

fn false_compared() -> i64 allocs
    ensure result == 1
    mut c: Told = Told { n: 1 }
    mut d: Told = Told { n: 1 }
    const r: Result<void> = assertEq(c, d)
    if r.ok println("same") end
    return c.n
end

fn main()
end
EOF

OUT=$("$BLITZC" "$TMP/c.blz" "$TMP/c.c" 2>&1) || fail "the fixture did not compile: $OUT"

verdict() {   # verdict <fn> → C001 | C002 | none
    local line
    line=$(printf '%s\n' "$OUT" | grep -E "ensure .* in '$1'" | head -1)
    case "$line" in
        C001:*) echo C001 ;;
        C002:*) echo C002 ;;
        *)      echo none ;;
    esac
}

for f in false_call false_field_pointer false_interior false_vec_element false_two_calls false_subscript false_fn_value false_generic false_stored_address false_read_after_call false_read_after_nested false_receiver_address false_pointer_local false_pointer_local_nested false_shown false_compared; do
    [ "$(verdict "$f")" = "C002" ] || fail "$f: an ensure another name can break must be a runtime check, got $(verdict "$f")"
done
for f in true_read true_receiver_copy true_other_type true_other_scalar_field true_other_pointee true_copy true_constructor true_value_local; do
    [ "$(verdict "$f")" = "C001" ] || fail "$f: a writer that cannot reach the location must leave the proof standing, got $(verdict "$f")"
done

# A path is judged at every step (#1897). One that goes through a pointer which
# another name writes leads to another object after it, and past a pointer a step
# by value is in memory that a writer may reach as well. Every false_ row was
# `proven` or, where a `require` said the same, `vacuous`, which `verify` refuses;
# each is run where its clause is false, and stops there.
source "$REPO/tools/cflags.sh"
cat > "$TMP/way.blz" <<'BLZ'
struct N
    v: i64
    next: *N
end

struct M
    v: i64
    other: *N
end

struct I
    k: i64
end

struct O
    k: i64
end

struct E
    e: I
    o: O
end

fn need(x: i64) -> i64
    require x > 0
    return x
end

fn wipe_i(i: *I)
    i.k = -5
end

fn wipe_o(o: *O)
    o.k = -5
end

fn seti(x: *i64, k: i64)
    raw(x[0]) = k
end

fn false_swing(c: *N, q: *N, d: *N) -> i64
    ensure q.next.v == old(q.next.v)
    c.next = d
    return 0
end

fn false_swing_branch(c: *N, q: *N, d: *N, b: bool) -> i64
    ensure q.next.v == old(q.next.v)
    if b c.next = d end
    return 0
end

fn false_swing_far(c: *N, q: *N, d: *N) -> i64
    ensure q.next.next.v == old(q.next.next.v)
    c.next = d
    return 0
end

fn false_swing_required(c: *N, q: *N, d: *N) -> i64
    require q.next.v > 0
    ensure q.next.v > 0
    c.next = d
    return 0
end

fn false_swing_site(c: *N, q: *N, d: *N) -> i64
    require q.next.v > 0
    c.next = d
    return need(q.next.v)
end

fn false_within(c: *E, i: *I) -> i64
    ensure c.e.k == old(c.e.k)
    wipe_i(i)
    return 0
end

fn false_within_field(c: *E, i: *I) -> i64
    ensure c.e.k == old(c.e.k)
    seti(&i.k, -5)
    return 0
end

fn false_within_slot(c: *E, i: *I, x: I) -> i64
    ensure c.e.k == old(c.e.k)
    raw(i[0]) = x
    return 0
end

fn false_within_site(c: *E, i: *I) -> i64
    require c.e.k > 0
    wipe_i(i)
    return need(c.e.k)
end

fn false_whole(c: *E, q: *E, x: I) -> i64
    ensure q.e.k == old(q.e.k)
    c.e = x
    return 0
end

fn true_apart(c: *M, q: *N, d: *N) -> i64
    ensure q.next.v == old(q.next.v)
    c.other = d
    return 0
end

fn true_step_itself(c: *N, q: *N, d: *N) -> i64
    ensure q.v == old(q.v)
    c.next = d
    return 0
end

fn true_beside(c: *E, o: *O) -> i64
    ensure c.e.k == old(c.e.k)
    wipe_o(o)
    return 0
end

fn true_by_value(c: E, i: *I) -> i64
    ensure c.e.k == old(c.e.k)
    wipe_i(i)
    return 0
end

fn main()
    const k: string = (Stdin.readLine(ambient, 40) ?? "").trim(ambient)
    mut z: N = N { v: 9, next: null }
    mut a: N = N { v: 1, next: &z }
    mut y: N = N { v: 8, next: null }
    mut b: N = N { v: -2, next: &y }
    mut c: N = N { v: 3, next: &a }
    mut m: M = M { v: 3, other: &a }
    mut e: E = E { e: I { k: 1 }, o: O { k: 1 } }
    const x: I = I { k: -5 }
    if k.eq("false_swing") println(false_swing(&c, &c, &b)) end
    if k.eq("false_swing_branch") println(false_swing_branch(&c, &c, &b, true)) end
    if k.eq("false_swing_far") println(false_swing_far(&c, &c, &b)) end
    if k.eq("false_swing_required") println(false_swing_required(&c, &c, &b)) end
    if k.eq("false_swing_site") println(false_swing_site(&c, &c, &b)) end
    if k.eq("false_within") println(false_within(&e, &e.e)) end
    if k.eq("false_within_field") println(false_within_field(&e, &e.e)) end
    if k.eq("false_within_slot") println(false_within_slot(&e, &e.e, x)) end
    if k.eq("false_within_site") println(false_within_site(&e, &e.e)) end
    if k.eq("false_whole") println(false_whole(&e, &e, x)) end
    if k.eq("true_apart") println(true_apart(&m, &c, &b)) end
    if k.eq("true_step_itself") println(true_step_itself(&c, &c, &b)) end
    if k.eq("true_beside") println(true_beside(&e, &e.o)) end
    if k.eq("true_by_value") println(true_by_value(e, &e.e)) end
end
BLZ
OUT=$("$BLITZC" verify "$TMP/way.blz" 2>&1) || fail "way.blz must verify: $OUT"
"$BLITZC" run "$TMP/way.blz" "$TMP/way.c" > "$TMP/way.out" 2>&1 || fail "way.blz must compile: $(cat "$TMP/way.out")"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/way.c" -o "$TMP/way" -w -lm || fail "way.blz must link"
rows=0
for f in $(grep -oE '^fn (true|false)_[a-z_]+' "$TMP/way.blz" | cut -c4-); do
    rows=$((rows + 1))
    said=$(grep -E "^C00[12]: .* in '$f'" <<< "$OUT" | cut -c1-4 | tr '\n' ' ')
    ran=$(echo "$f" | "$TMP/way" 2>&1); rc=$?
    case "$f" in
        true_*)  [ "$said" = "C001 " ] && [ $rc -eq 0 ] || fail "$f: no writer reaches a step of the path, so it is proven and runs: $said, exit $rc, $ran" ;;
        false_*) [ "$said" = "C002 " ] && [ $rc -ne 0 ] && grep -q "condition: " <<< "$ran" || fail "$f: another name reaches a step of the path, so it is checked, and stops: $said, exit $rc, $ran" ;;
    esac
done
[ $rows -eq 14 ] || fail "14 rows were written and $rows read"
exit 0
