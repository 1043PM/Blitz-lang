# A journal file: start it, add to it, and say why when it cannot be opened

Keep a small journal in the file `journal.txt`, in the program's working
directory. Two operations exist, and each one opens the file, writes, and closes
it again before returning:

- **start** the journal with a title: afterwards the file holds exactly the
  title line, whatever it held before;
- **add** an entry: one line is added at the end, and everything the file
  already held stays.

The program may write `journal.txt` and anywhere under the directory
`archive/`, and nowhere else.

Opening a file can fail for reasons the program does not control. When it does,
the operation must hand its caller a failure that says **why** the operating
system refused and **which path** it was — not a crash, and not a silent success
that writes nothing. The file must be closed on every way out of an operation.

Do this, in order:

1. Print `== write, then append twice`. Start the journal with the title
   `# journal`, add the entries `first entry` and `second entry`, then print the
   file's contents.
2. Print `== a directory that does not exist`. Try to start a journal at
   `archive/2026/journal.txt` (the directory `archive/2026` does not exist), then
   try to add the entry `third entry` to that same path. For each attempt print
   `written` on success, or the failure's message on failure. The message is
   `cannot open '<path>' for writing: <reason>` for a start and
   `cannot open '<path>' for appending: <reason>` for an add, where `<reason>`
   is the operating system's own text for the error (on a POSIX system,
   `No such file or directory`).
3. Print `== write again: the file starts over`. Start the journal again with
   the title `# new journal`, and print the file's contents.
4. Delete `journal.txt`, so the program leaves nothing behind.

## Output

```text
== write, then append twice
# journal
first entry
second entry
== a directory that does not exist
cannot open 'archive/2026/journal.txt' for writing: No such file or directory
cannot open 'archive/2026/journal.txt' for appending: No such file or directory
== write again: the file starts over
# new journal
```
