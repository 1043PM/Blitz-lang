#!/usr/bin/env bash
# A `match` on a struct whose arms name the members of its enum fields covers it where each
# combination has an arm (TC_cover_all). A large table of arms is told so, one with a combination left out is
# refused, and one that nobody can look through in the time of a compile is refused with a text that
# says that, and not that a value has no arm: here the arms say that 8 pigeons don't fit into 7 holes, which
# they do cover. With a `case _` it compiles.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_match_cover.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1

python3 - <<'PY'
def program(name, fields, arms, last="", body="", does="return {i}", then=""):
    s = "enum Two\n    A\n    B\nend\nstruct S\n" + "".join(f"    k{i}: Two\n" for i in range(fields)) + "end\n"
    s += "fn number(s: S) -> i64\n" + body + "    match s\n"
    s += "".join("        case S { " + ", ".join(f"k{k}: Two.{m}" for k, m in arm) + f" }} => " + does.replace("{i}", str(i)) + "\n" for i, arm in enumerate(arms))
    s += last + "    end\n" + then + "end\nfn main()\n    println(number(S { " + ", ".join(f"k{i}: Two.B" for i in range(fields)) + " }))\nend\n"
    open(name + ".blz", "w").write(s)

table = [[(k, "AB"[i >> k & 1]) for k in range(10)] for i in range(1024)]
program("table", 10, table)
program("hole", 10, table[:-1])
# Field `7 * p + h` is A where pigeon p isn't in hole h.
at = lambda p, h: 7 * p + h
arms = [[(at(p, h), "A") for h in range(7)] for p in range(8)]
arms += [[(at(p, h), "B"), (at(q, h), "B")] for h in range(7) for p in range(8) for q in range(p + 1, 8)]
program("pigeons", 56, arms)
program("pigeons_rest", 56, arms, "        case _ => return 9999\n")
# The same `match` as a statement.
program("assigned", 56, arms, "", "    mut n: i64\n", "n = {i}", "    return n\n")
program("assigned_table", 10, table, "", "    mut n: i64\n", "n = {i}", "    return n\n")
program("released", 56, arms, "", "    mut a = Arena.new(64)\n", "a.destroy()", "    return 1\n")
PY

fails=0
# expect NAME TEXT: NAME.blz is refused with TEXT, or, where TEXT is empty, compiles.
expect() {
    local out rc
    out="$(timeout 60 "$BLITZC" run "$1.blz" "$1.c" 2>&1)"; rc=$?
    if [ -z "$2" ] && [ "$rc" = 0 ]; then return; fi
    if [ -n "$2" ] && [ "$rc" = 1 ] && grep -qF -- "$2" <<<"$out"; then return; fi
    echo "FAIL $1: exit $rc: $(printf '%s' "$out" | head -1 | cut -c1-200)"
    fails=$((fails + 1))
}
expect table ""
expect hole "Match on a 'S' is not exhaustive"
expect pigeons "E_MATCH_EXHAUSTIVE: Match on a 'S' has too many combinations of its fields to look through, so whether each has an arm isn't known."
expect pigeons_rest ""
# As a statement it is refused as well (#2254), and nothing is said of a path past its arms.
expect assigned "E_MATCH_EXHAUSTIVE: Match on a 'S' has too many combinations of its fields to look through"
expect assigned_table ""
expect released "E_MATCH_EXHAUSTIVE: Match on a 'S' has too many combinations of its fields to look through"
[ "$fails" = 0 ] || exit 1
echo "PASS: a table of 1024 arms, one with a hole, and arms that are too many to look through, as a value and as a statement"
