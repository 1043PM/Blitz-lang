# shellcheck shell=bash
# Sourced, never executed: a program built from C units, reusing the objects of
# the units whose input is the same (`BLITZ_UNITS=1`, off by default).
#
# WHY. An edit changes one function, and the C compiler is given the program and
# the runtime again. blitzc can write the program's C cut into units beside the
# one unit (src/codegen_units.blz); this compiles the units it has no object
# for, and links.
#
# THE RULE. A build is the one unit's build or it is not this one's: whatever
# this cannot do — another platform, another compiler than clang, a unit the
# compiler refuses, a cache it may not trust — it leaves to the caller, which
# compiles the one unit, which is always there. So it reports nothing to the author. BLITZ_UNITS_LOG=<file> appends a line per build: what
# was compiled, or why the one unit was.
#
# A step has done its work when what it makes is there, made by it, and not when
# a command ended with 0: with nothing to run, `env` does too. So a list or a line
# read from a file ends in a word that says it is whole, or is counted; and where
# the program goes is emptied before the linker runs (blz_units_makes).
#
# WHOSE C. What is kept is made of C that is this compiler's and lib/'s, and the C
# compiler looked for its headers where it does by itself. The C headers a program
# binds (`@extern`), the author's or the system's, are included by one unit alone,
# `(extern)` in the manifest: that one is compiled in every build, as the one unit
# would be, and never kept. Where another unit includes such a header the program is
# one unit, and so is every one while the environment adds a folder to the search. So
# nothing here is asked of a text that somebody else wrote: what a header would read
# or look for is the C compiler's to say, in more ways than a reader of it knows.
#
# WHAT IS REUSED is the object of a unit whose whole input is the same:
#   * the unit's text, which blitzc wrote;
#   * the command line clang resolves its flags, its configuration files and its
#     environment to (`-###`), asked for on every build;
#   * every file the C compiler read, by its own account (`-MD`), and the files
#     clang is made of. A file is the same when its inode, size and both times
#     are: a program can set back the time a file was written, and not the time
#     it was changed (ctime);
#   * the files that were NOT there: one that appears could be read instead of one of
#     those, or answer a `__has_include`. It cannot appear in a folder without a
#     change to that folder, so what is kept is the state of each folder where the C
#     compiler looks, and of every folder in it. No name is asked for.
# So one `stat` says that no header changed, where the preprocessor takes 55 ms
# for each text it is asked for.
# A file that changed after the build began may have been read before or after it
# changed: nothing made from it is kept.
#
# SHA-256 finds an entry. The entry carries the input, which is compared byte for
# byte, and the object is linked only when its own SHA-256 is the recorded one:
# anything missing, damaged or cut short is compiled. The program is always linked
# and always run.
#
# WHERE. $BLITZ_UNIT_CACHE, else $XDG_CACHE_HOME/blitz/units, else
# ~/.cache/blitz/units: the user's, and not used when others may write it. It
# holds nothing that cannot be made again: deleting it is how it is cleared. What
# was used longest ago goes when it grows past BLITZ_UNIT_CACHE_MB (1024); what a
# build uses it first takes a second name for, so nothing is taken from under it.
#   at-<sum>/           the runtime as one command line includes it
#       prefix.h        its text
#       list            the files its last compile read, and the folders it looked in
#   rt-<sum>/           that runtime, those files being what they were
#       key pch rt.o link sums
#       u/<sum>.{key,o,sum}    its units
# A list only says where to look. What was found there is in the keys.
#
# WHAT IT COSTS. The C compiler's share of an edit is about 100 ms, so what this
# does around it is what decides the time, and there that is processes: each is
# 1 to 2 ms, and 5 to 10 on a loaded machine. So one process is asked about every
# unit, never one for each, and what bash can do by itself it does.

BLZ_UNITS_ENV=(LC_ALL=C)
BLZ_UNITS_TOOLS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# blz_units_say <words>: a line of the log, when one is asked for.
blz_units_say() {
    [ -z "${BLITZ_UNITS_LOG:-}" ] || printf '%s\n' "$*" >> "$BLITZ_UNITS_LOG"
}

# blz_units_begin <dir> <cc> <lib dir> <flags...>: before blitzc runs. Starts
# what does not depend on the program, in <dir>, which its caller made (c, e and
# k in it), and leaves in BLZ_UNITS_DIR where blitzc is to write the units. Fails
# when there is no build from units to be had here: with 2 where that is the machine's
# (its system, its C compiler) and not a failure.
blz_units_begin() {
    BLZ_UNITS_DIR=""
    U_DIR="$1"; U_CC="$2"; U_LIB="$3"; shift 3
    # Dates the build's beginning, by the clock that dates a file (blz_units_settled).
    : > "$U_DIR/began"
    [ -n "${BLITZ_UNITS:-}" ] && [ "$BLITZ_UNITS" != 0 ] || return 1
    case "$OSTYPE" in linux*) ;; *) blz_units_say "one unit: $OSTYPE"; return 2 ;; esac
    U_CC=$(command -v "$U_CC") || return 2
    # What is kept is kept for a toolchain as it comes (tools/pch.sh). None of it is any
    # program's fault, so 2 as well.
    local other
    for other in $BLZ_ASKED_BESIDES; do
        [ -z "${!other:-}" ] || { blz_units_say "one unit: $other is set"; return 2; }
    done
    # EVIDENCE(install-uninstall): the compiled pieces of the edit loop are kept here, outside the install
    U_ROOT="${BLITZ_UNIT_CACHE:-${XDG_CACHE_HOME:-${HOME:+$HOME/.cache}}}"
    if [ -z "$U_ROOT" ]; then blz_units_say "one unit: no HOME, and no BLITZ_UNIT_CACHE: the cache has no place"; return 1; fi
    [ -n "${BLITZ_UNIT_CACHE:-}" ] || U_ROOT="$U_ROOT/blitz/units"
    case "$U_ROOT" in /*) ;; *) U_ROOT="$PWD/$U_ROOT" ;; esac
    case "$U_LIB" in /*) ;; *) U_LIB="$PWD/$U_LIB" ;; esac
    local f v
    # First, where blz_units_ready leaves it out: no file appears and goes while a unit compiles.
    U_FLAGS=(--no-default-config)
    for f in "$@"; do case "$f" in -Wl,*) ;; *) U_FLAGS+=("$f") ;; esac; done
    # DWARF 4: 5 names a header by the MD5 of its bytes, comments and all, so two
    # objects of one input would differ.
    U_FLAGS+=(-gdwarf-4 -fdebug-compilation-dir=. -fcoverage-compilation-dir=. -w -I "$U_LIB")
    # What the C compiler is given of the environment: where it finds programs.
    BLZ_UNITS_ENV=(LC_ALL=C)
    for v in PATH HOME TMPDIR; do
        [ -z "${!v+set}" ] || BLZ_UNITS_ENV+=("$v=${!v}")
    done
    # The runtime as a program that traces nothing includes it: most do.
    printf '#include <preamble.h>\n' > "$U_DIR/guess.h"
    U_PREFIX="$U_DIR/guess.h"
    blz_units_job blz_units_ready & U_READY=$!
    BLZ_UNITS_DIR="$U_DIR/c"
}

# blz_units_run <command...>: in a folder that holds nothing (a quoted include looks
# there first), given the variables above and no others.
blz_units_run() { (blz_units_become "$@"); }
blz_units_become() { cd "$U_DIR/e" && exec env -i "${BLZ_UNITS_ENV[@]}" "$@"; }

# The C compiler, so, with the build's flags.
blz_units_clang() { blz_units_run "$U_CC" "${U_FLAGS[@]}" "$@"; }

# What runs beside the build is stopped by a signal to the one process `jobs` names,
# and is over when `wait` says so. So a compile beside it is that process itself, and
# not a child of a shell that ends without it:
blz_units_clang_job() { blz_units_become "$U_CC" "${U_FLAGS[@]}" "$@"; }
# and a shell that runs commands ends after them.
blz_units_job() { trap 'kill $(jobs -pr) 2> /dev/null; wait; exit 1' TERM; "$@"; }

# blz_units_text <file>: its text, to U_TEXT.
blz_units_text() { U_TEXT=""; IFS= read -rd '' U_TEXT < "$1" || [ -n "$U_TEXT" ]; }

# blz_units_same <file> <file>: whether their texts are one. Sooner than a process
# where they are short.
blz_units_same() {
    local one
    blz_units_text "$1" && one="$U_TEXT" && blz_units_text "$2" 2> /dev/null && [ "$one" = "$U_TEXT" ]
}

# blz_units_ready: to U_DIR/ready, where the cache has this runtime's list, and
# the entry of the runtime when it holds it. It needs nothing of the program but
# what U_PREFIX holds, so it runs beside blitzc. It changes nothing in the cache,
# and reads none that others may write.
blz_units_ready() {
    local small at rt="" links cc1
    if [ -d "$U_ROOT" ] && [ -z "$(find "$U_ROOT" -maxdepth 0 -user "$UID" ! -perm /022 2> /dev/null)" ]; then
        blz_units_say "one unit: others may write $U_ROOT"; return 1
    fi
    # The linker's line depends on more than the runtime's key: on which files gcc's folders
    # have. And only there clang would say that it has a file of flags.
    blz_units_ld
    blz_units_become "$U_CC" "${U_FLAGS[@]:1}" "${U_LD[@]}" '-###' /dev/null -o /blitz-units-out -lm 2> "$U_DIR/ld" & links=$!  # cflags: not Blitz-emitted C (it compiles nothing)
    blz_units_clang -DBLITZ_UNIT_PROGRAM '-###' -x c -c /dev/null -o /dev/null 2> "$U_DIR/cc1"
    wait "$links" || true
    # `-cc1` is what no other compiler says. gcc renames only what is declared
    # (lib/preamble_unit_names.h), so it has no units.
    blz_units_text "$U_DIR/cc1" || { blz_units_say "one unit: $U_CC says nothing of itself, or there is no room for it"; return 1; }
    if [[ "$U_TEXT" != *'" "-cc1" '* ]]; then blz_units_say "one unit: $U_CC is not clang"; return 2; fi
    cc1=${U_TEXT%%'" "-cc1" '*}
    if ! [ "${cc1##*\"}" -ef "$U_CC" ]; then blz_units_say "one unit: $U_CC starts another program, which compiles"; return 2; fi
    small="units 8"$'\n'"$U_CC ${U_FLAGS[*]}"$'\n'"$U_TEXT"
    blz_units_text "$U_DIR/ld" || { blz_units_say "one unit: $U_CC does not say how it links"; return 1; }
    if [[ $'\n'"$U_TEXT" == *$'\n'"Configuration file: "* ]]; then blz_units_say "one unit: $U_CC has a configuration file"; return 2; fi
    small="$small$U_TEXT"
    blz_units_text "$U_PREFIX"
    small="$small$U_TEXT"
    printf '%s' "$small" > "$U_DIR/small"
    blz_units_sum "$U_DIR/small"
    at="$U_ROOT/at-${U_SUMS[0]}"
    if [ -f "$at/list" ]; then
        blz_units_state "$at/list"
        cat "$U_DIR/small" "$at/list" "$U_STATE" > "$U_DIR/key"
        blz_units_sum "$U_DIR/key"
        rt="$U_ROOT/rt-${U_SUMS[0]}"
        blz_units_runtime "$at" "$rt" || rt=""
    fi
    printf '%s\n%s\n' "$at" "$rt" > "$U_DIR/ready"
}

# blz_units_state <list>: what is there now of what a list names, to the file U_STATE:
# an empty line, then a line for each that is there.
blz_units_state() {
    local files=()
    mapfile -t files < "$1"
    # (Named first: a redirection reads BASHPID in the command's own process.)
    U_STATE="$U_DIR/now.$BASHPID"
    echo > "$U_STATE"
    stat -L -c '%n %d %i %s %.9Y %.9Z' -- "${files[@]}" >> "$U_STATE" 2> /dev/null || true  # an absent one is an answer
}

# blz_units_settled: whether everything U_NOW dates was as it is before the build
# began, so that what was compiled since read it as it is. What changed in the
# same tick of the clock as the beginning is not.
blz_units_settled() {
    local line at began
    # Nothing dated is no answer: `stat` did not run.
    [ ${#U_NOW[@]} -gt 0 ] || return 1
    began=$(stat -c %.9Z "$U_DIR/began"); began=${began/./}
    for line in "${U_NOW[@]}"; do
        at=${line##* }
        [ "${at/./}" -lt "$began" ] || return 1
    done
}

# blz_units_list <made by -MD>...: the files the C compiler read, to U_LIST. Fails when
# that cannot be said, or one of them is gone.
blz_units_list() {
    local f n words=()
    U_LIST=()
    for f in "$@"; do
        # The makefile's own quoting is what `read` undoes: a space, and a line's end.
        # One that is not there, or is cut before its last line's end, is no list.
        # shellcheck disable=SC2162
        read -a words < "$f" || return 1
        for n in "${words[@]:1}"; do
            n=${n//\$\$/\$}
            # Its text is in the key, and its times are the cache's own.
            [ "$n" != "$U_AT/prefix.h" ] || continue
            [[ "$n" == /* && -e "$n" ]] || return 1  # one that is gone was read, and nothing is known of it
            U_LIST+=("$n")
        done
    done
    [ ${#U_LIST[@]} -gt 0 ] || return 1
    mapfile -t U_LIST < <(printf '%s\n' "${U_LIST[@]}" | awk '!seen[$0]++')
}

# blz_units_folders <to>: the folders where clang looks for a header, there or not, and
# in them every folder and every link, one to a line in <to>; what is there of them now
# in <to>.now. (Why, and why links are followed: Files_folders in tools/run/files.blz.)
blz_units_folders() {
    local n dirs=() tokens=() next="" line rc=0
    blz_units_text "$U_DIR/cc1"
    line=${U_TEXT#*'" "-cc1" '}
    mapfile -t tokens <<< "${line//\" \"/$'\n'}"
    for n in "${tokens[@]}"; do
        n=${n#\"}; n=${n%\"}
        if [ -n "$next" ]; then dirs+=("$n"); next=""; continue; fi
        case "$n" in
            -I | -iquote | -isystem | -idirafter | -c-isystem | -internal-isystem | -internal-externc-isystem) next=1 ;;
            -I/*) dirs+=("${n#-I}") ;;
        esac
    done
    [ ${#dirs[@]} -gt 0 ] || return 1
    # (clang writes a quote or a backslash of a path behind another one.)
    for n in "${dirs[@]}"; do [[ "$n" == /* && "$n" != *\\* ]] || return 1; done
    # 1 is what it ends with where a folder is not there or a link leads back: both are
    # answers. (A path with the end of a line in it, and a folder that cannot be read, is said
    # as `//`, which is none.)
    printf '%s\n' "${dirs[@]}" > "$1" || return 1
    for n in "${dirs[@]}"; do [ ! -d "$n" ] || { [ -r "$n" ] && [ -x "$n" ]; } || return 1; done
    find -L "${dirs[@]}" -mindepth 1 \( -path $'*\n*' -printf '//\n' \) -o \( -type d \( ! -readable -o ! -executable \) -printf '//\n' \) -o \( -type d -o -xtype l \) -print >> "$1" 2> /dev/null || rc=$?
    [ "$rc" -le 1 ] && ! grep -qx // "$1" || return 1
    blz_units_state "$1"
    mv -f "$U_STATE" "$1.now"
}

# blz_units_tools: the files the C compiler is made of, to U_TOOLS: what the
# loader would load for each, as `ldd` asks it.
blz_units_tools() {
    local f cc1
    blz_units_text "$U_DIR/cc1"
    cc1=${U_TEXT%%'" "-cc1" '*}; cc1=${cc1##*\"}
    mapfile -t U_TOOLS < <({ for f in "$cc1" "$U_CC" "$(readlink -f "$U_CC")"; do
            printf '%s\n' "$f"
            LD_TRACE_LOADED_OBJECTS=1 "$f" < /dev/null 2> /dev/null | sed -nE 's/^[^/]*(\/[^ ]+) \(0x.*/\1/p'
        done; } | awk '!seen[$0]++')
}

# Several files, whole or not at all: written beside the name, then renamed.
blz_units_put() {  # blz_units_put <file> <name>
    cp "$1" "$2.$$.new" && mv -f "$2.$$.new" "$2"
}

# blz_units_sum <file>...: their SHA-256, to U_SUMS.
blz_units_sum() {
    local lines=() out="$U_DIR/sums.$BASHPID"
    sha256sum -- "$@" > "$out" || true  # a missing sum is what the caller counts
    mapfile -t lines < "$out"
    U_SUMS=("${lines[@]%% *}")
}

# blz_units_open: the runtime that blz_units_ready looked for, in U_RT. It is the
# cache's, by its entry U_ENTRY; or there is none, and it is being compiled (U_NEW,
# U_OWN) in this build's own folder of the cache, U_STAGE.
blz_units_open() {
    local at="" rt=""
    U_NEW=""; U_GREW=0
    { read -r at; read -r rt; } < "$U_DIR/ready"
    # Folders of the cache by their whole names, or none: files are put in the one, and the other may be removed.
    if ! [[ "$at" =~ /at-[0-9a-f]{64}$ && "$rt" =~ ^(.*/rt-[0-9a-f]{64})?$ ]]; then blz_units_say "one unit: the runtime has no name"; return 1; fi
    # The cache is made once there is a program to build, or by who asks for the
    # runtime alone: one blitzc refused leaves nothing. A folder in it that nothing looks for is this build's: what
    # is taken from the cache takes a second name there, and what is made there
    # takes one in the cache.
    U_AT="$at"; U_STAGE="$at/.$BASHPID.$RANDOM$RANDOM"
    (umask 077; mkdir -p "$U_STAGE/hit" "$U_STAGE/new") 2> /dev/null || { blz_units_say "one unit: the cache cannot be written at $U_ROOT"; return 1; }
    U_ENTRY="$rt"
    if [ -n "$rt" ]; then U_RT="$rt"; return; fi
    U_NEW=1
    # Each unit includes it after the runtime, and `-MD` says nothing of what it would ask
    # for: so it is the text that lib/ was released with (tools/unit_names.py writes its
    # SHA-256), which asks for nothing. From here on its state is in the runtime's key.
    blz_units_sum "$U_LIB/preamble_user_ffi.h"
    if ! grep -qxF "// preamble_user_ffi.h ${U_SUMS[0]:-none}" "$U_LIB/preamble_unit_names.h" 2> /dev/null; then
        blz_units_say "one unit: lib/preamble_user_ffi.h was edited"; return 1
    fi
    blz_units_runtime_new || { blz_units_say "one unit: the runtime does not compile"; return 1; }
}

# blz_units_warm: after blz_units_begin, with no program: the runtime, kept for the
# first program that asks. A build finds it by what it would look for in any case, so
# one made for another lib/, other flags or another C compiler is not found.
# (A program that traces includes another runtime, and makes its own.)
blz_units_warm() {
    wait "$U_READY" || return
    blz_units_open || return 1
    [ -n "$U_NEW" ] || return 0
    wait "$U_OWN" || { blz_units_say "one unit: the runtime does not compile"; return 1; }
    blz_units_runtime_keep || { blz_units_say "one unit: the runtime cannot be kept, or a header changed during the build"; return 1; }
    blz_units_room $((U_GREW / 65536 + 1))
}

# blz_units_build <out-bin> <libs...>: after blitzc. Builds the program from the
# units, or fails having written nothing.
blz_units_build() {
    local out="$1" n=0 k line why="" store; shift
    if [ ! -f "$BLZ_UNITS_DIR/manifest" ]; then wait "$U_READY"; blz_units_say "one unit: the program was not cut"; return 1; fi
    wait "$U_READY" || return 1
    if ! blz_units_same "$U_DIR/guess.h" "$BLZ_UNITS_DIR/prefix.h"; then
        U_PREFIX="$BLZ_UNITS_DIR/prefix.h"
        blz_units_ready || return 1
    fi
    U_NAMES=()
    while read -r line k why; do [ "$line" != unit ] || { U_NAMES[k]="$why"; n=$((n + 1)); }; done < "$BLZ_UNITS_DIR/manifest"
    local all=() own=()
    U_SUM=(); U_OBJ=(); U_MADE=(); U_RUN=(); U_BAD=0; U_KEPT=""; U_USED=(); U_JOBS="${BLZ_UNITS_JOBS:-}"
    # The bindings' unit, which is always the second; and its compile, when it began.
    U_BINDS=""; [ "${U_NAMES[1]:-}" != "(extern)" ] || U_BINDS=1
    U_BOUND=""; U_REFUSED=""
    for ((k = 0; k < n; k++)); do all+=("$k"); [ "$k" = "$U_BINDS" ] || own+=("$k"); done
    blz_units_keys "$n" || return 1
    blz_units_open || return 1
    [ -z "$U_BINDS" ] || blz_units_bindings
    blz_units_find "$U_ENTRY" "${own[@]}"
    blz_units_compile "${own[@]}"
    for k in "${U_RUN[@]}"; do blz_units_over "$k"; done
    # Anything but a yes is said by the one unit, which asks for itself.
    [ -z "$U_BINDS" ] || blz_extern_answered 0 2> /dev/null || U_REFUSED="${U_REFUSED:-the C compiler does not say yes to a binding}"
    if [ -n "$U_REFUSED" ] && [ $U_BAD = 0 ]; then
        # An error in a C header is not the runtime's, which the next build is to find,
        # unless clang does not take it in a program that holds nothing either.
        if [ -n "$U_NEW" ]; then
            ! wait "$U_OWN" || ! blz_units_runtime_keep || blz_units_room $((U_GREW / 65536 + 1))
        elif ! blz_units_makes "$U_DIR/nothing.o" blz_units_clang -DBLITZ_UNIT_PROGRAM -include-pch "$U_RT/pch" -x c -c /dev/null -o "$U_DIR/nothing.o"; then
            rm -rf "$U_ENTRY"
        fi
        blz_units_say "one unit: $U_REFUSED"; return 1
    fi
    if [ $U_BAD != 0 ] || { [ -n "$U_NEW" ] && ! wait "$U_OWN"; }; then
        # A precompiled runtime clang will not take is not to be found again.
        [ -n "$U_NEW" ] || rm -rf "$U_ENTRY"
        blz_units_say "one unit: a unit does not compile"; return 1
    fi
    # What was compiled is linked, and kept, when the runtime every part of it
    # read is one runtime.
    if [ -n "$U_NEW" ]; then
        blz_units_runtime_keep || { blz_units_say "one unit: a header changed during the build"; return 1; }
    elif [ -n "$U_KEPT" ]; then
        mapfile -t U_NOW < <(stat -L -c %.9Z -- "$U_LIB/preamble_user_ffi.h")
        blz_units_settled || { blz_units_say "one unit: a header changed during the build"; return 1; }
    fi
    blz_units_job blz_units_store "$U_ENTRY" & store=$!
    # The runtime's is the first, as its text is in the one unit: its constructors run
    # before those of a C header.
    local objs=("$U_RT/rt.o")
    for k in "${all[@]}"; do objs+=("${U_OBJ[k]}"); done
    case "$out" in /*) ;; *) out="$PWD/$out" ;; esac
    if ! blz_units_link "$U_ENTRY/link" "$out" "$@"; then
        wait "$store"
        blz_units_say "one unit: the units do not link"; return 1
    fi
    wait "$store"
    [ -n "${BLITZ_UNITS_LOG:-}" ] || return 0
    why=""
    for k in "${U_MADE[@]}"; do why="$why${why:+, }${U_NAMES[k]}"; done
    blz_units_say "$n units, compiled: ${why:-nothing}${U_NEW:+; the runtime}"
}

# What clang is told to link with: lld, where it is installed. 42 ms for a program
# of 17 units, and GNU ld 56.
blz_units_ld() { U_LD=(-Wl,--gc-sections); ! command -v ld.lld > /dev/null 2>&1 || U_LD+=(-fuse-ld=lld); }

# blz_units_makes <file> <command...>: it did its work when <file> is there after it,
# and it made it: what stood there before is removed, so a program built earlier is
# not taken for this one. (Asked by bash first: a process only where there is one to
# remove.)
blz_units_makes() {
    local file="$1"; shift
    if [ -e "$file" ] || [ -L "$file" ]; then rm -f -- "$file" || return 1; fi
    "$@" > /dev/null 2> "$U_DIR/err" && [ -s "$file" ]
}

# blz_units_link <line> <out> <libs...>: link objs. clang's driver takes 15 ms to
# say the linker's command line, which the runtime's entry has: it is run with this
# program's objects in their place. What does not link so goes through the driver, as
# does a line that is not whole (the entry may be evicted since it was looked at). A
# program that binds a C header is linked as the one unit is: of two archives, of one
# beside a `common` variable and of what a header says to a linker, lld makes
# something else. What the linker warned of there is in U_WARNED. Fails with nothing
# at <out>.
blz_units_link() {
    local line="$1" out="$2" arg args=() whole=""; shift 2
    U_LD=(-Wl,--gc-sections); U_WARNED=""
    if [ -z "$U_BINDS" ]; then
        while IFS= read -r arg; do
            case "$arg" in
                @objects) args+=("${objs[@]}") ;;
                @out) args+=("$out") ;;
                @end) whole=1 ;;
                *) args+=("$arg") ;;
            esac
        done 2> /dev/null < "$line"
        [ -z "$whole" ] || ! blz_units_makes "$out" blz_units_run "${args[@]}" || return 0
        blz_units_ld
    fi
    if blz_units_makes "$out" blz_units_clang "${U_LD[@]}" "${objs[@]}" -o "$out" -lm "$@"; then
        # A C header's function that the linker warns of (`tmpnam`): the one unit's author reads it too.
        if [ -n "$U_BINDS" ] && [ -s "$U_DIR/err" ]; then blz_units_text "$U_DIR/err"; U_WARNED="$U_TEXT"; fi
        return 0
    fi
    rm -f -- "$out"
    return 1
}

# blz_units_link_line: that line, a word to each and `@end` after them, to U_DIR/link.
# Empty where clang has more to do than one link.
blz_units_link_line() {
    local line words=() n=0
    : > "$U_DIR/link"
    while IFS= read -r line; do
        case "$line" in ' "'*) n=$((n + 1)); words=(); mapfile -t words <<< "${line//\" \"/$'\n'}" ;; esac
    done < "$U_DIR/ld"
    [ $n -eq 1 ] || return 0
    words[0]="${words[0]# \"}"; n=$((${#words[@]} - 1)); words[n]="${words[n]%\"}"
    for line in "${words[@]}"; do
        case "$line" in
            *\\*) : > "$U_DIR/link"; return 0 ;;
            /dev/null) echo @objects ;;
            /blitz-units-out) echo @out ;;
            *) printf '%s\n' "$line" ;;
        esac
    done >> "$U_DIR/link"
    echo @end >> "$U_DIR/link"
}

# blz_units_guard <dir>: from here to blz_units_end, a build that is stopped takes
# <dir> with it.
#
# The EXIT trap alone does not see to that. A signal bash has no trap of its own for
# ends it at once: the command it waits for may go on, and make the folder after it
# was removed (one that is stopped between `fork` and `exec` has bash's handler, which
# notes the signal, and `exec` forgets the note); and where bash was not waiting for a
# command, it may end without the trap. A signal it has a trap for waits until the
# command has ended, whatever became of the command, and what runs beside the build is
# stopped and waited for (blz_units_job). So nothing writes in the folder when it is
# removed. What is waited for ends by itself: the compilers, and never the
# program, which runs when the folder is gone.
blz_units_guard() {
    U_DIR="$1"; U_STOPPED=""; U_TRAPS=$(trap -p TERM INT HUP)
    local sig
    # shellcheck disable=SC2064
    for sig in TERM INT HUP; do trap "blz_units_stopped $sig" "$sig"; done
}

# blz_units_stopped <signal>: end the build, then this shell, by that signal. A second
# one does not cut it short.
blz_units_stopped() {
    trap '' TERM INT HUP
    U_STOPPED=1
    blz_units_end
    ! declare -F blz_cleanup > /dev/null || blz_cleanup
    trap - "$1"
    kill -s "$1" "$BASHPID"
}

# blz_units_end: nothing of the build is left behind, running or on disk.
blz_units_end() {
    [ -n "${U_DIR:-}" ] || return 0
    local left=()
    # A program blitzc refused has no use for the runtime: what asks for it is
    # stopped, not waited for. (A shell names a job it reaps after a signal.)
    # One that is gone by now is no error: under `set -e` that would leave the rest undone.
    # (By a file, not by `$(…)`: bash drops a Ctrl-C that comes while it waits for one.)
    # (By their numbers: in a bash that a signal has ended, a `wait` for all may ask for one that is gone, for ever.)
    { jobs -pr > "$U_DIR/jobs"; mapfile -t left < "$U_DIR/jobs"; [ ${#left[@]} -eq 0 ] || { kill "${left[@]}"; wait "${left[@]}"; }; } 2> /dev/null || true
    # The question beside the bindings' compile is no job of bash's.
    blz_extern_stopped
    rm -rf -- "$U_DIR" ${U_STAGE:+"$U_STAGE"}
    BLZ_UNITS_DIR=""; U_DIR=""; U_STAGE=""
    [ -z "${U_STOPPED:-}" ] || return 0
    # (To what they were: whoever asked for the build may have traps of its own.)
    trap - TERM INT HUP
    eval "${U_TRAPS:-}"
}

# blz_units_runtime <at> <entry>: whether the cache holds the runtime, and it is
# what it should be. One evicted from under a build fails it, and the caller
# compiles the one unit.
blz_units_runtime() {
    [ -f "$2/sums" ] && cmp -s "$U_DIR/key" "$2/key" || return 1
    blz_units_sum "$1/prefix.h" "$2/pch" "$2/rt.o" "$2/link" 2> /dev/null
    local kept=()
    mapfile -t kept < "$2/sums"
    [ ${#U_SUMS[@]} -eq 4 ] && [ "${U_SUMS[*]}" = "${kept[*]}" ] || return 1
}

# blz_units_runtime_new: compile it. clang writes in the precompiled form the
# name of the file it was made from, so that file is where it stays.
blz_units_runtime_new() {
    U_RT="$U_STAGE/rt"
    # Before clang starts: blz_units_runtime_keep asks again.
    blz_units_folders "$U_DIR/folders" || return 1
    mkdir -p "$U_RT" && blz_units_put "$U_PREFIX" "$U_AT/prefix.h" || return 1
    blz_units_clang_job -DBLITZ_UNIT_RUNTIME -MD -MF "$U_DIR/own.d" -x c -c - -o "$U_RT/rt.o" < "$U_PREFIX" 2> /dev/null & U_OWN=$!
    blz_units_clang -DBLITZ_UNIT_PROGRAM -MD -MF "$U_DIR/pch.d" -Xclang -fno-pch-timestamp -x c-header "$U_AT/prefix.h" -o "$U_RT/pch" 2> /dev/null
}

# blz_units_runtime_keep: the runtime that was compiled, kept in U_ENTRY. U_GREW: the
# bytes it takes there, which the room counts (blz_units_room).
blz_units_runtime_keep() {
    local s
    blz_units_list "$U_DIR/pch.d" "$U_DIR/own.d" || return 1
    blz_units_tools
    printf '%s\n' "${U_TOOLS[@]}" "$U_LIB/preamble_user_ffi.h" "${U_LIST[@]}" > "$U_DIR/list"
    cat "$U_DIR/folders" >> "$U_DIR/list" || return 1
    blz_units_state "$U_DIR/list"
    mapfile -t -s 1 U_NOW < "$U_STATE"
    blz_units_settled || return 1
    cat "$U_DIR/small" "$U_DIR/list" "$U_STATE" > "$U_DIR/key" || return 1
    # A date tells of what is there. A folder that is gone has none, and one that a link
    # leads to since may be old: those are told by what was there before. Asked last, so
    # that it speaks for the state above too.
    blz_units_folders "$U_DIR/again" && cmp -s "$U_DIR/folders" "$U_DIR/again" && cmp -s "$U_DIR/folders.now" "$U_DIR/again.now" || return 1
    blz_units_link_line
    blz_units_sum "$U_AT/prefix.h" "$U_RT/pch" "$U_RT/rt.o" "$U_DIR/link" "$U_DIR/key"
    [ ${#U_SUMS[@]} -eq 5 ] || return 1
    U_ENTRY="$U_ROOT/rt-${U_SUMS[4]}"
    printf '%s\n' "${U_SUMS[@]:0:4}" > "$U_DIR/sums"
    (umask 077; mkdir -p "$U_ENTRY/u") || return 1
    rm -f "$U_ENTRY/sums"
    ln -f -t "$U_ENTRY" -- "$U_RT/pch" "$U_RT/rt.o" 2> /dev/null || cp -f -t "$U_ENTRY" -- "$U_RT/pch" "$U_RT/rt.o" || return 1
    blz_units_put "$U_DIR/link" "$U_ENTRY/link" && blz_units_put "$U_DIR/key" "$U_ENTRY/key" && blz_units_put "$U_DIR/sums" "$U_ENTRY/sums" && blz_units_put "$U_DIR/list" "$U_AT/list" || return 1
    while read -r s; do U_GREW=$((U_GREW + s)); done < <(stat -c %s -- "$U_RT/pch" "$U_RT/rt.o" "$U_DIR/key" "$U_DIR/list")
}

# blz_units_keys <n>: the file with each unit's whole input, its text, in U_KEY. Fails,
# saying why, unless the one file that each includes is the program's own C
# declarations, and the runtime alone is what the prefix does. blitzc wrote every line
# of it: another name there is that of a C header the program binds (`@extern`), whose
# text is not this compiler's, and only the bindings' unit may have one. And unless
# every unit was seen, and none that the manifest does not name: one nobody looked into
# would be kept as if it read nothing, and one too many is another compile's.
blz_units_keys() {
    local k s line seen=0
    U_KEY=()
    for ((k = 0; k < $1; k++)); do U_KEY[k]="$BLZ_UNITS_DIR/u$k.c"; done
    while IFS=: read -r s line; do
        case "$s $line" in
            u*' #include <preamble_user_ffi.h>') seen=$((seen + 1)) ;;
            'prefix.h #include <preamble.h>') ;;
            "u${U_BINDS:-no}.c "*) ;;
            *) line=${line#*#}; blz_units_say "one unit: the program includes ${line#*include }"; return 1 ;;
        esac
    done < <(cd "$BLZ_UNITS_DIR" && grep -HE '^[[:space:]]*#[[:space:]]*(include|embed|import)' prefix.h u*.c)
    [ "$seen" -eq "$1" ] || { blz_units_say "one unit: the units cannot be read"; return 1; }
}

# blz_units_find <entry> <k>...: the SHA-256 of each unit's whole input in U_SUM,
# and in U_OBJ the object of each the cache holds.
blz_units_find() {
    local u="$1/u" k s h i keys=() want=(); shift
    keys=("$@")
    local mine=() kept=() check="" ks=() sizes=()
    for k in "${keys[@]}"; do mine+=("${U_KEY[k]}"); done
    blz_units_sum "${mine[@]}"
    [ ${#U_SUMS[@]} -eq ${#keys[@]} ] || return 0
    for i in "${!keys[@]}"; do
        U_SUM[${keys[i]}]="${U_SUMS[i]}"
        s="$u/${U_SUMS[i]}"
        [ -f "$s.o" ] && [ -f "$s.key" ] && [ -f "$s.sum" ] && want+=("$s.o" "$s.key" "$s.sum")
    done
    # What the cache has no name for starts now, beside the check of the rest.
    for i in "${!keys[@]}"; do
        k=${keys[i]}; s="$u/${U_SUM[k]}"
        [ -f "$s.o" ] && [ -f "$s.key" ] && [ -f "$s.sum" ] || blz_units_compile "$k"
    done
    [ ${#want[@]} -gt 0 ] || return 0
    ln -t "$U_STAGE/hit" -- "${want[@]}" 2> /dev/null || cp -t "$U_STAGE/hit" -- "${want[@]}" 2> /dev/null
    # All the inputs in one comparison and all the objects in one: the sizes are
    # equal one by one, so equal wholes are equal parts. One that is not sends
    # each to be asked for itself.
    mine=()
    for k in "${keys[@]}"; do
        s="$U_STAGE/hit/${U_SUM[k]}"
        [ -f "$s.o" ] && [ -f "$s.key" ] && [ -f "$s.sum" ] || continue
        h=""; read -r h < "$s.sum" || true
        [[ "$h" =~ ^[0-9a-f]{64}$ ]] || continue
        ks+=("$k"); mine+=("${U_KEY[k]}"); kept+=("$s.key"); check="$check$h  $s.o"$'\n'
    done
    [ ${#ks[@]} -gt 0 ] || return 0
    mapfile -t sizes < <(stat -c %s -- "${mine[@]}" "${kept[@]}")
    i=${#ks[@]}
    if [ ${#sizes[@]} -eq $((2 * i)) ] && [ "${sizes[*]:0:i}" = "${sizes[*]:i}" ] && cat -- "${mine[@]}" | cmp -s - <(cat -- "${kept[@]}") \
       && printf '%s' "$check" | sha256sum -c --status 2> /dev/null; then
        for k in "${ks[@]}"; do U_OBJ[k]="$U_STAGE/hit/${U_SUM[k]}.o"; done
    else
        for k in "${ks[@]}"; do
            s="$U_STAGE/hit/${U_SUM[k]}"; h=$(< "$s.sum")
            cmp -s "${U_KEY[k]}" "$s.key" && blz_units_sum "$s.o" && [ "${U_SUMS[0]:-}" = "$h" ] && U_OBJ[k]="$s.o"
        done
    fi
    for k in "${ks[@]}"; do [ -z "${U_OBJ[k]:-}" ] || U_USED+=("$U_STAGE/hit/${U_SUM[k]}".{o,key,sum}); done
}

# blz_units_bindings: start the compile of the bindings' unit, in the folder and with the
# environment that the one unit is compiled in, since a C header is read there. It has no
# sum, so it is not kept.
blz_units_bindings() {
    U_OBJ[U_BINDS]="$U_DIR/$U_BINDS.o"
    blz_units_here -DBLITZ_UNIT_PROGRAM -include-pch "$U_RT/pch" -x c -c - -o "${U_OBJ[U_BINDS]}" < "$BLZ_UNITS_DIR/u$U_BINDS.c" 2> /dev/null & U_BOUND=$!
    U_RUN+=("$U_BOUND"); U_MADE+=("$U_BINDS")
    # What it asks of the program's bindings is asked beside it, where it reads what it does. It is a job
    # of 20 ms, and not counted.
    blz_extern_asks "" "$U_CC" "$BLZ_UNITS_DIR/u$U_BINDS.c" "${U_FLAGS[@]}" -DBLITZ_UNIT_PROGRAM -include-pch "$U_RT/pch"
}
# blz_units_here <flags...>: the C compiler as the one unit has it, in place of this shell.
blz_units_here() { exec "$U_CC" "${U_FLAGS[@]}" "$@"; }

# blz_units_over <process>: wait for a compile, and note whose failed.
blz_units_over() {
    wait "$1" && return
    if [ "$1" = "$U_BOUND" ]; then U_REFUSED="the unit of the C headers does not compile"; else U_BAD=1; fi
}

# blz_units_compile <k>...: start those with no object, as many at once as the
# machine has processors and memory for; BLZ_UNITS_JOBS, where the caller is one
# of several, says how many instead. The caller waits for U_RUN.
blz_units_compile() {
    local k s
    for k in "$@"; do
        [ -z "${U_OBJ[k]:-}" ] || continue
        # Two start before the machine is asked: an edit has no third, and to ask is 23
        # processes.
        if [ ${#U_RUN[@]} -ge 2 ] && [ -z "$U_JOBS" ]; then
            # What one compile of a unit holds: 149 MB at the most, over the 85
            # units of src/typechecker_test.blz and the 17 of a program outside
            # this repository.
            # shellcheck source=tools/fanout.sh
            U_JOBS=$(. "$BLZ_UNITS_TOOLS/fanout.sh" && blz_fanout_jobs 160) 2> /dev/null
            [[ "$U_JOBS" =~ ^[1-9][0-9]*$ ]] || U_JOBS=1
        fi
        if [ -n "$U_JOBS" ] && [ ${#U_RUN[@]} -ge "$U_JOBS" ]; then blz_units_over "${U_RUN[0]}"; U_RUN=("${U_RUN[@]:1}"); fi
        # Made under the name it is kept by. Two units of one text: one is kept.
        s="${U_SUM[k]:-}"
        U_OBJ[k]="$U_STAGE/new/$s.o"
        case " ${U_KEPT:-} " in *" $s "*) s="" ;; esac
        if [ -n "$s" ]; then U_KEPT="$U_KEPT $s"; else U_SUM[k]=""; U_OBJ[k]="$U_DIR/$k.o"; fi
        blz_units_clang_job -DBLITZ_UNIT_PROGRAM -include-pch "$U_RT/pch" -x c -c - -o "${U_OBJ[k]}" < "$BLZ_UNITS_DIR/u$k.c" 2> /dev/null & U_RUN+=($!)
        U_MADE+=("$k")
    done
}

# blz_units_store <entry>: keep what was compiled, and let go of what the cache
# has no room for. It runs beside the link, which reads the same objects: they
# take a second name in the cache.
blz_units_store() {
    local u="$1/u" k s i kept=() files=() keys=() size="$U_GREW"
    # Used now: what goes first is what was used longest ago (a second name is
    # the same file).
    touch -c -- "$U_AT/list" "$U_AT/prefix.h" "$1/sums" "$1/key" "$1/pch" "$1/rt.o" "$1/link" "${U_USED[@]}"
    for k in "${U_MADE[@]}"; do
        [ -n "${U_SUM[k]:-}" ] || continue
        kept+=("$k"); files+=("${U_OBJ[k]}"); keys+=("${U_KEY[k]}")
    done
    [ ${#kept[@]} -gt 0 ] || return 0
    blz_units_sum "${files[@]}" "${keys[@]}"
    [ ${#U_SUMS[@]} -eq $((2 * ${#kept[@]})) ] || return 0
    files=()
    for i in "${!kept[@]}"; do
        k="${kept[i]}"; s="$U_STAGE/new/${U_SUMS[i + ${#kept[@]}]}"
        [ "${U_OBJ[k]}" = "$s.o" ] || cp "${U_OBJ[k]}" "$s.o" || return 0
        # A byte bash cannot hold leaves a key that no input equals.
        blz_units_text "${U_KEY[k]}"
        printf '%s' "$U_TEXT" > "$s.key" && printf '%s\n' "${U_SUMS[i]}" > "$s.sum" || return 0
        files+=("$s.o" "$s.key" "$s.sum")
    done
    while read -r s; do size=$((size + s)); done < <(stat -c %s -- "${files[@]}")
    ln -f -t "$u" -- "${files[@]}" 2> /dev/null || cp -f -t "$u" -- "${files[@]}" 2> /dev/null || return 0
    blz_units_room $((size / 65536 + 1))
}

# blz_units_room <n>: n times 64 KB were written. `grown` holds a byte for each
# since the cache was last measured, so measuring it is paid once in a sixteenth
# of its size, not on every build.
blz_units_room() {
    local mb="${BLITZ_UNIT_CACHE_MB:-1024}" grown
    [[ "$mb" =~ ^[0-9]+$ ]] || mb=1024
    printf '%*s' "$1" '' >> "$U_ROOT/grown"
    IFS= read -rd '' grown < "$U_ROOT/grown"
    [ ${#grown} -ge "$mb" ] || return 0
    : > "$U_ROOT/grown"
    # The newest that fit in three quarters of the room stay. A file a build in
    # hand has a second name for is one file.
    (cd "$U_ROOT" && find . -type f ! -name grown -printf '%T@ %i %s %p\n' 2> /dev/null | sort -rn \
        | awk -v room="$mb" 'BEGIN { room = room * 786432 } { if (!seen[$2]++) used += $3; if (used > room) print $4 }' | xargs -r rm -f --)
    # A folder that is empty now may be one that a build beside this has just made, to put something in: only
    # what nobody has touched for an hour goes.
    find "$U_ROOT" -mindepth 1 -depth -type d -empty -mmin +60 -delete 2> /dev/null
    return 0
}
