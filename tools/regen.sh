#!/usr/bin/env bash
#
# A CONFLICT IN A GENERATED FILE IS NOT A CONFLICT — the generator writes the
# merged file, and every guard still judges what it wrote.
#
# WHY. A generated file (tools/generated.tsv lists them) is a function of the
# tree, so a three-way TEXT merge of two of its versions means nothing: two
# pull requests that each moved the emission record's rows conflict on lines
# whose right value is neither side's, and the merge train removed the second
# one. Its session then merged master, reran the generator and spent another
# ~15-minute gate on a result no human judgement went into — six or seven
# times on 2026-11-23 alone. What the merge needs is not a choice between the
# sides; it is the generator, run on the merged tree.
#
# THE RULE. When BOTH sides of a merge changed a registered file, the file is
# the generator's to write on the merged tree (kinds `regen`, `surface`,
# `cenv`), or — for a declared budget, which is a statement and not a
# derivation — each side's change is applied to the other (`ratio`). A file
# only ONE side changed keeps that side's content and its own `blz check` gate,
# unchanged: the merge resolved it, so nothing is regenerated over it, and a
# pull request that forgot its own regeneration still fails as it always did.
# A conflict in any file the registry does not resolve is still a conflict.
#
# THE GUARDS STAY, compared against the side the batch was merged ONTO (master
# plus what the train already accepted), never against the regenerated file:
#   cert       src/cert.json is regenerated; `src_cert.sh --check` then compares
#              the FRESH certificate with origin/master's committed one, so a
#              decrease still needs its `Cert-decrease:` trailer in the history.
#   budget     tools/work_budget.txt is never regenerated. Wherever both sides
#              of a merge changed it it is ours x theirs / base — master's
#              committed ratio times the change each pull request declared — and
#              `work_budget.sh` measures the merged compiler against that, ±1%
#              both ways, as on any tree.
# WHAT BOTH SIDES HAD. A side's change is the one it made to the version both had
# (both_had). Where a commit reached both by two roads (a pull request that holds
# another's commits, merged after it) git has several merge bases, and that version
# is their own composition, not any one of them: read against the older, the change
# they share would be counted once for each side (#1827).
# "Both sides changed" includes both sides writing the same bytes: two changes
# that each move a row by one write the same file, and the merged tree moves it
# by two. Git merges that silently, so the set is read off the merges
# (`--pending`), not off the conflicts.
#   emission   tools/emission_record.tsv is regenerated and then held to a row
#              guard: every row whose C bytes or bodies differ from the base must
#              be a row some pull request of the batch changed itself, so a
#              change nobody declared fails even when the record is rewritten.
#              The train prints the rows that moved.
#   surface    the [baseline] block is merged three ways (both sides moving it
#              is a conflict); [current] is regenerated; `std_surface.sh
#              --check` still compares the baseline with origin/master's.
# `--self-test` shows each: the driver resolving a registered file and not a
# hand-written one, the budget composed and still failing outside its band
# both ways, the baseline conflict, and the row guard failing an undeclared row.
#
# ATTRIBUTION. A pull request that changed what a generator reads but forgot to
# commit the regenerated file is caught by that file's own gate — and, where
# another pull request of the same batch changed the same file so that it is
# regenerated, by its own generators: `--train` runs each head's generators on
# that head's tree and fails a head whose committed file is not what they
# write (attribute_heads), so no change lands inside another's regeneration.
#   unkept     tools/unkept_scan.tsv is the weekly scan's measurement, which
#              no merge can redo: its rows are composed, each from the side
#              whose free it is (compose_frees), and `unkept_scan.sh --check`
#              judges the result like any other table.
#
# SECURITY. The merge train runs this script, and the generators it calls, from
# the BASE branch (master), never from a pull request: the train pins
# tools/regen.sh and tools/generated.tsv before any pull request is merged,
# writes the merge attributes into $GIT_DIR/info/attributes from master's
# .gitattributes (so no tree in the batch can widen or narrow what is resolved),
# and `--train` runs every generator in a scratch worktree of the merged tree
# whose scripts (tools/**/*.sh|py|awk, bin/, blitz.sh) are master's.
#
# Usage:
#   tools/regen.sh                      resolve the generated files an unfinished
#                                       merge left unmerged, then regenerate every
#                                       registered file with a compiler built from
#                                       this tree (`blz regen`)
#   tools/regen.sh --merge-driver %O %A %B %P    the git merge driver (blz-generated)
#   tools/regen.sh --pending <onto> <tip>        the registered files both sides of a
#                                       merge in <onto>..<tip> changed: `<stage>TAB<path>`
#   tools/regen.sh --train --stage pre|post --base <ref> [--onto <ref> --heads "<sha>..."]
#                  [--manifest <file>] <path>...     the merge train's regeneration
#   tools/regen.sh --attributes         the .gitattributes block derived from the registry
#   tools/regen.sh --lint               .gitattributes and the registry agree; every
#                                       registered path exists and every command's script
#   tools/regen.sh --self-test
# Environment (local mode): BLITZC / BLITZ_REGEN_C name a converged compiler and its C,
# skipping the build.
set -euo pipefail

# HERE finds the registry pinned beside this script, and nothing else the train
# runs: a helper (tools/blzc.sh, tools/cflags.sh) is a tree's, named by that
# tree's root, because the train's copy of this script has none beside it.
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# Every scratch file and directory of a run lives under SCRATCH; the stage
# worktree of `--train` is also unregistered from the repository on the way out.
REGEN_ROOT='' REGEN_STAGE=''
SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/blz_regen.XXXXXX")
cleanup() {
    if [ -n "$REGEN_STAGE" ]; then git -C "$REGEN_ROOT" worktree remove --force "$REGEN_STAGE" 2>/dev/null || true; fi
    rm -rf "$SCRATCH"
}
trap cleanup EXIT
REGISTRY="${BLITZ_REGEN_REGISTRY:-$HERE/generated.tsv}"
BEGIN_MARK="# BEGIN generated files — tools/regen.sh --attributes (tools/generated.tsv)"
END_MARK="# END generated files"

red()   { printf '\033[31m%s\033[0m\n' "$*" >&2; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
note()  { printf '\033[36m%s\033[0m\n' "$*"; }

# ── The registry ─────────────────────────────────────────────────────────────
# REG_PATH[i] REG_KIND[i] REG_STAGE[i] REG_GUARD[i] REG_CMD[i]
REG_PATH=(); REG_KIND=(); REG_STAGE=(); REG_GUARD=(); REG_CMD=()
load_registry() {
    local line p k s g c
    [ "${#REG_PATH[@]}" -eq 0 ] || return 0
    [ -f "$REGISTRY" ] || { red "✗ no registry at $REGISTRY"; exit 1; }
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|'#'*) continue ;; esac
        IFS=$'\t' read -r p k s g c <<< "$line"
        REG_PATH+=("$p"); REG_KIND+=("$k"); REG_STAGE+=("$s"); REG_GUARD+=("$g"); REG_CMD+=("$c")
    done < "$REGISTRY"
}

# A registry glob as an anchored regex: `*` matches within one path segment.
glob_re() {
    local g=$1 out='' ch i
    for ((i = 0; i < ${#g}; i++)); do
        ch=${g:i:1}
        case "$ch" in
            '*') out+='[^/]*' ;;
            '.'|'+'|'('|')'|'['|']'|'{'|'}'|'^'|'$'|'|'|'\'|'?') out+="\\$ch" ;;
            *) out+="$ch" ;;
        esac
    done
    printf '^%s$' "$out"
}

# The index of the registry row a path belongs to; 1 when none.
row_of() {
    local p=$1 i re
    for i in "${!REG_PATH[@]}"; do
        re=$(glob_re "${REG_PATH[$i]}")
        if [[ $p =~ $re ]]; then echo "$i"; return 0; fi
    done
    return 1
}

resolvable() { case "${REG_KIND[$1]}" in regen|surface|cenv|ratio|counts|pins|frees|debts) return 0 ;; esac; return 1; }
# A declaration: never regenerated, composed from each side's declared change.
# `frees` is a measurement no merge can redo (the dangling-pointer scan's
# table), composed the same way: row by row, from the side whose row it is.
declared() { case "${REG_KIND[$1]}" in ratio|counts|pins|frees) return 0 ;; esac; return 1; }
regenerated() { case "${REG_KIND[$1]}" in regen|surface|cenv) return 0 ;; esac; return 1; }
# Rewritten after a merge: by its generator, or (a declaration) recomposed from the merges.
rewritten() { regenerated "$1" || declared "$1"; }

# ── Resolution: ours=$2 (rewritten in place), base=$1, theirs=$3 ──────────────
value_of() { awk '!/^#/ && NF { print; exit }' "$1"; }

# Write <value> as the budget in <file>, keeping its comments, saying how it was composed.
write_ratio() {  # <file> <value> <how>
    {
        grep '^#' "$1" | grep -v '^# Composed by a merge\|^# Set from' || true
        echo "# Composed by a merge: $3 — each side's change, applied to the other (tools/regen.sh)."
        echo "$2"
    } > "$1.compose"
    mv "$1.compose" "$1"
}

# Counts (`N name`, sorted by name: the budget's per function, a gate's pinned
# numbers of cases): each side's change added to the other — ours + theirs -
# base, per name.
compose_counts() {  # <base> <ours, rewritten> <theirs>
    awk 'FILENAME == ARGV[1] { o[$2] = $1; next }
         FILENAME == ARGV[2] { a[$2] = $1; k[$2] = 1; next }
         { b[$2] = $1; k[$2] = 1 }
         END { for (n in o) k[n] = 1
               for (n in k) { v = a[n] + b[n] - o[n]; if (v > 0) print v, n } }' "$1" "$2" "$3" \
        | sort -k2 > "$2.counts"
    mv "$2.counts" "$2"
}

# Apply to <cur> the change <theirs> made to <base>, by kind: a declaration
# (ratio|counts|pins|frees), a table's projected rows (rows:K:C), a JSON
# document's facts (facts), or text.
# The commits, where the caller has them, are the trees the three versions are
# of: the merge bases (one word each), the side <cur> is of, the side <theirs> is of.
apply_declared() {  # <kind> <base> <cur, rewritten> <theirs> [<base commits> <cur commit> <theirs commit>]
    case "$1" in
        ratio)  compose_ratio "$2" "$3" "$4" ;;
        counts|pins) compose_counts "$2" "$3" "$4" ;;
        frees)  compose_frees "$2" "$3" "$4" "${5:-}" "${6:-}" "${7:-}" ;;
        rows:*|facts) compose_rows "$3" "$2" "$4" > "$3.rows" && mv "$3.rows" "$3" ;;
        text)   git merge-file -q "$3" "$2" "$4" 2>/dev/null ;;
        *)      return 1 ;;
    esac
}

# <path> as <commit> has it, in <out>: a table's rows projected on the key and the guard's
# columns, a JSON document's facts, any other kind as it is. 1 when that commit has no such
# file, or one that is no JSON.
version_of() {  # <kind> <path> <commit> <out>
    git show "$3:$2" > "$4" 2>/dev/null || return 1
    case "$1" in
        rows:*) local k c; IFS=: read -r _ k c <<< "$1"
                project_rows "$k" "$c" "$4" > "$4.p"; mv "$4.p" "$4" ;;
        facts)  json_facts "$4" > "$4.p" || return 1; mv "$4.p" "$4" ;;
    esac
}

# Do two versions say the same? A budget says its value; its comments tell how it was reached.
same_version() {  # <kind> <file> <file>
    if [ "$1" = ratio ]; then [ "$(value_of "$2")" = "$(value_of "$3")" ]; else cmp -s "$2" "$3"; fi
}

# The version of <path> that <commit> and a merge of the others both had, in <out>.
# One merge base has it. Several (a commit that reached both sides by two roads, #1827)
# are each a part of what both had: it is their composition, each base's change applied
# to the others', over what those bases both had in turn — as git makes one ancestor of
# them for a text. 1 when no base has the file; 2 when the bases do not compose.
both_had() {  # <kind> <path> <out> <commit> <commit>...
    local kind=$1 p=$2 out=$3 b bases rc t
    local -a seen=()
    shift 3
    bases=$(git merge-base --all "$@") || return 1
    t=$(mktemp -d "$SCRATCH/b.XXXXXX")
    for b in $bases; do
        if [ "${#seen[@]}" -eq 0 ]; then
            if version_of "$kind" "$p" "$b" "$out"; then seen=("$b"); fi
            continue
        fi
        version_of "$kind" "$p" "$b" "$t/b" || continue
        if ! same_version "$kind" "$out" "$t/b"; then
            rc=0; both_had "$kind" "$p" "$t/o" "$b" "${seen[@]}" || rc=$?
            if [ "$rc" != 0 ] || ! apply_declared "$kind" "$t/o" "$out" "$t/b" \
                "$(git merge-base --all "$b" "${seen[@]}")" "${seen[${#seen[@]}-1]}" "$b"; then rm -rf "$t"; return 2; fi
        fi
        seen+=("$b")
    done
    rm -rf "$t"
    [ "${#seen[@]}" -gt 0 ]
}

# tools/unkept_scan.tsv — a row per `unkept` free, keyed by its file, its
# function, the free as written and which of that function's frees with that
# text it is (columns 1-4); its value is what the scan read at that free. No
# merge can rescan, so the rows are composed: a key only one side changed is
# that side's (a free it added, removed or rescanned); a key both changed the
# same way is either's. A key both changed differently is the row of the side
# whose FREE it is — the side that changed the function the free is in: a free
# inserted above another with the same text takes the other's key, so the row
# of an unchanged function's key, rescanned, would credit the new free with the
# old one's runs, and a word nobody checked would pass. Where both sides
# changed that function, it is a real conflict; where neither did, both rows
# read the same free and the one that found more kept words wins, then the one
# that saw it run more often — a composition never hides a finding. Without the
# commits (no tree to read the functions from) such a key is a conflict.
#
# The function <fn> of <file> in <commit>, from its header to its closing `end`
# (the whole file for "(top level)"), as tools/unkept_scan.sh names functions.
fn_text() {  # <commit> <file> <fn>
    local src
    src=$(git show "$1:$2" 2>/dev/null) || { echo "<no such file>"; return 0; }
    if [ "$3" = "(top level)" ]; then printf '%s\n' "$src"; return 0; fi
    awk -v want="$3" '
        function fname(l) { sub(/^(pub +)?(generic +)?fn +/, "", l); match(l, /^[A-Za-z_][A-Za-z_0-9]*/); return substr(l, 1, RLENGTH) }
        function tname(l) { match(l, /^test +"([^"\\]|\\.)*"/); l = substr(l, RSTART, RLENGTH); sub(/^test +/, "", l); return l }
        !on && (($0 ~ /^(pub +)?(generic +)?fn +/ && fname($0) == want) || ($0 ~ /^test +"/ && tname($0) == want)) { on = 1 }
        on { print }
        on && /^end/ { exit }' <<< "$src"
}
# Is the function as it was at a merge base? (Of several, the one that has it so.)
fn_as_before() {  # <base commits> <commit> <file> <fn>
    local b now; now=$(fn_text "$2" "$3" "$4")
    for b in $1; do [ "$(fn_text "$b" "$3" "$4")" != "$now" ] || return 0; done
    return 1
}
compose_frees() {  # <base> <ours, rewritten> <theirs> [<base commits> <ours commit> <theirs commit>]
    local o=$1 a=$2 b=$3 mb=${4:-} oc=${5:-} tc=${6:-} t f fn ours theirs owner
    t=$(mktemp -d "$SCRATCH/f.XXXXXX")
    # The functions with a key both sides changed differently.
    awk -F '\t' '
        /^#/ || NF < 4 { next }
        { k = $1 SUBSEP $2 SUBSEP $3 SUBSEP $4; v = $5 "\t" $6 }
        FILENAME == ARGV[1] { o[k] = v; next }
        FILENAME == ARGV[2] { a[k] = v; ka[k] = 1; next }
        { b[k] = v; ka[k] = 1 }
        END { for (k in o) ka[k] = 1
              for (k in ka) {
                  inO = k in o; inA = k in a; inB = k in b
                  if ((inB == inO && (!inB || b[k] == o[k])) || (inA == inO && (!inA || a[k] == o[k]))) continue
                  if (inA == inB && (!inA || a[k] == b[k])) continue
                  split(k, p, SUBSEP); print p[1] "\t" p[2] } }' "$o" "$a" "$b" | sort -u > "$t/both"
    : > "$t/owners"
    while IFS=$'\t' read -r f fn; do
        [ -n "$f" ] || continue
        if [ -z "$mb" ] || [ -z "$oc" ] || [ -z "$tc" ]; then owner=unknown
        else
            ours=0; theirs=0
            fn_as_before "$mb" "$oc" "$f" "$fn" || ours=1
            fn_as_before "$mb" "$tc" "$f" "$fn" || theirs=1
            case "$ours$theirs" in 10) owner=ours ;; 01) owner=theirs ;; 00) owner=same ;; *) owner=both ;; esac
        fi
        printf '%s\t%s\t%s\n' "$f" "$fn" "$owner" >> "$t/owners"
    done < "$t/both"
    if ! awk -F '\t' -v OFS='\t' '
        FILENAME == ARGV[1] { own[$1 SUBSEP $2] = $3; next }
        /^#/ { if (FILENAME == ARGV[3]) head = head $0 "\n"; next }
        NF < 4 { next }
        { k = $1 SUBSEP $2 SUBSEP $3 SUBSEP $4; v = $5 "\t" $6 }
        FILENAME == ARGV[2] { o[k] = v; ka[k] = 1; next }
        FILENAME == ARGV[3] { a[k] = v; ka[k] = 1; ord[++n] = k; next }
        { b[k] = v; if (!(k in ka)) { ord[++n] = k }; ka[k] = 1 }
        END {
            printf "%s", head
            for (i = 1; i <= n; i++) {
                k = ord[i]; inO = k in o; inA = k in a; inB = k in b; split(k, p, SUBSEP)
                if (inB == inO && (!inB || b[k] == o[k])) { if (inA) print p[1], p[2], p[3], p[4], a[k]; continue }
                if (inA == inO && (!inA || a[k] == o[k])) { if (inB) print p[1], p[2], p[3], p[4], b[k]; continue }
                if (inA == inB && (!inA || a[k] == b[k])) { if (inA) print p[1], p[2], p[3], p[4], a[k]; continue }
                w = own[p[1] SUBSEP p[2]]
                if (w == "ours") { if (inA) print p[1], p[2], p[3], p[4], a[k]; continue }
                if (w == "theirs") { if (inB) print p[1], p[2], p[3], p[4], b[k]; continue }
                if (w == "same" && inA && inB) {
                    split(a[k], x, "\t"); split(b[k], y, "\t")
                    pick = (y[2] + 0 > x[2] + 0 || (y[2] + 0 == x[2] + 0 && y[1] + 0 > x[1] + 0)) ? b[k] : a[k]
                    print p[1], p[2], p[3], p[4], pick; continue }
                printf "tools/regen.sh: %s, %s: both sides changed the row of %s (%s)\n", p[1], p[2], p[4], (w == "both" ? "both changed the function" : "no trees to tell whose free it is") > "/dev/stderr"
                bad = 1
            }
            exit bad }' "$t/owners" "$o" "$a" "$b" > "$t/out"; then
        rm -rf "$t"; return 1
    fi
    # The rows in the scan's order: by file, function and which free.
    { grep '^#' "$t/out" || true; grep -v '^#' "$t/out" | sort -s -t $'\t' -k1,1 -k2,2 -k3,3n || true; } > "$a.frees"
    mv "$a.frees" "$a"
    rm -rf "$t"
}

# A declaration composed over the merges of <onto>..<tip>, in order, into <out>:
# each merge applies the change its second parent made to what both had —
# whether or not the text merge saw a conflict (two pull requests that each
# declare +1% write the same file, and the merged tree declares +2%).
compose_chain_file() {  # <kind> <path> <onto> <tip> <out>
    local kind=$1 p=$2 m t rc
    t=$(mktemp -d "$SCRATCH/t.XXXXXX")
    git show "$3:$p" > "$5" 2>/dev/null || { rm -rf "$t"; return 1; }
    for m in $(git rev-list --first-parent --merges --reverse "$3..$4"); do
        git show "$m^2:$p" > "$t/b" 2>/dev/null || continue
        rc=0; both_had "$kind" "$p" "$t/o" "$m^1" "$m^2" || rc=$?
        case "$rc" in 0) ;; 1) continue ;; *) rm -rf "$t"; return 1 ;; esac
        same_version "$kind" "$t/o" "$t/b" && continue
        apply_declared "$kind" "$t/o" "$5" "$t/b" "$(git merge-base --all "$m^1" "$m^2")" "$m^1" "$m^2" || { rm -rf "$t"; return 1; }
    done
    rm -rf "$t"
}

compose_chain() {  # <path> <onto> <tip> — the composed budget on stdout
    local f; f=$(mktemp "$SCRATCH/f.XXXXXX")
    compose_chain_file ratio "$1" "$2" "$3" "$f" || { rm -f "$f"; return 1; }
    value_of "$f"; rm -f "$f"
}

# A declared budget: each side's change applied to the other.
compose_ratio() {
    local o a b v
    o=$(value_of "$1"); a=$(value_of "$2"); b=$(value_of "$3")
    v=$(awk -v o="$o" -v a="$a" -v b="$b" 'BEGIN {
            if (o !~ /^[0-9.]+$/ || a !~ /^[0-9.]+$/ || b !~ /^[0-9.]+$/ || o + 0 == 0) exit 1
            printf "%.4f", a * b / o }') || return 1
    write_ratio "$2" "$v" "$a (ours) x $b (theirs) / $o (what both had)"
}

baseline_block() { awk '/^\[current\]/ { exit } f || /^baseline / { f = 1; print }' "$1"; }

# std/surface.txt: the hand-frozen baseline is merged three ways; [current] is
# left to the generator.
merge_surface() {
    local o a b chosen
    o=$(baseline_block "$1"); a=$(baseline_block "$2"); b=$(baseline_block "$3")
    if [ "$b" = "$o" ] || [ "$b" = "$a" ]; then chosen=$a
    elif [ "$a" = "$o" ]; then chosen=$b
    else return 1
    fi
    {
        awk '/^baseline / { exit } { print }' "$2"
        printf '%s\n' "$chosen"
        awk '/^\[current\]/ { f = 1 } f { print }' "$2"
    } > "$2.surface"
    mv "$2.surface" "$2"
}

# src/c_env.blz: the set only grows, so the merge holds the names of both sides.
CENV_RE='^        case "[A-Za-z0-9_]+" => return C_ENV_(REWRITES|FILE_SCOPE)$'
merge_cenv() {
    local extra
    extra=$(grep -E "$CENV_RE" "$3" | grep -vxF -f <(grep -E "$CENV_RE" "$2") || true)
    [ -n "$extra" ] || return 0
    EXTRA="$extra" RE="$CENV_RE" awk '
        FNR == NR { if ($0 ~ ENVIRON["RE"]) last = FNR; next }
        { print; if (FNR == last) print ENVIRON["EXTRA"] }' "$2" "$2" > "$2.cenv"
    mv "$2.cenv" "$2"
}

# docs/ai/ROADMAP.md: hand-written, but its "## Open debts" section is a SET of
# entries keyed by slug — "- `DEBT(<slug>)` …" and the lines that continue it —
# and a line merge of a set has no right answer. Two sides that each touch
# a neighbouring entry (one closes `a`, the other inserts `c` beside it)
# conflict on overlapping lines, and the file's old `merge=union` resolved
# that conflict by keeping both sides — `a` included, with no conflict: a debt
# the code no longer has, reported open (#835; five pull requests on
# 2026-11-24). So the section merges by slug: an entry either side deleted
# stays deleted, an entry either side added stays, an entry one side edited
# takes the edit, and both sides writing one entry differently is a real
# conflict, marked at that entry alone — whatever the neighbouring lines did.
# Everything outside the entries, the intro under the heading included, still
# merges by union. Order: ours, with each entry only theirs has placed after
# the nearest entry before it there that ours has, else before the nearest
# one after it, else last.
#
# The file split around the section's entries: <file>.head (through the last
# line before the first entry, with one marker line standing for the entries)
# and <file>.ent (the entries). 1 when the file has no such section.
DEBTS_HEADING='## Open debts'
split_debts() {  # <file> <out-prefix>
    # An entry runs to the next entry or the next heading, blank lines and
    # all (an entry may hold paragraphs and a code block); the blank lines
    # before that heading are the text's, not the last entry's.
    awk -v h="$DEBTS_HEADING" -v o="$2" '
        BEGIN { st = 0; mark = "@@BLZ-OPEN-DEBT-ENTRIES@@"; nb = 0 }
        function flush(   i, last) {
            last = nb
            while (last > 0 && buf[last] == "") last--
            for (i = 1; i <= last; i++) print buf[i] > (o ".ent")
            print mark > (o ".head")
            for (i = last + 1; i <= nb; i++) print buf[i] > (o ".head")
            nb = 0
        }
        st == 0 { print > (o ".head"); if ($0 == h) st = 1; next }
        st == 1 && /^- `DEBT\(/ { st = 2 }
        st == 1 && /^## / { st = 3 }
        st == 1 { print > (o ".head"); next }
        st == 2 && /^## / { flush(); st = 3; print > (o ".head"); next }
        st == 2 { buf[++nb] = $0; next }
        { print > (o ".head") }
        END { if (st == 2) flush(); if (st < 2) exit 1 }' "$1" || return 1
    [ -f "$2.ent" ] || : > "$2.ent"
}
merge_debts() {  # <base> <ours, rewritten> <theirs>; 1 = a conflict, marked in ours
    local t rc=0; t=$(mktemp -d "$SCRATCH/d.XXXXXX")
    # Without the section the file merges as it always did: by union.
    if ! split_debts "$1" "$t/o" || ! split_debts "$2" "$t/a" || ! split_debts "$3" "$t/b"; then
        rm -rf "$t"; git merge-file --union "$2" "$1" "$3" >/dev/null 2>&1; return 0
    fi
    # The rest of the file by union, as before: two lines added at one place both land.
    git merge-file --union -q -p "$t/a.head" "$t/o.head" "$t/b.head" > "$t/head" 2>/dev/null || true
    # The entries, by slug: one record per entry, its lines joined by \001.
    if ! awk '
        # Both sides wrote the entry, differently: a conflict, marked at the entry alone.
        function clash(k, how,   v) {
            printf "tools/regen.sh: docs/ai/ROADMAP.md: both sides %s the entry DEBT(%s), differently\n", how, k > "/dev/stderr"
            v = "<<<<<<< ours\001" txt["a", k] "\001=======\001" txt["b", k] "\001>>>>>>> theirs"
            gsub("\001", "\n", v); print v; bad = 1
        }
        function slug(l,   s) { s = l; sub(/^- `DEBT\(/, "", s); sub(/\).*/, "", s); return s }
        function load(f, which,   line, k, n) {
            k = ""; n = 0
            while ((getline line < f) > 0) {
                if (line ~ /^- `DEBT\(/) { k = slug(line); n++; ord[which, n] = k; txt[which, k] = line; has[which, k] = 1; continue }
                if (k != "") txt[which, k] = txt[which, k] "\001" line
            }
            cnt[which] = n
        }
        BEGIN {
            load(ARGV[1], "o"); load(ARGV[2], "a"); load(ARGV[3], "b")
            n = 0
            for (i = 1; i <= cnt["a"]; i++) out[++n] = ord["a", i]
            # Theirs-only entries, placed after their predecessor in theirs.
            for (i = 1; i <= cnt["b"]; i++) {
                k = ord["b", i]
                if (has["a", k] || has["o", k]) continue
                # After the nearest entry before it in theirs that ours has; else before
                # the nearest one after it; else last.
                at = -1
                for (m = i - 1; m >= 1 && at < 0; m--) for (j = 1; j <= n; j++) if (out[j] == ord["b", m]) at = j
                for (m = i + 1; m <= cnt["b"] && at < 0; m++) for (j = 1; j <= n; j++) if (out[j] == ord["b", m]) at = j - 1
                if (at < 0) at = n
                for (j = n; j > at; j--) out[j + 1] = out[j]
                out[at + 1] = k; n++
            }
            for (j = 1; j <= n; j++) {
                k = out[j]
                inO = has["o", k]; inA = has["a", k]; inB = has["b", k]
                # Either side deleted it: it stays deleted.
                if (inO && (!inA || !inB)) continue
                if (inO) {
                    if (txt["b", k] == txt["o", k]) v = txt["a", k]
                    else if (txt["a", k] == txt["o", k]) v = txt["b", k]
                    else if (txt["a", k] == txt["b", k]) v = txt["a", k]
                    else { clash(k, "changed"); continue }
                } else if (inA && inB) {
                    if (txt["b", k] != txt["a", k]) { clash(k, "added"); continue }
                    v = txt["a", k]
                } else if (inA) v = txt["a", k]
                else v = txt["b", k]
                gsub("\001", "\n", v); print v
            }
            # An entry ours deleted is not in the order ours gives, so it never comes back.
            exit bad
        }' "$t/o.ent" "$t/a.ent" "$t/b.ent" > "$t/ent"; then rc=1; fi
    awk -v ef="$t/ent" '$0 == "@@BLZ-OPEN-DEBT-ENTRIES@@" { while ((getline l < ef) > 0) print l; next } { print }' "$t/head" > "$2.debts"
    mv "$2.debts" "$2"
    rm -rf "$t"
    return "$rc"
}

# Resolve base/ours/theirs for registry row <i>. 0 = resolved (ours holds the
# result), 1 = a real conflict (ours holds conflict markers).
resolve() {
    local i=$1 o=$2 a=$3 b=$4 tmp
    case "${REG_KIND[$i]}" in
        regen)
            # Either side will do: the generator rewrites it. A clean text merge
            # is kept for a reader who looks before regenerating.
            tmp=$(mktemp "$SCRATCH/m.XXXXXX")
            if git merge-file -q -p "$a" "$o" "$b" > "$tmp" 2>/dev/null; then cp "$tmp" "$a"; fi
            rm -f "$tmp"; return 0 ;;
        surface) merge_surface "$o" "$a" "$b" && return 0 ;;
        cenv)    merge_cenv "$o" "$a" "$b"; return 0 ;;
        debts)   merge_debts "$o" "$a" "$b"; return $? ;;
        ratio)   compose_ratio "$o" "$a" "$b" && return 0 ;;
        counts|pins) compose_counts "$o" "$a" "$b"; return 0 ;;
        frees)   local mc; mc=$(merge_commits) || mc=''
                 # shellcheck disable=SC2086  # two commits, or none
                 compose_frees "$o" "$a" "$b" "${mc:+$(git merge-base --all $mc)}" $mc && return 0 ;;
    esac
    git merge-file "$a" "$o" "$b" >/dev/null 2>&1 && return 0
    return 1
}

# The commits of the merge in progress — "<ours> <theirs>" — for a
# resolution that reads the trees: ours is HEAD; theirs is MERGE_HEAD once a
# merge has stopped, and while git runs a merge driver, the one commit git names
# in a GITHEAD_<sha> variable (it labels each head it merges so). Fails when
# theirs cannot be told.
merge_commits() {
    local ours theirs v
    ours=$(git rev-parse -q --verify HEAD 2>/dev/null) || return 1
    theirs=$(git rev-parse -q --verify MERGE_HEAD 2>/dev/null) || theirs=''
    if [ -z "$theirs" ]; then
        v=$(env | sed -n 's/^GITHEAD_\([0-9a-f]\{40,64\}\)=.*/\1/p')
        [ "$(printf '%s' "$v" | grep -c .)" = 1 ] || return 1
        theirs=$v
    fi
    printf '%s %s\n' "$ours" "$theirs"
}

cmd_merge_driver() {
    local o=$1 a=$2 b=$3 p=$4 i
    load_registry
    # A path the registry does not resolve merges as text would: a tree cannot
    # widen the set by giving another file the attribute.
    if ! i=$(row_of "$p") || ! resolvable "$i"; then
        git merge-file "$a" "$o" "$b" >/dev/null 2>&1; exit $?
    fi
    if resolve "$i" "$o" "$a" "$b"; then exit 0; fi
    # The debts merge marked the one entry both sides wrote; every other kind leaves text markers.
    [ "${REG_KIND[$i]}" = debts ] || git merge-file "$a" "$o" "$b" >/dev/null 2>&1 || true
    echo "tools/regen.sh: $p — both sides changed what no generator rewrites (its [baseline], or an unreadable budget): a real conflict" >&2
    exit 1
}

# ── Which files a set of merges left to the generators ───────────────────────
cmd_pending() {
    local onto=$1 tip=$2 m p1 p2 mb p i b0 b1 b2
    load_registry
    for m in $(git rev-list --first-parent --merges "$onto..$tip"); do
        p1=$(git rev-parse "$m^1"); p2=$(git rev-parse "$m^2")
        # Changed since any of the merge bases, where there are several: a file that waits
        # here for nothing is written as it was.
        for mb in $(git merge-base --all "$p1" "$p2"); do while IFS= read -r p; do
            [ -n "$p" ] || continue
            i=$(row_of "$p") || continue
            rewritten "$i" || continue
            b0=$(git rev-parse -q --verify "$mb:$p" 2>/dev/null || echo -)
            b1=$(git rev-parse -q --verify "$p1:$p" 2>/dev/null || echo -)
            b2=$(git rev-parse -q --verify "$p2:$p" 2>/dev/null || echo -)
            # Both sides changed it — even to the same bytes: two changes that
            # each move a row by one write the same file, and the merged tree
            # moves it by two.
            if [ "$b1" != "$b0" ] && [ "$b2" != "$b0" ]; then printf '%s\t%s\n' "${REG_STAGE[$i]}" "$p"; fi
        done < <(comm -12 <(git diff --name-only "$mb" "$p1" | sort) <(git diff --name-only "$mb" "$p2" | sort)); done
    done | sort -u
}

# ── The row guard ────────────────────────────────────────────────────────────
# Keys (column K) whose columns C differ between two versions of a table, or
# that are in one only. Comment lines are not rows.
changed_keys() {  # <K> <C> <old> <new>
    awk -F '\t' -v k="$1" -v c="$2" '
        function proj(   n, lo, hi, j, s) {
            n = split(c, r, "-"); lo = r[1]; hi = (n > 1 ? r[2] : r[1]); s = ""
            for (j = lo; j <= hi; j++) s = s "\t" $j
            return s }
        /^#/ || NF == 0 { next }
        FNR == NR { old[$k] = proj(); next }
        { seen[$k] = 1; if (!($k in old) || old[$k] != proj()) print $k }
        END { for (x in old) if (!(x in seen)) print x }' "$3" "$4" | sort -u
}

blob_or_empty() { git show "$1" 2>/dev/null || true; }

guard_rows() {  # <path> <guard> <onto> <head>...
    local p=$1 g=$2 onto=$3 k c h undeclared rc cols
    shift 3
    IFS=: read -r _ k c <<< "$g"
    local t; t=$(mktemp -d "$SCRATCH/t.XXXXXX")
    blob_or_empty "$onto:$p" > "$t/onto"
    : > "$t/declared"
    # (Projected, a row is its key and the guard's columns.)
    cols="2-$(( ${c#*-} - ${c%-*} + 2 ))"
    for h in "$@"; do
        git merge-base "$onto" "$h" >/dev/null 2>&1 || continue
        rc=0; both_had "$g" "$p" "$t/mb" "$onto" "$h" || rc=$?
        # Bases that do not compose say nothing of what the head changed: it declares no row.
        case "$rc" in 0) ;; 1) : > "$t/mb" ;; *) continue ;; esac
        version_of "$g" "$p" "$h" "$t/head" || : > "$t/head"
        changed_keys 1 "$cols" "$t/mb" "$t/head" >> "$t/declared"
    done
    sort -u -o "$t/declared" "$t/declared"
    changed_keys "$k" "$c" "$t/onto" "$p" > "$t/changed"
    undeclared=$(comm -23 "$t/changed" "$t/declared")
    if [ -n "$undeclared" ]; then
        red "✗ $p, regenerated on the merged tree, moves rows that no pull request of the batch changed:"
        printf '    %s\n' $undeclared >&2
        red "  A change of what these programs emit was not committed with the change that makes it:"
        red "  that pull request must run the generator and commit the file (tools/generated.tsv names it)."
        rm -rf "$t"; return 1
    fi
    note "  $p: $(wc -l < "$t/changed" | tr -d ' ') row(s) moved, each one a pull request of the batch changed"
    rm -rf "$t"
}

# What a regenerated file changed against the base, for the gate log.
show_change() {  # <path> <onto>
    local p=$1 onto=$2 n
    n=$(git diff --no-index --numstat <(blob_or_empty "$onto:$p") "$p" 2>/dev/null | awk '{print "+" $1 " -" $2}' || true)
    note "  regenerated $p (${n:-unchanged} lines against $onto)"
    git diff --no-index -U0 <(blob_or_empty "$onto:$p") "$p" 2>/dev/null | grep '^[-+][^-+]' | head -n 20 | sed 's/^/      /' || true
}

# ── Running the generators ───────────────────────────────────────────────────
# Run the commands of the given paths, grouped by registry row, from <root>.
run_generators() {  # <root> <blitzc> <blitz-c> <path>...
    local root=$1 bc=$2 csrc=$3 i p
    shift 3
    local -A group=()
    for p in "$@"; do
        i=$(row_of "$p") || { red "✗ $p is not a registered generated file"; return 1; }
        regenerated "$i" || continue
        group[$i]+="$p"$'\n'
    done
    for i in $(printf '%s\n' "${!group[@]}" | sort -n); do
        local -a paths=()
        mapfile -t paths < <(printf '%s' "${group[$i]}")
        local t0 log; t0=$(date +%s); log=$(mktemp "$SCRATCH/log.XXXXXX")
        if ! (cd "$root" && BLITZC="$bc" BLITZ_REGEN_C="$csrc" BLITZ_HOME="$root" bash -c "${REG_CMD[$i]}" regen "${paths[@]}") > "$log" 2>&1; then
            red "✗ regenerating ${paths[*]} failed: ${REG_CMD[$i]}"
            tail -n 40 "$log" >&2; rm -f "$log"
            return 1
        fi
        rm -f "$log"
        note "  ${REG_PATH[$i]}: ${REG_CMD[$i]%% *} ($(( $(date +%s) - t0 )) s)"
    done
}

# ── Attribution: each head's file is its own generators' ───────────────────
# A file the batch regenerates holds every head's change to what its generator
# reads, so the merged file cannot say whose a row is: a head that changed what
# a generator reads and did not commit the file would land inside another
# head's regeneration. Each head is held to it on its own tree instead: its
# generators run there (its own scripts and its own compiler, as its own
# `blz check` would run them — the train passes no token to this stage), and
# its committed file must be what they write. A head that fails is named, and
# the batch is red: the bisection then lands every other head, and this one
# fails on its own, where nothing regenerates its file.
#
# THE FAST PATH (composed_matches): the heads' committed versions of a file,
# composed over the base the batch was merged onto, are what the batch would
# hold had no head left anything out; when the regenerated file is that, every
# change in it is a head's own, and no head is built. The composition is the
# file's own: a row-keyed table (one with a `rows:K:C` guard) per row — each
# head's change to a numeric column added, as the budget's profile composes;
# any other column the one head that changed it — and judged on the guard's
# columns; any other file is each head's change applied in turn as text. A
# head that left a change out is NOT findable from the rows (its rows are the
# ones that did not move), so a mismatch sends every head through, for that
# file alone.
#
# A JSON document (guard `facts`) composes by its facts, not its text
# (json_facts). The certificate holds the line of each clause, so two heads
# that each add a line above one clause write one line of text two ways: as
# text that is a conflict, and every batch with two such heads built every
# head's compiler, some 140 s each. As a fact the line is a number, and each
# head's change to it adds. Nothing is left out of what is compared: the facts
# are the whole document but for the order of its elements, which has a rule of
# its own (order_composed), so a document that differs in any way from what the
# heads committed still sends every head through.
#
# A post-stage file needs the head's compiler: compiled from the head's src/ by
# the compiler the batch's gate built (which accepts every head's source, each
# being part of it), and linked as `blz regen` links one (build_compiler).
# A table's rows as "<key>TAB<the guard's columns>", comments and blanks left out.
project_rows() {  # <K> <C> <file>
    awk -F '\t' -v k="$1" -v c="$2" -v OFS='\t' '
        BEGIN { n = split(c, r, "-"); lo = r[1]; hi = (n > 1 ? r[2] : r[1]) }
        /^#/ || NF == 0 { next }
        { s = $k; for (j = lo; j <= hi; j++) s = s OFS $j; print s }' "$3"
}
# A JSON document as rows "<key>TAB<value>", one per fact, in its own order. A
# scalar is keyed by its path. An element of an array has no name, and its index
# moves with every element before it, so it is keyed by what it says with each
# number taken out, and by which of the elements that say so it is; each number
# in it is a row of its own. Two documents have the same rows in the same order
# only when they are the same document. Fails on what is no JSON.
json_facts() {  # <file>
    jq -r '
        def facts($p):
            if type == "object" and length > 0 then to_entries[] | .key as $k | .value | facts($p + [$k])
            elif type == "array" and length > 0 then
                foreach .[] as $e ({n: {}};
                    ($e | walk(if type == "number" then null else . end) | tojson) as $id
                    | .n[$id] += 1 | .id = $id | .e = $e;
                    . as $s | ($p + [$s.id, $s.n[$s.id]]) as $q
                    | [$q, "-"], ($s.e | paths(type == "number") as $at | [$q + $at, getpath($at)]))
            else [$p, .] end;
        facts([]) | [(.[0] | tojson), (.[1] | tojson)] | join("\t")' "$1"
}

# Is the order of <regen>'s rows the one the base and the heads give it? Two
# rows that are neighbours in the base, in a head (one of them its own) or in
# <regen>, and that <regen> has the other way round, must be two that some head
# turned round itself, from its base to its file.
order_composed() {  # <regen> <onto> [<a head's base> <that head>]...
    awk -F '\t' '
        # Did a head turn "x before y" into "y before x"?
        function turned(x, y,   j) {
            for (j = 3; j < ARGC; j += 2)
                if ((j, x) in at && (j, y) in at && (j + 1, x) in at && (j + 1, y) in at &&
                    at[j, x] < at[j, y] && at[j + 1, y] < at[j + 1, x]) return 1
            return 0
        }
        # The neighbours of <f>, of the rows <g> has too, against the order of <g>.
        function held(f, g,   i, x, y, seen) {
            seen = 0
            for (i = 1; i <= n[f]; i++) {
                y = row[f, i]
                if (!((g, y) in at)) continue
                # Two rows of the base are the question of the base, not of a head on an older one.
                if (seen && at[g, y] < at[g, x] && !(f > 2 && (2, x) in at && (2, y) in at) &&
                    !(g == 1 ? turned(x, y) : turned(y, x))) return 0
                x = y; seen = 1
            }
            return 1
        }
        BEGIN { f = 1 }
        { while (ARGV[f] != FILENAME) f++; at[f, $1] = ++n[f]; row[f, n[f]] = $1 }
        END { if (!held(2, 1) || !held(1, 2)) exit 1
              for (f = 4; f < ARGC; f += 2) if (!held(f, 1)) exit 1 }' "$@"
}

# <composed> with the change one head made (<its base> -> <its file>) applied,
# all three projected: a numeric column takes the head's difference added; any
# other column the head's value where no one else changed it. Fails where two
# heads changed one value apart, or added or removed one row differently.
compose_rows() {  # <composed> <head's base> <head>
    awk -F '\t' -v OFS='\t' '
        function num(x) { return x ~ /^-?[0-9]+(\.[0-9]+)?$/ }
        FILENAME == ARGV[1] { comp[$1] = $0; ord[++n] = $1; next }
        FILENAME == ARGV[2] { mb[$1] = $0; next }
        { hd[$1] = $0 }
        END {
            for (x in hd) {
                if (!(x in mb)) { if ((x in comp) && comp[x] != hd[x]) exit 1; if (!(x in comp)) ord[++n] = x; comp[x] = hd[x]; continue }
                if (hd[x] == mb[x]) continue
                if (!(x in comp)) exit 1
                nh = split(hd[x], H, "\t"); split(mb[x], M, "\t"); split(comp[x], C, "\t")
                out = x
                for (j = 2; j <= nh; j++) {
                    if (H[j] != M[j]) {
                        if (num(H[j]) && num(M[j]) && num(C[j])) C[j] = C[j] + H[j] - M[j]
                        else if (C[j] == M[j] || C[j] == H[j]) C[j] = H[j]
                        else exit 1
                    }
                    out = out OFS C[j]
                }
                comp[x] = out
            }
            for (x in mb) if (!(x in hd)) { if ((x in comp) && comp[x] != mb[x]) exit 1; delete comp[x] }
            for (i = 1; i <= n; i++) if (ord[i] in comp && !(ord[i] in done)) { print comp[ord[i]]; done[ord[i]] = 1 }
        }' "$1" "$2" "$3"
}

composed_matches() {  # <path> <onto> <head>...
    local p=$1 onto=$2 h i k c t j ok=0 kind=text rc
    local -a before=("$2")
    shift 2
    i=$(row_of "$p") || return 1
    case "${REG_GUARD[$i]}" in rows:*|facts) kind=${REG_GUARD[$i]} ;; esac
    t=$(mktemp -d "$SCRATCH/c.XXXXXX")
    blob_or_empty "$onto:$p" > "$t/onto"
    local -a pairs=()
    local n=0
    # A head's change is the one it made to what it and the batch before it had: a head
    # may hold an earlier one's commits.
    for h in "$@"; do
        git merge-base "$onto" "$h" >/dev/null 2>&1 || { rm -rf "$t"; return 1; }
        n=$((n + 1))
        rc=0; both_had "$kind" "$p" "$t/mb$n" "$h" "${before[@]}" || rc=$?
        case "$rc" in 0) ;; 1) : > "$t/mb$n" ;; *) rm -rf "$t"; return 1 ;; esac
        version_of "$kind" "$p" "$h" "$t/h$n" || : > "$t/h$n"
        pairs+=("$t/mb$n" "$t/h$n"); before+=("$h")
    done
    case "${REG_GUARD[$i]}" in
        rows:*)
            IFS=: read -r _ k c <<< "${REG_GUARD[$i]}"
            # The rows projected on the key and the guard's columns, composed
            # head by head over the base's.
            project_rows "$k" "$c" "$t/onto" > "$t/composed"
            ok=1
            for ((j = 0; j < ${#pairs[@]}; j += 2)); do
                compose_rows "$t/composed" "${pairs[j]}" "${pairs[j+1]}" > "$t/next" || { ok=0; break; }
                mv "$t/next" "$t/composed"
            done
            if [ "$ok" = 1 ]; then
                project_rows "$k" "$c" "$p" > "$t/regen"
                sort -o "$t/composed" "$t/composed"; sort -o "$t/regen" "$t/regen"
                cmp -s "$t/composed" "$t/regen" || ok=0
            fi ;;
        facts)
            ok=1
            json_facts "$t/onto" > "$t/composed" && json_facts "$p" > "$t/regen" && [ -s "$t/regen" ] || ok=0
            order_composed "$t/regen" "$t/composed" "${pairs[@]}" || ok=0
            for ((j = 0; ok == 1 && j < ${#pairs[@]}; j += 2)); do
                compose_rows "$t/composed" "${pairs[j]}" "${pairs[j+1]}" > "$t/next" || { ok=0; break; }
                mv "$t/next" "$t/composed"
            done
            [ "$ok" = 1 ] && { cmp -s <(sort "$t/composed") <(sort "$t/regen") || ok=0; } ;;
        *)
            cp "$t/onto" "$t/composed"
            ok=1
            for ((j = 0; j < ${#pairs[@]}; j += 2)); do
                git merge-file -q "$t/composed" "${pairs[j]}" "${pairs[j+1]}" 2>/dev/null || { ok=0; break; }
            done
            [ "$ok" = 1 ] && { cmp -s "$t/composed" "$p" || ok=0; } ;;
    esac
    rm -rf "$t"
    [ "$ok" = 1 ]
}

# One head, on its own tree: 0 when each file is what its generators write.
# The link's peak memory, the most that any process of it holds, goes to <kb-file>.
attribute_head() {  # <kb-file> <stage> <root> <batch compiler> <head> <path>...
    local peak=$1 stage=$2 root=$3 bc=$4 h=$5 wt p rc=0 short
    shift 5
    short=$(git rev-parse --short "$h")
    wt="$SCRATCH/head-$short"
    git worktree add -q --detach "$wt" "$h" || { red "✗ cannot check out head $short to attribute $*"; return 1; }
    local hbc="$wt/build/blitzc" hc="$wt/build/output.c"
    if [ "$stage" = post ]; then
        # tools/blzc.sh is the stage worktree's: master's copy, like every
        # script laid over it. Only the C is asked for: whether the batch's
        # compiler accepts the head's source is no question here, since what
        # lands is the merged tree, which the gate judges. What the batch's
        # compiler emits is C of the batch's runtime, and is linked with that
        # one: a head of an older master lacks what another head of the batch
        # added to lib/.
        mkdir -p "$wt/build"
        if ! (cd "$wt" && BLITZ_HOME="$wt" "$REGEN_STAGE/tools/blzc.sh" --c-only "$bc" run src/main.blz "$hc") > "$wt/build/attribute.log" 2>&1 \
           || ! (cd "$wt" && . tools/cflags.sh && peak_of "$peak" gcc $BLZ_CSEM $BLZ_CSIZE -I "$root/lib" build/output.c -o build/blitzc -O1 -lm -lpthread -w) >> "$wt/build/attribute.log" 2>&1; then
            red "✗ head $short: the batch's compiler does not build its compiler, so $* cannot be attributed to it:"
            tail -n 10 "$wt/build/attribute.log" >&2
            git worktree remove --force "$wt" 2>/dev/null || true; return 1
        fi
    fi
    if ! (unset GH_TOKEN GITHUB_TOKEN; run_generators "$wt" "$hbc" "$hc" "$@"); then
        red "✗ head $short: its own generators fail on its own tree: $*"; rc=1
    else
        for p in "$@"; do
            if ! git -C "$wt" diff --quiet -- "$p"; then
                red "✗ $p: head $short ($(git log -1 --format=%s "$h" | cut -c1-60)) changed what its generator reads and did not commit what it writes —"
                red "  its change would land inside the batch's regeneration, unattributed. On its own tree the generator writes:"
                git -C "$wt" diff -U0 -- "$p" | grep '^[-+][^-+]' | head -n 12 | sed 's/^/      /' >&2 || true
                rc=1
            else
                note "  $p: head $short's committed file is what its generators write"
            fi
        done
    fi
    git worktree remove --force "$wt" 2>/dev/null || true
    return "$rc"
}

# Run a command, its peak memory (KB) into <kb-file>, by tools/fanout.sh of the
# stage's tree; unmeasured where that tree has none.
peak_of() {  # <kb-file> <cmd>...
    local kb=$1; shift
    if [ -f "$REGEN_STAGE/tools/fanout.sh" ]; then (. "$REGEN_STAGE/tools/fanout.sh"; blz_peak_run "$kb" "$@"); else "$@"; fi
}

# How many heads at once: what the first one held, run alone, into the memory
# there is and the jobs setting (tools/fanout.sh). One where no figure is had.
attribute_width() {  # <the first head's peak, KB>
    local kb; kb=$(cat "$1" 2>/dev/null) || kb=''
    [[ $kb =~ ^[1-9][0-9]*$ ]] || { echo 1; return 0; }
    (. "$REGEN_STAGE/tools/fanout.sh" && blz_fanout_jobs $(((kb + 1023) / 1024)))
}

# Each head to its end, whatever the others say: every head at fault is named,
# in the order the heads were merged. The worktrees are made and removed at the
# same time, which git allows while the stage's own stays registered.
attribute_heads() {  # <stage> <root> <batch compiler> <path>... -- <head>...
    local stage=$1 root=$2 bc=$3 h p rc=0 n=0 k width=1 d
    shift 3
    local -a ps=() mine
    while [ "$#" -gt 0 ] && [ "$1" != -- ]; do ps+=("$1"); shift; done
    shift
    [ "${#ps[@]}" -gt 0 ] || return 0
    d=$(mktemp -d "$SCRATCH/a.XXXXXX")
    for h in "$@"; do
        mine=()
        for p in "${ps[@]}"; do git cat-file -e "$h:$p" 2>/dev/null && mine+=("$p"); done
        [ "${#mine[@]}" -gt 0 ] || continue
        while [ "$(jobs -rp | wc -l)" -ge "$width" ]; do wait -n || true; done
        n=$((n + 1))
        # 1 until the head's own verdict is written: one that is killed has none.
        echo 1 > "$d/$n.rc"
        (
            # Beside others, a generator that fans out takes one place, not the machine.
            [ "$width" -le 1 ] || export BLITZ_TEST_JOBS=1
            attribute_head "$d/$n.kb" "$stage" "$root" "$bc" "$h" "${mine[@]}" > "$d/$n.log" 2>&1 && echo 0 > "$d/$n.rc"
        ) &
        if [ "$n" = 1 ]; then wait || true; width=$(attribute_width "$d/1.kb"); fi
    done
    wait || true
    for ((k = 1; k <= n; k++)); do
        cat "$d/$k.log"
        [ "$(cat "$d/$k.rc")" = 0 ] || rc=1
    done
    rm -rf "$d"
    return "$rc"
}

# The scripts the generators are: master's copy of each in the train.
tooling_of() { git ls-tree -r --name-only "$1" -- tools bin blitz.sh | grep -E '\.(sh|py|awk)$|^bin/|^blitz\.sh$'; }

cmd_train() {
    local stage='' base='' onto='' heads='' manifest='' root st p i
    local -a paths=()
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --stage) stage=$2; shift 2 ;;
            --base) base=$2; shift 2 ;;
            --onto) onto=$2; shift 2 ;;
            --heads) heads=$2; shift 2 ;;
            --manifest) manifest=$2; shift 2 ;;
            *) paths+=("$1"); shift ;;
        esac
    done
    [ -n "$stage" ] && [ -n "$base" ] || { red "✗ --train needs --stage and --base"; exit 2; }
    [ "${#paths[@]}" -gt 0 ] || exit 0
    load_registry
    root=$(git rev-parse --show-toplevel)
    for p in "${paths[@]}"; do
        i=$(row_of "$p") || { red "✗ $p is not registered in tools/generated.tsv"; exit 1; }
        [ "${REG_STAGE[$i]}" = "$stage" ] || { red "✗ $p is regenerated at stage ${REG_STAGE[$i]}, not $stage"; exit 1; }
    done
    # A declared budget is recomposed from the merges, never regenerated.
    local -a gen=()
    for p in "${paths[@]}"; do
        i=$(row_of "$p")
        if declared "$i"; then
            [ -n "$onto" ] || { red "✗ recomposing $p needs --onto"; exit 1; }
            local f; f=$(mktemp "$SCRATCH/f.XXXXXX")
            compose_chain_file "${REG_KIND[$i]}" "$p" "$onto" HEAD "$f" \
                || { red "✗ $p: cannot compose it over $onto..HEAD"; rm -f "$f"; exit 1; }
            # Only the declared part decides; comments the merge already wrote stay.
            if [ "${REG_KIND[$i]}" = ratio ]; then
                [ "$(value_of "$root/$p")" = "$(value_of "$f")" ] || write_ratio "$root/$p" "$(value_of "$f")" "the budget of $(git rev-parse --short "$onto") times each merged side's change"
            else
                cmp -s "$f" "$root/$p" || cp "$f" "$root/$p"
            fi
            note "  $p: recomposed over $(git rev-parse --short "$onto")..HEAD, each merge's declared change applied"
            rm -f "$f"
            [ -n "$manifest" ] && (cd "$root" && sha256sum -- "$p") >> "$manifest"
        else
            gen+=("$p")
        fi
    done
    paths=("${gen[@]}")
    [ "${#paths[@]}" -gt 0 ] || exit 0
    note "Regenerating on the merged tree with $(git rev-parse --short "$base")'s generators: ${paths[*]}"

    # A scratch worktree of the merged tree as it stands (the committed merge
    # plus what an earlier stage regenerated), with master's scripts over it.
    st="$SCRATCH/stage"
    git worktree add -q --detach "$st" HEAD
    REGEN_ROOT=$root REGEN_STAGE=$st
    git -C "$root" diff --name-only HEAD | while IFS= read -r p; do
        if [ -e "$root/$p" ]; then mkdir -p "$st/$(dirname "$p")"; cp -p "$root/$p" "$st/$p"; fi
    done
    mapfile -t tools < <(tooling_of "$base")
    git archive "$base" -- "${tools[@]}" | tar -x -C "$st"
    rm -rf "$st/build"; ln -s "$root/build" "$st/build"

    local bc="$root/build/blitzc" csrc="$root/build/output.c"
    if [ "$stage" = post ] && [ ! -x "$bc" ]; then red "✗ no compiler at $bc to regenerate with"; exit 1; fi
    run_generators "$st" "$bc" "$csrc" "${paths[@]}" || exit 1
    for p in "${paths[@]}"; do
        cp "$st/$p" "$root/$p"
        [ -n "$manifest" ] && (cd "$root" && sha256sum -- "$p") >> "$manifest"
    done
    cd "$root"
    local rc=0
    # Attribution: the fast path first — a file that is what the heads
    # committed, composed, holds no change any head left out; each other file
    # sends every head through its own generators.
    if [ -n "$heads" ]; then
        local -a unattributed=()
        for p in "${paths[@]}"; do
            # shellcheck disable=SC2086  # the heads are a word list
            if [ -n "$onto" ] && composed_matches "$p" "$onto" $heads; then
                note "  $p: the regenerated file is what the heads committed, composed — every change in it is one of theirs"
            else
                unattributed+=("$p")
            fi
        done
        # shellcheck disable=SC2086
        [ "${#unattributed[@]}" -eq 0 ] || attribute_heads "$stage" "$root" "$bc" "${unattributed[@]}" -- $heads || rc=1
    fi
    for p in "${paths[@]}"; do
        i=$(row_of "$p")
        [ -n "$onto" ] && show_change "$p" "$onto"
        case "${REG_GUARD[$i]}" in
            rows:*) if [ -n "$onto" ]; then
                        # shellcheck disable=SC2086
                        guard_rows "$p" "${REG_GUARD[$i]}" "$onto" $heads || rc=1
                    fi ;;
        esac
    done
    exit "$rc"
}

# ── Local: `blz regen` ───────────────────────────────────────────────────────
# Resolve the registered files an unfinished merge left unmerged.
resolve_unmerged() {
    local p i t
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        if ! i=$(row_of "$p") || ! resolvable "$i"; then
            red "  $p is unmerged and no generator writes it: resolve it by hand"; continue
        fi
        t=$(mktemp -d "$SCRATCH/t.XXXXXX")
        # (Of several merge bases git's own ancestor is a text merge, which may hold a conflict.)
        if ! declared "$i" || ! git rev-parse -q --verify MERGE_HEAD >/dev/null \
            || ! both_had "${REG_KIND[$i]}" "$p" "$t/o" HEAD MERGE_HEAD; then
            git show ":1:$p" > "$t/o" 2>/dev/null || : > "$t/o"
        fi
        git show ":2:$p" > "$t/a" 2>/dev/null || { rm -rf "$t"; red "  $p: no 'ours' version to resolve from"; continue; }
        git show ":3:$p" > "$t/b" 2>/dev/null || { rm -rf "$t"; red "  $p: no 'theirs' version to resolve from"; continue; }
        if resolve "$i" "$t/o" "$t/a" "$t/b"; then
            cp "$t/a" "$p"; git add -- "$p"; note "  resolved $p (${REG_KIND[$i]})"
        else
            # The debts merge marked only the entries both sides wrote.
            [ "${REG_KIND[$i]}" = debts ] && cp "$t/a" "$p"
            red "  $p: both sides moved what no generator rewrites — resolve it by hand"
        fi
        rm -rf "$t"
    done < <(git ls-files -u | cut -f2 | sort -u)
}

# A compiler built from this tree's src/, converged on its own C, in build/regen/.
build_compiler() {
    local root=$1 d prev r bin
    d="$root/build/regen"; mkdir -p "$d"
    bin="$root/build/blitzc"
    [ -x "$bin" ] || { red "✗ no compiler at $bin to build from — run \`blz rebuild\` (or \`blz recover\`)"; return 1; }
    # shellcheck disable=SC1091
    . "$root/tools/cflags.sh"
    prev=''
    for r in 1 2 3; do
        (cd "$root" && BLITZ_HOME="$root" "$root/tools/blzc.sh" "$bin" run src/main.blz "$d/round$r.c") > "$d/round$r.log" 2>&1 \
            || { red "✗ this tree's compiler does not build (round $r):"; tail -n 20 "$d/round$r.log" >&2; return 1; }
        # build/ already holds this tree's fixpoint: nothing to build.
        if [ "$r" = 1 ] && cmp -s "$root/build/output.c" "$d/round1.c"; then
            BLITZC="$bin"; BLITZ_REGEN_C="$root/build/output.c"; return 0
        fi
        if [ -n "$prev" ] && cmp -s "$prev" "$d/round$r.c"; then
            BLITZC="$bin"; BLITZ_REGEN_C="$prev"; return 0
        fi
        # shellcheck disable=SC2086
        gcc $BLZ_CSEM $BLZ_CSIZE -I "$root/lib" "$d/round$r.c" -o "$d/blitzc$r" -O1 -lm -lpthread -w
        bin="$d/blitzc$r"; prev="$d/round$r.c"
    done
    red "✗ this tree's compiler does not reach a fixpoint in three rounds"; return 1
}

# Every declaration both sides of the merge <ours> <theirs> changed, composed in the working tree.
recompose_declared() {  # <ours> <theirs>
    local p1=$1 p2=$2 i p t rc
    t=$(mktemp -d "$SCRATCH/t.XXXXXX")
    for i in "${!REG_PATH[@]}"; do
        declared "$i" || continue
        while IFS= read -r p; do
            [ -n "$p" ] || continue
            git show "$p1:$p" > "$t/a" 2>/dev/null || continue
            git show "$p2:$p" > "$t/b" 2>/dev/null || continue
            rc=0; both_had "${REG_KIND[$i]}" "$p" "$t/o" "$p1" "$p2" || rc=$?
            case "$rc" in 0) ;; 1) continue ;; *) red "  $p: cannot compose what the two sides both had"; continue ;; esac
            { ! same_version "${REG_KIND[$i]}" "$t/o" "$t/a" && ! same_version "${REG_KIND[$i]}" "$t/o" "$t/b"; } || continue
            apply_declared "${REG_KIND[$i]}" "$t/o" "$t/a" "$t/b" "$(git merge-base --all "$p1" "$p2")" "$p1" "$p2" || { red "  $p: cannot compose the two sides"; continue; }
            cp "$t/a" "$p"; git add -- "$p" 2>/dev/null || true
            note "  $p: both sides of the merge changed it — each side's change applied to the other"
        done < <(grep -E "$(glob_re "${REG_PATH[$i]}")" <<< "$(git ls-files)" || true)
    done
    rm -rf "$t"
}

cmd_local() {
    local root p i
    load_registry
    root=$(git rev-parse --show-toplevel)
    cd "$root"
    if [ -n "$(git ls-files -u)" ]; then note "Resolving the generated files the merge left unmerged:"; resolve_unmerged; fi
    # A declared budget both sides of the merge changed — even to the same value,
    # which no merge conflict reports — is the two changes composed.
    local p1='' p2=''
    if git rev-parse -q --verify MERGE_HEAD >/dev/null; then p1=HEAD; p2=MERGE_HEAD
    elif git rev-parse -q --verify HEAD^2 >/dev/null; then p1=HEAD^1; p2=HEAD^2
    fi
    [ -z "$p1" ] || recompose_declared "$p1" "$p2"
    local -a pre=() post=()
    for i in "${!REG_PATH[@]}"; do
        regenerated "$i" || continue
        while IFS= read -r p; do
            [ -n "$p" ] || continue
            if [ "${REG_STAGE[$i]}" = pre ]; then pre+=("$p"); else post+=("$p"); fi
        done < <(grep -E "$(glob_re "${REG_PATH[$i]}")" <<< "$(git ls-files)" || true)
    done
    note "Regenerating every generated file (tools/generated.tsv):"
    run_generators "$root" "${BLITZC:-$root/build/blitzc}" "${BLITZ_REGEN_C:-$root/build/output.c}" "${pre[@]}" || exit 1
    if [ -z "${BLITZC:-}" ]; then
        note "  building this tree's compiler (build/regen/) ..."
        build_compiler "$root" || exit 1
    fi
    run_generators "$root" "$BLITZC" "${BLITZ_REGEN_C:-$root/build/output.c}" "${post[@]}" || exit 1
    green "✓ regenerated; \`git status\` shows what moved. \`tools/work_budget.txt\` is a declaration: raise or lower it on purpose (tools/work_budget.sh --update)."
}

# ── The .gitattributes block, and its lint ───────────────────────────────────
cmd_attributes() {
    local i m
    load_registry
    echo "$BEGIN_MARK"
    for i in "${!REG_PATH[@]}"; do
        m=''; resolvable "$i" && m=' merge=blz-generated'
        # A hand-written file merged by a rule is not generated: GitHub shows its diff.
        if [ "${REG_KIND[$i]}" = debts ] || [ "${REG_KIND[$i]}" = pins ]; then echo "${REG_PATH[$i]}$m"; continue; fi
        echo "${REG_PATH[$i]} linguist-generated=true$m"
    done
    echo "$END_MARK"
}

cmd_lint() {
    local root fail=0 i first
    load_registry
    root="$(cd "$HERE/.." && pwd)"
    if ! diff <(cmd_attributes) <(awk -v b="$BEGIN_MARK" -v e="$END_MARK" '$0 == b { f = 1 } f { print } $0 == e { f = 0 }' "$root/.gitattributes") > /dev/null; then
        red "✗ .gitattributes does not carry the block tools/generated.tsv derives — replace it with \`tools/regen.sh --attributes\`:"
        diff <(cmd_attributes) <(awk -v b="$BEGIN_MARK" -v e="$END_MARK" '$0 == b { f = 1 } f { print } $0 == e { f = 0 }' "$root/.gitattributes") | sed 's/^/    /' >&2 || true
        fail=1
    fi
    if awk -v b="$BEGIN_MARK" -v e="$END_MARK" '$0 == b { f = 1 } !f && !/^#/ && /linguist-generated|merge=blz-generated/ { print; bad = 1 } $0 == e { f = 0 } END { exit !bad }' "$root/.gitattributes" >&2; then
        red "✗ .gitattributes marks a generated file outside the derived block: register it in tools/generated.tsv"; fail=1
    fi
    local tracked; tracked=$(git -C "$root" ls-files)
    for i in "${!REG_PATH[@]}"; do
        case "${REG_KIND[$i]}/${REG_STAGE[$i]}" in
            regen/pre|regen/post|surface/post|cenv/pre|cenv/post|ratio/pre|counts/pre|pins/pre|frees/pre|debts/-|none/-) ;;
            *) red "✗ tools/generated.tsv: ${REG_PATH[$i]} has kind '${REG_KIND[$i]}' at stage '${REG_STAGE[$i]}'"; fail=1 ;;
        esac
        case "${REG_GUARD[$i]}" in -|facts|rows:[0-9]*:[0-9]*) ;; *) red "✗ tools/generated.tsv: ${REG_PATH[$i]} has guard '${REG_GUARD[$i]}'"; fail=1 ;; esac
        grep -qE "$(glob_re "${REG_PATH[$i]}")" <<< "$tracked" \
            || { red "✗ tools/generated.tsv registers ${REG_PATH[$i]}, which matches no tracked file"; fail=1; }
        if regenerated "$i"; then
            first=${REG_CMD[$i]%% *}
            [ -f "$root/$first" ] || { red "✗ tools/generated.tsv: ${REG_PATH[$i]}'s generator $first does not exist"; fail=1; }
        fi
    done
    [ "$fail" = 0 ] && green "✓ generated files: ${#REG_PATH[@]} registered in tools/generated.tsv, .gitattributes derived from it"
    return "$fail"
}

# ── Self-test ────────────────────────────────────────────────────────────────
cmd_self_test() {
    local t fail=0 repo out rc
    load_registry
    repo="$(cd "$HERE/.." && pwd)"
    t="$SCRATCH/self-test"; mkdir -p "$t"
    ok()  { :; }
    bad() { red "✗ regen self-test: $*"; fail=1; }
    g() { git -C "$t/r" -c user.name=st -c user.email=st@localhost -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
    git init -q "$t/r"
    g config merge.blz-generated.driver "bash '$HERE/regen.sh' --merge-driver %O %A %B %P"
    cmd_attributes > "$t/r/.git/info/attributes"
    mkdir -p "$t/r/tools" "$t/r/std" "$t/r/docs"
    printf '# h\nprogram\tc_bytes\tbodies\ttext_bytes\nprintln1\t100\t1\t1000\nrosetta/001\t200\t2\t2000\nrosetta/002\t300\t3\t3000\nrosetta/003\t400\t4\t4000\n' > "$t/r/tools/emission_record.tsv"
    printf '# Calls per lexed token\n# Set from 1 calls over 1 tokens.\n200.0000\n' > "$t/r/tools/work_budget.txt"
    printf '# gen\nline 0.11\nbaseline 0.11\n[baseline]\nstd/a.blz fn A\t()\n[current]\nstd/a.blz fn A\t()\n' > "$t/r/std/surface.txt"
    printf 'one\ntwo\nthree\n' > "$t/r/docs/hand.md"
    # A tree that gives a hand-written file the driver's attribute: the registry, not the tree, decides.
    printf 'docs/hand.md merge=blz-generated\n' > "$t/r/.gitattributes"
    g add -A; g commit -qm base; g branch -q pr1; g branch -q pr2; g branch -q pr3; g branch -q pr4
    local base; base=$(g rev-parse HEAD)
    # master: rows 001 and the budget move; pr1: row 002 (adjacent) and the budget; pr2: the hand file.
    sed -i 's/^rosetta\/001\t200/rosetta\/001\t210/' "$t/r/tools/emission_record.tsv"
    sed -i 's/^200.0000$/202.0000/' "$t/r/tools/work_budget.txt"
    sed -i 's/^two$/TWO-master/' "$t/r/docs/hand.md"
    g commit -qam master
    g checkout -q pr1
    sed -i 's/^rosetta\/002\t300/rosetta\/002\t330/' "$t/r/tools/emission_record.tsv"
    sed -i 's/^200.0000$/196.0000/' "$t/r/tools/work_budget.txt"
    g commit -qam pr1
    g checkout -q pr2
    sed -i 's/^two$/TWO-pr2/' "$t/r/docs/hand.md"
    g commit -qam pr2
    g checkout -q pr3
    sed -i 's/^\[baseline\]$/[baseline]\nstd\/b.blz fn B\t()/' "$t/r/std/surface.txt"
    g commit -qam pr3
    g checkout -q pr4   # the change master makes to row 001, made again
    sed -i 's/^rosetta\/001\t200/rosetta\/001\t210/' "$t/r/tools/emission_record.tsv"
    g commit -qam pr4
    g checkout -q master 2>/dev/null || g checkout -q -
    local master; master=$(g rev-parse HEAD)

    # 1. The driver resolves a generated file both sides changed: the merge is clean.
    if g merge -q --no-ff --no-edit pr1 >/dev/null 2>&1; then
        out=$(cd "$t/r" && bash "$HERE/regen.sh" --pending "$master" HEAD | cut -f2)
        [ "$out" = "tools/emission_record.tsv"$'\n'"tools/work_budget.txt" ] \
            || bad "pending after a both-sides emission and budget change is '$out', not those two"
        [ "$(cd "$t/r" && compose_chain tools/work_budget.txt "$master" HEAD)" = 197.9600 ] \
            || bad "the budget recomposed over the merge is not the driver's 197.9600"
        # 2. The budget is composed, not regenerated, and is not pending.
        [ "$(value_of "$t/r/tools/work_budget.txt")" = 197.9600 ] || bad "the composed budget is $(value_of "$t/r/tools/work_budget.txt"), not 202 x 196 / 200 = 197.9600"
    else
        bad "a merge whose only conflicts are in generated files was refused"; g merge --abort 2>/dev/null || true
    fi
    # 3. A hand-written file is still a conflict, whatever the tree's own attributes say.
    g checkout -q "$master"
    if g merge -q --no-ff --no-edit pr2 >/dev/null 2>&1; then bad "a conflict in a hand-written file merged cleanly"; fi
    g merge --abort 2>/dev/null || g reset -q --hard
    # 4. A file only one side changed is not pending: its own gate judges it.
    g checkout -q "$base"
    g merge -q --no-ff --no-edit pr1 >/dev/null 2>&1 || bad "a one-sided merge failed"
    out=$(cd "$t/r" && bash "$HERE/regen.sh" --pending "$base" HEAD)
    [ -z "$out" ] || bad "a file only one side changed is pending: $out"
    # 4b. Both sides writing the same bytes is still both sides: the generator
    #     decides (two changes that each move a row by one write the same file;
    #     the merged tree moves it by two).
    g checkout -q "$master"
    g merge -q --no-ff --no-edit pr4 >/dev/null 2>&1 || bad "two identical changes did not merge"
    out=$(cd "$t/r" && bash "$HERE/regen.sh" --pending "$master" HEAD | cut -f2)
    [ "$out" = tools/emission_record.tsv ] || bad "a file both sides changed to the same bytes is not pending: '$out'"
    # 4c. Two identical budget declarations compose: 200 -> 202 twice is 204.02.
    g checkout -q "$base"; g checkout -q -b bud1; sed -i 's/^200.0000$/202.0000/' "$t/r/tools/work_budget.txt"; g commit -qam bud1
    g checkout -q "$base"; g checkout -q -b bud2; sed -i 's/^200.0000$/202.0000/' "$t/r/tools/work_budget.txt"; g commit -qam bud2
    g checkout -q "$base"; g merge -q --no-ff --no-edit bud1 >/dev/null 2>&1; g merge -q --no-ff --no-edit bud2 >/dev/null 2>&1 \
        || bad "two identical budget declarations did not merge"
    out=$(cd "$t/r" && bash "$HERE/regen.sh" --pending "$base" HEAD | cut -f2)
    [ "$out" = tools/work_budget.txt ] || bad "a budget both sides declared the same change to is not pending: '$out'"
    out=$(cd "$t/r" && compose_chain tools/work_budget.txt "$base" HEAD)
    [ "$out" = 204.0200 ] || bad "two declared +1% changes compose to $out, not 204.0200"
    # 4d. The budget's per-function profile composes as counts: each side's change added.
    printf '10 A\n20 B\n' > "$t/o"; printf '12 A\n20 B\n5 C\n' > "$t/a"; printf '10 A\n25 B\n' > "$t/b"
    compose_counts "$t/o" "$t/a" "$t/b"
    [ "$(tr '\n' ' ' < "$t/a")" = "12 A 25 B 5 C " ] || bad "the profile composes to '$(tr '\n' ' ' < "$t/a")', not '12 A 25 B 5 C'"
    # 4e. A gate's pinned numbers of cases (#1850): two pull requests that each add a case
    #     merge with no conflict, and the sum is what the two would have counted; so do two
    #     that wrote the same line; and a side that took a case away takes it from the sum.
    g checkout -q "$base"; g checkout -q -b pin0
    printf '2922 rejects\n849 safe\n553 unsafe\n' > "$t/r/tools/lc_model_gate.pins"; g add -A; g commit -qm pin0
    local pin pins="$t/r/tools/lc_model_gate.pins"
    pin() { g checkout -q pin0; g checkout -q -b "$1"; sed -i "$2" "$pins"; g commit -qam "$1"; }
    pin pin1 's/^849 /850 /'; pin pin2 's/^849 /851 /; s/^553 /554 /'; pin pin3 's/^849 /850 /'; pin pin4 's/^849 /847 /'
    pinned() {  # pinned <what> <the pins wanted> <branch>...: merged in that order, then composed as the train does
        local what=$1 want=$2 p; shift 2
        g checkout -q --detach pin0
        for p in "$@"; do g merge -q --no-ff --no-edit "$p" > /dev/null 2>&1 || { bad "$what: a conflict"; g merge --abort; return; }; done
        out=$(cd "$t/r" && compose_chain_file pins tools/lc_model_gate.pins pin0 HEAD "$t/pins" && tr '\n' ' ' < "$t/pins")
        [ "$out" = "$want" ] || bad "$what compose to '$out', not '$want'"
    }
    pinned "two pull requests that add cases" "2922 rejects 852 safe 554 unsafe " pin1 pin2
    [ "$(tr '\n' ' ' < "$pins")" = "2922 rejects 852 safe 554 unsafe " ] || bad "the merge itself leaves '$(tr '\n' ' ' < "$pins")'"
    pinned "two that add one each to a source" "2922 rejects 851 safe 553 unsafe " pin1 pin3
    pinned "one that takes two away and one that adds one" "2922 rejects 848 safe 553 unsafe " pin4 pin1
    # 5. The surface baseline: one side moving it merges; both moving it differently is a conflict.
    g checkout -q "$base"
    sed -i 's/^\[current\]$/[current]\nstd\/c.blz fn C\t()/' "$t/r/std/surface.txt"; g commit -qam cur
    g merge -q --no-ff --no-edit pr3 >/dev/null 2>&1 || bad "a baseline moved on one side did not merge"
    grep -q '^std/b.blz fn B' "$t/r/std/surface.txt" || bad "the one side's baseline was lost"
    g checkout -q "$base"
    sed -i 's/^\[baseline\]$/[baseline]\nstd\/z.blz fn Z\t()/' "$t/r/std/surface.txt"; g commit -qam other-baseline
    if g merge -q --no-ff --no-edit pr3 >/dev/null 2>&1; then bad "a baseline both sides moved merged cleanly"; fi
    g merge --abort 2>/dev/null || g reset -q --hard

    # 6. The budget still fails outside its band, both ways, against the composed declaration.
    local wb="$repo/tools/work_budget.sh"
    rc=0; "$wb" --verdict 197.9600 197.9600 || rc=$?; [ "$rc" = 0 ] || bad "the composed budget fails its own value ($rc)"
    rc=0; "$wb" --verdict 200.0000 197.9600 || rc=$?; [ "$rc" = 1 ] || bad "+1.03% over the composed budget did not fail as over ($rc)"
    rc=0; "$wb" --verdict 195.5000 197.9600 || rc=$?; [ "$rc" = 2 ] || bad "-1.24% under the composed budget did not fail as under ($rc)"

    # 7. The row guard: a regenerated record may move only rows the batch changed.
    g checkout -q "$master"
    local head1; head1=$(g rev-parse pr1)
    cp "$t/r/tools/emission_record.tsv" "$t/rec"
    sed -i 's/^rosetta\/002\t300/rosetta\/002\t335/' "$t/r/tools/emission_record.tsv"
    sed -i 's/\t4000$/\t4100/' "$t/r/tools/emission_record.tsv"   # text_bytes alone: another gcc's column
    (cd "$t/r" && guard_rows tools/emission_record.tsv rows:1:2-3 "$master" "$head1") >/dev/null 2>&1 \
        || bad "the row guard failed a record whose moved rows the batch changed"
    sed -i 's/^rosetta\/003\t400/rosetta\/003\t444/' "$t/r/tools/emission_record.tsv"
    out=$( (cd "$t/r" && guard_rows tools/emission_record.tsv rows:1:2-3 "$master" "$head1") 2>&1) \
        && bad "the row guard passed a row no pull request changed"
    grep -q 'rosetta/003' <<< "$out" || bad "the row guard did not name the undeclared row: $out"
    cp "$t/rec" "$t/r/tools/emission_record.tsv"

    # 8. c_env: the merge holds both sides' names.
    printf '        case "A" => return C_ENV_REWRITES\n        case "B" => return C_ENV_FILE_SCOPE\nend\n' > "$t/o"
    printf '        case "A" => return C_ENV_REWRITES\n        case "B" => return C_ENV_FILE_SCOPE\n        case "C" => return C_ENV_REWRITES\nend\n' > "$t/a"
    printf '        case "A" => return C_ENV_REWRITES\n        case "B" => return C_ENV_FILE_SCOPE\n        case "D" => return C_ENV_FILE_SCOPE\nend\n' > "$t/b"
    merge_cenv "$t/o" "$t/a" "$t/b"
    grep -q '"C"' "$t/a" && grep -q '"D"' "$t/a" || bad "the c_env merge lost a side's name: $(cat "$t/a")"

    # 9. tools/unkept_scan.tsv composes row by row, from the side whose free it is.
    local fr="$t/f" r
    fg() { git -C "$fr" -c user.name=st -c user.email=st@localhost -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
    git init -q "$fr"
    fg config merge.blz-generated.driver "bash '$HERE/regen.sh' --merge-driver %O %A %B %P"
    cmd_attributes > "$fr/.git/info/attributes"
    mkdir -p "$fr/src" "$fr/tools"
    cp "$repo/tools/unkept_scan.sh" "$fr/tools/"
    printf 'fn f(a: *Arena)\n    unkept(a.reset())\nend\n\nfn g(a: *Arena)\n    unkept(a.destroy())\nend\n' > "$fr/src/x.blz"
    printf '# h\nsrc/x.blz\tf\t1\tunkept(a.reset())\t10\t0\nsrc/x.blz\tg\t1\tunkept(a.destroy())\t20\t0\n' > "$fr/tools/unkept_scan.tsv"
    fg add -A; fg commit -qm base
    local f0 f_ins f_scan f_kept f_other; f0=$(fg rev-parse HEAD)
    fg branch -q ins; fg branch -q scan; fg branch -q kept; fg branch -q other
    # ins: a second free with the same text, inserted ABOVE f's, and its own scan of f.
    fg checkout -q ins
    printf 'fn f(a: *Arena)\n    unkept(a.reset())\n    unkept(a.reset())\nend\n\nfn g(a: *Arena)\n    unkept(a.destroy())\nend\n' > "$fr/src/x.blz"
    printf '# h\nsrc/x.blz\tf\t1\tunkept(a.reset())\t3\t0\nsrc/x.blz\tf\t2\tunkept(a.reset())\t10\t0\nsrc/x.blz\tg\t1\tunkept(a.destroy())\t20\t0\n' > "$fr/tools/unkept_scan.tsv"
    fg commit -qam ins
    # scan: the code unchanged, every row rescanned.
    fg checkout -q scan
    printf '# h\nsrc/x.blz\tf\t1\tunkept(a.reset())\t11\t0\nsrc/x.blz\tg\t1\tunkept(a.destroy())\t22\t0\n' > "$fr/tools/unkept_scan.tsv"
    fg commit -qam scan
    # kept: the code unchanged, a rescan that found a word kept at g's free.
    fg checkout -q kept
    printf '# h\nsrc/x.blz\tf\t1\tunkept(a.reset())\t12\t0\nsrc/x.blz\tg\t1\tunkept(a.destroy())\t21\t1\n' > "$fr/tools/unkept_scan.tsv"
    fg commit -qam kept
    # other: f changed too (a line added), and a rescan.
    fg checkout -q other
    printf 'fn f(a: *Arena)\n    const n = 1\n    unkept(a.reset())\nend\n\nfn g(a: *Arena)\n    unkept(a.destroy())\nend\n' > "$fr/src/x.blz"
    printf '# h\nsrc/x.blz\tf\t1\tunkept(a.reset())\t14\t0\nsrc/x.blz\tg\t1\tunkept(a.destroy())\t20\t0\n' > "$fr/tools/unkept_scan.tsv"
    fg commit -qam other
    f_ins=$(fg rev-parse ins); f_scan=$(fg rev-parse scan); f_kept=$(fg rev-parse kept); f_other=$(fg rev-parse other)
    # 9a. A free inserted above another, beside a rescan: f's rows are the inserting side's, g's the rescan's.
    fg checkout -q --detach "$f_scan"
    if fg merge -q --no-ff --no-edit "$f_ins" >/dev/null 2>&1; then
        r=$(grep -v '^#' "$fr/tools/unkept_scan.tsv" | cut -f2,3,5,6 | tr '\t\n' ', ')
        [ "$r" = "f,1,3,0 f,2,10,0 g,1,22,0 " ] || bad "a free inserted above another composes to '$r', not 'f,1,3,0 f,2,10,0 g,1,22,0'"
        (cd "$fr" && bash tools/unkept_scan.sh --check) > /dev/null 2>&1 || bad "unkept_scan.sh --check refuses the composed table: $(cd "$fr" && bash tools/unkept_scan.sh --check 2>&1 | tail -2)"
    else
        bad "two scans of one table did not merge: $(fg status --short | head -3)"; fg merge --abort 2>/dev/null || true
    fi
    # 9b. Both sides changed f's function: a real conflict.
    fg checkout -q --detach "$f_ins"
    if fg merge -q --no-ff --no-edit "$f_other" >/dev/null 2>&1; then bad "two sides that both changed a free's function merged its row"; fi
    fg merge --abort 2>/dev/null || fg reset -q --hard
    # 9c. Neither changed the function: the rescan that found a kept word wins, and the gate sees it.
    fg checkout -q --detach "$f_scan"
    if fg merge -q --no-ff --no-edit "$f_kept" >/dev/null 2>&1; then
        r=$(grep -v '^#' "$fr/tools/unkept_scan.tsv" | cut -f2,5,6 | tr '\t\n' ', ')
        [ "$r" = "f,12,0 g,21,1 " ] || bad "two rescans of the same frees compose to '$r', not 'f,12,0 g,21,1' (more runs, and never a kept word lost)"
        if (cd "$fr" && bash tools/unkept_scan.sh --check) > /dev/null 2>&1; then bad "a composed table that kept a found word passed unkept_scan.sh --check"; fi
    else
        bad "two rescans of the same frees did not merge"; fg merge --abort 2>/dev/null || true
    fi
    # 9d. Without the trees, a row both sides changed differently is a conflict.
    git -C "$fr" show "$f0:tools/unkept_scan.tsv" > "$t/fo"
    git -C "$fr" show "$f_scan:tools/unkept_scan.tsv" > "$t/fa"; git -C "$fr" show "$f_kept:tools/unkept_scan.tsv" > "$t/fb"
    if (compose_frees "$t/fo" "$t/fa" "$t/fb") 2>/dev/null; then bad "a row both sides changed composed with no trees to tell whose it is"; fi

    # 10. Attribution: a head that changed what a generator reads and did not
    #     commit what it writes fails, though another head regenerated the file.
    local ar="$t/attr" reg="$t/attr.tsv" a0 h1 h2 h3 h2b tip
    ag() { git -C "$ar" -c user.name=st -c user.email=st@localhost -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
    printf 'out.txt\tregen\tpre\t-\tbash tools/gen.sh "$@"\n' > "$reg"
    git init -q "$ar"; mkdir -p "$ar/tools" "$ar/in"
    ag config merge.blz-generated.driver "BLITZ_REGEN_REGISTRY='$reg' bash '$HERE/regen.sh' --merge-driver %O %A %B %P"
    printf 'out.txt merge=blz-generated\n' > "$ar/.git/info/attributes"
    printf 'for p; do sort in/*.txt > "$p"; done\n' > "$ar/tools/gen.sh"
    # Each input's line apart from the others' in the generated file, so the
    # heads' committed changes compose as text.
    printf '1a0\n' > "$ar/in/a.txt"; printf '3b0\n' > "$ar/in/b.txt"; printf '5c0\n' > "$ar/in/c.txt"
    printf '2p\n2q\n2r\n' > "$ar/in/f2.txt"; printf '4p\n4q\n4r\n' > "$ar/in/f4.txt"
    (cd "$ar" && bash tools/gen.sh out.txt); ag add -A; ag commit -qm base; a0=$(ag rev-parse HEAD)
    ag checkout -q -b h1; printf '1a1\n' > "$ar/in/a.txt"; (cd "$ar" && bash tools/gen.sh out.txt); ag commit -qam h1; h1=$(ag rev-parse HEAD)
    ag checkout -q "$a0"; ag checkout -q -b h2; printf '3b1\n' > "$ar/in/b.txt"; ag commit -qam 'h2 forgets out.txt'; h2=$(ag rev-parse HEAD)
    (cd "$ar" && bash tools/gen.sh out.txt); ag commit -qam 'h2 regenerates'; h2b=$(ag rev-parse HEAD)
    ag checkout -q "$a0"; ag checkout -q -b h3; printf '5c1\n' > "$ar/in/c.txt"; (cd "$ar" && bash tools/gen.sh out.txt); ag commit -qam h3; h3=$(ag rev-parse HEAD)
    attr_train() {  # <the head h2 is> <heads checked...>: merge h1, h2, h3 onto the base and run the train's regeneration
        ag checkout -q --detach "$a0"
        local h; for h in "$h1" "$1" "$h3"; do BLITZ_REGEN_REGISTRY="$reg" ag merge -q --no-ff --no-edit "$h" >/dev/null 2>&1 || return 9; done
        shift
        (cd "$ar" && BLITZ_REGEN_REGISTRY="$reg" bash "$HERE/regen.sh" --train --stage pre --base "$a0" --onto "$a0" --heads "$*" out.txt) 2>&1
    }
    out=$(attr_train "$h2" "$h1" "$h2" "$h3") && bad "a head whose file is not its generator's passed the train's regeneration"
    grep -q "head $(ag rev-parse --short "$h2")" <<< "$out" || bad "the train did not name the head that forgot its file: $(tail -3 <<< "$out")"
    [ "$(grep -v '^[24]' "$ar/out.txt" | tr '\n' ' ')" = "1a1 3b1 5c1 " ] || bad "the regenerated file is not the merged tree's: $(tr '\n' ' ' < "$ar/out.txt")"
    ag reset -q --hard; ag clean -qfd
    out=$(attr_train "$h2b" "$h1" "$h2b" "$h3") || bad "three heads that each committed their generator's file failed: $(tail -3 <<< "$out")"
    # 10b. ... and took the fast path: the regenerated file is their files composed, so no head ran.
    grep -q 'one of theirs' <<< "$out" || bad "three heads whose files compose to the regenerated one did not take the fast path: $(tail -3 <<< "$out")"
    if grep -q "committed file is what its generators write" <<< "$out"; then bad "the fast path ran the heads' generators anyway"; fi
    ag reset -q --hard; ag clean -qfd
    # 10c. A row-keyed table composes per row: numeric columns add each head's change.
    printf 'p\t100\t1\n' > "$t/rc"; printf 'p\t100\t1\n' > "$t/rm"; printf 'p\t110\t1\n' > "$t/rh"
    compose_rows "$t/rc" "$t/rm" "$t/rh" > "$t/r1" || bad "a row one head moved did not compose"
    printf 'p\t105\t1\n' > "$t/rh"
    compose_rows "$t/r1" "$t/rm" "$t/rh" > "$t/r2" || bad "a row two heads moved by numbers did not compose"
    [ "$(cat "$t/r2")" = "$(printf 'p\t115\t1')" ] || bad "two heads' +10 and +5 compose to '$(cat "$t/r2")', not 115"
    printf 'p\tx\n' > "$t/rc"; printf 'p\tx\n' > "$t/rm"; printf 'p\ty\n' > "$t/rh"
    compose_rows "$t/rc" "$t/rm" "$t/rh" > "$t/r1"; printf 'p\tz\n' > "$t/rh"
    if compose_rows "$t/r1" "$t/rm" "$t/rh" > /dev/null; then bad "two heads that set one text value apart composed"; fi

    # 10d. A JSON document composes by its facts. Two heads that each move the
    #      line of one clause write one line of its text two ways, and compose; a
    #      head that did not commit its move is named, and so is one whose
    #      document says what no head's generator wrote.
    local jr="$t/json" j0 j1 j2 j2f j3 j4
    jg() { git -C "$jr" -c user.name=st -c user.email=st@localhost -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
    printf 'out.json\tregen\tpre\tfacts\tbash tools/gen.sh "$@"\n' > "$reg"
    git init -q "$jr"; mkdir -p "$jr/tools" "$jr/in"
    jg config merge.blz-generated.driver "BLITZ_REGEN_REGISTRY='$reg' bash '$HERE/regen.sh' --merge-driver %O %A %B %P"
    printf 'out.json merge=blz-generated\n' > "$jr/.git/info/attributes"
    # One clause per file of in/, at the line that the files before it end at.
    cat > "$jr/tools/gen.sh" <<'GEN'
n=0
for f in in/*; do n=$((n + $(wc -l < "$f"))); printf '%s %s %s\n' "${f#in/}" "$(head -n 1 "$f")" "$n"; done \
    | jq -R -s '{clauses: [split("\n")[] | select(. != "") | split(" ") | {name: .[0], status: .[1], site: {line: (.[2] | tonumber)}}]}' > "$1"
GEN
    printf 'proven\n' > "$jr/in/a"; printf 'proven\n' > "$jr/in/b"; printf 'runtime\n' > "$jr/in/c"
    jgen() { (cd "$jr" && bash tools/gen.sh out.json); }
    jgen; jg add -A; jg commit -qm base; j0=$(jg rev-parse HEAD)
    jg checkout -q -b j1; printf 'x\n' >> "$jr/in/a"; jgen; jg commit -qam j1; j1=$(jg rev-parse HEAD)
    jg checkout -q "$j0"; jg checkout -q -b j2; printf 'x\ny\n' >> "$jr/in/b"; jg commit -qam 'j2 forgets out.json'; j2f=$(jg rev-parse HEAD)
    jgen; jg commit -qam 'j2 regenerates'; j2=$(jg rev-parse HEAD)
    jg checkout -q "$j0"; jg checkout -q -b j3; printf 'proven\n' > "$jr/in/0"; jgen; jg add -A; jg commit -qm j3; j3=$(jg rev-parse HEAD)
    jg checkout -q "$j0"; jg checkout -q -b j4; printf 'proven\n' > "$jr/in/d"; jgen; jg add -A; jg commit -qm j4; j4=$(jg rev-parse HEAD)
    json_train() {  # <heads...>: as attr_train
        jg reset -q --hard; jg clean -qfd; jg checkout -q --detach "$j0"
        local h; for h in "$@"; do BLITZ_REGEN_REGISTRY="$reg" jg merge -q --no-ff --no-edit "$h" >/dev/null 2>&1 || return 9; done
        (cd "$jr" && BLITZ_REGEN_REGISTRY="$reg" bash "$HERE/regen.sh" --train --stage pre --base "$j0" --onto "$j0" --heads "$*" out.json) 2>&1
    }
    git -C "$jr" show "$j0:out.json" > "$t/jo"; git -C "$jr" show "$j1:out.json" > "$t/ja"; git -C "$jr" show "$j2:out.json" > "$t/jb"
    if git merge-file -q -p "$t/ja" "$t/jo" "$t/jb" > /dev/null 2>&1; then bad "the control: two heads that move one line compose as text"; fi
    out=$(json_train "$j1" "$j2" "$j3") || bad "three heads that each committed their JSON document failed: $(tail -3 <<< "$out")"
    grep -q 'one of theirs' <<< "$out" || bad "heads that move one line of a JSON document did not take the fast path: $(tail -3 <<< "$out")"
    [ "$(jq -c '[.clauses[].site.line]' "$jr/out.json")" = '[1,3,6,7]' ] || bad "the regenerated document is not the merged tree's: $(jq -c . "$jr/out.json")"
    # A clause one head adds below a line another moves is at a line neither
    # committed: every head goes through its generator, and none is at fault.
    out=$(json_train "$j1" "$j4") || bad "a clause added below a moved line failed the train: $(tail -3 <<< "$out")"
    [ "$(grep -c "committed file is what its generators write" <<< "$out")" = 2 ] || bad "a clause added below a moved line was not asked of each head: $out"
    json_train "$j1" "$j2" "$j3" > /dev/null || true
    # Each way a document may say what the heads' do not, against the composition.
    cp "$jr/out.json" "$t/jgood"
    local edit
    for edit in '.clauses[2].site.line += 1' '.clauses[0].status = "runtime"' 'del(.clauses[1])' '.clauses |= reverse' '.clauses[1].site.col = 1' '.clauses += [.clauses[0]]' '.extra = null'; do
        jq "$edit" "$t/jgood" > "$jr/out.json"
        if (cd "$jr" && export BLITZ_REGEN_REGISTRY="$reg" && load_registry && composed_matches out.json "$j0" "$j1" "$j2" "$j3"); then
            bad "a JSON document with $edit is taken for the heads' own, composed"; fi
    done
    printf 'no json\n' > "$jr/out.json"
    if (cd "$jr" && export BLITZ_REGEN_REGISTRY="$reg" && load_registry && composed_matches out.json "$j0" "$j1") 2>/dev/null; then bad "what is no JSON composed"; fi
    out=$(json_train "$j1" "$j2f" "$j3") && bad "a head whose JSON document is not its generator's passed the train's regeneration"
    grep -q "head $(jg rev-parse --short "$j2f")" <<< "$out" || bad "the train did not name the head that forgot its JSON document: $(tail -3 <<< "$out")"
    [ "$(grep -c "committed file is what its generators write" <<< "$out")" = 2 ] || bad "a head at fault hid another's verdict: $out"

    # 10e. How many heads at once: one where the first left no figure or holds
    #      all there is, the jobs setting where memory allows it.
    local w
    for w in "- 1" "0 1" "999999999999 1" "1024 3"; do
        printf '%s\n' "${w% *}" > "$t/kb"
        out=$(REGEN_STAGE=$repo BLITZ_TEST_JOBS=3 attribute_width "$t/kb")
        [ "$out" = "${w#* }" ] || bad "a first head of ${w% *} KB gives a width of $out, not ${w#* }"
    done

    # 11. ROADMAP's open debts merge by slug, through the driver, in a real merge.
    local rm="$t/r/docs/ai/ROADMAP.md" ent
    ent() { printf -- '- `DEBT(%s)`: %s one\n  %s two\n' "$1" "${2:-$1}" "${2:-$1}"; }
    g checkout -q "$base"; g checkout -q -b rm-base; mkdir -p "$t/r/docs/ai"
    { printf '# Roadmap\n\n## Open debts\n\nEach has a marker.\n\n'; ent x; ent y; printf '\n  y three, after a blank line\n'; ent w
      printf '\n## Closed slugs\n\n- `a`\n'; } > "$rm"
    g add -A; g commit -qm rm-base
    rmb() { g checkout -q rm-base; g checkout -q -b "$1"; }
    rmb rm-close;  sed -i '/DEBT(x)/,/x two/d' "$rm"; printf -- '- `close-x`\n' >> "$rm"; g commit -qam close
    rmb rm-insert; sed -i '/^- `DEBT(y)/i - `DEBT(z)`: z one\n  z two' "$rm"; printf -- '- `other`\n' >> "$rm"; g commit -qam insert
    rmb rm-edit;   sed -i 's/^  x two$/  x two, edited/' "$rm"; g commit -qam edit
    rmb rm-edit2;  sed -i 's/^  x two$/  x two, edited otherwise/' "$rm"; g commit -qam edit2
    rmb rm-addq1;  printf '%s\n' "$(ent q one)" > "$t/q"; sed -i "/^- \`DEBT(w)/{r $t/q
N}" "$rm"; g commit -qam addq1
    rmb rm-addq2;  printf '%s\n' "$(ent q two)" > "$t/q"; sed -i "/^- \`DEBT(w)/{r $t/q
N}" "$rm"; g commit -qam addq2
    # Each merge below starts detached, so no branch moves under the next one.
    # 11a. Today's shape: one side closes x, the other inserts z next to it. By
    #     union (the old attribute) the merge is clean AND revives x — the control.
    g checkout -q --detach rm-close
    if g -c 'merge.blz-generated.driver=git merge-file --union %A %O %B' merge -q --no-ff --no-edit rm-insert >/dev/null 2>&1; then
        grep -q 'DEBT(x)' "$rm" || bad "the control: a union merge of a close and an adjacent insert no longer revives the closed entry"
    else bad "the control: the union merge conflicted"; g merge --abort 2>/dev/null || true; fi
    g checkout -q --detach -f rm-close
    if g merge -q --no-ff --no-edit rm-insert >/dev/null 2>&1; then
        grep -q 'DEBT(x)' "$rm" && bad "a debt one side closed came back when the other inserted an entry next to it"
        [ "$(grep -o '^- `DEBT([a-z]*' "$rm" | tr -d '\n')" = '- `DEBT(z- `DEBT(y- `DEBT(w' ] \
            || bad "the inserted entry is lost or misplaced (z before y): $(grep '^- `DEBT' "$rm" | tr '\n' ' ')"
        grep -q '^  y three, after a blank line$' "$rm" || bad "an entry's paragraph after a blank line was lost"
        grep -q '^- `close-x`$' "$rm" && grep -q '^- `other`$' "$rm" || bad "a line both sides added outside the entries was lost (the rest merges by union)"
    else bad "a close and an adjacent insert conflicted"; g merge --abort 2>/dev/null || true; fi
    # 11b. One side deletes an entry the other edited: it stays deleted.
    g checkout -q --detach rm-close
    if g merge -q --no-ff --no-edit rm-edit >/dev/null 2>&1; then
        grep -q 'DEBT(x)' "$rm" && bad "an entry one side deleted and the other edited came back"
    else bad "a delete against an edit conflicted"; g merge --abort 2>/dev/null || true; fi
    # 11c. Both sides edit one entry differently: a conflict, marked at that entry alone.
    g checkout -q --detach rm-edit
    if g merge -q --no-ff --no-edit rm-edit2 >/dev/null 2>&1; then bad "two different edits of one entry merged cleanly"
    else
        [ "$(grep -c '^<<<<<<< ' "$rm")" = 1 ] && awk '/^<<<<<<< /{f=1} f&&/DEBT\(y\)/{e=1} /^>>>>>>> /{f=0} END{exit e}' "$rm" \
            || bad "the conflict is not marked at the one entry both sides edited: $(cat "$rm")"
        g merge --abort 2>/dev/null || g reset -q --hard
    fi
    # 11d. Both sides add one slug differently: a conflict.
    g checkout -q --detach rm-addq1
    if g merge -q --no-ff --no-edit rm-addq2 >/dev/null 2>&1; then bad "one slug added differently on both sides merged cleanly"; fi
    g merge --abort 2>/dev/null || g reset -q --hard

    # 12. A pull request that holds another one's commits, merged after it: what both
    #     sides had is in two merge bases, and the change they share is made once
    #     (#1827). Asked in both orders of the bases' dates, since git names one first.
    local st sx sm sp son d1 d2 n
    at() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" g "${@:2}"; }
    put() { sed -i "$1" "$t/r/tools/$2"; }
    chain() {  # <kind> <path> <onto>: the declaration composed over the merges of <onto>..HEAD, on one line
        (cd "$t/r" && compose_chain_file "$1" "tools/$2" "$3" HEAD "$t/ch" && grep -v '^#' "$t/ch" | tr '\t\n' '  ')
    }
    g checkout -q -f "$base"; g checkout -q -b st-base
    printf '10 A\n20 B\n' > "$t/r/tools/work_budget_profile.txt"
    mkdir -p "$t/r/src"; printf 'fn g(a: *Arena)\n    unkept(a.destroy())\nend\n' > "$t/r/src/x.blz"
    printf '# h\nsrc/x.blz\tg\t1\tunkept(a.destroy())\t20\t0\n' > "$t/r/tools/unkept_scan.tsv"
    g add -A; at 2020-01-01T00:00:00Z commit -qm st-base; st=$(g rev-parse HEAD)
    for d1 in 2020-01-02 2020-01-04; do
        d2=2020-01-03
        # sx, the first pull request: +1%, A +2, g changed and its free rescanned, row 002 +30.
        g checkout -q --detach "$st"
        sed -i 's/^fn g(a: \*Arena)$/&\n    const n = 1/' "$t/r/src/x.blz"
        put 's/^200.0000$/202.0000/' work_budget.txt; put 's/^10 A/12 A/' work_budget_profile.txt
        put 's/\t20\t0$/\t22\t0/' unkept_scan.tsv; put 's/^rosetta\/002\t300/rosetta\/002\t330/' emission_record.tsv
        at "${d1}T00:00:00Z" commit -qam sx; sx=$(g rev-parse HEAD)
        # sm, what master did meanwhile: +0.5%, B +1.
        g checkout -q --detach "$st"
        put 's/^200.0000$/201.0000/' work_budget.txt; put 's/^20 B/21 B/' work_budget_profile.txt
        at "${d2}T00:00:00Z" commit -qam sm; sm=$(g rev-parse HEAD)
        # sp, the second: on master, with the first one's commits; row 003 +5 is its own.
        at 2020-01-05T00:00:00Z merge -q --no-ff --no-edit "$sx" >/dev/null 2>&1 || bad "a stacked pull request did not merge the first one"
        put 's/^rosetta\/003\t400/rosetta\/003\t405/' emission_record.tsv
        at 2020-01-05T00:00:00Z commit -qam sp; sp=$(g rev-parse HEAD)
        # Master takes the first, rescans g's free, then takes the second.
        g checkout -q --detach "$sm"
        at 2020-01-06T00:00:00Z merge -q --no-ff --no-edit "$sx" >/dev/null 2>&1 || bad "the first pull request did not merge"
        put 's/\t22\t0$/\t21\t0/' unkept_scan.tsv
        at 2020-01-07T00:00:00Z commit -qam rescan; son=$(g rev-parse HEAD)
        at 2020-01-08T00:00:00Z merge -q --no-ff --no-edit "$sp" >/dev/null 2>&1 || bad "the stacked pull request did not merge after the first"
        n=$(g merge-base --all "$son" "$sp" | wc -l | tr -d ' ')
        [ "$n" = 2 ] || bad "the control: the stacked merge has $n merge bases, not 2"
        out=$(chain ratio work_budget.txt "$son"); [ "$out" = "203.0100 " ] \
            || bad "a budget the stacked pull request did not touch is recomposed to $out, not 203.0100"
        out=$(chain counts work_budget_profile.txt "$son"); [ "$out" = "12 A 21 B " ] \
            || bad "a profile the stacked pull request did not touch is recomposed to $out, not 12 A 21 B"
        out=$(chain frees unkept_scan.tsv "$son" | cut -d ' ' -f5); [ "$out" = 21 ] \
            || bad "a rescan master made after the first pull request is undone by the second: $out, not 21"
        # The same by hand (\`blz regen\` on the merge).
        (cd "$t/r" && recompose_declared "$son" "$sp") > /dev/null 2>&1
        [ "$(value_of "$t/r/tools/work_budget.txt")" = 203.0100 ] || bad "\`blz regen\` composes the stacked merge's budget to $(value_of "$t/r/tools/work_budget.txt"), not 203.0100"
        g diff --quiet HEAD -- tools/work_budget.txt || bad "\`blz regen\` rewrites a budget the second pull request did not touch"
        g reset -q --hard
        # What the second changes itself still counts, once.
        g checkout -q --detach "$sp"; put 's/^203.0100$/206.0552/' work_budget.txt; put 's/\t22\t0$/\t23\t0/' unkept_scan.tsv
        at 2020-01-05T01:00:00Z commit -qam 'sp raises too'; sp=$(g rev-parse HEAD)
        g checkout -q --detach "$son"
        at 2020-01-08T00:00:00Z merge -q --no-ff --no-edit "$sp" >/dev/null 2>&1 || bad "the raising pull request did not merge"
        out=$(chain ratio work_budget.txt "$son"); [ "$out" = "206.0552 " ] || bad "the stacked pull request's own +1.5% composes to $out, not 206.0552"
        # Two rescans of a function that only the first pull request changed, which both sides have: neither's change.
        out=$(chain frees unkept_scan.tsv "$son" | cut -d ' ' -f5); [ "$out" = 23 ] || bad "two rescans after a change both sides have compose to '$out', not 23"
        # Its rows are its own: the one the first moved is not its to move again.
        out=$( (cd "$t/r" && guard_rows tools/emission_record.tsv rows:1:2-3 "$son" "$sp") 2>&1) || bad "the row guard failed the stacked pull request's own row: $out"
        put 's/^rosetta\/002\t330/rosetta\/002\t333/' emission_record.tsv
        out=$( (cd "$t/r" && guard_rows tools/emission_record.tsv rows:1:2-3 "$son" "$sp") 2>&1) \
            && bad "the row guard passed a row that only the first pull request, landed before, had changed"
        g reset -q --hard
        # Both in one batch: each head's change is over the heads before it, so the fast path holds.
        (cd "$t/r" && composed_matches tools/emission_record.tsv "$sm" "$sx" "$sp") || bad "a batch of a pull request and the one stacked on it did not compose to its record"
    done

    [ "$fail" = 0 ] || return 1
    green "✓ regen self-test: generated files merge and regenerate (identical changes too, and a change that a stacked pull request shares with the one below it once), the unkept scan's rows compose from the side whose free each is (a free's function changed on both sides conflicts), a head that did not commit what its generator writes is named though another head regenerated the file (and heads whose files compose to it take the fast path, a JSON document's by its facts: two that move one line do, a document changed in any other way does not), a hand-written one still conflicts, the budget composes (two identical declarations too) and fails outside ±1% both ways, a gate's pinned counts add each side's change, a moved baseline conflicts, an undeclared row fails, ROADMAP's open debts merge by slug (a closed one stays closed beside an insert; one entry written twice conflicts at that entry)"
}

case "${1:-}" in
    --merge-driver) shift; cmd_merge_driver "$@" ;;
    --pending) shift; cmd_pending "$@" ;;
    --train) shift; cmd_train "$@" ;;
    --attributes) cmd_attributes ;;
    --lint) cmd_lint ;;
    --self-test) cmd_self_test ;;
    "") cmd_local ;;
    *) sed -n '/^# Usage:/,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2 ;;
esac
