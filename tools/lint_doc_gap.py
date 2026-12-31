#!/usr/bin/env python3
"""Nothing stands between a `@doc` and the declaration it is of.

The compiler gives a `@doc` to the declaration that follows it, whatever stands
between the two. A comment there reads like the next declaration's own, and the
next person puts a new one under it: the struct written between ASTAnnex and its
`@doc` took the text for itself, `graph query` answered an empty purpose for the
annex, and nothing said so. A comment on the declaration stands above its `@doc`.

A second `@doc` there is worse: the first one's text is lost.

The declaration's other attributes (`@derive(...)`, `@writes(...)`) are part of
it. What this does not see: a declaration put there with no comment and no blank
line of its own is the one the `@doc` is read as being of, and only a reader can
tell that it is not.

Usage: lint_doc_gap.py [repo] | --self-test
"""
import os
import re
import subprocess
import sys

OPEN = re.compile(r"^([ \t]*)@doc\(")


def gaps(text):
    """(line of the @doc, line of what follows it) where that is a blank, a comment or another @doc."""
    lines = text.split("\n")
    out, i = [], 0
    while i < len(lines):
        m = OPEN.match(lines[i])
        if not m:
            i += 1
            continue
        start = i
        # One line whole, or closed by a parenthesis under the `@`.
        if not lines[i].rstrip().endswith('")'):
            while i < len(lines) and lines[i].rstrip() != m[1] + ")":
                i += 1
        i += 1
        if i < len(lines) and (not lines[i].strip() or lines[i].lstrip().startswith(("//", "@doc("))):
            out.append((start + 1, i + 1))
    return out


def self_test():
    cases = [
        ("right above it", '@doc(\n    purpose: "p"\n)\nfn f()\nend\n', 0),
        ("one line, right above it", '// c\n@doc(purpose: "p")\nstruct S\nend\n', 0),
        ("another attribute between", '@doc(purpose: "p")\n@derive(Show)\nstruct S\nend\n', 0),
        ("a comment between", '@doc(\n    purpose: "p"\n)\n// c\nfn f()\nend\n', 1),
        ("a second @doc, which hides the first", '@doc(purpose: "p")\n@doc(purpose: "q")\nfn f()\nend\n', 1),
        ("a blank line between", '@doc(purpose: "p")\n\nfn f()\nend\n', 1),
        ("a new struct, with its comment", '@doc(\n    purpose: "(a)\\")"\n)\n// New.\nstruct N\nend\n\nstruct Old\nend\n', 1),
        ("in an indented body", 'implement P for T\n    @doc(\n        purpose: "p"\n    )\n    // c\n    fn m()\n    end\nend\n', 1),
    ]
    bad = [name for name, text, want in cases if len(gaps(text)) != want]
    for name in bad:
        print(f"✗ lint_doc_gap self-test: {name}")
    if not bad:
        print(f"✓ lint_doc_gap self-test: {len(cases)} placements judged")
    return 1 if bad else 0


def main():
    if sys.argv[1:] == ["--self-test"]:
        return self_test()
    repo = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
    files = subprocess.run(["git", "-C", repo, "ls-files", "*.blz"], capture_output=True, text=True, check=True).stdout.split("\n")
    docs = found = 0
    for name in filter(None, files):
        path = os.path.join(repo, name)
        if not os.path.exists(path):
            continue
        with open(path, encoding="utf-8", errors="replace") as f:
            text = f.read()
        docs += len(re.findall(r"^[ \t]*@doc\(", text, re.M))
        for at, what in gaps(text):
            if not found:
                print("✗ something stands between a @doc and its declaration (put a comment above the @doc):")
            found += 1
            print(f"    {name}:{what}: under the @doc of line {at}")
    if docs == 0:
        print("✗ no @doc was found in any .blz of the repository: this check read nothing")
        return 1
    if not found:
        print(f"✓ nothing stands between a @doc and its declaration ({docs} read)")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
