#!/usr/bin/env bash
# The lifetime model (src/lc_model.blz) reads std/'s C as
# holding no memory of the program's: what Channel_send hands the runtime is a
# clone in the slab the runtime made. A std/ that hands it the program's own
# value is not judged (Lcm_c_std_keep), and neither is a program that calls it.
#   1. std/ as it is: a program that sends a string is accepted.
#   2. a std/ whose Channel_send hands over the value uncloned: not judged. The
#      same program, resetting the string's arena before the receive, would read
#      freed memory.
# An arena that C made is the runtime's to free, so a task that sends frees
# nothing of its spawner's. That is said of what std/'s C frees; a std/ whose
# Blitz frees the slab itself gets no such trust (Lcm_frees_c_made).
#   3. std/ as it is: a program whose task sends is accepted.
#   4. a std/ whose Channel_send resets the slab it was lent: the spawner is
#      not judged.
set -uo pipefail
BLITZC="${1:-./build/blitzc}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
case "$BLITZC" in /*) ;; *) BLITZC="$(pwd)/$BLITZC" ;; esac
WORK="$(mktemp -d "${TMPDIR:-/tmp}/blitz_lc_std_keep.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
fail() { echo "FAIL: $1"; shift; printf '%s\n' "$@"; exit 1; }

mkdir -p "$WORK/run" "$WORK/home"
cp -r "$REPO/std" "$REPO/lib" "$WORK/home/"
cat > "$WORK/run/main.blz" <<'B'
import "std/concurrency.blz"
fn main() performs sync
    mut d = Arena.new(1024)
    defer d.destroy()
    const ch: Channel<string> = Channel.new(ambient, 1)
    _ = ch.send("a".concat(&d, "b"))
    d.reset()
    println(ch.recv(ambient)?)
end
B
cat > "$WORK/run/task.blz" <<'B'
import "std/concurrency.blz"
fn worker(done: Channel<string>) -> Result<void> performs sync
    return done.send("sent")
end
fn main() performs sync
    mut w = Arena.new(1024)
    defer w.destroy()
    const done: Channel<string> = Channel.new(&w, 1)
    spawn(&w) worker(done)
    println(done.recv(ambient)?)
end
B
verdict() { # home program -> the model's lines
    (cd "$WORK/run" && BLITZ_HOME="$1" BLITZ_LC_MODEL=1 "$BLITZC" "$2" "$WORK/out.c" 2>&1) | grep '^LCMODEL'
}
for p in main.blz task.blz; do
    OUT=$(verdict "$WORK/home" "$p")
    grep -q '^LCMODEL verdict ACCEPTED' <<< "$OUT" || fail "std/ as it is: $p is not accepted" "$OUT"
done

SEND="$WORK/home/std/concurrency.blz"
CLONE='mut copy: T = __deep_clone_into(value, slab)'
[ "$(grep -cF "$CLONE" "$SEND")" = 1 ] || fail "std/concurrency.blz no longer has the one line this test changes: $CLONE"
sed -i 's/mut copy: T = __deep_clone_into(value, slab)/slab.reset()\n    &/' "$SEND"
OUT=$(verdict "$WORK/home" task.blz)
grep -q '^LCMODEL not-judged.main.spawns a task that frees' <<< "$OUT" || fail "a std/ whose Blitz frees what its C made is read as the runtime's" "$OUT"
cp "$REPO/std/concurrency.blz" "$SEND"
sed -i 's/mut copy: T = __deep_clone_into(value, slab)/mut copy: T = value/' "$SEND"
OUT=$(verdict "$WORK/home" main.blz)
grep -q '^LCMODEL verdict NOT-JUDGED' <<< "$OUT" || fail "a std/ that hands its C the program's value is judged" "$OUT"
echo "OK: the lifetime model judges no program whose std/ hands its C memory of the program's, or frees itself what that C made"
