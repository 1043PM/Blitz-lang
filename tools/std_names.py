#!/usr/bin/env python3
"""A FROZEN LINE TAKES NO NAME FROM A PROGRAM.

WHY. A name that std/ or lib/ binds can be one that a program already has for a declaration of its own, and that
program is then refused: a C function bound in std/ takes its name from every program (E_FFI_REDECL), and so does any
other that lib/ defines (T046). Neither is `pub`, so std/surface.txt doesn't show it (#2209).

WHAT. The baseline is the source at the line's first tag, which doesn't move; nothing is stored for it. A candidate is
  - a word that a file of src/ writes as a whole literal and didn't write at the tag: every table that takes a name is
    one (the bound names, the compiler's own, the C environment, the keywords), and so is the next one;
  - a declaration of std/ that isn't `pub`, or is in a module that the tag doesn't have;
  - each `pub` one of a module that the prelude has now and hadn't;
  - what the compiler makes for a type of std/: its `alloc` and its derivers' functions.
Those that the tag refused already are left out: they are in one of its tables (TAKEN), or `pub` in its prelude.
(A new `pub` name in a module that the tag has is an entry of std/surface.txt, and tools/std_surface.sh tells it.)

Whether a program can still have the name is not worked out here, but asked of the compiler: programs that declare the
candidates, as a function, a struct, a constant and a local one, are compiled, what a diagnostic's line declares is
asked by itself, and what is left is compiled again until the compiler accepts it. So each name was accepted or told, but
for one that is refused as a name that no program can write (E_RESERVED_NAME): that is where a new one belongs.

WHAT IT CAN'T FIND: a name that the tag took for one kind of declaration and that is taken for another now, and a
table of taken names that is new and holds a word that a table of TAKEN had at the tag.

Usage:
  tools/std_names.py <repo> <compiler> <tag>      exit 1 when a name is taken that wasn't
"""
import glob
import os
import re
import subprocess
import sys
import tempfile

TAKEN = ["src/lexer.blz", "src/ffi_registry.blz", "src/intrinsics.blz", "src/c_env.blz", "src/extern_known.blz", "src/tc_cnames.blz"]
PRELUDE = "src/prelude.blz"
WORD = re.compile(r'"([A-Za-z_][A-Za-z0-9_]*)"')
DECL = re.compile(r"^(pub )?(?:generic )?(?!import |test |end\b)([a-z]+) ([A-Za-z_]\w*)", re.M)
# How a program declares each name, one line for each: {n} is the name.
FORMS = {
    "function": ("fn {n}(a: i64) -> i64 return a end\n", "fn main()\nend\n"),
    "struct": ("struct {n} x: i64 end\n", "fn main()\nend\n"),
    "constant": ("const {n}: i64 = 5\n", "fn main()\nend\n"),
    "local constant": ("    const {n}: i64 = 5\n", None),
}
FREE = ["Zz_isFree", "ZzIsFree", "zz_isFree", "ZZ_IS_FREE"]


def code(text):
    """@text without its comments."""
    return re.sub(r'("(?:[^"\\\n]|\\.)*")|//[^\n]*', lambda m: m.group(1) or "", text)


def at_tag(repo, tag):
    """{path: text} of src/ and std/ at @tag."""
    names = subprocess.run(["git", "-C", repo, "ls-tree", "-r", "--name-only", tag, "src/", "std/"], capture_output=True, text=True, check=True).stdout.split("\n")
    names = [n for n in names if n.endswith(".blz") and not n.endswith("_test.blz")]
    out, ask = {}, "".join(f"{tag}:{n}\n" for n in names)
    raw = subprocess.run(["git", "-C", repo, "cat-file", "--batch"], input=ask.encode(), capture_output=True, check=True).stdout
    for n in names:
        head, raw = raw.split(b"\n", 1)
        size = int(head.split()[-1])
        out[n], raw = code(raw[:size].decode()), raw[size + 1:]
    return out


def in_tree(repo):
    out = {}
    for d in ("src", "std"):
        for p in glob.glob(os.path.join(glob.escape(repo), d, "*.blz")):
            if not p.endswith("_test.blz"):
                with open(p, encoding="utf-8") as f:
                    out[f"{d}/{os.path.basename(p)}"] = code(f.read())
    return out


def words(files, path):
    return set(WORD.findall(files.get(path, "")))


def prelude(files):
    return set(re.findall(r'"(std/\w+\.blz)"', files.get(PRELUDE, "")))


def generated(text):
    """The functions that the compiler makes for the types that @text declares."""
    out = {f"{n}_alloc" for _, kind, n in DECL.findall(text) if kind in ("struct", "resource")}
    for derivers, n in re.findall(r"@derive\(([^)]*)\)[^\n]*\n(?:@[^\n]*\n)*(?:pub )?(?:generic )?[a-z]+ (\w+)", text):
        out |= {f"{n}_{d.strip().lower()}" for d in derivers.split(",")}
    return out


def candidates(was, now):
    """{name: where it is new} of what may have been taken since @was."""
    out = {}
    for path in sorted(now, reverse=True):   # (std/ first: it says where the declaration is.)
        if path.startswith("src/"):
            for w in words(now, path) - words(was, path):
                out.setdefault(w, path)
            continue
        before = {n for _, _, n in DECL.findall(was.get(path, ""))}
        for pub, _, n in DECL.findall(now[path]):
            if n not in before or (pub and path in prelude(now) - prelude(was)):
                out.setdefault(n, path)
        for n in generated(now[path]) - generated(was.get(path, "")):
            out.setdefault(n, path)
    gone = set().union(*(words(was, p) for p in TAKEN))
    for path in prelude(was):
        gone |= {n for pub, _, n in DECL.findall(was.get(path, "")) if pub} | generated(was.get(path, ""))
    # The surface's to tell: its module had an entry.
    told = {n for path in now if any(pub for pub, _, _ in DECL.findall(was.get(path, ""))) and path.startswith("std/") for pub, _, n in DECL.findall(now[path])
            if pub and n not in {m for _, _, m in DECL.findall(was[path])}}
    own = set(re.findall(r"\w+", "".join(a + (b or "") for a, b in FORMS.values())))
    return {n: p for n, p in out.items() if n not in gone and n not in told and n not in own}


def compiled(repo, blitzc, names, form):
    """None when a program that declares @names as a @form is accepted; else {name: what a line of its says}."""
    line, rest = FORMS[form]
    with tempfile.TemporaryDirectory(prefix="blitz_std_names.") as tmp:
        src = os.path.join(tmp, "names.blz")
        with open(src, "w", encoding="utf-8") as f:
            f.write(("" if rest else "fn main()\n") + "".join(line.format(n=n) for n in names) + (rest or "end\n"))
        r = subprocess.run([blitzc, "run", src, os.path.join(tmp, "names.c")], env={**os.environ, "BLITZ_HOME": repo}, cwd=tmp, capture_output=True, text=True, errors="replace")
    if r.returncode == 0:
        return None
    hit = {}
    for no, text in re.findall(r"names\.blz:(\d+): ([^\n]*)", r.stdout + r.stderr):
        i = int(no) - (1 if rest else 2)
        if 0 <= i < len(names):
            hit.setdefault(names[i], text)
    return hit


def taken(repo, blitzc, names, form):
    """{name: the diagnostic} of the @names that a program can't declare as a @form."""
    # (A type's name begins with a capital, E_TYPE_NAME.)
    out, left = {}, sorted(n for n in names if form != "struct" or n[0].isupper())
    while left:
        hit = compiled(repo, blitzc, left, form)
        if hit is None:
            return out
        # A line can be told for what the one before it did to the reading, so each is asked by itself.
        # (Where none of them is refused so, all that are left are asked.)
        for ask in (sorted(hit), left):
            alone = {n: compiled(repo, blitzc, [n], form) for n in ask}
            alone = {n: h for n, h in alone.items() if h is not None}
            if alone:
                break
        if not alone:
            sys.exit(f"✗ std_names: a program with these {len(left)} names is refused as a whole, and with each alone it is not: {' '.join(left)[:400]}")
        # A name that no program can write is none that one had.
        out.update({n: h.get(n, "refused") for n, h in alone.items() if not h.get(n, "").startswith("E_RESERVED_NAME")})
        left = [n for n in left if n not in alone]
    return out


def main(argv):
    if len(argv) != 3:
        sys.exit(__doc__)
    repo, blitzc, tag = os.path.abspath(argv[0]), os.path.abspath(argv[1]), argv[2]
    names = candidates(at_tag(repo, tag), in_tree(repo))
    told = {}
    for form in FORMS if names else ():
        odd = taken(repo, blitzc, FREE, form)
        if odd:
            sys.exit(f"✗ std_names: a name that nothing has is refused as a {form}: {odd}")
        for n, text in taken(repo, blitzc, names, form).items():
            told.setdefault(n, []).append((form, text))
    for n in sorted(told):
        print(f"    taken: {n} (new in {names[n]})")
        print(f"        as a {', a '.join(f for f, _ in told[n])}: {told[n][0][1][:160]}")
    if not told:
        print(f"{len(names)} new names since {tag}, none taken from a program")
    return 1 if told else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
