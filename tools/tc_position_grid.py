#!/usr/bin/env python3
"""
THE TYPECHECKER POSITION GRID — at which positions does the typechecker never
ask a rule it already has?

WHY. Most typechecker defects found since 2026-11 had one shape: a diagnostic
with a code existed, and some POSITION a value flows into never asked it (an
integer for a closure parameter, an integer into a `*Arena` field, `_ = e` on
a generic container, an ordering of two pointers). The second shape: where the
typechecker did not decide, the emitted C decided. A suite of examples cannot
show which positions are never asked; a grid of (position x defect) can.

WHAT. One small program per cell, plus its CONTROL: the same program with a
value of the right type in the slot, which must compile and run. Each cell is
compiled with build/blitzc, its C linked with the compiler `blz run`
uses (clang if present, the same flags), and run. A cell lands in exactly one
bucket:
  rejected    the compiler refused it with a diagnostic code
  c-rejects   the compiler ACCEPTED it and the C compiler refused the C
  runs        the compiler ACCEPTED it and the program ran (exit and stop
              text recorded: silently wrong, or a runtime stop)
  crash       the compiler died (signal, timeout, or exit with no code)
  n/a         the cell cannot be written; the reason is printed. A control
              that fails without a registered reason is a GENERATOR bug and
              the run says so (bucket control-fail) instead of skipping it.
A cell's C is also compiled with the build's strict flags (BLZ_CWARN), so a
`runs` cell says whether strict C would have caught it.

The axes are read off the typechecker: POSITIONS are the places a value meets
a declared or grammar-fixed type (the callers of TC_types_assignable /
TC_value_slot_assignable, plus the grammar slots: conditions, bounds, holes,
operator operands); DEFECTS are a wrong-kind value for the slot.

THE GATE (--gate). tools/tc_position_grid.known lists every cell the compiler
decides that is not rejected with a code, with its note. The gate fails on:
  - a cell outside its listed bucket (unlisted = rejected), in either direction;
  - an n/a row whose control was refused with a code other than its note, or
    whose defect program is not rejected with a code (an n/a cell is excused
    because it cannot be written, not because the wrong value is let through);
  - a listed row that is not a cell the compiler decides — a position, defect
    or form the generator does not have, or a cell n/a by the generator alone —
    a bucket no row holds, a note of the wrong kind (an n/a row's is a code,
    every other row's an issue `#N`), or an issue that is not open. These are
    read off the list and the generator, so they fail whatever the run asks.

--fast (what `blz check` runs) asks every cell of the product, each control
judged by the typechecker alone: a control's C is not compiled or run. A
compiler change that makes a control's C fail is seen by the full run (the
weekly job), which links and runs every control. A cell's own C is compiled
and run in both modes whenever the compiler accepts it.

Usage: tools/tc_position_grid.py [--out DIR] [--jobs N] [--only POS[,POS]]
                                 [--defects D[,D]] [--forms F[,F]] [--keep]
                                 [--fast] [--gate] [--compiler BLITZC]
  Writes DIR/results.jsonl and DIR/grid.md (table + counts + every
  non-rejected cell's program and output). Default DIR: build/tc_grid.
  Run it through ~/.cache/blitz-heavy-run.sh on a shared machine.
"""
import argparse, concurrent.futures, hashlib, json, os, re, resource, shutil, subprocess, sys, threading

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import l015_soundness  # noqa: E402
BLITZC = os.path.join(REPO, "build", "blitzc")
LIB = os.path.join(REPO, "lib")
MEM_LIMIT = 6_000_000 * 1024  # ulimit -v 6000000 (KiB)


def cflags():
    """BLZ_CSEM, BLZ_CSIZE, BLZ_CRETIRE, BLZ_CHECKED and BLZ_CWARN as blitz.sh sets them."""
    script = (f'. "{REPO}/tools/cflags.sh"; '
              f'eval "$(sed -n \'/^BLZ_CWARN=/,/dangling-pointer"$/p\' "{REPO}/blitz.sh")"; '
              'printf "%s\\n%s\\n%s\\n%s\\n%s\\n" "$BLZ_CSEM" "$BLZ_CSIZE" "$BLZ_CRETIRE" "$BLZ_CHECKED" "$BLZ_CWARN"')
    out = subprocess.run(["bash", "-c", script], capture_output=True, text=True, check=True).stdout.split("\n")
    return {"BLZ_CSEM": out[0].split(), "BLZ_CSIZE": out[1].split(), "BLZ_CRETIRE": out[2].split(),
            "BLZ_CHECKED": out[3].split(), "BLZ_CWARN": out[4].split()}


def edit_cc():
    if os.environ.get("BLITZ_CC"):
        return os.environ["BLITZ_CC"]
    return "clang" if shutil.which("clang") else "gcc"


# ── DEFECTS: a slot type S, a value G of that type, a wrong-kind value W ──────
# Names a value uses are declared by SETUP in the function that holds the slot.
SETUP = {
    "ap": ("*A", "const ap: *A = alloc A { x: 1 }"),
    "bp": ("*B", "const bp: *B = alloc B { y: 2 }"),
    "av": ("A", "const av: A = A { x: 1 }"),
    "bv": ("B", "const bv: B = B { y: 2 }"),
    "vs": ("Vec<string>", 'mut vs: Vec<string> = Vec.new(ambient, 2)\nvs.push("a")'),
    "vi": ("Vec<i64>", "mut vi: Vec<i64> = Vec.new(ambient, 2)\nvi.push(1)"),
    # (Pointers that a function may return or hand to a task: in an arena, not to a local.)
    "vsp": ("*Vec<string>", "const hvs: *HVS = alloc HVS { v: Vec.new(ambient, 2) }\nconst vsp: *Vec<string> = &hvs.v"),
    "vip": ("*Vec<i64>", "const hvi: *HVI = alloc HVI { v: Vec.new(ambient, 2) }\nconst vip: *Vec<i64> = &hvi.v"),
    # 300, but not a compile-time constant: a constant is judged by its value
    "iv": ("i64", "const iv: i64 = g() + 299"),
    "uv": ("u8", "const uv: u8 = 3"),
    "fv": ("f64", "const fv: f64 = 1.5"),
    "sv": ("string", 'const sv: string = "s"'),
    "bo": ("bool", "const bo: bool = g() == 1"),
    "e1": ("E1", "const e1: E1 = E1.P"),
    "e2": ("E2", "const e2: E2 = E2.Q"),
    "u1": ("U1", "const u1: U1 = U1.X(1)"),
    "u2": ("U2", "const u2: U2 = U2.Y(1)"),
    "wv": ("u64", "const wv: u64 = 3"),
    "hs": ("HashMap<string, i64>", "mut hs: HashMap<string, i64> = HashMap.new(ambient, 4)"),
    "hm": ("HashMap<string, string>", "mut hm: HashMap<string, string> = HashMap.new(ambient, 4)"),
}
CLO_G = "fn(n: i64) -> i64 return n end"
CLO_W = "fn(t: string) -> i64 return 1 end"
# The same values where only a top-level (compile-time) form can stand.
TOP_FORM = {"ap": "alloc A { x: 1 }", "bp": "alloc B { y: 2 }", "av": "A { x: 1 }",
            "bv": "B { y: 2 }", "iv": "300", "uv": "3", "fv": "1.5", "sv": '"s"', "bo": "true",
            "e1": "E1.P", "e2": "E2.Q", "u1": "U1.X(1)", "u2": "U2.Y(1)"}
# A literal spelling of a value, for the `literal` form.
LITERAL = {"iv": "300", "uv": "3", "fv": "1.5", "sv": '"s"', "bo": "true", "null": "null"}

DEFECTS = [
    # id, label, S, G, W, K (the type of W)
    ("int_for_ptr", "integer for pointer", "*A", "ap", "iv", "i64"),
    ("ptr_for_int", "pointer for integer", "i64", "iv", "ap", "*A"),
    ("int_for_arena", "integer for *Arena", "*Arena", "ambient", "iv", "i64"),
    ("struct_for_ptr", "struct value for pointer (A for *A)", "*A", "ap", "av", "A"),
    ("ptr_for_struct", "pointer for struct value (*A for A)", "A", "av", "ap", "*A"),
    ("wrong_pointee", "wrong pointee (*B for *A)", "*A", "ap", "bp", "*B"),
    ("wrong_struct", "wrong struct (B for A)", "A", "av", "bv", "B"),
    ("wrong_enum", "wrong enum (E2 for E1)", "E1", "e1", "e2", "E2"),
    ("wrong_union", "wrong union (U2 for U1)", "U1", "u1", "u2", "U2"),
    ("wrong_targ", "wrong type argument (Vec<i64> for Vec<string>)", "Vec<string>", "vs", "vi", "Vec<i64>"),
    ("wrong_ptr_targ", "pointer to the wrong instance (*Vec<i64> for *Vec<string>)", "*Vec<string>", "vsp", "vip", "*Vec<i64>"),
    ("wrong_map_targ", "HashMap<string, string> for HashMap<string, i64>", "HashMap<string, i64>", "hs", "hm", "HashMap<string, string>"),
    ("int_for_closure", "integer for a closure", "fn(i64) -> i64", CLO_G, "iv", "i64"),
    ("wrong_closure", "closure of the wrong signature", "fn(i64) -> i64", CLO_G, CLO_W, "fn(string) -> i64"),
    ("result_for_t", "Result<i64> for i64", "i64", "iv", "mk_res()", "Result<i64>"),
    ("wrong_result", "Result<string> for Result<i64>", "Result<i64>", "mk_res()", "mk_res_s()", "Result<string>"),
    # A Blitz fn with no return type is a Result<void> command; the void calls
    # are the runtime's own C functions (print, println).
    ("void_value", "void call as a value", "i64", "iv", 'print("")', "void"),
    ("fn_as_value", "function name as a value", "i64", "iv", "g", "fn"),
    # The prefix head of a fused chain, with no terminal to end the chain (#994).
    ("chain_head", "iterator-chain head with no terminal", "i64", "iv", "Vec_iter<i64>(&vi)", "head"),
    ("arity", "one argument too many", "i64", "iv", "iv", "arity"),
    ("sign_width", "i64 into u8 (width/sign)", "u8", "uv", "iv", "i64"),
    ("u64_for_i64", "u64 for i64 (same width, sign)", "i64", "iv", "wv", "u64"),
    ("float_for_int", "f64 for i64", "i64", "iv", "fv", "f64"),
    ("string_for_num", "string for i64", "i64", "iv", "sv", "string"),
    ("num_for_string", "i64 for string", "string", "sv", "iv", "i64"),
    ("null_for_value", "null for i64", "i64", "iv", "null", "null"),
    ("num_for_bool", "i64 for bool", "bool", "bo", "iv", "i64"),
]
DEF_BY_ID = {d[0]: d for d in DEFECTS}

PRELUDE = """struct HVS
    v: Vec<string>
end
struct HVI
    v: Vec<i64>
end
struct A
    x: i64
end
struct B
    y: i64
end
enum E1
    P
    Q
end
enum E2
    P
    Q
end
union U1
    X(i64)
    Z
end
union U2
    Y(i64)
    Z
end
fn mk_res() -> Result<i64>
    return Ok(1)
end
fn mk_res_s() -> Result<string>
    return Ok("s")
end
fn nothing()
    mut z: i64 = 0
    z = z + 1
end
fn g() -> i64
    return 1
end
"""

# ── FORMS: how the value reaches the slot ─────────────────────────────────────
# The typechecker is silent when it cannot type the value ("unknown is
# assignable"), so the same defect is asked once per spelling of the value.
# A form maps (expr, type) to (expr', setup lines, top decls, extra locals) or
# a reason it does not apply. Locals a form declares are named zq*; their
# declarations go where the value's own setup goes.
FORMS = ["local", "literal", "paren", "call", "generic_call", "field", "ptr_field",
         "index", "method", "deref", "coalesce", "closure_param"]
NOT_A_VALUE = {"void": "a void call is no value to wrap", "fn": "a function name is wrapped by no form but itself",
               "head": "a chain head is no value to wrap: it is lowered with the chain a terminal ends",
               "arity": "an arity cell has no wrong value to wrap"}


def form(f, expr, ty):
    """Spell value `expr` of type `ty` in form f. Returns (expr, setup, top, locals) or a str reason."""
    if f == "local":
        return (expr, "", "", {})
    if ty in NOT_A_VALUE:
        return NOT_A_VALUE[ty]
    if f == "literal":
        if expr in LITERAL:
            return (LITERAL[expr], "", "", {})
        return f"{ty} has no literal"
    if expr == "null" and f not in ("paren",):
        return "null is only a literal"
    if f == "paren":
        return (f"({expr})", "", "", {})
    al = " allocs" if re.search(r"\balloc\b|\bambient\b", setup_for(expr) + " " + expr) else ""
    if ty.startswith("fn(") and f not in ("paren",):
        return "a closure is only ever an argument: no form but the literal itself holds one"
    if f == "call":
        return ("zqmk()", "", f"fn zqmk() -> {ty}{al}\n{setup_for(expr)}\n    return {expr}\nend", {})
    if f == "generic_call":
        return (f"zqid<{ty}>({expr})", "", "generic fn zqid<T>(x: T) -> T\n    return x\nend", {})
    if f == "field":
        return ("zqh.f", f"const zqh: ZqH = ZqH {{ f: {expr} }}", f"struct ZqH\n    f: {ty}\nend", {"zqh": "ZqH"})
    if f == "ptr_field":
        return ("zqhp.f", f"const zqhp: *ZqH = alloc ZqH {{ f: {expr} }}", f"struct ZqH\n    f: {ty}\nend", {"zqhp": "*ZqH"})
    if f == "index":
        return ("zqv[0]", f"mut zqv: Vec<{ty}> = Vec.new(ambient, 1)\nzqv.push({expr})", "", {"zqv": f"Vec<{ty}>"})
    if f == "method":
        return ("zqm.get()", f"mut zqm: ZqH = ZqH {{ f: {expr} }}",
                f"struct ZqH\n    f: {ty}\nend\nfn ZqH_get(self: *ZqH) -> {ty}\n    return self.f\nend", {"zqm": "ZqH"})
    if f == "deref":
        return ("raw(zqp[0])", f"mut zqc: {ty} = {expr}\nconst zqp: *{ty} = &zqc", "", {"zqp": f"*{ty}"})
    if f == "coalesce":
        if ty.startswith("Result"):
            return "a Result payload of a Result is not the shape (`??` unwraps one level)"
        # parenthesized: `??` binds looser than every binary operator
        return (f"(zqr() ?? {expr})", "",
                f"fn zqr() -> Result<{ty}>{al}\n{setup_for(expr)}\n    return Ok({expr})\nend", {})
    if f == "closure_param":
        # the value is a closure's parameter: the slot sits inside the closure
        return ("zqcp", "", "", {"zqcp": ty, "__closure__": ty})
    raise ValueError(f)


def names_in(expr, extra=None):
    pool = dict(SETUP)
    pool.update(extra or {})
    return [n for n in pool if re.search(r"\b%s\b" % n, expr)]


def setup_for(*exprs):
    seen = []
    for e in exprs:
        for n in names_in(e):
            if n not in seen:
                seen.append(n)
    return "\n".join(SETUP[n][1] for n in seen)


def params_for(exprs, extra):
    """Parameters (and the matching arguments) for every local the exprs name."""
    seen = []
    for e in exprs:
        for n in names_in(e, extra):
            if n not in seen and not n.startswith("__"):
                seen.append(n)
    typ = lambda n: extra[n] if n in extra else SETUP[n][0]
    return ", ".join(f"{n}: {typ(n)}" for n in seen), ", ".join(seen)


def top_form(expr):
    return re.sub(r"\b(%s)\b" % "|".join(TOP_FORM), lambda m: TOP_FORM[m.group(1)], expr)


# ── POSITIONS ─────────────────────────────────────────────────────────────────
# Each position is (id, label, spec). spec keys:
#   top   top-level declarations (may use {S} {V} {G} {SETUP} {PARAMS})
#   body  lines of site() (may use {S} {V} {G} {SETUP} {ARGS})
#   call  True: the slot is a call argument, so `arity` applies ({ARGS})
#   fixed (F, G_F, valid kinds): the grammar fixes the slot's type to F; a
#         column whose W already fits F is n/a, and so is a column whose W
#         another column already puts there.
#   toplevel True: values take their compile-time form (TOP_FORM)
#   unsafe True: site() and main() perform unsafe (an @extern call)
#   imports extra import lines
#   typed True: the slot takes a value of the type {K} that the setup made, so the form the value was written in
#         doesn't reach it: asked in local form, of the values whose type an element can have
#   vi    True: the body names the Vec<i64> of SETUP
#   header C header written next to the program
P = []


def pos(pid, label, **spec):
    P.append((pid, label, spec))


pos("arg_fn", "argument: plain fn",
    top="fn take(p: {S}) -> i64\n    return 1\nend",
    body="{SETUP}\nconst r: i64 = take({ARGS})", call=True)
pos("arg_method", "argument: method (UFCS dot form)",
    top="struct H\n    h: i64\nend\nfn H_take(self: *H, p: {S}) -> i64\n    return 1\nend",
    body="{SETUP}\nmut hh: H = H { h: 1 }\nconst r: i64 = hh.take({ARGS})", call=True)
pos("arg_static", "argument: static fn (Type.fn)",
    top="struct H\n    h: i64\nend\nfn H_make(p: {S}) -> i64\n    return 1\nend",
    body="{SETUP}\nconst r: i64 = H.make({ARGS})", call=True)
pos("arg_closure_param", "argument: call through a closure parameter",
    top="fn apply(f: fn({S}) -> i64{PCOMMA}{PARAMS}) -> i64 allocs\n    return f({ARGS})\nend",
    body="{SETUP}\nconst r: i64 = apply(fn(p: {S}) -> i64 return 1 end{PCOMMA}{PARGS})", call=True)
pos("arg_generic_fn", "argument: generic fn, concrete parameter",
    top="generic fn gtake<T>(t: T, p: {S}) -> i64\n    return 1\nend",
    body="{SETUP}\nconst r: i64 = gtake<i64>(1, {ARGS})", call=True)
pos("arg_generic_infer", "argument: generic fn, T inferred from the other argument",
    top="generic fn pick<T>(a: T, b: T) -> T\n    return a\nend",
    body="{SETUP}\nconst x: {S} = pick({G}, {ARGS}){USE_X}", call=True)
pos("arg_container_method", "argument: generic container method (Vec<S>.push)",
    body="{SETUP}\nmut cv: Vec<{S}> = Vec.new(ambient, 2)\ncv.push({ARGS})", call=True)
pos("arg_pipe", "argument: piped `|>` slot",
    top="fn take(p: {S}) -> i64\n    return 1\nend",
    body="{SETUP}\nconst r: i64 = {V} |> take()", arity_body="{SETUP}\nconst r: i64 = {G} |> take({G})", call=True)
pos("arg_extern", "argument: @extern C function",
    top='@extern(header: "wrap.h", symbol: "take_c")\n{WRITES}fn ctake(p: {S}) -> i64 performs unsafe\nend',
    body="{SETUP}\nconst r: i64 = ctake({ARGS})", call=True, unsafe=True,
    header="#define take_c(...) ((int64_t)1)\n")
pos("arg_std_ffi", "argument: std FFI builtin (String.fromInt's i64)",
    body="{SETUP}\nconst s: string = String.fromInt(ambient, {ARGS})", call=True,
    fixed=("i64", "iv", {"i64", "E2"}))
pos("arg_println", "argument: println",
    body="{SETUP}\nprintln({ARGS})", call=True,
    fixed=("printable", "iv", {"i64", "f64", "string", "E2", "u64"}))
pos("arg_union_ctor", "argument: union variant payload",
    top="union U\n    Va({S})\n    Vb\nend",
    body="{SETUP}\nconst u: U = U.Va({ARGS}){READ}", held="u", call=True)
pos("return", "return value",
    top="fn rr() -> {S} allocs\n{SETUP}\n    return {V}\nend",
    body="const x: {S} = rr(){USE_X}")
pos("return_in_arm", "return inside a match arm",
    top="union Sh\n    One\n    Two\nend\nfn rr(u: Sh) -> {S} allocs\n{SETUP}\n    match u\n        case Sh.One => return {V}\n        case Sh.Two => return {G}\n    end\nend",
    body="const x: {S} = rr(Sh.Two){USE_X}")
pos("ok_payload", "Ok(...) payload",
    top="fn rr() -> Result<{S}> allocs\n{SETUP}\n    return Ok({V})\nend",
    body="_ = rr()")
pos("error_payload", "Error(...) payload",
    top="fn rr() -> Result<i64> allocs\n{SETUP}\n    return Error(LookupError.NoMatch, {V})\nend",
    body="_ = rr()",
    # (An enum's value there is the kind of the Error.)
    fixed=("string", "sv", {"string", "E2"}))
pos("bind_annot", "annotated binding",
    body="{SETUP}\nconst x: {S} = {V}{USE_X}")
pos("assign_binding", "assignment: binding",
    body="{SETUP}\nmut x: {S} = {G}{USE_X}\nx = {V}{USE_X}")
pos("assign_field", "assignment: field",
    top="struct W\n    f: {S}\nend",
    body="{SETUP}\nmut w: W = W {{ f: {G} }}{READ}\nw.f = {V}{READ}", held="w")
pos("assign_nested_field", "assignment: nested field",
    top="struct W\n    f: {S}\nend\nstruct W2\n    inner: W\nend",
    body="{SETUP}\nmut w2: W2 = W2 {{ inner: W {{ f: {G} }} }}{READ}\nw2.inner.f = {V}{READ}", held="w2")
pos("assign_ptr_field", "assignment: field through a pointer",
    top="struct W\n    f: {S}\nend",
    body="{SETUP}\nconst wp: *W = alloc W {{ f: {G} }}\nwp.f = {V}")
pos("assign_index", "assignment: Vec index",
    body="{SETUP}\nmut cv: Vec<{S}> = Vec.new(ambient, 2)\ncv.push({G})\ncv[0] = {V}")
pos("assign_raw", "assignment: raw(p[0]) through a pointer",
    body="{SETUP}\nmut cell: {S} = {G}\nconst pp: *{S} = &cell\nraw(pp[0]) = {V}")
pos("struct_lit_field", "struct literal field",
    top="struct W\n    f: {S}\nend",
    body="{SETUP}\nconst w: W = W {{ f: {V} }}{READ}", held="w")
pos("generic_struct_lit_field", "generic struct literal field",
    top="generic struct Bx<T>\n    v: T\nend",
    body="{SETUP}\nconst b: Bx<{S}> = Bx<{S}> {{ v: {V} }}{READ}", held="b")
pos("field_default", "struct field default",
    top="struct W\n    k: i64\n    f: {S} = {V}\nend",
    body="const w: W = W {{ k: 1 }}", toplevel=True)
pos("top_const", "top-level const",
    top="const KK: {S} = {V}",
    body="const x: {S} = KK{USE_X}", toplevel=True)
pos("coalesce_default", "`??` default",
    top="fn rs() -> Result<{S}> allocs\n{SETUPG}\n    return Ok({G})\nend",
    body="{SETUP}\nconst x: {S} = rs() ?? {V}{USE_X}")
# The body says more than a call: a closure that only calls a function is
# E_FN_WRAPPED, whatever its result.
pos("closure_result", "closure literal result",
    top="fn apply0(f: fn() -> {S}) -> i64\n    const x: {S} = f(){USE_X}\n    return 1\nend",
    body="const r: i64 = apply0(fn() -> {S}\n{SETUP}\n    mut z: i64 = 0\n    z = z + 1\n    return {V}\nend)")
# A fused chain is one loop that no author wrote: the slots that it fills (#2241). What reaches a closure's
# parameter there has the type of an element, {K}, whatever the form of the value it was made of.
pos("chain_elem", "fused chain: element into a link's closure",
    body="{SETUP}\nmut cv: Vec<{K}> = Vec.new(ambient, 2)\ncv.push({V})\n"
         "const r: i64 = cv.iter().map(fn(p: {S}) -> i64 return 1 end).sum()", typed=True)
pos("chain_made", "fused chain: what a `map` made into the next link's closure",
    body="{SETUP}\nmut cv: Vec<{K}> = Vec.new(ambient, 2)\ncv.push({V})\n"
         "const r: i64 = cv.iter().map(fn(k: {K}) -> {K} return k end).filter(fn(p: {S}) -> bool return true end).count()", typed=True)
pos("chain_carried", "fused chain: what a `fold` carries on into its closure",
    body="{SETUP}\nmut cv: Vec<{K}> = Vec.new(ambient, 2)\ncv.push({V})\n"
         "const x: {K} = vi.iter().fold({V}, fn(p: {S}, i: i64) -> {K} return cv[0] end){USE_K}", typed=True, vi=True)
pos("chain_first", "fused chain: a `fold`'s first value",
    body="{SETUP}\nconst x: {S} = vi.iter().fold({V}, fn(p: {S}, i: i64) -> {S} return p end){USE_X}", vi=True)
pos("chain_head", "fused chain: the Vec of a prefix head",
    body="{SETUP}\nmut cv: Vec<{K}> = Vec.new(ambient, 2)\ncv.push({V})\n"
         "const r: i64 = Vec_iter<{S}>(&cv).count()", typed=True)
pos("chain_pred", "fused chain: what a `filter`'s closure returns",
    body="{SETUP}\nmut cv: Vec<{K}> = Vec.new(ambient, 2)\ncv.push({V})\n"
         "const r: i64 = cv.iter().filter(fn(p: {K}) -> {K} return p end).count()", typed=True, fixed=("bool", "bo", {"bool"}))
pos("channel_send", "channel send (Channel<S>.send)",
    imports='import "std/concurrency.blz"',
    body="{SETUP}\nmut ch: Channel<{S}> = Channel.new(ambient, 4)\n_ = ch.send({ARGS})", call=True)
pos("spawn_arg", "argument: spawned worker",
    top="fn worker(p: {S})\n    mut z: i64 = 0\n    z = z + 1\nend",
    body="{SETUP}\nspawn(ambient) worker({ARGS})", call=True)
pos("gbody_bind", "annotated binding inside a generic fn's body",
    top="generic fn gb<T>(t: T) -> i64 allocs\n{SETUP}\n    const x: {S} = {V}{USE_X}\n    return 1\nend",
    body="const r: i64 = gb<i64>(1)")
pos("gbody_arg", "argument inside a generic fn's body",
    top="fn take(p: {S}) -> i64\n    return 1\nend\ngeneric fn gb<T>(t: T) -> i64 allocs\n{SETUP}\n    return take({ARGS})\nend",
    body="const r: i64 = gb<i64>(1)", call=True)
pos("gbody_T_bind", "binding of type T inside a generic fn, T bound to the slot type",
    top="generic fn gt<T>(t: T) -> i64 allocs\n{SETUP}\n    const x: T = {V}{USE_X}\n    return 1\nend",
    body="{SETUPG}\nconst r: i64 = gt<{S}>({G})")
pos("gbody_T_return", "return of type T from a generic fn, T bound to the slot type",
    top="generic fn gr<T>(t: T) -> T allocs\n{SETUP}\n    return {V}\nend",
    body="{SETUPG}\nconst x: {S} = gr<{S}>({G}){USE_X}")
pos("if_cond", "`if` condition",
    body="{SETUP}\nif {V}\n    println(1)\nend", fixed=("bool", "bo", {"bool"}))
pos("elif_cond", "`elif` condition",
    body="{SETUP}\nif g() == 2\n    println(0)\nelif {V}\n    println(1)\nend", fixed=("bool", "bo", {"bool"}))
pos("require_cond", "`require` clause",
    top="fn rq({PARAMS}) -> i64 allocs\n    require {V}\n    return 1\nend",
    body="{SETUP}\nconst r: i64 = rq({PARGS})", fixed=("bool", "bo", {"bool"}))
pos("ensure_cond", "`ensure` clause",
    top="fn en({PARAMS}) -> i64 allocs\n    ensure {V}\n    return 1\nend",
    body="{SETUP}\nconst r: i64 = en({PARGS})", fixed=("bool", "bo", {"bool"}))
pos("for_bound", "`for` range bound",
    body="{SETUP}\nfor i in 0 .. {V}\n    println(i)\nend", fixed=("i64", "iv", {"i64", "E2"}))
pos("index", "index subscript v[i]",
    body="{SETUP}\nmut cv: Vec<i64> = Vec.new(ambient, 2)\ncv.push(1)\nconst e: i64 = cv.at({V}) ?? 0\nconst e2: i64 = cv[{V}]",
    fixed=("i64", "iv", {"i64", "E2"}), note="index 300 is out of range; a runtime stop on the good row is expected")
pos("stmt_expr", "expression statement (the defer body's twin)",
    body="{SETUP}\n{V}", fixed=("statement", "nothing()", {"void"}), control_local=True)
pos("defer_body", "`defer` body",
    body="{SETUP}\ndefer {V}", fixed=("statement", "nothing()", {"void"}), control_local=True)
pos("fstring_hole", "f-string hole",
    body="{SETUP}\nconst s: string = f\"<{{{V}}}>\"", fixed=("showable", "iv", {"i64", "f64", "string", "E2", "u64"}))
# (`case 1` is the `== 1` that an untyped number stands in: of a u64 and an f64 too.)
pos("match_scrutinee", "match scrutinee against integer patterns",
    body="{SETUP}\nmatch {V}\n    case 1 => println(1)\n    case _ => println(2)\nend",
    fixed=("number", "iv", {"i64", "u64", "f64", "E2"}))
pos("op_arith", "operator: `+` operand",
    body="{SETUP}\nconst x: i64 = g() + {V}", fixed=("number", "iv", {"i64", "E2"}))
pos("op_order", "operator: `<` operand",
    body="{SETUP}\nconst c: bool = g() < {V}", fixed=("number", "iv", {"i64", "f64", "E2"}))
pos("op_eq", "operator: `==` operand",
    body="{SETUP}\nconst c: bool = g() == {V}", fixed=("number", "iv", {"i64", "f64", "E2"}))
pos("op_eq_ptr", "operator: `==` against a *A",
    body="{SETUP}\nconst ap0: *A = alloc A {{ x: 1 }}\nconst c: bool = ap0 == {V}", fixed=("*A", "ap", {"*A", "null"}))
pos("op_neg", "operator: unary `-`",
    body="{SETUP}\nconst x: i64 = -{V}", fixed=("number", "iv", {"i64", "E2"}))
pos("op_logic", "operator: `and` operand",
    body="{SETUP}\nconst c: bool = (g() == 1) and {V}", fixed=("bool", "bo", {"bool"}))
pos("op_not", "operator: `not` operand",
    body="{SETUP}\nconst c: bool = not {V}", fixed=("bool", "bo", {"bool"}))
pos("op_try", "operator: `?` operand",
    top="fn tr() -> Result<i64> allocs\n{SETUP}\n    const x: i64 = {V}?\n    return Ok(x)\nend",
    body="const x: i64 = tr() ?? 0", fixed=("Result", "mk_res()", {"Result<i64>"}))
pos("op_coalesce_lhs", "operator: `??` left operand",
    body="{SETUP}\nconst x: i64 = {V} ?? 0", fixed=("Result", "mk_res()", {"Result<i64>"}))
pos("discard", "discard `_ = e`",
    body="{SETUP}\n_ = {V}", fixed=("Result", "mk_res()", {"Result<i64>", "Result<string>"}))

POS_BY_ID = {p[0]: p for p in P}

# A control refused with one of these codes means the SLOT TYPE cannot exist at
# that position at all: the cell is not expressible, for the reason the code gives.
NA_BY_CODE = {
    "field_default": [("E_FIELD_DEFAULT", "a field default is a literal constant, and this slot type has none")],
    "top_const": [("E_CONST_NOT_COMPTIME", "a top-level const is a compile-time value, and this slot type has none")],
    "channel_send": [("L007", "a Channel of this slot type is not transit-safe, so the channel cannot be declared")],
    "arg_extern": [("E_EXTERN_TYPE", "this slot type does not cross to C, so the @extern cannot be declared")],
    "chain_elem": [("L021", "the lifetime model follows no loop over the addresses of fields, which this slot type's are")],
    "chain_made": [("L021", "the lifetime model follows no loop over the addresses of fields, which this slot type's are")],
    "spawn_arg": [("L018", "a task may outlive the local this slot type points at")],
}


# A closure-typed slot whose control is refused with one of these codes cannot
# hold a closure at that position (a fn type written as a type argument,
# `gt<fn(i64) -> i64>`, is E_FN_TYPE_POS).
CLOSURE_NA = {"E_CLOSURE_STORE": "a closure is only ever an argument",
              "E_FN_TYPE_POS": "a closure is only ever an argument",
              "E_FN_VALUE": "a closure is only ever an argument",
              "E_SPAWN_TYPE": "a closure is only ever an argument"}


def na_reason(pid, did, ctl):
    """(code, why) when the control's refusal says the cell cannot be written, else None.
    The code is one the control was refused with in this run: `--gate` holds it
    against the row's note."""
    codes = ctl.get("codes") or []
    if DEF_BY_ID[did][2].startswith("fn("):
        hit = sorted(set(codes) & set(CLOSURE_NA))
        if hit:
            return hit[0], f"{hit[0]}: {CLOSURE_NA[hit[0]]}"
    for code, why in NA_BY_CODE.get(pid, []):
        if code in codes:
            return code, f"{code}: {why}"
    return None




def fill(tpl, **kw):
    out = tpl
    for k, v in kw.items():
        out = out.replace("{" + k + "}", v)
    return out.replace("{{", "{").replace("}}", "}")


def indent(block, n=4):
    return "\n".join((" " * n + ln) if ln.strip() else ln for ln in block.split("\n"))


REAL_TYPE = {CLO_G: "fn(i64) -> i64", CLO_W: "fn(string) -> i64", 
             "mk_res()": "Result<i64>", "mk_res_s()": "Result<string>", "nothing()": "Result<void>",
             "ambient": "*Arena", 'print("")': "void", "g": "fn", "null": "null", "Vec_iter<i64>(&vi)": "head"}


def real_type(e):
    return SETUP[e][0] if e in SETUP else REAL_TYPE[e]


def slot_outside_site(spec):
    return "{V}" in spec.get("top", "") or "{ARGS}" in spec.get("top", "")


def program(pid, did, bad, fm="local"):
    """The program text of cell (pid, did, form fm): bad=True puts W in the slot,
    False the right-typed G. Returns (text, note) or raises NA(reason)."""
    _, _, spec = POS_BY_ID[pid]
    _, _, S, G, W, K = DEF_BY_ID[did]
    S_real = S
    if "fixed" in spec:
        F, GF, _ = spec["fixed"]
        S, G = F, GF
        S_real = real_type(GF)
    note = ""
    if spec.get("typed"):
        if fm != "local":
            raise NA("the slot takes an element, which has its type and no form")
        if K in NOT_A_VALUE or K == "null" or "fn(" in S + K:
            raise NA("no element has this column's type")
    if fm != "local":
        if did == "arity":
            raise NA("an arity cell has no wrong value to wrap")
        if spec.get("toplevel") and fm not in ("literal", "paren"):
            raise NA("a compile-time slot takes no runtime expression")
        if fm == "closure_param" and slot_outside_site(spec):
            raise NA("the slot sits in a declaration of its own, outside the closure")
    if bad and spec.get("control_local") and fm in ("call", "generic_call", "method") and not K.startswith("Result"):
        raise NA("a call is a statement whatever it returns; only a dropped Result is a defect there")
    Vr, Tv = (W, K) if bad else (G, S_real)
    Gr = G
    if spec.get("toplevel"):
        Gr, Vr = top_form(G), top_form(Vr)
    wrapped = form(fm, Vr, Tv) if fm != "literal" or not spec.get("toplevel") else (
        (Vr, "", "", {}) if re.fullmatch(r'[0-9.]+|"s"|true|null', Vr) else f"{Tv} has no literal")
    if not bad and spec.get("control_local") and fm != "local":
        wrapped, note = (Vr, "", "", {}), "control in local form (the slot takes a command, not a wrapped value)"
    if isinstance(wrapped, str):
        if bad:
            raise NA(wrapped)
        wrapped, note = (Vr, "", "", {}), f"control in local form ({wrapped})"
    V, wsetup, wtop, extra = wrapped
    closure_t = extra.pop("__closure__", None)
    args = V
    body_t = spec.get("body", "")
    if did == "arity":
        args = f"{G}, {G}" if bad else G
        if bad and "arity_body" in spec:
            body_t = spec["arity_body"]
        V = G
    if closure_t:
        # the value arrives as the closure's parameter zqcp; its own setup stays outside
        params, pargs = params_for([V, G], extra)
        setup = "" if spec.get("toplevel") else setup_for(G)
    else:
        params, pargs = params_for([V, G], extra)
        setup = "" if spec.get("toplevel") else "\n".join(x for x in (setup_for(Vr, G), wsetup) if x)
    if spec.get("vi") and SETUP["vi"][1] not in setup:
        setup = SETUP["vi"][1] + ("\n" + setup if setup else "")
    # What an `@extern` states of its C, by the slot's type: nothing is written
    # through a pointer, a held one included; whatever carries an address is not kept; no arena it leads to
    # is freed. A binding that left one out would be refused for that
    # (E_EXTERN_ATTR), not for the cell's defect.
    marks = ["@writes(none)"] if any(k in S for k in ("*", "Vec<", "HashMap<")) else []
    if any(k in S for k in ("*", "string", "Vec<", "HashMap<", "Result<", "fn(")):
        marks.append("@keeps(none)")
    if any(k in S for k in ("Arena", "Vec<", "HashMap<")):
        marks.append("@frees(none)")
    writes = " ".join(marks) + "\n" if marks else ""
    kw = dict(S=S, V=V, G=Gr if spec.get("toplevel") else G, ARGS=args, SETUP=setup, SETUPG=setup_for(G),
              PARAMS=params, PARGS=pargs, WRITES=writes, PCOMMA=", " if params else "",
              USE_X="\n_ = x" if S.startswith("Result") else "",
              K=Tv, USE_K="\n_ = x" if Tv.startswith("Result") else "")
    # What holds a Result is must-use as the Result is: the name that the position gives it is read.
    kw["READ"] = f"\n_ = {spec['held']}" if "held" in spec and S.startswith("Result") else ""
    top = fill(spec.get("top", ""), **kw)
    body = fill(body_t, **kw)
    if closure_t:
        top += f"\nfn zqapply(f: fn({closure_t}) -> i64, x: {closure_t}) -> i64\n    return f(x)\nend"
        body = (setup_for(Vr) + "\n" if setup_for(Vr) else "") + \
            f"const zqres: i64 = zqapply(fn(zqcp: {closure_t}) -> i64\n{indent(body)}\n    return 1\nend, {Vr})"
    eff = " performs unsafe" if spec.get("unsafe") else ""
    parts = []
    if spec.get("imports"):
        parts.append(spec["imports"])
    parts += [PRELUDE, top, wtop,
              f"fn site() -> i64 allocs{eff}\n{indent(body)}\n    return 1\nend",
              f"fn main(){eff}\n    println(site())\nend\n"]
    return "\n".join(x for x in parts if x), note


class NA(Exception):
    pass


def kclass(k):
    if k.startswith("fn("):
        return "closure"
    return {"*A": "pointer", "*B": "pointer", "*Vec<i64>": "pointer", "A": "struct", "B": "struct",
            "Result<i64>": "Result", "Result<string>": "Result"}.get(k, k)


def fixed_status(pid, did):
    """For a grammar-fixed slot: None when the column is a real cell, else why it is n/a."""
    _, _, spec = POS_BY_ID[pid]
    if did == "arity" and not spec.get("call"):
        return "not a call: no argument list to overfill"
    if "fixed" not in spec:
        return None
    F, _, valid = spec["fixed"]
    _, _, S, _, _, K = DEF_BY_ID[did]
    if did == "arity":
        return None
    if K in valid:
        return f"the slot's type is fixed ({F}) and this column's value ({K}) fits it"
    # the column that hosts this kind of value for slot F: the one whose S is F, else the first
    hosts = [d for d in DEFECTS if kclass(d[5]) == kclass(K) and d[0] != "arity" and d[5] not in valid]
    host = next((d for d in hosts if d[2] == F), hosts[0])
    if host[0] != did:
        return f"the slot's type is fixed ({F}); a {kclass(K)} there is already column `{host[0]}`"
    return None


CODE_RE = re.compile(r"\b(E_[A-Z][A-Z0-9_]*|[TVLCRN][0-9]{3}(?:-[A-Z])?|E[0-9]{3})\b")


def limit_mem():
    resource.setrlimit(resource.RLIMIT_AS, (MEM_LIMIT, MEM_LIMIT))


# Every program is judged as `blz run` judges it, whatever the environment the
# grid runs in: no BLITZ_* setting reaches it but the BLITZ_HOME set here.
# (`blz check` exports BLITZ_VERIFY_STRICT=1, under which a vacuous contract —
# a control's `require true` — is an error rather than a warning.)
CHILD_ENV = {k: v for k, v in os.environ.items() if not k.startswith("BLITZ_")}
CHILD_ENV["BLITZ_HOME"] = REPO


def sh(cmd, cwd, timeout):
    try:
        p = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, errors="replace", timeout=timeout, preexec_fn=limit_mem,
                           env=CHILD_ENV)
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired as e:
        return "timeout", (e.stdout or b"").decode(errors="replace") if isinstance(e.stdout, bytes) else (e.stdout or ""), ""


def build_and_run(src_text, d, name, header, flags, cc, strict, tc_only=False):
    """Compile one program end to end; return a dict describing each stage.
    tc_only: stop once the compiler has accepted it (stage `accepted`)."""
    os.makedirs(d, exist_ok=True)
    blz = os.path.join(d, name + ".blz")
    with open(blz, "w") as f:
        f.write(src_text)
    if header:
        with open(os.path.join(d, "wrap.h"), "w") as f:
            f.write(header)
    cfile = os.path.join(d, name + ".c")
    res = {"src": src_text}
    rc, out, err = sh([BLITZC, "run", blz, cfile] + flags["BLZ_CHECKED"], d, 120)
    text = (out + err).replace(d + "/", "")
    res["blitzc_rc"], res["blitzc_out"] = rc, text.strip()[:4000]
    if rc == "timeout" or (isinstance(rc, int) and rc < 0) or (isinstance(rc, int) and rc >= 128):
        res["stage"] = "crash"
        return res
    if rc != 0:
        codes = CODE_RE.findall(text)
        res["codes"] = codes
        res["stage"] = "rejected" if codes else "crash"
        return res
    if tc_only:
        res["stage"] = "accepted"
        return res
    exe = os.path.join(d, name + ".exe")
    libs = re.findall(r"^// blitz-link: ([A-Za-z0-9_.+-]+)$", open(cfile).read(), re.M)
    rc, out, err = sh([cc] + flags["BLZ_CSEM"] + flags["BLZ_CSIZE"] + ["-I", LIB, "-I", d, cfile, "-o", exe, "-O0"] + flags["BLZ_CRETIRE"] + ["-pipe", "-lm"]
                      + ["-l" + x for x in libs] + ["-w"], d, 300)
    res["cc_rc"], res["cc_out"] = rc, (out + err).replace(d + "/", "").strip()[:4000]
    if rc != 0:
        res["stage"] = "c-rejects"
        return res
    rc, out, err = sh([exe], d, 20)
    res["run_rc"], res["run_out"], res["run_err"] = rc, out.strip()[-1500:], err.strip()[-1500:]
    res["stage"] = "runs"
    if strict:
        # the strict build's verdict on the same C (BLZ_CWARN, as `blz rebuild` links)
        rc2, o2, e2 = sh(["gcc"] + flags["BLZ_CSEM"] + ["-I", LIB, "-I", d, "-fsyntax-only"] + flags["BLZ_CRETIRE"]
                         + flags["BLZ_CWARN"] + [cfile], d, 300)
        res["strict_rc"] = rc2
        res["strict_out"] = "\n".join(ln for ln in (o2 + e2).replace(d + "/", "").splitlines() if "error" in ln)[:2000]
    return res


CTL_LOCK = threading.Lock()
CTL_CACHE = {}


def control(src, header, work, flags, cc, keep, tc_only):
    """A control's result, computed once per distinct program text."""
    key = hashlib.sha1((src + (header or "") + str(tc_only)).encode()).hexdigest()[:16]
    with CTL_LOCK:
        ent = CTL_CACHE.get(key)
        owner = ent is None
        if owner:
            ent = CTL_CACHE[key] = {"ev": threading.Event()}
    if owner:
        d = os.path.join(work, "ctl", key)
        ent["res"] = build_and_run(src, d, "control", header, flags, cc, False, tc_only)
        if not keep:
            shutil.rmtree(d, ignore_errors=True)
        ent["ev"].set()
    ent["ev"].wait()
    return ent["res"]


def run_cell(pid, did, fm, work, flags, cc, keep, tc_only):
    _, _, spec = POS_BY_ID[pid]
    row = {"pos": pid, "def": did, "form": fm}
    why = fixed_status(pid, did)
    if why is None:
        try:
            ctl_src, note = program(pid, did, False, fm)
            cell_src, _ = program(pid, did, True, fm)
        except NA as e:
            why = str(e)
    if why is not None:
        row.update(bucket="n/a", why=why, na="static")
        return row
    if note:
        row["note"] = note
    header = spec.get("header")
    ctl = control(ctl_src, header, work, flags, cc, keep, tc_only)
    ctl_ok = ctl["stage"] == "accepted" or (ctl["stage"] == "runs" and (ctl.get("run_rc") == 0 or spec.get("note")))
    row["control"] = {k: ctl.get(k) for k in ("stage", "codes", "blitzc_out", "cc_out", "run_rc", "run_err")}
    reason = None if ctl_ok else na_reason(pid, did, ctl)
    if not ctl_ok and reason is None:
        row.update(bucket="control-fail")
        row["control_src"] = ctl_src
        return row
    # The defect program is compiled for an n/a cell too: what excuses the
    # cell is that it cannot be written, so the wrong value must still be refused.
    d = os.path.join(work, pid, did, fm)
    cell = build_and_run(cell_src, d, "cell", header, flags, cc, True)
    row["cell"] = cell
    if reason:
        row.update(bucket="n/a", why=reason[1], na="control", na_code=reason[0])
    else:
        row["bucket"] = cell["stage"]
    if not keep:
        shutil.rmtree(d, ignore_errors=True)
    return row


def short(row):
    b = row["bucket"]
    if b == "rejected":
        return "R " + row["cell"]["codes"][0]
    if b == "c-rejects":
        return "**C**"
    if b == "runs":
        rc = row["cell"].get("run_rc")
        return "**RUN**" if rc == 0 else f"**RUN-exit{rc}**"
    if b == "crash":
        return "**CRASH**"
    if b == "control-fail":
        return "**CTL?**"
    return "–"


HOLES = ("c-rejects", "runs", "crash", "control-fail")


def compact(rs):
    """One symbol for a (position, defect) pair over every value form: the worst bucket and how many forms hit it."""
    ex = [r for r in rs if r["bucket"] != "n/a"]
    if not ex:
        return "–"
    for sym, test in (("X", lambda r: r["bucket"] == "crash"),
                      ("W", lambda r: r["bucket"] == "runs" and r["cell"].get("run_rc") == 0),
                      ("S", lambda r: r["bucket"] == "runs"),
                      ("C", lambda r: r["bucket"] == "c-rejects"),
                      ("?", lambda r: r["bucket"] == "control-fail")):
        n = sum(1 for r in ex if test(r))
        if n:
            return f"**{sym}{n}**"
    return "."


def report(rows, out_dir):
    by = {(r["pos"], r["def"], r["form"]): r for r in rows}
    pids = [p[0] for p in P if any(r["pos"] == p[0] for r in rows)]
    dids = [d[0] for d in DEFECTS if any(r["def"] == d[0] for r in rows)]
    fms = [f for f in FORMS if any(r["form"] == f for r in rows)]
    counts = {}
    for r in rows:
        counts[r["bucket"]] = counts.get(r["bucket"], 0) + 1
    md = ["# Typechecker position grid", "",
          f"{len(rows)} cells ({len(pids)} positions x {len(dids)} defects x {len(fms)} value forms): "
          + ", ".join(f"{k} {v}" for k, v in sorted(counts.items())), "",
          "Legend: `R <code>` rejected with that code (the first code printed); **C** accepted, the C compiler "
          "refused the C; **RUN** accepted and ran to exit 0; **RUN-exitN** accepted, ran, exited N; "
          "**CRASH** compiler died; `–` not expressible (reasons below); **CTL?** control failed (generator bug).", ""]
    md += ["## Positions x defects, every value form", "",
           "One symbol per pair, the worst outcome over its value forms and how many forms reached it: "
           "`.` every expressible form rejected with a code; **W**n accepted and ran to exit 0 (silently wrong); "
           "**S**n accepted, ran, stopped at run time; **C**n accepted, the C compiler refused the C; **X**n compiler "
           "crash; **?**n the compiler refused the right-typed control; `–` no form expressible.", "",
           "| position | " + " | ".join(dids) + " |", "|---|" + "---|" * len(dids)]
    for pid in pids:
        md.append(f"| {pid} | " + " | ".join(compact([r for r in rows if r["pos"] == pid and r["def"] == d])
                                              for d in dids) + " |")
    md += ["", "## Positions x defects, value written as a named local", "",
           "| position | " + " | ".join(dids) + " |", "|---|" + "---|" * len(dids)]
    for pid in pids:
        md.append(f"| {pid} | " + " | ".join(short(by[(pid, d, "local")]) if (pid, d, "local") in by else ""
                                              for d in dids) + " |")
    if len(fms) > 1:
        md += ["", "## Positions x value forms: non-rejected cells / expressible cells (all defects)", "",
               "| position | " + " | ".join(fms) + " |", "|---|" + "---|" * len(fms)]
        for pid in pids:
            cells = []
            for f in fms:
                rs = [r for r in rows if r["pos"] == pid and r["form"] == f]
                ex = [r for r in rs if r["bucket"] != "n/a"]
                bad = [r for r in ex if r["bucket"] in HOLES]
                cells.append((f"**{len(bad)}**/{len(ex)}" if bad else f"0/{len(ex)}") if ex else "–")
            md.append(f"| {pid} | " + " | ".join(cells) + " |")
        md += ["", "## Defects x value forms: non-rejected cells / expressible cells (all positions)", "",
               "| defect | " + " | ".join(fms) + " |", "|---|" + "---|" * len(fms)]
        for did in dids:
            cells = []
            for f in fms:
                rs = [r for r in rows if r["def"] == did and r["form"] == f]
                ex = [r for r in rs if r["bucket"] != "n/a"]
                bad = [r for r in ex if r["bucket"] in HOLES]
                cells.append((f"**{len(bad)}**/{len(ex)}" if bad else f"0/{len(ex)}") if ex else "–")
            md.append(f"| {did} | " + " | ".join(cells) + " |")
    # A cell counts as rejected with ANY code; whether the code is about its
    # defect is not decided here. Each code with the defects it rejected makes
    # one that is not (a parse error a cell's spelling triggers, #982) visible.
    md += ["", "## Rejected cells by the first code printed", "",
           "| code | cells | defects | e.g. |", "|---|---|---|---|"]
    by_code = {}
    for r in rows:
        if r["bucket"] == "rejected":
            by_code.setdefault(r["cell"]["codes"][0], []).append(r)
    for code, rs in sorted(by_code.items(), key=lambda x: -len(x[1])):
        ds = sorted({r["def"] for r in rs})
        eg = f"{rs[0]['pos']}×{rs[0]['def']}×{rs[0]['form']}"
        md.append(f"| {code} | {len(rs)} | {', '.join(ds) if len(ds) <= 6 else f'{len(ds)} defects'} | {eg} |")
    md += ["", "## Not expressible", ""]
    reasons = {}
    for r in rows:
        if r["bucket"] == "n/a":
            reasons.setdefault(r["why"], []).append(f"{r['pos']}×{r['def']}×{r['form']}")
    for why, cs in sorted(reasons.items(), key=lambda x: -len(x[1])):
        md.append(f"- {len(cs)} cells — {why}" + (f" (e.g. {', '.join(cs[:3])})"))
    md += ["", "## Non-rejected cells", ""]
    for r in rows:
        if r["bucket"] in HOLES:
            c = r.get("cell") or {}
            md.append(f"### `{r['pos']}` × `{r['def']}` × `{r['form']}` — {r['bucket']}")
            md.append("```blitz\n" + (c.get("src") or r.get("control_src", "")) + "```")
            if r["bucket"] == "c-rejects":
                out = c.get("cc_out")
            elif r["bucket"] == "runs":
                out = (f"exit {c.get('run_rc')}\nstdout: {c.get('run_out')}\nstderr: {c.get('run_err')}\n"
                       f"strict C (BLZ_CWARN): {c.get('strict_out') or 'accepted'}")
            elif r["bucket"] == "crash":
                out = f"blitzc exit {c.get('blitzc_rc')}\n{c.get('blitzc_out')}"
            else:
                out = json.dumps(r.get("control"), indent=1)
            md.append("```\n" + (out or "")[:2500] + "\n```\n")
    with open(os.path.join(out_dir, "grid.md"), "w") as f:
        f.write("\n".join(md) + "\n")
    return counts


# --- the gate ---------------------------------------------------------------
# tools/tc_position_grid.known lists every cell whose bucket is not `rejected`
# and that is not n/a by the generator alone (a cell the grammar or the
# generator cannot write, decided without the compiler). Each line:
#   <position> <defect> <form> <bucket> <note>
# <note> is the open issue a hole waits on (#NNN), or, for an n/a its control's
# diagnostic decided, that code. What `--gate` holds a row to is in the module
# docstring (THE GATE); the list moves only with the fix that moves it.
KNOWN = os.path.join(HERE, "tc_position_grid.known")


def static_na(pid, did, fm):
    why = fixed_status(pid, did)
    if why is not None:
        return why
    try:
        program(pid, did, False, fm)
        program(pid, did, True, fm)
    except NA as e:
        return str(e)
    return None


def is_static(r):
    if "na" in r:
        return r["na"] == "static"
    return r["bucket"] == "n/a" and static_na(r["pos"], r["def"], r["form"]) is not None


LISTED_BUCKETS = ("c-rejects", "runs", "crash", "control-fail", "n/a")
ISSUE_RE = re.compile(r"#([1-9][0-9]*)$")


def load_known():
    """{(pos, def, form): (bucket, note, line)} and the errors of the list itself."""
    known, errs = {}, []
    if not os.path.exists(KNOWN):
        return known, errs
    for i, ln in enumerate(open(KNOWN), 1):
        if not ln.strip() or ln.lstrip().startswith("#"):
            continue
        f = ln.split()
        if len(f) != 5:
            errs.append(f"  line {i}: `{ln.strip()}` is not `<position> <defect> <form> <bucket> <note>`")
            continue
        k = (f[0], f[1], f[2])
        if k in known:
            errs.append(f"  line {i}: {' '.join(k)} is listed twice (line {known[k][2]})")
        known[k] = (f[3], f[4], i)
    return known, errs


def check_known(known):
    """What a listed row must be whatever the run: a cell of the generator's
    product that the compiler decides, in a bucket a row can hold, with the
    note that bucket requires (an n/a row: a diagnostic code; any other: the
    open issue the cell waits on)."""
    errs = []
    for k, (bucket, note, i) in known.items():
        where = f"  line {i}: {' '.join(k)}"
        if k[0] not in POS_BY_ID or k[1] not in DEF_BY_ID or k[2] not in FORMS:
            errs.append(f"{where}: names no cell of the grid (unknown position, defect or form)")
            continue
        why = static_na(*k)
        if why is not None:
            errs.append(f"{where}: is n/a by the generator alone ({why}), so it is never listed")
            continue
        if bucket not in LISTED_BUCKETS:
            errs.append(f"{where}: bucket `{bucket}` is not one a row holds ({', '.join(LISTED_BUCKETS)}; "
                        "a rejected cell is not listed)")
        elif bucket == "n/a":
            if not CODE_RE.fullmatch(note):
                errs.append(f"{where}: an n/a row's note is the code its control is refused with, not `{note}`")
        elif not ISSUE_RE.fullmatch(note):
            errs.append(f"{where}: a {bucket} row's note is the issue the cell waits on (`#N`), not `{note}`")
    rows = [(f"  line {i}: {' '.join(k)}", int(ISSUE_RE.fullmatch(note).group(1)), "the cell is still a hole")
            for k, (bucket, note, i) in known.items() if bucket != "n/a" and ISSUE_RE.fullmatch(note)]
    return errs + (l015_soundness.unowned(rows, "the listed holes")[0] if rows else [])


def rows_proved():
    """What is wrong with check_known's question of a row's issue: asked of a listed hole of an open issue and of a closed one."""
    k = next((p[0], d[0], f) for p in P for d in DEFECTS for f in FORMS if static_na(p[0], d[0], f) is None)
    bad = []
    for note, want in (("#1", 0), ("#2", 1)):
        with l015_soundness.stand_in_gh():
            got = check_known({k: ("runs", note, 1)})
        if len(got) != want:
            bad.append(f"  self-test: a listed hole of issue {note}, {'closed' if want else 'open'} by the stand-in for gh, gave {got}")
    return bad


def note_of(row, old):
    if row["bucket"] == "n/a":
        return row.get("na_code") or (CODE_RE.findall(row.get("why") or "") or ["control"])[0]
    if old and old[0] == row["bucket"] and ISSUE_RE.fullmatch(old[1]):
        return old[1]
    return "#TODO"


def write_known(rows):
    old, _ = load_known()
    lines = []
    for r in rows:
        if r["bucket"] == "rejected" or is_static(r):
            continue
        k = (r["pos"], r["def"], r["form"])
        lines.append(f"{r['pos']} {r['def']} {r['form']} {r['bucket']} {note_of(r, old.get(k))}")
    head = open(KNOWN).read().split("\n# ---\n")[0] if os.path.exists(KNOWN) else "# tools/tc_position_grid.known"
    with open(KNOWN, "w") as f:
        f.write(head + "\n# ---\n" + "\n".join(lines) + "\n")
    todo = sum(1 for x in lines if x.endswith("#TODO"))
    print(f"wrote {KNOWN}: {len(lines)} cells" + (f", {todo} without an issue (#TODO)" if todo else ""))
    return todo


def gate(rows):
    known, bad = load_known()
    bad += rows_proved() + check_known(known)
    for r in rows:
        if is_static(r):
            continue
        k = (r["pos"], r["def"], r["form"])
        want, note, _ = known.get(k, ("rejected", "", 0))
        if r["bucket"] != want:
            what = "newly escapes" if want == "rejected" else ("closed — take it off the list" if r["bucket"] == "rejected" else "moved")
            bad.append(f"  {' '.join(k)}: listed {want}, now {r['bucket']} ({what})")
            continue
        if r["bucket"] == "n/a":
            code = r.get("na_code")
            if code != note:
                bad.append(f"  {' '.join(k)}: listed n/a {note}, but its control was refused with {code}")
            cell = r.get("cell") or {}
            if cell.get("stage") != "rejected":
                bad.append(f"  {' '.join(k)}: n/a, and its defect program is {cell.get('stage', 'not compiled')}, "
                           "not rejected with a code")
    if bad:
        print(f"tc position grid: {len(bad)} disagreement(s) with tools/tc_position_grid.known:")
        print("\n".join(bad[:200]))
        print("A cell that newly escapes is a defect: fix it, or file it and list it with its issue. "
              "A listed cell that closed comes off the list in the same commit (`--write-known`).")
        return 3
    print(f"tc position grid: {len(rows)} cells, every one in its listed bucket")
    return 0


def main():
    global BLITZC
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(REPO, "build", "tc_grid"))
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--only", help="positions, comma-separated")
    ap.add_argument("--defects", help="defects, comma-separated")
    ap.add_argument("--forms", help="value forms, comma-separated (default: all)")
    ap.add_argument("--keep", action="store_true", help="keep every generated program")
    ap.add_argument("--report-only", action="store_true", help="rewrite grid.md from DIR/results.jsonl")
    ap.add_argument("--compiler", default=BLITZC, help="the blitzc binary to judge (default build/blitzc)")
    ap.add_argument("--gate", action="store_true", help="fail on a cell outside its tools/tc_position_grid.known bucket")
    ap.add_argument("--fast", action="store_true",
                    help="every cell, each control typechecked only (not linked or run)")
    ap.add_argument("--write-known", action="store_true", help="rewrite tools/tc_position_grid.known from this run")
    a = ap.parse_args()
    a.out = os.path.abspath(a.out)  # each cell runs in its own directory
    BLITZC = os.path.abspath(a.compiler)
    if a.report_only:
        rows = [json.loads(x) for x in open(os.path.join(a.out, "results.jsonl"))]
        counts = report(rows, a.out)
        print(f"{len(rows)} cells: " + ", ".join(f"{k} {v}" for k, v in sorted(counts.items())))
        if a.write_known:
            sys.exit(1 if write_known(rows) else 0)
        if a.gate:
            sys.exit(gate(rows))
        return
    if not os.path.exists(BLITZC):
        sys.exit(f"{BLITZC} missing: run `blz rebuild` first")
    flags, cc = cflags(), edit_cc()
    os.makedirs(a.out, exist_ok=True)
    work = os.path.join(a.out, "work")
    pids = a.only.split(",") if a.only else [p[0] for p in P]
    dids = a.defects.split(",") if a.defects else [d[0] for d in DEFECTS]
    fms = a.forms.split(",") if a.forms else FORMS
    for x, known, what in ((pids, POS_BY_ID, "position"), (dids, DEF_BY_ID, "defect"), (fms, FORMS, "form")):
        for y in x:
            if y not in known:
                sys.exit(f"unknown {what} {y}")
    cells = [(p, d, f) for p in pids for d in dids for f in fms]
    rows = []
    with concurrent.futures.ThreadPoolExecutor(a.jobs) as ex:
        futs = [ex.submit(run_cell, p, d, f, work, flags, cc, a.keep, a.fast) for p, d, f in cells]
        for fut in concurrent.futures.as_completed(futs):
            rows.append(fut.result())
    order = {c: i for i, c in enumerate(cells)}
    rows.sort(key=lambda r: order[(r["pos"], r["def"], r["form"])])
    with open(os.path.join(a.out, "results.jsonl"), "w") as f:
        for r in rows:
            f.write(json.dumps(r) + "\n")
    counts = report(rows, a.out)
    print(f"{len(rows)} cells: " + ", ".join(f"{k} {v}" for k, v in sorted(counts.items())))
    print(f"wrote {a.out}/grid.md")
    if not a.keep:
        shutil.rmtree(work, ignore_errors=True)
    if a.write_known:
        if a.fast or a.only or a.defects or a.forms:
            sys.exit("--write-known needs the full grid")
        sys.exit(1 if write_known(rows) else 0)
    if a.gate:
        sys.exit(gate(rows))


if __name__ == "__main__":
    main()
