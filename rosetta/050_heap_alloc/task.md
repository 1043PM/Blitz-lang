# A directory tree with parent links

Build an in-memory tree of directory names in which every node knows both its
children and its parent, using plain references in both directions (no
reference counting, no garbage collector). All nodes live in one memory region
that is released as a whole when the tree is no longer needed, so no node is
ever freed on its own and a parent/child reference can never dangle while the
tree is in use.

A node has a name, a reference to its parent (none for the root) and a list
of references to its children.

1. Build the tree: a root with an empty name, children `usr` and `etc`, and
   under `usr` the children `bin` and `lib`, in that order. Each new node is
   created and fully initialized in a single step, in the region supplied by
   the caller, and appended to its parent's list of children.
2. Add one more node, `blz`, under `bin`, this time by allocating a
   zero-filled node in an explicitly named region and assigning its fields one
   by one.
3. Print the tree depth-first, children in insertion order, one node per line:
   two spaces of indentation per level, the node's absolute path, two spaces,
   and `children: <n>`. A path is computed by following parent references up to
   the root; the root's path is `/`.
4. Print `parent of blz is <name>, whose parent is <name>`, found by following
   parent references from the new node.

## Output

```text
/  children: 2
  /usr  children: 2
    /usr/bin  children: 1
      /usr/bin/blz  children: 0
    /usr/lib  children: 0
  /etc  children: 0
parent of blz is bin, whose parent is usr
```
