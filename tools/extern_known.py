#!/usr/bin/env python3
"""THE NAMES A PROGRAM'S C HEADER MAY NOT WRITE, WITH THE SUM OF THEIR SOURCE — DERIVED.

WHY. A program that binds a C header of its own is asked whether the header writes a
name the runtime keeps (E_EXTERN_STD_PRIVATE). Those names are in the texts of
std/*.blz and lib/*.h, a megabyte that each compile of such a program read as tokens.
What those texts say of a name is a function of them, so src/extern_known.blz holds it
for the texts the compiler is built beside.

What it doesn't hold is an answer of the compiler's: which functions of std/ are of the
runtime's C (CodeGen_is_ffi_builtin, src/ffi_registry.blz). The table has every function
std/ declares without `pub`, and marks each name of lib/ that std/ declares `pub`; the
compiler that takes it asks its own registry of those (Extern_names, Extern_is_runtimes).
So the sum is of all that the table was made of.

A STALE TABLE COSTS TIME AND NO ANSWER. The compiler sums the texts it finds
(Extern_sum) and takes the table only where the sum is the table's own; over any other
text it reads the names itself (Extern_names_read), as it did before there was a table.
So the table is never asked about a text it wasn't made of, and what is left to hold is
that it is right for its own: this script is a second reader of what
src/extern_header.blz reads, and test/api_test_extern_known.sh fails when the two give
different names for std/ and lib/ as they are.

Usage:
  tools/extern_known.py [repo-root]           write src/extern_known.blz
  tools/extern_known.py --check [repo-root]   exit 1 when the file is stale
  tools/extern_known.py --list [repo-root]    print the sum and the names
"""
import collections
import glob
import os
import re
import sys

from std_known import key_hash

BUCKETS = 64


def texts(repo, pattern):
    return sorted(glob.glob(os.path.join(glob.escape(repo), pattern)))


def L1(path):
    with open(path, encoding='latin-1', newline='') as f:
        return f.read()


BLZ = re.compile(r'(?P<skip>[ \t\r\n]+|//[^\n]*)|(?P<str>f?"(?:\\.|[^"\\\n])*"?|\'(?:\\.|[^\'\\\n])*\'?)|(?P<word>[A-Za-z_][A-Za-z0-9_]*)|(?P<other>.)', re.S)
def std_names(repo):
    """The functions std/ declares `pub`, and those it declares without it alone."""
    public = set(); private = set()
    for f in texts(repo, 'std/*.blz'):
        p2 = p1 = ''
        for m in BLZ.finditer(L1(f)):
            if m['skip']: continue
            t = m['word'] or '\0'
            if p1 == 'fn' and m['word']: (public if p2 == 'pub' else private).add(t)
            p2, p1 = p1, t
    return public, private - public

C = re.compile(r'(?P<line>\n)|(?P<blank>[ \t\r\f\v]+)|(?P<comment>//[^\n]*|/\*.*?(?:\*/|\Z))|(?P<quoted>"(?:\\[^\n]|[^"\\\n])*"?|\'(?:\\[^\n]|[^\'\\\n])*\'?)|(?P<number>[0-9][0-9A-Za-z_$\x80-\xff]*)|(?P<word>[A-Za-z_$\x80-\xff][0-9A-Za-z_$\x80-\xff]*)|(?P<mark>.)', re.S)
def lib_names(path, defined, public):
    src = re.sub(r'\\\r?\n', '', L1(path))            # C joins the lines first
    toks = [(m.lastgroup, m[0]) for m in C.finditer(src) if m.lastgroup != 'blank']
    found = []; none = ('end', ''); p1 = p2 = p3 = none; braces = parens = 0; init = enumerators = declares = False; here = []; line_start = True; i = 0
    is_ = lambda t, c: t == ('mark', c); word = lambda t, w: t == ('word', w)
    while i < len(toks):
        t = toks[i]; i += 1
        if t[0] == 'line': line_start = True; here = []; continue
        if t[0] == 'comment':
            if 'blitz:public' in t[1]: public.update(here)
            elif 'blitz:libc' in t[1] and here: del found[-len(here):]; here = []        # the platform's
            if '\n' in t[1]: here = []
            continue
        name = ''
        if line_start and is_(t, '#'):
            if i < len(toks) and word(toks[i], 'define') and i + 1 < len(toks): name = toks[i + 1][1] if toks[i + 1][0] in ('word', 'number') else ''
            while i < len(toks) and toks[i][0] not in ('line', 'comment'): i += 1
        elif word(t, '__attribute__'):
            depth = 0
            while i < len(toks):
                u = toks[i]; i += 1; depth += is_(u, '(') - is_(u, ')')
                if u[0] == 'line': here = []
                elif depth == 0: break
            continue
        else:
            if word(t, '__BLZ_INIT'): t = ('mark', '=')        # `int n __BLZ_INIT(0);` is `int n = 0;`
            if p1[0] == 'word' and t[0] == 'mark':
                c = t[1]; typed = p2[0] == 'word' or is_(p2, '*'); after = lambda s: p2[0] == 'mark' and p2[1] in s
                if enumerators and braces == 1 and parens == 0: name = p1[1] if c in ',=}' and after('{,') else ''
                elif braces or init or declares: pass
                elif parens == 1: name = p1[1] if c == ')' and is_(p2, '*') and is_(p3, '(') else ''
                elif parens: pass
                elif c == '(': name = p1[1] if typed else ''
                elif c in ';,=[': name = p1[1] if typed or after(',}') else ''
                elif c == '{': name = p1[1] if p2[0] == 'word' and p2[1] in ('struct', 'union', 'enum') else ''
            top = braces == 0 and parens == 0
            if is_(t, '('): parens += 1
            elif is_(t, ')'): parens -= 1
            elif is_(t, '{'):
                if braces == 0 and (word(p1, 'enum') or word(p2, 'enum')): enumerators = True
                braces += 1
            elif is_(t, '}'):
                braces -= 1
                if braces == 0: enumerators = False
            elif top and is_(t, '='): init = True
            elif top and is_(t, ','): init = False
            elif top and is_(t, ';'): init = declares = False
            elif top and word(t, 'extern'): declares = True
            p3, p2, p1 = p2, p1, t
        line_start = False
        if name: here.append(name); found.append(name)
    if braces or parens: sys.exit(f'extern_known: {path}: its braces do not balance')
    defined.update(found)


def names(repo):
    """The functions std/ declares without `pub`; each name lib/ defines, with its number in ExternKnown_own."""
    std_public, private = std_names(repo)
    defined = set(); public = set()
    for path in texts(repo, 'lib/*.h'):
        lib_names(path, defined, public)
    own = {n: 3 if n in public else 2 if n in std_public else 1 for n in sorted(defined)}
    if len(private) < 10 or len(own) < 500:
        sys.exit(f"extern_known: {len(private)} private names and {len(own)} of lib/: the reading broke")
    return sorted(private), own


def spelled(name):
    """A name as its file has it: the readers take a character for each byte, as the compiler does."""
    return name.encode('latin-1').decode()


def text_sum(repo):
    """Extern_sum (src/extern_header.blz)."""
    total = 0
    for pattern, times in (('std/*.blz', 1), ('lib/*.h', 3)):
        for path in texts(repo, pattern):
            with open(path, 'rb') as f:
                total += times * key_hash(f.read())
    return (total + (1 << 63)) % (1 << 64) - (1 << 63)


def source(repo):
    private, own = names(repo)
    by = collections.defaultdict(list)
    for n in own:
        by[(ord(n[0]) * 58 + ord(n[-1]) * 61 + len(n)) % BUCKETS].append(n)
    out = ["// GENERATED by tools/extern_known.py — do not edit by hand; run the script.", "",
           "// Extern_sum of the std/ and lib/ these names were read from.",
           f"pub const EXTERN_KNOWN_SUM: i64 = {text_sum(repo)}", "",
           "@doc(", '    purpose: "The functions std/ declares without `pub`, in name order."',
           '    why: "What Extern_ffi_names reads from std/, for the texts EXTERN_KNOWN_SUM is of, before it asks which are FFI builtins: the caller compares the sums, and asks that."', ")",
           "pub fn ExternKnown_private(arena: *Arena) -> Vec<string>",
           f"    mut names: Vec<string> = Vec.new(arena, {len(private)})"]
    out += [f'    names.push("{spelled(n)}")' for n in private]
    out += ["    return names", "end", "",
            "@doc(", '    purpose: "Does lib/ define @field(name) at file scope: 0 no, 1 yes, 2 yes and std/ declares a function of that name `pub`, 3 yes and it is marked `blitz:public`?"',
            '    why: "What Extern_lib_names reads from lib/, for the texts EXTERN_KNOWN_SUM is of; asked of code, so no table is made in a compile."', ")",
            "pub fn ExternKnown_own(name: string) -> i64",
            "    if name.length == 0 return 0 end",
            "    const first: i64 = name[0]",
            "    const last: i64 = name[name.length - 1]",
            f"    match (first * 58 + last * 61 + name.length) % {BUCKETS}"]
    out += [f"        case {b} => return ExternKnown_own_{b}(name)" for b in sorted(by)]
    out += ["        case _ => return 0", "    end", "end"]
    for b in sorted(by):
        out += ["", f"fn ExternKnown_own_{b}(name: string) -> i64", "    match name"]
        out += [f'        case "{spelled(n)}" => return {own[n]}' for n in by[b]]
        out += ["        case _ => return 0", "    end", "end"]
    return "\n".join(out) + "\n"


def main(argv):
    mode = argv.pop(0) if argv[:1] in (["--check"], ["--list"]) else ""
    repo = argv[0] if argv else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if mode == "--list":
        private, own = names(repo)
        print("\n".join([str(text_sum(repo))] + [f"private {spelled(n)}" for n in private] + [f"own {spelled(n)}" + ("", ", pub in std/", ", public")[own[n] - 1] for n in own]))
        return 0
    path = os.path.join(repo, "src", "extern_known.blz")
    text = source(repo)
    try:
        with open(path, encoding="utf-8") as f:
            now = f.read()
    except FileNotFoundError:
        now = ""
    if mode == "--check":
        if now != text:
            print("src/extern_known.blz is stale: a file of std/ or lib/ changed, and each compile of a program that binds a C header reads their names again until the table is made anew. Run tools/extern_known.py.", file=sys.stderr)
            return 1
        return 0
    if now != text:
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
