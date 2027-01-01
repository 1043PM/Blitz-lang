#!/usr/bin/env bash
# One answer for a rebuild's equal self-compiles (tools/self_emit.sh, #1728):
# given again only when all that produced it is the same, and whole.
#
# Over a tree of its own, whose src/main.blz is a small program, with the
# compiler under test. What compiled and what was answered is read off
# BLZ_SELF_LOG, so an answer given where a compile was due fails by its row:
#   1. a second asker is given the first's C, what it said, its peak, and its
#      lines for the ablation gate under its own name;
#   2. each part of the key, changed alone, is asked again: a source, a file
#      that appears in src/ or std/, a blitz.toml there or above, a variable the
#      compiler reads, the environment a C library reads, the compiler; and a
#      variable it does not know is no part;
#   3. an answer that was damaged, cut short or edited is not used;
#   4. a compile that fails, or whose source changed meanwhile, leaves none;
#   5. with no folder for answers each asker compiles, and nothing is left.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -12 <<< "$2"; exit 1; }
. "$REPO/tools/self_emit.sh"
if ! command -v sha256sum > /dev/null 2>&1 || [ -z "$(blz_self_libs "$BLITZC")" ]; then
    . "$REPO/tools/unchecked.sh"
    blz_not_here "api_test_self_answer.sh" "sha256sum, and a loader that says what it loads"
fi
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_self_answer_test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
T="$TMP/up/tree"
mkdir -p "$T/tools" "$T/src" "$TMP/answers"
cp -R "$REPO/std" "$REPO/lib" "$T/"
cp "$REPO/tools/self_emit.sh" "$REPO/tools/fanout.sh" "$REPO/tools/blzc.sh" "$REPO/tools/peak_run.c" "$T/tools/"
cp "$BLITZC" "$TMP/cc"
cat > "$T/src/main.blz" <<'B'
fn half(n: i64) -> i64
ensure result >= 0
    return n / 2
end

fn main()
    println(half(4))
end
B
unset BLITZ_DIAG_LOG BLITZ_DIAG_UNIT BLZ_SELF_ANSWER BLZ_SELF_TIMEOUT
. "$T/tools/self_emit.sh"
export BLZ_SELF_LOG="$TMP/log" BLZ_SELF_ANSWER="$TMP/answers"

# asked <want: compiled|answered> <what>: ask once more, and say which it was.
asked() {
    local want="$1" what="$2" got
    : > "$BLZ_SELF_LOG"
    blz_self_emit "$TMP/cc" "$TMP/$want.c" "$TMP/$want.kb" > "$TMP/$want.out" 2>&1 || fail "$what: the compile failed" "$(cat "$TMP/$want.out")"
    got="$(cut -d' ' -f1 "$BLZ_SELF_LOG")"
    [ "$got" = "$want" ] || fail "$what: it was $got, not $want"
}

# 1. The first compiles; the second is given all of it.
export BLITZ_DIAG_LOG="$TMP/diag" BLITZ_DIAG_UNIT=first
asked compiled "the first asker"
[ -s "$TMP/diag" ] || fail "the program reports nothing to the ablation log, so the row below shows nothing"
export BLITZ_DIAG_UNIT=second
asked answered "the second asker"
for x in c kb out; do cmp -s "$TMP/compiled.$x" "$TMP/answered.$x" || fail "the answer's $x is not the compile's"; done
(cd "$T" && env -u BLITZ_DIAG_LOG BLITZ_HOME="$T" "$REPO/tools/blzc.sh" "$TMP/cc" run "$T/src/main.blz" "$TMP/plain.c") > /dev/null 2>&1 || fail "a plain compile failed"
cmp -s "$TMP/plain.c" "$TMP/answered.c" || fail "the answer is not the C a plain compile emits"
sed -n 's/first$//p' "$TMP/diag" > "$TMP/one"; sed -n 's/second$//p' "$TMP/diag" > "$TMP/two"
[ -s "$TMP/two" ] && cmp -s "$TMP/one" "$TMP/two" || fail "the ablation gate reads other lines for the second asker" "$(cat "$TMP/diag")"
unset BLITZ_DIAG_LOG BLITZ_DIAG_UNIT
asked answered "an asker that logs nothing"

# 2. Each part, alone.
A_VARIABLE_OF_NOBODY=1 BLITZ_NOBODY_READS_THIS=1 asked answered "a variable the compiler does not know"
BLITZ_VERIFY_STRICT=0 asked compiled "a variable the compiler reads"
BLITZ_ABLATE=E_ARITY asked compiled "a diagnostic turned off"
LC_ALL=POSIX asked compiled "the locale"
HOME="$TMP" asked compiled "the home directory"
asked answered "nothing changed"
echo "// a comment" >> "$T/src/main.blz"; asked compiled "a source that changed"; asked answered "that source again"
: > "$T/src/other.blz"; asked compiled "a file that appeared in src/"; rm "$T/src/other.blz"
mkdir "$T/std/new"; : > "$T/std/new/x.blz"; asked compiled "a file that appeared in std/"; rm -r "$T/std/new"
echo "// a comment" >> "$T/std/math.blz"; asked compiled "std/ changed"
LINE="$("$BLITZC" --version | grep -oE '[0-9]+\.[0-9]+' | head -n 1)"
toml() { printf '[package]\nname = "answers"\nversion = "0.1.0"\nblitz = "%s"\n' "$LINE"; }
toml > "$T/blitz.toml"; asked compiled "a blitz.toml that appeared"; rm "$T/blitz.toml"
toml > "$TMP/up/blitz.toml"; asked compiled "a blitz.toml above that appeared"; rm "$TMP/up/blitz.toml"
asked answered "nothing changed, again"
# Named here and not read from the script, which could then leave one out unseen.
for x in tools/blzc.sh tools/self_emit.sh tools/fanout.sh tools/peak_run.c; do
    cp -p "$T/$x" "$TMP/keep"
    if [ "${x##*.}" = c ]; then echo "// a comment" >> "$T/$x"; else echo "# a comment" >> "$T/$x"; fi
    asked compiled "$x changed"
    cp -p "$TMP/keep" "$T/$x"
done
asked answered "nothing changed, once more"
printf 'x' >> "$TMP/cc"; asked compiled "another compiler"; asked answered "that compiler again"

# 3. An answer that is not what was kept.
at="$(ls -td "$TMP/answers"/*/ | head -n 1)"
for x in c out kb; do
    cp "$at/$x" "$TMP/keep"; printf 'x' >> "$at/$x"; asked compiled "an answer whose $x was edited"; cp "$TMP/keep" "$at/$x"
done
asked answered "the answer put back"
: > "$at/c"; asked compiled "an answer cut short"
rm -rf "$at"; asked compiled "an answer that is gone"
at="$(ls -td "$TMP/answers"/*/ | head -n 1)"
sed 's/^command: .*/command: another/' "$at/key" > "$TMP/keep" && cp "$TMP/keep" "$at/key"; asked compiled "an answer to another question under this one's name"

# 4. What leaves no answer.
rm -rf "$TMP/answers"/*
cp "$T/src/main.blz" "$TMP/good.blz"; echo "fn broken(" >> "$T/src/main.blz"
if blz_self_emit "$TMP/cc" "$TMP/bad.c" > "$TMP/bad.out" 2>&1; then fail "a compile that fails answers 0"; fi
grep -q 'Error at' "$TMP/bad.out" || fail "a compile that fails does not say why" "$(cat "$TMP/bad.out")"
[ -z "$(ls -A "$TMP/answers")" ] || fail "a compile that failed left something" "$(ls "$TMP/answers")"
cp "$TMP/good.blz" "$T/src/main.blz"
mv "$T/tools/blzc.sh" "$T/tools/real.sh"
printf '#!/usr/bin/env bash\n"%s/tools/real.sh" "$@"; r=$?; echo "// meanwhile" >> "%s/src/main.blz"; exit $r\n' "$T" "$T" > "$T/tools/blzc.sh"; chmod +x "$T/tools/blzc.sh"
asked compiled "a source that changes during the compile"
[ -z "$(ls -A "$TMP/answers")" ] || fail "a compile whose source changed meanwhile left an answer"
mv "$T/tools/real.sh" "$T/tools/blzc.sh"
BLZ_SELF_TIMEOUT=0.001 blz_self_emit "$TMP/cc" "$TMP/bad.c" > /dev/null 2>&1; [ $? -eq 124 ] || fail "a compile past its time is not stopped"

# 5. No folder: each asks for itself.
BLZ_SELF_ANSWER="$TMP/never made" asked compiled "a folder for answers that is not there"
unset BLZ_SELF_ANSWER; export TMPDIR="$TMP/scratch"; mkdir "$TMPDIR"
asked compiled "no folder for answers"; asked compiled "no folder for answers, again"
[ -z "$(ls -A "$TMPDIR")" ] || fail "something is left behind" "$(ls "$TMPDIR")"
echo "ok: an equal self-compile is answered once, whole, and only while all that produced it is the same"
