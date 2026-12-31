#!/usr/bin/env python3
"""closure_param_grid.py — renaming a closure parameter changes no program.

A closure parameter shadows whatever else its name means: a function, a generic
template, an intrinsic. A reader of a call that finds what it names by comparing
names asks the wrong thing, and no list of those readers stays complete: #1472
and #1508 each fixed one, and #1544 found six more. So the property is asked of
the program instead.

One program holds a higher-order function for each KIND of name and each SITE a
call can stand in, its closure parameter named as the kind says. Its twin is the
same program with each of those parameters named `zz`. Both must be accepted, and
print the same.

    tools/closure_param_grid.py <blitzc>       # default: build/blitzc
"""
import os
import re
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# What else the parameter's name means: a declaration (its name is NAME), or, with
# none, a name of the language or the runtime.
DECLARED = {
    "plain": "fn NAME(v: i64) -> i64\n    return v * 1000\nend\n",
    "arity": "fn NAME() -> i64\n    return 5\nend\n",
    "bool": "fn NAME(v: i64) -> bool\n    return v > 0\nend\n",
    "result": "fn NAME(v: i64) -> Result<i64>\n    return Ok(v)\nend\n",
    "void": "fn NAME(v: i64)\n    println(v)\nend\n",
    "generic": "generic fn NAME<T>(v: T) -> T\n    return v\nend\n",
    "generic_result": "generic fn NAME<T>(v: T) -> Result<T>\n    return Ok(v)\nend\n",
    "allocs": 'fn NAME(v: i64) -> i64 allocs\n    const s: string = "a".concat(ambient, "b")\n    return v + s.length\nend\n',
    "effect": "fn NAME(v: i64) -> i64 performs fs\n    return v\nend\n",
    "contract": "fn NAME(v: i64) -> i64\n    require v > 100\n    return v\nend\n",
    "arena_first": "fn NAME(a: *Arena, v: i64) -> i64\n    a.reset()\n    return v\nend\n",
}
LANGUAGE = ["exit", "abs", "sleep", "min", "assert", "assertEq", "assertOk", "print", "eprintln"]
SITES = {
    "value": "    const w: i64 = F(x)\n    return w + 1\n",
    "inferred": "    const w = F(x)\n    return w + 1\n",
    "return": "    return F(x)\n",
    "argument": "    return id(F(x)) + 1\n",
    "operand": "    return F(x) + F(x + 1)\n",
    "statement": "    F(x)\n    return x\n",
    "pipeline": "    return x |> F()\n",
    "closure": "    return ap(x, fn(k: i64) -> i64 return F(k) + 1 end)\n",
    "defer": "    defer F(x)\n    return x\n",
    "if": "    if F(x) > 2 return 1 end\n    return 0\n",
    "match": "    match F(x)\n        case 3 => return 33\n        case _ => return 44\n    end\n",
    "fstring": '    with arena(256) as a\n        const s: string = f"v {F(x)}"\n        return s.length\n    end\n',
    "bound": "    mut t: i64 = 0\n    for i in 0 .. F(x)\n        t = t + i\n    end\n    return t\n",
    "field": "    const p: P = P { n: F(x) }\n    return p.n\n",
    "index": "    const v: Vec<i64> = Vec.filled(q, 9, 4)\n    return v[F(x)]\n",
    # A binding that shadows the parameter in turn, one of each kind.
    "by_with": "    with arena(256) as SHADOW\n        const s: string = \"a\".concat(&SHADOW, \"b\")\n        return s.length + x\n    end\n",
    "by_for": "    mut t: i64 = F(x)\n    for SHADOW in 0 .. F(x)\n        t = t + SHADOW\n    end\n    return t + F(x)\n",
    "by_match": "    const r: Result<i64> = Ok(x)\n    match r\n        case Ok(SHADOW) => return SHADOW + 1\n        case Error(_) => return F(x)\n    end\n",
    "by_if_const": "    const r: Result<i64> = Ok(x)\n    if const Ok(SHADOW) = r\n        return SHADOW + 1\n    end\n    return F(x)\n",
    "by_destructure": "    const w: i64 = F(x)\n    if w > 0\n        const { n: SHADOW } = P { n: w }\n        return SHADOW + 1\n    end\n    return F(x)\n",
    "by_closure_param": "    return ap(x, fn(SHADOW: i64) -> i64 return SHADOW + 1 end) + F(x)\n",
    "shadowed": "    mut t: i64 = F(x)\n    if t > 0\n        const SHADOW: i64 = 7\n        t = t + SHADOW\n    end\n    return t + F(x)\n",
}
COMMON = """struct P
    n: i64
end
fn id(n: i64) -> i64
    return n
end
fn ap(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end
"""


def program(rename):
    out, main = [COMMON], []
    kinds = [(k, f"nm_{k}", d.replace("NAME", f"nm_{k}")) for k, d in DECLARED.items()] + [(f"lang_{n}", n, "") for n in LANGUAGE]
    for kind, name, decl in kinds:
        out.append(decl)
        p = "zz" if rename else name
        for site, body in SITES.items():
            fn = f"hof_{kind.lower()}_{site}"
            text = re.sub(r"\bF\(", p + "(", body).replace("SHADOW", p)
            out.append(f"fn {fn}(q: *Arena, x: i64, {p}: fn(i64) -> i64) -> i64\n{text}end\n")
            main.append((fn, f"{fn}(&a, 2, fn(n: i64) -> i64 return n + 1 end)"))
        out.append(f"fn hof_{kind.lower()}_require(x: i64, {p}: fn(i64) -> i64) -> i64\n    require {p}(x) > 0\n    ensure result == {p}(x)\n    return {p}(x)\nend\n")
        main.append((f"hof_{kind.lower()}_require", f"hof_{kind.lower()}_require(2, fn(n: i64) -> i64 return n + 1 end)"))
        out.append(f"generic fn hof_{kind.lower()}_generic<T>(x: T, {p}: fn(T) -> T) -> T\n    const w: T = {p}(x)\n    return w\nend\n")
        main.append((f"hof_{kind.lower()}_generic", f"hof_{kind.lower()}_generic<i64>(2, fn(n: i64) -> i64 return n + 1 end)"))
    out.append("fn main()\n    mut a = Arena.new(65536)\n    defer a.destroy()\n")
    for fn, call in main:
        out.append(f'    print("{fn} ")\n    println({call})\n')
    out.append("end\n")
    return "".join(out), len(main)


def run(compiler, src, tmp, tag):
    path = os.path.join(tmp, tag + ".blz")
    with open(path, "w") as fh:
        fh.write(src)
    r = subprocess.run([compiler, path, path + ".c"], capture_output=True, text=True, errors="replace", env={**os.environ, "BLITZ_HOME": REPO})
    if r.returncode:
        return None, "the compiler refused it:\n" + "\n".join((r.stdout + r.stderr).splitlines()[:12])
    BLZ_CSEM = subprocess.run(["bash", "-c", '. "$1/tools/cflags.sh"; echo $BLZ_CSEM', "_", REPO], capture_output=True, text=True).stdout.split()
    g = subprocess.run(["gcc", *BLZ_CSEM, "-w", "-I", os.path.join(REPO, "lib"), "-o", path + ".exe", path + ".c", "-lm", "-lpthread"], capture_output=True, text=True)
    if g.returncode:
        return None, "gcc refused its C:\n" + "\n".join(g.stderr.splitlines()[:8])
    x = subprocess.run([path + ".exe"], capture_output=True, text=True, errors="replace", timeout=60)
    if x.returncode:
        return None, f"it ended with {x.returncode}: {x.stderr[:300]}"
    return x.stdout.splitlines(), ""


def main():
    compiler = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(REPO, "build", "blitzc"))
    with tempfile.TemporaryDirectory() as tmp:
        twin, n = program(True)
        want, why = run(compiler, twin, tmp, "twin")
        if want is None or len(want) != n:
            print(f"✗ closure parameter names: the twin, whose parameters shadow nothing, does not run: {why or 'it printed %d lines of %d' % (len(want), n)}")
            return 1
        got, why = run(compiler, program(False)[0], tmp, "named")
        if got is None:
            print(f"✗ closure parameter names: with its parameters named like a function or an intrinsic, {why}")
            return 1
        bad = [(w, g) for w, g in zip(want, got) if w != g]
        for w, g in bad:
            print(f"✗ {w.split()[0]}: prints {g.split()[-1]}, and {w.split()[-1]} when its closure parameter is named `zz`")
        if bad or len(got) != n:
            return 1
    print(f"✓ closure parameter names: {n} higher-order functions, {len(DECLARED) + len(LANGUAGE)} kinds of name, mean the same when the parameter is renamed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
