# A request book

Use three things the standard library provides — a growable text buffer, a
growable list, and a fixed-size pool whose slots are named by keys it issues —
and one record of your own that holds a list. Values the library provides are
created and changed only through the library's own operations; their lengths
are read, never set by hand.

1. Create an empty text buffer and append `GET /health`. Print
   `draft: <the buffer's length>`.
2. Remember the buffer's length. Append ` and a tail to drop` and print
   `with tail: <length>`. Cut the buffer back to the remembered length and
   print `cut back: <length>`.
3. Define a record with a list of text lines and a count `seen`. Create one
   with an empty list and a count of 0. Add the buffer's text to its list, then
   the line `POST /jobs`, and set `seen` to the list's length. Print
   `lines: <the list's length>, seen: <seen>`.
4. Create a pool of at most 2 connections, where a connection has a numeric
   id. Before any connection exists, make a placeholder key — one that names
   no connection in any pool — and look it up: print
   `placeholder: no such connection`. Then insert a connection with id 7,
   keep the key the pool returns in the same variable, look it up and print
   `connection: <id>`.
5. Print every line of the record's list, numbered from 1, as `<n>: <line>`.

## Output

```text
draft: 11
with tail: 30
cut back: 11
lines: 2, seen: 2
placeholder: no such connection
connection: 7
1: GET /health
2: POST /jobs
```
