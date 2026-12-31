---
paths:
  - "**/src/**"
  - "**/std/**"
  - "**/lib/**"
---

# Changing the compiler, the stdlib or the runtime

Claude Code loads this file by itself the first time a session reads or edits a file under
`src/`, `std/` or `lib/`, in this checkout or a worktree inside it. Any other agent reads it when
CLAUDE.md, or the hook of the first edit, sends it here.

## Before the edit

- **Blast radius first:** `./blitz.sh graph query <file> callers <name>` (who breaks, ~120 tokens) and
  `contracts <name>` (is the guarantee you are touching proven or runtime-checked).
- **A whole `fn`/`struct`/`union`/`machine`**, a large one or several: prefer `./blitz.sh graph patch`
  over `Edit`. Its verify-before-write gate (full pipeline + gcc probe) catches a bad edit in ~124
  bytes instead of a failed rebuild. `Edit` is for a change inside a declaration
  ([AGENT_WORKFLOW §4.4](../../docs/ai/AGENT_WORKFLOW.md)).
- **Read the skill of what you touch**, before the first edit:

| You are about to | Read |
|---|---|
| add or change a construct, a pass, a lookup, a type question | [01_ast_architecture.md](../../docs/ai/skills/01_ast_architecture.md) |
| write a test, or a leaf the compiler itself calls | [02_testing_bootstrap.md](../../docs/ai/skills/02_testing_bootstrap.md) |
| touch a `Result`, `?`, a contract, an overflow or index stop | [03_errors_as_values.md](../../docs/ai/skills/03_errors_as_values.md) |
| change what `std/` performs, or add an FFI builtin | [08_bootstrap_dance.md](../../docs/ai/skills/08_bootstrap_dance.md) |
| fix a checker that accepts what it should refuse, for the third time | [11_class_hunt.md](../../docs/ai/skills/11_class_hunt.md) |

## The loop

1. Edit, and add the test (`test/test_*.blz`, a `test` block; a program the compiler must refuse is a
   `test "…" rejects "<text>"` block).
2. `./blitz.sh rebuild` — self-compile, link, suite, checkpoint. `blz test` alone runs the OLD binary.
   **While iterating, this and `./blitz.sh lint-docs` + `./blitz.sh lint-stdlib --text` (a minute, no
   compiler) are the quick check**: 27 of the merge train's 29 recorded red gates were red in one of
   the three (`reds` in [`tools/check_order.tsv`](../../tools/check_order.tsv)). They are not
   the gate. A change to a checker also runs that checker's own gate, by its tool.
3. `./blitz.sh check` before the commit. It runs those first and stops at the first red.
   A refactor that should not change the output also runs
   [`tools/emit_compare.sh`](../../tools/emit_compare.sh): a green check does not prove that.
4. A new or changed feature: `/document-feature`.

## A new FFI function is 3 places

Golden Rule #5 in full. When the function has a Blitz-callable name:

1. `lib/preamble.h` — the C implementation, **`__BLZ_FN`**, which is `static inline` in a program of
   one C unit: every emitted program includes the whole runtime, and gcc compiles any other definition
   into it whether it is called or not. A variable is `__BLZ_STATE`, its initializer `__BLZ_INIT(…)`;
   the words are explained in the header, "Whose the runtime is", and `blz lint-preamble` fails on a
   declaration without one.
2. `std/*.blz` — an empty-body `fn … end` declaration, so the typechecker knows the signature. **It is
   the binding:** a declaration of the same name outside std/ is `E_FFI_REDECL`, and std/'s own repeats
   of one must agree (`E_FFI_SIGNATURE`) — [SYNTAX.md](../../docs/ai/SYNTAX.md) "An FFI declaration
   states its C function's signature".
3. `CodeGen_is_ffi_builtin` in `src/ffi_registry.blz`, so codegen skips the body — otherwise the empty
   Blitz body redefines the preamble's and gcc errors.

**A helper only codegen emits is 1 place.** A C helper no Blitz source names (`String_from`,
`__blitz_diff_*`, `__blitz_fmt_*`) lives only in `lib/preamble.h`: the typechecker never sees it and
there is no Blitz body to skip. Prefer this for f-string and assert internals; it also avoids the
bootstrap dance, since the old binary never emits a conflicting body.

## When the build breaks

- **`performs` changed on a `std/*.blz` FFI declaration, or a new FFI builtin:** the old
  `blitzc` rejects the self-compile, because its typechecker does not know the new effects (or it
  emits a colliding stub body). Run `./blitz.sh rebuild`: it detects the dirty `std/` and does the
  set-aside → relink → restore dance once, never through the shared `git stash`
  ([08_bootstrap_dance.md](../../docs/ai/skills/08_bootstrap_dance.md)).
- **Stale binary** (valid code fails the self-compile with `E_TOPLEVEL_STATEMENT`, an `E_SYNTAX` error
  or similar): `./blitz.sh recover` — relink `build/output.c` → checkpoint binary → git-tagged
  `build/output.c` ([06_checkpoint_recovery.md](../../docs/ai/skills/06_checkpoint_recovery.md)).
