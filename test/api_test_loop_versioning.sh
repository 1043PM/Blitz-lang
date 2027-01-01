#!/usr/bin/env bash
# Loop versioning (src/loop_version.blz): a counted loop whose checks a
# precheck can discharge runs a check-free copy when the precheck holds, and
# the loop as written otherwise. The copy may leave a check out only when it
# cannot fire, so the program means exactly what it meant before — this
# battery holds both halves of that to account.
#
# Three markers, read off the source:
#   // FAST  — the function is versioned and this line's check is in its
#              checked copy only (the precheck discharges it);
#   // BOTH  — the function is versioned and this line's check stays in both
#              copies (the precheck cannot discharge it);
#   // ONCE  — the function is NOT versioned (a write to the receiver, a call
#              that can reach it, a bound that can change): one copy, checked.
# Then every case runs twice, at -O0 and -O2: with inputs where the precheck
# holds (the exact value is printed, and an instrumented build proves the fast
# copy ran), and with inputs where it fails (the program stops with the
# message and the line it always stopped with, and the instrumented build
# proves the checked copy ran).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"     # BLZ_CSEM: flags every compile of emitted C carries
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

SRC="$TMP/lv.blz"
cat > "$SRC" <<'EOF'
struct Holder
    items: Vec<i64>
    tag: i64
end

fn arg(arena: *Arena) -> i64
    const line: string = Stdin.readLine(arena, 64) ?? "0"
    return line.trim(arena).toInt() ?? 0
end

fn grow(v: *Vec<i64>, x: i64)
    v.push(x)
end

fn twice(x: i64) -> i64
    return x + x         // ONCE
end

fn lv_sum(v: *Vec<i64>, n: i64) -> i64
    mut s: i64 = 0
    for i in 0 .. n
        const x: i64 = v[i]     // FAST
        s = s + x               // BOTH
    end
    return s
end

fn lv_bounds(v: *Vec<i64>, n: i64) -> i64
    mut last: i64 = 0
    for i in 0 .. n
        last = v[i]      // FAST
    end
    return last
end

fn lv_u8_count(n: i64) -> u8
    mut k: u8 = 0
    for i in 0 .. n
        k = k + 1        // FAST
    end
    return k
end

fn lv_row(v: *Vec<i64>, row: i64, w: i64) -> i64
    mut s: i64 = 0
    for j in 0 .. w
        const k: i64 = row * w + j  // FAST
        const x: i64 = v[k]         // FAST
        s = s + x                   // BOTH
    end
    return s
end

fn lv_row_last(v: *Vec<i64>, row: i64, w: i64) -> i64
    mut s: i64 = 0
    for j in 0 .. w
        const k: i64 = row * w + j  // FAST
        s = v[k]                    // FAST
    end
    return s
end

fn lv_bytes(b: *Vec<u8>, n: i64) -> i64
    mut t: i64 = 0
    mut j: i64 = 0
    loop
        if j == n break end
        t = t + b[j]     // FAST
        j = j + 1        // FAST
    end
    return t
end

fn lv_step2(v: *Vec<i64>, n: i64) -> i64
    mut t: i64 = 0
    mut j: i64 = 0
    loop
        if j >= n break end
        t = v[j]         // FAST
        j = j + 2        // FAST
    end
    return t
end

fn lv_stepvar(v: *Vec<i64>, n: i64, e: i64) -> i64
    mut t: i64 = 0
    mut j: i64 = 0
    loop
        if j >= n break end
        t = v[j]         // FAST
        j = j + e        // FAST
    end
    return t
end

fn lv_stepbreak(v: *Vec<i64>, n: i64, e: i64) -> i64
    mut t: i64 = 0
    mut j: i64 = 0
    loop
        if j >= n break end
        t = v[j]         // FAST
        if t > y_limit() break end
        j = j + e        // FAST
    end
    return t
end

fn y_limit() -> i64
    return 0
end

fn apply(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end

fn lv_closure(v: *Vec<i64>, n: i64) -> i64
    return apply(n, fn(m: i64) -> i64
        mut last: i64 = 0
        for i in 0 .. m
            last = v[i]      // FAST
        end
        return last
    end)
end

fn lv_match(v: *Vec<i64>, n: i64) -> i64
    mut c: i64 = 0
    for i in 0 .. n
        const x: i64 = v[i]  // FAST
        match x
            case 0 => c = c + 1      // BOTH
            case _ => c = c + 2      // BOTH
        end
    end
    return c
end

enum Failure
    Odd
end

fn half(x: i64, m: i64) -> Result<i64>
    if x % 2 == 1 return Error(Failure.Odd, "odd") end
    return Ok(x / 2 + m)
end

// A match arm's payload binding exists only inside the body: a value of the
// pass, never read before the loop.
fn lv_arm(v: *Vec<i64>, n: i64, m: i64) -> i64
    mut s: i64 = 0
    mut odd: i64 = 0
    for i in 0 .. n
        const x: i64 = v[i]                       // FAST
        match half(x, m)
            case Ok(j) => s = s + v[j]            // BOTH
            case Error(e) => odd = odd + e.length // BOTH
        end
    end
    return s + odd
end

fn lv_arm_guarded(v: *Vec<i64>, n: i64) -> i64
    mut s: i64 = 0
    mut odd: i64 = 0
    mut j: i64 = 0
    loop
        if j >= n break end
        const x: i64 = v[j]                       // FAST
        match half(x, 0)
            case Ok(h) => s = s + h               // BOTH
            case Error(e) => odd = odd + 1
        end
        j = j + 1
    end
    return s + odd
end

fn lv_checked(n: i64) -> i64
    mut t: i64 = 0
    for i in 0 .. n
        t = checked(i * 3) ?? -1     // FAST
    end
    return t
end

fn lv_string(s: string, n: i64) -> i64
    mut t: i64 = 0
    for i in 0 .. n
        t = t + s[i]     // FAST
    end
    return t
end

fn lv_down(n: i64) -> i16
    mut k: i16 = 0
    for i in 0 .. n
        k = k - 2        // FAST
    end
    return k
end

fn lv_from(v: *Vec<i64>, a: i64, b: i64) -> i64
    mut last: i64 = 0
    for i in a .. b
        last = v[i]      // FAST
    end
    return last
end

fn lv_field(h: *Holder, n: i64) -> i64
    mut last: i64 = 0
    for i in 0 .. n
        last = h.items[i]    // FAST
        h.tag = i            // a scalar store: allowed
    end
    return last
end

fn lv_null(p: *Vec<i64>, n: i64) -> i64
    mut s: i64 = 0
    for i in 0 .. n
        if i > 1000
            s = p[i]     // FAST
        end
    end
    return s
end

fn lv_hash(s: string, n: i64) -> u64
    mut h: u64 = 7
    for i in 0 .. n
        h = wrapping(h * 31 + s[i])   // FAST
    end
    return h
end

fn lv_pure_call(v: *Vec<i64>, n: i64) -> i64
    mut s: i64 = 0
    for i in 0 .. n
        s = twice(v[i])  // FAST
    end
    return s
end

fn un_push(v: *Vec<i64>, n: i64) -> i64
    mut last: i64 = 0
    for i in 0 .. n
        last = v[i]      // ONCE
        v.push(i)
    end
    return last
end

fn un_callee(v: *Vec<i64>, n: i64) -> i64
    mut last: i64 = 0
    for i in 0 .. n
        last = v[i]      // ONCE
        grow(v, i)
    end
    return last
end

fn un_escaped_bound(v: *Vec<i64>, n: i64) -> i64
    mut m: i64 = n
    mut p: *i64 = &m
    mut last: i64 = 0
    for i in 0 .. m
        last = v[i]      // ONCE
        raw(p[0]) = 0
    end
    return last
end

fn un_whole_store(v: *Vec<i64>, w: Vec<i64>, n: i64) -> i64
    mut last: i64 = 0
    for i in 0 .. n
        last = v[i]      // ONCE
        raw(v[0]) = w
    end
    return last
end

fn un_reassign(v: *Vec<i64>, w: *Vec<i64>, n: i64) -> i64
    mut p: *Vec<i64> = v
    mut last: i64 = 0
    for i in 0 .. n
        last = p[i]      // ONCE
        p = w
    end
    return last
end

// Two loops counting with `i` are two variables (ASTNode.binding_id): each is
// versioned, and each stops where it always did.
fn lv_sibling(v: *Vec<i64>, n: i64, m: i64) -> i64
    mut last: i64 = 0
    for i in 0 .. n
        last = v[i]      // FAST
    end
    for i in 0 .. m
        last = v[i]      // FAST
    end
    return last
end

// Two counters named `k` in sibling blocks, from different entry values: each
// precheck reads its own counter's entry, so the second still stops at 256.
fn lv_sibling_counter(n: i64, m: i64) -> u8
    mut r: u8 = 0
    if n > 0
        mut k: u8 = 0
        for i in 0 .. n
            k = k + 1    // FAST
        end
        r = k
    end
    if m > 0
        mut k: u8 = 200
        for i in 0 .. m
            k = k + 1    // FAST
        end
        r = k
    end
    return r
end

generic fn lv_generic<T>(v: *Vec<T>, n: i64) -> T
    mut last: T = v[0]
    for i in 0 .. n
        last = v[i]      // FAST
    end
    return last
end

fn main()
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    const op: i64 = arg(&arena)
    const x: i64 = arg(&arena)
    const y: i64 = arg(&arena)
    mut v: Vec<i64> = Vec.new(&arena, 16)
    for i in 0 .. 100
        v.push(i + 1)
    end
    mut b: Vec<u8> = Vec.filled(&arena, 100, 200)
    const s64: string = "abcdefghabcdefghabcdefghabcdefghabcdefghabcdefghabcdefghabcdefgh"
    if op == 1 println(lv_sum(&v, x)) end
    if op == 2 println(lv_bounds(&v, x)) end
    if op == 3 println(lv_u8_count(x)) end
    if op == 4 println(lv_row(&v, x, y)) end
    if op == 5 println(lv_row_last(&v, x, y)) end
    if op == 6 println(lv_bytes(&b, x)) end
    if op == 7 println(lv_step2(&v, x)) end
    if op == 8 println(lv_string(s64, x)) end
    if op == 9 println(lv_down(x)) end
    if op == 10 println(lv_from(&v, x, y)) end
    if op == 11
        mut h: Holder = Holder { items: Vec.filled(&arena, 40, 9), tag: 0 }
        println(lv_field(&h, x))
    end
    if op == 12
        mut none: *Vec<i64> = null
        println(lv_null(none, x))
    end
    if op == 13 println(lv_hash(s64, x)) end
    if op == 14 println(lv_pure_call(&v, x)) end
    if op == 15 println(un_push(&v, x)) end
    if op == 16 println(un_callee(&v, x)) end
    if op == 17 println(un_escaped_bound(&v, x)) end
    if op == 18 println(un_whole_store(&v, Vec.filled(&arena, 2, 5), x)) end
    if op == 19 println(lv_generic<i64>(&v, x)) end
    if op == 21 println(lv_stepvar(&v, x, y)) end
    if op == 22 println(lv_closure(&v, x)) end
    if op == 25 println(lv_stepbreak(&v, x, y)) end
    if op == 23 println(lv_match(&v, x)) end
    if op == 24 println(lv_checked(x)) end
    if op == 26 println(lv_arm(&v, x, y)) end
    if op == 27 println(lv_arm_guarded(&v, x)) end
    if op == 28 println(lv_sibling(&v, x, y)) end
    if op == 29 println(lv_sibling_counter(x, y)) end
    if op == 20
        mut w: Vec<i64> = Vec.filled(&arena, 2, 7)
        println(un_reassign(&v, &w, x))
    end
end
EOF
"$BLITZC" "$SRC" "$TMP/lv.c" > "$TMP/fe.log" 2>&1 || { cat "$TMP/fe.log"; fail "front end rejected the program"; }
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/lv.c" -o "$TMP/lv_O0" -O0 -lm -w || fail "gcc -O0 rejected the program"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/lv.c" -o "$TMP/lv_O2" -O2 -lm -w || fail "gcc -O2 rejected the program"
# The instrumented build: a precheck that holds says so on stderr.
sed -E 's/(__lv[0-9]+)_ok = 1; \}/\1_ok = 1; fputs("lv-fast\\n", stderr); }/g' "$TMP/lv.c" > "$TMP/lv_i.c"
grep -q 'lv-fast' "$TMP/lv_i.c" || fail "the instrumentation found no precheck to mark"
gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/lv_i.c" -o "$TMP/lv_I" -O0 -lm -w || fail "gcc rejected the instrumented program"

# The C body of function <name> (a plain name, or a generic instance's).
c_body() {
    awk -v fn="$1" '
        !inside && $0 ~ ("^[A-Za-z_][A-Za-z0-9_* ]* " fn "\\(") && $0 ~ /\{$/ { inside = 1 }
        inside { print }
        inside && /^}/ { exit }' "$TMP/lv.c"
}
# The body of the C function that holds <text>.
c_body_with() {
    awk -v want="$1" '
        /^[A-Za-z_][A-Za-z0-9_* ]* [A-Za-z_][A-Za-z0-9_]*\(.*\{$/ { buf = ""; inside = 1 }
        inside { buf = buf $0 "\n"; if (index($0, want)) hit = 1 }
        inside && /^}/ { inside = 0; if (hit) { printf "%s", buf; exit } }' "$TMP/lv.c"
}
# The function a source line belongs to.
fn_of() {
    awk -v want="$1" '
        /^(generic )?fn / { name = $0; sub(/^(generic )?fn /, "", name); sub(/[(<].*/, "", name) }
        NR == want { print name; exit }' "$SRC"
}

# The two copies of a versioned function's loop: the check-free one runs from
# the precheck's `if` to its `} else {`, the checked one from there to the
# matching `}` — both at the precheck's own indentation. A loop that also reads a
# string tests its generation once before it (`&& __gl<N>`, src/live_elide.blz),
# joined to the precheck: the copies are the same two. A function with several
# versioned loops (lv_sibling) gives each loop's copies, in order.
copy_of() {
    awk -v which="$1" '
        state == 0 && /_ok; \}\)( && __gl[0-9]+)?\) \{$/ { match($0, /^ */); ind = substr($0, 1, RLENGTH); state = 1; next }
        state == 1 && $0 == ind "} else {" { state = 2; next }
        state == 2 && $0 == ind "}" { state = 0 }
        state == 1 && which == "fast" { print }
        state == 2 && which == "checked" { print }'
}

marks=0
while IFS=: read -r line text; do
    fn=$(fn_of "$line")
    cfn="$fn"
    [ "$fn" = "lv_generic" ] && cfn="lv_generic_i64"
    body=$(c_body "$cfn")
    # A closure's loop is emitted in its helper, not in the function it is
    # written in: read the C function that holds the site.
    grep -qF "$SRC:$line\"" <<< "$body" || body=$(c_body_with "$SRC:$line\"")
    [ -n "$body" ] || fail "no C body found for $cfn (line $line)"
    site="$SRC:$line\""
    n=$(grep -oF "$site" <<< "$body" | wc -l)
    nf=$(copy_of fast <<< "$body" | grep -oF "$site" | wc -l)
    nc=$(copy_of checked <<< "$body" | grep -oF "$site" | wc -l)
    versioned=0
    grep -qE '__lv[0-9]+_ok = 1' <<< "$body" && versioned=1
    case "$text" in
        *'// FAST')
            [ "$versioned" -eq 1 ] || fail "line $line ($fn) is marked FAST but $fn is not versioned"
            [ "$nf" -eq 0 ] && [ "$nc" -ge 1 ] || fail "line $line ($fn) is marked FAST: its checks appear $nf times in the check-free copy and $nc in the checked one";;
        *'// BOTH')
            [ "$versioned" -eq 1 ] || fail "line $line ($fn) is marked BOTH but $fn is not versioned"
            [ "$nf" -ge 1 ] && [ "$nf" -eq "$nc" ] || fail "line $line ($fn) is marked BOTH: its checks appear $nf times in the check-free copy and $nc in the checked one";;
        *'// ONCE')
            [ "$versioned" -eq 0 ] || fail "line $line ($fn) is marked ONCE but $fn was versioned"
            [ "$n" -ge 1 ] || fail "line $line ($fn) is marked ONCE but carries no check";;
    esac
    marks=$((marks + 1))
done < <(grep -nE '// (FAST|BOTH|ONCE)$' "$SRC")
[ "$marks" -ge 45 ] || fail "the marked lines were not all found ($marks)"

# The line of the <n>th (default first) marked line inside function <fn>.
mark_line() {
    awk -v fn="fn $1[(<]" -v want="${2:-1}" '
        $0 ~ fn { inside = 1 }
        inside && /\/\/ (FAST|BOTH|ONCE)$/ { seen++; if (seen == want) { print NR; exit } }' "$SRC"
}

runs=0
# expect_value <op> <x> <y> <printed> <fast|checked>
expect_value() {
    local out rc bin fast
    for bin in "$TMP/lv_O0" "$TMP/lv_O2"; do
        out=$(printf '%s\n' "$1" "$2" "$3" | "$bin" 2>&1); rc=$?
        [ "$rc" -eq 0 ] || fail "case $1 ($2, $3) stopped ($(basename "$bin")): $out"
        [ "$out" = "$4" ] || fail "case $1 ($2, $3) ($(basename "$bin")): got $out, want $4"
        runs=$((runs + 1))
    done
    fast=$(printf '%s\n' "$1" "$2" "$3" | "$TMP/lv_I" 2>&1 >/dev/null | grep -c 'lv-fast')
    if [ "$5" = fast ]; then
        [ "$fast" -ge 1 ] || fail "case $1 ($2, $3): the check-free copy never ran"
    else
        [ "$fast" -eq 0 ] || fail "case $1 ($2, $3): the check-free copy ran where the precheck must fail"
    fi
}
# expect_stop <op> <x> <y> <exact stderr>
expect_stop() {
    local out err rc bin fast
    for bin in "$TMP/lv_O0" "$TMP/lv_O2"; do
        printf '%s\n' "$1" "$2" "$3" | "$bin" > "$TMP/out" 2> "$TMP/err"; rc=$?
        out=$(cat "$TMP/out"); err=$(cat "$TMP/err")
        [ "$rc" -ne 0 ] || fail "case $1 ($2, $3) did not stop ($(basename "$bin")); printed: $out"
        [ "$err" = "$4" ] || fail "case $1 ($2, $3) ($(basename "$bin")): stderr
  got:  $err
  want: $4"
        runs=$((runs + 1))
    done
    fast=$(printf '%s\n' "$1" "$2" "$3" | "$TMP/lv_I" 2>&1 >/dev/null | grep -c 'lv-fast')
    [ "$fast" -eq 0 ] || fail "case $1 ($2, $3): stopped, but through the check-free copy"
}
bstop() { echo "bounds: $1 (index $2, length $3) at $SRC:$(mark_line "$4" "${5:-1}")"; }
ostop() { echo "overflow: $1 at $SRC:$(mark_line "$2" "${3:-1}")"; }
MAX=9223372036854775807

expect_value 1 100 0 5050 fast
expect_stop 1 101 0 "$(bstop 'v[i]' 100 100 lv_sum)"
expect_value 1 -1 0 0 checked                # no iteration: nothing to version
expect_value 2 100 0 100 fast
expect_value 2 1 0 1 checked                 # one pass: the precheck could only lose
expect_stop 2 102 0 "$(bstop 'v[i]' 100 100 lv_bounds)"
expect_value 3 255 0 255 fast
expect_stop 3 256 0 "$(ostop 'k + 1' lv_u8_count)"
expect_value 4 1 50 3775 fast
expect_stop 4 2 50 "$(bstop 'v[k]' 100 100 lv_row 2)"
expect_value 5 1 50 100 fast
expect_stop 5 2 50 "$(bstop 'v[k]' 100 100 lv_row_last 2)"
expect_stop 5 $MAX 50 "$(ostop 'row * w' lv_row_last)"
expect_value 6 100 0 20000 fast
expect_stop 6 101 0 "$(bstop 'b[j]' 100 100 lv_bytes)"
expect_value 7 100 0 99 fast
expect_stop 7 101 0 "$(bstop 'v[j]' 100 100 lv_step2)"
expect_value 21 100 3 100 fast
expect_stop 21 100 -1 "$(bstop 'v[j]' -1 100 lv_stepvar)"   # a step below 1 fails the precheck
expect_value 25 100 3 1 fast
expect_value 25 100 0 1 checked              # a zero step: the loop leaves by its break
expect_value 22 100 0 100 fast
expect_stop 22 101 0 "$(bstop 'v[i]' 100 100 lv_closure)"
expect_value 23 100 0 200 fast
expect_stop 23 101 0 "$(bstop 'v[i]' 100 100 lv_match)"
expect_value 24 100 0 297 fast
expect_value 26 100 0 1475 fast
expect_stop 26 101 0 "$(bstop 'v[i]' 100 100 lv_arm)"
expect_value 27 100 0 1325 fast
expect_stop 27 101 0 "$(bstop 'v[j]' 100 100 lv_arm_guarded)"
expect_value 8 64 0 6432 fast
expect_stop 8 65 0 "$(bstop 's[i]' 64 64 lv_string)"
expect_value 9 1000 0 -2000 fast
expect_stop 9 16385 0 "$(ostop 'k - 2' lv_down)"
expect_value 10 3 100 100 fast
expect_stop 10 -1 50 "$(bstop 'v[i]' -1 100 lv_from)"
expect_value 11 40 0 9 fast
expect_stop 11 41 0 "$(bstop 'h.items[i]' 40 40 lv_field)"
expect_value 12 100 0 0 checked              # a null receiver fails the precheck, not the program
expect_value 13 64 0 5960720106561969191 fast
expect_stop 13 65 0 "$(bstop 's[i]' 64 64 lv_hash)"
expect_value 14 100 0 200 fast
expect_stop 14 101 0 "$(bstop 'v[i]' 100 100 lv_pure_call)"
expect_value 15 3 0 3 checked
expect_value 16 3 0 3 checked
expect_value 17 3 0 3 checked              # the bound is read once (#636): three passes, though the body zeroes m
expect_value 18 2 0 5 checked
expect_value 20 2 0 7 checked
expect_stop 20 3 0 "$(bstop 'p[i]' 2 2 un_reassign)"
expect_value 28 100 100 100 fast
expect_stop 28 101 0 "$(bstop 'v[i]' 100 100 lv_sibling)"
expect_stop 28 1 101 "$(bstop 'v[i]' 100 100 lv_sibling 2)"   # the first loop runs once, checked
expect_value 29 55 55 255 fast
expect_stop 29 1 56 "$(ostop 'k + 1' lv_sibling_counter 2)"   # the first loop runs once, checked
expect_value 19 100 0 100 fast
expect_stop 19 101 0 "$(bstop 'v[i]' 100 100 lv_generic)"

echo "PASS api_test_loop_versioning.sh ($marks marked sites, $runs runs)"
