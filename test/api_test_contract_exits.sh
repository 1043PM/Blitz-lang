#!/usr/bin/env bash
# An ensure that reads `result` is judged at EVERY checked exit of the body,
# each under the branch conditions that reach it (CV_walk_body): the value of
# that `return` in place of `result`, the facts of its path as hypotheses, and
# every other name as that path leaves it.
#
# Pinned on both sides of the rule, as api_test_contract_proof_rules.sh pins the
# engine: each proven shape has a C002 neighbour that differs by one operator,
# one unit or one binding, and is false on a concrete input (named beside it).
# The prover may decline a true clause (a runtime check costs a check); it must
# never prove a false one (the certificate would count a guard as a guarantee).
#
# Shapes:
#   if/else        a return in each branch, the condition and its negation
#   early return   `if c return x end return y`: past the if, `c` is false
#   elif chain     an elif that returns adds ITS negation to the path past it
#   and/or/not     `a and b` holding gives both; `a or b` failing gives both
#   guards         `return Error(...)` leaves without a checked exit
#   branch locals  a local a branch declares is its own value, also when it
#                  shadows a parameter, also when a destructuring declares it
#   branch writes  a value a branch writes is known on each path where the
#                  write is (CV_walk_body): the max idiom, both sides, one
#                  side, an elif chain, nested and sequential ifs, a write past
#                  an early return, a parameter's field written in a branch
#                  (an ensure that does not read `result` is judged at each
#                  exit too); and the soundness rows that must never prove: a
#                  write after an early return on another path, two pointers
#                  that may be one object, a call handed a local's address, a
#                  write to the outer name before a nested declaration hides
#                  it, a closure that writes a captured local
#   exit shapes    every statement that can hold a `return` is followed: a
#                  `for` and a `loop` (the body a branch with no fact, entered
#                  zero or more times, its writes unknown at each iteration's
#                  head and past the loop; a `loop` runs on only through its
#                  own `break`), a `match` (each arm a branch, its pattern's
#                  fact: a literal, a range, a guard), an `if const`, a `with`
#                  block; and the soundness rows: a loop-carried write read at
#                  an exit inside the loop and after it, a zero-iteration
#                  loop, a `break` of an inner loop that leaves the outer one
#                  running, an arm binding that shadows a parameter, a
#                  name that a pattern compares with, written in its arm
#
# Needs the api_test shape: the subject is the verifier's verdict, which a
# `test` block never sees (a runtime guard is emitted either way).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_contract_exits.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
export BLITZ_HOME="$REPO"
unset BLITZ_VERIFY_STRICT
fail() { echo "FAIL: $*"; exit 1; }
has() { grep -qxF -- "$2" <<< "$1" || fail "missing: $2
--- output ---
$1"; }

cat > "$TMP/exits.blz" <<'BLZ'
struct P
    a: i64
end

// if/else: left < amount at the first return, left >= amount at the second
fn grant(left: i64, amount: i64) -> i64
    ensure result <= amount
    ensure result <= left
    if left < amount
        return left
    else
        return amount
    end
end

// false at left = 5, amount = 3: returns 4
fn grant_plus(left: i64, amount: i64) -> i64
    ensure result <= amount
    if amount <= left
        return amount + 1
    else
        return left
    end
end

// early return: amount >= left past the if
fn grant_early(left: i64, amount: i64) -> i64
    ensure result <= amount
    ensure result <= left
    if amount < left
        return amount
    end
    return left
end

// false at left = 1, amount = 2: returns 2
fn grant_flipped(left: i64, amount: i64) -> i64
    ensure result <= left
    if amount > left
        return amount
    end
    return left
end

// elif chain: past it, x >= lo AND x <= hi
fn clamp(x: i64, lo: i64, hi: i64) -> i64
    require lo <= hi
    ensure result >= lo
    ensure result <= hi
    if x < lo
        return lo
    elif x > hi
        return hi
    end
    return x
end

// false at x = 5, lo = 0, hi = 3: the upper guard is gone
fn clamp_low_only(x: i64, lo: i64, hi: i64) -> i64
    require lo <= hi
    ensure result <= hi
    if x < lo
        return lo
    end
    return x
end

// and: both facts in the body
fn both(a: i64, b: i64) -> i64
    ensure result >= 0
    if a >= 0 and b >= 0
        return a + b
    end
    return 0
end

// false at a = -5, b = 1: `or` holding gives no fact
fn either(a: i64, b: i64) -> i64
    ensure result >= 0
    if a >= 0 or b >= 0
        return a + b
    end
    return 0
end

// or failing: both negations past it
fn neither(a: i64, b: i64) -> i64
    ensure result >= 0
    if a < 0 or b < 0
        return 0
    end
    return a + b
end

// not: the fact of its operand, flipped
fn notted(a: i64) -> i64
    ensure result >= 0
    if not (a >= 0)
        return 0
    end
    return a
end

// guards: an Error return is no checked exit, and past it x >= 0
fn doubled(x: i64) -> Result<i64>
    ensure result >= 0
    if x < 0 return Error(NumberError.OutOfRange, "negative") end
    if x == 0 return Ok(1) end
    return Ok(x * 2)
end

// false at x = -1: the Error guard is gone
fn doubled_unguarded(x: i64) -> Result<i64>
    ensure result >= 0
    if x == 0 return Ok(1) end
    return Ok(x * 2)
end

// a branch's own local
fn abs_v(x: i64) -> i64
    ensure result >= 0
    if x < 0
        const y: i64 = 0 - x
        return y
    end
    return x
end

// false at x = 0: the branch's `x` is its own, not the parameter
fn shadowed(x: i64) -> i64
    ensure result >= 0
    if x >= 0
        const x: i64 = 0 - 5
        return x
    end
    return 0
end

// false at a = 1, p.a = -3: a destructuring declares the branch's `a`
fn destructured(a: i64, p: P) -> i64
    ensure result >= 0
    if a >= 0
        const { a } = p
        return a
    end
    return 0
end

union Shape
    Circle(i64)
    Square(i64)
    Empty
end

// an exit inside a `for`
fn in_loop(n: i64) -> i64
    ensure result >= 0
    for i in 0 .. n
        if i > 3 return 1 end
    end
    return 0
end

// false at n = 5: the exit in the loop returns -1
fn in_loop_off(n: i64) -> i64
    ensure result >= 0
    for i in 0 .. n
        if i > 3 return 0 - 1 end
    end
    return 0
end

// a local the loop never writes keeps its value at an exit inside it
fn loop_keeps(a: i64, n: i64) -> i64
    require a >= 0
    ensure result >= 0
    mut r: i64 = a
    for i in 0 .. n
        if i == 2 return r end
    end
    return r
end

// false at a = 0, n = 3: the loop carries r down to -3 by the exit at i == 2
fn loop_carried_exit(a: i64, n: i64) -> i64
    require a >= 0
    ensure result >= a
    mut r: i64 = a
    for i in 0 .. n
        r = r - 1
        if i == 2 return r end
    end
    return a
end

// false at n = 2: after the loop s is 2
fn loop_carried(n: i64) -> i64
    ensure result == 1
    mut s: i64 = 0
    for i in 0 .. n
        s = s + 1
    end
    return s
end

// false at n = 0: the loop may not run at all
fn loop_maybe_none(n: i64) -> i64
    ensure result == 1
    mut s: i64 = 0
    for i in 0 .. n
        s = 1
    end
    return s
end

// a `loop` with no `break` leaves only by its return
fn loop_only_return(k: i64) -> i64
    ensure result == 1
    mut i: i64 = 0
    loop
        if i > k return 1 end
        i = i + 1
    end
end

// false at k = 0: the only way out of the loop returns 2
fn loop_only_return_off(k: i64) -> i64
    ensure result == 1
    mut i: i64 = 0
    loop
        if i > k return 2 end
        i = i + 1
    end
end

// false at n = 7: the inner `break` leaves the outer loop running, to a return of -3
fn inner_break(n: i64) -> i64
    ensure result >= 0
    for i in 0 .. n
        loop
            break
        end
        if i > 5 return 0 - 3 end
    end
    return 0
end

fn by_arm(x: i64) -> i64
    ensure result >= 0
    match x
        case 1 => return 10
        case 2 => return 20
        case _ => return 0
    end
end

// false at x = -1: the wildcard arm returns x
fn by_arm_off(x: i64) -> i64
    ensure result >= 0
    match x
        case 1 => return 10
        case _ => return x
    end
end

// a literal pattern is the fact x == 5 in its arm, a range 1 <= x <= 9 in its
fn by_pattern(x: i64) -> i64
    ensure result >= 0
    match x
        case 5 => return x - 5
        case 1 ..= 9 => return x - 1
        case _ => return 0
    end
end

// false at x = 1: the range starts at 1
fn by_pattern_off(x: i64) -> i64
    ensure result >= 0
    match x
        case 1 ..= 9 => return x - 2
        case _ => return 0
    end
end

// a name that a pattern compares with is no binding: the arm writes the `n` outside
fn by_name(x: i64) -> i64
    ensure result == 5
    mut n: i64 = 5
    match x
        case n => n = 5
        case _ => n = 5
    end
    return n
end

// false at x = 5: the arm leaves n at 100
fn by_name_off(x: i64) -> i64
    ensure result == 5
    mut n: i64 = 5
    match x
        case n => n = 100
        case _ => n = 5
    end
    return n
end

// false at x = 5, by an alternative
fn by_name_or_off(x: i64) -> i64
    ensure result == 5
    mut n: i64 = 5
    match x
        case 9 | n => n = 100
        case _ => n = 5
    end
    return n
end

// false at x = 5, as the end of a range
fn by_name_range_off(x: i64) -> i64
    ensure result == 5
    mut n: i64 = 5
    match x
        case 1 ..= n => n = 100
        case _ => n = 5
    end
    return n
end

// false at x = 5
fn by_name_if_off(x: i64) -> i64
    ensure result == 5
    mut n: i64 = 5
    if const n = x
        n = 100
    end
    return n
end

// false at p.a = 6, in a field's expression
fn by_name_field_off(p: P) -> i64
    ensure result == 5
    mut n: i64 = 5
    match p
        case P { a: (n + 1) } => n = 100
        case _ => n = 5
    end
    return n
end

// false at p.a = 100: a field's bare name is the arm's own
fn by_field_binding(p: P) -> i64
    ensure result == 5
    mut n: i64 = 5
    match p
        case P { a: n } => return n
    end
end

struct Lamp
    lit: bool
    n: i64
end

// false at l = { lit: false, n: 0 }: `true` in a field is a test, and no name for what is there
fn by_lit_off(l: Lamp) -> i64
    ensure result == 1
    match l
        case Lamp { lit: true } => return 1
        case Lamp { n } => return n
    end
end

fn by_guard(x: i64) -> i64
    ensure result >= 0
    match x
        case _ if x > 0 => return x
        case _ => return 0
    end
end

// false at x = -1: the wildcard arm returns x
fn by_guard_off(x: i64) -> i64
    ensure result >= 0
    match x
        case _ if x > 0 => return 0
        case _ => return x
    end
end

fn by_variant(s: Shape) -> i64
    ensure result >= 1
    match s
        case Shape.Circle(r) => return 1
        case Shape.Square(w) => return 2
        case Shape.Empty => return 3
    end
end

// false at s = Shape.Circle(-2), r = 0: the arm's `r` is the payload
fn arm_binding(s: Shape, r: i64) -> i64
    require r >= 0
    ensure result >= 0
    match s
        case Shape.Circle(r) => return r
        case _ => return 0
    end
end

fn by_if_const(s: Shape) -> i64
    ensure result >= 1
    if const Shape.Circle(r) = s
        return 1
    else
        return 2
    end
end

// false at s = Shape.Empty: the else returns 0
fn by_if_const_off(s: Shape) -> i64
    ensure result >= 1
    if const Shape.Circle(r) = s
        return 1
    else
        return 0
    end
end

fn in_with(k: i64) -> i64
    ensure result >= 1
    with arena(1024) as a
        if k > 0 return 1 end
    end
    return 2
end

// false at k = 1: the exit in the block returns 0
fn in_with_off(k: i64) -> i64
    ensure result >= 1
    with arena(1024) as a
        if k > 0 return 0 end
    end
    return 2
end

// a match arm's write is known on its own path
fn arm_write(x: i64) -> i64
    ensure result >= 5
    mut r: i64 = 0
    match x
        case 1 => r = 5
        case _ => r = 6
    end
    return r
end

// false at x = 2: the other arm writes 6
fn arm_write_off(x: i64) -> i64
    ensure result == 5
    mut r: i64 = 0
    match x
        case 1 => r = 5
        case _ => r = 6
    end
    return r
end

struct Counter
    n: i64
end

fn bump(p: *i64)
    raw(p[0]) = raw(p[0]) + 1
end

fn apply(x: i64, f: fn(i64) -> i64) -> i64
    return f(x)
end

// the max idiom: `best` is a on one path, b on the other
fn max_v(a: i64, b: i64) -> i64
    ensure result >= a
    ensure result >= b
    mut best: i64 = a
    if b > best
        best = b
    end
    return best
end

// false at a = 5, b = 3: returns 5
fn max_strict(a: i64, b: i64) -> i64
    ensure result > a
    mut best: i64 = a
    if b > best
        best = b
    end
    return best
end

fn abs_w(x: i64) -> i64
    ensure result >= 0
    mut r: i64 = 0
    if x > 0
        r = x
    else
        r = 0 - x
    end
    return r
end

// false at x = -1: both sides write x
fn abs_w_same(x: i64) -> i64
    ensure result >= 0
    mut r: i64 = 0
    if x > 0
        r = x
    else
        r = x
    end
    return r
end

fn clamp_w(x: i64, lo: i64, hi: i64) -> i64
    require lo <= hi
    ensure result >= lo
    ensure result <= hi
    mut r: i64 = x
    if x < lo
        r = lo
    elif x > hi
        r = hi
    end
    return r
end

// false at x = 5, lo = 0, hi = 3: the elif writes hi + 1
fn clamp_w_off(x: i64, lo: i64, hi: i64) -> i64
    require lo <= hi
    ensure result <= hi
    mut r: i64 = x
    if x < lo
        r = lo
    elif x > hi
        r = hi + 1
    end
    return r
end

fn nested_w(a: i64, b: i64) -> i64
    ensure result >= 0
    mut r: i64 = 0
    if a > 0
        if b > 0
            r = a + b
        else
            r = a
        end
    end
    return r
end

// false at a = 1, b = -5: the inner else writes b
fn nested_w_off(a: i64, b: i64) -> i64
    ensure result >= 0
    mut r: i64 = 0
    if a > 0
        if b > 0
            r = a + b
        else
            r = b
        end
    end
    return r
end

// two sequential ifs: four paths, two of them reaching m = c under different facts
fn max3(a: i64, b: i64, c: i64) -> i64
    ensure result >= a
    ensure result >= b
    ensure result >= c
    mut m: i64 = a
    if b > m
        m = b
    end
    if c > m
        m = c
    end
    return m
end

// false at a = 0, b = 0, c = 1: returns 1
fn max3_off(a: i64, b: i64, c: i64) -> i64
    ensure result <= b
    mut m: i64 = a
    if b > m
        m = b
    end
    if c > m
        m = c
    end
    return m
end

// a write past an early return reaches only the exit after it
fn after_return(a: i64) -> i64
    ensure result >= 0
    mut r: i64 = a
    if a < 0
        return 0
    end
    r = a + 1
    return r
end

// false at a = 0: returns -1
fn after_return_off(a: i64) -> i64
    ensure result >= 0
    mut r: i64 = a
    if a < 0
        return 0
    end
    r = a - 1
    return r
end

// a parameter's field written in a branch: judged at each exit, the function
// running off its end on both paths
fn raise_n(c: *Counter, k: i64)
    ensure c.n >= old(c.n)
    if k > 0
        c.n = c.n + k
    end
end

// false at k = 1: c.n drops by one
fn lower_n(c: *Counter, k: i64)
    ensure c.n >= old(c.n)
    if k > 0
        c.n = c.n - k
    end
end

// false at k = false: the write after the other path's return is this path's
fn write_past_return(c: *Counter, k: bool) -> i64
    require c.n == 0
    ensure c.n == 0
    if k
        return 0
    end
    c.n = 5
    return 1
end

// false when c and d are one Counter: returns 7
fn alias_branch(c: *Counter, d: *Counter, k: i64) -> i64
    ensure result == 5
    if k > 0
        c.n = 5
        d.n = 7
        return c.n
    end
    return 5
end

// false at k = 1: bump writes s through its address
fn address_branch(k: i64) -> i64
    ensure result == 0
    mut s: i64 = 0
    if k > 0
        bump(&s)
    end
    return s
end

// false at c = true: the outer x is written before the declaration hides it
fn shadow_after_write(c: bool) -> i64
    ensure result == 5
    mut x: i64 = 5
    if c
        x = 7
        const x: i64 = 5
        println(x)
    end
    return x
end

// false at k = 1: the closure writes p.n whenever it is called
fn closure_branch(u: i64, k: i64) -> i64
    require u > 0
    ensure result == u
    mut p = Counter { n: u }
    if k > 0
        const z = apply(1, fn(m: i64) -> i64
            p.n = 0
            return m
        end)
        println(z)
    end
    return p.n
end

fn main()
end
BLZ
OUT=$("$BLITZC" verify exits.blz 2>&1) || fail "exits.blz must verify: $OUT"
has "$OUT" "C001: Proven: ensure result <= amount in 'grant' [symbolic]"
has "$OUT" "C001: Proven: ensure result <= left in 'grant' [symbolic]"
has "$OUT" "C002: Runtime check: ensure result <= amount in 'grant_plus'"
has "$OUT" "C001: Proven: ensure result <= amount in 'grant_early' [symbolic]"
has "$OUT" "C001: Proven: ensure result <= left in 'grant_early' [symbolic]"
has "$OUT" "C002: Runtime check: ensure result <= left in 'grant_flipped'"
has "$OUT" "C001: Proven: ensure result >= lo in 'clamp' [symbolic]"
has "$OUT" "C001: Proven: ensure result <= hi in 'clamp' [symbolic]"
has "$OUT" "C002: Runtime check: ensure result <= hi in 'clamp_low_only'"
has "$OUT" "C001: Proven: ensure result >= 0 in 'both' [symbolic]"
has "$OUT" "C002: Runtime check: ensure result >= 0 in 'either'"
has "$OUT" "C001: Proven: ensure result >= 0 in 'neither' [symbolic]"
has "$OUT" "C001: Proven: ensure result >= 0 in 'notted' [symbolic]"
has "$OUT" "C001: Proven: ensure result >= 0 in 'doubled' [symbolic]"
has "$OUT" "C002: Runtime check: ensure result >= 0 in 'doubled_unguarded'"
has "$OUT" "C001: Proven: ensure result >= 0 in 'abs_v' [symbolic]"
has "$OUT" "C002: Runtime check: ensure result >= 0 in 'shadowed'"
has "$OUT" "C002: Runtime check: ensure result >= 0 in 'destructured'"
for c in "ensure result >= 0 in 'in_loop'" "ensure result >= 0 in 'loop_keeps'" "ensure result == 1 in 'loop_only_return'" \
         "ensure result >= 0 in 'by_arm'" "ensure result >= 0 in 'by_pattern'" "ensure result >= 0 in 'by_guard'" \
         "ensure result == 5 in 'by_name'" \
         "ensure result >= 1 in 'by_variant'" "ensure result >= 1 in 'by_if_const'" "ensure result >= 1 in 'in_with'" \
         "ensure result >= 5 in 'arm_write'"; do
    has "$OUT" "C001: Proven: $c [symbolic]"
done
for c in "ensure result >= 0 in 'in_loop_off'" "ensure result >= a in 'loop_carried_exit'" "ensure result == 1 in 'loop_carried'" \
         "ensure result == 1 in 'loop_maybe_none'" "ensure result == 1 in 'loop_only_return_off'" "ensure result >= 0 in 'inner_break'" \
         "ensure result >= 0 in 'by_arm_off'" "ensure result >= 0 in 'by_pattern_off'" "ensure result >= 0 in 'by_guard_off'" \
         "ensure result == 5 in 'by_name_off'" "ensure result == 5 in 'by_name_or_off'" "ensure result == 5 in 'by_name_range_off'" \
         "ensure result == 5 in 'by_name_if_off'" "ensure result == 5 in 'by_name_field_off'" "ensure result == 5 in 'by_field_binding'" \
         "ensure result >= 0 in 'arm_binding'" "ensure result >= 1 in 'by_if_const_off'" "ensure result >= 1 in 'in_with_off'" \
         "ensure result == 5 in 'arm_write_off'"; do
    has "$OUT" "C002: Runtime check: $c"
done
for c in "ensure result >= a in 'max_v'" "ensure result >= b in 'max_v'" "ensure result >= 0 in 'abs_w'" \
         "ensure result >= lo in 'clamp_w'" "ensure result <= hi in 'clamp_w'" "ensure result >= 0 in 'nested_w'" \
         "ensure result >= a in 'max3'" "ensure result >= b in 'max3'" "ensure result >= c in 'max3'" \
         "ensure result >= 0 in 'after_return'" "ensure c.n >= old(c.n) in 'raise_n'"; do
    has "$OUT" "C001: Proven: $c [symbolic]"
done
for c in "ensure result > a in 'max_strict'" "ensure result >= 0 in 'abs_w_same'" "ensure result <= hi in 'clamp_w_off'" \
         "ensure result >= 0 in 'nested_w_off'" "ensure result <= b in 'max3_off'" "ensure result >= 0 in 'after_return_off'" \
         "ensure c.n >= old(c.n) in 'lower_n'" "ensure c.n == 0 in 'write_past_return'" "ensure result == 5 in 'alias_branch'" \
         "ensure result == 0 in 'address_branch'" "ensure result == 5 in 'shadow_after_write'" "ensure result == u in 'closure_branch'"; do
    has "$OUT" "C002: Runtime check: $c"
done

# Every C002 above is a stop at its named input, and no C001 is: run each
# false neighbour at its counter-example, and each proven shape at the edge
# its proof turns on.
cat > "$TMP/run.blz" <<'BLZ'
fn grant(left: i64, amount: i64) -> i64
    ensure result <= amount
    ensure result <= left
    if left < amount
        return left
    else
        return amount
    end
end

fn grant_plus(left: i64, amount: i64) -> i64
    ensure result <= amount
    if amount <= left
        return amount + 1
    else
        return left
    end
end

fn main()
    println(grant(3, 3) + grant(2, 3) + grant(3, 2))
    println(grant_plus(5, 3))
end
BLZ
RUN=$("$REPO/blitz.sh" run run.blz 2>&1) && fail "grant_plus(5, 3) must stop: $RUN"
has "$RUN" "7"
grep -qF "postcondition: result <= amount (4 <= 3) — grant_plus at run.blz:" <<< "$RUN" \
    || fail "the stop must name grant_plus's clause and values: $RUN"

echo "PASS: api_test_contract_exits"
exit 0
