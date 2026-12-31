#!/usr/bin/env bash
# What a command says under a switch that takes a finding away, or plants a fault, says so,
# or the command refuses (#1883; src/diag_ablate.blz, THE RULE OF A SWITCH).
#
# `BLITZ_ABLATE=L015 blz cert` certified "No arena lifetime violations detected" for a program
# that reads freed memory, `blz cert diff` with its code off found no decrease from a file that
# is not there, and `BLITZ_TEST_ONLY=<one test> blz rebuild` ended in "All tests passed" and a
# checkpoint. The commands, one row each:
#   1. one whose answer is kept or believed refuses, and writes nothing;
#   2. `verify` tells what it finds, and gives no verdict and no exit 0;
#   3. one that makes a program goes on, and says it once, on stderr;
#   4. a name that is no code, or no fault, is an error by name;
#   5. `quiet`, our own harness's, changes no byte of any of them, and quiets no other switch;
#   6. the commands about a checkout refuse at once, and a picked test is not the suite;
#   7. a certificate that points at its `not_checked` has the line there, and a document too.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_switch.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -6 <<< "$2" | cut -c1-400; FAILS=$((FAILS + 1)); }
export BLITZ_HOME="$REPO"
unset BLITZ_LC_MODEL_SELFTEST BLITZ_STD_MISS
cd "$TMP" || exit 1

cat > good.blz <<'B'
fn half(n: i64) -> i64
    require n >= 0
    ensure result >= 0
    return n / 2
end

pub fn quarter(n: i64) -> i64
    require n >= 0
    return half(half(n))
end

fn main()
    println(quarter(8))
end
B
cat > bad.blz <<'B'
struct N
    v: i64
end
fn main()
    mut w = Arena.new(1024)
    mut n: *N = N.alloc(&w)
    n.v = 4
    w.destroy()
    println(n.v)
end
B
cat > two.blz <<'B'
struct N
    v: i64
end
machine M
    state A
    state B
    state C terminal
    on go: A -> C
end
fn main()
    mut w = Arena.new(1024)
    mut n: *N = N.alloc(&w)
    n.v = 4
    w.destroy()
    println(n.v)
end
B
printf 'fn half(n: i64) -> i64\n    require n >= 0\n    ensure result >= 0\n    return n / 2 + 0\nend\n' > half.txt
HALF="$("$BLITZC" graph dump good.blz | jq -r '.decls[] | select(.name == "half") | .hash')"
"$BLITZC" cert good.blz > good.json 2> /dev/null || fail "good.blz has no certificate to start from" "$(cat good.json)"

# Every command that gives an answer, over a program all of them take. `=` is a request to `api`.
COMMANDS=(
    "cert good.blz" "cert diff good.json good.json" "doc good.blz" "testgen good.blz out.blz"
    "verify good.blz --json" "spec status good.blz" "spec pin good.blz fn:half"
    "mutate good.blz --list" "graph query good.blz contracts half" "graph surface good.blz"
    "graph patch good.blz --op HALF"
    "=full" "=verify" "=typecheck" "=syntax" "=graph_dump"
)
# ask <command>: RC, OUT and ERR of it, in a folder with nothing left from the one before.
ask() {
    rm -rf at; mkdir at; cp good.blz bad.blz good.json at/
    local args=("$@")
    case "$1" in
        =*) (cd at && printf '{"mode":"%s","source":"good.blz"}\n' "${1#=}" | "$BLITZC" api) > out 2> err; RC=$? ;;
        *)  read -ra args <<< "$1"
            [ "${args[-1]}" != HALF ] || args[-1]="replace fn:half expect=$HALF payload=$TMP/half.txt"
            (cd at && "$BLITZC" "${args[@]}") > out 2> err; RC=$? ;;
    esac
    # (The time a check took is not a part of what was said.)
    OUT="$(sed -E 's/"verify_time_ms":[0-9]+//; s/ in [0-9]+s / /' out)"; ERR="$(cat err)"
    LEFT="$(cd at && for f in $(find . -type f | sort); do echo "$f $(cksum < "$f")"; done)"
}
UNTOUCHED="$(rm -rf at; mkdir at; cp good.blz bad.blz good.json at/; cd at && for f in $(find . -type f | sort); do echo "$f $(cksum < "$f")"; done)"

# 1, 5. Each of them: with no switch it answers; under one it refuses, naming the variable, and
# leaves no file; under a `quiet` one it says and leaves what it does with none, to the byte.
wrote=0
for c in "${COMMANDS[@]}"; do
    (unset BLITZ_ABLATE; ask "$c"; printf '%s\n' "$RC" "$OUT" "$ERR" "$LEFT" > plain; [ "$LEFT" = "$UNTOUCHED" ] || touch wrote
     [ "$RC" -eq 0 ] || echo x > refused)
    [ ! -e refused ] || { fail "\`$c\` answers nothing with no switch on, so the row below shows nothing" "$(cat plain)"; rm refused; }
    [ ! -e wrote ] || { wrote=$((wrote + 1)); rm wrote; }
    # (The command line's way: an api client gets an answer to each request, and the loop ends well.)
    want=1; case "$c" in =*) want=0 ;; esac
    for sw in BLITZ_ABLATE=L015 BLITZ_LC_MODEL_SELFTEST=variant BLITZ_STD_MISS=String_count; do
        (export "$sw"; ask "$c"
         [ "$RC" -eq "$want" ] && grep -qF "E_ENV_SWITCH: " <<< "$OUT$ERR" && grep -qF "$sw" <<< "$OUT$ERR" && [ "$LEFT" = "$UNTOUCHED" ] \
             && ! grep -qE '"success":true|guarantees|"decreases"|\*\*Shape|proven' <<< "$OUT") \
            || fail "\`$c\` under $sw does not refuse, or leaves a file" "$(cat err out)"
    done
    for sw in "quiet,E_ARITY" "quiet,__no_code_at_all__" quiet; do
        (export BLITZ_ABLATE="$sw"; ask "$c"; printf '%s\n' "$RC" "$OUT" "$ERR" "$LEFT" > under)
        cmp -s plain under || fail "\`$c\` under BLITZ_ABLATE=$sw is not to the byte what it is with none" "$(diff plain under)"
    done
done
[ "$wrote" -ge 3 ] || fail "only $wrote of the commands left a file with no switch on (a patch, a pin and a test file do), so that they leave none under one shows little"
# One answer to a request, whatever is on, and a refusal to each.
n="$(printf '{"mode":"full","source":"good.blz"}\n{"mode":"verify","source":"good.blz"}\n' | BLITZ_ABLATE=L015 "$BLITZC" api | jq -c 'select(.success == false and .error.code == "E_ENV_SWITCH")' | wc -l)"
[ "$n" = 2 ] || fail "two requests under a switch had $n refusals"
# A file that is not there is no old certificate with nothing in it.
DIFF="$(BLITZ_ABLATE=E_CERT_FILE "$BLITZC" cert diff nosuch.json good.json 2>&1)" && fail "\`cert diff\` with its own code off answers for a file that is not there" "$DIFF"

# 2. `verify`: a machine's fault is told with L015 off, and the read of freed memory is not; neither passes.
V="$(BLITZ_ABLATE=L015 "$BLITZC" verify two.blz 2>&1)" && fail "\`verify\` passes a program with an unreachable state under a switch" "$V"
grep -q "V001" <<< "$V" || fail "\`verify\` under a switch does not tell what it still finds" "$V"
V="$(BLITZ_ABLATE=L015 "$BLITZC" verify bad.blz 2>/dev/null)" && fail "\`verify\` exits 0 for a program whose fault it was told to keep quiet about" "$V"
{ grep -q '^E_ENV_SWITCH: .*BLITZ_ABLATE=L015' <<< "$V" && ! grep -q '^OK' <<< "$V"; } || fail "\`verify\` under a switch gives a verdict" "$V"

# 3. What makes a program goes on, and says it once, on stderr alone.
out="$(BLITZ_ABLATE=L015 "$REPO/blitz.sh" run good.blz 2> err)" || fail "\`run\` under a switch stops" "$(cat err)"
[ "$out" = 2 ] || fail "\`run\` under a switch prints something else on stdout" "$out"
[ "$(grep -c 'note: switch: BLITZ_ABLATE=L015' err)" = 1 ] || fail "\`run\` under a switch says it $(grep -c 'note: switch:' err) times and not once" "$(cat err)"
# (Under a switch all of std/ is read, and its C has the types that nothing reaches: Main_reads_all.)
BLITZ_STD_DECLS=all "$BLITZC" good.blz out.c > /dev/null 2> err || fail "a plain compile fails" "$(cat err)"
grep -q "note: switch:" err && fail "a compile with no switch on speaks of one" "$(cat err)"
BLITZ_ABLATE=L015 "$BLITZC" good.blz on.c > /dev/null 2> err || fail "a plain compile under a switch stops" "$(cat err)"
{ [ "$(grep -c 'note: switch:' err)" = 1 ] && cmp -s out.c on.c; } || fail "a plain compile under a switch does not say it once, or emits other C" "$(cat err)"
printf 'test "one"\n    assertEq(1, 1)?\nend\n' > one.blz
BLITZ_ABLATE=L015 "$REPO/blitz.sh" test one.blz > out 2>&1 || fail "\`test\` of a file under a switch stops" "$(cat out)"
grep -q 'note: switch: BLITZ_ABLATE=L015' out || fail "\`test\` of a file under a switch does not say it" "$(cat out)"

# 4. A value that means nothing.
while IFS='|' read -r value named; do
    said="$(BLITZ_ABLATE="$value" "$BLITZC" good.blz x.c 2>&1)" && fail "BLITZ_ABLATE='$value' is taken" "$said"
    grep -qF "E_ENV_SWITCH: BLITZ_ABLATE names '$named'" <<< "$said" || fail "BLITZ_ABLATE='$value' is not refused by the name '$named'" "$said"
done <<'T'
L15|L15
L015, L018| L018
L015,|
l015|l015
L015,quiet|quiet
T
said="$(BLITZ_LC_MODEL_SELFTEST=varient "$BLITZC" good.blz x.c 2>&1)" && fail "a fault that nobody can plant is taken" "$said"
grep -qF "BLITZ_LC_MODEL_SELFTEST is 'varient'" <<< "$said" || fail "a fault that nobody can plant is not named" "$said"

# 6. The commands about a checkout, in a tree with no source: one that did not refuse would fail otherwise, and at once.
T="$TMP/tree"; mkdir -p "$T/build" "$T/test"; cp -r "$REPO/tools" "$T/"; cp "$REPO/blitz.sh" "$T/"
export GIT_CEILING_DIRECTORIES="$TMP"
tree() { (cd "$T" && unset BLITZ_HOME && timeout 60 ./blitz.sh "$@") 2>&1; }
for c in rebuild check recover rosetta regen test; do
    for sw in BLITZ_ABLATE=L015 BLITZ_LC_MODEL_SELFTEST=untyped BLITZ_STD_MISS=String_count; do
        said="$(export "$sw"; tree "$c")" && fail "\`blz $c\` under $sw goes on" "$said"
        { grep -qF "E_ENV_SWITCH: $sw" <<< "$said" && [ "$(wc -l <<< "$said")" = 1 ]; } || fail "\`blz $c\` under $sw does not refuse at once" "$said"
    done
    said="$(BLITZ_ABLATE=quiet,L015 tree "$c")"
    ! grep -q "E_ENV_SWITCH" <<< "$said" || fail "\`blz $c\` refuses our own harness" "$said"
done
for c in rebuild check recover; do
    for v in BLITZ_TEST_ONLY BLITZ_TEST_LIST BLITZ_ABLATE_PLAN BLITZ_SUITE_COMPILER; do
        said="$(export "$v=$TMP/one"; tree "$c")" && fail "\`blz $c\` goes on with $v left in the shell" "$said"
        { grep -qF "E_ENV_SWITCH: $v=" <<< "$said" && [ "$(wc -l <<< "$said")" = 1 ]; } || fail "\`blz $c\` with $v left in the shell does not refuse at once" "$said"
    done
done
# A test that a variable picked out of the suite.
cp -r "$REPO/lib" "$REPO/std" "$T/"; mkdir -p "$T/src"; cp "$BLITZC" "$T/build/blitzc"
[ ! -x "$REPO/build/blz_run" ] || cp "$REPO/build/blz_run" "$T/build/blz_run"
printf 'fn main()\nend\n' > "$T/src/main.blz"
cp one.blz "$T/test/test_one.blz"; cp one.blz "$T/test/test_two.blz"; echo test_one.blz > only
said="$(BLITZ_TEST_ONLY="$TMP/only" BLITZ_TEST_JOBS=1 tree test)" || fail "a picked test does not pass" "$said"
{ grep -q "1 picked test(s) passed" <<< "$said" && ! grep -q "All tests passed" <<< "$said"; } || fail "one picked test of two reads as the suite" "$(tail -4 <<< "$said")"
said="$(BLITZ_TEST_JOBS=1 tree test)" || fail "the two tests do not pass" "$said"
grep -q "All tests passed" <<< "$said" || fail "a whole suite does not say so" "$(tail -4 <<< "$said")"

# 7. The widened reading of `unkept(...)`, which only the compiler's own source is checked under:
# a tree whose src/main.blz is a small program is that, as the compiler reads it.
: > "$T/src/lc_unkept.blz"; cp good.blz "$T/src/main.blz"
wide() { (cd "$T" && unset BLITZ_HOME && BLITZ_UNKEPT_HANDLES=1 "$BLITZC" "$@") 2> err; }
V="$(wide verify src/main.blz --json)" || fail "the widened reading is refused" "$V$(cat err)"
jq -e '(.certificate.guarantees | any(contains("listed under not_checked"))) and (.certificate.not_checked | any(contains("BLITZ_UNKEPT_HANDLES")))' <<< "$V" > /dev/null \
    || fail "\`verify --json\` points at a line of not_checked that is not there" "$(jq -c '.certificate | {guarantees, not_checked}' <<< "$V")"
[ "$(wide cert src/main.blz | jq -r '.not_checked[] | select(contains("BLITZ_UNKEPT_HANDLES"))')" = "$(jq -r '.certificate.not_checked[] | select(contains("BLITZ_UNKEPT_HANDLES"))' <<< "$V")" ] \
    || fail "\`cert\` and \`verify --json\` name the reading in two ways"
D="$(wide doc src/main.blz)" || fail "no document under the widened reading" "$(cat err)"
grep -q '^> Not checked: .*BLITZ_UNKEPT_HANDLES' <<< "$D" || fail "a document says nothing of the reading its certificate was reached under" "$(head -16 <<< "$D")"

if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed"; exit 1; fi
echo "switches: ${#COMMANDS[@]} commands refuse under one and change no byte under a quiet one, verify gives no verdict, run says it once, a checkout's gates refuse — ok"
