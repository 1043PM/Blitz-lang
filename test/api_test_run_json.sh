#!/usr/bin/env bash
# `blz run --json` / `blz <file> --json` must emit the SAME structured diagnostic
# document `api` mode emits — for every stage that can fail: parse, typecheck,
# and the GCC backend — and must exit non-zero on each. Before this, a parse or
# semantic error printed nothing at all and a backend failure printed an opaque
# {"error": "GCC backend compilation failed"} with no code, line, or fix.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC=$(realpath "$1")
ROOT=$(pwd)
ENGINE="$ROOT/blitz.sh"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_run_json_test.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

OUT=""
RC=0
run_json() { # $1 = .blz file, rest = extra argv
    local f="$1"; shift
    OUT=$("$ENGINE" run "$f" --json "$@" 2>/dev/null) && RC=0 || RC=$?
}

# Every failing stage must satisfy the same contract, so assert it once.
# $1 = label, $2 = expected phase, $3 = expected code — the code the diagnostic
# was reported with, never a per-phase one (section 6 holds that for every stage)
# EVIDENCE(arch-errorlist): parse and type errors come out as one JSON document
assert_failure_shape() {
    local label="$1" phase="$2" code="$3"
    [ "$RC" -ne 0 ] || fail "$label: exit code must be non-zero, got $RC" "$OUT"
    echo "$OUT" | jq -e . > /dev/null 2>&1 || fail "$label: stdout is not valid JSON" "$OUT"
    echo "$OUT" | jq -e '.success == false' > /dev/null || fail "$label: success must be false" "$OUT"
    echo "$OUT" | jq -e --arg p "$phase" '.phase == $p' > /dev/null || fail "$label: wrong phase" "$OUT"
    echo "$OUT" | jq -e '.errors | length > 0' > /dev/null || fail "$label: errors array is empty" "$OUT"
    echo "$OUT" | jq -e --arg c "$code" '.errors[0].code == $c' > /dev/null || fail "$label: wrong code" "$OUT"
    echo "$OUT" | jq -e '(.errors[0].line | type) == "number" and .errors[0].line > 0' > /dev/null \
        || fail "$label: errors[0].line must be a positive source line" "$OUT"
    echo "$OUT" | jq -e '.errors[0].message | length > 0' > /dev/null || fail "$label: empty message" "$OUT"
    # The agent-facing repair-loop keys the api mode already guarantees.
    echo "$OUT" | jq -e 'has("fix_order") and has("independent_groups")' > /dev/null \
        || fail "$label: missing fix_order / independent_groups" "$OUT"
}

# ── 1. Parse error ────────────────────────────────────────────────────────────
cat > "$DIR/parse_bad.blz" <<'EOF'

fn main()
    const x =
end
EOF
run_json "$DIR/parse_bad.blz"
assert_failure_shape "parse" "syntax" "E_SYNTAX"
echo "$OUT" | jq -e '.errors[0].file | endswith("parse_bad.blz")' > /dev/null \
    || fail "parse: error must name the source file" "$OUT"

# ── 2. Semantic error ─────────────────────────────────────────────────────────
cat > "$DIR/sem_bad.blz" <<'EOF'

fn main()
    const n: i64 = 1
    const s: string = "x"
    println(n + s)
end
EOF
run_json "$DIR/sem_bad.blz"
assert_failure_shape "typecheck" "typecheck" "T044"
echo "$OUT" | jq -e '[.errors[] | select(has("fix"))] | length > 0' > /dev/null \
    || fail "typecheck: no error carried a fix object" "$OUT"

# ── 3. GCC backend error ──────────────────────────────────────────────────────
# This section used to compile a construct the front end missed, so that GCC
# rejected it — and it was swapped SIX times, each time by the check that closed
# the previous escape. It was `const x: i64 = "not an int"` until T047; a struct
# literal with a mistyped field until T053; a machine event called without its
# `&` until events had signatures; an author `fn apply__clo0` until
# E_RESERVED_NAME / E_DUP_GENERATED (#60); a local named `errno` until T046 read
# the C environment's names (#89); an FFI declaration outside std/ with the
# wrong arity until E_FFI_REDECL / E_FFI_SIGNATURE (#92). No construct the front
# end accepts is known to reach GCC now, so this section asserts exactly that —
# every one of those fixtures is a Blitz diagnostic — and drives the gcc-report
# path some other honest way.
assert_front_end_rejects() { # $1 = label, $2 = .blz file
    run_json "$2"
    [ "$RC" -ne 0 ] || fail "$1: the front end accepted a program that used to reach GCC" "$OUT"
    echo "$OUT" | jq -e '.phase != "gcc"' > /dev/null \
        || fail "$1: reached GCC again — a front-end check regressed (or swap this fixture back in)" "$OUT"
}
cat > "$DIR/gcc_was_t047.blz" <<'EOF'

fn main()
    const x: i64 = "not an int"
    println(x)
end
EOF
assert_front_end_rejects "T047 fixture" "$DIR/gcc_was_t047.blz"
cat > "$DIR/gcc_was_t053.blz" <<'EOF'

struct P
    x: i64
end

fn main()
    const p = P { x: "not an int" }
    println(p.x)
end
EOF
assert_front_end_rejects "T053 fixture" "$DIR/gcc_was_t053.blz"
cat > "$DIR/gcc_was_event.blz" <<'EOF'

machine Light
    state Red
    state Off terminal
    on stop: Red -> Off
end

fn main()
    mut t = Light { state: Light.Red }
    const r = Light_stop(t)
    println(r.ok)
end
EOF
assert_front_end_rejects "machine-event fixture" "$DIR/gcc_was_event.blz"
cat > "$DIR/gcc_was_generated.blz" <<'EOF'

fn apply(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end

fn apply__clo0(n: i64) -> i64
    return n
end

fn main()
    println(apply(1, fn(n: i64) -> i64
        return n
    end))
end
EOF
assert_front_end_rejects "generated-name fixture (#60)" "$DIR/gcc_was_generated.blz"
cat > "$DIR/gcc_was_errno.blz" <<'EOF'

fn main()
    const errno: i64 = 1
    println(errno)
end
EOF
assert_front_end_rejects "libc-macro fixture (#89)" "$DIR/gcc_was_errno.blz"
cat > "$DIR/gcc_was_ffi.blz" <<'EOF'

fn sqrt_f64(x: f64, y: f64) -> f64
end

fn main()
    println(sqrt_f64(1.0, 2.0))
end
EOF
assert_front_end_rejects "FFI-declaration fixture (#92)" "$DIR/gcc_was_ffi.blz"

# The gcc-report path itself: make GCC reject a program the front end accepts,
# from outside the compiler. A `gcc` first on PATH runs the real one with one
# more header forced in, which `#pragma GCC poison`s an identifier the program
# writes — so GCC reports a genuine error at the author's own line, through the
# same #line map and the same report a real escape would take.
FAKE="$DIR/fakebin"
mkdir -p "$FAKE"
REAL_GCC=$(command -v gcc)
printf '#pragma GCC poison blz_poisoned_by_harness\n' > "$FAKE/poison.h"
printf '#!/bin/sh\nexec "%s" -include "%s" "$@"\n' "$REAL_GCC" "$FAKE/poison.h" > "$FAKE/gcc"
chmod +x "$FAKE/gcc"
cat > "$DIR/gcc_bad.blz" <<'EOF'

fn main()
    const blz_poisoned_by_harness: i64 = 1
    println(blz_poisoned_by_harness)
end
EOF
OUT=$(PATH="$FAKE:$PATH" "$ENGINE" run "$DIR/gcc_bad.blz" --json 2>/dev/null) && RC=0 || RC=$?
assert_failure_shape "gcc" "gcc" "B001"
# The #line map means GCC's own diagnostic names the .blz source, at the line
# the author wrote, not output.c.
echo "$OUT" | jq -e '.errors[0].file | endswith("gcc_bad.blz")' > /dev/null \
    || fail "gcc: error must be located in the .blz source, not the generated C" "$OUT"
echo "$OUT" | jq -e '.errors[0].line == 3' > /dev/null \
    || fail "gcc: error must be at the author's line (3)" "$OUT"
echo "$OUT" | jq -e '.raw | length > 0' > /dev/null \
    || fail "gcc: raw compiler output must be preserved" "$OUT"

# ── 3b. Codegen diagnostics must go THROUGH the JSON channel ──────────────────
# Seven codegen sites used to print prose with __print_str__ instead of calling
# CodeGen_error, which routes on is_json_mode. In --json they wrote "CodegenError
# at line N: ..." straight to stdout, ahead of the document, so the very output
# an agent is told to parse was not JSON. Verified: the pre-fix binary fails
# `jq .` on this exact input. A float HashMap key is the cheapest of the seven to
# trigger; if that rejection ever moves to the typechecker, swap in another
# CodeGen_error site (raw-pointer key, @derive(Hash)-less key, ambient-less
# `allocs` call) — this section must keep exercising the codegen channel.
cat > "$DIR/cg_bad.blz" <<'EOF'

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    mut h: HashMap<f64, i64> = HashMap_new<f64, i64>(&arena, 8)
    HashMap_insert<f64, i64>(&h, 1.5, 2)?
end
EOF
run_json "$DIR/cg_bad.blz"
assert_failure_shape "codegen" "codegen" "E_MAP_KEY"
echo "$OUT" | jq -e '.errors[0].message | contains("float HashMap keys")' > /dev/null \
    || fail "codegen: the diagnostic must be INSIDE the document, not printed beside it" "$OUT"
echo "$OUT" | jq -e '(.errors[0].fix.explanation | contains("use an integer, string, or @derive(Equal, Hash) struct key.")) and (.errors[0].fix.explanation | contains("hint:") | not)' > /dev/null \
    || fail "codegen: the bare hint must ride in the fix object without a leading hint: label" "$OUT"
# Raised inside std/hashmap.blz's generic body, it is reported at the program's
# line that instantiated `HashMap<f64, i64>` (5), naming the std/ line in the
# message — never at std's line, which its author cannot change.
echo "$OUT" | jq -e '.errors[0].file | endswith("cg_bad.blz")' > /dev/null \
    || fail "codegen: a diagnostic in a std/ generic body must be located in the program" "$OUT"
echo "$OUT" | jq -e '.errors[0].line == 5' > /dev/null \
    || fail "codegen: a diagnostic in a std/ generic body must be at the instantiating line (5)" "$OUT"
echo "$OUT" | jq -e '.errors[0].message | test("^E_MAP_KEY: in std/hashmap.blz:[0-9]+, of `HashMap<f64, i64>`")' > /dev/null \
    || fail "codegen: the message must keep its code first and name the std/ line and the instance" "$OUT"

# ── 4. Same contract on the compile-only path (no `run`) ──────────────────────
OUT=$("$ENGINE" "$DIR/sem_bad.blz" --json 2>/dev/null) && RC=0 || RC=$?
assert_failure_shape "compile-only typecheck" "typecheck" "T044"

# ── 5. Positive control: a good program still runs and exits 0 ────────────────
cat > "$DIR/good.blz" <<'EOF'

fn main()
    println("ok from blitz")
end
EOF
run_json "$DIR/good.blz"
[ "$RC" -eq 0 ] || fail "good: exit code must be 0, got $RC" "$OUT"
grep -q "ok from blitz" <<< "$OUT" || fail "good: program output missing" "$OUT"


# ── 6. Every phase: `code` is the diagnostic's own code ───────────────────────
# A diagnostic's code is one field in every form. The text form leads with it
# (`Syntax Error at f.blz:8: E_CASE_ARM: …`); the document carries it as
# `errors[].code` beside the same message, and the stage is `phase`. Each entry
# point (`run --json` and `api`) is asked for one fixture per stage — lexer,
# parser, typechecker (its own codes and the lifetime code it reports), the
# state-machine verifier, the lifetime checker, the contract verifier and
# codegen — and every error of every document must carry the code its message
# starts with, which is the expected one. A per-phase code (`S001`, `T001`, a
# `CG01` its message does not name) fails here.
cat > "$DIR/ph_lex.blz" <<'EOF'
fn main()
    const s: string = "abc
    println(s)
end
EOF
cat > "$DIR/ph_syntax.blz" <<'EOF'
union Shape
    Circle(i64)
    Empty
end

fn area(s: Shape) -> i64
    match s
        Shape.Circle(r) => return r
        case Shape.Empty => return 0
    end
end

fn main()
    println(area(Shape.Empty))
end
EOF
cat > "$DIR/ph_typecheck.blz" <<'EOF'
fn main()
    const x: i64 = nope(3)
    println(x)
end
EOF
cat > "$DIR/ph_tc_lifetime.blz" <<'EOF'
fn show()
    println(ambient.overflowed())
end

fn main()
    show()
end
EOF
cat > "$DIR/ph_verify.blz" <<'EOF'
machine Door
    state Closed
    state Open
    on open: Closed -> Open
end

fn main()
    mut d = Door { state: Door.Closed }
    d.open()?
end
EOF
cat > "$DIR/ph_lifetime.blz" <<'EOF'
struct Node
    n: i64
end

fn main()
    mut a = Arena.new(1024)
    mut n: *Node = Node.alloc(&a)
    a.destroy()
    println(n.n)
end
EOF
cat > "$DIR/ph_contract.blz" <<'EOF'
fn same(n: i64) -> i64
    ensure result == result
    return n
end

fn main()
    println(same(3))
end
EOF

# The invariant over one document: every entry's code is non-empty, is no
# per-phase code, and is the word its message starts with; the codes, in
# order, are the expected ones.
assert_own_codes() { # $1 = label, $2 = phase, $3 = the codes in order (space-separated)
    local label="$1" phase="$2" want="$3" got
    echo "$OUT" | jq -e . > /dev/null 2>&1 || fail "$label: stdout is not valid JSON" "$OUT"
    echo "$OUT" | jq -e --arg p "$phase" '.success == false and .phase == $p' > /dev/null \
        || fail "$label: expected a $phase failure" "$OUT"
    echo "$OUT" | jq -e '(.errors | length) > 0 and all(.errors[];
            (.code | length) > 0 and (.code as $c | .message | startswith($c + ":"))
            and (.code | IN("S001", "T001") | not))' > /dev/null \
        || fail "$label: an entry's code is not the code its message reports" "$OUT"
    got=$(echo "$OUT" | jq -r '[.errors[].code] | join(" ")')
    [ "$got" = "$want" ] || fail "$label: codes '$got', expected '$want'" "$OUT"
}

check_phase() { # $1 = fixture, $2 = phase, $3 = codes, $4 = api mode
    local f="$DIR/$1.blz"
    run_json "$f"
    assert_own_codes "run --json $1" "$2" "$3"
    OUT=$(printf '{"mode":"%s","source":"%s"}\n' "$4" "$f" | "$BLITZC" api 2>/dev/null) || true
    assert_own_codes "api $4 $1" "$2" "$3"
}

check_phase ph_lex         syntax    "E_UNTERMINATED_STRING E_SYNTAX" full
check_phase ph_syntax      syntax    "E_CASE_ARM"                     full
check_phase ph_typecheck   typecheck "E_UNKNOWN_FN"                   full
check_phase ph_tc_lifetime typecheck "L013"                           full
check_phase ph_verify      verify    "V002 V003 V003"                 full
check_phase ph_lifetime    verify    "L015"                           full
# One E_MAP_KEY per std/hashmap.blz function the program instantiates that
# hashes the key: insert, the grow path's re-insert, and the in-place rebuild.
check_phase cg_bad         codegen   "E_MAP_KEY E_MAP_KEY E_MAP_KEY"  full
# A vacuous clause fails a verdict — the api's `verify`, and a build under
# BLITZ_VERIFY_STRICT=1 — where a plain build only warns.
BLITZ_VERIFY_STRICT=1 check_phase ph_contract verify "E_CONTRACT_VACUOUS" verify

exit 0
