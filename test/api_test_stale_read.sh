#!/usr/bin/env bash
# A string read after its arena was reset or destroyed stops at the read
# (lib/preamble.h, __blitz_live), and the runtime's own stops around it hold.
#
# Every Blitz program here is a use-after-free the lifetime checker rejects at
# compile time, so each is compiled with that family ablated
# (BLITZ_ABLATE, as tools/g_grid.py does): the runtime check is the net under
# test, not L015. That is why they are not `test … stops` blocks, which compile
# under the full checker. Rows, from test/stale_read/:
#   a_wrap        a stale string into a reset arena's kept first chunk, read
#                 once after N resets, N = 1..40, and with 4-bit generations
#                 (-DBLITZ_G_GENBITS=4: the chunk retires on the way)
#   a_every       read after every one of 100 resets: the first read stops
#   b_pool        a chunk through the pool to another arena that writes it
#   b_pool_grown  a grown arena's second chunk, the same way
#   c_trim        a chunk freed to libc and reused by malloc
#   d_retire      4-bit generations: a live string read, then the stale one
#   e_readline    Stdin.readLine's result kept past its arena's reset
#   f_endslice    SAFE: views at the end of a buffer that fills its chunk
#   thread_after_reset  a read on another thread after the reset: the task
#                 shares a pointer into an arena it is not spawned into (L018)
#   g_for_start, g_for_end  a `for`'s start or end bound resets the arena of
#                 a string the body reads: the bounds run after the loop's
#                 hoisted generation tests, so the read keeps its check (#636)
#   h_call_frees, h_call_frees_deep  a loop's body calls, by name, a function
#                 that resets the string's arena through a struct's field
#                 (directly, and two calls deep): the read keeps its check
#                 across the call and stops (#733) — while a loop that calls a
#                 function that frees nothing tests its string once, before
#                 the first pass (the emission row after them)
#   i_shadow      an inner block's `s` holds a string of an arena reset before
#                 the outer `s` was checked: the outer check does not cover the
#                 inner read (the bindings are two, ASTNode.binding_id), which stops
#   k_eq_side     `l.eq(r)` with one side stale, or both, each freed in a function
#                 of its own (the build that retires, which names the free): the
#                 stop names the stale side's, and the left one's when both are
#   b_pool under `ulimit -v 6291456` (the ablation harness's limit): stops
# The grid (tools/l015_grid.py), one stopped cell per string value kind and
# per distinct runtime path of the read, rendered here and run the same way.
# The grid's reading of a run (run_result: `--full` counts a run the stale-read
# stop ended as a confirmed use-after-free), held to every run expect_stale and
# run_c make: `stop:stale` exactly where this test finds the report.
# The runtime's C rows (test/stale_read/*.c), built against lib/:
#   gb_straddle   a chunk across a 1 GB boundary spans two shadow leaves
#   tag_noleaf    __blitz_tag_at on memory no chunk holds stops; on a chunk's
#                 page it answers the chunk's generation
#   leaf_oom      a leaf that cannot be allocated is the take's out of memory
#   len_stop      a length word holds 2^40 - 1 bytes; 2^40, -1, an allocation
#                 of 2^40 and a chunk of 2^40 stop
#   high_claim    a chunk buffer reaching 2^48 stops at its claim
#   retire        -DBLITZ_G_GENBITS=4: a retired chunk's strings stop — its
#                 first generation's and its last's — the fresh chunk's reads,
#                 and a string placed through a raw pointer into the retired
#                 chunk stops at the placement
#   retire_cost   -DBLITZ_G_GENBITS=4: retirements of a 64 KB, a 64 MB and
#                 a 1 GB first chunk each cost at most the pages they spent
#                 (a 64 KB block whole, the ready pages of a larger chunk,
#                 whatever its capacity) and their shadow in address space,
#                 8 pages of RSS and no mapping of their own; the larger
#                 chunks serve on past what they kept; and the first chunk's
#                 string still stops
#   spent_page    a retirement keeps only the pages that spent their
#                 generations: the chunk serves on from the page past them, a
#                 string and a pointer placed there read, no chunk made around
#                 it in 200 arenas covers a spent page, and the strings (and,
#                 with pointer tags, the pointer) on the spent pages stop —
#                 with -DBLITZ_G_GENBITS=4, and as `blz run` builds, at the
#                 real 16-bit generation (131,068 resets)
#   unkept_slide  -DBLITZ_UNKEPT_RETIRE=1, no unit emitted --checked: 20,000
#                 `unkept` frees of a 64 KB arena each retire the pages their
#                 turn used and the chunk serves on from the rest — in address
#                 space at most those pages and a page a turn, resident memory
#                 and mappings by the moves of its runway — and a node kept
#                 from the first turn, one from the last, and a write through
#                 the last each stop naming the free; with and without the tag
#                 runtime (a unit not emitted --checked takes this path in both)
#   ready         a 4 MB chunk's ready bytes grow by the slow path and by an
#                 in-place extension; every string placed before a reset, at
#                 any depth, stops after it; a string placed past every
#                 allocation stops at the placement
#   ready_life    -DBLITZ_G_GENBITS=4: a 4 MB chunk whose ready bytes grew to
#                 2 MB, retired, pooled to the next arena (within one
#                 retirement per 4 arenas) and freed to malloc: each earlier
#                 string 1.9 MB deep stops
#   warm_move     a 40 MB chunk its arena filled to 38 MB, pooled, its end
#                 given back by a trim, and then the chunk an arena past its
#                 first one goes on in (#1031): the strings of the first arena
#                 stop, rewritten, never reached again, and in the part given
#                 back alike, and the second arena's read; and a chunk a
#                 trim cut down, taken back, raises the arenas' peak with
#                 what they hold — as a release builds, at 4-bit
#                 generations, and as `blz run` builds. Linux, where a trim
#                 gives back part of a mapping. And the pool is within its
#                 bounds after the give that pools a chunk, after a block's
#                 retirement by its give (4-bit generations, where a block's
#                 generations run out in 13 resets) and after an `unkept`
#                 free's retirements with no take after them (the build that
#                 retires)
#   fuzz_life     a randomized lifecycle of 12 arenas (allocate, extend,
#                 reset, destroy, malloc churn): no stale string reads and no
#                 live one stops, at 4-bit and at 24-bit generations, and at
#                 4-bit with every chunk a mapping (the build that retires)
# Every case runs, and each failure is listed, so a run with one check taken
# out (RESULTS_B.md, the non-vacuity runs) names every case that check holds up.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/cflags.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_stale_read.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
ABLATE="L015,L018,L021,L001,L001-C"
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -5 <<< "$2"; FAILS=$((FAILS + 1)); }

# build <name> <dir> <ablate: 1|0> [cflags...]: <dir>/main.blz to <dir>/prog
build() {
    local name="$1" d="$2" abl="$3"; shift 3
    local env=(BLITZ_HOME="$REPO")
    [ "$abl" = 1 ] && env+=(BLITZ_ABLATE="$ABLATE")
    if ! (cd "$d" && env "${env[@]}" "$BLITZC" main.blz main.c > fe.log 2>&1); then
        fail "$name: the front end rejected it" "$(cat "$d/fe.log")"; return 1
    fi
    if ! gcc $BLZ_CSEM -w -O0 "$@" -I "$REPO/lib" "$d/main.c" -o "$d/prog" -lm -lpthread 2> "$d/cc.log"; then
        fail "$name: gcc rejected it" "$(tail -5 "$d/cc.log")"; return 1
    fi
}
# The stale-read report, as this test holds the runtime to it.
STALE_RE='^stale: a string read at .* lives in arena memory that was reset or destroyed after the string was made$'
# ran <label> <exit status> <stderr file> — the run is kept, with whether it
# stopped with the stale-read report, for the grid's reading of it at the end.
NRUNS=0
ran() {
    local stale=0
    NRUNS=$((NRUNS + 1))
    cp "$3" "$TMP/run.$NRUNS.err"
    { [ "$2" -ne 0 ] && grep -q "$STALE_RE" "$3"; } && stale=1
    printf '%s\t%s\t%s\t%s\n' "$1" "$stale" "$2" "$TMP/run.$NRUNS.err" >> "$TMP/runs"
}
# expect_stale <name> <dir> [stdin] — the run stops with the stale-read report
expect_stale() {
    local name="$1" d="$2" in="${3:-}" rc=0
    printf '%s' "$in" | (cd "$d" && ./prog > out 2> err) || rc=$?
    ran "$name" "$rc" "$d/err"
    if [ "$rc" -eq 0 ] || ! grep -q "$STALE_RE" "$d/err"; then
        fail "$name: did not stop with the stale-read report (exit $rc)" "$(cat "$d/out" "$d/err")"
    fi
}
row() {   # row <test/-relative fixture> <label> <ablate> [cflags...]
    local f="$1" label="$2" abl="$3"; shift 3
    local d="$TMP/$label"; mkdir -p "$d"; cp "$REPO/test/$f" "$d/main.blz"
    build "$label" "$d" "$abl" "$@"
}

# ── The rows ──
row "stale_read/a_wrap.blz" a_wrap 1 && for n in $(seq 1 40); do
    rc=0; (cd "$TMP/a_wrap" && N=$n ./prog > out 2> err) || rc=$?
    { [ "$rc" -ne 0 ] && grep -q '^stale: ' "$TMP/a_wrap/err"; } || fail "a_wrap: N=$n did not stop (exit $rc)" "$(cat "$TMP/a_wrap/err")"
done
row "stale_read/a_wrap.blz" a_wrap_gen4 1 -DBLITZ_G_GENBITS=4 && for n in $(seq 1 40); do
    rc=0; (cd "$TMP/a_wrap_gen4" && N=$n ./prog > out 2> err) || rc=$?
    { [ "$rc" -ne 0 ] && grep -q '^stale: ' "$TMP/a_wrap_gen4/err"; } || fail "a_wrap with 4-bit generations: N=$n did not stop (exit $rc)" "$(cat "$TMP/a_wrap_gen4/err")"
done
row "stale_read/a_every.blz" a_every 1 && expect_stale a_every "$TMP/a_every"
row "stale_read/b_pool.blz" b_pool 1 && expect_stale b_pool "$TMP/b_pool"
row "stale_read/b_pool_grown.blz" b_pool_grown 1 && expect_stale b_pool_grown "$TMP/b_pool_grown"
row "stale_read/c_trim.blz" c_trim 1 && expect_stale c_trim "$TMP/c_trim"
row "stale_read/d_retire.blz" d_retire 1 -DBLITZ_G_GENBITS=4 && {
    expect_stale d_retire "$TMP/d_retire"
    grep -q . "$TMP/d_retire/out" || fail "d_retire: the live string was not read before the stop" "$(cat "$TMP/d_retire/out")"
}
row "stale_read/e_readline.blz" e_readline 1 && expect_stale e_readline "$TMP/e_readline" $'hello\n'
row "stale_read/f_endslice.blz" f_endslice 1 && {
    rc=0; (cd "$TMP/f_endslice" && ./prog > out 2> err) || rc=$?
    [ "$rc" -eq 0 ] && [ "$(tr '\n' '|' < "$TMP/f_endslice/out")" = "2|0||true|" ] \
        || fail "f_endslice (SAFE) did not run to the end with its output (exit $rc)" "$(cat "$TMP/f_endslice/out" "$TMP/f_endslice/err")"
}
row "stale_read/thread_after_reset.blz" thread 1 && expect_stale thread_after_reset "$TMP/thread"
row "stale_read/g_for_start.blz" g_for_start 1 && expect_stale g_for_start "$TMP/g_for_start"
row "stale_read/g_for_end.blz" g_for_end 1 && expect_stale g_for_end "$TMP/g_for_end"
row "stale_read/h_call_frees.blz" h_call_frees 1 && expect_stale h_call_frees "$TMP/h_call_frees"
row "stale_read/h_call_frees_deep.blz" h_call_frees_deep 1 && expect_stale h_call_frees_deep "$TMP/h_call_frees_deep"
row "stale_read/i_shadow.blz" i_shadow 1 && expect_stale i_shadow "$TMP/i_shadow"
# Which free the stop names, by the line of its `unkept(…)`; a run that ends says "true".
d="$TMP/k_eq_side"; mkdir -p "$d"; cp "$REPO/test/stale_read/k_eq_side.blz" "$d/main.blz"
if (cd "$d" && BLITZ_HOME="$REPO" BLITZ_ABLATE="$ABLATE,E_UNKEPT" "$BLITZC" --checked run main.blz main.c > fe.log 2>&1) \
        && gcc $BLZ_CSEM -w -O0 $BLZ_CRETIRE -I "$REPO/lib" "$d/main.c" -o "$d/prog" -lm -lpthread 2>> "$d/fe.log"; then
    frees="$(grep -n 'defer unkept' "$d/main.blz" | cut -d: -f1 | tr '\n' ' ')"
    read -r left right <<< "$frees"
    for want in "-:true" "l:$left" "r:$right" "lr:$left"; do
        said="$(SIDE="${want%%:*}" "$d/prog" 2>&1 | sed -E 's/^stale: memory freed by .* at main\.blz:([0-9]+) was used after it, by a string read at .*/\1/')"
        [ "$said" = "${want#*:}" ] || fail "k_eq_side: with \`${want%%:*}\` stale the stop is \"$said\", not the free of line ${want#*:}"
    done
else
    fail "k_eq_side did not build" "$(cat "$d/fe.log")"
fi
# #733: a call written by name to a function that frees nothing does not
# take the loop's string check back into every pass.
cat > "$TMP/hoist_call.blz" <<'B'
fn half(x: i64) -> i64
    return x / 2
end

fn count(s: string) -> i64
    mut n: i64 = 0
    for i in 0 .. s.length
        if s[i] == 97 n = n + half(2) end
    end
    return n
end

fn main()
    println(count("banana"))
end
B
if (cd "$TMP" && BLITZ_HOME="$REPO" "$BLITZC" hoist_call.blz "$TMP/hoist_call.c") > "$TMP/hoist_call.log" 2>&1; then
    grep -q '__blitz_gen_ok_pre((s), "hoist_call.blz:8")' "$TMP/hoist_call.c" && grep -q '__blitz_live_index_if(' "$TMP/hoist_call.c" \
        || fail "a loop that calls a function freeing nothing re-checks its string on every pass (#733)" "$(grep -n 'live_index' "$TMP/hoist_call.c")"
else
    fail "hoist_call.blz did not compile" "$(cat "$TMP/hoist_call.log")"
fi
if row "stale_read/b_pool.blz" b_pool_limit 1; then
    rc=0; (cd "$TMP/b_pool_limit" && ulimit -v 6291456 && ./prog > out 2> err) || rc=$?
    { [ "$rc" -ne 0 ] && grep -q '^stale: ' "$TMP/b_pool_limit/err"; } || fail "b_pool under ulimit -v 6291456 did not stop (exit $rc)" "$(cat "$TMP/b_pool_limit/out")"
fi

# ── One grid cell per string value kind and per runtime path of the read ──
CELLS="reset.read.string.straight.none reset.store-map.pipeline.straight.none reset.error-ret.result.straight.none
reset.store-field.union.straight.none reset-local.compare.string.straight.none destroy.channel.string.straight.none
reset-local.error-ret.string.straight.none loop-this.fstring.string.import.none destroy.index.string.straight.none
loop-next.match.string.import.none"
python3 - "$REPO/tools" "$TMP/cells" $CELLS <<'EOF' || fail "the grid cells could not be rendered"
import os, sys
sys.path.insert(0, sys.argv[1])
import l015_grid as g
grid, ok, _bad, _u = g.cells(g.FUZZ_SEED, g.FUZZ_COUNT)
by = {g.cell_id(c): c for c in list(ok.values()) + grid}
for cid in sys.argv[3:]:
    c = by.get(cid)
    if c is None or g.derive(c)[0] != "UNSAFE":
        print(f"no UNSAFE cell {cid}"); sys.exit(1)
    d = os.path.join(sys.argv[2], cid); os.makedirs(d)
    for name, src in g.render(c).items():
        open(os.path.join(d, name), "w").write(src)
EOF
for c in $CELLS; do
    [ -d "$TMP/cells/$c" ] || continue
    build "cell $c" "$TMP/cells/$c" 1 && expect_stale "cell $c" "$TMP/cells/$c"
done

# ── The runtime's C rows ──
crow() {   # crow <test/-relative .c> [cflags...]: built to $TMP/c/<its name>
    local n; n=$(basename "$1" .c); mkdir -p "$TMP/c"
    gcc $BLZ_CSEM -w -O0 "${@:2}" -I "$REPO/lib" "$REPO/test/$1" -o "$TMP/c/$n" -lm -lpthread 2> "$TMP/c/$n.cc" \
        || { fail "$1 did not build" "$(tail -5 "$TMP/c/$n.cc")"; return 1; }
}
# run_c <label> <want-exit: 0|stop> <stdout ERE> <stderr ERE|-> <exe> [args...]
run_c() {
    local label="$1" want="$2" out_re="$3" err_re="$4"; shift 4
    local rc=0 o e
    o=$("$@" 2> "$TMP/c/err") || rc=$?
    e=$(cat "$TMP/c/err")
    ran "$label" "$rc" "$TMP/c/err"
    if [ "$want" = 0 ]; then [ "$rc" -eq 0 ] || { fail "$label: exit $rc, want 0" "$o$e"; return; }
    else [ "$rc" -ne 0 ] || { fail "$label: ran to the end, want a stop" "$o"; return; }; fi
    grep -qE "$out_re" <<< "$o" || fail "$label: stdout does not match /$out_re/" "$o"
    [ "$err_re" = - ] || grep -qE "$err_re" <<< "$e" || fail "$label: stderr does not match /$err_re/" "$e"
}
if crow "stale_read/gb_straddle.c"; then
    run_c gb_straddle stop 'after claim: leaf below=1 above=1' '^stale: a string read at gb_straddle.c:high' "$TMP/c/gb_straddle"
    o=$("$TMP/c/gb_straddle" 2>/dev/null)
    grep -q 'straddles=1' <<< "$o" || fail "gb_straddle: the buffer does not straddle the boundary" "$o"
    grep -q 'live: low ok=1 high ok=1 end view ok=1' <<< "$o" || fail "gb_straddle: live strings do not check OK on both sides" "$o"
    grep -q 'after bump: low ok=0 high ok=0 end view ok=0' <<< "$o" || fail "gb_straddle: a bump did not make both sides stale" "$o"
fi
if crow "stale_read/tag_noleaf.c"; then
    run_c "tag_at on a chunk's page" 0 'tag=1 \(nonzero=1\)' - "$TMP/c/tag_noleaf" chunk
    run_c "tag_at with no leaf" stop 'noleaf: tag_at' '^shadow: __blitz_tag_at asked for the generation of' "$TMP/c/tag_noleaf" noleaf
    run_c "tag_at at 2^48" stop 'beyond: tag_at' '^shadow: __blitz_tag_at asked for the generation of 0x1000000000000' "$TMP/c/tag_noleaf" beyond
fi
if crow "stale_read/leaf_oom.c"; then
    # As many leaves as the GBs the buffer's pages span: one, or two when its
    # mmap lands across a GB boundary (ASLR places it; ~0.2% of runs).
    run_c "a take with a leaf (control)" 0 'take=chunk gen=1 tag_at\(buffer\)=1 leaves=([0-9]+) spans=\1$' - "$TMP/c/leaf_oom" none
    run_c "a take with no room for its leaf" 0 'take=NULL \(out of memory\), leaves=0' - "$TMP/c/leaf_oom" take
    run_c "Arena_new with no room for its leaf" stop 'RLIMIT_AS' '^Arena OOM: malloc\(4194304\) failed' "$TMP/c/leaf_oom" arena
fi
if crow "stale_read/len_stop.c"; then
    run_c "a length of 2^40 - 1" 0 'count=1099511627775 \(equal=1\) tag kept=1' - "$TMP/c/len_stop" max-1
    run_c "a length of 2^40" stop 'limit=' '^string: a length of 1099511627776 bytes, built in main' "$TMP/c/len_stop" max
    run_c "a length of -1" stop 'limit=' '^string: a length of -1 bytes, built in main' "$TMP/c/len_stop" neg
    run_c "an allocation of 2^40" stop 'limit=' '^Arena: an allocation of 1099511627776 bytes is past' "$TMP/c/len_stop" alloc
    run_c "a fallible allocation of 2^40" stop 'limit=' '^Arena: an allocation of 1099511627776 bytes is past' "$TMP/c/len_stop" try-alloc
    run_c "an allocation of -1" stop 'limit=' '^Arena: rejected invalid allocation size -1' "$TMP/c/len_stop" alloc-neg
    run_c "a chunk of 2^40" stop 'limit=' '^Arena: a chunk of 1099511627776 bytes is past' "$TMP/c/len_stop" arena-limit
fi
if crow "stale_read/high_claim.c"; then
    run_c "a claim whose last page is the last covered" 0 'edge: claim=1 gen=1 tag_at\(last page\)=1' - "$TMP/c/high_claim" edge
    run_c "a claim reaching 2^48" stop 'beyond: claim_at' '^shadow: a chunk buffer at 0xffffffffe000\.\.0x1000000000000 reaches past' "$TMP/c/high_claim" beyond
fi
if crow "stale_read/retire.c" -DBLITZ_G_GENBITS=4; then
    run_c "a retired chunk, the fresh string" 0 'retired=1 first chunk replaced=1' - "$TMP/c/retire" live
    run_c "a retired chunk, the stale string" stop 'live: fresh' '^stale: a string read at retire.c:stale' "$TMP/c/retire" stale
    run_c "a retired chunk, its last generation's string" stop 'live: fresh' '^stale: a string read at retire.c:last' "$TMP/c/retire" last
    run_c "a string placed into a retired chunk" stop 'live: fresh' '^shadow: a string placed in memory no live arena chunk holds' "$TMP/c/retire" raw
fi
if crow "stale_read/retire_cost.c" -DBLITZ_G_GENBITS=4; then
    run_c "2,000 retirements of 64 KB, each within its bound" 0 'bounded=1' - "$TMP/c/retire_cost" live 64 2000 60000
    run_c "2,000 retirements of 64 KB, the first chunk's string" stop 'bounded=1' '^stale: a string read at retire_cost.c:stale' "$TMP/c/retire_cost" stale 64 2000 60000
    run_c "200 retirements of 64 MB, each within its bound" 0 'bounded=1' - "$TMP/c/retire_cost" live 65536 200 60000
    run_c "20 retirements of 1 GB, the first chunk's string" stop 'bounded=1' '^stale: a string read at retire_cost.c:stale' "$TMP/c/retire_cost" stale 1048576 20 60000
fi
if crow "stale_read/retire_cost.c" -DBLITZ_G_GENBITS=4 -DBLITZ_UNKEPT_RETIRE=1; then
    # The build that retires: every chunk is a mapping, a 64 KB one too.
    run_c "2,000 retirements of a 64 KB mapping, each within its bound" 0 'bounded=1' - "$TMP/c/retire_cost" live 64 2000 60000
    run_c "200 retirements of a 64 MB mapping, the first chunk's string" stop 'slid=200 .*bounded=1' '^stale: a string read at retire_cost.c:stale' "$TMP/c/retire_cost" stale 65536 200 60000
fi
for tags in "" -DBLITZ_PTR_TAGS=1; do
    # shellcheck disable=SC2086  # an empty flag is no argument
    crow "stale_read/unkept_slide.c" -DBLITZ_UNKEPT_RETIRE=1 $tags || continue
    run_c "20,000 unkept frees ${tags:+(tag runtime) }slide, each within its bound" 0 'bounded=1' - "$TMP/c/unkept_slide" live 20000 3000
    run_c "a node kept from the first unkept free ${tags:+(tag runtime) }stops" stop 'bounded=1' '^stale: memory freed by unkept\(sc.reset\(\)\) at unkept_slide.c:free was used after it' "$TMP/c/unkept_slide" stale_first 20000 3000
    run_c "a node kept from the last unkept free ${tags:+(tag runtime) }stops" stop 'bounded=1' '^stale: memory freed by unkept\(sc.reset\(\)\) at unkept_slide.c:free was used after it' "$TMP/c/unkept_slide" stale_last 20000 3000
    run_c "a write through the last ${tags:+(tag runtime) }stops" stop 'bounded=1' '^stale: memory freed by unkept\(sc.reset\(\)\) at unkept_slide.c:free was used after it' "$TMP/c/unkept_slide" write_last 20000 3000
done
if crow "stale_read/spent_page.c" -DBLITZ_G_GENBITS=4; then
    run_c "a retirement keeps the spent pages alone and serves on past them" 0 'kept=1 served=1 untouched=1 fresh=fresh pointer=1' - "$TMP/c/spent_page" live
    run_c "a string on a spent page, arenas made around it" stop 'kept=1 served=1 untouched=1' '^stale: a string read at spent_page.c:stale' "$TMP/c/spent_page" stale
    run_c "a string of a spent page's last generation" stop 'kept=1 served=1 untouched=1' '^stale: a string read at spent_page.c:last' "$TMP/c/spent_page" last
fi
if crow "stale_read/spent_page.c" -DBLITZ_UNKEPT_RETIRE=1 -DBLITZ_PTR_TAGS=1; then
    run_c "16-bit generations: the spent pages alone, served on past them" 0 'kept=1 served=1 untouched=1 fresh=fresh pointer=1' - "$TMP/c/spent_page" live
    # EVIDENCE(memory-retired): two retirements in 131,068 resets, and the old address is never served again
    run_c "16-bit generations: a string on a spent page" stop '^resets=131068 ' '^stale: a string read at spent_page.c:stale' "$TMP/c/spent_page" stale
    run_c "16-bit generations: a pointer into a spent page" stop 'kept=1 served=1 untouched=1' '^stale: a pointer used at spent_page.c:ptr points into arena memory' "$TMP/c/spent_page" ptr
fi
if crow "stale_read/ready.c"; then
    run_c "ready bytes grown by allocations, then a reset" stop 'live=3072 stale=3072 again=3072' '^stale: a string read at ready.c:grow' "$TMP/c/ready" grow
    run_c "ready bytes grown by an in-place extension, then a reset" stop 'extended to 2097152, moved=0, live=1' '^stale: a string read at ready.c:extend' "$TMP/c/ready" extend
    run_c "a string placed past every allocation" stop 'placing past the ready bytes' '^shadow: a string placed in arena memory past every allocation of its chunk' "$TMP/c/ready" unready
fi
if crow "stale_read/ready_life.c" -DBLITZ_G_GENBITS=4; then
    run_c "a grown chunk retired, its last cycle's deep string" stop 'ready before the retirement: 2097152 of 4194304' '^stale: a string read at ready_life.c:deep' "$TMP/c/ready_life" deep
    run_c "a grown chunk pooled to the next arena, 130 times" stop 'live=1 stale=1 .* within=1' '^stale: a string read at ready_life.c:pool' "$TMP/c/ready_life" pool
    run_c "a grown chunk freed to malloc and taken again" stop 'live=1; the first one.s: live=0' '^stale: a string read at ready_life.c:free' "$TMP/c/ready_life" free
fi
if [ "$(uname -s)" = Linux ]; then
    for build in "" "-DBLITZ_G_GENBITS=4" "-DBLITZ_UNKEPT_RETIRE=1 -DBLITZ_PTR_TAGS=1"; do
        # shellcheck disable=SC2086  # the build's flags, one or more words
        crow "stale_read/warm_move.c" $build || continue
        on='second chunk=1 trimmed=1 moved=1 live=1 stale=1'
        run_c "a chunk an arena goes on in${build:+ ($build)}, its own strings" 0 "$on" - "$TMP/c/warm_move" live
        run_c "an arena in its first chunk${build:+ ($build)} stays there" 0 '^kept warm=1 stayed=1$' - "$TMP/c/warm_move" first
        run_c "a chunk a trim cut down${build:+ ($build)}, taken back within the peak" 0 '^halved=1 trimmed=1 retaken=1 within=1$' - "$TMP/c/warm_move" retaken
        case "$build" in
        *GENBITS=4*) run_c "a block retired by its give, the pool held to what is left (4-bit generations)" 0 '^over=1 retired=1 within=1$' - "$TMP/c/warm_move" retired ;;
        *UNKEPT_RETIRE*) run_c "an unkept free's retirements, the pool held to what is left ($build)" 0 '^over=1 slid=1 within=1$' - "$TMP/c/warm_move" unkept ;;
        esac
        run_c "a chunk an arena goes on in${build:+ ($build)}, a string it wrote over" stop "$on" '^stale: a string read at warm_move.c:bytes' "$TMP/c/warm_move" bytes
        run_c "a chunk an arena goes on in${build:+ ($build)}, a string it never reached" stop "$on" '^stale: a string read at warm_move.c:far' "$TMP/c/warm_move" far
        run_c "a chunk an arena goes on in${build:+ ($build)}, a string a trim gave back" stop "$on" '^stale: a string read at warm_move.c:trimmed' "$TMP/c/warm_move" trimmed
    done
fi
if crow "stale_read/fuzz_life.c" -DBLITZ_G_GENBITS=4; then
    run_c "a randomized lifecycle, 4-bit generations, seed 1" 0 'false_stale=0 unsound=0' - "$TMP/c/fuzz_life" 400000 1
    run_c "a randomized lifecycle, 4-bit generations, seed 2" 0 'false_stale=0 unsound=0' - "$TMP/c/fuzz_life" 400000 2
fi
if crow "stale_read/fuzz_life.c" -DBLITZ_G_GENBITS=4 -DBLITZ_UNKEPT_RETIRE=1; then
    # The build that retires: every chunk a mapping, so the retirements slide,
    # move to a runway or give pages back mid-chunk.
    run_c "a randomized lifecycle, 4-bit generations, every chunk a mapping" 0 'false_stale=0 unsound=0' - "$TMP/c/fuzz_life" 400000 4
fi
if crow "stale_read/fuzz_life.c"; then
    run_c "a randomized lifecycle, 24-bit generations" 0 'false_stale=0 unsound=0' - "$TMP/c/fuzz_life" 400000 3
fi

# ── The grid reads the runs above as this test does ──
# No gate runs `tools/l015_grid.py --full`, so what it counts by is held here,
# to the runtime itself: of the runs kept (ran), each that stopped with the
# stale-read report is `stop:stale` to run_result, and no other is — the
# runtime's other stops and the runs to the end among them.
python3 - "$REPO/tools" "$TMP/runs" <<'EOF' || fail "tools/l015_grid.py does not read the runs above as this test does"
import sys
sys.path.insert(0, sys.argv[1])
import l015_grid as g
kinds, bad = set(), 0
for ln in open(sys.argv[2]):
    label, stale, rc, err = ln.rstrip("\n").split("\t")
    want = g.STOP_STALE if stale == "1" else "clean" if rc == "0" else f"exit:{rc}"
    got = g.run_result(int(rc), open(err, errors="replace").read())[0]
    kinds.add(want.split(":")[0])
    if got != want:
        print(f"{label}: run_result reads this run (exit {rc}) as {got}, not {want}"); bad = 1
if kinds != {"stop", "exit", "clean"}:
    print(f"the runs kept end only in {sorted(kinds)}: a stale-read stop, another stop and a run to the end are all needed"); bad = 1
sys.exit(bad)
EOF

[ "$FAILS" -eq 0 ] || { echo "FAIL: $FAILS case(s) above"; exit 1; }
echo "PASS: every stale string read stops, and the runtime's stops around it hold"
