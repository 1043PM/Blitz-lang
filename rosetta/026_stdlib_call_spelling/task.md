# Parsing request lines with the standard library

Parse HTTP-style request lines of the form `METHOD /path` using the standard
library's string, list and map operations. Every operation that acts on a value
should be written as an operation **of that value**, not as a free function the
value is passed to; only operations that have no such value (building text
from a number, joining a list, creating an empty container) name their type.

For each input line:

1. Remove surrounding whitespace and split it on single spaces. Anything other
   than exactly two fields is rejected with the message
   ``expected `METHOD /path` ``.
2. The method is the first field in upper case; the path is the second field in
   lower case.
3. Build a list of tags: `page` if the path ends in `.html`, then
   `depth-<n>` where `n` is the number of `/` characters in the path.
4. Record a header `Host` with the value `localhost`.

The input lines, in order: `"  get /Docs/Index.HTML "`,
`"post /api/v1/Items"`, `"broken"`.

For a parsed line print `<METHOD> <path> (first byte <b>, host <host>)`, where
`b` is the numeric byte value of the path's first character and `host` is read
back from the recorded headers, then `  tags: <tags joined by ", ">`. For a
rejected line print `rejected: <message>`.

## Output

```text
GET /docs/index.html (first byte 47, host localhost)
  tags: page, depth-2
POST /api/v1/items (first byte 47, host localhost)
  tags: depth-3
rejected: expected `METHOD /path`
```
