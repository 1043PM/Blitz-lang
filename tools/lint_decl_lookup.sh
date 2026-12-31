#!/usr/bin/env bash
#
# A TOP-LEVEL DECLARATION IS FOUND BY NAME THROUGH THE PROGRAM'S INDEX.
#
# WHAT IT CATCHES. A loop over the Program's children (`program.children`,
# `tree.children`, `tc.program.children`, …) that compares a declaration's name
# to the one it is looking for. Every pass asks "which declaration is called
# X?" hundreds of thousands of times per compile, and each such loop made the
# answer cost the size of the program: 37 of them, several duplicating each
# other across the typechecker, the lifetime checker, codegen and the verifier,
# were half of the self-compile's time. src/decl_index.blz indexes the
# declarations once, one map per predicate a lookup asks, and every lookup reads
# it — a new question is a new map there, beside the others, built by the same
# walk.
#
# WHAT IT ADMITS. A loop that visits every declaration for its own sake — a
# check run once per declaration, a list built of all of them — compares no
# name and is not reported. src/decl_index.blz is the one walk that builds the
# index, and *_test.blz files are tests.
#
# NON-VACUITY. `--self-test` feeds the scanner a loop it must report and one it
# must admit. Run against the tree before the index existed (`dd33d39e`'s src/),
# it reports 41 lookups in 22 files.
#
# Usage:
#   tools/lint_decl_lookup.sh [src-dir]
#   tools/lint_decl_lookup.sh --self-test
set -euo pipefail

scan() {
    python3 - "$@" <<'PY'
import re, sys, glob, os
loop = re.compile(r"for \w+ in 0 \.\. (?:\w+\.)*(?:program|tree)\.children\.length")
name_cmp = re.compile(r"\.lexeme\.eq\(|String\.eq\([^)]*\.lexeme")
hits = []
for path in sys.argv[1:]:
    files = sorted(glob.glob(os.path.join(path, "*.blz"))) if os.path.isdir(path) else [path]
    for f in files:
        base = os.path.basename(f)
        if base == "decl_index.blz" or base.endswith("_test.blz"): continue
        lines = open(f, encoding="utf-8").read().split("\n")
        fn = ""
        for i, l in enumerate(lines):
            m = re.match(r"(?:pub )?fn (\w+)", l)
            if m: fn = m.group(1)
            if not loop.search(l): continue
            # The loop's own body: the lines indented deeper than its header.
            ind = len(l) - len(l.lstrip())
            body = []
            for b in lines[i + 1:]:
                if b.strip() and len(b) - len(b.lstrip()) <= ind: break
                body.append(b)
            if any(name_cmp.search(b) for b in body):
                hits.append("%s:%d: %s finds a declaration by name with a loop over the program — read it from your pass's DeclIndex (DeclIndex_for(tc), CodeGen_decls(cg), DeclIndex_of(...)); a question no map answers is a new map in src/decl_index.blz (docs/ai/skills/01_ast_architecture.md §5)" % (f, i + 1, fn))
for h in hits: print(h)
sys.exit(1 if hits else 0)
PY
}

if [ "${1:-}" = "--self-test" ]; then
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/lint_decl_lookup.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    cat > "$tmp/bad.blz" <<'EOF'
fn find_it(tc: *TypeChecker, name: string) -> *ASTNode
    for i in 0 .. tc.program.children.length
        const c: *ASTNode = tc.program.children[i]
        if c.lexeme.eq(name) return c end
    end
    return null
end
EOF
    cat > "$tmp/ok.blz" <<'EOF'
fn check_all(tc: *TypeChecker)
    for i in 0 .. tc.program.children.length
        check_one(tc, tc.program.children[i])
    end
end
EOF
    if scan "$tmp/bad.blz" >/dev/null; then
        echo "✗ lint_decl_lookup self-test: a lookup by name over the program was not reported"; exit 1
    fi
    if ! scan "$tmp/ok.blz" >/dev/null; then
        echo "✗ lint_decl_lookup self-test: a walk that compares no name was reported"; exit 1
    fi
    echo "✅ lint_decl_lookup self-test: a lookup by name is reported, a plain walk is admitted"
    exit 0
fi

dir="${1:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/src}"
# EVIDENCE(ast-decl-lint): a loop over the program that compares a name fails
if out=$(scan "$dir"); then
    echo "✅ every top-level declaration found by name goes through DeclIndex"
else
    echo "$out"
    echo "✗ $(printf '%s\n' "$out" | wc -l) lookup(s) by name over the program — read them from DeclIndex (src/decl_index.blz)"
    exit 1
fi
