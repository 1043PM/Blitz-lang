#!/usr/bin/env bash
#
# NO BINDING LETS C CHOOSE ITS TYPE — the gate on the C the compiler emits.
#
# WHAT IT CATCHES. `__auto_type x = <init>` declares `x` with whatever type C
# gives the INITIALIZER, and C types an initializer by its own rules, not
# Blitz's: the literal `0` is a 32-bit `int`, a comparison is an `int`, an enum
# constant is an `int`, `u8 + u8` is promoted to `int`. So a binding Blitz
# checked as an i64 was compiled as an int, and `mut total = 0` accumulating
# past 2^31 printed 205032704 for 4500000000 — no diagnostic at any layer,
# because every layer that had a type for `total` agreed it was an i64. The
# typechecker records the binding's type (ASTNode.value_ty) and codegen
# declares the variable with it (CodeGen_binding_c_type), or stops with
# E_DECL_TYPE when it has none.
#
# WHAT IT ADMITS. One kind of declaration may still let C deduce its type: an
# internal temporary whose initializer's C type IS its Blitz type — a
# `Result<T>`-typed expression (an aggregate: no promotion, no literal default),
# a pointer, an element read out of a typed array. Codegen marks each one by
# NAME, with the `__exact_` prefix, at the one place it emits it, next to the
# argument for why it qualifies. Everything else is reported, with the source
# position the `#line` directives map it to. A new temporary therefore has to
# opt in by name at its emission site, where its justification is written —
# the prefix is not a list kept here that could drift from codegen.
#
# SCOPE. Every .blz this repo owns (tools/blz_corpus.sh — the same predicate as
# the spelling and emission gates), read from the pass that compiles it once for
# every gate (tools/corpus_emit.sh) — a definitions-only module included, since
# its C reaches GCC too; an input that does not compile (a negative test) emits
# no C and is skipped. Files may also be
# named on the command line.
#
# NON-VACUITY. `--self-test` feeds the scanner one declaration it must report
# and one it must admit. Run against the compiler from BEFORE binding types were
# declared, over this corpus, it reported 1,370 binding declarations in 213
# files — `benchmark/for_loop/for_loop.blz:2` (`const N = 100000000`, the
# literal-initialized shape of the defect above) among them — besides 3,633
# then-unprefixed temporaries.
#
# Usage:
#   tools/lint_auto_type.sh [--bin <blitzc>] [file.blz ...]
#   tools/lint_auto_type.sh --self-test
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2
BIN="build/blitzc"

# Report every `__auto_type` whose declared name lacks the `__exact_` prefix,
# as <source-file>:<source-line>: <declaration>. The position is the one the
# nearest preceding `#line N "file"` maps the C line to.
scan() {
    awk -v cfile="$1" '
        /^#line [0-9]+ "/ {
            src = $3; gsub(/"/, "", src); sline = $2 - 1; next
        }
        {
            sline++
            # A string literal is text, not a declaration: a program that
            # names the keyword in a string (the compiler`s own C-word table)
            # declares nothing with it.
            rest = $0
            gsub(/"([^"\\]|\\.)*"/, "\"\"", rest)
            while ((p = index(rest, "__auto_type")) > 0) {
                rest = substr(rest, p + length("__auto_type"))
                name = rest; sub(/^[ \t]+/, "", name)
                if (substr(name, 1, 8) != "__exact_") {
                    decl = "__auto_type " name; sub(/[;=].*/, "", decl); sub(/[ \t]+$/, "", decl)
                    where = (src != "") ? src ":" sline : cfile
                    print where ": " decl
                }
            }
        }' "$2"
}

# One EXIT trap, set before any scratch is made, names all of it.
trap 'rm -rf ${tmp:+"$tmp"} ${WORK:+"$WORK"} ${OWN_PASS:+"$OWN_PASS"}' EXIT
if [ "${1:-}" = "--self-test" ]; then
    tmp="$(mktemp -d)"
    printf '#line 7 "probe.blz"\n    __auto_type total = 0;\n    ({ __auto_type __exact_q = (f()); __exact_q.value; });\n    if (String_eq(w, String_from("__auto_type \\" x"))) { }\n' > "$tmp/t.c"
    out="$(scan t.c "$tmp/t.c")"
    if [ "$out" = "probe.blz:7: __auto_type total" ]; then
        echo "self-test: a binding declaration is reported; an __exact_ temporary and a string literal are admitted ✓"
        exit 0
    fi
    echo "self-test: FAILED — scanner output was:"; echo "$out"
    exit 1
fi

if [ "${1:-}" = "--bin" ]; then BIN="$2"; shift 2; fi
[ -x "$BIN" ] || { echo "✗ not executable: $BIN" >&2; exit 2; }

WORK="$(mktemp -d)"
case "$BIN" in /*) ;; *) BIN="$REPO/$BIN" ;; esac
if [ "$#" -gt 0 ]; then
    printf '%s\0' "$@" > "$WORK/files"
    # Each input writes its own findings file: parallel writers sharing one pipe
    # can interleave a line mid-write once a flush exceeds PIPE_BUF. The
    # compiler runs with the work directory as its CWD (imports resolve through
    # BLITZ_HOME), so anything it writes lands there and not in the
    # checkout — a gate must not edit the tree it checks.
    one() {
        local f="$1" key abs
        case "$f" in /*) abs="$f" ;; *) abs="$REPO/${f#./}" ;; esac
        key="$(echo "$f" | tr '/' '_')"
        ( cd "$WORK" && BLITZ_HOME="$REPO" "$REPO/tools/blzc.sh" "$BIN" "$abs" "$WORK/$key.c" ) > /dev/null 2>&1 || return 0
        scan "$f" "$WORK/$key.c" > "$WORK/$key.found"
    }
    export -f one scan; export BIN WORK REPO
    . "$REPO/tools/fanout.sh"   # the width: jobs lowered to what memory holds
    xargs -0 -P "$(blz_fanout_jobs)" -I{} bash -c 'one "$1"' _ {} < "$WORK/files"
else
    # The whole corpus: the C of the one pass that compiles it (tools/corpus_emit.sh).
    PASS="$(tools/corpus_emit.sh --for "$BIN")" || exit 2
    [ "$PASS" = "${BLITZ_CORPUS_EMIT:-}" ] || OWN_PASS="$PASS"
    cp "$PASS/files" "$WORK/files"
    while IFS=$'\t' read -r key rc f; do
        [ "$rc" = 0 ] && [ -s "$PASS/u/$key.c" ] || continue
        scan "$f" "$PASS/u/$key.c" > "$WORK/$key.found"
    done < "$PASS/index.tsv"
fi
find "$WORK" -name '*.found' -exec cat {} + | sed "s#^$REPO/##; s#^\./##" | sort -u > "$WORK/found"

# An input that fails to compile is skipped, so a run in which NOTHING compiled
# would pass having checked nothing — refuse that instead.
compiled="$(find "$WORK" -name '*.found' | wc -l)"
if [ "$compiled" -eq 0 ]; then
    echo "✗ no input compiled — the scan checked nothing (is $BIN a working compiler?)"
    exit 1
fi
n="$(wc -l < "$WORK/found")"
if [ "$n" -gt 0 ]; then
    echo "✗ $n binding declaration(s) let C choose the type (\`__auto_type\` without the \`__exact_\` prefix):"
    sed 's/^/    /' "$WORK/found"
    echo "  A binding is declared with the type the checker recorded for it (CodeGen_binding_c_type)."
    echo "  Only a temporary whose initializer's C type IS its Blitz type may use __auto_type, and it"
    echo "  says so by its __exact_ name at the emission site."
    exit 1
fi
echo "✓ no binding declaration lets C choose its type ($compiled of $(tr -cd '\0' < "$WORK/files" | wc -c) inputs compiled and scanned)"
