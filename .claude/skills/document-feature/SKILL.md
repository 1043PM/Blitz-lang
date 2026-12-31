---
name: document-feature
description: Document a shipped Blitz language or stdlib feature across ALL canonical doc targets so none is missed, including the feature-interaction test pass. Use after a lexer/parser/codegen/typechecker or stdlib change and BEFORE committing — walks the IDIOMS.md (+ CLAUDE.md digest) / SYNTAX.md / FEATURES.md / ROADMAP.md / INTERACTIONS.md checklist, then runs ./blitz.sh check (which includes the deterministic doc-coverage lint). Triggers: "document this feature", "update the docs for X", finishing a Round/Phase, or the doc-coverage lint flagging a missing round.
---

# Document a Blitz feature

Blitz documents every feature in **four** canonical doc places plus a
**mandatory interaction pass**. Missing a doc target is the recurring failure
mode (Round 16 shipped to only 3 of 4; Round 17 nearly missed FEATURES.md);
missing the interaction pass is the recurring BUG mode (guards × or-patterns
shipped separately-correct and combined-broken; f-strings × field access
likewise). **This skill is the checklist; `./blitz.sh check` is the
deterministic enforcement** — run both.

## The checklist — four doc targets + the interaction pass (do every one that applies)

1. **docs/ai/IDIOMS.md → "Canonical Idioms"** — add a `### <Feature>` subsection with the
   ONE canonical form (minimal compile-ready snippet) **and** an anti-canonical
   block ("do not write this", listing the foreign-language priors it replaces).
   Its first prose sentence becomes the feature's line in CLAUDE.md's digest, which
   every session loads — so make it state the rule. Then run
   `tools/idioms_digest.sh --write` (`lint-docs` fails on a stale digest), and give
   the idiom a `rosetta/` entry (`blz rosetta` fails until one claims it).
   - If the feature is an *idiom*, also add a compile-test to
     [`test/test_canonical_idioms.blz`](../../../test/test_canonical_idioms.blz)
     (an idiom that doesn't compile propagates bugs to every agent that reads it).

2. **docs/ai/SYNTAX.md** — add a `## N.N <Feature>` reference section: syntax,
   examples, diagnostics, v1 limitations. Use the next free section number.

3. **docs/ai/FEATURES.md** — add an entry under the matching `###` section
   (`Language` / `Memory & lifetimes` / `Standard Library` / …). One concise
   paragraph + a snippet + the diagnostics it introduces.

4. **docs/ai/ROADMAP.md** — only what the feature leaves open: a `DEBT(<slug>)`
   entry for a deliberately narrow part, or a decision the owner has to take.
   What shipped is not recorded there; the commit message and the docs above are
   its record.

5. **docs/ai/INTERACTIONS.md — the interaction pass (NOT optional).** The bug
   profile of this codebase is feature-INTERACTION gaps, which per-feature tests
   cannot catch by construction. For the new feature:
   - Enumerate which existing features it **composes with** (use the "Interaction
     axes" table in INTERACTIONS.md: expression / pattern / statement /
     declaration / memory-concurrency).
   - For each *meaningful* pair, add a test crossing BOTH in one construct to
     [`test/test_interactions.blz`](../../../test/test_interactions.blz).
   - For each pair that **cannot** compose, record `n/a` in the matrix WITH the
     reason — and **verify the pair is actually constructible before writing
     "unsupported"** (the vacuous "HashMap-of-Destroy" note is the cautionary
     tale: it warned against something that never existed).
   - Add the feature's row to the INTERACTIONS.md coverage matrix; promote or
     retire frontier entries it resolves.

Plus, only if applicable:
- **docs/ai/STDLIB.md** — a new stdlib function / module.
- **docs/ai/CLI.md** — a new CLI flag or command.
- **docs/ai/MEMORY.md** / **STATE_MACHINES.md** — memory-model or FSM surface.

6. **Version bump check (`Blitz_version()`, `src/pkg.blz`).** If the feature
   changes what programs PARSE or MEAN (new keyword, new syntax form, changed
   semantics — i.e., a `.blz` file written today would not compile or behave
   identically on the previous compiler), bump the **0.MINOR** language line.
   Bug fixes, new diagnostics, stdlib additions, and tooling bump **PATCH** or
   nothing. Package manifests pin the language line (`blitz = "0.6"`, Phase N),
   so a stale constant silently mis-gates every published package.

## Then verify (mandatory)

Run **`./blitz.sh check`**. It rebuilds, runs the test suite, then `lint-docs` —
which includes a **doc-coverage** pass: every test file a doc cites must exist
in `test/`. Drive it green.

## Conventions (keep consistent across all four files)

- **Keyword / syntax**, **diagnostic codes** (`L0NN`), and the "one obvious way"
  framing (Golden Rule #6) must match word-for-word across files — copy, don't
  paraphrase. Divergent wording fragments the corpus agents learn from.
- Cite **real, existing** test files — `lint-docs` checks references.
- State the **v1 limitations** explicitly (what's deferred), the same way every
  existing section does.
- Commit the doc changes **with** the feature (one logical commit), not as a
  follow-up — a feature half-documented at commit time is how a target gets missed.
