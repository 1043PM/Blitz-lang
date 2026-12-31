# Word statistics from a worker thread

Compute word statistics for one line of text on a **separate worker thread**,
and send the result back to the main thread as a single message. The program
should genuinely use each of: text operations, growable lists, list combinators
that take a function (map, filter, fold), hash maps, printing, and threads with
message channels.

Put the statistics in their own source file, used by the main file. The
language provides its core library (text, lists, hash maps, printing) in every
file without an import; anything beyond it must be imported by exactly the
files that use it — each file lists its own dependencies, no more and no fewer,
and a file does not inherit the imports of the files it imports.

The text is:

```text
The quick brown fox jumps over the lazy dog and the quick cat
```

The worker lower-cases it, splits it on single spaces, and computes:

- **words** — the number of words;
- **distinct** — the number of different words (counted with a hash map from
  word to number of occurrences);
- **longer than 4 letters** — how many words (with repetition) have more than 4
  letters, found by filtering the word list;
- **letters** — the total number of letters, found by mapping each word to its
  length and folding the lengths into a sum;
- **most frequent** — the word with the most occurrences and its count; on a
  tie, the word that appears first in the text wins.

The main thread receives the summary and prints one line per statistic in the
format shown below.

## Output

```text
words: 13
distinct: 10
longer than 4 letters: 4
letters: 49
most frequent: the x3
```
