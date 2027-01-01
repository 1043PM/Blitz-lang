#!/usr/bin/env bash
# own tree: it is sourced, and its one compile names the tree that it lies in.
#
# HOW WIDE A FAN-OUT MAY RUN — one bound for every tool that runs compilers,
# gcc or the programs they build several at a time.
#
# WHY. A fan-out's width used to be the core count (`xargs -P $(nproc)`), and
# its memory was then the width times what one worker holds: on 12 cores the
# corpus compile (tools/corpus_emit.sh) held 4.4 GB, 12 compilers of ~400 MB,
# whatever memory the machine or the cgroup it ran in had (#708). A width taken
# from the cores alone is a memory demand nobody chose. So a fan-out's width is
# the smaller of two numbers: the jobs setting (BLITZ_TEST_JOBS, else the core
# count), and the memory it may still take divided by what one worker holds.
#
# WHAT ONE WORKER HOLDS. A worker runs one process at a time — the compiler,
# then gcc, then the program — so it holds the largest of them. The largest the
# tree has are the self-build's: the compiler compiling src/main.blz, whose
# import closure is the whole compiler, and gcc compiling the C that emits
# (measured 2026-11-22: 418 MB and 931 MB).
# blz_worker_peak_mb MEASURES that pair per compiler build and gcc — the RSS
# high-water mark, cached beside the binary — so a larger compiler moves the
# figure; nothing here is a constant.
#
# WHAT IS CHECKED. The compile half: tools/corpus_emit.sh, the one place every
# .blz of the tree is compiled, runs src/main.blz first, alone, and fails when
# another input's compile holds more than it, or more than the smaller figure
# that pass is divided by. The rest of a worker is checked where it runs: the
# suite (blitz.sh) records each test's peak — the compiler, gcc and the program,
# or every process an api test starts — and tools/shipped_blz.sh each link's,
# with blz_peak_run, and blz_peak_gate fails a worker over blz_worker_peak_mb.
#
# A fan-out whose worker is known to hold more passes its own measured figure
# (blz_fanout_jobs <mb>); one whose workers are no compiler, gcc or program
# (a scanner reading the corpus pass's C) is not sized here.
#
# A HEAVY WORKER IN A SHARED FAN-OUT. One api test may hold more than the
# self-build by construction: `graph patch` runs the whole pipeline and a gcc
# probe on the whole compiler, so it sits at the self-build's figure and
# crosses it as the compiler grows (956 MB against 951 MB on CI). Such a test
# DECLARES itself with a header line `# fanout-worker: heavy — <why>` among its
# first lines (blz_heavy_worker), and the suite runs the declared tests in a
# lane of their own, never two at once. No figure sizes that lane, so it is
# given memory instead: the budget (blz_mem_budget_mb: MemAvailable, lowered by
# the scope's memory.max) taken as the api tests start, less what the shared
# lane beside it was sized for. blz_heavy_gate fails a declared worker over that
# share less a margin of BLZ_HEAVY_MARGIN_PCT (20%) for the runner and the page
# cache.
#
# THE TWO LANES RUN SIDE BY SIDE where there is room for both: the declared
# tests took 379 s alone, on one core of the CI machine's six (2026-12-26).
# blz_heavy_beside gives the shared lane's width meanwhile: what leaves the
# declared test BLZ_HEAVY_ROOM_PCT (150) percent of a self-build once its margin
# is off, and a core for it. (200 kept room nobody used: on the CI machine the
# largest declared worker held 1,178 MB, less than the self-build's 1,322, with
# two shared workers beside it for seven of the api tests' eleven minutes.) When
# the declared tests end, the shared lane takes the cores back.
# Where it leaves fewer than two shared workers, the lanes run one after the
# other, and the declared test has the whole budget. An UNDECLARED worker over
# the self-build still fails blz_peak_gate.
#
# Usage, sourced:
#   . tools/fanout.sh
#   blz_fanout_jobs [<mb per worker> [<name>]]
#                                      # the width; default MB: blz_worker_peak_mb of
#                                      #   BLITZ_FANOUT_COMPILER (else build/blitzc).
#                                      #   With <name>, its reasons go to stderr too.
#   blz_worker_peak_mb [blitzc]        # the self-build's peak (compile, gcc -O0) of src/main.blz, MB
#   blz_mem_budget_mb                  # the memory this process tree may still take, MB
#   blz_peak_run <kb-file> <cmd...>    # run cmd; its peak RSS (KB, children included) into <kb-file>
#   blz_peak_tool <dir>                # build the small program blz_peak_run measures with, in <dir>;
#                                      #   prints its path, for BLZ_PEAK_TOOL
#   blz_peak_gate <what> <dir> <runs> [blitzc]  # fail a worker in <dir> over blz_worker_peak_mb
#   blz_heavy_worker <file>            # 0 when <file> declares itself a heavy worker
#   blz_heavy_gate <what> <dir> <budget-mb>  # fail a declared worker in <dir> over the budget less the margin
#   blz_heavy_beside <jobs> <budget-mb> <mb per worker>  # the shared lane's width beside a declared worker; 0: one lane after the other
# or run: tools/fanout.sh jobs [<mb>] | peak [blitzc] | budget | self-test

_BLZ_FANOUT_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# The memory, in MB, this process and its children may still take:
# MemAvailable, lowered by every cgroup v2 ancestor that sets a memory.max (its
# limit less what it already holds). Prints nothing where neither is readable
# (no /proc: macOS), and the caller keeps its jobs setting there.
blz_mem_budget_mb() {
    local kb="" cg dir max cur left mb=""
    kb=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null) || kb=""
    [ -z "$kb" ] || mb=$(( kb / 1024 ))
    cg=$(sed -n 's/^0:://p' /proc/self/cgroup 2>/dev/null) || cg=""
    if [ -n "$cg" ]; then
        dir="/sys/fs/cgroup$cg"
        while [ -n "$dir" ] && [ "$dir" != "/sys/fs/cgroup" ]; do
            max=$(cat "$dir/memory.max" 2>/dev/null || true)
            # What it holds: its usage less the page cache it can drop (`file`
            # less `shmem`, which tmpfs pins without swap) — the build's own
            # reads and writes are cache, not held.
            cur=$(awk '$1 == "file" {f = $2} $1 == "shmem" {s = $2} END {if (f != "") print f - s}' "$dir/memory.stat" 2>/dev/null || true)
            [[ "$cur" =~ ^[0-9]+$ ]] && cur=$(( $(cat "$dir/memory.current" 2>/dev/null || echo 0) - cur ))
            if [[ "$max" =~ ^[0-9]+$ ]] && [[ "$cur" =~ ^-?[0-9]+$ ]]; then
                left=$(( (max - cur) / 1048576 ))
                [ "$left" -ge 0 ] || left=0
                if [ -z "$mb" ] || [ "$left" -lt "$mb" ]; then mb=$left; fi
            fi
            dir="${dir%/*}"
        done
    fi
    [ -z "$mb" ] || echo "$mb"
}

# Run a command; write its peak RSS in KB — the largest of it and every
# descendant it waited for (getrusage RUSAGE_CHILDREN) — to <kb-file>, and
# return its status. Without python3 the command runs unmeasured and the file
# is not written: a reader treats a missing figure as unmeasured.
#
# A fan-out of thousands of commands sets BLZ_PEAK_TOOL to what blz_peak_tool
# built: the same call and the same figure from a program that starts in a
# millisecond, where an interpreter takes 24, 75 s of CPU over the corpus.
blz_peak_run() {
    local out="$1"; shift
    if [ -n "${BLZ_PEAK_TOOL:-}" ] && [ -x "$BLZ_PEAK_TOOL" ]; then
        "$BLZ_PEAK_TOOL" "$out" "$@"
    elif command -v python3 > /dev/null 2>&1; then
        python3 -c '
import os, resource, subprocess, sys
try:
    rc = subprocess.call(sys.argv[2:])
except OSError as e:
    print(f"{sys.argv[2]}: {e.strerror}", file=sys.stderr); rc = 127
with open(sys.argv[1], "w") as f:
    f.write("%d\n" % resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss)
sys.exit(rc if rc >= 0 else 128 - rc)
' "$out" "$@"
    else
        "$@"
    fi
}

# blz_peak_tool <dir>: tools/peak_run.c, built in <dir>, the caller's own
# scratch. Prints nothing where it does not build, and blz_peak_run measures
# through python3 as it does without it.
blz_peak_tool() {
    gcc -O1 -w "$_BLZ_FANOUT_REPO/tools/peak_run.c" -o "$1/peak_run" 2>/dev/null && printf '%s\n' "$1/peak_run"   # cflags: not Blitz-emitted C
    return 0
}

_blz_fanout_compiler() {   # the compiler's absolute path, or nothing
    local b="${1:-$_BLZ_FANOUT_REPO/build/blitzc}"
    [ -f "$b.exe" ] && [ ! -f "$b" ] && b="$b.exe"
    [ -x "$b" ] || return 1
    printf '%s/%s\n' "$(cd "$(dirname "$b")" && pwd)" "$(basename "$b")"
}

# The peak RSS, in MB, of the self-build — <blitzc> compiling src/main.blz,
# then gcc -O0 compiling the C it emits — the larger of the two processes. It
# is cached in <blitzc>.peak as "<key> <MB>", the key naming the compiler (its
# cksum) and the gcc, so a rebuilt compiler or another gcc measures anew (the
# two take ~2 s and ~12 s here). Prints nothing when it cannot be measured (no
# python3, no src/main.blz beside this script, a compile that fails).
blz_worker_peak_mb() (
    local bin key cache line tmp kb_c="" kb_g="" kb
    bin="$(_blz_fanout_compiler "${1:-}")" || return 0
    key="$(cksum < "$bin" | tr ' ' _)_gcc$(gcc -dumpfullversion 2>/dev/null || echo none)"
    cache="$bin.peak"
    line="$(cat "$cache" 2>/dev/null || true)"
    if [ -n "$line" ] && [ "${line% *}" = "$key" ]; then
        echo "${line##* }"
        return 0
    fi
    [ -f "$_BLZ_FANOUT_REPO/src/main.blz" ] && [ -f "$_BLZ_FANOUT_REPO/tools/cflags.sh" ] || return 0
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/blitz_fanout_peak.XXXXXX")" || return 0
    trap 'rm -rf "$tmp"' EXIT
    (
        cd "$_BLZ_FANOUT_REPO" || exit 1
        . tools/cflags.sh
        # The compile is one a rebuild asks for more than once (tools/self_emit.sh).
        if [ -f tools/self_emit.sh ]; then
            declare -F blz_self_emit > /dev/null || . tools/self_emit.sh
            blz_self_emit "$bin" "$tmp/main.c" "$tmp/c.kb" || exit 1
        else
            BLITZ_HOME="$_BLZ_FANOUT_REPO" blz_peak_run "$tmp/c.kb" "$_BLZ_FANOUT_REPO/tools/blzc.sh" "$bin" src/main.blz "$tmp/main.c" || exit 1
        fi
        # shellcheck disable=SC2086  # the flag sets are word lists
        blz_peak_run "$tmp/g.kb" gcc $BLZ_CSEM $BLZ_CSIZE -I lib "$tmp/main.c" -o "$tmp/main.bin" -O0 -lm -w
    ) > /dev/null 2>&1 || { rm -rf "$tmp"; return 0; }
    kb_c="$(cat "$tmp/c.kb" 2>/dev/null || true)"
    kb_g="$(cat "$tmp/g.kb" 2>/dev/null || true)"
    rm -rf "$tmp"
    [[ "$kb_c" =~ ^[0-9]+$ ]] && [[ "$kb_g" =~ ^[0-9]+$ ]] || return 0
    kb=$kb_c; [ "$kb_g" -le "$kb" ] || kb=$kb_g
    printf '%s %s\n' "$key" $(( (kb + 1023) / 1024 )) > "$cache.$$" && mv -f "$cache.$$" "$cache"
    echo $(( (kb + 1023) / 1024 ))
)

# The width of a fan-out whose worker holds <mb> MB at most (default: the
# self-build's measured peak, blz_worker_peak_mb). At least 1, at most the
# jobs setting; the jobs setting alone where either figure is unmeasured.
blz_fanout_jobs() {
    local cap per budget n
    cap="${BLITZ_TEST_JOBS:-$(nproc 2>/dev/null || echo 4)}"
    per="${1:-}"
    # One at a time needs no figure (an ablation pair's suite, BLITZ_TEST_JOBS=1).
    if [ "$cap" -le 1 ] 2>/dev/null; then echo 1; return 0; fi
    [ -n "$per" ] || per="$(blz_worker_peak_mb "${BLITZ_FANOUT_COMPILER:-}")"
    budget="$(blz_mem_budget_mb)"
    n="$cap"
    if [[ "$per" =~ ^[0-9]+$ ]] && [ "$per" -gt 0 ] && [[ "$budget" =~ ^[0-9]+$ ]]; then
        n=$(( budget / per ))
        [ "$n" -le "$cap" ] || n="$cap"
        [ "$n" -ge 1 ] || n=1
    fi
    [ -z "${2:-}" ] || echo "$2: $n at once — jobs ${cap}, ${per:-an unmeasured number of} MB a worker, ${budget:-an unmeasured number of} MB available (tools/fanout.sh)" >&2
    echo "$n"
}

# blz_heavy_worker <file>: does <file> declare, among its first 20 lines, that
# its worker holds more than the self-build (`# fanout-worker: heavy — <why>`)?
# A declaration with no reason is not one: the reason is what a reader checks.
blz_heavy_worker() {
    [ -f "$1" ] || return 1
    awk 'NR > 20 { exit 1 } /^#[[:space:]]*fanout-worker:[[:space:]]*heavy[[:space:]]+—[[:space:]]*[^[:space:]]/ { found = 1; exit 0 } END { exit !found }' "$1"
}

BLZ_HEAVY_MARGIN_PCT=20

BLZ_HEAVY_ROOM_PCT=150

# blz_heavy_beside <jobs> <budget-mb> <mb per worker>: how many shared workers
# run while a declared one does ("THE TWO LANES", above); 0 where that is fewer
# than two, or a figure is unknown.
blz_heavy_beside() {
    local jobs="$1" budget="$2" per="$3" room n
    if ! [[ "$jobs" =~ ^[0-9]+$ && "$budget" =~ ^[0-9]+$ && "$per" =~ ^[1-9][0-9]*$ ]]; then echo 0; return 0; fi
    room=$(( (per * BLZ_HEAVY_ROOM_PCT + 99 - BLZ_HEAVY_MARGIN_PCT) / (100 - BLZ_HEAVY_MARGIN_PCT) ))
    n=$(( budget > room ? (budget - room) / per : 0 ))
    [ "$n" -le $(( jobs - 1 )) ] || n=$(( jobs - 1 ))
    [ "$n" -ge 2 ] || n=0
    echo "$n"
}

# blz_heavy_gate <what> <dir> <budget-mb>: every declared worker in <dir> (its
# <unit>.kb, blz_peak_run) held at most <budget-mb> less BLZ_HEAVY_MARGIN_PCT
# percent — the memory its lane was given. Says so and
# passes where the budget could not be read (no /proc: the jobs setting alone
# sized everything there).
blz_heavy_gate() {
    local what="$1" dir="$2" budget="$3" bound over top
    if ! [[ "$budget" =~ ^[0-9]+$ ]]; then
        echo "  $what: unchecked — the memory a declared worker has could not be read (tools/fanout.sh)"
        return 0
    fi
    bound=$(( budget * (100 - BLZ_HEAVY_MARGIN_PCT) / 100 ))
    over="$(find "$dir" -name '*.kb' -print0 2>/dev/null \
        | xargs -0 -r awk -v b="$bound" 'FNR == 1 {u = FILENAME; sub(/.*\//, "", u); sub(/\.kb$/, "", u); m = int(($1 + 1023) / 1024); if (m > b) printf "    %d MB  %s\n", m, u}')"
    if [ -n "$over" ]; then
        echo -e "\033[31m✗ $what: a declared worker held more than the memory its lane had, $budget MB less ${BLZ_HEAVY_MARGIN_PCT}% ($bound MB):\033[0m"
        echo "$over"
        echo "  A declared worker past what it had is an OOM kill waiting for a smaller runner: find what grew (tools/fanout.sh)."
        return 1
    fi
    top="$(find "$dir" -name '*.kb' -print0 2>/dev/null \
        | xargs -0 -r awk 'FNR == 1 && $1 + 0 >= kb + 0 {kb = $1; u = FILENAME} END {sub(/.*\//, "", u); sub(/\.kb$/, "", u); if (u != "") printf "; largest %d MB, %s", int((kb + 1023) / 1024), u}')"
    echo "  $what: every one within $bound MB ($budget MB for its lane, less ${BLZ_HEAVY_MARGIN_PCT}%$top)"
}

# blz_peak_gate <what> <dir> <runs> [blitzc]: the figure a fan-out was sized by
# holds for every worker it ran. Each worker left its peak in <dir>/<unit>.kb
# (blz_peak_run around the whole worker: the compiler, gcc and the program are
# one process at a time, so the figure is the largest of them). Fails, naming
# each, on a worker over blz_worker_peak_mb of <blitzc>, and on fewer figures
# than <runs> — a worker left unmeasured is not one that held less. Where no
# figure can be taken (no python3, an unmeasurable self-build) it says so and
# passes: the jobs setting alone sized that fan-out (blz_fanout_jobs).
blz_peak_gate() {
    local what="$1" dir="$2" runs="$3" bound n over top
    if ! command -v python3 > /dev/null 2>&1; then
        echo "  $what: worker peaks unmeasured — no python3 (tools/fanout.sh)"
        return 0
    fi
    bound="$(blz_worker_peak_mb "${4:-}")"
    if ! [[ "$bound" =~ ^[0-9]+$ ]]; then
        echo "  $what: worker peaks unchecked — the self-build's peak could not be measured (tools/fanout.sh)"
        return 0
    fi
    n="$(find "$dir" -name '*.kb' 2>/dev/null | wc -l | tr -d ' ')"
    # The figures, largest first, as "<MB>\t<unit>".
    find "$dir" -name '*.kb' -print0 2>/dev/null \
        | xargs -0 -r awk 'FNR == 1 {u = FILENAME; sub(/.*\//, "", u); sub(/\.kb$/, "", u); printf "%d\t%s\n", ($1 + 1023) / 1024, u}' \
        | sort -rn > "$dir/peaks.tsv"
    over="$(awk -F'\t' -v b="$bound" '$1 > b' "$dir/peaks.tsv")"
    top="$(head -n 1 "$dir/peaks.tsv")"
    if [ -n "$over" ]; then
        echo -e "\033[31m✗ $what: a worker held more than the self-build ($bound MB, blz_worker_peak_mb), the figure its fan-out's width was divided by:\033[0m"
        awk -F'\t' '{printf "    %s MB  %s\n", $1, $2}' <<< "$over"
        echo "  A worker larger than the compiler compiling itself under-reserves every fan-out sized by it (#708): find what grew, or, for a test that holds more by construction, declare it (\`# fanout-worker: heavy — <why>\`) so it runs alone (tools/fanout.sh)."
        return 1
    fi
    if [ "$n" -lt "$runs" ]; then
        echo -e "\033[31m✗ $what: $n of $runs workers left a peak figure — the rest ran unmeasured (tools/fanout.sh blz_peak_gate)\033[0m"
        return 1
    fi
    echo "  $what: every worker within the self-build's $bound MB (largest ${top%%$'\t'*} MB, ${top#*$'\t'}; $n workers)"
}

# The gate's self-test: a stand-in compiler whose cached self-build peak is
# 100 MB, and worker figures around it. Each row is a verdict the gate must
# give; a gate that passes everything fails rows 2 and 3.
_blz_peak_gate_self_test() (
    local t bin key out n bad=0
    command -v python3 > /dev/null 2>&1 || { echo "fanout self-test: no python3 — blz_peak_gate measures nothing here"; return 0; }
    t="$(mktemp -d "${TMPDIR:-/tmp}/blitz_fanout_st.XXXXXX")" || return 1
    trap 'rm -rf "$t"' EXIT
    bin="$t/blitzc"; printf 'stand-in\n' > "$bin"; chmod +x "$bin"
    key="$(cksum < "$bin" | tr ' ' _)_gcc$(gcc -dumpfullversion 2>/dev/null || echo none)"
    printf '%s 100\n' "$key" > "$bin.peak"
    mkdir -p "$t/ok" "$t/over" "$t/short"
    echo 51200 > "$t/ok/a.kb"; echo 61440 > "$t/ok/b.kb"
    echo 51200 > "$t/over/a.kb"; echo 153600 > "$t/over/big_test.blz.kb"
    echo 51200 > "$t/short/a.kb"
    if ! out="$(blz_peak_gate within "$t/ok" 2 "$bin")"; then echo "✗ fanout self-test: two workers within the bound failed: $out"; bad=1; fi
    grep -q 'largest 60 MB, b' <<< "$out" || { echo "✗ fanout self-test: the pass does not name the largest worker: $out"; bad=1; }
    if out="$(blz_peak_gate over "$t/over" 2 "$bin")"; then echo "✗ fanout self-test: a worker of 150 MB passed a 100 MB bound"; bad=1; fi
    grep -q '150 MB  big_test.blz' <<< "$out" || { echo "✗ fanout self-test: the failure does not name the worker over the bound: $out"; bad=1; }
    if out="$(blz_peak_gate short "$t/short" 2 "$bin")"; then echo "✗ fanout self-test: a worker that left no figure passed"; bad=1; fi
    # Both ways of measuring read the largest process below the command, and
    # hand its status on: a grandchild that holds 150 MB, in a command that ends with 7.
    local way tool kb rc
    tool="$(blz_peak_tool "$t")"
    [ -n "$tool" ] || { echo "✗ fanout self-test: tools/peak_run.c does not build"; bad=1; }
    for way in "" "$tool"; do
        rc=0; kb=0
        BLZ_PEAK_TOOL="$way" blz_peak_run "$t/way.kb" bash -c 'python3 -c "x = bytearray(150 << 20)"; exit 7' || rc=$?
        [ -f "$t/way.kb" ] && kb="$(cat "$t/way.kb")"
        if [ "$rc" -ne 7 ] || [ "$kb" -lt 153600 ] || [ "$kb" -gt 256000 ]; then
            echo "✗ fanout self-test: ${way:-python3} reads $kb KB and status $rc of a command whose child holds 150 MB and that ends with 7"; bad=1
        fi
        rm -f "$t/way.kb"
        rc=0; BLZ_PEAK_TOOL="$way" blz_peak_run "$t/way.kb" bash -c 'kill -9 $$' || rc=$?
        [ "$rc" -eq 137 ] || { echo "✗ fanout self-test: ${way:-python3} gives $rc for a command a signal 9 ended, not 137"; bad=1; }
    done
    # The declaration: a reasoned header line declares; prose, a missing
    # reason, or a line past the header does not.
    printf '#!/usr/bin/env bash\n# fanout-worker: heavy — runs the whole compiler twice\n' > "$t/h1.sh"
    printf '#!/usr/bin/env bash\n# fanout-worker: heavy\n' > "$t/h2.sh"
    printf '#!/usr/bin/env bash\n# this test is not a fanout-worker: heavy one\n' > "$t/h3.sh"
    { printf '#!/usr/bin/env bash\n'; for _ in $(seq 25); do echo ':'; done; printf '# fanout-worker: heavy — too late\n'; } > "$t/h4.sh"
    blz_heavy_worker "$t/h1.sh" || { echo "✗ fanout self-test: a reasoned declaration is not read as heavy"; bad=1; }
    if blz_heavy_worker "$t/h2.sh"; then echo "✗ fanout self-test: a declaration with no reason is read as heavy"; bad=1; fi
    if blz_heavy_worker "$t/h3.sh"; then echo "✗ fanout self-test: prose that mentions the tag is read as heavy"; bad=1; fi
    if blz_heavy_worker "$t/h4.sh"; then echo "✗ fanout self-test: a declaration past the header is read as heavy"; bad=1; fi
    # The lone worker's bound: 1000 MB available less 20% is 800 MB.
    mkdir -p "$t/lone_ok" "$t/lone_over"
    echo 819200 > "$t/lone_ok/graph.kb"; echo 829440 > "$t/lone_over/api_test_big.sh.kb"
    blz_heavy_gate lone "$t/lone_ok" 1000 > /dev/null || { echo "✗ fanout self-test: a lone worker of 800 MB failed an 800 MB bound"; bad=1; }
    if out="$(blz_heavy_gate lone "$t/lone_over" 1000)"; then echo "✗ fanout self-test: a lone worker of 810 MB passed an 800 MB bound"; bad=1; fi
    # The lanes side by side: <jobs> <budget> <per> -> the shared width. A
    # worker of 1000 MB leaves the declared one 1875.
    local row jobs budget per want
    for row in "5 6944 1322 3" "6 6940 1112 4" "6 6500 1000 4" "6 5499 1000 3" "6 3875 1000 2" "6 3874 1000 0" "12 64000 1000 11" "4 64000 1000 3" "2 64000 1000 0" "6 1000 1000 0" "6 - 1000 0"; do
        read -r jobs budget per want <<< "$row"
        n="$(blz_heavy_beside "$jobs" "$budget" "$per")"
        [ "$n" = "$want" ] || { echo "✗ fanout self-test: $jobs jobs, $budget MB, $per MB a worker: $n shared workers beside a declared one, not $want"; bad=1; }
    done
    grep -q '810 MB  api_test_big.sh' <<< "$out" || { echo "✗ fanout self-test: the lone-worker failure does not name the test and its figure: $out"; bad=1; }
    [ "$bad" -eq 0 ] && echo "✅ fanout self-test: blz_peak_gate passes workers within the self-build, fails one over it and one left unmeasured; both ways of measuring read a child's peak and hand the status on; only a reasoned header declares a heavy worker; a declared worker past its budget less the margin fails, named; the lanes run side by side only where both fit"
    return "$bad"
)

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    case "${1:-}" in
        jobs)   blz_fanout_jobs "${2:-}" ;;
        peak)   blz_worker_peak_mb "${2:-}" ;;
        budget) blz_mem_budget_mb ;;
        self-test) _blz_peak_gate_self_test ;;
        *) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
    esac
fi
