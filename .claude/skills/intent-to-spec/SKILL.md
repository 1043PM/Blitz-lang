---
name: intent-to-spec
description: Turn a vision, design or experiment request about Blitz into a stated hypothesis with the measurement that decides it, before planning — so the work answers the owner's question and not a neighbouring one. Use when the owner asks to build-and-measure an idea, proposes a design direction, asks "what is best for Blitz", or says that the work answered another question than theirs. Also governs how a decision is put to the owner and how the work is reported back. NOT for a bug brief that already carries a reproducer, the rule and its acceptance gates — those are already a spec; just execute them.
---

# From intent to a decidable spec

Three things, each from a failure that actually happened in this repo. Nothing
here adds an approval step to ordinary work: the owner delegates, and that
stays the default.

## 1. Restate the intent as a hypothesis, and name what decides it

Before planning, write back — in the owner's terms, two or three lines:

```
Your hypothesis: <what the owner believes is true or worth having>
What decides it: <the measurement or observable behaviour, and the threshold
                  that would make it a yes or a no>
What I will build to get that number: <one line>
```

Then check your plan against it: **does the plan measure THIS hypothesis, or a
different one you find more natural?** A precondition of your own ("first the
N-curve must pass") is a different question unless you can show the owner's
hypothesis depends on it.

*Why:* Fleet. The request was to build and measure agent-to-agent information
flow. Three answers in a row cited the N-curve build gate (V11 §8) — a real
gate, but it asks whether parallelism scales, a different hypothesis. The fix
was to restate the question that was asked and build that.

Send the restatement as part of the reply and continue unless the owner's
words admit two hypotheses that would lead to different builds — only then
stop for a yes. A threshold the owner did not give is yours to propose, from a
baseline you measured, never a number written before measuring.

## 2. A decision is put to the owner pre-digested, in plain language

Find the facts yourself — `blz graph query`, `bgrep --def`, a probe program —
directly, not through a subagent (a `callers` query is ~120 tokens; an agent
costs thousands). Never ask the owner about compiler internals.

What reaches the owner is a decision, not a survey:

- **Recommended option first**, with the one reason it is right for Blitz —
  "the best, not the easiest", which means checking it against the Golden
  Rules (#6 one spelling, #7 complete not lean, #8 the rule not the instance).
- At most one or two alternatives, each with what it costs.
- Plain words. If a term needs the compiler to understand it, translate it.
- Use `AskUserQuestion` when the answer changes what you do next.

## 3. Report back in plain words, with numbers or an honest gap

When the work ends:

- **One paragraph "in simple words": what was wrong, what changed.** Give it
  without being asked.
- **Every performance or cost claim carries a measured number.** "Runtime cost
  was not measured" is not an ending (#66): measure it,
  and if it truly cannot be measured here, say why and open an issue for it.
- **A finding you did not fix is an issue, not prose** (see
  `docs/ai/skills/09_github.md`). "Later == never."
