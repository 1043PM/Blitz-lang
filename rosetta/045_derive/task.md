# Generated equality, hashing, printing and copying

A user id is a pair of integers, a namespace and an id. An account has an owner
name, an integer balance, and a list of text tags. The routine operations on
these records — equality, hashing, printing and deep copying — must be
generated from the field list rather than written by hand, so they cannot fall
out of step with the fields.

1. Build three user ids: a = (1, 42), b = (1, 42) built separately, and
   c = (2, 42). Print whether a equals b, whether a equals c, and whether a and
   b hash to the same value. Equality compares every field; the hash must agree
   with equality.
2. Use user ids as keys of a hash map from id to name: map a to `ada` and c to
   `grace`. Look up (1, 42), (2, 42) and (3, 1), each with a key built fresh at
   the lookup (so the lookup must work by content, not by identity), printing
   `(unknown)` for a missing key.
3. Print a in its generated textual form: the type name, then each field as
   `name: value` in braces.
4. Build an account owned by `ada` with balance 100 and the single tag `admin`.
   Make a deep copy of it. Then change the ORIGINAL: owner `eve`, balance 200,
   and add the tag `vip`. Print the original and the copy in their generated
   textual form (text quoted, the tag list in square brackets). The copy must be
   entirely unaffected by the changes to the original.

## Output

```text
equal: a = b is true, a = c is false, hash(a) = hash(b) is true
lookup: (1, 42) is ada, (2, 42) is grace, (3, 1) is (unknown)
show: UserId { namespace: 1, id: 42 }
original: Account { owner: "eve", balance: 200, tags: ["admin", "vip"] }
copy:     Account { owner: "ada", balance: 100, tags: ["admin"] }
```
