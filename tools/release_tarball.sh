#!/usr/bin/env bash
# own tree: it copies the binary, and compiles nothing.
#
# THE INSTALLABLE RELEASE — one tarball per platform, the unit install.sh lays down.
#
# WHY. The compiler binary alone is not usable: `blz` is a launcher (bin/blz)
# over an engine (blitz.sh) that sources tools/, the C the compiler emits
# includes lib/preamble.h, and every program imports the prelude from
# $BLITZ_HOME/std. A release that publishes only `blitzc-<ver>-<platform>`
# leaves the installer to fetch those from somewhere else — a second source for
# the same version, and nothing that says the two belong together.
#
# WHAT. `blitz-<ver>-<platform>.tar.gz`, one directory `blitz-<ver>/` laid out as
# a checkout is, so bin/blz resolves BLITZ_HOME exactly as it does in one:
#
#   bin/ blitz.sh tools/   the launcher, its engine, and every script the engine
#                          sources or runs
#   lib/                   the runtime the emitted C includes
#   std/                   the standard library and the prelude
#   LICENSE NOTICE
#   llms.txt and every     the documents an agent writing Blitz reads, at the
#   file it links          paths a checkout has them (docs/ai/CARD.md, IDIOMS.md,
#                          CLI.md, …), so `$(blz home)/docs/ai/CARD.md` is the
#                          card of the compiler that is installed — the Claude
#                          Code skill (editor/claude-code) reads them there
#   build/blitzc           the compiler, for <platform>
#   build/blz_run          on Linux, what `blz run` runs programs with
#                          (tools/run/), built here by this checkout's compiler
#
# The tree half is the files git would commit under those paths — tracked, or
# new and not ignored — so a build artifact under lib/ or std/ never ships and a
# file added in the same change does. The documents are read off llms.txt, the
# one map of them an agent is given (#16), so linking a document there ships it
# and there is no second list; tools/lint_llms_txt.sh already holds every link
# to a file the tree has. What is NOT here is the compiler's source, its tests
# and the rest of its docs (ROADMAP, the internals): the commands about the
# compiler itself (`rebuild`, `check`, `rosetta`, the lints) need a checkout,
# and say so.
#
# Usage:
#   tools/release_tarball.sh <version> <platform> <compiler-binary> <out-dir>
#   tools/release_tarball.sh --docs     the documents it carries, one per line
# Prints the tarball's path. Run by .github/workflows/release.yml, and by
# test/api_test_install.sh to build the fixture release it installs from.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# The documentation half: llms.txt and every repository file it links (raw or
# blob URLs into master, as lint_llms_txt.sh's S2 reads them).
docs() {
    local url='https://(raw\.githubusercontent\.com/1043PM/Blitz-lang/master|github\.com/1043PM/Blitz-lang/blob/master)/'
    echo llms.txt
    grep -oE "${url}[^ )\`>\"#]+" "$ROOT/llms.txt" | sed -E "s#^${url}##" | sort -u
}
if [ "${1:-}" = "--docs" ]; then
    docs
    exit 0
fi

if [ $# -ne 4 ]; then
    echo "usage: $0 <version> <platform> <compiler-binary> <out-dir>" >&2
    exit 2
fi
ver="$1" platform="$2" compiler="$3" out="$4"

# The tree half of the tarball. One list, read by nothing else; the documents
# are added from llms.txt.
PATHS=(bin blitz.sh tools lib std LICENSE NOTICE)
while IFS= read -r d; do PATHS+=("$d"); done < <(docs)

[ -f "$compiler" ] || { echo "release_tarball: no compiler at $compiler" >&2; exit 1; }
git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
    || { echo "release_tarball: $ROOT is not a git work tree — the file list is read from git" >&2; exit 1; }
for p in "${PATHS[@]}"; do
    [ -e "$ROOT/$p" ] || { echo "release_tarball: $p is missing from $ROOT" >&2; exit 1; }
done

mkdir -p "$out"
out="$(cd "$out" && pwd)"
stage=$(mktemp -d "${TMPDIR:-/tmp}/blitz_release_tarball.XXXXXX")
trap 'rm -rf "$stage"' EXIT
top="blitz-$ver"
mkdir -p "$stage/$top/build"

# -z and NUL-separated throughout: a path is data, never split on whitespace.
(cd "$ROOT" && git ls-files -z --cached --others --exclude-standard -- "${PATHS[@]}") \
    | (cd "$ROOT" && xargs -0 -r sh -c 'for f; do [ -e "$f" ] && printf "%s\0" "$f"; done' _) \
    | (cd "$ROOT" && tar --null -T - -cf -) \
    | tar -xf - -C "$stage/$top"
cp "$compiler" "$stage/$top/build/blitzc"
chmod 755 "$stage/$top/build/blitzc"
case "$platform" in
    linux-*)
        "$ROOT/tools/run/make.sh" >&2
        cp "$ROOT/build/blz_run" "$stage/$top/build/blz_run"
        chmod 755 "$stage/$top/build/blz_run"
        ;;
esac

tarball="$out/blitz-$ver-$platform.tar.gz"
tar -C "$stage" --owner=0 --group=0 --numeric-owner -czf "$tarball" "$top"
echo "$tarball"
