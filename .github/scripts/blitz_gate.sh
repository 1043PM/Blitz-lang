#!/usr/bin/env bash
# own tree: each compile names its own, the stage of a round or this one.
#
# THE merge gate: bootstrap the compiler from a verified seed, then `blz check`.
#
# Blitz is self-hosted, so there is no third-party compiler that can build it.
# The seed is `build/output.c` as recorded on the `blitz-checkpoint` tag (a
# synthetic parentless commit; see tools/checkpoint_snapshot.sh). gcc builds the
# seed compiler; `blz check` then rebuilds HEAD with it and lets the fixpoint
# gate converge the seed onto HEAD — a round-1 mismatch rebuilds once more with
# the new binary as the emitter, and is detected by one self-compile before the
# suite, so the FULL suite runs once, on the converged binary. A round-2
# mismatch is a genuine non-fixpoint and fails.
#
# A tree the seed cannot build — a compiler change whose own source only the
# changed compiler accepts — names an intermediate commit with a
# `Bootstrap-via: <commit>` trailer on its head commit: an ancestor the seed CAN
# build. The gate builds that commit's compiler from the seed, converges it on
# its own source, and uses its C as the seed of HEAD; the full check then runs
# on HEAD as always. The intermediate is only a seed: its own suite is not run.
#
# A SEED IS LINKED WITH THE RUNTIME IT WAS EMITTED FOR. A seed is what a
# compiler emits for its own source, so it calls the runtime (lib/) of that
# source: HEAD may have taken out a function that it still uses, or changed a
# struct that it builds. Every link of a seed here is given the lib/ of the
# commit it was emitted from, and HEAD's own C is linked with HEAD's.
#
# Every workflow that judges a tree runs this, and only this, as its verdict:
#   ci.yml           — on a push to master whose tree no run verified, and by hand
#   merge-train.yml  — once per batch of `merge-ready` pull requests (the gate)
#   release.yml      — on the tagged commit, before it is published
# One script, so they cannot drift apart (tools/lint_gate_workflows.sh). The
# toolchain it needs (git identity, wasm32-wasip1) is the composite action
# .github/actions/blitz-gate-setup.
#
# Usage (from the repository root):
#   .github/scripts/blitz_gate.sh [seed-ref [via]]
#     seed-ref defaults to blitz-checkpoint. The merge train passes the commit
#     the tag named when the train started, because `blz check` moves the LOCAL
#     tag and every tree in one train must start from the same seed.
#     via is the intermediate: the merge train passes the one the pull
#     request's head names ("" for none), because the commit it gates is its own
#     merge commit. Left out, it is the one HEAD names.
#   .github/scripts/blitz_gate.sh --via-of <commit>
#     prints the intermediate <commit> names (nothing when it names none), or
#     fails saying why it is refused. The merge train asks this of each head.
#   .github/scripts/blitz_gate.sh --ask <seed> build | phase <id> | test <name>...
#     one step of the check on the tree as it stands, and no verdict of the tree
#     (merge_train.sh, alone_red): `build` builds the compiler and stops; `phase`
#     runs that phase (`blz check --only`), `test` those tests of the suite, by
#     the suite's own runner. A test the tree does not have is no failure of it.
#     exit 0 it passes, 1 it fails, 4 no answer: it is no step that runs alone, or
#     it could not look at all it is asked (tools/unchecked.sh). The tree's compiler is built from <seed>, to its fixpoint, but for a text phase, which
#     the gate runs before it builds one.
#   .github/scripts/blitz_gate.sh --runtime-of <seed> <dir>
#     puts the lib/ that <seed>'s C was emitted for into <dir>, or fails saying
#     why it has none (head_compiler.sh asks this).
#   .github/scripts/blitz_gate.sh --minutes
#     prints how many minutes one gate is given (GATE_MINUTES).
#   .github/scripts/blitz_gate.sh --helpers
#     says whether the gate finds every helper it runs in the working tree: exit
#     0, or 3 naming what is missing. A gate run asks it first.
# Replaces build/ wholesale: the gate always starts from the seed alone.
set -euo pipefail

# THE GATE'S HELPERS ARE THE GATED TREE'S, found from the working directory (the
# root of that tree) and never from this script's own path: the merge train runs
# a copy of it pinned outside every checkout, where `../../tools` is nothing
# (#1266: each pull request with an intermediate was refused). tools/blzc.sh, the
# one place that knows how the compiler's own source is compiled, is named by an
# absolute path because build_via changes directory.
BLZC_SH="$PWD/tools/blzc.sh"

# A tree without one of them cannot be judged: exit 3, before anything is built.
# The merge train asks this of master before it gates a pull request (--helpers).
helpers() {
    local h missing=''
    for h in tools/cflags.sh .github/scripts/heavy_slot.sh; do [ -f "$h" ] || missing+=" $h"; done
    [ -x "$BLZC_SH" ] || missing+=" tools/blzc.sh"
    [ -x ./blitz.sh ] || missing+=" blitz.sh"
    [ -n "$missing" ] || return 0
    echo "::error::The gate cannot run in $PWD: the tree lacks what the gate runs —$missing. Nothing was built or judged."
    return 3
}

TRAILER=Bootstrap-via

# What one gate is given, in minutes: the least time limit of a job that runs one (W13 of
# tools/lint_gate_workflows.sh), and the merge train says when a gate takes over half of
# it. Two limits typed by hand, 45 and 30, were below the 43 to 74 minutes that the gate
# took in the trains of 2026-12-27 (#2000).
GATE_MINUTES=180

# The intermediate <commit> names, as a full commit id. Refused when the trailer
# is given more than once, names no commit, or names one that is not an
# ancestor of <commit>: the intermediate is part of the history being landed.
via_of() {
    local head=$1 name c
    local -a names=()
    mapfile -t names < <(git log -1 --format="%(trailers:key=$TRAILER,valueonly)" "$head" | sed '/^[[:space:]]*$/d')
    if [ "${#names[@]}" -eq 0 ]; then return 0; fi
    if [ "${#names[@]}" -gt 1 ]; then
        echo "::error::$head names ${#names[@]} '$TRAILER:' commits (${names[*]}); a head names at most one intermediate." >&2
        return 1
    fi
    name=${names[0]//[[:space:]]/}
    if ! c=$(git rev-parse -q --verify "$name^{commit}"); then
        echo "::error::'$TRAILER: $name' on $head names no commit in this clone." >&2
        return 1
    fi
    if ! git merge-base --is-ancestor "$c" "$head"; then
        echo "::error::'$TRAILER: $name' on $head is refused: $c is not an ancestor of $head. The intermediate must be a commit of the history being landed." >&2
        return 1
    fi
    printf '%s\n' "$c"
}

# The lib/ that <seed>'s C was emitted for, as <dir>/lib. A seed holds
# build/output.c alone, and its subject names the commit that C was emitted
# from (tools/checkpoint_snapshot.sh, and seed_commit in merge_train.sh). One
# that names none is refused: any other lib/ would be a guess.
runtime_of() {
    local seed=$1 dir=$2 src c
    src=$(git log -1 --format=%s "$seed" | sed -nE 's/.*\(src @ ([0-9a-f]+)\).*/\1/p')
    if [ -z "$src" ]; then
        echo "::error::The seed '$seed' does not name the commit it was emitted from ('(src @ <commit>)' in its subject), so nothing says which lib/ its C is linked with." >&2
        return 1
    fi
    if ! c=$(git rev-parse -q --verify "$src^{commit}"); then
        echo "::error::The seed '$seed' was emitted from $src, which is not in this clone: the lib/ its C is linked with is that commit's. Fetch the whole history." >&2
        return 1
    fi
    mkdir -p "$dir"
    git archive "$c" lib | tar -x -C "$dir"
}

if [ "${1:-}" = --runtime-of ]; then
    runtime_of "${2:?usage: blitz_gate.sh --runtime-of <seed> <dir>}" "${3:?usage: blitz_gate.sh --runtime-of <seed> <dir>}"
    exit 0
fi
if [ "${1:-}" = --minutes ]; then echo "$GATE_MINUTES"; exit 0; fi
if [ "${1:-}" = --via-of ]; then
    via_of "${2:?usage: blitz_gate.sh --via-of <commit>}"
    exit 0
fi
helpers || exit $?
if [ "${1:-}" = --helpers ]; then exit 0; fi

asked=()
if [ "${1:-}" = --ask ]; then
    seed=${2:?usage: blitz_gate.sh --ask <seed> build|phase <id>|test <name>...}; via=
    asked=("${@:3}")
    case "${asked[0]:-} ${#asked[@]}" in
        "build 1"|"phase 2"|test\ [2-9]*|test\ 1[0-9]*) : ;;
        *) echo "blitz_gate.sh --ask: '${asked[*]}' is no question" >&2; exit 4 ;;
    esac
    if [ "${asked[0]}" = phase ] && ! python3 tools/check_order.py --only "${asked[1]}"; then
        exit 4
    fi
else
    seed="${1:-blitz-checkpoint}"
    if [ "$#" -ge 2 ]; then via=$2; else via=$(via_of HEAD); fi
fi

if ! git rev-parse -q --verify "$seed^{commit}" >/dev/null; then
    echo "::error::The seed '$seed' is not in this clone — there is nothing to bootstrap from."
    echo "::error::For the 'blitz-checkpoint' tag, fix from a healthy local checkout:  git push origin blitz-checkpoint"
    exit 1
fi
if [ -n "$via" ] && ! git merge-base --is-ancestor "$via" HEAD; then
    echo "::error::The intermediate '$via' is not an ancestor of HEAD ($(git rev-parse HEAD))."
    exit 1
fi

. tools/cflags.sh
# On a runner that shares its machine, the build below waits for one of its
# heavy slots, and the job keeps it to its end (heavy_slot.sh).
. .github/scripts/heavy_slot.sh
blz_heavy_slot

# The compiler of <via>, built from the seed and converged on its own source:
# each round compiles <via>'s src/ with the compiler of the round before, and
# two rounds that emit the same C are a fixpoint. That C is left as <out>, and
# the lib/ it calls as <runtime>/lib. It is a seed and is judged by nobody, so
# the lifetime model is left out (--c-only). The seed's C is linked with its own
# runtime, and what a round emits for <via>'s source with <via>'s.
# Every compiler here only emits C, and none runs the lifetime model, so each is
# linked at -O0, in a tenth of -O2's time.
build_via() (
    local seed=$1 via=$2 out=$3 runtime=$4 stage prev round lib
    stage=$(mktemp -d)
    trap 'rm -rf "$stage"' EXIT
    git archive "$via" | tar -x -C "$stage"
    git show "$seed:build/output.c" > "$stage/round0.c"
    runtime_of "$seed" "$stage/seed" || return 1
    prev="$stage/round0.c" lib="$stage/seed/lib"
    for round in 1 2 3; do
        gcc $BLZ_CSEM -I "$lib" "$prev" -o "$stage/blitzc" -O0 -lm -w
        if ! (cd "$stage" && BLITZ_HOME="$stage" "$BLZC_SH" --c-only ./blitzc run src/main.blz "$stage/round$round.c") > "$stage/round$round.log" 2>&1; then
            echo "::error::The intermediate $via does not build: round $round, its source compiled by $([ "$round" -eq 1 ] && echo "the seed" || echo "round $((round - 1))'s compiler"), fails."
            tail -n 40 "$stage/round$round.log"
            rm -rf "$stage"
            return 1
        fi
        if cmp -s "$prev" "$stage/round$round.c"; then
            echo "intermediate $via: converged in round $round ($(wc -l < "$stage/round$round.c") lines)"
            cp "$stage/round$round.c" "$out"
            mkdir -p "$runtime"; cp -R "$stage/lib" "$runtime/lib"
            rm -rf "$stage"
            return 0
        fi
        prev="$stage/round$round.c" lib="$stage/lib"
    done
    echo "::error::The intermediate $via does not reach a fixpoint: its compiler's C still changes in round 3."
    rm -rf "$stage"
    return 1
)

# The question of --ask, on the tree as it stands. The compiler is built in the tree
# and at the path the check builds it at, so that a tree whose C is the seed's says so
# in one round (the C holds the path of its source). It is linked for the C
# it emits, a fraction of -O2's time, but for a phase, which may compile thousands of programs with it.
ask() {
    local kind=$1 only round lib=build/seed_runtime/lib; shift
    # `build` asks whether the tree's source is accepted; the others ask it of
    # nobody, and need the compiler (tools/blzc.sh, --c-only).
    # A round that runs it links its compiler as the seed below is linked.
    local -a c_only=(--c-only)
    local opt=-O0
    if [ "$kind" = build ]; then c_only=(); opt=-Og; fi
    rm -rf build
    mkdir -p build
    git show "$seed:build/output.c" > build/output.c
    runtime_of "$seed" build/seed_runtime || return 1
    if [ "$kind" != phase ] || [ "$(awk -F'\t' -v p="$1" '$1 == p { print $2 }' tools/check_order.tsv)" != text ]; then
        for round in 1 2 3 none; do
            if [ "$round" = none ]; then echo "::error::The tree's compiler does not reach a fixpoint: its C still changes in round 3."; return 1; fi
            gcc $BLZ_CSEM -I "$lib" build/output.c -o build/blitzc "$opt" -lm -w || return 1
            if ! BLITZ_HOME="$PWD" "$BLZC_SH" ${c_only[@]+"${c_only[@]}"} build/blitzc run "$PWD/src/main.blz" build/next.c > build/round.log 2>&1; then
                echo "::error::The tree's compiler does not build: round $round fails."
                tail -n 40 build/round.log
                return 1
            fi
            if cmp -s build/output.c build/next.c; then break; fi
            mv build/next.c build/output.c
            lib=lib
        done
        # A tree whose C is the seed's may still have a lib/ of its own, and its compiler is linked with that one.
        if [ "$lib" != lib ] && [ "$kind" != phase ] && ! diff -rq "$lib" lib > /dev/null; then
            gcc $BLZ_CSEM -I lib build/output.c -o build/blitzc "$opt" -lm -w || return 1
        fi
        rm -f build/next.c build/round.log
        echo "tree's compiler: converged in round $round ($(wc -l < build/output.c) lines)"
        if [ "$kind" = phase ]; then
            gcc $BLZ_CSEM $BLZ_CSIZE -I lib build/output.c -o build/blitzc -O2 \
                $(if declare -F blz_lto_flags > /dev/null; then blz_lto_flags gcc; fi) -lm -w || return 1
        fi
        # The generated files the check would find rewritten (blitz.sh, ck_rebuild).
        if [ -n "${BLITZ_REGEN_HOOK:-}" ]; then bash -c "$BLITZ_REGEN_HOOK" || return 1; fi
    else
        gcc $BLZ_CSEM -I "$lib" build/output.c -o build/blitzc -O0 -lm -w || return 1
    fi
    rm -rf build/seed_runtime
    case "$kind" in
        phase) ./blitz.sh check --only="$1" || return $(($? == 3 ? 4 : 1)) ;;
        test)
            only="$PWD/build/asked_tests"
            printf '%s\n' "$@" > "$only"
            # One at a time when they are few: a width would first measure what a
            # self-build holds (tools/fanout.sh), which takes longer than they do.
            if [ $# -le 4 ]; then export BLITZ_TEST_JOBS=1; fi
            BLITZ_VERIFY_STRICT=1 BLITZ_TEST_ONLY="$only" ./blitz.sh test || return $(($? == 3 ? 4 : 1)) ;;
    esac
}
if [ "${#asked[@]}" -gt 0 ]; then
    echo "asked of $(git rev-parse --short HEAD): ${asked[*]}"
    ask "${asked[@]}" || exit $?
    exit 0
fi

# The tag that a frozen line's names are read off, where the checkout came without it. The check
# says what follows when there is none.
if [ -x tools/std_surface.sh ]; then tools/std_surface.sh --fetch-tag || true; fi

rm -rf build
mkdir -p build
# EVIDENCE(contrib-train): the seed is build/output.c of the checkpoint
if [ -n "$via" ]; then
    echo "seed output.c ($seed): $(git show "$seed:build/output.c" | wc -l) lines, through the intermediate $via ($TRAILER)"
    build_via "$seed" "$via" build/output.c build/seed_runtime
else
    git show "$seed:build/output.c" > build/output.c
    runtime_of "$seed" build/seed_runtime
    echo "seed output.c ($seed): $(wc -l < build/output.c) lines"
fi
# The seed compiler's one job is to emit HEAD's C once: `blz check` rebuilds
# before anything else runs, so nothing is ever judged by this binary, and the C
# it emits is the same at any level. That one compile runs the lifetime model
# over the whole compiler: linked at -Og the two take 84 s, at -O0 30 s and some
# two minutes more, at -O1 105 s (2026-12-26).
# EVIDENCE(contrib-train): gcc builds a compiler from it
gcc $BLZ_CSEM -I build/seed_runtime/lib build/output.c -o build/blitzc -Og -lm -w
rm -rf build/seed_runtime
build/blitzc --version

# rebuild (self-compile -> gcc -> test suite -> API tests -> fixpoint gate ->
# checkpoint) + lint-docs + lint-preamble + doc snippets + rosetta.
# EVIDENCE(contrib-train): and that compiler runs blz check on the tree
# EVIDENCE(readme-train-gates): the gate the train runs on the combined tree is blz check
./blitz.sh check
