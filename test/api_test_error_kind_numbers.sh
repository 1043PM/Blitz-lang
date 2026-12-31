#!/usr/bin/env bash
# The number of a kind of Error, in the C a program becomes: an enum of std/ has
# the number fixed for it (TC_error_fixed_first), the same in every program, and
# the program's own and its packages' get theirs from 1024 on, in the order of the
# names, whatever std/ holds. A fixed number is the enum's of the FILE that the
# table names: a program's own enum of that name, where that file declares none, is
# numbered as the program's others are.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_error_kind_numbers.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP" || exit 1
export BLITZ_HOME="$REPO"
fail() { echo "FAIL: $*"; exit 1; }
# first <file.c> <Enum>: the number that every Error made with a kind of Enum counts from
first() {
    grep -oE "\\.kind = \\(uint16_t\\)\\([0-9]+ \\+ $2_" "$1" | grep -oE '[0-9]+ \+' | sort -u | tr -d ' +' | paste -sd' '
}
# numbered <file.c> <Enum> <first>
numbered() {
    local got; got="$(first "$1" "$2")"
    [ "$got" = "$3" ] || fail "$2 is numbered from \`${got:-nothing}\` in $1, and must be from $3"
}

cat > a.blz <<'BLZ'
enum AKind
    One
    Two
end

fn fails(n: i64) -> Result<i64>
    match n
        case 0 => return Error(StreamEnd.Reached)
        case 1 => return Error(NumberError.OutOfRange, "too large")
        case 2 => return Error(MachineError.Refused)
        case 3 => return Error(SystemError.Refused)
        case 4 => return Error(LookupError.Empty)
        case 5 => return Error(LimitError.PoolFull)
        case 6 => return Error(AKind.Two)
        case 7 => return Error(AKind.One)
        case _ => return Ok(n)
    end
end

fn main()
    for i in 0 .. 9
        match fails(i)
            case Ok(v) => println(v)
            case Error(StreamEnd) => println("end")
            case Error(NumberError.OutOfRange, e) => println(e)
            case Error(NumberError) => println("another number")
            case Error(MachineError.Refused | SystemError.Refused, e) => println(e)
            case Error(LookupError.Empty) => println("empty")
            case Error(LimitError) => println("limit")
            case Error(AKind.One) => println("one")
            case Error(e) => println(e)
        end
    end
end
BLZ
"$BLITZC" a.blz a.c > a.log 2>&1 || fail "a.blz: $(cat a.log)"
numbered a.c StreamEnd 32
numbered a.c NumberError 64
numbered a.c MachineError 96
numbered a.c SystemError 128
numbered a.c LimitError 416
numbered a.c LookupError 384
numbered a.c AKind 1024
# The C the numbers are for says the same ones.
{ echo '#include <preamble.h>'
  echo '_Static_assert(__BLZ_KIND_StreamEnd_Reached == 32 && __BLZ_KIND_NumberError_OutOfRange == 65 && __BLZ_KIND_NumberError_DivisionByZero == 66, "");'
  echo '_Static_assert(__BLZ_KIND_MachineError_Refused == 96 && __BLZ_KIND_SystemError_Refused == 128, "");'
} > n.c
"${CC:-gcc}" -I "$REPO/lib" -w -fsyntax-only n.c > n.log 2>&1 || fail "the runtime's constants: $(cat n.log)"
# shellcheck disable=SC1091
. "$REPO/tools/cflags.sh"
# shellcheck disable=SC2086
"${CC:-gcc}" $BLZ_CSEM -I "$REPO/lib" -w -O0 a.c -o a -lm > a.log 2>&1 || fail "a.c: $(cat a.log)"
WANT="end
too large
MachineError.Refused
SystemError.Refused
empty
limit
AKind.Two
one
8"
OUT="$(./a)"
[ "$OUT" = "$WANT" ] || fail "a printed: $OUT"

# A std/ whose error.blz declares no MachineError: the program's own is a program's.
# (The one of the six that no module of std/ names: the compiler emits it.)
mkdir home && cp -R "$REPO/std" home/std && cp -R "$REPO/lib" home/lib
awk '/^pub enum MachineError/ { skip = 1 } !skip { print } /^end/ { skip = 0 }' "$REPO/std/error.blz" > home/std/error.blz
grep -q '^pub enum MachineError' home/std/error.blz && fail "the fixture's std/error.blz still has MachineError"
cat > b.blz <<'BLZ'
enum MachineError
    Early
    Refused
end

fn fails(n: i64) -> Result<i64>
    if n == 0 return Error(MachineError.Refused) end
    if n == 1 return Error(NumberError.NotANumber) end
    return Ok(n)
end

fn main()
    println(fails(0).ok)
end
BLZ
BLITZ_HOME="$TMP/home" "$BLITZC" b.blz b.c > b.log 2>&1 || fail "b.blz: $(cat b.log)"
numbered b.c MachineError 1024
numbered b.c NumberError 64

# A program's own AssertError and an assertion's failure, in one program: the C
# that the compiler writes for `assert` says std/test.blz's number, whether that
# file is loaded or not, and no member of the program's.
cat > c.blz <<'BLZ'
enum AssertError
    Mine
    Failed
end

fn own() -> Result<void, AssertError>
    return Error(AssertError.Failed, "of the program")
end

fn main()
    match own()
        case Error(AssertError.Failed, e) => println(e)
        case _ => println("no arm")
    end
    match assert(1 == 2)
        case Ok => println("held")
        case Error(e) => println(e)
    end
end
BLZ
"$BLITZC" c.blz c.c > c.log 2>&1 || fail "c.blz: $(cat c.log)"
numbered c.c AssertError 1024
# shellcheck disable=SC2086
"${CC:-gcc}" $BLZ_CSEM -I "$REPO/lib" -w -O0 c.c -o c -lm > c.log 2>&1 || fail "c.c: $(cat c.log)"
[ "$(./c)" = "$(printf 'of the program\nassertion failed: expected true, got false')" ] || fail "c printed: $(./c)"
# Asking the assertion for the program's kind is refused: it is another enum.
sed 's/case Ok => println("held")/case Error(AssertError.Failed) => println("mixed")/' c.blz > d.blz
"$BLITZC" d.blz d.c > d.log 2>&1 && fail "an assertion's failure was matched with the program's own AssertError"
grep -q 'E_ARM_UNREACHABLE: this arm names `AssertError.Failed`' d.log || fail "d.blz: $(cat d.log)"
# With a test block std/test.blz is loaded, and there is one AssertError too many.
{ sed '/^fn main/,$d' c.blz; printf 'test "t"\n    assert(own().ok == false)?\nend\n'; } > e.blz
"$BLITZC" e.blz e.c > e.log 2>&1 && fail "two enums named AssertError in one program"
grep -q "E_DUP_TYPE: a type named 'AssertError'" e.log || fail "e.blz: $(cat e.log)"

# What std/ holds moves no number of a program, and a package's enum is numbered as the
# program's: by its name, among them. With and without two files of std/ whose
# functions fail with enums that the program doesn't name.
mkdir -p app/src app/.blitz/pkg/gamma-0.3.0 && cd app || exit 1
LINE=$("$BLITZC" --version | awk '{ split($2, v, "."); print v[1] "." v[2] }')
printf '[package]\nname = "app"\nversion = "0.1.0"\nblitz = "%s"\n\n[deps]\ngamma = "0.3.0"\n' "$LINE" > blitz.toml
printf '[package]\nname = "gamma"\nversion = "0.3.0"\nblitz = "%s"\n' "$LINE" > .blitz/pkg/gamma-0.3.0/blitz.toml
printf '[gamma]\nversion = "0.3.0"\nsha256 = "%064d"\nsource = "file:///none"\n\n[end]\n' 0 > blitz.lock
cat > .blitz/pkg/gamma-0.3.0/gamma.blz <<'BLZ'
pub enum GammaError
    Shut
    Locked
end

pub fn gamma_open(n: i64) -> Result<i64, GammaError>
    if n == 0 return Error(GammaError.Locked) end
    return Ok(n)
end
BLZ
for std in none json; do
    USE=""; IMPORT=""
    [ "$std" = none ] || { IMPORT=$'import "std/json.blz"\nimport "std/ws.blz"'; USE=$'    println(JSON.getString(JSON.newString(ambient, "a")))\n    println(WS_OPCODE_TEXT)'; }
    cat > src/main.blz <<BLZ
import "gamma/gamma.blz"
$IMPORT

enum ZKind
    One
end

enum EarlyKind
    A
    B
    C
end

fn fails(n: i64) -> Result<i64>
    if n == 0 return Error(ZKind.One) end
    if n == 1 return Error(EarlyKind.C) end
    return Ok(gamma_open(n - 2)?)
end

fn main()
    println(fails(2).ok)
$USE
end
BLZ
    "$BLITZC" run src/main.blz out.c > out.log 2>&1 || fail "a program with a package, $std of std/: $(cat out.log)"
    numbered out.c EarlyKind 1024
    numbered out.c GammaError 1027
    numbered out.c ZKind 1029
done
echo "error kind numbers: ok"
