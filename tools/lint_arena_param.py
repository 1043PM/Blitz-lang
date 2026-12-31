#!/usr/bin/env python3
"""tools/lint_arena_param.py — a function of lib/ that emitted C can name begins by checking the `Arena*` it is handed.

usage: tools/lint_arena_param.py [repo-root]    exit 1 on one that doesn't
       tools/lint_arena_param.py --self-test

WHY. In a build with pointer tags the address of a place in arena memory carries
its page's tag, and `&d.mem`, an arena held in an object, is such an address. The
runtime reads an arena's fields as they are, so it read the tagged address and
the program crashed (#1925). `__BLZ_ARENA_IN(a, where)` checks the tag and leaves
the plain address: a good handle passes, and one kept past the memory it lies in
stops by name. In a build without tags it is nothing.

WHAT. Every function of lib/preamble*.h with an `Arena*` parameter whose name the
C of a program can hold: it is written in a string of src/*.blz (codegen emits
it), it is a declaration of std/ with no body (a call of it is emitted), or a
macro of lib/ expands to it. Each such parameter is the subject of a
`__BLZ_ARENA_IN` that stands before anything else in the body. One that has a
reason not to says `// arena-in: <why>` on the line of its name.
"""
import glob
import os
import re
import sys

DEF = re.compile(r"^(?:__attribute__\(\((?:.*?)\)\)[ \t]*)?(?:__BLZ_FNS?|static inline)\b[^\n;(]*?\(?\b(\w+)\)?\(([^;{}]*?)\)[ \t]*\{([^\n]*)\n([^\n]*)", re.M)
PARAM = re.compile(r"\bArena\s*\*\s*(\w+)\s*(?:,|$)")
IN = re.compile(r"\s*__BLZ_ARENA_IN\((\w+), [^;]*?\);")
STRING = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
BODYLESS = re.compile(r"^(?:pub )?fn (\w+)\([^\n]*\n((?:[ \t]*(?://[^\n]*)?\n)*)end\b", re.M)


def macros(text):
    """The bodies of @text's macros, continuation lines joined."""
    return re.findall(r"^[ \t]*#[ \t]*define[ \t]+(.*)$", text.replace("\\\n", " "), re.M)


def nameable(lib, src, std):
    """The words that the C of a program can hold: @src's strings, @std's bodyless declarations, and what @lib's macros expand to."""
    words = set()
    for s in STRING.findall(re.sub(r"^\s*//[^\n]*", "", src, flags=re.M)):
        words.update(re.findall(r"\w+", s))
    words.update(m[0] for m in BODYLESS.findall(std))
    for body in macros(lib):
        words.update(re.findall(r"\w+", re.sub(r"^\w+", "", body)))
    return words


def ask(lib, src, std):
    """(how many functions are held to it, the ones that don't: name, parameter)."""
    words, held, bad = nameable(lib, src, std), 0, []
    for m in DEF.finditer(lib):
        params = PARAM.findall(m[2].strip())
        if not params or m[1] not in words:
            continue
        held += 1
        if re.search(r"// arena-in: \S", m[3]):
            continue
        body, seen = (m[3].split("//")[0].strip() + "\n" + m[4]).lstrip(), set()
        while True:
            # EVIDENCE(cwrap-arena-in): a lib/ function that takes an Arena* begins with __BLZ_ARENA_IN
            c = IN.match(body)
            if c is None:
                break
            seen.add(c[1])
            body = body[c.end():]
        bad += [(m[1], p) for p in params if p not in seen]
    return held, bad


def self_test():
    src = 'CodeGen_emit(cg, "lib_new(arena, ")\n// "lib_prose"\n'
    std = "fn lib_called(a: *Arena) performs mem\nend\nfn has_body(a: *Arena)\n    f(a)\nend\n"
    good = "__BLZ_FN int lib_new(Arena* a, int n) {\n    __BLZ_ARENA_IN(a, \"x\");\n    return a->n;\n}\n"
    rows = [
        ("a checked one passes", good, 1, 0),
        ("one that codegen emits is held", good.replace("    __BLZ_ARENA_IN(a, \"x\");\n", ""), 1, 1),
        ("one that std/ declares is held", "__BLZ_FN int lib_called(Arena* a) {\n    return a->n;\n}\n", 1, 1),
        ("one that a macro expands to is held", "#define M(a) \\\n    inner(a)\n__BLZ_FN int inner(Arena* a) {\n    return a->n;\n}\n", 1, 1),
        ("one that nothing names is not", "__BLZ_FN int apart(Arena* a) {\n    return a->n;\n}\n", 0, 0),
        ("a name in prose, or of a function with a body in std/, is not", "__BLZ_FN int lib_prose(Arena* a) {\n    return 1;\n}\n__BLZ_FN int has_body(Arena* a) {\n    return 1;\n}\n", 0, 0),
        ("the second of two is asked", "__BLZ_FN int lib_new(Arena* a, Arena* b) {\n    __BLZ_ARENA_IN(a, \"x\");\n    return 1;\n}\n", 1, 1),
        ("a check after a read is late", "__BLZ_FN int lib_new(Arena* a) {\n    int n = a->n;\n    __BLZ_ARENA_IN(a, \"x\");\n    return n;\n}\n", 1, 1),
        ("a reason is taken", "__BLZ_FN int lib_new(Arena* a) {   // arena-in: it is the check\n    return a->n;\n}\n", 1, 0),
    ]
    wrong = 0
    for name, lib, held, bad in rows:
        got = ask(lib, src, std)
        if (got[0], len(got[1])) != (held, bad):
            print("✗ self-test: %s: held %d, refused %d" % (name, got[0], len(got[1])))
            wrong += 1
    if wrong:
        return 1
    print("✓ self-test: %d rows" % len(rows))
    return 0


def main():
    if "--self-test" in sys.argv[1:]:
        return self_test()
    root = next((a for a in sys.argv[1:] if not a.startswith("-")), os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    # The rows of src/extern_known.blz are the names a program's header may not write: no emission.
    read = lambda pattern: "\n".join(open(f, encoding="utf-8").read() for f in sorted(glob.glob(os.path.join(root, pattern)))
                                     if os.path.basename(f) != "extern_known.blz")
    held, bad = ask(read("lib/preamble*.h"), read("src/*.blz"), read("std/*.blz"))
    if held == 0:
        print("✗ lint_arena_param: no function of lib/ with an `Arena*` is named by src/, std/ or a macro — the runtime moved; update this gate.")
        return 1
    for name, p in bad:
        print("✗ lib/: `%s` can be named by emitted C and doesn't begin with `__BLZ_ARENA_IN(%s, where);`: a handle in arena memory carries a tag there" % (name, p))
    if not bad:
        print("✓ each of the %d functions of lib/ that emitted C can hand an arena checks it first" % held)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
