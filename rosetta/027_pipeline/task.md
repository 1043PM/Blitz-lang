# Slugs as a pipeline of stages

Turn free-form titles into URL slugs. Express the conversion as a **pipeline**:
a sequence of stages in the order the work happens, each stage taking the
previous stage's output as its input, rather than as nested calls read from the
inside out. Some stages take extra arguments besides the text, and the text is
not always their first parameter.

The stages, in order:

1. remove surrounding whitespace;
2. convert to lower case;
3. replace every space with `-`;
4. keep at most the first **24** bytes (a shorter slug passes through
   unchanged);
5. if the result now ends in `-`, drop that one trailing `-`.

The titles, in order: `"  Hello World  "`, `"Arenas Free Everything At Once"`,
`"Every Arena Resets Fast Here"`. For each, print `[<title as given>] -> <slug>`.

## Output

```text
[  Hello World  ] -> hello-world
[Arenas Free Everything At Once] -> arenas-free-everything-a
[Every Arena Resets Fast Here] -> every-arena-resets-fast
```
