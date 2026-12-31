#!/usr/bin/env bash
# What E_UNREACHABLE tells its reader to do can be done: each way that a hint names is
# written into its program as it is printed, and the program compiles.
#
#   - a cleanup (a free, or a call by a parameter's `@release`) has one way, its `defer`,
#     and so has a value handed back by one;
#   - a call on a value that the block made may be the author's own cleanup, so the `defer`
#     comes first; no hint tells to delete a call before it tells the other ways;
#   - a statement that only leaves has one way: it goes;
#   - one mistake is told once: a function that was refused itself says nothing of the
#     statement after its call, wherever the two stand, through others that call it, and
#     whatever it was refused for. The same program without that mistake is refused.
#
# And where a call's value is used its signature is believed: what follows is accepted.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_unreachable_hints.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
python3 - "$BLITZC" <<'PY'
import re, subprocess, sys

BAD = []


def compiled(text):
    with open("t.blz", "w") as f:
        f.write(text)
    p = subprocess.run([sys.argv[1], "run", "t.blz", "t.c"], capture_output=True, text=True, errors="replace")
    return p.returncode, p.stdout + p.stderr


def codes(out):
    return re.findall(r"Error at [^\n]*?:\d+: (\w+)", out)


def told(name, text, *want):
    """Exactly the codes @want."""
    rc, out = compiled(text)
    if codes(out) != list(want) or (rc == 0) != (not want):
        BAD.append(f"{name}: {list(want)} is to be told, and it says:\n{out}\n{text}")


def ways(text, hint):
    """Each program that @hint tells to write: the line marked `X` is the exit, the one marked `D` never runs."""
    lines = text.split("\n")
    x = next(i for i, l in enumerate(lines) if l.startswith("X"))
    d = next(i for i, l in enumerate(lines) if l.startswith("D"))
    dead = lines[d][1:]
    pad = dead[: len(dead) - len(dead.lstrip())]
    clean = [l[1:] if l[:1] in "XD" else l for l in lines]
    rest = clean[:d] + clean[d + 1:]

    def before(line):
        return "\n".join(rest[:x] + [line] + rest[x:])

    out = {}
    form = re.search(r"rite it (?:there )?as `(defer .*?)`", hint)
    if form:
        out["defer"] = before(pad + form[1])
    if re.search(r"[Mm]ove it before", hint):
        out["move"] = before(dead)
    if re.search(r"[Dd]elete it", hint):
        out["delete"] = "\n".join(rest)
    return out


def case(name, text, want, skip=()):
    """One E_UNREACHABLE whose hint names the ways @want, in that order; all compile but those in @skip."""
    rc, out = compiled(re.sub(r"(?m)^[XD]", "", text))
    if codes(out) != ["E_UNREACHABLE"]:
        BAD.append(f"{name}: one E_UNREACHABLE is to be told, and it says:\n{out}")
        return
    hint = re.search(r"E_UNREACHABLE: [^\n]*\n\s+hint: ([^\n]*)", out)[1]
    found = ways(text, hint)
    order = sorted(found, key=lambda w: re.search({"defer": "as `defer", "move": "[Mm]ove it before", "delete": "[Dd]elete it"}[w], hint).start())
    if order != want.split():
        BAD.append(f"{name}: the ways are to be {want}, and they are {order}: {hint}")
        return
    for way in order:
        rc, out = compiled(found[way])
        if (rc != 0) != (way in skip):
            BAD.append(f"{name}: with `{way}` it is {'accepted' if rc == 0 else 'refused'}.\nhint: {hint}\n{found[way]}\n{out}")


SERVE = "fn serve()\n    loop\n        println(\"on\")\n    end\nend\n"
APP = '''struct App
    arena: *Arena
    n: i64
    text: string
end
fn App_run(app: *App)
    loop
        app.n = app.n + 1
        println(app.text)
        if app.n > 3 exit(0) end
    end
end
fn App_close(app: *App)
    app.arena.destroy()
end
fn App_save(app: *App) -> Result<void>
    if app.n > 9 return Error(NumberError.OutOfRange, "too many") end
    return Ok()
end
fn App_count(app: *App) -> i64
    return app.n
end
fn shut(app: *App)
    app.arena.destroy()
end
'''
MADE = "    mut a = Arena.new(64)\n    mut app = App { arena: &a, n: 0, text: \"\" }\n    app.text = \"te\".concat(app.arena, \"xt\")\n"
KEPT = "    mut a = Arena.new(64)\n    defer a.destroy()\n    mut app = App { arena: &a, n: 0, text: \"\" }\n    app.text = \"te\".concat(app.arena, \"xt\")\n"
FILE = "allow fs path(\"x\"), stdio\n" + SERVE

# ── A cleanup ────────────────────────────────────────────────────────────────
case("an arena", SERVE + "fn main()\n    mut a: Arena = Arena.new(4096)\nX    serve()\nD    a.destroy()\nend\n", "defer")
case("an arena, after `exit`", "fn main()\n    mut a: Arena = Arena.new(4096)\nX    exit(0)\nD    a.destroy()\nend\n", "defer")
case("an arena, after a `return`", "fn f() -> i64\n    mut a: Arena = Arena.new(4096)\nX    return 1\nD    a.destroy()\nend\nfn main()\n    println(f())\nend\n", "defer")
for take, form in (("f.close()?", "defer"), ("_ = f.close()", "defer"), ("return f.close()", "defer")):
    case(f"a file: {take}", FILE + f"fn note(a: *Arena) -> Result<void>\n    const f: File = File.openWrite(a, \"x\")?\nX    serve()\nD    {take}\nend\nfn main()\n    _ = note(ambient)\nend\n", form)
case("a file, in `main`", FILE + "fn main()\n    const f: File = File.openWrite(ambient, \"x\")?\nX    serve()\nD    f.close()?\nend\n", "defer")

# ── A call on a value that the block made ────────────────────────────────────
case("the author's cleanup", APP + "fn main()\n" + MADE + "X    app.run()\nD    app.close()\nend\n", "defer move delete", skip=("move",))
case("the author's cleanup, handed the address", APP + "fn main()\n" + MADE + "X    app.run()\nD    shut(&app)\nend\n", "defer move delete", skip=("move",))
case("one with a Result, `?`", APP + "fn main()\n" + KEPT + "X    app.run()\nD    app.save()?\nend\n", "defer move delete")
case("one with a Result, discarded", APP + "fn main()\n" + KEPT + "X    app.run()\nD    _ = app.save()\nend\n", "defer move delete")
case("one with a Result, handed back", APP + "fn go() -> Result<void>\n" + KEPT + "X    app.run()\nD    return app.save()\nend\nfn main()\n    go()?\nend\n", "defer delete")
case("through a field", APP + "struct Box\n    app: App\nend\nfn main()\n" + KEPT + "    mut b = Box { app: app }\nX    b.app.run()\nD    b.app.save()?\nend\n", "defer move delete")

# ── Any other statement ──────────────────────────────────────────────────────
case("a call that is handed nothing of the block", SERVE + "fn main()\nX    serve()\nD    println(\"bye\")\nend\n", "move defer delete")
case("a call on a parameter", APP + "fn go(app: *App) -> Result<void>\nX    app.run()\nD    app.save()?\nend\nfn main()\n" + KEPT + "    go(&app)?\nend\n", "move defer delete")
case("an assignment", SERVE + "fn main()\n    mut n: i64 = 1\n    println(n)\nX    serve()\nD    n = 2\nend\n", "move delete")
case("a block of statements", SERVE + "fn f(n: i64)\nX    serve()\nD    if n > 1 println(n) end\nend\nfn main()\n    f(2)\nend\n", "move delete")

# ── A statement that only leaves ─────────────────────────────────────────────
DIE = "fn die(msg: string)\n    eprintln(msg)\n    exit(2)\nend\n"
case("the `return` that 0.12 asked for", DIE + "fn pick(n: i64) -> i64\n    if n > 0 return n end\nX    die(\"no\")\nD    return 0\nend\nfn main()\n    println(pick(1))\nend\n", "delete")
case("a `return` that computes", DIE + "fn pick(n: i64) -> i64\n    if n > 0 return n end\nX    die(\"no\")\nD    return pick(1)\nend\nfn main()\n    println(pick(1))\nend\n", "delete")
case("a `break`", DIE + "fn main()\n    for i in 0 .. 3\nX        die(\"no\")\nD        break\n    end\nend\n", "delete")
case("an `exit`", SERVE + "fn main()\nX    serve()\nD    exit(1)\nend\n", "delete")

# ── A function that was refused itself ───────────────────────────────────────
# `{bad}` stands for the mistake and `{good}` for the line without it.
FNS = {
    "an arm is missing": ("enum Mode\n    Quit\n    Stay\nend\n", "fn act(m: Mode)\n    match m\n        case Mode.Quit => exit(0)\n{}    end\nend\n", "", "        case Mode.Stay => exit(1)\n", "Mode.Stay", "E_MATCH_EXHAUSTIVE"),
    "a kind of failure has no arm": ("enum K\n    A\n    B\nend\nfn g(n: i64) -> Result<void>\n    if n > 5 return Error(K.A, \"a\") end\n    if n > 4 return Error(K.B, \"b\") end\n    return Ok()\nend\n", "fn act(n: i64)\n    match g(n)\n        case Ok => exit(0)\n        case Error(K.A) => exit(1)\n{}    end\nend\n", "", "        case Error(K.B) => exit(2)\n", "1", "E_MATCH_EXHAUSTIVE"),
    "a number has no arm": ("", "fn act(n: i64)\n    match n\n        case 1 => exit(0)\n{}    end\nend\n", "", "        case _ => exit(1)\n", "1", "E_MATCH_EXHAUSTIVE"),
    "a mistake that has nothing to do with it": ("", "fn act(n: i64)\n{}    exit(n)\nend\n", "    println(nope)\n", "    println(n)\n", "1", "E_UNDECLARED"),
    "a mistake in a parameter": ("", "fn act({})\n    exit(1)\nend\n", "n: Nope", "n: i64", "1", "E_UNKNOWN_TYPE"),
}
CALLERS = {
    "": "fn main()\n    act({})\n    println(\"right\")\nend\n",
    ", through another": "fn via()\n    act({})\nend\nfn main()\n    via()\n    println(\"right\")\nend\n",
    ", through three": "fn a()\n    b()\nend\nfn b()\n    if 1 > 2 c() else exit(4) end\nend\nfn c()\n    act({})\nend\nfn main()\n    a()\n    println(\"right\")\nend\n",
    ", on one branch": "fn main()\n    if 1 > 2 exit(3) else act({}) end\n    println(\"right\")\nend\n",
    ", in a template": "generic fn go<T>(x: T)\n    act({})\n    println(x)\nend\nfn main()\n    go(1)\nend\n",
    ", in a closure": "fn run(f: fn(i64))\n    f(1)\nend\nfn main()\n    run(fn(n: i64)\n        act({})\n        println(n)\n    end)\nend\n",
}
for name, (head, fn, bad, good, arg, code) in FNS.items():
    for how, caller in CALLERS.items():
        call = caller.format(arg)
        told(f"{name}{how}, before its caller", head + fn.format(bad) + call, code)
        told(f"{name}{how}, after its caller", head + call + fn.format(bad), code)
        told(f"{name}{how}, mended", head + fn.format(good) + call, "E_UNREACHABLE")
for bad, want in (("    println(nope)\n", ["E_UNDECLARED"]), ("", ["E_UNREACHABLE", "E_UNREACHABLE"])):
    told("two that call each other, one of them past such a call", f"fn act()\n{bad}    exit(0)\nend\nfn a()\n    act()\n    b()\nend\nfn b()\n    a()\nend\nfn main()\n    b()\n    println(1)\nend\n", *want)
told("two functions of one name, of which one ends", "fn act()\n    exit(0)\nend\nfn act()\n    println(1)\nend\nfn main()\n    act()\n    println(2)\nend\n", "E_DUP_FN")
told("the match of a call whose Error was refused", "enum K\n    A\nend\nfn g(n: i64) -> Result<void>\n    if n > 5 return Error(\"x\") end\n    return Ok()\nend\nfn act(n: i64)\n    match g(n)\n        case Ok => exit(0)\n        case Error(K.A) => exit(1)\n    end\nend\nfn main()\n    act(1)\n    println(2)\nend\n", "E_ERROR_KIND")
told("a template that was refused", "generic fn act<T>(x: T)\n    println(nope)\n    exit(1)\nend\nfn main()\n    act(1)\n    println(2)\nend\n", "E_UNDECLARED")
told("a method that was refused", "protocol Stops\n    fn stop(self: *Self)\nend\nstruct A\n    n: i64\nend\nimplement Stops for A\n    fn stop(self: *A)\n        println(nope)\n        exit(self.n)\n    end\nend\nfn main()\n    mut x = A { n: 1 }\n    x.stop()\n    println(2)\nend\n", "E_UNDECLARED")
told("a mistake beside one that ends, in another function", "fn act()\n    exit(0)\nend\nfn other()\n    println(nope)\nend\nfn main()\n    other()\n    act()\n    println(2)\nend\n", "E_UNDECLARED", "E_UNREACHABLE")
told("a mistake in the caller", "fn act()\n    exit(0)\nend\nfn main()\n    println(nope)\n    act()\n    println(2)\nend\n", "E_UNDECLARED", "E_UNREACHABLE")

# ── A call whose value is used ───────────────────────────────────────────────
STUB = "fn area(n: i64) -> i64\n    eprintln(\"not written yet\")\n    exit(n)\nend\nfn serve(n: i64) -> Result<void>\n    loop\n        println(n)\n    end\nend\n"
for name, use in {
    "a value": "    const n = area(1)\n    println(n)\n",
    "an argument": "    println(area(1))\n    println(2)\n",
    "a `?`": "    serve(1)?\n    println(2)\n",
    "a discard": "    _ = serve(1)\n    println(2)\n",
    "a condition": "    if area(1) > 2 println(1) end\n    println(2)\n",
}.items():
    told(f"used: {name}", STUB + f"fn main()\n{use}end\n")
told("a Result that can't fail, and that nothing takes", STUB + "fn main()\n    serve(1)\n    println(2)\nend\n", "E_UNREACHABLE")
told("a Result that its signature says may fail, and that nothing takes, is told that alone", STUB.replace("Result<void>", "Result<void, NumberError.OutOfRange>") + "fn main()\n    serve(1)\n    println(2)\nend\n", "E_UNUSED_RESULT")
told("a number that nothing takes", STUB + "fn main()\n    area(1)\n    println(2)\nend\n", "E_UNREACHABLE")

for b in BAD:
    print("FAIL:", b)
if BAD:
    sys.exit(f"{len(BAD)} failed")
print("ok: each way that E_UNREACHABLE names compiles as it is printed, and one mistake is told once")
PY
