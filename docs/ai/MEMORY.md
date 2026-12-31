<!-- EVIDENCE(readme-doc-memory): this page is the arena rules and what the compiler rejects -->
# Blitz — Memory & Arena Reference

> For agents writing Blitz: where a program's memory comes from, when it goes, and what
> the compiler refuses. Most of its rules are shown by a test in
> [`test/test_memory_page.blz`](../../test/test_memory_page.blz), in the order of this page, and what a
> run stops by [`test/api_test_memory_page_builds.sh`](../../test/api_test_memory_page_builds.sh). How the
> runtime does it is in [MEMORY_INTERNALS.md](MEMORY_INTERNALS.md), and no program needs it.<!-- NONE -->

---

## Core Principle

Strings, containers and structs made with `T.alloc(a)` take their memory from an
**arena**.<!-- CLAIM(memory-allocates) --> Nothing in an arena is freed by itself, and nothing collects what is no longer
used: it all stays until the arena is reset or destroyed.<!-- CLAIM(memory-freed-whole) -->

1. **A helper that only allocates** declares `allocs` and writes `ambient`: no arena
   to pass.<!-- INTENT -->
2. **An arena you free early** is `mut a = Arena.new(N)` and, on the next line,
   `defer a.destroy()`.<!-- INTENT -->
3. **A block with an arena of its own** is `with arena(N) as a ... end`.<!-- INTENT -->
4. **Work that repeats** (a request, a line, a file) gets a scratch arena that is reset for
   each item, and what must stay is copied out first, `s.clone(keep)`.<!-- INTENT -->

---

## Creating an Arena

`main` and each `test` block have an arena, `ambient`, which they neither make nor
destroy; in any other function `ambient` is an error (L013) until it declares `allocs`
or opens a `with arena` block.<!-- CLAIM(memory-ambient) --> Make an arena where something must be freed
before the program ends:<!-- INTENT -->

```blitz
mut arena = Arena.new(4096)
defer arena.destroy()
```

The number is the size of the first block and no limit: the arena grows when it is full,
and what is already in it doesn't move.<!-- CLAIM(memory-grows) -->

Who makes an arena ends it, on each path out of the function, or it is **L004** (in `main` a `?`
that leaves isn't checked).<!-- CLAIM(memory-l004) -->
A `defer` does that for a `return` and a `?` too.<!-- CLAIM(memory-defer) --> The other two ways are to return the
arena (`-> Arena`) and to pass it by value to a function that destroys it
(`fn finish(a: Arena)`): then the one who gets it must end it.<!-- CLAIM(memory-handed-over) -->

### Allocating structs and buffers

```blitz
struct Node
    text: string
    next: *Node
end

fn build(a: *Arena) -> *Node
    mut n: *Node = Node.alloc(a)                     // `alloc Node { ... }` is the same in `ambient`
    n.text = "root"
    mut marks: Vec<i64> = Vec.filled(a, 32, 0)       // 32 elements, each 0
    marks[31] = 1
    return n
end
```

`T.alloc(a)` gives cleared memory, also after a reset: numbers are 0 and pointers `null`.<!-- CLAIM(memory-cleared) --> Files and `Stdin` are in
[STDLIB.md](STDLIB.md).<!-- NONE -->

---

## Resetting an Arena

`a.reset()` frees all that was allocated in `a`, and `a` is ready for use again.<!-- CLAIM(memory-reset) --> To read
something that was allocated before the reset is a compile error, **L015**:<!-- CLAIM(memory-reset-read) -->

```blitz,fails
fn main()
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    const s = "hello".concat(&scratch, " world")
    scratch.reset()
    println(s)      // ❌ L015: 's' is read after `scratch.reset(…)` on line 5 freed arena 'scratch'
end
```

Copy what must stay, before the reset, into an arena that isn't reset:<!-- INTENT -->

```blitz
fn main()
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    mut kept: Vec<string> = Vec.new(ambient, 4)
    for i in 0 .. 3
        const t = "item".concat(&scratch, f" {i}")
        kept.push(t.clone(kept.arena))   // a container has its arena at hand
        scratch.reset()
    end
    println(kept[2])
end
```

**A container keeps the pointer it is given.**<!-- NONE --> `v.push(t)` with a `t` of `scratch` puts no copy
in `v`, so `v[0]` after the reset is L015.<!-- CLAIM(memory-container-keeps) -->

**The reset counts wherever it runs**: in a helper (`fn clear(a: *Arena)`), in a `with arena`
block, in a `defer` at the end of its block.<!-- CLAIM(memory-reset-places) --> In a loop, it
reaches what the turn before left behind:<!-- CLAIM(memory-reset-loop) -->

```blitz,fails
fn main()
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    mut last: string = "none"
    for i in 0 .. 3
        scratch.reset()
        println(last)       // ❌ L015: the second turn reads what the first one made
        last = "item".concat(&scratch, f" {i}")
    end
end
```

Declare what belongs to a turn inside the loop.<!-- INTENT --> A struct declared outside is good again
in the fields that were assigned since the reset, or whole when it was assigned
whole, `rec = make(&a)` too.<!-- CLAIM(memory-holder-fields) --> Filled through a pointer, `fill(&rec, &a)`, or by a method, `v.push(x)` (after
`v.clear()` too), it isn't: the compiler takes the old contents to be there still, and it is
L015.<!-- CLAIM(memory-holder-calls) -->

```blitz
fn main()
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    for i in 0 .. 3
        scratch.reset()
        mut parts: Vec<string> = Vec.new(&scratch, 4)   // a new one each turn
        parts.push("item".concat(&scratch, f" {i}"))
        println(parts[0])
    end
end
```

---

## Passing Arenas

Pass an arena by pointer, `*Arena`, to a function that frees it or that keeps something for
the caller; a function that only allocates is better with `allocs`.<!-- INTENT -->

### A function that frees the arena of its argument

It may free an arena that it gets as `*Arena`, by value, or in a struct.<!-- NONE --> To hand it memory of
that arena, which it reads after the free, is L015 at the call:<!-- CLAIM(memory-callee-frees) -->

```blitz,fails
struct Ctx
    a: *Arena
end

fn relay(c: *Ctx, s: string)
    c.a.reset()
    println(s)
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut c = Ctx { a: &a }
    const s = "x".concat(&a, "yz")
    relay(&c, s)        // ❌ L015: 'relay(…)' in 'main' frees arena 'a' and may then read 's'
end
```

Read before the free, or hand it memory of another arena.<!-- CLAIM(memory-callee-ok) -->

### Two arena parameters may be one arena

The caller may pass one arena twice, so each call is judged by the arenas it passes:<!-- CLAIM(memory-two-at-call) -->

```blitz,fails
fn tag(keep: *Arena, scratch: *Arena) -> string
    const s: string = "x".concat(keep, "y")
    scratch.reset()
    return s
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    mut b = Arena.new(4096)
    defer b.destroy()
    println(tag(&a, &b))   // two arenas: `s` survives the reset
    println(tag(&a, &a))   // ❌ L015: 'tag(…)' is read in 'main' after `tag(…)` freed arena 'a'
end
```

A struct that holds two arenas often can't be told apart that way: made by a function,
`p.walk.reset()` counts as a free of `p.keep` as well (#1885).<!-- CLAIM(memory-holder-two) --> Pass the arena that is freed
as a parameter of its own.<!-- INTENT -->

### What must not stay with the caller

A function that destroys an arena leaves none of its memory behind: not returned, not in a
field, a `Vec` or a `HashMap` of the caller's.<!-- CLAIM(memory-escape) --> It is L015 at the line that stores it:<!-- NONE -->

```blitz,fails
struct Box
    s: string
end

fn fill(out: *Box)
    mut a = Arena.new(256)
    defer a.destroy()
    out.s = "he".concat(&a, "llo")      // ❌ L015: memory the caller owns would point into arena 'a'
end

fn main()
    mut b = Box { s: "" }
    fill(&b)
    println(b.s)
end
```

The way it is written changes nothing: `*out = v`, `raw(out[0]) = v`, through `&out.s`, through a
pointer that another function handed back, that a `Vec` holds or that a `**Box` leads to.<!-- CLAIM(memory-escape-spelling) --> Take
the caller's arena as a parameter and allocate, or clone, what stays in it.<!-- INTENT --> The other way
round is fine: a table in a scratch arena may hold the caller's pointers.<!-- CLAIM(memory-scratch-table) -->

A helper of your own that returns its argument on one path and a copy on another counts as
returning the argument.<!-- CLAIM(memory-helper-either) --> Clone on each path, or see it as a view.<!-- INTENT -->

---

## A destroyed arena is gone — its handle too

After `a.destroy()`, an allocation in `a`, a reset and a second destroy are L015; so is the owner's
`defer` where a function it called has destroyed the arena.<!-- CLAIM(memory-dead-handle) -->

```blitz,fails
fn zap(a: *Arena)
    a.destroy()
end

fn main()
    mut ar = Arena.new(4096)
    defer ar.destroy()              // ❌ L015: destroys arena 'ar' again after `zap(…)` on line 8 destroyed it
    zap(&ar)
end
```

A function that is meant to end the arena takes it by value, and the owner writes no
`defer`.<!-- INTENT --> A new arena makes the binding good again: `ar = Arena.new(4096)`.<!-- CLAIM(memory-revive) -->

### A moved arena left its binding — the run stops there too

`mut b: Arena = a`, `return a` and `a` passed by value **move** the arena, and to use `a` after that is
L015.<!-- CLAIM(memory-moved) --> While a task that was spawned on it may run, it doesn't move (L021): reset it
first.<!-- CLAIM(memory-moved-task) -->

**An `Arena` is held by a binding or a parameter, and by nothing else.**<!-- NONE --> A field, a union's payload, an
element (`Vec<Arena>`) and a `Result<Arena>` are **L020**: keep the arena in a binding and put a
`*Arena` there.<!-- CLAIM(memory-l020) -->

### A cleanup frees no arena

An object of a `@derive(Destroy)` struct made with `T_allocTracked(&a)` has its `T_destroy` run when
`a` is reset or destroyed, or when its `with arena` block ends: once each, the last made
first.<!-- CLAIM(memory-cleanups-run) --> It frees no arena that it reaches through its object, and it starts no task: **L019**.<!-- CLAIM(memory-l019) -->

```blitz,fails
@derive(Destroy)
struct Conn
    log: *Arena
end

fn Conn_destroy(self: *Conn)
    self.log.reset()    // ❌ L019: it frees an arena it is handed
end

fn main()
end
```

Free the other arena in the function that frees this one, after that free.<!-- INTENT -->

---

## `allocs` effect + `with arena` + `ambient`

A function that declares `allocs` allocates in the arena of whoever calls it, by the name
`ambient`: the arena of the `with arena` block around the call, or else the caller's own
`ambient`.<!-- CLAIM(memory-allocs) -->

```blitz
fn build_name(first: string, last: string) -> string allocs
    return first.concat(ambient, " ")
         |> String.concat(ambient, last)
end

fn main()
    println(build_name("Ada", "L"))              // in main's ambient
    with arena(1024) as a
        const name = build_name("John", "Doe")   // in `a`
        println(name)
    end                                          // `a` is destroyed here
end
```

- What is allocated in the block doesn't leave it: returned, or read after the block through a
  binding or a field from outside, it is L015.<!-- CLAIM(memory-block-escape) -->
- `allocs` beside a `*Arena` parameter is **L009**.<!-- CLAIM(memory-l009) --> A task (`spawn`) of an `allocs` function is
  **L011**: the task makes an arena of its own.<!-- CLAIM(memory-l011) -->
- **An Error's text is the exception**: an `Error(kind, text)` that leaves the function, by `return` or by `?`,
  takes its text along to the caller's arena.<!-- CLAIM(memory-message-moved) --> The function needs one to take it to, `allocs` or a
  `*Arena` parameter, or it is L015.<!-- CLAIM(memory-message-no-owner) -->

---

## String Allocations

| Call | Result |
|---|---|
| `s.clone(a)`, `s.trim(a)`, `s.concat(a, t)`, `s.slice(a, i, j)`, `s.replace(a, x, y)` | a new string in `a`, also where there is nothing to trim or replace<!-- CLAIM(memory-copies) --> |
| `s.view(i, n)`, `s.trimView()` | no copy: it reads the bytes of `s`, and goes with them<!-- CLAIM(memory-views) --> |

A string from a call with an arena needs no `.clone` into the same arena.<!-- INTENT --> To build a string
piece by piece, use a `StringBuilder`, which holds the arena it was made with:<!-- NONE -->

```blitz
mut sb = StringBuilder.new(ambient, 256)
sb.append("Hello")
sb.appendChar(33)                               // one byte: `!`
const first: string = sb.build().clone(ambient)
sb.clear()
sb.append("Bye")
println(first)                                  // Hello!
println(sb.build())                             // Bye
```

**`sb.build()` is no copy today (#1494)**: it reads the builder's own buffer, so a `clear()` with a new
`append` changes the string that was built before, with no error.<!-- CLAIM(memory-sb-build) --> Clone it, as above, or make a new builder
for each string.<!-- INTENT -->

---

## Multi-Arena Pattern

### One arena for each lifetime

A program that goes on for long keeps what stays in one arena and the work of each request in another,
which it resets:<!-- INTENT -->

```blitz
fn main()
    mut request = Arena.new(4096)
    defer request.destroy()
    mut names: Vec<string> = Vec.new(ambient, 8)     // for the whole run
    loop
        match Stdin.readLine(&request, 8192)
            case Ok(line) => names.push(line.trim(names.arena))
            case Error(e) => break
        end
        request.reset()                              // the line is gone, the name is not
    end
    println(names.length)
end
```

An object that lives longer than the arena of what it names holds a number, not a pointer: the
place in a `Vec` that is made anew.<!-- INTENT --> With a pointer field (`players[i].room = Room.alloc(&level)`), each
object needs a new pointer after the reset, from a `for i in 0 .. players.length` that does nothing else;
one that is left out makes a later read L015.<!-- CLAIM(memory-renewed) --> In a program that calls `setOomPolicy` anywhere, that loop is
refused though it is right (#2323).<!-- CLAIM(memory-renewed-policy) -->

### Bulk text: a scratch arena for each item

Each step of `text.toLower(a).split(a, " ")` leaves its result in `a`, so work on many texts in one arena keeps every
step of every text.<!-- NONE --> Make the scratch arena in the function that does one item, and clone what stays:<!-- INTENT -->

```blitz
fn count_words(counts: *HashMap<string, i64>, text: string) -> Result<void>
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    const words: Vec<string> = text.toLower(&scratch).split(&scratch, " ")
    for i in 0 .. words.length
        const word: string = words[i]
        const seen: Result<i64> = counts.get(word)
        if seen.ok
            counts.set(word, seen.value + 1)?                  // keeps the key it has
        else
            counts.insert(word.clone(counts.arena), 1)?        // keeps this key: copy it
        end
    end
    return Ok()
end
```

`insert` keeps the key it is given, so one of the scratch arena is L015; `set` changes the value of a key that is
there, and doesn't keep the key it is given.<!-- CLAIM(memory-insert-set) --> The value is kept by both.<!-- CLAIM(memory-set-value) --> An arena that is made and destroyed for each item is cheap: the
runtime hands its memory to the next one of that size.<!-- CLAIM(memory-chunks-kept) -->

---

## Closures

What a function hands a closure may be freed when the function returns.<!-- NONE --> The closure may read it; to
keep it is L015, at the line that does:<!-- CLAIM(memory-closure-keeps) -->

```blitz,fails
fn each_line(f: fn(string) -> i64) -> i64
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    return f("a line".concat(&scratch, "!"))
end

fn main()
    mut seen: Vec<string> = Vec.new(ambient, 4)
    const n = each_line(fn(s: string) -> i64
        seen.push(s)               // ❌ L015: `scratch` is gone when 'each_line' returns
        return s.length            // to read it is fine
    end)
    println(n)
end
```

Keep a copy: `seen.push(s.clone(seen.arena))`.<!-- INTENT --> A closure that reads a string of an arena which the function
resets before it calls the closure is L015 too.<!-- CLAIM(memory-closure-freed-first) -->

---

## Safe programs that are refused

The checker refuses what it can't show to be safe.<!-- NONE --> Besides the cases above, two are common:<!-- NONE -->

- **It compares no conditions.**<!-- NONE --> A free in one `if` and a read in a second `if` with the opposite condition
  is L015; put the read in the `else` of the first, and it is accepted.<!-- CLAIM(memory-branch) -->
- **What a function stored through a pointer parameter counts to its end**, though it stores something else
  there later (#1137).<!-- CLAIM(memory-stored-twice) --> Store the last value only.<!-- INTENT -->

A function that the checker can't follow is refused whole, **L021**: one is a function that allocates in an arena in which a
task that it spawned allocates too.<!-- CLAIM(memory-l021) --> Give the task an arena of its own.<!-- INTENT -->

---

## What the run checks

The compiler doesn't see every use of freed memory: C code can hide one, and the holes that are known are open
issues (#1095, #1594, #1954, #1571).<!-- CLAIM(memory-open-misses) ref=https://github.com/1043PM/Blitz-lang/issues/1095 --> For those the program itself checks; a stop
names the line, and those that led to it by calls.<!-- CLAIM(memory-stop-line) -->

| The use | `blz run`, `blz test` | `--release` |
|---|---|---|
| a string of an arena that was reset or destroyed | stops | stops<!-- CLAIM(memory-stale-string) --> |
| any other pointer into it: a struct, a `Vec`'s or a `HashMap`'s elements | stops | **not checked**<!-- CLAIM(memory-stale-pointer) --> |
| the bytes of `a.allocBytes(n)` and `a.tryAllocBytes(n)` | not checked (#2318) | not checked<!-- CLAIM(memory-stale-bytes) --> |
| an allocation, a reset or a second destroy of a destroyed arena | stops | stops<!-- CLAIM(memory-dead-stop) --> |
| the binding an arena moved out of | stops | not checked<!-- CLAIM(memory-moved-stop) --> |

### A string read the checker does not see stops at runtime

```
stale: a string read at <site> lives in arena memory that was reset or destroyed after the string was made
```

A string made over bytes with `String.placed(p, n)` stops if `p` is where no allocation of an arena
reached.<!-- CLAIM(memory-placed) --> Only the start is looked at: a length that goes past the allocation is taken, so it is yours to get right
(#2319).<!-- CLAIM(memory-placed-length) --> An allocation of a negative size stops the program, and so does one of 2^40 bytes or
more.<!-- CLAIM(memory-size-limits) -->

### A pointer into an arena is checked at every dereference, in `blz run` and `blz test`

```
stale: a pointer used at <site> points into arena memory that was reset or destroyed after it was made
```

These checks cost time, so measure a program's speed with `--release`.<!-- INTENT --> They are made on 64-bit targets only.<!-- CLAIM(memory-ptr-where) --> For
Windows, a program doesn't link with them today (#2321).<!-- CLAIM(memory-ptr-windows) ref=https://github.com/1043PM/Blitz-lang/issues/2321 -->

### Retired memory

An arena may be reset without end.<!-- CLAIM(memory-reset-for-ever) --> Each time a page of it has been through 65,534 resets (in a release build,
16,777,214), the runtime gives the page back to the system and never uses its address again.<!-- CLAIM(memory-retired) --> So a server that runs
for long uses up addresses, not memory; it matters for a 32-bit target and under `ulimit -v`.<!-- OPINION -->

---

## Lifetime Annotations

Names for how long an arena lives, the longest first, written on parameters:<!-- NONE -->

```blitz
import "std/concurrency.blz"

lifetime global
lifetime session < global
lifetime request < session

fn serve(session: *Arena @session, req: *Arena @request, out: Channel<string>) -> Result<void> performs sync
    const c: Channel<i64> = Channel.new(session, 4)
    c.send(7)?
    spawn(req) work(c, out)            // the channel outlives the task
    return Ok()
end

fn work(c: Channel<i64>, out: Channel<string>) -> Result<void> performs sync
    mut a = Arena.new(1024)
    defer a.destroy()
    out.send("got ".concat(&a, String.fromInt(&a, c.recv(&a)?)))?
    return Ok()
end
```

Two checks read them, and no other does (#1829): a channel that the function made in an arena with a
shorter lifetime name than the task's, and passes to the spawn by the binding it made it in, is **L002** at the `spawn`, and a parameter marked `store` with a shorter life than the arena's is **L001**.<!-- CLAIM(memory-l001, memory-l002) --> A `@request`
string returned as `@global` is accepted, so the names prove nothing about the rest: L015 does that,
from the code.<!-- CLAIM(memory-annotations-only) --> L002 doesn't see a channel that another function returned, one that a
container holds (a `Vec` or a `HashMap`), one made in the `spawn`'s arguments, nor one between two arenas with no lifetime
name (#2317).<!-- CLAIM(memory-l002-vec) -->

---

## Arenas are the concurrency scope

`spawn(&a) work(…)` ties the task to `a`, and `a` isn't freed under it:<!-- NONE -->

- `a.reset()` cancels: in the task, a `send` or `recv` that waits on a channel of `a` returns an Error, `a.checkCancelled()`
  does too, and the reset returns after the task has.<!-- CLAIM(memory-reset-cancels) --> A task that hadn't begun when the reset came
  never runs.<!-- CLAIM(memory-reset-unstarted) -->
- `a.destroy()` waits for the task up to the grace period, then cancels it as a reset does.<!-- CLAIM(memory-destroy-waits) --> The period is 5 seconds, or
  `--task-grace-ms=N`.<!-- CLAIM(memory-grace) --> For work that may take longer, wait for the task's answer on a channel before the destroy.<!-- INTENT -->
- A task that still runs a period after the cancel stops the program, **R001**.<!-- CLAIM(memory-r001) --> So does one that waits on a channel made in
  another arena: the cancel doesn't reach it.<!-- CLAIM(memory-cancel-channel) --> Make a channel that a task waits on in the arena the task is
  spawned on.<!-- INTENT -->

What a task gets by pointer must live until `a` is reset or destroyed, or it is **L018**.<!-- CLAIM(memory-l018) --> A `defer` runs the last one
first, so make the arena of the shared data before the arena of the tasks.<!-- INTENT -->

---

## OOM-Resilient Execution (Resilient Arenas)

An arena has no limit until you give it one, `a.setGrowthCap(n)`: the bytes in use since the last reset, and `0` takes the limit
away.<!-- CLAIM(memory-cap) --> `a.footprint()` is that number now and `a.peak()` the highest it was, so measure `peak()` and set the
cap from it.<!-- CLAIM(memory-peak) -->

What happens at the cap is the arena's policy:<!-- NONE -->

| At the cap | default (`0`, Abort) | `a.setOomPolicy(1)` (Fail) |
|---|---|---|
| a call whose `Result` has the kind `LimitError.ArenaBudget`: `push` and `append` of a `Vec`, `insert` and `refOr` of a `HashMap`, `insert` of a `HashSet`, `pushBack` and `pushFront` of a `Deque` | the program stops, `budget: …` | an `Error`<!-- CLAIM(memory-cap-stops, memory-push-error) --> |
| `a.tryAllocBytes(n)`, `arenaTryAllocTyped(a, n, T)` | the program stops | `null`<!-- CLAIM(memory-try-null) --> |
| any other allocation: `concat`, `sb.append`, `T.alloc`, `v.insertAt`, and a call with another `Result`, as `Crypto.base64Decode` (not the few below that push for you) | the program stops | goes on past the cap, and `a.overflowed()` is true until the next reset<!-- CLAIM(memory-overflowed) --> |

With Fail, a `push` whose `Error` nobody reads leaves its element out, and `a.overflowed()` is true;
`v.extend(&w)`, `.collect()`, `Command.arg` and `.env`, and the headers of `std/http.blz` push in that way, so what they
build may be short (#2336).<!-- CLAIM(memory-fail-short) --> Read `a.overflowed()` at the end of each unit of work, before the reset: a crossing that nothing looked at
stops the program there.<!-- CLAIM(memory-unobserved) -->

`a.setHardCap(n)` is the other limit: past it the program stops under either policy.<!-- CLAIM(memory-hard-cap) --> A system with no memory left
stops it too.<!-- CLAIM(memory-malloc-stops) -->

```blitz
fn worker(text: string) -> Result<i64>
    mut local = Arena.new(1024)
    defer local.destroy()
    local.setGrowthCap(4096)     // without a cap nothing fails
    local.setOomPolicy(1)        // 1 = OomPolicy.Fail
    mut buf: *u8 = local.tryAllocBytes(text.length)
    if buf == null
        return Error(LimitError.ArenaBudget, "the text is over the budget")
    end
    // ... work in `buf` ...
    return Ok(text.length)
end

fn main()
    println(worker("short") ?? -1)                                      // 5
    println(worker("0123456789".repeat(ambient, 1000)) ?? -1)           // -1: 10,000 bytes don't fit
end
```

---

## What the compiler rejects

| Code | Rejects |
|---|---|
| **L001** | a `store` parameter that lives shorter than the arena beside it<!-- CLAIM(memory-row-l001) --> |
| **L002** | a channel that the function made, passed by the binding it was made in to a task whose arena has a longer lifetime name<!-- CLAIM(memory-row-l002) --> |
| **L004** | an arena that some path out of the function neither destroys, returns nor hands on<!-- CLAIM(memory-row-l004) --> |
| **L009**, **L011** | `allocs` beside a `*Arena` parameter; `allocs` as a task<!-- CLAIM(memory-row-l009, memory-row-l011) --> |
| **L013** | `ambient` in a function that has none<!-- CLAIM(memory-row-l013) --> |
| **L015** | memory used after its arena's reset or destroy, or left where it would be; an arena used after its destroy or its move<!-- CLAIM(memory-row-l015) --> |
| **L018** | memory shared with a task that may be freed while the task runs<!-- CLAIM(memory-row-l018) --> |
| **L019** | a cleanup that frees an arena it is handed or starts a task<!-- CLAIM(memory-row-l019) --> |
| **L020** | an `Arena` in a field, a payload, an element or a `Result`<!-- CLAIM(memory-row-l020) --> |
| **L021** | a function that the checker can't follow<!-- CLAIM(memory-row-l021) --> |
