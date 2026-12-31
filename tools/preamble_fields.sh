#!/usr/bin/env bash
#
# THE FIELDS OF THE RUNTIME'S STRUCT TYPES — DERIVED.
#
# WHY. `string`, `Arena` and `Result_*` are structs whose layout lives only in
# lib/preamble.h (`typedef struct { ... } NAME;`): no StructDef exists anywhere
# for the typechecker to read. It knew `string`'s two fields from a hand-written
# `if`, and an `Arena` not at all — so `arena.nonexistent_field` passed the Blitz
# compiler and was first rejected by GCC against C the author never wrote
# (#133), while `arena.total_capacity` and `arena.offset` compiled and read the
# allocator's internals. A hand list of types and fields is the shape Golden
# Rule #8 bans; the property is DERIVABLE, so this script reads it off the
# typedefs and writes src/preamble_fields.blz, which the typechecker imports.
#
# WHAT. For every `typedef struct [Tag] { ... } NAME;` whose NAME does not begin
# with `_` (those are codegen internals no Blitz source can name): the field
# names in declaration order, each with its Blitz type — `?` when the C type has
# no Blitz spelling (a function pointer, a pthread type, `void**`). A C type maps
# by one rule: `int64_t`/`i64` -> i64, `int` -> i32, `uint64_t` -> u64, `uint32_t` -> u32, `bool`, `f64`, `string` stay,
# `unsigned char*` -> u8*, and a pointer to another typedef'd struct -> `Name*`.
#
# THE `Result` FAMILY. `Result_i64`, `Result_void`, ... are one template's
# instances; their `value` type is the payload's, which no one typedef states, so
# the typechecker types them itself. What the typedefs DO share is the field
# NAMES, emitted as PreambleFields_result_names() — and the script fails when two
# instances disagree, since then there would be no one set to emit.
#
# NAMES. A field's Blitz name is its C name, unless its line says otherwise:
# `int64_t tlen;  // blitz-name: length` is the field Blitz code reads as
# `s.length`, which C names `tlen` (lib/preamble.h, `string`). The table lists the
# Blitz name; PreambleFields_c_name maps it back to the C name codegen writes.
#
# HIDDEN. A field whose line says `// blitz:hidden` is not in the table: no Blitz
# code reads it, and it has no name there. A Result's `kind` is one: an arm asks for it.
#
# OPACITY. A struct whose closing line carries `// blitz:opaque` is a HANDLE: its
# fields are the runtime's state, not the language's surface, so code outside
# std/ reads and writes none of them (E_OPAQUE_FIELD) and uses its methods
# instead. `Arena` is the one such type; `string` and `Result` are surfaces.
#
# The gate (`--check`, inside `blz lint-preamble`) fails when src/preamble_fields.blz
# differs from what the typedefs say, so the table cannot drift from the preamble.
#
# Usage:
#   tools/preamble_fields.sh [repo-root]          regenerate src/preamble_fields.blz
#   tools/preamble_fields.sh --check [repo-root]  exit 1 when the file is stale
set -uo pipefail
export LC_ALL=C

MODE=write
if [ "${1:-}" = "--check" ]; then MODE=check; shift; fi
REPO="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
PRE="$REPO/lib/preamble.h"
OUT="$REPO/src/preamble_fields.blz"

# One line per struct: NAME<TAB>opaque(0|1)<TAB>name:type:cname,name:type:cname,...
extract() {
    awk '
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
# Names that are structs, from the first pass, decide what a pointer points to.
function blitztype(c,    star, base) {
    # A qualifier is the whole word, found by the characters around it: `\<` and
    # `\>` are GNU awk only, and under mawk the qualifier stayed and the type did
    # not resolve (#231). The output depends on lib/preamble.h, not on the awk.
    c = " " c " "
    while (match(c, /[^A-Za-z0-9_](volatile|const)[^A-Za-z0-9_]/))
        c = substr(c, 1, RSTART) substr(c, RSTART + RLENGTH - 1)
    c = trim(c)
    star = 0
    while (c ~ /\*$/) { star++; sub(/[ \t]*\*$/, "", c) }
    c = trim(c)
    if (star == 0) {
        if (c == "int64_t" || c == "i64") return "i64"
        if (c == "int") return "i32"
        if (c == "uint64_t") return "u64"
        if (c == "uint32_t") return "u32"
        if (c == "bool" || c == "f64" || c == "string") return c
        return "?"
    }
    if (star == 1) {
        if (c == "unsigned char") return "u8*"
        if (c in known) return c "*"
    }
    return "?"
}
FNR == NR {
    if ($0 ~ /^} [A-Za-z][A-Za-z0-9_]*;/) { n = $2; sub(/;.*/, "", n); known[n] = 1 }
    next
}
/^typedef struct/ && $0 ~ /\{[ \t]*$/ { inside = 1; spec = ""; next }
inside && /^}/ {
    n = $2; sub(/;.*/, "", n)
    inside = 0
    if (n ~ /^_/) next
    printf "%s\t%d\t%s\n", n, ($0 ~ /blitz:opaque/) ? 1 : 0, spec
    next
}
inside {
    line = $0
    # `// blitz:hidden`: a field no Blitz code reads or names.
    if (line ~ /\/\/.*blitz:hidden/) next
    # `// blitz-name: <name>`: the name Blitz code reads the field by.
    bn = ""
    if (match(line, /\/\/.*blitz-name: [A-Za-z_][A-Za-z0-9_]*/)) {
        bn = substr(line, RSTART, RLENGTH); sub(/^.*blitz-name: /, "", bn)
    }
    sub(/\/\/.*/, "", line)
    line = trim(line)
    if (line == "" || line !~ /;$/) next
    sub(/;$/, "", line)
    if (line ~ /\(/) {
        # A function pointer: the name sits in `(*name)` / `(**name)`.
        nm = line; sub(/^[^(]*\(\**/, "", nm); sub(/\).*$/, "", nm)
        ty = "?"
    } else {
        nm = line; sub(/\[.*$/, "", nm); sub(/^.*[ \t*]/, "", nm)
        ty = line; sub(/[ \t*]*[A-Za-z0-9_]+(\[.*\])?$/, "", ty)
        # Keep the stars of the declarator with the type.
        stars = line; sub(/[A-Za-z0-9_]+(\[.*\])?$/, "", stars); sub(/^[^*]*/, "", stars); gsub(/[ \t]/, "", stars)
        ty = blitztype(ty stars)
        if (line ~ /\[/) ty = "?"
    }
    spec = spec (spec == "" ? "" : ",") (bn == "" ? nm : bn) ":" ty ":" nm
}
' "$PRE" "$PRE"
}

render() {
    local rows
    rows=$(extract)
    cat <<'HDR'
// GENERATED by tools/preamble_fields.sh — do not edit by hand; run the script.
//
// The fields of every struct lib/preamble.h defines (`typedef struct { … } NAME;`
// whose name is not a codegen internal), with the Blitz type of each — `?` for a
// C type with no Blitz spelling. The typechecker reads a preamble type's fields
// from here instead of a hand list, so `arena.nonexistent_field` is a Blitz
// diagnostic rather than a GCC error naming C the author never wrote.
// A struct marked `// blitz:opaque` in the preamble is a handle: outside std/
// none of its fields is the author's to read (E_OPAQUE_FIELD).
// `blz lint-preamble` fails when this file differs from the preamble.
//
// Defines: PreambleFields_names, PreambleFields_type_of, PreambleFields_result_names, PreambleFields_c_name, PreambleFields_is_opaque

@doc(
    purpose: "The field names of the runtime struct @field(t), comma-separated in declaration order, or \"\" when the preamble defines no such struct."
    why: "Derived from lib/preamble.h by tools/preamble_fields.sh rather than recalled: a type's fields have one home, the typedef that gives them their layout. Asked once per member access, so the answer is a constant, not a string to parse."
)
pub fn PreambleFields_names(t: string) -> string
    match t
HDR
    while IFS=$'\t' read -r name opaque spec; do
        [ -z "$name" ] && continue
        case "$name" in Result_*) continue ;; esac
        printf '        case "%s" => return "%s"\n' "$name" "$(awk -v s="$spec" 'BEGIN { n = split(s, f, ","); o = ""; for (i = 1; i <= n; i++) { split(f[i], p, ":"); o = o (o == "" ? "" : ",") p[1] } print o }')"
    done <<< "$rows"
    cat <<'MID'
        case _ => return ""
    end
end

@doc(
    purpose: "The Blitz type of field @field(field) of the runtime struct @field(t) — `?` when its C type has no Blitz spelling — or \"\" when the preamble struct has no such field."
    why: "The same typedef the names come from (tools/preamble_fields.sh); `string.length` is `i64` because the typedef says `int64_t`."
)
pub fn PreambleFields_type_of(t: string, field: string) -> string
    match t
MID
    while IFS=$'\t' read -r name opaque spec; do
        [ -z "$name" ] && continue
        case "$name" in Result_*) continue ;; esac
        printf '        case "%s" =>\n            match field\n' "$name"
        awk -v s="$spec" 'BEGIN { n = split(s, f, ","); for (i = 1; i <= n; i++) { split(f[i], p, ":"); printf "                case \"%s\" => return \"%s\"\n", p[1], p[2] } }'
        printf '                case _ => return ""\n            end\n'
    done <<< "$rows"
    cat <<'MID'
        case _ => return ""
    end
end

@doc(
    purpose: "The field names every `Result_<T>` instance of the runtime declares, comma-separated."
    why: "The instances differ only in the type of `value`, which the typechecker reads off the Result's payload; the names are derived so the set cannot drift from the typedefs (tools/preamble_fields.sh fails when two instances disagree)."
)
MID
    printf 'pub fn PreambleFields_result_names() -> string\n    return "%s"\nend\n' "$(result_names "$rows")"
    cat <<'MID'

@doc(
    purpose: "The C name of field @field(field) (a Blitz name) of the runtime struct @field(t): @field(field) itself unless the preamble's field line says `// blitz-name: <field>` over another C name."
    why: "`s.length` is the field C names `tlen` (the count in the low bits of a word whose high bits carry the generation), so that hand-written C that reads `.length` without the mask does not compile. Derived from the same typedef as the names (tools/preamble_fields.sh), so a renamed field has one home."
)
pub fn PreambleFields_c_name(t: string, field: string) -> string
    match t
MID
    while IFS=$'\t' read -r name opaque spec; do
        [ -z "$name" ] && continue
        case "$name" in Result_*) continue ;; esac
        awk -v t="$name" -v s="$spec" 'BEGIN { n = split(s, f, ","); o = ""; for (i = 1; i <= n; i++) { split(f[i], p, ":"); if (p[1] != p[3]) o = o "                case \"" p[1] "\" => return \"" p[3] "\"\n" } if (o != "") printf "        case \"%s\" =>\n            match field\n%s                case _ => return field\n            end\n", t, o }'
    done <<< "$rows"
    cat <<'MID'
        case _ => return field
    end
end

@doc(
    purpose: "Is @field(t) a runtime handle whose fields are not the author's to read outside std/?"
    why: "Marked `// blitz:opaque` on the typedef in lib/preamble.h, so the policy and the layout share one source (tools/preamble_fields.sh)."
)
pub fn PreambleFields_is_opaque(t: string) -> bool
    match t
MID
    while IFS=$'\t' read -r name opaque spec; do
        [ "$opaque" = "1" ] && printf '        case "%s" => return true\n' "$name"
    done <<< "$rows"
    cat <<'END'
        case _ => return false
    end
end
END
}

# The one name set every Result_* typedef declares; empty when they disagree.
result_names() {
    awk -F'\t' '$1 ~ /^Result_/ {
        n = split($3, f, ","); s = ""
        for (i = 1; i <= n; i++) { split(f[i], p, ":"); s = s (s == "" ? "" : ",") p[1] }
        sets[s] = 1
    } END { c = 0; for (k in sets) { c++; v = k } if (c == 1) print v }' <<< "$1"
}

# Non-vacuity: an extraction that finds nothing must fail, not write an empty table.
rows=$(extract)
if [ -z "$(result_names "$rows")" ]; then
    echo "✗ tools/preamble_fields.sh: the Result_* typedefs of lib/preamble.h do not share one set of field names"
    exit 1
fi
for need in string Arena Result_i64; do
    if ! grep -q "^$need	" <<< "$rows"; then
        echo "✗ tools/preamble_fields.sh: found no struct '$need' in lib/preamble.h — the extraction broke"
        exit 1
    fi
done
if ! grep -q '^Arena	1	' <<< "$rows"; then
    echo "✗ tools/preamble_fields.sh: Arena is not marked '// blitz:opaque' in lib/preamble.h"
    exit 1
fi

if [ "$MODE" = check ]; then
    if [ ! -f "$OUT" ] || ! render | cmp -s - "$OUT"; then
        echo "✗ src/preamble_fields.blz differs from the struct typedefs in lib/preamble.h."
        echo "  Run tools/preamble_fields.sh and commit src/preamble_fields.blz."
        exit 1
    fi
    exit 0
fi
render > "$OUT"
echo "src/preamble_fields.blz: $(grep -c . <<< "$rows") structs"
