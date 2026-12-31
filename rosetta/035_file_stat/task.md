# What is at this path?

Ask the operating system about four paths, relative to the program's working
directory, and report what it says. All the facts about one path — its size,
whether it is a regular file, whether it is a directory — must come from a
**single** query, so they describe the same object even if the filesystem is
changing underneath. A path that does not exist is a failure the caller
receives and handles, not a crash and not a made-up answer.

The fixtures (checked in next to the program):

| path | what it is |
|---|---|
| `input/greeting.txt` | a file holding `hello, stat` and a newline (12 bytes) |
| `input/empty.txt` | an empty file |
| `input/archive` | a directory |
| `input/missing.txt` | does not exist |

Print `== stat`, then one line per path, in the order above:

- a file: `<path>: file of <size> bytes (is_file: true, is_dir: false)`
- a directory: `<path>: directory (is_file: false, is_dir: true)` — do not
  print a directory's size, which depends on the filesystem
- a failure: `<path>: error: <message>`, where the message says why the path
  could not be examined and names it — for a missing path,
  `cannot stat '<path>': <reason>`, with `<reason>` the operating system's own
  text for the error (on a POSIX system, `No such file or directory`)

Then print `== usable as input?` and decide, per path, whether it can be used
as an input file: it must exist, must not be a directory, and must not be
empty. Print `<path>: yes, <size> bytes` or `<path>: no, <reason>`, where the
reason is the failure above, `expected a file, got a directory`, or
`the file is empty`. The "missing" reason must be the original failure passed
through unchanged. Do not print modification times: they are not reproducible.

## Output

```text
== stat
input/greeting.txt: file of 12 bytes (is_file: true, is_dir: false)
input/empty.txt: file of 0 bytes (is_file: true, is_dir: false)
input/archive: directory (is_file: false, is_dir: true)
input/missing.txt: error: cannot stat 'input/missing.txt': No such file or directory
== usable as input?
input/greeting.txt: yes, 12 bytes
input/empty.txt: no, the file is empty
input/archive: no, expected a file, got a directory
input/missing.txt: no, cannot stat 'input/missing.txt': No such file or directory
```
