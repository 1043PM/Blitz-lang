# blitz-fleet (POC) — SGPS orchestrator

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

Non-interactive implementation of the Semantic-Gated Parallel Synthesis loop
(V09 §3):
a fleet of blind LLM workers implements stub declarations in parallel, and the
Blitz compiler — via `blz graph patch --partial --strict-docs` — is the merge
engine that decides, per op, what lands.

```
python3 tools/fleet/blitz_fleet.py <manifest.json>
```

The target file is patched IN PLACE round by round; copy your skeleton
somewhere writable first. Every prompt, payload, and merge response is
preserved under `.fleet-runs/<timestamp>/` next to the manifest for audit.

## Manifest

```json
{
  "file": "stats.blz",
  "max_rounds": 3,
  "worker_cmd": ["claude", "-p", "--model", "haiku"],
  "strict_docs": true,
  "assignments": [
    { "target": "fn:stats_median", "spec": "Lower median; sort a copy..." }
  ],
  "check": { "cmd": ["blz", "run", "stats.blz"], "expect_tail": ["5", "3", "6"] }
}
```

- `worker_cmd` — any CLI that reads a prompt on stdin and prints code on
  stdout (`claude -p`, `agy`, `hermes`, a local model wrapper). Workers run in
  an empty scratch directory: their ONLY context is the prompt (current module
  source + their target decl + spec + the Blitz syntax brief).
- `assignments[].target` — a `graph dump` semantic id whose decl already
  exists in the skeleton (the fleet replaces stubs; it does not invent decls).
- `check` — optional acceptance run after full convergence; `expect_tail`
  compares the last non-empty stdout lines.

## Protocol per round

1. `blz graph dump` → fresh CAS hashes (content hashes are line-independent,
   so only decls touched last round change).
2. Parallel fan-out for the pending set (round ≥2 prompts embed the gate's
   verdict: `rejected` → the exact diagnostics + the worker's previous
   payload; `skipped_conflict` → adapt-to-committed-state instruction).
3. One `blz graph patch --partial --strict-docs` transaction. The gate
   verifies the whole batch, isolates culprits, commits the maximal green
   subset, and returns per-op verdicts with attributed errors.
4. Applied targets leave the fleet; the rest retry. Stop on convergence or
   `max_rounds`.

Exit codes: `0` converged (+ check passed), `2` partial, `1` infra error.

## POC limits (deliberate)

- Single file per manifest (the patch protocol is single-file in v1; shard
  one fleet per file).
- Stateless workers — refinement context travels in the prompt, not in a
  persistent session. Simpler, and it makes worker CLIs interchangeable.
- No token/cost budget accounting; `max_rounds` is the only budget.
- Python3 stdlib reference impl. If the loop proves out, the port target is a
  Blitz-native `blz fleet` subcommand (dogfooding the language it orchestrates).

First measured run: R29.

**Native port shipped (Round 24.6):** `blz fleet <manifest.json>` (`src/fleet.blz`)
runs the same loop as a compiler subcommand with the same manifest schema —
prefer it; this python implementation stays as the hackable reference
(per-worker timings, easy experimentation). Deterministic e2e for the native
path: `test/api_test_fleet.sh`.
