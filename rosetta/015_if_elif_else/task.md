# Classifying command-line arguments

Write **classify(arg)**, which names the kind of a single command-line
argument. The rules are tried in this order and the first that holds decides:

1. the empty string → `empty`
2. exactly `--` → `end of options`
3. exactly `--help` or exactly `-h` → `help`
4. exactly `--version` → `version`
5. any other text starting with `--` → `long option`
6. text starting with `-` that is exactly two characters long → `short option`
7. any other text starting with `-` → `bundled short options`
8. anything else → `positional`

The order is part of the specification (`--help` also starts with `--`), so it
should be readable top to bottom as one decision, and adding a ninth rule must
not require restructuring the others.

Classify these arguments, in order, printing `"<arg>" -> <kind>` for each:
`--help`, `-h`, `--version`, `--color=never`, `-v`, `-xvf`, `--`, `notes.txt`,
and the empty string.

## Output

```text
"--help" -> help
"-h" -> help
"--version" -> version
"--color=never" -> long option
"-v" -> short option
"-xvf" -> bundled short options
"--" -> end of options
"notes.txt" -> positional
"" -> empty
```
