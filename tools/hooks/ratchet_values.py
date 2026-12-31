#!/usr/bin/env python3
"""A ratchet's values, as its gate reads them: what tools/hooks/commit-msg and tools/lint_pr_body.py compare.

A file declares a ratchet with a comment line `# Ratchet: …` above the value. Markers count only in the three kinds of
file this reader reads, the kinds a gate's tolerance lives in: a Python file (.py), a shell script (.sh) and a budget
file (*_budget.txt). Two things are asked of a file that marks one, on every commit that touches it:

  THE SHAPE. The marked value is the one its gate uses, so nothing else in the file can stand in for it:
    Python: the marker binds the first statement after it, read off the AST. That statement assigns one name a
      literal: a number, or a dict of numbers keyed by string literals. Every other occurrence of the name, whatever
      the node, is a plain read (`NAME`, `NAME[k]`, `NAME.get(k)` with one argument, `NAME.keys()` and the like for a
      dict, which is never handed on whole); any node that binds it (an assignment, an augmented or subscript store,
      `del`, `global`, a parameter, an import, a definition, a `match` capture, `except … as`) is refused. A file
      that marks a ratchet imports no `*` and names nothing that writes a module's names behind the AST's back
      (globals, vars, locals, setattr, delattr, exec, eval, __import__, __dict__, __builtins__, sys.modules).
    Shell: the marker binds the next line that is neither blank nor a comment, `NAME=<number literal>`, quoted or
      not; every other mention of NAME is `$NAME` or `${NAME}`, and the file runs no `eval`, `source` or `.`, through
      which any name could be assigned.
    Budget file: the marked value is the file's budget, its first line that is neither blank nor a `#` comment, read
      by budget() — the one function every budget's gate reads it through (`--budget`) — as one number, by float().
  THE VALUES, by name. A value LOOSENS when the old copy marks it and the new one does not (dropped, renamed, its
    marker moved, the file deleted), or when it is larger. A value only the new copy marks needs nothing.

A file whose new copy breaks the shape is refused whatever its trailers say: no reason makes a value the gate does not
read a ratchet. The shape is held against an ordinary commit, not an author writing to defeat it: another file
assigning to this one's name (`bench.WALL_FLOOR_S = …` from an importer) and a name built at run time
(`getattr(builtins, "glob" + "als")`) are past what a reader of one file sees.

    ratchet_values.py <path as named> <old copy|-> <new copy|->
        prints each broken shape (`shape: …`) and each loosened value; exit 2 on a broken shape, else 1 on a
        loosened value, else 0
    ratchet_values.py --budget <file> [--int]
        prints the budget as written; exit 2, saying why, when there is none or it is no number (no integer, --int)
    ratchet_values.py --self-test
"""

import ast
import io
import math
import re
import sys
import tokenize

MARK = re.compile(r"^\s*#\s*Ratchet:")
COMMENT = re.compile(r"^\s*#")
ASSIGN = re.compile(r"^\s*(?:export\s+|readonly\s+|local\s+|declare\s+(?:-\S+\s+)*)?([A-Za-z_]\w*)=(.*)$")
SHELL_LITERAL = re.compile(r"""^(["']?)(-?\d+(?:\.\d+)?)\1\s*(?:#.*)?$""")
SHELL_RUNS = re.compile(r"(?:^|[;&|(`]|\$\(|\b(?:then|do|else|elif|if|while|until)\b)\s*(eval|source|\.)(?=\s|$)")
READING = {"keys", "values", "items"}
NAMESPACE = {"globals", "vars", "locals", "setattr", "delattr", "exec", "eval", "__import__", "__dict__",
             "__builtins__", "modules"}


def kind(path):
    """Which reader a path gets: the kinds of file a gate's tolerance lives in, or None."""
    if path.endswith(".py"):
        return "python"
    if path.endswith(".sh"):
        return "shell"
    if path.endswith("_budget.txt"):
        return "budget"
    return None


def budget(text, integer=False):
    """(the budget as written, its value) or (None, why): the first line neither blank nor a `#` comment, one number.
    Every budget gate reads its budget through this, so the line it reads and the line the hook compares are one."""
    line = next((l.strip() for l in text.split("\n") if l.strip() and not COMMENT.match(l)), None)
    if line is None:
        return None, "it holds no budget line"
    try:
        v = float(line)
    except ValueError:
        return None, f"its budget line `{line[:40]}` is not one number"
    if not math.isfinite(v):
        return None, f"its budget line `{line[:40]}` is not a finite number"
    if integer and not re.fullmatch(r"-?\d+", line):
        return None, f"its budget line `{line[:40]}` is not an integer"
    return line, v


def number(node):
    if isinstance(node, ast.Constant) and isinstance(node.value, (int, float)) and not isinstance(node.value, bool):
        return float(node.value)
    if isinstance(node, ast.UnaryOp) and isinstance(node.op, (ast.USub, ast.UAdd)):
        v = number(node.operand)
        return None if v is None else (-v if isinstance(node.op, ast.USub) else v)
    return None


def root(node):
    while isinstance(node, (ast.Subscript, ast.Attribute)):
        node = node.value
    return node


def identifiers(node):
    """Every identifier a node carries, whatever its kind: a str field, or a list of them (Global.names)."""
    for field, value in ast.iter_fields(node):
        if isinstance(node, ast.Constant):
            return
        if isinstance(value, str):
            yield field, value
        elif isinstance(value, list):
            for v in value:
                if isinstance(v, str):
                    yield field, v


def python_read(text):
    """({name: value}, [broken shapes])."""
    tree = ast.parse(text)
    marks = [t.start[0] for t in tokenize.generate_tokens(io.StringIO(text).readline)
             if t.type == tokenize.COMMENT and MARK.match(t.line) and t.start[1] == len(t.line) - len(t.line.lstrip())]
    if not marks:
        return {}, []
    stmts = sorted((n for n in ast.walk(tree) if isinstance(n, ast.stmt)), key=lambda n: (n.lineno, n.col_offset))
    parent = {c: p for p in ast.walk(tree) for c in ast.iter_child_nodes(p)}
    out, bad, marked = {}, [], {}
    for m in marks:
        s = next((n for n in stmts if n.lineno > m), None)
        if isinstance(s, ast.Assign) and len(s.targets) == 1 and isinstance(s.targets[0], ast.Name):
            target, value = s.targets[0], s.value
        elif isinstance(s, ast.AnnAssign) and isinstance(s.target, ast.Name) and s.value is not None:
            target, value = s.target, s.value
        else:
            bad.append(f"the marker on line {m} stands above no assignment of one name")
            continue
        name = target.id
        if name in marked:
            bad.append(f"{name} is marked twice")
            continue
        marked[name] = (target, value)
        if isinstance(value, ast.Dict):
            if not all(isinstance(k, ast.Constant) and isinstance(k.value, str) for k in value.keys):
                bad.append(f"{name}: a marked dict's keys are string literals")
            for k, v in zip(value.keys, value.values):
                key = k.value if isinstance(k, ast.Constant) else "?"
                if number(v) is None:
                    bad.append(f"{name}[{key}] is not a number literal")
                out[f"{name}[{key}]"] = number(v)
        elif number(value) is None:
            bad.append(f"{name} is not a number literal")
        else:
            out[name] = number(value)

    def plain_read(node, name, is_dict):
        """A Load of the marked Name that reads its value and nothing else."""
        if not (isinstance(node, ast.Name) and isinstance(node.ctx, ast.Load)):
            return False
        if not is_dict:
            return True
        up = parent.get(node)
        if isinstance(up, ast.Subscript) and up.value is node and isinstance(up.ctx, ast.Load):
            return True
        call = parent.get(up)
        if isinstance(up, ast.Attribute) and up.value is node and isinstance(call, ast.Call) and call.func is up \
                and not call.keywords:
            return (up.attr == "get" and len(call.args) == 1) or (up.attr in READING and not call.args)
        return False

    for node in ast.walk(tree):
        line = getattr(node, "lineno", None) or getattr(parent.get(node), "lineno", "?")
        ids = list(identifiers(node))
        for field, ident in ids:
            if ident in NAMESPACE:
                bad.append(f"line {line}: `{ident}` can write a module's names behind the AST's back")
            if ident == "*" and isinstance(node, ast.alias):
                bad.append(f"line {line}: `import *` can bind any name")
        for name, (target, value) in marked.items():
            is_dict = isinstance(value, ast.Dict)
            if node is target:
                continue
            if isinstance(node, ast.Name) and node.id == name:
                if not plain_read(node, name, is_dict):
                    what = "a binding" if not isinstance(node.ctx, ast.Load) else "a use other than a plain read"
                    bad.append(f"line {line}: {what} of {name}")
                continue
            if isinstance(node, ast.Attribute) and node.attr == name and isinstance(node.ctx, ast.Load):
                continue                     # another object's attribute of the same name, read
            if any(ident == name for _, ident in ids):
                bad.append(f"line {line}: {type(node).__name__} binds {name}")
            if isinstance(node, (ast.Subscript, ast.Attribute)) and isinstance(node.ctx, (ast.Store, ast.Del)) \
                    and isinstance(root(node), ast.Name) and root(node).id == name:
                bad.append(f"line {line}: a store into {name}")
    return out, list(dict.fromkeys(bad))


def shell_read(text):
    """({name: value}, [broken shapes])."""
    lines = text.split("\n")
    out, bad, want, shell = {}, [], False, {}
    for i, line in enumerate(lines):
        if MARK.match(line):
            if want:
                bad.append(f"line {i + 1}: a marker above a marker")
            want = True
            continue
        if not want or not line.strip() or COMMENT.match(line):
            continue
        want = False
        m = ASSIGN.match(line)
        if not m:
            bad.append(f"line {i + 1}: the marker above stands over no NAME=value line")
            continue
        name, lit = m.group(1), SHELL_LITERAL.match(m.group(2).strip())
        if name in shell:
            bad.append(f"{name} is marked twice")
        shell[name] = i
        if not lit:
            bad.append(f"{name}: `{m.group(2).strip()[:40]}` is not a number literal")
            out[name] = None
        else:
            out[name] = float(lit.group(2))
    if not shell and not want:
        return {}, bad
    for i, line in enumerate(lines):
        if COMMENT.match(line):
            continue
        r = SHELL_RUNS.search(line)
        if r:
            bad.append(f"line {i + 1}: `{r.group(1)}` runs text that can assign any name")
        for name, at in shell.items():
            if i == at:
                continue
            for m in re.finditer(rf"(?<![A-Za-z0-9_]){re.escape(name)}(?![A-Za-z0-9_])", line):
                a, b = m.start(), m.end()
                if not (line[a - 1:a] == "$" or (line[a - 2:a] == "${" and line[b:b + 1] == "}")):
                    bad.append(f"line {i + 1}: {name} is mentioned other than as $NAME or ${{NAME}}")
    return out, bad


def budget_read(text):
    """({"budget": value}, [broken shapes])."""
    lines = text.split("\n")
    at = next((i for i, l in enumerate(lines) if MARK.match(l)), None)
    if at is None:
        return {}, []
    written, v = budget(text)
    if written is None:
        return {}, [v]
    under = next((l.strip() for l in lines[at + 1:] if l.strip() and not COMMENT.match(l)), None)
    if under != written:
        return {}, ["the marker does not stand above the budget, the file's first value line"]
    return {"budget": v}, []


def read(path, text):
    """({name: number or None}, [broken shapes]) of one copy; an absent copy, or a kind of file no gate keeps a
    tolerance in, marks nothing."""
    k = kind(path)
    if text is None or k is None:
        return {}, []
    if k == "python":
        try:
            return python_read(text)
        except SyntaxError as e:
            if not any(MARK.match(l) for l in text.split("\n")):
                return {}, []
            return {}, [f"it does not parse ({e.msg}, line {e.lineno})"]
    return shell_read(text) if k == "shell" else budget_read(text)


def judge(path, old, new):
    """(broken shapes of the new copy, loosened values against the old)."""
    before, _ = read(path, old)
    after, bad = read(path, new)
    loose = []
    for name, v in before.items():
        if v is None:
            continue
        if name not in after:
            loose.append(f"{name}: no longer marked")
        elif after[name] is not None and after[name] > v:
            loose.append(f"{name}: {v:g} → {after[name]:g}")
    return bad, loose


def loosened(path, old, new):
    """Everything a commit owes a reason or a fix for: the broken shapes first."""
    bad, loose = judge(path, old, new)
    return [f"shape: {b}" for b in bad] + loose


def self_test():
    T = '# metric\n# Ratchet: falls freely.\nTHRESHOLDS = {"rss_kb": 0.10, "minflt": 0.10, "wall_s": 0.25}\n' \
        '# Ratchet: falls freely.\nWALL_FLOOR_S = 0.05\n# Ratchet: falls freely.\nWALL_NIGHTS = 2\nOTHER = 7\n' \
        'def f(m, v):\n    return v > THRESHOLDS[m] and v > THRESHOLDS.get(m) and v > WALL_FLOOR_S * WALL_NIGHTS\n'
    D = '{"rss_kb": 0.10, "minflt": 0.10, "wall_s": 0.25}'
    cases = [   # (name, new copy, what judge must say: "loose", "shape" or None)
        ("a key swap raising one key", T.replace(D, '{"wall_s": 0.10, "minflt": 0.10, "rss_kb": 0.25}'), "loose"),
        ("a decoy line pushing a value off its marker", T.replace("WALL_FLOOR_S = 0.05", "_PAD = 0\nWALL_FLOOR_S = 5.0"), "loose"),
        ("a moved marker", T.replace("# Ratchet: falls freely.\nWALL_NIGHTS = 2\nOTHER = 7", "WALL_NIGHTS = 9\n# Ratchet: falls freely.\nOTHER = 7"), "loose"),
        ("a reformat that raises", T.replace(D, '{\n    "rss_kb": 0.90,\n    "minflt": 0.10,\n    "wall_s": 0.25,\n}'), "loose"),
        ("a renamed value", T.replace("WALL_NIGHTS = 2", "NIGHTS = 2"), "loose"),
        ("a deleted file", None, "loose"),
        ("a second assignment below", T + "WALL_FLOOR_S = 5.0\n", "shape"),
        ("a subscript store", T + 'THRESHOLDS["rss_kb"] = 0.9\n', "shape"),
        ("an augmented subscript", T + 'THRESHOLDS["rss_kb"] *= 5\n', "shape"),
        ("an augmented assignment", T + "WALL_NIGHTS += 7\n", "shape"),
        ("an update", T + 'THRESHOLDS.update({"rss_kb": 9})\n', "shape"),
        ("a dict handed on whole", T + "g(THRESHOLDS)\n", "shape"),
        ("a global rebind", T + "def h():\n    global WALL_NIGHTS\n    WALL_NIGHTS = 9\n", "shape"),
        ("a parameter shadowing", T + "def h(WALL_FLOOR_S=5.0):\n    return WALL_FLOOR_S\n", "shape"),
        ("an import shadowing", T + "from x import y as WALL_NIGHTS\n", "shape"),
        ("a dynamic write", T + 'globals()["WALL_NIGHTS"] = 9\n', "shape"),
        ("a value that is an expression", T.replace("WALL_FLOOR_S = 0.05", "WALL_FLOOR_S = 0.05 * 100"), "shape"),
        ("a nested dict", T.replace('"wall_s": 0.25}', '"wall_s": {"x": 0.25}}'), "shape"),
        ("a file that no longer parses", T + "def (\n", "shape"),
        ("a marker over no assignment", T.replace("WALL_NIGHTS = 2", "print(2)"), "shape"),
        ("a reformat that raises nothing", T.replace(D, '{\n    "wall_s": 0.25,  # wall\n    "rss_kb": 0.1,\n    "minflt": 0.10,\n}'), None),
        ("a lowered value", T.replace("WALL_NIGHTS = 2", "WALL_NIGHTS = 1"), None),
        ("an unmarked value raised", T.replace("OTHER = 7", "OTHER = 70"), None),
        ("a new marked value", T + "# Ratchet: new.\nNEW = 9\n", None),
        ("a marker-like line in a string", T + 'DOC = """\n# Ratchet: not one\n"""\nX = 1\n', None),
        ("a match capture", T + "match 1:\n    case WALL_NIGHTS:\n        pass\n", "shape"),
        ("a match mapping rest", T + "match {}:\n    case {**WALL_NIGHTS}:\n        pass\n", "shape"),
        ("a match star", T + "match []:\n    case [*WALL_NIGHTS]:\n        pass\n", "shape"),
        ("an except as", T + "try:\n    pass\nexcept E as WALL_NIGHTS:\n    pass\n", "shape"),
        ("an import *", T + "from m import *\n", "shape"),
        ("sys.modules", T + "import sys\nsys.modules[__name__].WALL_NIGHTS = 9\n", "shape"),
        ("an aliased globals", T + "g = globals\n", "shape"),
        ("builtins.globals", T + "import builtins\nbuiltins.globals()\n", "shape"),
        ("a walrus", T + "(WALL_NIGHTS := 9)\n", "shape"),
        ("a for target", T + "for WALL_NIGHTS in (9,):\n    pass\n", "shape"),
        ("a with target", T + "with f() as WALL_NIGHTS:\n    pass\n", "shape"),
        ("a comprehension target", T + "Y = [WALL_NIGHTS for WALL_NIGHTS in (9,)]\n", "shape"),
        ("a keyword of that name", T + "f(WALL_NIGHTS=9)\n", "shape"),
        ("a get with a default", T + 'Y = THRESHOLDS.get("x", 9)\n', "shape"),
        ("another object's attribute of that name, read", T + "Y = o.WALL_NIGHTS\n", None),
    ]
    bad = []

    def verdict(path, old, new):
        shape, loose = judge(path, old, new)
        return "shape" if shape else "loose" if loose else None

    for name, new, want in cases:
        got = verdict("bench.py", T, new)
        if got != want:
            bad.append(f"{name}: read as {got}, should be {want}")
    B = "# Budget.\n# Ratchet: falls freely.\n# Set from 4 calls.\n200.0000\n"
    S = "X=1\n# Ratchet: the tolerance.\nTOLERANCE=0.01\n# TOLERANCE in a comment\necho \"$TOLERANCE\" ${TOLERANCE}\n"
    text_cases = [
        ("a budget raised", "x_budget.txt", B, B.replace("200.0000", "202.0000"), "loose"),
        ("a budget raised in exponent form", "x_budget.txt", B, B.replace("200.0000", "2.02e2"), "loose"),
        ("a budget lowered in exponent form", "x_budget.txt", B, B.replace("200.0000", "1.9e2"), None),
        ("a budget lowered", "x_budget.txt", B, B.replace("200.0000", "198.5"), None),
        ("a budget's count comment changed", "x_budget.txt", B, B.replace("4 calls", "9 calls"), None),
        ("a decoy value line above the budget", "x_budget.txt", B, B.replace("# Budget.\n", "# Budget.\n999\n"), "shape"),
        ("a budget that is no number", "x_budget.txt", B, B.replace("200.0000", "200 or so"), "shape"),
        ("a shell tolerance raised", "w.sh", S, S.replace("0.01", "0.05"), "loose"),
        ("a quoted shell literal", "w.sh", S, S.replace("TOLERANCE=0.01", 'TOLERANCE="0.01"'), None),
        ("a shell tolerance renamed", "w.sh", S, S.replace("TOLERANCE", "TOL"), "loose"),
        ("a second shell assignment", "w.sh", S, S + "TOLERANCE=0.5\n", "shape"),
        ("a shell value from the environment", "w.sh", S, S.replace("TOLERANCE=0.01", "TOLERANCE=${WORK_TOL:-0.01}"), "shape"),
        ("a shell value from a command", "w.sh", S, S.replace("TOLERANCE=0.01", "TOLERANCE=$(cat t)"), "shape"),
        ("a defaulting read", "w.sh", S, S + 'echo "${TOLERANCE:-0.5}"\n', "shape"),
        ("an export after", "w.sh", S, S + "export TOLERANCE\n", "shape"),
        ("a read into it", "w.sh", S, S + "read -r TOLERANCE < f\n", "shape"),
        ("an eval with a split name", "w.sh", S, S + 'eval "TOLER""ANCE=0.5"\n', "shape"),
        ("a source", "w.sh", S, S + 'source ./other.sh\n', "shape"),
        ("a dot", "w.sh", S, S + 'if true; then . ./other.sh; fi\n', "shape"),
        ("a dot in a path is not a source", "w.sh", S, S + 'cp a ./b.txt\n', None),
        ("a // line above the budget", "x_budget.txt", B, B.replace("# Set", "// note\n# Set"), "shape"),
        ("a marker in a markdown file counts for nothing", "notes.md", S, S + "TOLERANCE=9\n", None),
        ("a marker in a file with no kind counts for nothing", "commit-msg", S, S + "TOLERANCE=9\n", None),
    ]
    for name, path, old, new, want in text_cases:
        got = verdict(path, old, new)
        if got != want:
            bad.append(f"{name}: read as {got}, should be {want}")
    for b in bad:
        print(f"✗ ratchet_values self-test: {b}")
    if not bad:
        print(f"✓ ratchet_values self-test: {len(cases) + len(text_cases)} cases; a marked value is the one its gate reads, by name")
    return 1 if bad else 0


def main():
    if sys.argv[1:] == ["--self-test"]:
        return self_test()
    if sys.argv[1:2] == ["--budget"] and len(sys.argv) in (3, 4) and sys.argv[3:] in ([], ["--int"]):
        try:
            text = open(sys.argv[2], encoding="utf-8", errors="replace").read()
        except OSError as e:
            print(f"✗ {sys.argv[2]}: {e.strerror}", file=sys.stderr)
            return 2
        written, v = budget(text, integer=sys.argv[3:] == ["--int"])
        if written is None:
            print(f"✗ {sys.argv[2]}: {v}", file=sys.stderr)
            return 2
        print(written)
        return 0
    if len(sys.argv) != 4:
        sys.exit(__doc__.split("\n\n")[-1])
    path, old, new = sys.argv[1:]
    text = lambda f: None if f == "-" else open(f, encoding="utf-8", errors="replace").read()
    new_text = text(new)
    if new_text == "":
        new_text = None                     # the hook hands an absent copy as an empty one
    shape, loose = judge(path, text(old), new_text)
    for s in shape:
        print(f"shape: {s}")
    for s in loose:
        print(s)
    return 2 if shape else 1 if loose else 0


if __name__ == "__main__":
    sys.exit(main())
