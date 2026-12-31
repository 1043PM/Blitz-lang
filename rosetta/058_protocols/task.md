# Protocols

Declare one interface, "measured", that a type satisfies by supplying two
operations: its size as a whole number, and a one-word label. Make two
unrelated record types satisfy it — a length in meters (size: the meters;
label: `meters`) and a batch of numbers (size: how many numbers it holds;
label: `batch`). Build a length of 12 meters and a batch holding 4, 8 and 15,
and print each one's label and size.

Then add a function that only one of the two types has — the batch's sum —
without making it part of the interface, and print it.

## Output

```text
meters: 12
batch: 3
sum of batch: 27
```
