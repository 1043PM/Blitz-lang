#!/usr/bin/env python3
"""lint_std_owner.py — a std/ struct that owns storage says so, and has the copy it promises (#1208).

WHY. A struct with a pointer to its own buffer and the counts that go with it is
read field by field by everything that does not know better: a copy of it names
one buffer twice, and each holder grows it apart from the other. `@owner` is how
the compiler knows, and nothing but this asks for the mark: a new container
without one would be copied by its bits.

THE RULE, over every `struct` in std/:
  1. a field that is a pointer to anything but an Arena, beside a scalar field, is
     storage with a count: the struct is `@owner` or `@owner(noclone)`, or its
     declaration line says why it is neither, `// not an owner: <why>`;
  2. an `@owner` without `noclone` declares `<Name>_clone` in the same file, as the
     function a copy calls: `(<x>: *<Name>, <y>: *Arena) -> <Name>`, with the
     struct's own parameters where it is generic, and no `allocs`;
  3. a `resource` with such a buffer is reported too: the mark is a struct's, so
     the buffer needs a struct of its own, or the line a reason.
  4. a type with a `<Name>_clone` in std/ is an `@owner`: the compiler calls std/'s
     clone of a marked type, and takes any other `_clone` for the program's.

NON-VACUITY. Every run must find marked owners. `--self-test` takes a mark off,
renames a clone, takes a clone's arena away and adds an unmarked container and a
resource with one to a copy of std/, and each must
be reported by name; the reason on the declaration line must admit one.

Usage: tools/lint_std_owner.py [repo-root] | --self-test [repo-root]
"""
import glob
import os
import re
import shutil
import sys
import tempfile

SCALAR = {"i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64", "bool"}
STRUCT = re.compile(r"^(?:pub )?(?:generic )?(?:struct|resource) (\w+)(<[^>]*>)?\s*(//.*)?$")
CLONE = r"^(?:pub )?(?:generic )?fn {0}_clone(?:<[^>]*>)?\((.*)$"
FIELD = re.compile(r"^\s+(\w+):\s*([^/=]+)")
REASON = re.compile(r"//\s*not an owner:\s*\S")


def findings(root):
    out, owners = [], 0
    for path in sorted(glob.glob(os.path.join(root, "std", "*.blz"))):
        with open(path, encoding="utf-8") as f:
            text = f.read()
        lines, name = text.split("\n"), os.path.relpath(path, root)
        for i, line in enumerate(lines):
            m = STRUCT.match(line)
            if not m:
                continue
            fields = []
            for body in lines[i + 1:]:
                if body.startswith("end"):
                    break
                k = FIELD.match(body)
                if k:
                    fields.append((k.group(1), k.group(2).strip()))
            # The marks stand between a `@doc(...)` and the declaration, in lines of their own.
            marks, j = [], i - 1
            while j >= 0 and re.match(r"^@(owner|derive)\b", lines[j]):
                marks.append(lines[j].strip())
                j -= 1
            owner = next((x for x in marks if x.startswith("@owner")), "")
            at = f"{name}:{i + 1}"
            if owner:
                owners += 1
                if "noclone" in owner:
                    continue
                c = re.search(CLONE.format(m.group(1)), text, re.M)
                own = m.group(1) + re.sub(r"\s+", "", m.group(2) or "")
                if not c:
                    out.append(f"{at}: `{m.group(1)}` is `@owner` and {name} declares no `{m.group(1)}_clone` — write it, or mark the struct `@owner(noclone)`")
                elif not re.fullmatch(r"\w+:\*" + re.escape(own) + r",\w+:\*Arena\)->" + re.escape(own), re.sub(r"\s+", "", c.group(1))):
                    out.append(f"{at}: `{m.group(1)}_clone` is not the function a copy calls — declare it `(src: *{own}, arena: *Arena) -> {own}`")
                continue
            if re.search(CLONE.format(m.group(1)), text, re.M):
                out.append(f"{at}: std/ declares `{m.group(1)}_clone` and `{m.group(1)}` is no `@owner` — mark it, or a copy refuses it as a type whose clone the program wrote")
                continue
            ptr = [n for n, t in fields if (t.startswith("*") and t != "*Arena") or t == "ptr"]
            if ptr and any(t in SCALAR for _, t in fields) and not REASON.search(m.group(3) or ""):
                if re.match(r"^(?:pub )?resource ", line):
                    out.append(f"{at}: the resource `{m.group(1)}` holds the pointer `{ptr[0]}` beside a count — move them to a struct marked `@owner`, or say on its line `// not an owner: <why>`")
                    continue
                out.append(f"{at}: `{m.group(1)}` holds the pointer `{ptr[0]}` beside a count and no `@owner` — mark it `@owner` (with a `{m.group(1)}_clone`) or "
                           "`@owner(noclone)`, or say on its line `// not an owner: <why>`")
    return out, owners


def self_test(root):
    def broken(change, want):
        with tempfile.TemporaryDirectory() as t:
            shutil.copytree(os.path.join(root, "std"), os.path.join(t, "std"))
            change(os.path.join(t, "std"))
            got, _ = findings(t)
            return [g for g in got if want in g] if want else got

    def sub(name, a, b):
        def go(std):
            p = os.path.join(std, name)
            with open(p, encoding="utf-8") as f:
                s = f.read()
            assert a in s, (name, a)
            with open(p, "w", encoding="utf-8") as f:
                f.write(s.replace(a, b, 1))
        return go

    def add(text):
        def go(std):
            with open(os.path.join(std, "vec.blz"), "a", encoding="utf-8") as f:
                f.write(text)
        return go

    bare = "\nstruct Ring%s\n    at: *u8\n    n: i64\nend\n"
    cases = [
        ("a mark taken off", sub("deque.blz", "@owner\n", ""), "`Deque` is no `@owner`"),
        ("a clone renamed", sub("string.blz", "fn StringBuilder_clone(", "fn StringBuilder_copy("), "`StringBuilder` is `@owner`"),
        ("a type with a clone and no mark", sub("json.blz", "@owner\npub struct JSONNode", "pub struct JSONNode"), "std/ declares `JSONNode_clone`"),
        ("a clone that takes no arena", sub("deque.blz", "arena: *Arena) -> Deque<T>\n    mut out", ") -> Deque<T>\n    mut out"), "`Deque_clone` is not the function"),
        ("a resource with a buffer", add("\nresource Held\n    at: *u8\n    n: i64\nend\n"), "the resource `Held` holds the pointer"),
        ("an unmarked container", add(bare % ""), "`Ring` holds the pointer"),
    ]
    for what, change, want in cases:
        if not broken(change, want):
            sys.exit(f"✗ lint_std_owner self-test: {what} is not reported")
    if broken(add(bare % "   // not an owner: a view of its caller's bytes"), "Ring"):
        sys.exit("✗ lint_std_owner self-test: a reason on the declaration line does not admit it")
    print("✅ lint_std_owner self-test: a mark taken off, a missing clone, one with another signature, a clone with no mark, an unmarked container and a resource with one are reported; a reason admits one")


def main(argv):
    test = argv[:1] == ["--self-test"]
    rest = argv[1:] if test else argv
    root = rest[0] if rest else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if test:
        return self_test(root)
    bad, owners = findings(root)
    if not owners:
        sys.exit("✗ lint_std_owner: no `@owner` struct found in std/ — the scan broke, and would pass anything")
    if bad:
        print("✗ a std/ struct that owns storage does not say so, or lacks the copy its mark promises (tools/lint_std_owner.py):")
        for b in bad:
            print("    " + b)
        sys.exit(1)
    print(f"✅ every std/ struct with a buffer of its own is marked ({owners} owners), and each that has a copy declares it.")


if __name__ == "__main__":
    main(sys.argv[1:])
