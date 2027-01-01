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
#   - a call of a function of src/ is coded when everything that it `return`s
#     is, read in its own body by these same rules. There is no list of trusted
#     names: a function is a builder by what it returns;
#   - a text written in two parts, `<code>.concat(arena, ": …")`, is coded when
#     its first part is a code: a literal, a parameter at every call, or a field
#     in every literal of its struct (`row.code`, the foreign-prior table);
#   - an element of a list (`b.msgs[i]`) is coded when all that is pushed there is.
# A function may also return "" for "nothing to say" (`ForeignPrior_message`).
# What it returns is then a message only where the caller asks its `.length`, so
# a site that reports it unasked is refused.
# A reporting function's own message parameter is coded, since each call of it
# is a site of this scan.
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
# each of those ways, and requires exactly the uncoded ones; then lints one file
# of a two-file tree whose parameter is called, and whose variants are built,
# only in the other file, and requires the verdicts of the whole-tree run. Then
# it takes every builder that a site of the real src/ was read through
# (`--builders` prints them), plants a fault in each, one at a time (the code
# taken out of each text that its body starts with one, or else a `return` of a
# text with no code), and requires that the lint names a site each time.
#
# Usage: tools/lint_diag_codes.sh [--count] [--builders] [--self-test] [file.blz ...]
#   --count   print "<uncoded> uncoded of <total> sites" and the uncoded list; exit 0
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"

# scan <reported> <file.blz>... -> "<status>\t<file>:<line>\t<callee>\t<message expr>"
# per site. Every file named is EVIDENCE — read for the locals, parameter call
# sites and variant constructions a verdict follows; <reported> (newline-
# separated, as the files are named; empty = all of them) narrows which files'
# sites are printed, and nothing else.
scan() {
    local reported="$1"; shift
    awk -v reported="$reported" -v builders="${BUILDERS:-}" '
    BEGIN {
        # The functions that report the message they are given: each call of one is a site.
        names = "TypeChecker_error_with_fix|TypeChecker_error|TypeChecker_const_error_with_hint|TypeChecker_const_error|CodeGen_error_as_is|CodeGen_error|Parser_errorLine|Parser_errorAt|Parser_error|Parser_report|Parser_lexError|Lexer_makeTokenAt|Lexer_makeToken"
        SINKS = "^(" names ")$"; SINKCALL = "(" names ")\\("
    }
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
    # The verdict on two texts of which the program takes one.
    function both(a, b) {
        if (a == "") return b
        if (a == "uncoded" || b == "uncoded") return "uncoded"
        return (a == b) ? a : "maybe"
    }
    # The declared type of the name v at line (f, li), with no `*`: of its local, or of a parameter.
    function type_of(v, f, li, fs,    j, L, h) {
        for (j = li; j > fs; j--) {
            L = CODE[f, j]
            if (match(L, "(const|mut)[ \t]+" v "[ \t]*:[ \t]*\\*?[A-Z][A-Za-z0-9_]*")) {
                L = substr(L, RSTART, RLENGTH); sub(/^.*[:* \t]/, "", L); return L
            }
            if (match(L, "(const|mut)[ \t]+" v "[ \t]*=[ \t]*[A-Z][A-Za-z0-9_]*[ \t]*\\{")) {
                L = substr(L, RSTART, RLENGTH); sub(/[ \t]*\{$/, "", L); sub(/^.*[= \t]/, "", L); return L
            }
        }
        h = CODE[f, fs]
        if (match(h, "[(, \t]" v "[ \t]*:[ \t]*\\*?[A-Z][A-Za-z0-9_]*")) {
            L = substr(h, RSTART, RLENGTH); sub(/^.*[:* \t]/, "", L); return L
        }
        return ""
    }
    # "coded", "uncoded", "empty" ("" alone) or "maybe" (coded, or "") for the
    # message expression e written at line (f, li) inside the function whose
    # header is line (f, fs). want = "code": e is the part before its ": ".
    function classify(e, f, li, fs, depth, want,    name, j, L, k, v, st, one, rest) {
        if (depth > 24) return "uncoded"
        e = trim(e)
        if (substr(e, 1, 2) == "f\"") {
            e = substr(e, 2)
            # What an f-string begins with is how its text begins.
            if (match(e, /^"\{[a-z_][A-Za-z0-9_]*\}/)) return classify(substr(e, 3, RLENGTH - 3), f, li, fs, depth + 1, want)
        }
        while (match(e, /^String\.concat\([A-Za-z_][A-Za-z0-9_.]*,[ \t\n]*/)) e = substr(e, RLENGTH + 1)
        if (substr(e, 1, 1) == "\"") {
            if (want == "code") return (e ~ /^"(E_[A-Z0-9_]+|[A-Z][0-9][0-9][0-9](-[A-Z]+)?)"/) ? "coded" : "uncoded"
            if (e ~ /^"(E_[A-Z0-9_]+|[A-Z][0-9][0-9][0-9](-[A-Z]+)?)[: ]/) return "coded"
            if (e ~ /^"internal: /) return "coded"
            if (e ~ /^""($|[^.])/) return "empty"
            return "uncoded"
        }
        # A code, and then its text.
        if (want != "code" && match(e, /^[A-Za-z_][A-Za-z0-9_.]*\.concat\([A-Za-z_][A-Za-z0-9_.]*,[ \t\n]*f?": /)) {
            L = substr(e, 1, RLENGTH); sub(/\.concat\(.*/, "", L)
            return classify(L, f, li, fs, depth + 1, "code")
        }
        if (match(e, /^[A-Za-z_][A-Za-z0-9_]*\(/)) return returns_status(substr(e, 1, RLENGTH - 1), depth + 1, want)
        if (!match(e, /^[a-z_][A-Za-z0-9_]*/)) return "uncoded"
        name = substr(e, 1, RLENGTH)
        rest = substr(e, RLENGTH + 1)
        if (rest ~ /^(\.[a-z_][A-Za-z0-9_]*)+\[/) { match(rest, /\.[a-z_][A-Za-z0-9_]*\[/); return pushed_status(substr(rest, RSTART + 1, RLENGTH - 2), depth + 1, want) }
        if (match(rest, /^\.[a-z_][A-Za-z0-9_]*/) && substr(rest, RLENGTH + 1, 1) != "(") {
            v = substr(rest, 2, RLENGTH - 1)
            if (substr(rest, RLENGTH + 1, 1) == ".") { k = substr(rest, RLENGTH + 2); if (k !~ /^[a-z_][A-Za-z0-9_]*\(/) return "uncoded" }
            return field_status(type_of(name, f, li, fs), v, depth + 1, want)
        }
        # What keeps the start of the text: itself, `.concat(…)`, and a slice from 0.
        if (rest ~ /^\.[a-z]/ && rest !~ /^\.concat\(/ && rest !~ /^\.slice\([^,]*,[ \t]*0[ \t]*,/) return "uncoded"
        if (rest ~ /^\[/) return "uncoded"
        st = ""
        for (j = li; j > fs; j--) {
            L = CODE[f, j]
            if (match(L, "(const|mut)[ \t]+" name "[ \t]*(:[ \t]*string)?[ \t]*=[ \t]*")) {
                one = classify(substr(L, RSTART + RLENGTH), f, j - 1, fs, depth + 1, want)
                # (An empty start that is written over below is no message of its own.)
                if (one == "empty" && st != "") one = "maybe"
                return asked(name, both(st, one), f, j, li)
            }
            # Written over: `name = …`, and not with its own text in front.
            if (match(L, "(^|[ \t])" name "[ \t]*=[ \t]*") && substr(L, RSTART + RLENGTH, 1) != "=" && L !~ "^[ \t]*(const|mut|if|elif)[ \t][^=]*[=!<>]=") {
                one = substr(L, RSTART + RLENGTH)
                if (one !~ "^" name "[^A-Za-z0-9_]") st = both(st, classify(one, f, j - 1, fs, depth + 1, want))
            }
            if (match(L, "case[ \t]+[A-Z][A-Za-z0-9_]*\\.[A-Z][A-Za-z0-9_]*\\([ \t]*" name "[ \t]*\\)")) {
                v = substr(L, RSTART, RLENGTH); sub(/^case[ \t]+/, "", v); sub(/\(.*/, "", v)
                return both(st, variant_status(v, depth + 1))
            }
        }
        k = param_index(f, fs, name)
        if (k > 0) return asked(name, both(st, param_status(FNAME[f, fs], k, depth + 1, want)), f, fs, li)
        return "uncoded"
    }
    # A text that may be "" is a message where its length was asked between its declaration and its use.
    function asked(name, st, f, from, to,    j) {
        if (st != "maybe") return st
        for (j = from; j <= to + 1; j++) if (CODE[f, j] ~ "(^|[^A-Za-z0-9_.])" name "\\.length") return "coded"
        return st
    }
    # Everything that the function fn returns, read in its body.
    function returns_status(fn, depth, want,    f, i, L, st, key, any) {
        key = fn SUBSEP want
        if (key in RSTATUS) return RSTATUS[key]
        if (!(fn in FDEF)) return RSTATUS[key] = "uncoded"
        RSTATUS[key] = "coded"            # a cycle through itself is not evidence against
        f = FDEFF[fn]; st = ""; any = 0
        for (i = FDEF[fn] + 1; i <= NLF[f] && !(CODE[f, i] ~ /^end/); i++) {
            L = CODE[f, i]
            if (!match(L, /(^|[ \t])return([ \t]+|$)/)) continue
            any = 1
            st = both(st, classify(substr(L, RSTART + RLENGTH), f, i, FDEF[fn], depth, want))
        }
        if (!any || st == "empty") st = "uncoded"
        READ[fn] = 1
        return RSTATUS[key] = st
    }
    # May the assignment e, `v.field = …` at line (f, i), be to a struct t? Not where the type of v is written, and another.
    function assigns_to(t, e, f, i,    of) {
        sub(/\..*/, "", e)
        of = type_of(e, f, i, FSTART[f, i])
        return of == "" || of == t
    }
    # A field of a struct: every literal of it that src/ writes, and every assignment to a field of that name.
    function field_status(t, fld, depth, want,    f, i, pos, m, pre, n, k, v, st, any, key, nw, w, FI, WH) {
        if (t == "") return "uncoded"
        key = t SUBSEP fld SUBSEP want
        if (key in DSTATUS) return DSTATUS[key]
        DSTATUS[key] = "coded"
        any = 0
        nw = split(lines_with("." fld), WH, " ")
        for (w = 1; w <= nw; w++) {
            split(WH[w], FI, ":"); f = FI[1]; i = FI[2]
            if (match(CODE[f, i], "[a-z_][A-Za-z0-9_]*\\." fld "[ \t]*=[ \t]*[^= \t]") && assigns_to(t, substr(CODE[f, i], RSTART), f, i) && classify(substr(CODE[f, i], RSTART + RLENGTH - 1), f, i, FSTART[f, i], depth, want) != "coded") return DSTATUS[key] = "uncoded"
        }
        nw = split(lines_with(t), WH, " ")
        for (w = 1; w <= nw; w++) {
            split(WH[w], FI, ":"); f = FI[1]; i = FI[2]
            pos = 1
            while (match(substr(CODE[f, i], pos), t "[ \t]*\\{")) {
                m = pos + RSTART - 1
                pos = m + RLENGTH
                pre = (m > 1) ? substr(CODE[f, i], m - 1, 1) : ""
                if (pre ~ /[A-Za-z0-9_]/) continue
                delete ARGS
                n = split_args(tail_from(f, i, pos))
                any = 1; v = ""
                for (k = 1; k <= n; k++) {
                    if (ARGS[k] == fld) v = fld
                    if (match(ARGS[k], "^" fld "[ \t]*:[ \t]*")) v = substr(ARGS[k], RLENGTH + 1)
                }
                if (v == "" || classify(v, f, i, FSTART[f, i], depth, want) != "coded") return DSTATUS[key] = "uncoded"
            }
        }
        if (!any) DSTATUS[key] = "uncoded"
        return DSTATUS[key]
    }
    # An element of the list in a field: everything that src/ pushes to a field of that name.
    function pushed_status(fld, depth, want,    f, i, any, key, nw, w, FI, WH) {
        key = "[]" SUBSEP fld SUBSEP want
        if (key in DSTATUS) return DSTATUS[key]
        DSTATUS[key] = "coded"
        any = 0
        nw = split(lines_with(fld ".push("), WH, " ")
        for (w = 1; w <= nw; w++) {
            split(WH[w], FI, ":"); f = FI[1]; i = FI[2]
            if (!match(CODE[f, i], "\\." fld "\\.push\\(")) continue
            any = 1
            if (classify(substr(CODE[f, i], RSTART + RLENGTH), f, i, FSTART[f, i], depth, want) != "coded") return DSTATUS[key] = "uncoded"
        }
        if (!any) DSTATUS[key] = "uncoded"
        return DSTATUS[key]
    }
    # Where the text x stands in src/, as "file:line" words: read once, since a planted fault moves none of it.
    function lines_with(x,    f, i, out) {
        if (x in WITH) return WITH[x]
        out = ""
        for (f = 1; f <= NF_; f++) for (i = 1; i <= NLF[f]; i++) if (index(CODE[f, i], x)) out = out " " f ":" i
        return WITH[x] = out
    }
    # Every call of function fn, at argument position k, classified.
    function param_status(fn, k, depth, want,    f, i, pos, m, pre, st, n, any, key, was, nw, w, FI, WH) {
        if (fn ~ SINKS) return "coded"
        key = fn SUBSEP k SUBSEP want
        if (key in PSTATUS) return PSTATUS[key]
        PSTATUS[key] = "coded"          # a cycle through itself is not evidence against
        any = 0; was = ""
        nw = split(lines_with(fn "("), WH, " ")
        for (w = 1; w <= nw; w++) {
            split(WH[w], FI, ":"); f = FI[1]; i = FI[2]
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
                # A reporting function hands on the message it was given, names written back.
                if (FNOF[f, i] ~ SINKS) { was = both(was, "coded"); continue }
                st = classify(ARGS[k], f, i, FSTART[f, i], depth, want)
                was = both(was, st)
                if (was == "uncoded") return PSTATUS[key] = was
            }
        }
        PSTATUS[key] = any ? was : "uncoded"
        return PSTATUS[key]
    }
    # Every construction of union variant v, its payload classified.
    function variant_status(v, depth,    f, i, pos, m, pre, st, n, any, C, nw, w, FI, WH) {
        if (v in VSTATUS) return VSTATUS[v]
        VSTATUS[v] = "coded"
        any = 0
        nw = split(lines_with(v "("), WH, " ")
        for (w = 1; w <= nw; w++) {
            split(WH[w], FI, ":"); f = FI[1]; i = FI[2]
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
                st = classify(ARGS[1], f, i, FSTART[f, i], depth, "")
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
            FDEF[fname] = FNR; FDEFF[fname] = NF_
        }
        FSTART[NF_, FNR] = fs
        FNOF[NF_, FNR] = fname
    }
    # Every site, its message classified: prints each, or with quiet = 1 stops at the first that is not coded. Answers
    # how many are not.
    function sites(quiet,    f, i, C, fn, pos, k, callee, pre, idx, msg, st, nbad) {
        nbad = 0
        for (f = 1; f <= NF_; f++) for (i = 1; i <= NLF[f]; i++) {
            if (ISDEF[f, i]) continue
            if (nr > 0 && !(NAMEF[f] in REPORTED)) continue
            C = CODE[f, i]
            fn = FNOF[f, i]
            if (fn ~ SINKS) continue
            pos = 1
            while (match(substr(C, pos), SINKCALL)) {
                k = pos + RSTART - 1
                callee = substr(C, k, RLENGTH - 1)
                pos = k + RLENGTH
                pre = (k > 1) ? substr(C, k - 1, 1) : ""
                if (pre ~ /[A-Za-z0-9_]/) continue
                delete ARGS
                split_args(tail_from(f, i, pos))
                idx = 2
                if (callee == "Lexer_makeToken") {
                    if (ARGS[2] != "TokenType.Invalid") continue
                    idx = 3
                } else if (callee == "Lexer_makeTokenAt") {
                    if (ARGS[1] != "TokenType.Invalid") continue
                } else if (callee == "CodeGen_error" || callee == "CodeGen_error_as_is" || callee == "Parser_errorAt") {
                    idx = 3
                }
                msg = ARGS[idx]
                # The text of an Invalid token, and no other, is coded where the lexer makes it: those calls are sites.
                if (callee == "Parser_lexError" && msg == "p.current.lexeme") st = "coded"
                else st = classify(msg, f, i, FSTART[f, i], 0, "")
                if (st != "coded") { st = "uncoded"; nbad++; if (quiet) return nbad }
                if (quiet) continue
                gsub(/\n[ \t]*/, " ", msg)
                printf "%s\t%s:%d\t%s\t%s\n", st, NAMEF[f], i, callee, substr(msg, 1, 100)
            }
        }
        return nbad
    }
    function forget() { delete PSTATUS; delete RSTATUS; delete DSTATUS; delete VSTATUS }
    END {
        nr = split(reported, rl, "\n")
        for (k = 1; k <= nr; k++) if (rl[k] != "") REPORTED[rl[k]] = 1
        if (!builders) { sites(0); exit }
        # The builders read, and (builders = "plant") a fault in each.
        if (sites(1) > 0) { print "FAILED\ta site has no code before any fault"; exit }
        for (fn in READ) NAMES[fn] = 1
        for (fn in NAMES) {
            if (builders != "plant") { print fn; continue }
            f = FDEFF[fn]; planted = 0
            for (i = FDEF[fn] + 1; i <= NLF[f] && !(CODE[f, i] ~ /^end/); i++) {
                if (!match(CODE[f, i], /"(E_[A-Z0-9_]+|[A-Z][0-9][0-9][0-9](-[A-Z]+)?|internal): /)) continue
                was = CODE[f, i]; planted++
                CODE[f, i] = substr(was, 1, RSTART) substr(was, RSTART + RLENGTH)
                forget()
                print (sites(1) > 0 ? "red" : "GREEN") "\t" fn "\t" NAMEF[f] ":" i
                CODE[f, i] = was
            }
            if (planted) continue
            i = FDEF[fn] + 1; was = CODE[f, i]
            CODE[f, i] = "    return \"a text with no code\""
            forget()
            print (sites(1) > 0 ? "red" : "GREEN") "\t" fn "\t" NAMEF[f] ":" i
            CODE[f, i] = was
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

    # What a builder returns, by each way that src/ writes one. The comment says what each site must be.
    cat > "$tmp/built.blz" <<'EOF'
fn said(a: *Arena, n: string) -> string
    mut m: string = "E_ONE: ".concat(a, n)
    if n.length > 0 m = m.concat(a, "more") end
    return m
end

fn half(a: *Arena, n: string) -> string
    if n.length == 0 return "E_ONE: none" end
    return "none of it ".concat(a, n)
end

fn over(a: *Arena, n: string) -> string
    mut m: string = "E_ONE: first"
    if n.length > 0 m = "written over" end
    return m
end

fn perhaps(a: *Arena, n: string) -> string
    if n.length == 0 return "" end
    return said(a, n)
end

fn always(text: string) -> string
    if text.length > 0 return text end
    return "internal: no row"
end

fn in_two(a: *Arena, code: string, n: string) -> string
    return code.concat(a, ": expected ").concat(a, n)
end

fn in_two_bad(a: *Arena, code: string, n: string) -> string
    return code.concat(a, ": expected ").concat(a, n)
end

fn of_row(a: *Arena, row: Row) -> string
    return row.code.concat(a, ": ").concat(a, row.fix)
end

fn of_old_row(a: *Arena, row: OldRow) -> string
    return row.code.concat(a, ": ").concat(a, row.fix)
end

fn rows(a: *Arena, t: *Vec<Row>, o: *Vec<OldRow>)
    t.push(Row { code: "E_ROW", fix: "one" })
    o.push(OldRow { code: "E_ROW", fix: "one" })
    o.push(OldRow { code: "row", fix: "two" })
end

fn moved(a: *Arena, msg: string, more: string) -> string
    return msg.slice(a, 0, 7).concat(a, more)
end

fn moved_bad(a: *Arena, msg: string, more: string) -> string
    return msg.slice(a, 0, 7).concat(a, more)
end

fn led(a: *Arena, msg: string, more: string) -> string
    return more.concat(a, msg)
end

fn shown(a: *Arena, msg: string, n: string) -> string
    mut m: string = said(a, n)
    m = f"{m} and {msg}"
    return m
end

fn shown_bad(a: *Arena, msg: string) -> string
    return f"{msg} and more"
end

fn keep(b: *Buf, msg: string)
    b.msgs.push("E_KEPT: ".concat(b.arena, msg))
    b.olds.push(msg)
end

fn sites(p: *Parser, a: *Arena, b: *Buf, r: Row, o: OldRow)
    Parser_error(p, said(a, "x"))
    Parser_error(p, half(a, "x"))
    Parser_error(p, over(a, "x"))
    Parser_error(p, perhaps(a, "x"))
    const m: string = perhaps(a, "x")
    if m.length > 0 Parser_error(p, m) end
    const n: string = perhaps(a, "x")
    Parser_error(p, n)
    Parser_error(p, always(perhaps(a, "x")))
    Parser_error(p, in_two(a, "E_TWO", "x"))
    Parser_error(p, in_two_bad(a, "two", "x"))
    Parser_error(p, of_row(a, r))
    Parser_error(p, of_old_row(a, o))
    Parser_error(p, moved(a, b.msgs[0], "x"))
    Parser_error(p, moved_bad(a, b.olds[0], "x"))
    Parser_error(p, led(a, "E_LED: x", "in y: "))
    Parser_error(p, shown(a, "two", "x"))
    Parser_error(p, shown_bad(a, "two"))
    Parser_error(p, no_such_builder(a))
    Parser_error(p, p.current.lexeme)
    Parser_lexError(p, p.current.lexeme)
end
EOF
    got="$(scan "" "$tmp/built.blz" | awk -F'\t' '$1 == "uncoded" { print $4 }' | sed 's/(.*//' | tr '\n' ' ')"
    want="half over perhaps n in_two_bad of_old_row moved_bad led shown_bad no_such_builder p.current.lexeme "
    if [ "$got" != "$want" ]; then
        echo "self-test: FAILED — of the built messages these were refused: '$got' (want '$want')"
        exit 1
    fi

    # A fault in each builder that src/ has.
    faults="$(BUILDERS=plant lint_tree "$REPO")"
    nfault="$(printf '%s\n' "$faults" | grep -c '^red' || true)"
    nfn="$(printf '%s\n' "$faults" | awk -F'\t' '$1 == "red" { print $2 }' | sort -u | grep -c . || true)"
    nmissed="$(printf '%s\n' "$faults" | grep -vc '^red' || true)"
    if [ "$nfault" -eq 0 ] || [ "$nmissed" -ne 0 ]; then
        echo "self-test: FAILED — a fault in a builder of src/ that no site is refused for (GREEN), or none was planted:"
        printf '%s\n' "$faults" | grep -v '^red' | sed 's/^/    /'
        exit 1
    fi
    echo "self-test: uncoded literals, locals, parameters, variant payloads and builders' returns are reported, coded ones pass; one file of a tree gets the whole-tree verdicts; $nfault faults planted in the $nfn builders of src/, each refused ✓"
    exit 0
fi

if [ "${1:-}" = "--builders" ]; then BUILDERS=list lint_tree "$REPO" | sort; exit; fi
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
