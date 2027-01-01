#!/usr/bin/env bash
# `blz testgen` must produce a file that COMPILES AND RUNS.
#
# Nothing checked that before. test/test_testgen*.blz exercise the generator's
# analysis, and the suite was green while every file `testgen` emitted was
# rejected: the harness `main` paired `Arena.new` with `arena.reset()`, which
# does not consume a linear handle, so L004 refused it — and a machine written
# in the CANONICAL multi-origin form (`on cancel: A | B | C -> Done`, the shape
# CLAUDE.md prescribes so every state reaches a terminal) additionally emitted
# the same test function once per flattened edge, which is E_DUP_FN.
#
# This is the repo's dominant defect shape: a check that never RUNS. The
# generator was tested; its OUTPUT was not. Feeding the emitted file back to the
# compiler is the assertion that covers both defects at once, and any future one
# of the kind — both were FRONT-END rejections (L004 is the lifetime checker,
# E_DUP_FN the typechecker), so a clean compile is the discriminating signal.
# `$BLITZC` is the native binary, which compiles but does not link-and-execute,
# so where a generated file must also RUN — the contract tests, whose violation
# test passes only by stopping — this script links the emitted C itself.
# EVIDENCE(tour-testgen): the file testgen writes for contracts, machines and unions compiles and runs
set -euo pipefail
BLITZC="$1"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# ── 1. A machine using the canonical multi-origin arm ────────────────────────
cat > "$WORK/multi.blz" <<'EOF'
machine Order
    state Pending
    state Processing
    state Shipped
    state Delivered
    state Cancelled terminal
    on process: Pending -> Processing
    on ship: Processing -> Shipped
    on deliver: Shipped -> Delivered
    on cancel: Pending | Processing | Shipped | Delivered -> Cancelled
end

fn main()
    mut m: Order = Order { state: Order.Pending }
    m.process()?
end
EOF

"$BLITZC" testgen "$WORK/multi.blz" "$WORK/multi_tests.blz" > /dev/null 2>&1 || {
    echo "FAIL: testgen itself errored on the multi-origin machine"; exit 1; }

# EVIDENCE(machines-testgen-native): the written file is `test` blocks that the compiler accepts
OUT=$("$BLITZC" run "$WORK/multi_tests.blz" 2>&1) || {
    echo "FAIL: generated tests were rejected by the compiler"; echo "$OUT"; exit 1; }

# An event that fires FROM a state is not "invalid from" it: `cancel` leaves
# every state, so no such test may be emitted at all.
grep -q "test_Order_invalid_cancel_from_" "$WORK/multi_tests.blz" && {
    echo "FAIL: emitted an invalid-transition test for an event that IS valid there"; exit 1; }

# ── 2. The generated transition call is the canonical receiver form ──────────
grep -q "m\.process()" "$WORK/multi_tests.blz" || {
    echo "FAIL: transition not emitted in the receiver form"; exit 1; }
grep -q "Order_process(&m)" "$WORK/multi_tests.blz" && {
    echo "FAIL: transition emitted in the retired prefix form"; exit 1; }

# A machine state is a member of the machine's type, written `Order.Pending`
# (R65); the flat `Order_Pending` is its C name and E_MEMBER_SPELLING.
grep -q "Order { state: Order\.Pending }" "$WORK/multi_tests.blz" || {
    echo "FAIL: machine state not emitted in the \`Type.Member\` form"; exit 1; }
grep -qE "Order_[A-Z]" "$WORK/multi_tests.blz" && {
    echo "FAIL: machine state emitted in the retired flat spelling"; exit 1; }

# ── 3. The tests are native `test` blocks; the compiler emits the harness ────
# A hand-written `fn main` harness cannot run a test that STOPS (a violated
# `require`, R69 D1): the first stop would end it. Each `test` block
# runs in a process of its own, so the file carries no main of its own.
# EVIDENCE(machines-testgen-path): a path test is written for a terminal state and passes
grep -q '^test "test_Order_path_Cancelled"$' "$WORK/multi_tests.blz" || {
    echo "FAIL: generated tests are not native test blocks"; exit 1; }
# EVIDENCE(machines-testgen-standalone): the written file compiles by itself
grep -q "^fn main" "$WORK/multi_tests.blz" && {
    echo "FAIL: generated file declares its own main beside test blocks"; exit 1; }

# ── 4. A plain single-origin machine still works ─────────────────────────────
cat > "$WORK/simple.blz" <<'EOF'
machine Simple
    state A
    state B
    state Done terminal
    on go: A -> B
    on finish: B -> Done
end

fn main()
    mut m: Simple = Simple { state: Simple.A }
    m.go()?
end
EOF

"$BLITZC" testgen "$WORK/simple.blz" "$WORK/simple_tests.blz" > /dev/null 2>&1
OUT=$("$BLITZC" run "$WORK/simple_tests.blz" 2>&1) || {
    echo "FAIL: single-origin generated tests were rejected"; echo "$OUT"; exit 1; }

# The generated tests must exist, or "it compiles" would be satisfied by an
# empty file.
grep -q '^test "test_Simple_path_Done"$' "$WORK/simple_tests.blz" || {
    echo "FAIL: expected a path test for the terminal state"; exit 1; }

# EVIDENCE(machines-testgen-two-kinds): path tests and invalid-transition tests are written and pass
# EVIDENCE(machines-testgen-invalid): no invalid-transition test is written for an event that does fire there
grep -q '^test "test_Order_invalid_' "$WORK/multi_tests.blz" || {
    echo "FAIL: no invalid-transition test was written"; exit 1; }
# Both machine files run: the path and invalid-transition tests pass.
for t in multi_tests simple_tests; do
    "$BLITZC" "$WORK/$t.blz" "$WORK/$t.c" > /dev/null 2>&1 || {
        echo "FAIL: $t.blz did not compile to C"; exit 1; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$WORK/$t.c" -o "$WORK/$t" -lm -w || {
        echo "FAIL: gcc rejected $t.c"; exit 1; }
    RUN=$("$WORK/$t" 2>&1) || { echo "FAIL: the generated machine tests did not pass"; echo "$RUN"; exit 1; }
    grep -q "test result: ok. [1-9][0-9]* passed; 0 failed" <<< "$RUN" || {
        echo "FAIL: no generated machine test ran"; echo "$RUN"; exit 1; }
done

# ── 5. A contracted function written in the canonical `-> Result<T>` form ─────
# The contract generator keyed on the MANGLED return spelling `Result_i64`, which
# Blitz source may no longer write (E_MANGLED_NAME) — so for a canonically
# written function it generated nothing at all, and its stub emitted `Ok_i64`.
cat > "$WORK/contract.blz" <<'EOF'
fn clamp_pos(n: i64, hi: i64) -> Result<i64>
    require n > 0
    require hi >= 10
    if n > hi return Ok(hi) end
    return Ok(n)
end

// A contract needs no Result return (R69 D2), so its tests are
// generated all the same. The second require is copied into the stub, and
// must be copied as WRITTEN: dropping its parentheses gives `n - 1 * 3 == 3`,
// a different predicate that the satisfying call halve(2) violates. (A lower
// bound would not do: over the integers every one that halve(2) meets follows
// from `n >= 2`, so the prover would report it vacuous.)
fn halve(n: i64) -> i64
    require n >= 2
    require (n - 1) * 3 == 3
    return n / 2
end

fn main()
    const r = clamp_pos(5, 10)
    if r.ok println(r.value) end
    println(halve(4))
end
EOF
"$BLITZC" testgen "$WORK/contract.blz" "$WORK/contract_tests.blz" > /dev/null 2>&1 || {
    echo "FAIL: testgen itself errored on a contracted function"; exit 1; }
grep -q "test_clamp_pos_violate_n_" "$WORK/contract_tests.blz" || {
    echo "FAIL: no contract test generated for a canonical -> Result<i64> function"; exit 1; }
grep -q -- "-> Result<i64>" "$WORK/contract_tests.blz" || {
    echo "FAIL: stub does not restate the canonical return type"; exit 1; }
# A violated `require` stops, so its test asks for the stop and names the clause.
# EVIDENCE(machines-testgen-stops): the violating test is a `stops` test and the generated tests run and pass
grep -q '^test "test_clamp_pos_violate_n_0" stops "precondition: n > 0"$' "$WORK/contract_tests.blz" || {
    echo "FAIL: the violation test is not a \`stops \"precondition: ...\"\` test"; exit 1; }
grep -q '^test "test_halve_violate_n_1" stops "precondition: n >= 2"$' "$WORK/contract_tests.blz" || {
    echo "FAIL: no contract test generated for a function returning a plain i64"; exit 1; }
grep -qxF '    require (n - 1) * 3 == 3' "$WORK/contract_tests.blz" || {
    echo "FAIL: the stub does not restate the require as written"; exit 1; }
OUT=$("$BLITZC" run "$WORK/contract_tests.blz" 2>&1) || {
    echo "FAIL: generated contract tests were rejected"; echo "$OUT"; exit 1; }
# ...and they RUN: every violation test must stop with its clause, every
# satisfaction test must return. Linked here, since the native binary does not.
"$BLITZC" "$WORK/contract_tests.blz" "$WORK/contract_tests.c" > /dev/null 2>&1 || {
    echo "FAIL: generated contract tests did not compile to C"; exit 1; }
gcc $BLZ_CSEM -I "$REPO/lib" "$WORK/contract_tests.c" -o "$WORK/contract_tests" -lm -w || {
    echo "FAIL: gcc rejected the generated contract tests"; exit 1; }
RUN=$("$WORK/contract_tests" 2>&1) || {
    echo "FAIL: generated contract tests did not all pass"; echo "$RUN"; exit 1; }
grep -q "test result: ok. 6 passed; 0 failed" <<< "$RUN" || {
    echo "FAIL: expected the six generated contract tests to pass"; echo "$RUN"; exit 1; }

# ── 6. A union's generated tests build values through the constructor ────────
# A union value has one way to be built — `Shape.Circle(0)`, `Shape.Empty` —
# and the generated tests are read as examples, so they must not teach the
# retired hand-built `Shape { tag: … }` + `.payload.X = …` form. An arm binds no
# payload that it doesn't read: one that is or holds a Result would be dropped.
cat > "$WORK/union.blz" <<'EOF'
union Shape
    Circle(i64)
    Label(string)
    Answer(Result<i64>)
    Empty
end

fn main()
    const s = Shape.Circle(1)
    println(s.tag == Shape.Circle)
end
EOF
"$BLITZC" testgen "$WORK/union.blz" "$WORK/union_tests.blz" > /dev/null 2>&1 || {
    echo "FAIL: testgen itself errored on a union"; exit 1; }
grep -q "Shape\.Circle(0)" "$WORK/union_tests.blz" || {
    echo "FAIL: a payload variant not built through its constructor"; exit 1; }
grep -q "= Shape\.Empty$" "$WORK/union_tests.blz" || {
    echo "FAIL: a no-payload variant not written as the bare Shape.Empty"; exit 1; }
grep -q "case Shape\.Label(_)" "$WORK/union_tests.blz" || {
    echo "FAIL: a variant pattern not written case Shape.Label(...)"; exit 1; }
grep -qE "Shape_[A-Z]|tag: |\.payload\." "$WORK/union_tests.blz" && {
    echo "FAIL: generated union tests use the retired spelling or build a union by hand"; exit 1; }
OUT=$("$BLITZC" run "$WORK/union_tests.blz" 2>&1) || {
    echo "FAIL: generated union tests were rejected"; echo "$OUT"; exit 1; }

# ── 7. What a restated clause names comes with it ────────────────────────────
# A stub repeats its function's `require` clauses, and a clause may name what
# the file does not declare: a helper (which calls another, which builds a
# struct and reads a const), a const, a method of a std/ module outside the
# prelude. The file used to declare only the stub, so `require helper(m) >= 0`
# made it fail with E_UNKNOWN_FN. A union's re-emitted payload names a struct
# the same way. Each is carried: copied from the source, or imported.
cat > "$WORK/carry.blz" <<'EOF'
import "std/math.blz"

const FLOOR: i64 = 2

struct Pair
    a: i64
    b: i64 = FLOOR
end

fn Pair_sum(p: *Pair) -> i64
    return p.a + p.b
end

fn inner(n: i64) -> i64
    const p: Pair = Pair { a: n }
    return p.sum() - FLOOR
end

fn helper(n: i64) -> i64
    return inner(n)
end

machine Door
    state Closed
    state Off terminal
    on shutdown: Closed -> Off
end

struct Holder
    d: Door
end

union Shape
    At(Pair)
    Held(Holder)
    Empty
end

fn f(n: i64, m: i64) -> i64
    require n > 0
    require helper(m) >= 0
    require n.abs() < 1000
    require m >= FLOOR - 2
    return n
end

fn main()
    println(f(3, 1))
    const s = Shape.Empty
    println(s.tag == Shape.Empty)
end
EOF
"$BLITZC" testgen "$WORK/carry.blz" "$WORK/carry_tests.blz" > /dev/null 2>&1 || {
    echo "FAIL: testgen refused a program whose clauses name a helper, a const and a std method"; exit 1; }
for want in '^fn helper\(n: i64\) -> i64$' '^fn inner\(n: i64\) -> i64$' '^const FLOOR: i64 = 2$' \
            '^struct Pair$' '^fn Pair_sum\(p: \*Pair\) -> i64$' '^import "std/math.blz"$'; do
    grep -qE "$want" "$WORK/carry_tests.blz" || {
        echo "FAIL: the generated file does not carry what its clauses name: no line matching $want"
        cat "$WORK/carry_tests.blz"; exit 1; }
done
# A struct payload is built with the struct's empty literal; a struct holding a
# machine has none (a machine names its state), so its variant gets no test
# rather than one that does not compile.
grep -q "Shape\.At(Pair {})" "$WORK/carry_tests.blz" || {
    echo "FAIL: a struct payload is not built with its empty literal"; exit 1; }
grep -q "test_Shape_variant_Held" "$WORK/carry_tests.blz" && {
    echo "FAIL: a variant whose payload cannot be built got a test"; exit 1; }
"$BLITZC" "$WORK/carry_tests.blz" "$WORK/carry_tests.c" > /dev/null 2>&1 || {
    echo "FAIL: the generated file with carried declarations did not compile"
    "$BLITZC" "$WORK/carry_tests.blz" "$WORK/carry_tests.c"; exit 1; }
gcc $BLZ_CSEM -I "$REPO/lib" "$WORK/carry_tests.c" -o "$WORK/carry_tests" -lm -w || {
    echo "FAIL: gcc rejected the generated file with carried declarations"; exit 1; }
RUN=$("$WORK/carry_tests" 2>&1) || {
    echo "FAIL: the generated tests with carried declarations did not all pass"; echo "$RUN"; exit 1; }

# ── 8. A carried import nothing uses is not written ──────────────────────────
# Carrying is by name, so a parameter named like a std/math function reaches
# that module too; the import it would add is unused, and the generator drops
# what the checker reports unused before writing the file.
cat > "$WORK/prune.blz" <<'EOF'
import "std/math.blz"

fn g(max: i64) -> i64
    require max > 0
    return max
end

fn main()
    const x: f64 = 2.0
    println(x.sqrt())
    println(g(3))
end
EOF
"$BLITZC" testgen "$WORK/prune.blz" "$WORK/prune_tests.blz" > /dev/null 2>&1 || {
    echo "FAIL: testgen refused a parameter named like a std function"; exit 1; }
grep -q '^import' "$WORK/prune_tests.blz" && {
    echo "FAIL: an import nothing in the generated file uses was written"; exit 1; }
OUT=$("$BLITZC" run "$WORK/prune_tests.blz" 2>&1) || {
    echo "FAIL: the pruned generated file was rejected"; echo "$OUT"; exit 1; }

# ── 9. Every Error a generated file builds has a kind ────────────────────────
# A generated file is read as an example, and an Error of a text alone is one
# that no caller can tell from another. The union's arms build one each.
grep -q 'return Error(AssertError\.Failed, "' "$WORK/union_tests.blz" || {
    echo "FAIL: the arm of a wrong variant does not fail with a kind"; exit 1; }
for f in multi simple contract union carry prune; do
    OUT=$("$BLITZC" run "$WORK/${f}_tests.blz" 2>&1) || {
        echo "FAIL: ${f}_tests.blz builds an Error that has no kind"; echo "$OUT"; exit 1; }
done

# ── 10. A machine is carried whole, and its contracted arms are fired ────────
# The copy of a machine used to leave out every arm with parameters or a
# contract. Where one was the only way out of a state, the verifier refused the
# file (V001, V002, V003); where it wasn't, no test fired it, and nothing said so.
# $1 the program, $2 how many tests pass: generates, compiles, links and runs it.
runs() {
    "$BLITZC" testgen "$WORK/$1.blz" "$WORK/$1_tests.blz" > "$WORK/$1.out" 2>&1 || {
        echo "FAIL: testgen refused $1.blz"; cat "$WORK/$1.out"; exit 1; }
    "$BLITZC" "$WORK/$1_tests.blz" "$WORK/$1_tests.c" > "$WORK/$1.log" 2>&1 || {
        echo "FAIL: the tests generated for $1.blz do not compile"; cat "$WORK/$1.log"; exit 1; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$WORK/$1_tests.c" -o "$WORK/$1_tests" -lm -w || {
        echo "FAIL: gcc rejected the tests generated for $1.blz"; exit 1; }
    RUN=$("$WORK/$1_tests" 2>&1) || {
        echo "FAIL: the tests generated for $1.blz do not pass"; tail -20 <<< "$RUN"; exit 1; }
    grep -q "test result: ok. $2 passed; 0 failed" <<< "$RUN" || {
        echo "FAIL: expected $2 tests of $1.blz to pass"; tail -3 <<< "$RUN"; exit 1; }
}
has() { grep -qxF -- "$2" "$WORK/$1_tests.blz" || {
    echo "FAIL: no line '$2' in the tests of $1.blz"; cat "$WORK/$1_tests.blz"; exit 1; }; }
lacks() { if grep -qF -- "$2" "$WORK/$1_tests.blz"; then echo "FAIL: '$2' in the tests of $1.blz"; exit 1; fi; }

cat > "$WORK/only.blz" <<'EOF'
machine M
    state A
    state B
    state Done terminal
    on go(k: i64): A -> B
        require k > 0
    end
    on finish: B -> Done
end

fn main()
    mut m = M { state: M.A }
    _ = m.go(1)
end
EOF
runs only 3
has only '    on go(k: i64): A -> B'
has only '        require k > 0'
has only 'test "test_M_path_Done"'
has only '    m.go(1)?'

# One arm for each kind of parameter that a value can be written for, and what
# the clauses name comes with the machine.
cat > "$WORK/rich.blz" <<'EOF'
const LIMIT: i64 = 40

enum Color
    Red
    Blue
end

struct Point
    x: i64
    y: i64
end

machine Door
    state Open
    state Shut terminal
    on shut: Open -> Shut
end

machine Job
    state A
    state B
    state C
    state D
    state E
    state F
    state Done terminal
    on go(k: i64, small: u8): A -> B
        require k * 2 == LIMIT + 2
        require small > 200 and k != 3
        ensure self.state == Job.B and old(self.state) == Job.A
    end
    on paint(c: Color, name: string): B -> C
        require c == Color.Blue
        require name.length > 5
    end
    on rate(f: f64, off: bool): C -> D
        require f > 0.25 and f <= 0.5
        require not off
    end
    on pass(p: Point, d: Door): D -> E
        require d.state == Door.Shut
    end
    on spin(n: i32): E -> E
        require n < -5
    end
    on tag(s: string): E -> F
        require s.eq("hot")
    end
    on last(p: *Point): F -> Done
        require p == null
    end
end

fn main()
end
EOF
runs rich 38
# EVIDENCE(machines-testgen-standalone): the consts, enum, struct and machine that the arms name come with it
has rich 'const LIMIT: i64 = 40'
# EVIDENCE(machines-testgen-dropped-arm): an arm is fired with arguments its contract holds of
has rich '    m.go(21, 201)?'
has rich '    m.paint(Color.Blue, "xxxxxx")?'
has rich '    m.pass(Point {}, Door { state: Door.Shut })?'
has rich '    m.tag("hot")?'
has rich '    m.last(null)?'
# EVIDENCE(machines-testgen-selfloop): a self-loop test is written and passes
has rich 'test "test_Job_cycle_spin_at_E"'
lacks rich '// Not generated'

# What no argument satisfies, what cannot be read, and what has no value to
# write get their reason in the file, and so does a state only they lead to.
cat > "$WORK/left.blz" <<'EOF'
fn valid(k: i64) -> bool
    return k > 3
end

machine M
    state A
    state B
    state C terminal
    state D
    state Z terminal
    on go(k: i64): A -> B
        require k > 5 and k == 3 - k
    end
    on ask(k: i64): A -> C
        require valid(k)
    end
    on fill(v: Vec<i64>): A -> C
        require v.length > 0
    end
    on wrong: A -> C
        require self.state == M.B
    end
    on fin: B -> C
    on side: A -> D
    on stop: D -> Z
end

union U
    Vs(Vec<i64>)
    N(i64)
end

fn main()
end
EOF
runs left 9
grep -qE '^// Not generated: a test that fires `M.go\(k: i64\)`: none of the [0-9]+ combinations of arguments tried satisfies `require k > 5 and k == 3 - k`$' "$WORK/left_tests.blz" || {
    echo "FAIL: the reason of a contract that no argument satisfies"; grep '^// Not' "$WORK/left_tests.blz"; exit 1; }
# EVIDENCE(machines-testgen-dropped-arm): where none is found, the file says which test and why
has left '// Not generated: a test that fires `M.ask(k: i64)`: whether `require valid(k)` holds cannot be read from its text'
has left '// Not generated: a test that fires `M.fill(v: Vec<i64>)`: no value of the type `Vec<i64>` of its parameter `v` can be written here'
has left '// Not generated: a test that fires `M.wrong`: its contract does not hold there: `require self.state == M.B`'
# EVIDENCE(machines-testgen-left-state): a state only such an event leads to gets no test, and the file says so
has left '// Not generated: a test in the state `M.B`: the way to it fires `go(k: i64)`, which no test does'
has left "// Not generated: a test of the variant \`U.Vs\`: no value of its payload's type \`Vec<i64>\` can be written here"
has left 'fn valid(k: i64) -> bool'
# (An event asks for its state before it asks for its contract, so a test may
# still fire one of these where it is refused.)
has left 'test "test_M_invalid_ask_from_D"'
grep -q ' left out, each with its reason in the file)$' "$WORK/left.out" || {
    echo "FAIL: the summary does not say that tests were left out"; cat "$WORK/left.out"; exit 1; }
"$BLITZC" testgen "$WORK/left.blz" "$WORK/left_json.blz" --json 2>/dev/null > "$WORK/left.json"
python3 - "$WORK/left.json" <<'EOF' || { echo "FAIL: the JSON report's left_out"; cat "$WORK/left.json"; exit 1; }
import json, sys
left = json.load(open(sys.argv[1]))["test_generation"]["left_out"]
assert {"test": "a test that fires `M.ask(k: i64)`", "reason": "whether `require valid(k)` holds cannot be read from its text"} in left, left
EOF

# What is written holds when it runs: a struct's empty literal where no invariant
# is in its zero and std/ doesn't declare it, a constant read where it stands,
# and no comparison of an `f32`, which holds the nearest value of 24 bits. $1 the
# program, $2 how many tests pass, $3 the declarations, $4 the arm's head, $5 its clause.
arm() {
    printf '%s\n' "$3" "machine Mm" "    state Aa" "    state Bb" "    state Cc terminal" "    $4: Aa -> Bb" "$5" "    end" \
        "    on fin: Bb -> Cc" "    on quit: Aa -> Cc" "    on alt: Aa -> Bb" "end" "" "fn main()" "end" > "$WORK/$1.blz"
    runs "$1" "$2"
}
PT='struct Pt
    x: i64
    invariant x > 0
end'
no_value() { has "$1" "// Not generated: a test that fires \`Mm.go($2: $3)\`: no value of the type \`$3\` of its parameter \`$2\` can be written here"; lacks "$1" "$3 {}"; }
arm invariant 4 "$PT" 'on go(p: Pt)' ''
no_value invariant p Pt
arm invariant_asked 4 "$PT" 'on go(p: Pt)' '        require p.x > 3'
no_value invariant_asked p Pt
arm invariant_held 4 "$PT
struct Out
    p: Pt
    n: i64
end" 'on go(q: Out)' ''
no_value invariant_held q Out
arm of_std 4 '' 'on go(o: StringBuilder)' ''
no_value of_std o StringBuilder
arm plain_struct 5 'struct Row
    n: i64
    v: Vec<i64>
end' 'on go(r: Row)' ''
has plain_struct '    m.go(Row {})?'
arm constant 5 'const k: i64 = -100
const LIM: i64 = k + 1' 'on go(k: i64)' '        require LIM > k'
has constant '    m.go(-100)?'
unread() { has "$1" "// Not generated: a test that fires \`Mm.go(x: $2)\`: whether \`$3\` holds cannot be read from its text"; }
arm f32_rounds 5 '' 'on go(x: f32)' '        require x > 16777216.0'
unread f32_rounds f32 'require x > 16777216.0'
arm f32_constant 5 'const TEN: f32 = 0.1' 'on go(x: f64)' '        require x == TEN'
unread f32_constant f64 'require x == TEN'
arm f64_constant 5 'const TEN: f64 = 0.1' 'on go(x: f64)' '        require x == TEN'
has f64_constant '    m.go(0.1)?'
# A union's payload is written by the same rule.
printf '%s\n' "$PT" 'union U' '    A(Pt)' '    B' 'end' 'union V' '    C(StringBuilder)' '    D(i64)' 'end' '' 'fn main()' 'end' > "$WORK/payload.blz"
runs payload 2
has payload "// Not generated: a test of the variant \`U.A\`: no value of its payload's type \`Pt\` can be written here"
has payload "// Not generated: a test of the variant \`V.C\`: no value of its payload's type \`StringBuilder\` can be written here"

# ── 11. A path is as long as the machine makes it ────────────────────────────
# Past 64 events the path test was left out in silence, and an invalid-event
# test asserted a state that it had not walked to.
python3 - "$WORK/long.blz" <<'EOF'
import sys
n = 70
arms = "".join(f"    on e{i}: S{i} -> S{i+1}\n" for i in range(n - 1))
states = "".join(f"    state S{i}\n" for i in range(n))
open(sys.argv[1], "w").write(f"machine Long\n{states}    state Off terminal\n{arms}    on fin: S{n-1} -> Off\nend\n\nfn main()\nend\n")
EOF
"$BLITZC" testgen "$WORK/long.blz" "$WORK/long_tests.blz" > /dev/null 2>&1 || {
    echo "FAIL: testgen refused a chain of 70 states"; exit 1; }
# EVIDENCE(machines-testgen-path): a chain of 70 states has its path test
python3 - "$WORK/long_tests.blz" <<'EOF' || { echo "FAIL: a generated test asserts a state that it does not walk to"; exit 1; }
import re, sys
tests = re.findall(r'^test "([^"]+)"\n(.*?)^end$', open(sys.argv[1]).read(), re.M | re.S)
assert any(name == "test_Long_path_Off" for name, _ in tests)
assert len(tests) == 1 + 70 * 69, len(tests)
for name, body in tests:
    at = 0
    for ev in re.findall(r"^    m\.(\w+)\(\)\?$", body, re.M):
        assert ev == ("fin" if at == 69 else f"e{at}"), (name, ev, at)
        at += 1
    said = re.search(r"assert\(m\.state == Long\.(\w+)\)", body).group(1)
    assert said == ("Off" if at == 70 else f"S{at}"), (name, said, at)
EOF

echo "pass: testgen output compiles and uses the canonical spelling"
