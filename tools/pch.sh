# Sourced, never executed: the precompiled runtime header.
#
# WHY. Every program Blitz emits begins with `#include <preamble.h>`, and the C
# compiler parses the whole runtime — lib/preamble.h and the ~190 libc headers
# it pulls in, 1.3 MB — for every compile of every program. On `fn main()
# println(1) end` that parse is about a third of `blz run`'s compile: 115 → 78
# ms with a precompiled header under gcc, and on rosetta/010_state_machine 161
# → 125 ms with gcc and 131 → 85 ms with clang (-O0 with run's own flags,
# minima of 30 runs, #391 rule 4).
#
# WHAT IS PRECOMPILED is the unit's PREFIX: its text up to and including its
# `#include <preamble.h>` — the generator's banner and whatever macros the unit
# defines before the runtime (a `--trace` build's `#define BLITZ_TRACE 1`). The
# compile then names that prefix with `-include`, and gcc and clang alike read
# the `prefix.h.gch` beside it instead of the text. The unit's own copy of those
# lines follows: an identical macro redefinition is no redefinition, and its
# `#include <preamble.h>` finds, ahead of lib/, a stub in the cache directory
# that is empty once the header's include guard is defined — which the
# precompiled prefix defines. Without the stub the unit's include reopens the
# 368 KB header only to skip it to its `#endif`, and gcc pays for that skip:
# 99.1 → 93.4 ms on `println(1)` (clang knows from its .pch that the guard
# covers the file and never reopens it). When the .gch is NOT used — gcc
# refusing it — the stub, its guard still undefined, reads the real header with
# `#include_next`, so the stub is never what a compile depends on. The guard's
# name is read off the header, not spelled here. Precompiling the
# prefix rather than the header is what makes clang usable at all: clang reads
# a precompiled header BEFORE the unit's first line, so a header-only one would
# be read without the macros the unit defines first — a traced build would lose
# its trace. gcc refuses such a .gch instead of misusing it, and read the
# header as text for every traced unit; now each prefix has its own.
#
# The compiler uses a .gch it finds without re-reading what it stands for — a
# `#error` added to preamble.h compiled clean through a stale one (CLI.md,
# BLITZ_CCACHE). So the cache is never trusted by name alone:
#   * KEYED by everything the compiler folds into it that the command line
#     decides — the compiler itself, the flags that change what the header
#     means (optimization level, -g, -D macros, the semantic flags), the
#     warnings the caller names, the runtime directory and the prefix's text: a different key is a different
#     directory, never a reuse. The prefix stored there is compared with the
#     unit's before use, so a collision of the checksum is a miss, not a
#     wrong header;
#   * VALID only while every file it was built from is the file it was: the
#     compiler lists every header it read (-MD), the runtime's and libc's
#     alike; that list, the compiler driver and gcc's cc1 are stat-ed (inode,
#     size, and the times of the last write and the last change, to the
#     nanosecond) when it is built and again before each use, and any difference — newer, OLDER, or gone — rebuilds
#     it. Older matters: a package manager installs a new libc or compiler with
#     the timestamps it was built with, which can predate the cache. A program
#     can set back the time of a write, and not that of a change. clang checks
#     size and time of write itself, and stops with an error on a header that
#     fails it rather than reading the text;
#   * CHECKED BEFORE THE COMPILE that reads it, so an edit between the two is
#     not seen here and stops clang there. So a compile that fails with it is
#     asked again of the text, which is what is reported (blz_pch_compile);
#   * WRITTEN atomically (a temporary in the same directory, then rename), so
#     a parallel test worker never reads a half-written one, and the prefix
#     file is created once and never rewritten — clang records its timestamp;
#   * OPTIONAL: when it cannot be built or checked, the caller compiles as it
#     always did, reading the header;
#   * THE SAME OBJECT, where a gate takes this road instead of the text: the
#     code a compiler writes behind a precompiled header is measured, not
#     assumed (tools/pch_same.py). Two variables serve it, both unset outside
#     `blz check` and that tool: what is asked is noted in the file BLZ_PCH_USED
#     names, so the check can hold it to the record, and kept in the directory
#     BLZ_PCH_UNITS names, so the tool compares the gate's own units. The gate
#     says who it is in BLZ_PCH_ROAD; one that does not is no row's, and fails. `blz run` and `blz test` are no such road: what they build this way
#     is the program a user gets, and it is what their tests judge.
#   * SWEPT: an entry one of whose inputs no longer exists can never be valid
#     again — a compiler that was a test's temporary wrapper, a version a
#     package update removed, a runtime directory deleted with its worktree —
#     and each one is ~17 MB, so every build of an entry first deletes those.
#     Only a build pays for the sweep; a compile that finds its entry valid
#     does not.
#
# THE HEADER'S OWN WARNINGS are the entry's. The front end judges the header
# where it reads it, and a compile that reads the entry never does: a `n < u` of
# two signs or a `printf(s)` in the runtime, an error in every unit compiled as
# text under -Werror=, passed in silence (one the optimizer finds in a runtime
# function is reported by the unit that uses it, either way). So the entry is
# built under the -W flags the caller names, and a header that breaks one has no
# entry: every unit is compiled as text and fails as it always did. A caller that
# names none has the header built with -w, and is told nothing of its warnings.
#
# What it does NOT cover: validity is what stat says of a file, not its text. A
# header changed while the machine's clock is set back to the moment of its last
# change, or on a file system that keeps no change time, would not be noticed.

# What says that a file is the one it was, for each worker's shell too.
export BLZ_PCH_STAT='%i %s %.9Y %.9Z %n'
# clang may abort on a header edited under it, and would leave its report in TMPDIR.
export BLZ_PCH_QUIET=-fno-crash-diagnostics

# What is kept, this header and the units both, is kept for a toolchain as it comes: the C compiler is itself
# what compiles, it names no file of flags of its own, and none of these is set, by which the environment
# changes what it, the linker or their loader reads. Else a program is compiled from its text alone: what a
# script or another program that starts the compiler adds to it, and what that depends on, is in no key.
# tools/run/units.blz has the same rule and the same list.
export BLZ_ASKED_BESIDES="CPATH C_INCLUDE_PATH LIBRARY_PATH SOURCE_DATE_EPOCH CCC_OVERRIDE_OPTIONS CLANG_NO_DEFAULT_CONFIG COMPILER_PATH LLVM_OVERRIDE_PRODUCER GNUTARGET LDEMULATION LD_RUN_PATH SDKROOT GCC_EXEC_PREFIX LD_LIBRARY_PATH LD_PRELOAD LD_AUDIT"

# blz_pch_as_it_comes <cc>: whether that is so.
blz_pch_as_it_comes() {
    local v path said
    for v in $BLZ_ASKED_BESIDES; do [ -z "${!v:-}" ] || return 1; done
    path=$(command -v "$1") || return 1
    said=$'\n'$(LC_ALL=C "$1" '-###' -x c -c /dev/null -o /dev/null 2>&1 < /dev/null)
    case "$said" in
    *$'\n'"Configuration file: "*) return 1 ;;
    # clang compiles in the process that it names here.
    *'" "-cc1" '*) v=${said%%'" "-cc1" '*}; v=${v##*\"} ;;
    # gcc starts a program that compiles, and that one can say who started it. (Where it cannot, gcc says by what
    # name it was started itself, which is what another program chose to call it.)
    *) case "$OSTYPE" in
       linux*) v=$("$1" -E -x c -wrapper 'sh,-c,readlink /proc/$PPID/exe' /dev/null 2> /dev/null < /dev/null) ;;
       *) v=${said#*$'\n'COLLECT_GCC=}; v=$(command -v "${v%%$'\n'*}") ;;
       esac ;;
    esac
    [ "$v" -ef "$path" ]
}
export -f blz_pch_as_it_comes

# blz_pch_args <cc> <lib dir> <cache dir> <unit.c> <compile flags...>: print the
# arguments that make <cc> read <unit.c>'s prefix precompiled for these flags,
# building it first when it is missing or stale; print nothing when there is
# none to use.
blz_pch_args() {
    local cc="$1" lib="$2" cache="$3" unit="$4"; shift 4
    [ -f "$lib/preamble.h" ] && [ -f "$unit" ] || return 0
    # The unit's lines up to its include of the runtime; none when it has none.
    # (Read by the shell itself: this runs before every compile, and each
    # process it starts is time the edit loop waits.)
    local prefix="" line found=""
    while IFS= read -r line; do
        prefix="$prefix$line"$'\n'
        [ "$line" = "#include <preamble.h>" ] && { found=1; break; }
    done < "$unit"
    [ -n "$found" ] || return 0
    [ -z "${BLZ_PCH_USED:-}" ] || printf '%s\t%s\n' "${BLZ_PCH_ROAD:-?}" "$cc" >> "$BLZ_PCH_USED"
    [ -z "${BLZ_PCH_UNITS:-}" ] || blz_pch_keep "$cc" "$lib" "$unit" "$@"
    blz_pch_as_it_comes "$cc" || return 0
    prefix="${prefix%$'\n'}"
    local ccpath
    ccpath=$(command -v "$cc") || return 0
    # The flags that change what the header means, in their given order, and
    # the warnings it is judged under (-w where the caller names none). Link
    # flags do neither.
    local f key="" warn=""
    for f in "$@"; do
        case "$f" in -Wl,*|-l*|-pipe|-o|-fsyntax-only) ;; -w|-W*) warn="$warn $f" ;; *) key="$key $f" ;; esac
    done
    [ -n "$warn" ] || warn="-w"
    local id
    id=$(printf '%s\n%s\n%s\n%s\n%s\n' "$ccpath" "$key" "$warn" "$lib" "$prefix" | cksum) || return 0
    local dir="$cache/pch/${id%% *}"
    local h="$dir/prefix.h" gch="$dir/prefix.h.gch"
    local deps now
    if [ -f "$gch" ] && [ -f "$dir/stamp" ] && [ -f "$h" ] && [ "$(< "$h")" = "$prefix" ]; then
        mapfile -t deps < "$dir/deps"
        # A file gone makes stat fail, which is a reason to rebuild.
        if [ "${#deps[@]}" -gt 0 ] && now=$(stat -L -c "$BLZ_PCH_STAT" -- "${deps[@]}" 2>/dev/null) && [ "$now" = "$(< "$dir/stamp")" ]; then
            blz_pch_print "$dir"
            return 0
        fi
    fi
    blz_pch_sweep "$cache/pch"
    mkdir -p "$dir" 2>/dev/null || return 0
    local tmp="$dir/.build.$$.$RANDOM"
    # Created once, never replaced: a link fails on a name that exists.
    if [ ! -f "$h" ]; then
        printf '%s\n' "$prefix" > "$tmp.h" && ln "$tmp.h" "$h" 2>/dev/null
        rm -f "$tmp.h"
    fi
    [ "$(< "$h")" = "$prefix" ] || return 0
    : > "$tmp.start" || return 0
    # The semantic flags again, whatever the caller passed: the .gch carries
    # what the header MEANS, and that includes -fwrapv (tools/cflags.sh).
    local quiet=$BLZ_PCH_QUIET; [[ "${cc##*/}" == clang* ]] || quiet=""
    # shellcheck disable=SC2086
    if "$cc" $quiet ${BLZ_CSEM:?tools/cflags.sh was not sourced} $key -I "$lib" -x c-header "$h" -o "$tmp.gch" -MD -MF "$tmp.mk" $warn 2>/dev/null; then
        local cc1 real
        cc1=$("$cc" -print-prog-name=cc1 2>/dev/null) || cc1=""
        real=$(readlink -f "$ccpath" 2>/dev/null) || real=""
        {
            # The make rule's prerequisites, one path per line, and the
            # compiler: the driver as found (stat follows a link to what it
            # names now) and as resolved (gone once a new version replaces
            # it), and gcc's cc1 (clang names no file).
            sed -e 's/^[^:]*://' -e 's/\\$//' "$tmp.mk" | tr ' ' '\n' | sed '/^$/d'
            printf '%s\n' "$ccpath"
            [ -n "$real" ] && [ "$real" != "$ccpath" ] && printf '%s\n' "$real"
            case "$cc1" in /*) [ -f "$cc1" ] && printf '%s\n' "$cc1" ;; esac
        } > "$tmp.deps" 2>/dev/null
        mapfile -t deps < "$tmp.deps"
        # The stamp is taken after the build, so an input edited WHILE it built
        # would be stamped as what was read: such a build is not installed.
        if [ "${#deps[@]}" -gt 0 ] && stat -L -c "$BLZ_PCH_STAT" -- "${deps[@]}" > "$tmp.stamp" 2>/dev/null \
           && [ -z "$(find "${deps[@]}" -maxdepth 0 \( -newer "$tmp.start" -o -cnewer "$tmp.start" \) -print -quit 2>/dev/null)" ] \
           && mv -f "$tmp.deps" "$dir/deps" && mv -f "$tmp.stamp" "$dir/stamp" && mv -f "$tmp.gch" "$gch"; then
            rm -f "$tmp.mk" "$tmp.start"
            # The stub (WHAT IS PRECOMPILED): the header's include guard is the
            # first `#ifndef X` a `#define X` follows. A header with none gets
            # no stub, and its unit reopens it as before.
            local guard
            guard=$(awk 'p != "" && $0 == "#define " p { print p; exit } { p = "" } $1 == "#ifndef" && NF == 2 { p = $2 }' "$lib/preamble.h" 2>/dev/null) || guard=""
            if [ -n "$guard" ] && printf '#ifndef %s\n#include_next <preamble.h>\n#endif\n' "$guard" > "$tmp.stub"; then
                mv -f "$tmp.stub" "$dir/preamble.h"
            else
                rm -f "$tmp.stub" "$dir/preamble.h"
            fi
            blz_pch_print "$dir"
            return 0
        fi
    fi
    rm -f "$tmp.gch" "$tmp.mk" "$tmp.deps" "$tmp.stamp" "$tmp.start"
    return 0
}
export -f blz_pch_args

# blz_pch_compile <precompiled arguments> <cc> <arguments...>: the compile, behind the
# precompiled prefix. One that fails is asked again of the text: an edit of the runtime
# after blz_pch_args looked stops clang, and is no error of the program's. What the first
# one says is passed on when it passes, and the second speaks for itself.
blz_pch_compile() {
    local pch="$1" cc="$2" said quiet; shift 2
    quiet=$BLZ_PCH_QUIET; [[ "${cc##*/}" == clang* ]] || quiet=""
    # shellcheck disable=SC2086
    if said=$(exec "$cc" $quiet $pch "$@" 2>&1); then
        [ -z "$said" ] || printf '%s\n' "$said" >&2
        return 0
    fi
    "$cc" "$@"
}
export -f blz_pch_compile

# blz_pch_keep <cc> <lib dir> <unit.c> <compile flags...>: a copy of the unit,
# and what was asked of it, a line each: the gate, the compiler, the runtime's
# directory, the other include directories (none here), the flags.
blz_pch_keep() {
    local k="$BLZ_PCH_UNITS/$BASHPID.$RANDOM$RANDOM" cc="$1" lib="$2" unit="$3"; shift 3
    cp "$unit" "$k.c" && printf '%s\n' "${BLZ_PCH_ROAD:-?}" "$cc" "$lib" "" "$@" > "$k.args"
}
export -f blz_pch_keep

# blz_pch_sweep <pch dir>: delete every entry whose dependency list names a file
# that is gone (SWEPT above). An entry without a list yet is being built, and
# is left alone.
blz_pch_sweep() {
    local e f
    for e in "$1"/*/; do
        [ -f "$e/deps" ] || continue
        while IFS= read -r f; do
            if [ ! -e "$f" ]; then rm -rf "$e"; break; fi
        done < "$e/deps"
    done
}
export -f blz_pch_sweep

# blz_pch_print <entry dir>: the arguments that read an entry — the prefix, and
# the stub's directory ahead of lib/ when the entry has one.
blz_pch_print() {
    if [ -f "$1/preamble.h" ]; then
        printf -- '-include %s -I%s\n' "$1/prefix.h" "$1"
    else
        printf -- '-include %s\n' "$1/prefix.h"
    fi
}
export -f blz_pch_print
