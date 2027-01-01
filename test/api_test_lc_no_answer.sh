#!/usr/bin/env bash
#
# A walk of the lifetime model that gives no answer refuses the program (LcTold_judge, src/lc_told.blz).
# No program is known that leaves one without: BLITZ_LC_MODEL_SELFTEST takes the answer away, that of
# the walk that judges, that of the walk that says why, or the words of the second.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_no_answer.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -4 <<< "$2"; FAILS=$((FAILS + 1)); }

cat > "$TMP/good.blz" <<'EOF'
fn main()
    println("hello")
end
EOF
cat > "$TMP/bad.blz" <<'EOF'
fn main()
    mut a = Arena.new(1024)
    const s: string = "x".concat(&a, "y")
    a.destroy()
    println(s)
end
EOF
SILENT="L021: the lifetime checker refuses this program and can't say why."

# ask <program> <what is taken away>: sets RC and OUT.
ask() { OUT="$(cd "$TMP" && BLITZ_HOME="$REPO" BLITZ_LC_MODEL_SELFTEST="$2" "$BLITZC" run "$1.blz" "$TMP/$1.c" 2>&1)"; RC=$?; }

# The controls: with its answers the model accepts the one and says L015 of the other.
ask good ""; [ "$RC" -eq 0 ] || fail "good.blz is refused with nothing taken away" "$OUT"
ask bad ""; { [ "$RC" -ne 0 ] && grep -q "^L015: 's' is read" <<< "$OUT" && ! grep -qF "$SILENT" <<< "$OUT"; } || fail "bad.blz is not told by its L015" "$OUT"

# No verdict: neither is accepted. No reason, or no word of one: the refused one says that it is refused.
for c in good:no-verdict bad:no-verdict bad:no-reasons bad:no-words; do
    ask "${c%%:*}" "${c#*:}"
    { [ "$RC" -ne 0 ] && grep -qF "$SILENT" <<< "$OUT"; } || fail "${c%%:*}.blz with ${c#*:}: exit $RC, and not told that the checker has no answer" "$OUT"
done
# An accepted program asks for no reason.
ask good no-reasons; [ "$RC" -eq 0 ] || fail "good.blz is refused where only the reasons are taken away" "$OUT"

# A cleanup that a free runs, charged to a function that the call graph lacks, or that no check takes: an effect that
# nobody was told of, so the program is refused and never accepted in silence.
cat > "$TMP/cleanup.blz" <<'EOF'
@derive(Destroy)
struct Bell
    n: i64
end
fn ring() performs stdio
    println("ring")
end
fn Bell_destroy(self: *Bell)
    ring()
end
fn toll() performs stdio
    mut a = Arena.new(64)
    mut b: *Bell = Bell.allocTracked(&a)
    b.n = 1
    a.destroy()
end
fn main()
    toll()
end
EOF
ask cleanup ""; [ "$RC" -eq 0 ] || fail "cleanup.blz is refused with nothing taken away" "$OUT"
for c in run-of-nobody run-not-taken; do
    ask cleanup "$c"
    { [ "$RC" -ne 0 ] && grep -q "^L021: .* is charged with a cleanup that a free runs, and the effect checks have no such function" <<< "$OUT"; } || fail "cleanup.blz with $c: exit $RC, and not told that its cleanup is lost" "$OUT"
done

if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed"; exit 1; fi
echo "OK: a walk with no answer refuses the program, and says that the checker is at fault"
