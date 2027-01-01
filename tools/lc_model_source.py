"""
THE LIFETIME MODEL'S SOURCE, AS THE LINTS OF IT READ IT: its functions, which of them a walk reaches, and the fields of a struct
that a function reads and writes. It goes by names: a method is each function of that name, but where its receiver's type is written.
"""
import collections, glob, os, re, sys

WALK = "Lcm_groupWalk"
# What makes a walk again, and what writes for it: no part of a walk.
REPLAY = ("lcm_again.blz", "lcm_note.blz")
MUTATES = r"push|insert|insertAt|remove|removeAt|truncate|clear|set|sort|pop|extend"


def code(line):
    """The line without its comment and its texts; of an f-string, what it reads."""
    if '"' not in line and "//" not in line: return line
    def text(m): return " ".join(re.findall(r"\{([^{}]*)\}", m[0])) if m[0][0] == "f" else '""'
    return re.sub(r"//.*", "", re.sub(r'(?:\bf)?"(?:[^"\\]|\\.)*"', text, line))


class Source:
    def __init__(self, src):
        # fn: the model's functions. outer: those of each other file that names the model's program, which no walk calls and which may fill it.
        self.fn, self.outer, self.text, self.held = {}, {}, {}, {}
        files = [f for f in sorted(glob.glob(os.path.join(src, "*.blz"))) if not f.endswith("_test.blz")]
        self.files = files
        for path in files:
            name = os.path.basename(path)
            lines = [code(l) for l in open(path, encoding="utf-8").read().split("\n")]
            self.text[name] = "\n".join(lines)
            into = self.fn if name.startswith(("lcm_", "lc_")) or name == "main.blz" else self.outer
            if into is self.outer and not re.search(r"\bLcmProg\b", self.text[name]): continue
            for m in re.finditer(r"^(?:pub )?(?:generic )?fn (\w+)[^\n]*\n.*?^end$", self.text[name], re.M | re.S):
                into[m[1]] = (name, m[0])
        methods = collections.defaultdict(set)
        for n in self.fn:
            if "_" in n: methods[n.split("_", 1)[1]].add(n)
        self.calls = {}
        for n, (_, t) in self.fn.items():
            t = t.split("\n", 1)[1]
            self.calls[n] = {w for w in re.findall(r"\b\w+\b", t) if w in self.fn}
            # (`Vec.new(…)` is Vec's, and a method of a value whose type is written here is that type's; of another value any type's.)
            types = dict(re.findall(r"\b(\w+): \*?(\w+)", self.fn[n][1]))
            for of, w in re.findall(r"(?<![\w.])(\w+)\.(\w+)\(", t):
                of = types.get(of, of)
                self.calls[n] |= {f"{of}_{w}"} & set(self.fn) if of[:1].isupper() else methods.get(w, set())
            for w in re.findall(r"\.ask\.(\w+)\(", t): self.calls[n].add(f"Ask_{w}")
            for w in re.findall(r"(?:\]|\)|\.\w+(?<!\.ask))\.(\w+)\(", t): self.calls[n] |= methods.get(w, set())
            self.calls[n] &= set(self.fn)

    def reached(self, root):
        seen, todo = {root}, [root]
        while todo:
            for y in self.calls[todo.pop()]:
                if y not in seen and self.fn[y][0] not in REPLAY:
                    seen.add(y)
                    todo.append(y)
        return seen

    def fields(self, struct):
        for t in self.text.values():
            m = re.search(r"^(?:pub )?struct " + struct + r"\n(.*?)^end", t, re.M | re.S)
            if m: return re.findall(r"^    (\w+): ", m[1], re.M)
        sys.exit(f"lc_model_source: no struct {struct}")

    def holders(self, struct):
        """The names of the fields that hold a `struct`, in any struct of src/."""
        if struct not in self.held: self.held[struct] = sorted({w for t in self.text.values() for w in re.findall(r"^    (\w+): \*?" + struct + r"$", t, re.M)})
        return self.held[struct]

    def uses(self, name, struct):
        """(the fields of a `struct` that function `name` reads, {those it writes: with what})"""
        t = (self.fn.get(name) or self.outer[name])[1]
        vs = "|".join(set(re.findall(r"\b(\w+): \*?" + struct + r"\b", t)) or {"-"})
        reads, writes = set(), collections.defaultdict(list)
        # (By a field that holds one too: `f.sh`, `env.model`.)
        held = "|".join(self.holders(struct)) or "-"
        at = r"(?<![\w.])(?:" + vs + r")" + (r"|\.(?:" + held + ")" if struct == "LcmProg" else "")
        for m in re.finditer(r"(&?)(?:\w+(?=\.(?:" + held + r")\.))?(?:" + at + r")\.(\w+)\b(?!\()", t):
            f, k = m[2], m.end()
            while t[k:k + 1] == "[":
                deep = 0
                while True:
                    deep += (t[k] == "[") - (t[k] == "]")
                    k += 1
                    if deep == 0: break
            w = re.match(r"(?:\.\w+)* = ([^\n]*)", t[k:])
            c = re.match(r"\.(?:" + MUTATES + r")\(([^\n]*)\)", t[k:])
            by = re.search(r"\b(?:Vec_push|Lcm_add_uniq|LcmNote_sort)(?:<[^()\n]*>)?\($", t[:m.start() + 1] if not m[1] else t[:m.start()])
            if w: writes[f].append(w[1].strip())
            elif c: writes[f].append(c[1].strip())
            elif by: writes[f].append("pushed")
            else: reads.add(f)
        return reads, writes
