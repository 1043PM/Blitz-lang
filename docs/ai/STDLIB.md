<!-- EVIDENCE(readme-doc-stdlib): this page covers strings, collections, math, I/O, net and crypto -->
# Blitz — Standard Library Reference

> This page has not been checked against the code yet.

> For AI agents. Covers all built-in functions and standard library modules.

---

## How to read this file — every entry is a CALL, not a declaration

Each table's first column is the **canonical call spelling**: the receiver on the
left of the dot, the remaining arguments in the parens. That is what you write.

```blitz
fn shout(arena: *Arena, s: string) -> Result<i64>
    const loud: string = s.trim(arena).toUpper(arena)   // ✅ receiver form
    mut parts: Vec<string> = loud.split(arena, " ")
    parts.push("!")
    return Ok(parts.length)
end
```

Underneath, every one of these lowers to a **flat C symbol** — `s.concat(a, b)`
emits `String_concat(a, s, b)` — and that underscore spelling is what you will
see in `std/*.blz` declarations, in emitted C, and in a GCC error message. It is
the **declaration** spelling. It is not a call spelling, and `blz lint-docs`
fails a doc that uses one as a call.

Three mechanical rules produce the whole surface:

1. **The receiver takes the dot.** A parameter whose type names the function's
   prefix moves left of the dot: `v.push(x)`, `m.get(k)`, `b.readU8()`,
   `conn.send(data)`. A **numeric** receiver resolves the suffix form instead —
   `x.sqrt()` is `sqrt_f64`, `n.abs()` is `abs<i64>`.
2. **No receiver → the namespace form**, an uppercase-initial name before the
   dot: `File.read(arena, path)`, `JSON.parse(arena, src)`,
   `String.fromInt(arena, n)`. `Recv.method` means exactly `Recv_method`, so
   this covers every module whose functions take no value of their own type.
3. **The arena hoists ahead of the receiver.** A callee whose first parameter is
   `*Arena` keeps it first: `s.concat(arena, b)` → `String_concat(arena, s, b)`.
   Read off the signature, so it is uniform.

**The exceptions — where the underscore form IS the call.** Two shapes cannot
take a dot, and each is marked in place below:

| Shape | Entries | Why |
|---|---|---|
| The method name **starts with a digit** | `Http_200`, `Http_400`, `Http_404`, `Http_500` | `Http.200(` is not an identifier |
| A **free function** with no owning type | `print`, `println`, `exit`, `sleep`, `panic`, `gcd`, `lcm`, `abs`, `min`, `max`, `clamp`, `sign`, `Random.seed`, `Random.float`, `Random.range`, `Time.sleepMillis`, `arena_alloc`, `Arena.tryAllocBytes`, `Memcpy`, the `blitz_*` runtime FFI | There is no receiver and no namespace to name; the bare name is the only spelling |

---

## Built-in Functions (always available, no import needed)

### I/O

| Call | Returns | Description |
|------|---------|-------------|
| `print(x)` | — | Print, **no** trailing newline |
| `println(x)` | — | Print + newline |

> **One `print`, one `println`.** They differ only by the trailing newline; the
> argument type is dispatched by the preamble's `_Generic` macro, so there is no
> typed variant to choose between and no way to pick the wrong one. An aggregate (struct, union, machine) or a pointer is rejected at
> typecheck with **`E_PRINT_ARG`** — build the text with an f-string instead,
> which is the one path that renders a struct (via `@derive(Show)`). The
> five double-underscore `__print_*__` aliases were REMOVED (Round 46): each
> expanded to the same `printf` as `print`/`println`, and the compiler's own
> source used them 580 times against 0 uses of `print` — so `src/` taught a
> spelling that appeared in no document.

### Memory

| Call | Returns | Description |
|------|---------|-------------|
| `Arena.new(size: i64)` | `Arena` | Create a new arena. The size is the first chunk, not a limit — an arena grows on demand |
| `arena.reset()` | — | Reset the arena (O(1) free); fires tracked destructors, clears the overflow mark |
| `arena.destroy()` | — | Consume the linear handle: reset, then free the backing chunks. Pair every `Arena.new` with `defer arena.destroy()` (**L004**) |
| `alloc Foo { … }` | `*Foo` | Allocate **and** initialize into the ambient arena — the canonical heap form |
| `Foo.alloc(arena)` | `*Foo` | Zero-initialized allocation, auto-generated per struct. The explicit-arena primitive. A keyword is a member name in member-access position, so `alloc` takes the dot like any other method |
| `arenaAllocTyped(a, n, T)` | `*T` | Room for `n` values of the type `T`, cleared: a number is 0 and a pointer `null` until it is stored |
| `(a: *Arena).allocBytes(size: i64)` | `*u8` | Raw byte allocation, not cleared. A free function; for a type, the forms above |

### System

| Call | Returns | Description |
|------|---------|-------------|
| `exit(code: i64)` | — | Exit process with code (`performs unsafe`) |
| `sleep(seconds: i64)` | — | POSIX `sleep(3)` — whole **seconds** only (`performs time`) |
| `panic(reason: string)` | — | Print panic + exit(1) |

> `wait` was documented here as "alias for sleep" but no declaration ever backed
> it — calling it is `E_UNKNOWN_FN`. For sub-second delays use `Time.sleepMillis`
> (`std/concurrency.blz`); it also covers everything `sleep` does.

### Random (see `std/math.blz` for the full math module)

| Call | Returns | Description |
|------|---------|-------------|
| `Random.seed()` | — | Seed the PRNG from OS time (call once in main); `performs rng` |
| `Random.float()` | `f64` | Uniform float in [0.0, 1.0) |
| `Random.range(lo: i64, hi: i64)` | `i64` | Uniform integer in [lo, hi) |

> The PRNG is an xorshift seeded from the clock: every program started in the same second
> draws the same sequence. For anything an adversary must not predict — a key seed, a
> token, a nonce — use `Crypto.randomBytes` / `Crypto.randomHex` (`std/crypto.blz`).

---

## `std/error.blz`

**In the prelude** — every file outside `std/` sees this module without an `import` line ([SYNTAX.md §16](SYNTAX.md)).

The kinds of failure that belong to no one module: each member is a kind for `Error(kind, text)`
and for an arm `case Error(LookupError.NoSuchKey, e)`. A program may fail with them too.

| Enum | Members | A failure of that kind |
|---|---|---|
| `StreamEnd` | `Reached` | the stream has nothing more to give |
| `LookupError` | `NoSuchIndex`, `NoSuchKey`, `Empty`, `NoMatch` | a container holds nothing at what was asked for |
| `LimitError` | `ArenaBudget`, `PoolFull`, `BufferTooSmall` | no room for one more |
| `NumberError` | `NotANumber`, `OutOfRange`, `DivisionByZero` | a text that is no number, or an operation whose exact result its type can't hold or that has none |
| `MachineError` | `Refused` | an event that the machine's state, or a `when` guard, does not admit |
| `SystemError` | `Refused` | the system refused a request that names no file, host or program |

The other kinds are declared in the module that fails with them:

| Enum | Declared in | Members |
|---|---|---|
| `FsError` | `std/io.blz` | `NotFound`, `AlreadyExists`, `Denied` (the system), `OutsideGrant` (the program's own `allow`), `WrongType` (a folder for a file, or the reverse), `InvalidPath` (no path can be so: a NUL, too long, a loop of links), `NoSpace`, `CrossDevice`, `BrokenPipe`, `Other` |
| `TimeError` | `std/io.blz` | `Malformed`, `NoSuchDate`, `OutOfRange` |
| `TaskError` | `std/concurrency.blz` | `Cancelled` (its arena is being reset), `ChannelRetired` (the channel's arena was) |
| `NetError` | `std/net.blz` | `HostNotFound`, `Refused`, `Unreachable`, `AddressInUse`, `InvalidAddress`, `Denied`, `OutsideGrant`, `WouldBlock`, `Closed`, `TooLong`, `Other` |
| `WsError` | `std/ws.blz` | `NotAnUpgrade`, `BadProtocol`, `TooLong`, `Truncated`, `Closed` |
| `ProcessError` | `std/process.blz` | `NotFound`, `Denied`, `OutsideGrant`, `InvalidArgument`, `InputClosed`, `Lost`, `Other` |
| `JSONError` | `std/json.blz` | `Truncated` (more text could mend it), `Malformed` |
| `CryptoError` | `std/crypto.blz` | `Malformed` |
| `AssertError` | `std/test.blz` | `Failed` |

**Three rules hold in all of `std/`:**

- **A signature says which kinds a call fails with.** `Result<string, StreamEnd \| FsError>`:
  any member of those. The text is for people, and may change; a program decides by the kind.
- **The end of a stream is `StreamEnd.Reached`, and a failed read never is:** a loop that reads
  to the end stops at that kind and hands any other on. A peer that leaves inside a message
  cut it, and that is `NetError.Closed`.
- **`Other` is a failure that no program acts on by kind.** Its text says what the system said.

```blitz
// A file that isn't there is an answer here; any other failure is the caller's.
fn port_line(arena: *Arena, path: string) -> Result<string>
    match File.read(arena, path)
        case Ok(text) => return Ok(text)
        case Error(FsError.NotFound) => return Ok("port 8080")
        case Error(e) => return Error(e)
    end
end

fn main()
    println(port_line(ambient, "none.conf")?)
end
```

---

## `std/io.blz`

**In the prelude** — every file outside `std/` sees this module without an `import` line ([SYNTAX.md §16](SYNTAX.md)).

### File I/O & Metadata

| Struct | Fields | Description |
|--------|--------|-------------|
| `FileStat` | `size`, `mtimeNs`, `ctimeNs`, `isDir`, `isFile`, `mode`, `dev`, `ino`, `owner` | File status metadata returned by stat. The times are nanoseconds since 1970: when its bytes were last written, and when its bytes, mode, owner or names last changed. Two paths with the same `dev` and `ino` name one file; `owner` is its owner's number (-1 on Windows, where an owner has none); `mode` is the permission bits (`st_mode & 0o7777`), `0o600` for a file only its owner may read and write. On Windows every field is read from one handle and `mode`'s bits from the file's DACL, not the C runtime's `st_mode` (which replicates the read-only attribute to every class): entries in order, the first that decides a right deciding it; owner = the owner SID and OWNER RIGHTS, group = the primary group SID, other = Everyone, Authenticated Users and BUILTIN\Users (which count for owner and group too); r/w/x = `FILE_READ_DATA` / `FILE_WRITE_DATA` / `FILE_EXECUTE` (a directory: list / add file / traverse). An entry for another SID (SYSTEM, Administrators, a named account) grants no bit, as an extra ACL entry does not show in a POSIX mode; a NULL DACL is `0o777`; the read-only attribute clears the w bits of a file; a descriptor the process may not read fails the stat |

`File.stat` is how a program learns these of a real file. `FileStat.new(size: i64, mtimeNs: i64, is_dir: bool, is_file: bool, mode: i64)` builds one that describes a file that does not exist, for a test of code that takes a `FileStat`.

No value carries a `File` type — a handle is a bare `i64` — so this whole module
uses the **namespace form**.

Every command here returns `Result<void>` and declares `performs fs`, which makes
it **must-use**: the returned error is the only report a filesystem failure ever
makes, so a bare `File.write(...)` reads exactly like a successful one. Consume it
with `?`, or bind it and branch on `.ok`.

Every Error the OS causes names the operation, the path and the OS's reason in one
shape — `cannot open '/no/such': No such file or directory`, `cannot write
'/dev/full': No space left on device`, `cannot create directory 'a/f': Not a
directory` — so `?` hands the caller a message it can print unchanged. A path the
program's grant refuses says so instead: `open 'x': outside this program's grant (…)`.

Every call that takes a path marks it `@path`, so a file's `allow fs path(...)`
grant constrains it; the ones that **write** the file it names — `File.write`,
`File.openWrite`, `File.openAppend`, `File.createOwnerOnly`, `File.remove`, `File.rename` (both paths),
`File.createExclusive`, and `Dir.create` in `std/os.blz` — also carry `@writes`.
A program that reaches one of those with no `path(...)` grant on the call's path
is **`E_GRANT_REQUIRED`** (R73 D1: a program that writes says where;
IDIOMS "Capability grants"). The rest only examine their path.

| Call | Returns | Description |
|------|---------|-------------|
| `File.read(arena: *Arena, path: string)` | `Result<string, FsError>` | Read a file to its end, whatever size the system gives for it: a file of `/proc` says 0. One whose reader is left waiting for more, such as `/proc/kmsg`, has no end and is an `Error` |
| `File.write(path: string, content: string)` | `Result<void, FsError>` | Write a string to a path, creating/truncating it. Ok only when every byte reached the file: a short write or a refused flush at the close is `cannot write '<path>': <strerror>` (`No space left on device` on `/dev/full`) |
| `File.openWrite(arena: *Arena, path: string)` | `Result<File, FsError>` | Open for writing: creates the file, or truncates it to empty. The Error carries `strerror(errno)` and the path (`cannot open 'p' for writing: No such file or directory`), held in `arena` |
| `File.openAppend(arena: *Arena, path: string)` | `Result<File, FsError>` | Open for appending: creates the file when missing, never truncates; every write lands at the end. Same Error text, `for appending` |
| `File.createOwnerOnly(arena: *Arena, path: string)` | `Result<File, FsError>` | Create a file only its owner may read and write: `open(2)` with `O_CREAT \| O_EXCL` and mode `0o600`, so the mode is set at creation and the file never exists wider. An existing path is refused (`cannot open 'p' for owner-only creation: File exists`) and left as it was — `open` applies a mode only to a file it creates. To replace a secret, create the new one beside it and `File.rename` it over the old. On Windows the file is created by `CreateFileA` with `CREATE_NEW` and a protected DACL that grants `FILE_ALL_ACCESS` less `FILE_EXECUTE` (`0x1f01df`) to the creating user alone, owner included — Windows' form of `0o600`, which `FileStat.mode` reads back from the DACL as `0o600` |

| `f.writeStr(arena: *Arena, data: string)` | `Result<void, FsError>` | Write a string to an **open** `File`. A write the OS refuses is `cannot write <N> bytes to the file: <strerror(errno)>`, held in `arena`; a successful write allocates nothing. A write the stream only buffered is `Ok` and can still fail at `f.close()`. Not an alias for `File.write` — that one takes a path |
| `f.close()` | `Result<void, FsError>` | Close an open `File` — pair every open with `defer f.close()?`, which makes a refused flush the function's Error. `fclose` flushes what the stream still holds, so a refused flush (`No space left on device`, an I/O error) is the last report a written file makes: `cannot close the file`, a literal, because an FFI builtin's Error is static and a `File` carries no path. A direct `f.close()` is must-use (`?`, or bind and branch), and so is a deferred one: `defer f.close()?` is the canonical form (#229 pairs it, #406 consumes it), `defer _ = f.close()` the deliberate discard; a bare `defer f.close()` is `E_UNUSED_RESULT`. Declared `@release(file)`, so a `File` taken from an open and neither closed nor handed on (returned, stored, sent) is **L016** |
| `File.exists(arena: *Arena, path: string)` | `Result<bool, FsError>` | Does the path exist. `Ok(false)` when it is absent (no such entry, or a component of the path is not a directory); an `Error` when that could not be determined — `cannot stat 'p': Permission denied` — carrying `strerror(errno)` and the path, held in `arena`. `?` propagates it; `?? false` is the caller saying "could not tell = absent" |
| `File.remove(path: string)` | `Result<void, FsError>` | Delete a file |
| `File.size(arena: *Arena, path: string)` | `Result<i64, FsError>` | File size, by one `stat(2)`. An `Error` when the path could not be examined — `cannot stat 'p': No such file or directory` — carrying `strerror(errno)` and the path, held in `arena`; a successful answer allocates nothing. It was `-1`, a value that read as a size wherever nobody compared it |
| `File.stat(arena: *Arena, path: string)` | `Result<FileStat, FsError>` | All metadata in one `stat(2)`. An `Error` when the path could not be examined — `cannot stat 'p': No such file or directory` — carrying `strerror(errno)` and the path, held in `arena` |
| `File.isFile(arena: *Arena, path: string)` | `Result<bool, FsError>` | Is it a regular file — one `stat(2)`. `Ok(false)` for anything else and for an absent path; an `Error` as for `File.exists`. Prefer `File.stat` when you want more than one field |
| `File.isDir(arena: *Arena, path: string)` | `Result<bool, FsError>` | Is it a directory — one `stat(2)`. Same `Ok(false)` / `Error` split |
| `File.link(existing: string, name: string)` | `Result<void, FsError>` | Give a file a further name (a hard link); an `Error` when `name` exists. Atomic, so of several programs that publish one name exactly one succeeds |
| `File.rename(old_path: string, new_path: string)` | `Result<void, FsError>` | Rename/move; `Error` on failure |
| `File.createExclusive(path: string)` | `Result<void, FsError>` | Create only if absent (`O_EXCL`) — the lock-file primitive; `Error` if it already exists |

### Buffered output

stdout is buffered by what it is (R70 R6.3, D8): on a terminal every
`println` / `print` reaches the screen at once; on a pipe or a file stdout is
fully buffered (64 KiB), and every stop flushes it before its report, so order
is kept — except under a signal, whose handler may not flush: what the buffer
held then is lost, and `Stdout.flush()` is the tool where that matters. A
`BufWriter` is for output assembled piecewise (code generation, log lines)
that should go out as one write at a moment the author chooses. `bw` below is
a `BufWriter`, so it takes the dot; `Stdout` names no value, so it does not.

| Call | Returns | Description |
|------|---------|-------------|
| `BufWriter.new(a: *Arena, capacity: i64)` | `BufWriter` | Arena-backed output buffer |
| `bw.writeString(s: string)` | `Result<void, FsError>` | Append a string; the Error of the flush it may trigger |
| `bw.writeBytes(data: *u8, len: i64)` | `Result<void, FsError>` | Append raw bytes; the Error of the flush it may trigger. `len` is the caller's word, as for `Stdout.writeBytes` |
| `bw.writeByte(b: u8)` | `Result<void, FsError>` | Append one byte; the Error of the flush it may trigger |
| `bw.flush()` | `Result<void, FsError>` | Write the buffer to stdout and empty it; `cannot write to stdout` when the OS refused the write |
| `bw.reserve(n: i64)` | `Result<*u8, FsError \| LimitError.BufferTooSmall>` | Make room for `n` more bytes (flushing when they do not fit) and return the address of the first free byte, to write in place with `raw(p[i]) = b`. The pointer is good until the next call on this writer. `Error` when `n` is larger than the whole buffer, or the flush was refused |
| `bw.commit(n: i64)` | — (a command) | Count `n` bytes written at the address `reserve` returned as part of the buffer, at most the span it handed out (`bw.reserved`), in one commit or several. A commit with no `reserve` before it, past the span, or after another write or flush moved the span stops at the call: it would count bytes nobody wrote there |
| `Stdout.writeBytes(data: *u8, len: i64)` | `Result<void, FsError>` | Raw write to stdout, through its buffer; `cannot write to stdout` on a short write (no space, a closed pipe). **`len` is the caller's word**: a `*u8` carries no length, so nothing checks that `len` bytes are at `data`; a `len` below 0 stops at the call's line |
| `Stdout.flush()` | `Result<void, FsError>` | Flush stdout's buffer now (before a signal could end the program, or an action whose output must follow what was printed); `cannot flush stdout` when what it held could not be written |

Every one of these is a write the OS can refuse (R70 R2), so each returns
`Result<void>` and is must-use: `?` it, or bind it and branch on `.ok`. The texts are
literals — an FFI builtin's Error is static (L015) and stdout has no path to name;
the buffer is memory until it is drained, so the flush is where a refused write
reaches the author.

```blitz
fn emit(arena: *Arena, lines: i64) -> Result<void>
    mut bw: BufWriter = BufWriter.new(arena, 64 * 1024)
    for i in 0 .. lines
        bw.writeString("line\n")?
    end
    return bw.flush()
end
```

### Stdin / TTY

| Call | Returns | Description |
|------|---------|-------------|
| `Stdin.readLine(arena: *Arena, buf_size: i64)` | `Result<string, StreamEnd \| FsError>` | Read one whole line from stdin, whatever its length, without its `\n` / `\r\n`; `StreamEnd.Reached` is the end of input. `buf_size` is the length to expect (like `Vec.new`'s capacity), never a limit, and the arena keeps only the line's own length |
| `Stdin.isEOF()` | `Result<bool, FsError>` | Is stdin at EOF — an `Error` when the last read failed instead |
| `Stdin.isTTY()` | `Result<bool, FsError>` | Is stdin an interactive terminal — an `Error` when it is not open |
| `Stdout.isTTY()` | `Result<bool, FsError>` | Is stdout an interactive terminal — an `Error` when it is not open |
| `Stderr.isTTY()` | `Result<bool, FsError>` | Is stderr an interactive terminal — an `Error` when it is not open |

Every call in this table performs `stdio`: its result depends on a standard
stream (R73 §4). The four predicates answer `Result<bool>` (R70
D7): `Ok(false)` is an answer — a pipe, a file, more input to come — and an
`Error` is the question left unanswered. Write `?? false` where "could not tell"
means "not a terminal" (`if Stdout.isTTY() ?? false`), `?` where it must not be
guessed. `print`/`println`/`eprint`/`eprintln` perform nothing.

### Time

| Call | Returns | Description |
|------|---------|-------------|
| `Time.epochSeconds()` | `i64` | Wall clock: seconds since 1970-01-01T00:00:00Z — a timestamp |
| `Time.epochMillis()` | `i64` | Wall clock: milliseconds since the epoch — a timestamp finer than a second |
| `Time.monotonicMillis()` | `i64` | Monotonic clock: milliseconds from an arbitrary origin (boot, on Linux) — subtract two for a duration |
| `Time.toISO(arena: *Arena, epoch: i64)` | `Result<string, TimeError.OutOfRange>` | Render an epoch as `YYYY-MM-DDTHH:MM:SSZ` (UTC) |
| `Time.fromISO(s: string)` | `Result<i64, TimeError>` | Parse that exact form back to an epoch |

**The name says which clock.** `epoch*` reads the wall clock — a date, which can
move backwards when the clock is set, so never a duration. `monotonicMillis` never
runs backwards, but its origin is arbitrary, so a reading alone is not a date. The
two epoch functions read the same clock: `Time.epochMillis() / 1000` is
`Time.epochSeconds()`'s second, or the next one. All three perform `time`.

`Time.toISO` and `Time.fromISO` are **inverses**: for every epoch in the
representable domain, `Time.fromISO(Time.toISO(a, t)?)?` is `t` again. The
domain is years 0000–9999 UTC — exactly what the fixed 20-byte layout can
spell — and **both** directions refuse anything outside it rather than
truncating a year or accepting a string that would not round trip. That refusal
is what makes the property total, which is why both return `Result`.

```blitz
fn stamp(arena: *Arena) -> Result<i64> performs time
    const iso: string = Time.toISO(arena, Time.epochSeconds())?
    return Time.fromISO(iso)
end
```

Neither performs an effect — the epoch is an argument, so nothing here reads the
clock (that is `Time.epochSeconds`) or touches the filesystem.

There is deliberately **no** strftime-style `Time_format(fmt, ...)`: a format
string is a second way to spell every timestamp (Golden Rule #6), it moves
layout mistakes from compile time to run time, and no general parser stays the
inverse of a general emitter. Leap seconds and non-UTC offsets are out of scope
and are **rejected** rather than guessed at — `:60` names no POSIX instant, and
a `+05:00` input is refused rather than silently read as UTC. An impossible date
is refused too: `2026-02-31` would otherwise normalize to March 3rd.

### Arena allocation helpers (for compiler internals)

The receiver is the arena itself.

| Call | Returns | Description |
|------|---------|-------------|
| `arena.nextPoolId()` | `i64` | Monotonic per-arena counter that issues `Pool<T>` instance ids. Survives `arena.reset()`, which is what makes a stale `PoolKey<T>` reject a pool re-created after a reset. Used by `Pool.new`; you should not need to call it |
| `Memcpy(dst: *u8, src: *u8, len: i64)` | — | Raw byte copy (`memcpy`) — a free function. `len` is the caller's word; a `len` below 0 stops at the call's line |

**An `Arena` has no fields outside std/.** Its C struct (`lib/preamble.h`) holds the allocator's
state — chunk list, offsets, counters, the mutex — and none of it is the language's surface: a read or
write of any of those (`arena.offset`, `arena.total_capacity`, `a.default_chunk_size = 0`) is
**`E_OPAQUE_FIELD`**, and a name that is no field at all (`arena.nonexistent_field`) is **`T049`**, the
same diagnostic a missing field on a struct gets. What a program may ask of an arena is the methods in the tables here
(`overflowed()`, `footprint()`, `peak()`, `chunkSize()`, `setGrowthCap(n)`, `setHardCap(n)`, `reset()`, `destroy()`). This is the opposite
stance from the fields of a struct std/ declares (`v.length`, `sb.length`, `ch.handle`, `req.path`), which are read-only language surface
(`E_READONLY_FIELD` on a write, a literal, an address — IDIOMS "Std structs"): a program reads them and changes the value through the functions in these tables; an arena's are not readable. The set of
fields is not written in the compiler: `tools/preamble_fields.sh` derives it, with each field's Blitz
type, from the `typedef struct` in `lib/preamble.h` into `src/preamble_fields.blz`, and a typedef marked
`// blitz:opaque` is a handle whose fields are std/'s alone. `blz lint-preamble` fails when the generated
file is stale. A new preamble struct needs no checker change; a new accessor is a method. The same
diagnostic holds a `File`, `Dir` or `Process` — every type some declaration releases (`@release`) — to the
directory that declares it (IDIOMS "Open files").

### Arena OOM policy — the cap is mandatory

By default an arena **stops the program** when it would cross its growth cap, through the runtime's one stop: a `budget: …` report on stderr, or as a `test`'s FAILED line, naming where the arena was made, its cap, and — beneath, under `blz run` / `blz test` — the allocation that needed more. Under `OomPolicy.Fail` a crossing is a value the program must observe: one it never observes stops the program when the arena is reset or destroyed ([IDIOMS.md](IDIOMS.md), "OOM-resilient local recovery").
Workers that must detect-and-degrade instead of killing the process opt into
fallible allocation — but **two settings are required together**:

| Call | Returns | Description |
|------|---------|-------------|
| `arena.setGrowthCap(max_bytes: i64)` | — | Cap the bytes in use: every byte the arena's allocations took since the last reset, never a chunk's room beyond them. An allocation that would cross it is the crossing, wherever it lands. `0` = unbounded (the default) |
| `arena.setOomPolicy(policy: i64)` | — | `0` = `OomPolicy.Abort` (default), `1` = `OomPolicy.Fail` |
| `arena.overflowed()` | `bool` | Has the growth cap been crossed since the last reset? The reader for every allocation that does not route through `Arena.tryAllocBytes`, and reading it while it is `true` is what observes the crossing |
| `arena.setHardCap(max_bytes: i64)` | — | A runaway ceiling that still aborts, in bytes in use like the growth cap. `0` = none (default) |
| `arena.footprint()` | `i64` | The bytes in use now — the quantity both caps count: what the allocations took since the last reset, alignment padding and the buffers a growth left behind included, never a chunk's room beyond them. A reset puts it at 0 |
| `arena.peak()` | `i64` | The highest footprint since the arena was made; a reset does not lower it. Run one unit of work, read it, and set the growth cap from what you saw |
| `arena.chunkSize()` | `i64` | The capacity of the chunks the arena grows by — what `Arena.new` was given, unless one allocation needs more or a container's doubled buffer takes room to keep growing. An arena made to hold work for another can grow by its chunks, so the ones it gives back are the ones the other takes next |
| `(arena: *Arena).tryAllocBytes(size: i64)` | `*u8` | Fallible allocation — returns `null` instead of aborting when it would cross the cap under `OomPolicy.Fail`, and for no other reason: a size below 0 stops the program, and so does memory that the system refuses. A free function; plain `arena_alloc` is unchanged and still aborts |

> ⚠️ **`arena.setOomPolicy` alone is a no-op.** Arenas auto-grow by chunk list, so
> with the default `growth_cap = 0` an arena never *runs out* — it just mallocs another
> chunk, and `Arena.tryAllocBytes` never returns `null`. OOM only becomes *reachable* once a cap
> bounds the footprint; the cap is checked on the grow path, so an allocation that fits
> the current chunk always succeeds. Set the cap **first**, then the policy:

```blitz
fn collect(arena: *Arena, n: i64) -> Result<i64>
    arena.setGrowthCap(8 * 1024 * 1024)   // bound the footprint…
    arena.setOomPolicy(OomPolicy.Fail)     // …then this
    mut v: Vec<i64> = Vec.new(arena, 64)
    for i in 0 .. n
        const pushed = v.push(i)
        if not pushed.ok
            return Ok(-1)          // hit the cap — emit a truncated result
        end
    end
    return Ok(v.length)
end
```

**`OomPolicy.Fail` is opt-in per call site, not transitive.** It only affects the fallible
variants (`Arena.tryAllocBytes` and the container commands `v.push`, `m.insert`,
`s.insert`). Every stdlib function that still calls plain `arena_alloc` — which is
most of them — aborts on OOM regardless of the policy. A genuinely resilient worker
must route *all* of its allocation through the fallible forms.

---

## `std/string.blz`

**In the prelude** — every file outside `std/` sees this module without an `import` line ([SYNTAX.md §16](SYNTAX.md)).

### Core string operations

The receiver `s` is a `string`. `length` is a **field** — no parens. Thirteen
methods are **arena-first**: the arena hoists ahead of the receiver, so you write
`s.trim(arena)` and the emitted call is `String_trim(arena, s)`. An arena-first
method's result is a fresh copy in that arena whatever the text — with nothing to
trim, pad or replace too — or the empty string, which is in no arena. Where the
text is only read, `s.view(start, n)` and `s.trimView()` share the bytes and
allocate nothing.

| Call | Returns | Description |
|------|---------|-------------|
| `s.length` | `i64` | Length in bytes — a field, not a call |
| `s[i]` | `u8` | Byte at index — the language's element access, checked: an index outside `0 .. s.length` stops the program at that line |
| `s.at(index: i64)` | `Result<u8, LookupError.NoSuchIndex>` | Byte at index, or `Error` when out of range — the value form of `s[i]` |
| `s.eq(b: string)` | `bool` | Equality check |
| `s.cmp(b: string)` | `i64` | Lexicographic compare (memcmp semantics: <0 / 0 / >0). Pure, no allocation. The ingredient for guard-based string-range matching + sorting |
| `s.concat(arena: *Arena, b: string)` | `string` | Concatenate, into `arena` with one side empty too |
| `s.slice(arena: *Arena, start: i64, end: i64)` | `string` | Substring. Always a fresh copy; clamps out-of-range bounds |
| `s.clone(arena: *Arena)` | `string` | A copy of `s` owned by `arena`, **never** aliasing the source. The copy-out step of the scratch-arena pattern (see [MEMORY.md](MEMORY.md)); the alternatives beside it silently borrow |
| `s.contains(sub: string)` | `bool` | Substring containment |
| `s.count(needle: string)` | `i64` | Non-overlapping count of occurrences of `needle` |
| `s.toInt()` | `Result<i64, NumberError.NotANumber \| NumberError.OutOfRange>` | Parse an integer; `Error` on overflow, non-digit, or empty. Accepts the full signed range including `-9223372036854775808` |
| `s.toFloat()` | `Result<f64, NumberError.NotANumber \| NumberError.OutOfRange>` | Parse a decimal float, correctly rounded. Accepts exactly `-? digit+ ( '.' digit+ )? ( [eE] [+-]? digit+ )?` — so leading whitespace, `+1`, `.5`, `1.`, `inf`, `nan` and hex floats are `Error`. **Overflow** (`1e400`) is an `Error` — no f64 represents it. **Underflow is not**: `5e-324` and `1e-310` parse to the correctly-rounded subnormal, and a magnitude below that to `0.0`, because a subnormal IS the representable answer. The whole text must be a number, like `toInt` |
| `s.isAlpha(index: i64)` | `bool` | Is the byte at index an ASCII letter (`a`-`z`, `A`-`Z`; not `_`) |
| `s.isDigit(index: i64)` | `bool` | Is the byte at index a digit |
| `s.isAlphaNumeric(index: i64)` | `bool` | Is the byte at index an ASCII letter or digit (not `_`) |
| `s.isWhitespace(index: i64)` | `bool` | Is the byte at index whitespace |
| `s.hash()` | `i64` | djb2 hash (always positive) — its values are stable, so a program may store them. Not collision-resistant (`"ab"` and `"bA"` hash alike): equal hashes are not equal strings |
| `s.keyHash()` | `i64` | Hash (always positive) for a hash table's key — the `HashMap<string, V>` and `@derive(Hash)` string hash; a word per step |
| `s.startsWith(prefix: string)` | `bool` | Prefix check |
| `s.endsWith(suffix: string)` | `bool` | Suffix check |
| `s.indexOf(sub: string)` | `i64` | First occurrence (`-1` if not found). Backed by libc `memmem` — O(N), not a naive scan; `s.count` is built on it |
| `s.lastIndexOf(sub: string)` | `i64` | Last occurrence (`-1` if not found) |
| `s.trim(arena: *Arena)` | `string` | Trim whitespace from both ends. Copies the result on every call, with nothing to trim too: a text that is only read takes `s.trimView()` |
| `s.trimLeft(arena: *Arena)` | `string` | Trim whitespace from the left. Copies the result on every call: a loop over what is left of a text takes `s.trimLeftView()` |
| `s.trimRight(arena: *Arena)` | `string` | Trim whitespace from the right. Copies the result on every call, as `trim` does: `s.trimRightView()` does not |
| `s.trimView()`, `s.trimLeftView()`, `s.trimRightView()` | `string` | What `trim`, `trimLeft` and `trimRight` keep, as a **view**: no arena, no copy. The bytes are those of `s`, so the view ends with the arena of `s`. A text that is all blank gives an empty view |
| `s.toLower(arena: *Arena)` | `string` | ASCII lowercase |
| `s.toUpper(arena: *Arena)` | `string` | ASCII uppercase |
| `s.replace(arena: *Arena, from: string, to: string)` | `string` | Replace all occurrences. An empty `from` matches nothing: a copy of `s` |
| `s.split(arena: *Arena, delim: string)` | `Vec<string>` | Split by delimiter: `k` delimiters give `k + 1` pieces, so `""` is one empty piece and `parts[0]` always exists. The result buffer is sized from a counting pass, so `capacity == length` and it never grows |
| `s.repeat(arena: *Arena, n: i64)` | `string` | Repeat the string n times |
| `s.reverse(arena: *Arena)` | `string` | Reverse byte-wise |
| `s.padLeft(arena: *Arena, width: i64, pad: string)` | `string` | Left-pad with the first char of `pad` to `width`. Never truncates: a copy of `s` when it is already `width` long or `pad` is empty |
| `s.padRight(arena: *Arena, width: i64, pad: string)` | `string` | Right-pad with the first char of `pad` to `width`. Never truncates, as `padLeft` does not |

### The four with no string receiver — namespace form

These build a string out of something that is not one, so there is nothing to
put left of the dot.

| Call | Returns | Description |
|------|---------|-------------|
| `String.fromInt(arena: *Arena, n: i64)` | `string` | Integer to string; round-trips through `s.toInt()` for every i64, boundaries included |
| `String.fromFloat(arena: *Arena, v: f64)` | `string` | Float to string as the **shortest** decimal that reads back as the same f64, so it round-trips through `s.toFloat()` for every finite value. Integral values get no decimal point (`6.0` → `"6"`); NaN and the infinities render `"nan"` / `"inf"` / `"-inf"`. Prefer this over an f-string's `%g` when the text must survive a parse |
| `String.fromChar(arena: *Arena, c: u8)` | `string` | Char to string |
| `String.join(arena: *Arena, arr: Vec<string>, sep: string)` | `string` | Join a `Vec<string>` with a separator |

```blitz
fn clean(arena: *Arena, raw: string) -> Result<string>
    const norm: string = raw.trim(arena).toLower(arena)   // chains: each link types the next
    mut parts: Vec<string> = norm.split(arena, ",")
    const n: i64 = parts[0].length                    // an element is a receiver too
    return Ok(String.join(arena, parts, "-").concat(arena, String.fromInt(arena, n)))
end
```

Three shapes must keep the namespace form even for a string: a **pipeline
RHS** (`x |> String.concat(a, last)` — the piped value fills a slot, so there is
no receiver to move), a **generic-instance element**, and any receiver nothing
types. An uppercase-initial receiver that names a value (`HEX.slice(a, 0, 2)` on a
`SCREAMING_SNAKE` const) takes the dot like any other. See [SYNTAX.md §30](SYNTAX.md).

### StringBuilder

The receiver `sb` is a `StringBuilder`; it carries its arena from `new`.

| Call | Returns | Description |
|------|---------|-------------|
| `StringBuilder.new(arena: *Arena, initial_capacity: i64)` | `StringBuilder` | Create a builder |
| `sb.append(s: string)` | — | Append a string |
| `sb.appendChar(c: u8)` | — | Append one byte |
| `sb.appendPadded(s: string, width: i64, align_left: bool)` | — | Append padded to `width` (what f-string `{x:>N}` / `{x:<N}` lowers to) |
| `sb.grow(needed: i64)` | — | Ensure capacity for `needed` more bytes; called automatically by every append |
| `sb.build()` | `string` | Build the final string |
| `sb.clone(arena: *Arena)` | `StringBuilder` | A builder of its own in `arena`, with the text so far. A `@derive(Clone)` struct that holds one is copied as deeply, and L015 still refuses that copy once the source's arena is freed: clone the builder itself |
| `sb.clear()` | — | Reuse the buffer |
| `sb.truncate(n: i64)` | — (a command) | Keep the first `n` bytes (the buffer stays): the way back to a saved `sb.length` when what was appended after it is not wanted. Its `require` clauses (`n >= 0`, `n <= sb.length`) stop at the call — truncation never grows |

### String lists — `Vec<string>`, not a separate type

A list of strings is a `Vec<string>`: `s.split(...)` returns one, so it uses the same
container, the same field names and the same ops as every other collection:

```blitz
fn words(arena: *Arena) -> Result<i64>
    mut parts: Vec<string> = "the quick fox".split(arena, " ")
    parts.push("!")                       // no arena argument — the Vec carries it
    return Ok(parts.length + parts[0].length)
end
```

---

## `std/path.blz`

```blitz
import "std/path.blz"

const name: string = Path.basename(arena, "/tmp/data.json")
```

POSIX-style path manipulation using "/" as the universal separator. Blitz runs
on Windows under bash, so "/" is always the separator. All functions perform
pure string manipulation with no filesystem access. A result is a fresh copy in
the arena passed, or static text, as a string method's is.

**Namespace form throughout.** A path is a `string`, and a `string` receiver
resolves to `String_<method>` — so `p.basename(a)` would look for a string
method that does not exist. Name `Path`.

| Call | Returns | Description |
|------|---------|-------------|
| `Path.join(arena: *Arena, a: string, b: string)` | `string` | Join two components with exactly one "/". If `b` is absolute or `a` is empty, a copy of `b`; otherwise concatenates, stripping a trailing "/" from `a` first |
| `Path.basename(arena: *Arena, p: string)` | `string` | The final component. A **trailing separator is ignored**, so `"a/b/"` and `"a/b"` both give `"b"`; `"/"` gives `"/"`, and `""` gives `""` |
| `Path.dirname(arena: *Arena, p: string)` | `string` | Everything before the final component, reading the same trailing-separator rule. `"a/b/c"` and `"a/b/"` give `"a/b"` and `"a"`; `"/c"` gives `"/"`; `"c"` gives empty; the root is its own parent, so `"/"` gives `"/"` |
| `Path.ext(arena: *Arena, p: string)` | `string` | The extension **including** the dot, taken from the basename. Empty when the basename has no dot, and for hidden files like `.bashrc` (a dot at position 0 does not count) |
| `Path.stem(arena: *Arena, p: string)` | `string` | Basename minus the extension; the full basename when there is none |
| `Path.isAbs(p: string)` | `bool` | Does the path start with "/" |
| `Path.findLastChar(s: string, c: u8)` | `i64` | Index of the last occurrence of byte `c`, or `-1`. The scan the split functions are built on; exposed for callers that want the position rather than the pieces |
| `Path.canonical(arena: *Arena, path: string)` | `Result<string, FsError>` | Resolve to an absolute real path (`realpath(3)`) — the one entry that **touches the filesystem**, so it lives in `std/io.blz` (the prelude) and `performs fs`. An `Error` when the path cannot be resolved — `cannot resolve 'p': No such file or directory` — held in `arena`; `?? p` keeps the spelling where an unresolvable path is still a usable name |

```blitz
import "std/path.blz"

fn parts(arena: *Arena) -> Result<i64>
    const joined: string = Path.join(arena, "a/b", "c")     // "a/b/c"
    const base: string = Path.basename(arena, joined)       // "c"
    const dir: string = Path.dirname(arena, joined)         // "a/b"
    const ext: string = Path.ext(arena, "a/b.txt")          // ".txt"
    const stem: string = Path.stem(arena, "a/b.txt")        // "b"
    if Path.isAbs("/a/b") return Ok(base.length + dir.length + ext.length + stem.length) end
    return Ok(0)
end
```

---

## `std/hashmap.blz`

**In the prelude** — every file outside `std/` sees this module without an `import` line ([SYNTAX.md §16](SYNTAX.md)).

Generic `HashMap<K, V>` — THE map type, for every key and value type (one
obvious way — Golden Rule #6). Open addressing, linear probing, **tombstone
deletion** (probe chains survive removal; the slot is reused by a later insert),
parallel arrays, auto-grow.

Key kinds (dispatched at monomorphization by the `__key_hash`/`__key_eq`
codegen intrinsics): `string`; integer scalars / bool / char / enums (splitmix64
mix, negative keys fine); structs with `@derive(Equal, Hash)` — content
equality, not pointer identity. Rejected at compile time BY DESIGN: `f64`/`f32`
keys (NaN/precision footgun — the float-range-pattern stance) and raw-pointer
keys (the pointee's arena lifetime is invisible to the map; key by value or by a
`PoolKey<T>` handle).

The receiver `m` is a `HashMap<K, V>` and carries its arena, so type arguments
and the arena both come from it.

| Call | Returns | Description |
|------|---------|-------------|
| `HashMap.new(arena: *Arena, capacity: i64)` | `HashMap<K, V>` | Create a map — `K`/`V` come from the annotated binding |
| `m.insert(key: K, value: V)` | `Result<void, LimitError.ArenaBudget>` | Add-or-replace, growing at ~70% load. A command whose only Error is an arena growth budget (`OomPolicy.Fail`), so a bare call is its canonical form |
| `m.set(key: K, value: V)` | `Result<void, LookupError.NoSuchKey>` | Replace the value of an EXISTING key; `Error(LookupError.NoSuchKey)`, "key not found", when absent. `insert` may store the key argument, `set` never does — so a key from a shorter-lived (scratch) arena is safe to pass (checked by L015). **must-use** — the Error reports the caller's state, so a bare call is `E_UNUSED_RESULT`: `m.set(k, v)?` |
| `m.get(key: K)` | `Result<V, LookupError.NoSuchKey>` | Lookup; `.ok` is `false` when absent |
| `m.ref(key: K)` | `Result<*V, LookupError.NoSuchKey>` | A pointer to the value where it is; Error when absent. Take it again after an insert, which may move the values |
| `m.refOr(key: K, fresh: V)` | `Result<*V, LimitError.ArenaBudget>` | The same, storing `fresh` first when the key is absent: `(m.refOr(k, Vec.new(a, 4))?).push(x)` |
| `m.clone(arena: *Arena)` | `HashMap<K, V>` | A copy in `arena` that shares no memory with it, at any depth |
| `m.has(key: K)` | `bool` | Existence check |
| `m.remove(key: K)` | `Result<void, LookupError.NoSuchKey>` | Tombstone delete; `Error` on a missing key — "was it present?" is `m.has`, the one place that asks it. **must-use** — the Error reports the caller's state, so a bare call is `E_UNUSED_RESULT`: `m.remove(k)?` |
| `m.keys(arena: *Arena)` | `Vec<K>` | All live keys, slot order |
| `m.values(arena: *Arena)` | `Vec<V>` | All live values, slot order |
| `m.length` | `i64` | Live entry count — a **field**, not a call |
| `m.capacity` | `i64` | Current slot count — a **field** |

```blitz
@derive(Equal, Hash)
struct UserId
    namespace: i64
    id: i64
end

fn tally(arena: *Arena) -> Result<i64>
    mut m: HashMap<string, i64> = HashMap.new(arena, 16)
    m.insert("answer", 42)
    const r: Result<i64> = m.get("answer")

    // Auto-grow: no capacity management needed — grows from the arena at 70% load.
    mut m2: HashMap<string, i64> = HashMap.new(arena, 4)
    for i in 0 .. 100
        const key: string = "k".concat(arena, String.fromInt(arena, i))
        m2.insert(key, i)
    end
    mut vals: Vec<i64> = m2.values(arena)

    // Struct keys: derive Equal + Hash, then key by VALUE.
    mut byid: HashMap<UserId, string> = HashMap.new(arena, 8)
    byid.insert(UserId { namespace: 1, id: 42 }, "alice")
    return Ok(r.value + vals.length + byid.length)
end
```

**`m.insert` grows.** There is one insert, and the capacity given to
`HashMap.new` is a sizing hint rather than a limit (same model as `v.push`).
The map reads its arena from the receiver — no extra arena argument. At ≥70%
occupancy (live + tombstones) the table is rebuilt and its tombstones purged, so
the probe chains stay short: DOUBLED into fresh 2× arrays when live entries are at
least 35% of it (the old arrays are abandoned to the arena), and otherwise rebuilt
IN PLACE at the same capacity — the occupancy was churn, not growth. So a map that
cycles ever-new keys through a constant live set (a cache, a visited set) keeps the
capacity its live count needs; it does not double on every 70% of churn.

Composes with `@derive(Clone)` (deep-clone: keys AND values cloned per their
types, bucket layout + tombstones preserved) and `@derive(Destroy)` (occupied
slots' keys and values each recurse when their type derives Destroy).

A key needs an equality and a hash, and those are the only kinds that have
both: any other key type — a machine, a union, a resource, a generic instance
such as `Vec<i64>` or `Pair<i64>` — is `E_MAP_KEY`, as `HashSet<T>` is for the
same element. Key such a map by an id and keep the value as `V`
(`HashMap<i64, Order>`).

---

## `std/buffer.blz`

```blitz
import "std/buffer.blz"

mut buf: Buffer = Buffer.new(arena, 64)
```

Arena-backed byte buffer with separate read/write cursors. Designed for protocol
parsing. The receiver `buf` is a `Buffer`.

### Construction & utility

| Call | Returns | Description |
|------|---------|-------------|
| `Buffer.new(arena: *Arena, initial_capacity: i64)` | `Buffer` | Create a buffer |
| `buf.length()` | `i64` | Bytes written. A **call**, not a field: it reads the write **cursor**, a position rather than an item count |
| `buf.remaining()` | `i64` | Unread bytes |
| `buf.clone(arena: *Arena)` | `Buffer` | A buffer of its own in `arena`: the bytes written, and both cursors |
| `buf.reset()` | — | Reset both cursors to 0 |
| `buf.seek(pos: i64)` | — | Set the read cursor |
| `buf.asString()` | `Result<string, LookupError.NoSuchIndex>` | Full contents as a string |
| `buf.grow(needed: i64)` | — | Ensure room for `needed` more bytes, reallocating into the buffer's arena. Every write calls it — reach for it directly only to pre-size before a known-large append |

### Write operations (append at the write cursor)

| Call | Returns | Description |
|------|---------|-------------|
| `buf.writeU8(val: u8)` | — | Write 1 byte |
| `buf.writeU16BE(val: i64)` | — | Write the low 2 bytes big-endian |
| `buf.writeI16BE(val: i64)` | — | Same bytes as `writeU16BE` — the signedness is the reader's |
| `buf.writeU32BE(val: i64)` | — | Write the low 4 bytes big-endian |
| `buf.writeI32BE(val: i64)` | — | Same bytes as `writeU32BE` |
| `buf.writeU64BE(val: u64)` | — | Write 8 bytes big-endian. Takes `u64` so the whole range is expressible |
| `buf.writeI64BE(val: i64)` | — | Same bytes as `writeU64BE` |
| `buf.writeBytes(src: string)` | — | Write raw bytes from a string |

### Read operations (consume from the read cursor)

| Call | Returns | Description |
|------|---------|-------------|
| `buf.readU8()` | `Result<i64, LookupError.NoSuchIndex>` | Read 1 byte |
| `buf.readU16BE()` | `Result<i64, LookupError.NoSuchIndex>` | Read 2 bytes big-endian, unsigned (`0..65535`) |
| `buf.readI16BE()` | `Result<i64, LookupError.NoSuchIndex>` | Read 2 bytes big-endian, sign-extended (`-32768..32767`) |
| `buf.readU32BE()` | `Result<i64, LookupError.NoSuchIndex>` | Read 4 bytes big-endian, unsigned (`0..4294967295`) |
| `buf.readI32BE()` | `Result<i64, LookupError.NoSuchIndex>` | Read 4 bytes big-endian, sign-extended |
| `buf.readU64BE()` | `Result<u64, LookupError.NoSuchIndex>` | Read 8 bytes big-endian, unsigned. **`u64`, not `i64`** — at this width the unsigned range does not fit the signed type |
| `buf.readI64BE()` | `Result<i64, LookupError.NoSuchIndex>` | Read 8 bytes big-endian, two's complement |
| `buf.peekU8(pos: i64)` | `Result<i64, LookupError.NoSuchIndex>` | Read without advancing |
| `buf.slice(start: i64, length: i64)` | `Result<string, LookupError.NoSuchIndex>` | Extract a portion |

`write_<T>_be` and `read_<T>_be` are **inverse pairs**: for every value the
width can represent, reading back what you wrote returns it unchanged. Pick the
pair by how the bytes should be *interpreted* — a length prefix is `u`, a
coordinate or delta that can go negative is `i`. The two writers of a width emit
identical bytes (two's complement), so only the reader's choice matters.

---

## `std/crypto.blz`

```blitz
import "std/crypto.blz"

const digest: string = Crypto.sha256Hex(arena, "abc")
```

Hashing, Base64, Ed25519 signatures, and random bytes from the operating system. C
implementations for performance. No crypto value carries its own type, so the whole
module is namespace form.

| Call | Returns | Description |
|------|---------|-------------|
| `Crypto.sha1(arena: *Arena, input: string)` | `string` | SHA-1 raw 20-byte digest |
| `Crypto.sha1Hex(arena: *Arena, input: string)` | `string` | SHA-1 as a 40-char hex string |
| `Crypto.base64Encode(arena: *Arena, input: string)` | `string` | Base64 encode |
| `Crypto.base64Decode(arena: *Arena, input: string)` | `Result<string, CryptoError>` | Decode standard base64 (RFC 4648 §4, alphabet `A-Z a-z 0-9 + /`), strictly — one text per value. The length is a multiple of 4, so an unpadded `"YQ"` is `Invalid base64 length`; a byte that is no digit of the alphabet, in any place, is `Invalid base64 character` (no whitespace, no line breaks, no `-`/`_`); `=` is padding only as the last byte or the last two (`"YWI="`, `"YQ=="`), and anywhere else — or over bits that are not 0, as in `"YR=="` for `"YQ=="` — is `Invalid base64 padding`. `""` decodes to `""`. Every text `base64Encode` makes decodes back to its input |
| `Crypto.sha256Hex(arena: *Arena, input: string)` | `string` | SHA-256 as a 64-char hex string — the package-manager integrity hash |
| `Crypto.ed25519PublicKey(arena: *Arena, seed_hex: string)` | `string` | Derive the public key (hex) from a 32-byte seed (hex) |
| `Crypto.ed25519Sign(arena: *Arena, msg: string, seed_hex: string)` | `string` | Sign; returns the signature as hex |
| `Crypto.ed25519Verify(msg: string, sig_hex: string, pubkey_hex: string)` | `bool` | Verify a hex signature |
| `Crypto.randomBytes(arena: *Arena, n: i64)` | `Result<string, SystemError>` | `n` unpredictable raw bytes from the OS CSPRNG; `performs rng` |
| `Crypto.randomHex(arena: *Arena, n: i64)` | `Result<string, SystemError>` | `n` unpredictable bytes as `2n` lowercase hex digits; `performs rng` |

> SHA-1 is present only for the WebSocket handshake (RFC 6455 mandates it). It is not
> collision-resistant — use `Crypto.sha256Hex` for integrity. The Ed25519 set is the
> vendored implementation behind `blz keygen` / `blz publish` author signatures.
>
> `Crypto.sha256Hex` runs on the CPU's own SHA-256 instructions where it has them — x86-64's
> SHA extensions, arm64's on Linux and macOS — found at run time, so one binary runs on every
> CPU of its architecture and `blz run` hashes as fast as `--release`. Elsewhere it is portable
> C, several times slower, with the same digest; a build with `-DBLITZ_SHA256_PORTABLE` (a C
> define) uses that one everywhere, which is how `test/api_test_sha256_cpu.sh` compares the two.
>
> `Crypto.randomBytes` / `Crypto.randomHex` are the source for a secret: `getrandom(2)`
> on Linux, `arc4random_buf` on macOS and the BSDs, `BCryptGenRandom` on Windows,
> `getentropy` on WASI — never the clock-seeded `Random.float` stream. `Crypto.randomHex(a, 32)`
> is an Ed25519 seed exactly as `ed25519PublicKey` / `ed25519Sign` take it. They perform
> `rng`, the effect `Random.float` performs, so `allow rng` admits both. A failure of the OS
> source is an `Error`; a negative `n` is the caller's defect and stops (`require n >= 0`).

```blitz
import "std/crypto.blz"

fn new_identity(arena: *Arena) -> Result<string> performs rng
    const seed: string = Crypto.randomHex(arena, 32)?
    return Ok(Crypto.ed25519PublicKey(arena, seed))
end
```

---

## `std/net.blz`

```blitz
import "std/net.blz"

const sock: Result<i64> = Net.socket()
if not sock.ok println(sock.error) end
```

Platform-abstracted TCP sockets (POSIX + Winsock2). A socket is a bare `i64`, so
these are namespace calls. A number that no open socket has is an `Error` of every call
that takes one.

| Call | Returns | Description |
|------|---------|-------------|
| `Net.socket()` | `Result<i64, NetError>` | Create a TCP socket |
| `Net.bind(sock: i64, host: string, port: i64)` | `Result<void, NetError>` | Bind to an address |
| `Net.connect(host: string, port: i64)` | `Result<i64, NetError>` | Open a TCP connection and return the connected socket (the client's `socket` + `connect` in one call). `host` is an IPv4 literal or a resolvable name; A name that there is none of is `HostNotFound`, one that no name server answered for is `Unreachable`, and the text says what the resolver said. `host` is `@host`-marked, so `allow net host("127.0.0.1")` constrains it like `Net.bind` |
| `Net.localPort(sock: i64)` | `Result<i64, NetError>` | The local port of a bound or connected socket — after `Net.bind(sock, host, 0)` it names the ephemeral port the kernel chose |
| `Net.listen(sock: i64, backlog: i64)` | `Result<void, NetError>` | Start listening |
| `Net.accept(sock: i64)` | `Result<i64, NetError>` | Accept a connection |
| `Net.send(sock: i64, data: string)` | `Result<i64, NetError>` | Send — may write **fewer** bytes than requested (returns the count). To a peer that has gone it is `NetError.Closed`, and no signal ends the program |
| `Net.sendAll(arena: *Arena, sock: i64, data: string)` | `Result<void, NetError>` | Loop until every byte is written. Prefer this over `Net.send` for anything longer than a few bytes. What is left after each send is a view of `data`, so nothing is copied |
| `Net.recv(arena: *Arena, sock: i64, buf_size: i64)` | `Result<string, StreamEnd \| NetError>` | Receive up to `buf_size` bytes. Asked for 0 of them it does not wait, and answers `""` or why the socket can't be read. A peer that closed is `StreamEnd.Reached`. A `buf_size` below 0 is the caller's defect: it stops at the call's line, like an index out of range |
| `Net.peek(arena: *Arena, sock: i64, buf_size: i64)` | `Result<string, StreamEnd \| NetError>` | Look at up to `buf_size` bytes without consuming them. A `buf_size` below 0 stops, as for `Net.recv` |
| `Net.recvUntil(arena: *Arena, sock: i64, delim: string, cap: i64)` | `Result<string, StreamEnd \| NetError>` | Receive through `delim` (or fail at `cap` bytes), taking nothing past it — the message-framing read for line/header protocols; the next message stays in the socket. A peer that closed before the first byte is `StreamEnd.Reached`, after it `NetError.Closed`; a message past `cap` is `NetError.TooLong` |
| `Net.recvExactly(arena: *Arena, sock: i64, n: i64)` | `Result<string, StreamEnd \| NetError>` | Receive exactly `n` bytes, looping over short reads. Memory is taken for the bytes that arrive, and not for the `n` that a peer announced. The end as for `Net.recvUntil` |
| `Net.close(sock: i64)` | `Result<void, NetError>` | Close a socket. One that is none, or that was closed before, is an `Error` |
| `Net.setNonblocking(sock: i64)` | `Result<void, NetError>` | Set non-blocking mode |

---

## `std/http.blz`

```blitz
import "std/http.blz"

const resp: HttpResponse = HttpResponse.new(arena, 200, "OK", "hello")
```

HTTP/1.1 request parsing, response building, and routing. Built on `std/net.blz`
+ `std/hashmap.blz`.

### Parsing & responses

| Call | Returns | Description |
|------|---------|-------------|
| `Http.parseRequest(arena: *Arena, raw: string)` | `HttpRequest` | Parse a raw HTTP request |
| `HttpRequest.new(arena: *Arena, method: string, path: string, body: string)` | `HttpRequest` | A request built directly — version `HTTP/1.1`, no headers, `raw` empty — for a handler's test |
| `(req: *HttpRequest).setHeader(arena: *Arena, name: string, value: string)` | — | Set a request header, stored lowercase as the parser stores it, so `HttpRequest.header` finds it in any case |
| `HttpResponse.new(arena: *Arena, status: i64, statusText: string, body: string)` | `HttpResponse` | Create a response |
| `(resp: *HttpResponse).setHeader(key: string, value: string)` | — | Set a response header |
| `(resp: *HttpResponse).serialize(arena: *Arena)` | `string` | Serialize to wire format |
| `Http.sendResponse(arena: *Arena, client: i64, resp: *HttpResponse)` | `Result<void, NetError>` | Send over a socket — `performs net`, so its result is **must-use** |
| `Http_200(arena: *Arena, body: string)` | `HttpResponse` | 200 OK shortcut — **underscore form**: `Http.200(` is not an identifier |
| `Http_404(arena: *Arena)` | `HttpResponse` | 404 Not Found shortcut |
| `Http_400(arena: *Arena, msg: string)` | `HttpResponse` | 400 Bad Request shortcut |
| `Http_500(arena: *Arena, msg: string)` | `HttpResponse` | 500 Internal Server Error |

### Router

| Call | Returns | Description |
|------|---------|-------------|
| `HttpRouter.new(arena: *Arena, capacity: i64)` | `HttpRouter` | Create a router |
| `router.add(method: string, path: string, name: string)` | — | Add a route |
| `HttpRoute.new(method: string, path: string, name: string)` | `HttpRoute` | A route held on its own (a router makes its routes through `router.add`) |
| `router.match(method: string, path: string)` | `string` | Match a route. `match` is a keyword everywhere a keyword can begin something; after a dot it is a member name |

---

## `std/ws.blz`

```blitz
import "std/ws.blz"

const accept: string = Ws.computeAcceptKey(arena, "dGhlIHNhbXBsZSBub25jZQ==")
```

WebSocket RFC 6455 — frame parser, handshake, send/recv. Built on `std/http.blz`
+ `std/crypto.blz` + `std/buffer.blz`. `conn` is a `WsConn`; the free-standing
helpers name `Ws`.

| Call | Returns | Description |
|------|---------|-------------|
| `Ws.computeAcceptKey(arena: *Arena, client_key: string)` | `string` | Compute `Sec-WebSocket-Accept` |
| `Ws.handshake(arena: *Arena, client: i64, req: *HttpRequest)` | `Result<void, WsError.NotAnUpgrade \| NetError>` | Server-side handshake |
| `WsConn.new(arena: *Arena, sock: i64, isServer: bool)` | `WsConn` | Create a WS connection |
| `conn.markClosed()` | — | Record that the connection is over without sending anything (the peer is already gone): every later send and receive is an `Error`, and `Ws.close` does nothing. The socket is not closed here: whoever owns it closes it |
| `WsFrame.new(fin: bool, opcode: i64, payload: string)` | `WsFrame` | A frame built directly, for a test of code that takes one |
| `Ws.send(conn: *WsConn, data: string)` | `Result<void, WsError \| NetError \| SystemError>` | Send a text frame |
| `Ws.sendFrame(conn: *WsConn, opcode: i64, payload: string)` | `Result<void, WsError \| NetError \| SystemError>` | Send a raw frame |
| `Ws.recv(conn: *WsConn)` | `Result<string, StreamEnd \| WsError \| NetError \| SystemError>` | Receive the next whole data message: reads exact frames off the socket, reassembles fragments, answers a ping with a pong, echoes a close (then `StreamEnd.Reached`), closes with 1002 on a protocol violation (`WsError.BadProtocol`). A peer that left without a close, or closed between two fragments of a message, is `NetError.Closed`, and what comes after either is `WsError.Closed` |
| `Ws.readFrame(conn: *WsConn)` | `Result<WsFrame, WsError \| NetError>` | Read exactly one frame (FIN, opcode, unmasked payload); a violation of the masking, reserved-bit or control-frame rules is `WsError.BadProtocol` |
| `Ws.close(conn: *WsConn)` | `Result<void, NetError>` | End the connection and close its socket, whatever ended it: the peer's close, a failed read or a violation leaves the socket open until this call. Sends a close frame first where the peer has not. A second call is `Ok` and does nothing |
| `Ws.encodeFrame(arena: *Arena, isServer: bool, opcode: i64, payload: string, k0: i64, k1: i64, k2: i64, k3: i64)` | `Result<string, WsError.BadProtocol>` | Build a frame's bytes without sending — the masking-key arguments are ignored for a server frame |
| `Ws.decodeFrame(arena: *Arena, raw: string)` | `Result<string, StreamEnd \| WsError>` | Parse one frame's payload out of raw bytes (a close is `StreamEnd.Reached`; bytes that hold no whole frame are `WsError.Truncated`) |
| `Ws.decodeFrameFull(arena: *Arena, raw: string)` | `Result<WsFrame, WsError>` | The one decoder: FIN, opcode and payload, a close frame's status kept |

> `Ws.send` and `Ws.recv` take the connection as an argument rather than a
> receiver: the functions are named `Ws_*`, not `WsConn_*`, so `conn.send(data)`
> would look for a `WsConn` method that does not exist. Only `WsConn.new`
> and `conn.markClosed()` carry the connection's own type.

Every call above that touches the socket declares its effects — `performs net`
for `Ws.handshake` and `Ws.readFrame`, `performs net, rng` for `Ws.recv`
(it answers pings and closes), `Ws.send`, `Ws.sendFrame` and `Ws.close` (a **client** draws a fresh masking key per
frame). Two consequences for a caller: each `Result<void>` here is **must-use**,
because reaching a socket makes the returned error the only report that
exists — a bare `Ws.send(conn, data)` is `E_UNUSED_RESULT`, so consume it with
`?` or bind it and branch on `.ok`; and a caller that declares its own row must
include these. `Ws.encodeFrame` and `Ws.decodeFrame` are deliberately pure —
they are the wire format without the socket, which is what makes them testable
without a peer.

RFC 6455 opcodes are **top-level consts** (not the zero-arg accessor functions
an earlier version of this doc described), for use with `Ws.sendFrame`:

| Const | Value |
|-------|-------|
| `WS_OPCODE_TEXT` | `1` |
| `WS_OPCODE_BINARY` | `2` |
| `WS_OPCODE_CLOSE` | `8` |
| `WS_OPCODE_PING` | `9` |
| `WS_OPCODE_PONG` | `10` |

---

## `std/hashset.blz`

```blitz
import "std/hashset.blz"

mut seen: HashSet<string> = HashSet.new(arena, 16)
```

One type: the **generic `HashSet<T>`**, a thin wrapper over `HashMap<T, bool>`
(every set item is a map key whose value is always `true`). It delegates all
probe/tombstone/grow logic to `HashMap`, so it inherits every key kind:
`string`, integer scalars / bool / char / enums, `@derive(Equal, Hash)` structs.
`HashSet<string>` works exactly like every other instantiation — the old legacy
concrete string set (and its name collision) was removed once the codegen
learned to emit an embedded generic struct's dependencies in topological order.

| Call | Returns | Description |
|------|---------|-------------|
| `HashSet.new(arena: *Arena, capacity: i64)` | `HashSet<T>` | Create a set — `T` comes from the annotated binding |
| `s.insert(item: T)` | `Result<void, LimitError.ArenaBudget>` | Insert, growing at ~70% load. A command whose only Error is an arena growth budget, so a bare call is canonical; ask "was it already there?" with `s.contains` |
| `s.contains(item: T)` | `bool` | Membership test |
| `s.remove(item: T)` | `Result<void, LookupError.NoSuchKey>` | Tombstone delete; `Error` on a missing item. **must-use** — the Error reports the caller's state, so a bare call is `E_UNUSED_RESULT`: `s.remove(x)?` |
| `s.items(arena: *Arena)` | `Vec<T>` | All live items, slot order |
| `s.length` | `i64` | Live item count — a **field**, maintained by insert/remove |

`HashSet<T>` carries no `capacity` field of its own — it wraps a `HashMap<T, bool>`
and the slot count lives on that inner map.

```blitz
import "std/hashset.blz"

fn dedupe(arena: *Arena) -> Result<i64>
    // i64 set — grows from capacity-4 to whatever the data needs
    mut s: HashSet<i64> = HashSet.new(arena, 4)
    for i in 0 .. 100
        s.insert(i * 1000003)
    end
    mut items: Vec<i64> = s.items(arena)

    // String set — same generic API, no special case
    mut names: HashSet<string> = HashSet.new(arena, 16)
    names.insert("compiler")
    if names.contains("compiler")
        return Ok(s.length + items.length)
    end
    return Ok(0)
end
```

The type arguments cannot ride the dot — `HashSet.new<string>(a, 16)` is
**`E_DOT_TARGS`**. Annotate the binding (as above) and the dot form works; where there is
nothing to annotate, write the prefix form `HashSet_new<string>(a, 16)`.

---

## `std/math.blz`

```blitz
import "std/math.blz"

const two: f64 = 2.0
const root: f64 = two.sqrt()
```

Full math module: integer arithmetic, floating-point wrappers over libm, a
seeded PRNG, and numeric type conversions. Link with `-lm` (handled
automatically by `blitz.sh`).

**A number takes the dot.** A numeric receiver resolves the **suffix** form —
`x.sqrt()` is `sqrt_f64`, `n.abs()` is the `abs<i64>` instantiation — so one
spelling covers the libm wrappers and the generics alike. There is no `Math.`
namespace: Blitz has no namespace mechanism, and naming `Math` while passing the
value that already knows its type is the shape `String.length(s)` lost to.

### Constants

Top-level `const` declarations (usable directly after the import):

| Constant | Type | Value |
|----------|------|-------|
| `MATH_PI` | `f64` | π ≈ 3.14159265358979323846 |
| `MATH_E` | `f64` | e ≈ 2.71828182845904523536 |
| `MATH_TAU` | `f64` | 2π ≈ 6.28318530717958647692 |
| `MATH_SQRT2` | `f64` | √2 ≈ 1.41421356237309504880 |

### Integer arithmetic

| Call | Returns | Description |
|------|---------|-------------|
| `n.pow(exp: i64)` | `Result<i64, NumberError.OutOfRange>` | Integer exponentiation; `Error` on a negative exponent |
| `gcd(a: i64, b: i64)` | `i64` | GCD (Euclidean, on absolute values) — a free function |
| `lcm(a: i64, b: i64)` | `i64` | LCM; `0` when either argument is `0` — a free function |
| `a.addOverflows(b: i64)` | `bool` | Would `a + b` leave the i64 range? Asked BEFORE adding — arithmetic wraps, so a wrapped sum cannot be told apart from a small correct one |
| `a.mulOverflows(b: i64)` | `bool` | Same question for `a * b`, by a division bound (exact at `I64_MIN`) |

### Comparison — one generic each, not an i64/f64 pair

These five are `generic fn`, so ONE name covers every numeric type. The type
argument is inferred at the call site — from the type a binding declares, or from a
literal argument — so `<T>` is written only when neither source answers (a `return`,
or an identifier argument with no annotation). Each instantiation mangles to one C
name per type — `abs<i64>` is `abs_i64`.

| Call | Returns | Description |
|------|---------|-------------|
| `x.abs()` | `T` | Absolute value |
| `x.min(b: T)` | `T` | Smaller of two |
| `x.max(b: T)` | `T` | Larger of two |
| `x.clamp(lo: T, hi: T)` | `T` | Clamp to `[lo, hi]` |
| `x.sign()` | `T` | Sign: `-1`, `0`, or `1`. Generic, so it reaches `f64` too |

The prefix form is the same C symbol and stays legal — reach for it when the
receiver form has nothing to infer from (`abs<i64>(m - 1)` in a `return`):

```blitz
import "std/math.blz"

fn bounds(n: i64, x: f64) -> i64
    const d: f64 = abs(x)                // the annotation supplies f64
    const c: i64 = n.clamp(0, 10)        // the receiver supplies i64
    return c + min(3, 4)                 // the literals supply i64
end
```

There is no hand-monomorphized `abs_f64` beside `abs_i64` to call by name — a
per-type pair is the pattern CLAUDE.md forbids user code from writing. `pow` on an
`i64` and on an `f64` are NOT such a pair: the float one binds libc `pow`, the
integer one is a Blitz loop returning `Result<i64>`; one spelling, dispatched by
the receiver.

### libm wrappers (all pure, no `performs`)

| Call | Returns | Description |
|------|---------|-------------|
| `x.sqrt()` | `f64` | IEEE-754 square root |
| `x.floor()` | `f64` | Round toward −∞ |
| `x.ceil()` | `f64` | Round toward +∞ |
| `x.round()` | `f64` | Round to nearest, ties away from zero |
| `x.trunc()` | `f64` | Round toward zero |
| `x.pow(e: f64)` | `f64` | `x ^ e` |
| `x.fmod(b: f64)` | `f64` | Floating-point remainder |
| `x.fma(y, z)` | `f64` | `x * y + z` rounded **once** (fused multiply-add) |
| `y.atan2(x: f64)` | `f64` | Two-argument arctangent |
| `x.sin()` | `f64` | Sine (radians) |
| `x.cos()` | `f64` | Cosine (radians) |
| `x.tan()` | `f64` | Tangent (radians) |
| `x.exp()` | `f64` | e^x |
| `x.log()` | `f64` | Natural logarithm |
| `x.log2()` | `f64` | Base-2 logarithm |

Each wrapper exists for **both float types**: on an `f32` receiver the same call
resolves to the `_f32` twin (`x.sqrt()` is `sqrt_f32`, libm's `sqrtf`) and
returns `f32`, so single-precision code never round-trips through a double.

**`x.fma(y, z)` is the one way to ask for a fused multiply-add.** `x * y + z`
is two operations, each rounded at its type, in every build: emitted C is
compiled with `-ffp-contract=off` (tools/cflags.sh), so the C compiler never
fuses it, whatever the `-O` level or the machine. `x.fma(y, z)` rounds once, at
the receiver's type (`fma_f32` is libm's `fmaf`), and its result is the same
bits in every build too. It is one instruction where the target has one
(x86-64-v3, arm64) and a correctly rounded libm call elsewhere (baseline
x86-64, wasm), so it is the fast form only on an FMA target. On an integer
receiver it is `E_UFCS_RECV`, naming the float types it is declared for.

### Type conversions

Free functions: they name both types, so neither side is a receiver.

| Call | Returns | Description |
|------|---------|-------------|
| `x.toInt()` | `Result<i64, NumberError.NotANumber \| NumberError.OutOfRange>` | Truncate toward zero (`-1.9` → `-1`). `Error` on NaN and on a magnitude outside i64 — the bare C cast is *undefined* there, not merely lossy. **The only way to narrow a float to an integer**: the implicit form is refused (see below) |
| `n.toFloat()` | `f64` | Integer-to-float widening. Infallible — widening cannot fail (exact to 2^53) |

**A float never lands in an integer slot implicitly.** `const x: i64 = 1.5` and
`const x: u8 = 300.9` are rejected — at a declaration (`T047`), an argument (`E_ARG_TYPE`), a return
(`T048`), a struct-literal field (`T053`) and an assignment target (`T054`)
alike, because all five ask one predicate. Say it explicitly instead:

```blitz
import "std/math.blz"

fn to_count(x: f64) -> Result<i64>
    const n: i64 = x.toInt()?              // or `x.toInt() ?? 0`
    return Ok(n)
end
```

Truncation is toward zero, so compose with a rounding when that is not what you
want: `x.floor().toInt()`, `x.round().toInt()`.

The **widening** directions are unaffected and stay implicit — `const w: f64 =
5` and `i32` into `i64` are value-preserving.

### PRNG

| Call | Returns | Description |
|------|---------|-------------|
| `Random.seed()` | — | Seed the PRNG from OS time (call once before `random_*`); `performs rng` |
| `Random.float()` | `f64` | Uniform `f64` in `[0.0, 1.0)` |
| `Random.range(lo: i64, hi: i64)` | `i64` | Uniform integer in `[lo, hi)`; returns `lo` when `hi <= lo` |

Not a CSPRNG (clock-seeded, reproducible within a second) — secrets come from
`Crypto.randomBytes` / `Crypto.randomHex`.

---

## Result Type Helpers

Every `Result<T>` shares the same shape (`Result_i64`, `Result_string`, … are its C names only — in Blitz source they are `E_MANGLED_NAME`):

```blitz
// Inside a Result-returning fn, omit the type argument — it comes from the
// declared return. These bindings sit outside one, so they state it.
mut ok_val   = Ok<i64>(42)
mut err_val  = Error<i64>(LookupError.Empty, "bad")
mut ok_str   = Ok<string>("data")
mut err_str  = Error<string>(LookupError.NoMatch, "fail")

// Access — only `.ok`, `.value`, `.error` exist (no `.is_error`)
mut res: Result<i64> = ok_val
const is_ok: bool = res.ok        // bool
const got: i64 = res.value        // T (only valid when ok)
const why: string = res.error     // string (only valid when not ok)

if not res.ok println(res.error) end
if not err_val.ok println(err_val.error) end
println(ok_str ?? "")
println(err_str ?? "default")
```

The macro variants in `preamble.h` are: `Ok_i64`, `Error_i64`, `Ok_string`, `Error_string`, `Ok_bool`, `Error_bool`, `Ok_void`, `Error_void`.

### Generic `Result<T>`

User-defined types work too — codegen auto-emits `Result_<T>` + `Ok_<T>` + `Error_<T>` for any `T` not in the preamble set:

```blitz
struct Point
    x: i64
    y: i64
end

fn make_point(x: i64, y: i64) -> Result<Point>
require x >= 0
    return Ok(Point { x: x, y: y })
end
```

The `?` operator works on arbitrary `Result<T>` (inline unwrap, no `_Generic` dispatch).

---

## `std/vec.blz`

**In the prelude** — every file outside `std/` sees this module without an `import` line ([SYNTAX.md §16](SYNTAX.md)).

Generic, arena-backed dynamic vector. `Vec<T>` monomorphizes to a flat C struct
per instantiation — zero vtables, zero boxing. The receiver `v` carries both its
type argument and its arena, so neither is written at a call site.

```blitz
fn basics(arena: *Arena) -> Result<i64>
    mut v: Vec<i64> = Vec.new(arena, 16)
    v.push(42)
    v.push(7)

    mut r: Result<i64> = v.at(0)   // bounds-checked
    if r.ok println(r.value) end               // 42
    return Ok(v.length)                        // 2
end
```

### Core API

| Call | Returns | Description |
|------|---------|-------------|
| `Vec.new(arena: *Arena, capacity: i64)` | `Vec<T>` | Allocate with an initial capacity; the arena is stored on the Vec (field `arena: *Arena`) so mutating ops read it from the receiver |
| `v.push(item: T)` | `Result<void, LimitError.ArenaBudget>` | Append, doubling the buffer in the Vec's arena when full. **One push**: the capacity is a sizing hint, not a limit, and whether the call can fail is a property of the arena — under the default `OomPolicy.Abort` an exhausted arena aborts and the `Error` is unreachable; under `OomPolicy.Fail` (which also needs a growth cap) it returns `Error(LimitError.ArenaBudget, "oom")`. A command, so a bare statement is its canonical form |
| `Vec.filled(arena: *Arena, n: i64, item: T)` | `Vec<T>` | `n` copies of `item` — every element written, so all of `0 .. n` is indexable from the start. The buffer of `n` elements, carrying its length |
| `Vec.empty(arena: *Arena)` | `Vec<T>` | An empty Vec that holds no buffer yet (`capacity` 0), allocating in `arena` at its first push — for a Vec that usually stays empty, where `Vec.new`'s minimum capacity would be wasted |
| `v[i]` | `T` (a place) | THE element access — the language's, not a call. Checked in every build: an index outside `0 .. v.length` stops the program with `bounds: v[i] (index 7, length 3) at <file>:<line>`. Sees through one pointer (`v: *Vec<T>`) |
| `v.at(index: i64)` | `Result<T, LookupError.NoSuchIndex>` | The value form of `v[i]`: `Error(LookupError.NoSuchIndex)`, "index out of range", when out of range — an out-of-range index is an expected input here, said by an `if` in the body |
| `v.truncate(n: i64)` | — (a command) | Keep the first `n` elements (the buffer stays). The one way to lower `length` from outside std/, where the fields are read-only (`E_READONLY_FIELD`). Its `require` clauses state that `n` is neither negative nor past the length; breaking either stops the program at the call (`precondition: n <= v.length (4 <= 3) — v.truncate(4) at f.blz:9`), so there is no Error and a bare `v.truncate(n)` is the whole spelling — `v.clear()` empties it |
| `v.remaining()` | `i64` | Slots available before the next grow |
| `v.length` | `i64` | Element count — a **field**, read-only outside std/ |
| `v.capacity` | `i64` | Allocated slots — a **field**, read-only outside std/ |
| `v.data` | `*T` | The raw buffer — readable; subscripting it is a raw subscript, written `raw(v.data[i])` (`E_RAW_SUBSCRIPT` otherwise) |

### Extended API

The calls below cover the mutating, structural, and query operations the core
API does not. Two kinds of failure, one per kind of call: a VALUE form (`pop`,
`last`, like `at`) answers an empty Vec with an `Error` it returns from an `if`
in its body, because that input is expected; a COMMAND (`swap`, `removeAt`,
`insertAt`, like `truncate`) states the indices it needs as `require` clauses,
and an index outside them stops the program at the caller's call (R69).
An element is written with `v[i] = x` — a Vec has no `set` (`E_VEC_SET`).

| Call | Returns | Description |
|------|---------|-------------|
| `v.pop()` | `Result<T, LookupError.Empty>` | Remove and return the last element; `Error(LookupError.Empty)`, "pop from an empty Vec", when empty |
| `v.last()` | `Result<T, LookupError.Empty>` | Peek at the last element without mutation; `Error(LookupError.Empty)`, "last of an empty Vec", when empty |
| `v.clear()` | — | Reset length to zero; capacity and backing buffer are preserved |
| `v.clone(arena: *Arena)` | `Vec<T>` | A copy in `arena` that shares no memory with it, at any depth: the one way to have a second Vec of the same elements. In a function that returns the copy, build it with a `push` loop while L015 refuses `return v.clone(arena)` read after the source's arena is freed |
| `v.ref(index: i64)` | `Result<*T, LookupError.NoSuchIndex>` | A pointer to the element, to read or change it where it is: `(v.ref(i)?).push(x)`; Error out of range. Take it again after a push: one that grows moves the elements, and a write through the old pointer is lost. It names the slot, not the element: after a `pop`, a `swap` or a `removeAt` the same pointer reads what the slot holds now |
| `v.append(src: Vec<T>)` | `Result<void, LimitError.ArenaBudget>` | Move every element of `src` to the end; `src` is handed over. `extend` copies instead |
| `Vec.retain(&v, fn(x: T) -> bool … end)` | — | Keep the elements the closure answers true for, in place and in order. The closure may read `v`, whose elements move as it goes, and must not change its length: an element it pushes is dropped, one it clears can come back, and a `truncate` under the walk stops the program |
| `v.swap(i: i64, j: i64)` | — (a command) | Swap two elements; `require` both indices in range, so an index outside stops at the call and a bare `v.swap(i, j)` is the whole spelling |
| `v.removeAt(index: i64)` | `T` | Ordered removal — shifts elements left; returns the removed element itself; `require` the index in range |
| `v.insertAt(index: i64, item: T)` | — (a command) | Insert at `index` (0..=len), shifting right; grows from the Vec's arena if full; `require` the index in `0 .. v.length + 1`, so a bare call is the whole spelling |
| `v.reverse()` | — | Reverse elements in place |
| `v.extend(src: *Vec<T>)` | — | Append every element of `src`; `dst` and `src` must not alias |
| `v.slice(arena: *Arena, start: i64, end_idx: i64)` | `Vec<T>` | A fresh Vec in `arena` holding a copy of `v[start .. end_idx]` — one allocation and one copy, never sharing `v`'s buffer; `v.slice(a, 0, v.length)` copies the whole Vec. `require` the run inside `0 .. v.length`, so a run outside it stops at the call |

```blitz
fn shuffle(arena: *Arena) -> Result<i64>
    mut v: Vec<i64> = Vec.new(arena, 4)
    v.push(3)
    v.push(1)
    v.push(2)

    v.reverse()                          // [2, 1, 3]
    const last: i64 = v.pop()?           // returns 3; length → 2
    v.insertAt(0, 99)                   // [99, 2, 1]
    const removed: i64 = v.removeAt(1)  // returns 2; [99, 1]

    mut extra: Vec<i64> = Vec.new(arena, 2)
    extra.push(5)
    v.extend(&extra)                     // [99, 1, 5]
    return Ok(last + removed + v.length)
end
```

### Growth strategy

When a `Vec` is full, `v.push(x)` doubles its capacity (or takes `8` from
empty). If the buffer is the arena's last allocation and its chunk has room,
the arena extends it where it stands. Otherwise it allocates a new buffer,
shallow-copies the elements, and leaves the old one behind: it stays valid
arena memory until `arena.reset()`, since an arena frees nothing on its own. A
new buffer larger than the arena's chunk size gets a chunk with room for twice
itself, so the doubling after a move extends in place and only every other
doubling copies. Doubling amortizes O(1). `StringBuilder`, `Buffer`, `Deque` and
a JSON array grow the same way.

In OOM-resilient contexts (a worker under `OomPolicy.Fail`) the same `push` is the
recovery path: it routes through `arenaTryAllocTyped` internally and returns
an Error of the kind `LimitError.ArenaBudget` instead of printing to `stderr` and aborting.

```blitz
fn collect_data(arena: *Arena) -> Result<Vec<i64>>
    mut v: Vec<i64> = Vec.new(arena, 4)
    // Growth is OOM-aware and reads v.arena — no arena argument:
    v.push(42)?
    v.push(99)?
    return Ok(v)
end
```

### Notes

- `v[i]` out of range STOPS the program at that line (R64 D1 — a defect, like an overflow); the named calls (`at`, `set`, `pop`, `swap`, `removeAt`, `truncate`) return `Error` via `require` contracts instead.
- Works with any `T` — primitive (`Vec<i64>`, `Vec<string>`), user struct (`Vec<Point>`), or pointer-to-user-struct (`Vec<*Point>` mangles to `Vec_ptr_Point` in C, because the codegen turns trailing `*`s into a leading `ptr_`).
- `Vec` is in the prelude, which the parser reads BEFORE the file's own declarations — so `Vec<Foo>` always parses as a type, never as `Vec < Foo`.
- An element is a receiver like any other value, a generic one included — `v[0].push(x)` on a `Vec<*Vec<i64>>`, `hs[0].v.push(7)` through a struct element.

---

## `std/iter.blz`

Eager iterator combinators and sort/search over `Vec<T>`. Import
`std/iter.blz` (`Vec` itself is in the prelude). The lazy fused chain —
`v.iter().map(f).sum()` — needs no import at all: the head `v.iter()` (prefix
spelling `Vec_iter<T>(&v)`) is recognized by the compiler, not declared in this
module.

`.iter()` is what tells the two apart: `v.map(f)` builds a `Vec`, `v.iter().map(f)`
is a link of a fused chain, which `.collect()` ends in a `Vec`. The eager one is in
the arena of `v`; the chain's is in the ambient one. The closure writes names only; its types are the ones
below (IDIOMS, "Closures-as-arguments").

| Call | Returns | Description |
|------|---------|-------------|
| `v.map(body: fn(T) -> U)` | `Vec<U>` | Transform every element; the result Vec is allocated into the source's arena |
| `v.filter(body: fn(T) -> bool)` | `Vec<T>` | Keep elements for which `body` returns true |
| `v.fold(init: R, body: fn(R, T) -> R)` | `R` | Left-to-right reduction starting from `init` |
| `v.sort(cmp: fn(T, T) -> i64)` | — | Stable sort of `v` itself: O(n log n) comparisons and O(n) moves in any order, n - 1 comparisons when already sorted. Past 16 elements out of order it takes two `i64` per element from a scratch arena it frees before returning, never from `v`'s. `cmp(a, b)` returns <0, 0, or >0 (the C `qsort` convention) |
| `v.find(pred: fn(T) -> bool)` | `Result<i64, LookupError.NoMatch>` | Index of the first element matching `pred`; `Error(LookupError.NoMatch)`, "not found", if none matches |

```blitz
import "std/iter.blz"

fn ordered(arena: *Arena) -> Result<i64>
    mut v: Vec<i64> = Vec.new(arena, 8)
    mut words: Vec<string> = Vec.new(arena, 8)

    v.sort(fn(a, b) return a - b end)
    words.sort(fn(a, b) return a.cmp(b) end)

    const lengths = words.map(fn(w) return w.length end)      // Vec<i64>
    const letters = lengths.fold(0, fn(sum, n) return sum + n end)
    return Ok(letters + (v.find(fn(x) return x > 10 end) ?? -1))
end
```

---

## `std/os.blz`

```blitz
import "std/os.blz"

const nargs: i64 = OS.argCount()
```

OS-level bindings for process execution and command-line arguments. A pipe is a
`Process` and a directory a `Dir`: value structs holding the handle, as `File` does,
so the only way to hold one is to have consumed the `Result` of its open — there
is no `0` to forget to check. Each is released by its close (`@release`, L016),
and, like every type a declaration releases, is opaque outside std/: its handle
is the address of the C object its open returned, so a program never reads it,
writes it or builds a `Process { … }` / `Dir { … }` of its own (`E_OPAQUE_FIELD`,
IDIOMS "Open files").

| Call | Returns | Description |
|------|---------|-------------|
| `OS.argCount()` | `i64` | Total number of CLI arguments |
| `OS.cpuCount()` | `i64` | How many processors this program may run on, at least 1; a container or `taskset` gives fewer than the machine has. Performs `env` |
| `OS.getArg(arena: *Arena, index: i64)` | `string` | The N-th CLI argument |
| `OS.getenv(arena: *Arena, name: string)` | `string` | Environment variable (empty when unset); performs `env`. Not a `Result`: an unset variable is an answer, not a failure, and nothing can refuse the read |
| `OS.ignoreSigpipe()` | `Result<void, SystemError>` | Ignore SIGPIPE for the rest of the process: writes to a dead pipe fail with EPIPE instead of killing it. For commands whose `defer` cleanup must run even if the output consumer stops reading. `cannot ignore SIGPIPE` when the disposition could not be set; Ok and a no-op on Windows |

### Programs — `import "std/process.blz"`

A program is started from its absolute path and its arguments. No shell reads them, so a
space, a quote or a `;` in an argument is that character. All of it performs `proc`, and an
`allow proc exec("<path>")` names the program (SYNTAX.md "Granular resource capabilities",
rule 11). It runs on Linux. The code
for macOS is written, and nobody has run it there yet. On Windows it is not written: `run` and
`start` answer an `Error` that says so. A `wasm32-wasip1` build refuses a program that needs it
(`E_TARGET_EFFECT`).

What to start, a `Command`:

| Call | Description |
|------|-------------|
| `Command.new(arena: *Arena, program: string)` | The program at an absolute path, with no arguments yet |
| `Command.find(arena: *Arena, name: string)` | `Result<string, ProcessError>`: the absolute path of the first file called `name` on the PATH that this user may execute. `NotFound` says that every folder could be asked and none has it. Where one could not be, the `Error` names it and has its kind: `OutsideGrant` for one that no grant names, `Denied` for one that this user may not search. Performs `env, fs` |
| `c.arg(text)` | One more argument, as it is |
| `c.arg0(name)` | The name it is called by, its argument 0; without it, its path. Only a name: which file runs, and what a grant is matched against, is the path. A script does not get it (the kernel gives its interpreter the script's path) |
| `c.dir(path)` | The folder it starts in; without it, this program's |
| `c.env(name, value)`, `c.clearEnv()` | One variable more, or in place of this program's; none of this program's |
| `c.stdinText(text)`, `c.stdinPath(path)`, `c.stdinPipe()`, `c.stdinNull()` | Its input: a text, a file, what `p.write` writes, nothing |
| `c.stdoutTo(file)`, `c.stdoutPipe()`, `c.stdoutNull()` | Its output: an open `File` (which stays the caller's to close), `p.readLine` and `p.readAll`, nowhere |
| `c.stderrTo(file)`, `c.stderrToStdout()`, `c.stderrNull()` | Its errors: an open `File`, where its output goes, nowhere |
| `c.timeout(ms)` | It has that many milliseconds; then it is killed, and `ProcessExit.TimedOut` says so. The limit counts whatever this program does, and after its end; `run` comes back at it even where something the program started holds its pipes open |
| `c.ownGroup()` | `p.stop()`, `p.kill()` and the limit reach the programs that it starts too; at the limit, whatever is left of the group is ended, also where the program itself has ended by then. On a terminal the group is in the background: it can print (also under `stty tostop`), and reading the terminal stops it |
| `c.run(arena)` | `Result<ProcessOutput, ProcessError \| FsError>`: start it, collect what it prints, wait for its end |
| `c.start(arena)` | `Result<Process, ProcessError \| FsError>`: start it and go on |

`run` gives an empty input and collects output and errors apart; `start` shares this
program's three streams. Either answers an `Error` when the program could not be started —
`cannot start '/usr/bin/git': No such file or directory`. A script that its interpreter keeps from
starting says so: `cannot start '/opt/run': its interpreter '/bin/sh': outside this program's grant …`.
A program that ran and failed is `Ok`: only the caller knows what `grep`'s 1 means to it.

`ProcessOutput` holds `exit: ProcessExit`, `stdout: string` and `stderr: string`. `ProcessExit` is
`Exited(i64)`, with its status, `Signalled(i64)`, with the signal that ended it, or `TimedOut`;
`exit.succeeded()` is `Exited(0)`.

```blitz
import "std/process.blz"

allow proc exec("/usr/bin/curl")

enum FetchError
    Failed
    TimedOut
end

fn fetch(arena: *Arena, url: string) -> Result<string> performs proc
    mut curl: Command = Command.new(arena, "/usr/bin/curl")
    curl.arg("-sS")
    curl.arg(url)
    curl.timeout(10000)
    const out: ProcessOutput = curl.run(arena)?
    match out.exit
        case ProcessExit.Exited(status) if status == 0 => return Ok(out.stdout)
        case ProcessExit.Exited(status) => return Error(FetchError.Failed, f"curl ended with {status}: {out.stderr}")
        case ProcessExit.Signalled(signal) => return Error(FetchError.Failed, f"curl was ended by signal {signal}")
        case ProcessExit.TimedOut => return Error(FetchError.TimedOut, "curl took more than 10 seconds")
    end
end
```

A program that runs is a `Process`, owed one `wait()` on every path (L016), a `?` that leaves
early among them. What can fail in between goes in a function that is handed it:

```blitz
import "std/process.blz"

allow proc exec("/usr/bin/bc")

fn ask(a: *Arena, bc: Process) -> Result<string> performs proc
    bc.write(a, "6 * 7\n")?
    return bc.readLine(a)
end

fn main()
    mut c: Command = Command.new(ambient, "/usr/bin/bc")
    c.stdinPipe()
    c.stdoutPipe()
    const bc: Process = c.start(ambient)?
    const answer: Result<string> = ask(ambient, bc)    // no `?` here: it would leave with `bc` unwaited
    const exit: ProcessExit = bc.wait()?
    println(answer?)
    println(exit.succeeded())
end
```

| Call | Description |
|------|-------------|
| `p.wait()` | `Result<ProcessExit, ProcessError.Lost>`: close its pipes, wait for its end, say how it ended. Releases the `Process` (`@release`): every `Process` is waited for once (L016) |
| `p.ended(ms)` | `Result<bool, ProcessError.Lost>`: whether it has ended, after waiting at most `ms` milliseconds; less than 0 waits without a limit. The `Process` is still owed its `wait` |
| `p.stop()`, `p.kill()` | `Result<void, ProcessError.Lost>`: ask it to end (SIGTERM); end it at once (SIGKILL) |
| `p.readLine(arena)`, `p.readAll(arena)` | `Result<string, StreamEnd \| ProcessError>`: from its output pipe; the end is `StreamEnd.Reached` for a line, as for `Stdin.readLine`, and an empty text for `readAll`, whose failures are `ProcessError`'s alone. A read that broke off is an Error, never what had come so far |
| `p.write(arena, text)`, `p.closeStdin(arena)` | `Result<void, ProcessError>`: to its input pipe, and the end of it. A program that reads no more is `ProcessError.InputClosed`, never SIGPIPE |

A program that nobody waited for, because this one ended first, goes on running, until
its limit if it has one: nothing else kills it.

A pipeline is a program like any other, and says so: `/bin/sh` with the arguments `-c` and
its text, under `exec("/bin/sh")` and a grant for each program that the shell starts.

### An interrupt — `OS.catchInterrupt()`

| Call | Returns | Description |
|------|---------|-------------|
| `OS.catchInterrupt()` | `Result<void, SystemError>` | From here SIGINT, SIGTERM and SIGHUP no longer end the program at once. One more that comes before `OS.interruptedBy()` has answered for the first does. Performs `proc` |
| `OS.interruptedBy()` | `i64` | The signal that came since the last time this answered, or 0: each is answered for once, so keep the number if you need it twice. Performs `env`: nothing can refuse the read |
| `OS.exitBySignal(signal)` | — | End the program as that signal ends one: whoever started it sees the signal, so a shell loop stops as it does after a Ctrl-C, and goes on after an `exit(130)`. An `exit(n)` in all else: no `defer` runs, and what was printed is written out. Where the signal ends no program (SIGCHLD; SIGSTOP, once it is continued; any on Windows) the status is 128 + the signal. A number outside 1 to 64 stops the program. Performs `unsafe`, as `exit` does |

An interrupt is a value: `p.ended(ms)` comes back early when one comes, the program asks
`OS.interruptedBy()`, and returns from where it is, so its `defer`s run as at any other end.
No code of the program runs inside a signal handler. Once it has answered, the next one is the
first again, so a program can wait for another that handles its Ctrl-C and goes on, which the
terminal sends to both:

```blitz
import "std/os.blz"
import "std/process.blz"

allow env                             // OS.interruptedBy
allow unsafe                          // exit, and OS.exitBySignal
allow proc exec("/usr/bin/psql")

fn main()
    OS.catchInterrupt()?
    mut c: Command = Command.new(ambient, "/usr/bin/psql")
    const psql: Process = c.start(ambient)?
    loop
        if psql.ended(-1)? break end
        _ = OS.interruptedBy()        // psql's to handle; it ends when it wants to
    end
    match psql.wait()?
        case ProcessExit.Exited(status) => exit(status)
        case ProcessExit.Signalled(signal) => OS.exitBySignal(signal)   // as psql did
        case ProcessExit.TimedOut => exit(1)
    end
end
```

### Directory creation

| Call | Returns | Description |
|------|---------|-------------|
| `Dir.create(path: string)` | `Result<void, FsError>` | Create a directory and any missing parents (`mkdir -p`). An existing directory is **success**, so it is safe to call unconditionally |
| `Dir.createOwnerOnly(arena: *Arena, path: string)` | `Result<void, FsError>` | Create a directory that only its owner may enter (mode `0o700` from the `mkdir` itself). Exclusive: an existing path is an `Error`, and no missing parent is made |

There is no non-recursive twin. `mkdir -p` is what a caller wants and it is
idempotent, so a `Dir.create` / `Dir.createAll` pair would be two spellings of
one operation (Golden Rule #6). The two failures worth branching on carry their
own messages — the path already exists as a **file**, and permission denial:

```blitz
import "std/os.blz"

fn ensure_cache(root: string) -> Result<void> performs fs
    Dir.create(root)?            // no File.isDir guard — the guard would race
    return Ok()
end
```

### Directory listing

| Call | Returns | Description |
|------|---------|-------------|
| `Dir.open(arena: *Arena, path: string)` | `Result<Dir, FsError>` | Open a directory. An `Error` when it cannot be — `cannot open directory 'p': No such file or directory` — carrying `strerror(errno)` and the path, held in `arena`. Pair it with `defer d.close()?` on the next line |
| `d.read(arena: *Arena)` | `Result<string, StreamEnd \| FsError>` | Next entry name — the bare name, not a path. `.` and `..` are skipped. `StreamEnd.Reached` after the last one; an `FsError` is a read that failed |
| `d.close()` | `Result<void, FsError>` | Close the directory; `cannot close the directory` when the OS refused. Releases the `Dir` (L016): `defer d.close()?` is the canonical form, `defer _ = d.close()` where nothing can propagate it |

```blitz
import "std/os.blz"

fn walk(arena: *Arena) -> Result<void>
    const d: Dir = Dir.open(arena, ".")?
    defer d.close()?
    loop
        const e = d.read(arena)
        if not e.ok break end
        println(e.value)
    end
    return Ok()
end
```

---

## `std/json.blz`

```blitz
import "std/json.blz"

mut p: JSONParser = JSONParser.new(arena, "{\"a\": 1}")
```

Minimal JSON parser and builder. Supports strings, numbers, booleans, null,
arrays, and objects. A node is a `*JSONNode`, but every function is named
`JSON_*` rather than `JSONNode_*`, so the whole surface is the namespace form.

### Types

| Struct | Fields | Description |
|--------|--------|-------------|
| `JSONNode` | `value: JSONValue` | A parsed or built JSON value; read it through `JSON_type`, `JSON_count`, `JSON_key`, `JSON_value`, `JSON_index` and the `JSON_get*` accessors, or `match` on `value` |
| `JSONValue` | `Null`, `Bool(bool)`, `Int(i64)`, `Float(f64)`, `Str(string)`, `Array(JSONList)`, `Object(JSONMap)` | One variant per kind, carrying only that kind's payload: 40 bytes where the flat node was 88 |
| `JSONList` | `items`, `count`, `cap` | An array's elements |
| `JSONMap` | `keys`, `values`, `count`, `cap` | An object's members, in first-seen order |
| `JSONParser` | `arena`, `src`, `pos`, `length`, `hasError`, `error` | Parser state |

### Node type constants

Top-level `const` declarations (not the zero-arg accessor functions an earlier
version of this doc described) — compare against `JSON_type(node)` (`Int` and `Float` both report `JSONType_Number`):

| Const | Value | Description |
|-------|-------|-------------|
| `JSONType_Null` | 0 | null |
| `JSONType_Bool` | 1 | true/false |
| `JSONType_Number` | 2 | Number |
| `JSONType_String` | 3 | String |
| `JSONType_Array` | 4 | Array |
| `JSONType_Object` | 5 | Object |

### Reading

| Call | Returns | Description |
|------|---------|-------------|
| `JSON.parse(arena: *Arena, src: string)` | `Result<*JSONNode, JSONError>` | Parse ONE complete JSON document. `Error` carries the parser's own message ("Unterminated string", "Invalid number '1.2.3': …"); trailing content after the value is rejected per RFC 8259. Propagate with `?` |
| `JSON.get(node: *JSONNode, key: string)` | `*JSONNode` | Object field by key |
| `JSON.index(node: *JSONNode, idx: i64)` | `*JSONNode` | Array element by index |
| `JSON.getString(node: *JSONNode)` | `string` | String value, escapes already decoded |
| `JSON.getBool(node: *JSONNode)` | `bool` | Bool value |
| `JSON.getInt(node: *JSONNode)` | `i64` | Integer value. Exact for every i64 — integer nodes are not routed through f64 — and truncates toward zero on a fractional node |
| `JSON.getFloat(node: *JSONNode)` | `f64` | Float value; an integer node widens to f64 |

### Construction & serialization

| Call | Returns | Description |
|------|---------|-------------|
| `JSON.newNull(arena: *Arena)` | `*JSONNode` | Create a null node |
| `JSON.newBool(arena: *Arena, val: bool)` | `*JSONNode` | Create a bool node |
| `JSON.newInt(arena: *Arena, val: i64)` | `*JSONNode` | Create an integer node (exact for every i64) |
| `JSON.newFloat(arena: *Arena, val: f64)` | `*JSONNode` | Create a fractional node. NaN and the infinities have no JSON spelling and serialize as `null`, so the emitted document stays parseable |
| `JSON.newString(arena: *Arena, val: string)` | `*JSONNode` | Create a string node; pass the real bytes, escaping happens on serialize. The node holds `val` itself, not a copy |
| `JSON.newArray(arena: *Arena)` | `*JSONNode` | Create an empty array (capacity grows with content) |
| `JSON.newObject(arena: *Arena)` | `*JSONNode` | Create an empty object (capacity grows with content) |
| `JSON.push(arena: *Arena, arr: *JSONNode, val: *JSONNode)` | — | Push to an array |
| `JSON.set(arena: *Arena, obj: *JSONNode, key: string, val: *JSONNode)` | — | Set an object field |
| `JSON.stringify(arena: *Arena, node: *JSONNode)` | `string` | Serialize to a JSON string. It is UTF-8 whatever the texts hold: a byte that is no part of a character is written `\ufffd` |
| `node.clone(arena: *Arena)` | `JSONNode` | A copy of the node and of all under it, sharing no memory with it. L015 still refuses it once the source's arena is freed: `JSON.parse` the text of `JSON.stringify` in the other arena |

```blitz
import "std/json.blz"

fn roundtrip(arena: *Arena) -> Result<i64>
    mut node: *JSONNode = JSON.parse(arena, "{\"k\": [1, true]}")?
    mut arr: *JSONNode = JSON.get(node, "k")
    println(JSON.getInt(JSON.index(arr, 0)))     // 1

    mut out: *JSONNode = JSON.newObject(arena)
    JSON.set(arena, out, "n", JSON.newInt(arena, 1))
    mut list: *JSONNode = JSON.newArray(arena)
    JSON.push(arena, list, JSON.newString(arena, "x"))
    JSON.set(arena, out, "a", list)
    println(JSON.stringify(arena, out))          // {"n":1,"a":["x"]}
    return Ok(0)
end
```

Parse and serialize are **inverses**: every escape is decoded on the way in and
re-encoded on the way out, and a number round-trips to the same value, so
parsing a serialized node holds the same data as the original. The first cycle
may normalize the TEXT — `\/` becomes `/`, an escaped codepoint becomes the raw
UTF-8 byte, `1e3` becomes `1000` — because each has a shorter spelling of equal
value; every cycle after the first is a fixpoint.

### Parser internals (present, but not the API to call)

`std/json.blz` also exports the recursive-descent machinery behind `JSON.parse`:
`JSONParser.new`, `p.peek()`, `p.advance()`, `p.skipWhitespace()`, `p.error(msg)`,
`p.parseValue()`, `p.parseString()`, `p.parseArray()`, `p.parseObject()`, plus the
capacity helpers `JSON.grow_children` / `JSON.grow_kv`, the depth guard
`JSON.decDepth`, and the serializer worker `JSON.stringifyNode`. They are
visible because Blitz has no module-private modifier, not because they are a
supported surface — they assume parser invariants (cursor position, depth
budget) that `JSON.parse` establishes. Listed here so you recognize them in a
stack trace rather than reach for them; drive the parser through `JSON.parse`
and the tree through `JSON.get` / `JSON.index`.

---

## `std/concurrency.blz` — Structured Concurrency

Import: `import "std/concurrency.blz"`. Every function here carries `performs sync`.

### Raw runtime FFI

Free functions — the runtime owns no Blitz type. The entry points under
`spawn` and `Channel<T>` (`blitz_spawn`, `blitz_channel_new`,
`blitz_channel_send_begin` / `_send_commit`, `blitz_channel_recv_begin` /
`_recv_commit`, `blitz_channel_slab_footprint`) take a channel as its bare
`i64` handle, with nothing that says its payload type, so they are private to
std/ (`E_PRIVATE` by name): a program reaches them through the `spawn` keyword
and a `Channel<T>`'s functions. The two a program calls by name:

| Call | Returns | Description |
|------|---------|-------------|
| `(arena: *Arena).checkCancelled()` | `Result<void, TaskError.Cancelled>` | Explicit cancellation check point for a loop with no `send`/`recv` in it: `TaskError.Cancelled` once the arena is being reset. Write `a.checkCancelled()?` — the body returns, its defers run and the reset joins the task; a bare call is `E_UNUSED_RESULT` |
| `Time.sleepMillis(ms: i64)` | — | Millisecond sleep (`performs time`). The built-in `sleep` takes whole seconds; this is the one to use for backoff and polling intervals |

### Generic `Channel<T>` (monomorphized)

| Call | Returns | Description |
|------|---------|-------------|
| `Channel.new(arena: *Arena, capacity: i64)` | `Channel<T>` | Allocate a typed channel — `T` comes from the annotated binding. `capacity=0` → rendezvous |
| `ch.send(value: T)` | `Result<void, TaskError>` | Deep-clones the payload into the slot's slab (L.2.6b), then blocks until the receiver is ready / a buffer slot is free. The sender may reset its arena right after |
| `ch.recv(dst: *Arena)` | `Result<T, TaskError>` | Receiver-owned (L.2.6b): blocks until a value arrives, then deep-clones it into `dst` so it outlives the channel, and resets the drained slot's slab. `Error` on arena reset. Scalar `T` ignores `dst` but still requires it |
| `ch.slabFootprint()` | `i64` | Total bytes held by the channel's slabs: `0` for a scalar payload, and for a slot no send has reached yet. For a test that a receive gives a drained slot's memory back |

`Channel<T>` itself is a thin struct `{ handle: i64 }`, a value: a copy of it
is the same channel, which is how a spawned worker receives one — as a
parameter declared `Channel<T>` (`spawn(arena) worker(ch)`; a local capture is
**L003**). The handle is read, never set: `Channel<T> { handle: h }` is
**`E_READONLY_FIELD`**, since nothing in an `i64` says which `T` the channel
carries.

**Bounded memory (L.2.6b).** A channel whose `T` copy allocates (a string, a
container, or a struct/union holding one)
allocates a per-slot **slab pool** — up to `capacity` slab mini-arenas (1 for a
rendezvous channel), each made by the first send into its slot, so creating a
channel allocates none. `send` deep-clones the payload into the tail slab; `recv`
deep-clones it out into `dst`, then resets the head slab. A slab starts at 256
bytes, grows geometrically while a payload is cloned into it, and keeps what it
grew to — up to 64 KB — when it is reset, so a slot's messages stop costing an
allocation once it has seen one of their size. So channel memory at rest is
bounded by `capacity × 64 KB` regardless of how many messages stream over the
channel's lifetime — it does **not** grow per-message.
**Any other `T`** (i64, bool, a struct or union of scalars, …) allocates **no**
slabs: its copy is a
plain copy, so the channel keeps its zero-overhead path. (Single messages larger
than 64 KB still work — the slab grows for that message, then `recv` resets it
back to its first chunk.)

### Example

```blitz
import "std/concurrency.blz"

fn worker(ch: Channel<i64>) -> Result<void> performs sync
    ch.send(42)?          // performs sync, so the error is must-use
    return Ok()
end

fn main() performs sync
    mut arena = Arena.new(65536)
    defer arena.destroy()   // joins the task, then frees
    mut ch: Channel<i64> = Channel.new(&arena, 4)
    spawn(&arena) worker(ch)
    mut r: Result<i64> = ch.recv(&arena)                  // receiver-owned: dst arena
    println(r.value)
end
```

### A task and a resource

A resource is released once, so nothing copies it. A task takes one by pointer,
and a value that holds one, handed over or captured by value, is
`E_SPAWN_RESOURCE`. A `Channel` carries none (L007).

```blitz
resource Database
    handle: i64
end

// Every resource needs its Disposable impl — the arena calls it on reset/destroy.
implement Disposable for Database
    fn close(self: *Database)
        println("closing database")
    end
end

fn work(db: *Database)
    println(db.handle)
end

fn main() performs sync
    mut db: Database = Database { handle: 7 }
    mut tasks = Arena.new(4096)
    defer tasks.destroy()                 // joins the task, before `db` ends
    spawn(&tasks) work(&db)
end
```

---

## `std/deque.blz` — `Deque<T>`

A double-ended queue over a ring buffer: `pushBack`, `pushFront`, `popFront`
and `popBack` are each O(1), where `Vec.removeAt(0)` shifts every element.
`head` is the front's slot and the i-th element is at `(head + i) mod capacity`;
a push into a full ring doubles it, copying the elements in order (and extends
the buffer in place when the ring is unwrapped and the buffer is the arena's most
recent allocation, Vec's rule). Import it: `import "std/deque.blz"`.

| Function | Signature | Description |
|----------|-----------|-------------|
| `Deque.new` | `(arena: *Arena, capacity: i64) -> Deque<T>` | Empty deque; `capacity` is a sizing hint, floored by `Container_minCapacity` |
| `d.pushBack` | `(item: T) -> Result<void, LimitError.ArenaBudget>` | Append at the back |
| `d.pushFront` | `(item: T) -> Result<void, LimitError.ArenaBudget>` | Insert at the front; same O(1) |
| `d.popFront` | `() -> Result<T, LookupError.Empty>` | Remove and return the front; Error when empty |
| `d.popBack` | `() -> Result<T, LookupError.Empty>` | Remove and return the back; Error when empty |
| `d.front` / `d.back` | `() -> Result<T, LookupError.Empty>` | Read an end; Error when empty |
| `d.at` | `(index: i64) -> Result<T, LookupError.NoSuchIndex>` | The i-th from the front; Error out of range |
| `d.ref` | `(index: i64) -> Result<*T, LookupError.NoSuchIndex>` | A pointer to the i-th from the front, where it is; as `v.ref` |
| `d.clone` | `(arena: *Arena) -> Deque<T>` | A copy in `arena` that shares no memory with it, at any depth |
| `d.clear` | `()` | Empty it, keeping the buffer |
| `d.length`, `d.capacity` | fields | Elements held; the ring's size |

There is no `d[i]`: the checked subscript belongs to `Vec` and `string`. A
`Deque<T>` is transit-safe for `Channel<T>` when `T` is, deep-clones under
`@derive(Clone)` (each live slot by its element type, at its ring index) and
destroys its live elements under `@derive(Destroy)`, as a `Vec<T>` field does.
Measured: the FIFO of `benchmark/std_stress/vec_queue_large` (100 000 live,
`removeAt(0)`) at 45 µs per operation runs on a Deque in nanoseconds
(`deque_queue_large`).

## `std/pool.blz` — Generational Key Pool

Import: `import "std/pool.blz"`.

Provides a **generational slotmap** inside an Arena. It is optimized for
heterogeneous-lifetime objects (connection pools, actor models, cache entries)
where memory is recycled faster than the Arena itself resets. Generations bump on
slot removal, so a stale key is caught at runtime instead of aliasing a new value.

### Data types

| Struct | Fields | Description |
|--------|--------|-------------|
| `Pool<T>` | `slots`, `generations`, `occupied`, `freeList`, `freeTop`, `capacity`, `length`, `poolId` | Generational slotmap backing storage |
| `PoolKey<T>` | `index`, `generation`, `poolId` | A stable identifier for a pooled element |

### API

| Call | Returns | Description |
|------|---------|-------------|
| `Pool.new(arena: *Arena, capacity: i64)` | `Pool<T>` | Allocate a pool of `capacity` slots inside the arena |
| `p.insert(value: T)` | `Result<PoolKey<T>, LimitError.PoolFull>` | Insert a value; `Error(LimitError.PoolFull)`, "pool full", when full. The key is the only handle to the slot, so it is must-use |
| `PoolKey.none()` | `PoolKey<T>` | A key no pool issued — the value of a binding before the insert that gives it its key, the default of a `??`. `get`, `set` and `remove` answer it as they answer a stale key |
| `p.get(key: PoolKey<T>)` | `Result<T, LookupError.NoSuchKey>` | A copy of the value; `Error` on a stale key |
| `p.set(key: PoolKey<T>, value: T)` | `Result<void, LookupError.NoSuchKey>` | Replace the value at a key; `Error` on a stale key. **must-use** — the Error reports the caller's state, so a bare call is `E_UNUSED_RESULT`: `p.set(k, v)?` |
| `p.remove(key: PoolKey<T>)` | `Result<void, LookupError.NoSuchKey>` | Remove the value, reclaiming the slot and bumping its generation; `Error` on a stale key. **must-use** — the Error reports the caller's state, so a bare call is `E_UNUSED_RESULT`: `p.remove(k)?` |
| `p.clone(arena: *Arena)` | `Pool<T>` | A copy in `arena` that shares no memory with it, at any depth. A key `p` issued before the copy finds the same value in both. A key issued after it is that pool's alone, and the other does not tell it apart: it may answer with an element of its own (#1590) |
| `p.with(key: PoolKey<T>, body: fn(*T) -> R)` | `Result<R, LookupError.NoSuchKey>` | Borrow the slot as `*T` for the closure — read or mutate in place; `Error` (without calling the closure) on a stale key |
| `p.length` | `i64` | Occupied slot count — a **field** |
| `p.capacity` | `i64` | Fixed at `Pool.new` — a **field** |

### Example

```blitz
import "std/pool.blz"

struct Actor
    id: i64
    hp: i64
end

fn main()
    mut p: Pool<Actor> = Pool.new(ambient, 100)

    // Insert returns a unique generational key
    const k1: PoolKey<Actor> = p.insert(Actor { id: 1, hp: 100 })?
    const k2: PoolKey<Actor> = p.insert(Actor { id: 2, hp: 80 })?

    // Safe retrieval (returns a copy)
    const hero: Actor = p.get(k1)?
    println(hero.hp)   // 100

    // In-place read or mutation, without copying the whole value out
    const bumped = p.with(k2, fn(a)
        a.hp = a.hp + 10
        return a.hp
    end)
    println(bumped ?? 0)

    // Remove the slot (bumps the generation, reclaiming it for a later insert)
    p.remove(k1)?

    // Subsequent lookups with k1 fail safely
    mut stale_get = p.get(k1)
    if not stale_get.ok
        println("k1 is now stale!")
    end
end
```

---

## `std/test.blz`

**In the prelude of every file with a `test` block.** A helper file WITHOUT test
blocks that uses these helpers imports the module like any other:

```blitz
import "std/test.blz"

pub fn check_positive(n: i64) -> Result<void, AssertError>
    return assertTrue(n > 0)
end
```

Assertion helpers for native `test "..." ... end` blocks (syntax: [SYNTAX.md §25](SYNTAX.md)).
Every assertion is **errors-as-values** — it returns `Result<void>`, so a test never
panics — which means each one must be consumed with `?`. An assertion written
without the trailing `?` discards its own failure and the test always passes
(`E_UNUSED_RESULT` catches it).

**Compiler intrinsics** (no import needed for the check itself, but the file still
needs the import for the harness; type-dispatched at codegen, and they emit a
value-aware diff such as `expected 25, got 24`):

| Call | Pass condition |
|------|----------------|
| `assert(cond: bool)?` | `cond` is true |
| `assertEq(a: T, b: T)?` | `a == b` — scalar `==`, or string equality |
| `assertNe(a: T, b: T)?` | `a != b` |

**Library helpers** (ordinary Blitz functions in `std/test.blz`). All four are
free functions — an assertion has no receiver to hang off:

| Call | Pass condition |
|------|----------------|
| `assertTrue(cond: bool)?` | `cond` is true |
| `assertFalse(cond: bool)?` | `cond` is false |
| `assertOk(r: Result<T>)?` | `r` is `Ok` — a failure is handed on as it is, its kind and its text |
| `assertErr(r: Result<T>)?` | `r` is `Error` — the canonical way to test a failure path |

`assertOk` / `assertErr` take `T` from the **argument**, not from an
annotation: their own return is `Result<void>`, so `assertOk<i64>(r)` on a
binding already declared `Result<i64>` writes the type twice.

```blitz
fn divide(a: i64, b: i64) -> Result<i64>
    if b == 0 return Error(NumberError.DivisionByZero, "divide by zero") end
    return Ok(a / b)
end

test "divide reports both outcomes"
    assertOk(divide(10, 2))?
    assertErr(divide(10, 0))?
    assertEq(divide(10, 2).value, 5)?
end
```

`assertEq` on a struct compares through its `_equal` and renders the diff through
its `_toString`, so the struct needs both — `@derive(Equal, Show)`, or its own
`fn P_equal(a: *P, b: *P) -> bool` and `fn P_toString(self: *P, arena: *Arena) -> string`.
