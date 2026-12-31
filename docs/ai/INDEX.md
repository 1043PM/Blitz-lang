# Blitz Compiler — AI Agent Entry Point

> **Primary context is in `/CLAUDE.md` (project root):** Claude Code reads it automatically.<!-- CLAIM(index-claude-md) ref=https://code.claude.com/docs/en/memory -->
> This folder contains deep-reference docs: read them on demand, not at session start.<!-- INTENT -->

## When to Read What

| Document | Read When... |
|----------|-------------|
| [TOUR.md](TOUR.md) | Seeing the language and its tooling by example<!-- NONE --> |
| [INSTALL.md](INSTALL.md) | Installing a release or building from source<!-- NONE --> |
| [PERFORMANCE.md](PERFORMANCE.md) | How the benchmarks are built, run and measured<!-- NONE --> |
| [LICENSING.md](LICENSING.md) | What the license asks of a binary you ship<!-- NONE --> |
| [SYNTAX.md](SYNTAX.md) | Writing or modifying `.blz` code<!-- NONE --> |
| [STDLIB.md](STDLIB.md) | Using strings, files, IO, hashmap, hashset, math<!-- NONE --> |
| [MEMORY.md](MEMORY.md) | Dealing with arenas, lifetimes, allocations<!-- NONE --> |
| [MEMORY_INTERNALS.md](MEMORY_INTERNALS.md) | Changing the arena runtime (`lib/preamble.h`) or the stdlib's allocation<!-- NONE --> |
| [STATE_MACHINES.md](STATE_MACHINES.md) | Working with `machine` declarations or the verifier<!-- NONE --> |
| [CLI.md](CLI.md) | Running the compiler, tests, API mode, or verify<!-- NONE --> |
| [ROADMAP.md](ROADMAP.md) | Checking what is open: debts, owner decisions, follow-ups (the internal list; [`../../ROADMAP.md`](../../ROADMAP.md) is the one for readers)<!-- NONE --> |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Understanding compilation pipeline or invariants<!-- NONE --> |
| [FEATURES.md](FEATURES.md) | Quick feature/stdlib/error-code reference<!-- NONE --> |

## Research, vision and specs

The vision documents (`V<NN>`: V00 what Blitz is and isn't, V04 the v6.0 certified-synthesis spec, V06 verification scaling, V12 self-verification), the design specs (Phase 42 structured concurrency, the native typechecker's completion) and the research notes (`R<NN>`) are in the research repository — [AGENT_WORKFLOW §2.5](AGENT_WORKFLOW.md).<!-- CLAIM(index-research) -->
