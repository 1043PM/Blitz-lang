#!/usr/bin/env bash
# Every arena operation on an arena that is not live stops (#802: a reset of
# an arena a closure had destroyed faulted, SIGSEGV, in every build). The grid:
# one row per arena operation — the reset and destroy every arena has, and every
# std/ FFI leaf that takes an `*Arena` (read off std/ and the FFI registry, so a
# leaf added without a row fails here) — each run on an arena a callee
# destroyed while its handle still lives in `main`, with the lifetime family
# ablated (L015 rejects these programs; this is the runtime's half, as
# tools/ptr_tags_grid.py runs it), in the build `blz run` makes and in a release
# build. A row must stop (status 1) with `stale: <operation> at`, naming the
# destroy, and name the author's call in the report or in the chain under it.
# A control row runs every operation on a live arena and must exit 0.
# tools/lint_string_site.py (part 4) is the static half: it finds a runtime
# function that operates on an `Arena*` parameter before checking it.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
export LC_ALL=C   # one collation for the two sorted lists comm compares
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_arena_live.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -8 <<< "$2"; FAILS=$((FAILS + 1)); }
ABLATE="L015,L018,L021,L001,L001-C"

# <operation> | import | allow | performs | statements (`;` between). `D` is the
# arena, `A` its handle (`&d`).
ROWS='Arena_reset||||D.reset()
Arena_destroy||||D.destroy()
Arena_chunkSize||||println(D.chunkSize())
Arena_footprint||||println(D.footprint())
Arena_nextPoolId||||println(D.nextPoolId())
Arena_overflowed||||println(D.overflowed())
Arena_peak||||println(D.peak())
Arena_setGrowthCap||||D.setGrowthCap(1 << 20)
Arena_setHardCap||||D.setHardCap(1 << 20)
Arena_setOomPolicy||||D.setOomPolicy(1)
Arena_allocBytes||||const p = D.allocBytes(8);println(p != null)
Arena_tryAllocBytes||||const p = D.tryAllocBytes(8);println(p != null)
Crypto_base64Decode|std/crypto.blz|||println(Crypto.base64Decode(A, "eA==") ?? "")
Crypto_base64Encode|std/crypto.blz|||println(Crypto.base64Encode(A, "x"))
Crypto_ed25519PublicKey|std/crypto.blz|||println(Crypto.ed25519PublicKey(A, "00"))
Crypto_ed25519Sign|std/crypto.blz|||println(Crypto.ed25519Sign(A, "m", "00"))
Crypto_os_random|std/crypto.blz|||println(Crypto.randomHex(A, 8) ?? "")
Crypto_sha1|std/crypto.blz|||println(Crypto.sha1(A, "x").length)
Crypto_sha1Hex|std/crypto.blz|||println(Crypto.sha1Hex(A, "x"))
Crypto_sha256Hex|std/crypto.blz|||println(Crypto.sha256Hex(A, "x"))
Dir_read|std/os.blz|fs path("**")|fs|const dd = Dir.open(ambient, ".")?;defer dd.close()?;println(dd.read(A) ?? "")
File_read||fs path("**")|fs|println(File.read(A, "al_none.txt") ?? "")
Net_peek|std/net.blz||net|println(Net.peek(A, 0, 16) ?? "")
Net_recv|std/net.blz||net|println(Net.recv(A, 0, 16) ?? "")
OS_getArg|std/os.blz|||println(OS.getArg(A, 0))
OS_getenv|std/os.blz||env|println(OS.getenv(A, "HOME"))
Process_rawReadAll|std/process.blz|proc exec("/**")|proc|mut c = Command.new(ambient, "/bin/true");c.stdoutPipe();const p = c.start(ambient)?;defer _ = p.wait();println(p.readAll(A) ?? "")
Process_rawReadLine|std/process.blz|proc exec("/**")|proc|mut c = Command.new(ambient, "/bin/true");c.stdoutPipe();const p = c.start(ambient)?;defer _ = p.wait();println(p.readLine(A) ?? "")
Process_rawText|std/process.blz|proc exec("/**")|proc|mut c = Command.new(ambient, "/bin/true");println(c.run(A).ok)
Path_rawCanonical||fs path("**")|fs|println(Path.canonical(A, ".") ?? "")
Stdin_readLine|||stdio|println(Stdin.readLine(A, 16) ?? "")
String_fromFloat||||println(String.fromFloat(A, 1.5))
Time_toISO||||println(Time.toISO(A, 0) ?? "")
blitz_channel_new|std/concurrency.blz||sync|const ch: Channel<i64> = Channel.new(A, 4);println(ch.handle != 0)
blitz_spawn|||sync|spawn(A) noop()
Arena_checkCancelled|std/concurrency.blz||sync|D.checkCancelled()?'

# Every std/ FFI leaf (an empty-body `fn` src/ffi_registry.blz lists) that takes
# an `*Arena`, and the registry's operations with no std/ declaration whose
# typechecker signature takes one (reset, destroy: every arena has them).
LEAVES=$(awk '/^fn CodeGen_is_ffi_builtin/,/^end[[:space:]]*$/' "$REPO/src/ffi_registry.blz" | grep -oE '"[A-Za-z_][A-Za-z0-9_]*"' | tr -d '"' | sort -u)
WANT=$(python3 - "$REPO" "$LEAVES" <<'PY'
import re, sys, glob
repo, leaves = sys.argv[1], set(sys.argv[2].split())
out, declared = set(), set()
for f in glob.glob(repo + '/std/*.blz'):
    for m in re.finditer(r'^(?:pub )?(?:generic )?fn ([A-Za-z_0-9]+)(?:<[^>]*>)?\(([^)]*)\)[^\n]*\nend', open(f).read(), re.M):
        declared.add(m.group(1))
        if m.group(1) in leaves and re.search(r':\s*\*Arena\b', m.group(2)):
            out.add(m.group(1))
# A registry name std/ does not declare is typed by the typechecker's own
# signature table: the ones that take an arena are arena operations.
sigs = re.findall(r'TC_register_sig\(&tc, "([A-Za-z_0-9]+)", \d+, "([^"]*)"', open(repo + '/src/typechecker.blz').read())
for n, params in sigs:
    if n in leaves and n not in declared and 'Arena*' in params:
        out.add(n)
print('\n'.join(sorted(out)))
PY
)
HAVE=$(cut -d'|' -f1 <<< "$ROWS" | sort -u)
[ "$(wc -l <<< "$WANT")" -ge 25 ] || fail "found only $(wc -l <<< "$WANT") arena operations — the scan no longer sees std/"
for k in $(comm -23 <(echo "$WANT") <(echo "$HAVE")); do fail "$k: an arena operation with no row here — add one"; done
for k in $(comm -13 <(echo "$WANT") <(echo "$HAVE")); do fail "$k: a row for no arena operation"; done

# One program per row; `dead` = 1 destroys the arena first.
write() {   # <file> <dead> <import> <allow> <performs> <statements>
    {
        [ -z "$3" ] || printf 'import "%s"\n' "$3"
        [ -z "$4" ] || printf 'allow %s\n' "$4"
        cat <<'B'

fn wipe(a: *Arena) -> i64
    a.destroy()
    return 0
end

fn noop()
end

B
        if [ -n "$5" ]; then printf 'fn main() performs %s\n' "$5"; else printf 'fn main()\n'; fi
        # The owner's `defer` stays: L004 asks for it, and the operation
        # below stops before it runs.
        printf '    mut d = Arena.new(4096)\n    defer d.destroy()\n'
        if [ "$2" = 1 ]; then printf '    const z = wipe(&d)\n    println(z)\n'; fi
        tr ';' '\n' <<< "$6" | sed 's/^/    /; s/\bD\./d./g; s/\bA\b/\&d/g'
        printf 'end\n'
    } > "$1"
}

n=0
while IFS='|' read -r key imp allow perf stmts; do
    n=$((n + 1))
    prog="al_$n.blz"
    write "$TMP/$prog" 1 "$imp" "$allow" "$perf" "$stmts"
    line=$(grep -n '&d\b\|\bd\.' "$TMP/$prog" | grep -v 'wipe(&d)\|defer d' | head -1 | cut -d: -f1)
    for build in "" --release; do
        (cd "$TMP" && BLITZ_ABLATE="$ABLATE" "$REPO/blitz.sh" run "$prog" $build < /dev/null > "$TMP/$prog.out" 2> "$TMP/$prog.err"); rc=$?
        # EVIDENCE(errors-site-author): a destroyed arena names the line of the program
        # EVIDENCE(errors-dead-arena): every arena operation on a destroyed arena stops, a second destroy included
        { [ "$rc" = 1 ] && grep -qE "^stale: .* at [^ ]+ uses the arena made at $prog:[0-9]+, which was destroyed at $prog:" "$TMP/$prog.err" \
            && grep -qF "$prog:$line" "$TMP/$prog.err"; } \
            || fail "$key ${build:-(checked build)}: an operation on a destroyed arena without a stop naming $prog:$line (exit $rc)" "$(cat "$TMP/$prog.err" "$TMP/$prog.out")"
        printf '%s\t%s\t%s\n' "$key ${build:-(checked build)}" "$rc" "$TMP/$prog.err" >> "$TMP/stops"
    done
    # The control: the same operation on a live arena runs on.
    write "$TMP/live_$prog" 0 "$imp" "$allow" "$perf" "$stmts"
    case "$key" in Arena_destroy) sed -i 's/^    defer d.destroy()$//' "$TMP/live_$prog" ;; esac
    (cd "$TMP" && BLITZ_ABLATE="$ABLATE" "$REPO/blitz.sh" run "live_$prog" < /dev/null > "$TMP/live_$prog.out" 2> "$TMP/live_$prog.err"); rc=$?
    ! grep -qE "^(stale|arena): " "$TMP/live_$prog.err" \
        || fail "$key (live control): an operation on a live arena stopped (exit $rc)" "$(cat "$TMP/live_$prog.err")"
done <<< "$ROWS"

# The L015 grid's `--full` run counts a use of freed memory by the runtime's
# stale stops (tools/l015_grid.py, run_result): the report of each stop made
# above is one, read as a grid cell's run leaves it — its last line, under the
# stop's status (a cell's build records no chain beneath it; `blz run`'s does).
python3 - "$REPO/tools" "$TMP/stops" <<'PY' || fail "tools/l015_grid.py does not read a stop on a destroyed arena as the stale stop it is"
import sys
sys.path.insert(0, sys.argv[1])
import l015_grid as g
bad = 0
for ln in open(sys.argv[2]):
    label, rc, err = ln.rstrip("\n").split("\t")
    reports = [x for x in open(err, errors="replace").read().split("\n") if x.startswith("stale:")]
    got = g.run_result(int(rc), reports[0] + "\n")[0] if reports else "no report"
    if got != g.STOP_STALE:
        print(f"{label}: run_result reads this stop (exit {rc}) as {got}, not {g.STOP_STALE}")
        bad = 1
sys.exit(bad)
PY

if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed over $n rows"; exit 1; fi
echo "OK: every arena operation ($n) stops on a destroyed arena, naming the author's call, in both builds; each runs on a live one"
