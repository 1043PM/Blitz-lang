#!/usr/bin/env bash
# A violated contract stops the program and names WHERE the defect is
# (R69 D1, D3, D4): a `require` names the CALLER's call as written and
# its line, an `ensure` names the function and the clause's own line, and an
# integer comparison carries its two operand values.
#
# This is the coverage proof for D4. The caller's site reaches a callee through
# a hidden trailing C parameter, and every path that emits a call has to supply
# it — so each form a call can take is exercised here, by the author (plain,
# receiver on a value and on a pointer, prefix, namespace, string and numeric
# receivers, pipeline, explicit and deduced generic calls, a generic call inside
# a template, a stdlib generic method, a machine event in both spellings, a
# closure-taking function, a closure's own `require`, an iterator-chain closure,
# a spawn target, a spawn literal, `main`) and by the compiler on the author's
# behalf (a `@derive(Destroy)` cleanup, a resource's tracked cleanup, an f-string
# rendering a hand-written `_toString`). A path that forgot the site would not
# compile at all; a path that passed the wrong one would print the wrong line.
#
# Needs the api_test shape: the subject is a process that stops — its stderr and
# exit status — and the same program built at -O0 and -O2 must stop alike.
# EVIDENCE(readme-contract-checked): a violated clause stops the program at each call form, naming the call, at -O0 and -O2
# EVIDENCE(readme-contracts-proven-or-checked): what is not proven is checked while the program runs, in both builds
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

SRC="$TMP/sites.blz"
cat > "$SRC" <<'EOF'
struct Box
    n: i64
end

fn Box_take(b: *Box, k: i64) -> i64
    require k <= b.n
    return b.n - k
end

fn plain(n: i64) -> i64
    require n > 0
    return n * 2
end

fn String_shout(s: string, n: i64) -> i64
    require n > 0
    return s.length * n
end

fn twice_i64(n: i64) -> i64
    require n < 100
    return n * 2
end

generic fn pick<T>(v: *Vec<T>, i: i64) -> T
    require i < v.length
    return v[i]
end

generic fn small<T>(x: T) -> T
    require x < 10
    return x
end

generic fn outer<T>(v: *Vec<T>, i: i64) -> T
    return pick<T>(v, i)
end

fn apply(x: i64, body: fn(i64) -> i64) -> i64
    require x > 0
    return body(x)
end

fn run(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end

machine Gate
    state Shut
    state Open
    state Gone terminal
    on open(code: i64): Shut -> Open
        require code == 42
    end
    on shutdown: Shut | Open -> Gone
end

fn worker(n: i64) performs sync
    require n > 0
    println(n)
end

fn spawner(n: i64) performs sync
    mut arena = Arena.new(4096)
    defer arena.destroy()
    spawn(&arena) fn()
        require n > 0
        println(n)
    end
end

@derive(Destroy)
struct Conn
    fd: i64
end

fn Conn_destroy(self: *Conn)
    require self.fd >= 0
end

resource Handle
    fd: i64
end

implement Disposable for Handle
    fn close(self: *Handle)
        require self.fd > 0
    end
end

struct Label
    text: string
end

fn Label_toString(self: *Label, arena: *Arena) -> string
    require self.text.length > 0
    return self.text
end

fn clamp_down(n: i64) -> i64
    ensure result >= 0
    return n - 10
end

fn which(arena: *Arena) -> i64
    const line: string = Stdin.readLine(arena, 64) ?? "0"
    return line.trim(arena).toInt() ?? 0
end

fn main() performs sync, stdio
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    const w: i64 = which(&arena)
    mut b: Box = Box { n: 3 }
    mut bp: *Box = &b
    mut v: Vec<i64> = Vec.filled(&arena, 2, 7)
    const s: string = "hey"
    const n: i64 = 500
    mut g = Gate { state: Gate.Shut }
    match w
        case 0 => println(plain(2) + b.take(1) + small(3) + clamp_down(11))
        case 1 => println(plain(0))
        case 2 => println(b.take(9))
        case 3 => println(bp.take(9))
        case 4 => println(Box_take(&b, 9))
        case 5 => println(Box.take(&b, 9))
        case 6 => println(s.shout(0))
        case 7 => println(n.twice())
        case 8 => println(0 |> plain())
        case 9 => println(pick<i64>(&v, 9))
        case 10 => println(small(50))
        case 11 => println(outer<i64>(&v, 9))
        case 12 => v.truncate(9)
        case 13 => println(g.open(7).ok)
        case 14 => println(Gate_open(&g, 7).ok)
        case 15 => println(apply(0, fn(x: i64) -> i64
                return x
            end))
        case 16 => println(run(0, fn(x: i64) -> i64
                require x > 0
                return x
            end))
        case 17 => println(v.iter().map(fn(x: i64) -> i64
                require x > 100
                return x
            end).sum())
        case 18 => spawn(&arena) worker(0)
        case 19 => spawner(0)
        case 20 =>
            mut c: *Conn = Conn_allocTracked(&arena)
            c.fd = 0 - 1
        case 21 =>
            mut h: *Handle = Handle_newTracked(&arena)
            h.fd = 0
        case 22 =>
            const l: Label = Label { text: "" }
            println(f"{l}")
        case 23 => println(clamp_down(5))
        case _ => println("no such form")
    end
end
EOF

"$BLITZC" "$SRC" "$TMP/sites.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected the call-form program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/sites.c" -o "$TMP/sites_O0" -O0 -lm -w -lpthread || fail "gcc -O0 rejected the call-form program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/sites.c" -o "$TMP/sites_O2" -O2 -lm -w -lpthread || fail "gcc -O2 rejected the call-form program"

# A satisfied contract is silent: form 0 calls several and completes.
for bin in sites_O0 sites_O2; do
    OUT=$(echo 0 | "$TMP/$bin" 2>&1) || fail "$bin: satisfied contracts must not stop (got: $OUT)"
    [ "$OUT" = "10" ] || fail "$bin: satisfied contracts must return their values (got: $OUT)"
done

# expect <form> <the exact report> — both builds stop with it, exit status 1,
# and print nothing on stdout.
expect() {
    local form="$1" want="$2" bin out err rc
    for bin in sites_O0 sites_O2; do
        out=$(echo "$form" | "$TMP/$bin" 2> "$TMP/err"); rc=$?
        err=$(cat "$TMP/err")
        [ "$rc" -eq 1 ] || fail "$bin form $form: expected exit 1, got $rc (stderr: $err)"
        [ -z "$out" ] || fail "$bin form $form: nothing reaches stdout before the stop (got: $out)"
        [ "$err" = "$want" ] || fail "$bin form $form:
  want: $want
  got:  $err"
    done
}

A="at $SRC"
# EVIDENCE(errors-contract-stops): a false require and a false ensure stop
# EVIDENCE(errors-contract-report): the expected lines carry predicate, operands, caller or function
expect 1  "precondition: n > 0 (0 > 0) — plain(0) $A:122"
expect 2  "precondition: k <= b.n (9 <= 3) — b.take(9) $A:123"
expect 3  "precondition: k <= b.n (9 <= 3) — bp.take(9) $A:124"
expect 4  "precondition: k <= b.n (9 <= 3) — Box_take(&b, 9) $A:125"
expect 5  "precondition: k <= b.n (9 <= 3) — Box.take(&b, 9) $A:126"
expect 6  "precondition: n > 0 (0 > 0) — s.shout(0) $A:127"
expect 7  "precondition: n < 100 (500 < 100) — n.twice() $A:128"
expect 8  "precondition: n > 0 (0 > 0) — 0 |> plain() $A:129"
expect 9  "precondition: i < v.length (9 < 2) — pick<i64>(&v, 9) $A:130"
expect 10 "precondition: x < 10 (50 < 10) — small(50) $A:131"
# A generic call inside a template names the call written in the template.
expect 11 "precondition: i < v.length (9 < 2) — pick<T>(v, i) $A:36"
expect 12 "precondition: n <= v.length (9 <= 2) — v.truncate(9) $A:133"
expect 13 "precondition: code == 42 (7 == 42) — g.open(7) $A:134"
expect 14 "precondition: code == 42 (7 == 42) — Gate_open(&g, 7) $A:135"
expect 15 "precondition: x > 0 (0 > 0) — apply(0, fn(x: i64) -> i64 … end) $A:136"
# A closure's own require names the HOF's call of it.
expect 16 "precondition: x > 0 (0 > 0) — body(x) $A:45"
# A chain closure is called by the fused loop: the site is the chain it sits in.
expect 17 "precondition: x > 100 (7 > 100) — v.iter().map(fn(x: i64) -> i64 … end) $A:143"
expect 18 "precondition: n > 0 (0 > 0) — worker(0) $A:147"
expect 19 "precondition: n > 0 (0 > 0) — spawn(&arena) fn() … end $A:66"
# Calls the compiler writes on the author's behalf name the construct.
expect 20 "precondition: self.fd >= 0 (-1 >= 0) — the \`@derive(Destroy)\` cleanup of Conn $A:73"
expect 21 "precondition: self.fd > 0 (0 > 0) — the tracked cleanup of resource Handle $A:81"
expect 22 "precondition: self.text.length > 0 (0 > 0) — the f-string interpolation {l} $A:157"
# An ensure names the function that broke its promise and the clause's line.
expect 23 "postcondition: result >= 0 (-5 >= 0) — clamp_down $A:101"

# `main` has no caller to name: the program's start is what runs it.
cat > "$TMP/entry.blz" <<'EOF'
const LIMIT: i64 = 0

fn main()
    require LIMIT > 0
    println("unreachable")
end
EOF
"$BLITZC" "$TMP/entry.blz" "$TMP/entry.c" > "$TMP/fe2.log" 2>&1 || { cat "$TMP/fe2.log"; fail "front end rejected a require on main"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/entry.c" -o "$TMP/entry" -O0 -lm -w || fail "gcc rejected a require on main"
OUT=$("$TMP/entry" 2> "$TMP/err"); RC=$?
[ "$RC" -eq 1 ] && [ -z "$OUT" ] || fail "a violated require on main must stop before the body (rc $RC, stdout: $OUT)"
[ "$(cat "$TMP/err")" = "precondition: LIMIT > 0 (0 > 0) — main, at the program's start" ] \
    || fail "a require on main names the program's start (got: $(cat "$TMP/err"))"

echo "PASS api_test_contract_site.sh"
