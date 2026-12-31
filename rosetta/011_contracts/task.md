# Taking stock, and counting arrangements

Two functions, each with its obligations stated as part of its declaration
rather than as ad-hoc checks inside its body: what the caller must supply
(preconditions) and what the function guarantees back (postconditions). A
broken precondition or postcondition is a bug in the program, not an outcome:
it must stop the program, naming the condition. So a caller that is handed an
input which might break a precondition checks that input itself, before the
call, and reports the refusal. Where a guarantee can be established before the
program runs, it should be; where it cannot, it is checked when the function
returns.

**take(shelf, n)** removes `n` units from a shelf and returns how many remain.
Preconditions: `n > 0`, and the shelf holds at least `n` units.
Guarantees: afterwards the shelf holds zero or more units, and exactly `n`
fewer than before.

**factorial(n)** returns `n!`. Precondition: `n >= 0`. Guarantee: the result is
greater than 0. A result that does not fit in a signed 64-bit integer is not a
wrong number and not a bug: it is a failure value with the message
`does not fit in 64 bits`, which the caller reports.

Start a shelf with 12 units and take, in order, 5, 9, 0 and 7. For each, the
caller first checks the preconditions: print `take <n>: <left> left` when the
take happens, `take <n>: refused (nothing to take), still <units>` when `n` is
not positive, or `take <n>: refused (only <units> on the shelf), still <units>`
when the shelf holds fewer than `n`. Then compute the factorials of 5, 20, 21
and -3, printing `<n>! = <value>`, `<n>! refused (<message>)` for a failure
value, or `<n>! refused (no factorial below 0)` when the caller's own check
refuses a negative `n`.

## Output

```text
take 5: 7 left
take 9: refused (only 7 on the shelf), still 7
take 0: refused (nothing to take), still 7
take 7: 0 left
5! = 120
20! = 2432902008176640000
21! refused (does not fit in 64 bits)
-3! refused (no factorial below 0)
```
