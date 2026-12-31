#!/usr/bin/env bash
# A closure literal's `require` is judged where it is called (CV_collect_bindings,
# CV_call_obligations): at each call a higher-order function makes through the
# parameter the literal is bound to, on that body's paths, one row per literal
# a call site passes, named by the instance (`the closure passed to <h> by
# <caller>, call <n>`); at a `spawn` for a spawned literal; at a fused chain's
# link from the links before it (api_test_contract_chain_facts.sh holds that
# grid; the chain row here is its one call-site-identity check).
#
# Pinned both ways, as api_test_contract_path_sites.sh pins call sites: each
# proven row (t_*, and the safe literal of two_literals) has a runtime
# neighbour that is false on a named input, and the second half runs each
# false row there, where it must stop with the literal's own clause, and each
# proven one at its edge. Soundness rows that must stay runtime: a capture read
# in a clause, a `mut` capture the literal writes by reference, a global of the
# same name in another module, the second literal bound to one parameter, a
# nested literal holding a weaker fact. A parameter named like a function hides it: its calls are
# judged against the literals, never the function's clause. A function called
# twice with different literals gives each literal its own identity, which an
# edit above the calls leaves as it is.
#
# Needs the api_test shape: the subject is the verifier's verdict.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_contract_closure_sites.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
export BLITZ_HOME="$REPO"
unset BLITZ_VERIFY_STRICT
fail() { echo "FAIL: $*"; exit 1; }
command -v jq > /dev/null || fail "jq is required"

mkdir hofmod
cat > hofmod/hof.blz <<'BLZ'
const LIM: i64 = 100

// calls f on a value its own require bounds by this file's LIM
pub fn apply_lim(x: i64, f: fn(i64) -> i64) -> i64
    require x > LIM
    return f(x)
end
BLZ
cat > rows.blz <<'BLZ'
import "hofmod/hof.blz"

const LIM: i64 = 200

fn apply_pos(x: i64, f: fn(i64) -> i64) -> i64
    require x > 0
    return f(x)
end

fn apply_any(x: i64, f: fn(i64) -> i64) -> i64
    return f(x)
end

fn apply_twice(x: i64, f: fn(i64) -> i64) -> i64
    require x > 0
    return f(x) + f(x)
end

fn local_lim(x: i64, f: fn(i64) -> i64) -> i64
    require x > LIM
    return f(x)
end

fn apply(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end

// a call through f inside a literal nested in twice_pos: judged in the
// literal's model, which holds y > 0
fn twice_pos(x: i64, f: fn(i64) -> i64) -> i64
    return apply(x, fn(y: i64) -> i64
        require y > 0
        return f(y)
    end)
end

// false at x = 0: the nested literal holds y >= 0 only
fn twice_nonneg(x: i64, f: fn(i64) -> i64) -> i64
    return apply(x, fn(y: i64) -> i64
        require y >= 0
        return f(y)
    end)
end

// a parameter named like a function hides it: f(x) calls the literal
fn need_big(x: i64) -> i64
    require x > 1000
    return x
end

fn shadow(x: i64, need_big: fn(i64) -> i64) -> i64
    require x > 0
    return need_big(x)
end

fn t_operand(a: i64) -> i64
    // apply_pos holds x > 0 at f(x)
    return apply_pos(a, fn(n: i64) -> i64
        require n > 0
        return n
    end)
end

fn f_operand(a: i64) -> i64
    // false at a = 0: apply_any knows nothing of x
    return apply_any(a, fn(n: i64) -> i64
        require n > 0
        return n
    end)
end

fn two_literals(a: i64) -> i64
    // one literal's clause follows from x > 0, the other's (n > 5) does not:
    // false at a = 1
    const s = apply_pos(a, fn(n: i64) -> i64
        require n > 0
        return n
    end)
    const t = apply_pos(a, fn(n: i64) -> i64
        require n > 5
        return n
    end)
    return s + t
end

fn captured(a: i64, lim: i64) -> i64
    // reads the capture lim, which apply_pos's model does not hold: false at a = 1, lim = 3
    return apply_pos(a, fn(n: i64) -> i64
        require n > lim
        return n
    end)
end

fn mut_captured(a: i64) -> i64
    // the literal writes the lim it captures by reference: false at a = 1,
    // on the second call apply_twice makes (lim is 1 then)
    mut lim: i64 = 0
    return apply_twice(a, fn(n: i64) -> i64
        require n > lim
        lim = n
        return n
    end)
end

fn same_file_global(a: i64) -> i64
    // local_lim holds x > LIM, this file's LIM, which the clause reads
    return local_lim(a, fn(n: i64) -> i64
        require n > LIM
        return n
    end)
end

fn other_file_global(a: i64) -> i64
    // apply_lim holds x > LIM of hof.blz (100); this clause reads this
    // file's LIM (200): false at a = 150
    return apply_lim(a, fn(n: i64) -> i64
        require n > LIM
        return n
    end)
end

fn t_nested(a: i64) -> i64
    return twice_pos(a, fn(n: i64) -> i64
        require n > 0
        return n
    end)
end

fn f_nested(a: i64) -> i64
    // false at a = 0
    return twice_nonneg(a, fn(n: i64) -> i64
        require n > 0
        return n
    end)
end

fn t_shadow(a: i64) -> i64
    return shadow(a, fn(n: i64) -> i64
        require n > 0
        return n
    end)
end

fn f_shadow(a: i64) -> i64
    // false at a = 1: the literal's own clause, not need_big's
    return shadow(a, fn(n: i64) -> i64
        require n > 1
        return n
    end)
end

fn t_spawn(k: i64)
    // the task reads the k it copied at the spawn, where k > 0 holds
    if k > 0
        with arena(1024) as a
            spawn(a) fn()
                require k > 0
                println(k)
            end
        end
    end
end

fn f_spawn(k: i64)
    // false at k = 0
    if k >= 0
        with arena(1024) as a
            spawn(a) fn()
                require k > 0
                println(k)
            end
        end
    end
end

fn chain(v: *Vec<i64>) -> i64
    // every element map is handed passed filter's x > 0
    return v.iter().filter(fn(x: i64) -> bool
        return x > 0
    end).map(fn(x: i64) -> i64
        require x > 0
        return x
    end).sum()
end
BLZ
{ cat rows.blz; printf 'fn main()\nend\n'; } > grid.blz
"$BLITZC" cert grid.blz > cert.json 2> cert.err || fail "grid.blz must certify: $(cat cert.err)"
row() {   # <caller> <fn> <call> <ordinal> <status>
    jq -e --arg c "$1" --arg f "$2" --arg k "$3" --argjson o "$4" --arg s "$5" \
        'any(.call_sites[]; .caller == $c and .fn == $f and .call == $k and .ordinal == $o and .status == $s)' cert.json > /dev/null \
        || fail "missing: $1 | $2 | $3 | call $4 | $5
$(jq -c '.call_sites[] | select(.file == "grid.blz")' cert.json)"
}
row apply_pos "the closure passed to apply_pos by t_operand, call 1" "f(x)" 1 proven
row apply_any "the closure passed to apply_any by f_operand, call 1" "f(x)" 1 runtime
row apply_pos "the closure passed to apply_pos by two_literals, call 1" "f(x)" 1 proven
row apply_pos "the closure passed to apply_pos by two_literals, call 2" "f(x)" 1 runtime
row apply_pos "the closure passed to apply_pos by captured, call 1" "f(x)" 1 runtime
row apply_twice "the closure passed to apply_twice by mut_captured, call 1" "f(x)" 1 runtime
row apply_twice "the closure passed to apply_twice by mut_captured, call 1" "f(x)" 2 runtime
row local_lim "the closure passed to local_lim by same_file_global, call 1" "f(x)" 1 proven
row apply_lim "the closure passed to apply_lim by other_file_global, call 1" "f(x)" 1 runtime
row "the closure passed to apply" "the closure passed to twice_pos by t_nested, call 1" "f(y)" 1 proven
row "the closure passed to apply" "the closure passed to twice_nonneg by f_nested, call 1" "f(y)" 1 runtime
row shadow "the closure passed to shadow by t_shadow, call 1" "need_big(x)" 1 proven
row shadow "the closure passed to shadow by f_shadow, call 1" "need_big(x)" 1 runtime
row t_spawn "the spawned task" "spawn(a) fn() … end" 1 proven
row f_spawn "the spawned task" "spawn(a) fn() … end" 1 runtime
jq -e 'any(.call_sites[]; .caller == "chain" and .fn == "the closure passed to .map" and .ordinal == 1 and .status == "proven")' cert.json > /dev/null \
    || fail "a fused chain's closure is judged from the filter before it"
# need_big's own clause is judged at no call of shadow's parameter.
jq -e 'any(.call_sites[]; .caller == "shadow" and .fn == "need_big")' cert.json > /dev/null \
    && fail "a closure parameter named need_big hides the function"

# An edit above every call — a function added first, a line before each
# body's first statement — leaves every closure row's identity and verdict.
mkdir moved && cp -r hofmod moved/
{ printf 'import "hofmod/hof.blz"\n\nfn added_above(z: i64) -> i64\n    return z\nend\n'; tail -n +2 rows.blz | sed 's/^    return /    println(0)\n    return /'; printf 'fn main()\nend\n'; } > moved/grid.blz
(cd moved && "$BLITZC" cert grid.blz) > moved.json 2> moved.err || fail "the edited grid must certify: $(cat moved.err)"
ids() { jq -c '[.call_sites[] | select(.file == "grid.blz") | select(.fn | startswith("the ")) | [.caller, .fn, .call, .ordinal, .status]] | sort' "$1"; }
[ "$(ids cert.json)" = "$(ids moved.json)" ] || fail "an edit above the calls changed a closure row:
$(ids cert.json)
$(ids moved.json)"

# Every runtime row above whose clause can fail stops at its named input with
# the literal's own clause, and every proven row runs at its edge.
{ cat rows.blz; cat <<'BLZ'
test "f_operand at a = 0" stops "precondition: n > 0 (0 > 0)"
    println(f_operand(0))
end

test "two_literals at a = 1" stops "precondition: n > 5 (1 > 5)"
    println(two_literals(1))
end

test "captured at a = 1, lim = 3" stops "precondition: n > lim (1 > 3)"
    println(captured(1, 3))
end

test "mut_captured at a = 1" stops "precondition: n > lim (1 > 1)"
    println(mut_captured(1))
end

test "other_file_global at a = 150" stops "precondition: n > LIM (150 > 200)"
    println(other_file_global(150))
end

test "f_nested at a = 0" stops "precondition: n > 0 (0 > 0)"
    println(f_nested(0))
end

test "f_shadow at a = 1" stops "precondition: n > 1 (1 > 1)"
    println(f_shadow(1))
end

test "f_spawn at k = 0" stops "precondition: k > 0 (0 > 0)"
    f_spawn(0)
end

test "a chain whose filter bounds every element map is handed"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(0 - 2)
    v.push(3)
    println(chain(&v))
end

test "proven rows at their edges"
    println(t_operand(1))
    println(two_literals(6))
    println(same_file_global(201))
    println(t_nested(1))
    println(t_shadow(1))
    t_spawn(1)
    t_spawn(0)
end
BLZ
} > run.blz
RUN=$("$REPO/blitz.sh" test run.blz 2>&1) || fail "every row must behave at its input: $RUN"
grep -qxF "test result: ok. 10 passed; 0 failed" <<< "$RUN" || fail "every row must behave at its input: $RUN"

echo "PASS: api_test_contract_closure_sites"
exit 0
