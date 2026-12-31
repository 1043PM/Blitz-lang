# Owning, handing off and reusing a memory region

A program with no garbage collector allocates into **regions**: a region is
created, everything is allocated inside it, and the whole region is released at
once. Every region the program creates must be released exactly once — a region
nobody releases is a leak, and forgetting one must be reported when the program
is built, not discovered in production.

Write a program that shows the three things a region's owner can do:

1. **Use the program's own region** for what lives as long as the program: the
   language creates it before the program's entry point runs and releases it
   after, so the program writes no release for it.
2. **Hand a region off.** A factory function `open_session` creates a region and
   returns it, still empty; the caller now owns it and is responsible for
   releasing it. The caller builds the text `hello, ` followed by `session`
   inside the received region and prints `session says: <text>`.
3. **Reuse one region across units of work.** Three batches of space-separated
   integers — `1 2 3`, `10 20 30 40`, `100 200` — are summed one at a time, each
   batch's temporary data allocated in a single work region that is **reset**
   (emptied, but kept) after the batch. The batch list itself lives in the
   program's own region of step 1. Print `batch <n>: sum <total>` for each, with
   `n` counting from 1; a sum that would overflow a 64-bit signed integer is an
   error, not a wrapped number. Finish with `<count> batches through one reused
   arena`.

## Output

```text
session says: hello, session
batch 1: sum 6
batch 2: sum 100
batch 3: sum 300
3 batches through one reused arena
```
