#!/usr/bin/env bash
# Crypto.sha256Hex by the CPU's own SHA-256 instructions (lib/preamble.h,
# __blitz_sha256_cpu) and by the portable C is one function: the digest of
# every length from 0 to 300 bytes, at every offset from a 16-byte boundary,
# and of 1 MiB, is hashlib's in each build —
#
#   cpu       what a program gets: the instructions where this CPU has them
#   portable  -DBLITZ_SHA256_PORTABLE: what any other CPU and target runs
#
# — at -O0, which `blz run` uses, and at -O2, by gcc and by clang when it is
# here. -O2 is not a repetition: an asm statement whose outputs go unread is
# one the optimizer may delete, and at -O0 it does not.
#
# And the instructions are USED where the CPU has them: the answer is the same
# without them, so a detection that always said no would show nowhere but in the
# time. What the program found is held to what the kernel says of this CPU.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
LIB="${BLZ_TEST_LIB:-$REPO/lib}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_sha256_cpu.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -12 <<< "$2"; exit 1; }
cd "$TMP" || fail "cannot cd to the scratch directory"

cat > sha.blz <<'B'
import "std/crypto.blz"

// The byte at @i of the input: no period a block or a word shares.
fn byte_at(i: i64) -> i64
    return (i * 131 + i / 251 * 7 + 13) % 256
end

fn main()
    mut sb = StringBuilder.new(ambient, 1100000)
    for i in 0 .. 1048576 + 16
        sb.appendChar(wrapping(byte_at(i)))
    end
    const text: string = sb.build()
    for n in 0 .. 301
        println(Crypto.sha256Hex(ambient, text.view(n % 16, n)))
    end
    for off in 0 .. 16
        println(Crypto.sha256Hex(ambient, text.view(off, 200)))
    end
    println(Crypto.sha256Hex(ambient, text.view(3, 1048576)))
end
B
python3 -I - > want.txt <<'P'
import hashlib
text = bytes((i * 131 + i // 251 * 7 + 13) % 256 for i in range(1048576 + 16))
spans = [(n % 16, n) for n in range(301)] + [(off, 200) for off in range(16)] + [(3, 1048576)]
for off, n in spans:
    print(hashlib.sha256(text[off:off + n]).hexdigest())
P
[ "$(wc -l < want.txt)" -eq 318 ] || fail "python3 gave no reference digests"

"$BLITZC" run sha.blz sha.c > emit.out 2>&1 || fail "the program does not compile" "$(cat emit.out)"
# What the program found, said at its exit: the runtime is static in this unit.
cat >> sha.c <<'C'
__attribute__((destructor)) static void sha256_cpu_said(void) {
#ifdef __BLZ_HAS_SHA256_CPU
    fprintf(stderr, "%s\n", __blitz_sha256_cpu_known == 2 ? "cpu" : __blitz_sha256_cpu_known == 1 ? "portable" : "never asked");
#else
    fprintf(stderr, "portable\n");
#endif
}
C

# What this CPU has, by its kernel; nothing where the kernel says it another way.
has=""
case "$(uname -s)/$(uname -m)" in
    Linux/x86_64)  has=portable; grep -qw sha_ni /proc/cpuinfo && has=cpu ;;
    Linux/aarch64) has=portable; grep -qw sha2 /proc/cpuinfo && has=cpu ;;
    Darwin/arm64)  has=cpu ;;
esac

compilers=(gcc)
command -v clang > /dev/null 2>&1 && compilers+=(clang)
for cc in "${compilers[@]}"; do
    for opt in -O0 -O2; do
        for build in cpu portable; do
            def=(); [ "$build" = portable ] && def=(-DBLITZ_SHA256_PORTABLE)
            row="$cc $opt $build"
            # shellcheck disable=SC2086
            "$cc" $BLZ_CSEM $opt -w -I"$LIB" "${def[@]}" sha.c -o sha -lm -lpthread > cc.out 2>&1 \
                || fail "$row: does not build" "$(cat cc.out)"
            ./sha > got.txt 2> said.txt || fail "$row: exit $?" "$(cat said.txt)"
            cmp -s want.txt got.txt || fail "$row: a digest is not hashlib's (line: reference, program)" \
                "$(diff want.txt got.txt)"
            want="$has"; [ "$build" = portable ] && want=portable
            if [ -n "$want" ] && [ "$(cat said.txt)" != "$want" ]; then
                fail "$row: the program used '$(cat said.txt)', this machine's is '$want'"
            fi
        done
    done
done
echo "sha256: ${#compilers[@]} compiler(s) × -O0/-O2 × cpu/portable give hashlib's 318 digests; this CPU: ${has:-not stated by the kernel}"
