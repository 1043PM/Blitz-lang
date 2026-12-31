#!/usr/bin/env bash
#
# DEBT(fleet-brief-drift) gate — the checking half.
#
# WHY THIS EXISTS. `Fleet_brief()` in src/fleet.blz is the syntax contract handed
# to blind LLM workers: it is their ONLY reference for the language. It was a
# hand-maintained copy of the canonical idioms with NO gate binding it to them,
# and it had drifted to three retired forms (`Ok<i64>(value)` / `Error<i64>("msg")`
# under the flatly false claim "The type argument is mandatory", and
# `Vec_new<i64>(arena, n)` for an annotated binding). Every declaration a worker
# produced was anti-canonical by construction, and nothing failed. That is the
# same failure mode Phase V paid for four times over — a rule anchored on a
# surface FORM breaks silently when the form changes, and it fails OPEN — except
# here the "rule" was prose with no anchor at all.
#
# WHAT IT CHECKS. Every backticked fragment in the brief must be ACCOUNTED FOR in
# test/test_fleet_brief_forms.blz, which is a compiling program:
#
#   BRIEF-FORMS-POSITIVE: <frag>   must appear VERBATIM in the fixture's code
#   BRIEF-FORMS-NEGATIVE: <frag>   must NOT appear in the fixture's code
#   BRIEF-FORMS-SHAPE:    <frag>   carries `...`/`<placeholder>`; declared only
#
# A fragment listed in NO section fails. A fragment listed in more than one
# fails. So the brief cannot gain, lose or reword a bullet without someone
# placing its fragment on one side, and the fixture cannot quietly stop
# demonstrating a form it claims to.
#
# The two directions this closes:
#   * a taught form RETIRES  → the fixture stops compiling (the test suite says so)
#   * the brief DRIFTS       → its new fragment is unaccounted (this lint says so)
#
# The classification deliberately lives in the FIXTURE, not here. A list inside
# the lint would be a hidden second copy of the brief — the very shape that
# caused the drift — and it would sit far from the code that has to honour it.
#
# NOT CHECKED, and stated so it is not mistaken for covered: the brief's PROSE.
# A bullet may describe a form correctly and explain it wrongly, and no gate
# here reads English. What is gated is that every form it NAMES is real.

set -u
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLEET="$SCRIPT_DIR/src/fleet.blz"
FIXTURE="$SCRIPT_DIR/test/test_fleet_brief_forms.blz"

FOUND=0
red()   { printf '\033[31m%s\033[0m\n' "$1"; }
green() { printf '\033[32m%s\033[0m\n' "$1"; }

for f in "$FLEET" "$FIXTURE"; do
    if [ ! -f "$f" ]; then
        red "✗ fleet-brief lint: $f not found"
        exit 1
    fi
done

# ── The brief's fragments ────────────────────────────────────────────────────
# The brief is the string returned by Fleet_brief(). Take the lines of that
# function only, so an unrelated backtick elsewhere in fleet.blz is not read as
# a taught form.
BRIEF_BODY="$(awk '/^fn Fleet_brief\(\)/{inside=1} inside{print} inside&&/^end$/{exit}' "$FLEET")"

if [ -z "$BRIEF_BODY" ]; then
    red "✗ fleet-brief lint: could not locate fn Fleet_brief() in src/fleet.blz"
    red "    The gate reads that function by name; if it was renamed, update this lint."
    exit 1
fi

# Fragments are `…` spans. The brief is a Blitz string literal, so an embedded
# quote reaches us as \" — unescape it to compare against real source.
mapfile -t FRAGS < <(printf '%s' "$BRIEF_BODY" | grep -oE '`[^`]+`' | sed -e 's/^`//' -e 's/`$//' -e 's/\\"/"/g' | sort -u)

if [ "${#FRAGS[@]}" -eq 0 ]; then
    red "✗ fleet-brief lint: no backticked fragments found in the brief."
    red "    Either the brief lost its code fragments, or its format changed."
    exit 1
fi

# ── The fixture's accounting + its code ──────────────────────────────────────
declare -A CLASS=()
while IFS= read -r line; do
    kind="${line%%:*}"
    frag="${line#*: }"
    [ -n "$frag" ] || continue
    if [ -n "${CLASS[$frag]:-}" ]; then
        red "✗ fleet-brief lint: fragment listed twice in the fixture: \`$frag\`"
        FOUND=1
    fi
    CLASS["$frag"]="$kind"
done < <(grep -oE 'BRIEF-FORMS-(POSITIVE|NEGATIVE|SHAPE): .*$' "$FIXTURE" \
         | sed -E 's/BRIEF-FORMS-([A-Z]+): /\1: /')

# The fixture's CODE is everything that is neither a comment nor a string
# literal. Comments are dropped because the accounting lives in them, and a
# NEGATIVE fragment's own listing must not count as an occurrence of it. String
# literals are dropped because they are TEXT, not the form being taught — and
# measured, not assumed: with them left in, `/` matched inside `import
# "std/io.blz"`, so deleting the fixture's only real division still passed. A
# gate that cannot fail is worse than no gate.
FIXTURE_CODE="$(sed -e 's|^[[:space:]]*//.*||' -e 's|"[^"]*"||g' -e 's|//.*||' "$FIXTURE")"

# The SAME elision is applied to each fragment before comparing, so the two
# sides are normalized alike and the check is about the FORM rather than the
# text inside a literal. Without this, eliding the fixture's literals made
# `return Error("msg")` unmatchable — the gate would have reported a real form
# as missing, which is the false-positive direction and just as disqualifying.
norm() { printf '%s' "$1" | sed -e 's|"[^"]*"||g'; }

for frag in "${FRAGS[@]}"; do
    kind="${CLASS[$frag]:-}"
    case "$kind" in
        POSITIVE)
            if ! grep -qF -- "$(norm "$frag")" <<< "$FIXTURE_CODE"; then
                red "✗ fleet-brief lint: POSITIVE form is not demonstrated: \`$frag\`"
                red "    The brief teaches it; test/test_fleet_brief_forms.blz must USE it verbatim."
                FOUND=1
            fi
            ;;
        NEGATIVE)
            if grep -qF -- "$(norm "$frag")" <<< "$FIXTURE_CODE"; then
                red "✗ fleet-brief lint: NEGATIVE form appears in the fixture: \`$frag\`"
                red "    The brief warns against it, so the fixture must not use it."
                FOUND=1
            fi
            ;;
        SHAPE)
            : # declared only — carries `...`/<placeholder>, no verbatim match exists
            ;;
        *)
            red "✗ fleet-brief lint: brief fragment is unaccounted for: \`$frag\`"
            red "    Add exactly one of these to test/test_fleet_brief_forms.blz:"
            red "      // BRIEF-FORMS-POSITIVE: $frag     (and use it in the code)"
            red "      // BRIEF-FORMS-NEGATIVE: $frag     (a form the brief warns against)"
            red "      // BRIEF-FORMS-SHAPE: $frag        (has ...\/<placeholder>, cannot match)"
            FOUND=1
            ;;
    esac
done

# The reverse direction: an accounting line for a fragment the brief no longer
# contains is stale, and a stale entry is how a gate quietly stops covering the
# thing it names.
for frag in "${!CLASS[@]}"; do
    hit=0
    for b in "${FRAGS[@]}"; do
        [ "$b" = "$frag" ] && { hit=1; break; }
    done
    if [ "$hit" -eq 0 ]; then
        red "✗ fleet-brief lint: fixture accounts for \`$frag\`, which the brief no longer teaches."
        red "    Drop the BRIEF-FORMS-* line (and its code, if it was POSITIVE)."
        FOUND=1
    fi
done

if [ "$FOUND" -eq 0 ]; then
    green "✅ fleet brief: ${#FRAGS[@]} taught forms, every one accounted for and demonstrated."
fi
exit "$FOUND"
