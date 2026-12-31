# Retrospective — 500 expression evaluator

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

## Provenance and the promotion decision

Three versions existed before promotion, all passing the same acceptance run:
an architect-written **reference**; a **fleet**
result from `manifest_calc.json`, where workers wrote the five stage functions
around fixed scaffolding and two of them (`to_rpn`, `eval_rpn`) were rejected at
parse in round 1 and landed in round 2; and a rerun under
`manifest_calc2.json`, the **explicit-convention** arm, which came back
identical to the reference except for the order of two match arms.

The fleet result, read against the reference:

| Point | Fleet | Reference | Canonical |
|---|---|---|---|
| left-parenthesis test | a new helper `calc_is_lpar` built on `match` | `top.tag == Tok_LPar` | reference — a tag comparison is the documented one-line form; a helper per variant does not scale past one |
| operator loop | DROPPED the explicit stop at a left parenthesis, relying on `prec(LPar) == 0` being less than every operator's | explicit `if top.tag == Tok_LPar break` | **reference** — the fleet's version is correct only through an unstated coupling between two functions written by different workers; changing `prec`'s default would silently break parenthesised input |
| unmatched flag | `if not closed` | `if closed == false` | fleet — `not` is the Blitz spelling; adopted |
| error text | `unmatched right parenthesis` | `unmatched )` | fleet — adopted; a message is read by a person |

The reference was promoted, with the fleet's two readability wins merged in.
The deciding row is the second: it passed every acceptance input, and it is
exactly the kind of correctness-by-coincidence a gate cannot see.

## What promotion changed, and why

- **Every integer operation that can overflow is `checked`.** The reference
  accumulated literals with a bare `n * 10 + d` and evaluated with bare `+ - *`.
  Since the overflow design landed, those STOP the program at the
  overflowing line — the right default for a defect, the wrong one for input a
  user typed. `99999999999999999999` is now `number too large`, and an operator
  overflow is an Error through `apply`.
- **The grammar's characters are named constants**, and `op_token` is one
  `match` over them, instead of a chain of `elif c == 43` comparisons.
- **The stacks use `Vec`'s own `pop` and `last`** (both contract-checked)
  instead of reading `data[length - 1]` and assigning `length` by hand.
- `prec` uses or-patterns, and the stage functions drop the `calc_` prefix now
  that the file is the program rather than a scaffold shared with stubs.

## Architecture

Three stages with one contract each — tokens, then reverse Polish order, then a
value — and a driver that only sequences them with `?`. Every failure is an
Error value with a message naming the problem; nothing prints from inside a
stage, and nothing traps.

## Against the four criteria

- **Functional completeness** — the whole grammar, all eight error kinds, and
  both overflow sites (literal and result).
- **Engineering quality** — no correctness by coincidence between stages; every
  failure of an operation propagated (a `push` stands bare, as its one Error is an
  arena budget); arithmetic exact or an Error.
- **Documentation and explainability** — each stage's `@doc` states its
  contract with its neighbours, which is the part that goes wrong.
- **UX** — each line shows the input exactly as given (quoted, so leading and
  trailing spaces and the empty input are visible) and its value or error.
