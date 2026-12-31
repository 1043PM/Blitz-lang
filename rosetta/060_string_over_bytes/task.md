# Fields of a record line, and a hex encoding

A configuration line holds `key=value` fields separated by `;`:

```text
name=blitz;kind=language;year=2026
```

Do this, in order:

1. Print each field of that line as `key: value`, one per line, in the order the
   fields appear. Read each key and value out of the line itself: do not copy
   the line's text to make them.
2. Make the lowercase hexadecimal text of the bytes of the word `blitz` — two
   hex digits per byte, `b` (98) is `62` — by writing its characters one by one
   into memory the program allocates for it, then print
   `hex of blitz: <hex>`.

## Output

```text
name: blitz
kind: language
year: 2026
hex of blitz: 626c69747a
```
