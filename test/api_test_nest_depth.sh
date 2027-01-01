#!/usr/bin/env bash
# How deep a program may nest, and what the compiler says past it (E_NEST_DEPTH,
# src/parser_depth.blz, #1832). 1,500 blocks one inside the other, and 700
# functions each calling the next, ended the compiler with a segmentation fault
# and no message: every walk over the tree takes a frame of the stack a level.
#
# With 8 MB of stack, what a process has by default on Linux, for a shape of each
# kind of node that can hold another:
#   1. the deepest program accepted ends without a fault, so no pass has less
#      stack than the bound asks of it. The most is 1.4 MB, and 4.7 in a
#      compiler linked with -O0, which `blz recover` leaves;
#   2. one level more is refused with the code, a line of the program, and
#      nothing else;
#   3. so is one of 20,000, which the parser itself must survive.
# The kinds are read off `enum NodeType` and Parser_is_level: a kind that counts
# as a level and has no shape here fails.
#
# And a chain of 20,000 functions, and a ring of 10,000, calling one another
# compile, whose length is no nesting.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/unchecked.sh"
command -v python3 > /dev/null 2>&1 || { blz_unchecked "api_test_nest_depth.sh" "python3, which writes its programs"; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_nest_depth.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
ulimit -c 0
ulimit -s 8192 2> /dev/null || true
cat > "$TMP/deep.py" <<'P'
import os, re, subprocess, sys
blitzc, tmp, src = sys.argv[1:4]
main = lambda body, before="": before + "fn main()\n" + body + "end\n"
loops = lambda head, n, close="end\n": main("    mut s: i64 = 0\n" + head * n + "    s = s + 1\n" + close * n + "    println(s)\n")
one = "fn f(x: i64) -> i64\n    return x\nend\n"
some = "fn g() -> Result<i64>\n    return Ok(1)\nend\n"
node = "struct Node\n    next: *Node\n    v: i64\nend\n"
# The kinds of node a shape is made of, the most of the shape that is accepted,
# and the shape. `println(...)`, a condition or a last operand is a level too, so
# that is a little under 1000; a sign and its parentheses are two levels, and a
# closure with its call and its `return` three.
SHAPES = {
    "if in if": ("IfStmt", 997, lambda n: loops("if s >= 0\n", n)),
    "loop in loop": ("LoopStmt", 997, lambda n: loops("loop\n", n, "break\nend\n")),
    "for in for": ("ForStmt", 997, lambda n: loops("for i_ in 0 .. 1\n", n)),
    "match in match": ("MatchStmt", 997, lambda n: loops("match s\ncase 1 =>\n", n, "case _ => s = 2\nend\n")),
    "with in with": ("WithArenaStmt", 997, lambda n: loops("with arena(64) as a_\n", n)),
    "elif after elif": ("IfStmt", 997, lambda n: main("    mut s: i64 = 0\n    if s == -1 s = 9\n" + "".join(f"    elif s == {k} s = {k}\n" for k in range(n)) + "    end\n    println(s)\n")),
    "blocks around a sum": ("Assignment", 999, lambda n: main("    mut s: i64 = 0\n    const a: i64 = 1\n" + "if s >= 0\n" * (n // 2) + "    s = " + " + ".join(["a"] * (n - n // 2)) + "\n" + "end\n" * (n // 2) + "    println(s)\n")),
    "term after term": ("VariableDecl BinaryOp", 999, lambda n: main("    const a: i64 = 1\n    const b: i64 = " + " + ".join(["a"] * n) + "\n    println(b)\n")),
    "and after and": ("BinaryOp", 999, lambda n: main("    const a: bool = true\n    println(" + " and ".join(["a"] * n) + ")\n")),
    "?? after ??": ("BinaryOp", 996, lambda n: main("    println(g()" + " ?? g()" * n + " ?? 1)\n", some)),
    "subscript in subscript": ("BinaryOp", 998, lambda n: main("    mut v: Vec<i64> = Vec.new(ambient, 4)\n    v.push(0)\n    println(" + "v[" * n + "0" + "]" * n + ")\n")),
    "field after field": ("BinaryOp", 997, lambda n: main("    println(1)\n", node + "fn h(n: *Node) -> i64\n    return n" + ".next" * n + ".v\nend\n")),
    "not of not": ("UnaryOp", 998, lambda n: main("    println(" + "not " * n + "true)\n")),
    "minus of minus": ("UnaryOp", 499, lambda n: main("    const a: i64 = 1\n    println(" + "-(" * n + "a" + ")" * n + ")\n")),
    "call in call": ("FunctionCall", 998, lambda n: main("    println(" + "f(" * n + "1" + ")" * n + ")\n", one)),
    "literal in literal": ("FunctionCall", 998, lambda n: main("    const x = " + "Node { v: 1, next: " * n + "null" + " }" * n + "\n    println(1)\n", node)),
    "Ok of Ok": ("FunctionCall", 998, lambda n: main("    const x = " + "Ok(" * n + "1" + ")" * n + "\n    println(1)\n")),
    "call after call": ("MethodCall", 998, lambda n: main("    println(\"a\"" + ".concat(ambient, \"b\")" * n + ")\n")),
    "pipe after pipe": ("Pipeline", 997, lambda n: main("    println(1" + " |> f()" * n + ")\n", one)),
    "type in type": ("Identifier", 998, lambda n: main("    println(1)\n", "fn t(x: " + "Vec<" * n + "i64" + ">" * n + ") -> i64\n    return 1\nend\n")),
    "parentheses": ("", 998, lambda n: main("    println(" + "(" * n + "1" + ")" * n + ")\n")),
    "f-string of a sum": ("InterpolatedString", 998, lambda n: main("    const a: i64 = 1\n    println(f\"{" + " + ".join(["a"] * n) + "}\")\n")),
    "format of a sum": ("FormatSpec", 997, lambda n: main("    const a: i64 = 1\n    println(f\"{" + " + ".join(["a"] * n) + ":>5}\")\n")),
    "checked of checked": ("OverflowForm", 998, lambda n: main("    const a: i64 = 1\n    println(" + "wrapping(" * n + "a" + ")" * n + ")\n")),
    "alloc in alloc": ("AllocExpr", 499, lambda n: main("    const x = " + "alloc Node { v: 1, next: " * n + "null" + " }" * n + "\n    println(x.v)\n", node)),
    "old of old": ("OldExpr", 998, lambda n: main("    println(f(1))\n", "fn f(a: i64) -> i64\nensure result >= " + "old(" * n + "a" + ")" * n + "\n    return a\nend\n")),
    "spread of spread": ("SpreadField", 499, lambda n: main("    const x = Node { v: 1, next: null }\n    const y = " + "Node { v: 2, ..." * n + "x" + " }" * n + "\n    println(y.v)\n", node)),
    "closure in closure": ("FunctionLiteral ReturnStmt", 332, lambda n: main("    println(" + "a(fn(x: i64) -> i64 return " * n + "1" + " end)" * n + ")\n", "fn a(f: fn(i64) -> i64) -> i64\n    return f(1)\nend\n")),
    "spawn in spawn": ("SpawnExpr", 499, lambda n: main("    " + "spawn(ambient) fn()\n" * n + "println(1)\n" + "end\n" * n)),
    "pattern in pattern": ("FunctionCall", 997, lambda n: main("    println(1)\n", "enum Two\n    A\n    B\nend\nstruct S1\n    m: Two\nend\n" + "".join(f"struct S{i}\n    m: S{i - 1}\nend\n" for i in range(2, n + 1)) + f"fn f(s: S{n}) -> i64\n    match s\n" + "".join("        case " + "".join(f"S{i} {{ m: " for i in range(n, 0, -1)) + f"Two.{m}" + " }" * n + f" => return {r}\n" for m, r in (("A", 1), ("B", 2))) + "    end\nend\n")),
    "defer of a sum": ("DeferStmt", 998, lambda n: main("    const a: i64 = 1\n    defer println(" + " + ".join(["a"] * n) + ")\n")),
}
# What is compiled is less than what is accepted: closures, whose walks are cubic
# (22 s for the 332), and `with` blocks, since the lifetime checker refuses a
# function of 62 of them (L021) and takes 50 s to say so of 997 (#1865).
SLOW = {"closure in closure": 60, "with in with": 60}
# Kinds that hold no expression or statement. (Unread stands for a body of std/ that the parser left.)
LEAVES = {"NumberLiteral", "StringLiteral", "Unread"}
# Kinds the parser never makes: the typechecker's own.
UNMADE = {"ChannelType"}
bad = []

kinds = re.sub(r"//.*", "", re.search(r"^enum NodeType\n(.*?)^end", open(f"{src}/parser.blz").read(), re.M | re.S)[1]).split()
level = open(f"{src}/parser_depth.blz").read()
level = level[level.index("fn Parser_is_level("):]
held = set(re.findall(r"NodeType\.(\w+)", level[:level.index("\nend\n")]))
shown = {k for names, _, _ in SHAPES.values() for k in names.split()}
for k in kinds:
    if k not in held | shown | LEAVES | UNMADE:
        bad.append(f"NodeType.{k} is a level (Parser_is_level) and no shape of this test is made of it")
for k in sorted((shown | LEAVES | UNMADE) & held | (shown - set(kinds))):
    bad.append(f"{k} has a place in this test, and is no level")
if any(f"NodeType.{k}," in open(f"{src}/{p}").read() for k in UNMADE for p in os.listdir(src) if p.startswith("parser") and p.endswith(".blz")):
    bad.append("the parser makes a node of a kind this test says it never makes")

def ask(source):
    path = os.path.join(tmp, "p.blz")
    open(path, "w").write(source)
    try:
        r = subprocess.run([blitzc, "run", path, os.path.join(tmp, "p.c")], capture_output=True, text=True, errors="replace", timeout=60)
    except subprocess.TimeoutExpired:
        return 124, "no answer in 60 s"
    return r.returncode, r.stdout + r.stderr
def refused(name, source):
    rc, said = ask(source)
    errors = [l for l in said.splitlines() if "rror at" in l]
    if rc != 1 or len(errors) != 1 or "E_NEST_DEPTH" not in errors[0]:
        bad.append(f"{name}: exit {rc}, {len(errors)} errors, not one E_NEST_DEPTH: {said[:200]}")
    elif not 1 <= int(errors[0].split(".blz:")[1].split(":")[0]) <= source.count("\n"):
        bad.append(f"{name}: the line is not the program's: {errors[0][:120]}")
for name, (_, most, make) in SHAPES.items():
    # Some are refused for what they say (`Ok` of `Ok`): what matters is that
    # every pass that ran came back.
    rc, said = ask(make(SLOW.get(name, most)))
    if rc not in (0, 1) or "E_NEST_DEPTH" in said:
        bad.append(f"{name}: {most} of them are within the bound, and the compiler ends with {rc}: {said[:200]}")
    for n in (most + 1, 20000): refused(f"{name}, {n}", make(n))
# An f-string's expression is read by a parser of its own, inside this one's recursion.
refused("600 parentheses inside an f-string inside 600", main("    println(" + "(" * 600 + "f\"{" + "(" * 600 + "1" + ")" * 600 + "}\"" + ")" * 600 + ")\n"))
def calls(n, ring):
    last = f"    if x > 9 return x end\n    return f_0(x + 1)\n" if ring else "    return x\n"
    return main("    println(f_0(1))\n", "".join(f"fn f_{i}(x: i64) -> i64\n    return f_{i+1}(x) + 1\nend\n" for i in range(n - 1)) + f"fn f_{n-1}(x: i64) -> i64\n{last}end\n")
# The ring is half as long, for memory: 20,000 of it hold 1.2 GB, more than the
# compiler compiling itself, which is what a worker of the suite may hold.
for n, ring in ((20000, False), (10000, True)):
    rc, said = ask(calls(n, ring))
    if rc: bad.append(f"{n} functions calling one another in a {'ring' if ring else 'chain'}: exit {rc}: {said[:200]}")
for b in bad: print("FAIL:", b)
print(f"ok: {len(SHAPES)} shapes, one at least for each kind of node, compile at 1000 levels under 8 MB of stack, and are refused by name past it" if not bad else f"{len(bad)} failed")
sys.exit(1 if bad else 0)
P
BLITZ_HOME="$REPO" python3 "$TMP/deep.py" "$BLITZC" "$TMP" "$REPO/src"
