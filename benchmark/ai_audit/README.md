# AI-Hostile Patterns Audit Harness

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

Round 7 of the Blitz research process; the brief is R07. This directory keeps what `blz check`
runs — the prompts, one reference answer per prompt, and the classifier (`classify.sh --refs`).
The researchers' responses, their `RESULTS.tsv` and the write-ups are in the research repository
at this same path (docs/ai/AGENT_WORKFLOW.md §2.5); the steps below run there.

## Layout

```
benchmark/ai_audit/
├── README.md           (this file)
├── prompts/            20 task descriptions, one per file
├── ref/                one reference answer per prompt, in the current language
├── responses/          one folder per researcher
│   └── <model-slug>/   their .blz attempts, one per prompt
└── classify.sh         compiles each .blz, tabulates the result
```

## How to add a researcher

1. Pick a model slug: lowercase, hyphenated, version included.
   Examples: `claude-opus-4-7`, `gpt-5`, `gemini-2.5-pro`, `deepseek-v4`.
2. `mkdir responses/<your-slug>`.
3. For each prompt in `prompts/`, write a `.blz` file with the SAME basename
   (e.g. `responses/<your-slug>/01_basic_fn.blz`).
4. **Constraint**: do NOT consult `docs/ai/SYNTAX.md`, `docs/ai/STDLIB.md`, or
   any reference doc beyond what's already in `CLAUDE.md`. The point is to
   measure first-try output from an AI with normal Blitz context.
5. Run `./classify.sh <your-slug>` to get a per-prompt classification.
6. Write up your findings as `07_ai_hostile_audit__<your-slug>__<date>.md` among the research notes
   per the brief's §5 schema.

## How `classify.sh` works

For each `responses/<slug>/NN_*.blz`:

1. Tries `./build/blitzc run <file> <work>/<NN>.c` — captures stderr
   (with `BLITZ_HOME` set to the repo root, so the prelude resolves from any
   working directory).
2. If that fails, classification = `FAIL_LEX|PARSE|TYPECHECK|VERIFY|CODEGEN`,
   read off the compiler's stage marker.
3. If C is emitted, tries `gcc -I lib <work>/<NN>.c -o <work>/<NN>` — if that
   fails, classification = `FAIL_GCC`.
4. If GCC succeeds, runs the binary and compares stdout against the prompt's
   expected output block (extracted from the prompt .md file).
5. Match → `PASS`. Mismatch → `FAIL_RUNTIME`.

Output is a table written to `responses/<slug>/RESULTS.tsv` and printed to stdout.
The first line stamps the compiler version, commit and date the run was
classified against; the stage is read off the compiler's structured marker
(`Syntax Error` / `SemanticError` / `V00x:` / `L0xx:` / `CodegenError`), never
guessed from the diagnostic's wording, and the `error_code` column carries the
code (`T049`, `E_ARROW`) because a message can be reworded and a code
cannot.

## Every prompt is answerable: `ref/` and `--refs`

A prompt asks for a language: its constraints name spellings, effects and
library calls. When the language retires one of them (`print_int`,
`performs io`, a bare `Some(n)` pattern, importing a prelude module), a prompt
that still demands it cannot be answered, and every run against it scores the
prompt rather than the model.

So each prompt has a reference answer in `ref/<same basename>.blz` that follows
the prompt's constraints exactly, and

```
./benchmark/ai_audit/classify.sh --refs
```

grades them by the same rule as a response, writes no `RESULTS.tsv`, and exits
1 unless every prompt's reference PASSes (or a reference answers no prompt).
`blz check` runs it. A prompt changed or added moves with its reference; a
retirement that breaks a prompt fails `blz check` until the prompt is
rewritten for the current language, testing the same skill.

Rewriting a prompt does not touch `responses/`: a recorded response answered
the prompt as it read on the day it was recorded, and `git log` of the prompt
says which text that was.

## A RESULTS.tsv is a snapshot, and the script will not overwrite one

The responses are frozen by "no fixing before save" above. **The compiler is
not.** So re-running `classify.sh` months later does not re-measure the model —
it measures how far the LANGUAGE moved underneath a fixed set of files.

Measured 2026-08-30: re-running the nine committed snapshots (all classified
2026-05-23) changes **130 of 150 rows**, dominated by deliberate retirements —
`print_int`, `->` for field access, `HashMap_string_i64_*`, `.items`. A response
that used correct 2026-05 Blitz now reads as a failure. The Round 7 write-ups
(`R07*.md`) quote these rows as a v1→v2→v3
narrative, so an overwrite desynchronizes the numbers from the prose that
interprets them, silently.

`classify.sh` therefore **refuses** when `RESULTS.tsv` already exists. Adding a
new slug is unaffected (there is no file yet). Re-baselining is legitimate, but
it is a decision:

```
./benchmark/ai_audit/classify.sh <slug> --rebaseline   # then update R07*
```

## Methodology notes

- **No fixing before save**: save the AI's first attempt. The audit measures
  first-try success, not eventual success.
- **Optional `*__fixed.blz`**: after classification, you may save a corrected
  version next to the failing one. The harness ignores `*__fixed.blz` for
  classification — it's reference material for "what was the minimum change."
- **Time the attempt**: tracking wall-clock time per prompt is useful signal.
  Not enforced by the harness; mention it in your written response if you
  tracked it.

## What to do with the data

The numbers feed into the **Round 7 response file** which ranks AI-hostile
patterns by frequency × severity. Once ≥3 researchers have submitted, write
the AGGREGATED file per the research notes' README (`docs/ai/research/README.md` in 1043PM/blitz-research) §4.

The aggregated findings then **prioritize Rounds 3-6** — they tell you which
of "errors, derives, patterns, lambdas" to scope first based on observed AI
failure modes.
