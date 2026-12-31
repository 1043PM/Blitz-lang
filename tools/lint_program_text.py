#!/usr/bin/env python3
"""
A PROGRAM'S OUTPUT IS BYTES — the scripts that run one read it with replacement.

WHY. A program under test may print what it likes, and the ones made to go wrong
do: a stop's report can name a place by the bytes that a freed one holds. Read as
strict UTF-8 that is a traceback in the grid, which then compares nothing
(tools/g_grid.py, #896), where every other cell's verdict was to be told.

THE RULE. A call of `subprocess` that reads text (`text=True`) says `errors=`
where the program is not named on the spot: `[exe]`, a compiler handed as an
argument, a command built elsewhere. A program written as its name (`"git"`,
`"gh"`, `"gcc"`), or this interpreter, prints what its authors chose.

Held in tools/ and .github/, where such a script is a gate. benchmark/ has its own,
which are run by hand. The module and its calls are known by whatever name the file's
imports give them. What it doesn't see: a call of the module other than run, Popen and
check_output, and one by a name given in another way (`run = subprocess.run`, a
function of the file's own that takes the program).

Usage: tools/lint_program_text.py [--self-test]
"""
import ast
import os
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CALLS = ("run", "Popen", "check_output")


def named(argv):
    """The program is written there: a string, or sys.executable."""
    while isinstance(argv, ast.BinOp):
        argv = argv.left
    if isinstance(argv, (ast.List, ast.Tuple)) and argv.elts:
        argv = argv.elts[0]
    return isinstance(argv, ast.Constant) or ast.unparse(argv) == "sys.executable"


def spelled(tree):
    """How a call of CALLS is written in the file, by its imports."""
    out = set()
    for n in ast.walk(tree):
        if isinstance(n, ast.Import):
            out |= {f"{a.asname or a.name}.{c}" for a in n.names if a.name == "subprocess" for c in CALLS}
        elif isinstance(n, ast.ImportFrom) and n.module == "subprocess" and not n.level:
            out |= {c if a.name == "*" else a.asname or c for a in n.names for c in CALLS if a.name in (c, "*")}
    return out


def strict_reads(source, name):
    """The lines that read a program of any name as strict text; and how many calls read text at all."""
    bad, asked, tree = [], 0, ast.parse(source, name)
    calls = spelled(tree)
    for n in ast.walk(tree):
        if not (isinstance(n, ast.Call) and ast.unparse(n.func) in calls):
            continue
        words = {k.arg for k in n.keywords}
        if not words & {"text", "universal_newlines", "encoding"} or not n.args:
            continue
        asked += 1
        if "errors" not in words and not named(n.args[0]):
            bad.append(n.lineno)
    return bad, asked


def self_test():
    t = "import subprocess, sys\nx = subprocess."
    cases = [("a program by its path", "run([exe], capture_output=True, text=True)", 1), ("the same, with replacement", 'run([exe], text=True, errors="replace")', 0),
             ("a command built elsewhere", "run(cmd, text=True)", 1), ("a list and more", "check_output([cc] + flags, text=True)", 1), ("a method's answer", "Popen([g.compiler(), 'run'], universal_newlines=True)", 1),
             ("a name written there", "run(['git', 'log'], text=True)", 0), ("this interpreter", "run([sys.executable, me] + args, text=True)", 0), ("bytes", "run([exe], capture_output=True)", 0)]
    bad = [f"{label}: {got}, not {want}" for label, call, want in cases for got in [len(strict_reads(t + call, "t")[0])] if got != want]
    # The same call by each name that an import gives it, and one of a name that none does.
    for label, text, want in (("the module by another name", "import os, subprocess as sp\nsp.run([exe], text=True)", 1), ("the call by itself", "from subprocess import PIPE, run\nrun([exe], text=True)", 1),
                              ("the call by another name", "from subprocess import check_output as said\nsaid([exe], text=True)", 1), ("every name of it", "def f():\n    from subprocess import *\n    Popen([exe], text=True)", 1),
                              ("another module's run", "import subprocess\nfrom fanout import run\nrun([exe], text=True)", 0), ("another module by that name", "import asyncio as sp\nsp.run([exe], text=True)", 0)):
        got = len(strict_reads(text, "t")[0])
        if got != want:
            bad.append(f"{label}: {got}, not {want}")
    # The bytes themselves, by a program: strict is the traceback, and with replacement the verdict's line is there.
    said = r"stale: made at H\270\377, destroyed\n"
    try:
        subprocess.run(["printf", said], capture_output=True, text=True, encoding="utf-8")
        bad.append("bytes that are no text were read as strict text")
    except UnicodeDecodeError:
        pass
    if not subprocess.run(["printf", said], capture_output=True, text=True, encoding="utf-8", errors="replace").stdout.startswith("stale: made at H"):
        bad.append("a line with such bytes was not read with replacement")
    for b in bad:
        print(f"✗ lint_program_text self-test: {b}")
    return bool(bad)


def main():
    if sys.argv[1:] == ["--self-test"]:
        return self_test()
    files = subprocess.run(["git", "-C", REPO, "ls-files", "-co", "--exclude-standard", "tools/*.py", ".github/*.py"], check=True, capture_output=True, text=True).stdout.split()
    bad, asked = [], 0
    for f in files:
        with open(os.path.join(REPO, f)) as fh:
            lines, n = strict_reads(fh.read(), f)
        asked += n
        bad += [f"{f}:{l}" for l in lines]
    if not asked:
        print("✗ lint_program_text: no script was found that reads a program's text")
        return 1
    if bad:
        print("✗ a program's output is read as strict text; say errors=\"replace\" (tools/lint_program_text.py):")
        print("\n".join(f"    {b}" for b in bad))
        return 1
    print(f"✓ program output: {asked} calls in {len(files)} scripts read text, each of a named program or with replacement")
    return 0


if __name__ == "__main__":
    sys.exit(main())
