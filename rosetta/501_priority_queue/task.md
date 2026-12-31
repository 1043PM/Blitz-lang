# Priority queue: a binary min-heap

Implement a min-priority queue of 64-bit integers as a **binary heap stored in a
growable array**, and use it to sort.

## The structure

The values live in one contiguous array. The children of the element at index
`i` are at `2i+1` and `2i+2`, so the parent of index `i` is `(i-1)/2`. The
**invariant**: every parent is less than or equal to each of its children, so
index 0 always holds the smallest value. Every operation must leave the
invariant true, and none may search the array.

- **new** — an empty heap.
- **push(x)** — insert `x`, repairing only the positions the insertion can have
  disturbed (the path from the new element toward the root).
- **pop** — remove and return the smallest value. The array stays contiguous,
  with no hole, and the invariant holds again on return. Popping an empty heap
  is an error the caller receives, never a made-up value.
- **peek** — return the smallest value without removing it. Also an error on an
  empty heap.
- **sort(values)** — return a new array holding the values in ascending order,
  produced ONLY by pushing every value into a fresh heap and popping them all.
  It is correct exactly when push and pop agree about the invariant, which is
  why no other sorting method may be used.

## The program

Build the input `5 3 8 1 9 2 7`. Print it, push every value into a heap and
print its peek, print the sorted sequence, then pop from an empty heap and
print the error it reports.

## Output

```text
input:  5 3 8 1 9 2 7
peek:   1
sorted: 1 2 3 5 7 8 9
pop on empty heap: the heap is empty
```
