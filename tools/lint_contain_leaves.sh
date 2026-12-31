#!/usr/bin/env bash
#
# EVERY LEAF THAT REACHES THE KERNEL DECLARES, BESIDE ITS C BODY, WHAT IT ASKS.
#
# WHY. A binary installs its grant at startup (R73 C.2; lib/preamble.h,
# "Containment"): a Landlock ruleset admitting the rights its leaves need on the
# subtrees its grant names, and a seccomp ALLOWLIST of the system calls its
# leaves make. Neither is a list kept in the compiler. Each leaf declares them
# next to its C body — `#define __BLZ_SYS_<leaf>` (the system-call families it
# makes) and, for a leaf that takes a `@path`, `#define __BLZ_FS_<leaf>` (the
# Landlock rights it needs) — and codegen ORs the declarations of the leaves an
# entry reaches (src/codegen_contain.blz). A leaf without them would fail the C
# compile of the first program that calls it, against C its author never
# wrote; this fails `blz lint-preamble` instead, naming the leaf.
#
# WHAT. For every FFI leaf of std/ — an empty-body `fn` that
# CodeGen_is_ffi_builtin lists — whose declaration performs an effect:
#   - lib/preamble*.h defines `__BLZ_SYS_<name>`;
#   - when it takes a `@path`, `__BLZ_FS_<name>`, whose rights write (a right
#     that writes, truncates, makes, removes or moves an entry) exactly when
#     the declaration says `@writes` — the printed access and the installed
#     rights read the same fact;
# and every `__BLZ_SYS_` / `__BLZ_FS_` the headers define names such a leaf, so
# a declaration cannot outlive the leaf it describes.
#
# And for every effect of Effect_kind, `__BLZ_SC_EFFECT_<effect>` is exactly the
# union of the families the leaves performing it declare, and
# `__BLZ_SC_EFFECT_fs_READ` that of the fs leaves not marked `@writes`: what a
# program's own `@extern` binding is allowed for an effect its declaration
# performs (CodeGen_contain_extern_families). Derived, so a leaf whose families
# grow grows its effect's, and a binding is never allowed less than the
# runtime's own leaves of the effect it declares.
#
# And every parameter such a leaf marks `@path`, `@host` or `@exec` reaches the
# leaf check (R73 §3.5, C.3, D5) in its C body —
# `__blitz_leaf_path(<param>, …)` / `__blitz_leaf_host(<param>, …)` /
# `__blitz_leaf_exec(<param>, …)` — before anything reaches the kernel: the
# check that makes a denial the same on every platform is in every leaf because
# each one's body says so, never because a list here names the leaves.
#
# NON-VACUITY. The scan must find a realistic number of leaves, and
# `--self-test` adds a leaf with no declaration, a `@writes` leaf whose rights
# only read, an orphan declaration, an effect's families that drift from its
# leaves' (a family dropped from one effect, a leaf of another that gains one,
# an effect with no macro, a macro for no effect), a `@path` leaf whose body hands its path
# to the kernel unchecked, and an `@exec` leaf whose body hands its program to
# the shell unchecked, and requires each to be reported.
#
# Usage: tools/lint_contain_leaves.sh [repo-root]  |  --self-test [repo-root]
set -uo pipefail

SELF_TEST=0
if [ "${1:-}" = "--self-test" ]; then SELF_TEST=1; shift; fi
REPO="${1:-$(cd "$(dirname "$0")/.." && pwd)}"

# The names CodeGen_is_ffi_builtin lists, read off its body (comments stripped),
# wherever it is defined.
ffi_list() {
    local f
    f=$(grep -ls '^fn CodeGen_is_ffi_builtin(' "$REPO"/src/*.blz || true)
    [ -n "$f" ] || return 1
    awk '/^fn CodeGen_is_ffi_builtin/,/^end[[:space:]]*$/' $f | sed -e 's|//.*||' \
        | grep -oE '"[A-Za-z_][A-Za-z0-9_]*"' | tr -d '"' | sort -u
}

# One line per empty-body std/ declaration that performs an effect:
# `<name> <path:0|1> <writes:0|1> <path params> <host params> <exec params> <effects>`,
# the marks read off the `@path` / `@writes` / `@host` / `@exec` lines above it
# (the params and the effects comma-separated, `-` for no param).
leaves() {
    awk '
        /^@path\(/ || /^@writes\(/ || /^@host\(/ || /^@exec\(/ {
            if ($0 ~ /@path\(/) {
                p = 1
                m = $0; sub(/^.*@path\(/, "", m); sub(/\).*$/, "", m); gsub(/[ \t]/, "", m)
                pp = m
            }
            if ($0 ~ /@host\(/) {
                m = $0; sub(/^.*@host\(/, "", m); sub(/\).*$/, "", m); gsub(/[ \t]/, "", m)
                hp = m
            }
            if ($0 ~ /@exec\(/) {
                m = $0; sub(/^.*@exec\(/, "", m); sub(/\).*$/, "", m); gsub(/[ \t]/, "", m)
                ep = m
            }
            if ($0 ~ /@writes\(/) w = 1
            next
        }
        /^(pub )?fn [A-Za-z_]/ {
            line = $0; mp = p; mw = w; mpp = pp; mhp = hp; mep = ep; p = 0; w = 0; pp = ""; hp = ""; ep = ""
            if ((getline nxt) <= 0 || nxt !~ /^end[[:space:]]*$/) next
            if (line !~ /performs[ \t]+[a-z]/) next
            match(line, /fn [A-Za-z_][A-Za-z0-9_]*/)
            row = line; sub(/^.*performs[ \t]+/, "", row); gsub(/[ \t]/, "", row)
            print substr(line, RSTART + 3, RLENGTH - 3), mp, mw, (mpp == "" ? "-" : mpp), (mhp == "" ? "-" : mhp), (mep == "" ? "-" : mep), row
        }
    ' "$@"
}

# Every parameter of the leaf `$1` marked with the kind `$2` (path, host, exec),
# given as `$3` (comma-separated, `-` for none), reaches __blitz_leaf_<kind> in
# the body `$4`.
leaf_checked() {
    local name="$1" kind="$2" params="$3" body="$4" param bad=0
    for param in ${params//,/ }; do
        [ "$param" != - ] || continue
        if ! grep -qE "__blitz_leaf_$kind\([[:space:]]*$param[[:space:]]*," <<< "$body"; then
            echo "✗ $name marks '$param' @$kind, and its C body never hands it to the leaf check: \`__blitz_leaf_$kind($param, …)\` before the system call (R73 §3.5)"
            bad=1
        fi
    done
    return "$bad"
}

# The C body of the leaf `$1`: the line that defines it when that line closes
# it, else to the first line that is a lone `}`, comments stripped. A definition
# is known by its shape — `<words> $1(` from the first column, and no `;` ahead
# of its `{` as a prototype has — never by the word that gives it its linkage.
c_body() {
    awk -v n="$1" '
        !inb && $0 ~ "^(__BLZ_KEEPS\\()?[A-Za-z_][^(;=]*[^A-Za-z0-9_]" n "\\(" && $0 !~ /^[^{]*;/ { inb = 1; one = 1 }
        inb { c = $0; sub(/\/\/.*/, "", c); print c; if (c ~ /^}/ || (one && c ~ /\{.*}[[:space:]]*$/)) exit; one = 0 }
    ' "$HEADERS"/preamble*.h
}

# The names whose kernel declaration a recorded debt answers for: a
# `#define __BLZ_(SYS|FS)_<name>` in a run of defines whose comment block,
# directly above the run, carries a `DEBT(<slug>)` marker. lint-docs fails on
# a slug ROADMAP does not answer, so such a declaration is never silent.
debt_declared() {
    awk '
        /^[[:space:]]*\/\// { if (!incmt) { cmt = "" } incmt = 1; cmt = cmt $0; next }
        /^#define __BLZ_(SYS|FS)_/ {
            if (cmt ~ /DEBT\([a-z0-9-]+\)/) { n = $2; sub(/^__BLZ_(SYS|FS)_/, "", n); print n }
            incmt = 0; next
        }
        { incmt = 0; cmt = "" }
    ' "$HEADERS"/preamble*.h | sort -u
}

# The rights of `__BLZ_FS_<name>` as its define spells them, or nothing.
fs_rights() {
    grep -hE "^#define __BLZ_FS_$1[[:space:]]" "$HEADERS"/preamble*.h | sed -nE "1s/^#define __BLZ_FS_$1[[:space:]]+//p"
}

# The families the define `#define <macro> (…)` names, one `__BLZ_SC_<family>`
# per line, sorted, `NONE` left out; nothing for a macro no header defines.
families_of() {
    grep -hE "^#define $1[[:space:]]" "$HEADERS"/preamble*.h | head -1 \
        | sed -E "s/^#define $1[[:space:]]+//" | grep -oE '__BLZ_SC_[A-Z_]+' | grep -vx '__BLZ_SC_NONE' | sort -u || true
}

# The effects Effect_kind lists, one per line, read off its body.
effect_kinds() {
    awk '/^(pub )?fn Effect_kind\(/,/^end[[:space:]]*$/' "$REPO/src/effect_kinds.blz" \
        | grep -oE 'case [0-9]+ => return "[a-z]+"' | sed -E 's/.*"([a-z]+)"/\1/'
}

# Every effect's `__BLZ_SC_EFFECT_<effect>` is the union of the families the
# leaves performing it declare (`$1`: the leaves file, `$2`: the leaves the
# registry lists), and `__BLZ_SC_EFFECT_fs_READ` that of the fs leaves that are
# not `@writes` — what an `@extern` binding performing it is allowed
# (src/codegen_contain.blz, CodeGen_contain_extern_families).
effect_families_check() {
    local list="$1" ffi="$2" bad=0 e macro want have name path writes params hosts execs row
    local kinds; kinds=$(effect_kinds)
    if [ "$(wc -l <<< "$kinds")" -lt 5 ]; then
        echo "✗ read $(wc -l <<< "$kinds") effects off Effect_kind in src/effect_kinds.blz — the scan is reading nothing"
        return 1
    fi
    for e in $kinds fs_READ; do
        macro="__BLZ_SC_EFFECT_$e"
        want=""
        while read -r name path writes params hosts execs row; do
            [ -n "$name" ] || continue
            grep -qxF "$name" <<< "$ffi" || continue
            if [ "$e" = fs_READ ]; then
                [ "$writes" = 0 ] || continue
                case ",$row," in *",fs,"*) ;; *) continue ;; esac
            else
                case ",$row," in *",$e,"*) ;; *) continue ;; esac
            fi
            want="$want"$'\n'"$(families_of "__BLZ_SYS_$name")"
        done <<< "$list"
        want=$(grep -v '^$' <<< "$want" | sort -u || true)
        if ! grep -qE "^#define $macro[[:space:]]" "$HEADERS"/preamble*.h; then
            echo "✗ lib/preamble.h declares no \`$macro\`: what an @extern binding performing ${e%_READ} asks of the kernel — define it as ($(tr '\n' ' ' <<< "$want" | sed -E 's/ $//; s/ / | /g; s/^$/__BLZ_SC_NONE/'))"
            bad=1
            continue
        fi
        have=$(families_of "$macro")
        if [ "$want" != "$have" ]; then
            echo "✗ $macro is ($(tr '\n' ' ' <<< "$have" | sed -E 's/ $//; s/ / | /g; s/^$/__BLZ_SC_NONE/')), and the std/ leaves performing ${e%_READ} declare ($(tr '\n' ' ' <<< "$want" | sed -E 's/ $//; s/ / | /g; s/^$/__BLZ_SC_NONE/'))"
            bad=1
        fi
    done
    local d
    while read -r d; do
        [ -n "$d" ] || continue
        case " $(tr '\n' ' ' <<< "$kinds") fs_READ " in *" $d "*) ;; *)
            echo "✗ lib/ declares \`__BLZ_SC_EFFECT_$d\`, and Effect_kind has no effect '$d'"
            bad=1 ;;
        esac
    done < <(grep -hoE '^#define __BLZ_SC_EFFECT_[A-Za-z_]+' "$HEADERS"/preamble*.h | sed -E 's/^#define __BLZ_SC_EFFECT_//' | sort -u || true)
    return "$bad"
}

check() {
    local std_files="$1" bad=0 n=0 name path writes params hosts execs rights writes_rights body
    local ffi
    ffi=$(ffi_list) || { echo "✗ CodeGen_is_ffi_builtin is defined nowhere in src/*.blz"; return 1; }
    local seen=""
    local list; list=$(leaves $std_files)
    while read -r name path writes params hosts execs _; do
        [ -n "$name" ] || continue
        grep -qxF "$name" <<< "$ffi" || continue
        n=$((n + 1))
        seen="$seen $name"
        if ! grep -qE "^#define __BLZ_SYS_$name[[:space:]]" "$HEADERS"/preamble*.h; then
            echo "✗ $name performs an effect and declares no system-call families: add \`#define __BLZ_SYS_$name (<__BLZ_SC_* families>)\` beside its C body"
            bad=1
        fi
        if [ "$path" = 1 ] || [ "$hosts" != - ] || [ "$execs" != - ]; then
            body=$(c_body "$name")
            leaf_checked "$name" path "$params" "$body" || bad=1
            leaf_checked "$name" host "$hosts" "$body" || bad=1
            leaf_checked "$name" exec "$execs" "$body" || bad=1
        fi
        [ "$path" = 1 ] || continue
        rights=$(fs_rights "$name")
        if [ -z "$rights" ]; then
            echo "✗ $name takes a @path and declares no Landlock rights: add \`#define __BLZ_FS_$name (<__BLZ_LL_* rights>)\` beside its C body"
            bad=1
            continue
        fi
        writes_rights=0
        grep -qE '__BLZ_LL_(WRITE|WRITE_FILE|TRUNCATE|MAKE_[A-Z]+|REMOVE_[A-Z]+|REFER)\b' <<< "$rights" && writes_rights=1
        if [ "$writes" != "$writes_rights" ]; then
            if [ "$writes" = 1 ]; then
                echo "✗ $name is declared @writes but __BLZ_FS_$name only reads ($rights)"
            else
                echo "✗ $name is not declared @writes but __BLZ_FS_$name writes ($rights): mark it @writes, or narrow the rights"
            fi
            bad=1
        fi
    done <<< "$list"
    effect_families_check "$list" "$ffi" || bad=1
    # Every declaration names a leaf the scan found, or a recorded debt.
    local d debts
    debts=" $(debt_declared | tr '\n' ' ') "
    while read -r d; do
        [ -n "$d" ] || continue
        case "$debts" in *" $d "*) continue ;; esac
        case " $seen " in *" $d "*) ;; *)
            echo "✗ lib/ declares what '$d' asks of the kernel, and no std/ FFI leaf of that name performs an effect"
            bad=1 ;;
        esac
    done < <(grep -hoE '^#define __BLZ_(SYS|FS)_[A-Za-z_][A-Za-z0-9_]*' "$HEADERS"/preamble*.h \
               | sed -E 's/^#define __BLZ_(SYS|FS)_//' | sort -u || true)
    if [ "$n" -lt 30 ]; then
        echo "✗ found $n FFI leaves that perform an effect — the scan is reading nothing"
        bad=1
    fi
    LEAVES_FOUND=$n
    return "$bad"
}

HEADERS="$REPO/lib"
if [ "$SELF_TEST" = 1 ]; then
    T=$(mktemp -d "${TMPDIR:-/tmp}/lint_contain_leaves.XXXXXX")
    trap 'rm -rf "$T"' EXIT
    cp "$REPO"/lib/preamble*.h "$T/"
    printf '#define __BLZ_SYS_Ghost_leaf (__BLZ_SC_NONE)\n' >> "$T/preamble.h"
    cat > "$T/extra.blz" <<'EOF'
@path(path)
pub fn File_read(arena: *Arena, path: string) -> Result<string> performs fs
end

@path(path) @writes(path)
pub fn File_rawKind(path: string) -> i64 performs fs
end

@exec(program)
fn Process_rawStart(program: string, words: string) -> i64 performs proc
end
EOF
    HEADERS="$T"
    # A second File_read is harmless; File_rawKind now claims @writes over
    # rights that only stat; a leaf loses its declaration (Stdin_isEOF's); and
    # File_remove's body hands its path to the kernel unchecked, and
    # Net_connect's its host.
    sed -i '/^#define __BLZ_SYS_Stdin_isEOF /d' "$T"/preamble*.h
    # net's families lose the resolver's; a sync leaf gains a family its
    # effect's macro does not hold; time's macro is gone; one names no effect.
    sed -i 's/^#define __BLZ_SC_EFFECT_net .*/#define __BLZ_SC_EFFECT_net (__BLZ_SC_NET)/' "$T/preamble.h"
    sed -i 's/^#define __BLZ_SYS_blitz_spawn (\(.*\))$/#define __BLZ_SYS_blitz_spawn (\1 | __BLZ_SC_SLEEP)/' "$T"/preamble*.h
    sed -i '/^#define __BLZ_SC_EFFECT_time /d' "$T/preamble.h"
    printf '#define __BLZ_SC_EFFECT_bogus (__BLZ_SC_NONE)\n' >> "$T/preamble.h"
    # By the check alone, whatever Error follows it: the first of the two is File_remove's by its verb.
    sed -i 's/__blitz_leaf_path(path, &at, __BLZ_AT_LAST, where) != 0) \(return [^;]*__blitz_path_failure("remove"\)/0) \1/' "$T/preamble.h"
    sed -i 's/if (__blitz_leaf_host(host, h, sizeof h, __BLZ_HOST_NAME, where) != 0)/if (0)/' "$T/preamble.h"
    sed -i 's/if (__blitz_leaf_exec(program, prog, sizeof prog, where) != 0) return -1;/prog[0] = 0;/' "$T/preamble.h"
    OUT=$(check "$REPO/std/*.blz $T/extra.blz" 2>&1 || true)
    rc=0
    grep -q "Stdin_isEOF performs an effect and declares no system-call families" <<< "$OUT" || { echo "self-test: a leaf with no declaration was not reported"; rc=1; }
    grep -q "File_rawKind is declared @writes but __BLZ_FS_File_rawKind only reads" <<< "$OUT" || { echo "self-test: a @writes leaf with read-only rights was not reported"; rc=1; }
    grep -q "'Ghost_leaf'" <<< "$OUT" || { echo "self-test: an orphan declaration was not reported"; rc=1; }
    grep -q "File_remove marks 'path' @path, and its C body never hands it to the leaf check" <<< "$OUT" || { echo "self-test: a @path leaf that skips the leaf check was not reported"; rc=1; }
    grep -q "Net_connect marks 'host' @host, and its C body never hands it to the leaf check" <<< "$OUT" || { echo "self-test: a @host leaf that skips the leaf check was not reported"; rc=1; }
    grep -q "Process_rawStart marks 'program' @exec, and its C body never hands it to the leaf check" <<< "$OUT" || { echo "self-test: an @exec leaf that skips the leaf check was not reported"; rc=1; }
    grep -qF "__BLZ_SC_EFFECT_net is (__BLZ_SC_NET), and the std/ leaves performing net declare (__BLZ_SC_NET | __BLZ_SC_NET_RESOLVE)" <<< "$OUT" || { echo "self-test: an effect's macro missing a family its leaves declare was not reported"; rc=1; }
    grep -qF "__BLZ_SC_EFFECT_sync is (__BLZ_SC_THREAD), and the std/ leaves performing sync declare (__BLZ_SC_SLEEP | __BLZ_SC_THREAD)" <<< "$OUT" || { echo "self-test: a leaf whose families outgrow its effect's macro was not reported"; rc=1; }
    grep -qF "declares no \`__BLZ_SC_EFFECT_time\`" <<< "$OUT" || { echo "self-test: an effect with no macro was not reported"; rc=1; }
    grep -qF "declares \`__BLZ_SC_EFFECT_bogus\`, and Effect_kind has no effect 'bogus'" <<< "$OUT" || { echo "self-test: a macro for no effect was not reported"; rc=1; }
    [ "$rc" = 0 ] && echo "lint_contain_leaves self-test: ok"
    exit "$rc"
fi

if check "$REPO/std/*.blz"; then
    echo "✓ every std/ leaf that performs an effect declares its system-call families, and every @path leaf its Landlock rights, and every @path, @host and @exec leaf the leaf check ($LEAVES_FOUND leaves)"
    exit 0
fi
exit 1
