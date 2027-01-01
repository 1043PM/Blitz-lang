#!/usr/bin/env bash
# What a program doesn't reach of std/ isn't read, and nobody can tell (src/std_unread.blz).
#
# The compile that reads a part answers where no question had another answer because of what it left
# out, so the claim is of every program: the same exit code, the same messages, and the C of a
# compile that read everything, with lines taken out: those of what wasn't read. So an edit changes no
# unit of the C (src/codegen_units.blz) that it wouldn't with everything read. A right program that a part
# refuses would be refused for good, and is the worse mistake: those are compared as the wrong ones are.
#
# Which declarations a program reaches is a table's to say (src/std_decls.blz), and a row that the
# table lacks costs a second compile, never an answer. So a row is taken away for every way a program
# leads to a function of std/ (BLITZ_STD_DECLS=lose:<name>): the compile has to say so, and answer the same.
#
# Over each of those ways, the rosetta corpus, tests of test/ drawn by a fixed seed, and programs whose
# mistake is about what std/ declares. Then over a part, drawn by a fixed seed, of what tools/std_decls_all.py
# goes over by hand: every program of the repository, each `test` block as a program of its own, programs broken at random or
# without one of their statements, and those that declare a word of std/, or a C name that the compiler makes of one.
# EVIDENCE(src-std-again): the compile starts over where a part would answer otherwise
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:?usage: api_test_std_decls.sh <blitzc> [tests]}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_std_decls.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
unset BLITZ_VERIFY_STRICT BLITZ_STD_NAMED BLITZ_STD_MISS BLITZ_STD_DECLS BLITZ_ABLATE BLITZ_VIR
python3 - "$BLITZC" "$REPO" "$TMP" "${2:-60}" <<'PY'
import glob, os, random, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
BLITZC, REPO, TMP, TESTS = sys.argv[1:4] + [int(sys.argv[4])]
sys.path.insert(0, os.path.join(REPO, "tools")); sys.dont_write_bytecode = True
from std_named_ways import WAYS, MAIN

import std_decls_all as every, std_known
from std_decls_all import differs
said = lambda f, mode, c, ask: every.said(BLITZC, os.path.relpath(f, REPO) if f.startswith(REPO + "/") else f, mode, c, ask)

def judged(a):
    i, (name, f, again) = a; bad = []; n = 0
    for mode in ("run", "verify"):
        w = differs(said(f, mode, f"{TMP}/{i}.all.c", "all"), said(f, mode, f"{TMP}/{i}.whole.c", "whole"))
        if w: bad.append(f"{name}: {mode}: std/ read after the program: {w}")
        x, y = (said(f, mode, f"{TMP}/{i}.{ask}.c", ask) for ask in ("all", "check"))
        d = differs(x, y); n += y[2] == "" and x[0][0] == 0
        if d: bad.append(f"{name}: {mode}: {d}")
        if again is not None and not re.fullmatch(again, y[2]): bad.append(f"{name}: {mode}: the compile says `{y[2]}`, and not `{again}`")
        if again is None and x[0][0] == 0 and y[2]: bad.append(f"{name}: {mode}: a good program is compiled twice: {y[2]} (tools/std_known.py lacks what names it)")
    return n, bad

def lost(a):
    i, (way, (_, decl, _), f) = a; fn = re.search(r"fn (\w+)", decl)[1]
    x, y = (said(f, "run", f"{TMP}/l{i}.{k}.c", ask) for k, ask in enumerate(("all", "lose:" + fn)))
    d = differs(x, y)
    if d: return f"{way}: {fn} is taken away, and {d}"
    return "" if y[2] or fn not in x[1] else f"{way}: {fn} is taken away, and nothing says so"

def edited(a):
    """An edit that is the first to need something of std/ changes no unit of the C that it wouldn't with everything read."""
    i, (f, line) = a; src = open(f).read(); at = re.search(r"(?m)^fn main\(\)[^\n]*\n", src).end(); changed = {}
    for ask in ("all", "check"):
        texts = []
        for k, t in enumerate((src, src[:at] + "    " + line + "\n" + src[at:])):
            p, d = f"{TMP}/e{i}.blz", f"{TMP}/e{i}.{ask}.{k}"; open(p, "w").write(t); os.mkdir(d)
            subprocess.run([BLITZC, "run", p, d + ".c"], cwd=REPO, capture_output=True, env=dict(os.environ, BLITZ_HOME=REPO, BLITZ_STD_DECLS=ask, BLITZ_UNITS_DIR=d), timeout=170)
            texts.append({re.sub(r".*/", "", u): open(u).read() for u in glob.glob(d + "/u*.c")})
        changed[ask] = {u for u, t in texts[1].items() if texts[0].get(u) != t}
        if not texts[0] or not changed[ask]: return f"{f}, {line}: no units to compare"
    more = changed["check"] - changed["all"]
    return f"{f}: with `{line}` more, {sorted(more)} change too, that don't with everything read" if more else ""

progs, ways = [], []
def program(name, src, again=None):
    p = f"{TMP}/p{len(progs)}.blz"; open(p, "w").write(src); progs.append((name, p, again)); return p
for way, w in WAYS.items(): ways.append((way, w, program(way, w[2])))
progs += [(os.path.basename(os.path.dirname(f)), f, None) for f in sorted(glob.glob(REPO + "/rosetta/*/main.blz"))]
tests = [f for f in sorted(glob.glob(REPO + "/test/test_*.blz")) if "_bad" not in f and not re.search(r'^test ".*" rejects', open(f).read(), re.M)]
progs += [(os.path.basename(f), f, ".*") for f in random.Random(2079).sample(tests, min(TESTS, len(tests)))]
# A name that is written nowhere as a word, but in a text that is no f-string.
program("a constant in a plain string", 'import "std/math.blz"\n' + MAIN.format('    println("{MATH_PI}")\n    println(MATH_E)\n'), "asked MATH_PI")
# A type with the name that functions of std/ begin with: its helpers and theirs are of one kind of name.
for kind, text in {"struct": "struct Path\n    a: i64\nend\n", "enum": "enum Path\n    A\n    B\nend\n", "union": "union Path\n    A(i64)\n    B(i64)\nend\n",
                   "generic": "generic struct Path<T>\n    a: T\nend\n", "machine": "machine Path\n    state A\n    state B terminal\n    on go: A -> B\nend\n"}.items():
    program(f"a type with the name of a family, {kind}", text + MAIN.format("    println(1)\n"), "")
# What a declaration says of a TYPE is asked of a program that doesn't name the declaration: a Process is a handle because Process_wait releases it.
START = 'import "std/process.blz"\nallow stdio, sync, proc exec("/usr/bin/true")\n{}fn main()\n    mut c: Command = Command.new(ambient, "/usr/bin/true")\n{}end\n'
HELD = "struct Held\n    p: Process\nend\n"
for how, (decl, body) in {"let go": ("", "    const p: Process = c.start(ambient)?\n    println(1)\n"),
                          "its field read": ("", "    const p: Process = c.start(ambient)?\n    println(p.handle)\n"),
                          "copied in a Vec": ("", "    mut v: Vec<Process> = Vec.new(ambient, 2)\n    v.push(c.start(ambient)?)\n    println(v.clone(ambient).length)\n"),
                          "handed to a task in a struct": (HELD + "fn wk(h: Held) performs stdio, sync\n    println(1)\nend\n", "    const h: Held = Held { p: c.start(ambient)? }\n    spawn(ambient) wk(h)\n"),
                          "handed to a C function": ('@extern(header: "<stdlib.h>")\nfn free_it(p: Process) performs unsafe\nend\n', "    println(c.args.length)\n"),
                          "in a struct that derives Clone": ("@derive(Clone)\n" + HELD, "    println(c.args.length)\n")}.items():
    program(f"a Process, {how}", START.format(decl, body), "(told|asked TC_handle_origins).*")
# A C name that the compiler makes of a type or a template of std/, which the program names by nothing else.
for s in ("Vec_i64_push", "Vec_string", "HashMap_string_i64_get", "FileStat_alloc"):
    for kind in ("struct", "const", "machine", "extern"): program(f"a {kind} with the name {s}", every.MADE[kind].format(s) + MAIN.format("    println(1)\n"), "(told|renames).*")
# A `symbol:` is asked of all the C there is, so everything is read, and once: a Result that no text of the program or of std/ names as one word is in it.
for s in ("Vec_i64_push", "Vec_string", "HashMap_string_i64_get", "FileStat_alloc", "Result_FileStat", "FileStat", "a_librarys_own"): program(f"a symbol with the name {s}", every.MADE["symbol"].format(s) + MAIN.format("    println(1)\n"), "")
# Mistakes about what std/ declares: what is told may name, or list, what a part of it lacks.
for e in ('"a".cont("a")', 'String.lenght("a")', '"a".count()', "Vec.nwe(ambient, 1)", "printl(1)", "sqrt(2.0)", "File.opn(ambient)", "1 + \"a\""):
    program(e, MAIN.format(f"    println({e})\n"), ".+")
for t in ("Vec", "StringBuilder", "HashMap", "OomPolicy", "LookupError"): program(f"{t} again", f"struct {t}\n    a: i64\nend\n" + MAIN.format("    println(1)\n"), ".+")
for f in ("String_eq", "String_clone", "print", "Vec_push"): program(f"{f} again", f"fn {f}(a: i64) -> i64\n    return a\nend\n" + MAIN.format("    println(1)\n"), ".+")

# A kind of Error that emitted code fails with, which the program doesn't name (ErrSets_made).
FAILS = "fn g(n: i64) -> Result<i64{}>\n    {}\n    return Ok(n)\nend\n"
LOCK = "machine Lock\n    state Shut\n    state Open terminal\n    on go: Shut -> Open\nend\n"
for how, (decl, body, kind) in {"checked": ("", "const v: i64 = checked(n * 3)?", "NumberError"), "an assertion": ("", "assert(n > 2)?", "AssertError"),
                                "an event": (LOCK, "mut l: Lock = Lock { state: Lock.Shut }\n    l.go()?", "MachineError")}.items():
    for said_set, again in (("", ".*"), (", " + kind, None)):
        program(f"the kind that {how} fails with, {said_set or 'untold'}", ('import "std/test.blz"\n' if "Assert" in said_set else "") + decl + FAILS.format(said_set, body) + MAIN.format("    println(g(4) ?? 9)\n"), again)
# A match on an enum that a function of std/ may give a member later: one that the program leaves out, and in a file that it brings in or not.
for mod, use, (enum, *members) in (("", "", ("SystemError", "Refused")), ("os", 'OS.getenv(ambient, "HOME").length', ("SystemError", "Refused")), ("", "", ("StreamEnd", "Reached")), ("", "", ("MachineError", "Refused")),
                                   ("json", 'JSON.getString(JSON.newString(ambient, "a"))', ("JSONError", "Truncated", "Malformed"))):
    program(f"a match on all of {enum}, with {mod or 'the prelude'}", (f'import "std/{mod}.blz"\n' if mod else "") + f"fn n(k: {enum}) -> i64\n    match k\n" + "".join(f"        case {enum}.{m} => return 1\n" for m in members)
            + "    end\nend\n" + MAIN.format(f"    println(n({enum}.{members[0]}))\n" + (f"    println({use})\n" if use else "")), ".*")
# A kind of an enum of std/ that no declaration read for the program names: its number is fixed.
for enum in ("OomPolicy.OOM_ABORT", "LookupError.Empty"):
    program(f"an Error of {enum}", FAILS.format(", " + enum.split(".")[0], f'if n > 3 return Error({enum}, "no") end') + MAIN.format("    println(g(4) ?? 9)\n"), None)

with ThreadPoolExecutor(min(4, int(os.environ.get("BLITZ_JOBS") or 4))) as ex:
    first = list(ex.map(judged, enumerate(progs))); bad = [b for _, bs in first for b in bs]; bad += [b for b in ex.map(lost, enumerate(ways)) if b]
# What refuses the finished unit of a part (none does today, so one is planted) has the compile begin again: the C is everything's, to the byte.
part_c, whole_c, refused_c = (said(progs[0][1], "run", f"{TMP}/unit.{ask}.c", ask) for ask in ("check", "all", "refuse"))
if part_c[1] == whole_c[1]: bad.append("the program for a refused unit has the same C with a part of std/ read: it asks nothing")
if refused_c[:2] != whole_c[:2]: bad.append(f"a refusal of the finished unit isn't told, or doesn't have everything read: exit {refused_c[0][0]}, {str(refused_c[0][1:])[:200]}")
# A name of std/ that the program declares too is told, and nothing that comes of it: no line of std/ is wrong for that.
def echoed(a):
    i, (p, t) = a; open(p, "w").write(t)
    for ask in ("all", "check"):
        told = " ".join(said(p, "run", f"{TMP}/t{i}.c", ask)[0][1:]); by = re.findall(r"Error at \S*?std/(\w+\.blz:\d+): (\w+)", told)
        for at, code in by:
            if not code.startswith("E_DUP_") and code != "E_TYPE_VALUE_NAME": return f"{os.path.basename(p)}, {ask}: a refused name is told with what comes of it: {code} at {at}"
    return ""
os.mkdir(f"{TMP}/taken"); taken = every.taken(f"{TMP}/taken")
# (Four of them by every kind: a member's name, a function's, an enum's and a method's that a released type is known by.)
taken += [(f"{TMP}/taken/f_{n}_{k}.blz", 'import "std/process.blz"\n' + every.WORD[k].format(n) + 'fn main()\n    println(Command.new(ambient, "/usr/bin/true").args.length)\nend\n')
          for n in ("ProcessExit_TimedOut", "ProcessExit_Exited", "ProcessError", "Process_wait") for k in ("struct", "fn", "const", "enum")]
with ThreadPoolExecutor(min(4, int(os.environ.get("BLITZ_JOBS") or 4))) as ex: bad += [b for b in ex.map(echoed, enumerate(taken)) if b]
if len(taken) < 700: bad.append(f"only {len(taken)} names of std/ were declared by a program")
# What releases a type is read as the parser reads it: the mark is anywhere before the `fn`.
for t, want in (("@release(h)\nfn a(h: Zh)\nend", (1, ["Zh"])), ("@frees(none) @release(h)\npub fn a(n: i64, h: *Zh)\nend", (1, ["Zh"])),
                ("@release(h, g)\n@path(p)\ngeneric fn a<T>(h: Bx<T>, g: Gg, p: string)\nend", (1, ["Bx", "Gg"])), ("@release(h)\nfn a(g: Zh)\nend", (1, [""])), ("fn a(h: Zh)\n    b() // @release(h)\nend", (0, []))):
    if std_known.releases(t) != want: bad.append(f"std_known.releases reads {std_known.releases(t)} of {t!r}, and not {want}")
edits = [(f"{REPO}/rosetta/{d}/main.blz", l) for d in ("001_match_arm", "037_hashmap", "503_http_ws_json")
         for l in ("println(12345)", 'println("ab".count("a"))', 'println("a,b".split(ambient, ",").length)', 'println((String.toInt("12") ?? 3) + 1)')]
with ThreadPoolExecutor(min(4, int(os.environ.get("BLITZ_JOBS") or 4))) as ex: bad += [b for b in ex.map(edited, enumerate(edits)) if b]
# A part of every program there is.
draw, drawn = random.Random(2087), {}
for l in ("broken", "words", "left", "blocks", "made"): os.mkdir(f"{TMP}/{l}")
own = {"broken": every.broken(2087, 750, f"{TMP}/broken"), "words": draw.sample(every.words(f"{TMP}/words"), 250), "left": every.left(2087, 150, f"{TMP}/left"),
       "blocks": draw.sample(every.blocks(f"{TMP}/blocks"), 400), "made": draw.sample(every.made_names(f"{TMP}/made"), 200)}
for ps in own.values():
    for p, t in ps: open(p, "w").write(t)
lists = {"rosetta": every.files("rosetta/*.blz"), "tests": draw.sample(every.files("test/*.blz", "tools/*.blz", "benchmark/*.blz", "examples/*.blz"), 250),
         **{l: [p for p, _ in ps] for l, ps in own.items()}}
with ThreadPoolExecutor(min(4, int(os.environ.get("BLITZ_JOBS") or 4))) as ex:
    # (A broken program is refused alike by every command: each is asked by one, so that as many compiles ask three times the programs.)
    by = ("run", "verify", "checked")
    asked = [(l, m, f) for l, fs in lists.items() if l != "broken" for m in by for f in fs] + [("broken", by[i % 3], f) for i, f in enumerate(lists["broken"])]
    for (l, m, f), row in zip(asked, ex.map(lambda a: every.compared(BLITZC, a[1][2], a[1][1], f"{TMP}/d{a[0]}"), enumerate(asked))):
        drawn.setdefault(l, []).append(row)
        if row[2] != "same": bad.append(f"{f.replace(TMP + '/', '')}: {m}: {row[2]}")
told = {l: every.summary(rows) for l, rows in drawn.items()}
# (A word of std/ that a wrong program declares has everything read, so `words` is told by the part seldom.)
# A program broken at random is told by the part 80 times in 100 (820 of 1,029, 24 draws of 250, 2026-12-29), and about 130 of the 750 can be told
# so: a bar at the mean would fail every second draw, and names of std/ that change are a new draw. 7 in 10 is under the mean by almost three deviations.
for l, share in (("rosetta", 8), ("tests", 8), ("broken", 7), ("left", 8), ("blocks", 8)):
    one, again = told[l]["refused, told by the part"], sum(n for k, n in told[l].items() if k.startswith("refused, read again"))
    if 10 * one < share * (one + again): bad.append(f"{l}: the part told {one} mistakes itself and had everything read for {again}: less than {share} of 10")
part = sum(n for n, _ in first)
if part < len(ways): bad.append(f"{part} compiles that read a part answered: this test asks nothing")
for b in bad[:20]: print("  " + b)
print(f"std_decls: {len(progs)} programs, {part} compiles that read a part of std/ and answered, {len(ways)} rows taken away, {len(edits)} edits, {len(asked)} compiles of {sum(map(len, lists.values()))} programs drawn, {sum(t["refused, told by the part"] for t in told.values())} mistakes told by a part: " + (f"{len(bad)} FAIL" if bad else "ok"))
sys.exit(1 if bad else 0)
PY
