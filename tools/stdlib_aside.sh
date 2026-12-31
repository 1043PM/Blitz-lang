#!/usr/bin/env bash
#
# SET std/ + lib/ ASIDE AND PUT BACK EXACTLY THOSE BYTES — WITHOUT THE STASH.
#
# WHY. `blitz.sh rebuild`'s bootstrap dance (docs/ai/skills/08_bootstrap_dance.md)
# rebuilds the compiler against HEAD's std/ and lib/, then restores the
# checkout's own. It used `git stash push` / `git stash pop`, but refs/stash
# belongs to the repository and every worktree shares it: a pop takes whichever
# entry is on top. Two worktrees dancing at once (A pushes, B pushes, A pops)
# swapped their uncommitted std/ and lib/ changes (#491), and each rebuild then
# failed on the other one's FFI declaration.
#
# WHAT. `save` writes two diffs into <dir> — HEAD→working tree and HEAD→index,
# std/ and lib/ only — and checks those paths out at HEAD. `restore` checks
# them out at HEAD again (so it is safe after an interrupted save) and applies
# the two diffs: the working tree from the first, the index from the second.
# <dir> belongs to one checkout (blitz.sh puts it under its build/), so nothing
# another worktree does can reach it, and the restored bytes are the saved ones.
# Untracked files are left where they are, as `git stash push` left them.
#
# Usage:  tools/stdlib_aside.sh save <repo> <dir>      exit 2: nothing to set aside
#         tools/stdlib_aside.sh restore <repo> <dir>   removes <dir> once restored
#         tools/stdlib_aside.sh --self-test            two worktrees, overlapping
set -uo pipefail

PATHS=(std/ lib/)

aside_diff() {   # <repo> [--cached]
    local repo=$1; shift
    git -C "$repo" diff --binary --no-color --no-ext-diff --no-textconv \
        --src-prefix=a/ --dst-prefix=b/ "$@" HEAD -- "${PATHS[@]}"
}

aside_save() {   # <repo> <dir>
    local repo=$1 dir=$2
    rm -rf "$dir" && mkdir -p "$dir" || return 1
    if ! aside_diff "$repo" > "$dir/tree.diff" || ! aside_diff "$repo" --cached > "$dir/index.diff"; then
        rm -rf "$dir"; echo "stdlib_aside: could not diff std/ and lib/ in $repo" >&2; return 1
    fi
    if [ ! -s "$dir/tree.diff" ] && [ ! -s "$dir/index.diff" ]; then
        rm -rf "$dir"; return 2
    fi
    git -C "$repo" checkout --no-overlay -q HEAD -- "${PATHS[@]}" && return 0
    echo "stdlib_aside: could not check out HEAD's std/ and lib/ in $repo — restoring" >&2
    aside_restore "$repo" "$dir"; return 1
}

aside_restore() {   # <repo> <dir>
    local repo=$1 dir=$2
    # Without both diffs this is not a saved aside: checking out HEAD would
    # discard the changes, not restore them.
    if [ ! -f "$dir/tree.diff" ] || [ ! -f "$dir/index.diff" ]; then
        echo "stdlib_aside: $dir holds no saved std/ + lib/ — nothing restored, nothing touched" >&2; return 1
    fi
    git -C "$repo" checkout --no-overlay -q HEAD -- "${PATHS[@]}" \
        && { [ ! -s "$dir/tree.diff" ] || git -C "$repo" apply --binary "$dir/tree.diff"; } \
        && { [ ! -s "$dir/index.diff" ] || git -C "$repo" apply --cached --binary "$dir/index.diff"; } \
        && { rm -rf "$dir"; return 0; }
    echo "stdlib_aside: could not restore std/ + lib/ in $repo — they are safe in $dir; on HEAD's std/ and lib/ run" >&2
    echo "  git apply --binary $dir/tree.diff && git apply --cached --binary $dir/index.diff" >&2
    return 1
}

# The state a restore must reproduce: both diffs and every tracked byte's hash.
state_of() {   # <repo>
    { aside_diff "$1"; echo '--- index'; aside_diff "$1" --cached; } | sha256sum
}

self_test() (
    local t fails=0
    t="$(mktemp -d)" || return 1
    trap 'rm -rf "$t"' EXIT
    git init -q "$t/repo" && cd "$t/repo" || return 1
    git config user.email t@t; git config user.name t; git config commit.gpgsign false
    mkdir -p std lib src
    printf 'fn a()\nend\n' > std/a.blz; printf 'fn b()\nend\n' > std/b.blz; printf 'x\n' > lib/p.h; printf 'main\n' > src/m.blz
    git add -A && git commit -qm base
    git worktree add -q "$t/A" 2>/dev/null; git worktree add -q "$t/B" 2>/dev/null

    # Each worktree holds a stash entry of its own and different std/ + lib/
    # changes: an unstaged edit, a staged edit, a staged new file, a deletion.
    local w
    for w in A B; do
        cd "$t/$w" || return 1
        printf '%s\n' "unrelated $w" >> src/m.blz
        git stash push -q -m "own-$w" -- src/m.blz
        if [ "$w" = A ]; then printf 'fn A()\n' >> std/a.blz; else git rm -q std/a.blz; fi
        printf '%s staged\n' "$w" >> lib/p.h; git add lib/p.h; printf '%s unstaged\n' "$w" >> lib/p.h
        printf '%s\n' "$w" > "std/new_$w.blz"; git add "std/new_$w.blz"
    done
    local before_a before_b stashes
    before_a="$(state_of "$t/A")"; before_b="$(state_of "$t/B")"
    stashes="$(git -C "$t/repo" stash list --format='%H %gs')"

    # The interleaving that swapped them through the stash: A sets aside, B
    # sets aside, A restores, B restores.
    aside_save "$t/A" "$t/A/build/.aside" || { echo "  save A failed"; fails=1; }
    aside_save "$t/B" "$t/B/build/.aside" || { echo "  save B failed"; fails=1; }
    for w in A B; do
        [ -z "$(git -C "$t/$w" status --porcelain -uno -- "${PATHS[@]}")" ] || { echo "  save left $w's std/ + lib/ dirty"; fails=1; }
    done
    aside_restore "$t/A" "$t/A/build/.aside" || { echo "  restore A failed"; fails=1; }
    aside_restore "$t/B" "$t/B/build/.aside" || { echo "  restore B failed"; fails=1; }
    [ "$(state_of "$t/A")" = "$before_a" ] || { echo "  A's std/ + lib/ (tree or index) changed across the dance"; fails=1; }
    [ "$(state_of "$t/B")" = "$before_b" ] || { echo "  B's std/ + lib/ (tree or index) changed across the dance"; fails=1; }
    [ "$(git -C "$t/repo" stash list --format='%H %gs')" = "$stashes" ] || { echo "  the shared stash changed"; fails=1; }
    [ ! -e "$t/A/build/.aside" ] && [ ! -e "$t/B/build/.aside" ] || { echo "  a restore left its directory"; fails=1; }

    # Nothing to set aside is its own answer, and touches nothing.
    git -C "$t/repo" worktree add -q "$t/C" 2>/dev/null
    aside_save "$t/C" "$t/C/build/.aside"; [ $? -eq 2 ] || { echo "  a clean std/ + lib/ was not answered with exit 2"; fails=1; }

    # A restore with nothing saved refuses and leaves the changes alone.
    printf 'dirty\n' >> "$t/C/lib/p.h"
    aside_restore "$t/C" "$t/C/build/.never" 2>/dev/null && { echo "  a restore with nothing saved succeeded"; fails=1; }
    grep -q dirty "$t/C/lib/p.h" || { echo "  a restore with nothing saved discarded the changes"; fails=1; }

    # Control: the same interleaving through the stash, as the dance did it,
    # must be seen to swap — or the comparison above could not fail.
    for w in A B; do git -C "$t/$w" stash push -q -- "${PATHS[@]}"; done
    git -C "$t/A" stash pop -q 2>/dev/null
    git -C "$t/B" stash pop -q 2>/dev/null
    [ "$(state_of "$t/A")" != "$before_a" ] || { echo "  control: the stash interleaving did not disturb A — the check is vacuous"; fails=1; }

    [ "$fails" -eq 0 ] && echo "stdlib_aside self-test: two overlapping worktrees each keep their own std/ + lib/; the stash control swaps"
    return "$fails"
)

case "${1:-}" in
    save)        [ $# -eq 3 ] || { echo "usage: $0 save <repo> <dir>" >&2; exit 1; }; aside_save "$2" "$3" ;;
    restore)     [ $# -eq 3 ] || { echo "usage: $0 restore <repo> <dir>" >&2; exit 1; }; aside_restore "$2" "$3" ;;
    --self-test) self_test ;;
    *)           echo "usage: $0 save|restore <repo> <dir> | --self-test" >&2; exit 1 ;;
esac
