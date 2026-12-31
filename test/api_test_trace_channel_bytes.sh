#!/usr/bin/env bash
# A traced send or recv reports, as `bytes`, the bytes the deep copy of the
# value wrote into the channel: the value itself plus the heap data copied
# beside it (R76 V0.3).
#
# The defect this pins: `bytes` was `sizeof(T)` — 16 for every string whatever
# its length, 48 for a struct holding a Vec of any size — so the one number the
# record gave about a message said nothing about how much memory it moved.
#
# The oracle is the DIFFERENCE between two messages of one type whose contents
# differ by a known number of bytes: the fixed part (the value's own size, a
# terminator, alignment) cancels, so no layout is pinned by hand. A scalar has
# no heap data, so its `bytes` is exactly its size. And a recv reports the
# number of the value it takes — the number its send reported.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_trace_bytes.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
command -v jq >/dev/null || fail "jq is required to parse the trace"

cat > bytes.blz <<'EOF'
import "std/concurrency.blz"

struct Batch
    name: string
    items: Vec<i64>
end

fn text(arena: *Arena, n: i64) -> string
    mut sb: StringBuilder = StringBuilder.new(arena, n + 1)
    for i in 0 .. n
        sb.append("x")
    end
    return sb.build()
end

fn batch(arena: *Arena, n: i64) -> Batch
    mut v: Vec<i64> = Vec.new(arena, n + 1)
    for i in 0 .. n
        v.push(i)
    end
    return Batch { name: "abc", items: v }
end

fn speak(ch: Channel<string>) -> Result<void> performs sync
    mut mine = Arena.new(8192)
    defer mine.destroy()
    ch.send(text(&mine, 10))?
    ch.send(text(&mine, 510))?
    return Ok()
end

fn main() performs sync
    mut arena = Arena.new(1024 * 1024)
    defer arena.destroy()
    // channel 1: a scalar
    mut nums: Channel<i64> = Channel.new(&arena, 2)
    nums.send(7)?
    const n: i64 = nums.recv(&arena)?
    // channel 2: strings of 10, 1000 and 0 characters, buffered
    mut words: Channel<string> = Channel.new(&arena, 2)
    words.send(text(&arena, 10))?
    words.send(text(&arena, 1000))?
    const w1: string = words.recv(&arena)?
    const w2: string = words.recv(&arena)?
    words.send("")?
    const w3: string = words.recv(&arena)?
    // channel 3: a struct holding a Vec of 100, then of 1000, i64s — one slot, reused
    mut batches: Channel<Batch> = Channel.new(&arena, 1)
    batches.send(batch(&arena, 100))?
    const b1: Batch = batches.recv(&arena)?
    batches.send(batch(&arena, 1000))?
    const b2: Batch = batches.recv(&arena)?
    // channel 4: a rendezvous channel, the sender another task
    mut talk: Channel<string> = Channel.new(&arena, 0)
    spawn(arena) speak(talk)
    const t1: string = talk.recv(&arena)?
    const t2: string = talk.recv(&arena)?
    println(n + w1.length + w2.length + w3.length + b1.items.length + b2.items.length + t1.length + t2.length)
end
EOF
err="$("$BLITZC" run bytes.blz bytes.c --trace=concurrency 2>&1)" || fail "blitzc rejected the program" "$err"
gcc $BLZ_CSEM -I "$REPO/lib" bytes.c -o bytes.bin -O0 -lm -lpthread -w 2>&1 || fail "gcc rejected the program"
OUT="$(./bytes.bin 2> err.txt)" || fail "the traced program exited non-zero" "$(cat err.txt)"
[ "$OUT" = "2637" ] || fail "the program's own output is wrong" "$OUT"

# bytes_of <channel> <op> — that op's `bytes` on the channel, in the order the ops happened (seq).
bytes_of() { jq -s -r "map(select(.trace == \"concurrency\" and .channel == $1 and .op == \"$2\")) | sort_by(.seq) | map(.bytes) | join(\" \")" err.txt; }

# A scalar: exactly its size, and nothing beside it.
[ "$(bytes_of 1 send)" = "8" ] || fail "an i64's send does not report 8 bytes" "$(bytes_of 1 send)"

# Strings: the 1000-character one wrote 990 bytes more than the 10-character one.
read -r s10 s1000 s0 <<<"$(bytes_of 2 send)"
[ $((s1000 - s10)) = "990" ] || fail "two strings 990 characters apart do not differ by 990 bytes (sizeof(string) for both?)" "$(bytes_of 2 send)"
[ $((s10 - s0)) = "10" ]     || fail "a 10-character string does not report 10 bytes more than an empty one" "$(bytes_of 2 send)"
[ "$s0" -ge 16 ] || fail "an empty string reports less than the string value itself" "$s0"

# A struct holding a Vec: 900 more i64s are 7200 more bytes, through a slab that was reused.
read -r b100 b1000 <<<"$(bytes_of 3 send)"
[ $((b1000 - b100)) = "7200" ] || fail "two Vecs 900 i64s apart do not differ by 7200 bytes" "$(bytes_of 3 send)"
[ "$b100" -ge 800 ] || fail "a struct holding 100 i64s reports fewer bytes than its elements" "$b100"

# A rendezvous channel, sender in another task: the same rule.
read -r r10 r510 <<<"$(bytes_of 4 send)"
[ $((r510 - r10)) = "500" ] || fail "a rendezvous channel's strings 500 characters apart do not differ by 500 bytes" "$(bytes_of 4 send)"

# A recv reports the number of the value it takes: values leave in the order they
# were sent, so the recvs' numbers are the sends', in order, on every channel.
for ch in 1 2 3 4; do
    [ "$(bytes_of $ch recv)" = "$(bytes_of $ch send)" ] \
        || fail "channel $ch: the recvs do not report the bytes of the values they took" "$(printf 'send: %s\nrecv: %s' "$(bytes_of $ch send)" "$(bytes_of $ch recv)")"
done

echo "ok: a channel event's bytes is what the deep copy wrote (string 10/1000: $s10/$s1000, Vec 100/1000: $b100/$b1000)"
