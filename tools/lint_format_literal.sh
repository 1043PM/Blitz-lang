#!/usr/bin/env bash
#
# AUTHOR TEXT IS NEVER A PRINTF FORMAT — the gate on every call that formats.
#
# THE DEFECT. A `test "100%s done"` printed `test 100` and a newline: the
# harness emitted `printf("test " "100%s done" " ... ")`, so the name was part of
# the FORMAT and its `%s` consumed an argument nobody passed (undefined
# behaviour; `%n` writes through one). A test's name, a `stops` text, a case
# label, an assert's operands, a contract's predicate, an f-string's literal
# part, a file's path: each is text an author wrote, and none of them is a
# format. It is an ARGUMENT — `printf("test %s ... ", <name>)` — or it is
# written by length.
#
# THE RULE, in three places the format can come from:
#   1. The runtime (lib/preamble*.h). Every call of a function that formats —
#      printf, fprintf, dprintf, snprintf, sprintf, and any function the runtime
#      itself declares with `__attribute__((format(printf, N, M)))` or any macro
#      that forwards `__VA_ARGS__` into one — has a STRING LITERAL as its format.
#      A format held in a variable (`const char* fmt = ...; snprintf(.., fmt, ..)`)
#      is a format somebody could one day build from text, so it is rejected too:
#      write the literal at the call.
#   2. The compiler's source (src/*.blz). A Blitz string literal that EMITS a
#      call of one of those functions carries the whole format — its opening
#      quote, its closing quote, and the `,` or `)` after it — in the one
#      literal that opens the call. A literal that ends inside the format, or
#      right after it with something else to follow, is a format spliced from
#      another string: `"printf(\"test \" "` followed by the test's name.
#   3. The C the compiler emits. Over every corpus file with a `test` block (the
#      harness is the one emitter of a formatting call), each such call's format
#      is exactly ONE string literal: two adjacent literals are how an emitter
#      embeds text into a format, and C reads the result as one.
#
# THE FUNCTIONS THAT FORMAT ARE FOUND, NOT LISTED. The five libc names are
# fixed; the runtime's own are read off its `format(printf, N, M)` attributes
# and its `__VA_ARGS__` forwarding macros — a formatting function added to
# lib/preamble*.h tomorrow is covered by what it declares.
#
# NON-VACUITY. `--self-test` feeds each scanner a violation it must report and
# a correct call it must admit. Run against the tree at the parent of the fix,
# part 2 names `src/codegen_testblock.blz` (both harness sites) and part 3 the
# emitted `printf("test " "100%s done" " ... ")`; part 1 names the two
# `const char* fmt` calls the same commit rewrote.
#
# Usage:
#   tools/lint_format_literal.sh [--bin <blitzc>]    (all three parts; exit 1 on a violation)
#   tools/lint_format_literal.sh --source            (parts 1 and 2: no compiler needed — `blz lint-preamble`)
#   tools/lint_format_literal.sh --emitted [--bin B] (part 3 — `blz check`, after the rebuild)
#   tools/lint_format_literal.sh --self-test
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2

command -v python3 > /dev/null || { echo "✗ lint_format_literal: python3 is required" >&2; exit 2; }

SCANNER="$(mktemp)"
trap 'rm -f "$SCANNER"; [ -z "${WORK:-}" ] || rm -rf "$WORK"' EXIT

cat > "$SCANNER" <<'PYEOF'
import re, sys

LIBC = {"printf": 0, "fprintf": 1, "dprintf": 1, "snprintf": 2, "sprintf": 1}

def strip_comments(s):
    """Drop // and /* */ comments; keep string and char literals as written."""
    out, i, n = [], 0, len(s)
    while i < n:
        c, two = s[i], s[i:i + 2]
        if c in "\"'":
            j = i + 1
            while j < n and s[j] != c:
                j += 2 if s[j] == "\\" else 1
            out.append(s[i:j + 1]); i = j + 1
        elif two == "//":
            while i < n and s[i] != "\n":
                i += 1
        elif two == "/*":
            j = s.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append("\n" * s.count("\n", i, j)); i = j
        else:
            out.append(c); i += 1
    return "".join(out)

TOKEN = re.compile(r'''\s+|"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|[A-Za-z_][A-Za-z0-9_]*|\d[\w.]*|\.\.\.|->|.''', re.S)

def tokens(s):
    return [m.group(0) for m in TOKEN.finditer(s) if not m.group(0).isspace()]

def token_lines(s):
    """The 1-based line of each token tokens(s) returns."""
    out, line, last = [], 1, 0
    for m in TOKEN.finditer(s):
        line += s.count("\n", last, m.start())     # incremental: a rescan from 0 is quadratic
        last = m.start()
        if not m.group(0).isspace():
            out.append(line)
    return out

def split_args(toks, i):
    """toks[i] is the token after '('. Returns (args, closed): args is a list of
    token lists split at top-level commas; closed says the matching ')' was seen."""
    args, cur, depth = [], [], 0
    while i < len(toks):
        t = toks[i]
        if t in "([{": depth += 1
        elif t in ")]}":
            if depth == 0:
                args.append(cur); return args, True
            depth -= 1
        if t == "," and depth == 0:
            args.append(cur); cur = []
        else:
            cur.append(t)
        i += 1
    args.append(cur)
    return args, False

def is_lit(t):
    return t.startswith('"')

def format_functions(texts):
    """name -> index of its format argument, read off the runtime's own text."""
    fns = dict(LIBC)
    for s in texts:
        # __attribute__((... format(printf, N, M))) <decl> name(
        for m in re.finditer(r'format\s*\(\s*printf\s*,\s*(\d+)\s*,\s*\d+\s*\)[^;{]*?\b([A-Za-z_]\w*)\s*\(', s):
            fns[m.group(2)] = int(m.group(1)) - 1
        # #define NAME(...) fmtfn(fixed..., __VA_ARGS__)
        for m in re.finditer(r'#\s*define\s+([A-Za-z_]\w*)\s*\(\s*\.\.\.\s*\)\s*([A-Za-z_]\w*)\s*\(([^\n]*)__VA_ARGS__', s):
            callee, fixed = m.group(2), m.group(3)
            if callee in fns:
                nfixed = len([a for a in fixed.split(",") if a.strip()])
                fns[m.group(1)] = max(fns[callee] - nfixed, 0)
    return fns

DECL_PREV = {"void", "int", "inline", "static", "extern", "const", "char", "long", "unsigned", "size_t", "ssize_t"}
STMT_PREV = {"else", "return", "do", "case"}

def scan_c(path, text, fns, single):
    """Violations of 'the format of a formatting call is a string literal'."""
    bad = []
    stripped = strip_comments(text)
    toks = tokens(stripped)
    lines = token_lines(stripped)
    for k, t in enumerate(toks):
        if t not in fns or k + 1 >= len(toks) or toks[k + 1] != "(":
            continue
        prev = toks[k - 1] if k else ";"
        if prev == "define":
            continue
        if (re.match(r"[A-Za-z_]", prev) and prev not in STMT_PREV) or prev == "*":
            continue                                   # a declaration or definition
        args, closed = split_args(toks, k + 2)
        idx = fns[t]
        if idx >= len(args) or not args[idx]:
            continue
        a = args[idx]
        if a == ["__VA_ARGS__"]:
            continue                                   # a forwarding macro: its callers are checked
        ok = all(is_lit(x) for x in a) and (len(a) == 1 or not single)
        if not ok:
            bad.append("%s:%d: %s(... %s ...)" % (path, lines[k], t, " ".join(a)[:60]))
    return bad

BLZ_STR = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
ESC = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", "\\": "\\", '"': '"', "'": "'"}

def decode(lit):
    out, i = [], 0
    while i < len(lit):
        if lit[i] == "\\" and i + 1 < len(lit):
            out.append(ESC.get(lit[i + 1], lit[i + 1])); i += 2
        else:
            out.append(lit[i]); i += 1
    return "".join(out)

def scan_blz(path, text, fns):
    """Violations: an emitted call of a formatting function whose format is not
    whole, closed and terminated inside the literal that opens the call."""
    bad = []
    names = "|".join(sorted(map(re.escape, fns), key=len, reverse=True))
    call = re.compile(r'(?<![A-Za-z0-9_])(' + names + r')\s*\(')
    for ln, line in enumerate(text.split("\n"), 1):
        # strip a // comment only when it is outside every literal
        i, n, cut = 0, len(line), len(line)
        while i < n:
            if line[i] == '"':
                j = i + 1
                while j < n and line[j] != '"':
                    j += 2 if line[j] == "\\" else 1
                i = j + 1
            elif line[i:i + 2] == "//":
                cut = i; break
            else:
                i += 1
        for m in BLZ_STR.finditer(line[:cut]):
            frag = decode(m.group(1))
            for c in call.finditer(frag):
                toks = tokens(frag)
                # the token index of this call's '(' — count tokens before it
                k = len(tokens(frag[:c.end() - 1]))
                args, closed = split_args(toks, k + 1)
                idx = fns[c.group(1)]
                prev_ok = False
                if idx < len(args):
                    a = args[idx]
                    # whole: a single literal, and the fragment goes on past it
                    # (a ',' or ')' follows) — i.e. this arg is not the last one
                    # left open at the end of the fragment.
                    last_open = (idx == len(args) - 1) and not closed
                    prev_ok = len(a) == 1 and is_lit(a[0]) and (not last_open or frag.rstrip().endswith(","))
                if not prev_ok:
                    bad.append("%s:%d: emits %s( whose format is not one whole literal in this string" % (path, ln, c.group(1)))
    return bad

def main():
    mode = sys.argv[1]
    files = sys.argv[2:]
    texts = {f: open(f, encoding="utf-8", errors="replace").read() for f in files} if mode in ("c", "emitted") else {}
    if mode == "self":
        c_bad = 'void f(void) { char* nm = "x"; printf(nm); fprintf(stderr, "a" "%s", nm); snprintf(b, n, "ok %d", 1); }'
        fns = format_functions([c_bad])
        got = scan_c("t.c", c_bad, fns, True)
        assert len(got) == 2, got
        assert not scan_c("t.c", 'void f(void){ printf("%s\\n", nm); fprintf(stderr, "x"); }', fns, True)
        attr = '__attribute__((format(printf, 1, 2))) static inline void stopf(const char* fmt, ...) { vdprintf(1, fmt, ap); }\n#define TR(...) fprintf(stderr, __VA_ARGS__)\nvoid g(void){ stopf(msg); TR(msg); stopf("%s", msg); TR("a\\n"); }'
        fns2 = format_functions([attr])
        assert fns2["stopf"] == 0 and fns2["TR"] == 0, fns2
        got = scan_c("a.c", attr, fns2, False)
        assert len(got) == 2, got
        b_bad = r'''CodeGen_emit2(cg, "    { printf(\"test \" ", name)'''
        b_ok = r'''CodeGen_emit2(cg, "    { printf(\"test %s\\n\", ", name)
CodeGen_emit_line(cg, "printf(\"ok\\n\");")'''
        assert len(scan_blz("b.blz", b_bad, fns)) == 1
        assert not scan_blz("b.blz", b_ok, fns)
        assert len(scan_blz("b.blz", r'''CodeGen_emit(cg, "fprintf(stderr, ")''', fns)) == 1
        assert not scan_blz("b.blz", '// printf("x" y) in prose\nconst a = 1', fns)
        print("self-test: a variable or spliced format is reported; a literal format is admitted ✓")
        return
    if mode == "c":          # single=False: hand-written runtime
        fns = format_functions(texts.values())
        bad = []
        for f, t in texts.items():
            bad += scan_c(f, t, fns, False)
    elif mode == "emitted":  # single=True: compiler output
        fns = dict(LIBC)
        bad = []
        for f, t in texts.items():
            bad += scan_c(f, t, fns, True)
    elif mode == "blz":
        rt = [open(p, encoding="utf-8").read() for p in sys.argv[2].split(":")]
        fns = format_functions(rt)
        bad = []
        for f in sys.argv[3:]:
            bad += scan_blz(f, open(f, encoding="utf-8").read(), fns)
    for b in bad:
        print(b)
    sys.exit(1 if bad else 0)

main()
PYEOF

if [ "${1:-}" = "--self-test" ]; then
    python3 "$SCANNER" self x
    exit $?
fi

BIN="build/blitzc"
PARTS="source emitted"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --bin) BIN="$2"; shift 2 ;;
        --source) PARTS="source"; shift ;;
        --emitted) PARTS="emitted"; shift ;;
        *) echo "usage: $0 [--bin <blitzc>] [--source | --emitted] | --self-test" >&2; exit 2 ;;
    esac
done
case "$BIN" in /*) ;; *) BIN="$REPO/$BIN" ;; esac
[[ " $PARTS " != *" emitted "* ]] || [ -x "$BIN" ] || { echo "✗ not executable: $BIN" >&2; exit 2; }

shopt -s nullglob
HEADERS=(lib/preamble*.h)
[ "${#HEADERS[@]}" -gt 0 ] || { echo "✗ lint_format_literal: no lib/preamble*.h — the runtime is gone, not merely moved." >&2; exit 1; }
FAILED=0

if [[ " $PARTS " == *" source "* ]]; then
# 1. The runtime.
if ! OUT="$(python3 "$SCANNER" c "${HEADERS[@]}")"; then
    echo "✗ a runtime call formats with something other than a string literal:"
    sed 's/^/    /' <<< "$OUT"
    echo "    Write the format at the call as a literal and pass every value as an argument."
    FAILED=1
fi

# 2. The compiler's source: every emitted formatting call carries its whole format.
RT="$(IFS=:; echo "${HEADERS[*]}")"
if ! OUT="$(python3 "$SCANNER" blz "$RT" src/*.blz)"; then
    echo "✗ the compiler emits a formatting call whose format is spliced from another string:"
    sed 's/^/    /' <<< "$OUT"
    echo "    Emit \`printf(\"test %s ... \", <text>)\`: the format whole in one literal, the text as an argument."
    FAILED=1
fi

fi

if [[ " $PARTS " == *" emitted "* ]]; then
# 3. The emitted C: one literal per format, over every file that gets a harness.
WORK="$(mktemp -d)"
# The C of the one pass that compiles the corpus (tools/corpus_emit.sh).
PASS="$(tools/corpus_emit.sh --for "$BIN")" || exit 2
[ "$PASS" = "${BLITZ_CORPUS_EMIT:-}" ] || OWN_PASS="$PASS"
trap 'rm -f "$SCANNER"; rm -rf "$WORK" ${OWN_PASS:+"$OWN_PASS"}' EXIT
while IFS=$'\t' read -r key rc f; do
    [ "$rc" = 0 ] && [ -s "$PASS/u/$key.c" ] && grep -q '^test "' "$f" 2> /dev/null || continue
    # The emitted file includes the runtime (`#include <preamble.h>`), it does
    # not paste it: what is scanned here is the compiler's own output.
    printf '%s\t%s\n' "$key" "$f" >> "$WORK/harnessed"
done < "$PASS/index.tsv"
one() {
    local key="$1" f="$2"
    python3 "$SCANNER" emitted "$PASS/u/$key.c" > "$WORK/$key.found" 2>&1 \
        || sed "s#^$PASS/u/$key\.c#$f (its emitted C)#" "$WORK/$key.found" > "$WORK/$key.bad"
}
export -f one; export WORK PASS SCANNER
[ ! -s "$WORK/harnessed" ] || tr '\t' '\n' < "$WORK/harnessed" | tr '\n' '\0' \
    | xargs -0 -r -n 2 -P "$(. "$REPO/tools/fanout.sh"; blz_fanout_jobs)" bash -c 'one "$1" "$2"' _
compiled="$(find "$WORK" -name '*.found' | wc -l)"
if [ "$compiled" -eq 0 ]; then
    echo "✗ no harness-bearing input compiled — the emitted-C scan checked nothing (is $BIN a working compiler?)"
    FAILED=1
elif [ -n "$(find "$WORK" -name '*.bad' -print -quit)" ]; then
    echo "✗ the compiler emitted a formatting call whose format is not exactly one string literal:"
    find "$WORK" -name '*.bad' -exec cat {} + | sort -u > "$WORK/all.bad"
    head -n 20 "$WORK/all.bad" | sed 's/^/    /'
    FAILED=1
fi

fi

[ "$FAILED" -eq 0 ] || exit 1
detail=""
[ -z "${compiled:-}" ] || detail=", the emitted C of $compiled harness-bearing inputs"
echo "✓ no formatting call takes author text as its format (checked: $PARTS$detail)"
