# A documented bank account

Model a bank account whose balance is a whole number of cents, owned by `ada`
and starting at 0. The account has a lifecycle: it is **open**, **frozen** or
**closed**. An open account can be frozen, a frozen one thawed back to open,
and either can be closed; closed is final.

Two operations move money, and each returns either the new balance or a reason
for refusing:

- **deposit(amount)** — the amount must be positive; refused with
  `account is not open` unless the account is open; a sum that would not fit
  in a 64-bit integer is an error, never a wrapped value.
- **withdraw(amount)** — the amount must be positive; refused with
  `account is not open` unless the account is open, and with
  `insufficient funds` if it exceeds the balance. A refused withdrawal changes
  nothing.

Beside the code, record the reasoning a reader cannot recover from it — why
the balance is an integer, why refusals are reported rather than clamped, which
field each operation writes — in a form that the toolchain checks, so that a
note naming a field that does not exist is an error rather than a stale
comment.

Perform, in order, printing a line after each: deposit 500; withdraw 200;
withdraw 1000; freeze (print `account frozen`); deposit 50; thaw (print
`account thawed`); withdraw 300; close. For each money operation print
`<action>: ok, balance <n>` or `<action>: refused, <reason>`. Finish with
`account closed: <true|false>, final balance <n>`.

## Output

```text
deposit 500: ok, balance 500
withdraw 200: ok, balance 300
withdraw 1000: refused, insufficient funds
account frozen
deposit 50: refused, account is not open
account thawed
withdraw 300: ok, balance 0
account closed: true, final balance 0
```
