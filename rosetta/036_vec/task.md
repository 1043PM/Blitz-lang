# A growable array of scores

Use a growable array of 64-bit integers. It keeps a **length** (elements in
use) and a **capacity** (elements that fit before it must grow); appending to a
full array doubles its capacity and keeps every element. Reading by index has
two forms: a direct read for an index the program knows is in range (which
stops the program if that is ever wrong), and a **checked** read that returns
either the element or a failure the caller must handle. Removing the last element is also checked: on an empty array it is a
failure, never a made-up value.

1. Create an empty array with initial capacity 4 and print
   `new: length <length>, capacity <capacity>`.
2. Append `10, 20, 30, 40, 50, 60, 70`, in order. Whenever an append changes
   the capacity, print `push <value>: grew from <old> to <new>`.
3. Print `after 7 pushes: length <length>, capacity <capacity>`.
4. With direct reads, print `first <first>, last <last>, sum <sum of all>`.
5. With checked reads, try index 2 and index 7. Print `at(<i>) = <value>` on
   success and `at(<i>) = no such element` on failure.
6. Remove the last element repeatedly until removal fails, printing
   `popped:` followed by ` <value>` for each removed element, then a newline.
7. Print `after popping everything: length <length>`.

## Output

```text
new: length 0, capacity 4
push 50: grew from 4 to 8
after 7 pushes: length 7, capacity 8
first 10, last 70, sum 280
at(2) = 30
at(7) = no such element
popped: 70 60 50 40 30 20 10
after popping everything: length 0
```
