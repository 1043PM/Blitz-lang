#!/usr/bin/env bash
# When `blz mutate` uses a result it saved, and that `blz cert --mutation` never
# does (src/mutate_saved.blz, #1741). A saved result is read only from the
# user's own cache directory, only when everything that produced it is the same,
# compared whole; a certificate is computed from nothing.
#
#   1. nothing in the project is read: an edited or planted .blitz_mutate_cache
#      changes no score, in `mutate` and in `cert --mutation`, and stays as it is
#   2. an entry that is damaged or cut short is a miss; one that is whole and
#      wrong is believed by `mutate`, not under --fresh, and never read by `cert`
#   3. each part of the key: the program (a function the mutant never meets, a
#      comment, an imported file) in runs of its own; and, all changed for one
#      run that has to miss, the compiler with the same --version, lib/, a std/
#      file nobody imports, gcc, the assembler, a system header, a library, the
#      linker's input, the system, the environment, --timeout, --separate, the
#      working directory and how the root is written. An entry holds its key in
#      full and is used only under the very same one, so each of these is asked
#      for by the line of the key that holds it
#   4. what is never saved: evidence that reads a file, a program that binds C or
#      holds a `rejects` block, a function with a mutant the time limit ended, a
#      program edited while it was measured
#   5. the directory holds at most 64 entries, --decl adds to what is saved, and
#      a cache directory that is not absolute is not used
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:-$REPO/build/blitzc}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_mutate_saved.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

# An installation of the test's own, every part of which it can change alone.
mkdir -p "$TMP/home" "$TMP/bin" "$TMP/as" "$TMP/inc" "$TMP/so" "$TMP/a" "$TMP/p/sub"
cp -r "$REPO/lib" "$REPO/std" "$TMP/home/"
cp "$BLITZC" "$TMP/blitzc"
GCC="$(command -v gcc)"
printf '#!/bin/sh\n[ -f "%s/edit" ] && case "$*" in *schemata.c*) mv "%s/edit" "%s/p/edited.blz" ;; esac\nexec "%s" "$@" $(cat "%s/a/inputs")\n' "$TMP" "$TMP" "$TMP" "$GCC" "$TMP" > "$TMP/bin/gcc"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v uname)" > "$TMP/bin/uname"
chmod +x "$TMP/bin/gcc" "$TMP/bin/uname"
cp "$(command -v "$(gcc -print-prog-name=as)")" "$TMP/as/as"
printf '#include_next <string.h>\n' > "$TMP/inc/string.h"
cp "$(gcc -print-file-name=libm.so.6)" "$TMP/so/libm.so.6" || fail "no libm.so.6 to copy"
: > "$TMP/a/inputs"   # what this gcc links into every program besides
echo 'int saved_result_extra = 1;' | gcc -c -x c - -o "$TMP/a/extra.o" || fail "gcc cannot compile extra.o"   # cflags: not Blitz-emitted C
export BLITZ_HOME="$TMP/home" PATH="$TMP/bin:$PATH" COMPILER_PATH="$TMP/as" C_INCLUDE_PATH="$TMP/inc" LD_LIBRARY_PATH="$TMP/so"
export XDG_CACHE_HOME="$TMP/cache"
SAVED="$TMP/cache/blitz/mutate"
BLITZC="$TMP/blitzc"
cd "$TMP/p" || exit 1

# mut <args...> -> JSON in $DOC, stderr in err.txt
mut() { DOC="$("$BLITZC" mutate "$@" --json 2> "$TMP/err.txt")"; }
score() { jq -r .summary.score <<< "$DOC"; }
# used <what> <n> <args...>: the run uses n saved results
used() { local w="$1" n="$2" got; shift 2; mut "$@"; got="$(jq -r .summary.reused <<< "$DOC")"; [ "$got" = "$n" ] || fail "$w: $got results reused, not $n" "$DOC$(cat "$TMP/err.txt")"; }
# The entry of a program of this directory, the key it holds and its results.
entry() { echo "$SAVED/$(printf %s "$PWD/$1" | sha256sum | cut -d' ' -f1)"; }
key() { tail -n +3 "$(entry "$1")"; }
decls() { tail -n 1 "$(entry "$1")" | jq -c '[.[].decl]'; }
# changed <part> <pattern>: one line of the key holds it, and it is another in new
changed() {
    local a b
    a="$(grep -e "$2" "$TMP/old")"; b="$(grep -e "$2" "$TMP/new")"
    [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$b" ] || fail "3: $1 changed, and the key did not" "$a
$b"
}

# ── 1. nothing in the project is read ──────────────────────────────────────
# One mutant, which nothing notices.
cat > weak.blz <<'EOT'
fn same(n: i64) -> i64
    return n
end

test "it runs"
    assertTrue(same(2) >= 0)?
end
EOT
mut weak.blz
[ "$(score)" = 0.0 ] || fail "1: the score of weak.blz is not 0.0" "$DOC$(cat "$TMP/err.txt")"
# What a compiler that saved in the project left there, or else a file like it.
[ -f .blitz_mutate_cache ] || printf '{"version":1,"entries":[{"root":"weak.blz","decl":"fn:same","key":"0123456789abcdef","mutants":[{"op":"return","after":"return 0","outcome":"survived"}]}]}' > .blitz_mutate_cache
sed -i 's/"outcome":"survived"/"outcome":"killed"/g' .blitz_mutate_cache
BEFORE="$(cksum < .blitz_mutate_cache)"
used "1: weak.blz unchanged" 1 weak.blz
[ "$(score)" = 0.0 ] || fail "1: an edited cache in the project changed the score of blz mutate to $(score)" "$DOC"
FILES="$(ls -A)"

# ── 2. an entry that is not whole, and one that is wrong ───────────────────
ENTRY="$(entry weak.blz)"
[ -f "$ENTRY" ] || fail "2: weak.blz left no entry in the user's cache directory"
[ "$(stat -c %a "$ENTRY")" = 600 ] || fail "2: the entry, which holds the program's text, is readable by others"
cp "$ENTRY" "$TMP/entry"
sed -i 's/"outcome":"survived"/"outcome":"killed"/g' "$ENTRY"
used "2: an edited entry" 0 weak.blz
[ "$(score)" = 0.0 ] || fail "2: an edited entry changed the score" "$DOC"
head -c "$(($(stat -c %s "$TMP/entry") - 1))" "$TMP/entry" > "$ENTRY"
used "2: an entry cut short" 0 weak.blz
# Whole and wrong: its own SHA-256 made again over the edited results.
tail -n +2 "$TMP/entry" | sed 's/"outcome":"survived"/"outcome":"killed"/g' > "$TMP/body"
{ sha256sum < "$TMP/body" | cut -d' ' -f1; cat "$TMP/body"; } > "$ENTRY"
used "2: a whole entry" 1 weak.blz
[ "$(score)" = 1.0 ] || fail "2: the edited entry was to be believed by blz mutate, or the next check shows nothing" "$DOC"
# The project's file and the user's entry both say 1.0 here.
SCORE="$("$BLITZC" cert weak.blz --mutation 2> "$TMP/err.txt" | jq -r .adequacy.score)"
[ "$SCORE" = 0.0 ] || fail "2: blz cert --mutation read a saved result: it says $SCORE" "$(cat "$TMP/err.txt")"
used "2: --fresh" 0 weak.blz --fresh
[ "$(cksum < .blitz_mutate_cache)" = "$BEFORE" ] || fail "1: the project's .blitz_mutate_cache was rewritten"
# With no absolute directory to save in, the run is only not saved.
DOC="$(XDG_CACHE_HOME=rel HOME=rel "$BLITZC" mutate weak.blz --json 2> "$TMP/err.txt")"
[ "$(score)" = 0.0 ] || fail "5: with no user directory, no score" "$DOC$(cat "$TMP/err.txt")"
[ "$(ls -A)" = "$FILES" ] || fail "5: a run wrote in the project" "$(ls -A)"

# ── 3. each part of the key ────────────────────────────────────────────────
cat > other.blz <<'EOT'
// imported: 1
pub fn passed(n: i64) -> i64
    return n
end
EOT
cat > p.blz <<'EOT'
// root: 1
import "other.blz"

fn first(n: i64) -> i64
    return n
end

fn second(n: i64) -> i64
    return n
end

test "both"
    assertEq(first(passed(3)), 3)?
    assertEq(second(2), 2)?
end
EOT
for i in $(seq 80); do echo > "$SAVED/old$i"; done
touch -d '2001-01-01' "$SAVED"/old*
mut p.blz --decl fn:first
[ "$(ls "$SAVED" | wc -l)" = 64 ] && [ -f "$ENTRY" ] || fail "5: the directory holds $(ls "$SAVED" | wc -l) entries, not the 64 newest"
used "5: --decl fn:second" 0 p.blz --decl fn:second
used "5: what each --decl saved" 2 p.blz
key p.blz > "$TMP/old"
sed -i 's/^\(\/\/ .*\): 1/\1: 2/' p.blz other.blz
used "3: two comments changed, the C the same, and a saved result was used" 0 p.blz
key p.blz > "$TMP/new"
changed "the program's text" '^// root: '
changed "an imported file's text" '^// imported: '
# second never meets first, but first runs before second's assertion: broken, it
# leaves the test no evidence, and nothing can be killed.
sed -i '/^fn first/,/^end/s/return n/return n + 1/' p.blz
used "3: a function the mutant never meets changed, and a saved result was used" 0 p.blz
[ "$(score)" = 0.0 ] || fail "3: with the only test failing, the score is $(score), not 0.0" "$DOC"
key p.blz > "$TMP/old"

VERSION="$("$BLITZC" --version)"
printf 'x' >> "$BLITZC"
[ "$("$BLITZC" --version)" = "$VERSION" ] || fail "3: the changed compiler was to have the same version"
printf '// x\n' | tee -a "$TMP/home/lib/preamble.h" "$TMP/home/lib/preamble_user_ffi.h" >> "$TMP/home/std/math.blz"
printf '# x\n' >> "$TMP/bin/gcc"
printf 'x' | tee -a "$TMP/as/as" >> "$TMP/so/libm.so.6"
printf 'extern int saved_result_test;\n' >> "$TMP/inc/string.h"
echo "$TMP/a/extra.o" > "$TMP/a/inputs"
printf 'echo Linux another system\n' > "$TMP/bin/uname"
DOC="$(SAVED_RESULT_TEST=1 env -C sub "$BLITZC" mutate ../p.blz --timeout=9 --separate --json 2> "$TMP/err.txt")"
[ "$(jq -r .summary.reused <<< "$DOC")" = 0 ] || fail "3: all but the program changed, and a saved result was used" "$DOC$(cat "$TMP/err.txt")"
key p.blz > "$TMP/new"
changed "the compiler, with the same --version," "  $BLITZC\$"
changed "lib/preamble.h" "  $TMP/home/lib/preamble.h\$"
changed "a header of lib/ this program does not include" "  $TMP/home/lib/preamble_user_ffi.h\$"
changed "a std/ file nobody imports" "  $TMP/home/std/math.blz\$"
changed "gcc" "  $TMP/bin/gcc\$"
changed "the assembler" "  $TMP/as/as\$"
changed "a library a program loads" "  $TMP/so/libm.so.6\$"
changed "a system header" '^preprocessed '
changed "what the linker puts in the program" '^binary '
changed "the environment" '^environment '
changed "the system" '^Linux '
changed "--timeout" '^timeout '
changed "--separate" '^separate '
changed "the working directory" '^directory '
changed "the way the root is written" '^file .*p\.blz [0-9]*$'

# ── 4. what is never saved ─────────────────────────────────────────────────
never() { mut "$1"; [ "$(score)" = 1.0 ] || fail "4: $1 is to be measured, whole" "$DOC$(cat "$TMP/err.txt")"; [ ! -e "$(entry "$1")" ] || fail "4: $2 was saved"; }
cat > reads.blz <<'EOT'
allow fs

fn keep(n: i64) -> i64
    return n
end

test "the file"
    const want: string = File.read(ambient, "want.txt")?
    assertEq(String.fromInt(ambient, keep(3)), want)?
end
EOT
printf 3 > want.txt
never reads.blz "evidence that reads a file"

cat > binds.blz <<'EOT'
@extern(header: "<stdlib.h>", symbol: "llabs")
fn magnitude(n: i64) -> i64 performs unsafe
end

fn keep(n: i64) -> i64
    return n
end

test "keep"
    assertEq(keep(3), 3)?
end
EOT
never binds.blz "a program that binds C"

printf 'pub fn two() -> i64\n    return 2\nend\n' > two.blz
cat > refuses.blz <<'EOT'
fn keep(n: i64) -> i64
    return n
end

test "refused" rejects "E_ARG_TYPE"
    import "two.blz"
    fn main()
        println(f"{keep(two())}")
        println(f"{keep("x")}")
    end
end

test "keep"
    assertEq(keep(3), 3)?
end
EOT
never refuses.blz "a program that holds a rejects block"

cat > spin.blz <<'EOT'
fn wait_for(go: bool)
    loop
        if go return end
    end
end

fn keep(n: i64) -> i64
    return n
end

test "keep"
    wait_for(true)?
    assertEq(keep(3), 3)?
end
EOT
mut spin.blz --timeout=1
[ "$(jq -r .summary.timeout <<< "$DOC")" -ge 1 ] || fail "4: no mutant of spin.blz ran past the limit" "$DOC$(cat "$TMP/err.txt")"
[ "$(decls spin.blz)" = '["fn:keep"]' ] || fail "4: a function with a mutant the time limit ended was saved, or its neighbour was not" "$(decls spin.blz)"

# gcc puts another program in edited.blz's place while the first one's mutants
# are built: what that run saw is no answer about the first one.
cp weak.blz edited.blz
sed 's/>= 0/== 2/' weak.blz > "$TMP/edit"
mut edited.blz
[ ! -f "$TMP/edit" ] && ! cmp -s edited.blz weak.blz || fail "4: the program was to be edited during the run"
[ ! -e "$(entry edited.blz)" ] || fail "4: a program edited during a run was saved"

echo "PASS: blz mutate uses a saved result only when everything that produced it is the same; blz cert --mutation never does"
