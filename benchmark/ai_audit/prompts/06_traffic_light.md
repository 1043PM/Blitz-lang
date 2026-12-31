# Prompt 06: Traffic light state machine

## Task

Define a Blitz `machine TrafficLight` with three states: `Red`, `Green`, `Yellow`. Transitions:
- `go`: Red → Green
- `slow`: Green → Yellow
- `stop`: Yellow → Red

In `main`, create a `TrafficLight` in state `Red`, then fire `go`, `slow`, `stop` in sequence, printing the state name after each transition.

## Expected output

```
Red
Green
Yellow
Red
```

## Constraints

- Use Blitz's `machine` keyword (not a manual enum + if-else).
- Must use the `on event: src -> dst` transition syntax.
