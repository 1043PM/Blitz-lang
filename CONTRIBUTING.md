# Contributing to Blitz

Blitz is pre-1.0 and self-hosted: the compiler builds itself, so a change to it
is tested by the compiler it produces.<!-- CLAIM(contrib-self-hosted) --> Read the workflow section before the
first change.<!-- INTENT -->

## While Blitz is in alpha

**We take no outside contributions yet.**<!-- INTENT --> Everyone can read the
[issues](https://github.com/1043PM/Blitz-lang/issues), and only collaborators open
issues and pull requests.<!-- INTENT -->

- **A bug:** write to [support@blitz-lang.org](mailto:support@blitz-lang.org) with the
  smallest program that shows it, the command, its whole output and what
  `blz --version` prints.<!-- INTENT -->
- **A vulnerability:** report it in private, as [SECURITY.md](SECURITY.md) says.<!-- INTENT -->

The rest of this page is how the collaborators work.<!-- INTENT -->

## Ground rules

1. **No GC, no raw `malloc`.**<!-- INTENT --> All heap allocation goes through `Arena*`.<!-- INTENT -->
2. **The native compiler is the only compiler.**<!-- CLAIM(contrib-one-compiler) --> `src/*.blz` compiles itself,
   and there is no second implementation to fall back on: recovery goes through
   the compiler's own emitted C (`blz recover`).<!-- CLAIM(contrib-native) -->
3. **Errors are values.**<!-- INTENT --> A failure that a call reports, such as a file that cannot be read, is a
   `Result<T>`; an arena that the system refuses memory stops
   the program.<!-- CLAIM(contrib-errors) --> A
   failure the program causes (an inexact integer operation, an index out of
   range, a false `require`) stops the program at that line, naming it.<!-- CLAIM(contrib-stops) -->
4. **One obvious way to do each thing — the one that costs a model least to
   get right.**<!-- INTENT --> The author is a model: a construct, a stdlib name or a
   diagnostic is judged by the attempts until a program compiles and is
   correct, the tokens written and the context loaded — measured, not argued.<!-- INTENT -->
   If a generator trips on syntax because of a Rust or Python prior, the fix is
   the documentation and the error message — not a second accepted spelling.<!-- INTENT --> A
   new syntax that duplicates an existing one will be declined.<!-- INTENT -->
5. **Fix the rule, not the instance.**<!-- INTENT --> A change that is only correct for the
   input in front of you is a shortcut.<!-- INTENT --> Before writing it, state in one sentence
   the rule your change implements, then check that the *next* input of that
   shape is still handled.<!-- INTENT --> If the sentence has to name a specific case to stay
   true, it is ad-hoc — and needs a `// DEBT(<slug>)` marker plus a
   [ROADMAP.md](docs/ai/ROADMAP.md) entry saying what closing it takes.<!-- INTENT -->

The long form of these, with the reasoning behind each, is in
[CLAUDE.md](CLAUDE.md).<!-- NONE -->

## Setup

```bash
git clone https://github.com/1043PM/Blitz-lang.git
cd Blitz-lang
bin/blz recover   # gcc builds the compiler from the checkpoint seed, then it rebuilds itself
bin/blz link
```

You need git, GCC and bash; the test suite also needs Clang, `python3`, `jq` and `perl`,
and so does `blz recover` in a fresh clone, which runs it.<!-- CLAIM(contrib-needs) --> The compiler's
own C on the `blitz-checkpoint` tag is the seed ([INSTALL.md](docs/ai/INSTALL.md)).<!-- CLAIM(contrib-seed) --> Clang, when it
is installed, compiles the `-O0` builds of `blz run` and `blz test` ([CLI.md](docs/ai/CLI.md), `--release`; `BLITZ_CC=gcc` keeps gcc).<!-- CLAIM(contrib-clang) -->

## Workflow

```bash
blz rebuild      # self-compile + gcc link + test suite + checkpoint
blz check        # the full gate: rebuild, lints, doc snippets, corpus (before committing)
```

`blz check` is the gate.<!-- INTENT --> It rebuilds the compiler with itself, runs the full
test suite and the Rosetta corpus, lints the docs for stale references, and
**compiles every ` ```blitz ` snippet** in `CLAUDE.md`, `README.md` and
`docs/ai/` through the real pipeline including GCC; its phases are listed under
`check` in [CLI.md](docs/ai/CLI.md).<!-- CLAIM(contrib-check) --> A snippet that does not compile fails the
build.<!-- CLAIM(contrib-snippet-fails) --> There is
deliberately no ignore marker: a doc example that has never compiled is worse
than a missing one, because the next reader copies it.<!-- CLAIM(contrib-no-marker) -->

If the compiler binary gets into a bad state, `blz recover` escalates through
relink → checkpoint binary → git-tagged `output.c`.<!-- CLAIM(contrib-recover) -->

## Where changes go

A language feature touches each pipeline stage it needs. Each stage spans
several files; [`src/README.md`](src/README.md) walks the whole pipeline.<!-- NONE -->

| Stage | Entry point |
|---|---|
| Keywords | [`src/lexer.blz`](src/lexer.blz) <!-- NONE --> |
| Grammar + AST | [`src/parser.blz`](src/parser.blz), [`src/parser_expr.blz`](src/parser_expr.blz) <!-- NONE --> |
| Semantics | [`src/typechecker.blz`](src/typechecker.blz) and its `src/tc_*.blz` fragments <!-- NONE --> |
| Static guarantees | [`src/verifier.blz`](src/verifier.blz), [`src/lifetime_checker.blz`](src/lifetime_checker.blz), [`src/contract_verifier.blz`](src/contract_verifier.blz) <!-- NONE --> |
| C emission | [`src/codegen.blz`](src/codegen.blz) and its `src/codegen_*.blz` fragments <!-- NONE --> |

A new FFI builtin with a Blitz-callable name needs three: the C implementation
in [`lib/preamble.h`](lib/preamble.h), an empty-body declaration in `std/*.blz`
so the typechecker knows the signature, and an entry in `CodeGen_is_ffi_builtin`
(in [`src/ffi_registry.blz`](src/ffi_registry.blz)) so codegen skips emitting a
colliding body.<!-- CLAIM(contrib-ffi) --> The C implementation begins with `__BLZ_FN` (`static inline`); `blz lint-preamble`
fails on a runtime function that a program compiles though it never calls it, and on an empty-body `std/` declaration that
nothing implements.<!-- CLAIM(contrib-preamble) -->

## Tests

Every change needs a test in [`test/`](test/) using native `test "..."` blocks.<!-- INTENT -->
A program the compiler must reject is a `test "…" rejects "<text>"` block.<!-- CLAIM(contrib-rejects) -->

Beyond per-feature coverage, test the **interaction gap**: two features that
are each correct alone and broken together.<!-- INTENT --> Cross your feature with its
composable neighbours in [`test/test_interactions.blz`](test/test_interactions.blz) and record the pairs
in [`docs/ai/INTERACTIONS.md`](docs/ai/INTERACTIONS.md).<!-- INTENT -->

## Documentation

A shipped feature is documented in the same commit.<!-- INTENT --> If it introduces or changes
a canonical idiom, the idiom goes in [`docs/ai/IDIOMS.md`](docs/ai/IDIOMS.md)
**and** in [`test/test_canonical_idioms.blz`](test/test_canonical_idioms.blz), so
the documented form is compile-tested twice.<!-- INTENT --> `CLAUDE.md`'s one-line digest of
each idiom is generated from IDIOMS.md (`tools/idioms_digest.sh`), and a new
idiom needs an entry in [`rosetta/`](rosetta/README.md).<!-- CLAIM(contrib-digest) -->

## Commits

The `commit-msg` hook (installed by `blz check`) requires any commit touching
`src/ std/ lib/ tools/ bin/ blitz.sh blitz.ps1` to explain itself and to carry a
verdict:<!-- CLAIM(contrib-hook) -->

```
Fix-shape: rule                  # the next input of this shape is handled
Fix-shape: patch DEBT(<slug>)    # deliberately narrow — and recorded in ROADMAP
```

Both are legitimate.<!-- INTENT --> `patch` costs a `DEBT()` marker at the site and a ROADMAP
entry naming what closing it takes; the hook rejects a slug ROADMAP does not
answer.<!-- CLAIM(contrib-patch) --> The marker, the entry, and the fix go in one commit.<!-- INTENT --> The hook asks
no verdict of a merge, a revert, a fixup or a squash; a revert is still held to its
`Escape:` lines.<!-- CLAIM(contrib-exempt) -->

Describe the change in project terms.<!-- INTENT --> Don't reference the conversation or
process that produced it.<!-- INTENT -->

## Pull requests

1. Branch off `master`.<!-- INTENT -->
2. `blz check` passes.<!-- INTENT -->
3. Fill in [the pull request template](.github/pull_request_template.md): what
   rule the change implements and where it would be wrong.<!-- INTENT -->

Until it is labelled, a pull request runs one check: the shape of its
description (`pr-shape.yml`).<!-- CLAIM(contrib-pr-shape) --> Your local `blz check` is the evidence, and its
last lines go in the pull request.<!-- INTENT --> The gate is the merge train, which runs the
same `blz check` on the combined tree once the pull request is labelled
`merge-ready`, starting from a compiler gcc builds out of the checkpointed
`build/output.c` on the `blitz-checkpoint` tag.<!-- CLAIM(contrib-train) --> If that seed cannot bootstrap,
the tag needs republishing by a maintainer; that is not a defect of the pull
request.<!-- INTENT --> Nobody merges or pushes to `master` by hand.<!-- INTENT -->

## Licensing of contributions

By opening a pull request you agree your contribution is licensed under
`Apache-2.0 WITH LLVM-exception` and the Blitz Exception for Generated Code that
[LICENSE](LICENSE) adds, the same terms as the rest of the repo.<!-- CLAIM(contrib-license) --> Apache §5
puts it under the License by default; the sentence above adds the two exceptions.<!-- CLAIM(contrib-s5) -->

**There is no CLA and no DCO sign-off.**<!-- CLAIM(contrib-no-cla) --> The licence text already answers the
inbound question, which is why `Apache-2.0` is used rather than a shorter licence
that leaves it open.<!-- OPINION -->
