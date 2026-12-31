---
paths:
  - "**/src/**"
---

# Inside `src/`

Loaded with [compiler.md](compiler.md) when a session touches the compiler's own source. The source may
use any Blitz feature: there is no bootstrap subset. [`src/README.md`](../../src/README.md) walks the
whole pipeline.

## File Map

| Role | Files |
|------|-------------------|
| Lexer | `src/lexer.blz` |
| Parser | `src/parser.blz` + `src/parser_expr.blz` + `src/error_collector.blz` |
| TypeChecker | `src/typechecker.blz` + its `src/tc_*.blz` fragments + `src/scope.blz` + `src/tc_registries.blz` + `src/error_collector.blz` |
| CodeGen | `src/codegen.blz` + `src/codegen_types.blz` + `src/codegen_generics.blz` + `src/codegen_spawn.blz` + `src/codegen_function.blz` + `src/codegen_match.blz` + `src/cg_registries.blz` — an expression's type is the typechecker's record (`ASTNode.value_ty`, read by `src/codegen_typeresolve.blz`), never re-derived |
| Types | `src/ty.blz` — every type is a `*Ty`, printed only where it leaves the compiler (C, a message, a key); `tools/lint_type_text.sh` fails on any reader of type text |
| Entry | `src/main.blz` |
| Verifier | `src/verifier.blz` (V001-V004) |
| Contracts | `src/contract_verifier.blz` (C001-C002) |
| Lifetime | `src/lifetime_checker.blz` (the local rules) + `src/lc_model.blz` (L015, L018, L021), told by `src/lc_told.blz`, `src/lc_text.blz` |
| TestGen | `src/testgen.blz` |
| UnitTest | native `test` block: `src/lexer.blz` + `src/parser.blz` (`TestDef`/`Parser_parseTest`) + `src/codegen.blz` (assert intrinsics + harness `main`) + `src/typechecker.blz` (main-collision guard) + `std/test.blz` (helpers) |
| API | `src/api.blz` + `src/json_emit.blz` (shared JSON emitters) |
| Fleet (archived) | `src/fleet.blz` |
| Graph | `src/graph.blz` (`graph dump\|patch`) + `src/graph_query.blz` (`graph query`) |

## Adding a feature touches each stage it needs

1. Lexer: `src/lexer.blz` (keyword recognition)
2. Parser: `src/parser*.blz` (NodeType enum + parse function)
3. Typechecker: `src/typechecker.blz` and its fragments (semantic checks, diagnostics)
4. Verifiers, when the feature has a static guarantee: `src/verifier.blz`, `src/lifetime_checker.blz`,
   `src/contract_verifier.blz`
5. Codegen: `src/codegen*.blz` (AST → C emission)
6. Test, rebuild, document: the loop in [compiler.md](compiler.md).

## What a gate will reject (the why is in skill 01)

- **A declaration is found through `DeclIndex`**, never by walking the Program and comparing a name
  (`tools/lint_decl_lookup.sh`). A question no map answers is a new map.
- **A type is a `*Ty`, never text.** Print it only where it leaves the compiler; read nothing back from
  a printed type (`tools/lint_type_text.sh`).
- **Each operand is resolved once** and its `*Ty` handed to every reader. A helper that takes the node
  and resolves it again is exponential on a chain (`test/api_test_chain_typing_linear.sh`).
- **Repeated work is measured.** `tools/work_budget.sh` holds the calls per token of the self-compile
  within ±1%, a saving included: update it in the same commit, with the reason.
- **A diagnostic starts with its code**, and a stage that cannot resolve something reports one rather
  than emitting a guess (`tools/lint_diag_codes.sh`).

`ASTNode` reuses generic fields per `NodeType`. The table above `struct ASTNode` in
[`src/parser.blz`](../../src/parser.blz) says what each one holds: update it when a field's role changes.
