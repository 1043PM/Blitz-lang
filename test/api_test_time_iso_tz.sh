#!/usr/bin/env bash
# Time_fromISO is UTC, on every machine — not just the one that ran the tests.
#
# WHY THIS EXISTS AS AN api_test RATHER THAN A `test` BLOCK.
#
# The obvious way to write Time_fromISO is mktime(), which is wrong: mktime
# interprets a struct tm as LOCAL time, so on a UTC-6 box every parsed timestamp
# comes back 21600 seconds off and the round-trip property in
# test/test_time_iso.blz fails. That is the good case.
#
# The bad case is a machine whose local zone IS UTC, where mktime and timegm
# agree exactly and every in-process assertion passes. A suite that only ever
# runs on a UTC CI box therefore cannot see this defect at all — it is a check
# that never RUNS, which is this codebase's dominant defect shape rather than a
# hypothetical one.
#
# So the timezone has to be a VARIABLE of the test, and only the harness can set
# it: Blitz has no setenv, and TZ is read by the C runtime at process start.
# Running the same binary under several zones is the only thing that pins the
# guarantee independently of where the suite happens to run.
#
# The zones are chosen so no arithmetic accident can make them agree:
#   UTC              — the case where a broken impl looks correct
#   America/Costa_Rica — UTC-6, no DST
#   Asia/Kolkata     — UTC+5:30, a HALF-hour offset, so a fix that rounds to
#                      whole hours still fails
#   Australia/Eucla  — UTC+8:45, a quarter-hour offset
#   Europe/Berlin    — observes DST, so tm_isdst handling is exercised
#   Pacific/Kiritimati — UTC+14, the largest offset in use
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

cat > "$TMP/prog.blz" <<'BLZ'

fn main()
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()

    // Format direction. gmtime consults no zone, so this is the control: if it
    // ever moves with TZ, the bug is in Time_toISO rather than the parser.
    const s = Time.toISO(&arena, 0)
    if s.ok println(s.value) else println("toISO-failed") end

    // Parse direction — the TZ-sensitive one.
    const a = Time.fromISO("1970-01-01T00:00:00Z")
    if a.ok println(a.value) else println("fromISO-failed") end
    const b = Time.fromISO("2026-08-09T20:38:00Z")
    if b.ok println(b.value) else println("fromISO-failed") end
    const c = Time.fromISO("1969-12-31T23:59:59Z")
    if c.ok println(c.value) else println("fromISO-failed") end
    // Mid-summer, where a DST-observing zone differs from its own winter offset.
    const d = Time.fromISO("2026-07-01T12:00:00Z")
    if d.ok println(d.value) else println("fromISO-failed") end
end
BLZ

"$BLITZC" run "$TMP/prog.blz" "$TMP/prog.c" >/dev/null 2>&1 \
    || fail "the probe program did not compile"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/prog.c" -o "$TMP/prog" -O0 -lm -w 2>/dev/null \
    || fail "the probe program did not build"

EXPECTED='1970-01-01T00:00:00Z
0
1786307880
-1
1782907200'

for ZONE in UTC America/Costa_Rica Asia/Kolkata Australia/Eucla Europe/Berlin Pacific/Kiritimati; do
    OUT="$(TZ="$ZONE" "$TMP/prog" 2>/dev/null)"
    [ "$OUT" = "$EXPECTED" ] || fail "TZ=$ZONE changed the result — Time_fromISO is reading the local zone, not UTC. Got:
$OUT
Expected:
$EXPECTED"
done

# The zone database has to actually be present, or every iteration above just
# silently ran as UTC and proved nothing. A zone that shifts a LOCAL rendering
# is the cheapest way to confirm TZ is being honoured at all.
A="$(TZ=UTC date -d @0 +%H 2>/dev/null)"
B="$(TZ=Asia/Kolkata date -d @0 +%H 2>/dev/null)"
if [ -n "$A" ] && [ -n "$B" ] && [ "$A" = "$B" ]; then
    fail "TZ is not being honoured on this machine (tzdata missing?) — the sweep above was vacuous"
fi

exit 0
