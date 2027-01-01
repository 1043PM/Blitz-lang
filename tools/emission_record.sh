#!/usr/bin/env bash
#
# THE EMISSION RECORD — what the compiler emits for a fixed corpus, committed,
# in numbers that move only when the emission does.
#
# WHY (#391). Every program pays its C compile on every turn of an agent's edit
# loop, and that cost grew with std/ for programs that never called what was
# added: between 908ef806 and c997708d, `println(1)`'s emitted C went from 87 KB
# to 137 KB and its object text from 40 KB to 77 KB, because thirteen functions
# moved from C into Blitz bodies in std/io.blz. Nothing showed it in the diff
# that did it. Wall time cannot show it either: on a shared machine the same
# compile ranges over ±50%. These numbers do not — the same compiler, std/ and C
# compiler give the same bytes on every run — so a growth is a line of a diff,
# made in the commit that causes it.
#
# WHAT. tools/emission_record.tsv holds one row per program of the corpus:
#   c_bytes     the size of the C `blz run` compiles (the compiler's `run`
#               output), with the two locations that differ between checkouts
#               written relative — the checkout's own path (std/ files in `#line`
#               directives) and the program's directory — and every source
#               POSITION counted at one width: a `#line` directive's number and a
#               `<file>.blz:<line>` a stop message names are written `1`. Moving
#               code within a std/ file renumbers the positions of every kept
#               function after it, and a number that gains a digit is not C added:
#               without this, an unreachable function inserted above a kept one
#               moved 056_open_files by 2 bytes. The C gcc compiles keeps its
#               real numbers.
#   bodies      the function definitions in that C — the ones gcc reports
#               (`-aux-info`) whose origin is the unit itself: the .c file or a
#               file its own `#line` directives name. A definition in a header
#               the unit includes (lib/preamble.h, libc) is not the emission's.
#   text_bytes  the `.text*` sections of its object, compiled as `blz run`
#               compiles it — $BLZ_CSEM $BLZ_CSIZE -O0 $BLZ_CCHAIN
#               (tools/cflags.sh, tools/stop_chain.sh) — with gcc, `-c`, and
#               summed from `size -A`. This is where a runtime helper the C
#               calls (lib/preamble.h) shows, which c_bytes cannot see.
#
# THE CORPUS, derived rather than listed:
#   println1     `fn main() println(1) end` — the fixed cost of every program.
#   rosetta/<e>  every directory under rosetta/, globbed. An entry is compiled,
#                never run, in a scratch copy of its directory: 503 opens
#                sockets only when it runs, and a PROJECT entry (030: a
#                blitz.toml and packages/) is installed first, from a scratch
#                registry of its own packages, exactly as the rosetta gate
#                builds it (tools/rosetta_project.sh — one definition for both).
#                So every entry compiles standalone and none is left out; an
#                entry that cannot be compiled is a FAILED row, which fails the
#                gate and cannot be written into the record.
#   large5000    the issue's 5 000-function generator, its Blitz half (55 004
#                lines; the program prints 9561509).
#
# THE GATE (`--check`, inside `blz check`). The record the tree produces must be
# the committed one, row for row. A change in either direction fails — a growth
# so it is accepted on purpose, a saving so it is not left as slack a later
# growth hides in — and is accepted by running `--update` and committing the
# file in the same commit as the change, saying in its body why the program
# grew. A new rosetta entry is a new row, so it is the same: the record is never
# silently a corpus short.
#
# THE C COMPILER. c_bytes and bodies are the Blitz compiler's alone and compared
# on every machine. text_bytes is also gcc's: a different gcc gives a different
# number for the same C. The record names the gcc it was measured with (version
# and target), and text_bytes is compared only under that gcc; under another the
# check says so on every run, naming both, and still compares the other two
# columns. `--update` re-measures all three with the gcc at hand.
#
# NON-VACUITY (`--self-test`, run by `blz check` before the gate). On a copy of
# std/ + lib/, with a fixture program that calls one probe function of
# std/io.blz: one more std function that nothing calls leaves the fixture's row
# unchanged in every column (rule 1 of #391 holds: an unreachable function costs
# a program nothing — it is inserted above the probe, so the probe's positions
# move too), and the probe calling one more function changes c_bytes,
# bodies (+1) and text_bytes (the record sees a reachable one). Then the verdict
# itself: a record equal to its baseline passes; one with a changed row fails,
# under the baseline's gcc and under another; a changed text_bytes alone fails
# under the baseline's gcc and is reported, not failed, under another.
#
# Usage:
#   tools/emission_record.sh              print the record the tree produces
#   tools/emission_record.sh --check      exit 1 when it differs from tools/emission_record.tsv
#   tools/emission_record.sh --update     rewrite tools/emission_record.tsv
#   tools/emission_record.sh --self-test  the non-vacuity proof above
#
# Environment: BLITZC (default <repo>/build/blitzc), JOBS (default: the
# cores; lowered to what memory holds, tools/fanout.sh).
set -uo pipefail
export LC_ALL=C

REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
SELF="$REPO/tools/$(basename "$0")"
RECORD="$REPO/tools/emission_record.tsv"
BLITZC="${BLITZC:-$REPO/build/blitzc}"
[ -f "$BLITZC.exe" ] && BLITZC="$BLITZC.exe"
JOBS="${JOBS:-}"
LARGE_N=5000

# shellcheck source=tools/cflags.sh
. "$REPO/tools/cflags.sh"
# shellcheck source=tools/stop_chain.sh
. "$REPO/tools/stop_chain.sh"
# shellcheck source=tools/blz_emit.sh
. "$REPO/tools/blz_emit.sh"
# shellcheck source=tools/rosetta_project.sh
. "$REPO/tools/rosetta_project.sh"

red()   { printf '\033[31m%s\033[0m\n' "$*" >&2; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
note()  { printf '\033[33m%s\033[0m\n' "$*" >&2; }

COLUMNS_LINE="$(printf 'program\tc_bytes\tbodies\ttext_bytes')"

toolchain() { printf 'gcc %s %s' "$(gcc -dumpfullversion 2>/dev/null)" "$(gcc -dumpmachine 2>/dev/null)"; }

# The issue's generator, its Blitz half: N functions of one shape and a main
# that calls each once.
gen_large() {   # <n>
    awk -v n="$1" 'BEGIN {
        for (i = 0; i < n; i++) {
            printf "fn f_%d(x: i64) -> i64\n    const a: i64 = x * 3 + %d\n    match a %% 4\n", i, i
            printf "        case 0 => return a / 2 + %d\n        case 1 => return a - %d\n", i % 97, i % 13
            printf "        case 2 => return a * 2 %% 1000\n        case _ => return a + 1\n    end\nend\n\n"
        }
        printf "fn main()\n    mut s: i64 = 0\n"
        for (i = 0; i < n; i++) printf "    s = s + f_%d(s %% 100)\n", i
        printf "    println(s)\nend\n"
    }'
}

# A literal string as a sed pattern.
sed_lit() { printf '%s' "$1" | sed 's/[][\.*^$|/]/\\&/g'; }

# row <name> <program-dir> <blitz-home> <work-dir>: one row of the record on
# stdout, or `<name>\tFAILED\t<why>\t<log>`. The program directory is copied
# (or, for a project entry, installed) under <work-dir> and compiled there.
row() {
    local name="$1" src="$2" home="$3" w="$4" cdir
    rm -rf "$w"; mkdir -p "$w"
    if [ ! -f "$src/main.blz" ]; then
        printf '%s\tFAILED\tno main.blz\t-\n' "$name"; return
    fi
    if [ -f "$src/blitz.toml" ]; then
        if ! rosetta_project "$src" "$w" "$home"; then
            printf '%s\tFAILED\tblz install\t%s\n' "$name" "$w/install.log"; return
        fi
        cdir="$w/proj"
    else
        cp -R "$src" "$w/prog"
        cdir="$w/prog"
    fi
    if ! (cd "$cdir" && BLITZ_HOME="$home" blz_emit "$w/raw.c" "$BLITZC" run main.blz) > "$w/emit.log" 2>&1; then
        printf '%s\tFAILED\tblitzc\t%s\n' "$name" "$w/emit.log"; return
    fi
    # The two locations that differ between checkouts, written relative.
    sed -e "s/$(sed_lit "$home/")//g" -e "s/$(sed_lit "$cdir/")//g" "$w/raw.c" > "$w/unit.c"
    if ! gcc $BLZ_CSEM $BLZ_CSIZE -I "$home/lib" -c "$w/unit.c" -o "$w/unit.o" -O0 $BLZ_CCHAIN -w -aux-info "$w/unit.aux" > "$w/gcc.log" 2>&1; then
        printf '%s\tFAILED\tgcc\t%s\n' "$name" "$w/gcc.log"; return
    fi
    local bytes bodies text
    # Counted with every source position at one width: moving code within a
    # .blz file renumbers the positions of what follows it, which is not C
    # added or removed.
    sed -E -e 's/^#line [0-9]+ /#line 1 /' -e 's/([.]blz):[0-9]+/\1:1/g' "$w/unit.c" > "$w/count.c"
    bytes=$(wc -c < "$w/count.c" | tr -d ' ')
    # -aux-info heads each declaration with `/* <file>:<line>:<k><F|C> */`;
    # F marks a definition. The unit's own files: itself, and every file its
    # `#line` directives name.
    { printf '%s\n' "$w/unit.c"; sed -n 's/^#line [0-9][0-9]* "\(.*\)"$/\1/p' "$w/unit.c"; } | sort -u > "$w/own.txt"
    bodies=$(awk '
        FNR == NR { own[$0] = 1; next }
        $1 == "/*" && $2 ~ /:[0-9]+:.F$/ {
            f = $2; sub(/:[0-9]+:.F$/, "", f)
            if (f in own) n++
        }
        END { print n + 0 }' "$w/own.txt" "$w/unit.aux")
    text=$(size -A "$w/unit.o" | awk '$1 ~ /^\.text/ { s += $2 } END { print s + 0 }')
    printf '%s\t%s\t%s\t%s\n' "$name" "$bytes" "$bodies" "$text"
}

# The corpus as `<name>\t<program-dir>` lines, in record order. The generated
# programs are written under <work>.
corpus() {   # <work>
    local work="$1" d
    mkdir -p "$work/gen/println1" "$work/gen/large$LARGE_N"
    printf 'fn main()\n    println(1)\nend\n' > "$work/gen/println1/main.blz"
    printf 'println1\t%s\n' "$work/gen/println1"
    for d in "$REPO"/rosetta/*/; do
        d="${d%/}"
        printf 'rosetta/%s\t%s\n' "$(basename "$d")" "$d"
    done
    gen_large "$LARGE_N" > "$work/gen/large$LARGE_N/main.blz"
    printf 'large%s\t%s\n' "$LARGE_N" "$work/gen/large$LARGE_N"
}

# measure <home> <out-file>: the whole record, rows in corpus order.
measure() (
    local home="$1" out="$2" work
    work="$(mktemp -d "${TMPDIR:-/tmp}/blitz_emission.XXXXXX")" || return 2
    trap 'rm -rf "$work"' EXIT
    corpus "$work" > "$work/corpus.tsv"
    local i=0 name dir
    while IFS=$'\t' read -r name dir; do
        printf '%s\t%s\t%s\t%s\n' "$i" "$name" "$dir" "$work/p$i"
        i=$((i + 1))
    done < "$work/corpus.tsv" > "$work/jobs.tsv"
    # Each job writes its row to its own file; the record is assembled in
    # corpus order afterwards, so parallelism cannot reorder it.
    # The width: JOBS lowered to what memory holds (tools/fanout.sh).
    . "$REPO/tools/fanout.sh"
    tr '\t' '\n' < "$work/jobs.tsv" | xargs -d '\n' -n 4 -P "$(BLITZ_TEST_JOBS="${JOBS:-${BLITZ_TEST_JOBS:-}}" blz_fanout_jobs)" \
        bash "$SELF" --row "$home" > /dev/null
    {
        printf '# The emission record — tools/emission_record.sh writes it (--update) and `blz check` holds the tree to it (--check).\n'
        printf '# text_bytes measured with: %s\n' "$(toolchain)"
        printf '%s\n' "$COLUMNS_LINE"
        while IFS=$'\t' read -r i name dir pw; do
            if [ -s "$pw.row" ]; then cat "$pw.row"; else printf '%s\tFAILED\tno row\t-\n' "$name"; fi
        done < "$work/jobs.tsv"
    } > "$out"
    # Failed rows point into the work directory: keep it when there is one.
    if grep -q $'\tFAILED\t' "$out"; then
        note "(the failed rows' logs are kept under $work)"
    else
        rm -rf "$work"
    fi
)

rows_of() { grep -v '^#' "$1" | tail -n +2; }
gcc_of()  { sed -n 's/^# text_bytes measured with: //p' "$1"; }

# verdict <baseline> <current>: 0 when the current record is the baseline's,
# printing what moved otherwise.
verdict() {
    local base="$1" cur="$2" bgcc cgcc same_gcc=1 cols="1-4"
    bgcc=$(gcc_of "$base"); cgcc=$(gcc_of "$cur")
    if [ "$bgcc" != "$cgcc" ]; then
        same_gcc=0; cols="1-3"
        note "text_bytes NOT compared: the record was measured with '$bgcc', this machine has '$cgcc'."
        note "  c_bytes and bodies are compared; \`tools/emission_record.sh --update\` re-measures all three here."
    fi
    if [ "$(head -n 3 "$base" | tail -n 1)" != "$COLUMNS_LINE" ]; then
        red "✗ $base has no '$COLUMNS_LINE' header line"; return 1
    fi
    if diff -q <(rows_of "$base" | cut -f "$cols") <(rows_of "$cur" | cut -f "$cols") > /dev/null; then
        return 0
    fi
    red "✗ The emission record changed — what the compiler emits for the corpus is not what tools/emission_record.tsv says:"
    awk -F '\t' -v same="$same_gcc" '
        FNR == NR { b[$1] = $0; bb[$1] = $2; bd[$1] = $3; bt[$1] = $4; order[++n] = $1; next }
        {
            seen[$1] = 1
            if (!($1 in b)) { printf "    + %-34s %s B, %s bodies, .text %s B   (new in the corpus)\n", $1, $2, $3, $4; next }
            if ($2 == bb[$1] && $3 == bd[$1] && (!same || $4 == bt[$1])) next
            printf "    ~ %-34s C %s -> %s B (%+d), bodies %s -> %s (%+d)", $1, bb[$1], $2, $2 - bb[$1], bd[$1], $3, $3 - bd[$1]
            if (same) printf ", .text %s -> %s B (%+d)", bt[$1], $4, $4 - bt[$1]
            printf "\n"
        }
        END { for (i = 1; i <= n; i++) if (!(order[i] in seen)) printf "    - %-34s (no longer in the corpus)\n", order[i] }
    ' <(rows_of "$base") <(rows_of "$cur") >&2
    red "  If the change is intended, run \`tools/emission_record.sh --update\` and commit tools/emission_record.tsv"
    red "  in the same commit, saying in its body why the programs grew (or shrank)."
    return 1
}

failed_rows() {   # <record> — print the FAILED rows; 0 when there were some
    local f
    f=$(grep $'\tFAILED\t' "$1") || return 1
    red "✗ Programs of the corpus that could not be measured:"
    printf '%s\n' "$f" | while IFS=$'\t' read -r name _ why log; do
        red "    $name: $why"
        [ -f "$log" ] && head -n 6 "$log" | sed 's/^/        /' >&2
    done
    return 0
}

need_tools() {
    [ -x "$BLITZC" ] || { red "✗ no compiler at $BLITZC — build one (\`blz rebuild\`) or set BLITZC"; exit 2; }
    local t
    for t in gcc size awk xargs; do
        command -v "$t" > /dev/null 2>&1 || { red "✗ $t is required"; exit 2; }
    done
}

# A copy of std/ and lib/ to compile against (the self-test's homes).
home_copy() {   # <dir>
    mkdir -p "$1"
    cp -R "$REPO/std" "$REPO/lib" "$1/"
}

# Insert Blitz text after the first top-level declaration of a std file.
std_insert() {   # <file> <text>
    awk -v text="$2" '{ print } !done && /^end$/ { print ""; print text; done = 1 }' "$1" > "$1.new" && mv "$1.new" "$1"
}

self_test() (
    need_tools
    local t fails=0
    t="$(mktemp -d "${TMPDIR:-/tmp}/blitz_emission_selftest.XXXXXX")" || exit 2
    # shellcheck disable=SC2064
    trap "rm -rf '$t'" EXIT
    fail_st() { red "✗ emission record self-test: $*"; fails=$((fails + 1)); }

    local probe='pub fn File_emissionProbe(n: i64) -> i64
    return n * 3 + 1
end'
    local probe_more='pub fn File_emissionProbe(n: i64) -> i64
    return File.emissionMore(n) + 1
end

pub fn File_emissionMore(n: i64) -> i64
    return n * 7 - 2
end'
    local unreached='pub fn File_emissionUnreached(n: i64) -> i64
    return n * 5 + 3
end'
    home_copy "$t/base";  std_insert "$t/base/std/io.blz" "$probe"
    home_copy "$t/unr";   std_insert "$t/unr/std/io.blz" "$probe"; std_insert "$t/unr/std/io.blz" "$unreached"
    home_copy "$t/reach"; std_insert "$t/reach/std/io.blz" "$probe_more"
    mkdir -p "$t/prog"
    printf 'fn main()\n    println(File.emissionProbe(4))\nend\n' > "$t/prog/main.blz"

    local rb ru rr
    rb=$(row fixture "$t/prog" "$t/base" "$t/w_base")
    ru=$(row fixture "$t/prog" "$t/unr" "$t/w_unr")
    rr=$(row fixture "$t/prog" "$t/reach" "$t/w_reach")
    local r
    for r in "$rb" "$ru" "$rr"; do
        case "$r" in *$'\tFAILED\t'*) fail_st "a fixture did not compile: $r"; head -n 8 "$(cut -f4 <<< "$r")" >&2 ;; esac
    done
    if [ "$fails" -eq 0 ]; then
        [ "$ru" = "$rb" ] || fail_st "an unreachable std function changed the record: '$rb' -> '$ru' (rule 1 of #391 does not hold)"
        local bb bd bt nb nd nt
        IFS=$'\t' read -r _ bb bd bt <<< "$rb"
        IFS=$'\t' read -r _ nb nd nt <<< "$rr"
        [ "$nb" -gt "$bb" ] || fail_st "a reachable std function did not grow c_bytes ($bb -> $nb)"
        [ "$nd" -eq $((bd + 1)) ] || fail_st "a reachable std function did not add one body ($bd -> $nd)"
        [ "$nt" -gt "$bt" ] || fail_st "a reachable std function did not grow text_bytes ($bt -> $nt)"
        [ "$bd" -ge 2 ] || fail_st "the fixture's base row counts $bd bodies — main and the probe are two"
    fi

    # The verdict, on records built from those rows.
    mkrec() {   # <file> <gcc> <row>
        { printf '# fixture\n# text_bytes measured with: %s\n%s\n%s\n' "$2" "$COLUMNS_LINE" "$3"; } > "$1"
    }
    local g; g=$(toolchain)
    local text_only; text_only=$(awk -F '\t' -v OFS='\t' '{ $4 = $4 + 16; print }' <<< "$rb")
    mkrec "$t/b.tsv" "$g" "$rb"
    mkrec "$t/same.tsv" "$g" "$rb"
    mkrec "$t/grown.tsv" "$g" "$rr"
    mkrec "$t/grown_other.tsv" "gcc 0.0 other-target" "$rr"
    mkrec "$t/text_same.tsv" "$g" "$text_only"
    mkrec "$t/text_other.tsv" "gcc 0.0 other-target" "$text_only"
    verdict "$t/b.tsv" "$t/same.tsv" 2> /dev/null      || fail_st "a record equal to its baseline fails the verdict"
    verdict "$t/b.tsv" "$t/grown.tsv" 2> /dev/null     && fail_st "a grown row passes the verdict"
    verdict "$t/b.tsv" "$t/grown_other.tsv" 2> /dev/null && fail_st "a grown row passes the verdict under another gcc"
    verdict "$t/b.tsv" "$t/text_same.tsv" 2> /dev/null && fail_st "a changed text_bytes passes the verdict under the record's gcc"
    verdict "$t/b.tsv" "$t/text_other.tsv" 2> "$t/other.err" || fail_st "a changed text_bytes fails under another gcc, where it cannot be compared"
    grep -q 'NOT compared' "$t/other.err" || fail_st "under another gcc the verdict does not say text_bytes was not compared"
    # A program added to the corpus is a change too.
    { cat "$t/same.tsv"; printf 'extra\t1\t1\t1\n'; } > "$t/added.tsv"
    verdict "$t/b.tsv" "$t/added.tsv" 2> /dev/null     && fail_st "a program added to the corpus passes the verdict"

    if [ "$fails" -ne 0 ]; then exit 1; fi
    green "✓ emission record self-test: an unreachable std function leaves the row unchanged ($rb), a reachable one moves it ($rr), and the verdict fails every change it should"
)

case "${1:-}" in
    --row)
        # Internal: one job of measure(). --row <home> <i> <name> <dir> <work>
        row "$4" "$5" "$2" "$6" > "$6.row.tmp" && mv "$6.row.tmp" "$6.row"
        ;;
    --self-test)
        self_test
        ;;
    --check|--update|"")
        need_tools
        tmp="$(mktemp "${TMPDIR:-/tmp}/blitz_emission_record.XXXXXX")" || exit 2
        trap 'rm -f "$tmp"' EXIT
        measure "$REPO" "$tmp"
        case "${1:-}" in
            "")
                cat "$tmp"
                failed_rows "$tmp" && exit 1
                exit 0 ;;
            --update)
                failed_rows "$tmp" && { red "  tools/emission_record.tsv was not written."; exit 1; }
                cp "$tmp" "$RECORD"
                green "✓ wrote tools/emission_record.tsv ($(rows_of "$RECORD" | wc -l | tr -d ' ') programs, $(toolchain))"
                exit 0 ;;
            --check)
                failed_rows "$tmp" && exit 1
                [ -f "$RECORD" ] || { red "✗ no tools/emission_record.tsv — run \`tools/emission_record.sh --update\` and commit it"; exit 1; }
                verdict "$RECORD" "$tmp" || exit 1
                green "✓ emission record: $(rows_of "$tmp" | wc -l | tr -d ' ') programs emit what tools/emission_record.tsv records"
                exit 0 ;;
        esac
        ;;
    *)
        sed -n '/^# Usage:/,/^# Environment/p' "$0" | sed 's/^# \{0,1\}//' >&2
        exit 2 ;;
esac
