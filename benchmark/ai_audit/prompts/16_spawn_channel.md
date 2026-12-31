# Prompt 16: spawn + Channel<i64>

## Task

Write a Blitz program that:
1. Creates a `Channel<i64>` (unbuffered)
2. Spawns a task that sends `42` to the channel
3. In the main flow, receives from the channel and prints the value

## Expected output

```
42
```

## Constraints

- Must use `spawn(arena) fn(...)` (Phase D structured concurrency).
- Must use `Channel<i64>` (the generic channel from Phase 42).
- Both `spawn` and channel ops require `performs sync` on any function that uses them.
- The task body is a function literal that captures `arena` + the channel handle.
