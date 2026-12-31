# Depending on a package

Build a small application, **wordstats**, whose word-counting logic comes from a
separately versioned library package rather than from the application itself.

## The packages

- **textkit 1.2.0** exports two public functions over a string: the number of
  words, and the length of the longest word, where a word is a maximal run of
  ASCII letters (anything else separates words). textkit does not classify
  characters itself: it depends on —
- **asciikit 0.3.0**, which exports one public predicate: whether a character
  code is an ASCII letter.

Both packages ship with their own manifests and are published to a package
registry. The application declares exactly one dependency — textkit at 1.2.0 —
in its project manifest, as an exact minimum version (no version ranges). The
package manager resolves the dependency graph (fetching asciikit transitively),
verifies each package's checksum, writes a lock file, and installs both into the
project's package cache.

## Rules the build must enforce

- The application may use what it declared (textkit), and textkit may use what
  IT declared (asciikit); the application may NOT import asciikit directly — it
  never declared it, and such an import is rejected at compile time.
- An import path naming a package may not climb out of that package's
  directory.

## The program

For each of these four lines, print `<words> words, longest <n>: <line>`:
`The quick brown fox`, `jumps over the lazy dog`, `Hello, world!`,
`42 is not a word`.

## Output

```text
4 words, longest 5: The quick brown fox
5 words, longest 5: jumps over the lazy dog
2 words, longest 5: Hello, world!
4 words, longest 4: 42 is not a word
```
