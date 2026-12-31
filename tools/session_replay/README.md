# session_replay — what agent sessions actually cost, and what a gate could reach

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

Two scripts that read this project's Claude Code transcripts
(`~/.claude/projects/*blitz*/*.jsonl`) and answer questions no amount of reading
the code will.

They exist because R41
states its kill criteria **in these numbers**, and a criterion nobody can re-run
is an assertion. Everything below is reproducible from a clean checkout.

## `replay.py` — where the tokens go

```bash
tools/session_replay/replay.py                     # every session
tools/session_replay/replay.py --split             # main tree vs worktrees
tools/session_replay/replay.py --since 2026-08-09  # after a change landed
```

Attributes every `tool_result` byte to the tool that produced it, then reports
the four metrics R41's criteria are written against — doc orientation,
targeted doc spans, `Read` re-reads, and code search — plus adoption counts for
the purpose-built verbs (`--def`, `--outline`, `--section`, `graph query body`).

**Baseline, 2026-08-09, 62 sessions / 2,111k tokens** (the state the criteria
were set against):

| metric | share |
|---|---|
| Read re-reads | 18.5% |
| doc orientation | 12.1% |
| all code search | 9.6% |
| — of which `bgrep` | 1.6% |
| targeted doc spans | 3.1% |

**Criteria to check against it:** doc orientation below **6%** within 20
post-change sessions, or `--outline` is not being reached for and the answer is
adoption rather than more tooling. Read re-reads below **15%**, or `graph query
body` is not the lever and splitting the large files is.

Worktree sessions are a genuinely separate population and were excluded from an
earlier reading by accident — which is how a hook came to be justified on
"readers the corpus does not contain" that the corpus did contain. `--split`
exists so that mistake is one flag away from being caught.

## `hook_replay.py` — would this gate ever fire?

```bash
tools/session_replay/hook_replay.py path/to/candidate-hook.py
tools/session_replay/hook_replay.py candidate.py --filter '^\s*head\b'
```

Feeds every historical Bash command to a candidate PreToolUse hook and reports
the fire rate, plus **the shape of everything that passed** — which is the part
that decides whether more parser work would help.

**Run this before building the hook.** Two were built here and both deleted:

| candidate | fire rate |
|---|---|
| `grep`/`rg` → `bgrep` | **0 / 626** |
| `head -30 X.md` → `bgrep --outline` | **5 / 425** |

Neither was a tuning miss. **Only ~6% of this project's Bash commands are
single, unpiped invocations** — the rest are multi-line scripts and pipelines,
and a hook can only safely rewrite a whole simple command (a `head` feeding a
pipe cannot become a JSON document at all). That is the ceiling, and no parser
reaches past it. `replay.py` prints the percentage at the end of its Bash
breakdown so you can check it for whatever traffic you are aiming at.

When the fire count does not justify a permanent gate, the alternative is not
nothing: over the same corpus, CLAUDE.md's prose rule produced 70 `bgrep`
invocations at 92% flag hygiene with no gate at all. Documentation is a
mechanism here, and a measured one.

## Caveats

- Tokens are estimated as **bytes / 4**, matching R39 and
  `benchmark/def_quality.sh`. The ratios the criteria use are stable under it;
  absolute counts are not exact.
- The transcript for the *current* session is written incrementally, so the
  session you are running from is under-counted.
- Only sessions under `~/.claude/projects/*blitz*/` are visible. Agents run
  elsewhere (`agy`, `hermes` in their own scratch dirs) are not in the corpus,
  and a claim about them is a claim about something unmeasured — the exact
  error worth not repeating.
