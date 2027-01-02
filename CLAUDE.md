# Blitz Compiler — Agent Context

Blitz is a self-hosted, statically typed language that compiles to C99.
Agents write it; no human has to read it.

> **Writing Blitz, not changing the compiler?** [`docs/ai/CARD.md`](docs/ai/CARD.md) is the whole
> everyday language as one compile-tested program and its prelude facts (~9 KB). Read it first;
> read the sections below when a diagnostic sends you here.

## Golden Rules

> 🧠 **Changing the compiler** (`src/`, `std/`, `lib/`)? Its procedures — the loop, the FFI recipe, the
> file map, what each gate rejects, which skill to read first — are in
> [`.claude/rules/compiler.md`](.claude/rules/compiler.md) and, for `src/`,
> [`compiler-src.md`](.claude/rules/compiler-src.md). Claude Code loads them the first time a session
> reads or edits a file there; **any other agent reads them before its first edit.**

1. **No GC. No raw malloc.** All heap allocation goes through `Arena*`.
2. **Native `.blz` is the compiler. It self-compiles. There is no Python fallback — the native compiler is the only compiler.** Recovery is native too: `./blitz.sh recover`.
3. **Errors are values.** Use `Result<T>`, not panics. **A failure the environment causes is a value; a failure the program causes is a defect** — an integer operation without its exact result, an element access outside its container, a string read after its arena was reset or destroyed (in a release build, a stale read through any other arena pointer kind is refused when compiled, L015 or L021; `blz run` and `blz test` check every arena pointer: `DEBT(g-strings-only)`) and a false `require`/`ensure` each stop the program at that line, naming it; `checked(e)`, `v.at(i)` and an `if` returning `Error` are the value forms ([03_errors_as_values.md](docs/ai/skills/03_errors_as_values.md)).
4. **Always test:** `blz rebuild` after every change to `src/`, `std/` or `lib/` (it self-compiles, then runs the suite — `blz test` alone runs the OLD binary), and `blz check` before every commit.
5. **New FFI function = 3 places:** `lib/preamble.h` (the C implementation, `__BLZ_FN`) + `std/*.blz` (an empty-body declaration, which is the binding) + `CodeGen_is_ffi_builtin` in `src/ffi_registry.blz`. A helper only codegen emits is 1 place, `lib/preamble.h`. The recipe: [compiler.md](.claude/rules/compiler.md).
6. **One obvious way to do each thing — the one that costs a model least to get right.** The author is a model: a construct, a stdlib name or a diagnostic, new or existing, is judged by the attempts until a program compiles and is correct, the tokens written and the context loaded, for a model that has read only [`CARD.md`](docs/ai/CARD.md). **One spelling, chosen for the model:** the canonical form is the one models write unprompted. Blitz is no other language's clone, but it departs from a prior the models share only where the departure buys a guarantee. When an AI then trips on a foreign-language prior (e.g. writes Rust `pattern =>` instead of Blitz `case pattern =>`), the fix is **the idiom (docs/ai/IDIOMS.md) + the error message** — which names the line, the rule broken and the form that fixes it, so a departure costs one retry — NOT making the parser accept both forms: two valid syntaxes double the surface AIs must learn, fragment the corpus, and trade a one-time learning cost for permanent parser complexity. **What the compiler can derive, the author does not write** — no ceremony restating what a signature or a position already says. **Friction never buys a second spelling, a scope cut (#7) or an unchecked exit:** safety first, one spelling second, friction third. **Measured, not argued:** first-try compile rate, repair rounds and tokens on the `benchmark/ai_audit` and `benchmark/ai_authoring` tasks — "it reads naturally" is not a measurement. Friction measured in an existing feature is a defect: an issue, with the failing transcript as its reproduction.
7. **Alpha ≠ ship-lean. Build language-semantics features COMPLETE, not on demand.** Blitz is in alpha: "0 real demand for feature X" is the absence of users, not the absence of need. Evaluators (Rust devs, OCaml devs, AI agents picking a language) judge Blitz by what they SEE: a visible language-semantics gap ("doesn't catch cross-arena pointer storage", "no `@derive(Show)`", "no exhaustive match") is a reason to bounce **before** trying. When tempted to ship a warning-only or scope-reduced v1 because "no real Blitz code triggers this bug today," that reasoning is **invalid** — ship the full designed feature. **Exception**: infrastructure/tooling whose *shape* is determined by community patterns (registry naming policy, IDE ergonomics, governance docs) may defer to community signal — R22 is the precedent. **The discriminator**: does the missing piece make a Blitz code sample look incomplete to a fresh reader? If yes, ship now.
8. **No ad-hoc fixes. Fix the RULE, not the instance.** A change that is correct only for the input in front of you is a shortcut, and shortcuts that passed every gate ARE this codebase's bug profile — every shape below shipped green and stayed wrong for months. **The test, before you write it:** state in one sentence the rule your change implements, then ask whether the NEXT input of that shape is still handled — the 65th call site, the 14th arena-first method, the second spelling of the same call. If the sentence has to name a specific case to stay true, it is ad-hoc. Five shapes are banned outright:

    - a fixed cap with a silent skip (`if n < CAP` … else drop the entry);
    - a hardcoded list of names or spellings where the property is derivable;
    - emitting something plausible when resolution failed — report a **diagnostic with a code**;
    - a declaration nothing implements;
    - making the CHECK pass instead of the code right: a skipped snippet, a wrong golden, an ignore marker.

    **Green is not the bar:** `blz check` proves the compiler still works, not that your rule generalizes. **A shortcut that is genuinely unavoidable has two exits, both loud:** `// DEBT(<slug>):` at the site **plus** its entry in [ROADMAP.md](docs/ai/ROADMAP.md), in the same commit; or stop and ask. Prose ("conservative", "for now") is not an exit. The `commit-msg` hook refuses a commit touching `src/ std/ lib/ tools/ bin/ blitz.sh` without its verdict, and cannot tell whether the verdict is true — that claim is yours:

    ```
    Fix-shape: rule                      # the next input of this shape is handled
    Fix-shape: patch DEBT(<slug>)        # deliberately narrow — and recorded
    ```

    Where each shape shipped here, and what the gates do not check: [fix-shape.md](.claude/rules/fix-shape.md), loaded on those same paths.
9. **Look before you write; share only what is one idea.** Before you write a function, look for what does it already: `std/` first, then the module. What names only the language's and the library's types belongs in `std/`; if it isn't there, that is a gap to file, not a helper to write again. What belongs to one module is called through its `pub` functions, never through another's private helper. Two pieces that look alike but change for different reasons stay two.

## Current State

The compiler's version is `Blitz_version()` in `src/pkg.blz`. What is still open — the debts, the decisions waiting on the owner, the follow-ups — is in [`docs/ai/ROADMAP.md`](docs/ai/ROADMAP.md) and the open issues; what shipped is in the commit messages, and the round-by-round record before the split in the research repository (below). The canonical idioms below describe the current language — where a section and ROADMAP disagree about what exists, the compiler is the arbiter.

Weekly trend (compile time, bugs, PR loop, drift) and the open bugs no PR claims yet: `python3 tools/weekly_dashboard.py --ai` (~2 KB; page: `build/dashboard/index.html`).

## Research and history

Research notes, vision documents, specs, experiments and the project's history (the full ROADMAP, the old session handoff) live in the private repository `1043PM/blitz-research`, not here. This tree cites a research note as `R<NN>` and a vision document as `V<NN>` (`R73 §3.3`); [AGENT_WORKFLOW §2.5](docs/ai/AGENT_WORKFLOW.md) says where each resolves and where a new note goes — `blz lint-docs` fails on one written here. Continuing across sessions? What is open is the issue list and [`docs/ai/ROADMAP.md`](docs/ai/ROADMAP.md); first-time agents need neither.

## GitHub — issues, pull requests, tags

Read [`docs/ai/skills/09_github.md`](docs/ai/skills/09_github.md) before opening an issue, a pull request or a tag. **A pull request lands by the label `merge-ready`** (the merge train), never by a merge or a push. The four rules that matter most:

- **An issue an open pull request names is taken:** before starting on issue N, run `.github/scripts/unattended.sh claimed N`; if it names one, continue that one.
- **Out-of-scope work is an issue, not prose.** A defect you find and are not fixing gets `gh issue create --label bug,area:<stage>` with a reproduction on current master — never a "filed as a task" line in `ROADMAP.md`, a research note or a commit body.
- **`debt` issues are generated** from the `// DEBT(<slug>):` markers on every push to master. Never open, edit or close one; add or delete the marker.
- **`v*` and `blitz-checkpoint-*` tags are immutable**, and CI moves `blitz-checkpoint` itself on every push to master. A release is CI's, once a change freezes the line — make one only when the owner asks.
- **Nightly benchmark and checkpoint-health failures arrive as issues.** Explain or fix them; never raise a threshold or skip a step to close one.

## Commands

> **`blz` is the CLI front-end** (`bin/blz`). Run `bin/blz link` once to symlink it onto
> your PATH (`~/.local/bin`), then `blz <command>` works from any directory — it resolves
> `BLITZ_HOME` by following its own symlink, so stdlib imports resolve without `cd`-ing into
> the repo. Windows (cmd.exe / PowerShell) uses the `bin/blz.cmd` shim; the engine stays a
> single bash implementation (`blitz.sh`) shared across Linux/macOS/Windows-under-bash.
> `./blitz.sh <command>` remains a valid equivalent — every command below
> accepts either spelling. The commands about the compiler itself (`rebuild`, `check`,
> `recover`, `test` with no file, the lints, `rosetta`) always operate on the checkout their
> `blitz.sh` belongs to, whatever the working directory — **in a worktree, run its own
> `./blitz.sh check`**; `blz check` there checks the checkout `blz` is linked from
> ([CLI.md](docs/ai/CLI.md#the-blz-front-end)).

```
blz run <file.blz>               # compile + run (native blitzc; gcc -O0); --release: gcc -O3
BLITZ_UNITS=1 blz run|test …     # while editing: compiles only changed files' C (looks wrong? =0, report)
blz run <file.blz> --trace=<mode> # machines|contracts|arenas|concurrency|all, one per flag (CLI.md)
blz test                          # full test suite (native .blz tests, GCC -O0)
blz verify <file.blz>            # state machine + lifetime + contract verification
blz testgen <file.blz> [out]     # generate tests from machines/contracts/unions
blz spec pin <file.blz> <item>... / spec status <file.blz>  # pin clauses/tests by hash (blitz.spec.lock)
blz cert <file.blz>... / cert diff <old.json> <new.json>  # the certificate; diff fails on any decrease
blz mutate <file.blz>             # one mutant per site: a survivor is evidence that demands nothing
blz doc <file.blz>                # behavioral document projected from the certificate
blz api                           # JSON compilation API, one request per stdin line
blz graph dump <file.blz> / graph surface <file.blz>...  # decl index JSON (ids, spans, h16) / pub signatures
blz graph patch <file.blz> --op "replace <id> expect=<h16> payload=<file>" [--op ...] [--dry-run]
                                  #   transactional: every op passes the FULL pipeline + gcc probe
                                  #   before ANY byte lands (ops replace|delete|insert|append; CLI.md §graph)
blz graph query <file.blz> <verb> <name>  # certified contracts + blast radius in ~100 tokens
                                  # verbs: contracts|callers|calls|effects|decl|body|grant
blz fleet <manifest.json>        # ARCHIVED: parallel LLM workers merged through graph patch --partial
blz rebuild                       # self-compile + gcc link + test suite + checkpoint
blz recover                       # escalating recovery (relink → checkpoint binary → git-tagged output.c)
blz check                         # the full pre-commit gate; its phases: docs/ai/CLI.md §check
blz lint-docs / lint-preamble / lint-stdlib  # doc audit / lib/ FFI impls / std/ surface + tooling gates
blz rosetta [entry ...] [--regen] # the rosetta/ corpus: run + diff each entry, its cert.json and rejects/
blz regen                         # after `git merge origin/master`: rewrite every generated file
blz install                       # resolve blitz.toml deps → verify sha256 → .blitz/pkg/ → blitz.lock
blz add <name>@<version> / remove <name>  # mutate blitz.toml [deps] + re-resolve
blz registry-add <dir> <tarball>  # add a package to a static registry dir + transparency log
blz keygen [name] / publish <dir> # Ed25519 author key + signed publish to a registry
blz link [dir] / unlink / home / help  # launcher-only: PATH symlink; print BLITZ_HOME; list everything
blz --version / version           # compiler version (Blitz_version() in src/pkg.blz)
```

## Canonical Idioms (digest)

The full text of every idiom — its canonical form, the foreign priors it rejects, and
what each diagnostic means — lives in [`docs/ai/IDIOMS.md`](docs/ai/IDIOMS.md).
**Before you change a feature, or write Blitz that uses one, read its section there**
(Grep the heading below in docs/ai/IDIOMS.md, then Read that range). Writing everyday
Blitz: [`docs/ai/CARD.md`](docs/ai/CARD.md) is the whole language as one program.

<!-- idioms-digest:begin (generated by tools/idioms_digest.sh --write; do not edit) -->
- **Match arm — `case <Union>.<Variant>(binding) =>`** — Blitz match arms require ALL of: (a) the `case` keyword, (b) the **fully-qualified** variant `<Union>.<Variant>`, (c) the `=>` arrow. Codes: `E_CASE_ARM`, `E_ARM_ARROW`, `E_ARM_UNKNOWN`, `E_MEMBER_SPELLING`, `E_UNKNOWN_MEMBER`, `E_PAYLOAD_BINDING`
- **Variant constructors — `<Union>.<Variant>(payload)`** — **A name that belongs to a type is written `Type.Member`** — an enum member, a union variant, a machine state, a static function, a constructor alike, in every position: value, constructor, pattern and comparison. Codes: `E_ARITY`, `E_VARIANT_PAYLOAD`, `E_UNKNOWN_MEMBER`, `E_DUP_MEMBER`, `E_DUP_GENERATED`, `E_MEMBER_SPELLING`, `E_UNION_LITERAL`, `E_UNION_PAYLOAD`
- **Generics & Unified Monomorphization** — Blitz features first-class, source-level **unified generics** for structs and functions. Codes: `E_MANGLED_NAME`, `T044`, `E_UNKNOWN_TYPE`, `E_TARG_COUNT`, `T043`
- **A generic over a bare `T` infers its type argument** — A `generic fn` whose parameters and return are the **bare type parameter** — the `abs`/`min`/`max`/`clamp` shape — takes its type argument from the call site. Codes: `E_TARG_CTX`, `E_DUP_FN`
- **A number takes the dot too — `x.sqrt()`, `n.abs()`** — A NUMERIC receiver is a receiver like any other. Codes: `E_UFCS_RECV`, `E_NOT_IMPORTED`
- **A field takes the dot too — there is no `->`** — One operator reads a field, through **one pointer level** (`*T`) and through a **value** (`T`) alike. Codes: `E_FIELD_DEREF`, `E_ARROW`
- **Closures-as-arguments** — A closure is `fn(params) -> RetType ... Codes: `E_CLOSURE_STORE`, `E_ARG_TYPE`, `E_ARITY`, `E_FN_VALUE`, `E_FN_TYPE_POS`, `L001-C`, `L015`, `E_TARG_CTX` (+10)
- **Match — extended patterns** — Five more arm shapes. Codes: `E_MATCH_EXHAUSTIVE`, `E_PATTERN_CALL`, `E_ARM_UNREACHABLE`, `E_UNREACHABLE`, `T044`, `T055`
- **`compose` block — cross-machine invariant + `when` guards** — `compose` combines two or more machines, asserts a relationship between their states, and declares the value that holds them: an event fired on a member of that value fires only where its `when` guard holds in the joint state. Codes: `V004`, `V003`, `V002`, `E_UNUSED_RESULT`, `E_READONLY_FIELD`, `E_ASSIGN_CONST`, `E_MACHINE_STATE`, `E_COMPOSE_MEMBER` (+5)
- **State machine — every state reaches terminal via multi-origin `A | B | C -> dst`** — The verifier (V003) requires every state to reach a terminal state. Codes: `V003`, `E_ARITY`, `E_ARG_TYPE`, `E_UNUSED_RESULT`, `E_ASSIGN_CONST`, `E_DUP_EVENT`, `E_UNKNOWN_MEMBER`, `E_MEMBER_SPELLING` (+9)
- **Function with contracts — a violation stops, naming the caller** — `require` states what the **caller** must guarantee; `ensure` states what the **function** guarantees back (`result` is the returned value, `old(x)` a value on entry). Codes: `E_VOID_VALUE`, `E_OLD_RESULT`, `E_SPEC_LOCK`, `L006`, `E_FFI_CONTRACT`, `E_CONTRACT_VACUOUS`, `V004`, `C001` (+2)
- **`Result<T>` consumption — `?` propagates, `??` defaults** — A function returning `Result<T>` is consumed in exactly **one** of three canonical forms. Codes: `E_MATCH_EXHAUSTIVE`, `E_ARM_UNREACHABLE`, `E_ERROR_KIND`, `E_UNUSED_RESULT`, `E_DISCARD_TYPE`, `E_COALESCE_VOID`
- **Integer overflow — exact or stop; `checked(e)` for a value, `wrapping(e)` for modular arithmetic** — **Every integer operation produces its exact result or stops the program at that line**, at the operation's own width, for every integer type, in every build: `+ - *`, unary `-`, `/` and `%` (a zero divisor, `MIN / -1`), `<<` (a count of at least the width, a shifted-out bit, a n Codes: `E_CONST_RANGE`, `E_UNUSED_RESULT`, `E_INT_CONVERT`, `T047`, `E_MIXED_SIGN`, `E_WIDENED_OP`, `E_OVF_NOOP`, `E_OVF_FLOAT` (+1)
- **Element access — `v[i]` is exact or stop; `v.at(i)` is the value, `raw(p[i])` the unchecked** — **`v[i]` on a `Vec<T>` and `s[i]` on a `string` yield the element or stop the program at that line**, in every build: an index outside `0 .. Codes: `E_READONLY_FIELD`, `E_VEC_SET`, `E_RAW_SUBSCRIPT`, `E_CHAR_AT`, `E_RAW_NOOP`, `E_INDEX_TYPE`, `E_RAW_ARITY`
- **Unit testing — native `test "..."` blocks; `blz test --timeout=<s>` bounds each** — Tests are native `test "name" ... Codes: `E_DUP_TEST`, `E_ASSERT_ARENA`, `E_REJECTS_HEADER`, `E_UNUSED_RESULT`, `E_STOPS_TEXT`, `E_STOPS_ORDER`, `E_ASSIGN_CONST`, `E_REJECTS_TEXT` (+3)
- **`if`/`elif`/`else` — one closing `end` for the whole chain** — Blitz has `elif`.
- **For loop — `for <name> in <start> .. <end>` (no `mut`, no `const`, no C-style)** — The iterator binding is **implicit-immutable per iteration** — `i` rebinds on every iteration, so neither `mut` nor `const` apply.
- **`mut x: T` without same-line initializer** — A `mut` declaration may omit the `= <expr>` initializer when the type is annotated. Codes: `L006`
- **Cleanup with `defer`** — Schedule an expression to run **automatically when the enclosing block exits** (Zig/Odin semantics, NOT Go's function-scoped). Codes: `E_EXPR_STMT`, `E_UNUSED_RESULT`, `E_TRY_CTX`, `E_DEFER_EXIT`, `L015`
- **`Pool<T>` — per-object reclamation with generational keys** — For workloads that cycle objects in/out faster than the arena's reset cadence: connection pools, cache entries, game entities, pub/sub subscribers. Codes: `L001-C`
- **`@derive(Destroy)` — auto-cleanup on arena reset/destroy** — A member of the closed deriver set (Equal, Hash, Show, Clone, Destroy). Codes: `L019`, `E_STANDIN_SIG`, `E_STANDIN_MISSING`, `E_DERIVE_FIELD`, `E_RESOURCE_FIELD`
- **Allocating stdlib function — `*Arena` is the first argument** — **Receiver-carries-arena rule.** Stateful stdlib containers store their owning arena and read it from the receiver on mutating ops — so `&sb` / `&vec` / `&map` / `&pool` is all you pass.
- **Arena lifecycle — `mut arena = ...` is ALWAYS paired with `defer arena.destroy()`; `main` has `ambient`** — Every `Arena.new(...)` returns a **linear handle**: the compiler enforces (via L004) that it is consumed exactly once on every path out of the function. Codes: `L004`, `L020`, `L015`, `L021`, `E_UNKEPT`
- **`allocs` effect + `ambient` + `with arena` — no arena-parameter drilling** — When a helper only needs an arena to allocate (not to own its lifecycle), declare the **`allocs`** effect instead of threading an explicit `*Arena` parameter. Codes: `L015`, `L021`, `L004`, `L009`, `L011`, `L013`, `E_MAIN_ENTRY`, `E_ARENA_ARG` (+1)
- **Pointers between two arenas — L015 where one is read after its arena** — An object of one arena may hold a pointer to an object of another. Codes: `L015`
- **A body the checker can't follow — L021** — The lifetime checker follows each function with a model of its memory. Codes: `L021`, `L020`
- **OOM-resilient local recovery** — Default: an arena has no cap and grows without limit.
- **Stdlib call spelling — `s.endsWith(x)` on a value, `String.fromInt(a, n)` for a static** — **The receiver takes the dot.** A string method's `string` parameter IS its receiver, so it belongs on the left of the dot and out of the argument list. Codes: `E_UNKNOWN_FN`, `E_UFCS_RECV`, `E_TYPE_NAME`, `E_TYPE_VALUE_NAME`, `E_PIPE_RECEIVER`, `E_ARITY`, `E_ARG_TYPE`, `E_DOT_TARGS` (+5)
- **Pipeline `|>` — the piped value fills the slot its TYPE fits** — The piped value fills the first parameter slot whose **declared** type accepts it, with the written arguments filling the others in order — slot 0 in `10 |> magic_add(5)`, slot 1 of 4 in `"x" |> String.slice(a, 0, 4)`. Codes: `E_PIPE_RECEIVER`, `E_PIPE_TYPE_SLOT`, `L015`
- **Imports — the prelude, and per-file scope** — A file sees its own declarations, the **prelude**, and the files it imports **itself** — nothing a sibling imports, nothing its imports import. Codes: `E_NOT_IMPORTED`, `E_UNUSED_IMPORT`, `E_PRELUDE_IMPORT`, `E_DUP_FN`, `E_IMPORT_TWO_FILES`, `N003`, `N004`, `N005` (+4)
- **Visibility — `pub`, and a module is a DIRECTORY** — Blitz is **private by default**. Codes: `E_PRIVATE`, `E_PRIV_LEAK`, `E_DUP_FN`
- **Package dependencies** — To depend on an external `.blz` library, declare it in `blitz.toml` and import it by package name.
- **Printing — one `print`, one `println`** — They differ by the trailing newline and nothing else. Codes: `E_PRINT_ARG`, `E_ARITY`
- **`eprint` / `eprintln` — the STDERR twins** — Same one-argument, type-dispatched shape as `print`/`println` — differ only in which stream they write. Codes: `E_PRINT_ARG`, `C001`, `C002`
- **TTY detection — `Stdin_isTTY()` / `Stdout_isTTY()` / `Stderr_isTTY()`** — Three zero-arg FFI functions that answer `Result<bool>` and perform `stdio`.
- **`s.count(needle) -> i64` — non-overlapping match count** — Counts how many times `needle` appears in `s`.
- **Open files — `File.openWrite(arena, path)`, one function per access kind** — An open is **named for what it does to the file**, and returns a `Result<File>`: Codes: `E_UNUSED_RESULT`, `L015`, `L016`, `L004`, `E_RELEASE_UNMARKED`, `E_OPAQUE_FIELD`, `E_UNKNOWN_FN`
- **`File_stat(arena, path) -> Result<FileStat>` — all-in-one stat** — One `stat(2)` syscall returning the full metadata atomically: `size`, `mtimeNs`, `mode` and more. Codes: `E_ARITY`, `T055`
- **Clocks — `Time.epochMillis()` for a timestamp, `Time.monotonicMillis()` for a duration** — **A time function's name says which clock it reads**: `epoch` is the wall clock, counted from 1970-01-01T00:00:00Z — a date; `monotonic` is a clock with an arbitrary origin (boot, on Linux) that never runs backwards — only a difference of two readings means anything. Codes: `E_UNKNOWN_FN`
- **Std structs — fields are read; a value is made and changed by std's functions** — **A struct `std/` declares is std's to build and to write: outside `std/` its fields are read, never set.** That is every one — `Vec<T>`, `HashMap<K, V>`, `StringBuilder`, `Channel<T>`, `PoolKey<T>`, `HttpRequest`, a struct std/ gains tomorrow — because the property is the declar Codes: `E_READONLY_FIELD`, `E_PRIVATE`, `E_OPAQUE_FIELD`, `E_STRING_LITERAL`
- **`Vec<T>` — field access + push** — Vec struct fields: `data: *T`, `length: i64`, `capacity: i64`, `arena: *Arena` — all **read-only outside std/** (`E_READONLY_FIELD`): `v[i]` checks against `length`. Codes: `E_READONLY_FIELD`
- **`Deque<T>` — a queue with O(1) at both ends** — A FIFO on a `Vec` is `removeAt(0)`, which shifts every element: 45 µs per operation at 100 000 live elements (`benchmark/std_stress/vec_queue_large`). Codes: `E_UNKNOWN_FN`, `E_INDEX_TYPE`
- **`HashMap<K, V>` — the generic map** — `HashMap<K, V>` is a true generic — ONE map type (Golden Rule #6). Codes: `E_MANGLED_NAME`
- **A string over bytes — `String.placed(p, n)` or `s.view(start, n)`, never a literal by fields** — A string's length word carries the generation of the arena memory its bytes are in, and every read of its bytes is checked against it (a read after the arena's reset or destroy stops — "Arena lifecycle"). Codes: `E_STRING_LITERAL`, `E_READONLY_FIELD`
- **String_split — `Vec<string>` indexing** — `String_split` returns a **`Vec<string>`** — the same generic every other container use goes through, so indexing is `sa[i]` (checked) and the length is `sa.length`, exactly as for any `Vec<T>`.
- **Bulk text — a per-item SCRATCH arena, and `String_clone` to keep a survivor** — Every allocating string op returns a fresh arena copy, and an arena frees nothing individually — so a loop that tokenizes N documents into ONE arena retains every intermediate of every document. Codes: `L015`, `L009`
- **Result construction — the type argument comes from the signature** — **An Error is a kind and a text.** The kind is the member of an `enum`, and it is what code asks for, so that no one compares texts; the text is for a reader. Codes: `E_ERROR_KIND`, `E_ERROR_SET`, `E_RESULT_ARITY`, `E_MEMBER_SPELLING`, `E_RESULT_CTX`, `E_OK_VOID_ARG`, `E_ARITY`, `E_ARG_TYPE` (+7)
- **Defaulting with `??` operator** — `?` propagates the error to the caller; `??` swallows it and substitutes a default. Codes: `E_COALESCE_TYPE`, `E_TRY_CTX`, `E_TRY_OPERAND`
- **Operators take scalars — `T044`** — Every operator lowers to the C operator of the same spelling, which C defines on scalars only, so its operands must be of a kind it is defined on: arithmetic (`+ - * /`) on numbers (and a pointer with an integer — `p + n`, `n + p`, `p - n`, each a pointer), `%`, bitwise operators Codes: `T044`, `E_MAP_KEY`, `E_PRINT_ARG`, `T047`, `E_TYPE_UNRESOLVED`, `E_EXPR_STMT`, `E_RETURN_VALUE`, `E_VOID_VALUE`
- **F-string — `f"…{expr}…"` requires an ambient `*Arena` in scope** — F-strings allocate via `StringBuilder` and need an arena. Codes: `E_FSTRING_ARENA`, `L015`, `E_NOT_IMPORTED`, `E_FSTRING_AGGREGATE`, `E_SHOW_REQUIRED`, `E_FSTRING_SPEC`
- **Null pointer (FFI boundary only) — `?.` chain** — `?.` is for pointer-null only (FFI domain). Codes: `E_ZERO_RESULT`, `T050`, `E_FIELD_DEREF`, `E_OPTIONAL_CALL`
- **`@derive` macros** — Auto-generate boilerplate functions per struct via a closed deriver set: `Equal`, `Hash`, `Show`, `Clone` (below) and `Destroy` (see "`@derive(Destroy)`"). Codes: `E_SHOW_REQUIRED`, `E_NOT_IMPORTED`, `E_STANDIN_SIG`, `E_DUP_GENERATED`, `E_UNKNOWN_FN`, `E_STANDIN_MISSING`, `E_RESERVED_NAME`, `T046`
- **Protocols — `implement P for T` supplies exactly P's methods** — `implement P for T` must supply exactly the methods `protocol P` declares, with P's signature, `Self` read as T. Codes: `E_UNKNOWN_PROTOCOL`, `E_IMPL_MISSING`, `E_IMPL_SIGNATURE`, `E_IMPL_EXTRA`, `E_PROTOCOL_SELF`, `E_DUP_MEMBER`
- **`@doc` — intent annotation (purpose/why + checked `@`-refs)** — Attach the WHY the compiler can't infer to a `fn`/`struct`/`machine`. Codes: `E_DOC_DANGLING_REF`
- **Struct construction shorthand + destructure + spread** — 
- **Struct field defaults — `port: i64 = 8080` in the definition (A5)** — Declare a default on a field; any struct **literal** that OMITS the field fills the declared default instead of zero. Codes: `E_ZERO_RESULT`, `L006`, `E_MACHINE_STATE`
- **Top-level `const` — module-scoped named constants** — The same `const` keyword works at module scope. Codes: `E_CONST_CYCLE`, `E_CONST_RANGE`, `E_GLOBAL_MUT`, `E_CONST_NOT_COMPTIME`, `E_DUP_VAR`, `E_DUP_FN`
- **Struct heap allocation — `alloc Foo {...}` (ambient) + `Foo.alloc(arena)` (explicit)** — Every struct gets an auto-generated `Foo.alloc(arena) -> *Foo`: a zero-initialized bump allocator. Codes: `L013`, `E_STANDIN_SIG`
- **`Channel<T>` transit-safety rule — L007** — `Channel<T>` requires T to be **transit-safe**. Codes: `L007`
- **`spawn` + `Channel<T>` — never capture `mut` outer bindings** — **Import:** `import "std/concurrency.blz"` for `Channel<T>` (NOT `std/channel.blz` — that file doesn't exist). Codes: `L003`, `E_READONLY_FIELD`, `E001`, `R001`, `R002`, `E_UNUSED_RESULT`, `E_TARG_CTX`, `E_SPAWN_TYPE` (+2)
- **Capability grants — `allow` limits what a file may touch; `@path` / `@host` / `@exec` mark the parameter** — A file narrows what its code may do with an `allow` line: the effects it may perform, and, through a **grant**, which paths and hosts it may touch and which programs it may start. Codes: `E003`, `E_GRANT_UNMARKED`, `E_GRANT_PARAM`, `E_GRANT_EFFECT`, `E002`, `E_UNKNOWN_EFFECT`, `E_WRITES_PARAM`, `E_GRANT_REQUIRED` (+2)
- **Calling a C library — `@extern`** — A C function is bound by a declaration with no body. Codes: `E_EXTERN_SIGNATURE`, `E_EXTERN_UNJUDGED`, `E_EXTERN_MACRO`, `E_EXTERN_TYPE`, `E_EXTERN_ATTR`, `E_ASSIGN_CONST`, `E_WRITES_PARAM`, `L015` (+14)
<!-- idioms-digest:end -->

## Token-Saving Rules

> **Use deterministic scripts instead of AI reasoning for mechanical tasks:**
> - After editing `src/*.blz`, run `./blitz.sh rebuild` — do NOT manually run self-compile + gcc + test as 3 separate steps.
> - After editing `docs/`, run `./blitz.sh lint-docs` — do NOT use grep/agents to audit docs. If you
>   touched a ` ```blitz ` block, run `tools/doc_snippets.sh -f <that file>` (about a second) rather
>   than a full `blz check`; add `-v` to see the assembled snippet and the compiler output.
> - Before committing, run `./blitz.sh check` — covers both.
> - **Never waste tokens re-reading docs you already have in CLAUDE.md.** Only read `docs/ai/skills/` when touching compiler internals.
> - Use `Read` with `offset`/`limit` (or `graph query <file> body <name>`) for one function instead of a whole file, and `Read`/`Grep` directly for a targeted read rather than a subagent.

## Code search — `bgrep` answers in the unit you asked for

> `bgrep` (0.5.0; its repository isn't public yet — without it, use `rg`) prints grep-shaped lines — `path:line:text`, `--json` for structure — and every form returns the smallest output that settles one question:
>
> ```
> bgrep --def NAME [PATH...]       where NAME is declared — matched against declared names, never a
>                                  signature that mentions it ('^NAME$' exact, 'struct Ty', 'A|B')
> bgrep --body NAME [PATH...]      the whole declaration (to its end/}/dedent), or the whole .md section
> bgrep Q PATH --in SCOPE          only lines inside the declaration or .md section SCOPE names
> bgrep --uses NAME [PATH...] -l   who mentions NAME without declaring it, per file
> bgrep --outline [PATH...]        a file's structure: .md headings, or code declarations
> ```
>
> **`--in` is the one to reach for first on a doc or a long function**: `bgrep require std/vec.blz --in Vec_truncate` is two lines, `bgrep BLITZ_ docs/ai/CLI.md --in rosetta` one sentence — instead of reading the function or the section. Measured on 16 agent lookups with known answers, three Sonnet runs per arm (its CHANGELOG, 0.5.0): agents limited to `bgrep` used **0.46× the tool-output tokens** of agents free to use `rg`/`sed` (2,204 vs 4,742), in 5 calls vs 6, all answers right. Use `rg` to filter another program's output in a pipeline — `bgrep` reads files, not stdin.
>
> `--def` recall is 100% against the compiler's own declaration index (`benchmark/def_oracle.py` in blitzgrep), and the declaring line is the first line returned. Retired spellings (`--section`, `--symbol`, `--human`) are refused naming their replacement.

### `bgrep` vs `blitz graph query` — the decision rule

Text answers come from `bgrep`; **verifier facts** — invisible to any text search at any price — come from `graph query`:

| Question shape | Tool | Why |
|---|---|---|
| where is X defined / does X exist / what does this doc or function say about Y | `bgrep --def` / `--body` / `--in` | works on any file type and on files that **don't typecheck** |
| "**who-depends**" — which functions call/construct X | `./blitz.sh graph query <file> callers X` | the caller set, ~120 tok; `bgrep --uses X -l` answers it per file |
| "**what-guarantees**" — is this `require`/`ensure` proven or runtime-checked | `graph query <file> contracts X` | a verifier fact, not text |
| "**what-effects**" / full node view | `graph query <file> effects\|decl X` | pure/performs + contracts + callers + calls in one ~100-tok JSON |

Caveats: `graph query` needs the file to parse+typecheck (WIP-broken files → use bgrep) and costs its check (≤2 s). There are seven verbs (`contracts`, `callers`, `calls`, `effects`, `decl`, `body`, `grant`). **Every verb resolves the name through one lookup across the target file's whole import closure** — a `test` block included — and refuses, naming the verbs that do, an entry it has no meaning for; foreign-file hits are tagged `{fn, file}`. The v1 scope limit is that the closure is bounded by what the file *imports* (not the whole repo — a caller in a file the target doesn't import is missed). Numbers: R21.

## Deep Reference (read only when needed)

- `docs/ai/AGENT_WORKFLOW.md` — file organization, doc policy, naming, workflow rules
- `docs/ai/REFACTOR_NOTES.md` — decisions taken and not taken (read before re-litigating any "let's split this file" idea)
- `docs/ai/SYNTAX.md` — full syntax reference for writing .blz code
- `docs/ai/STDLIB.md` — string, hashmap, hashset, math, io APIs
- `docs/ai/MEMORY.md` — arena allocator details, lifetimes
- `docs/ai/STATE_MACHINES.md` — machine syntax, verifier rules
- `docs/ai/CLI.md` — all CLI commands and JSON API format
- `docs/ai/ROADMAP.md` — what is open: debts, owner decisions, follow-ups
- `1043PM/blitz-research` — the research notes (`R<NN>`), vision documents (`V<NN>`; the v6.0 spec is V04), specs, experiments and the full ROADMAP. The package manager's design lock is R11, amended by R22 (the v2 contract).

## Before you call it done — the four questions (Golden Rule #8)

Answer these about the change you just made, in your reply and in the commit body. The `commit-msg` hook will ask for them anyway; answering after being blocked is the same work done twice.

1. **What is the problem?** The defect itself, not the symptom that surfaced it. If you can only describe the symptom, you have not found it yet.
2. **What rule does the fix implement?** One sentence. If it has to name a specific case to stay true, it is ad-hoc.
3. **Why is that right — and where would it be wrong?** Name the next input of the same shape: one more call site, one more spelling, one more type, one past the array's size. Say what you *measured*; a green `blz check` is not a measurement of this, and "no current code hits that case" is not an answer (Rule #7).
4. **Is this the rule, or a patch?** Declare it: `Fix-shape: rule`, or `Fix-shape: patch DEBT(<slug>)` with the marker at the site and the entry in ROADMAP. Both are legitimate; only the undeclared third option is not.

Closing an issue (`Fixes #N`)? Add which gate it got through: `Escape: <path of the gate you change> (#N)`, `Escape: none DEBT(<slug>) (#N)` or `Escape: not-a-defect (#N)` (V13).
