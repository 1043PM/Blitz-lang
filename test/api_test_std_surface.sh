#!/usr/bin/env bash
# tools/std_surface.sh holds std/'s `pub` surface to the language line (#234):
# once a line is frozen, removing or changing an entry it was frozen with is a
# break, and the gate refuses it until `Blitz_version()` moves to the next line.
#
# What `blz check` on a green tree cannot show is that the gate FIRES, so every
# case here builds a tree and asks:
#
#   1. removing a `pub` function on a frozen line        -> refused, naming it
#   2. changing a signature / a struct's fields          -> refused, naming it
#   3. what is NOT the surface (a body, a comment, a parameter's name, a private
#      function)                                         -> not even stale
#   4. adding a `pub` function to a module that has one  -> refused, naming it;
#      a new module, and the same function on the next line -> accepted
#   5. removing one TOGETHER with a line bump            -> accepted
#   6. `--freeze`: records the new line once; refuses to absorb a break on a
#      line that is already frozen; `--frozen` is what a release asks
#   7. the baseline is not rewritten by hand: with a base ref to compare with, an
#      edited [baseline] section and a baseline moved back are both refused
#   8. the historical case: `String_length` retired from std/ on the 0.8 line
#   9. the output does not depend on which awk runs the script
#  10. a baseline recorded in the canonical spelling (`(Arena*, Vec<N*>)`, before
#      #773) holds the same signature `graph surface` prints in the author's
#      (`(*Arena, Vec<*N>)`): not a break — and a pointer TYPE that changed is one
#  11. a baseline that records a closure type's signature holds it (a changed
#      one is a break); one recorded before closure types carried a signature
#      (#971) spells it `__fn_type__`, which holds no signature (a break), and
#      the base ref's such entry may be restated only as the closure types the
#      line's release tag declares — not as another, and not without the tag
#  12. a field more in a struct is no break (nobody outside std/ builds one),
#      unless the struct can do less for it: cross a channel, be copied, outlive an
#      arena; the older fields stay, in their order and types; a mark that takes
#      one of the three away is one too, and so is a variant more of a union; a
#      deriver more is none, but for `Destroy`, and a deriver less is one
#  13. a member more, after the others, in an enum that a set of errors names is
#      no break; in an enum that none names it is one, and so is a member removed,
#      renamed or put before another. A kind more or less in a function's set is a
#      break, and the same set written another way is none
#  14. a name that std/ or lib/ takes otherwise (#2209): a private function bound to
#      C, a word of the compiler's tables -> refused, naming it; a private function of
#      Blitz's own, a name that begins with `__`, a new module -> accepted; and with no
#      tag to compare with nothing is judged, which the check says, and refuses where
#      the base ref has the line frozen already
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && [ ! -f "$BLITZC" ] && BLITZC="$REPO/build/blitzc.exe"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
export BLITZC
TOOL="$REPO/tools/std_surface.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_std_surface_test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

FX="$TMP/fx"
# No base ref unless a case names one: these trees are not the repository.
export BLITZ_SURFACE_BASE=""

set_version() { printf 'fn Blitz_version() -> string\n    return "%s"\nend\n' "$1" > "$FX/src/pkg.blz"; }
regen()  { "$TOOL" "$FX" > "$TMP/regen.log" 2>&1 || fail "regenerating failed" "$(cat "$TMP/regen.log")"; }
# check_ok <what>            the gate accepts the tree
# check_bad <what> <text>... the gate refuses it, and says every <text>
check_ok() {
    local out
    out="$("$TOOL" --check "$FX" 2>&1)" || fail "$1: the gate refused a tree it must accept" "$out"
}
check_bad() {
    local what="$1" out; shift
    out="$("$TOOL" --check "$FX" 2>&1)" && fail "$what: the gate accepted a tree it must refuse" "$out"
    local want
    for want in "$@"; do
        grep -qF -- "$want" <<< "$out" || fail "$what: the refusal does not say \`$want\`" "$out"
    done
}

kit() {  # the fixture module; $1 = the lines that vary
    cat > "$FX/std/kit.blz" <<EOF
// A module of the fixture's std/.
pub struct KitBox
    n: i64
    label: string
end

pub const KIT_MAX: i64 = 8

pub fn Kit_join(arena: *Arena, a: string, b: string) -> string
    return a
end

fn Kit_private(n: i64) -> i64
    return n + 1
end

$1
EOF
}
SIZE='pub fn Kit_size(s: string) -> i64
    return s.length
end'
BREAK_MSG='this is a break on the 0.9 line: move `Blitz_version()` to the next line, or restore the signature'

# (The library is std/ and lib/: a tree without both is none.)
mkdir -p "$FX/std" "$FX/src"; ln -s "$REPO/lib" "$FX/lib"
set_version "0.9.0"
kit "$SIZE"
regen                                   # the first record starts frozen
grep -qx 'baseline 0.9' "$FX/std/surface.txt" || fail "a first record is not frozen at its own line" "$(cat "$FX/std/surface.txt")"
grep -qF "std/kit.blz fn Kit_size	(string) -> i64" "$FX/std/surface.txt" || fail "Kit_size is not in the surface" "$(cat "$FX/std/surface.txt")"
grep -qF "std/kit.blz struct KitBox	{ n: i64, label: string }" "$FX/std/surface.txt" || fail "KitBox's fields are not in the surface" "$(cat "$FX/std/surface.txt")"
grep -qF "std/kit.blz const KIT_MAX	: i64" "$FX/std/surface.txt" || fail "KIT_MAX is not in the surface" "$(cat "$FX/std/surface.txt")"
grep -q "Kit_private" "$FX/std/surface.txt" && fail "a private function is in the surface"
check_ok "the frozen tree as generated"
cp "$FX/std/surface.txt" "$TMP/frozen09.txt"

# ── 1. removing a pub function on a frozen line ──────────────────────────────
kit ""
# Before regenerating, the file is stale AND the break is already named.
check_bad "1 (removed, not regenerated)" "is stale" "removed: std/kit.blz fn Kit_size" "$BREAK_MSG"
regen
# Regenerating is not a way past it: the baseline is carried, not rewritten.
check_bad "1 (removed, regenerated)" "removed: std/kit.blz fn Kit_size" "was: (string) -> i64" "$BREAK_MSG"
OUT="$("$TOOL" --check "$FX" 2>&1)"
grep -q "is stale" <<< "$OUT" && fail "1: a regenerated file is reported stale" "$OUT"

# ── 2. changing a signature ──────────────────────────────────────────────────
kit 'pub fn Kit_size(s: string) -> Result<i64>
    return Ok(s.length)
end'
regen
check_bad "2 (return type)" "changed: std/kit.blz fn Kit_size" "was: (string) -> i64" "now: (string) -> Result<i64>" "$BREAK_MSG"
kit 'pub fn Kit_size(s: string) -> i64 performs fs
    return s.length
end'
regen
check_bad "2 (effects)" "changed: std/kit.blz fn Kit_size" "now: (string) -> i64 performs fs" "$BREAK_MSG"
kit "$SIZE"
sed -i.bak 's/^    label: string$/    label: i64/' "$FX/std/kit.blz" && rm -f "$FX/std/kit.blz.bak"
regen
check_bad "2 (struct field)" "changed: std/kit.blz struct KitBox" "now: { n: i64, label: i64 }" "$BREAK_MSG"

# ── 3. what is not the surface ───────────────────────────────────────────────
cp "$TMP/frozen09.txt" "$FX/std/surface.txt"
kit '// A comment, another body, another parameter name: nothing a caller can see.
pub fn Kit_size(text: string) -> i64
    const n: i64 = text.length
    return n
end'
sed -i.bak '/^fn Kit_private/,/^end/d' "$FX/std/kit.blz" && rm -f "$FX/std/kit.blz.bak"
check_ok "3 (body, comment, parameter name, private function)"

# ── 4. adding a pub function ─────────────────────────────────────────────────
kit "$SIZE"'

pub fn Kit_twice(n: i64) -> i64
    return n * 2
end'
check_bad "4 (added, not regenerated)" "is stale"
regen
check_bad "4 (added, regenerated)" "added: std/kit.blz fn Kit_twice" "now: (i64) -> i64" "this is a break on the 0.9 line"
cmp -s <(awk '/^\[baseline\]/,/^\[current\]/' "$FX/std/surface.txt") <(awk '/^\[baseline\]/,/^\[current\]/' "$TMP/frozen09.txt") \
    || fail "4: regenerating rewrote the baseline"
set_version "0.10.0"; regen
check_ok "4 (added on the next line)"
set_version "0.9.0"; kit "$SIZE"
printf 'pub fn More_twice(n: i64) -> i64\n    return n * 2\nend\n' > "$FX/std/more.blz"
regen
check_ok "4 (added in a new module)"
rm -f "$FX/std/more.blz"

# ── 5. removing one together with a line bump ────────────────────────────────
kit ""
set_version "0.10.0"                     # 0.10 is AFTER 0.9: lines compare as numbers
regen
check_ok "5 (removed with the line moved to 0.10)"
grep -qx 'line 0.10' "$FX/std/surface.txt" || fail "5: the file does not record the line it was generated on"
grep -qx 'baseline 0.9' "$FX/std/surface.txt" || fail "5: moving the line rewrote the baseline's line"
# …and the same removal with the version put back is refused again.
set_version "0.9.0"
regen
check_bad "5 (the bump taken back)" "removed: std/kit.blz fn Kit_size" "$BREAK_MSG"

# ── 6. --freeze ──────────────────────────────────────────────────────────────
"$TOOL" --frozen "$FX" > /dev/null 2>&1 || fail "6: --frozen refuses a frozen line"
OUT="$("$TOOL" --freeze "$FX" 2>&1)" && fail "6: --freeze absorbed a break on a line that is already frozen" "$OUT"
grep -qF "already frozen" <<< "$OUT" || fail "6: the refusal does not say the line is already frozen" "$OUT"
check_bad "6 (after the refused freeze)" "removed: std/kit.blz fn Kit_size"
set_version "0.10.0"
regen
OUT="$("$TOOL" --frozen "$FX" 2>&1)" && fail "6: --frozen accepts a line under construction" "$OUT"
grep -qF "the 0.10 line is not frozen" <<< "$OUT" || fail "6: --frozen does not name the line" "$OUT"
"$TOOL" --freeze "$FX" > /dev/null 2>&1 || fail "6: --freeze refused a line under construction"
"$TOOL" --frozen "$FX" > /dev/null 2>&1 || fail "6: the line is not frozen after --freeze"
check_ok "6 (frozen at 0.10)"
grep -q "Kit_size" "$FX/std/surface.txt" && fail "6: the 0.10 baseline still holds what 0.10 removed"
sed -i.bak '/^pub const KIT_MAX/d' "$FX/std/kit.blz" && rm -f "$FX/std/kit.blz.bak"
regen
check_bad "6 (a break on the newly frozen line)" "removed: std/kit.blz const KIT_MAX" \
    'this is a break on the 0.10 line: move `Blitz_version()` to the next line, or restore the signature'
set_version "0.9.0"
check_bad "6 (the line taken back below its baseline)" "a line does not go back"

# ── 7. the baseline against a base ref ───────────────────────────────────────
if command -v git >/dev/null 2>&1; then
    G=(git -C "$FX" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null)
    set_version "0.9.0"
    kit "$SIZE"
    cp "$TMP/frozen09.txt" "$FX/std/surface.txt"
    "${G[@]}" init -q . && "${G[@]}" add -A && "${G[@]}" commit -q -m base && "${G[@]}" branch -q base \
        || fail "7: could not build the fixture repository"
    "${G[@]}" tag v0.9.0 base || fail "7: could not tag the fixture"
    export BLITZ_SURFACE_BASE=base
    check_ok "7 (the tree the base ref records)"
    # The break, with its entry deleted from [baseline] by hand.
    kit ""
    regen
    awk -F'\t' '$1 != "std/kit.blz fn Kit_size"' "$FX/std/surface.txt" > "$TMP/edited.txt" && cp "$TMP/edited.txt" "$FX/std/surface.txt"
    BLITZ_SURFACE_BASE="" "$TOOL" --check "$FX" > /dev/null 2>&1 \
        || fail "7: the fixture is not the hole it is meant to be (without a base ref a hand-edited baseline passes)"
    check_bad "7 (baseline edited by hand)" "differs from the one base recorded for the same line (0.9)" "Kit_size"
    # The baseline's line moved back, which would reopen a frozen line.
    kit ""
    regen
    sed -i.bak 's/^baseline 0\.9$/baseline 0.8/' "$FX/std/surface.txt" && rm -f "$FX/std/surface.txt.bak"
    check_bad "7 (baseline moved back)" "a baseline does not go back"
    # A freeze of the next line is the one change of baseline the base ref allows.
    set_version "0.10.0"
    cp "$TMP/frozen09.txt" "$FX/std/surface.txt"
    regen
    "$TOOL" --freeze "$FX" > /dev/null 2>&1 || fail "7: --freeze refused"
    check_ok "7 (frozen since the base ref)"
    export BLITZ_SURFACE_BASE=""
    rm -rf "$FX/.git"
fi

# ── 8. the historical case: String_length retired on the 0.8 line (ab3594cb) ─
# The repository's own std/, as it would have been recorded when 0.8 was
# released — with `String_length` — and then as it is now.
rm -rf "$FX" && mkdir -p "$FX/src" && ln -s "$REPO/lib" "$FX/lib" && cp -R "$REPO/std" "$FX/std" && rm -f "$FX/std/surface.txt"
grep -q '^pub fn String_length(' "$FX/std/string.blz" && fail "8: std/string.blz declares String_length again — this case needs another retired name"
set_version "0.8.0"
printf '\npub fn String_length(s: string) -> i64\n    return s.length\nend\n' >> "$FX/std/string.blz"
regen
check_ok "8 (0.8 as released)"
cp "$REPO/std/string.blz" "$FX/std/string.blz"
regen
check_bad "8 (String_length retired on 0.8)" "removed: std/string.blz fn String_length" "was: (string) -> i64" \
    'this is a break on the 0.8 line: move `Blitz_version()` to the next line, or restore the signature'
set_version "0.9.0"
regen
check_ok "8 (the same retirement on the 0.9 line)"

# ── 9. one output under every awk ────────────────────────────────────────────
# The tree of case 8, back on 0.8: a stale-free file with one break to report.
set_version "0.8.0"
regen
cp "$FX/std/surface.txt" "$TMP/want.txt"
"$TOOL" --check "$FX" > "$TMP/want.out" 2>&1
ran=0
under() {  # under <label> <command line that behaves as awk>
    local label="$1"; shift
    mkdir -p "$TMP/awk-$label"
    printf '#!/bin/sh\nexec %s "$@"\n' "$*" > "$TMP/awk-$label/awk"
    chmod +x "$TMP/awk-$label/awk"
    PATH="$TMP/awk-$label:$PATH" "$TOOL" "$FX" > /dev/null 2>&1
    cmp -s "$FX/std/surface.txt" "$TMP/want.txt" || fail "9: std/surface.txt differs under $label" "$(diff "$TMP/want.txt" "$FX/std/surface.txt" | sed -n '1,20p')"
    PATH="$TMP/awk-$label:$PATH" "$TOOL" --check "$FX" > "$TMP/got.out" 2>&1
    cmp -s "$TMP/got.out" "$TMP/want.out" || fail "9: --check answers differently under $label" "$(diff "$TMP/want.out" "$TMP/got.out" | sed -n '1,20p')"
    ran=$((ran + 1))
}
command -v gawk    >/dev/null 2>&1 && under gawk-traditional "$(command -v gawk) --traditional"
command -v mawk    >/dev/null 2>&1 && under mawk "$(command -v mawk)"
command -v busybox >/dev/null 2>&1 && busybox awk 'BEGIN{}' >/dev/null 2>&1 \
    && under busybox "$(command -v busybox) awk"


# ── 10. a re-spelling is not a break; a changed pointer type is ──────────────
rm -rf "$FX" && mkdir -p "$FX/src" && ln -s "$REPO/lib" "$FX/lib" && cp -R "$REPO/std" "$FX/std" && rm -f "$FX/std/surface.txt"
set_version "0.9.0"
cat > "$FX/std/kit.blz" <<'KIT'
// A module of the fixture's std/.
import "std/hashmap.blz"
import "std/vec.blz"

pub struct KitNode
    v: i64
end

pub fn Kit_first(arena: *Arena, xs: Vec<*KitNode>, m: HashMap<string, *KitNode>) -> **KitNode
    return null
end
KIT
regen
grep -qF "std/kit.blz fn Kit_first	(*Arena, Vec<*KitNode>, HashMap<string, *KitNode>) -> **KitNode" "$FX/std/surface.txt" \
    || fail "10: graph surface does not print the author's spelling" "$(cat "$FX/std/surface.txt")"
# The baseline as a compiler before #773 recorded it: every star trailing, no space in `<>`.
awk '/^\[baseline\]/ { on = 1 } /^\[current\]/ { on = 0 }
     on && index($0, "fn Kit_first") { sub(/\t.*/, "\t(Arena*, Vec<KitNode*>, HashMap<string,KitNode*>) -> KitNode**") }
     { print }' "$FX/std/surface.txt" > "$TMP/respelled" && mv "$TMP/respelled" "$FX/std/surface.txt"
grep -qF "(Arena*, Vec<KitNode*>, HashMap<string,KitNode*>) -> KitNode**" "$FX/std/surface.txt" \
    || fail "10: the fixture's baseline was not re-spelled" "$(cat "$FX/std/surface.txt")"
check_ok "10 (the same signature in the canonical spelling)"
sed -i.bak 's/xs: Vec<\*KitNode>/xs: Vec<KitNode>/' "$FX/std/kit.blz" && rm -f "$FX/std/kit.blz.bak"
regen
check_bad "10 (a pointer element became a value)" "changed: std/kit.blz fn Kit_first" \
    "was: (Arena*, Vec<KitNode*>, HashMap<string,KitNode*>) -> KitNode**" \
    "now: (*Arena, Vec<KitNode>, HashMap<string, *KitNode>) -> **KitNode" "$BREAK_MSG"

# ── 11. a closure type's signature, and a baseline recorded without one ─────
rm -rf "$FX" && mkdir -p "$FX/std" "$FX/src" && ln -s "$REPO/lib" "$FX/lib"
set_version "0.9.0"
count_kit() {  # $1 = the closure parameter's type
    cat > "$FX/std/kit.blz" <<KIT
// A module of the fixture's std/.
pub fn Kit_count(n: i64, keep: $1) -> i64
    mut c: i64 = 0
    for i in 0 .. n
        if keep(i) == keep(0) c = c + 1 end
    end
    return c
end
KIT
}
count_kit "fn(i64) -> bool"
regen
grep -qF "std/kit.blz fn Kit_count	(i64, fn(i64) -> bool) -> i64" "$FX/std/surface.txt" \
    || fail "11: graph surface does not print the closure type's signature" "$(cat "$FX/std/surface.txt")"
check_ok "11 (a baseline with the signature)"
cp "$FX/std/surface.txt" "$TMP/with_sig"
count_kit "fn(i64) -> i64"
regen
check_bad "11 (the closure's signature changed against a baseline that records it)" "changed: std/kit.blz fn Kit_count" \
    "was: (i64, fn(i64) -> bool) -> i64" "now: (i64, fn(i64) -> i64) -> i64" "$BREAK_MSG"
# The baseline as a compiler before #971 recorded it: no closure type matches it.
count_kit "fn(i64) -> bool"
old_fn() {  # $1 = file: its baseline's Kit_count spelled as before #971
    awk '/^\[baseline\]/ { on = 1 } /^\[current\]/ { on = 0 }
         on && index($0, "fn Kit_count") { sub(/\t.*/, "\t(i64, __fn_type__) -> i64") }
         { print }' "$1" > "$TMP/old_fn" && mv "$TMP/old_fn" "$1"
}
cp "$TMP/with_sig" "$FX/std/surface.txt" && old_fn "$FX/std/surface.txt"
grep -qF "(i64, __fn_type__) -> i64" "$FX/std/surface.txt" \
    || fail "11: the fixture's baseline was not re-spelled" "$(cat "$FX/std/surface.txt")"
check_bad "11 (a baseline recorded without the signature holds none)" "changed: std/kit.blz fn Kit_count" \
    "was: (i64, __fn_type__) -> i64" "now: (i64, fn(i64) -> bool) -> i64" "$BREAK_MSG"
if command -v git >/dev/null 2>&1; then
    G=(git -C "$FX" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null)
    "${G[@]}" init -q . && "${G[@]}" add -A && "${G[@]}" commit -q -m base && "${G[@]}" branch -q base \
        || fail "11: could not build the fixture repository"
    export BLITZ_SURFACE_BASE=base
    # The base records `__fn_type__`; restating it needs the line's release tag.
    cp "$TMP/with_sig" "$FX/std/surface.txt"
    check_bad "11 (restated with no release tag to read)" "differs from the one base recorded for the same line (0.9)"
    "${G[@]}" tag v0.9.0 base || fail "11: could not tag the fixture"
    check_ok "11 (restated as the closure type v0.9.0 declares)"
    grep -qF 'its 1 `__fn_type__` entries restated as the closure types v0.9.0 declares' <<< "$("$TOOL" --check "$FX" 2>&1)" \
        || fail "11: the check does not say the baseline was restated" "$("$TOOL" --check "$FX" 2>&1)"
    # Restated as a closure type the release did not declare, with std/ to match.
    count_kit "fn(i64) -> i64"
    regen
    awk '/^\[baseline\]/ { on = 1 } /^\[current\]/ { on = 0 }
         on && index($0, "fn Kit_count") { sub(/\t.*/, "\t(i64, fn(i64) -> i64) -> i64") }
         { print }' "$FX/std/surface.txt" > "$TMP/wrong" && mv "$TMP/wrong" "$FX/std/surface.txt"
    BLITZ_SURFACE_BASE="" "$TOOL" --check "$FX" > /dev/null 2>&1 \
        || fail "11: the fixture is not the hole it is meant to be (without a base ref the wrong restatement passes)"
    check_bad "11 (restated as a closure type the release did not declare)" "differs from the one base recorded for the same line (0.9)"
    export BLITZ_SURFACE_BASE=""
    rm -rf "$FX/.git"
fi

# ── 12. a field more in a struct ─────────────────────────────────────────────
rm -rf "$FX" && mkdir -p "$FX/std" "$FX/src" && ln -s "$REPO/lib" "$FX/lib"
set_version "0.9.0"
box() {  # $1 = KitBox's fields, `;` between them; $2 = what else the module declares
    { printf '// A module of the fixture std/.\npub struct KitBox\n'; printf '%s\n' "$1" | tr ';' '\n'
      printf 'end\n\npub struct KitText\n    text: string\n    both: KitPair<string, i64>\nend\n\n'
      printf 'pub generic struct KitPair<K, V>\n    first: K\n    second: V\nend\n\n'
      printf 'pub struct KitHand\n    word: i64\nend\n\n@release(h)\npub fn Kit_end(h: KitHand) -> i64\n    return h.word\nend\n\n'
      printf 'pub union KitEnd\n    Done(i64)\n    Late%s\nend\n%s\n' "${VARIANT:-}" "${2:-}"; } > "$FX/std/kit.blz"
    [ -z "${TEXT:-}" ] || { sed "s/^    text: string\$/    text: string\\$TEXT/" "$FX/std/kit.blz" | tr '\\' '\n' > "$TMP/kit" && cp "$TMP/kit" "$FX/std/kit.blz"; }
    regen
}
WAS='n: i64;live: bool'
box "$WAS"
check_ok "12 (as frozen)"
cp "$FX/std/surface.txt" "$TMP/frozen12"
box "$WAS;more: i64";              check_ok "12 (a field more, last)"
box "n: i64;more: f64;live: bool"; check_ok "12 (a field more, between two)"
box "more: KitEnd;$WAS";           check_ok "12 (a field more, first, of a union of numbers)"
TEXT='    more: *i64'     box "$WAS";  check_bad "12 (a pointer in a struct of text)" "changed: std/kit.blz struct KitText (it crosses no \`Channel\` now)" "$BREAK_MSG"
TEXT='    more: string'   box "$WAS";  check_ok "12 (more text in a struct of text)"
TEXT='    more: KitHand'  box "$WAS";  check_bad "12 (a handle in a struct of text)" "struct KitText (it has no copy now)" "$BREAK_MSG"
box "$WAS;more: string";           check_bad "12 (text in a struct of numbers)" "struct KitBox (it holds an address now, so it ends with an arena)" "was: { n: i64, live: bool }" "$BREAK_MSG"
box "$WAS;more: *i64";             check_bad "12 (a pointer in a struct of numbers)" "struct KitBox (it crosses no \`Channel\` now, holds an address now"
box "$WAS;more: KitText";          check_bad "12 (text two structs down)" "struct KitBox (it holds an address now"
box "n: i64;alive: bool";          check_bad "12 (renamed)" "changed: std/kit.blz struct KitBox" "now: { n: i64, alive: bool }" "$BREAK_MSG"
box "n: i64;more: i64";            check_bad "12 (one gone, one more)" "changed: std/kit.blz struct KitBox"
box "live: bool;n: i64";           check_bad "12 (in another order)" "changed: std/kit.blz struct KitBox"
box "n: i32;live: bool;more: i64"; check_bad "12 (another type, and one more)" "changed: std/kit.blz struct KitBox"
VARIANT='
    Lost' box "$WAS";              check_bad "12 (a variant more)" "changed: std/kit.blz union KitEnd" "$BREAK_MSG"
# With every field as it was: a release makes one of the two structs a thing released once.
box "$WAS" '
@release(b)
pub fn Kit_close(b: KitBox) -> i64
    return b.n
end'
check_bad "12 (released once now)" "struct KitBox (it has no copy now)"
grep -q "KitHand" <<< "$("$TOOL" --check "$FX" 2>&1)" && fail "12: a handle that the baseline released is told as one that lost its copy"
derives() {  # $1 = the derivers of KitBox; $2 = what else the module declares
    box "$WAS;more: i64" "${2:-}"
    { sed "s/^pub struct KitBox\$/@derive($1)\\pub struct KitBox/" "$FX/std/kit.blz" | tr '\\' '\n' > "$TMP/kit" && cp "$TMP/kit" "$FX/std/kit.blz"; }
    regen
}
derives "Equal";          check_ok "12 (a deriver more, and a field)"
awk '/^\[current\]/ { on = 1 } on { exit } { sub(/live: bool \}$/, "live: bool } derive(Equal,Clone)"); print } END { print "[current]" }' "$TMP/frozen12" > "$TMP/derived12"
restore() { cp "$TMP/derived12" "$FX/std/surface.txt"; }
grep -q "derive(Equal,Clone)" "$TMP/derived12" || fail "12: the fixture's baseline has no derivers" "$(cat "$TMP/derived12")"
restore; derives "Clone, Hash, Equal"; check_ok "12 (a deriver more, in another order)"
restore; derives "Equal";              check_bad "12 (a deriver less)" "changed: std/kit.blz struct KitBox" "$BREAK_MSG"
restore; derives "Equal, Clone, Destroy" '
pub fn KitBox_destroy(self: *KitBox)
    self.n = 0
end'
check_bad "12 (Destroy more)" "changed: std/kit.blz struct KitBox" "$BREAK_MSG"
cp "$TMP/frozen12" "$FX/std/surface.txt"; box "$WAS"
cmp -s <(awk '/^\[baseline\]/,/^\[current\]/' "$FX/std/surface.txt") <(awk '/^\[baseline\]/,/^\[current\]/' "$TMP/frozen12") \
    || fail "12: the baseline was rewritten"

# ── 13. kinds of errors ──────────────────────────────────────────────────────
rm -rf "$FX" && mkdir -p "$FX/std" "$FX/src" && ln -s "$REPO/lib" "$FX/lib"
set_version "0.9.0"
kinds() {  # $1 = KitError's members; $2 = Kit_open's return type; $3 = KitMode's members; $4 = LateError's
    { printf '// A module of the fixture std/.\npub enum KitError\n'; printf '    %s\n' $1
      printf 'end\n\npub enum KitMode\n'; printf '    %s\n' ${3:-Read Write}
      printf 'end\n\npub enum LateError\n'; printf '    %s\n' ${4:-Late Gone}
      printf 'end\n\npub fn Kit_open(keep: fn(i64) -> bool, n: i64) -> %s\n    if keep(n) return Error(KitError.Missing, "none") end\n    return any<%s>()\nend\n' "$2" "Result<HashMap<string, i64>>"
      printf '\npub fn Kit_mode(m: KitMode) -> i64\n    return 0\nend\n'; } > "$FX/std/kit.blz"
    regen
}
MAP='HashMap<string, i64>'
SET="Result<$MAP, KitError | LateError.Late>"
kinds "Missing Other" "$SET"
grep -qF "std/kit.blz fn Kit_open	(fn(i64) -> bool, i64) -> $SET" "$FX/std/surface.txt" \
    || fail "13: graph surface does not print the set of errors" "$(cat "$FX/std/surface.txt")"
check_ok "13 (as frozen)"
kinds "Missing Other Denied" "$SET";                      check_ok "13 (a member more in an enum that a set has whole)"
kinds "Missing Other" "$SET" "" "Late Gone Lost";         check_ok "13 (a member more in an enum whose set names one of its members)"
kinds "Missing Other" "Result<$MAP, LateError.Late | KitError>"; check_ok "13 (the same set in another order)"
kinds "Missing Other" "$SET" "Read Write Append";         check_bad "13 (a member more in an enum that no set names)" "changed: std/kit.blz enum KitMode" "now: { Read, Write, Append }" "$BREAK_MSG"
kinds "Missing" "$SET";                                   check_bad "13 (a member less)" "changed: std/kit.blz enum KitError" "$BREAK_MSG"
kinds "Missing Others" "$SET";                            check_bad "13 (renamed to a name that begins alike)" "changed: std/kit.blz enum KitError"
kinds "Missing Denied Other" "$SET";                      check_bad "13 (a member before an older one)" "changed: std/kit.blz enum KitError"
kinds "Missing Other" "Result<$MAP, KitError | LateError>"; check_bad "13 (one kind of an enum became all)" "changed: std/kit.blz fn Kit_open" "$BREAK_MSG"
kinds "Missing Other" "Result<$MAP, KitError | LateError.Late | LateError.Gone>"; check_bad "13 (a kind more)" "changed: std/kit.blz fn Kit_open" "$BREAK_MSG"
kinds "Missing Other" "Result<$MAP, KitError | LateError.Late | KitMode>"; check_bad "13 (an enum more)" "changed: std/kit.blz fn Kit_open"
kinds "Missing Other" "Result<$MAP, KitError>";           check_bad "13 (a kind less)" "changed: std/kit.blz fn Kit_open"
kinds "Missing Other" "Result<$MAP, KitError.Missing | LateError.Late>"; check_bad "13 (all of an enum became one kind)" "changed: std/kit.blz fn Kit_open"
kinds "Missing Other" "Result<$MAP>";                     check_bad "13 (no set now)" "changed: std/kit.blz fn Kit_open"
kinds "Missing Other" "Result<i64, KitError | LateError.Late>"; check_bad "13 (another payload, the same set)" "changed: std/kit.blz fn Kit_open"
# A set that has the whole enum has each of its kinds, so naming one beside it says no more.
kinds "Missing Other" "$SET"
awk '/^\[current\]/ { on = 1 } !on && index($0, "fn Kit_open") { sub(/LateError\.Late/, "&  | KitError.Missing") } { print }' "$FX/std/surface.txt" > "$TMP/said" \
    && cp "$TMP/said" "$FX/std/surface.txt"
grep -qF "KitError.Missing" "$FX/std/surface.txt" || fail "13: the fixture's baseline was not rewritten"
check_ok "13 (a kind of an enum that the set has whole)"

# ── 14. a name that a program had ────────────────────────────────────────────
if command -v git >/dev/null 2>&1; then
    # The repository's std/, and one of its private functions bound to C; which one is asked of the
    # compiler, so that the case doesn't end with a name.
    rm -rf "$FX" && mkdir -p "$FX/src" && ln -s "$REPO/lib" "$FX/lib" && cp -R "$REPO/std" "$FX/std" && rm -f "$FX/std/surface.txt"
    set_version "0.9.0"
    BOUND="$(sed -nE 's/^fn ([A-Za-z0-9_]+)\(.*/\1/p' "$FX/std/string.blz" | while read -r n; do
        printf 'fn %s(a: i64) -> i64 return a end\nfn main()\nend\n' "$n" > "$TMP/one.blz"
        BLITZ_HOME="$REPO" "$BLITZC" run "$TMP/one.blz" "$TMP/one.c" > "$TMP/one.out" 2>&1
        grep -q E_FFI_REDECL "$TMP/one.out" && { echo "$n"; break; }
    done)"
    [ -n "$BOUND" ] || fail "14: std/string.blz has no private function bound to C — this case needs another module"
    G=(git -C "$FX" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null)
    regen
    cp "$FX/std/string.blz" "$TMP/string.blz"
    "${G[@]}" init -q . && "${G[@]}" add -A && "${G[@]}" commit -q -m base && "${G[@]}" branch -q base \
        || fail "14: could not build the fixture repository"
    says() {  # the gate accepts the tree, and says $2
        local out
        out="$("$TOOL" --check "$FX" 2>&1)" || fail "$1: the gate refused a tree it must accept" "$out"
        grep -qF -- "$2" <<< "$out" || fail "$1: the check does not say \`$2\`" "$out"
    }
    # No tag: told where the line is frozen here, refused where it is already.
    says "14 (no tag, no base ref)" "were NOT judged: there is no tag v0.9.* here"
    export BLITZ_SURFACE_BASE=base
    says "14 (no tag, the base ref itself)" "were NOT judged: there is no tag v0.9.* here"
    "${G[@]}" commit -q --allow-empty -m "a change on top"
    check_bad "14 (no tag, frozen on the base ref)" "the 0.9 line is frozen on base, and there is no tag v0.9.*" \
        "The release of the line makes the tag" "git fetch origin 'refs/tags/v0.9.*:refs/tags/v0.9.*'"
    # As CI may check a tree out: one commit deep, and with no tag. The tag comes by its name.
    git clone -q --bare "$FX" "$TMP/origin.git" 2>/dev/null && git clone -q --no-tags --depth=1 "file://$TMP/origin.git" "$TMP/shallow" 2>/dev/null \
        || fail "14: could not clone the fixture"
    [ "$(git -C "$TMP/shallow" rev-parse --is-shallow-repository)" = true ] || fail "14: the clone is not a shallow one"
    OUT="$("$TOOL" --fetch-tag "$TMP/shallow" 2>&1)" && fail "14: --fetch-tag found a tag that origin has not" "$OUT"
    grep -qF "origin has no tag v0.9.*" <<< "$OUT" || fail "14: --fetch-tag does not say that origin has none" "$OUT"
    "${G[@]}" tag v0.9.0 base && "${G[@]}" tag v0.90.0 base && "${G[@]}" push -q "$TMP/origin.git" --tags || fail "14: could not tag the fixture"
    OUT="$(BLITZ_SURFACE_BASE=HEAD~0 "$TOOL" --check "$TMP/shallow" 2>&1)"
    grep -q "NOT judged" <<< "$OUT" || fail "14: the shallow clone has the tag before it was fetched" "$OUT"
    "$TOOL" --fetch-tag "$TMP/shallow" || fail "14: --fetch-tag did not fetch the line's tag"
    [ "$(git -C "$TMP/shallow" tag -l)" = v0.9.0 ] || fail "14: --fetch-tag fetched $(git -C "$TMP/shallow" tag -l | tr '\n' ' ')and not v0.9.0 alone"
    [ "$(git -C "$TMP/shallow" rev-parse --is-shallow-repository)" = true ] || fail "14: --fetch-tag fetched the whole history"
    OUT="$(BLITZ_SURFACE_BASE="" "$TOOL" --check "$TMP/shallow" 2>&1)" || fail "14: the shallow clone is refused with its tag" "$OUT"
    grep -qF "0 new names since v0.9.0" <<< "$OUT" || fail "14: the shallow clone's names were not judged" "$OUT"
    export BLITZ_SURFACE_BASE=""
    says "14 (as released)" "0 new names since v0.9.0"
    # The release has another name for it: the name is new since.
    sed "s/^fn $BOUND(/fn __$BOUND(/" "$TMP/string.blz" > "$FX/std/string.blz"
    "${G[@]}" commit -qam "another name" && "${G[@]}" tag -f v0.9.0 > /dev/null || fail "14: could not tag the fixture again"
    cp "$TMP/string.blz" "$FX/std/string.blz"
    check_bad "14 (a private function bound to C)" "taken: $BOUND (new in std/string.blz)" "E_FFI_REDECL" "this is a break on the 0.9 line"
    set_version "0.10.0"; regen
    check_ok "14 (the same on the next line)"
    set_version "0.9.0"; regen
    "${G[@]}" tag -f v0.9.0 base > /dev/null || fail "14: could not tag the fixture again"
    { cat "$TMP/string.blz"; printf '\nfn String_ofOurOwn(n: i64) -> i64\n    return n\nend\n'; } > "$FX/std/string.blz"
    says "14 (a private function of Blitz's own)" "1 new names since v0.9.0, none taken"
    cp "$TMP/string.blz" "$FX/std/string.blz"
    # A word that a file of the compiler's writes, and one that only a comment of its does.
    printf 'fn Table_has(s: string) -> bool\n    // "arenaTryAllocTyped"\n    return s == "arenaAllocTyped"\nend\n' > "$FX/src/table.blz"
    check_bad "14 (a name of the C environment)" "taken: arenaAllocTyped (new in src/table.blz)" "as a function, a constant: T046"
    grep -q "arenaTryAllocTyped" <<< "$("$TOOL" --check "$FX" 2>&1)" && fail "14: a word of a comment is read as a name"
    printf 'fn Table_has(s: string) -> bool\n    return s == "__Mem_ofOurOwn"\nend\n' > "$FX/src/table.blz"
    says "14 (a name that no program can write)" "1 new names since v0.9.0, none taken"
    rm -f "$FX/src/table.blz"
    printf 'pub fn More_twice(n: i64) -> i64\n    return n * 2\nend\n' > "$FX/std/more.blz"
    regen
    says "14 (a new module)" "1 new names since v0.9.0, none taken"
    rm -rf "$FX/.git"
fi

echo "PASS api_test_std_surface.sh (14 cases; one output under $ran non-GNU awk(s))"
