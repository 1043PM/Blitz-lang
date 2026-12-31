# Skill: Testing & Bootstrap Pipeline in Blitz

**Goal:** Ensure the compiler self-compiles deterministically and reliably tests output.
**Applies to:** anytime ANY file in `src/*.blz` or `lib/` or `std/` modifies backend code, compilation rules or features.

## 1. Native Build (The Golden Loop)
Blitz is fully self-hosted. The native compiler compiles itself with the TypeChecker enabled (Phase 24.5).
**There is no Python compiler.** The `src/*.py` bootstrap was retired 2026-06-02 — the native `blitzc` is the only compiler, and the compiler's own source may use any Blitz feature.

To rebuild the `blitzc` executable from your newly edited `.blz` compiler source code, run
**`blz rebuild`** — never its steps by hand. It self-compiles (`tools/blzc.sh build/blitzc run src/main.blz
build/output.c` — `tools/blzc.sh` is the one way any tool compiles a file of the compiler's
source, skill 08), links with the flags in [`tools/cflags.sh`](../../../tools/cflags.sh) plus `-lm` and
the `-Werror=…` set `BLZ_CWARN` in `blitz.sh` (`-O2`; never `-w`, which would hide exactly the C the
compiler must not emit), runs the suite, and only then moves the checkpoint. A hand-linked binary
skips the warning gate and the checkpoint's own verification.
```bash
blz rebuild
```

## 2. Universal Testing
`blz rebuild` runs the whole suite on the binary it just built. `blz test` with no file runs the
same suite on the binary already in `build/` — after a change to `src/`, `std/` or `lib/` that is the
OLD compiler, so it is a re-run, not a test of the change.
```bash
blz test                          # the suite, on the current build/blitzc
blz test test/test_xxx.blz        # one file, reporter visible
```

**Testing Output Breakdown:**
- The runner discovers `test/test_*.blz` (the integration suite, which reaches only the `pub`
  surface it imports), every `*_test.blz` beside a module in `src/` and `std/` (its internal tests,
  found by holding a column-0 `test "` block) and `test/api_test_*.sh` (shell tests handed the
  compiler's path). Anything else under `test/` runs only while one of those names it.
- A check that the compiler REJECTS a program is a `test "name" rejects "<text>"` block (see 2.1); there is no file-name convention (`_bad`, `error`) that marks a test as one.
- The files run in parallel (`xargs -P`) and the suite runs to the end: each failure leaves a marker
  and is listed in the summary, and the run exits nonzero if any file failed.

## 2.1 Two Test Styles (Round 16)

There are now two kinds of `test/*.blz` file, both discovered by `blitz.sh test`:

1. **Compiler-feature test** (the long-standing convention) — a normal program with `fn main()` that exits `0` on success, nonzero on failure. Use this to exercise a *compiler* feature (codegen shape, a new diagnostic, etc.).
2. **Unit `test` block file** (Round 16) — contains one or more native `test "name" ... end` blocks and **no** `fn main()` (the compiler emits the harness `main`). The harness exit code (nonzero on any failed assert) drives the suite's pass/fail check, so an all-green test-block file integrates with `blitz.sh test` with no extra wiring.

```blitz
fn compute() -> i64
    return 42
end

test "feature behaves"
    assertEq(compute(), 42)?      // ? propagates the first failure; no panics
end
```

- Single-file run with the reporter visible: `blz test test/test_xxx.blz`.
- Asserts: intrinsics `assert` / `assertEq` / `assertNe` (type-dispatched, value-aware diff) + helpers `assertOk<T>` / `assertErr<T>` / `assertTrue` / `assertFalse` from `std/test.blz`. Table-driven via `cases [ ... ]` with the implicit `case` binding. Full reference: [`SYNTAX.md`](../SYNTAX.md) §25.
- A program the compiler must REJECT is written as a `rejects` block: `test "name" rejects "<text>"`, whose body is the whole compilation unit (any top-level declaration, a `fn main` too), passing iff that unit is rejected with a diagnostic containing `<text>`. Group the blocks of a feature in `test/test_<feature>_rejects.blz`; **do not write a new `test_x_bad.blz` file** — `blz check` fails any `test/test_*.blz` that holds no `test` block (`tools/lint_test_framework.sh`). Two per-line markers in the body tighten a block: `// EXPECT-AT: <text>` requires a diagnostic ON that line containing `<text>`, and a `// EXPECT-ONLY` line requires that no diagnostic is reported on a line no EXPECT-AT marks — the marker for a body whose point is that one mistake gets one diagnostic, with no follow-on. A program whose rejection is about the whole process (no `fn main`: `E_NO_MAIN`) is a fixture in `test/main_programs/` checked by `test/api_test_main_programs.sh`.

## 3. General Workflow Summary
1. Modify the compiler (`src/`), the stdlib (`std/`) or the runtime (`lib/`).
2. Add a test representing the feature in `test/test_xxx.blz` (or a `rejects` block for a diagnostic).
3. `blz rebuild` — self-compile, link, the suite, the checkpoint.
4. Read output. Iterate.
5. `blz check` before every commit.

## 4. Disaster Recovery (Bootstrap Failure)
If your edits introduce a fatal bug into `src/*.blz` (the compiler files themselves), `blitzc` might crash or stall, effectively breaking your self-hosting capabilities. To recover:
1. Run `./blitz.sh recover` — it escalates: relink from `build/output.c` → restore the checkpoint binary → rebuild from the git-tagged `build/output.c`. See [`06_checkpoint_recovery.md`](06_checkpoint_recovery.md).
2. If all automated levels fail, revert your `.blz` modifications to the last functional commit via `git`, then `./blitz.sh rebuild`.

## 5. A new FFI leaf the compiler itself calls lands in two checkpoints
The merge gate (`.github/scripts/blitz_gate.sh`) bootstraps from the published seed, `blitz-checkpoint`, on a clean tree — so `rebuild`'s automatic dance (it runs only on uncommitted `std/` changes) cannot help it. A seed that does not list a name in `CodeGen_is_ffi_builtin` rejects an empty-bodied declaration of it (`E_MISSING_RETURN`) or emits a body that collides with `lib/preamble.h`. So a leaf that `std/` declares in the compiler's own import closure lands as:
1. **the registry entry** (`src/ffi_registry.blz`), and anything that does not call the leaf — the C body, the driver side; then the checkpoint moves (every push to master);
2. **the `std/` declaration and its callers**, against the seed that now lists the name.
PR #242 is the precedent (the three file leaves of #228); `OS_buildId` (#234) followed it. Taking a leaf out needs one landing: the gate links the seed with the `lib/` it was emitted for, not with the new one. A leaf only user programs call, or a codegen-internal helper no Blitz source names (Golden Rule #5's exception), needs one landing.

The two steps can also be one pull request: step 1 is a commit of its history, and its head names that commit with a `Bootstrap-via:` trailer, which the gate builds from the seed and uses as the seed of the head ([09_github.md](09_github.md#a-pull-request-the-seed-cannot-build--bootstrap-via)). The same holds for any change whose own source only the changed compiler accepts.
