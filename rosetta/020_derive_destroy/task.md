# Cleanup that runs itself

Objects are allocated in a region of memory (an arena) that is reclaimed all
at once — either reset for reuse, or destroyed. Some objects hold something
the region cannot reclaim on its own (here, simulated file handles and user
sessions), so each kind declares its own cleanup, and the requirement is that
**reclaiming the region runs that cleanup for every such object** — newest
first — without any code that remembers to call it.

- A **handle** has a name; its cleanup prints `  close handle <name>`.
- A **session** has a user name and owns one handle *by value*; its cleanup
  prints `  end session of <user>`, after which the handle it owns is cleaned
  up as well — without the session's cleanup naming it (naming it would clean
  it up twice).

In order:

1. Open handles `a.log`, `b.log`, `c.log`, printing `open handle <name>` for
   each.
2. Print `reset: every tracked object is cleaned up, newest first`, reset the
   region, then print `reset done`.
3. Create a session for `ada` owning the handle `ada.sock` and print
   `opened session for ada on ada.sock`.
4. Print `leaving main: the deferred destroy runs the remaining cleanup`; the
   region is destroyed as the program exits, which cleans up the session.

## Output

```text
open handle a.log
open handle b.log
open handle c.log
reset: every tracked object is cleaned up, newest first
  close handle c.log
  close handle b.log
  close handle a.log
reset done
opened session for ada on ada.sock
leaving main: the deferred destroy runs the remaining cleanup
  end session of ada
  close handle ada.sock
```
