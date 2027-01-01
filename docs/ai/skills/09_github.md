# GitHub — what the repository owns, what GitHub projects, and what you do about each

The repository is the source of truth. GitHub carries three kinds of thing, and the rule for
each is different:

| Kind | Examples | Who writes it | What you do |
|---|---|---|---|
| **Projection** of something in the repo | `debt` issues, the `blitz-checkpoint` tag, releases | a workflow, from the repo | change the repo; never edit the projection |
| **Work to be done** | bugs, launch steps, research follow-ups | you, with `gh issue create` | file it, reference it, close it with the commit that fixes it |
| **Guardrail** | rulesets, required CI check, issue forms, PR template | the owner | work inside it; never route around it |

Everything below is one of those three.

## Issues are where out-of-scope work goes — not prose

When you find a defect you are not fixing in this change — a front-end gap, a GCC escape, a
stale doc — **open an issue**. Do not bury it in `ROADMAP.md`, a research note or a commit body as
"filed as a task": prose is invisible to the next session's search and to the board.

```bash
gh issue create --title "A main local named argc reaches GCC" \
  --label bug,area:codegen --body-file repro.md
```

The body is a **reproduction on current master** (a worktree may branch from an older base —
re-run it on master first), the full diagnostic or GCC text, and the rule the fix should
implement, not a list of instances. An agent tripping on a foreign-language prior is an
**AI trip report** (`--label ai-trip`, or the form of that name): what was written, what it
meant, what the compiler said, which prior. Its fix is the diagnostic, never a second syntax
(Golden Rule #6).

Labels: one `area:*` (`lexer-parser`, `typechecker`, `codegen`, `verifier`, `std`, `runtime`,
`tooling`, `docs`) plus a kind (`bug`, `ai-trip`, `research`, `measurement`, `launch`,
`interaction-gap`). Every open issue lands on the **Blitz roadmap** board automatically.

Close an issue by naming it in the commit or PR that fixes it (`Fixes #14`), so the closing
commit is on the issue. In a pull request's description the closing lines are its final
paragraph, and a keyword is never negated: GitHub closes `#14` on "does not fix #14" all the
same — write `Refs #14` ("The description" below).

**An issue you close leaves the manifests in the same pull request.** A row of
`tools/l015_soundness.known`, `tools/lc_model*.known`
or a grid's `.known` list excuses a defect by the *open* issue that
owns it, and the issue closes on landing, after every check has run. So `blz check` (the
branch's commit messages) and the merge train (the descriptions too, and GitHub's own list of
what each pull request closes) treat the issues a change closes as closed already:
[`tools/closing_issues.py`](../../../tools/closing_issues.py) fails on a row that still waits
on one. Take the row off, or name the open issue that owns it now. A new tracked file, of any
name, that is neither code nor prose and names an issue in a row fails it too, until the tool
says which of its rows wait on an open one.

## `debt` issues are generated — never edit, close or open one

`.github/scripts/debt_sync.sh` runs on every push to master and makes the `debt` issues match
the `DEBT(<slug>):` markers — the colon form, anywhere in a tracked file outside `docs/` that is
not Markdown ([`tools/debt_markers.sh`](../../../tools/debt_markers.sh) is the definition):

- a marker with no issue → it opens one; a marker whose issue is closed → it reopens it
- no marker left → it closes the issue, naming the commit
- the body (sites, marker text, ROADMAP line) is rewritten every run

So **the marker is the debt.** To open one, add the marker and its ROADMAP entry (Golden
Rule #8's `patch` verdict). To close one, fix it and delete every marker and the entry under
"## Open debts": `lint-docs` fails on a marker with no open entry and on an open entry no marker
answers — a docs mention is never a marker, so an entry cannot answer itself. Closing the issue by
hand does nothing lasting — the next push reopens it. Discussion goes in comments, which the
sync never touches.

## Pull requests

- The template asks Golden Rule #8's four questions. Answer them; the `commit-msg` hook
  asks the same of every commit touching `src/ std/ lib/ tools/ bin/ blitz.sh`, and the
  description is checked for them too ("The description" below).
- A change that **decreases the compiler's certificate** (`src/cert.json`: a clause removed or
  changed, a proof that fell to a runtime check, a widened effect set — `blz cert diff`'s kinds)
  declares it with a trailer naming the item, at column 0 like `Fix-shape:`, in the commit that
  makes it — `Cert-decrease: fn:Vec_push` — or `blz check` refuses the tree
  ([CLI.md](../CLI.md), `cert`). Regenerate the certificate with `tools/src_cert.sh` after a
  change to `src/` or `std/` that moves it.
- **To land a pull request, label it `merge-ready`.** Do not press the merge button, and do
  not push to master: the merge train below is the only path onto master, for sessions,
  agents and the owner alike.

  ```bash
  gh pr edit 123 --add-label merge-ready
  ```

- **A pull request has no gate run of its own** (its one check is the description's,
  below). One would test the branch against whatever
  master it last saw, and every merge ahead of it makes that verdict stale — a full gate
  spent on an answer nobody can use. The tree is judged once, by the merge train, when it
  is about to land. Before you label, the evidence is your own `./blitz.sh check` in the
  branch's checkout; paste its last lines into the pull request. To run the gate on a
  branch by hand: `gh workflow run ci.yml --ref <branch>`.
- Merged branches are deleted automatically.
- **A review that sends a pull request back says so on the pull request**: a comment whose
  first line starts `Review: changes requested`, followed by what has to change. A rejection
  made only in a side channel (a message to the author's session) leaves no record, and the
  loop ledger below can count only what the pull request carries.
- **A reviewer tries to break each claim with a program.** The description's claims are the
  list: its rule, each `Limit:` line, each "never" and "cannot". How, and what it found:
  [11_class_hunt.md](11_class_hunt.md), "The review side". For a change to the lifetime model,
  the builds, the truth and the mutants are `tools/review_kit.py`:
  [12_review_by_execution.md](12_review_by_execution.md).

### The description — checked, on the pull request and in the train

[`tools/lint_pr_body.py`](../../../tools/lint_pr_body.py) judges the description against the
shape [`.github/pull_request_template.md`](../../../.github/pull_request_template.md) gives.
A pull request touching `src/ std/ lib/ tools/ bin/ blitz.sh` (the `commit-msg` hook's own
list, asked of the hook) needs a section for each of:

| Piece | A title naming it contains | And |
|---|---|---|
| the defect | defect, problem, bug, "what was wrong" | text |
| the rule | rule | text — one sentence, which the reviewer judges |
| where it would be wrong | wrong | text |
| both directions, measured | measur…, "both directions" | a number |
| the costs | cost | a number |

and a `Fix-shape: rule` / `Fix-shape: patch DEBT(<slug>)` line, judged by the hook against
the ROADMAP of the pull request's own tree. A verdict is a line that is one — bare or as one
code span, after a list marker or a bold question — and every verdict stated is judged, not
only the last; a verdict mentioned inside a sentence is not one. Any other pull request needs
80 characters saying what changed.

**Limits.** The same pull requests give each limit a verdict. A limit is what the change leaves
out, or what it says cannot happen. Each is one line, anywhere in the description outside fenced
code, in one of these forms and no other (emphasis, case, the kind of dash and a last period are
not judged):

```
Limits: none
Limit: proven by <where> — <the limit>
Limit: choice, costs <cost> — <the limit>
Limit: not achieved yet — <the limit>
```

`<where>` holds an issue (`#N`), a research note (`R<NN>`), a URL or a path, where a reader finds
the proof: two programs the rule cannot tell apart, or a lower bound. `<cost>` holds a number.
Anything else is `not achieved yet`, however sure its author is. The check reads the form and
no more: that "none" is true, that a proof proves its limit, and that no limit is left in prose
are the reviewer's. It looks for no word like "cannot", because no list of words tells a limit
from ordinary text. Every code pull request answers, not only a verifier's: rules of soundness
live in the typechecker, `std/` and `tools/` too, and no file lists a verifier's paths. A
verdict here does not replace `DEBT(<slug>)`: a narrowness the code keeps on purpose still needs
its marker and its ROADMAP entry.

**A description opened before the limits were asked for is not asked for them.** What decides is
the master its branch started from: the check reads the template at the merge base, and asks
when that template does. Such a pull request lands as it would have. Once its branch merges a
master that asks, it is asked too.

**Closing lines.** Every pull request keeps its closing lines in the final paragraph — trailer
lines, `Refs #N` lines and the `🤖 Generated with` line after it do not count — and never
negates one ("does not fix #N"; the additive "not only fixes #N" is no negation). A negation
is `not`, `never`, `no`, `nor`, `without`, `cannot` or an `n't` word within two words before
the keyword, looked for in the **200 bytes** before it on its line: a word longer than that
between the two hides the negation, so keep the sentence plain. The forms
judged are every form GitHub closes on: a keyword (`fix`, `fixes`, `fixed`, `close`, `closes`,
`closed`, `resolve`, `resolves`, `resolved`, any case, an optional colon) followed by `#N`,
`GH-N`, `owner/repo#N`, an issue's URL (`https://github.com/owner/repo/issues/N`) or a markdown
link to that URL. In a commit message, each that is an issue of this repository, in any of
these forms, needs its `Escape:` line; and every `Escape:` line names a gate that its own commit
changes, whether or not the commit closes the issue. They are read off
the raw text, **inline code, code blocks and HTML comments included**: GitHub does not document
that it skips them, and a keyword this check could not see would close an issue by accident.
To name a keyword without closing, break it (`Fix-shape`, `Refs #N`, `#N` with no digits).

**Matching rule.** A section is a markdown heading (at most three spaces in), or a bold
question opening a line (`**What is the problem?** …`, the previous template's form), and runs
to the next heading of its level or higher. It answers the first piece, in the table's order,
whose word its title contains (a title naming "rule or patch" or "fix-shape" answers none), so
a heading is never refused for its spelling — "What was wrong (#1038)" is the defect — only for
naming none of the words or for being empty. A bold lead that is not a question (`**The
rule.** …`) is a lead, not a section. HTML comments and fenced code are not text, so an
unfilled template fails; a fence closes only on a line of its own character at least as long.
A number is a digit outside `#123` and outside a commit hash.

**What the shape asks of practice** (decided on #1229's review, from the descriptions that
failed it):

- **`Fix-shape:` is required in the description,** even when every commit carries it. It is
  one line, and the description is where a reviewer reads the claim.
- **The closing lines are last.** A credit line for delegated work ("Implemented by …") goes
  above them, never after.
- **A bundle pull request uses one heading per issue** (`## #1100 — …`, then its pieces as
  subheadings or inside it), never bold leads: a bold lead stays a lead, so a section has one
  way to be written.

It runs twice. **`PR shape`** ([`.github/workflows/pr-shape.yml`](../../../.github/workflows/pr-shape.yml))
runs on every push and **every edit** of the description, with the pull request's own copy
of the checker: fix the text and it re-runs, no push needed. **The merge train** runs
master's copy on every labelled pull request before any gate, bounded to 60 s, on the files a
rename touches at both ends (`--git-range`, which lists them with `git diff --no-renames`, as
`PR shape` lists both names from the API). Exit 1 is a refusal: the pull request loses the
label with a comment listing what is missing (its first 200 lines; the rest is in the run's
artifact). Any other outcome — exit 3, the checker's own fault; a crash; the time bound —
is a **fault on that pull request alone**: it keeps its label, is neither gated nor landed,
gets an error annotation and one comment per head commit (marked
`<!-- pr-shape-fault <sha> -->`, so a re-run does not repeat it), and the train goes on with
the others; the next train judges it again. Only a fault of the train itself stops the run:
before judging any pull request it runs the pinned checker's own `--self-test` against the
pinned hook and template — bodies that must pass, bodies each rule must refuse, the fault
exits and the `--git-range` file list — so a checker or hook that can only refuse (which would
refuse every pull request) or only pass fails it, and the run stops with no label removed. So
no author is blamed for a broken judge, and neither labelling nor editing the checker in the
pull request gets past it. Every pattern the checker applies is linear in its input: a
65 KB hostile description is judged in well under a second, and its self-test runs each
hostile body under a 3 s limit. It checks that each answer exists where a reviewer
looks; whether the rule is the rule and the measurement measures the right thing stays the
reviewer's.

## The merge train — the gate for master

[`.github/workflows/merge-train.yml`](../../../.github/workflows/merge-train.yml) (logic in
[`.github/scripts/merge_train.sh`](../../../.github/scripts/merge_train.sh)) runs when a pull
request is labeled `merge-ready`, when master moves, and by hand (`gh workflow run
merge-train.yml`). One train runs at a time; each one:

1. **Queues** every open, non-draft pull request into master that carries the label, in the
   order the label was applied (re-labeling moves a pull request to the back). One whose
   description lacks the shape ("The description" above) leaves before any gate runs; one
   the checker could not judge stays labelled, ungated, for the next train.
2. **Merges** them onto current master, one `--no-ff` merge commit each ("Merge pull request
   #N from …"), so master keeps one merge commit per pull request. A **generated file** both
   sides changed is not a conflict (below). A pull request that does not merge cleanly in any
   other file is dropped: the label comes off and a comment says **conflict with master** (and
   which pull requests were ahead of it). One that leaves a manifest row waiting on an issue
   the batch closes is dropped too, before any gate, with the rows in the comment.
3. **Gates** the combined tree **once**, with the script ci.yml runs on a push —
   [`.github/scripts/blitz_gate.sh`](../../../.github/scripts/blitz_gate.sh): bootstrap the
   compiler from the `blitz-checkpoint` seed, then `./blitz.sh check` (rebuild, which
   converges the seed through the fixpoint gate, plus every lint). Its toolchain is the
   composite action `.github/actions/blitz-gate-setup`, shared with ci.yml, so the push
   run and the gate cannot drift apart. The train runs a copy of the script pinned outside
   the checkout, so every helper it runs is **the gated tree's, found from the working
   directory** (`tools/lint_gate_workflows.sh` W8 runs the copies). A missing helper is exit
   3, before anything is built. The train asks it of master first (`--helpers`): missing
   there, the run stops with no gate, nobody blamed and no label removed.
4. **Green** → each pull request is read again. One that has new commits stops the landing, and
   the train runs again with every label kept. One that now closes other issues than when it
   was judged stops it too, and leaves the train with a comment; the others keep their labels.
   Otherwise master is fast-forwarded to that exact commit (a plain push,
   never a force) and each landed pull request gets a comment naming the commit; GitHub marks
   it merged. If master moved meanwhile, the push is refused and the train runs again.
5. **Red** → the train finds the **culprit**, a pull request that is red on top of a green tip.
   It loses the label and gets a comment with the last 80 lines of the log that shows it (the
   full log is in the run's `merge-train-result` artifact). Everything else lands. If master
   itself fails the gate, nobody is blamed and nothing lands: the run fails, and that is
   master to fix.
   - **The red step is asked alone first.** The gate leaves the step it stopped at in a file
     (`BLITZ_RED_FILE`): the tests of the suite that failed, the phase, or the build. The train
     runs that one step (`blitz_gate.sh --ask`) on the tip, then on each pull request on top
     of it. When the tip passes, those that fail are set aside and the others are gated whole
     without them. Each one set aside is then asked again on what the others leave. If it fails
     again it is blamed; if it passes, because it needed one of them, it is gated whole too.
   - **Otherwise the batch is bisected**: halves are tested on top of what has already passed,
     and a red half is asked in its turn. That is what happens when none fails alone, when the tip fails, when the step does not run alone (`ablation`) or names nothing,
     and when asking everybody would take longer than the run's longest gate did (30 minutes at
     the least; `ASK_SECONDS` sets it).
   - **What lands is a tree that a whole gate passed**, either way. A step chooses only whom to
     try without. `.github/scripts/merge_train_test.sh` runs the train on a toy repository with
     a planted culprit of each kind.

### Generated files — regenerated on the combined tree, never a conflict

Every file a script writes and `blz check` holds to its source is registered in
[`tools/generated.tsv`](../../../tools/generated.tsv): `src/cert.json`, `std/surface.txt`,
`tools/emission_record.tsv`, `tools/work_budget.txt` and its profile, `rosetta/*/cert.json`,
`src/c_env.blz`, `src/diag_codes.blz`, `src/preamble_fields.blz`, `src/std_known.blz`, `src/std_decls.blz`, `src/extern_known.blz`, `lib/preamble_unit_names.h`, `tools/unkept_scan.tsv`. A text merge
of two versions of one has no right answer, so the train does not attempt it:

- The merge driver (`merge=blz-generated`, [`tools/regen.sh`](../../../tools/regen.sh),
  master's copy) resolves a registered file **both sides** changed. A file only one side
  changed keeps that side's content and its own check — a pull request that forgot to
  regenerate still fails as it always did.
- The gate then rewrites each file a merge of the batch changed on both sides, with
  **master's** generators on the combined tree, using the compiler its own rebuild converged
  (no second build), before any check reads it. The rewrite is one more commit on top of the
  batch ("Regenerate … on the merged tree"); the landed pull requests' comments name it.
- `tools/work_budget.txt` is a declaration, never regenerated: wherever both sides of a merge
  changed it — conflict or not, since two equal declarations merge silently — it is ours ×
  theirs / base, master's committed ratio times the change each pull request declared, and
  the gate measures the merged compiler against that, ±1% both ways. Its per-function profile
  (`tools/work_budget_profile.txt`) composes the same way, per function.
- "Both sides changed" includes both sides writing the same bytes: two changes that each move
  a row by one write the same file, and the merged tree moves it by two.
- The guards judge what the batch was merged onto, not the regenerated file: `src_cert.sh`
  still fails a decrease against master's committed certificate that no `Cert-decrease:`
  trailer declares; the regenerated emission record may move only rows some pull request of
  the batch moved itself (the train prints the rows); the surface's frozen `[baseline]` is
  merged three ways, and both sides moving it is a real conflict.
- `tools/unkept_scan.tsv` is written by the weekly dangling-pointer scan, which no merge can
  run, so its rows are composed: a row only one side changed is that side's, and a row both
  changed is the side's that changed the free's function — both changing that function is a
  real conflict. `tools/unkept_scan.sh --check` then judges the composed table.
- **Attribution.** Each head of a batch that regenerates a file is held to that file on its own
  tree: its own generators run there, and its committed file must be what they write. A head
  that changed what a generator reads and did not commit the result is named and fails, even
  when another head's change made the file regenerate. No head's generators run for a file that
  is the heads' committed changes, composed: then every change in it is one of theirs
  (`composed_matches` in `tools/regen.sh`). What composes is the file's text, its rows (guard
  `rows:`), or a JSON document's facts (guard `facts`, `src/cert.json`): two heads that move the
  line of one clause write one line of text two ways, and their moves add. Otherwise the heads run
  several at once, as many as the first one's memory allows, and all at fault are named.
- `tools/lc_model_gate.pins` is hand-written but registered too (kind `pins`): the number of cases of
  each source, which every pull request that adds a case changes. Each side's change is added to the
  other, and the gate still counts the cases, so a case that a merge lost fails it.
- `docs/ai/ROADMAP.md` is hand-written but registered too (kind `debts`), because a line
  merge of its "## Open debts" section revives closed debts: one side deletes an entry, the
  other inserts one next to it, and the old `merge=union` kept both. Its entries merge **by
  slug**: an entry either side deleted stays deleted, one either side added stays, and both
  sides writing one entry differently is a conflict, marked at that entry alone, whatever the
  neighbouring lines did. The rest of the file still merges by union. `blz check` configures
  the driver for local merges (`git config merge.blz-generated.driver`), and `blz regen`
  resolves the file when a merge without the driver left it unmerged.

**Bringing a branch up to date yourself** is the same rule, one command:

```bash
git merge origin/master
blz regen
```

`blz regen` resolves the generated files the merge left unmerged, rewrites every registered
file with a compiler it builds from the merged tree, and leaves `tools/work_budget.txt` to
you: raise or lower it only on purpose (`tools/work_budget.sh --update`; a rise carries a
`Ratchet-raised:` trailer, below). Then `blz check`, and commit the merge. It replaces the hand sequence of
`tools/src_cert.sh`, `tools/emission_record.sh --update`, `blz rosetta --regen` and the rest.

What lands is always a commit the gate passed — never an untested recombination. A batch
costs one gate run when it is green and about `2·log₂(N)` more per culprit when it is not;
one run spends at most 16 gate runs (the `max_gates` input), and pull requests it did not
reach stay queued for the next run. ci.yml's push run on the landed commit finds the train's
verified `output.c` under the tree's hash, reuses it, and republishes the checkpoint.

**Each batch starts from the C that builds the tip it is merged onto:** the verified
`output.c` of the batch accepted before it in the run, and for master its own verified
`output.c` when a gate recorded one in the last 14 days (else the `blitz-checkpoint` tag).
A seed is only as current as the source it was built from. A train that starts before ci.yml
has republished the tag would otherwise seed from the master before, which cannot always
build the master after.

**A seed is linked with the runtime it was emitted for.** Its C calls the `lib/` of its own
source, and a pull request may take out a runtime function that the compiler on master still
uses. A seed's commit names that source in its subject (`src @ <commit>`), the gate links it
with that commit's `lib/`, and it refuses a seed that names none. An intermediate's C is
linked with the intermediate's `lib/`.

A pull request labelled **`unattended`** — opened by an agent working with nobody watching —
enters the train only when `.github/scripts/unattended.sh admit` passes: a bug or debt it
closes, a size limit, no rule path touched, a second agent's approval of its head
([10_unattended.md](10_unattended.md)). Otherwise it waits outside the train, keeping its label.

### A pull request the seed cannot build — `Bootstrap-via:`

A compiler change can make the compiler's own source acceptable only to the changed
compiler — a checker that stops rejecting a shape the source then uses (#258), a builtin the
source calls that the seed does not know (`02_testing_bootstrap.md` §5). The seed rejects
such a tree at the gate's first self-compile. Land it in one pull request whose history
holds an **intermediate**: a commit the seed CAN build that already carries the new
compiler. Name it in a trailer on the pull request's **head commit**:

```
Bootstrap-via: 9a9111fd0f8fe17db09a91778cf84505ece0527b
```

The gate (`blitz_gate.sh`) then builds the intermediate's compiler from the seed, converges
it on the intermediate's own source (two rounds that emit the same C), and uses that C as the
seed of the tree under test; the full check runs on that tree as always. The intermediate is
only a seed, so its own suite does not run and its own cost does not count.

- The trailer goes on the head commit: a commit pushed on top of it drops it, and the gate
  then fails the way it would without one. A trailer the gate cannot use is **refused**
  before any gate runs: two `Bootstrap-via:` lines, a name that resolves to no commit, or a
  commit that is not an ancestor of the head. The label comes off with the reason.
- A pull request that names an intermediate is gated **in a batch of its own**, in label
  order between the batches around it: two compilers that each need their own intermediate
  cannot share one seed.
- An intermediate the seed cannot build fails the gate at that step, saying which round.
- `gh workflow run ci.yml --ref <branch>` reads the trailer off the branch's head too, so the
  by-hand gate takes the same path.

**Your part:** label, then watch the comments. A pull request you push new commits to while
the train is testing it is not landed from the old head — the train starts over and tests
the new one. To take a pull request out of the queue, remove the label. A conflict is
judged against the pull requests ahead of it in that run, so one that conflicts only with a
pull request later blamed as a culprit is still dropped — the comment names the pull
requests that were ahead; re-label it once they are gone.

**Trust.** The job that runs pull-request code holds no write credential: its clone keeps
no token, and the train's own scripts are copied from master before anything is merged, so a
pull request cannot rewrite the check that judges it. The same holds for how a merge
resolves: the merge driver and the registry are master's copies, `$GIT_DIR/info/attributes`
(which outranks every `.gitattributes` in the tree) carries master's merge attributes, and the
regeneration runs master's generators — a pull request cannot widen the set of files the
train resolves, nor change what writes them. A separate job, which never runs
pull-request code, holds the credentials:

| Credential | What it does | Setup (owner, once) |
|---|---|---|
| `MERGE_TRAIN_DEPLOY_KEY` (secret) | the private half of a deploy key **with write access**; the only credential that moves master | Settings → Deploy keys → add the public half, "Allow write access" |
| `GITHUB_TOKEN`, `pull-requests: write` + `issues: write` | comments, removing the label | none |
| `GITHUB_TOKEN`, `checks: write` | records `bootstrap + blz check` as passed on the exact commit it moves master to, which the master ruleset requires | none |
| `GITHUB_TOKEN`, `actions: write` | re-runs the train after a refused push | none |

A deploy key, not a personal token, because the repository is owned by a user account: a
ruleset there can name a deploy key as the one actor allowed to update master, while a
personal token acts as its owner and cannot be told apart from the owner's own sessions.
Pushes made with a deploy key also trigger the push workflows (CI, DEBT sync), which pushes
made with `GITHUB_TOKEN` do not.

**The ruleset** that makes the train the only path: on the default branch, *Restrict
updates* with the deploy keys as the only bypass actor, beside the existing required check
`bootstrap + blz check` (GitHub Actions) and the append-only rules. Until it is applied the
train works, but the merge button and direct pushes still do too — so do not use them.

## The loop ledger — is the loop getting faster?

[`tools/loop_ledger.py`](../../../tools/loop_ledger.py) reads every merged pull request back
off GitHub into one record per pull request and one row per ISO week:
- the hours from opened to merged, and the minutes from the last label to landed;
- how many times it was labeled, and each removal by the train, by reason (conflict, `check`,
  `Bootstrap-via:`), with the first failing line the train quoted;
- the rejections recorded as above;
- the pushes made before its first label (a proxy for rework, reported as one);
- the wall time of the gate that landed it, with `blz check`'s `TOTAL` and its
  `rebuild + test suite` phase, read from the train's job log.

```bash
tools/loop_ledger.py --prs              # weekly table, then one row per pull request
tools/loop_ledger.py --since 2026-11-01 --json
```

The gate times of two runners are two series, so each week gives them per runner (`hosted`, or
the self-hosted runner's name); local timings are not read. Merged pull requests and finished runs
are cached under `build/loop_ledger/`. `blz check` runs only its `--self-test`: the report
needs the network.

## Tags and releases

- **`blitz-checkpoint`** — the bootstrap seed and the last resort of `blz recover`. **CI
  moves it on every push to master**; a local `blz rebuild` moves your local copy. It cannot
  be deleted on the remote.
- **`blitz-checkpoint-*`** (dated snapshots) and **`v*`** (releases) are **immutable** on
  the remote: no delete, no move. A tag pushed wrong is not fixed by forcing it — push a new
  name (`-2`, or the next version).
- **A release** is a `v<version>` tag equal to `src/pkg.blz`'s `Blitz_version()`, on a
  line that is **frozen** (below). **Nobody pushes the tag.** On every push to master the
  Release workflow asks whether master's version is due — its line frozen and no tag of
  it yet — and when it is, tags master, runs the gate on the tagged commit and publishes.
  So the change that asks for a release is the merged change that **freezes a line**
  (`tools/std_surface.sh --freeze`, committing `std/surface.txt`) or **moves the version on
  a frozen line** (`0.11.0` → `0.11.1`). Making one is outward-facing: open it only when the
  owner asked for a release, and say so in its description. Any other push finds nothing due.

  The workflow refuses a tag that does not equal `Blitz_version()` or whose line is not
  frozen (`tools/std_surface.sh --frozen`), runs the merge gate itself on the tagged tree
  (`blitz_gate.sh` on the `blitz-gate-setup` machine — `tools/lint_gate_workflows.sh` fails
  on a workflow with steps of its own), seeded with the `output.c` the train verified for
  that tree, and publishes the verified `output.c`, a Linux compiler and `SHA256SUMS`. That
  `output.c` rebuilds the compiler with gcc alone — every release is an off-machine copy of
  the recovery seed. Its notes start at the release before it (`tools/build_id.sh
  --previous <tag>`): the greatest `v<x.y.z>` below the tag, compared as numbers — `v0.10.0`
  follows `v0.9.0`, and the remote's old `v1` tag, which a version sort puts after every 0.x
  release, is not a release.

  **A failed release arrives as an issue** labelled `release`. The tag stays (it is
  immutable), and a push to master never tries it again: the gate runs on the tagged tree,
  which no push changes. A cause **in** that tree is mended on master and released as the
  **next version**; for a cause **outside** it (the network, the machine), run the Release
  workflow by hand with the tag.
- **A build's identity is read off git when it is linked, never typed.** `blitz.sh rebuild`
  passes `-DBLITZ_BUILD_ID="442.gf7d9bf48[.dirty]"` (commits past the last `v<x.y.z>` tag, the
  commit, dirt — `tools/build_id.sh`) to every link of its emission, and the runtime holds it
  (`OS_buildId`, `lib/preamble.h`). It is not in the tree and not in `output.c`: the fixpoint
  gate and ci.yml's verified-tree reuse compare those, and a commit cannot contain its own hash.
  At a clean release tag the identity is empty, so the compiler the Release workflow publishes
  prints `blitz <version>` exactly — the workflow asserts it. A compiler rebuilt from a
  release's `output.c` with plain gcc answers the same. `blz --version` prints
  `blitz 0.13.2+442.gf7d9bf48[.dirty]` between releases and `blitz 0.13.2` at one (`Blitz_build_id`,
  `src/pkg.blz`; CLI.md "`--version`"). The leaf landed in two checkpoints, the shape of #242.

### The language line, and the gate that holds it

Pre-1.0, `0.MINOR` of `Blitz_version()` names a **language line**: a manifest's
`blitz = "0.13"` is matched against it exactly, so a line is a promise that a package written
for it compiles on every later compiler of it, unless it has a wrong form that a patch mends (below). The number is typed by hand, behind a gate (#234 —
`String_length` was retired from `std/` while the compiler still answered 0.8).

- **[`std/surface.txt`](../../../std/surface.txt)** is generated: one entry per `pub`
  declaration of `std/` as the compiler reads it (`blz graph surface` — parameter types,
  return type, effects, grant marks; a struct's fields, an enum's variants; a `const`'s
  type), in two sorted lists. `[current]` is what `std/` declares now. `[baseline]` is the
  surface the last **frozen** line was frozen with, under that line's name.
- **After changing a `pub` declaration of `std/`, regenerate:** `tools/std_surface.sh`
  (one command; it is also how a merge conflict in the file is resolved — take either side,
  then run it). `blz check` (`lint-stdlib`) fails on a stale file.
- **A frozen line keeps its entries.** While `baseline` names the line of `Blitz_version()`,
  a change that removes a baseline entry or alters its signature fails `blz check`, naming
  the entries: *this is a break on the 0.N line: move `Blitz_version()` to the next line, or
  restore the signature*. **A field more in a struct** is not a break:
  outside `std/` nobody writes one field by field (`E_READONLY_FIELD`). It is one when the
  struct can do less for it, by what `blz graph surface --fields` says: cross a `Channel`, be
  copied, outlive every arena. A deriver more passes too, but for `Destroy`. A field or a
  deriver removed, a field renamed, moved or of another type is a break, and so is a variant
  more: a `match` names them all. Nor is **a member more in an enum of kinds** a break: one that
  a function of the baseline has in its set of errors (`-> Result<T, E1 | E2.M>`), since a
  `match` on it covers the rest too. It goes after the older members. **A kind more in a
  function's set** is a break, and so is one less; naming a kind of an enum that the set has
  whole says nothing more. Regenerating does not help — it
  never rewrites the baseline — and `--freeze` is refused on a line that is already frozen.
- **A frozen line takes no name from a program.** A program that has the name for a declaration
  of its own would be refused, and it was accepted. So a `pub` entry more in a module that has
  one is a break, and so is a private function of `std/` bound to C (`E_FFI_REDECL`), a macro of
  `lib/` (`T046`), a keyword: `tools/std_names.py` reads the new names off the difference with
  the line's first tag, and asks the compiler which of them a program can't declare. What a frozen
  line can have more is a new module (below), a private function in Blitz, and one bound to C whose name
  begins with `__`, which no program can write (`E_RESERVED_NAME`). The change that freezes a line
  has no tag to compare with, and the check says that it judged no names; one on top of it is
  refused until the tag is there. The gate and the merge train fetch it by its name
  (`tools/std_surface.sh --fetch-tag`); a train that starts before the release has made it stops
  without judging anyone, and has to be run again.
- **A new module takes one name from programs: its path.** A program that has a `std/geo.blz` of its
  own and imports it as `std/geo.blz` is `E_IMPORT_TWO_FILES` from the version whose library has
  that module. The message gives the line to write, `./std/geo.blz`, and no later module changes
  what that line means. An installed package's own `std/geo.blz` stays the package's, without a
  word, for nobody can mend it there. So a module more is no break of a frozen line, and its ROADMAP entry says
  which path it takes. On line 0.14 a bare `std/…` names the library alone, and nothing is taken.
- **A line under construction may break.** When `Blitz_version()` has moved past the
  baseline's line (`line 0.14`, `baseline 0.13`), breaks are what the line is for;
  the check counts the baseline entries that are gone or changed and passes. The line stays
  open until its release freezes it.
- **Moving the line** is one change: `Blitz_version()` to `0.<N+1>.0`, the line's case in
  `Prelude_modules` (`src/prelude.blz`; `Prelude_line_known` follows `Blitz_version()`, so a
  compiler implements its own line only and the previous one is refused with `E_PRELUDE_LINE`
  without an edit), every `blitz = "0.N"` pin (`rosetta/`, `test/apps/loghub/`, `test/api_test_pkg_*.sh`,
  the two manifest examples in `IDIOMS.md` / `SYNTAX.md`), the `Blitz 0.N.0` line of each
  `rosetta/*/cert.json`, `src/cert.json` (`tools/src_cert.sh` — it carries the version), the
  README badge and status text, the `--version` example in
  `CLI.md`, a ROADMAP entry saying what the line breaks, and `tools/std_surface.sh`.
- **What the gate does not see.** The baseline is in the file the gate reads, so a hand edit
  of `[baseline]` in the same change as a break passes the entry rule; `--check` also
  compares the baseline with `origin/master`'s (same line ⇒ same entries, and never an
  earlier line), which catches it wherever that ref exists — the merge train — and says
  "not compared" where it does not. An entry of a module that was added after the
  freeze is not protected until the next one. And a signature is not behaviour: a function that keeps its types and
  changes what it does is invisible to a list of declarations.
- **What is wrong is mended in its own line.** To know that something is wrong and leave it, so
  that no program breaks, is a mistake: the wrong stays, and more code leans on it each day. Wrong
  is a wrong value, a hole in memory safety, an `Error` dropped with no word, and a form that the
  language's own rules refuse in another place. The mend goes into the line's next patch, also
  where it refuses a program that ran right with the wrong form: what is judged is the form, not
  whether some program ran. Three things go with it: the diagnostic says what to write instead, the
  description says which rule the form broke and how many of the tracked programs it refuses, and
  ROADMAP names the mend. A mend that isn't built or proven yet waits until it is. It does not
  wait for the next line, except in the two cases below.
- **A new refusal that mends nothing is a break,** and no gate sees it, unless it is a name
  that `std/` takes (above). A right form that is retired for a shorter one, or for taste, waits for the next line. So does a mend that must
  remove or change a frozen entry, or take a name from programs (above): its issue says so.
- **A removed spelling.** Before the release a removed spelling gets the generic error. After
  it, removing a spelling that users wrote adds a coded diagnostic naming the replacement, with
  the line it will be removed in. Either way the documents that teach the language (CLAUDE.md,
  `CARD.md`, `SYNTAX.md`, `IDIOMS.md`, `STDLIB.md`, `CLI.md`, `FEATURES.md`) say what the
  language is, never what it was; the history goes to `CHANGELOG*`, commit messages and the
  research repository (AGENT_WORKFLOW §2.5). A habit from another language (`src/foreign_prior.blz`) is not a
  removed spelling: its row says the form does not exist in Blitz and gives the Blitz one.

## Where the jobs run — one repository variable

Every Linux job runs on `${{ fromJSON(vars.BLITZ_RUNS_ON || '["ubuntu-latest"]') }}`:
GitHub's hosted runner while the variable is unset, the project's own self-hosted runner when
it is `["self-hosted","blitz-local"]` — a fresh Ubuntu 26.04 container per job, the release
`ubuntu-latest` is ([`.github/runner/README.md`](../../../.github/runner/README.md): what it
is, how to stop it, what a job there can reach). Moving every job, or moving them back, is
`gh variable set` / `gh variable delete`, never a pull request; a workflow that names an
`ubuntu-*` runner itself fails `tools/lint_gate_workflows.sh` (W6). On that runner, the first
compiler a job builds waits for one of the machine's two heavy slots and keeps it to the
job's end, so CI never runs beside two local gates. The nightly benchmarks keep a baseline per
machine (`bench-results` hosted, `bench-results-<runner name>` self-hosted): a night is never
compared with another machine's. The runner's image is checked against the workflows when it
is installed: every program a job on the switch invokes must be in it or installed by that job
(`.github/runner/check_image.sh`), and the runner moves to an image only once it passes. The
programs that check found are recorded in `.github/runner/image_programs.txt`, and `blz check`
fails on a program a switched job invokes that the record lacks (`tools/lint_gate_workflows.sh`
W7): a workflow that starts calling a new program fails its own pull request, not its first run
on the runner. The same check reads what the image's own `gh` accepts, kept in
`.github/runner/image_gh.txt`, and W9 fails on a `gh` subcommand, flag or `--json` field it
does not know: that `gh` is older than the one on a developer's machine, where the command works.

**`BLITZ_RUNS_ON` is deleted before the repository is made public or allows forks.** A
self-hosted runner runs the code of whoever can open a pull request on it; while the repository
is private and has no forks, that is only its collaborators. Delete the variable first
(`gh variable delete BLITZ_RUNS_ON -R 1043PM/Blitz-lang`), then change the visibility or the
fork setting.

## Workflows that report to you

| Workflow | When | Reports by |
|---|---|---|
| **Nightly benchmarks** | 03:17 local time (UTC−6), only if master moved | an issue *Nightly benchmark regression* (`benchmark`) when peak RSS or page faults grow >10% or wall time >25% against the previous night |
| **Weekly verifier ablation** | Sundays, only if master moved | an issue titled *… verifier ablation …* (`area:verifier`) when a diagnostic code fails no gate once disabled or no gate reports it, or when a run stops before its table is written |
| **Weekly dangling-pointer scan** | Sundays, only if master moved | an issue titled *… dangling-pointer scan …* (`bug`, `area:runtime`) when the compiler, compiling its own source or the corpus, frees an arena another live arena still points into, or when a run stops before its verdict |
| **Checkpoint health** | Mondays | an issue *Checkpoint health check failed* (`checkpoint`) when the published seed cannot bring master to a byte-identical fixpoint, or was built from a commit not on master |
| **DEBT sync** | every push to master touching the compiler | the `debt` issues themselves |

A benchmark regression is a finding to explain, not to silence: find the commit, measure it
locally (RSS and page faults first — wall time on a shared runner is noise, see
[07_benchmarking.md](07_benchmarking.md)), and either fix it or say in the issue why the cost
is right. Never raise a threshold to make the issue go away.

**A ratchet rises only with a reason, and the `commit-msg` hook checks it.** A number a gate
tolerates is declared by a `# Ratchet:` comment line above it — the budgets in
`tools/*_budget.txt`, `work_budget.sh`'s tolerance, the nightly's thresholds and noise floor in
`.github/scripts/bench.py`, its level gap. A marked value must be the one its gate reads
(`tools/hooks/ratchet_values.py`): a literal number, or a dict of them, with no other binding in
its file, whatever the node that would bind it (an assignment, a store, a `match` capture,
`except … as`, `global`), no `import *` or name-writing builtin (`globals`, `setattr`,
`sys.modules`, …), no shell `${NAME:-…}`, `eval` or `source` — and a budget file's value is its
budget line, read by the one function every budget gate reads it through
(`ratchet_values.py --budget`). Markers count in `.py`, `.sh` and `*_budget.txt` files only.
A file that breaks that shape is refused on every commit, whatever its trailers. Values are
compared by name, so a reformat or a key swap hides nothing. A commit that raises one, or drops,
renames or unmarks one, or deletes its file, is refused unless it carries, per file,
`Ratchet-raised: <path> <why, in words>`; lowering one needs nothing. The same is asked of the
pull request's description by `tools/lint_pr_body.py`, so a commit made with `--no-verify`
still has to say why. The merge train's check, with master's copy of the reader pinned, is the
gate; pr-shape runs the pull request's own copy, as an early answer. It has no history, so the
checker reads the files from GitHub (`--api-copies`), and only those of the three kinds a marker
counts in: a large pull request changes hundreds, at two requests each. A new tolerance a gate
reads gets the marker in the commit that adds it.

A checkpoint failure is the
recovery chain breaking: follow [06_checkpoint_recovery.md](06_checkpoint_recovery.md), then
re-run the workflow (`gh workflow run checkpoint-health.yml`) before closing the issue.
A dangling-pointer scan issue names the function that freed, the lines that made the two
arenas, and the first input that shows it: reproduce with
`tools/dangle_scan.sh --corpus`, and fix the pass — the scan has no list of exceptions to add
to (MEMORY_INTERNALS.md, "The dangling-pointer scan build").

## Never

- merge a pull request with the button, or push to `master` — label it `merge-ready`;
- force-push or delete `master` (a ruleset refuses it anyway);
- move or delete a `v*` or dated checkpoint tag;
- edit the body of, close, or open a `debt` issue;
- create wiki pages — docs live in `docs/ai`, where `lint-docs` and the snippet gate can see them;
- negate a closing keyword in a description or a commit ("does not fix #N") — GitHub closes
  the issue anyway; write `Refs #N`;
- raise a benchmark threshold, or skip a CI step, to make a report go away (Golden Rule #8:
  "making the CHECK pass instead of the code right").
