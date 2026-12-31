# Refactor Notes — decisions taken and not taken

> Audience: agents tempted to refactor code that has been deliberately left alone.
> Rule: before re-litigating any decision below, read the rationale. If the rationale no longer applies (new evidence, new tooling), update the entry — don't silently revert.

---

## Why `src/codegen.blz` is large (and the fragments split out of it)

**Status (2026-07-03):** **1809 SLOC** (2449 raw lines). The health check now counts source lines of **code** — blank lines, `//` comments, and inert `@doc(...)` blocks are excluded — so documentation no longer inflates the budget; codegen sits comfortably under the 2200 warn trigger (the ~640-line raw-vs-SLOC gap is the `@doc` migration, not logic). The 2200/2500 thresholds are unchanged; the carve history below happened at raw-line crossings. codegen.blz is carved into the **8 fragments** in the table below, yet the code keeps growing as features land. The most recent carve (**type-resolution helpers → `codegen_typeresolve.blz`**, −187) executed when the binop-type work pushed the host to ~2487, approaching the 2500 trigger. codegen.blz stays this size **intentionally** — the visitor orchestrator and its dispatch chain don't cleanly fragment (see "What was NOT extracted"). When it approaches 2500 again, scope the next carve-out with a *fresh* cohesion analysis — do NOT just move `visit_expr`/`visit_stmt`. (Next leaf candidates to evaluate at the next crossing: `CodeGen_emit_fstring_child_as_string` + the InterpolatedString arm as an "f-string emission" cluster, or the `?`/`??` lowering arms — both need a fresh single-caller check first.)

> ⚠️ Historical: the `./blitz.sh check` warning used to hardcode "Start designing codegen_function.blz split" even though `codegen_function.blz` already existed. **Fixed 2026-06-07** — the warning now says "scope a FRESH cohesion carve." Treat it as "codegen.blz is over budget again," and apply the fresh-cohesion-analysis rule, not a literal file name.

### What was extracted

| File | Lines | Cluster |
|------|-------|---------|
| [src/codegen_types.blz](../../src/codegen_types.blz) | ~225 | enum / struct / resource / union / machine type definition emission |
| [src/codegen_spawn.blz](../../src/codegen_spawn.blz) | ~225 | Phase 42 spawn-wrapper trampoline emission |
| [src/codegen_generics.blz](../../src/codegen_generics.blz) | ~600 | Generic monomorphization (15 fns: mangling, instantiation discovery, template emission) |
| [src/codegen_function.blz](../../src/codegen_function.blz) | ~395 | `CodeGen_emit_function` + `CodeGen_emit_machine` (extracted Phase J — codegen.blz had grown to 2253 from Phase I + J work, approaching the 2500 hard trigger documented below) |
| [src/codegen_match.blz](../../src/codegen_match.blz) | ~297 | `CodeGen_emit_match_pattern_test` + `CodeGen_visit_MatchStmt` (extracted Round 15 — codegen.blz crossed 2500 during the `allocs` work). This is a NARROWER carve-out than the `codegen_stmt.blz` split rejected below: only the match pair moves, NOT `visit_stmt`/`visit_block`. The match pair is its own cohesive cluster with a single external caller (`visit_stmt`), so it passes the cohesion test the full statement-dispatch split fails. |
| [src/codegen_function.blz](../../src/codegen_function.blz) (+~325) | ~758 | **Round 5:** the call/invocation-emission cluster (`CodeGen_flatten_name` + `CodeGen_emit_method_call` + `CodeGen_emit_pipeline` + `CodeGen_emit_call`) moved here from codegen.blz, which had grown to 2456 from the closures work. Cohesive ("how an invocation is emitted"), leaf emitters called from `visit_expr`/`visit_stmt`. codegen.blz dropped to ~2131. The closures/iterator lowering scratch (14 fields) was also grouped into a `ClosureState` sub-struct ([cg_registries.blz](../../src/cg_registries.blz)) to keep CodeGen's direct field count under the 42 health budget — same registry-extraction pattern as `GenericTemplateStore` etc. |
| [src/codegen_testblock.blz](../../src/codegen_testblock.blz) | ~208 | **2026-06-07:** the Round-16 native-test emission cluster (`CodeGen_emit_assert_intrinsic` + `CodeGen_emit_test_functions` + `CodeGen_emit_test_harness`) moved here from codegen.blz, which had grown to 2454 after Round 17 + Tier-1 work. Each fn has a single host caller (`visit_expr` / `visit`) and none is on the hot path, so the cluster lifts cleanly — same cohesion profile as `codegen_match.blz`. Pre-empts the A11 feature crossing 2500. codegen.blz dropped to ~2284. |
| [src/codegen_binop.blz](../../src/codegen_binop.blz) | ~177 | **2026-06-11:** `CodeGen_emit_binop` (binary-operator lowering: `.` flatten-vs-field, `->`, `?.` null-chains, `??` coalesce, arithmetic/logical/bitwise). codegen.blz hit the 2500 hard trigger when A4's derive proto pre-pass landed; this was the pre-scoped "next clean leaf" — one cohesive emitter, single caller (`visit_expr`'s BinaryOp arm), calls back only into shared emit/visit primitives. Host 2500 → 2347. |
| [src/codegen_typeresolve.blz](../../src/codegen_typeresolve.blz) | ~233 | **2026-06-12:** the static expression-type-resolution cluster (`CodeGen_zero_init_is_struct` + `CodeGen_resolve_expr_type` + `CodeGen_method_return_type` + `CodeGen_fn_return_type_str` + `CodeGen_expr_is_result`). The binop-type / assert-dispatch work (FnReturnRegistry pre-pass + UFCS return-type resolution) had pushed codegen.blz to ~2487, approaching 2500. Fresh cohesion analysis (not a `visit_*` move): each fn is a **leaf** — called by emit/visit code (and the codegen_binop/_match/_test fragments) but none calls back into `visit_expr`/`visit_stmt` — and `resolve_expr_type`↔`method_return_type` mutually recurse (high internal cohesion). Host 2487 → 2300. **2026-09-30:** the cluster no longer derives anything — `CodeGen_resolve_expr_type` reads the typechecker's record (R72) and `method_return_type` / `fn_return_type_str` / FnReturnRegistry are gone. |

These extractions met three criteria: (a) **high cohesion** within the cluster, (b) **low coupling** with the rest of codegen (single coordinator caller in `CodeGen_visit`), (c) **net positive readability** — an agent looking for "how is a generic instantiated?" now opens one focused 600-line file instead of scrolling 2800 lines.

### What was NOT extracted, and why

The remaining ~2360 lines in `codegen.blz` are dominated by three intertwined clusters:

| Hypothetical extraction | Lines saved | Why we didn't |
|-------------------------|-------------|---------------|
| `codegen_expr.blz` (visit_expr, emit_binop, emit_call, emit_method_call, emit_pipeline, flatten_name) | ~480 | `visit_expr` is the **central dispatch for every expression node**. Called from emit_function, visit_stmt, emit_machine, generic emission, spawn emission, codegen_types, … Extracting it forces every reader of "what happens when I emit X" to jump between files. The `Requires:` header would list ~15 symbols. Net: WORSE for readability. |
| `codegen_stmt.blz` (visit_stmt, visit_MatchStmt, visit_block) | ~410 | Same problem as above for statement dispatch. visit_stmt is called from emit_function and recurses into visit_expr / visit_block. Splitting fragments a tight loop. |
| ~~`codegen_function.blz` (emit_function + emit_machine)~~ | ~~~360~~ | ~~Defer until codegen.blz hits 2500+ or the pair grows past 500 lines.~~ **Extracted Phase J (2026-05-22)** — codegen.blz had grown to 2253 from Phase I (??/?./if const/f-strings) + Phase J (shorthand/destructure/spread). The 2500 trigger was projected to fire mid-Round 4 (pattern extensions). Doing the split early on a clean working tree avoided a stop-the-world refactor during feature work. The cluster came out at ~362 lines as documented. Host-fragment pattern reused from codegen_types/spawn/generics. |
| `codegen_visit.blz` (CodeGen_visit + CodeGen_generate) | ~450 | The orchestrator IS codegen.blz's reason to exist. Moving it leaves an empty shell. Bad split. |

### General principle the agent should apply

A **good split** has cohesion higher inside the cluster than across the boundary. Generics monomorphization passed (15 fns talking mostly to each other; one entry call from `CodeGen_visit`). Spawn passed (3 fns, single caller). Type definition emission passed (5 fns dispatched from one switch-arm in `CodeGen_visit`).

A **bad split** moves a hot dispatch function out of its callers. The codegen visitor chain is `visit → visit_stmt → visit_expr → emit_call → emit_method_call`. Each link is on the hot path of compiling every expression. Splitting them across 4 files multiplies the agent's context-switch cost without reducing complexity — the chain is unchanged, just spread out.

### When to revisit

Re-evaluate Options `codegen_expr.blz` / `codegen_stmt.blz` only if Blitz gains a real module system (interface declarations, named exports, etc.) that lets imports declare what they consume rather than rely on host-provided symbols. Until then they remain bad splits per the principle below.

### Parser splits — scoped 2026-06-05 (parser.blz crossed 1900)

**Status (2026-06-05):** parser.blz hit 2603 lines (L.2.6b channel work + Round-16 test parsing). The mechanical split below was scoped per the §46 mandate: cohesion analysis FIRST, then extract. Two fragments came out; the statement hot chain (`parseStatement → parseIfStmt → parseBlock → parseStatement`) and the shared leaf `parseTypeExpr` deliberately **stayed in the host** (same reasoning the codegen `visit_expr`/`visit_stmt` splits were rejected above).

| File | Lines | Cluster | Defines |
|------|-------|---------|---------|
| [src/parser_decl.blz](../../src/parser_decl.blz) | 525 | Type & state **definition** parsing (the parser mirror of `codegen_types.blz`) | `Parser_parseFields`, `Parser_parseStructBody`, `Parser_parseStructDef`, `Parser_parseResourceDef`, `Parser_parseUnionDef`, `Parser_parseEnumDef`, `Parser_parseMachineDef`, `Parser_parseCompose` |
| [src/parser_func.blz](../../src/parser_func.blz) | 532 | Callable / generic / protocol **definition** parsing | `Parser_parseFunctionBody`, `Parser_parseFunctionDef`, `Parser_parseTest`, `Parser_parseSpawn`, `Parser_parseGenericDef`, `Parser_parseProtocolDef`, `Parser_parseImplementDef` |

**Why these pass the cohesion test:** each cluster is dispatched from a single coordinator — `Parser_parseTopLevelCommand` routes every top-level keyword to exactly one of these functions (plus `parser_expr.blz` calls `Parser_parseSpawn` for the spawn primary). No moved function is on the statement hot path. Internal cohesion is high (`parseFunctionDef`/`parseGenericDef`/`parseSpawn` all funnel through `parseFunctionBody`; `parseStructDef`/`parseGenericDef` funnel through `parseStructBody`). External callers are top-level only — matching the codegen_types criterion ("5 fns dispatched from one switch-arm in CodeGen_visit").

**Requires (host symbols both fragments depend on — single TU merges them):** `struct Parser`, `struct ASTNode`, `enum NodeType` (+ its variants), `ASTNode_new`, `ASTNode_addChild`, `Parser_advance`/`_error`/`_check`/`_match`/`_consume`, `Parser_parseTypeExpr` (shared leaf, stays in host). `parser_decl` + `parser_func` also call `Parser_parseExpression` (from `parser_expr.blz`); `parser_func` additionally calls `Parser_parseStatement` (host hot chain) and `Parser_parseStructBody` (defined in `parser_decl`). All cross-fragment because Blitz merges every imported file into one translation unit — fragments carry NO imports and never import the host (avoids cycles).

**Consolidation done during the split:** parser.blz had carried TWO `Parser_parseStructDef` definitions (an inline one + a delegate to `parseStructBody`); Blitz codegen silently kept the first by name, so the second was dead-but-tolerated. The split collapsed them to ONE delegating definition in `parser_decl.blz`.

**What stayed in host (parser.blz, 1565 lines):** the Parser/ASTNode/NodeType infra, the **statement cluster** (`parseStatement` + `parseIfStmt`/`parseLoopStmt`/`parseWhileStmt`/`parseDeferStmt`/`parseWithArenaStmt`/`parseReturnStmt`/`parseMatchStmt`/`parseForStmt`/`parseVarDecl`/`parseDestructureDecl`/`parseAssignment` — the hot dispatch chain), the import cluster (`last_path_sep`/`resolve_import_path`/`parseImport`), the attribute/region decls (`parseLifetimeDef`/`parseAllowDecl`/`parseTraceDecl`/`parseDeriveAttr`), the top-level coordinator `parseTopLevelCommand`, and the shared leaf `parseTypeExpr`. These were NOT split because they are either the orchestrator (host's reason to exist) or on the per-statement hot path.

### TypeChecker splits — scoped 2026-06-05 (typechecker.blz crossed 1500)

**Status (2026-08-09): this file is now UNDER budget and the queue is empty.** The host had reached **2526 SLOC** — 68% over the 1500 health-warning trigger in `blitz.sh` — and none of the growth was in the table below: the whole call-site checking subsystem (E_ARITY / E_ARG_TYPE / E_UNUSED_RESULT / UFCS / pipeline / E_TARG_CTX) and the E_UNKNOWN_FN resolver landed after 2026-06-05. Five carve-outs in two commits took it to **1425 SLOC**. Every candidate this table ever scoped is extracted; the only cluster left with real mass is the match cluster, which is a documented **non**-candidate (below). If the host crosses 1500 again, the next carve needs fresh cohesion analysis — do not assume one is waiting here.

**Prior status (2026-06-05):** typechecker.blz hit **1631 lines**. The PRIMARY carve-out below (**`tc_effects.blz`**) was extracted (host → **1458 lines**; rebuild green, 166 native + 8 API tests). Precedents already split out of this file by field-count: [scope.blz](../../src/scope.blz) (Scope), [tc_registries.blz](../../src/tc_registries.blz) (6 registry structs), [tc_hints.blz](../../src/tc_hints.blz) (autofix hints), [error_collector.blz](../../src/error_collector.blz) (ErrorList) — all imported by the host. The carve-outs below are by *line-count* (same host-fragment mechanism as the parser/codegen splits), not new registry structs.

**What MUST stay in host (the hot chain + orchestration):** the `struct TypeChecker` infra (`TypeChecker_error`/`_error_with_fix`/`_new`), the **visitor hot chain** `check_expr ↔ visit ↔ visit_FunctionDef/visit_VariableDecl/visit_Assignment/visit_IfStmt/visit_ForStmt/visit_LoopStmt/visit_MatchStmt` (770-1498 — central dispatch for every node, same reason `visit_expr`/`visit_stmt` were NOT extracted from codegen), the `extract_globals` pre-pass (570-690, tied to `TypeChecker_new` registration setup), the orchestrator `check` (1627, calls extract_globals → check_clone_composition → visit), and the tiny scope/registry **delegator** one-liners (359-404: `enter_scope`/`exit_scope`/`add_struct`/`has_struct`/`add_enum`/`add_machine`/`add_union`/`add_union_variant`/`add_generic`/`generic_param_count` — each forwards to scope.blz/tc_registries.blz; too small + too hot to move).

**Leaf carve-out candidates** (each is called BY the hot chain but never calls back into it — the cohesion test the codegen `visit_expr`/`visit_stmt` splits fail):

| File | Lines | Range | Cluster | Defines | Inbound edges |
|------|-------|-------|---------|---------|---------------|
| **[`tc_effects.blz`](../../src/tc_effects.blz)** (✅ EXTRACTED) | 200 (was 182-358) | — | `performs`/`allow`/capability subsystem | `register_module`, `get_module_allow`, `register_effects`, `get_effects`, `has_effect`, `check_effect_subset`, `register_capability`, `glob_match`, `TC_register_grants`, `TC_check_call_grants`, `TC_grant_allows` | `extract_globals` (registration), `check_expr`, `visit_FunctionDef` |
| **[`tc_transit.blz`](../../src/tc_transit.blz)** (✅ EXTRACTED 2026-08-09) | 166 SLOC | — | **Type-argument validity** — the two judgments made on a written TYPE expression, sharing one recursive walk: L007 transit-safety and generic arity/registration | `lookup_typedef`, `is_stdlib_container`, `lookup_generic_struct`, `is_transit_safe`, `check_type_args` | `check_type_args` from `visit_FunctionDef` (2) + `visit_VariableDecl` (1); the other four are internal to the walk — measured, zero external references |
| `tc_clone.blz` | ~128 | 1499-1626 | K.4.x `@derive(Clone)` composition pass — **since grown into the general struct-definition-validation fragment** (A3 derive-composition + A5 field-default validation live there too) | `scope_has_clone`, `struct_scope`, `check_clone_composition`, … | `check` — single edge (now 3 pass calls) |
| **`tc_closure.blz`** (✅ EXTRACTED 2026-06-11) | 101 | — | L001-C closure-escape analysis. Carved when the host crossed 1500 again (A1b or-payload validation, +44 lines) — the queued next carve per this table. Host 1506 → 1426. | `clo_is_param`, `clo_declares`, `scan_closure_escape`, `check_closure_escape` | `check_expr` — single edge |
| **[`tc_call.blz`](../../src/tc_call.blz)** (✅ EXTRACTED 2026-08-09) | 542 SLOC | — | **Call-site validation** — does a call FIT its callee's signature: E_ARITY, E_ARG_TYPE, E_UNUSED_RESULT, UFCS receiver-slot resolution, pipeline injection slot, and the E_TARG_CTX/E_RESULT_CTX type-argument-context checks | `check_call_arity`, `check_arg_types`, `check_ufcs_arity`, `check_ufcs_arg_types`, `check_unused_result`, `check_pipeline_arg_types`, `check_bare_generic_call`, `check_bare_result_ctor`, `check_print_arg`, `check_struct_literal_fields`, `can_deduce_targs`, + 25 helpers | `check_expr` (11 call sites), `visit` (1, for `check_unused_result`) — never calls back into the hot chain |
| **[`tc_unknown_fn.blz`](../../src/tc_unknown_fn.blz)** (✅ EXTRACTED 2026-08-09) | 151 SLOC | — | **Callee resolution failure** — the complement of `tc_call`: does the name exist at all (E_UNKNOWN_FN), reversing each codegen synthesis rule against its registry, + the bounded-Levenshtein spelling hint | `check_unknown_fn`, `is_synthesized_callee`, `matches_generic_mangling`, `generic_index_for_call`, `is_helper_owner`, `is_type_helper`, `nearest_fn_name`, `edit_distance`, `starts_with`, `ends_with` | `check_expr` (2) — never calls back |
| **[`tc_cnames.blz`](../../src/tc_cnames.blz)** (✅ EXTRACTED 2026-08-09) | 116 SLOC | — | **C identifier collision** — a Blitz decl name is emitted into C verbatim, so a name C already claims breaks the build: T045 reserved words + T046 preamble exports | `is_c_reserved`, `is_preamble_name`, `check_c_name`, `check_c_names_deep` | `check_c_names_deep` from `visit`; `check_c_name` from the decl visitors. The deep walk recurses into itself, never into `visit` |
| **[`tc_doc.blz`](../../src/tc_doc.blz)** (✅ EXTRACTED 2026-08-09) | 131 SLOC | — | **`@doc` `@`-ref validation** (E_DOC_DANGLING_REF) — checks that a reference ADDRESSES something real; the prose itself stays unverified by design | `TC_doc_match_at`, `TC_doc_validate_field_ref`, `check_doc_refs` | `check` — single edge |

**NOT a candidate — the match cluster** (`register_struct_pat_bindings` / `check_match_exhaustive` / `visit_MatchStmt`, ~236 SLOC): measured 2026-08-09, it calls `check_expr`, `visit` and `visit_MatchStmt` back. That is the hot dispatch chain, so extracting it fails the same cohesion test that kept `visit_expr`/`visit_stmt` in codegen. Do not re-propose it on size alone.

**Sequence:** `tc_effects.blz` (2026-06-05) → `tc_closure.blz` (2026-06-11) → **`tc_call.blz` + `tc_unknown_fn.blz`** (2026-08-09, 2526 → 1835) → **`tc_transit.blz` + `tc_cnames.blz` + `tc_doc.blz`** (2026-08-09, 1835 → **1425**, trigger cleared). `tc_call`/`tc_unknown_fn` were deliberately two files rather than one, because "does this call fit its callee" and "does the callee exist" are two questions with two diagnostics; merging them would have produced a 693-SLOC file named after neither.

**Verification for a relocation carve — `blz rebuild` is necessary but NOT sufficient.** Green tests prove the compiler still works, not that its output is unchanged. Run `tools/emit_compare.sh <pre-carve binary> build/blitzc` (save `build/blitzc` BEFORE editing — that copy is the only "old" side you get without a worktree build). Both 2026-08-09 commits reported **0 EMIT and 0 DIAG/RC differences** over the whole corpus (267 identical emissions; 180 then 183 identical diagnostics — the count rises because each new fragment is itself a corpus input that fails identically on both sides, fragments not being standalone-compilable). `--self-test` confirmed the comparator was non-vacuous both times.

**A carve can break tooling that pins the host's PATH, and the tests will not tell you.** `blz lint-preamble` hardcoded `src/typechecker.blz` as the home of the T046 reject list; when `is_preamble_name` moved to `tc_cnames.blz` the lint did not fail with "file moved" — it reported that **every** preamble type had fallen out of the reject list, which reads exactly like real drift. It now derives the location by grepping `src/*.blz` for the two guard-helper definitions and hard-fails only if neither exists anywhere. Before carving, `grep -n '<host>\.blz' blitz.sh tools/*.sh` and check each hit: a path used to *measure* the host (SLOC, struct-field budget) stays correct, a path used to *find a symbol* does not.

**Requires (host symbols every fragment depends on — single TU merges them):** `struct TypeChecker` + its fields, `TypeChecker_error`/`_error_with_fix`, the tc_registries.blz types/lookups, `String.*`. `tc_transit` additionally references `struct ASTNode`/`enum NodeType` + `StringSet` (the `visited` set) + `generic_param_count`; `tc_clone` + `tc_closure` reference `struct ASTNode`/`enum NodeType`. `tc_call` + `tc_unknown_fn` reach further than the earlier fragments — beyond the host they pull `TC_resolve_expr_type`/`TC_types_assignable`/`TC_strip_ptr`/`TC_struct_lacks_field` from `tc_typeresolve.blz`, `TC_check_generic_call`/`TC_subst_type_params` from `tc_generic_call.blz`, and `TCHint_arg_type`/`TCHint_unknown_fn` from `tc_hints.blz`; each file's own header carries the per-provider breakdown, and `tc_call` depends on `tc_unknown_fn`'s `TC_generic_index_for_call` (a fragment-to-fragment edge, fine in a single TU). These edges used to be implicit: every imported file was merged into one program-wide scope, so a fragment carried NO imports and leaned on its host's. Since R66 a file sees the prelude and its OWN imports only, so each fragment imports what it names — its host and the sibling fragments above included — and the cycle a fragment-imports-host edge makes is absorbed by the parser's one-parse-per-canonical-path rule. The import list is now the machine-checked form of this paragraph.

---

## Why a generic's consumer must import the file that declares it

**Status:** verified Phase H.60.1; `Vec` itself is in the prelude since R66.

The parser disambiguates `<` as generic-args vs less-than by the file's own `GenericScope` (`Parser_generic_callee`): the generics that file declares plus those of every file it imports, matched by WHOLE name (or `S_member` of a visible generic struct `S`), and only when the tokens ahead read as type arguments followed by `(` or `{`. A file's parse is therefore a function of the file and its imports — a `generic fn first<T>` elsewhere in the program no longer turns `first_tomb < 0` in `std/hashmap.blz` into a type-argument list. (The prelude is parsed ahead of every file's own declarations, which is why `Vec<Foo>` never needs the line.)

This is **expected behavior**, not a bug. Documented in V07 §9. Symptom when forgotten: **`E_NOT_IMPORTED`** naming the generic — a generic the program declares but the file does not import is still parsed as the call it was written as when the list carries its declared parameter count, so the diagnostic names the missing import.

---

## Shared error registry lives in src/error_collector.blz

**Status:** verified Phase 60.4.

Both Parser and TypeChecker collected `(message, line)` pairs in flat `error_*` fields, with TypeChecker adding 5 more fields for autofix metadata. Two near-identical patterns were extracted to [src/error_collector.blz](../../src/error_collector.blz) as a single `ErrorList` struct with two helpers:

- `ErrorList_add(arena, e, msg, line)` — basic error (Parser)
- `ErrorList_add_with_fix(arena, e, msg, line, action, fline, old, new, expl)` — error + autofix (TypeChecker)

Result: Parser 13 → 10 fields, TypeChecker 26 → 18 fields. The fix_* slots are always allocated; non-fix entries store empty strings — small wasted space (cap × 5 string slots) for big DRY win.

**When to revisit:** if a new error producer (verifier, lifetime checker) starts collecting structured errors, reuse `ErrorList` rather than rolling fresh fields.

---

## CodeGen sub-registries live in src/cg_registries.blz

**Status:** verified Phase 60.4.

Mirrors the TypeChecker extraction below. The CodeGen struct held 38 flat fields; six logical registries were extracted to [src/cg_registries.blz](../../src/cg_registries.blz) as their own structs:

- `VarRegistry` — UFCS variable name → type dictionary
- `InvariantRegistry` — struct names with `invariant` blocks + their AST nodes
- `GenericTemplateStore` — declared `generic struct/fn` templates
- `InstantiationSet` — pending monomorphization queue
- `SubstitutionContext` — active type-parameter substitutions during emission
- `EmittedGenericsSet` — dedup of already-emitted mangled instantiations

Result: CodeGen 38 → 22 fields, codegen.blz 2047 → 1978 lines. Each registry is self-contained with `_new`/`_add`/`_lookup` helpers, all using grow-on-overflow from day 1. Side benefit: fixed a silent-overflow bug in `SubstitutionContext` (previously fixed 8-slot alloc with no cap check).

**When to revisit:** if a future codegen phase introduces new registry-shaped state (e.g., a function-body cache for Phase G deploy), follow the same pattern.

---

## TypeChecker sub-registries live in src/tc_registries.blz

**Status:** verified Phase 60.4.

The TypeChecker struct previously held 52 flat fields — six separate logical registries (`structs`, `machines`, `enums`, `unions`, `union_variants`, `effects`, `modules`, `capabilities`, `generics`) interleaved as `(*ptr, count, cap)` triples. Phases 28-60 each added 3-5 fields without a budget. Result: every reader paid the cumulative cost of all prior phases.

**Refactor:** extract each logical registry to [src/tc_registries.blz](../../src/tc_registries.blz) as its own struct with `_new`/`_add`/`_lookup` helpers. The TypeChecker now holds **26 fields** (50% drop), each registry is ~30 lines in one place, and adding a new registry costs three lines on the parent struct, not a 5-field block.

**Pattern for new registries:** copy the StringSet shape — define struct, add `Arena_alloc<Foo>` macro to [lib/preamble.h](../../lib/preamble.h), provide `_new(arena, cap) -> *Foo` and `_add` with grow-on-overflow from day 1. Never inline-add into a TypeChecker field.

**When to revisit:** if a new phase needs to add a 7th registry that doesn't fit any existing one, follow the same pattern. The TypeChecker struct should not regrow — the budget in [AGENT_WORKFLOW.md §1.5](AGENT_WORKFLOW.md) protects this.

---

## Helper before inline-add — the silent-drop lesson

**Status:** verified Phase 60.4.

When a registry needs `if count < cap { arr[count] = x; count++ }`, **always** extract a `Foo_add` helper. Inline copies of this pattern accumulate across phases and rot independently.

Concrete failure: Phases 28-60 added 4 inline-add sites in `TypeChecker_extract_globals` (enum, machine, union, union_variant). Two used `if count < cap` (silent drop past cap=16); two used `if count == cap` + grow. The inconsistency hid a silent-drop bug for >1 year — files with >16 enums or machines silently lost registrations, with no test catching it. Fixed by extracting `TypeChecker_add_enum`, `_add_machine`, `_add_union`, `_add_union_variant` (all using grow-on-overflow).

**Rule:** any new registry must use a helper from day 1. Reviewer should reject inline doubling-grow patterns in PRs that introduce a new registry. The helper is ~6 lines; the bug it prevents is invisible for a year.

**When to revisit:** when a new failure mode shows the rule itself was incomplete (e.g., growth strategy other than doubling). Until then, trust the rule.

---

## A shared AST-traversal primitive — MEASURED, and NOT built

**Status:** decided 2026-08-10, with numbers. Revisit only against the numbers,
not against the intuition — the intuition is right about the duplication and
wrong about what fixing it would buy.

**The duplication is real.** 28 functions across 8 files hand-recurse over the
same shape — the five child slots (`left`, `right`, `condition`, `body`,
`alt_body`) plus a `children` loop — totalling ~243 lines of pure traversal
scaffolding (128 slot-recursion lines, 115 children-loop headers). Adding a slot
to `ASTNode` means editing 28 places, and missing one produces a hole that is
indistinguishable from correctness. That is not hypothetical: `alt_body` appears
in only 7 files' recursion, and `alt_body` is where a function's `ensure` chain
and a struct's `invariant` chain live — both were checked by nothing.

**But it would not have prevented the bug class it looks like it prevents.**
Five such holes were found in one window; a "recurse into unconsumed slots by
default" convention scores:

| hole | prevented? |
|---|---|
| `ensure` unchecked (`alt_body` of FunctionDef) | yes |
| `match` guard unchecked (`right` of a case) | probably |
| struct `invariant` unchecked | **touched, but WRONGLY** — the predicate names bare fields, so a blind visit reports every one as undeclared. The early return existed *because* of this |
| closure arg through a UFCS receiver | no — the walker recursed correctly; its node-KIND predicate was wrong |
| an error inside an f-string not failing the build | no — error propagation, not traversal |

Two of five, one of them wrongly. The remedy fights scope-sensitive positions
head-on: `invariant` needs the struct's fields in scope before its predicate can
be read, and `ensure` needs `result`. The silent skips were not laziness — they
were that tension, resolved badly. An abstraction that recurses by default has
to grow an exception mechanism for exactly those, which is the same asymmetry one
layer down.

**What actually closes the class is behavioural, and already exists**:
[`tools/lint_check_coverage.sh`](../../tools/lint_check_coverage.sh) puts the
same trivially-wrong program in every position and requires each to reject it.
It caught all five, and it is proven non-vacuous against the compilers from
before each fix.

**So the remaining case for the abstraction is edit cost alone** — ~243 lines,
paid only when `ASTNode` gains a slot, which is rare. Against that: 28 functions
on the hot path of every compile, where the gate is emission equivalence rather
than a passing suite. That trade does not clear the bar today.

**When to revisit:** if `ASTNode` gains slots more than about once a phase, or if
a new hole is found in a *generic* walker's recursion rather than in a specific
handler's decision not to visit. The second is the discriminator — it would mean
the duplication is now causing the bugs, which today it is not.

---

## Why doubling-grow helpers were split across three files — SUPERSEDED

**Status:** superseded. The helpers are gone; the compiler's growable arrays are
`Vec<T>`, and `src/grow.blz` is deleted. Recorded because the REASONING still
applies to the next helper someone wants to extract.

Blitz forbids import cycles, so a helper taking `*T` cannot live in a utility
module that imports `T`'s home. That forced a 3-way split: `grow_node_array`
next to `ASTNode` (parser.blz), `grow_symbol_array` next to `Symbol`
(scope.blz), and only the dependency-free `grow_string_array` /
`grow_int_array` in a shared `src/grow.blz`.

The rule is unchanged — co-locate a helper with the type it operates on, never
put a "utility file" between a type and its helper. What changed is that a
GENERIC container dissolves the problem instead of arranging around it: `Vec<T>`
names no concrete type, so it needs no home next to one. Before splitting a
helper three ways, check whether the thing you actually want is a generic.

---

## Footer

When adding an entry: keep it under 30 lines. State the decision, the rationale, the trigger to revisit. Delete entries when the rationale becomes obsolete — this file is current state, not history.
