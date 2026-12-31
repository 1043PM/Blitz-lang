# Headlines built by helpers that only allocate

Two small text helpers need memory for their results but have no business
deciding how long that memory lives. They must be written **without** a
parameter naming the memory region they allocate into; instead the caller opens
a scoped region, and every helper called inside that scope — including a helper
called by another helper — allocates into it. The scope's region is released
when the scope ends, so a result that must survive the scope has to be copied
out of it first; returning or keeping one that was not copied must be rejected
when the program is built.

- **hashtag(topic)** — `#` followed by the topic in lower case.
- **headline(title, topic)** — the title in upper case, a space, then
  `hashtag(topic)`.

Inside one scoped region, build `headline("arenas", "Memory")` and
`headline("ambient", "Effects")` and print each on its own line. Copy the second
headline into a region that outlives the scope, and after the scope has ended
print `kept after the block: <copied headline>`.

## Output

```text
ARENAS #memory
AMBIENT #effects
kept after the block: AMBIENT #effects
```
