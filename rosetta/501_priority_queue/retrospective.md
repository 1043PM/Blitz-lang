# Retrospective — 501 priority queue

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

## Provenance and the promotion decision

Two versions existed before promotion, both passing the same acceptance run:
an architect-written **reference** and a
**fleet** result in which `blz fleet` workers wrote `push`, `pop`, `peek` and
`sort` from the specs in `manifest_heap.json`, around fixed scaffolding.

| Function | Fleet | Reference | Canonical |
|---|---|---|---|
| `pop`, `peek` | identical to the reference | — | either |
| `push` | the same sift-up, with the swap inside an `if … else break` | early `break`, swap after | equivalent; the reference's guard-first shape reads as the invariant ("stop when the parent is already <= the child") |
| `sort` | pops into a result inside a loop that inspects each `Result` by hand: `if popped.ok … else return Error("failed to pop element from heap")` | propagates with `?` | **reference** — the hand-rolled branch is the form CLAUDE.md names as anti-canonical, and it REPLACES the real error (pop's own message) with an invented one |

The reference was promoted. Neither version ignored the invariant the exercise
exists to exploit — this is the shape to watch for (a linear
scan that passes acceptance), and both `peek`s read index 0 instead of searching.

## What promotion changed, and why

- **The stdlib does the array bookkeeping.** The reference shrank the vector by
  assigning `h.items.length = h.items.length - 1` and swapped through a
  temporary three times. `Vec` has `pop` and `swap` — `pop` answers an empty
  vector with an Error, `swap` requires both indices in range — so the rewrite
  states each step once and inherits their checks.
- **A stale workaround is gone.** The reference's driver avoided `??` on a
  `Result<Vec<i64>>` because it once reached GCC as a type error. That defect
  was fixed since; the driver now unwraps with `?` and inspects the empty-pop
  error with `match`.
- **Methods on `Heap`**, called with the receiver form (`h.push(x)`), and a
  header that no longer promises a scheduler the file never had.

## Architecture

The invariant is stated once, above the struct, and every operation is written
against it: push repairs upward, pop repairs downward, peek reads index 0.
`sort` uses nothing but push and pop, so it is the program's own test of their
agreement. `pop` and `peek` answer an empty heap with an Error rather than a
sentinel value. They carried `require` clauses until a violated precondition
became a stop: an empty heap is how a drain ends, an input the
caller expects rather than a defect, so it is the explicit `if` the value forms
`Vec_pop` and `Vec_last` use.

## Against the four criteria

- **Functional completeness** — all four operations, plus the empty case.
- **Engineering quality** — no search anywhere; array bookkeeping delegated to
  contract-carrying stdlib operations; every failure of an operation
  propagated; a `Vec`'s `push` stands bare, as its one Error is an arena budget.
- **Documentation and explainability** — the invariant is written once and each
  operation's `@doc` rationale says how it preserves it.
- **UX** — four labelled lines; the empty-heap error is pop's own text.
