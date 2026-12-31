#!/usr/bin/env bash
#
# The merge train, run on a toy repository with a stand-in gate: which pull
# requests land, which one is blamed, and how many whole gates that took.
#
# WHY. merge_train.sh decides what master becomes and whose label is removed, and
# nothing on a pull request runs it: a defect in it shows in a train, hours later.
# The train's own calls to the gate are the seam (`$GATE`), so everything else here
# is the shipped script: its merges, its halves, its questions, its result.json and
# its comments.
#
# THE TOY. A tree is `steps/<n>.<kind>.<name>`, one script per step of its check,
# and `data/`, which the steps read; a pull request adds a file to data/. The gate
# runs the steps in order, stops at the first red one, and writes what blitz.sh
# writes to BLITZ_RED_FILE. Kinds: `phase`, a phase of the check; `test`, a test of
# the suite, inside the phase `rebuild`; `build`, the rebuild before any test;
# `quiet`, a step that names nothing. It appends every tree it judged whole to a
# list, and each case asks that what landed is on it, green.
#
# Usage: .github/scripts/merge_train_test.sh [case...]    every case, or those named
# Run by tools/lint_gate_workflows.sh (W11).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/merge_train_test.XXXXXX")
trap 'rm -rf "$T"' EXIT
export GITHUB_REPOSITORY=toy/toy GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@localhost GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@localhost
unset GH_TOKEN GITHUB_TOKEN MASTER_VERIFIED_TREE MASTER_VERIFIED_C MAX_GATES ASK_SECONDS ASK_FLOOR BLITZ_RED_FILE BLITZ_REGEN_HOOK

cat > "$T/gate.sh" <<'GATE'
#!/usr/bin/env bash
# The stand-in gate. $JUDGED holds a line per whole run: <tree> <green|red>.
case "${1:-}" in
    --helpers|--via-of) exit 0 ;;
    --minutes) echo "${GATE_GIVEN:-180}"; exit 0 ;;
    --ask)
        echo "asked: ${*:3}"
        if [ -n "${BLITZ_REGEN_HOOK:-}" ]; then bash -c "$BLITZ_REGEN_HOOK" || exit 1; fi
        if [ "$3" = build ]; then bash steps/*.build.*; exit; fi
        [ ! -e data/unaskable ] || exit 4
        for s in "${@:4}"; do
            f=$(ls steps/*."$3.$s" 2>/dev/null) || continue   # a test this tree has not
            bash "$f" alone || exit 1
        done
        exit 0 ;;
esac
# The gate links a seed with the lib/ of the commit its subject names, so the train names it.
git log -1 --format=%s "$1" | grep -qE '\(src @ [0-9a-f]+\)' || { echo "$1 names no source" >> "$JUDGED.unnamed"; }
mkdir -p build; echo "the C" > build/output.c
if [ -n "${BLITZ_REGEN_HOOK:-}" ]; then bash -c "$BLITZ_REGEN_HOOK" || exit 1; fi
git add gen.pre gen.post; tree=$(git write-tree)   # what was rewritten is judged too
for s in steps/*; do
    IFS=. read -r _ kind name <<< "${s#steps/}"
    case "$kind" in
        phase) echo "phase $name" > "$BLITZ_RED_FILE" ;;
        build|test) echo "phase rebuild" > "$BLITZ_RED_FILE" ;;
        quiet) : > "$BLITZ_RED_FILE" ;;
    esac
    bash "$s" && continue
    if [ "$kind" = test ]; then echo "test $name" >> "$BLITZ_RED_FILE"; fi
    echo "FAIL $name"; echo "$tree red" >> "$JUDGED"; exit 1
done
echo "$tree green" >> "$JUDGED"
GATE
# regen.sh: a merge has a file to rewrite where the tree says so.
cat > "$T/regen.sh" <<'REGEN'
#!/usr/bin/env bash
case "$1" in
    --pending) if git cat-file -e "$3:data/pending" 2>/dev/null; then printf 'pre\tgen.pre\npost\tgen.post\n'; fi ;;
    --train)
        while [ "$1" != --manifest ]; do shift; done
        for f in "${@:3}"; do echo written > "$f"; sha256sum "$f" >> "$2"; echo "rewrote $f"; done ;;
esac
REGEN
# The two checkers. The description's refuses a body that says NO SHAPE, and faults on
# one that says FAULTS. The closing issues': `Fixes #<i>` closes i, as do the ones
# GitHub names, and a row waits on i where the tree has data/row-<i>. Each fails its own
# self-test where $BROKEN names it.
cat > "$T/lint.py" <<'LINT'
import os, sys
if sys.argv[1:] == ["--self-test"]:
    sys.exit("lint" in os.environ.get("BROKEN", ""))
text = open(sys.argv[sys.argv.index("--body") + 1]).read()
if "FAULTS" in text:
    sys.stderr.write("a fault of the checker\n"); sys.exit(3)
if "NO SHAPE" in text:
    print("The pull request's description does not have the project's shape:\n  the rule it broke"); sys.exit(1)
LINT
cat > "$T/closing.py" <<'CLOSING'
import os, re, sys
a = sys.argv[1:]
if a == ["--self-test"]:
    sys.exit("closing" in os.environ.get("BROKEN", ""))
texts = [open(a[i + 2]).read() for i, x in enumerate(a) if x == "--body"]
closed = {int(n) for t in texts for n in re.findall(r"Fixes #(\d+)", t)} | {int(n) for i, x in enumerate(a) if x == "--closes" for n in a[i + 2].split()}
if "--list" in a:
    print(" ".join(f"#{n}" for n in sorted(closed))); sys.exit()
if any("UNREADABLE" in t for t in texts):
    sys.stderr.write("a fault of the checker\n"); sys.exit(3)
rows = [n for n in sorted(closed) if os.path.exists(f"data/row-{n}")]
if rows:
    print("This change closes an issue that a manifest row still waits on:\n" + "\n".join(f"  data/row-{n}" for n in rows)); sys.exit(1)
CLOSING

git init -q -b master "$T/repo"
cd "$T/repo"
mkdir steps data
step() { printf '%s\n' "$2" > "steps/$1"; }     # step <n>.<kind>.<name> <script>
absent() { echo "[ ! -e data/$1 ]"; }
step 1.phase.lint-docs "$(absent bad-doc)"
step 2.build.compiler "$(absent bad-source)"
step 3.test.test_toy.blz "$(absent bad-native)"
step 3.test.toy_module.blz "$(absent bad-module)"
step 4.test.api_test_toy.sh "$(absent bad-api)"
step 5.phase.l015-grid "$(absent bad-cell)"
step 6.phase.rosetta "$(absent bad-entry)"
step 6.phase.shadow '[ ! -e data/bad-dies ] || kill -9 $$'
step 7.phase.pair '[ ! -e data/half-a ] || [ ! -e data/half-b ]'
step 8.phase.needs '[ ! -e data/needy ] || [ -e data/needed ]'
step 8.quiet.health "$(absent bad-quiet)"
step 9.phase.twice "$(absent bad-twice) && $(absent other-twice)"
step 9.phase.alone '{ [ "${1:-}" != alone ] || [ ! -e data/bad-alone ]; } && '"$(absent bad-in-gate)"
step 9.phase.wrong 'if [ -e data/bad-name ]; then echo "phase x;id" > "$BLITZ_RED_FILE"; exit 1; fi'
echo base > gen.pre; echo base > gen.post; touch data/keep
git add -A; git commit -qm master; git tag clean
mkdir build; echo "the C" > build/output.c; git add -f build; git commit -qm "a seed (src @ $(git rev-parse --short HEAD))"; git tag seed; git reset -q --hard clean

# train <name> <file each pull request adds>...: pull request 1 adds the first, and so
# on; `x+y` adds both, and `-x` removes x. The base is the tag `clean`, or $BASE_ADDS on
# top. ${BODY[n]} is the description of pull request n.
declare -A BODY=()
train() {
    local n=0 f p
    CASE=$1; shift
    OUT="$T/out-$CASE"; QUEUE="$T/queue-$CASE.json"; export JUDGED="$T/gated-$CASE"; : > "$JUDGED"
    git checkout -q -f --detach clean; git clean -qfdx
    if [ -n "${BASE_ADDS:-}" ]; then touch "data/$BASE_ADDS"; git add -A; git commit -qm more; fi
    BASE=$(git rev-parse HEAD)
    echo '[]' > "$QUEUE"
    for f in "$@"; do
        n=$((n + 1))
        git checkout -q --detach "$BASE"
        for p in ${f//+/ }; do case "$p" in -*) git rm -q "data/${p#-}" ;; *) touch "data/$p" ;; esac; done
        git add -A; git commit -qm "pr $n"; git update-ref "refs/train/pr/$n" HEAD
        jq --argjson n "$n" --arg h "$(git rev-parse HEAD)" --arg body "${BODY[$n]:-}" \
            '. + [{number: $n, head: $h, from: "toy/b\($n)", title: "t\($n)", body: $body, closes: []}]' "$QUEUE" > "$QUEUE.new" && mv "$QUEUE.new" "$QUEUE"
    done
    RC=0
    SEED=$(git rev-parse seed) BASE=$BASE GATE="$T/gate.sh" REGEN="$T/regen.sh" PR_LINT="$T/lint.py" CLOSING_LINT="$T/closing.py" \
        bash "$HERE/merge_train.sh" test "$QUEUE" "$OUT" > "$T/log-$CASE" 2>&1 || RC=$?
}
bad() { echo "  merge_train_test: $CASE: $1"; }
# expect <landed> <culprits> <gates> [<asked of the one blamed>]
expect() {
    local got
    if [ ! -f "$OUT/result.json" ]; then bad "no result: $(tail -n 3 "$T/log-$CASE")"; return; fi
    got=$(jq -r '"\([.landed[].number] | sort | join(" "))|\([.culprits[].number] | sort | join(" "))|\(.gates)"' "$OUT/result.json")
    [ "$got" = "$1|$2|$3" ] || bad "landed|blamed|gates is '$got', want '$1|$2|$3'"
    if [ $# -gt 3 ]; then
        got=$(jq -r '[.culprits[].asked] | join(",")' "$OUT/result.json")
        [ "$got" = "$4" ] || bad "it is blamed for '$got', want '$4'"
    fi
    [ ! -e "$JUDGED.unnamed" ] || bad "it seeds a gate with a C that does not say what it was emitted from"
    # What lands is a tree the gate passed whole, and it holds each pull request that lands.
    got=$(git rev-parse "$(jq -r .final "$OUT/result.json")^{tree}")
    if [ "$(jq -r '.final != .base' "$OUT/result.json")" = true ] && ! grep -qx "$got green" "$JUDGED"; then
        bad "the tree that lands was never passed whole"
    fi
    for n in $(jq -r '.landed[].number' "$OUT/result.json"); do
        git merge-base --is-ancestor "refs/train/pr/$n" "$(jq -r .final "$OUT/result.json")" || bad "#$n is not in what lands"
    done
}
asks() { jq -r '[.asks[] | "\(.number // "tip"):\(.answer)"] | join(" ")' "$OUT/result.json"; }

# Each case is a function that says what is wrong, run in a copy of the repository.

# A culprit of each kind, third of five: two gates, the red one and the one without it.
kind() {
    train "$1" ok1 ok2 "$1" ok4 ok5; expect "1 2 4 5" 3 2 "$2"
    [ "$(asks)" = "tip:passes 1:passes 2:passes 3:fails 4:passes 5:passes 3:fails" ] || bad "asked: $(asks)"
}
case_lint() { kind bad-doc "phase lint-docs"; }
case_build() { kind bad-source "build"; }
case_native() { kind bad-native "test test_toy.blz"; }
case_module() { kind bad-module "test toy_module.blz"; }
case_api() { kind bad-api "test api_test_toy.sh"; }
case_grid() { kind bad-cell "phase l015-grid"; }
case_rosetta() { kind bad-entry "phase rosetta"; }
case_dies() { kind bad-dies "phase shadow"; }

# Two culprits of different steps: each found by the gate it reddens.
case_two_steps() { train two-steps ok1 bad-api ok3 bad-cell; expect "1 3" "2 4" 3 "phase l015-grid,test api_test_toy.sh"; }

# Several fail it alone: all are set aside, and each is asked again. So where nobody is left.
case_several() {
    train several ok1 bad-twice ok3 other-twice; expect "1 3" "2 4" 2 "phase twice,phase twice"
    [ "$(asks)" = "tip:passes 1:passes 2:fails 3:passes 4:fails 2:fails 4:fails" ] || bad "asked: $(asks)"
}
case_everybody() { train everybody bad-twice other-twice; expect "" "1 2" 1; }

# Red only together: halves, and a red half is asked in its turn.
case_pair() { train pair half-a ok2 ok3 half-b; expect "1 2 3" 4 4; }
case_pair_of_two() { train pair-of-two half-a half-b; expect 1 2 3; }

# A step nothing names, one that does not run alone, a name that is none, no time: halves.
halves() { expect 1 2 3 ""; [ "$(asks)" = "$1" ] || bad "asked: $(asks)"; }
case_quiet() { train quiet ok1 bad-quiet; halves ""; }
case_name() { train name ok1 bad-name; halves ""; }
case_unaskable() { BASE_ADDS=unaskable train unaskable ok1 bad-cell; halves "tip:none"; }
case_no_time() { ASK_SECONDS=0 train no-time ok1 bad-cell; halves ""; }
# The time to ask is what a gate takes: a long one leaves it, with no floor under it.
case_gate_time() {
    step 5.build.slow '[ "${1:-}" = alone ] || sleep 12'
    git add -A; git commit -qm slow; git tag -f clean > /dev/null
    ASK_FLOOR=0 train gate-time ok1 bad-cell ok3; expect "1 3" 2 2 "phase l015-grid"
    [ "$(asks)" = "tip:passes 1:passes 2:fails 3:passes 2:fails" ] || bad "asked: $(asks)"
}

# A gate that takes over half of what one is given is said, green or red, and one that doesn't, not.
case_gate_long() {
    step 5.build.slow 'sleep 2'
    git add -A; git commit -qm slow; git tag -f clean > /dev/null
    GATE_GIVEN=0 train gate-long ok1; expect 1 "" 1
    grep -q '^::warning::gate 1 took 0 minutes, over half of the 0' "$T/log-$CASE" || bad "a long gate isn't said"
    train gate-short ok1; expect 1 "" 1
    ! grep -q '^::warning::gate' "$T/log-$CASE" || bad "a short gate is called long"
}

# A red master blames nobody: the step fails on it, and its own gate then says so.
case_red_master() {
    BASE_ADDS=bad-cell train red-master ok1 ok2 ok3; expect "" "" 2
    { [ "$RC" -ne 0 ] && [ "$(jq .master_red "$OUT/result.json")" = true ]; } || bad "a red master is not reported (exit $RC)"
}
# A step that fails alone on a master whose gate passes says nothing: halves.
case_alone() { BASE_ADDS=bad-alone train alone ok1 bad-in-gate ok3; expect "1 3" 2 6 ""; }

# #2 stands on #1: alone it fails the step, and the batch is red by another. It is set
# aside; on what the others leave it passes, and it lands, gated whole. First beside a
# culprit that fails alone too, then beside two that are red only together.
stands() {
    step 7.phase.pair '{ [ ! -e data/half-a ] || [ ! -e data/half-b ]; } && { [ ! -e data/needy ] || [ -e data/needed ]; } && [ ! -e data/bad-pair ]'
    git add -A; git commit -qm stands; git tag -f clean > /dev/null
}
case_stands() {
    stands; train stands needed needy bad-pair ok4; expect "1 2 4" 3 3 "phase pair"
    [ "$(asks)" = "tip:passes 1:passes 2:fails 3:fails 4:passes 2:passes 3:fails" ] || bad "asked: $(asks)"
}
case_stands_by_a_pair() { stands; train stands-pair needed needy half-a half-b; expect "1 2 3" 4 7; }

# The question is asked of the tree the gate would have judged: its generated files rewritten.
case_pending() {
    BASE_ADDS=pending train pending ok1 bad-cell ok3; expect "1 3" 2 2 "phase l015-grid"
    { grep -q 'rewrote gen.pre' "$OUT"/logs/ask-2-1.log && grep -q 'rewrote gen.post' "$OUT"/logs/ask-2-1.log; } \
        || bad "the generated files were not rewritten for the question"
}

# ── Who is refused, and by what ──
# gone <kind>: the pull requests refused for that, or `faulted`.
gone() { jq -r --arg k "$1" 'if $k == "faulted" then .faulted else (.refused | map(select(.kind == $k))) end | map(.number) | sort | join(" ")' "$OUT/result.json"; }
case_no_shape() {
    BODY[2]="NO SHAPE"; train no-shape ok1 ok2 ok3; expect "1 3" "" 1
    [ "$(gone shape)" = 2 ] || bad "refused for its shape: '$(gone shape)', want 2"
}
case_closing() {
    BODY[2]="Fixes #7"; BASE_ADDS=row-7 train closing ok1 ok2 ok3; expect "1 3" "" 1
    [ "$(gone closing)" = 2 ] || bad "refused for a row that waits: '$(gone closing)', want 2"
}
# #1 removes the row that #2's issue needs gone, and is red: with it, #2 may land; without it,
# not. First where the red step is named, then where the batch is halved.
case_closing_again() {
    BODY[2]="Fixes #7"
    BASE_ADDS=row-7 train closing-again -row-7+bad-cell ok2 ok3; expect 3 1 2
    [ "$(gone closing)" = 2 ] || bad "judged once, with the row gone: refused is '$(gone closing)', want 2"
    BASE_ADDS=row-7 train closing-halves -row-7+bad-quiet ok2 ok3; expect 3 1 4
    [ "$(gone closing)" = 2 ] || bad "by halves, judged once, with the row gone: refused is '$(gone closing)', want 2"
}
# A checker that faults on one pull request leaves it out, and the others go on.
case_faults() {
    BODY[1]=FAULTS BODY[3]=UNREADABLE; train faults ok1 ok2 ok3 ok4; expect "2 4" "" 1
    [ "$(gone faulted)" = "1 3" ] || bad "faulted: '$(gone faulted)', want 1 3"
}
# One that fails its own self-test judges nobody.
case_broken_checker() {
    local which
    for which in lint closing; do
        BROKEN=$which train "broken-$which" ok1
        { [ "$RC" -eq 3 ] && [ ! -e "$OUT/result.json" ] && [ ! -s "$JUDGED" ]; } || bad "the train went on past it (exit $RC)"
    done
}

# ── What lands, and what each one that leaves is told ──
# GitHub, for the land phase. $TOY/said: a line for each thing asked of it, in order, and the
# text of each comment. Files change it: body-<n>, a description edited since; and `silent`, no
# answer on what one closes; `mute`, no comment; `flaky`, no first comment; `unread`, no comment
# shown; `no-checks`, no check run; `no-unlabel`; `label-gone`, a label that isn't there; state-<n>,
# what GitHub shows of a pull request, and nothing where it is empty; `moves`, a master that moves.
land() { # land <exit wanted>
    local rc=0
    export TOY="$T/toy-$CASE" TOY_REPO="$PWD" TOY_QUEUE="$QUEUE"
    mkdir -p "$TOY/bin"; : > "$TOY/said"; : > "$TOY/summary"
    cat > "$TOY/bin/gh" <<'GH'
#!/usr/bin/env bash
said() { echo "$*" >> "$TOY/said"; }
no() { [ ! -e "$TOY/$1" ] || { echo "gh: HTTP 403" >&2; exit 1; }; }
case "$*" in
    "api graphql"*)
        no silent
        n=$(sed -n 's/.*number=\([0-9]*\).*/\1/p' <<< "$*" | tail -n 1)
        if [ -e "$TOY/body-$n" ]; then body=$(cat "$TOY/body-$n"); else body=$(jq -r --argjson n "$n" '.[] | select(.number == $n) | .body' "$TOY_QUEUE"); fi
        jq -n --arg b "$body" '{data: {repository: {pullRequest: {body: $b, closingIssuesReferences: {totalCount: 0, nodes: []}}}}}' ;;
    "pr view"*)
        if [ -e "$TOY/state-$3" ]; then [ -s "$TOY/state-$3" ] || no "state-$3"; cat "$TOY/state-$3"; exit; fi
        echo "OPEN|$(git -C "$TOY_REPO" rev-parse "refs/train/pr/$3")|$([ -e "$TOY/unlabelled-$3" ] && echo false || echo true)" ;;
    "pr comment"*)
        no mute
        if [ -e "$TOY/flaky" ]; then rm "$TOY/flaky"; exit 1; fi
        said "comment $3"; tee -a "$TOY/said" < "$7" >> "$TOY/comments-$3" ;;
    *"/comments --jq"*) no unread; cat "$TOY/comments-$(sed 's|.*/issues/\([0-9]*\)/.*|\1|' <<< "$*")" 2>/dev/null || true ;;
    "api -X DELETE"*)
        no no-unlabel; [ ! -e "$TOY/label-gone" ] || { echo "gh: Label does not exist (HTTP 404)" >&2; exit 1; }
        n=$(sed 's|.*/issues/\([0-9]*\)/.*|\1|' <<< "$4"); touch "$TOY/unlabelled-$n"; said "unlabel $n" ;;
    *"/check-runs?check_name=merge%20train"*) no no-checks; grep -h . "$TOY"/check-"$(sed 's|.*/commits/\([0-9a-f]*\)/.*|\1|' <<< "$*")" 2>/dev/null || true ;;
    "api -X POST"*"name=merge train"*)
        no no-checks
        for x; do case "$x" in head_sha=*) h=${x#*=} ;; "output[title]="*) t=${x#*=} ;; "output[summary]="*) s=${x#*=} ;; esac; done
        echo "$t" >> "$TOY/check-$h"; [ -n "$s" ] && said "check ${h}: ${s%%$'\n'*}" ;;
    "workflow run"*) said rerun ;;
esac
GH
    chmod +x "$TOY/bin/gh"
    rm -rf "$TOY/remote.git"; git init -q --bare "$TOY/remote.git"; git push -q "$TOY/remote.git" "$BASE:refs/heads/master"
    if [ -e "$TOY/moves" ]; then git push -q "$TOY/remote.git" "$(git commit-tree -p "$BASE" -m other "$BASE^{tree}"):refs/heads/master"; fi
    PATH="$TOY/bin:$PATH" REMOTE="$TOY/remote.git" RUN_URL=run CLOSING_LINT="$T/closing.py" TRAIN_RETRY_WAITS="${WAITS:- }" GITHUB_STEP_SUMMARY="$TOY/summary" \
        bash "$HERE/merge_train.sh" land "$OUT" > "$TOY/log" 2>&1 || rc=$?
    [ "$rc" -eq "$1" ] || bad "land ends with $rc, want $1: $(tail -n 3 "$TOY/log")"
}
moved() { # moved <yes|no>: does master hold the tested commit?
    local got=no
    if [ "$(git -C "$TOY/remote.git" rev-parse master)" = "$(jq -r .final "$OUT/result.json")" ]; then got=yes; fi
    [ "$got" = "$1" ] || bad "master moved: $got, want $1"
}
did() { # did <the calls of $TOY/said wanted, on one line>
    local got
    got=$(grep -E '^(comment|unlabel|rerun|check)( |$)' "$TOY/said" | sed 's/^check .*/check/' | paste -sd' ' -)
    [ "$got" = "$1" ] || bad "GitHub was told '$got', want '$1'"
}

with() { mkdir -p "$T/toy-$CASE"; touch "${@/#/$T/toy-$CASE/}"; }     # with <file of $TOY>...
shows() { with "state-$1"; echo -n "$2" > "$T/toy-$CASE/state-$1"; }     # shows <n> <what GitHub shows of it, or nothing>
head_of() { git rev-parse "refs/train/pr/$1"; }

# What the author reads: the step, and the log of that step, whose lines are cut: a comment has a limit.
case_comment() {
    train comment ok1 bad-api ok3; expect "1 3" 2 2 "test api_test_toy.sh"
    printf '%070000d\n' 7 >> "$OUT/$(jq -r '.culprits[0].log' "$OUT/result.json")"
    land 0; moved yes; did "comment 1 comment 3 comment 2 unlabel 2"
    sed -n '/^comment 2$/,/^unlabel/p' "$TOY/said" > "$T/said-$CASE"
    { grep -qF 'Removed from the merge train: **`blz check` fails** on master' "$T/said-$CASE" \
        && grep -qF 'stopped at one step (`test api_test_toy.sh`)' "$T/said-$CASE" && grep -qF "Last 80 lines of the step's log" "$T/said-$CASE" \
        && grep -qF 'asked: test api_test_toy.sh' "$T/said-$CASE"; } || bad "the comment on the culprit: $(cut -c1-300 "$T/said-$CASE")"
    [ "$(wc -L < "$T/said-$CASE")" -le 600 ] || bad "a line of the log goes whole into the comment"
}
# Each kind of refusal: told why, then without its label. One that a checker faulted on keeps it.
case_told() {
    BODY[1]="NO SHAPE" BODY[2]="Fixes #7" BODY[3]=FAULTS BODY[4]=UNREADABLE; BASE_ADDS=row-7 train told ok1 ok2 ok3 ok4 ok5
    land 0; moved yes; did "comment 5 comment 1 unlabel 1 comment 2 unlabel 2 comment 3 comment 4"
    for said in "the rule it broke" "data/row-7" "could not judge this description" "could not judge which issues this closes"; do
        grep -qF "$said" "$TOY/said" || bad "nobody is told '$said'"
    done
    land 0; did "comment 5"         # the faulted ones have been told, for this head
    rm "$TOY"/comments-*; touch "$TOY/unread"; land 1; did "comment 5"
    rm "$TOY/unread"; touch "$TOY/mute"; land 1; did ""
}

# ── What changed while the train ran ──
# One that was to land has new commits, or no label, or GitHub doesn't show it: nothing lands.
case_pushed() {
    local now
    train pushed ok1 ok2
    for now in "OPEN|other|true" "OPEN|$(head_of 2)|false" "CLOSED|$(head_of 2)|true" ""; do
        shows 2 "$now"
        land 0; moved no; did rerun
        grep -qF "$([ -n "$now" ] && echo "#2 changed" || echo "does not show #2")" "$TOY/log" || bad "'$now': it says $(cat "$TOY/log")"
    done
}
# One that was to leave, or to be told something, has new commits: it is not told of the old ones.
# Where GitHub doesn't show it, the run is red. A conflict, which no toy has, is written in.
case_pushed_culprit() {
    local n now rc
    BODY[1]="NO SHAPE" BODY[2]=FAULTS; train pushed-culprit ok1 ok2 bad-api bad-cell ok5; expect 5 "3 4" 3
    jq '.conflicts = [.culprits[0] + {ahead: []}] | .culprits = .culprits[1:]' "$OUT/result.json" > "$OUT/new"; mv "$OUT/new" "$OUT/result.json"
    for now in "OPEN|other|true" ""; do
        for n in 1 2 3 4; do shows "$n" "$now"; done
        rc=0; [ -n "$now" ] || rc=1
        land "$rc"; moved yes; did "comment 5"
        [ "$(grep -c '^::error::GitHub does not show #[1-4],' "$TOY/log")" = $((rc * 4)) ] || bad "'$now': it says $(cat "$TOY/log")"
    done
    rm "$TOY"/state-*; land 0; [ "$(grep -c '^unlabel' "$TOY/said")" = 3 ] || bad "none was to leave: $(cat "$TOY/said")"
}
# Master has moved: it isn't overwritten, and the train runs again.
case_moved() {
    train moved ok1 bad-api; with moves
    land 0; moved no; did rerun
    [ "$(git -C "$TOY/remote.git" log -1 --format=%s master)" = other ] || bad "what others put on master is gone"
}
# A description that closes another issue than when it was judged: nothing lands, it leaves, and the
# others go again.
case_closes_since() {
    train closes-since ok1 ok2; mkdir -p "$T/toy-$CASE"; echo "Fixes #9" > "$T/toy-$CASE/body-2"
    land 0; moved no; did "comment 2 unlabel 2 rerun"
    grep -qF 'then: none; now: #9' "$TOY/said" || bad "it isn't told which: $(cat "$TOY/said")"
}
case_silent() { train silent ok1; mkdir -p "$T/toy-$CASE"; touch "$T/toy-$CASE/silent"; land 1; moved no; did ""; }

# GitHub refuses every comment. What landed has landed, and the others go on. The one to leave keeps
# its label once for this head and master, the reason in a check run and in the run's summary; the
# next time, or where there is no check run, its label goes. The run is red each time.
case_mute() {
    train mute ok1 bad-api; mkdir -p "$T/toy-$CASE"; touch "$T/toy-$CASE/mute"
    land 1; moved yes; did check
    grep -qF '`blz check` fails' "$TOY/said" || bad "the check run holds no reason: $(cat "$TOY/said")"
    grep -qF 'asked: test api_test_toy.sh' "$TOY/summary" || bad "the summary holds no reason: $(cat "$TOY/summary")"
    sed -i 's/ on master .*/ on master another/' "$TOY"/check-*; land 1; did check      # judged on another master: once more
    land 1; did "unlabel 2"
    grep -qF 'asked: test api_test_toy.sh' "$TOY/summary" || bad "the second summary holds no reason: $(cat "$TOY/summary")"
}
case_mute_all() {
    train mute-all ok1 bad-api; mkdir -p "$T/toy-$CASE"; touch "$T/toy-$CASE/mute" "$T/toy-$CASE/no-checks"
    land 1; moved yes; did "unlabel 2"
}
case_mute_rerun() {
    train mute-rerun ok1 ok2; mkdir -p "$T/toy-$CASE"; touch "$T/toy-$CASE/mute"; echo "Fixes #9" > "$T/toy-$CASE/body-2"
    land 1; moved no; did "check rerun"
}
# What a comment that is refused once, and a label that has gone since, change: nothing.
case_flaky() {
    train flaky bad-api ok2; with flaky
    WAITS=0 land 0; moved yes; did "comment 2 comment 1 unlabel 1"
    rm "$TOY"/unlabelled-*; touch "$TOY/label-gone"; land 0; did "comment 2 comment 1"
}
# A label that GitHub keeps is said, and stops nothing.
case_no_unlabel() {
    train no-unlabel bad-api bad-cell ok3; mkdir -p "$T/toy-$CASE"; touch "$T/toy-$CASE/no-unlabel"
    land 1; moved yes; did "comment 3 comment 2 comment 1"
}

# The queue: `gh` lists what is in $TOY/list.json, and shows a pull request as $TOY/pr-<n>.json.
plan() { # plan <the numbers wanted, in order> <the pull request whose label started the run, or "">
    local got rc=0
    cat > "$TOY/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 $2" in
    "pr list") cat "$TOY/list.json" ;;
    "pr view") cat "$TOY/pr-$3.json" ;;
    "api graphql") echo '{"data":{"repository":{"pullRequest":{"body":"","closingIssuesReferences":{"totalCount":0,"nodes":[]}}}}}' ;;
    "api --paginate") echo "2026-01-01T00:00:0$(sed 's|.*/issues/\([0-9]*\)/.*|\1|' <<< "$3")Z" ;;
esac
GH
    chmod +x "$TOY/bin/gh"
    PATH="$TOY/bin:$PATH" EVENT_PR=$2 bash "$HERE/merge_train.sh" plan "$TOY/queue.json" > "$TOY/log" 2>&1 || rc=$?
    [ "$rc" -eq 0 ] || { echo "exit $rc"; return; }
    got=$(jq -r '[.[].number] | join(" ")' "$TOY/queue.json")
    [ "$got" = "$1" ] || bad "the label on '$2': the queue is '$got', want '$1'"
}
shown() { # shown <n> [<jq edit>]: the pull request as GitHub shows it
    jq -nc --argjson n "$1" '{number: $n, headRefOid: "h\($n)", headRefName: "b", headRepositoryOwner: {login: "toy"}, title: "t", isDraft: false, labels: [{name: "merge-ready"}], state: "OPEN", baseRefName: "master"}' | jq -c "${2:-.}"
}
case_label_event() {
    CASE=label-event; export TOY="$T/toy-$CASE"; mkdir -p "$TOY/bin"
    echo '[]' > "$TOY/list.json"
    shown 7 > "$TOY/pr-7.json"; plan 7 7
    grep -q 'listing trails' "$TOY/log" || bad "it isn't said that the listing trails: $(cat "$TOY/log")"
    plan "" ""
    jq -s . <(shown 5) <(shown 7) > "$TOY/list.json"; plan "5 7" 7      # listed: once
    jq -s . <(shown 9) > "$TOY/list.json"; plan "7 9" 7
    echo '[]' > "$TOY/list.json"
    while IFS='|' read -r change said; do
        shown 7 "$change" > "$TOY/pr-7.json"; plan "" 7
        grep -qF "$said" "$TOY/log" || bad "$change: not said why it isn't queued: $(cat "$TOY/log")"
    done <<'SHOWN'
.state = "CLOSED"|it is closed
.baseRefName = "other"|it goes into other
.labels = []|it has lost the label since
.isDraft = true|is a draft
SHOWN
    rm "$TOY/pr-7.json"
    [ "$(plan "" 7)" = "exit 1" ] || bad "GitHub doesn't show the pull request, and the run is green"
}

# A frozen line's names are read off its tag. The checkout may come without it: the train fetches it
# by name, and stops before it judges anyone where the remote has none.
case_line_tag() {
    local CASE=line_tag
    mkdir -p tools src std; cp "$HERE/../../tools/std_surface.sh" tools/
    printf 'fn Blitz_version() -> string\n    return "0.9.1"\nend\n' > src/pkg.blz
    printf 'line 0.9\nbaseline 0.9\n[baseline]\n[current]\n' > std/surface.txt
    git add -A; git commit -qm frozen
    git init -q --bare "$T/tags.git"; git push -q "$T/tags.git" HEAD:refs/heads/master HEAD:refs/pull/1/head
    git clone -q --no-tags "$T/tags.git" "$T/untagged" 2>/dev/null; cd "$T/untagged"
    echo '[{"number": 1}]' > ../queue-tag.json
    fetches() { FETCH_TOKEN=none bash "$HERE/merge_train.sh" fetch ../queue-tag.json > ../log-tag 2>&1; }
    ! fetches || bad "a train starts on a frozen line with no tag"
    grep -q '::error::No pull request was judged' ../log-tag || bad "the train doesn't say why it stops: $(cat ../log-tag)"
    git push -q "$T/tags.git" HEAD:refs/tags/v0.9.0
    fetches || bad "the train doesn't start with the tag on the remote: $(cat ../log-tag)"
    [ "$(git tag -l)" = v0.9.0 ] || bad "the train did not fetch the tag: $(git tag -l)"
    git rev-parse -q --verify refs/train/pr/1 > /dev/null || bad "the train did not fetch the head"
    git tag -d v0.9.0 > /dev/null; sed -i 's/^baseline 0.9/baseline 0.8/' std/surface.txt
    fetches || bad "a line under construction asks for a tag: $(cat ../log-tag)"
    [ -z "$(git tag -l)" ] || bad "a line under construction fetched a tag"
}

# Four at a time, each in a repository of its own.
one() {
    cp -r "$T/repo" "$T/r-$1"; cd "$T/r-$1"
    "$1" > "$T/wrong-$1" 2>&1 || echo "  merge_train_test: $1 stopped (exit $?)" >> "$T/wrong-$1"
}
ran=0
[ $# -gt 0 ] || set -- $(declare -F | awk '{ print $3 }' | grep '^case_')
for c in "$@"; do
    [ "$ran" -lt 4 ] || wait -n || true   # a case that ends makes room for the next
    one "$c" &
    ran=$((ran + 1))
done
wait
cat "$T"/wrong-case_*
if [ -n "$(cat "$T"/wrong-case_*)" ] || [ "$(find "$T" -maxdepth 1 -name 'wrong-case_*' | wc -l)" -ne "$ran" ]; then echo "✗ merge_train_test: what is above is wrong"; exit 1; fi
echo "✓ merge_train_test: $ran cases — a red batch lands without its culprit after one gate more where a step names it, by halves where none does; a red master blames nobody; only trees gated whole land; whoever leaves is told why, or the run is red"
