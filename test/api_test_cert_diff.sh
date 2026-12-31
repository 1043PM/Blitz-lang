#!/usr/bin/env bash
# `blz cert diff old.json new.json` (src/cert_diff.blz, V12 §5, #164)
# reports only the DECREASES between two certificates, as JSON plus the human
# lines, and exits 1 on any. Every decrease kind the file header lists has a
# fixture pair here that must be reported, and every non-decrease (a clause
# added, a status raised, an effect narrowed, a test added, a `wrapping` / `raw`
# / `??` site count) must be information only, exit 0:
#
#   1. identical certificates: no decrease, exit 0, the document's shape
#   2. one fixture pair per decrease kind: clause_removed, clause_changed,
#      status_lowered, test_removed, test_changed, pinned_changed (hash, and
#      status), pinned_unpinned, mutation_dropped, effects_widened,
#      grants_widened (an effect gained, a constraint lost),
#      containment_weakened, guarantee_removed, not_checked_added
#   3. the non-decreases, each information only
#   4. the shapes it reads: a rosetta cert.json, the `verify --json` envelope
#      (with `<effect>_functions` lists), a side with a section missing
#   5. E_CERT_FILE for a side that cannot be read or is not JSON
#   6. `blz cert <file.blz>` itself: the certificate of a real program, and
#      the diff of a program against its weakened self
#   7. a certificate that 0.13.0 wrote loses nothing against this compiler's of
#      the same program: a clause is known by its instance's own name
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# EVIDENCE(tour-cert): `blz cert` prints one JSON document of a program's certificate
# EVIDENCE(contrib-needs): a test of the suite reads JSON with jq
# EVIDENCE(source-needs): a test of the suite runs jq
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:-$REPO/build/blitzc}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
export BLITZ_HOME="$REPO"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_cert_diff_test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
cd "$TMP" || exit 1

# The base certificate every pair starts from.
cat > base.json <<'EOF'
{"tool":"blitz","version":"0.9.0","schema":1,"roots":["main.blz"],
 "guarantees":["All state machines are deadlock-free","No arena lifetime violations detected"],
 "not_checked":["deadlock"],
 "contracts":[
   {"file":"main.blz","fn":"take","clause":"require","predicate":"n > 0","status":"caller_enforced","line":3},
   {"file":"main.blz","fn":"take","clause":"require","predicate":"s.units >= n","status":"caller_enforced","line":4},
   {"file":"main.blz","fn":"take","clause":"ensure","predicate":"s.units >= 0","status":"proven","line":5},
   {"file":"main.blz","fn":"Shelf","clause":"invariant","predicate":"units >= 0","status":"runtime","line":1},
   {"file":"main.blz","fn":"Door.close","clause":"require","predicate":"n > 0","status":"runtime","line":9}],
 "tests":[{"file":"main.blz","name":"take takes","hash":"1111111111111111"},{"file":"main.blz","name":"take refuses","hash":"2222222222222222"}],
 "effects":{"take":"pure","report":"fs","main":"fs,time"},
 "capabilities":{"modules":[{"file":"main.blz","allowed_effects":"fs","constraints":[{"type":"path","pattern":"data/*"},{"type":"host","pattern":"example.org"}]}],"enforcement_status":"verified"},
 "spec_lock":"blitz.spec.lock",
 "pinned":[{"item":"fn:take","hash":"aaaaaaaaaaaaaaaa","status":"ok"},{"item":"test:take takes","hash":"1111111111111111","status":"ok"}],
 "mutation":{"take":0.8,"report":0.5}}
EOF
jq . base.json > /dev/null || fail "the fixture is not JSON"

# run <old> <new> -> stdout document in $DOC, exit code in $RC
run() {
    DOC="$("$BLITZC" cert diff "$1" "$2" 2> err.txt)"; RC=$?
}
# decrease <case> <kind> <item> [<detail substring>]: exactly that decrease kind is reported for the item, exit 1
decrease() {
    local case="$1" kind="$2" item="$3" sub="${4:-}"
    [ "$RC" = 1 ] || fail "$case: exit $RC, expected 1 (a decrease)" "$DOC"
    jq -e --arg k "$kind" --arg i "$item" '.decreases | any(.kind == $k and .item == $i)' <<< "$DOC" > /dev/null \
        || fail "$case: no decrease {kind: $kind, item: $item}" "$DOC"
    if [ -n "$sub" ]; then
        jq -e --arg k "$kind" --arg i "$item" --arg s "$sub" '.decreases | any(.kind == $k and .item == $i and (.detail | contains($s)))' <<< "$DOC" > /dev/null \
            || fail "$case: the detail does not say \`$sub\`" "$DOC"
    fi
    grep -q "^cert diff: [0-9]* decrease" err.txt || fail "$case: no human line on stderr" "$(cat err.txt)"
    grep -qF "$item" err.txt || fail "$case: the human lines do not name $item" "$(cat err.txt)"
}
# none <case>: no decrease, exit 0
none() {
    [ "$RC" = 0 ] || fail "$1: exit $RC, expected 0 (no decrease)" "$DOC
$(cat err.txt)"
    jq -e '.decrease_count == 0 and .decreases == []' <<< "$DOC" > /dev/null || fail "$1: decreases reported" "$DOC"
    grep -q "^cert diff: no decrease" err.txt || fail "$1: no human line" "$(cat err.txt)"
}
# info <case> <kind> <item>
info() {
    jq -e --arg k "$2" --arg i "$3" '.information | any(.kind == $k and .item == $i)' <<< "$DOC" > /dev/null \
        || fail "$1: no information {kind: $2, item: $3}" "$DOC"
}
# edit <jq filter> -> new.json
edit() { jq "$1" base.json > new.json || fail "fixture edit failed: $1"; }

# ── 1. identical ─────────────────────────────────────────────────────────────
run base.json base.json; none "1 (identical)"
jq -e '.tool == "blitz" and (.version | type) == "string" and .old == "base.json" and .new == "base.json" and .information == []' <<< "$DOC" > /dev/null || fail "1: the document's shape" "$DOC"
[ "$DOC" = "$(jq -c . <<< "$DOC")" ] || fail "1: the document is not compact"

# ── 2. every decrease kind ───────────────────────────────────────────────────
edit 'del(.contracts[2])'
run base.json new.json; decrease "2 clause_removed" clause_removed fn:take "ensure \`s.units >= 0\` of take removed"
jq -e '.decrease_count == 1' <<< "$DOC" > /dev/null || fail "2 clause_removed: more than the one decrease" "$DOC"
edit '.contracts[2].predicate = "s.units >= -1"'
run base.json new.json; decrease "2 clause_changed" clause_changed fn:take "changed"
edit '.contracts[2].status = "runtime"'
run base.json new.json; decrease "2 status_lowered" status_lowered fn:take "proven -> runtime"
edit 'del(.contracts[3])'
run base.json new.json; decrease "2 clause_removed (invariant)" clause_removed struct:Shelf "invariant"
edit '.contracts[4].predicate = "n >= 0"'
run base.json new.json; decrease "2 clause_changed (transition)" clause_changed machine:Door
edit 'del(.tests[1])'
run base.json new.json; decrease "2 test_removed" test_removed "test:take refuses"
edit '.tests[0].hash = "3333333333333333"'
run base.json new.json; decrease "2 test_changed" test_changed "test:take takes"
edit '.pinned[0].hash = "bbbbbbbbbbbbbbbb"'
run base.json new.json; decrease "2 pinned_changed (hash)" pinned_changed fn:take "pinned to bbbbbbbbbbbbbbbb now"
edit '.pinned[0].status = "changed"'
run base.json new.json; decrease "2 pinned_changed (status)" pinned_changed fn:take "is changed now"
edit 'del(.pinned[1])'
run base.json new.json; decrease "2 pinned_unpinned" pinned_unpinned "test:take takes"
edit '.mutation.take = 0.6'
run base.json new.json; decrease "2 mutation_dropped" mutation_dropped fn:take "0.8 -> 0.6"
edit '.effects.take = "fs"'
run base.json new.json; decrease "2 effects_widened" effects_widened fn:take "widened by fs"
edit '.effects.main = "time,fs,net"'
run base.json new.json; decrease "2 effects_widened (set)" effects_widened fn:main "widened by net"
edit '.capabilities.modules[0].allowed_effects = "fs,net"'
run base.json new.json; decrease "2 grants_widened (effect)" grants_widened module:main.blz "widened by net"
edit 'del(.capabilities.modules[0].constraints[0])'
run base.json new.json; decrease "2 grants_widened (constraint)" grants_widened module:main.blz "path:data/*"
edit '.capabilities.enforcement_status = "unverified"'
run base.json new.json; decrease "2 containment_weakened" containment_weakened containment "verified -> unverified"
edit 'del(.guarantees[0])'
run base.json new.json; decrease "2 guarantee_removed" guarantee_removed "guarantee:All state machines are deadlock-free"
edit '.not_checked += ["containment"]'
run base.json new.json; decrease "2 not_checked_added" not_checked_added "not_checked:containment"
# several at once: every one is listed, the count is the list
edit 'del(.contracts[2]) | del(.tests[1]) | .effects.take = "fs"'
run base.json new.json
[ "$(jq '.decrease_count' <<< "$DOC")" = 3 ] && [ "$(jq '.decreases | length' <<< "$DOC")" = 3 ] || fail "2 (three at once): count" "$DOC"
[ "$(grep -c '^    ' err.txt)" = 3 ] || fail "2 (three at once): three human lines" "$(cat err.txt)"

# ── 3. the non-decreases: information only ───────────────────────────────────
edit '.contracts += [{"file":"main.blz","fn":"take","clause":"ensure","predicate":"result >= 0","status":"runtime","line":6}]'
run base.json new.json; none "3 clause_added"; info "3 clause_added" clause_added fn:take
edit '.contracts[3].status = "proven"'
run base.json new.json; none "3 status_raised"; info "3 status_raised" status_raised struct:Shelf
edit '.tests += [{"file":"main.blz","name":"take again","hash":"4444444444444444"}]'
run base.json new.json; none "3 test_added"; info "3 test_added" test_added "test:take again"
edit '.effects.main = "fs"'
run base.json new.json; none "3 effects_narrowed"; info "3 effects_narrowed" effects_narrowed fn:main
edit '.effects.gone = "fs" | del(.effects.report)'
run base.json new.json; none "3 a function added or removed is not a decrease of effects"
edit '.pinned += [{"item":"struct:Shelf","hash":"cccccccccccccccc","status":"ok"}]'
run base.json new.json; none "3 pinned_added"; info "3 pinned_added" pinned_added struct:Shelf
edit '.mutation.take = 0.9'
run base.json new.json; none "3 a mutation score that rose"
edit '.capabilities.modules[0].constraints += [{"type":"path","pattern":"more/*"}] | .capabilities.modules[0].allowed_effects = ""'
run base.json new.json; none "3 a grant narrowed, a constraint added"
edit 'del(.capabilities.modules[0])'
run base.json new.json; none "3 a module that drops its allow is information"; info "3 grant_removed" grant_removed module:main.blz
edit '.sites = {"wrapping": 3, "raw": 2, "coalesce": 7}'
run base.json new.json; none "3 escape-hatch sites are information, never weakening"; info "3 sites" sites sites
jq -e '.information | any(.detail == "wrapping=3")' <<< "$DOC" > /dev/null || fail "3 sites: the counts are not listed" "$DOC"
edit '.guarantees += ["All Result types are handled"] | .not_checked = []'
run base.json new.json; none "3 a guarantee added, a not-checked item closed"

# ── 4. the shapes it reads ───────────────────────────────────────────────────
# a rosetta cert.json against itself, and against a copy with a clause dropped
R="$REPO/rosetta/011_contracts/cert.json"
[ -f "$R" ] || fail "4: no rosetta/011_contracts/cert.json"
run "$R" "$R"; none "4 (rosetta self)"
jq 'del(.contracts[2])' "$R" > r2.json
run "$R" r2.json; decrease "4 (rosetta, a clause dropped)" clause_removed fn:take
# the `verify --json` envelope: the sections under `certificate`, effects as lists
cat > prog.blz <<'EOF'
fn take(n: i64) -> i64
    require n > 0
    ensure result >= 0
    return n - 1
end

fn report(n: i64) performs fs
    println(n)
end

fn main()
    report(take(3))
end
EOF
"$BLITZC" verify prog.blz --json > env.json || fail "4: verify --json failed" "$(cat env.json)"
"$BLITZC" cert prog.blz > cert.json || fail "4: cert failed" "$(cat cert.json)"
run env.json cert.json; none "4 (envelope vs cert of the same program)"
run cert.json env.json; none "4 (cert vs envelope of the same program)"
jq '.certificate.effects.fs_functions += ["take"] | .certificate.effects.pure_functions -= ["take"]' env.json > env2.json
run env.json env2.json; decrease "4 (envelope, an effect gained)" effects_widened fn:take
# a side with no `tests` / `pinned` / `not_checked` section says nothing about them
jq 'del(.tests) | del(.pinned) | del(.not_checked) | del(.guarantees)' base.json > bare.json
run bare.json base.json; none "4 (a side without the sections, as old)"
run base.json bare.json
jq -e '.decreases | map(.kind) | (index("test_removed") != null) and (index("pinned_unpinned") != null) and (index("guarantee_removed") == null) and (index("not_checked_added") == null)' <<< "$DOC" > /dev/null \
    || fail "4 (a side without the sections, as new): tests and pins are gone (reported), the account is not compared" "$DOC"

# ── 5. a side that cannot be read ────────────────────────────────────────────
run nosuch.json base.json
[ "$RC" = 1 ] || fail "5: a missing file exited $RC"
jq -e '.success == false and .error.code == "E_CERT_FILE" and (.error.message | contains("nosuch.json"))' <<< "$DOC" > /dev/null || fail "5: the E_CERT_FILE envelope" "$DOC"
echo "not json" > bad.json
run base.json bad.json
[ "$RC" = 1 ] && jq -e '.error.code == "E_CERT_FILE"' <<< "$DOC" > /dev/null || fail "5: a file that is not JSON" "$DOC"
DOC="$("$BLITZC" cert diff base.json 2>/dev/null)"; RC=$?
[ "$RC" = 1 ] && jq -e '.error.code == "E_CERT_FILE" and (.error.message | contains("usage"))' <<< "$DOC" > /dev/null || fail "5: one argument" "$DOC"

# ── 6. `cert` on a real program, and its weakened self ───────────────────────
jq -e '.tool == "blitz" and .schema == 1 and .roots == ["prog.blz"] and (.contracts | any(.fn == "take" and .clause == "ensure")) and .effects.report == "fs" and .effects.take == "pure" and .not_checked == ["deadlock"] and .tests == [] and .pinned == [] and .capabilities.enforcement_status == "verified"' cert.json > /dev/null \
    || fail "6: the certificate's shape" "$(cat cert.json)"
[ "$(cat cert.json)" = "$(jq -c . cert.json)" ] || fail "6: the certificate is not compact"
sed -i.bak '/    ensure result >= 0/d' prog.blz && rm -f prog.blz.bak
"$BLITZC" cert prog.blz > weak.json || fail "6: cert of the weakened program failed"
run cert.json weak.json; decrease "6 (the ensure dropped)" clause_removed fn:take
# a program that does not pass has no certificate
printf 'fn main()\n    const x: i64 = "no"\nend\n' > broken.blz
OUT="$("$BLITZC" cert broken.blz 2>/dev/null)" && fail "6: a certificate for a program that does not typecheck" "$OUT"
jq -e '.success == false and .phase == "typecheck"' <<< "$OUT" > /dev/null || fail "6: the typecheck envelope" "$OUT"
# two roots make one document; a row reached from both appears once
cp prog.blz prog2.blz
"$BLITZC" cert prog.blz prog2.blz > two.json || fail "6: two roots failed"
jq -e '.roots == ["prog.blz","prog2.blz"] and ([.contracts[] | select(.fn == "Vec_push")] | length) == ([.contracts[] | select(.fn == "Vec_push")] | unique | length)' two.json > /dev/null || fail "6: two roots" "$(cat two.json)"

# ── 7. a certificate that 0.13.0 wrote, of clauses with a generic's call ─────
cat > named.blz <<'EOF'
generic fn gid<T>(n: T) -> T
    return n
end

generic fn pos<T>(n: T) -> bool
    return n > 0
end

fn twice(n: i64) -> i64
    return n * 2
end

fn need(n: i64) -> i64
    require gid<i64>(n) > 0
    require (n |> twice()) < 1000
    ensure result == gid<i64>(n)
    return n
end

struct Weight
    grams: i64
    invariant pos<i64>(grams)
end

fn main()
    const w = Weight { grams: 3 }
    println(need(w.grams))
end
EOF
cat > named_old.json <<'EOF'
{"tool":"blitz","version":"0.13.0","schema":1,"roots":["named.blz"],
 "contracts":[
   {"file":"named.blz","fn":"need","clause":"require","predicate":"gid_i64(n) > 0","status":"caller_enforced","line":14},
   {"file":"named.blz","fn":"need","clause":"require","predicate":"n |> twice() < 1000","status":"caller_enforced","line":15},
   {"file":"named.blz","fn":"need","clause":"ensure","predicate":"result == gid_i64(n)","status":"runtime","line":16},
   {"file":"named.blz","fn":"Weight","clause":"invariant","predicate":"pos_i64(grams)","status":"runtime","line":22}],
 "call_sites":[
   {"file":"named.blz","caller":"main","fn":"need","clause":"require","predicate":"gid_i64(n) > 0","call":"need(w.grams)","ordinal":1,"status":"runtime"},
   {"file":"named.blz","caller":"main","fn":"need","clause":"require","predicate":"n |> twice() < 1000","call":"need(w.grams)","ordinal":1,"status":"runtime"}]}
EOF
"$BLITZC" cert named.blz > named_new.json 2>/dev/null || fail "7: no certificate"
jq -c '{tool,version,schema,roots,contracts:[.contracts[]|select(.file=="named.blz")],call_sites:[.call_sites[]|select(.file=="named.blz")]}' named_new.json > named_own.json
jq -e '.contracts[0].predicate == "gid<i64>(n) > 0" and .contracts[0].known_as == "gid_i64(n) > 0" and (.contracts | length) == 4 and (.call_sites | length) == 2' named_own.json > /dev/null || fail "7: a predicate that is known by another text does not say so" "$(cat named_own.json)"
run named_old.json named_own.json
[ "$RC" = 0 ] && jq -e '.decrease_count == 0 and (.information | length) == 0' <<< "$DOC" > /dev/null || fail "7: the same program differs from 0.13.0's certificate" "$DOC"
run named_own.json named_old.json
[ "$RC" = 0 ] && jq -e '.decrease_count == 0 and (.information | length) == 0' <<< "$DOC" > /dev/null || fail "7: nor the other way" "$DOC"
"$BLITZC" verify --json named.blz > named_verify.json 2>/dev/null
run named_old.json named_verify.json
jq -e '[.decreases[], .information[] | select(.item == "fn:need" or .item == "struct:Weight" or .item == "fn:main")] == []' <<< "$DOC" > /dev/null || fail "7: \`verify --json\` names the clauses otherwise" "$DOC"
jq -c '.call_sites[0].status = "proven"' named_old.json > named_proven.json
run named_proven.json named_own.json
decrease "an old row lowered" obligation_lowered "fn:main" "require \`gid<i64>(n) > 0\` of need in main"
jq -c 'del(.contracts[0])' named_own.json > named_less.json
run named_old.json named_less.json
decrease "an old clause removed" clause_removed "fn:need" "gid<i64>(n) > 0"

echo "cert diff: every decrease kind reported, every non-decrease information only, three input shapes, E_CERT_FILE, cert of a program — ok"
exit 0
