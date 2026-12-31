#!/usr/bin/env bash
# A closure parameter has an internal name inside the compiler (parser.blz,
# AST_own_closure_params), so that nothing its written name also means can be
# taken for it. Two things hold it:
#   1. renaming the parameter changes no program (tools/closure_param_grid.py);
#   2. the internal name never leaves: every command's output, a refused
#      program's messages and JSON among them, and the emitted C hold no byte of
#      its mark, raw or escaped, and the written name is there.
set -euo pipefail
BLITZC="$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

python3 "$REPO/tools/closure_param_grid.py" "$BLITZC" || fail "a closure parameter's name changed a program"

cat > "$TMP/ok.blz" <<'B'
@doc(
    purpose: "Apply @field(transform) to @field(x)."
)
fn apply(x: i64, transform: fn(i64) -> i64) -> i64
    require transform(x) > 0
    ensure result == transform(x)
    return transform(x)
end
pub generic fn gen<T>(x: T, transform: fn(T) -> T) -> T
    return transform(x)
end
fn main()
    println(apply(2, fn(n: i64) -> i64 return n + 1 end))
    println(gen<i64>(2, fn(n: i64) -> i64 return n + 1 end))
end
B
cat > "$TMP/bad.blz" <<'B'
fn apply(x: i64, transform: fn(i64) -> i64) -> i64
    const g = transform
    transform(1, 2)
    transform("a")
    return trnsform(x)
end
fn main()
    println(apply(1, fn(s: string) -> i64 return 1 end))
end
B
# A mark on the parameter: refused by a later pass, and printed by `graph`.
cat > "$TMP/marked.blz" <<'B'
@release(transform)
fn apply(transform: fn(i64) -> i64) -> i64
    return transform(1)
end
fn main()
end
B
# clean <what> <file>: no mark, as a byte, a JSON escape or a C one.
clean() {
    LC_ALL=C grep -q $'\x01' "$2" && fail "$1 holds the mark of an internal name"
    grep -qF -e '\u0001' -e '\001' "$2" && fail "$1 holds the escaped mark of an internal name"
    return 0
}
for f in ok bad marked; do
    seen=0
    while read -r args; do
        read -ra words <<< "${args//FILE/$TMP/$f.blz}"
        "$BLITZC" "${words[@]}" > "$TMP/out" 2>&1 || true
        clean "'$args' on $f.blz" "$TMP/out"
        grep -q transform "$TMP/out" && seen=$((seen + 1))
    done <<'X'
FILE /dev/null
graph dump FILE
graph surface FILE
graph query FILE contracts apply
graph query FILE decl apply
graph query FILE body apply
graph query FILE effects apply
doc FILE
cert FILE
verify FILE
testgen FILE /dev/stdout
X
    [ "$seen" -ge 3 ] || fail "only $seen outputs name the parameter of $f.blz: this test reads nothing"
done
"$BLITZC" "$TMP/ok.blz" "$TMP/ok.c" > /dev/null 2>&1 || fail "ok.blz does not compile"
LC_ALL=C grep -q $'\x01' "$TMP/ok.c" && fail "the emitted C holds the mark of an internal name"
grep -qF 'transform(x) > 0' "$TMP/ok.c" || fail "the contract's text in the C does not name the parameter as written"
exit 0
