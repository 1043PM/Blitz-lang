#!/usr/bin/env bash
# The runtime's platform code run on the platforms the suite and CI do not
# have: Windows (mingw-w64 + wine) and Linux on other architectures (a cross
# compiler + qemu's user-mode emulator). By hand, never from `blz check` or CI
# — neither has these toolchains — so a change to lib/preamble.h's Windows or
# per-arch code is re-checked here before it lands:
#
#   tools/cross_test.sh [windows] [riscv64] [ppc64el] [s390x] [mips64el]
#                                               (every target when none is named)
#
# A target whose toolchain is missing is reported as NOT RUN and fails the
# script: a cross check that was asked for and did not run is not a pass.
#
# windows   File.createOwnerOnly (tools/cross/owner_only.blz, its four tests)
#           and the descriptor it creates the file with, read back by
#           tools/cross/win_dacl.c. Wine keeps no security descriptor on a
#           file — it maps one to the Unix mode and back (a SetSecurityInfo
#           with a protected DACL reads back as the same synthesis) — so the
#           file's own DACL here is that mapping: the check on it is that
#           Everyone is absent from the owner-only file and present on
#           File.openWrite's beside it, the control. What the leaf hands
#           CreateFileA is read from the leaf's own builder.
#           FileStat.mode (tools/cross/file_mode.blz, tools/cross/win_mode.c):
#           the mapping from a DACL to the permission bits over descriptors
#           built in memory, the leaf's among them — wine keeps those as
#           Windows does — and File.stat's mode of the files wine maps, each
#           what the DACL wine reports for it grants.
#           Sockets: test/test_net_peer_gone.blz, all of it, on Winsock.
#           The stop chain: tools/cross/chain/'s programs, recorded under
#           wine, named by the driver (tools/stop_chain.sh) on the host and
#           judged by tools/cross/chain_check.sh. Not its runaway recursions:
#           wine cannot dispatch a stack overflow, so they — and every program
#           on macOS — run on GitHub's runners, by hand
#           (.github/workflows/stop-chain-platforms.yml).
#
# riscv64, ppc64el, s390x, mips64el
#           test/api_test_stop_chain.sh, unchanged — every program it builds
#           is a binary of that architecture run under qemu. The test runs in a
#           user and mount namespace of its own, where a binfmt_misc instance
#           (Linux 6.7+) hands that architecture's ELF files to qemu; nothing
#           outside the namespace changes. `gcc` there is the architecture's
#           compiler and the tools that read a binary are its own, first on
#           PATH: riscv64's GNU cross toolchain, else clang --target against a
#           Debian sysroot (tools/cross_sysroot.sh <arch>, fetched once into
#           build/cross_sysroots/) with LLVM's tools. A probe built with that
#           `gcc` must run and must have been compiled for the architecture,
#           or nothing was checked.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
. "$REPO/tools/stop_chain.sh"
BLITZC="$REPO/build/blitzc"
[ -x "$BLITZC" ] || { echo "cross_test: $BLITZC is missing — run ./blitz.sh rebuild" >&2; exit 1; }
export BLITZ_HOME="$REPO"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

FAILED=0
pass() { echo "  ok: $*"; }
fail() { echo "  FAIL: $*"; FAILED=1; }
not_run() { echo "  NOT RUN: $*"; FAILED=1; }
# same <what> <want file> <got file>: the lines are exactly these.
same() {
    if diff "$2" "$3" > "$TMP/diff" 2>&1; then pass "$1"; else fail "$1"; cat "$TMP/diff"; fi
}

# ── windows ─────────────────────────────────────────────────────────────────
WIN_CC=x86_64-w64-mingw32-gcc
# wine_run <exe> [args]: the program under wine, with wine's own diagnostics
# off, in a prefix of this script's own (build/cross_wineprefix, made on the
# first run), whose wineserver it ends when it is done. The server is kept up
# across the runs, started by a first program, which keeps the start-up of the
# prefix's services out of the program's stderr. An exception nothing handles
# starts wine's debugger, which waits: each run is bounded.
export WINEPREFIX="${BLITZ_CROSS_WINEPREFIX:-$REPO/build/cross_wineprefix}"
wine_run() { WINEDEBUG=-all timeout -k 5 120 wine "$@"; }
# lf <file>...: a Windows program's text-mode stream ends each line with
# \r\n, as it should; the lines it is compared with are the Linux test's.
lf() { sed -i 's/\r$//' "$@"; }
win_build() {   # win_build <file.blz> <out.exe>
    "$BLITZC" run "$1" "$TMP/$(basename "$2" .exe).c" > "$TMP/emit.log" 2>&1 || { cat "$TMP/emit.log"; return 1; }
    "$WIN_CC" $BLZ_CSEM $BLZ_CSIZE -static -I "$REPO/lib" "$TMP/$(basename "$2" .exe).c" -o "$2" ${3:-} -w
}
cross_windows() {
    echo "windows (mingw-w64 + wine)"
    if ! command -v "$WIN_CC" > /dev/null 2>&1 || ! command -v wine > /dev/null 2>&1; then
        not_run "needs $WIN_CC and wine on PATH"; return
    fi
    WINEDEBUG=-all wineserver -p > /dev/null 2>&1
    wine_run cmd /c exit > /dev/null 2>&1
    trap 'WINEDEBUG=-all wineserver -k > /dev/null 2>&1; rm -rf "$TMP"' EXIT

    # File.createOwnerOnly: the calls, then who may open what they made.
    local dir="$TMP/win_files" exe="$TMP/owner_only.exe"
    mkdir -p "$dir"
    if ! win_build "$REPO/tools/cross/owner_only.blz" "$exe"; then fail "owner_only.blz did not build for Windows"; return; fi
    BLITZ_CROSS_DIR="Z:$dir" wine_run "$exe" > "$TMP/owner_only.out" 2>&1
    lf "$TMP/owner_only.out"
    if grep -qxF "test result: ok. 4 passed; 0 failed" < <(tail -1 "$TMP/owner_only.out"); then

        pass "File.createOwnerOnly: created, written and read back; an existing path refused (File exists); a missing directory (No such file or directory)"
    else
        fail "File.createOwnerOnly's tests"; cat "$TMP/owner_only.out"
    fi
    "$WIN_CC" $BLZ_CSEM $BLZ_CSIZE -static -I "$REPO/lib" "$REPO/tools/cross/win_dacl.c" -o "$TMP/win_dacl.exe" -w \
        || { fail "win_dacl.c did not build"; return; }
    printf '%s\n' "owner self" "dacl protected" "ace allow 0x1f01df self" > "$TMP/leaf.want"
    wine_run "$TMP/win_dacl.exe" --leaf > "$TMP/leaf.got" 2>&1
    lf "$TMP/leaf.got"
    same "the descriptor CreateFileA is handed: owned by the user, a protected DACL, FILE_ALL_ACCESS less FILE_EXECUTE to the user alone" "$TMP/leaf.want" "$TMP/leaf.got"
    wine_run "$TMP/win_dacl.exe" "Z:$dir/owner_only.key" > "$TMP/key.dacl" 2>&1
    wine_run "$TMP/win_dacl.exe" "Z:$dir/default_mode.txt" > "$TMP/ctl.dacl" 2>&1
    lf "$TMP/key.dacl" "$TMP/ctl.dacl"
    if grep -q '^owner self$' "$TMP/key.dacl" && ! grep -q ' S-1-1-0' "$TMP/key.dacl" && grep -q ' S-1-1-0' "$TMP/ctl.dacl"; then
        pass "the file read back: owned by the user and no entry for Everyone, which File.openWrite's file beside it has"
    else
        fail "the owner-only file's DACL as wine reads it back"; echo "  -- owner_only.key"; cat "$TMP/key.dacl"; echo "  -- default_mode.txt"; cat "$TMP/ctl.dacl"
    fi

    # FileStat.mode: the bits a DACL grants (lib/preamble.h, __blitz_win_stat).
    # First the mapping, over descriptors that state each part of it.
    "$WIN_CC" $BLZ_CSEM $BLZ_CSIZE -static -I "$REPO/lib" "$REPO/tools/cross/win_mode.c" -o "$TMP/win_mode.exe" -w \
        || { fail "win_mode.c did not build"; return; }
    wine_run "$TMP/win_mode.exe" --cases > "$TMP/cases.got" 2>&1
    lf "$TMP/cases.got"
    if [ "$(grep -c '^ok ' "$TMP/cases.got")" -eq 15 ] && ! grep -qv '^ok ' "$TMP/cases.got"; then
        pass "a DACL's mode: 15 descriptors, File.createOwnerOnly's 0600 among them"
    else
        fail "a DACL's mode"; cat "$TMP/cases.got"
    fi
    # Then File.stat on files wine maps. Wine's DACL for a file is synthesized
    # from its Unix mode, and grants FILE_EXECUTE with every read: the owner's
    # entry is FILE_ALL_ACCESS for a file it may write (rwx), a read-only file's
    # 0x1e00a9 (r-x), Everyone's 0x1200a9 (r-x) when the Unix mode lets other
    # read, and no group entry. So the owner-only file reads 0o700 here, its
    # descriptor's 0o600 (the case above) on Windows; what the CRT's st_mode
    # read was 0o666 for both files, 0o444 for the read-only one.
    local mdir="$TMP/win_mode"
    mkdir -p "$mdir"
    chmod 0755 "$mdir"          # the directory: Everyone lists and traverses it
    printf 'x\n' > "$mdir/ro.txt"
    chmod 0444 "$mdir/ro.txt"   # wine maps it to FILE_ATTRIBUTE_READONLY
    if ! win_build "$REPO/tools/cross/file_mode.blz" "$TMP/file_mode.exe"; then fail "file_mode.blz did not build for Windows"; return; fi
    BLITZ_CROSS_DIR="Z:$mdir" wine_run "$TMP/file_mode.exe" > "$TMP/mode.got" 2>&1
    lf "$TMP/mode.got"
    printf '%s\n' "mode.key 448" "mode.txt 493" "ro.txt 365" ". 493" > "$TMP/mode.want"
    same "File.stat's mode is what the DACL grants: owner-only 0o700 (nobody else anything), File.openWrite's 0o755, a read-only file 0o555, the directory 0o755" "$TMP/mode.want" "$TMP/mode.got"

    # Sockets: a peer that has gone, a close in every state, a number that is none.
    if ! win_build "$REPO/test/test_net_peer_gone.blz" "$TMP/net.exe" "-lws2_32 -lbcrypt"; then fail "test_net_peer_gone.blz did not build for Windows"; return; fi
    wine_run "$TMP/net.exe" > "$TMP/net.out" 2>&1
    lf "$TMP/net.out"
    if grep -qE '^test result: ok\. [0-9]+ passed; 0 failed$' < <(tail -1 "$TMP/net.out"); then
        pass "sockets: test_net_peer_gone.blz on Winsock"
    else
        fail "test_net_peer_gone.blz"; cat "$TMP/net.out"
    fi

    # The stop chain: tools/cross/chain/'s programs, built as `blz run` builds
    # them (-g1 -DBLITZ_STOP_CHAIN), run under wine with the side file named,
    # named by the driver (blz_stop_chain) from the PE binary, and judged by
    # tools/cross/chain_check.sh. Not the runaway recursions (rec, ping,
    # task): wine cannot dispatch a stack overflow, and they run on a Windows
    # runner instead (.github/workflows/stop-chain-platforms.yml).
    local cdir="$TMP/win_chain" name names=(list bounds contract overflow qmain names) built=()
    mkdir -p "$cdir"
    for name in "${names[@]}"; do
        cp "$REPO/tools/cross/chain/$name.blz" "$cdir/"
        if ! ( cd "$cdir" && win_build "$name.blz" "$cdir/$name.exe" "-O0 $BLZ_CCHAIN" ); then
            fail "$name: did not build for Windows"; continue
        fi
        local rc=0
        ( cd "$cdir" && BLITZ_CRASH_FILE="Z:$cdir/$name.side" wine_run "$cdir/$name.exe" > "$cdir/$name.out" 2> "$cdir/$name.err" ) || rc=$?
        echo "$rc" > "$cdir/$name.rc"
        lf "$cdir/$name.err"
        ( cd "$cdir" && blz_stop_chain "$cdir/$name.exe" "$cdir/$name.side" "$REPO" 2>> "$cdir/$name.err" )
        built+=("$name")
    done
    if bash "$REPO/tools/cross/chain_check.sh" windows "$cdir" "${built[@]}" > "$cdir/check.out"; then
        sed 's/^ok: /  ok: /' "$cdir/check.out"
    else
        sed 's/^/  /' "$cdir/check.out"; FAILED=1
    fi
}

# ── Linux on other architectures (qemu user mode) ──────────────────────────
# linux_target <name>: the row of one architecture — T_CC, the C compiler that
# builds for it (a command, run as `gcc` inside the test); T_TOOLS, the prefix
# of the tools that read its binaries; T_QEMU; T_SYSROOT, the C library qemu
# runs it with (QEMU_LD_PREFIX); T_MACRO, what its compiler predefines, which
# the probe checks from a binary that ran. riscv64 is built by its GNU cross
# toolchain and read by its binutils. The others are built by clang --target
# against a Debian sysroot (tools/cross_sysroot.sh <arch>) and read by LLVM's
# tools, which read every architecture.
linux_target() {
    T_CC="" T_TOOLS="llvm-" T_QEMU="" T_SYSROOT="$REPO/build/cross_sysroots/$1" T_MACRO="" T_LD=""
    local triple=""
    case "$1" in
        riscv64)  T_CC=riscv64-linux-gnu-gcc T_TOOLS=riscv64-linux-gnu- T_QEMU=qemu-riscv64-static
                  T_SYSROOT=/usr/riscv64-linux-gnu T_MACRO="defined(__riscv) && __riscv_xlen == 64"; return ;;
        i386)     triple=i686-linux-gnu T_QEMU=qemu-i386-static T_MACRO="defined(__i386__)" ;;
        armhf)    triple=arm-linux-gnueabihf T_QEMU=qemu-arm-static T_MACRO="defined(__arm__) && defined(__ARM_PCS_VFP)" ;;
        ppc64el)  triple=powerpc64le-linux-gnu T_QEMU=qemu-ppc64le-static T_MACRO="defined(__powerpc64__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__" ;;
        s390x)    triple=s390x-linux-gnu T_QEMU=qemu-s390x-static T_MACRO="defined(__s390x__)" ;;
        # bookworm's crt objects carry no .note.GNU-stack, which lld refuses
        # to read as either stack unless told; and its libgcc.a, assembled by
        # GNU as, has absolute relocations in .eh_frame that lld refuses in a
        # position-independent executable, so the binaries are fixed-address
        # ones — whose image start is the load address (blz_chain_base).
        mips64el) triple=mips64el-linux-gnuabi64 T_QEMU=qemu-mips64el-static T_MACRO="defined(__mips64) && _MIPS_SIM == _ABI64" T_LD="-Wl,-z,execstack -no-pie" ;;
        loong64)  triple=loongarch64-linux-gnu T_QEMU=qemu-loongarch64-static T_MACRO="defined(__loongarch64)" ;;
        *) return 1 ;;
    esac
    T_CC="clang --target=$triple --sysroot=$T_SYSROOT -fuse-ld=lld $T_LD"
}
# The ones that run by default are the ones the runtime's signal half covers
# (lib/preamble.h, __blitz_chain_signal). i386, armhf and loong64 have rows so
# that naming one reproduces why it is not covered (DEBT(stop-chain-arch-unrun)):
# no Blitz program compiles for a 32-bit target, and qemu-loongarch64's signal
# frame stops the unwinder of a plain C program too.
LINUX_TARGETS=(riscv64 ppc64el s390x mips64el)

# cross_linux <name>: test/api_test_stop_chain.sh, unchanged, with every
# program it builds a binary of that architecture run under qemu.
cross_linux() {
    local name="$1"
    linux_target "$name"
    echo "$name (${T_CC%% *} + qemu user mode)"
    local t
    for t in "${T_CC%% *}" "$T_QEMU" "${T_TOOLS}addr2line" "${T_TOOLS}nm" "${T_TOOLS}objcopy" "${T_TOOLS}readelf" unshare; do
        command -v "$t" > /dev/null 2>&1 || { not_run "needs $t on PATH"; return; }
    done
    case "$T_CC" in clang*) command -v ld.lld > /dev/null 2>&1 || { not_run "needs ld.lld on PATH"; return; } ;; esac
    if [ ! -d "$T_SYSROOT/usr/include" ] && [ ! -d "$T_SYSROOT/include" ]; then
        not_run "needs the $name C library in $T_SYSROOT (tools/cross_sysroot.sh $name)"; return
    fi
    local bin="$TMP/$name.bin" qemu
    qemu=$(command -v "$T_QEMU")
    mkdir -p "$bin"
    printf '#!/bin/sh\nexec %s "$@"\n' "$T_CC" > "$bin/gcc"
    chmod +x "$bin/gcc"
    for t in addr2line nm objcopy objdump readelf; do
        command -v "${T_TOOLS}$t" > /dev/null 2>&1 && ln -s "$(command -v "${T_TOOLS}$t")" "$bin/$t"
    done
    # What binfmt_misc hands the binary to: qemu, whose own report of the
    # signal that ended the program ("qemu: uncaught target signal …") is not
    # the program's stderr and is taken out of it — as is this shell's report
    # of the same signal (fd 3 is the program's stderr, the shell's own goes to
    # /dev/null, as in blitz.sh's run). The program then ends as the signal
    # ended it, so its parent reads the same status.
    cat > "$bin/qemu-binfmt" <<SH
#!/usr/bin/env bash
ulimit -c 0
{ QEMU_LD_PREFIX="$T_SYSROOT" "$qemu" "\$@" 2> >(grep -v '^qemu: uncaught target signal' >&3); } 3>&2 2>/dev/null
rc=\$?
wait \$!
if [ \$rc -gt 128 ]; then trap - \$((rc - 128)); kill -s \$((rc - 128)) \$\$; fi
exit \$rc
SH
    chmod +x "$bin/qemu-binfmt"
    printf '#if !(%s)\n#error not the architecture asked for\n#endif\nint main(void){return 0;}\n' "$T_MACRO" > "$TMP/$name.probe.c"
    "$bin/gcc" "$TMP/$name.probe.c" -o "$TMP/$name.probe" 2> "$TMP/$name.probe.err" \
        || { fail "$name: the probe did not build"; cat "$TMP/$name.probe.err"; return; }   # cflags: not Blitz-emitted C
    # The entry is the probe's own ELF identification — class, byte order,
    # version, machine — whatever its OS/ABI byte and padding, for an
    # executable or a position-independent one (e_type 2 or 3), so every
    # binary the test builds for the architecture is handed to qemu.
    local id magic="" mask="" i b
    read -r -a id < <(od -An -tx1 -N20 -v "$TMP/$name.probe" | tr -s ' \n' '  ')
    for i in $(seq 0 19); do
        b="${id[$i]}"
        if [ "$i" -ge 7 ] && [ "$i" -le 15 ]; then magic+='\x00' mask+='\x00'; continue; fi
        # e_type's low byte: the first of the two in a little-endian binary.
        if { [ "$i" -eq 16 ] && [ "${id[5]}" = 01 ]; } || { [ "$i" -eq 17 ] && [ "${id[5]}" = 02 ]; }; then
            magic+="\\x$(printf '%02x' $((0x$b & 0xfe)))" mask+='\xfe'
        else
            magic+="\\x$b" mask+='\xff'
        fi
    done
    local reg=":blitz-$name:M::$magic:$mask:$bin/qemu-binfmt:"
    # The outer namespace maps this user to root, which mounting binfmt_misc
    # needs; the test runs in one beneath it mapped back to this user, so a
    # permission is what it is outside.
    local inner
    inner=$(cat <<SH
cd "$TMP" || exit 1
PATH="$bin:\$PATH"
"./$name.probe" || { echo "the probe did not run"; exit 3; }
echo "probe: a $name binary, run under qemu"
BLITZ_CC=gcc bash "$REPO/test/api_test_stop_chain.sh"
SH
)
    unshare --user --map-root-user --mount bash -c '
        mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc || { echo "no binfmt_misc instance for a user namespace (Linux 6.7+)"; exit 2; }
        printf "%s" "$1" > /proc/sys/fs/binfmt_misc/register || { echo "binfmt_misc refused the entry"; exit 2; }
        exec unshare --user --map-user="$2" --map-group="$3" bash -c "$4"' _ "$reg" "$(id -u)" "$(id -g)" "$inner" > "$TMP/$name.out" 2>&1
    local rc=$?
    sed 's/^/    /' "$TMP/$name.out"
    case $rc in
        0) if grep -q "^probe: a $name binary" "$TMP/$name.out" && grep -q '^ok' "$TMP/$name.out" && ! grep -q 'nothing was checked' "$TMP/$name.out"; then
               pass "test/api_test_stop_chain.sh on $name"
           else
               fail "test/api_test_stop_chain.sh on $name passed without checking anything"
           fi ;;
        2) not_run "$name: the namespace's binfmt_misc could not be set up" ;;
        *) fail "test/api_test_stop_chain.sh on $name" ;;
    esac
}

TARGETS=("$@")
[ ${#TARGETS[@]} -eq 0 ] && TARGETS=(windows "${LINUX_TARGETS[@]}")
for target in "${TARGETS[@]}"; do
    if [ "$target" = windows ]; then cross_windows
    elif linux_target "$target"; then cross_linux "$target"
    else echo "cross_test: unknown target '$target' (windows ${LINUX_TARGETS[*]} i386 armhf loong64)" >&2; exit 2
    fi
done
exit $FAILED
