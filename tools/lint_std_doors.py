#!/usr/bin/env python3
"""EVERY QUESTION ABOUT WHAT IS DECLARED SAYS WHY A PART OF std/ IS ENOUGH TO ANSWER IT.

WHAT IT GUARDS. A compile reads of std/ what the program reaches, and tells a mistake at once when none of its
questions would have had another answer with everything read (src/std_unread.blz). That holds only while each
question asks for what was left out: by a name that is found nowhere, or by a list that a left-out declaration
would have been in. A new one that doesn't ask is a message that another compile wouldn't give.

WHAT IT FINDS, in src/ without its tests:
  walk    a function with a loop over a list that has declarations in it: a program's children, the names, items or
          symbols of a registry, the keys or values of a map; or with an ASTWalk from the program.
  table   a struct with a map or a set by a text (HashMap<string, …>, HashSet, StringSet, NameSet, a NameIndex).
  reader  a function that looks into a table of the kind `asks` past the functions that ask: it has the lookup in
          its body, and no StdReach_ask.
  key     a function that puts a row in a table of the kind `asks` or `named` under a key that isn't `d.lexeme` or
          `d.name`: a mark read off a function and asked by a type is not found by a program that names the type
          alone, unless the type's row names the function (tools/std_known.py). A key that ends in `.lexeme` or `.name`
          passes, whatever `d` is: a parameter's name passes for a declaration's.

Each has a line in tools/std_doors.tsv with its kind and the reason, and each line has its place.

THE KINDS.
  asks    the answer may be about any declaration: the function calls StdReach_ or the table's readers do. Checked.
  each    judges each declaration by itself. Those of std/ were judged when the compiler was built.
  fills   makes a table, which is then asked by a name.
  named   is about a name or a declaration in hand: another table was asked for it first, or a text that is read
          writes it, and then the table of std/ reached it.
  after   runs when what nothing names was taken out (TC_leave_out), with the same functions in both compiles.
  local   holds no declaration of std/ that a part could lack.
  code    code generation, whose refusals a compile of everything tells. Checked to be in its files.
  apart   doesn't run in a compile that reads a part (Main_reads_all).

WHAT IT CAN'T FIND: a kind that is wrong, a walk over a list that was given another name, and a key that is the name
of something else than the row's declaration (`key`, above). For those,
test/api_test_std_decls.sh and tools/std_decls_all.py compare what is told.

Usage:
  tools/lint_std_doors.py [repo-root]
  tools/lint_std_doors.py --self-test [repo-root]
"""
# EVIDENCE(src-std-doors): a new walk or table over the declarations fails without its row
# EVIDENCE(ast-std-doors): a new walk or table over the declarations fails without its row
import functools
import glob
import os
import re
import sys

KINDS = {"asks", "each", "fills", "named", "after", "local", "code", "apart"}
FN = re.compile(r"(?:pub )?(?:generic )?fn (\w+)")
WALK = re.compile(r"\b(?:for \w+ in .+? \.\. |while |if \w+ >= )(?:(?:[\w\[\]]+\.)*(?:program|tree|ast|prog|root)\.children"
                  r"|(?:\w+\.)+(?:names|items|symbols|templates|\w*_list|all|decls))\.length|\.(?:keys|values)\("
                  r"|\.from\((?:program|tree|ast|prog)\)")   # (An ASTWalk over the program.)
FIELD = re.compile(r"    (?:pub )?(\w+): \*?(?:HashMap<string|HashSet|StringSet|NameSet)")
INDEX = re.compile(r"    (slots): Vec<i64>")   # (Of a NameIndex: a struct that has @slot_cap too.)


def scan(sources):
    """{(what, name): [the body it was found in]} over {file: text}, and {struct: (its file, its maps)}."""
    found, fields = {}, {}
    for file, text in sources.items():
        a, b = scan_file(file, text)
        found.update(a)
        fields.update(b)
    return found, fields


@functools.lru_cache(maxsize=None)
def scan_file(file, text):
    found, fields = {}, {}
    name, body = "", []
    def close():
        if name and any(WALK.search(l) for l in body):
            found[("walk", f"{file}:{name}")] = "\n".join(body)
    struct, held = "", {}
    for l in text.split("\n"):
        if l.lstrip().startswith("//"):
            continue
        m = FN.match(l)
        if m:
            close()
            name, body = m[1], []
        elif re.match(r"(?:pub )?(?:generic )?struct (\w+)", l):
            close()
            name, struct = "", re.search(r"struct (\w+)", l)[1]
            held = {}
        elif l == "end":
            if struct and (held.get("map") or (held.get("slots") and held.get("cap"))):
                found[("table", struct)] = text
                fields[struct] = (file, held.get("map", []) + (["slots"] if held.get("cap") else []))
            struct = ""
        if struct:
            m = FIELD.match(l)
            if m:
                held.setdefault("map", []).append(m[1])
            held["slots"] = held.get("slots") or bool(INDEX.match(l))
            held["cap"] = held.get("cap") or l.startswith("    slot_cap:")
        elif name:
            body.append(l)
    close()
    return found, fields


@functools.lru_cache(maxsize=None)
def bodies(text):
    return [(m[1], m[0]) for m in re.finditer(r"(?ms)^(?:pub )?(?:generic )?fn (\w+).*?^end$", text)]


def readers(sources, fields, asking):
    """The functions that look into a table that asks and don't ask."""
    out = {}
    for struct in asking:
        file, names = fields.get(struct, ("", []))
        if not file:
            continue
        look = re.compile(r"NameIndex_find\(&|\.(?:%s)\.(?:get|has)\(" % "|".join(names))
        for fn, body in bodies(sources[file]):
            if look.search(body) and "StdReach_ask" not in body and fn != "NameIndex_find":
                out[("reader", f"{file}:{fn}")] = body
    return out


def argument(text, at):
    """The first argument of the call whose `(` is before @at."""
    deep, i = 0, at
    while i < len(text):
        if text[i] in "([{":
            deep += 1
        elif text[i] in ")]}" or (text[i] == "," and deep == 0):
            if deep == 0:
                break
            deep -= 1
        i += 1
    return text[at:i]


@functools.lru_cache(maxsize=None)
def puts(text):
    """(function, its text, map, key) of each row that a function of the file puts in a map of a struct."""
    out = []
    for fn, body in bodies(text):
        body = re.sub(r"(?m)^ *//.*$", "", body)
        out += [(fn, body, m[1], argument(body, m.end())) for m in re.finditer(r"\.(\w+)\.(?:insert|set|add)\(", body)]
    return out


def keys(sources, fields, rows):
    """The functions that put a row in a table that is asked by a name, under a key that isn't the name of a declaration."""
    maps = {m for s, (_, ms) in fields.items() if rows.get(("table", s), ("",))[0] in ("asks", "named") for m in ms}
    out = {}
    for file, text in sources.items():
        if re.match(r"codegen|cg_|lc_model", file) or rows.get(("walk", file + ":*"), ("",))[0] == "apart":
            continue
        for fn, body, field, key in puts(text):
            if field in maps and not re.fullmatch(r"[\w.\[\]]+\.(?:lexeme|name)", key):
                out[("key", f"{file}:{fn}")] = body
    return out


def judge(sources, table):
    faults, rows = [], {}
    for no, l in enumerate(table.split("\n"), 1):
        if not l or l.startswith("#"):
            continue
        c = l.split("\t")
        if len(c) != 3 or c[0] not in KINDS or len(c[1].split(" ")) != 2 or len(c[2]) < 8:
            faults.append(f"tools/std_doors.tsv:{no}: a line is a kind ({', '.join(sorted(KINDS))}), `walk`, `table`, `reader` or `key` with a place, and a reason, with a tab between: {l[:80]}")
            continue
        key = tuple(c[1].split(" "))
        if key in rows:
            faults.append(f"tools/std_doors.tsv:{no}: a second line for `{c[1]}`")
        rows[key] = (c[0], no)
    found, fields = scan(sources)
    found.update(readers(sources, fields, [k[1] for k, r in rows.items() if k[0] == "table" and r[0] == "asks"]))
    found.update(keys(sources, fields, rows))
    used = set()
    for key, text in sorted(found.items()):
        what, name = key
        row = key if key in rows else (what, name.split(":")[0] + ":*")
        if row not in rows:
            tell = {"walk": "goes over a list of declarations", "table": "is a table that is asked by a text",
                    "key": "puts a row in a table that is asked by a name, under a key that isn't the name of a declaration",
                    "reader": "looks into a table that asks for what was left out of std/, and doesn't ask"}[what]
            faults.append(f"src/{name}: {tell}, and tools/std_doors.tsv doesn't say why its answer is right where a part of std/ was read. "
                          "If one that was left out could be in the answer, call StdReach_ask, StdReach_list, StdReach_near or StdReach_affix (src/std_unread.blz); then add its line.")
            continue
        used.add(row)
        kind, no = rows[row]
        if kind == "asks" and "StdReach_" not in text:
            faults.append(f"tools/std_doors.tsv:{no}: `{name}` is said to ask, and it calls no StdReach_ function")
        if kind == "code" and what == "walk" and not re.match(r"codegen|cg_registries", name):
            faults.append(f"tools/std_doors.tsv:{no}: `{name}` is no part of code generation")
    for key in sorted(set(rows) - used):
        faults.append(f"tools/std_doors.tsv:{rows[key][1]}: src/ has no {key[0]} `{key[1]}`: take the line out")
    return faults


def read(repo):
    sources = {}
    for p in sorted(glob.glob(os.path.join(glob.escape(repo), "src", "*.blz"))):
        if not p.endswith("_test.blz"):
            with open(p, encoding="utf-8") as f:
                sources[os.path.basename(p)[:-4]] = f.read()
    with open(os.path.join(repo, "tools", "std_doors.tsv"), encoding="utf-8") as f:
        return sources, f.read()


def self_test(repo):
    """Each line that is taken out, and each new place, has to be told."""
    sources, table = read(repo)
    bad, lines = [], table.split("\n")
    kept = [i for i, l in enumerate(lines) if l and not l.startswith("#")]
    for i in kept:
        if not judge(sources, "\n".join(lines[:i] + lines[i + 1:])):
            bad.append(f"nothing is told without the line of `{lines[i].split(chr(9))[1]}`")
    new = {
        "a walk": "fn Zz_near(tc: *TypeChecker)\n    for i in 0 .. tc.structs.items.length\n    end\nend\n",
        "a walk over the program": "fn Zz_all(tree: *ASTNode)\n    for i in 0 .. tree.children.length\n    end\nend\n",
        "an ASTWalk over the program": "fn Zz_each(tree: *ASTNode, w: *ASTWalk)\n    w.from(tree)\nend\n",
        "a table": "struct ZzTable\n    by: HashMap<string, i64>\nend\n",
    }
    for what, text in new.items():
        if not judge({**sources, "zz": text}, table):
            bad.append(f"{what} with no line isn't told")
    past = sources["tc_registries"] + "\nfn Zz_past(r: *GenericTemplateRegistry, name: string) -> bool\n    return r.first_fn.has(name)\nend\n"
    if not judge({**sources, "tc_registries": past}, table):
        bad.append("a lookup past the function that asks isn't told")
    marked = "fn Zz_mark(tc: *TypeChecker, f: *ASTNode, t: *Ty)\n    tc.capabilities.release_decls.insert(t.base, f.lexeme)\nend\n"
    if not judge({**sources, "zz": marked}, table):
        bad.append("a row that a function puts under a type's name isn't told")
    quiet = re.sub(r"\n +StdReach_\w+\([^\n]*", "", sources["tc_protocols"])
    if not judge({**sources, "tc_protocols": quiet}, table):
        bad.append("a walk that is said to ask and doesn't isn't told")
    return bad, len(kept)


def main(argv):
    test = argv[:1] == ["--self-test"]
    argv = argv[1:] if test else argv
    repo = argv[0] if argv else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if test:
        bad, n = self_test(repo)
        print("\n".join("✗ lint_std_doors self-test: " + b for b in bad) or f"✅ lint_std_doors self-test: each of {n} lines is needed, and a new walk, table or lookup is told")
        return 1 if bad else 0
    faults = judge(*read(repo))
    print("\n".join(faults) or "✅ every question about what is declared says why a part of std/ is enough (tools/std_doors.tsv)")
    if faults:
        print(f"✗ {len(faults)} (tools/lint_std_doors.py)")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
