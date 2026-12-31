#!/usr/bin/env bash
# lint_doc_canon.sh — the canonical CALL SPELLING, enforced where agents read it.
#
# THE GAP THIS CLOSES.  `blz lint-docs` already refuses an underscore call site
# — but it scans `src/*.blz` and `std/*.blz`, and only the `String_` prefix. The
# ```blitz blocks in the docs were never scanned by anything but
# `tools/doc_snippets.sh`, which compiles them; and a non-canonical spelling
# COMPILES, because the dot form and the prefix form are one C symbol. So the
# dogfooding round that canonicalised the compiler's own source left ~250 doc
# lines still showing the old form — in exactly the files an agent reads to
# learn how to write Blitz. Every one of them is a working example of the
# spelling we retired, which is worse than no example: it is a corpus.
#
# Non-vacuity: run against the tree at 93f945d it names 212 lines across ten
# files — CLAUDE.md 65, STDLIB.md 53, SYNTAX.md 48, MEMORY.md 19, README.md 10,
# FEATURES.md 8, skills/05 4, ARCHITECTURE.md 2, STATE_MACHINES.md 1,
# AGENT_WORKFLOW.md 1 — which is the drift this file was written for.
#
# ---------------------------------------------------------------------------
# WHAT IT CHECKS  (inside ```blitz blocks only — prose is never matched)
# ---------------------------------------------------------------------------
#   D1  A stdlib CALL written with the underscore prefix.  `String_concat(a,s,x)`
#       is `s.concat(a, x)`; `Vec_push<i64>(&v,10)` is `v.push(10)`. The
#       declaration keeps the underscore (that IS the C symbol), so `fn X_y` and
#       `generic fn X_y` are never matched.
#
#   D2  A retired NAME.  `print_int`, `StringArray`, `Vec_len`, `StringMap_`,
#       `HashMap_string_i64_*`, `PoolKey_isValid`, `Arena.allocStringArray` —
#       names that no longer resolve to anything.
#
#   D3  A restated type argument.  `return Ok<i64>(n)` inside `-> Result<i64>`
#       says the payload type twice. Keyed on `return` precisely because a
#       `return` always sits in a context that already declares the type, while
#       a free-standing `const r: Result<i64> = Ok<i64>(7)` may legitimately
#       differ from its enclosing block's (the `test` block case) and is left
#       alone. Same for `assertOk<T>(r)`, whose T comes from the argument.
#
# ---------------------------------------------------------------------------
# WHAT IT DELIBERATELY DOES NOT CHECK
# ---------------------------------------------------------------------------
#   Three names are listed ($EXEMPT), because none is a Blitz declaration to read a
#   property off: `String_from`/`String_new` are preamble-internal C helpers no
#   namespace form can reach, and `Vec_iter` is not a function at all — it is
#   the syntactic head codegen matches to fuse a lazy chain.
#
#   No exemption exists for a POINTER element. An earlier draft carried one, on
#   the belief that `v.push(x)` on a `Vec<*T>` leaves the monomorphization
#   unregistered. Measured: it does not — `Vec<*Node>` through an annotated
#   binding is fine, and `Vec<i64>` through an UNANNOTATED `alloc` binding fails
#   identically, so the element type was never the discriminator. That was
#   DEBT(alloc-binding-instantiation), since CLOSED — the collect pass now types
#   an unannotated binding from its initializer, so neither spelling needs the
#   prefix form and the exemption stays absent for both.
#
#   A machine event (`Order_ship(&m)` → `m.ship()`) is NOT matched: it is
#   textually indistinguishable from `Foo_alloc(&arena)` and `Foo_clone(&x, a)`,
#   which are canonical. A line-based rule that guessed here would fire on
#   correct code, which is the failure mode this repo treats as worse than a
#   miss. Field-vs-accessor (`v.length()`) is skipped for the same reason —
#   `p.length()` on a Pool and `s.length()` on a HashSet are correct.
#
#   `->` in field position and a wrong arity are left to the compiler:
#   doc_snippets.sh compiles every block, so E_ARROW already gates them.
#
# ---------------------------------------------------------------------------
# HOW TO SHOW AN ANTI-CANONICAL EXAMPLE ON PURPOSE
# ---------------------------------------------------------------------------
#   Two escapes, both of which make the intent visible to a READER as well as to
#   this script — which is the point. Either fence the block ```blitz,fails
#   (doc_snippets.sh already requires such a block to be rejected by the
#   compiler), or mark the individual line with ❌. A "don't write this" example
#   with no marker is indistinguishable from drift, and is meant to be.
#
# ---------------------------------------------------------------------------
# SCOPE
# ---------------------------------------------------------------------------
#   Every Markdown file the repo owns — tools/doc_corpus.sh, the same predicate
#   doc_snippets.sh reads, so the gate that COMPILES a block and the gate that
#   checks its SPELLING can no longer disagree about which blocks exist. They
#   did: this scanned 23 files to doc_snippets.sh's 148, and 198 retired call
#   sites sat in the difference.
#
#   `**/archive/**` are dated records of what was decided on a day;
#   rewriting their code would falsify them, so they are ADVISORY — counted and
#   named in the output, never failed on. That is deliberately not the same as
#   being outside the scan: an excused hit is visible and revisitable, an
#   unscanned one is silence that reads as a clean bill.
#
#   Usage:  tools/lint_doc_canon.sh            report + exit 1 on any hit
#           tools/lint_doc_canon.sh --count    counts per file, always exit 0
#           tools/lint_doc_canon.sh -f FILE    only this doc
set -u
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

COUNT_ONLY=false
FILES=()
while [ $# -gt 0 ]; do
    case "$1" in
        --count)   COUNT_ONLY=true; shift ;;
        -f|--file) FILES+=("$2"); shift 2 ;;
        *)         echo "unknown arg: $1" >&2; exit 2 ;;
    esac
done

# THE SCOPE IS NOT A GLOB HERE. It was — `docs/ai/*.md docs/ai/skills/*.md`,
# 23 of the repo's 150 Markdown files — while doc_snippets.sh, the gate that
# COMPILES the very same blocks, walked all of docs/. So one gate could see a
# snippet and the other could not, and 198 retired call sites sat in the
# difference: in vision docs and research rounds, which is precisely the corpus
# an agent reads when CLAUDE.md does not answer. Both gates now read
# tools/doc_corpus.sh.
#
# ADVISORY files (an archived document, the full walkthrough) are
# still not FAILED on — a record that must be edited to satisfy a gate stops
# being a record — but they are now REPORTED, because "outside the file list"
# and "seen and excused" look identical on a green run and are not the same.
ADVISORY_RE="$(tools/doc_corpus.sh advisory)"
if [ ${#FILES[@]} -eq 0 ]; then
    while IFS= read -r f; do FILES+=("$f"); done < <(tools/doc_corpus.sh all)
fi

# Names std/ does not declare as Blitz functions — see the header.
EXEMPT="String_from|String_new|Vec_iter"

# D5's candidate set: every std/ function that HAS a dot form, derived rather
# than listed. A name qualifies when it is `<Upper…>_<method>` — an
# uppercase-initial prefix is what `Recv.method` lowers through, and it is also
# what a receiver's type name is. A lowercase-initial name (`Time.sleepMillis`,
# `pow_i64`, `Arena.tryAllocBytes`, `blitz_spawn`) has no owning type, so its
# underscore is the only spelling it will ever have and it is never a finding.
# Three exemptions, all read off the name or the signature, never off a list:
#   * not a declaration       — $EXEMPT above
#   * a digit-leading method  — `Http_200`; `Http.200(` is not an identifier
#   * a keyword method        — `Pool_with`, `HttpRouter_match`; `p.with(` is a
#                               parse error. The keyword set comes from the
#                               lexer's own table (Lexer_is_keyword).
KEYWORDS=$(
    awk '/^fn Lexer_is_keyword\(/ { on=1 } on && /^end/ { on=0 } on' \
        src/lexer.blz 2>/dev/null | grep -oP '"\K[a-z]+(?=")' | sort -u | paste -sd'|'
)
[ -n "$KEYWORDS" ] || KEYWORDS='with|match'      # lexer unreadable: keep the gate sound
# D4's exemptions: the String_ functions with no receiver — whose first
# parameter after an `*Arena` is not a string (`String.fromInt(arena, n)`,
# `String.join(arena, parts, sep)`, `String.placed(p, n)`) — read off their
# std/ signatures, never listed.
STRING_STATICS=$(grep -hoP '^\s*(pub\s+)?fn\s+String_\K[A-Za-z0-9_]+\s*\([^)]*\)' std/*.blz 2>/dev/null | awk '{
    n = $0; sub(/[ \t]*\(.*/, "", n); a = $0; sub(/^[^(]*\(/, "", a); sub(/\)$/, "", a)
    k = split(a, ps, ","); r = ""
    for (i = 1; i <= k; i++) { t = ps[i]; sub(/^[^:]*:[ \t]*/, "", t); gsub(/^[ \t]+|[ \t]+$/, "", t); if (t == "*Arena") continue; r = t; break }
    if (r != "string" && r != "*string") print n
}' | sort -u | paste -sd'|')
[ -n "$STRING_STATICS" ] || { echo "✗ lint_doc_canon: no receiver-less String_ function found in std/ — the signature scan broke" >&2; exit 1; }
DOTTABLE=""
while IFS= read -r name; do
    [ -n "$name" ] || continue
    method=${name#*_}
    case "$method" in [0-9]*) continue ;; esac
    grep -qP "^($KEYWORDS)$" <<< "$method" && continue
    grep -qP "^($EXEMPT)$" <<< "$name"   && continue
    DOTTABLE="$DOTTABLE${DOTTABLE:+|}$name"
done < <(
    grep -hoP '^\s*(pub\s+)?(generic\s+)?fn\s+\K[A-Z][A-Za-z0-9]*_[A-Za-z0-9_]+' \
        std/*.blz 2>/dev/null | sort -u
)

scan_tables() {
    # stdin: the doc. D5 — an API-reference row whose FIRST cell names a
    # declaration instead of a call. Scoped to a table whose first header cell
    # is Call/Function/Method, because that header IS the author's claim that
    # the cells below it are call spellings; a prose mention of a declaration
    # elsewhere in the row (or the doc) is left alone on purpose.
    [ -n "$DOTTABLE" ] || return 0
    awk '
        /^[[:space:]]*```/ { fence = !fence; next }
        fence { next }
        /^[[:space:]]*\|/ {
            if (!intable) {
                hdr = $0
                sub(/^[[:space:]]*\|[[:space:]]*/, "", hdr); sub(/[[:space:]]*\|.*/, "", hdr)
                gsub(/`|\*/, "", hdr)
                intable = 1
                callcol = (hdr == "Call" || hdr == "Function" || hdr == "Method")
                next
            }
            if ($0 ~ /^[[:space:]]*\|[-: |]*$/) next
            if (!callcol) next
            cell = $0
            sub(/^[[:space:]]*\|[[:space:]]*/, "", cell); sub(/[[:space:]]*\|.*/, "", cell)
            print NR "\t" cell "\t" $0
            next
        }
        { intable = 0 }
    ' \
    | grep -vP '❌' \
    | while IFS=$'\t' read -r ln cell text; do
        if grep -qP "\`($DOTTABLE)\b" <<< "$cell"; then
            printf '%s\tD5 API table names the declaration — write the call\t%s\n' "$ln" "$text"
        fi
    done
}

scan() (
    # stdin: the doc. Emits "line<TAB>rule<TAB>text" for each hit.
    #
    # Each rule's regex runs ONCE over the doc's code lines, not once per line:
    # six processes a line across ~7,500 lines was over a minute of `blz check`.
    # The rules, their regexes and their order are unchanged — a line reports
    # the FIRST rule it breaks, D1 before D2 before D3 before D4.
    local w
    w=$(mktemp -d "${TMPDIR:-/tmp}/doc_canon.XXXXXX")
    trap 'rm -rf "$w"' EXIT
    awk '
        /^[[:space:]]*```blitz,fails/ { blk=0; skip=1; next }   # deliberate counter-example
        /^[[:space:]]*```blitz/       { blk=1; skip=0; next }
        /^[[:space:]]*```/            { if (blk||skip) { blk=0; skip=0; next } }
        blk { print NR "\t" $0 }
    ' \
    | grep -vP '❌' \
    | awk -F'\t' -v rows="$w/rows" -v codes="$w/codes" '
        {
            # `read -r ln text` with IFS=TAB: the text is the rest of the line,
            # its leading and trailing tabs dropped.
            t = $0; sub(/^[^\t]*\t+/, "", t); sub(/\t+$/, "", t)
            print $1 "\t" t > rows
            # Strip string literals and trailing comments: a doc legitimately
            # shows emitted C text and names a retired symbol inside a comment
            # that explains the retirement.
            c = t; gsub(/"[^"]*"/, "", c); sub(/\/\/.*/, "", c)
            print c > codes
        }'
    [ -s "$w/rows" ] || { rm -rf "$w"; return 0; }
    # The row numbers (1-based, in $w/codes) each regex matches.
    hit() { grep -nP "$1" "$w/codes" | cut -d: -f1 > "$w/$2"; }
    grep -nF 'fn ' "$w/codes" | cut -d: -f1 > "$w/fndecl"
    # The candidate set is DERIVED from std/*.blz (see $DOTTABLE), not a list
    # of prefixes. It used to name seven — String, Vec, HashMap, HashSet,
    # Pool, Channel, StringBuilder — so `File_read(arena, path)` and
    # `Stdin_readLine(a, n)` sat in the docs' code blocks unflagged, which is
    # over half the stdlib's namespace modules. Deriving it also keeps the
    # rule from firing on a name the DOC ITSELF declares: skills/05 defines
    # `JSON_parse_field` in its own example, and a prefix rule would have
    # called the author's own function non-canonical.
    hit "(^|[^A-Za-z0-9_.])($DOTTABLE)\s*(<[^>]*>)?\s*\(" dot
    hit "(^|[^A-Za-z0-9_.])($EXEMPT)\b" exempt
    # `\bStringArray\b` and not a bare substring: `Arena_allocStringArray`
    # is a live preamble helper, and matching inside it flagged correct code.
    hit 'print_int\s*\(|print_float\s*\(|println_int\s*\(|\bStringArray\b|PoolKey_isValid|StringMap_|HashMap_string_[a-z]|Vec_len\s*\(|Vec_cap\s*\(|HashMap_size\s*\(|Pool_cap\s*\(|HashSet_size\s*\(' retired
    hit 'return\s+(Ok|Error)\s*<|assert_(ok|err)\s*<' restated
    # D4: the namespace form on a method that HAS a receiver. `String.` is
    # correct only for a function with no string to move left of the dot
    # ($STRING_STATICS, read off std/'s signatures) and on a pipeline RHS, where
    # the piped value fills a slot chosen by type and there is no receiver
    # position at all.
    grep -nF '|>' "$w/codes" | cut -d: -f1 > "$w/pipe"
    hit "(^|[^A-Za-z0-9_.])String\\.(?!($STRING_STATICS)\\b)[a-z][A-Za-z0-9_]*\\s*\\(" strns
    awk -F'\t' -v w="$w" '
        BEGIN {
            n = split("fndecl dot exempt retired restated pipe strns", sets, " ")
            for (i = 1; i <= n; i++)
                while ((getline r < (w "/" sets[i])) > 0) on[sets[i], r] = 1
        }
        {
            r = NR; ln = $1; t = $0; sub(/^[^\t]*\t/, "", t)
            if (!on["fndecl", r] && on["dot", r] && !on["exempt", r])
                printf "%s\tD1 prefix call — write the receiver form\t%s\n", ln, t
            else if (on["retired", r])
                printf "%s\tD2 not a Blitz name — nothing declares it\t%s\n", ln, t
            else if (on["restated", r])
                printf "%s\tD3 restated type argument — drop the <T>\t%s\n", ln, t
            else if (!on["pipe", r] && on["strns", r])
                printf "%s\tD4 namespace form on a method with a receiver\t%s\n", ln, t
        }' "$w/rows"
    rm -rf "$w"
)

TOTAL=0
ADV_TOTAL=0; ADV_FILES=0
REPORT=""
for doc in "${FILES[@]}"; do
    [ -f "$doc" ] || continue
    hits=$( { scan < "$doc"; scan_tables < "$doc"; } | sort -n -k1,1 )
    [ -n "$hits" ] || continue
    n=$(printf '%s\n' "$hits" | grep -c '')

    # An advisory doc is a dated record: counted and named, never failed on.
    if grep -qE "$ADVISORY_RE" <<< "$doc"; then
        ADV_TOTAL=$((ADV_TOTAL + n)); ADV_FILES=$((ADV_FILES + 1))
        $COUNT_ONLY && printf '%5d  %s (advisory)\n' "$n" "$doc"
        continue
    fi

    TOTAL=$((TOTAL + n))
    if $COUNT_ONLY; then
        printf '%5d  %s\n' "$n" "$doc"
    else
        REPORT+=$(printf '\n\033[1m%s\033[0m\n' "$doc")
        while IFS=$'\t' read -r ln rule text; do
            REPORT+=$(printf '\n  %s:%s  \033[33m%s\033[0m\n      %s' "$doc" "$ln" "$rule" "$text")
        done <<< "$hits"
        REPORT+=$'\n'
    fi
done

advisory_note() {
    [ "$ADV_TOTAL" -gt 0 ] || return 0
    echo -e "\033[33m  note: $ADV_TOTAL spelling(s) that are not Blitz across $ADV_FILES advisory file(s)" \
            "(archive, walkthrough) — reported, not failed: each is a dated" \
            "record, and rewriting its code would falsify it. Run --count to list them.\033[0m"
}

if $COUNT_ONLY; then
    printf '%5d  TOTAL (enforced)\n' "$TOTAL"
    printf '%5d  TOTAL (advisory)\n' "$ADV_TOTAL"
    exit 0
fi

if [ "$TOTAL" -eq 0 ]; then
    echo -e "\033[32m✓ doc canon: every \`\`\`blitz call site uses the canonical spelling\033[0m"
    advisory_note
    exit 0
fi

echo -e "\033[31m✗ Non-canonical spelling in a \`\`\`blitz block ($TOTAL):\033[0m"
echo -e "$REPORT"
cat <<'EOF'
  These blocks are the corpus an agent learns from, so a spelling that is not
  Blitz here teaches it to every reader. Rewrite to the canonical form, or —
  if the example is deliberately wrong — fence it ```blitz,fails or mark the
  line ❌ so the intent is visible to a reader too.
EOF
exit 1
