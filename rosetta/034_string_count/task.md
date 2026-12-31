# Counting substrings: lines, columns, and overlap

Several everyday questions about text are the same question — **how many times
does one string occur in another?** — asked with different needles. Answer
them with one counting operation whose semantics are fixed:

- the scan goes left to right and, after a match, resumes **after** that match,
  so occurrences never overlap (`"aaaa"` contains `"aa"` twice, not three
  times);
- an **empty** needle occurs `0` times (not once per position).

The input is this CSV text, where every line — including the last — ends in a
newline (`\n`):

```text
id,name,city
1,ada,london
2,alan,wilmslow
3,grace,new york
```

Print, one per line:

1. `lines: <n>` — the number of lines, computed as the number of newlines;
2. `columns: <n>` — the number of fields in the header row `id,name,city`,
   computed as the number of commas plus one;
3. `rows of data: <n>` — the line count minus the header;
4. `commas in the whole file: <n>`;
5. then, for each (text, needle) pair below, the line
   `"<text>" contains "<needle>": <n> times`:
   `("aaaa", "aa")`, `("abababa", "aba")`, `("hello", "")`, `("hello", "xyz")`.

## Output

```text
lines: 4
columns: 3
rows of data: 3
commas in the whole file: 8
"aaaa" contains "aa": 2 times
"abababa" contains "aba": 2 times
"hello" contains "": 0 times
"hello" contains "xyz": 0 times
```
