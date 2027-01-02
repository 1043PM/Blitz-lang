<!-- EVIDENCE(readme-doc-architecture): this page is the compiler's internals -->
# Blitz — Compiler Architecture & Agent Rules

> **CRITICAL:** Read this before changing the compiler.<!-- NONE -->

---

## ⚠️ Priority Rule — Native Compiler Only

> **The compiler written in Blitz (`src/*.blz`) is the only implementation:** a compiler is built from C that a Blitz compiler emitted.<!-- CLAIM(arch-only-native) -->

---

## Compilation Pipeline

```
Source (.blz)
    ↓
[Native Compiler: build/blitzc]
    ↓
[Lexer → Parser → TypeChecker → Verifier → LifetimeChecker → ContractVerifier → CodeGen]
    ↓
build/output.c
    ↓
[GCC: gcc $BLZ_CSEM $BLZ_CSIZE $BLZ_CID -I lib build/output.c -o build/blitzc -O2 $BLZ_CLTO -lm $BLZ_CWARN]
  (flags: tools/cflags.sh and blitz.sh — run by `blz rebuild`, never by hand)
    ↓
build/blitzc         (self-hosted binary)
```

The diagram is the compiler building itself.<!-- CLAIM(arch-self-hosted) --> `Main_compile` (`src/main.blz`) runs these stages in this order, with the spec lock after the contracts, and an error from a stage before CodeGen stops the compile before the C is written.<!-- CLAIM(arch-stages) --> `./blitz.sh recover` is for a broken `build/blitzc`: it tries a relink of `build/output.c`, then the saved checkpoint binary, then the `build/output.c` held by the `blitz-checkpoint` tag.<!-- CLAIM(arch-recover) -->

---

## Key Files Map

The stages and their files are in [`src/README.md`](../../src/README.md), and the File Map by role in [`.claude/rules/compiler-src.md`](../../.claude/rules/compiler-src.md).<!-- NONE --> In brief:<!-- NONE -->

| File | Role |
|------|------|
| `src/main.blz` | Entry point: dispatches the subcommands (`run`, `api`, `verify`, `testgen`, `doc`, `graph`, `cert`, `mutate`, `spec`, `version`, `fleet`) and five that the launcher and `mutate` call for themselves (`pkg`, `gcc-report`, `extern-question`, `extern-answers`, `mutant`).<!-- CLAIM(arch-entry) --> |
| `src/verifier.blz` | State machine verification (V001–V004).<!-- CLAIM(arch-verifier) --> |
| `src/lifetime_checker.blz`, `src/lc_model.blz` | Arena lifetimes: `lifetime_checker.blz` holds local rules, such as the one for a `spawn` capture (L003), and `lc_model.blz` is the lifetime model, which judges a read after a free (L015).<!-- CLAIM(arch-lifetime) --> |
| `src/contract_verifier.blz` | Function contracts: each clause is proven (C001), checked at run time (C002) or, for a `require`, enforced at each call.<!-- CLAIM(arch-contracts) --> |
| `src/ffi_registry.blz` | `CodeGen_is_ffi_builtin`: the names of the functions whose body is C in the runtime, so codegen emits none for their empty declarations.<!-- CLAIM(arch-ffi-registry) --> |
| `src/extern_header.blz` | What a C header bound by `@extern` may not name, such as std/'s private FFI functions.<!-- CLAIM(arch-extern-header) --> |
| `lib/preamble.h` | The C runtime that an emitted program includes.<!-- CLAIM(arch-preamble) --> |
| `std/*.blz` | Standard library ([STDLIB.md](STDLIB.md)).<!-- CLAIM(arch-std) --> |

---

## Self-Hosting Rules

1. **A new compiler feature must self-compile**: run `./blitz.sh rebuild` after you edit `src/*.blz`.<!-- INTENT --> It has the newly linked compiler compile the source.<!-- CLAIM(arch-rebuild) --> A `performs` effect that the old binary does not know stops its self-compile (`E_UNKNOWN_EFFECT`), and the same dance gets past it.<!-- CLAIM(arch-dance-effect) -->
2. **A new std/ FFI function goes in three places** (Golden Rule #5): its C in `lib/preamble.h` as a `__BLZ_FN` function, an empty-body declaration in `std/*.blz`, and its name in `CodeGen_is_ffi_builtin` (`src/ffi_registry.blz`), so that codegen emits no body for it.<!-- CLAIM(arch-ffi-places) --> A std/ function that returns a value and that the old binary does not list, in a std/ file that the compiler imports, stops its self-compile (`E_MISSING_RETURN`); `rebuild` then runs the [Bootstrap Dance](skills/08_bootstrap_dance.md) itself while `std/` has uncommitted changes.<!-- CLAIM(arch-dance) -->

   A program binding a C library uses `@extern` instead ([05_c_library_wrapping.md](skills/05_c_library_wrapping.md)).<!-- CLAIM(arch-extern) -->
3. **Make a container field that you add to `TypeChecker` in `TypeChecker_new`.**<!-- INTENT --> A field that the literal in `TypeChecker_new` omits is zero (a null pointer) or its declared default: a container is made there, or where it is first used.<!-- CLAIM(arch-new-fields) -->

---

## Architecture Invariants

1. **Take heap memory in `src/` and `std/` from an `Arena`; only the C runtime (`lib/preamble.h`) may call `malloc`.**<!-- INTENT --> A program has no garbage collector: an arena's memory is taken back when the arena is reset or destroyed.<!-- CLAIM(arch-no-gc) -->
2. **Hand an arena to a helper as a parameter or through the `allocs` effect, never through a global.**<!-- INTENT --> A top-level `mut` is `E_GLOBAL_MUT`.<!-- CLAIM(arch-no-global) -->
3. **A failure of the environment is a value: make it a `Result`, never a stop.**<!-- INTENT --> `File.read` of a missing path returns an `Error` in its `Result`, and the program goes on.<!-- CLAIM(arch-errors) -->
4. **State machines are verified**: an unreachable state (V001), a non-terminal state with no way out (V002) and a state that reaches no terminal one (V003) are refused.<!-- CLAIM(arch-machines) -->
5. **A string built at run time takes an arena**: `String_concat` and `String_slice` take the `*Arena` the result is built in.<!-- CLAIM(arch-strings) -->

---

## Adding a New Language Feature

The stages a new feature touches are in [compiler-src.md](../../.claude/rules/compiler-src.md), and the loop to test it in [compiler.md](../../.claude/rules/compiler.md).<!-- NONE -->

---

## Common Patterns in `.blz` Code

### Diagnostics

Under `--json` the parser and the typechecker collect their errors in an `ErrorList` (`src/error_collector.blz`), and `src/api.blz` writes them as one document.<!-- CLAIM(arch-errorlist) -->

### Arena-passed string construction
```blitz
fn build_id(arena: *Arena, prefix: string, idx: i64) -> string
    // Ints don't concat directly onto a string — build with StringBuilder.
    mut sb: StringBuilder = StringBuilder.new(arena, 32)
    sb.append(prefix)
    sb.append(String.fromInt(arena, idx))
    return sb.build()
end
```
