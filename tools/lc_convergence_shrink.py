#!/usr/bin/env python3
"""
THE CAUSES of tools/lc_model_convergence.py — every unsafe program a model
accepts is shrunk, by edits that keep it accepted and unsafe in the same way, to
a smallest form, and the forms are grouped by the features left in them.

An edit is of text, and is asked of the compiler and of a run: what it takes away
was not needed. A scenario is first made plain axis by axis, as a row. "In the
same way" is the kind of the run's report (a freed read, a dead arena's use, an
Error's text in freed memory), so a form is of the hole its program was found by.
In a program with the word `unkept` no edit takes away a free, writes one with the word or without it, or undoes a callee's
keep: they say whose its failure is (Truth.whose), and one that is the word's is no hole.
A group is a guess at a cause: read its smallest program.
"""
import hashlib
import os
import random
import re
import time
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor

import lc_convergence_gen as gen

BATCH = 24


# ── The smallest program ────────────────────────────────────────────────────
class Small:
    """A program as numbered lines, so that edits of different lines compose. An edit is {line: new text, or None}."""

    def __init__(self, P=None, units=None, lines=None, cases=None):
        if P is not None:
            cases = P.cases
            units, lines = [], {}
            for text in [d for d in P.decls.values() if d] + ["\n".join(P.body)]:
                ids = []
                for l in text.split("\n"):
                    lines[len(lines)] = l
                    ids.append(len(lines) - 1)
                units.append(ids)
        self.units, self.lines, self.cases = units, lines, cases

    def program(self):
        P = gen.Program()
        P.cases = self.cases
        for i, u in enumerate(self.units[:-1]):
            ls = [self.lines[x] for x in u if self.lines[x] is not None]
            if any(l.strip() for l in ls):
                P.decls[i] = "\n".join(ls)
        P.body = [self.lines[x] for x in self.units[-1] if self.lines[x] is not None]
        return P

    def after(self, edit):
        return Small(units=self.units, lines={**self.lines, **edit}, cases=self.cases)

    def live(self, u):
        return [x for x in u if self.lines[x] is not None]

    def size(self):
        ls = [l for l in self.lines.values() if l]
        toks = sum(len(re.findall(r"\w+|[^\w\s]", l)) for l in ls)
        return len(ls), toks, sum(len(re.findall(r"&[ab]\b", l)) for l in ls)

    def spans(self, u):
        """[(first, last + 1)] of every statement of a unit, by its indentation: the lines inside it and its own `end`."""
        ls = [self.lines[x] for x in u]
        pad = [len(l) - len(l.lstrip()) for l in ls]
        out = []
        for i, l in enumerate(ls):
            if not l.strip() or re.match(r"\s*(end|else|elif)\b", l):
                continue
            j = i + 1
            while j < len(ls) and (pad[j] > pad[i] or not ls[j].strip() or (pad[j] == pad[i] and re.match(r"\s*(else|elif|end)\b", ls[j]) and j > i + 1)):
                j += 1
                if pad[j - 1] == pad[i] and re.match(r"\s*end\b", ls[j - 1]):
                    break
            out.append((i, j))
        return out

    def edits(self):
        # The parameters that only make a function wide go together.
        wide = {x: l.replace(gen.WIDE_PARAMS + ", ", "").replace(gen.WIDE_ARGS + ", ", "") for x, l in self.lines.items() if l and (gen.WIDE_PARAMS in l or gen.WIDE_ARGS in l)}
        out = [wide] if wide else []
        for n, unit in enumerate(self.units):
            u, entry = self.live(unit), n == len(self.units) - 1
            if not u:
                continue
            if not entry:
                out.append({x: None for x in u})
            for i, j in self.spans(u):
                head = self.lines[u[i]]
                if re.match(r"(@|fn |struct |union |generic )", head):
                    continue
                out.append({x: None for x in u[i:j]})
                m = re.match(r"    (\w+): ", head)
                if m and not entry and re.match(r"(@derive.*|struct .*)", self.lines[u[0]]):
                    out.append(self.without_field(u[i], m.group(1)))
                if j - i > 2 and re.match(r"\s*(end|end\)\))$", self.lines[u[j - 1]]):
                    inner = u[i + 1:j - 1]
                    if any(re.match(r"\s*else$", self.lines[x]) for x in inner):
                        k = next(y for y, x in enumerate(inner) if re.match(r"\s*else$", self.lines[x]))
                        inner = inner[:k]
                    if re.match(r"\s*match ", head):
                        arm = [x for x in inner if self.lines[x].startswith(" " * (len(head) - len(head.lstrip()) + 8))]
                        inner = arm
                    pad = len(head) - len(head.lstrip())
                    if inner:
                        cut = len(self.lines[inner[0]]) - len(self.lines[inner[0]].lstrip()) - pad
                        e = {x: None for x in u[i:j]}
                        e.update({x: self.lines[x][cut:] for x in inner if not re.match(r"\s*return j\w*$", self.lines[x])})
                        out.append(e)
                m = re.match(r"\s*(?:mut|const) (\w+): .*? = (.*)$", head)
                if m and j == i + 1:
                    uses = [x for x in u[j:] if re.search(rf"(?<![\w$.]){m.group(1)}\b", self.lines[x])]
                    if len(uses) == 1 and len(re.findall(rf"(?<![\w$.]){m.group(1)}\b", self.lines[uses[0]])) == 1:
                        e = {u[i]: None, uses[0]: re.sub(rf"(?<![\w$.]){m.group(1)}\b", lambda _: m.group(2), self.lines[uses[0]])}
                        out.append(e)
                if self.lines[u[0]].startswith("@derive(Clone)"):
                    out.append({u[0]: None})
            for x in u:
                l = self.lines[x]
                for new in simpler(l, entry):
                    out.append({x: new})
            if entry:
                out += self.merged(u) + self.forwarded(u)
            else:
                out += self.renamed_arena(u)
            m = re.match(r"fn (f\$\w+)\((.*)\)", self.lines[u[0]])
            if m and m.group(2):
                for i, d in enumerate(split_args(m.group(2))):
                    e = None if re.match(r"n\d+: i64$", d) else self.without_param(m.group(1), i)
                    if e:
                        out.append(e)
        return out + self.inlined()

    def merged(self, u):
        """Two variables of one type made one, in the entry."""
        out, seen = [], {}
        for x in u:
            m = re.match(r"mut (\w+): (.*?) = ", self.lines[x])
            if not m:
                continue
            for other in seen.setdefault(m.group(2), []):
                e = {x: None}
                for y in u:
                    if y != x and re.search(rf"\b{m.group(1)}\b", self.lines[y]):
                        l = re.sub(rf"\b{m.group(1)}\b", other, self.lines[y])
                        k = re.match(r"\s*(.*) = (.*)$", l)
                        e[y] = None if k and k.group(1) == k.group(2) else l
                out.append(e)
            seen[m.group(2)].append(m.group(1))
        return out

    def forwarded(self, u):
        """An assignment's value written where the place is read, when one later line reads it."""
        out = []
        for i, x in enumerate(u):
            m = re.match(r"\s*([\w.]+(?:\[\d\])?) = (.*)$", self.lines[x])
            if not m or m.group(1) == m.group(2):
                continue
            place = re.compile(rf"(?<![\w$.&]){re.escape(m.group(1))}(?![\w\[(]| = )")
            uses = [y for y in u[i + 1:] if place.search(self.lines[y])]
            if len(uses) == 1 and len(place.findall(self.lines[uses[0]])) == 1:
                out.append({x: None, uses[0]: place.sub(lambda _: m.group(2), self.lines[uses[0]])})
        return out

    def renamed_arena(self, u):
        """A parameter an arena is reached through, made that arena, named directly at every call."""
        m = re.match(r"fn (f\$\w+)\((.*)\)", self.lines[u[0]])
        out = []
        for i, d in enumerate(split_args(m.group(2)) if m else []):
            p, _, t = d.partition(": ")
            if t not in ("*T$Hold", "Vec<*T$Hold>", "Vec<*Arena>"):
                continue
            base = {u[0]: self.lines[u[0]].replace(d, f"{p}: *Arena")}
            for x in u[1:]:
                if re.search(rf"\b{re.escape(p)}\b", self.lines[x]):
                    base[x] = re.sub(rf"\b{re.escape(p)}(\[\d\])?(\.ar\b)?", p, self.lines[x])
            for a in ("&a", "&b"):
                e = dict(base)
                for x, l in self.lines.items():
                    at = -1 if l is None or x in u else l.find(m.group(1) + "(")
                    end = closing(l, at + len(m.group(1)) + 1) if at >= 0 else None
                    if end is not None:
                        k = at + len(m.group(1)) + 1
                        args = split_args(l[k:end])
                        e[x] = l[:k] + ", ".join(a if y == i else b for y, b in enumerate(args)) + l[end:]
                out.append(e)
        return out

    def inlined(self):
        """A function's body written at its one call, or its one expression at each."""
        out = []
        for unit in self.units[:-1]:
            u = self.live(unit)
            m = u and re.match(r"fn (f\$\w+)\((.*)\)(?: -> [^\n]*)?$", self.lines[u[0]])
            if not m:
                continue
            f, params = m.group(1), [a.split(":")[0].strip() for a in split_args(m.group(2))]
            body = [self.lines[x][4:] for x in u[1:-1]]
            calls = [x for x, l in self.lines.items() if l and x not in u and re.search(re.escape(f) + r"\(", l)]
            if not calls or any("defer " in l for l in body) or any(re.search(r"\breturn\b", l) for l in body[:-1]):
                continue
            last = body[-1] if body and body[-1].startswith("return ") else None
            e = {x: None for x in u}
            for x in calls:
                l = self.lines[x]
                at = l.index(f + "(")
                end = closing(l, at + len(f) + 1)
                args = split_args(l[at + len(f) + 1:end]) if end is not None else []
                if len(args) != len(params) or f + "(" in l[end:]:
                    break
                put = dict(zip(params, args))

                def arg(m):
                    a = put[m.group(1)]
                    return (a[1:] if m.group(2) and a.startswith("&") else a) + (m.group(2) or "")
                text = [re.sub(r"(?<![\w.$])(" + "|".join(map(re.escape, params)) + r")\b(\.)?", arg, b) if params else b for b in body]
                pad = l[:len(l) - len(l.lstrip())]
                if last:
                    e[x] = "\n".join([pad + b for b in text[:-1]] + [l[:at] + text[-1][7:] + l[end + 1:]])
                elif l.strip() == l[at:end + 1]:
                    e[x] = "\n".join(pad + b for b in text)
                else:
                    break
            else:
                if len(calls) == 1 or len(body) == 1:
                    out.append(e)
        return out

    def without_field(self, line, name):
        e = {line: None}
        for x, l in self.lines.items():
            if l is None or x == line:
                continue
            if re.match(rf"\s*[\w.$\[\]]+\.{name} = ", l):
                e[x] = None
            elif re.search(rf"\{{[^{{}}]*\b{name}: ", l):
                e[x] = re.sub(rf"\b{name}: [^,{{}}]*(?:, | (?=\}}))|, {name}: [^,{{}}]*(?= \}})", "", l)
        return e

    def without_param(self, name, i):
        e = {}
        for x, l in self.lines.items():
            at = 0 if l is None else l.find(name + "(")
            while l is not None and at >= 0:
                k = at + len(name) + 1
                end = closing(l, k)
                if end is None:
                    return None
                args = split_args(l[k:end])
                if i >= len(args):
                    return None
                new = ", ".join(a for y, a in enumerate(args) if y != i)
                l = e[x] = l[:k] + new + l[end:]
                at = l.find(name + "(", k)
        return e


def closing(l, k):
    """Where the parenthesis opened before @k closes in the line, or None."""
    depth, quoted = 1, False
    for i in range(k, len(l)):
        if l[i] == '"':
            quoted = not quoted
        elif not quoted:
            depth += (l[i] in "([{") - (l[i] in ")]}")
            if depth == 0:
                return i
    return None


def split_args(s):
    out, depth, quoted, cur = [], 0, False, ""
    for c in s:
        if c == '"':
            quoted = not quoted
        if not quoted:
            depth += (c in "([{<") - (c in ")]}>")
            if c == "," and depth == 0:
                out.append(cur.strip())
                cur = ""
                continue
        cur += c
    return out + ([cur.strip()] if cur.strip() else [])


ARENA_AT = re.compile(r"((?:concat|alloc|allocTracked|clone|new|recv|split)\()([^,()\"]+(?:\([^()]*\))?)(?=[,)])")


def simpler(l, entry):
    """The line with one expression made plainer: text that needs no arena, an arena by its own name, the arena nothing frees."""
    for m in re.finditer(r'"\w*"\.(?:concat|clone)\([^()]*\)', l):
        yield l[:m.start()] + '"lit"' + l[m.end():]
    m = re.match(r"(\s*)(?:println\()?f\$(?:c_reset|wipe2?)\(&?([\w.$\[\]]+)\)\)?$", l)
    if m:
        yield f"{m.group(1)}{m.group(2)}.reset()"
    if not entry:
        return
    for m in ARENA_AT.finditer(l):
        for a in ("&k", "&a", "&b"):
            if m.group(2) != a and not (a != "&k" and m.group(2) in ("&a", "&b", "&k")):
                yield l[:m.start(2)] + a + l[m.end(2):]
    for m in re.finditer(r"(?<=[(,= ])&?z_\w+(\[\d\])?(\.ar)?(?=[,)]|$)", l):
        for a in ("&a", "&b"):
            yield l[:m.start()] + a + l[m.end():]
    m = re.match(r"(\s*)([\w.$\[\]()]+)\.reset\(\)$", l)
    if m and m.group(2) not in ("a", "b"):
        yield m.group(1) + "a.reset()"
        yield m.group(1) + "b.reset()"
    m = re.match(r"(\s*)if (?!g0$)", l)
    if m:
        yield m.group(1) + "if g0"


class Minimiser:
    def __init__(self, tree, truth, ran, out, jobs):
        """@ran is the kind of each text's unsafe run, or None: the same for every compiler, so it is asked once."""
        self.tree, self.truth, self.ran, self.jobs, self.asked = tree, truth, ran, jobs, {}
        self.dir = os.path.join(out, "small")
        os.makedirs(self.dir, exist_ok=True)
        with open(os.path.join(self.dir, "lcv.h"), "w") as fh:
            fh.write(gen.HEADER)

    def holds(self, programs, kinds, ex):
        """[is it accepted by the model, and does its run end in the report of @kinds] of each."""
        texts = [p.text() for p in programs]
        new = {}
        for t, p in zip(texts, programs):
            if t not in self.asked and t not in new:
                new[t] = p

        def accepted(t):
            path = os.path.join(self.dir, hashlib.sha256(t.encode()).hexdigest()[:20] + ".blz")
            with open(path, "w") as fh:
                fh.write(t)
            v = self.tree.judge(path)
            os.remove(path)
            return v["model"] == "ACCEPTED" and v["shipped"] != "REFUSED"
        for t, ok in zip(new, ex.map(accepted, new)):
            self.asked[t] = ok
        left = [t for t in new if self.asked[t] and t not in self.ran]
        bs = [left[i:i + BATCH] for i in range(0, len(left), BATCH)]
        for b, res in zip(bs, ex.map(lambda ib: self.truth.batch([new[t] for t in ib[1]], f"m{ib[0]}", True), enumerate(bs))):
            for t, r in zip(b, self.truth.whose(res, [new[t] for t in b], f"w{len(self.ran)}")):
                self.ran[t] = r["kind"] if r["truth"] == "UNSAFE" else None
        return [self.asked[t] and self.ran[t] == k for t, k in zip(texts, kinds)]

    def rows(self, programs, kind):
        """{id: the plainest row found} of scenario programs: an axis is set to a value listed before its own, as long
        as the program is still accepted and still unsafe. The axes left off plain are what it takes."""
        at = {i: P.row for i, P in programs.items()}
        left = set(at)
        with ThreadPoolExecutor(self.jobs) as ex:
            while left:
                todo = []
                for i in sorted(left):
                    row = at[i]
                    for a, v in row.items():
                        order = gen.ORDER[a]
                        for w in order[:order.index(v)]:
                            new = dict(row, **{a: w})
                            if gen.why_not(new) is None:
                                todo.append((i, new))
                ok = self.holds([gen.scenario(new, programs[i].forms) for i, new in todo], [kind[i] for i, _ in todo], ex)
                left = set()
                for (i, new), g in zip(todo, ok):
                    # The first that holds and is plainer than what is held now; the next round goes on from it.
                    if g and gen.rank(new) < gen.rank(at[i]):
                        at[i] = new
                        left.add(i)
        return at

    def run(self, programs, kind, rounds=14):
        """{id: the smallest Small found}. Every edit is asked alone; the ones that hold are then taken together, as
        many as hold together."""
        at = {i: Small(P) for i, P in programs.items()}
        left = set(at)
        with ThreadPoolExecutor(self.jobs) as ex:
            for _ in range(rounds):
                todo = []
                for i in sorted(left):
                    s = at[i]
                    for e in s.edits():
                        n = s.after(e)
                        if n.size() < s.size() and gen.word_of(n.program().text()) == gen.word_of(s.program().text()):
                            todo.append((i, e, n))
                ok = self.holds([n.program() for _, _, n in todo], [kind[i] for i, _, _ in todo], ex) if todo else []
                good = defaultdict(list)
                for (i, e, n), g in zip(todo, ok):
                    if g:
                        good[i].append((n.size(), e))
                left = set(good)
                if not left:
                    break
                plans = {}
                for i, es in good.items():
                    es.sort(key=lambda x: (x[0], sorted(x[1])))
                    plans[i] = [e for _, e in es]
                # The edits that fit together, all of them, else the first half, and so on to the best one alone.
                while plans:
                    tries = {}
                    for i, es in plans.items():
                        e = {}
                        for x in es:
                            if not set(x) & set(e):
                                e.update(x)
                        tries[i] = at[i].after(e)
                    ids = sorted(tries)
                    for i, g in zip(ids, self.holds([tries[i].program() for i in ids], [kind[i] for i in ids], ex)):
                        if g:
                            at[i] = Small(tries[i].program())      # numbered afresh: an edit may have written several lines in one
                            del plans[i]
                        else:
                            plans[i] = plans[i][:max(1, len(plans[i]) // 2)]
        return at


# ── What is left in it ──────────────────────────────────────────────────────
FEATURES = [("cleanup", r"allocTracked\("), ("derived clone", r"@derive\(Clone"), ("channel", r"Channel<"), ("task", r"\bspawn\("), ("C", r"@extern"),
            ("closure", r"\bfn\(\w+: "), ("loop", r"\n\s+for "), ("branch", r"\n\s+if "), ("match", r"\n\s+match "), ("with block", r"with arena"),
            ("defer", r"\bdefer "), ("f-string", r'\bf"'), ("map", r"HashMap<"), ("element", r"\w\[\d\]"), ("raw address", r"\braw\("),
            ("a cleanup that frees", r"self\.\w+\.reset\("), ("arena reached through an object", r"(?<!self)\.ar\.(?:reset|destroy)|[(,] ?[\w.\[\]]+\.ar[,)]"), ("arena in a container", r"Vec<\*Arena>"), ("arena name set twice", r"mut \w+: \*Arena"),
            ("value returned by a callee", r"\nfn \w+\([^\n]*\) -> (?!i64)[^\n]*"), ("slot handed to a callee", r"\nfn (?!\w+_destroy)\w+\([^\n]*\*Slot"),
            ("arena handed to a callee", r"\nfn \w+\([^\n]*\*Arena"), ("Result", r"Result<"),
            ("read in a condition", r"\n\s*(?:if|elif) (?!g[01]\b|not g[01]\b|not \w+\.ok\b|\w+\.ok\b|1 ==|const |\*p ==)"), ("error text", r"\.error\b|= Error\("),
            ("test rows", r'\ntest "'), ("a body that never returns", r"exit\(0\)"), ("arena handed by value", r"\nfn \w+\([^\n]*: \w*OwnH\b"), ("256 parameters", r"n255: i64"),
            ("address of a local", r"(?:[=(,] ?)&[xz]_?\d*\b(?!\.)"), ("name set through an alias", r"\{ ar: null \}"), ("derived helper", r"@derive\((?:Show|Equal|Hash)"),
            ("address handed to a task", r"spawn\([^\n]*[(,] ?&(?!k\b|[ab]\b)\w"), ("raw index", r"\braw\(\w+\.data\["), ("`?`", r"\w\)?\?\n"),
            ("deque", r"Deque<"), ("pool", r"Pool<"), ("generic", r"\ngeneric "), ("closure std calls", r"\b(?:Vec_(?:sort|fold|map)|Pool_with)\b"),
            ("a cleanup that registers another", r"allocTracked\(self\.")]


def features(text):
    t = "\n" + text
    n = len(re.findall(r"allocTracked\(", t))
    out = [f for f, p in FEATURES if re.search(p, t)]
    for call in re.findall(r"(?m)^ .*?\b(?!fn\b)\w+\(([^\n]*)\)", t):
        twice = [a for a, k in Counter(split_args(call)).items() if k > 1]
        out += ["one arena under two parameters"] * any(re.match(r"&[a-d]$", a) for a in twice) + ["one slot under two parameters"] * any(re.match(r"&?[ct]_?\d", a) for a in twice)
    for body in re.findall(r"(?ms)^fn (?!main\b)\w+\([^\n]*\n(.*?)^end", t):
        if re.search(r"\.\w+ = ", body) and re.search(r"reset\(|wipe\w*\(", body):
            out.append("a callee stores and frees")
    out = list(dict.fromkeys(out))
    return tuple(["two cleanups" if f == "cleanup" and n > 1 else f for f in out])


def causes(sets, trees, truth, o):
    """The accepted unsafe programs of each compiler, each shrunk, and grouped by what is left: {compiler: ...}."""
    ran, out = {}, {}
    found = {t.name: [] for t in trees}
    for s in sets:
        for r in s.rows():
            for t in trees:
                if r["run"]["truth"] == "UNSAFE" and r["by"][t.name]["model"] == "ACCEPTED":
                    found[t.name].append((s, r["id"], r["run"]["kind"]))
    for t in trees:
        pick = random.Random("causes").sample(found[t.name], min(o.shrink, len(found[t.name])))
        m, t0 = Minimiser(t, truth, ran, o.out, o.jobs), time.time()
        progs = {f"{s.name}/{i}": s.again(i) for s, i, _ in pick}
        kind = {f"{s.name}/{i}": k for s, i, k in pick}
        rows = m.rows({i: P for i, P in progs.items() if P.row}, kind)
        # Two programs of one plainest row are one program from here on.
        kept, same = {}, defaultdict(list)
        for i, P in progs.items():
            P = gen.scenario(rows[i], P.forms) if i in rows else P
            first = same[P.text(), kind[i]]
            first.append(i)
            if len(first) == 1:
                kept[i] = P
        small = m.run(kept, kind)
        forms = defaultdict(list)
        for ids in same.values():
            text = small[ids[0]].program().text()
            forms[gen.canonical(text)].append((text, ids))
        groups = defaultdict(list)
        for members in forms.values():
            text = min((x for x, _ in members), key=len)
            again = truth.single(text, "confirm")
            groups[features(text)].append({"text": text, "programs": sorted(i for _, ids in members for i in ids), "run": again["why"], "confirmed": again["truth"] == "UNSAFE" and again["kind"] in {kind[i] for _, ids in members for i in ids}, "kind": again["kind"]})
        out[t.name] = {"accepted": len(found[t.name]), "shrunk": len(pick), "forms": len(forms), "groups": grouped(groups)}
        print(f"shrunk {len(pick)} of the {len(found[t.name])} unsafe programs {t.name}'s model accepts, to {len(forms)} forms in {len(out[t.name]['groups'])} groups: {len(m.asked)} programs asked, {time.time() - t0:.0f} s", flush=True)
    return out


def grouped(groups):
    """The groups of {features left: forms}, the ones met most often first.

    A form left with everything a simpler one is left with, and more, is counted under the simpler one, which is the
    simplest explanation of it. What that hides comes up when the simpler one is fixed."""
    out = dict(groups)
    for k in sorted(groups, key=lambda k: (len(k), k)):
        under = next((q for q in sorted(out, key=lambda q: (len(q), q)) if len(q) < len(k) and set(q) < set(k)), None)
        if under is not None:
            out[under] = out[under] + out.pop(k)
    return sorted(({"features": list(k), "programs": sum(len(f["programs"]) for f in v), "forms": sorted(v, key=lambda f: len(f["text"]))} for k, v in out.items()),
                  key=lambda g: (-g["programs"], g["features"]))


def cause_report(found, trees, o):
    d = os.path.join(o.out, "causes")
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "lcv.h"), "w") as fh:
        fh.write(gen.HEADER)
    for t in trees:
        c = found[t.name]
        print(f"\n{t.name}: {c['accepted']} accepted unsafe programs, {c['shrunk']} shrunk, {c['forms']} smallest forms, {len(c['groups'])} groups by the simplest features left in them")
        once = sum(g["programs"] == 1 for g in c["groups"])
        if c["shrunk"]:
            print(f"  groups met once: {once}, so about {100 * once / c['shrunk']:.0f}% of the next accepted unsafe programs would be of a group not met yet (Good-Turing)")
        for i, g in enumerate(c["groups"]):
            path = os.path.join(d, f"{t.name}_{i:02d}.blz")
            with open(path, "w") as fh:
                fh.write(g["forms"][0]["text"])
            odd = "" if all(f["confirmed"] for f in g["forms"]) else "  NOT CONFIRMED ALONE"
            print(f"  {g['programs']:>4} programs {len(g['forms']):>3} forms  {', '.join(g['features']) or 'no feature'} [{g['forms'][0]['kind']}]  ({path}){odd}")
