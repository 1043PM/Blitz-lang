#!/usr/bin/env bash
# V004's verdict on a composition, one per shape the product exploration
# (Verifier_explore_lazy) and its evaluator (Verifier_eval_invariant) decide:
#
#   a violation reached only through a transition declared with parameters
#     (`on freeze(a: *Account): Active -> Frozen ... end`), with its
#     counter-example — the shortest event path from the initial joint state;
#   the same composition with guards on those edges, which close every path
#     into the violation: a pass;
#   three machines, where the first and the last must both move: the joint
#     state is packed per machine, so a wrong radix reads another state;
#   `or` in an invariant: violated only where both sides are false;
#   each composition the evaluator cannot judge — an invariant or a guard it
#     cannot interpret, a guard naming no parameter, no state, or no
#     transition, a member with no states or past the 100-state cap — is a
#     V004 error at the line that says so, never a pass;
#   a guarded event fired outside any composition value: the V004-BYPASS
#     notice, which fails nothing;
#   a guarded event fired in a generic body: its refusal is must-use in the
#     instances whose owner is the composition, and in no other.
#
# A counter-example is the evidence the verdict rests on: a trace that does not
# lead from the initial state to the violating one, step by step, is a wrong
# answer even when the code is right.
# EVIDENCE(arch-verifier): the verdicts of a compose invariant, V004
# EVIDENCE(src-verifier): the verdicts of a compose invariant, V004
# EVIDENCE(tour-compose-trace): a V004 carries the shortest event path to the violation
# EVIDENCE(readme-machine-path): a V004 carries the shortest event path to the violation
# EVIDENCE(readme-compose-guard): the path of a V004 leads from the initial state to the violating one
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:?usage: api_test_compose_verdicts.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
export BLITZ_HOME="$REPO"
unset BLITZ_VERIFY_STRICT
fail() { echo "FAIL: $*"; exit 1; }

cat > comp.blz <<'BLZ'
struct Account
    balance: i64
end

machine Bank
    state Active
    state Frozen
    state Closed terminal
    on freeze(account: *Account): Active -> Frozen
        require account.balance >= 0
    end
    on thaw(account: *Account): Frozen -> Active
        require account.balance >= 0
    end
    on close: Active -> Closed
end

machine Audit
    state Idle
    state Running
    state Done terminal
    on start: Idle -> Running
    on stop: Running -> Idle
    on finish: Idle -> Done
end

machine Alarm
    state Quiet
    state Ringing
    state Off terminal
    on ring: Quiet -> Ringing
    on hush: Ringing -> Quiet
    on disarm: Quiet -> Off
end

compose Books(bank: Bank, audit: Audit)
    invariant: not (bank.Frozen and audit.Running)
end

compose GuardedBooks(bank: Bank, audit: Audit)
    invariant: not (bank.Frozen and audit.Running)
    on freeze: bank.Active -> bank.Frozen when audit.Idle
    on start: audit.Idle -> audit.Running when bank.Active
end

compose Trio(bank: Bank, audit: Audit, alarm: Alarm)
    invariant: not (bank.Frozen and alarm.Ringing)
end

compose Either(bank: Bank, audit: Audit)
    invariant: bank.Active or audit.Idle
end

compose BadInvariant(bank: Bank, audit: Audit)
    invariant: bank.Active == audit.Idle
end

compose BadGuard(bank: Bank, audit: Audit)
    invariant: not (bank.Frozen and audit.Running)
    on start: audit.Idle -> audit.Running when bank.Active == true
end

compose GuardEdge(bank: Bank, audit: Audit)
    invariant: not (bank.Frozen and audit.Running)
    on start: audit.Running -> audit.Idle when bank.Active
end

fn main()
end
BLZ

JOUT=$("$BLITZC" verify comp.blz --json 2>/dev/null) && fail "comp.blz must fail verification"
# err <compose-name-fragment> <line> <message>: exactly one V004 error carries
# that message, at that line.
err() {
    jq -e --argjson l "$2" --arg m "$3" '[.errors[] | select(.code == "V004" and .message == $m and .line == $l)] | length == 1' \
        <<< "$JOUT" > /dev/null || fail "$1: no V004 at line $2 reading: $3
--- errors ---
$(jq -c '.errors[] | {line, message}' <<< "$JOUT")"
}
err Books 37 "V004: Invariant violated in composition 'Books'; counter-example: (Active,Idle) --freeze--> (Frozen,Idle) --start--> (Frozen,Running)"
err Trio 47 "V004: Invariant violated in composition 'Trio'; counter-example: (Active,Idle,Quiet) --freeze--> (Frozen,Idle,Quiet) --ring--> (Frozen,Idle,Ringing)"
err Either 51 "V004: Invariant violated in composition 'Either'; counter-example: (Active,Idle) --freeze--> (Frozen,Idle) --start--> (Frozen,Running)"
err BadInvariant 55 "V004: compose 'BadInvariant': unsupported invariant expression (Phase 54 evaluator: only \`not\`/\`and\`/\`or\`/member-access are supported)"
err BadGuard 60 "V004: compose 'BadGuard': unsupported expression in compose guard (Phase 55 evaluator: only \`not\`/\`and\`/\`or\`/member-access are supported)"
err GuardEdge 65 "V004: compose 'GuardEdge': compose guard 'start' does not match any transition in machine 'audit'"
# EVIDENCE(machines-v004): violations with their traces, and each composition it cannot judge, are V004
jq -e '[.errors[] | select(.code == "V004")] | length == 6' <<< "$JOUT" > /dev/null || fail "expected exactly 6 V004 errors: $JOUT"
# The guarded composition is the one that passes, and its guards pruned edges.
jq -e '[.verification.compositions[] | select(.name == "GuardedBooks")][0] | .result == "pass" and .guards_applied > 0' \
    <<< "$JOUT" > /dev/null || fail "GuardedBooks must pass with its guards applied: $(jq -c '.verification.compositions' <<< "$JOUT")"
jq -e '[.verification.compositions[] | select(.result == "pass")] | length == 1' <<< "$JOUT" > /dev/null \
    || fail "only GuardedBooks passes: $(jq -c '.verification.compositions' <<< "$JOUT")"

# A member and a state that are none are told by the typechecker, so nothing is
# explored: a guard on either would prune nothing, or everything.
{
    sed -n '/^struct Account/,/^compose Books/p' comp.blz | sed '$d'
    cat <<'BLZ'
compose GuardParam(bank: Bank, audit: Audit)
    invariant: not (bank.Frozen and audit.Running)
    on start: auditor.Idle -> auditor.Running when bank.Active
end

compose GuardState(bank: Bank, audit: Audit)
    invariant: not (bank.Frozen and audit.Running)
    on start: audit.Idle -> audit.Busy when bank.Active
end

fn main()
end
BLZ
} > names.blz
OUT3=$("$BLITZC" verify names.blz 2>&1) && fail "names.blz must be refused: $OUT3"
grep -qF "E_UNKNOWN_MEMBER: compose 'GuardParam' has no machine 'auditor'." <<< "$OUT3" || fail "a guard's member that is none is not reported: $OUT3"
grep -qF "E_UNKNOWN_MEMBER: machine 'Audit' has no state 'Busy'." <<< "$OUT3" || fail "a guard's state that is none is not reported: $OUT3"
grep -q "V004" <<< "$OUT3" && fail "a composition with a name that is none was explored: $OUT3"

# A member with no states, and one past the 100-state cap: nothing to explore,
# or more than the packed encoding takes — an error naming the member.
{
    echo 'machine Empty'
    echo 'end'
    echo
    echo 'machine Big'
    for i in $(seq 0 100); do echo "    state S$i"; done
    echo '    state End terminal'
    for i in $(seq 0 99); do echo "    on n$i: S$i -> S$((i + 1))"; done
    echo '    on fin: S100 -> End'
    echo 'end'
    echo
    echo 'machine Small'
    echo '    state X'
    echo '    state Y terminal'
    echo '    on go: X -> Y'
    echo 'end'
    echo
    echo 'compose Hollow(e: Empty, s: Small)'
    echo '    invariant: not s.Y'
    echo 'end'
    echo
    echo 'compose Wide(b: Big, s: Small)'
    echo '    invariant: not (b.S3 and s.Y)'
    echo 'end'
    echo
    echo 'fn main()'
    echo 'end'
} > members.blz
OUT2=$("$BLITZC" verify members.blz 2>&1) && fail "members.blz must fail verification: $OUT2"
grep -qxF "V004: compose 'Hollow': compose member 'e' has no states" <<< "$OUT2" || fail "a member with no states is not reported: $OUT2"
grep -qxF "V004: compose 'Wide': compose member 'b' exceeds 100-state Phase 54 cap" <<< "$OUT2" || fail "a member past the cap is not reported: $OUT2"
grep -q "^OK:" <<< "$OUT2" && fail "a composition that was not explored printed the OK verdict: $OUT2"

# V004-BYPASS: in a file that declares a composition, an event it guards fired
# on a machine no composition value holds is a notice naming the guard it skips
# — not an error: the verdict is still OK and `run` still runs the program.
# The same event fired through a composition value is no notice.
cat > bypass.blz <<'BLZ'
machine Door
    state Closed
    state Open
    state Off terminal
    on open: Closed -> Open
    on shutdown: Closed | Open -> Off
end

machine Lock
    state Locked
    state Unlocked
    state Off terminal
    on unlock: Locked -> Unlocked
    on shutdown: Locked | Unlocked -> Off
end

compose DoorLock(door: Door, lock: Lock)
    invariant not (door.Open and lock.Locked)
    on open: door.Closed -> door.Open when lock.Unlocked
end

fn main()
    mut door = Door { state: Door.Closed }
    door.open()?
    mut dl = DoorLock { door: Door { state: Door.Closed }, lock: Lock { state: Lock.Locked } }
    dl.lock.unlock()?
    dl.door.open()?
    println(door.state == Door.Open and dl.door.state == Door.Open)
    const s = door.state
    println(s)
end
BLZ
OUT3=$("$BLITZC" verify bypass.blz 2>&1) || fail "a bypass notice must not fail verification: $OUT3"
# EVIDENCE(machines-v004-bypass): a guarded event fired outside a composition value is a notice that fails nothing
[ "$(grep -c '^V004-BYPASS: warning: ' <<< "$OUT3")" -eq 1 ] || fail "expected exactly one V004-BYPASS notice: $OUT3"
# EVIDENCE(machines-bypass-notice): the notice names the guard; verify still says OK and the build goes on
grep -qF 'V004-BYPASS: warning: `door.open()` at bypass.blz:24 fires Door.open on a machine no composition holds, so the `when lock.Unlocked` guard of `compose DoorLock` does not apply to it' <<< "$OUT3" \
    || fail "the notice does not name the call, its line and the guard it skips: $OUT3"
grep -q "^OK: bypass.blz verified" <<< "$OUT3" || fail "the verdict is not OK: $OUT3"
"$BLITZC" bypass.blz bypass.c > bypass.log 2>&1 || fail "a bypass notice must not stop the build: $(cat bypass.log)"
grep -q '^V004-BYPASS: warning: ' bypass.log || fail "the build does not report the notice: $(cat bypass.log)"
# The free machine keeps its own semantics: it opens with no guard, and a state prints its name.
gcc $BLZ_CSEM -I "$REPO/lib" bypass.c -o bypass -lm -w || fail "gcc rejected the bypass program"
# EVIDENCE(machines-free-machine): the machine outside the composition keeps its own events, and the notice says the proof says nothing about it
# EVIDENCE(machines-state-type): a state printed with println is its name
[ "$(./bypass)" = "$(printf 'true\nOpen')" ] || fail "the free machine did not open: $(./bypass)"

# In a generic body the composition is the owner's type in the instance: the same call
# is guarded on a Gate, and drops no Error on a struct of the program's that has a
# machine in the same place. Every way to hand the refusal on or drop it, in one
# template and through a second, for a `T` that is Gate and one that is `*Gate`.
gate() { # gate <file> <return type> <body> <T> <T's parameter> <1|2 templates> <how main uses it>
    local own="${4#\*}" made="shut_all" more=""
    if [ "$6" = 2 ]; then
        made="outer"
        more="generic fn outer<T>(x: $5)
    shut_all<T>(x)?
end"
    fi
    cat > "$1" <<BLZ
machine Door
    state Open
    state Off terminal
    on shut: Open | Off -> Off
end
machine Lock
    state Locked
    state Free terminal
    on open: Locked | Free -> Free
end
compose Gate(door: Door, lock: Lock)
    invariant not (door.Off and lock.Locked)
    on shut: door.Open -> door.Off when lock.Free
end
struct Loose
    door: Door
    lock: Lock
end
generic fn shut_all<T>(x: $5)$2
    $3
end
$more
fn main()
    mut g = $own { door: Door { state: Door.Open }, lock: Lock { state: Lock.Locked } }
    $7$made<$4>(&g)
    println(g.door.state == Door.Off)
end
BLZ
}
while IFS='|' read -r ret body why; do
    for t in 'Gate|*T' '*Gate|T'; do
        for depth in 1 2; do
            gate fired.blz "$ret" "$body" "${t%|*}" "${t#*|}" "$depth" ""
            OUT4=$("$BLITZC" run fired.blz fired.c 2>&1) && fail "\`$body\` for T = ${t%|*}, $depth deep: the guard's refusal is dropped in silence"
            grep -qF "$why" <<< "$OUT4" || fail "\`$body\` for T = ${t%|*}, $depth deep: expected \`$why\`: $OUT4"
            [ "$(grep -c 'E_UNUSED_RESULT' <<< "$OUT4")" -eq 1 ] || fail "\`$body\` for T = ${t%|*}, $depth deep: one mistake, more than one report: $OUT4"
            gate loose.blz "$ret" "$body" "$(sed 's/Gate/Loose/' <<< "${t%|*}")" "${t#*|}" "$depth" ""
            OUT4=$("$BLITZC" run loose.blz loose.c 2>&1) || fail "\`$body\` on a machine no composition holds, $depth deep, is never refused: $OUT4"
            [ "$(grep -c '^V004-BYPASS: warning: ' <<< "$OUT4")" -eq 1 ] || fail "expected one V004-BYPASS notice for \`$body\` on a Loose: $OUT4"
        done
    done
done <<'FORMS'
|x.door.shut()|it returns an Error when the `when lock.Free` guard of composition `Gate` at fired.blz:13 is false
|defer x.door.shut()|it returns an Error when the `when lock.Free` guard of composition `Gate` at fired.blz:13 is false
|x.door.shut()?|an event at fired.blz:20
|defer x.door.shut()?|an event at fired.blz:20
 -> Result<void>|return x.door.shut()|an event at fired.blz:20
FORMS
# (And no notice where every instance fires through the composition.)
gate kept.blz "" "x.door.shut()?" Gate "*T" 2 "_ = "
OUT5=$("$BLITZC" run kept.blz kept.c 2>&1) || fail "a guarded event in a template, its Error kept: $OUT5"
grep -q 'V004-BYPASS' <<< "$OUT5" && fail "an event fired through a composition in every instance is no bypass: $OUT5"
# (Nor where another instance fires an event of that name of a machine that is in no
# composition: `Flap.shut` has no guard, and `Door.shut` was fired through its own. A
# third instance whose Door no composition holds is one.)
sed -e 's/^fn main()$/machine Flap\n    state Up\n    state Down terminal\n    on shut: Up | Down -> Down\nend\nstruct Hatch\n    door: Flap\nend\n&/' \
    -e 's/^    println(.*/    mut h = Hatch { door: Flap { state: Flap.Up } }\n    _ = outer<Hatch>(\&h)\n    THIRD\n&/' kept.blz > two.blz
sed 's/THIRD//' two.blz > flap.blz
OUT5=$("$BLITZC" run flap.blz flap.c 2>&1) || fail "one template on a guarded event and on another machine's: $OUT5"
grep -q 'V004-BYPASS' <<< "$OUT5" && fail "another machine's event is taken for a bypass of the guarded one: $OUT5"
sed 's/THIRD/mut l = Loose { door: Door { state: Door.Open }, lock: Lock { state: Lock.Locked } }\n    _ = outer<Loose>(\&l)/' two.blz > third.blz
OUT5=$("$BLITZC" run third.blz third.c 2>&1) || fail "three instances of one template: $OUT5"
[ "$(grep -c '^V004-BYPASS: warning: ' <<< "$OUT5")" -eq 1 ] || fail "expected one V004-BYPASS notice, for the Door that no composition holds: $OUT5"

echo "PASS: api_test_compose_verdicts"
exit 0
