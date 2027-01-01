#!/usr/bin/env python3
"""THE TEXT OF std/ THE COMPILER WAS BUILT BESIDE — DERIVED.

WHY. A program brings in whole files of std/ and calls a few of their functions
(src/tc_named.blz), so most of what the parser reads of them no later pass sees.
The parser leaves such a function's body unread until something names it
(Parser_leaveBody), which is right only for a text that is known: one with no
mistake in it to tell, and whose function ends at the next line that begins with
`end`. This script writes src/std_known.blz, the sums of the files that are so; a
file with any other bytes, a std/ being edited or one checked out with other line
ends, is read in full: slower, and never different.

WHAT. For each std/*.blz: String_keyHash of its bytes, when its text holds what the
parser takes from it. Every line that begins at the first column is blank, a
comment, the first line of a declaration, a clause of one, or the `end` of the last
one opened; a `@doc` is the lines from `@doc(` to `)`, each alone; a `generic` begins
its declaration; there is no `test` block; and no template binds a name that begins
with an uppercase letter, which a program's own type could collide with
(E_TYPE_VALUE_NAME, told before any body is walked). A file that isn't so fails here,
with its line.

THE DECLARATIONS. src/std_decls.blz says of each declaration of such a text where it
stands and which others its text names, so that the parser reads those alone that the
program reaches (src/std_unread.blz). A word names the declaration that has it for a name;
`T.m`, the one named `T_m`; `x.m`, every one a value's method `m` may be (`Vec_m`, `m_i64`);
and a word `T_m`, the type `T` too, one of whose members it may be. What a lowering names
that nobody writes is found in the source that emits it (lowered), and is reached by the
word that asks for that lowering (LOWERED): one that is under no word fails here.

Usage:
  tools/std_known.py [repo-root]           write src/std_known.blz and src/std_decls.blz
  tools/std_known.py --check [repo-root]   exit 1 when the file is stale
  tools/std_known.py --list [repo-root]    print each row: its number, its name, its file and line, the rows it names
"""
import glob
import os
import re
import sys

M = (1 << 64) - 1
OPENS = re.compile(r"(?:pub )?(?:(generic) )?(fn|struct|enum|union|machine|resource|protocol|compose|implement)\b")
LINE = re.compile(r"(?:$|//|import |const |pub const |@|allow |trace )")
INSIDE = re.compile(r"(?:$|//|require |ensure )")
# (`if const Error(e)` binds `e`: a name with a `(` after it is a pattern's, and so is `E.M`.)
NAMES = re.compile(r"\b(?:mut|const|for)\s+(?:mut\s+)?([A-Z]\w*)\b(?!\s*[(.])")


def key_hash(b):
    """std/string.blz, String_keyHash."""
    n = len(b)
    h = 0x9E3779B97F4A7C15 ^ n
    if n >= 8:
        parts = [b[i:i + 8] if i + 8 <= n else b[n - 8:] for i in range(0, n, 8)]
    elif n >= 4:
        parts = [b[:4] + b[-4:]]
    else:
        parts = [bytes([b[0], b[n // 2], b[-1]])] if n else []
    for w in parts:
        m = ((h ^ int.from_bytes(w, "little")) * 0xBF58476D1CE4E5B9) & M
        h = m ^ (m >> 31)
    h = ((h ^ (h >> 32)) * 0xD6E8FEB86659FD93) & M
    return (h ^ (h >> 29)) & 0x7FFFFFFFFFFFFFFF


# What a program writes that a lowering answers with functions of std/. "" is any program.
LOWERED = {
    "": ["String_eq", "String_keyHash"],
    'f"': ["StringBuilder_new", "StringBuilder_append", "StringBuilder_build", "StringBuilder_appendPadded", "String_fromInt"],
    "Show": ["StringBuilder_new", "StringBuilder_append", "StringBuilder_build", "String_fromInt"],
    "spawn": ["blitz_spawn"],
    "alloc": ["Arena_allocBytes"],
    "checked": ["NumberError"],
    "machine": ["MachineError"],
    "assert": ["AssertError"],
    "assertEq": ["AssertError"],
    "assertNe": ["AssertError"],
}
# The enums whose kinds emitted code fails with (ErrSets_made): each has a word above.
MADE = ("src/tc_error_sets.blz", re.compile(r'ErrSets_made\(w, "(\w+)"'))
EMITTERS = ["src/tc_emitted.blz", "src/typechecker.blz", "src/intrinsics.blz"]
EMITS = re.compile(r'TC_emit_calls?\(tc, \w+, "([\w,]+)"\)|_(?:RUNTIME|OP): string = "([\w,]+)"|callee: "(\w+)"')
DECL = re.compile(r"(?:pub )?(?:generic )?(fn|struct|enum|union|machine|resource|protocol|compose|implement|const) (\w+)")
TOKEN = re.compile(r'//[^\n]*|(f?)"((?:[^"\\\n]|\\.)*)"|[A-Za-z_]\w*|\?\.(?=\w)|\.\.|\.|\S')


def lowered(repo):
    """Every name of a function that the compiler calls and no program writes, from the source that emits the call."""
    out = set()
    for path in EMITTERS:
        with open(os.path.join(repo, path), encoding="utf-8") as f:
            for m in EMITS.finditer(f.read()):
                out |= set((m[1] or m[2] or m[3]).split(","))
    with open(os.path.join(repo, MADE[0]), encoding="utf-8") as f:
        made = set(MADE[1].findall(f.read()))
    if not made:
        raise SystemExit(f"tools/std_known.py: {MADE[0]} has no call of ErrSets_made to read an enum from")
    return out | made


def open_kinds(decls, faults):
    """{file: the enums that the sets of its functions' Results name}, as ErrSets_note_open reads them off every function."""
    enums, out = {d[1] for d in decls if re.search(r"(?m)^(?:pub )?enum ", d[4])}, {}
    for d in decls:
        head = re.search(r"(?m)^(?:pub )?(?:generic )?fn .*$", d[4])
        ret = re.search(r"-> Result<(.*)>(?: performs.*)?$", head[0].split("  //")[0].rstrip()) if head else None
        if not ret:
            continue
        depth = 0
        for i, c in enumerate(ret[1]):
            depth += (c in "<(") - (c in ">)")
            if c == "," and depth == 0:
                named = {k.strip().split(".")[0] for k in ret[1][i + 1:].split("|")}
                if not named <= enums:
                    faults.append(f"tools/std_known.py: the set of `{d[1]}` names {sorted(named - enums)}, no enum of std/")
                out.setdefault(d[0], set()).update(named)
                break
    return out


def helpers(repo):
    """The suffixes of the functions that every type may have, from the table the compiler asks for them (TC_helper_arity)."""
    with open(os.path.join(repo, "src/tc_generated.blz"), encoding="utf-8") as f:
        body = re.search(r"(?ms)^fn TC_helper_arity\(.*?^end$", f.read())
    return re.findall(r'"(_\w+)"', body[0]) if body else []


def releases(text):
    """(how many `@release(…)` the declaration has, [the type, or "", of each parameter that one names]): what makes a value of
    the type a handle (TC_release_fn_of). Read by token, as Parser_parseGrantAttr does: a mark may stand after another one."""
    toks = [m[0] for m in TOKEN.finditer(undocumented(text)) if not m[0].startswith("//")]
    marks, named, types = 0, [], {}
    fn = toks.index("fn") if "fn" in toks else len(toks)
    for i in range(1, fn):
        if toks[i - 1:i + 1] == ["@", "release"]:
            marks += 1
            named += [t for t in toks[i + 2:toks.index(")", i)] if t != ","]
    for i in range(fn, len(toks) - 2):
        if toks[i] == ")":
            break
        if toks[i] == ":":
            types.setdefault(toks[i - 1], toks[i + 2] if toks[i + 1] == "*" else toks[i + 1])
    return marks, [types.get(p, "") for p in named]


def taken_names(repo):
    """Every C name that std/ takes: what it declares, the members of its types, and the types' helpers."""
    out, suffixes = set(), helpers(repo)
    for _, name, _, _, text in table(repo)[2]:
        text = undocumented(text)
        out.add(name)
        if re.search(r"(?m)^(?:pub )?(?:struct|enum|union|machine) ", text):
            out |= {name + s for s in suffixes}
        if re.search(r"(?m)^(?:pub )?(?:enum|union|machine) ", text):
            out |= {f"{name}_{m}" for m in re.findall(r"(?m)^\s+(?:state )?([A-Z]\w*)", text)}
    return sorted(out)


def undocumented(text):
    """The text of a declaration without its `@doc`."""
    return re.sub(r"(?ms)^@doc\(\n.*?^\)\n", "", text)


def words(text):
    """What @text writes: {names} and {members of a value}, by the rule src/std_unread.blz has for a program's."""
    names, members = set(), set()
    before, last = "", ""          # the two tokens before
    for m in TOKEN.finditer(text):
        t = m[0]
        if t.startswith("//"):
            continue
        if m[2] is not None:
            if m[1]:
                names.add('f"')
                for part in re.findall(r"\{([^{}]*)\}", m[2]):
                    a, b = words(part)
                    names |= a
                    members |= b
            before, last = last, '"'
            continue
        if re.match(r"[A-Za-z_]", t):
            if last in (".", "?."):
                if before[:1].isupper():
                    names.add(before + "_" + t)
                else:
                    members.add(t)
            else:
                names.add(t)
                if t[0].isupper() and "_" in t:
                    names.add(t[:t.index("_")])
        before, last = last, t
    return names, members


def member_of(name):
    """What a value's method may be called for this declaration to be it."""
    out = {name}
    if "_" in name[1:]:
        out.add(name[name.index("_", 1) + 1:] if name[0].isupper() else name[:name.rindex("_")])
    return out


def declarations(rel, text, faults):
    """[(name, byte offset, line, text)] of every declaration, from the first line of what stands before it."""
    out, lines, at, start, i = [], text.split("\n"), 0, None, 0
    offs = []
    for l in lines:
        offs.append(at)
        at += len(l.encode()) + 1
    while i < len(lines):
        l = lines[i]
        if l == "" or l.startswith("//") or l.startswith("import "):
            if l.startswith("import ") and (out or start is not None):
                faults.append(f"{rel}:{i + 1}: an import after a declaration, which src/std_unread.blz reads before every one")
            i += 1
            continue
        if start is None:
            start = i
        if l == "@doc(":
            while lines[i] != ")":
                i += 1
            i += 1
            continue
        if l.startswith("@"):
            i += 1
            continue
        d = DECL.match(l)
        if not d:
            faults.append(f"{rel}:{i + 1}: neither a declaration nor what stands before one: {l[:60]}")
            i, start = i + 1, None
            continue
        end = i
        if d[1] != "const":
            while lines[end] != "end" and not lines[end].startswith("end "):
                end += 1
        elif not re.match(r"[^/]*= *[^ /]+", l):
            faults.append(f"{rel}:{i + 1}: a const of std/ is one line")
        out.append((d[2], offs[start], start + 1, "\n".join(lines[start:end + 1])))
        i, start = end + 1, None
    return out


def ends_of_functions(path, text):
    """{the line of a function's `fn`: the line of its `end`}, or a fault."""
    ends, opened, faults, doc = {}, None, [], 0
    for no, line in enumerate(text.split("\n"), 1):
        if doc:
            if line == ")":
                doc = 0
            elif line[:1] not in (" ", "\t"):
                faults.append(f"{path}:{no}: the `@doc(` of line {doc} doesn't end in a line of its own, `)`")
            continue
        if line.startswith("@doc"):
            doc = no
            if line != "@doc(":
                faults.append(f"{path}:{no}: a `@doc` of std/ begins with a line of its own, `@doc(`")
            continue
        if line[:1] in (" ", "\t"):
            if opened and opened[1] == "template" and NAMES.search(line.split("//")[0]):
                faults.append(f"{path}:{no}: a template of std/ binds a name that begins with an uppercase letter, which a program's type may have: {line.strip()}")
            continue
        head = OPENS.match(line)
        if re.match(r"end\b", line):
            if opened is None:
                faults.append(f"{path}:{no}: an `end` at the first column that closes no declaration")
            elif opened[1]:
                ends[opened[0]] = no
            opened = None
        elif head:
            if opened:
                faults.append(f"{path}:{no}: a declaration before the `end` of the one at line {opened[0]}")
            what = "" if head[2] != "fn" else "template" if head[1] else "function"
            opened = (no, what)
        elif not (INSIDE if opened else LINE).match(line):
            faults.append(f"{path}:{no}: a line that begins at the first column and is no declaration, comment or `end`: {line[:60]}")
    return ends, faults


def table(repo):
    rows, faults, decls = [], [], []
    for path in sorted(glob.glob(os.path.join(glob.escape(repo), "std", "*.blz"))):
        with open(path, "rb") as f:
            raw = f.read()
        _, bad = ends_of_functions(os.path.relpath(path, repo), raw.decode())
        faults += bad
        decls += [(len(rows), *d) for d in declarations(os.path.relpath(path, repo), raw.decode(), faults)] if not bad else []
        rows.append((key_hash(raw), "std/" + os.path.basename(path)))
    return rows, faults, decls


def is_generic(decl):
    return re.search(r"(?m)^(pub )?generic ", decl[4]) is not None


def edges(repo, decls, faults):
    """What names each row: {name: [rows]}, {member: [rows]}, and of each row the rows that its text names."""
    named, member, lowers = {}, {}, {}
    for r, d in enumerate(decls):
        named.setdefault(d[1], []).append(r)
        for m in member_of(d[1]):
            member.setdefault(m, []).append(r)
    under = {n for g in LOWERED.values() for n in g}
    for n in sorted((lowered(repo) & set(named)) - under):
        faults.append(f"tools/std_known.py: the compiler emits a call of `{n}`, which no program writes, and LOWERED has no word that asks for it")
    for w, g in LOWERED.items():
        for n in g:
            if n not in named:
                faults.append(f"tools/std_known.py: LOWERED names `{n}`, which std/ doesn't declare")
            else:
                lowers.setdefault(w, []).extend(named[n])
    suffixes = helpers(repo)
    if not suffixes:
        faults.append("tools/std_known.py: src/tc_generated.blz has no TC_helper_arity to read a type's helpers from")
    released = {}
    for d in decls:
        marks, types = releases(d[4])
        # (Counted in the text, not by token, so that a mark which the reading above passes over is one too many here.)
        if marks != len(re.findall(r"@\s*release\b", re.sub(r"//.*", "", undocumented(d[4])))) or "" in types or len(types) < marks:
            faults.append(f"tools/std_known.py: the type that `{d[1]}` releases is not read")
        for t in types:
            released.setdefault(t, set()).add(d[1])
    out = []
    for r, d in enumerate(decls):
        a, b = words(undocumented(d[4]))
        # (Whoever has the type asks for its helpers: is there a `T_clone`?)
        a |= {d[1] + s for s in suffixes}
        # (And what releases a value of it: that is asked of the type, by a program that doesn't call it.)
        a |= released.get(d[1], set())
        a |= {h for h in (n[:n.index("_")] for n in a if n[0].islower() and "_" in n) if any(is_generic(decls[x]) for x in named.get(h, []))}
        out.append(sorted(({x for n in a for x in named.get(n, []) + lowers.get(n, [])} | {x for n in b for x in member.get(n, [])}) - {r}))
    return named, member, lowers, out


def digits(n, k):
    """@n in @k characters of 6 bits each, the low one first: `0` to `p` without the backslash (StdText_digits)."""
    return "".join(chr(48 + v + (v > 43)) for v in ((n >> 6 * i) & 63 for i in range(k)))


def texts(name, what, values):
    """Two constants: the texts @values one after another, and where each begins, 3 digits each, with the end of the last."""
    at = [0]
    for v in values:
        at.append(at[-1] + len(v))
    if at[-1] >= 1 << 18:
        raise SystemExit(f"tools/std_known.py: the texts of {name} are longer than 3 digits say")
    return ["", f"// {what}", f'pub const {name}: string = "{"".join(values)}"', f'pub const {name}_AT: string = "{"".join(digits(a, 3) for a in at)}"']


def hashed(name, what, d):
    """Four constants: the rows of each word of @d, found by the word's String_keyHash (StdText_find). The words stand by the
    low bits of it, and _FROM has for each value of those the number of the first."""
    n = 1
    while n < len(d):
        n *= 2
    keys = sorted((key_hash(k.encode()) & (n - 1), key_hash(k.encode()), k) for k in d if k)
    if len({h for _, h, _ in keys}) < len(keys):
        raise SystemExit(f"tools/std_known.py: two words of {name} have one sum")
    first = [sum(1 for b, _, _ in keys if b < i) for i in range(n + 1)]
    return (texts(name, what, [" ".join(map(str, sorted(set(d[k])))) for _, _, k in keys])
            + [f'pub const {name}_SUMS: string = "{"".join(digits(h, 11) for _, h, _ in keys)}"',
               f'pub const {name}_FROM: string = "{"".join(digits(x, 3) for x in first)}"'])


def decl_source(decls, opened, named, member, lowers, out):
    def match(head, purpose, cases, none):
        t = ["", "@doc(", f'    purpose: "{purpose}"', ")", head, "    match h"]
        hashes = {}
        for k, v in cases:
            h = key_hash(k.encode())
            if h in hashes:
                raise SystemExit(f"tools/std_known.py: `{k}` and `{hashes[h]}` have one sum")
            hashes[h] = k
            t.append(f"        case {h} => return {v}   // {k}")
        return t + [f"        case _ => return {none}", "    end", "end"]

    listed = lambda d: [(k, '"' + " ".join(map(str, sorted(set(v)))) + '"') for k, v in sorted(d.items()) if k]
    parts = sorted({d[1][:d[1].index("_")] for d in decls if "_" in d[1] and d[1][0].isupper()} - {d[1] for d in decls})
    t = ["// GENERATED by tools/std_known.py — do not edit by hand; run the script.",
         "// A row is a declaration of std/, by its place in STD_ROW. The four long tables are texts, which are one word to the",
         "// lexer: as arms of a `match` they were 2,600 lines for the compiler to compile. src/std_unread.blz reads them",
         "// (StdText_at, StdText_find), and `tools/std_known.py --list` prints a line for each row.",
         "", f"pub const STD_FILES_N: i64 = {1 + max(d[0] for d in decls)}",
         f"pub const STD_DECLS_N: i64 = {len(decls)}",
         f'pub const STD_DECLS_ANY: string = "{" ".join(str(x) for x in sorted(set(lowers[""])))}"',
         "", "@doc(", '    purpose: "The enums that the functions of the file @field(f) of std/ (StdKnown_file) name in the sets of their Results: each may get a member (ErrSets.open)."',
         ")", "pub fn StdDecls_opens(f: i64) -> string", "    match f",
         *(f'        case {f} => return "{" ".join(sorted(v))}"' for f, v in sorted(opened.items())),
         '        case _ => return ""', "    end", "end",
         ]
    t += texts("STD_ROW", "Of each row: its file (StdKnown_file), where its text begins there, on which line, and the rows that it names.",
               [" ".join(map(str, [d[0], d[2], d[3], *out[r]])) for r, d in enumerate(decls)])
    t += texts("STD_NAME", "The name that each row declares.", [d[1] for d in decls])
    t += hashed("STD_NAMED", "The rows that have the word for a name.", named)
    t += hashed("STD_MEMBER", "The rows that `x.m` may call, for the word `m`.", member)
    t += match("pub fn StdDecls_lowers(h: i64) -> string", "The rows that the compiler calls for what is written with the word, or the token, whose String_keyHash is @field(h); \"\" for none.", listed(lowers), '""')
    t += match("pub fn StdDecls_is_part(h: i64) -> bool", "Is the word whose String_keyHash is @field(h) what the names of some functions begin with, up to a `_`, and no type of std/ (`Path`)?", [(k, "true") for k in parts], "false")
    made = {}
    for r, d in enumerate(decls):
        if is_generic(d) and "_" in d[1]:
            made.setdefault(d[1][:d[1].index("_")], []).append(r)
    t += match("pub fn StdDecls_templates(h: i64) -> string", "The templates whose names go on with a `_` after the word whose String_keyHash is @field(h): one of them has an instance with the C name `Vec_i64_push`; \"\" for none.", listed(made), '""')
    shapes = {}
    for d in decls:
        shapes.setdefault(d[1][0], set()).add(len(d[1]))
        if len(d[1]) > 62:
            raise SystemExit(f"tools/std_known.py: `{d[1]}` is longer than the bits of StdDecls_lengths")
    t += ["", "@doc(", '    purpose: "The lengths of the names that begin with the byte @field(c): the bit n for the length n."',
          '    why: "Nearly every name that the trap (StdReach_ask) is asked about is no name of std/, and this says so of most without a sum."',
          ")", "pub fn StdDecls_lengths(c: i64) -> i64", "    match c",
          *(f"        case {ord(c)} => return {sum(1 << n for n in sorted(v))}   // {c}" for c, v in sorted(shapes.items())),
          "        case _ => return 0", "    end", "end"]
    generic = [str(r) for r, d in enumerate(decls) if is_generic(d)]
    t += ["", "@doc(", '    purpose: "Is the row @field(r) a template?"', ")", "pub fn StdDecls_is_generic(r: i64) -> bool", "    match r",
          "        case " + " | ".join(generic) + " => return true", "        case _ => return false", "    end", "end"]
    return "\n".join(t) + "\n"


def source(rows):
    out = ["// GENERATED by tools/std_known.py — do not edit by hand; run the script.",
           "",
           "@doc(",
           '    purpose: "The place among the files of std/ of the one whose text has @field(sum), String_keyHash of its bytes, as it was when this compiler was built; -1 for any other text."',
           '    why: "Such a text has no mistake to tell, and each of its functions ends at the next line that begins with `end` (tools/std_known.py holds it to that), so the parser may leave a body of it unread (Parser_leaveBody)."',
           ")",
           "pub fn StdKnown_file(sum: i64) -> i64",
           "    match sum"]
    for i, (h, name) in enumerate(rows):
        out.append(f"        case {h} => return {i}   // {name}")
    out += ["        case _ => return -1", "    end", "end", ""]
    return "\n".join(out)


def main(argv):
    check, listing = argv[:1] == ["--check"], argv[:1] == ["--list"]
    argv = argv[1:] if check or listing else argv
    repo = argv[0] if argv else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    rows, faults, decls = table(repo)
    opened = open_kinds(decls, faults) if not faults else {}
    tables = edges(repo, decls, faults) if not faults else ()
    if faults:
        print("\n".join(faults), file=sys.stderr)
        return 1
    if listing:
        for r, d in enumerate(decls):
            print(r, d[1], f"{rows[d[0]][1]}:{d[3]}", *(f"{x}:{decls[x][1]}" for x in tables[3][r]))
        return 0
    stale = 0
    for name, text in (("std_known", source(rows)), ("std_decls", decl_source(decls, opened, *tables))):
        path = os.path.join(repo, "src", name + ".blz")
        try:
            with open(path, encoding="utf-8") as f:
                now = f.read()
        except FileNotFoundError:
            now = ""
        if now == text:
            continue
        stale = 1
        if check:
            print(f"src/{name}.blz is stale: a file of std/ changed, and the compiler reads that file in full until the table has its sum. Run tools/std_known.py.", file=sys.stderr)
        else:
            with open(path, "w", encoding="utf-8") as f:
                f.write(text)
    return stale if check else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
