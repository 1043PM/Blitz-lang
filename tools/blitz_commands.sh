#!/usr/bin/env bash
#
# The command words blitz.sh dispatches, one per line, sorted.
#
# blitz.sh accepts a command in one of two shapes: an early arm that tests the
# first argument (`if [ "${1:-}" = "graph" ]`), or a word of the generic
# argument loop that sets a mode (`run) IS_RUN=true ;;`). Both are read here, so
# a consumer that must account for every command — test/api_test_tree_cwd.sh,
# which classifies each by the directory it runs in, and tools/lint_blz_help.sh,
# which holds `blz help` to it — reads the one list, and a command added in
# either shape reaches both.
#
# Usage: tools/blitz_commands.sh [path/to/blitz.sh]
set -euo pipefail
ENGINE="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/blitz.sh}"
[ -f "$ENGINE" ] || { echo "blitz_commands.sh: no blitz.sh at $ENGINE" >&2; exit 1; }
{ grep -oE '"\$\{1:-\}" = "[^"]+"' "$ENGINE" | sed -E 's/.*= "([^"]+)"/\1/'
  sed -nE 's/^[[:space:]]+([a-z][a-z-]*)\)[[:space:]]+IS_[A-Z_]+=true.*/\1/p' "$ENGINE"; } | sort -u
