#!/usr/bin/env bash
# A contract's comparison is decided at 64 bits where that is exact, and in 128
# where it is not (CodeGen_emit_wide_fails): the two are one answer.
#
# A program of clauses is generated: every comparison operator, over sums,
# differences, products and negations of values at the edges of each integer
# type — MIN, MAX, a u64 past i64's MAX, a sum that leaves 64 bits and comes
# back. What each clause is worth is computed here, in Python's integers, which
# have no width. Then, in the build that ships and in one that evaluates every
# comparison both ways (-D__BLZ_CONTRACT_BOTH), a clause that is true lets its
# call return, and one that is false stops it with the two exact values.
#
# Needs the api_test shape: a violated clause ends the process, and the second
# build is one of the emitted C.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
# Some generated clauses can never hold or never fail (`a == a - 1`): a warning in
# a build, and an error under the BLITZ_VERIFY_STRICT=1 that `blz check` exports.
unset BLITZ_VERIFY_STRICT
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/gen.py" <<'PY'
import random, sys
out, CALLS = sys.argv[1], int(sys.argv[2])   # calls of each clause
R = random.Random(1234)
I, U = 2**63, 2**64
VAL = {"i64": [-I, -I + 1, -2**32, -1, 0, 1, 2, 2**31, 2**32, I - 2, I - 1],
       "u64": [0, 1, 2, 2**32, I - 1, I, I + 1, U - 2, U - 1],
       "i32": [-2**31, -1, 0, 1, 2**31 - 1], "u32": [0, 1, 2**31, 2**32 - 1], "u8": [0, 1, 255]}
CMP = {"<": int.__lt__, "<=": int.__le__, ">": int.__gt__, ">=": int.__ge__, "==": int.__eq__, "!=": int.__ne__}
# (text, value) of a side over a, b, c of one type; a u64 stands beside no signed value (E_MIXED_SIGN)
SIDE = [("a", lambda a, b, c: a), ("b", lambda a, b, c: b), ("a + b", lambda a, b, c: a + b), ("a - b", lambda a, b, c: a - b),
        ("b * c", lambda a, b, c: b * c), ("a * a", lambda a, b, c: a * a), ("a + b - c", lambda a, b, c: a + b - c),
        ("a - b + c", lambda a, b, c: a - b + c), ("a + 1", lambda a, b, c: a + 1), ("a - 1", lambda a, b, c: a - 1),
        ("a * 2 - b", lambda a, b, c: a * 2 - b), ("-a", lambda a, b, c: -a), ("-a - b", lambda a, b, c: -a - b),
        ("(a + b) * 2", lambda a, b, c: (a + b) * 2), ("a / 3 + b", None), ("a % 7", None)]
def quo(a, n):
    q = abs(a) // n
    return q if a >= 0 else -q
SIDE[-2] = ("a / 3 + b", lambda a, b, c: quo(a, 3) + b)
SIDE[-1] = ("a % 7", lambda a, b, c: a - 7 * quo(a, 7))
fns, calls, want = [], [], []
n = 0
for ty in VAL:
    for l, lf in SIDE:
        for r, rf in SIDE:
            if l == r or (ty[0] == "u" and "-a" in (l[:2], r[:2])): continue
            op = R.choice(list(CMP))
            form = R.randrange(3)
            clause = f"{l} {op} {r}"
            if form == 1: clause = f"d and {clause}"
            if form == 2: clause = f"d == false or {clause}"
            fns.append(f"fn clause{n}(a: {ty}, b: {ty}, c: {ty}, d: bool) -> bool\n    require {clause}\n    return d\nend")
            for _ in range(CALLS):
                a, b, c = (R.choice(VAL[ty]) for _ in "abc")
                x, y = lf(a, b, c), rf(a, b, c)
                if max(abs(x), abs(y)) >= 2**127: continue
                holds = CMP[op](x, y)
                def lit(v):
                    if v == -I: return "0 - 9223372036854775807 - 1"
                    return str(v) if v >= 0 else f"0 - {-v}"
                calls.append(f"    if n == {len(want)} or (n < 0 and {'true' if holds else 'false'}) println(clause{n}({lit(a)}, {lit(b)}, {lit(c)}, true)) end")
                want.append("ok" if holds else (f"precondition: {l} {op} {r} ({x} {op} {y})" if form == 0 else "precondition: "))
            n += 1
G = 60   # a function of thousands of calls is slow to compile
parts = [calls[i:i + G] for i in range(0, len(calls), G)]
with open(out + "/p.blz", "w") as f:
    f.write("\n\n".join(fns) + "\n")
    for i, p in enumerate(parts): f.write(f"\nfn part{i}(n: i64)\n" + "\n".join(p) + "\nend\n")
    f.write("\nfn main()\n    mut arena = Arena.new(4096)\n    defer arena.destroy()\n    const line: string = Stdin.readLine(&arena, 64) ?? \"0\"\n    const n: i64 = line.trim(&arena).toInt() ?? 0\n")
    for i in range(len(parts)): f.write(f"    part{i}(n)\n")
    f.write("end\n")
open(out + "/want", "w").write("\n".join(want) + "\n")
PY
cat > "$TMP/run.py" <<'PY'
import subprocess, sys
from concurrent.futures import ThreadPoolExecutor
exe, want = sys.argv[1], open(sys.argv[2]).read().splitlines()
def once(n): return subprocess.run([exe], input=f"{n}\n", capture_output=True, text=True, timeout=60)
bad = []
p = once(-1)
if p.returncode or p.stdout.count("true") != want.count("ok"): bad.append(f"the clauses that hold, in one run: rc={p.returncode}, {p.stdout.count('true')} of {want.count('ok')} returned: {p.stderr.strip()[:200]}")
no = [i for i, w in enumerate(want) if w != "ok"]
with ThreadPoolExecutor(4) as ex:
    for i, p in zip(no, ex.map(once, no)):
        if p.returncode == 0 or not p.stderr.startswith(want[i]): bad.append(f"case {i}: wanted `{want[i]}`, got rc={p.returncode} `{p.stderr.strip()[:200]}`")
print(f"{len(want)} calls, {len(no)} of them of a false clause, {len(bad)} wrong"); print("\n".join(bad[:5]))
sys.exit(bool(bad) or not no or len(no) == len(want))
PY
python3 "$TMP/gen.py" "$TMP" "${BLITZ_CONTRACT_CALLS:-1}" || fail "the generator"
"$BLITZC" "$TMP/p.blz" "$TMP/p.c" > "$TMP/fe.log" 2>&1 || { head -5 "$TMP/fe.log"; fail "the front end refused the program"; }
build() { gcc $BLZ_CSEM -I "$REPO/lib" "$1" -o "$2" -O0 -lm -w "${@:3}" || fail "gcc refused $1"; }
build "$TMP/p.c" "$TMP/ships"
python3 "$TMP/run.py" "$TMP/ships" "$TMP/want" || fail "the build that ships"
build "$TMP/p.c" "$TMP/both" -D__BLZ_CONTRACT_BOTH
python3 "$TMP/run.py" "$TMP/both" "$TMP/want" || fail "the build that evaluates both ways"

# Non-vacuity: with a step's overflow not asked, both builds must be found wrong.
grep -qE '__blz_o[0-9]+ \|\| ' "$TMP/p.c" || fail "no clause of the program is decided at 64 bits"
sed -E 's/__blz_o[0-9]+ \|\| //g' "$TMP/p.c" > "$TMP/deaf.c"
build "$TMP/deaf.c" "$TMP/deaf"
python3 "$TMP/run.py" "$TMP/deaf" "$TMP/want" > /dev/null && fail "a build deaf to overflow was not told from the right one"
build "$TMP/deaf.c" "$TMP/deaf_both" -D__BLZ_CONTRACT_BOTH
python3 "$TMP/run.py" "$TMP/deaf_both" "$TMP/want" > "$TMP/deaf.log"   # (it finds wrong ones, so it fails)
grep -q "contract: shown true at 64 bits, and false exactly" "$TMP/deaf.log" || fail "the build that evaluates both ways did not tell the difference"

echo "PASS api_test_contract_both.sh"
