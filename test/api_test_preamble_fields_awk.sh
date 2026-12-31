#!/usr/bin/env bash
# tools/preamble_fields.sh derives src/preamble_fields.blz from lib/preamble.h,
# and its output depends on the typedefs alone — not on which awk runs it.
#
# The defect this pins (#231): a qualifier was stripped with `\<(volatile|const)\>`,
# word boundaries only GNU awk has. Under mawk (the Debian/Ubuntu default) the
# qualifier stayed, three `volatile int` fields came out as `?` instead of `i32`,
# and `blz check` was red on a clean master.
#
# So the generator's `--check` is run under every awk this machine has that is
# NOT GNU-extended: gawk with its extensions off (`--traditional`), mawk, and
# busybox awk. Each is put first on PATH under the name `awk`. A GNU-only
# construct anywhere in the generator makes the committed file look stale there.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_preamble_awk.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

ran=0
under() {  # under <label> <command line that behaves as awk>
    local label="$1"; shift
    mkdir -p "$TMP/$label"
    printf '#!/bin/sh\nexec %s "$@"\n' "$*" > "$TMP/$label/awk"
    chmod +x "$TMP/$label/awk"
    local out
    out="$(PATH="$TMP/$label:$PATH" "$REPO/tools/preamble_fields.sh" --check "$REPO" 2>&1)" \
        || fail "preamble_fields.sh --check differs under $label" "$out"
    ran=$((ran + 1))
}

command -v gawk    >/dev/null 2>&1 && under gawk-traditional "$(command -v gawk) --traditional"
command -v mawk    >/dev/null 2>&1 && under mawk "$(command -v mawk)"
command -v busybox >/dev/null 2>&1 && busybox awk 'BEGIN{}' >/dev/null 2>&1 \
    && under busybox "$(command -v busybox) awk"

# A machine whose only awk is none of these has nothing to compare against; the
# plain `--check` inside lint-preamble still covers its own awk.
echo "PASS: preamble_fields.sh --check agrees under $ran non-GNU awk(s)"
