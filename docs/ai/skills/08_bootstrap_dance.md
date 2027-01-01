# Skill 08: Bootstrap Dance (changing `performs` or FFI builtins in `std/*.blz`)

> **When to read this file:** you're (a) modifying `performs` effect annotations on FFI declarations in `std/io.blz`, `std/os.blz`, `std/math.blz`, etc., or (b) **adding a new FFI builtin** (declaration in `std/*.blz` + C body in `lib/preamble.h` + entry in `src/ffi_registry.blz`'s `CodeGen_is_ffi_builtin` skip list). **You will NOT need this for normal `src/*.blz` edits** — those use `./blitz.sh rebuild` directly.

## The problem (two flavors, same dance)

**Flavor C — RENAMING an existing FFI builtin.** The hardest case: the C impl in
`lib/preamble.h`, the `std/*.blz` decl, and the `is_ffi_builtin` entry must all move
together, and neither half works alone. Committed-`std` + new-`preamble` collides
(the old Blitz body redefines the new C impl); new-`std` + old-binary fails too
(the binary does not yet know to skip the body). The dance handles it because it
sets `std/` **and** `lib/` aside before relinking — if you do it by hand, move both.

**Flavor A — new `performs` effect.** When you add or change `performs` clauses in `std/*.blz`, the **old** `blitzc` binary will reject the self-compile — its TypeChecker doesn't know about the new effects.

**Flavor B — new FFI builtin.** When you add a new FFI declaration (e.g. `fn Dir_open(...) performs fs end`) plus its C body in `preamble.h`, the **old** `blitzc` doesn't have the new name in its `CodeGen_is_ffi_builtin` skip list, and treats the empty-body declaration as a normal Blitz function. Where it returns a value, in a `std/` file that the compiler imports, the self-compile stops (`E_MISSING_RETURN`). The stub it writes for one that returns nothing is `__blitz_own_<name>`, which does not collide with the body in `preamble.h`. That stub does nothing, so where `src/` calls such a function, the call does nothing in the first binary built, until a second rebuild.

Both flavors need the same chicken-and-egg break:

1. The new stdlib has names/effects the old compiler doesn't understand → self-compile fails
2. To get a new compiler, you need to self-compile the new sources
3. To self-compile the new sources, the old compiler must accept them

## The fix — now AUTOMATIC (2026-06-13)

**You usually do nothing. Just run `./blitz.sh rebuild`.** The dance is built into the
rebuild path: when the self-compile (either flavor) fails **and** `std/` has uncommitted changes, `rebuild` transparently
runs the dance once and retries. You'll see:

```
[1/3] Self-compiling: …
  ⚙ Bootstrap dance: stdlib/runtime changed & current binary can't self-compile it.
    Rebuilding against committed stdlib, then retrying…
    ✓ binary now understands the new stdlib.
[1/3] Self-compiling: …            ← retry with the freshly-built binary
…
All tests passed successfully!
```

Safety guarantees of the automated path:
- It never uses `git stash`. `refs/stash` belongs to the repository, so every worktree shares
  it, and a `pop` takes whichever entry is on top: two worktrees dancing at once swapped their
  uncommitted `std/` and `lib/` changes that way (#491). Instead
  [`tools/stdlib_aside.sh`](../../../tools/stdlib_aside.sh) writes two diffs of `std/` + `lib/`
  (HEAD→working tree, HEAD→index) under this checkout's own `build/`, checks those paths out at
  HEAD, and after the relink applies the diffs back: exactly the bytes it set aside, staged and
  unstaged alike, whatever another worktree does meanwhile. An interrupt (Ctrl-C) restores before
  it exits; a restore that fails names the directory holding the diffs and the two `git apply`
  commands that put them back. Untracked files are left where they are.
  `blz check` runs its self-test: two worktrees, each holding a stash entry, dance in the
  interleaving that used to swap them, and each must get back its own bytes.
- It runs **at most once** per rebuild (`BLITZ_DANCED` guard). If the retry still fails, your
  std change is a genuine error (or a deeper stale-binary problem) — it stops and points you at
  `./blitz.sh recover`, it does NOT loop.

## Manual fallback (what the automation does under the hood)

If you ever need to drive it by hand (e.g. debugging the dance itself):

```bash
# 1. Set the stdlib + runtime changes aside (so the OLD blitzc can self-compile).
#    Not `git stash`: the stash is shared by every worktree of the repository.
tools/stdlib_aside.sh save . build/.stdlib_aside

# 2. Compile the compiler with the OLD stdlib (still uses the new src/ that knows the new effects)
tools/blzc.sh ./build/blitzc run src/main.blz build/output.c

# 3. Link the new binary — the link the dance itself runs (tools/cflags.sh supplies BLZ_CSEM/BLZ_CSIZE)
(. tools/cflags.sh && gcc $BLZ_CSEM $BLZ_CSIZE -I lib build/output.c -o build/blitzc -O2 -lm -w)

# 4. Restore the stdlib + runtime changes, exactly as they were
tools/stdlib_aside.sh restore . build/.stdlib_aside

# 5. Now the NEW blitzc binary understands the new effects — rebuild normally
./blitz.sh rebuild
```

## Compiling the compiler's source by hand — `tools/blzc.sh`

The compiler's own source writes `unkept(...)` on four frees, its author's word that nothing a callee
kept of the arena is used afterwards. No program may (`E_UNKEPT`); the compiler's source may while the
lifetime model refuses those four written plain (`DEBT(unkept-handles-self-compile)`). A file of the compiler's source is a `.blz`
directly in `<R>/src/`, beside `<R>/src/lc_unkept.blz`, where `<R>/std` is the `std/` the compile
reads its prelude from — `$BLITZ_HOME/std`, or that of the tree the compiler lies in: so compile it
with `BLITZ_HOME` set to the tree, as `tools/blzc.sh` does where the variable is unset. `tools/blzc.sh
<blitzc> <args...>` is the one place that asks for the reading: it sets `BLITZ_UNKEPT_HANDLES=1`
for that one command when one of the arguments is such a file. The compiler decides the same
question itself and refuses the variable for any other program (`E_UNKEPT_READING`), so setting
it by hand gets no program past an error; where the reading is on, the compile prints a
`note: unkept-reading:` line on stderr. `blitz.sh` (`rebuild`, `recover`, `run`, `test`, `cert`, …), every tool and every CI script
that compiles a file of `src/` goes through it, with whatever compiler it brings — a compiler that
predates the reading ignores the variable and compiles the source under its own rules. A
compile of `src/` that bypasses it is `E_UNKEPT` on those four frees; the fix
is to put `tools/blzc.sh` in front of the binary, never to export the variable.

## Why it works

Step 2 produces an `output.c` that knows about the new effect semantics in `src/typechecker.blz` (or wherever you taught the compiler about them). Step 3 links that into a binary. Step 4 brings the new stdlib back. Step 5 self-compiles with the new binary, which CAN parse the new effect annotations.

## When this is NOT needed

- Adding a new **pure Blitz function** to `std/*.blz` (real body, no `lib/preamble.h` C impl) that uses only existing effects → just `./blitz.sh rebuild`.
- Adding a new function to `src/*.blz` that produces new emitted code → `./blitz.sh rebuild`.
- Editing tests or docs → `./blitz.sh check` covers it.

The bootstrap dance is **only** needed when the OLD binary mis-handles the NEW `std/*.blz` content — either because it can't parse a new `performs` effect (flavor A), or because it doesn't recognize a new FFI name that returns a value (flavor B).

## If this fails

If step 5 still fails after the dance, the binary is likely stale relative to a different change. Run `./blitz.sh recover` — it tries 3 escalating levels (relink, checkpoint binary, git-tagged output.c). See [`06_checkpoint_recovery.md`](06_checkpoint_recovery.md).
