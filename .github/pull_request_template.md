<!--
While Blitz is in alpha, only collaborators open pull requests (CONTRIBUTING.md).

The shape every pull request here takes; tools/lint_pr_body.py checks it on every
edit (the `PR shape` check) and the merge train checks it again before any gate
(docs/ai/skills/09_github.md, "The description"). A change touching src/ std/ lib/
tools/ bin/ blitz.sh needs the first five sections, its limits and a Fix-shape line. Any other
change (docs, tests, workflows) needs only 80+ characters saying what changed:
replace the sections with that.

A heading may be reworded: a section counts when its title still contains the
piece's word (defect, rule, wrong, measured / both directions, cost). These
comments are not text — an unfilled template fails.
-->

## The defect

<!-- What was wrong: the defect itself, not the symptom that surfaced it. A reproduction on master. -->

## The rule

<!-- One sentence. If it has to name a specific case to stay true, it is ad-hoc. Then how it is read off the declaration/AST, and the test that holds each part. -->

## Why it is right — and where it would be wrong

<!-- The next input of the same shape: one more call site, spelling, type, one past the array's size. Where the rule stops holding, and what refuses it there. -->

<!-- The limits: what the change leaves out, or what it says cannot happen. One line each, anywhere in the description, in one of these forms:
Limits: none
Limit: proven by <where> — <the limit>        the proof: an issue #N, a note R<NN> or a path. Two programs the rule cannot tell apart, or a lower bound.
Limit: choice, costs <cost> — <the limit>     with a number.
Limit: not achieved yet — <the limit>         anything you have not proven, however sure. -->

## Both directions, measured

<!-- With numbers. What goes from accepted to refused and from refused to accepted, over master's programs and the usability set (302 programs that people and models wrote: `tools/l015_scoreboard.py --only set --set DIR --config master:… --config this:…`, docs/ai/CLI.md), master's compiler against this one. A green `blz check` is not this measurement. -->

## Costs, named

<!-- With numbers. Self-compile wall, RSS and page faults (bench.py's harness, master against the head); the work budget; emission (`tools/emit_compare.sh`); any safe program now refused. -->

## Filed, not decided here

<!-- Out-of-scope defects found on the way, each an issue with a reproduction on master. -->

<!-- The verdict, on a line of its own (the commit-msg hook judges it):
Fix-shape: rule
     or
Fix-shape: patch DEBT(<slug>)
     with the `// DEBT(<slug>):` marker at the site and its ROADMAP entry in the same commit. -->

<!-- A credit line for delegated work goes here, above the closing lines.
     Closing lines last, one per issue, after everything else; never "does not fix" — GitHub
     closes the issue anyway (write "Refs" for an issue this does not close). Keywords count in
     code and in these comments too. A pull request closing several issues gives each its own
     `## #N — …` heading, never a bold lead. -->
