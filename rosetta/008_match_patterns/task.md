# Request log and click map

Classify values by their SHAPE — exact values, sets of values, ranges, conditions
and the layout of a record — with the first matching rule winning, and with
every possible input covered by some rule.

## Requests

A request has a status code, a latency and a body. The latency is either a
number of milliseconds or a timeout (no number). The body is one of: JSON of a
given size in bytes, HTML of a given size in bytes, or an inline text message.

For each request print `<status> <name>: <size> bytes, <speed>` where, first
matching rule wins:

- **name**: `200` → `ok`; `404` → `not found`; any of `301`, `302`, `307`,
  `308` → `redirect`; `400`–`499` inclusive → `client error`; `500`–`599`
  inclusive → `server error`; anything else → `other`.
- **size**: for JSON and HTML the carried size (the two kinds share one rule);
  for text the number of characters in the message.
- **speed**: a negative millisecond count → `clock skew`; 1000 ms or more →
  `slow`; any other millisecond count → `fast`; a timeout → `timed out`.

The requests, in order:

| status | latency | body |
|---|---|---|
| 200 | 42 ms | JSON, 512 bytes |
| 302 | 8 ms | text `moved` |
| 404 | 1500 ms | HTML, 2048 bytes |
| 503 | timeout | text `upstream down` |
| 418 | -3 ms | JSON, 0 bytes |
| 101 | 1 ms | HTML, 64 bytes |

## Clicks

A point has integer `x` and `y`. A click has a point and a button number.
Describe a point as: `at the origin` for (0, 0); `on the y axis at y=<y>` when
x is 0; `on the x axis at x=<x>` when y is 0; otherwise `at (<x>, <y>)`.

Describe a click as, first matching rule wins: button 1 on a point whose x is 0
→ `left click on the y axis at y=<y>`; button 2 → `right click <point>`;
otherwise `button <n> <point>`.

The clicks, in order: button 1 at (0, 5); button 2 at (3, 0); button 3 at
(0, 0); button 1 at (-2, 7). Print one line per click after the request lines.

## Output

```text
200 ok: 512 bytes, fast
302 redirect: 5 bytes, fast
404 not found: 2048 bytes, slow
503 server error: 13 bytes, timed out
418 client error: 0 bytes, clock skew
101 other: 64 bytes, fast
left click on the y axis at y=5
right click on the x axis at x=3
button 3 at the origin
button 1 at (-2, 7)
```
