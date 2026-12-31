# Prompt 18: compose two machines with cross-machine invariant

## Task

Define two machines:
- `Door` with states `Closed`, `Open`, `Off terminal`. Events: `open: Closed -> Open`, `close: Open -> Closed`, `shutdown: Closed -> Off`.
- `Lock` with states `Locked`, `Unlocked`, `Off terminal`. Events: `unlock: Locked -> Unlocked`, `lock: Unlocked -> Locked`, `shutdown: Locked -> Off`.

Then define a `compose` block named `DoorLock` that combines them and adds the invariant: "the door cannot be Open while the lock is Locked." Use a `when` guard on the door's `open` event to enforce: `open` requires lock is Unlocked.

In `main`, drive a Door instance through unlock → open → close → lock → shutdown for both. Print "ok" at end.

## Expected output

```
ok
```

## Constraints

- Must use `machine` + `compose` syntax (Phase D / Phase F).
- The verifier (V004) should accept this with the guard in place; rejecting it without the guard.
- This exercises Blitz's product-automaton verification.
