#!/usr/bin/env bash
# doc_snippets.sh — compile every ```blitz snippet embedded in the Markdown docs.
#
# WHY
#   Docs are the only ground truth an AI agent has for Blitz: there is no Stack
#   Overflow, no corpus, no second source. A snippet that has never compiled is
#   worse than a missing one — the agent copies it, it fails, and the agent
#   concludes the *language* is broken. Before this harness only CLAUDE.md's
#   idioms were compile-tested (via test/test_canonical_idioms.blz).
#
# WHAT IT DOES
#   Extracts every fenced ```blitz block from the enforced docs, assembles each
#   into a compilable unit, and runs the real pipeline on it:
#       build/blitzc <snippet.blz> <out.c>      parse + typecheck + verify
#       gcc $BLZ_CSEM $BLZ_CSIZE -I lib <out.c> -o <bin> -O0 -lm -w   backend + link
#   The gcc stage is not optional: several doc snippets pass the front end and
#   only break in the emitted C. Compiler errors are mapped back to doc line
#   numbers through a per-snippet line map.
#
#   Written in bash + awk on purpose: `blz check` must not acquire a Python
#   dependency in a project whose headline invariant is "the native compiler is
#   the only compiler".
#
# ---------------------------------------------------------------------------
# FENCE MARKERS (author-controlled — this is the contract)
# ---------------------------------------------------------------------------
#   ```blitz          must COMPILE. A failure is a finding, never a marker
#                     candidate: fix the snippet, or (when the compiler is the
#                     wrong one) leave it failing and record it for follow-up.
#   ```blitz,fails    must NOT compile. The marker for the docs' explicit
#                     "anti-canonical / does NOT compile / ❌" examples, and it
#                     is only legitimate where the surrounding prose already
#                     says the example is illegal. If such a block unexpectedly
#                     COMPILES that is reported too — the doc is then claiming a
#                     rejection the compiler does not make. Two more things are
#                     required of it, because "fails somewhere" is not what the
#                     doc claims:
#                       - the rejection is a BLITZ diagnostic. A block that only
#                         GCC rejects documents a hole, not a rule.
#                       - every line marked `❌` fails ON ITS OWN, on that line.
#                         A block with several marked lines is compiled once per
#                         marked line, the other marked lines blanked, and the
#                         diagnostic must name the marked line. (A `❌` on a
#                         comment-only line marks the next code line.) Otherwise
#                         the LAST bad line could carry a block whose other
#                         lines compile — the CLAUDE.md block of four retired
#                         HashMap spellings passed on its third line while the
#                         first two reached GCC.
#
#   There is deliberately no "ignore" marker. A block the harness cannot compile
#   is either a real defect or a wrapper bug; both must be fixed, not silenced.
#
#   MULTI-FILE EXAMPLES. A block whose first line is `// <name>.blz …` is ALSO
#   written under that name next to the doc's other snippets, so a sibling
#   block's `import "<name>.blz"` resolves the way it would on disk. That is how
#   a "logic + main + test" layout compiles as three real files.
#
# ---------------------------------------------------------------------------
# CLASSIFICATION RULE (how an arbitrary block becomes a compilable unit)
# ---------------------------------------------------------------------------
#   A block's lines are split at COLUMN 0 into top-level DECLS (a line opening
#   with import/fn/generic/struct/union/machine/compose/enum/resource/class/
#   protocol/implement/test/allow/lifetime, an `@<name>` annotation (@derive/@doc/
#   @path/@host), or `const SCREAMING_SNAKE`,
#   consumed through its
#   matching column-0 `end`) and LOOSE statements (everything else). Then:
#
#     mode=prog   the block declares `fn main(` → compiled VERBATIM. A block
#                 that presents a whole program must be whole, imports included;
#                 nothing is injected, so a missing import is reported.
#     mode=test   the block declares `test "…"` → compiled verbatim as well (the
#                 compiler emits the harness main and rejects a hand-written
#                 one).
#     otherwise   the block is a FRAGMENT and is wrapped:
#
#                   <import preamble>          every std/*.blz module — a
#                                              fragment is shown without its
#                                              file context, so the harness
#                                              supplies the environment
#                   <carried context>          decls defined by OTHER blocks of
#                                              the same doc that this block
#                                              names (see below)
#                   <this block's decls>
#                   fn main()                  no row: inferred from the loose
#                       <arena binding>        code, like any un-annotated fn
#                       <loose statements>
#                   end
#
#                 mode=decl (no loose code), mode=stmt (no decls), or mode=mixed.
#
#   CARRIED CONTEXT. Docs introduce a type in one block and use it in the next.
#   Instead of demanding every fragment be self-contained (which would rewrite
#   the docs to serve the harness), each file keeps a symbol table of the decls
#   its blocks define — last definition wins — and a fragment pulls in, to a
#   fixpoint, every carried decl whose name it mentions. Blocks marked `,fails`
#   never contribute context. Consequence for authors: one type name should mean
#   one type per file, or a later block silently gets the other definition.
#
#   ARENA BINDING. Loose code runs in `main`, which is an `allocs` context: an
#   f-string, `ambient` and `alloc Foo {}` need nothing. The docs' convention for
#   an allocating call's argument is a `*Arena` named `arena`
#   (`Vec_new<i64>(arena, 16)`), so a fragment that mentions `arena` and does not
#   create one gets `const arena: *Arena = ambient`; one that says `&arena` gets
#   the value form, an owned arena plus its `defer`. Both at function top level,
#   because closure captures resolve only against the enclosing FUNCTION's
#   locals.
#
# ---------------------------------------------------------------------------
# SCOPE: ENFORCED vs ADVISORY
# ---------------------------------------------------------------------------
#   ENFORCED (gate the exit code) — what an agent reads as ground truth:
#       CLAUDE.md, README.md, docs/ai/*.md, docs/ai/skills/*.md
#   ADVISORY (listed only with --all) — **/archive/**.
#   Those are a historical record (the research notes, vision documents and
#   specs are in the research repository, docs/ai/AGENT_WORKFLOW.md §2.5). They deliberately contain syntax that does not exist and
#   must not be "fixed" to compile.
#
# ---------------------------------------------------------------------------
# USAGE
# ---------------------------------------------------------------------------
#   tools/doc_snippets.sh                  enforced docs, compact report
#   tools/doc_snippets.sh -v               print the snippet + compiler output
#                                          for each failure
#   tools/doc_snippets.sh -f FILE [-f G]   only these docs
#   tools/doc_snippets.sh --all            include the advisory docs too
#   tools/doc_snippets.sh --no-gcc         stop after the Blitz front end
#   tools/doc_snippets.sh --keep           keep the work dir and print its path
#   tools/doc_snippets.sh -j N             parallelism (default: the cores; lowered to what memory holds)
#
#   Exit 0 iff every plain block compiled AND every `,fails` block failed.
#
#   CONCURRENCY: writes only inside its own mktemp work dir, never
#   build/output.c or build/user_output.c, so it is safe to run while the
#   compiler is being rebuilt.
# ---------------------------------------------------------------------------

set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO_ROOT"
cd "$REPO_ROOT" || exit 1
# shellcheck source=cflags.sh
. "$REPO_ROOT/tools/cflags.sh"
# shellcheck source=blz_emit.sh
. "$REPO_ROOT/tools/blz_emit.sh"   # the compile whose C is linked goes through it

BLITZC="${BLITZC:-$REPO_ROOT/build/blitzc}"

# ---------------------------------------------------------------------------
# Worker mode (re-entrant; one prepared snippet per invocation, driven by xargs)
# ---------------------------------------------------------------------------
# EVIDENCE(contrib-snippet-fails): a block that does not compile is marked FAIL
if [ "${1:-}" = "--worker" ]; then
    WORK="$SNIP_WORK"; id="$2"; do_gcc="${SNIP_GCC:-1}"
    d="${id%????}"; d=$((10#$d))          # the id's first two chars are the doc index
    snip="$WORK/snips/f$d/$id.blz"
    errf="$WORK/res/$id.err"
    # The unit tools/verifier_ablation.py charges this snippet's diagnostics
    # to: the doc it came from, which is what `-f` reruns.
    if [ -n "${BLITZ_DIAG_LOG:-}" ] && [ -z "${BLITZ_DIAG_UNIT:-}" ]; then
        export BLITZ_DIAG_UNIT="doc:$(awk -F'\t' -v id="$id" '$1 == id { print $2; exit }' "$WORK/manifest.tsv")"
    fi
    : > "$errf"
    # EVIDENCE(readme-card-compiled): each block is compiled
    # EVIDENCE(tour-compiled): each block is compiled
    if ! blz_emit "$WORK/c/$id.c" "$BLITZC" "$snip" > "$errf" 2>&1; then
        # A fragment is given EVERY std/ module (see STDMODS). Imports are
        # exact — one a file does not use is E_UNUSED_IMPORT, and a prelude
        # module is E_PRELUDE_IMPORT — so the compiler names the injected lines
        # this fragment does not need. Drop exactly those (a map entry of -1
        # marks a line the harness wrote, never one the doc did) and compile
        # once more. Nothing the DOC wrote is ever removed.
        mapf="$WORK/map/$id.map"
        drop=$(grep -oE '\.blz:[0-9]+: E_(UNUSED|PRELUDE)_IMPORT' "$errf" | sed -E 's/^\.blz:([0-9]+):.*/\1/' | sort -un \
               | awk -v M="$mapf" 'BEGIN { while ((getline l < M) > 0) { k++; m[k] = l } } m[$1] == -1 { print $1 }')
        if [ -n "$drop" ]; then
            printf '%s\n' "$drop" > "$WORK/res/$id.drop"
            awk -v D="$WORK/res/$id.drop" 'BEGIN { while ((getline l < D) > 0) d[l] = 1 } !(FNR in d)' "$snip" > "$snip.tmp" && mv "$snip.tmp" "$snip"
            awk -v D="$WORK/res/$id.drop" 'BEGIN { while ((getline l < D) > 0) d[l] = 1 } !(FNR in d)' "$mapf" > "$mapf.tmp" && mv "$mapf.tmp" "$mapf"
            : > "$errf"
            if ! blz_emit "$WORK/c/$id.c" "$BLITZC" "$snip" > "$errf" 2>&1; then
                printf 'blitz' > "$WORK/res/$id.stage"; printf 'FAIL' > "$WORK/res/$id.status"; exit 0
            fi
        else
            printf 'blitz' > "$WORK/res/$id.stage"; printf 'FAIL' > "$WORK/res/$id.status"; exit 0
        fi
    fi
    if [ "$do_gcc" = "1" ]; then
        if ! gcc $BLZ_CSEM $BLZ_CSIZE -I lib "$WORK/c/$id.c" -o "$WORK/bin/$id" -O0 -lm $(blz_extern_libs "$WORK/c/$id.c") -w > "$errf" 2>&1 \
            || ! BLZ_JUDGE="$BLITZC" blz_extern_ask "" gcc "$WORK/c/$id.c" $BLZ_CSEM $BLZ_CSIZE -I lib -O0 > "$errf" 2>&1; then
            printf 'gcc' > "$WORK/res/$id.stage"; printf 'FAIL' > "$WORK/res/$id.status"; exit 0
        fi
    fi
    printf -- '-' > "$WORK/res/$id.stage"; printf 'OK' > "$WORK/res/$id.status"; exit 0
fi

# ---------------------------------------------------------------------------
# Driver
# ---------------------------------------------------------------------------
ALL=0; VERBOSE=0; DO_GCC=1; KEEP=0; JOBS=""
FILES=()
while [ $# -gt 0 ]; do
    case "$1" in
        --all)        ALL=1; shift ;;
        -v|--verbose) VERBOSE=1; shift ;;
        --no-gcc)     DO_GCC=0; shift ;;
        --keep)       KEEP=1; shift ;;
        -j)           JOBS="$2"; shift 2 ;;
        -f|--file)    FILES+=("$2"); shift 2 ;;
        -h|--help)    sed -n '2,120p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)            echo "doc-snippets: unknown flag: $1 (see --help)" >&2; exit 2 ;;
    esac
done

[ -x "$BLITZC" ] || { echo "doc-snippets: compiler not found at $BLITZC" >&2; exit 2; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/blz-docsnip.XXXXXX")"
export XDG_CACHE_HOME="$WORK/cache"   # where a documented `blz mutate` saves its results
mkdir -p "$WORK"/snips "$WORK"/c "$WORK"/bin "$WORK"/res "$WORK"/map
if [ $KEEP -eq 0 ]; then trap 'rm -rf "$WORK"' EXIT; fi

# Fragment import preamble: the whole stdlib. A fragment is shown without its
# file context, so the harness supplies the environment; a `prog` block is not
# given one, which is what keeps a missing import in a whole program a finding.
# Imports are exact, so the worker lets the compiler strike the injected ones
# this fragment does not use (and the prelude ones, already in scope) — the
# environment ends up being exactly the fragment's dependencies.
STDMODS="$(cd "$REPO_ROOT" && ls std/*.blz | tr '\n' ' ')"

# Both read from tools/doc_corpus.sh, so this gate and lint_doc_canon.sh cannot
# disagree about which files are the docs — they did, by 125 files.
ADVISORY_RE="$("$REPO_ROOT/tools/doc_corpus.sh" advisory)"

# EVIDENCE(readme-card-compiled): the docs compiled are those of the corpus, CARD.md among them
# EVIDENCE(tour-compiled): each blitz block of the docs, TOUR.md among them, is compiled
if [ ${#FILES[@]} -eq 0 ]; then
    while IFS= read -r f; do FILES+=("$f"); done < <("$REPO_ROOT/tools/doc_corpus.sh" all)
fi

: > "$WORK/manifest.tsv"

# --- Phase 1: extract, classify and assemble (one awk pass per doc) ----------
fid=0
for doc in "${FILES[@]}"; do
    [ -f "$doc" ] || continue
    adv=0
    if grep -Eq "$ADVISORY_RE" <<< "$doc"; then adv=1; fi
    if [ $adv -eq 1 ] && [ $ALL -eq 0 ]; then
        n=$(grep -cE '^[[:space:]]*`{3,}[[:space:]]*blitz(,[A-Za-z]+)?[[:space:]]*$' "$doc" 2>/dev/null)
        [ "$n" -gt 0 ] && printf 'advisory\t%s\t0\tskip\tadvisory\t-\t%s\n' "$doc" "$n" >> "$WORK/manifest.tsv"
        continue
    fi
    fid=$((fid + 1))
    mkdir -p "$WORK/snips/f$fid"
    awk -v WORK="$WORK" -v DOC="$doc" -v FID="$fid" -v STDMODS="$STDMODS" -f /dev/stdin "$doc" >> "$WORK/manifest.tsv" <<'AWK'
# --- helpers ---------------------------------------------------------------
function nticks(s,   n) { n = 0; while (substr(s, n + 1, 1) == "`") n++; return n }
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function L1(t,   i) { i = index(t, "\n"); return (i > 0) ? substr(t, 1, i - 1) : t }

# Strip a leading visibility marker. `pub` is a PREFIX on a declaration, not a
# declaration form, so every question about the line ("does it open a decl?",
# "is it one line?", "what does it name?") has to look past it. decl_name below
# already did; is_decl_open did not, so a `pub fn` was classified as loose code
# and wrapped inside the harness's `fn main()`, where `pub` is correctly a parse
# error — the snippet failed while the doc was right.
function strip_vis(l) {
    sub(/^(pub|export)[ \t]+/, "", l)
    return l
}
# Is this a column-0 line that opens a top-level declaration?
function is_decl_open(l) {
    l = strip_vis(l)
    # Any annotation prefixes a decl: `@<name>(...)` (@doc, @derive, a grant
    # mark), or `@owner` alone on its line.
    if (l ~ /^(import|export)[ \t]/ || l ~ /^@[a-z]+([ \t(]|$)/) return 1
    if (l ~ /^(allow|lifetime)[ \t]/) return 1
    if (l ~ /^(fn|generic|struct|union|machine|compose|enum|resource|class|protocol|implement|impl|type|test)[ \t]/) return 1
    if (l ~ /^const[ \t]+[A-Z_][A-Z0-9_]*[ \t]*[:=]/) return 1
    return 0
}
# Declarations that are complete on one line (no matching `end`).
function is_decl_oneline(l) {
    l = strip_vis(l)
    if (l ~ /^(import|export|type|allow|lifetime)[ \t]/) return 1
    if (l ~ /^const[ \t]+[A-Z_][A-Z0-9_]*[ \t]*[:=]/) return 1
    return 0
}
# The name a declaration introduces ("" when it introduces none).
function decl_name(l,   t, a) {
    t = strip_vis(l)
    sub(/^generic[ \t]+/, "", t)
    if (t ~ /^(fn|struct|union|machine|compose|enum|resource|class|protocol|type)[ \t]/) {
        sub(/^[a-z]+[ \t]+/, "", t)
        a = t
        sub(/[^A-Za-z0-9_].*$/, "", a)
        return a
    }
    if (t ~ /^const[ \t]+[A-Z_][A-Z0-9_]*/) {
        sub(/^const[ \t]+/, "", t)
        a = t; sub(/[^A-Za-z0-9_].*$/, "", a)
        return a
    }
    return ""
}

BEGIN { nb = 0; state = 0 }

# --- fence scanner ---------------------------------------------------------
{
    line = $0
    t = line; sub(/^[ \t]+/, "", t)
    if (state == 0) {
        if (t ~ /^```/) {
            k = nticks(t); info = trim(substr(t, k + 1))
            # EVIDENCE(contrib-no-marker): a blitz block is taken as it is, or marked `fails`; another word is reported
            if (info ~ /^blitz(,fails)?$/) {
                state = 1; ticks = k; indent = length(line) - length(t)
                nb++; fence[nb] = NR; body[nb] = ""; nlines[nb] = 0
                mark[nb] = (index(info, ",") > 0) ? substr(info, index(info, ",") + 1) : ""
            } else if (info ~ /^blitz([^A-Za-z0-9_].*)?$/) {
                state = 2; ticks = k
                printf "-\t%s\t%d\tword\t%s\n", DOC, NR, info
            } else if (info == "") {
                state = 2; ticks = k          # closing-less opener of a plain fence
            } else {
                state = 2; ticks = k
            }
        }
        next
    }
    if (t ~ /^```+[ \t]*$/ && nticks(t) >= ticks) { state = 0; next }
    if (state == 2) next
    # inside a blitz block: strip the fence indent, keep the rest verbatim
    if (indent > 0 && substr(line, 1, indent) == substr("                                        ", 1, indent))
        line = substr(line, indent + 1)
    body[nb] = body[nb] line "\n"
    nlines[nb]++
}

# Split a block at column 0 into declarations and loose statements.
#   L[0]=line count, L[1..]=lines; D[0]=count, D[1..]=decl line numbers;
#   LO[0]=count, LO[1..]=loose line numbers.
# When REGISTER is 1 the declarations are also recorded in the file-wide symbol
# table, so any block may serve as context for any other.
function split_block(txt, L, D, LO, REGISTER,   n, i, l, nm, dstart, k, dtxt) {
    n = split(txt, L, "\n")
    if (L[n] == "") n--
    L[0] = n; D[0] = 0; LO[0] = 0
    i = 1
    while (i <= n) {
        l = L[i]
        if (l != "" && l !~ /^[ \t]/ && is_decl_open(l)) {
            nm = decl_name(l)
            dstart = i
            if (is_decl_oneline(l)) {
                D[++D[0]] = i; i++
            } else {
                D[++D[0]] = i; i++
                while (i <= n) {
                    D[++D[0]] = i
                    if (L[i] != "" && L[i] !~ /^[ \t]/ && L[i] ~ /^end([ \t]|$)/) { i++; break }
                    # an annotation stack (@derive/@doc/@path) names the decl below it
                    if (nm == "" && L[i] !~ /^[ \t]/) nm = decl_name(L[i])
                    i++
                }
            }
            if (REGISTER && nm != "") {
                dtxt = ""
                for (k = dstart; k < i; k++) dtxt = dtxt L[k] "\n"
                sym[nm] = dtxt                       # a later definition wins
                if (!(nm in symorder)) { nsym++; symorder[nm] = nsym }
            }
        } else {
            LO[++LO[0]] = i; i++
        }
    }
}

# --- assembly --------------------------------------------------------------
END {
    # pass A — every block contributes its declarations to the file's symbol
    # table, so a fragment may use a type the doc introduces further down.
    for (b = 1; b <= nb; b++)
        if (mark[b] != "fails" && trim(body[b]) != "")
            split_block(body[b], L, D, LO, 1)

    # pass B — assemble. A `,fails` block with two or more `❌` lines becomes
    # one variant per marked line, the others blanked (line numbers kept).
    vid = nb
    for (b = 1; b <= nb; b++) {
        id = sprintf("%02d%04d", FID, b)
        # EVIDENCE(contrib-no-marker): a block with no marker is compiled as a plain one
        if (mark[b] != "fails") { emit_block(b, id, body[b], 0); continue }
        nx = 0
        nbl = split(body[b], XL, "\n")
        for (k = 1; k <= nbl; k++) {
            if (index(XL[k], "❌") == 0) continue
            tgt = k
            # a marker on a comment-only line designates the next code line
            if (trim(XL[k]) ~ /^\/\//) {
                for (j = k + 1; j <= nbl; j++) if (trim(XL[j]) != "" && trim(XL[j]) !~ /^\/\//) { tgt = j; break }
            }
            XT[++nx] = tgt
        }
        if (nx < 2) { emit_block(b, id, body[b], (nx == 1) ? XT[1] : 0); continue }
        for (x = 1; x <= nx; x++) {
            vt = ""
            for (k = 1; k <= nbl; k++) {
                keep = 1
                for (y = 1; y <= nx; y++) if (y != x && XT[y] == k) keep = 0
                if (k == nbl && XL[k] == "") continue
                vt = vt (keep ? XL[k] : "") "\n"
            }
            emit_block(b, sprintf("%02d%04d", FID, ++vid), vt, XT[x])
        }
    }
}

function emit_block(b, id, txt, target,   L, D, LO, n, nd, nl, k, l, s, o, j, m2, nm) {
    {
        if (trim(txt) == "") { printf "%s\t%s\t%d\tskip\tempty\t-\t0\t0\n", id, DOC, fence[b]; return }

        split_block(txt, L, D, LO, 0)
        n = L[0]; nd = D[0]; nl = LO[0]
        for (k = 1; k <= nd; k++) dline[k] = D[k]
        for (k = 1; k <= nl; k++) lline[k] = LO[k]

        loose_txt = ""
        loose_code = 0
        for (k = 1; k <= nl; k++) {
            l = L[lline[k]]
            loose_txt = loose_txt l "\n"
            s = trim(l)
            if (s != "" && s !~ /^\/\//) loose_code = 1
        }

        has_main = (txt ~ /(^|\n)[ \t]*fn[ \t]+main[ \t]*\(/)
        has_test = (txt ~ /(^|\n)[ \t]*test[ \t]+["']/)

        # ---- emit ---------------------------------------------------------
        sdir = WORK "/snips/f" FID
        snip = sdir "/" id ".blz"
        mapf = WORK "/map/" id ".map"
        rawf = sdir "/" id ".raw"
        printf "%s", txt > rawf
        close(rawf)

        # MULTI-FILE EXAMPLES. A block whose first line is `// <name>.blz …`
        # names the file it represents (the docs already use this convention for
        # a "logic + main + test" layout). Write it into the doc's snippet dir
        # under that name so a sibling block's `import "<name>.blz"` resolves
        # through the source-relative import root, exactly as it would on disk.
        first = L1(txt)
        if (first ~ /^\/\/[ \t]*[A-Za-z0-9_]+\.blz([ \t]|$)/) {
            vname = first
            sub(/^\/\/[ \t]*/, "", vname)
            sub(/[^A-Za-z0-9_.].*$/, "", vname)
            printf "%s", txt > (sdir "/" vname)
            close(sdir "/" vname)
        }
        out = 0

        if (has_main || has_test) {
            mode = has_main ? "prog" : "test"
            for (k = 1; k <= n; k++) { print L[k] > snip; print k > mapf; out++ }
            close(snip); close(mapf)
            printf "%s\t%s\t%d\trun\t%s\t%s\t%d\t%d\n", id, DOC, fence[b], \
                   (mark[b] == "fails" ? "fail" : "ok"), mode, out, target
            return
        }

        mode = (nd > 0) ? ((loose_code) ? "mixed" : "decl") : "stmt"
        if (nd == 0 && !loose_code) { printf "%s\t%s\t%d\tskip\tempty\t-\t0\t0\n", id, DOC, fence[b]; return }

        np = split(STDMODS, P, " ")
        for (k = 1; k <= np; k++) {
            if (txt !~ ("import[^\n]*" P[k])) { print "import \"" P[k] "\"" > snip; print -1 > mapf; out++ }
        }

        # carried context: every decl of this file whose name this block mentions,
        # to a fixpoint (a pulled decl may itself name another).
        # An import's path names a file, not a declaration of that name.
        want = txt
        gsub(/import[ \t]+"[^"]*"/, "import", want)
        changed = 1
        while (changed) {
            changed = 0
            for (nm in sym) {
                if (pulled[nm]) continue
                # skip names this block defines itself
                if (txt ~ ("(^|\n)(@|pub |export |generic )?[a-z]+[ \t]+" nm "([^A-Za-z0-9_]|$)")) { pulled[nm] = 1; continue }
                # whole-word mention, or the `Machine_State` / `Union_Variant` form
                if (want ~ ("(^|[^A-Za-z0-9_])" nm "([^A-Za-z0-9]|$)")) {
                    pulled[nm] = 1; ctxq[++nctx] = nm; want = want sym[nm]; changed = 1
                }
            }
        }
        # emit carried decls in the order they were defined in the doc
        for (o = 1; o <= nsym; o++) {
            for (k = 1; k <= nctx; k++) {
                nm = ctxq[k]
                if (symorder[nm] != o) continue
                m2 = split(sym[nm], CL, "\n")
                if (CL[m2] == "") m2--
                for (j = 1; j <= m2; j++) { print CL[j] > snip; print -1 > mapf; out++ }
            }
        }

        for (k = 1; k <= nd; k++) { print L[dline[k]] > snip; print dline[k] > mapf; out++ }

        if (loose_code) {
            # No row: `main`'s row is inferred from what the loose code reaches.
            # A row written here would be a claim E001 checks (#295), and the
            # harness cannot know which effects the loose code performs.
            print "fn main()" > snip; print -1 > mapf; out++
            # an f-string allocates through StringBuilder, so it needs the arena too
            # `main` is an `allocs` context, so `ambient`, `alloc Foo {}` and an
            # f-string need nothing from the harness. Only a fragment that
            # names an arena `arena` gets one: a value arena it owns for
            # `&arena`, else main's own ambient arena under that name.
            wants_arena = (loose_txt ~ /[^A-Za-z0-9_]arena[^A-Za-z0-9_]/)
            makes_arena = (loose_txt ~ /Arena\.new[ \t]*\(/ || loose_txt ~ /Arena_new[ \t]*\(/ \
                           || loose_txt ~ /with[ \t]+arena/)
            wrap = (wants_arena && !makes_arena)
            if (wrap) {
                # The docs name an arena two ways: `String_concat(arena, …)`
                # (a *Arena, the dominant form) and `Vec_new<T>(&arena, …)`
                # (a value arena). Bind whichever this fragment asks for, at
                # FUNCTION TOP LEVEL — closure captures only resolve against
                # the enclosing function's own locals.
                if (loose_txt ~ /&arena/) {
                    print "    mut arena = Arena.new(64 * 1024)" > snip; print -1 > mapf; out++
                    print "    defer arena.destroy()" > snip;         print -1 > mapf; out++
                } else {
                    print "    const arena: *Arena = ambient" > snip; print -1 > mapf; out++
                }
            }
            for (k = 1; k <= nl; k++) { print L[lline[k]] > snip; print lline[k] > mapf; out++ }
            print "end" > snip; print -1 > mapf; out++
        } else {
            print "fn main()" > snip; print -1 > mapf; out++
            print "end" > snip;       print -1 > mapf; out++
        }
        close(snip); close(mapf)
        printf "%s\t%s\t%d\trun\t%s\t%s\t%d\t%d\n", id, DOC, fence[b], \
               (mark[b] == "fails" ? "fail" : "ok"), mode, out, target
        # context is per-file and cumulative; reset the pull set for the next block
        for (nm in pulled) delete pulled[nm]
        nctx = 0
    }
}
AWK
done

# --- Phase 2: compile, in parallel ------------------------------------------
export SNIP_WORK="$WORK" SNIP_GCC="$DO_GCC" BLITZC
# The width: -j (else the cores) lowered to what memory holds (tools/fanout.sh).
. "$REPO_ROOT/tools/fanout.sh"
JOBS="$(BLITZ_TEST_JOBS="${JOBS:-${BLITZ_TEST_JOBS:-}}" blz_fanout_jobs)"
awk -F'\t' '$4=="run" {print $1}' "$WORK/manifest.tsv" \
  | xargs -r -P "$JOBS" -n 1 "$REPO_ROOT/tools/doc_snippets.sh" --worker

# --- Phase 3: report ---------------------------------------------------------
awk -F'\t' -v WORK="$WORK" -v V="$VERBOSE" '
function readfile(p,   s, l) { s = ""; while ((getline l < p) > 0) s = s l "\n"; close(p); return s }
function firstline(p,   l) { l = ""; getline l < p; close(p); return l }
# doc line for a snippet line (1-based); 0 when the line was synthesized
function docline(id, sl, doc_fence,   k, l, v) {
    k = 0; v = 0
    while ((getline l < (WORK "/map/" id ".map")) > 0) { k++; if (k == sl) { v = l + 0; break } }
    close(WORK "/map/" id ".map")
    return (v > 0) ? doc_fence + v : doc_fence
}
{
    # EVIDENCE(contrib-no-marker): a fence with another word after `blitz` fails the run
    if ($4 == "word") {
        total++; nfail++
        msgs[nfail] = sprintf("FAIL %s:%d a fence of ```%s: the one word after blitz is `,fails`", $2, $3, $5)
        next
    }
    if ($4 == "skip") {
        if ($5 == "advisory") { adv_files++; adv_blocks += $7 } else { skipped++ }
        next
    }
    total++
    id = $1; doc = $2; fence = $3 + 0; expect = $5; mode = $6
    status = firstline(WORK "/res/" id ".status"); if (status == "") status = "FAIL"
    stage  = firstline(WORK "/res/" id ".stage")
    if (expect == "fail") {
        target = $8 + 0
        tl = (target > 0) ? fence + target : fence
        if (status == "OK") {
            nfail++
            if (target > 0)
                msgs[nfail] = sprintf("FAIL %s:%d [%s] this ❌ line COMPILES on its own — the doc claims a rejection the compiler does not make", doc, tl, mode)
            else
                msgs[nfail] = sprintf("FAIL %s:%d [%s] marked ```blitz,fails but it COMPILES — the doc claims a rejection the compiler does not make", doc, fence, mode)
            next
        }
        if (stage != "blitz") {
            nfail++
            msgs[nfail] = sprintf("FAIL %s:%d [%s] marked ```blitz,fails but only GCC rejects it — no Blitz diagnostic fires, so the doc records a hole, not a rule", doc, tl, mode)
            ids[nfail] = id
            next
        }
        if (target > 0) {
            # some diagnostic must name the marked line itself
            err = readfile(WORK "/res/" id ".err")
            ne = split(err, E, "\n"); hit = 0
            for (i = 1; i <= ne && !hit; i++) {
                e = E[i]; sl = 0
                if (match(e, /\.blz:[0-9]+/)) sl = substr(e, RSTART + 5, RLENGTH - 5) + 0
                else if (match(e, /at line [0-9]+/)) sl = substr(e, RSTART + 8, RLENGTH - 8) + 0
                if (sl > 0 && docline(id, sl, fence) == tl) hit = 1
            }
            if (!hit) {
                nfail++
                msgs[nfail] = sprintf("FAIL %s:%d [%s] this ❌ line does not fail on its own — the block is rejected, but no diagnostic names this line", doc, tl, mode)
                ids[nfail] = id
                next
            }
        }
        compiled++
        next
    }
    if (status == "OK") { compiled++; next }

    err = readfile(WORK "/res/" id ".err")
    # first error line + its snippet line number
    sl = 0; msg = ""
    ne = split(err, E, "\n")
    for (i = 1; i <= ne; i++) {
        e = E[i]
        # C001/C002 are the contract verifier reporting what it PROVED — not errors
        if (e ~ /^C00[12]: (Proven|Runtime check)/) continue
        if (e ~ /error:/ || e ~ /Error at/ || e ~ /^[A-Z][0-9]{3}/ || e ~ /^[EVLCGNT]_[A-Z]/) {
            if (match(e, /\.blz:[0-9]+/)) sl = substr(e, RSTART + 5, RLENGTH - 5) + 0
            msg = e
            break
        }
    }
    if (msg == "") { for (i = 1; i <= ne; i++) if (E[i] != "") { msg = E[i]; break } }
    if (msg == "") msg = "(no compiler output)"
    gsub(/^[^ ]*\.blz:[0-9]+:([0-9]+:)?[ \t]*/, "", msg)
    gsub(/^[ \t]+/, "", msg)
    if (length(msg) > 130) msg = substr(msg, 1, 130) "…"
    dl = (sl > 0) ? docline(id, sl, fence) : fence
    nfail++
    msgs[nfail] = sprintf("FAIL %s:%d [%s/%s] %s", doc, dl, mode, stage, msg)
    ids[nfail] = id
}
END {
    printf "doc-snippets: %d blocks | %d compiled | %d skipped | %d failed", total, compiled, skipped, nfail
    if (adv_blocks) printf " (+%d advisory blocks in %d docs not checked)", adv_blocks, adv_files
    printf "\n"
    for (i = 1; i <= nfail; i++) {
        print msgs[i]
        if (V == "1" && ids[i] != "") {
            print "     --- snippet as extracted ---"
            fidx = substr(ids[i], 1, 2) + 0
            rawp = WORK "/snips/f" fidx "/" ids[i] ".raw"
            while ((getline l < rawp) > 0) print "     | " l
            close(rawp)
            print "     --- compiler output ---"
            k = 0
            while ((getline l < (WORK "/res/" ids[i] ".err")) > 0) { k++; if (k <= 25) print "     > " l }
            if (k > 25) print "     > … " (k - 25) " more line(s) in " WORK "/res/" ids[i] ".err (keep it with --keep)"
            close(WORK "/res/" ids[i] ".err")
            print ""
        }
    }
    # EVIDENCE(contrib-snippet-fails): one failed block makes the report exit 1
    exit (nfail > 0) ? 1 : 0
}
' "$WORK/manifest.tsv"
rc=$?
[ $KEEP -eq 1 ] && echo "work dir: $WORK"
# EVIDENCE(contrib-snippet-fails): and the script exits with it
exit $rc
