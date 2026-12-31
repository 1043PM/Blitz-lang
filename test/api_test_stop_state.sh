#!/usr/bin/env bash
# Every stop leaves the program in ONE state, wherever it was found (#734), and
# a stale-string stop names the author's read, whichever function made it
# (#726). The grid: each stop kind — an overflow, an index out of range, a
# false `require` and `ensure`, a stale string read, a use of memory an
# `unkept` free retired (a fault) — raised where it can be: by an inline check
# in the program's own code, inside a function of the runtime or std/, and from
# a fault handler (on the main thread, on a task's, and on a thread no stop
# point covers); and each with stdout a FILE, a PIPE and, where `script` is
# installed, a TERMINAL. In every cell:
#   - what the program printed before the stop is in its stdout;
#   - the exit status is the stop's, 1;
#   - stderr names the stop and the author's line it was met at.
# Control rows: a program that ends normally prints all it wrote and exits 0;
# a fault the runtime does not recognize as a stop (a null dereference) still
# ends the program by its signal (CLI.md, "A stop is reported in Blitz terms").
# And a `test` block whose body meets the fault stops with the report its
# `stops "<text>"` asks for.
#
# The pre-fix runtime fails the fault cells (stdout lost under a file or pipe,
# status 139) and the stale-read-in-the-runtime cells (`read at
# __blitz_write_str`).
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/unchecked.sh"
case "$(uname -s)/$(uname -m)" in
    Linux/x86_64|Linux/aarch64) ;;
    *) blz_not_here "api_test_stop_state.sh" "Linux on x86-64 or AArch64, and this is $(uname -s)/$(uname -m)" ;;
esac
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_stop_state.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0
CELLS=0
# The lifetime model refuses the programs that read what an `unkept` free retired. What the stop does is asked here.
export BLITZ_ABLATE=quiet,L015,L018,L021,E_UNKEPT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -12 <<< "$2"; FAILS=$((FAILS + 1)); }

# ── The programs ──────────────────────────────────────────────────────────
# Each prints `before the stop` and then stops; OS.argCount() keeps every
# operand out of the compiler's reach, so the check runs at run time.
cat > "$TMP/ovf.blz" <<'B'
import "std/os.blz"

fn add(a: i64, b: i64) -> i64
    return a + b
end

fn main()
    println("before the stop")
    println(add(9223372036854775807, OS.argCount()))
end
B
cat > "$TMP/idx.blz" <<'B'
import "std/os.blz"

fn main()
    println("before the stop")
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    println(v[OS.argCount() + 2])
end
B
cat > "$TMP/req.blz" <<'B'
import "std/os.blz"

fn half(n: i64) -> i64
    require n % 2 == 0
    return n / 2
end

fn main()
    println("before the stop")
    println(half(OS.argCount() + 2))
end
B
cat > "$TMP/req_std.blz" <<'B'
import "std/os.blz"

fn main()
    println("before the stop")
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    v.truncate(OS.argCount() + 4)
    println(v.length)
end
B
cat > "$TMP/ens.blz" <<'B'
import "std/os.blz"

fn grow(n: i64) -> i64
    ensure result > n
    return n
end

fn main()
    println("before the stop")
    println(grow(OS.argCount()))
end
B
# A string a callee made in the caller's scratch arena, kept past the scratch's
# `unkept` destroy, then read — by the program's own code (`h.s[0]`), by a
# runtime C function (`println`, `indexOf`), and by a std/ Blitz body (`concat`).
stale_prog() {   # <file> <the read>
    cat > "$TMP/$1" <<B
struct SHold
    s: string
end

fn sets(h: *SHold, s: string)
    h.s = s
end

fn keep(h: *SHold, a: *Arena)
    const s = String.fromInt(a, 12345)
    sets(h, s)
end

fn fill(h: *SHold)
    mut sc = Arena.new(4096)
    defer unkept(sc.destroy())
    keep(h, &sc)
end

fn main()
    mut h = SHold { s: "" }
    println("before the stop")
    fill(&h)
    $2
end
B
}
stale_prog stale_inline.blz 'println(h.s[0])'
stale_prog stale_print.blz 'println(h.s)'
stale_prog stale_index.blz 'println(h.s.indexOf("3"))'
stale_prog stale_std.blz 'println(h.s.concat(ambient, "!"))'
stale_prog stale_match.blz 'match h.s
        case "12345" => println("same")
        case _ => println("other")
    end'
stale_prog stale_path.blz 'println(File.read(ambient, h.s) ?? "unread")'
# A read inside a helper the compiler generates: a Channel send deep-clones the
# union it carries. The helper is no author's code: it takes its caller's site,
# as a std/ body does, and its read names the author's send — never
# `<generated>`, never the emitted C file's path.
cat > "$TMP/stale_generated.blz" <<'B'
import "std/concurrency.blz"

union U
    S(string)
    N(i64)
end

struct SHold
    s: string
end

fn sets(h: *SHold, s: string)
    h.s = s
end

fn keep(h: *SHold, a: *Arena)
    const s = String.fromInt(a, 12345)
    sets(h, s)
end

fn fill(h: *SHold)
    mut sc = Arena.new(4096)
    defer unkept(sc.destroy())
    keep(h, &sc)
end

fn main() performs sync
    mut h = SHold { s: "" }
    println("before the stop")
    fill(&h)
    mut o = Arena.new(4096)
    defer o.destroy()
    mut ch: Channel<U> = Channel.new(&o, 4)
    ch.send(U.S(h.s))?
end
B

# C that kept an address the program handed it reads it after an `unkept`
# free of its arena: the page was retired, and the read faults. On the main
# thread, on a task's, and on a thread the C itself started.
cat > "$TMP/kept.h" <<'C'
static int64_t* kept_ptr = NULL;
static inline void keeper_keep(int64_t* p) { kept_ptr = p; }
static inline int64_t keeper_read(void) { return *kept_ptr; }
static volatile int64_t keeper_sink = 0;
static void keeper_read_now(void) { keeper_sink = *kept_ptr; }
static inline void keeper_read_at_exit(void) { atexit(keeper_read_now); }
C
fault_prog() {   # <file> <effects> <the use> [extra declarations]
    cat > "$TMP/$1" <<B
@extern(header: "kept.h")
@writes(none) @keeps(p)
fn keeper_keep(p: *i64) performs unsafe
end

@extern(header: "kept.h")
fn keeper_read() -> i64 performs unsafe
end

@extern(header: "kept.h")
fn keeper_read_at_exit() performs unsafe
end

struct Hold
    p: *i64
end

fn set_p(h: *Hold, n: *i64)
    h.p = n
end

fn keep(h: *Hold, a: *Arena) performs unsafe
    mut n: *i64 = arenaAllocTyped(a, 1, i64)
    raw(n[0]) = 41
    set_p(h, n)
    keeper_keep(n)
end

fn fill(h: *Hold) performs unsafe
    mut sc = Arena.new(4096)
    defer unkept(sc.destroy())
    keep(h, &sc)
end

fn reader(x: i64) -> Result<void> performs sync, unsafe
    println(keeper_read() + x)
    return Ok()
end
${4:-}
fn main() performs $2
    mut h = Hold { p: null }
    println("before the stop")
    fill(&h)
    $3
end
B
}
fault_prog fault_main.blz unsafe 'println(keeper_read())'
fault_prog fault_task.blz 'sync, unsafe' 'mut tasks = Arena.new(16 * 1024)
    defer tasks.destroy()
    spawn(&tasks) reader(1)'
fault_prog fault_exit.blz unsafe 'keeper_read_at_exit()'

cat > "$TMP/clean.blz" <<'B'
fn main()
    println("before the end")
    println("the end")
end
B
cat > "$TMP/null.blz" <<'B'
import "std/os.blz"

struct N
    v: i64
end

struct Hold
    node: *N
end

fn main()
    mut h = Hold { node: null }
    println("before the signal")
    if OS.argCount() > 0
        println(h.node.v)
    end
end
B
cat > "$TMP/fault_test.blz" <<'B'
@extern(header: "kept.h")
@writes(none) @keeps(p)
fn keeper_keep(p: *i64) performs unsafe
end

@extern(header: "kept.h")
fn keeper_read() -> i64 performs unsafe
end

struct Hold
    p: *i64
end

fn set_p(h: *Hold, n: *i64)
    h.p = n
end

fn keep(h: *Hold, a: *Arena) performs unsafe
    mut n: *i64 = arenaAllocTyped(a, 1, i64)
    raw(n[0]) = 41
    set_p(h, n)
    keeper_keep(n)
end

fn fill(h: *Hold) performs unsafe
    mut sc = Arena.new(4096)
    defer unkept(sc.destroy())
    keep(h, &sc)
end

test "C reads memory an unkept free retired" stops "stale: memory freed by unkept(sc.destroy()) at fault_test.blz:27 was used after it" performs unsafe
    mut h = Hold { p: null }
    fill(&h)
    println(keeper_read())
end
B

# A test's `assertEq` of a stale string: the comparison the harness makes is
# a runtime function's read, and the stop names the assertion's line.
cat > "$TMP/stale_test.blz" <<'B'
struct SHold
    s: string
end

fn sets(h: *SHold, s: string)
    h.s = s
end

fn keep(h: *SHold, a: *Arena)
    const s = String.fromInt(a, 12345)
    sets(h, s)
end

fn fill(h: *SHold)
    mut sc = Arena.new(4096)
    defer unkept(sc.destroy())
    keep(h, &sc)
end

test "assertEq reads a stale string" stops "by a string read at stale_test.blz:23"
    mut h = SHold { s: "" }
    fill(&h)
    assertEq(h.s, "12345")?
end
B

# ── The grid ──────────────────────────────────────────────────────────────
HAVE_TTY=0
command -v script >/dev/null 2>&1 && script -qec true /dev/null >/dev/null 2>&1 && HAVE_TTY=1

# cell <program> <kind> <raised> <mode> <status> <stdout line> <stderr text>
cell() {
    local prog="$1" kind="$2" raised="$3" mode="$4" want_rc="$5" want_out="$6" want_err="$7" rc
    local out="$TMP/$prog.$mode.out" err="$TMP/$prog.$mode.err"
    CELLS=$((CELLS + 1))
    case "$mode" in
        file) (cd "$TMP" && "$REPO/blitz.sh" run "$prog" > "$out" 2> "$err"); rc=$? ;;
        pipe) (cd "$TMP" && set -o pipefail && "$REPO/blitz.sh" run "$prog" 2> "$err" | cat > "$out"); rc=$? ;;
        tty)  (cd "$TMP" && script -qec "'$REPO/blitz.sh' run '$prog' 2> '$err'; echo \"rc=\$?\"" /dev/null | tr -d '\r' > "$out")
              rc=$(sed -n 's/^rc=//p' "$out" | tail -1); sed -i '/^rc=/d' "$out" ;;
    esac
    local verdict=ok why=""
    [ "$rc" = "$want_rc" ] || { verdict=FAIL; why="exit $rc, not $want_rc"; }
    [ -z "$want_out" ] || grep -qxF "$want_out" "$out" || { verdict=FAIL; why="${why:+$why; }stdout lost \"$want_out\""; }
    [ -z "$want_err" ] || grep -qF "$want_err" "$err" || { verdict=FAIL; why="${why:+$why; }stderr does not name \"$want_err\""; }
    printf '  %-6s %-22s %-34s %-5s %s\n' "$verdict" "$kind" "$raised" "$mode" "$why"
    [ "$verdict" = ok ] || { FAILS=$((FAILS + 1)); echo "    stderr: $(head -3 "$err" | tr '\n' '|')"; }
}
row() {   # <program> <kind> <raised> <status> <stdout line> <stderr text>
    cell "$1" "$2" "$3" file "$4" "$5" "$6"
    cell "$1" "$2" "$3" pipe "$4" "$5" "$6"
    [ "$HAVE_TTY" = 0 ] || cell "$1" "$2" "$3" tty "$4" "$5" "$6"
}
B4="before the stop"
echo "  result kind                   raised                             mode"
# EVIDENCE(errors-stop-point): the fault cells, with and without a stop point
# EVIDENCE(errors-one-stop): the grid: stdout kept, stderr report, status 1, stops "<text>"
row ovf.blz           overflow          "inline, program code"            1 "$B4" "overflow: a + b at ovf.blz:4"
row idx.blz           index             "inline, program code"            1 "$B4" "bounds: v[OS.argCount() + 2] (index 3, length 1) at idx.blz:7"
row req.blz           require           "inline, program code"            1 "$B4" "precondition: n % 2 == 0 (1 == 0) — half(OS.argCount() + 2) at req.blz:10"
# EVIDENCE(errors-std-line): a `require` of std/ names the call
row req_std.blz       require           "inside a std/ function"          1 "$B4" "precondition: n <= v.length (5 <= 1) — v.truncate(OS.argCount() + 4) at req_std.blz:7"
row ens.blz           ensure            "inline, program code"            1 "$B4" "postcondition: result > n (1 > 1) — grow at ens.blz:4"
row stale_inline.blz  "stale string read" "inline, program code"          1 "$B4" "by a string read at stale_inline.blz:24"
row stale_print.blz   "stale string read" "inside a runtime C function"   1 "$B4" "by a string read at stale_print.blz:24"
row stale_index.blz   "stale string read" "inside a runtime C function"   1 "$B4" "by a string read at stale_index.blz:24"
row stale_match.blz   "stale string read" "inside a runtime C function"   1 "$B4" "by a string read at stale_match.blz:24"
row stale_path.blz    "stale string read" "inside a runtime C function"   1 "$B4" "by a string read at stale_path.blz:24"
row stale_generated.blz "stale string read" "inside a generated helper"   1 "$B4" "by a string read at stale_generated.blz:34"
grep -qE 'string read at ([^ ]*\.c|<generated>):' "$TMP/stale_generated.blz.file.err" \
    && fail "a read inside a generated helper names the emitted C file or <generated>" "$(cat "$TMP/stale_generated.blz.file.err")"
# Inside a std/ Blitz body the read names the author's call: a std/ body takes
# its caller's site (test/api_test_std_site.sh).
row stale_std.blz     "stale string read" "inside a std/ Blitz body"      1 "$B4" "by a string read at stale_std.blz:24"
row fault_main.blz    "fault (retired page)" "handler, main thread"       1 "$B4" "stale: memory freed by unkept(sc.destroy()) at fault_main.blz:31 was used after it at fault_main.blz:44 in main"
row fault_task.blz    "fault (retired page)" "handler, a task's thread"   1 "$B4" "stale: memory freed by unkept(sc.destroy()) at fault_task.blz:31 was used after it at fault_task.blz:36 in reader"
# Where no stop point covers the fault — C's atexit handler, which exit() runs
# before it flushes stdio — the handler writes what stdout held itself, then
# the report, and ends with the stop's status: the same state as every stop.
row fault_exit.blz    "fault (retired page)" "handler, after main returned" 1 "$B4" "was used after it"
echo "  control rows"
row clean.blz         "no stop"         "-"                               0 "the end" ""
grep -qxF "before the end" "$TMP/clean.blz.file.out" || fail "a clean exit lost its first line"
# Not a stop: what a file's buffer held is lost, as CLI.md documents for a
# signal, so only a terminal's stdout is asked for.
# EVIDENCE(errors-signal): control row: a null dereference ends by its signal
cell null.blz         "null dereference" "signal, not a stop"            file 139 "" "null dereference at null.blz:15 in main"
[ "$HAVE_TTY" = 0 ] || cell null.blz "null dereference" "signal, not a stop" tty 139 "before the signal" "null dereference at null.blz:15 in main"

cat > "$TMP/deep.blz" <<'B'
fn down(n: i64) -> i64
    if n == 0 return 0 end
    return down(n + 1) + 1
end

fn main()
    println(down(1))
end
B
cell deep.blz         "runaway recursion" "signal, not a stop"           file 139 "" ""

# A `test` block's body meets the fault: the harness reads the stop's report.
(cd "$TMP" && "$REPO/blitz.sh" test fault_test.blz > "$TMP/ft.out" 2> "$TMP/ft.err")
grep -q '^test C reads memory an unkept free retired ... ok' "$TMP/ft.out" \
    || fail "a test whose body meets the fault does not pass on its stops text" "$(cat "$TMP/ft.out" "$TMP/ft.err")"

(cd "$TMP" && "$REPO/blitz.sh" test stale_test.blz > "$TMP/st.out" 2> "$TMP/st.err")
grep -q '^test assertEq reads a stale string ... ok' "$TMP/st.out" \
    || fail "assertEq of a stale string does not stop naming the assertion's line" "$(cat "$TMP/st.out" "$TMP/st.err")"

if [ "$FAILS" -ne 0 ]; then echo "$FAILS of $CELLS cell(s) failed"; exit 1; fi
echo "OK: $CELLS cells — every stop keeps what the program printed, exits 1 and names the author's line"
