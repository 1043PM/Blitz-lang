# A print queue

Use a first-in, first-out queue of job numbers. Jobs are added at the back and
served from the front, both in constant time whatever the queue's length; an
urgent job may be put at the **front**. Reading or removing from an empty
queue is a failure the caller handles, never a made-up value.

1. Create an empty queue with initial capacity 2 and print
   `new: length <length>, capacity <capacity>`.
2. Add jobs `1, 2, 3` at the back, then put job `99` at the front. Print
   `queued: length <length>, front <front>, back <back>`.
3. Serve two jobs from the front, printing `serving <job>` for each.
4. Add jobs `4, 5, 6, 7` at the back. Print `after adding: length <length>, capacity <capacity>`.
5. With a checked read, try index 2 and index 9 from the front. Print
   `at(<i>) = <job>` on success and `at(<i>) = no such job` on failure.
6. Serve every remaining job from the front until the queue is empty,
   printing `drain:` followed by ` <job>` for each, then a newline.
7. Print `after draining: length <length>`, then try to serve once more and
   print `serve on empty: <the failure's message>`.

## Output

```text
new: length 0, capacity 2
queued: length 4, front 99, back 3
serving 99
serving 1
after adding: length 6, capacity 8
at(2) = 4
at(9) = no such job
drain: 2 3 4 5 6 7
after draining: length 0
serve on empty: popFront from an empty Deque
```
