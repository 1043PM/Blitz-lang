# The Blitz compiler — pipeline walkthrough

The compiler is written in Blitz (`src/*.blz`), compiles itself and emits C.<!-- CLAIM(src-self-hosted) -->

This page is the map of the phases.<!-- NONE --> The rules for working on them are in [`../docs/ai/skills/`](../docs/ai/skills/).<!-- NONE -->

```
   file.blz
        │
        ▼
  ┌───────────┐   tokens    ┌───────────┐   AST     ┌──────────────┐
  │   Lexer   │ ──────────▶ │  Parser   │ ────────▶ │ TypeChecker  │
  └───────────┘             └───────────┘           └──────────────┘
   lexer.blz                 parser*.blz             typechecker.blz
                                                          │  typed AST
                              ┌───────────────────────────┤
                              ▼            ▼               ▼
                       ┌───────────┐ ┌───────────┐ ┌──────────────────┐
                       │ Verifier  │ │ Lifetime  │ │ ContractVerifier │
                       │(machines) │ │  (arenas) │ │ (require/ensure)  │
                       └───────────┘ └───────────┘ └──────────────────┘
                        verifier.blz  lifetime_     contract_
                                      checker.blz   verifier.blz
                              │
                              ▼
                       ┌───────────┐   output.c   ┌──────┐   binary
                       │  CodeGen  │ ───────────▶ │  cc  │ ─────────▶ ./a.out
                       └───────────┘              └──────┘
                        codegen*.blz            (lib/preamble.h = runtime)
```

[`main.blz`](main.blz) runs these phases in this order, and where a static verifier rejects the program it stops before the C is written.<!-- CLAIM(src-order) -->

## The phases, in order

| # | Phase | Files | What it does |
|---|-------|-------|--------------|
| 1 | **Lexer** | [`lexer.blz`](lexer.blz) | Text → tokens, keywords among them.<!-- CLAIM(src-lexer) --> |
| 2 | **Parser** | [`parser.blz`](parser.blz), the `parser_*.blz` files, [`error_collector.blz`](error_collector.blz) | Tokens → AST: the `NodeType` enum and the parse functions.<!-- CLAIM(src-parser) --> |
| 3 | **TypeChecker** | [`typechecker.blz`](typechecker.blz), [`scope.blz`](scope.blz), the `tc_*.blz` files | Types, effects (`performs`), generics and `@derive`.<!-- CLAIM(src-typechecker) --> |
| 4 | **Verifier** | [`verifier.blz`](verifier.blz) | State machines: an unreachable state (V001), a non-terminal state with no way out (V002), a state with no way to a terminal one (V003) and a `compose` invariant that can break (V004).<!-- CLAIM(src-verifier) --> |
| 5 | **LifetimeChecker** | [`lifetime_checker.blz`](lifetime_checker.blz), the `lc_*.blz` and `lcm_*.blz` files | The local rules, on the AST, among them: a `spawn` capture (L003), an `allocs` function that also takes an arena (L009), a cleanup that starts a task (L019), an `Arena` moved out of another value (L020). The lifetime model, on the lowered form: a read after a free (L015), a cleanup that frees an arena it is handed (L019), an arena or a `@release` handle that a path loses or releases twice (L004, L016), a task's shared memory outliving its arena's join (L018), a body it can't follow (L021).<!-- CLAIM(src-lifetime-local, src-lifetime-model) --> |
| 6 | **ContractVerifier** | [`contract_verifier.blz`](contract_verifier.blz), [`cv_alias.blz`](cv_alias.blz) | `require`/`ensure`: each clause is proven, checked at run time or, for a `require`, enforced at each call, and the verifier tells the ones it can show that nothing violates (`E_CONTRACT_VACUOUS`: an error for `verify`, a warning in a build).<!-- CLAIM(src-contracts) --> |
| 7 | **CodeGen** | [`codegen.blz`](codegen.blz), the `codegen_*.blz` files, [`cg_registries.blz`](cg_registries.blz), [`ovf_range.blz`](ovf_range.blz) | Typed AST → C: an overflow check is left out where a range proof rules the overflow out, and so is a function body that no root reaches.<!-- CLAIM(src-codegen) --> |
| — | **C compiler** | invoked by `blz` | The C and [`../lib/preamble.h`](../lib/preamble.h) become a native binary, by clang or gcc.<!-- CLAIM(src-cc) --> |

A function of `std/` that nothing in the program names is taken out of the program by the TypeChecker ([`tc_named.blz`](tc_named.blz)) before the later phases read it.<!-- CLAIM(src-std-named) --> `doc`, `testgen`, `cert`, `graph`, `api`, `spec`, `mutate` and `--json` keep those bodies.<!-- CLAIM(src-std-kept) -->

The Parser may leave declarations of `std/` unread ([`std_unread.blz`](std_unread.blz)): it reads the program's own files first, then what their words reach by a table made from the text of `std/` ([`std_decls.blz`](std_decls.blz)).<!-- CLAIM(src-std-unread) --> Where a question would have had another answer with everything read, `Main_compile` starts over and reads everything.<!-- CLAIM(src-std-again) --> A program whose own files have more than 1,000 tokens has everything read from the start (`STD_REACH_TOKENS`).<!-- CLAIM(src-std-size) --> `BLITZ_STD_DECLS=all` turns the partial reading off, and `=check` says on stderr why a compile started over.<!-- CLAIM(src-std-switch) --> Give a new table or walk over the declarations its line in `tools/std_doors.tsv`, with the reason.<!-- INTENT --> `tools/lint_std_doors.py` asks a line for the walks and text-keyed tables that it recognizes.<!-- CLAIM(src-std-doors) -->

[`ast_flow.blz`](ast_flow.blz) answers whether a statement completes normally (`AST_always_exits`) for more than one phase.<!-- CLAIM(src-ast-flow) --> [`machine_graph.blz`](machine_graph.blz) gives the Verifier, TestGen and `blz doc` a machine as indexed states and edges.<!-- CLAIM(src-machine-graph) --> [`destroy_parts.blz`](destroy_parts.blz) says what a derived cleanup reaches, to CodeGen and to the effect checks.<!-- CLAIM(src-destroy-parts) --> [`edit_distance.blz`](edit_distance.blz) is the Levenshtein distance that the Parser and the TypeChecker suggest names by.<!-- CLAIM(src-edit-distance) -->

## The lowered form and the lifetime model

[`vir.blz`](vir.blz) is a function body as a control-flow graph of basic blocks over places, not SSA.<!-- CLAIM(src-vir-form) --> [`vir_lower.blz`](vir_lower.blz) lowers the typed bodies into it, and marks a node it does not handle `UNSUPPORTED`.<!-- CLAIM(src-vir-lower) --> [`vir_check.blz`](vir_check.blz) checks its structure.<!-- CLAIM(src-vir-check) --> [`vir_clo.blz`](vir_clo.blz) reads a function that takes a closure as one instance for each literal it is handed.<!-- CLAIM(src-vir-clo) --> [`operand_place.blz`](operand_place.blz) tells both CodeGen and the lowering whether an operand is handed by its own address.<!-- CLAIM(src-operand-place) -->

[`lc_model.blz`](lc_model.blz) walks the bodies to a fixpoint, callees first.<!-- CLAIM(src-lc-model) --> [`lc_told.blz`](lc_told.blz) records its findings among the lifetime checker's, and [`lc_text.blz`](lc_text.blz) writes their sentences.<!-- CLAIM(src-lc-told) --> [`lcm_split.blz`](lcm_split.blz) splits a body's blocks by what a twice-tested condition is known to be, and [`lcm_values.blz`](lcm_values.blz) by the arena each `*Arena` local points to.<!-- CLAIM(src-lcm-split) --> [`lcm_reach.blz`](lcm_reach.blz) answers whether what runs after a frame or a block has ended can still reach a local of it.<!-- CLAIM(src-lcm-reach) --> What a walk asks of the declarations, the typechecker and the program's flags goes through [`lcm_ask.blz`](lcm_ask.blz); two flags that are not asked there, `wide` and `word`, reach it as fields of the model, and the walk's note has both.<!-- CLAIM(src-lcm-ask) --> `BLITZ_LC_AGAIN=1` walks each group again from the notes of [`lcm_note.blz`](lcm_note.blz) ([`lcm_again.blz`](lcm_again.blz)).<!-- CLAIM(src-lc-again) --> `tools/lc_model_gate.py` holds the model to programs whose truth a run gave.<!-- CLAIM(src-lc-gate) --> CodeGen reads the typed AST, not the lowered form.<!-- CLAIM(src-codegen-ast) --> `BLITZ_VIR=addr` prints the addresses the form states ([`vir_addr.blz`](vir_addr.blz)), and `tools/vir_addr.py` holds the emitted C of the repository's programs to them.<!-- CLAIM(src-vir-addr) -->

## Other tools on the front end

The JSON API ([`api.blz`](api.blz), [`json_emit.blz`](json_emit.blz)), `graph dump|patch` ([`graph.blz`](graph.blz)) and `testgen` ([`testgen.blz`](testgen.blz)) parse with the same Parser.<!-- CLAIM(src-tools) -->

## Entry point and modes

[`main.blz`](main.blz) holds `main()`, which dispatches the subcommands.<!-- CLAIM(src-entry) --> `verify` runs the static checks and stops before the C is written.<!-- CLAIM(src-verify-stops) -->

## Working on the compiler

The rules for code in `src/` are in [ARCHITECTURE.md](../docs/ai/ARCHITECTURE.md) and [compiler-src.md](../.claude/rules/compiler-src.md).<!-- NONE --> Take a new feature through each stage it needs, in pipeline order, then add a test and run `./blitz.sh rebuild`.<!-- INTENT -->

What is open is in [`../docs/ai/ROADMAP.md`](../docs/ai/ROADMAP.md), and how files are organized in [`../docs/ai/AGENT_WORKFLOW.md`](../docs/ai/AGENT_WORKFLOW.md).<!-- NONE -->
