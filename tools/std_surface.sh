#!/usr/bin/env bash
#
# THE `pub` SURFACE OF std/ — DERIVED, AND HELD TO THE LANGUAGE LINE.
#
# WHY. Pre-1.0, `0.MINOR` in `Blitz_version()` (src/pkg.blz) names a language
# LINE, and a manifest's `blitz = "0.8"` is matched against it exactly. That is
# a promise: a package written for a line compiles on every compiler of that
# line. Nothing checked it. `ab3594cb` retired `String_length` from std/ while
# the compiler still answered 0.8, so a package pinned to 0.8 that called it
# stopped compiling on a compiler that said 0.8 (#234). Whether a change removes
# or alters something a program can name is DERIVABLE from the declarations, so
# this script derives it instead of asking a reviewer to notice.
#
# WHAT. std/surface.txt holds two sorted lists of entries, one per `pub`
# declaration of std/*.blz, as the compiler prints them (`blitzc graph surface`
# — read off the parsed declaration, so comments, bodies, `@doc` text, spacing
# and parameter names are not in it):
#
#   [current]   what std/ declares now. Regenerated; `--check` fails when it
#               differs from the source (staleness, as tools/preamble_fields.sh).
#   [baseline]  the surface the last FROZEN line was frozen with, and that
#               line's name (`baseline 0.8`). Regenerating never rewrites it.
#
# THE RULE. A line is FROZEN when the baseline is its own (`baseline` equals the
# line of `Blitz_version()`), and UNDER CONSTRUCTION when `Blitz_version()` has
# moved past the baseline's line.
#   - On a frozen line, every baseline entry must still be in [current],
#     unchanged. One that is removed, or whose signature differs, is an error
#     naming it: the change is a break on that line.
#   - ADDING an entry to a module that has one is a break too, and so is any other
#     name that std/ or lib/ takes from a program: a private function bound to C, a
#     macro of lib/ (#2209). A program that has the name for a declaration of its own
#     is refused then, and it was accepted. tools/std_names.py says which names those
#     are, against the source at the line's first tag, by asking the compiler. A new
#     MODULE may be added: no program imports it yet. A private function
#     in Blitz takes no name; one bound to C has a name that begins with `__`, which no
#     program can write.
#   - A FIELD MORE in a struct is not a break either: outside std/ nobody writes
#     a value of a std struct field by field (E_READONLY_FIELD), and what reads
#     one names the fields it takes. It is one when the struct can do less for it
#     (cross a `Channel`, be copied, outlive every arena), as `graph surface
#     --fields` says of the struct and of each field. A deriver more gives and takes
#     nothing, but for `Destroy`, which changes what a copy and a free of it mean:
#     that one is a break, and so is a deriver less. So is a mark that takes one
#     of the three away with every field as it was (a first `@release` of it). A
#     field removed, renamed, moved before an older one or of another type is a
#     break, and so is any change to a union or an enum: a `match` names them all.
#   - A MEMBER MORE in an enum of kinds is not one: an enum that a function of
#     the baseline has in its set of errors (`-> Result<T, E1 | E2.M>`). A `match`
#     on a failure whose set has the whole enum covers the rest of it too, and
#     a set that names single members doesn't grow with the enum. The new
#     member stands after the older ones, whose numbers then stay as they were.
#   - A KIND MORE in a function's set of errors is a break, and so is one less: an
#     arm names it. The set that is compared is the one it says, not its text: a
#     set that has a whole enum has each of its kinds, in any order.
#   - On a line under construction a break is what the line is for: the entries
#     of the baseline that are gone or changed are counted, not refused.
#   - `--freeze` records [current] as the baseline of the current line. It is
#     the one operation that rewrites the baseline, it is refused on a line that
#     is already frozen (so it cannot absorb a break), and a release requires it
#     (`--frozen`, run by .github/workflows/release.yml before a tag publishes).
# So after a line is released, the only two ways past a break are the two the
# message names: move `Blitz_version()` to the next line, or restore the entry.
#
# THE HOLE, AND WHAT COVERS IT. The baseline lives in the file this script
# checks, so an edit to the [baseline] section by hand, in the same change as
# the break, satisfies the rule above. `--check` therefore also compares the
# baseline with the one recorded at a BASE ref (default `origin/master`; the
# merge train gates a tree on top of it): the baseline's line may not go back,
# and while it names the same line its entries may not differ. That check needs
# the ref; where there is none (a tarball, a clone without the remote) it says
# so and the hole is open there. An entry of a module ADDED after the freeze is not in
# the baseline, so changing it again on the same line is not seen until the next
# freeze. The names need the line's tag, which its release makes: the change that
# freezes a line has none yet, and there the check says that it judged none; one on
# top of it is refused until the tag is there. And a signature is not behaviour: a
# function that keeps its types and changes what it does is outside what a list of
# declarations can show.
#
# Usage (repo-root defaults to this script's checkout):
#   tools/std_surface.sh [repo-root]            regenerate std/surface.txt
#   tools/std_surface.sh --check [repo-root]    exit 1 when stale, or on a break
#   tools/std_surface.sh --freeze [repo-root]   record the current line's baseline
#   tools/std_surface.sh --frozen [repo-root]   exit 1 unless the line is frozen
#   tools/std_surface.sh --fetch-tag [repo-root]  fetch the tags of a frozen line by
#                                               name, if there is none here; exit 1
#                                               when origin has none either
# Environment:
#   BLITZC               the compiler to ask (default <repo-root>/build/blitzc)
#   BLITZ_SURFACE_BASE   the ref whose baseline is compared (default origin/master;
#                        empty skips the comparison)
#
# POSIX awk only (test/api_test_std_surface.sh runs it under mawk and busybox).
set -uo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
export LC_ALL=C

MODE=write
case "${1:-}" in
    --check)  MODE=check;  shift ;;
    --freeze) MODE=freeze; shift ;;
    --frozen) MODE=frozen; shift ;;
    --fetch-tag) MODE=fetch; shift ;;
esac
REPO="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
OUT="$REPO/std/surface.txt"
REL="std/surface.txt"
BLITZC="${BLITZC:-$REPO/build/blitzc}"
[ -f "$BLITZC.exe" ] && BLITZC="$BLITZC.exe"

red()   { printf '\033[31m%s\033[0m\n' "$*" >&2; }
die()   { red "✗ $*"; exit 1; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_std_surface.XXXXXX")" || exit 1
trap 'rm -rf "$TMP"' EXIT

# ── The line the source is on: MAJOR.MINOR of Blitz_version() ────────────────
VERSION="$(sed -nE '/^fn Blitz_version\(\)/,/^end/ s/.*return "([^"]+)".*/\1/p' "$REPO/src/pkg.blz" 2>/dev/null)"
LINE="$(printf '%s\n' "$VERSION" | awk -F. 'NF >= 2 && $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ { print $1 "." $2 }')"
[ -n "$LINE" ] || die "cannot read the language line: no \`return \"MAJOR.MINOR...\"\` in Blitz_version() of $REPO/src/pkg.blz"

# -1 / 0 / 1 as line $1 is before / the same as / after line $2.
line_cmp() {
    awk -v a="$1" -v b="$2" 'BEGIN {
        split(a, x, "."); split(b, y, ".")
        if (x[1] + 0 != y[1] + 0) { print (x[1] + 0 < y[1] + 0) ? -1 : 1; exit }
        if (x[2] + 0 != y[2] + 0) { print (x[2] + 0 < y[2] + 0) ? -1 : 1; exit }
        print 0
    }'
}

# ── What the committed file says ─────────────────────────────────────────────
# The value of a header word (`baseline 0.8`), read from above the first section.
header_of() {  # header_of <file> <word>
    awk -v w="$2" '/^\[/ { exit } $1 == w { print $2; exit }' "$1"
}
# The entries of one section, as written.
section_of() {  # section_of <file> <name>
    awk -v s="[$2]" '$0 == s { on = 1; next } /^\[/ { on = 0 } on && NF' "$1"
}

if [ "$MODE" = frozen ]; then
    [ -f "$OUT" ] || die "$REL does not exist — run tools/std_surface.sh"
    base_line="$(header_of "$OUT" baseline)"
    if [ "$base_line" != "$LINE" ]; then
        die "the $LINE line is not frozen ($REL records the baseline of ${base_line:-no line}). A release freezes its line: run \`tools/std_surface.sh --freeze\` in the change that prepares it."
    fi
    echo "✅ the $LINE line is frozen ($(section_of "$OUT" baseline | wc -l | tr -d ' ') entries)."
    exit 0
fi

# The first tag of the source's line, "" for none. (Only a repository of the tree's own is read.)
own_repo() { [ "$(git -C "$REPO" rev-parse --show-toplevel 2>/dev/null)" = "$(cd "$REPO" && pwd -P)" ]; }
line_tag() { if own_repo; then git -C "$REPO" tag -l "v$LINE.*" --sort=version:refname | sed -n 1p; fi; }

# A checkout may have no tags, and the names of a frozen line are read off one. It is
# asked for by name, so that how the checkout was made doesn't matter.
if [ "$MODE" = fetch ]; then
    [ "$(header_of "$OUT" baseline 2>/dev/null)" = "$LINE" ] || exit 0
    [ -z "$(line_tag)" ] || exit 0
    own_repo || die "$REPO is no repository of its own, so it has no tag v$LINE.*"
    git -C "$REPO" ls-remote -q --exit-code origin "refs/tags/v$LINE.*" > /dev/null
    case $? in
        0) ;;
        2) die "origin has no tag v$LINE.*: the release of the $LINE line, which makes it, has not run." ;;
        *) die "origin can't be asked for its tags v$LINE.*" ;;
    esac
    depth=""
    [ "$(git -C "$REPO" rev-parse --is-shallow-repository)" != true ] || depth="--depth=1"
    git -C "$REPO" fetch -q --no-tags $depth origin "refs/tags/v$LINE.*:refs/tags/v$LINE.*" || die "origin's tags v$LINE.* can't be fetched"
    exit 0
fi

# ── What the source says: ask the compiler ───────────────────────────────────
[ -x "$BLITZC" ] || die "no compiler at $BLITZC — build one (\`./blitz.sh rebuild\`) or set BLITZC"
ls "$REPO"/std/*.blz >/dev/null 2>&1 || die "no std/*.blz under $REPO"
if ! (cd "$REPO" && BLITZ_HOME="$REPO" "$BLITZC" graph surface std/*.blz) > "$TMP/raw" 2> "$TMP/err"; then
    cat "$TMP/err" >&2
    die "\`blitzc graph surface\` failed on std/ — the surface cannot be derived"
fi
sort "$TMP/raw" > "$TMP/current"
[ -s "$TMP/current" ] || die "\`blitzc graph surface\` printed no entry for std/ — a std/ with no \`pub\` declaration is not one this gate can hold to anything"
dups="$(awk -F'\t' 'seen[$1]++ == 1 { print "    " $1 }' "$TMP/current")"
[ -z "$dups" ] || die "two \`pub\` declarations of std/ share one identity, so an entry would not name one declaration:
$dups"

# ── The baseline: carried from the committed file, never derived here ────────
if [ -f "$OUT" ]; then
    base_line="$(header_of "$OUT" baseline)"
    [ -n "$base_line" ] || die "$REL has no \`baseline <line>\` header — it is not this script's output"
    section_of "$OUT" baseline > "$TMP/baseline"
else
    [ "$MODE" = write ] || die "$REL does not exist — run tools/std_surface.sh"
    # A first record has no earlier line to compare with: it starts frozen.
    base_line="$LINE"
    cp "$TMP/current" "$TMP/baseline"
fi
order="$(line_cmp "$base_line" "$LINE")"

if [ "$MODE" = freeze ]; then
    [ "$order" != 1 ] || die "$REL records the baseline of line $base_line, AFTER the $LINE of Blitz_version() — a line does not go back"
    [ "$order" != 0 ] || die "the $LINE line is already frozen. A line is frozen once: a change that removes or alters one of its entries moves \`Blitz_version()\` to the next line."
    base_line="$LINE"
    cp "$TMP/current" "$TMP/baseline"
    order=0
fi

render() {
    cat <<HDR
# GENERATED by tools/std_surface.sh — do not edit by hand; run the script.
#
# The \`pub\` surface of std/: one entry per declaration a program can name, as
# \`blitzc graph surface\` prints it — \`<file> <kind> <name>\`, a TAB, then what
# the declaration promises (parameter types, return type, effects; fields and
# variants). [current] is what std/ declares now. [baseline] is the surface the
# \`baseline\` line was frozen with: only \`tools/std_surface.sh --freeze\`
# rewrites it, and \`blz check\` fails a change that removes or alters one of its
# entries while \`Blitz_version()\` (src/pkg.blz) is still on that line.
# Regenerate after changing a \`pub\` declaration of std/: tools/std_surface.sh
line $LINE
baseline $base_line
[baseline]
HDR
    cat "$TMP/baseline"
    echo "[current]"
    cat "$TMP/current"
}

# The baseline entries [current] no longer holds as they were: `removed` when no
# declaration has that identity, `changed` when one does with another signature.
# A signature is compared as TYPES, not as text: each type in it is rewritten to
# one spelling (`norm`: no spaces inside `<>`, every pointer star after the type)
# before the two are compared, so the author's `(*Buffer, Vec<*N>)` that
# `graph surface` prints now and the `(Buffer*, Vec<N*>)` a baseline frozen
# before #773 recorded are one signature, and a changed TYPE is still a break.
# A closure type is printed with its signature (`fn(T) -> bool`, #971). A
# baseline frozen before then spelled every closure type `__fn_type__`, which
# names no signature and so holds none: such an entry is compared like any
# other, and no closure type matches it. The one way such a baseline is
# brought up to date is step 4's: restated as the closure types its line's
# release declared.
AWK_TYPES='
        function isname(c) { return c ~ /[A-Za-z0-9_.]/ }
        # One type at position P of S (leading stars, a name, an optional
        # argument list, trailing stars), returned in the one spelling; P moves past it.
        function ty(s,    lead, name, args, a, trail, c, out) {
            lead = 0
            while (substr(s, P, 1) == "*") { lead++; P++ }
            name = ""
            while (P <= length(s) && isname(substr(s, P, 1))) { name = name substr(s, P, 1); P++ }
            args = ""
            if (name != "" && substr(s, P, 1) == "<") {
                P++
                for (;;) {
                    while (substr(s, P, 1) == " ") P++
                    c = substr(s, P, 1)
                    if (c == "" ) break
                    if (c == ">") { P++; break }
                    if (c == ",") { P++; continue }
                    a = ty(s)
                    if (a == "") { args = args c; P++; continue }
                    args = args (args == "" || substr(args, length(args)) == "<" ? "" : ",") a
                }
                args = "<" args ">"
            }
            trail = 0
            while (substr(s, P, 1) == "*") { trail++; P++ }
            out = name args
            for (; lead + trail > 0; lead--) out = out "*"
            return out
        }
        function norm(s,    out, c, t) {
            out = ""; P = 1
            while (P <= length(s)) {
                c = substr(s, P, 1)
                if (c == "*" || isname(c)) { t = ty(s); if (t != "") { out = out t; continue } }
                out = out c; P++
            }
            return out
        }
        # S with every closure type `fn(...)` (and its ` -> R`) written `__fn_type__`.
        function fnwild(s,    out, i, d, c) {
            out = ""; i = 1
            while (i <= length(s)) {
                if (substr(s, i, 3) == "fn(" && (i == 1 || !isname(substr(s, i - 1, 1)))) {
                    d = 0; i += 2
                    for (; i <= length(s); i++) {
                        c = substr(s, i, 1)
                        if (c == "(") d++
                        if (c == ")") { d--; if (d == 0) { i++; break } }
                    }
                    if (substr(s, i, 4) == " -> ") { P = i + 4; ty(s); i = P }
                    out = out "__fn_type__"
                    continue
                }
                out = out substr(s, i, 1); i++
            }
            return out
        }
        # The closure types `fn(...)` (each with its ` -> R`) of S, into PIECE[1..n]; returns n.
        function fnpieces(s,    n, i, j, d, c) {
            n = 0; i = 1
            while (i <= length(s)) {
                if (substr(s, i, 3) == "fn(" && (i == 1 || !isname(substr(s, i - 1, 1)))) {
                    j = i; d = 0; i += 2
                    for (; i <= length(s); i++) {
                        c = substr(s, i, 1)
                        if (c == "(") d++
                        if (c == ")") { d--; if (d == 0) { i++; break } }
                    }
                    if (substr(s, i, 4) == " -> ") { P = i + 4; ty(s); i = P }
                    PIECE[++n] = substr(s, j, i - j)
                    continue
                }
                i++
            }
            return n
        }
        '
# What each struct of std/ and each of its fields can do, for the two questions
# above. A std/ that does not typecheck has no answer, and then the check says so.
if grep -qE '^[^ ]+ (struct|resource) ' "$TMP/baseline"; then
    if (cd "$REPO" && BLITZ_HOME="$REPO" "$BLITZC" graph surface --fields std/*.blz) > "$TMP/can" 2> "$TMP/err"; then
        [ -s "$TMP/can" ] || die "\`blitzc graph surface --fields\` printed nothing for std/"
    else
        cat "$TMP/err" >&2
        die "\`blitzc graph surface --fields\` failed on std/ — what its structs can do is not known"
    fi
else
    : > "$TMP/can"
fi
# The types a function of the baseline releases.
grep -oE '@release [*]*[A-Za-z0-9_]+' "$TMP/baseline" | sed 's/^@release [*]*//' | sort -u > "$TMP/released"
breaks() {
    awk -F'\t' "$AWK_TYPES"'
        # The fields of the struct promise S, each `name: type` in one spelling, into F[1..n];
        # HEAD and TAIL are what stands before and after them, DERIVED the list of its derivers.
        # Returns n.
        function fields(s, F,    n, i, c, d, open, part) {
            open = index(s, "{"); n = 0; d = 0; part = ""
            HEAD = norm(substr(s, 1, open - 1))
            for (i = open + 1; i <= length(s); i++) {
                c = substr(s, i, 1)
                if (c == "}") break
                if (substr(s, i, 2) == "->") { part = part "->"; i++; continue }
                if (c == "<" || c == "(") d++
                if (c == ">" || c == ")") d--
                if (c == "," && d == 0) { F[++n] = trim(part); part = ""; continue }
                part = part c
            }
            if (trim(part) != "") F[++n] = trim(part)
            s = substr(s, i + 1); DERIVED = ","
            if (match(s, / derive\([^)]*\)/)) {
                DERIVED = "," substr(s, RSTART + 8, RLENGTH - 9) ","; gsub(/ /, "", DERIVED)
                s = substr(s, 1, RSTART - 1) substr(s, RSTART + RLENGTH)
            }
            TAIL = norm(s)
            return n
        }
        function trim(s) { gsub(/^ +| +$/, "", s); return norm(s) }
        function has(who, what) { return index(can[who] " ", " " what " ") > 0 }
        # Are the fields of WAS all in NOW, in their order, its derivers too with no new `Destroy`,
        # and all else the same?
        function kept(was, now,    a, b, i, j, h, t, v, D, A, B) {
            split("", A); split("", B)
            a = fields(was, A); h = HEAD; t = TAIL; v = DERIVED
            b = fields(now, B)
            if (h != HEAD || t != TAIL) return 0
            if (index(DERIVED, ",Destroy,") && !index(v, ",Destroy,")) return 0
            j = split(v, D, ",")
            for (i = 1; i <= j; i++) if (D[i] != "" && !index(DERIVED, "," D[i] ",")) return 0
            j = 0
            for (i = 1; i <= a; i++) {
                for (j++; j <= b && B[j] != A[i]; j++);
                if (j > b) return 0
            }
            return 1
        }
        # What the struct KEY could do with the fields of WAS and cannot now, but for what a mark
        # it already had says (`marked`: it is released once; an `@owner` copies by its own rule).
        function lost(key, was, marked,    n, i, w, k, out, A, W) {
            split("", A)
            n = fields(was, A); out = ""
            split("channel copy plain", W, " ")
            for (w = 1; w <= 3; w++) {
                k = W[w]
                if (has(key, k)) continue
                if (k == "copy" && (marked || TAIL ~ /@owner/)) continue
                if (k == "channel" && TAIL ~ /@owner/) continue
                if (k != "plain" && key ~ /^[^ ]+ resource /) continue
                for (i = 1; i <= n; i++) if (!has(key "." substr(A[i], 1, index(A[i], ":") - 1), k)) break
                if (i > n) out = out (out == "" ? "" : ", ") SAYS[k]
            }
            return out
        }
        # The set of errors that the function promise S writes in its return type
        # (`-> Result<T, E1 | E2.M>`), "" for none; WITHOUT is S with it taken out.
        function errset(s,    i, j, d, c, from) {
            WITHOUT = s; d = 0
            for (i = index(s, "("); i <= length(s); i++) {
                c = substr(s, i, 1)
                if (c == "(") d++
                if (c == ")") { d--; if (d == 0) break }
            }
            if (substr(s, i + 1, 11) != " -> Result<") return ""
            from = 0; d = 0
            for (j = i + 12; j <= length(s); j++) {
                if (substr(s, j, 2) == "->") { j++; continue }
                c = substr(s, j, 1)
                if (c == "<" || c == "(") d++
                if (c == ")") d--
                if (c == ">") { d--; if (d < 0) break }
                if (c == "," && d == 0 && !from) from = j
            }
            if (!from) return ""
            WITHOUT = substr(s, 1, from - 1) substr(s, j)
            return substr(s, from + 1, j - from - 1)
        }
        # Does the set of errors A name a kind that B lacks? A set that has an enum has each of its kinds.
        function wider(a, b,    n, i, k, A, B, H) {
            split("", H)
            n = split(b, B, "|")
            for (i = 1; i <= n; i++) { gsub(/ /, "", B[i]); H[B[i]] = 1 }
            n = split(a, A, "|")
            for (i = 1; i <= n; i++) {
                k = A[i]; gsub(/ /, "", k)
                if (k in H) continue
                if (index(k, ".") && (substr(k, 1, index(k, ".") - 1) in H)) continue
                return 1
            }
            return 0
        }
        # Do two function promises differ in nothing but how they write one set of errors?
        function same_but_set(was, now,    a, b, w) {
            a = errset(was); w = WITHOUT
            b = errset(now)
            if (a == "" || b == "" || norm(w) != norm(WITHOUT)) return 0
            return !wider(a, b) && !wider(b, a)
        }
        # Are the members of the enum WAS the first of NOW, in their order?
        function begins(was, now) {
            gsub(/[ }]+$/, "", was); gsub(/[ }]+$/, "", now)
            return index(now ",", was ",") == 1
        }
        BEGIN {
            SAYS["channel"] = "crosses no `Channel` now"
            SAYS["copy"] = "has no copy now"
            SAYS["plain"] = "holds an address now, so it ends with an arena"
        }
        FILENAME == ARGV[1] { can[$1] = $2; next }
        FILENAME == ARGV[2] { now[$1] = $2; have[$1] = 1; next }
        FILENAME == ARGV[3] { released[$1] = 1; next }
        # The enums that a function of the baseline has in its set of errors.
        pass != 2 {
            if ($1 !~ /^[^ ]+ fn /) next
            n = split(errset($2), E, "|")
            for (i = 1; i <= n; i++) { gsub(/ /, "", E[i]); sub(/\..*/, "", E[i]); kinds[E[i]] = 1 }
            next
        }
        !($1 in have) { printf "    removed: %s\n        was: %s\n", $1, $2; next }
        $1 ~ /^[^ ]+ (struct|resource) / && kept($2, now[$1]) {
            name = $1; sub(/^.* /, "", name)
            gone = lost($1, $2, name in released)
            if (gone != "") printf "    changed: %s (it %s)\n        was: %s\n        now: %s\n", $1, gone, $2, now[$1]
            next
        }
        $1 ~ /^[^ ]+ enum / {
            name = $1; sub(/^.* /, "", name)
            if ((name in kinds) && begins($2, now[$1])) next
        }
        $1 ~ /^[^ ]+ fn / && same_but_set($2, now[$1]) { next }
        norm(now[$1]) != norm($2) { printf "    changed: %s\n        was: %s\n        now: %s\n", $1, $2, now[$1] }
    ' "$TMP/can" "$TMP/current" "$TMP/released" "$TMP/baseline" pass=2 "$TMP/baseline"
}
count_breaks() { breaks | awk '/^    (removed|changed): / { n++ } END { print n + 0 }'; }

if [ "$MODE" != check ]; then
    render > "$OUT"
    n_cur="$(wc -l < "$TMP/current" | tr -d ' ')"
    n_brk="$(count_breaks)"
    if [ "$order" = 0 ]; then
        echo "$REL: $n_cur entries; the $LINE line is frozen."
        if [ "$n_brk" != 0 ]; then
            red "  $n_brk baseline entr$([ "$n_brk" = 1 ] && echo y || echo ies) removed or changed — \`tools/std_surface.sh --check\` will refuse this tree:"
            breaks >&2
        fi
    else
        echo "$REL: $n_cur entries; the $LINE line is under construction ($n_brk of the $base_line baseline's entries removed or changed)."
    fi
    exit 0
fi

# ── --check ──────────────────────────────────────────────────────────────────
FAIL=0

# 1. The committed file is what the source says.
render > "$TMP/expected"
if ! cmp -s "$TMP/expected" "$OUT"; then
    red "✗ $REL is stale — it differs from what std/ and Blitz_version() say:"
    diff "$OUT" "$TMP/expected" | sed -n '1,40p' >&2
    red "  regenerate it:  tools/std_surface.sh"
    FAIL=1
fi

# 2. The baseline is not ahead of the line.
if [ "$order" = 1 ]; then
    red "✗ $REL records the baseline of line $base_line, AFTER the $LINE of Blitz_version() — a line does not go back."
    FAIL=1
fi

# 3. A frozen line keeps every entry it was frozen with.
n_brk="$(count_breaks)"
if [ "$order" = 0 ] && [ "$n_brk" != 0 ]; then
    red "✗ std/ no longer has $n_brk entr$([ "$n_brk" = 1 ] && echo y || echo ies) of the surface the $LINE line was frozen with:"
    breaks >&2
    red "  this is a break on the $LINE line: move \`Blitz_version()\` to the next line, or restore the signature."
    red "  (Blitz_version() is in src/pkg.blz; a manifest's \`blitz = \"$LINE\"\` promises these entries. A field more in a struct that can do all it could is not a break, nor is a member more, after the others, in an enum of kinds.)"
    FAIL=1
fi

# …and takes no name from a program: no entry more in a module that has one.
if [ "$order" = 0 ]; then
    awk -F'\t' '
        { split($1, K, " ") }
        FILENAME == ARGV[1] { module[K[1]] = 1; name[K[1] " " K[3]] = 1; next }
        (K[1] in module) && !((K[1] " " K[3]) in name) { printf "    added: %s\n        now: %s\n", $1, $2 }
    ' "$TMP/baseline" "$TMP/current" > "$TMP/added"
    if [ -s "$TMP/added" ]; then
        red "✗ std/ has a name more in a module that the $LINE line was frozen with:"
        cat "$TMP/added" >&2
        red "  this is a break on the $LINE line: a program that has the name for a declaration of its own is refused now. Move \`Blitz_version()\` to the next line, put it in a module of its own, or make it private to its module."
        FAIL=1
    fi
fi

# A baseline recorded before #971 spelled a closure type `__fn_type__`
# (above `breaks`). The one change of a line's baseline step 4 allows besides a
# freeze: each such entry of the base ref's, restated with the closure types
# the declaration has at the line's release tag (the first `v<line>.*`) — every
# other part of the entry unchanged, every closure type one that declaration
# writes, and no other entry touched. With no such tag it is not allowed.
# Once a base records the restated entries there is nothing left for it to allow.
restated() {
    RESTATE_TAG="$(git -C "$REPO" tag -l "v$base_line.*" --sort=version:refname | head -1)"
    [ -n "$RESTATE_TAG" ] || return 1
    LC_ALL=C sort "$TMP/base_baseline" > "$TMP/rs_base"
    LC_ALL=C sort "$TMP/baseline" > "$TMP/rs_tree"
    LC_ALL=C comm -23 "$TMP/rs_base" "$TMP/rs_tree" > "$TMP/rs_was"
    LC_ALL=C comm -13 "$TMP/rs_base" "$TMP/rs_tree" > "$TMP/rs_now"
    : > "$TMP/rs_decl"
    local key file name decl
    while IFS="$(printf '\t')" read -r key _; do
        file="${key%% *}"; name="${key##* }"
        git -C "$REPO" show "$RESTATE_TAG:$file" > "$TMP/rs_src" 2>/dev/null || return 1
        decl="$(grep -m1 -E "(^|[^A-Za-z0-9_])fn $name[<(]" "$TMP/rs_src")" || return 1
        printf '%s\t%s\n' "$key" "$decl" >> "$TMP/rs_decl"
    done < "$TMP/rs_now"
    RESTATED="$(wc -l < "$TMP/rs_now" | tr -d ' ')"
    [ "$RESTATED" -gt 0 ] || return 1
    awk -F'\t' "$AWK_TYPES"'
        FILENAME == ARGV[1] { was[$1] = $2; next }
        FILENAME == ARGV[2] { decl[$1] = $2; next }
        {
            k = $1
            if (!(k in was) || index(was[k], "__fn_type__") == 0 || index($2, "__fn_type__") > 0) { bad = 1; next }
            if (norm(fnwild($2)) != norm(was[k])) { bad = 1; next }
            d = norm(decl[k]); n = fnpieces($2)
            for (i = 1; i <= n; i++) if (index(d, norm(PIECE[i])) == 0) bad = 1
            done[k] = 1
        }
        END { for (k in was) if (!(k in done)) bad = 1; exit bad }
    ' "$TMP/rs_was" "$TMP/rs_decl" "$TMP/rs_now"
}

# 4. The baseline is the one the base ref recorded, unless the line was frozen since.
BASE_REF="${BLITZ_SURFACE_BASE-origin/master}"
history="not compared: no base ref"
ref_line=""
if [ -n "$BASE_REF" ] && git -C "$REPO" rev-parse -q --verify "$BASE_REF^{commit}" >/dev/null 2>&1 && own_repo; then
    if git -C "$REPO" show "$BASE_REF:$REL" > "$TMP/base_file" 2>/dev/null; then
        ref_line="$(header_of "$TMP/base_file" baseline)"
        section_of "$TMP/base_file" baseline > "$TMP/base_baseline"
        history="same as $BASE_REF"
        case "$(line_cmp "$base_line" "${ref_line:-0.0}")" in
            -1) red "✗ $REL records the baseline of line $base_line, but $BASE_REF already recorded line $ref_line — a baseline does not go back to an earlier line."
                FAIL=1 ;;
            0)  if ! cmp -s "$TMP/base_baseline" "$TMP/baseline" && restated; then
                    history="same as $BASE_REF, its $RESTATED \`__fn_type__\` entries restated as the closure types $RESTATE_TAG declares"
                elif ! cmp -s "$TMP/base_baseline" "$TMP/baseline"; then
                    red "✗ the [baseline] section of $REL differs from the one $BASE_REF recorded for the same line ($base_line):"
                    diff "$TMP/base_baseline" "$TMP/baseline" | sed -n '1,40p' >&2
                    red "  a line's baseline is written once, by \`tools/std_surface.sh --freeze\`. Restore the section; if an entry has to change, this is a break on the $base_line line: move \`Blitz_version()\` to the next line, or restore the signature."
                    FAIL=1
                fi ;;
            1)  history="frozen since $BASE_REF (which records line $ref_line)" ;;
        esac
    else
        history="not compared: $BASE_REF has no $REL"
    fi
elif [ -n "$BASE_REF" ]; then
    HERE="$(cd "$(dirname "$0")/.." && pwd)"
    . "$HERE/tools/unchecked.sh"
    blz_part_not_here "that the baseline of $REL is the recorded one" "the commit $BASE_REF in a clone (BLITZ_SURFACE_BASE)"
fi

# 5. The names that std/ and lib/ take otherwise, against the line's first tag.
unjudged=""
if [ "$order" = 0 ]; then
    LINE_TAG="$(line_tag)"
    if [ -n "$LINE_TAG" ]; then
        if ! names="$(python3 "$(dirname "$0")/std_names.py" "$REPO" "$BLITZC" "$LINE_TAG" 2>&1)"; then
            red "✗ a program can't declare a name now that it could on $LINE_TAG:"
            printf '%s\n' "$names" >&2
            red "  this is a break on the $LINE line: move \`Blitz_version()\` to the next line, or give a function bound to C a name that begins with \`__\`, which no program can write."
            FAIL=1
        fi
    elif [ "$ref_line" = "$LINE" ] && [ "$(git -C "$REPO" rev-parse "$BASE_REF^{commit}")" != "$(git -C "$REPO" rev-parse HEAD)" ]; then
        red "✗ the $LINE line is frozen on $BASE_REF, and there is no tag v$LINE.* to read its names from: the names that std/ and lib/ take from a program are not judged."
        red "  The release of the line makes the tag, on the push that freezes it. If it has run, fetch the tag: \`git fetch origin 'refs/tags/v$LINE.*:refs/tags/v$LINE.*'\`. If not, wait for it; a release that failed is an issue labelled \`release\`."
        FAIL=1
    else
        unjudged="there is no tag v$LINE.* here"
    fi
fi

[ "$FAIL" = 0 ] || exit 1
n_cur="$(wc -l < "$TMP/current" | tr -d ' ')"
if [ "$order" = 0 ]; then
    echo "✅ $REL is what std/ declares ($n_cur entries); the $LINE line is frozen and keeps all $(wc -l < "$TMP/baseline" | tr -d ' ') entries of its baseline (baseline $history)."
    if [ -n "$unjudged" ]; then
        echo "⚠ $REL: the names that std/ and lib/ take from a program were NOT judged: $unjudged."
    else
        echo "✅ std/ and lib/: $names."
    fi
else
    echo "✅ $REL is what std/ declares ($n_cur entries); the $LINE line is under construction — $n_brk of the $base_line baseline's $(wc -l < "$TMP/baseline" | tr -d ' ') entries are removed or changed (baseline $history)."
fi
exit 0
