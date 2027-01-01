# shellcheck shell=bash
# own tree: it is sourced, and its one compile is given an environment of its own (_blz_self_env).
# Sourced, never executed: the C that a compiler emits for this checkout's own
# source, asked once in a rebuild however many ask it.
#
# WHY. A rebuild asked the compiler it had just linked to compile the compiler
# four times: for the memory a suite's worker may hold (tools/fanout.sh), for
# two shell tests (api_test_std_site.sh, api_test_checked_compiler.sh), and for
# the gate that the new binary reproduces its own C. Each is 5 s of CPU today.
#
# THE RULE. An answer is given again only when everything that produced it is
# the same, compared whole, and only inside the rebuild that asked first.
#
# ONE QUESTION. The four wrote the command in three ways, and the C is not the
# same for all of them: it names src/main.blz as the command does. So the
# command, the folder and the environment are given here and by nobody else, as
# the rebuild's first step gives them to make build/output.c.
#
# WHAT PRODUCED IT, each a line of <answer>/key, compared byte for byte:
#   * the compiler and the C library it loads, by the SHA-256 of their bytes;
#   * so what stands between the question and the compiler: tools/blzc.sh, which
#     says under which reading its source is compiled, this file, and what
#     measures the peak ($BLZ_SELF_ASKERS);
#   * the command, the folder, the system;
#   * the whole environment the compile has: it is started with what is listed
#     and nothing else (`env -i`). Listed is every BLITZ_ and BLZ_ variable whose
#     name is in the compiler's bytes, and of the rest what it or a C library
#     asks for (blz_self_env);
#   * every file of src/ and std/, by name and SHA-256, so one that appears
#     counts as one that changes; and each blitz.toml and blitz.spec.lock from
#     the folder up, there or not.
# The key is taken again after the compile: a file that changed meanwhile leaves
# no answer.
#
# WHAT IS ANSWERED is all that a compile gives: the C, what it said, its peak
# memory, and what it wrote to BLITZ_DIAG_LOG, which the ablation gate reads as
# what the asker's test reported: those lines are written again under each
# asker's name. A compile that fails is no answer, and is asked again. The C and
# the rest are used only when their own SHA-256 is the recorded one.
#
# WHERE. $BLZ_SELF_ANSWER, a folder that a rebuild makes and removes (blitz.sh).
# Not set, or where there is no `sha256sum`, or the loader does not say what the
# compiler is made of (macOS), each asker compiles for itself, the same command.
#
#   blz_self_emit <blitzc> <out.c> [<file for the peak, KB>]
#                 # what the compile says goes where it says it; its status
#   BLZ_SELF_TIMEOUT=<s>   # a compile that takes longer is stopped (124)

_BLZ_SELF_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$_BLZ_SELF_REPO/tools/fanout.sh"   # blz_peak_run
BLZ_SELF_ASKERS="tools/blzc.sh tools/self_emit.sh tools/fanout.sh tools/peak_run.c"

# blz_self_env <blitzc>: NAME=VALUE for each variable the compile is given,
# NUL-separated. A program asks for a variable by its name, so a BLITZ_ or BLZ_
# one is given when its name is in the compiler's bytes, and only then: what the
# suite tells its own scripts is not a part of the question. BLITZ_HOME is this
# checkout, and what the compile writes to BLITZ_DIAG_LOG is always asked for,
# since whether an asker wants it is not a part of the question either. Nor is
# BLITZ_WAYS_LOG, which isn't given: a compile that was answered from the first took no way.
blz_self_env() {
    local v named
    named=" $(compgen -e | grep -E '^(BLITZ|BLZ)_' | grep -aoF -f - -- "$1" | sort -u | tr '\n' ' ') "
    printf 'BLITZ_HOME=%s\0' "$_BLZ_SELF_REPO"
    for v in $(compgen -e); do
        case "$v" in
            BLITZ_HOME|BLITZ_DIAG_LOG|BLITZ_DIAG_UNIT|BLITZ_WAYS_LOG) ;;
            BLITZ_*|BLZ_*) case "$named" in *" $v "*) printf '%s=%s\0' "$v" "${!v}" ;; esac ;;
            PATH|HOME|TMPDIR|XDG_CACHE_HOME|LANG|LANGUAGE|LC_*|LD_*|MALLOC_*|GLIBC_*|TZ) printf '%s=%s\0' "$v" "${!v}" ;;
        esac
    done
}

# blz_self_libs <blitzc>: the libraries the loader gives it, asked of the loader (as tools/units.sh does).
blz_self_libs() { LD_TRACE_LOADED_OBJECTS=1 "$1" < /dev/null 2> /dev/null | sed -nE 's/^[^/]*(\/[^ ]+) \(0x.*/\1/p' | sort -u; }

# blz_self_key <blitzc> <env file>: the key, or nothing (and 1) where a part of it cannot be said.
blz_self_key() {
    local bin="$1" envf="$2" libs d
    libs="$(blz_self_libs "$bin")"
    [ -n "$libs" ] || return 1
    (
        cd "$_BLZ_SELF_REPO" || exit 1
        set -o pipefail
        echo "command: run $_BLZ_SELF_REPO/src/main.blz <out>"
        echo "folder: $(pwd -P)"
        echo "system: $(uname -a)"
        # shellcheck disable=SC2086  # a word to each library
        sha256sum -- "$bin" $libs || exit 1
        # shellcheck disable=SC2086  # a word to each file
        sha256sum -- $BLZ_SELF_ASKERS || exit 1
        echo "environment:"; tr '\0' '\n' < "$envf"
        echo "sources:"; find -L src std -type f -print0 | sort -z | xargs -0 sha256sum -- || exit 1
        d="$(pwd -P)"
        while :; do
            for f in "${d%/}/blitz.toml" "${d%/}/blitz.spec.lock"; do
                if [ -e "$f" ]; then sha256sum -- "$f" || exit 1; else echo "not there: $f"; fi
            done
            [ "$d" != / ] || break
            d="$(dirname "$d")"
        done
    )
}

# _blz_self_say <answer>: what the compile said, and wrote for the ablation gate.
_blz_self_say() {
    cat -- "$1/out"
    cat -- "$1/err" >&2
    if [ -n "${BLITZ_DIAG_LOG:-}" ] && [ -s "$1/diag" ]; then
        awk -F'\t' -v OFS='\t' -v u="${BLITZ_DIAG_UNIT:-}" '{ $3 = u; print }' "$1/diag" >> "$BLITZ_DIAG_LOG"
    fi
}

# _blz_self_same <answer>: whether its files are the ones that were kept.
_blz_self_same() { (cd "$1" 2>/dev/null && [ -s sums ] && sha256sum --status -c sums 2>/dev/null); }

blz_self_emit() (
    local bin="$1" out="$2" kb="${3:-}" at="${BLZ_SELF_ANSWER:-}" t rc=0 run=() e=()
    local sum=""
    [ -d "$at" ] || at=""      # not set, or gone: this asker compiles for itself
    t="$(mktemp -d "${at:-${TMPDIR:-/tmp}}/blitz_self_emit.XXXXXX")" || exit 1
    trap 'rm -rf -- "$t"' EXIT
    blz_self_env "$bin" > "$t/env"
    if [ -n "$at" ] && command -v sha256sum > /dev/null 2>&1 \
       && blz_self_key "$bin" "$t/env" > "$t/key" 2>/dev/null; then
        sum="$(sha256sum < "$t/key")"; sum="${sum%% *}"
        if cmp -s "$t/key" "$at/$sum/key" && _blz_self_same "$at/$sum"; then
            cp -- "$at/$sum/c" "$out" || rc=$?
            [ -z "$kb" ] || cp -- "$at/$sum/kb" "$kb" 2>/dev/null || true
            [ "$rc" -ne 0 ] || _blz_self_say "$at/$sum"
            [ -z "${BLZ_SELF_LOG:-}" ] || echo "answered from the first" >> "$BLZ_SELF_LOG"
            exit "$rc"
        fi
    fi
    while IFS= read -r -d '' v; do e+=("$v"); done < "$t/env"
    # Logged apart, so that its lines can be written again for the next asker.
    e+=("BLITZ_DIAG_LOG=$t/diag" "BLITZ_DIAG_UNIT=@")
    : > "$t/diag"
    [ -z "${BLZ_SELF_TIMEOUT:-}" ] || run=(timeout "$BLZ_SELF_TIMEOUT")
    run+=(env -i "${e[@]}" "$_BLZ_SELF_REPO/tools/blzc.sh" "$bin" run "$_BLZ_SELF_REPO/src/main.blz" "$t/c")
    (
        cd "$_BLZ_SELF_REPO" || exit 1
        blz_peak_run "$t/kb" "${run[@]}"
    ) > "$t/out" 2> "$t/err" || rc=$?
    [ -z "${BLZ_SELF_LOG:-}" ] || echo "compiled" >> "$BLZ_SELF_LOG"
    _blz_self_say "$t"
    if [ "$rc" -eq 0 ]; then
        cp -- "$t/c" "$out" || rc=$?
        [ -z "$kb" ] || cp -- "$t/kb" "$kb" 2>/dev/null || true
    fi
    if [ "$rc" -eq 0 ] && [ -n "$sum" ] && [ -s "$t/c" ] && [ -s "$t/kb" ] \
       && blz_self_key "$bin" "$t/env" > "$t/key2" 2>/dev/null && cmp -s "$t/key" "$t/key2" \
       && rm -f -- "$t/key2" "$t/env" && (cd "$t" && sha256sum -- c out err kb diag > sums); then
        # Whole or not at all: two that asked at once each made it, and one is kept.
        mv -T -- "$t" "$at/$sum" 2>/dev/null || true
    fi
    exit "$rc"
)
