#!/usr/bin/env bash
# A call-site row's identity is its caller, its callee, the clause and the
# call's ORDINAL among the caller's calls of that callee — never its line. The
# line is shown (`verify --json`), and moves with every edit above the call; the
# identity does not, so `blz cert diff` keys a row on the identity.
#
# Pinned both ways:
#   - an edit above the calls (a function added before the caller, statements
#     added before each call) moves every line and keeps every identity: the
#     certificate's call_sites rows are byte-identical and `cert diff` reports
#     no call added, removed or lowered;
#   - two calls of one callee trading statuses — the proven one now a runtime
#     check, the runtime one now proven — is `obligation_lowered` for the call
#     whose proof was lost, which the per-caller counts this replaced could not
#     see (1 of 2 proven before and after);
#   - a certificate whose rows carry no ordinal (written before them) is still
#     compared by those counts.
#
# Needs the api_test shape: the subject is the certificate and its diff.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_contract_site_identity.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
export BLITZ_HOME="$REPO"
unset BLITZ_VERIFY_STRICT
fail() { echo "FAIL: $*"; exit 1; }
command -v jq > /dev/null || fail "jq is required"

mkdir a b c
cat > a/main.blz <<'BLZ'
fn need(x: i64)
    require x > 0
end

fn twice(k: i64)
    need(1)
    need(k)
end

fn main()
    twice(3)
end
BLZ
# The same program, edited above each call.
cat > b/main.blz <<'BLZ'
fn need(x: i64)
    require x > 0
end

fn helper(z: i64) -> i64
    return z + 1
end

fn twice(k: i64)
    println(helper(k))

    println(k)
    need(1)
    println(0)
    need(k)
end

fn main()
    twice(3)
end
BLZ
# The two calls trade statuses: the first is now a runtime check, the second proven.
cat > c/main.blz <<'BLZ'
fn need(x: i64)
    require x > 0
end

fn twice(k: i64)
    need(k)
    need(1)
end

fn main()
    twice(3)
end
BLZ
# One file name, three versions of it: what the rows compare is the edit.
for f in a b c; do
    (cd $f && "$BLITZC" cert main.blz) > $f.json 2> $f.err || fail "$f/main.blz must certify: $(cat $f.err)"
done
rows() { jq -c '[.call_sites[] | select(.caller == "twice")]' "$1"; }
A=$(rows a.json); B=$(rows b.json)
[ "$A" = "$B" ] || fail "an edit above the calls changed their rows:
$A
$B"
grep -qF '"ordinal":1' <<< "$A" && grep -qF '"ordinal":2' <<< "$A" || fail "each call carries its ordinal: $A"
grep -qF '"line"' <<< "$A" && fail "a certificate row carries no line: $A"

# `verify --json` shows the line, which moved, beside the identity, which did not.
verify_json() { (cd "$1" && "$BLITZC" verify --json main.blz 2>/dev/null) \
    | jq -c '[.certificate.call_sites[] | select(.caller == "twice") | [.ordinal, .line, .status]]'; }
LA=$(verify_json a); LB=$(verify_json b)
[ "$LA" = '[[1,6,"proven"],[2,7,"runtime"]]' ] || fail "a/main.blz verify --json rows: $LA"
[ "$LB" = '[[1,13,"proven"],[2,15,"runtime"]]' ] || fail "b/main.blz verify --json rows: $LB"

"$BLITZC" cert diff a.json b.json > ab.out 2>&1 || fail "an edit above the calls is no decrease: $(cat ab.out)"
grep -qE 'call_site_(added|removed)|obligation_' ab.out && fail "an edit above the calls compares no call: $(cat ab.out)"

"$BLITZC" cert diff a.json c.json > ac.out 2>&1 && fail "a call whose proof was lost is a decrease: $(cat ac.out)"
grep -qF 'obligation_lowered' ac.out || fail "the lost proof is obligation_lowered: $(cat ac.out)"
grep -qF 'call 1: proven -> runtime' ac.out || fail "it names the call by its ordinal: $(cat ac.out)"
grep -qF 'obligation_raised' ac.out || fail "the call made proven is information: $(cat ac.out)"

# A certificate whose rows carry no ordinal is compared by the counts, which
# cannot see a trade (1 of 2 proven before and after).
jq 'del(.call_sites[].ordinal)' a.json > a0.json
jq 'del(.call_sites[].ordinal)' c.json > c0.json
"$BLITZC" cert diff a0.json c0.json > ac0.out 2>&1 || fail "rows without an ordinal compare by count: $(cat ac0.out)"

echo "PASS: api_test_contract_site_identity"
exit 0
