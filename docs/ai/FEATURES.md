# Blitz — Feature Reference

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

> Cross-references:
> - Open work: [ROADMAP.md](ROADMAP.md)
> - Syntax details: [SYNTAX.md](SYNTAX.md)
> - Stdlib API reference: [STDLIB.md](STDLIB.md)
> - CLI + JSON API: [CLI.md](CLI.md)
>
> Every claim below is anchored to a source file. When in doubt, the code wins.

---

## Language

### Types

Primitive and built-in type names that the compiler understands in native `.blz` code
(from [src/codegen.blz](../../src/codegen.blz) and [src/typechecker.blz](../../src/typechecker.blz)):

- Numeric / value: `i8` `i16` `i32` `i64`, `u8` `u16` `u32` `u64`, `f32` `f64`, `bool`
- Text: `string`
- Unit: `void`
- Pointers: `*T`, `**T` (e.g. `*Arena`, `**i64`)
- Results: `Result<T>`, `Ok<T>`, `Error<T>`, an Error with a kind, the member of an
  `enum`, and a text (`Error(E.M, "…")`, `case Error(E.M) =>`) (monomorphized per `T` at codegen time;
  the C names `Result_void`, `Result_i64`, `Result_string` are emitted by the code
  generator and are `E_MANGLED_NAME` if written in Blitz source)
- Every type name written anywhere must resolve to a declaration
  (`E_UNKNOWN_TYPE`, with the Blitz name for a foreign one: `int` → `i64`); a
  generic's argument count is read off its declaration (`E_TARG_COUNT` / `T043`);
  a type declared twice is `E_DUP_TYPE`
- `generic fn` bodies and `generic struct` invariants are checked once with
  their type parameters opaque, and once per instantiation the program performs
  with them bound; each diagnostic names the template and the instantiation
- Operators are defined on scalar operands only (`T044` names the operation to
  use instead — `a.eq(b)`, `@derive(Equal)`, `match`); an operand of
  undeterminable type is `E_TYPE_UNRESOLVED`, and so is a field-access receiver
  (`.` lowers to `.` or `->` by the receiver's type)
- A value with no type fills no slot: where a value meets a declared type, an
  expression the checker cannot type is `E_TYPE_UNRESOLVED` and one that has no
  value (a call that returns `void`, a `?` on a `Result<void>`) is `E_VOID_VALUE`
- A pointer moves by an integer when it points at a type that has values;
  `p + n` on a `ptr` or a `*void` is `T044`
- `*e` takes a pointer to a type that has values, as a value and as an
  assignment's target alike: any other operand (`*p.x`, which is `*(p.x)`) is
  `T044`
- A program never observes an address: an ordering of two pointers and their
  difference are `T044` (an index says the same thing), and a derived `Show`,
  a derived `Hash` and a failed `assertEq` render a pointer by its nullness and
  type (`null`, `<*Node>`), so a value's text is the same on every run
- Generics: user-defined `struct Name<T>` / `Name<K, V>` instantiate as
  `Name_T` / `Name_K_V` in the generated C (see `src/codegen_types.blz:58-66`)

### Declaration keywords

Tokenized in [src/lexer.blz](../../src/lexer.blz):

| Keyword      | Purpose                                                               |
|--------------|-----------------------------------------------------------------------|
| `fn`         | function declaration                                                  |
| `mut`        | mutable binding / mutable parameter                                   |
| `const`      | immutable binding                                                     |
| `struct`     | data type                                                             |
| `enum`       | C-style enumeration (tags only)                                       |
| `union`      | tagged union (with optional payloads)                                 |
| `resource`   | RAII-style handle with drop semantics                                 |
| `protocol`   | interface-like capability declaration                                 |
| `implement`  | supply exactly a protocol's methods for a type                         |
| `machine`    | state machine (V001–V003 verifier)                                    |
| `terminal`   | state-machine final state marker                                      |
| `compose`    | state-machine composition                                             |
| `when`       | machine / transition guard                                            |
| `store`      | machine context storage                                               |
| `lifetime`   | lifetime parameter / annotation                                       |
| `invariant`  | struct or machine invariant (C002)                                    |
| `generic`    | generic declaration (`generic struct`, `generic fn`)                  |
| `trace`      | observability declaration (`trace machines\|contracts\|arenas\|concurrency`, optionally scoped: `trace machines Door`) |
| `spawn`      | arena-scoped task spawn                                               |
| `defer`      | schedule expression to run automatically at function exit             |

**Same-scope redeclaration (`E_DUP_VAR`)**: redeclaring a `mut`/`const` local
in the SAME scope is a typecheck error naming the original declaration's line
(a Blitz diagnostic, never GCC's C `redefinition` error). Nested-scope
shadowing, sibling-scope reuse, and locals shadowing globals stay legal —
the check scans only the current scope. Top-level consts are exempt (the
extract-globals pass pre-registers them). Tests:
[test/test_dup_rejects.blz](../../test/test_dup_rejects.blz),
[test/test_dup_var_scopes.blz](../../test/test_dup_var_scopes.blz).

**Same-list parameters (`E_DUP_PARAM`)**: a name declared twice in one
parameter list — a function's, a closure's, a generic function's or a machine
transition's — and a transition parameter named `self` (the machine the event
runs on, which the transition already binds) are typecheck errors; both used
to reach GCC as `redefinition of parameter`. Transition parameters also get the
T045/T046 C-name check every other parameter gets. Tests:
[test/test_dup_rejects.blz](../../test/test_dup_rejects.blz),
[test/test_dup_rejects.blz](../../test/test_dup_rejects.blz),
[test/test_contract_rejects.blz](../../test/test_contract_rejects.blz).

**The compiler's namespace (`E_RESERVED_NAME`)**: an identifier containing
`__` — anywhere, the set C++ reserves — is rejected outside std/. Every name the compiler declares in the emitted C
beside the author's code — `main`'s `__blitz_argc`/`__blitz_argv`, a spawn
wrapper's `__blitz_raw`, the `??` macros' `__blitz_c` — is spelled there, so an
author's `argc`, `raw` or `_c` cannot collide with one. Tests:
[test/test_reserved_rejects.blz](../../test/test_reserved_rejects.blz),
[test/main_programs/compiler_names_ok.blz](../../test/main_programs/compiler_names_ok.blz).
The same namespace holds every FILE-scope name the compiler generates that no
Blitz source writes, each built from an author's name with a `__` inside it — a
closure instance `apply__clo0`, an invariant checker `Acc__check_invariants`, a
union's tag type `Shape__Tag`, a machine's state type `Door__State`, a cyclic
clone's `Node__clone_m`, Destroy's `Node__destroy_deep`, the Channel deep clone
`Msg__deep_clone` — so `fn apply__clo0` beside a call of `apply` with a closure
is rejected where it is written instead of reaching GCC as a redefinition
([test/test_reserved_rejects.blz](../../test/test_reserved_rejects.blz)).
A union variant may now be named `Tag`, and a machine state `State`
([test/test_union_variant_tag_ok.blz](../../test/test_union_variant_tag_ok.blz)).
The rest of C's reserved space is closed by scope, as C closes it: `_` + an
uppercase letter is rejected everywhere (parser), and a top-level declaration
whose name begins with `_` is rejected where it is declared (tc_cnames.blz),
because C reserves that at file scope and libc declares `_exit` there; a local,
parameter or field such as `_tmp` stays legal
([test/test_reserved_rejects.blz](../../test/test_reserved_rejects.blz),
[test/test_reserved_rejects.blz](../../test/test_reserved_rejects.blz),
[test/test_reserved_underscore_local_ok.blz](../../test/test_reserved_underscore_local_ok.blz)).

**A generated name the author may call is computed, and an author declaration of
it is `E_DUP_GENERATED`** ([src/tc_generated.blz](../../src/tc_generated.blz)): a
deriver's `<S>_equal`/`_hash`/`_toString`/`_clone`, Destroy's `<S>_allocTracked`,
a resource's `<R>_newTracked`, a machine event's `<M>_<event>` in either
declaration order, and every instantiation of a generic the program declares —
`max_i64`, `Vec_i64`, `Vec_i64_push`, `Ok_Pt` — read back by parsing the name
against the declared types, so `Vec_total` is not one. A hand-written helper
standing in for a deriver, the allocator, or an owed cleanup must have the
generated signature (**`E_STANDIN_SIG`**, one table read by every consumer:
assertEq, f-string Show, @derive composition, HashMap keys, codegen), and an
owed cleanup nothing writes is **`E_STANDIN_MISSING`**. An FFI declaration
outside std/ — an empty body under a name the runtime implements — is checked
against the C function it binds: a second declaration of a std/ or language
binding is **`E_FFI_REDECL`**, a binding of a runtime macro that does not state
the macro's derived signature (`src/c_env.blz`'s `C_env_runtime_macros`) is
**`E_FFI_SIGNATURE`**, as are two std/ repeats that disagree (#92; tests
[test/test_ffi_rejects.blz](../../test/test_ffi_rejects.blz),
[test/test_ffi_rejects.blz](../../test/test_ffi_rejects.blz),
[test/test_ffi_binding_ok.blz](../../test/test_ffi_binding_ok.blz)). A name the C
environment defines is **T046** — a rewriting macro (`errno`) at every site, any
other name the headers declare (`strtol`, `init_blitz`) at a top-level
declaration — read from `src/c_env.blz`, which `tools/c_env_names.sh` derives
from the toolchain (`gcc -dM -E`, and one probe compile of every identifier the
headers contain) and `blz lint-preamble` checks against this platform. Tests:
[test/test_calls_rejects.blz](../../test/test_calls_rejects.blz),
[test/test_ffi_rejects.blz](../../test/test_ffi_rejects.blz),
[test/test_dup_rejects.blz](../../test/test_dup_rejects.blz),
[test/test_dup_rejects.blz](../../test/test_dup_rejects.blz),
[test/test_dup_rejects.blz](../../test/test_dup_rejects.blz),
[test/test_standin_rejects.blz](../../test/test_standin_rejects.blz),
[test/test_standin_rejects.blz](../../test/test_standin_rejects.blz),
[test/test_standin_helpers_ok.blz](../../test/test_standin_helpers_ok.blz).

**A type's name, and the values beside it (`E_TYPE_NAME`, `E_TYPE_VALUE_NAME`)**:
a type is emitted bare as its C typedef, which shares one namespace with every
value. A type's name — struct, resource, enum, machine, union, generic struct,
type parameter — begins with an uppercase letter (`E_TYPE_NAME`): `Type.Member`
reads only an uppercase name as a type, and the compiler's generated helpers and
std/ name their own values in lowercase, so a struct `src` with `@derive(Clone)`,
an enum `v` beside std/vec.blz and a struct `a` taking `.alloc` all reached GCC
or failed far from the declaration. No value — top-level const, parameter,
local, loop variable, match binding, `with arena` binding — shares a type's name
anywhere in the program, nor a type parameter of its own generic
(`E_TYPE_VALUE_NAME`). A generic's type parameter names that parameter inside
its template, so a program's `enum V` or `struct T` does not reach the
visibility and import checks of std/hashmap.blz's `HashMap<K, V>`. Tests:
[test/test_type_value_names_ok.blz](../../test/test_type_value_names_ok.blz),
[test/test_type_rejects.blz](../../test/test_type_rejects.blz),
[test/test_type_rejects.blz](../../test/test_type_rejects.blz),
[test/test_type_rejects.blz](../../test/test_type_rejects.blz),
[test/test_type_rejects.blz](../../test/test_type_rejects.blz),
[test/test_type_rejects.blz](../../test/test_type_rejects.blz),
[test/test_type_rejects.blz](../../test/test_type_rejects.blz),
[test/test_type_rejects.blz](../../test/test_type_rejects.blz),
[test/test_type_rejects.blz](../../test/test_type_rejects.blz),
[test/test_type_rejects.blz](../../test/test_type_rejects.blz).

### Control flow

`if / elif / else / end`, `for i in 0..n`, `while`, `loop / break / continue`,
`match / case`, `return`, `defer`. All verified in [src/lexer.blz](../../src/lexer.blz).

### Operators

Verified in [src/lexer.blz](../../src/lexer.blz) and
[src/parser_expr.blz](../../src/parser_expr.blz):

- Arithmetic: `+`, `-`, `*`, `/`, `%`
- Comparison: `==`, `!=`, `<`, `>`, `<=`, `>=`
- Logical: `and`, `or`, `not`
- Bitwise: `&`, `|`, `^`, `<<`, `>>`
- Pointer / member: `*` (deref), `&` (address-of), `->` (arrow), `.` (member)
- Return-type arrow: `->`
- Match arrow: `=>`
- Range: `..` (exclusive, for loops), `..=` (inclusive range matching)
- Pipeline: `|>`
- Error propagation (postfix unwrap): `?`
- Optional chaining: `?.`
- Defaulting / coalesce: `??`

The three `?` glyphs partition by **what they operate on**, and only one of them
can exit the function:

| Glyph | Receiver | Behaviour | Exits the function? |
|---|---|---|---|
| `?` | `Result<T>` | propagate: on `Error`, return it from the enclosing fn | **yes** |
| `??` | `Result<T>`, pointer, `string` | default: substitute the RHS when absent/failed | no |
| `?.` | pointer **only** | chain: short-circuit to a zero value when null | no |

`??` is deliberately multi-receiver — it means the same thing on every one of
them. `?.` is not: it requires a receiver that can actually *be* null, and any
other receiver is rejected at typecheck with **T050** (a `Result<T>` receiver is
told to bind first with `?`; a struct **value** is told to use a plain `.`,
since a value can never be null). Relatedly, `?` does **not** chain —
`get_user()? .name` is a **parse error** directing you to bind the value first.
Fixtures: `test/test_optional_rejects.blz`,
`test/test_optional_rejects.blz`, `test/test_syntax_rejects.blz`.

`??` groups to the **right**, so a fallback chain `a ?? b ?? c` is
`a ?? (b ?? c)`: the first link that is present, each link evaluated only when
every link to its left was missing, Results and pointers mixed freely
(`test/test_coalesce_chain_ok.blz`).

### Element access and bounds — `v[i]`, `v.at(i)`, `raw(p[i])`

`v[i]` on a `Vec<T>` (a place) and `s[i]` on a `string` (a `u8` value) are the
element access, **exact or stop in every build** (R64 D1):
an index outside `0 .. length` stops the program with
`bounds: v[i] (index 7, length 3) at <file>:<line>` on stderr — the D2 defect
stance of integer overflow, through the same stop, so a `test` that goes out of
range fails with the site and the suite continues. Lowered in
`src/codegen_bounds.blz`: receiver and index each evaluated once, in that order,
and the element addressed through `data` after the index ran; the one unsigned
compare and the stop are a call of `__blitz_bounds_index(i, length, expr, site)`
(lib/preamble.h), which returns the index, and `__blitz_bounds_abort` formats the
two values on the cold path only. A receiver that only reads (a name, a field
chain) with an index that writes nothing needs no temporary; any other receiver
is bound once, and an index that may write (a call) is bound before the length
and the data are read (#391 rule 3). `[]` sees through one pointer to a Vec or string.
`v.at(i)` / `s.at(i)` are the `Result` forms (D2, §8 #7).

```blitz
fn pick(arena: *Arena, s: string) -> Result<i64>
    mut v: Vec<i64> = Vec.filled(arena, 3, 1)
    v[2] = 4
    return Ok(v[2] + s[0] + (v.at(5) ?? 0))
end
```

**Raw subscripts are written `raw(p[i])`** (D3): any pointer subscript outside the
form is `E_RAW_SUBSCRIPT`, including a container's raw buffer `v.data[i]`; the
form governs the subscripts written inside its parentheses and nothing else
(`E_RAW_NOOP`, `E_RAW_ARITY`). It leaves no AST node of its own — the parser
marks the subscripts (`ASTNode.in_raw`) and the argument (`raw_form`) — so every
analysis walking the expression sees it unchanged. **A container's fields are
read-only outside std/** (D5, `E_READONLY_FIELD`; `v.truncate(n)` lowers a
length), as the fields of every struct std/ declares are ("Std structs"). A buffer of `n` elements is `Vec.filled(arena, n, x)`; `s.charAt(i)` is not
Blitz (`E_CHAR_AT`, naming `s[i]` and `s.at(i)`). A subscript
of something with no elements is `E_INDEX_TYPE`. Cost with no elision (measured,
R64 record): self-compile 0.99×, eight of nine benchmarks within 1%,
k_nucleotide 1.10×, an f64 matmul 3.1× (1.01× with `raw(...)` inner subscripts).
**Loop versioning** (v2, R64 §9) runs an innermost counted loop's
check-free copy when a precheck computed before the first pass shows none of its
discharged bounds or overflow checks can fire, and the loop as written otherwise
(same stop, same line): the matmul 2.97× → 1.02× of unchecked with no annotation,
k_nucleotide 1.33× → 1.20×. Tests: `test/test_index_access.blz`,
`test/api_test_bounds_abort.sh`, `test/api_test_bounds_lowering.sh`, `test/test_interact_bounds.blz`,
`test/api_test_loop_versioning.sh`, the coverage grid's bounds rows.

### Integer overflow — `checked(e)` / `wrapping(e)`

Two expression forms decide what an integer operation does when its exact
result does not fit its type (R63 D3).
They govern the `+ - * / % << >>`, unary `-`, a chain's `sum()` and value-changing implicit
conversions **written inside their parentheses** — never a callee's or a
closure's body — and the innermost form governs its own parentheses.

```blitz
fn area(w: i64, h: i64) -> Result<i64>
    return checked(w * h * 4)        // NumberError.OutOfRange, "overflow: w * h at <file>:<line>"
end

fn hash_step(h: u64, c: u64) -> u64
    return wrapping(h * 31 + c)      // modulo 2^64
end

fn low_byte(n: i64) -> u8
    return wrapping(n)               // truncation: 300 -> 44
end
```

`checked(e)` is `Result<T>`; flowing into a `Result<U>` slot (or a `U` slot
through `?`/`??`) it converts to `U` and checks the conversion too. `wrapping(e)`
is `T` (or the slot's `U`), reduced modulo 2^width of the operation's OWN type —
a `u8` addition wraps at 8 bits, never in C's promoted `int`. A shift by the
width or more is `0` under `wrapping`; a zero divisor and a negative shift count
stop the program. Lowered with `__builtin_*_overflow` at the exact width and a
statement-expression failure label; the message is a compile-time literal, so
no path allocates. Outside both forms every integer operation is
**exact-or-stop** (R63 D1/D2): an overflowing `+ - * / % << >>` or unary
`-` stops the program with `overflow: <expr> at <file>:<line>` on stderr and a
non-zero exit, in every build — a defect, not an `Error`; inside a `test` block it
fails that test with the site and the suite continues (one process per test).
Literal-only constant expressions are folded at compile time and emitted as their
value. Contract predicates are evaluated exactly (D5): an integer comparison over
arithmetic inside `require`/`ensure`/`invariant` is computed as if in 128 bits, so
`ensure result + result >= a` holds at `I64_MAX` (a comparison past even 128 bits
stops with its site; `test/test_contract_exact_eval.blz`,
`test/api_test_contract_wide.sh`), and at 64 where that is exact and shows the clause
true (`test/api_test_contract_both.sh`). Every consumer reads an expression's exact
width: a `u64` product interpolates unsigned and a numeric method resolves at
every width (`(a * b).abs()` on `i32` is `abs_i32`; `test/test_arith_width.blz`). Tests: `test/api_test_overflow_abort.sh` (every operation kind at every
width's boundary, -O0 and -O2), `test/api_test_int_wrap.sh`,
`test/api_test_test_isolation.sh`. Diagnostics: `E_OVF_NOOP`,
`E_OVF_FLOAT`, `E_OVF_ARITY`, and `E_UNUSED_RESULT` for a bare `checked(...)`.
Tests: `test/test_overflow_forms.blz`, `test/test_ovf_rejects.blz`,
interactions in `test/test_interactions.blz`.

**Integer conversions and mixed operands (R63 D4).** An implicit integer
conversion is allowed only when it preserves every value (narrower → wider of
one signedness; unsigned → strictly wider signed); anything else is
`E_INT_CONVERT`, naming `checked(n)` / `wrapping(n)`. Into an enum `checked(n)` is a
Result that asks its members, and there is no `wrapping`. A compile-time constant is
judged by its value (`E_CONST_RANGE` when it does not fit), which is exact for an
expression of literals, in a body and at the top level alike. An
operator whose integer operands meet in a type that cannot hold both — a `u64`
against an `i64` — is `E_MIXED_SIGN`; a literal, or an expression of them, adapts to
the typed side and must fit it. `const p: u64 = a * b` on two `u32` widens a result that
already overflowed at 32 bits: `E_WIDENED_OP`. Applied at every slot a value
meets a declared type, `Ok(...)` payloads and `test ... cases [...]` rows
included, by one walk over the types step 1 records (`src/tc_intconv.blz`).
Tests: `test/test_int_convert.blz`, `test/test_int_rejects.blz`,
`test/test_typecheck_rejects.blz`, `test/test_const_rejects.blz`,
`test/test_const_rejects.blz`, `test/test_typecheck_rejects.blz`, and the
`int-narrowing` row of `tools/lint_check_coverage.sh` (every expression position).

### F-strings (interpolation + numeric format specs)

`f"…{expr}…"` interpolates expressions into a `string`, lowered to a
`StringBuilder` sequence that allocates into the ambient arena (no GC). The
codegen type-dispatches each `{expr}`: `string` direct, `i64` → `String_fromInt`,
**`f64`/`f32` → `__blitz_fmt_float`** (`%g`, A11), `bool` → ternary, a
`@derive(Show)` struct → `<T>_toString`. The struct may come from an annotated
binding, a struct literal, a field access, or a **call** (`const x = make()`, or
`f"{make()}"` directly — resolved from the callee's declared return type); a
struct with neither `Show` nor a hand-written `_toString` is `E_SHOW_REQUIRED` at
typecheck. A missing arena in scope is a hard `CodegenError`.

**Numeric format specs (A11)** — `{expr:spec}`, where the spec dictates the
rendering: `:.Nf` (float precision), `:x`/`:#x`, `:b`/`:#b`, `:o`/`:#o` (radix,
optional base prefix, sign-magnitude), `:0N` (zero-pad, sign-aware), plus the
existing `:>N`/`:<N` space-pad. Each numeric form lowers to a codegen-internal
`__blitz_fmt_*` helper in [lib/preamble.h](../../lib/preamble.h) — no new
`std/*.blz` name, no `is_ffi_builtin` entry. The spec is classified once, by
`FmtSpec_parse` ([src/fstring_spec.blz](../../src/fstring_spec.blz)), which codegen
lowers by ([src/codegen_fstring.blz](../../src/codegen_fstring.blz)) and the
typechecker checks by: a pad spec pads the value's own text and is checked as an
unspecced field (`E_SHOW_REQUIRED`, `E_FSTRING_AGGREGATE`); `:x`/`:b`/`:o`/`:0N`
take an integer (any width, `char`, an enum) and `:.Nf` any number, anything else
being `E_FSTRING_SPEC`. Tests:
[test/test_fstring_spec_ok.blz](../../test/test_fstring_spec_ok.blz) (every spec on
every type it accepts), `test/test_fstring_rejects.blz`,
[test/test_fstring_format.blz](../../test/test_fstring_format.blz) +
the f-string idiom in [test/test_canonical_idioms.blz](../../test/test_canonical_idioms.blz).

```blitz
println(f"{3.14159:.2f}")   // → "3.14"
println(f"{255:#x}")        // → "0xff"
println(f"{5:#b}")          // → "0b101"
println(f"{42:08}")         // → "00000042"
```

v1: one spec per field (no width+radix combos like `:#06x`).

### Modules & imports

**A file sees the prelude and its own imports, and nothing else**
(R66). The prelude — `std/error`, `std/io`, `std/string`, `std/vec`, `std/hashmap`,
plus `std/test` in a file with `test` blocks — is imported by the language
(`Prelude_modules` in [src/prelude.blz](../../src/prelude.blz), keyed on the
`blitz = "0.x"` language line); every other module is imported by each file
that names something from it. A module's imports are not re-exported and a
sibling's imports are invisible, so whether a file compiles never depends on
what the rest of the program imports:

```blitz
import "std/math.blz"

fn root(x: f64) -> f64
    return x.sqrt()       // sqrt_f64 — std/math.blz, imported HERE
end
```

Imports are exact: a name from a file this file does not import is
`E_NOT_IMPORTED` (its fix is the import line), an import the file names nothing
from is `E_UNUSED_IMPORT`, and an import of a prelude module is
`E_PRELUDE_IMPORT`. `std/` modules get no prelude and import exactly what they
use. Full rules: [SYNTAX.md §16](SYNTAX.md).

A package dependency uses the same syntax — `import "jsonkit/json.blz"`, where
the first segment is the package name declared in `blitz.toml`.

The parser reads the target file, runs a fresh sub-parser on it, and splices
its AST into the current program. A shared `parsed_files` set, keyed on the
**canonical** path (the root file included), parses each file once — there is
no separate cycle-error pass — while every `import` still leaves an edge in the
importing file's own declaration stream, which is what its scope is read from.

**Path resolution.** `import "std/X"` is the library's module of that name
(`Parser_std_import`; [SYNTAX.md §16](SYNTAX.md) has its rules for a program with a file of that
name). Any other `import "X"` tries four roots in order, first hit wins:

1. **Source-relative** — `<dir(importing-file)>/X`. Default for project-local
   helpers; no CWD dependency. `E_IMPORT_TWO_FILES` where a declared package has
   another file of that name (`Parser_other_file`), except in an installed package.
   The same for a CWD directory that went before the package up to `0.13.2`.
2. **Package root** — when `X`'s first segment names a package, resolves to
   `.blitz/pkg/<name>-<locked-version>/<rest>`, or to the path of a path
   dependency. It goes before a CWD directory of the same name
   (dependency-confusion guard). `N005` for a name that the lock alone has.
3. **CWD-relative** — `X` as written. Matches the Blitz repo's own self-imports
   when invoked from the repo root.
   The one root that goes by where the compiler runs.
4. **`$BLITZ_HOME`-relative** — `<$BLITZ_HOME>/X` when the env var is set and `X`
   has no `.` or `..` in it.

`Parser_import_resolution` is the one place that decides, and a copy of a module of the
library is the library's file by any root (`Parser_module_itself`). The package root is
`Pkg_resolve_import` ([src/pkg.blz](../../src/pkg.blz)), which walks up from the
importing file to the nearest `blitz.toml` (CWD-free project-root discovery) and
emits `N003`/`N004`/`N005`/`N006` for a declared-but-uninstalled dep, a stale
cache, a phantom (undeclared) import, or a `..` sub-path escaping the package.
Full reference: [SYNTAX.md §16](SYNTAX.md) +
[§27 package manifest](SYNTAX.md).

**File boundaries.** Every imported file's AST is wrapped in a
`FileBoundary` marker (`Parser_import_close` in
[src/parser.blz](../../src/parser.blz)). The typechecker uses these to track
which file each declaration belongs to, which is essential for:

- Import scope — a name resolves only when a file declaring it is in the
  using file's scope ([src/tc_imports.blz](../../src/tc_imports.blz)).
- Effect gating — every function's effective effect set (declared, or
  inferred when it declares none) is compared against the enclosing file's
  `allow` declaration.
- Capability constraints — `path(...)` and `host(...)` clauses apply only
  within the file that declared them.
- Certificate emission — the `capabilities.modules[]` array lists one entry
  per file.

**`allow` declarations** go at the top of a file and scope to that file only:

```blitz
allow fs path("data/*.json")
allow net host("localhost")
```

See [§Effects & capabilities](#effects--capabilities) below for enforcement
details. A file with no `allow` declaration inherits no capabilities — calling
an `fs`-tagged function from an un-allowed file is an `E001`/`E002` error.

**Type-argument inference.** A generic call may omit its type arguments; the
compiler recovers them from the declared type of the slot the call flows into — a
binding's annotation, a `return`, an argument, an assignment's target, a field, a
payload, a `??` default — or from an argument's type. Which source applies is fixed
by the template's return type, not chosen: a template returning `Base<its own type
parameters>` (every constructor) is named by the slot, and the slot wins over a
literal argument; one returning anything else can only be named by an argument.

A **bare type parameter** — the `generic fn abs<T>(x: T) -> T` shape — reads the
same two places differently: there are no type arguments to strip off a bare `T`,
so the slot's WHOLE type is the type argument (`const d: f64 = abs(x)`, `return
abs(a - b)` from a `-> i64` function), and
an argument supplies it when it is a **literal**, negated ones included
(`min(7, 2)`, `abs(-5)`). Both are confined to templates with exactly one type
parameter, so a single source always binds the whole list and a deduction is never
partial. An identifier argument is deliberately not a source: its type is the
value's, not one declared for the call's result. `E_TARG_CTX` names which source
is missing, distinguishing no slot at all from a slot that cannot supply the
argument.

```blitz
fn divide(a: i64, b: i64) -> Result<i64>
    if b == 0 return Error(NumberError.DivisionByZero, "divide by zero") end
    return Ok(a / b)
end

test "both sources"
    mut v: Vec<i64> = Vec.new(ambient, 4)   // annotation: Vec_new<T> -> Vec<T>
    v.push(1)
    const r: Result<i64> = divide(10, 2)
    assertOk(r)?                            // argument: assertOk<T> -> Result<void>
    assertErr(divide(1, 0))?                // argument: a call's return type
end
```

An argument deduces when it is an identifier (from the type its binding has —
the annotation, or with none, the type its initializer gave it) or a call (from
the callee's declared return type: a plain or namespace call's as declared, a
UFCS call's with the receiver's type arguments bound, a generic call's with its
own type arguments bound, written or deduced). When neither source
supplies the type arguments, **`E_TARG_CTX`** names the call rather than letting
a template name — never a C symbol — reach GCC as an implicit declaration.

Full reference: [SYNTAX.md §29](SYNTAX.md).

### Visibility — `pub`

Private by default; a module is a **directory**. A top-level declaration is
nameable only from files in its own directory unless it carries `pub`.

```blitz
pub fn parse_port(s: string) -> Result<i64>    // this directory's API
    return Ok(clamp_port(s.length))
end

fn clamp_port(n: i64) -> i64                    // internal
    if n > 65535 return 65535 end
    return n
end
```

Applies to every top-level form (`fn`, `generic fn`, `struct`, `union`,
`machine`, `resource`, `compose`, `enum`, top-level `const`), positioned after
any `@doc`/`@derive` annotation and immediately before the declaration keyword.

- **`E_PRIVATE`** — naming a private declaration from another directory, whether
  as a call (any spelling) or as a type in a parameter, return, or local
  annotation.
- **`E_PRIV_LEAK`** — a `pub` declaration exposing a private one, checked through
  parameter/return types, `pub` struct fields, union payloads, generic
  arguments, container element types, closure phantom signatures, and contract
  predicates.

A package's exports must be `pub`: a package is consumed across a directory
boundary by construction. `allow` (capabilities) stays per-FILE — it governs
what code may *do*, not who may *name* it.

Private names never collide across modules: every module but the program's
root module emits its private top-level declarations — every kind — under a C
name qualified by its directory (`mod_net_shttp__helper` for `net/http/`,
`std_m__…` for the stdlib, `pkg_<name>_v<version>_m<dir>__…` for a package), so
two directories may each declare a private `helper`, `Node` or `LIMIT`. Every
diagnostic, the program's own output and the tools name the source spelling;
within one module a duplicate is still `E_DUP_FN` / `E_DUP_VAR`, and a `pub`
name is never qualified. A private member of a shared type (`fn Vec_total`)
is the module's own as well: a receiver call resolves to the calling module's
member first. Tests:
[`test/api_test_module_private_collision.sh`](../../test/api_test_module_private_collision.sh),
[`test/api_test_module_private_members.sh`](../../test/api_test_module_private_members.sh).
Full reference: [SYNTAX.md §16.5](SYNTAX.md).

Projected by the tooling: `blz doc` writes `## pub fn …` plus an
`N of M declarations public` count, and `blz graph dump` / `graph query … decl …`
carry `is_pub`. Design round + adversarial critique:
R41 (41_visibility).

### Memory & lifetimes

All heap allocation flows through `Arena*` — no GC, no raw `malloc`. Bump
allocation via `arena_alloc`, reset the entire arena with `arena.reset()`.
The C runtime lives in [lib/preamble.h](../../lib/preamble.h).

Arenas can be tagged with **lifetimes** forming a strict hierarchy declared
per module:

```blitz
lifetime global
lifetime session < global
lifetime request < session
```

Annotations like `*Arena @request` or `string @session` propagate through
function signatures. The **lifetime checker**
([src/lifetime_checker.blz](../../src/lifetime_checker.blz)) enforces:

- **L001** — shorter-lifetime reference stored into a longer-lived arena
  (would dangle on reset).
- **L002** — `Channel<T> @X` passed into `spawn(Y)` where `@Y` outlives `@X`
  (channel would dangle in the task) — or any value whose type reaches a
  channel: a struct or union holding one (any depth, by value or by pointer),
  or a container of them.
- **L003** — `spawn` body captures a LOCAL of the enclosing function, of any
  kind: `mut`, `const`, a `for` or pattern binding, or a `with arena`'s name.
  Only PARAMETERS — the function's, and those of a closure around the literal —
  are threaded into the task, so every local is unreachable from it.
- **L018** — a spawned task SHARES memory that can be gone while it may run: a
  pointer argument (or a pointer inside a value, or a pointer parameter a
  spawned literal reads) reaching another arena that is reset or destroyed
  after the spawn and before the task's arena is, or a local whose block ends
  first. Only a reset or destroy of the task's arena waits for it — one that
  surely frees it, never one a callee makes on some path only — and an Arena
  written over that arena while the task may run drops its join, which is
  L018 too; a value argument is copied into that arena and is never L018.
- **L004** — an arena handle created with `Arena.new` is not consumed
  (destroyed / returned / moved) before the function exits, on every path (the
  lifetime model keeps what each path still owes, `LcmSt.ow`, and what a callee ends
  on every path of its own, `LcmSum.ends`). At a `?` of `main`, which ends the
  process, one is owed only with a cleanup registered on it (`Lcm_owed_stop`), and at an
  `exit(n)` none is.

**The arena is also the concurrency scope**: every task
spawned in an arena is joined cooperatively when that arena is reset
(see [§Concurrency](#concurrency) below for full semantics). Narrative guide: [MEMORY.md](MEMORY.md).

#### The `allocs` effect + `with arena` + `ambient`
To kill arena-parameter drilling, a function that needs to allocate can declare
the **`allocs`** effect instead of taking an explicit `*Arena` parameter:

```blitz
fn greet(name: string) -> string allocs
    return "hello, ".concat(ambient, name)
end
```

- **`allocs`** — a function effect. Codegen injects `Arena* __blitz_arena` as the
  first C parameter and every call site threads the caller's ambient arena
  automatically (no source-level argument). Works on generic functions too — the
  injection happens per monomorphization.
- **`ambient`** — a contextual keyword usable only in value position. It resolves
  to the **innermost** enclosing `with arena` block's arena, or, failing that, to
  the function's injected `__blitz_arena`. There is exactly one canonical way to
  name the allocation arena — `ambient` — rather than `_in` twins or an implicit
  hidden injection (Golden Rule #6: one obvious way; the allocation site stays
  visible for auditability).
- **`with arena(N) as a ... end`** — a lexical arena binder. It lowers to a fresh
  `Arena.new(N)` scoped to the block and a `a.destroy()` at
  the block's `end`. Inside the block, `ambient` resolves to `a`.

The lifetime checker adds three diagnostics for this seam:

- **L015** — a value allocated in a `with arena` block's arena, which dies at the
  block's `end`, or in an OWNED arena the function destroys
  (`mut scratch = Arena.new(N)` + `defer scratch.destroy()`): a value pointing
  into it must not leave the function — not by `return`, not by a store through a
  parameter, not by being handed to a caller-owned container that keeps it
  (`counts.insert(tok, …)`; `counts.set(tok, …)` passes — `set` never stores its key). Provenance flows through every allocating call: the
  result points into each arena argument and each operand the callee's own body
  may return, so `s.trim(a)` copies while a helper that returns its argument when
  there is nothing to do hands back `s`, and `scan(out, scratch, s)` returned past `defer scratch.reset()`
  is clean when `scan` copies its answer into `out`. A callee with no body to read
  (a derived function, a constructor, a closure parameter) is read as returning
  memory from every arena it is handed; a pipeline is the call of its right-hand
  side, and pointer arithmetic points where its operand points. An Error's message is such a value:
  stored into caller memory it is L015; returned or propagated by `?` it is
  moved into the function's owner (an `*Arena` parameter no `defer` reaches,
  the `allocs`/`test` arena, a closure's captured arena), and a function with no
  owner whose message may lie in an arena it frees is L015 — there is no
  process-lifetime fallback. An exit is judged against the frees that precede
  it in program order — a `defer` registered before it, or a destroy performed
  before it, on some path (a loop body's counting for its later iterations) —
  so a `return` or `?` above `defer scratch.reset()` is not subject to it.
  **A free is a free at the point it runs**, whoever owns the arena: a direct
  `scratch.reset()` (a borrowed `*Arena` included), a callee handed the arena
  whose body frees it, a closure the function passes (its own `defer`s at the
  closure's exit), a `defer` at the end of its block. A binding whose value
  points into the arena from before that point is stale, and **reading it** —
  returning it, storing it, passing it, interpolating it — is L015, naming the
  free; a value allocated after the free is ordinary memory of a live arena. A
  loop body and a closure body are walked as code that may run again: the top
  of a run holds what any earlier run left at its end or at a `continue` — what
  it freed, and what its bindings came to point into — and what follows the
  body holds what any run left on any way out of it (a `break`, a closure's
  `return`), or what stood before it when it never ran. A callee's summary is
  made the same way, so a loop in it that hands a parameter on is a keep or a
  return of that parameter (`test_l015_loop_carry_*`). Three shapes have no binding to
  read: a value stored where the caller keeps it before the free (it dangles
  there), a call that frees an arena and may return an operand that lives in
  it, and an operand evaluated before a later operand of the same call frees
  its arena (an f-string's text too, built in its arena while an interpolation
  frees it). A callee that reads an argument after freeing the arena it is
  handed beside it is L015 at the call: its summary records which arguments it
  reads after such a free, and the caller knows where they live. A free
  performed through a value that HOLDS the arena is a free of the arena that
  part holds: `h.arena.reset()`, a callee handed `&h` that frees `h.arena`, a
  copy, a constructor's result, a nested holder, and a part of a parameter
  (`c.walk.reset()` of `c: *Chk`) — and a holder of two arenas freed through one
  leaves what the other holds alone (`test_l015_holder_*`). Tests:
  `test/test_l015_*.blz` (`test_l015_reset_point_ok.blz` for the shapes that
  stay legal),
  `test/test_propagated_message_outlives_arena.blz`.
  **L015 is the early warning; the runtime is the net under it, for strings.**
  A string's length word carries the generation of the page its bytes were
  placed in, and every read of its bytes is checked against that page's
  generation now (a two-level shadow covering exactly the pages arena chunks
  have held), so a string read L015 does not see — past its fragment, or on
  another thread — stops at the read: `stale: a string read at <site> lives in
  arena memory that was reset or destroyed after the string was made`. Checks
  an earlier check of the same value covers are left out (`src/live_elide.blz`,
  every read checked only under the grid's reference, `tools/g_grid.py`).
  **A string is checked in every build**; a stale read through a `*T`, a
  `Vec<T>`'s elements, a `HashMap<K, V>`'s entries, an `alloc T {}`, pointer
  arithmetic, or a struct or union holding one of those stops in the build
  `blz run` and `blz test` make (a generation in the pointer's high bits,
  checked at every dereference; `blitzc --checked`). In a release build nothing
  checks it at run time (`DEBT(g-strings-only)`): the compiler refuses the program, with L015,
  or with L021 where it can't follow a function.
  MEMORY.md, "A string read the checker does not see stops at runtime" and "A
  pointer into an arena is checked at every dereference"; tests:
  `test/api_test_stale_read.sh`, `test/test_ptr_tags.blz`,
  `test/api_test_ptr_tags_extern.sh`, `test/api_test_ptr_tags_extern_slots.sh`,
  `test/api_test_ptr_tags_builds.sh`, `test/api_test_ptr_tags_field_loads.sh`,
  `test/test_ptr_tags_loops.blz`, `test/api_test_checked_compiler.sh`,
  `tools/ptr_tags_grid.py`.
- **L016** — L004 for a type a declaration marks as released: `@release(h)`
  before `fn Handle_close(h: Handle)` says the call releases its handle and makes
  `Handle` a type whose values must be — `std/io.blz` marks `File_close`, so an
  opened `File` is held to `defer f.close()?`. A binding that takes the handle
  from an origin (a call declared to return it; a `Result` of it unwrapped by
  `?`, `.value` or `case Ok(h)`; a rebinding) must, ONCE on every path, release it,
  return it, store it in a field or a struct literal, or hand it to a call that
  keeps it. A pass of its own answers it (`Ways_run`, `src/lcm_ways.blz`), over the
  lowered bodies and the call graph of the lifetime model: per place, the WAYS that the
  paths to it may have left, each saying which binding holds which handle and which
  are owed; and per function, the ways it leaves what it is handed. Two paths are joined by
  keeping both, so what is told of a binding is told of the handle it holds on that path. A
  second release, a use or a return after one, a release after the handle was handed on, an
  assignment over a binding that still holds one, a path (a `?` among them) that leaves with
  one, and a closure that gives up a handle it captures twice are L016; `LcTold_ways`
  (`src/lc_told.blz`) says them. A body whose handles it can't follow (an address of a
  handle's binding kept in memory) is refused by L021. **A call is read by the slots its
  operands fill, in every spelling of it** (`ASTNode_call_slots`): the receiver
  of a dot call and the value piped into a call are operands as the written
  arguments are, and an argument written beside a piped value is in the slot
  after the one it is written in — so `Handle_close(f)`, `f.close()` and
  `f |> Handle_close()` are one release, `Sink.of(h)`, `h.sink()` and
  `h |> Sink.of()` one hand-on, and `(n |> Handle_open())?` an origin. A field read
  and a by-value parameter are copies and owe nothing. The mark on anything but
  a by-value struct or union parameter is `E_RELEASE_PARAM`. A type may have
  several release functions, and a call to any of them releases it; a private
  function that passes its handle parameter on, as it came in, to a release
  parameter carries `@release` by inference (src/tc_marks.blz), and a `pub` one
  that does so unmarked is `E_RELEASE_UNMARKED`. Tests:
  `test/test_lifetime_rejects.blz`, `test/test_lifetime_rejects.blz`,
  `test/test_l016_transfer_ok.blz`, `test/test_release_inferred.blz`,
  `test/test_lifetime_rejects.blz`, `test/test_l016_once_rejects.blz`,
  `test/test_l016_spelling_rejects.blz`,
  `test/test_l016_once_ok.blz`, `test/api_test_release_once.sh`
  (`tools/release_once_grid.py`: every pair of consumers on every shape of
  path, each consumer that is a call in every spelling of the call, refused
  cells run with the rule off to show the second release).
- **L009** — a function declares `allocs` *and* an explicit `*Arena` parameter.
  The two arena-sources are redundant and ambiguous; pick one.
- **L011** — an `allocs` function is used as a `spawn` target. The injected
  ambient arena has no defined meaning across the thread boundary.
- **L013** *(typechecker)* — `ambient` used where there is no ambient arena: outside
  any `allocs` context (an `allocs` function, `main`, a `test` block) and outside
  any `with arena` block.
- **`E_MAIN_ENTRY`** — `main` is the program's entry point and an `allocs`
  context: the program's start makes its ambient arena before it runs and
  destroys it after, following `main`'s defers on every exit (`exit(n)` skips
  both). A parameter list or a written `allocs` on `main`, and a call to `main`
  (plain or as a `spawn` target), are rejected. Tests:
  `test/main_programs/main_ambient.blz` (run by `test/api_test_main_programs.sh`), `test/test_main_rejects.blz`.

#### Struct heap allocation — `Foo_alloc` + `alloc Foo {...}`
Every struct gets an auto-generated `Foo.alloc(arena) -> *Foo`: a **zero-initialized
bump allocator**. The compiler emits it, sized by `sizeof(Foo)`, so allocating one object never
spells a byte count; an array of `n` of any type is `arenaAllocTyped(arena, n, T)`
(SYNTAX §12.6). This is the explicit-arena primitive:

```blitz
struct ASTNode
    lexeme: string
    parent: *ASTNode
    children: Vec<*ASTNode>
end

mut n: *ASTNode = ASTNode.alloc(arena)   // zeroed; arena OR `ambient`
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
    root.children.push(kid)   // raw parent/child pointers — no Rc<RefCell<>>
end
```

This is how trees/graphs are built with **direct pointers** (parent↔child cycles
included) where Rust forces `Rc<RefCell<T>>`/`Weak<T>`. Omitted fields fill their
declared defaults (A5) and zero otherwise.

- `alloc Foo {...}` requires an ambient arena — outside an `allocs` fn / `with arena`
  block it is rejected with **L013** (same rule as `ambient`).
- A user-defined `fn Foo_alloc(...)` wins over the auto-generated one (no collision).
- **Generic structs** work too: `alloc Box<i64> {...}` anywhere and `alloc Box<T> {...}`
  inside a `generic fn` (type name re-substitutes per instantiation); each
  instantiation also gets its `<Mangled>_alloc`. Empty `alloc Foo {}` fills declared
  defaults (A5), zeroing the rest.

#### Struct field defaults (A5)

A field may declare a default in the struct definition: `port: i64 = 8080`. Any
struct **literal** (`Config {...}`, `alloc Config {...}`) that omits the field
fills the declared default instead of zero; explicit values always win; spread
(`{ ...base }`) copies its source and is exempt. The struct literal IS the
default constructor — there is no `@derive(Default)` / `Foo_default()` (Golden
Rule #6: that would be a second way). Bare `mut c: Config` declarations and the
`Config.alloc(arena)` primitive stay zero-initialized.

```blitz
struct Config
    port: i64 = 8080
    host: string = "localhost"
    capacity: i64               // no default → zero
end
const c = Config { capacity: 9 } // port = 8080, host = "localhost"
const all = Config {}           // empty literal = all defaults
```

v1: literal-constant defaults only (number/string/bool; computed defaults →
typecheck error "must be a literal constant"); scalar/string/bool fields only;
generic struct fields excluded. Tests:
[test/test_struct_defaults.blz](../../test/test_struct_defaults.blz) +
[test/test_struct_rejects.blz](../../test/test_struct_rejects.blz) +
[test/test_struct_rejects.blz](../../test/test_struct_rejects.blz).

#### Cleanup with `defer` (block-scoped — A6)

`defer <expr>` schedules an expression to run automatically when the **enclosing block** exits (Zig/Odin semantics; a top-level `defer` fires at function exit).
- Defers fire in LIFO order (last declared, first to fire).
- Every exit crossing the block fires them: block fall-through `end`, `return`, `break`/`continue` (fire the defers registered since loop entry), `?` propagation.
- Per-iteration cleanup is direct: a `defer` in a loop body fires at the end of each iteration (no Go-style accumulation).
- Allowed inside `with arena` bodies (fires before the block arena's destroy); `break` crossing a `with arena` block runs the arena cleanup on the jump path.
- Test: [test/test_defer_block_scoped.blz](../../test/test_defer_block_scoped.blz).

```blitz
enum TextError
    Empty
end

fn save(arena: *Arena, path: string, text: string) -> Result<i64>
    const f: File = File.openWrite(arena, path)?
    defer f.close()?                 // top level → runs on every exit below

    if text.length == 0
        return Error(TextError.Empty, "nothing to write")
    end
    f.writeStr(arena, text)?
    return Ok(text.length)
end
```

#### Generational Object Pools (`std/pool.blz`)

For workloads that allocate and free objects at high frequency, traditional Arenas can suffer from memory growth because they only reclaim memory in bulk upon reset.

`Pool<T>` implements a generational slotmap inside the Arena:
- Bumps slot generations on removal to prevent stale-key aliasing/dangling pointers.
- Reuses empty slots efficiently via an internal free-list.
- Fixed capacity initialized at creation.
- Checked at runtime: stale key operations safely return `Error`.

```blitz
import "std/pool.blz"

struct Connection
    fd: i64
end

mut conn: Connection = Connection { fd: 3 }
mut p: Pool<Connection> = Pool.new(arena, 256)
const key = p.insert(conn)?
const active_conn = p.get(key)?
p.remove(key)?
```


**Taking a value out of a place — `displace(place, v)`.** Stores `v` in `place`
and yields the value it held, so a field or an element gives up its value with
no empty state: `const done = displace(b.rows, Vec.new(a, 8))`. It takes the
targets `=` takes, evaluates the value before the place as `=` does, and reads
the type from the place. A field a struct `invariant` covers is
`E_DISPLACE_INVARIANT` (SYNTAX §34).

### Resources & RAII

`resource` declares a handle type whose cleanup is tied to its arena. At codegen
time ([src/codegen_types.blz:133-156](../../src/codegen_types.blz)) every
`resource T` emits:

- A forward-declared `T_close(T* self) -> Result_void` — the drop hook users
  must implement via `implement Disposable for T`.
- `T_newTracked(Arena* a) -> T*` — allocates `T` in `a` **and** registers it
  with `Arena_track_resource(a, ptr, T_close)`.

When `Arena_reset(a)` runs (see [Memory & lifetimes](#memory--lifetimes)
above and `lib/preamble.h`), every tracked resource has its `_close` hook
invoked before the bump offset is reset. Tasks spawned into the same arena are
joined first, so `_close` always runs on a quiesced arena.

```blitz
resource DummyHandle
    fd: i64
end

implement Disposable for DummyHandle
    fn close(self: *DummyHandle)
        print("Closing ")
        println(self.fd)
    end
end

mut h: *DummyHandle = DummyHandle_newTracked(&arena)  // tracked
h.fd = 100
arena.reset()                              // auto-close fires
```

A task takes a resource by pointer (`E_SPAWN_RESOURCE` by value). See [test/test_resource.blz](../../test/test_resource.blz).

### Contracts

Keywords in [src/lexer.blz](../../src/lexer.blz):
`require` (precondition), `ensure` (postcondition), `old(...)` (pre-state
snapshot usable in `ensure`), `result` (the returned value, usable in `ensure`;
in a `Result<T>` function the `Ok` payload), `invariant` (struct invariant; in a
`compose` block, a verifier obligation over the product states).

Static proof attempts live in
[src/contract_verifier.blz](../../src/contract_verifier.blz), emitting **C001**
(proven) and **C002** (kept as a runtime check) — and **`E_CONTRACT_VACUOUS`**
for a clause the prover discharges with every fact about the body withheld, or
one its sibling clauses rule out: it checks nothing, the certificate records it
as `vacuous` rather than proven, and `blz verify` fails on it (R70
R7.3). A proof never assumes that two names are different objects. A call, or a
write through a pointer or a subscript, may change every object of a type it
can reach through the types of what it is handed, and every location a pointer
it holds points at. A task writes while others run, so what any `spawn` of the
program hands on by pointer has no known value in any function; numbers, text,
structs of numbers and channels cost nothing. So an ensure about such a location
stays a runtime check
([src/cv_alias.blz](../../src/cv_alias.blz)). The proof uses four kinds of fact:
- a name the body never writes keeps its entry value — a field path is one name at any depth (`c.inner.value`), and a writer reaches it only past a pointer at one of its hops: there every hop counts, one by value too, and one that the body writes under another name (`c.next = d`, for `q.next.v`) leads elsewhere after it;
- `result` is the value of whichever `return` the call left by, so an ensure that reads it is proven at **every** checked exit, each under the branch conditions that reach it: an `if` body runs where its condition holds, an `else`/`elif` where it does not, and past an `if` whose body always returns only the other side's facts hold (`if amount < left return amount end return left` is two exits, `amount < left` at the first and `amount >= left` at the second). `a and b` holding gives both facts, as `a or b` failing does; `not c` flips `c`. The body runs path by path, and a declaration or an assignment writes the path it is on: a value a branch writes is known on each path where the write is (`mut best = a; if b > best best = b end; return best` returns `a` where `b > a` is false and `b` where it holds), and a write past an early return reaches only the exits after it. Paths stay apart until more than 16 meet; then paths in one state become one, and if that is not enough all of them do, each name keeping only the value they agree on. A local a branch declares is that branch's own (a nested scope may shadow a parameter or a local, and the model reads the branch's binding until the branch ends). Every statement that can hold a `return` is followed: a `for` or `loop` body (and `while`, a `loop` over a `match`) is a branch with no fact, entered zero or more times, in which every name the body writes is unknown at each iteration's start and past the loop, and a `loop` runs on past itself only through its own `break`; a `match` arm (and an `if const`) is a branch whose fact is its pattern — `x == 5` for `case 5`, `1 <= x <= 9` for `case 1 ..= 9`, its guard where the arm has one — with the names it binds unknown in it; a `with` block is a nested block. An ensure about a field of the result (`result.owner`, `result.a.v`, any depth) reads that field of the value returned at each exit — a struct literal's initializer (the last one naming it, else a spread source's field, else the declared default), the same path off a returned name, or the payload of `Ok(...)`;
- an ensure that does not read `result` is judged in the state every exit shares and, where that does not prove it, at each exit in that path's own state — the end of a body that runs off it is an exit too (`if k > 0 c.n = c.n + k end` proves `ensure c.n >= old(c.n)`);
- a leading `if c return Error(...) end` means `c` is false at every checked exit;
- a goal that is a whole multiple of one `require` follows from it.

A `generic fn`'s ensure is proven of the declaration where the proof holds whatever `T` is.
Where it doesn't, each instance the program makes is judged with `T` bound, and the clause is
`proven` only if it is in every one of them. `push` stores a `T` in the buffer, and the only
element that can hold the Vec's own header is one with a `Vec` of its own type in it by value
(`struct Node { kids: Vec<Node> }`): a program with a `Vec<Node>` checks `ensure v.length ==
old(v.length) + 1` at run time, and one without proves it. So a clause of std/ may be `proven` in
one program and `runtime` in another, and the note and the certificate say of how many instances.

What a call may write is read off the types it is handed, following every pointer in them, but
for two: a function of the runtime that only takes memory from an arena writes no object of the
program (`arena_alloc`; `a.reset()` runs cleanups, and may), and a function whose body only
stores through a parameter's own subscript writes slots of that type and follows nothing.
And a pointer to a number points at a field only where the program takes a field's address
(`out(&c.n)`, with `out` touching `p[0]` alone, reaches `n`). An address that is kept or indexed
elsewhere may land on the field beside it, and a C function may hand one out: a program with
either has every number field in reach of every such pointer.

The same paths judge each call of a function with a `require`: the clause, its
parameters read as the call's operands in the state a path holds just before
the call runs, is a **call-site obligation** — `proven` (C001) when, on every
path that reaches the call, the caller's requires, the branch conditions of
that path and the callee's earlier clauses imply it, `runtime` (C002)
otherwise. So `mut t = 1; if a > 0 t = a end; need(t)` meets `require x > 0`:
`t` is `a` where `a > 0` holds and `1` where it does not. A call no path
reaches (after a `return`, a `break`, or a `loop` that never runs on) is a
runtime check. A closure literal's `require` is judged where it is called: at
each call a higher-order function makes through the parameter the literal is
bound to (`f(x)` in `fn apply(x: i64, f: fn(i64) -> i64)`), in that body's
paths — one row per literal a call site passes, named by the instance
(`the closure passed to apply by main, call 2`) — while a name the clause
captures is unknown there; a spawned literal's at its `spawn`, where a
parameter it captures is the spawner's; a fused chain link's closure at that
link, from what the links before it establish of the value it is handed — what
a `filter`'s body gives wherever it may answer true (read by the same path walk,
so through its locals, `if`/`else`, `match` and guards; exits that answer true
under different conditions give only what they share) of what it passes on, a
`map`'s `ensure`s and the value its body returns of what it passes on, each
closure's `require` of its operands — over operands, globals and captures
nothing the chain runs can write, a capture read on each path that reaches the
chain as the value the path holds, so the caller's requires and the path's
conditions about it hold in the chain too; a `fold`'s accumulator is no element, so
none of them reaches it, and a field read through a pointer gives none
(`DEBT(cv-chain-written-facts)`). `blz verify` reports each
one, its verdict line counts them beside the clauses, and the certificate lists
them under `call_sites` ([CLI.md](CLI.md), `verify`, `cert`).

A callee's `ensure` is a fact where its call returned, so contracts compose: with `clamp`
ensuring `result > 0`, `const n = clamp(x); need(n)` meets `require n > 0`, as does
`need(clamp(x) + 1)`. The call's value is a symbol of its own, read wherever the path reads it
(a declaration, an assignment, an operand, a condition, a `return`, a field of a struct it
returns); in the ensure, `result` is that value, a parameter the operand (only while nothing in
the callee writes it), `old(p)` the operand before the call, and a field reached through a
pointer its value at the return, which the caller reads from the statement after the call (and
in its own statement only after it) until anything that may write it runs (before a first such
call it holds its value at entry, so `bump(c)` ensuring `c.n > old(c.n)` gives the caller the
same of its own `old(c.n)`) — another call, an
assignment, a loop's next iteration, a `defer` or a `with` block's cleanup. Codegen checks every
ensure at every return it applies to whatever the verifier proved, so a proven ensure and one
checked at run time are facts alike, a false one stops the program at the callee, and a
recursive callee's ensure is assumed at its own recursive call; a vacuous one states nothing and
is not assumed. A call through a closure parameter gives what every literal bound to it ensures;
a generic callee, its clauses over values of no type parameter. A call that may not run (the
right side of `and`/`or`) gives its facts where it ran — on the branch where the `and` holds, or
the `or` fails. One that declares `Result<T>` may return `Error`, where no ensure is checked, so
its ensures — `result` the payload — are facts where it returned `Ok`: past it as the operand of
`?`, and in an `Ok` arm on its value — a `match` or an `if const Ok(v) = …` on the call, or on a
name bound to it while nothing rebinds that name — whose payload is the call's value and whose
guard runs with them; the `Error` arm and a wildcard take none, and past the `match` only the
paths through the `Ok` arm hold them. A machine event fired gives none
(`DEBT(cv-event-ensure-facts)`).
A `bool` a call returns is no integer fact, so a filter that answers by calling a function still
gives nothing.

Anything else stays a runtime check: a value a loop carries from one iteration to the next, a disjunction as a fact (an arm does not assume the arms before it failed), non-linear arithmetic, or a goal that needs more than two bounds at once (`DEBT(cv-bound-arity)`). An equality counts as the two bounds it is, and `h != 0` makes `h >= 0` strict. A violated runtime check is a
defect of the program, so it **stops the program** in every build, through the
same stop as an integer overflow (R69): a `require` names the caller's
call and line, an `ensure` the function and its clause's line, and an integer
comparison prints both operand values —
`precondition: acc.balance >= amount (150 >= 9000) — withdraw(&acc, ask) at app.blz:31`.
A contract therefore sits on a function of any return type, and a call to one is
a plain call. Where a bad argument is an expected input, the function returns an
`Error` from an `if` in its body instead (`v.at(i)`, `v.pop()`). A test asks for
a stop with `test "name" stops "<text>"`.

```blitz
struct Account
    balance: i64
end

fn withdraw(acc: *Account, amount: i64) -> i64
    require amount > 0
    require acc.balance >= amount
    ensure  acc.balance == old(acc.balance) - amount
    ensure  result >= 0
    acc.balance = acc.balance - amount
    return acc.balance
end
```

#### Struct invariants

A `struct` declaration can carry `invariant` clauses
([src/parser.blz:522](../../src/parser.blz)). Each is lowered to a
`T__check_invariants(T* self, site)` function, and the codegen injects a call to
it **after every field write** on that struct. A failed invariant stops the
program at the write that broke it, like any other contract
(`invariant: value >= 0 (-1 >= 0) — c.value = n at app.blz:7`), whatever the
enclosing function returns. Struct invariants share the `C002` code with
`ensure` clauses the prover could not discharge.

#### `@derive` macros

Custom structs can automatically generate standard implementations using `@derive(...)` decorators:
- **`Equal`** — generates `Foo_equal(a: *Foo, b: *Foo) -> bool` to perform field-by-field equality checks.
- **`Hash`** — generates `Foo_hash(self: *Foo) -> u64` computing an FNV-1a hash of all fields.
- **`Show`** — generates `Foo_toString(self: *Foo, arena: *Arena) -> string` returning a structured string representation. (The body uses StringBuilder, from the prelude's `std/string.blz`.)
- **`Equal`/`Hash`/`Show` recurse into nested struct-value fields** (A3): a field whose type derives the same trait calls that type's own `_equal`/`_hash`/`_toString`, so it must also derive the trait — rejected at typecheck otherwise (same composition rule as `Clone`). Pointer fields stay shallow; generic-container element recursion is v1-out-of-scope.
- **`Clone`** — generates `Foo_clone(src: *Foo, arena: *Arena) -> Foo` performing a **fully deep** copy into the target arena, independent of the source: strings are duplicated, nested structs and pointer-to-Clone-struct fields recurse, runtime pointer cycles terminate via a memo, and owning containers (`Vec`/`Result`/`Pool`/`HashMap`) re-allocate their backing arrays. A struct-value field (or container element) whose type does not itself `@derive(Clone)` is rejected at typecheck. `Channel<T>` is intentionally shallow (handle to a shared endpoint).
- **`Destroy`** — forward-declares `Foo_destroy(self: *Foo) -> Result_void` (user-written body) and generates a **recursive deep wrapper** `Foo__destroy_deep` (A4) plus a tracked allocator `Foo_allocTracked(arena: *Arena) -> *Foo` that registers the wrapper with the arena's cleanup list. On arena reset/destroy the wrapper runs the user destructor FIRST (Rust Drop order), then recurses into Destroy-deriving struct-VALUE fields and Destroy-element containers (`Vec<T>` in index order, `Pool<T>` occupied slots only) in field declaration order — first error wins, every cleanup still runs. Pointer fields are aliases and never recursed (double-destroy hazard). Topological `depends_on=` ordering stays evidence-deferred. Test: [test/test_derive_destroy_deep.blz](../../test/test_derive_destroy_deep.blz).

```blitz
@derive(Equal, Hash, Show, Clone, Destroy)
struct Session
    id: i64
    owner: string
end

// Destructor body must be provided manually by the user
fn Session_destroy(self: *Session)
    println("Destroying session")
end
```

#### `@doc` intent annotation

`@doc(purpose: "..." why: "... @require @ensure") <fn|struct|machine>` attaches
natural-language intent to a declaration. Inert — codegen never reads it; it is
the WHY channel of the behavioral knowledge graph, projected by `blitz doc`
(**Intent** / **Rationale (UNVERIFIED)** tiers) and `blitz graph query`
(`purpose`/`rationale` fields). `purpose:` is required (exactly one); `why:`
repeats; adjacent string literals concatenate. The closed `@`-reference set
(`@field(<name>)`, `@require`, `@ensure`) is validated for existence at
typecheck — a dangling reference is **`E_DOC_DANGLING_REF`** (mis-addressing
caught; prose content stays unverified by design). Carries no predicates —
contracts remain the single home of every predicate. Stacks with `@derive`
(`@doc` first). Tests: `test_doc_annotation.blz`, `test_doc_rejects.blz`.

### Protocols & `implement`

`protocol P ... end` declares a set of method signatures written against
`Self`, the implementing type (`Parser_parseProtocolDef`,
[src/parser_func.blz](../../src/parser_func.blz)). `implement P for T ... end`
supplies P's methods for a concrete type, and the typechecker holds it to
that claim (`TC_check_implement`, [src/tc_protocols.blz](../../src/tc_protocols.blz)):
P must be a protocol the file can see (`E_UNKNOWN_PROTOCOL`), every method
P declares must be there (`E_IMPL_MISSING`) with P's signature, `Self` read
as T (`E_IMPL_SIGNATURE`), and nothing else (`E_IMPL_EXTRA`). Each method inside an
`implement` block is rewritten at parse time to a prefixed free function
`T_method`, so callers use the existing UFCS dispatch: `value.method()` resolves
to `T_method(&value)`.

```blitz
struct Point
    x: i64
    y: i64
end

mut p: Point = Point { x: 1, y: 2 }

protocol Printable
    fn to_string(self: *Self) -> string
end

implement Printable for Point
    fn to_string(self: *Point) -> string
        return "Point(..)"
    end
end

const s: string = p.to_string()     // UFCS → Point_to_string(&p)
```

There is no dynamic dispatch: a `protocol` is a compile-time contract that the
implementing type must satisfy. The one protocol the language declares is
`Disposable` (`std/io.blz`, `fn close(self: *Self)`), consumed by
[Resources & RAII](#resources--raii).

### Effects & capabilities

`performs` and `allow` keywords (lexer lines 244, 247). Module headers can
declare `allow fs`, `allow fs, rng`, and capability-restricted forms:

```blitz
allow fs path("data/*.json")
allow net host("localhost")
```

A grant constrains every argument whose parameter the callee's declaration
marks `@path(<param>)` / `@host(<param>)` (std/ marks every function that takes
a path or a host). The argument is judged by where its value comes from
(`TC_mark_operand`, [src/tc_marks.blz](../../src/tc_marks.blz)): a
value known at compile time against the caller's file grants (`E003`); the
enclosing function's own parameter passed on unchanged carries the same mark,
moving the obligation to its callers — **inferred on a private function**, by a
least fixpoint over the call edges the body pass records (`TC_infer_marks`, the
shape effect rows use), and **written on a `pub` one**, whose marks are its
published surface (`E_GRANT_UNMARKED` names the mark otherwise). The same
inference moves `@release` onto a private function that passes its handle
parameter on to a release parameter, so a `fn finish(f: File)` wrapper
discharges its caller's L016 (`E_RELEASE_UNMARKED` on a `pub` one), and every
release function of a type is honoured, not only the first; an inferred mark
prints as a written one (`blz doc`'s **Marks.** line, `graph query … decl`'s
`marks`); anything
else is judged by the std leaf that takes it, before its system call, by the
same rule (`__blitz_leaf_path` / `__blitz_leaf_host` in
[lib/preamble.h](../../lib/preamble.h)), and a mismatch is an `Error` naming the
grant. **The grant travels with the call**: the check
reads every grant of its kind on the call path — each function of a granted file
links its file's static grant table onto a per-thread chain for its frame's
life, and `spawn` hands a task its creator's chain — so a helper in a file with
no grant, or a wider one, cannot do for a granted caller what that caller's
grant refuses, and the Error names the grant and the file that declares it. A
path is matched as it resolves (`.` and `..` taken), and one a grant narrows is
opened beneath the grant's directory through no link. A
program that declares no grant emits no table or link. One grant holds
one pattern; a file's `allow` lines combine. Full rules:
[SYNTAX.md "Granular resource capabilities"](SYNTAX.md).

Effects observed across the stdlib: `fs`, `env`, `stdio`, `proc`, `net`, `rng`, `time`, `sync`, `unsafe` (`Effect_kind`, [src/effect_kinds.blz](../../src/effect_kinds.blz)). Any other name in `performs` or `allow` is `E_UNKNOWN_EFFECT`, which lists every effect with what it covers.

### Tagged unions & `match`

`union U ... end` declares a sum type with optional payloads. Codegen
([src/codegen_types.blz:159](../../src/codegen_types.blz)) lowers each `union`
to a `typedef enum { U_V1, U_V2, … } U_Tag` plus a `struct U { U_Tag tag;
union { … } payload; }`.

```blitz
union Coord
    Origin               // no payload
    D2(i64)              // single payload
    D3(string)
end

fn describe(c: Coord)
    match c
        case Coord.Origin =>      println(0)
        case Coord.D2(val) =>     println(val)
        case Coord.D3(s) =>       println(s)
    end
end
```

Variants must be qualified (`Coord.Origin`, not bare `Origin`) — the
typechecker emits a targeted hint otherwise
([src/tc_hints.blz](../../src/tc_hints.blz)). A variant is written
`<Union>.<Variant>` in every position, like every name that belongs to a type:
`Coord.D2(3)` constructs, a bare `Coord.Origin` is the no-payload value (and,
compared with a value's `.tag`, the tag), `case Coord.D2(val)` matches. The flat
`Coord_D2` is the C name — **`E_MEMBER_SPELLING`**; a union built by hand
(`Coord { tag: … }`, a write to `.tag` / `.payload.X`) is **`E_UNION_LITERAL`**,
and a read of `.payload.X` outside a pattern **`E_UNION_PAYLOAD`**;
and a function named like a member (`fn Coord_D2`), or a member written twice in
one declaration, is **`E_DUP_MEMBER`**; a payload pattern on a variant that has
none (`case Coord.Origin(x)`) is **`E_PAYLOAD_BINDING`**
([src/tc_members.blz](../../src/tc_members.blz), R65).

**Exhaustiveness is enforced.** The typechecker
([src/typechecker.blz:1111](../../src/typechecker.blz)) walks every `match`
over a union and verifies every variant is covered. If any are missing, the
hint engine ([src/tc_hints.blz](../../src/tc_hints.blz), `TCHint_match_non_exhaustive`) emits:

```
E_MATCH_EXHAUSTIVE: Match is not exhaustive: <missing variants> are unhandled.
```

Either cover all variants or add `case _ =>` to catch the rest. See
[test/test_variant_rejects.blz](../../test/test_variant_rejects.blz).

#### Extended patterns

Beyond simple union variants, `match` in Blitz supports five advanced pattern shapes that can compose with one another:

1. **Literal patterns** — match exact scalar values (`i64`, `bool`, `string`):
   ```blitz
   const status: i64 = 200

   match status
       case 200 => println("OK")
       case 404 => println("Not Found")
       case _   => println("Other")
   end
   ```
2. **Or-patterns** — match one of multiple alternatives using `|`. Alternatives
   may carry **payload bindings** (A1b): one binding, same name in every
   alternative, equal payload types (typechecked); the value sources from
   whichever variant matched (tag-dispatched ternary). Test:
   [test/test_match_or_payload.blz](../../test/test_match_or_payload.blz).
   ```blitz
   union Shape
       Circle(i64)
       Square(i64)
       Label(string)
   end

   fn kind(code: i64) -> string
       match code
           case 301 | 302 | 307 | 308 => return "redirect"
           case _                     => return "ok"
       end
   end

   fn measure(s: Shape) -> i64
       match s
           case Shape.Circle(n) | Shape.Square(n) => return n * 2
           case Shape.Label(t)                    => return t.length
       end
   end
   ```
3. **Range patterns** — match inclusive integer ranges using `..=`.
   **Integer-only by design** (A1b-3): Rust *removed* float patterns
   (NaN/precision footgun) and no mainstream language has string-range
   patterns — the canonical form for both is a **guarded wildcard arm**
   (`case _ if String_cmp(s, "a") >= 0 and String_cmp(s, "n") < 0 =>`;
   `case _ if score >= 0.9 =>`). See
   [test/test_string_cmp.blz](../../test/test_string_cmp.blz).
   ```blitz
   const score: i64 = 95

   match score
       case 90 ..= 100 => println("Grade A")
       case 80 ..= 89  => println("Grade B")
       case _          => println("Other")
   end
   ```
4. **Guard clauses** — attach conditional guards using `if <cond>` (guarded arms do not count toward exhaustiveness). Variants must be fully-qualified (`<Union>.<Variant>`):
   ```blitz
   union Parsed
       Number(i64)
       Word(string)
   end

   mut parsed: Parsed = Parsed.Number(-1)

   match parsed
       case Parsed.Number(n) if n < 0 => println("negative")
       case Parsed.Number(n)          => println("non-negative")
       case Parsed.Word(w)            => println(w)
   end
   ```
5. **Struct destructuring patterns** — destruct and match struct values by
   field. Patterns **nest** (A1b): a field pattern may itself be a struct
   pattern, recursing to any depth — tests AND together with dotted paths,
   bindings extract nested fields. Test:
   [test/test_match_nested_struct.blz](../../test/test_match_nested_struct.blz).
   ```blitz
   mut pt: Point = Point { x: 0, y: 0 }

   match pt
       case Point { x: 0, y: 0 } => println("origin")
       case Point { x: 0, y }    => println(y) // binds y in scope
       case Point { x, y }       => println("elsewhere")
   end
   struct Outer
       inner: Point
       tag: i64
   end

   mut o: Outer = Outer { inner: Point { x: 0, y: 7 }, tag: 1 }

   match o
       case Outer { inner: Point { x: 0, y }, tag: 1 } => println(y)  // y = o.inner.y
       case _                                          => println("other")
   end
   ```

### State machines

`machine M ... end` declares a finite-state machine with states and
transitions. Keywords: `state`, `terminal` (marks a final state), `on`
(transition), `when` (transition guard), `store` (attach context storage),
`compose` (submachine inclusion).

```blitz
machine BankAccount
    state Active
    state Frozen
    state Closed terminal

    on freeze: Active -> Frozen
    on close: Frozen -> Closed
end
```

A machine body holds one member per line: `state <Name>`, with `terminal` after
the name on that line for a final state, and `on <event>: <From> -> <To>`. The
priors a model reaches for are each a coded parse error that rewrites the line:
`terminal state Done` / `final state Done` (`E_TERMINAL_PREFIX` — read as the
suffix of the state ABOVE, it would mark the wrong state terminal),
`event x:` / `transition x:` (`E_MACHINE_EVENT`), `state A, B` (`E_STATE_LIST`),
and any other opening word (`E_MACHINE_MEMBER`).

A machine value is a literal naming the state it starts in —
`BankAccount { state: BankAccount.Active }`, or the same after `alloc`. There is
no default state: `BankAccount {}` is `E_MACHINE_STATE`, naming the first
declared state. `state` is the machine's one field. No zero stands for a machine
(`TC_check_literal_machine`, [src/tc_held.blz](../../src/tc_held.blz)): a field
left out of a literal, `S.alloc(arena)` and `p?.account` are `E_MACHINE_STATE`,
and a `mut a: BankAccount` is read after it is assigned (`L006`).

What the verifier proves is said of the declaration, and two checks
([src/tc_machine.blz](../../src/tc_machine.blz)) make it hold of the program:
every state, event and member that a `machine` or a `compose` names is a declared
one (`E_UNKNOWN_MEMBER`, `E_MEMBER_SPELLING`), and `state` is written by the
literal and the events alone (`E_READONLY_FIELD`; an integer is
`E_INT_CONVERT`).

Each `on name: From -> To` lowers to a function
`M_name(machine: *M, ...) -> Result_void` that checks the current state, then
assigns `machine->state = M_To`. Calling a transition from an invalid state
returns `Error_void` rather than aborting — unreachable transitions are a
value, not a panic. The typechecker registers each transition under exactly
that signature (the machine as a pointer receiver, then the arm's parameters),
so a call is checked like any other: `E_ARITY`, `E_ARG_TYPE` (the prefix form
without its `&`), and `E_UNUSED_RESULT` — a bare `t.go()`
drops the only report of a refused firing, so it is consumed (`t.go()?`, or a
binding that branches on `.ok`). The witness names the arm and the states it
refuses, read off the arm; an arm whose sources are every state of the machine
can never refuse and is called bare.

**Multi-origin transitions.** A transition may list several source states as an
explicit union — `on shutdown: Active | Frozen -> Closed` — which lowers to a
**single** `M_shutdown` function whose guard is OR-extended over every listed
source. This is the canonical way to give every non-terminal state a direct path
to a terminal so `V003` passes (no hub-state workaround). A multi-origin arm is a
pure state-set transition: it may not also carry params or `require`/`ensure`
contracts. Two separate arms with the same event name are rejected with
`E_DUP_EVENT` (each arm is one C function), so the union is the one obvious form; there is no
`_`/`any` wildcard source.

**Transition contracts.** A transition may carry parameters plus
`require`/`ensure` clauses between the `on` line and `end`, which are checked
identically to function contracts. The transition itself writes only the
state, so its `ensure` is checked against what the caller did before firing
it; an `ensure` the `require` clauses already hold would check nothing
(`E_CONTRACT_VACUOUS`):

```blitz
machine Session
    state Active
    state Closed terminal

    on withdraw(account: *Account, amount: i64): Active -> Active
        require amount > 0
        ensure  account.balance >= 0
    end

    on shutdown: Active -> Closed
end
```

**Static verification** ([src/verifier.blz](../../src/verifier.blz)) runs under
`blitz verify`:

| Code | Meaning |
|------|---------|
| `V001` | Unreachable state (no transition enters it) |
| `V002` | Deadlock state (non-terminal with no outgoing transition) |
| `V003` | Infinite cycle with no terminal reachable |

**Test generation** (`blitz testgen`, [src/testgen.blz](../../src/testgen.blz))
emits BFS path-coverage tests, invalid-transition no-op tests, cycle-stability
tests, contract boundary tests, and union variant tests from these
declarations. See [CLI.md](CLI.md#testgen--generate-tests-from-state-machines-and-contracts) for the certificate format.

### Generics

- Declarations: `generic struct Vec<T>`, `generic fn Vec_push<T>(v: *Vec<T>, x: T)`,
  multi-param `<K, V>` ([src/parser.blz:1406-1407](../../src/parser.blz)).
- TypeChecker validates arg count and resolves unknown generic bases
  ([src/typechecker.blz:569](../../src/typechecker.blz),
  [src/tc_hints.blz:57-74](../../src/tc_hints.blz)).
- Codegen mangles to flat C names: `Vec<i64>` → `Vec_i64`,
  `HashMap<string, i64>` → `HashMap_string_i64`
  ([src/codegen_types.blz:58-66](../../src/codegen_types.blz)).
- Built-in generics pre-registered in the parser: `Ok`, `Error`, `Result`,
  `Channel` ([src/parser.blz:161-163](../../src/parser.blz)).
- **Nesting bound (`E_TYPE_NEST`)**: generic type arguments nest at most 32
  levels; deeper nesting gets a clean CodegenError (name an intermediate
  struct to flatten) instead of an unbounded monomorphization walk. The
  mangler threads an explicit `depth` parameter
  ([src/codegen_generics.blz](../../src/codegen_generics.blz)). Tests:
  [test/test_type_rejects.blz](../../test/test_type_rejects.blz),
  [test/test_type_nest_ok.blz](../../test/test_type_nest_ok.blz).

### Closures-as-arguments
Blitz has **no first-class closure values**: a closure `fn(...) ... end` may only
be passed directly as a function argument, never stored, returned, or put in a
struct field (rejected with `E_CLOSURE_STORE`). A higher-order function declares
the closure parameter with the phantom type `fn(T1, T2) -> R`.

```blitz
fn apply_twice(x: i64, body: fn(i64) -> i64) -> i64
    return body(body(x))
end

const r = apply_twice(5, fn(n: i64) -> i64
    return n * 2
end)   // → 20
```

**Types left out, and the receiver dot** (#1813). `v.filter(fn(p) return p.age >= 18
end)` is `Vec_filter<Person>(&v, fn(p: Person) -> bool ...)`: one pass
([src/tc_closure_types.blz](../../src/tc_closure_types.blz)) settles a call that takes
a closure before anything judges or types it — the receiver becomes the argument it
is, and the types the literal and the call leave out are written on them — so the
lifetime checkers, the contract verifier and codegen read the one shape they always
read. Diagnostics: `E_ARITY` (the closure's own count), `E_TARG_CTX` (a result only the
closure says, and it returns no typed value), `E_UFCS_CLOSURE` (a receiver typed by a
type parameter). Tests:
[test/test_closure_forms.blz](../../test/test_closure_forms.blz),
[test/test_closure_forms_rejects.blz](../../test/test_closure_forms_rejects.blz).

**A function's name as the argument** (#1834). `v.map(twice)` is
`v.map(fn(x) return twice(x) end)`: the same pass writes the literal the name
stands for (`TC_names_to_closures`) and marks it with the name, for a declared
function, a type's, a generic one, an `@extern` and a closure parameter handed on,
so no later pass meets a second form. The written-out closure is refused where the
name alone would give the call the same types (`E_FN_WRAPPED`); a name in any
other place is `E_FN_VALUE`. `tools/closure_forms_grid.py` compares the two
spellings' C and the lifetime model's report of them. Tests:
[test/test_named_function_argument.blz](../../test/test_named_function_argument.blz),
[test/test_named_function_argument_rejects.blz](../../test/test_named_function_argument_rejects.blz).

**Lowering** (not C function pointers — see
vision-08 (V08)): a pre-pass tags each
closure call-site; codegen emits a sibling C helper holding the closure body plus
a per-call-site monomorphized instance of the HOF whose `body(...)` calls dispatch
directly to the helper. The call-site is rewritten to the instance, dropping the
closure argument ([src/codegen_spawn.blz](../../src/codegen_spawn.blz) closure
section; parse in [src/parser_expr.blz](../../src/parser_expr.blz) +
[src/parser.blz](../../src/parser.blz) `__fn_type__`).

```c
static i64 __clo_0(i64 n) { return n * 2; }
i64 apply_twice__clo0(i64 x) { return __clo_0(__clo_0(x)); }
__auto_type r = apply_twice__clo0(5);
```

A closure may **capture** outer locals by referencing them — in its body or in
its `require`/`ensure` clauses (`old(...)` included), which run in the helper
too; an `ensure`'s `result` is the returned value, never a capture. The captured
binding is threaded as a hidden trailing argument to the helper + instance, by
reference (`T*`): what the closure writes or allocates through it — a `mut` local,
a parameter's `push`, a captured `Arena` — is what the enclosing function sees. Generic HOFs (`generic fn Vec_fold<T,R>(v, init, body: fn(R,T)->R)`)
work — the closure-instance monomorphization composes with type-param
substitution. **Shipped:** monomorphic + generic HOFs, read + `mut`-write-back
captures, `p.with`, eager iterator combinators (`std/iter.blz`) and fused lazy
chains (`v.iter()`), which end in a number, a bool or, with `collect()`, a `Vec`
([test/test_chain_collect.blz](../../test/test_chain_collect.blz)). Tests:
[test/test_closure_basic_ok.blz](../../test/test_closure_basic_ok.blz),
[test/test_closure_capture_ok.blz](../../test/test_closure_capture_ok.blz),
[test/test_closure_mut_capture_ok.blz](../../test/test_closure_mut_capture_ok.blz),
[test/test_closure_vecfold_ok.blz](../../test/test_closure_vecfold_ok.blz).

### Pipelines (`|>`)

Left-associative syntactic sugar for function calls, parsed at the lowest
precedence above assignment ([src/parser_expr.blz:518](../../src/parser_expr.blz)).
`x |> f(a, b)` rewrites at codegen time
([src/codegen.blz:433](../../src/codegen.blz)) to `f(x, a, b)`.

**Which slot the piped value fills.** It fills the first parameter slot whose
DECLARED type accepts it, with the written arguments filling the others in
order. There is no positional rule, because the right answer is not positional —
`10 |> magic_add(5)` pipes into slot 0, `"x" |> append_to(&sb)` into slot 1 of 2,
`"x" |> String.slice(a, 0, 4)` into slot 1 of 4:

```blitz
fn pipe_demo(arena: *Arena) -> string
    return "hello" |> String.slice(arena, 0, 4) |> String.concat(arena, " world")
    // → String_concat(arena, String_slice(arena, "hello", 0, 4), " world")
end
```

The slot is read off the callee's declared parameters — a generic callee's
with its written type arguments substituted — by one judgment the checker and
codegen both ask (`TC_pipe_fit`), which keeps the pipeline short for the
ubiquitous `fn(arena, value, …)` stdlib shape without reordering arguments by
hand. The slot is never read off how the first argument is *spelled*: a
variable's name (`arena`, `pool`) cannot move the piped value to another slot.

Because the arguments line up against the declaration, the right-hand call is
**argument-type-checked** (`E_ARG_TYPE`). A value arena is
auto-`&`'d at the slot it occupies, like every other call path.

**The RHS keeps the namespace spelling.** `x |> String.concat(a, last)` writes
`String.` on purpose: the piped value fills one of the callee's slots, so there
is no receiver to move left of a dot. A receiver call there (`last.concat(a)`)
already fills a slot with its receiver, so nothing says where `x` goes: it is
`E_PIPE_RECEIVER` (it reached GCC as a call to the bare method). This is the one place the namespace form is load-bearing rather than a
second spelling.

v1 limitation: when the callee's signature does not resolve (a generic
instantiation, a local function pointer) the old spelling heuristic is kept as a
fallback, so the name-sensitivity survives there. See
[test/test_pipeline.blz](../../test/test_pipeline.blz) and
[test/test_calls_rejects.blz](../../test/test_calls_rejects.blz).

### Error propagation

Postfix `?` unwraps any `Result<T>` inline ([src/parser_expr.blz:282](../../src/parser_expr.blz)).
Functions without an explicit return type are auto-wrapped as `Result_void`
(automagic void — see [docs/ai/skills/03_errors_as_values.md](skills/03_errors_as_values.md)).

### Unit testing — native `test` block
Native `test "name" ... end` blocks (not `fn test_x() -> bool`). The compiler
lowers each block to `fn(__blitz_arena: *Arena) -> Result<void>` (an `allocs`
context) and emits the harness `main()` itself, so a file with ≥1 `test` block
may not declare its own `fn main()`. Run with `blitz test <file.blz>` or `blitz
test` (whole `test/` suite).

- Assertions are **errors-as-values** — `assert` / `assertEq` / `assertNe` are
  compiler intrinsics returning `Result<void>` (value-aware diff: `expected 25,
  got 24`); `assertOk<T>` / `assertErr<T>` / `assertTrue` / `assertFalse` are
  `std/test.blz` helpers. Consume with `?` so the first failure propagates — tests
  never panic.
- Arena-per-test isolation; table-driven `cases [ <struct-literal>, … ]` with `case`
  as the implicit per-row binding. See SYNTAX.md §25 + CLAUDE.md canonical idiom.
- Each test (and `cases` row) runs in its own process, so a test that stops the
  program — an overflow, an out-of-range `v[i]`, a violated contract — fails
  with the report and the suite continues. `test "name" stops "<text>"` expects
  the stop: it passes only when the body stops with a report containing the
  text (`E_STOPS_TEXT` for a missing or empty text, `E_STOPS_ORDER` for a
  `stops` after `cases`/`performs`).
- `test "name" rejects "<text>"` expects a **compile-time rejection**: the body is
  a whole compilation unit (any top-level declarations, kept as source and never
  lexed as part of the file), judged in-process by the pipeline `blz run` runs —
  parse, typecheck, the verifiers, codegen and GCC's syntax check — on the file
  minus its `test` blocks plus the body, at the file's own line numbers. It passes
  when the unit is rejected with a diagnostic containing the text, and fails when
  it compiles or is rejected without it (`E_REJECTS_TEXT` for a missing or empty
  text, `E_REJECTS_HEADER` for `rejects` beside `stops`/`cases`/`performs`).

### Verification tools

- `blitz verify` — runs state-machine verifier (V001–V003), lifetime checker
  (L001–L003), and static contract prover (C001–C002).
- `blitz testgen` — generates tests from machines, contracts, and unions
  ([src/testgen.blz](../../src/testgen.blz)).
- `blitz api` — machine-readable JSON-over-stdio interface for agents; see
  [§Compiler API](#compiler-api-blitz-api) below.

### Verification certificates

`blitz verify --json` and `blitz api` (modes `full` and `verify`) emit a
structured **certificate** on success, declaring what the compiler was able to
prove about the program. One emitter writes it for every entry point,
`API_emitCertificate` in [src/api.blz](../../src/api.blz); `phase` names the last
stage that ran — `"verify"` for `verify`, `"codegen"` for `full`. In each
`state_machines` entry, `reachability`, `deadlock_free` and `termination` are
the three checks' verdicts, each named for the property that held. Every
machine, composition and contract row carries `file`, the file that declares
it: the path as the program spelled it, or `std/<module>.blz` for a std/
module. The contracts of the std/ functions the program uses (`Vec_push`, …)
are listed too — the program runs those checks — attributed to their module,
so a reader keeps the program's own with `select(.file | startswith("std/") | not)`.
`spec_lock` and `pinned` say which `blitz.spec.lock` applied and the status of
each pinned item (always `ok` here: a lock that refuses the program refuses its
certificate, `E_SPEC_LOCK`). `blz cert` prints the certificate alone and
`blz cert diff` reports the decreases between two ([CLI.md](CLI.md), `cert`).
Shape:

```json
{
  "success": true,
  "phase": "codegen",
  "errors": [],
  "certificate": {
    "source_file": "app.blz",
    "guarantees": [
      "All state machines are deadlock-free",
      "All state machines have termination paths",
      "No arena lifetime violations detected",
      "All Result types are handled",
      "No unreachable states"
    ],
    "effects": {
      "pure_functions":   [...],
      "fs_functions":     [...],
      "env_functions":    [...],
      "stdio_functions":  [...],
      "net_functions":    [...],
      "rng_functions":    [...],
      "time_functions":   [...],
      "sync_functions":   [...],
      "purity_proven":    true
    },
    "capabilities": {
      "modules": [
        { "file": "app.blz",
          "allowed_effects": "fs",
          "constraints": [{ "type": "path", "pattern": "data/*.json" }] }
      ],
      "enforcement_status": "verified"
    },
    "concurrency": {
      "spawns_count":      N,
      "channels_count":    N
    }
  }
}
```

The `guarantees` list is fixed across runs; the `effects`, `capabilities`, and
`concurrency` sections are populated per-program. Agents should consume the
JSON rather than the prose lines — the strings are stable but the structure is
the contract.

### Compiler API (`blitz api`)

`blitz api` ([src/api.blz](../../src/api.blz)) opens a JSON-over-stdio REPL:
one request per line, one response per line.

```
echo '{"mode": "full", "source": "app.blz"}' | ./build/blitzc api
```

Modes (dispatched at [src/api.blz:225,298,446](../../src/api.blz)):

| Mode | Pipeline stages run | Returns |
|------|---------------------|---------|
| `syntax`    | parser | syntax errors, or `{success: true, phase: "syntax"}` |
| `typecheck` | parser + typechecker | semantic errors, or `{success: true, phase: "typecheck"}` |
| `full`      | parser + typechecker + codegen | errors **or** a full `certificate` block |

Error responses always carry a `phase` (`syntax`, `typecheck`, `io`) and an
`errors[]` array of `{ id, code, severity, message, line, [fix] }` records. See
[CLI.md §api](CLI.md#api--machine-readable-compilation-api) for the complete
schema and error-code set.

### Observability

`trace <mode>` declarations and the `--trace=<mode>` CLI flag emit structured JSON
runtime events on stderr. Both read one table, [`src/trace_mode.blz`](../../src/trace_mode.blz):
`machines`, `contracts`, `arenas`, `concurrency`, `all`. A name it does not hold is
`E_TRACE_MODE` in either position, never a word dropped in silence.
A declaration may name the one machine or contract-carrying declaration its mode
traces (`trace machines Door`, `trace contracts halve`); a target that would trace
nothing is `E_TRACE_TARGET`. `--trace=` takes one mode per flag; repeat it for several. `concurrency` emits
`spawn`, `send`, `recv`, `join` and `cancel`, naming tasks and channels by
sequence number, each spawn, send and recv by its source site, and each `send` or
`recv` the runtime refused with R002, at the program's line that asked
([CLI.md](CLI.md#structured-concurrency-flags)). Each event is written when it
happens, so the trace can be read live while the program runs. Tracing is chosen
at compile time, so an untraced program contains no trace code
([SYNTAX.md §32](SYNTAX.md)).

### Concurrency

From [std/concurrency.blz](../../std/concurrency.blz) and
[lib/preamble.h](../../lib/preamble.h):

- `spawn(arena) fn(...)` keyword — named-call form and inline function-literal
  form. Auto-captures enclosing parameters; N-argument spawns are packable as
  `int64_t`-sized values (channels, ints, bools, pointers).
- Generic channels: `Channel<T>` struct plus `Channel_new<T>`, `Channel_send<T>`,
  `Channel_recv<T>`; monomorphized per T. A channel is a value: a worker takes
  one as a parameter declared `Channel<T>`. The runtime entry points under them
  (`blitz_spawn`, `blitz_channel_*`) are private to std/.
- `Arena.checkCancelled` — the one runtime entry point a program calls by name (`performs sync`).
- Arena-scoped cooperative join: `arena.reset()` joins every task that was
  spawned in the arena; channels are invalidated on reset (R002). A handle is
  a generational key into a process-wide channel registry (`lib/preamble.h`),
  not an address: the channel's memory is the registry's, freed once the reset
  has retired it and the last op inside has left, so a stale handle is R002
  even after the arena's memory is reused, and a task of another arena blocked
  on the channel is woken too.
- Lifetime checks specific to spawn: **L002** (channel in longer-lived arena,
  [src/lifetime_checker.blz:381](../../src/lifetime_checker.blz)), **L003**
  (any local captured in a spawn literal body — `mut` / `const` / `for` binding,
  [src/lifetime_checker.blz:423](../../src/lifetime_checker.blz)), **L018**
  (a shared pointer whose memory — another arena's, or a local's — can be freed
  before the task's arena joins the task, [src/lc_model.blz](../../src/lc_model.blz);
  tests [test/test_l018_rejects.blz](../../test/test_l018_rejects.blz),
  [test/test_l018_ok.blz](../../test/test_l018_ok.blz)).
- Type checks specific to spawn: **T042** (spawn without `*Arena` first arg),
  **T043** (`Channel<T>` without type argument).
- Runtime checks: **R001** (task timed out past arena grace period, emitted from
  [lib/preamble.h:508](../../lib/preamble.h)), **R002** (op on channel whose
  arena was reset, `blitz_channel_send_begin` / `blitz_channel_recv_begin` in
  [lib/preamble.h](../../lib/preamble.h)).

### Top-level `const` — module-scoped named constants

Module-scoped immutable constants folded at compile time.

- **Syntax**: `const NAME: Type = <expr>` or `const NAME = <expr>` (type inferred).
  Reuses the same `const` keyword and `Parser_parseVarDecl` path; the typechecker
  distinguishes top-level placement by position as a direct `Program` child.
- **Const-expression subset**: literals (i64/f64/bool/string), members of an enum, unary `-`/`not`,
  binary arithmetic/bitwise/comparison operators, references to other global consts.
  Function calls are rejected with `E_CONST_NOT_COMPTIME`.
- **Order-independent**: like `fn` declarations; evaluated in a post-`extract_globals`
  pass (`TypeChecker_eval_global_consts`) that resolves forward references
  recursively with a visit-state cycle detector.
- **Cycle detection**: a circular reference chain emits `E_CONST_CYCLE` naming the
  offending const.
- **Top-level `mut` rejection**: `E_GLOBAL_MUT` with an actionable explanation
  (parser passes the `VariableDecl` to the typechecker for the cleaner diagnostic
  instead of a generic parse error).
- **Fold-enabled contexts**: expression position, contract predicates (`require`/
  `ensure`), f-string interpolation, `Vec_new` capacity arguments, struct field
  defaults (A5), and match literal/range patterns.
- **Match patterns**: `case CONST_NAME =>` folds a global const to a literal test.
  Global const lookup precedes the union-variant underscore heuristic so names like
  `MAX_DEPTH` are not mis-classified as union variants. String consts lower to
  `String_eq`; scalar consts lower to `==`.
- **Codegen**: emits `static const <type> NAME = <folded-value>;` in the
  `// --- Top-Level Constants ---` section of the output C file. Strings emit as
  `static const string NAME = { (char*)"literal", (i64)(sizeof("literal") - 1) };`.
  i64 arithmetic is fully folded to a decimal literal at typecheck time;
  f64 expressions keep the C expression form (C handles constant folding there).
- **Diagnostics**: `E_GLOBAL_MUT`, `E_CONST_CYCLE`, `E_CONST_NOT_COMPTIME`.
- **Tests**: `test/test_const_global.blz` (19 tests: basic types, folding, field
  defaults, f-strings, Vec capacity, match patterns, contracts, shadowing).
- **Interaction coverage**: see INTERACTIONS.md rows for global-const × f-string,
  contracts, field defaults, match patterns, Vec capacity, test blocks, generics.

---

## Standard Library

Function names below are the exact declarations found in `std/*.blz` — the
underscore IS the C symbol, so that is the DECLARATION spelling. At a **call
site** the receiver takes the dot: `s.concat(arena, "!")`, resolved by the
compiler to `String_concat(arena, s, "!")`. See "String call spelling" below.

### Std structs — fields are read, never set

A struct `std/` declares is std's to build and to write: outside `std/` its
fields are read, and a literal (a spread and `alloc` included), an assignment,
`&field` and a receiver call that takes a field by address are each
**`E_READONLY_FIELD`** — for every struct whose declaring module is `std/`
(`TC_std_struct` reads the declaration; there is no list of names). The
diagnostic names the std functions to use, read off std's declarations: the
ones that return the type for a literal, the ones whose body works on the field
for a write. The runtime entry points that take a channel as a bare `i64`
(`blitz_channel_*`, `blitz_spawn`) are private to std (`E_PRIVATE`; from a C
header the program binds, `E_EXTERN_STD_PRIVATE`), and a worker takes its channel as a parameter declared `Channel<T>`.

```blitz
import "std/concurrency.blz"

fn worker(ch: Channel<string>, word: string) -> Result<void> performs sync
    return ch.send(word)                 // the parameter IS the channel
end

fn run(arena: *Arena) -> Result<string> performs sync
    mut ch: Channel<string> = Channel.new(arena, 1)
    spawn(arena) worker(ch, "typed")     // not `ch.handle` + `Channel<string> { handle: h }`
    mut sb: StringBuilder = StringBuilder.new(arena, 16)
    sb.append(ch.recv(arena)?)
    const mark: i64 = sb.length          // read
    sb.append("!")
    sb.truncate(mark)                    // not `sb.length = mark`
    return Ok(sb.build())
end
```

Functions added so that nothing needs a field write: `sb.truncate(n)`,
`bw.reserve(n)` / `bw.commit(n)`, `PoolKey.none()`, `conn.markClosed()`,
`Vec.empty(arena)`, `ch.slabFootprint()`, `HttpRequest.new`,
`HttpRequest.setHeader`, `HttpRoute.new`, `FileStat.new`, `WsFrame.new`.
Not covered: a handle (`E_OPAQUE_FIELD`), a `string` (`E_STRING_LITERAL`), a
package's or the program's own structs, and the zero value of a field a literal
leaves out. IDIOMS "Std structs", SYNTAX §33;
[`test/test_std_owned_rejects.blz`](../../test/test_std_owned_rejects.blz),
[`test/test_std_built_values.blz`](../../test/test_std_built_values.blz).

### String call spelling — the receiver takes the dot

A string method's `string` parameter is its receiver, so it moves left of the dot
and out of the argument list — `s.endsWith(x)`, and `s.length` (a **field**, no
parens). The three functions with no string receiver stay namespace calls:
`String.fromInt(a, n)`, `String.fromChar(a, c)`, `String.join(a, arr, sep)`. Same
split as the containers: `Vec.new(arena, 4)` constructs, `v.push(10)` operates.

```blitz
fn shout(arena: *Arena, s: string) -> string
    const n: i64 = s.length
    return s.concat(arena, "!")        // arena-first: hoists ahead of the receiver
end
```

Thirteen methods declare the arena as parameter 0 and the receiver as parameter 1
(`concat`, `slice`, `trim`, `trimLeft`, `trimRight`, `toLower`, `toUpper`,
`replace`, `split`, `repeat`, `padLeft`, `padRight`, `reverse`). The hoist is
derived from the callee's declared parameters — `CodeGen_string_recv_slot`
(`src/codegen_function.blz`) and `TC_ufcs_receiver_slot` (`src/typechecker.blz`)
— not from a name list, so all thirteen behave alike. A **string literal** resolves as a receiver too (`"a b".split(a, " ")`).

A receiver is **any expression whose type resolves** — a named binding, a string
literal, a field at any depth, a call, a **chained** call (`raw.trim(a).toUpper(a)`,
for any type, not just strings), a **`Result<T>` payload**, or an element indexed
out of any container, a generic one included (`vb[0].get()` on a
`Vec<Box<i64>>`) — and an uppercase-initial binding (a `SCREAMING_SNAKE` const)
is a value like any other. One shape keeps the namespace form: a **pipeline
RHS** (the piped value fills the receiver slot). A receiver's type is the one the
typechecker recorded, which the collect pass also reads (R72); one that
does not resolve is `E_UFCS_RECV`.

Diagnostics: `E_UFCS_RECV` (receiver's type does not resolve), `E_ARITY` and
`E_ARG_TYPE` (both fire on the dot form, with the receiver counted at the slot it
occupies). Full reference: [SYNTAX.md §30](SYNTAX.md).

### `std/string.blz`

Core: `String_at`, `String_isAlpha`, `String_isDigit`,
`String_isAlphaNumeric`, `String_isWhitespace`, `String_eq`, `String_cmp`
(lexicographic memcmp-style compare — the guard-based string-range ingredient),
`String_slice`, `String_concat`, `String_contains`, `String_toInt`,
`String_fromChar`, `String_hash`, `String_keyHash`, `String_startsWith`, `String_endsWith`,
`String_indexOf`, `String_trim`, `String_toLower`, `String_toUpper`,
`String_fromInt`, `String_replace`, `String_split`.

Constructors of a string over bytes, the only two (a `string { … }` literal is
`E_STRING_LITERAL`, std/ included): `String.placed(p, n)` — `n` bytes newly
placed at `p` in an arena, tagged with their page's generation — and
`s.view(start, n)` — the bytes `[start, start + n)` of `s`, sharing its tag, a
range outside `s` a `bounds:` stop. `s.trimView()`, `s.trimLeftView()` and
`s.trimRightView()` are views of `s` made that way: what `trim`, `trimLeft` and
`trimRight` copy, without the copy. In C (an `@extern` header), a string's byte
count is `BLZ_LEN(s)`; its field is `tlen`, a length word whose high bits carry
the generation.

Builder: `StringBuilder_new`, `StringBuilder_grow`, `StringBuilder_append`,
`StringBuilder_appendChar`, `StringBuilder_build`,
`StringBuilder_clear`.


### `std/vec.blz` (generic)

`Vec_new<T>`, `Vec_filled<T>`, `Vec_push<T>`, `Vec_at<T>`, `Vec_truncate<T>`,
`Vec_remaining<T>` — and the element access `v[i]`, which is the language's.

### `std/hashmap.blz` (generic `HashMap<K, V>`)

`HashMap_new<K, V>`, `HashMap_insert<K, V>` (returns `Result<void>`; `Error` when
full), `HashMap_get<K, V>`, `HashMap_has<K, V>`, `HashMap_remove<K, V>`
(tombstone — probe chains survive), `HashMap_keys<K, V>`
(returns `Vec<K>`). THE map type, for every key and value type (Golden Rule #6).

Key kinds: `string`; integer scalars/bool/char/enums (splitmix64-mixed);
structs with `@derive(Equal, Hash)`. `f64`/`f32` and raw-pointer keys are
compile errors BY DESIGN (the `__key_hash`/`__key_eq` intrinsics name the fix).
Composes with `@derive(Clone)` (deep-clone, layout preserved) and
`@derive(Destroy)` (occupied keys AND values recurse). Tests:
`test/test_hashmap.blz`, `test/test_hashmap_rejects.blz`,
`test/test_hashmap_rejects.blz`.

### `std/hashset.blz` (generic `HashSet<T>`)

`HashSet_new<T>`, `HashSet_insert<T>`, `HashSet_insert<T>`,
`HashSet_contains<T>`, `HashSet_remove<T>`, the `length` field,
`HashSet_items<T>`. A thin wrapper over `HashMap<T, bool>`, so it inherits every
HashMap key kind (including `HashSet<string>`).

### `std/buffer.blz`

`Buffer_new`, `Buffer_grow`, `Buffer_writeU8`, `Buffer_writeU16BE`,
`Buffer_writeI16BE`, `Buffer_writeU32BE`, `Buffer_writeI32BE`,
`Buffer_writeU64BE`, `Buffer_writeI64BE`,
`Buffer_writeBytes`, `Buffer_remaining`, `Buffer_readU8`, `Buffer_readU16BE`,
`Buffer_readI16BE`, `Buffer_readU32BE`, `Buffer_readI32BE`,
`Buffer_readU64BE`, `Buffer_readI64BE`, `Buffer_peekU8`,
`Buffer_slice`, `Buffer_length`, `Buffer_reset`, `Buffer_seek`, `Buffer_asString`.

The multi-byte integer accessors come in six **inverse pairs** (`u16`/`i16`,
`u32`/`i32`, `u64`/`i64`): the signedness lives in the reader, and the two writers of a width
emit the same two's-complement bytes.

### `std/io.blz`

Files: `File_read`, `File_openWrite`, `File_openAppend`, `File_createOwnerOnly` (mode `0o600`, exclusive), `File_writeStr`, `File_close` (`Result<void>`), `File_write`,
`File_exists`, `File_isDir`, `File_isFile` (each `Result<bool>`), `File_remove`, `File_size` (`Result<i64>`), `File_link`,
`File_stat` (`Result<FileStat>`: `size`, `mtimeNs`, `ctimeNs`, `isDir`, `isFile`, `mode`, `dev`, `ino`, `owner`), `Path_canonical` (`Result<string>`) — every Error that names a path carries
`strerror(errno)` and the path, in the caller's arena.

Console: `print`, `println`, and their stderr twins `eprint`, `eprintln`; each takes
one string, integer, float or bool.

Misc: `Random.float`, `Random.seed` (`performs rng`), `sleep` (`performs time`),
`exit` (`performs unsafe`), `Stdin_readLine`, `Stdin_isEOF` (`performs stdio`).

Clocks (`performs time`), each named for the clock it reads: `Time_epochSeconds` and
`Time_epochMillis` (the wall clock, since 1970 — a timestamp) and `Time_monotonicMillis`
(a clock that never runs backwards — subtract two readings for a duration). A clock
name that says no clock (`Time.now()`, `Time.millis()`, `currentTimeMillis`) is
`E_UNKNOWN_FN` naming all three.

### `std/math.blz`

Four comparison **generics** — `abs<T>`, `min<T>`, `max<T>`, `clamp<T>` — each one
name over every numeric type, with the type argument inferred from the binding's
annotation or a literal argument (see *Type-argument inference*). A
hand-monomorphized `*_i64`/`*_f64` pair is the pattern CLAUDE.md forbids user code
from writing; each instantiation mangles to one C name per type, so `abs<i64>` is
`abs_i64` in C.

Plus `pow_i64` (`Result<i64>`, square-and-multiply; `Error` on a negative
exponent OR when the true result does not fit i64, checked by division against
`I64_MAX`/`I64_MIN` before each multiply — never by inspecting a wrapped
value), `gcd`, `lcm`, `Random.range`, `Random.seed`, `Random.float`, the numeric
conversions `toInt_f64` / `x.toInt()` (`Result<i64>` — the ONLY float-to-integer narrowing, since the
implicit one is rejected; `Error` on NaN and out-of-range, where the bare C cast
is undefined) / `toFloat_i64` / `n.toFloat()`, the constants `MATH_PI` / `MATH_E` / `MATH_TAU` /
`MATH_SQRT2` / `I64_MAX` / `I64_MIN`, and the libm wrappers (`sqrt_f64`, `floor_f64`, `ceil_f64`,
`round_f64`, `trunc_f64`, `pow_f64`, the trig/log family). `pow_i64` and `pow_f64`
are NOT a genericizable pair — `pow_f64` binds libc `pow` while `pow_i64` is a
Blitz function with a different return type — so both remain. Full table:
[STDLIB.md](STDLIB.md).

### `std/process.blz`

`Command` — a program by its absolute path, its arguments, environment, folder and streams —
with `Command_timeout`, `Command_run` (`Result<ProcessOutput>`) and `Command_start` (`Result<Process>`); no shell
between. `Process_wait` carries `@release`, so a `Process` is waited for once (L016). Tables:
[STDLIB.md](STDLIB.md) "Programs".

### `std/os.blz`

`OS_argCount`, `OS_getArg`, `OS_cpuCount`, `OS_catchInterrupt`, `OS_interruptedBy`,
`OS_getenv` (`string`, empty when unset), `Dir_create`, `Dir_createOwnerOnly`, `Dir_open` (`Result<Dir>`), `Dir_read`, `Dir_close`
(on a `Dir`). `Dir_close` carries `@release`, so a `Dir` taken from its
open is held to a release (L016). (`Time_*` live in `std/io.blz`, not here.)

### `std/json.blz`

Types: `JSONType_Null`, `JSONType_Bool`, `JSONType_Number`, `JSONType_String`,
`JSONType_Array`, `JSONType_Object`.

Parser internals: `JSONParser_new`, `JSONParser_error`, `JSONParser_peek`,
`JSONParser_advance`, `JSONParser_skipWhitespace`, `JSONParser_parseString`,
`JSONParser_parseArray`, `JSONParser_parseObject`, `JSONParser_parseValue`.

Read API: `JSON_parse` (returns `Result<*JSONNode>` — consume with `?`),
`JSON_get`, `JSON_index`, `JSON_getString`, `JSON_getBool`, `JSON_getInt`,
`JSON_getFloat`.

Write / build API: `JSON_newNull`, `JSON_newBool`, `JSON_newInt`,
`JSON_newFloat`, `JSON_newString`, `JSON_newArray`, `JSON_newObject`,
`JSON_push`, `JSON_set`, `JSON_stringify`, `JSON_stringifyNode`,
`JSON_appendEscaped`.

### `std/crypto.blz`

`Crypto_sha1`, `Crypto_sha1Hex`, `Crypto_sha256Hex` (FIPS 180-4; the integrity
primitive `blitz install` uses to verify package tarballs), `Crypto_base64Encode`,
`Crypto_base64Decode`, and **Ed25519** (RFC 8032) author signatures —
`Crypto_ed25519PublicKey` (seed→pubkey), `Crypto_ed25519Sign` (→128-hex detached sig),
`Crypto_ed25519Verify` (→bool). All effect-free: pure computations over their arguments. SHA/base64 in `lib/preamble.h`.
**Random bytes from the OS** — `Crypto_randomBytes(arena, n)` (raw) and
`Crypto_randomHex(arena, n)` (`2n` lowercase hex digits; `n = 32` is an Ed25519 seed) →
`Result<string>`, `performs rng`: `getrandom(2)` / `arc4random_buf` / `BCryptGenRandom` /
WASI `getentropy`, never the clock-seeded `Random.float` stream — the source every secret std
mints draws from (the WebSocket client masking key, `blz keygen`'s seed). A negative `n`
stops (`require n >= 0`); an OS failure is an `Error`.
Ed25519+SHA-512 vendored in `lib/preamble_crypto_ed25519.h` (derived from TweetNaCl and
ref10, public domain; radix-2^51 field arithmetic and a base-point comb, within a small factor
of openssl's speed), cross-validated against `openssl pkeyutl` + RFC-8032 vectors; a
signature whose S is not below L is rejected (RFC 8032 §5.1.7).

### `std/net.blz` (`performs net`)

`Net_socket`, `Net_bind`, `Net_connect`, `Net_localPort`, `Net_listen`,
`Net_accept`, `Net_send`, `Net_recv`, `Net_close`, `Net_setNonblocking`;
`Net_peek` (look without consuming) and the framing readers built on it,
`Net_recvUntil` (through the delimiter and nothing past it) and
`Net_recvExactly`.
`Net_connect(host, port)` is the client side (`@host(host)`, so a `host(...)`
grant constrains it); `Net_localPort(sock)` reads the port a socket is bound or
connected to, so a listener on port 0 can be reached without guessing. Both are
exercised end to end — echo and a full WebSocket client handshake against a
Blitz server on a spawn task — in `test/test_net.blz` and
`test/test_ws_client_e2e.blz`.

### `std/http.blz` (HTTP/1.1 server)

Request: `Http_parseRequest`, `HttpRequest_header` (name in any case).
Response: `HttpResponse_new`, `HttpResponse_setHeader` (name in any case),
`HttpResponse_serialize` (always states `Content-Length` unless the status
carries no body, `Http_statusHasBody`), `Http_200`, `Http_404`, `Http_400`, `Http_500`,
`Http_sendResponse`.
Router: `HttpRouter_new`, `HttpRouter_add`, `HttpRouter_match`.

### `std/ws.blz` (WebSocket RFC 6455)

Opcodes: `WS_OPCODE_TEXT`, `WS_OPCODE_BINARY`, `WS_OPCODE_CLOSE`,
`WS_OPCODE_PING`, `WS_OPCODE_PONG`, `WS_OPCODE_CONTINUATION`.
Core: `Ws_computeAcceptKey`, `Ws_handshake`, `WsConn_new`, `Ws_send`,
`Ws_sendFrame`, `Ws_recv` (next whole message: fragments reassembled, ping
answered, close echoed), `Ws_readFrame` (exactly one frame off the socket),
`Ws_close`; pure codec `Ws_encodeFrame`, `Ws_decodeFrame`,
`Ws_decodeFrameFull`.
Checked against curl, Python's `json` and a raw RFC 6455 client by
`rosetta/503_http_ws_json`.

### `std/concurrency.blz`

FFI entry points (`performs sync`), private to std/: `blitz_spawn`, `blitz_channel_new`,
`blitz_channel_send_begin`, `blitz_channel_send_commit`,
`blitz_channel_recv_begin`, `blitz_channel_recv_commit` (L.2.6b two-phase
send/recv with per-slot slab pool), `blitz_channel_slab_footprint`. Public:
`Arena.checkCancelled`, `ch.slabFootprint()`.
Generic wrapper: `Channel<T>`, `Channel_new<T>`, `Channel_send<T>`,
`Channel_recv<T>` (receiver-owned `(dst, ch)`, L.2.6b).

---

## Tooling

### Package manager — `blitz install` / `blz add` / `remove`
A dependency manager whose defining property is **auditability by construction**:
a package is `.blz` source + a `blitz.toml` manifest — never install-time scripts,
never binaries. The installer only ever fetches, verifies, unpacks, and compiles.
Data layer in [`src/pkg.blz`](../../src/pkg.blz), install driver split between
[`src/pkg_cli.blz`](../../src/pkg_cli.blz) (the binary makes every trust decision)
and [`blitz.sh`](../../blitz.sh) (bash only moves bytes: `curl` + `tar`).

- **Private names per package** — a package's private declarations are emitted
  under C names qualified by the package's identity (name + locked version) and
  module directory ([`src/pkg_qualify.blz`](../../src/pkg_qualify.blz)), so two
  packages may each declare a private `helper`; public names stay clean.
  End to end: [`test/api_test_pkg_private_collision.sh`](../../test/api_test_pkg_private_collision.sh).
- **Manifest / lockfile** — `blitz.toml` and `blitz.lock` in a **strict TOML
  subset** (closed header whitelist `[package]`/`[deps]`/`[deps.paths]`/`[pin]`/
  `[registry]`; only `\"`/`\\` escapes; duplicate-key/table + any out-of-subset
  construct rejected by name). Deps declare **exact minimums**; the lock pins exact
  version + sha256 + source, and from line 0.14 on ends with `[end]` (which 0.13
  reads), so one that was cut is refused. Manifests carry `blitz = "0.MINOR"` — the **language
  line** the package targets (exact-match both directions, since a too-new compiler
  breaks an old package as hard as a too-old one).
- **Resolution** — **MVS** (Minimum Version Selection, Go's algorithm; no SAT
  solver): max-of-minimums per package within one **compatibility unit** (the major
  version, except major 0 where the unit is `0.MINOR` — any 0.x minor may break).
  Two units of one package in the graph → `N002`, listing both requirers and three
  fixes (upgrade / `[pin]` / drop). A `[pin]` in the **root** manifest forces an
  exact version graph-wide — the documented escape hatch. Only the manifests of the
  selected versions are read, for a version that lost isn't in the lock. Where no package
  needs itself through others that gives exactly one selection, from any lock and in any
  order of fetches; where none is found for packages that need each other in a circle, each
  gets the highest version that a package seen asks for, less what nothing selected needs
  (`Pkg_highest`). A package's need for itself counts for nothing. Against a plain reference
  over random registries: [`test/api_test_pkg_plan_random.sh`](../../test/api_test_pkg_plan_random.sh).
- **What decides is pinned** — the manifest of a version is the one inside its package,
  whose sha256 the lock has; the loose `blitz.toml` that a registry has beside it is never
  read. The versions that the lock pins are asked for first, so with the same `blitz.toml`
  no mirror can change what is installed (`Pkg_plan`). One holds as long as `blitz.toml`, a pin
  or another that holds names it, and one that can't be read may name each of the others
  (`Pkg_locked_needs`). A lock with a version that nothing names, which came of a circle, says in a
  comment what `blitz.toml` asked for, and holds whole unless less is asked for now
  (`Pkg_over_lock`).
  Any other package that can't be read is told only if it is selected. Only `blitz.toml` changes the lock,
  and each change is said (`+ more 1.0.0`, `good 1.0.0 → 1.0.1`, `- old 2.1.0`). A pinned
  package whose need the lock lacks stops the install.
  [`test/api_test_pkg_pinned_manifests.sh`](../../test/api_test_pkg_pinned_manifests.sh).
- **`blitz install`** — driver loop: resolve → take the missing packages → re-resolve
  to fixpoint; per package fetch → **sha256 verify** (byte-pinned once locked,
  TOFU on first resolve) → **safe extract** (reject absolute/`..` paths + symlinks;
  extract to temp) → **layout validate** (the tarball's internal `blitz.toml` name +
  version must match what was requested; no reserved top-level dir); then, for the selected ones, atomic rename
  into `.blitz/pkg/<name>-<version>/` → write `blitz.lock` → append `.blitz/` to
  `.gitignore`. Nothing enters the cache before it verifies. Every step reads one copy
  of `blitz.toml` and `blitz.lock`, taken at the start and compared with the files
  before the rename.
- **Missing is not unreadable** — a file that a check depends on (`blitz.lock`,
  `blitz.toml`, a mirror's `log.txt`, a registry's `owner.pub`, the author's key) may be
  missing the first time, and then there is nothing to check against. One that is there
  and can't be read, is empty or was cut stops the command (`N001` in a compile), naming
  the file and the reason: the check it holds is never skipped. For `install`, `add`,
  `remove`, `publish` and `registry-add` a link to nothing isn't a missing file either. The grid of files and
  states: [`test/api_test_pkg_unreadable.sh`](../../test/api_test_pkg_unreadable.sh).
- **`blz add <name>@<version>` / `blz remove <name>`** — format-preserving `[deps]`
  edits (`Pkg_manifest_add_dep`/`remove_dep`, re-parsed before write) + re-resolve.
  `add` requires an explicit version (no registry index for "latest" in v1);
  removing the last dep drops `blitz.lock`.
- **`blz link` / `unlink`** — manage the `blz`-on-PATH symlink (bare `install` is the
  package command).
- **`blz --version`** — the compiler's own version (`Blitz_version()`, `src/pkg.blz`).
- **Registry reference impl** — a registry is a static directory
  (`<name>/<version>/{blitz.toml, tarball}` + `log.txt`) any HTTP server can serve.
  `blz registry-add <dir> <tarball>` populates it and appends to the **transparency
  log** — an append-only, hash-chained file (`name  version  sha256  pubkey-fp
  entry_hash`) where each entry folds in the previous entry's hash, so rewriting
  history is detectable (`blitz pkg log-verify`). On `install`, a serving mirror's
  `log.txt` must record the fetched tarball's sha256, and its chain must verify; only a
  mirror that answers that it has none (404 or 410, or no such file) is taken without. The
  binary alone understands a `file:` address (`Pkg_mirror_folder`), so a log is looked for in the
  folder that it is read from, however the address is written; curl is asked every other. `Pkg_log_*` in `src/pkg.blz`.

- **`blz keygen` / `blz publish`** — signed author publishing. `keygen` creates an
  **Ed25519** keypair (private seed from `Crypto_randomHex`, the OS CSPRNG, created
  exclusively and `0600`, never transmitted).
  `publish` rejects `[deps.paths]`, builds + sha256s the tarball, and **signs
  `name|version|sha256`**; the binary TOFU-stores the author's public key as the name's
  owner on first publish (`<registry>/keys/<name>.pub`) and requires that same key +
  a verifying signature on every later publish (name-takeover guard), then appends the
  transparency log with the key fingerprint. Re-publishing a version is refused
  (immutable). v1 publishes to a **filesystem** registry; an active HTTP publish receiver
  is deferred (registry-operator territory).

Package imports use the ordinary `import "name/file.blz"` form, resolved via the
4th import root (see [Modules & imports](#modules--imports)). Diagnostics:
`N002`–`N006`. Full design: R22;
reference: [SYNTAX.md §27](SYNTAX.md), [CLI.md](CLI.md). **v1 out of scope** (gated):
public registry (needs signed tree heads + witnesses), workspaces, global cache,
pre-release tags, active HTTP publish receiver.

### Behavioral documents — `blitz doc`
`blitz doc <file.blz>` projects the verification certificate into a read-only
Markdown **behavioral document**: per-declaration contracts (every
`require` / `ensure` / `invariant` with full predicate text + a **proven** /
**runtime-checked** / **caller-enforced** badge), state-machine V001–V003
verdicts, per-function effects (`pure` / `performs …`), a shape header (clause
counts + proven/runtime split + machine count), and a **reverse-edge index**
(`Used by` — which in-file functions call this one; the descriptive "blast
radius" query — an edge is the callee the typechecker resolved for a direct
call, so `b.bump()` and `B_bump(b)` are one edge — with no lifetime/escape
inference). Imports are filtered out via FileBoundary attribution. The document
is regenerated from source on every run (never stored), so it cannot drift, and
is ~12–16× smaller than the source it summarizes. The same per-clause contract
status is also surfaced in the compiler-API certificate's `contracts` array
(`{fn, clause, predicate, status, line}`). Implemented in `src/doc_emit.blz` +
`src/contract_verifier.blz` (structured clause recording + predicate printer).
The **witness tiers** render concrete examples generated from the spec, labeled
*generated, not executed*: contract-boundary inputs per `require param OP
int-literal` clause (tightest pass · violating value → Error, via TestGen's
boundary semantics) and machine paths (shortest event sequence to each terminal
state). **Dependency edges** are descriptive AST-token facts: per-fn `Uses`,
per-struct `Field types`, per-compose participants + V004 verdict, and the
reverse-edge `Used by` index. The `graph patch` **Semantic Documentation Gate**
reports undocumented fn/struct/machine payloads per-op (`doc_warnings`) and
fails pre-write with `G010` under `--strict-docs`. Full design:
`R21*.md`.

The same graph is queryable per-declaration via **`blitz graph query <file>
<decl|contracts|callers|calls|effects|body|grant> <name>`** — every verb
resolving the name through one lookup that knows `test` blocks, and refusing,
with the verbs that do, an entry it has no meaning for — narrow JSON answers for
agents (certified provenness in ~75 tokens vs ~1,060 for the full certificate;
blast-radius in ~120 tokens vs ~114,000 for reading the file; ~15 ms for a
stdlib file, about 1 s for one of the compiler's).
Deliberately a CLI, not an MCP server (zero standing context cost). See CLI.md
§`graph query` + the measured benchmark in
R21.

What a file exposes is printed by **`blz graph surface`**: with files, their
`pub` signatures (the checked-in `std/surface.txt` is this output for std/);
with **`--program=<root.blz>`**, the *real* surface of every file of the program
— each declaration, `pub` or not, that the typechecker's name resolution bound
from a different file (a call in any spelling, a type written in a signature,
field or literal, a const, enum member, variant, machine state or event, a field
read, a pattern, `implement P for T`), one line each with its promise, its
contracts and their status, and how many other files use it; `--summary` prints
one row per file (lines, declarations, declarations on the real surface). A
`test` block is not a use. A reference that binds to no declaration and to
nothing of the language fails the run, naming its line — on the compiler's own
src/main.blz and on every `rosetta/` entry there are none. Implemented in `src/graph_uses.blz`; tests in
`src/graph_uses_test.blz`. See CLI.md §`graph surface`.

---

## Error / diagnostic codes

Only codes below are actually emitted as literal strings somewhere in the
compiler or runtime — verified via grep.

| Code   | Where emitted                                                      | Meaning                                                        |
|--------|--------------------------------------------------------------------|----------------------------------------------------------------|
| `T042` | `src/typechecker.blz:783,804,817`                                  | `spawn` first argument is not `*Arena`                         |
| `T043` | `src/typechecker.blz:528,538`                                      | `Channel<T>` used without its type argument                    |
| `IO01` | `src/api.blz:393`                                                  | I/O error (file not found / unreadable)                        |
| `CG01` | `src/api.blz` (`api` mode), `src/graph.blz` (`Graph_gate_check`)  | The emitted C could not be written, or the gate's codegen probe rejected a candidate without a diagnostic of its own — an emission error carries its own code |
| `B001` | `src/api.blz:258,293`                                              | C backend compile/link failure (full log in `raw`)             |
| `V001` | `src/verifier.blz:162`                                             | Unreachable state                                              |
| `V002` | `src/verifier.blz:180`                                             | Deadlock state                                                 |
| `V003` | `src/verifier.blz:232`                                             | Infinite cycle                                                 |
| `V004` | `src/verifier.blz:190, 245`                                       | Invariant violated in composition (counter-example trace)      |
| `V004-PARTIAL` | `src/verifier.blz` (`Verifier_check_compose`)              | Not verified: exploration stopped at `--verify-limit` — an error in `verify`/`check`, a warning in `run`/`test` |
| `L001` | `src/lifetime_checker.blz:202`                                     | Shorter-lifetime reference stored in longer-lived arena        |
| `L002` | `src/lifetime_checker.blz:487`                                     | Channel passed to task in arena of longer lifetime             |
| `L003` | `src/lifetime_checker.blz:423`                                     | Spawn body captures a local of the enclosing function — `mut`, `const`, or a `for` binding (locals never reach the task; pass it as an argument) |
| `L018` | `src/lc_model.blz` (`Lcm_spawn`, `Lcm_tasks_free`), `src/lc_told.blz` | A spawned task shares, by pointer, memory freed before its arena joins it: another arena reset or destroyed after the spawn and before the task's arena, or a local whose block ends first; a callee's task is judged at the call |
| `L004` | `src/lc_told.blz` (`LcTold_owed`)                                   | Arena handle created but not consumed before function exit     |
| `L007` | `src/typechecker.blz:447,459`                                      | `Channel<T>` transit-safety violation (a `*T`, a `ptr` or a function crossing threads; deep-walks struct fields + union payloads) |
| `E_SPAWN_VALUE` | `src/typechecker.blz` (`TypeChecker_check_expr`) | A `spawn` anywhere but a statement — bound, returned, passed or used as an operand: a spawn has no value (no task handle); its task is joined by its arena's reset/destroy and reports through a `Channel` |
| `L015` | `src/lc_model.blz` (`Lcm_run`), `src/lc_told.blz` (`LcTold_judge`), `src/lc_text.blz` (its sentences) | A read of memory after a free of its arena, by whatever path the pointer took; a value that points into an arena the function frees leaving it (return, caller-memory store, caller-owned container that keeps it); an Error's message leaving a function that has no arena outliving it to hold the text; an arena allocated in or freed again after its destroy |
| `L021` | `src/lc_model.blz` (`Lcm_give_up`), `src/lc_told.blz` (`LcTold_judge`), `src/lc_text.blz` (`Lcm_unjudged_text`) | A body that the lifetime model can't follow, told by `verify` and `cert` of every body, and by a build of those that a root reaches (`main`, a `test`, and with no `main` a `pub` function), so nothing is said of its memory: a limit of the checker, refused and never accepted in silence |
| `L009` | `src/lifetime_checker.blz:154`                                     | `allocs` function also declares an explicit `*Arena` parameter |
| `L016` | `src/lc_told.blz` (`LcTold_ways`), `src/lifetime_checker.blz` (`LC_report_handle_lost`, `LC_report_handle_again`), found by `src/lcm_ways.blz` | A handle of a `@release`-marked type (std's `File`, or the program's own) taken from an origin and, on some path, neither released nor handed on; or given up twice on one, used after its release, or assigned over while its binding still holds one |
| `L011` | `src/lifetime_checker.blz:262`                                     | `allocs` function used as a `spawn` target                     |
| `L013` | `src/typechecker.blz:642`                                          | `ambient` used outside an `allocs` context (an `allocs` function, `main`, a `test` block) or `with arena` block |
| `E_MAIN_ENTRY` | `src/parser_func.blz` (`Parser_mainContext`), `src/tc_hints.blz` (`TCHint_main_call`) | `main` declared with parameters or with `allocs` (it is already an `allocs` context), or called — plainly or as a `spawn` target |
| `E_PRIVATE` | `src/tc_hints.blz` (`TCHint_private`) | A declaration private to its module (its DIRECTORY) is named from outside it — as a call in any spelling, or as a type in a parameter, return, or local annotation |
| `E_PRIV_LEAK` | `src/tc_hints.blz` (`TCHint_priv_leak`) | A `pub` declaration exposes a private one (parameter/return type, `pub` struct field, union payload, generic argument, container element type, closure phantom signature, or contract predicate) |
| `E_INT_CONVERT` | `src/tc_intconv.blz` (`TC_d4_conversion`) | An implicit integer conversion that can change the value (a narrowing or a sign change) — write `checked(n)` or `wrapping(n)`; or, in an enum's slot, a constant that no member has (`TC_no_member`) or an integer that an `i64` doesn't hold (`TC_d4_enum_slot`) — write a member, or `checked(n)`; or an integer into a machine's state (`TC_d4_state_slot`), which no form makes one |
| `E_MIXED_SIGN` | `src/tc_intconv.blz` (`TC_d4_mixed_sign`), `src/tc_const.blz` (`TypeChecker_const_operands_meet`) | An arithmetic/bitwise/comparison operator whose integer operands meet in a type that cannot hold both (`u64` vs `i64`); of two top-level consts, one whose value that type doesn't hold |
| `E_WIDENED_OP` | `src/tc_intconv.blz` (`TC_d4_widened_op`) | A `+ - * <<` / unary `-` result implicitly widened after being computed at the narrower operands' width |
| `E_RAW_SUBSCRIPT` | `src/tc_bounds.blz` (`TC_report_raw_subscript`) | A raw pointer subscript — `p[i]` on a `*T`, or a container's raw buffer `v.data[i]` — written outside `raw(...)` |
| `E_RAW_NOOP` | `src/tc_bounds.blz` (`TC_check_raw_form`), `src/parser_expr.blz` (`raw(raw(...))`) | `raw(...)` with no raw pointer subscript written inside it (`raw(v[i])` on a Vec, a callee's subscript) |
| `E_RAW_ARITY` | `src/parser_expr.blz` (`Parser_rawForm`) | `raw(...)` with other than exactly one argument |
| `E_INDEX_TYPE` | `src/tc_bounds.blz` (`TC_check_indexable`) | `[]` on a value with no elements — a number, a struct, a HashMap (named: `m.get(key)`), a pointer to no value (`ptr`, `*void`), as a value and as a target |
| `E_ASSIGN_CONST` | `src/tc_hints.blz` (`TCHint_assignment_constant`, `TCHint_assignment_const_storage`, `TCHint_const_receiver`) | Assigning a `const` binding, writing into storage it names at any depth, or passing it to a call slot the callee writes through — read off the callee's body (through any local that holds the parameter, a copy of what it points to, or a by-value parameter past an address its value holds), a machine event's transition, or a body-less declaration's `@writes` marks (an FFI or `@extern` binding; `@writes(none)` writes none of its pointers). A `const` that is itself a pointer names the pointer, not the pointee |
| `E_MACHINE_STATE` | `src/tc_members.blz` (`TC_check_machine_literal`), `src/tc_held.blz` (`TC_check_literal_machine`, and beside `E_ZERO_RESULT`) | A machine that no literal put in a state: `Door {}`, a field left out of a literal, `S.alloc`, `p?.door` with no `??`, and `p?.door.state`, whose default is the link's (`(p?.door ?? Door { … }).state`), a template's `mut x: T = 0` |
| `E_ZERO_RESULT` | `src/tc_held.blz` (`TC_check_literal_zero`, `TC_check_alloc_zero`, `TC_check_link_zero`, `TC_check_param_zero`; the walk is `Held_first_at`) | A zero that is or holds a `Result`: a field left out of a literal, `S.alloc`, `p?.r` with no `??`, a template's `mut x: T = 0` |
| `E_READONLY_FIELD` | `src/tc_bounds.blz` (`TC_check_readonly_field`, `TC_check_container_literal`, `TC_check_std_field_receiver`; the property is `TC_std_struct`) | Setting a field of a struct std/ declares, outside std/ — an assignment (through a pointer or a holder too), `&field`, a struct literal (a spread and `alloc` included), a receiver call that takes a field by address — naming the std function to use; a write to a string's field anywhere, std/ included, or to a string's byte `s[i]` anywhere; a write to a Result's field, or an address of one that could be written through, anywhere (`src/tc_result_fields.blz`); a write to a machine's `state`, or an address of it, anywhere (`src/tc_machine.blz`) |
| `E_STRING_LITERAL` | `src/tc_bounds.blz` (`TC_report_string_literal`) | A `string { … }` struct literal, in any file, std/ included: a string over bytes is `String.placed(p, n)` or `s.view(start, n)`, the empty string `""` |
| `E_CHAR_AT` | `src/foreign_prior.blz` | The JavaScript/Java `s.charAt(i)` — write `s[i]` or `s.at(i)` |
| `E_OVF_NOOP` | `src/tc_overflow.blz` (`TC_ovf_check`) | `checked(...)`/`wrapping(...)` governs nothing: no integer operator, chain's `sum()` or value-changing conversion written inside it (a constant, a bare call, a widening) |
| `E_OVF_FLOAT` | `src/tc_overflow.blz` (`TC_ovf_check`) | `checked(...)`/`wrapping(...)` around a float expression — the forms govern integer operations only |
| `E_OVF_ARITY` | `src/tc_overflow.blz` (`TC_ovf_check`) | `checked(...)`/`wrapping(...)` with other than exactly one argument |
| `E_SYNTAX` | `src/parser.blz` (`Parser_expect` / `Parser_expected` / `Parser_expectName`) | A token the construct being parsed cannot continue with — names the construct and its canonical form, read from `src/construct.blz` |
| `E_MISSING_END` | `src/parser.blz` (`Parser_expect`) | A block's closing `end` is missing — names the block and its form |
| `E_KEYWORD_CALL` | `src/parser.blz` (`Parser_keywordCall`), `src/construct.blz` (`Construct_headed_by`) | A keyword that begins a construct written in a call's shape — `alloc(arena, T { … })`, `alloc()`, `require(c, "msg")`, `arena.alloc<T>()` — reported as that construct, with its forms |
| `E_BLOCK_HEADER` | `src/parser.blz` (`Parser_endStatement`) | A statement line followed by an indented body and an `end` at its own column — written as a block header, which Blitz does not read it as; the header takes its body and `end` with it |
| `E_ARENA_BLOCK` | `src/foreign_prior.blz` (Statement rows) | A block-scoped arena from another language — `region r`, `using r = …`, `arena r` — answered with `mut r = Arena.new(N)` + `defer r.destroy()`, or `with arena(N) as r` |
| `E_PATTERN_CALL` | `src/parser.blz` (`Parser_report_pattern_call`), `src/tc_pattern_names.blz` | A pattern, an arm's or a field's, holds something that runs — a call, an f-string, `?`, `v[i]`: bind the field and ask in the arm's guard. Or a field of a struct pattern is given a union's variant, which is an arm of its own |
| `E_RANGE_PATTERN` | `src/foreign_prior.blz` (the `PriorSite.ArmArrow` rows) | A match pattern followed by a range operator Blitz's patterns do not have (`...`, an exclusive `..`, `to`): the one range pattern is `..=`, inclusive at both ends |
| `E_FSTRING_SPEC` | `src/typechecker.blz` (`TC_check_fstring_spec`) | An f-string field's numeric spec on a value it cannot format: `:x`/`:b`/`:o`/`:0N` take an integer (any width, `char`, an enum), `:.Nf` any number — a float under an integer spec, a string, a bool, a pointer or an aggregate is rejected; a pad spec (`:>N`) renders any value its text |
| `E_OPTIONAL_CALL` | `src/typechecker.blz` (`TC_report_optional_call`; the parser marks the call, `src/parser_expr.blz`) | A method called through `?.` — `?.` reads a field. The fix follows the receiver's type: a `Result` call (`f()?.m()`) gets `(f()?).m()`, a value a plain `.`, a pointer `if u != null` |
| `E_DOT_TARGS` | `src/parser_expr.blz` (`Parser_dotTargs`) | A dot-form call given type arguments — `HashSet.new<string>(a, 16)`, `v.push<i64>(3)` — which the dot form does not carry: names the annotated binding (or, on a value, the call without them) and the prefix form `Type_m<T>(…)` |
| `E_NEW` | `src/foreign_prior.blz` (the `new` rows), `src/parser.blz` (`Parser_endStatement`, `Parser_value_head`) | `new(arena) T { … }` / `new T { … }`: a struct is allocated by its type, `alloc T { … }` or `T.alloc(arena)` |
| `E_MULTI_SOURCE` | `src/parser_decl.blz` | A multi-source transition (`A \| B -> C`) with parameters or contracts |
| `E_DOC_CLAUSE` | `src/parser.blz` (`Parser_parseDocAttr`) | A `@doc` clause other than `purpose:` / `why:`, a second `purpose:`, or none |
| `E_PUB_ORDER` | `src/parser.blz` (`Parser_parseTopLevelCommand`) | `pub` written before an annotation instead of before the declaration keyword |
| `E_NUMBER_LITERAL` | `src/lexer.blz` (`Lexer_numError`) | A malformed number literal (a stray `_`, a digit outside its radix, a trailing character, …) |
| `E_UNTERMINATED_STRING` | `src/lexer.blz` (`Lexer_literalUnclosed`) | A string literal, or an f-string's text, not closed on the line it starts (or at the end of the file) |
| `E_STRING_ESCAPE` | `src/lexer.blz` (`Lexer_escapeLength` / `Lexer_escapeError`) | An escape in a string or f-string literal outside the set `\n \t \r \0 \\ \" \xHH \u{H…}` — a one-digit `\x`, C's `\a` or octal `\012`, `A` without braces, a surrogate or out-of-range `\u{…}` |
| `E_CHAR_LITERAL` | `src/lexer.blz` (`Lexer_charLiteral`) | A quote-delimited literal — `'a'`, `'\n'`, `'hello'`, `''`, a lone `'`. Blitz has no character or single-quoted literal; the message names the byte's number and its `"a"[0]` spelling, or the double-quoted string |
| `E_DUP_GENERATED` | `src/tc_generated.blz` (`TC_check_generated_names`), `src/codegen.blz` (`CodeGen_check_instance_names`) | A top-level declaration whose name is one the compiler generates for the program — a derived helper, Destroy's tracked allocator, a resource's `_newTracked`, a machine event, a generic's instantiation. (An `@extern`'s `symbol:` is `E_FFI_REDECL`) |
| `E_STANDIN_SIG` | `src/tc_generated.blz` (`TC_check_generated_decl`) | A hand-written per-type helper (`_equal`/`_hash`/`_toString`/`_clone`/`_alloc`, an owed `_destroy`/`_close`) whose signature is not the generated one |
| `E_STANDIN_MISSING` | `src/tc_generated.blz` (`TC_check_owed_standin`) | `@derive(Destroy)` without its `_destroy`, or a resource without its `_close`; one that is there without `pub`, in a module of its own, is told as private |
| `E_OLD_CTX` | `src/typechecker.blz` (`TC_check_old_place`) | `old(...)` outside an `ensure`: in a body, a `require`, an `invariant`, a closure's body or another `old(...)` |
| `E001` | `src/tc_effects.blz` (`TypeChecker_check_effect_subset`) | A function calls a callee whose effect it does not declare |
| `E002` | `src/typechecker.blz`, `src/tc_effects.blz` | A declaration's effective row — a function's, `main`'s or a `test` block's: declared, or what it reaches when it has no `performs` — holds an effect its module's `allow` does not grant |
| `E003` | `src/tc_hints.blz` (`TCHint_capability`) | A value known at compile time, passed to a parameter marked `@path` / `@host`, that the file's `path(...)` / `host(...)` grants do not admit — naming each grant tried and why it refuses the value (`TC_grant_refusal`) |
| `E_GRANT_EFFECT` | `src/parser.blz` (`Parser_strayGrant`, `Parser_reportSignatureGrants`) | A grant (`path(...)`, `host(...)`, `exec(...)`) written where it does not belong — after a comma of an `allow` line with no effect before it, or anywhere on a signature's line (a `fn`'s, a closure literal's, a `test` header's: after the return type, after `allocs`, in or after the `performs` row): it names the effect the grant narrows and the `allow` line(s) that state it, one pattern to a grant, and a signature's grants are reported once |
| `E_GRANT_UNMARKED` | `src/tc_hints.blz` (`TCHint_grant_unmarked`, `TCHint_grant_conflict`) | A `pub` function's own unmarked parameter passed on, as it came in, to a parameter marked `@path` / `@host` / `@exec` — a `pub` function writes its marks, and the message names the one to write (a private function's is inferred); or a parameter that carries one grant kind passed on to a parameter of another |
| `E_RELEASE_UNMARKED` | `src/tc_hints.blz` (`TCHint_release_unmarked`) | A `pub` function's own handle parameter passed on, as it came in, to a `@release` parameter without `@release` of its own — its callers would keep an obligation (L016) they could only discharge by releasing the handle twice; the message names the mark to write |
| `E_GRANT_PARAM` | `src/parser.blz` (`Parser_parseGrantAttr`) | A `@path` / `@host` mark naming something other than a `string` parameter of its function |
| `E_WRITES_PARAM` | `src/parser.blz` (`Parser_parseGrantAttr`, `Parser_writes_none`), `src/tc_ffi.blz` (`TC_check_writes`) | A `@writes` mark naming no parameter, or one that is neither `@path`-marked nor a parameter that is, or holds, a pointer, of a declaration with no body (a function with a body has its pointer writes read off it); `@writes()`, which is spelled `@writes(none)`; and `@writes(none)` beside a pointer parameter's name, on a function with a parameter named `none`, on one that is no `@extern` and takes no pointer, or on one with a body |
| `E_KEEPS_PARAM` | `src/parser.blz` (`Parser_parseGrantAttr`, `Parser_fact_marks`, `Parser_forever_marks`), `src/tc_ffi.blz` (`TC_check_c_facts`) | A `@keeps` mark that cannot be true: `@keeps()` (spelled `@keeps(none)`), `none` beside a parameter's name, a name written twice, a name that is no parameter of the function, a function with a parameter named `none`, a function with a body (its body answers), a marked parameter that carries no pointer, or `@keeps(none)` on a declaration with nothing its C could hold. Of `@keeps_forever` also: `none`, a parameter that `@keeps` names too, and an `@until` beside it |
| `E_FREES_PARAM` | `src/parser.blz` (`Parser_parseGrantAttr`, `Parser_fact_marks`), `src/tc_ffi.blz` (`TC_check_c_facts`) | A `@frees` mark that cannot be true: `@frees()` (spelled `@frees(none)`), `none` beside a parameter's name, a name written twice, a name that is no parameter of the function, a function with a parameter named `none`, a function with a body, or a marked parameter whose type leads to no arena |
| `E_UNTIL_PARAM` | `src/parser.blz` (`Parser_parseGrantAttr`, `Parser_until_mark`), `src/tc_ffi.blz` (`TC_check_c_facts`) | An `@until` mark that cannot be true: `@until()`, more than one name or more than one mark (one end per declaration), a name that is no parameter of the function, a declaration whose `@keeps` names no parameter (the mark says when those holds end), a function with a body, or a marked parameter whose type leads to no arena |
| `E_FROM_PARAM` | `src/parser.blz` (`Parser_parseGrantAttr`, `Parser_from_mark`), `src/tc_ffi.blz` (`TC_check_from`), `src/foreign_prior.blz` | A `@from` mark that has nothing to say: `@from()`, a name other than `none` (a parameter that carries a pointer needs no mark, a number that is an address is declared `ptr`, any other word is no form of it), more than one, on a function that is no `@extern`, with a parameter named `none`, on a binding that gives no pointer, or on one whose parameter can explain the pointer; or another language's word for it after an `@extern` (`@static`, `@owned`, `@borrowed`, `@returns`, `@lifetime`) |
| `E_RELEASE_PARAM` | `src/parser.blz` (`Parser_parseGrantAttr`), `src/lifetime_checker.blz` (`LC_release_set`) | A `@release` mark naming no parameter of its function, or one whose type is not a by-value struct or union the program declares |
| `E_EXTERN_ATTR` | `src/parser.blz` (`Parser_parseExternAttr`), `src/tc_ffi.blz` (`TC_check_extern`, `TC_check_writes`) | An `@extern` with no `header:`, an unknown or repeated clause, a `symbol:` that is not one C name, a `link:` that is not a library's name, a `header:` that is not one file's name (`Parser_extern_clause_fault`), a quoted header not found next to the file, on a generic function, or on an `allocs` function; or an `@extern` that takes a pointer, itself or inside a value, and states neither `@writes(<param>)` on such a parameter nor `@writes(none)` (a `@writes` on a `@path` parameter is about the file, so it does not count); or one that takes an operand its C could keep and states no `@keeps`, or an operand that leads to an arena and states no `@frees` (`TC_check_c_facts`); or one whose result carries a pointer, none of whose parameters does, and which states no `@from(none)` (`TC_check_from`) |
| `E_EXTERN_BODY` | `src/parser.blz` (`Parser_parseExternAttr`) | An `@extern` declaration with statements: its body is the C function's |
| `E_EXTERN_UNSAFE` | `src/tc_ffi.blz` (`TC_check_extern`) | An `@extern` declaration whose effect row does not say `unsafe` |
| `E_EXTERN_TYPE` | `src/tc_ffi.blz` (`TC_check_extern_type`) | A generic instance or a closure in an `@extern` signature: no C header can name it |
| `E_FFI_REDECL` (an `@extern`) | `src/tc_ffi.blz` (`TC_check_extern_symbol`), `src/codegen.blz` (`CodeGen_check_extern_symbols`) | The `symbol:` of an `@extern` is a C name that the emitted program defines itself: one of lib/'s, public or not (`Extern_defines`, read off its headers), or one that the unit defines at file scope, read off the emitted C by the scan that says what is reached in it (`Reach_defines`): a declaration's of the program, or what the compiler makes of one (`U__Tag`), and of its functions only those that keep their names, the `pub` ones of a file with no `main`. The second is known once the C is written, so each way that writes C tells it, and `verify` and `cert`, which write none, do not. The runtime's functions are `static` and stand before the header, so the call would reach them in silence. A name of the platform's that lib/ supplies where it has none (`// blitz:libc`) is not one, nor a function that std/ binds from the C library (`exit`), a template's name, a name that only has the shape of a made one (`Pt__pack`), or another binding of the same C function |
| `E_EXTERN_STD_PRIVATE` | `src/tc_ffi.blz` (`TC_check_extern_header`), `src/codegen.blz` (`CodeGen_extern_guard_open`) | A C header an `@extern` binds, or a `"…"` header it includes, or the binding's own `symbol:`, names what the runtime keeps to itself: an FFI function `std/` declares without `pub` (read off every file of std/), a name a `lib/` header defines at file scope and does not mark `blitz:public` (read off those headers, `Extern_names`; the C of a function std/ declares `pub` is public), or any name that starts with `__blitz_`, `__BLZ_` or `__clo_`. Reported at the header's file and line, once per name and file. The header's source is read before C expands it — a comment, a literal and a public macro name nothing — and the emitted C guards std/'s private names against what that misses (a `##`-pasted name, an `#include` through a macro, a `<…>` header), with the same code from the C compiler; a command whose C function returns a `Result_void`, which the wrapper would drop, is refused there too (`CodeGen_emit_extern_wrapper`) |
| `E_EXTERN_SIGNATURE` | `src/extern_ask.blz` (`ExternAsk_judge`) | A number of an `@extern` signature that C would convert to or from the header's prototype and could change: `abs` declared to take an `f64`, `size_t` declared `i64`, a C enum with a member that the declared integer has no room for, an `i32` for a parameter that is an enum with no sign, anything but a `bool` for a `_Bool`. Said by the C compiler at the declaration's line, for each binding that the program calls. The questions are comments of the program's C (`src/codegen_extern_numbers.blz`), and a text of their own to a second compile (`blz_extern_ask` in `tools/cflags.sh`) under one warning each: `-Wconversion`, `-Wsign-conversion`, `-Woverflow`, `-Wint-in-bool-context`, `-Wenum-conversion`, `-Wswitch`. Each name that the text uses is taken back from the header's macros first. The function is asked, also where the header has a macro of its name; a macro with no function behind it, and a function without a prototype, aren't |
| `E_EXTERN_UNJUDGED` | `src/extern_ask.blz` (`ExternAsk_judge`) | The C compiler did not answer one of those questions, so the program isn't built. Each question is asked in the same words of two functions of its own, one that changes the number, which the C compiler has to report, and one that keeps it, which it must not; and the whole of it has to compile. So it was not answered where the compiler was stopped, the disk is full, the header or a macro of it ends the compile, or `BLITZ_CC` adds a `-w`. The message has how it ended and the first of what it said. One question can't be asked of a gcc for 32 bits before 14, which has no integer of 128 bits: whether an enum of 8 bytes has a sign. There a `u64` or a signed integer for such a parameter has no answer, and a `u32` has |
| `E_EXTERN_MACRO` | `src/codegen_extern_names.blz` (`Extern_names_kept`) | The C function of an `@extern` is a macro of its header that uses a name which is another's at the call: a constant or a function of the program's, a type of Blitz's, a macro of the runtime's; or one that counts its expansions (`__COUNTER__`). Said by the C compiler, which expands the macro on both sides of the names' return and compares; `symbol:` with a name of its own binds it |
| `N001` | `src/pkg.blz` (`Pkg_resolve_import`), `src/prelude.blz` (`Prelude_line_for`), `src/pkg_qualify.blz` | A file of a project whose `blitz.toml` cannot be read or parsed, or a package import where `blitz.lock` cannot be |
| `E_CLOSURE_STORE` | `src/typechecker.blz:897`                               | A closure `fn(...) ... end` stored in a variable (only call-argument position is valid) |
| `L001-C` | `src/tc_closure.blz` (`TC_judge_closure_borrow`), `src/tc_address.blz` | A closure lets out the address it was lent: stored past the call, handed to a function that keeps it, or returned (it would dangle after the call) |
| `C001` | `src/contract_verifier.blz:575,686`                                | Precondition (`require`) violated — or proved statically       |
| `C002` | `src/contract_verifier.blz:582,589,606,636,695,704`                | Postcondition (`ensure`) or invariant violated                 |
| `E_CONTRACT_VACUOUS` | `src/contract_verifier.blz` (`ContractVerifier_vacuous`)     | A clause the prover discharges with every fact about the body withheld, or one its sibling clauses rule out: it checks nothing, and the certificate records it `vacuous` (R70 R7.3) |
| `E_CONTRACT_KEYWORD` | `src/foreign_prior.blz` (the `PriorSite.Statement` rows), `src/parser.blz` (`Parser_parseLineStatement`) | A contract clause written with another language's keyword (`requires`, `ensures`, `pre`, `post`, `precondition`, `postcondition`, `expects`), or a `require` / `ensure` written after the body's first statement — named as the clause it was meant to be |
| `R001` | `lib/preamble.h:508`                                               | Task did not terminate within arena grace period (runtime JSON) |
| `R002` | `lib/preamble.h` (`blitz_channel_{send,recv}_begin`)               | Channel op after its arena was reset (an `Error` from send/recv) |
| `N002` | `src/pkg.blz` (`Pkg_resolve`)                                      | Dependency conflict: two compatibility units of one package in the resolved graph |
| `N003` | `src/pkg.blz` (`Pkg_resolve_import`)                               | Package declared in `blitz.toml` but absent from `blitz.lock` — run `blitz install` |
| `N004` | `src/pkg.blz` (`Pkg_resolve_import`)                               | Package locked but missing from `.blitz/pkg/` — stale cache; run `blitz install` |
| `N005` | `src/pkg.blz` (`Pkg_resolve_import`)                               | Package imported but not declared in the importing package's `[deps]` (phantom dependency) |
| `N006` | `src/pkg.blz` (`Pkg_resolve_import`)                               | Package import sub-path escapes the package via `..` (path-traversal guard) |

**Every diagnostic starts with its code.** `tools/lint_diag_codes.sh` (in `blz
check`) follows the message of every reporting call in `src/` — through locals,
parameters and union payloads — and fails on one that does not open with a
code; a report of a broken compiler invariant says `internal:` instead. Named
files (`tools/lint_diag_codes.sh src/parser.blz`) narrow which sites it
reports, never what it reads: a parameter's call sites and a variant's
constructions are followed through all of `src/`, so a file's verdicts are the
whole-tree run's.

**A hint is passed as its bare sentence.** The one function that reports it writes
`  hint: ` before it in prose, and `--json` carries the sentence alone in
`fix.explanation`. `tools/lint_codegen_hints.sh` holds codegen's callers to that.

**Codes referenced in comments but not emitted as literal strings:**

- `E004` — literal `host` not permitted (documented; no code emission found)
- `E005` — sync-effect note ([src/typechecker.blz:824](../../src/typechecker.blz))
- `G001`, `G002` — generic arity / unknown generic ([src/tc_hints.blz](../../src/tc_hints.blz))

Treat these as conceptual categories — do not grep output for the literal string.

---

## CLI flags (verified)

From [src/main.blz](../../src/main.blz):

| Flag                       | Lines      | Notes                                                             |
|----------------------------|-----------|-------------------------------------------------------------------|
| `--trace=machines`         | 41        | Emit one event per machine event fired — transition or refusal    |
| `--trace=contracts`        | 43        | Emit contract check events                                        |
| `--trace=arenas`           | 45        | Emit arena alloc/reset events                                     |
| `--trace=concurrency`      | 47        | Emit spawn / send / recv / join / cancel events, and R002 refusals |
| `--trace=all`              | 49        | All of the above                                                  |
| `--task-grace-ms=<N>`      | 58–60     | Arena task-join grace period (default `5000`)                     |
| `--task-stack-kb=<N>`      | 61–63     | Task stack size (default `256`)                                   |

For the subcommand surface (`run`, `verify`, `testgen`, `check`, `rebuild`,
`recover`, `lint-docs`), see [CLI.md](CLI.md).

---

## Structured concurrency — implementation notes

From the source files referenced above (full timeline in [ROADMAP.md](ROADMAP.md)):

- Inline function-literal spawn: `spawn(a) fn(...) ... end` — codegen emits a
  unique trampoline + args struct per literal and auto-captures outer
  parameters the literal reads — in its body or its `require`/`ensure` clauses.
- Multi-argument spawn: N `int64_t`-packable args (channels, ints, bools,
  pointers). String- or struct-by-value args still need to go through a channel.
- Generic `Channel<T>` monomorphization — per-T emission of `Channel_new<T>` /
  `Channel_send<T>` / `Channel_recv<T>`. The older raw `Channel_i64_*` wrappers
  have been removed.
- Body-flow-sensitive L002: a local made by `Channel_new<T>(arena, …)` —
  annotated or not — or a local whose type holds a channel built from one in
  its initializer, inherits the arena's lifetime and is re-checked at every
  spawn site.
- L003 capture analysis: spawn function-literal bodies are walked; any reference
  to a local binding of the enclosing scope is flagged — a `mut`/`const`
  `VariableDecl` or a `for` binding. Two guards keep it off valid code: a name
  that is also a PARAMETER is never reported (parameters ARE threaded in, so a
  local shadowing one is ambiguous), and a name the literal declares itself was
  never a capture. Only PARAMETERS reach the task, so the fix is always the
  same: pass the value as an argument to a named worker, or read the parameter.
- Numeric CLI flags: `--task-grace-ms=N`, `--task-stack-kb=N`. Codegen emits
  `#define BLITZ_DEFAULT_GRACE_MS` and an `__attribute__((constructor))` that
  calls `blitz_set_task_stack_kb` before `main()`. A task still running when the
  grace period ends stops the program (R001); there is no policy that goes on,
  since going on past the reset hands the task's memory to the next allocation.
- Runtime cancellation, pinned by tests the suite runs:
  [test/api_test_channel_reset.sh](../../test/api_test_channel_reset.sh) — a reset
  wakes every task blocked on the arena's channels, at every point a send or recv
  blocks (a task of another arena included), and a later op returns R002 —
  after the arena allocated a new channel where the old one was, and after the
  reset freed the chunk it was in; a handle no `Channel.new` returned stops;
  [test/api_test_trace_concurrency.sh](../../test/api_test_trace_concurrency.sh) —
  R001 stopping the program at the reset of an overdue task;
  [test/api_test_task_cancel_exit.sh](../../test/api_test_task_cancel_exit.sh) — a
  task that stops at a check point is joined, its defers run.
