#!/usr/bin/env bash
# `blz mutate` (src/mutate.blz, R70 R7.2, V12 §4 T4, #163): mutate
# each declaration in the AST, rebuild and rerun the evidence (the tests, or
# main's output) in a child per mutant, and report what survived.
#
#   1. every operator kind is made, and a test that pins the code kills it:
#      arith, relational, logical, bitwise, negation, literal, condition,
#      return (a value, and a void function's early return), statement
#   2. a test that demands nothing kills nothing: every mutant survives, the
#      exit is 1, and each survivor has its human line
#   3. invalid vs killed vs survived, in a program judged by main's output: a
#      literal that no longer fits its type is INVALID (the typechecker refused
#      it), a different output is KILLED (output), a clause that stops is
#      credited (contract), and a branch no input takes SURVIVES
#   4. a mutant that loops forever is killed (timeout), by the harness's
#      per-test limit (`blz test --timeout`)
#   5. determinism: two fresh runs report the same mutants, in the same order,
#      judged the same way
#   6. saved results: a second run of an unchanged program reuses every
#      declaration's, an edit anywhere in it reuses none, and --fresh measures
#      again (when one may be used at all: test/api_test_mutate_saved.sh)
#   7. scope: --decl and --file, and the root file by default
#      (what mutate REFUSES — E_MUTATE_SCOPE, E_MUTATE_BASELINE, a usage error,
#      E_MUTATE_SCHEMATA, E_MUTATE_SUITE — is test/api_test_mutate_refusals.sh)
#   8. `blz cert --mutation` carries `mutation` and `adequacy`, and `cert diff`
#      reports a score that dropped as `mutation_dropped`
#   9. schemata: one build judges every mutant as its own build would — a
#      switched construct whose operands are ordered included
#  10. each test's verdict is found by the name the harness prints (escapes
#      decoded, a table's rows, a colon), and a test that fails on the
#      unmutated program is reported alone
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# EVIDENCE(tour-mutate): a mutant per site: a test that pins the code kills it, one that demands nothing leaves it
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:-$REPO/build/blitzc}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
export BLITZ_HOME="$REPO"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_mutate_test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
export XDG_CACHE_HOME="$TMP/cache"   # where mutate saves results
cd "$TMP" || exit 1

# mut <args...> -> JSON in $DOC, exit in $RC, stderr in err.txt
mut() { DOC="$("$BLITZC" mutate "$@" --json 2> err.txt)"; RC=$?; }

# ── 1. every operator kind, killed by tests that pin the code ──────────────
cat > ops.blz <<'EOF'
struct Acc
    total: i64
end

fn arith(a: i64, b: i64) -> i64
    return a * b + a % b - b / 2
end

fn logic(a: bool, b: bool) -> bool
    return a and not b
end

fn bits(a: i64) -> i64
    return (a & 12) | (a << 1)
end

fn neg(a: i64) -> i64
    return -a
end

fn add_to(acc: *Acc, n: i64)
    acc.total = acc.total + n
end

fn pick(n: i64) -> i64
    if n > 10 return 1 end
    return 2
end

test "arith"
    assertEq(arith(7, 4), 28 + 3 - 2)?
    assertEq(arith(9, 5), 45 + 4 - 2)?
end

test "logic"
    assertEq(logic(true, false), true)?
    assertEq(logic(true, true), false)?
    assertEq(logic(false, false), false)?
end

test "bits"
    assertEq(bits(5), 4 | 10)?
    assertEq(bits(8), 8 | 16)?
end

test "neg"
    assertEq(neg(4), -4)?
end

test "add_to"
    mut acc = Acc { total: 1 }
    add_to(&acc, 2)
    assertEq(acc.total, 3)?
end

test "pick"
    assertEq(pick(11), 1)?
    assertEq(pick(10), 2)?
end
EOF
mut ops.blz
[ "$RC" = 0 ] || [ "$RC" = 1 ] || fail "1: mutate exit $RC" "$DOC
$(cat err.txt)"
jq -e '.tool == "blitz" and .success and .mode == "test"' <<< "$DOC" > /dev/null || fail "1: the document's shape" "$DOC"
for op in arith relational logical bitwise negation literal condition return statement; do
    jq -e --arg op "$op" '[.mutants[] | select(.op == $op and .outcome == "killed")] | length > 0' <<< "$DOC" > /dev/null \
        || fail "1: no $op mutant killed" "$(jq -c '.mutants[] | [.op,.before,.after,.outcome]' <<< "$DOC")"
done
# the void function returns at entry, and the assignment is removed
jq -e '.mutants | any(.decl == "fn:add_to" and .op == "return" and .after == "return")' <<< "$DOC" > /dev/null || fail "1: no early return in a void function" "$DOC"
jq -e '.mutants | any(.decl == "fn:add_to" and .op == "statement" and .after == "(removed)")' <<< "$DOC" > /dev/null || fail "1: no removed statement" "$DOC"
# what each test killed is reported, and a kill names its test
jq -e '.tests | any(.name == "pick" and (.killed | length) > 0)' <<< "$DOC" > /dev/null || fail "1: test pick killed nothing" "$DOC"
jq -e '.mutants | any(.decl == "fn:pick" and (.by | index("test:pick")))' <<< "$DOC" > /dev/null || fail "1: a kill does not name its test" "$DOC"

# ── 2. a test that demands nothing ─────────────────────────────────────────
cat > vac.blz <<'EOF'
fn square(n: i64) -> i64
    return n * n
end

test "square"
    assertEq(square(5), square(5))?
end
EOF
mut vac.blz
[ "$RC" = 1 ] || fail "2: a survivor must exit 1, got $RC" "$DOC"
jq -e '.summary.killed == 0 and .summary.survived == .summary.mutants and .summary.mutants > 0' <<< "$DOC" > /dev/null || fail "2: a tautology killed something" "$DOC"
jq -e '.tests[0].killed == [] and .mutation.square == 0' <<< "$DOC" > /dev/null || fail "2: the test's kills / the score" "$DOC"
TEXT="$("$BLITZC" mutate vac.blz 2>&1)"
grep -qF 'survived: vac.blz:2 arith n * n → n / n; no test or clause noticed' <<< "$TEXT" || fail "2: the human survivor line" "$TEXT"
grep -q '^  test "square" killed 0 of ' <<< "$TEXT" || fail "2: the per-test line" "$TEXT"

# ── 3. invalid / killed / survived, judged by main's output ────────────────
cat > run.blz <<'EOF'
fn top() -> u8
    const m: u8 = 255
    return m
end

fn discount(price: i64, percent: i64) -> i64
    ensure result <= price
    return price - price * percent / 100
end

fn label(n: i64) -> string
    if n > 100 return "big" end
    return "small"
end

fn main()
    println(discount(200, 10))
    println(label(5))
    println(top())
end
EOF
mut run.blz
[ "$RC" = 1 ] || fail "3: exit $RC" "$DOC
$(cat err.txt)"
jq -e '.mode == "run"' <<< "$DOC" > /dev/null || fail "3: mode" "$DOC"
jq -e '.mutants | any(.decl == "fn:top" and .op == "literal" and .after == "256" and .outcome == "invalid" and .reason == "typecheck" and (.detail | startswith("E_CONST_RANGE")))' <<< "$DOC" > /dev/null \
    || fail "3: a literal past u8 is not invalid (typecheck)" "$(jq -c '.mutants[]' <<< "$DOC")"
jq -e '.mutants | any(.decl == "fn:discount" and .outcome == "killed" and .reason == "contract" and (.by | index("clause:ensure result <= price (discount)")))' <<< "$DOC" > /dev/null \
    || fail "3: the postcondition is not credited" "$DOC"
jq -e '.clauses | any(.fn == "discount" and .clause == "ensure" and (.killed | length) == 1)' <<< "$DOC" > /dev/null || fail "3: the clause's kills" "$DOC"
jq -e '.mutants | any(.decl == "fn:discount" and .outcome == "killed" and .reason == "output" and .by == ["main"])' <<< "$DOC" > /dev/null || fail "3: no output kill" "$DOC"
jq -e '.mutants | any(.decl == "fn:label" and .op == "literal" and .before == "100" and .outcome == "survived")' <<< "$DOC" > /dev/null || fail "3: the untaken branch's literal survived" "$DOC"
jq -e '.declarations | any(.id == "fn:top" and .invalid == 1 and .score == 1.0)' <<< "$DOC" > /dev/null || fail "3: an invalid mutant counted in the score" "$DOC"

# ── 4. a mutant that never ends is killed by the limit ─────────────────────
cat > spin.blz <<'EOF'
fn count(n: i64) -> i64
    mut i: i64 = 0
    loop
        if i >= n break end
        i = i + 1
    end
    return i
end

test "count"
    assertEq(count(3), 3)?
end
EOF
mut spin.blz --timeout=1
jq -e '.timeout == 1 and (.mutants | any(.outcome == "killed" and .reason == "timeout" and (.detail | contains("timed out after 1s"))))' <<< "$DOC" > /dev/null \
    || fail "4: no mutant killed (timeout)" "$(jq -c '.mutants[] | [.before,.after,.outcome,.reason,.detail]' <<< "$DOC")"
jq -e '.summary.timeout >= 1' <<< "$DOC" > /dev/null || fail "4: the summary's timeout count" "$DOC"

# ── 5. determinism ─────────────────────────────────────────────────────────
mut ops.blz --fresh
A="$(jq -c '[.mutants[] | [.id,.line,.op,.before,.after,.outcome,.reason,.by]]' <<< "$DOC")"
mut ops.blz --fresh --jobs=1
B="$(jq -c '[.mutants[] | [.id,.line,.op,.before,.after,.outcome,.reason,.by]]' <<< "$DOC")"
[ "$A" = "$B" ] || fail "5: two runs differ" "$A
$B"

# ── 6. saved results ───────────────────────────────────────────────────────
cat > inc.blz <<'EOF'
fn base(n: i64) -> i64
    return n + 1
end

fn twice(n: i64) -> i64
    return base(n) * 2
end

fn other(n: i64) -> i64
    return n - 3
end

test "twice"
    assertEq(twice(4), 10)?
end

test "other"
    assertEq(other(9), 6)?
end
EOF
mut inc.blz --fresh
jq -e '.summary.reused == 0' <<< "$DOC" > /dev/null || fail "6: --fresh reused" "$DOC"
FIRST="$(jq -c '[.mutants[] | [.id,.outcome]]' <<< "$DOC")"
mut inc.blz
jq -e '.summary.reused == 3 and (.declarations | all(.cached))' <<< "$DOC" > /dev/null || fail "6: an unchanged program was not reused" "$DOC"
[ "$(jq -c '[.mutants[] | [.id,.outcome]]' <<< "$DOC")" = "$FIRST" ] || fail "6: a reused result differs" "$DOC"
sed -i 's/return n + 1/return n + 2 - 1/' inc.blz
mut inc.blz
jq -e '.summary.reused == 0' <<< "$DOC" > /dev/null || fail "6: an edited program reused a result" "$(jq -c '.declarations' <<< "$DOC")"
mut inc.blz --fresh
jq -e '.summary.reused == 0' <<< "$DOC" > /dev/null || fail "6: --fresh reused a result" "$DOC"

# ── 7. scope and refusals ──────────────────────────────────────────────────
mut inc.blz --decl fn:other
jq -e '[.declarations[].id] == ["fn:other"]' <<< "$DOC" > /dev/null || fail "7: --decl" "$DOC"
mkdir -p lib
cat > lib/m.blz <<'EOF'
pub fn inc1(n: i64) -> i64
    return n + 1
end
EOF
cat > uses.blz <<'EOF'
import "lib/m.blz"

fn local(n: i64) -> i64
    return inc1(n) * 3
end

test "local"
    assertEq(local(1), 6)?
end
EOF
mut uses.blz --file lib/m.blz
jq -e '[.declarations[].id] == ["fn:inc1"] and .summary.killed > 0' <<< "$DOC" > /dev/null || fail "7: --file mutates the imported file through the root's tests" "$DOC"
mut uses.blz
jq -e '[.declarations[].id] == ["fn:local"]' <<< "$DOC" > /dev/null || fail "7: the default scope is the root file" "$DOC"
# The refusals — E_MUTATE_SCOPE, E_MUTATE_BASELINE, a usage error — are
# test/api_test_mutate_refusals.sh.

# ── 8. the certificate, and cert diff ──────────────────────────────────────
cat > sq.blz <<'EOF'
fn square(n: i64) -> i64
    return n * n
end

test "square"
    assertEq(square(5), 25)?
    assertEq(square(3), 9)?
end
EOF
cat > sq_weak.blz <<'EOF'
fn square(n: i64) -> i64
    if n == 5 return 25 end
    if n == 3 return 9 end
    return n * n
end

test "square"
    assertEq(square(5), 25)?
    assertEq(square(3), 9)?
end
EOF
"$BLITZC" cert sq.blz --mutation > a.json 2> err.txt || fail "8: cert --mutation" "$(cat a.json err.txt)"
"$BLITZC" cert sq_weak.blz --mutation > b.json 2> err.txt || fail "8: cert --mutation (weakened)" "$(cat b.json err.txt)"
jq -e '.mutation.square == 1.0 and .adequacy.score == 1.0 and .adequacy.mutants > 0' a.json > /dev/null || fail "8: the certificate's mutation section" "$(cat a.json)"
jq -e '.mutation.square < 1.0' b.json > /dev/null || fail "8: the special-cased square kept its score" "$(cat b.json)"
"$BLITZC" cert sq.blz > plain.json 2> /dev/null
jq -e 'has("mutation") | not' plain.json > /dev/null || fail "8: a certificate without --mutation carries scores"
DIFF="$("$BLITZC" cert diff a.json b.json 2> err.txt)"; DRC=$?
[ "$DRC" = 1 ] || fail "8: cert diff exit $DRC" "$DIFF"
jq -e '.decreases | any(.kind == "mutation_dropped" and .item == "fn:square")' <<< "$DIFF" > /dev/null || fail "8: the function's drop" "$DIFF"
jq -e '.decreases | any(.kind == "mutation_dropped" and .item == "adequacy")' <<< "$DIFF" > /dev/null || fail "8: the program's drop" "$DIFF"
DIFF="$("$BLITZC" cert diff a.json plain.json 2> err.txt)"; DRC=$?
[ "$DRC" = 1 ] && jq -e '.decreases | any(.kind == "mutation_dropped" and .item == "mutation")' <<< "$DIFF" > /dev/null || fail "8: a certificate that stopped measuring" "$DIFF"
DIFF="$("$BLITZC" cert diff b.json a.json 2> err.txt)"; DRC=$?
[ "$DRC" = 0 ] || fail "8: a score that rose is no decrease" "$DIFF"

# ── 9. schemata: one build carries the mutants, and judges each as its own build ──
# The reference is --separate, every mutant on a build of its own: the two must
# give every mutant the same outcome, for a test file and for a program.
for f in ops.blz run.blz spin.blz; do
    flags=""
    [ "$f" = spin.blz ] && flags="--timeout=1"
    mut "$f" --fresh $flags
    jq -e '.summary.method == "schemata" and .summary.schemata > 0' <<< "$DOC" > /dev/null || fail "9: $f was not judged by a schemata build" "$(jq -c '.summary' <<< "$DOC")"
    A="$(jq -c '[.mutants[] | [.id,.outcome]]' <<< "$DOC")"
    mut "$f" --fresh --separate $flags
    jq -e '.summary.method == "separate" and .summary.schemata == 0' <<< "$DOC" > /dev/null || fail "9: --separate used the schemata" "$(jq -c '.summary' <<< "$DOC")"
    B="$(jq -c '[.mutants[] | [.id,.outcome]]' <<< "$DOC")"
    [ "$A" = "$B" ] || fail "9: $f — the schemata and the separate builds disagree" "$A
$B"
done
mut run.blz --fresh
jq -e '.mutants | any(.decl == "fn:label" and .before == "\"big\"" and .outcome == "survived" and .reason == "unreached")' <<< "$DOC" > /dev/null \
    || fail "9: a mutant no run reaches is not reported unreached" "$(jq -c '.mutants[] | select(.decl == "fn:label")' <<< "$DOC")"
TEXT="$("$BLITZC" mutate run.blz --fresh 2>&1)"
grep -qF 'survived: run.blz:12 literal "big" → ""; no run of the evidence reaches it' <<< "$TEXT" || fail "9: the unreached survivor line" "$TEXT"
# The switch: on only for the id it names, and only for its own schema.
printf 'schema\tfeedbeefcafe0001\ncount\t1\n0\t%s\t17\tneg\t0\n' "$PWD/ops.blz" > one.plan
"$BLITZC" mutant ops.blz schemata one.plan test sch.c > front.txt 2>&1 || fail "9: the schemata verb" "$(cat front.txt)"
grep -q '__blitz_mut_on(0)' sch.c || fail "9: the plan's mutant has no switch" "$(grep -n neg sch.c | head)"
[ ! -s front.txt ] || fail "9: a listed mutant was not emitted" "$(cat front.txt)"
gcc -fwrapv -ffp-contract=off -I "$REPO/lib" sch.c -o sch -O0 -lm -w || fail "9: the schemata does not compile"
grep -q '^test result: ok' < <(./sch) || fail "9: the schemata with no switch on fails its tests" "$(./sch)"
grep -q '^test result: ok' < <(BLITZ_MUTANT=feedbeefcafe0002:0 ./sch) || fail "9: a value naming another schema turned a mutant on"
BLITZ_MUTANT=feedbeefcafe0001:0 ./sch > on.txt
grep -q '^test neg ... FAILED' on.txt || fail "9: the switch did not turn the mutant on" "$(cat on.txt)"
mkdir -p cov
BLITZ_MUTANT_COVER=feedbeefcafe0001:$PWD/cov ./sch > /dev/null
[ "$(cat cov/* | head -c 1)" = 1 ] || fail "9: the coverage map does not mark the reached switch" "$(ls cov; cat cov/*)"
# A switched construct whose earlier operand is ordered with a later one
# (src/codegen_order.blz): each branch orders its own operands, so the build
# with no mutant on runs as the program does, every mutant is carried by the one
# build, and each mutant's verdict there is its own build's — a LEXEME mutant on
# `<` between two calls, an OPERAND mutant on a negated call beside a later one,
# both observed by tests that read the order the operands ran in.
cat > ord.blz <<'EOF'
fn tr(l: *Vec<i64>, k: i64) -> i64
    l.push(k)
    return k
end

fn ran(l: *Vec<i64>) -> i64
    mut r: i64 = 0
    for i in 0 .. l.length
        r = r * 10 + l[i]
    end
    return r
end

fn two(a: i64, b: i64) -> i64
    return a * 10 + b
end

fn less(l: *Vec<i64>) -> bool
    return tr(l, 1) < tr(l, 2)
end

fn neg_first(l: *Vec<i64>) -> i64
    return two(-tr(l, 1), tr(l, 2))
end

test "a comparison runs its left side once, first"
    mut l: Vec<i64> = Vec.new(ambient, 8)
    assert(less(&l))?
    assertEq(ran(&l), 12)?
end

test "a negated argument runs before the later one"
    mut l: Vec<i64> = Vec.new(ambient, 8)
    assertEq(neg_first(&l), -8)?
    assertEq(ran(&l), 12)?
end
EOF
mut ord.blz --fresh
jq -e '.summary.method == "schemata" and .summary.schemata == .summary.mutants and .summary.own_builds == 0' <<< "$DOC" > /dev/null \
    || fail "9: ord.blz — a switched construct with an ordered operand was not carried by one build" "$(jq -c '.summary' <<< "$DOC")"
jq -e '.summary.notes | any(startswith("E_MUTATE_SCHEMATA")) | not' <<< "$DOC" > /dev/null || fail "9: ord.blz — E_MUTATE_SCHEMATA" "$(jq -c '.summary.notes' <<< "$DOC")"
jq -e '([.mutants[] | select(.op == "negation" and .decl == "fn:neg_first")] | length > 0) and ([.mutants[] | select(.op == "relational" and .decl == "fn:less")] | length > 0)' <<< "$DOC" > /dev/null || fail "9: ord.blz has no OPERAND or no relational mutant" "$(jq -c "[.mutants[] | .op]" <<< "$DOC")"
A="$(jq -c '[.mutants[] | [.id,.outcome]]' <<< "$DOC")"
mut ord.blz --fresh --separate
B="$(jq -c '[.mutants[] | [.id,.outcome]]' <<< "$DOC")"
[ "$A" = "$B" ] || fail "9: ord.blz — the schemata and the separate builds disagree" "$A
$B"

# Each branch of that switch orders its own operands: the `<` site's mutant and
# its code as written each bind their left operand inside the branch, and the
# build runs as the program does with the switch off and on.
printf 'schema\tfeedbeefcafe0003\ncount\t1\n0\t%s\t18\tless\t1\n' "$PWD/ord.blz" > ord.plan
"$BLITZC" mutant ord.blz schemata ord.plan test ord_sch.c > front.txt 2>&1 || fail "9: ord.blz's schemata" "$(cat front.txt)"
grep -qF '__blitz_mut_on(0) ? (({ __auto_type __exact_o' ord_sch.c && grep -qF ') : (({ __auto_type __exact_o' ord_sch.c \
    || fail "9: ord.blz — a branch of the switch does not order its own operands" "$(grep -n '__blitz_mut_on(0)' ord_sch.c)"
gcc -fwrapv -ffp-contract=off -I "$REPO/lib" ord_sch.c -o ord_sch -O0 -lm -w || fail "9: ord.blz's schemata does not compile"
grep -q '^test result: ok' < <(./ord_sch) || fail "9: ord.blz's schemata with no switch on fails its tests" "$(./ord_sch)"
grep -q '^test result: ok' < <(BLITZ_MUTANT=feedbeefcafe0003:0 ./ord_sch) || fail "9: ord.blz's schemata with the \`<=\` mutant on fails its tests" "$(BLITZ_MUTANT=feedbeefcafe0003:0 ./ord_sch)"

# A normal build emits no switch: the schemata exists only when asked for.
"$BLITZC" run ops.blz plain.c > /dev/null 2>&1
! grep -q '__blitz_mut' plain.c || fail "9: a normal build carries schemata code"
# A program that can see the coverage switch is not the same program under it
# (E_MUTATE_SCHEMATA): test/api_test_mutate_refusals.sh.
# --survivors: grouped by function, the most survivors first.
TEXT="$("$BLITZC" mutate run.blz --fresh --survivors 2>&1)"
grep -q '^survivors by function ([0-9]* functions, [0-9]* survivors):' <<< "$TEXT" || fail "9: --survivors" "$TEXT"
grep -q '^  [0-9]* survived of [0-9]*  fn:label  run.blz:11' <<< "$TEXT" || fail "9: --survivors names the function and its line" "$TEXT"
mut run.blz --fresh
jq -e '(.files | length) == 1 and .files[0].file == "run.blz" and (.survivors_by_function | length) > 0' <<< "$DOC" > /dev/null || fail "9: the files table / survivors_by_function" "$(jq -c '{files, survivors_by_function}' <<< "$DOC")"
# What --suite refuses (E_MUTATE_SUITE): test/api_test_mutate_refusals.sh.

# ── 10. a test's verdict is found by the name the harness prints ───────────
# The harness writes each name decoded — an escape as the byte it stands for,
# a `\n` as a line break, a `\0` as a NUL — so a header looked for in its
# source spelling is never found. Every unit is evidence and kills both mutants.
cat > names.blz <<'EOF'
fn twice(n: i64) -> i64
    return n + n
end

struct Row
    n: i64
    want: i64
end

test "say \"hi\""
    assertEq(twice(2), 4)?
end

test "rows: a table" cases [
    Row { n: 1, want: 2 },
    Row { n: 5, want: 10 },
]
    assertEq(twice(case.n), case.want)?
end

test "key: value"
    assertEq(twice(4), 8)?
end

test "two\nlines, nul\0byte, 100%s"
    assertEq(twice(6), 12)?
end

test "plain"
    assertEq(twice(3), 6)?
end
EOF
mut names.blz --fresh
[ "$RC" = 0 ] || fail "10: mutate exit $RC" "$DOC"
jq -e '[.tests[].name] == ["say \\\"hi\\\"", "rows: a table case[0]", "rows: a table case[1]", "key: value", "two\\nlines, nul\\0byte, 100%s", "plain"]' <<< "$DOC" > /dev/null || fail "10: the units and their names" "$(jq -c '[.tests[].name]' <<< "$DOC")"
jq -e '(.tests | all(.baseline == "ok" and (.killed | length) == 2)) and .summary.killed == 2 and .summary.survived == 0' <<< "$DOC" > /dev/null || fail "10: a unit's verdict was not found" "$(jq -c '{tests, summary}' <<< "$DOC")"
# The control: one test really fails on the unmutated program, and it alone is
# reported — every other unit stays evidence and still kills.
sed -e 's/assertEq(twice(4), 8)?/assertEq(twice(4), 9)?/' names.blz > names_fail.blz
mut names_fail.blz --fresh
jq -e '[.tests[] | select(.baseline != "ok") | .name] == ["key: value"]' <<< "$DOC" > /dev/null || fail "10: the failing unit is not the only one reported" "$(jq -c '[.tests[] | {name, baseline}]' <<< "$DOC")"
jq -e '[.tests[] | select(.baseline == "ok") | (.killed | length)] == [2, 2, 2, 2, 2] and .summary.killed == 2' <<< "$DOC" > /dev/null || fail "10: a unit beside the failing one lost its kills" "$(jq -c '{tests, summary}' <<< "$DOC")"
TEXT="$("$BLITZC" mutate names_fail.blz 2>&1)"
[ "$(grep -c 'fails on the unmutated program' <<< "$TEXT")" = 1 ] && grep -qF '  test "key: value" fails on the unmutated program: not evidence' <<< "$TEXT" || fail "10: the human report of the failing unit" "$TEXT"
grep -qF '  test "say \"hi\"" killed 2 of 2' <<< "$TEXT" || fail "10: the escaped name's human line" "$TEXT"

echo "PASS: blz mutate — 9 operator kinds, vacuous evidence, invalid/killed/survived, timeout, determinism, saved results, scope, the certificate, the schemata, names as the harness prints them"
exit 0
