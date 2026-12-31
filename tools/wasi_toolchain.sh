# THE TOOLCHAIN A wasm32-wasip1 BUILD USES — FOUND IN ONE PLACE.
#
# Sourced by blitz.sh (`blz run --target=wasm32-wasip1`) and by
# tools/lint_wasm_target.sh, so the build and the gate that checks it look in
# the same places. Each piece can be named in the environment; otherwise:
#   WASI_CC       clang — wasi-sdk's when /opt/wasi-sdk is installed, else PATH's
#   WASI_SYSROOT  the first of /usr/share/wasi-sysroot (distribution packages:
#                 wasi-libc + wasi-compiler-rt) and /opt/wasi-sdk/share/wasi-sysroot
#   WASMTIME      wasmtime from PATH
#
# blz_wasi_toolchain <need_runtime> sets WASI_CLANG, WASI_SYSROOT_DIR, WASMTIME
# and WASI_MISSING: empty when everything needed is present, else what is
# missing and how to get it. It never exits; the caller decides what a missing
# toolchain means for it.

blz_wasi_toolchain() {
    local need_runtime="$1" d
    WASI_MISSING=""
    WASI_CLANG="${WASI_CC:-}"
    if [ -z "$WASI_CLANG" ]; then
        if [ -x /opt/wasi-sdk/bin/clang ]; then WASI_CLANG=/opt/wasi-sdk/bin/clang; else WASI_CLANG=clang; fi
    fi
    WASI_SYSROOT_DIR="${WASI_SYSROOT:-}"
    if [ -z "$WASI_SYSROOT_DIR" ]; then
        for d in /usr/share/wasi-sysroot /opt/wasi-sdk/share/wasi-sysroot; do
            if [ -d "$d" ]; then WASI_SYSROOT_DIR="$d"; break; fi
        done
    fi
    WASMTIME="${WASMTIME:-wasmtime}"
    if ! command -v "$WASI_CLANG" > /dev/null 2>&1; then
        WASI_MISSING="clang ('$WASI_CLANG' is none): install clang or wasi-sdk, or set WASI_CC"
    elif [ -n "${WASI_SYSROOT:-}" ] && [ ! -d "$WASI_SYSROOT/include" ]; then
        WASI_MISSING="a WASI sysroot, and WASI_SYSROOT='$WASI_SYSROOT' has no include/ directory"
    elif [ -z "$WASI_SYSROOT_DIR" ] || [ ! -d "$WASI_SYSROOT_DIR/include" ]; then
        WASI_MISSING="a WASI sysroot (none in /usr/share/wasi-sysroot and /opt/wasi-sdk/share/wasi-sysroot): install wasi-libc and wasi-compiler-rt, or wasi-sdk, or set WASI_SYSROOT"
    elif [ "$need_runtime" = "1" ] && ! command -v "$WASMTIME" > /dev/null 2>&1; then
        WASI_MISSING="'$WASMTIME' to run the module: install wasmtime, or set WASMTIME"
    fi
}
