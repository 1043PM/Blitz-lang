#!/usr/bin/env bash
# The kinds a function fails with, where a program alone can't show them (#2042):
#   - `graph query`, `cert` and `doc` print the set that a match is held to;
#   - an enum that somebody else declares may get a member, so a match that names
#     all it has today covers the rest too — an Error's arms and a plain `match` on
#     the enum alike — while a program's own enum needs no such arm;
#   - what is left of such an enum once some members were handled is its name: in a
#     signature, in an arm, in `graph query`, and accepted as it is printed;
#   - one mistake is one report, and the closure that a report prints is accepted;
#   - an assertion, an event and `checked(…)` fail with an enum of std/, and each is
#     known by what declares it, whatever a function or an enum of the program is called;
#   - the hint for a failure of a call through a type parameter is accepted as it is
#     printed, whatever the call gives in the program's instances;
#   - an Error that C built outside its declared set stops at the match that took
#     the set for all there is;
#   - a package's enum is open to the program, and closed inside the package;
#   - the sets that one compile prints are accepted together, with their imports;
#   - a chain of 4,000 refused functions costs a line each, in memory and in CPU time;
#   - every Error needs a kind, and a function whose body is C's needs a set.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_error_sets.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

# ── What the tools print ─────────────────────────────────────────────────────
cd "$TMP" || exit 1
export BLITZ_HOME="$REPO"
cat > s.blz <<'BLZ'
enum K
    A
    B
end

fn one(n: i64) -> Result<i64>
    if n > 0 return Error(K.B) end
    return Error(K.A)
end

fn first_only(n: i64) -> Result<i64>
    match one(n)
        case Ok(v) => return Ok(v)
        case Error(K.A) => return Ok(0)
        case Error(e) => return Error(e)
    end
end

fn listed() -> Result<i64, K>
    return Error(K.A)
end

fn mixed(r: Result<i64>) -> Result<i64>
    if r.ok return Error(K.A, "a text") end
    return r
end

fn sure() -> Result<i64>
    return Ok(1)
end

fn plain() -> i64
    return 1
end

fn main()
    println(first_only(1) ?? listed() ?? mixed(sure()) ?? plain())
end
BLZ
expect_set() { # fn, the "errors" of it, "" for no such key
    local got
    got=$("$BLITZC" graph query s.blz effects "$1") || fail "graph query effects $1: $got"
    if [ -n "$2" ]; then
        case "$got" in *"\"errors\":\"$2\""*) ;; *) fail "$1 fails with '$2', and graph query says: $got" ;; esac
    else
        case "$got" in *errors*) fail "$1 returns no Result, and graph query says: $got" ;; esac
    fi
}
expect_set one "K.A | K.B"
expect_set first_only "K.B"
expect_set listed "K"
expect_set mixed "K.A | given"
expect_set sure "never"
expect_set plain ""
cert=$("$BLITZC" cert s.blz) || fail "cert: $cert"
case "$cert" in *'"first_only":"K.B"'*) ;; *) fail "cert does not list what first_only fails with" ;; esac
doc=$("$BLITZC" doc s.blz) || fail "doc: $doc"
case "$doc" in *'**Errors.** K.B.'*) ;; *) fail "doc does not say what first_only fails with" ;; esac

# ── Somebody else's enum is open, one's own is not ───────────────────────────
# std/ beside the program stands in for the one a program is given: its module
# `gate` has an enum that it fails with, and one that it doesn't.
mkdir -p "$TMP/h" && cp -r "$REPO/std" "$REPO/lib" "$TMP/h/" || fail "copy std/"
cat > "$TMP/h/std/gate.blz" <<'BLZ'
pub enum GateError
    Shut
    Locked
end

pub enum Side
    Left
    Right
end

pub fn gate_open(n: i64) -> Result<i64, GateError>
    if n == 0 return Error(GateError.Shut) end
    if n == 1 return Error(GateError.Locked) end
    return Ok(n)
end
BLZ
cd "$TMP/h" || exit 1
export BLITZ_HOME="$TMP/h"
HEAD='import "std/gate.blz"'
verdict() { # name, the text its rejection has, or "" where it compiles; program on stdin
    local out
    { echo "$HEAD"; cat; } > "$1.blz"
    out=$("$BLITZC" run "$1.blz" "$1.c" 2>&1)
    local rc=$?
    if [ -z "$2" ]; then
        [ "$rc" -eq 0 ] || fail "$1 is refused: $out"
    else
        [ "$rc" -ne 0 ] || fail "$1 compiles, and must be refused with '$2'"
        case "$out" in *"$2"*) ;; *) fail "$1 is refused without '$2': $out" ;; esac
        [ "$(grep -c 'Error at' <<<"$out")" -eq 1 ] || fail "$1 has one mistake, and more is said: $out"
    fi
}
OPEN='E_MATCH_EXHAUSTIVE: this match names every member that `GateError` has today'
verdict members "$OPEN" <<'BLZ'
fn main()
    match gate_open(1)
        case Ok(n) => println(n)
        case Error(GateError.Shut) => println("shut")
        case Error(GateError.Locked) => println("locked")
    end
end
BLZ
verdict members_and_enum "" <<'BLZ'
fn main()
    match gate_open(1)
        case Ok(n) => println(n)
        case Error(GateError.Shut) => println("shut")
        case Error(GateError.Locked) => println("locked")
        case Error(GateError) => println("other")
    end
end
BLZ
verdict members_and_rest "" <<'BLZ'
fn main()
    match gate_open(1)
        case Ok(n) => println(n)
        case Error(GateError.Shut) => println("shut")
        case Error(GateError.Locked) => println("locked")
        case Error(e) => println(e)
    end
end
BLZ
verdict plain_members "$OPEN" <<'BLZ'
fn main()
    const g: GateError = GateError.Locked
    match g
        case GateError.Shut => println("shut")
        case GateError.Locked => println("locked")
    end
end
BLZ
verdict plain_rest "" <<'BLZ'
fn main()
    const g: GateError = GateError.Locked
    match g
        case GateError.Shut => println("shut")
        case GateError.Locked => println("locked")
        case _ => println("other")
    end
end
BLZ
verdict plain_no_kind "" <<'BLZ'
fn main()
    const s: Side = Side.Left
    match s
        case Side.Left => println("left")
        case Side.Right => println("right")
    end
end
BLZ
verdict one_handled "" <<'BLZ'
fn inner(n: i64) -> Result<i64>
    match gate_open(n)
        case Ok(v) => return Ok(v)
        case Error(GateError.Shut) => return Ok(0)
        case Error(e) => return Error(e)
    end
end
fn main()
    match inner(1)
        case Ok(n) => println(n)
        case Error(GateError) => println("not shut")
    end
end
BLZ

# ── What is left of somebody else's enum is its name ─────────────────────────
cat > "$TMP/h/std/gate.blz" <<'BLZ'
pub enum GateError
    Shut
    Locked
    Broken
    Lost
end
pub fn gate_open(n: i64) -> Result<i64, GateError>
    if n == 0 return Error(GateError.Shut) end
    if n == 1 return Error(GateError.Locked) end
    return Ok(n)
end
BLZ
LEFT='pub fn low(n: i64) -> Result<i64>
    match gate_open(n)
        case Ok(v) => return Ok(v)
        case Error(GateError.Shut | GateError.Locked) => return Ok(0)
        case Error(e) => return Error(e)
    end
end
fn main()
    match low(1)
        case Ok(n) => println(n)
        case Error(GateError.Broken) => println("broken")
        case Error(GateError.Lost) => println("lost")
        ARM
    end
end'
verdict left_sig 'hint: Write `-> Result<i64, GateError>`.' <<<"${LEFT/ARM/case Error(e) => println(e)}"
LEFT="${LEFT/Result<i64>/Result<i64, GateError>}"
verdict left_written "" <<<"${LEFT/ARM/case Error(e) => println(e)}"
verdict left_members 'E_ERROR_SET: `low` fails with `GateError`, which its signature doesn'"'"'t list' <<<"$(sed 's/i64, GateError>/i64, GateError.Broken | GateError.Lost>/; s/ARM/case Error(e) => println(e)/' <<<"$LEFT")"
verdict left_arm 'E_MATCH_EXHAUSTIVE: no arm of this match takes every Error of `GateError`' <<<"${LEFT/ARM/}"
OUT=$("$BLITZC" run left_arm.blz x.c 2>&1)
case "$OUT" in *'Add `case Error(GateError) =>` after those that are there'*) ;; *) fail "the arm for what is left: $OUT" ;; esac
verdict left_arm_written "" <<<"${LEFT/ARM/case Error(GateError) => println(\"other\")}"
OUT=$("$BLITZC" graph query left_written.blz effects low)
case "$OUT" in *'"errors":"GateError"'*) ;; *) fail "graph query of what is left: $OUT" ;; esac

# A match that has what is left of the enum in a local takes a member of it by name:
# whoever wrote it reads the enum's name, not which members were handled before.
verdict left_local "" <<'BLZ'
fn again(n: i64) -> i64
    match gate_open(n)
        case Ok(v) => return v
        case Error(GateError.Shut) => return 10
        case Error(e) =>
            const r: Result<i64> = Error(e)
            match r
                case Ok(v) => return v
                case Error(GateError.Shut) => return 20
                case Error(GateError) => return 30
            end
    end
end
fn main()
    println(again(1))
end
BLZ
# And a function that passes on what is left fails with each member there is, the
# ones that were handled among them, so each of them is asked for by its name.
verdict left_handled 'hint: Write `-> Result<i64, GateError.Shut>`.' <<'BLZ'
fn low(n: i64) -> Result<i64>
    match gate_open(n)
        case Ok(v) => return Ok(v)
        case Error(GateError.Shut) => return Ok(0)
        case Error(e) => return Error(e)
    end
end
pub fn up(n: i64) -> Result<i64>
    match low(n)
        case Ok(v) => return Ok(v)
        case Error(GateError.Shut, k) => return Error(k)
        case Error(e) => return Ok(2)
    end
end
fn main()
    println(up(1) ?? 7)
end
BLZ

# ── One mistake is reported once, and what is printed for it is accepted ─────
# (Of a program that a `rejects` test runs, only a text is asked.)
HEAD=''
KIND='enum K
    A
    B
end
fn bad(n: i64)
    if n > 0 return Error(K.B) end
end
fn each(f: fn(i64))
    f(3)
end'
verdict once_after_match 'E_MATCH_EXHAUSTIVE: no arm of this match takes an Error of `K.B`' <<BLZ
$KIND
fn one(n: i64) -> i64
    match bad(n)
        case Ok => return 1
    end
    return 2
end
fn main()
    println(one(1))
end
BLZ
verdict once_in_closure "E_UNUSED_RESULT: the call to 'bad' discards an Error" <<BLZ
$KIND
fn main()
    each(fn(x) bad(x) end)
end
BLZ
printed() { # name, what stands for the function handed over; the program on stdin, HANDED where it is
    local program out made i=0
    program=$(cat)
    { echo "$HEAD"; echo "${program/HANDED/$2}"; } > "$1.blz"
    out=$("$BLITZC" run "$1.blz" x.c 2>&1) && fail "$1 compiles, and drops an Error"
    while IFS= read -r made; do
        i=$((i + 1))
        verdict "$1_$i" "" <<<"${program/HANDED/$made}"
    done < <(grep '^ *hint:' <<<"$out" | grep -o '`fn([^`]*`' | tr -d '`')
    [ "$i" -eq "$3" ] || fail "$1: $i closures are printed, not $3: $out"
}
printed told_name bad 2 <<BLZ
$KIND
fn main()
    each(HANDED)
end
BLZ
printed told_generic gbad 2 <<BLZ
$KIND
generic fn gbad<T>(x: T)
    return Error(K.A)
end
fn main()
    each(HANDED)
end
BLZ
printed told_generic_value gval 1 <<BLZ
$KIND
generic fn gval<T>(x: T) -> Result<T>
    if 1 > 2 return Error(K.A) end
    return Ok(x)
end
fn main()
    each(HANDED)
end
BLZ
printed told_parameter f 1 <<BLZ
$KIND
fn hop(f: fn(i64) -> Result<void>)
    each(HANDED)
end
fn main()
    hop(bad)
end
BLZ

# ── What the compiler emits is known by what declares it ─────────────────────
# The enums are std/'s. Until it declares them, they are added to this copy; what
# is asked is the verdict, so the C of an assertion need not carry the kind yet.
enum_of() { # file, name, members...
    grep -q "enum $2\$" "$TMP"/h/std/*.blz && return
    { echo; echo "pub enum $2"; shift 2; printf '    %s\n' "$@"; echo end; } >> "$TMP/h/std/$FILE"
}
FILE=test.blz enum_of test AssertError Failed
FILE=io.blz enum_of io MachineError Refused
FILE=io.blz enum_of io NumberError NotANumber OutOfRange DivisionByZero
form() { # name, statement of a Result<void>, its enum, a member of it, its declarations, what makes its value
    local head="$5"
    [ "$3" != AssertError ] || head="import \"std/test.blz\"
$head"
    { echo "$head"; echo "pub fn asked(n: i64) -> Result<void> allocs
    ${6:-}
    $2?
end
fn main()
    mut n = 2
    println(asked(n).ok)
end"; } > "$1_pub.blz"
    out=$("$BLITZC" run "$1_pub.blz" x.c 2>&1) && fail "$1: a pub function passes on a $3 and writes no set"
    case "$out" in *"E_ERROR_SET: \`asked\` is \`pub\`, and its signature doesn't say what it fails with: \`$3\`"*"Write \`-> Result<void, $3>\`"*) ;; *) fail "$1, pub: $out" ;; esac
    sed "s/-> Result<void> allocs/-> Result<void, $3> allocs/" "$1_pub.blz" > "$1_set.blz"
    out=$("$BLITZC" run "$1_set.blz" x.c 2>&1) || fail "$1, with its set: $out"
    { echo "$head"; echo "fn main()
    mut n = 2
    ${6:-}
    if const Error($3.$4) = $2 println(\"taken\") else println(\"another end\") end
end"; } > "$1_arm.blz"
    out=$("$BLITZC" run "$1_arm.blz" x.c 2>&1) || fail "$1: an arm for $3.$4 is refused: $out"
    { echo "$head"; echo "enum Mine
    A
end
fn main()
    mut n = 2
    ${6:-}
    if const Error(Mine.A) = $2 println(\"taken\") else println(\"another end\") end
end"; } > "$1_mine.blz"
    out=$("$BLITZC" run "$1_mine.blz" x.c 2>&1) && fail "$1: an arm for another enum is accepted"
    case "$out" in *"E_ARM_UNREACHABLE: this arm names \`Mine.A\`"*"it fails with \`$3"*) ;; *) fail "$1, another enum: $out" ;; esac
}
LIGHT='machine Light
    state Off terminal
    state On
    on flip: Off -> On
    on shutdown: On -> Off
end'
form assert 'assert(n == 3)' AssertError Failed ''
form assertEq 'assertEq(n, 3)' AssertError Failed ''
form assertNe 'assertNe(n, 2)' AssertError Failed ''
form event 'l.flip()' MachineError Refused "$LIGHT" 'mut l = Light { state: Light.Off }'
form event_prefix 'Light_flip(&l)' MachineError Refused "$LIGHT" 'mut l = Light { state: Light.Off }'
form guarded 'p.a.flip()' MachineError Refused "$LIGHT
compose Pair(a: Light, b: Light)
    invariant: not (a.On and b.On)
    on flip: a.Off -> a.On when b.Off
    on flip: b.Off -> b.On when a.Off
end" 'mut p = Pair { a: Light { state: Light.Off }, b: Light { state: Light.Off } }'

# An enum of the program with the name of one of std/'s, where std/'s isn't in the
# program, is its own: an assertion doesn't fail with it.
cat > own.blz <<'BLZ'
enum AssertError
    Failed
end
fn main()
    mut n = 2
    if const Error(AssertError.Failed) = assert(n == 3) println("taken") else println("another end") end
end
BLZ
out=$("$BLITZC" run own.blz x.c 2>&1) && fail "an assertion fails with an enum of the program"
case "$out" in *"no failure of that kind reaches this match: it never fails with a kind"*) ;; *) fail "own enum: $out" ;; esac

# ── An Error that no arm takes stops ─────────────────────────────────────────
# Only C can build one: it is asked of this function's C, with the number changed.
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
source "$REPO/tools/cflags.sh"
cat > stop.blz <<'BLZ'
enum K
    A
end
fn one() -> Result<i64>
    return Error(K.A, "of C")
end
fn main()
    match one()
        case Ok(v) => println(v)
        case Error(K.A) => println("A")
    end
end
BLZ
"$BLITZC" run stop.blz stop.c || fail "stop.blz is refused"
run_c() { gcc $BLZ_CSEM -w -I "$REPO/lib" "$1" -o stop -lm -lpthread && ./stop 2>&1; }
[ "$(run_c stop.c)" = "A" ] || fail "the arm that names the kind is not taken: $(run_c stop.c)"
sed '/of C/s/1024/7/' stop.c > stop7.c
cmp -s stop.c stop7.c && fail "the C of the constructor has no 1024 to change: $(grep -n 'of C' stop.c)"
OUT=$(run_c stop7.c)
case "$OUT" in *"match: an Error of no kind that this match takes (its number is 7; 0 is none) at stop.blz:8"*) ;; *) fail "an Error of no arm's kind does not stop at the match: $OUT" ;; esac

# ── A package's enum is open to the program, and closed inside the package ───
mkdir -p "$TMP/app/src" "$TMP/app/.blitz/pkg/gamma-0.3.0" && cd "$TMP/app" || exit 1
export BLITZ_HOME="$REPO"
# (The line of the compiler under test, `0.12` of `blitz 0.12.0+abc`.)
LINE=$("$BLITZC" --version | awk '{ split($2, v, "."); print v[1] "." v[2] }')
case "$LINE" in [0-9]*.[0-9]*) ;; *) fail "no version line in: $("$BLITZC" --version)" ;; esac
printf '[package]\nname = "app"\nversion = "0.1.0"\nblitz = "%s"\n\n[deps]\ngamma = "0.3.0"\n' "$LINE" > blitz.toml
printf '[package]\nname = "gamma"\nversion = "0.3.0"\nblitz = "%s"\n' "$LINE" > .blitz/pkg/gamma-0.3.0/blitz.toml
printf '[gamma]\nversion = "0.3.0"\nsha256 = "%064d"\nsource = "file:///none"\n\n[end]\n' 0 > blitz.lock
cat > .blitz/pkg/gamma-0.3.0/gamma.blz <<'BLZ'
pub enum GammaError
    Shut
    Locked
end
enum Inner
    Deep
end
fn low(n: i64) -> Result<i64>
    if n > 5 return Error(Inner.Deep) end
    return Ok(n)
end
pub fn gamma_open(n: i64) -> Result<i64, GammaError>
    if n == 0 return Error(GammaError.Shut) end
    if n == 1 return Error(GammaError.Locked) end
    match low(n)
        case Ok(v) => return Ok(v)
        case Error(Inner.Deep) => return Ok(5)
    end
end
pub fn gamma_kind(n: i64) -> i64
    match gamma_open(n)
        case Ok(v) => return v
        case Error(GammaError.Shut) => return 10
        case Error(GammaError.Locked) => return 20
    end
end
BLZ
cat > src/arms.blz <<'BLZ'
import "gamma/gamma.blz"
fn main()
    println(gamma_kind(1))
    match gamma_open(0)
        case Ok(v) => println(v)
        case Error(GammaError.Shut) => println("shut")
        case Error(GammaError.Locked) => println("locked")
    end
end
BLZ
cat > src/value.blz <<'BLZ'
import "gamma/gamma.blz"
fn say(k: GammaError) -> string
    match k
        case GammaError.Shut => return "shut"
        case GammaError.Locked => return "locked"
    end
end
fn main()
    println(say(GammaError.Shut))
end
BLZ
for p in arms value; do
    OUT=$("$BLITZC" run "src/$p.blz" out.c 2>&1) && fail "package, $p: a match on an open enum has no arm for the rest, and compiles"
    case "$OUT" in *"src/$p.blz:"*'E_MATCH_EXHAUSTIVE: this match names every member that `GammaError` has today'*) ;; *) fail "package, $p: $OUT" ;; esac
    [ "$(grep -c 'Error at' <<<"$OUT")" -eq 1 ] || fail "package, $p: the package's own match is refused too: $OUT"
done
sed -i 's/^\( *\)case Error(GammaError.Locked) .*/&\n\1case Error(e) => println(e)/' src/arms.blz
sed -i 's/^\( *\)case GammaError.Locked .*/&\n\1case _ => return "new"/' src/value.blz
for p in arms value; do
    OUT=$("$BLITZC" run "src/$p.blz" out.c 2>&1) || fail "package, $p: refused with an arm for the rest: $OUT"
done

# What a dependency depends on is imported once it is declared too.
mkdir -p .blitz/pkg/delta-0.3.1
printf '[package]\nname = "delta"\nversion = "0.3.1"\nblitz = "%s"\n' "$LINE" > .blitz/pkg/delta-0.3.1/blitz.toml
printf '\n[deps]\ndelta = "0.3.1"\n' >> .blitz/pkg/gamma-0.3.0/blitz.toml
sed -i.bak '/^\[end\]$/d' blitz.lock
printf '[delta]\nversion = "0.3.1"\nsha256 = "%064d"\nsource = "file:///none"\n\n[end]\n' 0 >> blitz.lock
printf 'pub enum DeltaError\n    Lost\n    Late\nend\n' > .blitz/pkg/delta-0.3.1/delta.blz
cat >> .blitz/pkg/gamma-0.3.0/gamma.blz <<'BLZ'
pub fn gamma_far(n: i64) -> Result<i64, DeltaError>
    if n == 0 return Error(DeltaError.Lost) end
    return Ok(n)
end
BLZ
sed -i '1i import "delta/delta.blz"' .blitz/pkg/gamma-0.3.0/gamma.blz
cat > src/far.blz <<'BLZ'
import "gamma/gamma.blz"
pub fn far(n: i64) -> Result<i64>
    return Ok(gamma_far(n)? + 1)
end
fn main()
    match far(0)
        case Ok(v) => println(v)
    end
end
BLZ
OUT=$("$BLITZC" run src/far.blz out.c 2>&1) && fail "a \`pub\` function passes on a package's kinds and writes no set"
IMPORT='and at the top of the file `import "delta/delta.blz"` (with `delta = "0.3.1"` under `[deps]` in blitz.toml)'
case "$OUT" in *'Add `case Error(DeltaError) =>`, '"$IMPORT"', or `case Error(e) =>`'*) ;; *) fail "the import that an arm needs: $OUT" ;; esac
case "$OUT" in *'Write `-> Result<i64, DeltaError>`, '"$IMPORT."*) ;; *) fail "the import that a set needs: $OUT" ;; esac
sed -i '1i import "delta/delta.blz"' src/far.blz
sed -i 's/^pub fn far.*/pub fn far(n: i64) -> Result<i64, DeltaError>/; s/^\( *\)case Ok(v) .*/&\n\1case Error(DeltaError) => println("far")/' src/far.blz
echo 'delta = "0.3.1"' >> blitz.toml
OUT=$("$BLITZC" run src/far.blz out.c 2>&1) || fail "the set, the arm and the import that were printed are refused: $OUT"

# ── The sets of one compile are accepted as they are printed ─────────────────
mkdir -p "$TMP/told/low" "$TMP/told/mid" && cd "$TMP/told" || exit 1
cat > low/kinds.blz <<'BLZ'
pub enum LowError
    One
    Two
    Three
end
enum Hidden
    Deep
end
pub fn low_one(n: i64) -> Result<i64>
    if n == 1 return Error(LowError.One) end
    if n == 2 return Error(LowError.Two) end
    return Ok(n)
end
pub fn low_hidden(n: i64) -> Result<i64>
    if n == 9 return Error(Hidden.Deep) end
    return Ok(n)
end
BLZ
cat > mid/pass.blz <<'BLZ'
import "low/kinds.blz"
pub fn mid_pass(n: i64) -> Result<i64>
    match low_one(n)
        case Ok(v) => return Ok(v)
        case Error(LowError.One) => return Ok(0)
        case Error(e) => return Error(e)
    end
end
BLZ
cat > top.blz <<'BLZ'
import "mid/pass.blz"
pub fn top(n: i64) -> Result<i64>
    return Ok(mid_pass(n)? + 1)
end
fn main()
    println(top(3) ?? 0)
end
BLZ
OUT=$("$BLITZC" run top.blz out.c 2>&1) && fail "three \`pub\` functions with kinds and no set compile"
for want in 'hint: Write `-> Result<i64, LowError>`.' \
            'hint: `Hidden` is private, so this signature can'"'"'t name what the Error is of: declare `pub enum Hidden` and write `-> Result<i64, Hidden.Deep>`' \
            'hint: Write `-> Result<i64, LowError>`, and at the top of the file `import "low/kinds.blz"`.'; do
    case "$OUT" in *"$want"*) ;; *) fail "no '$want' in: $OUT" ;; esac
done
sed -i 's/^enum Hidden/pub enum Hidden/; s/^\(pub fn low_one.*\)Result<i64>/\1Result<i64, LowError>/; s/^\(pub fn low_hidden.*\)Result<i64>/\1Result<i64, Hidden>/' low/kinds.blz
sed -i 's/^\(pub fn .*\)Result<i64>/\1Result<i64, LowError>/' mid/pass.blz top.blz
sed -i '1i import "low/kinds.blz"' top.blz
OUT=$("$BLITZC" run top.blz out.c 2>&1) || fail "what was printed is refused: $OUT"

# ── A long chain of refused functions costs a line each ──────────────────────
{ printf 'pub enum E\n    A\n    B\nend\n'
  awk 'BEGIN { for (i = 0; i < 4000; i++) printf "pub fn link%d(n: i64) -> Result<i64>\n    return Ok(link%d(n)? + 1)\nend\n", i, i + 1 }'
  printf 'pub fn link4000(n: i64) -> Result<i64>\n    return Error(E.A)\nend\nfn main()\n    println(link0(3) ?? 1)\nend\n'; } > chain.blz
# (2 GB of address space and 20 s of CPU, where the work takes 0.1 GB and under 2 s.)
( ulimit -v 2000000; ulimit -t 20; "$BLITZC" run chain.blz out.c > chain.out 2>&1 )
[ "$(grep -c 'E_ERROR_SET' chain.out)" -eq 4001 ] || fail "4001 functions of a chain are to be refused, and it ends: $(tail -c 300 chain.out)"
OUT=$(sed -n 1p chain.out)
case "$OUT" in *'`E.A` comes from `link1`, `link2`, `link3`, 3996 functions more, `link4000`, an Error at chain.blz:12006.') ;; *) fail "the way of a kind through 4000 functions: $OUT" ;; esac

# ── A call through a type parameter, and the hint as it is printed ───────────
# through <file> <what is called in main>: `Door.shut` is an event, `Latch.shut` gives a
# Result<i64> and `Tag.shut` a Result<Tag>.
through() {
    cat > "$1" <<BLZ
machine Door
    state Open
    state Off terminal
    on shut: Open -> Off
end
enum Wear
    Out
end
struct Latch
    n: i64
end
fn Latch_shut(self: *Latch) -> Result<i64>
    if self.n == 0 return Error(Wear.Out, "worn out") end
    return Ok(self.n)
end
struct Tag
    n: i64
end
fn Tag_shut(self: *Tag) -> Result<Tag>
    if self.n == 0 return Error(Wear.Out, "no tag") end
    return Ok(Tag { n: self.n })
end
generic struct House<D>
    door: D
end
pub enum LoadError
    Broken
end
pub generic fn shut_all<T>(x: *T) -> Result<void, LoadError>
    x.door.shut()?
    return Ok()
end
fn main()
    mut d = House<Door> { door: Door { state: Door.Off } }
    mut l = House<Latch> { door: Latch { n: 0 } }
    mut t = House<Tag> { door: Tag { n: 0 } }
    for i in 0 .. 1
        $2
    end
    println(d.door.state == Door.Off and l.door.n == t.door.n)
end
BLZ
}
say() { echo "if const Error(e) = shut_all(&$1) println(e) end"; }
while IFS='|' read -r who want; do
    CALLS=""
    for v in $who; do CALLS="$CALLS$(say "$v")
        "; done
    through given.blz "$CALLS"
    OUT=$("$BLITZC" run given.blz out.c 2>&1) && fail "through a type parameter, $who: a failure of no known kind is passed on"
    [ "$(grep -c 'Error at' <<<"$OUT")" -eq 1 ] || fail "through a type parameter, $who: one mistake, more than one report: $OUT"
    HINT=$(grep '^  hint: ' <<<"$OUT")
    case "$HINT" in *"$want"*) ;; *) fail "through a type parameter, $who: expected \`$want\`: $OUT" ;; esac
    # The pieces of code that the hint gives, in its order; the first is the name of the call.
    ARM=$(grep -o 'case Error(e) => return [^`]*' <<<"$HINT")
    BIND=$(grep -o 'const r[^`]*' <<<"$HINT")
    TEST=$(grep -o 'if r.ok [^`]*' <<<"$HINT")
    if [ -n "$TEST" ]; then
        NEW="$BIND\n    $TEST"
    elif [ -n "$BIND" ]; then
        NEW="$BIND\n    match r\n        case Ok(v) => println(v)\n        $ARM\n    end"
    else
        NEW="match x.door.shut()\n        case Ok => println(1)\n        $ARM\n    end"
    fi
    sed "s/^    x.door.shut()?\$/    ${NEW//&/\\&}/" given.blz > pasted.blz
    grep -q 'shut()?$' pasted.blz && fail "through a type parameter, $who: the hint was not pasted"
    OUT=$("$BLITZC" run pasted.blz out.c 2>&1) || fail "through a type parameter, $who: the hint as it is printed is refused: $OUT
$(sed -n '/^pub generic/,/^end/p' pasted.blz)"
done <<'FORMS'
d|Give it a kind where it is passed on: `case Error(e) => return Error(LoadError.Broken, e)`
l|`const r: Result<i64> = x.door.shut()`, and give the failure a kind in a `match r`
t|`const r = x.door.shut()`, and give the failure a kind there: `if r.ok == false return
d l|`const r = x.door.shut()`, and give the failure a kind there
l t|What it gives when it doesn't fail is `r.value`.
d l t|`const r = x.door.shut()`, and give the failure a kind there
|`const r = x.door.shut()`, and give the failure a kind there
FORMS
# (A Result<void> has no `value` to read.)
through given.blz "$(say d)
        $(say l)"
OUT=$("$BLITZC" run given.blz out.c 2>&1) && fail "through a type parameter, a value beside an event: accepted"
case "$OUT" in *r.value*) fail "through a type parameter: a hint reads the value of an event: $OUT" ;; esac

# ── A `while const` reads anew on each turn, and so does what its hint gives ──
while IFS='|' read -r head want; do
    cat > turn.blz <<BLZ
machine Door
    state Open
    state Half
    state Off terminal
    on shut: Open -> Half
    on slam: Half -> Off
end
enum Wear
    Out
end
struct Latch
    n: i64
end
fn Latch_shut(self: *Latch) -> Result<i64>
    self.n = self.n - 1
    if self.n < 0 return Error(Wear.Out, "worn out") end
    return Ok(self.n)
end
struct House
    door: Door
end
struct Box
    door: Latch
end
generic fn turns<T>(x: *T) -> i64
    mut n = 0
    while const $head = x.door.shut()
        n = n + 1
        if n == 9 break end
    end
    return n
end
fn main()
    mut h = House { door: Door { state: Door.Open } }
    mut b = Box { door: Latch { n: 3 } }
    println(turns(&h))
    println(turns(&b))
end
BLZ
    OUT=$("$BLITZC" run turn.blz out.c 2>&1) && fail "while const $head on a Result<i64> through a type parameter: accepted"
    HINT=$(grep '^  hint: ' <<<"$OUT")
    BIND=$(grep -o 'const r = [^`]*' <<<"$HINT") || fail "while const $head: the hint binds nothing: $OUT"
    ENDS=$(grep -o 'if r.ok [^`]*' <<<"$HINT") || fail "while const $head: the hint ends no loop: $OUT"
    sed "s/^    while const .*/    loop\n        ${BIND//&/\\&}\n        $ENDS/" turn.blz > pasted.blz
    OUT=$("$BLITZC" run pasted.blz out.c 2>&1) || fail "while const $head: the hint as it is printed is refused: $OUT"
    gcc $BLZ_CSEM -I "$REPO/lib" -o pasted.bin out.c -lm -lpthread -w || fail "while const $head: gcc"
    OUT=$(./pasted.bin | tr '\n' ' ')
    [ "$OUT" = "$want " ] || fail "while const $head: the loop of the hint turned $OUT times, not $want"
done <<'FORMS'
Ok|1 3
Error(e)|0 0
FORMS

# ── Every Error with a kind, and every C function with a set ─────────────────
told() { "$BLITZC" run "$1" out.c 2>&1; }
cat > texts.blz <<'BLZ'
enum K
    A
end
struct Parser
    error: string
end
fn text() -> Result<i64>
    return Error("a text")
end
fn dropped(r: Result<string>) -> Result<i64>
    return Error(r.error)
end
fn of_a_field(p: Parser) -> Result<i64>
    return Error(p.error)
end
fn kept(r: Result<string>) -> Result<i64>
    if const Error(e) = r return Error(e, "again") end
    return Error(K.A, "a kind")
end
fn main()
    println(text().ok or dropped(Ok("")).ok or of_a_field(Parser { error: "" }).ok or kept(Ok("")).ok)
end
BLZ
"$BLITZC" run texts.blz out.c >/dev/null 2>&1 && fail "an Error of a text alone is accepted"
OUT=$(told texts.blz)
for want in 'texts.blz:8: E_ERROR_KIND: this Error has a text and no kind' \
            'texts.blz:11: E_ERROR_KIND: `r.error` is the text of a failure' \
            'texts.blz:14: E_ERROR_KIND: this Error has a text and no kind'; do
    case "$OUT" in *"$want"*) ;; *) fail "the compiler does not say '$want': $OUT" ;; esac
done
case "$OUT" in *"texts.blz:17:"*|*"texts.blz:18:"*) fail "an Error with a kind is refused: $OUT" ;; esac
case "$OUT" in *"E_ERROR_SET: the body of "*) fail "a C function of the prelude has no set: $OUT" ;; esac
# What each says to write: the failure itself, where the text is of one; a kind of the
# function's own set, where it writes one; else an enum to declare, and the set too
# where the function is `pub`.
cat > forms.blz <<'BLZ'
enum K
    A
end
struct P
    e: string
end
fn g() -> Result<i64>
    return Error(K.A, "a kind")
end
fn whole() -> Result<string>
    if const Error(e) = g() return Error(e.text) end
    return Ok("")
end
fn joined(a: *Arena) -> Result<string>
    if const Error(e) = g() return Error(e.concat(a, "!")) end
    return Ok("")
end
fn inside(a: *Arena) -> Result<string>
    const r = g()
    if not r.ok return Error(f"no: {r.error}") end
    return Ok("")
end
fn named(p: P) -> Result<string>
    if const Error(e) = g()
        println(e)
        return Error(p.e)
    end
    return Ok("")
end
fn listed() -> Result<i64, FsError | K>
    return Error("no such file")
end
pub fn shown() -> Result<i64>
    return Error("x")
end
fn asked() -> i64
    match shown()
        case Ok(n) => return n
        case Error(K.A) => return 0
    end
end
fn calls(h: fn(i64) -> Result<i64>) -> bool
    return h(1).ok
end
fn has_closure() -> Result<bool, K>
    if calls(fn(n: i64) -> Result<i64>
        return Error("in a closure")
    end) return Error(K.A) end
    return Ok(true)
end
generic fn of_type<T>(x: T) -> Result<i64>
    return Error(x)
end
generic fn never<T>(x: T) -> Result<T>
    return Error("in a template that nothing instantiates")
end
struct Held
    r: Result<i64>
end
@extern(header: "<stdlib.h>", symbol: "srand")
fn seed(n: u32) performs unsafe
end
fn main() performs unsafe
    mut a = Arena.new(1024)
    defer a.destroy()
    seed(1)
    const h = Held { r: Error("in a field") }
    const n: Result<Result<i64>> = Ok(Error("in an Ok"))
    println(asked() == 0 or whole().ok or joined(&a).ok or inside(&a).ok or named(P { e: "" }).ok or listed().ok or shown().ok or has_closure().ok or of_type<string>("t").ok or h.r.ok or n.ok)
end
BLZ
OUT=$(told forms.blz)
for want in 'forms.blz:11: E_ERROR_KIND: this Error is made of the text of the failure `e`' 'Write `Error(e)`, the failure itself.' \
            'forms.blz:15: E_ERROR_KIND: this Error is made of the text of the failure `e`' 'Write `Error(e, e.concat(a, "!"))`' \
            'forms.blz:20: E_ERROR_KIND: `r.error` is the text of a failure' 'write `if const Error(e) = r return Error(e, f"no: {e}") end` for this `return`.' \
            'forms.blz:26: E_ERROR_KIND: this Error has a text and no kind' 'Write `Error(K.<what failed>, p.e)`, a member of `enum K` or a new one.' \
            'forms.blz:31: E_ERROR_KIND: this Error has a text' 'Add `NoSuchFile` to `enum K`, and write `Error(K.NoSuchFile, "no such file")`.' \
            'forms.blz:34: E_ERROR_KIND: this Error has a text' '`shown` is `pub`, so its return type names it too, `-> Result<i64, K>`, and the enum is `pub`.' \
            'forms.blz:47: E_ERROR_KIND: this Error has a text' 'Add `InClosure` to `enum K`, and write `Error(K.InClosure, "in a closure")`.' \
            'forms.blz:52: E_ERROR_KIND: ' 'Write `Error(K.<what failed>, x)`, a member of `enum K` or a new one.' \
            'forms.blz:55: E_ERROR_KIND: ' 'forms.blz:67: E_ERROR_KIND: ' 'forms.blz:68: E_ERROR_KIND: '; do
    case "$OUT" in *"$want"*) ;; *) fail "the compiler does not say '$want' of forms.blz: $OUT" ;; esac
done
[ "$(grep -c 'Error at' <<< "$OUT")" -eq 11 ] || fail "forms.blz has 11 Errors without a kind and no other mistake, and the compiler says: $OUT"
# A text alone that no check of a call reports is still refused at the signature.
printf 'fn g() -> Result<i64>\n    return Error("x")\nend\npub fn f() -> Result<i64>\n    return g()\nend\nfn main()\n    println(f().ok)\nend\n' > past.blz
OUT=$(BLITZ_ABLATE=E_ERROR_KIND told past.blz)
case "$OUT" in *'past.blz:4: E_ERROR_SET: `f` is `pub`, and fails with an Error that has no kind: it comes from `g`, an Error with a text and no kind at past.blz:2.'*) ;; *) fail "an Error without a kind reaches a signature unsaid: $OUT" ;; esac
# The same in a std/ where one C function lost its set.
mkdir home && cp -R "$REPO/std" home/std && cp -R "$REPO/lib" home/lib
sed -E '/^pub fn File_read\(/s/Result<string, FsError>/Result<string>/' "$REPO/std/io.blz" > home/std/io.blz
cmp -s "$REPO/std/io.blz" home/std/io.blz && fail "the fixture's File_read still has its set"
OUT=$(BLITZ_HOME="$PWD/home" told texts.blz)
case "$OUT" in *"std/io.blz"*"E_ERROR_SET: the body of \`File_read\`"*) ;; *) fail "a C function without a set is not refused: $OUT" ;; esac
echo "ok: the sets of kinds are printed, an open enum needs its rest, and every Error needs a kind"
