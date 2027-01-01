#!/usr/bin/env bash
# The post-condition exit keeps what each return knows statically. A function
# with an `ensure` routes its returns to one exit after its body (so the checks
# read the declaration's scope), and the exit used to cost every call two to
# three instructions (`Vec_push` included): every return — an `Error(...)` one
# too — stored into one merged `__blitz_result` and jumped to an exit that
# re-tested `.ok`, which the C compiler could no longer fold.
#
# Pinned here, on the emitted C:
#   - a return built by `Error(...)` never enters the exit (it returns directly);
#   - a return built by `Ok(...)` enters past any `.ok` test;
#   - only a computed Result is tested, at the exit's dynamic entry;
#   - the return that ends the body falls into the exit without a jump, and
#     no unreachable fall-through copy of the checks precedes the exit;
#   - the stored value is not zeroed on every call.
# The behaviour of every path is test/test_postcondition_exit_paths.blz.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

cat > "$TMP/shape.blz" <<'EOF'
fn built(x: i64) -> Result<i64>
    ensure result >= 0
    if x < 0 return Error(NumberError.OutOfRange, "negative") end
    return Ok(x * 2)
end

fn computed(x: i64) -> Result<i64>
    ensure result >= 0
    return built(x)
end

fn plain(x: i64) -> i64
    ensure result >= 0
    if x < 0 return 0 end
    return x
end

fn main()
    println(built(3) ?? 0)
    println(computed(4) ?? 0)
    println(plain(5))
end
EOF

"$BLITZC" run "$TMP/shape.blz" "$TMP/shape.c" > "$TMP/blitzc.log" 2>&1 \
    || { cat "$TMP/blitzc.log"; fail "the fixture does not compile"; }
body() { awk -v sig="$1" 'index($0, sig) == 1 && /\{$/ { on = 1 } on { print } on && /^}$/ { exit }' "$TMP/shape.c"; }

b="$(body 'Result_i64 __blitz_own_built(')"
[ -n "$b" ] || fail "no definition of built in the emitted C"
grep -qF 'return ((Result_i64){ .ok = false, .kind = ' <<< "$b" || fail "built: the Error(...) return does not return directly"
grep -q '__blitz_result.ok' <<< "$b" && fail "built: a return built by Ok/Error still tests .ok at the exit"
grep -q 'goto ' <<< "$b" && fail "built: the return ending the body jumps instead of falling into the exit"
[ "$(grep -c 'postcondition: result >= 0' <<< "$b")" -eq 1 ] || fail "built: the checks are emitted more than once"

c="$(body 'Result_i64 __blitz_own_computed(')"
grep -q 'if (!__blitz_result.ok) return __blitz_result;' <<< "$c" || fail "computed: a computed Result is not tested at the exit"

p="$(body 'i64 __blitz_own_plain(')"
grep -q '__blitz_result.ok' <<< "$p" && fail "plain: a non-Result function tests .ok"
grep -q '= {0};' <<< "$b$c$p" && fail "the stored value is zeroed on every call"

gcc -fwrapv -ffp-contract=off -I "$REPO/lib" "$TMP/shape.c" -o "$TMP/shape" -lm -lpthread -Werror=return-type -Werror=uninitialized 2> "$TMP/gcc.log" \
    || { grep -m 8 -E "error" "$TMP/gcc.log"; fail "the emitted C does not compile cleanly"; }
out="$("$TMP/shape")"
[ "$out" = $'6\n8\n5' ] || { echo "$out"; fail "the fixture printed something else"; }
echo "PASS: the post-condition exit keeps what each return knows statically"
