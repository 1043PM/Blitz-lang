#!/usr/bin/env bash
# docs/ai/CARD.md says its program is compiled and run, and a model reads the
# program as what each form does. The doc gate compiles and links it and runs
# nothing: here it runs, over two lines of input, and prints what it must.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# EVIDENCE(card-program): the card's program is compiled, run over two lines of input, and prints what each form gives
# EVIDENCE(card-held): `blz test`, which `blz check` runs, compiles and runs the card's program
# EVIDENCE(card-for): the program counts with `for i in a .. b`
# EVIDENCE(card-case): the program has arms of one statement and arms with a block below
set -euo pipefail
BLITZC=$(realpath "$1")
REPO=$(cd "$(dirname "$0")/.." && pwd)
export BLITZ_HOME="$REPO"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_card.XXXXXX")
trap 'rm -rf "${DIR:?}"' EXIT
awk '/^```blitz$/ { n++; on = 1; next } on && /^```$/ { on = 0 } on { print } END { if (n != 1) exit 1 }' \
    "$REPO/docs/ai/CARD.md" > "$DIR/card.blz" || { echo "FAIL: the card has no one blitz program"; exit 1; }
cat > "$DIR/want" <<'WANT'
12
6
16
0
6
-1
3 items
0
5
2
one
two
Point { x: 1, y: 0 }
1
true
true
false
0
false
true
WANT
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
(cd "$REPO" && "$BLITZC" run "$DIR/card.blz" "$DIR/card.c") > "$DIR/blitz.log" 2>&1 \
    || { echo "FAIL: the card's program does not compile"; cat "$DIR/blitz.log"; exit 1; }
gcc $BLZ_CSEM -I "$REPO/lib" "$DIR/card.c" -o "$DIR/card" -lm -w || { echo "FAIL: its C does not build"; exit 1; }
GOT=$(printf '  one  \ntwo\n' | "$DIR/card") || { echo "FAIL: the card's program stops"; echo "$GOT"; exit 1; }
diff <(echo "$GOT") "$DIR/want" || { echo "FAIL: the card's program prints something else"; exit 1; }
# What a test block cannot hold: the two print forms, stderr, the end of the
# input, `?` in main and the exit status of exit(n).
# EVIDENCE(card-readline): a line comes without its \n or \r\n, and the end of the input is an Error
# EVIDENCE(card-print): print adds no newline, println one, eprint and eprintln write to stderr
# EVIDENCE(card-exit): exit(n) ends with status n
# EVIDENCE(card-main-try): `?` in main stops with the error's message and status 1
cat > "$DIR/ends.blz" <<'BLZ'
fn main()
    loop
        match Stdin.readLine(ambient, 64)
            case Ok(line) => println(f"[{line}]")
            case Error(StreamEnd.Reached) => break
            case Error(e) =>
                println("not the end")
                break
        end
    end
    print(1)
    print(2.5)
    print(true)
    println("x")
    eprint("to ")
    eprintln("stderr")
    if Stdin.readLine(ambient, 64).ok return end
    const n: i64 = "no".toInt()?
    println(n)
end
BLZ
printf 'fn main()\n    exit(3)\nend\n' > "$DIR/exit.blz"
build() { # <name>
    (cd "$REPO" && "$BLITZC" run "$DIR/$1.blz" "$DIR/$1.c") > "$DIR/blitz.log" 2>&1 || { echo "FAIL: $1 does not compile"; cat "$DIR/blitz.log"; exit 1; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$DIR/$1.c" -o "$DIR/$1" -lm -w || { echo "FAIL: the C of $1 does not build"; exit 1; }
}
build ends
build exit
RC=0; printf 'a\r\nb\n' | "$DIR/ends" > "$DIR/out" 2> "$DIR/err" || RC=$?
[ "$RC" -eq 1 ] || { echo "FAIL: \`?\` in main ended with status $RC"; exit 1; }
diff "$DIR/out" <(printf '[a]\n[b]\n12.5truex\n') || { echo "FAIL: the lines read or printed differ"; exit 1; }
grep -q '^to stderr$' "$DIR/err" || { echo "FAIL: eprint did not write to stderr"; cat "$DIR/err"; exit 1; }
grep -q 'invalid character' "$DIR/err" || { echo "FAIL: `?` in main did not say the error's message"; cat "$DIR/err"; exit 1; }
RC=0; "$DIR/exit" || RC=$?
[ "$RC" -eq 3 ] || { echo "FAIL: exit(3) gave $RC"; exit 1; }
echo "OK: the card's program runs, and its facts of stdin, printing and exit hold"

# EVIDENCE(card-test-main): a file of code is imported by the program and by the tests, and each runs
mkdir "$DIR/own"
printf 'pub fn twice(x: i64) -> i64\n    return x * 2\nend\n' > "$DIR/own/code.blz"
printf 'import "code.blz"\n\nfn main()\n    println(twice(2))\nend\n' > "$DIR/own/prog.blz"
printf 'import "code.blz"\n\ntest "twice"\n    assertEq(twice(2), 4)?\nend\n' > "$DIR/own/code_test.blz"
for f in prog code_test; do
    (cd "$REPO" && "$BLITZC" run "$DIR/own/$f.blz" "$DIR/own/$f.c") > "$DIR/blitz.log" 2>&1 || { echo "FAIL: $f does not compile"; cat "$DIR/blitz.log"; exit 1; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$DIR/own/$f.c" -o "$DIR/own/$f" -lm -w && "$DIR/own/$f" > "$DIR/$f.out" || { echo "FAIL: $f does not run"; exit 1; }
done
[ "$(cat "$DIR/prog.out")" = 4 ] || { echo "FAIL: the program of two files prints something else"; exit 1; }
grep -q '1 passed' "$DIR/code_test.out" || { echo "FAIL: the test of the file of code did not pass"; cat "$DIR/code_test.out"; exit 1; }

# EVIDENCE(card-calls-closures): a lazy chain is one loop in the emitted C
cat > "$DIR/chain.blz" <<'BLZ'
fn main()
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(2)
    const out: Vec<i64> = v.iter().filter(fn(x) return x > 1 end).map(fn(x) return x * 3 end).collect()
    println(out.length)
end
BLZ
(cd "$REPO" && "$BLITZC" run "$DIR/chain.blz" "$DIR/chain.c") > "$DIR/blitz.log" 2>&1 || { echo "FAIL: the chain does not compile"; cat "$DIR/blitz.log"; exit 1; }
# the chain is lowered in place: main holds its loop, and calls only the closures
LOOPS=$(awk '/^int main\(.*\{$/ { on = 1 } on { n += gsub(/for \(|while \(/, "&") } on && /^}/ { exit } END { print n + 0 }' "$DIR/chain.c")
[ "$LOOPS" -eq 1 ] || { echo "FAIL: the chain of filter, map and collect is $LOOPS loops in main"; exit 1; }
echo "OK: a file of code is imported by program and tests, and a lazy chain is one loop"
