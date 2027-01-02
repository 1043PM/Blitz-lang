#!/usr/bin/env python3
"""The programs the self-hosted runner's jobs invoke, derived from the workflows.

Prints `program<TAB>kind<TAB>where...` per program, sorted, for check_image.sh to
look up with `command -v` inside the runner image. KIND is
  required   a job runs it;
  job:PKGS   every unprobed use is in a job whose own `apt-get install`, in an
             earlier step or an earlier line of the same step, installs PKGS,
             which may provide it;
  probed     every file that runs it looks it up first — `command -v NAME` (or
             type -P, hash, which) in a condition or before `&&` — and skips what
             needs it; decided per file (DEBT(runner-image-probe-per-file)). A
             lookup before `||` asserts the program: that file's uses are required.

What runs, scanned to a fixpoint:
  * the `run:` steps of every job of .github/workflows/*.yml whose `runs-on`
    reads BLITZ_RUNS_ON (the jobs the runner can take), and of every local
    composite action (`uses: ./.github/actions/...`) such a job uses;
  * each repository script that scanned text runs or sources — a path under
    .github/, tools/, bin/ or test/ ending in .sh/.py (a glob expanded), or
    blitz.sh, or a script named relative to the caller's directory — entered
    at its top level; when every caller passes a literal first argument, only
    the arms of its column-0 `case "$1"` dispatch those arguments select;
  * each function a scanned text names (called, or passed as `check_phase "x" f`),
    where that text can see it: its own file and the files it sources.

With --gh it prints instead, per `gh` command those texts give, the command, each
flag and each --json field, and where (image_gh.py holds them to the image's gh); a
Python tool every job runs with --self-test alone is left out, as it asks GitHub nothing.

A lookup (`command -v x`) runs nothing; it decides only whether x is probed.
A program is a word in command position — the start of a simple command, after
`|`, `&&`, `||`, `;`, `$(`, a backquote, a shell keyword, or a wrapper that runs
its argument (`sudo`, `env`, `timeout`, `xargs`, ...) — that is not a builtin,
keyword, or function visible there, nor a path or a variable; or the first word
of a variable that holds a command line (`GIT_SSH_COMMAND=`, any `*_COMMAND=`,
`GIT_SSH=`, `CC=`/`*_CC=`/`CXX=`): git runs ssh through the first, a build its
compiler through the others. Single-quoted text (awk, jq, sed programs) and
here-document bodies are data; inside double quotes only `$(...)` is code. A
Python script contributes the literal first element of each `subprocess.*([...])`.

Not seen: a command assembled in any other variable (`$(command -v gawk) --traditional`,
`x86_64-w64-mingw32-$t` symlinked onto PATH as `$t`), a script named only through a
variable, a function called only by a computed name; an install by a composite action
counts for the action's own steps only.

Usage: job_programs.py [REPO]   (default: the repository holding this file)
"""
import ast
import fnmatch
import functools
import glob
import os
import re
import subprocess
import sys

GH = "--gh" in sys.argv[1:]  # print the gh commands instead (gh_calls; image_gh.py reads them)
ARGV = [a for a in sys.argv[1:] if a != "--gh"]
REPO = os.path.abspath(ARGV[0] if ARGV else os.path.join(os.path.dirname(__file__), "..", ".."))

KEYWORDS = set(subprocess.run(["bash", "-c", "compgen -k"], capture_output=True, text=True, check=True).stdout.split())
BUILTINS = set(subprocess.run(["bash", "-c", "compgen -b"], capture_output=True, text=True, check=True).stdout.split())
SHELL_WORDS = KEYWORDS | BUILTINS
# Wrappers: the program itself, then its options, then the command it runs.
WRAPPERS = {"sudo", "env", "exec", "command", "nice", "nohup", "setsid", "timeout", "xargs", "flock",
            "stdbuf", "taskset", "setarch", "unshare", "ionice", "chrt", "prlimit"}
SEPARATORS = re.compile(r"\|\||&&|\||;|\$\(|`|\(|\)|\{|\}|&")
NAME = re.compile(r"^[A-Za-z_][A-Za-z0-9_.+-]*$")
SCRIPT_REF = re.compile(r"(?<![\w.-])(?:\./)?((?:\.github|tools|bin|test)/[\w./*-]+\.(?:sh|py)|blitz\.sh)\b")


def run_blocks_of_workflows():
    """(text, where, all the run text of where) for each run: step of a switched job and of the
    composite actions such a job uses."""
    blocks, actions = [], set()
    for wf in sorted(glob.glob(os.path.join(REPO, ".github/workflows/*.yml"))):
        lines = open(wf).read().split("\n")
        jobs = split_jobs(lines)
        for name, body in jobs:
            if not any("vars.BLITZ_RUNS_ON" in l for l in body if l.strip().startswith("runs-on:")):
                continue
            where = f"{os.path.relpath(wf, REPO)}:{name}"
            steps = run_steps(body)
            blocks += [(t, where, "\n".join(steps)) for t in steps]
            for l in body:
                m = re.match(r"\s*-?\s*uses:\s*\./(\.github/actions/[\w./-]+)", l)
                if m:
                    actions.add(m.group(1))
    for a in sorted(actions):
        steps = run_steps(open(os.path.join(REPO, a, "action.yml")).read().split("\n"))
        blocks += [(t, a, "\n".join(steps)) for t in steps]
    return blocks


def split_jobs(lines):
    out, i = [], 0
    while i < len(lines) and not re.match(r"^jobs:\s*$", lines[i]):
        i += 1
    cur = None
    for l in lines[i + 1:]:
        m = re.match(r"^  ([\w-]+):\s*$", l)
        if m:
            cur = (m.group(1), [])
            out.append(cur)
        elif re.match(r"^\S", l):
            break
        elif cur:
            cur[1].append(l)
    return out


def run_steps(lines):
    texts, i = [], 0
    while i < len(lines):
        m = re.match(r"^(\s*)(?:-\s+)?run:\s*(.*)$", lines[i])
        if not m:
            i += 1
            continue
        ind, rest = len(m.group(1)), m.group(2).strip()
        if rest in ("|", "|-", ">", ">-", "|+"):
            j, body = i + 1, []
            while j < len(lines) and (not lines[j].strip() or len(lines[j]) - len(lines[j].lstrip()) > ind):
                body.append(lines[j])
                j += 1
            texts.append("\n".join(body))
            i = j
        else:
            texts.append(rest)
            i += 1
    return texts


def code_only(text, keep_lines=False):
    """Shell text with here-document bodies, comments and quoted data blanked (`$(...)` in "..." kept).
    KEEP_LINES: one output line per input line (for finding where things start), else a quoted or
    escaped newline is a space (it does not end a command)."""
    out_lines, heredoc = [], None
    for line in text.split("\n"):
        if heredoc:
            if line.strip() == heredoc:
                heredoc = None
            out_lines.append("")
            continue
        m = re.search(r"<<-?\s*['\"]?(\w+)['\"]?", line)
        if m and "<<<" not in line:
            heredoc = m.group(1)
        out_lines.append(line)
    s = "\n".join(out_lines)
    if not keep_lines:
        s = re.sub(r"\\\n", " ", s)  # a continuation line holds arguments
    out, i, n, state, depth = [], 0, len(s), [], 0
    while i < n:
        c = s[i]
        top = state[-1] if state else None
        if top == "'":
            if c == "'":
                state.pop()
            out.append("\n" if keep_lines and c == "\n" else " ")  # a quoted newline does not end the command
        elif top == '"':
            if c == "\\":
                out.append("%\n" if s[i + 1:i + 2] == "\n" else "%%")
                i += 2
                continue
            if s.startswith("$(", i) and not s.startswith("$((", i):
                state.append("$(")
                out.append("$(")
                i += 2
                continue
            if c == '"':
                state.pop()
            out.append("\n" if keep_lines and c == "\n" else " ")  # a quoted newline does not end the command
        else:
            if c == "\\":
                out.append("%\n" if s[i + 1:i + 2] == "\n" else "%%")
                i += 2
                continue
            if c == "#" and (i == 0 or s[i - 1] in " \t\n;"):
                while i < n and s[i] != "\n":
                    i += 1
                continue
            if s.startswith("$((", i) or (s.startswith("((", i) and (i == 0 or s[i - 1] in " \t\n;")):  # arithmetic
                d, j = 0, i + 1
                while j < n:
                    d += {"(": 1, ")": -1}.get(s[j], 0)
                    j += 1
                    if d == 0:
                        break
                out.append(" " * (j - i))
                i = j
                continue
            if s.startswith("$(", i):
                state.append("$(")
                out.append("$(")
                i += 2
                continue
            if c == "'":
                state.append("'")
                out.append(" % ")
            elif c == '"':
                state.append('"')
                out.append(" % ")
            elif top == "$(" and c == "(":
                depth += 1
                out.append(c)
            elif top == "$(" and c == ")":
                if depth:
                    depth -= 1
                    out.append(c)
                else:
                    state.pop()
                    out.append(")%")  # what follows a substitution is still the same word
            else:
                out.append(c)
        i += 1
    return "".join(out)


def commands(text):
    """The words in command position."""
    found = []
    code = code_only(text)
    while True:  # parameter expansions, innermost first: ${x:-$(cmd)} keeps no command word, ${a[i]} none
        blanked = re.sub(r"\$\{[^{}]*\}", lambda m: " " * len(m.group(0)), code)
        if blanked == code:
            break
        code = blanked
    # `{name}<` and `{name}>` have bash pick the redirection's number and keep it in a variable: a group's `{` stands alone
    code = re.sub(r"\{[A-Za-z_]\w*\}(?=[<>])", lambda m: " " * len(m.group(0)), code)
    # [[ ... ]] holds a test (a =~ regex may look like code), not commands
    code = re.sub(r"\[\[.*?\]\](?=\s|$|;|&|\|)", " % ", code)
    # an array literal's elements are words, not commands: a=(x y), a+=(z)
    code = re.sub(r"\b[A-Za-z_]\w*\+?=\([^()]*\)", lambda m: " " * len(m.group(0)), code)
    # a case label at the start of its line or after `in` / `;;`: `land)`, `--no-start|-n)`, `*)`
    code = re.sub(r"(?m)(?:^|\bin\b|;;&?|;&)[ \t]*\(?[^\s()|;]+(?:[ \t]*\|[ \t]*[^\s()|;]+)*[ \t]*\)",
                  lambda m: " " * len(m.group(0)), code)
    for seg in SEPARATORS.split(code.replace("\n", ";")):
        words = seg.split()
        # A case label (`land)`) was split off at its `)`; its pattern words are not commands.
        k = 0
        while k < len(words):
            w = words[k]
            if w in KEYWORDS:
                if w in ("for", "select", "case", "[[", "function"):
                    break
                k += 1
                if w == "time" and k < len(words) and words[k] == "-p":
                    k += 1
                continue
            if w in BUILTINS and w not in ("command", "exec"):
                break
            if w == "command" and k + 1 < len(words) and words[k + 1] in ("-v", "-V"):
                break  # a lookup (`command -v x`) runs nothing: a probe, read by probed()
            if "=" in w and re.match(r"^[A-Za-z_]\w*\+?=", w):
                k += 1
                # a quoted value (`TMPDIR="$sc" timeout 300 strace …`) is the assignment's, not a command
                if w.endswith("=") and k < len(words) and words[k] == "%":
                    k += 1
                continue
            if re.match(r"^/(usr/)?s?bin/[\w.+-]+$", w):  # an absolute program path, e.g. /usr/bin/time
                found.append(w)
                break
            if not NAME.match(w):
                break
            found.append(w)
            if w not in WRAPPERS:
                break
            k += 1
            # skip the wrapper's options and option arguments
            while k < len(words) and (words[k].startswith("-") or re.match(r"^[A-Za-z_]\w*=", words[k])
                                      or (w == "env" and words[k - 1] in ("-u", "-C", "--unset", "--chdir"))
                                      or (w == "timeout" and re.match(r"^[\d.]+[smhd]?$", words[k]))
                                      or (w == "flock" and ("/" in words[k] or "$" in words[k] or words[k].isdigit()))
                                      or (w == "setarch" and re.match(r"^(x86_64|i[36]86|linux\d*)$", words[k]))
                                      or (w == "nice" and re.match(r"^-?\d+$", words[k]))):
                prev = words[k]
                k += 1
                if w == "xargs" and prev in ("-n", "-P", "-I", "-L", "-d", "-s") and k < len(words):
                    k += 1
                if w == "nice" and prev == "-n" and k < len(words):
                    k += 1
                if w == "timeout" and prev in ("-k", "-s", "--signal", "--kill-after") and k < len(words):
                    k += 1
    return found


def gh_calls(text, python=False):
    """{(command, what)} for each `gh` command TEXT gives: `what` is "" (the command itself), a
    flag, or `json:<field>` for each field of its --json. A part that is not written out (a
    variable, a quoted expression) is `?` where it is the command or the field list."""
    segments = []
    if python:  # the argument list of a call: ["gh", "issue", "view", str(n), "--json", "state"]
        for node in ast.walk(ast.parse(text)):
            if isinstance(node, ast.List) and node.elts and isinstance(node.elts[0], ast.Constant) and node.elts[0].value == "gh":
                segments.append([e.value if isinstance(e, ast.Constant) and isinstance(e.value, str) and e.value else "%"
                                 for e in node.elts])
    else:
        code = code_of(text)
        # A parameter expansion and a substitution are one argument of the command they are in; what a
        # substitution runs is a command line of its own. Innermost first.
        while True:
            code, n = re.subn(r"\$\{[^{}]*\}", "%", code)
            if not n:
                break
        lines = []
        while True:
            m = re.search(r"\$?\(([^()]*)\)", code)
            if not m:
                break
            lines.append(m.group(1))
            code = code[:m.start()] + "%" + code[m.end():]
        for line in lines + [code]:
            for seg in re.split(r"\|\||&&|\||;|`|\n|(?<![<>])&(?![>\d])", line):
                words = [w for w in re.split(r"[\s(){}]+", seg) if w]
                if "gh" in words:
                    segments.append(words[words.index("gh"):])
    out = set()
    for words in segments:
        path = []
        for w in words[1:]:
            if not re.match(r"^[a-z][a-z-]*$", w) or len(path) == (1 if path[:1] == ["api"] else 2):
                break
            path.append(w)
        if not path:
            if len(words) > 1 and words[1].startswith(("%", "$")):
                out.add(("?", ""))
            continue  # `gh --version`; `command -v gh`
        command = " ".join(path)
        out.add((command, ""))
        for k, w in enumerate(words):
            if not re.match(r"^--?[A-Za-z]", w):
                continue
            flag, eq, value = w.partition("=")
            out.add((command, flag if flag.startswith("--") else flag[:2]))
            if flag == "--json":
                fields = value if eq else (words[k + 1] if k + 1 < len(words) else "?")
                for f in fields.split(",") if re.match(r"^[A-Za-z][\w,]*$", fields) else ["?"]:
                    if f:
                        out.add((command, f"json:{f}"))
    return out


def functions(text):
    return set(re.findall(r"(?m)^\s*(?:function\s+)?([A-Za-z_][\w-]*)\s*\(\)", text)) | \
        set(re.findall(r"(?m)^\s*function\s+([A-Za-z_][\w-]*)", text))


def split_functions(text):
    """(top-level text, [(name, body)]) of a shell script: a function runs from a column-0
    `name() {` to the next column-0 `}` (`name() (` to the next column-0 `)`), or is the rest of a one-line `name() { ...; }`. The
    boundaries are found in the code alone: a `}` or `function f(` inside quotes or a
    here-document (an awk or Python program) is not one."""
    lines, masked = text.split("\n"), code_only(text, keep_lines=True).split("\n")
    assert len(lines) == len(masked), "code_only(keep_lines=True) must keep the line count"
    top, funcs, cur = [], [], None
    for line, code in zip(lines, masked):
        if cur is None:
            m = re.match(r"^(?:function\s+)?([A-Za-z_][\w-]*)\s*\(\)\s*(.*)$", code) \
                or re.match(r"^function\s+([A-Za-z_][\w-]*)\s*(.*)$", code)
            if m and "{" in m.group(2) and re.search(r"\}\s*$", m.group(2)):
                funcs.append((m.group(1), line[line.index("{") + 1:]))
            elif m:
                opener = m.group(2).strip()[:1]  # `{`, or `(` for a subshell body; on the next line if empty
                cur = (m.group(1), [line[line.index(opener) + 1:] if opener else ""], opener)
            else:
                top.append(line)
        elif not cur[2] and code.strip()[:1] in ("{", "("):
            cur = (cur[0], cur[1], code.strip()[:1])
        elif re.match(r"^\}" if cur[2] != "(" else r"^\)", code):
            funcs.append((cur[0], "\n".join(cur[1])))
            cur = None
        else:
            cur[1].append(line)
    if cur:
        funcs.append((cur[0], "\n".join(cur[1])))
    return "\n".join(top), funcs


def narrow(top, args):
    """TOP with its column-0 `case "$1"` dispatch reduced to the arms ARGS select (args None: all)."""
    m = re.search(r'(?m)^case\s+"?\$\{?1\b[^\s"]*"?\s+in\s*$', top)
    if args is None or not m:
        return top
    end = re.search(r"(?m)^esac\b", top[m.end():])
    if not end:
        return top
    arms, cur = [], None
    for line in top[m.end():m.end() + end.start()].split("\n"):
        if cur is None:
            a = re.match(r"^\s*\(?([^()\s][^()]*?)\)\s?(.*)$", line)
            if not a:
                continue
            cur = ([q.strip().strip("\"'") for q in a.group(1).split("|")], [a.group(2)])
        else:
            cur[1].append(line)
        if ";;" in cur[1][-1]:
            cur[1][-1] = cur[1][-1].split(";;")[0]
            arms.append(cur)
            cur = None
    keep = set()
    for arg in args:
        for k, (pats, _) in enumerate(arms):
            if any(fnmatch.fnmatchcase(arg, q) for q in pats):
                keep.add(k)
                break
    kept = "\n".join("\n".join(arms[k][1]) for k in sorted(keep))
    return top[:m.start()] + kept + top[m.end() + end.end():]


def without_data(text):
    """Shell TEXT without comments, single-quoted strings and here-document bodies; double-quoted
    text, where paths are, is kept."""
    lines, heredoc = [], None
    for line in text.split("\n"):
        if heredoc:
            if line.strip() == heredoc:
                heredoc = None
            lines.append("")
            continue
        m = re.search(r"<<-?\s*['\"]?(\w+)['\"]?", line)
        if m and "<<<" not in line:
            heredoc = m.group(1)
        lines.append(line)
    s, out, i, state = "\n".join(lines), [], 0, None
    while i < len(s):
        c = s[i]
        if state == "'":
            if c == "'":
                state = None
                out.append("'")
            i += 1
            continue
        if c == "\\":
            out.append(s[i:i + 2])
            i += 2
            continue
        if state == '"':
            if c == '"':
                state = None
        elif c == "'":
            state = "'"
            out.append("'")
            i += 1
            continue
        elif c == '"':
            state = '"'
        elif c == "#" and (i == 0 or s[i - 1] in " \t\n;"):
            while i < len(s) and s[i] != "\n":
                i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out)


def script_refs(text, here, python=False):
    """{script: (set of its literal first arguments, None for none; sourced?)} for each repository
    script TEXT runs or sources (`.`/`source`, whose functions TEXT can then call). A path in a comment, or in single quotes (a pathspec 'tools/*.sh', a pattern), is
    not one; a script named relative to HERE's directory (`$(dirname "$0")/x.sh`) is."""
    refs = {}
    text = re.sub(r"(?m)^\s*#.*$", "", text) if python else without_data(text)
    found = [(m, os.path.join(REPO, m.group(1))) for m in SCRIPT_REF.finditer(text)]
    found += [(m, os.path.join(REPO, os.path.dirname(here), m.group(1)))
              for m in re.finditer(r"(?<=/)([\w-][\w.-]*\.(?:sh|py))\b", text)
              if not re.search(r"(?:\.github|tools|bin|test)/$", text[:m.start()])]
    for m, full in found:
        after = re.match(r"[\"']?[ \t]+([A-Za-z0-9_][\w-]*|--?[\w-]+)(?=[\s;)&|\"']|$)", text[m.end():])
        arg = after.group(1) if after else None
        line_start = text.rfind("\n", 0, m.start()) + 1
        sourced = bool(re.search(r"(?:^|[;&|{(]\s*)(?:\.|source)\s+\S*$", text[line_start:m.start()].lstrip()))
        for path in glob.glob(full) if "*" in full else [full]:
            if os.path.isfile(path):
                rel = os.path.relpath(path, REPO)
                args, src = refs.get(rel, (set(), False))
                refs[rel] = (args | {arg}, src or sourced)
    return refs


LOOKUP = r"(?:command\s+-[vV]|type\s+-[Pp]|hash|which)\s+[\"']?{}(?![\w.+-])[\"']?"


@functools.lru_cache(maxsize=None)
def code_of(text):
    return code_only(text)


# DEBT(runner-image-probe-per-file): a probe is decided per file, not per use — one lookup in a
# condition makes every use of the program in that file report-only, so a use elsewhere in the
# file whose absence stops the job passes check_image.sh. Closing it: attribute each use to the
# lookup that guards it (the branch it is in, or the variable the lookup sets), which needs the
# scripts parsed as shell rather than scanned.
def probed(w, text):
    """Does TEXT look W up before running it, and skip what needs it when W is absent? A lookup
    followed by `||` (`command -v clang >/dev/null || fail "…"`) asserts W instead: the script
    stops without it, so a file holding one runs W unprobed whatever else it looks up."""
    code = code_of(text)
    ends = [code[m.end():].lstrip(" \t") for m in re.finditer(LOOKUP.format(re.escape(w)), code)]
    # past the lookup's own redirections, to the operator that follows it
    ends = [re.sub(r"^(?:\d*[<>]&?\s*\S+\s*)*", "", e) for e in ends]
    return bool(ends) and not any(e.startswith("||") for e in ends)


def in_install_order(text, installed):
    """TEXT, a step's run block, cut after each line that runs `apt-get install`: (segment, the
    packages installed before it) per segment. INSTALLED holds what the job's earlier steps
    installed and gains this step's installs, so a use before the install — the install line
    itself included — counts nothing it installs."""
    out, cur = [], []
    lines = text.split("\n")
    i = 0
    while i < len(lines):
        logical = [lines[i]]
        while logical[-1].endswith("\\") and i + 1 < len(lines):
            i += 1
            logical.append(lines[i])
        i += 1
        cur += logical
        pkgs = apt_packages(" ".join(l.rstrip("\\") for l in logical))
        if pkgs:
            out.append(("\n".join(cur), list(installed)))
            installed += pkgs
            cur = []
    if cur:
        out.append(("\n".join(cur), list(installed)))
    return out


def apt_packages(text):
    """The packages an `apt-get install` in TEXT installs."""
    pkgs = []
    for m in re.finditer(r"apt-get\s+install\b([^\n;&|>]*)", text):
        pkgs += [w for w in m.group(1).split() if not w.startswith("-")]
    return pkgs


def main():
    """Scan what runs, to a fixpoint: the jobs' run text; each script they run, entered at its
    top level (only the `case $1` arms its callers' literal arguments select, when every caller
    passes one); each function a scanned text names, where that text can see it — its own file
    and the files it sources, transitively."""
    args = {}       # script -> set of literal first arguments; None among them: the whole script
    callers = {}    # script -> {(where, a literal first argument or None)}
    files = {}      # script -> (whole text, top-level text, {name: [body]})
    sources = {}    # file or job -> scripts it sources
    uses = {}       # program -> {(where, probed, packages its job installs)}
    calls = {}      # where -> names in command position in it
    local = {}      # where -> functions its own text defines at any depth
    named = {}      # where -> every word in its code (a function passed as an argument is reached)
    done = set()    # (where, text) already scanned

    def scan(text, where, probe_text, pkgs, here):
        if (where, text) in done:
            return
        done.add((where, text))
        if where.endswith(".py"):
            words = re.findall(r"subprocess\.\w+\(\s*\[\s*[\"']([\w.+-]+)[\"']", text)
        else:
            words = commands(text)
            # a variable that holds a command line is run by what reads it: git runs GIT_SSH_COMMAND,
            # a build runs CC — its value's first word is a program as much as a word in command position
            words += re.findall(r"(?<![\w$])(?:export\s+)?(?:\w+_COMMAND|GIT_SSH|(?:\w+_)?CC|CXX)=[\"']?([A-Za-z_][\w.+-]*)(?=[\s\"';]|$)",
                                without_data(text) + "\n" + "\n".join(re.findall(r"'([^']*)'", text)))
        for w in words:
            calls.setdefault(where, {}).setdefault(w, set()).add((probe_text, tuple(pkgs)))
        # a function named anywhere is reached: `check_phase "x" fn`, `trap fn EXIT` pass it as a word
        named.setdefault(where, set()).update(re.findall(r"[A-Za-z_][\w-]*", text if where.endswith(".py") else code_only(text)))
        for path, (a, src) in script_refs(text, here, python=where.endswith(".py")).items():
            args.setdefault(path, set()).update(a)
            callers.setdefault(path, set()).update((where, x) for x in a)
            if src:
                sources.setdefault(where, set()).add(path)

    def scope(where):
        seen, todo = set(), [where]
        while todo:
            w = todo.pop()
            if w not in seen:
                seen.add(w)
                todo += sorted(sources.get(w, ()))
        return seen

    jobs = run_blocks_of_workflows()
    installed = {}  # job -> the packages its steps so far install
    for text, job, job_text in jobs:
        local[job] = functions(job_text)
        for segment, pkgs in in_install_order(text, installed.setdefault(job, [])):
            scan(segment, job, job_text, pkgs, "x")
    while True:
        before = len(done)
        for path in sorted(args):
            if path not in files:
                whole = open(os.path.join(REPO, path), errors="replace").read()
                top, fs = (whole, []) if path.endswith(".py") else split_functions(whole)
                table = {}
                for name, body in fs:
                    table.setdefault(name, []).append(body)
                files[path] = (whole, top, table)
                local[path] = set() if path.endswith(".py") else functions(whole)
            whole, top, _ = files[path]
            a = args[path]
            scan(narrow(top, None if None in a else a), path, whole, [], path)
        for where in sorted(named):
            for f in sorted(scope(where)):
                if f in files:
                    for name in sorted(named[where] & set(files[f][2])):
                        for body in files[f][2][name]:
                            scan(body, f, files[f][0], [], f)
        if len(done) == before:
            break

    if GH:
        found = {}
        # A Python report tool that the jobs run only as `--self-test` asks GitHub nothing there. Its
        # usage text names itself, and one such tool may name another: neither is a job running it.
        tested = {p for p in callers if p.endswith(".py")}
        while True:
            run = {p for p in tested if any(x != "--self-test" and c != p and c not in tested for c, x in callers[p])}
            if not run:
                break
            tested -= run
        for where, text in done:
            if where in tested:
                continue
            for call in gh_calls(text, python=where.endswith(".py")):
                found.setdefault(call, set()).add(where)
        for (command, what), where in sorted(found.items()):
            print(f"{command}\t{what}\t{' '.join(sorted(where))}")
        return

    for where, names in calls.items():
        visible = set()
        for f in scope(where):
            visible |= local.get(f, set())
        for w, variants in names.items():
            if w in visible or w in SHELL_WORDS:
                continue
            for probe_text, pkgs in variants:
                uses.setdefault(w, set()).add((where, probed(w, probe_text), pkgs))
    for w in sorted(uses):
        where = sorted({u[0] for u in uses[w]})
        unprobed = [u for u in uses[w] if not u[1]]
        if not unprobed:
            kind = "probed"
        elif all(u[2] for u in unprobed):
            kind = "job:" + ",".join(sorted({p for u in unprobed for p in u[2]}))
        else:
            kind = "required"
        print(f"{w}\t{kind}\t{' '.join(where)}")


main()
