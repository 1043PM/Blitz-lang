#!/usr/bin/env bash
# A call in a generic body whose receiver is typed by a type parameter —
# `x.tty()` on `x: *T` — names one declaration per instance and none in the
# template. Each instance walk adds the one it calls to the call's set
# (ASTNode_add_inst_callee), and the walks run before inference, so every
# analysis that reads the set sees the edge (the closed debt
# template-receiver-edges: the instance walks ran after the inferences, and
# the call was no edge at all). One row per reader, each answered wrongly
# before:
#   effects   `tty<T>` calling `A_tty`, which performs stdio, performs stdio
#             (it read "pure");
#   calls     `graph query calls bump` lists `A_bump`, and `callers A_bump`
#             lists `bump` (both empty) — the edge `blz doc`'s reverse index
#             reads too (DocEmit_body_calls);
#   mutation  a `const` handed to `bump<A>`, whose receiver call writes, is
#             E_ASSIGN_CONST (it compiled);
#   failure   a bare call of `go<A>`, which hands on `A_fail`'s Error, names
#             `A_fail` as the source (it said the source was a call the
#             checker cannot follow);
#   codegen   two instances of one template calling different declarations
#             emit each its own: only the instance whose receiver call is an
#             FFI leaf is preceded by the containment check.
set -euo pipefail
BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
T=$(mktemp -d "${TMPDIR:-/tmp}/blitz_tmpl_edges.XXXXXX")
trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && echo "$2"; exit 1; }
q() { (cd "$T" && BLITZ_HOME="$REPO" "$BLITZC" graph query "$@" 2>&1); }

cat > "$T/p.blz" <<'B'
struct A
    n: i64
end

fn A_tty(a: *A) -> bool performs stdio
    return Stdin_isTTY() ?? false
end

fn A_bump(a: *A)
    a.n = a.n + 1
end

generic fn tty<T>(x: *T) -> bool
    return x.tty()
end

generic fn bump<T>(x: *T)
    x.bump()
end

fn main() performs stdio
    mut a: A = A { n: 1 }
    println(tty<A>(&a))
    bump<A>(&a)
end
B
out=$(q p.blz effects tty)
grep -q '"effects":"stdio"' <<< "$out" || fail "effects: tty<T> calls A_tty, which performs stdio" "$out"
out=$(q p.blz calls bump)
grep -q '"A_bump"' <<< "$out" || fail "calls: bump<T> calls A_bump through its receiver" "$out"
out=$(q p.blz callers A_bump)
grep -q '"bump"' <<< "$out" || fail "callers: A_bump's callers include bump" "$out"

cat > "$T/m.blz" <<'B'
struct A
    n: i64
end

fn A_bump(a: *A)
    a.n = a.n + 1
end

generic fn bump<T>(x: *T)
    x.bump()
end

fn main()
    const a: A = A { n: 1 }
    bump<A>(&a)
    println(a.n)
end
B
out=$(cd "$T" && BLITZ_HOME="$REPO" "$BLITZC" m.blz m.c 2>&1) && fail "mutation: a const handed to a generic whose receiver call writes compiled" "$out"
grep -q "E_ASSIGN_CONST: cannot pass 'a' to 'bump'" <<< "$out" || fail "mutation: not E_ASSIGN_CONST naming bump" "$out"

cat > "$T/f.blz" <<'B'
struct A
    n: i64
end

enum Failure
    Boom
end

fn A_fail(a: *A) -> Result<void>
    if a.n > 100
        return Error(Failure.Boom, "boom")
    end
    return Ok()
end

generic fn go<T>(x: *T)
    x.fail()?
end

fn main()
    mut a: A = A { n: 1 }
    go<A>(&a)
    println(a.n)
end
B
out=$(cd "$T" && BLITZ_HOME="$REPO" "$BLITZC" f.blz f.c 2>&1) && fail "failure: a bare call of a generic that hands on an Error compiled" "$out"
grep -q 'it can be `Failure.Boom`, which comes from `A_fail`, an Error at ' <<< "$out" || fail "failure: the witness does not name A_fail" "$out"

# Codegen reads ONE instance's callee (ASTNode_callee_in), keyed by the
# instance it emits: `x.close()` on `x: T` calls the runtime's FFI leaf
# `File_close` in `shut<File>`, and a plain `A_close` in `shut<A>`, so only
# the File instance is preceded by the containment check (__blitz_contain_need)
# — on master the template's empty callee left the File instance unchecked.
mkdir -p "$T/inst/out"
cat > "$T/inst/main.blz" <<'B'
allow fs path("out/*")

struct A
    n: i64
end

fn A_close(a: A) -> Result<void>
    println(a.n)
    return Ok()
end

generic fn shut<T>(x: T) -> Result<void>
    return x.close()
end

fn main() performs fs
    mut arena = Arena.new(4096)
    defer arena.destroy()
    shut<A>(A { n: 1 })?
    const f: File = File.openWrite(&arena, "out/x.txt")?
    shut<File>(f)?
    println(2)
end
B
(cd "$T/inst" && BLITZ_HOME="$REPO" "$BLITZC" main.blz main.c > emit.log 2>&1) || fail "instances: did not compile" "$(cat "$T/inst/emit.log")"
body() { awk -v h="$1" 'index($0, h){f=1} f{print} f&&/^}/{exit}' "$T/inst/main.c"; }
bf=$(body "__blitz_own_shut_File(File x) {"); ba=$(body "__blitz_own_shut_A(A x) {")
grep -q '__blitz_contain_need(.*"File.close"' <<< "$bf" || fail "instances: shut<File> calls the FFI leaf File_close without its containment check" "$bf"
grep -q 'File_close(' <<< "$bf" || fail "instances: shut<File> does not call File_close" "$bf"
grep -q '__blitz_contain_need' <<< "$ba" && fail "instances: shut<A>, which calls A_close, took the File instance's containment check" "$ba"
grep -q 'A_close(' <<< "$ba" || fail "instances: shut<A> does not call A_close" "$ba"
out=$(cd "$T/inst" && "$REPO/blitz.sh" run main.blz 2>&1) || fail "instances: blz run failed" "$out"
[ "$(tr '\n' ' ' <<< "$out" | sed 's/ $//')" = "1 2" ] || fail "instances: printed '$out', not 1 then 2" "$out"

echo "PASS: a generic body's call through a receiver typed by a type parameter is an edge for every reader of the callee set"
