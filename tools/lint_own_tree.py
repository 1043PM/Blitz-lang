#!/usr/bin/env python3
"""tools/lint_own_tree.py [--self-test] — a script that starts the compiler says which tree's library it reads.

THE RULE. The compiler reads std/ and lib/ from $BLITZ_HOME, from any working directory (Parser_std_dir). A script of
this repository judges this tree, so it sets the variable itself, as blitz.sh does: with one left by the caller, whose
shell belongs to another checkout, `tools/doc_snippets.sh` refused right snippets of this one, and would pass wrong ones.

WHAT IS ASKED. Every tracked .sh and .py file with a line that names the compiler (`blitzc`, `blzc.sh`,
a variable called BLITZC or BLZC) gives the variable a value of its own:
  - a shell script has a statement `export BLITZ_HOME=<value>` or `BLITZ_HOME=<value>; export BLITZ_HOME`, or takes it out
    with `unset BLITZ_HOME`. The variable before one command doesn't count: the next command has none. `export BLITZ_HOME`
    alone gives none.
  - a Python script has `BLITZ_HOME=<value>` in a call, "BLITZ_HOME": <value> in a dict, `env["BLITZ_HOME"] = <value>`, or
    takes it out with `.pop("BLITZ_HOME", …)`. `setdefault` keeps the caller's, and a docstring says nothing.
And no value of the script is made of the caller's: `"$BLITZ_HOME"`, `${BLITZ_HOME:-…}`, `${BLITZ_HOME:=…}`,
`os.environ.get("BLITZ_HOME", …)`.
A script to which this doesn't apply says why in a comment, `own tree: <reason>`.

WHAT IT DOES NOT SEE. Whether the value is this tree; whether the statement runs, and before the compiler does (a
function that nobody calls, a branch, a subshell that ends before); a second start in the same script with another
environment; a value that took the caller's through a variable of another name; and a script that starts the compiler
under another name.
"""
import ast
import os
import re
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STARTS = re.compile(r"\bblitzc\b|blzc\.sh|\bBLITZC\b|\$\{?BLZC\b")
NAME = "BLITZ_HOME"
# A value given in shell, up to the end of its statement; the names that a statement exports or takes out.
GIVES = re.compile(r"(?<![\w$\{])BLITZ_HOME=([^;]*)")
EXPORTS = re.compile(r"(?:^|[;&|({]|\bthen\b|\bdo\b|\belse\b)\s*export\s+(?:[^;]*\s)?BLITZ_HOME(=)?")
UNSETS = re.compile(r"(?:^|[;&|({]|\bthen\b|\bdo\b|\belse\b)\s*unset\s+(?:[^;]*\s)?BLITZ_HOME\b")
ALONE = re.compile(r"(^|;)\s*BLITZ_HOME=(.*;\s*export\b|(\"[^\"]*\"|\S*)\s*$)")
DEFAULTS = re.compile(r"\$\{BLITZ_HOME:?[-=]")
KEPT = "it keeps the BLITZ_HOME of its caller"
EXEMPT = re.compile(r"#.*\bown tree: \S+ \S+")


def shell_fault(code):
    """What is wrong with the lines @code of a shell script, or ""."""
    given = exported = False
    for line in code:
        values = GIVES.findall(line)
        if DEFAULTS.search(line) or any(re.search(r"\$\{?BLITZ_HOME\b", v) for v in values):
            return KEPT
        # The value stands in a statement of its own, not before a command.
        export = EXPORTS.search(line)
        given = given or bool(export and export.group(1)) or bool(ALONE.search(line))
        exported = exported or bool(export)
        if UNSETS.search(line):
            given = exported = True
    return "" if given and exported else "no statement of it gives BLITZ_HOME a value"


def is_name(node):
    return isinstance(node, ast.Constant) and node.value == NAME


def python_fault(text):
    """What is wrong with the Python script @text, or ""."""
    values, taken = [], False
    for node in ast.walk(ast.parse(text)):
        if isinstance(node, ast.keyword) and node.arg == NAME:
            values.append(node.value)
        elif isinstance(node, ast.Dict):
            values += [v for k, v in zip(node.keys, node.values) if is_name(k)]
        elif isinstance(node, ast.Assign) and any(isinstance(t, ast.Subscript) and is_name(t.slice) for t in node.targets):
            values.append(node.value)
        elif isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) and node.func.attr == "pop" and node.args and is_name(node.args[0]):
            taken = True
    if any(is_name(n) for v in values for n in ast.walk(v)):
        return KEPT
    return "" if values or taken else "no line of it gives BLITZ_HOME a value"


def fault(name, text):
    """What is wrong with the script @name, or ""."""
    lines = text.split("\n")
    code = [l for l in lines if not l.lstrip().startswith("#")]
    if not any(STARTS.search(l) for l in code) or any(EXEMPT.search(l) for l in lines):
        return ""
    return python_fault(text) if name.endswith(".py") else shell_fault(code)


def self_test():
    rows = [
        ("a.sh", 'BLITZC="$1"\n"$BLITZC" run a.blz\n', True),
        ("a.sh", 'BLITZ_HOME="$REPO" build/blitzc run a.blz\nbuild/blitzc run b.blz\n', True),
        ("a.sh", 'export BLITZ_HOME="${BLITZ_HOME:-$REPO}"\ntools/blzc.sh "$BIN"\n', True),
        ("a.sh", '# export BLITZ_HOME="$REPO"\nbuild/blitzc run a.blz\n', True),
        ("a.sh", '# own tree:\nbuild/blitzc run a.blz\n', True),
        ("a.sh", 'export BLITZ_HOME\n"$BLITZC" run a.blz\n', True),
        ("a.sh", 'export BLITZ_HOME="$BLITZ_HOME"\nbuild/blitzc run a.blz\n', True),
        ("a.sh", ': "${BLITZ_HOME:=$REPO}"; export BLITZ_HOME\nblitzc run a.blz\n', True),
        ("a.sh", 'BLITZ_HOME="$REPO"\nbuild/blitzc run a.blz\n', True),
        ("a.sh", 'build/blitzc run a.blz\n', True),
        ("a.sh", 'export BLITZ_HOME="$REPO" BLITZ_UNITS=0\nbuild/blitzc run a.blz\n', False),
        ("a.sh", 'export BLITZ_HOME="$REPO"\nbuild/blitzc run a.blz\n', False),
        ("a.sh", 'BLITZ_HOME="$REPO"\nexport BLITZ_HOME\nbuild/blitzc run a.blz\n', False),
        ("a.sh", 'BLITZ_HOME="$(cd "$(dirname "$0")" && pwd)"; export BLITZ_HOME\nbuild/blitzc run a.blz\n', False),
        ("a.sh", 'unset BLITZ_HOME\n"$BLITZC" run a.blz\n', False),
        ("a.sh", '# own tree: it only copies the binary\ncp build/blitzc x\n', False),
        ("a.sh", '# build/blitzc\necho hi\n', False),
        ("a.py", 'run(["build/blitzc", "a.blz"])\n', True),
        ("a.py", '"""BLITZ_HOME is the caller\'s."""\nrun(["build/blitzc", "a.blz"])\n', True),
        ("a.py", 'os.environ.setdefault("BLITZ_HOME", REPO)\nrun(["build/blitzc", "a.blz"])\n', True),
        ("a.py", 'e["BLITZ_HOME"] = os.environ.get("BLITZ_HOME", REPO)\nrun(["build/blitzc", "a.blz"])\n', True),
        ("a.py", 'e["BLITZ_HOME"] = REPO\nrun(["build/blitzc", "a.blz"])\n', False),
        ("a.py", 'e.pop("BLITZ_HOME", None)\nrun(["build/blitzc", "a.blz"])\n', False),
        ("a.py", 'run(["build/blitzc", "a.blz"], env={**os.environ, "BLITZ_HOME": REPO})\n', False),
        ("a.py", 'run(["build/blitzc", "a.blz"], env=dict(os.environ, BLITZ_HOME=REPO))\n', False),
    ]
    wrong = [r for r in rows if bool(fault(r[0], r[1])) != r[2]]
    for name, text, bad in wrong:
        print(f"✗ lint_own_tree --self-test: {name} should be {'refused' if bad else 'accepted'}: {text!r}")
    return 1 if wrong else 0


def main():
    if sys.argv[1:] == ["--self-test"]:
        return self_test()
    names = subprocess.run(["git", "ls-files", "-z", "*.sh", "*.py"], cwd=REPO, capture_output=True, text=True, check=True).stdout.split("\0")
    seen = wrong = 0
    for name in names:
        path = os.path.join(REPO, name)
        if not name or not os.path.isfile(path):
            continue
        seen += 1
        why = fault(name, open(path, encoding="utf-8", errors="replace").read())
        if why:
            wrong += 1
            print(f"✗ {name}: it starts the compiler, and {why}")
    if not seen:
        print("✗ lint_own_tree: git lists no script")
        return 1
    if wrong:
        print("  The library is read from there. Write `export BLITZ_HOME=\"$REPO\"`, this tree's root, before the first"
              " compile; or, where that is not for the script, why in a comment, `own tree: <reason>`.")
    else:
        print(f"✓ every script that starts the compiler names its tree ({seen} scripts read)")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
