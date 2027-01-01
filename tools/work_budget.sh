#!/usr/bin/env bash
#
# THE COMPILER DOES EACH PIECE OF WORK ONCE — a deterministic budget on how
# much work compiling itself takes, per token of the source it compiles.
#
# WHAT IT CATCHES. Work repeated for no new answer: a lookup that walks the
# whole program for every question, a per-function fact recomputed by every
# reader, a fixpoint that re-walks every body every round. None of these has a
# syntactic shape a lint can recognize — the same walk is right once per
# function and wrong inside a loop — and none changes what the compiler emits,
# so every other gate passes. They show up only as work. Wall time is too noisy
# to gate on (the nightly benchmark's threshold is 25%); a CALL COUNT is not:
# the same compiler compiling the same source makes the same calls on every
# machine. So the compiler is built with a counter at the entry of every
# function it emits (the runtime's `static inline` helpers excluded), compiles
# src/main.blz, and the calls it makes PER TOKEN LEXED — the total over the
# `Lexer_makeToken` count of the same run — are held to the ratio recorded in
# tools/work_budget.txt. The absolute total is printed beside it.
#
# WHY PER TOKEN. The input of this measurement is the compiler's own source,
# and every commit that adds code to the compiler grows it. An absolute budget
# charges that growth as if it were repeated work: set at 247,678,789 calls
# (4ab12682), it reached 254,895,434 (+2.9%) once src/ had grown from
# 1,254,167 to 1,290,324 lexed tokens (+2.9%), while the calls per token went
# 197.51 -> 197.54 (+0.02%). The absolute gate was failing every PR that added
# code, for work linear in the code added. Repeated work is superlinear, so it
# moves the ratio; more source at the same cost per token does not.
#
# THE TOLERANCE is ±1% of the ratio. Twenty-six merges moved it by 0.02-0.04%;
# a single feature PR moves it 0.1-0.25%; the repeated walks this gate exists
# for moved it +6.2% (below). 1% sits four times over the largest honest move
# measured and six times under the defect.
#
# THE RATCHET. Over the ratio by more than the tolerance fails: either the new
# work is needed — then raise the ratio in the same commit and say why in its
# body — or it is repeated work to remove (docs/ai/skills/01_ast_architecture.md
# §6). UNDER by more than the tolerance fails too, asking for the ratio to be
# lowered: a saving left in the budget is slack a later regression hides in.
# Either way the report names the functions whose counts moved most against the
# per-function profile stored beside the ratio — the stored counts scaled to
# this run's token count first, so a function that only grew with the source is
# not named.
#
# KNOWN WEAKNESSES. (1) The count is CALLS, so moving code into helpers is
# work: a refactor that splits one function into five adds four calls per call
# of the original, and a large one can trip the gate with no repeated walk in
# it — then raise the ratio and say that in the commit body. Merging helpers
# does the opposite. (2) The denominator is every token LEXED, and a source file
# is lexed more than once (the parse, the generic-name prescan, the prelude's
# test-block probe). A new lexing pass over every file adds tokens and only a
# little work, so the ratio FALLS: the two-way ratchet fails it as under budget,
# but a regression landed in the same commit could hide behind it. (3) A new
# pass that is linear in the source still moves the ratio, by its calls per
# token. That is intended: it is a real cost, and the reason is the commit
# body's to give.
#
# NON-VACUITY. Every run checks that the instrumentation counted (a recursive
# walker is entered more than once) and that the lexer did (a ratio over zero
# tokens measures nothing). `--self-test` runs the verdict on fixture profiles:
# the same calls per token over more source passes, more calls over the same
# tokens fails, fewer fails, and zero tokens is refused. The count is exact: two
# runs of one compiler give the same number. Measured on the src/ of 4ab12682
# (1,254,167 tokens), with each compiler two generations from its own source:
# the compiler before the repeated-walk fixes (c005f31f) made 263,057,166 calls,
# 209.75 per token — +6.2% over the ratio stored from master, so it fails per
# token as it failed in absolute terms — and the compiler that added the gate
# made 247,708,443, 197.51 per token.
#
# Usage:
#   tools/work_budget.sh [--update] [blitzc-output.c]   # default build/output.c
#   tools/work_budget.sh --profile <output.c> <out>     # write the per-function counts, print the total
#   tools/work_budget.sh --verdict <ratio> <budget>     # 0 within, 1 over, 2 under the tolerance
#   tools/work_budget.sh --self-test
set -euo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BUDGET="$REPO/tools/work_budget.txt"
PROFILE="$REPO/tools/work_budget_profile.txt"
# Ratchet: the gate's tolerance; a wider one rises only with a `Ratchet-raised:` trailer.
TOLERANCE=0.01
# The function the lexer calls once per token it produces: the denominator.
TOKENS_FN=Lexer_makeToken

count_calls() (   # <output.c> <out-profile> — total on stdout
    local src="$1" out="$2" tmp
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/work_budget.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    python3 - "$src" "$tmp/inst.c" <<'PY'
import re, sys
src, dst = sys.argv[1], sys.argv[2]
c = open(src, encoding="utf-8").read()
# A head names its function bare or parenthesized — `(name)(...)`, the spelling
# a std/ body is defined under so its call-site macro does not expand there.
pat = re.compile(r"^(?!static inline)(?:static )?[A-Za-z_][\w\* ]*?(?:\b|\()\(?([A-Za-z_]\w*)\)?\([^;{)]*\)\s*\{", re.M)
names, parts, last = [], [], 0
for m in pat.finditer(c):
    parts.append(c[last:m.end()])
    parts.append(" __wb_n[%d]++;" % len(names))
    names.append(m.group(1).removeprefix("__blitz_own_"))  # (src/codegen_reach.blz)
    last = m.end()
parts.append(c[last:])
body = "".join(parts)
decl = "static long long __wb_n[%d];\nstatic const char* __wb_names[%d] = {%s};\n" % (
    len(names), len(names), ",".join('"%s"' % n for n in names))
decl += ("__attribute__((destructor)) static void __wb_dump(void) {\n"
         "  const char* p = getenv(\"BLITZ_WORK_OUT\"); if (!p) return;\n"
         "  FILE* f = fopen(p, \"w\"); if (!f) return;\n"
         "  for (int i = 0; i < %d; i++) if (__wb_n[i]) fprintf(f, \"%%lld %%s\\n\", __wb_n[i], __wb_names[i]);\n"
         "  fclose(f);\n}\n") % len(names)
# After the runtime's own include, which brings stdio/stdlib, and before the
# first function the counters are incremented in.
at = re.search(r"^#include[^\n]*\n", body, re.M).end()
open(dst, "w", encoding="utf-8").write(body[:at] + decl + body[at:])
PY
    # The flags come from a child shell that sources tools/cflags.sh: this file
    # marks a ratchet, so it runs nothing that could assign one of its names.
    BLZ_CSEM=$(bash -c '. "$1/tools/cflags.sh" && printf %s "$BLZ_CSEM"' _ "$REPO")
    BLZ_CSIZE=$(bash -c '. "$1/tools/cflags.sh" && printf %s "$BLZ_CSIZE"' _ "$REPO")
    # Compiled over the cores, as a rebuild's link is: a call is counted by a statement
    # of the C, which no optimization takes out, so the counts are the same.
    BLZ_CLTO=$(bash -c '. "$1/tools/cflags.sh" && printf %s "$(blz_lto_flags gcc)"' _ "$REPO")
    gcc $BLZ_CSEM $BLZ_CSIZE $BLZ_CLTO -I "$REPO/lib" "$tmp/inst.c" -o "$tmp/blitzc_wb" -O1 -lm -lpthread -w
    ( cd "$REPO" && BLITZ_HOME="$REPO" BLITZ_WORK_OUT="$tmp/counts.txt" "$REPO/tools/blzc.sh" "$tmp/blitzc_wb" run src/main.blz "$tmp/self.c" >/dev/null 2>&1 )
    sort -k2 "$tmp/counts.txt" > "$out"
    awk '{s += $1} END {print s}' "$out"
    rm -rf "$tmp"
)
tokens_of() {  # <profile> — the tokens the run lexed; 0 when the lexer never counted
    awk -v fn="$TOKENS_FN" '$2 == fn {n = $1} END {print n + 0}' "$1"
}

per_token() {  # <total> <tokens> — the ratio on stdout; exit 1 when there are no tokens to divide by
    python3 - "$1" "$2" <<'PY'
import sys
total, tokens = int(sys.argv[1]), int(sys.argv[2])
if tokens <= 0:
    sys.exit(1)
print("%.4f" % (total / tokens))
PY
}

report_moves() {  # <old-profile> <new-profile>
    python3 - "$1" "$2" "$TOKENS_FN" <<'PY'
import sys
def load(p):
    d = {}
    try:
        for l in open(p):
            n, name = l.split()
            d[name] = int(n)
    except FileNotFoundError:
        pass
    return d
old, new, tok = load(sys.argv[1]), load(sys.argv[2]), sys.argv[3]
# The stored counts scaled to this run's token count: a function whose calls
# grew in step with the source has not moved.
scale = new.get(tok, 0) / old[tok] if old.get(tok) else 1.0
moves = sorted(((new.get(k, 0) - old.get(k, 0) * scale, k) for k in set(old) | set(new)), key=lambda x: -abs(x[0]))
print("  largest moves against the stored profile scaled to this token count (x%.4f):" % scale)
for d, k in moves[:12]:
    print("    %+12d  %s  (%d stored, %d expected at this size, %d now)" % (d, k, old.get(k, 0), round(old.get(k, 0) * scale), new.get(k, 0)))
PY
}

compare() {  # <ratio> <stored-ratio> — exit 0 within tolerance, 1 over, 2 under
    python3 - "$1" "$2" "$TOLERANCE" <<'PY'
import sys
ratio, budget, tol = float(sys.argv[1]), float(sys.argv[2]), float(sys.argv[3])
r = ratio / budget
sys.exit(1 if r > 1 + tol else 2 if r < 1 - tol else 0)
PY
}

judge() {  # <profile> <stored-ratio> — 0 within, 1 over, 2 under, 3 no tokens counted
    local total tokens ratio
    total=$(awk '{s += $1} END {print s + 0}' "$1")
    tokens=$(tokens_of "$1")
    ratio=$(per_token "$total" "$tokens") || return 3
    compare "$ratio" "$2"
}

# One EXIT trap, set before either path makes its scratch, names both.
trap 'rm -rf ${st:+"$st"}; rm -f ${new_profile:+"$new_profile"}' EXIT
if [ "${1:-}" = "--self-test" ]; then
    st=$(mktemp -d "${TMPDIR:-/tmp}/work_budget_st.XXXXXX")
    fixture() {  # <file> <calls in a walker> <tokens>: a profile totalling walker + tokens calls
        printf '%s TypeChecker_check_expr\n%s %s\n' "$2" "$3" "$TOKENS_FN" > "$1"
    }
    # Against a stored ratio of 200 calls per token:
    fixture "$st/base" 199000 1000        # 200,000 calls / 1,000 tokens: exactly the ratio
    fixture "$st/grown" 208950 1050       # 5% more source at the same cost per token: what an absolute budget failed
    fixture "$st/repeated" 209000 1000    # the same source, 5% more work: repeated work
    fixture "$st/edge" 201000 1000        # +1.0%: the tolerance itself still passes
    fixture "$st/over" 201300 1000        # +1.15%: just past it
    fixture "$st/cheaper" 196000 1000     # the same source, 2% less work: slack to remove
    fixture "$st/notokens" 200000 0       # the lexer never counted
    printf '200000 TypeChecker_check_expr\n' > "$st/nolexer"   # nor even appeared
    set +e
    judge "$st/base" 200; base=$?
    judge "$st/grown" 200; grown=$?
    judge "$st/repeated" 200; repeated=$?
    judge "$st/edge" 200; edge=$?
    judge "$st/over" 200; over=$?
    judge "$st/cheaper" 200; cheaper=$?
    judge "$st/notokens" 200; notokens=$?
    judge "$st/nolexer" 200; nolexer=$?
    set -e
    got="$base $grown $repeated $edge $over $cheaper $notokens $nolexer"
    if [ "$got" != "0 0 1 0 1 2 3 3" ]; then
        echo "✗ work_budget self-test: verdicts base grown repeated edge over cheaper notokens nolexer = $got (want 0 0 1 0 1 2 3 3)"
        exit 1
    fi
    echo "✅ work_budget self-test: more source at the same cost per token passes; more or less work per token fails; zero tokens is refused"
    exit 0
fi

# --verdict <ratio> <budget>: the verdict alone, on two numbers — exit 0 within
# the tolerance, 1 over, 2 under. tools/regen.sh's self-test shows with it that a
# budget composed by a merge still fails outside its band both ways.
if [ "${1:-}" = "--verdict" ]; then
    rc=0; compare "${2:?ratio}" "${3:?budget}" || rc=$?
    exit "$rc"
fi

# --profile <output.c> <out>: the per-function counts alone, for another
# measurement (tools/type_perf.sh) to read — no budget is compared or written.
if [ "${1:-}" = "--profile" ]; then
    count_calls "${2:?output.c}" "${3:?profile path}"
    exit 0
fi

update=0
if [ "${1:-}" = "--update" ]; then update=1; shift; fi
src="${1:-$REPO/build/output.c}"
new_profile=$(mktemp "${TMPDIR:-/tmp}/work_profile.XXXXXX")
total=$(count_calls "$src" "$new_profile")
# The instrumentation itself is checked on every run: a recursive walker is
# entered more than once, or the counters were never reached; and the lexer
# counted its tokens, or the ratio divides by nothing.
walks=$(awk '$2 == "TypeChecker_check_expr" {print $1}' "$new_profile")
if [ "${total:-0}" -le 0 ] || [ "${walks:-0}" -le 1 ]; then
    echo "✗ work_budget: the instrumented compiler counted no calls — the gate measured nothing"; exit 1
fi
tokens=$(tokens_of "$new_profile")
if ! ratio=$(per_token "$total" "$tokens"); then
    echo "✗ work_budget: no $TOKENS_FN call was counted — zero tokens, so calls per token measures nothing"; exit 1
fi

if [ "$update" = 1 ]; then
    {
        echo "# Calls per lexed token ($TOKENS_FN) the compiler makes compiling src/main.blz (tools/work_budget.sh)."
        echo "# Ratchet: falls freely; rises only with a \`Ratchet-raised:\` trailer (tools/hooks/commit-msg)."
        echo "# Lowered whenever the work falls."
        echo "# Set from $total calls over $tokens tokens."
        printf '%s\n' "$ratio"
    } > "$BUDGET"
    cp "$new_profile" "$PROFILE"
    echo "work budget set to $ratio calls per token ($total calls, $tokens tokens; tools/work_budget.txt) — a rise needs a \`Ratchet-raised: tools/work_budget.txt <why>\` trailer"
    exit 0
fi

# Read by the one function every budget gate and the ratchet hook read a budget
# through, so the line this gate compares is the line a raise is compared on.
budget=$(python3 "$REPO/tools/hooks/ratchet_values.py" --budget "$BUDGET") || {
    echo "✗ work_budget: tools/work_budget.txt holds no budget"; exit 1; }
set +e
# EVIDENCE(ast-budget): the ratio of calls to tokens is held to the recorded one
# EVIDENCE(ast-budget-under): a ratio under the recorded one fails too
compare "$ratio" "$budget"; verdict=$?
set -e
pct=$(python3 -c "print('%+.2f%%' % (100.0 * ($ratio - $budget) / $budget))")
tol=$(python3 -c "print('%g%%' % (100 * $TOLERANCE))")
measured="$ratio calls per token ($total calls over $tokens tokens)"
case "$verdict" in
    0) echo "✅ self-compile work: $measured, budget $budget ($pct, within ±$tol)" ;;
    1) echo "✗ self-compile work: $measured, over the budget of $budget ($pct, tolerance ±$tol)."
       echo "  Repeated work — a lookup that walks the program, a per-function fact recomputed by each reader,"
       echo "  a fixpoint that re-walks every body each round — is the usual cause (docs/ai/skills/01_ast_architecture.md §6)."
       echo "  If the new work is needed, run tools/work_budget.sh --update and say why in a \`Ratchet-raised: tools/work_budget.txt <why>\` trailer."
       report_moves "$PROFILE" "$new_profile"; exit 1 ;;
    2) echo "✗ self-compile work: $measured, under the budget of $budget ($pct, tolerance ±$tol) — the compiler got cheaper per token."
       echo "  Lower the budget so the saving is kept: tools/work_budget.sh --update (a regression would otherwise hide in the slack)."
       report_moves "$PROFILE" "$new_profile"; exit 1 ;;
esac
