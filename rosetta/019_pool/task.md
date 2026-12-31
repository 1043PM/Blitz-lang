# A connection pool with handles that cannot dangle

Keep network connections (a host name and a request counter) in a fixed pool
of **3** slots. Callers never hold a connection directly; they hold a handle
issued by the pool. A slot can be freed individually and reused, and the
requirement is that a handle kept from before the reuse must be **refused**
— it must never silently reach the new occupant.

In order:

1. Insert connections `db`, `cache`, `api` (0 requests each) and print
   `pool holds <live> of <capacity>`.
2. **serve(handle)** increments that connection's request counter in place and
   returns the new count. Serve `db` twice and `api` once; print
   `served db twice (<first>, then <second>) and api once (<count>)`.
3. Try to insert `queue`; the pool is full, so print
   `insert queue: <message>` with the pool's message (`pool full`).
4. Remove `cache`; print `removed cache; pool holds <live>`.
5. Insert `queue` again (it takes the freed slot); print
   `inserted queue into the freed slot`.
6. Look up three handles and print `<label>: <host>, <n> requests`, or
   `<label>: refused (<message>)`: the `db` handle, the **old** `cache`
   handle, and the `queue` handle.
7. Serve through the old `cache` handle; it must be refused:
   `serve old cache key: refused (<message>)`.
8. Print `done, <live> live connections`.

The pool's refusal message for a handle whose slot was freed and reused is
`PoolKey generation stale (slot was reused)`.

## Output

```text
pool holds 3 of 3
served db twice (1, then 2) and api once (1)
insert queue: pool full
removed cache; pool holds 2
inserted queue into the freed slot
db key: db, 2 requests
old cache key: refused (PoolKey generation stale (slot was reused))
queue key: queue, 0 requests
serve old cache key: refused (PoolKey generation stale (slot was reused))
done, 3 live connections
```
