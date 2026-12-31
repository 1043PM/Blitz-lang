#!/usr/bin/env bash
# A machine's verdict is computed on every run, from the machine itself (#1739).
#
# `blz verify`, `run`, `cert`, the api, `graph patch` and a `rejects` block once
# read a machine's verdict from `.blitz_verify_cache` in the working directory,
# under a djb2 hash of the machine and nothing else. State names `ab` and `bA`
# hash alike, so verifying the good machine below made each of them accept the
# bad one, whose state `bA` nothing reaches. The file could also be written by
# hand and shipped with a project, vouching for its own machines.
#
# So: in ONE directory, the good machine is verified first, then every consumer
# of a verdict is given the bad one and must refuse it with V001. Then the same
# with that cache file planted, in the format the old compilers read.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_verdict.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

cat > good.blz <<'EOF'
machine Door
    state S
    state ab
    state bA
    state T terminal
    on e1: S -> ab
    on e2: S -> bA
    on e3: ab -> T
    on e4: bA -> T
end

fn main() performs stdio
    println("ok")
end
EOF
sed 's/on e2: S -> bA/on e2: S -> ab/' good.blz > bad.blz
cmp -s good.blz bad.blz && fail "the two fixtures are the same program"
{ echo 'test "the bad machine" rejects "V001: Unreachable state"'; sed 's/^/    /' bad.blz; echo end; } > rejects.blz

# refuses <when> <command...>: the command exits nonzero and says V001.
refuses() {
    local when="$1" out; shift
    if out=$("$@" 2>&1); then fail "$when: \`${*##*/}\` accepted a machine with an unreachable state" "$out"; fi
    grep -q "V001" <<< "$out" || fail "$when: \`${*##*/}\` failed without naming V001" "$out"
}
api() { printf '{"mode":"%s","source":"%s"}\n' "$1" "$TMP/bad.blz" | "$BLITZC" api; }

every_consumer() {   # <when>
    local when="$1" out m
    refuses "$when" "$BLITZC" verify bad.blz
    refuses "$when" "$BLITZC" verify bad.blz --json
    refuses "$when" "$BLITZC" run bad.blz bad.c
    refuses "$when" "$BLITZC" cert bad.blz
    for m in verify full; do
        out=$(api "$m" 2>&1)
        jq -e '.success == false and ([.errors[] | select(.code == "V001")] | length == 1)' <<< "$out" > /dev/null \
            || fail "$when: the api's \`$m\` mode accepted the bad machine" "$out"
    done
    # A patch that turns the good program into the bad one is refused by the gate.
    cp good.blz patched.blz
    { sed -n '/^machine/,/^end/p' bad.blz; } > payload.txt
    local h
    h=$("$BLITZC" graph dump patched.blz | jq -r '.decls[] | select(.id == "machine:Door") | .hash')
    [ -n "$h" ] || fail "$when: no hash for machine:Door in the graph dump"
    refuses "$when" "$BLITZC" graph patch patched.blz --op "replace machine:Door expect=$h payload=payload.txt"
    cmp -s good.blz patched.blz || fail "$when: the refused patch changed the file"
    # A `rejects` block passes only when its unit is refused as it says.
    "$BLITZC" run rejects.blz rejects.c > rejects.log 2>&1 || fail "$when: the rejects block did not compile" "$(cat rejects.log)"
    gcc $BLZ_CSEM -I "$REPO/lib" rejects.c -o rejects -O0 -lm -w || fail "$when: the C of the rejects block did not compile"
    out=$(./rejects 2>&1) || fail "$when: a rejects block accepted the bad machine" "$out"
    return 0
}

"$BLITZC" verify bad.blz > /dev/null 2>&1 && fail "the bad machine is accepted with nothing verified before it"
for cmd in verify run cert; do
    out=$("$BLITZC" $cmd good.blz 2>&1 > /dev/null) || fail "\`$cmd\` refused the good machine" "$out"
done
every_consumer "after the good machine was verified in this directory"

# No run leaves a verdict behind for the next one.
left=$(find . -name '.blitz*')
[ -z "$left" ] || fail "a run left a file a later run could read a verdict from: $left"

# A project cannot carry a verdict on its own machines: the entry the old
# compilers accepted for BOTH machines, by the hash they share.
printf '# blitz-verify-cache v1\n# compiler-version: 6.0.0\nH|6697fe6e5d3f2fc9|Door||1|1|1\n' > .blitz_verify_cache
every_consumer "with a .blitz_verify_cache in the directory"

# The certificate's rows say what was computed, and nothing about reuse.
row=$(printf '{"mode":"full","source":"%s"}\n' "$TMP/good.blz" | "$BLITZC" api)
jq -e '.certificate.verification.state_machines == [{"name":"Door","file":.certificate.verification.state_machines[0].file,"reachability":true,"deadlock_free":true,"termination":true}]
       and (.metadata | keys == ["verify_time_ms"])' <<< "$row" > /dev/null || fail "the state machine's row or the metadata is not what was computed" "$row"
exit 0
