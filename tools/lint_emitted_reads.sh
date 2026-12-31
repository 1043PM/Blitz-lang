#!/usr/bin/env bash
#
# A PASS THAT DROPS A RUN-TIME CHECK READS EVERY CALL THE EMITTED PROGRAM MAKES.
#
# WHY. Three passes leave a run-time check out of the emitted C because of a
# proof that nothing between two points can change what the check reads: the
# range pass (an overflow check, ASTNode.ovf_proven), loop versioning (the
# bounds and overflow checks of a loop's check-free copy, ASTNode.lv_ok) and
# the liveness elision (a generation check an earlier one covers,
# ASTNode.lv_plan). "Nothing can change it" is a claim about the code that
# RUNS, and the emitted C calls more than the call nodes spell: a field write
# and a struct literal run an invariant check, an interpolation a Show helper,
# a machine event its clauses. The typechecker records each of those on the
# node where it decides the lowering (src/tc_emitted.blz). A pass that asks
# what a call's callee may do and never asks for that record proves its claim
# about a program with fewer calls than the one that runs — which is how a
# loop whose body built a struct with an invariant read past the end of a Vec
# its invariant had shortened, with every checker accepting it (#1630).
#
# WHAT. A check is dropped by a function that WRITES one of the three marks
# (`.ovf_proven = true`, `.lv_ok = true`, `.lv_plan = <a plan>`). Every file of src/ that defines
# such a function, or calls one by name, decides for it; and each of those
# files that reads a call's callees (ASTNode_callees_n / ASTNode_callees_at)
# must also read the emitted calls: by name through the one accessor that lists
# them all (ASTNode_emitted_n / ASTNode_emitted_at), or as call nodes with their
# operands (ASTNode_emit_call), which the second rule below holds to the whole
# record. The functions and the files are
# read off the source on every run, never listed here: a fourth pass that
# drops a check is held to the rule the day it writes its mark.
#
# AND THE WHOLE RECORD. The record has two halves: the calls of the body as
# written, kept as call nodes (ASTAnnex.emit_calls, read with
# ASTNode_emit_call), and the calls only an instance of a generic body makes
# (ASTAnnex.inst_emits and own_calls: `f"{x}"` of a `T` calls the Show helper
# of each type `T` is). A walk that reads the first half alone answers for the
# template and for no instance of it. So every file of src/ that reads the
# call nodes (ASTNode_emit_call) must read the instance record too (inst_emits,
# own_calls, ASTNode_emitted_n / ASTNode_emitted_at, ASTNode_inst_emit*) — or
# say that it does not, on a `// DEBT(<slug>):` line that names `inst_emits`,
# which `blz lint-docs` holds to an entry in docs/ai/ROADMAP.md.
#
# Usage: tools/lint_emitted_reads.sh [--self-test]     (exit 1 on a violation)
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${EMITTED_READS_SRC:-$REPO/src}"

CALLEES='\bASTNode_callees_(n|at)\('
EMITTED='\bASTNode_(emitted_n|emitted_at|emit_call)\('
NODES='\bASTNode_emit_call\('
INSTANCE='inst_emits|own_calls|\bASTNode_emitted_(n|at)\(|\bASTNode_inst_emit'
DEBT_LINE='DEBT\([a-z0-9-]+\):.*inst_emits'

# The functions whose body writes a mark, one per line. Clearing one (`= false`,
# `lv_plan = 0`: a node's first state, the check kept) drops nothing.
mark_fns() {
    awk '
        FNR == 1 { fn = "" }       # (a mark in the head of a file is of no function, the last one of the file before it least)
        /^(pub +)?(generic +)?fn +/ { fn = $0; sub(/^(pub +)?(generic +)?fn +/, "", fn); sub(/[^A-Za-z0-9_].*/, "", fn) }
        fn == "" { next }
        /[.](ovf_proven|lv_ok) *= *true/ { print fn }
        /[.]lv_plan *= / && !/[.]lv_plan *= *0 *$/ { print fn }
    ' $(ls "$SRC"/*.blz | grep -v '_test\.blz$') | sort -u
}

# The files that define one of them or call one by name.
proof_files() {
    local fns
    fns=$(mark_fns | paste -sd'|')
    [ -n "$fns" ] || return 0
    grep -lE "\\b($fns)\\(" $(ls "$SRC"/*.blz | grep -v '_test\.blz$') | sort -u
}

scan() {
    local f bad=0
    while IFS= read -r f; do
        grep -qE "$CALLEES" "$f" || continue
        if ! grep -qE "$EMITTED" "$f"; then
            echo "✗ ${f#"$REPO"/}: judges a call by its callee (ASTNode_callees_n / ASTNode_callees_at) for a pass that drops a run-time check, and never reads the calls the emitted program makes with no call node (ASTNode_emitted_n / ASTNode_emitted_at). An invariant check, a Show helper and a machine event's clauses are calls: ask of every node what a written call is asked." >&2
            bad=1
        fi
    done < <(proof_files)
    # The second rule, of every file: the call nodes are half the record.
    for f in $(ls "$SRC"/*.blz | grep -v '_test\.blz$'); do
        # The line that defines the accessor reads nothing. (No pipe: `grep -q` stops at the
        # first match, and in a file past a pipe's buffer the writer's SIGPIPE would be the
        # status, so a file that reads them was skipped as one that does not.)
        grep -qE "$NODES" < <(grep -vE '^(pub +)?fn +ASTNode_emit_call\(' "$f") || continue
        grep -qE "$INSTANCE" "$f" && continue
        grep -qE "$DEBT_LINE" "$f" && continue
        echo "✗ ${f#"$REPO"/}: reads the calls the emitted program makes as call nodes (ASTNode_emit_call: ASTAnnex.emit_calls, the body as written) and never the calls an instance of a generic body makes (ASTAnnex.inst_emits, own_calls; ASTNode_emitted_n / ASTNode_emitted_at list both). \`f\"{x}\"\` of a \`T\` calls the Show helper of each type \`T\` is: read the instance record where the call nodes are read, or state the limit on a \`// DEBT(<slug>):\` line that names inst_emits." >&2
        bad=1
    done
    return $bad
}

if [ "${1:-}" = "--self-test" ]; then
    T="$(mktemp -d "${TMPDIR:-/tmp}/lint_emitted_reads.XXXXXX")"
    trap 'rm -rf "$T"' EXIT
    # A pass that writes a mark and reads callees only: must fail.
    printf '%s\n' 'fn P_mark(n: *ASTNode)' '    n.lv_ok = true' 'end' > "$T/pass.blz"
    printf '%s\n' 'fn H_ok(c: *ASTNode) -> bool' '    if ASTNode_callees_n(c) > 0 P_mark(c) end' '    return true' 'end' > "$T/helper.blz"
    if EMITTED_READS_SRC="$T" "$0" > /dev/null 2> "$T/err"; then
        echo "✗ lint_emitted_reads self-test: a pass that reads callees and no emitted call passed" >&2; exit 1
    fi
    grep -q 'helper.blz' "$T/err" || { echo "✗ lint_emitted_reads self-test: the failure does not name the file" >&2; exit 1; }
    # The same pass once it reads the record: must pass.
    printf '%s\n' 'fn H_ok(c: *ASTNode) -> bool' '    if ASTNode_callees_n(c) > 0 and ASTNode_emitted_n(c) == 0 P_mark(c) end' '    return true' 'end' > "$T/helper.blz"
    EMITTED_READS_SRC="$T" "$0" > /dev/null || { echo "✗ lint_emitted_reads self-test: a pass that reads the record failed" >&2; exit 1; }
    # A file that reads callees and neither writes a mark nor calls a function that does: not judged.
    printf '%s\n' 'fn Other(c: *ASTNode) -> bool' '    return ASTNode_callees_n(c) > 0' 'end' > "$T/other.blz"
    EMITTED_READS_SRC="$T" "$0" > /dev/null || { echo "✗ lint_emitted_reads self-test: a file no check-dropping pass rests on was judged" >&2; exit 1; }
    # A pass that reads the call nodes alone: must fail, on either rule.
    printf '%s\n' 'fn H_ok(c: *ASTNode) -> bool' '    if ASTNode_callees_n(c) > 0 and ASTNode_emit_call(c, 0) == null P_mark(c) end' '    return true' 'end' > "$T/helper.blz"
    if EMITTED_READS_SRC="$T" "$0" > /dev/null 2> "$T/err"; then
        echo "✗ lint_emitted_reads self-test: a pass that reads the call nodes and no instance record passed" >&2; exit 1
    fi
    printf '%s\n' 'fn H_ok(c: *ASTNode) -> bool' '    if ASTNode_callees_n(c) > 0 and ASTNode_emitted_n(c) == 0 P_mark(c) end' '    return true' 'end' > "$T/helper.blz"
    # A walk no pass rests on that reads the call nodes alone: must fail too.
    printf '%s\n' 'fn Walk(c: *ASTNode) -> *ASTNode' '    return ASTNode_emit_call(c, 0)' 'end' > "$T/walk.blz"
    if EMITTED_READS_SRC="$T" "$0" > /dev/null 2> "$T/err"; then
        echo "✗ lint_emitted_reads self-test: a walk of the call nodes with no instance record passed" >&2; exit 1
    fi
    grep -q 'walk.blz' "$T/err" || { echo "✗ lint_emitted_reads self-test: the failure does not name the walk" >&2; exit 1; }
    # The same walk at the top of a file far past a pipe's buffer: must fail as well.
    awk '{ print } END { for (i = 0; i < 20000; i++) print "// a line that reads no call, of the file below the walk" }' "$T/walk.blz" > "$T/long"
    mv "$T/long" "$T/walk.blz"
    if EMITTED_READS_SRC="$T" "$0" > /dev/null 2> "$T/err"; then
        echo "✗ lint_emitted_reads self-test: a walk of the call nodes at the top of a long file was passed over" >&2; exit 1
    fi
    # With the instance record read, or the limit stated: must pass.
    printf '%s\n' 'fn Walk(c: *ASTNode) -> *ASTNode' '    if c.annex.inst_emits.length > 0 return null end' '    return ASTNode_emit_call(c, 0)' 'end' > "$T/walk.blz"
    EMITTED_READS_SRC="$T" "$0" > /dev/null || { echo "✗ lint_emitted_reads self-test: a walk that reads both halves failed" >&2; exit 1; }
    printf '%s\n' 'fn Walk(c: *ASTNode) -> *ASTNode' "    // DE""BT(walk-inst): inst_emits is not read here." '    return ASTNode_emit_call(c, 0)' 'end' > "$T/walk.blz"
    EMITTED_READS_SRC="$T" "$0" > /dev/null || { echo "✗ lint_emitted_reads self-test: a walk that states its limit failed" >&2; exit 1; }
    # The file that defines the accessor reads nothing by defining it.
    printf '%s\n' 'fn ASTNode_emit_call(node: *ASTNode, i: i64) -> *ASTNode' '    return null' 'end' > "$T/defs.blz"
    EMITTED_READS_SRC="$T" "$0" > /dev/null || { echo "✗ lint_emitted_reads self-test: the definition of the accessor was judged" >&2; exit 1; }
    echo "✓ lint_emitted_reads self-test: fires on a callee reader with no emitted read and on a reader of the call nodes alone, however long its file, passes with the whole record or a stated limit, leaves other files alone"
    exit 0
fi

n=$(proof_files | wc -l)
[ "$n" -gt 0 ] || { echo "✗ lint_emitted_reads: no function writes ovf_proven, lv_ok or lv_plan — the marks were renamed and this lint reads nothing" >&2; exit 1; }
scan || exit 1
echo "✓ lint_emitted_reads: $n file(s) decide a dropped run-time check, and each that reads a call's callees reads the emitted calls; every reader of the emitted call nodes reads the instance record or states that it does not"
