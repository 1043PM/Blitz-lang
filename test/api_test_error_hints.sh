#!/usr/bin/env bash
# What E_ERROR_KIND tells its reader to write can be written: each hint is pasted into
# its program as it is printed, and the program compiles.
#
#   - an Error of a text alone: the enum to declare, the kind, and for a `pub` function
#     its return type;
#   - the kind says what the text says (`"too large"` is `TooLarge`), and where the text
#     has no words of its own it is a blank, which compiles only once it is filled in;
#   - two texts are two members, whether a hint or the program gave the first its own;
#   - its enum is the one that the module gives its errors, or a new one named after the
#     file, and never a name that is taken, a type's, a function's or a value's; and whoever
#     follows every hint of one compile, in several files of a module, on one line, in one
#     `pub` function, declares each enum and each member once, and writes one signature;
#   - many Errors in one function cost what as many in several do;
#   - a type that is declared twice: where the first one stands, and what makes one of them;
#   - the text of a failure at hand: the failure, or the Result that holds it, also where
#     the statement is the last of its function, where the Result is behind a pointer,
#     and where `e` is taken;
#   - what somebody has to fill in is written `<so>`, and only there;
#   - what is written first and is neither a kind nor a text, a number or a whole Result:
#     the same, and never a text in its place, which would be refused next;
#   - one mistake is told once, in a function and in a template: a name that isn't there
#     gets its own report and not this one, and a statement that drops an Error, or a
#     match, says nothing of one that was refused where it is built, but for what holds
#     whatever kind that one gets;
#   - a program's own type with the name of an enum of std/ is told where it is declared,
#     and at no call that fails with that enum;
#   - a match with a Result's arms over a value that is none is T055 at each of them, and
#     not told as well which values have no arm (#2141);
#   - an `if const` or a `while const` that names kinds and leaves others unread
#     (E_UNUSED_RESULT): each of the forms that its hint names.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_error_hints.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
python3 - "$BLITZC" <<'PY'
import os, re, subprocess, sys

BAD = []


def compiled(text):
    with open("t.blz", "w") as f:
        f.write(text)
    p = subprocess.run([sys.argv[1], "run", "t.blz", "t.c"], capture_output=True, text=True, errors="replace")
    return p.returncode, p.stdout + p.stderr


def codes(out):
    return re.findall(r"Error at [^\n]*?:\d+: (\w+)", out)


def paste(marked, hint, fill):
    """The program with its marked call written as @hint says; its blanks are filled from @fill."""
    a, b = marked.index("«"), marked.index("»")
    before, after = marked[:a], marked[b + 1:]
    whole = re.search(r"`(match .*?)` / `(case Ok.*?)` / `(case Error.*?)` / `end`", hint)
    guard = re.search(r"write `(if const .* end)` for this `return`", hint)
    held = re.search(r"Write `(.*?)` in place of this `Error", hint)
    call = re.search(r"(?:[Ww]rite|as in) `(Error\(.*?\))`(?=[:.,;])", hint)
    if whole or guard:
        if not before.endswith("return "):
            return None, "the hint is for a `return`, and this is none"
        before = before[:-len("return ")]
        new = "\n".join(whole.groups()) + "\nend" if whole else guard[1]
    elif held or call:
        new = (held or call)[1]
    else:
        return None, "no form to write in the hint"
    enum = re.search(r"`enum (\w+)` / `([\w<> ]+)` / `end`", hint)
    added = re.search(r"Add `(\w+)` to `enum (\w+)`", hint)
    open_ = re.search(r"Error\((\w+)\.<what failed>", new)
    kind = enum[2] if enum else ""
    if open_:
        # Whoever reads the hint names what failed, in the enum too.
        rc, out = compiled(before + new.replace("<the text>", '"t"') + after)
        if rc == 0:
            return None, f"it compiles with its blank: {new}"
        new = new.replace("<what failed>", "Failed")
        kind = kind.replace("<what failed>", "Failed")
        if enum is None:
            before = re.sub(rf"(enum {open_[1]}\n)", r"\1    Failed\n", before, count=1)
    elif added:
        before = re.sub(rf"(enum {added[2]}\n)", rf"\1    {added[1]}\n", before, count=1)
    blanks = re.findall(r"<(?:the|what) [\w ]+>", new)
    if bool(blanks) != bool(fill):
        return None, f"blanks {blanks}, and {fill!r} to fill them"
    for x in blanks:
        new = new.replace(x, fill)
    ret = re.search(r"its return type names it too, `(-> .*?)`, and", hint)
    if ret:
        i = before.rindex("pub ")
        before = before[:i] + re.sub(r"-> .*?(?= allocs| performs|\n)", lambda _: ret[1], before[i:], count=1)
    if enum:
        before = f"{'pub ' if ret else ''}enum {enum[1]}\n    {kind}\nend\n" + before
    return before + new + after, None


def case(name, marked, fill="", also=()):
    """One E_ERROR_KIND, and the codes @also of other mistakes; pasted, it compiles."""
    rc, out = compiled(marked.replace("«", "").replace("»", ""))
    if codes(out) != ["E_ERROR_KIND", *also]:
        BAD.append(f"{name}: one E_ERROR_KIND is to be told, and it says:\n{out}")
        return
    hint = re.search(r"E_ERROR_KIND: [^\n]*\n\s+hint: ([^\n]*)", out)[1]
    text, wrong = paste(marked, hint, fill)
    if wrong:
        BAD.append(f"{name}: {wrong}: {hint}")
        return
    rc, out = compiled(text)
    if rc != 0:
        BAD.append(f"{name}: with the hint pasted it is refused.\nhint: {hint}\n{text}\n{out}")


def told(name, text, *want):
    """Exactly the codes @want."""
    rc, out = compiled(text)
    if codes(out) != list(want):
        BAD.append(f"{name}: {want} is to be told, and it says:\n{out}")


HEAD = '''generic fn id<T>(x: T) -> T
    return x
end
fn made(f: fn(i64) -> string) -> string
    return f(1)
end
struct P
    e: string
end
fn said(n: i64) -> Result<string>
    if n > 5 return Error(LookupError.Empty, "empty") end
    return Ok("a")
end
fn g(n: i64) -> Result<i64>
    if n > 5 return Error(LookupError.Empty, "empty") end
    return Ok(n)
end
'''


def fn(body, ret="Result<i64>", head="fn f", params="", effects=" allocs"):
    return f"{HEAD}{head}({params}) -> {ret}{effects}\n{body}\nend\n"


def main(arg="", targs=""):
    return f"fn main()\n    if f{targs}({arg}).ok println(1) end\nend\n"


# ── A text alone ─────────────────────────────────────────────────────────────
LONG = '"' + "a text that is long, of more than sixty characters, and more" + '"'
TEXTS = {
    "literal": ('"no such file"', ""),
    "quotes": ('"a \\"b\\" \\\\ c\\n"', ""),
    "member": ("p.e", ""),
    "method": ('p.e.concat(ambient, "!")', ""),
    "static": ("String.fromInt(ambient, 5)", ""),
    "prefix": ("String_concat(ambient, p.e, p.e)", ""),
    "coalesce": ('(said(1) ?? "x")', ""),
    "pipeline": ('(p.e |> String.concat(ambient, "b"))', ""),
    "index": ("v[0]", ""),
    "fstring": ('f"no {p.e} at {v.length}"', ""),
    "braces": ('f"no {{ }} {p.e}"', '"no"'),
    "template": ('id<string>("s")', '"no"'),
    "inside a template": ('p.e.concat(ambient, id<string>("s"))', '"no"'),
    "closure": ('made(fn(n: i64) -> string\n        return "c"\n    end)', '"no"'),
    "long": (LONG, '"no"'),
}
PLAIN = ("p: P, v: Vec<string>", 'P { e: "a" }, Vec.new(ambient, 1)')
for name, (text, fill) in TEXTS.items():
    case(f"text: {name}", fn(f"    return «Error({text})»", params=PLAIN[0]) + main(PLAIN[1]), fill)
    case(f"text in a template: {name}", fn(f"    return «Error({text})»", ret="Result<T>", head="generic fn f<T>", params=PLAIN[0] + ", x: T") + main(PLAIN[1] + ", 1", "<i64>"), fill)
    case(f"text in a template nobody calls: {name}", fn(f"    return «Error({text})»", ret="Result<T>", head="generic fn f<T>", params=PLAIN[0] + ", x: T") + "fn main()\n    println(1)\nend\n", fill)

# ── The name of the enum ─────────────────────────────────────────────────────
ONE = fn('    return «Error("x")»') + main()
def kinds(name, text, *want):
    """The kind that the hint of each E_ERROR_KIND of @text writes, in order."""
    rc, out = compiled(text)
    got = re.findall(r"rite `Error\(([^,)]*)", out)
    if got != list(want) or codes(out) != ["E_ERROR_KIND"] * len(want):
        BAD.append(f"{name}: the kinds {want} are to be written, and it says:\n{out}")


for name, before, kind in (
    ("nothing is declared", "", "TError.NoRoom"),
    ("the program's own enum", "enum LoadError\n    NotThere\n    Broken\nend\n", "LoadError.NoRoom"),
    ("the program's own enum has the member", "enum LoadError\n    NotThere\n    NoRoom\nend\n", "LoadError.NoRoom"),
    ("an enum of another name, given to an Error", "enum Trouble\n    Big\nend\nfn h() -> Result<i64>\n    return Error(Trouble.Big)\nend\n", "Trouble.NoRoom"),
    ("an enum of another name, in a set", "enum Trouble\n    Big\nend\nfn h(n: i64) -> Result<i64, Trouble>\n    return Ok(n)\nend\n", "Trouble.NoRoom"),
    ("an enum that no Error is of", "enum Colour\n    Red\nend\n", "TError.NoRoom"),
    ("of two, the one that has it", "enum AError\n    Red\nend\nenum BError\n    NoRoom\nend\n", "BError.NoRoom"),
    ("the file's name is a struct's", "struct TError\n    n: i64\nend\n", "FError.NoRoom"),
    ("the file's and the function's names are taken", "struct TError\n    n: i64\nend\nunion FError\n    A(i64)\n    B\nend\n", "TError2.NoRoom"),
    ("a function has the file's name", "fn TError(n: i64) -> i64\n    return n\nend\n", "FError.NoRoom"),
    ("a constant has it", "const TError: i64 = 3\n", "FError.NoRoom"),
    ("a local has it, of a function that comes later", "fn late() -> i64\n    const TError = 3\n    return TError\nend\n", "FError.NoRoom"),
    ("a parameter has it", "fn late(TError: i64) -> i64\n    return TError\nend\n", "FError.NoRoom"),
    ("a function has the member's C name", "fn TError_NoRoom(n: i64) -> i64\n    return n\nend\n", "TError.<what failed>"),
    ("an enum named an error's, whose members a match lists", "enum WhyError\n    Big\nend\nfn say(w: WhyError) -> i64\n    match w\n        case WhyError.Big => return 1\n    end\nend\n", "TError.NoRoom"),
    ("one that a match with `_` reads", "enum WhyError\n    Big\nend\nfn say(w: WhyError) -> i64\n    match w\n        case WhyError.Big => return 1\n        case _ => return 2\n    end\nend\n", "WhyError.NoRoom"),
    ("the member is another text's", "enum Trouble\n    NoRoom\nend\nfn h() -> Result<i64>\n    return Error(Trouble.NoRoom, \"no room, and late\")\nend\n", "Trouble.<what failed>"),
    ("the member is of another text that doesn't say it", "enum Trouble\n    NoRoom\nend\nfn h() -> Result<i64>\n    return Error(Trouble.NoRoom, \"the disk is full\")\nend\n", "Trouble.<what failed>"),
    ("the member is this text's already", "enum Trouble\n    NoRoom\nend\nfn h() -> Result<i64>\n    return Error(Trouble.NoRoom, \"No room\")\nend\n", "Trouble.NoRoom"),
    ("and the next one too", "struct TError\n    n: i64\nend\nunion FError\n    A(i64)\n    B\nend\nstruct TError2\n    n: i64\nend\n", "TError3.NoRoom"),
):
    text = before + fn('    return «Error("no room")»') + main()
    kinds(name, text.replace("«", "").replace("»", ""), kind)
    case(name, text)

# ── The member, from the text's words ────────────────────────────────────────
for text, kind in (
    ('"too large"', "TooLarge"), ('"no files (is this a git repo?)"', "NoFiles"), ('"no files under that path"', "NoFilesUnderThatPath"),
    ('"the file is not there"', "FileIsNotThere"), ('"can\'t open it"', "CantOpenIt"), ('"404: not found"', "NotFound"), ('"error: bad UTF-8 in the name of the file"', "BadUTF8InName"),
    ('"not here — look there"', "NotHere"), ('"line\\ntoo long"', "LineTooLong"), ('f"cannot open {p.e}"', "CannotOpen"), ('f"{p.e}: too large"', "TooLarge"), ('f"line {v.length} is bad"', "LineIsBad"),
    ('"no ".concat(ambient, "room").concat(ambient, p.e)', "NoRoom"), ('"no room" |> String.concat(ambient, p.e)', "NoRoom"), ('"no room".toUpper(ambient)', "NoRoom"),
    ('"config: missing key"', "ConfigMissingKey"), ('"can’t open it"', "CantOpenIt"), ('"no .toml here"', "NoTomlHere"), ('"config.toml is empty"', "ConfigTomlIsEmpty"), ('f"no {p.e} here"', "NoHere"),
    ('"user id is not in the map"', "UserIdIsNotInMap"), ('"the disk is full, and nothing was written"', "DiskIsFullAndNothingWasWritten"), ('"the value of the first column of this small table is not one"', "<what failed>"), ('"not"', "<what failed>"), ('"“x” is missing"', "XIsMissing"),
    ('p.e', "<what failed>"), ('""', "<what failed>"), ('"42"', "<what failed>"), ('"an error"', "<what failed>"), ('"no está"', "<what failed>"), ('p.e.replace(ambient, "a", "b")', "<what failed>"),
):
    kinds(f"the member of {text}", fn(f"    return Error({text})", params=PLAIN[0]) + main(PLAIN[1]), "TError." + kind)

# ── Two texts are two members ────────────────────────────────────────────────
BLANK = "<what failed>"
for texts, want in (
    (('f"line {v.length}: too long"', 'f"line {v.length}: unexpected end"'), ("LineTooLong", "LineUnexpectedEnd")),
    (('"bad input, expected a name"', '"bad input, expected a number"', '"bad input"'), ("BadInput", "BadInputExpectedNumber", BLANK)),
    (('"cannot open the file for reading"', '"cannot open the file for writing"'), ("CannotOpenFileForReading", "CannotOpenFileForWriting")),
    (('"n must be > 0"', '"n must be < 0"', '"n must be > 0"'), ("NMustBe0", BLANK, "NMustBe0")),
    (('"too large"', 'f"{p.e}: too large"', '"Too large"'), ("TooLarge", BLANK, "TooLarge")),
    (('"file exists"', '"file does not exist"', '"file exists (as a directory)"'), ("FileExists", "FileDoesNotExist", "FileExistsAsDirectory")),
):
    kinds(f"the members of {texts}", fn("\n".join(f"    if n == {i} return Error({t}) end" for i, t in enumerate(texts)) + "\n    return Ok(1)", params="n: i64, " + PLAIN[0]) + main("1, " + PLAIN[1]), *("TError." + m for m in want))

# The program has the member already, with a text of its own or one that isn't a literal: neither of two new ones gets it.
for has in ('"bad n"', "BIG", 'BIG.concat(ambient, "!")'):
    text = 'enum LoadError\n    NMustBe0\nend\nconst BIG: string = "big"\n' + fn(f"    if n == 1 return Error(LoadError.NMustBe0, {has}) end\n" + '    if n == 2 return Error("n must be > 0") end\n    if n == 3 return Error("n must be < 0") end\n    return Ok(1)', params="n: i64") + main("1")
    kinds(f"the member has the text {has}", text, "LoadError." + BLANK, "LoadError." + BLANK)
# One at a time: the hint is followed, and the next compile meets what it said as the program's.
said = []
for text in ("n must be > 0", "n must be < 0", "bad input, expected a name", "bad input, expected a number", "n must be > 0"):
    more = "".join(f'    if n == {i} return Error({k}, "{t}") end\n' for i, (k, t) in enumerate(said, 1))
    members = ["Failed"] + [k.split(".")[1] for k, _ in said]
    rc, out = compiled("enum LoadError\n" + "".join(f"    {m}\n" for m in dict.fromkeys(members)) + "end\n" + fn(more + f'    if n == 9 return Error("{text}") end\n    return Ok(1)', params="n: i64") + main("1"))
    said.append((re.search(r"rite `Error\(([^,)]*)", out)[1].replace(BLANK, "Failed"), text))
want = ["NMustBe0", "Failed", "BadInput", "BadInputExpectedNumber", "NMustBe0"]
if [k for k, _ in said] != ["LoadError." + m for m in want]:
    BAD.append(f"one hint at a time: {want} is to be written, and it is {said}")

# ── Every hint of one compile, followed to the letter ────────────────────────
FILES = {
    "main.blz": """import "a.blz"
import "b.blz"
fn both(n: i64) -> Result<i64>
    if n > 3 return Error("no files") end
    if n > 2 return Error("too large") end
    return first(n)
end
fn main()
    println((both(1) ?? 5) + (second(1) ?? 6))
end
""",
    "a.blz": """fn first(n: i64) -> Result<i64>
    if n > 3 return Error("too large") end
    if n > 2 return Error("too large") end
    if n > 1 return Error("binary") end
    return Ok(n)
end
""",
    "b.blz": """struct BError
    n: i64
end
fn second(n: i64) -> Result<i64>
    const b = BError { n: n }
    if b.n > 3 return Error("no files (is it empty)") end
    return Ok(n)
end
""",
}
WANT = {"main.blz": ["MainError.NoFiles", "MainError.TooLarge"], "a.blz": ["AError.TooLarge", "AError.TooLarge", "AError.Binary"], "b.blz": ["SecondError.NoFiles"]}


def program(files):
    for f, text in files.items():
        os.makedirs(os.path.dirname(f) or ".", exist_ok=True)
        with open(f, "w") as h:
            h.write(text)
    p = subprocess.run([sys.argv[1], "run", next(f for f in files if f.endswith("main.blz")), "t.c"], capture_output=True, text=True, errors="replace")
    return p.returncode, p.stdout + p.stderr


def follow(name, files, want, blank=""):
    """Every hint of one compile of @files, followed: the kinds @want, and it compiles. A blank is filled with @blank."""
    rc, out = program(files)
    lines = {f: t.split("\n") for f, t in files.items()}
    tops = {f: [] for f in files}
    for f, n, hint in re.findall(r"Error at (\S+?):(\d+): E_ERROR_KIND: [^\n]*\n\s+hint: ([^\n]*)", out):
        n = int(n) - 1
        kind = re.search(r"rite `Error\(([\w.<> ]+), ", hint)[1].replace(BLANK, blank)
        lines[f][n] = re.sub(r'Error\((?=f?")', lambda _: f"Error({kind}, ", lines[f][n], count=1)
        enum = re.search(r"`enum (\w+)` / `([\w<> ]+)` / `end`", hint)
        if enum:
            tops[f] += [f"enum {enum[1]}", f"    {enum[2].replace(BLANK, blank)}", "end"]
        more = re.search(r"Add `(\w+)` to (?:the )?`enum (\w+)`", hint)
        if more:
            home = next(g for g in files if f"enum {more[2]}" in tops[g] + lines[g] or f"pub enum {more[2]}" in lines[g])
            at = tops[home] if f"enum {more[2]}" in tops[home] else lines[home]
            at.insert(next(i for i, x in enumerate(at) if x.endswith(f"enum {more[2]}")) + 1, f"    {more[1]}")
            n += home == f and at is lines[f]
        ret = re.search(r"its return type names it too, `(-> .*?)`, and", hint)
        if ret:
            up = max(i for i in range(n) if re.match(r"pub fn | +fn ", lines[f][i]))
            lines[f][up] = re.sub(r"-> .*?(?= allocs| performs|$)", lambda _: ret[1], lines[f][up])
            for e in [kind.split(".")[0], *re.findall(r"and so is `(\w+)`", hint)]:
                for x in (*tops.values(), *lines.values()):
                    x[:] = [f"pub enum {e}" if y == f"enum {e}" else y for y in x]
    done = {}
    for f, t in lines.items():
        at = sum(1 for x in t if x.startswith("import "))
        done[f] = "\n".join(t[:at] + tops[f] + t[at:])
    got = {f: re.findall(r"return Error\(([\w.]+)[,)]", t) for f, t in done.items()}
    if got != want:
        BAD.append(f"{name}: the kinds {want} are to be written, and they are {got}:\n{out}")
    rc, out = program(done)
    if rc != 0:
        BAD.append(f"{name}: with every hint followed it is refused.\n{done}\n{out}")


follow("two files of a module", FILES, WANT)
A_LINE = "    if n > 3 return Error({}) end\n"
ENDS = "    return Ok(n)\nend\n"
CALLS = 'fn main()\n    println((one(1) ?? 5) + (two(1) ?? 6))\nend\n'
follow("the same line of two files that share an enum", {
    "main.blz": 'import "e.blz"\nimport "a.blz"\nimport "b.blz"\n' + CALLS + "fn lost() -> Result<i64>\n    return Error(ShareError.Lost)\nend\n",
    "e.blz": "enum ShareError\n    Lost\nend\n",
    "a.blz": 'import "e.blz"\nfn one(n: i64) -> Result<i64>\n' + A_LINE.format('"no room"') + "    if n > 2 return Error(ShareError.Lost) end\n" + ENDS,
    "b.blz": 'import "e.blz"\nfn two(n: i64) -> Result<i64>\n' + A_LINE.format('"no room"') + "    if n > 2 return Error(ShareError.Lost) end\n" + ENDS,
}, {"main.blz": ["ShareError.Lost"], "e.blz": [], "a.blz": ["ShareError.NoRoom", "ShareError.Lost"], "b.blz": ["ShareError.NoRoom", "ShareError.Lost"]})
follow("the member is of another text, in another module", {
    "main.blz": 'import "m/a.blz"\nfn lost() -> Result<i64>\n    return Error(LoadError.NoRoom, "no room (on this disk)")\nend\nfn main()\n    println((one(1) ?? 5) + (lost() ?? 6))\nend\n',
    "m/a.blz": "pub enum LoadError\n    NoRoom\n    Failed\nend\npub fn one(n: i64) -> Result<i64>\n" + A_LINE.format('"no room"') + ENDS,
}, {"main.blz": ["LoadError.NoRoom"], "m/a.blz": ["LoadError.Failed"]}, blank="Failed")
follow("two equal texts on one line, and two that aren't", {
    "main.blz": 'fn one(n: i64) -> Result<i64>\n    match n\n        case 1 => if n > 3 return Error("no room") else return Error("no room") end\n        case 2 => if n > 3 return Error("gone") else return Error("too large") end\n        case _ => return Ok(n)\n    end\nend\nfn main()\n    println(one(5) ?? 5)\nend\n',
}, {"main.blz": ["MainError.NoRoom", "MainError.NoRoom", "MainError.Gone", "MainError.TooLarge"]})
TWO_ENUMS = "enum AError\n    Gone\nend\nenum BError\n    NoRoom\nend\n"
for name, body, kinds_said in (
    ("two enums have a member each", A_LINE.format('"no room"') + "    if n > 2 return Error(\"gone\") end\n", ["BError.NoRoom", "BError.Gone"]),
    ("one Error has a kind", A_LINE.format('"no room"') + "    if n > 2 return Error(AError.Gone) end\n", ["AError.NoRoom", "AError.Gone"]),
    ("Errors have kinds of two enums", A_LINE.format("BError.NoRoom") + '    if n > 2 return Error("late") end\n    if n > 1 return Error(AError.Gone) end\n', ["BError.NoRoom", "AError.Late", "AError.Gone"]),
    ("one has a kind of std/", A_LINE.format("LookupError.Empty") + '    if n > 2 return Error("no room") end\n', ["LookupError.Empty", "BError.NoRoom"]),
):
    follow(f"one signature for a `pub` function: {name}", {
        "main.blz": 'import "m/a.blz"\nfn main()\n    println(one(1) ?? 5)\nend\n',
        "m/a.blz": TWO_ENUMS + "pub fn one(n: i64) -> Result<i64>\n" + body + ENDS,
    }, {"main.blz": [], "m/a.blz": kinds_said})
    follow(f"one signature for a method of a `pub` type: {name}", {
        "main.blz": 'import "m/a.blz"\nfn main()\n    println(made(1).one(1) ?? 5)\nend\n',
        "m/a.blz": TWO_ENUMS + "pub struct Box\n    n: i64\nend\npub protocol Gives\n    fn one(self: *Self, n: i64) -> Result<i64>\nend\npub fn made(n: i64) -> *Box allocs\n    return alloc Box { n: n }\nend\n"
                   + "implement Gives for Box\n    fn one(self: *Box, n: i64) -> Result<i64>\n" + body + ENDS + "end\n",
    }, {"main.blz": [], "m/a.blz": kinds_said})

# ── Many Errors: each hint costs what the others do ──────────────────────────
def cost(files):
    """The least processor time of three compiles."""
    program(files)
    took = []
    for _ in range(3):
        pid = subprocess.Popen([sys.argv[1], "run", "main.blz", "t.c"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).pid
        used = os.wait4(pid, 0)[2]
        took.append(used.ru_utime + used.ru_stime)
    return min(took)


def many(n, where):
    """@n Errors with a text of their own, all in one function."""
    texts = "".join(f'    if n == {i} return Error("{"".join(chr(97 + i // 26 ** k % 26) for k in range(3))} is too large") end\n' for i in range(n))
    if where == "a private function":
        return {"main.blz": "fn one(n: i64) -> Result<i64>\n" + texts + ENDS + "fn main()\n    println(one(1).ok)\nend\n"}
    return {"main.blz": 'import "m/a.blz"\nfn main()\n    println(one(1).ok)\nend\n', "m/a.blz": "pub fn one(n: i64) -> Result<i64>\n" + texts + ENDS}


# (Four times the Errors are some four times the work; sixteen where each hint reads the function again.)
for where in ("a private function", "a `pub` function"):
    few, more = cost(many(1000, where)), cost(many(4000, where))
    if more > 8 * few:
        BAD.append(f"4,000 Errors in {where} take {more:.2f} s and 1,000 take {few:.2f} s: the hints read something again for each Error")

# ── A type that is declared twice: where the first one is, and whose ─────────
TWICE = "enum K\n    A\nend\n"
USE = "fn {0}() -> i64\n    return 1\nend\n"
LINE = subprocess.run([sys.argv[1], "--version"], capture_output=True, text=True).stdout
LINE = re.search(r"(\d+\.\d+)\.\d+", LINE)[1]
PACKAGE = {
    "app/blitz.toml": '[package]\nname = "app"\nversion = "0.1.0"\nblitz = "' + LINE + '"\n\n[deps]\ngreeter = "1.0.0"\n',
    "app/blitz.lock": '[greeter]\nversion = "1.0.0"\nsha256 = "00"\nsource = "https://example.test/greeter-1.0.0.tar.gz"\n\n[end]\n',
    "app/.blitz/pkg/greeter-1.0.0/blitz.toml": '[package]\nname = "greeter"\nversion = "1.0.0"\nblitz = "' + LINE + '"\n',
}
for name, files, said, not_said in (
    ("in two files", {"main.blz": 'import "a.blz"\n' + TWICE + "fn main()\n    println(one())\nend\n", "a.blz": "// 1\n" + TWICE + USE.format("one")}, ["main.blz:2: ", "already declared, at a.blz:2.", "take this one out: this file imports the other already."], "std/"),
    ("in two modules", {"main.blz": 'import "m/a.blz"\n' + TWICE + "fn main()\n    println(one())\nend\n", "m/a.blz": "pub " + TWICE + "pub " + USE.format("one")}, ["already declared, at m/a.blz:1.", "take this one out: this file imports the other already."], "std/"),
    ("in two files that a third one imports", {"main.blz": 'import "a.blz"\nimport "b.blz"\nfn main()\n    println(one() + two())\nend\n', "a.blz": TWICE + USE.format("one"), "b.blz": TWICE + USE.format("two")}, ["b.blz:1: ", "already declared, at a.blz:1.", 'write `import "a.blz"`.'], "std/"),
    ("in a package", {"app/src/main.blz": 'import "o.blz"\n' + TWICE + "fn main()\n    println(two())\nend\n", "app/src/o.blz": 'import "greeter/hello.blz"\n' + USE.format("two").replace("return 1", "return one()"),
                      "app/.blitz/pkg/greeter-1.0.0/hello.blz": "pub " + TWICE + "pub " + USE.format("one"), **PACKAGE}, ["app/src/main.blz:2: ", 'write `import "greeter/hello.blz"`.'], "std/"),
    ("in one file", {"main.blz": TWICE + "struct K\n    n: i64\nend\nfn main()\n    println(1)\nend\n"}, ["main.blz:4: ", "already declared, at main.blz:1.", "Give this one a name of its own"], "std/"),
    ("in std/", {"main.blz": "enum LimitError\n    A\nend\nfn main()\n    println(1)\nend\n"}, ["main.blz:1: ", "already declared, at std/", "A type of std/ keeps its name"], "import"),
):
    rc, out = program(files)
    if codes(out) != ["E_DUP_TYPE"] or [x for x in said if x not in out] or not_said in out:
        BAD.append(f"a type declared twice, {name}: {said} is to be told, and not {not_said!r}, and it says:\n{out}")
        continue
    share = "take this one out: " in out
    if share:
        # The one type that is meant, by the hint: its file is imported already.
        done = {f: t.replace(TWICE, "") if f == "main.blz" else t for f, t in files.items()}
        done["main.blz"] = done["main.blz"].replace("println(one())", "println(one() + (f() ?? 1))") + 'fn f() -> Result<i64>\n    return Error(K.A, "x")\nend\n'
        rc, out = program(done)
        if rc != 0:
            BAD.append(f"a type declared twice, {name}: with the hint followed it is refused.\n{done}\n{out}")

# ── A `pub` function ─────────────────────────────────────────────────────────
for ret in ("Result<i64>", "Result<void>", "Result<Vec<i64>>", "Result<*P>", "Result<Result<i64>>", "Result<HashMap<string, Vec<i64>>>"):
    pub = "pub " + HEAD.split("struct P")[0] + "pub struct P" + HEAD.split("struct P")[1]
    case(f"pub: {ret}", fn('    return «Error("x")»', ret=ret, head="pub fn f").replace(HEAD, pub, 1) + main())
case("pub: a template", fn('    return «Error("x")»', ret="Result<T>", head="pub generic fn f<T>", params="x: T") + main("1", "<i64>"))
case("pub: a set", fn('    return «Error("x")»', ret="Result<i64, LookupError | NumberError.OutOfRange>", head="pub fn f") + main(), "LookupError.Empty")
for text, kind in (('"empty"', "LookupError.Empty"), ('"out of range"', "NumberError.OutOfRange")):
    case(f"pub: a set that has the member: {kind}", fn(f"    return «Error({text})»", ret="Result<i64, LookupError | NumberError.OutOfRange>", head="pub fn f") + main())
    kinds(f"a set that has the member: {kind}", fn(f"    return Error({text})", ret="Result<i64, LookupError | NumberError.OutOfRange>", head="pub fn f") + main(), kind)
case("a set with an enum of the program's own", "enum Trouble\n    Big\nend\n" + fn('    return «Error("no room")»', ret="Result<i64, NumberError | Trouble>") + main())
for ret, value, read in (("i64", "r ?? 1", "f()"), ("bool", "r.ok", "f()"), ("Vec<Result<i64>>", "Vec.new(ambient, 1)", "f().length")):
    case(f"pub, and no Result: {ret}", fn(f'    const r: Result<i64> = «Error("x")»\n    println(r.ok)\n    return {value}', ret=ret, head="pub fn f") + f"fn main()\n    println({read})\nend\n")
case("pub, with no return type", HEAD + 'pub fn f()\n    const r: Result<i64> = «Error("x")»\n    println(r.ok)\nend\nfn main()\n    f()\nend\n')

# ── The text of a failure at hand ────────────────────────────────────────────
for tmpl in (False, True):
    kind = dict(head="generic fn f<T>", params="x: T") if tmpl else {}
    tail = main("1", "<i64>") if tmpl else main()
    at = " in a template" if tmpl else ""
    # The Result is of the type wanted, and of another; something follows, and nothing does.
    for ret, good in (("Result<i64>", "Ok(1)"), ("Result<string>", 'Ok("a")'), ("Result<void>", "Ok()")):
        same = ret == "Result<i64>"
        case(f"r.error, {ret}, followed{at}", fn(f"    const r = g(9)\n    if r.ok == false return «Error(r.error)» end\n    return {good}", ret=ret, **kind) + tail)
        case(f"r.error, {ret}, last{at}", fn(f"    const r = g(9)\n    if r.ok return {good} end\n    return «Error(r.error)»", ret=ret, **kind) + tail, "" if same else f"return {good}")
        case(f"r.error in a text, {ret}, followed{at}", fn(f'    const r = g(9)\n    if r.ok == false return «Error(r.error.concat(ambient, "!"))» end\n    return {good}', ret=ret, **kind) + tail)
        case(f"r.error in an f-string, {ret}, last{at}", fn(f'    const r = g(9)\n    if r.ok return {good} end\n    return «Error(f"no: {{r.error}}")»', ret=ret, **kind) + tail, f"return {good}")
        case(f"r.error in an else, {ret}{at}", fn(f"    const r = g(9)\n    if r.ok\n        return {good}\n    else\n        return «Error(r.error)»\n    end", ret=ret, **kind) + tail, "" if same else f"return {good}")
    case(f"the call's own error{at}", fn("    return «Error(g(9).error)»", **kind) + tail)
    case(f"e.text{at}", fn('    if const Error(e) = g(9) return «Error(e.text)» end\n    return Ok(1)', **kind) + tail)
    case(f"e in a text{at}", fn('    if const Error(e) = g(9) return «Error(e.concat(ambient, "!"))» end\n    return Ok(1)', **kind) + tail)
for ret, good in (("Result<i64>", "Ok(1)"), ("Result<string>", 'Ok("a")')):
    same = ret == "Result<i64>"
    case(f"behind a pointer, {ret}, followed", fn(f"    if r.ok == false return «Error(r.error)» end\n    return {good}", ret=ret, params="r: *Result<i64>") + "fn main()\n    mut r = g(9)\n    println(f(&r).ok)\nend\n")
    case(f"behind a pointer, {ret}, last", fn(f"    if r.ok return {good} end\n    return «Error(r.error)»", ret=ret, params="r: *Result<i64>") + "fn main()\n    mut r = g(9)\n    println(f(&r).ok)\nend\n", "" if same else f"return {good}")
case("a Result of nothing, last", fn("    const r: Result<void> = Ok()\n    if r.ok return Ok(1) end\n    return «Error(r.error)»") + main(), "return Ok(1)")
case("`e` is taken", fn('    const r = g(9)\n    if r.ok == false return «Error(r.error)» end\n    return Ok(e)', ret="Result<string>", params="e: string") + main('"a"'))
case("in a closure", HEAD + '''fn calls(h: fn(i64) -> Result<string>) -> bool
    return h(1).ok
end
fn main()
    const r = g(9)
    println(calls(fn(n: i64) -> Result<string>
        return «Error(r.error)»
    end))
end
''', 'return Ok("a")')

# ── What is no text, and what a refused Error leads to ───────────────────────
NOT_TEXT = {
    "a name nobody declares": ("nope", "E_UNDECLARED"),
    "a member of an enum nobody declares": ("Nope.Missing", "E_UNDECLARED"),
    "a kind of a module that isn't imported": ("NetError.Closed", "E_NOT_IMPORTED"),
    "a function nobody declares": ('nofn("a")', "E_UNKNOWN_FN"),
    "a member that isn't there": ("K.Mising", "E_UNKNOWN_MEMBER"),
    "a member that isn't there, and a text": ('K.Mising, "x"', "E_UNKNOWN_MEMBER"),
    "a kind nobody declares, and a text": ('Nope.Missing, "x"', "E_UNDECLARED"),
    "a number, and a text": ('5, "x"', "E_ERROR_KIND"),
    "a type, and a text": ('K, "x"', "E_ERROR_KIND"),
    "a type": ("K", "E_TYPE_UNRESOLVED"),
    "a number": ("5", "E_ERROR_KIND"),
    "a bool": ("true", "E_ERROR_KIND"),
    "a Result": ("g(1)", "E_ERROR_KIND"),
    "a pointer": ("&s", "E_ERROR_KIND"),
    "a union": ("U.B", "E_ERROR_KIND"),
}
for what, name in (("5", "a number"), ("n > 2", "a bool"), ("P { e: \"a\" }", "a struct"), ('5, "why"', "a number, and a text"), ('n > 2, f"{n}"', "a bool, and an f-string")):
    for pub in ("", "pub "):
        case(f"{name}: {pub}", fn(f"    if n < 9 return «Error({what})» end\n    return Ok(n)", params="n: i64", head=pub + "fn f") + main("1"))
    case(f"{name}, with a LoadError", "enum LoadError\n    Broken\nend\n" + fn(f"    if n < 9 return «Error({what})» end\n    return Ok(n)", params="n: i64") + main("1"))
for ret, good in (("Result<i64>", ""), ("Result<string>", 'return Ok("a")')):
    case(f"a whole Result, {ret}", fn("    const r = g(9)\n    return «Error(r)»", ret=ret) + main(), good)
told("an import that only a refused Error uses", 'import "std/math.blz"\nfn f() -> Result<i64>\n    const x = 4.0\n    return Error(x.sqrt())\nend\nfn main()\n    println(f().ok)\nend\n', "E_ERROR_KIND")
told("a Result that only a refused Error reads, and the operands turned about", "enum K\n    A\nend\n" + fn("    const r = g(9)\n    const s = g(8)\n    if r.ok return Error(s.ok, r.error) end\n    return Error(\"x\", K.A)") + main(), "E_ERROR_KIND", "E_ERROR_KIND")
KINDS = "pub enum K\n    A\nend\nunion U\n    B\n    C(i64)\nend\n"
for name, (what, code) in NOT_TEXT.items():
    body = f'    mut s: string = "a"\n    s = "b"\n    if s.length > 5 return Ok({{}}) end\n    return Error({what})'
    told(name, KINDS + fn(body.format("1")) + main(), code)
    told(name + ", pub", KINDS + fn(body.format("1"), head="pub fn f") + main(), code)
    told(name + ", in a template", KINDS + fn(body.format("x"), ret="Result<T>", head="generic fn f<T>", params="x: T") + main("1", "<i64>"), code)
    told(name + ", matched", KINDS + fn(body.format("1")) + "fn main()\n    match f()\n        case Ok(v) => println(v)\n        case Error(K.A) => println(2)\n    end\nend\n", code)
MATCH = "fn main()\n    match f{}({})\n        case Ok(v) => println(v)\n        case Error(K.A) => println(2)\n    end\nend\n"
for also in ("", "    if s.length == 2 return Error(K.A) end\n"):
    for head, targs, arg, params, ret in (("fn f", "", '"a"', "s: string", "Result<i64>"), ("generic fn f<T>", "<i64>", '"a", 1', "s: string, x: T", "Result<T>")):
        for pub in ("", "pub "):
            if pub and also:
                ret = ret[:-1] + ", K>"
            told(f"a match of what was refused: {pub}{head}, {also!r}", KINDS + fn(f'{also}    return Error("x")', ret=ret, head=pub + head, params=params) + MATCH.format(targs, arg), "E_ERROR_KIND")
# What holds whatever kind the refused one gets is told beside it.
TWO = "pub enum K\n    A\n    B\nend\nfn f(n: i64)\n    if n > 2 return Error(\"t\") end\n{}end\nfn main()\n{}\nend\n"
K_B = "    if n > 1 return Error(K.B) end\n"
for body, more in (("    match f(3)\n        case Ok => println(1)\n    end", "E_MATCH_EXHAUSTIVE"), ("    const r = f(3)\n    match r\n        case Ok => println(1)\n    end", "E_MATCH_EXHAUSTIVE"),
                   ("    match f(3)\n        case Ok => println(1)\n        case Error(K.A) => println(2)\n    end", ""), ("    if const Error(K.A) = f(3) println(2) end", ""), ("    if const Ok = f(3) println(2) end", ""),
                   ("    match f(3)\n        case Ok => println(1)\n        case Error(e) => println(e)\n    end", "")):
    told(f"a refused Error, and {body!r}", TWO.format("", body), "E_ERROR_KIND", *([more] if more else []))
for body, more in (("    match f(3)\n        case Ok => println(1)\n        case Error(K.A) => println(2)\n    end", "E_MATCH_EXHAUSTIVE"), ("    if const Error(K.A) = f(3) println(2) end", "E_UNUSED_RESULT"),
                   ("    match f(3)\n        case Ok => println(1)\n        case Error(K) => println(2)\n    end", "")):
    told(f"a refused Error beside `K.B`, and {body!r}", TWO.format(K_B, body), "E_ERROR_KIND", *([more] if more else []))
told("through three functions to a `pub` one", KINDS + 'fn a() -> Result<i64>\n    return Error("x")\nend\nfn b() -> Result<i64>\n    return a()\nend\npub fn c() -> Result<i64>\n    return b()\nend\npub fn d() -> Result<i64, FsError>\n    return b()\nend\nfn main()\n    println(c().ok or d().ok)\nend\n', "E_ERROR_KIND")
told("`Error_i64`, by hand", 'fn f() -> Result<i64>\n    return Error_i64("x")\nend\nfn main()\n    println(f().ok)\nend\n', "E_MANGLED_NAME")

# ── What a statement drops ───────────────────────────────────────────────────
# A refused Error was told where it is built, and one that has a kind where it is dropped.
KEEP = "\nfn keep(h: fn(i64) -> Result<void>) -> Result<void>\n    return h(9)\nend\n"
for at, head, params, call in (("", "fn put", "n: i64", "put(9)"), (" in a template", "generic fn put<T>", "n: i64, x: T", "put<i64>(9, 1)")):
    for kind, code in (('"x"', "E_ERROR_KIND"), ('K.A, "x"', "E_UNUSED_RESULT"), ("K.A", "E_UNUSED_RESULT")):
        told(f"a call that fails with Error({kind}){at}", KINDS + f"{head}({params}) -> Result<void>\n    if n > 3 return Error({kind}) end\nend\nfn main()\n    {call}\nend\n", code)
        told(f"Error({kind}) without its `return`{at}", KINDS + f"{head}({params})\n    if n > 3 Error({kind}) end\nend\nfn main()\n    {call}\nend\n", code)
        told(f"Error({kind}) under a null allocation{at}", KINDS + f"{head}({params}) -> Result<void>\n    const p: *u8 = ambient.tryAllocBytes(n)\n    if p == null return Error({kind}) end\nend\nfn main()\n    {call}\nend\n".replace("-> Result<void>\n    const", "-> Result<void> allocs\n    const"), code)
for kind, code in (('"x"', "E_ERROR_KIND"), ("K.A", "E_UNUSED_RESULT")):
    told(f"a call that is handed a closure with Error({kind})", KINDS + KEEP + f"fn main()\n    keep(fn(n: i64) -> Result<void>\n        if n > 3 return Error({kind}) end\n        return Ok()\n    end)\nend\n", code)
told("the budget's kind, and one with another refused", KINDS + 'fn put(n: i64) -> Result<void>\n    if n > 9 return Error("x") end\n    if n > 3 return Error(LimitError.ArenaBudget, "no room") end\nend\nfn main()\n    put(9)\nend\n', "E_ERROR_KIND")
told("the budget's kind alone", 'fn put(n: i64) -> Result<void>\n    if n > 3 return Error(LimitError.ArenaBudget, "no room") end\nend\nfn main()\n    put(9)\nend\n')
told("a refused one beside one that is dropped", KINDS + 'fn put(n: i64) -> Result<void>\n    if n > 9 return Error("x") end\n    if n > 3 return Error(K.A) end\nend\nfn main()\n    put(9)\nend\n', "E_ERROR_KIND", "E_UNUSED_RESULT")

case("a type parameter's value", fn("    return «Error(x)»", head="generic fn f<T>", params="x: T") + main('"a"', "<string>"))
told("a type parameter's value, a kind in the instance", KINDS + fn("    return Error(x)", head="generic fn f<T>", params="x: T") + main("K.A", "<K>"), "E_ERROR_KIND")
told("the author's own `Error_box`", "generic fn Error_box<T>(x: T) -> T\n    return x\nend\ngeneric fn Ok_box<T>(x: T) -> T\n    return x\nend\nfn main()\n    println(Error_box(4) + Ok_box(5))\nend\n")

# ── A name that is declared twice ─────────────────────────────────────────────
# Which of the two a kind is of isn't known, so only the second declaration is told.
for own in ("enum LimitError\n    TooMany\nend\n", "enum LimitError\n    ArenaBudget\n    PoolFull\nend\n", "union LimitError\n    ArenaBudget\n    Z(i64)\nend\n"):
    told(f"a program's own LimitError, and calls that push: {own!r}", own + "fn fill(v: *Vec<i64>)\n    v.push(1)\n    v.push(2)?\nend\nfn main()\n    mut v: Vec<i64> = Vec.new(ambient, 1)\n    fill(&v)\n    v.push(3)\n    println(v.length)\nend\n", "E_DUP_TYPE")
    if "ArenaBudget" in own:
        told(f"a program's own LimitError, and an Error of it: {own!r}", own + "fn f(n: i64)\n    if n > 2 return Error(LimitError.ArenaBudget) end\nend\nfn main()\n    f(3)\nend\n", "E_DUP_TYPE")

# ── A Result read by the kinds that are named ────────────────────────────────
G = "enum K\n    A\n    B\nend\nfn g(n: i64) -> Result<{0}>\n    if n == 1 return Error(K.A) end\n    if n == 2 return Error(K.B) end\n    return Ok({1})\nend\n"


def pasted(name, text):
    rc, out = compiled(text)
    if rc != 0:
        BAD.append(f"{name}: with the hint pasted it is refused.\n{text}\n{out}")


def ends(name, text):
    """@text compiles, and its program comes to an end."""
    pasted(name, text)
    if subprocess.run(["bash", "-c", '. "$BLITZ_HOME/tools/cflags.sh"; gcc -O0 $BLZ_CSEM -I "$BLITZ_HOME/lib" t.c -o t -lm -lpthread -w && timeout 10 ./t > /dev/null']).returncode != 0:
        BAD.append(f"{name}: with the hint pasted it does not run to its end.\n{text}")


def arms(hint, of):
    does = {"case Error(K.A, e) =>": " println(e)"}
    return f"match {of}\n" + "".join(f"        {a}{'' if a.endswith('break') else does.get(a, ' println(1)')}\n" for a in re.findall(r"`(case [^`]*=>(?: break)?)`", hint)) + "    end"


def left(name, text):
    """The hint of the one E_UNUSED_RESULT of @text."""
    rc, out = compiled(text)
    if codes(out) != ["E_UNUSED_RESULT"]:
        BAD.append(f"{name}: one E_UNUSED_RESULT is to be told, and it says:\n{out}")
        return ""
    return re.search(r"\n\s+hint: ([^\n]*)", out)[1]


for payload, good in (("void", ""), ("i64", "n")):
    for open_, close in (("fn main()", "end\n"), ("generic fn f<T>(x: T) -> T", "    return x\nend\nfn main()\n    println(f(1))\nend\n")):
        for bind, of in (("", "g(2)"), ("    const r = g(2)\n", "r"), ("", "2 |> g()")):
            name = f"an `if const` on `{of}` of Result<{payload}> in `{open_}`"
            head = G.format(payload, good) + open_ + "\n" + bind
            test = f"    if const Error(K.A, e) = {of} println(e) end\n"
            hint = left(name, head + test + close)
            if not hint:
                continue
            whole = re.search(r"take every failure, `(.*?)`;", hint)[1]
            by = re.search(r"write `match (.*?)` with", hint)[1]
            pasted(f"{name}, `else`", head + test.replace(" end\n", " else println(2) end\n") + close)
            pasted(f"{name}, every failure", head + f"    {whole} println(e) end\n" + close)
            pasted(f"{name}, a match", head + f"    {arms(hint, by)}\n" + close)
        name = f"a `while const` on a call of Result<{payload}> in `{open_}`"
        head = G.format(payload, good) + open_ + "\n"
        hint = left(name, head + "    while const Error(K.A, e) = g(2) println(e) end\n" + close)
        if hint:
            by = re.search(r"in it: `match (.*?)` with", hint)[1]
            # The last arm reads `e`, and leaves the loop only as the hint says.
            does = "\n                println(e)" + ("\n                break" if "`case Error(e) =>`, which ends with `break`" in hint else "")
            made = arms(hint, by).replace("    ", "        ").replace("case Error(e) => println(1)", "case Error(e) =>" + does)
            ends(f"{name}, a loop", head + f"    loop\n        {made}\n    end\n" + close)
        name = f"a `while const` on a local of Result<{payload}> in `{open_}`"
        head = G.format(payload, good) + open_ + "\n    mut r = g(1)\n    while const Error(K.A) = r\n        r = g(2)\n    end\n"
        hint = left(name, head + close)
        if hint:
            pasted(f"{name}, a match", head + f"    {arms(hint, 'r')}\n" + close)

# ── A match with a Result's arms over a value that is none ───────────────────
# Each arm is T055, and which values have no arm is not said beside it: written out, and in
# a template whose value is of a type of each instance's own.
OPEN = {"i64": "3", "f64": "0.5", "bool": "true", "string": '"s"', "Hue": "Hue.Red", "Form": "Form.Dot(1)"}
TYPES = "enum Hue\n    Red\n    Blue\nend\nunion Form\n    Dot(i64)\n    Line(i64)\nend\ngeneric struct Has<T>\n    f: T\nend\n"
ARMS = "    match {}\n        case Ok => println(1)\n{}    end\n"
for ty, value in OPEN.items():
    for second, n in (("", 1), ("        case Error(_) => println(2)\n", 2)):
        for name, body in (("written out", f"fn main()\n    const v: {ty} = {value}\n" + ARMS.format("v", second) + "end\n"),
                           ("a field written out", f"fn main()\n    const h = Has<{ty}> {{ f: {value} }}\n" + ARMS.format("h.f", second) + "end\n"),
                           ("a field in a template", "generic fn g<T>(h: Has<T>)\n" + ARMS.format("h.f", second) + f"end\nfn main()\n    g<{ty}>(Has<{ty}> {{ f: {value} }})\nend\n")):
            if "template" in name:
                n *= 2  # The template as written says it of `T` as well, for every instance (#1082).
            told(f"a Result's arms over a {ty}, {name}, {n} reports", TYPES + body, *["T055"] * n)
# With no arm of a Result the values that have none are told as ever.
told("an open set with an arm for one value", "fn main()\n    const v = 3\n    match v\n        case 1 => println(1)\n    end\nend\n", "E_MATCH_EXHAUSTIVE")

for b in BAD:
    print("FAIL:", b)
if BAD:
    sys.exit(f"{len(BAD)} failed")
print("ok: each hint of E_ERROR_KIND, and of a Result read by its kinds, compiles as it is printed, and one mistake is told once")
PY
