# A stock map and a seat map

Use a hash map twice: once keyed by strings, once keyed by a two-field record.
Updating or removing a key that is **not present** must be reported as a
failure the caller sees — not silently ignored and not treated as an insert.
A record used as a key must be compared by its **contents**: a key value built
fresh, with the same fields, finds the entry. A map's key listing comes back in
no particular order, so anything printed from it must be sorted first.

**Stock map** (string → integer count):

1. Insert `pears → 12`, `apples → 30`, `plums → 5`. Print `items: <count>`,
   then every entry as `  <name>: <count>` (two leading spaces), sorted by name.
2. Read `apples`, replace its count with that minus 4, read it again and print
   `sold 4 apples, <count> left`.
3. Remove `plums`. Print
   `plums removed; has plums: <true|false>; items: <count>`.
4. Try to replace the count of `kiwis`, which is absent, and print
   `set kiwis: stored` on success or `set kiwis: <failure message>`.
5. Try to remove `plums` again and print `remove plums again: removed` or
   `remove plums again: <failure message>`. The failure message for a missing
   key is `key not found`.
6. Print `final stock:` and the sorted listing again.

**Seat map** (seat → name, where a seat is a row number and a seat number):

7. Book row 3 seat 14 for `ada` and row 3 seat 15 for `alan`. Look up a newly
   constructed row 3 seat 14 and print
   `seat 3-14 (a new key value, equal contents): <name>`.
8. Print `seat 7-1 booked: <true|false>` for row 7 seat 1.

Finally print `done` (or `failed: <message>` if any required step failed).

## Output

```text
items: 3
  apples: 30
  pears: 12
  plums: 5
sold 4 apples, 26 left
plums removed; has plums: false; items: 2
set kiwis: key not found
remove plums again: key not found
final stock:
  apples: 26
  pears: 12
seat 3-14 (a new key value, equal contents): ada
seat 7-1 booked: false
done
```
