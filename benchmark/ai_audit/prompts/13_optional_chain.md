# Prompt 13: Optional chaining `?.`

## Task

Define two structs:
- `Address { zip: string }`
- `User { address: *Address }`  — address can be null

Write a function `get_zip(u: *User) -> string` that uses `?.` to safely walk `u -> address -> zip`, defaulting to `"unknown"` if any link is null.

In `main`:
- Create a User with a real Address (zip = "97201") and print the result.
- Create a User with `null` address and print the result.

## Expected output

```
97201
unknown
```

## Constraints

- Must use `?.` (Phase I.2) for the pointer chain, not nested `if != null`.
- Must use `??` for the default.
