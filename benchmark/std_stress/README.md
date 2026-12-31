# std stress — every container under a long-lived program's load

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

`blz check` proves a container is correct; it cannot show what the container costs
once a program has run for a while. These programs put each container of `std/` under
the three loads a long-lived program applies, and `run.py` measures what the process
cannot see about itself: peak RSS and minor page faults, from `wait4()` on a child
forked by a C helper (a child forked from Python inherits Python's ~12 MB floor).

```bash
python3 benchmark/std_stress/run.py            # the whole table, needs build/blitzc
python3 benchmark/std_stress/run.py hashmap_churn vec_grow
```

The three loads, and what must hold under each:

| load | the program | what must hold |
|---|---|---|
| **churn** — a constant live set, many items passing through | `*_churn.blz` | capacity follows the live count, never the churn; time per op is constant |
| **growth** — from the default hint to N live items | `*_grow.blz`, `vec_grow_reset.blz` | the footprint is at most the documented ~2x of the final buffer (a doubling that cannot extend in place leaves the old one in the arena; past the chunk size every other one extends in place, R97), and a reset loop of it does not fault its chunks in again every round |
| **scratch** — per-item work in a `with arena` block | `string_scratch.blz`, `json_churn.blz` | RSS stays at the floor; `string_naive.blz` is the same work without the idiom, to quantify what it saves |

`baseline.blz` is the empty program: the floor every other number is read against.

## Baseline on master `c917b4f0` (this machine, gcc 16.2, -O3; #596 landed)

| program | peak RSS | own account | verdict |
|---|---|---|---|
| `baseline` | 2.1 MB | — | the runtime's floor |
| `hashmap_churn` | 2.2 MB | 1 000 live → 4 096 slots, 32 ms | flat — was **26.1 MB / 524 288 slots** on `ef11c63a`, the defect #596 fixed (#597) |
| `hashset_churn` | 2.1 MB | 1 000 live → 4 096 slots, 37 ms | flat — same table, same fix (was 19.0 MB) |
| `hashmap_string_churn` | 2.3 MB | 1 000 live string keys, 1M distinct through, 154 ms | flat with slot-owned key buffers; ~50 ns per insert+remove+has is the string hash |
| `hashmap_grow` | 98.1 MB | 1M live → 2 097 152 slots, 77 ms | 2x the 48 MB final table, as documented; the slot state is 8 B for three values — #600 makes it 1 B (70.0 MB, 58 ms) |
| `vec_churn` (stack) | 2.0 MB | 1 000 live, 1M push/pop, 5 ms | flat |
| `vec_churn` (queue) | — | 1 000 live, 100k push + removeAt(0), 46 ms | O(live) per op; fine at 1 000 |
| `vec_queue_large` | 3.7 MB | 100 000 live, 10k ops, **454 ms** | **45 µs per op** — std has no O(1) queue (no deque / ring) |
| `vec_grow` | 17.6 MB | 1M i64 → 8 MB live, 6 ms | ~2x, as documented |
| `vec_struct_grow` | 126.8 MB | 1M 64-byte structs → 64 MB live, 40 ms | ~2x, as documented; 40 ns per push of 64 B |
| `pool_churn` | 2.0 MB | 1 000 live, 1M insert/remove, every stale key refused, 8 ms | flat |
| `pool_with_vs_getset` | 2.0 MB | 1M updates of a 64 B entry: get+set 5–14 ms, `Pool_with` 1 ms | both negligible; copying the value is not where a Pool program's time goes |
| `stringbuilder_reuse` | 4.1 MB | clear+append ×1M: 64 B stays 64 B; grow to 1 MB | flat; grow is 2x as documented |
| `buffer_reset` | 4.1 MB | reset+write ×1M: 64 B stays 64 B; grow to 1 MB | flat; grow is 2x as documented |
| `string_scratch` | 2.1 MB | 1M items, 163 ms | flat — the idiom holds |
| `string_naive` | **213.0 MB** | the same work in main's arena, 150 ms | by design; this is what the idiom saves |
| `json_churn` | 2.0 MB | 100k parses in scratch arenas, 54 ms | flat |
| `json_stringify_grow` | **251.5 MB** | 100k objects built, stringified (5.2 MB of text) and parsed back, 135 ms | **1.25 KB of tree per 52-byte object, each way**: `JSONNode` is 88 B and carries every payload's fields; see candidates |
| `channel_churn` | 2.2 MB | 1M i64 messages, capacity 256, 116 ms | flat |
| `channel_struct_churn` | 2.4 MB | 200k struct+string messages through the slab, 86 ms | flat; ~430 ns per message |

## Checklist

Measured, and what each measurement asks for next:

- [x] `HashMap` churn — defect, fixed and landed: #596 (issue #597), in-place rebuild when the 70% is tombstones
- [x] `HashSet` churn — inherits the fix by delegation, confirmed on the branch
- [x] `Pool` churn — flat
- [x] `Vec` stack churn — flat
- [x] `StringBuilder` reuse — flat
- [x] `Buffer` reset — flat
- [x] `Channel` throughput — flat
- [x] JSON parse in scratch arenas — flat
- [x] per-item string work, scratch vs naive — the idiom saves 211 MB per million items
- [x] `Vec` growth — 2x, documented
- [x] `HashMap` growth — 2x, documented
- [x] **candidate:** `HashMap.state` 8 B → 1 B per slot — done in #600 (opens language line 0.11, the field's signature was frozen with 0.10): `hashmap_grow` 98.1 MB → 70.0 MB, 73 ms → 58 ms
- [ ] **candidate:** a queue with O(1) at both ends (`Deque<T>` / ring buffer) — `vec_queue_large` shows 45 µs per op at 100k live with `Vec.removeAt(0)`; a FIFO is a common shape (BFS, work queues, LRU order) and std has none
- [x] **candidate:** `Vec` / `StringBuilder` / `Buffer` growth strands the old buffer (2x) — measured (R97): past the chunk the extend failed at every doubling, because the buffer filled the exact-size chunk it moved into. A growth's chunk now holds twice the request, so every other doubling extends in place: `w1_vec` 206.6 → 164.1 MB, `vec_struct_grow` 127.3 → 84.4 MB, `vec_grow` 17.7 → 15.0 MB, `stringbuilder_reuse` / `buffer_reset` 4.0 → 3.4 MB, and the new `vec_grow_reset` 169,023 → 1,589 faults, 280 → 89 ms. In the compiler the extend fails because the buffer is not the arena's last allocation (267,050 of 267,057), which no reserve reaches
- [ ] **candidate:** release the buffer a move leaves behind (still 1.72× live on average against `realloc`'s 1.0×) — needs the rule that a Vec's old buffer is not readable after its growth first (R97, "What stays")
- [x] `HashMap<string, _>` churn with distinct string keys — flat with slot-owned key buffers; the string hash is ~50 ns per op
- [x] `Pool_with` vs `get`/`set` — 1 ms vs 5–14 ms per 1M updates of 64 B; neither matters
- [x] `Vec` of 64-byte structs — 2x growth as documented, 40 ns per push
- [x] `Channel` with struct+string payloads — flat, ~430 ns per message through the slab
- [x] `JSON_stringify` / build / parse at 100k objects — **251 MB for 5.2 MB of text**
- [ ] **candidate:** `JSONNode` is 88 bytes and every node carries the fields of every payload kind (string, f64, i64, bool, children, keys, values). A 52-byte JSON object costs ~1.25 KB of tree, so a 5 MB document is ~120 MB parsed. A node whose payload is a union of its kinds (or kind-specific nodes behind one pointer) would be ~40 B; the parser's kv arrays (`child_cap` doubling) are the rest. Measure with `json_stringify_grow` before and after
- [ ] wire the table into the nightly: `bench.py` already measures every `benchmark/*/*.blz`, so RSS and faults of these programs are tracked from the first nightly after this lands; the per-program "own account" line is not, yet
