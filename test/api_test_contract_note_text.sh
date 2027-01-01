#!/usr/bin/env bash
# A verifier note (C001/C002) names its clause by the SAME text the certificate
# records for it — the predicate as written, rendered by ContractVerifier_expr_str.
#
# The notes used to take the condition node's own lexeme, which for a
# comparison is only the root operator: `ensure result > 0` printed as
# `ensure >`, and the two requires of `open` below printed one identical line
# twice. `blz doc`, `graph query contracts` and a violation report already
# rendered the full predicate, so the toolchain described one clause two ways.
#
# The assertion is the rule, not a list of lines: for every clause the
# certificate records with a verdict (proven/runtime/vacuous), a note exists
# whose predicate is the certificate's predicate, verbatim, and no two notes
# are equal. The fixture puts several clauses on one root operator in each
# position a note is written from — a function ensure (proven, runtime, and
# one the linear engine cannot model), a struct invariant, a transition
# require and a transition ensure — and nests parentheses the renderer must
# restore. The second transition require is `> 5`, not a bound `n > 0` already
# holds: `(n + 1) * 2 > 3` is a whole multiple of it, which the engine proves
# (CV_scaled_proves), so it would be a second vacuous clause. One clause is vacuous on purpose (`n - (n - 1) > 0` holds for every
# n): its E_CONTRACT_VACUOUS report names the clause the same way, and `blz
# verify` fails on it, which is the command this fixture is run under.
set -uo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="${1:?usage: api_test_contract_note_text.sh <blitzc>}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/c.blz" <<'EOF'
struct Acct
    balance: i64
    limit: i64
    invariant balance >= 0
    invariant limit >= balance
end

machine Door
    state Closed
    state Open
    state Off terminal
    on open(n: i64): Closed -> Open
        require n > 0
        require (n + 1) * 2 > 5
        ensure n > 1
        ensure n - (n - 1) > 0
    end
    on close: Open -> Closed
    on shutdown: Closed | Open -> Off
end

fn step(n: i64) -> Result<i64>
    require n > 0
    ensure n > 1
    ensure result > 0
    ensure result > n
    ensure true or result >= 0
    n = n + 1
    return Ok(n)
end

fn main()
    println(step(3) ?? 0)
end
EOF

if OUT=$("$BLITZC" verify "$TMP/c.blz" 2>&1); then fail "verify must fail on the vacuous clause: $OUT"; fi
# The clauses' own notes; a call site's (`require … of 'f' at f(x) in 'g'`,
# test/api_test_contract_call_sites.sh) names a call, not a clause.
NOTES=$(printf '%s\n' "$OUT" | grep -E '^(C00[12]|E_CONTRACT_VACUOUS): ' | grep -vE "^C00[12]: [A-Za-z ]+: require .* of '[^']+' at .* in '[^']+'")
[ -n "$NOTES" ] || fail "no C001/C002/E_CONTRACT_VACUOUS notes at all: $OUT"

# No two notes may be the same line: each names a different clause.
DUPS=$(printf '%s\n' "$NOTES" | sort | uniq -d)
[ -z "$DUPS" ] || fail "two clauses produced the same note: $DUPS"

# Every clause with a verdict has the note that names its certificate predicate.
# decl (certificate key) | note site phrase
checked=0
for pair in "Acct|in struct 'Acct'" "Door.open|in transition 'open' of machine 'Door'" "step|in 'step'"; do
    decl="${pair%%|*}"; site="${pair#*|}"
    CERT=$("$BLITZC" graph query "$TMP/c.blz" contracts "$decl") || fail "graph query contracts $decl failed: $CERT"
    while IFS=$'\t' read -r kind pred status; do
        case "$status" in
            proven)  want="C001: Proven: $kind $pred $site [symbolic]" ;;
            runtime) want="C002: Runtime check: $kind $pred $site" ;;
            vacuous) want="E_CONTRACT_VACUOUS: $kind $pred $site can never fail: " ;;
            *)       continue ;;   # caller_enforced: recorded, no note
        esac
        # A note is the whole line; a vacuous report goes on to say why.
        grep -qF -- "$want" <<< "$NOTES" \
            || fail "no note names $decl's $kind as the certificate does: want [$want] in
$NOTES"
        checked=$((checked + 1))
    done < <(jq -r '.contracts[] | [.clause, .predicate, .status] | @tsv' <<< "$CERT")
done

# The fixture has 2 invariants + 2 transition requires + 2 transition ensures
# + 4 function ensures; fewer means the certificate lost a clause and the loop
# above checked less than it claims. One of the ten is the vacuous clause.
[ "$checked" -eq 10 ] || fail "expected 10 clauses with a verdict, checked $checked"
[ "$(printf '%s\n' "$NOTES" | wc -l)" -eq 10 ] || fail "expected 10 notes: $NOTES"
[ "$(printf '%s\n' "$NOTES" | grep -c '^E_CONTRACT_VACUOUS: ')" -eq 1 ] || fail "expected exactly one vacuous clause: $NOTES"
exit 0
