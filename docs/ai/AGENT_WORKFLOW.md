# AGENT_WORKFLOW — Style and Workflow Rules

> Audience: an autonomous coding agent operating on the Blitz compiler.
> Purpose: file organization, documentation policy, naming, and workflow rules.
> Scope: complements [CLAUDE.md](../../CLAUDE.md) (which defines *what* the project is) and [ROADMAP.md](ROADMAP.md) (which defines *what* to work on next).
> Read order: top to bottom.

This document is style and workflow only. For the golden rules and current status read CLAUDE.md and ROADMAP.md; for the file map and the feature-add steps, `.claude/rules/compiler-src.md` — they are the source of truth and update there first.

---

## 1. File Internal Organization

### 1.4 Splitting a file, and files that import each other

**A file sees the prelude and its own imports, and nothing else** (R66,
[SYNTAX.md §16](SYNTAX.md)) — the compiler's own `src/` included. So a file split
out of a larger one (`src/codegen_types.blz` out of `codegen.blz`,
`src/tc_visibility.blz` out of `typechecker.blz`) is an ordinary module: it
imports what it names, the file it came out of among them, and it typechecks on
its own. Its header says what the file is and what it defines:

```
// Type definition emission (enum, struct, resource, union).
//
// Defines: <the declarations this file owns>
import "src/codegen.blz"
import "src/parser.blz"
```

The import list IS the dependency list, checked by the compiler: a name from a
file this one does not import is `E_NOT_IMPORTED`, and an import it no longer
needs is `E_UNUSED_IMPORT`. So a header carries no "Requires" list — a second,
unchecked copy of the imports is exactly what went stale when these files used to
see their host's names. [`tools/lint_src_headers.sh`](../../tools/lint_src_headers.sh)
(inside `blz lint-docs`) fails on one, and on a `Defines:` entry the file does not
declare.

**Files may import each other.** `A → helpers → A` is fine: the parser keeps one
parse per canonical path (the root file included), so a cycle is a repeated edge,
not a second parse. Each file still has its OWN scope, read off its own edges.

Where a helper lives is therefore a question of cohesion, not of load order: a
helper is declared in the file that defines the type it operates on — the
`ASTNode_emits_*` readers in [src/parser.blz](../../src/parser.blz) next to
`ASTNode`, the registry operations in
[src/cg_registries.blz](../../src/cg_registries.blz) and
[src/tc_registries.blz](../../src/tc_registries.blz) next to their structs —
because that is where a reader looks for them.

The doubling-grow helpers that used to be the example here are gone: the compiler's growable arrays are `Vec<T>` now, and a GENERIC container is the one shape the cycle can't bite, since it names no concrete type to import. Reaching for a generic is often the better answer to "where do I put this helper".

**Decision rule when extracting a helper:** if it would force a cycle, co-locate the helper with the type it operates on rather than splitting the type out.

### 1.5 Phase Field Budget

A new phase may add **at most 3 fields** to a core compiler struct (`TypeChecker`, `CodeGen`, `Parser`, `Verifier`). Beyond that, extract a sub-struct in a new file (the established pattern: [src/scope.blz](../../src/scope.blz) split `Scope`/`Symbol` out of `TypeChecker`; [src/tc_hints.blz](../../src/tc_hints.blz) holds error-message builders).

**Why:** Phases 28-60 each added 3-5 fields to `TypeChecker`. Without a budget, cumulative growth produced a 52-field struct that costs every reader real time. Each new phase pays the cost of all prior phases' growth.

**Thresholds** — `blz check` warns, printing the current count, when a struct exceeds its threshold:

| Struct | Warns above | File |
|--------|------------:|------|
| `TypeChecker` | 55 | [src/typechecker.blz](../../src/typechecker.blz) (registries → [src/tc_registries.blz](../../src/tc_registries.blz), errors → [src/error_collector.blz](../../src/error_collector.blz)) |
| `CodeGen` | 42 | [src/codegen.blz](../../src/codegen.blz) (registries → [src/cg_registries.blz](../../src/cg_registries.blz)) |
| `Parser` | 18 | [src/parser.blz](../../src/parser.blz) (errors → [src/error_collector.blz](../../src/error_collector.blz)) |

The check is the health step of `blz check` (`count_struct_fields` in [blitz.sh](../../blitz.sh)). Treat the warning as a stop sign, not a suggestion.

**What counts:** every field the struct body declares, `arena` and `errors` included. A sub-struct extracted to its own file is one field of the parent — which is what extraction buys.

**When to override:** if 3 fields is genuinely insufficient for an atomic feature, surface the case in the design proposal and document why a sub-struct extraction is worse than direct fields. The default answer is "extract."

### 1.6 Cohesion carve — a judgment exercised at edit time, not a line budget

The file-size warnings in `./blitz.sh check` (e.g. `codegen.blz > 2200 code lines`) are a **backstop, not the primary signal**. The count is **SLOC** — blank lines, `//` comments, and inert `@doc(...)` blocks are excluded, so documenting a file never pushes it toward the trigger (the budget measures logic, not prose). Waiting for the warning to fire produces *reactive* churn: the file is split only once it already hurts, and under time pressure the easy resolution is to relocate functions by bulk ("move these 300 lines out") — which yields a relocation, not an abstraction.

The primary signal is **your own read of cohesion while you have the file open**. When you touch a file for a feature and notice it is accreting a **distinct concept** — not merely "getting long" — propose extracting that concept **as part of the same change**:

- **Carve by concept, name the concept.** Extract a cohesive unit with a clear name (`codegen_match`, `tc_effects`, `codegen_typeresolve` are good in-tree examples — they name a thing). Do **not** carve by line count or by "which functions are adjacent."
- **The smell to act on is "this does two jobs," not "this is long."** Length is a symptom; the trigger is a second responsibility hiding inside the first.
- **Respect Golden Rule #6 / the Odin test (CLAUDE.md).** Extract for cohesion, never add indirection or a design pattern for its own sake. Flat and auditable beats clever: a carve that makes the next reader trace more hops to follow one operation is a **net loss**, even if it lowers the line count. If you cannot name the extracted concept in a few words, it is not a concept yet — leave it.

This is model judgment, not a number to hit. The field budget (§1.5) bounds struct growth mechanically; this bounds *file* growth by taste — apply it continuously, not when a threshold trips.

---

## 2. Documentation Policy

The rule: **few comments, but correct.** A wrong comment is worse than no comment. A stale comment is worse than no comment.

### 2.1 What MUST Be Documented

Every `pub fn` in `src/` carries an `@doc` annotation, which the compiler parses
and checks:

```blitz
struct Parser
    pos: i64
end

@doc(
    purpose: "One-line description of what it does (not how)."
    why: "Non-obvious parameter semantics, failure modes, reasoning. @require @ensure"
)
fn Foo_bar(p: *Parser) -> Result<i64>
    require p.pos >= 0
    ensure result >= 0
    return Ok(p.pos)
end
```

- `purpose:` says what it is for. Parameter/output semantics a signature
  can't state go in `why:`; the types are already in the signature. Invariants ARE
  `require`/`ensure` clauses — reference them with `@require`/`@ensure`, never
  restate the predicate as prose.
- The typechecker validates `@`-references (`E_DOC_DANGLING_REF`), and
  `blitz doc` / `blitz graph query` project the annotation. A `///` comment is
  discarded at lex and rots silently; an `@doc` reference cannot dangle.

`tools/lint_pub_doc.sh` (inside `blz lint-docs`) fails on a `pub fn` in `src/` without one.

### 2.4 Documentation Maintenance

When modifying a function, update its `@doc` in the same change. If the documentation becomes incorrect as a side effect, the change is incomplete.

[`ROADMAP.md`](../../ROADMAP.md) at the root is for readers: where Blitz is and what comes next. [`docs/ai/ROADMAP.md`](ROADMAP.md) is the internal list, and the one the gates read.

### 2.5 Research, vision and history live in `1043PM/blitz-research`

This repository holds what compiles Blitz and what an agent writing Blitz reads. Evidence ABOUT Blitz — research notes, vision documents, specs, experiments and their recorded output, the full ROADMAP and the old session handoff — is in the private repository `1043PM/blitz-research`, at the paths it had here, with its history (#483).

- **Resolving a citation.** `R<NN>` resolves to `docs/ai/research/NN_*` and `V<NN>` to `docs/ai/vision/NN_*` in `1043PM/blitz-research`; `docs/ai/specs/`, the moved `benchmark/` experiments, `docs/ai/SESSION_HANDOFF.md` and the full `docs/ai/ROADMAP.md` (what "ROADMAP 39.8" or "the Round 59 entry" cites) keep their paths there.
- **Citing.** Write the identifier and what follows it — `R73 §3.3`, `V12 §4 T3` — never a path or a link: the document is not in this tree. A number that two topics share (15, 23, 41) carries its topic: `R41 (41_visibility)`.
- **Writing a note.** A research note, a vision document, an experiment and its results go to that repository and are numbered there (its `tools/lint_research_numbers.sh` holds one number to one topic); a commit here cites the note by its identifier. `tools/lint_research_boundary.sh`, inside `blz lint-docs`, fails on a path under a moved directory and on a citation written as a path, so a note written into this tree fails `blz check` before it is committed.
- **A gate's input stays here.** What a gate or a workflow runs belongs to the language, whatever directory it sits in: `benchmark/ai_audit/` `prompts/`, `ref/` and `classify.sh` (`classify.sh --refs` in `blz check`), `benchmark/ai_authoring/weakening/` (`test/api_test_weakening_set.sh`), `benchmark/ai_authoring/repair/` and `ref/` (the repair set of release-gate step 0 and the reference answers, compiled by the shipped-.blz gate), `test/apps/loghub/` (a whole multi-file application: the shipped-.blz gate compiles it and `test/api_test_apps.sh` runs it; it was `test/apps/loghub`), `benchmark/autofix/` (`test/api_test_autofix_corpus.sh`) and the benchmarks the nightly measures. A measurement set no gate runs moved with its experiment — the 160 AI-written programs of `benchmark/silent_defects/` among them: measure against them from a checkout of the research repository.

---

## 3. Naming and Consistency

Internal consistency matters more than adherence to any external style guide. Before introducing a name, search the existing pipeline for similar concepts and match the established pattern.

Established conventions, verified against `src/`:

- **Token types:** `TokenType` enum with PascalCase variants — `TokenType.Identifier`, `TokenType.Keyword`, `TokenType.EOF` ([src/lexer.blz](../../src/lexer.blz)).
- **AST node kinds:** `NodeType` enum with PascalCase variants — `FunctionDef`, `IfStmt`, `BinaryOp`, `ReturnStmt` ([src/parser.blz](../../src/parser.blz)).
- **AST struct:** single `ASTNode` struct (the table above it in `src/parser.blz` says what each field holds per `NodeType`).
- **Type-checker results:** `Type*` PascalCase.
- **Method-style functions (UFCS):** `Receiver_action` — `Lexer_makeToken`, `CodeGen_emit_function`, `Parser_parsePrimary`. The receiver type comes first; the action is spelled as its neighbours in the same file spell theirs.

If a new naming pattern is genuinely required, document it in the relevant file header and apply it consistently.

---

## 4. Agent Workflow

### 4.1 Before Writing Code

Confirm the change is within the open work — [ROADMAP.md](ROADMAP.md) and the issues, not memory.

### 4.2 While Making Changes

A change is as large as its problem needs. A refactor that rides along with a feature is fine when the gates back it: `blz check` for behaviour, and [`tools/emit_compare.sh`](../../tools/emit_compare.sh) (§4.2.1) for the part meant to leave the emitted C unchanged — say in the commit body which part is which.

- A tool's scratch is removed when the run ends, however it ends. In shell, assign every
  `mktemp` to a variable and remove it in the script's ONE `trap … EXIT` — a later EXIT trap
  replaces the earlier one, and a `trap … RETURN` does not run when `exit` or `set -e` leaves
  the function. Scratch made in a function is made in a subshell function (`f() ( … )`, its
  own EXIT trap), under a directory the script removes, or added to an array its trap
  removes; `exec` runs the cleanup first. In Python: `tempfile.TemporaryDirectory`, or
  `mkdtemp` immediately followed by a `try:` whose `finally:` removes it. Keeping scratch to
  inspect is a `--keep` flag, never the default on failure. `blz check` enforces it
  (`tools/lint_scratch_cleanup.py`).
- A tool that compiles a file of the compiler's own source (`src/`) does it through
  `tools/blzc.sh <blitzc> <args...>`, the one place that knows how that source is compiled
  (skill 08, "Compiling the compiler's source by hand"). Bypassing it is L015 on the compiler.

### 4.2.1 Changing `src/` without meaning to change the OUTPUT

`blz check` proves the compiler still works; it does NOT prove it emits the same
C. For a refactor, a dedup, or a file split, the invariant you actually want is
**emission equivalence**, and the intuitive check for it is worthless: `cmp
build/output.c` compares the compiler's own self-emission, which your edit
changes by construction (phase 39.6c consulted it once and it reported back the
rename it had just been asked to make).

Use [`tools/emit_compare.sh`](../../tools/emit_compare.sh): build a compiler from
the pre-change tree, then diff what BOTH binaries emit for every `.blz` the repo
owns (`tools/blz_corpus.sh all`) — `#line` stripped (every edit shifts it), diagnostic
text compared verbatim for inputs that fail. The location a runtime stop prints
(`overflow: x * 2 at f.blz:72`) lives in a string literal and is NOT stripped: it
reaches stderr, so a moved line is a behaviour change. Run `--self-test` first; a gate you
haven't proven non-vacuous is worse than none. The script's header documents the
worktree recipe, including the CWD trap that silently builds the wrong baseline.

For a change that is SUPPOSED to alter emission, the same run is how you show the
blast radius is exactly what you claimed: everything identical except the files
you named. Its scratch goes when the run ends; `--keep` leaves each
file's C behind, its path printed, for reading a difference.

### 4.3 When Uncertain

Stop and ask. The cost of one clarifying question is far lower than the cost of an incorrect change to a load-bearing pipeline file.

Uncertain about **what** is wanted — a design decision, the scope — asks the owner. Stuck on
**how** — the problem is technical and you are not solving it — asks a stronger model: start an
agent on the strongest model available and either take its recommendation or hand it the task.
A wrong fix costs far more than the consultation, and here it ships green and stays wrong for
months (CLAUDE.md Golden Rule #8).

You are stuck when any of these holds:

- the same approach has failed twice;
- you can describe the symptom but not the defect;
- you cannot state the fix as a one-sentence rule;
- you are about to narrow a fix, silence a check or pin an output to get past it.

The brief is self-contained, because the other agent has none of your context: the goal, what
you tried with its exact output, the files and lines, the constraints that bind the fix (the
Golden Rules, `Fix-shape`), and the answer you want — **advise** when you can carry on once
unblocked, **relieve** when it would have to redo your reasoning anyway. A delegated agent that
gets stuck escalates the same way; its problem goes up a model, not back into a blind retry.

### 4.4 Editing `src/*.blz` and `std/*.blz` — prefer `graph patch` for whole-declaration changes

The compiler ships an agent edit protocol (`./blitz.sh graph dump|patch`, Round 19 — see [CLI.md §graph](CLI.md) and [`src/graph.blz`](../../src/graph.blz)). Use it deliberately; it is not the default editing reflex, so it is easy to forget it exists.

**Decision rule:**

- **`graph query` BEFORE the edit** — know what you're about to break, without reading the file: `graph query <file> callers <name>` (blast radius — every fn the change can affect, ~120 tokens), `contracts <name>` (is the guarantee you're touching proven or runtime-checked), `decl <name>` (the full node incl. `@doc` intent). Measured ([CLI.md](CLI.md) §`graph query`) far cheaper than grep for these question shapes, and the only source of certified status; full rule table in CLAUDE.md §"bgrep vs blitz graph query".
- **`graph patch`** — for replacing, deleting, or inserting a **whole declaration** (`fn` / `struct` / `union` / `machine` / `compose`), especially a large one or several in a batch. Workflow: `graph dump <file>` to get the semantic id (`fn:Name`) + `expect=<h16>` CAS hash, then `graph patch <file> --op "replace fn:Name expect=<h16> payload=<file>"`.
- **`Edit`** — for localized, sub-declaration changes (a few lines inside a large function). `graph patch` rewrites the entire declaration body, so editing 2 lines of a 600-line `fn` via graph costs the whole body as payload; `Edit` swaps a snippet.

**Why it's worth the habit (measured, codegen.blz, 2026-06-13):**

1. **The verify-before-write gate is the dominant saving.** Every op runs the FULL pipeline (parse → typecheck → V/L/C → codegen → gcc probe) before any byte lands, returning a ~124-byte pass/fail summary. This eliminates the `Edit → rebuild → read gcc errors → re-Edit` cycle — a failed self-compile dumps the error against the 100K+-line generated `output.c` plus the rebuild runtime, far more than 124 bytes.
2. **Token footprint crosses over at declaration body ≈ 8.5 KB** (the cost of one whole-file `dump`). Above that, `graph patch` is cheaper than `Read + Edit` because you skip reproducing the old body as `old_string` (e.g. replacing the 33 KB `CodeGen_visit` saves ~24 KB). The `dump` is a one-time per-file cost, so the 2nd+ patch to the same file wins at almost any size.

Use `--dry-run` to preview the verify result without writing. Full reference: [CLI.md §graph](CLI.md).

### 4.5 Landing a change — label `merge-ready`, never merge

An agent or a session that has finished a pull request does **not** merge it, push it to
master, or update its branch to chase a stale green. It labels it:

```bash
gh pr edit <number> --add-label merge-ready
```

and stops. The merge train ([09_github.md](skills/09_github.md#the-merge-train--the-gate-for-master))
merges every labeled pull request onto current master, runs `blz check` once on the combined
tree, and fast-forwards master to the commit that passed; a conflict or a red gate comes back
as a comment on the pull request with the label removed. The pull request's own CI run is
advisory — it tested the branch against an older master, so a green there is not the gate.

Why: per-PR CI made every merge stale every other green, so N parallel pull requests cost
O(N²) full runs, and a merge from another session restarted the cycle. The train costs one
run per batch, and what lands on master is exactly what was tested.

If the train comments on your pull request, fix the cause (merge master for a conflict; the
log excerpt for a red gate) and label it again.

### 4.6 Never Do Without Explicit Instruction

- Re-implement an already-shipped feature — check [FEATURES.md](FEATURES.md) and the git log before proposing anything.
- Skip ahead of the open work in [ROADMAP.md](ROADMAP.md) and the issues.
- Introduce a new dependency.

---

## 5. Critical Reminders

Restated here because the end of a document is re-read.

1. **No Python bootstrap — self-hosted only.** The Python bootstrap was retired and the `src/*.py` files deleted (2026-06-02); there is no frozen-bootstrap subset. Disaster recovery is native-only: relink → checkpoint binary → git-tagged `build/output.c` (see CLAUDE.md "No Python bootstrap (self-hosted only)" + `./blitz.sh recover`).
2. **Comments must be correct or absent.** No stale, no aspirational, no historical.
3. **When uncertain, stop and ask.** Do not guess at design decisions; ask the owner. Stuck on a technical problem, ask a stronger model (§4.3).
4. **ROADMAP.md is the source of truth for what is open; the commit log, for what shipped.** Do not cite phase numbers from memory.

---

## Meta

This document is living. Add a rule when a concrete failure shows the rule was missing. Remove a rule when it has not prevented a real error in six months.
