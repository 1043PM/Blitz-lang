#!/usr/bin/env bash
#
# WHAT A COMPILER WAS BUILT FROM — READ OFF GIT WHEN IT IS LINKED, NEVER TYPED.
#
# WHY. `Blitz_version()` (src/pkg.blz) is the language LINE: typed by hand,
# held by a gate (tools/std_surface.sh), and the same for every commit of the
# line — 337 commits of 0.8 all answered `0.8.0` (#234). A build's identity
# cannot live in the tree: a commit cannot contain its own hash, the fixpoint
# gate compares the C two generations emit, and ci.yml reuses a verified
# output.c by TREE hash — so the tree and the C are the same whoever builds
# them, and the identity is a fact of the LINK. `blitz.sh rebuild` passes what
# this prints as -DBLITZ_BUILD_ID="…"; the runtime holds it (lib/preamble.h,
# OS_buildId), and `blz --version` prints the line plus it:
# `blitz 0.13.1+442.gf7d9bf48.dirty`.
#
# WHAT, for the tree at <dir> (default: this script's repository):
#   <n>.g<short>          n commits past the last release tag (v<x.y.z>), at <short>
#   <n>.g<short>.dirty    …with uncommitted changes to tracked files
#   g<short>[.dirty]      no release tag is reachable (a shallow clone, a fork);
#                         a `v*` tag that is not v<x.y.z> (`v1`) is not a release
#   (empty)               not a git work tree, or exactly a clean release tag:
#                         the line alone names the build, and it equals the tag
#
# `.dirty` reads tracked files only: an untracked file is not a change to what
# was built from.
#
# THE RELEASE BEFORE ONE: `--previous <tag>` prints the greatest release tag
# (v<x.y.z>, the same shape) whose version is below <tag>'s, or nothing. The
# release notes start there. Versions are compared component by component as
# NUMBERS: v0.10.0 follows v0.9.0, and `v1` — not a release — is never one.
#
# Usage:  tools/build_id.sh [<dir>]                    prints the identity; always exits 0
#         tools/build_id.sh --previous <tag> [<dir>]   the release before <tag>; always exits 0
#         tools/build_id.sh --self-test                each answer above, demonstrated
set -uo pipefail

RELEASE_TAG='v[0-9]*.[0-9]*.[0-9]*'   # the shape release.yml publishes: v<Blitz_version()>

build_id() {    # <dir>  -> prints the identity of the tree at <dir>
    local dir="$1" short tag n dirt id
    git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
    short=$(git -C "$dir" rev-parse --short HEAD 2>/dev/null) || return 0
    tag=$(git -C "$dir" describe --tags --match "$RELEASE_TAG" --abbrev=0 HEAD 2>/dev/null || true)
    dirt=$(git -C "$dir" status --porcelain --untracked-files=no 2>/dev/null)
    if [ -n "$tag" ]; then
        n=$(git -C "$dir" rev-list --count "$tag..HEAD" 2>/dev/null) || n=0
        if [ "$n" -eq 0 ] && [ -z "$dirt" ]; then return 0; fi
        id="$n.g$short"
    else
        id="g$short"
    fi
    [ -n "$dirt" ] && id="$id.dirty"
    printf '%s\n' "$id"
}

previous_release() {    # <tag> <dir>  -> prints the release tag before <tag>
    git -C "$2" tag --list "$RELEASE_TAG" 2>/dev/null | awk -v cur="$1" '
        function key(t,   p) {     # "" unless t is v<x.y.z>, all digits
            if (t !~ /^v[0-9]+\.[0-9]+\.[0-9]+$/) return ""
            split(substr(t, 2), p, ".")
            return sprintf("%012d%012d%012d", p[1], p[2], p[3])
        }
        BEGIN { c = key(cur) }
        { k = key($0) }
        c != "" && k != "" && k < c && k > best { best = k; tag = $0 }
        END { if (tag != "") print tag }
    '
}

# ── self-test: the table above, one temporary repository at a time ──────────
self_test() (
    local w; w="$(mktemp -d)"; trap 'rm -rf "$w"' EXIT
    local r="$w/r" fails=0 short
    local g=(git -c user.name=t -c user.email=t@t.invalid -c commit.gpgsign=false -c tag.gpgsign=false -c init.defaultBranch=main)
    expect() {      # <label> <want>   (the repository under test is $r)
        local got; got="$(build_id "$r")"
        if [ "$got" = "$2" ]; then
            echo "  ok   $1: '$got'"
        else
            echo "  FAIL $1: want '$2', got '$got'"; fails=$((fails + 1))
        fi
    }
    mkdir -p "$r"
    "${g[@]}" -C "$r" init -q
    expect "unborn branch is not a build" ""
    echo a > "$r/f"
    "${g[@]}" -C "$r" add -A && "${g[@]}" -C "$r" commit -qm one
    short="$(git -C "$r" rev-parse --short HEAD)"
    expect "no release tag reachable" "g$short"
    "${g[@]}" -C "$r" tag v1
    expect "v1 is not a release tag" "g$short"
    "${g[@]}" -C "$r" tag -a v0.1.0 -m "release"
    expect "a clean release tag is the bare line" ""
    echo b > "$r/f"
    expect "the release tag, dirty" "0.g$short.dirty"
    "${g[@]}" -C "$r" commit -qam two && "${g[@]}" -C "$r" commit -q --allow-empty -m three
    short="$(git -C "$r" rev-parse --short HEAD)"
    expect "two commits past the tag" "2.g$short"
    echo u > "$r/untracked"
    expect "an untracked file is not dirt" "2.g$short"
    echo b2 > "$r/f"
    expect "a tracked change is dirt" "2.g$short.dirty"
    "${g[@]}" -C "$r" checkout -q -- f
    "${g[@]}" -C "$r" tag -a v0.2.0 -m "release"
    expect "the newest reachable release tag counts" ""
    prev() {        # <label> <tag> <want>   (the repository under test is $r)
        local got; got="$(previous_release "$2" "$r")"
        if [ "$got" = "$3" ]; then
            echo "  ok   $1: '$got'"
        else
            echo "  FAIL $1: want '$3', got '$got'"; fails=$((fails + 1))
        fi
    }
    "${g[@]}" -C "$r" tag -a v0.9.0 -m "release"
    "${g[@]}" -C "$r" tag -a v0.10.0 -m "release"
    "${g[@]}" -C "$r" tag -a v0.9.1 -m "release"
    prev "0.10 follows 0.9, as numbers" v0.10.0 v0.9.1
    prev "the release before 0.9.1" v0.9.1 v0.9.0
    prev "the release before 0.9.0" v0.9.0 v0.2.0
    prev "the first release has none" v0.1.0 ""
    prev "a tag that is not a release has none" v1 ""
    mkdir -p "$w/plain"; r="$w/plain"
    expect "outside git is the bare line" ""
    if [ "$fails" -ne 0 ]; then
        echo "✗ build_id self-test: $fails case(s) failed"; return 1
    fi
    echo "✅ build_id self-test: a release tag, a dirty tree, a tagless clone and no git each answer as the table says; the release before one is ordered by number"
)

case "${1:-}" in
    --self-test) self_test ;;
    --previous)  previous_release "${2:?--previous needs a tag}" "${3:-$(cd "$(dirname "$0")/.." && pwd)}" ;;
    *) build_id "${1:-$(cd "$(dirname "$0")/.." && pwd)}" ;;
esac
