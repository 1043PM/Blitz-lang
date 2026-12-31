#!/usr/bin/env bash
# The names a function's own temporaries take are of that function: a construct
# added to one file changes the C of no other (CodeGen_names_open in
# src/codegen_contract.blz), so a build from units compiles that file's unit alone.
#
# Two files hold the same function, which has every construct whose lowering names
# something by a number. One grows from an empty body to all of them, one construct
# at a time. The other's unit, and every unit of std/ that was there, stays the same
# byte for byte. A name of the whole program (a closure's, a spawned task's) is not
# asked about: it is a symbol, and not a temporary (#1934).
#
# Which names are read is asked of the unit that does not change: it holds each kind,
# or the test would pass for a kind it never saw.
set -euo pipefail
BLITZC="$(cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"

cat > prog.blz <<'BLZ'
import "grows.blz"
import "other.blz"
fn main()
    mut arena: Arena = Arena.new(4096)
    defer arena.destroy()
    mut v: Vec<i64> = Vec.new(&arena, 4)
    v.push(3)
    v.push(4)
    v.push(5)
    println(grows(v, 1, "abc"))
    println(other(v, 1, "abc"))
end
BLZ

# The constructs, one to a file. `FN` is the function's name and `PtFN` its struct's.
cat > k1 <<'BLZ'
    t = t + v[i] * 7 + v[i] * v[i]
BLZ
cat > k2 <<'BLZ'
    const c: Result<i64> = checked(t + v[i])
    if c.ok t = c.value end
BLZ
cat > k3 <<'BLZ'
    match v[i] + 1
        case 5 => t = t + 1
        case _ => t = t + 2
    end
BLZ
cat > k4 <<'BLZ'
    t = t + FN_sum(&PtFN { a: i }, 2)
BLZ
cat > k5 <<'BLZ'
    mut m: PtFN = PtFN { a: 1 }
    t = FN_next(&m) * 10 - FN_next(&m)
    t = t + FN_sum(&PtFN { a: FN_next(&m) }, FN_next(&m))
BLZ
cat > k6 <<'BLZ'
    for k in 0 .. v.length
        t = t + v[k]
    end
BLZ
cat > k7 <<'BLZ'
    for k in 0 .. s.length
        if s[k] == 98 t = t + 1 end
    end
BLZ
cat > k8 <<'BLZ'
    match s.view(0, 1)
        case "a" => t = t + 1
        case _ => t = t + 2
    end
BLZ
write() {  # write <fn> <constructs...>
    local fn="$1"; shift
    { cat <<'BLZ'
struct PtFN
    a: i64
end
fn FN_sum(p: *PtFN, q: i64) -> i64
    return p.a + q
end
fn FN_next(m: *PtFN) -> i64
    m.a = m.a + 1
    return m.a
end
pub fn FN(v: Vec<i64>, i: i64, s: string) -> i64
    require i < 100
    ensure result + 1000 >= old(v.length)
    mut t: i64 = v.length
BLZ
      [ $# = 0 ] || cat "$@"
      printf '    return t\nend\n'
    } | sed "s/PtFN/Pt_$fn/g; s/FN/$fn/g" > "$fn.blz"
}
emit() {  # emit <units dir>
    rm -rf "$1" && mkdir "$1"
    BLITZ_UNITS_DIR="$TMP/$1" "$BLITZC" run prog.blz "$1.c" > fe.log 2>&1 || fail "the compiler refused the program" "$(cat fe.log)"
    [ -f "$1/manifest" ] || fail "the program was not cut"
}
unit() { awk -v f="$2" '$1 == "unit" && $3 == f { print $2 }' "$1/manifest"; }

write other k1 k2 k3 k4 k5 k6 k7 k8
write grows
emit u
own="u/u$(unit u other.blz).c"
for name in __blz_a __blz_ovf_f __blitz_scrut_ __blz_lit __exact_o __lv __gl __gm __blitz_old_; do
    grep -qE "$name[0-9]" "$own" || fail "no name $name<N> in the file that stays: this test asks nothing of it"
done
grown=()
for k in k1 k2 k3 k4 k5 k6 k7 k8; do
    grown+=("$k")
    write grows "${grown[@]}"
    emit e
    diff=""
    while read -r _ n name; do
        [ "$name" = grows.blz ] || cmp -s "u/u$n.c" "e/u$(unit e "$name").c" || diff="$diff$name "
    done < <(grep '^unit ' u/manifest)
    [ -z "$diff" ] || fail "a construct added to grows.blz changed the units of: $diff" "$(cat "$k"; diff "$own" "e/u$(unit e other.blz).c" | cut -c1-300 | head -6)"
done
echo "PASS api_test_units_names.sh (${#grown[@]} constructs)"
