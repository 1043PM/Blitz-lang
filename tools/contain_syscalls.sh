#!/usr/bin/env bash
#
# THE SYSTEM-CALL ALLOWLIST IS DERIVED FROM THE LEAVES — AND MEASURED HERE.
#
# WHY. A contained binary installs a seccomp ALLOWLIST (R73 §3.3; lib/
# preamble.h, "Containment"): the system-call families its leaves declare beside
# their C bodies (__BLZ_SYS_<leaf>), plus what every process needs. Which calls
# a leaf makes is a property of the C library, not of the leaf's source: glibc
# 2.42 answers isatty with TCGETS2, realpath asks faccessat2 of a `..`. A family
# that misses one refuses it with ENOSYS in a correct program — loudly when the
# leaf reports the failure, SILENTLY when glibc falls back. So the claim "the
# allowlist covers what the leaves do" is measured, not assumed: every program
# of the test suite and the rosetta corpus runs contained, and the run fails on
# any call the filter refused that is not refused by design (clone3, which glibc
# falls back from; an open in a program whose leaves open no file, answered
# EACCES exactly as Landlock answers it).
#
# HOW. Under `strace -f` (R73 §3.3): a call the filter refused returns
# ENOSYS, and strace prints it against the process that made it; a process
# counts once it installed its filter (`seccomp(SECCOMP_SET_MODE_FILTER…) = 0`)
# or was started by one that had. Where strace is not installed nothing is
# measured, and it ends with the status that says so (tools/unchecked.sh).
#
# `--audit` measures the same thing without strace: the programs are built with
# -DBLITZ_CONTAIN_AUDIT, whose filter traps a refused call instead, records its
# number and answers ENOSYS as the filter would (lib/preamble.h). It is what a
# machine without strace runs by hand, and what found the TCGETS2, faccessat2
# and FIONREAD rows of __blitz_sc_family.
#
# WHAT IS NOT MEASURED: which leaf made a call. The filter is the union over the
# leaves an entry reaches, so a call one leaf makes and another declares passes.
#
# Runs after the suite (`blz check`): its programs are the C the suite emitted
# into build/test_c/, plus each rosetta entry, emitted here.
#
# NON-VACUITY. `--self-test` builds one program whose grant declares no family
# and makes a call no family names (getppid), and requires the engine to report
# it — the gate is watched failing before it is believed passing.
#
# Usage: tools/contain_syscalls.sh [--self-test] [--audit]
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2
. tools/cflags.sh
. tools/pch.sh   # the runtime's header, parsed once per run, in its scratch
BLITZC="$REPO/build/blitzc"

SELF_TEST=0
. "$REPO/tools/unchecked.sh"
ENGINE=strace
for a in "$@"; do
    case "$a" in
        --self-test) SELF_TEST=1 ;;
        --audit) ENGINE=audit ;;
        *) echo "usage: tools/contain_syscalls.sh [--self-test] [--audit]" >&2; exit 2 ;;
    esac
done
if [ "$ENGINE" = audit ]; then
    :
elif ! command -v strace > /dev/null 2>&1; then
    blz_unchecked "the seccomp allowlist against the suite and the rosetta corpus" "strace (or \`tools/contain_syscalls.sh --audit\`, which measures it without)"
fi
case "$(uname -s)" in Linux) ;; *)
    blz_not_here "the seccomp allowlist" "a seccomp layer, and $(uname -s) has none" ;;
esac

WORK=$(mktemp -d "${TMPDIR:-/tmp}/blitz_contain_syscalls.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# The programs: <name> <c-file> <run-dir>, one per line.
LIST="$WORK/programs"
: > "$LIST"
if [ "$SELF_TEST" = 1 ]; then
    cat > "$WORK/selftest.c" <<'EOF'
#include <preamble.h>
static const char* const names[] = { "net" };
static const __blitz_contain_grant G = { "main", "selftest.blz", 0ULL, 1, names, 0, 0, 0, 0ULL, 0, NULL, 0ULL };
int main(int argc, char** argv) {
    __blitz_start(argc, argv);
    __blitz_contain_install(&G);
    return syscall(__NR_getppid) < 0 && errno == ENOSYS ? 0 : 1;
}
EOF
    printf '%s\t%s\t%s\n' "selftest" "$WORK/selftest.c" "$WORK" > "$LIST"
fi
# A shell test that binds a C library leaves here the C of a program whose
# header it wrote in its own scratch. When it ends the header is gone, and
# nobody can build that C again: it is named on every run, and not counted.
GONE="$WORK/gone"
: > "$GONE"
[ "$SELF_TEST" = 1 ] || for c in build/test_c/*.c; do
    [ -f "$c" ] || continue
    grep -q '^int main(' "$c" || continue
    lost=""
    while IFS= read -r h; do [ -f "$h" ] || lost="$h"; done < <(sed -nE 's/^#include "(\/[^"]*)".*/\1/p' "$c")
    if [ -n "$lost" ]; then
        printf '  not measured: suite/%s — it includes %s, gone with the test that wrote it\n' "$(basename "$c" .c)" "$lost" >> "$GONE"
        continue
    fi
    printf '%s\t%s\t%s\n' "suite/$(basename "$c" .c)" "$REPO/$c" "$REPO" >> "$LIST"
done
# Every file of test/ leaves its C there by its name, so one that is missing is no whole suite.
if [ "$SELF_TEST" = 0 ]; then
    missing=$(comm -23 <(for t in test/test_*.blz; do basename "$t" .blz; done | sort) \
        <(sed -nE 's/^(  not measured: )?suite\/([^[:space:]]+).*/\2/p' "$LIST" "$GONE" | sort))
    if [ -n "$missing" ]; then
        blz_part_unchecked "the seccomp allowlist against $(wc -l <<< "$missing") of the suite's programs, $(head -1 <<< "$missing") the first" \
            "the C a whole suite leaves in build/test_c: \`blz test\` first" || exit 1
    fi
fi
[ "$SELF_TEST" = 1 ] || for dir in rosetta/*/; do
    dir="${dir%/}"
    [ -f "$dir/main.blz" ] || continue
    [ -f "$dir/blitz.toml" ] && continue   # a project entry needs `blz install`; tools/rosetta.sh runs it
    n=$(basename "$dir")
    if "$BLITZC" "$dir/main.blz" "$WORK/$n.c" > /dev/null 2>&1; then
        mkdir -p "$WORK/run/$n" && cp -R "$dir/." "$WORK/run/$n/"
        printf '%s\t%s\t%s\n' "rosetta/$n" "$WORK/$n.c" "$WORK/run/$n" >> "$LIST"
    fi
done
TOTAL=$(wc -l < "$LIST")
if [ "$SELF_TEST" = 0 ] && [ "$TOTAL" -lt 50 ]; then
    echo -e "\033[31m✗ contain-syscalls: found $TOTAL programs — run the suite first (build/test_c/ is its emitted C)\033[0m"
    exit 1
fi

# The calls a process refused, from its strace log: `<pid> <syscall>` per call.
refused_in_strace() {
    awk '
        { pid = $1 }
        /seccomp\(SECCOMP_SET_MODE_FILTER/ && / = 0$/ { inst[pid] = 1 }
        # A child or thread of a process that installed its filter inherits it.
        /(^| )(clone|clone3|fork|vfork)\(/ || /<\.\.\. (clone|clone3|fork|vfork) resumed>/ {
            if (match($0, / = [0-9]+$/) && inst[pid]) inst[substr($0, RSTART + 3)] = 1
        }
        / = -1 ENOSYS / && inst[pid] {
            name = ""
            if (match($0, /<\.\.\. [a-z0-9_]+ resumed>/)) name = substr($0, RSTART + 5, RLENGTH - 14)
            else if (match($0, /^[0-9]+ +[a-z0-9_]+\(/)) { name = substr($0, RSTART, RLENGTH - 1); sub(/^[0-9]+ +/, "", name) }
            if (name != "clone3") print pid, name
        }
    ' "$1"
}

one() {
    local name="$1" c="$2" rundir="$3" safe bin sc rec pch
    safe=$(tr '/' '_' <<< "$name")
    bin="$WORK/$safe.bin"
    local def=""
    [ "$ENGINE" = audit ] && def="-DBLITZ_CONTAIN_AUDIT"
    # C that the compiler emitted for the checked build is built as one
    # (tools/cflags.sh pairs the two), and it says so itself: the suite's does,
    # the entries of rosetta/, compiled above for the build that ships, do not.
    if grep -q '__blitz_unit_is_checked' "$c"; then def="$def $BLZ_CRETIRE"; fi
    pch="$(blz_pch_args gcc "$REPO/lib" "$WORK" "$c" $def $BLZ_CSEM $BLZ_CSIZE -O0 -w)"
    if ! gcc $def $BLZ_CSEM $BLZ_CSIZE $pch -I "$REPO/lib" "$c" -o "$bin" -O0 -lm $(blz_extern_libs "$c") -w 2> "$WORK/$safe.gcc"; then
        printf '  ✗ %s does not build, so nothing it calls was measured: %s\n' "$name" "$(grep -m 1 -E 'error|undefined' "$WORK/$safe.gcc")"
        return 0
    fi
    sc=$(mktemp -d "$WORK/tmp.XXXXXX")
    rec="$WORK/$safe.rec"
    if [ "$ENGINE" = audit ]; then
        (cd "$rundir" && TMPDIR="$sc" BLITZ_TEST_TIMEOUT=60 BLITZ_CONTAIN_AUDIT="$WORK/$safe.audit" \
            timeout 180 "$bin" > /dev/null 2>&1 < /dev/null)
        [ -s "$WORK/$safe.audit" ] && sort -u -k2,2 "$WORK/$safe.audit" | awk '{print $1, "#" $2}' > "$rec"
    else
        (cd "$rundir" && TMPDIR="$sc" BLITZ_TEST_TIMEOUT=60 \
            timeout 300 strace -f -qq -o "$WORK/$safe.strace" "$bin" > /dev/null 2>&1 < /dev/null)
        [ -s "$WORK/$safe.strace" ] && refused_in_strace "$WORK/$safe.strace" | sort -u -k2,2 > "$rec"
    fi
    rm -rf "$sc" "$bin" "$WORK/$safe.strace"
    if [ -s "$rec" ]; then
        printf '  ✗ %s refused: %s\n' "$name" "$(awk '{print $2}' "$rec" | sort -u | tr '\n' ' ')"
    fi
    return 0
}
export -f one refused_in_strace
export WORK ENGINE REPO BLZ_CSEM BLZ_CSIZE BLZ_CRETIRE BLZ_PCH_ROAD=contain
. "$REPO/tools/fanout.sh"   # the width: jobs lowered to what memory holds
JOBS="$(blz_fanout_jobs)"
one_line() { local a b c; IFS=$'\t' read -r a b c <<< "$1"; one "$a" "$b" "$c"; }
export -f one_line
xargs -d '\n' -n 1 -P "$JOBS" bash -c 'one_line "$1"' _ < "$LIST" > "$WORK/report"

if [ "$SELF_TEST" = 1 ]; then
    # The audit engine names a call by its number, strace by its name.
    nr=$(printf '#include <asm/unistd.h>\n__NR_getppid\n' | gcc -E -P - 2> /dev/null | tail -1)
    if grep -qE "selftest refused: .*(getppid|#$nr )" "$WORK/report"; then
        echo "contain-syscalls self-test ($ENGINE): ok — a call no family declares was reported"
        exit 0
    fi
    echo -e "\033[31m✗ contain-syscalls self-test ($ENGINE): a call no family declares (getppid) was NOT reported — the gate is blind\033[0m"
    cat "$WORK/report"
    exit 1
fi
if grep -q ' does not build, so ' "$WORK/report"; then
    echo -e "\033[31m✗ contain-syscalls ($ENGINE): what is not built is not run, and what is not run is not measured:\033[0m"
    grep ' does not build, so ' "$WORK/report" | sort
    exit 1
fi
if [ -s "$WORK/report" ]; then
    echo -e "\033[31m✗ contain-syscalls ($ENGINE): a contained program made a system call its leaves' families do not declare — add the call to its family in __blitz_sc_family (lib/preamble.h), or the family to the leaf's __BLZ_SYS_ declaration:\033[0m"
    sort "$WORK/report"
    [ "$ENGINE" = audit ] && echo "  (#N is the call's number: \`ausyscall N\`, or __NR_ in <asm/unistd.h>)"
    exit 1
fi
cat "$GONE"
echo -e "\033[32m✅ contain-syscalls ($ENGINE): $TOTAL contained programs of the suite and the rosetta corpus made no call their allowlist refuses\033[0m"
exit 0
