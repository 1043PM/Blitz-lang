#!/usr/bin/env bash
#
# Does the typechecker actually LOOK at every position a program can put an
# expression in — and does it apply the SAME checks there as everywhere else?
#
# WHY THIS EXISTS. The walk is written by hand, one node kind at a time, and a
# position nobody wired in gets ZERO checking while looking exactly like a
# position that passes. Green means "the check passed" and "the check never ran"
# indistinguishably. Five such holes were found in one window — a match guard,
# an f-string interpolation, a closure argument reached through a receiver, an
# `ensure` clause and a struct `invariant` — each by accident, one at a time.
#
# WHY IT IS A MATRIX. A per-code test proves a diagnostic EXISTS; `blz check`
# already enforces one per code. It does not prove the diagnostic is REACHABLE:
# `E_TARG_CTX` had tests and was silent in guards, in `ensure`, and in
# `invariant`. Coverage is therefore DEFECTS x POSITIONS, not a list of either,
# and it is generated from the two lists rather than written out — so adding a
# position costs one template and immediately tests every defect there.
#
# WHY BEHAVIOURAL, NOT STRUCTURAL. A structural gate ("every skipped node kind
# must declare a reason") would have PASSED the `ensure` hole: its reason would
# have read "handled by FunctionDef", which was false, and nothing can check
# that a reason is true — the limitation CLAUDE.md already states about
# `Fix-shape: rule`. Asking the compiler to demonstrate the check rather than
# describe it is the only version that holds.
#
# WHAT IT DOES NOT PROMISE, so nobody reads more into a green run. The POSITION
# axis is now answerable to the parser: the completeness check below reads
# `enum NodeType` out of src/parser.blz and fails on a variant that is neither
# covered by a template nor listed as holding no expression — so a new node kind
# can no longer arrive with the grid silently one position short. That is the
# half this file used to concede outright, and closing it immediately found
# eight unclassified kinds, `VariableDecl` among them.
#
# What is still on the author: a new DEFECT kind does not add its own row, and
# the classification the completeness check demands is not VERIFIED — putting a
# node kind in EXPRLESS is a claim, and nothing decides whether it is true, for
# the same reason nothing can decide whether a `Fix-shape: rule` generalizes.
# Structure is checkable; a claim about behaviour is not. This catches
# regressions across the grid it knows and makes an omission in the axis loud;
# it is not a proof of totality.
#
# THREE GRIDS, THREE VERDICTS PER CELL (R68). The expression grid is
# joined by a STATEMENT grid (every body the language has x the defects only a
# statement can carry — a discarded Result, a leaked arena, a dropped value) and
# a TYPE grid (every position a type name is written x the ways a written type is
# wrong). And a cell is no longer judged on accept-vs-reject alone: a rejection
# must carry the DEFECT's own code (a program rejected for some other reason is
# a check that never ran, scored as one that passed), and every accepted
# program — each control, each value a slot legitimately takes — must compile
# through GCC. Run against the compiler this widening started from, the
# original 377-cell grid was green while this one names 229 disagreeing cells —
# a lone `case _` arm, machine contracts naming a later const, `with arena`
# sizes, `assert` operands, closures in 48 positions, the lifetime passes in
# `test` and `generic fn` bodies, private names reached from another directory
# in 150 cells — every one of them a real defect, now fixed.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 1
BLITZC="${BLITZC:-$REPO/build/blitzc}"
[ -x "$BLITZC" ] || BLITZC="$REPO/build/blitzc.exe"
[ -x "$BLITZC" ] || { echo "✗ no compiler at build/blitzc" >&2; exit 2; }

# The grid's verdicts are `check`'s verdicts, so the lint fixes the mode they are
# judged in instead of inheriting it from its caller: under `check`
# (BLITZ_VERIFY_STRICT=1, blitz.sh) a clause nothing can violate is an error,
# under a plain `blz run` only a warning (E_CONTRACT_VACUOUS, #270). Inherited,
# the three bool-truth cells of require/ensure/invariant passed inside the gate
# and failed when `blz lint-stdlib` was run by hand.
export BLITZ_VERIFY_STRICT=1

# shellcheck source=cflags.sh
. "$REPO/tools/cflags.sh"
# shellcheck source=blz_emit.sh
. "$REPO/tools/blz_emit.sh"   # every cell reuses c.c / p.c, so each compile must replace it
CTL_CWARN="-Werror=return-type -Werror=implicit-function-declaration -Werror=implicit-int \
-Werror=incompatible-pointer-types -Werror=int-conversion -Werror=pointer-sign"

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0; missed=""

# ── DEFECTS ─────────────────────────────────────────────────────────────────
# `<name>:<kind>:<code>:<expression>`. The CODE is the diagnostic a rejection
# must carry to count (a regex; `TYPE` = any type-mismatch code — see the runner).
# The KIND decides what verdict each cell expects:
#
#   always    — wrong wherever it appears (an undeclared name, a miscounted
#               call). Every cell expects REJECT. This was the whole grid.
#
#   targ       — a generic call with no explicit type argument. Wrong only where
#               nothing supplies one. CLAUDE.md names two sources and the first
#               is the declared type of the SLOT the call flows into, so
#               `const x: i64 = abs(KNOWN)` and `return abs(KNOWN)` from a
#               `-> i64` function are canonical Blitz and `println(abs(KNOWN))`
#               is E_TARG_CTX (supplies_targ, below). This kind exists because
#               the grid used to call it `always` and was simply wrong — nothing
#               had exposed it, because no position offered an annotation until
#               `variable-decl` was added.
#
#   ambient   — an expression naming `ambient`. Legal exactly where the
#               template puts an ambient arena in scope (read off the template).
#
# The `private-*` defects name declarations PRIVATE to test/modules/privnames
# (imported by the prelude) — a module every position here is outside of, so
# each is E_PRIVATE everywhere, through each spelling that reaches it.
#
#   <type>    — a WELL-FORMED value of that type. Whether it is wrong depends
#               on the SLOT, so the verdict is derived below from the slot type
#               the position declares, not written down per cell. `2.7` is a
#               defect in `for i in 0 .. 2.7` and ordinary code in `f"{2.7}"`.
#
# The second kind was added after the `always` model was found to be the reason
# a whole family of checks had never been asked for: a type mismatch is the most
# common defect this compiler ships, and no defect here could express one,
# because "one wrong i64 expression drops into any slot" cannot. The first run
# with a `f64` defect found three positions applying no type check at all — a
# for-range bound, an index, and a range-pattern endpoint (T055 / f5b26a2).
#
# `KNOWN` is a global const: in scope at every position, including a struct
# invariant where no local exists, and an IDENTIFIER argument — which is not a
# type-argument deduction source, so `abs(KNOWN)` must be E_TARG_CTX rather than
# silently linking against libc's int abs(int).
DEFECTS="undeclared:always:undeclared identifier:nope
unknown-fn:always:E_UNKNOWN_FN:nosuchfn(1)
arity:always:E_ARITY:two(1)
arg-type:always:E_ARG_TYPE:two(\"x\", 1)
targ-ctx:targ:E_TARG_CTX:abs(KNOWN)
narrowing:f64:TYPE:2.7
int-narrowing:u64:TYPE:wide()
text:string:TYPE:\"s\"
truth:bool:TYPE:true
unknown-type:always:E_UNKNOWN_TYPE:Nope { a: 1 }
mangled-name:always:E_MANGLED_NAME:Ok_i64(1)
fn-value:always:E_FN_VALUE:two
call-nonfn:always:E_CALL_NONFN:KNOWN(1)
aggregate-operand:always:T044:P { a: 1 } + 1
result-operand:always:T044:mayfail(1) + 0
mixed-sign:always:E_MIXED_SIGN:wide() + KNOWN
ovf-noop:always:E_OVF_NOOP:wrapping(KNOWN)
ovf-float:always:E_OVF_FLOAT:wrapping(2.5 * 2.0)
ovf-arity:always:E_OVF_ARITY:wrapping(KNOWN, 1)
closure:always:E_CLOSURE_STORE:fn(x: i64) -> i64 return x end
ambient:ambient:L013:\"a\".concat(ambient, \"b\").length
private-fn:always:E_PRIVATE:hidden_fn(1)
private-const:always:E_PRIVATE:LIMIT
private-method:always:E_PRIVATE:make_pt().secret()
private-generic:always:E_PRIVATE:gsecret<i64>(1)
not-imported:always:E_NOT_IMPORTED:hidden_one()
unknown-method:always:E_UFCS_RECV:KNOWN.nosuchmethod()
flat-variant:always:E_MEMBER_SPELLING:GridU_A(1)
flat-bare-variant:always:E_MEMBER_SPELLING:GridU_B_()
flat-tag:always:E_MEMBER_SPELLING:GridU_A
flat-state:always:E_MEMBER_SPELLING:GridM_On
flat-enum:always:E_MEMBER_SPELLING:GridE_X
unknown-member:always:E_UNKNOWN_MEMBER:GridE.Nope
union-literal:always:E_UNION_LITERAL:GridU { tag: GridU.B }
variant-value:i64:TYPE:GridU.B.tag
variant-tag:bool:TYPE:(mk_u().tag == GridU.A)
state-member:i64:TYPE:GridM.On
raw-subscript:always:E_RAW_SUBSCRIPT:mkp()[0]
data-subscript:always:E_RAW_SUBSCRIPT:mkvp().data[0]
arena-field-unknown:always:T049:mkap().nonexistent_field
arena-field-internal:always:E_OPAQUE_FIELD:mkap().total_capacity
string-field-unknown:always:T049:\"s\".nope
raw-noop:always:E_RAW_NOOP:raw(KNOWN)
raw-arity:always:E_RAW_ARITY:raw(mkp()[0], 1)
index-type:always:E_INDEX_TYPE:KNOWN[0]
vec-element:i64:TYPE:mkvp()[0]
raw-element:i64:TYPE:raw(mkp()[0])
generic-value:GridG:TYPE:mkg()"

# `generic-value` is a VALUE of a generic struct instantiation (`GridG<i64>`,
# the shape of every `Vec<T>` and `HashMap<K, V>`), so it is wrong in every
# typed slot and right only in `any`. It exists because the assignability gate
# treated a generic struct as an UNKNOWN type — TypeChecker_decl_kind does not
# look inside a GenericDef — and so admitted `return v` from `-> i64` and a
# `Vec` value where `*Vec<i64>` is declared, both reaching GCC; no scalar row
# could show it. Its first run also found f"{v}" reaching GCC, now
# E_FSTRING_AGGREGATE.
#
# The bounds defects (R64): a raw pointer subscript outside `raw(...)`
# — through a pointer and through a container's `data` buffer — a form with
# nothing to govern or with other than one argument, a subscript of a value
# with no elements, and the foreign `charAt`. `vec-element` and `raw-element`
# are the CANONICAL accesses — an element of a Vec reached through a pointer,
# and a raw subscript inside the form — so each is a well-formed i64:
# accepted, and compiled through GCC, in every slot that takes one.
#
# The `flat-*` defects spell a type's member the flat way — its C
# name (`GridU_A(1)`, `GridU_B_()`, a tag `GridU_A`, a state `GridM_On`, an enum
# member `GridE_X`) — which is E_MEMBER_SPELLING wherever it is written
# (R65). `variant-value`, `variant-tag` and `state-member` are the
# CANONICAL spellings used as values — a no-payload variant, a tag comparison, a
# machine state — so each is a well-formed value of its type: accepted, and
# compiled through GCC, in every slot that takes one. The rewrite from
# `Type.Member` to the flat C shape happens in the typechecker's walk, so a
# position the walk never reaches would leave `GridU.B` unresolved; these rows
# are what shows no such position exists.
#
# `unknown-method` calls a method no file of the program declares on a
# receiver whose type resolves (`nosuchmethod_i64`). It is the typechecker's to
# report in every position, a generic body included: codegen checks the same
# thing only for a body it emits, so a template nothing instantiates compiled
# in silence while the typechecker skipped every generic body.
#
# `not-imported` names a function (and, in the type grid, a struct) declared in
# a file the PROGRAM contains but this file does not import: grid_aux.blz
# imports grid_hidden.blz, this file imports only grid_aux.blz. A file sees the
# prelude and its own imports (R66), so the name is wrong at every
# position, a type position included.
cat > "$WORK/grid_hidden.blz" <<'EOF'
pub fn hidden_one() -> i64
    return 1
end

pub struct HiddenT
    v: i64
end
EOF
cat > "$WORK/grid_aux.blz" <<'EOF'
import "grid_hidden.blz"

pub fn aux_one() -> i64
    return hidden_one()
end
EOF

# std/error, std/io, std/string, std/vec and std/hashmap are the prelude (std/test too, in a
# cell with a `test` block), so importing any of them is E_PRELUDE_IMPORT. The
# rest are imported because a defect or a position names them: std/math for the
# `targ-ctx` defect's `abs`, std/concurrency for the `channel-arg` type position,
# privnames for the `private-*` defects, grid_aux for `not-imported`. Every
# import has to be used (E_UNUSED_IMPORT), so `uses_imports` names one thing
# from each, whatever the cell holds.
PRELUDE='import "std/math.blz"
import "std/concurrency.blz"
import "test/modules/privnames/lib.blz"
import "grid_aux.blz"

const KNOWN: i64 = 7

fn uses_imports(c: *Channel<i64>) -> i64
    return abs<i64>(-1) + aux_one() + make_pt().x + c.handle
end

struct P
    a: i64
end

fn two(a: i64, b: i64) -> i64
    return a + b
end

fn wide() -> u64
    return 7
end

fn mayfail(n: i64) -> Result<i64>
    if n < 0 return Error(NumberError.OutOfRange, "neg") end
    return Ok(n)
end

fn worker(n: i64) performs sync
    println(n)
end

union GridU
    A(i64)
    B
end

machine GridM
    state On
    state Off terminal
    on stop: On -> Off
end

struct GridH2
    m: GridM
    n: i64
end

enum GridE
    X
    Y
end

fn mk_u() -> GridU
    return GridU.A(1)
end

fn mkp() -> *i64
    return null
end

fn mkvp() -> *Vec<i64>
    return null
end

fn mkap() -> *Arena
    return null
end

fn mk_pv() -> P
    return P { a: 1 }
end

struct GridH
    fd: i64
end

@release(h)
fn GridH_close(h: GridH)
    println(h.fd)
end

fn mk_h() -> GridH
    return GridH { fd: 1 }
end

generic struct GridG<T>
    v: T
end

fn mkg() -> GridG<i64>
    return GridG<i64> { v: 1 }
end
'

# The CORRECT value each slot type accepts, for the control row below. Derived
# from the slot rather than fixed at one expression, because a single control
# cannot be right for every slot: `KNOWN ?? 1` is not a valid coalesce LHS, and
# it passed only because a global const'"'"'s type does not resolve — a control that
# is green for the wrong reason is the failure mode this row exists to prevent.
ctl_expr() {  # $1 = grid, $2 = slot
    case "$1" in
        stmt) printf 'println(1)'; return ;;
        type) printf 'i64'; return ;;
        pat)  printf 'GridU.B'; return ;;
    esac
    case "$2" in
        fallible) printf 'mayfail(1)' ;;
        P)        printf 'P { a: 1 }' ;;
        bool|claim) printf 'KNOWN > 0' ;;
        *)        printf 'KNOWN' ;;
    esac
}

# ── POSITIONS ───────────────────────────────────────────────────────────────
# An `any` hole must have NO typed neighbour: since integer operands of one
# operator must agree in signedness (R63 D4), a hole written as `n > __E__`
# next to an i64 `n` is an i64-operand slot, not an `any` one, and a u64 defect
# there is rightly rejected. The contract positions put the hole against a
# literal (which adapts to it) for that reason.
# `pos <name> <slot-type> '<template containing __E__ exactly once>'`.
#
# THE SLOT TYPE is what the LANGUAGE requires of the expression in that hole:
#   i64       the grammar or a declaration fixes it (`v[__E__]`, `y = __E__`)
#   fallible  it must be able to be MISSING — a Result or a pointer (`__E__ ?? 1`)
#   num       any NUMBER — a hole compared against a literal (`__E__ > 0`),
#             or formatted by `:.Nf`
#   int       any INTEGER — formatted by an integer spec (`{__E__:#x}`,
#             `{__E__:04}`); a float there is E_FSTRING_SPEC, not truncated
#   bool      the grammar fixes a bool (`if __E__`)
#   claim     a bool the program ASSERTS (`require __E__`, `ensure __E__`,
#             `invariant __E__`): it takes what bool takes, but a bool
#             constant there holds whatever the program does and is
#             E_CONTRACT_VACUOUS (R70 R7.3), not a check
#   print     a value rendered as TEXT — `println(__E__)`, `f"{__E__}"`: any
#             scalar or string, never an aggregate (E_PRINT_ARG,
#             E_FSTRING_AGGREGATE). These were `any` until a generic-struct
#             value row showed the slot was never that wide. A pad spec
#             (`{__E__:>4}`) is the same slot: it pads the value's own text.
#             FormatSpec was once classified EXPRLESS here, which is how a
#             field with a spec went unchecked for every defect at once.
#   any       the slot accepts any well-formed value (`match __E__`)
#
# It is declared ONCE per position and every typed defect's verdict is derived
# from it, so adding a defect costs one line and never a per-cell exception
# list — the shape Golden Rule #8 bans. Get a slot type wrong and the control
# row or the grid says so immediately: `any` on a typed slot reports a missing
# check that exists, and a type on an `any` slot fails the control.
pos() { printf '%s' "$4" > "$WORK/expr_pos_$1"; printf '%s' "$2" > "$WORK/expr_slot_$1"; printf '%s' "$3" > "$WORK/covers_$1"; POSITIONS="$POSITIONS $1"; }
POSITIONS=""

pos binop-operand i64 BinaryOp 'fn main()
    const x: i64 = 1 + __E__
    println(x)
end'
pos call-argument i64 FunctionCall 'fn main()
    println(two(1, __E__))
end'
pos assignment-rhs i64 Assignment 'fn main()
    mut y: i64 = 0
    y = __E__
    println(y)
end'
pos return-expr i64 ReturnStmt 'fn f() -> i64
    return __E__
end
fn main()
    println(f())
end'
pos if-condition num IfStmt 'fn main()
    if __E__ > 0
        println(1)
    end
end'
pos for-range i64 ForStmt 'fn main()
    for i in 0 .. __E__
        println(i)
    end
end'
pos struct-literal i64 FieldInit 'fn main()
    const p: P = P { a: __E__ }
    println(p.a)
end'
pos index-expr i64 BinaryOp 'fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    mut v: Vec<i64> = Vec.new(&a, 2)
    v.push(1)
    println(v[__E__])
end'
pos coalesce-lhs fallible BinaryOp 'fn main()
    println(__E__ ?? 1)
end'
pos fstring-interp print InterpolatedString 'fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(f"{__E__}")
end'
pos fstring-pad print FormatSpec 'fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(f"[{__E__:>4}]")
end'
pos fstring-radix int FormatSpec 'fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(f"[{__E__:#x}]")
end'
pos fstring-zeropad int FormatSpec 'fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(f"[{__E__:04}]")
end'
pos fstring-precision num FormatSpec 'fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(f"[{__E__:.2f}]")
end'
pos defer-expr i64 DeferStmt 'fn one(a: i64) -> i64
    return a
end
fn main()
    defer one(__E__)
    println(1)
end'
pos with-arena-body print WithArenaStmt 'fn main()
    with arena(1024) as a
        println(__E__)
    end
end'
pos match-scrutinee any MatchStmt 'fn main()
    match __E__
        case _ => println(1)
    end
end'
pos match-arm-body print Block 'fn main()
    match 1
        case 1 => println(__E__)
        case _ => println(0)
    end
end'
pos match-guard num MatchStmt 'fn main()
    const n: i64 = 1
    match n
        case _ if __E__ > 0 => println(1)
        case _              => println(0)
    end
end'
pos require-clause num RequireClause 'fn f(n: i64) -> Result<i64>
    require __E__ > 0
    return Ok(n)
end
fn main()
    const r = f(1)
    if r.ok println(r.value) end
end'
pos ensure-clause num EnsureClause 'fn f(n: i64) -> Result<i64>
    ensure __E__ > 0
    return Ok(n)
end
fn main()
    const r = f(1)
    if r.ok println(r.value) end
end'
pos struct-invariant num InvariantDecl 'struct Acct
    balance: i64
    invariant __E__ >= 0
end
fn main()
    mut a: Acct = Acct { balance: 1 }
    println(a.balance)
end'
pos closure-body i64 FunctionLiteral 'fn apply(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end
fn main()
    println(apply(1, fn(n: i64) -> i64
        return n + __E__
    end))
end'

# The eight below were added by the completeness check the moment it was
# written: every one is a node kind the parser builds, none had a template, and
# `VariableDecl` — an annotated declaration's initializer, the position an
# author writes most — was among them.
pos variable-decl i64 VariableDecl 'fn main()
    const x: i64 = __E__
    println(x)
end'
pos unary-operand i64 UnaryOp 'fn main()
    const x: i64 = 0 - __E__
    println(x)
end'
pos method-argument i64 MethodCall 'fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    mut v: Vec<i64> = Vec.new(&a, 2)
    v.push(__E__)
    println(v.length)
end'
pos pipeline-source i64 Pipeline 'fn main()
    println(__E__ |> two(1))
end'
pos old-expr num OldExpr 'fn bump(p: *P, d: i64) -> Result<i64>
    ensure old(__E__) >= 0
    p.a = p.a + d
    return Ok(p.a)
end
fn main()
    mut s: P = P { a: 1 }
    const r = bump(&s, 0)
    if r.ok println(r.value) end
end'
pos spawn-argument i64 SpawnExpr 'fn main() performs sync
    mut a = Arena.new(1024)
    defer a.destroy()
    spawn(a) worker(__E__)
    println(1)
end'
pos spread-source P SpreadField 'fn main()
    const p: P = P { ...__E__ }
    println(p.a)
end'
pos overflow-form i64 OverflowForm 'fn main()
    const n: i64 = 1
    const x: i64 = wrapping(n + __E__)
    println(x)
end'
pos generic-body i64 GenericDef 'generic fn gbody<T>(t: T) -> i64
    return __E__
end
fn main()
    println(gbody<i64>(0))
end'
pos alloc-field i64 AllocExpr 'fn main()
    with arena(1024) as ar
        mut q: *P = alloc P { a: __E__ }
        println(q.a)
    end
end'

# Positions added by the widening that measured holes in them (R68).
# The BOOL slots are the grammar's own: `if`, `elif`, a guard, a contract, an
# invariant, `and`/`not`, `assert`. They were only ever reached above through a
# `__E__ > 0` comparison, which is a NUMERIC slot — so no defect had ever been
# dropped into a bool slot directly, and a value there that was not a bool had
# no cell to fail in.
pos if-bool bool IfStmt 'fn main()
    if __E__
        println(1)
    end
end'
pos elif-bool bool IfStmt 'fn main()
    if KNOWN > 100
        println(0)
    elif __E__
        println(1)
    end
end'
pos guard-bool bool MatchStmt 'fn main()
    match KNOWN
        case _ if __E__ => println(1)
        case _          => println(0)
    end
end'
pos require-bool claim RequireClause 'fn f(n: i64) -> Result<i64>
    require __E__
    return Ok(n)
end
fn main()
    const r = f(1)
    if r.ok println(r.value) end
end'
pos ensure-bool claim EnsureClause 'fn f(n: i64) -> Result<i64>
    ensure __E__
    return Ok(n)
end
fn main()
    const r = f(1)
    if r.ok println(r.value) end
end'
pos invariant-bool claim InvariantDecl 'struct Acct
    balance: i64
    invariant __E__
end
fn main()
    mut a: Acct = Acct { balance: 1 }
    println(a.balance)
end'
pos transition-require num TransitionDef 'machine Gate
    state Shut
    state Off terminal
    on close(n: i64): Shut -> Off
        require __E__ > 0
    end
end
fn main()
    mut g = Gate { state: Gate.Shut }
    const r = g.close(9)
    println(r.ok)
end'
pos and-operand bool BinaryOp 'fn main()
    if KNOWN > 0 and __E__
        println(1)
    end
end'
pos not-operand bool UnaryOp 'fn main()
    if not (__E__)
        println(1)
    end
end'
pos assert-condition bool FunctionCall 'test "t"
    assert(__E__)?
end'
pos assert-operand num FunctionCall 'test "t"
    assertEq(__E__, 7)?
end'
pos for-start i64 ForStmt 'fn main()
    for i in __E__ .. 10
        println(i)
    end
end'
pos with-size i64 WithArenaStmt 'fn main()
    with arena(__E__) as a
        println(1)
    end
end'
pos try-operand i64 FunctionCall 'fn f() -> Result<i64>
    const x: i64 = mayfail(__E__)?
    return Ok(x)
end
fn main()
    println(f() ?? 0)
end'
pos coalesce-default i64 BinaryOp 'fn main()
    const x: i64 = mayfail(1) ?? __E__
    println(x)
end'
pos ok-payload i64 FunctionCall 'fn f() -> Result<i64>
    return Ok(__E__)
end
fn main()
    println(f() ?? 0)
end'
pos cases-row i64 TestDef 'struct Row
    v: i64
end
test "t" cases [
    Row { v: __E__ },
]
    assertTrue(case.v > 0)?
end'
pos test-body i64 TestDef 'test "t"
    const x: i64 = 1 + __E__
    assertTrue(x > 0)?
end'
pos spawn-literal-body print SpawnExpr 'fn go(arena: *Arena, n: i64) performs sync
    spawn(arena) fn()
        println(__E__)
    end
end
fn main() performs sync
    mut a = Arena.new(1024)
    defer a.destroy()
    go(&a, 1)
end'
pos allocs-return i64 FunctionDef 'fn f() -> i64 allocs
    return __E__
end
fn main()
    with arena(64) as a
        println(f())
    end
end'
pos generic-uninstantiated i64 GenericDef 'generic fn gun<T>(t: T) -> i64
    return __E__
end
fn main()
    println(1)
end'

# ── COMPLETENESS: the position axis is answerable to the PARSER ─────────────
#
# The list above used to be free-standing, and the file said so in its own
# caveat: "a NEW syntactic position does not add its own template. Someone
# writes them." That is the gap this closes. The set of node kinds the parser
# can build is enumerable — it is the `enum NodeType` in src/parser.blz — so a
# variant added there must now be either COVERED by a position above or listed
# as carrying no expression, and a variant that is neither fails the gate.
#
# WHAT THIS DOES AND DOES NOT PROVE, because the distinction is the whole point
# of the caveat two paragraphs up. It proves the axis was CLASSIFIED: nobody can
# add `NodeType.Something` and leave the grid silently one position short. It
# does NOT prove the classification is TRUE — an author can put a node kind in
# EXPRLESS that does hold an expression, and no mechanism here notices, exactly
# as no mechanism can decide whether a `Fix-shape: rule` generalizes. Structure
# is checkable; a claim about behaviour is not. The behavioural half is the grid
# below, and it is the half that finds holes.
#
# EXPRLESS — a node kind with no expression slot of its own. Each is a
# declaration header, a type node, or a marker: whatever expressions live under
# it are reached through one of the positions above (a FunctionDef's body is
# Blocks and statements; a UnionVariant's payload is a type, not a value).
# Unread stands for a body the parser left: the typechecker reads the body in its
# place, or drops the function, so no pass is asked about the node itself.
EXPRLESS="Program FunctionDef StructDef ResourceDef EnumDef UnionDef UnionVariant
MachineDef Import ProtocolDef ProtocolFuncDecl ImplementDef LifetimeDef
TransitionDef FileBoundary AllowDecl CapConstraint TraceDecl
ChannelType ComposeDef ComposeGuard TestDef LoopStmt
NumberLiteral StringLiteral Identifier Unread"

COVERED=" "
for p in $POSITIONS; do COVERED="$COVERED$(cat "$WORK/covers_$p") "; done
unclassified=""
while read -r nt; do
    [ -n "$nt" ] || continue
    case "$COVERED" in *" $nt "*) continue ;; esac
    case " $(echo $EXPRLESS) " in *" $nt "*) continue ;; esac
    unclassified="$unclassified
   NodeType.$nt"
done < <(awk '/^enum NodeType/{f=1;next} f&&/^end/{exit} f{sub(/\/\/.*/,"");gsub(/[ \t]/,"");if($0!="")print}' "$REPO/src/parser.blz")
if [ -n "$unclassified" ]; then
    echo "✗ check coverage: the parser can build node kinds the grid never classified." >&2
    echo "   Each must get a \`pos\` template above (it holds an expression) or go in" >&2
    echo "   EXPRLESS (it does not). Leaving it out means the grid is silently short:$unclassified" >&2
    exit 1
fi

# ── THE STATEMENT GRID ──────────────────────────────────────────────────────
# The expression grid drops a VALUE into a hole. A statement position is a
# different question with its own defects — a discarded Result, a value computed
# and dropped, a leaked arena or a leaked release-marked handle — and its own
# positions, every body the language
# has. Its measured hole: the lifetime passes took their functions from a list
# that stopped at `fn`/`implement`, so an arena leaked inside a `test` block or a
# `generic fn` body compiled clean (L004), and a spawn capture there reached GCC.
SDEFECTS="unused-result:always:E_UNUSED_RESULT:mayfail(1)
unused-checked:always:E_UNUSED_RESULT:checked(two(1, 2) + 1)
unread-result:always:E_UNUSED_RESULT:const ur = mayfail(1)
unread-result-void:always:E_UNUSED_RESULT:mut uv: Result<i64> = mayfail(1)\n    uv = mayfail(2)
discard-type:always:E_DISCARD_TYPE:_ = two(1, 2)
expr-stmt:always:E_EXPR_STMT:KNOWN == 1
print-aggregate:always:E_PRINT_ARG:println(P { a: 1 })
closure-store:always:E_CLOSURE_STORE:const f = fn(x: i64) -> i64 return x end
const-assign:always:E_ASSIGN_CONST:KNOWN = 3
assign-temp:always:E_ASSIGN_TEMP:mk_pv().a = 3
assign-value:always:E_ASSIGN_TEMP:two(1, 2) = 3
arena-leak:always:L004:mut ar = Arena.new(64)
handle-leak:always:L016:const hk: GridH = mk_h()
unknown-type-decl:always:E_UNKNOWN_TYPE:const q: Nope = 1
union-payload-write:always:E_UNION_LITERAL:mut uw = GridU.A(1)\n    uw.payload.A = 2
union-tag-write:always:E_UNION_LITERAL:mut tw = GridU.A(1)\n    tw.tag = 0
result-field-write:always:E_READONLY_FIELD:mut rfw: Result<i64> = Ok(1)\n    rfw.ok = false
int-convert:always:E_INT_CONVERT:const q: u8 = two(1, 2)
ambient:ambient:L013:println(\"a\".concat(ambient, \"b\"))
vec-length-write:always:E_READONLY_FIELD:mkvp().length = 0
string-literal-fields:always:E_STRING_LITERAL:const slf: string = string { data: null, length: 1 }
string-byte-write:always:E_READONLY_FIELD:mut sbw: string = \"ab\"\n    sbw[0] = 65
machine-state-write:always:E_READONLY_FIELD:mut msw = GridM { state: GridM.On }\n    msw.state = GridM.Off
machine-state-address:always:E_READONLY_FIELD:mut msa = GridM { state: GridM.On }\n    const msp = &msa.state
machine-state-int:always:E_INT_CONVERT:const msi = GridM { state: 1 }
machine-unassigned:always:L006:mut mun: GridM\n    println(mun.state)
machine-field-left-out:always:E_MACHINE_STATE:const mfl = GridH2 { n: 1 }"

spos() { printf '%s' "$2" > "$WORK/stmt_pos_$1"; printf 'stmt' > "$WORK/stmt_slot_$1"; SPOSITIONS="$SPOSITIONS $1"; }
SPOSITIONS=""
spos fn-body 'fn main()
    __E__
    println(0)
end'
spos if-body 'fn main()
    if KNOWN > 0
        __E__
    end
end'
spos elif-body 'fn main()
    if KNOWN > 100
        println(0)
    elif KNOWN > 0
        __E__
    end
end'
spos else-body 'fn main()
    if KNOWN > 100
        println(0)
    else
        __E__
    end
end'
spos for-body 'fn main()
    for i in 0 .. 2
        __E__
    end
end'
spos loop-body 'fn main()
    loop
        __E__
        break
    end
end'
spos match-arm-block 'fn main()
    match KNOWN
        case 7 =>
            __E__
        case _ => println(0)
    end
end'
spos match-arm-inline 'fn main()
    match KNOWN
        case 7 => __E__
        case _ => println(0)
    end
end'
spos with-arena-body 'fn main()
    with arena(1024) as a
        __E__
    end
end'
spos closure-body 'fn apply(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end
fn main()
    println(apply(1, fn(n: i64) -> i64
        __E__
        return n
    end))
end'
spos spawn-literal-body 'fn go(arena: *Arena, n: i64) performs sync
    spawn(arena) fn()
        __E__
    end
end
fn main() performs sync
    mut a = Arena.new(1024)
    defer a.destroy()
    go(&a, 1)
end'
spos test-body 'test "t"
    __E__
    assertTrue(true)?
end'
spos cases-body 'struct Row
    v: i64
end
test "t" cases [
    Row { v: 1 },
]
    __E__
    assertTrue(case.v > 0)?
end'
spos generic-body 'generic fn gb<T>(t: T) -> i64
    __E__
    return 1
end
fn main()
    println(gb<i64>(0))
end'
spos generic-uninstantiated 'generic fn gu<T>(t: T) -> i64
    __E__
    return 1
end
fn main()
    println(1)
end'
spos allocs-body 'fn f() -> i64 allocs
    __E__
    return 1
end
fn main()
    with arena(64) as a
        println(f())
    end
end'
spos result-fn-body 'fn f() -> Result<i64>
    __E__
    return Ok(1)
end
fn main()
    println(f() ?? 0)
end'
spos method-body 'fn P_touch(p: *P) -> i64
    __E__
    return p.a
end
fn main()
    mut p: P = P { a: 1 }
    println(p.touch())
end'

# ── THE TYPE GRID ───────────────────────────────────────────────────────────
# Every position a type NAME is written, against the ways a written type is
# wrong. CLAUDE.md states the rule once — "every type name you write must
# resolve to a declaration" — and this grid is what holds every position to it.
TDEFECTS="unknown:always:E_UNKNOWN_TYPE:Nope
foreign:always:E_UNKNOWN_TYPE:int
targ-count:always:E_TARG_COUNT|E_RESULT_ARITY:Result<i64, string>
bare-generic:always:T043:Vec
mangled:always:E_MANGLED_NAME:Vec_i64
not-imported:always:E_NOT_IMPORTED:HiddenT"

tpos() { printf '%s' "$2" > "$WORK/type_pos_$1"; printf 'type' > "$WORK/type_slot_$1"; TPOSITIONS="$TPOSITIONS $1"; }
TPOSITIONS=""
tpos param 'fn f(x: __E__) -> i64
    return 1
end
fn main()
    println(1)
end'
tpos return 'fn f() -> __E__
    return 1
end
fn main()
    println(1)
end'
tpos local 'fn main()
    mut x: __E__
    println(1)
end'
tpos field 'struct S
    x: __E__
end
fn main()
    println(1)
end'
tpos union-payload 'union U
    A(__E__)
    B(i64)
end
fn main()
    println(1)
end'
tpos generic-arg 'fn main()
    mut a = Arena.new(64)
    defer a.destroy()
    mut v: Vec<__E__> = Vec.new(&a, 2)
    println(v.length)
end'
tpos result-arg 'fn f() -> Result<__E__>
    return Error(LookupError.NoMatch, "x")
end
fn main()
    println(1)
end'
tpos call-type-arg 'fn main()
    mut a = Arena.new(64)
    defer a.destroy()
    mut v = Vec_new<__E__>(&a, 2)
    println(v.length)
end'
tpos closure-phantom 'fn apply(x: i64, body: fn(__E__) -> i64) -> i64
    return 1
end
fn main()
    println(1)
end'
tpos closure-literal-param 'fn apply(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end
fn main()
    println(apply(1, fn(n: __E__) -> i64
        return 1
    end))
end'
tpos transition-param 'machine M
    state A
    state B terminal
    on go(n: __E__, k: i64): A -> B
        require k > 0
    end
end
fn main()
    println(1)
end'
tpos pointer 'fn main()
    mut p: *__E__ = null
    println(1)
end'
tpos channel-arg 'fn main() performs sync
    mut a = Arena.new(64)
    defer a.destroy()
    mut c: Channel<__E__> = Channel.new(&a, 2)
    println(1)
end'
tpos generic-fn-param 'generic fn gf<T>(x: T, y: __E__) -> i64
    return 1
end
fn main()
    println(gf<i64>(1, 2))
end'
tpos generic-uninstantiated-param 'generic fn gv<T>(x: T, y: __E__) -> i64
    return 1
end
fn main()
    println(1)
end'
tpos cases-row-field 'struct Row
    v: __E__
end
test "t" cases [
    Row { v: 1 },
]
    assertTrue(true)?
end'
tpos spawn-worker-param 'fn wk(n: __E__) performs sync
    println(1)
end
fn main() performs sync
    mut a = Arena.new(64)
    defer a.destroy()
    spawn(&a) wk(1)
end'
tpos global-const 'const G: __E__ = 1
fn main()
    println(G)
end'
tpos test-local 'test "t"
    mut x: __E__
    assertTrue(true)?
end'

# ── THE PATTERN GRID ────────────────────────────────────────────────────────
# A pattern names a type's member the way a value does (`case GridU.B`), but it
# is not an expression — the parser builds it by hand in each of four places (a
# `case` arm, an or-alternative, `if const`, `while const`), and each could
# miss the rule on its own. So every pattern position is asked every way a
# pattern can name a member wrongly: its flat C spelling, and a member
# the type does not declare; and every kind of value that is of another type
# than the one matched (#2056). The control is the canonical `GridU.B`.
PDEFECTS="flat-variant:always:E_MEMBER_SPELLING:GridU_B
flat-payload-variant:always:E_MEMBER_SPELLING:GridU_A
flat-state:always:E_MEMBER_SPELLING:GridM_On
flat-enum:always:E_MEMBER_SPELLING:GridE_X
unknown-variant:always:E_UNKNOWN_MEMBER:GridU.Nope
unknown-state:always:E_UNKNOWN_MEMBER:GridM.Nope
unknown-enum:always:E_UNKNOWN_MEMBER:GridE.Nope
other-enum:always:T044:GridE.X
other-state:always:T044:GridM.On
other-const:always:T044:KNOWN
other-number:always:T044:3
other-null:always:T044:null"

ppos() { printf '%s' "$2" > "$WORK/pat_pos_$1"; printf 'pat' > "$WORK/pat_slot_$1"; PPOSITIONS="$PPOSITIONS $1"; }
PPOSITIONS=""
ppos match-arm 'fn main()
    const u: GridU = mk_u()
    match u
        case __E__ => println(1)
        case _     => println(0)
    end
end'
ppos or-alternative 'fn main()
    const u: GridU = mk_u()
    match u
        case GridU.B | __E__ => println(1)
        case _               => println(0)
    end
end'
ppos guarded-arm 'fn main()
    const u: GridU = mk_u()
    match u
        case __E__ if KNOWN > 0 => println(1)
        case _                  => println(0)
    end
end'
ppos if-const 'fn main()
    const u: GridU = mk_u()
    if const __E__ = u
        println(1)
    end
end'
ppos while-const 'fn main()
    mut u: GridU = mk_u()
    while const __E__ = u
        u = GridU.A(0)
    end
end'

# ── THE RUNNER, shared by the four grids ────────────────────────────────────
#
# Every cell has an EXPECTED verdict derived from the defect's kind and the
# position's slot, and it is judged on three things, not one:
#
#   1. accept vs reject — the original question.
#   2. a rejection must be FOR THE DEFECT: the defect's code must appear in the
#      compiler's output. A cell that "rejects" only because the program broke
#      some other rule is a check that never ran, scored as one that passed —
#      the exact failure this file exists to find, one level down. `TYPE` stands
#      for any type-mismatch diagnostic, since which one fires (T047, E_ARG_TYPE,
#      T055, ...) is the SLOT's business, not the defect's.
#   3. an acceptance must COMPILE: every accepted program — each control, and
#      each typed defect a slot legitimately takes — is handed to GCC. A program
#      the front end passes and GCC refuses is the emission-side twin of a
#      missing check, and it went unseen here while the grid only ran the front
#      end: the `match-scrutinee` control (`match KNOWN case _ => ...`) had been
#      accepted green for weeks while its C failed GCC.
TYPECODES='T04[4-8]|T05[3-5]|E_ARG_TYPE|E_INT_CONVERT|E_COALESCE_(LHS|TYPE)|E_MIXED_SIGN|E_PRINT_ARG|E_FSTRING_AGGREGATE|E_FSTRING_SPEC|E_ASSERT_OPERANDS|T042'

# KNOWN HOLES — the one sanctioned way a cell may disagree. Each line is
# `<grid>/<position>/<defect> <DEBT slug>`, and the slug must have a ROADMAP
# entry (checked below), so a hole is recorded where `lint-docs` and the
# commit-msg hook can see it rather than buried in this file. A known hole that
# starts AGREEING is a failure too — the hole was closed, and its entry is now a
# lie that would hide the next regression in that cell.
KNOWN_HOLES=""

for slug in $(printf '%s\n' "$KNOWN_HOLES" | grep -oE 'DEBT\([a-z0-9-]+\)' | sort -u); do
    s="${slug#DEBT(}"; s="${s%)}"
    if ! grep -q "DEBT($s)" "$REPO/docs/ai/ROADMAP.md"; then
        echo "✗ check coverage: known hole $slug has no ROADMAP entry — a hole nobody records is a hole nobody closes." >&2
        exit 1
    fi
done

gcc_ok() {  # $1 = C file, $2 = its position's directory; 0 when it compiles and links under the emitted-C gate
    gcc $BLZ_CSEM $BLZ_CSIZE $CTL_CWARN -I "$REPO/lib" "$1" -o "$2/g.bin" -O0 -lm $(blz_extern_libs "$1") -lpthread >"$2/g.log" 2>&1
}

# Does a position's template put an ambient arena in scope AT THE HOLE? Read
# off the template, like the `targ` rule: an opener — a `with arena` block, an
# `allocs` function, a `test` block or `main` (both `allocs` contexts) — on a
# line BEFORE the hole's own, with no `spawn` function literal opened after it. The size of `with arena(__E__)` is on the opener's line and is
# outside the block, which is exactly where `ambient` is L013.
# Does the template put the hole in a slot whose type an AUTHOR declared, as
# the WHOLE value flowing into it? Such a slot supplies a generic call's type
# arguments (CLAUDE.md, "Every slot with a declared type is the same source"):
# a binding's annotation, a `return` in a function that declares one, an
# assignment's target, a struct-literal field, a piped value, a `??` default
# (its slot is the payload type of the Result it stands in for), and an
# argument — of a callee that declares its parameter's type. Excluded, each for a reason
# the language gives: `print`/`println`/`eprint`/`eprintln` dispatch on their
# argument's type rather than declare one; `old`, `wrapping`, `checked`, `raw`
# and the `assert` intrinsics are forms over their operand, not parameters;
# `arena(N)`, an index and a `for` bound are slots the LANGUAGE fixes, which
# declare no type for the value and supply none.
supplies_targ() {
    local line
    line="$(grep -m1 '__E__' <<< "$1")"
    grep -qE '^[^:]*:[[:space:]]*[A-Za-z_][A-Za-z0-9_<>]*[[:space:]]*=[[:space:]]*__E__[[:space:]]*$' <<< "$line" && return 0
    grep -qE '^[[:space:]]*return __E__[[:space:]]*$' <<< "$line" && return 0
    grep -qE '^[[:space:]]*[A-Za-z_][A-Za-z0-9_.]*[[:space:]]*=[[:space:]]*__E__[[:space:]]*$' <<< "$line" && return 0
    grep -qE '[{,][[:space:]]*[a-z_][a-z0-9_]*:[[:space:]]*__E__[[:space:]]*[},]' <<< "$line" && return 0
    grep -qE '(^|[^A-Za-z0-9_])__E__[[:space:]]*\|>' <<< "$line" && return 0
    grep -qE '\?\?[[:space:]]*__E__[[:space:]]*$' <<< "$line" && return 0
    local callee
    callee="$(grep -oE '[A-Za-z_][A-Za-z0-9_]*\(([^()]*,[[:space:]]*)?__E__[[:space:]]*[,)]' <<< "$line" | head -1 | sed 's/(.*//')"
    [ -n "$callee" ] || return 1
    case "$callee" in
        print|println|eprint|eprintln|old|wrapping|checked|raw|assert|assertEq|assertNe|arena) return 1 ;;
    esac
    return 0
}

provides_ambient() {
    local before="${1%%__E__*}" opener task
    [ "${before%$'\n'*}" = "$before" ] && return 1
    before="${before%$'\n'*}"
    # The last opener before the hole, and the last `spawn(...) fn()` literal:
    # a task body inherits no ambient arena, so a spawn literal opened after
    # the last opener takes the arena back out of scope.
    opener="$(grep -nE 'with arena|\) allocs|-> [A-Za-z0-9_<>*, ]+ allocs|^test "|^fn main\(' <<< "$before" | tail -1 | cut -d: -f1)"
    [ -n "$opener" ] || return 1
    task="$(grep -nE 'spawn\(.*\)[[:space:]]+fn\(' <<< "$before" | tail -1 | cut -d: -f1)"
    [ -z "$task" ] || [ "$task" -lt "$opener" ]
}

# A slot that accepts a value of `kind`: `any` takes every well-formed value,
# `num` every number (a hole compared against a literal, `__E__ > 0`), `print`
# every scalar and string, and a named type exactly itself.
slot_takes() {  # $1 = slot, $2 = kind
    [ "$1" = "any" ] && return 0
    [ "$1" = "$2" ] && return 0
    [ "$1" = "claim" ] && [ "$2" = "bool" ] && return 0
    if [ "$1" = "print" ]; then
        case "$2" in i64|u64|f64|bool|string) return 0 ;; esac
    fi
    if [ "$1" = "num" ]; then
        case "$2" in i64|u64|f64) return 0 ;; esac
    fi
    if [ "$1" = "int" ]; then
        case "$2" in i64|u64) return 0 ;; esac
    fi
    return 1
}

# Every position is independent — its own programs, its own verdicts — so the
# positions run in parallel, each in a directory of its own, and the counts and
# the report are gathered afterwards in grid-then-position order: the output is
# the one a serial run gives. Serially this was the longest step of `blz check`.
# The width: the jobs setting lowered to what memory holds (tools/fanout.sh).
. "$REPO/tools/fanout.sh"
JOBS="$(blz_fanout_jobs)"
: > "$WORK/order"

# run_grid <grid-name> <defects> <positions> <prelude>
run_grid() {
    local g="$1" defects="$2" positions="$3" prelude="$4"
    local p
    for p in $positions; do
        echo "${g}_$p" >> "$WORK/order"
        while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n; done
        run_pos "$g" "$p" "$defects" "$prelude" &
    done
}

# run_pos <grid-name> <position> <defects> <prelude> — one position's cells,
# counted into $W/counts and reported into $W/report.
run_pos() {
    local g="$1" p="$2" defects="$3" prelude="$4"
    local tmpl slot d dname rest dkind dcode dexpr expect got body cell code_re
    local total_pass=0 total_fail=0 total_known=0 report=""
    local W="$WORK/pos_${g}_$p"
    mkdir -p "$W"
    # The modules a cell imports by a path relative to itself (grid_aux.blz and
    # what it imports) sit beside it, as they did when every cell was in $WORK.
    cp "$WORK"/*.blz "$W/"
    {
        tmpl="$(cat "$WORK/${g}_pos_$p")"
        slot="$(cat "$WORK/${g}_slot_$p")"

        # CONTROL: the correct value for this slot must be accepted AND compile.
        body="${tmpl//__E__/"$(ctl_expr "$g" "$slot")"}"
        printf '%s\n%s\n' "$prelude" "$body" > "$W/c.blz"
        if ! blz_emit "$W/c.c" "$BLITZC" run "$W/c.blz" >"$W/c.log" 2>&1; then
            {
                echo "✗ check coverage ($g): the HARNESS is broken — position '$p' rejects a CORRECT program:"
                echo "   $(grep -v '^C00' "$W/c.log" | head -1 | cut -c1-160)"
                echo "   Until it passes, a green grid would mean nothing."
            } > "$W/broken"
            return 1
        fi
        # A control the front end accepts and GCC refuses is not a broken
        # harness — it is an emission defect at this position, counted as a
        # failing cell like any other, so one run reports every one of them.
        if gcc_ok "$W/c.c" "$W"; then
            total_pass=$((total_pass+1))
        else
            total_fail=$((total_fail+1))
            report="$report
   $g/$p/CONTROL — the front end accepts the CORRECT program and GCC rejects its C: $(grep -m1 'error' "$W/g.log" | sed 's/.*error: //' | cut -c1-110)"
        fi

        while IFS= read -r d; do
            [ -n "$d" ] || continue
            dname="${d%%:*}"; rest="${d#*:}"
            dkind="${rest%%:*}"; rest="${rest#*:}"
            dcode="${rest%%:*}"; dexpr="${rest#*:}"
            dexpr="${dexpr//\\n/$'\n'}"

            # THE VERDICT, DERIVED — never written per cell.
            expect="reject"
            if [ "$dkind" = "targ" ]; then
                # Does this position SUPPLY a type argument? Read off the
                # template: a declared slot the hole is the whole value of
                # (supplies_targ), the deduction source CLAUDE.md names first.
                # The value is an i64 all the same, and a slot of another type
                # refuses it for that.
                if supplies_targ "$tmpl"; then
                    if slot_takes "$slot" i64; then expect="accept"; else dcode="TYPE"; fi
                fi
            elif [ "$dkind" = "ambient" ]; then
                # Legal exactly where an ambient arena is in scope — and the
                # value it builds (an i64 length, or a statement) must fit.
                # In scope but in a slot its value does not fit, the rejection
                # is the slot's type check, not L013.
                if provides_ambient "$tmpl"; then
                    if [ "$slot" = "stmt" ] || slot_takes "$slot" i64; then expect="accept"; else dcode="TYPE"; fi
                fi
            elif [ "$dkind" != "always" ]; then
                if slot_takes "$slot" "$dkind"; then expect="accept"; fi
                # A claim slot takes a bool, but a bool that names NOTHING of
                # the program (`true`: no identifier but the literal) asserts
                # nothing of it, and the contract verifier rejects it; a bool
                # over the program's values (`mk_u().tag == GridU.A`) is a claim.
                if [ "$slot" = "claim" ] && [ "$dkind" = "bool" ] && ! grep -qE '[A-Za-z_]' <<< "${dexpr//true/}"; then
                    expect="reject"; dcode="E_CONTRACT_VACUOUS"
                fi
            fi

            # (Quoted: an `&` in an unquoted replacement is the text it replaces, bash 5.2.)
            body="${tmpl//__E__/"$dexpr"}"
            printf '%s\n%s\n' "$prelude" "$body" > "$W/p.blz"
            got="reject"
            blz_emit "$W/p.c" "$BLITZC" run "$W/p.blz" >"$W/p.log" 2>&1 && got="accept"
            [ -n "${GRID_DUMP:-}" ] && printf '%s\t%s\t%s\t%s\t%s\n' "$g" "$p" "$dname" "$got" "$(grep -oE "\\b(E_[A-Z_]+|[TLCVGN][0-9]{3}(-[A-Z])?)\\b|undeclared identifier|in generic fn" "$W/p.log" | sort -u | tr "\\n" " ")" >> "$W/dump"

            # The finer verdicts: a rejection for another reason, an acceptance
            # GCC refuses.
            if [ "$got" = "reject" ] && [ "$expect" = "reject" ]; then
                code_re="$dcode"
                [ "$code_re" = "TYPE" ] && code_re="$TYPECODES"
                grep -qE "$code_re" "$W/p.log" || got="masked"
            elif [ "$got" = "accept" ] && [ "$expect" = "accept" ]; then
                gcc_ok "$W/p.c" "$W" || got="gcc-fail"
            fi

            cell="$g/$p/$dname"
            if grep -qF "$cell " <<< "$KNOWN_HOLES"; then
                if [ "$got" = "$expect" ]; then
                    total_fail=$((total_fail+1))
                    report="$report
   $cell — listed as a KNOWN HOLE but now agrees: the hole is closed, remove its entry"
                else
                    total_known=$((total_known+1))
                fi
                continue
            fi
            if [ "$got" = "$expect" ]; then
                total_pass=$((total_pass+1))
                continue
            fi
            total_fail=$((total_fail+1))
            case "$got" in
                accept)   report="$report
   $cell — ACCEPTED a program that is wrong there: the check never runs at this position" ;;
                masked)   report="$report
   $cell — rejected, but not for the defect ($dcode absent): $(grep -v '^C00' "$W/p.log" | head -1 | sed 's/^[A-Za-z]*Error at [^:]*:[0-9]*: //' | cut -c1-110)" ;;
                gcc-fail) report="$report
   $cell — the front end accepts a CORRECT program and GCC rejects its C: $(grep -m1 'error' "$W/g.log" | sed 's/.*error: //' | cut -c1-110)" ;;
                reject)   report="$report
   $cell — REJECTED a program that is correct there (an over-reaching check, or the slot type is wrong): $(grep -v '^C00' "$W/p.log" | head -1 | cut -c1-110)" ;;
            esac
        done <<< "$defects"
    }
    echo "$total_pass $total_fail $total_known" > "$W/counts"
    printf '%s' "$report" > "$W/report"
}

run_grid expr "$DEFECTS" "$POSITIONS" "$PRELUDE"
run_grid stmt "$SDEFECTS" "$SPOSITIONS" "$PRELUDE"
run_grid type "$TDEFECTS" "$TPOSITIONS" "$PRELUDE"
run_grid pat "$PDEFECTS" "$PPOSITIONS" "$PRELUDE"
wait

total_pass=0; total_fail=0; total_known=0; report=""
while IFS= read -r gp; do
    W="$WORK/pos_$gp"
    if [ -f "$W/broken" ]; then cat "$W/broken" >&2; exit 1; fi
    if [ ! -f "$W/counts" ]; then
        echo "✗ check coverage: position '$gp' ended without a verdict" >&2
        exit 1
    fi
    read -r cp cf ck < "$W/counts"
    total_pass=$((total_pass+cp)); total_fail=$((total_fail+cf)); total_known=$((total_known+ck))
    report="$report$(cat "$W/report")"
    [ -n "${GRID_DUMP:-}" ] && [ -f "$W/dump" ] && cat "$W/dump" >> "$GRID_DUMP"
done < "$WORK/order"

total=$((total_pass+total_fail+total_known))
if [ "$total_fail" = "0" ]; then
    echo "✅ check coverage: $total_pass/$total cells (expression, statement, type and pattern grids) match their derived verdict — each rejection for its own code, each acceptance through GCC; $total_known known hole(s), each a ROADMAP DEBT."
    exit 0
fi
echo "✗ check coverage: $total_fail of $total position/defect cells disagree with the verdict their slot implies:$report" >&2
exit 1
