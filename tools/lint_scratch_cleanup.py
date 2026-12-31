#!/usr/bin/env python3
"""lint_scratch_cleanup.py — every scratch file or directory a tool makes is removed when it ends.

THE PROBLEM. A tool that makes scratch space and removes it only on its happy
path leaves it behind on every other path: a failure, an interrupt, a timeout,
an `exit` from a function. On a shared tmpfs `/tmp`, those leftovers add up to
gigabytes (#800), until one more run fails with every test "failing" for want of
space. Removing scratch is therefore not a step at the end of a script; it is
the script's EXIT trap, or in Python the `with` of a `TemporaryDirectory`.

THE RULE, read off each tracked shell script (`*.sh`, and an extensionless file
whose `#!` names a shell) and each tracked Python file:

  shell — every `mktemp` (a directory or a file) is assigned to a variable V,
    and one of:
      (a) V is assigned at the top level of the script (in no function and no
          loop), and the EXIT trap in effect when the script ends removes it:
          every `trap … EXIT` set textually after V's assignment names V (or
          calls a function of the file whose body names V, or removes an array
          V was added to). A later EXIT trap that does not name V replaces the
          one that did, which is exactly the leak this gate exists for;
      (b) V's template lies inside a directory that satisfies this rule
          (`mktemp -d "$WORK/run.XXXXXX"`): it goes when that directory goes;
      (c) V is added to an array (`A+=("$V")`) that every EXIT trap after it
          removes (`rm -rf "${A[@]}"`) — the form for scratch made in a function
          or a loop, which an EXIT trap naming V alone would not reach: a
          `local` V is gone by the time the trap runs, and a loop's earlier
          directories are overwritten in V.
    A `trap … RETURN` does not count: `exit` inside the function, a failing
    `set -e` command or a signal leaves the function without running it.

  python — no `tempfile.mkdtemp`, `tempfile.mkstemp` or
    `NamedTemporaryFile(…, delete=False)`: `tempfile.TemporaryDirectory` (used
    as a context manager, or held as an object whose finalizer removes it at
    exit) is the one form. A tool that keeps its scratch for inspection does it
    with an explicit flag (`--keep`), never by default on failure.

Heredoc bodies and comments are skipped; a `mktemp` written inside a string
that is printed (a hint text) is still a `mktemp` to this gate only when it is
command text, so a printed example is written without the `$(…)` around it.

Usage: tools/lint_scratch_cleanup.py [--self-test] [repo-root]   (exit 1 on a violation)
"""
import ast
import os
import re
import subprocess
import sys
import tempfile

TRAP_RE = re.compile(r"""\btrap\s+(?P<q>['"])(?P<cmd>.*?)(?P=q)\s+(?P<sigs>[A-Z0-9 \t]+)""")
TRAP_FN_RE = re.compile(r"""\btrap\s+(?P<cmd>[A-Za-z_][\w]*)\s+(?P<sigs>[A-Z0-9 \t]+)""")
ASSIGN_RE = re.compile(r"""(?:^|[\s;&|(])(?:local\s+|export\s+|readonly\s+|declare\s+)?(?P<v>[A-Za-z_]\w*)=["']?\$\(\s*mktemp\b(?P<args>[^)]*)\)""")
MKTEMP_RE = re.compile(r"""(?:^|[\s;&|(`"'])mktemp\b""")
FUNC_RE = re.compile(r"""^(?P<ind>\s*)(?:function\s+)?(?P<name>[A-Za-z_][\w-]*)\s*\(\)\s*(?P<open>[{(]?)\s*(?P<rest>.*)$""")
HEREDOC_RE = re.compile(r"""<<(?P<dash>-?)\s*(?P<q>['"]?)(?P<tag>[A-Za-z_]\w*)(?P=q)""")
ARRAY_ADD_RE = re.compile(r"""(?P<a>[A-Za-z_]\w*)\+=\((?P<items>[^)]*)\)""")


def strip_comment(line):
    """The line without a `#` comment that starts a word, outside quotes."""
    out, q, i = [], None, 0
    while i < len(line):
        c = line[i]
        if q:
            out.append(c)
            if c == "\\" and q == '"' and i + 1 < len(line):
                out.append(line[i + 1]); i += 2; continue
            if c == q:
                q = None
        elif c in "'\"":
            q = c; out.append(c)
        elif c == "#" and (i == 0 or line[i - 1] in " \t;"):
            break
        else:
            out.append(c)
        i += 1
    return "".join(out)


def code_lines(text):
    """(lineno, code) for every line that is shell code: heredoc bodies, the
    continuation lines of a multi-line single-quoted string (`bash -c '…'`) and
    comments dropped."""
    lines = text.split("\n")
    out, i = [], 0
    while i < len(lines):
        raw = lines[i]
        code = strip_comment(raw)
        if _open_single_quote(code):
            # The string runs on to a later line: what follows is text.
            out.append((i + 1, code[:code.rfind("'")]))
            i += 1
            while i < len(lines):
                closing = lines[i].find("'")
                i += 1
                if closing >= 0:
                    out.append((i, strip_comment(lines[i - 1][closing + 1:])))
                    break
            continue
        out.append((i + 1, code))
        hd = HEREDOC_RE.search(code)
        i += 1
        if hd and "<<<" not in code[max(0, hd.start() - 1):hd.start() + 3]:
            tag, dash = hd.group("tag"), hd.group("dash")
            while i < len(lines):
                body = lines[i].lstrip("\t") if dash else lines[i]
                i += 1
                if body == tag:
                    break
    return out


def _open_single_quote(code):
    """Does `code` end inside a single-quoted string?"""
    q = None
    for i, c in enumerate(code):
        if q == "'":
            if c == "'":
                q = None
        elif q == '"':
            if c == "\\":
                continue
            if c == '"' and (i == 0 or code[i - 1] != "\\"):
                q = None
        elif c in "'\"" and (i == 0 or code[i - 1] != "\\"):
            q = c
    return q == "'"


def command_text(code):
    """`code` with what is quoted TEXT blanked: a single-quoted string whole, and
    a double-quoted one except the command substitutions inside it. A `mktemp`
    a hint prints (`echo "make one with mktemp -d …"`) is not a command."""
    out, i, q = [], 0, None
    while i < len(code):
        c = code[i]
        if q == "'":
            if c == "'":
                q = None
            out.append(" "); i += 1; continue
        if q == '"':
            if c == "\\":
                out.append("  "); i += 2; continue
            if c == '"':
                q = None; out.append(" "); i += 1; continue
            if code.startswith("$(", i):
                depth, j = 0, i
                while j < len(code):
                    if code[j] == "(":
                        depth += 1
                    elif code[j] == ")":
                        depth -= 1
                        if depth == 0:
                            break
                    j += 1
                out.append(code[i:j + 1]); i = j + 1; continue
            out.append(" "); i += 1; continue
        if c in "'\"":
            q = c; out.append(" "); i += 1; continue
        out.append(c); i += 1
    return "".join(out)


def refs(var):
    return re.compile(r"\$\{?" + re.escape(var) + r"(?![\w])")


def scan_shell(path, text):
    """The violations of one shell script, as (line, message)."""
    lines = code_lines(text)
    # Function bodies: name -> (start, end, text), and which lines lie in one.
    # A function whose body is a subshell — `f() ( … )` — owns its EXIT trap:
    # the subshell runs it on its own exit, and the parent's does not reach in.
    funcs, in_func, sub_of = {}, set(), {}
    for idx, (no, code) in enumerate(lines):
        m = FUNC_RE.match(code)
        if not m or code.strip().startswith(("if ", "elif ", "while ", "for ")):
            continue
        name, ind, opener = m.group("name"), m.group("ind"), m.group("open")
        close = ")" if opener == "(" else "}"
        if m.group("rest").rstrip().endswith(close):         # one-line body
            funcs[name] = (no, no, code); in_func.add(no); continue
        body, end = [], no
        for no2, code2 in lines[idx + 1:]:
            if re.match(r"^" + re.escape(ind) + re.escape(close), code2):
                end = no2; break
            body.append(code2); end = no2
        funcs[name] = (no, end, "\n".join(body))
        in_func.update(range(no + 1, end + 1))
        if opener == "(":
            for n in range(no, end + 1):
                sub_of[n] = (no, end)
    # Loop bodies.
    in_loop, depth = set(), 0
    for no, code in lines:
        opens = len(re.findall(r"(?:^|[;\s])do(?=\s|$)", code))
        closes = len(re.findall(r"(?:^|[;\s])done(?=[\s;<>|&)]|$)", code))
        if depth > 0 or (opens and closes == 0):
            in_loop.add(no)
        depth = max(0, depth + opens - closes)
    # EXIT traps: (line, command text, functions it calls).
    traps = []
    for no, code in lines:
        for m in TRAP_RE.finditer(code):
            if re.search(r"\b(EXIT|0)\b", m.group("sigs")):
                traps.append((no, m.group("cmd")))
        for m in TRAP_FN_RE.finditer(code):
            if re.search(r"\b(EXIT|0)\b", m.group("sigs")):
                traps.append((no, m.group("cmd")))
    arrays = {}                                              # var -> arrays it joined
    for no, code in lines:
        for m in ARRAY_ADD_RE.finditer(code):
            for v in re.findall(r"\$\{?([A-Za-z_]\w*)", m.group("items")):
                arrays.setdefault(v, set()).add(m.group("a"))

    def trap_removes(cmd, var, seen=()):
        """Does trap command `cmd` remove `var` — itself, through a function of
        the file it calls, or through an array `var` was added to?"""
        names = [var] + sorted(arrays.get(var, ()))
        if "rm" in cmd and any(refs(n).search(cmd) for n in names):
            return True
        for word in re.findall(r"[A-Za-z_][\w-]*", cmd):
            if word in funcs and word not in seen:
                body = funcs[word][2]
                if trap_removes(body, var, seen + (word,)):
                    return True
        return False

    sites, violations = [], []
    for no, code in lines:
        cmd = command_text(code)
        if not MKTEMP_RE.search(cmd):
            continue
        assigned = list(ASSIGN_RE.finditer(code))
        n_calls = len(MKTEMP_RE.findall(cmd))
        if len(assigned) < n_calls:
            violations.append((no, "a `mktemp` whose result is not assigned to a variable — nothing can remove what nothing names"))
        for m in assigned:
            sites.append((no, m.group("v"), m.group("args")))
    clean, verdict = set(), {}
    for no, var, args in sites:
        # The traps in effect for it: every EXIT trap set after it (each would
        # replace the one before), or else the last one set before it.
        # In a subshell function, only its own traps; elsewhere the script's.
        lo, hi = sub_of.get(no, (0, 1 << 30))
        mine = [(tno, cmd) for tno, cmd in traps if lo <= tno <= hi
                and (no in sub_of or tno not in sub_of)]
        after = [cmd for tno, cmd in mine if tno >= no]
        before = [cmd for tno, cmd in mine if tno < no]
        effective = after or before[-1:]
        registered = bool(arrays.get(var))
        scoped = (no in in_func and no not in sub_of) or no in in_loop
        if not effective:
            verdict[(no, var)] = f"`{var}` is made here and no `trap … EXIT` removes it"
            continue
        missing = [cmd for cmd in effective if not trap_removes(cmd, var)]
        if missing:
            if len(effective) > 1 or after:
                verdict[(no, var)] = f"`{var}` is made here, but the EXIT trap `{missing[-1][:60]}` set after it does not remove it — it replaces the one that does"
            else:
                verdict[(no, var)] = f"`{var}` is made here and the EXIT trap in effect does not remove it"
            continue
        if scoped and not registered:
            where = "a function" if no in in_func else "a loop"
            verdict[(no, var)] = f"`{var}` is made in {where}: an EXIT trap naming it reaches only the last one made (or none, once a `local` is gone) — make it under a scratch directory the script removes, or add it to an array the EXIT trap removes"
            continue
        clean.add((no, var))
    changed = True
    while changed:                                           # (b), transitively
        changed = False
        for no, var, args in sites:
            if (no, var) in clean:
                continue
            parent = re.search(r"""["']?\$\{?([A-Za-z_]\w*)\}?/""", args)
            if parent and any(v == parent.group(1) and (n, v) in clean for n, v, _ in sites):
                clean.add((no, var)); changed = True
    for no, var, args in sites:
        if (no, var) not in clean:
            violations.append((no, verdict[(no, var)]))
    # `exec` replaces the shell, and its EXIT trap with it: once the script has
    # made scratch, an `exec` of the script's own process runs its cleanup first
    # (`cleanup; exec …`). An `exec` in a subshell — `( …; exec … )`,
    # `$( … && exec … )`, a subshell function — replaces only that subshell.
    if sites:
        first = min(no for no, _, _ in sites)
        cleaners = {w for _, cmd in traps for w in re.findall(r"[A-Za-z_][\w-]*", cmd) if w in funcs}
        for no, code in lines:
            if no <= first or no in sub_of:
                continue
            m = re.search(r"(?:^|[;&|{]\s*|\s)exec\s+(?![0-9]*[<>&])(?=\S)", code)
            if not m:
                continue
            head = code[:m.start()]
            if head.count("(") > head.count(")"):
                continue
            if any(re.search(r"\b" + re.escape(c) + r"\b", head) for c in cleaners) or re.search(r"\brm\b", head):
                continue
            violations.append((no, "an `exec` after the script made scratch replaces the shell and its EXIT trap — run the cleanup first (`<cleanup>; exec …`)"))
    return violations


REMOVERS = {"rmtree", "unlink", "remove", "rmdir"}


def _call_name(node):
    f = node.func
    return f.attr if isinstance(f, ast.Attribute) else (f.id if isinstance(f, ast.Name) else "")


def _names(target):
    if isinstance(target, ast.Name):
        return {target.id}
    if isinstance(target, (ast.Tuple, ast.List)):
        return {n for e in target.elts for n in _names(e)}
    if isinstance(target, ast.Attribute):
        return {ast.unparse(target)}
    return set()


def _removes(stmts, names):
    """Does a statement of `stmts` call a remover on one of `names`?"""
    for st in stmts:
        for n in ast.walk(st):
            if isinstance(n, ast.Call) and _call_name(n) in REMOVERS:
                if any(ast.unparse(a) in names or any(isinstance(x, ast.Name) and x.id in names for x in ast.walk(a)) for a in n.args):
                    return True
    return False


def scan_python(path, text):
    """The violations of one Python file. Clean forms: `tempfile.TemporaryDirectory`
    (as a context manager, or an object held while its directory is used — its
    finalizer removes it at exit), and `X = …mkdtemp(…)` / `…mkstemp(…)`
    immediately followed by a `try:` whose `finally:` removes X."""
    try:
        tree = ast.parse(text)
    except SyntaxError as e:
        return [(e.lineno or 0, f"does not parse, so its scratch cannot be judged: {e.msg}")]
    out = []
    parents = {}
    for node in ast.walk(tree):
        for field in ("body", "orelse", "finalbody", "handlers"):
            block = getattr(node, field, None)
            if isinstance(block, list):
                for i, child in enumerate(block):
                    parents[child] = (node, field, i)
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        name = _call_name(node)
        if name == "NamedTemporaryFile" and any(k.arg == "delete" and isinstance(k.value, ast.Constant) and k.value.value is False for k in node.keywords):
            out.append((node.lineno, "`NamedTemporaryFile(delete=False)` is removed by nothing on a failing path — use a file inside a `TemporaryDirectory`"))
            continue
        if name == "TemporaryDirectory":
            continue
        if name not in ("mkdtemp", "mkstemp"):
            continue
        # The assignment holding the call, and what it binds.
        holder = next((s for s in ast.walk(tree) if s in parents and any(n is node for n in ast.walk(s)) and isinstance(s, (ast.Assign, ast.AnnAssign))), None)
        ok = False
        if holder is not None:
            names = set()
            for t in (holder.targets if isinstance(holder, ast.Assign) else [holder.target]):
                names |= _names(t)
            par, field, i = parents[holder]
            sibs = getattr(par, field)
            if i + 1 < len(sibs) and isinstance(sibs[i + 1], ast.Try) and _removes(sibs[i + 1].finalbody, names):
                ok = True
        if not ok:
            out.append((node.lineno, f"`tempfile.{name}` with no `try: … finally:` right after it that removes what it made — use `tempfile.TemporaryDirectory`"))
    return out


def is_shell(path):
    if path.endswith(".sh"):
        return True
    if "." in os.path.basename(path):
        return False
    try:
        with open(path, errors="ignore") as f:
            first = f.readline()
    except OSError:
        return False
    return first.startswith("#!") and re.search(r"\b(ba|z|da)?sh\b", first) is not None


def scan_tree(root):
    files = subprocess.run(["git", "-C", root, "ls-files", "-z"], capture_output=True, check=True).stdout.decode().split("\0")
    found, n_sh, n_py = [], 0, 0
    for rel in files:
        if not rel or rel == "tools/lint_scratch_cleanup.py":
            continue
        p = os.path.join(root, rel)
        if not os.path.isfile(p):
            continue
        if rel.endswith(".py"):
            n_py += 1
            found += [(rel, no, msg) for no, msg in scan_python(rel, open(p, errors="ignore").read())]
        elif is_shell(p):
            n_sh += 1
            found += [(rel, no, msg) for no, msg in scan_shell(rel, open(p, errors="ignore").read())]
    return found, n_sh, n_py


SELF_TEST = [
    # (name, kind, text, violations expected)
    ("a top-level directory its EXIT trap removes", "sh",
     'W=$(mktemp -d)\ntrap \'rm -rf "$W"\' EXIT\n', 0),
    ("the same, assigned and trapped on one line", "sh",
     'W="$(mktemp -d "${TMPDIR:-/tmp}/x.XXXXXX")"; trap \'rm -rf "$W"\' EXIT\n', 0),
    ("a directory nothing removes", "sh",
     'W=$(mktemp -d)\necho "$W"\n', 1),
    ("removed only on the happy path", "sh",
     'W=$(mktemp -d)\nrun_it "$W"\nrm -rf "$W"\n', 1),
    ("a later EXIT trap that replaces the one removing it", "sh",
     'A=$(mktemp -d)\ntrap \'rm -rf "$A"\' EXIT\nB=$(mktemp -d)\ntrap \'rm -rf "$B"\' EXIT\n', 1),
    ("a later EXIT trap that keeps removing it", "sh",
     'A=$(mktemp -d)\ntrap \'rm -rf "$A"\' EXIT\nB=$(mktemp -d)\ntrap \'rm -rf "$A" "$B"\' EXIT\n', 0),
    ("an EXIT trap calling a cleanup function", "sh",
     'cleanup() {\n    rm -rf "$W"\n}\nW=$(mktemp -d)\ntrap cleanup EXIT\n', 0),
    ("a RETURN trap in a function", "sh",
     'f() {\n    local d; d=$(mktemp -d); trap \'rm -rf "$d"\' RETURN\n    work "$d"\n}\nf\n', 1),
    ("a function's local directory an EXIT trap names", "sh",
     'f() {\n    local d; d=$(mktemp -d); trap \'rm -rf "$d"\' EXIT\n}\nf\n', 1),
    ("a function's directory made under the script's", "sh",
     'W=$(mktemp -d)\ntrap \'rm -rf "$W"\' EXIT\nf() {\n    local d; d=$(mktemp -d "$W/f.XXXXXX")\n}\nf\n', 0),
    ("a loop's directories registered in an array", "sh",
     'DIRS=()\ntrap \'rm -rf "${DIRS[@]}"\' EXIT\nfor i in 1 2; do\n    d=$(mktemp -d)\n    DIRS+=("$d")\ndone\n', 0),
    ("a subshell function's own EXIT trap", "sh",
     'f() (\n    d=$(mktemp -d); trap \'rm -rf "$d"\' EXIT\n    work "$d"\n)\nf\n', 0),
    ("a subshell function's scratch the trap does not remove", "sh",
     'f() (\n    d=$(mktemp -d); trap \'echo bye\' EXIT\n)\nf\n', 1),
    ("several scratch paths registered at once", "sh",
     'S=()\nclean() {\n    rm -rf -- "${S[@]}"\n}\ntrap clean EXIT\nA=$(mktemp)\nB=$(mktemp -d)\nS+=("$A" "$B")\n', 0),
    ("a loop's directories in one variable", "sh",
     'trap \'rm -rf "$d"\' EXIT\nfor i in 1 2; do\n    d=$(mktemp -d)\ndone\n', 1),
    ("a scratch file its EXIT trap removes", "sh",
     'F=$(mktemp)\ntrap \'rm -f "$F"\' EXIT\n', 0),
    ("a scratch file nothing removes", "sh",
     'F=$(mktemp)\necho hi > "$F"\n', 1),
    ("a mktemp whose result is not kept", "sh",
     'cd "$(mktemp -d)"\n', 1),
    ("a mktemp in a heredoc body is text", "sh",
     "cat <<'EOF'\nW=$(mktemp -d)\nEOF\n", 0),
    ("a mktemp a hint prints is text", "sh",
     'echo "make one with mktemp -d \\"${TMPDIR:-/tmp}/x.XXXXXX\\"."\n', 0),
    ("a mktemp in a command substitution inside a string is a command", "sh",
     'echo "made $(mktemp -d)"\n', 1),
    ("a mktemp in a comment is text", "sh",
     '# W=$(mktemp -d)\n', 0),
    ("an exec after scratch, without the cleanup", "sh",
     'c() {\n    rm -rf "$W"\n}\nW=$(mktemp -d)\ntrap c EXIT\nexec other\n', 1),
    ("an exec after scratch, cleanup first", "sh",
     'c() {\n    rm -rf "$W"\n}\nW=$(mktemp -d)\ntrap c EXIT\nc; exec other\n', 0),
    ("an exec in a subshell", "sh",
     'W=$(mktemp -d)\ntrap \'rm -rf "$W"\' EXIT\nOUT=$(cd "$W" && exec tool)\n', 0),
    ("a mktemp inside a multi-line bash -c string is text", "sh",
     "bash -c '\n  W=$(mktemp -d)\n  echo $W' _\n", 0),
    ("python mkdtemp", "py", 'import tempfile\nw = tempfile.mkdtemp()\n', 1),
    ("python mkdtemp removed in the try's finally", "py",
     'import tempfile, shutil\nw = tempfile.mkdtemp()\ntry:\n    run(w)\nfinally:\n    shutil.rmtree(w, ignore_errors=True)\n', 0),
    ("python mkdtemp kept by a flag, removed otherwise", "py",
     'import tempfile, shutil\nw = a.keep or tempfile.mkdtemp()\ntry:\n    run(w)\nfinally:\n    if not a.keep:\n        shutil.rmtree(w)\n', 0),
    ("python mkdtemp with work between it and the try", "py",
     'import tempfile, shutil\nw = tempfile.mkdtemp()\nprep(w)\ntry:\n    run(w)\nfinally:\n    shutil.rmtree(w)\n', 1),
    ("python TemporaryDirectory held as an object", "py",
     'import tempfile\ntd = tempfile.TemporaryDirectory()\nw = td.name\n', 0),
    ("python TemporaryDirectory", "py", 'import tempfile\nwith tempfile.TemporaryDirectory() as w:\n    pass\n', 0),
    ("python NamedTemporaryFile(delete=False)", "py", 'import tempfile\nf = tempfile.NamedTemporaryFile("w", delete=False)\n', 1),
]


def self_test():
    bad = 0
    for name, kind, text, want in SELF_TEST:
        got = len(scan_shell("t.sh", text) if kind == "sh" else scan_python("t.py", text))
        ok = (got > 0) == (want > 0)
        print(f"  {'✓' if ok else '✗'} {name}: {'flagged' if got else 'clean'}")
        bad += 0 if ok else 1
    # The whole-tree scan must also see a planted violation: discovery that
    # found no file would pass in silence.
    with tempfile.TemporaryDirectory(prefix="lint_scratch.") as d:
        subprocess.run(["git", "init", "-q", d], check=True)
        with open(os.path.join(d, "leak.sh"), "w") as f:
            f.write("#!/usr/bin/env bash\nW=$(mktemp -d)\n")
        subprocess.run(["git", "-C", d, "add", "leak.sh"], check=True)
        found, n_sh, _ = scan_tree(d)
        ok = n_sh == 1 and len(found) == 1
        print(f"  {'✓' if ok else '✗'} the tree scan finds a planted leak")
        bad += 0 if ok else 1
    return 1 if bad else 0


def main():
    args = sys.argv[1:]
    if args[:1] == ["--self-test"]:
        return self_test()
    root = args[0] if args else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    found, n_sh, n_py = scan_tree(root)
    if n_sh < 100 or n_py < 10:
        print(f"✗ lint_scratch_cleanup: found only {n_sh} shell and {n_py} Python files — the discovery broke.", file=sys.stderr)
        return 1
    if found:
        print(f"✗ {len(found)} scratch file(s) or directories a tool makes and does not remove when it ends:")
        for rel, no, msg in found:
            print(f"    {rel}:{no}: {msg}")
        print("  In shell: assign it, and remove it in the script's `trap … EXIT` (a function's or a loop's: make it")
        print("  under a directory the script removes, or add it to an array the trap removes).")
        print("  In Python: `tempfile.TemporaryDirectory`.")
        return 1
    print(f"✓ scratch cleanup: every mktemp in {n_sh} shell scripts and every temporary directory in {n_py} Python files is removed when its run ends")
    return 0


if __name__ == "__main__":
    sys.exit(main())
