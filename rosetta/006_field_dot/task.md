# A two-account ledger

Two accounts exist: **alice** with balance 100 and **bob** with balance 20. A
ledger records running totals — the amount moved so far and the number of
transfers (both starting at 0), held inside the ledger itself — and a reference
to the account most recently credited (initially alice). The accounts are not
copied into the ledger: the reference must lead to the live account, so a change
made through it is a change to that account.

A **transfer** of an amount from one account to another is refused with the
message `insufficient funds` when the source balance is below the amount, and
then changes nothing. Otherwise it debits the source, credits the destination,
adds the amount to the ledger's total moved, increments its transfer count, and
makes the destination the ledger's most recently credited account.

Perform, in order: alice → bob 30, bob → alice 5, bob → alice 500. The first two
must succeed (stop the program if either fails). For the third, print either
`bob -> alice 500: done` or `bob -> alice 500: refused (<message>)`.

Then print:

1. `alice: <balance>, bob: <balance>`
2. `<count> transfers moved <total>`
3. `last credited: <owner>`

Finally, add 1 to the balance of the most recently credited account by going
through the ledger's reference, and print
`after a 1-unit bonus to <owner>: alice has <alice's balance>` — reading alice's
balance from the account itself, not through the ledger.

## Output

```text
bob -> alice 500: refused (insufficient funds)
alice: 75, bob: 45
2 transfers moved 35
last credited: alice
after a 1-unit bonus to alice: alice has 76
```
