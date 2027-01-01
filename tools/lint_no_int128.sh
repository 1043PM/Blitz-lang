#!/usr/bin/env bash
#
# NO __int128 IN THE RUNTIME OR IN ANY EMITTED C — the 32-bit target gate (#537).
#
# WHY. Neither gcc nor clang provides `__int128` on 32-bit targets (`gcc -m32`,
# `wasm32-wasip1`, 32-bit ARM/RISC-V). One implementation runs on every target:
# range checks and loop-verifier arithmetic use `__builtin_{add,sub,mul}_overflow`
# on 64-bit integers, and values that must span `i64` and `u64` together (wide
# contract evaluation, contract stop/trace formatting, Ed25519 field products)
# use two-word 64-bit structs (`__blitz_i128`, `e_u128`). An `#ifdef
# __SIZEOF_INT128__` fork is banned too, so 32-bit and 64-bit execute the same
# code path.
#
# WHAT. Scans:
#   1. Every header in `lib/*.h` (comments stripped, line numbers preserved) for
#      `__int128` or `__SIZEOF_INT128__`.
#   2. Every C file the compiler emits across the repo corpus
#      (`tools/corpus_emit.sh`), mapping any hit back to its `.blz` line via
#      `#line` directives. What is in a string there is not read: it is a text,
#      and nothing of the program is of a type that it names. The compiler's own
#      C has one, the start of the question about a C binding
#      (src/extern_ask.blz), which a C compiler of its own reads, and which
#      takes the type only where `__SIZEOF_INT128__` says that there is one.
#      The questions themselves (`//? ` lines) are read, and name none.
#
# NON-VACUITY. `--self-test` feeds the header scanner a file with `__int128` in
# comments (admitted) and in code (reported), and feeds the emitted-C scanner a
# `#line`-mapped `__int128` temporary (reported at its source line), a string that
# names the type (admitted), a cast to it beside such a string (reported), and
# one between a quotation mark, as a character, and a string (reported).
#
# Usage:
#   tools/lint_no_int128.sh [--bin <blitzc>] [file.blz ...]
#   tools/lint_no_int128.sh --self-test
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2
BIN="build/blitzc"

# Scan a C header for __int128 or __SIZEOF_INT128__ outside // and /* */ comments.
scan_header() {
    awk '
        {
            line = $0
            out = ""
            i = 1
            n = length(line)
            while (i <= n) {
                if (in_block) {
                    j = index(substr(line, i), "*/")
                    if (j == 0) { i = n + 1; break }
                    in_block = 0
                    i += j + 1
                    continue
                }
                c = substr(line, i, 1)
                c2 = substr(line, i, 2)
                if (c == "\"" || c == "\047") {
                    q = c; out = out c; i++
                    while (i <= n) {
                        ch = substr(line, i, 1)
                        out = out ch
                        if (ch == "\\") {
                            i++
                            if (i <= n) out = out substr(line, i, 1)
                        } else if (ch == q) {
                            break
                        }
                        i++
                    }
                    i++
                    continue
                }
                if (c2 == "//") break
                if (c2 == "/*") { in_block = 1; i += 2; continue }
                out = out c
                i++
            }
            if (out ~ /(__int128|__SIZEOF_INT128__)/) {
                sub(/^[ \t]+/, "", out)
                printf "%s:%d: %s\n", FILENAME, FNR, out
            }
        }' "$@"
}

# Scan emitted C for __int128 or __SIZEOF_INT128__, mapping to #line source.
scan_emitted() {
    awk -v cfile="$1" '
        /^#line [0-9]+ "/ {
            src = $3; gsub(/"/, "", src); sline = $2 - 1; next
        }
        {
            sline++
            if ($0 ~ /(__int128|__SIZEOF_INT128__)/) {
                code = $0; gsub(/"([^"\\]|\\.)*"|\047([^\047\\]|\\.)*\047/, "\"\"", code)
                if (code !~ /(__int128|__SIZEOF_INT128__)/) next
                text = $0; sub(/^[ \t]+/, "", text)
                where = (src != "") ? src ":" sline : cfile ":" FNR
                print where ": " text
            }
        }' "$2"
}

# One EXIT trap, set before any scratch is made, names all of it.
trap 'rm -rf ${tmp:+"$tmp"} ${WORK:+"$WORK"} ${OWN_PASS:+"$OWN_PASS"}' EXIT
if [ "${1:-}" = "--self-test" ]; then
    tmp="$(mktemp -d)"
    cat > "$tmp/bad.h" <<'EOF'
// A single-line comment naming __int128 is prose, not code.
/* A block comment naming
   __int128 is prose too. */
typedef unsigned __int128 u128;
#ifdef __SIZEOF_INT128__
#endif
EOF
    cat > "$tmp/bad.c" <<'EOF'
#line 17 "probe.blz"
    __int128 wide = 0;
    say("a \"typedef __int128 t;\"");
    say("__int128", (__int128)1);
EOF
    printf '    if (c == \047\042\047) { __int128 w = 0; say("x"); }\n    if (c == \047\\\047\047) say("__int128");\n' >> "$tmp/bad.c"
    h_out="$(scan_header "$tmp/bad.h" | sed "s#^$tmp/##")"
    c_out="$(scan_emitted bad.c "$tmp/bad.c")"
    want_h=$'bad.h:4: typedef unsigned __int128 u128;\nbad.h:5: #ifdef __SIZEOF_INT128__'
    want_c=$'probe.blz:17: __int128 wide = 0;\nprobe.blz:19: say("__int128", (__int128)1);\nprobe.blz:20: if (c == \047\042\047) { __int128 w = 0; say("x"); }'
    if [ "$h_out" = "$want_h" ] && [ "$c_out" = "$want_c" ]; then
        echo "self-test: __int128 in headers and emitted C is reported; comments, and strings of emitted C, are admitted ✓"
        exit 0
    fi
    echo "self-test: FAILED"
    echo "  header got: [$h_out]"
    echo "  emitted got: [$c_out]"
    exit 1
fi

if [ "${1:-}" = "--bin" ]; then BIN="$2"; shift 2; fi
[ -x "$BIN" ] || { echo "✗ not executable: $BIN" >&2; exit 2; }

FAIL=0
shopt -s nullglob
HEADERS=(lib/*.h)
if [ "${#HEADERS[@]}" -eq 0 ]; then
    echo "✗ lint_no_int128: no lib/*.h files found" >&2
    exit 1
fi
HBAD="$(scan_header "${HEADERS[@]}")"
if [ -n "$HBAD" ]; then
    echo "✗ __int128 in lib/ headers (breaks 32-bit targets; #537):"
    sed 's/^/    /' <<< "$HBAD"
    FAIL=1
fi

WORK="$(mktemp -d)"
case "$BIN" in /*) ;; *) BIN="$REPO/$BIN" ;; esac
if [ "$#" -gt 0 ]; then
    printf '%s\0' "$@" > "$WORK/files"
    one() {
        local f="$1" key abs
        case "$f" in /*) abs="$f" ;; *) abs="$REPO/${f#./}" ;; esac
        key="$(echo "$f" | tr '/' '_')"
        ( cd "$WORK" && BLITZ_HOME="$REPO" "$BIN" "$abs" "$WORK/$key.c" ) > /dev/null 2>&1 || return 0
        scan_emitted "$f" "$WORK/$key.c" > "$WORK/$key.found"
    }
    export -f one scan_emitted; export BIN WORK REPO
    . "$REPO/tools/fanout.sh"   # the width: jobs lowered to what memory holds
    xargs -0 -P "$(blz_fanout_jobs)" -I{} bash -c 'one "$1"' _ {} < "$WORK/files"
else
    PASS="$(tools/corpus_emit.sh --for "$BIN")" || exit 2
    [ "$PASS" = "${BLITZ_CORPUS_EMIT:-}" ] || OWN_PASS="$PASS"
    cp "$PASS/files" "$WORK/files"
    while IFS=$'\t' read -r key rc f; do
        [ "$rc" = 0 ] && [ -s "$PASS/u/$key.c" ] || continue
        scan_emitted "$f" "$PASS/u/$key.c" > "$WORK/$key.found"
    done < "$PASS/index.tsv"
fi
find "$WORK" -name '*.found' -exec cat {} + | sed "s#^$REPO/##; s#^\./##" | sort -u > "$WORK/found"

compiled="$(find "$WORK" -name '*.found' | wc -l)"
if [ "$compiled" -eq 0 ]; then
    echo "✗ no input compiled — the scan checked nothing (is $BIN a working compiler?)"
    exit 1
fi
n="$(wc -l < "$WORK/found")"
if [ "$n" -gt 0 ]; then
    echo "✗ $n __int128 site(s) in emitted C (breaks 32-bit targets; #537):"
    sed 's/^/    /' "$WORK/found"
    FAIL=1
fi

[ "$FAIL" -eq 0 ] || exit 1
echo "✓ no __int128 in lib/ (${#HEADERS[@]} headers) or in emitted C ($compiled of $(tr -cd '\0' < "$WORK/files" | wc -c) inputs compiled and scanned)"
