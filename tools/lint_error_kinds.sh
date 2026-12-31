#!/usr/bin/env bash
#
# A KIND OF ERROR OF std/ HAS ONE NUMBER, SAID IN THREE PLACES WHERE C MAKES IT.
#
# WHY. A program's own kinds are numbered by the compiler, for each program
# (TC_error_kinds_number), and nothing that a program doesn't use may move one, so
# the enums of std/ are not counted with them: each has a fixed number. C that
# builds an Error, in lib/ or in what the compiler emits, has it written in it. The three places that say so are edited by hand, and nothing
# in a compile compares them: a constant that is one off would make a missing
# file match `case Error(FsError.Denied)`, with no diagnostic.
#
# WHAT. Read from the source, never listed here:
#   std/*.blz                 each `enum`, its members in order
#   src/*.blz                 the rows `case "std/<file> <Enum>" => return <n>`
#                             of TC_error_fixed_first
#   lib/preamble*.h           `__BLZ_KIND_<Enum>_<Member> = <n>`
#
# THE RULE.
#   1. A row names an enum that the file it names declares, and each enum of std/ has
#      a row.
#   2. Its number is a multiple of 32, from 32 to ERRK_FIRST - 32, no other
#      row's, and the enum has at most 32 members: so no two of them meet, and
#      none reaches a program's numbers.
#   3. A row's enum whose kinds C makes has one constant for each member, and its number
#      is the row's plus the member's position. One that has none is made by Blitz alone.
#   4. Each constant is a member of a row's enum.
#
# AND lib/ BUILDS AN ERROR IN ONE WAY, a kind and a text together
# (`__blitz_fail`, of a `__blitz_failure`):
#   5. `Error_<T>(...)` is written nowhere in lib/ but where it is defined (the C
#      of a compiler from before the kinds has it), and neither is a Result's
#      `.error` or `.ok = false` but in those macros and `__blitz_fail`'s. An
#      Error without a kind would match no arm that names one.
#   6. A `__blitz_failure` has a text that points into no arena. The lifetime
#      checker reads a Blitz callee's error channel off its body, but an FFI
#      builtin has none to read: its Error is DECLARED static, and an Error built
#      from a runtime string would let `File.read(&scratch, p)?` propagate memory
#      that the caller destroys. So its text is `String_lit`'s, which C takes from
#      a string literal only, or is made in a function whose definition line says
#      that it holds the text for the life of the process
#      (`// error-text: held for the life of the process`).
#
# AND WHAT THE COMPILER NOTES OF ONE HAS A NUMBER OF ITS OWN:
#   7. No two marks of a node (`const ERRK_…`) and no two bits of a set (`const
#      ERRS_…`) are the same number, and a mark is under ERRK_CLOSURE, where a node's
#      own number is added. Two changes that each took the next free number join with
#      no conflict, and then one note is read as the other.
#
# Usage: tools/lint_error_kinds.sh [repo-root]  |  --self-test [repo-root]
set -uo pipefail
export LC_ALL=C

judge() {  # judge <root>: the complaints, one a line; nothing when all agree
    local root="$1" src
    src="$(grep -ls '^fn TC_error_fixed_first(' "$root"/src/*.blz)"
    [ -n "$src" ] || { echo "no TC_error_fixed_first in src/*.blz: the table of first numbers is gone, not moved"; return; }
    {
        for f in "$root"/std/*.blz; do
            awk -v f="std/${f##*/}" '
                { sub(/\/\/.*/, "") }
                /^(pub )?enum / { sub(/^pub /, ""); e = $2; next }
                /^end/ { e = "" }
                e != "" && NF { gsub(/,/, " "); for (i = 1; i <= NF; i++) print "member", f, e, $i }' "$f"
        done
        # shellcheck disable=SC2086
        awk '/^const ERRK_FIRST:/ { print "first", $NF }' $src
        # shellcheck disable=SC2086
        awk '/^fn TC_error_fixed_first\(/ { on = 1 } /^end/ { on = 0 }
             { sub(/\/\/.*/, "") }
             on && /case "/ { split($0, q, "\""); n = $0; sub(/.*return /, "", n); split(q[2], w, " "); print "row", w[1], w[2], n + 0 }' $src
        cat "$root"/lib/preamble*.h | sed 's|//.*||' \
            | grep -oE '__BLZ_KIND_[A-Za-z0-9]+_[A-Za-z0-9]+ *= *[0-9]+' | sed -E 's/^__BLZ_KIND_([A-Za-z0-9]+)_([A-Za-z0-9]+) *= */const \1 \2 /'
    } | awk '
        $1 == "first"  { first = $2; next }
        $1 == "member" { decl[$2 " " $3] = $3; k = $2 " " $3; at[$3 "_" $4] = n[k]++; next }
        $1 == "row"    { rows++; file[$3] = $2; base[$3] = $4; if ($3 in seen) print $3 " has two rows"; seen[$3] = 1; order[rows] = $3; next }
        $1 == "const"  { consts++; key = $2 "_" $3; if (key in num) print "__BLZ_KIND_" key " is defined twice"; num[key] = $4; owner[key] = $2; made[$2] = 1; next }
        END {
            if (!first) print "no `const ERRK_FIRST` beside the table"
            if (!rows) print "the table of first numbers has no row"
            if (!consts) print "lib/preamble.h has no __BLZ_KIND_ constant"
            for (k in decl) if (!(decl[k] in seen) || file[decl[k]] " " decl[k] != k) print "the enum " decl[k] " of " substr(k, 1, index(k, " ") - 1) " has no row in TC_error_fixed_first: the kinds of a program that brings it in would move by it"
            for (i = 1; i <= rows; i++) {
                e = order[i]; c = n[file[e] " " e]; b = base[e]
                if (!c) { print "the row of " e " says that " file[e] " declares it, and it does not"; continue }
                if (c > 32) print e " has " c " members, and 32 numbers"
                if (b % 32 != 0 || b < 32 || b > first - 32) print "the first number of " e " is " b ", which is no multiple of 32 from 32 to " first - 32
                if (b in taken) print e " and " taken[b] " have the same first number, " b
                taken[b] = e
                if (e in made) for (m in at) if (substr(m, 1, length(e) + 1) == e "_") {
                    if (!(m in num)) print "__BLZ_KIND_" m " is missing: it is " b + at[m]
                    else if (num[m] != b + at[m]) print "__BLZ_KIND_" m " is " num[m] ", and the member is number " b + at[m]
                }
            }
            for (k in num) {
                if (!(owner[k] in base)) print "__BLZ_KIND_" k " is of an enum with no row in TC_error_fixed_first"
                else if (!(k in at)) print "__BLZ_KIND_" k " names no member of " owner[k]
            }
        }' | sort
    awk '
        /^#define (Error_[A-Za-z0-9]+|__blitz_fail|__blitz_fail_text|__blitz_fail_as)\(/ { next }
        /^[A-Za-z_].*\(/ { held = /\/\/ error-text: held for the life of the process/ }
        /^}/ { held = 0 }
        { code = $0; sub(/\/\/.*/, "", code) }
        code ~ /(^|[^A-Za-z0-9_])(Error_[A-Za-z0-9_]+|__blitz_fail_text) *\(/ || code ~ /\.ok *= *false/ || code ~ /\.error *= / {
            print FILENAME ":" FNR ": an Error that lib/ builds is `__blitz_fail(Result_T, failure)`: " $0; next }
        code ~ /\(__blitz_failure\) *\{/ && !held && !(code ~ /^#define / && code ~ /\.text = String_lit\(s\)/) {
            print FILENAME ":" FNR ": the text of this failure may be in an arena: " $0 }' "$root"/lib/preamble*.h | sed "s|^$root/||"
    # (Three of the names are no bit: the bits in a word, the node of the empty set, and
    # the length of a path.)
    awk '
        { sub(/\/\/.*/, "") }
        /^(pub )?const ERR[KS]_/ {
            name = $0; sub(/^.*const /, "", name); sub(/[^A-Z_].*/, "", name)
            n = $0; sub(/^[^=]*= */, "", n); sub(/ *$/, "", n); what = substr(name, 1, 4)
            if (n !~ /^-?[0-9]+$/) { print name " is " n ", and has to be a number written as one"; next }
            if (name ~ /^ERRS_(WORD|EMPTY|STEPS)$/) next
            count[what]++
            if ((what, n) in seen) print name " and " seen[what, n] " are both " n
            seen[what, n] = name
            if (name == "ERRK_CLOSURE") closure = n + 0
            else if (what == "ERRK" && name !~ /^ERRK_(FIRST|LAST)$/) mark[name] = n + 0 }
        END {
            if (!count["ERRK"] || !count["ERRS"] || !closure) print "no `const ERRK_…`, `const ERRS_…` or ERRK_CLOSURE in src/: they were renamed, not removed"
            for (m in mark) if (mark[m] >= closure) print m " is " mark[m] ", which is not under ERRK_CLOSURE, " closure
        }' "$root"/src/*.blz | sort
}

if [ "${1:-}" = --self-test ]; then
    ROOT="${2:-$(cd "$(dirname "$0")/.." && pwd)}"
    T="$(mktemp -d "${TMPDIR:-/tmp}/lint_error_kinds.XXXXXX")" || exit 1
    trap 'rm -rf "$T"' EXIT
    SRC="$(grep -ls '^fn TC_error_fixed_first(' "$ROOT"/src/*.blz)"; SRC="${SRC##*/}"
    SETS="src/$(basename "$(grep -ls '^const ERRS_TEXT:' "$ROOT"/src/*.blz)")"
    bad=0
    try() {  # try <what it must say, "" for nothing> <file> <sed script>
        rm -rf "$T/r"; mkdir -p "$T/r/src" "$T/r/lib"
        cp "$ROOT/src/$SRC" "$ROOT/$SETS" "$T/r/src/" && cp -R "$ROOT/std" "$T/r/std" && cp "$ROOT"/lib/preamble*.h "$T/r/lib/"
        sed "$3" "$T/r/$2" > "$T/f" && { [ -z "$1" ] || ! cmp -s "$T/f" "$T/r/$2" || { echo "self-test: \`$3\` changed nothing in $2"; bad=1; }; }
        cp "$T/f" "$T/r/$2"
        local out; out="$(judge "$T/r")"
        if [ -z "$1" ]; then [ -z "$out" ] || { echo "self-test: the tree as it is was refused:"; echo "$out"; bad=1; }
        else grep -qF -- "$1" <<< "$out" || { echo "self-test: \`$3\` in $2 did not give \`$1\`: ${out:-nothing}"; bad=1; }; fi
    }
    try "" std/error.blz ""
    try "__BLZ_KIND_NumberError_OutOfRange is 65, and the member is number 64" std/error.blz '/^    NotANumber$/d'
    try "__BLZ_KIND_NumberError_NotANumber names no member of NumberError" std/error.blz '/^    NotANumber$/d'
    try "__BLZ_KIND_SystemError_Later is missing: it is 129" std/error.blz '/^pub enum SystemError/,/^end/ s/^    Refused$/&, Later/'
    try "declares it, and it does not" std/error.blz 's/^pub enum StreamEnd/pub enum StreamDone/'
    try "__BLZ_KIND_MachineError_Refused is 97, and" lib/preamble.h 's/MachineError_Refused = 96/MachineError_Refused = 97/'
    try "__BLZ_KIND_NetError_Closed is missing" lib/preamble.h '/NetError_Closed = 264/d'
    try "__BLZ_KIND_PoolError_Full is of an enum with no row" lib/preamble.h 's/^.*MachineError_Refused = 96,/& __BLZ_KIND_PoolError_Full = 200,/'
    try "__BLZ_KIND_LimitError_PoolFull is 200, and the member is number 417" lib/preamble.h 's/^.*MachineError_Refused = 96,/& __BLZ_KIND_LimitError_PoolFull = 200,/'
    try "the enum WsError of std/ws.blz has no row" "src/$SRC" '/WsError" => return 480/d'
    try "the enum ZipError of std/json.blz has no row" std/json.blz 's/^pub enum JSONError$/pub enum ZipError\n    Torn\nend\n\n&/'
    try "WsError and JSONError have the same first number, 480" "src/$SRC" 's/JSONError" => return 448/JSONError" => return 480/'
    try "is of an enum with no row" "src/$SRC" '/StreamEnd" => return 32/d'
    try "NumberError and StreamEnd have the same first number, 32" "src/$SRC" 's/NumberError" => return 64/NumberError" => return 32/'
    try "is 1024, which is no multiple of 32 from 32 to 992" "src/$SRC" 's/SystemError" => return 128/SystemError" => return 1024/'
    try "is 65, which is no multiple" "src/$SRC" 's/NumberError" => return 64/NumberError" => return 65/'
    try 'is `__blitz_fail(Result_T, failure)`' lib/preamble.h 's/^__BLZ_FN Result_i64 Net_socket() {$/& return Error_i64(String_from("no"));/'
    try 'is `__blitz_fail(Result_T, failure)`' lib/preamble.h 's/^__BLZ_FN Result_i64 Net_socket() {$/& return (Result_i64){ .ok = false, .error = String_from("no") };/'
    try 'is `__blitz_fail(Result_T, failure)`' lib/preamble_user_ffi.h 's/^static inline Result_void File_close(.*{$/& __blitz_fail_text(Result_void, FsError_Other, why);/'
    try "the text of this failure may be in an arena" lib/preamble.h 's/^__BLZ_FN Result_i64 Net_socket() {$/& __blitz_failure f = (__blitz_failure){ 1, why };/'
    try "the text of this failure may be in an arena" lib/preamble.h 's/^\(__BLZ_FN __blitz_failure __blitz_contain_denial(.*{\) *\/\/ error-text.*/\1/'
    try "ERRK_REFUSED and ERRK_DROPPED are both 8" "src/$SRC" 's/^const ERRK_REFUSED: i64 = 9/const ERRK_REFUSED: i64 = 8/'
    try "ERRK_REFUSED is 16, which is not under ERRK_CLOSURE" "src/$SRC" 's/^const ERRK_REFUSED: i64 = 9/const ERRK_REFUSED: i64 = 16/'
    try "ERRS_GIVEN and ERRS_REFUSED are both 3" "$SETS" 's/^const ERRS_GIVEN: i64 = 4/const ERRS_GIVEN: i64 = 3/'
    try "they were renamed, not removed" "$SETS" 's/^const ERRS_/const ERRZ_/'
    [ "$bad" = 0 ] && echo "lint_error_kinds self-test: ok"
    exit "$bad"
fi

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
OUT="$(judge "$ROOT")"
if [ -n "$OUT" ]; then
    # EVIDENCE(errors-c-fail-gate): rules 5 and 6 of the header
    printf '\033[31m✗ The numbers of the kinds of Error do not agree (std/, src/, lib/preamble.h):\033[0m\n' >&2
    sed 's/^/    /' <<< "$OUT" >&2
    exit 1
fi
echo "✅ error kinds: std/'s enums, the compiler's first numbers and the runtime's constants agree; every Error of lib/ has a kind, and a text in no arena; no two marks or bits of the compiler's share a number."
