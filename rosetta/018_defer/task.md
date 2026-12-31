# Release what you acquire, on every way out

Simulate resource handling with printed trace lines. In each part the release
must be written once, next to the acquisition it undoes, and must still happen
on every path out of the code that acquired it.

1. **Nested acquisition.** Acquire A, B and C in that order (print
   `acquire A` etc.), print `work with A, B, C`, then release them in the
   reverse order (`release C`, `release B`, `release A`).
2. **One handle per loop pass.** For `i` from 0 to 2: print `open <i>`, then
   `read <i>`, and release it with `close <i>` before the next pass begins —
   no handle may still be open when the loop ends. Then print `loop finished`.
3. **Release on failure.** `load(text)` prints `acquire record "<text>"`,
   parses `text` as a decimal integer, prints `parsed <n>` and returns `n * 2`;
   the record is released (`release record "<text>"`) whether the parse
   succeeds or fails, and a parse failure's message reaches the caller
   unchanged. The caller prints `load -> <value>` or `load failed -> <message>`.
   Run it for `"21"` and `"2x"`.

Print the section headers shown below.

## Output

```text
-- LIFO
acquire A
acquire B
acquire C
work with A, B, C
release C
release B
release A
-- per iteration
open 0
read 0
close 0
open 1
read 1
close 1
open 2
read 2
close 2
loop finished
-- on success and on `?`
acquire record "21"
parsed 21
release record "21"
load -> 42
acquire record "2x"
release record "2x"
load failed -> invalid character
```
