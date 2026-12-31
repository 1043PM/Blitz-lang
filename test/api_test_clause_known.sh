#!/usr/bin/env bash
# Two clauses with different trees are known by different texts (#2313): a spec lock and `cert diff` compare
# them, and 0.13.0 wrote every pipeline without its parentheses and no closure's body, so a pinned clause
# could change what it groups and nobody was told.
#   1. for each operator beside each other one, beside a pipeline, under a prefix one and in a call: the
#      clause with and without the parentheses that change its tree is shown by two texts and known by two,
#      and the text that is shown, written as the clause, gives the same two again. So is each literal that is
#      shown after it was read: an f-string's braces, its specs, an escape, a name that looks qualified;
#   2. a text that 0.13.0 wrote for one clause alone is still what that clause is known by, and one that it
#      wrote for several is what none is known by (`was_known_as`);
#   3. the lock and `cert diff` tell each pair apart;
#   4. a lock and a certificate of 0.13.0 on such a clause say why it is to be pinned again, and hold for
#      every other;
#   5. all of it holds of an `ensure`, a struct's invariant and a transition's two clauses too, each in the item
#      that a lock pins it by.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:-$REPO/build/blitzc}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
export BLITZ_HOME="$REPO"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/blitz_clause_known.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
cd "$WORK" || exit 1
python3 -I - "$BLITZC" <<'PY'
import hashlib, json, os, re, subprocess, sys
blitzc = sys.argv[1]
PRELUDE = '''generic fn gid<T>(n: T) -> T
    return n
end
fn twice(n: i64) -> i64
    return n * 2
end
fn plus(n: i64, k: i64) -> i64
    return n + k
end
fn pos(n: i64) -> bool
    return n > 0
end
fn neg(b: bool) -> bool
    return not b
end
fn each(f: fn(i64) -> bool) -> bool
    return f(3)
end
'''
HEAD = "fn {}(a: i64, b: i64, c: i64, p: bool, q: bool, r: bool, v: *Vec<i64>, ar: *Arena, s: string) -> i64\n    require {}\n    return a\nend\n"

def fail(*said):
    print("FAIL:", *said)
    sys.exit(1)

def program(name, clauses):
    with open(name, "w") as f:
        f.write(('import "std/math.blz"\n' if ".max(" in "".join(clauses) else "") + PRELUDE + "".join(HEAD.format(f"take{i}", c) for i, c in enumerate(clauses)) + "fn main()\n    println(1)\nend\n")

def rows(clauses):
    """Each clause's row of the certificate, in order."""
    program("grid.blz", clauses)
    out = subprocess.run([blitzc, "verify", "grid.blz", "--json"], capture_output=True, text=True).stdout
    try:
        found = {r["fn"]: r for r in json.loads(out)["certificate"]["contracts"] if r["file"].endswith("grid.blz")}
        return [found[f"take{i}"] for i in range(len(clauses))]
    except (ValueError, KeyError):
        fail("the grid does not verify", out[:3000])

known = lambda r: r.get("known_as", r["predicate"])

# Each group: clauses of different trees, whose tokens are the same but for parentheses (or a closure's body).
groups = []
NUM, BOOL, CMP = ["*", "/", "%", "+", "-", "<<", ">>", "&", "^", "|"], ["and", "or", "==", "!="], ["<", ">", "<=", ">=", "==", "!="]
for x in NUM:
    for y in NUM:
        groups.append([f"((a {x} b) {y} c) != 1", f"(a {x} (b {y} c)) != 1"])
    groups.append([f"(-(a {x} b)) != 1", f"((-a) {x} b) != 1"])
    groups.append([f"(a {x} b |> twice()) != 1", f"(a {x} (b |> twice())) != 1"])
    groups.append([f"a {x} b |> pos()", f"(a {x} b |> twice()) |> pos()", f"(a {x} (b |> twice())) |> pos()"])
    groups.append([f"twice(a {x} b |> twice()) != 1", f"twice(a {x} (b |> twice())) != 1", f"(a {x} (b |> twice())) |> pos()"])
    groups.append([f"((a |> twice()) {x} b |> twice()) != 1", f"((a |> twice()) {x} (b |> twice())) != 1"])
for x in BOOL:
    for y in BOOL:
        groups.append([f"(p {x} q) {y} r", f"p {x} (q {y} r)"])
    groups.append([f"not (p {x} q)", f"(not p) {x} q"])
    groups.append([f"p {x} q |> neg()", f"p {x} (q |> neg())"])
for x in CMP:
    groups.append([f"(a {x} b) == p", f"(a {x} b) |> neg()", f"not (a {x} b)"])
    groups.append([f"(a {x} (b |> twice())) and p", f"a {x} (b |> twice()) and (p |> neg())"])
    groups.append([f"(a |> twice()) {x} b", f"a |> twice() |> plus(b) |> pos()"])
groups += [
    ["not p |> neg()", "not (p |> neg())"],
    ["(-a |> twice()) < 9", "-(a |> twice()) < 9"],
    ["-a |> twice() |> pos()", "-(a |> twice()) |> pos()"],
    ["(v.at(a) ?? b) > c", "(v.at(a) ?? (b |> twice())) > c", "(v.at(a) ?? b |> twice()) > c"],
    ["(v.at(a) ?? v.at(b) ?? c) > 1", "(v.at(a) ?? (v.at(b) ?? c |> twice())) > 1", "((v.at(a) ?? v.at(b) ?? c) |> twice()) > 1"],
    ["plus(a + b |> twice(), c) > 1", "plus(a + (b |> twice()), c) > 1"],
    ["v[a + b |> twice()] > 1", "v[a + (b |> twice())] > 1"],
    ["(a + b |> gid<i64>()) > 1", "a + (b |> gid<i64>()) > 1"],
    ["(a |> twice()).max(b) > 1", "(a |> plus(b.max(1))) > 1"],
    ["wrapping(a + b |> twice()) > 1", "wrapping(a + (b |> twice())) > 1"],
    ["each(fn(k: i64) -> bool return k > 1 end)", "each(fn(k: i64) -> bool return k > 2 end)", "each(fn(k: i64) -> bool return 3 > k end)"],
    ["each(fn(k: i64) -> bool return (k + 1 |> twice()) > 1 end)", "each(fn(k: i64) -> bool return k + (1 |> twice()) > 1 end)"],
]
groups += [
    ['s.eq(f"{a + b}")', 's.eq(f"{{a + b}}")', 's.eq(f"{{{a + b}}}")', 's.eq(f"{{(a + b)}}")', 's.eq(f"{{{{a + b}}}}")', 's.eq("(a + b)")'],
    ['s.eq(f"{a + b:>5}")', 's.eq(f"{{a + b:>5}}")', 's.eq(f"{a + b:<5}")', 's.eq(f"{a + b}:>5")', 's.eq(f"{a + b: >5}")'],
    [r's.eq(f"\u{41}{a + b}")', r's.eq(f"\u{41}{{a + b}}")', r's.eq(f"\\u{{41}}{a + b}")'],
    ['s.eq(f"}}{a + b}{{")', 's.eq(f"{{{a + b}}}")', 's.eq(f"{a + b}")'],
    ['s.eq(f"{s.count("{a + b}")}")', 's.eq(f"{s.count(f"{a + b}")}")'],
    [r's.eq("a\n")', r's.eq("a\\n")', 's.eq("an")', r's.eq("a\"n")', r's.eq("a\x0B")', r's.eq("a\u{B}\u{B}")'],
]
flat = [c for g in groups for c in g]
said = rows(flat)
again = rows([r["predicate"] if "…" not in r["predicate"] else c for r, c in zip(said, flat)])
at = 0
owners = {}
for g in groups:
    mine = said[at:at + len(g)]
    if "each(" not in g[0] and len({r["predicate"] for r in mine}) != len(g):
        fail("two trees are shown as one text:", g, [r["predicate"] for r in mine])
    if len({known(r) for r in mine}) != len(g):
        fail("two trees are known by one text:", g, [known(r) for r in mine])
    for c, r, t in zip(g, mine, again[at:at + len(g)]):
        if (r["predicate"], known(r), r.get("was_known_as")) != (t["predicate"], known(t), t.get("was_known_as")):
            fail("what is shown is read as another clause:", c, "->", r, "->", t)
        owners.setdefault(r.get("was_known_as", known(r)), set()).add(known(r))
    at += len(g)
# What 0.13.0 wrote for two of these is what neither is known by. (A text of its for one that is no known text
# belongs to a clause that the grid has not, or to every body of a closure.)
for old, now in owners.items():
    if len(now) > 1 and old in now:
        fail("0.13.0 wrote one text for these, and one of them is known by it:", old, now)
# Literals that 0.13.0 wrote as those of another clause, which has a right to the text: a name that looks qualified
# lost what stands before `__` in a certificate, and a raw byte 1 went.
literals = [
    ['s.eq("mod_a__x")', 's.eq("mod_b__x")', 's.eq("x")'],
    ['s.eq(f"mod_a__x{a + b}")', 's.eq(f"mod_b__x{a + b}")', 's.eq(f"x{a + b}")'],
    ['s.eq(f"{s.count("mod_a__x")}")', 's.eq(f"{s.count("mod_b__x")}")', 's.eq(f"{s.count("x")}")'],
    ['s.eq("a\x01b")', 's.eq("ab")'],
    ['s.eq(f"a\x01b{a + b}")', 's.eq(f"ab{a + b}")'],
    ['each(fn(k: i64) -> bool return s.eq("mod_a__x") end)', 'each(fn(k: i64) -> bool return s.eq("mod_b__x") end)', 'each(fn(k: i64) -> bool return s.eq("x") end)'],
]
at = 0
found = rows([c for g in literals for c in g])
for g in literals:
    mine = found[at:at + len(g)]
    at += len(g)
    if len({known(r) for r in mine}) != len(g) or ("each(" not in g[0] and len({r["predicate"] for r in mine}) != len(g)):
        fail("two literals have one text:", g, mine)
stays = {
    's.eq(f"ab")': 's.eq(f"ab")', r's.eq("{\t\u{41}\x01}")': r's.eq("{\t\u{41}\x01}")', 's.eq("a__b")': 's.eq("a__b")',
    "(a |> twice()) < 9": "a |> twice() < 9", "a |> twice() |> pos()": "a |> twice() |> pos()", "(gid<i64>(a) |> twice()) < 9": "gid_i64(a) |> twice() < 9",
    "plus(a |> twice(), b) < 9": "plus(a |> twice(), b) < 9", "(a |> twice()) + b < 9 and p": "a |> twice() + b < 9 and p", "(a |> twice()).max(b) > 1": "(a |> twice()).max(b) > 1",
    "each(pos)": "each(pos)", "-a + (b - c) > 1": "-a + (b - c) > 1", "(v.at(a) ?? b) > 1": "(v.at(a) ?? b) > 1",
}
for (c, old), r in zip(stays.items(), rows(list(stays))):
    if known(r) != old or "was_known_as" in r:
        fail("0.13.0 wrote", old, "for this clause alone, and it is known by another:", c, r)

def pin():
    if os.path.exists("blitz.spec.lock"):
        os.remove("blitz.spec.lock")
    r = subprocess.run([blitzc, "spec", "pin", "lock.blz", "fn:take0"], capture_output=True, text=True)
    if r.returncode != 0:
        fail("no pin:", r.stdout + r.stderr)

def lock(clause, text):
    program("lock.blz", [clause])
    h = hashlib.sha1(("require " + text).encode()).hexdigest()[:16]
    with open("blitz.spec.lock", "w") as f:
        f.write(f"fn:take0\t{h}\trequire {text}\n")
    r = subprocess.run([blitzc, "verify", "lock.blz"], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr

def cert(name, clause):
    # (Under no lock: it is the certificate that is asked.)
    if os.path.exists("blitz.spec.lock"):
        os.remove("blitz.spec.lock")
    program("one.blz", [clause])
    doc = json.loads(subprocess.run([blitzc, "cert", "one.blz"], capture_output=True, text=True).stdout)
    with open(name, "w") as f:
        json.dump(doc, f)
    return doc

def diff(old, new):
    r = subprocess.run([blitzc, "cert", "diff", old, new], capture_output=True, text=True)
    return r.returncode, json.loads(r.stdout)["decreases"]

# 3 and 4, on one pair of each kind.
for a, b, old in [
    ("(a + 1 |> twice()) < 1000", "a + (1 |> twice()) < 1000", "a + 1 |> twice() < 1000"),
    ("a > 0 and (b |> pos())", "a > 0 and b > 0", "a > 0 and b |> pos()"),
    ("not (p |> neg())", "not p |> neg()", "not p |> neg()"),
    ("a + b |> pos()", "(a + (b |> twice())) > 0", "a + b |> pos()"),
    ("each(fn(k: i64) -> bool return k > 1 end)", "each(fn(k: i64) -> bool return k > 2 end)", "each(fn(k: i64) -> bool … end)"),
    ('s.eq(f"{a + b}")', 's.eq(f"{{a + b}}")', 's.eq(f"{a + b}")'),
    ('s.eq(f"{{a + b}}")', 's.eq(f"{a + b}")', 's.eq(f"{a + b}")'),
]:
    program("lock.blz", [a])
    pin()
    if subprocess.run([blitzc, "verify", "lock.blz"], capture_output=True).returncode != 0:
        fail("a pin does not hold for the clause it was made of:", a)
    program("lock.blz", [b])
    r = subprocess.run([blitzc, "verify", "lock.blz"], capture_output=True, text=True)
    if r.returncode == 0 or "E_SPEC_LOCK: pinned item fn:take0 changed" not in r.stdout + r.stderr:
        fail("a pinned clause became another, and nobody is told:", a, "->", b, r.stdout + r.stderr)
    told = re.search(r"pins \w+ \((.*?)\); it now reads \w+ \((.*?)\) at ", r.stdout + r.stderr)
    if told is None or told[1] == told[2]:
        fail("a changed clause is refused with one text on both sides:", a, "->", b, r.stdout + r.stderr)
    cert("a.json", a)
    cert("b.json", b)
    rc, down = diff("a.json", "b.json")
    if rc != 1 or [d["kind"] for d in down] != ["clause_changed"]:
        fail("cert diff names no changed clause:", a, "->", b, down)
    rc, down = diff("a.json", "a.json")
    if rc != 0:
        fail("a certificate differs from itself:", a, down)
    rc, out = lock(a, old)
    if rc == 0 or "has to be pinned again" not in out or "left out what groups a clause" not in out:
        fail("a lock of 0.13.0 on a clause that it did not tell from another:", a, out)
    doc = cert("b.json", a)
    for row in doc["contracts"]:
        if row["fn"] == "take0":
            row["predicate"] = old
            row.pop("known_as", None)
            row.pop("was_known_as", None)
    with open("a.json", "w") as f:
        json.dump(doc, f)
    rc, down = diff("a.json", "b.json")
    if rc != 1 or [d["kind"] for d in down] != ["clause_changed"] or "a certificate of 0.13.0 leaves out" not in down[0]["detail"]:
        fail("a certificate of 0.13.0 on such a clause:", a, down)
    now = [known(row) for row in cert("b.json", a)["contracts"] if row["fn"] == "take0"][0]
    if f"is now known as `{now}`" not in down[0]["detail"]:
        fail("what the clause is known by now is not what is said:", a, now, down)
# (Spaces and comments in a closure are no change of it.)
program("lock.blz", ["each(fn(k: i64) -> bool return k > 1 end)"])
pin()
program("lock.blz", ["each(fn( k:i64 )  ->  bool return k>1 end) // the same"])
if subprocess.run([blitzc, "verify", "lock.blz"], capture_output=True).returncode != 0:
    fail("a space in a closure is a change of its clause")
# (What a literal holds ends no line and no field of a lock: an entry is read back, whatever its note says.)
for clause in ['strs(ar, fn(m: *Arena, k: i64) -> bool return k > 100 or f"{k +\n        1}".length > 0 end)',
               'strs(ar, fn(m: *Arena, k: i64) -> bool return k > 100 or f"{k +\r\n        1}".length > 0 end)',
               'strs(ar, fn(m: *Arena, k: i64) -> bool return "a\tb".length > k end)', 's.eq("a\tb")']:
    with open("lock.blz", "w", newline="") as f:
        f.write(PRELUDE + "fn strs(ar: *Arena, f: fn(*Arena, i64) -> bool) -> bool\n    return f(ar, 3)\nend\n" + HEAD.format("take0", clause) + "fn main()\n    println(1)\nend\n")
    pin()
    for command in (["verify", "lock.blz"], ["spec", "status", "lock.blz"], ["spec", "pin", "lock.blz", "fn:take0"], ["verify", "lock.blz"]):
        r = subprocess.run([blitzc, *command], capture_output=True, text=True)
        if r.returncode != 0:
            fail("a lock that `spec pin` wrote is refused:", clause, command, r.stdout + r.stderr)
    with open("blitz.spec.lock", newline="") as f:
        entry = [line for line in f.read().split("\n") if line.startswith("fn:take0")]
    if len(entry) != 1 or entry[0].count("\t") != 2 or "\r" in entry[0]:
        fail("an entry of a lock is not one line of three fields:", clause, entry)
for c, old in stays.items():
    rc, out = lock(c, old)
    if rc != 0:
        fail("a lock of 0.13.0 refuses a clause that did not change:", c, out)
cert("a.json", 's.eq("mod_a__x")')
cert("b.json", 's.eq("mod_b__x")')
rc, down = diff("a.json", "b.json")
if rc != 1 or [d["kind"] for d in down] != ["clause_changed"]:
    fail("cert diff takes one string for another:", down)

# 5. The other places of a clause: the item that pins it, how its line begins there, and the program around it.
CLOSED, WIDER = "each(fn(k: i64) -> bool return k > 1 end)", "each(fn(k: i64) -> bool return k > 2 end)"
MACHINE = "machine Door\n    state Shut\n    state Open terminal\n    on open(n: i64): Shut -> Open\n        {} {}\n    end\nend\n"
places = [
    ("fn:take", "require", "", "fn take(n: i64) -> i64\n    {} {}\n    return n\nend\n"),
    ("fn:take", "ensure", "", "fn take(n: i64) -> i64\n    {} {}\n    return n\nend\n"),
    ("struct:Box", "invariant", "", "struct Box\n    n: i64\n    {} {}\nend\n"),
    ("machine:Door", "require", "Door.open ", MACHINE),
    ("machine:Door", "ensure", "Door.open ", MACHINE),
]
for item, word, lead, text in places:
    def put(clause):
        with open("lock.blz", "w") as f:
            f.write(PRELUDE + text.format(word, clause) + "fn main()\n    println(1)\nend\n")
    def ask():
        r = subprocess.run([blitzc, "verify", "lock.blz"], capture_output=True, text=True)
        return r.returncode, r.stdout + r.stderr
    if os.path.exists("blitz.spec.lock"):
        os.remove("blitz.spec.lock")
    certs = []
    for clause in (CLOSED, WIDER):
        put(clause)
        r = subprocess.run([blitzc, "cert", "lock.blz"], capture_output=True, text=True)
        certs.append([row for row in json.loads(r.stdout).get("contracts", []) if row["clause"] == word and row["file"].endswith("lock.blz")])
        if len(certs[-1]) != 1:
            fail("no certificate of", item, word, r.stdout[:2000])
    if known(certs[0][0]) == known(certs[1][0]):
        fail("two closures are known by one text:", item, word, certs)
    put(CLOSED)
    r = subprocess.run([blitzc, "spec", "pin", "lock.blz", item], capture_output=True, text=True)
    rc, out = ask()
    if r.returncode != 0 or rc != 0:
        fail("a pin does not hold for the clause it was made of:", item, word, r.stdout + r.stderr + out)
    put(WIDER)
    rc, out = ask()
    if rc == 0 or f"E_SPEC_LOCK: pinned item {item} changed" not in out or "k > 1" not in out or "k > 2" not in out:
        fail("a pinned clause became another, and nobody is told how:", item, word, out)
    old = f"{lead}{word} each(fn(k: i64) -> bool … end)"
    with open("blitz.spec.lock", "w") as f:
        f.write(f"{item}\t{hashlib.sha1(old.encode()).hexdigest()[:16]}\t{old}\n")
    rc, out = ask()
    if rc == 0 or f"E_SPEC_LOCK: pinned item {item} has to be pinned again" not in out:
        fail("a lock of 0.13.0 on a closure's clause:", item, word, out)
print(f"PASS: {len(flat)} clauses in {len(groups)} groups are shown and known by a text each, and a lock and a certificate of 0.13.0 say which they cannot tell apart")
PY
