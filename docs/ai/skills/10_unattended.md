# Unattended work — what an agent does when nobody is watching

Agents work on Blitz without a person at the keyboard: scheduled tasks start them on the
project's machine, and the owner reads **one report a day**.
It describes the maintainers' own machine, schedule and budget; a clone needs none of its schedules.
This file is the policy; [`.github/scripts/unattended.sh`](../../../.github/scripts/unattended.sh)
is the part of it a machine holds, and the merge train runs it on every unattended pull request,
so what this file says a pull request may not do, it cannot do by being labelled.

## The rule

> An unattended agent fixes a **bug or a debt that already has an issue**, in a **small** pull
> request that a **second agent reviewed**, and touches **nothing that sets the rules**.
> Everything else waits for the owner, who hears about it once a day.

## The four runs

| Run | When (local time) | Does |
|---|---|---|
| **worker** | every day 02:37 and 13:37 | takes issues from `unattended.sh pick` while the budget allows, fixes each in its own worktree, opens a PR labelled `unattended` |
| **reviewer** | every day 04:47 and 15:47 | reviews every open `unattended` PR whose head has no verdict, posts it, and runs `unattended.sh label` on an approval |
| **digest** | every day 16:53 | posts `unattended.sh digest` plus the quota as a comment on the pinned issue **Daily report** |
| **retro** | Sundays 10:23 | measures the week's way of working against this file and proposes changes to it (below) |

Each run starts with no memory of the others. What they share is GitHub: labels, PR comments
and the issue list. A run that finds another one still working (an issue already named by an
open PR, a PR whose head already has a verdict) leaves it alone. The runs go seven days a week
because the quota is weekly. The budget, not the calendar, decides how much each run does.

Every session asks the same question before it starts on an issue, whether a schedule started it
or the owner did: `unattended.sh claimed <N>` exits 1 and names the pull requests that already
name issue N. On 2026-11-22 an owner session started on #752 86 minutes after the worker had
opened #755 for it, and its #760 was closed as a duplicate.

## What the worker may take

`unattended.sh pick` lists them: open issues labelled `bug` or `debt`, minus those labelled
`needs-owner`, `research`, `enhancement`, `launch` or `swap:retires` (a defect of the lifetime checker
that is being replaced: no fix goes into it, #902), minus those an open pull request already names. Issues labelled **`priority`** come first, then bugs before debts, then the oldest first.
`priority` marks a defect whose program does the wrong thing silently: a soundness hole (an
accepted use-after-free, an accepted out-of-bounds or undefined read), a miscompile (wrong
output), a crash of the compiler on valid code, or a gate or workflow red on master. Whoever
files or triages an issue of that kind adds the label. The worker reads the first several and takes the
gravest one it can **finish inside the size limit** — a use-after-free the checker accepts before
a misleading message. An issue that turns out to need a design decision gets the label
`needs-owner` and a comment saying what the decision is, its options, and the one the worker
recommends. Then the worker moves on to the next issue.

At most **two issues per run**. One pull request per issue, unless two issues share their fix
(then one pull request with one commit per issue — [09_github.md](09_github.md)).

## What may land — admission

`unattended.sh admit <pr>` passes only when **all** of these hold. The merge train asks it again,
so a pull request that fails it waits outside the train, keeps its labels, and appears in the
digest with its reasons.

1. It is labelled `unattended` and not `needs-owner`.
2. Its description says `Fixes #N`, and every such issue is open and labelled `bug` or `debt`
   (none of the decision labels above).
3. It **wrote** at most **1 500 lines** (additions + deletions), not counting files marked
   `linguist-generated` in [`.gitattributes`](../../../.gitattributes), such as a regenerated
   `src/cert.json` or work profile. A generated file that is not marked counts toward the limit,
   so the error sends the pull request to the owner. It never lets more through.
4. It changes **no rule path**: `.github/`, `tools/hooks/`, `CLAUDE.md`, `.claude/`, this file, the lexer,
   the parser, `std/surface.txt` (the promised std surface) or `.gitattributes`. Syntax, the
   gates and the agents' own instructions are the owner's, however small the change.
5. The **reviewer approved this head**: its last verdict on the PR's current head commit is
   `<!-- unattended-review: approve <sha> -->`. Each push needs a new review.

The worker never labels `merge-ready`. The reviewer does it, through `unattended.sh label`, and
only after `admit` passes. Then the train gates the change like any other (`blz check`, the
cert, the emission record).

**What admission cannot prove:** that the reviewer was independent. Both agents act as the same
GitHub account, so the marker shows *that* a review happened on that head, not *who* did it.
The independence is procedural: a separate scheduled task with fresh context, which never saw
the worker's reasoning. The same limit applies to `Fix-shape: rule`, as CLAUDE.md says.

## The reviewer

The reviewer reads the diff and the issue, not the worker's summary. It checks the four
questions of CLAUDE.md against the code: is the problem the defect and not the symptom, does
the rule generalize to the next input of the same shape, does a test fail without the fix, does
the commit's verdict match what the code does. It runs the PR's own test files once. It posts
exactly one verdict comment: the findings, then the marker. A `request-changes` names what has
to change. The next worker run picks the PR up again (it is still open and names its issue)
before it takes anything new.

## A run the owner takes over

Admission holds only pull requests labelled `unattended`; the owner's own sessions label
`merge-ready` directly. A scheduled run the owner types into becomes one of those sessions from
that message on. It says so in its next reply, stops reviewing or picking, and labels nothing
`unattended`. It posts no review marker on a pull request it wrote, because that marker stands for
a second agent. This is how #764 went in on the first day: a reviewer run that the owner told to
fix two issues wrote a change to `unattended.sh`, then labelled it `merge-ready` with no review.

## The owner's channel

The **Daily report** issue (labelled `digest`, pinned) gets one comment per weekday, so the owner
gets one notification a day. It lists what merged, the merges that **skipped admission** and would have failed it unreviewed
(over the size limit, or a rule path changed, with no second agent's approval of the head), the **decisions waiting** (issues and PRs
labelled `needs-owner`, each with its options and a recommendation), unattended PRs that admission
refused and why, every workflow whose last run on master or on a release tag is red, and **for how long** (a red of a day or more is marked as a `priority` defect, and the digest run labels its issue `priority` or files one), and the bug/debt counts. The owner answers
in the issue or PR concerned. A decision that waits does not block anything else.

## The budget — the usage quota, spread over the week

The quota has two windows, a 5-hour one and a weekly one, each with its percent used and its
reset time (the app's `get_usage`). Every run reads it before it **starts** an item and asks the
script:

```bash
.github/scripts/unattended.sh budget <5h%> <week%> <week-resets-at> [--priority]
```

- The week is spent at an **even pace**: by the time a share of the week has passed, unattended
  work may have used that share of **85%** of the quota. The other 15% is kept for attended
  sessions, whatever happens.
- A **`priority`** item may spend **one day ahead** of the pace. One or two grave debts can use
  a whole day's compute; ordinary items wait for the pace to catch up.
- A new item starts only while the **5-hour window is below 60%**, so a run never starves an
  attended session. A run already working finishes its item and starts no other.

- **Peak hours.** On weekdays from 05:00 to 11:00 Pacific time the 5-hour window is spent faster
  (the weekly limits are unchanged). A run starts no item from 04:30 to 11:00 Pacific time, Monday
  to Friday: that leaves half an hour of margin. An item already running may finish. Pacific time
  has daylight saving and the schedule's local time does not, so a run checks the window as Pacific
  time (`TZ=America/Los_Angeles date '+%u %H%M'`). The run times above fall outside it.

A run that the budget stops says so in one line and ends. The digest shows the quota every day,
and the retro shows how evenly the week was spent.

## The machine — how much runs at once

Measured on the owner's machine (12 threads, 31 GB): `blz check` and `blz rebuild` run their
suites 12-way and need more than 6 GB (a 6 GB bound killed the gate; it passed at 14 GB). A
self-compile takes one core and 0.4 GB, a gcc link of the compiler one core and 0.9 GB.
`unattended.sh slots` derives the limits from `nproc` and `MemTotal`, and `unattended.sh run`
holds them:

| Job | Examples | At once | Bound |
|---|---|---|---|
| **heavy** | `blz check`, `blz rebuild`, `blz test` | 1, with nothing beside it | half the RAM (15 GB) |
| **light** | self-compile, gcc link, one test, `graph query` | half the cores (6) | 3 GB each |
| **writer agent** | a worker fixing an issue | half the light slots (3) | — |

```bash
.github/scripts/unattended.sh run heavy -- ./blitz.sh check
.github/scripts/unattended.sh run light -- build/blitzc run test/test_x.blz
```

A heavy job waits for the light jobs to end and the light jobs wait for it, so the machine is
never asked for two suites at once. A kernel OOM kill costs the whole run's progress, which is
why every job carries a bound. Agents that only read (review, triage, search) wait on the
network, not on the CPU, and are not limited. Each issue is fixed in its own worktree under
`.claude/worktrees/`, removed once its PR has merged or closed. The main checkout is never
switched or reset.

## A second lab — adversarial critics through opencode

For a PR that touches a checker's soundness (`src/lc_*.blz`, `src/lifetime_checker.blz`,
`src/verifier.blz`, `src/contract_verifier.blz`, the typechecker) or fixes a `priority` issue,
the reviewer also asks a model from **another lab** to attack the change:

```bash
.github/scripts/unattended.sh critic pr-<n> <brief.md> <critique.md> [openrouter/<model>]
```

The brief holds the issue, the diff and the claim to attack. The critic reads only that, in an
empty directory, with its output capped so a limited OpenRouter key does not refuse the call.
Spend is read back from opencode's own record and capped at **$1.50 a day and $5 a week** for
unattended critics. Over the cap the critic is not run, and the review says so. A critic's
counterexample is **run on the real compiler** before it counts as a finding: critics have
predicted mechanisms that were wrong when run. The default is Kimi K3.1 Pro; Grok
(`openrouter/~x-ai/grok-latest`) is the second cheap, independent choice. Gemini goes through
its own command line, not OpenRouter.

## The weekly retro — fixing the way of working

On Sundays the retro run measures the week instead of trusting it: commits, PRs, issues opened
and closed, admission refusals, review verdicts, PRs that the train dropped, red workflows, and
the quota spent per day and the critics' spend, OOM kills, and the transcripts of the week's
sessions (`~/.claude/projects/*blitz*`). Its findings go into
the Daily report issue. For each rule of this file the data contradicts, it opens a pull
request **labelled `needs-owner`** that changes this file or `unattended.sh`. Since it touches a
rule path, it is the owner's to merge. The loop improves itself only through changes the owner
reviews.

## What this does not do

- Design language features, change syntax, cut releases, or work issues labelled `research`.
- Push to master, merge, or label anything `merge-ready` without admission.
- Raise a benchmark threshold, skip a gate, or add an ignore marker to close an issue
  (CLAUDE.md Rule #8).
