# A shelf of notes that survives its scratch space

A program keeps two memory regions with independent lifetimes: a long-lived
**archive** and a **scratch** region that is emptied after every unit of work.
A structure in the archive must never point into the scratch region — the next
reset would leave it pointing at freed memory — and storing such a pointer must
be rejected when the program is built, not discovered when it crashes.

A **note** has a title and a word count. A **shelf**, allocated in the archive,
holds one pinned note (by reference) and a history list of notes it owns.

1. Create the pinned note directly in the archive with the title
   `READ ME FIRST` and 3 words, and pin it on the shelf.
2. For each raw title `"  arenas never free one object  "` and
   `" reset is the boundary "`, in that order: draft a note in the scratch
   region — the title with surrounding whitespace removed and converted to upper
   case, and its word count (words are separated by single spaces) — then add a
   **deep copy** of that note, owned by the archive, to the shelf's history, and
   empty the scratch region.
3. After both drafts, print the pinned note as `pinned: <title> (<words> words)`
   and each history entry as `kept <n>: <title> (<words> words)`, `n` counting
   from 1. The kept titles must read correctly even though the scratch region
   they were drafted in has been emptied.

## Output

```text
pinned: READ ME FIRST (3 words)
kept 1: ARENAS NEVER FREE ONE OBJECT (5 words)
kept 2: RESET IS THE BOUNDARY (4 words)
```
