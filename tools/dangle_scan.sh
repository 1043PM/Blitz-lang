#!/usr/bin/env bash
#
# The dangling-pointer scan: does the compiler, compiling, ever free an arena
# that something else still points into?
#
# WHY THIS EXISTS. The compiler's own passes are written in one shape: a
# function owns a scratch arena and hands it to the walk that fills it, beside
# the state the walk writes. L015 reports what such a walk keeps of the scratch
# in that state, and each of those frees is written `unkept(...)`: its author's
# word that nothing kept is used afterwards (docs/ai/IDIOMS.md, "The unchecked
# free"). Nothing static says the word is true, and a release build — which the
# compiler is — does not check it. This scan does. ASan says a
# freed byte was READ; a pointer that is kept and not read yet is invisible to
# it, and is the defect one edit away from a use-after-free.
#
# WHAT IT DOES. lib/preamble.h, compiled with -DBLITZ_DANGLE_SCAN, retires
# every chunk an arena gives up: the address range is recorded with the
# function that freed it and is never an arena's again. Each arena's memory is
# then read once — when it is itself reset or destroyed, and at exit — for a
# word that holds an address inside a retired range, and each such word goes to
# the descriptor BLITZ_DANGLE_SCAN numbers (the format is beside the scan).
#
# A POINTER MOVES WITH THE LAYOUT; AN INTEGER DOES NOT. One run cannot tell a
# pointer from two 32-bit fields that happen to spell an address: the upper
# half of a user address is a small number, and the compiler's own source
# shows tens of thousands of such words. So the program is run twice, under two
# address-space layouts (as the kernel places it, and with randomisation off),
# and a word is KEPT only when the same word — by the serial number of the
# read, its chunk and its offset — points at the same retired chunk and offset
# in both. An integer keeps its value and so names a different place, or none.
#
# WHAT IT DOES NOT SAY. Every free is covered and nothing is sampled, but a
# word overwritten before its holder is read is not seen, and a program whose
# order of frees differs between runs (one that spawns tasks) can only lose
# words to the comparison, never gain them.
#
# NON-VACUITY. Every run starts with the self-test: a program that plants a
# dangling pointer (tools/dangle_scan/planted.blz) must be kept, named as
# freed in `user`, and its control (clean.blz) must be read and clean; a
# program that keeps an arena's HANDLE past a destroy written `unkept(...)`
# (planted_handle.blz) must be kept too, filed under that free. A scan that
# sees none of them is a scan that is not looking.
#
# Usage (from the repository root, after `blz rebuild`):
#   tools/dangle_scan.sh               # self-test, then the compiler's own source
#   tools/dangle_scan.sh --corpus      # and every .blz of the repo's corpus
#   tools/dangle_scan.sh --self-test   # the self-test alone
# Exit: 0 clean; 3 a word was kept (build/dangle/summary.md says where); 1 the
# scan could not run or measured less than it claims.
set -euo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO"
# shellcheck disable=SC1091
. tools/cflags.sh
OUT=build/dangle
mkdir -p "$OUT"
BLZC=build/blitzc
# A WORD THE PROGRAM NEVER WROTE IS NOT A POINTER IT KEPT. C leaves two kinds
# of byte undefined, and both hold whatever the memory held before — often a
# pointer an earlier frame left on the stack, at the same place under every
# layout, so the second run cannot rule it out: an automatic variable before
# its first store, and the PADDING of a struct (`struct { bool ok; i64 lo; }`
# has seven bytes after `ok` that are no field's). A struct copied into an
# arena carries its padding with it (#705: an `OvfIv` whose padding held the
# upper bytes of a stale pointer into a scratch arena). Blitz code cannot read
# either kind of byte, so the scan build defines them all as zero: the first
# flag clears every automatic variable, the second the padding of every
# initializer (GCC 15). A third kind is made by the copy rather than the
# value: with scalar replacement of aggregates GCC copies a struct field by
# field — a returned one straight through the hidden return pointer — so the
# destination's padding keeps whatever was there (#862: the padding of each
# `SymExpr` the contract verifier pushes held the upper bytes of a stale
# pointer into the lifetime checker's walk arena, 9798 words over the corpus);
# the third flag turns that off, so a struct is copied whole, its zeroed
# padding with it. None changes a byte the program writes, so a
# pointer the program kept is still seen — the planted fixture says so — and
# tools/dangle_scan/padded.blz says all three kinds are cleared. That control makes
# its undefined bytes in C (padded.h), not out of Blitz: whether a compiler
# fills an initializer's padding is its own choice (GCC 16 does not, GCC 15
# does), and a control that depended on it planted nothing on CI (#746).
# EVIDENCE(memint-zero): the flags that clear bytes the program never wrote
# EVIDENCE(memint-sra): the flag is among those the scan builds with
CLEAR_FLAGS=(-ftrivial-auto-var-init=zero -fzero-init-padding-bits=all -fno-tree-sra)
SCAN_FLAGS=(-I lib -DBLITZ_DANGLE_SCAN -O1 "${CLEAR_FLAGS[@]}")
# The checks that would reject the planted program, off: the fixture has to
# reach the runtime whatever the lifetime checker comes to say about it.
ABLATE=L015,L018,L021,L001,L001-C,E_UNKEPT
# What one input may take: twice src/main.blz's 335 s on the weekly runner under
# load, the slowest input since the handle read (DEBT(dangle-handle-read-per-free)).
LIMIT_S=720
# The second layout: the same program with address-space randomisation off.
# EVIDENCE(memint-two-layouts): the second run has randomisation off
FIXED=(setarch "$(uname -m)" -R)

mode="${1:-}"
[ -x "$BLZC" ] || { echo "✗ dangle scan: no $BLZC — run blz rebuild first"; exit 1; }
"${FIXED[@]}" true 2>/dev/null || { echo "✗ dangle scan: \`${FIXED[*]}\` does not run here — there is no second layout to compare against"; exit 1; }
clears() { echo 'int main(void){return 0;}' | gcc "${CLEAR_FLAGS[@]}" -x c - -o /dev/null 2>/dev/null; } # cflags: not Blitz-emitted C
clears || { echo "✗ dangle scan: gcc does not take ${CLEAR_FLAGS[*]} (GCC 15 or later) — the scan could not tell a struct's padding from a pointer"; exit 1; }

# What this machine, or the container it is in, has for a process, in MB.
memory_mb() {
    local m; m=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || true)
    case "$m" in ''|max) awk '$1 == "MemTotal:" { print int($2 / 1024) }' /proc/meminfo ;; *) echo $((m / 1048576)) ;; esac
}

# <report> <exit status>: why the run that wrote <report> is no scan, or nothing. The report's
# `run` line is written as the program exits, so one without it stopped before: at its
# limit, by a signal, or on an exit the scan did not see. Each is told as itself.
stopped() {
    if grep -q '^run' "$1" 2>/dev/null; then return 0; fi
    case "$2" in
        124) echo "it was stopped at its limit of $LIMIT_S s" ;;
        137) echo "it was killed (signal 9), which is what the kernel does to a process that wants more memory than there is: $(memory_mb) MB here" ;;
        129|1[3-9][0-9]) echo "it was killed (signal $(($2 - 128)))" ;;
        *) echo "it ended with exit $2 and wrote no \`run\` line" ;;
    esac
}

# <report> <command...>: run the command under both layouts; <report>.a and
# <report>.b are the two reports, <report>.kept the words both agree on.
# The second run is made only when the first found a word. <report>.stopped says
# why either is no scan: a second layout that did not end rules nothing out.
scan() {
    local report=$1 rc=0; shift
    rm -f "$report.a" "$report.b" "$report.kept" "$report.stopped"
    { BLITZ_DANGLE_SCAN=3 "$@" </dev/null >/dev/null 2>&1 3>"$report.a"; } 2>/dev/null || rc=$?
    : > "$report.kept"
    stopped "$report.a" "$rc" > "$report.stopped"
    if [ -s "$report.stopped" ] || ! grep -q '^word' "$report.a"; then return 0; fi
    rc=0
    { BLITZ_DANGLE_SCAN=3 "${FIXED[@]}" "$@" </dev/null >/dev/null 2>&1 3>"$report.b"; } 2>/dev/null || rc=$?
    stopped "$report.b" "$rc" | sed 's/$/ (under the second layout)/' > "$report.stopped"
    if [ -s "$report.stopped" ]; then return 0; fi
    # EVIDENCE(memint-two-layouts): a word is kept where both reports hold it
    comm -12 <(grep '^word' "$report.a" | sort) <(grep '^word' "$report.b" | sort) > "$report.kept"
}
frees_of() { awk -F'\t' '$1 == "run" { split($2, f, "="); n += f[2] } END { print n + 0 }' "$1"; }
words_of() { grep -c '^word' "$1" 2>/dev/null || true; }

# <name> [<report name> <gcc flags...>]: compile tools/dangle_scan/<name>.blz
# for the scan (with SCAN_FLAGS, or the flags given) and run it.
RAN=()
run_fixture() {
    local name=$1 report=${2:-$1}
    RAN+=("$name")
    local flags=("${SCAN_FLAGS[@]}")
    [ $# -gt 2 ] && flags=("${@:3}")
    BLITZ_HOME="$REPO" BLITZ_ABLATE=quiet,$ABLATE "$BLZC" run "tools/dangle_scan/$name.blz" "$OUT/$name.c" >"$OUT/$name.log" 2>&1 \
        || { echo "✗ dangle scan: tools/dangle_scan/$name.blz does not compile:"; sed -n 1,5p "$OUT/$name.log"; exit 1; }
    gcc $BLZ_CSEM $BLZ_CSIZE "${flags[@]}" "$OUT/$name.c" -o "$OUT/$report" -lm -w
    scan "$OUT/$report.report" "$OUT/$report"
    [ ! -s "$OUT/$report.report.stopped" ] || { echo "✗ dangle scan: tools/dangle_scan/$name.blz was not scanned: $(cat "$OUT/$report.report.stopped")"; exit 1; }
    # A free whose arena's current chunk was behind the arena (a bump with no
    # __BLZ_DANGLE_SYNC) read less than it handed out: the run is not a scan.
    # EVIDENCE(memint-lost): a short read fails the scan
    if grep -q '^lost' "$OUT/$report.report.a"; then
        echo "✗ dangle scan: tools/dangle_scan/$name.blz lost $(awk -F'\t' '$1 == "lost" { print $2 }' "$OUT/$report.report.a") read(s) or table entries — a read came up short of what its arena handed out"
        exit 1
    fi
}

# A run that did not end is no scan, whatever it had said by then: killed, past its
# limit, gone with no report, or dead under the second layout alone.
ends_test() {
    local want script LIMIT_S=1 line='printf "run\tfrees=1\n" >&3'
    while IFS='|' read -r want script; do
        scan "$OUT/ends" timeout "$LIMIT_S" bash -c "$script"
        if { [ -z "$want" ] && [ -s "$OUT/ends.stopped" ]; } || ! grep -qF -- "$want" <(cat "$OUT/ends.stopped"; echo); then
            echo "✗ dangle scan self-test: a program that does \`$script\` is read as '$(cat "$OUT/ends.stopped")', want '$want'"; exit 1
        fi
    done <<ENDS
|$line
|$line; exit 1
killed (signal 9)|kill -9 \$\$
killed (signal 9)|printf "word\tx\n" >&3; kill -9 \$\$
killed (signal 6)|kill -6 \$\$
at its limit of 1 s|sleep 5
exit 3 and wrote no|exit 3
under the second layout|if [ "\$(( 0x\$(cat /proc/self/personality) & 0x40000 ))" -ne 0 ]; then kill -9 \$\$; fi; printf "word\tx\nrun\tfrees=1\n" >&3
ENDS
}

# EVIDENCE(memint-scan): the planted pointers are kept though nothing reads them
# EVIDENCE(memint-selftest): the planted pointer is kept and the control is clean
self_test() {
    ends_test
    run_fixture planted
    run_fixture clean
    if ! grep -q $'\tfreed_in=user\tby=destroy\t' "$OUT/planted.report.kept"; then
        echo "✗ dangle scan self-test: the planted dangling pointer was not kept as freed in user:"
        cat "$OUT/planted.report.a"; exit 1
    fi
    local cf; cf=$(frees_of "$OUT/clean.report.a")
    if [ "$cf" -lt 1 ] || [ -s "$OUT/clean.report.kept" ]; then
        echo "✗ dangle scan self-test: the control must be read and clean (frees read $cf):"
        cat "$OUT/clean.report.a"; exit 1
    fi
    # The padding control, built without the clearing flags, must keep a
    # word: its never-initialized automatic is undefined under any compiler,
    # so one that keeps none is a scan that does not see undefined bytes, and
    # its clean run below would say nothing about them.
    run_fixture padded padded_raw -I lib -DBLITZ_DANGLE_SCAN -O1
    run_fixture padded
    if [ ! -s "$OUT/padded_raw.report.kept" ]; then
        echo "✗ dangle scan self-test: tools/dangle_scan/padded.blz built without ${CLEAR_FLAGS[*]} keeps no word — its never-initialized bytes (padded.h) were not seen:"
        cat "$OUT/padded_raw.report.a"; exit 1
    fi
    local pf; pf=$(frees_of "$OUT/padded.report.a")
    if [ "$pf" -lt 1 ] || [ -s "$OUT/padded.report.kept" ]; then
        echo "✗ dangle scan self-test: a struct's padding read as a pointer — the scan build does not clear it (frees read $pf):"
        cat "$OUT/padded.report.a"; exit 1
    fi
    # A free written `unkept(...)` is filed under its own site too: the times it
    # ran, and the words that point into what it gave up (tools/unkept_scan.sh).
    run_fixture planted_unkept
    local site; site=$(awk '/unkept\(s\.destroy\(\)\)/ { print NR; exit }' tools/dangle_scan/planted_unkept.blz)
    site="unkept(s.destroy()) at tools/dangle_scan/planted_unkept.blz:$site"
    if ! grep -q $'\tunkept='"$site"'$' "$OUT/planted_unkept.report.kept" || ! grep -q $'^unkept\tat='"$site"$'\tfrees=1$' "$OUT/planted_unkept.report.a"; then
        echo "✗ dangle scan self-test: the planted pointer was not filed under its unkept free ($site):"
        cat "$OUT/planted_unkept.report.a"; exit 1
    fi
    # The scan reads each chunk up to what it handed out (#957): a pointer is
    # seen wherever the program can have written it — stored long before the
    # free in memory not written since, written between two frees of one arena,
    # in the last allocation of an arena read at exit (the current chunk's
    # offset, which the scan build keeps exact), in a holder arena reset and
    # reused, in a chunk grown into after a restart, in an arena made where
    # another was destroyed (the default build reuses its chunk), in a Pool
    # slot handed out again below the offset, in a vector grown in place as its
    # arena's last allocation (arena_try_extend), in an allocation placed past
    # its chunk's ready part (the slow path, same chunk) — one per place a bump
    # moves the offset. Each plants one, freed in `plant`.
    for fx in planted_long_before planted_between_frees planted_below_offset planted_reset_reused planted_restart_grown planted_chunk_reused planted_pool_slot planted_extend_in_place planted_beyond_ready; do
        run_fixture "$fx"
        if ! grep -q $'\tfreed_in=plant\t' "$OUT/$fx.report.kept"; then
            echo "✗ dangle scan self-test: the pointer tools/dangle_scan/$fx.blz plants was not kept as freed in plant:"
            cat "$OUT/$fx.report.a"; exit 1
        fi
    done
    # A destroy written `unkept(...)` also retires the arena's handle: what the
    # word answers for may carry the handle beside it, so a kept handle must be seen, and
    # filed under the free that retired it (lib/preamble.h, __blitz_dangle_handle).
    run_fixture planted_handle
    local hsite; hsite=$(awk '/unkept\(s\.destroy\(\)\)/ { print NR; exit }' tools/dangle_scan/planted_handle.blz)
    hsite="unkept(s.destroy()) at tools/dangle_scan/planted_handle.blz:$hsite"
    if ! grep -q $'\thandle\tunkept='"$hsite"'$' "$OUT/planted_handle.report.kept"; then
        echo "✗ dangle scan self-test: the planted handle was not kept under both layouts and filed under its unkept free ($hsite):"
        cat "$OUT/planted_handle.report.a"; exit 1
    fi
    # tools/dangle_scan/ is out of the `outside-harness` scope because this is
    # its harness (tools/blz_corpus.sh): a program there it does not run would
    # be compiled by no gate at all.
    local f base ran r
    for f in tools/dangle_scan/*.blz; do
        base=$(basename "$f" .blz); ran=0
        for r in "${RAN[@]}"; do [ "$r" = "$base" ] && ran=1; done
        [ "$ran" -eq 1 ] || { echo "✗ dangle scan self-test: $f is in the fixtures' directory but the self-test does not run it — add it to self_test"; exit 1; }
    done
    echo "self-test: the planted pointer is kept under both layouts ($(wc -l < "$OUT/planted.report.kept") word, freed in user), and so is the planted handle ($(wc -l < "$OUT/planted_handle.report.kept") word); the control is read ($cf frees) and clean; undefined bytes ($(wc -l < "$OUT/padded_raw.report.kept") word(s) without the clearing flags) are cleared ✓"
}

self_test
[ "$mode" = "--self-test" ] && exit 0

[ -s build/output.c ] || { echo "✗ dangle scan: no build/output.c — run blz rebuild first"; exit 1; }
gcc $BLZ_CSEM $BLZ_CSIZE "${SCAN_FLAGS[@]}" build/output.c -o "$OUT/blitzc_scan" -lm -w
KEPT="$OUT/kept.tsv"
: > "$KEPT"
# input, then the runtime's `unkept` line: a free written `unkept(...)` and
# the times it ran on that input.
UNKEPT="$OUT/unkept.tsv"
: > "$UNKEPT"
frees=0; ruled_out=0; inputs=0; lost=0; unread=()

# <input>: the scan build compiles it; what is kept is filed under its name.
# The report is written when the compiler exits (atexit); an input whose
# compile did not end (stopped, above) was not scanned.
scan_input() {
    local f=$1 n
    scan "$OUT/one" env BLITZ_HOME="$REPO" timeout "$LIMIT_S" "$REPO/tools/blzc.sh" "$OUT/blitzc_scan" run "$f" "$OUT/one.c"
    inputs=$((inputs + 1))
    if [ -s "$OUT/one.stopped" ]; then unread+=("$f: $(cat "$OUT/one.stopped")"); fi
    frees=$((frees + $(frees_of "$OUT/one.a")))
    grep -q '^lost' "$OUT/one.a" && lost=$((lost + 1))
    n=$(wc -l < "$OUT/one.kept")
    ruled_out=$((ruled_out + $(words_of "$OUT/one.a") - n))
    [ "$n" -eq 0 ] || sed "s|^|$f\t|" "$OUT/one.kept" >> "$KEPT"
    grep '^unkept' "$OUT/one.a" | sed "s|^|$f\t|" >> "$UNKEPT" || true
}

scan_input src/main.blz
# (Before what it emitted is compared: a compile that was stopped emitted nothing to compare.)
[ "${#unread[@]}" -eq 0 ] || { echo "✗ dangle scan: the compiler's own source was not scanned: ${unread[0]}"; exit 1; }
# The scan reads and counts; it changes nothing the compiler emits.
BLITZ_HOME="$REPO" "$REPO/tools/blzc.sh" "$BLZC" run src/main.blz "$OUT/ref.c" >/dev/null 2>&1
cmp -s "$OUT/one.c" "$OUT/ref.c" \
    || { echo "✗ dangle scan: the scan build emits different C for src/main.blz than $BLZC does"; exit 1; }
# The compiler frees an arena for every function it checks: a report with a
# handful of frees is a scan that did not run.
[ "$frees" -ge 1000 ] || { echo "✗ dangle scan: only $frees free(s) read on the compiler's own source — the scan is not running"; exit 1; }
if [ "$mode" = "--corpus" ]; then
    # The listing first, into a file: a listing that fails inside a process
    # substitution is an empty loop, and a scan of the compiler's source alone
    # that says it scanned the corpus.
    # A listing that does not name the compiler's own source is not the
    # repository's, whatever else it holds.
    tools/blz_corpus.sh > "$OUT/corpus.lst"
    listed=$(tr -cd '\0' < "$OUT/corpus.lst" | wc -c)
    if ! grep -qzx './src/main.blz' "$OUT/corpus.lst" || [ "$listed" -lt 2 ]; then
        echo "✗ dangle scan: tools/blz_corpus.sh listed $listed program(s)$(grep -qzx './src/main.blz' "$OUT/corpus.lst" || echo ', src/main.blz not among them') — there is no corpus to scan"
        exit 1
    fi
    while IFS= read -r -d '' f; do
        [ "$f" = "./src/main.blz" ] && continue
        # A program the compiler rejects is an input like any other: the
        # passes that reject it free arenas too.
        scan_input "$f"
    done < "$OUT/corpus.lst"
    [ "$inputs" -eq "$listed" ] || { echo "✗ dangle scan: tools/blz_corpus.sh listed $listed program(s) and $inputs were scanned"; exit 1; }
fi
[ "$lost" -eq 0 ] || { echo "✗ dangle scan: on $lost input(s) the scan ran out of room for a table — it measured less than it claims"; exit 1; }
if [ "${#unread[@]}" -gt 0 ]; then
    echo "✗ dangle scan: ${#unread[@]} of $inputs input(s) were not scanned:"
    printf '  %s\n' "${unread[@]:0:20}"
    exit 1
fi

words=$(wc -l < "$KEPT")
{
    echo "**Dangling-pointer scan** over $inputs input(s): $frees arena frees read, **$words word(s) kept** — a pointer into an arena freed before its holder, the same under two address-space layouts. $ruled_out look-alike(s) (an integer that spelled an address under one layout) ruled out."
    if [ "$words" -gt 0 ]; then
        echo
        echo '| freed in | by | the arena freed was made at | held by the arena made at | found when | words | inputs | first input |'
        echo '|---|---|---|---|---|---|---|---|'
        # kept.tsv: the input, then the `word` line as the runtime wrote it.
        awk -F'\t' '{ key = $8 "\t" $9 "\t" $10 "\t" $11 "\t" $12 " " $13; W[key]++; if (!(key in F)) F[key] = $1; if (!((key, $1) in S)) { S[key, $1] = 1; N[key]++ } }
                    END { for (key in W) { split(key, p, "\t"); for (i = 1; i <= 5; i++) sub(/^[a-z_]*=/, "", p[i]);
                              printf "| `%s` | %s | `%s` | `%s` | %s | %d | %d | `%s` |\n", p[1], p[2], p[3], p[4], p[5], W[key], N[key], F[key] } }' "$KEPT" | sort
    fi
} > "$OUT/summary.md"

# The corpus read, each free the compiler's source writes `unkept(...)` gets
# its row: the times it ran and the words kept of what it gave up
# (tools/unkept_scan.tsv, which `blz check` holds the source to). The compiler's
# own source alone may not reach every one of them, so only the corpus writes
# the table.
if [ "$mode" = "--corpus" ]; then
    tools/unkept_scan.sh --write "$UNKEPT" "$KEPT"
fi

if [ "$words" -gt 0 ]; then
    echo "✗ dangle scan: an arena was freed while another still pointed into it"
    cat "$OUT/summary.md"
    exit 3
fi
if [ "$mode" = "--corpus" ]; then
    tools/unkept_scan.sh --check || exit 1
fi
echo "✓ dangle scan: $inputs input(s), $frees arena frees read, no pointer into an arena freed before its holder ($ruled_out integer look-alike(s) ruled out by the second layout)"
