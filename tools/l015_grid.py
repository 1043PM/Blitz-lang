#!/usr/bin/env python3
"""
THE L015 SOUNDNESS GRID — how many use-after-frees does the lifetime checker
still ACCEPT, and how many safe programs does it reject?

WHY. The suite proves L015 fires where a fixture expects it; it cannot say how
many use-after-frees the checker still accepts, because a fixture exists only
for a shape somebody already thought of. In one day (#354) L015 was found to
accept a direct reset of a borrowed arena and a `defer` inside a closure, and
closing that surfaced real use-after-frees in dogfood/ and in the suite's own
tests. Before a release states "a value never outlives its arena", the
statement needs a number. This generates the programs that measure it.

THE AXES (issue #370). A cell is one program crossing:
  FREE    how the arena dies — reset, destroy, a reset of a local arena, a
          `defer` destroy/reset at function and at block scope, the end of a
          `with arena` block, a callee that frees its `*Arena` (directly and
          through another callee), a closure that frees it (in its body and in
          its own `defer`), a free through a holder (`h.arena.reset()`, and the
          holder handed to a callee), and a free in a
          loop body observed in the same and in the next iteration;
  USE     how the value is observed after the free — a read, a field read, an
          index, `return`, an Error's text (`return Error(…)` and `?`), a store
          into caller memory (a field, `Vec.push`, `HashMap.insert`), a callee
          that reads it, a closure that reads it, an f-string, a channel send,
          a `match` scrutinee and a comparison;
  VALUE   what points into the arena — a string, a `*T`, a struct holding a
          pointer, `Vec<T>`, `HashMap<K, V>`, `Result<T>`, a union payload, an
          `alloc T {}`, a pipeline (`"p" |> String.concat(a, "!")`) and pointer
          arithmetic (`t.data + 1`);
  PATH    where the free sits — straight line, one `if` arm, both arms, a
          `match` arm, a loop body, before a `break` / `continue`, inside a
          generic function, and with its helpers across an import. For a free
          that runs at the function's exit (a function-scope `defer`), the path
          places the USE instead, since nothing can place the free;
  CONTROL none (the use follows the free), or one of the four safe controls:
          the value allocated AFTER the free, COPIED out before it, allocated
          in ANOTHER arena, or the free on a path that EXITS before the use.

WHICH CELLS. Not the cross product. Every pair of axis values that some
well-formed program can hold appears in at least one cell (a greedy pairwise
covering design over every feasible combination, deterministic), plus the full
FREE x USE plane on the simplest path each free admits. A combination no
well-formed program can express (a `destroy` on one `if` arm leaves the other
path holding a live arena, which is L004) is infeasible, and the generator says
why; it is never emitted.

THE VERDICT IS DERIVED, never written per cell. Each cell is built as a small
program tree that is both rendered to Blitz and EXECUTED by an abstract
interpreter here (arenas with a generation per reset, a dead flag per destroy,
defers that run at their block's end, exits that unwind through them, the
runtime's rescue of an Error's text from an arena an exit frees). It runs the
tree along EVERY path a static check must assume — each `if` / `match` either
way, each loop stopped after any iteration, each `?` leaving or not — and the
cell is UNSAFE when some path reads memory whose arena was freed since the
value was taken: in the cell, or in `main` after the cell returns (a returned
value, an Error's text, a value stored into caller memory). The program itself
runs one path (flag = 1, every loop to its bound, `bad(…)?` always an Error);
a cell that is unsafe only on a path the run does not take could never be
confirmed, so it is not a cell (`--infeasible` counts them).

THE PART AXIS (#258). A value read out of a struct whose tables live in another
arena: the holder `h` keeps its tables in a scratch arena the cell destroys, and
the cell reads ONE part of it — a field, an element of a Vec whose buffer is in
the scratch, a field through a pointer field, a part a callee keeps into caller
memory, a part a callee moves into another part of it (a self-store), a part
stored through the holder's own pointer to caller memory (a relay: in the cell,
through a callee, through the pointer a callee hands back) — that
lives either in the scratch (UNSAFE) or in the caller's arena (SAFE), and keeps
it past the scratch: stored into caller memory, or returned. These cells cross
their own axes (PART_READS x PART_WHICH x PART_USES), beside the covering design.
A cell whose part lives in the scratch is UNSAFE; one whose part
lives in the caller's arena is SAFE: no path reads freed memory. --full confirms
both at run time.

THE KEPT AXIS (#511, #514, #471). What a callee keeps, and what a read reads,
past a free the caller makes: a callee that stores the HANDLE of an arena its
caller destroys into caller memory (`setw(h, &work)`); a callee that keeps
memory it ALLOCATED through a borrowed `*Arena` in another operand, which the
caller then resets; and a READ of a holder whose elements the free reached —
a sibling part (`c.arena`, `c.names.length`) reads nothing freed, an element
(`c.names[0]`) does. Each crosses the arena the free reaches (UNSAFE) with
another (SAFE).

THE KEPT-BY-CALL AXIS (#472, #511). A free the CALLER makes after a call that
keeps a value in caller memory: `cell` calls `seed`, which stores a string into
a holder `c`, then `cell` frees an arena and `c` is read. The axes are
the call depth (`seed` stores it; `seed` hands it to `put`, which stores it;
`seed` stores it into a holder `cell` hands it and copies it on from there),
the place it is kept in (a field, a Vec element, a nested field), where the
value comes from (`seed` allocates it through a `*Arena` it is handed; `cell`
allocates it and hands `seed` the string), the kind of arena `cell` frees (one
it owns, a borrowed `*Arena` parameter, one read off the holder), and what the
read is: the kept part when the value is in the freed arena (UNSAFE), a sibling
part that the free does not reach (SAFE, #471), or the kept part when the value
is in main's own arena (SAFE). The free is made either by the function whose
local holder the call keeps the value in, which reads it after (`holder`), or
by a function the holder is handed to, whose caller reads it (`between`, #511):
there a sibling read is no cell, since a function that leaves memory of an
arena it frees in its caller's holder is judged at that free. KEEPCALL_FREERS x
KEEPCALL_DEPTHS x KEEPCALL_PLACES x KEEPCALL_ORIGINS x KEEPCALL_ARENAS x
KEEPCALL_READS, beside the covering design.

THE HANDED-ARENA AXIS (#501). The arena an allocation lands in reaches the
allocating call as a `*Arena` that is not spelled as the arena: read off a
holder's field (`w.arena`), returned by a call (`pick(&w)`), a local `*Arena`
bound to it, or that binding captured by a closure. Each crosses a callee with
no body to read (a derived `Note_clone`, the FFI builtin `String.fromFloat`)
and one with a body, and the arena is the one the cell resets before it reads
the result (UNSAFE) or another (SAFE). Whether an operand is an arena is a fact
of its type, and which arena a fact of its provenance; these cells
(HAND_VIAS x HAND_CALLEES x HAND_WHICH) measure it, beside the covering design.

THE AMBIENT AXIS (#712). A callee stores memory it allocates through the arena
of a `with arena` block into a holder declared outside the block. The arena
reaches it as the hidden argument of an `allocs` callee (`implicit`), as the
operand `ambient` (`explicit`) or as the block's binding (`named`); the callee
stores it itself (`direct`) or hands the arena to a callee of its own that does
(`relay`); and the arena dies at the block's `end` or at a `reset` in it, the
holder then read. The holder is a binding of the function or memory its caller
handed in, and the call is made in the block or in a closure a callee runs
there. The memory is the block's (UNSAFE), or the call is made where the free
does not reach it — an outer block, after the reset, the caller's arena (SAFE).
AMB_HOLDERS x AMB_SITES x AMB_SPELLINGS x AMB_DEPTHS x AMB_FREES x {scratch,
other}, beside the covering design.

THE CLOSURE-KEEP AXIS (#697). A function hands memory of an arena it frees to a
closure parameter, whose body — its caller's literal — keeps it in a holder it
captures: the arena is one it owns and destroys in a `defer` or after the call,
the arena of a `with arena` block, or a `*Arena` it is handed and resets after
the call; the value reaches the call as an operand, a binding, a capture of a
nested closure, a pipeline, the arena itself (the closure allocates in it) or a
`*T`. The closure keeps it (UNSAFE), or is handed a copy in the caller's arena
(SAFE). The literal is judged where it is written, with what the function's
summary says it hands it: memory the function frees lives for the literal only
during the call, so a closure that only reads the value (`read`) is SAFE and
accepted. CLO_FREES x CLO_VIAS x {kept, other} plus `read` on two vias, beside
the covering design.

THE REGION AXIS (#736, #737, #738). What a closure literal does with what the
function it is passed to hands it, judged where the literal is written: the
function hands it memory of an arena — its `*Arena` parameter, which it resets
after the call (`param`), an arena of its own (`local`), its `with arena`
block's (`block`), the caller's arena, which nothing frees (`keep`, the
control) — or the arena itself; or the literal frees an arena it captures,
which the function was handed too and reads memory of after calling it
(`captured`). The literal reads it (`read`, `aread`), keeps it in memory the
caller owns (`store`, `alloc` — a string it allocates in the arena), keeps it
in a binding of the caller's frame read after the call (`capture`), hands it
back (`return`), resets or destroys the arena (`free`, `destroy`). The literal
is passed straight (`lit`) or through a function that hands on its closure
parameter by name (`wrap`, and `wrapread`: that function reads memory of the
arena it hands down after the call, the inner one reading nothing after it, and
`wrap2read`, the same through two of them; a literal written to call the
parameter is E_FN_WRAPPED, and tools/closure_forms_grid.py compares the two). The call
sits in a statement, a declaration, a `return`, a condition, an operand, or a
loop body (a closure argument in a pipeline's call is E_CLOSURE_STORE). Memory the function frees lives, for the literal, only during the
one call it is handed in: a keep of it past that call is UNSAFE, a read or a
hand-back is SAFE. REG_SHAPES x REG_ORIGINS x REG_EFFECTS at the statement,
and every position on a freed origin and the control, beside the covering
design.

THE PIPE AXIS (#735). A pipeline is a spelling of a call: `v |> put(h)` is
`put(v, h)` when `put` takes the value first and `put(h, v)` when it takes it
second — the piped value fills the slot its type fits. Each cell hands a value
to a callee that keeps it in the caller's holder, in one keep shape (a field,
an element, a nested field, a relay through another callee, an arena the
callee allocates the kept value in, a `*T`) — or frees the arena piped into it
before the function reads a value it made there (`free`) — by one spelling: the prefix call
with the value in slot 0 or slot 1, the pipeline into slot 0, into slot 1, and
into slot 1 of a namespace call (`v |> Hold.put(h)`) — the arena keep's slot 1
past a scalar parameter, since a `*Arena` is taken to fit any pointer slot
ahead of its own (#743). The value lives in the
arena the function frees — destroyed in a `defer` or after the call, the end
of a `with arena` block, a `*Arena` it is handed and resets — (UNSAFE), or in
the caller's arena (SAFE). PIPE_SHAPES x PIPE_SPELLINGS x PIPE_FREES x
{scratch, other}, beside the covering design.

THE ALIAS AXIS (#527). L015 walks a function it rejected once more, by part: a
read takes the part it names, and a store replaces what one place held. A part
is named by a path, and a place has more paths than the one a store was written
through. Each shape writes arena memory by one path and frees the arena: two
pointer fields of one value that hold one address (`fields`), a pointer to the
next node of a list (`node`), a value that points at itself (`cycle`), a copy
of a value made before its field was replaced (`copy`), a `case` binding with
the name of a pointer in scope (`binder`), a statement between a store into the
caller's memory and the store that replaces it (`between`), two `Vec`s of one
holder that share a buffer (`buffer`), two holders of different types that
point at one object (`holders`), a generic's two members (`pair`), a copy that
points where the original does (`pointee`). `same` then reads the place by
ANOTHER path — a use-after-free L015 must reject — and `apart`
reads a place no path makes the same one, or replaces the value first (SAFE).
Seven more shapes are places the first walk did not see as one (R95): a
pointer to a member held by value, written through and read through the value
(`part`) or the other way round (`part-back`), and a pointer to a string member
(`part-string`); a value receiver a callee keeps (`recv-keep`) or returns
(`recv-ret`), written through what kept it; and a binding declared over one in
scope, by a `match` arm (`shadow-arm`) or by each branch of an `if`
(`shadow-decl`). Their `apart` stores into another member or another value,
hands the callee another receiver, or gives the arena's memory to the inner
binding only. Five more are a store whose right side reads the place it writes
(#619): the part stored back into itself (`self`), handed back by a callee
(`self-call`), a view of it (`self-view`), read through a copy of the pointer
written through (`self-copy`), and a vector part (`self-vec`); the right side
runs before the store, so it reads the freed memory and hands it to the store.
Their `apart` reads another part, which holds live memory. Nine more are calls the compiler emits that no call node spells
(#620, #621): a struct's `invariant` checked at a field write (`emit-write`),
at a literal (`emit-literal`) and at a write in a callee (`emit-callee`); a
machine event's `require` (`emit-event`) and `ensure` (`emit-ensure`); a
function's own `require` (`emit-contract`); a struct's own `_toString` an
f-string calls (`emit-show`) and one a derived `_toString` calls
(`emit-derived`); a map's key hashing (`emit-key`) — each frees the arena.
Their `apart` reads a value made after the free. Seven more are a value one
operand produced, used after a later operand of the same node frees its arena
: a call's argument (`op-call`, and with a vector,
`op-vec`), a method's receiver (`op-recv`), a struct literal's field
(`op-literal`), an index's vector (`op-index`), the value piped into a call
(`op-pipe`), and a pointer operand of `+` (`op-arith`). Their `apart` makes
that value in an arena the later operand does not free. ALIAS_SHAPES x {same, apart},
beside the covering design.

THE CARRY AXIS (#612). A body that may run again is a loop of the control-flow
graph: what a run takes is held at the top of its next run and after the body
on every way out of it. Each shape is one of those ways — the next run reads
it after a free (`next`), stores it into caller memory (`escape`), moves it on
one binding per run (`chain`), reads it through a pointer field (`pointer`),
writes through a pointer the last run aimed at the caller (`repoint`), binds it
in a pattern (`pattern`), frees and reads it in an inner loop (`nested`), in a
closure its callee calls twice (`closure`); it leaves at a `break` taken before
the statement that replaces it (`break`, `break-all`, `kept`), at a `continue`
(`continue`), at a closure's `return` (`return`), or past a closure that never
runs (`never`); a callee's own loop carries what it is handed into the caller's
memory or its result (`callee-keep`, `callee-ret`); and the walk meets its first
arena after the loop (`late-arena`). `carried` is the use-after-free, `apart`
the same statements with the value replaced before the use or taken from an
arena the free does not reach (SAFE). CARRY_SHAPES x {carried, apart}, beside
the covering design.

THE MOVED-POINTER AXIS (#1436). A value holds two Arenas by value, and a
pointer to one member is moved by a constant onto the other (`p + 1`, `p - 1`,
`&raw(p[1])`) before the free through it: the holder is a local, a call's
result, a `*T` parameter or a field of another value, or a callee moves it
(frees through it, or hands it back). The value read after the free lives in
the member the pointer lands on (`landed`, UNSAFE) or in the one it left
(`left`, SAFE). MOVED_HOLDERS x MOVED_SPELLINGS x MOVED_WHICH, beside the
covering design.

THE DOMAIN CELLS AND THE RANDOM PROGRAMS (#510). The axes above came from the
shapes past bugs had. tools/l015_domain.py generates cells from the constructs
of the abstract domain instead (R89): the place against the content of
a store, the pointer path to it (`&x`, a copy, a holder of the pointer, a call's
result, a callee's keep, an allocation), whose memory it lands in, how the value
derives from an arena and how that arena is spelled, a bodiless callee against a
summarised one, and an escape against a stale read (`dom.*`, pairwise covered).
It also draws random straight-line programs from the same statements, from a
fixed seed (`fuzz.<seed>.<n>`). Each such program has one path, so executing it
derives its verdict exactly, and --full confirms that verdict at run time. `--fuzz N --seed S` draws
others, outside the gate's known list.

GROUND TRUTH (--full). A verdict derived by argument is still an argument, so
each cell is also compiled with the lifetime checks switched off
(BLITZ_ABLATE=<the family>, src/diag_ablate.blz), built with
-fsanitize=address and -DBLITZ_ASAN_POISON (lib/preamble.h: a reset hands every
chunk back, so a stale read is a heap-use-after-free report) by every compiler
tools/asan_truth.py names, and run: a cell's run is the first build's that
confirms a use-after-free, and clean only when every build's is (#1372). An
UNSAFE cell is a confirmed use-after-free only when its run ends at one: in
ASan's report (`asan:<kind>`), or in the runtime's own stop at a stale read
(`stop:stale`) — a string's bytes are checked against its arena before they
are read (lib/preamble.h, __blitz_live), so where the value read is a string
the program stops first and ASan never sees the read. The stop is read as what
the runtime writes, never as a substring: its report as the last line of
stderr, and its exit status (stale_stop). A SAFE cell must run
clean, and a stop there is a disagreement like any other. A disagreement is a
generator defect, counted and printed; its cell has no verdict, so it is
neither a false negative nor an agreement, and the known list is not compared
for it.

THE GATE (default mode, inside `blz check`). Every cell is compiled once; a
cell is REJECTED when a code of the lifetime family fires, and any other
diagnostic is a generator defect. A rejected cell is compiled again with the
family switched off and must then compile — the program is well-formed apart
from the lifetime checks. The verdict is compared with the derived one: an
UNSAFE cell accepted is a FALSE NEGATIVE, a SAFE cell rejected a FALSE
POSITIVE. Each known disagreement is listed by cell id in
tools/l015_grid.known with the open issue it waits on, or — a safe cell a stated
rule of the checker's model rejects — in tools/l015_scoreboard.rules with that
rule; a disagreement listed in neither, or a listed cell that now agrees
(fixed — take it off the list), fails.

USAGE
  tools/l015_grid.py                 the gate (compile-only, every cell)
  tools/l015_grid.py --full          the gate plus the ASan run of every cell
  tools/l015_grid.py --list          print every cell id and its derived verdict
  tools/l015_grid.py --emit DIR      write every cell's program under DIR
  tools/l015_grid.py --tsv FILE      write one row per cell (with --full: its run's result too)
  tools/l015_grid.py --cell ID       print one cell's program and verdict
  tools/l015_grid.py --infeasible    print the infeasible combinations and why
  tools/l015_grid.py --product       every feasible combination, not the covering
                                     design (R84's census; minutes, not the gate)
  tools/l015_grid.py --fuzz N --seed S   N random programs of seed S instead of the
                                     gate's (research: no known list)
"""

import argparse
import concurrent.futures
import itertools
import os
import re
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asan_truth  # noqa: E402
import l015_domain  # noqa: E402
import l015_soundness  # noqa: E402

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KNOWN = os.path.join(REPO, "tools", "l015_grid.known")
# The safe cells a stated rule of the checker's model rejects (#902, principle
# 1): a false positive listed there is expected, as one tools/l015_grid.known
# lists for an open issue is known.
RULES = os.path.join(REPO, "tools", "l015_scoreboard.rules")

# The codes that answer "does a value outlive its arena?". A cell rejected for
# any of them is a cell the lifetime checker rejected; switched off together,
# what remains must compile.
FAMILY = ["L015", "L018", "L021", "L001", "L001-C", "L019", "L020"]

# ── the axes ────────────────────────────────────────────────────────────────

FREES = [
    "reset", "destroy", "reset-local",
    "defer-destroy-fn", "defer-reset-fn",
    "defer-destroy-block", "defer-reset-block", "with-end",
    "callee", "callee2", "closure-body", "closure-defer",
    "holder", "holder-callee", "loop-this", "loop-next",
]
USES = [
    "read", "field", "index", "return", "error-ret", "error-try",
    "store-field", "store-vec", "store-map", "callee", "closure",
    "fstring", "channel", "match", "compare",
    "kept-field", "kept-vec", "kept-map",
]
# A kept use stores the value into caller memory BEFORE the free, and the
# caller reads it after: the value dangles in memory the caller owns.
KEPT_USES = {"kept-field", "kept-vec", "kept-map"}
VALUES = [
    "string", "ptr", "holder", "vec", "map", "result", "union",
    "alloc", "pipeline", "ptrarith",
]
PATHS = [
    "straight", "if-one", "if-both", "match", "loop", "break",
    "continue", "generic", "import",
]
CONTROLS = ["none", "after", "clone", "other", "pathexit"]

# How each free reaches the arena, and when it runs.
#   point   a statement that frees where it is written
#   exit    a function-scope `defer`: frees at the cell's exit
#   block   a block-scoped free: the block's end
#   loop    a reset in a loop body, observed in this or the next iteration
FREE_SHAPE = {
    "reset": "point", "destroy": "point", "reset-local": "point",
    "callee": "point", "callee2": "point", "closure-body": "point",
    "closure-defer": "point", "holder": "point", "holder-callee": "point",
    "defer-destroy-fn": "exit", "defer-reset-fn": "exit",
    "defer-destroy-block": "block", "defer-reset-block": "block",
    "with-end": "block", "loop-this": "loop", "loop-next": "loop",
}
# Which arena the free kills: the cell's borrowed `scratch` parameter (its
# caller's arena, alive after the cell returns unless freed), an arena the cell
# makes (`sc`, gone at the cell's exit), or a `with arena` block's (`wa`).
LOCAL_FREES = {"destroy", "reset-local", "defer-destroy-fn", "defer-destroy-block"}

# ── values ──────────────────────────────────────────────────────────────────
# Per value: its type; the expression that allocates it in arena A (with the
# statements that finish it); a fallback that lives in `out` or is static; the
# expressions each use reads it through (None: the value has no such form).
#   read   a whole-value read that dereferences arena memory
#   field  a field read whose field lives in the arena
#   index  an element read
#   text   a string whose bytes are in the arena (an Error's text)
#   scal   an i64 read (for `match` / comparison), or a string comparison
VALUE_SPEC = {
    "string": dict(T="string", make='"val".concat({A}, "!")', post=[],
                   fallback='"init"', read="{x}", field=None, index="{x}[0]",
                   text="{x}", cmp='{x}.eq("val!")', mpat='"val!"', mexpr="{x}",
                   copy="{x}.clone(out)", transit=True),
    "pipeline": dict(T="string", make='"p" |> String.concat({A}, "!")', post=[],
                     fallback='"init"', read="{x}", field=None, index="{x}[0]",
                     text="{x}", cmp='{x}.eq("p!")', mpat='"p!"', mexpr="{x}",
                     copy="{x}.clone(out)", transit=True),
    "ptr": dict(T="*Box", make="Box.alloc({A})", post=["{x}.n = 7"],
                fallback="Box.alloc(out)", read="raw({x}[0]).n", field="{x}.n",
                index=None, text=None, cmp="{x}.n == 7", mpat="7", mexpr="{x}.n",
                copy="copy_box(out, {x})", transit=False),
    "alloc": dict(T="*Box", make="alloc Box {{ n: 7 }}", post=[],
                  fallback="Box.alloc(out)", read="raw({x}[0]).n", field="{x}.n",
                  index=None, text=None, cmp="{x}.n == 7", mpat="7", mexpr="{x}.n",
                  copy="copy_box(out, {x})", transit=False),
    "holder": dict(T="Holder", make="Holder {{ p: Box.alloc({A}) }}", post=["{x}.p.n = 7"],
                   fallback="Holder { p: Box.alloc(out) }", read="raw({x}.p[0]).n",
                   field="{x}.p.n", index=None, text=None, cmp="{x}.p.n == 7",
                   mpat="7", mexpr="{x}.p.n", copy="Holder {{ p: copy_box(out, {x}.p) }}",
                   transit=False),
    "vec": dict(T="Vec<i64>", make="Vec.new({A}, 4)", post=["{x}.push(7)"],
                fallback="Vec.filled(out, 1, 0)", read="{x}.at(0) ?? -1", field=None,
                index="{x}[0]", text=None, cmp="{x}[0] == 7", mpat="7", mexpr="{x}[0]",
                copy="copy_vec(out, &{x})", transit=True),
    "map": dict(T="HashMap<string, i64>", make="HashMap.new({A}, 8)", post=['{x}.insert("k", 7)'],
                fallback="HashMap.new(out, 8)", read='{x}.get("k") ?? 0', field=None,
                index=None, text=None, cmp='({x}.get("k") ?? 0) == 7', mpat="7",
                mexpr='{x}.get("k") ?? 0', copy="copy_map(out, &{x})", transit=True),
    "result": dict(T="Result<string>", make='Ok<string>("res".concat({A}, "!"))', post=[],
                   fallback='Ok<string>("init")', read='{x} ?? "none"', field="{x}.value",
                   index="{x}.value[0]", text="{x}.value", cmp='({x} ?? "").eq("res!")',
                   mpat=None, mexpr=None, copy="copy_res(out, {x})", transit=True),
    "union": dict(T="U", make='U.S("u".concat({A}, "!"))', post=[],
                  fallback='U.S("init")', read=None, field="s",
                  index="s[0]", text="s", cmp='s.eq("u!")',
                  # A payload is read where a pattern binds it: the statement of
                  # each of the four reads above stands in this one.
                  bind="if const U.S(s) = {x}", mpat=None, mexpr=None, copy="copy_u(out, {x})", transit=True),
    "ptrarith": dict(T="*u8", make="{P}.data + 1", pre='const {P}: string = "ptr".concat({A}, "!")',
                     post=[], fallback="fallback_ptr(out)", read="raw({x}[0])", field=None,
                     index="raw({x}[1])", text=None, cmp="raw({x}[0]) == 116", mpat="116",
                     mexpr="raw({x}[0])", copy="copy_ptr(out, {x})", transit=False),
}


def read_stmts(value, x):
    """Statements that read value `x` (an expression) through arena memory."""
    s = VALUE_SPEC[value]
    if value == "union":
        return [f"match {x}", "    case U.S(s) => println(s)", "    case U.N(n) => println(n)", "end"]
    return [f"println({s['read'].format(x=x)})"]


# ── the program tree ─────────────────────────────────────────────────────────
# Statements are tuples:
#   ("alloc", arena)        v = MAKE(arena), arena "F" (the freed one) or "out"
#   ("clone",)              v = COPY(out, v)
#   ("free",)               the cell's free, as a statement
#   ("defer_free",)         `defer` + the free (block / function scope)
#   ("use",)                the cell's use of v
#   ("exit",)               return a fallback (the pathexit control)
#   ("print", text)
#   ("if", then, else)      `if flag > 0` — true at run time
#   ("match", arm, other)   `match flag case 1 =>` — arm 1 at run time
#   ("for", n, body)        `for i in 0 .. n`
#   ("ifi", k, body)        `if i == k`
#   ("break",) ("continue",)
#   ("local_arena",)        mut sc = Arena.new(4096)
#   ("defer_destroy_sc",)   defer sc.destroy()
#   ("with", body)          with arena(4096) as wa … end

class Infeasible(Exception):
    pass


def wrap(path, stmts):
    """Place `stmts` at the position PATH names (the free's, or the use's)."""
    if path in ("straight", "generic", "import"):
        return list(stmts)
    if path == "if-one":
        return [("if", list(stmts), [])]
    if path == "if-both":
        return [("if", list(stmts), list(stmts))]
    if path == "match":
        return [("match", list(stmts), [("print", "other")])]
    if path == "loop":
        return [("for", 1, list(stmts))]
    if path == "break":
        return [("for", 3, [("ifi", 1, list(stmts) + [("break",)])])]
    if path == "continue":
        return [("for", 2, [("ifi", 0, list(stmts) + [("continue",)]), ("print", "next")])]
    raise AssertionError(path)


EXITING_USES = {"return", "error-ret"}
# The uses that read a part of the value (its field, index, text or cmp).
BOUND_USES = {"field", "index", "error-ret", "error-try", "fstring", "compare"}


def tree_exits(st, use):
    """Does the tree statement @st always leave its block, as the compiler judges
    it (src/ast_flow.blz AST_always_exits)? An exit, `break`, `continue`, a use
    that returns, an `if` with both branches or a `match` with both arms that
    leave, a `with` whose body leaves; never a `for` (it may run no turn) nor an
    `if` with no else."""
    k = st[0]
    if k in ("exit", "break", "continue"):
        return True
    if k == "use":
        return use in EXITING_USES
    if k == "if":
        return bool(st[1]) and bool(st[2]) and tree_list_exits(st[1], use) and tree_list_exits(st[2], use)
    if k == "match":
        return tree_list_exits(st[1], use) and tree_list_exits(st[2], use)
    if k == "with":
        return tree_list_exits(st[1], use)
    return False


def tree_list_exits(stmts, use):
    return any(tree_exits(s, use) for s in stmts)


def tree_dead_after_exit(stmts, use):
    """Is a statement of @stmts, or of a block inside one, after one that always
    leaves its block?"""
    for i, st in enumerate(stmts):
        if tree_exits(st, use) and i < len(stmts) - 1:
            return True
        for sub in tree_blocks(st):
            if tree_dead_after_exit(sub, use):
                return True
    return False


def tree_blocks(st):
    """The statement lists inside the tree statement @st."""
    k = st[0]
    if k in ("if", "match"):
        return [st[1], st[2]]
    if k in ("for", "ifi"):
        return [st[2]]
    if k == "with":
        return [st[1]]
    return []


STORE_USES = {"store-field", "store-vec", "store-map", "kept-field", "kept-vec", "kept-map"}


def sink_kind(use):
    """'field', 'vec' or 'map' for a use that stores into caller memory."""
    return use.split("-", 1)[1] if use in STORE_USES else None


def use_feasible(use, value):
    s = VALUE_SPEC[value]
    if use == "field" and s["field"] is None:
        raise Infeasible(f"a {value} has no field that lives in the arena")
    if use == "index" and s["index"] is None:
        raise Infeasible(f"a {value} has no element to index")
    if use in ("error-ret", "error-try") and s["text"] is None:
        raise Infeasible(f"a {value} carries no string to be an Error's text")
    if use == "channel" and not s["transit"]:
        raise Infeasible(f"a {value} holds a pointer, which no Channel carries (L007)")
    if use == "fstring" and s["read"] is None and s["field"] is None:
        raise Infeasible(f"a {value} has no scalar or string to interpolate")
    if use == "read" and s["read"] is None:
        raise Infeasible(f"a {value} is read by `match` (the match use)")


def build(free, use, value, path, control):
    """The cell's program tree, or Infeasible with the reason."""
    use_feasible(use, value)
    shape = FREE_SHAPE[free]
    kept = use in KEPT_USES
    # The arena the free kills, and the arena a value of this cell lives in.
    if value == "alloc":
        # `alloc T {}` allocates in the ambient arena: only a `with arena`
        # block has one in a function that also takes `*Arena` (L009).
        if free in LOCAL_FREES:
            raise Infeasible("`alloc T {}` allocates in a `with arena` block's arena, which no local-arena free frees")
        if free in ("holder", "holder-callee"):
            raise Infeasible("a holder of a `with arena` binding reaches GCC as an Arena by value (a separate defect)")
        if free == "defer-reset-fn":
            raise Infeasible("`alloc T {}` needs a `with arena` block, where no function-scope `defer` reaches")
        if control == "other":
            raise Infeasible("`alloc T {}` allocates only in the ambient arena")
    if kept and shape == "exit":
        raise Infeasible("a free at the exit follows every store: this is the store use")
    if free == "loop-next" and kept:
        raise Infeasible("in the next-iteration shape the use precedes the free already: this is the store use")
    farena = "wa" if (value == "alloc" or free == "with-end") else ("sc" if free in LOCAL_FREES else "scratch")
    # For an alloc value, the whole region runs in a `with arena` block (the
    # free's own block, for with-end).
    wrap_with = value == "alloc" and free != "with-end"
    alloc_f = ("alloc", "F")
    alloc_o = ("alloc", "out")
    U = [("use",)]
    first_of = {"none": [alloc_f], "clone": [alloc_f, ("clone",)], "other": [alloc_o],
                "pathexit": [alloc_f], "after": []}

    def arrange(region):
        """The value, the free region and the use, in the order CONTROL and
        the use's timing say: a kept use (a store into caller memory) right
        after the value is made, every other use after the free."""
        if control == "after":
            return region + [alloc_f] + U
        first = first_of[control]
        return first + U + region if kept else first + region + U

    def branch_needed():
        if path not in ("if-one", "if-both", "match", "loop"):
            raise Infeasible("the path-exit control needs a branch or a loop to exit from")

    body = []
    setup = []
    if free in ("destroy", "reset-local"):
        setup.append(("local_arena",))
        if free == "reset-local":
            setup.append(("defer_destroy_sc",))
    if free == "defer-destroy-fn":
        setup += [("local_arena",), ("defer_destroy_sc",)]
    if free == "defer-reset-fn":
        setup.append(("defer_free",))
    if free in ("holder", "holder-callee"):
        setup.append(("holder_setup",))

    if shape == "point":
        if free == "destroy":
            # L004: the local arena is consumed exactly once on every path.
            if path not in ("straight", "if-both", "generic", "import"):
                raise Infeasible("`destroy` on a path that may skip it leaves the arena unconsumed (L004)")
            if control in ("after", "pathexit"):
                raise Infeasible("nothing allocates in an arena after its `destroy`, and every path destroys it")
        if control == "pathexit":
            branch_needed()
            region = wrap(path, [("free",), ("exit",)])
        else:
            region = wrap(path, [("free",)])
        body = arrange(region)
    elif shape == "exit":
        if control in ("after", "pathexit"):
            raise Infeasible("a function-scope `defer` frees at the exit: nothing runs after it, and every path reaches it")
        body = first_of[control] + wrap(path, U)
    elif shape == "block":
        if path == "straight" and free != "with-end":
            raise Infeasible("a block-scoped `defer` needs a block, and a straight-line path has none")
        cpath = path if path not in ("generic", "import") else "if-one"
        if free == "defer-reset-block":
            if control == "pathexit":
                branch_needed()
            blk = [("defer_free",), ("print", "block")] + ([("exit",)] if control == "pathexit" else [])
            body = arrange(wrap(cpath, blk))
        else:
            if control in ("after", "pathexit"):
                raise Infeasible("the arena exists only inside its block: nothing allocates in it after, and a binding "
                                 "declared outside that still points into it at the block's end is rejected by rule "
                                 "(L015), whether or not it is read")
            inner = first_of[control] + (U if kept else []) + [("print", "block")]
            if free == "with-end":
                blk = [("with", inner)]
            else:
                blk = [("local_arena",), ("defer_destroy_sc",)] + inner
            if free == "with-end" and path in ("straight", "generic", "import"):
                container = blk
            else:
                container = wrap(cpath, blk)
            body = container + ([] if kept else U)
    elif shape == "loop":
        if control == "pathexit":
            branch_needed()
        fr = wrap(path, [("free",), ("exit",)] if control == "pathexit" else [("free",)])
        if free == "loop-this":
            body = [("for", 2, arrange(fr))]
        else:
            pre = first_of[control] if control != "after" else [alloc_f]
            # A use that leaves the function leaves on the last turn only, so
            # that the free after it runs on the turn before.
            seen = [("ifi", 1, U)] if use in EXITING_USES else U
            loop_body = seen + fr + ([alloc_f] if control == "after" else [])
            body = pre + [("for", 2, loop_body)]
    if wrap_with:
        body = [("with", body)]
    # A statement that follows one that always leaves its block can never run,
    # and the compiler refuses it (E_UNREACHABLE): no program holds it.
    if tree_dead_after_exit(body, use):
        raise Infeasible("a statement follows one that always leaves its block, so it can never run (E_UNREACHABLE)")
    # The cell's closing return (CellRender.cell_fn: added unless the body's last
    # statement is an exiting use) would follow a body that always leaves.
    last = body[-1] if body else None
    if tree_list_exits(body, use) and not (last and last[0] == "use" and use in EXITING_USES):
        raise Infeasible("the cell's closing return follows a body that always leaves, so it can never run (E_UNREACHABLE)")
    cell = dict(free=free, use=use, value=value, path=path, control=control,
                farena=farena, setup=setup, body=body, with_root=wrap_with)
    # A static check must assume every path; the run takes one. A cell that is
    # unsafe only on a path the run does not take is a verdict no run could
    # confirm, so it is not a cell.
    run, _ = Sim(cell).verdict()
    if run == "SAFE" and derive(cell)[0] == "UNSAFE":
        raise Infeasible("unsafe only on a path the run does not take (another branch, fewer iterations, a `?` "
                         "that succeeds), so no run could confirm the verdict")
    return cell


# ── the abstract interpreter: the derived verdict ───────────────────────────

class Exit(Exception):
    def __init__(self, kind, msg=None):
        self.kind = kind
        self.msg = msg


class Sim:
    """Executes a cell's tree along ONE path, and records every read of
    memory whose arena was freed (reset: a new generation; destroy: dead)
    since the value was taken, inside the cell and in `main` after it returns.

    The path is a sequence of choices, one per branch point a static check
    must treat as open: an `if` / `match` (taken or not), each further
    iteration of a `for` (one more, or stop), an `if i == k` inside a loop, and
    a `?` (the Error leaves, or the call succeeds). A choice past the end of
    `choices` takes its DEFAULT, which is what the program does when it runs
    (flag = 1, every loop to its bound, `bad(…)?` always an Error) — so the
    empty sequence is the run, and paths() enumerates every path."""

    def __init__(self, cell, choices=()):
        self.c = cell
        self.choices = list(choices)
        self.taken = []
        self.gen = {"out": 0, "scratch": 0}
        self.dead = set()
        # Before its first allocation a binding declared at the top holds its
        # fallback, which lives in `out`.
        self.v = ("out", 0)
        self.stale_reads = []
        self.escapes = []
        self.i = None
        self.held = None   # an Error's text held across the exit's frees

    def fa(self):
        return self.c["farena"]

    def choose(self, default):
        k = len(self.taken)
        c = self.choices[k] if k < len(self.choices) else default
        self.taken.append(c)
        return c

    def stale(self, val):
        a, g = val
        return a in self.dead or self.gen.get(a, -1) != g

    def read(self, where):
        if self.stale(self.v):
            self.stale_reads.append(where)

    def do_free(self):
        a = self.fa()
        if self.c["free"] in ("destroy", "defer-destroy-fn", "defer-destroy-block", "with-end"):
            self.kill(a)
        else:
            self.reset(a)

    def rescue(self, a):
        # lib/preamble.h __blitz_err_rescue: a held message in the arena being
        # freed moves into an arena that outlives the function.
        if self.held is not None and self.held[0] == a and not self.stale(self.held):
            self.held = ("out", self.gen["out"])

    def reset(self, a):
        self.rescue(a)
        self.gen[a] = self.gen.get(a, 0) + 1

    def kill(self, a):
        self.rescue(a)
        self.dead.add(a)

    def block(self, stmts, final=None):
        defers = []
        try:
            for st in stmts:
                self.stmt(st, defers)
        finally:
            for d in reversed(defers):
                d()
            if final:
                final()

    def stmt(self, st, defers):
        k = st[0]
        if k == "alloc":
            a = self.fa() if st[1] == "F" else "out"
            if a in self.dead:
                self.stale_reads.append("allocation in a destroyed arena")
            self.v = (a, self.gen.setdefault(a, 0))
        elif k == "clone":
            self.read("clone")
            self.v = ("out", self.gen["out"])
        elif k == "free":
            self.do_free()
        elif k == "defer_free":
            defers.append(self.do_free)
        elif k == "local_arena":
            self.gen["sc"] = 0
            self.dead.discard("sc")
        elif k == "defer_destroy_sc":
            defers.append(lambda: self.kill("sc"))
        elif k == "holder_setup":
            pass
        elif k == "print":
            pass
        elif k == "exit":
            raise Exit("fallback")
        elif k == "if":
            self.block(st[1] if self.choose(True) else st[2])
        elif k == "match":
            self.block(st[1] if self.choose(True) else st[2])
        elif k == "for":
            saved = self.i
            for i in range(st[1]):
                if not self.choose(True):
                    break
                self.i = i
                try:
                    self.block(st[2])
                except LoopBreak:
                    break
                except LoopContinue:
                    continue
            self.i = saved
        elif k == "ifi":
            if self.choose(self.i == st[1]):
                self.block(st[2])
        elif k == "break":
            raise LoopBreak()
        elif k == "continue":
            raise LoopContinue()
        elif k == "with":
            self.gen["wa"] = 0
            self.dead.discard("wa")
            self.block(st[1], final=lambda: self.kill("wa"))
        elif k == "use":
            self.use()
        else:
            raise AssertionError(k)

    def use(self):
        u = self.c["use"]
        if u in STORE_USES:
            self.escapes.append(self.v)          # copied, not read; main reads it
        elif u == "return":
            raise Exit("value", self.v)
        elif u == "error-ret" or (u == "error-try" and self.choose(True)):
            self.held = self.v
            raise Exit("error")
        elif u == "error-try":
            pass                                 # the call succeeded: `?` goes on
        else:
            self.read(u)

    def verdict(self):
        c = self.c
        # The setup runs first and its defers last, around the body.
        defers = []
        for st in c["setup"]:
            self.stmt(st, defers)
        exit_ = None
        try:
            try:
                self.block(c["body"])
            except Exit as e:
                exit_ = e
        finally:
            for d in reversed(defers):
                d()
        # main, after the cell returned.
        if exit_ is not None and exit_.kind == "value":
            if self.stale(exit_.msg):
                self.stale_reads.append("main reads the returned value")
        if exit_ is not None and exit_.kind == "error":
            if self.stale(self.held):
                self.stale_reads.append("main reads the Error's text")
        for e in self.escapes:
            if self.stale(e):
                self.stale_reads.append("main reads the stored value")
        return ("UNSAFE" if self.stale_reads else "SAFE"), self.stale_reads


class LoopBreak(Exception):
    pass


class LoopContinue(Exception):
    pass


def paths(cell, limit=4096):
    """Every path of the cell's tree: (verdict, stale reads, choices)."""
    out = []
    todo = [[]]
    while todo:
        prefix = todo.pop()
        sim = Sim(cell, prefix)
        v, why = sim.verdict()
        out.append((v, why, sim.taken))
        for j in range(len(prefix), len(sim.taken)):
            todo.append(sim.taken[:j] + [not sim.taken[j]])
        if len(out) > limit:
            raise AssertionError(f"{cell_id(cell)}: more than {limit} paths")
    return out


def derive(cell):
    """The derived verdict: UNSAFE when some path reads freed memory. The run
    (the default path) is the first; build() keeps only cells whose run takes
    an unsafe path whenever any path is unsafe, so the run can confirm it."""
    if cell.get("kind") in ("dom", "fuzz"):
        return l015_domain.derive(cell)
    if cell.get("kind") == "hand":
        if cell["value"] == "scratch":
            return "UNSAFE", [f"the {cell['path']} result lives in the arena reset before it is read"]
        return "SAFE", []
    if cell.get("kind") == "part":
        # The part read lives in the arena it was allocated in: the scratch
        # dies at the cell's exit, the caller's arena outlives main's read.
        if cell["value"] == "scratch":
            return "UNSAFE", [f"the {cell['use']} read lives in the scratch the cell destroys"]
        return "SAFE", []
    if cell.get("kind") == "kept":
        if cell["value"] == "scratch":
            return "UNSAFE", [KEPT_WHY[cell["use"]]]
        return "SAFE", []
    if cell.get("kind") == "keepcall":
        if cell["value"] == "scratch":
            return "UNSAFE", [f"the {cell['path']} the {cell['use']} call keeps in the holder is in the arena freed after it, then read"]
        return "SAFE", []
    if cell.get("kind") == "handkeep":
        return handkeep_derive(cell)
    if cell.get("kind") == "amb":
        if cell["value"] == "scratch":
            return "UNSAFE", [f"the {cell['path']} keep of the block's memory is read after the block's {cell['free'][4:]}"]
        return "SAFE", []
    if cell.get("kind") == "pipe":
        if cell["value"] == "scratch":
            if cell["use"] == "free":
                return "UNSAFE", [f"the callee, spelled {cell['path']}, resets the arena a value the function reads after it lives in"]
            return "UNSAFE", [f"the {cell['use']} keep, spelled {cell['path']}, holds memory of the arena the {cell['free'][5:]} frees, read after it"]
        return "SAFE", []
    if cell.get("kind") == "reg":
        return reg_derive(cell)
    if cell.get("kind") == "moved":
        return moved_derive(cell)
    if cell.get("kind") == "clo":
        if cell["value"] == "kept":
            return "UNSAFE", [f"the closure keeps the {cell['use']} the function hands it, in memory {cell['free'][4:]} frees"]
        return "SAFE", []
    if cell.get("kind") == "alias":
        if cell["value"] == "same":
            return "UNSAFE", [ALIAS_WHY[cell["use"]]]
        if cell["value"] in ALIAS_REREADS:
            return "UNSAFE", [ALIAS_WHY[cell["use"]] + ", between two reads of one binding"]
        return "SAFE", []
    if cell.get("kind") == "carry":
        if cell["value"] == "carried":
            return "UNSAFE", [CARRY_WHY[cell["use"]]]
        return "SAFE", []
    ps = paths(cell)
    bad = [p for p in ps if p[0] == "UNSAFE"]
    if bad:
        return "UNSAFE", bad[0][1]
    return "SAFE", []


# ── rendering ────────────────────────────────────────────────────────────────

def fexpr(cell):
    a = cell["farena"]
    return {"scratch": "scratch", "sc": "&sc", "wa": "wa"}[a]


def free_handle(cell):
    a = cell["farena"]
    return {"scratch": "scratch", "sc": "sc", "wa": "wa"}[a]


def free_stmts(cell):
    f = cell["free"]
    h = free_handle(cell)
    arg = fexpr(cell)
    if f in ("reset", "reset-local", "loop-this", "loop-next", "defer-reset-fn", "defer-reset-block"):
        return [f"{h}.reset()"]
    if f in ("destroy", "defer-destroy-fn", "defer-destroy-block"):
        return [f"{h}.destroy()"]
    if f == "callee":
        return [f"wipe({arg})"]
    if f == "callee2":
        return [f"wipe2({arg})"]
    if f == "closure-body":
        return ["println(run(fn(k: i64) -> i64", f"    {h}.reset()", "    return k", "end))"]
    if f == "closure-defer":
        return ["println(run(fn(k: i64) -> i64", f"    defer {h}.reset()", "    return k", "end))"]
    if f == "holder":
        return ["h.arena.reset()"]
    if f == "holder-callee":
        return ["wipe_h(&h)"]
    raise AssertionError(f)


class Render:
    def __init__(self, cell):
        self.c = cell
        self.spec = VALUE_SPEC[cell["value"]]
        self.need = set()
        self.tmp = 0
        self.declared = False

    def T(self):
        return self.spec["T"]

    def ret_type(self):
        if self.c["use"] == "return":
            return self.T()
        # A `pub` cell says how it can fail; a private one's set is read off its body.
        fails = ", LookupError" + (" | TaskError" if self.c["use"] == "channel" else "") if self.c["path"] == "import" else ""
        return f"Result<i64{fails}>"

    def fallback_ret(self):
        if self.c["use"] == "return":
            return f"return {self.spec['fallback']}"
        return "return Ok(1)"

    # Where v is declared: at its first alloc when every other mention of v
    # is in the same statement list after it (or nested in a later statement);
    # otherwise `mut v: T = <fallback>` at the top of the declaring scope.
    def plan_decl(self, stmts):
        def mentions(st):
            k = st[0]
            if k in ("alloc", "clone", "use"):
                return 1
            n = 0
            for part in st[1:]:
                if isinstance(part, list):
                    n += sum(mentions(x) for x in part)
            return n
        allocs = []

        def find(lst):
            for i, st in enumerate(lst):
                if st[0] == "alloc":
                    return lst, i
                for part in st[1:]:
                    if isinstance(part, list):
                        r = find(part)
                        if r:
                            return r
            return None
        r = find(stmts)
        if r is None:
            return None
        lst, i = r
        total = sum(mentions(s) for s in stmts)
        local = sum(mentions(s) for s in lst[i:])
        if total == local and mentions_before(lst, i) == 0:
            # Declared at the alloc. Mutable when anything reassigns it.
            reassign = sum(1 for s in flatten(lst[i + 1:]) if s[0] in ("alloc", "clone"))
            return ("at", id(lst[i]), reassign > 0)
        return ("top",)

    def make_lines(self, arena_expr, target, decl):
        s = self.spec
        lines = []
        mk = s["make"]
        if "pre" in s:
            self.tmp += 1
            p = f"vt{self.tmp}"
            lines.append(s["pre"].format(P=p, A=arena_expr))
            expr = mk.format(P=p, A=arena_expr)
        else:
            expr = mk.format(A=arena_expr)
        if decl is not None:
            # A holder is written through its pointer field, which a `const`
            # protects too (E_ASSIGN_CONST); a Vec and a map are mutated.
            kw = "mut" if (decl or self.c["value"] in ("vec", "map", "holder")) else "const"
            lines.append(f"{kw} {target}: {self.T()} = {expr}")
        else:
            lines.append(f"{target} = {expr}")
        for p in s["post"]:
            lines.append(p.format(x=target))
        return lines

    def use_lines(self):
        lines = self.use_statement()
        if not self.binds():
            return lines
        return [self.spec["bind"].format(x="v")] + ["    " + x for x in lines] + ["end"]

    def binds(self):
        """Does the use read a part of the value that only a pattern binds?"""
        return "bind" in self.spec and self.c["use"] in BOUND_USES

    def use_statement(self):
        u = self.c["use"]
        s = self.spec
        v = "v"
        if u == "read":
            return read_stmts(self.c["value"], v)
        if u == "field":
            return [f"println({s['field'].format(x=v)})"]
        if u == "index":
            return [f"println({s['index'].format(x=v)})"]
        if u == "return":
            return [f"return {v}"]
        if u == "error-ret":
            return [f"return Error(LookupError.NoMatch, {s['text'].format(x=v)})"]
        if u == "error-try":
            self.need.add("bad")
            return [f"const y: i64 = bad({s['text'].format(x=v)})?", "println(y)"]
        if sink_kind(u) == "field":
            return [f"dst.slot = {v}"]
        if sink_kind(u) == "vec":
            return [f"dv.push({v})"]
        if sink_kind(u) == "map":
            return [f'dm.insert("k", {v})']
        if u == "callee":
            self.need.add("peek")
            return [f"peek({v})"]
        if u == "closure":
            self.need.add("run")
            return ["println(run(fn(k: i64) -> i64"] + ["    " + x for x in read_stmts(self.c["value"], v)] + ["    return k", "end))"]
        if u == "fstring":
            e = s["read"] if s["read"] is not None else s["field"]
            return [f'println(f"got {{{e.format(x=v)}}}")']
        if u == "channel":
            self.need.add("channel")
            return [f"mut ch: Channel<{self.T()}> = Channel.new(out, 4)", f"ch.send({v})?",
                    f"const got: {self.T()} = ch.recv(out)?"] + read_stmts(self.c["value"], "got")
        if u == "match":
            if self.c["value"] == "result":
                return [f"match {v}", "    case Ok(s) => println(s)", "    case Error(e) => println(e)", "end"]
            if self.c["value"] == "union":
                return read_stmts("union", v)
            return [f"match {s['mexpr'].format(x=v)}", f'    case {s["mpat"]} => println("m")',
                    '    case _ => println("o")', "end"]
        if u == "compare":
            return [f"if {s['cmp'].format(x=v)} println(\"eq\") end"]
        raise AssertionError(u)

    def stmts(self, lst, ind, decl_plan):
        out = []
        p = "    " * ind
        for st in lst:
            k = st[0]
            if k == "alloc":
                a = fexpr(self.c) if st[1] == "F" else "out"
                if self.c["value"] == "alloc" and st[1] == "F":
                    a = None
                decl = None
                if decl_plan and decl_plan[0] == "at" and decl_plan[1] == id(st) and not self.declared:
                    decl = decl_plan[2]
                    self.declared = True
                out += [p + x for x in self.make_lines(a, "v", decl)]
            elif k == "clone":
                self.need.add("copy")
                out.append(p + "v = " + self.spec["copy"].format(x="v"))
            elif k == "free":
                self.need_free()
                out += [p + x for x in free_stmts(self.c)]
            elif k == "defer_free":
                self.need_free()
                fs = free_stmts(self.c)
                assert len(fs) == 1
                out.append(p + "defer " + fs[0])
            elif k == "use":
                out += [p + x for x in self.use_lines()]
            elif k == "exit":
                out.append(p + self.fallback_ret())
            elif k == "print":
                out.append(p + f'println("{st[1]}")')
            elif k == "if":
                out.append(p + "if flag > 0")
                out += self.stmts(st[1], ind + 1, decl_plan)
                if st[2]:
                    out.append(p + "else")
                    out += self.stmts(st[2], ind + 1, decl_plan)
                out.append(p + "end")
            elif k == "match":
                out.append(p + "match flag")
                out.append(p + "    case 1 =>")
                out += self.stmts(st[1], ind + 2, decl_plan)
                out.append(p + "    case _ =>")
                out += self.stmts(st[2], ind + 2, decl_plan)
                out.append(p + "end")
            elif k == "for":
                out.append(p + f"for i in 0 .. {st[1]}")
                out += self.stmts(st[2], ind + 1, decl_plan)
                out.append(p + "end")
            elif k == "ifi":
                out.append(p + f"if i == {st[1]}")
                out += self.stmts(st[2], ind + 1, decl_plan)
                out.append(p + "end")
            elif k == "break":
                out.append(p + "break")
            elif k == "continue":
                out.append(p + "continue")
            elif k == "local_arena":
                out.append(p + "mut sc = Arena.new(4096)")
            elif k == "defer_destroy_sc":
                out.append(p + "defer sc.destroy()")
            elif k == "holder_setup":
                self.need.add("ah")
                out.append(p + f"const h: Ah = Ah {{ arena: {fexpr(self.c)} }}")
            elif k == "with":
                out.append(p + "with arena(4096) as wa")
                inner_plan = decl_plan
                if self.c["with_root"] and st is self.c["body"][0]:
                    inner_plan = self.plan_decl(st[1])
                    if inner_plan == ("top",):
                        out.append(p + "    " + f"mut v: {self.T()} = {self.spec['fallback']}")
                out += self.stmts(st[1], ind + 1, inner_plan)
                out.append(p + "end")
            else:
                raise AssertionError(k)
        return out

    def need_free(self):
        f = self.c["free"]
        if f in ("callee", "callee2"):
            self.need.add("wipe")
        if f == "callee2":
            self.need.add("wipe2")
        if f in ("closure-body", "closure-defer"):
            self.need.add("run")
        if f == "holder-callee":
            self.need.add("wipe_h")

    def cell_fn(self):
        c = self.c
        params = ["out: *Arena", "scratch: *Arena", "flag: i64"]
        u = c["use"]
        if sink_kind(u) == "field":
            params.append("dst: *SinkV")
            self.need.add("sink")
        elif sink_kind(u) == "vec":
            params.append(f"dv: *Vec<{self.T()}>")
        elif sink_kind(u) == "map":
            params.append(f"dm: *HashMap<string, {self.T()}>")
        generic = c["path"] == "generic"
        if generic:
            params.append("tag: G")
        effects = " performs sync" if u == "channel" else ""
        head = ("generic fn cell<G>(" if generic else "fn cell(") + ", ".join(params) + f") -> {self.ret_type()}{effects}"
        lines = [("pub " if c["path"] == "import" else "") + head]
        body = []
        defers = []
        for st in c["setup"]:
            body += self.stmts([st], 1, None)
        if c["with_root"]:
            plan = None
        else:
            plan = self.plan_decl(c["body"])
            if plan == ("top",):
                body.append(f"    mut v: {self.T()} = {self.spec['fallback']}")
        body += self.stmts(c["body"], 1, plan)
        # The cell ends with a return unless its last statement already is one,
        # which one that stands in a pattern is not.
        last = c["body"][-1] if c["body"] else None
        if self.binds() or not (last and last[0] == "use" and u in EXITING_USES):
            body.append("    " + ("return " + self.spec["fallback"] if u == "return" else "return Ok(0)"))
        if any("fallback_ptr" in x for x in body):
            self.need.add("fallback_ptr")
        return lines + body + ["end"]

    def main_fn(self, flag):
        c = self.c
        u = c["use"]
        T = self.T()
        lines = ["fn main()",
                 "    mut o = Arena.new(4096)", "    defer o.destroy()",
                 "    mut s = Arena.new(4096)", "    defer s.destroy()"]
        args = ["&o", "&s", flag]
        out_fallback = self.spec["fallback"].replace("out", "&o")
        if "fallback_ptr" in out_fallback:
            self.need.add("fallback_ptr")
        if sink_kind(u) == "field":
            lines.append(f"    mut sink: SinkV = SinkV {{ slot: {out_fallback} }}")
            args.append("&sink")
        elif sink_kind(u) == "vec":
            lines.append(f"    mut dv: Vec<{T}> = Vec.new(&o, 4)")
            args.append("&dv")
        elif sink_kind(u) == "map":
            lines.append(f"    mut dm: HashMap<string, {T}> = HashMap.new(&o, 4)")
            args.append("&dm")
        callee = "cell<i64>" if c["path"] == "generic" else "cell"
        if c["path"] == "generic":
            args.append("0")
        call = f"{callee}({', '.join(args)})"
        if u == "return":
            lines.append(f"    const r: {T} = {call}")
            lines += ["    " + x for x in read_stmts(c["value"], "r")]
        else:
            lines.append(f"    const r: Result<i64> = {call}")
            lines += ["    match r", "        case Ok(n) => println(n)", "        case Error(e) => println(e)", "    end"]
        if sink_kind(u) == "field":
            lines.append(f"    const g: {T} = sink.slot")
            lines += ["    " + x for x in read_stmts(c["value"], "g")]
        elif sink_kind(u) == "vec":
            lines += ["    if dv.length > 0", f"        const g: {T} = dv[0]"]
            lines += ["        " + x for x in read_stmts(c["value"], "g")]
            lines.append("    end")
        elif sink_kind(u) == "map":
            lines += ['    match dm.get("k")', "        case Ok(g) =>"]
            lines += ["            " + x for x in read_stmts(c["value"], "g")]
            lines += ["        case Error(e) => println(e)", "    end"]
        lines.append("end")
        return lines

    def support(self, pub):
        P = "pub " if pub else ""
        T = self.T()
        out = []
        val = self.c["value"]
        if val in ("ptr", "alloc", "holder") or "copy" in self.need:
            out += [f"{P}struct Box", "    n: i64", "end", ""]
        if val == "holder":
            out += [f"{P}struct Holder", "    p: *Box", "end", ""]
        if val == "union":
            out += [f"{P}union U", "    S(string)", "    N(i64)", "end", ""]
        if "ah" in self.need or "wipe_h" in self.need:
            out += [f"{P}struct Ah", "    arena: *Arena", "end", ""]
        if "sink" in self.need:
            out += [f"{P}struct SinkV", f"    slot: {T}", "end", ""]
        if "wipe" in self.need or "wipe2" in self.need:
            out += [f"{P}fn wipe(a: *Arena)", "    a.reset()", "end", ""]
        if "wipe2" in self.need:
            out += [f"{P}fn wipe2(a: *Arena)", "    wipe(a)", "end", ""]
        if "wipe_h" in self.need:
            out += [f"{P}fn wipe_h(h: *Ah)", "    h.arena.reset()", "end", ""]
        if "run" in self.need:
            out += [f"{P}fn run(body: fn(i64) -> i64) -> i64", "    return body(1)", "end", ""]
        if "bad" in self.need:
            out += [f"{P}fn bad(s: string) -> Result<i64, LookupError.NoMatch>", "    return Error(LookupError.NoMatch, s)", "end", ""]
        if "peek" in self.need:
            out += [f"{P}fn peek(x: {T})"] + ["    " + x for x in read_stmts(val, "x")] + ["end", ""]
        if "fallback_ptr" in self.need:
            out += [f"{P}fn fallback_ptr(out: *Arena) -> *u8",
                    '    const t: string = "ptr".concat(out, "!")', "    return t.data + 1", "end", ""]
        if "copy" in self.need:
            if val in ("ptr", "alloc", "holder"):
                out += [f"{P}fn copy_box(out: *Arena, x: *Box) -> *Box", "    const c: *Box = Box.alloc(out)",
                        "    c.n = x.n", "    return c", "end", ""]
            if val == "vec":
                out += [f"{P}fn copy_vec(out: *Arena, x: *Vec<i64>) -> Vec<i64>", "    mut c: Vec<i64> = Vec.new(out, 4)",
                        "    for i in 0 .. x.length", "        c.push(x[i])", "    end", "    return c", "end", ""]
            if val == "map":
                out += [f"{P}fn copy_map(out: *Arena, x: *HashMap<string, i64>) -> HashMap<string, i64>",
                        "    mut c: HashMap<string, i64> = HashMap.new(out, 8)",
                        '    c.insert("k", x.get("k") ?? 0)', "    return c", "end", ""]
            if val == "result":
                out += [f"{P}fn copy_res(out: *Arena, x: Result<string>) -> Result<string>",
                        "    if x.ok return Ok(x.value.clone(out)) end", '    return Error(LookupError.NoMatch, "none")', "end", ""]
            if val == "union":
                out += [f"{P}fn copy_u(out: *Arena, x: U) -> U", "    match x",
                        "        case U.S(s) => return U.S(s.clone(out))", "        case U.N(n) => return U.N(n)",
                        "    end", "end", ""]
            if val == "ptrarith":
                out += [f"{P}fn copy_ptr(out: *Arena, p: *u8) -> *u8",
                        '    const t: string = "ptr".concat(out, "!")', "    return t.data + 1", "end", ""]
        return out


def flatten(lst):
    for st in lst:
        yield st
        for part in st[1:]:
            if isinstance(part, list):
                yield from flatten(part)


def mentions_before(lst, i):
    return sum(1 for s in flatten(lst[:i]) if s[0] in ("alloc", "clone", "use"))


def render(cell):
    """{filename: source} for the cell's program; main.blz is the entry."""
    if cell.get("kind") == "part":
        return part_render(cell)
    if cell.get("kind") == "hand":
        return hand_render(cell)
    if cell.get("kind") == "kept":
        return kept_render(cell)
    if cell.get("kind") == "keepcall":
        return keepcall_render(cell)
    if cell.get("kind") == "handkeep":
        return handkeep_render(cell)
    if cell.get("kind") == "amb":
        return amb_render(cell)
    if cell.get("kind") == "clo":
        return clo_render(cell)
    if cell.get("kind") == "reg":
        return reg_render(cell)
    if cell.get("kind") == "pipe":
        return pipe_render(cell)
    if cell.get("kind") == "alias":
        return alias_render(cell)
    if cell.get("kind") == "carry":
        return carry_render(cell)
    if cell.get("kind") == "moved":
        return moved_render(cell)
    if cell.get("kind") in ("dom", "fuzz"):
        return l015_domain.render(cell)
    r = Render(cell)
    imp = cell["path"] == "import"
    fn = r.cell_fn()
    main = r.main_fn("FLAG" if imp else "1")
    sup = r.support(pub=imp)
    conc = ['import "std/concurrency.blz"', ""] if "channel" in r.need else []
    head = f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}\n"
    if imp:
        lib = ["pub const FLAG: i64 = 1", ""] + sup
        return {"main.blz": head + "\n".join(conc + ['import "support.blz"', ""] + fn + [""] + main) + "\n",
                "support.blz": "\n".join(lib) + "\n"}
    return {"main.blz": head + "\n".join(conc + sup + fn + [""] + main) + "\n"}


def cell_id(c):
    if c.get("kind") in ("dom", "fuzz"):
        return l015_domain.cell_id(c)
    return f"{c['free']}.{c['use']}.{c['value']}.{c['path']}.{c['control']}"


# ── the part axis (#258) ─────────────────────────────────────────────────────

PART_READS = ["field", "element", "nested", "callee-keep", "self-store",
              "relay", "relay-callee", "relay-ret"]
# A part READ is a use of its own: a callee keeps it into caller memory, or a
# relay stores it through the holder's pointer to that memory (`h.dst`) — in the
# cell, through a callee, through a pointer a callee hands back.
PART_SELF_USE = ["callee-keep", "relay", "relay-callee", "relay-ret"]
PART_WHICH = ["scratch", "other"]
PART_USES = ["keep", "return"]


def part_cells():
    """Every combination of the part axis a program can hold: a callee that
    keeps the part into caller memory is itself the use."""
    out = []
    for r in PART_READS:
        for w in PART_WHICH:
            for u in PART_USES:
                if r in PART_SELF_USE and u == "return":
                    continue
                out.append(dict(kind="part", free="part", use=r, value=w, path=u, control="none"))
    return out


def part_render(cell):
    r, w, u = cell["use"], cell["value"], cell["path"]
    a = "&sc" if w == "scratch" else "out"
    setup = {
        "field": [f'h.label = "lab".concat({a}, "!")'],
        "element": [f'h.names.push("nm".concat({a}, "!"))'],
        "nested": [f"h.ctx = Named.alloc({a})", f'h.ctx.name = "ctx".concat({a}, "!")'],
        "callee-keep": [f'h.label = "lab".concat({a}, "!")'],
        "relay": [f'h.label = "lab".concat({a}, "!")'],
        "relay-callee": [f'h.label = "lab".concat({a}, "!")'],
        "relay-ret": [f'h.label = "lab".concat({a}, "!")'],
        "self-store": [f"h.ctx = Named.alloc({a})", f'h.ctx.name = "ctx".concat({a}, "!")', "settle(&h)"],
    }[r]
    value = {"field": "h.label", "element": "h.names[0]", "nested": "h.ctx.name",
             "callee-keep": None, "self-store": "h.first", "relay": None,
             "relay-callee": None, "relay-ret": None}[r]
    if r == "callee-keep":
        use = ["stash(keep, &h)"]
    elif r == "relay":
        use = ["h.dst.s = h.label"]
    elif r == "relay-callee":
        use = ["publish(&h)"]
    elif r == "relay-ret":
        use = ["mut d: *Out = pick(&h)", "d.s = h.label"]
    elif u == "keep":
        use = [f"keep.s = {value}"]
    else:
        use = [f"return {value}"]
    ret = " -> string" if u == "return" else ""
    lines = [
        f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}",
        "struct Named",
        "    name: string",
        "end",
        "",
        "struct Out",
        "    s: string",
        "end",
        "",
        "// The holder: its tables in the scratch arena, its other parts wherever",
        "// they are put.",
        "struct Tabled",
        "    tables: Vec<string>",
        "    names: Vec<string>",
        "    ctx: *Named",
        "    label: string",
        "    first: string",
        "    // The caller's memory, reached through the holder.",
        "    dst: *Out",
        "end",
        "",
        "fn stash(keep: *Out, h: *Tabled)",
        "    keep.s = h.label",
        "end",
        "",
        "fn publish(h: *Tabled)",
        "    h.dst.s = h.label",
        "end",
        "",
        "fn pick(h: *Tabled) -> *Out",
        "    return h.dst",
        "end",
        "",
        "fn settle(h: *Tabled)",
        "    h.first = h.ctx.name",
        "end",
        "",
        f"fn cell(out: *Arena, keep: *Out){ret}",
        "    mut sc = Arena.new(4096)",
        "    defer sc.destroy()",
        '    mut h: Tabled = Tabled { tables: Vec.new(&sc, 4), names: Vec.new(&sc, 4), ctx: Named.alloc(&sc), label: "", first: "", dst: keep }',
        '    h.tables.push("t".concat(&sc, "!"))',
    ] + ["    " + x for x in setup + use]
    if u == "keep":
        lines.append('    println(h.tables.length)')
    lines += [
        "end",
        "",
        "fn main()",
        "    mut k = Arena.new(4096)",
        "    defer k.destroy()",
        '    mut o: Out = Out { s: "" }',
    ]
    if u == "return":
        lines.append("    println(cell(&k, &o))")
    else:
        lines += ["    cell(&k, &o)", "    println(o.s)"]
    lines.append("end")
    return {"main.blz": "\n".join(lines) + "\n"}


# ── the kept axis (#511, #514, #471) ────────────────────────────────────────

KEPT_SHAPES = ["handle", "alloc", "read-sibling", "read-length"]
KEPT_WHY = {
    "handle": "the callee keeps the handle of the arena the cell destroys in main's holder",
    "alloc": "the callee keeps memory it allocated in the arena the cell resets in main's holder",
    "read-sibling": "the read follows the holder's elements into the reset arena",
    "read-length": "the read follows the holder's elements into the reset arena",
}


def kept_cells():
    return [dict(kind="kept", free="kept", use=k, value=w, path="none", control="none")
            for k in KEPT_SHAPES for w in ("scratch", "other")]


def kept_render(cell):
    k, w = cell["use"], cell["value"]
    head = [f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}"]
    if k == "handle":
        a = "&work" if w == "scratch" else "keep"
        body = head + [
            "struct W", "    arena: *Arena", "end", "",
            "fn setw(h: *W, a: *Arena)", "    h.arena = a", "end", "",
            "fn cell(h: *W, keep: *Arena)",
            "    mut work = Arena.new(1024)", "    defer work.destroy()",
            f"    setw(h, {a})", '    println("w".concat(&work, "!"))', "end", "",
            "fn main()", "    mut o = Arena.new(1024)", "    defer o.destroy()",
            "    mut h: W = W { arena: &o }", "    cell(&h, &o)",
            '    println("x".concat(h.arena, "!"))', "end"]
    elif k == "alloc":
        a = "walk" if w == "scratch" else "keep"
        body = head + [
            "struct Chk", "    names: Vec<string>", "end", "",
            "fn seed(c: *Chk, name: string, walk: *Arena)",
            '    c.names.push(name.concat(walk, "!"))', "end", "",
            "fn cell(c: *Chk, keep: *Arena, walk: *Arena)",
            f'    seed(c, "x", {a})', "    walk.reset()", "end", "",
            "fn main()", "    mut k = Arena.new(4096)", "    defer k.destroy()",
            "    mut w = Arena.new(4096)", "    defer w.destroy()",
            "    mut c: Chk = Chk { names: Vec.new(&k, 4) }",
            "    cell(&c, &k, &w)", "    println(c.names[0])", "end"]
    else:
        a = "&w" if w == "scratch" else "&k"
        read = {"read-sibling": "c.arena == null", "read-length": "c.names.length"}[k]
        # The scratch cell reads an element too: that one follows the free.
        tail = ["    println(c.names[0])"] if w == "scratch" else []
        body = head + [
            "struct Chk", "    arena: *Arena", "    names: Vec<string>", "end", "",
            "fn main()", "    mut k = Arena.new(4096)", "    defer k.destroy()",
            "    mut w = Arena.new(4096)", "    defer w.destroy()",
            "    mut c: Chk = Chk { arena: &k, names: Vec.new(&k, 4) }",
            f'    c.names.push("y".concat({a}, "!"))', "    w.reset()",
            f"    println({read})"] + tail + ["end"]
    return {"main.blz": "\n".join(body) + "\n"}


# ── the alias axis (#527): the same place by another path ───────────────────
#
# A place has more paths than the one a store was written through: two
# pointer fields that hold one address, a pointer that leads back to the value,
# another binding that points to the object, a copy that shares a buffer or a
# pointee. Each shape here writes arena memory by one path and frees the arena;
# `same` then reads the place by ANOTHER path — a use-after-free L015 must
# reject — and `apart` reads a place no path can make the same one, or replaces
# the value first: safe, and rejected by L015, which reads the value whole
# (tools/l015_scoreboard.rules, `whole-value`). The axis was written for the
# walk by part that #924 removed (R91), which `same` held to its reports.

ALIAS_SHAPES = ["fields", "node", "cycle", "copy", "binder", "between", "buffer", "holders", "pair", "pointee",
                "part", "part-back", "part-string", "recv-keep", "recv-ret", "shadow-arm", "shadow-decl",
                "self", "self-call", "self-view", "self-copy", "self-vec",
                "emit-write", "emit-literal", "emit-callee", "emit-event", "emit-ensure", "emit-contract",
                "emit-show", "emit-derived", "emit-key",
                "op-call", "op-vec", "op-recv", "op-literal", "op-index", "op-pipe", "op-arith"]
ALIAS_WHY = {
    "fields": "two pointer fields of the box hold one address: `b.q.s` is the place `b.p.s` wrote",
    "node": "`q` is `n1.next`: the store through `q` wrote the node `n1.next.s` reads",
    "cycle": "`n.next` points at `n` itself: `n.next.s` is `n.s`",
    "copy": "`c` is a copy of the box made before `b.t` was replaced: it still holds the arena's string",
    "binder": "the `case` binding `r` is another pointer than the `r` declared above it: the store through it replaced nothing `p.t` reads",
    "between": "`other` is the object `out` is: the statement between the two stores copied the arena's string out",
    "buffer": "the two `Vec`s of the holder share one buffer: `c.other[0]` is the element `c.names[0]` wrote",
    "holders": "the two holders point at one object: `y.q.s` is the place `x.p.s` wrote",
    "pair": "both members of the pair hold one address: `pr.b.s` is the place `pr.a.s` wrote",
    "pointee": "the copy `c` points at what `b` points at: `c.p.s` is the place `b.p.s` wrote",
    "part": "`q` is `&d.inner`, a pointer into `d`: the store through it wrote the place `d.inner.s` reads",
    "part-back": "`q` is `&d.inner`: the store into `d.inner.s` wrote the place `q.s` reads",
    "part-string": "`q` is `&d.t`, a pointer to a string member of `d`: the store through it wrote the place `d.t` reads",
    "recv-keep": "`d.keep(&bx)` hands the callee `&d`, which it keeps in `bx.p`: the store through `bx.p` wrote `d`",
    "recv-ret": "`d.me()` hands back `&d`: the store through its result wrote `d`",
    "shadow-arm": "the arm's `s` is a binding of its own: the outer `s` still holds the arena's string after the `match`",
    "shadow-decl": "each branch declares an `s` of its own: the outer `s` still holds the arena's string after the `if`",
    "self": "`h.s = h.s` reads the freed string before the store and stores it back: the part still holds it",
    "self-call": "`h.s = id(h.s)` hands the callee the freed string, and the callee hands it back to the store",
    "self-view": "`h.s = h.s.view(0, 1)` is a view of the freed string's bytes",
    "self-copy": "`q` is a copy of the pointer `p`: `p.s = q.s` reads the place it writes, freed",
    "self-vec": "`h.v = h.v` reads the vector whose buffer was freed and stores it back",
    "emit-write": "the write `p.a = &a` runs `Pin`'s invariant, whose predicate resets the arena `p.a` now points to",
    "emit-literal": "the literal runs `Pin`'s invariant on the value it builds, which resets the arena",
    "emit-callee": "the callee's write runs `Pin`'s invariant through the pointer it is handed, which resets the arena",
    "emit-event": "firing `d.close(&a)` runs its `require`, which resets the arena it is handed",
    "emit-ensure": "firing `d.close(&a)` runs its `ensure`, which resets the arena it is handed",
    "emit-contract": "the call runs the callee's own `require`, which resets the arena it is handed",
    "emit-show": "the f-string calls `Tag_toString`, which resets the arena the tag points to",
    "emit-derived": "the f-string calls the derived `Outer_toString`, which calls `Tag_toString` on its field",
    "emit-key": "the insert hashes the key through `K_hash`, which resets the arena the key points to",
    "op-call": "`second(id(s), freeit(&a))` hands `second` the value `id(s)` made, after the later operand freed it",
    "op-vec": "`secondv(idv(w), freeit(&a))` hands on the vector `idv(w)` made, after the later operand freed its buffer",
    "op-recv": "`id(s).pick(freeit(&a))` hands the method the receiver `id(s)` made, after the argument freed it",
    "op-literal": "`Holder { s: id(s), n: freeit(&a) }` builds its value of what `id(s)` made, after the later field freed it",
    "op-index": "`idv(w)[freeit(&a)]` indexes the vector `idv(w)` made, after the index freed its buffer",
    "op-pipe": "`id(s) |> second(freeit(&a))` pipes the value `id(s)` made into the call, after its argument freed it",
    "op-arith": "`idp(p) + freeit(&a)` is a pointer the left operand made, after the right one freed what it points to",
}
# The operand-order shapes' helpers: a callee that frees the arena it is
# handed, and one that hands back the string it is handed.
OP_FREE = ["fn freeit(x: *Arena) -> i64", "    x.reset()", "    return 0", "end", ""]
OP_ID = ["fn id(x: string) -> string", "    return x", "end", ""]
ALIAS_DECLS = {
    "fields": ["struct Holder", "    s: string", "end", "", "struct Box2", "    p: *Holder", "    q: *Holder", "    t: string", "end"],
    "node": ["struct Node", "    next: *Node", "    s: string", "end"],
    "cycle": ["struct Node", "    next: *Node", "    s: string", "    r: string", "end"],
    "copy": ["struct Box", "    t: string", "    u: string", "end"],
    "binder": ["struct Box", "    t: string", "    u: string", "end"],
    "between": ["struct Holder", "    s: string", "end"],
    "buffer": ["struct Chk", "    names: Vec<string>", "    other: Vec<string>", "    tag: string", "end"],
    "holders": ["struct Holder", "    s: string", "end", "", "struct A", "    p: *Holder", "    t: string", "end", "",
                "struct B", "    q: *Holder", "    u: string", "end"],
    "pair": ["struct Holder", "    s: string", "end", "", "generic struct Trio<T>", "    a: T", "    b: T", "    tag: string", "end"],
    "pointee": ["struct Holder", "    s: string", "end", "", "struct Box", "    p: *Holder", "    t: string", "end"],
    "part": ["struct In", "    s: string", "end", "", "struct Out", "    inner: In", "    t: string", "end"],
    "part-back": ["struct In", "    s: string", "end", "", "struct Out", "    inner: In", "    t: string", "end"],
    "part-string": ["struct In", "    s: string", "end", "", "struct Out", "    inner: In", "    t: string", "end"],
    "recv-keep": ["struct Holder", "    s: string", "end", "", "struct Box", "    p: *Holder", "end", "",
                  "fn Holder_keep(h: *Holder, b: *Box)", "    b.p = h", "end"],
    "recv-ret": ["struct Holder", "    s: string", "end", "", "fn Holder_me(h: *Holder) -> *Holder", "    return h", "end"],
    "shadow-arm": [],
    "shadow-decl": [],
    "self": ["struct Holder", "    s: string", "    t: string", "end"],
    "self-call": ["struct Holder", "    s: string", "    t: string", "end", "", "fn id(x: string) -> string", "    return x", "end"],
    "self-view": ["struct Holder", "    s: string", "    t: string", "end"],
    "self-copy": ["struct Holder", "    s: string", "    t: string", "end"],
    "self-vec": ["struct Holder", "    v: Vec<i64>", "    w: Vec<i64>", "end"],
    "emit-write": ["struct Pin", "    a: *Arena", "    n: i64", "    invariant wipe(a, n)", "end", ""] + ["fn wipe(x: *Arena, n: i64) -> bool", "    if n > 1 x.reset() end", "    return n >= 0", "end"],
    "emit-literal": ["struct Pin", "    a: *Arena", "    n: i64", "    invariant wipe(a, n)", "end", ""] + ["fn wipe(x: *Arena, n: i64) -> bool", "    if n > 1 x.reset() end", "    return n >= 0", "end"],
    "emit-callee": ["struct Pin", "    a: *Arena", "    n: i64", "    invariant wipe(a, n)", "end", ""] + ["fn wipe(x: *Arena, n: i64) -> bool", "    if n > 1 x.reset() end", "    return n >= 0", "end", "",
                    "fn bump(p: *Pin, x: *Arena)", "    p.a = x", "end"],
    "emit-event": ["machine Door", "    state Open", "    state Shut terminal", "    on close(x: *Arena): Open -> Shut", "        require wipe(x)", "    end", "end", "",
                   "fn wipe(x: *Arena) -> bool", "    x.reset()", "    return true", "end"],
    "emit-ensure": ["machine Door", "    state Open", "    state Shut terminal", "    on close(x: *Arena): Open -> Shut", "        ensure wipe(x)", "    end", "end", "",
                    "fn wipe(x: *Arena) -> bool", "    x.reset()", "    return true", "end"],
    "emit-contract": ["fn wipe(x: *Arena) -> bool", "    x.reset()", "    return true", "end", "",
                      "fn f(x: *Arena) -> i64", "    require wipe(x)", "    return 1", "end"],
    "emit-show": ["struct Tag", "    a: *Arena", "end", "", "fn Tag_toString(self: *Tag, arena: *Arena) -> string", "    self.a.reset()", '    return "t"', "end"],
    "emit-derived": ["struct Tag", "    a: *Arena", "end", "", "fn Tag_toString(self: *Tag, arena: *Arena) -> string", "    self.a.reset()", '    return "t"', "end", "",
                     "@derive(Show)", "struct Outer", "    tag: Tag", "end"],
    "emit-key": ["struct K", "    a: *Arena", "    n: i64", "end", "", "fn K_hash(self: *K) -> u64", "    self.a.reset()", "    return 1", "end", "",
                 "fn K_equal(x: *K, y: *K) -> bool", "    return x.n == y.n", "end"],
    "op-call": OP_FREE + OP_ID + ["fn second(x: string, n: i64) -> string", "    return x", "end"],
    "op-vec": OP_FREE + ["fn idv(x: Vec<i64>) -> Vec<i64>", "    return x", "end", "",
                         "fn secondv(x: Vec<i64>, n: i64) -> Vec<i64>", "    return x", "end"],
    "op-recv": OP_FREE + OP_ID + ["fn String_pick(x: string, n: i64) -> string", "    return x", "end"],
    "op-literal": OP_FREE + OP_ID + ["struct Holder", "    s: string", "    n: i64", "end"],
    "op-index": OP_FREE + ["fn idv(x: Vec<i64>) -> Vec<i64>", "    return x", "end"],
    "op-pipe": OP_FREE + OP_ID + ["fn second(x: string, n: i64) -> string", "    return x", "end"],
    "op-arith": OP_FREE + ["struct Box", "    n: i64", "end", "", "fn idp(x: *Box) -> *Box", "    return x", "end"],
}
ALIAS_HEAD = ["    mut a = Arena.new(1024)", "    defer a.destroy()"]
ALIAS_VALUE = '"x".concat(&a, "!")'


# An emitted call's free between two reads of one binding (#1630): the first
# read is a check that dominates the second, so a pass that leaves the second
# check out because "no call lies between them" reads freed memory unstopped.
# `reread` reads a string twice, `reptr` dereferences a pointer twice.
ALIAS_REREADS = ("reread", "reptr")


def alias_cells():
    return ([dict(kind="alias", free="alias", use=k, value=w, path="none", control="none")
             for k in ALIAS_SHAPES for w in ("same", "apart")]
            + [dict(kind="alias", free="alias", use=k, value=w, path="none", control="none")
               for k in ALIAS_SHAPES if k.startswith("emit-") for w in ALIAS_REREADS])


def alias_render(cell):
    k, same = cell["use"], cell["value"] == "same"
    v = ALIAS_VALUE
    sig, call = "fn cell()", ["    cell()"]
    pre = []
    if k == "fields":
        body = ['    mut h: Holder = Holder { s: "h" }', '    mut b: Box2 = Box2 { p: &h, q: &h, t: "t" }',
                f"    b.p.s = {v}", "    a.reset()", "    println(b.q.s)" if same else "    println(b.t)"]
    elif k == "node":
        body = ['    mut n2: Node = Node { next: null, s: "2" }', '    mut n1: Node = Node { next: &n2, s: "1" }',
                "    const q: *Node = n1.next", f"    q.s = {v}", "    a.reset()",
                "    println(n1.next.s)" if same else "    println(n1.s)"]
    elif k == "cycle":
        body = ['    mut n: Node = Node { next: null, s: "n", r: "r" }', "    n.next = &n", f"    n.s = {v}", "    a.reset()",
                "    println(n.next.s)" if same else "    println(n.r)"]
    elif k == "copy":
        body = ['    mut b: Box = Box { t: "t", u: "u" }', f"    b.t = {v}", "    const c: Box = b", '    b.t = "lit"',
                "    a.reset()", "    println(c.t)" if same else "    println(b.t)"]
    elif k == "binder":
        sig, call = "fn cell(o: Result<*Box>)", ['    mut other: Box = Box { t: "o", u: "v" }', "    cell(Ok<*Box>(&other))"]
        arm = "r" if same else "x"
        body = ['    mut b: Box = Box { t: "t", u: "u" }', "    const p: *Box = &b", "    const r: *Box = p", f"    p.t = {v}",
                "    match o", f"        case Ok({arm}) =>", f'            {arm}.t = "lit"', "        case Error(_) =>", "            return", "    end"]
        # The control replaces the string through the copy of the pointer itself.
        body += [] if same else ['    r.t = "lit"']
        body += ["    a.reset()", "    println(p.t)"]
    elif k == "between":
        sig = "fn cell(out: *Holder, other: *Holder, sink: *Holder)"
        call = ['    mut h: Holder = Holder { s: "h" }', '    mut k: Holder = Holder { s: "k" }', "    cell(&h, &h, &k)", "    println(k.s)", "    println(h.s)"]
        body = [f"    out.s = {v}"] + (["    sink.s = other.s"] if same else []) + ['    out.s = "y"']
    elif k == "buffer":
        sig, call = "fn cell(keep: *Arena)", ["    mut k = Arena.new(4096)", "    defer k.destroy()", "    cell(&k)"]
        body = ["    mut vs: Vec<string> = Vec.new(keep, 4)", '    vs.push("n")', '    mut c: Chk = Chk { names: vs, other: vs, tag: "t" }',
                f"    c.names[0] = {v}", "    a.reset()", "    println(c.other[0])" if same else "    println(c.tag)"]
    elif k == "holders":
        body = ['    mut h: Holder = Holder { s: "h" }', '    mut x: A = A { p: &h, t: "t" }', '    mut y: B = B { q: &h, u: "u" }',
                f"    x.p.s = {v}", "    a.reset()", "    println(y.q.s)" if same else "    println(y.u)"]
    elif k == "pair":
        body = ['    mut h: Holder = Holder { s: "h" }', '    mut pr: Trio<*Holder> = Trio<*Holder> { a: &h, b: &h, tag: "t" }',
                f"    pr.a.s = {v}", "    a.reset()", "    println(pr.b.s)" if same else "    println(pr.tag)"]
    elif k == "pointee":
        body = ['    mut h: Holder = Holder { s: "h" }', '    mut b: Box = Box { p: &h, t: "t" }', "    const c: Box = b",
                f"    b.p.s = {v}", "    a.reset()", "    println(c.p.s)" if same else "    println(c.t)"]
    elif k == "part":
        # The control stores the arena's string into another member of `d`.
        body = ['    mut d: Out = Out { inner: In { s: "i" }, t: "t" }', "    const q: *In = &d.inner",
                f"    q.s = {v}" if same else f"    d.t = {v}", "    a.reset()", "    println(d.inner.s)"]
    elif k == "part-back":
        body = ['    mut d: Out = Out { inner: In { s: "i" }, t: "t" }', "    const q: *In = &d.inner",
                f"    d.inner.s = {v}" if same else f"    d.t = {v}", "    a.reset()", "    println(q.s)"]
    elif k == "part-string":
        # The control aims the pointer at the same member of another value.
        body = ['    mut d: Out = Out { inner: In { s: "i" }, t: "t" }', '    mut e: Out = Out { inner: In { s: "e" }, t: "u" }',
                "    const q: *string = &d.t" if same else "    const q: *string = &e.t", f"    raw(q[0]) = {v}", "    a.reset()", "    println(d.t)"]
    elif k == "recv-keep":
        # The control hands the callee the other holder.
        body = ['    mut e: Holder = Holder { s: "e" }', '    mut d: Holder = Holder { s: "d" }', "    mut bx: Box = Box { p: &e }",
                "    d.keep(&bx)" if same else "    e.keep(&bx)", f"    bx.p.s = {v}", "    a.reset()", "    println(d.s)"]
    elif k == "recv-ret":
        body = ['    mut e: Holder = Holder { s: "e" }', '    mut d: Holder = Holder { s: "d" }',
                "    const p: *Holder = d.me()" if same else "    const p: *Holder = e.me()", f"    p.s = {v}", "    a.reset()", "    println(d.s)"]
    elif k == "shadow-arm":
        # The control gives the arena's string to the arm's own `s`, not the outer one.
        sig, call = "fn cell(o: Result<string>)", ['    cell(Ok<string>("o"))']
        body = [f"    const s: string = {v}" if same else '    const s: string = "lit"', "    match o", "        case Ok(s) =>"]
        body += ["            println(s)"] if same else [f"            const t: string = {v}", "            println(t)"]
        body += ["        case Error(_) =>", "            return", "    end", "    a.reset()", "    println(s)"]
    elif k == "shadow-decl":
        sig, call = "fn cell(f: bool)", ["    cell(true)", "    cell(false)"]
        outer, inner = (v, '"lit"') if same else ('"lit"', v)
        body = [f"    const s: string = {outer}", "    if f", f"        const s: string = {inner}", "        println(s)", "    else",
                f"        const s: string = {inner}", "        println(s)", "    end", "    a.reset()", "    println(s)"]
    elif k in ("self", "self-call", "self-view"):
        # The control reads the other part, a literal no free reaches.
        rd = "h.s" if same else "h.t"
        val = {"self": rd, "self-call": f"id({rd})", "self-view": f"{rd}.view(0, 1)"}[k]
        body = ['    mut h: Holder = Holder { s: "h", t: "t" }', f"    h.s = {v}", "    a.reset()", f"    h.s = {val}", "    println(h.s)"]
    elif k == "self-copy":
        body = ['    mut h: Holder = Holder { s: "h", t: "t" }', "    const p: *Holder = &h", "    const q: *Holder = p", f"    p.s = {v}",
                "    a.reset()", "    p.s = q.s" if same else "    p.s = q.t", "    println(p.s)"]
    elif k == "self-vec":
        body = ["    mut k = Arena.new(1024)", "    defer k.destroy()", "    mut h: Holder = Holder { v: Vec.new(&k, 2), w: Vec.new(&k, 2) }",
                "    h.w.push(7)", "    mut x: Vec<i64> = Vec.new(&a, 2)", "    x.push(5)", "    h.v = x", "    a.reset()",
                "    h.v = h.v" if same else "    h.v = h.w", "    println(h.v[0])"]
    elif k.startswith("op-"):
        # The earlier operand's value is the arena's memory, or — in the
        # control — memory of an arena the later operand does not free.
        home = "&a" if same else "&k"
        sv = v if same else '"y".concat(&k, "!")'
        body = ["    mut k = Arena.new(1024)", "    defer k.destroy()"]
        body += {
            "op-call": [f"    const s: string = {sv}", "    println(second(id(s), freeit(&a)))"],
            "op-vec": [f"    mut w: Vec<i64> = Vec.new({home}, 2)", "    w.push(5)", "    println(secondv(idv(w), freeit(&a))[0])"],
            "op-recv": [f"    const s: string = {sv}", "    println(id(s).pick(freeit(&a)))"],
            "op-literal": [f"    const s: string = {sv}", "    const h: Holder = Holder { s: id(s), n: freeit(&a) }", "    println(h.s)"],
            "op-index": [f"    mut w: Vec<i64> = Vec.new({home}, 2)", "    w.push(5)", "    println(idv(w)[freeit(&a)])"],
            "op-pipe": [f"    const s: string = {sv}", "    println(id(s) |> second(freeit(&a)))"],
            "op-arith": [f"    mut p: *Box = Box.alloc({home})", "    p.n = 5", "    const q: *Box = idp(p) + freeit(&a)", "    println(q.n)"],
        }[k]
    elif k.startswith("emit-"):
        # The arena's string is made before the emitted call frees it, and read
        # after — or, in the control, made after the free.
        made = [f"    const s: string = {v}"]
        last = ["    println(s)"]
        reread = cell["value"] in ALIAS_REREADS
        if cell["value"] == "reread":
            made += ["    println(s[0])"]
            last = ["    println(s[0])"]
        elif cell["value"] == "reptr":
            made = ["    mut s: *Cell = Cell.alloc(&a)", "    s.n = 5", "    println(s.n)"]
            last = ["    println(s.n)"]
            pre = ["struct Cell", "    n: i64", "end", ""]
        # An interpolation takes its arena from the cell's caller where the two
        # reads must have no block's end between them: the end of a `with arena`
        # block is a free every pass already sees.
        if reread and k in ("emit-show", "emit-derived"):
            sig = "fn cell() allocs"
        run = {
            "emit-write": ["    mut o = Arena.new(1024)", "    defer o.destroy()", "    mut p: Pin = Pin { a: &o, n: 2 }", "    p.a = &a"],
            "emit-literal": ["    const p: Pin = Pin { a: &a, n: 2 }", "    println(p.n)"],
            "emit-callee": ["    mut o = Arena.new(1024)", "    defer o.destroy()", "    mut p: Pin = Pin { a: &o, n: 2 }", "    bump(&p, &a)"],
            "emit-event": ["    mut d: Door = Door { state: Door.Open }", "    _ = d.close(&a)"],
            "emit-ensure": ["    mut d: Door = Door { state: Door.Open }", "    _ = d.close(&a)"],
            "emit-contract": ["    println(f(&a))"],
            "emit-show": ["    const t: Tag = Tag { a: &a }", "    with arena(1024) as w", '        println(f"{t}")', "    end"],
            "emit-derived": ["    const o: Outer = Outer { tag: Tag { a: &a } }", "    with arena(1024) as w", '        println(f"{o}")', "    end"],
            "emit-key": ["    mut b = Arena.new(1024)", "    defer b.destroy()", "    mut m: HashMap<K, i64> = HashMap.new(&b, 4)",
                         "    m.insert(K { a: &a, n: 1 }, 2)"],
        }[k]
        if reread and k == "emit-show":
            run = ["    const t: Tag = Tag { a: &a }", '    println(f"{t}")']
        if reread and k == "emit-derived":
            run = ["    const o: Outer = Outer { tag: Tag { a: &a } }", '    println(f"{o}")']
        body = (made + run if same or reread else run + made) + last
    else:
        raise ValueError(f"no alias shape {k}")
    src = ([f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}"] + pre + ALIAS_DECLS[k] + ["", sig] + ALIAS_HEAD + body
           + ["end", "", "fn main()"] + call + ["end"])
    return {"main.blz": "\n".join(src) + "\n"}


# ── the carry axis (#612): what a run hands to the next, and out of the body ─
#
# A loop body and a closure literal's body may run again. What a run leaves in a
# binding is what the next run starts with, and what follows the body holds
# what any run left on any way out of it: its end, a `continue`, a `break`, a
# closure's `return` — or the entry, when it never ran. The walk joined those
# ways for its stale marks only; each shape here hands a value on by one of
# them. `carried` reads it after its arena is freed; `apart` replaces it before
# the use, or takes it from an arena the free does not reach.

CARRY_SHAPES = ["next", "escape", "chain", "pointer", "repoint", "pattern", "nested", "closure",
                "break", "break-all", "kept", "continue", "return", "never",
                "callee-keep", "callee-ret", "late-arena"]
CARRY_WHY = {
    "next": "the second run resets the arena and reads what the first run took at its end",
    "escape": "the second run stores into the caller's memory what the first run took in the arena the cell destroys",
    "chain": "the value moves one binding per run: the third run reads what the first took, after two resets",
    "pointer": "the second run copies out of `b.p.r` the arena's string the first run stored there",
    "repoint": "the first run points the box at the caller's holder, and the second stores the arena's string through it",
    "pattern": "the second run stores through the pattern binding what the first run left in `b.t`",
    "nested": "the outer run stores the string, and the inner loop of its next run resets the arena and reads it",
    "closure": "the second call of the closure resets the arena and reads what the first call took",
    "break": "the `break` leaves with the arena's string, before the statement that would have replaced it",
    "break-all": "the body's only way out is a `break` taken right after it took the arena's string",
    "kept": "the store into the caller's memory is made before a `break`, and the caller's arena it points into is reset after the loop",
    "continue": "the `continue` goes round with the arena's string, and the next run resets the arena and reads it",
    "return": "the closure returns with the arena's string, before the statement that would have replaced it",
    "never": "the callee never calls the closure, so the binding still holds the arena's string",
    "callee-keep": "the callee's second run stores into the caller's holder what its first run was handed",
    "callee-ret": "the callee returns what a run of its loop took from the run before",
    "late-arena": "the loop left `q` pointing at the caller's holder, and the arena declared after it is stored through `q`",
}
CARRY_DECLS = {
    "escape": ["struct Holder", "    s: string", "end"],
    "pointer": ["struct Holder", "    s: string", "    r: string", "end", "", "struct Box", "    p: *Holder", "    t: string", "end"],
    "repoint": ["struct Holder", "    s: string", "    r: string", "end", "", "struct Box", "    p: *Holder", "    t: string", "end", "",
                "fn setp(b: *Box, h: *Holder)", "    b.p = h", "end"],
    "pattern": ["struct Box", "    t: string", "    u: string", "end"],
    "nested": ["struct Box", "    t: string", "    u: string", "end"],
    "closure": ["fn twice(f: fn() -> i64) -> i64", "    return f() + f()", "end"],
    "kept": ["struct Holder", "    s: string", "end"],
    "return": ["fn once(f: fn() -> i64) -> i64", "    return f()", "end"],
    "never": ["fn never(f: fn() -> i64) -> i64", "    return 0", "end"],
    "callee-keep": ["struct Holder", "    s: string", "end", "",
                    "fn keep_prev(out: *Holder, v: string, n: i64)", '    mut prev: string = "lit"', "    for i in 0 .. n",
                    "        out.s = prev", "        prev = v", "    end", "end"],
    "callee-ret": ["fn prev_of(v: string, n: i64) -> string", '    mut prev: string = "lit"', '    mut got: string = "lit"',
                   "    for i in 0 .. n", "        got = prev", "        prev = v", "    end", "    return got", "end"],
    "late-arena": ["struct Holder", "    s: string", "end"],
}
CARRY_HEAD = ["    mut a = Arena.new(4096)", "    defer a.destroy()"]
CARRY_VALUE = '"x".concat(&a, "!")'
CARRY_KEPT = '"k".concat(keep, "!")'


def carry_cells():
    return [dict(kind="carry", free="carry", use=k, value=w, path="none", control="none")
            for k in CARRY_SHAPES for w in ("carried", "apart")]


def carry_render(cell):
    """The cell's program: `cell` takes the caller's arena `keep`, a count `n`
    (the run passes 3) and what its shape needs of the caller's memory."""
    k, bad = cell["use"], cell["value"] == "carried"
    v = CARRY_VALUE
    # What a run takes: the arena's string, or one the free does not reach.
    took = v if bad else CARRY_KEPT
    sig, args, after = "fn cell(keep: *Arena, n: i64)", "&k, 3", []
    head = list(CARRY_HEAD)
    holder = ['    mut h: Holder = Holder { s: "h" }']
    if k == "next":
        holder = []
        body = ['    mut s: string = "s"', "    for i in 0 .. n", "        a.reset()"]
        body += ["        println(s)", f"        s = {v}"] if bad else [f"        s = {v}", "        println(s)"]
        body += ["    end"]
    elif k == "escape":
        sig, args, after = "fn cell(out: *Holder, keep: *Arena, n: i64)", "&h, &k, 3", ["    println(h.s)"]
        body = ['    mut t: string = "t"', "    for i in 0 .. n", "        out.s = t", f"        t = {took}", "    end"]
    elif k == "chain":
        holder = []
        body = ['    mut s: string = "s"', '    mut t: string = "t"', "    for i in 0 .. n", "        a.reset()", "        println(t)",
                "        t = s", f"        s = {took}", "    end"]
    elif k == "pointer":
        sig, args, after = "fn cell(out: *Holder, keep: *Arena, n: i64)", "&h, &k, 3", ["    println(h.s)"]
        holder = ['    mut h: Holder = Holder { s: "h", r: "r" }']
        body = ['    mut h0: Holder = Holder { s: "h0", r: "r0" }', '    mut b: Box = Box { p: &h0, t: "t" }', "    for i in 0 .. n",
                "        out.s = b.p.r", f"        b.p.r = {took}", "    end"]
    elif k == "repoint":
        sig, args, after = "fn cell(out: *Holder, keep: *Arena, n: i64)", "&h, &k, 3", ["    println(h.r)"]
        holder = ['    mut h: Holder = Holder { s: "h", r: "r" }']
        body = ['    mut h1: Holder = Holder { s: "h1", r: "r1" }', '    mut b: Box = Box { p: &h1, t: "t" }', "    for i in 0 .. n",
                f"        b.p.r = {v}", "        setp(&b, out)" if bad else "        setp(&b, &h1)", "    end", "    println(b.p.r)"]
    elif k == "pattern":
        sig, args, after = "fn cell(keep: *Arena, n: i64, o: Result<*Box>)", "&k, 3, Ok<*Box>(&ob)", ["    println(ob.u)"]
        holder = ['    mut ob: Box = Box { t: "ot", u: "ou" }']
        body = ['    mut b: Box = Box { t: "t", u: "u" }', "    for i in 0 .. n", "        if const Ok(mb) = o", "            mb.u = b.t",
                "        end", f"        b.t = {took}", "    end"]
    elif k == "nested":
        holder = []
        body = ['    mut b: Box = Box { t: "t", u: "u" }', "    mut pb: *Box = &b", "    for i in 0 .. n", "        for j in 0 .. n",
                "            a.reset()", "            println(pb.t)", "        end", f"        pb.t = {took}", "    end"]
    elif k == "closure":
        sig, holder = "fn cell(keep: *Arena, n: i64) -> i64", []
        inner = ["        println(s)", f"        s = {v}"] if bad else [f"        s = {v}", "        println(s)"]
        body = ['    mut s: string = "s"', "    return twice(fn() -> i64", "        a.reset()"] + inner + ["        return 1", "    end)"]
        args = "&k, 3"
    elif k == "break":
        holder = []
        body = ['    mut s: string = "s"', "    for i in 0 .. n", f"        s = {v}"]
        body += (["        if i == 1", "            break", "        end", '        s = "lit"'] if bad
                 else ["        println(s)", '        s = "lit"', "        if i == 1", "            break", "        end"])
        body += ["    end", "    a.reset()", "    println(s)"]
    elif k == "break-all":
        holder = []
        body = ['    mut s: string = "s"', "    for i in 0 .. n", f"        s = {v}"]
        body += ["        break"] if bad else ["        println(s)", '        s = "lit"', "        break"]
        body += ["    end", "    a.reset()", "    println(s)"]
    elif k == "kept":
        # The arena is the caller's, reset here after the loop: a store that
        # waits for a free, where one into an arena the cell destroys is
        # rejected at the store.
        sig, args, after = "fn cell(out: *Holder, keep: *Arena, work: *Arena, n: i64)", "&h, &k, &w, 3", ["    println(h.s)"]
        head = []
        holder = ["    mut w = Arena.new(4096)", "    defer w.destroy()"] + holder
        kept = '"x".concat(work, "!")' if bad else CARRY_KEPT
        body = ["    for i in 0 .. n", "        if i == 1", f"            out.s = {kept}", "            break", "        end", "    end",
                "    work.reset()"]
    elif k == "continue":
        holder = []
        body = ['    mut s: string = "s"', "    for i in 0 .. n", "        if i == 0", f"            s = {v}"]
        body += ["            continue"] if bad else ["            println(s)", '            s = "lit"', "            continue"]
        body += ["        end", "        a.reset()", "        println(s)", '        s = "lit"', "    end"]
    elif k == "return":
        sig, holder = "fn cell(keep: *Arena, n: i64) -> i64", []
        inner = (["        if n > 1", "            return 1", "        end", '        s = "lit"'] if bad
                 else ["        println(s)", '        s = "lit"', "        if n > 1", "            return 1", "        end"])
        body = ['    mut s: string = "s"', "    const r: i64 = once(fn() -> i64", f"        s = {v}"] + inner + ["        return 2", "    end)",
                "    a.reset()", "    println(s)", "    return r"]
    elif k == "never":
        sig, holder = "fn cell(keep: *Arena, n: i64) -> i64", []
        body = [f"    mut s: string = {v}", "    const r: i64 = never(fn() -> i64", '        s = "lit"', "        return 1", "    end)"]
        # The control replaces the value itself, whether or not the closure ran.
        body += ([] if bad else ['    s = "lit"']) + ["    a.reset()", "    println(s)", "    return r"]
    elif k == "callee-keep":
        sig, args, after = "fn cell(out: *Holder, keep: *Arena, n: i64)", "&h, &k, 3", ["    println(h.s)"]
        body = [f"    keep_prev(out, {took}, n)"]
    elif k == "callee-ret":
        sig, holder = "fn cell(keep: *Arena, n: i64) -> string", []
        body = [f"    return prev_of({took}, n)"]
    else:
        sig, args, after = "fn cell(out: *Holder, keep: *Arena, n: i64)", "&h, &k, 3", ["    println(h.s)"]
        head = []
        body = ['    mut h0: Holder = Holder { s: "h0" }', '    mut h1: Holder = Holder { s: "h1" }', "    mut p: *Holder = &h0",
                "    mut q: *Holder = &h0", "    for i in 0 .. n", "        q = p", "        p = out" if bad else "        p = &h1", "    end"]
        body += CARRY_HEAD + [f"    q.s = {v}", "    println(q.s)"]
    returns = sig.endswith("-> i64") or sig.endswith("-> string")
    call = f"    println(cell({args}))" if returns else f"    cell({args})"
    decls = CARRY_DECLS.get(k, [])
    src = ([f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}"] + decls + ([""] if decls else []) + [sig] + head + body
           + ["end", "", "fn main()", "    mut k = Arena.new(4096)", "    defer k.destroy()"] + holder + [call] + after + ["end"])
    return {"main.blz": "\n".join(src) + "\n"}


# ── the kept-by-call axis (#472, #511) ──────────────────────────────────────

KEEPCALL_DEPTHS = ["direct", "relay", "hold"]
KEEPCALL_PLACES = ["field", "element", "nested"]
KEEPCALL_ORIGINS = ["alloc", "handed"]
KEEPCALL_ARENAS = ["owned", "param", "field"]
# Who frees: the function whose local holder the call keeps the value in, which
# then reads the holder ("holder"), or a function the holder is handed to,
# whose caller reads it ("between").
KEEPCALL_FREERS = ["holder", "between"]
# "scratch": the kept part, in the arena the free reaches; "sibling": another
# part of the holder, which that free does not reach; "other": the kept part,
# in an arena the free does not reach. A sibling read is a cell only where the
# freer reads: a function that leaves memory of an arena it frees in its
# caller's holder is judged at that free, whatever its caller reads later.
KEEPCALL_READS = {"holder": ["scratch", "sibling", "other"], "between": ["scratch", "other"]}


def keepcall_cells():
    return [dict(kind="keepcall", free=f"keepcall-{f}-{k}", use=d, value=r, path=p, control=o)
            for f in KEEPCALL_FREERS for d in KEEPCALL_DEPTHS for p in KEEPCALL_PLACES
            for o in KEEPCALL_ORIGINS for k in KEEPCALL_ARENAS for r in KEEPCALL_READS[f]]


def keepcall_render(cell):
    depth, place, origin, read = cell["use"], cell["path"], cell["control"], cell["value"]
    _, freer, kind = cell["free"].split("-")
    scratch = {"owned": "&w", "param": "walk", "field": "c.walk"}[kind]
    free = {"owned": "w.reset()", "param": "walk.reset()", "field": "c.walk.reset()"}[kind]
    arena = "keep" if read == "other" else scratch
    store = {"field": "c.s = v", "nested": "c.inner.s = v", "element": "c.names.push(v)"}[place]
    kept = {"field": "c.s", "nested": "c.inner.s", "element": "c.names[0]"}[place]
    sibling = {"field": "c.inner.s", "nested": "c.s", "element": "c.names.length"}[place]
    shown = sibling if read == "sibling" else kept
    # What `seed` is handed besides the holder, and the value it keeps.
    if origin == "alloc":
        param, value, arg = "a: *Arena", '"x".concat(a, "!")', arena
    else:
        param, value, arg = "s: string", "s", "s"
    lines = [f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}",
             "struct In", "    s: string", "end", "",
             "struct Chk", "    walk: *Arena", "    s: string", "    inner: In", "    names: Vec<string>", "end", "",
             "struct Tab", "    names: Vec<string>", "end", ""]
    if depth == "direct":
        lines += [f"fn seed(c: *Chk, {param})", f"    const v: string = {value}", f"    {store}", "end", ""]
    elif depth == "relay":
        lines += ["fn put(c: *Chk, v: string)", f"    {store}", "end", "",
                  f"fn seed(c: *Chk, {param})", f"    put(c, {value})", "end", ""]
    else:
        lines += [f"fn seed(c: *Chk, t: *Tab, {param})", f"    t.names.push({value})",
                  "    const v: string = t.names[0]", f"    {store}", "end", ""]
    # The holder holds the handle of the arena the cell frees only when that
    # is how the cell reaches it: a holder of a freed handle is read whole.
    held, main_held = ("walk", "&w") if kind == "field" else ("keep", "&k")
    holder = f'{{ walk: {held}, s: "", inner: In {{ s: "" }}, names: Vec.new(keep, 4) }}'
    if freer == "holder":
        lines += ["fn cell(keep: *Arena, walk: *Arena)"]
    else:
        lines += ["fn cell(c: *Chk, keep: *Arena, walk: *Arena)"]
    if kind == "owned":
        lines += ["    mut w = Arena.new(4096)", "    defer w.destroy()"]
    if freer == "holder":
        lines += [f"    mut c: Chk = Chk {holder}"]
    if depth == "hold":
        lines += ["    mut t: Tab = Tab { names: Vec.new(keep, 4) }"]
    if origin == "handed":
        lines += [f'    const s: string = "y".concat({arena}, "!")']
    c = "&c" if freer == "holder" else "c"
    lines += [f"    seed({c}, {'&t, ' if depth == 'hold' else ''}{arg})", f"    {free}"]
    if freer == "holder":
        lines += [f"    println({shown})"]
    lines += ["end", "", "fn main()", "    mut k = Arena.new(4096)", "    defer k.destroy()",
              "    mut w = Arena.new(4096)", "    defer w.destroy()"]
    if freer == "holder":
        lines += ["    cell(&k, &w)"]
    else:
        lines += [f'    mut c: Chk = Chk {{ walk: {main_held}, s: "", inner: In {{ s: "" }}, names: Vec.new(&k, 4) }}',
                  "    cell(&c, &k, &w)", f"    println({shown})"]
    lines += ["end"]
    return {"main.blz": "\n".join(lines) + "\n"}


# ── the handle-keep axis (#907, #521) ───────────────────────────────────────
#
# An arena's HANDLE carried inside a holder — by value (`h: H`) or through a
# pointer (`h: *H`) — to a callee that stores it into memory the caller owns
# (`o.a = h.a`), and the arena then freed: destroyed as written, or reset with
# its `defer` destroy at the exit. A free written `unkept(...)` is no free of
# the axis: the word answers for the memory a callee allocated through an arena
# operand, and a handle alone is none (E_UNKEPT_NOOP).
# The kept handle is then used — allocated through — inside the function after
# the free, or by its caller after it returned. A handle stays valid through a
# reset, so a use inside after a reset is SAFE; after a destroy, or after the
# function returned (its frame, which holds the `Arena`, is gone), it is
# UNSAFE. Each control (`own`) keeps the handle of the caller's arena, carried
# in the same holder: SAFE whatever is freed.
HANDKEEP_CARRIES = ["value", "pointer"]
HANDKEEP_FREES = ["destroy", "reset"]
HANDKEEP_USES = ["inside", "after"]
HANDKEEP_KEEPS = ["kept", "own"]


def handkeep_cells():
    return [dict(kind="handkeep", free=f"handkeep-{fr}", use=u, value=k, path=c, control="none")
            for c in HANDKEEP_CARRIES for fr in HANDKEEP_FREES for u in HANDKEEP_USES for k in HANDKEEP_KEEPS]


def handkeep_derive(cell):
    free = cell["free"].split("-", 1)[1]
    if cell["value"] == "kept" and (cell["use"] == "after" or free != "reset"):
        return "UNSAFE", [f"the handle of the arena the function {'resets and ' if free == 'reset' else ''}destroys is kept, carried {cell['path'] == 'value' and 'by value' or 'through a pointer'} in a holder, and used {'inside the function' if cell['use'] == 'inside' else 'by its caller'} after it is gone"]
    return "SAFE", []


def handkeep_render(cell):
    free = cell["free"].split("-", 1)[1]
    carry, use, keep = cell["path"], cell["use"], cell["value"]
    field = "a" if keep == "kept" else "b"
    pty, harg = ("H", "h") if carry == "value" else ("*H", "&h")
    lines = [f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}",
             "struct H", "    a: *Arena", "    b: *Arena", "    n: i64", "end", "",
             "struct Out", "    a: *Arena", "end", "",
             f"fn put(o: *Out, h: {pty})", f"    o.a = h.{field}", "end", "",
             "fn fill(o: *Out, m: *Arena)", "    mut s = Arena.new(1024)"]
    if free == "reset":
        lines += ["    defer s.destroy()"]
    lines += ["    const h: H = H { a: &s, b: m, n: 1 }", f"    put(o, {harg})"]
    lines += {"destroy": ["    s.destroy()"], "reset": ["    s.reset()"]}[free]
    if use == "inside":
        lines += ['    const t: string = "x".concat(o.a, "y")', "    println(t)"]
    lines += ["end", "", "fn main()", "    mut m = Arena.new(4096)", "    defer m.destroy()",
              "    mut o: Out = Out { a: &m }", "    fill(&o, &m)"]
    if use == "after":
        lines += ['    const t: string = "x".concat(o.a, "y")', "    println(t)"]
    lines += ["end"]
    return {"main.blz": "\n".join(lines) + "\n"}


# ── the handed-arena axis (#501) ────────────────────────────────────────────

HAND_VIAS = ["field", "returned", "alias", "captured"]
HAND_CALLEES = ["derived", "ffi", "body"]
HAND_WHICH = ["scratch", "other"]


def hand_cells():
    return [dict(kind="hand", free="hand", use=v, value=w, path=c, control="none")
            for v in HAND_VIAS for c in HAND_CALLEES for w in HAND_WHICH]


def hand_render(cell):
    via, which, callee = cell["use"], cell["value"], cell["path"]
    arena = "&work" if which == "scratch" else "&keep"
    a = {"field": "w.arena", "returned": "pick(&w)", "alias": "a", "captured": "a"}[via]
    call = {"derived": f"Note_clone(&n, {a}).title", "ffi": f"String.fromFloat({a}, 1.5)",
            "body": f"made({a})"}[callee]
    lines = [
        f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}",
        "@derive(Clone)",
        "struct Note",
        "    title: string",
        "end",
        "",
        "// A holder of the arena the allocation lands in.",
        "struct W",
        "    arena: *Arena",
        "end",
        "",
        "fn made(a: *Arena) -> string",
        '    return "made".concat(a, "!")',
        "end",
        "",
        "fn pick(w: *W) -> *Arena",
        "    return w.arena",
        "end",
        "",
        "fn run(body: fn(i64) -> i64) -> i64",
        "    return body(1)",
        "end",
        "",
        "fn main()",
        "    mut work = Arena.new(4096)",
        "    defer work.destroy()",
        "    mut keep = Arena.new(4096)",
        "    defer keep.destroy()",
        f"    const w: W = W {{ arena: {arena} }}",
        f"    const a: *Arena = {arena}",
        '    const n: Note = Note { title: "note".concat(&keep, "!") }',
    ]
    if via == "captured":
        lines += ['    mut c: string = ""', "    println(run(fn(k: i64) -> i64", f"        c = {call}",
                  "        return k", "    end))"]
    else:
        lines.append(f"    const c: string = {call}")
    lines += ["    println(w.arena == a)", "    work.reset()", "    println(c)", "end"]
    return {"main.blz": "\n".join(lines) + "\n"}


# ── the ambient axis (#712) ─────────────────────────────────────────────────

AMB_SPELLINGS = ["implicit", "explicit", "named"]
AMB_DEPTHS = ["direct", "relay"]
AMB_FREES = ["end", "reset"]
AMB_WHICH = ["scratch", "other"]
# Who holds the kept memory: a binding of the function that makes the block
# ("local"), or memory its caller owns, handed in ("param"); and where the call
# is made: in the block itself, or in a closure a callee runs there.
AMB_HOLDERS = ["local", "param"]
AMB_SITES = ["direct", "closure"]


def amb_cells():
    return [dict(kind="amb", free=f"amb-{f}", use=sp, value=w, path=d, control=f"{h}-{st}")
            for h in AMB_HOLDERS for f in (AMB_FREES if h == "local" else ["end"]) for sp in AMB_SPELLINGS
            for d in AMB_DEPTHS for w in AMB_WHICH for st in AMB_SITES]


def amb_render(cell):
    free, spelling, which, depth = cell["free"].split("-", 1)[1], cell["use"], cell["value"], cell["path"]
    holder, site = cell["control"].split("-")
    lines = [f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}", "struct Hold", "    s: string", "end", ""]
    if spelling == "implicit":
        lines += ["fn keep_in(h: *Hold) allocs", '    h.s = "x".concat(ambient, "!")', "end", ""]
        if depth == "relay":
            lines += ["fn fill(h: *Hold) allocs", "    keep_in(h)", "end", ""]
    else:
        lines += ["fn keep_in(h: *Hold, a: *Arena)", '    h.s = "x".concat(a, "!")', "end", ""]
        if depth == "relay":
            lines += ["fn fill(h: *Hold, a: *Arena)", "    keep_in(h, a)", "end", ""]
    if site == "closure":
        lines += ["fn each(n: i64, g: fn(i64) -> i64) -> i64", "    mut t: i64 = 0", "    for i in 0 .. n",
                  "        t = t + g(i)", "    end", "    return t", "end", ""]
    callee = "fill" if depth == "relay" else "keep_in"
    o = "o" if holder == "param" else "&o"

    def call(arena, ind):
        if spelling == "implicit":
            c = f"{callee}({o})"
        else:
            c = f"{callee}({o}, {'ambient' if spelling == 'explicit' else arena})"
        if site == "direct":
            return [ind + c]
        return [ind + "each(1, fn(i: i64) -> i64", ind + "    " + c, ind + "    return i", ind + "end)"]
    if holder == "param":
        # The holder is the caller's; the other arena is one that outlives the
        # function: the caller's, as the callee's own ambient or handed in.
        if spelling == "named":
            lines += ["fn cell(o: *Hold, k: *Arena)"]
        else:
            lines += ["fn cell(o: *Hold) allocs"]
        if which == "other":
            lines += call("k", "    ")
        lines += ["    with arena(4096) as a"]
        lines += call("a", "        ") if which == "scratch" else ['        println("inner")']
        lines += ["    end", "end", "", "fn main()", "    mut k = Arena.new(4096)", "    defer k.destroy()"]
        if spelling == "named":
            lines += ['    mut o: Hold = Hold { s: "" }', "    cell(&o, &k)", "    println(o.s)"]
        else:
            # The ambient the callee is handed is a block of main's, which the
            # holder does not outlive.
            lines += ["    with arena(4096) as m", '        mut o: Hold = Hold { s: "" }', "        cell(&o)",
                      "        println(o.s)", "    end"]
        lines += ["end"]
        return {"main.blz": "\n".join(lines) + "\n"}
    lines += ["fn main()", "    with arena(4096) as b"]
    if free == "end":
        # The holder outlives the inner block and not the outer one. The other
        # arena: the call is made in the outer block, which is alive when the
        # inner one ends and the holder is read.
        lines += ['        mut o: Hold = Hold { s: "" }']
        if which == "other":
            lines += call("b", "        ")
        lines += ["        with arena(4096) as a"]
        lines += call("a", "            ") if which == "scratch" else ['            println("inner")']
        lines += ["        end", "        println(o.s)"]
    else:
        # The holder is declared in the block, so the reset is the one free
        # that reaches it. The other: the call is made after the reset.
        lines += ["        with arena(4096) as a", '            mut o: Hold = Hold { s: "" }']
        if which == "scratch":
            lines += call("a", "            ") + ["            a.reset()"]
        else:
            lines += ["            a.reset()"] + call("a", "            ")
        lines += ["            println(o.s)", "        end"]
    lines += ["    end", "end"]
    return {"main.blz": "\n".join(lines) + "\n"}


# ── the closure-keep axis (#697) ────────────────────────────────────────────

CLO_FREES = ["defer", "destroy", "block", "reset"]
CLO_VIAS = ["operand", "binding", "nested", "pipe", "arena", "pointer"]
# "kept": the closure keeps what it is handed in a holder it captures; "other":
# it keeps a copy made in the caller's arena; "read": it only reads it.
CLO_WHICH = ["kept", "other"]
CLO_READ_VIAS = ["operand", "arena"]


def clo_cells():
    out = [dict(kind="clo", free=f"clo-{f}", use=v, value=w, path="straight", control="none")
           for f in CLO_FREES for v in CLO_VIAS for w in CLO_WHICH]
    out += [dict(kind="clo", free=f"clo-{f}", use=v, value="read", path="straight", control="none")
            for f in CLO_FREES for v in CLO_READ_VIAS]
    return out


def clo_render(cell):
    free, via, which = cell["free"].split("-", 1)[1], cell["use"], cell["value"]
    pointer, arena_op = via == "pointer", via == "arena"
    # The closure's parameter type, and what the literal does with it.
    if arena_op:
        ptype = "*Arena"
        keep_stmt = '        tc.names.push("x".concat(v, "!"))' if which in ("kept", "other") else "        tc.n = tc.n + v.footprint()"
    elif pointer:
        ptype = "*Box"
        keep_stmt = "        tc.boxes.push(v)" if which in ("kept", "other") else "        tc.n = tc.n + v.n"
    else:
        ptype = "string"
        keep_stmt = "        tc.names.push(v)" if which in ("kept", "other") else "        tc.n = tc.n + v.length"
    # The arena the function frees, how the value is made in it, and the free.
    a = {"defer": "&own", "destroy": "&own", "block": "ambient", "reset": "a"}[free]
    if arena_op:
        made = a if which != "other" else "keep"
    elif pointer:
        made = f"Box.alloc({a})" if which != "other" else "Box.alloc(keep)"
    else:
        made = f'"q".concat({a}, "r")' if which != "other" else f'"q".concat({a}, "r").clone(keep)'
    if via == "binding" or via == "nested" or pointer:
        pre, arg = [f"    const s = {made}"], "s"
    else:
        pre, arg = [], made
    if via == "pipe":
        callexpr = f"{arg} |> f()"
    elif via == "nested":
        callexpr = "each(1, fn(i: i64) -> i64\n        return f(s)\n    end)"
    else:
        callexpr = f"f({arg})"
    params = "keep: *Arena, a: *Arena, f: fn(" + ptype + ") -> i64"
    body = []
    if free in ("defer", "destroy"):
        body += ["    mut own = Arena.new(1024)"]
        if free == "defer":
            body += ["    defer own.destroy()"]
    ind = "    "
    if free == "block":
        body += ["    mut r: i64 = 0", "    with arena(1024) as w"]
        ind = "        "
    body += [ind + ln for ln in [p.strip() for p in pre]]
    if pointer:
        body += [ind + "s.n = 7"]
    if free == "block":
        body += [ind + "r = " + callexpr.replace("\n", "\n    "), "    end", "    return r"]
    else:
        body += [f"    const r: i64 = {callexpr}"]
        if free == "destroy":
            body += ["    own.destroy()"]
        if free == "reset":
            body += ["    a.reset()"]
        body += ["    return r"]
    lines = [f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}",
             "struct Box", "    n: i64", "end", "",
             "struct Tc", "    names: Vec<string>", "    boxes: Vec<*Box>", "    n: i64", "end", ""]
    if via == "nested":
        lines += ["fn each(n: i64, g: fn(i64) -> i64) -> i64", "    mut t: i64 = 0", "    for i in 0 .. n",
                  "        t = t + g(i)", "    end", "    return t", "end", ""]
    lines += [f"fn hof({params}) -> i64"] + body + ["end", "",
              "fn bound(tc: *Tc, keep: *Arena, a: *Arena)",
              f"    hof(keep, a, fn(v: {ptype}) -> i64", keep_stmt, "        return 0", "    end)", "end", "",
              "fn main()", "    mut k = Arena.new(4096)", "    defer k.destroy()",
              "    mut w = Arena.new(4096)", "    defer w.destroy()",
              "    mut tc: Tc = Tc { names: Vec.new(&k, 4), boxes: Vec.new(&k, 4), n: 0 }",
              "    bound(&tc, &k, &w)"]
    if which == "read":
        lines += ["    println(tc.n)"]
    elif pointer:
        lines += ["    println(tc.boxes[0].n)"]
    else:
        lines += ["    println(tc.names[0])"]
    lines += ["end"]
    return {"main.blz": "\n".join(lines) + "\n"}


# ── the region axis (#736, #737, #738) ────────────────────────────────────

# The literal passed straight; through a function that hands on its closure
# parameter; through one that reads memory of the arena it
# hands down after the call, the inner function reading nothing after it; and
# the same through two forwarding levels.
REG_SHAPES = ["lit", "wrap", "wrapread", "wrap2read"]
# Where the memory the literal is handed lives (or which arena it is): the
# function's `*Arena` parameter reset after the call, an arena of its own, its
# `with arena` block's, the caller's arena nothing frees (the control); and an
# arena the literal captures, which it frees (`captured`).
REG_ORIGINS = ["param", "local", "block", "keep"]
# Handed a string: read it, keep it in the caller's memory, keep it in a
# binding of the caller's frame read after the call, hand it back. Handed the
# arena: read it, allocate in it and keep that, reset it, destroy it.
REG_STR_EFFECTS = ["read", "store", "capture", "return"]
REG_ARENA_EFFECTS = ["aread", "alloc", "free", "destroy"]
REG_CAPTURED_EFFECTS = ["cread", "cfree"]
REG_POSITIONS = ["stmt", "decl", "ret", "cond", "arg", "loop"]
# Where the function's free of its `*Arena` parameter sits against the
# handing: before it and nowhere after (`pre`, so the memory outlives the
# call), at the top of a loop the handing ends (`preloop`), in a `defer`
# registered before it (`defer`), and in a branch after it (`branch`) — the
# last three a free that can follow the handing (#806); and a free before
# it with a `defer`red one registered there (`predefer`), which follows it.
REG_ORDER_ORIGINS = ["pre", "preloop", "defer", "branch", "predefer"]
# The literal reads a string of the arena it captures from the caller, which
# the function frees before calling it (`pre`, `preloop`, `predefer`:
# UNSAFE) or only after (`param`, `defer`, `branch`: SAFE) (#845).
REG_CAPREAD_EFFECTS = ["sread"]


def reg_cells():
    out = []
    effects = REG_STR_EFFECTS + REG_ARENA_EFFECTS
    for sh in REG_SHAPES:
        for o in REG_ORIGINS:
            for e in effects:
                # In a wrapper that reads after the call, the inner function
                # reads nothing: a literal's destroy of an arena it owns is a
                # second destroy and no read of freed memory (the dead-handle
                # rule's question, test_l015_call_region_rejects.blz).
                if sh in ("wrapread", "wrap2read") and e == "destroy" and o in ("local", "block"):
                    continue
                out.append((sh, o, e, "stmt"))
        for e in REG_CAPTURED_EFFECTS:
            out.append((sh, "captured", e, "stmt"))
        if sh in ("wrapread", "wrap2read"):
            continue
        for o in REG_ORDER_ORIGINS:
            for e in effects:
                out.append((sh, o, e, "stmt"))
        for o in ["param"] + REG_ORDER_ORIGINS:
            for e in REG_CAPREAD_EFFECTS:
                out.append((sh, o, e, "stmt"))
        for pos in REG_POSITIONS[1:]:
            for o in ("local", "keep"):
                for e in effects:
                    out.append((sh, o, e, pos))
            for e in REG_CAPTURED_EFFECTS:
                out.append((sh, "captured", e, pos))
    return [dict(kind="reg", free=f"reg-{o}", use=e, value=sh, path=pos, control="none")
            for sh, o, e, pos in out]


def reg_derive(cell):
    origin, effect = cell["free"][4:], cell["use"]
    if effect == "cfree":
        return "UNSAFE", ["the literal resets an arena it captures, which the function reads memory of after calling it"]
    if effect == "sread":
        if origin in ("pre", "preloop", "predefer"):
            return "UNSAFE", ["the function frees the arena a string the literal captures lives in, and then calls the literal, which reads it"]
        return "SAFE", []
    if origin in REG_ORDER_ORIGINS:
        if effect in ("free", "destroy"):
            return "UNSAFE", [f"the literal {'resets' if effect == 'free' else 'destroys'} the arena it is handed, which the function reads memory of after calling it"]
        if effect in ("store", "capture", "alloc") and origin != "pre":
            return "UNSAFE", [f"the literal keeps memory of the function's arena past the call, and a free of it follows the handing ({origin})"]
        return "SAFE", []
    if cell["value"] in ("wrapread", "wrap2read"):
        # The wrapper's value lives in the arena it hands down: `keep` for the
        # `keep` origin, its `a` otherwise.
        if origin == "param":
            return "UNSAFE", ["the inner function resets the wrapper's arena, which the wrapper reads memory of after the call"]
        if origin == "keep" and effect in ("free", "destroy"):
            return "UNSAFE", ["the literal frees the arena the wrapper handed down, which the wrapper reads memory of after the call"]
        if effect == "destroy":
            return "UNSAFE", ["the literal destroys the arena it is handed, which its owner destroys again"]
        if effect in ("store", "capture", "alloc") and origin != "keep":
            return "UNSAFE", [f"the literal keeps memory the function frees ({origin}) past the call, and it is read after"]
        return "SAFE", []
    if effect in ("free", "destroy"):
        return "UNSAFE", [f"the literal {'resets' if effect == 'free' else 'destroys'} the arena it is handed, which the function reads memory of after calling it"]
    if effect in ("store", "capture", "alloc") and origin != "keep":
        return "UNSAFE", [f"the literal keeps memory the function frees ({origin}) past the call, and it is read after"]
    return "SAFE", []


def reg_render(cell):
    origin, effect, shape, pos = cell["free"][4:], cell["use"], cell["value"], cell["path"]
    arena_h = effect in REG_ARENA_EFFECTS
    captured = origin == "captured"
    ret = "string" if effect == "return" else "i64"
    ptype = "i64" if captured else ("*Arena" if arena_h else "string")
    fty = f"fn({ptype}) -> {ret}"
    lit_body = {
        "read": ["tc.n = tc.n + v.length", "return 0"],
        "store": ["tc.names.push(v)", "return 0"],
        "capture": ["last.push(v)", "return 0"],
        "return": ["return v"],
        "aread": ["tc.n = tc.n + v.footprint()", "return 0"],
        "alloc": ['tc.names.push("x".concat(v, "!"))', "return 0"],
        "free": ["v.reset()", "return 0"],
        "destroy": ["v.destroy()", "return 0"],
        "cread": ["tc.n = tc.n + v", "return v"],
        "cfree": ["cw.reset()", "return v"],
        "sread": ['tc.n = tc.n + s.indexOf("r")', "return 0"],
    }[effect]
    # The function: the memory (or the arena) it hands the closure, and its
    # free of it, by origin.
    A = {"param": "a", "local": "&own", "block": "ambient", "keep": "keep", "captured": "a"}.get(origin, "a")
    body = []
    if origin == "local":
        body += ["mut own = Arena.new(1024)", "defer own.destroy()"]
    inner = []
    if shape in ("wrapread", "wrap2read") and (captured or arena_h):
        # The inner function reads nothing after the call: only the wrapper does.
        inner += [f"const r: i64 = f({'1' if captured else A})"]
        res = "r"
    elif captured or arena_h:
        handed = "1" if captured else A
        inner += [f'const s: string = "q".concat({A}, "r")', f"const r: i64 = f({handed})", "println(s)"]
        res = "r"
    elif effect == "return":
        inner += [f'const r: string = f("q".concat({A}, "r"))', "println(r)", "const n: i64 = r.length"]
        res = "n"
    else:
        inner += [f'const r: i64 = f("q".concat({A}, "r"))']
        res = "r"
    if origin == "block":
        body += ["mut out: i64 = 0", "with arena(1024) as b"] + ["    " + ln for ln in inner] + [f"    out = {res}", "end", "return out"]
    elif origin == "pre":
        body += ["a.reset()"] + inner + [f"return {res}"]
    elif origin == "preloop":
        body += ["mut acc: i64 = 0", "for i in 0 .. 2", "    a.reset()"] + ["    " + ln for ln in inner] + [f"    acc = acc + {res}", "end", "return acc"]
    elif origin == "defer":
        body += ["defer a.reset()"] + inner + [f"return {res}"]
    elif origin == "predefer":
        body += ["a.reset()", "defer a.reset()"] + inner + [f"return {res}"]
    elif origin == "branch":
        body += inner + [f"if {res} >= 0", "    a.reset()", "end", f"return {res}"]
    else:
        body += inner
        if origin in ("param", "keep"):
            body += ["a.reset()"]
        body += [f"return {res}"]
    lines = [f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}",
             "struct Tc", "    names: Vec<string>", "    n: i64", "end", "",
             f"fn hof(keep: *Arena, a: *Arena, f: {fty}) -> i64"] + ["    " + ln for ln in body] + ["end", ""]
    callee = "hof"
    if shape == "wrap":
        callee = "outer"
        lines += [f"fn outer(keep: *Arena, a: *Arena, g: {fty}) -> i64",
                  "    return hof(keep, a, g)", "end", ""]
    elif shape in ("wrapread", "wrap2read"):
        callee = "outer"
        down = "hof"
        if shape == "wrap2read":
            down = "mid"
            lines += [f"fn mid(keep: *Arena, a: *Arena, h: {fty}) -> i64",
                      "    return hof(keep, a, h)", "end", ""]
        lines += [f"fn outer(keep: *Arena, a: *Arena, g: {fty}) -> i64",
                  f'    const s0: string = "o".concat({"keep" if origin == "keep" else "a"}, "!")',
                  f"    const r: i64 = {down}(keep, a, g)",
                  "    println(s0)", "    return r", "end", ""]
    lit = [f"fn(v: {ptype}) -> {ret}"] + ["    " + ln for ln in lit_body] + ["end)"]
    a_arg = "&cw" if captured else "a"
    call = [f"{callee}(keep, {a_arg}, " + lit[0]] + lit[1:]
    # A read of the kept string's bytes (its length is in its header).
    after = 'last[0].indexOf("r")' if effect == "capture" else ""
    fb = []
    if effect == "capture":
        fb += ["mut last: Vec<string> = Vec.new(keep, 2)"]
    if captured:
        fb += ["mut cw = Arena.new(1024)", "defer cw.destroy()"]
    if effect == "sread":
        fb += ['const s: string = "s".concat(a, "r")']
    if pos == "stmt":
        fb += call
    elif pos == "loop":
        fb += ["for i in 0 .. 1"] + ["    " + ln for ln in call] + ["end"]
    elif pos == "decl":
        fb += ["const r: i64 = " + call[0]] + call[1:]
    elif pos == "ret":
        tail = f" + {after}" if after else ""
        fb += ["return " + call[0]] + call[1:-1] + [call[-1] + tail]
        after = ""
    elif pos == "cond":
        fb += ["if " + call[0]] + ["    " + ln for ln in call[1:-1]] + ["    " + call[-1] + " > 0", "    tc.n = tc.n + 1", "end"]
    elif pos == "arg":
        fb += ["tc.n = tc.n + " + call[0]] + call[1:]
    if after:
        fb += [f"tc.n = tc.n + {after}"]
    if pos != "ret":
        fb += ["return 0"]
    lines += ["fn bound(tc: *Tc, keep: *Arena, a: *Arena) -> i64"] + ["    " + ln for ln in fb] + ["end", "",
              "fn main()", "    mut k = Arena.new(4096)", "    defer k.destroy()",
              "    mut w = Arena.new(4096)", "    defer w.destroy()",
              "    mut tc: Tc = Tc { names: Vec.new(&k, 4), n: 0 }",
              "    println(bound(&tc, &k, &w))"]
    if effect in ("store", "alloc"):
        lines += ["    println(tc.names[0])"]
    else:
        lines += ["    println(tc.n)"]
    lines += ["end"]
    return {"main.blz": "\n".join(lines) + "\n"}


# ── the pipe axis (#735) ────────────────────────────────────────────────────

# The callee keeps the piped value — in a field, an element, a nested field,
# through another callee, as memory it allocates in the piped arena, as a
# `*T` — or frees the piped arena ("free"), and the function reads a value it
# made there before the call.
PIPE_SHAPES = ["field", "element", "nested", "relay", "arena", "pointer", "free"]
# The call's spelling: prefix with the value in slot 0 / slot 1, a pipeline
# into slot 0 / slot 1, and a pipeline into slot 1 of a namespace call.
PIPE_SPELLINGS = ["direct0", "pipe0", "direct1", "pipe1", "pipens"]
PIPE_FREES = ["defer", "destroy", "block", "reset"]
PIPE_WHICH = ["scratch", "other"]


def pipe_cells():
    return [dict(kind="pipe", free=f"pipe-{f}", use=sh, value=w, path=sp, control="none")
            for f in PIPE_FREES for sh in PIPE_SHAPES for sp in PIPE_SPELLINGS for w in PIPE_WHICH]


def pipe_render(cell):
    free, shape, which, spelling = cell["free"].split("-", 1)[1], cell["use"], cell["value"], cell["path"]
    vty = {"arena": "*Arena", "free": "*Arena", "pointer": "*Box"}.get(shape, "string")
    keep = {"field": "h.s = v", "element": "h.names.push(v)", "nested": "h.inner.s = v",
            "relay": "put2(h, v)", "arena": 'h.s = "x".concat(v, "!")', "pointer": "h.boxes.push(v)",
            "free": "v.reset()"}[shape]
    shown = {"field": "h.s", "element": "h.names[0]", "nested": "h.inner.s", "relay": "h.s",
             "arena": "h.s", "pointer": "h.boxes[0].n", "free": "h.s"}[shape]
    first = spelling in ("direct0", "pipe0")
    name = "Hold_put" if spelling == "pipens" else "put"
    params = f"v: {vty}, h: *Hold" if first else f"h: *Hold, v: {vty}"
    # A `*Arena` is taken to fit any pointer slot ahead of its own (#743), so
    # the arena keep reaches slot 1 past a scalar, which nothing else fits.
    lead = shape in ("arena", "free") and not first
    if lead:
        params = f"n: i64, v: {vty}, h: *Hold"
    # The arena the function frees, and the value made in it (or in the caller's).
    a = {"defer": "&w", "destroy": "&w", "block": "ambient", "reset": "a"}[free]
    src = a if which == "scratch" else "keep"
    made = {"arena": src, "pointer": f"Box.alloc({src})"}.get(shape, f'"q".concat({src}, "r")')
    if shape == "free":
        # The piped value is the arena the callee frees; what is read after
        # the call was made in it (scratch) or in the caller's arena (other).
        made = a
    first_arg = "0, " if lead else "h, "
    rest = "0, h" if lead else "h"
    if spelling == "direct0":
        call = "put(s, h)"
    elif spelling == "direct1":
        call = f"put({first_arg}s{', h' if lead else ''})"
    elif spelling == "pipens":
        call = f"s |> Hold.put({rest})"
    else:
        call = f"s |> put({rest})"
    lines = [f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}",
             "struct Box", "    n: i64", "end", "",
             "struct In", "    s: string", "end", "",
             "struct Hold", "    s: string", "    inner: In", "    names: Vec<string>", "    boxes: Vec<*Box>", "end", ""]
    if shape == "relay":
        lines += ["fn put2(h: *Hold, v: string)", "    h.s = v", "end", ""]
    lines += [f"fn {name}({params})", f"    {keep}", "end", "",
              "fn cell(h: *Hold, keep: *Arena, a: *Arena)"]
    ind = "    "
    if free in ("defer", "destroy"):
        lines += ["    mut w = Arena.new(1024)"]
        if free == "defer":
            lines += ["    defer w.destroy()"]
    if free == "block":
        lines += ["    with arena(1024) as b"]
        ind = "        "
    if shape == "free":
        lines += [ind + f'const t: string = "q".concat({src}, "r")']
    lines += [ind + f"const s = {made}"]
    if shape == "pointer":
        lines += [ind + "s.n = 7"]
    lines += [ind + call]
    if shape == "free":
        lines += [ind + "println(t)"]
    if free == "block":
        lines += ["    end"]
    if free == "destroy":
        lines += ["    w.destroy()"]
    if free == "reset":
        lines += ["    a.reset()"]
    lines += ["end", "", "fn main()", "    mut k = Arena.new(4096)", "    defer k.destroy()",
              "    mut w = Arena.new(4096)", "    defer w.destroy()",
              '    mut h: Hold = Hold { s: "", inner: In { s: "" }, names: Vec.new(&k, 4), boxes: Vec.new(&k, 4) }',
              "    cell(&h, &k, &w)", f"    println({shown})", "end"]
    return {"main.blz": "\n".join(lines) + "\n"}


# ── the covering design ─────────────────────────────────────────────────────

AXES = [FREES, USES, VALUES, PATHS, CONTROLS]


def feasible_all():
    ok = {}
    bad = {}
    for combo in itertools.product(*AXES):
        try:
            ok[combo] = build(*combo)
        except Infeasible as e:
            bad[combo] = str(e)
    return ok, bad


def simplest_path(free, ok, use, value):
    for p in ("straight", "if-one"):
        if (free, use, value, p, "none") in ok:
            return p
    return None


def select(ok):
    chosen = []
    seen = set()

    def take(combo):
        if combo not in seen:
            seen.add(combo)
            chosen.append(combo)
    # The full FREE x USE plane, control none, on the simplest path the free
    # admits, rotating the value so the plane also spreads over VALUE.
    rot = 0
    for f in FREES:
        for u in USES:
            for k in range(len(VALUES)):
                val = VALUES[(rot + k) % len(VALUES)]
                p = simplest_path(f, ok, u, val)
                if p is not None:
                    take((f, u, val, p, "none"))
                    rot += 1
                    break
    # Every feasible pair of axis values, greedily.
    pairs_of = lambda combo: [((i, combo[i]), (j, combo[j])) for i in range(5) for j in range(i + 1, 5)]
    universe = set()
    by_pair = {}
    for combo in ok:
        for pr in pairs_of(combo):
            universe.add(pr)
            by_pair.setdefault(pr, []).append(combo)
    covered = set()
    for combo in chosen:
        covered.update(pairs_of(combo))
    for pr in sorted(universe, key=lambda p: (p[0][0], AXES[p[0][0]].index(p[0][1]), p[1][0], AXES[p[1][0]].index(p[1][1]))):
        if pr in covered:
            continue
        best = None
        best_gain = -1
        for combo in by_pair[pr]:
            g = sum(1 for q in pairs_of(combo) if q not in covered)
            if g > best_gain:
                best, best_gain = combo, g
        take(best)
        covered.update(pairs_of(best))
    return chosen, universe


# The fuzzer's programs the gate runs: a fixed seed, so each id names one
# program forever (l015_domain.fuzz_build). `--fuzz N --seed S` draws others.
FUZZ_SEED = 510
FUZZ_COUNT = 200


# ── the moved-pointer axis (#1436) ──────────────────────────────────────────
# A value holds two Arenas by value (`Two { a: Arena, b: Arena }`), and a pointer
# to one member is moved by a constant onto the other (`p + 1` off `&t.a`,
# `p - 1` off `&t.b`, `&raw(p[1])`), which a reset then frees. The value read
# after it lives in the member the pointer lands on (UNSAFE) or in the one it
# left (SAFE). The holder is a local, a call's result, a `*Two` parameter, a
# field of another value, or a callee does the move: it frees through it
# (`wipe`) or hands the moved pointer back (`moved`).

MOVED_HOLDERS = ["local", "result", "param", "nested", "callee-free", "callee-ret"]
MOVED_SPELLINGS = ["plus", "minus", "index"]
MOVED_WHICH = ["landed", "left"]
MOVED_FROM = {"plus": ("a", "b"), "minus": ("b", "a"), "index": ("a", "b")}


def moved_cells():
    return [dict(kind="moved", free="moved-reset", use=h, value=w, path=sp, control="none")
            for h in MOVED_HOLDERS for sp in MOVED_SPELLINGS for w in MOVED_WHICH]


def moved_derive(cell):
    start, landed = MOVED_FROM[cell["path"]]
    if cell["value"] == "landed":
        return "UNSAFE", [f"the pointer moved off member {start} ({cell['path']}) lands on member {landed}, "
                          f"the arena the value read after its reset lives in ({cell['use']})"]
    return "SAFE", []


def moved_render(cell):
    holder, spelling, which = cell["use"], cell["path"], cell["value"]
    start, landed = MOVED_FROM[spelling]
    src = landed if which == "landed" else start
    move = {"plus": "({} + 1)", "minus": "({} - 1)", "index": "(&raw({}[1]))"}[spelling]
    lines = [f"// l015 grid cell {cell_id(cell)}: derived {derive(cell)[0]}",
             "struct Two", "    a: Arena", "    b: Arena", "end", ""]
    fresh = "Two { a: Arena.new(1024), b: Arena.new(1024) }"
    if holder == "nested":
        lines += ["struct Outer", "    n: i64", "    t: Two", "end", ""]
    if holder == "result":
        lines += ["fn two() -> Two", f"    return {fresh}", "end", ""]
    if holder == "callee-free":
        lines += ["fn wipe(p: *Arena)", f"    {move.format('p')}.reset()", "end", ""]
    if holder == "callee-ret":
        lines += ["fn moved(p: *Arena) -> *Arena", f"    return {move.format('p')}", "end", ""]
    t = "o.t" if holder == "nested" else "t"
    body = [f'    const s: string = "x".concat(&{t}.{src}, "!")']
    if holder == "callee-free":
        body += [f"    wipe(&{t}.{start})"]
    elif holder == "callee-ret":
        body += [f"    moved(&{t}.{start}).reset()"]
    else:
        body += [f"    const pp: *Arena = &{t}.{start}", f"    {move.format('pp')}.reset()"]
    body += ["    println(s)"]
    if holder == "param":
        lines += ["fn cell(t: *Two)"] + body + ["end", ""]
        body = ["    cell(&t)"]
    make = {"result": "    mut t: Two = two()", "nested": f"    mut o: Outer = Outer {{ n: 1, t: {fresh} }}"}.get(holder, f"    mut t: Two = {fresh}")
    lines += ["fn main()", make] + body + [f"    {t}.a.destroy()", f"    {t}.b.destroy()", "end"]
    return {"main.blz": "\n".join(lines) + "\n"}


def cells(fuzz_seed=FUZZ_SEED, fuzz_count=FUZZ_COUNT):
    ok, bad = feasible_all()
    chosen, universe = select(ok)
    dom, _ = l015_domain.dom_cells()
    return ([ok[c] for c in chosen] + part_cells() + hand_cells() + kept_cells() + keepcall_cells() + handkeep_cells() + amb_cells() + clo_cells() + reg_cells() + pipe_cells() + alias_cells() + carry_cells() + moved_cells() + dom
            + l015_domain.fuzz_cells(fuzz_seed, fuzz_count)), ok, bad, universe


# ── running ─────────────────────────────────────────────────────────────────

def compiler():
    # BLITZ_L015_COMPILER names another binary to judge (tools/l015_scoreboard.py
    # sets it); this grid and the fuzzers that import it read it here, once.
    b = os.environ.get("BLITZ_L015_COMPILER")
    if b:
        return b
    b = os.path.join(REPO, "build", "blitzc")
    if not os.access(b, os.X_OK):
        b += ".exe"
    return b


CODE_RE = re.compile(r"^(?:[A-Za-z ]*Error at [^:]*:\d+: )?([A-Z][A-Z0-9_]*(?:-[A-Z]+)?):", re.M)


def codes_of(text):
    return sorted(set(CODE_RE.findall(text)))


def compile_cell(cell, workdir, ablate=None, flags=()):
    d = os.path.join(workdir, cell_id(cell))
    os.makedirs(d, exist_ok=True)
    for name, src in render(cell).items():
        with open(os.path.join(d, name), "w") as fh:
            fh.write(src)
    env = dict(os.environ, BLITZ_HOME=REPO, BLITZ_VERIFY_STRICT="1")
    env.pop("BLITZ_DIAG_LOG", None)
    if ablate:
        env["BLITZ_ABLATE"] = ",".join(ablate)
    else:
        env.pop("BLITZ_ABLATE", None)
    out_c = os.path.join(d, "ablated.c" if ablate else "cell.c")
    p = subprocess.run([compiler(), "run", "main.blz", out_c, *flags], cwd=d, env=env,
                       capture_output=True, text=True, errors="replace", timeout=120)
    text = p.stdout + p.stderr
    return p.returncode, text, codes_of(text), out_c


# What the runtime's stale stops leave of a run (lib/preamble.h, through the
# one stop: __blitz_stopf, __blitz_stop_end): one of these reports as the last
# line of stderr — each `%s` a site or a name the stop fills in — and this exit
# status. Every use of freed memory the runtime catches ends in one of them:
#   a string read after its arena's reset or destroy (__blitz_stale_stop);
#   an operation on an arena after its destroy (__blitz_arena_dead);
#   one through a binding its arena was moved out of (the same stop).
# test/api_test_stale_read.sh, test/api_test_arena_live.sh and
# test/api_test_arena_moved.sh hold run_result to the stops they make, so the
# runtime cannot change one without a test failing.
STALE_STOP_FMTS = (
    "stale: a string read at %s lives in arena memory that was reset or destroyed after the string was made",
    "stale: %s at %s uses %s, which was destroyed at %s",
    "stale: %s at %s uses the binding of %s, which moved out of it at %s",
)
STALE_STOP_FMT = STALE_STOP_FMTS[0]
STALE_STOP_STATUS = 1
STALE_STOP_RES = [re.compile("(.+)".join(re.escape(part) for part in f.split("%s"))) for f in STALE_STOP_FMTS]

# The result of a run the stale-read stop ended (run_result).
STOP_STALE = "stop:stale"


def stale_stop(returncode, stderr):
    """The report of the runtime's stale-read stop when that stop is what
    ended the run: the exit status is the stop's, and the last line of stderr
    is the report, whole. None for a run that ended any other way — another
    stop of the runtime, the report with anything after it, another status."""
    if returncode != STALE_STOP_STATUS or not stderr.endswith("\n"):
        return None
    last = stderr[:-1].rpartition("\n")[2]
    return last if any(r.fullmatch(last) for r in STALE_STOP_RES) else None


def run_result(returncode, stderr):
    """A finished run of a cell's ASan build, read: its result, and the text
    that says so.
      asan:<kind>  ASan reported <kind> (heap-use-after-free, …)
      stop:stale   the runtime's stale-read stop ended it (stale_stop)
      exit:<n>     it ended with status <n> any other way
      clean        it ran to its end"""
    if "AddressSanitizer" in stderr:
        m = re.search(r"AddressSanitizer: ([a-z-]+)", stderr)
        return "asan:" + (m.group(1) if m else "?"), stderr[:1500]
    report = stale_stop(returncode, stderr)
    if report is not None:
        return STOP_STALE, report
    if returncode != 0:
        return f"exit:{returncode}", stderr[-1500:]
    return "clean", ""


def confirms(result):
    """Whether a run's result is the use-after-free an UNSAFE cell predicts,
    seen at run time: ASan's report, or the runtime's stop at the stale read."""
    return result.startswith("asan:") or result == STOP_STALE


def run_problem(expected, result, detail):
    """What a cell's run says against its derived verdict, or "" when the run
    bears the verdict out: an UNSAFE cell's run must end at the use-after-free
    (confirms), a SAFE cell's must be clean."""
    if result == "build-fail":
        return "generator: emitted C does not build: " + detail[:600]
    if expected == "UNSAFE" and not confirms(result):
        return f"generator: UNSAFE but the ASan run was {result}: {detail[:400]}"
    if expected == "SAFE" and result != "clean":
        return f"generator: {expected} but the ASan run was {result}: {detail[:400]}"
    return ""


def reading_self_test():
    """Non-vacuity of the run's reading, as the messages of the cases that
    fail: the stale-read stop is read as one and nothing short of it is, and
    it bears out an UNSAFE verdict and no other."""
    report = STALE_STOP_FMT % "main.blz:7"
    other = "bounds: v[3] (index 3, length 1) at main.blz:7"
    status = STALE_STOP_STATUS
    msgs = []
    for what, returncode, stderr, want in [
        ("the stale-read stop", status, report + "\n", STOP_STALE),
        ("the stop of an operation on a destroyed arena", status,
         STALE_STOP_FMTS[1] % ("a reset", "main.blz:9", "the arena made at main.blz:3", "main.blz:5") + "\n", STOP_STALE),
        ("an operation on an arena never made", status, "arena: a reset at main.blz:9 uses an arena that was never made\n", f"exit:{status}"),
        ("the stale-read stop after a line the program wrote", status, "note\n" + report + "\n", STOP_STALE),
        ("the stop's report under another exit status", status + 1, report + "\n", f"exit:{status + 1}"),
        ("another stop of the runtime", status, other + "\n", f"exit:{status}"),
        ("the stop's report with a line after it", status, report + "\n" + other + "\n", f"exit:{status}"),
        ("the stop's report inside a longer line", status, "error: " + report + "\n", f"exit:{status}"),
        ("the stop's report cut short", status, report[:-1] + "\n", f"exit:{status}"),
        ("an ASan report", 1, "==1==ERROR: AddressSanitizer: heap-use-after-free on address 0x1\n", "asan:heap-use-after-free"),
        ("a run to its end", 0, "", "clean"),
    ]:
        got = run_result(returncode, stderr)[0]
        if got != want:
            msgs.append(f"✗ self-test: {what} was read as {got}, not {want}")
    for expected, result, problem in [
        ("UNSAFE", STOP_STALE, False), ("UNSAFE", "asan:heap-use-after-free", False),
        ("UNSAFE", f"exit:{status}", True), ("UNSAFE", "clean", True),
        ("SAFE", "clean", False), ("SAFE", STOP_STALE, True),
    ]:
        if bool(run_problem(expected, result, "")) != problem:
            msgs.append(f"✗ self-test: a run that was {result} {'was not' if problem else 'was'} "
                        f"reported against a cell derived {expected}")
    return msgs


def asan_cell(cell, workdir, c_file):
    d = os.path.join(workdir, cell_id(cell))
    exes, why = asan_truth.build(c_file, os.path.join(d, "cell_asan"), includes=(os.path.join(REPO, "lib"),))
    if exes is None:
        return "build-fail", why
    kind, (cc, rc, _, err), _ = asan_truth.judge(exes, lambda r: r[1] is not None and confirms(run_result(r[1], r[3])[0]),
                                              lambda r: r[1] is not None and run_result(r[1], r[3])[0] == "clean", d, 60)
    if rc is None:
        return "timeout", cc
    return run_result(rc, err)


def judge(cell, workdir, full, cleanup=False):
    try:
        return judge1(cell, workdir, full)
    finally:
        if cleanup:
            shutil.rmtree(os.path.join(workdir, cell_id(cell)), ignore_errors=True)


def judge1(cell, workdir, full):
    expected, why = derive(cell)
    rc, text, codes, c_file = compile_cell(cell, workdir)
    row = dict(id=cell_id(cell), expected=expected, why="; ".join(why), codes=codes,
               problem="", asan="")
    fam = [c for c in codes if c in FAMILY]
    other = [c for c in codes if c not in FAMILY]
    if rc != 0 and (other or not fam):
        row["problem"] = "generator: rejected for a reason outside the lifetime family: " + text.strip()[:600]
        row["got"] = "?"
        return row
    row["got"] = "REJECT" if rc != 0 else "ACCEPT"
    if rc != 0 or full:
        # EVIDENCE(memint-grid): the program that is run is built with the lifetime checks ablated
        arc, atext, acodes, ac = compile_cell(cell, workdir, ablate=FAMILY)
        if arc != 0:
            row["problem"] = "generator: does not compile with the lifetime family off: " + atext.strip()[:600]
            return row
        c_file = ac
    if full:
        # EVIDENCE(memint-grid): the run is the asan one of the poisoning build
        res, detail = asan_cell(cell, workdir, c_file)
        row["asan"] = res
        row["problem"] = run_problem(expected, res, detail)
    return row


def compare(disagree, known, ids, unjudged=frozenset()):
    """The gate's messages: a disagreement the list does not hold, a listed
    cell whose kind changed, and a listed cell that is gone or now agrees. A
    cell in `unjudged` has no verdict to compare (its row is a problem, printed
    on its own line): it does not disagree, and it does not agree either, so a
    listed one is never told to come off the list."""
    msgs = []
    for cid, kind in sorted(disagree.items()):
        if cid not in known:
            what = {"FN": "false negative (an accepted use-after-free)", "FP": "false positive (a rejected safe program)"}[kind]
            msgs.append(f"✗ {cid}: a {what} not in tools/l015_grid.known" + (" or tools/l015_scoreboard.rules" if kind == "FP" else ""))
        elif known[cid][0] != kind:
            msgs.append(f"✗ {cid}: listed as {known[cid][0]} in tools/l015_grid.known, but it is a {kind}")
    for cid, (kind, issue) in sorted(known.items()):
        if cid not in ids:
            msgs.append(f"✗ tools/l015_grid.known lists {cid}, which is not a cell of the grid")
        elif cid not in disagree and cid not in unjudged:
            where = "tools/l015_scoreboard.rules" if issue.startswith("rule ") else "tools/l015_grid.known"
            why = f"expected by {issue}" if issue.startswith("rule ") else f"waiting on {issue}"
            msgs.append(f"✗ {cid}: listed in {where} as a {kind} {why}, and it now agrees — take it off the list")
    return msgs


def load_known():
    known = {}
    if not os.path.exists(KNOWN):
        return known
    with open(KNOWN) as fh:
        for ln in fh:
            ln = ln.strip()
            if not ln or ln.startswith("#"):
                continue
            parts = ln.split()
            if len(parts) != 3 or parts[1] not in ("FN", "FP") or not re.fullmatch(r"#\d+", parts[2]):
                raise SystemExit(f"l015_grid.known: malformed line: {ln}")
            if parts[0] in known:
                raise SystemExit(f"l015_grid.known: {parts[0]} is listed twice")
            known[parts[0]] = (parts[1], parts[2])
    # A cell a rule rejects is a false positive expected by that rule: never
    # an issue's, and never a false negative (no rule accepts an unsafe cell).
    if os.path.exists(RULES):
        with open(RULES) as fh:
            for ln in fh:
                ln = ln.strip()
                if not ln or ln.startswith("#"):
                    continue
                parts = ln.split()
                if len(parts) != 2 or not re.fullmatch(r"[a-z][a-z0-9-]*", parts[1]):
                    raise SystemExit(f"l015_scoreboard.rules: malformed line: {ln}")
                if parts[0] in known:
                    raise SystemExit(f"{parts[0]} is listed in both l015_grid.known and l015_scoreboard.rules, or twice")
                known[parts[0]] = ("FP", "rule " + parts[1])
    return known


def unowned(known):
    """The failures of the listed cells whose issue is not open: a wrong verdict, and nobody's
    (tools/l015_soundness.py asks). A cell that a rule rejects waits on no issue."""
    return l015_soundness.unowned([(f"✗ tools/l015_grid.known: {cid}", int(issue[1:]), f"the row still excuses the cell's {kind}")
                                   for cid, (kind, issue) in sorted(known.items()) if issue.startswith("#")], "tools/l015_grid.known's rows")[0]


def unowned_self_test():
    """What `unowned` says of a cell of an open issue, a closed one, one that isn't there, and a rule."""
    with l015_soundness.stand_in_gh():
        got = unowned({"open": ("FP", "#1"), "closed": ("FN", "#2"), "gone": ("FP", "#3"), "ruled": ("FP", "rule a-rule")})
    said = [m.split(": ", 1)[1].split(",")[0] for m in got]
    want = ["closed: #2 is CLOSED", "gone: #3 is NOT FOUND"]
    return [] if said == want else [f"✗ self-test: of four listed cells, two of issues that are not open, these fail: {said}"]


def fanout_jobs(cap=None, mb=None):
    """The width of a fan-out: the jobs setting (`cap`, else BLITZ_TEST_JOBS,
    else the cores) lowered to what the memory this process may take holds at
    one worker's measured peak — tools/fanout.sh, the bound every fan-out of
    this tree shares (#708). The jobs setting alone where that cannot run.
    @mb: what one worker holds, measured by the caller, where it is not the
    self-build's peak."""
    env = dict(os.environ)
    if cap is not None:
        env["BLITZ_TEST_JOBS"] = str(cap)
    setting = int(env.get("BLITZ_TEST_JOBS") or os.cpu_count() or 4)  # fanout: the fallback where fanout.sh cannot run
    try:
        out = subprocess.run([os.path.join(os.path.dirname(os.path.abspath(__file__)), "fanout.sh"), "jobs", *([str(mb)] if mb else [])],
                             env=env, capture_output=True, text=True, errors="replace", timeout=300).stdout.strip()
        return max(1, int(out))
    except (OSError, ValueError, subprocess.SubprocessError):
        return setting


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[1])
    ap.add_argument("--full", action="store_true")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--emit")
    ap.add_argument("--tsv")
    ap.add_argument("--cell")
    ap.add_argument("--infeasible", action="store_true")
    ap.add_argument("--jobs", type=int, default=None,
                    help="parallel workers; lowered to what memory holds (tools/fanout.sh)")
    ap.add_argument("--keep", help="keep the work directory here")
    ap.add_argument("--product", action="store_true",
                    help="every feasible combination instead of the covering design (research; not the gate)")
    ap.add_argument("--fuzz", type=int, help="how many random programs (default: the gate's)")
    ap.add_argument("--seed", type=int, help="the random programs' seed (default: the gate's)")
    a = ap.parse_args()
    a.jobs = fanout_jobs(a.jobs)

    research = a.fuzz is not None or a.seed is not None
    grid, ok, bad, universe = cells(FUZZ_SEED if a.seed is None else a.seed,
                                    FUZZ_COUNT if a.fuzz is None else a.fuzz)
    if a.product:
        grid = list(ok.values()) + part_cells() + hand_cells()
    if a.infeasible:
        reasons = {}
        for combo, why in bad.items():
            reasons.setdefault(why, 0)
            reasons[why] += 1
        for why, n in sorted(reasons.items(), key=lambda x: -x[1]):
            print(f"{n:6d}  {why}")
        return 0
    if a.cell:
        hit = [c for c in list(ok.values()) + grid if cell_id(c) == a.cell]
        if not hit:
            print(f"no feasible cell {a.cell}", file=sys.stderr)
            return 2
        v, why = derive(hit[0])
        print(f"derived: {v} {why}")
        for name, src in render(hit[0]).items():
            print(f"--- {name}\n{src}")
        return 0
    if a.list:
        for c in grid:
            print(cell_id(c), derive(c)[0])
        return 0
    if a.emit:
        for c in grid:
            d = os.path.join(a.emit, cell_id(c))
            os.makedirs(d, exist_ok=True)
            for name, src in render(c).items():
                with open(os.path.join(d, name), "w") as fh:
                    fh.write(src)
        print(f"{len(grid)} cells written under {a.emit}")
        return 0

    # Non-vacuity of the derivation: the grid holds both verdicts, and every
    # control kind and every free kind.
    verdicts = [derive(c)[0] for c in grid]
    if "UNSAFE" not in verdicts or "SAFE" not in verdicts:
        print("✗ l015 grid: the derived verdicts are all one kind — the interpreter is not deciding anything", file=sys.stderr)
        return 1
    for kind in ("dom", "fuzz"):
        kv = {derive(c)[0] for c in grid if c.get("kind") == kind}
        if kv and kv != {"UNSAFE", "SAFE"}:
            print(f"✗ l015 grid: the {kind} cells' derived verdicts are all one kind — their execution is not deciding anything", file=sys.stderr)
            return 1
    # Non-vacuity of the run's reading, on every run and before any cell runs:
    # --full counts by it, and no gate runs --full.
    misread = reading_self_test() + unowned_self_test()
    for m in misread:
        print(m)
    if misread:
        return 1

    work = os.path.abspath(a.keep) if a.keep else tempfile.mkdtemp(prefix="l015grid.")
    try:
        os.makedirs(work, exist_ok=True)
        with concurrent.futures.ThreadPoolExecutor(max_workers=a.jobs) as ex:
            # A cell's work goes once its row is made, unless --keep asks for it: with --full each
            # cell leaves its C and an ASan build per compiler, and /tmp is memory.
            # EVIDENCE(memint-grid): with --full each cell is judged by a run
            rows = list(ex.map(lambda c: judge(c, work, a.full, cleanup=not a.keep), grid))
    finally:
        if not a.keep:
            shutil.rmtree(work, ignore_errors=True)

    known = {} if a.product or research else load_known()
    problems = [r for r in rows if r["problem"]]
    fn = [r for r in rows if not r["problem"] and r["expected"] == "UNSAFE" and r["got"] == "ACCEPT"]
    fp = [r for r in rows if not r["problem"] and r["expected"] == "SAFE" and r["got"] == "REJECT"]
    n_unsafe = sum(1 for r in rows if r["expected"] == "UNSAFE")
    n_safe = len(rows) - n_unsafe

    if a.tsv:
        with open(a.tsv, "w") as fh:
            fh.write("cell\tfree\tuse\tvalue\tpath\tcontrol\texpected\tgot\tcodes\tasan\tproblem\n")
            for r, c in zip(rows, grid):
                fh.write("\t".join([r["id"], c["free"], c["use"], c["value"], c["path"], c["control"],
                                    r["expected"], r.get("got", "?"), ",".join(r["codes"]), r["asan"],
                                    r["problem"].replace("\t", " ").replace("\n", " ")[:300]]) + "\n")

    status = 0
    for r in problems:
        print(f"✗ {r['id']}: {r['problem']}")
        status = 1
    disagree = {r["id"]: ("FN" if r in fn else "FP") for r in fn + fp}
    ids = {r["id"] for r in rows}
    # A problem row has no verdict: it is no disagreement of any kind, and
    # the known list is not compared for it.
    unjudged = {r["id"] for r in problems}
    msgs = compare(disagree, known, ids, unjudged) + (unowned(known) if known else [])
    for m in msgs:
        print(m)
    if msgs:
        status = 1
    # Non-vacuity of the comparison, on every run: a disagreement taken off
    # the list, and an agreeing cell put on it, must each be reported — and
    # that same listed cell, once it has no verdict, must not be.
    if not a.product and not research:
        agreeing = sorted(ids - set(disagree) - unjudged)
        if disagree:
            some = sorted(disagree)[0]
            if not compare(disagree, {k: v for k, v in known.items() if k != some}, ids, unjudged):
                print(f"✗ self-test: dropping {some} from the known list was not reported")
                status = 1
        if agreeing:
            cid = agreeing[0]
            listed = dict(known, **{cid: ("FN", "#0")})
            unlisted = {k: v for k, v in known.items() if k != cid}
            if not compare(disagree, listed, ids, unjudged):
                print(f"✗ self-test: listing the agreeing cell {cid} was not reported")
                status = 1
            if compare(disagree, listed, ids, unjudged | {cid}) != compare(disagree, unlisted, ids, unjudged):
                print(f"✗ self-test: the listed cell {cid}, taken as one with no verdict, was still told it agrees")
                status = 1
        for axis, values in zip(("free", "use", "value", "path", "control"), AXES):
            missing = [v for v in values if not any(c[axis] == v for c in grid)]
            if missing:
                print(f"✗ the grid holds no cell with {axis} {', '.join(missing)}")
                status = 1
    if a.full:
        by_asan = sum(1 for r in rows if r["expected"] == "UNSAFE" and r["asan"].startswith("asan:"))
        by_stop = sum(1 for r in rows if r["expected"] == "UNSAFE" and r["asan"] == STOP_STALE)
        print(f"  ASan run: {by_asan + by_stop}/{n_unsafe} UNSAFE cells confirmed "
              f"({by_asan} by an ASan report, {by_stop} by the runtime's stale-read stop), "
              f"{sum(1 for r in rows if r['expected'] == 'SAFE' and r['asan'] == 'clean')}/{n_safe} SAFE cells clean")
    no_verdict = f", no verdict {len(unjudged)} (the generator rows above)" if unjudged else ""
    print(f"  l015 grid: {len(rows)} cells ({n_unsafe} unsafe, {n_safe} safe), "
          f"{len(universe)} axis pairs covered; false negatives {len(fn)}, false positives {len(fp)}"
          f"{no_verdict}, known {len(known)}")
    for kind, what in (("dom", "domain cells"), ("fuzz", "random programs")):
        ks = {cell_id(c) for c in grid if c.get("kind") == kind}
        if ks:
            print(f"    of which {what}: {len(ks)} ({sum(1 for r in rows if r['id'] in ks and r['expected'] == 'UNSAFE')} unsafe), "
                  f"false negatives {sum(1 for r in fn if r['id'] in ks)}, false positives {sum(1 for r in fp if r['id'] in ks)}")
    if status == 0:
        print("✅ every L015 grid cell agrees with its derived verdict or is a listed known disagreement")
    return status


if __name__ == "__main__":
    sys.exit(main())
