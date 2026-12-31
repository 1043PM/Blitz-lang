#!/usr/bin/env bash
# `blz mutate` refuses what it cannot judge (src/mutate.blz) — each refusal by
# its code, on a program small enough that the refusal is the run:
#
#   1. scope: E_MUTATE_SCOPE for a --decl that names nothing; a usage error
#      (an unknown flag, E_UNKNOWN_FLAG) exits 2
#   2. baseline: E_MUTATE_BASELINE for a program that does not build and for
#      output that disagrees with itself
#   3. schemata: a program that can see the coverage switch is not the same
#      program under it, so the schemata is refused (E_MUTATE_SCHEMATA) and
#      every mutant is built on its own
#   4. --suite measures a compiler: E_MUTATE_SUITE for a test file, and where
#      BLITZ_HOME has no test suite
#
# What the mutants ARE, and how each is judged, is test/api_test_mutate.sh.
# The refusals live here, apart from it, because each is reached in a second
# while that file takes half a minute to reach its last line: a code's check,
# disabled, is shown live by the first test that fails without it
# (tools/verifier_ablation.py), and that costs the test's whole run up to the
# assertion.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:-$REPO/build/blitzc}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
export BLITZ_HOME="$REPO"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_mutate_refusals.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
export XDG_CACHE_HOME="$TMP/cache"   # where mutate saves results
cd "$TMP" || exit 1

# mut <args...> -> JSON in $DOC, exit in $RC, stderr in err.txt
mut() { DOC="$("$BLITZC" mutate "$@" --json 2> err.txt)"; RC=$?; }

# ── 1. scope ────────────────────────────────────────────────────────────────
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
mut inc.blz --decl fn:nosuch
[ "$RC" = 2 ] || fail "1: an unknown --decl must exit 2, got $RC" "$DOC"
jq -e '.success == false and .error.code == "E_MUTATE_SCOPE"' <<< "$DOC" > /dev/null || fail "1: E_MUTATE_SCOPE" "$DOC"
mut inc.blz --nosuch
[ "$RC" = 2 ] && jq -e '.error.code == "E_UNKNOWN_FLAG"' <<< "$DOC" > /dev/null || fail "1: an unknown flag" "$DOC"

# ── 2. baseline ─────────────────────────────────────────────────────────────
cat > broken.blz <<'EOF'
fn f(n: i64) -> i64
    return nosuch(n)
end

test "f"
    assertEq(f(1), 1)?
end
EOF
mut broken.blz
[ "$RC" = 2 ] || fail "2: a program that does not build must exit 2, got $RC" "$DOC"
jq -e '.error.code == "E_MUTATE_BASELINE" and (.error.message | contains("typecheck"))' <<< "$DOC" > /dev/null || fail "2: E_MUTATE_BASELINE (build)" "$DOC"
cat > clock.blz <<'EOF'
fn twice(n: i64) -> i64
    return n * 2
end

fn main()
    println(twice(Time.monotonicMillis()))
end
EOF
mut clock.blz
[ "$RC" = 2 ] || fail "2: output that differs between two runs must exit 2, got $RC" "$DOC"
jq -e '.error.code == "E_MUTATE_BASELINE" and (.error.message | contains("differ"))' <<< "$DOC" > /dev/null || fail "2: E_MUTATE_BASELINE (nondeterministic)" "$DOC"

# ── 3. schemata ─────────────────────────────────────────────────────────────
cat > sees.blz <<'EOF'
import "std/os.blz"

fn half(n: i64) -> i64
    return n / 2
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(half(10))
    println(OS.getenv(&a, "BLITZ_MUTANT_COVER").length > 0)
end
EOF
mut sees.blz --fresh
jq -e '.summary.notes | any(startswith("E_MUTATE_SCHEMATA"))' <<< "$DOC" > /dev/null || fail "3: E_MUTATE_SCHEMATA" "$DOC"
jq -e '.summary.own_builds == .summary.mutants and .summary.killed > 0' <<< "$DOC" > /dev/null || fail "3: the refused schemata's mutants were not judged on their own" "$(jq -c '.summary' <<< "$DOC")"

# ── 4. --suite measures a compiler ──────────────────────────────────────────
# A test file is no compiler, and the suite is found through BLITZ_HOME.
# Both are asked where there is no suite to run: with the refusal off (the ablation gate, tools/verifier_ablation.py) the
# measure starts, and that of this checkout is a build of the whole compiler for each test file of src/, one a processor.
mkdir -p nohome
ln -s "$REPO/std" nohome/std
ln -s "$REPO/lib" nohome/lib
DOC="$(BLITZ_HOME="$PWD/nohome" "$BLITZC" mutate inc.blz --suite --json 2> err.txt)"; RC=$?
[ "$RC" = 2 ] && jq -e '.error.code == "E_MUTATE_SUITE" and (.error.message | contains("test` blocks"))' <<< "$DOC" > /dev/null || fail "4: --suite on a test file" "$DOC"
cat > prog.blz <<'EOF'
fn label(n: i64) -> string
    if n > 100 return "big" end
    return "small"
end

fn main()
    println(label(5))
end
EOF
DOC="$(BLITZ_HOME="$PWD/nohome" "$BLITZC" mutate prog.blz --suite --json 2> err.txt)"; RC=$?
[ "$RC" = 2 ] && jq -e '.error.code == "E_MUTATE_SUITE" and (.error.message | contains("BLITZ_HOME"))' <<< "$DOC" > /dev/null || fail "4: --suite where BLITZ_HOME has no test suite" "$DOC"

echo "PASS: blz mutate refusals — scope, usage, baseline (build, nondeterministic), schemata, --suite"
exit 0
