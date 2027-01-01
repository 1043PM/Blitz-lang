#!/usr/bin/env bash
#
# EVERY DIAGNOSTIC THE COMPILER PRINTS CARRIES A CODE.
#
# WHY. A code is what an author, a tool and an agent key on: it names the
# mistake independently of the prose, it is what `blz check` requires a test
# for, and a message that names the form to write next to it is applied in one
# round (R67). An uncoded message is the one an author loops on. The
# compiler once had 197 of 391 reporting sites uncoded, found only by a manual
# sweep; this makes the sweep a gate, so the count cannot climb back.
#
# WHAT. Every call in src/*.blz to a function that reports a diagnostic with a
# message argument — TypeChecker_error[_with_fix], TypeChecker_const_error[_with_hint]
# (kept, and told by TypeChecker_const_tell as it is), CodeGen_error, Parser_error,
# Parser_errorAt, Parser_errorLine, Parser_report, Parser_lexError, and the
# lexer's `Lexer_makeToken(…, TokenType.Invalid, <msg>)` — must pass a message
# that starts with its code: `"E_…: `, or a short code such as `L013:` /
# `N003:`. The message expression is followed the way a reader would:
#   - a string literal (or an f-string, or `String.concat(arena, <lit>, …)`,
#     or `<lit>.concat(…)`) is coded when its text starts with a code;
#   - a local (`msg`, `m`) is followed to its `const`/`mut` initializer in
#     the same function, and that is classified in turn;
#   - a PARAMETER is coded when every call of its function passes a coded
#     argument there — read off the call sites, however many there are;
#   - a match binding (`case PkgImportOutcome.Bad(msg) =>`) is coded when
#     every construction of that variant passes a coded payload;
#   - a call to one of the BUILDERS below is coded by construction.
# The call sites and constructions a verdict follows are read from ALL of
# src/, whichever files are named: the files named narrow which sites are
# REPORTED, never what is READ, so `lint_diag_codes.sh src/parser.blz` gives
# each of its sites the verdict the whole-tree run gives it.
# The expectation helpers (Parser_expect, Parser_expected, Parser_expectName)
# take no message at all — they build it from src/construct.blz — so they are
# coded by construction and need no scan. A call inside a reporting function's
# own body forwards its caller's message and is not a site.
#
# A message whose first word is `internal:` reports a broken COMPILER
# invariant, not a mistake in the program (no test can trigger one, so it
# cannot carry a code the coverage lint would demand a test for); the text
# says so where it is written.
#
# NON-VACUITY. `--self-test` feeds the scanner coded and uncoded sites through
# a literal, a local, a parameter and a variant payload, and requires exactly
# the uncoded ones; then lints one file of a two-file tree whose parameter is
# called, and whose variants are built, only in the other file, and requires
# the verdicts of the whole-tree run.
#
# Usage: tools/lint_diag_codes.sh [--count] [--self-test] [file.blz ...]
#   --count   print "<uncoded> uncoded of <total> sites" and the uncoded list; exit 0
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"

# Non-literal message expressions that are coded by construction. Each is a
# PREFIX of the argument as written, with the reason it is always coded.
#   ForeignPrior_          every PriorRow carries a code; ForeignPrior_render
#                          writes "<code>: <fix>"
#   Parser_reservedWordMsg(   builds "E_RESERVED_WORD: …"
#   Parser_expectedMsg(    its second argument is the code; its callers are
#                          the expectation helpers, which pass E_SYNTAX
#   TraceMode_unknown(     builds "E_TRACE_MODE: …" on both of its paths (a mode
#                          not in the table, and none written at all) — the one
#                          message the `--trace` flag and a `trace` declaration
#                          share (src/trace_mode.blz)
#   TC_trace_target_problem( the E_TRACE_TARGET message for a trace target —
#                          the one message a `trace <mode> <target>` declaration
#                          and a `--trace=<mode>:<target>` flag share
#                          (src/tc_trace.blz); "" when the target is fine
#   TC_operator_message(   builds "T044: …"; a written operator's report and the
#                          folder's of constants share it (src/tc_operators.blz)
#   TC_enum_const_refusal( builds "E_INT_CONVERT: …", shared by a constant in a
#                          body and a top-level one (src/tc_intconv.blz)
#   Diag_with_context(     a buffered template diagnostic replayed with its
#                          context; the message was coded at the site that
#                          first reported it, which this lint scans
#   p.current.lexeme       only as Parser_lexError's message: the text of an
#                          Invalid token, coded where the lexer makes it — and
#                          `Lexer_makeToken(…, TokenType.Invalid, …)` is scanned
BUILDERS='ForeignPrior_ Parser_reservedWordMsg( Parser_expectedMsg( TraceMode_unknown( TC_trace_target_problem( TC_operator_message( TC_enum_const_refusal( Diag_with_context( p.current.lexeme'

# scan <reported> <file.blz>... -> "<status>\t<file>:<line>\t<callee>\t<message expr>"
# per site. Every file named is EVIDENCE — read for the locals, parameter call
# sites and variant constructions a verdict follows; <reported> (newline-
# separated, as the files are named; empty = all of them) narrows which files'
# sites are printed, and nothing else.
scan() {
    local reported="$1"; shift
    awk -v builders="$BUILDERS" -v reported="$reported" '
    function trim(s) { sub(/^[ \t\n]+/, "", s); sub(/[ \t\n]+$/, "", s); return s }
    # The code part of a line: everything before a // outside a string.
    function code_part(s,    i, c, ins) {
        ins = 0
        for (i = 1; i <= length(s); i++) {
            c = substr(s, i, 1)
            if (ins) { if (c == "\\") { i++; continue } if (c == "\"") ins = 0; continue }
            if (c == "\"") { ins = 1; continue }
            if (c == "/" && substr(s, i + 1, 1) == "/") return substr(s, 1, i - 1)
        }
        return s
    }
    # Split the argument list starting right after "(" in t into ARGS[1..n].
    function split_args(t,    i, c, depth, ins, cur, n) {
        n = 0; depth = 0; ins = 0; cur = ""
        for (i = 1; i <= length(t); i++) {
            c = substr(t, i, 1)
            if (ins) {
                cur = cur c
                if (c == "\\") { i++; cur = cur substr(t, i, 1); continue }
                if (c == "\"") ins = 0
                continue
            }
            if (c == "\"") { ins = 1; cur = cur c; continue }
            if (c == "(" || c == "[" || c == "{") depth++
            if (c == ")" || c == "]" || c == "}") {
                if (depth == 0) { ARGS[++n] = trim(cur); return n }
                depth--
            }
            if (c == "," && depth == 0) { ARGS[++n] = trim(cur); cur = ""; continue }
            cur = cur c
        }
        ARGS[++n] = trim(cur)
        return n
    }
    # The text from column k of line (f, i) onward, a few lines deep.
    function tail_from(f, i, k,    t, j) {
        t = substr(CODE[f, i], k)
        for (j = i + 1; j <= NLF[f] && j <= i + 40; j++) t = t "\n" CODE[f, j]
        return t
    }
    function is_builder(e,    k, nb, b) {
        nb = split(builders, b, " ")
        for (k = 1; k <= nb; k++) if (index(e, b[k]) == 1) return 1
        return 0
    }
    # Index (1-based) of parameter `name` in the header of the function at
    # line (f, fs), or 0.
    function param_index(f, fs, name,    h, n, k, a, p) {
        h = CODE[f, fs]
        if (!match(h, /\(/)) return 0
        delete ARGS
        n = split_args(substr(h, RSTART + 1))
        for (k = 1; k <= n; k++) {
            p = ARGS[k]; sub(/^(store|mut|const)[ \t]+/, "", p); sub(/[ \t]*:.*/, "", p)
            if (p == name) return k
        }
        return 0
    }
    # "coded" | "uncoded" for the message expression e written at line (f, li)
    # inside the function whose header is line (f, fs).
    function classify(e, f, li, fs, depth,    name, j, L, rest, k, v) {
        if (depth > 8) return "uncoded"
        e = trim(e)
        if (substr(e, 1, 2) == "f\"") e = substr(e, 2)
        while (match(e, /^String\.concat\([A-Za-z_][A-Za-z0-9_.]*,[ \t\n]*/)) e = substr(e, RLENGTH + 1)
        if (substr(e, 1, 1) == "\"") {
            if (e ~ /^"(E_[A-Z0-9_]+|[A-Z][0-9][0-9][0-9](-[A-Z]+)?)[: ]/) return "coded"
            if (e ~ /^"internal: /) return "coded"
            return "uncoded"
        }
        if (is_builder(e)) return "coded"
        if (!match(e, /^[a-z_][A-Za-z0-9_]*/)) return "uncoded"
        name = substr(e, 1, RLENGTH)
        for (j = li; j > fs; j--) {
            L = CODE[f, j]
            if (match(L, "(const|mut)[ \t]+" name "[ \t]*(:[ \t]*string)?[ \t]*=[ \t]*")) {
                return classify(substr(L, RSTART + RLENGTH), f, j - 1, fs, depth + 1)
            }
            if (match(L, "case[ \t]+[A-Z][A-Za-z0-9_]*\\.[A-Z][A-Za-z0-9_]*\\([ \t]*" name "[ \t]*\\)")) {
                v = substr(L, RSTART, RLENGTH); sub(/^case[ \t]+/, "", v); sub(/\(.*/, "", v)
                return variant_status(v, depth + 1)
            }
        }
        k = param_index(f, fs, name)
        if (k > 0) return param_status(FNAME[f, fs], k, depth + 1)
        return "uncoded"
    }
    # Every call of function fn, at argument position k, classified.
    function param_status(fn, k, depth,    f, i, pos, m, pre, st, n, any) {
        if ((fn, k) in PSTATUS) return PSTATUS[fn, k]
        PSTATUS[fn, k] = "coded"          # a cycle through itself is not evidence against
        any = 0
        for (f = 1; f <= NF_; f++) for (i = 1; i <= NLF[f]; i++) {
            if (ISDEF[f, i]) continue
            pos = 1
            while ((m = index(substr(CODE[f, i], pos), fn "(")) > 0) {
                m = pos + m - 1
                pos = m + length(fn) + 1
                pre = (m > 1) ? substr(CODE[f, i], m - 1, 1) : ""
                if (pre ~ /[A-Za-z0-9_.]/) continue
                delete ARGS
                n = split_args(tail_from(f, i, pos))
                if (n < k) continue
                any = 1
                st = classify(ARGS[k], f, i, FSTART[f, i], depth)
                if (st != "coded") { PSTATUS[fn, k] = "uncoded"; return "uncoded" }
            }
        }
        if (!any) PSTATUS[fn, k] = "uncoded"
        return PSTATUS[fn, k]
    }
    # Every construction of union variant v, its payload classified.
    function variant_status(v, depth,    f, i, pos, m, pre, st, n, any, C) {
        if (v in VSTATUS) return VSTATUS[v]
        VSTATUS[v] = "coded"
        any = 0
        for (f = 1; f <= NF_; f++) for (i = 1; i <= NLF[f]; i++) {
            C = CODE[f, i]
            if (C ~ /^[ \t]*case[ \t]/) continue
            pos = 1
            while ((m = index(substr(C, pos), v "(")) > 0) {
                m = pos + m - 1
                pos = m + length(v) + 1
                pre = (m > 1) ? substr(C, m - 1, 1) : ""
                if (pre ~ /[A-Za-z0-9_]/) continue
                delete ARGS
                n = split_args(tail_from(f, i, pos))
                any = 1
                st = classify(ARGS[1], f, i, FSTART[f, i], depth)
                if (st != "coded") { VSTATUS[v] = "uncoded"; return "uncoded" }
            }
        }
        if (!any) VSTATUS[v] = "uncoded"
        return VSTATUS[v]
    }
    FNR == 1 { NF_++; NAMEF[NF_] = FILENAME; fs = 1; fname = "" }
    {
        NLF[NF_] = FNR
        CODE[NF_, FNR] = code_part($0)
        if (match($0, /^(pub )?(generic )?fn [A-Za-z_][A-Za-z0-9_]*/)) {
            fname = substr($0, RSTART, RLENGTH); sub(/^.*fn /, "", fname); fs = FNR
            ISDEF[NF_, FNR] = 1
            FNAME[NF_, FNR] = fname
        }
        FSTART[NF_, FNR] = fs
        FNOF[NF_, FNR] = fname
    }
    END {
        nr = split(reported, rl, "\n")
        for (k = 1; k <= nr; k++) if (rl[k] != "") REPORTED[rl[k]] = 1
        for (f = 1; f <= NF_; f++) for (i = 1; i <= NLF[f]; i++) {
            if (ISDEF[f, i]) continue
            if (nr > 0 && !(NAMEF[f] in REPORTED)) continue
            C = CODE[f, i]
            fn = FNOF[f, i]
            if (fn ~ /^(TypeChecker_error|TypeChecker_error_with_fix|TypeChecker_const_error|TypeChecker_const_error_with_hint|TypeChecker_const_tell|CodeGen_error|Parser_error|Parser_errorAt|Parser_errorLine|Parser_report|Parser_lexError|Lexer_makeToken)$/) continue
            pos = 1
            while (match(substr(C, pos), /(TypeChecker_error_with_fix|TypeChecker_error|TypeChecker_const_error_with_hint|TypeChecker_const_error|CodeGen_error|Parser_errorLine|Parser_errorAt|Parser_error|Parser_report|Parser_lexError|Lexer_makeToken)\(/)) {
                k = pos + RSTART - 1
                callee = substr(C, k, RLENGTH - 1)
                pos = k + RLENGTH
                pre = (k > 1) ? substr(C, k - 1, 1) : ""
                if (pre ~ /[A-Za-z0-9_]/) continue
                delete ARGS
                nargs = split_args(tail_from(f, i, pos))
                if (callee == "Lexer_makeToken") {
                    if (ARGS[2] != "TokenType.Invalid") continue
                    idx = 3
                } else if (callee == "CodeGen_error" || callee == "Parser_errorAt") {
                    idx = 3
                } else {
                    idx = 2
                }
                msg = ARGS[idx]
                if (callee == "Parser_lexError" && msg == "p.current.lexeme") st = "coded"
                else st = classify(msg, f, i, FSTART[f, i], 0)
                gsub(/\n[ \t]*/, " ", msg)
                printf "%s\t%s:%d\t%s\t%s\n", st, NAMEF[f], i, callee, substr(msg, 1, 100)
            }
        }
    }
    ' "$@"
}

# lint_tree <root> [file.blz ...] — scan <root>/src/*.blz together with the
# files named, reporting the sites of the files named (all of src/ when none
# is). A file is named relative to <root> or absolutely.
lint_tree() {
    local root="$1"; shift
    cd "$root" || return 2
    local named=() reported="" evidence=() seen=$'\n' f
    for f in "$@"; do
        f="${f#./}"
        case "$f" in "$root"/*) f="${f#"$root"/}" ;; esac
        named+=("$f")
        reported="$reported$f"$'\n'
    done
    # Evidence: the files named (they may lie outside src/), then all of src/,
    # each once — under the one spelling `reported` uses for it.
    for f in ${named[@]+"${named[@]}"} src/*.blz; do
        case "$seen" in *$'\n'"$f"$'\n'*) continue ;; esac
        seen="$seen$f"$'\n'
        evidence+=("$f")
    done
    scan "$reported" "${evidence[@]}"
}

if [ "${1:-}" = "--self-test" ]; then
    tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
    cat > "$tmp/probe.blz" <<'EOF'
fn a(tc: *TypeChecker)
    TypeChecker_error(tc, "E_GOOD: coded", 1)
    TypeChecker_error(tc, "not coded", 2)
    mut msg: string = "also not coded"
    msg = msg.concat(tc.arena, "!")
    TypeChecker_error(tc, msg, 3)
    const m2: string = "L013: coded through a local"
    TypeChecker_error(tc, m2, 4)
end

fn hint(tc: *TypeChecker, why: string, line: i64)
    TypeChecker_error(tc, why, line)
end

fn hint_bad(tc: *TypeChecker, why: string, line: i64)
    TypeChecker_error(tc, why, line)
end

fn callers(tc: *TypeChecker, p: *Parser)
    hint(tc, "E_VIA_PARAM: coded at every call", 1)
    hint_bad(tc, "E_ONE: coded here", 1)
    hint_bad(tc, "but not here", 1)
    match o
        case Outcome.Bad(m) =>
            Parser_error(p, m)
    end
end

fn makes() -> Outcome
    return Outcome.Bad("uncoded payload")
end
EOF
    got="$(scan "" "$tmp/probe.blz" | awk -F'\t' '$1 == "uncoded" { print $2 }' | sed 's|.*:||' | tr '\n' ' ')"
    if [ "$got" != "3 6 16 25 " ]; then
        echo "self-test: FAILED — uncoded lines reported: '$got' (want '3 6 16 25 ')"
        exit 1
    fi

    # A file whose verdicts rest on another file: `relay` is called, and
    # Remote's variants are built, only in b.blz.
    mkdir -p "$tmp/tree/src"
    cat > "$tmp/tree/src/a.blz" <<'EOF'
fn reports(p: *Parser)
    match o
        case Remote.Bad(m) =>
            Parser_error(p, m)
        case Remote.Worse(w) =>
            Parser_error(p, w)
    end
end

fn relay(p: *Parser, why: string)
    Parser_error(p, why)
end
EOF
    cat > "$tmp/tree/src/b.blz" <<'EOF'
fn makes(p: *Parser) -> Remote
    relay(p, "E_FROM_B: coded where it is called")
    Parser_error(p, "uncoded, and in b")
    if x return Remote.Worse("uncoded payload, built in b") end
    return Remote.Bad("E_FROM_B: coded where it is built")
end
EOF
    whole="$(lint_tree "$tmp/tree")"
    whole_a="$(printf '%s\n' "$whole" | awk -F'\t' 'index($2, "src/a.blz:") == 1')"
    for spelling in src/a.blz ./src/a.blz "$tmp/tree/src/a.blz"; do
        one="$(lint_tree "$tmp/tree" "$spelling")"
        if [ "$one" != "$whole_a" ]; then
            echo "self-test: FAILED — linting '$spelling' alone disagrees with the whole-tree run:"
            echo "  alone:"; printf '%s\n' "$one" | sed 's/^/    /'
            echo "  whole tree, a.blz's sites:"; printf '%s\n' "$whole_a" | sed 's/^/    /'
            exit 1
        fi
    done
    got="$(printf '%s\n' "$whole" | awk -F'\t' '$1 == "uncoded" { print $2 }' | tr '\n' ' ')"
    if [ "$got" != "src/a.blz:6 src/b.blz:3 " ]; then
        echo "self-test: FAILED — two-file tree reported '$got' (want 'src/a.blz:6 src/b.blz:3 ')"
        exit 1
    fi
    echo "self-test: uncoded literals, locals, parameters and variant payloads are reported, coded ones pass; one file of a tree gets the whole-tree verdicts ✓"
    exit 0
fi

COUNT=0
if [ "${1:-}" = "--count" ]; then COUNT=1; shift; fi
out="$(lint_tree "$REPO" "$@")" || exit 2
total="$(printf '%s\n' "$out" | grep -c . || true)"
bad="$(printf '%s\n' "$out" | awk -F'\t' '$1 == "uncoded"')"
nbad="$(printf '%s\n' "$bad" | grep -c . || true)"
if [ "$COUNT" -eq 1 ]; then
    echo "$nbad uncoded of $total diagnostic sites"
    printf '%s\n' "$bad" | awk -F'\t' 'NF { print "    " $2 "  " $3 "  " $4 }'
    exit 0
fi
if [ "$total" -eq 0 ]; then
    echo "✗ diagnostic-code lint: found no reporting sites — did a reporting function get renamed?"
    exit 1
fi
# EVIDENCE(ast-diag-codes): a diagnostic whose message has no code is refused
if [ "$nbad" -gt 0 ]; then
    echo "✗ $nbad of $total diagnostic sites report a message that does not start with its code:"
    printf '%s\n' "$bad" | awk -F'\t' '{ print "    " $2 "  " $3 "(… " $4 " …)" }'
    echo "  Start the message with the code the mistake has (\`E_…: \`) — reuse one when the concept is"
    echo "  the same, and name the form the author should write. A structural parse error needs no"
    echo "  message at all: Parser_expect / Parser_expected / Parser_expectName build it (src/construct.blz)."
    exit 1
fi
echo "✓ all $total diagnostic sites carry a code"
