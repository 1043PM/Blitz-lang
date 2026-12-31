#!/usr/bin/env bash
# A fused chain link's closure `require` is judged at that link from the facts
# the links before it establish of the value the loop hands it (CV_chain_plan,
# CV_chain_name): what a filter's body gives wherever it may answer true — read
# by the body walk, so through its locals, guards, `if`/`else` and `match` —
# of every value it passes on; a map's `ensure`s and what its body returns, of
# the value it passes on (a new value, never the one it was handed); each
# closure's `require` of its operands. On a path that reaches the chain, a
# capture reads the value the path holds, so the caller's requires and the
# path's conditions about it hold in the chain too. `fold`'s accumulator is no element:
# no fact reaches it. A capture is read only where nothing the chain runs can
# write it; a field read through a pointer gives no fact
# (DEBT(cv-chain-written-facts)).
#
# Pinned both ways: each proven row (t_*) has a runtime neighbour (f_*) that is
# false on a named input, and the second half runs each false row there, where
# it must stop with the closure's own clause, and each proven row at its edges.
# r_* rows are true and stay runtime: the model cannot read what they rest on.
# A chain is one expression: `v.iter()` bound to a name is E_ITER, so no fact
# crosses statements.
#
# Needs the api_test shape: the subject is the verifier's verdict.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_contract_chain_facts.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
export BLITZ_HOME="$REPO"
unset BLITZ_VERIFY_STRICT
fail() { echo "FAIL: $*"; exit 1; }
command -v jq > /dev/null || fail "jq is required"

cat > rows.blz <<'BLZ'
const LIM: i64 = 3

fn is_pos(x: i64) -> bool
    return x > 0
end

struct Box
    v: i64
end

fn set_five(p: *i64) -> i64
    raw(p[0]) = 5
    return 0
end

// filter's predicate implies map's require
fn t_filter_map(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// false at v = [0]: x >= 0 does not give x > 0
fn f_filter_map(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x >= 0
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// two filters conjoin: each clause follows from one of them
fn t_filter_filter_map(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).filter(fn(x: i64) -> bool
        return x < 10
    end).map(fn(x: i64) -> i64
        require x > 0
        require x < 10
        return x
    end).sum()
end

// false at v = [9]
fn f_filter_filter_map(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).filter(fn(x: i64) -> bool
        return x < 10
    end).map(fn(x: i64) -> i64
        require x < 9
        return x
    end).sum()
end

// filter's fact is about the map's result it is handed
fn t_map_filter(v: *Vec<i64>) -> i64
    return v.iter().map(fn(x: i64) -> i64
        return x - 5
    end).filter(fn(y: i64) -> bool
        return y > 0
    end).map(fn(z: i64) -> i64
        require z > 0
        return z
    end).sum()
end

// false at v = [3]: the filter holds of the input, not of x - 5
fn f_map_filter(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        return x - 5
    end).map(fn(z: i64) -> i64
        require z > 0
        return z
    end).sum()
end

// a map's ensure about its result is a fact about the next value
fn t_map_ensure(v: *Vec<i64>) -> i64
    return v.iter().map(fn(x: i64) -> i64
        ensure result > 0
        return x * x + 1
    end).map(fn(y: i64) -> i64
        require y > 0
        return y
    end).sum()
end

// false at v = [0]: result >= 0 does not give y > 0
fn f_map_ensure(v: *Vec<i64>) -> i64
    return v.iter().map(fn(x: i64) -> i64
        ensure result >= 0
        return x * x
    end).map(fn(y: i64) -> i64
        require y > 0
        return y
    end).sum()
end

// an ensure relating the result to the operand, with the operand's require
fn t_map_relation(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        require x > 0
        ensure result > x
        return x + 1
    end).map(fn(y: i64) -> i64
        require y > 1
        return y
    end).sum()
end

// false at v = [1]
fn f_map_relation(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        require x > 0
        ensure result > x
        return x + 1
    end).map(fn(y: i64) -> i64
        require y > 2
        return y
    end).sum()
end

// the element fold is handed passed the filter
fn t_filter_fold(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).fold(0, fn(acc: i64, x: i64) -> i64
        require x > 0
        return acc + x
    end)
end

// false at v = [1]: the accumulator is no element (its first value is init)
fn f_filter_fold(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).fold(0, fn(acc: i64, x: i64) -> i64
        require acc > 0
        return acc + x
    end)
end

fn t_filter_any(v: *Vec<i64>) -> bool
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).any(fn(x: i64) -> bool
        require x > 0
        return x > 5
    end)
end

// false at v = [1]
fn f_filter_any(v: *Vec<i64>) -> bool
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).any(fn(x: i64) -> bool
        require x > 1
        return x > 5
    end)
end

fn t_filter_all(v: *Vec<i64>) -> bool
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).all(fn(x: i64) -> bool
        require x > 0
        return x < 5
    end)
end

// false at v = [1]
fn f_filter_all(v: *Vec<i64>) -> bool
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).all(fn(x: i64) -> bool
        require x > 1
        return x < 5
    end)
end

fn t_filter_for_each(v: *Vec<i64>)
    v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).for_each(fn(x: i64)
        require x > 0
        println(x)
    end)
end

// false at v = [1]
fn f_filter_for_each(v: *Vec<i64>)
    v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).for_each(fn(x: i64)
        require x > 1
        println(x)
    end)
end

// a `const` capture is one value at every call of the chain
fn t_const_capture(v: *Vec<i64>, k: i64) -> i64
    const lim: i64 = k * 2
    return v.iter().filter(fn(x: i64) -> bool
        return x > lim
    end).map(fn(x: i64) -> i64
        require x > lim
        return x
    end).sum()
end

// false at v = [3], k = 1 (lim = 2)
fn f_const_capture(v: *Vec<i64>, k: i64) -> i64
    const lim: i64 = k * 2
    return v.iter().filter(fn(x: i64) -> bool
        return x > lim
    end).map(fn(x: i64) -> i64
        require x > lim + 1
        return x
    end).sum()
end

// a `mut` capture is captured by reference: the second filter writes it
// between the first filter's read and map's. False at v = [1].
fn f_mut_capture(v: *Vec<i64>) -> i64
    mut lim: i64 = 0
    return v.iter().filter(fn(x: i64) -> bool
        return x > lim
    end).filter(fn(x: i64) -> bool
        lim = x + 1
        return true
    end).map(fn(x: i64) -> i64
        require x > lim
        return x
    end).sum()
end

// a parameter nothing in the chain writes, whose address is never taken
fn t_param_capture(v: *Vec<i64>, lim: i64) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > lim
    end).map(fn(x: i64) -> i64
        require x > lim
        return x
    end).sum()
end

// false at v = [3], lim = 2
fn f_param_capture(v: *Vec<i64>, lim: i64) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > lim
    end).map(fn(x: i64) -> i64
        require x > lim + 1
        return x
    end).sum()
end

// a `mut` local no closure of the chain writes
fn t_mut_unwritten(v: *Vec<i64>, k: i64) -> i64
    mut lim: i64 = 0
    if k > 0 lim = k end
    return v.iter().filter(fn(x: i64) -> bool
        return x > lim
    end).map(fn(x: i64) -> i64
        require x > lim
        return x
    end).sum()
end

// false at v = [2], k = 1
fn f_mut_unwritten(v: *Vec<i64>, k: i64) -> i64
    mut lim: i64 = 0
    if k > 0 lim = k end
    return v.iter().filter(fn(x: i64) -> bool
        return x > lim
    end).map(fn(x: i64) -> i64
        require x > lim + 1
        return x
    end).sum()
end

// a `const` whose address is handed out: runtime, though nothing writes it
fn r_lent(v: *Vec<i64>, k: i64) -> i64
    const lim: i64 = k
    const p: *i64 = &lim
    return v.iter().filter(fn(x: i64) -> bool
        return x > lim
    end).map(fn(x: i64) -> i64
        require x > lim
        return x
    end).sum()
end

// leading `return false` guards, then the answer
fn t_guards(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        if x < 0 return false end
        if x > 100 or x < 3 return false end
        return x != 7
    end).map(fn(x: i64) -> i64
        require x >= 3
        require x <= 100
        return x
    end).sum()
end

// false at v = [3]: a guard that answers true is not a fact
fn f_guards(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        if x < 0 return false end
        if x < 5 return true end
        return x > 10
    end).map(fn(x: i64) -> i64
        require x > 10
        return x
    end).sum()
end

// a guard that hands the parameter's address to a call: the return reads the
// value set_five wrote, not the element. False at v = [0 - 3].
fn f_param_written(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        if set_five(&x) < 0 return false end
        return x > 0
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// the predicate's own call writes the parameter before it is compared.
// False at v = [0 - 3].
fn f_return_writes(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return set_five(&x) == 0 and x > 0
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// a local the predicate declares reads as the value it was given
fn t_local(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        const y: i64 = x - 10
        return y > 0
    end).map(fn(x: i64) -> i64
        require x > 10
        return x
    end).sum()
end

// false at v = [10]
fn f_local(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        const y: i64 = x - 9
        return y > 0
    end).map(fn(x: i64) -> i64
        require x > 10
        return x
    end).sum()
end

// a `mut` local the predicate writes, straight-line
fn t_mut_local(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        mut y: i64 = x - 3
        y = y - 2
        return y > 0
    end).map(fn(x: i64) -> i64
        require x > 5
        return x
    end).sum()
end

// false at v = [6]
fn f_mut_local(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        mut y: i64 = x - 3
        y = y - 2
        return y > 0
    end).map(fn(x: i64) -> i64
        require x > 6
        return x
    end).sum()
end

// a negated condition
fn t_not(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return not (x <= 0)
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// false at v = [0]
fn f_not(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return not (x < 0)
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// an `if`/`else` that returns in both arms: only one may answer true
fn t_if_else(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        if x > 0
            return x < 10
        else
            return false
        end
    end).map(fn(x: i64) -> i64
        require x > 0
        require x < 10
        return x
    end).sum()
end

// false at v = [0 - 6]: both arms may answer true, and share nothing
fn f_if_else(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        if x > 0
            return x < 10
        else
            return x < 0 - 5
        end
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// a `match` whose one answering arm is a range
fn t_match(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        match x
            case 1 ..= 9 =>
                return true
            case _ =>
                return false
        end
    end).map(fn(x: i64) -> i64
        require x >= 1
        require x <= 9
        return x
    end).sum()
end

// false at v = [101]: the wildcard arm may answer true too
fn f_match(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        match x
            case 1 ..= 9 =>
                return true
            case _ =>
                return x > 100
        end
    end).map(fn(x: i64) -> i64
        require x <= 9
        return x
    end).sum()
end

// what a map's body returns is a fact about the value it passes on
fn t_map_body(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        return x - 5
    end).map(fn(z: i64) -> i64
        require z > 0 - 5
        return z
    end).sum()
end

// false at v = [1]
fn f_map_body(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        return x - 5
    end).map(fn(z: i64) -> i64
        require z > 0 - 4
        return z
    end).sum()
end

// an equality ensure with the input's bound
fn t_map_eq(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        ensure result == x + 1
        return x + 1
    end).map(fn(y: i64) -> i64
        require y > 1
        return y
    end).sum()
end

// false at v = [1]
fn f_map_eq(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        ensure result == x + 1
        return x + 1
    end).map(fn(y: i64) -> i64
        require y > 2
        return y
    end).sum()
end

// what the caller knows of a capture reaches the chain: its require
fn t_caller_cap(v: *Vec<i64>, lim: i64) -> i64
    require lim >= 0
    return v.iter().filter(fn(x: i64) -> bool
        return x > lim
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// false at v = [0], lim = -1
fn f_caller_cap(v: *Vec<i64>, lim: i64) -> i64
    require lim >= 0 - 1
    return v.iter().filter(fn(x: i64) -> bool
        return x > lim
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// and the path's condition at the chain
fn t_branch_cap(v: *Vec<i64>, k: i64) -> i64
    if k > 2
        return v.iter().filter(fn(x: i64) -> bool
            return x > k
        end).map(fn(x: i64) -> i64
            require x > 3
            return x
        end).sum()
    end
    return 0
end

// false at v = [4], k = 3
fn f_branch_cap(v: *Vec<i64>, k: i64) -> i64
    if k > 2
        return v.iter().filter(fn(x: i64) -> bool
            return x > k
        end).map(fn(x: i64) -> i64
            require x > 4
            return x
        end).sum()
    end
    return 0
end

// the prefix spelling of the head
fn t_prefix(v: *Vec<i64>) -> i64
    return Vec_iter<i64>(v).filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// false at v = [0]
fn f_prefix(v: *Vec<i64>) -> i64
    return Vec_iter<i64>(v).filter(fn(x: i64) -> bool
        return x > 0 - 1
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// the predicate calls a function: it gives no fact (true, but runtime)
fn r_calls(v: *Vec<i64>) -> i64
    return v.iter().filter(is_pos).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// a global the clauses read, in the caller's file
fn t_global(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > LIM
    end).map(fn(x: i64) -> i64
        require x > LIM
        return x
    end).sum()
end

// false at v = [4]
fn f_global(v: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > LIM
    end).map(fn(x: i64) -> i64
        require x > LIM + 1
        return x
    end).sum()
end

// a filter over the same Vec in another statement gives the next chain
// nothing. False at v = [0].
fn f_reiterated(v: *Vec<i64>) -> i64
    const n: i64 = v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).count()
    return n + v.iter().map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

// a chain inside a chain's closure is judged on its own facts
fn t_nested(v: *Vec<i64>, w: *Vec<i64>) -> i64
    return v.iter().map(fn(x: i64) -> i64
        return w.iter().filter(fn(y: i64) -> bool
            return y > 0
        end).map(fn(y: i64) -> i64
            require y > 0
            return y
        end).sum()
    end).sum()
end

// false at v = [1], w = [0]: the outer filter's fact is about x, not y
fn f_nested(v: *Vec<i64>, w: *Vec<i64>) -> i64
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        return w.iter().map(fn(y: i64) -> i64
            require y > 0
            return y
        end).sum()
    end).sum()
end

// the same chain twice, then a third whose filter is weaker: false at v = [0]
fn twice(v: *Vec<i64>) -> i64
    const a: i64 = v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
    const b: i64 = v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
    const c: i64 = v.iter().filter(fn(x: i64) -> bool
        return x >= 0
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
    return a + b + c
end

// a field of a by-value element read through no pointer
fn t_string(v: *Vec<string>) -> i64
    return v.iter().filter(fn(s: string) -> bool
        return s.length > 2
    end).map(fn(s: string) -> i64
        require s.length > 2
        return s.length
    end).sum()
end

// false at v = ["abc"]
fn f_string(v: *Vec<string>) -> i64
    return v.iter().filter(fn(s: string) -> bool
        return s.length > 2
    end).map(fn(s: string) -> i64
        require s.length > 3
        return s.length
    end).sum()
end

// a field read through a pointer gives no fact (DEBT(cv-chain-written-facts)):
// runtime, though nothing writes it
fn r_pointer(v: *Vec<*Box>) -> i64
    return v.iter().filter(fn(b: *Box) -> bool
        return b.v > 0
    end).map(fn(b: *Box) -> i64
        require b.v > 0
        return b.v
    end).sum()
end

// a field through a pointer: the second filter writes it. False at v = [Box{v: 1}].
fn f_pointer(v: *Vec<*Box>) -> i64
    return v.iter().filter(fn(b: *Box) -> bool
        return b.v > 0
    end).filter(fn(b: *Box) -> bool
        b.v = 0
        return true
    end).map(fn(b: *Box) -> i64
        require b.v > 0
        return b.v
    end).sum()
end
BLZ
{ cat rows.blz; printf 'fn main()\nend\n'; } > grid.blz
"$BLITZC" cert grid.blz > cert.json 2> cert.err || fail "grid.blz must certify: $(cat cert.err)"
row() {   # <caller> <fn> <predicate> <ordinal> <status>
    jq -e --arg c "$1" --arg f "$2" --arg p "$3" --argjson o "$4" --arg s "$5" \
        'any(.call_sites[]; .file == "grid.blz" and .caller == $c and .fn == $f and .predicate == $p and .ordinal == $o and .status == $s)' cert.json > /dev/null \
        || fail "missing: $1 | $2 | $3 | call $4 | $5
$(jq -c '.call_sites[] | select(.file == "grid.blz") | [.caller, .fn, .predicate, .ordinal, .status]' cert.json)"
}
row 't_filter_map' 'the closure passed to .map' 'x > 0' 1 proven
row 'f_filter_map' 'the closure passed to .map' 'x > 0' 1 runtime
row 't_filter_filter_map' 'the closure passed to .map' 'x > 0' 1 proven
row 't_filter_filter_map' 'the closure passed to .map' 'x < 10' 1 proven
row 'f_filter_filter_map' 'the closure passed to .map' 'x < 9' 1 runtime
row 't_map_filter' 'the closure passed to .map' 'z > 0' 1 proven
row 'f_map_filter' 'the closure passed to .map' 'z > 0' 1 runtime
row 't_map_ensure' 'the closure passed to .map' 'y > 0' 1 proven
row 'f_map_ensure' 'the closure passed to .map' 'y > 0' 1 runtime
row 't_map_relation' 'the closure passed to .map' 'y > 1' 1 proven
row 't_map_relation' 'the closure passed to .map' 'x > 0' 2 proven
row 'f_map_relation' 'the closure passed to .map' 'y > 2' 1 runtime
row 'f_map_relation' 'the closure passed to .map' 'x > 0' 2 proven
row 't_filter_fold' 'the closure passed to .fold' 'x > 0' 1 proven
row 'f_filter_fold' 'the closure passed to .fold' 'acc > 0' 1 runtime
row 't_filter_any' 'the closure passed to .any' 'x > 0' 1 proven
row 'f_filter_any' 'the closure passed to .any' 'x > 1' 1 runtime
row 't_filter_all' 'the closure passed to .all' 'x > 0' 1 proven
row 'f_filter_all' 'the closure passed to .all' 'x > 1' 1 runtime
row 't_filter_for_each' 'the closure passed to .for_each' 'x > 0' 1 proven
row 'f_filter_for_each' 'the closure passed to .for_each' 'x > 1' 1 runtime
row 't_const_capture' 'the closure passed to .map' 'x > lim' 1 proven
row 'f_const_capture' 'the closure passed to .map' 'x > lim + 1' 1 runtime
row 'f_mut_capture' 'the closure passed to .map' 'x > lim' 1 runtime
row 't_param_capture' 'the closure passed to .map' 'x > lim' 1 proven
row 'f_param_capture' 'the closure passed to .map' 'x > lim + 1' 1 runtime
row 't_mut_unwritten' 'the closure passed to .map' 'x > lim' 1 proven
row 'f_mut_unwritten' 'the closure passed to .map' 'x > lim + 1' 1 runtime
row 'r_lent' 'the closure passed to .map' 'x > lim' 1 runtime
row 't_guards' 'the closure passed to .map' 'x >= 3' 1 proven
row 't_guards' 'the closure passed to .map' 'x <= 100' 1 proven
row 'f_guards' 'the closure passed to .map' 'x > 10' 1 runtime
row 'f_param_written' 'the closure passed to .map' 'x > 0' 1 runtime
row 'f_return_writes' 'the closure passed to .map' 'x > 0' 1 runtime
row 't_local' 'the closure passed to .map' 'x > 10' 1 proven
row 'f_local' 'the closure passed to .map' 'x > 10' 1 runtime
row 't_mut_local' 'the closure passed to .map' 'x > 5' 1 proven
row 'f_mut_local' 'the closure passed to .map' 'x > 6' 1 runtime
row 't_not' 'the closure passed to .map' 'x > 0' 1 proven
row 'f_not' 'the closure passed to .map' 'x > 0' 1 runtime
row 't_if_else' 'the closure passed to .map' 'x > 0' 1 proven
row 't_if_else' 'the closure passed to .map' 'x < 10' 1 proven
row 'f_if_else' 'the closure passed to .map' 'x > 0' 1 runtime
row 't_match' 'the closure passed to .map' 'x >= 1' 1 proven
row 't_match' 'the closure passed to .map' 'x <= 9' 1 proven
row 'f_match' 'the closure passed to .map' 'x <= 9' 1 runtime
row 't_map_body' 'the closure passed to .map' 'z > 0 - 5' 1 proven
row 'f_map_body' 'the closure passed to .map' 'z > 0 - 4' 1 runtime
row 't_map_eq' 'the closure passed to .map' 'y > 1' 1 proven
row 'f_map_eq' 'the closure passed to .map' 'y > 2' 1 runtime
row 't_caller_cap' 'the closure passed to .map' 'x > 0' 1 proven
row 'f_caller_cap' 'the closure passed to .map' 'x > 0' 1 runtime
row 't_branch_cap' 'the closure passed to .map' 'x > 3' 1 proven
row 'f_branch_cap' 'the closure passed to .map' 'x > 4' 1 runtime
row 't_prefix' 'the closure passed to .map' 'x > 0' 1 proven
row 'f_prefix' 'the closure passed to .map' 'x > 0' 1 runtime
row 'r_calls' 'the closure passed to .map' 'x > 0' 1 runtime
row 't_global' 'the closure passed to .map' 'x > LIM' 1 proven
row 'f_global' 'the closure passed to .map' 'x > LIM + 1' 1 runtime
row 'f_reiterated' 'the closure passed to .map' 'x > 0' 1 runtime
row 'the closure passed to .map' 'the closure passed to .map' 'y > 0' 1 proven
row 'the closure passed to .map' 'the closure passed to .map' 'y > 0' 2 runtime
row 'twice' 'the closure passed to .map' 'x > 0' 1 proven
row 'twice' 'the closure passed to .map' 'x > 0' 2 proven
row 'twice' 'the closure passed to .map' 'x > 0' 3 runtime
row 't_string' 'the closure passed to .map' 's.length > 2' 1 proven
row 'f_string' 'the closure passed to .map' 's.length > 3' 1 runtime
row 'r_pointer' 'the closure passed to .map' 'b.v > 0' 1 runtime
row 'f_pointer' 'the closure passed to .map' 'b.v > 0' 1 runtime
[ "$(jq '[.call_sites[] | select(.file == "grid.blz")] | length' cert.json)" = 69 ] \
    || fail "every chain closure's require is one row: $(jq -c '.call_sites[] | select(.file == "grid.blz") | [.caller, .predicate, .status]' cert.json)"

# A chain is one expression: its head is no value a later statement continues.
cat > split.blz <<'BLZ'
fn split(v: *Vec<i64>) -> i64
    const it = v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end)
    return it.map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end

fn main()
end
BLZ
SPLIT=$("$BLITZC" verify split.blz 2>&1) && fail "a chain bound to a name must not compile: $SPLIT"
grep -q "E_ITER" <<< "$SPLIT" || fail "a chain bound to a name is E_ITER: $SPLIT"

# Every runtime row above whose clause can fail stops at its named input with
# the closure's own clause, and every proven row runs at its edges.
{ cat rows.blz; cat <<'BLZ'
test "f_filter_map at v = [0]" stops "precondition: x > 0 (0 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(0)
    println(f_filter_map(&v))
end

test "f_filter_filter_map at v = [9]" stops "precondition: x < 9 (9 < 9)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(9)
    println(f_filter_filter_map(&v))
end

test "f_map_filter at v = [3]" stops "precondition: z > 0 (-2 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(3)
    println(f_map_filter(&v))
end

test "f_map_ensure at v = [0]" stops "precondition: y > 0 (0 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(0)
    println(f_map_ensure(&v))
end

test "f_map_relation at v = [1]" stops "precondition: y > 2 (2 > 2)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    println(f_map_relation(&v))
end

test "f_filter_fold at v = [1]" stops "precondition: acc > 0 (0 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    println(f_filter_fold(&v))
end

test "f_filter_any at v = [1]" stops "precondition: x > 1 (1 > 1)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    println(f_filter_any(&v))
end

test "f_filter_all at v = [1]" stops "precondition: x > 1 (1 > 1)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    println(f_filter_all(&v))
end

test "f_filter_for_each at v = [1]" stops "precondition: x > 1 (1 > 1)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    f_filter_for_each(&v)
end

test "f_const_capture at v = [3], k = 1" stops "precondition: x > lim + 1 (3 > 3)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(3)
    println(f_const_capture(&v, 1))
end

test "f_mut_capture at v = [1]" stops "precondition: x > lim (1 > 2)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    println(f_mut_capture(&v))
end

test "f_param_capture at v = [3], lim = 2" stops "precondition: x > lim + 1 (3 > 3)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(3)
    println(f_param_capture(&v, 2))
end

test "f_mut_unwritten at v = [2], k = 1" stops "precondition: x > lim + 1 (2 > 2)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(2)
    println(f_mut_unwritten(&v, 1))
end

test "f_guards at v = [3]" stops "precondition: x > 10 (3 > 10)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(3)
    println(f_guards(&v))
end

test "f_param_written at v = [-3]" stops "precondition: x > 0 (-3 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(0 - 3)
    println(f_param_written(&v))
end

test "f_return_writes at v = [-3]" stops "precondition: x > 0 (-3 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(0 - 3)
    println(f_return_writes(&v))
end

test "f_local at v = [10]" stops "precondition: x > 10 (10 > 10)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(10)
    println(f_local(&v))
end

test "f_mut_local at v = [6]" stops "precondition: x > 6 (6 > 6)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(6)
    println(f_mut_local(&v))
end

test "f_not at v = [0]" stops "precondition: x > 0 (0 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(0)
    println(f_not(&v))
end

test "f_if_else at v = [-6]" stops "precondition: x > 0 (-6 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(0 - 6)
    println(f_if_else(&v))
end

test "f_match at v = [101]" stops "precondition: x <= 9 (101 <= 9)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(101)
    println(f_match(&v))
end

test "f_map_body at v = [1]" stops "precondition: z > 0 - 4 (-4 > -4)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    println(f_map_body(&v))
end

test "f_map_eq at v = [1]" stops "precondition: y > 2 (2 > 2)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    println(f_map_eq(&v))
end

test "f_caller_cap at v = [0], lim = -1" stops "precondition: x > 0 (0 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(0)
    println(f_caller_cap(&v, 0 - 1))
end

test "f_branch_cap at v = [4], k = 3" stops "precondition: x > 4 (4 > 4)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(4)
    println(f_branch_cap(&v, 3))
end

test "f_prefix at v = [0]" stops "precondition: x > 0 (0 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(0)
    println(f_prefix(&v))
end

test "f_global at v = [4]" stops "precondition: x > LIM + 1 (4 > 4)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(4)
    println(f_global(&v))
end

test "f_reiterated at v = [0]" stops "precondition: x > 0 (0 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(0)
    println(f_reiterated(&v))
end

test "twice at v = [0]" stops "precondition: x > 0 (0 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(0)
    println(twice(&v))
end

test "f_nested at v = [1], w = [0]" stops "precondition: y > 0 (0 > 0)"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    mut w: Vec<i64> = Vec.new(ambient, 4)
    w.push(0)
    println(f_nested(&v, &w))
end

test "f_string at v = [abc]" stops "precondition: s.length > 3 (3 > 3)"
    mut v: Vec<string> = Vec.new(ambient, 4)
    v.push("abc")
    println(f_string(&v))
end

test "f_pointer at v = [Box { v: 1 }]" stops "precondition: b.v > 0 (0 > 0)"
    mut v: Vec<*Box> = Vec.new(ambient, 4)
    v.push(alloc Box { v: 1 })
    println(f_pointer(&v))
end

test "proven and runtime-true rows at their edges"
    mut v: Vec<i64> = Vec.new(ambient, 8)
    v.push(0 - 3)
    v.push(0)
    v.push(1)
    v.push(3)
    v.push(9)
    v.push(10)
    v.push(50)
    v.push(101)
    println(t_filter_map(&v))
    println(t_filter_filter_map(&v))
    println(t_map_filter(&v))
    println(t_map_ensure(&v))
    println(t_map_relation(&v))
    println(t_filter_fold(&v))
    println(t_filter_any(&v))
    println(t_filter_all(&v))
    t_filter_for_each(&v)
    println(t_const_capture(&v, 1))
    println(t_param_capture(&v, 3))
    println(t_mut_unwritten(&v, 3))
    println(t_mut_unwritten(&v, 0))
    println(r_lent(&v, 3))
    println(t_guards(&v))
    println(t_prefix(&v))
    println(t_local(&v))
    println(t_caller_cap(&v, 0))
    println(t_caller_cap(&v, 9))
    println(t_branch_cap(&v, 3))
    println(t_branch_cap(&v, 1))
    println(t_map_body(&v))
    println(t_map_eq(&v))
    println(t_mut_local(&v))
    println(t_not(&v))
    println(t_if_else(&v))
    println(t_match(&v))
    println(r_calls(&v))
    println(t_global(&v))
    println(t_nested(&v, &v))
    mut p: Vec<i64> = Vec.new(ambient, 4)
    p.push(1)
    p.push(7)
    println(twice(&p))
    mut s: Vec<string> = Vec.new(ambient, 4)
    s.push("ab")
    s.push("abc")
    println(t_string(&s))
    mut b: Vec<*Box> = Vec.new(ambient, 4)
    b.push(alloc Box { v: 0 })
    b.push(alloc Box { v: 2 })
    println(r_pointer(&b))
end
BLZ
} > run.blz
RUN=$("$REPO/blitz.sh" test run.blz 2>&1) || fail "every row must behave at its input: $RUN"
grep -qxF "test result: ok. 33 passed; 0 failed" <<< "$RUN" || fail "every row must behave at its input: $RUN"

echo "PASS: api_test_contract_chain_facts"
exit 0
