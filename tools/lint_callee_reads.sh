#!/usr/bin/env bash
#
# A CALL'S CALLEES ARE READ THROUGH THEIR ACCESSORS — never off the annex.
#
# WHY. A call in a generic body whose receiver is typed by a type parameter
# names one declaration per instance and none in the template, so "what does
# this call call?" has a set for an answer: the callee the as-written walk
# recorded (ASTAnnex.callee) and the ones each instance walk added
# (ASTAnnex.inst_callees). A reader that takes the recorded field alone sees
# the template's empty answer and misses every instance's edge — the defect
# DEBT(template-receiver-edges) was. So the two fields are read in one place,
# src/parser.blz's accessors (ASTNode_callee, ASTNode_recorded_callee,
# ASTNode_callees_n, ASTNode_callees_at, ASTNode_callees_recv_at), and this
# fails a read anywhere else: `<x>.annex.callee`, and `<v>.callee` /
# `<v>.inst_callees` where `<v>` is a binding the same function declares as
# `*ASTAnnex`. Writing either field (the typechecker records them) is not a
# read.
#
# And the single-callee accessors themselves — ASTNode_callee and
# ASTNode_callee_recv, the template's own answer — are read outside
# src/parser.blz only in a file the ROADMAP entry of
# DEBT(callee-set-readers) still names: every other reader asks the union
# (ASTNode_callees_n / ASTNode_callees_at) or one instance's
# (ASTNode_callee_in), and once the entry is gone no file may.
#
# Usage: tools/lint_callee_reads.sh [--self-test]
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
ROADMAP="${CALLEE_ROADMAP:-$REPO/docs/ai/ROADMAP.md}"

# The files the open entry of DEBT(callee-set-readers) names, one per line.
admitted() {
    awk '/^- `DEBT\(callee-set-readers\)`/ { f = 1 } f && /^$/ { exit } f && NR > 1 && /^- `/ && !/callee-set-readers/ { exit } f { print }' "$ROADMAP" 2>/dev/null \
        | grep -oE '[a-z_]+\.blz' | sort -u || true
}

single() {  # <file>...: "<file>:<line>: <text>" per single-callee read in a file the entry does not name
    local ok f
    ok=$(admitted)
    for f in "$@"; do
        case "$f" in */parser.blz) continue ;; esac
        grep -qxF "$(basename "$f")" <<< "$ok" && continue
        grep -nHE '\bASTNode_callee(_recv)?\(' "$f" || true
    done
}

# The accessors that own the fields: their bodies may read them.
ACCESSORS='ASTNode_callee ASTNode_recorded_callee ASTNode_callees_n ASTNode_callees_at ASTNode_callees_recv_at ASTNode_inst_callee_entry ASTNode_add_inst_callee'

scan() {  # <file>...: one "<file>:<line>: <text>" per read outside the accessors
    awk -v acc="$ACCESSORS" '
        BEGIN { n = split(acc, a, " "); for (i = 1; i <= n; i++) own[a[i]] = 1 }
        FNR == 1 { fn = ""; delete annexes }
        /^(pub +)?(generic +)?fn +/ {
            fn = $0; sub(/^(pub +)?(generic +)?fn +/, "", fn); sub(/[^A-Za-z0-9_].*/, "", fn)
            delete annexes
        }
        {
            line = $0
            gsub(/"([^"\\]|\\.)*"/, "\"\"", line)
            sub(/\/\/.*/, "", line)
            # A binding declared *ASTAnnex in this function.
            if (match(line, /(mut|const) +[A-Za-z_][A-Za-z0-9_]* *: *\*ASTAnnex/)) {
                d = substr(line, RSTART, RLENGTH); sub(/^(mut|const) +/, "", d); sub(/ *:.*/, "", d); annexes[d] = 1
            }
            if (fn in own) next
            rest = line
            while (match(rest, /[A-Za-z_][A-Za-z0-9_.]*\.(callee|inst_callees)([^A-Za-z0-9_]|$)/)) {
                ref = substr(rest, RSTART, RLENGTH); after = substr(rest, RSTART + RLENGTH - 1)
                sub(/[^A-Za-z0-9_.]$/, "", ref)
                rest = substr(rest, RSTART + RLENGTH)
                field = ref; sub(/.*\./, "", field)
                base = ref; sub(/\.(callee|inst_callees)$/, "", base)
                # An assignment to the field is a write.
                if (after ~ /^[ \t]*=[^=]/) continue
                if (base ~ /(^|\.)annex$/ || (base in annexes))
                    printf "%s:%d: %s\n", FILENAME, FNR, $0
            }
        }' "$@"
}

if [ "${1:-}" = --self-test ]; then
    t=$(mktemp -d "${TMPDIR:-/tmp}/blitz_callee_reads.XXXXXX")
    trap 'rm -rf "$t"' EXIT
    printf 'fn reader(n: *ASTNode) -> string\n    return n.annex.callee\nend\n' > "$t/a.blz"
    printf 'fn reader2(n: *ASTNode) -> string\n    mut ann: *ASTAnnex = ASTNode_annex(arena, n)\n    return ann.inst_callees\nend\n' > "$t/b.blz"
    printf 'fn writer(n: *ASTNode)\n    mut ann: *ASTAnnex = ASTNode_annex(arena, n)\n    ann.callee = "x"\n    const h: GraphQueryHit = hit()\n    println(h.callee)\nend\n' > "$t/c.blz"
    printf 'fn ASTNode_recorded_callee(node: *ASTNode) -> string\n    return node.annex.callee\nend\n' > "$t/d.blz"
    out=$(scan "$t/a.blz" "$t/b.blz" "$t/c.blz" "$t/d.blz")
    printf 'fn r(n: *ASTNode) -> string\n    return ASTNode_callee(n)\nend\n' > "$t/kept.blz"
    printf 'fn r(n: *ASTNode) -> i64\n    return ASTNode_callee_recv(n)\nend\n' > "$t/other.blz"
    printf '## Open debts\n\n- `DEBT(callee-set-readers)` (`parser.blz`): still `kept.blz`.\n- `DEBT(x)`: `other.blz` here is another entry.\n' > "$t/roadmap.md"
    one=$(CALLEE_ROADMAP="$t/roadmap.md"; ROADMAP="$t/roadmap.md"; single "$t/kept.blz" "$t/other.blz")
    printf '## Open debts\n\n- `DEBT(x)`: closed.\n' > "$t/roadmap2.md"
    two=$(ROADMAP="$t/roadmap2.md"; single "$t/kept.blz")
    bad=0
    grep -q 'other.blz:2' <<< "$one" || { echo "✗ callee reads self-test: a single-callee read in a file the entry does not name passed"; bad=1; }
    if grep -q 'kept.blz' <<< "$one"; then echo "✗ callee reads self-test: a file the entry names was flagged"; bad=1; fi
    grep -q 'kept.blz:2' <<< "$two" || { echo "✗ callee reads self-test: with the entry gone, a single-callee read passed"; bad=1; }
    grep -q 'a.blz:2' <<< "$out" || { echo "✗ callee reads self-test: a read through node.annex passed"; bad=1; }
    grep -q 'b.blz:3' <<< "$out" || { echo "✗ callee reads self-test: a read through an *ASTAnnex binding passed"; bad=1; }
    if grep -q 'c.blz\|d.blz' <<< "$out"; then echo "✗ callee reads self-test: a write, another struct's field or the accessor was flagged: $out"; bad=1; fi
    [ "$bad" = 0 ] && echo "✅ callee reads self-test: a read off the annex, directly or through a binding, fails; a write, another struct's callee and the accessors pass; a single-callee read passes only in a file the open entry names, and in none once it is gone"
    exit "$bad"
fi

out=$(cd "$REPO" && { scan src/*.blz; single src/*.blz; })
if [ -n "$out" ]; then
    echo -e "\033[31m✗ a call's callee read off the annex, not through its accessors (tools/lint_callee_reads.sh):\033[0m"
    printf '%s\n' "$out" | sed 's/^/    /'
    echo "  Read ASTNode_callees_n / ASTNode_callees_at (the union) or ASTNode_callee_in (one instance's): a call in a generic body names one declaration per instance."
    exit 1
fi
echo "✓ every read of a call's callees goes through its accessors (src/parser.blz)"
