#!/usr/bin/env bash
#
# EVERY `pub fn` IN src/ CARRIES AN @doc.
#
# WHY. docs/ai/AGENT_WORKFLOW.md §2.1 asks every public function of the
# compiler to say what it is for in an @doc annotation, which the typechecker
# parses and checks (E_DOC_DANGLING_REF) and `blitz doc` / `graph query`
# project. Kept in prose only, the rule held on every public function that
# existed when this lint was written, and would have stopped holding on the
# first one written by an agent that never read §2.1 — nothing failed.
#
# WHAT IS PUBLIC, AND WHAT IS ITS @doc, IS THE PARSER'S ANSWER. Each file that
# holds the word `pub` (a file without the token declares nothing public) is
# read by `blitzc graph dump`: a declaration of kind `fn` with `is_pub` is a
# public function, whatever the spacing or line breaks between `pub`, `generic`
# and `fn`, and its span starts at the annotations the parser attached to it.
# The function has an @doc when a line of that span opens with `@doc(`: a
# string never spans a line, and a body cannot hold an annotation, so such a
# line can only be one of the function's own annotations. A file the parser
# refuses — an annotation block that never closes among them — is reported,
# never passed. std/ is out of scope: it is documented for its users
# (docs/ai/STDLIB.md, the surface lint), not by this rule.
#
# NON-VACUITY. `--self-test` reports a bare `pub fn`, one whose only annotation
# is `@path`, one whose @doc belongs to the function above it, `pub` and `fn`
# on two lines, an indented `pub fn`, `pub  fn` and `pub<TAB>fn`, and a file
# whose @doc block never closes; and passes a one-line @doc, a block whose
# prose holds parentheses, and an @doc stacked over `@path` on a generic.
#
# Usage:
#   tools/lint_pub_doc.sh [file.blz ...]     (default: src/*.blz)
#   tools/lint_pub_doc.sh --self-test
#   BLITZC=<compiler> overrides build/blitzc.
#
# WITH NO COMPILER. The parser is the compiler's, so a tree with no
# build/blitzc (a fresh worktree, a docs-only edit) cannot run this
# lint. It then ends with the status that says so (tools/unchecked.sh), and
# `blz lint-docs` goes on with the others and ends with it; `blz check` builds the compiler first and sets
# BLITZ_LINT_NEEDS_COMPILER=1, under which a missing compiler is a failure.

set -u
SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$SCRIPT_DIR"
BLITZC=${BLITZC:-$SCRIPT_DIR/build/blitzc}
if [ ! -x "$BLITZC" ]; then
    if [ "${BLITZ_LINT_NEEDS_COMPILER:-}" = 1 ]; then
        echo "✗ lint_pub_doc: no compiler at $BLITZC to read the declarations with" >&2
        exit 1
    fi
    . "$SCRIPT_DIR/tools/unchecked.sh"
    blz_not_here "that every pub fn of src/ has a @doc" "a compiler at $BLITZC (./blitz.sh rebuild)"
fi

scan() {
    # The width the fan-out helper gives for the memory left (#708); one parser
    # at a time where it cannot say. A worker is one parser, 203 MB on the
    # compiler's own closure, and says so: asked with no figure, the helper
    # measures a build of the whole compiler first, longer than this lint.
    local jobs
    jobs=$("$SCRIPT_DIR/tools/fanout.sh" jobs 300 2>/dev/null) || jobs=1
    BLITZC="$BLITZC" BLITZ_HOME="$SCRIPT_DIR" PUB_DOC_JOBS="$jobs" python3 - "$@" <<'PY'
import json, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

blitzc = os.environ["BLITZC"]
if not os.access(blitzc, os.X_OK):
    sys.exit(f"✗ lint_pub_doc: no compiler at {blitzc} to read the declarations with (./blitz.sh rebuild)")
DOC = re.compile(r"^\s*@doc\s*\(")
PUB = re.compile(r"\bpub\b")

def one(path):
    text = open(path, encoding="utf-8", errors="replace").read()
    if not PUB.search(text):
        return []
    r = subprocess.run([blitzc, "graph", "dump", path], capture_output=True, text=True)
    try:
        d = json.loads(r.stdout)
    except ValueError:
        d = {"success": False, "errors": [{"message": (r.stdout + r.stderr).strip()[:300] or f"exit {r.returncode}"}]}
    if not d.get("success"):
        why = "; ".join(e.get("message", "")[:200] for e in d.get("errors", [])) or "no reason given"
        return [f"{path}:1: the parser refuses this file, so its pub fn cannot be read: {why}"]
    lines = text.split("\n")
    out = []
    for x in d.get("decls", []):
        if x.get("kind") != "fn" or not x.get("is_pub"):
            continue
        span = lines[x["line"] - 1:x["end_line"]]
        if not any(DOC.match(l) for l in span):
            out.append(f"{path}:{x['line']}: pub fn {x['name']} has no @doc — say what it is for (docs/ai/AGENT_WORKFLOW.md §2.1)")
    return out

with ThreadPoolExecutor(max_workers=max(1, int(os.environ.get("PUB_DOC_JOBS") or 1))) as ex:
    said = [l for got in ex.map(one, sys.argv[1:]) for l in got]
for l in said:
    print(l)
sys.exit(1 if said else 0)
PY
}

if [ "${1:-}" = "--self-test" ]; then
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    cat > "$tmp/bad.blz" <<'EOF'
pub fn Bare_one() -> i64
    return 1
end

@path(dir)
pub fn Path_only(dir: string) -> i64
    return 2
end

@doc(purpose: "Belongs to Above.")
fn Above() -> i64
    return 3
end
pub fn Below() -> i64
    return 4
end

pub
fn Split() -> i64
    return 5
end

    pub fn Indented() -> i64
    return 6
end

pub  fn Two_spaces() -> i64
    return 7
end
EOF
    printf 'pub\tfn Tabbed() -> i64\n    return 8\nend\n' >> "$tmp/bad.blz"
    cat > "$tmp/unclosed.blz" <<'EOF'
@doc(
    purpose: "Never closed."
pub fn After_unclosed() -> i64
    return 1
end
EOF
    cat > "$tmp/good.blz" <<'EOF'
@doc(purpose: "One line.")
pub fn One_line() -> i64
    return 1
end

@doc(
    purpose: "A block whose prose holds (parentheses) and ends a line with (them)"
    why: "The block closes only on a lone paren."
)
// A comment between the annotation and the declaration.

pub fn Block(x: i64) -> i64
    return x
end

@doc(
    purpose: "Stacked over another annotation."
)
@path(dir)
pub generic fn Stacked<T>(x: T, dir: string) -> T
    return x
end

fn Private_needs_none() -> i64
    return 3
end
EOF
    fail=0
    out=$(scan "$tmp/bad.blz" "$tmp/unclosed.blz" 2>&1)
    for want in "bad.blz:1: pub fn Bare_one" "bad.blz:5: pub fn Path_only" "bad.blz:14: pub fn Below" \
                "pub fn Split has no" "pub fn Indented has no" "pub fn Two_spaces has no" "pub fn Tabbed has no" \
                "unclosed.blz:1: the parser refuses this file"; do
        grep -qF "$want" <<< "$out" || { echo "✗ lint_pub_doc self-test: did not report '$want'"; fail=1; }
    done
    scan "$tmp/good.blz" > "$tmp/good.out" 2>&1 || { echo "✗ lint_pub_doc self-test: a documented file was reported:"; cat "$tmp/good.out"; fail=1; }
    [ $fail -eq 0 ] && echo "✓ lint_pub_doc self-test: 7 undocumented forms and an unclosed block reported, 3 documented forms passed"
    exit $fail
fi

if [ $# -eq 0 ]; then set -- "$SCRIPT_DIR"/src/*.blz; fi
if scan "$@"; then
    echo "✓ src/: every pub fn carries an @doc (read off the parser)"
else
    echo "✗ src/: a pub fn without @doc — see above"
    exit 1
fi
