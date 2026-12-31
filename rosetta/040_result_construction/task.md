# Grading scores, with failures as values

Grade a batch of scores given as text. Every step that can fail returns
**either** its value **or** a failure carrying a message, as one typed result;
a step that succeeds with nothing to hand back still reports success or
failure the same way. Each step declares the type of the value it produces
exactly once, and every success it returns must be checked against it.

The steps:

- **parse a percentage** from text: text that is not an integer fails with
  `not a number`; an integer outside `0..100` fails with `out of range 0..100`;
  otherwise the integer.
- **grade** a percentage: `A` for 90 and above, `B` for 75 and above, `C` for
  50 and above; anything lower fails with `failing`.
- **check the batch is non-empty**: succeeds with no value, or fails with
  `no scores given`.

Report a batch as follows: run the non-empty check and print
`batch of <count>` on success or `batch rejected: <message>` on failure; then
for each score text, in order, print `  "<text>" -> <grade>` or
`  "<text>" -> error: <message>` (two leading spaces). Parsing and grading form
one step for this purpose: a parse failure is reported without grading.

Report the batch `95, 80, 51, 12, 140, abc`, then an empty batch.

## Output

```text
batch of 6
  "95" -> A
  "80" -> B
  "51" -> C
  "12" -> error: failing
  "140" -> error: out of range 0..100
  "abc" -> error: not a number
batch rejected: no scores given
```
