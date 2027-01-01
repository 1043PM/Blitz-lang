#!/usr/bin/env bash
# A local of struct type is modeled by its type's shape (#689). The prover held
# only locals that lower to one number, so `const p = Pair { id: 0, owner: u }`
# was unknown as a whole and every clause read through `p.owner` was a runtime
# check, where `const t: i64 = u` beside it was proven. Now each scalar field
# path off a struct local is bound on its own, read off the struct declaration
# (CV_model_local, CV_bind_fields): nested structs, a spread, a declared
# default, a copy of another struct local, a whole rewrite, a field write, a
# nested field write, a destructuring declaration and a local bound inside a
# branch alike.
#
# The grid: local kind (scalar, struct, nested, copied, spread, default,
# field_write, whole_write, nested_write, destructured, from_call, in_branch)
# x clause (an ensure on the returned field, an ensure on `result.owner` over
# the returned struct, an ensure with `old()`, a callee's `require` at a call
# site) — each TRUE (proven, but from_call: the value a call returns is not
# modeled, so it stays a runtime check) and each with a FALSE control row that
# must stay a runtime check. Then the soundness rows: a struct local whose
# address is taken, written through a pointer local, written in a branch or a
# loop, written by a method through its implicit `&p` or by a closure that
# captures it, read through a pointer
# field, rewritten after the read — each false for some input and never
# proven — beside a swap, a rewrite and a copy that are true and proven.
#
# Needs the api_test shape: the subject is the verifier's verdict, which a
# `test` block never sees (a runtime guard is emitted either way). The last
# check runs a false row and requires its postcondition to stop the program.
set -uo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="${1:?usage: api_test_contract_struct_locals.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
REPO="$(pwd)"
# shellcheck source=tools/cflags.sh
. "$REPO/tools/cflags.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cv_struct_locals.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/g.blz" <<'EOF'
struct Pair
    id: i64
    owner: i64
end

struct Inner
    v: i64
end

struct Outer
    tag: i64
    inner: Inner
end

struct Cfg
    owner: i64 = 5
    id: i64
end

struct Counter
    n: i64
end

fn mk(x: i64) -> Pair
    return Pair { id: 0, owner: x }
end

fn need(x: i64) -> i64
    require x > 0
    return x
end

fn scalar_ensure(u: i64) -> i64
    ensure result == u
    const t: i64 = u
    return t
end

fn scalar_old(c: *Counter) -> i64
    ensure result == old(c.n) + 1
    const t: i64 = c.n + 1
    c.n = 0
    return t
end

fn scalar_callsite(u: i64) -> i64
    require u > 0
    const t: i64 = u
    return need(t)
end

fn scalar_ensure_FALSE(u: i64) -> i64
    ensure result == u + 1
    const t: i64 = u
    return t
end

fn scalar_old_FALSE(c: *Counter) -> i64
    ensure result == old(c.n) + 2
    const t: i64 = c.n + 1
    c.n = 0
    return t
end

fn scalar_callsite_FALSE(u: i64) -> i64
    require u >= 0
    const t: i64 = u
    return need(t)
end

fn struct_ensure(u: i64) -> i64
    ensure result == u
    const p = Pair { id: 0, owner: u }
    return p.owner
end

fn struct_resultfield(u: i64) -> Pair
    ensure result.owner == u
    const p = Pair { id: 0, owner: u }
    return p
end

fn struct_old(c: *Counter) -> i64
    ensure result == old(c.n) + 1
    const p = Pair { id: 0, owner: c.n + 1 }
    c.n = 0
    return p.owner
end

fn struct_callsite(u: i64) -> i64
    require u > 0
    const p = Pair { id: 0, owner: u }
    return need(p.owner)
end

fn struct_ensure_FALSE(u: i64) -> i64
    ensure result == u + 1
    const p = Pair { id: 0, owner: u }
    return p.owner
end

fn struct_resultfield_FALSE(u: i64) -> Pair
    ensure result.owner == u + 1
    const p = Pair { id: 0, owner: u }
    return p
end

fn struct_old_FALSE(c: *Counter) -> i64
    ensure result == old(c.n) + 2
    const p = Pair { id: 0, owner: c.n + 1 }
    c.n = 0
    return p.owner
end

fn struct_callsite_FALSE(u: i64) -> i64
    require u >= 0
    const p = Pair { id: 0, owner: u }
    return need(p.owner)
end

fn nested_ensure(u: i64) -> i64
    ensure result == u
    const o = Outer { tag: 1, inner: Inner { v: u } }
    return o.inner.v
end

fn nested_old(c: *Counter) -> i64
    ensure result == old(c.n) + 1
    const o = Outer { tag: 1, inner: Inner { v: c.n + 1 } }
    c.n = 0
    return o.inner.v
end

fn nested_callsite(u: i64) -> i64
    require u > 0
    const o = Outer { tag: 1, inner: Inner { v: u } }
    return need(o.inner.v)
end

fn nested_ensure_FALSE(u: i64) -> i64
    ensure result == u + 1
    const o = Outer { tag: 1, inner: Inner { v: u } }
    return o.inner.v
end

fn nested_old_FALSE(c: *Counter) -> i64
    ensure result == old(c.n) + 2
    const o = Outer { tag: 1, inner: Inner { v: c.n + 1 } }
    c.n = 0
    return o.inner.v
end

fn nested_callsite_FALSE(u: i64) -> i64
    require u >= 0
    const o = Outer { tag: 1, inner: Inner { v: u } }
    return need(o.inner.v)
end

fn copied_ensure(u: i64) -> i64
    ensure result == u
    const p = Pair { id: 0, owner: u }
    const q = p
    return q.owner
end

fn copied_resultfield(u: i64) -> Pair
    ensure result.owner == u
    const p = Pair { id: 0, owner: u }
    const q = p
    return q
end

fn copied_old(c: *Counter) -> i64
    ensure result == old(c.n) + 1
    const p = Pair { id: 0, owner: c.n + 1 }
    const q = p
    c.n = 0
    return q.owner
end

fn copied_callsite(u: i64) -> i64
    require u > 0
    const p = Pair { id: 0, owner: u }
    const q = p
    return need(q.owner)
end

fn copied_ensure_FALSE(u: i64) -> i64
    ensure result == u + 1
    const p = Pair { id: 0, owner: u }
    const q = p
    return q.owner
end

fn copied_resultfield_FALSE(u: i64) -> Pair
    ensure result.owner == u + 1
    const p = Pair { id: 0, owner: u }
    const q = p
    return q
end

fn copied_old_FALSE(c: *Counter) -> i64
    ensure result == old(c.n) + 2
    const p = Pair { id: 0, owner: c.n + 1 }
    const q = p
    c.n = 0
    return q.owner
end

fn copied_callsite_FALSE(u: i64) -> i64
    require u >= 0
    const p = Pair { id: 0, owner: u }
    const q = p
    return need(q.owner)
end

fn spread_ensure(u: i64, base: Pair) -> i64
    ensure result == u
    const p = Pair { ...base, owner: u }
    return p.owner
end

fn spread_resultfield(u: i64, base: Pair) -> Pair
    ensure result.owner == u
    const p = Pair { ...base, owner: u }
    return p
end

fn spread_old(c: *Counter, base: Pair) -> i64
    ensure result == old(c.n) + 1
    const p = Pair { ...base, owner: c.n + 1 }
    c.n = 0
    return p.owner
end

fn spread_callsite(u: i64, base: Pair) -> i64
    require u > 0
    const p = Pair { ...base, owner: u }
    return need(p.owner)
end

fn spread_ensure_FALSE(u: i64, base: Pair) -> i64
    ensure result == u + 1
    const p = Pair { ...base, owner: u }
    return p.owner
end

fn spread_resultfield_FALSE(u: i64, base: Pair) -> Pair
    ensure result.owner == u + 1
    const p = Pair { ...base, owner: u }
    return p
end

fn spread_old_FALSE(c: *Counter, base: Pair) -> i64
    ensure result == old(c.n) + 2
    const p = Pair { ...base, owner: c.n + 1 }
    c.n = 0
    return p.owner
end

fn spread_callsite_FALSE(u: i64, base: Pair) -> i64
    require u >= 0
    const p = Pair { ...base, owner: u }
    return need(p.owner)
end

fn default_ensure(u: i64) -> i64
    ensure result == u
    const p = Cfg { id: u }
    return p.owner + p.id - 5
end

fn default_old(c: *Counter) -> i64
    ensure result == old(c.n) + 1
    const p = Cfg { id: c.n + 1 }
    c.n = 0
    return p.owner + p.id - 5
end

fn default_callsite(u: i64) -> i64
    require u > 0
    const p = Cfg { id: u }
    return need(p.owner + p.id - 5)
end

fn default_ensure_FALSE(u: i64) -> i64
    ensure result == u + 1
    const p = Cfg { id: u }
    return p.owner + p.id - 5
end

fn default_old_FALSE(c: *Counter) -> i64
    ensure result == old(c.n) + 2
    const p = Cfg { id: c.n + 1 }
    c.n = 0
    return p.owner + p.id - 5
end

fn default_callsite_FALSE(u: i64) -> i64
    require u >= 0
    const p = Cfg { id: u }
    return need(p.owner + p.id - 5)
end

fn field_write_ensure(u: i64) -> i64
    ensure result == u
    mut p = Pair { id: 0, owner: 0 }
    p.owner = u
    return p.owner
end

fn field_write_resultfield(u: i64) -> Pair
    ensure result.owner == u
    mut p = Pair { id: 0, owner: 0 }
    p.owner = u
    return p
end

fn field_write_old(c: *Counter) -> i64
    ensure result == old(c.n) + 1
    mut p = Pair { id: 0, owner: 0 }
    p.owner = c.n + 1
    c.n = 0
    return p.owner
end

fn field_write_callsite(u: i64) -> i64
    require u > 0
    mut p = Pair { id: 0, owner: 0 }
    p.owner = u
    return need(p.owner)
end

fn field_write_ensure_FALSE(u: i64) -> i64
    ensure result == u + 1
    mut p = Pair { id: 0, owner: 0 }
    p.owner = u
    return p.owner
end

fn field_write_resultfield_FALSE(u: i64) -> Pair
    ensure result.owner == u + 1
    mut p = Pair { id: 0, owner: 0 }
    p.owner = u
    return p
end

fn field_write_old_FALSE(c: *Counter) -> i64
    ensure result == old(c.n) + 2
    mut p = Pair { id: 0, owner: 0 }
    p.owner = c.n + 1
    c.n = 0
    return p.owner
end

fn field_write_callsite_FALSE(u: i64) -> i64
    require u >= 0
    mut p = Pair { id: 0, owner: 0 }
    p.owner = u
    return need(p.owner)
end

fn whole_write_ensure(u: i64) -> i64
    ensure result == u
    mut p = Pair { id: 0, owner: 0 }
    p = Pair { id: 1, owner: u }
    return p.owner
end

fn whole_write_resultfield(u: i64) -> Pair
    ensure result.owner == u
    mut p = Pair { id: 0, owner: 0 }
    p = Pair { id: 1, owner: u }
    return p
end

fn whole_write_old(c: *Counter) -> i64
    ensure result == old(c.n) + 1
    mut p = Pair { id: 0, owner: 0 }
    p = Pair { id: 1, owner: c.n + 1 }
    c.n = 0
    return p.owner
end

fn whole_write_callsite(u: i64) -> i64
    require u > 0
    mut p = Pair { id: 0, owner: 0 }
    p = Pair { id: 1, owner: u }
    return need(p.owner)
end

fn whole_write_ensure_FALSE(u: i64) -> i64
    ensure result == u + 1
    mut p = Pair { id: 0, owner: 0 }
    p = Pair { id: 1, owner: u }
    return p.owner
end

fn whole_write_resultfield_FALSE(u: i64) -> Pair
    ensure result.owner == u + 1
    mut p = Pair { id: 0, owner: 0 }
    p = Pair { id: 1, owner: u }
    return p
end

fn whole_write_old_FALSE(c: *Counter) -> i64
    ensure result == old(c.n) + 2
    mut p = Pair { id: 0, owner: 0 }
    p = Pair { id: 1, owner: c.n + 1 }
    c.n = 0
    return p.owner
end

fn whole_write_callsite_FALSE(u: i64) -> i64
    require u >= 0
    mut p = Pair { id: 0, owner: 0 }
    p = Pair { id: 1, owner: u }
    return need(p.owner)
end

fn nested_write_ensure(u: i64) -> i64
    ensure result == u
    mut o = Outer { tag: 1, inner: Inner { v: 0 } }
    o.inner = Inner { v: u }
    return o.inner.v
end

fn nested_write_old(c: *Counter) -> i64
    ensure result == old(c.n) + 1
    mut o = Outer { tag: 1, inner: Inner { v: 0 } }
    o.inner = Inner { v: c.n + 1 }
    c.n = 0
    return o.inner.v
end

fn nested_write_callsite(u: i64) -> i64
    require u > 0
    mut o = Outer { tag: 1, inner: Inner { v: 0 } }
    o.inner = Inner { v: u }
    return need(o.inner.v)
end

fn nested_write_ensure_FALSE(u: i64) -> i64
    ensure result == u + 1
    mut o = Outer { tag: 1, inner: Inner { v: 0 } }
    o.inner = Inner { v: u }
    return o.inner.v
end

fn nested_write_old_FALSE(c: *Counter) -> i64
    ensure result == old(c.n) + 2
    mut o = Outer { tag: 1, inner: Inner { v: 0 } }
    o.inner = Inner { v: c.n + 1 }
    c.n = 0
    return o.inner.v
end

fn nested_write_callsite_FALSE(u: i64) -> i64
    require u >= 0
    mut o = Outer { tag: 1, inner: Inner { v: 0 } }
    o.inner = Inner { v: u }
    return need(o.inner.v)
end

fn destructured_ensure(u: i64) -> i64
    ensure result == u
    const { id, owner } = Pair { id: 0, owner: u }
    return owner
end

fn destructured_old(c: *Counter) -> i64
    ensure result == old(c.n) + 1
    const { id, owner } = Pair { id: 0, owner: c.n + 1 }
    c.n = 0
    return owner
end

fn destructured_callsite(u: i64) -> i64
    require u > 0
    const { id, owner } = Pair { id: 0, owner: u }
    return need(owner)
end

fn destructured_ensure_FALSE(u: i64) -> i64
    ensure result == u + 1
    const { id, owner } = Pair { id: 0, owner: u }
    return owner
end

fn destructured_old_FALSE(c: *Counter) -> i64
    ensure result == old(c.n) + 2
    const { id, owner } = Pair { id: 0, owner: c.n + 1 }
    c.n = 0
    return owner
end

fn destructured_callsite_FALSE(u: i64) -> i64
    require u >= 0
    const { id, owner } = Pair { id: 0, owner: u }
    return need(owner)
end

fn from_call_ensure(u: i64) -> i64
    ensure result == u
    const p = mk(u)
    return p.owner
end

fn from_call_resultfield(u: i64) -> Pair
    ensure result.owner == u
    const p = mk(u)
    return p
end

fn from_call_old(c: *Counter) -> i64
    ensure result == old(c.n) + 1
    const p = mk(c.n + 1)
    c.n = 0
    return p.owner
end

fn from_call_callsite(u: i64) -> i64
    require u > 0
    const p = mk(u)
    return need(p.owner)
end

fn from_call_ensure_FALSE(u: i64) -> i64
    ensure result == u + 1
    const p = mk(u)
    return p.owner
end

fn from_call_resultfield_FALSE(u: i64) -> Pair
    ensure result.owner == u + 1
    const p = mk(u)
    return p
end

fn from_call_old_FALSE(c: *Counter) -> i64
    ensure result == old(c.n) + 2
    const p = mk(c.n + 1)
    c.n = 0
    return p.owner
end

fn from_call_callsite_FALSE(u: i64) -> i64
    require u >= 0
    const p = mk(u)
    return need(p.owner)
end

fn in_branch_ensure(u: i64) -> i64
    require u > 0
    ensure result == u
    if u > 0
        const p = Pair { id: 0, owner: u }
        return p.owner
    end
    return u
end

fn in_branch_ensure_FALSE(u: i64) -> i64
    require u > 0
    ensure result == u + 1
    if u > 0
        const p = Pair { id: 0, owner: u }
        return p.owner
    end
    return u
end

struct Holder
    c: *Counter
    k: i64
end

fn poke(q: *Pair)
    q.owner = 0
end

fn Pair_bump(self: *Pair)
    self.owner = self.owner + 1
end

// Each of these is FALSE for some input and must never be proven.
fn addr_taken(u: i64) -> i64
    ensure result == u
    mut p = Pair { id: 0, owner: u }
    poke(&p)
    return p.owner
end

fn ptr_local(u: i64) -> i64
    ensure result == u
    mut p = Pair { id: 0, owner: u }
    const r = &p
    r.owner = 0
    return p.owner
end

fn branch_write(u: i64) -> i64
    ensure result == u
    mut p = Pair { id: 0, owner: u }
    if u > 5
        p.owner = 0
    end
    return p.owner
end

fn loop_write(u: i64) -> i64
    ensure result == u
    mut p = Pair { id: 0, owner: u }
    for i in 0 .. 3
        p.owner = p.owner + i
    end
    return p.owner
end

fn method_write(u: i64) -> i64
    ensure result == u
    mut p = Pair { id: 0, owner: u }
    p.bump()
    return p.owner
end

fn through_pointer_field(c: *Counter) -> i64
    ensure result == old(c.n)
    const h = Holder { c: c, k: 1 }
    c.n = c.n + 1
    return h.c.n
end

fn rewrite_after(u: i64) -> i64
    ensure result == u
    mut p = Pair { id: 0, owner: u }
    p.owner = p.owner + 1
    return p.owner
end

// These are TRUE and may be proven.
fn swap(u: i64) -> i64
    ensure result == u
    mut p = Pair { id: u, owner: 0 }
    p = Pair { id: p.owner, owner: p.id }
    return p.owner
end

fn rewrite_after_true(u: i64) -> i64
    ensure result == u + 1
    mut p = Pair { id: 0, owner: u }
    p.owner = p.owner + 1
    return p.owner
end

fn by_value_call(u: i64) -> i64
    ensure result == u
    const p = Pair { id: 0, owner: u }
    const q = p
    println(q.id)
    return p.owner
end

fn apply(x: i64, f: fn(i64) -> i64) -> i64
    return f(x)
end

fn closure_write(u: i64) -> i64
    ensure result == u
    mut p = Pair { id: 0, owner: u }
    const k = apply(1, fn(n: i64) -> i64
        p.owner = 0
        return n
    end)
    return p.owner + k - 1
end

fn main()
    println(struct_ensure(1) + nested_ensure(2))
end
EOF

# `verify` reports call-site obligations as well as clauses.
OUT=$(cd "$TMP" && BLITZ_HOME="$REPO" "$BLITZC" verify g.blz 2>&1) || fail "the grid did not verify: $(printf '%s\n' "$OUT" | grep -v '^C00' | head -5)"

# One verdict per cell: its ensure, or for a *_callsite cell the call-site
# obligation of need()'s require.
verdict() {
    case "$1" in
        *_callsite|*_callsite_FALSE) printf '%s\n' "$OUT" | grep -E "require x > 0 of 'need' at .* in '$1'" | cut -d: -f1 | sort -u ;;
        *) printf '%s\n' "$OUT" | grep -E "ensure .* in '$1'" | cut -d: -f1 | sort -u ;;
    esac
}

PROVEN="scalar_ensure scalar_old scalar_callsite struct_ensure struct_resultfield struct_old struct_callsite nested_ensure nested_old nested_callsite copied_ensure copied_resultfield copied_old copied_callsite spread_ensure spread_resultfield spread_old spread_callsite default_ensure default_old default_callsite field_write_ensure field_write_resultfield field_write_old field_write_callsite whole_write_ensure whole_write_resultfield whole_write_old whole_write_callsite nested_write_ensure nested_write_old nested_write_callsite destructured_ensure destructured_old destructured_callsite in_branch_ensure swap rewrite_after_true by_value_call"
RUNTIME="closure_write scalar_ensure_FALSE scalar_old_FALSE scalar_callsite_FALSE struct_ensure_FALSE struct_resultfield_FALSE struct_old_FALSE struct_callsite_FALSE nested_ensure_FALSE nested_old_FALSE nested_callsite_FALSE copied_ensure_FALSE copied_resultfield_FALSE copied_old_FALSE copied_callsite_FALSE spread_ensure_FALSE spread_resultfield_FALSE spread_old_FALSE spread_callsite_FALSE default_ensure_FALSE default_old_FALSE default_callsite_FALSE field_write_ensure_FALSE field_write_resultfield_FALSE field_write_old_FALSE field_write_callsite_FALSE whole_write_ensure_FALSE whole_write_resultfield_FALSE whole_write_old_FALSE whole_write_callsite_FALSE nested_write_ensure_FALSE nested_write_old_FALSE nested_write_callsite_FALSE destructured_ensure_FALSE destructured_old_FALSE destructured_callsite_FALSE from_call_ensure from_call_resultfield from_call_old from_call_callsite from_call_ensure_FALSE from_call_resultfield_FALSE from_call_old_FALSE from_call_callsite_FALSE in_branch_ensure_FALSE addr_taken ptr_local branch_write loop_write method_write through_pointer_field rewrite_after"
n=0
for f in $PROVEN; do
    [ "$(verdict "$f")" = "C001" ] || fail "$f: a clause the body determines through a struct local must be proven, got: $(verdict "$f" | tr '\n' ' ')"
    n=$((n + 1))
done
for f in $RUNTIME; do
    [ "$(verdict "$f")" = "C002" ] || fail "$f: a clause that is false for some input, or that a call's value decides, must stay a runtime check, got: $(verdict "$f" | tr '\n' ' ')"
    n=$((n + 1))
done
[ "$n" -ge 91 ] || fail "only $n cells were judged — the grid lost rows"

# A false row is refuted where it runs: its postcondition stops the program.
sed 's/^    println(struct_ensure(1) + nested_ensure(2))$/    println(struct_ensure_FALSE(3))/' "$TMP/g.blz" > "$TMP/s.blz"
BLITZ_HOME="$REPO" "$BLITZC" "$TMP/s.blz" "$TMP/s.c" > /dev/null 2>&1 || fail "the stopping program did not compile"
# shellcheck disable=SC2086  # BLZ_CSEM is a word list
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/s.c" -o "$TMP/s" -lm -w -lpthread 2> "$TMP/gcc.log" || fail "gcc: $(head -3 "$TMP/gcc.log")"
STOP=$("$TMP/s" 2>&1) && fail "a false postcondition must stop the program"
case "$STOP" in
    "postcondition: result == u + 1 (3 == 4) — struct_ensure_FALSE at "*) ;;
    *) fail "the stop must name the clause and its values (got: $STOP)" ;;
esac
exit 0
