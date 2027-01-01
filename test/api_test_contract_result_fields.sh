#!/usr/bin/env bash
# An ensure about a FIELD of the result (#682). A return binds `result` to the
# returned value, and an ensure that names a field path off it (`result.owner`,
# `result.a.v`) binds that path to the same field of the returned expression:
# a struct literal's initializer (the last child naming it wins, a spread
# source supplies the rest, an omitted field holds its declared default), the
# same path off a returned name, and the payload of `Ok(...)` alike. The
# leading guards are facts there as they are for a scalar result. Before the
# fix every such clause was a runtime check, whatever the body said, while
# `ensure result == user` beside it was proven.
#
# The true_* functions are provable and must be C001. The false_* functions
# can be violated and must stay C002: a literal whose field is another value,
# a spread that comes after the field it would override, a write through a
# pointer a call holds (at the hop of the path where the pointer is), and a
# return the model cannot read (several exits).
#
# Needs the api_test shape: the subject is the verifier's verdict, which a
# `test` block never sees (a runtime guard is emitted either way).
set -uo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="${1:?usage: api_test_contract_result_fields.sh <blitzc>}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/r.blz" <<'EOF'
struct Pair
    id: i64
    owner: i64
end

struct Inner
    v: i64
end

struct Outer
    a: Inner
    p: *Inner
    k: i64 = 7
end

fn bump(q: *Inner)
    q.v = q.v + 1
end

fn zap(c: *Pair)
    c.owner = 0
end

fn hello()
    println("hi")
end

fn true_literal(user: i64) -> Pair
    ensure result.owner == user
    return Pair { id: 1, owner: user }
end

enum Failure
    Any
end

fn true_guarded_ok(n: Pair, user: i64) -> Result<Pair>
    ensure result.owner == user
    if n.owner != user return Error(Failure.Any, "no") end
    return Ok(n)
end

fn true_nested_literal(x: i64, q: *Inner) -> Outer
    ensure result.a.v == x + 1
    ensure result.p.v == q.v
    return Outer { a: Inner { v: x + 1 }, p: q }
end

fn true_default(x: i64) -> Outer
    ensure result.k == 7
    return Outer { a: Inner { v: x }, p: null }
end

fn true_spread(base: Pair, u: i64) -> Pair
    ensure result.owner == u
    ensure result.id == base.id
    return Pair { ...base, owner: u }
end

fn true_returned_name(o: Outer) -> Outer
    ensure result.a.v == o.a.v
    return o
end

fn true_written_before(c: *Pair, u: i64) -> Pair
    ensure result.owner == u + 1
    c.owner = u + 1
    return Pair { id: 0, owner: c.owner }
end

fn true_pointer_result(p: *Pair, u: i64) -> *Pair
    ensure result.owner == u
    p.owner = u
    return p
end

// a writer of an Inner cannot reach an Inner held by value in a parameter
fn true_value_hop(o: Outer, q: *Inner) -> i64
    ensure result == o.a.v
    bump(q)
    return o.a.v
end

// a call that writes nothing leaves the pointed-at Inner alone
fn true_pointer_hop_quiet(o: Outer) -> i64
    ensure result == o.p.v
    hello()
    return o.p.v
end

fn false_literal(user: i64) -> Pair
    ensure result.owner == user
    return Pair { id: user, owner: 1 }
end

// the spread comes last, so base.owner wins
fn false_spread_late(base: Pair, u: i64) -> Pair
    ensure result.owner == u
    return Pair { owner: u, ...base }
end

fn false_unguarded_ok(n: Pair, user: i64) -> Result<Pair>
    ensure result.owner == user
    return Ok(n)
end

// q may be o.p: the Inner behind the pointer is reachable by bump
fn false_pointer_hop(o: Outer, q: *Inner) -> i64
    ensure result == o.p.v
    bump(q)
    return o.p.v
end

fn false_pointer_result(p: *Pair, u: i64) -> *Pair
    ensure result.owner == u
    p.owner = u
    zap(p)
    return p
end

fn false_two_exits(c: bool, u: i64) -> Pair
    ensure result.owner == u
    if c
        return Pair { id: 0, owner: 0 }
    end
    return Pair { id: 0, owner: u }
end

fn main()
end
EOF

OUT=$("$BLITZC" "$TMP/r.blz" "$TMP/r.c" 2>&1) || fail "the fixture did not compile: $OUT"

verdicts() {   # verdicts <fn> → one C001/C002 per ensure of <fn>
    printf '%s\n' "$OUT" | grep -E "ensure .* in '$1'" | cut -d: -f1 | sort -u
}

for f in true_literal true_guarded_ok true_nested_literal true_default true_spread true_returned_name true_written_before true_pointer_result true_value_hop true_pointer_hop_quiet; do
    [ "$(verdicts "$f")" = "C001" ] || fail "$f: a provable ensure must be proven, got: $(verdicts "$f" | tr '\n' ' ')"
done
for f in false_literal false_spread_late false_unguarded_ok false_pointer_hop false_pointer_result false_two_exits; do
    [ "$(verdicts "$f")" = "C002" ] || fail "$f: a violable ensure must be a runtime check, got: $(verdicts "$f" | tr '\n' ' ')"
done
exit 0
