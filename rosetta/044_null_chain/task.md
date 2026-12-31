# Reading through links that may be missing

A user record, as returned by a lookup that answers "not found" with a null
reference, has a name and a reference to an address, which may itself be null.
An address has an integer postal code and a zip string.

Write one function that takes a possibly-null user and a fallback "depot"
address and prints one line:

```text
<name>: code <code>, zip <zip>, ships to <shipping zip>
```

where each value is read through the chain of references and replaced by a
default as soon as any link in the chain is null:

- name — the user's name, or `(no user)`;
- code — the address's postal code, or `-1`;
- zip — the address's zip, or `unknown`;
- shipping zip — the zip of the user's address, or of the depot address when
  the user or the address is missing.

Missing links must be handled at the point where each value is read, without a
separate null test for each case. The depot's zip is `00000`.

Call it for, in order: `ada`, whose address has code 31 and zip `97000`; `bob`,
who has no address; and a missing user.

## Output

```text
ada: code 31, zip 97000, ships to 97000
bob: code -1, zip unknown, ships to 00000
(no user): code -1, zip unknown, ships to 00000
```
