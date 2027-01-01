#!/usr/bin/env bash
# The C the compiler emits is C of the GNU C99 dialect, for both compilers: a
# program and the runtime it includes are accepted by gcc and by clang under
# -std=gnu99, and the two binaries print the same. No other build passes a
# -std, so without this each compiler's own default dialect decides.
# EVIDENCE(perf-c99): the emitted C builds and runs under gnu99 with gcc and with clang
# EVIDENCE(readme-c99-backend): the emitted C of a program, with the whole runtime, builds and runs under -std=gnu99 with gcc and with clang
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
# EVIDENCE(contrib-needs): a test of the suite fails without clang
# EVIDENCE(source-needs): a test of the suite fails without clang
command -v clang > /dev/null 2>&1 || fail "clang is not installed: the dialect is asked of both compilers"

cat > "$TMP/d.blz" <<'BLZ'
generic struct Box<T>
    item: T
end

fn halve(n: i64) -> i64
    require n % 2 == 0
    ensure result <= n or n < 0
    return n / 2
end

fn apply(x: i64, f: fn(i64) -> i64) -> i64
    return f(x)
end

fn main()
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(8)
    const b: Box<i64> = Box<i64> { item: halve(v[0]) }
    println(f"{apply(1, fn(x: i64) -> i64 return x + b.item end)} {wrapping(b.item * 3)}")
    println(2.5)
end
BLZ
"$BLITZC" "$TMP/d.blz" "$TMP/d.c" > "$TMP/compile.log" 2>&1 || fail "the program does not compile: $(cat "$TMP/compile.log")"
for cc in gcc clang; do
    "$cc" -std=gnu99 $BLZ_CSEM -I "$REPO/lib" "$TMP/d.c" -o "$TMP/d_$cc" -lm -lpthread -w || fail "$cc -std=gnu99 rejected the emitted C"
    out="$("$TMP/d_$cc")" || fail "the program built by $cc stopped"
    [ "$out" = "$(printf '5 12\n2.5')" ] || fail "the program built by $cc printed: $out"
done
echo "OK: the emitted C builds and runs under -std=gnu99 with gcc and clang"
