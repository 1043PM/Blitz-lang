#!/usr/bin/env bash
# own tree: it compares two trees, and each compile names its own.
# R79 (#227, R70 D3) — what an origin site on Error costs.
#
# Compares two checkouts of the compiler: BASE (master) and VAR (the branch
# experiment/error-origin-site, where every Result_T carries `const char* origin`).
# Both must have been built with their own `./blitz.sh rebuild` first, so each
# has build/blitzc and the build/output.c it was linked from.
#
#   benchmark/result_origin/run.sh <base-checkout> <variant-checkout> [runs] [out-dir]
#
# Writes <out-dir>/raw.tsv (one row per run) and prints the summary table.
# Without an <out-dir> the run's files go to a scratch directory removed when it
# ends; name one to keep raw.tsv.
# Counters: user-space instructions and cycles (pstat.c, the perf_event_open
# counters behind `perf stat -e instructions:u,cycles:u`). Runs alternate
# base/variant so drift lands on both, pinned to one CPU.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE="$(cd "${1:?base checkout}" && pwd)"
VAR="$(cd "${2:?variant checkout}" && pwd)"
RUNS="${3:-10}"
if [ -n "${4:-}" ]; then
    OUT="$4"
else
    OUT="$(mktemp -d "${TMPDIR:-/tmp}/result_origin.XXXXXX")"
    trap 'rm -rf "$OUT"' EXIT
fi
CPU="${RESULT_ORIGIN_CPU:-2}"
mkdir -p "$OUT"
RAW="$OUT/raw.tsv"
: > "$RAW"

# The flags `blz rebuild` links the compiler with and `blz run --release` links a
# program with (tools/cflags.sh), read from BASE so both sides get the same ones.
. "$BASE/tools/cflags.sh"

gcc -O2 -o "$OUT/pstat" "$HERE/pstat.c"  # cflags: not Blitz-emitted C

tree() { if [ "$1" = base ]; then echo "$BASE"; else echo "$VAR"; fi; }
# The one place that knows how the compiler's own source is compiled (tools/blzc.sh).
BLZC_SH="$(cd "$(dirname "$0")/../.." && pwd)/tools/blzc.sh"

# measure <bench> <side> <cwd> <command...>
measure() {
    local bench="$1" side="$2" cwd="$3"; shift 3
    local line
    rm -f "$OUT/pstat.out"
    ( cd "$cwd" && PSTAT_OUT="$OUT/pstat.out" taskset -c "$CPU" "$OUT/pstat" "$@" > "$OUT/last.stdout" )
    line="$(cat "$OUT/pstat.out")"
    printf '%s\t%s\t%s\t%s\t%s\n' "$bench" "$side" ${line} >> "$RAW"
}

# ── (a) the self-compile ─────────────────────────────────────────────────────
# Each compiler is relinked from its own checkout's build/output.c at -O2 (what
# `blz rebuild` ships) and at -O3, then compiles src/main.blz. `selfcompile`:
# each compiler on its OWN source. `sameinput`: both on BASE's source, so the
# input is identical and only the compiler differs.
for side in base var; do
    t="$(tree $side)"
    for opt in O2 O3; do
        gcc $BLZ_CSEM $BLZ_CSIZE -I "$t/lib" "$t/build/output.c" -o "$OUT/blitzc.$side.$opt" -$opt -lm -w
    done
done
for i in $(seq "$RUNS"); do
    for opt in O2 O3; do
        for side in base var; do
            measure "selfcompile-$opt" $side "$(tree $side)" "$BLZC_SH" "$OUT/blitzc.$side.$opt" run src/main.blz "$OUT/self.$side.c"
            measure "sameinput-$opt"   $side "$BASE"         "$BLZC_SH" "$OUT/blitzc.$side.$opt" run src/main.blz "$OUT/same.$side.c"
        done
    done
done

# ── (b) the microbenchmarks ──────────────────────────────────────────────────
# Each program is emitted by each checkout's compiler and linked at -O3 twice:
#   call  — every `rb_*` function marked noinline+noipa on its forward
#           declaration, so each call is a real call returning a Result;
#   plain — the emitted C untouched (`blz run --release`), where gcc may inline.
for b in result_hot result_chain result_err; do
    for side in base var; do
        t="$(tree $side)"
        # Compiled from a copy in the out-dir: the compiler leaves its verify
        # cache in the working directory, which must not be this source tree.
        cp "$HERE/$b.blz" "$OUT/$b.blz"
        ( cd "$OUT" && BLITZ_HOME="$t" "$t/build/blitzc" run "$b.blz" "$OUT/$b.$side.plain.c" )
        sed -E 's/^(Result_i64 rb_[a-z0-9_]+\(.*\);)$/__attribute__((noinline, noipa)) \1/' \
            "$OUT/$b.$side.plain.c" > "$OUT/$b.$side.call.c"
        grep -q 'noinline, noipa' "$OUT/$b.$side.call.c" || { echo "run.sh: no rb_* declaration found in $b ($side)" >&2; exit 1; }
        for kind in call plain; do
            gcc $BLZ_CSEM $BLZ_CSIZE -I "$t/lib" "$OUT/$b.$side.$kind.c" -o "$OUT/$b.$side.$kind" -O3 -lm -w
        done
    done
    for kind in call plain; do
        [ "$("$OUT/$b.base.$kind")" = "$("$OUT/$b.var.$kind")" ] || { echo "run.sh: $b ($kind) prints different results on the two sides" >&2; exit 1; }
    done
done
for i in $(seq "$RUNS"); do
    for b in result_hot result_chain result_err; do
        for kind in call plain; do
            for side in base var; do
                measure "$b-$kind" $side "$OUT" "$OUT/$b.$side.$kind"
            done
        done
    done
done

# ── the layout and the return convention ─────────────────────────────────────
for side in base var; do
    t="$(tree $side)"
    printf '#include "preamble.h"\nint main(void){printf("%%zu %%zu %%zu\\n", sizeof(Result_i64), sizeof(Result_void), sizeof(Result_string));return 0;}\n' > "$OUT/sizeof.c"
    gcc $BLZ_CSEM $BLZ_CSIZE -I "$t/lib" "$OUT/sizeof.c" -o "$OUT/sizeof.$side" -O0 -lm -w
    echo "sizeof Result_i64 / Result_void / Result_string ($side): $("$OUT/sizeof.$side")"
    # (The program's `fn rb_step` is `__blitz_own_rb_step` in C, src/codegen_reach.blz; a compiler from before that says `rb_step`.)
    sym=$(nm "$OUT/result_hot.$side.call" | awk '$3 ~ /^(__blitz_own_)?rb_step$/ && !n++ { print $3 }')
    objdump -d --no-show-raw-insn --disassemble="$sym" "$OUT/result_hot.$side.call" | sed -n '/rb_step>:/,$p' > "$OUT/rb_step.$side.s"
    [ -s "$OUT/rb_step.$side.s" ] || { echo "no rb_step in result_hot.$side.call: nothing to compare" >&2; exit 1; }
done

# ── summary: min / median / max per side; variant ÷ base on medians and minima ──
# (instructions repeat to 7 digits; cycles do not on a busy machine, where the
# minimum is the least-disturbed run)
python3 - "$RAW" <<'PY'
import sys, statistics as st
rows = {}
order = []
for line in open(sys.argv[1]):
    bench, side, ins, cyc, wall = line.split()
    if bench not in order: order.append(bench)
    rows.setdefault((bench, side), []).append((int(ins), int(cyc)))
def fmt(v): return f"{min(v):,} / {int(st.median(v)):,} / {max(v):,}"
print("| benchmark | counter | base min / median / max | variant min / median / max | variant ÷ base, medians | variant ÷ base, minima |")
print("|---|---|---|---|---|---|")
for bench in sorted(order):
    for k, name in ((0, "instructions"), (1, "cycles")):
        b = [r[k] for r in rows[(bench, "base")]]
        v = [r[k] for r in rows[(bench, "var")]]
        print(f"| {bench} | {name} | {fmt(b)} | {fmt(v)} | {st.median(v)/st.median(b):.4f} | {min(v)/min(b):.4f} |")
PY
echo "raw rows: $RAW"
