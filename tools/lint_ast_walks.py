#!/usr/bin/env python3
"""THE KINDS THAT A WALK STOPS AT ARE THE ONES THAT ITS PASS ACTS AT.

WHAT IT GUARDS. An ASTWalk (src/parser.blz) stops only at the kinds of node it was made with, and leaves out every
subtree without one. A pass that acts at a kind its walk wasn't made with never sees it, and nothing says so: the
program is accepted, or compiled to something else.

WHAT IT READS, in src/ without its tests: each ASTWalk.new with its kinds, and each loop over `<walk>.next()`, in the
function that made the walk, in one that is handed it, or through the field that holds it. A loop ACTS AT the kinds
that it asks its node for (`n.type == NodeType.K`, `!=`, `match n.type`), and at the calls no node spells where it
reads them (ASTNode_emitted_n). What it hands the whole node to, as a statement, belongs to the loop, unless that
function goes on with a walk of its own (it calls itself).

THE RULE.
  1. Each kind that the loop acts at is one that its walk stops at.
  2. Each kind that the walk stops at and the loop never asks for has a line in tools/ast_walks.tsv, which says what
     is done there: `<file>:<function> <walk>`, the kinds with commas, the reason, with a tab between. No other line is there.
A walk that stops everywhere (AST_every_kind) leaves nothing out, and is not held.

WHAT IT CAN'T FIND: a kind that a loop acts at without asking for it and that neither its walk nor its line names.

Usage:
  tools/lint_ast_walks.py [repo-root]
  tools/lint_ast_walks.py --self-test [repo-root]     each kind of each walk left out in turn has to be told
"""
# EVIDENCE(ast-walk-lint): a loop's kinds against its walk's
import glob
import os
import re
import sys

FN = re.compile(r"^(?:pub )?(?:generic )?fn (\w+)(.*)$")
EMITS, EVERY = "emitted", "every"
NEW = re.compile(r"(?:mut (\w+): ASTWalk = |([\w.]+) = |(\w+): )ASTWalk(?:\.|_)new\(")
NEXT = re.compile(r"(?:const|mut) (\w+): \*ASTNode = (?:ASTWalk_next\(&?([\w.]+)\)|([\w.]+)\.next\(\))")


def functions(sources):
    """{name: (file, header, [body lines])} of every function of src/."""
    out = {}
    for file, text in sources.items():
        name = None
        for l in text.split("\n"):
            m = FN.match(l)
            if m:
                name = m.group(1)
                out[name] = (file, m.group(2), [])
            elif l == "end":
                name = None
            elif name and not l.lstrip().startswith("//"):
                out[name][2].append(l)
    return out


def arguments(text, at):
    """The arguments of the call whose `(` is at text[at]."""
    out, depth, start = [], 0, at + 1
    for i in range(at, len(text)):
        if text[i] in "([{":
            depth += 1
        elif text[i] in ")]}":
            depth -= 1
            if depth == 0:
                return [a.strip() for a in out + [text[start:i]] if a.strip()]
        elif text[i] == "," and depth == 1:
            out.append(text[start:i])
            start = i + 1
    return None


def kinds(expr, body, fns):
    """The kinds an expression of a walk's names; None where a part of it is not understood."""
    out = set()
    for t in expr.split("|"):
        t = t.strip()
        m = re.fullmatch(r"AST_kind_bit\(NodeType\.(\w+)\)", t)
        if m:
            out.add(m.group(1))
            continue
        if t == "AST_emits_bit()" or t == "AST_every_kind()":
            out.add(EMITS if "emits" in t else EVERY)
            continue
        m = re.fullmatch(r"(\w+)\(\)", t)
        if m and m.group(1) in fns:
            of = [l.strip()[7:] for l in fns[m.group(1)][2] if l.strip().startswith("return ")]
        else:
            of = [d.group(1) for l in body for d in [re.match(rf"\s*const {re.escape(t)}: u64 = (.*)", l)] if d]
        got = kinds(of[0], [], fns) if len(of) == 1 else None
        if got is None:
            return None
        out |= got
    return out


def params(header):
    return re.findall(r"(\w+): (\*?\w+)", header.split("->")[0])


def asked(n, body, fns, seen):
    """The kinds that lines @body ask the node @n for."""
    out, names = set(), {rf"{n}\.type"}
    for l in body:
        m = re.match(rf"\s*(?:const|mut) (\w+)(?:: NodeType)? = {n}\.type\s*$", l)
        if m:
            names.add(m.group(1))
    of = "(?:" + "|".join(sorted(names)) + ")"
    match = None
    for l in body:
        out |= set(re.findall(rf"(?<![\w.]){of} [!=]= NodeType\.(\w+)", l))
        if re.search(rf"\bASTNode_emitted_(?:n|at)\((?:[\w.]+, )?{n}\b", l):
            out.add(EMITS)
        pad = len(l) - len(l.lstrip())
        if re.match(rf"\s*match {of}\s*$", l):
            match = pad
        elif match is not None and pad <= match:
            match = None
        elif match is not None and l.lstrip().startswith("case "):
            out |= set(re.findall(r"NodeType\.(\w+)", l.split("=>")[0]))
        m = re.match(r"\s*(\w+)\(", l)
        if m and m.group(1) in fns and m.group(1) not in seen:
            header, inner = fns[m.group(1)][1:]
            args = arguments(l, m.end() - 1) or []
            if n in args and not any(re.search(rf"\b{m.group(1)}\(", i) for i in inner):
                out |= asked(params(header)[args.index(n)][0], inner, fns, seen | {m.group(1)})
    return out


def walks(sources):
    """[(place, the kinds of the walks it is over, the kinds it asks for)] of each loop, and what is not understood."""
    fns, faults = functions(sources), []
    made, held = {}, {}       # (function, variable) and field -> [kinds]
    for name, (file, header, body) in fns.items():
        for l in body:
            for m in re.finditer(r"ASTWalk(?:\.|_)new\(", l):
                into = [w for w in NEW.finditer(l) if w.end() == m.end()]
                args = arguments(l, m.end() - 1)
                want = kinds(args[1], body, fns) if args and len(args) == 2 else None
                if not into or want is None:
                    faults.append(f"src/{file}.blz: {name} makes a walk whose kinds or whose name can't be read: {l.strip()[:120]}")
                elif into[0].group(1):
                    made.setdefault((name, into[0].group(1)), []).append(want)
                else:
                    held.setdefault((into[0].group(2) or into[0].group(3)).split(".")[-1], []).append(want)
    # A walk that is handed on is the parameter's too.
    more = True
    while more:
        more = False
        for name, (file, header, body) in fns.items():
            if name.startswith("ASTWalk_"):
                continue
            for l in body:
                for m in re.finditer(r"(\w+)\(", l):
                    if m.group(1) not in fns or m.group(1).startswith("ASTWalk_"):
                        continue
                    ps = params(fns[m.group(1)][1])
                    if "*ASTWalk" not in [t for _, t in ps]:
                        continue
                    for a, (p, t) in zip(arguments(l, m.end() - 1) or [], ps):
                        if t != "*ASTWalk":
                            continue
                        a = a.lstrip("&")
                        got = held.get(a.split(".")[-1], []) if "." in a else made.get((name, a), [])
                        have = made.setdefault((m.group(1), p), [])
                        new = [w for w in got if w not in have]
                        have += new
                        more = more or bool(new)
    loops, read = [], set()
    for name, (file, header, body) in fns.items():
        if name.startswith("ASTWalk_"):
            continue
        for i, l in enumerate(body):
            m = NEXT.search(l)
            if not m:
                if re.search(r"\.next\(\)", l) and re.search(r"walk|ASTWalk", l):
                    faults.append(f"src/{file}.blz: {name} reads a walk in a form this check can't: {l.strip()[:120]}")
                continue
            w = m.group(2) or m.group(3)
            key = w.split(".")[-1] if "." in w else (name, w)
            wants = held.get(key) if "." in w else made.get(key)
            if not wants:
                if "." in w or any(p == w and t == "*ASTWalk" for p, t in params(header)):
                    faults.append(f"src/{file}.blz: {name} goes over `{w}`, and no ASTWalk.new was found for it")
                continue
            read.add(key)
            # The loop ends where a line stands further out than the `next`.
            pad, inner = len(l) - len(l.lstrip()), []
            for b in body[i + 1:]:
                if b.strip() and len(b) - len(b.lstrip()) < pad:
                    break
                inner.append(b)
            loops.append((f"{file}:{name} {w}", w, wants, asked(m.group(1), inner, fns, {name})))
    for key in [k for k in made if k not in read] + [k for k in held if k not in read]:
        if isinstance(key, str) or not handed(key, fns):
            faults.append(f"src/: no loop was found over the walk `{key if isinstance(key, str) else ' '.join(key)}`")
    return loops, faults


def handed(key, fns):
    """Does the function that made the walk hand it to another?"""
    return any(re.search(rf"\w\([^)]*&?\b{key[1]}\b[,)]", l) for l in fns[key[0]][2])


def judge(sources, table):
    loops, faults = walks(sources)
    rows = {}
    for no, l in enumerate(table.split("\n"), 1):
        if not l or l.startswith("#"):
            continue
        c = l.split("\t")
        if len(c) != 3 or len(c[2]) < 8 or c[0] in rows:
            faults.append(f"tools/ast_walks.tsv:{no}: a line is a loop (<file>:<function> <walk>), once, its kinds and a reason, with a tab between: {l[:80]}")
            continue
        rows[c[0]] = (set(c[1].split(",")), no)
    rest = {}
    for place, w, wants, acts in loops:
        for want in wants:
            if EVERY in want:
                continue
            for k in sorted(acts - want):
                faults.append(f"src/{place}: acts at {k}, and its walk is not made with it: no such node ever comes. Add it to the walk's kinds.")
            rest.setdefault(place, set()).update(want - acts)
    for place, left in sorted(rest.items()):
        said, no = rows.pop(place, (set(), 0))
        for k in sorted(left - said):
            faults.append(f"src/{place}: its walk stops at {k}, and the loop never asks for it: take it out of the walk's kinds, or say in tools/ast_walks.tsv what is done there")
        for k in sorted(said - left):
            faults.append(f"tools/ast_walks.tsv:{no}: `{place}` is said to act at {k} without asking for it, and "
                          "its walk doesn't stop there, or the loop asks: put it back into the walk's kinds, or take it out of the line")
    for place, (_, no) in rows.items():
        faults.append(f"tools/ast_walks.tsv:{no}: src/ has no loop over a walk with kinds in `{place}`: take the line out")
    return faults, loops


def read(repo):
    sources = {}
    for p in sorted(glob.glob(os.path.join(glob.escape(repo), "src", "*.blz"))):
        if not p.endswith("_test.blz"):
            with open(p, encoding="utf-8") as f:
                sources[os.path.basename(p)[:-4]] = f.read()
    with open(os.path.join(repo, "tools", "ast_walks.tsv"), encoding="utf-8") as f:
        return sources, f.read()


def self_test(repo):
    sources, table = read(repo)
    bad, n = [], 0
    # Every kind that a line making a walk names, or a list that such a line reads, left out in turn.
    named = {m for t in sources.values() for l in t.split("\n") if re.search(r"ASTWalk(?:\.|_)new\(", l) for m in re.findall(r"\b\w+\b", l)}
    for file, text in sources.items():
        lines = text.split("\n")
        for i, l in enumerate(lines):
            d = re.match(r"\s*const (\w+): u64 = ", l)
            r = l.startswith("    return AST_kind_bit(") and re.match(r"fn (\w+)\(\) -> u64", lines[i - 1])
            if not (re.search(r"ASTWalk(?:\.|_)new\(", l) or (d and d.group(1) in named) or (r and r.group(1) in named)):
                continue
            for m in re.finditer(r"AST_kind_bit\(NodeType\.\w+\)|AST_emits_bit\(\)|AST_call_kinds\(\)", l):
                n += 1
                # (A list of nothing is a walk that stops nowhere.)
                less = l[:m.start()] + "AST_none()" + l[m.end():]
                changed = {**sources, file: "\n".join(lines[:i] + [less] + lines[i + 1:]),
                           "zz": "fn AST_none() -> u64\n    return AST_kind_bit(NodeType.Zz)\nend\n"}
                told = [f for f in judge(changed, table)[0] if " Zz," not in f]
                if not told:
                    bad.append(f"src/{file}.blz:{i + 1} without {m.group(0)} isn't told")
    rows = [i for i, l in enumerate(table.split("\n")) if l and not l.startswith("#")]
    for i in rows:
        lines = table.split("\n")
        if not judge(sources, "\n".join(lines[:i] + lines[i + 1:]))[0]:
            bad.append(f"nothing is told without the line of `{lines[i].split(chr(9))[0]}`")
    head = "fn Zz(arena: *Arena, d: *ASTNode)\n    mut walk: ASTWalk = ASTWalk.new(arena, AST_kind_bit(NodeType.IfStmt))\n    walk.from(d)\n    loop\n        const n: *ASTNode = walk.next()\n        if n == null return end\n"
    plants = {
        "a kind asked for with `==`": "        if n.type == NodeType.IfStmt or n.type == NodeType.ForStmt Zz_do(n.left) end\n",
        "a kind asked for with `!=`": "        if n.type == NodeType.IfStmt continue end\n        if n.type != NodeType.ForStmt continue end\n",
        "an arm of a match": "        match n.type\n            case NodeType.IfStmt => Zz_do(n.left)\n            case NodeType.ForStmt => Zz_do(n.left)\n            case _ => return\n        end\n",
        "a kind asked for through a name": "        const t: NodeType = n.type\n        if t == NodeType.IfStmt or t == NodeType.ForStmt Zz_do(n.left) end\n",
        "a kind asked for where the node is handed": "        if n.type == NodeType.IfStmt continue end\n        Zz_do(n)\n",
        "the calls no node spells": "        if n.type == NodeType.IfStmt continue end\n        for i in 0 .. ASTNode_emitted_n(n)\n        end\n",
        "a kind that nothing is said of": "        Zz_do(n.left)\n",
    }
    do = "fn Zz_do(x: *ASTNode)\n    if x.type == NodeType.ForStmt return end\nend\n"
    for what, body in plants.items():
        if not judge({**sources, "zz": head + body + "    end\nend\n" + do}, table)[0]:
            bad.append(f"{what} isn't told")
    fine = "        if n.type == NodeType.IfStmt Zz_do(n.left) end\n"
    for f in judge({**sources, "zz": head + fine + "    end\nend\n" + do}, table)[0]:
        bad.append(f"a loop that asks for what its walk stops at is told: {f}")
    return bad, n, len(plants)


def main(argv):
    test = argv[:1] == ["--self-test"]
    argv = argv[1:] if test else argv
    repo = argv[0] if argv else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if test:
        bad, n, p = self_test(repo)
        print("\n".join("✗ lint_ast_walks self-test: " + b for b in bad) or f"✅ lint_ast_walks self-test: each of {n} kinds left out of its walk is told, each line is needed, and {p} plants are told")
        return 1 if bad else 0
    faults, loops = judge(*read(repo))
    if argv[1:] == ["--list"]:
        for place, w, wants, acts in sorted(loops):
            print(f"{place}\tstops {[sorted(x) for x in wants]}\tasks {sorted(acts)}")
    held = sum(1 for l in loops if not any(EVERY in w for w in l[2]))
    print("\n".join(faults) or f"✅ each of the {held} loops over a walk with kinds acts at the ones its walk stops at ({len(loops) - held} more stop everywhere)")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
