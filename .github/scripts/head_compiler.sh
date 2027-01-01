#!/usr/bin/env bash
# own tree: the one compile names the measured tree, the working directory.
#
# HEAD's own compiler, for a workflow that MEASURES a tree rather than judging
# it: build/output.c is the C that HEAD's compiler emits for its own source (a
# fixpoint), and build/blitzc is that C linked at -O2.
#
# WHY. Blitz is self-hosted: a compiler is built from the C an earlier compiler
# emitted — a seed — and only a seed whose compiler accepts HEAD's source can
# start the chain. The floating `blitz-checkpoint` tag is not such a seed for
# every HEAD: CI moves it on every push to master, so a run that starts after
# master moved — a re-run, a schedule GitHub delays by hours, a dispatch on an
# older ref — checks out an older HEAD than the tag was built from. The newer
# compiler then rejects the older source (std/ calling a function the newer
# std/ no longer declares: #767, the 2026-11-22 ablation re-run), and a run
# that measures nothing fails at its build with an error about Blitz source.
# The seed that always fits is HEAD's own C, and the gate keeps it: every tree
# it passes is recorded as the artifact `verified-tree-<tree>` for 14 days.
#
# THE SEED, in order:
#   1. the verified output.c of HEAD's own tree (the artifact above, uploaded
#      by a run of this repository — never by a fork's), when GH_TOKEN and
#      GITHUB_REPOSITORY are set and one is kept;
#   2. otherwise `blitz-checkpoint`, also where GitHub refuses the question (a
#      token without `actions: read`): a refusal is said as one, and is not
#      the end of a run that can build without the answer (#2028, #2029).
#   --seed <ref> takes the seed from <ref>:build/output.c and nothing else —
#   checkpoint-health.yml's question is whether the published seed itself
#   still bootstraps HEAD.
#
# THE CHAIN. Round <n> links round <n-1>'s C and compiles HEAD's src/ with it;
# two rounds that emit the same C are a fixpoint, which is what a seed must
# reach: HEAD's own C converges in round 1, an older checkpoint in round 3.
# The seed is linked with the lib/ of the commit it was emitted from
# (blitz_gate.sh --runtime-of), and what a round emits with HEAD's.
# Every round's compiler only emits C, so it is linked at -O0 (as
# blitz_gate.sh's intermediate is); the compiler left in build/ is linked at
# -O2, the build `blz rebuild` makes.
#
# A seed that cannot build HEAD fails naming the seed, the source it was built
# from, and whether that source is an ancestor of HEAD — a seed built from a
# LATER commit is the one this script exists to avoid, and says so.
#
# Not the gate: blitz_gate.sh is the verdict of a tree (ci.yml, the merge
# train, release.yml) and runs `blz check` after its own bootstrap; this builds
# a compiler and judges nothing. tools/lint_gate_workflows.sh (W4) holds every
# other workflow to one of the two: none reads a seed's output.c itself.
#
# Usage (from the repository root):
#   .github/scripts/head_compiler.sh [--seed <ref>]
set -euo pipefail
# The one place that knows how the compiler's own source is compiled: the
# measured tree's tools/blzc.sh, found like every helper below from the working
# directory, never from this script's own path (a copy may run from elsewhere).
BLZC_SH="$PWD/tools/blzc.sh"

forced=""
if [ "${1:-}" = --seed ]; then
    forced=${2:?usage: head_compiler.sh [--seed <ref>]}
elif [ $# -gt 0 ]; then
    echo "usage: head_compiler.sh [--seed <ref>]" >&2
    exit 2
fi

. tools/cflags.sh
# On a runner that shares its machine, the build below waits for one of its
# heavy slots, and the job keeps it to its end (heavy_slot.sh).
. .github/scripts/heavy_slot.sh
blz_heavy_slot
head=$(git rev-parse HEAD)
tree=$(git rev-parse 'HEAD^{tree}')
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

seed_from_ref() { # <ref> — the seed is <ref>:build/output.c; its source, off the snapshot's subject
    local ref=$1
    if ! git rev-parse -q --verify "$ref^{commit}" >/dev/null; then
        echo "::error::The seed '$ref' is not in this clone — there is nothing to bootstrap from."
        exit 1
    fi
    git show "$ref:build/output.c" > "$stage/round0.c"
    .github/scripts/blitz_gate.sh --runtime-of "$ref" "$stage/seed" || exit 1
    lib="$stage/seed/lib"
    seed_name="$ref ($(git rev-parse --short "$ref^{commit}"))"
    seed_src=$(git log -1 --format=%s "$ref" | sed -nE 's/.*\(src @ ([0-9a-f]+)\).*/\1/p')
}

seed_name="" seed_src="" lib=lib
if [ -n "$forced" ]; then
    seed_from_ref "$forced"
else
    # Three ends: a C of this tree is kept, none is, or nobody said (no token, or one that may not
    # read artifacts). The third is no answer: it is told as what it is, and the checkpoint is the
    # seed, as where nothing is kept.
    run_id="" why="is kept"
    if [ -z "${GH_TOKEN:-}" ] || [ -z "${GITHUB_REPOSITORY:-}" ]; then
        why="was looked up (no GH_TOKEN and GITHUB_REPOSITORY)"
    elif ! run_id=$(gh api "repos/$GITHUB_REPOSITORY/actions/artifacts?name=verified-tree-$tree&per_page=20" \
                   --jq '[.artifacts[] | select((.expired | not) and .workflow_run.head_repository_id == .workflow_run.repository_id)][0].workflow_run.id // empty' 2> "$stage/refused"); then
        run_id="" why="could be looked up"
    elif [ -n "$run_id" ] && ! gh run download "$run_id" -R "$GITHUB_REPOSITORY" -n "verified-tree-$tree" -D "$stage/verified" 2> "$stage/refused"; then
        why="could be fetched from run $run_id" run_id=""
    fi
    if [ -s "$stage/refused" ] && [ -z "$run_id" ]; then
        echo "::warning::GitHub refused the question for a verified output.c of HEAD's tree, which says nothing of whether one is kept: $(tr '\n' ' ' < "$stage/refused")"
    fi
    if [ -n "$run_id" ]; then
        cp "$stage/verified/output.c" "$stage/round0.c"
        seed_name="the verified output.c of HEAD's tree $tree (run $run_id)"
        seed_src=$head
    else
        echo "no verified output.c of HEAD's tree $tree $why — seeding from blitz-checkpoint"
        seed_from_ref blitz-checkpoint
    fi
fi
[ -s "$stage/round0.c" ] || { echo "::error::The seed $seed_name holds no output.c."; exit 1; }
echo "seed: $seed_name — $(wc -l < "$stage/round0.c") lines, built from ${seed_src:-an unnamed source}"

# Where the seed's source stands to HEAD: the explanation a failed round gives.
relation() {
    if [ -z "$seed_src" ]; then
        echo "its snapshot names no source commit"
    elif ! git rev-parse -q --verify "$seed_src^{commit}" >/dev/null; then
        echo "its source $seed_src is not in this clone (a shallow checkout cannot tell how it stands to HEAD)"
    elif git merge-base --is-ancestor "$seed_src" "$head"; then
        echo "its source $seed_src is HEAD or an ancestor of it"
    elif git merge-base --is-ancestor "$head" "$seed_src"; then
        echo "its source $seed_src is LATER than HEAD $head: master moved after this run's commit (a re-run or a delayed run), and the newer compiler need not accept older source. Run the workflow again on master, or within 14 days of the commit, when its verified output.c is still kept"
    else
        echo "its source $seed_src is not on HEAD's history (built from another branch)"
    fi
}

prev="$stage/round0.c"
for round in 1 2 3; do
    gcc $BLZ_CSEM -I "$lib" "$prev" -o "$stage/blitzc" -O0 -lm -w
    if ! BLITZ_HOME="$PWD" "$BLZC_SH" --c-only "$stage/blitzc" run src/main.blz "$stage/round$round.c" > "$stage/round$round.log" 2>&1; then
        echo "::error::HEAD's source does not build from the seed $seed_name: round $round, compiled by $([ "$round" -eq 1 ] && echo "the seed's compiler" || echo "round $((round - 1))'s compiler"), fails — $(relation)."
        tail -n 40 "$stage/round$round.log"
        exit 1
    fi
    if cmp -s "$prev" "$stage/round$round.c"; then
        mkdir -p build
        cp "$stage/round$round.c" build/output.c
        gcc $BLZ_CSEM $BLZ_CSIZE -I lib build/output.c -o build/blitzc -O2 -lm -w
        # What `blz run` and `blz test` run programs with, in a tree that has it: this script is also run on
        # commits from before it.
        [ ! -f tools/run/make.sh ] || tools/run/make.sh
        echo "HEAD's compiler ($head): a fixpoint in round $round, $(wc -l < build/output.c) lines — $(build/blitzc --version)"
        exit 0
    fi
    prev="$stage/round$round.c" lib=lib
done
echo "::error::HEAD's compiler does not reach a fixpoint from the seed $seed_name: its C still changes in round 3."
exit 1
