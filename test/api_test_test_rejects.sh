#!/usr/bin/env bash
# `test "name" rejects "<text>"` passes when its body — a compilation unit — is
# rejected by a diagnostic containing the text, and FAILS, through the harness's
# ordinary report, when the unit compiles and when it is rejected without the
# text. test/test_test_rejects.blz proves the passing direction on real
# rejections; this is the other two directions, which a passing test file cannot
# show (a block that failed would fail that file).
#
# Needs the api_test shape rather than a `test` block: the subject is the
# harness's own FAILED line and exit status for a file that must not pass, and
# the diagnostics' line numbers in a file whose path is only known here.
#
# Every failing case has a passing neighbour in the same file: a harness that
# failed every rejects block, or one that passed every block, would satisfy half.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

# build <file.blz> <name>: compile and link; the front end's output on failure.
build() {
    "$BLITZC" run "$1" "$TMP/$2.c" > "$TMP/$2.fe" 2>&1 || { cat "$TMP/$2.fe"; fail "front end rejected $1"; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/$2.c" -o "$TMP/$2.exe" -O0 -lm -w || fail "gcc rejected $2"
}

# ── A unit that compiles, a unit rejected without the text, and a control ──
cat > "$TMP/dirs.blz" <<'EOF2'
fn base(n: i64) -> i64
    return n + 1
end

test "passes: the unit is rejected with the text" rejects "E_ASSIGN_CONST"
    fn f()
        const n: i64 = 1
        n = 2
    end
end

test "fails: the unit compiles" rejects "E_ASSIGN_CONST"
    fn g() -> i64
        return base(1)
    end
end

test "fails: the unit is rejected, by something else" rejects "L018"
    fn h()
        const n: i64 = 1
        n = 2
    end
end

test "an ordinary test beside them still runs"
    assertEq(base(1), 2)?
end
EOF2
build "$TMP/dirs.blz" dirs
OUT=$("$TMP/dirs.exe" 2>&1); RC=$?
[ "$RC" -ne 0 ] || fail "a file with failing rejects blocks exited 0: $OUT"
grep -qF 'test passes: the unit is rejected with the text ... ok' <<< "$OUT" || fail "the rejected unit did not pass: $OUT"
grep -qF 'test fails: the unit compiles ... FAILED: expected a rejection containing "E_ASSIGN_CONST", but the unit compiled' <<< "$OUT" \
    || fail "a unit that compiles was not reported as such: $OUT"
grep -qF 'test fails: the unit is rejected, by something else ... FAILED: the unit was rejected, but no diagnostic contains "L018"; it produced:' <<< "$OUT" \
    || fail "a unit rejected without the text was not reported as such: $OUT"
# The diagnostics shown carry the line they have IN THE FILE (the `n = 2` of the
# third block), not a line of the unit's own text.
WANT=$(grep -n 'n = 2' "$TMP/dirs.blz" | sed -n 2p | cut -d: -f1)
grep -qF "  $TMP/dirs.blz:$WANT: E_ASSIGN_CONST" <<< "$OUT" || fail "the diagnostic did not name file line $WANT: $OUT"
grep -qF 'test an ordinary test beside them still runs ... ok' <<< "$OUT" || fail "the ordinary test did not run: $OUT"
grep -qF '2 passed; 2 failed' <<< "$OUT" || fail "the tally is not 2 passed, 2 failed: $OUT"

# ── The unit's imports resolve beside the file that holds the block ────────
cat > "$TMP/helper.blz" <<'EOF2'
fn helper_value() -> i64
    return 7
end
EOF2
cat > "$TMP/beside.blz" <<'EOF2'
test "passes: the helper beside the file is found, so redefining it is a duplicate" rejects "E_DUP_FN"
    import "helper.blz"

    fn helper_value() -> i64
        return 8
    end
end

test "fails: a unit that uses the helper compiles"  rejects "E_DUP_FN"
    import "helper.blz"

    fn twice() -> i64
        return helper_value() + helper_value()
    end
end
EOF2
build "$TMP/beside.blz" beside
OUT=$("$TMP/beside.exe" 2>&1); RC=$?
[ "$RC" -ne 0 ] || fail "the second block should have failed: $OUT"
grep -qF 'redefining it is a duplicate ... ok' <<< "$OUT" || fail "the import beside the file was not resolved: $OUT"
grep -qF 'a unit that uses the helper compiles ... FAILED: expected a rejection containing "E_DUP_FN", but the unit compiled' <<< "$OUT" \
    || fail "the helper unit was not judged compiled: $OUT"

# ── Blocks of the root and of a file it imports, each in its own file's text ─
# The two files' blocks sit on the same line numbers, so a block judged in the
# other file's text, or with the other file's blocks emptied, misses its line.
cat > "$TMP/lib_blocks.blz" <<'EOF2'
pub fn lib_value() -> i64
    return 7
end

test "passes: in the imported file" rejects "E_ASSIGN_CONST"
    fn f()
        const n: i64 = lib_value()
        n = 2          // EXPECT-AT: E_ASSIGN_CONST
    end
end

test "fails: in the imported file, compiles" rejects "E_ASSIGN_CONST"
    fn g() -> i64
        return lib_value()
    end
end
EOF2
cat > "$TMP/root_blocks.blz" <<'EOF2'
import "lib_blocks.blz"

test "passes: in the root" rejects "E_ASSIGN_CONST"
    fn f()
        const n: i64 = lib_value() + root_value()
        n = 2          // EXPECT-AT: E_ASSIGN_CONST
    end
end

test "an ordinary test between two rejects blocks"
    assertEq(lib_value() + root_value(), 8)?
end

fn root_value() -> i64
    return 1
end

test "passes: in the root, after the ordinary one" rejects "E_ASSIGN_CONST"
    fn f()

        const n: i64 = root_value()
        n = 2          // EXPECT-AT: E_ASSIGN_CONST
    end
end
EOF2
build "$TMP/root_blocks.blz" root_blocks
OUT=$("$TMP/root_blocks.exe" 2>&1); RC=$?
[ "$RC" -ne 0 ] || fail "the imported file's second block should have failed: $OUT"
grep -qF 'in the imported file, compiles ... FAILED: expected a rejection containing "E_ASSIGN_CONST", but the unit compiled' <<< "$OUT" \
    || fail "the imported file's compiling unit was not reported as such: $OUT"
grep -qF '4 passed; 1 failed' <<< "$OUT" || fail "blocks of a root and an imported file: the tally is not 4 passed, 1 failed: $OUT"

# ── A file of rejects blocks only is a test file; all passing exits 0 ──────
cat > "$TMP/only.blz" <<'EOF2'
test "one" rejects "E_ASSIGN_CONST"
    fn f()
        const n: i64 = 1
        n = 2
    end
end

test "two" rejects "E_UNTERMINATED_STRING"
    fn f() -> string
        return "open
    end
end
EOF2
build "$TMP/only.blz" only
OUT=$("$TMP/only.exe" 2>&1) || fail "a file of passing rejects blocks failed: $OUT"
grep -qF 'test result: ok. 2 passed; 0 failed' <<< "$OUT" || fail "the tally is not 2 passed: $OUT"

# ── Many units in one file do not accumulate: peak memory stays that of one ─
{
    for i in $(seq 1 40); do
        printf 'test "unit %d" rejects "E_ASSIGN_CONST"\n    fn f%d()\n        const n: i64 = 1\n        n = 2\n    end\nend\n\n' "$i" "$i"
    done
} > "$TMP/many.blz"
{
    for i in 1; do
        printf 'test "unit %d" rejects "E_ASSIGN_CONST"\n    fn f%d()\n        const n: i64 = 1\n        n = 2\n    end\nend\n\n' "$i" "$i"
    done
} > "$TMP/one.blz"
# Peak resident KB of one compile, from the kernel's own accounting.
rss() {
    python3 -I - "$BLITZC" "$1" "$TMP/rss.c" <<'PY'
import resource, subprocess, sys
subprocess.run([sys.argv[1], "run", sys.argv[2], sys.argv[3]], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
print(resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss)
PY
}
R1=$(rss "$TMP/one.blz"); R40=$(rss "$TMP/many.blz")
[ -n "$R1" ] && [ -n "$R40" ] || fail "could not read peak memory ($R1 / $R40)"
# 40 units: nowhere near 40x one (a unit left allocated would add its own each)
[ "$R40" -lt $((R1 * 2)) ] || fail "40 rejects blocks peaked at ${R40} KB against ${R1} KB for one: the units accumulate"
build "$TMP/many.blz" many
"$TMP/many.exe" > "$TMP/many.out" 2>&1 || { cat "$TMP/many.out"; fail "40 passing rejects blocks failed"; }
grep -qF '40 passed; 0 failed' "$TMP/many.out" || fail "the 40-block tally is wrong"

# ── EXPECT-AT / EXPECT-ONLY: the locus and the uniqueness of a rejection ────
# Each failing block has a passing neighbour with the same unit and the right
# marker: a harness that ignored the markers would pass the failing ones, one
# that failed every marked block would fail the neighbours.
cat > "$TMP/marks.blz" <<'EOF2'
test "passes: the marked line carries the diagnostic" rejects "E_ASSIGN_CONST"
    fn f()
        const n: i64 = 1
        n = 2          // EXPECT-AT: E_ASSIGN_CONST
    end
end

test "fails: the marked line carries no diagnostic" rejects "E_ASSIGN_CONST"
    fn f()
        const n: i64 = 1    // EXPECT-AT: E_ASSIGN_CONST
        n = 2
    end
end

test "fails: the marked line carries another diagnostic" rejects "E_ASSIGN_CONST"
    fn f()
        const n: i64 = 1
        n = 2          // EXPECT-AT: L018
    end
end

test "passes: only the marked line is reported" rejects "E_ASSIGN_CONST"
    // EXPECT-ONLY
    fn f()
        const n: i64 = 1
        n = 2          // EXPECT-AT: E_ASSIGN_CONST
    end
end

test "fails: a second diagnostic is on an unmarked line" rejects "E_ASSIGN_CONST"
    // EXPECT-ONLY
    fn f()
        const n: i64 = 1
        const m: i64 = 1
        n = 2          // EXPECT-AT: E_ASSIGN_CONST
        m = 3
    end
end

test "passes: every reported line is marked" rejects "E_ASSIGN_CONST"
    // EXPECT-ONLY
    fn f()
        const n: i64 = 1
        const m: i64 = 1
        n = 2          // EXPECT-AT: E_ASSIGN_CONST
        m = 3          // EXPECT-AT: E_ASSIGN_CONST
    end
end

test "fails: EXPECT-ONLY with no EXPECT-AT line" rejects "E_ASSIGN_CONST"
    // EXPECT-ONLY
    fn f()
        const n: i64 = 1
        n = 2
    end
end
EOF2
build "$TMP/marks.blz" marks
OUT=$("$TMP/marks.exe" 2>&1); RC=$?
[ "$RC" -ne 0 ] || fail "a file with failing marked blocks exited 0: $OUT"
for ok in 'passes: the marked line carries the diagnostic ... ok' 'passes: only the marked line is reported ... ok' 'passes: every reported line is marked ... ok'; do
    grep -qF "test $ok" <<< "$OUT" || fail "'$ok' did not pass: $OUT"
done
L=$(grep -n 'const n: i64 = 1    // EXPECT-AT' "$TMP/marks.blz" | cut -d: -f1)
grep -qF "test fails: the marked line carries no diagnostic ... FAILED: the unit was rejected, but line $L is marked \`EXPECT-AT: E_ASSIGN_CONST\` and has no such diagnostic" <<< "$OUT" \
    || fail "a marked line without a diagnostic was not named: $OUT"
grep -qF 'test fails: the marked line carries another diagnostic ... FAILED: the unit was rejected, but line' <<< "$OUT" \
    || fail "a marked line with another diagnostic was not failed: $OUT"
M=$(grep -n '        m = 3$' "$TMP/marks.blz" | head -1 | cut -d: -f1)
grep -qF "$TMP/marks.blz:$M is reported and is not an EXPECT-AT line (E_ASSIGN_CONST)" <<< "$OUT" \
    || fail "a diagnostic on an unmarked line was not named: $OUT"
grep -qF 'FAILED: the body has `// EXPECT-ONLY` and no `// EXPECT-AT: <text>` line' <<< "$OUT" \
    || fail "EXPECT-ONLY without EXPECT-AT was not an error: $OUT"
grep -qF '3 passed; 4 failed' <<< "$OUT" || fail "the tally is not 3 passed, 4 failed: $OUT"

# ── The text is matched against what `blz run` prints ──────────────────────
# A lifetime error is printed with the line it was recorded at; a block that
# names that line passes, and so does the same block naming the code alone.
cat > "$TMP/printed.blz" <<'EOF2'
test "passes: a lifetime error is matched with its line, as blz run prints it" rejects "(at line 13)"
    struct Holder
        label: string
    end

    fn cross(s: string) -> i64
        mut a = Arena.new(1024)
        defer a.destroy()
        mut b = Arena.new(1024)
        mut h: *Holder = Holder.alloc(&a)
        h.label = s.concat(&b, "y")
        b.destroy()
        println(h.label)
        return 1
    end
end
EOF2
build "$TMP/printed.blz" printed
OUT=$("$TMP/printed.exe" 2>&1) || fail "the lifetime error's printed line was not matched: $OUT"
grep -qF 'test result: ok. 1 passed' <<< "$OUT" || fail "the printed-line block did not pass: $OUT"

# ── The scratch C file of the check is private to it ───────────────────────
# Two suites at the same moment, and a source directory nobody can write, are
# both ordinary: the check writes under $TMPDIR, never beside the source.
RO="$TMP/readonly"
mkdir -p "$RO"
cp "$TMP/only.blz" "$RO/only.blz"
build "$RO/only.blz" ro
chmod a-w "$RO"
"$TMP/ro.exe" > "$TMP/ro.out" 2>&1 || { chmod u+w "$RO"; cat "$TMP/ro.out"; fail "rejects blocks failed when the source directory is read-only"; }
chmod u+w "$RO"
GS="$TMP/gscratch"
mkdir -p "$GS"
TMPDIR="$GS" "$TMP/many.exe" > "$TMP/many1.out" 2>&1 &
P1=$!
TMPDIR="$GS" "$TMP/many.exe" > "$TMP/many2.out" 2>&1 &
P2=$!
wait "$P1" || fail "the first of two concurrent runs failed: $(cat "$TMP/many1.out")"
wait "$P2" || fail "the second of two concurrent runs failed: $(cat "$TMP/many2.out")"
[ -z "$(ls "$TMP"/*.gatecheck.c 2>/dev/null)" ] || fail "a gate scratch file was left beside the source"
[ -z "$(ls -A "$GS")" ] || fail "a gate scratch file was left under TMPDIR: $(ls -A "$GS")"

echo "PASS: rejects blocks pass on a rejected unit and fail on a unit that compiles or is rejected without the text"
