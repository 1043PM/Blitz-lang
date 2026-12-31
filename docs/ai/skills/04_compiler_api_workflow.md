# Skill: Compiler-as-API Autofix Workflow

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

## What is this?
Blitz is designed for you, the AI agent: you are its user. The Blitz compiler features a dedicated `api` mode which accepts standard input in JSON and returns strictly formatted JSON error traces.
This allows the compiler to provide you with **Mechanical Fixes** directly!

## When to use this skill
If you write or encounter a file that produces syntax or semantic (TypeChecker) errors, **do NOT** try to manually guess the fix by reading the raw error outputs immediately.

Read the compiler's machine-readable `fix` objects instead. `api` mode runs the pipeline in phases
— syntax → typecheck → verify (machines, lifetimes and contracts together) → spec → codegen — and
**stops at the first phase that fails**: the response's `phase` names it and `errors` holds every
error of that phase, and none from the phases after it. Fixing a typecheck error can therefore
reveal verifier errors on the next call; iterate until `success` is `true`.

## How to use it

**You are the autofix loop.** Pipe the source through the compiler's `api` mode and read the
machine-readable `fix` objects directly — then apply them with your own edit tools:

```bash
echo '{"mode": "full", "source": "my_broken_file.blz"}' | build/blitzc api
```

The response is strict JSON. On failure, each error carries a `fix` object with a stable shape:

```json
{
  "success": false,
  "phase": "typecheck",
  "errors": [
    { "code": "E_UNDECLARED",
      "message": "E_UNDECLARED: Assignment to undeclared variable: area",
      "line": 65,
      "fix": { "action": "insert", "line": 65, "old": "", "new": "mut ",
               "explanation": "Variables must be explicitly declared before assignment." } }
  ]
}
```

`code` is the code the diagnostic was reported with — the word its `message` starts with —
and the stage is `phase`. `fix.action` is one of `insert` | `insert_line` | `replace`; `replace` carries both `old` (the
exact substring to find on that line — treat it as a precondition) and `new`. Apply the fix, then
re-run the `api` call and repeat until `"success": true`. This shape is locked by
`test/api_test_fix_shape.sh` — if it ever changes, that test fails first.

`tools/autofix.blz` was deleted 2026-08-17 — a standalone native program that ran this loop
end-to-end, as proof that a Blitz program can consume its own compiler API. It was never part of
`blitz rebuild`/`test`, nothing invoked it, and the loop above is what an agent actually runs. The
`fix` contract it demonstrated is guarded by `test/api_test_fix_shape.sh`, which is where the
guarantee belonged all along.

This cuts down cognitive cycles drastically and offloads rote patching (like missing type inference declarations) to the Compiler!
