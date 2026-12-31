# Retrospective — 502 lift controller

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

## Provenance and the promotion decision

Two versions existed before promotion, both passing the same acceptance run:
an architect-written **reference**, validated
first, and a **fleet** result in which `blz fleet` workers wrote the bodies of
`request`, `tick` and `shutdown` from one-paragraph specs, around scaffolding the
architect had fixed (machines, compose block, struct, driver).

Read against each other:

| Function | Fleet | Reference | Canonical |
|---|---|---|---|
| `tick` | identical to the reference, line for line | — | either |
| `request` | replaced `require floor >= 0` with a hand-rolled `if floor < 0 return Error(...)` | contract | **fleet**, now — the reference was promoted because its contract was visible to the certificate (`blz doc` showed `floor >= 0` with its boundary witnesses) and the fleet's check was not. A violated `require` now STOPS the program, and a negative floor is an input the task says to refuse and carry on from, so the explicit `if` is the one that means it; the certificate shows no precondition because the caller owes none |
| `shutdown` | prefix form `Doors_shutdown(&l.doors)` | receiver form | **reference** — the dot form is the canonical spelling and supplies the `&` |

So the reference was promoted — not because it passed (both did), but because
the fleet's two deviations each traded a certified, visible property for an
equivalent-looking private one. A gate verdict cannot tell those apart. One of
the two has since been reversed by a language change rather than a review:
once a violated precondition stops the program, the fleet's `request` is the
correct one, and the canonical program now carries it.

## What promotion changed, and why

- **Every machine event is consumed with `?`.** The reference fired
  `l.car.go()` and dropped the returned `Result<void>`. That is legal (a machine
  event is a pure command) but it means an event fired from the wrong state
  would be a silent no-op inside the one function whose whole job is sequencing.
  `tick` already returns a `Result`, so propagation costs one character per call.
- **The operations are methods on `Lift`** (`Lift_request`, called
  `l.request(2)`), the receiver form CLAUDE.md teaches, instead of free
  functions taking `*Lift` first.
- **The driver prints what happened** (`floor 2: doors open`) and exercises the
  refused request, instead of bare numbers an acceptance script compared.
- **The header says what the proof covers.** A probe during review showed
  that a `compose` block did not couple the machines at runtime: with the
  controller bypassed, `doors.open()` followed by `car.go()` both succeeded, so
  V004 proved only the MODEL. A composition is now a value: the lift holds a
  `LiftSafety`, every event fires through it (`l.safety.car.go()`) and its
  `when` guards apply there, and its members cannot be moved any other way.
  The same bypass now returns the guard's Error. The `breached` flag stays as
  the runtime witness.

## Architecture

The sequencing rules live in `tick` and only there; `request` records intent.
One step per tick keeps each transition observable, which is what lets the
runtime witness and the printed trace line up with the verifier's product
automaton state by state. The counterexample in `rejects/` is the one-word
change (`when doors.Open`) that the verifier refuses with the offending path.

## Against the four criteria

- **Functional completeness** — every transition of the task is driven,
  including the refused request and the terminal shutdown.
- **Engineering quality** — one place owns sequencing; every fallible event is
  propagated; the static property and its runtime witness are both present.
- **Documentation and explainability** — each operation carries `@doc` purpose
  and rationale, projected into `cert.json`; the header states the limit of the
  proof rather than overstating it.
- **UX** — the trace reads as the lift's behaviour, one line per step.
