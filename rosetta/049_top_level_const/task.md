# Named constants for a small HTTP client

Give every magic number in this program a name, declared once at module
level and computed at compile time: the status codes 200 (OK), 301 and 308
(the first and last redirect codes used here), 400 and 499 (the client-error
range, the last written as the first plus 99), a maximum of 3 retries and a
retry budget of twice that, a default port of 8080 (written as `8000 + 80`), a
default host `localhost`, and a queue capacity of 3. The constants must be
usable wherever a literal would be: as a record field's default, as a pattern
or range bound when classifying a value, and inside a stated precondition.
They must not be mutable.

1. Print `retries: <n>, budget: <n>`.
2. An endpoint record has a host and a port whose defaults are the default
   host and port constants. Build one with nothing specified and print
   `endpoint: <host>:<port>`.
3. Classify the status codes 200, 302, 404 and 500 as `ok` (exactly 200),
   `redirect` (301 to 308 inclusive), `client error` (400 to 499 inclusive)
   or `other`, printing `<code> is <class>`.
4. An `enqueue(depth)` operation returns the new depth, depth + 1, and has
   the precondition that depth is below the queue capacity — a call that
   broke it would be a bug, so the caller checks the same capacity before each
   call and refuses the job instead. Starting from depth 0, try to enqueue four
   jobs, printing `job <k>: queued, depth <d>` or
   `job <k>: refused, queue holds <capacity>`.

## Output

```text
retries: 3, budget: 6
endpoint: localhost:8080
200 is ok
302 is redirect
404 is client error
500 is other
job 1: queued, depth 1
job 2: queued, depth 2
job 3: queued, depth 3
job 4: refused, queue holds 3
```
