#!/usr/bin/env bash
# Each kind of payload that a union's variant can have, in one union (#2103): the type decides
# whether testgen writes a test. What has no literal is left out with its reason, in the file and
# under `left_out` in --json; a `Result` used to get tests that did not compile. What has one is
# built, a type with a `@release` and a struct that holds one of std's among them.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
. "$REPO/tools/cflags.sh"
export BLITZ_HOME="$REPO"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/blitz_payloads.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/kinds_tests.blz"
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && cat "$2"; exit 1; }
has() { grep -qxF -- "$1" "$OUT" || fail "no line '$1' in the generated tests" "$OUT"; }

cat > "$WORK/kinds.blz" <<'EOF'
machine Light
    state Off
    state Done terminal
    on finish: Off -> Done
end

struct Handle
    id: i64
end

@release(h)
fn Handle_close(h: Handle)
    const _ = h.id
end

struct Log
    text: StringBuilder
end

struct Holder
    f: File
end

struct FilePtr
    f: *File
end

struct MachineWrap
    m: Light
end

struct ResWrap
    r: Result<i64>
end

union Kinds
    Owned(Handle)
    Logged(Log)
    Opened(Holder)
    Borrow(FilePtr)
    Got(File)
    Stat(FileStat)
    Outcome(Result<i64>)
    Machine(Light)
    WithMachine(MachineWrap)
    WithResult(ResWrap)
    Empty
end

fn main()
end
EOF
"$BLITZC" testgen "$WORK/kinds.blz" "$OUT" > "$WORK/log" 2>&1 || fail "testgen refused kinds.blz" "$WORK/log"
"$BLITZC" "$OUT" "$WORK/t.c" > "$WORK/log" 2>&1 || fail "the generated tests do not compile" "$WORK/log"
gcc $BLZ_CSEM -I "$REPO/lib" "$WORK/t.c" -o "$WORK/t" -lm -w || fail "gcc rejected the generated tests"
"$WORK/t" > "$WORK/log" 2>&1 || fail "the generated tests do not pass" "$WORK/log"
grep -q 'test result: ok. 6 passed; 0 failed' "$WORK/log" || fail "expected 6 tests to pass" "$WORK/log"
for v in Owned Logged Opened Borrow Empty; do has "test \"test_Kinds_variant_$v\""; done
for v in Got:File Stat:FileStat 'Outcome:Result<i64>' Machine:Light WithMachine:MachineWrap WithResult:ResWrap; do
    ! grep -qF "test_Kinds_variant_${v%%:*}\"" "$OUT" || fail "a test of Kinds.${v%%:*}" "$OUT"
    has "// Not generated: a test of the variant \`Kinds.${v%%:*}\`: no value of its payload's type \`${v#*:}\` can be written here"
done
"$BLITZC" testgen "$WORK/kinds.blz" "$WORK/kinds_json.blz" --json 2>/dev/null > "$WORK/kinds.json"
python3 - "$WORK/kinds.json" <<'EOF' || { echo "FAIL: the JSON report's union tests"; cat "$WORK/kinds.json"; exit 1; }
import json, sys
tg = json.load(open(sys.argv[1]))["test_generation"]
assert tg["union_variant_tests"] == 5, tg
assert [x["test"] for x in tg["left_out"]] == [f"a test of the variant `Kinds.{v}`" for v in "Got Stat Outcome Machine WithMachine WithResult".split()], tg
EOF

echo "testgen payload kinds: ok"
