#!/usr/bin/env bash
# The spec lock (src/spec_lock.blz, R70 R8, #164): `blitz.spec.lock`
# pins selected contract clauses and `test` blocks by hash, and every compile of
# a program under the lock refuses it (E_SPEC_LOCK) when a pinned item changed
# or is gone. The implementer cannot silence it from the code side; the only
# way to change a pinned item is to re-pin it, in the lock file.
#
# What a green `blz check` cannot show is that the lock FIRES, so every case
# here builds a program and asks:
#
#   1. `spec pin` writes the lock; `spec status` reads it; the test hash is the
#      `graph dump` hash
#   2. what is NOT pinned: a body change compiles; whitespace and a comment in a
#      clause are not a change
#   3. what IS a change: a clause removed, loosened, reordered, a name renamed
#      inside it; a test edited, a comment added inside the block; a test
#      deleted; the declaration renamed (missing) — each E_SPEC_LOCK, naming the
#      item, the pinned hash and what it reads now, in `verify`, a plain
#      compile, `run` (what `blz test <file>` compiles) and `api`, text and JSON
#   4. re-pinning is the one way past it, and it is an edit of the lock file
#   5. the lock is found by walking up from the file's directory
#   6. `spec pin` refuses what cannot be pinned (E_SPEC_ITEM) and leaves the
#      lock as it was; a damaged lock line is E_SPEC_LOCK, not silence
#   7. struct invariants and machine transitions pin too
#   8. a lock that 0.13.0 wrote holds: a clause is known by its instance's own
#      name (`gid_i64`), whatever is shown of it (`gid<i64>`)
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:-$REPO/build/blitzc}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
export BLITZ_HOME="$REPO"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_spec_lock_test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }
cd "$TMP" || exit 1

# The program: a contract the body meets, two tests, a struct invariant, a machine.
write_prog() {  # $1 = file, $2 = the discount function's clause lines, $3 = the body expr, $4 = the square test's assert
    cat > "$1" <<EOF
struct Shelf
    units: i64
    invariant units >= 0
end

machine Door
    state Open
    state Closed terminal
    on close(n: i64): Open -> Closed
        require n > 0
    end
end

fn discount(price: i64, percent: i64) -> i64
$2
    return $3
end

fn square(n: i64) -> i64
    return n * n
end

test "square multiplies a number by itself"
    $4
end

test "discount of nothing is the price"
    assertEq(discount(50, 0), 50)?
end
EOF
}
CLAUSES='    require percent >= 0 and percent <= 100
    require price >= 0
    ensure result <= price'
write_prog main.blz "$CLAUSES" "price - price * percent / 100" "assertEq(square(5), 25)?"

# ── 1. pin, status, the graph dump hash ──────────────────────────────────────
OUT="$("$BLITZC" spec pin main.blz fn:discount "test:square multiplies a number by itself" 2>&1)" || fail "1: pin failed" "$OUT"
[ -f blitz.spec.lock ] || fail "1: no blitz.spec.lock written"
grep -q "^fn:discount	" blitz.spec.lock || fail "1: fn:discount is not in the lock" "$(cat blitz.spec.lock)"
grep -q "^test:square multiplies a number by itself	" blitz.spec.lock || fail "1: the test is not in the lock" "$(cat blitz.spec.lock)"
grep -qF "require percent >= 0 and percent <= 100; require price >= 0; ensure result <= price" blitz.spec.lock || fail "1: the lock does not say what the contract pin covers" "$(cat blitz.spec.lock)"
PIN_HASH="$(awk -F'\t' '$1 == "test:square multiplies a number by itself" { print $2 }' blitz.spec.lock)"
DUMP_HASH="$("$BLITZC" graph dump main.blz | jq -r '.decls[] | select(.id == "test:square multiplies a number by itself") | .hash')"
[ -n "$PIN_HASH" ] && [ "$PIN_HASH" = "$DUMP_HASH" ] || fail "1: the pinned test hash ($PIN_HASH) is not the graph dump hash ($DUMP_HASH)"
OUT="$("$BLITZC" spec status main.blz 2>&1)" || fail "1: status is not ok on the program as pinned" "$OUT"
grep -q "^ok	fn:discount" <<< "$OUT" || fail "1: status does not say ok for fn:discount" "$OUT"
OUT="$("$BLITZC" spec status main.blz --json 2>&1)" || fail "1: status --json failed" "$OUT"
jq -e '.success == true and .spec_lock == "blitz.spec.lock" and (.pinned | length) == 2 and all(.pinned[]; .status == "ok")' <<< "$OUT" >/dev/null || fail "1: status --json shape" "$OUT"
"$BLITZC" verify main.blz > /dev/null 2>&1 || fail "1: verify fails on the program as pinned"
OUT="$("$BLITZC" verify main.blz --json)" || fail "1: verify --json fails on the program as pinned"
jq -e '.certificate.spec_lock == "blitz.spec.lock" and (.certificate.pinned | length) == 2' <<< "$OUT" >/dev/null || fail "1: the certificate does not carry the pins" "$OUT"
cp blitz.spec.lock lock.orig

# ── 2. what is not pinned ────────────────────────────────────────────────────
write_prog main.blz "$CLAUSES" "price - (price * percent) / 100" "assertEq(square(5), 25)?"
"$BLITZC" main.blz out.c > /dev/null 2>&1 || fail "2: a body change under the lock does not compile"
write_prog main.blz '    require   percent >= 0   and percent <= 100   // percent is a percentage
    require price >= 0
    ensure result <= price' "price - price * percent / 100" "assertEq(square(5), 25)?"
"$BLITZC" main.blz out.c > /dev/null 2>&1 || fail "2: whitespace and a comment in a clause count as a change"

# ── 3. what is a change ──────────────────────────────────────────────────────
expect_lock() {  # $1 = case, $2 = text the E_SPEC_LOCK must carry
    local out
    out="$("$BLITZC" verify main.blz 2>&1)" && fail "3 ($1): verify accepted the changed item" "$out"
    grep -q "^E_SPEC_LOCK: pinned item" <<< "$out" || fail "3 ($1): no E_SPEC_LOCK" "$out"
    grep -qF -- "$2" <<< "$out" || fail "3 ($1): the diagnostic does not say \`$2\`" "$out"
}
write_prog main.blz '    require percent >= 0 and percent <= 100
    require price >= 0' "price - price * percent / 100 + 1" "assertEq(square(5), 25)?"
expect_lock "ensure removed" "fn:discount changed"
grep -q "ensure result <= price" <<< "$("$BLITZC" verify main.blz 2>&1)" || fail "3 (ensure removed): the diagnostic does not say what was pinned"
grep -q "at main.blz:" <<< "$("$BLITZC" verify main.blz 2>&1)" || fail "3 (ensure removed): the diagnostic names no line"
# a plain compile, `run` (what `blz test <file>` compiles), the JSON envelope, api
"$BLITZC" main.blz out.c > /dev/null 2>&1 && fail "3: a plain compile accepted the changed item"
"$BLITZC" run main.blz out.c > /dev/null 2>&1 && fail "3: \`run\` (the \`blz test <file>\` compile) accepted the changed item"
OUT="$("$BLITZC" main.blz out.c --json 2>/dev/null)" && fail "3: --json accepted the changed item"
jq -e '.success == false and .phase == "spec" and .errors[0].code == "E_SPEC_LOCK" and .errors[0].file == "main.blz" and .errors[0].line > 0' <<< "$OUT" >/dev/null || fail "3: the --json envelope shape" "$OUT"
OUT="$(printf '{"mode":"full","source":"main.blz"}\n' | "$BLITZC" api 2>/dev/null)"
jq -e '.success == false and .phase == "spec" and .errors[0].code == "E_SPEC_LOCK"' <<< "$OUT" >/dev/null || fail "3: the api envelope shape" "$OUT"
write_prog main.blz '    require percent >= 0 and percent <= 100
    require price >= 0
    ensure result <= price + 1' "price - price * percent / 100 + 1" "assertEq(square(5), 25)?"
expect_lock "ensure loosened" "ensure result <= price + 1"
write_prog main.blz '    require price >= 0
    require percent >= 0 and percent <= 100
    ensure result <= price' "price - price * percent / 100" "assertEq(square(5), 25)?"
expect_lock "clauses reordered" "fn:discount changed"
write_prog main.blz '    require percent >= 0 and percent <= 100
    require price >= 0
    ensure result <= percent' "price - price * percent / 100" "assertEq(square(5), 25)?"
expect_lock "a name renamed inside the clause" "ensure result <= percent"
write_prog main.blz "$CLAUSES" "price - price * percent / 100" "assertEq(square(5), 24)?"
expect_lock "test edited" "test:square multiplies a number by itself changed"
write_prog main.blz "$CLAUSES" "price - price * percent / 100" "assertEq(square(5), 25)?   // the easy path edits this"
expect_lock "a comment inside the pinned block" "test:square multiplies a number by itself changed"
write_prog main.blz "$CLAUSES" "price - price * percent / 100" "assertEq(square(5), 25)?"
sed -i.bak '/^test "square multiplies/,/^end/d' main.blz && rm -f main.blz.bak
expect_lock "test deleted" "test:square multiplies a number by itself is missing"
write_prog main.blz "$CLAUSES" "price - price * percent / 100" "assertEq(square(5), 25)?"
sed -i.bak 's/^fn discount(/fn rebate(/; s/discount(50, 0)/rebate(50, 0)/' main.blz && rm -f main.blz.bak
expect_lock "declaration renamed" "fn:discount is missing"
cmp -s blitz.spec.lock lock.orig || fail "3: a refused compile touched the lock"

# ── 4. re-pinning is the way past, and it is an edit of the lock ─────────────
write_prog main.blz '    require percent >= 0 and percent <= 100
    require price >= 0
    ensure result <= price + 1' "price - price * percent / 100 + 1" "assertEq(square(5), 25)?"
OUT="$("$BLITZC" spec pin main.blz fn:discount 2>&1)" || fail "4: re-pin failed" "$OUT"
cmp -s blitz.spec.lock lock.orig && fail "4: re-pinning did not change the lock file"
"$BLITZC" verify main.blz > /dev/null 2>&1 || fail "4: the re-pinned program is still refused"
grep -qF "ensure result <= price + 1" blitz.spec.lock || fail "4: the lock does not carry the re-pinned clause" "$(cat blitz.spec.lock)"
[ "$(grep -c '^fn:discount	' blitz.spec.lock)" = 1 ] || fail "4: re-pinning duplicated the entry" "$(cat blitz.spec.lock)"
cp lock.orig blitz.spec.lock
write_prog main.blz "$CLAUSES" "price - price * percent / 100" "assertEq(square(5), 25)?"

# ── 5. the lock is found by walking up ───────────────────────────────────────
mkdir -p sub/deeper
cp main.blz sub/deeper/prog.blz
"$BLITZC" verify sub/deeper/prog.blz > /dev/null 2>&1 || fail "5: the lock above refuses the unchanged program below"
write_prog sub/deeper/prog.blz '    require price >= 0' "price" "assertEq(square(5), 25)?"
OUT="$("$BLITZC" verify sub/deeper/prog.blz 2>&1)" && fail "5: the lock two directories up did not apply" "$OUT"
grep -q "E_SPEC_LOCK: pinned item fn:discount changed: the spec lock blitz.spec.lock" <<< "$OUT" || fail "5: the diagnostic does not name the lock that applied" "$OUT"
rm -rf sub

# ── 6. what cannot be pinned; a damaged lock ─────────────────────────────────
for bad in fn:square struct:Nope machine:Nope "test:no such test" nonsense "kind:x"; do
    OUT="$("$BLITZC" spec pin main.blz "$bad" 2>&1)" && fail "6: pinned \`$bad\`" "$OUT"
    grep -q "^E_SPEC_ITEM: $bad cannot be pinned" <<< "$OUT" || fail "6: no E_SPEC_ITEM for \`$bad\`" "$OUT"
    cmp -s blitz.spec.lock lock.orig || fail "6: a refused pin (\`$bad\`) changed the lock"
done
OUT="$("$BLITZC" spec pin main.blz fn:square 2>&1)"
grep -q "never a body" <<< "$OUT" || fail "6: pinning a contract-less fn does not say what a pin covers" "$OUT"
OUT="$("$BLITZC" spec pin main.blz fn:discount fn:square 2>&1)" && fail "6: a batch with one unpinnable item was accepted" "$OUT"
cmp -s blitz.spec.lock lock.orig || fail "6: a refused batch changed the lock"
OUT="$("$BLITZC" spec pin main.blz fn:square --json 2>/dev/null)"
jq -e '.success == false and .error.code == "E_SPEC_ITEM"' <<< "$OUT" >/dev/null || fail "6: the --json refusal shape" "$OUT"
printf 'fn:discount nohash\n' >> blitz.spec.lock
OUT="$("$BLITZC" verify main.blz 2>&1)" && fail "6: a damaged lock line was accepted" "$OUT"
grep -q "E_SPEC_LOCK: blitz.spec.lock:[0-9]*: not a lock entry" <<< "$OUT" || fail "6: a damaged lock line is not named" "$OUT"
cp lock.orig blitz.spec.lock

# ── 7. struct invariants and machine transitions ─────────────────────────────
OUT="$("$BLITZC" spec pin main.blz struct:Shelf machine:Door 2>&1)" || fail "7: pinning the struct and the machine failed" "$OUT"
grep -qF "invariant units >= 0" blitz.spec.lock || fail "7: the invariant is not what the struct pin covers" "$(cat blitz.spec.lock)"
grep -qF "Door.close require n > 0" blitz.spec.lock || fail "7: the transition clause is not what the machine pin covers" "$(cat blitz.spec.lock)"
sed -i.bak 's/    invariant units >= 0/    invariant units >= -1/' main.blz && rm -f main.blz.bak
expect_lock "invariant loosened" "struct:Shelf changed"
write_prog main.blz "$CLAUSES" "price - price * percent / 100" "assertEq(square(5), 25)?"
sed -i.bak 's/        require n > 0/        require n >= 0/' main.blz && rm -f main.blz.bak
expect_lock "transition require loosened" "machine:Door changed"
write_prog main.blz "$CLAUSES" "price - price * percent / 100" "assertEq(square(5), 25)?"
"$BLITZC" verify main.blz > /dev/null 2>&1 || fail "7: the restored program is refused"

# ── 8. a lock that 0.13.0 wrote, on clauses with a generic's call and a pipeline ─
mkdir named && cd named || exit 1
cat > named.blz <<'EOF'
generic fn gid<T>(n: T) -> T
    return n
end

generic fn pos<T>(n: T) -> bool
    return n > 0
end

fn twice(n: i64) -> i64
    return n * 2
end

fn need(n: i64) -> i64
    require gid<i64>(n) > 0
    require (n |> twice()) < 1000
    ensure result == gid<i64>(n)
    return n
end

struct Weight
    grams: i64
    invariant pos<i64>(grams)
end

fn main()
    const w = Weight { grams: 3 }
    println(need(w.grams))
end
EOF
printf 'fn:need\ta54656c58239add1\trequire gid_i64(n) > 0; require n |> twice() < 1000; ensure result == gid_i64(n)\nstruct:Weight\td4ba478982375c7f\tinvariant pos_i64(grams)\n' > blitz.spec.lock
OUT="$("$BLITZC" verify named.blz 2>&1)" || fail "8: 0.13.0's lock refuses the program it was written for" "$OUT"
sed -i.bak 's/require gid<i64>(n) > 0/require gid<i64>(n) >= 0/' named.blz && rm -f named.blz.bak
OUT="$("$BLITZC" verify named.blz 2>&1)" && fail "8: a loosened clause passes 0.13.0's lock" "$OUT"
grep -qF "it now reads" <<< "$OUT" && grep -qF "(require gid<i64>(n) >= 0; require (n |> twice()) < 1000; ensure result == gid<i64>(n))" <<< "$OUT" || fail "8: the clauses are not shown as the program writes them" "$OUT"
sed -i.bak 's/gid<i64>(n) >= 0/gid<i32>(wrapping(n)) > 0/' named.blz && rm -f named.blz.bak
OUT="$("$BLITZC" verify named.blz 2>&1)" && fail "8: another instance passes 0.13.0's lock" "$OUT"
grep -q "E_SPEC_LOCK: pinned item fn:need changed" <<< "$OUT" || fail "8: another instance is not a change" "$OUT"
cd .. || exit 1

echo "spec lock: pin, status, every change shape refused, re-pin, walk-up, E_SPEC_ITEM, struct and machine pins, a lock of 0.13.0 — ok"
exit 0
