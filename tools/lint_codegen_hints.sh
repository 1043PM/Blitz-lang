#!/usr/bin/env bash
#
# EVERY CODEGEN ERROR HINT PASSES BARE TEXT, NEVER A `hint:` LABEL.
#
# WHY. `CodeGen_tell` (src/codegen.blz) prepends `"  hint: "` in prose output
# and keeps the bare sentence in `--json`'s `fix.explanation`, matching
# `TypeChecker_error_with_fix`. When callers pre-labelled their hints, `--json`
# carried `"explanation":"  hint: ..."` and `rejects` printed `hint:   hint: ...`
# (#1482). `CodeGen_tell` also guards this at run time with
# `require CodeGen_hint_unlabelled(hint)`, catching dynamically assembled hints;
# this lint catches pre-labelled literals statically before a compiler runs.
#
# WHAT. Every call to `CodeGen_error(...)`, `CodeGen_error_as_is(...)` (4th arg)
# or `CodeGen_tell(...)` (3rd arg) in src/*.blz (excluding their own definitions
# and `test ... stops` blocks) has its `hint` argument followed through:
#   - a string literal or f-string (`f"..."`), possibly parenthesized;
#   - a `.concat(...)` chain (`expr.concat(...)`) or `String.concat(a, lit, ...)`;
#   - a local variable assigned in the same function (`const h = ...`,
#     `mut h = ...`, `h = ...`) or a module-level `const`, checking every
#     resolved binding.
# Fails when any resolved literal starts with optional whitespace and `hint:`
# (case-insensitive).
#
# LIMITS. Left to `CodeGen_tell`'s runtime `require CodeGen_hint_unlabelled(hint)`:
# `if ... then ... else` expressions, one-line `if cond x = "..." end`
# assignments, multi-line continuation assignments, and helper function returns.
#
# Usage: tools/lint_codegen_hints.sh [--self-test] [file.blz ...]
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"

run_lint() {
    python3 - "$@" <<'PY'
import re
import sys

LABEL_RE = re.compile(r"^[ \t]*[Hh][Ii][Nn][Tt]:")
CALL_RE = re.compile(r"\b(CodeGen_error(?:_as_is)?|CodeGen_tell)\s*\(")
FN_DEF_RE = re.compile(r"^\s*(?:pub\s+)?fn\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(")
TEST_DEF_RE = re.compile(r'^\s*test\s+"[^"]*"\s+stops\b')
TOP_CONST_RE = re.compile(
    r"^(?:pub\s+)?const\s+([A-Za-z_][A-Za-z0-9_]*)(?:\s*:\s*[^=]+)?\s*=\s*(.+)$"
)
LOCAL_ASSIGN_RE = re.compile(
    r"^\s*(?:(?:const|mut)\s+)?([A-Za-z_][A-Za-z0-9_]*)(?:\s*:\s*[^=]+)?\s*=\s*(.+)$"
)
STRING_RE = re.compile(r'^f?("(?:\\.|[^"\\])*")')
IDENT_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)$")


def strip_comment(line: str) -> str:
    ins = False
    i = 0
    n = len(line)
    while i < n:
        c = line[i]
        if ins:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                ins = False
        else:
            if c == '"':
                ins = True
            elif c == "/" and i + 1 < n and line[i + 1] == "/":
                return line[:i]
        i += 1
    return line


def split_args(text: str, start: int):
    args = []
    cur = []
    depth = 0
    ins = False
    i = start
    n = len(text)
    while i < n:
        c = text[i]
        if ins:
            cur.append(c)
            if c == "\\" and i + 1 < n:
                cur.append(text[i + 1])
                i += 2
                continue
            if c == '"':
                ins = False
        else:
            if c == '"':
                ins = True
                cur.append(c)
            elif c in "([{":
                depth += 1
                cur.append(c)
            elif c in ")]}":
                if depth == 0:
                    args.append("".join(cur).strip())
                    return args
                depth -= 1
                cur.append(c)
            elif c == "," and depth == 0:
                args.append("".join(cur).strip())
                cur = []
            else:
                cur.append(c)
        i += 1
    args.append("".join(cur).strip())
    return args


def unquote(lit: str) -> str:
    # Minimal decode sufficient for leading whitespace + "hint:" check.
    body = lit[1:-1]
    out = []
    i = 0
    while i < len(body):
        c = body[i]
        if c == "\\" and i + 1 < len(body):
            nxt = body[i + 1]
            if nxt == "t":
                out.append("\t")
            elif nxt == "n":
                out.append("\n")
            elif nxt == "r":
                out.append("\r")
            elif nxt in ('"', "\\"):
                out.append(nxt)
            else:
                out.append(c)
                out.append(nxt)
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def unwrap_parens(expr: str) -> str:
    expr = expr.strip()
    while expr.startswith("(") and expr.endswith(")"):
        depth = 0
        ins = False
        wraps = True
        i = 0
        while i < len(expr):
            c = expr[i]
            if ins:
                if c == "\\":
                    i += 2
                    continue
                if c == '"':
                    ins = False
            else:
                if c == '"':
                    ins = True
                elif c == "(":
                    depth += 1
                elif c == ")":
                    depth -= 1
                    if depth == 0 and i < len(expr) - 1:
                        wraps = False
                        break
            i += 1
        if not wraps or depth != 0:
            break
        expr = expr[1:-1].strip()
    return expr


def concat_receiver(expr: str):
    # Return the leftmost receiver of `lhs.concat(...)` at paren depth 0.
    depth = 0
    ins = False
    i = 0
    n = len(expr)
    while i < n:
        c = expr[i]
        if ins:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                ins = False
        else:
            if c == '"':
                ins = True
            elif c in "([{":
                depth += 1
            elif c in ")]}":
                depth -= 1
            elif depth == 0 and expr.startswith(".concat(", i):
                return expr[:i]
        i += 1
    return None


def leading_literals(expr: str, env: dict, mod_env: dict, seen: set):
    expr = unwrap_parens(expr)
    if not expr:
        return []
    m = STRING_RE.match(expr)
    if m:
        return [unquote(m.group(1))]
    if expr.startswith("String.concat("):
        inner = split_args(expr, len("String.concat("))
        if len(inner) >= 2:
            return leading_literals(inner[1], env, mod_env, seen)
        return []
    recv = concat_receiver(expr)
    if recv is not None:
        return leading_literals(recv, env, mod_env, seen)
    m = IDENT_RE.match(expr)
    if m:
        name = m.group(1)
        if name in seen:
            return []
        rhss = env.get(name) if name in env else mod_env.get(name)
        if not rhss:
            return []
        seen = seen | {name}
        found = []
        for rhs in rhss:
            found.extend(leading_literals(rhs, env, mod_env, seen))
        return found
    return []


def scan_file(path: str):
    with open(path, "r", encoding="utf-8") as fh:
        raw_lines = fh.readlines()
    lines = [strip_comment(l.rstrip("\n")) for l in raw_lines]
    bad = []
    total = 0

    full = "\n".join(lines)
    offsets = [0]
    for l in lines:
        offsets.append(offsets[-1] + len(l) + 1)

    mod_env = {}
    fn_envs = {}
    cur_fn = ""
    in_stops_test = False
    fn_of_line = []
    stops_of_line = []
    for l in lines:
        if TEST_DEF_RE.match(l):
            in_stops_test = True
            cur_fn = ""
        elif in_stops_test and l.strip() == "end":
            stops_of_line.append(True)
            fn_of_line.append("")
            in_stops_test = False
            continue
        stops_of_line.append(in_stops_test)
        if in_stops_test:
            fn_of_line.append("")
            continue
        m = FN_DEF_RE.match(l)
        if m:
            cur_fn = m.group(1)
            fn_envs.setdefault(cur_fn, {})
            fn_of_line.append(cur_fn)
            continue
        if l.strip() == "end" and l.startswith("end"):
            cur_fn = ""
            fn_of_line.append("")
            continue
        fn_of_line.append(cur_fn)
        if cur_fn:
            am = LOCAL_ASSIGN_RE.match(l)
            if am:
                var, rhs = am.group(1), am.group(2).strip()
                if rhs not in ("", "{"):
                    fn_envs[cur_fn].setdefault(var, []).append(rhs)
        else:
            cm = TOP_CONST_RE.match(l)
            if cm:
                var, rhs = cm.group(1), cm.group(2).strip()
                if rhs not in ("", "{"):
                    mod_env.setdefault(var, []).append(rhs)

    line_idx = 0
    for cm in CALL_RE.finditer(full):
        pos = cm.start()
        while line_idx + 1 < len(lines) and offsets[line_idx + 1] <= pos:
            line_idx += 1
        if stops_of_line[line_idx]:
            continue
        enclosing = fn_of_line[line_idx]
        if enclosing in ("CodeGen_error", "CodeGen_error_as_is", "CodeGen_tell"):
            continue
        if re.search(r"\bfn\s+$", full[max(0, pos - 16):pos]):
            continue
        callee = cm.group(1)
        hint_idx = 2 if callee == "CodeGen_tell" else 3
        args = split_args(full, cm.end())
        if len(args) <= hint_idx:
            continue
        total += 1
        hint_expr = args[hint_idx]
        fenv = fn_envs.get(enclosing, {})
        for lit in leading_literals(hint_expr, fenv, mod_env, set()):
            if LABEL_RE.match(lit):
                bad.append((path, line_idx + 1, callee, hint_expr))
                break
    return total, bad


files = sys.argv[1:]
total_all = 0
bad_all = []
for f in files:
    t, b = scan_file(f)
    total_all += t
    bad_all.extend(b)

if total_all == 0:
    print("✗ codegen-hint lint: found no CodeGen_error/CodeGen_tell call sites — did the function get renamed?", file=sys.stderr)
    sys.exit(1)

if bad_all:
    print(f"✗ {len(bad_all)} of {total_all} CodeGen_error/CodeGen_tell sites pass a pre-labelled hint:", file=sys.stderr)
    for path, ln, callee, expr in bad_all:
        print(f"    {path}:{ln}  {callee}(…, {expr})", file=sys.stderr)
    print("  Pass the bare sentence; CodeGen_tell adds \"  hint: \" in prose and keeps --json bare.", file=sys.stderr)
    sys.exit(1)

print(f"✓ all {total_all} CodeGen_error/CodeGen_tell hint sites pass bare text")
PY
}

if [ "${1:-}" = "--self-test" ]; then
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/blitz_lint_cg_hints.XXXXXX")"
    trap 'rm -rf "$tmp"' EXIT
    cat > "$tmp/probe.blz" <<'EOF'
const MOD_BAD: string = "  hint: from module const"
fn demo(cg: *CodeGen, x: string)
    CodeGen_error(cg, 1, "E_OK: ok", "bare sentence")
    CodeGen_error(cg, 2, "E_BAD: bad", "  hint: pre-labelled")
    CodeGen_error_as_is(cg, 3, "E_BAD2: bad", "hint: no leading spaces")
    const good: string = "rename it"
    CodeGen_error(cg, 4, "E_OK2: ok", good)
    const bad: string = "  hint: via local"
    CodeGen_error(cg, 5, "E_BAD3: bad", bad)
    mut reb: string = "fine initially"
    reb = "\tHint: later pre-labelled"
    CodeGen_error(cg, 6, "E_BAD4: bad", reb)
    CodeGen_error(cg, 7, "E_OK3: ok", "see hint: mid-sentence")
    CodeGen_error(cg, 8, "E_BAD5: bad", f"  hint: {x}")
    CodeGen_error(cg, 9, "E_BAD6: bad", ("  hint: parenthesized"))
    CodeGen_error(cg, 10, "E_BAD7: bad", bad.concat(cg.arena, " tail"))
    CodeGen_error(cg, 11, "E_BAD8: bad", MOD_BAD)
    CodeGen_tell(cg, locus, "  hint: direct tell")
    CodeGen_error(cg, 12, "E_BAD9: bad", String.concat(cg.arena, "  hint: static call", x))
    mut first: string = "  hint: labelled first"
    first = "bare since"
    CodeGen_error(cg, 13, "E_BAD10: bad", first)
end
test "allowed stops test" stops "precondition"
    CodeGen_tell(cg, locus, "  hint: expected stop")
end
EOF
    out="$(run_lint "$tmp/probe.blz" 2>&1)" && {
        echo "self-test: FAILED — pre-labelled hints passed:" >&2
        printf '%s\n' "$out" >&2
        exit 1
    }
    got="$(grep -oE 'probe\.blz:[0-9]+' <<< "$out" | sed 's/.*://' | tr '\n' ' ')"
    if [ "$got" != "4 5 9 12 14 15 16 17 18 19 22 " ]; then
        echo "self-test: FAILED — reported lines '$got' (want '4 5 9 12 14 15 16 17 18 19 22 ')" >&2
        printf '%s\n' "$out" >&2
        exit 1
    fi
    echo "self-test: bare hints and stops tests pass; direct, local, reassigned (either order), f-string, parenthesized, .concat, String.concat, module const, and CodeGen_tell pre-labelled hints fail ✓"
    exit 0
fi

if [ "$#" -gt 0 ]; then
    run_lint "$@"
else
    run_lint "$REPO"/src/*.blz
fi
