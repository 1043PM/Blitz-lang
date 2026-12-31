#!/usr/bin/env bash
# End-to-end test for `blitzc graph query`.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# Runs from the repo root, so `std/...` imports resolve CWD-relative.
#
# WHY THIS FILE EXISTS
#   `graph query` shipped with ZERO automated coverage: nothing verified its
#   five verbs, its semantic-id stripping, or any of its JSON shapes — the only
#   thing gating src/graph_query.blz was that `rebuild` compiled it. Adding the
#   `body` verb without also closing that gap would have doubled an untested
#   surface. So this covers the new verb AND the five that were already there.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

export BLITZC="$1"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_graph_query_test.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

APP="$DIR/app.blz"
cat > "$APP" <<'EOF'

enum Failure
    InsufficientFunds
end

@doc(
    purpose: "Withdraw amount cents; fail without mutation if it would overdraw."
    why: "Result, not clamp-to-zero — a silent clamp hides a caller bug. @require"
)
fn withdraw(balance: i64, amount: i64) -> Result<i64>
    require amount > 0
    if amount > balance
        return Error(Failure.InsufficientFunds, "insufficient funds")
    end
    return Ok(balance - amount)
end

fn helper(n: i64) -> i64
    return n + 1
end

fn main()
    const r = withdraw(100, 40)
    if r.ok println(r.value) end
    println(helper(1))
end
EOF

fail() { echo "FAIL: $1"; exit 1; }

# ── 1. body: the new verb returns the decl's own source, span included ──
BODY=$("$BLITZC" graph query "$APP" body withdraw)
grep -q '"id":"fn:withdraw"' <<< "$BODY"  || fail "body missing id"
grep -q '"line":' <<< "$BODY"              || fail "body missing line"
grep -q '"end_line":' <<< "$BODY"          || fail "body missing end_line"
grep -q '"body":\[' <<< "$BODY"           || fail "body missing body array"
# The span must cover the WHOLE declaration, @doc through `end`.
grep -q 'fn withdraw' <<< "$BODY"          || fail "body omits the signature"
grep -q 'insufficient funds' <<< "$BODY"   || fail "body omits the middle of the fn"
grep -q 'require amount > 0' <<< "$BODY"   || fail "body omits the contract line"
# and must NOT bleed into the next declaration
grep -q 'fn helper' <<< "$BODY"            && fail "body bled into the next decl"

# 1b. the span is real, not the whole file: line < end_line, and the array is
#     the number of lines that span covers.
python3 - "$APP" <<'PY' || fail "body span/array mismatch"
import json, subprocess, sys
out = subprocess.run([__import__("os").environ["BLITZC"], "graph", "query", sys.argv[1], "body", "withdraw"],
                     capture_output=True, text=True).stdout
d = json.loads(out)
assert d["line"] < d["end_line"], d
assert len(d["body"]) == d["end_line"] - d["line"] + 1, (len(d["body"]), d["line"], d["end_line"])
PY

# 1c. a semantic id round-trips as a query key, same as the other verbs
BODY_ID=$("$BLITZC" graph query "$APP" body "fn:withdraw")
[ "$BODY_ID" = "$BODY" ] || fail "fn:withdraw did not resolve identically to withdraw"

# ── 2. contracts: a certified fact, invisible to any text search ──
#     REGRESSION: `withdraw` here has a `require` and NO `ensure`, which used to
#     report {"contracts": []}. ContractVerifier_check_function skipped the
#     whole function when it had nothing to prove, and the clause RECORDING sat
#     behind that same early return — so the one question this verb exists to
#     answer came back empty for a function whose precondition is in plain
#     sight. Keep an ensure-less function in this fixture.
# EVIDENCE(tour-graph-query): contracts answers about one declaration, with how each clause is held
CON=$("$BLITZC" graph query "$APP" contracts withdraw)
grep -q '"contracts"' <<< "$CON"          || fail "contracts missing key"
grep -q 'amount > 0' <<< "$CON"           || fail "contracts missing the predicate"
grep -q '"clause":"require"' <<< "$CON"  || fail "contracts missing the require clause"
grep -q 'caller_enforced' <<< "$CON"      || fail "contracts missing the status token"

# 2b. and a function WITH an ensure must still be proved, not just recorded.
cat > "$DIR/proved.blz" <<'EOF'
fn bump(n: i64) -> Result<i64>
    require n > 0
    ensure result >= 0
    return Ok(n + 1)
end
EOF
PROVED=$("$BLITZC" graph query "$DIR/proved.blz" contracts bump)
grep -q '"clause":"require"' <<< "$PROVED" || fail "proved: require not recorded"
grep -q '"clause":"ensure"' <<< "$PROVED"  || fail "proved: ensure not recorded"

# ── 3. callers / calls: the blast-radius pair, and they are transposes ──
# EVIDENCE(tour-graph-query): callers names who calls the declaration
CALLERS=$("$BLITZC" graph query "$APP" callers withdraw)
grep -q '"callers"' <<< "$CALLERS"    || fail "callers missing key"
grep -q 'main' <<< "$CALLERS"         || fail "callers missing main"
grep -q 'withdraw' <<< "$CALLERS"     && fail "callers listed the decl itself"

CALLS=$("$BLITZC" graph query "$APP" calls main)
grep -q '"calls"' <<< "$CALLS"        || fail "calls missing key"
grep -q 'withdraw' <<< "$CALLS"       || fail "calls missing withdraw"
grep -q 'helper' <<< "$CALLS"         || fail "calls missing helper"

# ── 4. effects ──
EFF=$("$BLITZC" graph query "$APP" effects helper)
grep -q '"effects"' <<< "$EFF"        || fail "effects missing key"

# ── 5. decl: the union view ──
DECL=$("$BLITZC" graph query "$APP" decl withdraw)
grep -q '"kind":"fn"' <<< "$DECL"    || fail "decl missing kind"
grep -q '"purpose"' <<< "$DECL"       || fail "decl missing @doc purpose"
grep -q 'overdraw' <<< "$DECL"        || fail "decl did not project the @doc text"
grep -q '"contracts"' <<< "$DECL"     || fail "decl missing contracts"
grep -q '"callers"' <<< "$DECL"       || fail "decl missing callers"

# ── 6. refusals: a wrong verb and a missing name are diagnostics ──
set +e
BADVERB=$("$BLITZC" graph query "$APP" nosuchverb withdraw 2>&1); BADVERB_RC=$?
NONAME=$("$BLITZC" graph query "$APP" body no_such_function 2>&1); NONAME_RC=$?
set -e
[ "$BADVERB_RC" -ne 0 ]                        || fail "unknown verb exited 0"
grep -q 'unknown verb' <<< "$BADVERB"       || fail "unknown verb without a diagnostic"
grep -q 'body' <<< "$BADVERB"               || fail "unknown-verb message does not list body"
[ "$NONAME_RC" -ne 0 ]                         || fail "missing decl exited 0"
grep -q 'not found' <<< "$NONAME"           || fail "missing decl without a diagnostic"

# ── 7. a prefix is an id's only when it is a kind `graph dump` emits ──
#     A `test` block's name is free text and often holds a colon. The name
#     argument used to be cut at its LAST colon so that `fn:withdraw` would
#     resolve, which made every such test unqueryable by every verb.
cat > "$DIR/ids.blz" <<'EOF'
fn withdraw(n: i64) -> i64
    return n - 1
end

struct Acct
    balance: i64
end

machine Door
    state Open
    state Shut terminal
    on close: Open -> Shut
end

test "empty cache: lookup returns -1"
    assertEq(withdraw(1), 0)?
end
EOF
TNAME='empty cache: lookup returns -1'
G_BARE=$("$BLITZC" graph query "$DIR/ids.blz" grant "$TNAME") \
    || fail "grant on a test whose name holds ': ' failed: $G_BARE"
grep -qF "\"entry\":\"$TNAME\"" <<< "$G_BARE" || fail "grant did not answer for the whole test name: $G_BARE"
G_ID=$("$BLITZC" graph query "$DIR/ids.blz" grant "test:$TNAME") || fail "grant on test:<name> failed: $G_ID"
[ "$G_ID" = "$G_BARE" ] || fail "test:<name> did not resolve identically to the bare test name"
E_ID=$("$BLITZC" graph query "$DIR/ids.blz" effects "fn:withdraw")
grep -q '"effects":"pure"' <<< "$E_ID" || fail "effects on fn:withdraw did not resolve: $E_ID"
# A colon after text that is no kind is part of the name, not a prefix: no
# entry has that name, which `effects` says as every verb does.
set +e
E_NOKIND=$("$BLITZC" graph query "$DIR/ids.blz" effects "x:withdraw" 2>&1); E_NOKIND_RC=$?
set -e
[ "$E_NOKIND_RC" -ne 0 ] || fail "effects on x:withdraw resolved withdraw: $E_NOKIND"
grep -qF "'x:withdraw' not found" <<< "$E_NOKIND" || fail "x:withdraw was stripped to withdraw: $E_NOKIND"
set +e
G_NOKIND=$("$BLITZC" graph query "$DIR/ids.blz" grant "x:withdraw" 2>&1); G_NOKIND_RC=$?
set -e
[ "$G_NOKIND_RC" -ne 0 ] || fail "grant on x:withdraw resolved withdraw"
grep -qF "'x:withdraw'" <<< "$G_NOKIND" || fail "grant refusal does not name the argument as written: $G_NOKIND"
# Every id `graph dump` emits round-trips: the id and the bare name give one
# answer, for every verb — the verbs that answer for its kind answer, and every
# other verb refuses, naming the ones that do.
python3 - "$BLITZC" "$DIR/ids.blz" <<'PY' || fail "a graph dump id did not round-trip as a query key"
import json, os, subprocess, sys
blitzc, f = sys.argv[1], sys.argv[2]
q = lambda verb, key: subprocess.run([blitzc, "graph", "query", f, verb, key], capture_output=True, text=True)
dump = json.loads(subprocess.run([blitzc, "graph", "dump", f], capture_output=True, text=True).stdout)
everything = "decl contracts callers calls effects body grant"
answers = {"fn": everything, "test": everything,
           "struct": "decl contracts callers calls body", "machine": "decl contracts callers calls body"}
seen = set()
for d in dump["decls"]:
    verbs = answers.get(d["kind"])
    if verbs is None: continue
    for verb in everything.split():
        by_id, by_name = q(verb, d["id"]), q(verb, d["name"])
        assert by_id.stdout == by_name.stdout, (verb, d["id"], by_id.stdout, by_name.stdout)
        if verb in verbs.split():
            assert by_id.returncode == 0, (verb, d["id"], by_id.stdout)
            if verb in ("decl", "body"):
                assert json.loads(by_id.stdout)["id"] == d["id"], (verb, d["id"], by_id.stdout)
        else:
            assert by_id.returncode != 0, (verb, d["id"], by_id.stdout)
            assert ("the verbs that do: " + verbs) in json.loads(by_id.stdout)["error"], (verb, d["id"], by_id.stdout)
    seen.add(d["kind"])
assert seen == set(answers), seen
PY

# ── 8. the command line is applied in full or refused ──
# Every argument past <file> <verb> <name> is a flag of `graph query` or a
# refusal — for every verb, since the command line is read before the verb is.
for verb in decl contracts callers calls effects body grant; do
    set +e
    R=$("$BLITZC" graph query "$APP" "$verb" main --bogus 2>&1); R_RC=$?
    set -e
    [ "$R_RC" -ne 0 ] || fail "$verb accepted --bogus: $R"
    grep -qF "E_UNKNOWN_FLAG: '--bogus' is not a flag of \`graph query\`" <<< "$R" || fail "$verb --bogus: $R"
    set +e
    R=$("$BLITZC" graph query "$APP" "$verb" main extra 2>&1); R_RC=$?
    set -e
    [ "$R_RC" -ne 0 ] || fail "$verb accepted a fourth positional: $R"
    grep -qF "E_EXTRA_ARG: unexpected argument 'extra'" <<< "$R" || fail "$verb extra: $R"
done
# --target= is applied as `blz doc` applies it: the grant of a wasm32-wasip1
# build names no kernel layer, the native one does.
NATIVE=$("$BLITZC" graph query "$APP" grant main | jq -r '.grant.kernel')
WASM=$("$BLITZC" graph query "$APP" grant main --target=wasm32-wasip1 | jq -r '.grant.kernel')
[ "$NATIVE" != "none" ] || fail "the native grant names no kernel layer: $NATIVE"
[ "$WASM" = "none" ] || fail "--target=wasm32-wasip1 was not applied to the grant: kernel '$WASM'"
DOC_KERNEL=$(cd "$DIR" && "$BLITZC" doc app.blz --target=wasm32-wasip1 | grep -F 'kernel containment')
WASM_LINE=$("$BLITZC" graph query "$APP" grant main --target=wasm32-wasip1 | jq -r '.grant.printed[]' | grep -F 'kernel containment')
grep -qF -- "$WASM_LINE" <<< "$DOC_KERNEL" || fail "graph query and blz doc disagree on the wasm32-wasip1 grant: $WASM_LINE / $DOC_KERNEL"
# …and the flag may stand anywhere, as in every other command.
WASM_FIRST=$("$BLITZC" graph query --target=wasm32-wasip1 "$APP" grant main | jq -r '.grant.kernel')
[ "$WASM_FIRST" = "none" ] || fail "--target= before the file was not applied: '$WASM_FIRST'"
# A name that begins with `-` would read as a flag; its id reaches it.
cat > "$DIR/dash.blz" <<'EOF'
fn neg(n: i64) -> i64
    return 0 - n
end

test "-1 negates to 1"
    assertEq(neg(-1), 1)?
end
EOF
G_DASH=$("$BLITZC" graph query "$DIR/dash.blz" grant "test:-1 negates to 1") || fail "test:-<name> did not resolve: $G_DASH"
grep -qF '"entry":"-1 negates to 1"' <<< "$G_DASH" || fail "test:-<name> answered for the wrong entry: $G_DASH"

# ── 9. a `test` block answers every verb, through the lookup `grant` uses ──
#     `effects` used to answer "unknown" for every test block, and decl, body
#     and calls did not find one: only `grant` resolved a test. Each verb now
#     answers what it means for one — the names here hold a colon and an
#     escaped quote, and one test shares its name with a function.
cat > "$DIR/tests.blz" <<'EOF'
fn helper(n: i64) -> i64
    return n + 1
end

fn probe(arena: *Arena, p: string) -> Result<bool> performs fs
    return File.exists(arena, p)
end

fn shared() -> i64
    return 1
end

generic fn twice<T>(x: T) -> i64
    return helper(1)
end

struct Acct
    balance: i64
end

machine Door
    state Open
    state Shut terminal
    on close(n: i64): Open -> Shut
        require n > 0
    end
end

test "prints"
    println("x")
end

test "cache: hit \"warm\""
    assertEq(helper(1), 2)?
end

test "fs: probes nothing"
    assertFalse(probe(ambient, "no/such/file")?)?
end

test "shared"
    assertEq(shared(), 1)?
    assertEq(twice<i64>(1), 2)?
    mut d = Door { state: Door.Open }
    d.close(1)?
end
EOF
python3 - "$BLITZC" "$DIR/tests.blz" <<'PY' || fail "a verb on a test block did not give the agreed answer"
import json, subprocess, sys
blitzc, f = sys.argv[1], sys.argv[2]
def q(verb, key):
    r = subprocess.run([blitzc, "graph", "query", f, verb, key], capture_output=True, text=True)
    return r.returncode, json.loads(r.stdout)
WARM = 'cache: hit \\"warm\\"'      # the name as the source spells it
# `shared` fires `Door_close` and builds a `Door`: a machine event and a
# machine are callees like a function, as `callers` of each reads them.
calls_of = {"prints": [], WARM: ["helper"], "fs: probes nothing": ["probe"],
            "shared": ["shared", "twice", "Door_close", "Door"]}
effects_seen = set()
for name, wants in calls_of.items():
    tid = "test:" + name
    for verb in "decl contracts callers calls effects body grant".split():
        rc_id, by_id = q(verb, tid)
        assert rc_id == 0, (verb, tid, by_id)
        if name != "shared":   # a bare `shared` is the function
            assert q(verb, name) == (rc_id, by_id), (verb, name)
    _, g = q("grant", tid)
    assert g["grant"]["entry"] == name, g
    grant_effects = g["grant"]["effects"]
    _, e = q("effects", tid)
    assert e["effects"] == grant_effects, (name, e, grant_effects)
    effects_seen.add(e["effects"])
    _, d = q("decl", tid)
    assert d["id"] == tid and d["kind"] == "test", d
    assert d["effects"] == grant_effects, (d, grant_effects)
    assert d["contracts"] == [] and d["callers"] == [], d
    assert [c for c in d["calls"] if isinstance(c, str)] == wants, (name, d["calls"])
    _, c = q("calls", tid)
    assert c["calls"] == d["calls"], (c, d)
    assert q("contracts", tid)[1]["contracts"] == []
    assert q("callers", tid)[1]["callers"] == []
    _, b = q("body", tid)
    assert b["id"] == tid and b["body"][0] == 'test "' + name + '"' and b["body"][-1] == "end", b
    assert len(b["body"]) == b["end_line"] - b["line"] + 1, b
# Non-vacuous: one test performs an effect the others do not.
assert effects_seen == {"pure", "fs"}, effects_seen
# A bare name a function and a test share is the function; the id is the test.
assert q("decl", "shared")[1]["id"] == "fn:shared"
assert q("decl", "test:shared")[1]["id"] == "test:shared"
# callers and calls are transposes, a test block included.
assert "test:" + WARM in q("callers", "helper")[1]["callers"]
assert "test:shared" in q("callers", "shared")[1]["callers"]
# A generic fn is a function: a caller, and called.
assert "twice" in q("callers", "helper")[1]["callers"]
assert q("calls", "twice")[1]["calls"] == ["helper"]
assert "test:shared" in q("callers", "twice")[1]["callers"]
# A machine event answers by either of its names: as called, as declared.
for key in ("Door_close", "Door.close"):
    assert q("callers", key)[1]["callers"] == ["test:shared"], key
    assert [c["predicate"] for c in q("contracts", key)[1]["contracts"]] == ["n > 0"], key
    assert q("effects", key)[1]["effects"] == "pure", key
    rc, r = q("decl", key)
    assert rc != 0 and "the verbs that do: contracts callers effects" in r["error"], (key, r)
# A verb with no meaning for an entry says so, naming the verbs that do.
for verb in ("effects", "grant"):
    rc, r = q(verb, "Acct")
    assert rc != 0 and "the verbs that do: decl contracts callers calls body" in r["error"], (verb, r)
# A name nothing declares is an error for every verb, never an empty answer.
for verb in "decl contracts callers calls effects body grant".split():
    rc, r = q(verb, "nosuch")
    assert rc != 0 and "'nosuch' not found" in r["error"], (verb, r)
PY

# ── 10. the point of the verb: it costs a fraction of reading the file ──
BODY_BYTES=$(printf '%s' "$BODY" | wc -c)
FILE_BYTES=$(wc -c < "$APP")
[ "$BODY_BYTES" -lt "$FILE_BYTES" ] || fail "body returned more bytes than the whole file"

echo "all graph query protocol checks passed"
exit 0
