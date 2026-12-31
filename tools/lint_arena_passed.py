#!/usr/bin/env python3
"""tools/lint_arena_passed.py — an example's function that only passes an arena on declares `allocs` instead of taking it.

usage: tools/lint_arena_passed.py [root]    exit 1 on a function of <root>/rosetta that takes one for nothing
       tools/lint_arena_passed.py --self-test

WHY. IDIOMS.md says that a helper which only allocates declares `allocs`, and a model learns the form that it sees:
67 functions of rosetta/ took an `*Arena` and 8 declared `allocs`, so the examples taught the other one.

WHAT. A function is told when it has one `*Arena` parameter, each use of it is a whole argument of a call, and each
call of the function in its entry hands it an arena that `ambient` would name: `ambient` itself, the arena of the
`with arena` block it stands in, or the parameter of a function that is told too. So one that resets the arena or allocates by it (`a.allocBytes(n)`) keeps its parameter,
and so does one that some caller hands an arena of its own (`&work`), that is spawned, or that is used as a value.
The programs of an entry's rejects/ are not read: what is wrong in them is meant.

Its reading is of tokens, not of types: two functions of one entry with one name are taken for the same one.
"""
import glob
import os
import re
import sys

TOKEN = re.compile(r"[A-Za-z_]\w*|\|>|\S")


def tokens(text, line=1):
    """@text as (token, line) pairs: no comments, a string as one token, and the code in an f-string's braces as code."""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
        elif c.isspace():
            i += 1
        elif text.startswith("//", i):
            while i < n and text[i] != "\n":
                i += 1
        elif c == '"' or (c == "f" and text.startswith('f"', i)):
            f, i, start = c == "f", i + (2 if c == "f" else 1), line
            out.append(('""', start))
            while i < n and text[i] != '"':
                if text[i] == "\\":
                    i += 2
                elif f and text.startswith("{{", i):
                    i += 2
                elif f and text[i] == "{":
                    j, depth, quoted = i + 1, 1, False
                    while j < n and depth:
                        if text[j] == "\\":
                            j += 1
                        elif text[j] == '"':
                            quoted = not quoted
                        elif not quoted:
                            depth += {"{": 1, "}": -1}.get(text[j], 0)
                        j += 1
                    out += [("(", line)] + tokens(text[i + 1:j - 1], line) + [(")", line)]
                    i = j
                else:
                    line += text[i] == "\n"
                    i += 1
            i += 1
        else:
            m = TOKEN.match(text, i)
            out.append((m[0], line))
            i = m.end()
    return out


def arguments(toks, i):
    """The arguments of the parenthesis at @i, each a list of tokens, and the place after it."""
    args, cur, depth = [], [], 0
    for j in range(i, len(toks)):
        t = toks[j][0]
        if t in "([{":
            depth += 1
            if depth == 1:
                continue
        elif t in ")]}":
            depth -= 1
            if depth == 0:
                return (args + [cur] if cur or args else []), j + 1
        elif t == "," and depth == 1:
            args.append(cur)
            cur = []
            continue
        cur.append(t)
    return args + [cur], len(toks)


class Fn:
    def __init__(self, path, line, name, params, body):
        self.path, self.line, self.name, self.params, self.body = path, line, name, params, body
        self.arenas = [k for k, p in enumerate(params) if p[-2:] == ["*", "Arena"]]
        self.arena = params[self.arenas[0]][0] if len(self.arenas) == 1 else None
        self.keeps = len(self.arenas) != 1


def functions(path, text):
    """The functions of a file: a header, and the tokens from its end to the next function's."""
    toks = tokens(text)
    heads = [i for i, (t, _) in enumerate(toks) if t == "fn" and i + 1 < len(toks) and re.match(r"[A-Za-z_]", toks[i + 1][0])]
    out = []
    for h, end in zip(heads, heads[1:] + [len(toks)]):
        i = h + 2
        while i < end and toks[i][0] != "(":
            i += 1
        params, after = arguments(toks, i)
        out.append(Fn(path, toks[h][1], toks[h + 1][0], params, toks[after:end]))
    return out


def names(fn):
    """What a call may write for @fn's name: itself, and the member's name after a dot."""
    member = re.match(r"[A-Z][A-Za-z0-9]*_(\w+)$", fn.name)
    return fn.name, member and member[1]


def told(files):
    """The functions of one entry (@files: path -> text) that take an arena only to pass it on."""
    fns = [f for p, t in files.items() for f in functions(p, t)]
    takes = [f for f in fns if f.arenas]
    handed = []                                     # (the function called, what it is handed, the caller)
    for f in fns:
        toks, block = [t for t, _ in f.body], None   # block: what the last `with arena(N) as a` before here calls its arena
        for i, t in enumerate(toks):
            if t == "as" and toks[i - 1] == ")" and "with" in toks[max(0, i - 12):i]:
                block = toks[i + 1]
            if t == f.arena and not (toks[i - 1] in "(," and toks[i + 1] in ",)"):
                f.keeps = True
            for g in takes:
                whole, member = names(g)
                dot = i > 0 and toks[i - 1] == "."
                if t != (member if dot else whole):
                    continue
                if dot and toks[i - 2][:1].isupper() and toks[i - 2] + "_" + t != whole:
                    continue                        # another type's: `Vec.new` is no call of `Heap_new`
                j = i + 1
                if j < len(toks) and toks[j] == "<":    # its type arguments
                    while toks[j] != "(" and j + 1 < len(toks):
                        j += 1
                if j >= len(toks) or toks[j] != "(":
                    g.keeps = g.keeps or not dot        # a value; after a dot it is a field
                    continue
                args, k = arguments(f.body, j)[0], g.arenas[0]
                if len(args) == len(g.params) - 1 and k > 0:
                    k -= 1                              # the receiver, or the piped value, fills a slot before it
                if toks[i - 1] == "spawn" or len(g.params) - len(args) not in (0, 1):
                    g.keeps = True
                else:
                    handed.append((g, ["ambient"] if args[k] == [block] else args[k], f))
    changed = True
    while changed:
        changed = False
        for g, arg, f in handed:
            if not g.keeps and arg != ["ambient"] and not (f.arena and arg == [f.arena] and not f.keeps):
                g.keeps = changed = True
    return [f for f in takes if not f.keeps]


def entries(root):
    """entry -> its files, without rejects/."""
    out = {}
    for p in sorted(glob.glob(os.path.join(root, "rosetta", "*", "**", "*.blz"), recursive=True)):
        rel = os.path.relpath(p, root).split(os.sep)
        if "rejects" not in rel:
            out.setdefault(rel[1], {})["/".join(rel)] = open(p, encoding="utf-8", errors="replace").read()
    return out


def self_test():
    main = "fn main()\n    println(say(ambient, 1))\nend\n"
    say = "fn say(arena: *Arena, n: i64) -> string\n    return String.fromInt(arena, n)\nend\n"
    rows = [
        ("one that only passes it on", say + main, ["say"]),
        ("the same with allocs", say.replace("arena: *Arena, ", "").replace("string\n", "string allocs\n", 1).replace("(arena", "(ambient") + main.replace("ambient, ", ""), []),
        ("one whose use is in an f-string", 'fn say(a: *Arena, n: i64) -> string\n    return f"{"x".concat(a, "}")} {n}"\nend\n' + main, ["say"]),
        ("one that nobody calls", say, ["say"]),
        ("one whose arena is named in a comment and a string only", 'fn say(arena: *Arena, n: i64) -> string // arena.reset()\n    return "arena.reset()"\nend\n' + main, ["say"]),
        ("one handed another's parameter, both told", say + "fn two(a: *Arena) -> string\n    return say(a, 2)\nend\nfn main()\n    two(ambient)\nend\n", ["say", "two"]),
        ("a method called by its receiver", "fn Box_show(b: *Box, a: *Arena) -> string\n    return b.s.clone(a)\nend\nfn main()\n    b.show(ambient)\nend\n", ["Box_show"]),
        ("a constructor beside another type's", "fn Box_new(a: *Arena) -> Box\n    return Box { v: Vec.new(a, 4) }\nend\nfn main()\n    Box.new(ambient)\nend\n", ["Box_new"]),
        ("one that is piped to", say + "fn main()\n    1 |> say(ambient)\nend\n", ["say"]),
        ("a generic one", "generic fn say<T>(arena: *Arena, n: T) -> string\n    return show(arena, n)\nend\nfn main()\n    say<i64>(ambient, 1)\nend\n", ["say"]),
        ("one that resets it", say.replace("    return", "    arena.reset()\n    return") + main, []),
        ("one that allocates by it", "fn say(a: *Arena, n: i64) -> string\n    return String.placed(a.allocBytes(n), n)\nend\n" + main, []),
        ("one that keeps it in a field", "fn say(a: *Arena, n: i64) -> Box\n    return Box { arena: a, n: n }\nend\n" + main, []),
        ("one that a caller hands an arena of its own", say + "fn main()\n    say(&work, 1)\n    say(ambient, 1)\nend\n", []),
        ("one below a function that keeps its own", say + "fn two(a: *Arena) -> string\n    a.reset()\n    return say(a, 2)\nend\nfn main()\n    two(ambient)\nend\n", []),
        ("one handed the arena of the block around the call", say + "fn main()\n    with arena(64 * 1024) as a\n        say(a, 1)\n    end\nend\n", ["say"]),
        ("one handed the arena of an outer block", say + "fn main()\n    with arena(64) as a\n        with arena(64) as b\n            say(a, 1)\n        end\n    end\nend\n", []),
        ("one with two arenas", "fn say(a: *Arena, b: *Arena) -> string\n    return copy(a, b)\nend\nfn main()\n    say(ambient, ambient)\nend\n", []),
        ("one that is spawned", say + "fn main()\n    spawn say(ambient, 1)\nend\n", []),
        ("one used as a value", say + "fn main()\n    each(&v, say)\nend\n", []),
    ]
    wrong = 0
    for what, text, want in rows:
        got = [f.name for f in told({"main.blz": text})]
        if got != want:
            print("✗ arena passed on, self-test: %s: told %s, not %s" % (what, got, want))
            wrong += 1
    two = [f.name for f in told({"a.blz": "pub " + say, "main.blz": "fn main()\n    say(&work, 1)\nend\n"})]
    if two:
        print("✗ arena passed on, self-test: a caller in another file of the entry is not read")
        wrong += 1
    if not wrong:
        print("✓ arena passed on, self-test: %d cases" % (len(rows) + 1))
    return 1 if wrong else 0


def main():
    if "--self-test" in sys.argv[1:]:
        return self_test()
    root = next((a for a in sys.argv[1:] if not a.startswith("-")), os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    all_entries = entries(root)
    if not all_entries:
        print("✗ arena passed on: %s has no rosetta/<entry>/*.blz; the examples moved, so tell this lint where they are" % root)
        return 1
    bad = [f for files in all_entries.values() for f in told(files)]
    for f in bad:
        print("✗ %s:%d: `%s` takes `%s: *Arena` only to pass it on: drop the parameter, declare the function `allocs`, and write `ambient` where `%s` stood"
              % (f.path, f.line, f.name, f.arena, f.arena))
    if not bad:
        print("✓ arena passed on: no function of the %d examples takes an arena that it only hands on" % len(all_entries))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
