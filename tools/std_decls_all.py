#!/usr/bin/env python3
"""A COMPILE THAT READS A PART OF std/ SAYS WHAT ONE THAT READS EVERYTHING DOES — over every program there is.

WHY. A program that is wrong is told so by the compile that read what it reaches of std/, where none of its
questions would have had another answer (src/std_unread.blz). tools/lint_std_doors.py finds a new question, and
not one with a wrong reason. This finds those, by what is told: each program is compiled with a part read and
with everything read, and compared:
  refused    the exit code, and every byte of what is said;
  accepted   the same, and the C, which is the other's with lines taken out. The worse mistake is here: a right
             program that the part refuses is refused for good.

THE PROGRAMS.
  rosetta    rosetta/, its refused programs too.
  tests      every other program of the repository: test/, tools/, benchmark/, examples/.
  broken     programs of the first two, each with a few of its words exchanged, doubled or taken away, or made a
             name of std/, by a seed. `broken:<seed>:<count>`; 1 and 2, of 10951 each, are the ones by default.
  left       programs of the first two, each with one statement that is a call taken out: a rule about what a program
             forgets is asked of one that doesn't name what it forgot. `left:<seed>:<count>`; 1 and 6000.
  blocks     each `test` block of test/ as a program of its own, a `rejects` block as the unit that it is judged as: in
             its file it is compiled with everything read (Rejects_judge), so there nothing of it is compared.
  made       for each C name that the compiler makes of a type or a template of std/, programs that declare it, bind
             it with `symbol:`, or call it.
  words      for each word that a text of std/ says, a program that declares it, right and wrong otherwise.
The commands are those that read a part (Main_reads_all): `compile`, `run`, `verify`, `checked` (--checked),
`target` (--target=wasm32-wasip1), and `strict`, a compile under BLITZ_VERIFY_STRICT=1. The others read everything.

It takes hours, so it is run by hand, and test/api_test_std_decls.sh draws a part of it. What it finds is kept
by program in <out>/<command>.<list>.tsv, and a run goes on from what is there: another compiler needs another <out>.

Usage:
  tools/std_decls_all.py <blitzc> <out> [--jobs=2] [--commands=compile,run,…] [--lists=rosetta,tests,broken:1:10951,…]
"""
import collections
import glob
import os
import random
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
import std_known

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
COMMANDS = {"compile": ([], [], {}), "run": (["run"], [], {}), "verify": (["verify"], [], {}), "checked": ([], ["--checked"], {}),
            "target": ([], ["--target=wasm32-wasip1"], {}), "strict": ([], [], {"BLITZ_VERIFY_STRICT": "1"})}
KEYWORDS = set("fn pub const mut let if elif else end return for in while match case import struct union enum machine generic protocol "
               "implement and or not true false null defer with alloc allow performs require ensure pure spawn break continue ambient "
               "allocs compose test on state terminal raw checked wrapping Self loop resource trace assert invariant".split())
WORD = {"fn": "fn {}(a: i64) -> i64\n    return a\nend\n", "struct": "struct {}\n    a: i64\nend\n",
        "const": "const {}: i64 = 3\n", "enum": "enum {}\n    Aa\n    Bb\nend\n"}


def files(*globs):
    out = subprocess.run(["git", "-C", REPO, "ls-files", "--cached", "--others", "--exclude-standard", *globs], capture_output=True, text=True, check=True).stdout
    return sorted(out.split("\n")[:-1])


def broken(seed, count, folder):
    """@count programs, each one of the repository's with one to three of its words or signs changed."""
    r = random.Random(seed)
    table = open(os.path.join(REPO, "src/std_decls.blz"), encoding="utf-8").read()
    names = re.findall(r'(?m)^        case \d+ => return "(\w+)"$', table)
    parts = [x for n in names for x in (n, n.split("_", 1)[-1], n.split("_", 1)[0])]
    texts = []
    for f in files("rosetta/*/main.blz", "test/test_*.blz"):
        t = open(os.path.join(REPO, f), encoding="utf-8", errors="replace").read()
        if len(t) < 9000 and "/../" not in t:
            texts.append(re.findall(r'"(?:[^"\\\n]|\\.)*"|\w+|\s+|[^\w\s]', t))
    out = []
    for i in range(count):
        t = list(r.choice(texts))
        signs = [j for j, x in enumerate(t) if not x.isspace()]
        words = [j for j in signs if re.match(r"[A-Za-z_]\w*$", t[j])]
        for _ in range(r.choice((1, 1, 1, 2, 3))):
            how, j = r.randrange(10), r.choice(signs)
            if how < 5: t[r.choice(words)] = r.choice(parts)
            elif how == 5: t[j] = ""
            elif how == 6: t[j] += " " + t[j]
            elif how == 7: t[j] = t[r.choice(signs)]
            elif how == 8: t[r.choice(words)] = t[r.choice(words)]
            else: t[j] += " " + r.choice(("end", "=>", ".", "?", "(", "0", '"{x}"', r.choice(names)))
        out.append((f"{folder}/b{seed}_{i}.blz", "".join(t)))
    return out


CALL = re.compile(r"\s+(?:defer |_ = |return |const \w+[^=]*= |mut \w+[^=]*= )?&?[\w.\[\]<>, ]+\(.*\)\??$")
NO_CALL = re.compile(r"\s*(?:if|elif|for|fn|require|ensure|import|case|on)\b")


def left(seed, count, folder):
    """@count programs, each one of the repository's without one line that is a call. A third are of those that take a handle."""
    lines, handles = [], []
    for f in files("rosetta/*/main.blz", "test/test_*.blz"):
        t = open(os.path.join(REPO, f), encoding="utf-8", errors="replace").read()
        if len(t) >= 9000 or "/../" in t: continue
        at = [i for i, l in enumerate(t.split("\n")) if CALL.match(l) and l.count("(") == l.count(")") and not NO_CALL.match(l)]
        lines += [(t, i) for i in at]
        if re.search(r"std/process\.blz|\b(?:File|Dir)\.open", t): handles += [(t, i) for i in at]
    r = random.Random(seed)
    a = r.sample(handles, min(count // 3, len(handles)))
    b = r.sample(lines, min(count - len(a), len(lines)))
    return [(f"{folder}/l{seed}_{k}.blz", "\n".join(l for j, l in enumerate(t.split("\n")) if j != i)) for k, (t, i) in enumerate(a + b)]


def blocks(folder):
    """Each `test` block of test/ alone: a right one with what its file declares beside it, a `rejects` block's body where the block stands."""
    here = os.path.join(folder, "test")
    os.makedirs(here, exist_ok=True)
    # (What a block imports is found beside it.)
    for a, b in [("src", folder), ("std", folder)] + [(os.path.join("test", x), here) for x in os.listdir(os.path.join(REPO, "test"))]:
        if not os.path.lexists(os.path.join(b, os.path.basename(a))):
            os.symlink(os.path.join(REPO, a), os.path.join(b, os.path.basename(a)))
    out = []
    for f in files("test/test_*.blz"):
        lines = open(os.path.join(REPO, f), encoding="utf-8", errors="replace").read().split("\n")
        spans, i = [], 0
        while i < len(lines):
            if lines[i].startswith('test "'):
                j = next((k for k in range(i + 1, len(lines)) if lines[k] == "end"), len(lines) - 1)
                spans.append((i, j))
                i = j
            i += 1
        inside = {k for a, b in spans for k in range(a, b + 1)}
        for a, b in spans:
            own = {k: lines[k] for k in range(a, b + 1)}
            if re.search(r'"\s+rejects\b', lines[a]):
                body = lines[a + 1:b]
                ind = min([len(l) - len(l.lstrip()) for l in body if l.strip()] or [0])
                own = {a + 1 + k: l[ind:] for k, l in enumerate(body)}
            text = "\n".join(own.get(k, "") if k in inside else l for k, l in enumerate(lines))
            # (Of a longer one everything is read: STD_REACH_TOKENS.)
            if len(re.findall(r'"(?:[^"\\\n]|\\.)*"|\w+|[^\w\s]', re.sub(r"(?m)//.*$", "", text))) <= 1000:
                out.append((f"{here}/zz_{os.path.basename(f)[5:-4]}_{a + 1}.blz", text))
    return out


MADE = {"fn": "fn {}(x: i64) -> i64\n    return x\nend\n", "struct": "struct {}\n    a: i64\nend\n", "const": "const {}: i64 = 3\n",
        "machine": "machine {}\n    state A\n    state B terminal\n    on go: A -> B\nend\n", "template": "generic fn {}<T>(x: T) -> T\n    return x\nend\n",
        "symbol": '@extern(header: "<stdlib.h>", symbol: "{}")\nfn seed(n: u32) performs unsafe\nend\n',
        "extern": '@extern(header: "<stdlib.h>")\nfn {}(n: u32) performs unsafe\nend\n', "call": "fn u() -> i64\n    return {}(1)\nend\n",
        "type": "fn u(x: {}) -> i64\n    return 1\nend\n"}


def made_names(folder):
    """For each type and template of std/, programs that use a C name of an instance or of a helper of it."""
    of = {}
    for f in sorted(glob.glob(os.path.join(glob.escape(REPO), "std", "*.blz"))):
        t, file = open(f, encoding="utf-8").read(), os.path.basename(f)[:-4]
        for what, n, ps in re.findall(r"(?m)^(?:pub )?generic (fn|struct) (\w+)<([^>]*)>", t):
            for a in (("string_i64", "i64_File") if "," in ps else ("i64", "string", "ptr_i64", "File", "Vec_i64")):
                head, _, tail = n.partition("_")
                for made in [f"{head}_{a}_{tail}" if tail else f"{n}_{a}"] + ([f"{n}_{a}_alloc"] if what == "struct" else []): of[made] = file
        for n in re.findall(r"(?m)^(?:pub )?(?:struct|enum|union) (\w+)", t):
            for made in [n + s for s in ("_alloc", "_equal", "_hash", "_to_str", "_clone", "_destroy", "_close")] + [f"Vec_{n}", f"Vec_{n}_push", f"Result_{n}", f"Ok_{n}"]: of[made] = file
    return [(f"{folder}/m_{n}_{k}{'_i' * i}.blz", (f'import "std/{file}.blz"\n' if i else "") + t.format(n) + "fn main()\n    println(1)\nend\n")
            for n, file in sorted(of.items()) for k, t in MADE.items() for i in ((0, 1) if file not in PRELUDE else (0,))]


PRELUDE = {"error", "io", "string", "vec", "hashmap", "test"}


def words(folder):
    """For each word that a text of std/ says, programs that declare it: right, and with a mistake that has nothing to do with it."""
    of, types = {}, {}
    for f in sorted(glob.glob(os.path.join(glob.escape(REPO), "std", "*.blz"))):
        t = re.sub(r"(?m)//.*$", "", open(f, encoding="utf-8").read())
        t = re.sub(r'(f?)"((?:[^"\\\n]|\\.)*)"', lambda m: " ".join(re.findall(r"\{([^{}]*)\}", m[2])) if m[1] else " ", t)
        types[os.path.basename(f)[:-4]] = re.findall(r"(?m)^pub (?:struct|enum|union) (\w+)$", t)
        for w in set(re.findall(r"\b[A-Za-z_]\w*", t)) - KEYWORDS:
            of.setdefault(w, set()).add(os.path.basename(f)[:-4])
    out = []
    for w, by in sorted(of.items()):
        first = ""
        if not by & PRELUDE:
            # (An import has to be used: by a type of the file, where it has one that isn't @w.)
            file = min(by, key=lambda b: (not types[b], b))
            use = next((t for t in types[file] if t != w), "")
            first = f'import "std/{file}.blz"\n' + (f"fn uses_it(x: *{use})\nend\n" if use else "")
        made = [(k, t.format(w)) for k, t in WORD.items() if k != "enum" or w[0].isupper()]
        if w[0].isupper() or w in ("string", "bool", "i64", "f64"):
            made += [("clone", WORD["fn"].format(w + "_clone")), ("member", WORD["fn"].format(w + "_zap"))]
        for kind, decl in made:
            for how, value in (("right", "1"), ("wrong", "not_there")):
                out.append((f"{folder}/w_{w}_{kind}_{how}.blz", f'{first}{decl}fn main()\n    println(f"{{{value}}} a".concat(ambient, "b"))\nend\n'))
    return out


def taken(folder):
    """For each name that std/ declares, a member's C name and a type's helpers' among them, a program that declares it and
    brings in every file of std/ that isn't in the prelude: as a struct, a function, a constant or an enum, one after another."""
    out = []
    for i, n in enumerate(std_known.taken_names(REPO)):
        kind, decl = list({k: WORD[k] for k in ("struct", "fn", "const", "enum")}.items())[i % 4]
        out.append((f"{folder}/t_{n}_{kind}.blz", "".join(f'import "std/{m}.blz"\n' for m in ("process", "os", "http", "json", "ws", "concurrency"))
                    + decl.format(n) + "fn main()\n    println(1)\nend\n"))
    return out


def said(blitzc, f, command, c, ask):
    """(exit code, what is said), the C, and why the compile started over or that it told the mistake itself ("" for neither)."""
    before, after, env = COMMANDS[command]
    env = {**{k: v for k, v in os.environ.items() if not k.startswith("BLITZ_")}, "BLITZ_HOME": REPO, "BLITZ_STD_DECLS": ask, **env}
    r = subprocess.run([blitzc, *before, f, *([] if command == "verify" else [c]), *after], cwd=REPO, capture_output=True, text=True, errors="replace", env=env, timeout=600)
    text = ""
    if os.path.exists(c):
        with open(c, errors="replace") as h: text = h.read()
        os.remove(c)
    err = r.stderr.split("\n")
    told = r.stdout.replace(c, "OUT"), "\n".join(l for l in err if not l.startswith("STDDECLS")).replace(c, "OUT")
    return (r.returncode, *told), text, "".join(l[9:] for l in err if l.startswith("STDDECLS")).replace("\t", " ").strip()


def taken_out(whole, part):
    """The first line of the C @part that isn't there in the C @whole after the lines before it, in that order ("" for none):
    the one is the other with lines taken out. (Where a line of the compiler's own is numbered from is apart.)"""
    lines = lambda t: (re.sub(r'^#line \d+ (?="<generated>")', "#line ", l) for l in t.split("\n"))
    rest = lines(whole)
    return next((l for l in lines(part) if l not in rest), "")   # (`in` reads on from where it was.)


def differs(x, y):
    """How what a compile that read a part said, y, differs from x, what one that read everything did."""
    if x[0] != y[0]: return f"{str(x[0])[:300]} with everything read, and {str(y[0])[:300]}"
    if (x[1] == "") != (y[1] == ""): return "one of the two wrote no C"
    more = taken_out(x[1], y[1])
    return f"the C isn't that of everything read with lines taken out, from {more[:200]!r} on" if more else ""


def compared(blitzc, f, command, c):
    """[exit code with everything read, why it started over or `told …`, how the two differ]"""
    x, y = (said(blitzc, f, command, f"{c}.{ask}.c", ask) for ask in ("all", "check"))
    return [str(x[0][0]), y[2] or "-", differs(x, y).replace("\n", "\\n").replace("\t", " ") or "same"]


def summary(rows):
    """{what: how many} of rows of compared()."""
    t = collections.Counter()
    for code, why, how in rows:
        kind = "accepted" if code == "0" else "refused"
        t[kind] += 1
        t[f"{kind}, " + {"asked": "read again: a question", "renames": "read again: a word of std/", "told": "told by the part", "-": "one compile"}[why.split(" ")[0]]] += 1
        t[f"{kind}, DIFFERENT"] += how != "same"
    return t


def main(argv):
    plain = [a for a in argv if not a.startswith("--")]
    opts = dict(a[2:].split("=", 1) for a in argv if a.startswith("--"))
    if len(plain) != 2 or set(opts) - {"jobs", "commands", "lists"}:
        print(__doc__.split("Usage:")[1].strip(), file=sys.stderr)
        return 2
    blitzc, out = map(os.path.abspath, plain)
    bad = 0
    for l in opts.get("lists", "rosetta,tests,broken:1:10951,broken:2:10951,left:1:6000,blocks,made,words").split(","):
        name, *args = l.split(":")
        folder = os.path.join(out, l.replace(":", "_"))
        os.makedirs(folder, exist_ok=True)
        if name in ("rosetta", "tests"):
            progs = files("rosetta/*.blz") if name == "rosetta" else files("test/*.blz", "tools/*.blz", "benchmark/*.blz", "examples/*.blz")
        else:
            made = {"broken": broken, "left": left}[name](int(args[0]), int(args[1]), folder) if args else {"blocks": blocks, "made": made_names, "words": words}[name](folder)
            for p, t in made:
                with open(p, "w", encoding="utf-8") as h: h.write(t)
            progs = [p for p, _ in made]
        for command in opts.get("commands", ",".join(COMMANDS)).split(","):
            kept = os.path.join(out, f"{command}.{l.replace(':', '_')}.tsv")
            rows = {}
            if os.path.exists(kept):
                with open(kept, encoding="utf-8") as h: rows = {r[0]: r[1:] for r in (x.rstrip("\n").split("\t") for x in h) if len(r) == 4}
            todo = [p for p in progs if p not in rows]
            with open(kept, "a", encoding="utf-8") as h, ThreadPoolExecutor(int(opts.get("jobs", 2))) as ex:
                for p, row in zip(todo, ex.map(lambda a: compared(blitzc, a[1], command, f"{folder}/{command}.{a[0]}"), enumerate(todo))):
                    rows[p] = row
                    h.write("\t".join([p, *row]) + "\n")
                    h.flush()
            t = summary(rows[p] for p in progs)
            told, again = t["refused, told by the part"], t["refused, read again: a question"] + t["refused, read again: a word of std/"]
            print(f"{command} {l}: " + ", ".join(f"{n} {k}" for k, n in sorted(t.items()) if n) + f"; of the parts that found a mistake, {100 * told / max(told + again, 1):.1f} % told it", flush=True)
            for p in progs:
                if rows[p][2] != "same":
                    bad += 1
                    print(f"  {command} {p}: {rows[p][2]}", flush=True)
    print(f"std_decls_all: {bad} DIFFERENT" if bad else "std_decls_all: ok")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
