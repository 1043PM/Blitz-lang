#!/usr/bin/env bash
# A string literal's escapes are exactly \n \t \r \0 \\ \" \xHH and \u{H…}
# (src/lexer.blz, Lexer_escapeLength). Anything else is E_STRING_ESCAPE at the
# literal's own line — in a plain string and in an f-string's text alike — with
# the fix for that spelling; a literal not closed on its line is
# E_UNTERMINATED_STRING there, and the next line is lexed as code. Every
# compile-time reader of a literal's value sees the decoded bytes: a path judged
# against a grant, and the grant's own pattern.
#
# Each rejection has a control: the nearest valid spelling compiles and runs to
# the bytes it names.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

BS='\'
U4="${BS}u0041"     # Java's \u0041, built here so no tool reads it as an escape of its own

# The literal sits on line 5 of every program, after an arena (for an f-string) and `a`.
program() { # <file> <literal as written, quotes included>
    printf 'fn main()\n    mut arena = Arena.new(4096)\n    defer arena.destroy()\n    const a: i64 = 1\n    println(%s)\nend\n' "$2" > "$1"
}

n=0
# reject <literal> <the escape as the message shows it> <a fragment of the fix>
reject() {
    n=$((n + 1))
    local f="$TMP/bad$n.blz"
    program "$f" "$1"
    local out rc=0
    out=$("$BLITZC" "$f" "$TMP/bad$n.c" 2>&1) || rc=$?
    [ "$rc" -ne 0 ] || fail "$1: accepted"
    grep -qF "bad$n.blz:5: E_STRING_ESCAPE: \`$2\` is not a Blitz escape" <<< "$out" \
        || { echo "$out"; fail "$1: no E_STRING_ESCAPE naming \`$2\` at line 5"; }
    grep -qF "$3" <<< "$out" || { echo "$out"; fail "$1: the fix does not say '$3'"; }
    [ "$(grep -c 'E_STRING_ESCAPE' <<< "$out")" -eq 1 ] || { echo "$out"; fail "$1: reported more than once"; }
}

# accept <literal> <its bytes as od -An -tx1 prints them, spaces collapsed>
accept() {
    n=$((n + 1))
    local f="$TMP/ok$n.blz"
    printf 'fn main()\n    mut arena = Arena.new(4096)\n    defer arena.destroy()\n    const a: i64 = 1\n    print(%s)\nend\n' "$1" > "$f"
    "$BLITZC" "$f" "$TMP/ok$n.c" > "$TMP/ok$n.log" 2>&1 || { cat "$TMP/ok$n.log"; fail "$1: rejected"; }
    gcc $BLZ_CSEM -I "$REPO/lib" "$TMP/ok$n.c" -o "$TMP/ok$n" -O0 -lm -w || fail "$1: gcc rejected the emitted C"
    local got
    got=$("$TMP/ok$n" | od -An -tx1 | tr -s ' \n' ' ' | sed 's/^ //; s/ $//')
    [ "$got" = "$2" ] || fail "$1: bytes '$got', expected '$2'"
}

reject '"\q"'            '\q'          'write a literal backslash as'
reject '"\xA"'           '\xA'         'write `\x0A`'
accept '"\x0A"'          '0a'
reject '"\x4G"'          '\x4'         'write `\x04`'
reject '"\xZZ"'          '\x'          'takes exactly two hex digits'
accept '"\x41BC"'        '41 42 43'
accept '"\x03abc"'       '03 61 62 63'
reject "\"$U4\""         "$U4"         'write `\u{0041}`'
accept '"\u{0041}"'      '41'
reject '"\u{}"'          '\u{}'        'holds 1 to 6 hex digits'
reject '"\u{D800}"'      '\u{D800}'    'not a surrogate'
reject '"\u{DFFF}"'      '\u{DFFF}'    'not a surrogate'
accept '"\u{D7FF}\u{E000}"' 'ed 9f bf ee 80 80'
reject '"\u{110000}"'    '\u{110000}'  'at most 10FFFF'
accept '"\u{10FFFF}"'    'f4 8f bf bf'
reject '"\u{1234567}"'   '\u{1234567}' 'holds 1 to 6 hex digits'
accept '"\u{01F600}"'    'f0 9f 98 80'
reject '"\u{41"'         '\u{41'       'holds 1 to 6 hex digits'
reject '"\u{4G}"'        '\u{4G}'      'holds 1 to 6 hex digits'
reject '"\012x\7"'       '\7'          'no octal escapes'
accept '"\012"'          '00 31 32'
reject '"\a"'            '\a'          '`\x07`'
reject '"\b"'            '\b'          '`\x08`'
reject '"\f"'            '\f'          '`\x0C`'
reject '"\v"'            '\v'          '`\x0B`'
reject '"\e"'            '\e'          '`\x1B`'
reject "\"\\'\""         "\\'"         'needs no escape'
reject '"\?"'            '\?'          'needs no escape'
accept '"??="'           '3f 3f 3d'
reject '"\q\q\q"'        '\q'          'write a literal backslash as'
# An f-string's text is held to the same set, and `\{` is not its brace.
reject 'f"{a}\q"'        '\q'          'write a literal backslash as'
reject 'f"{a}\{"'        '\{'          '`{{`'
reject 'f"{a}\x4"'       '\x4'         'write `\x04`'
accept 'f"{a}\x41BC\u{7B}"' '31 41 42 43 7b'
# ...and so is a literal inside an interpolation, re-lexed where it is parsed.
reject 'f"{"\q".length}"' '\q'         'write a literal backslash as'
accept 'f"{"\x41BC".length}"' '33'

# A literal does not run onto the next line: reported at its own line, and the
# line after it is lexed as the code it is (its own bad escape found there).
n=$((n + 1))
printf 'fn main()\n    const a: i64 = 1\n    println("abc\n    println("\\q")\nend\n' > "$TMP/nl.blz"
out=$("$BLITZC" "$TMP/nl.blz" "$TMP/nl.c" 2>&1) && fail "a literal across a line break was accepted"
grep -qF "nl.blz:3: E_UNTERMINATED_STRING: this string is not closed on its line" <<< "$out" || { echo "$out"; fail "no E_UNTERMINATED_STRING at line 3"; }
grep -qF "nl.blz:4: E_STRING_ESCAPE: \`\\q\`" <<< "$out" || { echo "$out"; fail "the line after the open literal was not lexed as code"; }
# A backslash before the line break is the escape that is wrong, so it is the one named.
printf 'fn main()\n    const a: i64 = 1\n    println("abc\\\n")\nend\n' > "$TMP/bsnl.blz"
out=$("$BLITZC" "$TMP/bsnl.blz" "$TMP/bsnl.c" 2>&1) && fail "a backslash-newline was accepted"
grep -qF "bsnl.blz:3: E_STRING_ESCAPE" <<< "$out" && grep -qF "does not continue onto the next line" <<< "$out" \
    || { echo "$out"; fail "a backslash-newline is not named as the escape"; }

# A grant judges the decoded path: "dat\x61/x" IS data/x, and "secr\x65t/k" is
# refused as secret/k — not as the text it was spelled with. A pattern decodes too.
grant() { # <file> <pattern literal> <path literal>
    printf 'allow fs path(%s)\n\nfn main()\n    mut a = Arena.new(1024)\n    defer a.destroy()\n    println(File.exists(&a, %s)?)\nend\n' "$2" "$3" > "$1"
}
grant "$TMP/g1.blz" '"data/*"' '"dat\x61/x.txt"'
"$BLITZC" "$TMP/g1.blz" "$TMP/g1.c" > "$TMP/g1.log" 2>&1 || { cat "$TMP/g1.log"; fail "a path inside the grant, spelled with an escape, was refused"; }
grant "$TMP/g2.blz" '"data/*"' '"secr\x65t/k"'
out=$("$BLITZC" "$TMP/g2.blz" "$TMP/g2.c" 2>&1) && fail "a path outside the grant, spelled with an escape, was accepted"
grep -qF "E003" <<< "$out" && grep -qF "'secret/k'" <<< "$out" || { echo "$out"; fail "E003 does not name the decoded path"; }
grant "$TMP/g3.blz" '"d\x61ta/*"' '"data/x.txt"'
"$BLITZC" "$TMP/g3.blz" "$TMP/g3.c" > "$TMP/g3.log" 2>&1 || { cat "$TMP/g3.log"; fail "a grant pattern spelled with an escape was not decoded"; }

echo "PASS api_test_string_escape.sh ($n literals)"
