# Word counts across documents, in bounded memory

Count the words of several documents into one shared table, without the
memory used by each document's intermediate strings (its full text, a
lower-cased copy, the split pieces, the trimmed tokens) accumulating across
documents. Everything temporary about a document must be released as soon as
that document is done — on success and on failure alike — while the table,
which outlives every document, keeps only its own copies of the words it
stores. A word stored in the table must never refer to memory belonging to a
document that has already been released.

The documents are checked in next to the program; read them in this order:

- `input/doc1.txt` — `The cat sat on the mat.` / `The dog sat too.` (two lines)
- `input/doc2.txt` — `A cat and a dog` / `share the mat` (two lines)
- `input/doc3.txt` — `the  END` (two spaces between the words)

A word is what remains after lower-casing the text, treating newlines and
periods as spaces, splitting on single spaces and trimming whitespace; empty
pieces are not words.

For each document print `<path>: <n> words`. Then print
`distinct words: <n>`, then every word with its total count across all
documents as `  <word>: <count>` (two leading spaces), sorted alphabetically.
Finish with `done`, or `failed: <message>` if a document could not be read.

## Output

```text
input/doc1.txt: 10 words
input/doc2.txt: 8 words
input/doc3.txt: 2 words
distinct words: 11
  a: 2
  and: 1
  cat: 2
  dog: 2
  end: 1
  mat: 2
  on: 1
  sat: 2
  share: 1
  the: 5
  too: 1
done
```
