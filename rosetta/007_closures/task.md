# Order totals, passed through behaviour

A shop has five order totals, in cents, in this order: `1200`, `5400`, `800`,
`9900`, `2500`.

Write ONE general routine, **update each**, that walks a list of totals and
replaces each total with the result of a piece of behaviour supplied by the
caller. The behaviour is written at the call site, may read (and, where noted,
update) the caller's local variables, and must not be able to outlive the call
it was handed to. Then:

1. Print `orders:` followed by each total, each preceded by one space.
2. Using update-each, take `percent` percent off every total, where `percent`
   is a local variable of the caller set to `10`; the new total is
   `cents - cents * percent / 100` in integer arithmetic. Print the list as
   `after 10% off:` in the same format.
3. Using update-each again, leave every total unchanged but count, in a local
   variable of the caller, how many totals are 5000 or more. Print
   `orders of 50.00 or more: <count>`.
4. Without building any intermediate list, add 499 cents of shipping to each
   total, keep the results greater than 2000, and sum them. Print
   `with shipping, orders over 20.00 total: <sum>`.
5. In one walk, and without any list in between, build a NEW list with a slip
   for each total of 5000 or more, in order: `#` and the total in whole units
   (`cents / 100`). Print `<count> slips, the last <slip>`.
6. Build a NEW list of the totals below 5000 and print it as `under 50.00:` in
   the list format; then sum all the totals and print `revenue: <sum>`.

## Output

```text
orders: 1200 5400 800 9900 2500
after 10% off: 1080 4860 720 8910 2250
orders of 50.00 or more: 1
with shipping, orders over 20.00 total: 17517
1 slips, the last #89
under 50.00: 1080 4860 720 2250
revenue: 17820
```
