# A tool that may only read its inputs

A small report tool is allowed to touch files under `input/` and nothing else.
That limit is part of the program: the compiler, not a reviewer, must reject a
call that hands a path outside `input/` to anything that reads, writes or
inspects a file — including a helper function of the program's own that takes a
path and passes it on.

1. A helper takes a file name and returns the number of newline characters in
   that file's text. Call it on `input/notes.txt` (three lines, each ending in a
   newline) and print `notes: <count> lines`.
2. Ask whether `input/archive.txt` exists. It does not. Print
   `archive: present` or `archive: absent`.

A version of the program that removes `secret/key.txt`, whose helper is
handed `secret/report.txt`, or whose helper, made `pub`, passes its file name on
without declaring that it is a path, must not compile. A file name the program builds
while it runs is held to the same limit when it is used.

## Output

```text
notes: 3 lines
archive: absent
```
