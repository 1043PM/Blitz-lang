#!/usr/bin/env bash
# What an `unkept` free does to the memory it frees, by how the program was
# built (lib/preamble.h, "Pointer tags"). In a unit emitted `--checked` and
# linked with the tag runtime every dereference checks its pointer, so the
# free reuses its memory at once; anywhere else it retires the pages, as it
# did. Reuse and retirement are told apart by the minor page faults of a loop
# that frees one arena TURNS times: a retired page is a fresh one on the next
# turn, a fault each.
#   1. `--checked`, the tag runtime: the loop reuses (far fewer faults than turns);
#   2. the same C with the check in C, not assembly (-DBLITZ_PT_NO_ASM): the
#      same answer, reusing — the form every target but x86-64 ELF runs;
#   3. `--checked`, without the tag runtime: the same answer, retiring — the
#      forms are the pointer itself, the form a 32-bit target runs;
#   4. C emitted without `--checked`, linked with the tag runtime: the same
#      answer, retiring — nothing in that unit checks a pointer;
#   5. `--checked`, the tag runtime, a task alive through the loop: retiring —
#      a check followed by a load is one step against a free only on the
#      thread that frees;
#   6. the stopping tests of test_ptr_tags.blz pass with the check in C too;
#   7. a read after a PLAIN reset, compiled with the lifetime checks off (the
#      switch tools/l015_grid.py uses), so that nothing but the run stands
#      between the program and the freed memory: it stops in the checked
#      build, with the assembly check and with the C one, and runs on the
#      freed memory without the tag runtime — the tags are what sees it.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/cflags.sh"
# The compiler `blz run` and `blz test` build with (blitz.sh exports it).
CC_EDIT="${BLZ_EDIT_CC:-gcc}"
. "$REPO/tools/unchecked.sh"
case "$(uname -s)/$(uname -m)" in
    Linux/x86_64|Linux/aarch64) ;;
    *) blz_not_here "api_test_ptr_tags_builds.sh" "Linux on x86-64 or AArch64, and this is $(uname -s)/$(uname -m)" ;;
esac
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_ptr_tags_builds.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
# (A program can't write `unkept`, E_UNKEPT. The compiler's own source still does, so what the runtime does for it is asked.)
export BLITZ_ABLATE=quiet,E_UNKEPT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -12 <<< "$2"; FAILS=$((FAILS + 1)); }
TURNS=20000

# One 64 KB arena, freed TURNS times. On each turn a callee keeps a string of
# it in the caller's sink — the keep the word answers for — and the sink is
# cleared before the free.
cat > "$TMP/loop.blz" <<B
struct Sink
    last: string
end

fn put(s: *Sink, v: string)
    s.last = v
end

fn note(s: *Sink, a: *Arena) -> i64
    put(s, "abc".concat(a, "def"))
    return s.last.length
end

fn work(s: *Sink, n: i64) -> i64
    mut sc = Arena.new(65536)
    defer unkept(sc.destroy())
    mut total: i64 = 0
    for i in 0 .. n
        total = total + note(s, &sc)
        s.last = ""
        unkept(sc.reset())
    end
    return total
end

fn main()
    mut s: Sink = Sink { last: "" }
    println(work(&s, $TURNS))
end
B

# The same loop while a task waits on a channel.
cat > "$TMP/loop_task.blz" <<B
import "std/concurrency.blz"

struct Sink
    last: string
end

fn put(s: *Sink, v: string)
    s.last = v
end

fn note(s: *Sink, a: *Arena) -> i64
    put(s, "abc".concat(a, "def"))
    return s.last.length
end

fn work(s: *Sink, n: i64) -> i64
    mut sc = Arena.new(65536)
    defer unkept(sc.destroy())
    mut total: i64 = 0
    for i in 0 .. n
        total = total + note(s, &sc)
        s.last = ""
        unkept(sc.reset())
    end
    return total
end

fn waiter(go: Channel<i64>, out: Channel<i64>) -> Result<void> performs sync
    mut own = Arena.new(4096)
    defer own.destroy()
    out.send(go.recv(&own)?)?
    return Ok()
end

fn main() performs sync
    mut tasks = Arena.new(65536)
    defer tasks.destroy()
    mut go: Channel<i64> = Channel.new(&tasks, 1)
    mut done: Channel<i64> = Channel.new(&tasks, 1)
    spawn(&tasks) waiter(go, done)
    mut s: Sink = Sink { last: "" }
    println(work(&s, $TURNS))
    go.send(1)?
    println(done.recv(&tasks)?)
end
B

cd "$TMP"
# emit <program> <out.c> [--checked]
emit() {
    (BLITZ_HOME="$REPO" "$BLITZC" "$1" "$TMP/$2" ${3:-}) > "$TMP/$2.emit" 2>&1 || { fail "$1 did not compile" "$(cat "$TMP/$2.emit")"; return 1; }
}
# link <c> <exe> <flags...>
link() {
    local c="$1" exe="$2"; shift 2
    "$CC_EDIT" $BLZ_CSEM -w -O0 -I "$REPO/lib" "$TMP/$c" -o "$TMP/$exe" "$@" -lm -lpthread 2> "$TMP/$exe.cc" \
        || { fail "$CC_EDIT rejected $exe" "$(tail -5 "$TMP/$exe.cc")"; return 1; }
}
# faults <exe>: prints "<minor faults> <first line of stdout>".
faults() {
    python3 - "$TMP/$1" <<'PY'
import resource, subprocess, sys
r = subprocess.run([sys.argv[1]], capture_output=True, text=True, timeout=300)
print(resource.getrusage(resource.RUSAGE_CHILDREN).ru_minflt, r.stdout.splitlines()[0] if r.returncode == 0 and r.stdout else "exit %d %s" % (r.returncode, r.stderr[:200].replace("\n", " ")))
PY
}
# row <name> <exe> <reuses|retires> <expected stdout line>
row() {
    local got n line
    got=$(faults "$2") || { fail "$1: could not run"; return; }
    n=${got%% *}; line=${got#* }
    [ "$line" = "$4" ] || fail "$1: printed '$line', not '$4'"
    if [ "$3" = reuses ]; then
        [ "$n" -lt $((TURNS / 4)) ] || fail "$1: $n minor faults over $TURNS frees — the free did not reuse its memory"
    else
        [ "$n" -ge "$TURNS" ] || fail "$1: $n minor faults over $TURNS frees — the free did not retire its pages"
    fi
}
WANT=$((TURNS * 6))
TAGS="-DBLITZ_UNKEPT_RETIRE=1 -DBLITZ_PTR_TAGS=1"

emit loop.blz loop.ck.c --checked && emit loop.blz loop.c && emit loop_task.blz task.ck.c --checked || exit 1
link loop.ck.c l1 $TAGS && row "1. checked, tag runtime" l1 reuses "$WANT"
link loop.ck.c l2 $TAGS -DBLITZ_PT_NO_ASM=1 && row "2. checked, the check in C" l2 reuses "$WANT"
link loop.ck.c l3 -DBLITZ_UNKEPT_RETIRE=1 && row "3. checked, no tag runtime" l3 retires "$WANT"
link loop.c l4 $TAGS && row "4. not checked, tag runtime" l4 retires "$WANT"
link task.ck.c l5 $TAGS && row "5. checked, a task alive" l5 retires "$WANT"

# 6. The stopping tests, with the check in C.
if (cd "$REPO" && BLITZ_HOME="$REPO" "$BLITZC" run test/test_ptr_tags.blz "$TMP/t.c" --checked) > "$TMP/t.emit" 2>&1; then
    if link t.c t6 $TAGS -DBLITZ_PT_NO_ASM=1; then
        N=$(grep -c '^test "' "$REPO/test/test_ptr_tags.blz")
        "$TMP/t6" > "$TMP/t6.out" 2>&1
        grep -q "^test result: ok. $N passed; 0 failed" "$TMP/t6.out" || fail "6. test_ptr_tags.blz does not pass with the check in C" "$(tail -8 "$TMP/t6.out")"
    fi
else
    fail "test_ptr_tags.blz did not compile" "$(cat "$TMP/t.emit")"
fi

# 7. A read after a plain reset, with the lifetime checks off.
cat > "$TMP/plain.blz" <<'B'
struct N
    v: i64
end

fn main()
    mut sc = Arena.new(4096)
    defer sc.destroy()
    mut n: *N = N.alloc(&sc)
    n.v = 7
    sc.reset()
    println(n.v)
end
B
STALE="stale: a pointer used at plain.blz:11 points into arena memory that was reset or destroyed after it was made"
LIFETIME=$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import l015_grid as g; print(",".join(g.FAMILY))' "$REPO/tools")
if (BLITZ_HOME="$REPO" BLITZ_ABLATE="quiet,$LIFETIME" "$BLITZC" plain.blz "$TMP/plain.ck.c" --checked) > "$TMP/plain.emit" 2>&1 \
        || { fail "plain.blz did not compile with the lifetime checks off" "$(cat "$TMP/plain.emit")"; false; }; then
    for v in "p1:" "p2:-DBLITZ_PT_NO_ASM=1"; do
        exe=${v%%:*}; extra=${v#*:}
        if link plain.ck.c "$exe" $TAGS $extra; then
            "$TMP/$exe" > "$TMP/$exe.out" 2> "$TMP/$exe.err"; rc=$?
            { [ "$rc" -ne 0 ] && grep -qF "$STALE" "$TMP/$exe.err"; } \
                || fail "7. the read after a plain reset did not stop in the checked build (${extra:-the assembly check}, exit $rc)" "$(cat "$TMP/$exe.out" "$TMP/$exe.err")"
        fi
    done
    if link plain.ck.c p3 -DBLITZ_UNKEPT_RETIRE=1; then
        "$TMP/p3" > "$TMP/p3.out" 2> "$TMP/p3.err"; rc=$?
        [ "$rc" -eq 0 ] || fail "7. without the tag runtime the same program does not run to its end (exit $rc): something else sees the read, and the row above proves less than it says" "$(cat "$TMP/p3.err")"
    fi
fi

if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed"; exit 1; fi
echo "OK: an unkept free reuses its memory only in a unit emitted --checked, linked with the tag runtime, with no task running"
