#!/usr/bin/env bash
#
# A call of a function that the compiler takes for one that never returns is followed by a
# stop (CodeGen_after_call, __blitz_returned_stop). No program can reach it, so each callee
# here is made to return in the emitted C, as it would were the compiler wrong about it: the
# program stops at the call, names it and its line, and runs nothing after it, at -O0 and at
# -O3. Not edited, the same program ends by its own exit(7).
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:-$REPO/build/blitzc}"
BLITZC="$(cd "$(dirname "$BLITZC")" && pwd)/$(basename "$BLITZC")"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_never_returns.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/p.blz" <<'BLZ'
struct Case
    n: i64
end

fn die(n: i64)
    println("in die")
    exit(n)
end

fn Case_stop(self: Case)
    println("in stop")
    exit(self.n)
end

fn plain(n: i64) -> i64
    if n > 9 return n end
    die(7)
end

fn dotted(n: i64) -> i64
    if n > 9 return n end
    Case.stop(Case { n: 7 })
end

fn on_value(c: Case) -> i64
    if c.n > 9 return c.n end
    c.stop()
end

fn piped(n: i64) -> i64
    if n > 9 return n end
    7 |> die()
end

fn in_an_arm(n: i64) -> i64
    match n
        case 1 => die(7)
        case _ => return n
    end
end

fn assigned(n: i64) -> i64
    mut x: i64
    if n > 9 x = n else die(7) end
    return x
end

fn in_a_with(n: i64) -> i64
    with arena(64) as a
        if n > 9 return "x".concat(&a, "y").length end
        die(7)
    end
end

fn show(f: fn(i64) -> i64)
    println(f(1))
end

fn main()
    const k: i64 = (Stdin.readLine(ambient, 8) ?? "0").trim(ambient).toInt() ?? 0
    match k
        case 0 => println(plain(1))
        case 1 => println(dotted(1))
        case 2 => println(on_value(Case { n: 7 }))
        case 3 => println(piped(1))
        case 4 => println(in_an_arm(1))
        case 5 => println(assigned(1))
        case 6 => println(in_a_with(1))
        case _ => show(fn(n: i64) -> i64
            if n > 9 return n end
            die(7)
        end)
    end
    println("went on")
end
BLZ
"$BLITZC" "$TMP/p.blz" "$TMP/p.c" > "$TMP/fe.log" 2>&1 || { head -5 "$TMP/fe.log"; fail "the front end refused the program"; }
# The two callees with a return where their `exit` was.
python3 - "$TMP/p.c" "$TMP/wrong.c" <<'PY' || fail "the exits of die and Case_stop were not found in the emitted C"
import re, sys
s = open(sys.argv[1]).read()
t, n = re.subn(r"(?m)^(\s*)[^\n#]*\bexit\((?:n|self\.n)\)[^\n]*;$", r"\1return Ok_void();", s)
open(sys.argv[2], "w").write(t)
sys.exit(n != 2)
PY
line() { grep -nF -- "$1" "$TMP/p.blz" | sed -n "${2:-1}p" | cut -d: -f1; }
WANT=("die:$(line '    die(7)' 1)" "Case.stop:$(line 'Case.stop(')" "c.stop:$(line 'c.stop()')" "die:$(line '|> die()')"
      "die:$(line 'case 1 => die(7)')" "die:$(line 'else die(7) end')" "die:$(line '        die(7)' 1)" "die:$(line '            die(7)' 1)")
for o in -O0 -O3; do
    for b in p wrong; do
        gcc $BLZ_CSEM -Wall -Wno-attributes -Werror=return-type -I "$REPO/lib" "$TMP/$b.c" -o "$TMP/$b" $o -lm 2> "$TMP/cc.log" || { grep -m3 error "$TMP/cc.log"; fail "gcc $o refused $b.c"; }
    done
    for k in 0 1 2 3 4 5 6 7; do
        OUT=$(echo $k | "$TMP/p" 2>&1); rc=$?
        { [ $rc -eq 7 ] && [[ "$OUT" == "in "* ]] && [[ "$OUT" != *returned* ]]; } || fail "$o, case $k as emitted: rc $rc: $OUT"
        OUT=$(echo $k | "$TMP/wrong" 2>&1); rc=$?
        W="${WANT[$k]}"
        { [ $rc -eq 1 ] && [[ "$OUT" == *"${W%:*} returned ("*"p.blz:${W##*:}), and the compiler took it for a function that never does: a compiler defect"* ]] && [[ "$OUT" != *"went on"* ]]; } \
            || fail "$o, case $k with a callee that returns: wanted ${W%:*} at line ${W##*:}, rc $rc: $OUT"
    done
done
echo "PASS api_test_never_returns_stop.sh"
