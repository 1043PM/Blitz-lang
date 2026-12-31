# Blitz — Memory Internals

> Read this before you change the compiler (`src/`), the runtime (`lib/preamble.h`) or the stdlib (`std/`) where memory is concerned.<!-- INTENT --> Writing Blitz needs [MEMORY.md](MEMORY.md), not this file.<!-- NONE -->

---

## The C runtime: `lib/preamble.h`

The declarations, the structs and their comments are in `lib/preamble.h`.<!-- NONE -->

### The chunk list

An `Arena` is a list of chunks, and an allocation that does not fit the current one takes another.<!-- CLAIM(memint-chunks) --> The new chunk holds at least the request and at least the size given to `Arena.new`.<!-- CLAIM(memint-chunk-size) --> Growth links a new chunk and leaves earlier allocations where they are, so a pointer from an earlier chunk stays good until the arena is reset or destroyed.<!-- CLAIM(memint-stable) -->

`arena_alloc_aligned`, under `allocBytes`, does not clear what it returns, and the typed forms a program uses (`arenaAllocTyped`) do.<!-- CLAIM(memint-cleared) --> std/'s containers use `__arena_alloc_uncleared`, `__arena_try_alloc_uncleared` and `__arena_try_extend_uncleared`, which leave memory as it was.<!-- CLAIM(memint-uncleared) --> Write each element before it is read where you use one.<!-- INTENT --> A program cannot write those names (`E_RESERVED_NAME`).<!-- CLAIM(memint-reserved) --> `__arena_try_extend_uncleared` also takes a smaller size and gives back what the buffer had past it.<!-- CLAIM(memint-shrink) -->

Clearing those buffers cost up to 15.4% more instructions where a buffer grows, and 31% more peak memory on `benchmark/arena_memory/w1_vec`, which is why std/ takes them uncleared (2026-12-23).<!-- CLAIM(memint-m-uncleared) ref=https://github.com/1043PM/Blitz-lang/issues/2362 -->

The arena's `memory`, `capacity` and `offset` cache the current chunk, and `offset` is written back to the chunk when the arena leaves it or resets.<!-- CLAIM(memint-cache) --> A cap counts bytes in use, the chunks before the current one plus `offset`.<!-- CLAIM(memint-cap) --> The fast path tests no cap: `capacity` is set to where the nearest cap is reached, so the slow path decides.<!-- CLAIM(memint-cap-end) -->

### Alignment comes from the type, never from a constant

Pass `_Alignof(T)` where you know `T`.<!-- INTENT --> `BLITZ_ALIGN` is the fallback for a caller with no type, and is the `_Alignof` of a union of the widest scalars.<!-- CLAIM(memint-align) --> Do not take it from `max_align_t`, which is wider because of `long double`, a type Blitz does not have.<!-- INTENT -->

A fixed alignment can only be too large, and a bump allocator pays for it in pages touched: on 10M nodes, aligning to the type instead of a fixed 16 took 118.6 ms to 89.9 ms and peak RSS from 314 MB to 236 MB (2026-08-17).<!-- CLAIM(memint-m-align) ref=https://github.com/1043PM/Blitz-lang/issues/2362 -->

### What a reset does

`Arena_reset` keeps the first chunk, frees the rest, and is where the tasks spawned into the arena are joined:<!-- CLAIM(memint-reset-keeps) -->

1. It sets `cancelling`, wakes what waits on the arena's channels, and waits for its tasks up to the arena's grace period (5000 ms unless set).<!-- CLAIM(memint-join) --> The wait is on a condition variable, since `pthread_timedjoin_np` is not portable.<!-- CLAIM(memint-cv) -->
2. A task still running then stops the program with **R001**, because the reset would hand on memory that the task reads.<!-- CLAIM(memint-r001) --> The task is not cancelled with `pthread_cancel`, which was tried: it waits for a cancellation point that a computing loop never reaches (2026-11-07).<!-- CLAIM(memint-m-cancel) ref=https://github.com/1043PM/Blitz-lang/issues/2362 -->
3. It moves a held Error message out of the arena into the function's owner arena (MEMORY.md, "An Error's message").<!-- CLAIM(memint-err) -->
4. It runs the arena's cleanups, last registered first, until the list is empty.<!-- CLAIM(memint-cleanups) -->
5. It records the peak and the budget, then clears the offset and `cancelling`.<!-- CLAIM(memint-after) -->

A reset or destroy of an arena whose cleanups are running returns at once, and the running free finishes it.<!-- CLAIM(memint-reentrant) -->

### The poisoning measurement build

A reset keeps the first chunk, so a read after it usually finds the old bytes.<!-- CLAIM(memint-stale) --> Compiled with `-DBLITZ_ASAN_POISON`, a reset fills and frees every chunk and starts on a fresh one, so the same read fails under `-fsanitize=address`.<!-- CLAIM(memint-poison) --> Do not set it outside a measurement tool.<!-- INTENT -->

`tools/asan_truth.py` builds it by gcc and by clang, and a program reads freed memory when either build's run says so.<!-- CLAIM(memint-truth) --> Both are used because gcc at `-O0` under AddressSanitizer leaves a load unchecked after a call whose struct result is stored (2026-12-18).<!-- CLAIM(memint-m-two-compilers) ref=https://github.com/1043PM/Blitz-lang/issues/2362 --> `tools/l015_grid.py --full` checks each verdict of the L015 grid that way, with the lifetime checks off.<!-- CLAIM(memint-grid) -->

### The dangling-pointer scan build

This build looks for a pointer that is kept and not read yet, which the poisoning build does not show.<!-- CLAIM(memint-scan) --> Compiled with `-DBLITZ_DANGLE_SCAN`, the runtime retires each chunk an arena gives up and never hands its range to an arena again.<!-- CLAIM(memint-retire) --> It reads what each arena handed out, at its reset or destroy and at exit, for a word that holds a retired address.<!-- CLAIM(memint-read) -->

The read stops at what was handed out, not at a chunk's capacity: read to capacity, one compile's 4,267 resets of a 105 MB arena read 447 GB (2026-11-27).<!-- CLAIM(memint-m-offset) ref=https://github.com/1043PM/Blitz-lang/issues/2362 --> For the same reason an arena of this build starts small and grows by doubling: with only the read bounded, chunk takes were 72 s of a 78 s compile (2026-11-27).<!-- CLAIM(memint-m-takes) ref=https://github.com/1043PM/Blitz-lang/issues/2362 -->

`tools/dangle_scan.sh` runs the program twice, as the kernel places it and with address randomisation off, and keeps a word only where both runs agree, since an integer can look like an address.<!-- CLAIM(memint-two-layouts) --> It builds with `-ftrivial-auto-var-init=zero`, `-fzero-init-padding-bits=all` and `-fno-tree-sra`, so that bytes the program never wrote hold no old pointer.<!-- CLAIM(memint-zero) --> The third is there because GCC otherwise copies a struct field by field, and the padding of the copy keeps what was there.<!-- CLAIM(memint-sra) --> Without the first two, one run over `src/parser_test.blz` read 15,313 words that looked like pointers, all stack garbage (2026-11-17).<!-- CLAIM(memint-m-garbage) ref=https://github.com/1043PM/Blitz-lang/issues/2362 --> Whether a C compiler fills the padding of an initializer is its choice (GCC 16 left it, GCC 15 filled it), so the self-test's control takes its undefined bytes from an automatic that nothing initialized (2026-11-22).<!-- CLAIM(memint-m-padding) ref=https://github.com/1043PM/Blitz-lang/issues/2362 --> A read that comes up short of what its arena handed out is counted as `lost`, and the scan fails on it.<!-- CLAIM(memint-lost) --> Put `__BLZ_DANGLE_SYNC` where new code moves an arena's offset.<!-- INTENT -->

`blz check` fails on an `unkept` free in `src/` or `std/` with no row in `tools/unkept_scan.tsv`, with a row whose free the scan did not see run, or with a row that has a word kept, and it fails on a row that no free is written for.<!-- CLAIM(memint-unkept) --> The workflow `weekly-dangle-scan.yml` runs `tools/dangle_scan.sh --corpus` and opens an issue on a word kept.<!-- CLAIM(memint-weekly) --> The scan does not see a word overwritten before its holder is read, nor a pointer held only in a local or a register.<!-- CLAIM(memint-limits) --> It does not read the stack because the slots of a call that returned are never cleared (2026-11-17).<!-- CLAIM(memint-stack) ref=https://github.com/1043PM/Blitz-lang/issues/2362 -->

Its self-test runs first: a planted pointer must be kept and its control must be clean.<!-- CLAIM(memint-selftest) -->

---

## Channels carry a bounded slab pool

A `Channel<T>` whose `T` copy allocates has one slab arena for each place in its buffer (one for a rendezvous), made by the first send into it.<!-- CLAIM(memint-slabs) --> A send copies the payload into a slab, and the receiver's drain resets it, keeping at most 64 KB.<!-- CLAIM(memint-slab-reset) --> A `Channel<T>` of a plain bit copy, such as `Channel<i64>`, has no slabs.<!-- CLAIM(memint-scalar) -->

Slabs start small and are made on first use because slabs of 64 KB made with the channel reserved 655 MB for `Channel.new(10000)` before anything was sent (2026-10-26).<!-- CLAIM(memint-m-slabs) ref=https://github.com/1043PM/Blitz-lang/issues/2362 --> Making the 64 KB slabs lazily, without starting them small, was tried and was slower for `bgrep`, 78.6 ms against 71.5 ms (2026-10-26).<!-- CLAIM(memint-m-lazy) ref=https://github.com/1043PM/Blitz-lang/issues/2362 -->

---

## `Arena.allocNode` is the compiler's own

`Arena.allocNode` is declared in `src/parser.blz`, not in `std/`: the compiler uses it to build AST nodes.<!-- CLAIM(memint-allocnode) --> A program allocates a struct with `Foo.alloc(arena)` or `alloc Foo {...}`, and `n` elements with `Vec.filled(arena, n, x)`.<!-- NONE -->

---

## The stdlib side of the scratch-arena pattern

`String_split` copies the text once, ends each piece with a NUL, and hands the pieces out from the arena, so they outlive the source.<!-- CLAIM(memint-split-copy) --> Its list grows where it stands at the end of the arena and gives back what it did not fill, and it is counted where the chunk or a cap leaves no room to grow in place.<!-- CLAIM(memint-split-grow) -->

`split` once allocated each piece between two pushes, so doubling stranded every old buffer; sizing its list cut a single-arena pipeline from 122.7 MB to 72.9 MB (2026-08-17).<!-- CLAIM(memint-m-split) ref=https://github.com/1043PM/Blitz-lang/issues/2362 --> A non-copying `split` was measured and declined at 57.2 MB (72.9 MB copying) against 8.1 MB for a scratch arena per item, since what is left is the list of entries and not the bytes of the pieces (2026-08-17).<!-- CLAIM(memint-m-nocopy) ref=https://github.com/1043PM/Blitz-lang/issues/2362 -->

Size a `Vec` from a count you already have, because a doubling that cannot extend in place leaves the old buffer in the arena.<!-- INTENT -->

Do not make `split` borrow from its source, or add a second borrowing form: each caller would have to outlive the source, and a borrowed piece does not end in a NUL.<!-- INTENT -->
