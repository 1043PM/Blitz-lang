# Prompt 15: Struct shorthand + destructure + spread combo

## Task

Define a struct `Account { balance: i64, owner: string, region: string }`.

Write a function `deposit(account: Account, amount: i64) -> Account` that:
- Computes `balance = account.balance + amount` (local with same name as field)
- Returns a new Account with the spread-overridden balance (`Account { ...account, balance }`)
- Uses field shorthand on the return

In `main`:
- Create an account with balance 100, owner "alice", region "us-east"
- Call deposit twice (+50, +30)
- Destructure the result: `const { balance, owner } = final`
- Print `balance` then `owner`

## Expected output

```
180
alice
```

## Constraints

- Must use Phase J shorthand (`Account { balance, ... }`), spread (`{ ...account, balance }`), and destructure (`const { balance, owner } = ...`).
