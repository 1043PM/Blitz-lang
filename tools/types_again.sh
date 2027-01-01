#!/usr/bin/env bash
#
# THE TYPE THAT A NODE KEEPS IS THE ONE THAT WORKING IT OUT AGAIN GIVES.
#
# WHY. TC_resolve_expr_type answers with the type that the expression pass recorded
# on the node (ASTNode.type_kept), and works it out from the node's parts only where
# none is kept. docs/ai/skills/01_ast_architecture.md §6 says why nothing that the
# answer is read off moves after it is recorded, and which places make that false and
# take the type back (TC_take_type_back). A new rule that writes on a node, gives a part
# of it another slot, or asks for it where one of its names says something else, can make
# it false too, and nothing would say so: the checks after it would be judged by a type
# that the program doesn't have.
#
# HOW. With BLITZ_TYPES_AGAIN set (src/types_again.blz) each kept answer is worked out
# once more with nothing kept, and one that differs is told. It is one more trace channel
# of the corpus pass (tools/corpus_emit.sh): every .blz that is ours, the refused ones too.
#
# A CHECK THAT CANNOT FAIL PROVES NOTHING. Each place that takes a type back is told to
# leave it, over each program that needs it, and the stale type has to be told. The places
# are read off src/, so a new one fails here until it has a program. A place that has two
# ways in has a program for each (<place>-<way>.blz), so that neither loses its own unseen.
# And the check has to have run over each program that was compiled.
#
# WHAT IT DOES NOT CATCH. A stale type of a shape that no program of ours has, or one that
# nothing asks for after it is stale.
#
# Usage: tools/types_again.sh [blitzc]
# EVIDENCE(ast-types-again): each kept type is worked out again and a differing one told
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2
BIN="$(realpath "${1:-build/blitzc}")" || exit 2
tmp="$(mktemp -d "${TMPDIR:-/tmp}/types_again.XXXXXX")"
trap 'rm -rf "$tmp" ${OWN_PASS:+"$OWN_PASS"}' EXIT
fail=0

# What each place needs to be missed.
cat > "$tmp/constant.blz" <<'B'
fn half(x: f32) -> f32
    return x * 0.5
end

fn main()
    const a: f32 = 1.5
    println(half(a + 2.5) > 1.0)
end
B
cat > "$tmp/overflow-try.blz" <<'B'
fn low(n: i64) -> Result<u8>
    const a: u8 = checked(n - 200)?
    return Ok(a)
end

fn main()
    println(low(300).ok)
end
B
# (A slot that a program declares is announced before its value is checked, and a `??` has its type from it then.
# One that the language fixes, as a range's bound, is not.)
cat > "$tmp/overflow-default.blz" <<'B'
fn main()
    const u: u64 = 3
    for i in 0 .. checked(u) ?? 0
        println(i)
    end
end
B
cat > "$tmp/hidden.blz" <<'B'
fn mk(n: i64) -> Vec<Result<i64>> allocs
    mut v: Vec<Result<i64>> = Vec.new(ambient, n)
    for i in 0 .. n v.push(Ok(i)) end
    return v
end

fn main()
    const v: i64 = 3
    if v > 1
        mut v: Vec<Result<i64>> = mk(v + 1)
        println(v.length)
    end
end
B
places="$(grep -ohE 'TC_take_type_back\(tc, [a-z]+, "[a-z]+"\)' src/*.blz | grep -oE '"[a-z]+"' | tr -d '"' | sort -u)"
[ -n "$places" ] || { echo "✗ types_again: no place of src/ takes a type back: this check reads them by TC_take_type_back(tc, <node>, \"<place>\")" >&2; exit 1; }
for place in $places; do
    ways=0
    for program in "$tmp/$place.blz" "$tmp/$place"-*.blz; do
        [ -f "$program" ] || continue
        ways=$((ways + 1))
        way="$(basename "$program" .blz)"
        for how in 1 "$place"; do
            BLITZ_HOME="$REPO" BLITZ_TYPES_AGAIN="$how" "$BIN" run "$program" "$tmp/o.c" > /dev/null 2> "$tmp/$way.$how"
        done
        if ! grep -q '^TYPESAGAIN	count	[1-9]' "$tmp/$way.1" || grep -q '^TYPESAGAIN	stale' "$tmp/$way.1"; then
            echo "✗ types_again: the program $way.blz is stale, or asked nothing, with nothing planted:" >&2; cat "$tmp/$way.1" >&2; fail=1
        elif ! grep -q '^TYPESAGAIN	stale' "$tmp/$way.$place"; then
            echo "✗ types_again: \"$place\" was told to leave the type it takes back, and nothing is told stale in $way.blz: this check sees nothing there" >&2; fail=1
        fi
    done
    if [ "$ways" -eq 0 ]; then
        echo "✗ types_again: \"$place\" takes a type back, and no program here needs it: add one that is told stale under BLITZ_TYPES_AGAIN=$place" >&2
        fail=1
    fi
done

PASS="$(tools/corpus_emit.sh --for "$BIN")" || exit 2
[ "$PASS" = "${BLITZ_CORPUS_EMIT:-}" ] || OWN_PASS="$PASS"
awk -F'\t' -v d="$PASS/u" '{
    err = d "/" $1 ".err"; n = 0; ran = 0
    while ((getline l < err) > 0) if (l ~ /^TYPESAGAIN\t/) {
        split(l, p, "\t")
        if (p[2] == "count") { n += p[3]; ran = 1 } else { stale++; print "stale\t" $3 "\t" l }
    }
    close(err); asked += n; files++; if (n > 0) some++
    if (!ran && $2 == 0) print "none\t" $3
}
END { printf "sum\t%d\t%d\t%d\t%d\n", files, some, asked, stale }' "$PASS/index.tsv" > "$tmp/all"
if grep -q '^stale' "$tmp/all"; then
    echo "✗ types_again: a node answers a type that is no longer its own (kept, and worked out now). Whoever wrote on it, or on a part of it, after TC_record_value_type takes the type back (TC_take_type_back, src/tc_typeresolve.blz):" >&2
    head -n 20 < <(grep '^stale' "$tmp/all" | cut -f2,5- | sort | uniq -c | sort -rn) >&2
    fail=1
fi
if grep -q '^none' "$tmp/all"; then
    echo "✗ types_again: compiled, and the check never ran over:" >&2; head -n 10 < <(grep '^none' "$tmp/all" | cut -f2) >&2; fail=1
fi
[ "$fail" -eq 0 ] || exit 1
awk -F'\t' -v p="$(echo $places | sed 's/ /, /g')" '$1 == "sum" { printf "types_again: %d kept answers of %d programs worked out again (%d inputs), none another; a type that is not taken back is told at each place that does (%s)\n", $4, $3, $2, p }' "$tmp/all"
