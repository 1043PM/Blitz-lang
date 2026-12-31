#!/usr/bin/env bash
# What a running task may write is known to no proof (#1911, CV_mark_shared).
#
# A function is judged by itself, and the `spawn` that has somebody else write its
# memory is in its caller. So `ensure c.n == old(c.n)` was proven of a function
# that never writes `c`, beside a task that does; a `require` at a call site was
# too; and an `ensure` that repeats a `require` was called vacuous, which `verify`
# refuses. Every false_ row waits until it has seen the task write, so its clause is
# false whenever it goes on: it must be a runtime check, and stop there.
#
# Then each way a task is handed a pointer, by the clauses it must take from every
# function of the program, and what a task may be handed at no cost: a number, a
# text, a struct of numbers, a channel (what goes over it is copied).
#
# Needs the api_test shape: the subject is the verifier's verdict, which a `test`
# block never sees (the check is emitted either way).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_contract_task.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
export BLITZ_HOME="$REPO"
unset BLITZ_VERIFY_STRICT
source "$REPO/tools/cflags.sh"
fail() { echo "FAIL: $*"; exit 1; }

cat > share.blz <<'BLZ'
struct I
    k: i64
end

struct C
    n: i64
    e: I
end

struct Box
    c: *C
end

struct Other
    n: i64
end

fn need_old(x: i64, y: i64) -> i64
    require x == y
    return x
end

// Writes until the process ends.
fn scribble(c: *C)
    loop
        c.n = c.n + 1
        c.e.k = c.e.k + 1
    end
end

fn scribble_box(b: Box)
    scribble(b.c)
end

fn scribble_in(i: *I)
    loop
        i.k = i.k + 1
    end
end

fn false_hold(c: *C)
    ensure c.n == old(c.n)
    const at: i64 = c.n
    loop
        if c.n != at break end
    end
end

fn false_inside(c: *C)
    ensure c.e.k == old(c.e.k)
    const at: i64 = c.e.k
    loop
        if c.e.k != at break end
    end
end

fn false_required(c: *C, most: i64)
    require c.n <= most
    ensure c.n <= most
    loop
        if c.n > most break end
    end
end

fn false_returned(c: *C) -> i64
    ensure result == c.n
    const at: i64 = c.n
    loop
        if c.n != at break end
    end
    return at
end

fn false_site(c: *C) -> i64
    const at: i64 = c.n
    loop
        if c.n != at break end
    end
    return need_old(c.n, at)
end

generic fn false_any<T>(c: *C, x: T)
    ensure c.n == old(c.n)
    const at: i64 = c.n
    loop
        if c.n != at break end
    end
end

fn true_other(o: *Other, c: *C)
    ensure o.n == old(o.n)
    const at: i64 = c.n
end

fn true_value(c: C) -> i64
    ensure result == c.n
    return c.n
end

fn main()
    const k: string = (Stdin.readLine(ambient, 40) ?? "").trim(ambient)
    mut c: C = C { n: 0, e: I { k: 0 } }
    mut o: Other = Other { n: 1 }
    if k.eq("true_other") true_other(&o, &c) end
    if k.eq("true_value") println(true_value(c)) end
    if k.startsWith("true_") return end
    if k.eq("false_inside")
        spawn(ambient) scribble_in(&c.e)
        false_inside(&c)
    end
    if k.eq("false_hold")
        spawn(ambient) scribble_box(Box { c: &c })
        false_hold(&c)
    end
    spawn(ambient) scribble(&c)
    if k.eq("false_required") false_required(&c, 1000000) end
    if k.eq("false_returned") println(false_returned(&c)) end
    if k.eq("false_site") println(false_site(&c)) end
    if k.eq("false_any") false_any<i64>(&c, 1) end
end
BLZ
OUT=$("$BLITZC" verify share.blz 2>&1) || fail "share.blz must verify: $OUT"
"$BLITZC" run share.blz share.c > run.out 2>&1 || fail "share.blz must compile: $(cat run.out)"
# Unoptimized: the C compiler may read a place once where nothing tells it that a
# task writes it, and the loops that wait for the write would not end.
gcc $BLZ_CSEM -O0 -I "$REPO/lib" share.c -o share -w -lm -lpthread || fail "share.blz must link"
rows=0
for f in $(grep -oE '^(generic )?fn (true|false)_[a-z_]+' share.blz | sed 's/.* //'); do
    rows=$((rows + 1))
    said=$(grep -E "^C00[12]: .* in '$f'" <<< "$OUT" | cut -c1-4 | tr '\n' ' ')
    ran=$(echo "$f" | timeout 60 ./share 2>&1); rc=$?
    case "$f" in
        true_*)  [ "$said" = "C001 " ] && [ $rc -eq 0 ] || fail "$f: no task reaches it, so it is proven and runs: $said, exit $rc, $ran" ;;
        false_*) [ "$said" = "C002 " ] && [ $rc -eq 1 ] && grep -q "condition: " <<< "$ran" || fail "$f: a task writes it, so it is checked, and stops: $said, exit $rc, $ran" ;;
    esac
done
[ $rows -eq 8 ] || fail "8 rows were written and $rows read"

cat > fns.txt <<'BLZ'
struct I
    k: i64
end

struct C
    n: i64
    e: I
end

struct Far
    c: *C
end

fn hold(c: *C)
    ensure c.n == old(c.n)
    const at: i64 = c.n
end

fn took(c: *C) -> i64
    ensure result == c.e.k
    const i: I = c.e
    return i.k
end

fn part(c: *C) -> I
    ensure result.k == c.e.k
    return c.e
end

fn plain(a: i64) -> i64
    ensure result == a
    return a
end

fn length(v: *Vec<i64>) -> i64
    ensure v.length == old(v.length)
    return v.length
end

BLZ
# hands <name> <verdicts of hold, took, part, plain, length> <what spawns>
hands() {
    { if [[ "$3" == *Channel* ]]; then printf 'import "std/concurrency.blz"\n\n'; fi; cat fns.txt; printf '%s\n' "$3" "" "fn main()" "    println(plain(1))" "end"; } > way.blz
    local o got="" f; o=$("$BLITZC" verify way.blz 2>&1) || fail "$1 must verify: $o"
    for f in hold took part plain length; do got="$got$(grep -E "^C00[12]: .* in '$f'" <<< "$o" | cut -c4)"; done
    [ "$got" = "$2" ] || fail "a task that is handed $1: verdicts $got of hold, took, part, plain and length, not $2 (1 proven, 2 checked)"
}
hands "a pointer that a literal reads" 22211 'fn go(c: *C, a: *Arena) performs sync
    spawn(a) fn()
        c.n = 5
    end
end'
hands "a pointer to a type parameter's value" 22212 'fn w(c: *C)
    c.n = 1
end
generic fn give<T>(p: *T, a: *Arena, f: i64)
    spawn(a) other<T>(p)
end
generic fn other<T>(p: *T)
    const x: i64 = 1
end
fn go(c: *C, a: *Arena)
    give<C>(c, a, 1)
end'
hands "a pointer to a struct that holds one" 22211 'fn w(f: *Far)
    f.c.n = 1
end
fn go(f: *Far, a: *Arena)
    spawn(a) w(f)
end'
hands "a Vec of pointers" 22212 'fn w(v: Vec<*C>)
    v[0].n = 1
end
fn go(v: Vec<*C>, a: *Arena)
    spawn(a) w(v)
end'
hands "a pointer to a number, which may be any field" 22212 'fn w(p: *i64)
    raw(p[0]) = 1
end
fn go(p: *i64, a: *Arena)
    spawn(a) w(p)
end'
hands "a number" 11111 'fn w(n: i64)
    println(n)
end
fn go(a: *Arena)
    spawn(a) w(3)
end'
hands "a channel" 11111 'fn w(ch: Channel<i64>) -> Result<void> performs sync
    ch.send(1)?
    return Ok()
end
fn go(ch: Channel<i64>, a: *Arena) performs sync
    spawn(a) w(ch)
end'
hands "a text" 11111 'fn w(s: string)
    println(s)
end
fn go(s: string, a: *Arena)
    spawn(a) w(s)
end'
hands "a struct of numbers" 11111 'fn w(c: C)
    println(c.n)
end
fn go(c: C, a: *Arena)
    spawn(a) w(c)
end'
hands "a Vec, which leads to its arena" 22212 'fn w(v: Vec<i64>)
    println(v.length)
end
fn go(v: Vec<i64>, a: *Arena)
    spawn(a) w(v)
end'

echo "PASS: api_test_contract_task"
exit 0
