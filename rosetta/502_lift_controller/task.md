# Lift controller with a proven safety property

Model a single lift (elevator) as two independent state machines — its **doors**
and its **car** — and prove, before the program ever runs, that the car can
never be moving while the doors are open.

## The two machines

- **Doors**: `Closed`, `Open`, and a terminal `Off`. Events: open (Closed to
  Open), close (Open to Closed), shutdown (from either Closed or Open to Off).
- **Car**: `Idle`, `Moving`, and a terminal `Off`. Events: go (Idle to Moving),
  stop (Moving to Idle), shutdown (from either Idle or Moving to Off).

Every state of each machine must be able to reach that machine's terminal state.

## The safety property

State, as a checked property of the two machines taken together, that the doors
are never Open while the car is Moving. The car may only start when the doors
are Closed, and the doors may only open when the car is Idle. The property must
be verified at compile time over every reachable combination of the two
machines; a version whose start condition admitted open doors must be rejected
by the compiler with the path that reaches the forbidden combination.

## The controller

A lift record holds the two machines, the current floor, a target floor and a
flag recording whether the forbidden combination was ever observed at runtime.
It starts at floor 0, doors closed, car idle, target 0.

- **request(floor)** sets the target. A negative floor is refused with an error
  and changes nothing; a request never moves anything by itself.
- **tick** advances the lift by exactly one step and returns the floor it is on
  afterwards. Before deciding, if the doors are open while the car is moving,
  set the flag. Then:
  - at the target: stop the car if it is moving; otherwise open the doors if
    they are closed; otherwise do nothing;
  - not at the target: close the doors if they are open; otherwise start the
    car if it is idle; otherwise move one floor toward the target.
  A machine event fired from a state that does not allow it is an error that
  the tick reports to its caller, not something it ignores.
- **shutdown** drives both machines to their terminal state.

## The program

Request floor 2 and tick six times, then request floor 0 and tick six times.
After each tick print `floor <n>: <state>`, where `<state>` is `moving` when the
car is moving, otherwise `doors open` or `doors closed`. Then request floor -1
and print either `request(-1) accepted` or `request(-1) refused: <message>`
with the error message. Finally shut down and print
`safety: doors never open while moving` (or
`safety: the doors were open while the car moved` if the flag was ever set),
followed by `shut down` when both machines reached their terminal state.

## Output

```text
floor 0: moving
floor 1: moving
floor 2: moving
floor 2: doors closed
floor 2: doors open
floor 2: doors open
floor 2: doors closed
floor 2: moving
floor 1: moving
floor 0: moving
floor 0: doors closed
floor 0: doors open
request(-1) refused: there is no floor below 0
safety: doors never open while moving
shut down
```
