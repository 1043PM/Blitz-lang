#!/usr/bin/env python3
"""tools/instance_names.py [compiler] — a closure's instance has one name, whatever else the program holds.

THE RULE. The verifiers read a function that takes closures once per closures it is
handed (src/vir_clo.blz). Such an instance is named by its template and those
closures, down through what they capture: two instances have one name exactly where
they are one instance. Groups of bodies are walked in the order of their names, and a
caller's lowered form holds its callee's, so a name that rests on anything else makes
an edit of one function an edit of others.

WHAT IT RUNS, on tools/instance_names/one.blz, which asks for an instance in each way
there is:
  - the names of the instances are WANT's, and each stands once;
  - one file is one, by whatever path an import or the command line reaches it, and through a link to its directory; two
    files are two, though a link gives them paths that are one when they are shortened as text;
  - with functions, chains and a test added ABOVE all that the two files declare, every
    body of before has its name, its callees and its number of rows still.
Names numbered as they are made, and two instances of one name, are seen to fail.

That no two bodies of any program share a name, tools/vir_addr.py asks of the corpus.
"""
import collections, os, re, subprocess, sys, tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
AT = "tools/instance_names"
ABOVE = """fn above_%(f)s(v: *Vec<i64>) -> i64
    v.sort(fn(x: i64, y: i64) -> i64 return x - y end)
    return v.iter().map(fn(x: i64) -> i64 return x * 7 end).sum() + %(call)s
end
test "above %(f)s"
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(3)
    assertEq(above_%(f)s(&v), 24)?
end
"""
CALL = {"one": "wrap(1, fn(x: i64) -> i64 return x + 1 end)", "two": "twice(1, fn(x: i64) -> i64 return x + 1 end)"}
WAYS = "ways"      # the fixture of one test file reached by more than one path


def own(file, name):
    """What the test's body `name` of `file` is called in a name: before it, the file and how long each of the two is."""
    return "{%d:%s,%d}%s" % (len(file), file, len(name), name)


def want():
    one, two = (lambda k: own("one.blz", f'"works"$fn{k}')), (lambda k: own("two.blz", f'"works"$fn{k}'))
    lit = lambda x: f"{x}@[{x}]"
    w = [f"twice@[{x}]" for x in ("from_two$fn1", two(1), two(2))] + [f"wrap@[{one(k)}]" for k in (1, 2)]
    w += [f"apply@[wrap$fn1[{one(k)}]]" for k in (1, 2)] + [f"wrap$fn1@[wrap$fn1[{one(k)}]]" for k in (1, 2)]
    w += [f"apply@[{one(3)}]", "Vec_sort<i64>@[sorted$fn1]", f"again@[{one(4)},{one(5)}]"]
    w += [f"both@[again$fn1[{one(4)},{one(5)},-],again$fn2[^2,^1]]"]
    w += [f"again$fn1@[again$fn1[{one(4)},{one(5)},-]]", f"again$fn2@[again$fn2[{one(5)},{one(4)}]]"]
    w += [f"mapped@[{one(6)}]", f"mapped@[{one(6)}]$chain1", f"mapped$fn1@[mapped$fn1[{one(6)}]]"]
    w += [lit(x) for x in ("from_two$fn1", "sorted$fn1", *map(two, (1, 2, 3)), *map(one, range(1, 9)))]
    return sorted(w + [own(f + ".blz", '"works"') + f"$chain{k}" for f, k in (("two", 1), ("one", 1), ("one", 2))])


def bodies(blitzc, src, work):
    """Per body, in order: its name, its file, and what it calls, with the number of its rows."""
    p = subprocess.run([blitzc, src, os.path.join(work, "x.c")], cwd=work, capture_output=True, text=True, errors="replace",
                       env=dict(os.environ, BLITZ_HOME=REPO, BLITZ_VIR="addr"))
    out = []
    for l in p.stderr.split("\n"):
        r = l.split("\t")
        if r[0] != "VIRADDR" or r[1] in "EX":
            continue
        if r[1] == "B":
            out.append([r[3], r[4], [], 0])
        else:
            out[-1][3] += 1
            if r[1] == "C":
                out[-1][2] = sorted(c.split(":", 1)[1] for c in r[2:] if ":" in c)
    if p.returncode or not out:
        sys.exit(f"✗ instance_names: {src} does not compile:\n{p.stderr[-600:]}")
    return out


def judge(before, after):
    """What breaks the rule."""
    bad = []
    names = sorted(b[0] for b in before if "@" in b[0] or "$chain" in b[0])
    for x, n in collections.Counter(names).items():
        if n > 1:
            bad.append(f"{n} bodies are named {x}")
    if names != want():
        bad += [f"no instance is named {x}" for x in want() if x not in names] + [f"an instance is named {x}" for x in names if x not in want()]
    then = {(b[0], b[1]): b for b in after}
    for b in before:
        if b[1] == "<emitted>":
            continue
        now = then.get((b[0], b[1]))
        if now is None:
            bad.append(f"with functions added above, no body is named {b[0]} ({b[1]})")
        elif now[2:] != b[2:]:
            bad.append(f"with functions added above, {b[0]} ({b[1]}) is another body: it calls {now[2]}, and called {b[2]}")
    return bad


def named(blitzc, src, work):
    """The instances and chains of a program, by name."""
    return sorted(b[0] for b in bodies(blitzc, src, work) if "@" in b[0] or "$chain" in b[0])


def ways(blitzc, work):
    """What breaks the rule for a test's file: ways/t.blz, which d/x.blz imports by `../`; and ways/far/t.blz, which is what
    `ln/../t.blz` is, as `ln` is a link to far/d2."""
    at = os.path.join(work, WAYS)
    t = open(os.path.join(REPO, AT, "two.blz")).read()
    files = {"t.blz": t, "far/t.blz": t.replace("from_two", "from_far").replace("twice", "thrice"),
             "d/x.blz": 'import "../t.blz"\npub fn x(n: i64) -> i64\n    return from_two(n)\nend\n'}
    use = "fn all(n: i64) -> i64\n    return %s\nend\n"
    files["d/from.blz"] = 'import "../t.blz"\n' + use % "from_two(n)"
    files["plain.blz"] = 'import "t.blz"\n' + use % "from_two(n)"
    files["both.blz"] = 'import "d/x.blz"\nimport "t.blz"\n' + use % "from_two(n) + x(n)"
    files["linked.blz"] = 'import "t.blz"\nimport "ln/../t.blz"\n' + use % "from_two(n) + from_far(n)"
    files["far/d2/none.blz"] = ""
    if os.sep == "/":      # `d\\t.blz` beside `d`: one name, and no file of a directory
        files["d\\t.blz"] = files["far/t.blz"]
        files["d/t.blz"] = t
        files["d/beside.blz"] = 'import "t.blz"\nimport "../d\\\\t.blz"\n' + use % "from_two(n) + from_far(n)"
    for f, text in files.items():
        os.makedirs(os.path.dirname(os.path.join(at, f)), exist_ok=True)
        open(os.path.join(at, f), "w").write(text)
    os.symlink("far/d2", os.path.join(at, "ln"))
    os.symlink("plain.blz", os.path.join(at, "again.blz"))
    plain = named(blitzc, WAYS + "/plain.blz", work)
    bad = [] if any(own("t.blz", '"works"$fn1') in x for x in plain) else ["no closure of the test of t.blz is named by that file: %s" % plain]
    for how, src in (("an import that reaches its test's file by `../` stands first", WAYS + "/both.blz"), ("it is asked about by an absolute path", os.path.join(at, "plain.blz")),
                     ("it is asked about as `./`", "./%s/plain.blz" % WAYS), ("it is asked about by a link", WAYS + "/again.blz")):
        got = named(blitzc, src, work)
        if got != plain:
            bad.append("where %s, instances are named %s, and %s where not" % (how, sorted(set(got) - set(plain))[:3], sorted(set(plain) - set(got))[:3]))
    got = named(blitzc, WAYS + "/d/from.blz", work)
    # (A private function of another directory is named by that directory too: src/pkg_qualify.blz.)
    if sorted(x.replace("{8:../t.blz,", "{5:t.blz,").replace("mod__p_p__", "") for x in got) != plain:
        bad.append("a file above the program's own is not named by its path from there: %s" % got)
    got = named(blitzc, WAYS + "/linked.blz", work)
    bad += ["%d bodies are named %s" % (n, x) for x, n in collections.Counter(got).items() if n > 1]
    if not any(own("far/t.blz", '"works"$fn1') in x for x in got) or [x for x in got if x in plain] != plain:
        bad.append("t.blz and the file that ln/../t.blz is are not named as two: %s" % got)
    if "d/beside.blz" in files:
        got = named(blitzc, WAYS + "/d/beside.blz", work)
        bad += ["%d bodies are named %s" % (n, x) for x, n in collections.Counter(got).items() if n > 1]
    return bad


def numbered(bs):
    """The same bodies, each instance named by when it was made."""
    n = {}
    for b in bs:
        if "@" in b[0]:
            n.setdefault((b[0], b[1]), b[0].split("@")[0] + "@%d" % len(n))
    by = {k[0]: v for k, v in n.items()}
    return [[by.get(b[0], b[0]), b[1], sorted(by.get(c, c) for c in b[2]), b[3]] for b in bs]


def main(argv):
    blitzc = os.path.abspath(argv[0]) if argv else os.path.join(REPO, "build/blitzc")
    with tempfile.TemporaryDirectory(prefix="blitz_instance_names.") as work:
        text = {}
        os.makedirs(os.path.join(work, AT))
        for f in ("one", "two"):
            text[f] = open(os.path.join(REPO, AT, f + ".blz")).read()
            open(os.path.join(work, AT, f + ".blz"), "w").write(text[f])
        before = bodies(blitzc, AT + "/one.blz", work)
        for f, t in text.items():
            head = "".join(l for l in t.splitlines(True) if l.startswith("import "))
            more = "" if "std/iter.blz" in head else 'import "std/iter.blz"\n'
            open(os.path.join(work, AT, f + ".blz"), "w").write(head + more + ABOVE % {"f": f, "call": CALL[f]} + t[len(head):])
        after = bodies(blitzc, AT + "/one.blz", work)
        bad = judge(before, after) + ways(blitzc, work)
    if len(after) <= len(before):
        bad.append("nothing was added above")
    if bad:
        print("✗ instance_names: a closure's instance is not named by its template and its closures alone:\n    " + "\n    ".join(bad[:40]))
        return 1
    moved = [x for x in judge(numbered(before), numbered(after)) if x.startswith("with functions")]
    twin = [b[:] for b in before]
    two = [b for b in twin if b[0].startswith("apply@")]
    two[0][0] = two[1][0]
    if not moved or not any(x.startswith("2 bodies") for x in judge(twin, after)):
        print("✗ instance_names self-test: names numbered as they are made, or two instances of one name, pass")
        return 1
    print(f"✓ instance_names: {len(want())} instances, each named by its template and its closures; {len(after) - len(before)} bodies added above change no other's name or callees, nor does the path by which its file is reached ({len(moved)} would, numbered as they are made)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
