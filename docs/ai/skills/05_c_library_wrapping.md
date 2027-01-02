# Skill: Calling C Libraries from Blitz

**Goal:** use an existing C library from Blitz without rewriting it.<!-- NONE --> Blitz compiles to C99, so a
C function is one declaration away, and the call is in the program's own C.<!-- CLAIM(cwrap-one-declaration) -->
**Applies to:** a program or package that calls a C library (libm, SQLite, zlib, libcurl, your
own C), and — separately, §6 — adding a C-backed function to the standard library itself.<!-- NONE -->

The language reference for everything below is IDIOMS.md "Calling a C library — `@extern`";
[`rosetta/057_c_library`](../../../rosetta/057_c_library/main.blz) is the corpus entry.<!-- NONE -->

## 1. Bind the function: `@extern`

A C function is bound to a Blitz declaration with no body, where `@extern` names the header that
declares it, the library that implements it, and — when the Blitz name differs — the C `symbol`:<!-- CLAIM(cwrap-extern-names) -->

```blitz
@extern(header: "<math.h>", link: "m", symbol: "cbrt")
fn cube_root(x: f64) -> f64 performs unsafe
end

@extern(header: "<string.h>", symbol: "memcpy")
@writes(dst) @keeps(none)
fn copy_bytes(dst: *u8, src: *u8, n: u64) performs unsafe
end

fn main() performs unsafe
    println(cube_root(27.0))           // 3
    mut b: u8 = 1
    const src: u8 = 5
    copy_bytes(&b, &src, 1)
    println(b)                         // 5
end
```

- **The declaration is the binding:** every call is checked against this Blitz signature.<!-- CLAIM(cwrap-signature-checked) --> For a
  binding that the program calls, the C compiler checks its numbers against the prototype of the header's function: one that C
  could change is `E_EXTERN_SIGNATURE`, at the declaration's line.<!-- CLAIM(cwrap-number-refused) --> Bound to a
  macro that stands for itself, not for a function, a wrong number still builds.<!-- CLAIM(cwrap-macro-not-asked) --> An `int` answered as an `i64` is
  accepted.<!-- CLAIM(cwrap-wider-answer) --> Write the header's own types.<!-- INTENT --> There is no list to register
  the name in and nothing to edit under `lib/` or in `blitz.sh`.<!-- CLAIM(cwrap-no-registry) -->
- **`header:` is required** (`E_EXTERN_ATTR` without it).<!-- CLAIM(cwrap-header-required) --> `"<zlib.h>"` is the toolchain's; a quoted
  `"wrap.h"` is the program's own, found next to the `.blz` file that declares the function (§3).<!-- CLAIM(cwrap-header-quoted) -->
- **`link: "z"`** is `-lz`, on every build of the program — `blz run`, `blz test`,
  `blz run --release`.<!-- CLAIM(cwrap-link) --> The library is found the way gcc finds any (`LIBRARY_PATH`, the system
  paths); a header-only library needs no `link:`.<!-- CLAIM(cwrap-link-found) -->
- **`performs unsafe` is required** (`E_EXTERN_UNSAFE`): the body is C the compiler cannot check,
  so every caller's effect row says it reaches C.<!-- CLAIM(cwrap-unsafe) --> Add the effects the C function really has —
  `performs unsafe, fs` for a library that opens files, `unsafe, net` for one that talks over a
  socket — so the row stays truthful.<!-- INTENT -->
- **A body is `E_EXTERN_BODY`**, a generic function `E_EXTERN_ATTR`, and a `require`/`ensure` on
  the binding `E_FFI_CONTRACT`.<!-- CLAIM(cwrap-refused-shapes) --> Put the contract on the Blitz function that calls it (§4).<!-- INTENT -->
- **A function with no return type is a `Result<void>` command**, as everywhere in Blitz: the call
  returns `Ok` after the C function returns, under its own name or with a `symbol:`, and what the C
  returns is not read.<!-- CLAIM(cwrap-command) --> C never makes a `Result` (`Result_void` in a header is
  `E_EXTERN_STD_PRIVATE`): a call that can fail returns a number (§4).<!-- CLAIM(cwrap-no-c-result) -->

## 2. What crosses, and what a binding must state

| Blitz | C | |
|---|---|---|
| `i8` … `i64`, `u8` … `u64` | `int8_t` … `uint64_t` | direct<!-- CLAIM(cwrap-cross-ints) --> |
| `f32`, `f64`, `bool` | `float`, `double`, `bool` | direct<!-- CLAIM(cwrap-cross-floats) --> |
| `*T` | `T*` | direct — and the binding states `@writes` and `@keeps` (below)<!-- CLAIM(cwrap-cross-pointer) --> |
| `string` | `string` = `{ data, tlen }` | `s.data` is the bytes, **`BLZ_LEN(s)`** the byte count, **not NUL-terminated**; the binding states `@keeps`<!-- CLAIM(cwrap-cross-string) --> |
| `*Arena` | `Arena*` | direct — and the binding states `@frees` as well<!-- CLAIM(cwrap-cross-arena) --> |
| the program's own `struct` / `enum` / `union` | the same C type | emitted before the program's headers<!-- CLAIM(cwrap-cross-own) --> |
| `Vec<T>`, `Result<T>`, any generic instance, a closure | — | **`E_EXTERN_TYPE`**: pass `v.data` and `v.length`, or a handle<!-- CLAIM(cwrap-cross-refused) --> |

- **Pointers: say which ones C writes through.**<!-- INTENT --> A binding that takes a pointer states the
  pointer parameters its C writes — `@writes(dst)` on the line before the `fn` — or
  `@writes(none)`.<!-- CLAIM(cwrap-writes-required) --> `none` says: after this call nothing the program can read has changed, in what you handed it,
  in anything C was handed before, or in memory C handed out.<!-- INTENT --> C that stores its operand in memory it kept (`*kept = p`) is
  not `none`: it says `@writes(p)`; C that only allocates in an arena it is handed is `none`.<!-- INTENT --> Saying neither is `E_EXTERN_ATTR`.<!-- CLAIM(cwrap-writes-unstated) --> A `const` handed to a
  written pointer is `E_ASSIGN_CONST`.<!-- CLAIM(cwrap-writes-const) -->
- **Say what C keeps, and what it frees.**<!-- INTENT --> A binding that takes anything C could hold on to — a
  pointer, a `string`, a struct that holds one — states the parameters its C still holds after the
  call, `@keeps(item)`, or `@keeps(none)`; one that takes an arena, or a pointer to something that
  holds one, states the parameters whose arenas its C resets or destroys, `@frees(a)`, or
  `@frees(none)`.<!-- CLAIM(cwrap-keeps-frees-required) --> Saying neither is `E_EXTERN_ATTR`.<!-- CLAIM(cwrap-keeps-frees-unstated) --> What is kept must outlive every later call into the
  library; what is freed is stale at the call.<!-- CLAIM(cwrap-kept-freed) --> The marks are believed, not checked against the C: a false `@until` is accepted (#1594),<!-- CLAIM(cwrap-marks-trusted) ref=https://github.com/1043PM/Blitz-lang/issues/1594 --> and so is
  C that destroys an arena or returns what it freed (#1095).<!-- CLAIM(cwrap-c-frees-trusted) ref=https://github.com/1043PM/Blitz-lang/issues/1095 --> `@frees(a)` is read as freeing `a` and every arena
  the library kept on an earlier call (nothing can name those); only `@frees(none)` says the call
  frees none.<!-- CLAIM(cwrap-frees-kept) --> A library that drops what it holds when an arena is reset says when: `@keeps(item) @until(a)`
  — the hold ends at `a`'s reset or destroy.<!-- CLAIM(cwrap-until) --> Declare it only where until then the C only reads `item`, and allocates nothing in an arena it holds so.<!-- INTENT --> A C that
  resets an arena at every call takes it at every call, `@keeps(none) @frees(a)`, and does not keep it.<!-- INTENT -->
  C that hands your bytes to whoever reads them up to the process's end — `putenv`, `setvbuf`, a
  function given to `atexit` — is `@keeps_forever(entry)`, and takes a literal (L015 for memory in any
  arena, or a local).<!-- CLAIM(cwrap-keeps-forever) --> Bind what copies instead: `setenv`, or glue that calls `strdup`, `@keeps(none)`.<!-- INTENT -->
  Glue that copies what it is handed into the
  caller's arena and returns it — the rule below — is `@keeps(none) @frees(none)`.<!-- INTENT -->
- **Say where a pointer comes from when nothing the binding takes can.**<!-- INTENT --> One that gives a pointer
  and takes only numbers, or nothing, states `@from(none)`: the library's own memory, or something
  the library already holds (`E_EXTERN_ATTR` without it).<!-- CLAIM(cwrap-from) --> C that gives the address of a part of a value it kept
  takes that value again.<!-- INTENT --> Declare an address `ptr`, never `i64`.<!-- INTENT --> An integer
  type at the boundary says that the value is a number.<!-- CLAIM(cwrap-integer-is-number) -->
- **A `string`'s length word is `tlen`, not `length`**, and its high bits carry a generation, so C
  that writes `s.length` does not compile and C that reads `s.tlen` can read the wrong number.<!-- CLAIM(cwrap-tlen) --> Use
  `BLZ_LEN(s)`.<!-- INTENT --> A C string the library hands back becomes a Blitz string with `String_from(p)`.<!-- CLAIM(cwrap-string-from) -->
- **`@path` parameters** put a binding under the file's `path(...)` grants like a std/ leaf
  (IDIOMS.md, the `@extern` section).<!-- CLAIM(cwrap-path) -->

## 3. When the types do not line up: a header written for the program

Most C APIs need a little glue — a `char*` the library owns, a NUL-terminated argument, an error
code.<!-- NONE --> Write that glue as `static inline` C in a header **next to the `.blz` file** and bind the
glue.<!-- INTENT --> The header is included after the runtime, so it sees `string`, `Arena`, `arena_alloc`,
`String_from` and `BLZ_LEN`:<!-- CLAIM(cwrap-wrapper) -->

```c
// errtext.h — next to main.blz
#include <string.h>

// strerror's text belongs to libc and may change on the next call:
// copy it into the caller's arena before handing it to Blitz.
static inline string errtext(Arena* a, int32_t code) {
    const char* msg = strerror(code);
    size_t n = strlen(msg);
    char* buf = (char*)arena_alloc(a, (int64_t)n + 1);
    memcpy(buf, msg, n + 1);
    return String_from(buf);
}

// A Blitz string is not NUL-terminated: its byte count is BLZ_LEN(s).
static inline int64_t count_vowels(string s) {
    int64_t n = 0;
    for (int64_t i = 0; i < BLZ_LEN(s); i++) {
        if (s.data[i] != 0 && strchr("aeiou", s.data[i]) != NULL) n++;
    }
    return n;
}
```

The Blitz side binds each function with `@extern(header: "errtext.h")` and no `symbol:` (the
names match): `@writes(none) @keeps(none) @frees(none)` then
`fn errtext(a: *Arena, code: i32) -> string performs unsafe` — allocating in the arena is no write
(nothing the program can read has changed), and the glue holds on to neither the arena nor what it
made there, and frees nothing; and `@keeps(none)` then
`fn count_vowels(s: string) -> i64 performs unsafe`, which reads the bytes and stores nothing.<!-- CLAIM(cwrap-wrapper-shape) --> A program of this shape runs in
[`test/api_test_extern_wrapper_header.sh`](../../../test/api_test_extern_wrapper_header.sh).<!-- CLAIM(cwrap-wrapper-runs) -->

Rules for the glue:<!-- NONE -->
- **Copy library-owned memory into the caller's arena** before returning it — never return a
  pointer the library may free or reuse, and never `malloc` for Blitz (Golden Rule #1).<!-- INTENT -->
- **Use only the runtime's public names**: what `lib/preamble.h` marks `blitz:public`, and the C of
  the functions `std/` declares `pub`.<!-- INTENT --> Any other name `lib/` defines, a function `std/` keeps private
  (`blitz_channel_*`, `blitz_spawn`, `File_rawStat`) or any `__blitz_`, `__BLZ_` or `__clo_` name is
  **`E_EXTERN_STD_PRIVATE`**, at the header's line: send, spawn and open files from Blitz, before or after the C call.<!-- CLAIM(cwrap-std-private) -->
- **Give the glue names of its own.**<!-- INTENT --> An `@extern` binds no name that the emitted program defines, the
  runtime's or the program's (**`E_FFI_REDECL`**), so a library's `Random_float` is called from a C function with
  another name, in a C file that includes no header of `lib/`.<!-- CLAIM(cwrap-redecl) -->
- **Never `exit()` or `abort()`** in the glue; return a status the Blitz side turns into a
  `Result` (§4).<!-- INTENT -->
- **Opaque handles** (`sqlite3*`, `z_stream*`) cross as a `ptr`, or as a
  pointer to a struct the program declares — never as an `i64` the glue casts back, which the
  lifetime rules cannot follow.<!-- INTENT -->

## 4. Errors are values: wrap the binding in a Blitz function

A binding cannot return `Result<T>` (a generic instance — `E_EXTERN_TYPE`).<!-- CLAIM(cwrap-crosses) --> So let the C status code
come back as a number and turn it into a `Result` in a small Blitz function, the place a contract
lives too:<!-- INTENT -->

```blitz
@extern(header: "<stdlib.h>", symbol: "abs")
fn c_abs(n: i32) -> i32 performs unsafe
end

fn magnitude(n: i32) -> Result<i32> performs unsafe
    if n == -2147483648 return Error(NumberError.OutOfRange, "abs(INT_MIN) is not representable") end
    return Ok(c_abs(n))
end

fn main() performs unsafe
    println(magnitude(-7) ?? 0)        // 7
end
```

The callers see an ordinary Blitz function: a `Result` they must consume (`?`, `??` or a
`match`), and an effect row that says `unsafe`.<!-- CLAIM(cwrap-wrapper-callers) -->

## 5. Checklist (a program or package)

- [ ] `@extern(header: …[, link: …][, symbol: …])` on a body-less `fn` declared `performs unsafe`
      (plus the C function's real effects)<!-- INTENT -->
- [ ] `@writes(<params>)` or `@writes(none)` on every binding that takes a pointer; `none` only where
      the C changes nothing it was handed, on this call or an earlier one<!-- INTENT -->
- [ ] `@keeps(<params>)`, `@keeps_forever(<params>)` or `@keeps(none)` on every binding that takes a pointer, a
      `string` or a struct that holds one; `@frees(<params>)` or `@frees(none)` on every binding that takes an
      arena or a pointer to something that holds one — each read off the C<!-- INTENT -->
- [ ] strings in through `s.data` + `BLZ_LEN(s)`, out through `String_from` of arena memory<!-- INTENT -->
- [ ] glue that the types need as `static inline` in a header next to the `.blz` file<!-- INTENT -->
- [ ] a Blitz wrapper returning `Result<T>` where the C function can fail<!-- INTENT -->
- [ ] a `test "…"` block exercising the binding, run with `blz test`<!-- INTENT -->

## 6. Adding a C-backed function to the standard library

This is compiler work, not library use: std/ functions are reached by every program, so their C
lives in the runtime.<!-- NONE --> It is Golden Rule #5, in full in [compiler.md](../../../.claude/rules/compiler.md) — **three places** when the function has a
Blitz-callable name:<!-- INTENT -->

1. **`lib/preamble.h`** — the C implementation, **`__BLZ_FN`**, which is `static inline` (`blz lint-preamble` fails on
   a runtime function that every program compiles, called or not).<!-- CLAIM(cwrap-blz-fn) --> One that takes an
   `Arena*` begins with `__BLZ_ARENA_IN(a, where);`: an arena that an object holds has its page's tag on
   its address in the checked build (`tools/lint_arena_param.py`).<!-- CLAIM(cwrap-arena-in) -->
2. **`std/*.blz`** — an empty-body `fn … end` declaration with its `performs` row: the binding the
   typechecker sees (`E_FFI_REDECL` / `E_FFI_SIGNATURE` keep it the only one).<!-- CLAIM(cwrap-ffi-only) -->
3. **`src/ffi_registry.blz`** — the name in `CodeGen_is_ffi_builtin`'s `match`, so codegen emits no
   body for the declaration (otherwise the empty Blitz body redefines the C one and gcc fails).<!-- CLAIM(cwrap-registry) -->

A C helper that codegen emits but no Blitz source names lives only in `lib/preamble.h`.<!-- INTENT --> To rebuild,
run `blz rebuild` ([08_bootstrap_dance.md](08_bootstrap_dance.md)).<!-- INTENT --> A change that adds a builtin
and uses it in `src/` in the same step needs two rebuilds
([02_testing_bootstrap.md](02_testing_bootstrap.md) §5).<!-- INTENT -->

## 7. Common pitfalls

| Pitfall | Fix |
|---|---|
| `s.length` or `s.tlen` in the C glue | `BLZ_LEN(s)`<!-- INTENT --> |
| passing `s.data` where C expects a NUL-terminated string | copy into a buffer with a `0` after `BLZ_LEN(s)` bytes<!-- INTENT --> |
| returning a library-owned `char*` | copy it into the caller's arena, then `String_from`<!-- INTENT --> |
| `Vec<T>` or `Result<T>` in a binding's signature (`E_EXTERN_TYPE`) | pass `v.data` / `v.length`; return a status and wrap it (§4)<!-- INTENT --> |
| a pointer parameter with no `@writes` (`E_EXTERN_ATTR`) | `@writes(<the params C writes>)` or `@writes(none)`<!-- INTENT --> |
| a pointer or `string` parameter with no `@keeps`, an arena with no `@frees` (`E_EXTERN_ATTR`) | `@keeps(<the params C still holds>)` or `@keeps(none)`; `@frees(<the params whose arenas C resets>)` or `@frees(none)`<!-- INTENT --> |
| C that stores a pointer it was handed in a `static` and reads it on a later call | `@keeps(<param>)` — the caller then keeps that memory alive as long as it calls the library — or copy the bytes in the glue<!-- INTENT --> |
| C that hands a pointer to the C library for good: `putenv`, `setvbuf`, an `atexit` handler's state | `@keeps_forever(<param>)`, and a literal; or bind what copies: `setenv`, glue with `strdup`<!-- INTENT --> |
| `-l<lib>` added to a gcc line by hand | `link: "<lib>"` on the `@extern`<!-- INTENT --> |
| a C function that calls `exit()` on error | check its precondition in the Blitz wrapper before the call<!-- INTENT --> |
