# A tested port parser

Write two functions and a unit-test suite for them. The program **is** the test
suite: building it produces a test runner, and running it prints the report
below and exits 0 when every test passes (non-zero otherwise). There is no
hand-written entry point that calls the tests.

- **parse_port(text)** — parse a TCP port: a decimal integer from 1 to 65535
  inclusive. Non-numeric text fails with `invalid character`; a number outside
  the range fails with `port out of range`. Failures are values the caller can
  inspect, not crashes.
- **midpoint(a, b)** — the integer mean of `a` and `b`, rounded toward zero,
  that must not overflow even when `a` and `b` are near the 64-bit maximum.
  Its caller must pass `a <= b`; a call with the arguments out of order is a
  defect of the program, and it stops the program at that call, naming the
  broken condition and the call.

Tests, in this order, each reported by name:

1. `a plain port parses` — `"8080"` gives 8080.
2. `the boundaries are inclusive` — `"1"` and `"65535"` succeed; `"0"` and
   `"65536"` fail.
3. `garbage is an error, not a zero` — `"80a"` fails, and its message is
   exactly `invalid character`.
4. `valid ports round-trip` — table-driven over the rows `"22"`→22,
   `"443"`→443, `"65535"`→65535; each row is run and reported separately.
5. `midpoint does not overflow` — with `big = 9223372036854775806`,
   `midpoint(big - 2, big)` is `big - 1`; `midpoint(2, 4)` is not 2;
   `midpoint(-4, 4)` is 0.
6. `arguments out of order stop at the call` — `midpoint(4, 2)` stops the
   program, and the report names the condition `a <= b` with the values
   `4 <= 2` and the call `midpoint(4, 2)`. The test passes only on that stop.

Within a test, the first failing check ends that test and is reported; an
assertion whose failure could be ignored must not be expressible.

## Output

```text
running 6 tests
test a plain port parses ... ok
test the boundaries are inclusive ... ok
test garbage is an error, not a zero ... ok
test valid ports round-trip
    case[0] ... ok
    case[1] ... ok
    case[2] ... ok
test midpoint does not overflow ... ok
test arguments out of order stop at the call ... ok

test result: ok. 6 passed; 0 failed
```
