#!/usr/bin/env bash
#
# The shadow probe over the repo's own Blitz: is every binding emitted under
# the one C name its declaration was given? And the binding probe: does every
# use of a local binding carry the binding's identity?
#
# WHY. A binding whose name is already bound where it is declared gets a C name
# of its own (TC_name_binding in src/typechecker.blz): `y__s1` for an inner `y`,
# so C cannot hide the outer `y` from the inner one's initializer or from a
# `defer` fired inside the inner scope. Every emission site that writes a
# binding — its declaration, a read, a capture, a parameter list, a wrapper
# codegen writes around it — has to write that name (ASTNode_c_name). A site
# that writes the lexeme instead compiles whenever the binding does not shadow,
# which is nearly always, and reads the WRONG binding when it does: the defect
# the renaming exists to remove, back at one site.
#
# HOW. With BLITZ_SHADOW_PROBE set the compiler gives EVERY declared binding a
# C name of its own (`x__s0`), so a site that writes a lexeme names an
# undeclared identifier in every program that reaches it, not only in one that
# shadows. Each input is compiled under the probe (a checked build, as `blz
# test` compiles) and its C syntax-checked; an input whose probe C fails while
# its ordinary C passes names such a site. The compiler compiling itself is one
# of the inputs, and it has to be accepted: its emission reaches most of codegen.
# The runtime's header is read precompiled (tools/pch.sh), made in this run's own
# scratch: what is asked is of the names the program's own C writes.
#
# THE BINDING PROBE rides on the same compile. A pass keys what it learns about
# a variable by the binding's identity (ASTNode.binding_id), given where the
# binding is declared (TC_identify_binding) and copied onto each use where the
# typechecker resolves it (Symbol_resolve_binding). A use no walk resolved
# carries no id, and a pass reads it as no local at all — unsound for a pass
# that keeps facts, and silent: every program still compiles. With
# BLITZ_BINDING_PROBE set the compiler reports every Identifier spelled like a
# binding of its top-level declaration that carries no id
# (src/binding_probe.blz); any such line fails the run. The uses that do carry
# one are summed and printed, and a total of 0 fails: a compiler that gives no
# ids reports no miss.
#
# USAGE
#   tools/shadow_probe.sh [binary]     # one line per input that names a site or a miss; exit 1 if any

set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2

BIN="${1:-build/blitzc}"
BIN="$(realpath "$BIN")" || exit 2
[ -x "$BIN" ] || { echo "shadow_probe.sh: '$BIN' is not an executable compiler" >&2; exit 2; }
. "$REPO/tools/cflags.sh"
. "$REPO/tools/pch.sh"
export BLZ_PCH_ROAD=shadow

TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT
export BIN TMPD REPO

# The files of src/ are compiled without the lifetime model: a binding's name and id
# are none of its business, and that src/ is accepted is the corpus pass's question
# (tools/corpus_emit.sh). The others keep it: a `rejects` unit that only the model
# refuses would be accepted without it and handed to gcc, which costs more.
probe_one() {
    local f="$1" k pch c_only=""
    case "${f#./}" in src/*) c_only=--c-only ;; esac
    k="$TMPD/$(printf %s "$f" | tr / _)"
    BLITZ_SHADOW_PROBE=1 BLITZ_BINDING_PROBE=1 timeout 120 "$REPO/tools/blzc.sh" $c_only "$BIN" run "$f" "$k.p.c" $BLZ_CHECKED >/dev/null 2>"$k.p.err"
    local rc=$?
    grep -h '^BINDINGPROBE miss' "$k.p.err" | sed "s|^|$f: |" > "$k.miss"
    grep -h '^BINDINGPROBE count' "$k.p.err" > "$k.count"
    [ "$rc" -eq 0 ] || return 0
    pch="$(blz_pch_args gcc "$REPO/lib" "$TMPD" "$k.p.c" $BLZ_CSEM $BLZ_CRETIRE -fsyntax-only -w)"
    gcc $BLZ_CSEM $BLZ_CRETIRE $pch -I "$REPO/lib" -fsyntax-only -w "$k.p.c" 2>"$k.p.gcc" && return 0
    timeout 120 "$REPO/tools/blzc.sh" $c_only "$BIN" run "$f" "$k.n.c" $BLZ_CHECKED >/dev/null 2>&1 || return 0
    gcc $BLZ_CSEM $BLZ_CRETIRE -I "$REPO/lib" -fsyntax-only -w "$k.n.c" 2>/dev/null || return 0
    printf '%s: %s\n' "$f" "$(grep -m1 'error' "$k.p.gcc")" > "$k.hit"
}
export -f probe_one

# A compiler that does not rename under the probe would pass every input.
printf 'fn main()\n    const x: i64 = 1\n    println(x)\nend\n' > "$TMPD/fixture.blz"
if ! BLITZ_SHADOW_PROBE=1 "$BIN" run "$TMPD/fixture.blz" "$TMPD/fixture.c" >/dev/null 2>&1 \
   || ! grep -q 'x__s0' "$TMPD/fixture.c"; then
    echo "shadow_probe.sh: '$BIN' does not rename bindings under BLITZ_SHADOW_PROBE — is it built with TC_name_binding?" >&2
    exit 2
fi
# ... nor would a compiler that gives no ids: the binding probe must count
# identified uses on a fixture with two bindings of one name, and find no miss.
printf 'fn main()\n    for i in 0 .. 2\n        println(i)\n    end\n    for i in 0 .. 2\n        println(i)\n    end\nend\n' > "$TMPD/fixture2.blz"
fixture="$(BLITZ_BINDING_PROBE=1 "$BIN" run "$TMPD/fixture2.blz" "$TMPD/fixture2.c" 2>&1 >/dev/null | grep '^BINDINGPROBE count')"
if [ -z "$fixture" ] || [ "$(printf '%s' "$fixture" | cut -f2)" -lt 2 ] || [ "$(printf '%s' "$fixture" | cut -f3)" != "0" ]; then
    echo "shadow_probe.sh: '$BIN' does not identify bindings under BLITZ_BINDING_PROBE (fixture: '${fixture:-no count line}') — is it built with TC_identify_binding?" >&2
    exit 2
fi
# ... and a discard inside an arm whose pattern is `_` is no use of a binding.
printf 'fn f() -> Result<i64>\n    return Ok(1)\nend\nfn main()\n    match f()\n        case Ok(v) => println(v)\n        case Error(_) =>\n            _ = f()\n    end\nend\n' > "$TMPD/fixture3.blz"
fixture="$(BLITZ_BINDING_PROBE=1 "$BIN" run "$TMPD/fixture3.blz" "$TMPD/fixture3.c" 2>&1 >/dev/null | grep '^BINDINGPROBE count')"
if [ -z "$fixture" ] || [ "$(printf '%s' "$fixture" | cut -f3)" != "0" ]; then
    echo "shadow_probe.sh: the binding probe takes a discard's '_' for a use of a pattern's '_' (fixture: '${fixture:-no count line}')" >&2
    exit 2
fi

. "$REPO/tools/fanout.sh"   # the width: jobs lowered to what memory holds
bash tools/blz_corpus.sh all \
    | xargs -0 -P "$(blz_fanout_jobs)" -I{} bash -c 'probe_one "{}"'

hits="$(find "$TMPD" -name '*.hit' -exec cat {} + | sort)"
misses="$(find "$TMPD" -name '*.miss' -exec cat {} + | sort)"
uses="$(find "$TMPD" -name '*.count' -exec cat {} + | awk -F'\t' '{ s += $2 } END { print s + 0 }')"
fail=0
if [ -n "$hits" ]; then
    printf '%s\n' "$hits"
    echo "shadow_probe.sh: $(printf '%s\n' "$hits" | wc -l) input(s) whose C writes a binding's lexeme where its C name belongs" >&2
    fail=1
fi
if [ -n "$misses" ]; then
    printf '%s\n' "$misses"
    echo "shadow_probe.sh: $(printf '%s\n' "$misses" | wc -l) use(s) of a local binding carry no binding id — resolve them where the typechecker meets them (Symbol_resolve_binding)" >&2
    fail=1
fi
if [ "$uses" -eq 0 ]; then
    echo "shadow_probe.sh: no input reported an identified use — the binding probe checked nothing" >&2
    fail=1
fi
# The compiler's own source reaches most of codegen, so a run where it was refused, or
# not listed, is no answer (only an accepted input's C reaches gcc).
if [ ! -e "$TMPD/._src_main.blz.p.gcc" ]; then
    echo "shadow_probe.sh: src/main.blz is not among the accepted inputs" >&2
    fail=1
fi
[ "$fail" -eq 0 ] || exit 1
echo "shadow_probe.sh: every binding of every input is written under its C name (the files of src/ compiled without the lifetime model)"
echo "shadow_probe.sh: $uses uses of a local binding carry its id, over $(find "$TMPD" -name '*.count' -size +0 | wc -l) accepted inputs"
