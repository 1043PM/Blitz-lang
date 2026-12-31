# Skill: Errors As Values & Automagic Design

**Goal:** Master the Blitz compiler approach to avoiding runtime panics. Understand Error context in structs, validation and returns.<!-- NONE -->
**Applies to:** Functions generating assertions (`require`/`ensure`/`invariant`), FFI creation in `preamble.h`, and unwrapping in tests.<!-- NONE -->

## 1. No Panic Golden Rule — and the one line it draws
**A failure the environment causes is a value; a failure the program causes is a defect.**<!-- INTENT -->

A file that is not there, a peer that closed a socket, a key that is not in the map
or an allocation refused under `OomPolicy.Fail` is an `Error` the caller handles:
a `Result<T>`, consumed with `?`, `??` or `match`.<!-- CLAIM(errors-environment-value) -->
A Result left bare, or bound to a name that nothing reads, is `E_UNUSED_RESULT`; the exception
is a bare call of a `Result<void>` command whose Error, if it has one, reports
only an allocation budget.<!-- CLAIM(errors-unused-result) --> A later value assigned to a name already read is not asked yet (#2263).<!-- CLAIM(errors-written-over) ref=https://github.com/1043PM/Blitz-lang/issues/2263 -->
Drop a Result on purpose with `_ = f()`.<!-- INTENT --> It evaluates the call once.<!-- CLAIM(errors-discard) -->

Return an `Error` for these; don't end the process.<!-- INTENT --> A process-ending call in
the runtime headers states on its line why it is not a stop, or a gate fails.<!-- CLAIM(errors-runtime-exit) -->
A `?` in `main` that meets an `Error` runs the pending defers, prints
`Fatal error propagating to main: <message>` on **stderr** and exits 1
(`__blitz_main_error_exit_owned` in `lib/preamble.h`), so stdout keeps the
program's own output.<!-- CLAIM(errors-main-try) -->
A spawned task that ends with an `Error`, other than a cancellation, is reported on stderr, and the program
goes on.<!-- CLAIM(errors-task-end) -->

An integer operation whose exact result does not fit its type (`i64` MAX + 1,
`x / 0`, a shift count of at least the width) **stops the program at that line**
with `overflow: <expression> at <file>:<line>` on stderr.<!-- CLAIM(errors-overflow-stops) -->
It is not made an `Error`, since every `+` would then be a hidden `?`.<!-- INTENT -->
An arena past its hard cap (`arena.setHardCap`) stops too.<!-- CLAIM(errors-hard-cap) -->
Where an out-of-range result is expected, `checked(e)` turns it into a
`Result<T>` and `wrapping(e)` asks for modular arithmetic.<!-- CLAIM(errors-checked-wrapping) --> The Error of `checked(e)` is `NumberError.OutOfRange`, or `NumberError.DivisionByZero` for a zero divisor.<!-- CLAIM(errors-checked-kind) -->

An element access outside its container (`v[i]` on a `Vec<T>`, `s[i]` on a
`string`) stops the program with
`bounds: v[i] (index 7, length 3) at <file>:<line>`; inside a `test` it fails
that test and the suite goes on.<!-- CLAIM(errors-bounds-stops) -->
The value form, for a position that may be invalid, is `v.at(i)` / `s.at(i)`,
which return a `Result<T>`.<!-- CLAIM(errors-at-value) -->

A false `require` or `ensure` stops the program.<!-- CLAIM(errors-contract-stops) -->
The report names the predicate, the operand values of an integer comparison and
who has to fix it: `precondition: k <= b.n (9 <= 3) — b.take(9) at <file>:<line>`
names the caller's call, and a `postcondition:` names the function.<!-- CLAIM(errors-contract-report) -->
A contract does not change a function's return type: call it as you would
without one.<!-- CLAIM(errors-contract-type) --> Where an out-of-range argument is
*expected*, return an `Error` from an `if` instead of writing a `require`.<!-- INTENT -->
`v.at(i)` and `v.pop()` are written that way.<!-- CLAIM(errors-at-pop-written) -->

A stop, from the program's code, the runtime or a fault handler, flushes stdout,
reports on stderr and exits 1; in a `test` block the harness matches the report
against `stops "<text>"`.<!-- CLAIM(errors-one-stop) --> A fault handler leaves signal context for its thread's stop point,
`__BLZ_STOP_POINT`, where the same stop runs; where none covers the fault, the handler writes the report itself.<!-- CLAIM(errors-stop-point) --> A signal the runtime does not
take for a stop, such as a null dereference or a runaway recursion, ends the program by that signal.<!-- CLAIM(errors-signal) -->

**A stale string read or a destroyed arena names the author's line, not the runtime's.**<!-- CLAIM(errors-site-author) --> A runtime C function that checks a string
takes the site as its last parameter, `where`, and a macro of the same name
passes `__BLZ_HERE`, the author's `file:line`.<!-- CLAIM(errors-site-where) -->
`tools/lint_string_site.py` rejects a check that names a literal site, a site
macro expanded in runtime code, and a string parameter's bytes read unchecked;
a function marked `// string-core: <why>` is exempt from the last.<!-- CLAIM(errors-site-gate) -->
A new runtime function that reads a string takes `where` and its macro, and calls another
such function as `(NAME)(..., where)`.<!-- INTENT -->
A runtime function that reads the bytes of a stale string stops at the author's read.<!-- CLAIM(errors-site-readers) -->

A std/ body and a generated `Equal`, `Hash`, `Show`, `Clone` or `Channel` clone
take their caller's site too, so a stale string there names the author's line,
not std's.<!-- CLAIM(errors-site-std) --> An overflow or a bounds check inside a body of std/ keeps std's line;
a `require` of std/ names the call.<!-- CLAIM(errors-std-line) -->

**An arena operation on a destroyed arena stops the same way**, a second destroy
included, where the program gets as far as running it (the checker's part is
L015).<!-- CLAIM(errors-dead-arena) -->
The same gate rejects a runtime function that uses an `Arena*` before checking
it, unless marked `// arena-core: <why>` or no program can name it and it is called only on
arenas already checked.<!-- CLAIM(errors-dead-arena-gate) -->

In C (`lib/preamble.h`) a Result is a struct:<!-- CLAIM(errors-c-result) -->
```c
typedef struct { bool ok; uint16_t kind; i64 value; string error; } Result_i64;
typedef struct { bool ok; uint16_t kind; bool value; string error; } Result_void;  // value is unused
```
An operation in `lib/` that can fail returns one.<!-- INTENT -->
- Valid: `return Ok_void();` or `return Ok_i64(10);`<!-- NONE -->
- Error: `return __blitz_fail_as(Result_void, FsError_NotFound, "file not found");` — the member's
  number and a literal; for a failed system call, `__blitz_fs_failure(errno, "…")` /
  `__blitz_net_failure(errno, "…")` choose the kind, and `__blitz_fail(Result_void, f)` hands on a
  `__blitz_failure`.<!-- CLAIM(errors-c-fail) -->

`tools/lint_error_kinds.sh` refuses an Error of `lib/` built by hand, and a
failure whose text could point into an arena.<!-- CLAIM(errors-c-fail-gate) -->

## 2. Automagic Void Returns
A function written with no return type, other than `main`, is a `Result<void>`: the emitted C returns
`Result_void` and ends with `return Ok_void();`.<!-- CLAIM(errors-void-emitted) -->
**Do NOT write `fn run() -> Result_void` or `return Ok_void()` in `.blz` code.**<!-- INTENT -->
The compiler refuses both with `E_MANGLED_NAME`.<!-- CLAIM(errors-void-mangled) -->

```blitz
struct User
    id: i64
end

// Good (Automagic)
fn run(user: *User)
    require user.id > 0
    ensure user.id == old(user.id) + 1
    user.id = user.id + 1
end
```

## 3. The `?` Propagator
Where a call returns a `Result<T>` and the failure is the caller's to pass on,
write `?`.<!-- INTENT -->

```blitz
struct Counter
    value: i64
end

enum CounterError
    Full
end

fn increment(c: *Counter) -> Result<void>
    if c.value >= 1000 return Error(CounterError.Full, "counter is full") end
    c.value = c.value + 1
    return Ok()
end

fn main()
    mut c: Counter = Counter { value: 10 }
    increment(&c)?  // `?` in main: an Error stops the program with its message, exit status 1.
end
```
A function whose one failure is a `require` returns no `Error`, so call it
bare: `add_one(&c)`.<!-- CLAIM(errors-require-bare) -->

- In a function that returns a `Result`, `?` hands the Error out with its kind,
  in that function's own `Result` type.<!-- CLAIM(errors-try-kind) -->
- In a function that declares a return type that is no `Result`, `?` is `E_TRY_CTX`.<!-- CLAIM(errors-try-ctx) -->
