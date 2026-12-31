# A memory budget per request

A long-running worker handles a stream of requests. One oversized request must
cost that request only — it must not crash the process, and it must not starve
the requests after it. Memory grows on demand, so the budget has to be opted
into explicitly: give each request a budget of **64 KiB** of memory, let a
request that crosses it run to completion without aborting, and decide at one
place — after the request, before the next one starts — whether to keep or drop
its result. Starting the next request must restore the full budget.

The requests, in order, each ask to count the words of a generated document
made of the word `lorem` repeated N times (separated by single spaces):

| name     | N      |
|----------|--------|
| `note`   | 20     |
| `report` | 200    |
| `dump`   | 50000  |
| `memo`   | 30     |

For a request that stayed within budget print `<name>: <count> words`. For one
that went over, print `<name>: over budget, dropped`, and then, once its memory
has been released for the next request, print `  after reset, overflowed =
<false|true>` to show whether the over-budget condition is still recorded (it
must not be). The budget is large enough for every request except `dump`.

## Output

```text
note: 20 words
report: 200 words
dump: over budget, dropped
  after reset, overflowed = false
memo: 30 words
```
