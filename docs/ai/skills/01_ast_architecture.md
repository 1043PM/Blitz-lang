# Skill: Blitz AST Architecture

**Goal:** Understand how to travel through the native Blitz compiler when adding a new syntactic feature (e.g. keywords, expressions, operators).<!-- INTENT -->
**Applies to:** adding native operators, control flows, data structures.<!-- NONE -->

## 1. Top-Down Lexing
File: `src/lexer.blz`<!-- NONE -->
- Add a new keyword as one more spelling in `Lexer_is_keyword`, in the arm of its first letter.<!-- INTENT --> A word becomes a keyword token when that table holds it.<!-- CLAIM(ast-keywords) -->
- Match a new operator in `Lexer_nextToken`, longest spelling first.<!-- INTENT --> Operators are matched there with lookahead.<!-- CLAIM(ast-operators) -->

## 2. AST Nodes
File: `src/parser.blz`<!-- NONE -->
- Append your feature's variant to the `NodeType` enum, and check what depends on the order before you move one.<!-- INTENT -->
- `ASTNode_new` takes a cleared node and writes its `type`, `lexeme`, `scope`, `children` and `line`.<!-- CLAIM(ast-node-new) --> Add a line there for a field with another default.<!-- INTENT -->
- Put a record that most nodes carry in `ASTNode`, and one that few carry in `struct ASTAnnex`, after you measure how many do.<!-- INTENT --> An annex record's accessor, such as `ASTNode_doc`, answers the default for a node with no annex.<!-- CLAIM(ast-annex) --> The annex exists because ten rarely set records, held in the node, were 128 of its 336 bytes, 41 MB of the self-compile's peak (2026-10-06).<!-- CLAIM(ast-m-annex) ref=https://github.com/1043PM/Blitz-lang/issues/2363 --> The node is not keyed into a table for them because a `HashMap` cannot be keyed by a node (2026-10-06).<!-- CLAIM(ast-m-nokey) ref=https://github.com/1043PM/Blitz-lang/issues/2363 --> Give a stand-in (`ASTNode_stand_in`) a copy of the annex of its written node, never a share.<!-- INTENT -->
- Implement `Parser_parseYourFeature(p: *Parser) -> *ASTNode`, open it with `Parser_enter(p, Construct.YourFeature)` and `defer Parser_leave(…)`, and give the construct its canonical form in `src/construct.blz` and `test/test_construct_forms.blz`.<!-- INTENT --> `tools/lint_construct_forms.sh` checks the canonical forms.<!-- CLAIM(ast-construct) -->
- Consume tokens with `Parser_expect`, `Parser_expectName` and `Parser_expected`.<!-- INTENT --> They build the report from what was expected and take no message.<!-- CLAIM(ast-expect) -->
- Start the message of a `Parser_error` of your own with its code.<!-- INTENT --> `tools/lint_diag_codes.sh` holds diagnostics to that.<!-- CLAIM(ast-diag-codes) -->
- Put a binary construct's parts in `left` and `right`, a type or predicate in `condition`, a block in `body` and `alt_body`, and a list in `children`.<!-- INTENT -->
- A field reads with `.` through a pointer as through a value, and `->` on a field is `E_ARROW`.<!-- CLAIM(ast-arrow) -->

## 3. Semantic Verification
File: `src/typechecker.blz`<!-- NONE -->
- Add the new `NodeType` to `TypeChecker_visit`, and check that the types under it fit their context.<!-- INTENT -->
- The type the checker resolves for a node is recorded on it (`node.value_ty`, through `TC_record_value_type`), and codegen reads that record.<!-- CLAIM(ast-record) -->
- Report through `TypeChecker_error(tc, msg, line)` or `TypeChecker_error_with_fix`, with a message that starts with its code.<!-- INTENT --> `TypeChecker_error` takes note of the error and returns, so checking goes on.<!-- CLAIM(ast-errors) -->

## 4. Code Generation
File: `src/codegen.blz`<!-- NONE -->
- Add the node to `CodeGen_visit_stmt` or `CodeGen_visit_expr`, and write C with `CodeGen_emit_line` or `CodeGen_emit`.<!-- INTENT -->
- Emit the C type of what the typechecker recorded, never one that C would infer.<!-- INTENT --> `Ty_c` in `src/ty.blz` prints a type for C.<!-- CLAIM(ast-ty-c) -->
- Report what a stage cannot resolve as a coded diagnostic, not as a guess (Golden Rule #8).<!-- INTENT -->
- Change `lib/preamble.h` with `codegen.blz` when the feature needs C runtime support.<!-- INTENT -->

## 5. Finding a declaration by name
File: `src/decl_index.blz`<!-- NONE -->
- **Do not walk the Program to find a declaration.**<!-- INTENT --> `tools/lint_decl_lookup.sh`, inside `blz check`, refuses the shapes of such a loop that it recognizes.<!-- CLAIM(ast-decl-lint) --> 41 functions each walked the Program by name, and one index took the self-compile from 1.93 s to 0.74 s (2026-10-02).<!-- CLAIM(ast-m-walks) ref=https://github.com/1043PM/Blitz-lang/issues/2363 -->
- Read your pass's index: `DeclIndex_for(tc)` in the typechecker, `CodeGen_decls(cg)` in codegen, `lc.decls` in the lifetime checker.<!-- INTENT -->
- For a question that no map answers, add a map to `DeclIndex` and fill it in the one walk of `DeclIndex_of`, not a new loop.<!-- INTENT --> `DeclIndex_first` keeps the first declaration of a name.<!-- CLAIM(ast-first) --> Fill a new map with the first match in program order, as each walk that it replaces returned, or the last where the walk kept the last.<!-- INTENT -->
- A compile may have read a part of `std/` ([src/README.md](../../../src/README.md)), so give a new table asked by name, or a new walk over declarations, its line in `tools/std_doors.tsv`, and call a `StdReach_*` function (`src/std_unread.blz`) where a left-out declaration could be the answer.<!-- INTENT --> `tools/lint_std_doors.py` asks a line for the walks and text-keyed tables that it recognizes.<!-- CLAIM(ast-std-doors) -->
- Within a scope use `Scope_lookup` or `Scope_local`, and for a set of names use one that hashes (`StringSet`, `NameSet`), not a scan.<!-- INTENT -->

## 6. Doing each piece of work once
- Compute a fact about a declaration once, and keep it on the pass that owns it.<!-- INTENT -->
- Walk with `ASTWalk` (`src/parser.blz`) in a pass that acts at a few kinds of node, and ask it for the kinds that the pass **acts on**.<!-- INTENT --> It stops where a pass that enters everything acts, in the same order.<!-- CLAIM(ast-walk) --> It exists because thirty passes that each met every node and every empty slot cost 6.5% of a compile of `bgrep` (2026-12-29).<!-- CLAIM(ast-m-walk) ref=https://github.com/1043PM/Blitz-lang/issues/2363 --> `tools/lint_ast_walks.py` holds a loop's kinds against the ones its walk was made with.<!-- CLAIM(ast-walk-lint) -->
- Set `kinds` to 0 on a copy of a node that gets other parts.<!-- INTENT -->
- **An expression that is not a closure literal keeps the type recorded on it** (`TC_keep_type`), and `TC_resolve_expr_type` answers with it outside an instance walk.<!-- CLAIM(ast-kept) --> What the answer is read off stays put as follows.<!-- NONE -->
  - *The names:* an initializer that names the binding it makes takes its types back (`TC_take_hidden_back`).<!-- CLAIM(ast-hidden) -->
  - *The enclosing function:* in an instance walk a node has one type per instance, and a kept one is not answered there.<!-- CLAIM(ast-instance) -->
  - *The slot:* `TC_check_slot_announced` reports a generic call whose recorded slot would make it another instance.<!-- CLAIM(ast-slot) --> The enclosing function's `allocs`, return and `with arena` are the same for each ask of a node, and a call reads its slot only where it takes its type arguments from it; that slot is announced before the call is checked.<!-- CLAIM(ast-same) -->
  - *The node itself:* `TC_take_type_back` names its three places: a constant, a `checked` form's target and a hidden name.<!-- CLAIM(ast-take-back) -->
- Take the type back in a new rule that writes on a node, or on a part of it, after `TC_record_value_type`.<!-- INTENT --> `tools/types_again.sh` works kept answers out again and tells one that differs.<!-- CLAIM(ast-types-again) -->
- Answer a question about a name by comparing bytes in place, not by building a string to compare.<!-- INTENT --> Joining a name for each pair of call and template put 2 M throwaway strings, 23 MB, in the compile arena (2026-10-06).<!-- CLAIM(ast-m-names) ref=https://github.com/1043PM/Blitz-lang/issues/2363 --> Walk a list where it lies, since copying the emitted calls out per ask made 293,000 empty lists, 9 MB (2026-10-06).<!-- CLAIM(ast-m-lists) ref=https://github.com/1043PM/Blitz-lang/issues/2363 -->
- Resolve each operand once and hand its `*Ty` to whatever reads it, because a helper that resolves it again doubles the cost per level of a chain.<!-- INTENT --> Two tests hold long chains to a time budget.<!-- CLAIM(ast-chains) --> Before one of them was written, a `b.next` chain cost exponential time in its length (2026-11-07).<!-- CLAIM(ast-m-chains) ref=https://github.com/1043PM/Blitz-lang/issues/2363 --> So write a long chain into a test of a new arm.<!-- INTENT -->
- Run a fixpoint over a summary per function, with a worklist over the reverse call edges, not over the AST.<!-- INTENT -->
- `tools/work_budget.sh` holds the calls that the self-compile makes per token it lexes to `tools/work_budget.txt`, within 1% either way.<!-- CLAIM(ast-budget) --> It is per token because an absolute count would soon have failed every pull request that added code, and the tolerance is 1% because 26 merges moved that ratio by under 0.05% and the repeated walks by 6.2% (2026-10-03).<!-- CLAIM(ast-m-budget) ref=https://github.com/1043PM/Blitz-lang/issues/2363 --> Under budget fails too, so that a saving is not left as room for the next regression.<!-- CLAIM(ast-budget-under) --> Splitting a function into helpers adds calls too, so say so in the commit body when that trips it.<!-- INTENT --> When new work is needed, run it with `--update` in the same commit and give the reason in the body.<!-- INTENT -->

## 7. A type is a `*Ty`
The compiler holds a type as a `*Ty` (`src/ty.blz`): a base, its argument types and its pointer depth.<!-- CLAIM(ast-ty) -->
- **Text is a print, never an input:** turn a type into text only where it leaves the compiler, and as the author writes it (`Ty_source`) where a person reads it.<!-- INTENT --> Print with `Ty_c` or `Ty_ident` into C, with `Ty_source` (`TC_ty_display` in the typechecker) for a reader, and with `Ty_canonical` for a key or a comparison.<!-- INTENT --> `tools/lint_type_text.sh`, inside `blz check`, fails on the ways of treating a type as text that it lists.<!-- CLAIM(ast-type-text) --> Do not read a printed type back: `startsWith("Result")` also matches a `ResultSet`, and a program may name a type `Result_set`.<!-- INTENT -->
- `tools/canon_probe.sh --zero` checks at each hooked type write that the canonical spelling parses back.<!-- CLAIM(ast-canon) -->
- Ask the tree (`t.base`, `t.args`, `t.ptrs`, `Ty_eq`, `Ty_is_result`), not a C name or a prefix of a string.<!-- INTENT -->
- Read a written type node with `TC_denotes`, or `Ty_of_written` without a typechecker, not from its lexeme, which holds no type arguments.<!-- INTENT --> `Ty_of_written` gives the type a node denotes.<!-- CLAIM(ast-written) -->
- Substitute a written type once, where it enters an instance (`TC_written_ty`), and keep a call's type arguments as a `Vec<*Ty>`.<!-- INTENT --> A second substitution rebinds a type that shares a parameter's name.<!-- CLAIM(ast-subst-twice) -->
- `TC_resolve_expr_type` answers null for a shape it does not model.<!-- CLAIM(ast-null) --> Do not record a stand-in type for unknown.<!-- INTENT --> Codegen reads an uppercase name with no recorded type, and that names no global const, as a type's name.<!-- CLAIM(ast-namespace) -->
- Build a new `Ty` with a constructor of `src/ty.blz` (`Ty_with_ptrs`, `Ty_without_args`) and do not write on one, because its readers share it.<!-- INTENT --> A write to a shared binding reaches each later reader, turning `Foo*` into `Foo**`.<!-- CLAIM(ast-shared) --> Parse text into a type with `Ty_parse` once per pass, not at each reader.<!-- INTENT --> Readers that parsed their own made 1.32 M parses, 107 MB of the compile arena (2026-10-06).<!-- CLAIM(ast-m-parses) ref=https://github.com/1043PM/Blitz-lang/issues/2363 -->

*When done: follow the Testing Bootstrap skill (`02_testing_bootstrap.md`) to re-sync `blitzc` and run the tests.*<!-- INTENT -->
