<!-- EVIDENCE(readme-doc-syntax): this page is the syntax reference -->
# Blitz Language — Syntax Reference

> This page has not been checked against the code yet.

> Every syntactic construct of Blitz, in full. The everyday language on one page is [CARD.md](CARD.md); the canonical form of each feature is in [IDIOMS.md](IDIOMS.md).

---

## 0. Reserved words

These 53 words are keywords and **cannot be used as names** — not for a
variable, a parameter, a function, a struct, a union, or an enum:

```
alloc     allocs    allow     and       break     case      cases     checked
compose   const     continue  defer     elif      else      end       ensure
enum      false     fn        for       generic   if        implement import
in        invariant lifetime  loop      machine   match     mut       not
null      old       or        performs  protocol  pub       require   resource
return    spawn     store     struct    terminal  test      trace     true
union     when      while     with      wrapping
```

Several read like ordinary variable names — **`store`, `when`, `cases`,
`lifetime`, `trace`, `allow`, `terminal`, `invariant`, `test`, `in`, `checked`,
`wrapping`** — so this
is a list worth skimming before naming a binding. A vector store, a data store
and a memory store all want to be called `store`, and none of them can be.

Using one as a name is **`E_RESERVED_WORD`**, which names the word and suggests
a rename:

```
E_RESERVED_WORD: `store` is a reserved keyword, so it cannot be used as a name.
Rename it (e.g. `store_`, or something more specific).
Context: expected a name in a declaration [token: store]
```

The check is keyed off the token's *type*, not off a copy of this list, so it
covers every keyword the lexer knows, whether or not this list names it. It fires wherever a name is expected (declarations, parameters, type
names, loop bindings) and in expression position, where a keyword that cannot
begin an expression is reported as reserved rather than as a bare "Expected
expression" pointing at the token that follows it.

### Names C reserves — `E_RESERVED_NAME`

An identifier that contains two underscores — anywhere, as C++ reserves them —
is the **compiler's**: every name
it declares in the emitted C beside your code — `main`'s process arguments, an
`allocs` function's hidden arena, a contract's result, a spawn wrapper's
argument, the `??` temporaries — is spelled there, and C reserves the prefix
for the implementation besides. A file-scope name the compiler builds from one
of yours carries the `__` inside it — a closure instance `apply__clo0`, an
invariant checker `Acc__check_invariants`, a union's tag type `Shape__Tag`, a
machine's state type `Door__State`. Writing one anywhere is
**`E_RESERVED_NAME`**, so no name of yours can meet one of the compiler's, in
any scope it emits:

```blitz,fails
fn main()
    const __total: i64 = 3    // ❌ E_RESERVED_NAME — rename it, e.g. `total`
    println(__total)
end
```

The rest of C's reserved space (C11 7.1.3) is closed the same way, by scope:
a name beginning with `_` and an **uppercase** letter (`_Foo`, the spelling of
`_Bool` and `_Generic`) is reserved everywhere and rejected everywhere, and a
**top-level** declaration — a function, a type, a top-level `const`, a generic —
whose name begins with `_` is rejected because C reserves that at file scope,
where libc and the runtime declare `_exit` and `_blitz_task_trampoline`. A local,
a parameter or a field is block-scoped, so `_tmp` there is yours:

```blitz,fails
fn _exit(n: i64) -> i64    // ❌ E_RESERVED_NAME — a top-level name may not begin with `_`
    const _tmp: i64 = n    // ✅ a local may
    return _tmp
end
```

The converse holds too, and is why the check exists: any other name is yours
in every position, including the ones the compiler once took for itself —
`argc` and `argv` in `main`, `raw` in a `spawn` body, `_c` beside a `??`.

### Names the C environment defines — `T046`

Every emitted program includes `lib/preamble.h`, and with it the libc headers
that pulls in, so a name those headers define is taken before your code is
emitted. A **macro that rewrites its name** — `errno`, `EOF`, `NULL`, `linux`
(GCC's default mode defines it as `1`), `st_mtime` — is replaced by the
preprocessor wherever the name is written, which knows nothing of C's scopes:
`const errno: i64 = 1` reaches C as `i64 (*__errno_location ()) = 1;`. So such a
name is **`T046`** at every site — a local, a parameter, a field, a loop
variable, a top-level declaration. Any **other** name the headers define — a
function (`strtol`, `init_blitz`), a type (`FILE`), a function-like macro
(`isnan`), a variable (`stdin`) — collides only with another file-scope
declaration, so it is `T046` for a function, a type or a top-level `const`, and
yours as a local, a parameter or a field (a parameter named `index` shadows
libc's `index` in one body, which is legal C):

```blitz,fails
const linux: i64 = 1                  // ❌ T046 — a macro rewrites it wherever it is written

fn main()
    const errno: i64 = 1              // ❌ T046 — a local too: the preprocessor knows no scopes
    const index: i64 = 2              // ✅ libc declares `index`, but only at file scope
    println(index)
end
```

The set is derived, never listed: `tools/c_env_names.sh` asks the toolchain
(`gcc -dM -E` for the macros, one probe compile of every identifier the headers
contain for the declarations) and writes `src/c_env.blz`, the union over every
platform it was generated on; `blz lint-preamble` fails when this platform's
headers define a name the file lacks. A `generic fn` template's name never
reaches C bare (`abs` is emitted as `abs_i64`), and `std/` is the runtime's own
Blitz half, so neither is judged.

### An FFI declaration states its C function's signature — `E_FFI_REDECL`, `E_FFI_SIGNATURE`

An **FFI declaration** is an empty-bodied `fn` named after a C function the
runtime implements (`CodeGen_is_ffi_builtin`): codegen emits no body for it, and
every call goes to the C function — so the declaration is the only statement of
that function's signature the typechecker sees. The signature is stated once, where the runtime states
it. In `std/` (Golden Rule #5) the declaration IS the binding; `std/` may repeat
one across modules (`Random.seed` in `std/io.blz` and `std/math.blz`), and two
repeats that state different signatures are **`E_FFI_SIGNATURE`**. Outside
`std/`, a declaration of a name `std/` binds — or the language does
(`Arena_new`) — is a second declaration, **`E_FFI_REDECL`**, matching or not,
imported or not: import the module that binds it. The one binding that lives
outside `std/` is of a runtime **macro** no `std/` module binds (the compiler's
own typed allocators, beside the types they return), and it must state the
macro's signature as the toolchain derives it into `src/c_env.blz` — a
parameter's type is the one the C function it is passed to declares, the result's
the cast the expansion begins with (`Scope*(Arena*)`); anything else, a body
under the name, or a macro whose definition states no signature, is
**`E_FFI_SIGNATURE`**:

```blitz,fails
fn sqrt_f64(x: f64, y: f64) -> f64   // ❌ E_FFI_REDECL — std/math.blz binds sqrt_f64; import it
end
```

The compiler's own assertions (`assert`, `assertEq`, `assertNe`) are as fixed: a
program's `fn` or `generic fn` of that name is `E_FFI_REDECL`, since the compiler lowers
each call where it is written.

A body under such a name is the same mistake outside `std/`: the name is the
runtime's. Codegen skips an FFI *declaration* — the name **and** no body
(`CodeGen_is_ffi_decl`) — so inside `std/` a listed name that carries a Blitz
body is an ordinary function, emitted like any other: that is how a `std/`
function moves from C to Blitz over a C leaf while the compiler one checkpoint
older still lists its name. An empty body under a name the runtime does **not** implement
is no FFI declaration at all — an ordinary function whose body is empty, which
codegen emits (a destructor stand-in with nothing to release is one).

**A program binds a C function of its own with `@extern`** — the declaration is
the binding by what it says, not by a name the runtime lists:
`@extern(header: "<math.h>", link: "m", symbol: "cbrt")` above
`fn cube_root(x: f64) -> f64 performs unsafe` and `end`. Codegen emits no body;
it includes the header after the program's own types, emits a `static inline`
under the Blitz name when `symbol:` differs from it, and states each library
once (`// blitz-link: m`) for the driver, which links it on every build. Its
rules — `header:` required, `performs unsafe` required, which types cross, a
C `void` function bound with no return type, the `@writes`, `@keeps` and
`@frees` statements a binding with a pointer or an arena makes, the
`@until` that ends a hold, and the `@from(none)` of a binding that gives a
pointer and takes none — are IDIOMS.md,
"Calling a C library — `@extern`"; the codes are **`E_EXTERN_ATTR`**,
**`E_EXTERN_BODY`**, **`E_EXTERN_UNSAFE`** and **`E_EXTERN_TYPE`**,
**`E_EXTERN_STD_PRIVATE`** for a header, or a binding's `symbol:`, that names
what the runtime keeps to itself — an FFI function `std/` declares without
`pub`, a name `lib/` defines and does not mark `blitz:public`, or any
`__blitz_`, `__BLZ_` or `__clo_` name —,
**`E_FFI_REDECL`** for a `symbol:` that is any other name the emitted program
defines — the runtime's, or what a declaration of the program is emitted under, a function apart (IDIOMS.md) —,
**`E_KEEPS_PARAM`**, **`E_FREES_PARAM`**, **`E_UNTIL_PARAM`** and
**`E_FROM_PARAM`** for a `@keeps` / `@frees` / `@until` / `@from` that cannot
be true or has nothing to say — and **`E_READONLY_FIELD`** for a `@writes` pointer or a return
that reaches a struct `std/` declares (§ 34).

`ambient` is deliberately **not** in the list: it is a *contextual* keyword,
meaningful only in value position, so `ambient` remains usable as a name
(§12.5). `machine` is a soft keyword — reserved at top level, an ordinary
identifier in expression position.

### Syntax errors — `E_SYNTAX` names the construct and its form

When the parser meets a token the construct it is reading cannot continue
with, the report is **`E_SYNTAX`**: what it expected, which construct it was in,
what it found, and that construct's canonical form — the thing to write:

```
E_SYNTAX: expected `)` in a call's arguments, found the end of the line — the form is `f(a, b)`
E_SYNTAX: expected `in` in a `for` loop, found `0` — the form is `for i in 0 .. n` … `end`
E_SYNTAX: expected `:` in a struct literal, found `=` — the form is `Point { x: 1, y: 2 }`, …
```

A missing `end` keeps its own code, **`E_MISSING_END`**, with the form of the
block left open. Every form comes from one table (`src/construct.blz`), and
every one of them compiles (`test/test_construct_forms.blz`, held to the table
by `tools/lint_construct_forms.sh`).

**Which line continues the one above.** A line that begins with `.` (a field
or a method of the value above, as a chain is written one link per line) or
with a binary operator (`+`, `-`, `*`, `==`, `and`, `|>`, `??`, …) continues
the expression the line above ended. `-` is binary there too — no statement
begins with `-` — so a line `-n` after `mut n: i64 = g()` is `g() - n`. So is
`*`, unless the line is an assignment through a pointer — one unary
expression from the `*`, in any prefix or postfix form the expression grammar
has (`*get(p)? = v`, `*&c = v`, `**pp = v`), then `=` on the same line: a
product is never assigned to, so `*p = y` on a line of its own is that
assignment wherever it stands, while `* 3` and `* 2 == 10 x = 1 end` (a
one-line `if` whose condition continues there) continue the line above. A line that begins with `(` or
`[` does not: a call's `(` and an index's `[` are on the line their expression
ends on, and such a line is a statement of its own — `(v).push(k)` and
`(p).x = 9` are. Right after a statement that ended in a value, a `(` line that
cannot be one (an argument list, or a group with nothing after it) and any `[`
line are **`E_LINE_START`**, naming the joined line: `println` then `(5)` is
"join the lines: `println(…)`". Arguments, indices and groupings that span
lines are unaffected — the break inside a bracket is not the statement's.
A `return`'s value begins on the `return`'s line: `return` at the end of its
line is a bare `return` whatever follows — `elif`, `else`, `end`, a `case` arm
or the next statement, which it does not return — and a value written on the
next line is a statement of its own (**`E_EXPR_STMT`**).

**A keyword is not a function.** A keyword that begins a construct, written in
a call's shape — `alloc(arena, Node { … })`, `alloc()`, `require(n > 0, "msg")`,
`arena.alloc<Node>()` — is **`E_KEYWORD_CALL`**: the report names the construct
the keyword begins and its forms, read from the same table, rather than the
parenthesized expression or comparison the parser was left reading. A keyword
whose form IS a call (`checked(a * b)`, `old(n)`, `spawn(arena) worker(h)`) is
read by its own construct, and a keyword member called without type arguments
(`Node.alloc(arena)`, `router.match(path)`) is an ordinary method call.

```blitz,fails
struct Node
    v: i64
end

fn make(arena: *Arena) -> *Node
    const a = alloc(arena, Node { v: 1 })    // ❌ E_KEYWORD_CALL — write `Node.alloc(arena)`, or `alloc Node { v: 1 }` in an `allocs` function
    const b: *Node = arena.alloc<Node>()      // ❌ E_KEYWORD_CALL — write `Node.alloc(arena)`
    return a
end
```

**One mistake, one error.** After a syntax error the parser reports nothing
more until it reaches the next line-level member of a block — a statement, a
declaration, a match arm, a machine or compose line — and the rest of the
error's line is discarded. A block header that fails (`for`, `while const`,
`if const`, `with arena`) takes its body and its `end` with it, a match arm
whose pattern fails keeps its body and the arms below it, and a header or a
declaration whose expression has not begun by the end of its line (`if` alone,
`const total =` alone) is reported as missing rather than completed from the
next line. A token missing at the end of a line is reported on that line.
Whatever a header is missing at the end of its line — `for part in parts` (no
`..`, **`E_FOR_RANGE`**), `while` alone, `case 1` with no `=>`, `with` alone,
`struct` alone — is reported on the header's line, and the header takes its
body with it.

**A statement is a line.** Nothing follows a statement on its line but a closer
of the block it is in (`if c return 1 end`, `if a x = 1 else x = 2 end`): two
operands side by side — `region scratch`, `x y`, `a = 1 b = 2` — are
**`E_SYNTAX`** at the second, not two statements. And a statement line followed
by an indented body and an `end` at its own column was written as a block
header: it is reported where it stands — its foreign-prior row
(**`E_ARENA_BLOCK`** for `region r`, `using r = …`, `arena r`; `E_SWITCH`, …)
or **`E_BLOCK_HEADER`** — and takes that body and `end` with it, rather than
letting the `end` close the block around it:

```blitz,fails
fn main()
    for i in 0 .. 3
        region scratch      // ❌ E_ARENA_BLOCK — a scratch arena is `mut scratch = Arena.new(64 * 1024)` + `defer scratch.destroy()`, or `with arena(64 * 1024) as scratch`
            println(i)
        end
    end
end
```

When a function is still closed early, **`E_TOPLEVEL_STATEMENT`** reads the
layout of the `end` that closed it: at the function's own column, the statement
simply follows the function; indented inside it, that `end` was written for an
inner block — one too many, or closing a block whose header Blitz does not read
as one.

---

## 1. Types

| Type | Description |
|------|-------------|
| `i64` | 64-bit signed integer |
| `f64` | 64-bit floating point |
| `bool` | Boolean (`true` / `false`) |
| `u8` | Unsigned byte |
| `string` | Immutable `{data: *u8, length: i64}` struct |
| `*T` | Raw pointer to T — meets a pointer slot only when that slot points at T too, or is `ptr`: the pointee is a type, nothing converts through a star, and there is no pointer cast. `*i64` where `*u8` is declared is `E_ARG_TYPE` at an argument (every call spelling), T047 / T048 / T053 / T054 at a binding, return, field and assignment |
| `**T` | Pointer to pointer to T |
| `ptr` | Untyped pointer (C `void*`) — for FFI declarations whose parameter takes a pointer to anything; every pointer converts to it, and it converts to no other type. It names no element, so it is handed on, held and compared (`==`, `!=`, `null`), and nothing else: `p + 1`, `p[0]` and `*p` are refused (`T044`, `E_INDEX_TYPE`), and a parameter whose bytes are read or counted is declared `*u8`. A `*void` is not one: it is a `*T` like any other, so only `null` and a `*void` fill it |
| `Result<T>` | Result type holding `ok: bool`, `value: T`, `error: string` |

### Every type name resolves — `E_UNKNOWN_TYPE`

A type is written in more places than a value is read: a parameter, a return, a
local, a struct field, a union payload, a generic argument (`Vec<T>`), a call's
explicit type argument (`twice<T>(x)`), a struct or `alloc` literal's name, a
match struct pattern, and a closure's signature. Every one of them must name a
type something DECLARES — a Blitz scalar (`i8`…`u64`, `f32`, `f64`, `bool`,
`char`, `string`), a `struct`/`union`/`enum`/`machine`/`resource`, a
`generic struct` (the preamble's `Result` is one), or a type parameter of the
enclosing template. Anything else is **`E_UNKNOWN_TYPE`**, reported on the line
it is written, never in GCC. A spelling from
another language gets the Blitz name in the fix — `int` → `i64`, `float` →
`f64`, `String` → `string`, `Array`/`List` → `Vec`, `Map`/`Dict` → `HashMap`:

```blitz,fails
fn scale(n: int) -> i64          // ❌ E_UNKNOWN_TYPE — did you mean 'i64'?
    return n * 2
end
```

The same walk answers four neighbouring questions, each with its own code:

- **`E_MANGLED_NAME`** — a C instantiation name written in source:
  `HashMap_string_i64`, `Result_i64`, `Vec_i64_push(&v, x)`, `Ok_i64(x)`. The
  mangled names exist only in the emitted C, and nothing validates the type
  arguments spliced into a hand-written one (`Vec_Zed_push` reached GCC as an
  implicit declaration). Write the template: `HashMap<string, i64>`,
  `Result<i64>`, `v.push(x)`, `Ok(x)`.
- **`E_TARG_COUNT`** / **`T043`** — a generic type's argument count is read off
  its declaration, at every position: `Vec<i64, string>` is `E_TARG_COUNT`,
  and a generic written with none (`xs: Vec`, `mut p: Pair`) is `T043`. A
  generic struct LITERAL must carry its arguments (`Pair<i64> { ... }`): unlike
  a constructor call (`Vec.new(a, 4)`), a literal has no annotation to read them
  from.
- **`E_FN_TYPE_POS`** — `fn(...) -> R` is a closure PARAMETER's type only; as a
  field, local, return or generic argument it names no C type (see §3).
- **`E_VALUE_CYCLE`** — a type that holds itself BY VALUE, directly or through
  other types and generic instances (`struct Chain  b: Box<Chain>`, or two
  structs holding each other), has no finite size. It is named from its first
  declaration on the cycle (`Chain → Box<Chain> → Chain`); hold one link through
  a pointer, or in a container such as `Vec<Chain>`, which holds its elements
  behind one. Declaration order never matters otherwise: every type is laid out
  after what it holds by value, user types and generic instances alike. It is asked
  of the declarations, a generic one with its own parameters (`Tree<T> → Tree<T>`),
  so a type that nothing uses is refused too.
- **`E_DUP_TYPE`** — one type name, two declarations (a second `struct Vec`
  beside the stdlib's). A declaration named after a runtime type — `Result`,
  `Ok`, `Error`, `Arena`, `string` — is `T046`, at the declaration.

### A type's name — uppercase, and never a value's — `E_TYPE_NAME`, `E_TYPE_VALUE_NAME`

Blitz emits a type's name bare, as its C typedef, and C has **one** namespace
for typedef names and values. Two rules keep a type's name out of every value's
way.

**A type's name begins with an uppercase letter** — a struct, resource, enum,
machine, union, generic struct, and a generic's type parameter (`Point`,
`HttpRequest`, `T`). Anything else is **`E_TYPE_NAME`**, which offers the
capitalized name:

```blitz,fails
struct point          // ❌ E_TYPE_NAME — a type's name begins uppercase: `Point`
    x: i64
end
```

It is not a style preference. `Type.Member` — how a type's constructor,
variants, states, enum members and static functions are all named — is read as
a member only on an uppercase name that no value binds, so a lowercase type's
members could not be named at all: `a.alloc(ar)` on a struct `a` was a method
call on a *value* `a`. And the names the compiler declares beside a type — its
derived helpers' `src`, `dst`, `self`, `arena` — and the standard library's own
parameters (`v`, `a`, `s`) are lowercase: a struct `src` with `@derive(Clone)`
emitted `src src_clone(src* src, …) { src dst; …`, which GCC rejected, and an
enum `v` made `std/vec.blz` stop checking. An uppercase initial keeps every such
name out of a type's way, whatever the compiler or `std/` names next.

**No value shares a type's name** — not a top-level `const`, a parameter, a
local, a loop variable, a match binding or a `with arena` binding, anywhere in
the program; and inside a generic, not one of its own type parameters. That is
**`E_TYPE_VALUE_NAME`**:

```blitz,fails
struct Point
    x: i64
end

const Point: i64 = 0          // ❌ E_TYPE_VALUE_NAME — the struct's name, as a const

fn main()
    const Point: i64 = 3      // ❌ E_TYPE_VALUE_NAME — and as a local
    println(Point)
end
```

The case of the value is not what breaks it — `fn mk(Point: i64) -> Point` hid
the typedef for the whole function body — so the rule is the name, not the
spelling: one name names one thing. A generic's parameter named like its type
parameter (`generic fn ident<T>(T: T)`) is the same mistake, and worse: each
instantiation substitutes the type argument for `T` in the body, value included.
The diagnostic is reported at the value, since that is the name its author can
change without touching every use of the type — unless the value is the
standard library's, in which case it is reported once, at the type.

### Numeric conversion — a conversion that can change the value is written down

**An implicit conversion is allowed only when it preserves every value.** An
integer into a float slot, a narrower integer into a wider one of the same
signedness, and an unsigned integer into a STRICTLY wider signed one (`u32` into
`i64`) happen implicitly. Everything else can change the value, and is a compile
error that names the two ways to say what you mean
(R63 D4):

```blitz,fails
fn narrow(n: i64, w: u64)
    const b: u8 = n        // ❌ E_INT_CONVERT — i64 into u8 narrows (300 bound 44)
    const s: i64 = w       // ❌ E_INT_CONVERT — u64 into i64 reinterprets the top half
end
```

```blitz
fn narrow_said(n: i64, w: u64) -> Result<u8>
    const low: u8 = wrapping(n)          // keep the low 8 bits: 300 -> 44
    const bits: i64 = wrapping(w)        // same-width reinterpretation
    const exact: u8 = checked(n)?        // an Error when n does not fit
    const or_max: u8 = checked(n) ?? 255
    return checked(n)                    // a Result<u8>: the slot is the target
end
```

The rule holds at **every** slot a value meets a declared type — an annotated
declaration, an assignment, an argument (every call spelling, generic ones
included), a `return`, a struct-literal field and a field default, an `Ok(...)`
payload, a `test ... cases [...]` row, and the slots the grammar types (a `for`
bound, an index, a range-pattern endpoint). It is read off one place: every such
slot records the type flowing in and the type it flows into on the value node,
and one walk judges the pair.

**A compile-time constant is judged by its value**, not its type: `const b: u8 =
255` and `const b: u8 = BYTE_MAX` (a `const BYTE_MAX: i64 = 255`) are legal
because 255 fits, and `const b: u8 = 300` is **`E_CONST_RANGE`**. A constant
expression that overflows is `E_CONST_RANGE` wherever it is — a local
`const x: i64 = 9223372036854775807 + 1` included. An expression of literals has one exact value, in a body as at the
top level, and only that value has to fit where it goes (the rule Go uses for constants): `(1 << 63) - 1` is an `i64`.
Its type is that of the place: the slot, or the other operand, so `x < 18446744073709551615 - 1` is a comparison of two
`u64` on a `u64`, and `x + (1 << 3)` an addition of two `u8` on a `u8`. Where no place gives one, it is an `i64`, or a
`u64` where only that holds it. A value is worked out in up to 512 bits. An operation on a const
that has a type is performed in it: after `const N: u8 = 200`, `N * 2` is
`E_CONST_RANGE`, into an `i64` too. Two that have types are computed in the wider
one, the unsigned one where they are as wide, and one that it doesn't hold, as -5
in a `u64`, is **`E_MIXED_SIGN`**.

**Mixed signedness.** An arithmetic, bitwise or comparison operator whose
integer operands meet in a type that cannot hold both is **`E_MIXED_SIGN`**: a
`u64` and an `i64` meet in `u64`, where `-5 < 3` compared **false** and `-5 + 3`
was 18446744073709551614. Operands meet exactly when the unsigned one is
strictly narrower (a `u8` against an `i64` is fine). An untyped literal adapts to
the typed side and must fit it, so `u == -1` on a `u64` is `E_CONST_RANGE`. Bring
one operand to the other's type in a binding first — `const k: i64 =
checked(u)?`.

**A widened operation.** `const p: u64 = a * b` on two `u32` runs a `u32`
multiplication and widens only its result, after it overflowed — the
`width * height * 4` shape. That is **`E_WIDENED_OP`** for `+ - * <<` and unary
`-` (the operators whose result can outgrow their type). Widen an operand
(`const wa: u64 = a` then `wa * b`), or say what the `u32` multiplication does:
`checked(a * b)` / `wrapping(a * b)`.

A **float into an integer slot** is the same stance, one type-family over — it
would discard the fraction, so it is rejected:

```blitz,fails
fn main()
    const x: i64 = 1.5     // ❌ T047 — bound 1, silently, before this was checked
    const y: u8 = 300.9    // ❌ T047 — bound 44
end

struct P
    n: i64
end

fn build() -> P
    return P { n: 2.7 }    // ❌ T053 — a field declaration is an annotation too
end
```

The same rejection applies wherever a value meets a declared type — one
predicate answers for all of them, so they cannot disagree:

| Position | Code |
|---|---|
| annotated declaration | `T047` |
| function argument | `E_ARG_TYPE` |
| `return` expression | `T048` |
| struct-literal field | `T053` |
| assignment target | `T054` |
| a slot the LANGUAGE types | `T055` |

The last row is the one nobody declares. A `for` range bound, an index, a
range-pattern endpoint and a `...` spread source all have a type fixed by the
grammar rather than by an author, so nothing was asking about them — and the
consequences split exactly the way an unchecked position always does here:

```blitz,fails
fn bucket(n: i64) -> string
    match n
        case 2.5 ..= 3.5 => return "mid"   // ❌ T055 — a range endpoint is i64
        case _ => return "other"
    end
end

struct P
    a: i64
end

fn main()
    mut v: Vec<i64> = Vec.new(ambient, 2)
    v.push(1)
    println(v[2.7])                   // ❌ T055 — an index is an integer
    const p: P = P { ...2.7 }              // ❌ T055 — a spread source is a P
end
```

```blitz,fails
fn main()
    for i in 0 .. 2.7                      // ❌ T055 — compiled, ran, printed 0 1 2
        println(i)
    end
end
```

A match SCRUTINEE is the same shape one level up: which pattern KIND an arm
uses fixes what the scrutinee is allowed to be, and nothing was comparing the
two — a union-variant pattern, a struct pattern, and an `Ok`/`Error` arm each
commit codegen to an unconditional `.tag`/`.payload`/struct-field access on the
plain scrutinee, so a mismatched scrutinee reached GCC (or, for two unrelated
unions' variants, silently compiled to a tag-ordinal comparison and returned
whichever ordinals happened to collide):

```blitz,fails
union Shape
    Circle(i64)
    Square(i64)
end

fn area(n: i64) -> i64
    match n
        case Shape.Circle(r) => return r   // ❌ T055 — n is i64, not Shape
        case Shape.Square(s) => return s
        case _ => return 0
    end
end

fn main()
    println(area(5))
end
```

`??` is the neighbouring case where the slot constrains a KIND rather than a
type: its left side must be able to be *missing*. A `Result<T>` can (it failed),
a pointer can (it is null), and an optional chain can (it short-circuited) —
`u.address?.zip ?? "unknown"` is canonical even though its type is `string`.
Anything else is **`E_COALESCE_LHS`**, and `Result<void>` — a failure channel
with no payload to substitute — stays `E_COALESCE_VOID`:

```blitz,fails
fn main()
    println(2.7 ?? 1)      // ❌ E_COALESCE_LHS — an f64 is always present
end
```

**The table holds through a GENERIC container too**, in both directions — an
element is an ordinary typed slot, and `Vec<i64>`'s is `i64`:

```blitz,fails
fn main()
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(0)
    v[0] = 1.5              // ❌ T054 — an i64 element

    mut w: Vec<f64> = Vec.new(ambient, 4)
    w.push(1.5)
    const n: i64 = w[0]     // ❌ T047 — reading an f64 element back
end
```

The element's type is the instantiation's: a binding annotated `Vec<i64>`
carries the base name `Vec` with its arguments beside it, and a field read
substitutes those arguments into the template's `*T`, the same substitution a
method call on the same binding makes. So the five checks see `i64`, never a
type parameter.

Widening is untouched here as everywhere: `w[0] = 5` is an integer into an
`f64` element and stays implicit.

Say the float truncation explicitly instead. It is fallible because the bare C
cast is **undefined** — not merely lossy — when the integral part does not fit,
and NaN has no integral part at all:

```blitz
import "std/math.blz"

fn to_count(x: f64) -> Result<i64>
    const n: i64 = x.toInt()?          // truncates toward zero: -1.9 -> -1
    return Ok(n)
end
```

Truncation is toward zero, so compose with a rounding when that is not what you
want — `x.floor().toInt()`. The widening directions stay implicit:

```blitz
fn widen(n: i32, b: u8) -> f64
    const w: i64 = n       // ✅ narrower int into wider int
    const x: i64 = b       // ✅ unsigned into a strictly wider signed int
    const f: f64 = w + x   // ✅ int into float
    return f
end
```

### Number literals

Integers are written in decimal or with a radix prefix. A `_` separator may sit
**between digits** in any form (including the fraction of a float); it is
presentation only and carries no meaning.

| Form | Prefix | Digits | Example |
|------|--------|--------|---------|
| Decimal | — | `0`-`9` | `255`, `1_000_000` |
| Hexadecimal | `0x` / `0X` | `0`-`9` `a`-`f` `A`-`F` | `0xFF`, `0xFF_FF` |
| Binary | `0b` / `0B` | `0` `1` | `0b1010`, `0b1010_1010` |
| Octal | `0o` / `0O` | `0`-`7` | `0o17`, `0o755` |
| Float | — | decimal + `.` | `3.14159`, `1_234.567_8` |

```blitz
const MASK: i64 = 0xFF_FF          // 65535
const FLAGS: i64 = 0b1010_1010     // 170
const PERMS: i64 = 0o755           // 493
const BUDGET: i64 = 1_000_000
mut all_ones: u64 = 0xFFFFFFFFFFFFFFFF   // the full unsigned 64-bit range
```

A radix literal is **normalized to its decimal value by the lexer**, so it is
accepted anywhere a decimal literal is — including the literal-only contexts:
field defaults (`bits: i64 = 0xFF`), match literal and range patterns
(`case 0xFF =>`, `case 0x10 ..= 0x20 =>`), contract predicates
(`require n <= 0xFF`), and top-level `const` folding. It round-trips with the
f-string radix specs: `f"{0xFF:#x}"` is `"0xff"`.

Octal is spelled `0o17`, **not** C's bare-leading-zero `017`. A decimal literal
does not begin with a zero, except `0` itself: `017`, `0_17` and `017.5` are
**`E_NUMBER_LITERAL`**, whose message names `17` and `0o17`.

Not valid — each is a lex diagnostic naming the fix, never a silently truncated
value:

```blitz,fails
0x            // malformed hex literal — expected at least one digit after '0x'
0xZZ          // invalid digit in hex literal
0b1012        // invalid digit in binary literal
0o18          // invalid digit in octal literal
010           // a decimal literal does not begin with a zero — `10`, or `0o10`
1__000        // '_' must sit between two digits
1000_         // same — no trailing separator
0x_FF         // same — no separator before the first digit
1e            // an exponent needs at least one digit
1e+           // same
1abc          // unexpected character after a number literal
0x1FFFFFFFFFFFFFFFF   // integer literal is too large (max 18446744073709551615)
```

**Exponents.** A decimal literal may carry an exponent, `[eE] [+-]? digit+`,
with or without a fraction:

```blitz
const BILLION  = 1e9        // 1000000000.0
const MILLI    = 2.5e-3     // 0.0025
const CAP      = 1E+6
const SUBNORM  = 5e-324     // the smallest positive f64
const SPACED   = 1_000e1_0  // '_' works in every digit run, exponent included
```

**A literal with an exponent is an `f64`**, whether or not it also has a `.` —
the C/Python/Rust/Go reading. So `1e9` is `1000000000.0`, not an integer; write
`1_000_000_000` when you want an `i64`. The exponent is only entered when a
digit (or a sign then a digit) follows the `e`, so `1else` still lexes as `1`
followed by the keyword.

**A float literal takes the float type it meets.** On its own it is an `f64`;
meeting an `f32` operand, or flowing into an `f32` slot (an annotated binding, an
assignment, an argument, a `return`, a field), it is an `f32`, and the
operation runs in `f32`. So `m * 3.0 + 0.1` with `m: f32` is two f32
operations, exactly `m * k + c` with `k: f32 = 3.0` and `c: f32 = 0.1`, and
`x == 0.1` compares against the f32 nearest 0.1. A top-level `const` follows
the same rule: `const A: f32 = 0.1 * 3.0` is an f32 product, and an f32 const
read inside another const is its f32 value. The decimal is rounded to the
literal's type once, from its digits.

**Every float operation is rounded on its own, in every build.** `a * b + c`
is a product rounded at its type and then a sum rounded at its type, under
`blz run` (-O0) and `--release` (-O3) and on a machine with or without an FMA
instruction: the C compiler is not allowed to fuse the two
(`-ffp-contract=off`, tools/cflags.sh). A fused multiply-add, rounded once, is
asked for by name: `a.fma(b, c)` (std/math.blz, STDLIB "libm wrappers").

There is no type suffix (`10u`, `3.0f`) and no character-escape numeric form. A
trailing letter, digit, or `_` after a literal is always an error rather than
the start of a new identifier token — that split is what once made `0xFF`
evaluate to `0`.

Radix literals are integers and take no exponent: `0xE1` is 225, not a float.
(The lexer normalises every radix literal to decimal text before emitting the
token, which is what keeps a bare `E` in a hex literal from being read as an
exponent downstream.)

**A global `const` is emitted as its declared type**, and its value is
range-checked against *that* type — so a full-width mask or a hash basis holds
its exact value:

```blitz
const FNV_OFFSET_BASIS: u64 = 0xcbf29ce484222325   // > i64 max, exact
const MASK: u64 = 0xFFFFFFFFFFFFFFFF
const BYTE: u8  = 255                              // emitted as u8
```

Each of these is rejected instead:

```blitz,fails
const NARROW: i64 = 0xFFFFFFFFFFFFFFFF   // E_CONST_RANGE — widen to `: u64`
const SMALL: u8   = 300                  // E_CONST_RANGE — max magnitude 255
const NEG: u32    = 0 - 5                // unsigned holds no negative values
```

An unannotated `const` is an `i64`, or a `u64` where only that holds its value:
`const X = 0xFFFFFFFFFFFFFFFF` is a `u64`, as it is in a body.

The **arithmetic** of literals is exact, whatever a step on the way gives, and the
value is judged once, in the declared type:

```blitz
const HIGH_BIT: u64  = 1 << 63                       // 9223372036854775808
const TOP_BYTE: u64  = 0xFF << 56
const LOW: u64       = 0xFFFFFFFFFFFFFFFF & 0xFF     // 255
const LOGICAL: u64   = 0xFFFFFFFFFFFFFFFF >> 32      // logical shift
const ARITH: i64     = (0 - 16) >> 2                 // -4, rounds down
const TOP: i64       = (1 << 63) - 1                 // 9223372036854775807
```

A value that the type does not hold is a diagnostic, not a wrapped value:

```blitz,fails
const XOVER: i64 = 9223372036854775807 + 1   // E_CONST_RANGE
const BNEG: u32  = 0 - 5                     // unsigned holds no negatives
const SWIDE: u64 = 1 << 64                   // E_CONST_RANGE: 2^64 is not a u64
const SSIGN: i64 = 1 << 63                   // E_CONST_RANGE: 2^63 is not an i64
const QMIN: i64  = (0 - 9223372036854775807 - 1) / (0 - 1)   // E_CONST_RANGE
```

`/` and `%` round towards 0, `>>` rounds down, and `& | ^` are those of the two's
complement, as they are at every width. So no answer depends on a sign that a
literal does not have: `-1 < 18446744073709551615` is true. An operation with a
typed const in it is performed in that type, where a count has to be under its
width.

### Runtime integer arithmetic — the default, and the two forms that change it

**The default is exact-or-stop.** Every integer operation written outside a form
produces its exact mathematical result or stops the program at that line
(R63 D1/D2) —
at the operation's own width, for every integer type, identically under
`blz run` and `blz run --release`:

| Operation | Stops when |
|---|---|
| `a + b`, `a - b`, `a * b` | the exact result does not fit the operands' type (`I64_MAX + 1`; a `u8` sum past 255; `0 - 1` on a `u64`) |
| `-a` | `a` is the signed MIN, or a non-zero unsigned value |
| `a / b`, `a % b` | `b` is 0; `a / b` also when it is `MIN / -1` (`MIN % -1` is 0, its exact value) |
| `a << n` | `n` is negative or at least the width, or a set bit (the sign bit included) is shifted out |
| `a >> n` | `n` is negative (a count of at least the width is exact: 0, or -1 for a negative `a`) |

The stop prints `overflow: <expression> at <file>:<line>` on stderr — the
expression as written, rendered by the same printer `blz doc` uses — and exits
non-zero. It is not an `Error`: a failure the program causes is a defect, and
turning it into a value in every `Result`-returning function would make each `+`
an invisible `?`. Inside a `test` block it FAILS that test with the site, and the
suite continues (each test runs in its own process). A literal-only expression
(`5 * 1000000000`) is folded at compile time, checked there (`E_CONST_RANGE`) and
emitted as the one literal it is — it never runs as C `int` arithmetic, and it
generates no runtime check. Every compilation of emitted C still passes `-fwrapv`
(`tools/cflags.sh`), which is a floor under C the lowering itself emits, not
the meaning of any Blitz operator.

**A contract predicate is evaluated exactly** (D5). Inside a `require`, `ensure`
or `invariant`, an integer comparison over arithmetic is computed in 128 bits,
so the predicate never fails on its own arithmetic: `ensure result + result >= a`
holds at `result = I64_MAX`, and `ensure result < old(x) + 1` compares against
2^63, not against a wrapped `I64_MIN`. A predicate that is false of the
mathematical integers is still a violation at the boundary. Arithmetic whose
value flows anywhere but a comparison (a call argument inside the predicate)
has to be a value of its own type, so it is exact-or-stop as everywhere else;
and a comparison whose arithmetic exceeds even 128 bits (a product of three
64-bit values) stops with its site rather than decide the contract on a wrong
value.

**An expression's type is its exact width everywhere it is read.** A `u64`
product interpolates unsigned (`f"{a * b}"` past 2^63), and a numeric method
names `<method>_<type>` at every width — `(a * b).abs()` on two `i32` is
`abs_i32`, and `x.max(y)` on two `u8` is `max_u8`. A width nothing declares a
method for (`x.sqrt()` on an `f32`) is `E_UFCS_RECV`.

A receiver's kind is its base type at every pointer depth, as the dot sees
through a pointer for a field: `p.show()` on `p: *i64` names `show_i64`, on
`*string` `String_show`, on a `bool` or `*bool` `bool_show`. The receiver is
passed as the parameter declares it, with no auto-deref (a `*i64` argument for
a by-value `i64` parameter is `E_ARG_TYPE`), and a method nothing declares is
`E_UFCS_RECV`, as for the value.

The two forms below are how code that means something else says so.

### Integer overflow — `checked(e)` and `wrapping(e)`

```blitz
fn area(w: i64, h: i64) -> Result<i64>
    return checked(w * h * 4)        // NumberError.OutOfRange, "overflow: w * h at f.blz:4", never a wrong value
end

fn to_byte(n: i64) -> Result<u8>
    return checked(n)                // a conversion; the target comes from the slot
end

fn step(h: u64, c: u64) -> u64
    return wrapping(h * 31 + c)      // modular at u64
end

fn low_byte(n: i64) -> u8
    return wrapping(n)               // truncation
end

fn main()
    match area(9223372036854775807, 2)
        case Ok(v)      => println(v)
        case Error(msg) => println(msg)
    end
    println(to_byte(300) ?? 0)       // 0
    println(low_byte(300))           // 44
end
```

**What a form governs** — exactly the operations *written inside its
parentheses*:

| Operation | `checked(e)` — fails (→ `Error`) when | `wrapping(e)` — yields |
|---|---|---|
| `+ - *` | the exact result does not fit the operation's type | the exact result mod 2^width |
| unary `-` | the negation does not fit (`-MIN`, `-x` on an unsigned `x > 0`) | `0 - x` mod 2^width |
| `/` | the divisor is 0, or `MIN / -1` | `MIN / -1` is `MIN`; a zero divisor stops the program |
| `%` | the divisor is 0 (`MIN % -1` is `0`, its exact value) | `MIN % -1` is `0`; a zero divisor stops the program |
| `<<` | the count is negative or ≥ the width, or a set bit is shifted out (the sign bit included) | `0` for a count ≥ the width; a negative count stops the program |
| `>>` | the count is negative (any count ≥ the width is the exact floor: `0` or `-1`) | the same exact floor; a negative count stops the program |
| an implicit integer conversion that can change the value | the value does not fit the target | truncation / same-width reinterpretation |

An operation has **the type of its operands**, and is checked or reduced at
that width — `a + b` on two `u8` is a `u8` addition, checked in 8 bits, never in
C's promoted `int`. An untyped literal adapts to the typed side (`x + 1` on a
`u8` is a `u8` addition), and so does an expression of literals (`x + (1 << 3)`).

**Why a shift by the width is `0` under `wrapping`, not a masked count.**
`wrapping` is defined in one sentence — *the exact result, reduced modulo
2^width* — and `x << 64` is `x · 2^64`, which is `0` modulo 2^64. Masking the
count (Rust's `wrapping_shl`, x86's `shl`) would make `wrapping(x << 64)` equal
`x`, a second meaning that exists only because of what the hardware happens to
do. A negative count has no modular reading at all, so it stops the program, the
same as a zero divisor.

**Types.** `checked(e)` is `Result<T>`, `T` being `e`'s type. When its value
flows into a slot of type `Result<U>` — or into a `U` slot through `?` or `??` —
the form converts to `U` and checks that conversion too:

```blitz
fn narrow(n: i64) -> Result<u8>
    const b: Result<u8> = checked(n)     // slot Result<u8>: a checked i64 -> u8
    const c: u8 = checked(n + 1)?        // slot u8 through `?`: (n + 1) -> u8
    const d: u8 = checked(n) ?? 255      // slot u8 through `??`
    return b
end
```

`wrapping(e)` is `T`, or the slot's integer type `U`, converted modulo 2^width
of `U`: `const byte: u8 = wrapping(n)`, `const bits: u64 = wrapping(i)`.

The slot is the form's, not that of a call inside it: a generic call there takes
its type arguments from its own arguments, so `checked(same(300))` calls
`same<i64>` and checks 300 against the `u8` that takes it.

**The first failure stops the evaluation.** `checked((m + 1) * f(x))` does not
call `f` once `m + 1` has failed, so nothing after a failing site runs on a
wrong value. The message is built at compile time: neither the success nor the
failure path allocates.

**Nesting — the innermost form governs its own parentheses.** In
`wrapping(a + checked(b * c)?)` the multiplication is checked and the addition
wraps; in `checked(wrapping(d * c) + a)` the multiplication wraps and the
addition is checked.

**Callees and closures are not governed.** `checked(f(x))` governs nothing in
`f`'s body, nor `checked(v.iter().fold(…))` the additions of the `fold`'s closure:
write the form in there. A closure literal written inside the parentheses is a function
whose body runs as a callee. (Under the planned exact-or-abort default this is
what makes the scoping safe: a callee outside the form can make the program
stop, never make it wrong.)

**Diagnostics.**

| Code | When |
|---|---|
| `E_OVF_NOOP` | the form governs nothing — no integer operator, no chain's `sum()` and no value-changing conversion, written inside it. A compile-time constant counts as nothing (it is folded; see "Number literals"), and so does a bare call. |
| `E_OVF_FLOAT` | the argument is a float expression. Floats round and saturate; they never produce a wrong integer. |
| `E_OVF_ARITY` | not exactly one argument |
| `E_UNUSED_RESULT` | a bare `checked(...)` statement drops the Result |

```blitz,fails
fn doubled(n: i64) -> i64
    return n * 2
end

fn main()
    const n: i64 = 7
    const r = checked(doubled(n))        // ❌ E_OVF_NOOP — the `*` is in the callee
    const c: Result<i64> = checked(60 * 60 * 24)   // ❌ E_OVF_NOOP — a constant
    const x: f64 = 1.5
    const y: f64 = wrapping(x * 2.0)     // ❌ E_OVF_FLOAT
end
```

`checked` and `wrapping` are reserved words (§0).

---

## 2. Variables

```blitz
// Immutable binding
const x: i64 = 42

// Mutable binding
mut count: i64 = 0

// Type inferred
mut name = "Blitz"

// `mut` with type annotation, NO initializer (Phase L.1.5). Slot is zeroed at
// decl, but L006 requires assignment on every path before any read.
mut label: string         // → C99 `string label = {0};`
mut counter: i64          // → C99 `i64 counter = {0};`
mut p: Point              // → C99 `Point p = {0};`  (all fields zeroed)
```

> **Rule:** All variables must be declared with `mut` or `const` before use.
> Assignment to an undeclared identifier is a **SemanticError**.
>
> **`const` is enforced, not documentation — `E_ASSIGN_CONST`.** A write to an
> immutable binding is a typecheck error, and the rule covers every kind of
> immutable binding uniformly: a local `const` (annotated or inferred), a
> `const` destructure (`const { x, y } = p`), a top-level `const`, a **`for`
> binding** (it rebinds per iteration and there is no `for mut i` form), a
> `match` / `if const` pattern binding, and a machine state constant
> (`TrafficLight.Red`). The diagnostic names the fix for that kind — `const`
> becomes `mut`, but a `for` binding has no mutable form and needs a fresh
> `mut` local instead, so the two do not share advice.
>
> **`const` protects what it NAMES, to any depth.** `const p: P` followed by
> `p.x = 1` is the same error, and so is `o.link.deep.x = 9` on a `const o:
> Outer` — reaching through a pointer FIELD it owns does not leave the constant,
> whether the hop is spelled `.` or `*` (`*o.p = 9` on a `p: *i64` field).
>
> ```blitz,fails
> struct Deep
>     x: i64
> end
> struct Inner
>     n: i64
>     deep: Deep
> end
> struct Outer
>     inner: Inner
>     link: *Inner
> end
>
> fn main()
>     mut i: Inner = Inner { n: 1, deep: Deep { x: 1 } }
>     const o: Outer = Outer { inner: Inner { n: 0, deep: Deep { x: 0 } }, link: &i }
>     o.link.deep.x = 9      // ❌ E_ASSIGN_CONST — depth does not matter
> end
> ```
>
> **The one carve-out is a `const` that IS a pointer.** It names the pointer and
> not the pointee, exactly as C's `T* const` does, so `const p: *Node` with
> `p.id = 1` stays legal — and so does `p.push(7)` on a `const p: *Vec<i64>`.
>
> **Passing it somewhere that writes into it is a write.** `const v: Vec<i64>`
> followed by `v.push(7)` is `E_ASSIGN_CONST`, naming the callee that does the
> writing:
>
> ```blitz,fails
> fn main()
>     mut arena = Arena.new(64 * 1024)
>     defer arena.destroy()
>     const v: Vec<i64> = Vec.new(arena, 4)
>     v.push(7)              // ❌ E_ASSIGN_CONST: that call writes through it
>     println(v.length)
> end
> ```
>
> A **reading** op on the same type stays legal — `v.at(0)`, `h.get(k)`,
> `h.has(k)`, `s.trim(arena)`. That distinction cannot come from the signature:
> `Vec_push(v: *Vec<T>, …)` and `Vec_at(v: *Vec<T>, …)` declare the **same**
> receiver, and Blitz has no `&self`/`&mut self` and no `*const T`. It is read
> off the callee's **body** instead — which is why the rule adds no syntax. The
> summary is **transitive**, so a one-line wrapper cannot launder it:
> `fn Bucket_add(b: *Bucket, x: i64)` that calls `b.items.push(x)` marks `b` as
> mutated, and a `const Bucket` passed to it is rejected. A store through any
> hop counts — `x.f = v`, `x[i] = v`, `*x = v` — and so does a value piped in
> (`(&h) |> put(3)`). In a generic it is answered for the **instance** called:
> `set<T>(x: T)` storing `x.f` writes the caller's storage as `set<*H>(&h)` and
> its own copy as `set<H>(h)`.
>
> **A write through a local that holds the parameter is a write through the
> parameter**, however many bindings deep: `const y = x` then `y.f = 9`,
> `mut y = x`, `const z = y`, `const q = &x.f` then `*q = 9`, a match binding
> of what `x` holds. A local is followed when its type **reaches** an address
> at any depth — a pointer, or a struct, `Vec`, `Result` or union payload that
> holds one — so a copy of what `x` points to is followed too: after
> `mut c = *x`, `c.q.f = 9` writes what `x.q` points to, and so do
> `const { q } = *x` then `q.f = 9`, `mut v = x.v` then `v[0] = 9` (the
> elements are shared), and `set(c.q, 9)`. A write that stays in the copy is
> the copy's own: `c.k = 7`, `bump(&c.k)` on an `i64` field, `const pk =
> &c.k` then `*pk = 7`, and `mut n = x.n` of an `i64`. So is a write through the
> copy's own address that goes no further: `const pc = &c` then `pc.k = 7`, while
> `pc.q.f = 9` goes past the address the copy holds and is the caller's. A
> field or element read through a pointer goes through every level of it:
> `const r = &c.q` on a `q: *H` makes `r` an `**H`, and `r.f = 9` writes what
> `c.q` points to, as `(*r).f = 9` does; `const r = &c.v` then `r[0] = 9`
> writes the buffer the copy's Vec shares with the caller's. A call
> handed the copy's address (`c.setk()`) still counts when the copy holds an
> address, whatever field the callee writes (DEBT(write-mask-depth)). **A by-value parameter
> is such a copy** of its argument: `fn w(x: N)` storing `x.q.f = 9`, or
> handing `x` to a callee that does, writes what the caller's `n.q` points to,
> so `w(n)` on a `const n` is rejected; `x.k = 7` and `bump(&x)` on an `x: H`
> that holds no address write the copy alone. A local is its **binding**, not
> its name, so an unrelated `const y: i64` declared earlier in another block
> does not hide `y = x`. A local holds what it held anywhere in the body:
> `c.q = &own` before `c.q.f = 9` still counts as the parameter's
> (DEBT(write-mask-flow)).
>
> **A call that hands the address back is written through as the address is.**
> With `fn id(p: *i64) -> *i64 return p end` and a `const n`, `*id(&n) = 2`,
> `const p = id(&n)` then `*p = 2`, and `set(id(&n))` are `E_ASSIGN_CONST`, as
> `*(&n) = 2` is. Whether a callee hands back what it was handed, or a part of it,
> is read off its body, so `*o.target() = 9` on a `const o` stays legal where
> `target` answers a pointer that `o` holds. Two shapes are **not** followed yet
> (#1092): an address that leaves the callee's body otherwise (stored into a
> field, held by a literal, written through where it came back inside that body),
> and, inside one body, a `mut` local that holds a `const`'s address or a pointer
> loaded out of a `const`.
>
> **Firing a machine event is a write.** An event takes its machine by address
> and moves its state, so `d.open()` on a `const d: Door` is `E_ASSIGN_CONST`,
> and so is firing it on a field of a const struct at any depth
> (`h.entry.door.open()`) or on a member of a const composition
> (`dl.door.open()`). An event has no body in the source to read, so its
> summary comes from what every event does: it writes its receiver and only
> reads its own parameters (`b.freeze(&acct)` with a `const acct` stays
> legal). A wrapper that fires an event on its pointer parameter is a writer
> by the same transitive rule.
>
> **A function with no body states its writes.** An FFI binding in std/ and an
> `@extern` one have C bodies the summary cannot read, so the declaration says
> which parameters it writes through with **`@writes(<param>)`** — the
> mark that says the same of a `@path` file. std/'s bindings are the runtime's
> own, so their marks are complete and an unmarked pointer is read
> (`Stdout.writeBytes(s.data, s.length)` on a `const s` stays legal). An
> `@extern` binding that takes a pointer, itself or inside a struct or a union, must say which it writes
> through, `@writes(dst)`, or state **`@writes(none)`** — saying neither is
> **`E_EXTERN_ATTR`** — so no binding leaves the question for the compiler to
> guess. **`@writes(none)`: after this call nothing the program can read has
> changed, in what you handed it, in anything C was handed before, or in memory
> C handed out.** C that
> stores its operand in memory it kept, `*kept = p`, is not `none`; it says
> `@writes(p)`. C that only allocates in an arena it is handed, `dup(a, text)`,
> is `none`. An `@extern` that takes no pointer may state it too. `Memcpy(&b, &src, 1)` on a `const b: u8` is `E_ASSIGN_CONST`:
> `Memcpy` calls its C leaf `Mem_rawCopy`, declared `@writes(dst)`, so it
> writes `dst` by the transitive rule and a `const` handed as its source is
> read. The untyped pointer `ptr` is a pointer parameter here: `@writes(out)`
> names one, and an `@extern` that takes one states `@writes`. On a function
> that has a body the mark is **`E_WRITES_PARAM`** — the body already answers.
>
> **A function with no body states what it keeps and what it frees.** Two more
> facts of a C body decide whether the caller's memory is valid after the
> call: **`@keeps(<param>)`** — its C still holds, in memory of its own or in the
> program's where the type shows no pointer, a pointer to what the argument
> reaches — and **`@frees(<param>)`** — its C
> resets or destroys the arenas the argument leads to. Each names the
> parameters it is true of, or `none` (`@keeps(none)`, `@frees(none)`), on the
> line before the `fn`, beside `@writes`. `@keeps(none)` says too that the C
> remembers no object it made in an arena it was handed. A declaration that states neither is
> read as the safe answer — it keeps every operand, and may free every arena
> it is handed or holds — so an `@extern` binding that takes an operand its C
> could keep (a pointer, a `string`, a value that holds one) must state
> `@keeps`, and one that takes an operand leading to an arena (`*Arena`, a
> pointer to a struct that holds one) must state `@frees`: saying neither is
> **`E_EXTERN_ATTR`**. std/'s bindings state theirs one by one, as each C body
> in `lib/` is read; one that states nothing is read as the safe answer. A
> mark on a parameter it cannot be true of — `@keeps(n)` on a number,
> `@frees(s)` on a `string` — is **`E_KEEPS_PARAM`** / **`E_FREES_PARAM`**,
> and so are `@keeps()`, `none` beside a name, a name written twice
> (`@frees(a, a)`, `@keeps(s) @keeps(s)`), a name that is no parameter, a
> parameter named `none`, `@keeps(none)` on a binding with nothing to keep,
> and either mark on a function with a body. **`@frees(<param>)` is read as
> freeing the named operands' arenas and every arena the library's own memory
> holds** — one an earlier call kept (`@keeps(a)`) is an arena no parameter of
> this call names, and its C may reset it; **only `@frees(none)` states that
> the call frees no arena at all**. `@frees` names an arena whose memory the
> program may still reach: a C that frees memory of its own no pointer of the
> program leads into is `@frees(none)`. The statements are believed, as
> `@writes` is; the lifetime checker reads them.
>
> **What is read up to the process's last moment: `@keeps_forever(<param>)`.** Its C gave what the
> argument reaches to whoever reads it whenever it likes: the C library (`putenv`, `setvbuf`), or a
> function given to `atexit`. It is a `@keeps` that nothing ends, so a parameter has one of the two marks,
> it has no `none` (`@keeps(none)` says it), and no `@until` stands beside it: anything else
> is **`E_KEEPS_PARAM`**. A call that hands it memory that ends before the process does is
> **`L015`** at that call: an object in any arena, `main`'s `ambient` included, or a local. A
> literal and memory of C's own are fine. `@keeps(<param>)` alone says that only the program's own
> `@extern`s read it later.
>
> **A hold ends where the declaration says: `@until(<param>)`.** Beside a
> `@keeps` that names what is held: every hold the declaration's `@keeps`
> states ends when that parameter's arena is reset or destroyed; until then
> its C only reads what it holds: it hands none of it back, and allocates
> nothing in an arena it holds so. Without it a hold
> has no end. The mark is written once, names one parameter, and that
> parameter leads to an arena; anything else — `@until()`, two names or two
> marks, a name that is no parameter, no `@keeps` naming a parameter, a
> function with a body — is **`E_UNTIL_PARAM`**. `std/concurrency.blz`'s
> `blitz_channel_new` is the declaration that uses it: `@keeps(arena)
> @until(arena)`.
>
> **An `@extern` that gives a pointer and takes none says where it comes from:
> `@from(none)`.** What the call gives is the library's own memory, or something
> the library already holds, as it was handed or found there: the address of a part of a kept value that holds
> a pointer (`&kept->m`) is given only by a call that takes the value. It is required where the result carries a pointer —
> a `*T`, a `string`, a `ptr`, an `*Arena`, a value that holds one — and no
> parameter carries one by the question `@keeps` asks: without it the binding is **`E_EXTERN_ATTR`**. A
> number is no such parameter. **An address crosses as `ptr`; an integer type at
> the C boundary says that the value is a number**, and a declaration whose C
> makes a pointer of it, or a number of a pointer it is to give back, is false.
> `none` is the one word the mark takes. `@from()`, any other name, the mark
> written twice, on a function that is no `@extern`, on one with a parameter
> named `none`, on one that gives no pointer, and on one whose parameter can
> explain the pointer are **`E_FROM_PARAM`**. The typechecker reads it, and the
> lifetime model reads an unexplained pointer as the mark says.
>
> ```blitz,fails
> fn main()
>     const b: u8 = 1
>     mut src: u8 = 7
>     Memcpy(&b, &src, 1)    // ❌ E_ASSIGN_CONST: Memcpy writes through `dst`
>     println(b)
> end
> ```
>
> The check **fails closed** in both positions: an argument not rooted in a
> name, or a root whose type does not resolve, is left alone rather than
> rejected on a guess. Measured over this
> repo: of 24,762 field-write targets 97.8% reach a definite verdict, and of
> 30,909 call arguments rooted in a `const` binding 82.7% do.
>
> **`mut x: T` without initializer (Phase L.1.5 + L006):** allowed when the
> type is annotated. The C codegen zero-inits the slot via C99 brace
> initializer (`{0}`, uniform for scalars/pointers/aggregates), BUT the
> compiler runs **definite-assignment analysis (L006)**: the variable must be
> assigned on every control-flow path before it is read, so that zero is never
> observed. A read-before-assignment is a **compile error** (Java/C#/Swift
> semantics), not a silent zero. The analysis is exit-aware (a branch that
> `return`/`break`/`continue`s is excluded from the path merge) and tracks
> scalar / string / pointer locals; aggregate value types (struct/union/
> machine) are filled field-by-field and not tracked. See §"Definite
> assignment (L006)" below.
>
> **Still rejected at parse:**
> - `const x: i64` (no initializer) — `const` is semantically empty without a value.
> - `mut x` (no type AND no initializer) — the compiler can't infer the type
>   from nothing; add either `: T` or `= expr`.

### An inferred binding has its initializer's BLITZ type — `E_DECL_TYPE`

`mut total = 0` is an `i64`, because the literal `0` is an i64 in Blitz; `mut s
= a + b` with `a, b: u8` is a `u8`; `mut ok = n > 3` is a `bool`. The emitted C
declares the variable with exactly that type (`i64 total = 0;`), never with a
type C deduces from the initializer — C would type the literal `0` as a 32-bit
`int` and a comparison as an `int`, so `total` accumulating past 2^31 would wrap.
The same holds for every other binding the compiler declares: a `match` payload
or pattern binding, a struct-pattern field, a destructured field, a `match`
scrutinee evaluated once, and a local captured by a closure.

```blitz
fn tally() -> i64
    mut total = 0                 // i64, as if written `mut total: i64 = 0`
    for i in 0 .. 3
        total = total + 1500000000
    end
    return total                  // 4500000000
end
```

A binding whose type the checker cannot resolve stops the build with
**`E_DECL_TYPE`**, naming it — annotate it. A **parameter** has no initializer to
read a type from, so an unannotated parameter of a function or a closure
(`fn(v) -> f64`) is `E_DECL_TYPE` at typecheck, never a silent `i64`. The other shape that reaches it is binding the value of a `?` on a
`Result<void>`, which has none:

```blitz,fails
fn touch(n: i64) -> Result<void>
    return Ok()
end

fn caller() -> Result<void>
    const r = touch(1)?        // ❌ E_DECL_TYPE — write `touch(1)?` as a statement
    return Ok()
end
```

### The target of `=` is a place — `E_ASSIGN_TEMP`

An assignment writes storage that a later read sees, so its target is a
**place**: a binding (`x`), an element (`v[i]`, `raw(p[i])`), a dereference
(`*p`), a field of a place (`o.s.x`), or any field read with `.` through a
pointer (`p.x`, `(*p).x`, `make_ptr().x`). Any other expression is no storage,
and writing to it, or to a field of it, is **`E_ASSIGN_TEMP`**: the value a call
returns, a literal, a struct literal, an operator's result (`c + 1`, `mk()?`,
`r ?? 0`, and `p?.x`, the value of a conditional read), a `checked`/`wrapping`
form, and a name that is no binding — a function, a closure parameter, a type,
or a type's member (`Color.Red`, `Door.Open`, `S.zero`). The diagnostic says
what the target is as written. A `const` is a binding, and writing it is
`E_ASSIGN_CONST`; a name nothing declares is `E_UNDECLARED`.

```blitz,fails
fn f() -> i64
    return 3
end

fn main()
    mut c: i64 = 3
    f() = 4           // ❌ E_ASSIGN_TEMP — assigns to the value a call returns
    c + 1 = 4         // ❌ E_ASSIGN_TEMP — assigns to the result of the `+` operator
    f = 4             // ❌ E_ASSIGN_TEMP — assigns to a function
    println(c)
end
```

### Definite assignment (L006)

A `mut x: T` declared without an initializer must be **definitely assigned on
every control-flow path before it is read**. A read-before-assignment is a
compile error — `L006` — not a silently-observable zero (Java/C#/Swift
semantics).

```blitz,fails
fn pick(n: i64) -> i64
    mut x: i64
    if n > 0
        x = n
    end
    return x          // ❌ L006: not assigned when n <= 0
end
```

Fix by assigning on every path (give the `if` an `else x = 0`), or restructure
so the unassigned path exits first. The analysis is **exit-aware**: a branch
that `return`/`break`/`continue`s — or an `if`/`match` all of whose arms exit —
is excluded from the path merge, so the early-return idiom is accepted:

```blitz
fn first_or(n: i64) -> i64
    mut x: i64
    if n > 0
        x = n
    else
        return -1     // this path exits — never reaches `return x`
    end
    return x          // ✅ definitely assigned here
end
```

Scope of v1 tracking:
- **Tracked:** scalar, `string`, and **pointer** locals (an unassigned-pointer
  read is exactly the dangerous case).
- **Not tracked:** aggregate **value** types (struct / union) — they are filled
  field-by-field, and member-access reads are skipped. Tracked all the same: a
  machine, and a value whose zero holds one, a `Result` or a struct with an
  `invariant`. No field of it is usable before a whole value is assigned.
- **Loops discard their own body assignments at the join** — a `mut` assigned
  only inside a `for`/`loop` body is treated as unassigned afterward (the loop
  may run zero times). A `with arena` block runs exactly once, so its outer
  assignments are kept.

### One declaration per name per scope — `E_DUP_VAR`

Redeclaring a `mut`/`const` local whose name is already declared in the
**same** scope is rejected at typecheck with **`E_DUP_VAR`**, naming the line
of the original declaration. Before this check the redeclaration leaked
through to GCC's raw C `redefinition of 'x'` error — a hostile diagnostic.

```blitz,fails
fn bad()
    mut x: i64 = 1
    mut x: i64 = 2      // ❌ E_DUP_VAR: 'x' already declared in this scope (line 2)
end
```

Shadowing stays legal exactly where lexical scoping allows it — the check
scans only the CURRENT scope, never the parent chain:

```blitz
const LIMIT: i64 = 100

fn ok(n: i64) -> i64
    mut x: i64 = n
    if x > 0
        mut x: i64 = 99       // ✅ nested scope — shadows the outer x
    end
    for i in 0 .. 3
        mut step: i64 = i     // ✅ sibling scopes — each iteration/loop body is fresh
    end
    for i in 0 .. 2
        mut step: i64 = i     // ✅ same name in a sibling loop body
    end
    const LIMIT: i64 = 5      // ✅ local shadowing a global const
    return LIMIT
end
```

A shadowing binding exists from the END of its declaration, in every binding
form — a `const`/`mut`, a destructure, a `for` or `with arena` name, a match
binding, a closure parameter — so its initializer reads the binding it
shadows; and an expression reads the binding in scope where it is WRITTEN,
wherever it runs (a `defer` fired at a `return` inside an inner block reads
the binding beside the `defer`). Test: `test/test_shadow_init.blz`.

```blitz
fn next(n: i64) -> i64
    mut y: i64 = n
    if n > 0
        mut y: i64 = y + 1    // the outer y: next(3) is 4
        return y
    end
    return y
end
```

Top-level (global) `const`s are exempt from the check (they are pre-registered
by the extract-globals pass; the visit pass would otherwise see its own
registration as a collision). A `mut`/`const` that collides with a
destructure binding in the same scope is also caught. v1 limitation: the
check fires on `mut`/`const` declarations only — a *destructure* that rebinds
an existing name (`const { a } = ...` after `mut a`) still falls through to
the GCC backstop. Tests: `test/test_dup_rejects.blz`,
`test/test_dup_var_scopes.blz`.

### One declaration per name per parameter list — `E_DUP_PARAM`

A parameter list is one scope too — the function's, a closure's, a generic
function's or a machine transition's. A name declared twice in it is
**`E_DUP_PARAM`**:

```blitz,fails
fn pick(x: i64, x: i64) -> i64     // ❌ E_DUP_PARAM — 'x' is declared twice
    return x
end
```

A transition also binds a name of its own: `self`, a pointer to the machine the
event runs on, as in any method, which its `require`/`ensure` clauses read
(`require self.state == Door.Open`, `require ready(self)`). A parameter named `self` repeats
it, and is `E_DUP_PARAM` as well. A transition's parameters are asked the same
C-name question as every other (`T045`/`T046`): `on start(double: i64)` is
`T045`, not a GCC error.

A list of members is asked the same question: a field, a variant, an enum's
member, a machine's state or a composition's machine declared twice is
**`E_DUP_MEMBER`**.

### Top-level `const`

`const` declarations are also valid at file scope (outside any function). They become C `static const` globals, so the initializer must be a constant expression (literal or a compound literal — function calls are accepted by GCC at file scope but not portable).

```blitz
const MAX_LIFETIME_DEPTH: i64 = 100
const GREETING: string = "hello"
const ENABLED: bool = true

fn main()
    if MAX_LIFETIME_DEPTH > 50
        println(GREETING)
    end
end
```

Top-level `const` reuses `Parser_parseVarDecl`; the same `VariableDecl` AST is registered as `SymbolKind.Constant` when its parent is the program root, and codegen emits it as `static const T NAME = expr;` before forward declarations.

---

## 3. Functions

```blitz
fn add(a: i64, b: i64) -> i64
    return a + b
end

// No return value
fn log_line(msg: string)
    println(msg)
end

// Pointer parameter (pass by reference). Dereferencing a pointer is a raw
// subscript — it checks nothing — so it is written inside `raw(...)` (§7).
fn increment(n: *i64)
    raw(n[0]) = raw(n[0]) + 1
end
```

### Calling with address-of
```blitz
mut x: i64 = 5
increment(&x)
```

### Operands are evaluated left to right

The operands of a construct are evaluated left to right — a call's receiver,
then its arguments as written; a pipeline's piped value, then the call's
arguments; a struct literal's fields in the order written; an operator's left
side, then its right — and a store evaluates its right side before its place,
in every build, whatever C compiler builds the program. So `f(a(), b())` runs
`a()` first, `two(x, bump(&x))` reads `x` before `bump` writes it, `two(*p,
bump(p))` and `two((*o).n, bump(&o.n))` read the memory before `bump` writes or
frees it, and `v[i()] = j()` runs `j()`, then `i()`. `and`, `or` and `??` evaluate their right
side only when the left one leaves the answer open. A field read through a null
pointer is a crash, not a stop, and which of it and another operand's stop comes
first is not fixed.

### One definition per name — no overloading, no forward declarations

Each top-level function name is defined exactly once per program. A second
`fn` with the same name is rejected at typecheck with **`E_DUP_FN`** — codegen
emits ONE C function per name, so without the check the first definition would
silently win and the other body would be dropped:

```blitz,fails
// ❌ rejected — E_DUP_FN (C-style forward declaration is a foreign prior)
fn twice(n: i64) -> i64
end

fn twice(n: i64) -> i64      // "duplicate definition of function 'twice'"
    return n * 2
end
```

The rule is wider than functions: **a top-level name is one declaration** —
a plain `fn`, a `generic fn`, a struct, a resource, a union, an enum, a
machine or a generic struct, in any file of the program. A `generic fn` beside
any other of them is **`E_DUP_FN`** too, in either order: `fn twice` after
`generic fn twice<T>` would leave `twice(3)` naming either body, and a
`union Wr` beside `generic fn Wr<T>` would let `Wr<i64>(…)` meet the union.
Two types of one name are **`E_DUP_TYPE`**, which says where the first one stands.

```blitz,fails
// E_DUP_FN: a generic fn and a plain fn of one name
generic fn twice<T>(x: T) -> T
    return x + x
end

fn twice(x: i64) -> i64      // ❌ "already declared as a generic function"
    return x * 4
end
```

Functions may call each other regardless of source order (the typechecker
registers all top-level names in a first pass), so a forward declaration is
never needed. Overloading by arity/parameter types does not exist — use
distinct names.

The one legal duplicate: **both** declarations empty-body. That is the FFI
redeclaration idiom — std files may redeclare the same builtin (`Random.float`
lives in both `std/io.blz` and `std/math.blz`) because `lib/preamble.h`
provides the single C implementation.

### Closures-as-arguments
A closure is written `fn(params) ... end` — named-function syntax minus the name,
its types written or not: each parameter's type and the return type it leaves out
are the ones of the parameter it fills. It may **only** be passed directly as a function argument; storing one
in a variable is rejected (`E_CLOSURE_STORE`). There is no first-class closure
type, so closures can't be returned or stored in fields.

A higher-order function declares its closure parameter with the phantom function
type `fn(T1, T2) -> R`:

```blitz
fn apply_twice(x: i64, body: fn(i64) -> i64) -> i64
    return body(body(x))
end

fn main()
    const r = apply_twice(5, fn(n) return n * 2 end)   // r == 20
end
```

**Where a left-out type comes from**, in this order: the call's written type
arguments, its other arguments and its receiver, the types the literal does write,
the slot the call's result fills, a literal argument's own type (`0` is an `i64`),
and last the closure's body — its first `return` of a value whose type is known, a
bare literal only when no other has one. What none gives is an error at the
closure: **`E_TARG_CTX`** where the function's result is the closure's to say and
it returns no typed value, **`E_DECL_TYPE`** for a parameter. A literal that takes
another number of parameters than its slot is **`E_ARITY`**. A spawned task's
literal fills no parameter, so its types are written. A type left out is not named,
so the file owes no import for it.

**Through a receiver** the call is the prefix call it names (`v.sort(f)` is
`Vec_sort(&v, f)`), on any receiver a method takes, a call's result included
(`v.filter(f).map(g)`). A receiver typed by a type parameter names no one function
and is **`E_UFCS_CLOSURE`**. Tests:
[test/test_closure_forms.blz](../../test/test_closure_forms.blz),
[test/test_closure_forms_rejects.blz](../../test/test_closure_forms_rejects.blz).

Inside the function, the parameter's name is the parameter: it shadows a function,
a generic, a method or an intrinsic of that name, for a call and for every check
of one. A name whose call is a form of the language (`raw`, `sizeof`)
could never be called, so a closure parameter named so is **`E_RESERVED_WORD`**.

The closure body lowers to a sibling C helper; the HOF is monomorphized per call
site (no runtime function pointers). So it is a function body of its own: a
declared result is returned on every path to its end (`E_MISSING_RETURN`), and no
loop around the literal is one its `break` or `continue` can leave
(`E_LOOP_EXIT`, "Loop (infinite with break)"). A spawned task's body is the same,
and its `return` and `?` answer to the task, not to the function that spawns it.

```blitz,fails
// ❌ rejected — E_CLOSURE_STORE
const f = fn(x: i64) -> i64 return x * 2 end
```

A NAMED function can be called, and its name can fill a closure parameter:
`v.map(twice)`, `people.map(Person.age)`, and `apply(x, f)` for a closure
parameter `f` of the enclosing function. The name is the closure
`fn(x) return twice(x) end`, and that closure written out is **`E_FN_WRAPPED`**.
Naming a function anywhere else a value goes — an initializer, an operand, an
argument of another type — is **`E_FN_VALUE`**. A local or a parameter of the
same name hides the function, as in a call.
And `fn(...) -> R` is a PARAMETER's type only: as a field, local, return type or
generic argument it names no C type, which is **`E_FN_TYPE_POS`**. Calling
something that is not a function (`n(1)` on an `i64`, `S(1)` on a struct) is
**`E_CALL_NONFN`**.

An expression written as a statement on its own — `x == 1`, `p.a`, `n + 1` — is
computed and dropped, which is **`E_EXPR_STMT`**; only a call, an assignment, a
declaration, control flow, `break`/`continue` and a propagation `f()?` stand
alone.

```blitz,fails
fn add1(x: i64) -> i64
    return x + 1
end

fn keep()
    const g = add1          // ❌ E_FN_VALUE — a function is not a value
end
```

```blitz,fails
import "std/iter.blz"

fn add1(x: i64) -> i64
    return x + 1
end

fn all_up(v: *Vec<i64>) -> Vec<i64> allocs
    return v.map(fn(x) return add1(x) end)    // ❌ E_FN_WRAPPED — write `v.map(add1)`
end
```

**Captures.** A closure may reference outer locals. `const`/value captures pass by
value; `mut` captures pass by reference, so writes propagate back (annotate the
local so its C type is fixed, e.g. `mut sum: i64 = 0`):

```blitz
fn apply(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end

fn times3(body: fn(i64) -> i64) -> i64
    return body(1) + body(2) + body(3)
end

const threshold = 10
const big = apply(5, fn(n) return n + threshold end)   // reads threshold

mut sum: i64 = 0
const r = times3(fn(n)
    sum = sum + n            // write-back to the captured `sum`
    return n
end)
```

**Generic HOFs.** A `generic fn` may take a closure — the per-call-site closure
instance composes with type-parameter substitution:

```blitz
// A fresh name on purpose: `std/iter.blz` already declares `Vec_fold` with this
// signature, and redeclaring a stdlib generic is `E_DUP_FN` — both mangle to
// `Vec_i64_i64_fold`, so one of the two bodies would be dropped.
generic fn Vec_reduce<T, R>(v: *Vec<T>, init: R, body: fn(R, T) -> R) -> R
    mut acc: R = init
    for i in 0 .. v.length
        acc = body(acc, v[i])
    end
    return acc
end

mut v: Vec<i64> = Vec.new(arena, 4)
v.push(1)

const total = v.reduce(0, fn(acc, x) return acc + x end)
```

`std/iter.blz` ships eager `v.map(f)` / `v.filter(f)` / `v.fold(init, f)` /
`v.sort(f)` / `v.find(f)`, and `std/pool.blz` ships `p.with(key, f) -> Result<R>`
(borrow a slot for read/in-place-mutate). Lazy **fused** chains also work —
`v.iter().map(f).filter(g)` plus a terminal `fold`/`sum`/`count`/`any`/`all`/
`for_each`/`collect` compile to a single loop (zero intermediate allocation);
`collect()` gives a new `Vec` in the ambient arena, and is the `fold` that pushes
each element on it. A chain closure
captures exactly like any other closure — an outer binding it reads is passed by
value, a `mut` one by reference (a write inside the chain is seen after it), and
it inherits the ambient arena of the scope the chain is written in. A chain in a
`generic fn` gets its closure helpers per instantiation. A closure (a chain's
or a plain one, at any depth) may call a closure parameter of the function it
is written in: it is made per instance of that function, capturing what the
parameter stands for there. The parameter is handed on by its name (`apply(x, f)`),
and a function that passes itself its own closure parameter, bare or in a closure, is
`E_CLOSURE_RECURSION` (the instances would have no end). A function may declare
several closure parameters (`fn both(x: i64, f: fn(i64) -> i64, g: fn(i64) -> i64)`);
each call passes one closure per parameter, in order, and every one is bound —
its own helper and its own captures.

---

## 4. Structs

```blitz
struct Point
    x: i64
    y: i64
end

// Instantiation
mut p = Point { x: 10, y: 20 }

// Field access
println(p.x)

fn move(p: *Point, dx: i64)
    p.x = p.x + dx
end
```

Note the receiver in `move`: `p` is a `*Point` and the field still takes `.`.

### There is no field-access arrow

`.` reads a field through **one pointer level** (`*T`) and through a **value** (`T`) alike, matching method receivers. Codegen
picks C's `->` or `.` from the receiver's resolved type, so the distinction is a
property of the emitted C rather than of the source.

A field access (`.` or `?.`) through `**T` or deeper is rejected at typecheck with **`E_FIELD_DEREF`**, naming the canonical explicit dereference (`(*pp).n`, `(*h.p).s`, `(**ppp).n`, `(*pp)?.n`).

`->` in field position is rejected with **`E_ARROW`**, naming `.` as the
fix: `->` does not exist in Blitz as a field operator, so there is no second
spelling (Golden Rule #6).

The **token** has two other grammar positions:

| Position | Example |
|---|---|
| Return type | `fn f() -> i64`, and a closure phantom `fn(*T) -> R` |
| Machine / compose transition | `on go: Red -> Green` |

`?.` is a distinct operator, not an arrow: it adds a NULL check before the field
read (`u?.address ?? &fallback`). A plain `.` on a null pointer dereferences it,
exactly as `->` did.

Why this is a unification rather than a new rule: the dot had ALWAYS taken either
receiver for a **method** call — a value gets its `&` injected, a pointer passes
through — and field access was the one position where the same token still
discriminated. Round 57 §8.2 measured that asymmetry (`bp.bump()` worked while
`bp.n` did not, and both wrong-operator directions escaped to GCC with no Blitz
diagnostic); this closes it.

### Field defaults (A5)

A field may declare a default with `= <literal>` in the struct definition. Any struct **literal** that omits the field fills the declared default instead of zero; an explicitly listed field always wins. The struct literal IS the default constructor — there is no `@derive(Default)` / `Foo_default()` (Golden Rule #6).

```blitz
struct Config
    port: i64 = 8080
    host: string = "localhost"
    debug: bool = false
    capacity: i64                   // no default → zeroes as before
end

const a = Config { capacity: 9 }    // port = 8080, host = "localhost"
const b = Config { port: 1, capacity: 9 } // explicit wins
const all = Config {}               // empty literal = all defaults, capacity = 0
mut h: *Config = alloc Config {}    // heap literal fills defaults too
```

Scope rules:
- Defaults fire in **literals only** (`Config {...}`, `alloc Config {...}`). A bare `mut c: Config` declaration and the auto-generated `Config.alloc(arena)` primitive stay zero-initialized. Where that zero holds a struct with an `invariant`, it is checked or kept unobservable — see "Invariants".
- **Spread is exempt**: `Config { ...base, x: 1 }` copies every field from `base` — defaults never reapply over a spread source.
- **A field whose zero is or holds a `Result` is written**: a literal that leaves it out, and `Foo.alloc(arena)` of such a struct, are **`E_ZERO_RESULT`** — the zero of a Result is an Error that nobody built. Not asked: `r.value` of an Error, a zero that may hold one (#1830).
- **So is a field whose zero is or holds a machine**: the same literals and allocators are **`E_MACHINE_STATE`**, since a machine is in the state that a literal names. A composition is not such a field: its members begin in the first state of each, where its proof does.

Diagnostics (typecheck): a non-literal default (`= get_port()`) → "must be a literal constant"; a default on a pointer/struct/enum field → "only scalar, string, and bool struct fields can declare a default"; a kind mismatch (`port: i64 = "x"`) → "default kind mismatch"; a default on a generic struct field → "not supported on generic structs". An int literal on an `f64` field widens exactly and is allowed.

v1 limits: literal constants only; scalar/string/bool fields only; generic structs excluded. An empty literal — `Foo {}`, `Pair<i64, i64> {}`, `T {}` — fills every field with its default or zero.

### Field shorthand

When a struct-literal field is followed by `,` or `}` (not `:`), it desugars to `field: field` — the value comes from a same-named local in scope.

```blitz
struct Account
    balance: i64
    owner: string
    region: string
end

fn build_account(balance: i64, owner: string, region: string) -> Account
    return Account { balance, owner, region }   // shorthand
end

// Mixed shorthand + explicit:
fn build_mixed(balance: i64, region: string) -> Account
    return Account { balance, owner: "explicit", region }
end
```

### Destructuring

`mut`/`const` accepts a `{ field, field }` pattern on the LHS, binding each field to a local of the same name. The RHS is evaluated once (single-eval guard) and field reads happen against the temp.

```blitz
fn make_point(x: i64, y: i64) -> Point
    return Point { x, y }
end

fn make_account() -> Account
    return Account { balance: 100, owner: "ada", region: "eu" }
end

fn lookup(id: i64) -> Result<Account>
    return Ok(make_account())
end

fn destructure(id: i64) -> Result<i64>
    const acct = make_account()
    const pt = make_point(3, 4)
    const { x, y } = pt              // i64 x, y bound from pt
    const { balance } = lookup(id)?  // composes with `?` propagation
    const { owner: who } = acct      // rename: bind field `owner` to local `who`
    return Ok(balance + x + y)
end
```

Subset destructuring is supported (omit fields you don't need). Up to 32 fields per pattern. **Field-renaming** `{ field: bindname }` binds a field to a differently-named local; without `:` the binding name equals the field name (shorthand). The two forms mix freely in one pattern.

### Spread

Build a new struct by copying all fields from an existing one and overriding selected fields. Explicit fields after the spread win over the spread source.

```blitz
struct Account
    balance: i64
    owner: string
    region: string
end

const base = Account { balance: 100, owner: "alice", region: "us-east" }
const updated = Account { ...base, balance: 200 }
// updated: { balance: 200, owner: "alice", region: "us-east" }
```

Composes with field shorthand:

```blitz
struct Account
    balance: i64
    owner: string
    region: string
end

fn deposit(account: Account, amount: i64) -> Account
    const balance = account.balance + amount
    return Account { ...account, balance }
end
```

Multiple spreads are allowed; later sources fully replace earlier ones. The parts of
a literal run in the order they are written, and a later one wins: in
`Account { balance: f(), ...base }`, `f()` runs first and `base.balance` is the value.

### Invariants

An invariant holds of **every value of the struct wherever the program can
observe it**. It is a contract like a `require` or an `ensure`, so a value that
breaks one stops the program where that value was made, naming the invariant,
the values of an integer comparison, and the site — in a function of any return
type (§11.5). A value is made in two ways, and both are checked:

- **A write to one of its fields** — directly (`c.value = n`), through a field
  of a field at any depth (`o.inner.value = n`), through a pointer
  (`p.inner.value = n`), or through a Vec element (`v[i].value = n`). The site
  is the write as written:
  `invariant: value >= 0 (-1 >= 0) — c.value = n at f.blz:7`. A write is
  checked against **every** struct it changes: the one owning the written field
  first, then each struct holding that one by value, so a `Tank` whose
  invariant reads `level.value` sees `t.level.value = 200`. A pointer field
  ends the walk — `o.link.value = n` changes the pointee, not `o`.
- **A struct literal** — plain, spread (`Counter { ...c, value: n }`), filled by
  declared defaults (`Cfg {}`), or the heap form (`alloc Counter { value: n }`).
  The site is the construction as written:
  `invariant: value >= 0 (-3 >= 0) — Counter { value: -3 } at f.blz:12`.

The written value is evaluated first and the owner of the field once, so neither
a side effect in the place (`v[next()].value = n`) nor one in a literal runs
twice. A generic struct's invariant is checked the same way, per instantiation.
A **zero value** is a value too, and nobody constructed it, so it is checked
where it comes into existence, against every invariant it holds by value at any
depth (a union's zero is its first variant, with a zero payload):

- **A zeroing allocator** — `Counter.alloc(arena)`, `Foo.allocTracked(arena)`,
  a generic instance's `_alloc` — checks the zero it hands out, and a violation
  names the call: `invariant: value > 0 (0 > 0) — Counter.alloc(arena) at f.blz:9`.
  A zero that holds the invariant (`value >= 0`) passes.
- **A field a literal leaves out** is zero: `Holder { tag: 1 }`, `Deeper {}` and
  `alloc Holder { tag: 1 }` check the `Counter` they leave zero, naming the
  literal. A spread fills its left-out fields from its source, which is not zero.
- **A `mut c: Counter` with no initializer** is not checked where it is declared —
  that would stop the declare-then-assign-in-branches idiom, which never reads the
  zero. L006 tracks it instead: any use before a whole value is assigned, a field
  read included, is a compile error, so the zero is never observed.

A write to a field of a value stored nowhere — `make().value = 3` — has no value
left to check or read, and is rejected as **`E_ASSIGN_TEMP`** (the target of
`=` is a place, §2): bind it first.

```blitz
struct Counter
    value: i64
    invariant value >= 0
end

struct Tank
    level: Counter
    invariant level.value < 100
end

// Checked after the write, against Counter and then Tank.
fn fill(t: *Tank, n: i64)
    t.level.value = n
end

fn new_tank(n: i64) -> Tank
    return Tank { level: Counter { value: n } }   // each literal is checked
end
```

### `@derive` macros

Auto-generate boilerplate functions per struct via a **closed** deriver set. v1 supports `Equal`, `Hash`, `Show`, `Clone`, `Destroy`. No procedural macros, no user-defined derivers — the set is fixed to keep the surface AIs must learn small (per CLAUDE.md Golden Rule #6).

```blitz
@derive(Equal, Hash, Show, Clone, Destroy)
struct UserId
    namespace: i64
    id: i64
end

// Destroy forward-declares this; you write the body.
fn UserId_destroy(self: *UserId)
end

// Auto-emits:
//   bool   UserId_equal(UserId* a, UserId* b)
//   u64    UserId_hash(UserId* self)                       // FNV-1a
//   string UserId_toString(UserId* self, Arena* arena)       // "UserId { namespace: 1, id: 42 }"
//   UserId UserId_clone(UserId* src, Arena* arena)         // strings deep-cloned via String_new
//   Result_void UserId_destroy(UserId* self)               // registers automatic destructor
```

Stack derivers in the parens; order doesn't matter.

| Deriver | Emits | Per-field |
|---|---|---|
| `Equal` | `bool Foo_equal(Foo* a, Foo* b)` | `string` → `String_eq`; everything else → `==` |
| `Hash` | `u64 Foo_hash(Foo* self)` (FNV-1a) | `string` → `(u64) String_keyHash`; a pointer → whether it is null (never its address); everything else → `(u64) self->f` |
| `Show` | `string Foo_toString(Foo* self, Arena* arena)` | `string` → quoted passthrough; `bool` → `"true"`/`"false"`; `f64`/`f32` → `%g`; an **enum** → its **variant name** (`High`, not `1`; out-of-range values fall back to the integer); `Vec<E>` → `[e1, e2]` (each element by these same rules); a pointer → `null`, or its type as written in angle brackets (`<*Node>`, `<ptr>`) — never its address; everything else admitted → `String_fromInt(arena, (i64)self->f)` |
| `Clone` | `Foo Foo_clone(Foo* src, Arena* arena)` | **fully deep** — `string` → `String_new`; nested struct-VALUE / pointer-to-Clone-struct → recurse (`Inner_clone`, NULL-guarded alloc for pointers); owning containers (`Vec`/`Result`/`Pool`/`HashMap`) → re-allocate backing arrays into the dst arena + clone each element; a union → the payload of the variant its tag names; a generic user struct → field by field; runtime pointer **cycles** — through a field, a container or a union — terminate via a memo; primitives/enums/`Channel<T>`-handle/non-Clone pointers → bit-copy |
| `Destroy` | forward decl `Result_void Foo_destroy(Foo* self);` + generated deep wrapper `Foo__destroy_deep(Foo*)` + tracked allocator `Foo* Foo_allocTracked(Arena*)` | **recursive (A4)** — the wrapper runs the USER destructor first (Rust Drop order), then recurses into Destroy-deriving struct-VALUE fields and Destroy-element containers (`Vec<T>` index order / `Pool<T>` occupied slots), field declaration order, first-error-wins but every cleanup runs; pointer fields are aliases and never recursed. The allocator registers the WRAPPER with `Arena_track_resource` (reverse-walk on reset/destroy) |

**A hand-written helper stands in for `Equal`, `Hash` or `Show`** on a struct that does not derive it, and is called wherever the derived function is (`assertEq`, an f-string, a deriving struct's field, a `Vec` element under `Show`, a `HashMap` key) — so it has exactly the signature in the table above, checked at its declaration (**`E_STANDIN_SIG`**, which prints the signature to write; the same table holds `_clone`, `_alloc`, Destroy's `_destroy` and a resource's `_close`). A struct that derives the trait cannot also declare the helper (**`E_DUP_GENERATED`**); a cleanup body the compiler declares and nothing writes is **`E_STANDIN_MISSING`**. `Clone` is derived only.

**The helper is handed the operand's own address**, as in a written `K_equal(&x, &y)`: an operand that is a place (a binding, a field, an element, a dereference) is passed as `&x`, so what the helper writes is written to `x`, and a pointer it keeps is to `x`. A `const` whose address reaches a helper that writes through it is `E_ASSIGN_CONST`. An operand with no place (a call's result, a literal) is held in a temporary, which ends with the assertion or the interpolation. So is an operand of an assertion that a later one may write, since the value compared is the one before the write. A pointer kept to such a temporary dangles.

**`Equal` + `Hash` together satisfy the HashMap key invariant** (`a == b ⇒ hash(a) == hash(b)`) — use both on any struct intended as a HashMap key. **`Show` composes with f-strings**: `f"got {u}"` where `u: UserId` calls `UserId_toString(&u, arena)` automatically (the codegen looks the identifier's type up in StructRegistry and dispatches). Pointer-to-struct (`*UserId`) is handled too — no `&` injected, and the struct may come from an annotated binding, a struct literal, a field access, or a call (`const u = make_user()`, or `f"{make_user()}"` directly). Without `@derive(Show)` — and without a hand-written `fn UserId_toString(self: *UserId, arena: *Arena) -> string` — the interpolation is a typecheck error (`E_SHOW_REQUIRED`) naming the missing deriver.

**`Clone` is complete** (Phase K.4.1–K.4.4) — its clone is a value copy fully independent of the source, safe to outlive it across a different arena, for every field shape: nested struct values, pointer-to-Clone-struct fields, runtime pointer **cycles** (memo-threaded `__clone_m`; O(N) for an N-node graph), and the owning stdlib containers (`Vec`/`Result`/`Pool`/`HashMap`). Two **composition checks** reject the silent-shallow footgun at typecheck: a struct-VALUE field — or a `Vec`/`Result`/`Pool` **element** type — that does not derive `Clone`, and is none of std/'s owners (below), is a hard error (fix: add `Clone`, or make it a pointer if a shared alias is intended; pointer fields/elements are exempt). `Channel<T>` is intentionally shallow (it's an `i64` handle into a shared runtime endpoint — copying the handle is the correct CSP semantics). Clone and the `Channel<T>` copy are one copy discipline: both copy a member through the same rule and the same per-type `<T>__deep_clone`, so a union field, a container element and a channel payload of one type are copied one way. Full write-up: R17.

**A part the data says is dead is zero in the clone**: the value of a `Result`
that is not ok, a free `Pool` slot, an empty or removed `HashMap` slot, a union's
bytes outside the variant its tag names, when a variant's copy allocates (a union
of scalars is copied as its bits, and holds no pointer to keep). So a clone keeps no pointer into its
source's arena through one, and neither does what a `Channel` or a `spawn` copies.
Test: [`test/test_clone_dead_parts.blz`](../../test/test_clone_dead_parts.blz).

**A derived clone calls the `clone` of std/'s own owners** ([Ownership marks](#ownership-marks--owner-takesparam)): a
`StringBuilder`, a `Buffer`, a JSON value. A member that is `@owner(noclone)`, a
`BufWriter`, or one whose `_clone` the program wrote, is **`E_DERIVE_FIELD`**, inside a
container too: hold it by pointer, or write the outer struct's `_clone`.

**Nested struct-value fields recurse (A3):** Equal/Hash/Show call the field type's
own `_equal`/`_hash`/`_toString`, so that field type must **also** derive the same
trait — a composition check rejects it otherwise (like Clone's K.4.1). Pointer
fields stay shallow (identity). `@derive(Show)` builds its text in a StringBuilder, from
`std/string.blz` — in the prelude, so only a `std/` module (which has none) imports it, and
there a missing import is `E_NOT_IMPORTED`, exactly as for an f-string.

**Accepted field types are an allow-list.** `Equal`/`Hash`/`Show` accept a field
iff it is a **scalar** (`i8`…`u64`, `f32`/`f64`, `bool`, `char`), a **`string`**,
an **enum** (a C integer constant — `Show` renders its variant name), a
**pointer** (any pointee — Equal compares identity, Hash
reads nullness, Show renders `null` or `<*T>`), a **struct value whose type derives the same trait**, or — under
`Show` only — a **`Vec<E>`** of one of those. **Every other field type is a
typecheck error naming the field**, including a **union**-, **machine**- or
**resource**-typed field, and a type name the compilation unit never declares:

```blitz,fails
union Shape
    Circle(i64)
    Square(i64)
end

@derive(Show)
struct Card
    s: Shape        // ❌ 'Shape' is a union value, a C aggregate (tag + payload)
end                 //    that no deriver walks
```

Each of those is a C aggregate, so the deriver's `(i64)self->f` (Show/Hash) or
`a->f == b->f` (Equal) fallback is ill-formed on it — GCC answers with
"aggregate value used where an integer was expected", pointing at emitted C the
author never wrote. Stating the rule as an allow-list rather than a list of
broken kinds means a field type nobody anticipated fails **closed**, with a
diagnostic. Fix: store the aggregate behind a **pointer** (`s: *Shape`), keep a
scalar/string summary field alongside it, or drop the deriver and write
`fn Card_toString(self: *Card, arena: *Arena) -> string` by hand, matching on the
union inside. Regression: `test/test_derive_show_field_types.blz` (the whole
allow-list, positive) + `test_derive_rejects.blz` /
`test_derive_rejects.blz` / `test_derive_rejects.blz` /
`test_derive_rejects.blz`.

**Container fields under Equal/Hash/Show.** `@derive(Show)` renders exactly one
container: `Vec<E>`, as `[e1, e2]`, each element by the same per-field rules
(strings quoted, bools as `true`/`false`, a `Show`-deriving struct element via
its own `_toString`, a pointer element as `null` or `<*T>`). An element type outside the
allow-list above — a struct-value not deriving `Show`, a union/machine element, a
nested container element (`Vec<Vec<i64>>`) — is a **typecheck error** naming the
field. **Every other container field** —
`HashMap<K, V>`, `Pool<E>`, `Result<E>`, a generic user struct — is a typecheck
error under `Show`, and **every** container field is a typecheck error under
`Equal`/`Hash` (which walk no container at all). These derivers otherwise fall
through to a `(i64)` cast / `==` on the field, both ill-formed on a C aggregate,
so the rule is: it renders or it diagnoses, never broken C. Fix: drop the deriver
and write the function by hand, or replace the field with one the deriver handles.
Regression: `test/test_derive_show_container.blz` + the three
`test_derive_rejects.blz` files.

**v1 limitations:**
- Unknown deriver names are silently ignored in v1 (typechecker rejection planned for v2).

---

## 5. Control Flow

### If / Else / Elif

```blitz
const x: i64 = 1

if x > 0
    println("positive")
else
    println("non-positive")
end
```

### Elif (else-if chains)

`elif` is syntactic sugar for chained else-if conditions. A single `end` closes the entire chain.

```blitz
fn size_of(x: i64) -> string
    if x > 100
    return "big"
    elif x > 50
    return "medium"
    elif x > 10
    return "small"
    else
    return "tiny"
    end
end
```

This is equivalent to nested if/else blocks but avoids pyramidal indentation and multiple `end` keywords.

### For Loop (range)

```blitz
for i in 0 .. 10
    println(i)
end
```

> Note: range `0 .. n` is **exclusive** of n (iterates 0 to n-1).
>
> The iterator binding is **implicit-immutable per iteration** — do NOT write `for mut i in ...` or `for const i in ...` (Rust/Python priors). The parser catches both and emits a diagnostic suggesting the canonical form above. Writing to the binding inside the body (`i = 9`) is caught too, as **`E_ASSIGN_CONST`**; since there is no `for mut i` to switch to, its hint points at declaring a `mut` local — before the loop to carry state across iterations, inside the body to vary it within one.

**The bounds are evaluated once, before the first pass, left to right: the start, then the end.** The header says how many passes run, as read at entry — `end - start` when that is positive, none otherwise — so a range loop always ends: a body that changes what the end was computed from (`v.push(x)` in `for i in 0 .. v.length`, `n = n + 1` in `for i in 0 .. n`) does not move it, and a call in a bound runs once. The bounds are read before the loop variable exists, so a bound that names a binding of the same name reads that binding (`for i in 0 .. i` runs the outer `i` times). A body that SHRINKS a vector its end was read from (`v.pop()`, `v.clear()`, `v.truncate(k)`) still runs the entry count of passes, and a `v[i]` past the new length stops at that line (§31). A walk that must follow a bound that changes during it is a `loop` that tests the bound on every pass:

```blitz
mut v: Vec<i64> = Vec.new(ambient, 4)
v.push(1)
mut i: i64 = 0
loop
    if i >= v.length break end
    if v[i] < 4 v.push(v[i] + 1) end
    i = i + 1
end
```

### Loop (infinite with break)

```blitz
mut condition: bool = false

loop
    if condition
        break
    end
    // continue is also supported
end
```

`break` and `continue` leave the innermost loop around them in the same body — a
function's, a `test` block's, a closure's or a task's. With no loop there, either
one is **`E_LOOP_EXIT`**.

### A statement that can never run is refused

A statement after one that always leaves its block is **`E_UNREACHABLE`**,
naming the exit it follows. The statements that always leave are `return`,
`break`, `continue` and `exit(n)`; a call, as a statement of its own, of a
function that never returns; an `if`/`else` or a `match` every path of which
leaves; a `loop` with no `break` of its own (one inside a nested loop leaves only
that loop); and a `with` block whose body leaves.
So a defensive last `return` after a `loop` or a `match` that already returns
on every path is not written: E_MISSING_RETURN reads the same answer, and is
satisfied.

```blitz,fails
fn first_over(k: i64) -> i64
    mut i: i64 = k
    loop
        if i > 10 return i end
        i = i + 3
    end
    return -1        // ❌ "it follows a `loop` with no `break`"
end
```

**A function never returns** when it holds no `return` and no `?`, and each of its
paths ends in `exit(n)`, in a `loop` with no `break`, or in a call of another such
function. Nothing is written for it: the compiler reads the body.

```blitz
fn die(msg: string)
    eprintln(msg)
    exit(2)
end

fn first(v: Vec<i64>) -> i64
    if v.length > 0 return v[0] end
    die("nothing to read")          // no `return` is owed after it
end
```

The judgment never claims more than it knows, and asks for a `return` where it knows
less: a function whose path ends in a dotted call on a value (`x.stop()`), a dotted call
in a generic one, and two functions that only call each other are read as ones that may return.
Where the call's value is used, its signature is believed, and the statement after it is
accepted: `serve(&a)?`, `_ = serve(&a)`, `const n = area()`. A function that says `-> i64` or
`-> Result<void>` promises that it can come back, and a body that doesn't yet, a stub that
prints "not written yet" and exits, changes nothing in what its callers may write.

What such a program has to clean up is written before the call, in a `defer`. It runs whenever
the block is left, and a program that ends there needs none:

```blitz
fn serve(a: *Arena)
    loop
        println("on".concat(a, "!"))
    end
end

fn main()
    mut a: Arena = Arena.new(4096)
    defer a.destroy()               // `a.destroy()` after the call is E_UNREACHABLE
    serve(&a)
end
```

A closure parameter named `exit` is an ordinary call. A `match` that lacks an arm is reported for
that alone (`E_MATCH_EXHAUSTIVE`), not for the `return` written after it. A function
that was refused itself says nothing of the statements after its calls until it is mended. An arm after an unguarded `case _` is the same
mistake inside a `match`, and is `E_ARM_UNREACHABLE`.

### `defer`

Schedules an expression to run when the **enclosing block** exits (block-scoped, Zig/Odin semantics — A6). A `defer` at function top level fires at function exit. Multiple defers fire in LIFO order — last declared, first to run. A deferred call that returns a `Result` is consumed as a statement call's is: `defer f.close()?` propagates its Error at the exit it fires on (the defers registered before it run first; an Error already leaving wins), `defer _ = f.close()` discards it on purpose, and a bare `defer f.close()` is `E_UNUSED_RESULT`. A `?` nested inside the deferred expression is `E_DEFER_EXIT`.

```blitz
allow fs path("out/*")               // a program that writes says where (E_GRANT_REQUIRED)

enum TextError
    Empty
end

fn process(arena: *Arena, f: File, text: string) -> Result<i64>
    defer f.close()?                 // function top level → runs at every exit below
    if text.length == 0 return Error(TextError.Empty, "nothing to write") end
    f.writeStr(arena, text)?
    return Ok(text.length)      // f.close() runs before the return
end

// Block scoping: per-iteration cleanup is direct (no Go-style accumulation)
const paths: Vec<string> = "out/a.txt out/b.txt".split(arena, " ")
for i in 0 .. paths.length
    const f: File = File.openWrite(arena, paths[i])?
    defer f.close()?                 // fires at the end of THIS iteration
end
```

Exit points that fire defers (each fires exactly the defers whose block the exit crosses):

| Exit | Fires |
|------|-------|
| block fall-through `end` | the block's own defers |
| `break` / `continue` | defers registered since the innermost loop's entry |
| explicit `return` | all pending defers in the function |
| `?` propagation (L.1.0.1) | all pending defers in the function |
| `?` in `main()` before `exit(1)` (L.1.0.2) | all pending defers |
| `exit(n)` | none, and no cleanup registered on an arena |

Codegen keeps one defer stack per function: `CodeGen_visit_block` records the count at block entry and inlines+pops the block's slice (LIFO) at the block's end; `return`/`?` inline the whole live stack and `break`/`continue` inline the loop slice, branch-locally without popping.

Interaction with `with arena` (A6 lifted both v1 rejections):
- `defer` inside a `with arena` body fires at the body's end, **before** the block arena's destroy (LIFO — the destroy was registered at block entry).
- `break`/`continue` crossing a `with arena` block run the arena cleanup on the jump path.

### Pattern bindings: `if const` / `if mut` / `while const` / `while mut`

Bind-and-branch in one statement when you only care about a single tagged-union variant or `Result<T>` arm. Desugars at parse time to a `match` with a wildcard fallback — verifier sees the lowered form, no new checks needed.

```blitz
fn parse_int(s: string) -> Result<i64>
    return s.toInt()
end

const input: string = "42"

// Single-arm Result handling — much cleaner than a 4-line match
if const Ok(value) = parse_int(input)
    println(value * 2)
else
    println("invalid")
end

// Mutable binding when you want to modify the unwrapped value locally
if mut Ok(n) = parse_int(input)
    n = n + 1
    println(n)
end

```

The `else` branch is optional (defaults to no-op), but for a pattern that names a kind of Error: what it leaves is read by an `else` or by another read of the Result, or it is `E_UNUSED_RESULT` (IDIOMS "`Result<T>` consumption"). `elif` chains are supported. `const` makes the binding immutable; `mut` makes it mutable inside the block.

---

## 6. Result Types

Result types use `Ok` / `Error` patterns — no exceptions.

```blitz
fn divide(a: i64, b: i64) -> Result<i64>
    if b == 0
        return Error(NumberError.DivisionByZero, "Division by zero")
    end
    return Ok(a / b)
end

// Note: a function with no return type that uses `?` auto-returns Result<void>
// — see docs/ai/skills/03_errors_as_values.md (Automagic Void).

// Handling with `?` (Error Propagation)
mut res = divide(10, 2)?   // unwraps the value or returns the error up the chain

// Inspecting both branches — `match` is the CANONICAL form. The arms bind
// the unwrapped value / error directly, so it reads like the Ok/Error
// constructors that produced the value (no `.value` / `.error` field access).
match divide(10, 2)
    case Ok(v)      => println(v)
    case Error(msg) => println(msg)
end
```

An Error is a **kind**, the member of an `enum`, and a text. A function's
own return type may name the kinds it fails with, and an arm the kinds it takes:

```blitz
enum DivKind
    ByZero
    Negative
end

fn halve(n: i64) -> Result<i64, DivKind>
    if n == 0 return Error(DivKind.ByZero) end                 // text: "DivKind.ByZero"
    if n < 0 return Error(DivKind.Negative, "below zero") end
    return Ok(n / 2)
end

match halve(-4)
    case Ok(v)                      => println(v)
    case Error(DivKind.ByZero)      => println("zero")
    case Error(DivKind.Negative, e) => println(e)              // the second name binds the failure
    case Error(e)                   => println(e)              // any other: required
end
```

| Form | Meaning |
|---|---|
| `Error(kind)`, `Error(kind, text)` | `kind` is any expression of an enum's type; its text is its name when none is written |
| `Error(e)`, `Error(e, text)` | `e` is the failure an arm bound: the same kind |
| `case Error(E.M)`, `case Error(E)`, `case Error(E.M \| F)` | an Error of that kind, of any kind of `E`, of one of several; `, e` after them binds the failure |
| `Result<T, E1 \| E2.M>` | every kind of `E1`, and the one kind `E2.M`; on a function's own return type, and nowhere else |

A text alone, `Error("…")`, is **`E_ERROR_KIND`**.
IDIOMS "Result construction" and "`Result<T>` consumption" have the rules and codes.

`case Ok(v) =>` binds the unwrapped success value (`T`); `case Error(msg) =>`
binds the failure, a string wherever one goes. The arms compose with everything `match` already
supports — see §6.1 below. The bare `if r.ok println(r.value) end` form
stays valid as a **one-branch boolean shorthand** (act on success, ignore the
error); reach for `match` the moment the error branch also does work.

`r.ok`, `r.value` and `r.error` are **read, never written**, in every file: a
store to one, `&r.ok`, `&r.error`, or `&r.value` anywhere but as the argument of
a function that only reads through it is
**`E_READONLY_FIELD`**, as a write through what a function hands back of it is, and a literal
`Result<T> { … }` is **`E_UNION_LITERAL`**. Assign a whole Result
(`r = Error(TaskError.Late)`); IDIOMS "Result construction" has the forms.

The mangled names (`Result_i64`, `Ok_i64`, `Error_i64`, …) are the C spellings
codegen emits; in Blitz source they are **`E_MANGLED_NAME`** — write
`Result<i64>`, `Ok(x)` — which builds the Result its slot declares (a
parameter, an annotated binding, a field, a `return`), else the enclosing
function's — or `Ok<i64>(x)` where neither declares one.

**`Result<T>` is must-use — `E_UNUSED_RESULT`.** An expression whose value is a
`Result<T>` may not be left in **statement position**, whatever kind it is: a
call, a pipeline that ends in one (`2 |> num()`), a closure's call, a `?` whose
value is a Result itself, `checked(e)`, an `Error(…)` without its `return`.
The compiler rejects it and names what consumes it. A pipeline is consumed
whole, in parentheses: `(2 |> num())?`. Dropping the
value is the one shape where errors-as-values collapses in silence: nothing is
reported, and a later `.value` read on the discarded `Error` yields `0` as if
the call had succeeded.

```blitz,fails
fn divide(a: i64, b: i64) -> Result<i64>
    if b == 0 return Error(NumberError.DivisionByZero, "divide by zero") end
    return Ok(a / b)
end

fn main()
    divide(10, 0)                    // ❌ E_UNUSED_RESULT
end
```

```blitz
fn divide(a: i64, b: i64) -> Result<i64>
    if b == 0 return Error(NumberError.DivisionByZero, "divide by zero") end
    return Ok(a / b)
end

fn ok_propagate() -> Result<i64>
    const v = divide(10, 0)?         // ✅ propagate
    return Ok(v)
end

fn ok_default() -> i64
    return divide(10, 0) ?? 0 - 1    // ✅ substitute
end

fn ok_match() -> string
    mut r: Result<i64> = divide(10, 0)
    match r                          // ✅ inspect both arms
        case Ok(v)      => return "ok"
        case Error(msg) => return msg
    end
end
```

Binding the value (`const r = divide(10, 2)`) also satisfies the rule **when
the binding is read** — the one-branch `if r.ok …` shorthand is unaffected.

**A bound Result nothing reads is `E_UNUSED_RESULT` too, and `_ = f()` is the
one spelling that discards a Result on purpose.** Must-use means consumed, and
a binding that is never read consumes nothing. The rule is the binding's own:
a `const`/`mut` declaration (a destructured field included) or a `match` arm's
binding whose type is a Result — `Result<void>` like any `Result<T>` — and whose
name is never read as a value in its scope. Assigning to it is a write, not a
read.

Each write is asked too: a Result that a call gave and that no path reads before its name is
written again, or ends, is `E_UNUSED_RESULT` at the write, with the line that drops it. A call
that was handed something with a Result in it is not asked, for what it gives can be a copy
(IDIOMS "`Result<T>` consumption").

```blitz,fails
fn save(n: i64) -> Result<void>
    if n > 2 return Error(NumberError.OutOfRange, "too many") end
    return Ok()
end

fn main() -> i64
    mut r = save(5)                  // ❌ E_UNUSED_RESULT: line 8 writes over it
    r = save(1)
    if r.ok return 0 end
    return 1
end
```

```blitz,fails
fn divide(a: i64, b: i64) -> Result<i64>
    if b == 0 return Error(NumberError.DivisionByZero, "divide by zero") end
    return Ok(a / b)
end

fn main()
    const r = divide(10, 0)          // ❌ E_UNUSED_RESULT: bound, never read
    println("done")
end
```

```blitz
fn divide(a: i64, b: i64) -> Result<i64>
    if b == 0 return Error(NumberError.DivisionByZero, "divide by zero") end
    return Ok(a / b)
end

fn main()
    _ = divide(10, 0)                // ✅ discarded on purpose; evaluated once
    const r = divide(10, 2)
    if r.ok println(r.value) end     // ✅ bound and read
end
```

`_` binds nothing, as in `case _`. `_ = e` requires `e` to be a Result, or to hold
one: on any other value it is **`E_DISCARD_TYPE`** — a call that returns no Result
already stands bare, so `_ =` there would be a second spelling of the same statement.

**A value that holds a Result is must-use as the Result is.** A statement that drops a
`Vec<Result<void>>` (`v.map(save)`), a struct with a `Result` field, or either in another
to any depth, is `E_UNUSED_RESULT`, and so is a binding of one that nothing reads. The line is at
what the statement is handed: `jobs.removeAt(0)` hands the element back, so it is read or
dropped with `_ =`. In a template `_ = e` stands for an `e` whose type has a type parameter in it
(`T`, `Vec<T>`). A write is no read, so a container that is only written to is told, where the binding
is the only place that holds its elements.
Not asked: a drop that hands nothing back or reads another part (`clear`, `truncate`, an element
that is overwritten, a binding of which only `s.n` is read, a destructure that leaves the field out),
and a container written to through a field, a second index or an index that reads it
(`b.v[0] = e`, `w[0][0] = e`, `v[v.length - 1] = e`), or made by `collect()` or a clone.

**`Result<void>` is must-use when its Error can report more than an allocation
budget.** There is no value to drop, but there can be a failure: what the callee
can fail with is its set of kinds (IDIOMS "Result construction"), and a statement
may drop the call exactly where nothing but std/'s `LimitError.ArenaBudget` is in
it. So `m.set(k, v)` / `m.remove(k)` on an absent key, a stale
`PoolKey` to `p.set`/`p.remove`, and your own validator are all
`E_UNUSED_RESULT` as bare statements — and so is a function written with **no
return type**, which is emitted as a `Result<void>`, when it builds an
`Error(...)` or passes one on. A failure whose kinds nothing says counts as one. The
diagnostic names the failure and the way it comes (``it can be `K.B`, which comes from
`load`, an Error at app.blz:12``). A command whose
only Error is that one, an arena budget the program opted into — `v.push(x)`,
`m.insert(k, v)`, `s.insert(x)` — keeps the bare spelling. A `require` is not a
witness: a false one stops the program at the call (§11.5), so a command whose
only failure was a precondition — `v.truncate(n)`, `v.swap(i, j)`,
`v.insertAt(i, x)` — is called bare too. A closure's `Result<void>` is always
must-use: its Error is whatever the caller's function returns, and no declaration
says what that can be. At a call that is handed a function, that function's set is part of the call's:
`give(3, calm)` stands bare where `calm` can't fail, and `give(3, bad)` doesn't.

```blitz,fails
enum InputError
    Negative
end

fn validate(n: i64) -> Result<void>
    if n < 0 return Error(InputError.Negative, "negative") end
    return Ok()
end

fn main()
    mut m: HashMap<string, i64> = HashMap.new(ambient, 8)
    m.insert("a", 1)                 // ✅ budget-only: bare is canonical
    m.set("b", 2)                    // ❌ E_UNUSED_RESULT: "b" is absent
    validate(-1)                  // ❌ E_UNUSED_RESULT
end
```

Three shapes are **checked** by the rule above too, read off what they declare:

- **Machine events** — `t.go()` returns `Result<void>`, and its state guard
  returns an Error when the machine is in a state the arm does not list: a
  failure about the caller's own state, reachable whenever input drives the
  machine, and reported by nothing but that Error (the verifier proves which
  states are REACHABLE, not that a given call fires from one its arm takes). So
  a bare `t.go()` is `E_UNUSED_RESULT`, its witness naming the arm and the
  states it refuses; `t.go()?` propagates, a binding branches on `.ok`. An arm
  whose sources are every state of its machine can never refuse, and is called
  bare. An event is registered with the signature of the C function emitted for
  it — `<Machine>*` receiver, then the arm's parameters — so `E_ARITY` and
  `E_ARG_TYPE` see it too (the prefix form without its `&`).
  An event's own `require` clauses stop the program (§11.5), like any contract.

- **Generic callees** — a generic call arrives mangled (`HashMap_string_i64_get`),
  and the checker resolves it back to its template to read the template's return
  and failures: a discarded `m.get(k)` is `E_UNUSED_RESULT`, while the
  budget-only `v.push(x)` stays bare.
- **Functions with no declared return type** — each is emitted as a
  `Result<void>`, so a `require` it declares or a `?` in its body makes its bare
  call must-use, exactly like a declared `-> Result<void>` command.

The three assert intrinsics (`assert`, `assertEq`, `assertNe`) have no `fn`
declaration, so they are registered by hand — with the `Result<void>` return
they really have and what their Error reports — precisely so the rule *does*
catch them: `assertEq(a, b)` without the trailing `?` discards the failure and
makes the test pass unconditionally.

### 6.1 `match` on `Result<T>` — canonical inspect form

`Result<T>` is the one built-in that matches with **unqualified** `Ok` / `Error`
(user unions require the fully-qualified `Union_Variant` — see §10). `Ok` and
`Error` together are **exhaustive**, so no `case _ =>` is required.

```blitz
fn parse_int(s: string) -> Result<i64>
    return s.toInt()
end

fn divide(a: i64, b: i64) -> Result<i64>
    if b == 0 return Error(NumberError.DivisionByZero, "divide by zero") end
    return Ok(a / b)
end

fn read_number(s: string) -> i64
    // Bindings — Ok(v) → the value, Error(msg) → the error string
    match parse_int(s)
        case Ok(n)      => return n
        case Error(msg) => return -1
    end
end

fn describe(a: i64, b: i64) -> string
    // Guard clauses — `if <bool>` after the pattern; the binding is in guard scope
    match divide(a, b)
        case Ok(v) if v > 100 => return "big"
        case Ok(v)            => return "small"
        case Error(msg)       => return "failed"
    end
end

fn tag_only(a: i64, b: i64) -> string
    // Tag-only arms — omit the binding when you don't need the payload
    match divide(a, b)
        case Ok    => return "ok"
        case Error => return "failed"
    end
end

fn wildcard(a: i64, b: i64) -> string
    // Wildcard — `_` after a single Ok arm collapses the error branch
    match divide(a, b)
        case Ok(v) => return "got value"
        case _     => return "no value"
    end
end
```

The `Ok` binding's type is the `T` of `Result<T>` (so f-strings inside the arm
dispatch correctly — `f"got {v}"` for `v: i64` emits `String_fromInt`); the
`Error` binding is the failure, a `string` wherever one goes.

**Rejected at typecheck** — a foreign/misspelled variant gets a hint, not broken C:

```blitz,fails
match r
    case Ok(v)    => return v
    case Err(msg) => return -1   // ❌ "Blitz spells it `Error`, not `Err`."
end
```

**v1 limitation:** the typechecker's arm validation + exhaustiveness check key
off the **declared** scrutinee type, so annotate when the Result-ness can't be
inferred from the RHS (`mut r: Result<i64> = ...`). Un-annotated
`const r = fn(...)` still **lowers** correctly (codegen detects the Result via
the function-return registry) — it just skips the compile-time arm checks.

### Coalescing with `??`

The `??` operator unwraps a `Result<T>` and substitutes a default on the `Error` arm — the natural companion to `?` (which propagates instead of defaulting).

```blitz
fn parse_int(s: string) -> Result<i64>
    return s.toInt()
end

enum UserError
    Unknown
end

fn lookup_user(id: i64) -> Result<string>
    return Error(UserError.Unknown, "no such user")
end

const env_var: string = "8080"
const id: i64 = 7

const port: i64 = parse_int(env_var) ?? 8080         // default on parse failure
const name: string = lookup_user(id) ?? "anonymous"  // works for Result<string>
```

`??` is **right-associative**: `a ?? b ?? c` means `a ?? (b ?? c)`, so a fallback chain yields its first link that is present, and evaluates each link only when every link to its left was missing:

```blitz
enum ConfigError
    Unset
end

fn from_env() -> Result<i64>
    return Error(ConfigError.Unset, "unset")
end

fn from_file() -> Result<i64>
    return Ok(8080)
end

const port: i64 = from_env() ?? from_file() ?? 80   // 8080 — `from_env() ?? (from_file() ?? 80)`
```

Every link but the last is a left side that may be missing — a Result or a pointer, in any mix — and the last is the value the chain falls back to. Each `??` asks only its own left side whether it is missing, by that side's kind (an `Error` for a Result, `null` for a pointer), so an `Ok` whose payload is a null pointer is present and the chain stops there. It lives at the same precedence as `or`. Mixing the two without parentheses is a syntax error (**`E_COALESCE_MIX`**) — `a or b ?? c` must be written `(a or b) ?? c` or `a or (b ?? c)`. `??` also works on nullable pointers (see §8).

Both sides of `??` are the ONE value the expression yields, so the default has
the payload's type (the pointee's, for a pointer): `parse_int(s) ?? "none"` is
**`E_COALESCE_TYPE`**. A default is a value in a slot, so one with no type is
**`E_TYPE_UNRESOLVED`** ("A value with no type fills no slot").

`?` returns the error from the ENCLOSING function, so it is legal only where
that function returns a Result: a `-> Result<T>` function, a function with no
declared return type (an implicit `Result<void>`), `main` (a failing `?` exits
1), a `test` block, or a closure declared `-> Result<T>`. Anywhere else it is
**`E_TRY_CTX`**:

```blitz,fails
fn parse_or(s: string) -> Result<i64>
    return s.toInt()
end

fn doubled(s: string) -> i64
    return parse_or(s)? * 2        // ❌ E_TRY_CTX — declare `-> Result<i64>`, or use `??`
end
```

The constructors are checked like the calls they are: `Ok(x)`'s argument must
fit the Result's payload, `Error(k, text)`'s must be a kind and a `string`, and a variant
constructor's must fit its declared payload — `Ok(2.5)` in a `-> Result<i64>`
function is **`E_ARG_TYPE`**, never a silent truncation. In a function with no
declared return type, `return <value>` has nowhere to go and is
**`E_RETURN_VALUE`**; so is a bare `return` in one that declares a value (`-> i64`,
`-> Result<i64>`, `fn main() -> i64`). `-> Result<void>` takes a bare one, as no
type does.

---

## 7. Pointers

```blitz
mut x: i64 = 10
mut px: *i64 = &x     // address-of a place, or of a struct literal; any other value
                      // has no address: E_ADDR_OF_CALL, E_ADDR_OF_VALUE

raw(px[0]) = 99       // dereference and write — a raw subscript, so `raw(...)`
println(raw(px[0]))   // dereference and read

// Struct pointer → use ->
mut p = Point { x: 1, y: 2 }
mut pp: *Point = &p
pp.x = 5
```

The address that a call takes by itself, of a receiver or a piped value, is asked the
same where the method writes through it and answers nothing: `lst(&b).push(1)`,
`q?.list.push(1)` and `(m.get(k)?).push(1)` write a copy that nothing holds, and are
`E_ADDR_OF_VALUE`. Call the method where the value is (`b.list.push(1)`,
`(m.ref(k)?).push(1)`), or bind the copy. It is refused where the value is shown to be a
copy of one that stays: a part read through `?.`, or what a function answers that returns a
field or an element of what it is handed. Any method may be called on a value made there
(`Rng.new(7).next()`), moved out (`(st.pop()?).run()`) or copied in words (`c.copy()`).

A slot declared `*Arena` takes an `Arena` written without the `&`, by its address, so
only a place fills it: an arena nothing holds, a call's result, is `E_ADDR_OF_CALL` as
`&` of it is. Bind it first (`mut a = Arena.new(64)`, `defer a.destroy()`).

A struct literal whose address is taken (`&Point { x: 1, y: 2 }`) lives to the end
of the statement it is written in — a `return`, a `defer`'s call and a contract
clause are statements, and an `if`, a `for` or a `match` ends at its `end` —
whatever the statement does with the address in between. It is evaluated where it
is written, in the order of the operands around it, and once each time that place
runs. To keep it longer, bind the value and take the binding's address:

```blitz
struct Point
    x: i64
    y: i64
end

enum PointError
    Negative
end

fn checked_point(p: *Point) -> Result<*Point>
    if p.x < 0 return Error(PointError.Negative, "negative x") end
    return Ok(p)
end

fn sum(p: *Point) -> i64
    return p.x + p.y
end

fn main()
    println(sum(checked_point(&Point { x: 1, y: 2 })?))   // the literal is alive in `sum`
    const kept = Point { x: 3, y: 4 }
    const p: *Point = &kept                               // alive to the end of the block
    println(sum(p))
end
```

---

## 8. Null

```blitz
mut px: *i64 = null
if px == null
    println("no data")
end
```

### Optional chaining `?.`

Walk a chain of nullable pointer fields safely — if any intermediate pointer is `null`, the whole chain short-circuits to `null`/zero instead of segfaulting.

```blitz
struct Address
    zip: string
end

struct User
    address: *Address
end

mut user: *User = null

// Without ?.  — pyramid of null guards
mut zip: string = ""
if user != null
    if user.address != null
        zip = user.address.zip
    end
end

// With ?.
const zip_short = user?.address?.zip
```

Pairs naturally with `??` for defaulting:

```blitz
struct Address
    zip: string
end

struct User
    address: *Address
end

mut user: *User = null

const zip_or = user?.address?.zip ?? "unknown"
```

`?.` only operates on pointer-typed receivers (Blitz's null domain is the FFI boundary). It does NOT short-circuit on `Error` variants of `Result<T>` — that's what `?` (propagate) and `??` (default) are for. Method calls on `?.` (e.g. `x?.foo()`) are rejected — use a guarded `if x != null` for that case.

### Diagnostics

**T050 — `?.` needs a nullable pointer receiver.** Every non-pointer receiver is reported in Blitz, never as GCC noise naming the emitted C. The message splits by receiver, because the fixes differ:

| Receiver | Diagnostic says | Fix |
|---|---|---|
| `Result<T>` | `…but this one is 'Result'. \`?.\` chains through null pointers; it does not unwrap a Result.` | bind first — `const u = get_user()?` on its own line, then `u.id` |
| struct value (`u: User`) | `…but this one is 'User', a value that can never be null.` | use a plain `.` — `u.address` |

Silent when the receiver type does not resolve, the usual `TC_resolve_expr_type` contract — an unresolved type can only ever cost a missed error, never a false one. A `**T` or deeper receiver on `?.` is rejected with **`E_FIELD_DEREF`**, naming `(*pp)?.<field>` (the same one-pointer-level rule plain `.` follows). Fixtures: [`test/test_optional_rejects.blz`](../../test/test_optional_rejects.blz), [`test/test_ptrptr_field_rejects.blz`](../../test/test_ptrptr_field_rejects.blz).

**`?` cannot be chained onto (parse error).** `get_user()? .name` — a space apart from `?.`, so the lexer emits `?` then `.` — is not a chain: a single space must not decide between two different behaviours. Rejected at parse, in every chaining position (`.`, `->`, `?.`, `[`):

```
`?` unwraps a Result and cannot be chained onto. Bind the value first:
`const u = <call>?` on its own line, then `u.<field>`.
```

Bind first instead. Note `?` unwraps `Result<User>` to a **`User` value**, not a `*User`, so the following access is `.` — `?.` reappears only where a *field* is a pointer (`u.address?.zip`). Fixture: [`test/test_syntax_rejects.blz`](../../test/test_syntax_rejects.blz).

**Why not admit `get_user()?.name` instead** (propagate-then-access, the Rust prior)? It is the one form that would make `?.` early-return from the function on one receiver type and not on another, dependent on a type not visible at the call site. Today the rule an auditor applies needs no type knowledge: **`?` alone is the only glyph that can exit the function; `?` glued to anything (`??`, `?.`) never exits.** The cost of admitting it is that invariant; the benefit is one saved line in the narrow case where exactly one field is wanted — and the binding it replaces gives the value a name. See the `??` entry for the contrast: `??` *is* multi-receiver, and that is fine precisely because it does the same thing on every one of them.

---

## 9. Enums

```blitz
enum Color
    Red
    Green
    Blue
end

mut c: Color = Color.Red
```

Enums compile to integer constants in C. A member is written `Color.Red`, like
every name that belongs to a type (§10.1), and the variable's type is the enum
name. Compare with `==` / `!=`, or `match` — exhaustively, like a union:

```blitz
enum Color
    Red
    Green
    Blue
end

fn name(c: Color) -> string
    match c
        case Color.Red   => return "red"
        case Color.Green => return "green"
        case Color.Blue  => return "blue"
    end
end
```

The underscore spelling `Color_Red` is the emitted C name, not Blitz: it is
**`E_MEMBER_SPELLING`**, naming `Color.Red`. A member the enum does not declare
(`Color.Nope`) is **`E_UNKNOWN_MEMBER`**.

An enum flows into an integer's slot and compares with an integer. The other way, a constant
that is no member's value is **`E_INT_CONVERT`** in every slot of the enum's type, a template's `T`
among them. `checked(n)`, a Result, compares an integer with the members and is
an Error where it is none of them: an integer that nothing asked still flows in, and line 0.14
refuses it (#2055).

```blitz
enum Volume
    Low
    High
end

fn volume_of(n: i64) -> Volume
    return checked(n) ?? Volume.Low
end
```

---

## 10. Tagged Unions

```blitz
union Shape
    Circle(f64)      // payload: f64 radius
    Rect(i64)        // payload: i64 width
    Point            // no payload
end
```

### 10.1 One spelling for a type's members — `Type.Member`

A name that belongs to a type is written `Type.Member` in every position — value,
constructor, pattern and comparison — whether it is an enum member (`Color.Red`),
a union variant (`Shape.Circle`), a machine state (`Door.Open`), a static function
(`String.fromInt`) or a constructor (`Vec.new`). The underscore joins the two only
in the emitted C (`Shape_Circle`). `X.y` is a type's member exactly when `X` names
no value; a local, parameter or top-level const named `X` is a receiver instead
(§30).

### Instantiation

A variant with a payload is constructed by calling it; a variant with none is a
value, written bare. The constructor sets the tag and the payload in one
expression — the only way to build a union value.

```blitz
union Shape
    Circle(f64)
    Rect(i64)
    Point
end

mut s: Shape = Shape.Circle(3.14)
const sp: Shape = Shape.Point
s = Shape.Rect(4)              // a union changes variant by a whole new value
```

### Match

```blitz
union Shape
    Circle(f64)
    Rect(i64)
    Point
end

mut s: Shape = Shape.Circle(1.5)

match s
    case Shape.Circle(r) =>
        // r is f64
        println(r)
    case Shape.Rect(w) =>
        println(w)
    case Shape.Point =>
        println("origin")
end
```

> Match on tagged unions is **exhaustive** — the compiler errors if a variant is missing.
>
> Case patterns must be **fully qualified** `<Union>.<Variant>` (e.g. `Shape.Circle`, not bare `Circle`). The Rust prior `case Circle(r) =>` fails at typecheck with a hint that names the exact qualified form derived from the scrutinee's type — `case Shape.Circle(...)`. The `case` keyword and `=>` arrow are both required; `case Circle(r): body` (Pascal prior) does not parse.
>
> **Exception:** the built-in `Result<T>` matches with **unqualified** `Ok` / `Error` (not `Result.Ok`) — see §6.1. It's the one type where the bare-variant form is canonical, because `Result` is a struct (`.ok`/`.value`/`.error`), not a tagged union.

### Variant constructors, and the tag

```blitz
union Shape
    Circle(i64)
    Square(i64)
end

union Verdict
    Pass
    Skip
end

const c = Shape.Circle(5)     // payload variant constructor
const p = Verdict.Pass        // no-payload variant: the bare name is the value

if p.tag == Verdict.Pass println("pass") end    // compared with `.tag`: the tag
if c.tag != Shape.Square println("round") end
```

A bare `Verdict.Pass` means the constructor or the tag by the type it is
**expected** to have. The tag's type is an integer, and a comparison with a
union's `.tag` — `==`, `!=`, `assertEq`, `assertNe` — is the one place an
integer is expected of it; there it is the tag. Everywhere else (a binding,
annotated or not, an argument, a return, a field, a `match` scrutinee) it is a
value of the union. So a tag is asked for, never bound by accident:
`const t: i64 = Verdict.Pass` is a type error — keep `p.tag` instead.

Checked against the declaration:

| Written | Diagnostic |
|---|---|
| `Shape.Circle(1, 2)`, `Shape.Circle()` | **`E_ARITY`** — a payload variant takes exactly one argument |
| `Shape.Circle` as a value (outside a tag comparison) | **`E_VARIANT_PAYLOAD`** — it has no value without its payload |
| `Verdict.Pass()` | **`E_VARIANT_PAYLOAD`** — a no-payload variant is not called |
| `One(i64)` and `One(string)` in one union | **`E_DUP_MEMBER`** — a variant is reached by its name alone |
| `case Verdict.Pass(x)` | **`E_PAYLOAD_BINDING`** — a variant with no payload has nothing to bind; write `case Verdict.Pass =>` |
| `Shape.Nope`, `case Shape.Nope(r)` | **`E_UNKNOWN_MEMBER`**, listing the declared variants |
| `Shape_Circle(5)`, `Verdict_Pass_()`, `s.tag == Shape_Circle`, `case Shape_Circle(r)` | **`E_MEMBER_SPELLING`** — the flat name is the C name; write the dot form |
| `Shape { tag: Shape.Circle }`, `s.tag = …`, `s.payload.Circle = …` | **`E_UNION_LITERAL`** — a union is built by its constructor; reading `.tag` stays legal, and reading `.payload` is `E_UNION_PAYLOAD` |
| `fn Shape_Circle(…)` beside the variant `Shape.Circle` | **`E_DUP_MEMBER`** — a type's members and its `Type_name` functions share one namespace; so do two types' members (`A.B_C` beside `A_B.C`) |

**A payload is read through a pattern — `E_UNION_PAYLOAD`.** `u.payload.<Variant>`
reads the union's bytes as that variant's type whatever its tag says, so an
integer read as a string is a wild pointer. It is refused through a value, a
pointer, a field, an element or an instance's `T`, behind a test of the tag too:
`match` and `if const` make that test and the read in one form.

```blitz,fails
union Reading
    Text(string)
    Num(i64)
end

fn show(r: Reading)
    println(r.payload.Text)          // ❌ E_UNION_PAYLOAD — r may be a Num
end
```

```blitz
union Reading
    Text(string)
    Num(i64)
end

fn show(r: *Reading)
    if const Reading.Text(t) = *r
        println(t)
    end
end
```

Tests: [`test/test_union_payload_rejects.blz`](../../test/test_union_payload_rejects.blz),
[`test/test_union_payload_types_ok.blz`](../../test/test_union_payload_types_ok.blz).

Implementation: the typechecker resolves each `Type.Member` into the flat shape
the compiler has always lowered, and codegen emits a C preprocessor macro per
variant after the typedef. `Shape.Circle(v)` becomes `Shape_Circle(v)`, which
expands to `((Shape){ .tag = Shape_Circle, .payload.Circle = (v) })` — the bare
`Shape_Circle` inside (no parens) is the enum constant, not the macro
recursively; `Verdict.Pass` becomes `Verdict_Pass_()` as a value and
`Verdict_Pass` as a tag. No new C: the spelling is the only change.

### Extended patterns

Five additional pattern shapes beyond union variants. All compose with each other and with `case _`.

```blitz
union Figure
    Circle(i64)
    Square(i64)
    Label(string)
end

union Verdict
    Pass
    Skip
    Fail
end

union Parsed
    Number(i64)
    Word(string)
end

struct Point
    x: i64
    y: i64
end

struct Outer
    inner: Point
    tag: i64
end

const status: i64 = 200
const verb: string = "GET"
const flag: bool = true
const code: i64 = 301
const fig: Figure = Figure.Circle(2)
const v: Verdict = Verdict.Pass
const parsed: Parsed = Parsed.Number(5)
const pt: Point = Point { x: 0, y: 0 }
const o: Outer = Outer { inner: pt, tag: 1 }

// Literal patterns — i64 / string / bool scrutinees
match status case 200 => println("ok") case 404 => println("not_found") case _ => println("other") end
match verb   case "GET" => println("read") case "POST" => println("write") case _ => println("other") end
match flag   case true => println("y") case false => println("n") end

// Or-patterns — `<pat> | <pat> | ...`
match code case 301 | 302 | 307 | 308 => println("redirect") case _ => println("other") end
match v    case Verdict.Pass | Verdict.Skip => println("y") case Verdict.Fail => println("n") end

// Or-patterns WITH payload bindings (A1b) — one binding, same name in every
// alternative, equal payload types (typechecked); sources from the matched variant
match fig
    case Figure.Circle(n) | Figure.Square(n) => println(n * 2)
    case Figure.Label(t)                     => println(t)
end

// Range patterns — inclusive, i64 only, `..=` (not `..` — exclusive is for-loop only)
match status
    case 200 ..= 299 => println("success")
    case 300 ..= 399 => println("redirect")
    case _           => println("other")
end

// Guard clauses — `if <bool-expr>` after pattern; pattern bindings visible in guard
match parsed
    case Parsed.Number(n) if n < 0   => println("negative")
    case Parsed.Number(n) if n > 100 => println("big")
    case Parsed.Number(n)            => println("small_positive")   // unguarded → covers variant
    case Parsed.Word(w)              => println(w)
end

// Struct destructuring — `<StructName> { <field>: <pat>, <field> }`
match pt
    case Point { x: 0, y: 0 } => println("origin")
    case Point { x: 0, y }    => println(y)      // y bound as i64
    case Point { x, y: 0 }    => println(x)      // x bound as i64
    case Point { x, y }       => println(x + y)  // both bound
end

// Nested struct patterns (A1b) — a field pattern may itself be a struct
// pattern, recursing to any depth; tests AND together with dotted paths
// ((o).inner.x == 0), bindings extract the nested field
match o
    case Outer { inner: Point { x: 0, y }, tag: 1 } => println(y)   // y = o.inner.y
    case _                                          => println(-1)
end
```

A name in an arm, alone, in an or-pattern or as an end of a range, denotes what it
denotes in an expression at that place: a local, a parameter or a top-level const, the
innermost of that name. `case s.v` compares with the field `v` of `s`. The value is
compared as `==` compares, and the arm binds nothing. (A bare name in a struct pattern's
field, and in a variant's payload, is a new binding. What a field is compared with,
`case Pair { b: n, a: (n + 1) }`, is read before any of them.) An expression in a pattern is
held to the rules of any expression: `L006`, `E_NOT_IMPORTED`, `E_FN_VALUE`. A string that
a local holds is `T044`, as with `==`: ask in a guard, `case _ if x.eq(word) =>`.

Exhaustiveness rules:
- The members of a closed type cover it: a union's variants, an enum's members, a machine's states, `Ok` and `Error`, `true` and `false`.
- Every other type ALWAYS needs `case _` — the value set is open — whatever the arms spell: an integer, a float, a `char` or a `string` against literals, ranges, or top-level consts that fold to one; a pointer against `null` (**`E_MATCH_EXHAUSTIVE`**). A pattern of what a pointer points at (`case Mode.Off` on a `*Mode`, a number, a constant) is no pointer's: **`T055`**, and `match *p` is meant. In a generic body a match on what a type parameter gives is judged in each instance, by the type it has there.
- Guarded arms never count toward exhaustiveness ("guards never make exhaustive" — Rust's rule). A union variant covered only by guarded arms still requires either an unguarded arm or `_`.
- Struct patterns that compare a field, at any depth, cover the struct between them only by the members of its enum fields and the states of its machines: `case Lamp { mode: Mode.Off } =>` with `case Lamp { mode: Mode.On } =>`, or an arm for each combination of two fields. A machine's value, and a composition's, are matched and covered in the same way: `case Door { state: Door.Open } =>` with an arm for each other state. Where the arms name members of so many fields that their combinations are too many to look through, the message says so, and the `match` needs its `case _`. A number or a string compared leaves the rest open. A pattern that only binds (`case Point { x, y } =>`) takes every value, as `case _` does; a field given `_` is not asked.
- What the other arms leave out and needs nothing done is an empty last arm, `case _ =>`. A null check is an `if`: `if p == null … end`.

A pattern holds values and names, and nothing that runs: a call, an f-string, `?`, an element `v[i]`, in an arm or a field, is **`E_PATTERN_CALL`**. Bind the field and ask in the guard: `case Point { x } if x == least() =>`.

What an arm binds is made once, before its guard: the guard and the body read the same names. The match is on the value it was given: a guard that writes the scrutinee changes neither what its arm bound nor what the arms after it are asked of.

Or-payload rules (A1b): bindings are all-or-nothing across `|` (primary binds ⇒ every alternative binds), the name must be identical everywhere (the arm body sees ONE binding), and every alternative's payload type must equal the primary's (`Mixed.Num(x) | Mixed.Tag(x)` with `i64` vs `string` → typecheck error). Literal/range alternatives cannot carry bindings.

Codegen shape:
- Literal/range/struct patterns → `if (test) { body }` cascading chain.
- Or-patterns → `if ((test_alt1 || test_alt2 || ...)) { body }` — the group is parenthesized so an AND'd guard applies to ALL alternatives (`&&` binds tighter than `||` in C).
- Or-payload bindings → `__auto_type x = (s).tag == A ? (s).payload.A : (s).payload.B;` — a tag-dispatched ternary chain selecting the matched variant's payload.
- Guards → AND'd into the test where the arm binds nothing. Where it does: `if (test) { T x = …; if (guard) { body; goto matched; } }`, the arms after it follow, and `matched:`, a label of the match's own block, ends it.
- A scrutinee that a guard may write, or that is no plain name → copied to a temporary before the first test.
- Struct bindings → emitted as `__auto_type <name> = scrutinee.<field>;` after the `if {` opens.

Rest `..`, `@` binding, and string/f64 range patterns are **by design, not gaps**: a struct pattern already ignores unlisted fields (`case Point { x: 0 }` matches a 3-field Point without testing `y`/`z` — Blitz patterns are non-exhaustive, so `..` is never required), and to name the whole scrutinee you bind it before the match (`const p = expr` then `match p`). Adding either would be a redundant second way (Golden Rule #6). **Range patterns stay integer-only**: Rust *removed* float patterns (NaN/precision footgun) and no mainstream language has string-range patterns. The canonical form is a **guarded wildcard arm** — `case _ if String_cmp(s, "a") >= 0 and String_cmp(s, "n") < 0 =>` for strings (`String_cmp`: lexicographic memcmp semantics, `std/string.blz`), `case _ if score >= 0.9 =>` for floats. See [test/test_string_cmp.blz](../../test/test_string_cmp.blz).

What a value pattern may be, in an arm and in a struct pattern's field:

| Pattern | Stands on a value of |
|---|---|
| a whole number, a const that is one | an integer that can hold it; an enum; a float |
| a fraction, a const that is one | a number (beside an integer it is no equal, as with `==`) |
| `K.A`, a member | the enum `K`; a number |
| `M.On`, a state | the machine `M`'s state; a number |
| `"text"`, a string const | `string` |
| `true`, `false`, a bool const | `bool` |
| `null` | a pointer |
| `lo ..= hi` (an arm alone) | an integer |

A pattern is judged as the right operand of the `==` that its arm makes: **`T044`** for a type that never equals the value's or that `==` isn't defined on (**`T055`** where an arm's value is a pointer or a struct), **`E_CONST_RANGE`** and **`E_MIXED_SIGN`** as for any two integers. A range's bounds are asked the same of `>=` and `<=`. In a field a bare name is a binding, a top-level const's name too (as in `Ok(MAX)`), and it takes every value: ask in the guard, which reads every name that the arm binds, `case Point { x } if x == MAX =>`. A name alone in parentheses, `{ a: (n) }`, is refused: it is no comparison, and no plainer binding. `U.X(v)`, `Ok(v)` and `Error(e)` are arms, not a field's test: **`E_PATTERN_CALL`**; bind the field and `match` it.

A range written with an operator Blitz's patterns do not have — `case 400 ... 499` (Swift, Ruby, GCC), Rust's exclusive `case 400 .. 500`, Pascal's `case 400 to 499` — is **`E_RANGE_PATTERN`**, naming `case 400 ..= 499 =>`.

---

## 11. State Machines

```blitz
machine Connection
    state Disconnected
    state Connecting
    state Connected
    state Error
    state Closed terminal   // terminal = valid exit state

    on connect:    Disconnected -> Connecting
    on success:    Connecting   -> Connected
    on fail:       Connecting   -> Error
    on drop:       Connected    -> Error
    on reset:      Error        -> Disconnected
    on disconnect: Connected    -> Disconnected
    // every state needs a path to a terminal — one multi-origin arm covers it
    on close:      Disconnected | Connecting | Connected | Error -> Closed
end
```

A machine body holds one member per line: `state <Name>` — with `terminal`
AFTER the name, on that line, for a final state — and `on <event>: <From> -> <To>`.
The prefix `terminal state Done` is `E_TERMINAL_PREFIX` (it would read as the
suffix of the state on the line above), `event x:` / `transition x:` is
`E_MACHINE_EVENT`, `state A, B` is `E_STATE_LIST`, and any other opening word is
`E_MACHINE_MEMBER`; each message rewrites the line in the Blitz form.

Machines compile to structs in C with an integer `state` field — their one
field. A machine value is a literal naming the state it starts in; there is no
default state, so `Connection {}` (and `alloc Connection {}`) is
`E_MACHINE_STATE`, which names the first declared state. No zero stands for a
machine either: a struct's literal that leaves its machine out, `S.alloc(arena)`
of such a struct and `p?.conn` with no `??` are `E_MACHINE_STATE`, and
`mut c: Connection` is read only after a machine is assigned to it (`L006`).

Every state that an arm names is one that the machine declares
(`E_UNKNOWN_MEMBER`, which names the nearest), written alone: `Idle`, not
`Connection.Idle` or `Connection_Idle`. And `state` is read-only outside the
machine's events: `conn.state = Connection.Closed` and `&conn.state` are
`E_READONLY_FIELD`, and an integer is no state (`Connection { state: 2 }`,
`E_INT_CONVERT`). Fire an event, or assign a whole machine. Transitions are
generated as functions — `Result_void Connection_connect(Connection* self)` — and
are checked as such: the prefix form takes the machine's address
(`Connection_connect(&conn)`), and the result is consumed, because an event fired
from a state its arm does not list moves nothing and returns an Error (§6):

```blitz
mut conn: Connection = Connection { state: Connection.Disconnected }
conn.connect()?
conn.success()?
```

### Multi-origin transitions — `on event: A | B | C -> dst`

One transition arm may list several source states as an explicit union. It
compiles to a **single** C function whose state guard is OR-extended over all
listed sources — the canonical way to give every non-terminal state a direct
path to the terminal (so V003 passes without a hub-state workaround):

```blitz
machine TrafficLight
    state Red
    state Green
    state Yellow
    state Off terminal
    on go:       Red -> Green
    on slow:     Green -> Yellow
    on stop:     Yellow -> Red
    on shutdown: Red | Green | Yellow -> Off    // one arm, every source
end

mut t: TrafficLight = TrafficLight { state: TrafficLight.Red }
t.shutdown()?  // fires from Red, Green, OR Yellow → Off
```

Rules: a multi-origin arm is a pure state-set transition — it may NOT also carry
params or contracts. Two separate arms with the *same* event name
(`on shutdown: Red -> Off` + `on shutdown: Green -> Off`) would be one C function
defined twice, and are rejected at parse with `E_DUP_EVENT`, which spells the
merged arm; use the union form. There is no `_`/`any`
wildcard source — list the states explicitly (auditable + exactly verifiable).

### Verifier checks (V001–V003)
- **V001** Unreachable state (no transitions lead to it)
- **V002** Deadlock state (no outgoing transitions, not `terminal`)
- **V003** Infinite cycle with no path to a `terminal` state

### Compositions — `compose`, a value whose events fire through their guards

A `compose` block states an invariant over several machines and restricts their
events with `when` guards; V004 proves the invariant over every joint state the
guarded events reach from each machine's first declared state. It also declares
a struct of the same name, one field per parameter, and that value is how the
program runs the model:

```blitz
machine Valve
    state Shut
    state Open
    state Off terminal
    on open:     Shut -> Open
    on shut:     Open -> Shut
    on shutdown: Shut | Open -> Off
end

machine Pump
    state Idle
    state Running
    state Off terminal
    on run:      Idle -> Running
    on halt:     Running -> Idle
    on shutdown: Idle | Running -> Off
end

compose Plant(valve: Valve, pump: Pump)
    invariant not (pump.Running and valve.Shut)
    on run:  pump.Idle -> pump.Running when valve.Open
    on shut: valve.Open -> valve.Shut when pump.Idle
end

fn start() -> Result<void>
    mut plant = Plant { valve: Valve { state: Valve.Shut }, pump: Pump { state: Pump.Idle } }
    plant.valve.open()?   // unguarded: the valve's own event
    plant.pump.run()?     // guarded: valve.Open holds, so the pump starts
    return Ok()
end
```

`plant.pump.run()` evaluates its `when` guard over the joint state first and,
where it is false, returns `Error(MachineError.Refused, "Plant.pump.run: guard valve.Open is false")`
without moving anything. An `invariant` and a guard are made of `not`, `and`,
`or` and `<param>.<State>` (anything else is `V004`), and each member, event and
state that a composition names is a declared one (`E_UNKNOWN_MEMBER`). The members are read-only (`E_READONLY_FIELD` on
`plant.pump = …`, `plant.pump.state = …`, `&plant.pump`), and a literal must
start every member in its first declared state, or the program stops there.
IDIOMS "`compose` block" has the full rule; a guarded event fired on a machine
no composition holds is the notice V004-BYPASS.

---

## 11.5 Contracts

A function states what its caller must guarantee with `require` (a
precondition) and what it guarantees back with `ensure` (a postcondition). A
false clause of either kind is a **defect of the program**, so it stops the
program in every build — the same stop as an integer overflow or an
out-of-range `v[i]` (R69). A contract sits on a function of any return
type, and a call to a contracted function is a plain call:

```blitz
struct Counter
    value: i64
end

fn add_ten(c: *Counter)
    require c.value < 1000
    ensure c.value == old(c.value) + 10
    c.value = c.value + 10
end

fn factorial(n: i64) -> i64
    require n >= 0
    ensure result > 0
    if n == 0
        return 1
    end
    return n * factorial(n - 1)
end

fn main()
    mut c: Counter = Counter { value: 5 }
    add_ten(&c)                  // bare: a require is not an Error to consume
    println(factorial(5))        // 120
    println(factorial(0 - 1))    // stops: precondition: n >= 0 (-1 >= 0) — factorial(0 - 1) at main.blz:24
end
```

The clauses open the function body, one per line, before its first statement.
Another language's keyword for one — `requires`, `ensures` (Dafny), `pre`,
`post` (C++26, Ada), `precondition`, `postcondition`, `expects` — is
**`E_CONTRACT_KEYWORD`**, naming `require` or `ensure`; so is a `require` or
`ensure` written after the first statement, naming where it belongs.

The report names the predicate, the two operand values when it compares two
integers, and who has to fix it:

```
precondition: n >= 0 (-1 >= 0) — factorial(0 - 1) at main.blz:24
postcondition: result >= 0 (-1 >= 0) — clamp_down at main.blz:30
```

A `require` names the call **as the caller wrote it** and the caller's line — a
plain call, a receiver call (`v.truncate(5)`), a generic instance
(`safe_divide<i64>(n, 0)`), a machine event, a closure, a pipeline stage, a
spawn target, and the calls the compiler makes on the author's behalf
(a `@derive(Destroy)` cleanup, a `resource`'s tracked cleanup, a hand-written
`_toString` an f-string renders) all carry the site of the construct that caused
them. An `ensure`
names the function and the clause's own line — the function broke its promise.

Features:
- `require`: checked at the function start; the function takes the caller's
  site as a hidden trailing C parameter, read off the declaration (it has a
  `require`), so no list of names is kept.
- `ensure`: checked just before every return. `result` is the returned value;
  in a `Result<T>` function it is the `Ok` payload and the clause is checked on
  `Ok` returns only — an `Error` return promises no value. A function that returns
  no value (`-> Result<void>`, or no return type) has none: `E_VOID_VALUE`.
- `old(expr)`: evaluates `expr` at the function start, for comparison in an
  `ensure` — so `expr` names only what exists then; `old(result)` is
  `E_OLD_RESULT`. Anywhere but in an `ensure`, a closure's body inside one
  included, `old(...)` is `E_OLD_CTX`.
- A predicate is evaluated exactly: an integer comparison is computed in 128
  bits, and its operands are each evaluated once.
- Contracts are statically verified (C001) where the prover can, and checked at
  runtime (C002) otherwise; `blz doc` and `blz graph query … contracts` publish
  which. A `require` is judged again at each call: proven there, or checked as
  the call runs (`blz verify`, the certificate's `call_sites`).

**A contract is not an input check.** Where an out-of-range argument is an
*expected* input, the function returns `Error` from an `if` in its body and
carries no `require` for it — `v.at(i)`, `v.pop()`, `v.last()` and `s.at(i)` are
written that way. A caller that cannot guarantee a `require` checks first. An
event fired from the wrong state stays an `Error` (it is the machine's behaviour,
not a promise the caller made); an event's own `require` clauses stop.

A test that exercises a violation asks for the stop by its text,
`test "name" stops "<text>"` (§25). A contract on an FFI declaration — an empty
body whose C lives in `lib/preamble.h` — could never run and is
**`E_FFI_CONTRACT`**, reported at the clause.

---

## 12. Lifetime Contracts

Declare named lifetimes and their nesting relationships:

```blitz
lifetime global
lifetime session < global    // session is nested inside global
lifetime request < session   // request is nested inside session
```

### Annotating parameters

```blitz
fn serve(arena: *Arena @global, name: string @request) -> string @request
    return "Hello, ".concat(arena, name)
end
```

### Store keyword

The `store` keyword marks a parameter as being stored (written into an arena):

```blitz
fn cache(arena: *Arena @global, store value: string)
    // value is "stored" into the global arena
end
```

- **Error L001:** Storing a shorter-lived value into a longer-lived arena (use-after-free).

---

## 12.5 `allocs` effect + `ambient` + `with arena`
A function that only needs an arena to **allocate** (not own its lifecycle) can
declare the `allocs` effect instead of taking an explicit `*Arena` parameter:

```blitz
fn greet(name: string) -> string allocs
    return "hi ".concat(ambient, name)
end
```

- `allocs` is a function effect placed after the return type. It composes with
  `performs` in either order: `-> i64 allocs`, `-> i64 allocs performs`,
  `-> i64 performs allocs`.
- Codegen injects `Arena* __blitz_arena` as the synthetic first C parameter and
  threads the caller's ambient arena at every call site (no source-level arg).
  An `allocs` caller re-threads its own `__blitz_arena` automatically.
- `ambient` is a **contextual keyword** valid only in value position. It resolves
  to the innermost enclosing `with arena` block's arena, else the function's
  injected `__blitz_arena`.
- **`main` is an `allocs` context**, as a `test` block is. Its `ambient` is an
  arena the program's start makes before `main` runs and destroys after it
  returns — after `main`'s own defers, at every exit, a `?` that ends the program
  included (the exit report holds the Error's text across it). `exit(n)` runs no
  defer and not this destroy: the process ends and the operating system takes
  the memory. So `main`'s own allocations need no `Arena.new` / `defer destroy()`
  pair; an arena the program resets, or hands on, is still an owner it creates —
  `ambient` is a scope, never reset. `main` takes no parameters (its arguments
  are `OS.argCount()` / `OS.getArg(ambient, i)`), carries no `allocs` of its own
  and is never called — each is **`E_MAIN_ENTRY`**. (It is intentionally not a hard keyword, so the
  compiler can still self-compile `prov.ambient` field accesses.)
- A **closure literal inherits** the ambient arena of the scope it is written
  in, as a hidden capture (`__blitz_ambient` in the emitted C): inside it,
  `ambient` — and every implicit use, an f-string, an `allocs` call, `alloc` —
  is that arena, until a `with arena` block of the closure's own opens. An arena
  the closure declares with `Arena.new` is never its ambient arena. A `spawn`
  task body inherits nothing (it runs on another thread), so `ambient` there
  outside a block of its own is **L013**.

### `with arena` binder

```blitz
fn greet(name: string) -> string allocs
    return "hi ".concat(ambient, name)
end

fn main()
    with arena(64 * 1024) as a
        const g: string = greet("bob")     // ambient resolves to `a`
        println(g)
    end                                    // a.destroy() here
end
```

`with arena(N) as a ... end` lowers to a fresh `Arena.new(N)` scoped to
the block plus an automatic `a.destroy()` at the block's `end`.

### Diagnostics

- **L009:** a function declares `allocs` *and* an explicit `*Arena` parameter.
- **L011:** an `allocs` function is used as a `spawn` target.
- **L013:** `ambient` used with no ambient arena in scope (not in an `allocs`
  function, `main` or a `test` block, and not in a `with arena` block, or in a
  `spawn` task body outside a block of its own).
- **`E_MAIN_ENTRY`:** `main` declared with parameters or with `allocs`, or called
  (plainly or as a `spawn` target).
- **L021:** the block's arena itself is returned, or the function does something else
  that the lifetime checker can't follow (IDIOMS "A body the checker can't follow").
- **L015:** a value that points into an arena the function frees — a `with arena`
  block's at its `end`, one it made (`Arena.new` + `defer x.destroy()`) — is
  returned, stored through a parameter, or handed to a caller-owned container that
  keeps it — or, for a block's or an arena declared in an inner block (a loop body,
  an `if` arm), is in a binding declared outside that block that is read after it.
  A `Result`'s error message counts, as a value of its own. Stored into caller
  memory it is L015 like any value. Returned or propagated by `?`, it is moved
  out of an arena the exit frees into the function's OWNER — an `*Arena`
  parameter no `defer` reaches, the injected arena of an `allocs` function or a
  `test`, or an arena a closure captures — so the function must have one: a
  function without one whose message may lie in an arena it frees (a local
  arena, a `with arena` block, a parameter it resets in a `defer`) is L015,
  naming `allocs` as the fix. A literal message
  needs no owner; `?` in `main` hands the text to the exit report. An exit is
  judged only against the frees that PRECEDE it in program order: a `defer`
  frees at the exits after its registration, so a `return`, `?`, `break` or
  `continue` reached before the `defer` statement (an early dispatch above
  `defer scratch.reset()`) is not subject to it — while one in an `if` arm that
  ran, or later in a loop body that a previous iteration ran, is.
  A free is a free at the point it runs, whoever owns the arena — a direct
  `a.reset()` / `a.destroy()` (a borrowed `*Arena` too), a call to a function
  whose body frees the arena it is handed, a closure the function passes, a
  `defer` at its block's end — and a binding that points into the arena from
  before that point is freed with it: any later read of it (in a later loop
  iteration or closure run included) is L015, naming the free. A value
  allocated after the free is not. So is a value stored where the caller keeps
  it and then freed, a call that frees an arena and may return an operand in
  it, an operand freed by a later operand of the same call (an f-string's text
  by one of its interpolations), and a call to a function that reads an
  argument after freeing the arena it is handed beside it. A free through a
  value that holds the arena (`h.arena.reset()`, a callee handed `&h`) is one,
  of the arena that part of it holds. A call the compiler makes where no call
  is written is a call too, handed what that place hands it: a struct's
  `invariant` checked at a write to one of its fields and at a literal of it,
  a machine event's `require` and `ensure` when it fires, a function's own
  `require` at its entry and `ensure` at its exits, a struct's `_toString` an
  f-string calls (and the field helpers a derived one calls), the `_equal` of
  an `assertEq` of two structs, a map's key hashing — what each frees, keeps
  or starts is judged where it runs, and a caller of the function it runs in
  sees it in that function. A destroy also ends the arena's handle: from it on,
  a call that frees the arena (a reset, a second destroy, a pending `defer` of
  it) or is handed its handle — bare, or in a holder the callee allocates or
  frees through — is L015, naming the destroy and the use, whoever destroyed it
  (the owner, an alias, a callee handed the arena or a holder of it, a closure
  literal its callee hands the arena — at the call that runs it —, an arena
  moved into a callee, a `defer` that ran, an emitted call). An assignment of a
  new arena to the binding (`a = Arena.new(…)`) makes it live again. A free —
  a reset, a destroy, a `with arena` block's end — runs the cleanups registered
  on its arena, each a call on an object of the arena's memory (a
  `@derive(Destroy)` struct's `_destroy` and that of each value it holds, a
  resource's `_close`): what one frees or destroys, through the object, is freed
  or destroyed at the free; an object a holder or a container holds is read as
  reaching every arena the holder holds or the function stores where an object
  can hold it. A free through a container's element (`R_destroy(objs[0])`,
  `hs[0].a.reset()`) frees what that part of each binding of the element's type
  holds — an element is one of the values the function put there. A free
  through an `Arena` binding (`s.reset()`, `clear(&s)`, `defer s.destroy()`)
  frees the arena that binding is in its scope, whatever a binding of the same
  name in another block holds.
- **L016:** the L004 rule for a type a declaration marks as released —
  `@release(h)` on `fn Handle_close(h: Handle)`, `@release(file)` on std's
  `File_close`: a binding that takes such a handle from an origin (a call
  declared to return
  it, or a `Result` of it unwrapped by `?`, `.value` or `case Ok(h)`) is neither
  released (`defer h.close()` — `defer h.close()?` or `defer _ = h.close()` when the
  release returns a Result — or `h.close()`) nor handed on (returned, stored in a
  field or a struct literal, passed to the type-parameter slot of a generic that
  keeps it — a container's, a channel's); or it is given up twice on one path — a second release,
  a release after a hand-on or beside a `defer` of one — or assigned over while
  it still holds a handle. Asked of every path, as L004 is. See "Release marks" under Effects.

---

## 12.6 Struct heap allocation — `Foo_alloc` + `alloc Foo {...}`
Every struct gets an auto-generated `Foo.alloc(arena) -> *Foo`: a **zero-initialized
bump allocator**. The compiler emits it, sized by `sizeof(Foo)`, so allocating one object never spells
a byte count; an array of `n` of any type is `arenaAllocTyped` (below). This is the
explicit-arena primitive:

```blitz
struct ASTNode
    lexeme: string
    parent: *ASTNode
    children: Vec<*ASTNode>
end

mut n: *ASTNode = ASTNode.alloc(arena)   // zeroed; pass an arena OR `ambient`
n.lexeme = "root"
```

The canonical ergonomic form is the **`alloc Foo {...}` heap literal** — allocate
AND initialize in one expression, into the **ambient** arena, yielding `*Foo`. It is
the heap counterpart of the stack literal `Foo {...}` and composes with field
shorthand + `...spread`:

```blitz
fn build() allocs
    // ANNOTATE the binding: a container field reached through an unannotated
    // `alloc` binding leaves its instantiation unregistered.
    // DEBT(alloc-binding-instantiation).
    mut root: *ASTNode = alloc ASTNode { lexeme: "root", parent: null, children: Vec.new(ambient, 4) }
    mut kid:  *ASTNode = alloc ASTNode { lexeme: "kid",  parent: root, children: Vec.new(ambient, 4) }
    root.children.push(kid)   // raw parent/child pointers
end
```

This is how trees/graphs are built with **direct pointers** (parent↔child cycles
included) — where Rust forces `Rc<RefCell<T>>`/`Weak<T>`. Omitted fields are zeroed.
Lowering: `({ Foo* p = (Foo*)ambient.allocBytes(sizeof(Foo)); *p = (Foo){...}; p; })`.

Rules / diagnostics:
- `alloc Foo {...}` requires an ambient arena — outside an `allocs` fn / `with arena`
  block it is rejected with **L013** (same rule as `ambient`).
- `Foo.alloc(arena)` is auto-generated for every struct; a user-defined
  `fn Foo_alloc(...)` wins (auto-gen is skipped — no C link collision).
- **Generic structs** work the same: `alloc Box<i64> {...}` at any call site, and
  `alloc Box<T> {...}` inside a `generic fn` (the mangled type name re-substitutes
  per instantiation). Each instantiation also gets its `<Mangled>_alloc` primitive
  (e.g. `Box_i64_alloc`). Empty `alloc Foo {}` fills declared field defaults (A5), zeroing the rest.
- There is no `new`: `new(arena) Foo { … }` (C++ placement new) and `new Foo { … }` are **`E_NEW`**, naming `alloc Foo { … }` and `Foo.alloc(arena)`.

Keyword choice: `alloc` (not `new`) — modern systems languages dropped `new`, and
`alloc` is honest for a no-GC arena language + shares the root with `Foo_alloc`.

### Sizing by type — a TYPE argument: `sizeof(T)`, `arenaAllocTyped(a, n, T)`

`sizeof(T)` is the size of `T` in bytes, and `arenaAllocTyped(a, n, T)` allocates
room for `n` values of `T` in arena `a`, returning a `*T` (`arenaTryAllocTyped` is
the same call returning `null` where the arena may refuse to grow). Their last
argument is a **type**, not a value, and it is any type a declaration can write:

```blitz
struct Node
    v: i64
end

// n pointers, each sizeof(*Node): the result is `**Node`.
fn node_slots(a: *Arena, n: i64) -> **Node
    return arenaAllocTyped(a, n, *Node)
end

fn sizes() -> i64
    return sizeof(**Node) + sizeof(Vec<i64>) + sizeof(HashMap<string, i64>) + sizeof(u8)
end
```

Inside a template the type may name a parameter (`arenaAllocTyped(a, n, *T)`),
bound per instance, so `T = *Node` makes it `**Node`. The argument is checked as a
declaration's type is: one naming no type is **`E_UNKNOWN_TYPE`**, and an expression
there (`sizeof(n + 1)`) is a syntax error that names the type forms. A byte count in
place of the type — `a.allocBytes(8 * n)` — is the shape this replaces: it is right
only while the type keeps the size it had when the count was written.

The memory is **cleared when it is handed out**, as `Foo.alloc`'s is: until something
is stored, a number in it is 0, a pointer `null`, a string `""`.
`arenaTryExtendTyped(a, p, old, new, T)` clears the elements it adds and keeps the
first `old`. What `a.allocBytes(n)` returns is bytes (`*u8`), which are not cleared,
and which no `*T` is made from (**`T047`**).

---

## 13. UFCS (Uniform Function Call Syntax)

Any function can be called as a method on its first argument:

```blitz
const s: string = "hello"

// `s.concat(arena, "!")` IS `String_concat(arena, s, "!")` — the receiver
// fills the parameter it fits, and a field read takes no parentheses:
const shout: string = s.concat(arena, "!")
const n: i64 = s.length

// Pipeline chaining — the piped value fills the slot its type fits
mut result = s |> String.concat(arena, " world")
```

### A generic called through a receiver is bound like its prefix form — `E_TARG_CTX`, `E_ARG_TYPE`

A dot-form call writes no type arguments. Its receiver is the template's first
argument, and binds the type parameters that matching its type against that
parameter's declared type binds — `v.push(x)` on a `Vec<i64>` fills
`v: *Vec<T>` and binds `T` = `i64`; `n.abs()` on an `i64` fills `x: T`;
`p.second()` on a `Pair<i64, f64>`, for `Pair_second<B, A>(p: *Pair<A, B>)`,
binds `A` = `i64` and `B` = `f64` in the positions the declaration gives them.
A declared type that names no type parameter binds nothing, and the receiver is
judged there as any argument is: an `i32` receiver of `foo<T>(x: i64, y: T)`
widens. A parameter the receiver leaves unbound comes, as for the prefix form, from ONE
source that binds the whole list — a typed argument, the slot the value flows
into, or a literal — and that source must agree with the receiver. A namespace
call (`Num.pick(7, 4)`) is bound as its prefix spelling is. The call's type is
the template's declared return with that binding substituted:

```blitz
struct Tally
    n: i64
end

generic fn Tally_with<T>(t: *Tally, x: T) -> T
    return x
end

generic fn cnt<T>(x: T) -> i64
    return 7
end

generic fn wrapit<T>(x: T) -> Result<T>
    return Ok(x)
end

fn main()
    const n: f64 = 5.5
    const c = n.cnt()               // cnt<f64>: an i64
    const w = n.wrapit() ?? 0.0     // wrapit<f64>: a Result<f64>, so an f64
    mut t = Tally { n: 1 }
    const x = t.with(7)             // Tally_with<i64>: `t` binds nothing, the literal binds T
    println(c)
    println(w)
    println(x)
end
```

A call nothing binds is **`E_TARG_CTX`**, naming the parameters its receiver
binds and the ones nothing does; the hint spells the prefix form with the
receiver's binding written in. A receiver whose type no binding fits the
parameter it fills is **`E_ARG_TYPE`**, as an argument of the wrong type is:

```blitz,fails
generic fn pick<T, U>(a: T, b: U) -> T
    return a
end

generic fn vlen<T>(v: Vec<T>) -> i64
    return v.length
end

fn main()
    const n: i64 = 5
    println(pick<i64, f64>(n, 2.5))
    println(n.pick(2.5))            // ❌ E_TARG_CTX — `n` binds `T`, nothing binds `U`
    println(n.vlen())               // ❌ E_ARG_TYPE — an i64 cannot fill `v: Vec<T>`
end
```

Writing the type arguments on the dot form anyway — `HashSet.new<string>(arena, 16)`,
`v.push<i64>(3)` — is **`E_DOT_TARGS`**, whatever the member and whatever the
receiver (a type's name, a value, a field chain). The message names the two
forms that carry the type: the dot form with the type on the binding
(`mut seen: HashSet<string> = HashSet.new(arena, 16)`), or — for a value, with
the type arguments simply dropped — and the prefix form, which carries them
(`HashSet_new<string>(arena, 16)`; for a value, its type's prefix form with the
receiver first). The tokens are read as type arguments exactly where no
comparison reads them: a keyword among them (`s.lo < lo and hi > (n)`), or two
entries inside a call's arguments followed by one parenthesized expression
(`both(s.lo < LO, HI > (n))`), stay comparisons.

```blitz,fails
import "std/hashset.blz"

fn main()
    mut seen = HashSet.new<string>(ambient, 16)   // ❌ E_DOT_TARGS — annotate the binding, or write `HashSet_new<string>(ambient, 16)`
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push<i64>(3)                               // ❌ E_DOT_TARGS — write `v.push(3)`
end
```

The receiver is passed as the parameter it fills declares — by address when that
parameter is a pointer and the receiver is not, by value otherwise — for every
receiver kind: `x.deref()` on `deref<T>(p: *T)` passes `&x`, and `c.code()` on
`Color_code(c: Color)` passes `c`. A pipeline into a generic call takes its type
arguments written (`x |> Num_pick<f64>(3.0)`): the piped value fills the
parameter its type fits, and the parameters' types are what the type arguments
decide — written without them, it is **`E_TARG_CTX`**. A pipeline's right-hand
call is a function or namespace call; a receiver call there (`5 |> v.push()`) is
**`E_PIPE_RECEIVER`** (see "The RHS keeps the namespace spelling").

---

## 14. Bitwise Operators

Blitz supports the standard bitwise operators: `&` (AND), `|` (OR), `^` (XOR), `<<` (left shift), `>>` (right shift).

```blitz
mut flags: i64 = 0xFF00         // decimal, 0x, 0b and 0o all read as i64
mut mask: i64 = 0b0000_1111_0000_1111
mut result = flags & mask       // bitwise AND
mut combined = flags | mask     // bitwise OR
mut toggled = flags ^ mask      // bitwise XOR
mut shifted = 1 << 8            // left shift
mut halved = flags >> 4         // right shift
```

`0x` / `0b` / `0o` literals are read by the lexer and normalized to decimal, and
`_` may separate digits anywhere in the run (`0b0000_1111`, `1_000_000`). A
malformed literal is a hard lex error, not a silent reinterpretation. To *render*
a value in hex or binary, use an f-string spec (`f"{flags:#x}"`, §24) — the
literal form and the format spec are independent.

### Operands — `T044`

Each operator is defined on scalar operands only — it lowers to the C operator
of the same spelling. Arithmetic takes numbers (and `p + n`, `n + p`, `p - n` on
a pointer to a type that has values, which yield a pointer of its type — a `ptr`
or a `*void` names no element to count by, so it is `T044`: declare it `*u8`); `&`, `|`, `^`, `<<`, `>>` take integers (an
enum counts as one; a float does not); `<`, `>`, `<=`, `>=` take numbers;
`==`/`!=` take numbers, bools or pointers (`null` included), two values of one
type — a `*A` against a `*B`, or two different enums, is `T044`; `and`, `or` and
`not` take bools — a pointer or number is tested explicitly (`p != null`,
`n != 0`). A string, a struct, a union, a machine, a container or a `Result`
operand is **`T044`**, and the fix is named: `a.eq(b)` / `a.cmp(b)` for strings,
`@derive(Equal)` + `a.equal(&b)` for a struct, `match` for a union or a
Result.

**A program never observes an address.** An address differs between runs and
between builds, so nothing in the language turns one into a value the program
can read: a pointer is no HashMap key (`E_MAP_KEY`), is not printed
(`E_PRINT_ARG`), does not convert to an integer (T047), and orders against and
subtracts from no other pointer — `p < q` and `q - p` are **`T044`**, whose fix
is an index (a `Vec` position `v[i]`, or an `i64` offset). A pointer has
identity (`==`, `!=`, `null`) and moves by an integer, counted in the elements
it points at, and every rendering of one reads the same on every run: a derived `Show` writes `null` or `<*T>`, a
derived `Hash` mixes in whether it is null, and a failed `assertEq` on two
pointers says `expected <*N>, got a different <*N>`.

```blitz,fails
fn before(p: *i64, q: *i64) -> bool
    return p < q                   // ❌ T044 — order positions by an index
end
```

```blitz,fails
fn same(a: string, b: string) -> bool
    return a == b                  // ❌ T044 — compare strings with `a.eq(b)`
end
```

**`*e` takes a pointer to a type that has values.** It reads or writes what the
pointer points at, so any other operand is `T044` too — a number, a `string`, a
struct, a container, a `Result` (unwrap it first: `const q = found(p)?`, then `*q = 7`), `null`,
`ptr` and `*void` — as a value and as an assignment's target alike. `.` and `[]`
bind tighter than `*`, so `*p.x` is `*(p.x)`; a field is read and written through
a pointer by `.` alone.

```blitz,fails
struct P
    x: i64
end
fn set(p: *P, k: i64)
    *p.x = k                       // ❌ T044 — `p.x` is an `i64`: write `p.x = k`
end
```

An operand whose type the checker cannot determine is **`E_TYPE_UNRESOLVED`**:
whether the operator exists depends on exactly that type, so silence would hand
the question to GCC. (Measured before it was switched on: no operator in the
repo's compiling code had an unresolved operand.) The same holds for the
receiver of a field access: one `.` lowers to C's `.` or `->` by whether the
receiver is a pointer, so an undeterminable receiver is `E_TYPE_UNRESOLVED` too.

**A value with no type fills no slot.** At every place a value meets a declared
type — a binding, an assignment, a field, an argument, a payload, a `return`, a
`??` default, a condition, an index — an expression whose type the checker cannot
tell is **`E_TYPE_UNRESOLVED`**: a type's name (`Num`), a field of one (`Num.n`),
`_`, a call through a closure that declares no return. One that has no value is
**`E_VOID_VALUE`**: a call that returns `void`, a `?` on a `Result<void>`. The type
of a pointer is what a program may do with it, so nothing passes for a pointer
without having one. The builtins that act on the type of an argument (`println`,
`assertEq`) ask the same.

```blitz,fails
fn save() -> Result<void>
    return Ok()
end
fn total() -> Result<i64>
    const n: i64 = save()?         // ❌ E_VOID_VALUE — a `Result<void>` carries no value
    return Ok(n)
end
```

### Precedence (fixes C's footgun)

Blitz fixes C's infamous precedence bug: bitwise operators bind **tighter** than comparisons. In C, `a & b == c` parses as `a & (b == c)` — a constant source of bugs. In Blitz, it correctly parses as `(a & b) == c`.

Full precedence chain (tightest to loosest):

| Precedence | Operators |
|------------|-----------|
| 1 (tightest) | Unary (`-`, `not`) |
| 2 | Multiplicative (`*`, `/`, `%`) |
| 3 | Additive (`+`, `-`) |
| 4 | Shift (`<<`, `>>`) |
| 5 | Bitwise AND (`&`) |
| 6 | Bitwise XOR (`^`) |
| 7 | Bitwise OR (`\|`) |
| 8 | Relational (`<`, `>`, `<=`, `>=`) |
| 9 | Equality (`==`, `!=`) |
| 10 | Logical AND (`and`) |
| 11 | Logical OR (`or`) |
| 12 (loosest) | Pipeline (`\|>`) |

---

## 15. Pipeline Operator (`|>`)

```
mut result = value |> fn1(arg1) |> fn2(arg2)
// Equivalent to: fn2(fn1(value, arg1), arg2)
```

### Which slot the piped value fills

The piped value fills **the first parameter slot whose declared type accepts
it**, with the written arguments filling the others in order. There is no
positional rule, because the right answer is not positional:

```blitz
fn magic_add(a: i64, b: i64) -> i64
    return a + b
end

fn pipe_slots(arena: *Arena) -> string
    const s0: i64 = 10 |> magic_add(5)                    // slot 0 of 2
    const s1: string = "abcdef" |> String.slice(arena, 0, 4)   // slot 1 of 4
    return s1
end
```

The slot is read off the callee's **declared parameters** — a generic
callee's with its written type arguments substituted, so
`x |> Num_pick<i64>(3)` is judged exactly as `Num_pick<i64>(x, 3)` is. The
checker decides it (`TC_pipe_fit` over `TC_pipe_params`) and codegen asks the
same function with the types the checker recorded, under each generic
instance's substitution, so the call that is emitted is the call that was
judged. The slot is read off the types, not off how the first argument is
*spelled*, so a variable's name (`arena`, `pool`) does not move the piped value
(the one exception is the v1 limitation below).

Because the arguments line up against the declaration, the right-hand call is
**argument-type-checked** (`E_ARG_TYPE`). A value arena is auto-`&`'d at the
slot it occupies, like every other call path.

### The RHS keeps the namespace spelling

`x |> String.concat(a, last)` writes `String.` on purpose: the piped value fills
one of the callee's slots, so there is no receiver to move left of a dot. A
receiver call there (`x |> last.concat(a)`) already fills a slot with its
receiver, so nothing says where `x` goes: it is **`E_PIPE_RECEIVER`**. This is the one place the namespace form
is load-bearing rather than a second spelling (see §30).

### A type-taking macro in a pipeline

A type parameter (`sizeof(T)`, `arenaAllocTyped(a, n, T)`) takes a TYPE and
nothing else, so the piped value fills one of the macro's value parameters, and
the written argument that stands at the type parameter once it has is parsed as
the type — any type a declaration can write:

```blitz
struct Node
    v: i64
end

fn pipe_typed(pa: *Arena, n: i64) -> **Node
    const xs: *i64 = pa |> arenaAllocTyped(4, i64)   // arenaAllocTyped(pa, 4, i64)
    raw(xs[0]) = 1
    return n |> arenaAllocTyped(pa, *Node)           // arenaAllocTyped(pa, n, *Node)
end
```

The parse reads which written argument is the type off the declaration: the
piped value's parameter is chosen by its type, after the parse, so the position
is read where every value parameter lies on one side of the type parameter —
true of every type-taking macro, whose type parameter is its last. A macro with
value parameters on both sides would make the parse guess, and is
**`E_PIPE_TYPE_SLOT`** there; so is a macro with no value parameter for the
piped value to fill (`x |> sizeof()` — write `sizeof(i64)`).

v1 limitation: when the callee's signature does not resolve (a generic
instantiation, a local function pointer) the slot is chosen by how the first
argument is spelled — `&x`, or a name `arena` / `ambient`, goes second — so there
a variable's name can move the piped value.

Tests: [`test/test_pipeline.blz`](../../test/test_pipeline.blz),
[`test/test_pipeline_ambient.blz`](../../test/test_pipeline_ambient.blz),
[`test/test_pipeline_namespace_ok.blz`](../../test/test_pipeline_namespace_ok.blz),
[`test/test_calls_rejects.blz`](../../test/test_calls_rejects.blz).

---

## 16. Import — the prelude, and per-file scope

A file sees three things, and nothing else: its own declarations, the
**prelude**, and the files it **imports itself**.

```blitz
// geometry.blz
import "std/math.blz"

pub fn hypotenuse(a: f64, b: f64) -> f64
    const sq: f64 = a * a + b * b
    return sq.sqrt()
end
```

```blitz
// main.blz
import "geometry.blz"

fn main()
    println(hypotenuse(3.0, 4.0))          // 5 — `println` is the prelude's
end
```

`main.blz` does not see `std/math.blz`: geometry's import is geometry's. If
`main.blz` called `x.sqrt()` itself it would be **`E_NOT_IMPORTED`**, naming
the module to add — whatever its siblings happen to import.

### The prelude

Every file outside `std/` sees these without an import line (the v2 prelude of
language line 0.13 — the table is `Prelude_modules` in
[src/prelude.blz](../../src/prelude.blz)):

| Module | What it puts in scope |
|---|---|
| `std/error.blz` | the kinds of failure that belong to no one module: `StreamEnd`, `LookupError`, `LimitError`, `NumberError`, `MachineError`, `SystemError` |
| `std/io.blz` | `print`/`println`/`eprint`/`eprintln`, `File.*`, `Stdin.*`, `Path_canonical`, the arena helpers (`Dir.*` and `OS.*` are `std/os.blz`, an import) |
| `std/string.blz` | every `s.method(...)` on a `string`, `String.fromInt`/`fromChar`/`join`, `StringBuilder` (and so f-strings and `@derive(Show)`) |
| `std/vec.blz` | `Vec<T>` |
| `std/hashmap.blz` | `HashMap<K, V>` |
| `std/test.blz` | the `assert_*` helpers — in a file with at least one `test` block |

The language's own builtins — `Arena`, `Result`/`Ok`/`Error`, `checked`/
`wrapping`, `exit`, `sleep`, the `assert`/`assertEq`/`assertNe` intrinsics —
are in scope everywhere, `std/` included. Everything else is an import:
`std/math.blz`, `std/concurrency.blz`, `std/iter.blz`, `std/pool.blz`,
`std/hashset.blz`, `std/os.blz`, `std/json.blz`, `std/net.blz`, `std/http.blz`, …

**The prelude belongs to the language line.** Adding a name to it can collide
with a declaration an author already has (under UFCS every function is a
potential method, so the collision is `E_DUP_FN`), so its contents change only
with the `blitz = "0.x"` line in `blitz.toml` — Rust's edition rule. A compiler
implements exactly one line, the `0.MINOR` of its version (`blz --version`): a
line is a promise about `std/`'s surface as well, and the next line is free to
break the last one's. So a project whose manifest names any other line — the
previous one included — is **`E_PRELUDE_LINE`**, naming the line this compiler
implements; a compiler that cannot find its library (a `$BLITZ_HOME` without
`std/` and `lib/`, or none in the tree it lies in) is **`E_PRELUDE_MISSING`**. Either
is an environment error and is reported alone: the file's own text is not
parsed against a prelude that did not load.

**`std/` files get no prelude.** Like Rust's `core`, each standard-library
module imports exactly what it uses, so the order among them stays explicit.

### Imports are exact — three diagnostics

| Code | When |
|---|---|
| `E_NOT_IMPORTED` | a file names a declaration from a file it does not import — a call, a method (`x.sqrt()` is `sqrt_f64`, declared in std/math.blz), a type, a constant, a variant, a pattern. The fix names the import line to add, written under the root the file's own imports use (`src/construct.blz` in a file that imports `src/…`, `helper.blz` in one that imports its siblings source-relative) and checked to resolve, from that file, to the declaring file. |
| `E_UNUSED_IMPORT` | a file imports a module it names nothing from — or imports the same file twice. |
| `E_PRELUDE_IMPORT` | a file imports a prelude module; it is already in scope, and the line is a second spelling of that. |

```blitz,fails
import "std/io.blz"        // ❌ E_PRELUDE_IMPORT — io is in the prelude

fn main()
    println("hi")
end
```

```blitz,fails
import "std/math.blz"      // ❌ E_UNUSED_IMPORT — nothing here comes from std/math

fn main()
    println(1)
end
```

The unused-import rule is Go's, and it costs an author one round trip — the
diagnostic carries the fix — for a dependency list an auditor can trust. A
re-export, if Blitz ever wants one, will be an explicit declaration, not an
accident of which file imported what.

### Path resolution
**`import "std/X"` is the library's module**, where the library has one of that
name. The library is the compiler's: `$BLITZ_HOME/std` (`blz` sets the variable), or,
where that is unset, the `std/` of the tree that the compiler lies in, a folder with
`std/` and `lib/`: its own (`<tree>/blitzc`), else the one around it (`<tree>/build/`). The working
directory has no say in it, so a program is checked against the same library wherever
it is compiled, and a folder that a project calls `std` stands in for no part of it.
Where the program has a file of that name too, beside the importing file or under the
working directory that holds it, the line has two meanings and is
**`E_IMPORT_TWO_FILES`**, which gives the line for the program's: `import "./std/X"`,
or `"../std/X"` from a folder below.

- **In an installed package** the file beside the importing one is the package's own, and the
  line is no error: a package can't be mended where it is installed, and means the same when the
  library gains a module of that name. The file has no right of the library's. And `./std/X` with
  no such file there is the library's module, as it was up to `0.13.2`.
- **A copy is the module.** A file `std/X` with the same bytes as the library's is the library's,
  by whatever path it is written, so a program that reaches both has each declaration once.

Any other path tries four roots in order, taking the first that exists on disk ([src/parser.blz](../../src/parser.blz), `Parser_import_resolution`):

1. **Source-relative** — `<dir(importing-file)>/X`. Lets a project lay out helpers next to the importing module without depending on CWD. From `<project>/src/main.blz`, `import "helpers.blz"` resolves to `<project>/src/helpers.blz`. Where a package that the project's `blitz.toml` declares has another file of that name, the line is **`E_IMPORT_TWO_FILES`**: write `import "./X"` for the one beside the file, or give that folder another name for the package's. In an installed package, which nobody can mend, the folder answers.
2. **Package root** — when `X`'s first segment names a package, resolves to `.blitz/pkg/<name>-<locked-version>/<rest>`, or to the path of a `[deps.paths]` entry. A package goes before a folder of its name in the working directory (dependency-confusion guard). Up to `0.13.2` that folder went first where the manifest lies above the working directory: where the two are different files and `0.13.2` read the folder's, the line is `E_IMPORT_TWO_FILES` too, and gives the path of that file (`import "../foo/a.blz"`). Fires only inside a project: a `blitz.toml` found by walking up from the importing file, to the top of the tree, whatever the working directory and however the file is spelled (`main.blz`, `../p/main.blz`, whole, through a link to one of its folders). A link to the file itself lies where the link is: one outside the project has no project, and finds no package of it. `N003` for a declared package that isn't installed, `N004` for a stale cache, `N005` for a name that the lock alone has, `N006` for a `..` that leaves the package.
3. **CWD-relative** — `X` as written. Matches the Blitz repo's own self-imports (`import "src/lexer.blz"` from `src/parser.blz` resolves to `<repo>/src/lexer.blz` when invoked from the repo root). This root alone goes by where the compiler runs: a file that neither the importing file's folder nor a package has is another one from another folder.
4. **`$BLITZ_HOME`-relative** — `<$BLITZ_HOME>/X` when the env var is set. Not for an `X` with a `.` or `..` in it: it is the program's, or `E_IMPORT_NOT_FOUND`, whose message gives `import "std/X"` where the library has that module.

If all four miss, the import is **`E_IMPORT_NOT_FOUND`**, and the fix is read off
the disk: a path one `.blz` away is `E_IMPORT_EXT`, and a path written as another
language's module path — `std.collections.HashMap`, `std::io` — is read both as a
file (`std/io.blz`) and as the NAME of a declaration (std/hashmap.blz declares
`HashMap`), so the message names the file to import, or says to delete the line
when that file is in the prelude. The same reading answers an unquoted path,
`import std.collections.HashMap`, which is **`E_IMPORT_UNQUOTED`**: it never
quotes the foreign path back as though it were a file.
The prelude itself resolves only in the library's std/.

### One parse per file, one scope per file

The parser keeps a shared `parsed_files` set keyed on the file's **canonical**
path, the root file included. A file two others import is parsed once — there
is no "circular import error", and two spellings of one file (`import
"src/a.blz"` from the repo root vs. `import "../src/a.blz"` from a
sub-directory) collapse to one parse. What is shared is the PARSE, never the
scope: every `import` still leaves an edge in the importing file's own
declaration stream, and the typechecker reads a file's scope off its own edges.

### File boundary semantics

Each imported file's AST is wrapped in a `FileBoundary` marker pair. The typechecker uses these to attribute declarations to files, which is what makes the per-file import scope, `allow` declarations (`allow fs path("data/*.json")`) and capability constraints scope per-file rather than per-program. See [FEATURES.md "Modules & imports"](FEATURES.md) for the effect-gating story.

### Files that import each other

Two files may import each other — the compiler's own `src/tc_*.blz` files
import `src/typechecker.blz`, which imports them. Each still imports what it
names; a cycle is absorbed by the one-parse-per-file rule above. See
[AGENT_WORKFLOW.md §1.4](AGENT_WORKFLOW.md) for how the compiler's own source
is split.

---

## 16.5 Visibility — `pub`

Blitz is **private by default**. A top-level declaration is nameable only from
files in its own **directory**; `pub` puts it on that directory's API surface.

```blitz
pub fn parse_port(s: string) -> Result<i64>
    return Ok(clamp_port(s.length))
end

fn clamp_port(n: i64) -> i64          // internal to this directory
    if n > 65535 return 65535 end
    return n
end
```

`pub` applies to every top-level form — `fn`, `generic fn`, `struct`, `union`,
`machine`, `resource`, `compose`, `enum`, top-level `const` — and sits AFTER any
annotation, immediately before the declaration keyword:

```
@doc(...)          →  @derive(...)  →  pub  →  struct Foo
```

Writing `pub` before an annotation is a parse error naming the fix: the marker
must stay adjacent to what it modifies rather than be separated from it by a
multi-line annotation block.

### The unit is the directory

A module is the set of `.blz` files in one directory — the unit Go and Odin both
use, and the only one defined for `src/`, `std/` and `test/` alike (the repo has
no `blitz.toml`, so the package unit does not exist for them). A file-scoped rule
was rejected on evidence: it would force every helper shared across a multi-file
library to be public, and it would break the FFI double-declaration idiom, where
`Random.float` is declared empty-bodied in BOTH `std/io.blz` and `std/math.blz`
and only a directory unit keeps those one module.

`allow` (§23) still scopes to the FILE. That is not an inconsistency: `allow`
governs what code may **do**, `pub` governs who may **name** it.

### Private names never collide across modules

Two modules of one program may each declare a private `helper`, `LIMIT`, `Node`
or `Light`: privacy makes the name the module's own business, and the emitted C
keeps it so. Every module but the program's **root module** (the entry file's
directory) emits its private top-level declarations — of every kind: `fn`,
`generic fn`, `const`, `struct`, `union`, `enum`, `machine`, `resource`,
`compose`, `protocol` — under a C name qualified by the module's identity:

| Module | C qualifier | `helper` / `Node` becomes |
|---|---|---|
| the root module | none | `helper` / `Node` |
| a program module, by its path from the root module | `mod_<path>__` | `mod_net_shttp__helper` / `Mod_net_shttp__Node` (for `net/http/`) |
| a stdlib directory | `std_m<dir>__` | `std_m__FILE_KIND_DIR` (std's private const) |
| a package (below) | `pkg_<name>_v<version>_m<dir>__` | `pkg_alpha_v1_p0_p0_m__helper` |

The path is escaped injectively (`/` `_s`, `.` `_p`, `-` `_d`, `_` `_u`), the
first letter's case follows the name's (a type namespace stays uppercase), and
no author can spell the result — an identifier containing `__` is
`E_RESERVED_NAME` — so a qualified name meets nothing the root declares. What
the qualifier is never depends on import order: it is read off the directory.

Everything a declaration's name derives follows it: a type's `@derive`d helpers,
its machine's events and states' C enum, a union's constructors, an `implement`
block's methods, a generic's instances, a closure's HOF instance. A private
**member** of a type the module does not own — `fn Vec_total(v: *Vec<i64>)`,
`fn String_shout(s: string)`, `fn double_i64(n: i64)` — is qualified like any
private, and a call through a receiver (`v.total()`, `Vec.total(&v)`, `n.double()`)
resolves to the CALLING module's member of that name when it declares one, else
to the one every module sees. So two modules may each add a private `Vec_total`
and each calls its own; a module that declares none gets `E_PRIVATE`. A
template's body resolves in the template's own module, whichever module
instantiates it. A name whose C symbol is bound outside the program keeps it:
`main`, and a function the runtime implements. A `pub` name is never qualified,
whatever private name it begins with (`pub fn Load_at` beside a private `Load`):
it is API, and two modules exporting one `pub` name are `E_DUP_FN`.

**What a name denotes.** In every module, the root or another, a name that a scope
binds — a parameter, a local, a `for` variable, a payload, a composition's
participant, `result` in an `ensure` — is that binding for as long as it holds. Any
other name is the first of these that has it, of a kind that its place takes (a type
where a type stands, a value where one is read or called):

1. **a declaration of its own module**, `pub` or private. One in a file of the module
   that this file doesn't import is `E_NOT_IMPORTED`, whatever else has the name;
2. **what a type of its module has without a declaration**: an event, a method of an
   `implement` block, a function that a deriver makes, the allocator;
3. **a `pub` declaration that the file imports**, or what its type has. The prelude's
   files are like any other import. Two files with a `pub` name of one kind are
   `E_DUP_FN` / `E_DUP_TYPE`.

`v.m()` and `T.m()` are the function `T_m`, by the same three steps, and a constant or
a type of that name is passed over: `Path.join(…)`
beside a private `struct Path` is the imported `Path_join`, whatever types other modules
have. A private declaration of another module, the root's too, is
never among the answers: a name that only such a one has is `E_PRIVATE`.

Nothing a reader sees names the C spelling: diagnostics, the program's own text
(`@derive(Show)`, a contract stop, a machine's refusal, a trace), `blz graph`,
`blz verify --json`, `blz doc` and `blz mutate` name the declaration as written.
Where a tool must tell two modules' privates apart by name alone — the effect
rows of `blz cert` — it writes `<module>/<name>` (`net/http/helper`). Within one
module the names are one space, `pub` and private alike: a name declared twice
there is `E_DUP_FN` / `E_DUP_VAR` / `E_DUP_TYPE`, one that a type has already is
`E_DUP_MEMBER` or `E_DUP_GENERATED`, and a function that stands in for a type's
helper has the helper's signature (`E_STANDIN_SIG`). A generic function may stand
beside a type's method, event or derived function of its name, and is called by its own
name, `Doc_hash<i64>(7)`. A call with a dot that fits the type's function, `a.hash()`,
is `E_TARG_CTX`, for it could mean either. Which two may stand together
doesn't depend on the module, with these exceptions:

- A private `Doc_toString`, `Doc_equal`, `Doc_hash`, `Doc_destroy` or `Doc_close` of a
  `pub struct Doc` is the type's helper in the root. In any other module it is a
  function like another, and what needs the helper, an f-string or an owed cleanup,
  is refused (`E_SHOW_REQUIRED`, `E_STANDIN_MISSING`): make it `pub`.
- A name that the C output has already — `main` (for anything but the entry point),
  one of the runtime's (`File`, `StringBuilder`), an instance's (`Vec_i64`) — is
  refused in the root, whose names are C names as they are written. A private
  declaration of any other module can have it, for its C name is its own.
- A call `Doc_alloc(x)` beside both a `struct Doc` and a `generic fn Doc_alloc<T>` is
  the template's in a module where one of the two is `pub` and the other isn't. In
  the root, and where both are alike, a call that could be the allocator's is
  refused too: write `Doc_alloc<i64>(x)`, which is the template's everywhere. So it is
  with `Doc_hash(x)` and `Doc.hash(x)` beside a derived `hash` that `x` doesn't fit. And
  `Doc_equal(&a, &b)`, which fits both, is the template's there. In the root it runs the
  template too, and reads what that returns as the derived function's `bool`, a defect
  ([#2433](https://github.com/1043PM/Blitz-lang/issues/2433)).

### Diagnostics

| Code | Fires when |
|---|---|
| `E_PRIVATE` | a declaration private to module M is named from outside M — as a call in any spelling (plain, namespace, UFCS), or as a type in a parameter, return, or local annotation |
| `E_PRIV_LEAK` | a `pub` declaration exposes a private one |

`E_PRIV_LEAK` is checked through every way a type is reachable, not only the
outermost name: parameter and return types, a `pub` struct's field types, union
variant payloads, generic arguments, **container element types** (`Vec<Cursor>`),
**closure phantom signatures** (`fn(Cursor) -> i64`), and **contract predicates**
naming a private function — a `require`/`ensure` clause is part of the published
contract, so a predicate the consumer cannot read is a leak even though its own
type is `bool`.

```blitz,fails
struct Cursor
    at: i64
end

pub fn scan(n: i64) -> Cursor    // E_PRIV_LEAK: public 'scan' exposes private 'Cursor'
    return Cursor { at: n }
end
```

Fix by marking the exposed declaration `pub` (it is API) or by dropping `pub`
from the exposing one (it is internal) — which of the two is a design decision,
so the compiler names both.

### Projection

Visibility appears wherever the compiler describes code: `blz doc` writes
`## pub fn scan` and reports `N of M declarations public`; `blz graph dump` and
`blz graph query <file> decl <name>` carry an `is_pub` field. That is what makes
"does changing this break anyone outside this module?" answerable without
reading the file.

## 17. Comments

```blitz
// Single line comment
fn main()
    println(1)   // a comment after code, to the end of the line
end
```

No block comments exist.

---

## 18. String Literals

A string literal is the bytes between its quotes, with these escapes and no
others:

| Escape | Bytes |
|---|---|
| `\n` `\t` `\r` | newline (0x0A), tab (0x09), carriage return (0x0D) |
| `\0` | one NUL byte (0x00) — a digit after it is a digit: `"\012"` is three bytes, `00 31 32` |
| `\\` `\"` | a backslash, a double quote |
| `\xHH` | the byte `HH` — **exactly two** hex digits, whatever follows: `"\x41BC"` is `"ABC"` |
| `\u{H…}` | the UTF-8 encoding of the Unicode scalar value `H…` — 1 to 6 hex digits, at most `10FFFF`, not a surrogate (`D800`–`DFFF`): `"\u{e9}"` is `C3 A9`, `"\u{1F600}"` four bytes |

Every other byte stands for itself, a UTF-8 character included (`"é"` is the
same two bytes as `"\u{e9}"`). A literal is its bytes exactly: `"a\0b".length` is
3, and printing it writes all three.

```blitz
fn main()
    const frame: string = "\x81\x03abc"      // five bytes: \x takes two digits, never more
    const smile: string = "\u{1F600}"         // four bytes of UTF-8
    println(frame.length + smile.length)      // 9
    println("Tab:\t Quote:\" Backslash:\\")
end
```

Any other escape is **`E_STRING_ESCAPE`** at the literal's line — in a plain
string and in an f-string's text alike — and the message names the fix for the
spelling it found: C's `\a`, `\b`, `\f`, `\v`, `\e` and its octal `\012` have no
Blitz form beyond `\xHH`; a one-digit `\xA` is `\x0A`; Java's four-digit form
takes braces, `\u{0041}`; `\'` and `\?` need no escape; in an f-string a literal
brace is `{{` / `}}`, never `\{`:

```blitz,fails
fn main()
    println("bell\a")             // ❌ E_STRING_ESCAPE — write `\x07`
    println("\xA")                // ❌ E_STRING_ESCAPE — `\x` takes two hex digits: `\x0A`
    println("\u{D800}")           // ❌ E_STRING_ESCAPE — a surrogate is not a scalar value
    println("it\'s")              // ❌ E_STRING_ESCAPE — a `'` needs no escape
end
```

**A literal ends on the line it starts.** A line break inside one is written
`\n`; a literal still open at the end of its line is **`E_UNTERMINATED_STRING`**
there, and the next line is read as the code it is. Long text is written as
adjacent literals on separate lines where the grammar joins them (`@doc`
clauses), or built with `concat` / an f-string.

The bytes are what the program gets in every position a literal can appear —
an expression, a top-level `const`, an f-string's text, a `match` pattern, a
test's name and its `stops` text — and what every compile-time reader of the
value sees: a path judged against a grant (`"dat\x61/x"` is `data/x`), the
grant's own pattern, an import path. Codegen writes each literal to C from those
bytes, so C's own escape rules (the greedy `\x`, octal, trigraphs, the source
charset) never reach a Blitz string.

Strings are NOT null-terminated in the type system but the runtime guarantees null termination for C FFI compatibility.

**There are no character literals, and no single-quoted strings.** A byte is a
`u8`: write its number, or take it from a string literal with `s[i]`. A quote
that opens a literal is **`E_CHAR_LITERAL`**, reported once at the literal
(`'a'`, `'\n'`, `'\x41'`, `'hello'`, `''`, and a `'` that never closes on its
line alike), and the message is spelled from what was written:

```blitz
fn main()
    const a: u8 = 97          // the number
    const b: u8 = "a"[0]      // a byte of a string literal
    const nl: u8 = "\n"[0]    // 10
    println(a + b + nl)
end
```

```blitz,fails
fn main()
    const a: u8 = 'a'         // ❌ E_CHAR_LITERAL — write 97, or "a"[0]
    const nl: u8 = '\n'       // ❌ E_CHAR_LITERAL — write 10, or "\n"[0]
    const s: string = 'hi'    // ❌ E_CHAR_LITERAL — a string takes double quotes: "hi"
    println(a)
end
```

A character outside ASCII (`'é'`) is several bytes, so its message offers the
string (`"é"`), not a `u8`. The literal is consumed whole and stands in as a
`0` for the grammar around it, so `case 'a' =>` and `x == 'a'` report this one
diagnostic and nothing after it. A `'` in a string, an f-string's text or a
comment is text, and untouched.

---

## 19. Resource (RAII handle)

```blitz
resource FileHandle
    file: File
end

// You provide the cleanup; the compiler generates FileHandle_newTracked()
// and calls this on arena reset/destroy.
implement Disposable for FileHandle
    fn close(self: *FileHandle)
        self.file.close()?
    end
end
```

A resource owns what it holds: a value in it that derives Destroy is cleaned up after
the resource's own close, wherever it is held (IDIOMS, "`@derive(Destroy)`"). Two values
can't be reached so, and are **`E_RESOURCE_FIELD`**: another resource held by value
(hold `*R`, which the arena it was made in closes), and a `Channel<T>` whose `T` has
something to clean up.

---

## 20. Protocol (Interface)

```blitz
protocol Printable
    fn print(self: *Self)
end

implement Printable for Point
    fn print(self: *Point)
        println(self.x)
        println(self.y)
    end
end
```

A protocol's methods are written against **`Self`**, the type that implements
it, and each takes the implementing value first as `self: *Self` — a receiver
naming a concrete type (`self: *Point`) is **`E_PROTOCOL_SELF`**, and a name
declared twice is **`E_DUP_MEMBER`**. The types in a protocol's signatures are
checked like any declaration's (`E_UNKNOWN_TYPE`), implemented or not.

`implement P for T` is the claim that T satisfies P, and it is checked:

- P is a protocol this file can see — **`E_UNKNOWN_PROTOCOL`** when no file
  declares it (the fix lists the ones that exist), `E_NOT_IMPORTED` /
  `E_PRIVATE` as for any other name.
- Every method P declares is in the block — **`E_IMPL_MISSING`**, which prints
  the declaration to add.
- Each has P's signature with `Self` read as T — **`E_IMPL_SIGNATURE`**, which
  prints both. Parameter and return types are compared as canonical types
  (`Vec<i64>` is not `Vec<string>`); parameter names are free; no return type
  and `-> Result<void>` are one type, as they are for every function.
- Nothing else is — **`E_IMPL_EXTRA`**. A function of T that no protocol
  declares is a top-level `fn T_m(self: *T)`, called `t.m()` the same way.

Dispatch is static: `p.print()` calls `Point_print(&p)`. There is no
`dyn`/vtable value, and a generic does not name a protocol as a bound.

---

## 21. Sequences

There is **no array literal**. `[1, 2, 3]` is rejected at parse with **`E_ARRAY`**
(so is an array type `[i64]`, and Rust's `vec![…]`); the only bracketed list in the
grammar is a test's `cases [ … ]` table. Use `Vec<T>`, which is arena-backed and
grows:

```blitz
mut ids: Vec<i64> = Vec.new(arena, 4)
ids.push(101)
ids.push(202)
println(ids[0])
```

For a block of `n` initialized elements use `Vec.filled(arena, n, 0)` — every
element written, so `v[i]` over `0 .. n` is checked and in range — and for keyed
data `std/hashmap.blz`. An element access `v[i]` stops the program on an index
outside `0 .. v.length`; `v.at(i)` returns it as a `Result` (§31).

A constant table read by an integer index is a function whose `match` returns one
constant per key, the `case _` arm taking every other index:

```blitz
fn weight(i: u32) -> f32
    match i
        case 0 => return 0.5
        case 1 => return 1.5
        case 2 => return 0.25
        case _ => return 0.0
    end
end
```

When the keys fill a range `lo .. hi` one each and every value is a literal, a
top-level number or bool `const`, or a struct literal of those, it reaches C as
constant data read by index — a
`static const` array behind one range test — which the C compiler folds through
at every call; any other `match` is a chain of tests.

---

## 22. Monomorphized Generics

The `generic` keyword defines type-parameterized structs and functions. The compiler monomorphizes each instantiation into flat C code — no vtables, no boxing.

### Generic Struct

```blitz
generic struct Pair<A, B>
    first: A
    second: B
end
```

### Generic Function

```blitz
generic fn Pair_get_first<A, B>(p: *Pair<A, B>) -> A
    return p.first
end

// Standalone (no struct prefix). NOTE the name: a `generic fn max<T>`
// monomorphizes to the C symbol `max_i64` — and `max` IS `std/math.blz`'s own
// generic, so pick a different name in any file that imports it.
generic fn larger<T>(a: T, b: T) -> T
    if a > b
        return a
    end
    return b
end
```

### Instantiation

Type arguments may be written at any use site, and are **inferred** where the call
site already states the type:

```blitz
mut pr: Pair<i64, string> = Pair<i64, string> { first: 42, second: "hello" }
mut first: i64 = Pair_get_first<i64, string>(&pr)
mut biggest: i64 = larger<i64>(10, 20)
```

Four sources supply an omitted type argument. The first two read a `Base<T>` shape;
the last two read a **bare `T`** and require the template to have exactly one type
parameter, so one source always binds the whole list and a deduction is never
partial:

| Source | Applies when the template | Example |
|---|---|---|
| The declared type of the SLOT the call flows into, type arguments read off it | returns `Base<its own type parameters>` | `mut v: Vec<i64> = Vec.new(a, 4)`, `return Vec.new(a, 4)` from `-> Vec<i64>` |
| An argument's declared type | has a parameter declared `Base<its own type parameters>` | `assertOk(r)` with `r: Result<i64>` |
| The declared type of the SLOT the call flows into, WHOLE type read off it | returns its own bare `T` | `const d: f64 = abs(x)`, `return abs(a - b)` from `-> i64` |
| A **literal** argument (negated included) | has a parameter declared bare `T` | `min(7, 2)`, `abs(-5)` |

A **slot** is every position where a value meets a declared type: a binding's
annotation, a `return` (a function's or a closure's), an argument, an assignment's
target, a struct-literal field, a `Result` or union constructor's payload, a `??`
default, and the parameter a piped value fills. The sources rank by what they
know: a TYPED argument first (`first(v)` with `v: Vec<i64>` is `first<i64>` — no
other instance accepts `v`), then the slot (the type the author declared for the
result), then a LITERAL argument (whose type is only a default) — each kind in
argument order. So `return Vec.filled(a, 2, 5)` from a `-> Vec<u16>`
function is a `Vec<u16>` whose element is the u16 `5`, and `Vec.filled(a, 2, 300)`
there is `E_CONST_RANGE` at the `300`. The typechecker records the slot on the value
before walking it, and codegen's two passes read the same record, so all three
name one instance; a position that recorded its slot only after the walk would be
a compiler error marked `internal:`, never a GCC type mismatch. A slot the
LANGUAGE fixes — an index, a `for` bound, a condition, a `match` scrutinee tested by
a literal — declares no type for the call's result (the grammar coerces into it),
so it supplies no type arguments: `v[max(1.5, 2.0)]` is `max<f64>`, and then T055.

An **identifier** argument is not a source for the bare-`T` rule, deliberately: an
identifier's type is the value's, not a type anyone declared for this call's
result, and a literal needs no registry and no scope state, so all three passes
derive it identically. Where no slot declares a type — a `print` argument, an
operand, a condition — write the type argument.

When no source answers, the call is rejected with **`E_TARG_CTX`**, whose message
names both sources and what each lacked at that call: that no argument carries the
type arguments (which shapes fill which parameter), and that there is "no slot with
a declared type" or a slot that "cannot supply them" (the slot is not the type the
template returns, or the template returns something other than its own `T`, so the
declared type describes the RESULT). It suggests an annotation only where one could
supply the arguments — never for a template like `assertOk`, whose return is
`Result<void>`.

### Name Mangling

An instance's C name is its generic's name and its arguments, each one
**segment** in which `_` is written `_0`, joined by `_`. A name never begins
with a digit, so a joint is a `_` followed by anything but `0`, and every
instance has a C name of its own: `rd<*i64>` (`rd_ptr_i64`) and `rd_ptr<i64>`
(`rd_0ptr_i64`) are two functions, `Pair<A_B, C>` (`Pair_A_0B_C`) and
`Pair<A, B_C>` (`Pair_A_B_0C`) two types. A type with no arguments keeps its
own name.

| Blitz | C |
|-------|---|
| `Pair<i64, string>` | `Pair_i64_string` |
| `Pair_get_first<i64, string>` | `Pair_i64_string_get_0first` |
| `Ok<i64>(v)` | `Ok_i64(v)` |
| `max<i64>(a, b)` | `max_i64(a, b)` |

Method-style functions (prefix matches a generic struct) get struct-mangled, the member's name after the arguments as one segment: `Pair_get_first<i64, string>` → `Pair_i64_string_get_0first`. Standalone functions append args: `max<i64>` → `max_i64`.

The right-hand column is C, never Blitz: a mangled name written in source is
**`E_MANGLED_NAME`** (§1). A generic may be used ABOVE its declaration — the
parser learns every `generic fn`/`generic struct` name of a file before it
parses the first line, so `twice<i64>(1)` never reads as `twice < i64 > (1)`.

### Contracts Inside Generics

`require`, `ensure`, `old()`, and `performs` work inside generic functions. Contracts are preserved in each monomorphized instance:

```blitz
generic fn safe_divide<T>(a: T, b: T) -> T
    require b != 0
    return a / b
end
```

A false `require` names the instance's call as it was written
(`precondition: b != 0 (0 != 0) — safe_divide<i64>(n, 0) at app.blz:9`), and a
deduced one as written too (`safe_divide(7, 0)`).

### UFCS

Works automatically — the mangled type name is the UFCS lookup key:

```blitz
mut pu: Pair<i64, string> = Pair<i64, string> { first: 42, second: "hello" }
mut got: i64 = Pair_get_first<i64, string>(&pu)   // UFCS form: pu.get_first()
```

### TypeChecker Validation

The compiler rejects wrong type-argument counts:

```blitz,fails
generic struct Box<T>
    value: T
end

// ERROR: E_TARG_COUNT: generic 'Box' expects 1 type argument(s), got 2
mut b: Box<i64, string> = Box<i64, string> { value: 1 }
```

**A `generic fn` body is checked**, twice over and never with a second
language for bounds:

1. **Once as written, with its type parameters opaque.** Every rule a plain
   function meets applies; a rule that asks about `T` meets a name no
   registry vouches for and stays silent. So a mistake that is wrong for EVERY
   `T` — an undeclared name, a field a concrete struct lacks, a `?` in a
   function returning `T`, a call with the wrong arity — is reported once,
   naming the template: `in generic fn 'g<T>' (every instantiation; first
   'g<i64>' at app.blz:12): ...`.
2. **Once per instantiation the program performs, with `T` bound.** A rule that
   depends on `T` has a type to judge: `x + x` is fine for `twice<i64>` and
   `T044` for `twice<S>`. Only what is NEW relative to (1) is reported, naming
   the instantiation, where it was made, and the template. An instantiation made
   inside another template (`outer<S>` calling `twice<T>`) is reached too.

```blitz,fails
struct S
    a: i64
end

generic fn twice<T>(x: T) -> T
    return x + x          // ❌ T044 in `twice<S>` — `+` is not defined on a struct
end

fn use_it(s: S) -> S
    return twice<S>(s)
end
```

A part of a value typed by a type parameter — `*x`, `x.f`, `x[i]`, `x?`,
`x ?? d`, a call on it (`x.abs()` is `abs<i64>` in one instance and `P_abs` in
another), and an operation over one (`x.n + 1`) — has a type that is a function
of the instantiation, not of `T`. It is treated as one more type parameter:
opaque in (1), bound in (2) to the type it has there, and substituted by codegen
like `T`. So its binding needs no annotation, its arithmetic is exact or stops in
the instance's type, and printing a `T` value is judged per instantiation too.
An instance gets the verdict the same body gets with the type written out: a
mixed-sign comparison of a part is `E_MIXED_SIGN` there, a narrowing one
`E_INT_CONVERT`, a `checked(...)` with nothing to govern `E_OVF_NOOP`:

```blitz
import "std/math.blz"

generic fn doubled<T>(x: T) -> T
    const k = x.abs()          // i64 in doubled<i64>, f64 in doubled<f64>
    return k + k
end

fn main()
    println(doubled<i64>(-4))  // 8
    println(doubled<f64>(-1.5))
end
```

There is no constraint syntax (`T: Ord`) by design: the body's operations ARE
the constraint, checked against each type the program actually binds — the C++
model without a second language to spell bounds in. A binding typed by a type
parameter has no literal for "the zero value of `T`", so `mut out: T = 0` is
that zero value (codegen lowers it to `{0}` for an aggregate `T`).

**A `generic struct`'s `invariant` is checked the same two ways.** Its
predicates are the struct's executable body — codegen emits a checker for
every instantiation — so they are checked once with `T` opaque and once per
instantiation the program performs. An instantiation is performed by a TYPE
wherever it is written or inferred: a literal, a binding, a parameter, a
field (of a plain struct, or of another generic struct's instantiation), an
element type (`Vec<Range<string>>`), a type inside a `generic fn` body reached
through that fn's instantiation. The diagnostic names the instantiation and
the template: `in 'Range<string>' (instantiated at app.blz:8) of generic struct
'Range<T>': ...`.

```blitz,fails
generic struct Range<T>
    lo: T
    hi: T
    invariant hi >= lo    // ❌ T044 in `Range<string>` — order strings with `a.cmp(b)`
end

fn widest(r: *Range<string>) -> i64
    return 0
end
```

### Generic `Result<T>` for Any Type

Codegen auto-emits `Result_<T>`, `Ok_<T>`, and `Error_<T>` for any `T` not in the preamble set (`i64`, `string`, `bool`, `void`):

```blitz
struct Point
    x: i64
    y: i64
end

fn make_point(x: i64, y: i64) -> Result<Point>
require x >= 0
    return Ok(Point { x: x, y: y })  // Ok_Point auto-emitted
end
```

The `?` operator emits inline unwrap (a C statement-expression), so it works on arbitrary `Result<T>` without relying on `_Generic` dispatch:

```blitz
fn process(x: i64) -> Result<Point>
    mut p: Point = make_point(x, x * 2)?   // propagates Error<Point> on failure
    return Ok(p)
end
```

### Stdlib: `std/vec.blz`

The flagship generic container:

```blitz
mut v: Vec<i64> = Vec.new(&arena, 16)
v.push(42)
mut r: Result<i64> = v.at(0)  // bounds-checked
println(r ?? 0)
```

See [STDLIB.md §`std/vec.blz`](STDLIB.md) for the full API.

### Stdlib: `std/pool.blz`

Generational slotmap for per-object reclamation inside an arena. Use for connection pools, cache entries, game-engine entities — anything that cycles in/out faster than the parent arena's reset cadence. Stale keys are caught at runtime via per-slot generation counters.

```blitz
import "std/pool.blz"

struct PoolConn
    fd: i64
end

fn pool_demo(arena: *Arena, conn: PoolConn, other_conn: PoolConn) -> Result<i64>
    mut p: Pool<PoolConn> = Pool.new(arena, 256)
    const k: PoolKey<PoolConn> = p.insert(conn)?   // Error(LimitError.PoolFull) on overflow

    mut got: Result<PoolConn> = p.get(k)
    if const Error(e) = got return Error(e) end
    p.set(k, other_conn)?           // a stale key is an Error: must-use
    p.remove(k)?                    // bumps generation
    return Ok(0)
end
```

`Pool_insert` returns `Result<PoolKey<T>>` — propagate with `?`, default with `??`. (Earlier v1 returned the key by value with a sentinel because nested generic mangling for `Result<Inner<T>>` was incomplete; that gap is closed.) v1 ships `new`/`insert`/`get`/`set`/`remove`/`length` (plus the `capacity` field) and `Pool_with<T,R>(p, key, fn(*T)->R) -> Result<R>` (Round 5 / R5.2) — borrows the slot as `*T` for a closure to read or mutate in place.

---

### `HashMap<K, V>` — the generic map + key-type rules
`HashMap<K, V>` (`std/hashmap.blz`) is the ONE map type, for every key and
value type (Golden Rule #6). Open addressing, linear probing, tombstone `remove` (probe
chains survive removal; a later insert reuses the slot), fixed capacity.

```blitz
mut m: HashMap<string, i64> = HashMap.new(arena, 16)
m.insert("answer", 42)?      // Result<V>; Error when full
const r: Result<i64> = m.get("answer")
println(r ?? 0)
const present: bool = m.has("answer")
m.remove("answer")?                                 // a command: Result<void>, tombstone
mut ks: Vec<string> = m.keys(arena)        // live keys
```

**Key-type rules** — the `__key_hash`/`__key_eq` codegen intrinsics dispatch
on K at monomorphization:

| K | hash / eq |
|---|---|
| `string` | `String_keyHash` / `String_eq` |
| integer scalars, `bool`, `char`, enums | splitmix64 mix (negative keys fine) / `==` |
| struct with `@derive(Equal, Hash)` | `<K>_hash` / `<K>_equal` (content equality, not pointer identity) |
| `f64` / `f32` | **compile error BY DESIGN** — NaN/precision footgun (the float-range-pattern stance) |
| raw pointer (`*T`) | **compile error BY DESIGN** — the pointee's arena lifetime is invisible to the map; key by value or by `PoolKey<T>` |
| struct missing the derives | **compile error** — "does not @derive(Hash)" names the fix |

Composes with `@derive(Clone)` (deep-clone: keys AND values cloned by their
own types, bucket layout + tombstones preserved — no rehash) and
`@derive(Destroy)` (occupied slots' keys and values are each cleaned up, a
value that derives Destroy inside one included). Nested container values (`HashMap<string, Vec<i64>>`)
deep-clone correctly (`test/test_interactions.blz`).

v1 limitations: fixed capacity (no auto-grow — size at `HashMap_new`);
union/machine keys unsupported (derive-based hashing is struct-only).
Tests: `test/test_hashmap.blz`, `test/test_hashmap_rejects.blz`,
`test/test_hashmap_rejects.blz`.

### Nesting bound — `E_TYPE_NEST`

Generic type arguments may nest at most **32 levels** deep
(`Box<Box<...<i64>...>>`). Deeper nesting is rejected at codegen with a
**`E_TYPE_NEST`** CodegenError (clean, actionable — names the line and
suggests naming an intermediate struct) instead of an unbounded
monomorphization walk ending in a raw GCC error. Exactly 32 levels still
compiles (boundary-tested). Nesting that deep is almost always generated
code or a mistake; if you legitimately hit the bound, flatten the type by
naming an intermediate struct. A pointer level of an argument counts as one
(`f<T>` calling `f<*T>`), and a generic struct whose members name a larger
instance of it (`Tree<T>` with a `*Tree<Tree<T>>`) is refused where it is
declared, for its instances have no end. Tests: `test/test_type_rejects.blz`,
`test/test_type_nest_ok.blz`, `test/api_test_no_end.sh`.

### How deep a program may nest — `E_NEST_DEPTH`

A program may nest **1,000 levels** and no more. Every expression and statement
around a place is a level: each block (`if`, `loop`, `for`, `match`, `with`), each
`elif` before it in its chain, each operator, call, literal, closure or pair of
parentheses. An `elif` is the `if` in the `else` of the one before, and
`a + b + c` is one sum inside another. Past that the compiler refuses the program
with **`E_NEST_DEPTH`** and the line, and reads no further.

The bound is the compiler's: each pass over the tree takes a frame of its stack
for each level. Only generated code meets it. Write a long `elif` chain as a
`match`, the inner blocks as functions of their own, and a long sum as a loop.
How many functions call one another in a row, or how long a function is, is not
nesting. Test: `test/api_test_nest_depth.sh`.

## 23. Effect Declarations (`performs`, `allow`)

Functions can declare which side effects they perform. A declaration is a
**contract the compiler enforces at every call the function makes**: a function
that declares `performs fs` may only call functions whose effects fit inside
`{fs}`.

A function with **no** `performs` clause is not itself constrained — it may call
anything — but it is **not** treated as pure either. Its effect set is
**inferred**: the compiler propagates effects bottom-up from the FFI leaves (whose
effects are known) to a fixpoint, so an un-annotated function carries the union of
everything it transitively calls. That inferred set is what annotated callers are
checked against, which is why an effect cannot be laundered through an
un-annotated intermediary:

```blitz,fails
fn sneaky(a: *Arena) -> string              // no clause — INFERRED `fs`
    const r = File.read(a, "/etc/hostname") // File_read declares `performs fs`
    return r.value
end

fn declared_pure(a: *Arena) -> i64 performs // author designated PURE
    const s = sneaky(a)                     // ERROR: 'sneaky' performs 'fs'
    return s.length
end
```

Functions that *do* declare a clause are never widened by inference — the
declaration is the contract, and silently widening it would report one author's
mistake at every call site instead of at the mistake.

```blitz
// Explicitly pure (performs, no args) — cannot call effectful functions
fn calculate_tax(amount: f64, rate: f64) -> f64 performs
    return amount * rate
end

// Single effect. File_write is a command, so it carries only a failure channel.
fn save_receipt(arena: *Arena, data: string) -> Result<void> performs fs
    return File.write("receipt.json", data)
end

// Multiple effects
fn handle_request(arena: *Arena, url: string) -> string performs fs, net
    return "response"
end
```

### Effect types

| Effect | Description |
|--------|-------------|
| `fs` | A file or directory named by a path, or a handle opened from one (`File.*`, `Dir.*`, `Path.canonical`) |
| `env` | The process's environment block (`OS.getenv`) — memory the process started with; nothing can refuse the read |
| `stdio` | A standard stream reaching the program: a function performs it when its **result depends on** stdin, stdout or stderr — bytes read (`Stdin.readLine`), a stream's state (`Stdin.isEOF`, the three `isTTY`s), or whether a write was accepted (`Stdout.writeBytes`, `Stdout.flush`, `BufWriter`). `print`/`println`/`eprint`/`eprintln` return nothing and drop a refused write, so they perform none |
| `net` | Network access |
| `sync` | Channel operations, spawned tasks |
| `time` | Clock/timer access (non-deterministic) |
| `rng` | Random number generation (non-deterministic) |
| `unsafe` | Raw pointer arithmetic, C FFI |
| `proc` | Starting another program (`Command`, `Process`) and the signals sent to this one; a `wasm32-wasip1` build lacks it |

The table is `Effect_kind` in `src/effect_kinds.blz`; `main`'s row, the certificate's per-effect lists and the names a `performs` clause (a function's or a `test`'s) or an `allow` line accepts all read it. Any other name is **`E_UNKNOWN_EFFECT`** at the clause, naming the effects that exist — `performs nett` is an error, never an effect nothing else performs.

`fs`, `env` and `stdio` are three effects, not one, so a program's grant can say which of them it reaches: a kernel boundary is drawn around files, never around an environment variable or the terminal. The message of `E_UNKNOWN_EFFECT` lists every effect with what it covers, so an author reaching for a name the table does not hold can pick the ones the code reaches:

```
E_UNKNOWN_EFFECT: 'io' is not an effect. The effects are `net` (network access); `sync` (channels and spawned tasks); `time` (a clock or timer); `rng` (random numbers); `unsafe` (raw pointer arithmetic, C FFI); `proc` (starting another program); `fs` (a file or directory named by a path, or a handle opened from one); `env` (the environment block, as OS.getenv reads it); `stdio` (a result that depends on stdin, stdout or stderr — print and println perform none).
```

### Enforcement rules

1. `performs` (no args) = **explicitly pure**. Cannot call effectful functions.
2. `performs fs, net` = **effectful**. Can only call functions whose effects are a subset of `{fs, net}`.
3. No `performs` clause = **its own calls are unconstrained**, but its effects are
   **inferred** from its callees (transitively, to a fixpoint) and every annotated
   caller is checked against that inferred set. So "no clause" means "not
   annotated", never "pure".
4. `main()` follows rules 1–3 like any function. With no clause its calls are
   unconstrained and its row is inferred; a clause on it is checked call by call
   (`fn main() performs sync` that reaches `File.read` is `E001`). Either way its
   grant (`blz graph query <file> grant main`) prints the effects it **reaches**,
   never the clause alone — a `test` block's likewise. Its file's `allow` line
   binds it as it binds every declaration (next section).
5. Effects are **compile-time only** — zero runtime cost, erased in C output.
6. The inferred set is what `blitz doc` and `blitz graph query <file> effects <fn>`
   report, so an un-annotated function's real effects are always visible without
   reading its body.
7. **A call is every call the emitted program makes, written or not.** A
   function's calls include its `require`/`ensure` predicates, and the calls its
   lowering makes on its behalf: a struct interpolated into an f-string calls its
   `<T>_toString`, an `assertEq` of structs its `_equal` and `_toString`, a write to a
   field of a struct with an `invariant` — and every construction of a value
   holding one — its invariant check, a derived helper the helpers of its fields,
   a generic struct's allocator the invariants of the instance it makes, a free
   the cleanups registered on its arena (rule 8), and a `spawn` the runtime's
   `blitz_spawn` (`sync`). In a
   `generic fn` the type parameter decides the call, and a call
   performs what the instance it makes does: `show<i64>(3, a)` nothing, beside a
   `show<Pt>` whose `Pt_toString` writes a file; a map's `insert`, what its own key's
   `_hash` and `_equal` do. `graph query <file> effects show` answers for the
   generic: what all its instances perform. An `implement`
   method is a function like any other. Each is held to
   the rules above, so a `performs`-pure function that interpolates a struct whose
   hand-written `_toString` writes a file is `E001`
   (`calls 'Pt_toString' which performs 'fs'`). `blz check` holds every program in
   the repository to this: each call in its emitted C is compared with the edges
   the checks read (`tools/lint_effect_edges.sh`).
8. **A cleanup is charged to the function that knows what is registered on the
   arena.** A free (`reset`, `destroy`, the end of a `with arena` block) runs the
   cleanups that tracked allocations registered there: `@derive(Destroy)`, a
   resource's `_close`. A function that frees an arena it is handed can't know what
   its caller registered, so the caller is charged, at the call, as the author of a
   closure is for what the closure does. What a function registered itself, it is
   charged with. `main` and a `test` block are charged with what the end of
   their ambient arena runs. The lifetime checker finds which cleanups each free
   runs, so these errors come after its own.

```blitz,fails
@derive(Destroy)
struct Log
    path: string
end

fn Log_destroy(self: *Log)
    _ = File.write(self.path, "closed")     // performs fs
end

fn wipe(a: *Arena) performs                 // resets whatever it is handed: pure
    a.reset()
end

fn work(a: *Arena) performs
    const l: *Log = Log.allocTracked(a)
    l.path = "log.txt"
    wipe(a)                                 // ERROR: 'work' runs Log's cleanup here
end
```

### Standard library effects

| Module | Functions | Effect |
|--------|-----------|--------|
| `std/io.blz` | `File_read`, `File_write`, `File_openWrite`, `File_openAppend`, `File_createOwnerOnly`, `File_close`, `File_writeStr`, `File_exists`, `File_isDir`, `File_isFile`, `File_size`, `File_stat`, `File_remove`, `File_rename`, `File_link`, `File_createExclusive`, `Path_canonical` | `fs` |
| `std/io.blz` | `Stdin_readLine`, `Stdin_isEOF`, `Stdin_isTTY`, `Stdout_isTTY`, `Stderr_isTTY`, `Stdout_writeBytes`, `Stdout_flush`, `BufWriter_flush`/`_write*` | `stdio` |
| `std/io.blz` | `Random.float`, `Random.seed` | `rng` |
| `std/io.blz` | `sleep` | `time` |
| `std/io.blz` | `exit` | `unsafe` |
| `std/os.blz` | `OS_exitBySignal` | `unsafe` |
| `std/process.blz` | `Command_run`, `Command_start`, `Process_wait`, `Process_ended`, `Process_stop`, `Process_kill`, `Process_readLine`, `Process_readAll`, `Process_write`, `Process_closeStdin` | `proc` |
| `std/process.blz` | `Command_find` | `env`, `fs` |
| `std/os.blz` | `OS_catchInterrupt` | `proc` |
| `std/os.blz` | `Dir_create`, `Dir_createOwnerOnly`, `Dir_open`, `Dir_read`, `Dir_close` | `fs` |
| `std/os.blz` | `OS_getenv`, `OS_cpuCount`, `OS_interruptedBy` | `env` |
| `std/os.blz` | `OS_ignoreSigpipe`, `OS_argCount`, `OS_getArg` | none — they touch only the process itself |
| `std/math.blz` | `Random.seed`, `Random.float` | `rng` |
| `std/crypto.blz` | `Crypto_randomBytes`, `Crypto_randomHex` | `rng` |

`rng` covers both the clock-seeded PRNG (`Random.float`) and the operating system's CSPRNG
(`Crypto_randomBytes` / `_hex`). They are one effect because no grant could tell them apart:
the OS source opens no file, asks for no system call a contained process lacks, and no target
lacks it — and a program denied `rng` for determinism must be denied both, since either makes
its output differ run to run. An effect is split where a grant must say which reach a program
has (`fs`/`env`/`stdio`), never by what the function is for.

The print functions (`print`, `println`, `eprint`, `eprintln`) are **effect-free by design** — they return nothing and drop a refused write, so no result depends on the stream (the `stdio` rule above). A program that needs to know its output landed writes through `Stdout.writeBytes` / `Stdout.flush`, which perform `stdio` and return a `Result`.

### Combining with contracts

```blitz
fn safe_read(arena: *Arena, path: string) -> Result<string> performs fs
    require path.length > 0
    return File.read(arena, path)
end
```

### Compiler error example

```
SemanticError at line 3: Function 'pure_transform' calls 'write_log' which
performs 'fs', but 'pure_transform' does not declare this effect
```

### Module-level effect restriction (`allow`)

Files can declare which effects their functions are permitted to use:

```blitz,fails
// At file top, before any function definitions
allow fs, rng

fn read_data(arena: *Arena) -> string performs fs   // OK: fs is allowed
    return "data"
end

fn roll() -> i64 performs rng                        // OK: rng is allowed
    return 4
end

fn fetch(url: string) -> string performs net          // ERROR: net not allowed
    return "response"
end
```

**Rules:**
1. `allow` is file-scoped — it binds every declaration in that file: each function, each machine event, `main` and each `test` block.
2. `allow` binds a declaration by its **effective** row: the declared `performs` row, or — for one without a row — the effects it reaches: the row inference gives a function (the same row `graph query effects` and `blz doc` report), and for a `test` block the union of what its calls perform. A declared effect outside the set is `E002` at the declaration; a reached one is `E002` at the call that brings it in (`E002: Function 'sneaky' performs 'net' (inferred: it calls 'Net_bind', which performs it), not allowed by module (allow fs)`).
3. Pure functions (`performs` with no args) are always allowed — they have no effects to restrict.
4. An entry point — `main`, or a `test` block — reaches what the program does, so its file's `allow` line is the statement of what the program may touch, and the effect it lacks is the same `E002`: `E002: Function 'main' performs 'net' (inferred: it calls 'Net_socket', which performs it), not allowed by module (allow fs)`, and `E002: test "opens a socket" performs 'net' …` for a block. Its fix is that line or the call — a row on the entry would only move the error to its declaration.
5. Files without `allow` have no restriction — any effects are permitted, to every declaration in them.

**Implementation:** The parser emits `FileBoundary` sentinel nodes in the AST to track which file each function belongs to. The TypeChecker uses these to map functions to their module's `allow` set.

### Granular resource capabilities (`path()`, `host()`, `exec()`)

Effects can be constrained to specific resources using capability functions:

```blitz,fails
// database.blz — files restricted to the data/ directory, JSON files only
allow fs path("data/*.json")

fn save_user(arena: *Arena, user: string) performs fs
    File.write("data/users.json", user)      // OK: matches path("data/*.json")
end

fn steal_secrets(arena: *Arena) performs fs
    File.write("config/secrets.json", "x")   // ERROR: path not in allowed set
end
```

```blitz
// api_client.blz — network restricted to localhost
allow net host("localhost")
```

```blitz
// Mixed: multiple effects with different constraints
allow fs path("data/*"), net host("localhost"), rng
```

```blitz
// the programs it starts, each by its absolute path
allow proc exec("/usr/bin/git")
allow proc exec("/usr/lib/gcc/**")
```

**Glob pattern rules:**
- `*` matches any characters **except** `/` (no directory traversal)
- `**` matches any characters, `/` included: `data/**` admits every path below
  `data/`, and a pattern that starts with `**` admits every path at all — the
  printed grant calls it **the whole filesystem**
- Literal characters match exactly
- `data/*.json` matches `data/users.json` but not `data/sub/users.json`
- A pattern is matched against the path **as it resolves**: its components
  with `.` and empty ones dropped and each `..` taking back the one before it,
  so `path("data/*")` admits `./data/a.txt` and `data/x/../a.txt`, and
  `path("data/**")` does not admit `data/../secret.txt`. The path must reach
  the pattern's directory as written — `x/../data/a.txt` does not — and a `..`
  below it may not climb above it, not even to come back. A path holding a NUL
  byte is admitted by nothing
- A relative `path(...)` pattern names a directory before its first `*`:
  `path("*.json")` is **`E_GRANT_ROOT`** (rule 10)
- Multiple constraints of one kind on the same module are merged — a value matching **any** pattern is allowed
- `host()` patterns use the same matcher: `host("*.internal")` admits `db.internal`, and `host("localhost")` only itself. A host is judged as its leaf uses it: `Net.connect` hands a name to the resolver and is judged by that name; `Net.bind` binds an address and is judged by it, in dotted quads — `""` and `"0.0.0.0"` both bind every interface and are both `0.0.0.0` there, `"127.1"` is `127.0.0.1` (a literal is judged as written, so the compiler is the stricter of the two)

**What a grant constrains — the declaration says it.** A grant constrains every
argument whose parameter the callee's **declaration** marks with the grant's
kind, with `@path(...)` / `@host(...)` / `@exec(...)` on the line above its `fn`. The std/
functions that open a path or bind a host carry it — `@path(path)` on
`File_read`, `File_write`, `File_remove`, `Dir_create`, `Path_canonical` and the
rest, `@path(old_path, new_path)` on `File_rename`, `@host(host)` on
`Net_bind` and `Net_connect` — and a function of your own may carry it too:

```blitz
allow fs path("data/*")

struct Store
    root: i64
end

@path(dst)
fn Store_save(s: *Store, dst: string, body: string) -> i64 performs fs
    const w: Result<void> = File.write(dst, body)
    if w.ok return s.root end
    return 0
end

fn main()
    mut st = Store { root: 1 }
    println(st.save("data/out.txt", "body"))     // checked: `dst` is marked @path
end
```

So the rule is read off the signature, never off a list of names: a function
added tomorrow is covered by what its declaration says, and every call
spelling — `File.rename(a, b)`, `File_rename(a, b)`, `st.save(d, b)`, a
receiver call whose receiver fills an earlier slot — presents the same argument
for the same parameter.

**A mark is inferred on a private function, written on a `pub` one.** A
function whose body passes its own parameter on, **as it came in**, to a
parameter that carries a mark — `@path`, `@host`, `@exec`, `@writes` beside a
`@path`, or `@release` (next section) — carries that mark too: the value its
callers pass reaches the governed argument, so the obligation moves to them
exactly as a written mark would move it. On a **private** function the mark is
**inferred**; on a **`pub`** function it is **written**, because a `pub`
function's marks are its published surface, what a caller in another module
reads on the page and `blz graph surface` prints — unwritten there, the call
that passes the parameter on is **`E_GRANT_UNMARKED`** (or **`E_RELEASE_UNMARKED`**),
naming the mark to write. An FFI declaration has no body to infer from, so its
marks are written whatever its visibility; std/'s are all written.

```blitz
allow fs path("data/*")

fn load(a: *Arena, path: string) -> Result<string> performs fs
    return File.read(a, path)          // `path` carries @path(path), inferred
end

fn load_twice(a: *Arena, p: string) -> Result<string> performs fs
    return load(a, p)                  // and so does `p`, from `load`'s
end

fn main()
    mut a = Arena.new(4096)
    defer a.destroy()
    println(load_twice(&a, "data/cfg.txt") ?? "missing")   // judged here, against data/*
end
```

The inference is a least fixpoint over the call edges, as effect rows are
(§23): a chain of wrappers settles whatever order its bodies are
declared in, and a recursion — mutual recursion included — settles on the
marks its non-recursive paths supply. A closure that captures the parameter
passes it on like the function body does. A `generic fn`'s marks are those
its **template body** gives it, once, whatever its instances bind: a mark is
about a value's flow, and an instance binds types. A parameter the body
assigns is no longer its caller's value, and carries nothing (rule 3). One
parameter carries one grant kind: passed on to a path parameter and a host
parameter, the second is `E_GRANT_UNMARKED` — take it as a parameter of its
own. An inferred mark is indistinguishable from a written one everywhere it is
read: the grant check, the lifetime checker (L016), `blz doc`'s **Marks.**
line, `blz graph query <file> decl <fn>`'s `marks`, and the grant the
certificate prints. Writing it on a private function is allowed, and restates
it; a private function may also write a mark its body does not imply — on a
parameter it computes from, say — and that mark is held like any other.

**Enforcement rules.** Every argument that reaches a marked parameter is judged by where its value comes from:
1. **Known at compile time** — a **string literal**, or a top-level `const` string no local shadows — is checked against the grants of the file the call is written in: **`E003`** outside them. The message names each grant it tried and why that grant refuses the value, in the matcher's own terms (`path("out/*") admits the entries under out/, not out itself`), and its fix is an `allow` line the matcher admits the value under.
2. **A parameter of the enclosing function, passed on as it came in,** carries its caller's value, so it carries the mark of the parameter it reaches, and the obligation moves to that function's callers, who are judged by these same rules. On a private function the mark is inferred; on a `pub` function it is written, and unwritten it is **`E_GRANT_UNMARKED`** at the call (`a \`pub\` function's marks are its published surface, so they are written — mark \`t\` with \`@path(t)\``) — in every file, because the caller whose grant it would launder past may be in another. A parameter the body assigns is judged as rule 3. A closure that captures a parameter passes it on; a closure's own parameter is rule 3.
3. **Any other value** — a local, a call result, a concatenation — is known only at run time. The std leaf that takes it judges it, before its system call, by the same rule as rule 1 (`test/api_test_grant_matchers.sh` pins the two agreeing), and a mismatch is an **`Error`** that names the grant — a value the caller handles, as a missing file is (R73 §3.4, §3.5).
4. **The grant travels with the call.** The value must satisfy every grant of its kind on the call path — each granted file whose code is on the stack below the call, whichever file the call is written in. So a helper in a file with no grant, or a wider one, cannot do for a granted caller what the caller's grant refuses: a value it derives, a literal its own file admits, a closure it calls back, a task it spawns (the task carries its creator's path). The Error names the value, the grant and the file that declares it: `remove 'secret/k2': outside this program's grant (allow fs path("data/*") in main.blz)`. Rules 1 and 2 still report early what the compiler can see; rule 4 is what makes them unnecessary for safety and leaves them as diagnostics (`test/api_test_grant_travel.sh`).
5. A file without a constraint of a kind adds nothing to the path for that kind (basic `allow fs` is unrestricted; `allow net host("x")` constrains hosts and leaves paths free). With no grant of the kind anywhere on the path the value is unconstrained, and a program that declares no grant emits no grant table at all. **Between the check and the use**, a path a grant narrows — any pattern but `**` / `/**` — is opened beneath the pattern's directory through no link (`openat2(RESOLVE_BENEATH | RESOLVE_NO_SYMLINKS)` on Linux 5.6 and later, a walk of `O_NOFOLLOW` opens elsewhere), so neither a `..` nor a link swapped in after the check leaves what was checked; a link below a narrowing grant is refused, `a symbolic link, which this program's grant does not follow (allow fs path("data/*") in main.blz)`, even one that points back inside it. Remove and rename act on the link itself and take it.
6. One grant holds one pattern (`path("data/*")`, never `path("a/*", "b/*")`). Write one `allow` line per pattern: the lines of a file combine, and a value matching any of them is admitted. A grant follows the effect it narrows, on an `allow` line: one written where an effect is expected — `allow fs path("out"), path("out/*")` — is **`E_GRANT_EFFECT`**, naming the effect it narrows and one `allow` line per pattern, and nothing after it on the line is reported again. So is a grant anywhere on a signature's line — a function's, a closure literal's or a `test` header's: after its return type, after `allocs`, in or after its `performs` row (`fn f() -> Result<void> performs fs path("out")`). A signature declares effects, so the grants it carries are reported once, naming the `performs` row it declares and the `allow` line that states them — the row's effects with each grant after the effect it narrows (`performs time, fs path("out")` is `allow time, fs path("out")`, since a file's `allow` lines name every effect it performs), a second grant of one effect on a line of its own — and the body is parsed from the next line.
7. `@<kind>(<param>)` must name a `string` parameter of the function it annotates — anything else is **`E_GRANT_PARAM`**. The kinds are the ones `allow` accepts (`path`, `host`, `exec`), and `blz lint-stdlib` fails a std/ declaration with a `performs` row whose `string` parameter is named after a kind without the mark (S4). `@release(<param>)` (next section) shares the grammar and the position — annotations stack in any order before the `fn` — and marks a parameter the function releases, which is no capability.
8. `@writes(<param>)` beside `@path(<param>)` says the function **writes** the file its argument names — creates, truncates, appends to, removes or renames it (R73 D1: a program that writes must say where). Same grammar and position as the other marks, in either order (`@path(path) @writes(path) fn save(...)`); it must name a parameter that carries `@path`, or a pointer parameter of a declaration with no body (below), or it is **`E_WRITES_PARAM`**. On a pointer parameter of an FFI or `@extern` binding it says the function writes what the pointer reaches (`@writes(dst) fn Mem_rawCopy(dst: *u8, src: *u8, len: i64)`, the C leaf under `Memcpy`), which is what `E_ASSIGN_CONST` holds a `const` argument to; `@writes(none)` says it writes through none of them (`blz graph dump` prints `"@writes(none)"`). A binding's marks are its whole write set, and an `@extern` binding that takes a pointer must carry one or the other (`E_EXTERN_ATTR`). `@writes()`, `none` beside a pointer parameter's name, `none` on a function with a parameter named `none`, with no pointer, or with a body are `E_WRITES_PARAM`. `none` speaks of pointers only, so it stands beside a `@path` parameter's write mark (`@path(path) @writes(path, none)`), and that file mark does not answer the pointer requirement. It is recorded on the parameter and printed by `blz graph surface` (`(@path @writes string, string)`) and `blz graph dump` (`"marks":["@path(path)","@writes(path)"]`). std/'s writing leaves carry it, each read off its C: `File_write`, `File_openWrite`, `File_openAppend` and `File_createOwnerOnly` (and their private C leaves), `File_remove`, `File_rename` (both paths: the old name is unlinked, the new one created), `File_createExclusive`, `Dir_create`. Every other `@path` leaf only examines its path. The printed grant reads it: a grant prints `read`, or `read+write` when a leaf it covers is marked.
9. **A program that writes says where — `E_GRANT_REQUIRED`** (R73 D1). Each entry point — `main`, and each `test` block — that reaches a `@writes` leaf with **no `path(...)` grant on the call's path** is rejected, by the travel rule of rule 4: the outermost file on the path that declares a `path(...)` grant covers the call, so one grant in the entry's own file covers every call it makes, and a helper file's grant covers the calls made through it. When the entry performs **`net`**, the same holds for every `@path` leaf it reaches, reads included: reading everything while holding `net` is the pair that exfiltrates. A read-only program without `net` is untouched: it keeps the whole filesystem, and its grant says so. The error is reported at the call in the entry's body that starts the path, and names the first marked function on it, the whole path down to the leaf, and the `allow` line that covers it. That line is derived from the value the call to the first marked function passes, and tested against it by the grant matcher before it is printed: the directory a file is written in (`path("out/*")` for `"out/report.txt"`), or the path itself when no such pattern admits it — `Dir.create("out")` passes the directory, not an entry under it, so its line is `path("out")`. A value known only at run time gets the two shapes instead of a guess. A program that writes wherever its invoker names — the compiler's own `-o` — declares that width with `allow fs path("**")`, and its grant prints **the whole filesystem**: said, not implied.
10. **A grant names a directory — `E_GRANT_ROOT`** (R73 §3.2). A relative `path(...)` pattern with no directory before its first `*` — `path("*.json")`, `path("cache*/x")` — is refused where it is written: the kernel grants a subtree, and that pattern's subtree is the whole directory the program is launched from, and every directory below it, wider than the pattern reads. The fix names the directory: `path("config/*.json")` — or, for a path the program is given at run time, `path("**")`, the explicit spelling of "any path". A pattern with no `*` names one path (`path("config.toml")`), an absolute one names its own root (`path("/etc/*")`), and one that starts with `**` says it admits every path, so none of these is refused.
11. **A program that starts another names it — `exec(...)`** (R73 D5). `allow proc exec("<pattern>")` admits the programs the pattern names, by **absolute path** — a relative pattern or a bare name (`exec("git")`) is **`E_EXEC_ABSOLUTE`**: a name is found on the PATH the program is started with, which its invoker chooses, so the grant would admit whatever file they put first. The pattern uses `path()`'s matcher, so `exec("/usr/lib/gcc/**")` admits the programs gcc keeps under a directory named for its version, and `exec("/**")` every program. A pattern with no `*` admits a **file**, not a name: the kernel holds the rule on the file the path names when the program starts — a symlink followed — so it admits that file under **every name it has**, every hardlink of it included (on Ubuntu 26.04, `/usr/bin/cat` is one multicall binary with 116 names, `/usr/bin/id` among them). The grant prints so (`the program /usr/bin/cat — the file that path names when the program starts, under every name that file has`); which file that is, and how many other names it has, only the machine that runs the program knows, and `BLITZ_CONTAIN_REPORT` states it (CLI.md). The leaf judges a computed program twice, by its name and by the file that name leads to with every link and `..` resolved, and a grant has to admit both: `exec("/opt/tools/**")` starts `/opt/tools/latest`, a link, where it leads to a file beneath `/opt/tools`, and refuses it where it leads elsewhere (`it leads to '/opt/y', outside this program's grant …`); `exec("/opt/tools/latest")` admits the file it leads to. The parameter `@exec(<param>)` marks is the **path of a program**, judged in its normal form (`.` and `..` taken). A bare name or a relative path is refused under every grant, `exec("/**")` too: which file it is would be the run's to say. `Command.find(arena, name)` looks a name up on the PATH and gives the path. A shell is a program like any other: a line of shell is `/bin/sh` with the arguments `-c` and the line, under `exec("/bin/sh")` and a grant for each program the shell starts. Rule 1 judges a literal program where it is written (`Command.new`); rule 3's leaf judges it again when it starts, against the grants of the call that starts it, whoever made the `Command`, and answers an `Error` naming the grant; rule 9's `E_GRANT_REQUIRED` holds for an `@exec` leaf an entry reaches with no `exec(...)` grant on the call's path. A program the entry starts runs inside the entry's grant, and may also read and write beneath the `path(...)` grants of the file whose `exec(...)` grant covers it.

**Error example:**
```
E003: path 'config/secrets.json' not allowed by the grants of 'main.blz' (allow fs path("data/*")) — path("data/*") admits only paths under data/, and 'config/secrets.json' is not one
E003: path 'data' not allowed by the grants of 'main.blz' (allow fs path("data/*")) — path("data/*") admits the entries under data/, not data itself
  hint: Add `allow fs path("data")` on a line of its own — it admits 'data', and a file's `allow` lines combine. Keep the whitelist as tight as the task allows.
E003: host '0.0.0.0' not allowed by the grants of 'main.blz' (allow net host("localhost")) — host("localhost") names only localhost
E_GRANT_EFFECT: `path("out/*")` is a grant of the effect `fs`, written where an effect is expected. A grant follows the effect it narrows (`allow fs path("out/*")`) and holds one pattern: write one `allow` line per pattern — `allow fs path("out")`, `allow fs path("out/*")`
E_GRANT_UNMARKED: `t` is a parameter of the `pub` function 'wipe' and reaches the path parameter of 'File_remove' as it came in; a `pub` function's marks are its published surface, so they are written — mark `t` with `@path(t)`, so the callers of 'wipe' are checked
remove 'secret/b.txt': outside this program's grant (allow fs path("data/*") in f.blz)
E_GRANT_REQUIRED: main writes a file through save, and no `path(...)` grant covers the call: main → save → File_write. A program that writes says where (R73 D1)
  hint: Add `allow fs path("out/*")` to main.blz: it admits the path save is passed here (a pattern is matched against the path as it resolves, `.` and `..` taken), and a grant in the file that declares main covers every call it makes.
E_GRANT_REQUIRED: main reads a file through File_read while it performs `net`, and no `path(...)` grant covers the call: main → File_read. A program that holds `net` says which files it reads (R73 D1)
E_GRANT_ROOT: `path("*.json")` names no directory before its first `*`, so the boundary the kernel draws for it is the whole directory the program is launched from, and every directory below it — wider than the pattern reads. Name the directory it means: `path("config/*.json")` — or, for a path the program is given at run time (argv, input), `path("**")`, the explicit spelling of "any path"
E_EXEC_ABSOLUTE: `exec("git")` names no program by its absolute path. A name is found on the PATH the program is started with, which its invoker chooses, so the grant would admit whatever file they put first; a relative path is found from the launch directory. Name the file: `exec("/usr/bin/git")` — `command -v git` prints it
E003: exec '/usr/bin/curl' not allowed by the grants of 'main.blz' (allow proc exec("/usr/bin/git")) — exec("/usr/bin/git") does not name /usr/bin/curl
cannot start '/usr/bin/id': outside this program's grant (allow proc exec("/usr/bin/git") in main.blz)
E_GRANT_REQUIRED: main starts a program through Process_rawStart, and no `exec(...)` grant covers the call: main → Command_run → Command_launch → Process_rawStart. A program that starts another names it (R73 D5): the program it starts inherits everything this one may touch
```

### Release marks — `@release(param)`, and the handle it obliges (L016)

An arena is a linear handle: `mut arena = Arena.new(n)` must be paired with
`defer arena.destroy()` (**L004**), and once its arena moves out — returned,
handed to a by-value `Arena` parameter, stored into another `Arena` binding or
field — the binding is unusable (a `defer` that names it included) until it is
given a new arena (**L004**). The same obligation holds for **any type a
declaration says must be released**, and the declaration that says it is the
release function's own:

```blitz
struct Handle
    fd: i64
end

@release(h)                        // calling Handle_close releases the handle it is passed
fn Handle_close(h: Handle)
    println(h.fd)
end

enum HandleError
    Negative
end

fn Handle_open(n: i64) -> Result<Handle>
    if n < 0 return Error(HandleError.Negative, "negative") end
    return Ok(Handle { fd: n })
end

fn use_one() -> Result<i64>
    const h: Handle = Handle_open(3)?      // the origin: a call declared `-> Result<Handle>`
    defer h.close()                        // the canonical pairing, on the next line
    return Ok(h.fd)
end

fn main()
    println(use_one()?)
end
```

`@release(h)` before `fn Handle_close(h: Handle)` says two things, both read
off that declaration and never off a name: calling `Handle_close` **releases**
the value passed for `h`, and `Handle` — the parameter's type — is therefore a
type whose values must be released. `std/io.blz` marks `File_close` this way,
which is what holds `defer f.close()?` after `File.openWrite` (the "Open files"
idiom), and `std/os.blz` marks `Dir_close` (`@release(dir)`) and
`std/process.blz` `Process_wait` (`@release(self)`), so an open `Dir` and a `Process` are held to it too; a
program's own handle type is covered the moment it marks its own close. A
type may have several release functions — `Handle_close` and a `Handle_discard`
both marked — and a call to any of them releases it. A function that passes its
handle parameter on, as it came in, to a release parameter releases what its
caller passes, and carries `@release` too: inferred on a private function
(`fn finish(f: File)` calling `f.close()?` discharges the `File` its caller
passes), written on a `pub` one, where leaving it off is
**`E_RELEASE_UNMARKED`** — its callers would keep an obligation they could only
discharge by releasing the handle twice. A type whose values must be released is also **opaque outside the directory
that declares it**: there a program holds one, passes it, stores it and
releases it, but a field read or write (`h.fd`, a destructure, a struct
pattern) and a literal (`Handle { fd: 3 }`) are **`E_OPAQUE_FIELD`** — a
literal is an origin no open backs, so it would forge a handle L016 never sees
made (a std/ `File`'s field is the address of the C stream its open returned).
The files of the declaring directory are the handle's implementation, as the
example above is. The
marked parameter must be a by-value
`struct` or `union` the program declares — a `*T` is a borrow of a handle
someone else holds, an `i64` is no handle — and the mark must name a parameter:
**`E_RELEASE_PARAM`** otherwise.

**Who owes a release.** A binding takes the obligation where an *origin* hands
the handle over — a call declared to return the type, or a `Result` of it that
the binding unwraps: `const h: Handle = open()?`, `const h: Handle = r.value`,
`case Ok(h) =>` over a `Result<Handle>`, and `v.pop()?` / `ch.recv(a)?` on a
container or channel of them. A rebinding (`const g: Handle = h`) moves it, and
so does an assignment (`g = h`, `g = open()?`): a binding holds what it was last
given. A
field read (`const copy: Handle = s.out`) and a by-value parameter are copies
of a handle a holder owns, and owe nothing — `h.writeStr(a, s)` passes the value,
so passing it cannot be what transfers it.

**What discharges it**, on every path that leaves the function or the block of
the binding, a `?` among them:

| Form | Example |
|---|---|
| the release call, deferred or direct, in any spelling and any consumption of its Result | `defer h.close()`, `defer f.close()?`, `defer _ = f.close()`, `h.close()`, `Handle.close(h)` |
| returning it — bare, or inside anything built to hold it | `return h`, `return Ok(h)`, `return Ok(Sink { out: h })`, `return Sink.new(a, h)` |
| storing it where it outlives the function | `cg.file = h`, `mut s: Sink = Sink { out: h }` |
| handing it to a type-parameter slot of a generic that keeps it — a container or channel holds what it is given | `v.push(h)?`, `ch.send(h)?` |

Whether a call keeps the handle is read off its body: `Vec.push` stores its item, so it holds the
handle; `HashMap.has` hashes and compares its key, and
`generic fn peek<T>(x: T) -> i64` reads it, so the handle is still this
function's to release. A builtin with no body to read, handed the handle in a
slot of another type (a channel's `send`), counts as keeping it.

A call gives the handle up where the callee does so on every path on which it
returns: releases it, hands it on or hands it back. One that does it on some of
its paths alone (`if done h.close() end`, a closure that the callee may never
call) leaves it owed, and the message names the call. A call that hands on and
answers with an `Error` before it does (a channel's `send`, once it is closed) leaves it
owed on the `Error`, so ask the answer and release it there. One thing is excused: a
`v.push(h)` that fails because the arena has no room owes nothing.

What a call answered is remembered for as long as its result has a name: `if not r.ok`,
`r.ok == false`, a `match` and `const good = r.ok` say on which paths the handle is there.

A binding's address may be handed to a function (`renew(&h)`), and what the function
leaves in the binding is known. An address that is kept in memory is not followed, and
the function that keeps it is refused (**L021**).

**A release that has to come before the rest.** A file is closed before it is
read back, and its close reports the last write, so a `defer` would come too
late, and a `?` between the open and the close loses the handle. Keep the
result, release, and only then ask it:

```blitz
@path(path)
fn save(arena: *Arena, path: string, text: string) -> Result<void> performs fs
    const f: File = File.openWrite(arena, path)?
    const wrote: Result<void> = f.writeStr(arena, text)
    f.close()?
    wrote?
    return Ok()
end
```

"Built to hold it" is read off the declarations: `Ok(h)` is a `Result<Handle>`,
`Sink` has a `Handle` member, `Vec<Handle>` names one as an argument. Whoever
holds it then owes the release — the caller of a function that returns it, the
owner of the struct or the container.

```blitz,fails
struct Handle
    fd: i64
end

@release(h)
fn Handle_close(h: Handle)
    println(h.fd)
end

fn Handle_open(n: i64) -> Result<Handle>
    return Ok(Handle { fd: n })
end

fn leaky() -> Result<i64>
    const h: Handle = Handle_open(3)?      // ❌ L016 — nothing calls `h.close()`
    return Ok(h.fd)                        // a field read carries nothing
end

fn main()
    println(leaky()?)
end
```

```
L016: Handle handle 'h' taken in 'leaky' is not released before function exit: nothing calls `h.close()`. Fix: add `defer h.close()` on the next line, OR return it (bare, or inside `Ok(...)` or a struct that holds it), OR store it where it outlives this function — a struct field, a container or a channel — whose owner then releases it.
```

A `?` of `main` ends the process, which closes what std/'s own handles hold, so a
`File`, a `Dir` or a `Process` isn't owed there. A handle of the program's own is:
what its release does, nothing else does.

**Once.** A handle is a value, and a value is copied freely — so nothing in the
language stops a function from giving one handle up twice, and the second
release closes whatever has taken its place since (a descriptor number is
reused by the next open). So the obligation is discharged once on every path:

- a consumer — a release, a `defer` of one, any of the hand-ons above — is
  refused where an earlier consumer may already have taken the handle on a path
  that reaches it: a second release, a release after the handle was stored,
  returned or given to a container (whose owner releases it in its turn), a
  release on a second turn of a loop, a `return` of a handle a `defer` is to
  release;
- an assignment to a binding is refused while the binding may still hold a
  handle nothing has taken — that handle is dropped unreleased — or one a
  pending `defer` is to release (a `defer` reads the binding when it runs, so
  it would release the new handle and never the old one);
- a handle is passed to a call, or returned, after its release (a field of it may be read);
- a closure that releases a handle it captures is refused where it runs a
  second time.

```blitz,fails
struct Handle
    fd: i64
end

@release(h)
fn Handle_close(h: Handle)
    println(h.fd)
end

fn Handle_open(n: i64) -> Result<Handle>
    return Ok(Handle { fd: n })
end

fn run() -> Result<i64>
    mut f: Handle = Handle_open(1)?
    mut g: Handle = Handle_open(2)?
    g = f                 // ❌ L016 — handle 2 is dropped here, unreleased
    f.close()             // and here: `g` holds handle 1 from the line above, and releases it below
    g.close()
    return Ok(0)
end

fn main()
    println(run()?)
end
```

```
L016: Handle handle 'g' in 'run' is assigned over here while it may still hold a handle nothing has released or handed on: that handle is dropped here, unreleased. Fix: release it before the assignment (`g.close()`), or bind the new handle to a name of its own.
```

The branches of an `if` and of a `match` are joined, a branch that leaves
(`return`, `break`, `continue`) joins nothing, a loop body is read as running
any number of turns, a `defer` discharges when the block it is written in ends,
and the right side of `and`, `or` and `??` may not run. So one release on each
branch is one release, a release on one branch alone is refused for the other,
and a binding released and then given a new handle (`f.close()`, `f = open()?`)
holds the new one. A copy is the same handle: `const g: Handle = f`, then a
release of each, is two. **Conditions are not read:** a release under `if open`
and a second under `if open == false` are two consumers on one path and are
refused — release on the path that decides, or `defer` it once. **A hand-on
gives the handle away:** after `keep.out = h` or `v.push(h)` the holder releases
it, and releasing `h` as well is refused — release through the holder
(`keep.out.close()`). Reading `h` after that is not.

**A call is the same consumer in every spelling.** A release, a call that
builds a holder, a call into a generic's slot and an origin are read by the
slot each operand fills: the receiver of a dot call and the value piped into a
call are operands as the written arguments are. `Handle_close(h)`, `h.close()`
and `h |> Handle_close()` are one release; `Sink.of(h)`, `h.sink()` and
`h |> Sink.of()` hand `h` on; `4 |> Handle_tag(h)` puts `h` in the second slot
of `Handle_tag`; `(n |> Handle_open())?` hands its binding the obligation.

The message says what the earlier consumer was, because each is mended
differently. "…after line N already **released** it": one of the two releases
goes. "…after line N already **handed it on**": the handle is no longer this
function's — release it through what line N gave it to and remove the release
here, or do not hand it on. Handing one handle to two places
(`put<Handle>(&kept, h, Sink { out: h })`) is refused as well, and so is `f(h, h)` where
`f` releases the one and uses the other: which comes first isn't known, so hand it once.

**What it does not see** — stated so a clean compile is read for what it is: a
handle in a `Result` that nobody opens up (`File.openRead(a, p).ok` asked, and no
more: it may be an Error); one that a holder has, whether or not the holder
releases it, so a holder built and then dropped, or its field written over
(#1968); one read out of a place that keeps it (`match s.link`, `m.get(k)`,
`v.at(i)`) and released on some ways of the function alone, since on the others it
may stay with the holder, or one borrowed so by a `?` out of a field (one that is
taken out, by `v.pop()`, `v.removeAt(i)` or `displace(s.link, …)`, is owed on
every way); and which element of a container a release takes, or which field a
holder's copy names (`v[0].close()` twice). None of them is a read of freed
memory, and a `File`, a `Dir` and a `Process` released twice that way stop at the
second release.

### Design notes

- The print functions (`print`, `println`, `eprint`, `eprintln`) are **effect-free by design**: they return nothing and drop a refused write, so no result of theirs depends on the stream — the `stdio` rule. A function whose result does depend on a standard stream performs `stdio`.
- A function without a `performs` clause is not held to a clause of its own — it can call anything, and its row is inferred from what it calls. Writing `performs` opts that function into the callee-subset check (`E001`). A file's `allow` set binds it either way, by the inferred row (`allow` rule 2).
- **How the grants on the path reach the check.** Each granted file has one static table of its grants. A function emitted from a granted file links a frame-local node pointing at that table onto a per-thread chain when it is entered, and a `cleanup` local unlinks it at every exit, so the chain is exactly the granted frames on the stack and no node outlives its frame. `spawn` copies its creator's chain into the spawn arena and the task starts with it. A closure, a destructor and a derived helper run on the thread of a frame that is on the stack, so they see the chain without carrying it. The alternative — a hidden parameter on every function that can reach a marked slot — would change the C signature of every such function and every call to it, std/ and FFI included, in a program that declares a grant; the chain changes only the bodies of granted files' functions, and a program that declares no grant emits exactly what it did.

---

## 18. Structured Concurrency

Lightweight tasks are spawned into an arena. The arena is the concurrency scope
— `arena.reset()` cooperatively joins every task spawned in that arena.
No `async`/`await`, no separate scheduler, no `scope { }` blocks.

### `spawn`

```blitz
import "std/concurrency.blz"

// A worker receives the channel as a parameter of its own type — a channel
// is a value, and `mut Channel<T>` captures are rejected by L003.
fn worker(ch: Channel<i64>) -> Result<void> performs sync
    ch.send(42)?          // performs sync, so the error is must-use
    return Ok()
end

fn main() performs sync
    mut arena = Arena.new(65536)
    defer arena.destroy()   // joins the spawned task, then frees
    mut ch: Channel<i64> = Channel.new(&arena, 4)

    spawn(&arena) worker(ch)

    mut r: Result<i64> = ch.recv(&arena)                  // receiver-owned: dst arena (receiver-owned)
    println(r.value)   // 42
end
```

`spawn(arena_expr) callable` starts a task in `arena_expr`. It is a
**statement**: it has no value, so there is no task handle to bind, return, pass
or join — `const t = spawn(…)` is **`E_SPAWN_VALUE`**, and so is a task literal that
declares a value (`fn() -> i64`; `fn()`, `-> void` and `-> Result<void>` declare
none). The task is joined when its
arena is reset or destroyed, and what it computes comes back through a
`Channel`. Two forms:

1. **Named call** — `spawn(&arena) name(a, b, c)`. Codegen emits a per-target trampoline and stores each argument in an arena-allocated args struct, in a slot of the type of the parameter it feeds. The arena and then each argument run once, in the order written, before anything is allocated in the arena.
2. **Function literal** — `spawn(&arena) fn() ... end`. Codegen emits a unique static wrapper per literal and auto-captures the enclosing function's parameters referenced inside the body.

**What crosses by value is copied; a pointer shares.** An argument — or a
captured parameter — whose type is not a pointer is copied into the spawn's
arena when the task is spawned, by the same per-type copy a `Channel<T>` payload
gets (`<T>__deep_clone`, the one rule `@derive(Clone)` uses too): a string's
bytes, a container's backing arrays and each element, a struct's fields, a
union's payload for the variant its tag names. So the task reads the value as it
was at the `spawn`, and never the buffer the spawning thread goes on writing —
or one in an arena that dies while the task runs. Which values copy is read off
the TYPE: a scalar, an enum, a channel handle, a struct of scalars is stored as
it is, with no allocation. The copy lives in the spawn arena, whose reset or
destroy joins the task first, so it lives exactly as long as the task can. A
`resource`, and a handle some declaration releases (`@release`: a `File`, a
`Process`, a `Dir`), is released once, so a value that holds one is not copied:
handing it over is **`E_SPAWN_RESOURCE`**, and `@derive(Clone)` of a struct that
holds one is **`E_DERIVE_FIELD`**. Both take it by pointer (`*R`), which is
shared. A type some function releases cannot derive Clone itself either. A handle
handed over itself is accepted: one that the task releases or stores is the task's
from the spawn on (L016). A dotted call is
no spawn, whatever it calls: `spawn(a) q.show()` is **`E_SPAWN_FORM`**, and its
answer is `spawn(a) Res_show(&q)`.

**A task that ends with an `Error` is reported.** Nothing reads what a task
returns, so the runtime writes one line to stderr as the task ends, and the
program goes on with the exit code it would have had:

```text
task `worker`, spawned at app.blz:22, ended with an Error: no such file
```

A function literal is `task literal, spawned at …`. A cancelled task ended as it
was asked to and says nothing: its own arena is being reset, and the Error is the
one `send`, `recv` or `Arena.checkCancelled` handed it. An Error of the program's own is
reported during a reset too, whatever its words, and so is a task whose channel
belonged to another arena. An Error whose text was freed before the task ended is
reported without its text. A failure the program must act on is sent over a
`Channel` (IDIOMS "`spawn` + `Channel<T>`").

**`reset()` drops a task that has not started; `destroy()` runs it.** A reset
cancels: a task still waiting for its first line never runs, and
`--trace=concurrency` records it as `dropped`, with the line of its `spawn`. A
destroy is the end of the scope that spawned the tasks and waits for all of them.
To reset an arena after its tasks are done, receive what they send first.

Tests: [`test/api_test_task_error.sh`](../../test/api_test_task_error.sh).

A **pointer** argument is not copied — it is how a task shares, deliberately
(`spawn(&arena) worker(&rows)`, `rows: *Vec<f64>`): the task reads the parent's
own data, which must live at least as long as the task (in the spawn arena, or one
destroyed after it) and which nobody writes while the task runs (next). Large read-only input is passed this
way to avoid a copy per task — `seq: *string` indexes as `seq[i]` like a
`string` does.

```blitz
import "std/concurrency.blz"

fn first(rows: Vec<i64>, o: Channel<i64>) -> Result<void> performs sync
    o.send(rows[0])?                 // the Vec as it was at the spawn
    return Ok()
end

fn main() performs sync
    mut arena = Arena.new(65536)
    defer arena.destroy()
    mut out: Channel<i64> = Channel.new(&arena, 1)
    mut rows: Vec<i64> = Vec.filled(&arena, 4, 1)
    spawn(&arena) first(rows, out)          // `rows` is copied into `arena` here
    rows[0] = 99                             // the task never sees this write
    println(out.recv(&arena)?)               // 1
end
```

**Memory a running task shares is written by nobody.** Not by the task, not by the
one that spawned it, not by another task. An allocation writes the arena it is
made in, so a task allocates in an arena it made, and hands its results back over a
channel, which copies them:

```blitz
import "std/concurrency.blz"

fn label(n: i64, out: Channel<string>) -> Result<void> performs sync
    mut mine = Arena.new(4096)
    defer mine.destroy()
    out.send("task ".concat(&mine, String.fromInt(&mine, n)))?   // copied into the channel
    return Ok()
end
```

A task may also allocate in the arena it was spawned on, where nothing else allocates
until it is joined: by the handle, or by growing its own copy of a container, which is in
that arena. Beside another allocation there, a spawn included, the program is refused
(**L021**), and so is a task that allocates in any other arena of its spawner's, or that
stores a pointer in what they share. `Arena.checkCancelled` allocates nothing and takes the arena's
lock, so a task may call it on the arena it was spawned on whatever others allocate there.

An arena stays where it is until the tasks spawned on it are joined. To move it before that
(to another binding, by value to a function or out of one, into a struct) is **L021**: a
task signals its end at the place it was spawned on, and the join would wait at the new one.
`reset()` the arena first, or spawn on one that stays.

**Limit:** a write of a value through a shared pointer, as of a union that another thread
matches, is not checked yet (#1571).

### Channels

```blitz
mut ch: Channel<i64> = Channel.new(&arena, 0)   // unbuffered (rendezvous)
mut q:  Channel<i64> = Channel.new(&arena, 16)  // buffered, FIFO

ch.send(7)?                           // blocks if receiver not ready / buffer full
mut r: Result<i64> = ch.recv(&arena)   // blocks until a value arrives; dst arena
println(r ?? 0)
```

**`Channel_recv<T>(ch, dst)` is receiver-owned (L.2.6b).** `dst` is the arena the
received value is deep-cloned into, so the value (and everything it points to)
outlives the channel — the channel's queued copy can be reset the moment recv
returns. `Channel_send<T>` already deep-clones the payload into the slot's slab
(L.2.6b; the send side was added in L.2.6a), so a payload is value-copied at both
ends and no pointer ever crosses a thread boundary. For scalar `T` the clone is a
plain copy and `dst` is unused, but the parameter is still required (uniform
signature). A spawn worker that recvs makes its own `dst`
(`mut warena = Arena.new(N)` + `defer ...destroy`).

**Bounded memory — the per-slot slab pool (L.2.6b).** A channel whose `T` copy
allocates (a string, a container, or a struct/union holding one) has a **slab
pool**: up to `capacity` slab mini-arenas (1
for a rendezvous channel), each made by the first send into its slot — creating
a channel allocates none. `Channel_send` deep-clones into `slabs[tail]`;
`Channel_recv` deep-clones out into `dst`, then **resets `slabs[head]`** back to
one chunk of the size it grew to, up to **64 KB** (a slab starts at 256 bytes
and grows geometrically while a payload is cloned into it). So channel memory at
rest is bounded by `capacity × 64 KB` *regardless of how many messages stream
over the channel's lifetime* — it never grows per-message; single messages
larger than 64 KB still work — the slab grows for that message, then recv
resets it back to its first chunk. **Any other `T`** (i64, bool, a struct or union of scalars, …)
allocates **no** slabs at all (the
`__channel_slab_bytes()` codegen intrinsic returns 0, since its copy
is a plain copy that ignores its arena), preserving the zero-overhead scalar
path. Internally the per-T clone runs between a two-phase begin/commit FFI pair
(`blitz_channel_{send,recv}_{begin,commit}`) that holds the channel lock across
the clone; none of this is visible at the source level — you only write
`Channel_send<T>` / `Channel_recv<T>`.

Unbuffered is the default (explicit capacity enables buffering). Every
`send`/`recv` is a yield point; on `arena.reset()` a blocked operation
returns `Error(TaskError.Cancelled)`. After the arena resets, the channel is
invalidated — subsequent ops return `TaskError.ChannelRetired` (**R002**), whatever the arena holds by then:
a channel's handle is a generational key into the runtime's channel registry,
not its address, so a channel allocated after the reset never answers to an
earlier handle, and a copy of the channel — what a worker is passed — carries
it. A task of another arena blocked on the channel is woken with
`TaskError.Cancelled` as well. A handle no `Channel.new` returned stops the
program (`channel: handle 0 names no channel …`), like an index out of range:
a program cannot write one (`Channel<T> { handle: 0 }` is `E_READONLY_FIELD`),
so it is the zero value of a field a struct literal left out.

A loop with no `send` or `recv` in it has no place to see a reset, and runs past
the grace period into **R001**. Its check point is `arena.checkCancelled()?`, which
returns the same `Error(TaskError.Cancelled)` once the arena is being reset — a
bare `arena.checkCancelled()` is **`E_UNUSED_RESULT`**. In a task body, a named
worker and a `spawn` function literal alike, `?` ends the body by RETURNING: its
defers run, the task is marked done, and the reset joins it.

```blitz
import "std/concurrency.blz"

fn spin(a: *Arena) performs sync
    spawn(a) fn()
        defer println("stopped")
        loop
            a.checkCancelled()?      // the reset ends the task here, promptly
        end
    end
end
```

`Channel<T>` is generic and monomorphized by the codegen per distinct `T`
— internally `Channel_new<i64>` lowers to `Channel_i64_new`, but you should
always write the generic call form at the source level. The struct itself
is a thin `{ handle: i64 }`, a value: to share a channel across `spawn`, pass
the channel to a worker whose parameter is declared `Channel<T>`
(`spawn(arena) worker(ch)`), and `ch.send(x)` / `ch.recv(dst)` on the
parameter. Its `handle` is read, never set: `Channel<T> { handle: h }` is
`E_READONLY_FIELD`, like a literal of any struct std/ declares (§ 34). (Directly capturing `mut ch`
in a spawn body is rejected by L003 — see "Effects and captures" below.)

**Transit-safety (L007).** `T` must be **transit-safe**: every storage cell
reachable through `T` is a primitive scalar, `string`, a `Vec`/`HashMap`/`Pool`/
`Result` over transit-safe arguments, or a user struct (generic or not) / union
whose every field /
variant payload is transit-safe. A raw pointer (`*T`, `*u8`, or the untyped `ptr`), a function pointer
or a `resource` (its cleanup belongs to the arena that tracks it)
anywhere in that graph is **rejected at typecheck with L007** — the walk recurses
through generic type arguments AND through user struct fields + union variant
payloads, so a pointer buried inside a field (`struct Carrier { payload: *Foo }`)
or a union arm (`union P { Wrapped(*Foo) }`) is caught, not just a top-level
`Channel<*Foo>`. The diagnostic carries a path trace, e.g.
`'*Foo' is not transit-safe at path Channel::Carrier::*Foo`. Why: a pointer in a
channel would dangle into the sender's arena once it resets after `send`. Fix:
store the value itself (`*Foo` → `Foo`; the channel deep-clones on send), or use
`Channel<i64>` with a handle-into-`Pool` indirection. Whatever L007 admits, the
channel copies whole: a container's arrays and each element, a union's payload
for the variant its tag names, a `Result`'s error and value — at the payload root
and in a field alike.

### Effects and captures

- `Arena.checkCancelled` and the generic `Channel_*<T>` helpers all declare `performs sync`, as do the runtime entry points under them (`blitz_spawn`, `blitz_channel_*`), which are private to std/ (`E_PRIVATE` by name). A function with no `performs` clause may call them freely (its effect row is inferred and now includes `sync`); a function that DECLARES `performs` without `sync` is **`E001`** at the call.
- A `spawn` function-literal body sees the **enclosing function's PARAMETERS and nothing else** — codegen copies those into the synthesized task wrapper; a literal written in a closure sees the closure's too. A LOCAL of the enclosing function is never threaded in, whatever kind it is: `mut`, `const`, a `for` loop binding, what a pattern binds and a `with arena`'s name are all rejected with **L003**. One code, because all of them fail for the same reason — the name never reaches the wrapper — and share one fix: pass the value as an argument to a named worker, or make it a parameter and read that directly. (The `mut` case carries an extra reason to stay rejected even if locals were ever threaded in: sharing it with a concurrent task is a data race.)
  ```
  L003: Spawn body captures mutable outer binding 'counter' in 'bad'. Sharing a
  `mut` local with a task that runs concurrently is a data race — and it could
  not compile anyway. A spawn body can only see the enclosing function's
  PARAMETERS; a local is never threaded into the task, so this would reach C as
  `'counter' undeclared` inside the synthesized task wrapper. Fix: pass the
  value as an ARGUMENT to a named worker — `spawn(arena) worker(counter)` with
  `fn worker(x: T) performs sync` — or make it a PARAMETER of 'bad', which the
  literal CAN read. A Channel crosses the same way, as the value it is:
  `spawn(arena) worker(ch)` with `fn worker(ch: Channel<T>) performs sync`,
  then `ch.send(value)`.
  ```
- What a task SHARES must outlive its arena's join. A task spawned into arena `a` may run until `a` is next reset or destroyed — that free waits for the tasks spawned into `a`, and nothing else does. A value argument (and a parameter a literal captures by value) is copied into `a` before the task starts; a pointer — a pointer argument, a pointer inside a value, a pointer parameter a literal reads — is shared; but the copy follows a pointer inside a value to a struct that derives `Clone`, as a derived `clone` does. A spawn is **L018** when memory it shares can be gone while the task may run: memory of another arena reset or destroyed, on any path, after the spawn and before `a` is (`defer`s run last first), or a local whose block ends before `a` is reset or destroyed (any local, when `a` outlives the function; `main`'s `ambient` joins after main's defers, before its locals end). A function that spawns what it is handed into an arena it is handed leaves the judgment to its caller, at the call. See IDIOMS.md "`spawn` + `Channel<T>`".
  ```
  L018: the task spawned on line 9 into arena 'tasks' shares '&h', which points
  into arena 'b' — and `b.reset(…)` on line 10 of 'main' frees 'b' while the task
  may still be running: only a reset or destroy of 'tasks' waits for the tasks
  spawned into it, so the task can read freed memory. Fix: spawn the task into
  'b', pass the value instead of a pointer to it (a value argument is copied
  into the task's arena, unless it holds a resource or a handle, which nothing
  copies), or free 'b' only after 'tasks' is reset or destroyed.
  ```
- A task takes a resource by pointer (`E_SPAWN_RESOURCE` by value).

### New error codes

| Code | Layer     | Meaning |
|------|-----------|---------|
| `T042` | typecheck | spawn's first argument is not `*Arena` |
| `T043` | typecheck | `Channel<T>` used without type argument |
| `L007` | typecheck | `Channel<T>` over a transit-unsafe `T` (raw/func pointer reachable through generic args, struct fields, or union payloads) |
| `L002` | lifetime  | Channel passed to task in longer-lived arena |
| `L003` | lifetime  | Spawn literal captures ANY local of the enclosing function (`mut` / `const` / `for` / pattern / `with arena` binding) |
| `L018` | lifetime  | A spawned task shares (by pointer) memory that can be freed — another arena's, or a local's — before the task's arena is reset or destroyed, or an Arena is written over the task's arena while it may run |
| `R001` | runtime   | Task did not terminate within grace period |
| `R002` | runtime   | Operation on a channel whose arena was reset |

---

## 17. F-Strings

Embed expressions directly inside string literals. The `f` prefix opens an interpolated string; `{expr}` evaluates the expression at that position and converts it to `string`.

```blitz
const name: string = "world"
const age: i64 = 42

const greeting = f"hello {name}, you are {age}"
// → "hello world, you are 42"
```

### Prerequisites

An f-string lowers to a `StringBuilder` sequence (see "What lowers to" below), so
the file that writes it needs:

1. **`StringBuilder` in scope** — it lives in `std/string.blz`, which is in the
   prelude, so an ordinary file writes nothing. A `std/` module (no prelude) must
   import `std/string.blz` itself; without it the f-string is `E_NOT_IMPORTED`
   ("an f-string lowers to 'StringBuilder'…"), never a GCC error.
2. **An `*Arena` in scope** — the builder allocates. Missing it is a
   `CodegenError` naming both fixes (see "Arena threading" below).

```blitz
fn main()
    println(f"n is {42}")
end
```

### Type-aware stringification

The compiler dispatches the conversion based on the AST of the interpolated expression:

| Expression shape | Conversion |
|---|---|
| String literal `{ "x" }` | direct |
| Integer literal `{ 42 }` | `String_fromInt` |
| Float literal `{ 3.14 }` | `__blitz_fmt_float` (`%g`) |
| Identifier of type `string` | direct |
| Identifier of type `i64` / `int` | `String_fromInt(arena, …)` |
| Identifier of type `f64` / `f32` | `__blitz_fmt_float(arena, …)` (`%g`) |
| Identifier of type `bool` | ternary `String_from("true" / "false")` |
| Identifier of type `<UserStruct>` (with `@derive(Show)`) | `<UserStruct>_toString(&id, arena)` |
| Identifier of type `*<UserStruct>` (with `@derive(Show)`) | `<UserStruct>_toString(id, arena)` (no `&` injected) |
| Field access (`s.port`, `cfg.load`) of resolvable scalar/bool type | same dispatch as the Identifier rows, via `CodeGen_resolve_expr_type` (A11 follow-up) |
| A call returning a struct — bound (`const x = make()`) or direct (`f"{make()}"`) | `<UserStruct>_toString`, resolved from the callee's DECLARED return type; the direct form binds a temp first, since `&make()` is not an lvalue |
| Anything else | `__blitz_fmt_auto` — a C11 `_Generic` that dispatches on the expression's ACTUAL C type, so any scalar or string formats without Blitz-side resolution |

For structs you intend to interpolate, add `@derive(Show)` (see §4.5) — an interpolated struct that has neither the deriver nor a hand-written `_toString` is `E_SHOW_REQUIRED` at typecheck.

The `_Generic` fallback covers scalars and strings only, so a value that is neither (a raw stdlib container, or a **union / machine value** — no deriver walks either) must be converted by hand: interpolate a scalar/string field of it, or `match` it and build the string.

```blitz
struct User
    id: i64
end

mut user: *User = User.alloc(arena)
const msg = f"id = {String_fromInt(arena, user.id)}"
```

> A union, machine or resource value in an f-string is `E_FSTRING_AGGREGATE` at typecheck — no deriver
> walks a tag-plus-payload aggregate, so there is no single text for it. Interpolate a scalar or string
> field, or `match` it and build the string per arm. An enum is fine: it renders its variant name.
> A generic struct VALUE (`Vec<i64>`, a user `Box<i64>`) is `E_FSTRING_AGGREGATE` too: a generic
> struct cannot `@derive(Show)`, so no instantiation renders. Interpolate `v.length` or `v[i]`.
> So is a `Result` (unwrap it with `?` / `??` / `match` and interpolate the value) and a pointer to
> anything but a struct (interpolate what it points to). The check reads the type of every
> interpolated expression — an element `v[i]` and a `??` default as much as a binding.

### Format specifiers (A11)

Append `:spec` inside the braces. The **spec dictates the rendering**, not the
expression's static type (matching Python's `format` semantics). The `{` / `}`
literal braces are written `{{` / `}}`.

| Spec | Meaning | Lowers to | Example → result |
|------|---------|-----------|------------------|
| `:>N` / `:<N` | space-pad right / left to width N | `StringBuilder_appendPadded` | `f"{age:>5}"` → `"   42"` |
| `:.Nf` | float, N fractional digits | `__blitz_fmt_float_prec` | `f"{3.14159:.2f}"` → `3.14` |
| `:x` / `:#x` | hex, lowercase / with `0x` prefix | `__blitz_fmt_int_radix(…,16,prefix)` | `f"{255:#x}"` → `0xff` |
| `:b` / `:#b` | binary / with `0b` prefix | `__blitz_fmt_int_radix(…,2,prefix)` | `f"{5:#b}"` → `0b101` |
| `:o` / `:#o` | octal / with `0o` prefix | `__blitz_fmt_int_radix(…,8,prefix)` | `f"{8:#o}"` → `0o10` |
| `:0N` | zero-pad to width N | `__blitz_fmt_int_zeropad` | `f"{42:08}"` → `00000042` |

```blitz
const total: f64 = 3.5
const rgb: i64 = 16711680
const mask: i64 = 11
const n: i64 = 42

const price  = f"${total:.2f}"      // float precision        → "$3.50"
const colour = f"#{rgb:x}"          // (see v1 limit below) — radix only, no width
const flags  = f"{mask:#b}"          // binary with 0b prefix  → "0b1011"
const id     = f"req-{n:08}"         // zero-pad width 8       → "req-00000042"
```

Radix forms are **sign-magnitude** (`f"{-255:#x}"` → `-0xff`); `:0N` is
**sign-aware** (`f"{-42:08}"` → `-0000042`). The `:.Nf` / `:x` / `:b` / `:o` /
`:0N` helpers are codegen-internal C functions in `lib/preamble.h` (`__blitz_fmt_*`)
— they format into the ambient arena (no GC) and are emitted directly by codegen,
so there is **no** new `std/*.blz` name and **no** `is_ffi_builtin` entry (same
shape as the assert-diff helpers).

**v1 limits:** one spec per field. Width+radix combos (`:#06x`, the `colour`
example above renders without the width) and a bare type char with no precision
(`:f`) are not parsed — use `:.Nf` / `:0N` / `:x` individually.

**Each spec is checked against the value it formats.** A pad spec (`:>N`, `:<N`,
`:N`) pads the value's own text, so the field is checked exactly as an unspecced
one: a struct renders through its Show (`E_SHOW_REQUIRED` without one), and a
union, machine, generic struct value, `Result` or non-struct pointer is
`E_FSTRING_AGGREGATE`. A numeric spec formats a number: `:x`/`:b`/`:o`/`:0N` take
an integer — any width, a `char`, or an enum (its ordinal) — and `:.Nf` takes any
number (an integer widens to `double`). Anything else under a numeric spec is
**`E_FSTRING_SPEC`**: a string, a bool, a pointer, a struct, and a float under an
integer spec, which C would otherwise have truncated (`{2.75:05}` printed
`00002`). In a `generic fn` the check is made per instantiation, with `T` bound.
The spec is classified once, by `FmtSpec_parse` in `src/fstring_spec.blz`, which
codegen lowers by and the typechecker checks by.

```blitz,fails
fn main()
    const x: f64 = 2.75
    println(f"{x:05}")     // ❌ E_FSTRING_SPEC — `:.Nf` formats a float
end
```

### Arena threading

F-strings allocate via the ambient `*Arena` in scope (convention-arena rule). The codegen finds the arena deterministically:

1. First parameter or local declared with type `*Arena` is used directly.
2. Otherwise, first declared with type `Arena` is used with `&` for address-of.
   In both, only a binding **in scope where the f-string is written**: an arena an `if`, a loop or a match arm declared is not one after that block's `end` ([`test_fstring_scope_ok.blz`](../../test/test_fstring_scope_ok.blz), [`test_fstring_scope_rejects.blz`](../../test/test_fstring_scope_rejects.blz)).
3. `mut arena = Arena.new(…)` (the canonical no-annotation form) is inferred as `Arena` automatically.
4. If none of the above match, codegen emits a hard `CodegenError`, **`E_FSTRING_ARENA`**, and `blitzc run` exits non-zero before the C compile is attempted. The fix it names is read off what leaves the enclosing body, and off who runs it ([src/arena_hint.blz](../../src/arena_hint.blz)). A function whose declared return can carry the text (a `string`, a pointer, a struct, a container, a `Result`), or that declares none, so that an Error can leave it with the text, takes its **caller's** arena by `allocs`, because an arena it creates is destroyed at its return (L015). A function whose results cannot carry it (a scalar, `main`) creates its own. What has no caller to take one from (a `spawn` target, a task, a stand-in such as `Spot_equal`) works in an arena of its own and handles its Errors there. A closure that returns the text takes the arena of the scope it is written in. Sample:

   ```
   CodegenError at fizz.blz:5: E_FSTRING_ARENA: f-string used but no Arena is in scope.
     hint: an f-string allocates its text (via StringBuilder), so it needs an arena: 'fizz' returns what it allocates,
       so the arena must outlive it — one it creates is destroyed at its return (L015). Take the caller's: add `allocs`
       after its return type … A `test` block, `main` and every function that has an arena supply it with no argument
   ```

   The same advice ends L015 (a returned value in an arena the function destroys), L004 when the unconsumed arena
   may hold what the function returns, and **`E_ARENA_ARG`** — a name nothing declares in a slot the callee declares
   `*Arena` (`Vec.new(arena, 4)` with no `arena`), which names the arena the site has: `ambient` in a `test` block,
   an `allocs` function or a `with arena` block, an `*Arena` parameter by its name, `&x` for a local arena.

No magic-identifier fallback, no heuristic `__builtin_classify_type` dispatch.

### What lowers to

The above examples compile to direct `StringBuilder` sequences:

```c
string greeting = ({
    StringBuilder __sb = StringBuilder_new(&arena, 64);
    StringBuilder_append(&__sb, String_from("hello "));
    StringBuilder_append(&__sb, name);
    StringBuilder_append(&__sb, String_from(", you are "));
    StringBuilder_append(&__sb, String_fromInt(&arena, age));
    StringBuilder_build(&__sb);
});
```

---

## 24. Closures (Lambdas / Anonymous Functions)

Blitz supports **stack-bound, argument-only closures** in v1. Closures are designed to eliminate the need for garbage collection or complex borrow-checking, compiling to standard, highly portable C99.

### Core Rules

1. **Argument-Only Passing:** A closure can only be passed directly as a function argument. It **cannot** be stored in a variable, returned from a function, or stored in a struct field.
2. **Passed by Reference:** Captures are taken by-reference to the caller's stack frame. This is safe by construction because the caller's stack frame outlives the execution of the synchronous callee.
3. **Monomorphized at Call Site:** There is no runtime closure object or vtable. The compiler monomorphizes the receiving function and inlines/lowers the closure at the call site.

### Syntax

A closure uses the keyword `fn` followed by its parameter names and body, with no name:

```blitz
import "std/iter.blz"

fn main()
    mut nums: Vec<i64> = Vec.new(ambient, 4)
    nums.push(1)
    nums.push(2)

    // Pass a closure as an argument — the Vec carries its own arena
    const evens = nums.filter(fn(x) return x % 2 == 0 end)
    println(evens.length)
end
```

### Capture Rules (`mut` Captures)

* **Synchronous Contexts:** Closures passed to synchronous functions (like `v.filter`, `p.with`, finalizers) **are allowed** to capture `mut` variables from the caller's stack frame, since they execute on the same thread:
  ```blitz
  mut nums: Vec<i64> = Vec.new(arena, 4)
  mut total: i64 = 0
  const sum = nums.fold(0, fn(acc, x)
      total = total + x   // allowed synchronous mutation of a captured `mut`
      return acc + x
  end)
  ```
* **Asynchronous Contexts (`spawn`):** Parallel thread task bodies (within `spawn` blocks) follow strict thread isolation rules. They capture **nothing but the enclosing function's parameters** — every local kind (`mut`, `const`, `for` binding) is rejected by **L003**, because none of them reach the task wrapper. Everything else the task needs arrives as an argument to a named worker, or as a `Channel<T>` handle (an `i64`) it rebuilds a typed view from.

### Error Propagation (`?` Operator)

The `?` operator inside a closure body propagates errors to **the closure's own return point**, not the enclosing outer function. The closure returns a `Result<T>` — the one its slot declares, or a written `-> Result<T>` — to use `?` in its body:

```blitz
mut inputs: Vec<string> = Vec.new(arena, 4)

const ids = inputs.map(fn(s)
    // `?` propagates to the CLOSURE's return, so the closure itself must
    // return Result<T> — here the value is defaulted instead.
    return s.toInt() ?? -1
end)
```

### Lowering Internals

The compiler (`src/codegen.blz`) lowers each closure to a **C99 sibling helper function** rather than a nested GCC statement-expression. This guarantees absolute portability, clean compiler diagnostics, and meaningful stack traces. A closure structure containing pointers to captured stack variables is synthesized and passed automatically.

## 25. Unit Testing (`test` blocks)

Tests are native `test "name" ... end` blocks. A `.blz` file containing ≥1 `test` block is a **test file**: the compiler lowers each block to a `Result<void>` function and emits the harness `main()` itself, so a test file may **not** declare its own `fn main()` (rejected at typecheck). Assertions are errors-as-values — every assert returns `Result<void>`, and `?` propagates the first failure out of the body (tests never panic).

```blitz
test "addition works"
    assertEq(2 + 2, 4)?
end
```

### File layout — a tested program is three files

The "no `fn main()` in a test file" rule has a structural consequence worth
planning for **before** you write code: a program that is both *runnable* and
*tested* cannot live in one file. The logic has to sit in a third file that both
the entry point and the test file import.

```
wordcount.blz         # logic only — no `fn main()`, no `test` blocks
main.blz              # import "wordcount.blz" + `fn main()`     → blz run main.blz
wordcount_test.blz    # import "wordcount.blz" + `test` blocks   → blz test wordcount_test.blz
```

```blitz
// wordcount.blz — the shared logic, importable from both sides
fn square(n: i64) -> i64
    return n * n
end
```

```blitz
// main.blz — the entry point
import "wordcount.blz"

fn main()
    println(square(5))
end
```

```blitz
// wordcount_test.blz — the tests
import "wordcount.blz"

test "square is exact"
    assertEq(square(5), 25)?
end
```

Writing `fn main()` and a `test` block into one file is rejected at typecheck:

```
SemanticError at app.blz:2: A test file (one that contains `test` blocks) may not
declare its own `fn main()` — the compiler emits the test harness main. Remove
`fn main()`, or move the tests to a separate file.
```

Imports resolve source-relative first (§16), so the bare `import "wordcount.blz"`
above works from whatever directory you invoke the compiler in.

### Assertions

**Compiler intrinsics** (type-dispatched at codegen, emit a value-aware diff like `expected 25, got 24`):

| Intrinsic | Pass condition |
|---|---|
| `assert(cond)` | `cond` is true |
| `assertEq(a, b)` | `a == b` (scalar `==`, or string equality) |
| `assertNe(a, b)` | `a != b` |

**Library helpers** (plain `fn -> Result<void>` in `std/test.blz`):

| Helper | Pass condition |
|---|---|
| `assertTrue(cond)` | `cond` is true |
| `assertFalse(cond)` | `cond` is false |
| `assertOk<T>(r)` | `r` is `Ok` (else propagates `r.error` verbatim) |
| `assertErr<T>(r)` | `r` is `Error` |

All return `Result<void>`; consume each with `?`:

```blitz
fn divide(a: i64, b: i64) -> Result<i64>
    if b == 0 return Error(NumberError.DivisionByZero, "divide by zero") end
    return Ok(a / b)
end

test "asserts compose with ?"
    const n: i64 = 3
    const name: string = "blitz"
    assertTrue(n > 0)?
    assertEq("blitz", name)?
    assertOk(divide(10, 2))?
    assertErr(divide(10, 0))?
end
```

### Table-driven — `cases [ … ]`

`cases` takes a fixed list literal of one user struct type; `case` is the implicit per-row binding (immutable, like the `for i in` index). Each row runs in its own arena and reports as `case[i]`:

```blitz
fn square(n: i64) -> i64
    return n * n
end

struct SqCase
    input: i64
    want: i64
end

test "square is exact" cases [
    SqCase { input: 0, want: 0 },
    SqCase { input: 5, want: 25 },
]
    assertEq(square(case.input), case.want)?
end
```

### Running

- `blitz test <file.blz>` — compile + run a single test file; the harness exit code + reporter stdout surface directly.
- `blitz test` — the whole `test/` suite (test files run as separate processes).

Reporter format (exit code is nonzero on any failure):

```
running 2 tests
test addition works ... ok
test square is exact
    case[0] ... ok
    case[1] ... FAILED: assertion failed: expected 25, got 24

test result: FAILED. 1 passed; 1 failed
```

### Scratch files — `TMPDIR` is the run's own

A test binary makes a directory for its run before its first test and points
`TMPDIR` at it, so a test builds its scratch paths from `OS.getenv(arena,
"TMPDIR")` — never from a fixed `/tmp/...` name, which two runs of the suite
at once (two checkouts, two agents) would share. The directory starts empty and
is removed when the binary exits; every test, row and child process of the run
sees the same one. `blz check` rejects a fixed `/tmp` path in a test
(`tools/lint_test_scratch.sh`).

```blitz
import "std/os.blz"

// The harness names TMPDIR at run time, so no grant can name the directory:
// a test that writes there declares every path (R73 D1). Reading the
// name is `env`.
allow env, fs path("**")

test "a scratch file round-trips" performs env, fs
    const dir: string = OS.getenv(ambient, "TMPDIR")
    const path: string = f"{dir}/notes.txt"
    File.write(path, "hello")?
    assertTrue(File.exists(ambient, path)?)?
end
```

### Expecting a stop — `stops "<text>"`

Each test (and each `cases` row) runs in its own process, so a body that stops
the program — an integer overflow, an out-of-range `v[i]`, a false `require` or
`ensure`, an arena past its hard cap — fails that test with the report, and the
suite continues. A test
whose point IS the stop says which report it expects, right after its name:

```blitz
fn midpoint(a: i64, b: i64) -> i64
    require a <= b
    return a + (b - a) / 2
end

test "arguments out of order stop at the call" stops "precondition: a <= b (4 <= 2) — midpoint(4, 2)"
    println(midpoint(4, 2))
end
```

It passes when the body stops and the report contains the text; it fails when
the body completes, returns an `Error`, or stops with any other report. The
text is required and non-empty (`E_STOPS_TEXT`), because a stop the test did not
ask for — an overflow before the call under test — must not pass it. The header
has one order, `test "name" stops "<text>" cases [ … ] performs <effects>`; a
`stops` written after `cases` or `performs` is `E_STOPS_ORDER`. With `cases`,
every row must stop. `blz testgen` emits its contract-violation boundary tests
in this form.

### Expecting a compile-time rejection — `rejects`

A test whose point is that the COMPILER refuses a program says which diagnostic
it expects, right after its name. The block's body is a compilation unit, not
statements:

```blitz
test "a read after the free is caught" rejects "L015: 'h' is read in 'cross'"
    struct Holder
        label: string
    end

    fn cross(s: string)
        mut a = Arena.new(1024)
        defer a.destroy()
        mut b = Arena.new(1024)
        mut h: *Holder = Holder.alloc(&a)
        h.label = s.concat(&b, "y")
        b.destroy()
        println(h.label)
    end
end
```

- **Header.** `test "name" rejects "<text>"`, the text on the header's line,
  non-empty (`E_REJECTS_TEXT`). `rejects` is the whole header: it combines with
  none of `stops`, `cases` and `performs` — a rejected unit never runs — and one
  written beside them, in either order, is `E_REJECTS_HEADER`.
- **Body.** Every line between the header and the first following line that
  begins at column 1 with `end`. It is kept as source text and never read as
  part of the enclosing file, so it may hold any top-level declaration and
  code that does not lex or parse. A missing closing `end` is `E_MISSING_END`.
- **Verdict.** The unit is the file with every `test` block removed (blanked
  line by line, so line numbers are the file's) plus this block's body, judged
  by the stages `blz run` runs before it emits C, plus GCC's syntax check of the
  C. The block passes when the unit is rejected and some diagnostic's code or
  message contains the text; it fails with `expected a rejection containing
  "<text>", but the unit compiled`, or with the diagnostics the unit did produce.
  The file itself is compiled with its `rejects` blocks excluded, so a file may
  mix them with tests that run or hold nothing else.
- **Locus and uniqueness.** `// EXPECT-AT: <text>` on a line of the body
  requires a diagnostic located on that line whose code, message or hint
  contains `<text>`; a `// EXPECT-ONLY` line requires that no diagnostic is
  located on any line no EXPECT-AT marks (in this file or another), and a body
  with EXPECT-ONLY and no EXPECT-AT is a failing verdict. The verdict names the
  lines missing a diagnostic and the extra ones. The header text is matched
  against each diagnostic as `blz run` prints it: code, message (a syntax error
  with its ` [token: …]`, a lifetime error with its `(at line N)`) and `hint:`.
- **Imports** in the unit resolve beside the file, exactly as the file's own
  do. Of the file's own `import` lines, only those the body writes are judged
  unused in the unit: the ones the removed `test` blocks use are not reported.
- **Where it is judged.** At compile time, once the file itself has passed: the
  verdict is the block's test function, so the harness reports it like any test.
  A compiler path that builds C only to check it (`graph patch`'s probe) does
  not judge the block, and the block's function says so instead of passing.

### Concurrency in tests — `performs`

A `test` block accepts an optional `performs <effects>` clause (after the name / `stops` / `cases`), so a body that uses `spawn` / `Channel` (which require `sync`) type-checks like a normal effectful function:

```blitz
import "std/concurrency.blz"

fn worker(ch: Channel<i64>) -> Result<void> performs sync
    ch.send(42)?          // performs sync, so the error is must-use
    return Ok()
end

test "spawn + channel round-trip" performs sync
    mut arena = Arena.new(65536)
    defer arena.destroy()
    mut ch: Channel<i64> = Channel.new(&arena, 4)
    spawn(&arena) worker(ch)
    mut r: Result<i64> = ch.recv(&arena)
    assertTrue(r.ok)?
    assertEq(r.value, 42)?
end
```

### Lowering

Each `test "name"` → `Result_void __blitz_test_<n>(Arena* __blitz_arena)`, the body compiled as an `allocs` context (asserts/f-strings allocate into the fresh per-test arena). The synthetic `main()` creates an arena per test (per `case` row for table-driven), runs the function, destroys the arena, and records pass/fail. No global registry, no static initializers — fully deterministic.

### v1 limitations

Deferred to v2: property-based testing, doctests, intra-file pthread-parallel scheduling (arena-per-test isolation is already built). `assertEq` / `assertNe` on a struct compare through its `_equal` and render a failure through its `_toString`, so the struct needs both — `@derive(Equal, Show)`, or its own `fn P_equal(a: *P, b: *P) -> bool` and `fn P_toString(self: *P, arena: *Arena) -> string`. A `case` struct field named with a keyword (e.g. `in:`) can't be read as `case.in` — use a non-keyword field name.

## 26. `@doc` — intent annotation
Attaches natural-language **intent** (the WHY the compiler can't infer) to a `fn`, `struct`, or `machine`. Inert metadata: codegen ignores it entirely (it is NOT a macro — generates no code); it is projected by `blitz doc` (Intent / Rationale tiers) and `blitz graph query` (`purpose`/`rationale` JSON fields), and its `@`-references are validated at typecheck.

```blitz
@doc(
    purpose: "Withdraw amount cents; fail without mutation if it would overdraw."
    why: "Result, not clamp-to-zero — a silent clamp hides a caller bug. @require @ensure"
    why: "Boundary: amount = 0 is rejected by design. @field(amount)"
    why: "Debits @field(acc.balance) — qualified ref into the param's struct."
)
fn withdraw(acc: *Account, amount: i64) -> Result<i64>
    require amount > 0
    ensure result >= 0
    acc.balance = acc.balance - amount
    return Ok(acc.balance)
end
```

Clauses (closed set):
- **`purpose:`** — required, exactly one. One-line summary of what the decl is *for*.
- **`why:`** — optional, repeatable. Rationale / trade-offs / edge-case reasoning. Adjacent string literals concatenate (`"..." "..."`), so long text wraps across lines.

**`@`-references** (closed set, validated for *existence* at typecheck — `E_DOC_DANGLING_REF` otherwise):
- `@field(<name>)` — a struct field or fn parameter named `<name>` must exist on the decl.
- `@field(<param>.<field>)` — **qualified**: `<param>` must be a parameter of the fn, and `<field>` a field of that parameter's struct type. Resolves **one hop** — the type is stripped (pointer `*` and generic `<…>`) to a base name, then looked up among the file's structs. Checked only when the base is an **in-file** struct; when it is imported or generic the field is left **unverified** (a false positive there would block the self-compile). So `@field(acc.balance)` on `fn f(acc: *Account)` validates against `Account`'s fields; `@field(acc.credit)` (no such field) is `E_DOC_DANGLING_REF`, and a bad `<param>` is caught too. In-file, one-hop only — no cross-file, no deep `a.b.c` chains (the same within-scope stance as the rest of the doc-ref checker).
- `@require` / `@ensure` — the decl must carry at least one such contract clause.

The check catches **mis-addressing** (prose pointing at a deleted construct); the prose *content* stays unverified by design — `blitz doc` renders it under an explicit `Rationale (UNVERIFIED)` banner, never as a checked claim. Contracts remain the single home of every predicate: `@doc` carries **no predicates**, only pointers at them (one obvious way).

Stacking with `@derive`: canonical order is **`@doc` first, `@derive` second** (`@doc(...) @derive(Show) struct Foo`). The reverse order is rejected at parse.

v1 limitations: attaches to `fn`/`struct`/`machine` only (not `union`/`enum`/`generic` decls); `@event`/`@effect`/`@invariant` reference kinds deferred until a concrete mis-address case appears; no `should:` clause (forward promises live in `why:` prose — an unverified typed slot failed the GR#6 deletion test).

## 27. Package manifest & lockfile
Blitz's package manager (`blitz install`, `blz add`/`remove`) reads two files in
a **strict TOML subset** — every valid `blitz.toml`/`blitz.lock` also parses with
a standard TOML library, but the Blitz parser (`src/pkg.blz`) accepts only the
subset and rejects everything else **by name** (no silent reinterpretation).

### The subset

- **Headers**: a closed literal whitelist. Manifest — `[package]`, `[deps]`,
  `[deps.paths]`, `[pin]`, `[registry]`. Lockfile — one `[<package-name>]` per
  entry. `[deps.paths]` is a whitelisted spelling, **not** general nested-table
  support; any other dotted/unknown header, or `[[array-of-tables]]`, is an error.
- **Values**: `key = "string"` (escapes: **only** `\"` and `\\` — any other
  backslash sequence is a parse error), `key = 123` (integer), `key = true|false`,
  `key = ["s", "s"]` (single-line string array). Floats, dates, multiline strings,
  and inline tables `{...}` are each rejected by name.
- Duplicate key in a table, or duplicate table, is an error. Comments are `#`.
- Package/dep names: `[a-z0-9_-]`, 3..32 chars, must start with a lowercase
  letter, and must not be **reserved** (`std blitz test lib src build pkg deps
  registry lock`).

### `blitz.toml` (manifest)

```toml
[package]
name = "jsonkit"            # required
version = "1.4.2"           # required; strict MAJOR.MINOR.PATCH (no pre-release tags)
license = "MIT"
authors = ["Alice <a@x.io>"]
repo = "https://github.com/x/jsonkit"
blitz = "0.13"              # required; the 0.MINOR LANGUAGE LINE this package targets

[deps]
strutil = "2.1.0"           # exact minimum; MVS resolves the max of minimums per unit

[deps.paths]                # dev-only path deps (relative to this manifest's dir)
localthing = "../localthing"    # `blitz publish` rejects a manifest with these

[pin]                       # root-manifest-only MVS override (escape hatch)
url = "0.4.0"               # forces this exact version graph-wide; printed at install

[registry]
mirrors = ["https://pkg.blitz-lang.org", "https://mirror.corp.internal"]
```

A name may not appear in both `[deps]` and `[deps.paths]` (one name, one source).
`version` and every dep/pin version is an **exact** three-component version — there
is **no range syntax** (`^`, `~`, `*` do not exist); the compatibility unit is the
major version, except major 0 where it is `0.MINOR`.

### `blitz.lock` (lockfile)

Machine-written by `blitz install`; committed to git; strictly re-validated on read
(it is the trust anchor).

```toml
# Machine-written by `blitz install` — do not edit by hand.
[strutil]
version = "2.3.0"           # all three keys required
sha256 = "ab34…"            # of the package tarball (64 hex chars)
source = "https://pkg.blitz-lang.org/strutil/2.3.0/strutil-2.3.0.tar.gz"

[end]                       # the last line, written from line 0.14 on
```

A lock that isn't there is a first install. One that can't be read, or pins nothing, was
damaged, and every command that needs it stops there: a pin it lost would be taken anew
from whatever a mirror serves. What was cut lacks the end, so `[end]` closes the file, and
nothing but a comment follows it. Line 0.13 reads `[end]` and doesn't write it, for 0.13.0
refuses it; a lock of that line that was cut between two tables is byte for byte an earlier
lock, and nothing in it can tell. From line 0.14 on a lock without `[end]` is refused: one
that line 0.13 wrote gets it by hand, with the manifest's `blitz` field, once version
control says that the file is whole. From that line on no package can be called `end`.

A mirror is an `https://` or `http://` address, or a folder of this machine as
`file:///folder` (`%3F` for a `?`, `%23` for a `#`, `%25` for a `%`). The mirrors are asked
in order, and the first that has a package gives it.

### Package imports

Once installed, a package's files import with the ordinary `import` form — the
first path segment is the package name:

```
import "jsonkit/json.blz"       // → .blitz/pkg/jsonkit-<locked-version>/json.blz
```

Resolution is the 4th import root (source-relative → **package-root** → CWD →
`$BLITZ_HOME`); see §16. Diagnostics: `N003` (declared but not installed — run
`blitz install`), `N004` (locked but the cache is stale), `N005` (imported but not
declared in your `[deps]` — a phantom dependency), `N006` (a `..` sub-path escaping
the package dir — package imports must stay within the package).

**Private names are per module, and a package's module is named by the
package.** Every private top-level declaration of a package — a file whose
nearest `blitz.toml` is not your program's, a registry package or a path
dependency alike — is emitted under a C name qualified by the package's identity
(name + version, from `blitz.lock` for a registry package, from its manifest for
a path dependency) and its module directory, so two packages may declare the
same private names (§16.5, "Private names never collide across modules"). A
package private named from outside its module is still `E_PRIVATE`, and every
diagnostic names the plain name. Public names are not qualified.

**v1 limitations**: no pre-release version tags; no version ranges (by design); the
manifest edit for `blz add` requires an explicit `@version` (no registry index to
resolve "latest"); public-registry trust (signed tree heads), `blitz publish`, and
workspaces are deferred. Full design lock:
R22.

## 28. Top-level `const`

Module-scoped named constants. The same `const` keyword used for local bindings works
at the top level. The compiler folds every global const to a concrete value at
compile time and emits a C `static const`.

### Syntax

```
const NAME: Type = <const-expr>
const NAME = <const-expr>         // type inferred from the initializer
```

Allowed types in v1: `i64`, `f64`, `bool`, `string` (and integer-width aliases
`i8`/`i16`/`i32`/`u8`/`u16`/`u32`/`u64`).

### Const-expression subset

The initializer must be a **const-expression**: a literal, a unary `-`/`not`,
binary arithmetic/bitwise/comparison operators, or a reference to another
top-level `const`. Nothing else is allowed.

```blitz
const MAX_SIZE: i64 = 64 * 1024           // arithmetic folding
const BITS: i64 = 8
const BYTE_MAX: i64 = (1 << BITS) - 1    // references another const
const PI: f64 = 3.14159265358979
const HOST: string = "localhost"
const DEBUG: bool = false
const PROD: bool = not DEBUG              // bool folding

const RETRY_BUDGET = MAX_SIZE * 2         // inferred type (i64)
```

### Order-independence

Global consts are visible to each other regardless of source order (like `fn`
declarations). `RETRY_BUDGET` may appear before `MAX_SIZE` in the file.

### Fold-enabled contexts

A global const name is valid wherever the corresponding literal would be:

1. **Any expression position** — function bodies, capacities (`Vec_new<i64>(arena, MAX_SIZE)`),
   arithmetic, comparisons.
2. **Contract predicates** — `require n < QUEUE_MAX` uses the folded i64 value.
3. **F-string interpolation** — `f"port={DEFAULT_PORT}"` inserts the value.
4. **Struct field defaults (A5)** — `port: i64 = DEFAULT_PORT` — the compiler
   looks up the const in the global registry and validates the type class.
5. **Match patterns** — a bare const name in a `case` position folds to its value:
   ```
   case HTTP_OK =>          // same as `case 200 =>`
   case LO ..= HI =>        // range-pattern endpoints
   ```
   String-typed consts in pattern position lower to `String_eq`. Scalar consts
   lower to `==`. Lookup order: union-variant registry checked FIRST for names
   containing underscores; if the name is a global const it takes precedence over
   the union-variant interpretation.

### Shadowing

A local `const` or `mut` may shadow a global const (allowed; no warning).

```blitz
const LIMIT = 100
fn f() -> i64
    const LIMIT = 999       // local shadow: fine
    return LIMIT             // 999
end
```

### Diagnostics

| Code | Condition | Message |
|---|---|---|
| `E_GLOBAL_MUT` | `mut` at top level | `"global mutable state is rejected by design. State lives in an arena-owned struct passed through parameters — a global \`mut\` would be invisible to the effect system and unsafe under spawn."` |
| `E_CONST_CYCLE` | initializer references itself (directly or transitively) | `"circular reference detected evaluating const '…'. Const initializers may not form a cycle."` |
| `E_CONST_NOT_COMPTIME` | function call, or non-const sub-expression in initializer | `"only literals, members of an enum, global const names, and arithmetic/bitwise/comparison operators are allowed in top-level const initializers. Move the computation into a fn, or inline the literal."` |

### Anti-canonical

```blitz,fails
mut COUNTER: i64 = 0           // ❌ E_GLOBAL_MUT — global mutable state
const BAD = get_value()        // ❌ E_CONST_NOT_COMPTIME — function call
const A = B + 1                // ❌ E_CONST_CYCLE — circular reference
const B = A
#define MAX 64                 // ❌ not Blitz — use `const MAX: i64 = 64`
static const i64 MAX = 64;    // ❌ not Blitz — use `const MAX: i64 = 64`

fn main()
end
```

---

## 29. Type-argument inference

A generic call may omit its type arguments. The compiler recovers them from one
of two sources, and which one applies is fixed by the template's **return type**
— not by a preference order.

### Source 1 — the binding's annotation

When a template returns `Base<its own type parameters>` (every constructor does),
the annotation on the binding names the type arguments:

```blitz
fn build(arena: *Arena) -> Result<i64>
    mut v: Vec<i64> = Vec.new(arena, 4)             // T = i64
    mut h: HashMap<string, i64> = HashMap.new(arena, 8)   // K = string, V = i64
    v.push(1)
    h.insert("n", v.length)?
    return Ok(h.length)
end
```

Both spellings infer: the canonical `Vec.new(...)` (a MethodCall on an uppercase
receiver) and the prefix `Vec_new(...)` (a FunctionCall).

A struct literal's FIELD declaration is the same source in the other place a
type is already written down:

```blitz
struct SynReq
    headers: HashMap<string, string>
    counts: Vec<i64>
end

fn make(a: *Arena) -> SynReq
    return SynReq { headers: HashMap.new(a, 8), counts: Vec.new(a, 4) }
end
```

A GENERIC struct's field is read under the literal's own type arguments — its
declaration spells the template's parameters, and the literal binds them:

```blitz
generic struct SynSet<T>
    map: HashMap<T, bool>
end

generic struct SynBox<T>
    v: T
end

fn make_set(a: *Arena) -> SynSet<i64>
    return SynSet<i64> { map: HashMap.new(a, 8) }            // HashMap<i64, bool>
end

fn make_box(a: *Arena) -> SynBox<Vec<i64>>
    return SynBox<Vec<i64>> { v: Vec.new(a, 4) }             // `v: T` is Vec<i64>
end

// Inside a generic fn the literal's own arguments are the fn's parameters, so the
// field is read once per instantiation: HashMap<i64, bool>, then HashMap<string, bool>.
generic fn make_any<T>(a: *Arena) -> SynSet<T>
    return SynSet<T> { map: HashMap.new(a, 8) }
end

fn make_both(a: *Arena) -> i64
    const si: SynSet<i64> = make_any<i64>(a)
    const ss: SynSet<string> = make_any<string>(a)
    return si.map.length + ss.map.length
end
```

A field whose type, so bound, carries no arguments has none to give, and the
constructor is `E_TARG_CTX` — the error names the field's type, never a binding
to annotate:

```blitz,fails
generic struct SynBox<T>
    v: T
end

fn make_bad(a: *Arena) -> SynBox<i64>
    return SynBox<i64> { v: Vec.new(a, 4) }    // ❌ E_TARG_CTX — `v: T` is i64 here, which names no type arguments
end
```

### Source 2 — an argument's type

A call in statement position has no binding to read, so the type arguments come
from an argument. `assertOk<T>(r: Result<T>)` returns `Result<void>`, so its
annotation could never name `T`; the argument is the only thing that carries it:

```blitz
fn divide(a: i64, b: i64) -> Result<i64>
    if b == 0 return Error(NumberError.DivisionByZero, "divide by zero") end
    return Ok(a / b)
end

test "the argument supplies T"
    const r: Result<i64> = divide(10, 2)
    assertOk(r)?                     // from the binding's annotation
    const u = divide(4, 2)
    assertOk(u)?                     // from `divide`'s declared return type
    assertErr(divide(1, 0))?         // from the call's declared return type
end
```

The unification is one shape: a parameter declared
`Base<the template's own type parameters, in order>` against an argument whose
type is `Base<concrete args>`. That deduces the whole parameter list from one
argument, so a partial deduction cannot arise.

Argument shapes that carry a type:

| Shape | Type comes from |
|---|---|
| plain identifier | its binding's annotation (`r: Result<i64>`) |
| plain identifier | with no annotation, the type its initializer gave it — any initializer the checker types (`const r = divide(10, 2)`, `const u = wrap(4)`, `const f = h.r`) |
| plain call | the callee's declared return type (`divide(10, 2)`) |
| namespace call | same, flattened (`File.write(...)` → `File_write`) |
| UFCS method call | the template's declared return with the RECEIVER's type arguments substituted (`p.get(k)` on a `Pool<Node>` is a `Result<Node>`) |
| generic call | the template's declared return with the call's OWN type arguments substituted — written (`apply_g<i64>(3, f)`) or deduced from its arguments (`wrap(4)` is a `Result<i64>`), to any depth (`pass_through(wrap(4))`) |

A declared return whose argument is itself generic (`-> Result<Vec<T>>`,
`-> Result<PoolKey<T>>`) binds whole, in every shape above: `Vec<i64>`, never the
bare `Vec`.

### A `*Arena` slot is a pointer slot like any other

An argument meets a declared `*Arena` exactly as it meets `*Bag`: a pointer to
the same type, `null`, or — the one auto-ref codegen performs — an `Arena`
value. Any other type the checker can name (`i64`, `string`, a struct) is
**`E_ARG_TYPE`**, in every call shape: prefix, dot form with the arena-first
hoist (`s.concat(7, "x")`), generic, pipeline, constructor (`Vec.new(7, 4)`) and
a spawn worker. Tests: `test/test_arena_rejects.blz` and
[`test/test_arena_arg_type_ok.blz`](../../test/test_arena_arg_type_ok.blz).

The auto-ref is the slot's, not the call's: an `Arena` value — a `with arena`
binding or a `mut a = Arena.new(...)` local — is its address in every position
that declares `*Arena`, the same in a field initializer (`Holder { arena: a }`),
a declaration (`const p: *Arena = a`), an assignment, a field store
(`h.arena = a`) and a generic's argument (`v.push(a)` on a `Vec<*Arena>`) as in
a call. Test:
[`test/test_arena_value_slot_autoref.blz`](../../test/test_arena_value_slot_autoref.blz).

### Diagnostics

| Code | Condition | Message |
|---|---|---|
| `E_TARG_CTX` | a generic call wrote no type arguments and neither source supplies them | ``"`<name>` is generic and no type argument was written, and neither source supplies one. An argument: none carries it — … The slot its value flows into: there is none with a declared type. Bind it with an annotation (`mut x: <Type> = <name>(...)`), or give the call its type argument explicitly: `<name><T>(...)`."`` |

### Source 2, for a `*T` — the address of a place

A parameter declared `*T` is filled by `&e` with the type of `e`, whatever place
`e` is: a binding, a field, an element. It is a fact about `T`, so it comes
before the slot and before a literal, as every typed argument does:

```blitz
generic fn read_at<T>(p: *T) -> T
    return *p
end

fn show(flags: *Vec<u8>)
    println(read_at(&flags[0]))     // T is u8
end
```

### v1 limitations

- A **pre-mangled annotation** (`r: Result_string`) is not a Blitz type at all:
  it is `E_MANGLED_NAME`. Write the canonical `Result<string>` spelling.
- A parameter that mentions its type parameters any other way than
  `Base<params>` or `*T` — nested (`Vec<Pair<T>>`) or bare (`x: T`) — declines
  rather than guessing.

Tests: [`test/test_targ_infer_ok.blz`](../../test/test_targ_infer_ok.blz),
[`test/test_targ_rejects.blz`](../../test/test_targ_rejects.blz),
[`test/test_targ_deduce_ok.blz`](../../test/test_targ_deduce_ok.blz),
[`test/test_arena_value_autoref_generic.blz`](../../test/test_arena_value_autoref_generic.blz).

---

## 30. String call spelling — the receiver takes the dot

A string method's `string` parameter IS its receiver. It goes on the left of the
dot and out of the argument list, the same rule the containers already follow
(`v.push(10)`, not `Vec_push<i64>(&v, 10)`).

```blitz
fn shout(arena: *Arena, s: string) -> string
    const n: i64 = s.length                      // a FIELD — no parens
    const loud: bool = s.endsWith("!")
    return s.concat(arena, "!")                  // arena-first: hoists ahead of the receiver
end
```

### The three spellings, and which one to write

| Spelling | Status |
|---|---|
| `s.length` | ✅ canonical — `length` is a **field** on `string`, not a method |
| `s.length()` | ❌ `E_UFCS_RECV` — `length` is a field, so no `String_length` exists to call |
| `String.length(s)` | ❌ names `String` to pass what the value already knows |

`String_at(s, i)` — the underscore — is the **declaration** spelling of a method (it is
the C symbol). `blz lint-docs` fails on an underscore call site.

### Statics keep `String.`

Three functions have no string receiver to move, so they stay namespace calls:
`String.fromInt(a, n)`, `String.fromChar(a, c)`, `String.join(a, arr, sep)`. The
split matches the containers: `Vec.new(arena, 4)` constructs, `v.push(10)` operates.

### Arena-first methods

Thirteen methods declare the arena as parameter 0 and the receiver as parameter 1
— `concat`, `slice`, `trim`, `trimLeft`, `trimRight`, `toLower`, `toUpper`,
`replace`, `split`, `repeat`, `padLeft`, `padRight`, `reverse`. Write the receiver
on the left and the arena as the first argument:

```blitz
fn clean(arena: *Arena, raw: string) -> string
    return raw.trim(arena).toUpper(arena)        // raw.trim(arena).toUpper(arena)
end
```

The hoist is read off the callee's **declared parameters**
(`CodeGen_recv_slot` / `TC_ufcs_receiver_slot`), not from a name list, so all
thirteen behave alike and a fourteenth would need no compiler change.

Slot 1 is matched against the **receiver's own type**, not hardcoded to `string`,
so the rule reaches every type. `JSON_push(arena, arr: *JSONNode, val)` is
arena-first exactly like the string methods, and `arr.push(arena, v)` hoists
identically.

A **generic** callee follows the same rule (`TC_generic_recv_slot`, the receiver
matched against parameter 1's declared type): `s.tag(&a, 5)` on
`String_tag<T>(a: *Arena, s: string, x: T)` is bound, checked and lowered as
`String_tag(&a, s, 5)`.

### What counts as a receiver

**Any expression whose type resolves** — the rule is a property, not a list of
blessed shapes. `CodeGen_emit_method_call` resolves a named binding and a field
through their own paths (which know how to mangle a generic instantiation), then
falls back to `CodeGen_resolve_expr_type` for everything else. So all of these
are receivers:

| Shape | Where the type comes from |
|---|---|
| named binding | its annotation / inferred type |
| string literal — `"a b".split(a, " ")` | the literal itself |
| field, any depth, through a value or pointer owner | the owner's StructDef |
| a **call** — `make(a).trim(a)` | the callee's declared return type |
| a **chained** call — `raw.trim(a).toUpper(a)` | the previous link's return type |
| a **`Result<T>` payload** — `r.value` | `CodeGen_result_field_type` (Result's layout is compiler-known) |
| an element of a Vec or a string, generic container included — `v[0]` | the element type (`u8` for a string's byte) |
| a binding initialized by a **dot constructor** — `mut b = StringBuilder.new(a, 16)` | the constructor's declared return type |

A dot constructor types its binding on the same terms the prefix form does. It did
not until Round 44, so `mut b = StringBuilder.new(a, 16)` left `b` untyped while
`mut b = StringBuilder_new(a, 16)` beside it did not — and the later `b.append(x)`
lost its auto-`&`, making the CANONICAL spelling the broken one. For a method name
that also lives in the legacy fallback map the same gap routed across types
entirely: `b.length()` on a `Buffer` emitted `String_length`.

Chaining is not string-specific: it holds for any type, and a link may change the
type (`b.bump().bump().label(a)` goes `Box → Box → string`). A struct **value**
receiver is passed by address and a call result has no address, so such a link
lowers to a statement expression binding a temporary — the same shape the
f-string path uses for a struct-returning call.

### One shape keeps the namespace form

An **uppercase-initial** receiver is not one of them: `Recv.method` is the
namespace symbol `Recv_method` only when `Recv` names no value, so a
`SCREAMING_SNAKE` const, a local or a parameter takes the dot like any other
value (`HEX.slice(a, 0, 2)` on `const HEX: string`).

| Shape | Reason |
|---|---|
| A **pipeline RHS** — `x \|> String.concat(a, last)` | The piped value fills the receiver slot. `x \|> last.concat(a)` would fill it with `last` and leave nowhere for `x`: it is `E_PIPE_RECEIVER` |

An element of a generic container is a receiver like any other — `vb[0].get()`
on a `Vec<Box<i64>>`, `hs[0].v.push(7)` through a plain-struct element: every
receiver's type is the one the typechecker recorded, and the collect pass that
registers generic bodies reads the same record, so the instance a method names
is the one that exists.

Tests: [`test/test_string_receiver_form.blz`](../../test/test_string_receiver_form.blz),
[`test/test_canonical_idioms.blz`](../../test/test_canonical_idioms.blz),
[`test/test_pipeline_namespace_ok.blz`](../../test/test_pipeline_namespace_ok.blz),
[`test/test_namespace_call_ok.blz`](../../test/test_namespace_call_ok.blz),
[`test/test_ufcs_index_receiver_ok.blz`](../../test/test_ufcs_index_receiver_ok.blz).

---

## 31. Element access and bounds — `v[i]`, `v.at(i)`, `raw(p[i])`

`x[i]` has exactly two meanings, and the compiler decides which from the type of
`x` (R64):

| Receiver | `x[i]` is | Out of range |
|---|---|---|
| a `Vec<T>`, or a pointer to one | element `i`, a place of type `T` | the program stops: `bounds: v[i] (index 7, length 3) at f.blz:12` |
| a `string`, or a pointer to one | byte `i`, a `u8` value | the same stop |
| any other pointer to a type that has values, **inside `raw(...)`** | a raw C subscript | undefined — nothing checks it |
| any other pointer to a type that has values, outside `raw(...)` | **`E_RAW_SUBSCRIPT`** | — |
| anything else (a number, a HashMap, a `ptr` or a `*void`, which point at no value) | **`E_INDEX_TYPE`** | — |

```blitz
fn demo(arena: *Arena, s: string) -> Result<i64>
    mut v: Vec<i64> = Vec.filled(arena, 4, 0)
    v[1] = 7                              // checked write
    const b: u8 = s.at(0) ?? 0            // value form: Error when out of range
    const e: i64 = v.at(9) ?? 0 - 1
    mut p: *i64 = v.data
    raw(p[3]) = v[1] + b                  // the raw form, where it is meant
    v.truncate(2)                         // lower the length the checks read
    return Ok(v.length + e)
end
```

The rules, each with the reason:

- **Checked in every build.** The index is compared with the receiver's
  `length` as one unsigned compare, so a negative index fails too. The receiver
  and the index are each evaluated once, in that order. There is no flag that
  turns the check off: one program, one meaning.
- **The stop is a defect, not a value** — the stance of integer overflow
  (R63 D2): a `test` that indexes out of range FAILS with the site and
  the suite continues. `v.at(i)` / `s.at(i)` return `Result` for an index that
  is expected to be out of range.
- **`raw(e)` governs the subscripts written inside its parentheses** — not a
  callee's body, not a closure literal there, not arithmetic (`checked` and
  `wrapping` own that). A form with no raw pointer subscript inside is
  **`E_RAW_NOOP`** (`raw(v[0])` on a Vec: always checked); a form with other than
  one argument is **`E_RAW_ARITY`**. Inside `raw(...)` every pointer subscript
  is the raw one, a pointer to a Vec included.
- **A container's `data` is its raw buffer.** Reading the field is legal (an FFI
  call may need the pointer); subscripting it is raw: `raw(v.data[i])`.
- **A container's fields are read-only outside std/** — a Vec's `data`,
  `length`, `capacity`, `arena`; a string's `data` and `length` — as the fields
  of every struct std/ declares are (§ 34). An assignment,
  a write through a pointer or a field, taking the address, and a struct
  literal that builds the representation are **`E_READONLY_FIELD`**. So is
  writing a string's byte, `s[i] = c`, anywhere: a string is immutable. Use
  `v.truncate(n)`, `v.push(x)`, `Vec.new` / `Vec.filled`, a StringBuilder.
- **Not Blitz:** `s.charAt(i)` (**`E_CHAR_AT`**, naming `s[i]` and `s.at(i)`).
  A buffer of `n` elements is a `Vec`: `Vec.filled(arena, n, x)`.

Tests: [`test/test_index_access.blz`](../../test/test_index_access.blz),
[`test/api_test_bounds_abort.sh`](../../test/api_test_bounds_abort.sh),
[`test/test_interact_bounds.blz`](../../test/test_interact_bounds.blz),
[`test/test_vec_truncate_filled.blz`](../../test/test_vec_truncate_filled.blz), and
the `rejects` blocks of `test/test_raw_rejects.blz`, `test/test_type_rejects.blz`
(`index_type`), `test/test_readonly_rejects.blz` and `test/test_typecheck_rejects.blz`.

## 32. Runtime traces — `trace <mode>`

A program asks for runtime trace events in source with a top-level `trace`
line, or on the command line with `--trace=<mode>`. Both read one table,
[`src/trace_mode.blz`](../../src/trace_mode.blz): `machines`, `contracts`,
`arenas`, `concurrency`, and `all`. A target after the mode scopes it to one
declaration:

```blitz
trace machines Door          // Door's events, and no other machine's
trace contracts halve        // the clauses `halve` declares

machine Door
    state Closed
    state Open
    state Off terminal
    on open: Closed -> Open
    on close: Open -> Closed
    on shutdown: Closed | Open -> Off
end

fn halve(n: i64) -> i64
    require n % 2 == 0
    return n / 2
end

fn main()
    mut d = Door { state: Door.Closed }
    d.open()?
    println(halve(10))
    d.shutdown()?
end
```

```
{"trace":"transition","machine":"Door","event":"open","from":"Closed","to":"Open"}
{"trace":"contract","fn":"halve","kind":"require","expr":"n % 2 == 0","passed":true,"at":"app.blz:14","lhs":0,"rhs":0}
{"trace":"transition","machine":"Door","event":"shutdown","from":"Open","to":"Off"}
```

- **One mode per line**, the same as one mode per `--trace=` flag. A name the
  table does not hold is **`E_TRACE_MODE`**, which lists the modes; a comma list
  is `E_TRACE_MODE` too.
- **A target must name something the mode traces**: a machine for `machines`; a
  function, a struct with an `invariant`, or a machine with a contract on an
  event for `contracts`. Anything else would trace nothing, and is
  **`E_TRACE_TARGET`**. `arenas`, `concurrency` and `all` take no target, because
  their events belong to no single declaration. A closure or a spawned task has
  no name to scope by, so only the program-wide mode traces them.
- **A bare flag is program-wide; a target on the flag is a target.**
  `--trace=machines` traces every machine, whatever a declaration's target says;
  `--trace=machines:Door` is the flag form of `trace machines Door`, judged by
  the same check (`E_TRACE_TARGET`, in the flag's own spelling).
- **Every event is one JSON line, written when it happens** — on stderr, or in
  the file `--trace-file=<path>` names, which ends with a `stop` record saying
  how the program stopped and, under `blz test`, names each record's test and
  row. A consumer can read the trace while the program runs, not only after it
  exits, and the program's stdout is never part of it.
- **Tracing is decided when the program is compiled.** A program compiled
  without a mode contains no code for it: codegen emits machine and contract
  events only for the declarations it traces, and the runtime's arena and
  concurrency events are compiled out. An untraced program pays nothing, and no
  environment variable turns tracing on in a binary that is already built.
  Recompile with the declaration or the flag.

The event schema of each mode, and how to consume the stream, are in
[CLI.md](CLI.md) under `--trace=<mode>`.

## 33. Std structs — fields are read, never set

A struct `std/` declares is std's to build and to write. Outside `std/` its
fields are **read**; each way of setting one is **`E_READONLY_FIELD`**:

| Form | Example |
|---|---|
| a struct literal — a spread and `alloc` included | `Channel<T> { handle: h }`, `HttpRequest { ...req, method: "POST" }`, `alloc HttpRoute { … }` |
| an assignment, through any holder or pointer | `sb.length = n`, `h.key.poolId = 0` |
| the address of a field | `&v.length` |
| a receiver call that takes a field by address | `req.headers.insert(k, v)`, `req.headers.get(k)` |
| an `@extern` whose `@writes` pointer parameter, or whose return type, reaches one at any depth — its C sets the fields or builds the value | `@writes(dst) fn mset(dst: *StringBuilder, …)`, `fn make() -> BufWriter` |

and the runtime's entry points under std's functions — `blitz_spawn`,
`blitz_channel_new`, `blitz_channel_send_begin` / `_send_commit`,
`blitz_channel_recv_begin` / `_recv_commit`, `blitz_channel_slab_footprint` —
are private to std (**`E_PRIVATE`**), from a C header the program binds as from
its Blitz (**`E_EXTERN_STD_PRIVATE`**).

**Which structs.** The property is read off the declaration: the struct's
module is `std/`. There is no list, so a struct std/ gains is covered when it is
declared. A struct a package or the program's own module declares is not
covered. Inside `std/` nothing changes.

**What the diagnostic says.** It names what to write instead, read off std's
declarations: for a literal, the `pub` functions of std/ that return the type
(or a `Result` of it) and take none — `Channel.new`; `Vec.new`, `Vec.empty`,
`Vec.filled`; `PoolKey.none`, `Pool.insert` — and that a value which exists is
passed as it is (`name: Channel<i64>`); for a field, the `pub` functions of
std/ whose body assigns that field of a parameter of the type, takes its
address, or calls a function on it that takes it by address — `Vec.push`,
`Vec.truncate`, … for `length`; `HttpRequest.setHeader`, `HttpRequest.header` for
`headers`. The list holds the functions of the modules the program imports.

```blitz
import "std/http.blz"

fn route_of(arena: *Arena, raw: string) -> string
    const req: HttpRequest = Http.parseRequest(arena, raw)
    mut sb: StringBuilder = StringBuilder.new(arena, 32)
    sb.append(req.method)            // read
    sb.append(" ")
    sb.append(req.path)
    const mark: i64 = sb.length      // read
    sb.append("?debug")
    sb.truncate(mark)                // std's function makes the change
    return sb.build()
end
```

```blitz,fails
import "std/http.blz"

fn rewrite(arena: *Arena, raw: string) -> HttpRequest
    mut req: HttpRequest = Http.parseRequest(arena, raw)
    req.method = "POST"                          // ❌ E_READONLY_FIELD: no function of std/ changes `method`; make the value with `HttpRequest.new`
    req.headers.insert("x-seen", "1")            // ❌ E_READONLY_FIELD: `HttpRequest.setHeader`
    return HttpRequest { ...req, path: "/" }     // ❌ E_READONLY_FIELD: a spread is a literal
end
```

Not covered by this rule:

- **A handle** (`File`, `Dir`, `Process`, `Arena`): its fields are not readable
  either — `E_OPAQUE_FIELD`, with the handle's own reason.
- **A `string`**: read-only inside std/ too (`E_STRING_LITERAL`, § 31).
- **A `Result`**: its fields are read-only inside std/ too (§ 6).
- **The zero value.** A field a struct literal leaves out is zero, and a std
  struct held in such a field is one no std function made: a zero
  `Channel<T>` stops at its first operation (`channel: handle 0 names no
  channel`); give a std-typed field its value in the literal
  (`Inbox { lines: Vec.new(arena, 4) }`).
- **An element write through `raw(...)`** — `raw(v.data[i]) = x` — is the
  unchecked form § 31 describes, and stays.

Tests: [`test/test_std_owned_rejects.blz`](../../test/test_std_owned_rejects.blz)
(every form, for a generic and a non-generic std struct),
[`test/test_std_built_values.blz`](../../test/test_std_built_values.blz) (the
functions, and what stays legal).

## 34. Taking a value out of a place — `displace(place, v)`

`displace(place, v)` stores `v` in `place` and yields the value `place` held.
The place holds a whole value at every moment, so a field or an element gives
its value up without an empty state to describe:

```blitz
struct Batch
    rows: Vec<string>
end

// The rows gathered so far; the batch goes on with an empty list.
fn drain(b: *Batch, a: *Arena) -> Vec<string>
    return displace(b.rows, Vec.new(a, 8))
end

fn main()
    mut b: Batch = Batch { rows: Vec.new(ambient, 8) }
    b.rows.push("a")
    const done: Vec<string> = drain(&b, ambient)
    println(f"{done.length} {b.rows.length}")     // 1 0
end
```

It is a store, and follows the rules of one:

- **The place** is a target `=` takes: a binding, a field, an element, a
  dereference. Anything else is `E_ASSIGN_TEMP`, a `const` is
  `E_ASSIGN_CONST`, a std struct's field is `E_READONLY_FIELD`. It is written
  as the place, not as its address: `displace(b.rows, …)`.
- **The value is evaluated first, then the place**, as in `v[0] = grow(&v)`.
- **The value has the place's type.** `displace(flags[0], 200)` on a `Vec<u8>`
  stores a `u8`; a value of another type is `E_ARG_TYPE` or `E_CONST_RANGE`. No
  type argument is written.
- **The lifetime rules read both halves.** A value from a scratch arena stored
  in a longer-lived place, or a displaced value read after its own arena's
  reset, is L015.

Two targets `=` takes are refused here. An `Arena` has one owner, and `displace`
would hand it out by value (L020). And a field that a struct `invariant` covers
is **`E_DISPLACE_INVARIANT`**, because the store happens where the invariant is
not checked (`DEBT(displace-invariant-field)`). Write the two steps, whose
assignment is checked:

```blitz,fails
struct Account
    balance: i64
    invariant balance >= 0
end

fn settle(a: *Account, n: i64) -> i64
    return displace(a.balance, n)     // ❌ E_DISPLACE_INVARIANT: `const before = a.balance`, then `a.balance = n`
end
```

`displace` is the one spelling: with another number of arguments, a type
argument or a receiver it is **`E_DISPLACE_FORM`**, and a function of the name is
`E_RESERVED_WORD`. A type's own method (`fn Slot_displace(s: *Slot, …)`) stays
that type's.

Tests: [`test/test_displace.blz`](../../test/test_displace.blz),
[`test/test_displace_rejects.blz`](../../test/test_displace_rejects.blz),
[`test/test_lc_model_displace_rejects.blz`](../../test/test_lc_model_displace_rejects.blz).

### Ownership marks — `@owner`, `@takes(param)`

Two declarations say who holds a container's storage. They are parsed, refused
where they mark nothing, and printed by `graph surface` (and `@takes` by `graph
dump`). **A copy reads `@owner`** (below); no check reads who hands a value over
yet (`DEBT(owner-marks-unjudged)`, #1208).

- **`@owner`** on the line before a `struct` or a `generic struct`: a value of
  it is the one holder of the storage it points at. **`@owner(noclone)`** is an
  owner that has no `_clone`. It stands after a `@doc` and before a `@derive`.
  On a function it is `E_OWNER_MARK`.
- **`@takes(p)`** on the line before a `fn` or a `generic fn`: the call takes
  the by-value parameter `p` over from its caller. A name that is no parameter,
  a pointer parameter, a type that owns no storage (a number, a `string`, a
  closure), or a repeat is `E_TAKES_PARAM`.

```blitz
@owner
struct Table
    rows: Vec<i64>
end

@takes(rows)
fn fill(t: *Table, rows: Vec<i64>)
    t.rows = rows
end
```

**A copy calls no `clone` a program wrote** (`DEBT(own-clone-in-copy)`, #1584): not a
container's `clone`, a `@derive(Clone)`, a channel's payload nor a `spawn`'s
argument, for any type that has one, marked `@owner` or not, plain or generic. Called by name it
is a function like any other, so write the copy with it: a loop that calls
`x.clone(arena)` for each element and pushes it, or a `clone` of the outer type that
does. (Fill a container with that loop, not with `return v.clone(arena)`: L015 refuses
the result of a function that returns one, once the source's arena is freed.)

**A value with no copy is refused where one would be made**, at any depth:
**`E_NO_COPY`** at the call that copies it or at the `spawn`, `E_DERIVE_FIELD` at a
derive. It is one whose `_clone` the program wrote, an `@owner(noclone)` (a
`BufWriter`), an `@owner` with no `_clone`, or one released once (a `resource`, a
`File`; a `File` sent by itself is handed over, not copied). Hold it by pointer,
which a copy shares. An `@owner` that derives `Clone` over a pointer the clone would
share (any but an `*Arena`, or one to a struct that derives `Clone`) is
`E_DERIVE_FIELD` too: write its `_clone`.

`__move_out(place)` is std/'s own form, for a container relocating its elements:
it reads `place` and says the value left it. Around anything but one place it is
`E_MOVE_OUT`, and so is the name itself outside `std/`: a program writes
`displace(place, v)`.

Tests: [`test/test_owner_marks.blz`](../../test/test_owner_marks.blz),
[`test/api_test_owner_syntax_std.sh`](../../test/api_test_owner_syntax_std.sh),
[`test/test_copy_owner.blz`](../../test/test_copy_owner.blz),
[`test/test_copy_owner_rejects.blz`](../../test/test_copy_owner_rejects.blz).
