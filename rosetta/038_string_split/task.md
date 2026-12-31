# Splitting strings into fields

Split a string on a delimiter (which may be longer than one character) into an
ordered list of fields. Two delimiters in a row produce an **empty** field
between them rather than being merged, so every field keeps the position an
external format gives it. A string with no delimiter is one field.

1. Split `the quick brown fox` on a single space. Print
   `words: <count>, first: <first>, last: <last>, longest: <longest>`, where
   the longest word is the first one of maximal length.
2. For each (line, delimiter) pair below, print
   `"<line>" split on "<delimiter>": <count> field(s)`, then one line per
   field, `  [<index>] "<field>"` (two leading spaces, index from 0):
   - `ada:x:1001:1001::/home/ada:/bin/sh` on `:`
   - `a, b, c` on `, ` (comma followed by a space)
   - `no delimiter here` on `,`

## Output

```text
words: 4, first: the, last: fox, longest: quick
"ada:x:1001:1001::/home/ada:/bin/sh" split on ":": 7 field(s)
  [0] "ada"
  [1] "x"
  [2] "1001"
  [3] "1001"
  [4] ""
  [5] "/home/ada"
  [6] "/bin/sh"
"a, b, c" split on ", ": 3 field(s)
  [0] "a"
  [1] "b"
  [2] "c"
"no delimiter here" split on ",": 1 field(s)
  [0] "no delimiter here"
```
