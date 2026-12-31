---
paths:
  - "**/src/**"
  - "**/std/**"
  - "**/lib/**"
  - "**/tools/**"
  - "**/bin/**"
  - "**/blitz.sh"
---

# Golden Rule #8 — where each banned shape shipped, and what the gates check

The rule itself is in CLAUDE.md. This is its evidence, loaded on the paths the `commit-msg` hook gates.

| Banned shape | Where it shipped here |
|---|---|
| A fixed cap with a silent skip (`if n < CAP` … else drop the entry) | `5a6b44c` — closure call sites capped at 64 **program-wide**, iterator chains at 32. The instance id is burned into the emitted call name *before* the recording, so the 65th call site emitted `apply__clo64(...)` and its body was never generated: a 70-site file failed to LINK. Size the table from the input (`DEBT(lc-channel-scan-cap)` was closed by a one-pass pre-count) or use `Vec<T>`. |
| A hardcoded list of names/spellings where the property is DERIVABLE | `6863cf7` — analyses keyed on one call spelling, so L004 both missed a real arena leak (compiled and ran, no diagnostic) and fired falsely on correct code. `240ce3b` — the arena hoist hardcoded to three method names while thirteen stdlib methods are arena-first; derived from the signature once, then it **came back** as a hardcoded slot type, "the same defect the old three-name list caused, one type over". Read the property off the signature/AST. |
| Emitting something plausible when resolution FAILED | `c077ce7` — codegen fell through to the bare method name, so `h.v.push(7)` reached GCC as "implicit declaration of function 'push'", a symbol the author never wrote, reported against generated C. A stage that cannot resolve emits a **diagnostic with a code**, never a guess. |
| A declaration nothing implements | `bbb024f` — `print_int`/`print_float` kept an empty body AND were absent from `is_ffi_builtin`: the one combination that yields a real, empty C function. They typechecked, linked, and threw the argument away; seven benchmarks had been printing nothing. |
| Making the CHECK pass instead of the code right | Skipping a failing doc snippet, pinning known-wrong output in a golden, a test that prints `FAIL` and exits 0. `39.3d` found three real bugs behind goldens — including a transposed RFC 6455 GUID, meaning no WebSocket client could ever have completed a handshake. [`tools/doc_snippets.sh`](../../tools/doc_snippets.sh) has "deliberately no ignore marker" for exactly this reason; do not add one, anywhere. |

**Green is not the bar.** `blz check` proves the compiler still works — not that your rule generalizes, and not that emission is unchanged (that is [`tools/emit_compare.sh`](../../tools/emit_compare.sh), AGENT_WORKFLOW §4.2.1). A passing suite also cannot show that a check never *fires*; measure the other direction, as Phase 39.5 did by instrumenting the build to count the generic calls it FAILED to identify (0). **When a shortcut is genuinely unavoidable there are exactly two exits, and both are loud:** (a) `// DEBT(<slug>):` at the site **plus** an entry in [ROADMAP.md](../../docs/ai/ROADMAP.md) naming what closing it takes — `lint-docs` HARD-FAILS on a slug with no entry, so the limitation cannot go silent; or (b) stop and ask (AGENT_WORKFLOW §4.3). What is **not** an exit: burying it in prose ("conservative", "for now", "not supported") — invisible to grep and to every future reader, which is why `DEBT()` exists at all. Rules #6 and #7 are this same stance aimed at syntax and at scope: a second accepted spelling is the ad-hoc fix for a call that didn't work, and a warning-only v1 is the ad-hoc fix for an analysis that was hard.

**This rule is machine-enforced at two points, because a rule kept only in prose is kept only by whoever remembers it — and neither an agent nor a tired human remembers reliably.** (a) `blz lint-preamble` (inside `blz check`) HARD-FAILS on a **silent stub**: an empty-body `fn` in `std/` that is in neither `CodeGen_is_ffi_builtin` nor `lib/preamble*.h`, i.e. the `print_int` shape. (b) A **`commit-msg` hook** ([`tools/hooks/commit-msg`](../../tools/hooks/commit-msg), installed and self-tested by `blz check`) refuses any commit touching `src/ std/ lib/ tools/ bin/ blitz.sh` that has no explanation in its body or no verdict trailer, and prints the four questions instead of the commit:

```
Fix-shape: rule                      # the next input of this shape is handled
Fix-shape: patch DEBT(<slug>)        # deliberately narrow — and recorded
```

`patch` is a legitimate verdict, always. It costs a `// DEBT(<slug>)` marker at the site plus a ROADMAP entry naming what closing it takes — and the hook rejects a slug ROADMAP does not answer. That asymmetry is the whole mechanism: the honest narrow fix stays cheap and *visible*, while the silent one has nowhere to land. **The marker, the ROADMAP entry and the fix go in ONE commit.** The hook reads `ROADMAP.md` off the working tree, so a `patch` committed ahead of the entry that answers it is rejected — which is the right shape anyway: a narrow fix whose record lands separately is a narrow fix that can be merged without its record.

**What the two gates do NOT check is the verdict's truth.** The hook checks that a verdict is *present* and well-formed, and that a `patch`'s slug is answered in ROADMAP. Nothing anywhere decides whether `rule` is *earned* — `Fix-shape: rule` on a change that handles only the input in front of you passes every gate, silently. So the gates buy shape and traceability; the generalization claim is yours, and the one-sentence test above is the only thing that checks it. Two consequences worth stating, because both have already happened here: a reviewer must read the verdict as an author's claim rather than a machine's finding; and the author's own first draft is the likeliest place a false `rule` comes from — the gate that caught the ad-hoc `examples/*.blz` glob in `bf6d7b0` was the sentence, not the hook, which had accepted the narrower version without complaint. A history rewrite is the other blind spot: `commit-msg` runs on `commit` and `cherry-pick`, not on `filter-branch` or a rebase's amends, so a reworded series can carry any verdict at all.
