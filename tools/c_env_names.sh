#!/usr/bin/env bash
#
# THE NAMES THE C ENVIRONMENT OF EVERY EMITTED PROGRAM DEFINES — DERIVED.
#
# WHY. Every emitted program includes lib/preamble*.h, and with them the libc
# headers those pull in. A Blitz name is emitted into that C verbatim, so a name
# the environment already defines is a collision against C the author never
# wrote: `const errno: i64 = 1` is `i64 (*__errno_location ()) = 1;` once the
# preprocessor has run, and `fn strtol(n: i64)` is "conflicting types" against
# <stdlib.h>. The typechecker rejects such a name (T046), and it cannot read
# the headers, so the names come from here: this script asks the C toolchain of
# every environment a program is compiled in (native, and the wasm32-wasip1
# target's where its toolchain is present — ENVS below), and writes what they
# answer into src/c_env.blz, which the compiler imports.
#
# WHAT. Two classes, by where the collision happens:
#   R  an object-like macro that rewrites its name (`errno`, `EOF`, `linux`,
#      `st_mtime`). The preprocessor replaces it wherever it is written, so a
#      name of this class collides at EVERY site — a local, a field, a
#      parameter as much as a function. Read off `gcc -dM -E`.
#   F  a name the environment declares at file scope: a function, a variable,
#      a typedef or an enum constant the headers declare (`strtol`, `environ`,
#      `FILE`, `init_blitz`), a function-like macro (`isnan`, `strchr`), an
#      object-like macro that names itself (`stdin`). It collides only with a
#      declaration that is itself at file scope. The declared ones are found by
#      compiling the exact shape Blitz emits for a function — `long NAME(struct
#      Box*);` — for every identifier the preprocessed headers contain, in ONE
#      compile, and keeping the lines GCC rejects (by line number, so no
#      diagnostic wording is parsed). The same lines compiled with no
#      environment are the control: a line rejected there too is rejected for
#      the name itself (clang's rule for `main`), not for a declaration.
# A name C reserves for the implementation (`__x`, `_X`, any `__`) is left out:
# the parser rejects it as E_RESERVED_NAME before any of this is asked.
#
# And one more table, for FFI declarations (#92): the SIGNATURE of every
# function-like macro the runtime defines — a file that is not a system header —
# as the toolchain states it. A macro's parameters carry no type of their own,
# so a parameter's type is the one the C function it is passed to declares for
# that argument (`gcc -aux-info`), and the result's is the cast the expansion
# begins with: `#define Arena_allocScope(a) (Scope*)arena_alloc_aligned(a, …)`
# is `Scope*(Arena*)`. A part the definition does not state is `?`, and a
# variadic macro's list is `...`. These come from lib/ alone, so they do not
# merge across platforms: they must equal what this platform derives.
#
# And the WORDS of the runtime's macros (#2065): every identifier in the body of
# a `#define` of lib/preamble*.h, whatever platform or build defines it. Such a
# macro is expanded far below the headers that an `@extern` binds, so a macro of
# theirs with one of these names would be in it; the compiler puts each back
# (src/codegen_extern_names.blz). Read off the text of lib/ alone, so they too
# must equal what is derived.
#
# THE SET ONLY GROWS. Headers differ between platforms (gcc 13 / glibc 2.39 and
# gcc 16 / glibc 2.44 define different macros), and a program must mean the same
# thing on every platform Blitz builds on: a local named `linux` that compiles on
# one machine and not another is the defect this exists to prevent. So a
# regeneration MERGES what this platform defines into what the file already
# holds; `--fresh` starts over from this platform alone.
#
# The gate (`--check`, inside `blz lint-preamble`) fails when this platform
# defines a name src/c_env.blz does not hold, and prints each one; running this
# script on that platform and committing src/c_env.blz is the fix (where the
# WASI toolchain is absent the gate reads the native environment, says so, and
# fails under CI) — or, from a
# machine that is not that platform (a CI runner's report), `--merge FILE` with
# the reported lines, which adds exactly those entries. `--self-test`
# injects a macro and a declaration into the environment and requires both to be
# reported — and, where the WASI environment is read, a macro and a declaration
# only `__wasi__` sees — and requires each class of each environment to hold a
# realistic number of names, so an extraction that silently finds nothing fails.
#
# Usage:
#   tools/c_env_names.sh [--fresh] [repo-root]   regenerate src/c_env.blz
#   tools/c_env_names.sh --check [repo-root]     exit 1 listing missing names
#   tools/c_env_names.sh --merge FILE [repo-root] add the `R name` / `F name`
#                                                 lines a --check printed
#   tools/c_env_names.sh --self-test [repo-root]
set -uo pipefail
# One collation everywhere, so a regeneration on another machine reorders nothing.
export LC_ALL=C

MODE=write
case "${1:-}" in
    --check) MODE=check; shift ;;
    --self-test) MODE=selftest; shift ;;
    --fresh) MODE=fresh; shift ;;
    --merge) MODE=merge; MERGE_FROM="${2:?--merge needs the file holding the lines --check printed}"; shift 2 ;;
esac
REPO="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
OUT="$REPO/src/c_env.blz"
# shellcheck source=tools/cflags.sh
. "$REPO/tools/cflags.sh"

# The signature of each runtime function-like macro: input 1 is `gcc -aux-info`
# (one prototype per function), input 2 `gcc -E -dD` (every #define in place,
# under line markers; flag 3 marks a system header). Prints `S NAME SIG`.
macro_sigs() {
    awk '
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }

function reserved(n) { return n ~ /^__/ || n ~ /^_[A-Z]/ || n ~ /__/ }

# The C type the expansion `b` gives parameter `p`: the declared type of the
# first function argument that IS `p`.
function argtype(b, p,    i, c, depth, ident, arg, k, sf, si, ss) {
    depth = 0; ident = ""
    for (i = 1; i <= length(b); i++) {
        c = substr(b, i, 1)
        if (c ~ /[A-Za-z0-9_]/) { ident = ident c; continue }
        if (c == "(") { depth++; sf[depth] = ident; si[depth] = 0; ss[depth] = i + 1; ident = ""; continue }
        if ((c == "," || c == ")") && depth > 0) {
            arg = trim(substr(b, ss[depth], i - ss[depth]))
            k = sf[depth] SUBSEP si[depth]
            if (arg == p && sf[depth] != "" && (k in ptype)) return ptype[k]
            if (c == ",") { si[depth]++; ss[depth] = i + 1 } else depth--
            ident = ""
            continue
        }
        if (c != " " && c != "\t") ident = ""
    }
    return "?"
}

FNR == NR {
    line = $0
    sub(/^\/\*[^*]*\*\/ /, "", line)
    i = index(line, ");")
    j = index(line, " (")
    if (i == 0 || j == 0 || j > i) next
    head = substr(line, 1, j - 1)
    plist = substr(line, j + 2, i - j - 2)
    n = split(head, hw, /[ *]+/)
    name = hw[n]
    np = split(plist, ps, /, /)
    for (k = 1; k <= np; k++) {
        t = ps[k]
        gsub(/const /, "", t)
        sub(/[A-Za-z_][A-Za-z0-9_]*$/, "", t)
        gsub(/[ \t]/, "", t)
        ptype[name SUBSEP (k - 1)] = t
    }
    next
}

/^# [0-9]+ "/ {
    q = substr($0, index($0, "\"") + 1)
    file = substr(q, 1, index(q, "\"") - 1)
    flags = substr(q, index(q, "\"") + 1)
    sys = (flags ~ /(^| )3( |$)/) || (file ~ /^</)
    next
}

/^#define [A-Za-z_][A-Za-z0-9_]*\(/ {
    if (sys) next
    s = substr($0, 9)
    match(s, /^[A-Za-z_][A-Za-z0-9_]*/)
    name = substr(s, 1, RLENGTH)
    if (reserved(name)) next
    s = substr(s, RLENGTH + 2)
    k = index(s, ")")
    params = substr(s, 1, k - 1)
    body = trim(substr(s, k + 1))
    # The call-site form of the C function of the same name, which only adds
    # the caller'"'"'s site (lib/preamble.h, __BLZ_HERE) — last, or ahead of a
    # variadic tail (`String_concat_many(a, __BLZ_HERE, __VA_ARGS__)`): the
    # function is what a binding states, and its prototype is the one the
    # environment declares.
    if (body ~ ("^" name "[(][^()]*__BLZ_HERE[^()]*[)]$")) next
    if (params ~ /\.\.\./) { print "S " name " ..."; next }
    r = "?"
    if (match(body, /^\( *[A-Za-z_][A-Za-z0-9_]* *\* *\)/)) {
        r = substr(body, 2, RLENGTH - 2)
        gsub(/[ \t]/, "", r)
    }
    sig = r "("
    np = (trim(params) == "") ? 0 : split(params, pp, /,/)
    for (k = 1; k <= np; k++) {
        if (k > 1) sig = sig ","
        sig = sig argtype(body, trim(pp[k]))
    }
    print "S " name " " sig ")"
}
' "$1" "$2"
}

# The identifiers in the bodies of the runtime's macros, one `W MACRO NAME` a line.
# Literals, comments and numbers go first; a body may span lines.
macro_words() {
    cat "$REPO"/lib/preamble*.h | awk '
        { while (/\\$/ && (getline more) > 0) { sub(/\\$/, " "); $0 = $0 more } }
        /^[ \t]*#[ \t]*define[ \t]/ {
            sub(/^[ \t]*#[ \t]*define[ \t]+/, "")
            match($0, /^[A-Za-z0-9_]+/); m = substr($0, 1, RLENGTH); $0 = substr($0, RLENGTH + 1)
            gsub(/"(\\.|[^"\\])*"/, " "); gsub(/\/\*([^*]|\*[^\/])*\*\//, " "); sub(/\/\/.*/, "")
            gsub(/[^A-Za-z0-9_]+/, " ")
            n = split($0, w, " ")
            for (i = 1; i <= n; i++) if (w[i] ~ /^[A-Za-z_]/) print "W " m " " w[i]
        }' | sort -u
}

# The C environments a Blitz program is compiled in, each read the same way:
#   native  gcc against this machine's libc — every build but a target's
#   wasi    clang against the WASI sysroot — `--target=wasm32-wasip1`
#           (tools/wasi_toolchain.sh finds it, as the build does)
# A name either defines collides in the build that defines it, so the table
# holds the union. The WASI environment is read wherever its toolchain is
# present: wasi-libc defines names glibc does not (`creat64` and `ENOTCAPABLE`
# as rewriting macros, `strtoimax` and `optreset` at file scope), and a Blitz
# name the native headers leave free would pass T046 and fail in clang for that
# target only. Where the
# toolchain is absent the environment is not read, the gate says so, and under
# CI (which installs it) that is a failure. The runtime macro signatures are the
# native environment's alone: they come from lib/, not from a libc.
ENVS="native"
WASI_NOTE=""
# shellcheck source=tools/wasi_toolchain.sh
. "$REPO/tools/wasi_toolchain.sh"
. "$REPO/tools/unchecked.sh"
blz_wasi_toolchain 0
if [ -z "$WASI_MISSING" ]; then
    ENVS="native wasi"
else
    WASI_NOTE="the wasm32-wasip1 C environment was NOT read here: it needs $WASI_MISSING"
fi

# env_cc ENV: the compiler command of environment ENV in CC, and in LIMIT its
# flag for reporting every error rather than stopping at a count.
env_cc() {
    case "$1" in
        native) CC=(gcc); LIMIT="-fmax-errors=0" ;;
        wasi)   CC=("$WASI_CLANG" "--target=wasm32-wasip1" "--sysroot=$WASI_SYSROOT_DIR"); LIMIT="-ferror-limit=0" ;;
    esac
}

# derive DIR ENV -> DIR/derived.txt, one "R name" / "F name" per line, sorted,
# for environment ENV (native or wasi); and, for native, DIR/macro_sigs.txt,
# one "S name sig" per runtime function-like macro.
# EXTRA_ENV_C is appended to the probed environment (the self-test's injection).
derive() {
    local dir="$1" env="$2"
    local CC LIMIT
    env_cc "$env"
    # The environment of a build whose stops the driver names (`blz run`, `blz
    # test`: BLZ_CCHAIN, tools/stop_chain.sh) is the plain one plus the runtime's
    # chain recorder and the headers it includes, so that is the one read: a
    # name that compiled alone and collided under `blz run` is the same defect.
    {
        printf '#define BLITZ_STOP_CHAIN 1\n#define __BLZ_CALLS\n#include "preamble.h"\n#include "preamble_user_ffi.h"\n'
        [ -n "${EXTRA_ENV_C:-}" ] && printf '%b\n' "$EXTRA_ENV_C"
    } > "$dir/env.c"
    if ! LC_ALL=C "${CC[@]}" $BLZ_CSEM -I "$REPO/lib" -dM -E "$dir/env.c" -o "$dir/macros.txt" 2> "$dir/cpp.err"; then
        echo "✗ ${CC[0]} ($env) could not preprocess lib/preamble.h:" >&2
        cat "$dir/cpp.err" >&2
        return 1
    fi
    # `#define NAME BODY` / `#define NAME(ARGS) BODY`.
    awk '
        /^#define / {
            line = substr($0, 9)
            match(line, /^[A-Za-z_][A-Za-z0-9_]*/)
            name = substr(line, 1, RLENGTH)
            rest = substr(line, RLENGTH + 1)
            if (name ~ /^__/ || name ~ /^_[A-Z]/ || name ~ /__/) next
            if (substr(rest, 1, 1) == "(") { print "F " name; next }
            sub(/^[ \t]+/, "", rest); sub(/[ \t]+$/, "", rest)
            # `#define stdin (stdin)` (wasi-libc) names itself as surely as
            # `#define stdin stdin` (glibc): a parenthesized declarator is still
            # the declarator, so the name collides only at file scope.
            while (rest ~ /^\(.*\)$/ && rest != "()") { rest = substr(rest, 2, length(rest) - 2); sub(/^[ \t]+/, "", rest); sub(/[ \t]+$/, "", rest) }
            if (rest == name) print "F " name; else print "R " name
        }' "$dir/macros.txt" > "$dir/macro_classes.txt"
    awk '{print $2}' "$dir/macro_classes.txt" | sort -u > "$dir/macro_names.txt"
    grep -E '^#define ' "$dir/macros.txt" | sed -E 's/^#define ([A-Za-z0-9_]+).*/\1/' | sort -u > "$dir/all_macro_names.txt"

    # Every identifier the preprocessed environment contains is a candidate; a
    # macro is classified above (and would expand inside the probe), a reserved
    # name is never an author's.
    LC_ALL=C "${CC[@]}" $BLZ_CSEM -I "$REPO/lib" -E -P "$dir/env.c" -o "$dir/env.i" 2>/dev/null
    grep -oE '[A-Za-z_][A-Za-z0-9_]*' "$dir/env.i" | grep -vE '^__|^_[A-Z]|__' | sort -u \
        | comm -23 - "$dir/all_macro_names.txt" > "$dir/candidates.txt"
    local header=3
    {
        printf '#define BLITZ_STOP_CHAIN 1\n#define __BLZ_CALLS\n#include "preamble.h"\n#include "preamble_user_ffi.h"\n'
        [ -n "${EXTRA_ENV_C:-}" ] && printf '%b\n' "$EXTRA_ENV_C"
    } > "$dir/probe.c"
    header=$(( $(wc -l < "$dir/probe.c") + 1 ))
    printf 'struct BlzProbe;\n' >> "$dir/probe.c"
    sed 's/.*/long &(struct BlzProbe* p);/' "$dir/candidates.txt" >> "$dir/probe.c"
    LC_ALL=C "${CC[@]}" $BLZ_CSEM -I "$REPO/lib" -fsyntax-only "$LIMIT" "$dir/probe.c" 2> "$dir/probe.err"
    # The control: the same declarations with no environment before them. A
    # line rejected there too is rejected for what the compiler makes of the
    # name itself — clang holds `main` to its own signature — not for anything
    # the environment declares, so it is not this environment's name.
    printf 'struct BlzProbe;\n' > "$dir/control.c"
    sed 's/.*/long &(struct BlzProbe* p);/' "$dir/candidates.txt" >> "$dir/control.c"
    LC_ALL=C "${CC[@]}" $BLZ_CSEM -fsyntax-only "$LIMIT" "$dir/control.c" 2> "$dir/control.err"
    # The candidate on probe line L is candidates.txt line L - header; on
    # control line L, line L - 1.
    grep -oE '^[^:]*control\.c:[0-9]+:[0-9]+: error' "$dir/control.err" \
        | sed -E 's/.*control\.c:([0-9]+):.*/\1/' | sort -un \
        | awk 'NR == FNR { if ($1 > 1) skip[$1 - 1] = 1; next } (FNR in skip) { print }' \
            - "$dir/candidates.txt" > "$dir/compiler_own.txt"
    grep -oE '^[^:]*probe\.c:[0-9]+:[0-9]+: error' "$dir/probe.err" \
        | sed -E 's/.*probe\.c:([0-9]+):.*/\1/' | sort -un \
        | awk -v h="$header" 'NR == FNR { if ($1 > h) want[$1 - h] = 1; next } (FNR in want) { print }' \
            - "$dir/candidates.txt" \
        | grep -vxF -f "$dir/compiler_own.txt" | sed 's/^/F /' > "$dir/declared.txt"
    cat "$dir/macro_classes.txt" "$dir/declared.txt" | sort -u > "$dir/derived.txt"

    [ "$env" = native ] || return 0
    LC_ALL=C gcc $BLZ_CSEM -I "$REPO/lib" -fsyntax-only -aux-info "$dir/aux.txt" "$dir/env.c" 2>/dev/null
    LC_ALL=C gcc $BLZ_CSEM -I "$REPO/lib" -E -dD "$dir/env.c" -o "$dir/dd.txt" 2>/dev/null
    macro_sigs "$dir/aux.txt" "$dir/dd.txt" | sort -u > "$dir/macro_sigs.txt"
}

# derive_all DIR: every environment of ENVS derived into DIR/<env>/, their
# union in DIR/derived.txt (collapse makes a name R where any rewrites it), and
# the native environment's runtime macro signatures in DIR/macro_sigs.txt.
derive_all() {
    local dir="$1" env
    for env in $ENVS; do
        mkdir -p "$dir/$env"
        derive "$dir/$env" "$env" || return 1
    done
    for env in $ENVS; do cat "$dir/$env/derived.txt"; done | collapse > "$dir/derived.txt"
    { cat "$dir/native/macro_sigs.txt"; macro_words; } > "$dir/macro_sigs.txt"
}

# The runtime macro signatures src/c_env.blz holds, as "S name sig", and the words, as "W macro name".
held_sigs() {
    [ -f "$OUT" ] || return 0
    sed -nE 's/^[[:space:]]*m\.insert\("([A-Za-z0-9_]+)", "([^"]*)"\).*/S \1 \2/p' "$OUT" | sort -u
    sed -nE 's/^    return "([A-Za-z0-9_ ;]+)"\.split\(arena, ";"\)$/\1/p' "$OUT" | tr ';' '\n' | awk '{ for (i = 2; i <= NF; i++) print "W " $1 " " $i }'
}

# The entries src/c_env.blz holds, as "R name" / "F name".
held() {
    [ -f "$OUT" ] || return 0
    sed -nE 's/^[[:space:]]*case "([A-Za-z0-9_]+)" => return C_ENV_REWRITES$/R \1/p; s/^[[:space:]]*case "([A-Za-z0-9_]+)" => return C_ENV_FILE_SCOPE$/F \1/p' "$OUT"
}

# One class per name: R wherever any platform rewrites it.
collapse() {
    sort -u | awk '{ if (!($2 in c) || $1 == "R") c[$2] = $1 } END { for (n in c) print c[n] " " n }' | sort -k2
}

# How many functions the names are divided among, and what of a name chooses its own
# (write_file emits the same sum in Blitz): its first byte, its last and its length. Over the
# 4,435 names of 2026-12 a function has 35, and none more than 57.
GROUPS_OF=128
GROUP_AWK='BEGIN { for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i }
    function group(n) { return (ord[substr(n, 1, 1)] * 58 + ord[substr(n, length(n))] * 61 + length(n)) % of }'

write_file() {
    local entries="$1" sigs="$2" nr nf ns nw
    nr=$(grep -c '^R ' <<< "$entries" || true)
    nf=$(grep -c '^F ' <<< "$entries" || true)
    ns=$(grep -c '^S ' <<< "$sigs" || true)
    nw=$(grep -c '^W ' <<< "$sigs" || true)
    {
        cat <<'HDR'
// GENERATED by tools/c_env_names.sh — do not edit by hand; run the script.
//
// The names the C environment of every emitted program defines: the macros
// and file-scope declarations of lib/preamble*.h and the libc headers they
// include, on every platform this file was generated on (it only grows).
// TypeChecker_check_c_name rejects an author's name found here (T046):
// C_ENV_REWRITES at every site, C_ENV_FILE_SCOPE at a file-scope declaration.
// `blz lint-preamble` fails when the platform defines a name this file lacks.
// C_env_runtime_macros holds the signature of each function-like macro the
// runtime defines, which an FFI declaration of one is checked against.
//
// CEnv_macro_words holds the words of the runtime's macros.
//
// Defines: C_env_class, C_env_runtime_macros, CEnv_macro_words

// An object-like macro that rewrites its name: it collides wherever written.
pub const C_ENV_REWRITES: i64 = 1
// A name declared at file scope (or a function-like / self-naming macro).
pub const C_ENV_FILE_SCOPE: i64 = 2

@doc(
    purpose: "The class of @field(name) among the names the C environment of every emitted program defines — C_ENV_REWRITES or C_ENV_FILE_SCOPE — or 0 when it defines none of that name."
    why: "Derived from the toolchain by tools/c_env_names.sh rather than recalled: the headers define thousands of names, differ by platform, and a hand list held the fifty somebody had met."
    why: "Code and not a table made at the start of each run: a small program asks of a few names, and a table of all of them cost it more than the rest of the typechecker's start. A name is compared with those of its own group alone."
)
pub fn C_env_class(name: string) -> i64
    if name.length == 0 return 0 end
    const first: i64 = name[0]
    const last: i64 = name[name.length - 1]
HDR
        printf '    match (first * 58 + last * 61 + name.length) %% %d\n' "$GROUPS_OF"
        awk -v of="$GROUPS_OF" "$GROUP_AWK"'
            $1 != "R" && $1 != "F" { next }
            { g = group($2); rows[g] = rows[g] "        case \"" $2 "\" => return " ($1 == "R" ? "C_ENV_REWRITES" : "C_ENV_FILE_SCOPE") "\n" }
            END {
                for (g = 0; g < of; g++) if (g in rows) printf "        case %d => return CEnv_class_%d(name)\n", g, g
                print "        case _ => return 0\n    end\nend"
                for (g = 0; g < of; g++) if (g in rows)
                    printf "\nfn CEnv_class_%d(name: string) -> i64\n    match name\n%s        case _ => return 0\n    end\nend\n", g, rows[g]
            }' <<< "$entries"
        cat <<'HDR'

@doc(
    purpose: "The signature of each function-like macro the runtime defines, `RET(T1,T2)` in C spellings — `?` for a part its definition does not state, `...` for a variadic one."
    why: "An FFI declaration binds a C implementation and nothing checks it but this: a macro's parameters carry no type, so each is read off the C function the expansion passes it to, and the result off the cast the expansion begins with (tools/c_env_names.sh)."
)
pub fn C_env_runtime_macros(arena: *Arena) -> HashMap<string, string>
HDR
        printf '    mut m: HashMap<string, string> = HashMap.new(arena, %d)\n' $(( ns * 2 + 2 ))
        awk '$1 == "S" { printf "    m.insert(\"%s\", \"%s\")\n", $2, $3 }' <<< "$sigs"
        printf '    return m\nend\n'
        cat <<'HDR'

@doc(
    purpose: "The macros of the runtime's, each with every identifier in its body, as `<macro> <identifier> ...`."
    why: "Such a macro is expanded after the headers that an `@extern` binds, so where the program writes its name these are the program's as much as those its own text writes (codegen_extern_names.blz). Read off the text of lib/ (tools/c_env_names.sh)."
)
pub fn CEnv_macro_words(arena: *Arena) -> Vec<string>
HDR
        printf '    return "%s".split(arena, ";")\nend\n' "$(awk '$1 == "W" { if ($2 != m) { printf "%s%s", (m == "" ? "" : ";"), $2; m = $2 } printf " %s", $3 }' <<< "$sigs")"
    } > "$OUT"
    echo "src/c_env.blz: $nr rewriting macros, $nf file-scope names, $ns runtime macro signatures, $nw words of runtime macros"
}

# check -> prints the names this platform defines that the file lacks (or holds
# only as F while this platform rewrites them); returns 1 when there are any.
check() (
    local tmp env
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    derive_all "$tmp" || { rm -rf "$tmp"; return 1; }
    # Each environment on its own: one whose extraction silently found nothing
    # would otherwise hide behind the other's names.
    for env in $ENVS; do
        local nr nf
        nr=$(grep -c '^R ' "$tmp/$env/derived.txt" || true)
        nf=$(grep -c '^F ' "$tmp/$env/derived.txt" || true)
        if [ "$nr" -lt 300 ] || [ "$nf" -lt 300 ]; then
            echo "✗ the $env C-environment derivation found only $nr rewriting macro(s) and $nf file-scope name(s) — the extraction broke, so nothing would be checked"
            rm -rf "$tmp"
            return 1
        fi
    done
    local have merged missing ns nw sigdiff fail=0
    have=$(held | collapse)
    merged=$( { printf '%s\n' "$have"; cat "$tmp/derived.txt"; } | grep . | collapse )
    missing=$(comm -13 <(printf '%s\n' "$have" | grep . | sort) <(printf '%s\n' "$merged" | sort))
    ns=$(grep -c '^S ' "$tmp/macro_sigs.txt" || true)
    nw=$(grep -c '^W ' "$tmp/macro_sigs.txt" || true)
    sigdiff=$(diff <(held_sigs) "$tmp/macro_sigs.txt" | grep -E '^[<>] ' || true)
    # Each name in its own group, or C_env_class doesn't find it.
    if ! (OUT_IS="$OUT" sigs=$(held_sigs); OUT="$tmp/c_env.blz"; write_file "$have" "$sigs" >/dev/null; cmp -s "$OUT" "$OUT_IS"); then
        echo "✗ src/c_env.blz isn't what tools/c_env_names.sh writes of the names it holds: a name in another group than its own is not found (C_env_class). Run the script."
        fail=1
    fi
    rm -rf "$tmp"
    if [ -n "$missing" ]; then
        echo "✗ this platform's C environments ($ENVS) define names src/c_env.blz does not hold (T046 would let them reach the C compiler):"
        printf '%s\n' "$missing" | sed 's/^/    /'
        echo "  Run tools/c_env_names.sh on this platform and commit src/c_env.blz (the set only grows),"
        echo "  or put the lines above in a file and run tools/c_env_names.sh --merge <file>."
        fail=1
    fi
    if [ "$nw" -lt 500 ]; then
        echo "✗ the words of the runtime's macros are only $nw — the extraction broke, so a header's macro would reach those left out"
        fail=1
    fi
    if [ "$ns" -lt 20 ]; then
        echo "✗ the runtime-macro derivation found only $ns signature(s) — the extraction broke, so no FFI declaration of a macro would be checked"
        fail=1
    fi
    if [ -n "$sigdiff" ]; then
        echo "✗ src/c_env.blz's runtime macro signatures (S) or words (W) differ from the ones lib/ defines (< held, > derived):"
        printf '%s\n' "$sigdiff" | sed 's/^/    /'
        echo "  Run tools/c_env_names.sh and commit src/c_env.blz."
        fail=1
    fi
    if [ -n "$WASI_NOTE" ]; then
        blz_part_unchecked "src/c_env.blz against the wasm32-wasip1 C environment" "$WASI_MISSING" || fail=1
    fi
    return $fail
)

case "$MODE" in
    write|fresh)
        tmp=$(mktemp -d)
        trap 'rm -rf "$tmp"' EXIT
        derive_all "$tmp" || { rm -rf "$tmp"; exit 1; }
        [ -n "$WASI_NOTE" ] && echo "⚠ $WASI_NOTE; regenerating from the native environment and what the file already holds" >&2
        if [ "$MODE" = write ]; then
            entries=$( { held; cat "$tmp/derived.txt"; } | collapse )
        else
            entries=$(collapse < "$tmp/derived.txt")
        fi
        sigs=$(cat "$tmp/macro_sigs.txt")
        rm -rf "$tmp"
        write_file "$entries" "$sigs"
        ;;
    check)
        check
        ;;
    merge)
        extra=$(grep -oE '^[[:space:]]*[RF] [A-Za-z_][A-Za-z0-9_]*[[:space:]]*$' "$MERGE_FROM" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')
        if [ -z "$extra" ]; then
            echo "✗ $MERGE_FROM holds no 'R name' / 'F name' line" >&2
            exit 1
        fi
        write_file "$( { held; printf '%s\n' "$extra"; } | collapse )" "$(held_sigs)"
        ;;
    selftest)
        out=$(EXTRA_ENV_C='#define blz_selftest_rewrite (1 + 1)\nint blz_selftest_decl(int);\n#define blz_selftest_alloc(a, n) (Arena*)arena_alloc_aligned(a, n, 8)' check 2>&1)
        grep -q "R blz_selftest_rewrite" <<< "$out" || { echo "✗ self-test: an injected rewriting macro was not reported"; echo "$out"; exit 1; }
        grep -q "F blz_selftest_decl" <<< "$out" || { echo "✗ self-test: an injected file-scope declaration was not reported"; echo "$out"; exit 1; }
        # The macro's parameters take the types arena_alloc_aligned declares
        # for the arguments they are passed as; its result is its cast.
        grep -q "> S blz_selftest_alloc Arena\*(Arena\*,int64_t)" <<< "$out" || { echo "✗ self-test: an injected runtime macro's signature was not derived"; echo "$out"; exit 1; }
        # A name only the WASI environment defines is reported too: the
        # derivation reads that environment, not the native one twice.
        if [[ " $ENVS " == *" wasi "* ]]; then
            out=$(EXTRA_ENV_C='#ifdef __wasi__\n#define blz_selftest_wasi_rewrite 7\nint blz_selftest_wasi_decl(int);\n#endif' check 2>&1)
            grep -q "R blz_selftest_wasi_rewrite" <<< "$out" || { echo "✗ self-test: a rewriting macro only the WASI environment defines was not reported"; echo "$out"; exit 1; }
            grep -q "F blz_selftest_wasi_decl" <<< "$out" || { echo "✗ self-test: a declaration only the WASI environment makes was not reported"; echo "$out"; exit 1; }
        fi
        echo "c_env_names self-test: ok ($ENVS)"
        ;;
esac
