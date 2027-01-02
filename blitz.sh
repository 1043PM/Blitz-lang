#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# This script by absolute path. The maintenance commands re-exec it (`rebuild`
# hands on to `test`, `check` runs each phase) after entering SCRIPT_DIR, where a
# relative "$0" names another file or none.
BLZ_SELF="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
BUILD_DIR="$SCRIPT_DIR/build"
# The programs that `run` and `test` build, apart from the toolchain's own files:
# a program is called what its file is, and blitzc.blz is a file's name too.
PROGRAMS_DIR="$BUILD_DIR/programs"
LIB_DIR="$SCRIPT_DIR/lib"
# std/ is read from $BLITZ_HOME, from any working directory. It is this tree's,
# whatever the caller has set: the compiler, lib/ and the tools that this script
# runs are this tree's too, and a library of another one is not theirs.
export BLITZ_HOME="$SCRIPT_DIR"

# The C flags that define what emitted C MEANS (-fwrapv -ffp-contract=off). Every gcc invocation
# below passes "$BLZ_CSEM"; tools/lint_cflags.sh enforces it. Missing is fatal:
# building without them would give the same program a different meaning.
if [ ! -f "$SCRIPT_DIR/tools/cflags.sh" ]; then
    echo "blitz: $SCRIPT_DIR/tools/cflags.sh is missing — it defines the C flags every build needs" >&2
    exit 1
fi
# shellcheck source=tools/cflags.sh
. "$SCRIPT_DIR/tools/cflags.sh"
# Every scratch file and directory a run of this script makes is added to
# BLZ_SCRATCH, and this one EXIT trap removes them whatever the run's outcome —
# a failure, an interrupt or a timeout as much as a pass. No other `trap … EXIT`
# is set below: a later one would replace this one, and with it the cleanup
# (tools/lint_scratch_cleanup.py).
BLZ_SCRATCH=()
blz_cleanup() {
    [ -z "${BLZ_BESIDE:-}" ] || blz_beside_stop
    # What a build from units still compiles is stopped with it (a Ctrl-C does not
    # reach a job of a shell).
    [ -z "${U_DIR:-}" ] || blz_units_end
    [ "${#BLZ_SCRATCH[@]}" -eq 0 ] || rm -rf -- "${BLZ_SCRATCH[@]}"
}
trap blz_cleanup EXIT

# The precompiled runtime header every native compile of emitted C reads its
# prefix through (blz_pch_args); optional — without it a compile reads the header.
# shellcheck source=tools/pch.sh
[ -f "$SCRIPT_DIR/tools/pch.sh" ] && . "$SCRIPT_DIR/tools/pch.sh"
# The edit loop's program from C units, reusing the objects of those that did not
# change (BLITZ_UNITS=1; off by default). Where they cannot be had, the one unit
# is compiled. The driver is read by the build that asks for units and by no other,
# and handed to no process: a shell that starts reads every function it was handed,
# and a build starts thirty processes.
blz_units_load() {
    declare -F blz_units_begin > /dev/null && return
    [ -f "$SCRIPT_DIR/tools/units.sh" ] || return 1
    # shellcheck source=tools/units.sh
    . "$SCRIPT_DIR/tools/units.sh"
}
# blz_units_start <dir>: a build from units begun in <dir>, which this makes: all of it
# that does not hang on the program (blz_units_begin, whose status this is). The one
# place that has such a build's flags.
blz_units_start() {
    local rc=0
    # A run that is stopped leaves nothing either (blz_units_stopped): the name is
    # known before the folder is made. `mkdir` refuses one that is there, a link
    # included.
    blz_units_guard "$1"
    if ! mkdir -m 700 "$1" "$1/c" "$1/e" 2> /dev/null; then blz_units_end; return 1; fi
    # shellcheck disable=SC2086
    blz_units_begin "$1" "$BLZ_EDIT_CC" "$LIB_DIR" ${BLZ_CSEM:?tools/cflags.sh was not sourced} $BLZ_CSIZE -O0 $BLZ_CCHAIN $BLZ_CRETIRE 2>> "${BLITZ_UNITS_LOG:-/dev/null}" || { rc=$?; BLZ_UNITS_DIR=""; }
    return $rc
}
blz_units_folder() { U_NAME="${TMPDIR:-/tmp}/blitz-units.$BASHPID.$RANDOM$RANDOM"; }
# blz_units_prepare: the runtime of a build from units, made before a program asks for
# it: most of what the first one waits for. `rebuild` and `blz link` ask for it, as a
# process of its own (units-runtime), and it never fails them: what goes wrong is one
# line here, and the first program makes the runtime. Nothing is said where the system
# or the C compiler has no units to build from (2), nor with BLITZ_UNITS=0, which wants
# none.
blz_units_prepare() {
    local rc=0 why=""
    BLZ_UNITS_DIR=""; U_DIR=""; U_STAGE=""
    [ "${BLITZ_UNITS:-1}" != 0 ] && blz_units_load || return 0
    blz_units_folder
    # What the driver says stays with this: a line of the caller's log is a program.
    local BLITZ_UNITS=1 BLITZ_UNITS_LOG="$U_NAME/why"
    blz_units_start "$U_NAME" && blz_units_warm 2>> "$BLITZ_UNITS_LOG" || rc=$?
    why=$(grep -m1 '^one unit: ' "$BLITZ_UNITS_LOG" 2> /dev/null) || why="one unit: no room in ${TMPDIR:-/tmp}"
    [ -z "${U_DIR:-}" ] || blz_units_end
    [ $rc -eq 0 ] || [ $rc -eq 2 ] \
        || echo "blz: the runtime was not compiled ahead (${why#one unit: }); the first program compiles it." >&2
}
# blz_units_emit <out.c> <command...>: blz_emit, with the units written beside
# the C when a build from them is asked for and can be had.
blz_units_emit() {
    local rc=0
    BLZ_UNITS_DIR=""; U_DIR=""; U_STAGE=""
    if [ -n "${BLITZ_UNITS:-}" ] && [ "$BLITZ_UNITS" != 0 ] && blz_units_load; then
        blz_units_folder; blz_units_start "$U_NAME" || true
    fi
    BLITZ_UNITS_DIR="$BLZ_UNITS_DIR" blz_emit "$@" || rc=$?
    [ $rc -eq 0 ] || [ -z "$U_DIR" ] || blz_units_end
    return $rc
}

# blz_units_cc <src.c> <out-bin>: the binary, from the units blz_units_emit left;
# fails when it left none or they do not build, and the caller compiles <src.c>.
# What goes wrong on the way, a full disk say, is no error of the program's: it is
# said in the log alone.
blz_units_cc() {
    local rc=1
    # shellcheck disable=SC2046
    [ -z "${BLZ_UNITS_DIR:-}" ] || { blz_units_build "$2" $(blz_extern_libs "$1") 2>> "${BLITZ_UNITS_LOG:-/dev/null}" && { rc=0; [ -z "$U_WARNED" ] || printf '%s\n' "${U_WARNED%$'\n'}" >&2; }; }
    [ -z "${U_DIR:-}" ] || blz_units_end
    return $rc
}
# The C compiler of the edit loop: the -O0 build `run` and `test` make of
# emitted C and whose C diagnostics they discard (-w). Its only job there is to
# be fast, and clang is: on rosetta/010_state_machine the whole `blz run` takes
# 117 ms with clang and 162 ms with gcc, and on a 5 000-function program 2.67 s
# against 5.08 s (means, #391 rule 4). So it is clang when clang
# is installed, else gcc; BLITZ_CC=<compiler> chooses it instead. The builds
# whose C diagnostics ARE the product stay on gcc whatever this says: the
# `--json` compile, whose accepted C is BLZ_CWARN — a gcc warning set — and
# whose report reads gcc's notes (API_emitGccReport); the compiler's own build,
# rosetta, examples and doc snippets, which gate on BLZ_CWARN. So does
# `--release`: an optimized build is judged by how fast it RUNS, and every
# benchmark measures the gcc -O3 build (.github/scripts/bench.py). The semantic
# flags (BLZ_CSEM) are the same under either compiler. EXPORTED, for the
# suite's parallel workers.
# EVIDENCE(perf-flags): the edit loop takes clang where the PATH has it and gcc otherwise
# EVIDENCE(install-needs-gcc): the edit loop takes clang where the PATH has it and gcc otherwise, and a --release build is gcc whatever it takes
# EVIDENCE(contrib-clang): clang builds the edit loop where installed, and BLITZ_CC chooses
if [ -n "${BLITZ_CC:-}" ]; then
    # EVIDENCE(src-cc): the C is compiled by clang where the edit loop finds it, by gcc otherwise
    BLZ_EDIT_CC="$BLITZ_CC"
elif command -v clang > /dev/null 2>&1; then
    BLZ_EDIT_CC=clang
else
    BLZ_EDIT_CC=gcc
fi
export BLZ_EDIT_CC

# blz_stop_chain: `run` and `test` name the calls that reached a program's stop
# (tools/stop_chain.sh, R70 R1).
if [ ! -f "$SCRIPT_DIR/tools/stop_chain.sh" ]; then
    echo "blitz: $SCRIPT_DIR/tools/stop_chain.sh is missing — \`run\` and \`test\` report a stop through it" >&2
    exit 1
fi
# shellcheck source=tools/stop_chain.sh
. "$SCRIPT_DIR/tools/stop_chain.sh"
# blz_emit: every compile whose C is then linked goes through it, so gcc only
# ever sees C this invocation produced (tools/blz_emit.sh).
if [ ! -f "$SCRIPT_DIR/tools/blz_emit.sh" ]; then
    echo "blitz: $SCRIPT_DIR/tools/blz_emit.sh is missing — every compile-then-link goes through it" >&2
    exit 1
fi
# shellcheck source=tools/blz_emit.sh
. "$SCRIPT_DIR/tools/blz_emit.sh"
# ── Launcher-side JSON error envelope ──
# The identity rule (tools/lint_json_ident.sh) covers EVERY JSON document Blitz
# writes, and the launcher writes some of them — before the compiler runs, or
# instead of it. One emitter here for the same reason JSON_emitToolIdent() is one
# emitter in src/json_emit.blz: the alternative is the same two keys typed at
# four sites, where they drift.
#
# `version` is read off the compiler when one is present, and is `null` when it
# is not. That null is not a shrug — the binary is what CARRIES the version, so
# "blitzc not found" is precisely the case where it cannot be known, and
# guessing it or hardcoding a second copy would be worse than saying so.
#
# The message can hold a word of the command line, which can hold any byte, so it
# is escaped as std/json.blz's JSON_appendEscaped does it: one that is no part
# of a UTF-8 character goes out as \ufffd.
blz_json_text() {
    local LC_ALL=C text="$1" slash='\' code byte short rest whole tail=$'[\x80-\xbf]'
    text=${text//"$slash"/"$slash$slash"}
    text=${text//'"'/"$slash"'"'}
    case "$text" in
        *[[:cntrl:]]*)
            for code in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31; do
                printf -v byte "\\$(printf '%03o' "$code")"
                case "$code" in 8) short=b ;; 9) short=t ;; 10) short=n ;; 12) short=f ;; 13) short=r ;; *) printf -v short 'u%04x' "$code" ;; esac
                text=${text//"$byte"/"$slash$short"}
            done ;;
    esac
    case "$text" in
        *[$'\x80'-$'\xff']*)
            # As many whole characters as there are, and then one byte that is in none.
            whole=$'^([\x01-\x7f]|[\xc2-\xdf]'$tail$'|\xe0[\xa0-\xbf]'$tail$'|[\xe1-\xec\xee\xef]'$tail$tail
            whole+=$'|\xed[\x80-\x9f]'$tail$'|\xf0[\x90-\xbf]'$tail$tail$'|[\xf1-\xf3]'$tail$tail$tail$'|\xf4[\x80-\x8f]'$tail$tail')+'
            rest=$text text=""
            while [ -n "$rest" ]; do
                if [[ "$rest" =~ $whole ]]; then text+=${BASH_REMATCH[0]}; rest=${rest:${#BASH_REMATCH[0]}}; else text+="${slash}ufffd"; rest=${rest:1}; fi
            done ;;
    esac
    printf '%s' "$text"
}
blz_json_error() {
    local msg="$1" ver='null' bin="" v=""
    if [ -f "$BUILD_DIR/blitzc.exe" ]; then
        bin="$BUILD_DIR/blitzc.exe"
    elif [ -f "$BUILD_DIR/blitzc" ]; then
        bin="$BUILD_DIR/blitzc"
    fi
    if [ -n "$bin" ]; then
        v=$("$bin" --version 2>/dev/null | awk '{print $2}')
        [ -n "$v" ] && ver="\"$v\""
    fi
    printf '{"tool":"blitz","version":%s,"success":false,"error":"%s"}\n' "$ver" "$(blz_json_text "$msg")"
}
# The one way this script ends a command that takes --json without a result of
# its own: a refusal and a failure of the machine alike.
# Asked of the whole command line, so that it holds before the arguments are read.
BLZ_JSON_ASKED=false
for arg in "$@"; do [ "$arg" != --json ] || BLZ_JSON_ASKED=true; done
blz_emit_lost() {
    if ${BLZ_JSON_ASKED:-false}; then
        blz_json_error "$1"
    else
        echo "$1" >&2
    fi
}
blz_usage_fail() {
    blz_emit_lost "$1"
    exit 1
}

# ── The toolchain a --target builds and runs with ──
# Found by tools/wasi_toolchain.sh, which the gate that checks the target reads
# too; a missing piece stops with E_TARGET_TOOLCHAIN naming it. The compiler has
# already accepted the target name, so an unknown one never reaches here.
blz_target_toolchain() {
    local need_runtime=0
    $IS_RUN && need_runtime=1
    . "$SCRIPT_DIR/tools/wasi_toolchain.sh"
    blz_wasi_toolchain "$need_runtime"
    if [ -n "$WASI_MISSING" ]; then
        blz_usage_fail "E_TARGET_TOOLCHAIN: building for $1 needs $WASI_MISSING"
    fi
}

# ── What a wasm32-wasip1 module is handed: its grant, projected ──
# R73 §3.8. A WASI host gives a module nothing it does not preopen, so
# the module gets exactly the directories its grant needs — the compiler states
# them in the C it emits, one `// blitz-preopen: <create|keep> <dir>` line each
# (Grant_host_dirs, CodeGen_emit_preopens), the directory percent-encoded — and
# nothing else: no file grant, no preopen.
#
# wasi-libc resolves every path against one root, so a module started at `/`
# reads `data/x` and `/data/x` as the same path; natively the first is beneath
# the launch directory and the second beneath the root. So each directory is
# preopened under its ABSOLUTE name — the launch directory and the grant's
# spelling joined, without the `.` and empty components wasi-libc drops — and
# the module is told the launch directory (BLITZ_LAUNCH_DIR), which the runtime
# enters before the program's first line (lib/preamble.h,
# __blitz_wasi_enter_launch_dir). A directory nobody granted cannot be entered,
# so when no preopen holds the launch directory it is stood in for by an empty
# one the module cannot write: entering it succeeds, and a relative path no
# grant covers finds nothing there, as natively the kernel refuses it.
#
# The host side of each preopen is the directory as the kernel resolves it from
# the launch directory, reached through a link in the side directory, so the
# `HOST::GUEST` argument never carries the grant's own bytes on its host side.
# A write grant's directory is made first, as the native enforcer makes it; a
# directory that does not exist and is not made is not preopened (natively the
# kernel attaches no rule to it either), and what lies beneath it is an Error
# the program reads. wasmtime takes `--dir` apart at `::`, so a name with `::`
# in it cannot be handed over at all: E_TARGET_PREOPEN, rather than a module
# given some other directory.
#
# The trace file, when one was asked for, is the driver's, not the program's:
# the module writes it in a directory of its own beneath the side directory,
# and it is copied to its place when the module ends.
#
# blz_wasm_preopens <lines> <side dir> sets WASM_ARGS from the emitted C's
# `// blitz-preopen:` lines; when it cannot, it returns 1, with the refusal to
# report in WASM_REFUSE when there is one. The lines are read off this run's
# own C ($C_WORK) before it is installed: the installed name is shared by every
# run, and a concurrent one may have replaced it by the time the module starts.
blz_wasm_norm() {
    local IFS=/ part out=""
    for part in $1; do
        case "$part" in ""|.) ;; *) out="$out/$part" ;; esac
    done
    printf '%s' "${out:-/}"
}
blz_wasm_preopens() {
    local lines="$1" side="$2" launch how enc dir guest host n=0 covered=false seen=$'\n'
    launch=$(pwd)
    WASM_ARGS=()
    WASM_REFUSE=""
    case "$launch" in *::*) WASM_REFUSE="E_TARGET_PREOPEN: the launch directory '$launch' has '::' in its name, which wasmtime's --dir takes apart; run the module from another directory"; return 1 ;; esac
    while IFS=' ' read -r _ _ how enc; do
        dir=$(printf '%b.' "${enc//%/\\x}"); dir=${dir%.}
        [ "$how" = create ] && mkdir -p -- "$dir" 2>/dev/null
        [ -d "$dir" ] || continue
        case "$dir" in /*) guest=$(blz_wasm_norm "$dir") ;; *) guest=$(blz_wasm_norm "$launch/$dir") ;; esac
        case "$seen" in *$'\n'"$guest"$'\n'*) continue ;; esac
        seen="$seen$guest"$'\n'
        case "$guest" in *::*) WASM_REFUSE="E_TARGET_PREOPEN: the directory '$guest' the grant needs has '::' in its name, which wasmtime's --dir takes apart; the module cannot be handed it"; return 1 ;; esac
        host="$side/preopen$n"
        n=$((n + 1))
        ln -s -- "$(cd -- "$dir" && pwd -P)" "$host" || return 1
        WASM_ARGS+=(--dir "$host::$guest")
        case "$launch/" in "$guest"/*) covered=true ;; esac
        [ "$guest" = / ] && covered=true
    done < <(grep -E '^// blitz-preopen: (create|keep) ' <<< "$lines")
    if ! $covered; then
        mkdir -p "$side/launch" && chmod 555 "$side/launch" || return 1
        WASM_ARGS+=(--dir "$side/launch::$launch")
    fi
    WASM_ARGS+=(--env "BLITZ_LAUNCH_DIR=$launch")
    if [ -n "$TRACE_FILE" ]; then
        mkdir -p "$side/trace" || return 1
        WASM_ARGS+=(--dir "$side/trace::$side/trace" --env "BLITZ_TRACE_FILE=$side/trace/trace")
    fi
}

# ── A command about this checkout reads THIS checkout ──
# The compiler resolves an import against the importing file's directory, then
# the WORKING directory. For a user's program that is right: its relative paths
# and CWD-relative imports are the user's. For a command whose subject is this
# checkout it is wrong — src/main.blz imports "src/lexer.blz", and a working
# directory that is ANOTHER checkout (a worktree under .claude/worktrees/)
# answers it. The self-compile then paired this checkout's main.blz with that
# one's src/: loudly where the two trees' private names differed
# (60 E_PRIVATE), silently wherever they did not.
#
# So such a command runs INSIDE the checkout, with BLITZ_HOME pointing at it:
# every root that can answer is this tree's — for the compiler, and for every
# tool and re-exec downstream, which inherit both. Which commands those are is
# decided once (IS_TREE_CMD below, and the `rosetta` dispatch ahead of it); the
# branches do not each have to remember, and test/api_test_tree_cwd.sh fails on
# a command blitz.sh accepts that nobody has classified.
blz_enter_tree() {
    local here there d
    here="$(pwd -P)"
    there="$(cd "$SCRIPT_DIR" && pwd -P)"
    # Say so when the caller stands in a different checkout. The command no
    # longer mixes the two trees, which makes it easy to check the wrong one
    # without noticing: `blz check` in a worktree checks the checkout `blz`
    # belongs to.
    d="$here"
    while [ "$d" != "/" ]; do
        if [ -f "$d/blitz.sh" ] && [ -f "$d/src/main.blz" ]; then
            if [ "$d" != "$there" ]; then
                echo "blitz: '$*' operates on the checkout at $there, the one this blitz.sh belongs to — not on $d, which holds the working directory. For that one, run: $d/blitz.sh $*" >&2
            fi
            break
        fi
        d="$(dirname "$d")"
    done
    cd "$SCRIPT_DIR" || exit 1
}

# build/ is git-ignored, so a fresh clone has none — and ten command branches
# below write into it and exit before ever reaching a `mkdir`. Create it here,
# beside the definition, so no branch can be added without it. (It used to be
# created ~750 lines down, past every one of those exits, which is why
# `recover` — the command whose whole job is a machine with no build/ — died on
# a shell redirect instead of reporting a recovery verdict.)
mkdir -p "$BUILD_DIR"

# ── The emitted-C warning gate. ────────────────────────────────────────────
# Every gcc invocation below used to pass `-w`, so the compiler had never seen a
# warning about the C it generates. Behind that flag sat 84 sites of undefined
# behaviour (an exhaustive `match` in tail position with no `else`), an
# "Automagic Void" HOF that never returned, a clamp that a negative value walked
# straight past, string literals a conforming C99 compiler would corrupt via
# trigraphs, and `u64` constants with no valid C99 type. None of it was visible
# to any check, because the one tool that could see it was switched off.
#
# This is an INCLUSION list, and the distinction is the whole design. It asserts
# something checkable and true — "these classes are clean" — where an exclusion
# list ("ignore these") asserts nothing and is where the next defect hides. It
# GROWS BY FIXING: to add a class, drive it to zero first. `-Werror=X` also
# ENABLES X, so unlisted classes are simply not claimed rather than suppressed,
# and a new GCC's new warnings cannot break the build until someone adopts them
# deliberately — which `-Wall -Werror` could not promise.
#
# Deliberately NOT listed, with reasons that have to survive scrutiny:
#   unused-{function,parameter,variable,const-variable}  — a C compiler cannot
#     tell a generated uniform signature (`__blitz_arena` in a test that does
#     not allocate) or a whole-preamble include from an author's dead local.
#     The question is real but belongs in the TYPECHECKER, where the distinction
#     exists. Same stance as Round 57's F5: own the diagnostic, don't inherit it.
#   maybe-uninitialized — heuristic, fires differently per GCC version, and
#     Blitz already OWNS this question as L006 definite assignment.
#   xor-used-as-pow — a false positive by construction: `0b1010 ^ 0b0101` is a
#     legitimate XOR that reaches C as `10^5`.
#   shadow — 90 hits, all scoped match-arm bindings; not in -Wall for a reason.
BLZ_CWARN="-Werror=return-type -Werror=implicit-function-declaration \
-Werror=implicit-int -Werror=incompatible-pointer-types -Werror=int-conversion \
-Werror=pointer-sign -Werror=sign-compare -Werror=absolute-value \
-Werror=trigraphs -Werror=uninitialized -Werror=array-bounds \
-Wformat -Werror=format-security -Werror=stringop-overflow \
-Werror=free-nonheap-object -Werror=use-after-free -Werror=dangling-pointer"

# ── What a shell can have left that would make this checkout's own gates lie. ──
# blz_switch_refusal <command>: the refusal, or nothing. A switch takes findings away from
# every compile below it, so a gate, or a compiler that a rebuild installs, was judged by less
# than it says (src/diag_ablate.blz, THE RULE OF A SWITCH; a `quiet` list is our own harness's,
# which knows). And a variable by which a tool hands a suite its tests, or another compiler,
# leaves a rebuild or a check that ran a part and says that it ran the whole.
blz_switch_refusal() {
    local v
    case "${BLITZ_ABLATE:-}" in
        ""|quiet|quiet,*) ;;
        *) echo "E_ENV_SWITCH: BLITZ_ABLATE=$BLITZ_ABLATE keeps the compiler from telling what it finds of those codes, so \`$1\` would answer for what nobody checked. Unset the variable."; return ;;
    esac
    if [ -n "${BLITZ_STD_MISS:-}" ]; then
        echo "E_ENV_SWITCH: BLITZ_STD_MISS=$BLITZ_STD_MISS leaves a function of std/ out of a program that names it, so \`$1\` would answer for another compiler. Unset the variable."; return
    fi
    if [ -n "${BLITZ_LC_MODEL_SELFTEST:-}" ]; then
        echo "E_ENV_SWITCH: BLITZ_LC_MODEL_SELFTEST=$BLITZ_LC_MODEL_SELFTEST plants a fault in the lifetime model, so \`$1\` would answer for what nobody checked. Unset the variable."; return
    fi
    case "$1" in rebuild|check|recover) ;; *) return ;; esac
    for v in BLITZ_TEST_ONLY BLITZ_TEST_LIST BLITZ_ABLATE_PLAN BLITZ_SUITE_COMPILER; do
        if [ -n "${!v:-}" ]; then
            echo "E_ENV_SWITCH: $v=${!v} is how a tool gives the suite its tests or its compiler, so \`$1\` would judge a part and answer for the whole. Unset the variable."; return
        fi
    done
}

# ── run and test <file>, by build/blz_run (tools/run/blz_run.blz): the build and the run of a
#    program without a shell around them, on Linux; the suite's workers are its too (run_one_test,
#    below). What stays with this script: a target's program, a compile through ccache, the flags of
#    other commands, which it refuses, and every build of another platform. BLITZ_RUN=shell asks for
#    those builds here, to compare the two. ──
case "${BLITZ_RUN:-}" in
    ""|driver) BLZ_DRIVER=""; [[ "$OSTYPE" != linux* ]] || [ "${BLITZ_CCACHE:-0}" = 1 ] || BLZ_DRIVER=1 ;;
    shell) BLZ_DRIVER="" ;;
    *) blz_usage_fail "E_ENV_SWITCH: BLITZ_RUN=$BLITZ_RUN: it is \`driver\` (build/blz_run, on Linux) or \`shell\` (blitz.sh). Unset the variable." ;;
esac
export BLZ_DRIVER
blz_by_driver() {
    [ -n "$BLZ_DRIVER" ] || return 1
    local a file=""
    for a in "${@:2}"; do
        case "$a" in --target=*|--text|--compiled|--only=*|--quick|--quick=*) return 1 ;; -*) ;; *) file=1 ;; esac
    done
    # Without a file, `test` is the suite.
    case "${1:-}" in run|units-runtime) ;; test) [ -n "$file" ] ;; *) return 1 ;; esac
}
# Asked before anything runs by it, a file's or the whole suite's: said once, not once per test.
blz_need_driver() {
    local how="install the release again"
    [ ! -x "$BUILD_DIR/blz_run" ] || return 0
    [ ! -d "$SCRIPT_DIR/src" ] || how="\`$SCRIPT_DIR/tools/run/make.sh\` builds it, and so does \`blz rebuild\`"
    blz_usage_fail "blitz: $BUILD_DIR/blz_run is missing: $how"
}
# The runtime of a tree that is not built yet: nothing is wrong there, and `blz rebuild` makes both.
if [ "${1:-}" = "units-runtime" ] && [ ! -x "$BUILD_DIR/blz_run" ] && [ ! -x "$BUILD_DIR/blitzc" ]; then exit 0; fi
if blz_by_driver "$@"; then
    blz_need_driver
    export BLZ_CCHAIN BLZ_CWARN
    exec "$BUILD_DIR/blz_run" "$SCRIPT_DIR" "$@"
fi

# ── rosetta: the corpus gate (tools/rosetta.sh). Dispatched here rather than
#    run directly because it compiles emitted C, and the C the build ACCEPTS is
#    BLZ_CWARN above — one definition, handed down instead of copied. ──
if [ "${1:-}" = "rosetta" ]; then
    refusal="$(blz_switch_refusal rosetta)"
    [ -z "$refusal" ] || { echo "$refusal" >&2; exit 1; }
    blz_enter_tree "$@"
    shift
    BLZ_CWARN="$BLZ_CWARN" exec "$SCRIPT_DIR/tools/rosetta.sh" "$@"
fi

# ── regen: every generated file, rewritten by its generator. The files and
#    their generators are tools/generated.tsv; after `git merge origin/master`
#    this also resolves the generated files the merge left unmerged
#    (tools/regen.sh says how, and what the merge train does with the same list). ──
if [ "${1:-}" = "regen" ]; then
    refusal="$(blz_switch_refusal regen)"
    [ -z "$refusal" ] || { echo "$refusal" >&2; exit 1; }
    blz_enter_tree "$@"
    shift
    if [ "$#" -gt 0 ]; then echo "blz regen takes no argument (got: $*)" >&2; exit 2; fi
    exec "$SCRIPT_DIR/tools/regen.sh"
fi

# ── --version / version: forward to the compiler binary — the version
#    constant (Blitz_version, src/pkg.blz) is the single source of truth. ──
if [ "${1:-}" = "--version" ] || [ "${1:-}" = "version" ]; then
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    if [ ! -f "$BLITZC" ]; then
        echo "blitz (native compiler not built — run ./blitz.sh rebuild)" >&2
        exit 1
    fi
    exec "$BLITZC" --version
fi

# ── pkg: pass argv through VERBATIM — internal protocol commands used by
#    the `install` driver below (and testable directly). ──
# ── units-runtime (internal): what `rebuild` and `blz link` ask for, the runtime of a
#    build from units before a program needs it. Never a failure (blz_units_prepare). ──
if [ "${1:-}" = "units-runtime" ]; then
    blz_units_prepare
    exit 0
fi

if [ "${1:-}" = "pkg" ]; then
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    if [ ! -f "$BLITZC" ]; then
        echo "error	blitzc not found in build/ — run ./blitz.sh rebuild" >&2
        exit 1
    fi
    exec "$SCRIPT_DIR/tools/blzc.sh" "$BLITZC" "$@"
fi

# Is <path> there? 1 when nothing is. A link that leads to nothing stops the
# command: it says that a file was there, and `[ -e ]`, `[ -f ]` and the binary
# (which cannot tell a link, #2193) all answer as if none had been.
pkg_there() {
    [ ! -e "$1" ] || return 0
    [ -L "$1" ] || return 1
    echo "✗ $1 is a link to a file that cannot be reached — mend the link, or remove it if there is to be no $1" >&2
    exit 1
}

# ── install: the package-manager driver loop. Bash only moves bytes (curl
#    fetch, tar unpack); the binary makes every decision (resolution,
#    sha256 verification, layout validation, lock writing). ──
if [ "${1:-}" = "install" ]; then
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    [ -f "$BLITZC" ] || { echo "✗ blitzc not found — run ./blitz.sh rebuild" >&2; exit 1; }
    pkg_there blitz.toml || { echo "✗ no blitz.toml in the current directory" >&2; exit 1; }
    command -v curl >/dev/null || { echo "✗ blitz install needs curl on PATH" >&2; exit 1; }
    command -v tar  >/dev/null || { echo "✗ blitz install needs tar on PATH" >&2; exit 1; }

    # What an install that was killed left is no answer to this one.
    if [ -d .blitz/tmp ] && [ ! -L .blitz/tmp ]; then chmod -R u+rwX .blitz/tmp; fi
    rm -rf .blitz/tmp
    mkdir -p .blitz/tmp/manifests .blitz/tmp/asked
    BLZ_SCRATCH+=("$PWD/.blitz/tmp")

    # (A refused package may have closed folders, which the exit could not remove.)
    pkg_die() { echo "✗ $1" >&2; chmod -R u+rwX .blitz/tmp 2>/dev/null || true; exit 1; }

    # The install is of blitz.toml and blitz.lock as they are now: each step reads these
    # copies, and what it fetched is put in place only if the files are still the same.
    ASKED=.blitz/tmp/asked
    COPIES=$("$BLITZC" pkg take-copies "$ASKED") || pkg_die "$(echo "$COPIES" | sed -n 's/^error\t//p')"
    pkg_unchanged() {
        COPIES=$("$BLITZC" pkg same-copies "$ASKED") || pkg_die "$(echo "$COPIES" | sed -n 's/^error\t//p')"
    }

    # Fetch file $2 of mirror number $1 into $3. 0: here it is. 1: the mirror
    # answered that it has none. 2: neither, with the reason in WHY — a refused,
    # broken or cut transfer is no answer, and is not taken for "none". 3: it
    # answered that it may not give it (403), which some hosts say of a missing file.
    # MIRROR_URL and MIRROR_DIR are what `pkg plan` says of each mirror; a folder
    # of this machine is read here and not by curl, so that a file is missing or
    # not at the very path that was read. `!` there is the reason why the address
    # names nothing, and curl reads no file: whatever address it is given.
    MIRROR_URL=(); MIRROR_DIR=()
    pkg_get() {
        local file="${MIRROR_DIR[$1]}" out="$3" code rc=0
        WHY=""
        rm -f "$out"
        if [ "${file#!}" != "$file" ]; then
            WHY="${file#!}"
            return 2
        elif [ -n "$file" ]; then
            case "${OSTYPE:-}:$file" in msys*:/[A-Za-z]:/* | cygwin*:/[A-Za-z]:/*) file="${file#/}" ;; esac
            file="$file/$2"
            if cat -- "$file" > "$out" 2>"$out.err"; then return 0; fi
            [ -e "$file" ] || [ -L "$file" ] || return 1
        else
            code=$(curl -fsSL --proto -file -w '%{http_code}' \
                "${MIRROR_URL[$1]}/$2" -o "$out" 2>"$out.err") || rc=$?
            case "$rc:$code" in
                0:*) return 0 ;;
                22:403) WHY=$(head -n 1 "$out.err"); return 3 ;;
                22:404 | 22:410 | 78:*) return 1 ;;   # 78: a server of ftp has no such file
            esac
        fi
        WHY=$(head -n 1 "$out.err")
        return 2
    }

    # Fetch $1 into $2 from the first mirror that gives it: HIT is its number.
    # When none does, TRIED has a line for each that failed with a reason.
    pkg_fetch() {
        TRIED=""
        for ((HIT = 0; HIT < ${#MIRROR_URL[@]}; HIT++)); do
            if pkg_get "$HIT" "$1" "$2"; then return 0; fi
            [ -z "$WHY" ] || TRIED+=$'\n'"  $WHY"
        done
        return 1
    }

    # Fetch, check and unpack version $2 of package $1. The manifest inside the
    # package joins the ones that `pkg plan` reads, once all of it is checked: the
    # loose copy that a registry has beside it is covered by no sum, and is not read.
    : > .blitz/tmp/taken.tsv
    pkg_take() {
        local name="$1" ver="$2"
        TAR=".blitz/tmp/$name-$ver.tar.gz"
        REL="$name/$ver/$name-$ver.tar.gz"
        pkg_fetch "$REL" "$TAR" || pkg_die "cannot fetch $name-$ver.tar.gz from any mirror$TRIED"

        # Binary verifies the tarball hash (byte-pinned when already locked).
        SHAOUT=$("$BLITZC" pkg check-tarball "$name" "$ver" "$TAR" "$ASKED") \
            || pkg_die "$(echo "$SHAOUT" | sed -n 's/^error\t//p')"
        SHA=$(echo "$SHAOUT" | sed -n 's/^sha\t//p')

        # Transparency-log consistency: if the serving mirror publishes a
        # log.txt, the fetched tarball's sha must match its record (and the
        # log chain must verify). A mirror that says it has none → TOFU
        # (documented v1); one whose log cannot be fetched → refuse.
        GOT=0
        pkg_get "$HIT" log.txt ".blitz/tmp/log-$name.txt" || GOT=$?
        # (Line 0.13 goes on over a 403, and says so: 0.13.0 did, and the project
        # cannot mend the host.)
        if [ "$GOT" = 3 ] && [ "$LANG_LINE" = 0.13 ]; then
            echo "⚠ $name-$ver was not checked against the transparency log ${MIRROR_URL[$HIT]}/log.txt: $WHY" >&2
        fi
        [ "$GOT" != 2 ] && { [ "$GOT" != 3 ] || [ "$LANG_LINE" = 0.13 ]; } || pkg_die "cannot read the transparency log ${MIRROR_URL[$HIT]}/log.txt, which may name another $name-$ver: $WHY — refusing"
        if [ "$GOT" = 0 ]; then
            LC=$("$BLITZC" pkg log-check ".blitz/tmp/log-$name.txt" "$name" "$ver" "$SHA") \
                || pkg_die "$(echo "$LC" | sed -n 's/^error\t//p')"
        fi

        # Decompression-bomb guard: bound the uncompressed size and the entry count
        # before extracting, so a tiny tarball cannot fill the disk. The size is
        # counted, not asked: the one a gzip file states is its last 32 bits, and
        # those of its last member only. (A gzip that breaks off is not heard
        # here, where a reader that stops at the limit looks the same; the
        # listing below reads the same bytes and is.)
        BLZ_MAX_ENTRIES=20000
        BLZ_MAX_UNPACK=$((512 * 1024 * 1024))   # 512 MiB
        USIZE=$(head -c $((BLZ_MAX_UNPACK + 1)) < <(gzip -dc "$TAR" 2>/dev/null) | wc -c)
        [ "$USIZE" -le "$BLZ_MAX_UNPACK" ] \
            || pkg_die "$name-$ver.tar.gz expands to more than $BLZ_MAX_UNPACK bytes — refusing"
        tar -tzf "$TAR" > "$TAR.list" || pkg_die "cannot list the files of $name-$ver.tar.gz — refusing"
        ENTRIES=$(wc -l < "$TAR.list")
        [ "$ENTRIES" -le "$BLZ_MAX_ENTRIES" ] \
            || pkg_die "$name-$ver.tar.gz has $ENTRIES entries (> $BLZ_MAX_ENTRIES) — refusing"
        # Hostile-path pre-scan: absolute entries or .. traversal → refuse.
        if grep -qE '(^/|(^|/)\.\.(/|$))' "$TAR.list"; then
            pkg_die "$name-$ver.tar.gz contains an unsafe path (absolute or ..) — refusing"
        fi
        X=".blitz/tmp/x-$name-$ver"
        rm -rf "$X"; mkdir -p "$X"
        tar --no-same-owner -xzf "$TAR" -C "$X" || pkg_die "cannot extract $name-$ver.tar.gz"
        # No symlinks: a link pointing outside the package escapes the cache. A
        # folder that cannot be listed may hold one, so all are opened first.
        chmod -R u+rwX "$X" || pkg_die "cannot open every folder of $name-$ver.tar.gz — refusing"
        LINKS=$(find "$X" -type l) \
            || pkg_die "cannot look for symlinks in every folder of $name-$ver.tar.gz — refusing"
        [ -z "$LINKS" ] || pkg_die "$name-$ver.tar.gz contains symlinks — refusing"
        LAYOUT=$("$BLITZC" pkg check-layout "$name" "$ver" "$X") \
            || pkg_die "$(echo "$LAYOUT" | sed -n 's/^error\t//p')"

        cp "$X/blitz.toml" ".blitz/tmp/manifests/$name-$ver.toml"
        printf '%s\t%s\t%s\t%s\n' "$name" "$ver" "$SHA" "${MIRROR_URL[$HIT]}/$REL" >> .blitz/tmp/taken.tsv
    }

    # ── Phase 1: ask which packages, take them, and ask again until none is missing ──
    RESOLVED=""
    for _ in $(seq 1 256); do
        PLAN=$("$BLITZC" pkg plan "$ASKED") || pkg_die "$(echo "$PLAN" | sed -n 's/^error\t//p')"
        MIRROR_URL=(); MIRROR_DIR=()
        while IFS=$'\t' read -r kind url folder; do
            [ "$kind" = mirror ] || continue
            case "$folder" in /*) printf -v folder %b "$folder" ;; esac
            MIRROR_URL+=("$url"); MIRROR_DIR+=("$folder")
        done <<< "$PLAN"
        LANG_LINE=$(echo "$PLAN" | sed -n 's/^line\t//p')
        NEED=$(echo "$PLAN" | sed -n 's/^need\t//p')
        RESOLVED=$(echo "$PLAN" | sed -n 's/^resolved\t//p')
        # Before anything is fetched; a project without dependencies asks no lock.
        [ -z "$NEED$RESOLVED" ] || pkg_there blitz.lock || true
        [ -n "$NEED" ] || break
        [ "${#MIRROR_URL[@]}" -gt 0 ] || pkg_die "dependencies need fetching but [registry] mirrors is empty"
        while IFS=$'\t' read -r name ver; do
            [ -n "$name" ] || continue
            # Why a package can't be used goes to `pkg plan`, which tells it if that
            # version is needed. (`||` would switch `set -e` off inside.)
            set +e
            (
                set -e
                pkg_die() { printf '%s\t%s\t%s' "$name" "$ver" "$1" > ".blitz/tmp/manifests/$name-$ver.unread"; exit 1; }
                pkg_take "$name" "$ver"
            )
            TOOK=$?
            set -e
            [ "$TOOK" = 0 ] || [ -f ".blitz/tmp/manifests/$name-$ver.unread" ] || pkg_die "cannot take $name-$ver"
        done <<< "$NEED"
    done
    # A registry can go on for ever, so the rounds have an end, and an install that
    # comes to it fails: a truncated one is never written.
    [ -z "$NEED" ] || pkg_die "after 256 rounds of fetching, packages are still missing: $(echo "$NEED" | sed 's/\t/ /' | paste -sd ',' - | sed 's/,/, /g'). Each round fetches what the round before asked for, and 256 is the most: the packages need each other more than 256 levels deep, or the registry has no end"
    # Zero deps → no lockfile. Drop a stale one (e.g. after removing the last dep).
    if [ -z "$(echo "$RESOLVED" | head -1)" ]; then
        pkg_unchanged
        rm -f blitz.lock
        echo "✓ no dependencies; blitz.lock removed"
        exit 0
    fi

    # ── Phase 2: the packages that were chosen, of all that were taken ──
    while IFS=$'\t' read -r name ver; do
        [ -n "$name" ] || continue
        awk -F '\t' -v n="$name" -v v="$ver" '$1 == n && $2 == v { print; found = 1; exit } END { exit !found }' \
            .blitz/tmp/taken.tsv >> .blitz/tmp/lockplan.tsv || pkg_die "$name-$ver was chosen and not taken — a defect of blitz.sh"
    done <<< "$RESOLVED"

    # ── Phase 3: everything verified — deploy atomically, then write the lock ──
    mkdir -p .blitz/pkg
    pkg_unchanged
    while IFS=$'\t' read -r name ver _sha _url; do
        [ -n "$name" ] || continue
        rm -rf ".blitz/pkg/$name-$ver"
        mv ".blitz/tmp/x-$name-$ver" ".blitz/pkg/$name-$ver"
    done < .blitz/tmp/lockplan.tsv

    LOCKOUT=$("$BLITZC" pkg write-lock .blitz/tmp/lockplan.tsv "$ASKED") \
        || pkg_die "$(echo "$LOCKOUT" | sed -n 's/^error\t//p')"
    COUNT=$(echo "$LOCKOUT" | sed -n 's/^count\t//p')

    if [ -d .git ] && ! grep -qx '\.blitz/' .gitignore 2>/dev/null; then
        # Ensure a trailing newline first, or `.blitz/` would fuse onto an
        # existing last line that lacks one (e.g. `node_modules` → `node_modules.blitz/`).
        [ -s .gitignore ] && [ -n "$(tail -c1 .gitignore)" ] && printf '\n' >> .gitignore
        echo '.blitz/' >> .gitignore
    fi
    if [ -n "$COUNT" ]; then
        echo "$LOCKOUT" | sed -n 's/^change\t/  /p'
        echo "✓ installed $COUNT package(s); blitz.lock written"
    else
        echo "✓ installed $(echo "$LOCKOUT" | sed -n 's/^same\t//p') package(s); blitz.lock is as it was"
    fi
    exit 0
fi

# ── add / remove: mutate blitz.toml's [deps], then re-resolve (install).
#    The binary owns the format-preserving edit; bash owns the arg parsing
#    and the re-install. ──
if [ "${1:-}" = "add" ] || [ "${1:-}" = "remove" ]; then
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    [ -f "$BLITZC" ] || { echo "✗ blitzc not found — run ./blitz.sh rebuild" >&2; exit 1; }
    pkg_there blitz.toml || { echo "✗ no blitz.toml in the current directory" >&2; exit 1; }
    # A lock that is a link to nothing is heard before blitz.toml changes, unless no
    # dependency is left that it could pin: asked of a copy.
    if [ -L blitz.lock ] && [ ! -e blitz.lock ]; then
        LEFT=need
        if [ "$1" = remove ]; then
            COPY=$(mktemp -d "${TMPDIR:-/tmp}/blitz_remove.XXXXXX"); BLZ_SCRATCH+=("$COPY"); cp blitz.toml "$COPY/"
            LEFT=$(cd "$COPY" && "$BLITZC" pkg remove-dep "${2:-}" > /dev/null 2>&1 && "$BLITZC" pkg plan . | grep '^need') || LEFT=""
        fi
        [ -z "$LEFT" ] || pkg_there blitz.lock || true
    fi

    if [ "${1:-}" = "add" ]; then
        spec="${2:-}"
        [ -n "$spec" ] || { echo "✗ usage: blz add <name>@<version>" >&2; exit 1; }
        name="${spec%@*}"; ver="${spec#*@}"
        if [ "$ver" = "$spec" ]; then
            echo "✗ specify a version: blz add $name@<version> (there is no registry index to resolve 'latest' in v1)" >&2
            exit 1
        fi
        OUT=$("$BLITZC" pkg add-dep "$name" "$ver") \
            || { echo "✗ $(echo "$OUT" | sed -n 's/^error\t//p')" >&2; exit 1; }
        echo "✓ added $name = \"$ver\" to blitz.toml"
    else
        name="${2:-}"
        [ -n "$name" ] || { echo "✗ usage: blz remove <name>" >&2; exit 1; }
        OUT=$("$BLITZC" pkg remove-dep "$name") \
            || { echo "✗ $(echo "$OUT" | sed -n 's/^error\t//p')" >&2; exit 1; }
        echo "✓ removed $name from blitz.toml"
    fi

    # Re-resolve so blitz.lock stays consistent with the edited manifest.
    blz_cleanup; exec bash "${BASH_SOURCE[0]}" install
fi

# ── registry-add: populate a static registry directory from a tarball —
#    place <name>/<version>/{blitz.toml, tarball} and append the transparency
#    log. The reference way to build a registry a mirror can serve statically. ──
# EVIDENCE(readme-no-tooling): a registry is a static directory that its author fills, and no command names a public one
if [ "${1:-}" = "registry-add" ]; then
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    [ -f "$BLITZC" ] || { echo "✗ blitzc not found — run ./blitz.sh rebuild" >&2; exit 1; }
    command -v tar >/dev/null || { echo "✗ registry-add needs tar on PATH" >&2; exit 1; }
    REGDIR="${2:-}"; TARBALL="${3:-}"
    [ -n "$REGDIR" ] && [ -n "$TARBALL" ] || { echo "✗ usage: blz registry-add <registry-dir> <tarball.tar.gz>" >&2; exit 1; }
    [ -f "$TARBALL" ] || { echo "✗ tarball not found: $TARBALL" >&2; exit 1; }

    RX=$(mktemp -d "${TMPDIR:-/tmp}/blitz_regadd.XXXXXX")
    BLZ_SCRATCH+=("$RX")
    LIST=$(tar -tzf "$TARBALL") || { echo "✗ cannot list the files of $TARBALL" >&2; exit 1; }
    if grep -qE '(^/|(^|/)\.\.(/|$))' <<< "$LIST"; then
        echo "✗ tarball contains an unsafe path (absolute or ..) — refusing" >&2; exit 1
    fi
    tar --no-same-owner -xzf "$TARBALL" -C "$RX" || { echo "✗ cannot extract $TARBALL" >&2; exit 1; }

    INFO=$("$BLITZC" pkg manifest-info "$RX") \
        || { echo "✗ $(echo "$INFO" | sed -n 's/^error\t//p')" >&2; exit 1; }
    rname=$(printf '%s' "$INFO" | sed -n 's/^info\t\([^\t]*\)\t.*/\1/p')
    rver=$(printf '%s' "$INFO" | sed -n 's/^info\t[^\t]*\t\(.*\)/\1/p')

    SHAOUT=$("$BLITZC" pkg sha256 "$TARBALL") \
        || { echo "✗ $(echo "$SHAOUT" | sed -n 's/^error\t//p')" >&2; exit 1; }
    rsha=$(printf '%s' "$SHAOUT" | sed -n 's/^sha\t//p')

    pkg_there "$REGDIR/log.txt" || true
    dest="$REGDIR/$rname/$rver"
    mkdir -p "$dest"
    cp "$TARBALL" "$dest/$rname-$rver.tar.gz"
    cp "$RX/blitz.toml" "$dest/blitz.toml"

    # registry-add is the unsigned first-party path — fingerprint '-'. The
    # signed author flow (blz publish) records the real key fingerprint.
    LOGOUT=$("$BLITZC" pkg log-append "$REGDIR/log.txt" "$rname" "$rver" "$rsha" "-") \
        || { echo "✗ $(echo "$LOGOUT" | sed -n 's/^error\t//p')" >&2; exit 1; }
    echo "✓ added $rname@$rver to registry $REGDIR (transparency log updated)"
    exit 0
fi

# ── keygen: create an Ed25519 author keypair. The binary draws the 32-byte
#    seed (the private key) from the OS CSPRNG, creates the seed file — never
#    over an existing one — and prints the public key; bash makes the key
#    directory and sets umask 077, so the file is created 0600. ──
if [ "${1:-}" = "keygen" ]; then
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    [ -f "$BLITZC" ] || { echo "✗ blitzc not found — run ./blitz.sh rebuild" >&2; exit 1; }
    KEYDIR="${BLITZ_KEYDIR:-$HOME/.blitz/keys}"
    KEYNAME="${2:-id}"
    SEEDFILE="$KEYDIR/$KEYNAME.seed"
    mkdir -p "$KEYDIR"; chmod 700 "$KEYDIR" 2>/dev/null || true
    if [ -f "$SEEDFILE" ]; then echo "✗ key already exists at $SEEDFILE (remove it to regenerate)" >&2; exit 1; fi
    umask 077
    PUBOUT=$("$BLITZC" pkg keygen "$SEEDFILE") \
        || { echo "✗ $(echo "$PUBOUT" | sed -n 's/^error\t//p')" >&2; exit 1; }
    chmod 600 "$SEEDFILE" 2>/dev/null || true
    PUB=$(printf '%s' "$PUBOUT" | sed -n 's/^pub\t//p')
    echo "✓ wrote private key $SEEDFILE (keep it secret)"
    echo "  public key: $PUB"
    exit 0
fi

# ── publish: sign and publish the current package to a filesystem registry.
#    The binary makes every trust decision (TOFU author key, signature verify,
#    log append); bash builds the tarball and places files. ──
if [ "${1:-}" = "publish" ]; then
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    [ -f "$BLITZC" ] || { echo "✗ blitzc not found — run ./blitz.sh rebuild" >&2; exit 1; }
    command -v tar >/dev/null || { echo "✗ publish needs tar on PATH" >&2; exit 1; }
    REGDIR="${2:-}"
    [ -n "$REGDIR" ] || { echo "✗ usage: blz publish <registry-dir>  (from the package root)" >&2; exit 1; }
    pkg_there blitz.toml || { echo "✗ no blitz.toml in the current directory" >&2; exit 1; }
    KEYDIR="${BLITZ_KEYDIR:-$HOME/.blitz/keys}"
    KEYNAME="${3:-id}"
    SEEDFILE="$KEYDIR/$KEYNAME.seed"
    [ -f "$SEEDFILE" ] || { echo "✗ no signing key at $SEEDFILE — run 'blz keygen' first" >&2; exit 1; }

    pub_die() { echo "✗ $1" >&2; exit 1; }

    # Reject [deps.paths]; get name+version.
    INFO=$("$BLITZC" pkg publish-check) || pub_die "$(echo "$INFO" | sed -n 's/^error\t//p')"
    pname=$(printf '%s' "$INFO" | sed -n 's/^info\t\([^\t]*\)\t.*/\1/p')
    pver=$(printf '%s' "$INFO" | sed -n 's/^info\t[^\t]*\t\(.*\)/\1/p')

    PUBOUT=$("$BLITZC" pkg pubkey "$SEEDFILE") || pub_die "$(echo "$PUBOUT" | sed -n 's/^error\t//p')"
    pub=$(printf '%s' "$PUBOUT" | sed -n 's/^pub\t//p')

    # Build the tarball (package root = CWD; exclude the cache + VCS).
    PX=$(mktemp -d "${TMPDIR:-/tmp}/blitz_publish.XXXXXX")
    BLZ_SCRATCH+=("$PX")
    TAR="$PX/$pname-$pver.tar.gz"
    tar --exclude=./.blitz --exclude=./.git --no-same-owner -czf "$TAR" -C . . \
        || pub_die "failed to build tarball"

    SHAOUT=$("$BLITZC" pkg sha256 "$TAR") || pub_die "$(echo "$SHAOUT" | sed -n 's/^error\t//p')"
    sha=$(printf '%s' "$SHAOUT" | sed -n 's/^sha\t//p')

    SIGOUT=$("$BLITZC" pkg sign-file "$SEEDFILE" "$pname|$pver|$sha") \
        || pub_die "$(echo "$SIGOUT" | sed -n 's/^error\t//p')"
    sig=$(printf '%s' "$SIGOUT" | sed -n 's/^sig\t//p')

    # Binary verifies the author key (TOFU) + signature, then appends the log.
    mkdir -p "$REGDIR/keys"
    pkg_there "$REGDIR/log.txt" || true
    pkg_there "$REGDIR/keys/$pname.pub" || true
    VOUT=$("$BLITZC" pkg publish-verify "$REGDIR" "$pname" "$pver" "$sha" "$sig" "$pub") \
        || pub_die "$(echo "$VOUT" | sed -n 's/^error\t//p')"

    # Verified — place the package files.
    dest="$REGDIR/$pname/$pver"
    mkdir -p "$dest"
    cp "$TAR" "$dest/$pname-$pver.tar.gz"
    cp blitz.toml "$dest/blitz.toml"
    echo "✓ published $pname@$pver to $REGDIR (signed; transparency log updated)"
    exit 0
fi

# ── graph: pass argv through VERBATIM (Round 19) — `--op` values contain
#    spaces that the generic arg loop below would mangle. ──
if [ "${1:-}" = "graph" ]; then
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    if [ ! -f "$BLITZC" ]; then
        blz_json_error "blitzc not found in build/"
        exit 1
    fi
    blz_cleanup; exec "$SCRIPT_DIR/tools/blzc.sh" "$BLITZC" "$@"
fi

# ── spec / cert / mutate / api: pass argv through VERBATIM (#164, #163) — a
#    pinned item's name (`test:square multiplies a number by itself`), a
#    certificate's path and a `--decl` id are free arguments the generic loop
#    below would take for files, and `api` takes no file at all: it reads its
#    requests from stdin. ──
if [ "${1:-}" = "spec" ] || [ "${1:-}" = "cert" ] || [ "${1:-}" = "mutate" ] || [ "${1:-}" = "api" ]; then
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    if [ ! -f "$BLITZC" ]; then
        blz_json_error "blitzc not found in build/"
        exit 1
    fi
    blz_cleanup; exec "$SCRIPT_DIR/tools/blzc.sh" "$BLITZC" "$@"
fi

# ── fleet: pass argv through VERBATIM (Round 24) — native SGPS orchestrator
#    (manifest path is a free arg the generic loop must not consume). ──
if [ "${1:-}" = "fleet" ]; then
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    if [ ! -f "$BLITZC" ]; then
        blz_json_error "blitzc not found in build/"
        exit 1
    fi
    blz_cleanup; exec "$SCRIPT_DIR/tools/blzc.sh" "$BLITZC" "$@"
fi

HAS_JSON=false
IS_RUN=false
IS_TEST=false
INPUT_FILE=""
OUTPUT_FILE=""
# Every argument that begins with `-` and is not one of the launcher's own
# (--json, --release) lands here and is forwarded verbatim to blitzc,
# which applies it or rejects it (E_UNKNOWN_FLAG / E_FLAG_VALUE / E_TRACE_MODE).
# The launcher keeps no list of the compiler's flags, so it cannot drift from
# one. A single-dash argument used to be taken as a file name instead, and
# dropped.
EXTRA_FLAGS=()
# Positionals after the first. Only `testgen` takes a second one (its output);
# for every other command an extra positional is an error, not something to drop.
EXTRA_ARGS=()

# Backend optimization level for `run`/compile. The default is -O0 because the
# backend, not Blitz, is what a user waits for: on a 26-line hello world the
# front end takes 3 ms and gcc takes 171 ms at -O0 but 1183 ms at -O3, so -O3
# spent 85% of the wall clock optimizing an edit-run-loop binary nobody
# benchmarks. `--release` restores -O3 for when the generated code is the point.
IS_RELEASE=false

# `--target=<triple>`: the launcher picks the backend and the runner from it, and
# forwards it like every other flag, so the compiler validates the value
# (E_FLAG_VALUE) and rejects a program that reaches an effect the target lacks
# (E_TARGET_EFFECT). Empty is native.
TARGET=""
# `--trace-file=<path>` (R76 V1): the file the program's trace records
# go to. Forwarded like every other flag — the compiler judges the value
# (E_TRACE_FILE: a regular file, made if absent) — and read here for the two
# things only the launcher can do: truncate the file just before the program
# runs (never on a failed build, so the previous run's trace survives one), and
# hand the path to the binary in BLITZ_TRACE_FILE, the transport
# BLITZ_CRASH_FILE uses. Empty is stderr, as before the flag existed.
TRACE_FILE=""
# `--timeout=<seconds>` (R70 D10): the wall-clock limit `blz test` puts
# on each test, off by default. It is the launcher's flag, not the compiler's:
# judged here, and handed to the test binary in BLITZ_TEST_TIMEOUT, where the
# harness kills a test's child past it and fails the test naming the limit.
# Under any other command it is forwarded like an unknown flag, so the compiler
# rejects it by name (E_UNKNOWN_FLAG) rather than this script dropping it.
TEST_TIMEOUT_ARG=""
TEST_TIMEOUT=""

IS_VERIFY=false
IS_TESTGEN=false
IS_DOC=false
IS_REBUILD=false
IS_LINT_DOCS=false
IS_LINT_PREAMBLE=false
IS_LINT_STDLIB=false
IS_CHECK=false
IS_RECOVER=false
STDLIB_HALF=""
CHECK_QUICK=""
CHECK_ONLY=""

for arg in "$@"; do
    case "$arg" in
        --json)    HAS_JSON=true ;;
        run)       IS_RUN=true ;;
        test)      IS_TEST=true ;;
        verify)    IS_VERIFY=true ;;
        testgen)   IS_TESTGEN=true ;;
        doc)       IS_DOC=true ;;
        rebuild)   IS_REBUILD=true ;;
        lint-docs) IS_LINT_DOCS=true ;;
        lint-preamble) IS_LINT_PREAMBLE=true ;;
        lint-stdlib) IS_LINT_STDLIB=true ;;
        check)     IS_CHECK=true ;;
        recover)   IS_RECOVER=true ;;
        --release) IS_RELEASE=true ;;
        --target=*) TARGET="${arg#--target=}"; EXTRA_FLAGS+=("$arg") ;;
        --trace-file=*) TRACE_FILE="${arg#--trace-file=}"; EXTRA_FLAGS+=("$arg") ;;
        --timeout=*) TEST_TIMEOUT_ARG="$arg" ;;
        --text|--compiled) STDLIB_HALF="$arg" ;;
        --quick)   CHECK_QUICK=120 ;;
        --only=*)  CHECK_ONLY="${arg#--only=}"; [ -n "$CHECK_ONLY" ] || CHECK_ONLY="''" ;;
        --quick=*) CHECK_QUICK="${arg#--quick=}"; [ -n "$CHECK_QUICK" ] || CHECK_QUICK="''" ;;
        -*)        EXTRA_FLAGS+=("$arg") ;;
        *)         if [ -z "$INPUT_FILE" ]; then INPUT_FILE="$arg"; else EXTRA_ARGS+=("$arg"); fi ;;
    esac
done

# ── The commands whose subject is this checkout (blz_enter_tree). ──
# Of the commands parsed above, the ones that take no file: there is nothing to
# name, because the checkout IS the subject. `test <file>` is the caller's file
# and stays in the caller's directory, as does every command that takes a path;
# install/add/remove/keygen take none either, but their subject is the project
# in the working directory, and they are dispatched before this point.
IS_TREE_CMD=false
if $IS_REBUILD || $IS_CHECK || $IS_RECOVER || $IS_LINT_DOCS || $IS_LINT_PREAMBLE || $IS_LINT_STDLIB \
   || { $IS_TEST && [ -z "$INPUT_FILE" ]; }; then
    IS_TREE_CMD=true
fi

# ── An argument no command takes is reported, never dropped. ──
# The commands that take no file at all, and the suite run (`blz test` with no
# file), have no compile to hand a flag to; a file-taking command takes one
# file (`testgen` two). Anything left over is the same mistake the compiler
# reports for its own command line, under the same code.
if [ -n "$TEST_TIMEOUT_ARG" ]; then
    if $IS_TEST; then
        TEST_TIMEOUT="${TEST_TIMEOUT_ARG#--timeout=}"
        # A positive integer of seconds, as the compiler's own numeric flags are
        # judged (Cli_int_flag): the harness holds up to 2147483647 of them.
        if ! [[ "$TEST_TIMEOUT" =~ ^0*[1-9][0-9]*$ ]] || [ "${#TEST_TIMEOUT}" -gt 10 ] || [ "$TEST_TIMEOUT" -gt 2147483647 ]; then
            blz_usage_fail "E_FLAG_VALUE: --timeout takes a positive integer of seconds, not '$TEST_TIMEOUT'"
        fi
    else
        EXTRA_FLAGS+=("$TEST_TIMEOUT_ARG")
    fi
fi
if [ -n "$STDLIB_HALF" ] && ! $IS_LINT_STDLIB; then
    blz_usage_fail "E_UNKNOWN_FLAG: '$STDLIB_HALF': only lint-stdlib has a text half and a compiled half"
fi
if [ -n "$CHECK_ONLY" ]; then
    $IS_CHECK || blz_usage_fail "E_UNKNOWN_FLAG: '--only': only check runs named phases"
    [ -z "$CHECK_QUICK" ] || blz_usage_fail "E_FLAG_VALUE: --only names the phases, and --quick picks them: give one"
    python3 "$SCRIPT_DIR/tools/check_order.py" --only "$CHECK_ONLY" > /dev/null \
        || blz_usage_fail "E_FLAG_VALUE: --only takes phases of the check, separated by commas, not '$CHECK_ONLY'"
fi
if [ -n "$CHECK_QUICK" ]; then
    $IS_CHECK || blz_usage_fail "E_UNKNOWN_FLAG: '--quick': only check has a quick form"
    if ! [[ "$CHECK_QUICK" =~ ^0*[1-9][0-9]{0,5}$ ]]; then
        blz_usage_fail "E_FLAG_VALUE: --quick takes a positive integer of seconds, not '$CHECK_QUICK'"
    fi
fi
if $IS_TREE_CMD; then
    if [ -n "$INPUT_FILE" ]; then
        blz_usage_fail "E_EXTRA_ARG: unexpected argument '$INPUT_FILE': this command takes no file"
    fi
    if [ ${#EXTRA_FLAGS[@]} -gt 0 ]; then
        blz_usage_fail "E_UNKNOWN_FLAG: '${EXTRA_FLAGS[0]}': this command compiles no file, so no compiler flag applies to it"
    fi
fi
# A test binary forks a process per test and reports through it, which a WASI
# module cannot do: `blz test` builds and runs natively.
if $IS_TEST && [ -n "$TARGET" ]; then
    blz_usage_fail "E_TARGET_TEST: '--target=$TARGET': blz test builds and runs the test harness natively, which forks a process per test; build the program with blz run --target=$TARGET instead"
fi
if $IS_TESTGEN && [ ${#EXTRA_ARGS[@]} -gt 0 ]; then
    OUTPUT_FILE="${EXTRA_ARGS[0]}"
    EXTRA_ARGS=("${EXTRA_ARGS[@]:1}")
fi
if [ ${#EXTRA_ARGS[@]} -gt 0 ]; then
    blz_usage_fail "E_EXTRA_ARG: unexpected argument '${EXTRA_ARGS[0]}': this command takes one file, '$INPUT_FILE'"
fi

for tree_cmd in rebuild:$IS_REBUILD check:$IS_CHECK recover:$IS_RECOVER test:$IS_TEST; do
    if $IS_TREE_CMD && "${tree_cmd#*:}"; then
        refusal="$(blz_switch_refusal "${tree_cmd%%:*}")"
        [ -z "$refusal" ] || blz_usage_fail "$refusal"
    fi
done

if $IS_TREE_CMD; then
    blz_enter_tree "$@"
fi

# This run's record of what it could not look at (tools/unchecked.sh).
blz_unchecked_begin() {
    # shellcheck source=tools/unchecked.sh
    . "$SCRIPT_DIR/tools/unchecked.sh"
    local d
    d=$(mktemp -d "${TMPDIR:-/tmp}/blitz_unchecked.XXXXXX"); BLZ_SCRATCH+=("$d")
    blz_unchecked_open "$d"
}

# ── lint-docs: grep for stale Python references in docs ──
if $IS_LINT_DOCS; then
    blz_unchecked_begin
    echo -e "\033[36mLinting documentation for stale references...\033[0m"
    FOUND=0

    # Stale Python verifier/checker refs that should be .blz
    # Exclude lines with FROZEN/bootstrap/legacy/DO NOT
    STALE=$(grep -rn 'verifier\.py\|lifetime_checker\.py' "$SCRIPT_DIR/docs/" 2>/dev/null \
        | grep -v -i 'frozen\|bootstrap\|legacy\|DO NOT\|replaces' || true)
    if [ -n "$STALE" ]; then
        echo -e "\033[33m⚠ Stale Python references (should be .blz):\033[0m"
        echo "$STALE"
        FOUND=1
    fi

    # Broken absolute Windows paths
    WIN_PATHS=$(grep -rn 'file:///c:' "$SCRIPT_DIR/docs/" 2>/dev/null || true)
    if [ -n "$WIN_PATHS" ]; then
        echo -e "\033[33m⚠ Hardcoded Windows file:// paths:\033[0m"
        echo "$WIN_PATHS"
        FOUND=1
    fi

    # References to deleted files.
    #
    # An ARCHIVAL doc is exempt, and the exemption is read off the FILE — the
    # `<!-- archival-banner -->` marker it already carries — not off a directory
    # list. Such a doc reports what was measured or decided on a date, so naming
    # a file that has since been deleted is the record working correctly; editing
    # it to drop the name destroys the evidence. Same reasoning that keeps
    # docs/ai/research out of the compile gate. The marker is the property, so a
    # future archival doc anywhere in docs/ is covered without touching this.
    for ref in "clean_compiler.py" "fix_imports.py" "dummy_error.blz" "test_ufcs.blz" "test_json.blz" "test_hashcheck.blz" "tools/autofix.blz"; do
        DEAD=""
        # grep says 1 of no match, and more of a file that it could not read.
        HITS=$(grep -rn "$ref" "$SCRIPT_DIR/docs/" "$SCRIPT_DIR/CLAUDE.md") || [ $? = 1 ] \
            || { echo -e "\033[31m✗ the scan for deleted files could not read all of docs/\033[0m"; FOUND=1; }
        while IFS= read -r hit; do
            [ -n "$hit" ] || continue
            hfile="${hit%%:*}"
            if grep -q '<!-- archival-banner -->' "$hfile" 2>/dev/null; then continue; fi
            # …and a TOMBSTONE line is exempt for the same reason at line
            # granularity: "X was deleted/removed/retired" is a record of the
            # removal, not a live citation. Same predicate the doc-coverage
            # check below already uses — one rule, applied in both places.
            if grep -qiE 'delet|remov|retir|renam|gone|no longer' <<< "$hit"; then continue; fi
            DEAD="${DEAD}${hit}"$'\n'
        done <<< "$HITS"
        if [ -n "$DEAD" ]; then
            echo -e "\033[33m⚠ Reference to deleted file '$ref':\033[0m"
            echo "$DEAD"
            FOUND=1
        fi
    done

    # ── Doc coverage: round/phase tracking lives ONLY in ROADMAP now — the user
    #    docs describe features by content, not by round number (2026-07-04), so
    #    the old "grep the user docs for the literal 'Round N' string" match is
    #    retired (it required tagging headers with round numbers, which is noise).
    #    The convention-independent guard that replaces it: every test file cited
    #    in ROADMAP or the user docs must EXIST — catches a feature marked done
    #    whose test was renamed/deleted, without depending on round tags. The
    #    "documented in all 4 places" discipline now lives in the /document-feature
    #    skill checklist (human), not this grep. WARN-only.
    ROADMAP="$SCRIPT_DIR/docs/ai/ROADMAP.md"
    COV_DOCS=("$ROADMAP" "$SCRIPT_DIR/CLAUDE.md" "$SCRIPT_DIR/docs/ai/IDIOMS.md" "$SCRIPT_DIR/docs/ai/SYNTAX.md" "$SCRIPT_DIR/docs/ai/FEATURES.md" "$SCRIPT_DIR/docs/ai/INTERACTIONS.md" "$SCRIPT_DIR/docs/ai/CLI.md")
    COV_WARN=0
    for doc in "${COV_DOCS[@]}"; do
        [ -f "$doc" ] || continue
        # One pass per document, not two processes per line: over ROADMAP that
        # was a minute of `blz check`. A filename in "X deleted / removed /
        # retired / renamed" prose is a historical note, not a live citation —
        # such lines are dropped first.
        while IFS= read -r tf; do
            [ -f "$SCRIPT_DIR/test/$tf" ] && continue
            if [ "$COV_WARN" -eq 0 ]; then
                echo -e "\033[33m⚠ Doc coverage — cited test file(s) not found in test/:\033[0m"
                COV_WARN=1
            fi
            echo -e "\033[33m    $(basename "$doc"): '$tf' — renamed or deleted? update the citation\033[0m"
        done < <(grep -viE 'delet|remov|retir|renam|gone|no longer' "$doc" \
                     | grep -oE '(test_[a-z0-9_]+\.blz|api_test_[a-z0-9_]+\.sh)' || true)
    done

    # ── DEBT(<slug>): every marker has its ROADMAP entry, every entry a marker ──
    # This codebase has ZERO TODO/FIXME/HACK markers, which read as "no debt"
    # — but the debt had gone into prose instead ("conservative", "for now",
    # "not supported"), where it is invisible to grep and to any reader who
    # doesn't already know to look. `// DEBT(<slug>):` is the one greppable
    # token for a KNOWN, DELIBERATE limitation, and this makes it non-disposable:
    # its slug must have an entry under ROADMAP's "## Open debts", so writing one
    # forces recording what it would take to close it — and the entry must have
    # a marker, so an entry outlives no debt (a closed entry a merge brought
    # back reported a debt open that the code no longer had: #835). A slug a doc
    # merely names must be in ROADMAP too: a promise made in prose is held to a
    # record. tools/debt_markers.sh is the one definition of a marker, which
    # .github/scripts/debt_sync.sh mirrors onto issues.
    # EVIDENCE(readme-debt-markers): blz lint-docs runs both checks of the markers
    if [ -x "$SCRIPT_DIR/tools/debt_markers.sh" ]; then
        "$SCRIPT_DIR/tools/debt_markers.sh" --self-test > /dev/null || { "$SCRIPT_DIR/tools/debt_markers.sh" --self-test; FOUND=1; }
        "$SCRIPT_DIR/tools/debt_markers.sh" --check > /dev/null || { "$SCRIPT_DIR/tools/debt_markers.sh" --check; FOUND=1; }
        # Every marker reaches the issues, whatever directory it is in (#980).
        UNMIRRORED=$(comm -3 <("$SCRIPT_DIR/tools/debt_markers.sh" --sites | sed -E 's/.*DEBT\((.*)\):$/\1/' | sort -u) \
                             <(cd "$SCRIPT_DIR" && .github/scripts/debt_sync.sh --slugs))
        [ -z "$UNMIRRORED" ] || { echo -e "\033[31m✗ .github/scripts/debt_sync.sh does not mirror these debts onto an issue: $(tr -s '[:space:]' ' ' <<< "$UNMIRRORED")\033[0m"; FOUND=1; }
    else
        echo -e "\033[31m✗ tools/debt_markers.sh is missing or not executable\033[0m"; FOUND=1
    fi

    # ── GR#6: one spelling for stdlib namespace calls ────────────────────────
    # `String.concat(...)` and `String_concat(...)` lower to the IDENTICAL C call,
    # so both spellings worked and both were in use (2458 dot / 906 underscore in
    # src/ before this was unified). Two ways to write one call doubles what an AI
    # must learn and splits the corpus, so the dot form is canonical at CALL SITES.
    # DECLARATIONS keep the underscore, because that IS the C symbol — you cannot
    # write `fn String.concat`.
    #
    # Excluded: String_from / String_new are preamble-internal C helpers that no
    # namespace form can reach.
    #
    # Literals and comments are stripped before matching: the compiler legitimately
    # EMITS `String_new(` as C text, and rewriting that would emit invalid C.
    #
    # SCOPE was once src/ + std/ only, which left 225 `String_` call sites in
    # test/ and the example programs unscanned — and those are corpus too: an
    # agent asked how to use a feature is pointed at its test, and the example
    # programs (now rosetta/) are the shop window. The rule was never "the compiler's own
    # source is canonical", it is "a call site is canonical", so the scan follows
    # call sites wherever they are written.
    #
    # Spelling-fixture families are excluded, and the reason is the same for
    # all of them: their SUBJECT is the spelling, so a canonical rewrite would
    # delete what they test. `test_ufcs_*` and `test_dot_spelling*` exercise
    # receiver resolution, `*_bad.blz` are rejection fixtures whose text must stay
    # exactly wrong (the demos in test/, the rosetta counterexamples), the body of
    # a `test "…" rejects "…"` block is exactly wrong for the same reason (it is
    # blanked, line by line, before the match), and `test_pipeline_ambient`/`test_generic_call_ok`/
    # `test_libc_collision_ok`/`test_string_receiver_form`/`test_scalar_receiver_math`
    # assert that BOTH spellings reach one C symbol.
    SPELL_HITS=$(
        # Every namespace whose functions are reachable through the dot. `String`
        # was the only one enforced, and it is the only one that reached 100% —
        # the other five sat at 153 underscore call sites with no gate, and
        # `Memory_` drifted to 0 on its own only because a rename pass happened to
        # sweep it. An unenforced convention is a suggestion.
        #
        # The file set is the other axis, and it was narrow for the same reason:
        # the scan read `src/` and `std/` only, so 430 call sites in `test/` and
        # `examples/` drifted. A namespace the gate skips and a directory it
        # skips are the same hole — and a hand-written directory list is how the
        # second one reopens, which it did: widening to four named directories
        # still left 28 call sites in `dogfood/`, `benchmark/` and `tools/`.
        #
        # So the set is not listed here at all. It comes from
        # tools/blz_corpus.sh — every `.blz` in the repo except VCS/package
        # internals and the recorded corpora, whose exclusions are argued
        # there. `all`, not `outside-harness`: that scope drops src/ std/ test/
        # because they compile under their own harnesses, which is a statement
        # about compilation and says nothing about spelling.
        #
        # This comment used to claim "one definition, two gates reading it" —
        # and the exclusion list was written out TWICE in this file, ~700 lines
        # apart. Both copies were right, which is exactly how the next edit puts
        # one of them wrong. Now the definition is in one file and this reads it.
        #
        # One awk reads them all: it blanks a `rejects` body, drops the full-line
        # comment, the string literals and the trailing comment, and prints the
        # lines that call by the underscore. Only those (none, in a clean tree)
        # reach the shell. Eight processes for each of 3,000 files were most of a
        # minute of every check.
        #
        # The PATH, not the basename: every rosetta/<entry>/main.blz shares one
        # basename, so a hit would not say which file to open. Same reasoning as
        # the compile gate's ex_name.
        "$SCRIPT_DIR/tools/blz_corpus.sh" all | while IFS= read -r -d '' sfile; do
            case "${sfile##*/}" in
                test_ufcs_*|test_dot_spelling*|*_bad.blz|test_pipeline_ambient.blz \
                |test_generic_call_ok.blz|test_libc_collision_ok.blz \
                |test_string_receiver_form.blz|test_scalar_receiver_math.blz) continue ;;
            esac
            printf '%s\0' "$sfile"
        done \
            | (cd "$SCRIPT_DIR" && xargs -0 -r awk '
                FNR == 1 { inbody = 0 }
                /^test[[:space:]]+".*"[[:space:]]+rejects[[:space:]]+"/ { inbody = 1; next }
                inbody && /^end([[:space:]]|$)/ { inbody = 0; next }
                inbody { next }
                {
                    sub(/^[[:space:]]*\/\/.*/, ""); gsub(/"[^"]*"/, ""); sub(/\/\/.*/, "")
                    if ($0 ~ /(^|[^A-Za-z0-9_.])(String|File|OS|Dir|Crypto|Time)_[a-z][A-Za-z0-9_]*[[:space:]]*\(/ \
                        && $0 !~ /fn[[:space:]]+(String|File|OS|Dir|Crypto|Time)_/ \
                        && $0 !~ /String_(from|new)[[:space:]]*\(/) {
                        f = FILENAME; sub(/^\.\//, "", f); print f ":" FNR ":" $0
                    }
                }') \
            | sed -E 's/^([^:]*:[0-9]+):.*[^A-Za-z0-9_.](String|File|OS|Dir|Crypto|Time)_([a-z][A-Za-z0-9_]*)[[:space:]]*\(.*/\1:write `\2.\3(`, not `\2_\3(`/'
    ) || { echo -e "\033[31m✗ the scan for underscore spellings did not read the tree (tools/blz_corpus.sh, awk)\033[0m"; FOUND=1; }
    SPELL_BAD=0
    while IFS=: read -r sf sn stext; do
        [ -n "${sf:-}" ] || continue
        if [ "$SPELL_BAD" -eq 0 ]; then
            echo -e "\033[31m✗ Underscore spelling at a call site (GR#6 — the dot form is canonical):\033[0m"
            SPELL_BAD=1
        fi
        echo -e "\033[31m    $sf:$sn — $stext\033[0m"
    done <<< "$SPELL_HITS"
    [ "$SPELL_BAD" -eq 0 ] || FOUND=1

    # ── One answer to "is this Number lexeme a float?" ───────────────────────
    # The question was open-coded at SEVEN sites and they DISAGREED: six tested
    # only for '.', while tc_const also counted 'e'/'E'. Nothing surfaced that
    # while an exponent could not be written — and the moment one could, the
    # split silently rendered f"{5e-3}" as "0" instead of "0.005".
    # Lexer_lexemeIsFloat is the single answer. A reader added later that
    # re-open-codes the test would reintroduce exactly that divergence, and no
    # test would necessarily cover its position, so the PATTERN is refused here.
    # Scoped to `.lexeme[...] == <dot|e|E>`: the lexer's own scanner reads
    # `lexer.source`, and the '.' tests in doc_emit/pkg/tc_doc are over names and
    # version strings, so none of them match.
    echo -e "\033[36mChecking that a float literal is classified in one place...\033[0m"
    FLOATCLASS=$(cd "$SCRIPT_DIR" && grep -nE 'lexeme\[[^]]*\][[:space:]]*==[[:space:]]*(46|101|69|CH_DOT)' \
        src/*.blz 2>/dev/null | grep -v '^src/lexer\.blz:' || true)
    if [ -n "$FLOATCLASS" ]; then
        echo -e "\033[31m✗ A Number lexeme is classified by hand — call Lexer_lexemeIsFloat instead:\033[0m"
        echo "$FLOATCLASS" | sed 's/^/    /'
        FOUND=1
    else
        echo -e "\033[32m✅ float-literal classification: one predicate, no hand-rolled copies.\033[0m"
    fi

    # ── The lints below run at once, and are shown in the order written ──────
    # Each reads the tree and writes only its own scratch, so none waits for
    # another. lint_step <command...> starts one, as many at once as memory
    # holds (tools/fanout.sh; the largest worker is a parser of the compiler's
    # own closure, 203 MB); lint_shown waits for them all, prints what each
    # said, and turns the failure of any into this lint's own.
    . "$SCRIPT_DIR/tools/fanout.sh"
    LINT_WIDTH=$(blz_fanout_jobs 300)
    LINT_STEPS=$(mktemp -d "${TMPDIR:-/tmp}/blitz_lint_steps.XXXXXX")
    BLZ_SCRATCH+=("$LINT_STEPS")
    LINT_N=0
    lint_step() {
        LINT_N=$((LINT_N + 1))
        while [ "$(jobs -rp | wc -l)" -ge "$LINT_WIDTH" ]; do wait -n || true; done
        { blz_or_unchecked "$@" > "$LINT_STEPS/$LINT_N" 2>&1 && : > "$LINT_STEPS/$LINT_N.ok"; } &
    }
    # A self-test is quiet when it passes.
    lint_quiet() {
        local said
        said=$("$@" 2>&1) || { local rc=$?; printf '%s\n' "$said"; return "$rc"; }
    }
    # What fails has no `.ok`, and so has a step that never ended by itself.
    lint_shown() {
        local n
        wait
        for ((n = 1; n <= LINT_N; n++)); do
            cat "$LINT_STEPS/$n"
            [ -e "$LINT_STEPS/$n.ok" ] || FOUND=1
        done
    }

    # ── The forms the syntax diagnostics teach, and the longest lints ────────
    # A structural parse error names the construct's canonical form, read from
    # src/construct.blz — a FOURTH place forms are written down, as string
    # literals. tools/lint_construct_forms.sh binds each to
    # test/test_construct_forms.blz, which compiles and runs. And every
    # diagnostic the compiler prints starts with its code:
    # tools/lint_diag_codes.sh follows each reporting call's message (through
    # locals, parameters and union payloads) and fails on one that does not.
    # tools/lint_codegen_hints.sh holds a hint that codegen reports to its bare
    # sentence: CodeGen_tell writes the `hint:` label, in prose alone.
    # tools/lint_src_headers.sh keeps a src/ file's header from carrying a
    # second, unchecked copy of its import list, and its Defines summary from
    # naming a function the file no longer declares. tools/lint_llms_txt.sh
    # holds llms.txt — the one URL an agent is given — to files and commands
    # the tree has, and tools/lint_blz_help.sh holds `blz help` and CLAUDE.md's
    # Commands block to every command this script and bin/blz dispatch and
    # every verb they accept, and CLI.md's `check` list to the phases it times.
    # tools/lint_research_boundary.sh keeps what moved to the research
    # repository out of this tree (docs/ai/AGENT_WORKFLOW.md §2.5): a path under
    # a moved directory, or a citation written as a path instead of R<NN>.
    # tools/lint_compiler_name.sh keeps the compiler's old name out of every tracked file.
    # tools/lint_pub_doc.sh holds every `pub fn` in src/ to an @doc
    # (docs/ai/AGENT_WORKFLOW.md §2.1), the rule that was prose only.
    # tools/lint_gate_workflows.sh holds every workflow that runs `blz check` to
    # the gate's own steps (blitz_gate.sh on the blitz-gate-setup machine): a
    # workflow's private copy of them is how v0.11.0 was tagged and never released.
    # tools/escape_ledger.py reads the commit-msg hook's `Escape:` trailers back
    # per gate (V13); it fails on a trailer naming
    # a gate its commit does not change, which only history written around the
    # hook can carry, and its self-test holds the re-escape count a redesign is
    # pointed by.
    # tools/lint_program_text.py: a script that runs a program reads its output with
    # replacement, or one byte that is no text ends the grid that judged it.
    # tools/lint_arena_passed.py: an example's function that only passes an arena on
    # declares `allocs`, the form IDIOMS.md calls canonical.
    # lint_gate_workflows.sh first: it is the longest of all these steps, and the last
    # one to end is what the phase waits for.
    for gate in lint_gate_workflows.sh lint_construct_forms.sh lint_diag_codes.sh lint_codegen_hints.sh diag_codes.py lint_src_headers.sh lint_pub_doc.sh lint_research_boundary.sh lint_compiler_name.sh lint_llms_txt.sh lint_blz_help.sh escape_ledger.py lint_program_text.py lint_arena_passed.py; do
        if [ ! -x "$SCRIPT_DIR/tools/$gate" ]; then
            echo -e "\033[31m✗ tools/$gate is missing or not executable\033[0m"
            FOUND=1
            continue
        fi
        lint_step lint_quiet "$SCRIPT_DIR/tools/$gate" --self-test
        lint_step "$SCRIPT_DIR/tools/$gate"
    done

    # tools/lint_pr_body.py judges a pull request's description (the PR shape
    # workflow, and the merge train before any gate); a description is not in
    # the tree, so only its self-test runs here: a passing and a failing body
    # for every rule, and the bare template failing all five pieces.
    lint_step lint_quiet "$SCRIPT_DIR/tools/lint_pr_body.py" --self-test

    # ── The same rule, over the ```blitz blocks in the docs ──────────────────
    # The scan above reads `src/` and `std/`, which is where the CODE lives —
    # but an agent learns the spelling from the DOCS, and a non-canonical call
    # there compiles (the two forms are one C symbol), so doc_snippets.sh cannot
    # see it either. That blind spot is how a dogfooding round left 211 doc
    # lines still teaching retired spellings after the compiler's own source had
    # been converted. tools/lint_doc_canon.sh closes it and covers the container
    # prefixes and restated type arguments too, not only `String_`.
    if [ -x "$SCRIPT_DIR/tools/lint_doc_canon.sh" ]; then
        lint_step "$SCRIPT_DIR/tools/lint_doc_canon.sh"
    fi

    # ── CLAUDE.md is loaded into every session: it stays under its budget ────
    # A ratchet (tools/claude_md_budget.txt, R75): the file only
    # shrinks, or grows in a commit that says why. Hard-fails, and proves it can.
    if [ ! -x "$SCRIPT_DIR/tools/lint_claude_md_size.sh" ]; then
        echo -e "\033[31m✗ tools/lint_claude_md_size.sh is missing or not executable\033[0m"
        FOUND=1
    else
        lint_step "$SCRIPT_DIR/tools/lint_claude_md_size.sh" "$SCRIPT_DIR"
        "$SCRIPT_DIR/tools/lint_claude_md_size.sh" --self-test >/dev/null || {
            echo -e "\033[31m✗ tools/lint_claude_md_size.sh --self-test failed: the budget could not fail\033[0m"; FOUND=1; }
    fi

    # ── CLAUDE.md's idioms digest is generated from docs/ai/IDIOMS.md ────────
    # One line per idiom, derived by one rule (R75, PR C); a
    # stale or hand-edited digest hard-fails, and the check proves it can.
    if [ ! -x "$SCRIPT_DIR/tools/idioms_digest.sh" ]; then
        echo -e "\033[31m✗ tools/idioms_digest.sh is missing or not executable\033[0m"
        FOUND=1
    else
        lint_step "$SCRIPT_DIR/tools/idioms_digest.sh" "$SCRIPT_DIR"
        "$SCRIPT_DIR/tools/idioms_digest.sh" --self-test >/dev/null || {
            echo -e "\033[31m✗ tools/idioms_digest.sh --self-test failed: a stale digest could pass\033[0m"; FOUND=1; }
    fi

    # ── …and over the syntax brief handed to blind LLM workers ───────────────
    # Fleet_brief() is a THIRD place the canonical forms are written down, and
    # the one with the least supervision: it is prose inside a string literal,
    # so neither the scan above (which reads call sites) nor doc_snippets.sh
    # (which reads ```blitz blocks) can see it, and it had drifted to three
    # retired forms with nothing failing. tools/lint_fleet_brief.sh binds every
    # form it teaches to test/test_fleet_brief_forms.blz, which compiles.
    if [ -x "$SCRIPT_DIR/tools/lint_fleet_brief.sh" ]; then
        lint_step "$SCRIPT_DIR/tools/lint_fleet_brief.sh"
    fi

    # The unattended-work policy (docs/ai/skills/10_unattended.md): the merge
    # train admits an unattended pull request only through
    # .github/scripts/unattended.sh, whose self-test refuses each rule's violation.
    lint_step lint_quiet "$SCRIPT_DIR/.github/scripts/unattended.sh" --self-test
    # tools/loop_ledger.py reads the review-to-master loop back off GitHub
    # (docs/ai/skills/09_github.md); the report needs the network, so only its
    # self-test runs here, holding its reading of a timeline and a gate log.
    lint_step lint_quiet "$SCRIPT_DIR/tools/loop_ledger.py" --self-test
    # tools/weekly_dashboard.py joins the nightly, the ledger and the issue list
    # per week and reads drift against a fixed night; the report needs the
    # network, so only its self-test runs here, holding its counts and alert rules.
    lint_step lint_quiet "$SCRIPT_DIR/tools/weekly_dashboard.py" --self-test
    # tools/changed_here.py: what a quick check's samples take beside what they
    # draw, the programs that the branch changed (#1732).
    lint_step lint_quiet "$SCRIPT_DIR/tools/changed_here.py" --self-test
    # tools/units_attack.py --mutants plants each weakness in a driver by the text of
    # a line, for hours at night. A line that was edited is found here, without a build.
    lint_step lint_quiet "$SCRIPT_DIR/tools/units_attack.py" --self-test
    # tools/closing_issues.py: an issue this branch's commits close is closed for
    # every check of the branch, so no manifest row may still wait on it (#1256).
    # The commits are the ones that would land: those not on the ref the tree is
    # judged against (BLITZ_CERT_BASE, as tools/src_cert.sh reads it). The merge
    # train asks it again with the descriptions, which no tree holds.
    lint_step lint_quiet "$SCRIPT_DIR/tools/closing_issues.py" --self-test
    lint_step lint_quiet "$SCRIPT_DIR/tools/closing_issues.py" --root "$SCRIPT_DIR" --gates
    CLOSING_BASE="${BLITZ_CERT_BASE:-origin/master}"
    if git -C "$SCRIPT_DIR" rev-parse -q --verify "$CLOSING_BASE^{commit}" > /dev/null 2>&1; then
        lint_step "$SCRIPT_DIR/tools/closing_issues.py" --root "$SCRIPT_DIR" --commits "$CLOSING_BASE..HEAD"
    else
        echo "  ! $CLOSING_BASE is not in this clone: the issues this branch's commits close are not known here, and only the manifests' rows are read"
        lint_step "$SCRIPT_DIR/tools/closing_issues.py" --root "$SCRIPT_DIR"
    fi
    lint_shown

    # ── Every diagnostic code must be exercised by a test the runner RUNS ────
    # Deliberately checks the files the suite actually globs (`test/test_*.blz`
    # and `test/api_test_*.sh`), not merely "somewhere under test/". That
    # distinction is the whole point: V001/V002/V003 — the three headline
    # single-machine verifier checks — had a fixture in `test/verify_bad.blz` for
    # years, and the runner's glob never matched it, so the language's flagship
    # analysis had zero automated coverage while looking covered.
    #
    # Presence, not form: EXPECT-DIAGNOSTIC is the strict shape and most codes use
    # it, but some legitimately cannot — C001/C002 are INFORMATIONAL (the file
    # compiles, so a marker would misclassify it as a rejection test) and are
    # asserted through the certificate's `proven` status instead; T001 is no
    # diagnostic's code but the BLITZ_ABLATE name of the stop after typecheck
    # reported errors (src/diag_ablate.blz), and the JSON-shape test asserts no
    # document carries it. Requiring one exact form would push those toward
    # being deleted rather than covered.
    #
    # The codes are read off everything that EMITS one: the compiler's `src/`,
    # and the runtime's `lib/`, whose R-codes a compiled program reports. Reading
    # `src/` alone left R002 answerable by a C harness nothing ran.
    #
    # What is asked per code is asked of two files made once: the source's lines
    # that carry a DEBT marker, and every test the runner runs, one after the
    # other (LIVE_TESTS; `awk 1` ends a file that lacks its last newline).
    mapfile -t MODULE_TESTS < <(grep -rl --include='*.blz' -E '^test "' "$SCRIPT_DIR/src" "$SCRIPT_DIR/std" 2>/dev/null)
    LIVE_TESTS=("$SCRIPT_DIR"/test/test_*.blz "$SCRIPT_DIR"/test/api_test_*.sh "${MODULE_TESTS[@]}")
    LIVE_TEXT="$LINT_STEPS/live_tests"
    awk 1 "${LIVE_TESTS[@]}" > "$LIVE_TEXT"
    DEBT_LINES="$LINT_STEPS/debt_lines"
    grep -hE "DEBT\([a-z0-9-]+\)" "$SCRIPT_DIR"/src/*.blz > "$DEBT_LINES" || true
    CODE_MISSING=0
    CODES=$({ grep -rhoE '"(E_[A-Z_]+|L0[0-9][0-9](-[A-Z])?|V00[0-9]|C00[0-9]|G0[01][0-9]|N00[0-9]|T0[0-9][0-9])' "$SCRIPT_DIR"/src/*.blz \
              && grep -hoE '"R0[0-9][0-9]' "$SCRIPT_DIR"/lib/*.h; } | tr -d '"' | sort -u) \
        || { echo -e "\033[31m✗ the list of diagnostic codes could not be read off src/ and lib/\033[0m"; FOUND=1; }
    while IFS= read -r code; do
        [ -n "${code:-}" ] || continue
        # A code whose emission site carries a DEBT marker is exempt: it is a
        # check that cannot currently FIRE, so no test could assert it, and
        # enshrining today's broken behaviour in a test would be worse than an
        # honest gap. The two lints compose — the DEBT rule above then forces that
        # slug to be answered in ROADMAP.md, so the exemption cannot be silent.
        if grep -qF "$code" "$DEBT_LINES"; then
            continue
        fi
        # The glob must match what the RUNNER discovers, not a directory: a
        # module's internal tests live BESIDE the module (src/*_test.blz), and
        # keying this on `test/` alone made a code go unreported the moment its
        # test moved there — the lint answering about a location instead of about
        # coverage.
        if ! grep -qF "$code" "$LIVE_TEXT"; then
            if [ "$CODE_MISSING" -eq 0 ]; then
                echo -e "\033[31m✗ Diagnostic codes with no test the runner executes:\033[0m"
                CODE_MISSING=1
            fi
            echo -e "\033[31m    $code — add a test/test_*.blz (\`// EXPECT-DIAGNOSTIC: $code\`) or an api_test_*.sh assertion\033[0m"
        fi
    done <<< "$CODES"
    [ "$CODE_MISSING" -eq 0 ] || FOUND=1

    # ── Every file under test/ is one the runner RUNS, or one such a test READS ─
    # The runner discovers test/test_*.blz and test/api_test_*.sh, and the
    # `test` blocks beside a module (src/*_test.blz); nothing else runs a file
    # here. Anything else under test/ is live only
    # while something that runs names it: the runner itself (test/golden, and a
    # golden only while the test whose stdout it pins exists), or a test it
    # runs, by a string that ends in the path — `import "helper.blz"`,
    # `"$REPO/test/demo.blz"`, `"modules/<m>/…"`. A file nothing names is a check
    # that never runs, and it looks exactly like coverage. That shipped twice:
    # test/verify_bad.blz, the V001-V003 fixture the glob never matched (the
    # code lint above), and four C runtime harnesses, test/test_concurrency_*.c,
    # cited as coverage by the docs long after they had stopped compiling. The
    # code lint asks the question per diagnostic; this asks it per file, so it
    # also holds for a file whose behaviour has no code to grep for.
    ORPHAN=0
    orphan() {
        if [ "$ORPHAN" -eq 0 ]; then
            echo -e "\033[31m✗ Files under test/ that nothing the runner runs reads:\033[0m"
            ORPHAN=1
        fi
        echo -e "\033[31m    test/$1 — $2\033[0m"
    }
    # Every file the runner runs — the same discovery the code lint above reads:
    # test/'s two globs, and the files beside a module that hold `test` blocks
    # (src/*_test.blz), which may read a fixture here as surely as test/'s do.
    # LIVE_TEXT above is them.
    RUNNER_CODE="$(grep -vE '^[[:space:]]*#' "$SCRIPT_DIR/blitz.sh")"
    for entry in "$SCRIPT_DIR"/test/*; do
        e=$(basename "$entry")
        case "$e" in test_*.blz|api_test_*.sh) [ -f "$entry" ] && continue ;; esac
        # Read by the runner itself (test/golden); its goldens are checked below.
        grep -qE "test/$e([^A-Za-z0-9_.]|\$)" <<< "$RUNNER_CODE" && continue
        # Otherwise a test the runner runs must name it by a string ending in its
        # path — a directory's entries each the same way.
        if [ ! -d "$entry" ]; then
            grep -qF -e "\"$e\"" -e "/$e\"" "$LIVE_TEXT" && continue
            orphan "$e" "the runner runs test/test_*.blz and test/api_test_*.sh, and none of them names this file"
        elif grep -qF -e "\"$e/" -e "/$e/" "$LIVE_TEXT"; then
            for child in "$entry"/*; do
                c=$(basename "$child")
                grep -qE "[\"/]$e/$c[/\"]" "$LIVE_TEXT" \
                    || orphan "$e/$c" "no test the runner runs names \"$e/$c\""
            done
        else
            orphan "$e/" "neither the runner nor a test it runs names this directory"
        fi
    done
    for gold in "$SCRIPT_DIR"/test/golden/*.out; do
        [ -f "$gold" ] || continue
        [ -f "$SCRIPT_DIR/test/$(basename "$gold" .out).blz" ] \
            || orphan "golden/$(basename "$gold")" "it pins the stdout of test/$(basename "$gold" .out).blz, which does not exist"
    done
    [ "$ORPHAN" -eq 0 ] || FOUND=1

    # ── The golden net's forced exit condition (GR#6) ─────────────────────────
    # test/golden/ pins stdout for positive tests that assert NOTHING, so a
    # mutation in the code under test is caught instead of passing on exit 0. It
    # is a TRANSITIONAL net: as each test is rewritten into `test`/`assertEq`
    # blocks its golden must go, or the file would be checked two ways — the
    # second one pinning reporter wording that has nothing to do with the
    # behaviour under test. 5/5 for this dimension was test/golden/ empty and
    # deleted, and it is; this lint is what stops it becoming a second form again.
    GOLD_BOTH=0
    for gold in "$SCRIPT_DIR"/test/golden/*.out; do
        [ -f "$gold" ] || continue
        gname=$(basename "$gold" .out)
        gsrc="$SCRIPT_DIR/test/$gname.blz"
        [ -f "$gsrc" ] || continue
        # A file with `test` blocks self-asserts. Read off the blocks, not off an
        # `import "std/test.blz"` line: std/test is in such a file's prelude, so
        # the file no longer writes that line.
        if grep -qE '^test[[:space:]]+"' "$gsrc" 2>/dev/null; then
            if [ "$GOLD_BOTH" -eq 0 ]; then
                echo -e "\033[31m✗ Test both self-asserts and carries a golden (pick one):\033[0m"
                GOLD_BOTH=1
            fi
            echo -e "\033[31m    $gname — converted to assertEq; delete test/golden/$gname.out\033[0m"
        fi
    done
    [ "$GOLD_BOTH" -eq 0 ] || FOUND=1

    if [ "$FOUND" -eq 0 ]; then
        echo -e "\033[32m✅ No stale references found.\033[0m"
    fi
    blz_unchecked_end "$FOUND"; exit $?
fi

# ── lint-preamble: drift guard for the T046 preamble-collision reject list ──
# Every type the runtime (lib/preamble.h) exports must be rejected as a Blitz
# declaration name (T046) — otherwise a user `struct Arena` / `fn i64()` emits
# bare into C and collides with the preamble (cryptic GCC "conflicting types").
# This greps preamble.h's typedef surface and asserts each name is in
# TypeChecker_is_preamble_name. If preamble.h adds a new
# runtime type and nobody updates the reject list, this fails deterministically
# — catching the drift the moment it lands, not at some user's GCC error later.
# (The reject list's two NON-typedef entries — the codegen-internal helpers
# String_from / String_new — are macros/functions, hand-maintained + locked by
# test/test_calls_rejects.blz, so they are out of this typedef sweep.)
if $IS_LINT_PREAMBLE; then
    blz_unchecked_begin
    echo -e "\033[36mLinting preamble.h type surface against the T046 reject list...\033[0m"
    PREAMBLE="$SCRIPT_DIR/lib/preamble.h"
    DRIFT=0

    if [ ! -f "$PREAMBLE" ]; then
        echo -e "\033[31m✗ Missing lib/preamble.h\033[0m"
        exit 1
    fi

    # WHERE the reject list lives is derived, never assumed. Both guard helpers
    # started out in src/typechecker.blz and moved to src/tc_cnames.blz in a
    # cohesion carve; a pinned path does not fail when that happens, it reports
    # that the reject list lost every preamble type — a false alarm that reads
    # exactly like real drift. Ask the source which file defines them.
    TC_FILES=$(grep -ls '^fn TypeChecker_is_preamble_name(\|^fn TypeChecker_is_c_reserved(' "$SCRIPT_DIR"/src/*.blz || true)
    if [ -z "$TC_FILES" ]; then
        echo -e "\033[31m✗ Neither TypeChecker_is_preamble_name nor TypeChecker_is_c_reserved is defined anywhere in src/*.blz — the T046/T045 reject lists are gone, not merely moved.\033[0m"
        exit 1
    fi

    # Collect every typedef name preamble.h exports:
    #   (1) single-line aliases  `typedef <...> NAME;`   (i64, ptr, blitz_socket_t)
    #   (2) struct-close typedefs `} NAME;`              (Arena, Result_i64, ...)
    PRE_TYPES=$(
        {
            grep -hoE '^typedef[^;{]*[A-Za-z_][A-Za-z0-9_]*;' "$PREAMBLE" \
                | sed -E 's/.*[^A-Za-z0-9_]([A-Za-z_][A-Za-z0-9_]*);$/\1/' || true
            grep -hoE '^\} [A-Za-z_][A-Za-z0-9_]*;' "$PREAMBLE" \
                | sed -E 's/^\} ([A-Za-z_][A-Za-z0-9_]*);$/\1/' || true
        } | sort -u
    )

    # Covered iff the name appears as a STRING LITERAL inside either guard
    # helper's body. That is the derivable property; the statement syntax around
    # it is not.
    #
    # This check has now been broken twice by keying on a surface form. It first
    # pinned `if String.eq(name, "NAME") return true end`, and the Round-41
    # receiver migration turned every type into a false "reject list lost every
    # type"; the repair accepted BOTH spellings, which is the same rule with one
    # more special case, and the match conversion broke it again the moment the
    # `if ... end` wrapper went away. Enumerating spellings cannot converge —
    # each new one is another entry, and the failure mode is a lint screaming
    # about 24 types that are in fact all still rejected.
    #
    # So: strip comments (a quoted name inside prose must not count as coverage,
    # or the check fails OPEN), take every remaining literal between `fn` and its
    # closing `end`, and ask whether the name is among them. Any syntax that
    # mentions the name — if-chain, match arm, or whatever replaces it — passes;
    # deleting the name is the only thing that fails.
    COVERED=$(awk '/^fn TypeChecker_is_preamble_name\(|^fn TypeChecker_is_c_reserved\(/,/^end$/' $TC_FILES \
              | sed -e 's|//.*||' | grep -oE '"[^"]*"' | tr -d '"' | sort -u)

    for name in $PRE_TYPES; do
        # Underscore-prefixed typedefs are runtime internals by convention
        # (`_blitz_task_trampoline_args`) — never user-typeable in practice.
        case "$name" in _*) continue ;; esac
        if grep -qxF "$name" <<< "$COVERED"; then
            continue
        fi
        if [ "$DRIFT" -eq 0 ]; then
            echo -e "\033[31m✗ preamble.h type(s) NOT covered by the T046 reject list:\033[0m"
        fi
        echo -e "\033[31m    '$name' — add it to a case arm of TypeChecker_is_preamble_name ($(echo $TC_FILES | tr ' ' ','))\033[0m"
        DRIFT=1
    done

    # ── The C environment's names: src/c_env.blz holds every one ────────────
    # An author's name that the C environment of the emitted program already
    # defines — a libc or runtime macro (`errno`, `EOF`), a declaration of the
    # headers lib/preamble.h includes (`strtol`, `FILE`, `init_blitz`) — is T046,
    # and the compiler cannot read the headers, so the names are derived from
    # the toolchain into src/c_env.blz (tools/c_env_names.sh says how). This
    # fails when THIS platform's headers define a name the file does not hold:
    # the file is the union over every platform it was generated on, and a
    # platform that adds one must add it. The self-test injects a macro and a
    # declaration and requires both to be reported.
    if ! "$SCRIPT_DIR/tools/c_env_names.sh" --self-test "$SCRIPT_DIR" >/dev/null \
       || ! "$SCRIPT_DIR/tools/c_env_names.sh" --check "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── The runtime structs' fields: src/preamble_fields.blz is their typedefs ─
    # `string`, `Arena` and `Result_*` have no StructDef; the typechecker reads
    # their fields from src/preamble_fields.blz, which tools/preamble_fields.sh
    # derives from lib/preamble.h. A typedef edited without regenerating it would
    # leave `arena.new_field` a GCC error again, so the file must equal the
    # derivation.
    if ! "$SCRIPT_DIR/tools/preamble_fields.sh" --check "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── The text of std/ the compiler knows: src/std_known.blz is its sums ───
    # A function of std/ that nothing names keeps its body unread, in a file whose
    # bytes the compiler was built beside (tools/std_known.py says why no message
    # is lost there). A std/ edited without the table is read in full, slower, so
    # the table must have the sum of every file, and each file the shape it takes.
    if ! python3 "$SCRIPT_DIR/tools/std_known.py" --check "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── A question about what is declared, where a part of std/ was read ─────
    # A mistake is told by the compile that read what the program reaches of std/,
    # so each table asked by a name and each walk over the declarations has its
    # kind and its reason in tools/std_doors.tsv (tools/lint_std_doors.py). What
    # is told is compared by test/api_test_std_decls.sh, and over every program
    # there is by tools/std_decls_all.py, by hand.
    if ! python3 "$SCRIPT_DIR/tools/lint_std_doors.py" --self-test "$SCRIPT_DIR" >/dev/null \
       || ! python3 "$SCRIPT_DIR/tools/lint_std_doors.py" "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── The kinds of node that a walk stops at, and its pass acts at ────────
    # A pass whose walk isn't made with a kind it acts at never sees one, and
    # nothing says so. Both sides are read off src/ (tools/lint_ast_walks.py);
    # what a loop does without asking for the kind is in tools/ast_walks.tsv.
    if ! python3 "$SCRIPT_DIR/tools/lint_ast_walks.py" --self-test "$SCRIPT_DIR" >/dev/null \
       || ! python3 "$SCRIPT_DIR/tools/lint_ast_walks.py" "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── The names a program's C header may not write: src/extern_known.blz ───
    # Read from std/ and lib/ here, not in each compile of a program that binds a
    # header. The compiler takes the table only over the texts it was made of
    # (tools/extern_known.py says why a stale one is slower and never wrong), and
    # test/api_test_extern_known.sh holds its names to the compiler's own reading.
    if ! python3 "$SCRIPT_DIR/tools/extern_known.py" --check "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── An intrinsic's std/ callee comes from the intrinsic table ────────────
    # The typechecker requires each std/ function an intrinsic lowering calls in
    # the calling file's scope, reading it off src/intrinsics.blz; codegen emits
    # it from the same row. A literal naming a std/ function inside a lowering
    # bypasses both (tools/lint_intrinsics.sh says how the lowerings are found).
    if ! "$SCRIPT_DIR/tools/lint_intrinsics.sh" "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── A declaration found by name is read from the program's index ────────
    # Every pass looks top-level declarations up through src/decl_index.blz; a
    # loop over the program that compares names is the lookup it replaced
    # (tools/lint_decl_lookup.sh says what it admits), and proves itself
    # non-vacuous.
    if ! "$SCRIPT_DIR/tools/lint_decl_lookup.sh" --self-test >/dev/null \
       || ! "$SCRIPT_DIR/tools/lint_decl_lookup.sh" "$SCRIPT_DIR/src"; then
        DRIFT=1
    fi

    # ── The lifetime model asks through one door ─────────────────────────────
    # What a walk of the model learns that is not in the body it walks goes
    # through src/lcm_ask.blz, which can note it (tools/lint_model_ask.sh lists
    # what the model's files may name), and the lint proves itself non-vacuous.
    if ! "$SCRIPT_DIR/tools/lint_model_ask.sh" --self-test >/dev/null \
       || ! "$SCRIPT_DIR/tools/lint_model_ask.sh" "$SCRIPT_DIR/src"; then
        DRIFT=1
    fi

    # What a walk of the lifetime model is handed is in its note, and what it
    # leaves is compared when it is made again: read off the fields of the
    # model's structs, so that a new one is asked for (tools/lc_model_fields.py).
    if ! python3 "$SCRIPT_DIR/tools/lc_model_fields.py" --self-test >/dev/null \
       || ! python3 "$SCRIPT_DIR/tools/lc_model_fields.py" "$SCRIPT_DIR/src"; then
        DRIFT=1
    fi

    # ── A type is a *Ty: no place in src/ treats one as text ─────────────────
    # Every kind of text-typed access is a category of tools/lint_type_text.sh,
    # and any one place fails (it says what each category is and what replaces
    # it). The port that emptied them is R74.
    if ! "$SCRIPT_DIR/tools/lint_type_text.sh" --self-test >/dev/null \
       || ! "$SCRIPT_DIR/tools/lint_type_text.sh"; then
        DRIFT=1
    fi

    # ── The runtime's file-scope names: Blitz-facing, or rejected by T046 ────
    # The typedef sweep above covers the runtime's TYPES; this covers its
    # functions, macros and variables, derived from the headers, both ways
    # (tools/lint_runtime_names.sh says how), and proves itself non-vacuous.
    if ! "$SCRIPT_DIR/tools/lint_runtime_names.sh" --self-test "$SCRIPT_DIR" >/dev/null \
       || ! "$SCRIPT_DIR/tools/lint_runtime_names.sh" "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── A leaf that reaches the kernel declares what it asks of it ────────────
    # The grant a binary installs is read off declarations beside each leaf's C
    # body — its system-call families and, for a `@path` leaf, its Landlock
    # rights (R73 C.2; tools/lint_contain_leaves.sh says how).
    if ! "$SCRIPT_DIR/tools/lint_contain_leaves.sh" --self-test "$SCRIPT_DIR" >/dev/null \
       || ! "$SCRIPT_DIR/tools/lint_contain_leaves.sh" "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── Silent stubs: an empty-body std decl that NOTHING implements ─────────
    # GR#8, banned shape 4. Golden Rule #5 says a Blitz-callable FFI function
    # lives in 3 places; the failure mode when it lives in only ONE is silent,
    # not loud. An empty `fn … end` in std/ that is neither in
    # CodeGen_is_ffi_builtin (so codegen skips the body) nor implemented in
    # lib/preamble*.h emits a REAL, EMPTY C function: it typechecks, links, and
    # throws its arguments away. That is exactly print_int/print_float
    # (bbb024f), which discarded output from seven benchmarks for months while
    # every gate stayed green. Deterministic, and it fails CLOSED — a name it
    # cannot account for is reported, never assumed fine.
    # Keyed on the PROPERTY (the name is listed inside the helper), not on the
    # statement that lists it — same repair as the T046 extraction above, and for
    # the same reason: an `if name.eq("X") return true end` anchor silently stops
    # matching the moment the helper is rewritten, and here that empties the list
    # so every empty-body std decl is reported as a stub. Comments are stripped
    # first so a name mentioned in prose cannot masquerade as an entry.
    #
    # WHERE CodeGen_is_ffi_builtin lives is derived, never assumed — same fix
    # as TC_FILES above, for the same reason: it moved out of src/codegen.blz
    # into its own fragment (src/ffi_registry.blz) so typechecker.blz could
    # reuse it too, and a path pinned to its old home would silently see an
    # empty function body here (the function isn't there anymore), which
    # empties FFI_LIST and floods this check with false "silent stub" reports
    # for every legitimate std/ FFI declaration.
    # EVIDENCE(readme-check-covers): it refuses an empty-body std declaration that nothing implements
    FFI_FILE=$(grep -ls '^fn CodeGen_is_ffi_builtin(' "$SCRIPT_DIR"/src/*.blz || true)
    if [ -z "$FFI_FILE" ]; then
        echo -e "\033[31m✗ CodeGen_is_ffi_builtin is defined nowhere in src/*.blz — the FFI-builtin registry is gone, not merely moved.\033[0m"
        exit 1
    fi
    FFI_LIST=$(awk '/^fn CodeGen_is_ffi_builtin/,/^end[[:space:]]*$/' $FFI_FILE \
               | sed -e 's|//.*||' \
               | grep -oE '"[A-Za-z_][A-Za-z0-9_]*"' | tr -d '"' | sort -u || true)
    STUB_BAD=0
    # EVIDENCE(contrib-preamble): an empty-body std declaration that nothing implements fails the lint
    # EVIDENCE(contrib-ffi): a declaration with no body that nothing implements is refused
    for stdf in "$SCRIPT_DIR"/std/*.blz; do
        [ -f "$stdf" ] || continue
        # An empty body is `fn NAME(...)` on one line and `end` on the next.
        # A std/ declaration is `pub fn` unless it is private to its module, so
        # both openings are read: keyed on `fn` alone, this saw none of the 96
        # empty bodies in std/ once they became `pub`, and reported no stub.
        EMPTY_FNS=$(awk '
            /^(pub )?fn [A-Za-z_]/ { name=$0; if ((getline nxt) > 0 && nxt ~ /^end[[:space:]]*$/) {
                match(name, /fn [A-Za-z_][A-Za-z0-9_]*/)
                print substr(name, RSTART+3, RLENGTH-3) } }
        ' "$stdf")
        for fn in $EMPTY_FNS; do
            grep -qxF "$fn" <<< "$FFI_LIST" && continue
            # Implemented by the runtime: a C function, a macro, or a _Generic
            # dispatcher of that name in any preamble header.
            grep -qE "(^|[^A-Za-z0-9_])$fn[[:space:]]*\(" "$SCRIPT_DIR"/lib/preamble*.h 2>/dev/null && continue
            if [ "$STUB_BAD" -eq 0 ]; then
                echo -e "\033[31m✗ Silent stubs — an empty std body nothing implements (GR#8):\033[0m"
                STUB_BAD=1
            fi
            echo -e "\033[31m    $(basename "$stdf"): '$fn' — empty body, absent from CodeGen_is_ffi_builtin AND from lib/preamble*.h.\033[0m"
            echo -e "\033[31m        It compiles to an empty C function that discards its arguments. Implement it in\033[0m"
            echo -e "\033[31m        lib/preamble.h and list it in CodeGen_is_ffi_builtin (Golden Rule #5), or delete it.\033[0m"
        done
    done
    [ "$STUB_BAD" -eq 0 ] || DRIFT=1

    # ── GR#8: an emitted std/ type must be REQUIRED where its construct is checked ──
    # A lowering can name a type the author never wrote: an f-string and
    # @derive(Show) both emit `StringBuilder __sb = ...`, and StringBuilder is a
    # Blitz struct in std/string.blz, not a preamble typedef. Without it in the
    # file's scope the emitted C named a type nothing defined and GCC reported
    # `unknown type name 'StringBuilder'` against generated code.
    #
    # The requirement is judged per FILE, in the typechecker, by
    # TC_require_lowered (tc_imports.blz): the construct's file must see the
    # type — through the prelude, or through its own import in a std/ file,
    # which has none. The emitters are the record and this READS them: for
    # every struct declared in std/, if any src/codegen*.blz emits its name into
    # C, some typechecker file must require it with TC_require_lowered. A third
    # lowering that reaches for a std/ type fails the build instead of the
    # user's program.
    GUARD_BAD=0
    for T in $(grep -hE "^(pub )?struct [A-Z]" "$SCRIPT_DIR"/std/*.blz | sed -E 's/^(pub )?struct //' | awk '{print $1}' | sort -u); do
        for CGF in "$SCRIPT_DIR"/src/codegen*.blz; do
            grep -qE "CodeGen_emit[a-z0-9_]*\(cg, \"[^\"]*\\b$T\\b" "$CGF" || continue
            grep -qE "TC_require_lowered\(tc, \"$T\"" "$SCRIPT_DIR"/src/typechecker.blz "$SCRIPT_DIR"/src/tc_*.blz && continue
            echo -e "\033[31m✗ $(basename "$CGF") emits the std/ type '$T' into C but no typechecker file requires it\033[0m" >&2
            echo "    Add, where the construct that lowers to it is checked:" >&2
            echo "        TC_require_lowered(tc, \"$T\", <construct>, <line>)" >&2
            echo "    Otherwise a file that cannot see its module gets GCC's" >&2
            echo "    \"unknown type name '$T'\" against C it never wrote." >&2
            GUARD_BAD=1
        done
    done
    [ "$GUARD_BAD" -eq 0 ] || DRIFT=1

    # ── The Errors that C makes: their kinds' numbers, and their texts ────────
    # std/'s enum, the compiler's table of first numbers and the constants of
    # lib/preamble.h say a number three times; and L015 takes every builtin's
    # Error to be static text (tools/lint_error_kinds.sh says how).
    if ! "$SCRIPT_DIR/tools/lint_error_kinds.sh" --self-test "$SCRIPT_DIR" >/dev/null \
       || ! "$SCRIPT_DIR/tools/lint_error_kinds.sh" "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── A length is 64 bits wide ──────────────────────────────────────────────
    # A buffer's size in an `int` fails past 1 GiB, which no test reaches.
    if ! blz_or_unchecked "$SCRIPT_DIR/tools/lint_narrowed_lengths.sh" --self-test \
       || ! blz_or_unchecked "$SCRIPT_DIR/tools/lint_narrowed_lengths.sh"; then
        DRIFT=1
    fi

    # ── A task body ends by RETURNING ─────────────────────────────────────────
    # The spawn trampoline is the one place a task is marked done, and it runs
    # only when the body returns to it. A runtime call that ends the thread from
    # inside a body — pthread_exit, or a longjmp out past the trampoline — skips
    # that AND every defer the body registered, so the joiner waits out the whole
    # grace period and reports R001 against a task that stopped exactly where it
    # was asked to. Arena.checkCancelled did this. A reset reaches a body as an Error
    # (send, recv, Arena.checkCancelled), which the body hands up with `?`. Nor does the
    # joiner end one: pthread_cancel leaves a thread running over an arena its
    # reset hands out again (a deferred cancel waits for a cancellation point a
    # computing loop never reaches), so a task that does not return in its grace
    # period stops the program (R001) instead. Comments are stripped, so prose
    # naming the retired shapes does not count. The one jump admitted is one
    # that ENDS THE PROCESS and says so on its line (`// ends-process:`): a fault
    # handler's siglongjmp to its thread's stop point, which runs the stop and
    # exits (lib/preamble.h, "The stop point") — no task is left to wait for.
    EXIT_BAD=0
    EXITS=$(awk '{ c = $0; sub(/\/\/.*/, "", c)
                   if (c ~ /(^|[^A-Za-z0-9_])(longjmp|siglongjmp)[ \t]*\(/ && $0 ~ /\/\/ ends-process: /) next
                   if (c ~ /(^|[^A-Za-z0-9_])(pthread_exit|pthread_cancel|longjmp|siglongjmp)[ \t]*\(/)
                       print FILENAME ":" FNR ": " $0 }' "$SCRIPT_DIR"/lib/preamble*.h | sed "s|^$SCRIPT_DIR/||") \
        || { echo -e "\033[31m✗ the scan for calls that end a task thread could not read lib/\033[0m"; DRIFT=1; }
    while IFS= read -r hit; do
        [ -n "$hit" ] || continue
        if [ "$EXIT_BAD" -eq 0 ]; then
            echo -e "\033[31m✗ A runtime call that ends a task thread without returning to its trampoline (the task is never marked done, its defers never run):\033[0m"
            EXIT_BAD=1
        fi
        echo -e "\033[31m    $hit — return an Error the body propagates with \`?\` instead\033[0m"
    done <<< "$EXITS"
    [ "$EXIT_BAD" -eq 0 ] || DRIFT=1

    # ── Every runtime stop goes through the one stop ──────────────────────────
    # A runtime stop (hard cap, OomPolicy.Abort, a refused malloc, R001) must reach the
    # test harness's FAILED line as well as stderr, and only the stop does both
    # (tools/lint_runtime_stop.sh says how the sites are found).
    if ! "$SCRIPT_DIR/tools/lint_runtime_stop.sh" "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── A runtime string check names its caller's site ────────────────────────
    # The site a stale-string stop names is the author's read, never a runtime
    # function's C name: tools/lint_string_site.py says how the site travels
    # and how the gate finds what would break it, and proves itself non-vacuous.
    if ! python3 "$SCRIPT_DIR/tools/lint_string_site.py" --self-test "$SCRIPT_DIR" \
       || ! python3 "$SCRIPT_DIR/tools/lint_string_site.py" "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── Every signal disposition the runtime sets is checked ──────────────────
    # A handler dropped by a failed sigaction turns its named stop into the
    # kernel's default action; tools/lint_signal_install.sh says how the
    # calls are found, and proves itself non-vacuous.
    if ! "$SCRIPT_DIR/tools/lint_signal_install.sh" --self-test \
       || ! "$SCRIPT_DIR/tools/lint_signal_install.sh" "$SCRIPT_DIR"; then
        DRIFT=1
    fi
    # ── A runtime function that needs a program's type is there where it's called ─
    # A function of the runtime whose C needs a type of the program's stands
    # behind its own name, which the program's C defines where it calls it.
    if ! python3 "$SCRIPT_DIR/tools/lint_user_ffi.py" --self-test \
       || ! python3 "$SCRIPT_DIR/tools/lint_user_ffi.py"; then
        DRIFT=1
    fi

    # ── Everything the runtime defines can have one owner ─────────────────────
    # A program of several C units shares one runtime; a variable or function
    # that does not take its linkage from the __BLZ_ words would be a second one
    # in every unit, in silence (tools/lint_runtime_owner.sh).
    if ! "$SCRIPT_DIR/tools/lint_runtime_owner.sh" --self-test \
       || ! "$SCRIPT_DIR/tools/lint_runtime_owner.sh" "$SCRIPT_DIR"; then
        DRIFT=1
    fi
    # ── C that a task may call beside an allocation takes the arena's lock ─────
    # The lifetime model reads off the declaration that `Arena.checkCancelled` does
    # (Lcm_c_locks); tools/lint_sync_ffi.py reads its C.
    if ! python3 "$SCRIPT_DIR/tools/lint_sync_ffi.py" --self-test \
       || ! python3 "$SCRIPT_DIR/tools/lint_sync_ffi.py" "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── An arena is checked where the runtime is handed it ─────────────────
    # `&d.mem`, an arena that an object holds, carries its page's tag in the
    # checked build. Which functions can be handed one is derived from src/,
    # std/ and the macros of lib/ (tools/lint_arena_param.py says how).
    if ! python3 "$SCRIPT_DIR/tools/lint_arena_param.py" --self-test \
       || ! python3 "$SCRIPT_DIR/tools/lint_arena_param.py" "$SCRIPT_DIR"; then
        DRIFT=1
    fi
    # That owner's names are the linker's to give to any C library the program
    # links, so each has a `__blitz_` one there (lib/preamble_unit_names.h).
    if ! python3 "$SCRIPT_DIR/tools/unit_names.py" --self-test \
       || ! python3 "$SCRIPT_DIR/tools/unit_names.py" --check "$SCRIPT_DIR"; then
        DRIFT=1
    fi

    # ── Author text is never a printf format ──────────────────────────────────
    # The runtime's formatting calls take a literal format, and the compiler's
    # emitters write each format whole (tools/lint_format_literal.sh parts 1-2;
    # part 3, over the emitted C, runs inside `check`).
    if ! "$SCRIPT_DIR/tools/lint_format_literal.sh" --source; then
        DRIFT=1
    fi

    # ── The runtime costs a program only what it calls ────────────────────────
    # Every emitted program includes all of lib/preamble*.h, and gcc emits a body
    # for every function with external linkage, and for every static one that is
    # not inline, whether the program calls it or not. That was ~210 ms of each
    # test's ~390 ms at -O0, paid ~900 times per suite. A `__BLZ_FN` (`static inline`)
    # definition is emitted only where something calls it.
    #
    # Checked by the linker, not by reading declarations: link a program that
    # calls nothing with one section per function, and ask --gc-sections which it
    # removed. Every function it removes was compiled for nothing — whatever made
    # gcc emit it (external linkage, a plain `static`, a caller that is itself
    # never emitted). $BLZ_CSIZE already gives each function its own section and
    # links with --gc-sections, so GNU ld is assumed here as everywhere else.
    # EVIDENCE(arch-ffi-places): lint-preamble refuses a runtime function that is compiled where nothing calls it: define it __BLZ_FN
    LINK_BAD=0
    LINK_TMP=$(mktemp -d "${TMPDIR:-/tmp}/blitz_linkage.XXXXXX")
    BLZ_SCRATCH+=("$LINK_TMP")
    printf '#define __BLZ_CALLS\n#include <preamble.h>\n#include <preamble_user_ffi.h>\nint main(void) { return 0; }\n' > "$LINK_TMP/empty.c"
    # EVIDENCE(contrib-preamble): a runtime function that a program compiles though it never calls it fails the lint
    if ! gcc $BLZ_CSEM $BLZ_CSIZE -I "$LIB_DIR" -O0 -c "$LINK_TMP/empty.c" -o "$LINK_TMP/empty.o" 2> "$LINK_TMP/cc.log" \
       || ! gcc $BLZ_CSEM $BLZ_CSIZE "$LINK_TMP/empty.o" -o "$LINK_TMP/empty" -lm -Wl,--print-gc-sections 2> "$LINK_TMP/gc.log"; then
        echo -e "\033[31m✗ A program that includes lib/preamble*.h and calls nothing does not build:\033[0m"
        sed 's/^/    /' "$LINK_TMP/cc.log" "$LINK_TMP/gc.log" 2>/dev/null
        LINK_BAD=1
    else
        for fn in $(grep -F "empty.o" "$LINK_TMP/gc.log" | grep -oE "'\.text\.[A-Za-z_][A-Za-z0-9_]*'" | sed -E "s/^'\.text\.//; s/'$//" | sort -u); do
            # EVIDENCE(cwrap-blz-fn): lint-preamble fails on a function that every program compiles
            [ "$LINK_BAD" -eq 0 ] && echo -e "\033[31m✗ Runtime functions every program compiles, called or not:\033[0m"
            echo -e "\033[31m    '$fn' — define it \`__BLZ_FN\`, so it is emitted only where it is called.\033[0m"
            LINK_BAD=1
        done
    fi
    rm -rf "$LINK_TMP"
    [ "$LINK_BAD" -eq 0 ] || DRIFT=1

    if [ "$DRIFT" -eq 0 ]; then
        echo -e "\033[32m✅ T046 reject list covers every preamble.h type export; no silent stubs in std/; every emitted std/ type is guarded; every runtime error has a kind, and a text in no arena; no runtime call ends a task thread from inside its body; every runtime stop goes through the one stop; the runtime emits only what a program calls.\033[0m"
    fi
    blz_unchecked_end "$DRIFT"; exit $?
fi

# ── lint-stdlib: Golden Rule #6 over the stdlib's own name surface ──
# Two defects the compiler cannot see, because each declaration is individually
# well-formed: an accessor that only re-reads a field (a second spelling of that
# field), and a pair of declarations differing only by a scalar type suffix with
# the same signature (one function written once per type). Both are what Round 40
# had to find by hand; the rules and their non-vacuity proofs live in the script.
# One command that runs beside what follows it: a check of one process, next to
# checks that leave a core free or wait for each other.
#   blz_beside <command...>    # starts it, what it says kept
#   blz_beside_end             # waits for it, says what it said; its status
# A run that ends first stops it, and what it started (its own session, where the
# system has setsid).
blz_beside() {
    local own=""
    BLZ_BESIDE_SAID="$(mktemp "${TMPDIR:-/tmp}/blitz_beside.XXXXXX")"
    BLZ_SCRATCH+=("$BLZ_BESIDE_SAID")
    BLZ_BESIDE_GROUP=""
    if command -v setsid > /dev/null 2>&1; then own=setsid; BLZ_BESIDE_GROUP=1; fi
    $own "$@" > "$BLZ_BESIDE_SAID" 2>&1 &
    BLZ_BESIDE=$!
}
blz_beside_end() {
    local rc=0
    wait "$BLZ_BESIDE" || rc=$?
    BLZ_BESIDE=""
    cat "$BLZ_BESIDE_SAID"
    return "$rc"
}
blz_beside_stop() {
    { kill -TERM -- "${BLZ_BESIDE_GROUP:+-}$BLZ_BESIDE" || true; wait "$BLZ_BESIDE" || true; } 2> /dev/null
    BLZ_BESIDE=""
}
if $IS_LINT_STDLIB; then
    blz_unchecked_begin
    # Two halves (tools/check_order.tsv): `--text` runs only the gates that read
    # no compiler and no generated file, `--compiled` only the others; with
    # neither, both, in the order below. `blz check` runs the text half before
    # its rebuild and the compiled one after it.
    LS_TEXT=true
    LS_COMPILED=true
    case "$STDLIB_HALF" in
        --text)     LS_COMPILED=false ;;
        --compiled) LS_TEXT=false ;;
    esac
    if $LS_COMPILED; then
    # The work budget is one process for as long as all the others here, so it runs
    # beside them, and is judged in its place below.
    if [ -x "$SCRIPT_DIR/tools/work_budget.sh" ]; then
        "$SCRIPT_DIR/tools/work_budget.sh" --self-test >/dev/null || exit 1
        blz_beside "$SCRIPT_DIR/tools/work_budget.sh"
    else
        echo -e "\033[31m✗ tools/work_budget.sh is missing or not executable\033[0m"
        exit 1
    fi
    echo -e "\033[36mChecking that every expression position is actually checked...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_check_coverage.sh" ]; then
        "$SCRIPT_DIR/tools/lint_check_coverage.sh" || exit 1
    else
        echo -e "\033[31m✗ tools/lint_check_coverage.sh is missing or not executable\033[0m"
        exit 1
    fi
    echo -e "\033[36mProving the emitted-C warning gate is live...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/warn_gate_selftest.sh" ]; then
        "$SCRIPT_DIR/tools/warn_gate_selftest.sh" "$BLZ_CWARN" || exit 1
    else
        echo -e "\033[31m✗ tools/warn_gate_selftest.sh is missing or not executable\033[0m"
        exit 1
    fi
    fi
    if $LS_TEXT; then
    echo -e "\033[36mChecking every gcc invocation carries the semantic C flags...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_cflags.sh" ]; then
        "$SCRIPT_DIR/tools/lint_cflags.sh" --self-test || exit 1
        "$SCRIPT_DIR/tools/lint_cflags.sh" || exit 1
    else
        echo -e "\033[31m✗ tools/lint_cflags.sh is missing or not executable\033[0m"
        exit 1
    fi
    echo -e "\033[36mChecking every script that starts the compiler names its tree...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_own_tree.py" ]; then
        "$SCRIPT_DIR/tools/lint_own_tree.py" --self-test || exit 1
        "$SCRIPT_DIR/tools/lint_own_tree.py" || exit 1
    else
        echo -e "\033[31m✗ tools/lint_own_tree.py is missing or not executable\033[0m"
        exit 1
    fi
    # rebuild's bootstrap dance sets std/ + lib/ aside with tools/stdlib_aside.sh;
    # its self-test overlaps two worktrees' dances, each holding a stash entry,
    # and shows each gets back its own bytes while the stash interleaving the
    # dance used to do swaps them.
    echo -e "\033[36mChecking the bootstrap dance restores only this checkout's std/ + lib/...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/stdlib_aside.sh" ]; then
        "$SCRIPT_DIR/tools/stdlib_aside.sh" --self-test || exit 1
    else
        echo -e "\033[31m✗ tools/stdlib_aside.sh is missing or not executable\033[0m"
        exit 1
    fi
    # The build identity `rebuild` links in (-DBLITZ_BUILD_ID) is read off git
    # by tools/build_id.sh; its self-test demonstrates each answer of its table
    # (a release tag, a dirty tree, a tagless clone, no git) on a temporary
    # repository, so a wrong identity cannot pass as a quiet empty string.
    echo -e "\033[36mChecking the build identity is read off git, not typed...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/build_id.sh" ]; then
        "$SCRIPT_DIR/tools/build_id.sh" --self-test || exit 1
    else
        echo -e "\033[31m✗ tools/build_id.sh is missing or not executable\033[0m"
        exit 1
    fi
    # A code a certifying stage reports arrives with a counterexample in
    # rosetta/. The ablation phase holds the whole rule and runs late; what of it
    # the source alone answers fails here, in a second (#1562).
    echo -e "\033[36mChecking each certifying stage's code has a counterexample...\033[0m"
    python3 "$SCRIPT_DIR/tools/verifier_ablation.py" --counterexamples || exit 1
    # Under pipefail a consumer that stops reading early (grep -q, head) turns
    # its producer's SIGPIPE into the pipeline's status: a found match reads as
    # missing, and `… | grep -q bad && die` passes. The rule and its numbers
    # live in the script.
    echo -e "\033[36mChecking no check reads a pipe whose consumer stops early...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_sigpipe.sh" ]; then
        "$SCRIPT_DIR/tools/lint_sigpipe.sh" --self-test || exit 1
        "$SCRIPT_DIR/tools/lint_sigpipe.sh" || exit 1
    else
        echo -e "\033[31m✗ tools/lint_sigpipe.sh is missing or not executable\033[0m"
        exit 1
    fi
    # A fan-out's memory is its width times one worker's peak: a width read
    # off the cores alone ran 12 compilers in 4.4 GB (#708). Every width goes
    # through tools/fanout.sh; the rule lives in the script.
    # A std/ struct with a buffer of its own is `@owner`, and one with a copy
    # declares it (#1208): the mark is how every copy knows, and only this asks for it.
    echo -e "\033[36mChecking every std/ struct that owns storage says so...\033[0m"
    python3 "$SCRIPT_DIR/tools/lint_std_owner.py" --self-test || exit 1
    python3 "$SCRIPT_DIR/tools/lint_std_owner.py" || exit 1
    # A call in a generic body names a set of declarations, one per instance:
    # its callees are read through src/parser.blz's accessors, never off the
    # annex's single recorded field.
    echo -e "\033[36mChecking every read of a call's callees goes through its accessors...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_callee_reads.sh" ]; then
        "$SCRIPT_DIR/tools/lint_callee_reads.sh" --self-test || exit 1
        "$SCRIPT_DIR/tools/lint_callee_reads.sh" || exit 1
    else
        echo -e "\033[31m✗ tools/lint_callee_reads.sh is missing or not executable\033[0m"
        exit 1
    fi
    # A pass that drops a run-time check proves nothing can run between two
    # points; the emitted C runs calls no call node spells (an invariant check,
    # a Show helper), and such a pass reads them where it reads a callee (#1630).
    echo -e "\033[36mChecking every pass that drops a run-time check reads the emitted calls...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_emitted_reads.sh" ]; then
        "$SCRIPT_DIR/tools/lint_emitted_reads.sh" --self-test || exit 1
        "$SCRIPT_DIR/tools/lint_emitted_reads.sh" || exit 1
    else
        echo -e "\033[31m✗ tools/lint_emitted_reads.sh is missing or not executable\033[0m"
        exit 1
    fi
    echo -e "\033[36mChecking no fan-out takes its width from the cores alone...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_fanout_width.sh" ]; then
        "$SCRIPT_DIR/tools/lint_fanout_width.sh" --self-test || exit 1
        "$SCRIPT_DIR/tools/lint_fanout_width.sh" || exit 1
    else
        echo -e "\033[31m✗ tools/lint_fanout_width.sh is missing or not executable\033[0m"
        exit 1
    fi
    echo -e "\033[36mChecking the suite's order runs every shell test once, whatever its record says...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/suite_order.sh" ]; then
        "$SCRIPT_DIR/tools/suite_order.sh" --self-test || exit 1
    else
        echo -e "\033[31m✗ tools/suite_order.sh is missing or not executable\033[0m"
        exit 1
    fi
    echo -e "\033[36mChecking the compilers here are ones the precompiled header was measured with...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/pch_same.py" ]; then
        "$SCRIPT_DIR/tools/pch_same.py" --self-test || exit 1
        "$SCRIPT_DIR/tools/pch_same.py" --check || exit 1
    else
        echo -e "\033[31m✗ tools/pch_same.py is missing or not executable\033[0m"
        exit 1
    fi
    # A @doc is of the declaration that follows it, so nothing stands between them.
    python3 "$SCRIPT_DIR/tools/lint_doc_gap.py" --self-test || exit 1
    python3 "$SCRIPT_DIR/tools/lint_doc_gap.py" "$SCRIPT_DIR" || exit 1
    # The figure a width is divided by is checked where workers run (the
    # suite, tools/shipped_blz.sh: blz_peak_gate); the gate itself is checked
    # here, against figures whose verdicts are known.
    bash "$SCRIPT_DIR/tools/fanout.sh" self-test || exit 1
    # Two runs of the suite at once (two checkouts, two agents) must not share a
    # scratch file: a test's scratch directory is made for its run, and a fixed
    # /tmp path in a test bypasses it. The rule lives in the script.
    echo -e "\033[36mChecking no test writes a fixed path under /tmp...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_test_scratch.sh" ]; then
        "$SCRIPT_DIR/tools/lint_test_scratch.sh" "$SCRIPT_DIR" || exit 1
    else
        echo -e "\033[31m✗ tools/lint_test_scratch.sh is missing or not executable\033[0m"
        exit 1
    fi
    # A check that cannot look on this machine says so and ends with a status of
    # its own, and is no pass (tools/unchecked.sh).
    echo -e "\033[36mChecking no check passes without looking...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_unchecked.sh" ]; then
        "$SCRIPT_DIR/tools/lint_unchecked.sh" --self-test || exit 1
        "$SCRIPT_DIR/tools/lint_unchecked.sh" "$SCRIPT_DIR" || exit 1
    else
        echo -e "\033[31m✗ tools/lint_unchecked.sh is missing or not executable\033[0m"
        exit 1
    fi
    # Every scratch file or directory a tool makes is removed when its run ends,
    # whatever the outcome: on a shared tmpfs /tmp the leftovers of the paths
    # that only removed it on success filled the volume (#800). The rule — an
    # EXIT trap that removes it, in shell; a TemporaryDirectory or a
    # `try`/`finally`, in Python — lives in the script, which proves first that
    # it sees each shape of leak.
    echo -e "\033[36mChecking every scratch file and directory a tool makes is removed when it ends...\033[0m"
    if ! python3 "$SCRIPT_DIR/tools/lint_scratch_cleanup.py" --self-test > /dev/null; then
        python3 "$SCRIPT_DIR/tools/lint_scratch_cleanup.py" --self-test | grep -v '✓'
        echo -e "\033[31m✗ tools/lint_scratch_cleanup.py fails its own self-test\033[0m"
        exit 1
    fi
    python3 "$SCRIPT_DIR/tools/lint_scratch_cleanup.py" "$SCRIPT_DIR" || exit 1
    # Every cycle of the parser's calls enters a level, so none is without a bound.
    python3 "$SCRIPT_DIR/tools/lint_parser_cycles.py" --self-test || exit 1
    python3 "$SCRIPT_DIR/tools/lint_parser_cycles.py" "$SCRIPT_DIR/src" || exit 1
    # A positive test that states no expectation can only fail by not compiling
    # or crashing: mutate the code under test and it still exits 0. Every
    # positive test/test_*.blz is written in `test` blocks; one whose subject is
    # `fn main` itself is a process fixture (test/main_programs/). The rule, and
    # which tests are negative, live in the script.
    echo -e "\033[36mChecking every positive test is written in the test framework...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_test_framework.sh" ]; then
        "$SCRIPT_DIR/tools/lint_test_framework.sh" --self-test >/dev/null || exit 1
        "$SCRIPT_DIR/tools/lint_test_framework.sh" "$SCRIPT_DIR" || exit 1
    else
        echo -e "\033[31m✗ tools/lint_test_framework.sh is missing or not executable\033[0m"
        exit 1
    fi
    # The generated files are one list (tools/generated.tsv): .gitattributes is
    # derived from it, and the merge driver, `blz regen` and the merge train
    # read nothing else. The self-test shows the driver resolve a generated file
    # and not a hand-written one, and each guard still fail (tools/regen.sh).
    echo -e "\033[36mChecking the generated-file registry and its merge driver...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/regen.sh" ]; then
        "$SCRIPT_DIR/tools/regen.sh" --self-test || exit 1
        "$SCRIPT_DIR/tools/regen.sh" --lint || exit 1
    else
        echo -e "\033[31m✗ tools/regen.sh is missing or not executable\033[0m"
        exit 1
    fi
    fi
    $LS_COMPILED || { blz_unchecked_end 0; exit $?; }
    # Every type the typechecker writes is spelled the one way its readers
    # parse it — over the whole corpus, with every hooked write site exercised
    # (tools/canon_probe.sh says why both halves matter).
    echo -e "\033[36mChecking every type the checker writes is canonical...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/canon_probe.sh" ]; then
        "$SCRIPT_DIR/tools/canon_probe.sh" --zero > "$BUILD_DIR/canon_probe.txt" 2>&1 \
            || { cat "$BUILD_DIR/canon_probe.txt"; exit 1; }
        tail -1 "$BUILD_DIR/canon_probe.txt" | sed 's/^/✅ /'
    else
        echo -e "\033[31m✗ tools/canon_probe.sh is missing or not executable\033[0m"
        exit 1
    fi
    echo -e "\033[36mChecking no emitted binding declaration lets C choose its type...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_auto_type.sh" ]; then
        "$SCRIPT_DIR/tools/lint_auto_type.sh" --self-test || exit 1
        "$SCRIPT_DIR/tools/lint_auto_type.sh" || exit 1
    else
        echo -e "\033[31m✗ tools/lint_auto_type.sh is missing or not executable\033[0m"
        exit 1
    fi
    echo -e "\033[36mChecking no emitted formatting call takes author text as its format...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_format_literal.sh" ]; then
        "$SCRIPT_DIR/tools/lint_format_literal.sh" --self-test || exit 1
        "$SCRIPT_DIR/tools/lint_format_literal.sh" --emitted || exit 1
    else
        echo -e "\033[31m✗ tools/lint_format_literal.sh is missing or not executable\033[0m"
        exit 1
    fi
    echo -e "\033[36mChecking no __int128 appears in lib/ or in any emitted C...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/lint_no_int128.sh" ]; then
        "$SCRIPT_DIR/tools/lint_no_int128.sh" --self-test || exit 1
        "$SCRIPT_DIR/tools/lint_no_int128.sh" || exit 1
    else
        echo -e "\033[31m✗ tools/lint_no_int128.sh is missing or not executable\033[0m"
        exit 1
    fi
    # std/surface.txt is the `pub` surface of std/ as the compiler reads it, and
    # the surface the last released language line was frozen with. A change that
    # removes or alters an entry of a frozen line without moving Blitz_version()
    # to the next line is a break that line promised not to make (#234); the
    # rule, its baseline and its hole are in the script.
    echo -e "\033[36mChecking std/'s pub surface against the language line...\033[0m"
    if [ -x "$SCRIPT_DIR/tools/std_surface.sh" ]; then
        "$SCRIPT_DIR/tools/std_surface.sh" --check "$SCRIPT_DIR" || exit 1
    else
        echo -e "\033[31m✗ tools/std_surface.sh is missing or not executable\033[0m"
        exit 1
    fi
    echo -e "\033[36mLinting the stdlib name surface (accessors, hand-monomorphized pairs)...\033[0m"
    if [ ! -x "$SCRIPT_DIR/tools/lint_stdlib.sh" ]; then
        echo -e "\033[31m✗ tools/lint_stdlib.sh is missing or not executable\033[0m"
        exit 1
    fi
    "$SCRIPT_DIR/tools/lint_stdlib.sh" "$SCRIPT_DIR/std" || exit 1
    # Work repeated for no new answer changes no emitted byte, so only the work
    # itself can show it: the self-compile's exact calls per lexed token are
    # held to a budget with a ratchet both ways (tools/work_budget.sh says why).
    # Started first, above.
    echo -e "\033[36mChecking the compiler's own work stays within its budget...\033[0m"
    blz_beside_end || exit 1
    blz_unchecked_end 0; exit $?
fi

# The CPU seconds a compile of the compiler's own source may take, the model included.
BLZ_SELF_CPU=300        # it takes some 40

# ── The compiler was build/blitzc_native up to 0.13.1 ──
# A checkout from then has a compiler by that name, with the copies a rebuild keeps beside it. While there is no
# build/blitzc it is this checkout's compiler, and takes the name. Beside build/blitzc it is left over, and whatever
# still asks for that name would run a stale compiler without a word: it goes when it is the one that a rebuild
# left (its checkpoint is the same bytes), and stops this command when it may be somebody's. The one that goes may be
# the newer: a branch from then was built here last. build/blitzc is then as old as after any change of branch.
# Two commands may do this at once in one tree: the binary is the last to be renamed and the first to be removed, so
# whoever comes in between finds the same work or none, and a file that the other took is no failure.
BLZ_OLD_NAME=blitzc_native
blz_old_name() {
    local old="$BUILD_DIR/$BLZ_OLD_NAME" new="$BUILD_DIR/blitzc" bin="" s
    local -a kept=(.checkpoint .prev .exe.prev .peak .exe.peak)
    for s in "" .exe; do [ ! -f "$old$s" ] || bin="$old$s"; done
    if [ ! -e "$new" ] && [ ! -e "$new.exe" ]; then
        for s in "${kept[@]}" "" .exe; do
            [ ! -f "$old$s" ] || mv -f "$old$s" "$new$s" 2>/dev/null || [ ! -f "$old$s" ] || return 1
        done
        [ -z "$bin" ] || echo -e "\033[36mbuild/$BLZ_OLD_NAME is build/blitzc now.\033[0m"
        return 0
    fi
    if [ -n "$bin" ] && ! cmp -s "$bin" "$old.checkpoint" && [ -f "$bin" ]; then
        echo -e "\033[31m✗ build/$(basename "$bin") is beside build/blitzc, and is not one that a rebuild left there.\033[0m" >&2
        echo -e "\033[31m  The compiler is build/blitzc: what asks for the old name runs another one. Remove it, or give it a name of its own.\033[0m" >&2
        return 1
    fi
    if [ -n "$bin" ]; then
        echo -e "\033[36mRemoved build/$(basename "$bin"), which a rebuild left there$([ ! "$bin" -nt "$new" ] || echo ", and which is newer than build/blitzc"). build/blitzc is the compiler: \`blz rebuild\` brings it up to this source.\033[0m"
    fi
    for s in "" .exe "${kept[@]}"; do rm -f "$old$s"; done
}

# ── recover: escalating recovery for broken compiler ──
# EVIDENCE(arch-recover): the three levels, in the order they are tried
if $IS_RECOVER; then
    blz_old_name || exit 1
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"

    echo -e "\033[36m=== Blitz Recovery ===\033[0m"
    # Every self-compile probe below runs under `timeout 60`: a poisoned
    # binary can HANG, not just fail (2026-06-12: infinite hash probe on
    # multi-import self-compile) — recovery must escalate past a hang. It asks
    # whether the binary compiles, not whether the source is accepted, so the
    # lifetime model is left out (--c-only): without it a self-compile takes
    # seconds, at -O0 too; the rebuild that follows judges the source.

    # Level 1: Relink — recompile binary from current output.c
    echo -e "\033[36m[1/3] Trying relink from build/output.c...\033[0m"
    # EVIDENCE(arch-only-native): the binary is linked here from build/output.c, the C a Blitz compiler emitted
    # EVIDENCE(contrib-recover): first the relink of build/output.c
    # EVIDENCE(contrib-native): recovery links the compiler from its own emitted C
    # EVIDENCE(contrib-one-compiler): the first recovery step builds from the C the compiler emitted
    if [ -f "$BUILD_DIR/output.c" ] && gcc $BLZ_CSEM $BLZ_CSIZE -I "$LIB_DIR" "$BUILD_DIR/output.c" -o "$BLITZC" -O0 -lm $BLZ_CWARN 2>/dev/null; then
        if timeout 60 "$SCRIPT_DIR/tools/blzc.sh" --c-only "$BLITZC" run "$SCRIPT_DIR/src/main.blz" /dev/null 2>/dev/null; then
            echo -e "\033[32m  Relink succeeded: it compiles. Nothing judged the source yet (the lifetime model was left out). Running rebuild, which does...\033[0m"
            blz_cleanup; exec "$BLZ_SELF" rebuild
        fi
        echo -e "\033[33m  Relinked binary can't self-compile.\033[0m"
    else
        echo -e "\033[33m  Relink failed.\033[0m"
    fi

    # Level 2: Restore checkpoint binary
    echo -e "\033[36m[2/3] Trying checkpoint binary...\033[0m"
    # EVIDENCE(contrib-recover): then the checkpoint binary
    # EVIDENCE(contrib-one-compiler): the second is a compiler this compiler built
    if [ -f "$BUILD_DIR/blitzc.checkpoint" ]; then
        cp "$BUILD_DIR/blitzc.checkpoint" "$BLITZC"
        chmod +x "$BLITZC"
        if timeout 60 "$SCRIPT_DIR/tools/blzc.sh" --c-only "$BLITZC" run "$SCRIPT_DIR/src/main.blz" /dev/null 2>/dev/null; then
            echo -e "\033[32m  Checkpoint binary restored: it compiles. Nothing judged the source yet (the lifetime model was left out). Running rebuild, which does...\033[0m"
            blz_cleanup; exec "$BLZ_SELF" rebuild
        fi
        echo -e "\033[33m  Checkpoint binary can't self-compile either.\033[0m"
    else
        echo -e "\033[33m  No checkpoint binary found.\033[0m"
    fi

    # Level 3: Recover output.c from the git checkpoint tag. The tag points at
    # a synthetic snapshot commit written by the checkpoint step (build/ is
    # git-ignored, so a plain source commit contains NO output.c — tags made
    # before 2026-06-12 point at source commits and have nothing to extract).
    echo -e "\033[36m[3/3] Trying git checkpoint tag...\033[0m"
    # EVIDENCE(contrib-recover): last the output.c of the git tag
    # EVIDENCE(contrib-native): a clone with no compiler builds one from the emitted C
    # EVIDENCE(contrib-one-compiler): the third builds from the C on the tag, and after it recovery fails
    # EVIDENCE(contrib-seed): the C on the blitz-checkpoint tag is compiled by gcc and builds src/
    # EVIDENCE(contrib-needs): recovery asks git, builds C with gcc and goes on to a rebuild
    # EVIDENCE(source-needs): recovery asks git, builds C with gcc and goes on to a rebuild
    # EVIDENCE(readme-self-hosted): a clone builds its first compiler from emitted C, which then compiles src/
    # EVIDENCE(roadmap-self-hosted): the compiler in src/ is built by the compiler
    # EVIDENCE(clone-seed): a clone with no compiler builds one from the C on the blitz-checkpoint tag
    if git -C "$SCRIPT_DIR" rev-parse -q --verify blitz-checkpoint >/dev/null 2>&1; then
        # The extract target MUST end in `.c`: gcc picks its language from the
        # suffix, and the old `output.c.recover` was read as a linker script
        # ("file format not recognized"), so this level could never link on ANY
        # machine. Keep the `.c`.
        if git -C "$SCRIPT_DIR" show blitz-checkpoint:build/output.c > "$BUILD_DIR/output_recover.c" 2>/dev/null; then
            # The three failures below have DIFFERENT causes and different fixes,
            # so they get different messages — reporting a link failure as
            # "too old for current source" sends the reader after the wrong one.
            # A link that fails under BLZ_CWARN but succeeds with warnings off
            # is complete against this runtime: what rejects it is THIS gcc's
            # warning gate (a newer gcc warns where the snapshot's builder did
            # not), not a moved preamble. The retry decides which, and its
            # binary is thrown away — the gate stays the gate.
            if ! gcc $BLZ_CSEM $BLZ_CSIZE -I "$LIB_DIR" "$BUILD_DIR/output_recover.c" -o "$BLITZC" -O0 -lm $BLZ_CWARN 2>"$BUILD_DIR/recover_gcc.log"; then
                if gcc $BLZ_CSEM $BLZ_CSIZE -I "$LIB_DIR" "$BUILD_DIR/output_recover.c" -o "$BUILD_DIR/recover_probe" -O0 -lm -w 2>/dev/null; then
                    rm -f "$BUILD_DIR/output_recover.c" "$BUILD_DIR/recover_probe"
                    echo -e "\033[33m  Checkpoint C links against the current runtime only with warnings off:\033[0m"
                    echo -e "\033[33m  gcc $(gcc -dumpfullversion 2>/dev/null || gcc -dumpversion) rejects it under BLZ_CWARN, at:\033[0m"
                    echo -e "\033[33m    $(grep -m1 'error:' "$BUILD_DIR/recover_gcc.log")\033[0m"
                    echo -e "\033[33m  That is a defect in the emitted C, for the code generator. To seed a\033[0m"
                    echo -e "\033[33m  compiler meanwhile (rebuild re-gates its own emission under BLZ_CWARN):\033[0m"
                    echo -e "\033[33m    git show blitz-checkpoint:build/output.c > build/output.c\033[0m"
                    echo -e "\033[33m    gcc $BLZ_CSEM $BLZ_CSIZE -I lib build/output.c -o build/blitzc -O0 -lm -w\033[0m"
                    echo -e "\033[33m  Full gcc output is in build/recover_gcc.log.\033[0m"
                else
                    rm -f "$BUILD_DIR/output_recover.c"
                    echo -e "\033[33m  Checkpoint C does not link against the current lib/preamble.h —\033[0m"
                    echo -e "\033[33m  the runtime moved since the snapshot (an FFI signature changed).\033[0m"
                    echo -e "\033[33m  Link it against the preamble of ITS OWN commit instead:\033[0m"
                    echo -e "\033[33m    git archive <snapshot-src-commit> lib | tar -x -C /tmp/seedlib\033[0m"
                    echo -e "\033[33m    gcc $BLZ_CSEM $BLZ_CSIZE -I /tmp/seedlib/lib build/output.c -o build/blitzc -O0 -lm -w\033[0m"
                    echo -e "\033[33m  First gcc errors are in build/recover_gcc.log.\033[0m"
                fi
            elif timeout 60 "$SCRIPT_DIR/tools/blzc.sh" --c-only "$BLITZC" run "$SCRIPT_DIR/src/main.blz" /dev/null 2>/dev/null; then
                rm -f "$BUILD_DIR/output_recover.c" "$BUILD_DIR/recover_gcc.log"
                echo -e "\033[32m  Git checkpoint recovered: it compiles. Nothing judged the source yet (the lifetime model was left out). Running rebuild, which does...\033[0m"
                blz_cleanup; exec "$BLZ_SELF" rebuild
            else
                rm -f "$BUILD_DIR/output_recover.c"
                echo -e "\033[33m  Git checkpoint snapshot too old for current source: it links, but\033[0m"
                echo -e "\033[33m  the binary cannot compile src/ (a language feature landed since).\033[0m"
                echo -e "\033[33m  Bootstrap forward commit by commit from the snapshot's own src.\033[0m"
            fi
        else
            echo -e "\033[33m  Tag carries no output.c snapshot (pre-2026-06-12 format: it points\033[0m"
            echo -e "\033[33m  at a source commit, and build/ is git-ignored). The next successful\033[0m"
            echo -e "\033[33m  './blitz.sh rebuild' on a machine with a working compiler refreshes it.\033[0m"
        fi
    else
        echo -e "\033[33m  No git checkpoint tag found.\033[0m"
    fi

    echo -e "\033[31m✗ All recovery methods failed.\033[0m"
    echo -e "\033[31m  Manual intervention needed. See docs/ai/skills/06_checkpoint_recovery.md.\033[0m"
    exit 1
fi

# ── rebuild: self-compile the compiler + run tests ──
if $IS_REBUILD; then
    blz_old_name || exit 1
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"

    # Preserve the pre-rebuild binary so a refused gate can ROLL BACK instead of
    # leaving a semi-trusted compiler installed. The gates run in the exec'd
    # `test` process — by then the suite has already replaced and used the new
    # binary, so "don't install until verified" is not available; keeping the
    # known-good one aside is. Saved only on the FIRST round: a fixpoint
    # convergence re-exec must not clobber the original with an intermediate.
    if [ -z "${BLITZ_FIXPOINT_ROUND:-}" ] && [ -f "$BLITZC" ]; then
        cp "$BLITZC" "$BLITZC.prev" 2>/dev/null || true
    fi

    # ── Auto bootstrap-dance (skill 08) ──────────────────────────────────────
    # When std/*.blz has uncommitted changes the CURRENT binary can't yet handle
    # — a new `performs` effect it can't parse (flavor A), or a new FFI builtin it
    # emits a colliding stub for (flavor B) — transparently rebuild the binary
    # against the COMMITTED stdlib first, then retry. Guarded by BLITZ_DANCED so it
    # runs at most once. This replaces the manual stash→relink→unstash procedure.
    std_is_dirty() { [ -n "$(git -C "$SCRIPT_DIR" status --porcelain -- std/ 2>/dev/null)" ]; }

    # The identity the linked compiler reports (`blz --version`: the line plus
    # `+442.gf7d9bf48[.dirty]`): what this tree IS, read off git at LINK time
    # by tools/build_id.sh — never off the tree, which cannot contain its own
    # hash and must emit the same output.c whoever builds it (the fixpoint
    # gate below; ci.yml's verified-tree reuse). The runtime holds the define
    # (lib/preamble.h, OS_buildId). A link without it — every user program, a
    # recovery seed, a release rebuilt from its output.c — answers empty, and
    # the line alone names the build. Computed once per round: every link of
    # this round's emission, the dance's included, is the same tree.
    BLZ_CID="-DBLITZ_BUILD_ID=\"$("$SCRIPT_DIR/tools/build_id.sh" "$SCRIPT_DIR")\""

    # The compiler's -O2 link is one 172,000-line unit, which gcc optimizes on
    # one core unless told otherwise (tools/cflags.sh, blz_lto_flags: 52.4 s
    # against 15.9 s, and the same binary whatever the core count). A compiler
    # that cannot do it links as before, and says so — a rebuild that is slow
    # for this reason should not look like one that is slow for another.
    BLZ_CLTO=$(blz_lto_flags gcc)
    [ -n "$BLZ_CLTO" ] || echo -e "\033[33m  (gcc here cannot link with -flto=auto: the -O2 link runs on one core)\033[0m"

    # The dance sets std/ + lib/ aside with tools/stdlib_aside.sh — never on the
    # stash: refs/stash is shared by every worktree of the repository, so a pop
    # takes whichever entry is on top, another worktree's when two dances
    # overlap. The aside lives under this checkout's build/, and the restore
    # puts back exactly the bytes, working tree and index, it set aside.
    bootstrap_dance() {
        echo -e "\033[36m  ⚙ Bootstrap dance: stdlib/runtime changed & current binary can't self-compile it.\033[0m"
        echo -e "\033[36m    Rebuilding against committed stdlib, then retrying…\033[0m"
        # lib/ too, not just std/: renaming an FFI builtin moves its C impl in
        # lib/preamble.h at the same time as its std/ decl, and setting aside only
        # one half leaves the committed decl colliding with the new impl.
        local aside="$BUILD_DIR/.stdlib_aside.$$" save_rc=0
        "$SCRIPT_DIR/tools/stdlib_aside.sh" save "$SCRIPT_DIR" "$aside" || save_rc=$?
        if [ "$save_rc" -eq 2 ]; then
            echo -e "\033[31m    ✗ nothing in std/ or lib/ differs from HEAD — aborting dance (not a dance case).\033[0m"; return 1
        elif [ "$save_rc" -ne 0 ]; then
            echo -e "\033[31m    ✗ could not set std/ and lib/ aside — aborting dance.\033[0m"; return 1
        fi
        # Until the restore below, an interrupt restores before it exits.
        trap '"$SCRIPT_DIR/tools/stdlib_aside.sh" restore "$SCRIPT_DIR" "'"$aside"'"; exit 130' INT TERM HUP
        local rc=0
        if ! blz_emit "$BUILD_DIR/output.c" "$SCRIPT_DIR/tools/blzc.sh" "$BLITZC" run "$SCRIPT_DIR/src/main.blz"; then
            echo -e "\033[31m    ✗ self-compile failed even with committed stdlib — not a dance case (try './blitz.sh recover').\033[0m"; rc=1
        elif ! gcc $BLZ_CSEM $BLZ_CSIZE $BLZ_CID -I "$LIB_DIR" "$BUILD_DIR/output.c" -o "$BLITZC" -O2 $BLZ_CLTO -lm -w; then
            echo -e "\033[31m    ✗ link failed during dance.\033[0m"; rc=1
        fi
        "$SCRIPT_DIR/tools/stdlib_aside.sh" restore "$SCRIPT_DIR" "$aside" || rc=1
        trap - INT TERM HUP
        [ "$rc" -eq 0 ] && echo -e "\033[32m    ✓ binary now understands the new stdlib.\033[0m"
        return "$rc"
    }

    echo -e "\033[36m[1/3] Self-compiling: blitzc run src/main.blz → build/output.c\033[0m"
    # Round 2 (below) compiles the source that round 1 compiled and judged, for
    # the C alone: its emitter is linked at -O0, where the lifetime model takes
    # two minutes. The verdict of the compiler that is installed is asked of
    # that compiler, after the suite, in either round (verify_self).
    ROUND_C=()
    [ -z "${BLITZ_FIXPOINT_ROUND:-}" ] || ROUND_C=(--c-only)
    # EVIDENCE(contrib-self-hosted): a rebuild compiles the compiler with itself
    # EVIDENCE(arch-self-hosted): rebuild has the installed compiler write the C of src/main.blz
    if ! blz_emit "$BUILD_DIR/output.c" "$SCRIPT_DIR/tools/blzc.sh" ${ROUND_C[@]+"${ROUND_C[@]}"} "$BLITZC" run "$SCRIPT_DIR/src/main.blz"; then
        # Flavor A: current binary can't parse the new stdlib. Dance if std/ is dirty.
        # EVIDENCE(arch-dance): where the self-compile fails and std/ is changed, rebuild dances
        # EVIDENCE(arch-dance-effect): the same path takes a self-compile that stops on an unknown effect
        if [ -z "${BLITZ_DANCED:-}" ] && std_is_dirty && bootstrap_dance; then
            blz_cleanup; BLITZ_DANCED=1 exec "$BLZ_SELF" rebuild
        fi
        echo -e "\033[31m✗ Self-compilation failed. Run './blitz.sh recover' to fix.\033[0m"
        exit 1
    fi

    echo -e "\033[36m[2/3] Linking: gcc → build/blitzc\033[0m"
    GCC_LOG="$BUILD_DIR/.rebuild_gcc.log"
    case "$BLITZC" in *.exe) BIN_EXT=.exe ;; *) BIN_EXT= ;; esac

    # ── Fixpoint pre-check: converge BEFORE the suite, not after it ─────────
    # The fixpoint gate after the suite (in `test`) compares build/output.c with
    # what the new binary emits for itself. After a codegen change round 1
    # always differs — output.c came from the previous binary — and the round-2
    # re-exec ran the full suite again, so round 1's suite judged a binary that
    # was thrown away. The question costs one self-compile, so ask it here:
    # a differing round 1 goes straight to round 2, whose binary is the one the
    # suite and the post-suite fixpoint gate judge. Nothing is installed on this
    # path that the suite has not passed — `$BLITZC.prev` (saved on round 1
    # only) is still what a refused round 2 rolls back to. A self-compile that
    # fails or hangs here proves nothing either way: fall through to the suite
    # and let the gate after it report the binary as it always has.
    #
    # The question needs a compiler that EMITS this round's C, not a fast one,
    # and a differing round 1 is a compiler whose only job is to emit round 2's
    # C. So the pre-check runs on an -O0 link (a tenth of -O2's gcc time; the
    # C it emits is the same — and were it not, the fixpoint gate after the
    # suite, comparing that C with the -O2 binary's, refuses the build). The
    # -O2 link the suite needs runs alongside it into a scratch path, and is
    # installed only when round 1 is the one the suite runs; a differing round 1
    # stops it and hands round 2 the -O0 binary as its emitter.
    O2_BIN="$BUILD_DIR/blitzc_o2$BIN_EXT"
    PRE_BIN="$BUILD_DIR/blitzc_precheck$BIN_EXT"
    rm -f "$O2_BIN" "$PRE_BIN"
    # In its own session where the system has setsid: the link is a tree of
    # processes (gcc, collect2, lto-wrapper, one lto1 per partition, ld), and a
    # differing round 1 has to stop all of it — a linker left running would
    # write $O2_BIN under round 2's own link of the same path.
    O2_GROUP=""
    # EVIDENCE(arch-self-hosted): and links that C into the new compiler
    if command -v setsid >/dev/null 2>&1; then
        setsid gcc $BLZ_CSEM $BLZ_CSIZE $BLZ_CID -I "$LIB_DIR" "$BUILD_DIR/output.c" -o "$O2_BIN" -O2 $BLZ_CLTO -lm $BLZ_CWARN 2> "$GCC_LOG" &
        O2_GROUP=1
    else
        gcc $BLZ_CSEM $BLZ_CSIZE $BLZ_CID -I "$LIB_DIR" "$BUILD_DIR/output.c" -o "$O2_BIN" -O2 $BLZ_CLTO -lm $BLZ_CWARN 2> "$GCC_LOG" &
    fi
    O2_PID=$!
    # Beside that link, which takes longer; once a rebuild.
    WARM_PID=""
    # (By build/blz_run, so in a tree that has none yet when it is there, below.)
    WARM_LATE=""
    if [ -z "${BLITZ_FIXPOINT_ROUND:-}" ]; then
        if [ -x "$BUILD_DIR/blz_run" ]; then "$BLZ_SELF" units-runtime & WARM_PID=$!; else WARM_LATE=1; fi
    fi
    # A session of its own is also out of reach of the terminal's Ctrl-C.
    [ -z "$O2_GROUP" ] || trap 'kill -TERM -- "-$O2_PID" 2>/dev/null; exit 130' INT TERM HUP
    if [ -z "${BLITZ_FIXPOINT_ROUND:-}" ] \
       && gcc $BLZ_CSEM $BLZ_CSIZE $BLZ_CID -I "$LIB_DIR" "$BUILD_DIR/output.c" -o "$PRE_BIN" -O0 -lm -w 2>/dev/null; then
        PRE_C="$BUILD_DIR/fixpoint_precheck.c"
        # (What it emits is compared, and the model emits nothing: --c-only.)
        if blz_emit "$PRE_C" timeout 60 "$SCRIPT_DIR/tools/blzc.sh" --c-only "$PRE_BIN" run "$SCRIPT_DIR/src/main.blz" >/dev/null 2>&1 \
           && ! cmp -s "$BUILD_DIR/output.c" "$PRE_C"; then
            rm -f "$PRE_C"
            # gcc's driver leaves cc1/as/ld running when it alone is stopped.
            if [ -n "$O2_GROUP" ]; then
                kill -TERM -- "-$O2_PID" 2>/dev/null || true
            else
                pkill -TERM -P "$O2_PID" 2>/dev/null || true
                kill "$O2_PID" 2>/dev/null || true
            fi
            wait "$O2_PID" 2>/dev/null || true
            [ -z "$WARM_PID" ] || wait "$WARM_PID" || true
            rm -f "$O2_BIN"
            mv -f "$PRE_BIN" "$BLITZC"
            echo -e "\033[36m  ⚙ Emission changed — rebuilding once more to converge on a fixpoint before the suite…\033[0m"
            blz_cleanup; BLITZ_FIXPOINT_ROUND=2 exec "$BLZ_SELF" rebuild
        fi
        rm -f "$PRE_C"
    fi
    rm -f "$PRE_BIN"
    O2_RC=0
    wait "$O2_PID" || O2_RC=$?
    [ -z "$WARM_PID" ] || wait "$WARM_PID" || true
    trap - INT TERM HUP
    if [ "$O2_RC" -ne 0 ]; then
        cat "$GCC_LOG" >&2
        rm -f "$O2_BIN"
        # A link that reports 'redefinition of' or 'conflicting types for' takes the
        # dance too. A new FFI name alone does not end here: the stub that the old
        # binary writes for its empty declaration is __blitz_own_<name>, which
        # collides with nothing in the preamble.
        if [ -z "${BLITZ_DANCED:-}" ] && grep -qE 'redefinition of|conflicting types for' "$GCC_LOG" && std_is_dirty && bootstrap_dance; then
            blz_cleanup; BLITZ_DANCED=1 exec "$BLZ_SELF" rebuild
        fi
        echo -e "\033[31m✗ GCC linking failed.\033[0m"
        exit 1
    fi
    mv -f "$O2_BIN" "$BLITZC"
    # What `blz run` is on Linux (tools/run/), by the compiler that was just installed.
    if ! "$SCRIPT_DIR/tools/run/make.sh"; then
        echo -e "\033[31m✗ build/blz_run, which runs programs, does not build.\033[0m"
        exit 1
    fi
    [ -z "$WARM_LATE" ] || "$BLZ_SELF" units-runtime || true

    echo -e "\033[36m[3/3] Running test suite...\033[0m"
    # Note: checkpoint is saved AFTER tests pass (in the test command), and
    # only if the new binary also passes the self-compile gate there.
    export BLITZ_REBUILD_CHECKPOINT=1
    # EVIDENCE(contrib-self-hosted): the suite is run by the compiler that was just built
    # EVIDENCE(contrib-needs): a rebuild, which recovery ends in, runs the suite
    # EVIDENCE(source-needs): a rebuild, which recovery ends in, runs the suite
    blz_cleanup; exec "$BLZ_SELF" test
fi

# ── check: rebuild + lint-docs + health (full pre-commit) ──
if $IS_CHECK; then
    echo -e "\033[36m══════ blitz check ══════\033[0m"
    blz_old_name || exit 1

    # `check` issues a verdict over every program it compiles — the suite, the
    # shipped .blz, the corpus, the doc snippets — so each of those
    # compilations holds a composition explored only up to --verify-limit to
    # `blz verify`'s standard: V004-PARTIAL fails it instead of warning
    # (Verifier_partial_fails in src/verifier.blz, #33). A test that is about
    # the build's warning clears the variable for its own compile.
    export BLITZ_VERIFY_STRICT=1

    # ── GR#8 gate: the commit-msg hook must be installed AND working ─────────
    # Hooks live in .git/hooks, which is not versioned — so a fresh clone, a new
    # worktree, or a machine that predates this gate has NO gate at all, and
    # nothing would ever say so. This installs it (idempotent) and runs its
    # self-test, because a gate nobody has watched fail is worse than none.
    # --git-common-dir, not --git-dir: inside a worktree the latter points at
    # the worktree's private dir, where hooks are not read from (the trap the
    # K1 prepare-commit-msg hook already documents).
    # EVIDENCE(readme-commit-hook): blz check installs the hook and runs its self-test
    # EVIDENCE(contrib-hook): blz check installs the commit-msg hook
    GATE_SRC="$SCRIPT_DIR/tools/hooks/commit-msg"
    if [ -f "$GATE_SRC" ]; then
        GIT_COMMON="$(git -C "$SCRIPT_DIR" rev-parse --git-common-dir 2>/dev/null || true)"
        case "$GIT_COMMON" in
            "")  GIT_COMMON="" ;;
            /*)  : ;;
            *)   GIT_COMMON="$SCRIPT_DIR/$GIT_COMMON" ;;
        esac
        if [ -n "$GIT_COMMON" ] && [ -d "$GIT_COMMON" ]; then
            GATE_DST="$GIT_COMMON/hooks/commit-msg"
            if ! cmp -s "$GATE_SRC" "$GATE_DST" 2>/dev/null; then
                mkdir -p "$GIT_COMMON/hooks"
                cp "$GATE_SRC" "$GATE_DST" && chmod +x "$GATE_DST"
                echo -e "\033[36mInstalled the Golden Rule #8 commit gate → $GATE_DST\033[0m"
            fi
        fi
        GATE_LOG=$(mktemp "${TMPDIR:-/tmp}/blitz_gate_selftest.XXXXXX")
        BLZ_SCRATCH+=("$GATE_LOG")
        if ! bash "$GATE_SRC" --self-test > "$GATE_LOG" 2>&1; then
            echo -e "\033[31m✗ The GR#8 commit gate fails its own self-test:\033[0m"
            sed 's/^/    /' "$GATE_LOG"
            rm -f "$GATE_LOG"
            exit 1
        fi
        rm -f "$GATE_LOG"
    fi

    # ── The merge driver .gitattributes names (merge=blz-generated) ─────────
    # A driver named but not configured merges as plain text, so on a clone
    # that never ran this, a generated file conflicts and ROADMAP's open debts
    # merge by line again. Configured like the hook, from the same place: the
    # path is relative because git runs a driver at the top of the work tree,
    # so each worktree merges with its own tools/regen.sh.
    REGEN_DRIVER='bash tools/regen.sh --merge-driver %O %A %B %P'
    if [ -f "$SCRIPT_DIR/tools/regen.sh" ] \
        && [ "$(git -C "$SCRIPT_DIR" config --get merge.blz-generated.driver 2>/dev/null || true)" != "$REGEN_DRIVER" ]; then
        git -C "$SCRIPT_DIR" config merge.blz-generated.name "a generated file left to its generator, ROADMAP's open debts by slug (tools/regen.sh)"
        git -C "$SCRIPT_DIR" config merge.blz-generated.driver "$REGEN_DRIVER"
        echo -e "\033[36mConfigured the merge driver merge=blz-generated → tools/regen.sh\033[0m"
    fi

    # ── Phase timing.───────────────────────────────────────────────────────
    # `check` is the command everyone waits on, and until now it reported only
    # whether it passed — so "it got slower" was a feeling, and nobody could say
    # WHICH phase. CHECK_PHASES accumulates "seconds<TAB>label" lines and the
    # summary below prints them with the total, newest run always comparable to
    # the last. Wall time, deliberately: it is what the human waits, and the
    # parallel phases would make user-time read like a regression on a bigger
    # machine. `date +%s` (not %s%N, absent on macOS's date) — a phase measured
    # in whole seconds is precise enough for a multi-minute command.
    CHECK_T0=$(date +%s)
    CHECK_PHASES=""
    # What a phase, or a check inside one, could not look at here: a line each
    # (tools/unchecked.sh). With one written the check is not a pass, whatever
    # every other phase said.
    # Each check has its own, one inside a test too: two may run in one tree.
    unset BLITZ_UNCHECKED BLITZ_UNCHECKED_OF
    blz_unchecked_begin
    check_phase() {                 # check_phase <label> <cmd...>
        local label="$1"; shift
        local t=$(date +%s)
        "$@"
        local rc=$?
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - t ))	${label}
"
        return $rc
    }

    # The suite run inside `rebuild` logs every diagnostic it reports, and
    # which test reported it (BLITZ_DIAG_LOG, src/diag_ablate.blz): the
    # verifier-ablation gate below reads that log instead of running the suite
    # a second time.
    ABLATION_LOG="$BUILD_DIR/ablation_gate/check.suite.diag"
    mkdir -p "$BUILD_DIR/ablation_gate"
    : > "$ABLATION_LOG"
    : > "$ABLATION_LOG.ms"

    # Every phase is a function, run in the order tools/check_order.py derives
    # from tools/check_order.tsv: the text phases (no compiler, no generated
    # file) before the rebuild, the others after it, each tier in the order
    # that reaches a red phase soonest on what the merge train's gates measured.
    # `blz check` stops at its first red phase (set -e), so the order is the
    # time every red check takes; a green one runs every phase either way.
    # EVIDENCE(readme-check-covers): blz check rebuilds the compiler with itself and runs the suite
    # EVIDENCE(contrib-check): it rebuilds the compiler with itself and runs the suite
    ck_rebuild() {
        export BLITZ_DIAG_LOG="$ABLATION_LOG"
        check_phase "rebuild + test suite" "$BLZ_SELF" rebuild
        unset BLITZ_DIAG_LOG
        # The merge train hands its regeneration in here (BLITZ_REGEN_HOOK, a
        # command naming master's tools/regen.sh): the generated files both sides
        # of a merge changed are rewritten with the compiler the rebuild just
        # converged, so the phases below judge what lands, and nothing is built
        # twice. Unset, as everywhere but the train, nothing runs.
        if [ -n "${BLITZ_REGEN_HOOK:-}" ]; then
            bash -c "$BLITZ_REGEN_HOOK" || exit 1
        fi
    }
    ck_corpus() {
        # The corpus compiled ONCE, with every trace channel on, for the seven gates
        # that read a compilation of each .blz that is ours: canon probe, binding
        # types, format literals (in lint-stdlib), error paths, effect edges,
        # shipped .blz and the symbol probe. Each takes this pass through BLITZ_CORPUS_EMIT when the
        # compiler that made it is the one it judges (tools/corpus_emit.sh).
        check_phase "corpus compile"       "$SCRIPT_DIR/tools/corpus_emit.sh" "$BUILD_DIR/corpus_emit" "$BUILD_DIR/blitzc"
        export BLITZ_CORPUS_EMIT="$BUILD_DIR/corpus_emit"
    }
    ck_lint_docs() {
    # The compiler is built by now, so a lint that reads declarations off its
    # parser (tools/lint_pub_doc.sh) fails rather than skips without one.
    # EVIDENCE(contrib-check): it lints the docs
    check_phase "lint-docs"            env BLITZ_LINT_NEEDS_COMPILER=1 "$BLZ_SELF" lint-docs
    }
    ck_lint_tools() {
    check_phase "lint-stdlib text"     "$BLZ_SELF" lint-stdlib --text
    }
    ck_lint_preamble() {
    check_phase "lint-preamble"        "$BLZ_SELF" lint-preamble
    }
    ck_lint_stdlib() {
    check_phase "lint-stdlib"          "$BLZ_SELF" lint-stdlib --compiled
    }
    ck_src_cert() {
        # The compiler's own certificate (V12 §5, §6; #164): src/cert.json is
        # what `blitzc cert src/main.blz` certifies, committed and regenerated like
        # std/surface.txt, and it may not DECREASE against origin/master — a clause
        # removed or loosened, a proof that fell to a runtime check, a widened
        # effect set — unless a commit declares the decrease with a
        # `Cert-decrease: <item>` trailer. tools/src_cert.sh says how, and
        # test/api_test_src_cert.sh shows it fire on a dropped clause.
        echo -e "\033[36mChecking the compiler's certificate against the last committed one...\033[0m"
        if [ ! -x "$SCRIPT_DIR/tools/src_cert.sh" ]; then
            echo -e "\033[31m✗ tools/src_cert.sh is missing or not executable\033[0m"
            exit 1
        fi
        check_phase "src certificate"      "$SCRIPT_DIR/tools/src_cert.sh" --check "$SCRIPT_DIR" || exit 1
    }
    ck_emission() {
        # What the compiler emits for a fixed corpus (#391): `println(1)`, every
        # rosetta/ entry and a 5 000-function program — emitted C bytes, function
        # bodies and gcc -O0 .text bytes — against tools/emission_record.tsv, so a
        # std/ change that adds C to every program fails here, in the commit that
        # makes it, until the record is updated with it. The self-test first shows
        # an unreachable std function leaving a row unchanged and a reachable one
        # moving it. tools/emission_record.sh says how.
        echo -e "\033[36mChecking what the compiler emits for the corpus against the committed record...\033[0m"
        if [ ! -x "$SCRIPT_DIR/tools/emission_record.sh" ]; then
            echo -e "\033[31m✗ tools/emission_record.sh is missing or not executable\033[0m"
            exit 1
        fi
        check_phase "emission record"      bash -c '"$1" --self-test && "$1" --check' _ "$SCRIPT_DIR/tools/emission_record.sh" || exit 1
    }
    ck_ablation() {
        # Every check is shown to be live (V12 §4 T1, #161): each diagnostic
        # code, disabled on its own, must fail at least one test that reported it,
        # and each code that backs the certificate has a counterexample under
        # rosetta/*/rejects/ (a ratchet over the listed gap). The self-test first
        # disables one check on purpose and must watch the gate name it.
        # tools/verifier_ablation.py says how, and why each step is sound.
        echo -e "\033[36mChecking that every diagnostic code fails a test when disabled...\033[0m"
        check_phase "verifier ablation self-test" python3 "$SCRIPT_DIR/tools/verifier_ablation.py" \
            --self-test --observe-log "$ABLATION_LOG" || exit 1
        check_phase "verifier ablation"    python3 "$SCRIPT_DIR/tools/verifier_ablation.py" \
            --gate --observe-log "$ABLATION_LOG" || exit 1
    }
    ck_l015_grid() {
        # How many use-after-frees the lifetime checker accepts, measured (#370):
        # a generated free x use x value x path grid whose verdicts are derived by
        # executing each program's tree, every disagreement listed by cell id in
        # tools/l015_grid.known with the issue it waits on. A new false negative,
        # and a listed one that was fixed, both fail. `--full` adds the ASan run
        # that confirms every verdict; R84 is its report.
        echo -e "\033[36mChecking the lifetime checker against the generated use-after-free grid...\033[0m"
        # Every tool that takes a program's truth from a run builds it in
        # tools/asan_truth.py, by gcc and by clang, and reads the runs by one
        # rule; its self-test is a program one build alone calls clean (#1372).
        check_phase "truth by execution self-test" python3 "$SCRIPT_DIR/tools/asan_truth.py" --self-test || exit 1
        # The lifetime model in the compiler (BLITZ_LC_MODEL=1) against each
        # program's truth: every difference a row of
        # tools/lc_model.known with its cause and its issue, but an unsafe program
        # the model accepts, which no row can list.
        check_phase "lifetime model"       python3 "$SCRIPT_DIR/tools/lc_model_gate.py" "$BUILD_DIR/blitzc" || exit 1
        # What a group's walk depends on is what it noted (src/lcm_ask.blz): each
        # is walked again by its notes alone, and each kind of note is withheld
        # in turn from a program that needs it.
        check_phase "lifetime model by its notes" python3 "$SCRIPT_DIR/tools/lc_model_again.py" "$BUILD_DIR/blitzc" || exit 1
        # The same model over the grid's cells: their truth is the verdict the grid
        # derives, which ck_ptr_grid holds to a run of every cell.
        check_phase "lifetime model grid"  python3 "$SCRIPT_DIR/tools/lc_model_gate.py" --grid "$BUILD_DIR/blitzc" || exit 1
        # The tool that measures what share of unsafe programs the model accepts
        # is run by hand; here it only answers its own questions: programs whose
        # truth is known, and the conditions on made-up counts.
        check_phase "lifetime convergence self-test" python3 "$SCRIPT_DIR/tools/lc_model_convergence.py" --self-test || exit 1
        # A reviewer's kit takes its truth from that tool: its self-test fails if
        # it holds a list of its own, or reads a new hole, NOT-JUDGED or its
        # cache wrongly (docs/ai/skills/12_review_by_execution.md).
        check_phase "review kit self-test" python3 "$SCRIPT_DIR/tools/review_kit.py" --self-test || exit 1
        check_phase "l015 grid"           python3 "$SCRIPT_DIR/tools/l015_grid.py" || exit 1
        # The soundness programs outside the grid (an issue's reproduction, a
        # hole a note names), each a row of tools/l015_soundness.known with its
        # issue: an accepted one must still be accepted and its issue open, a
        # rejected one pinned by a `rejects` block of test/.
        check_phase "l015 soundness rows"  python3 "$SCRIPT_DIR/tools/l015_soundness.py" || exit 1
    }
    ck_tc_grid() {
        # Where the typechecker never asks a rule it already has, measured
        # (#978): a generated position x defect x value-form grid, one program
        # per cell plus its right-typed control, each bucketed by what the
        # compiler, the C compiler and the run do with it. Every cell not
        # rejected with a code is listed in tools/tc_position_grid.known with
        # the issue it waits on; a cell that leaves its bucket, either way,
        # fails. Here every cell, each control typechecked only (`--fast`);
        # the weekly job (.github/workflows/tc-grid-weekly.yml) also links and
        # runs every control.
        echo -e "\033[36mChecking the typechecker position grid...\033[0m"
        check_phase "tc position grid"     python3 "$SCRIPT_DIR/tools/tc_position_grid.py" --fast --gate --jobs "${BLITZ_TEST_JOBS:-4}" || exit 1
    }
    ck_closure_forms() {
        # A closure's types and the receiver dot may be left out (#1813), and
        # leaving them out changes nothing: every spelling of each generated call
        # must emit the C the fully written one emits, and every refused program
        # keep its diagnostics. tools/closure_forms_grid.py says what that decides
        # and what it does not. A planted difference must be reported first.
        echo -e "\033[36mChecking that every spelling of a closure call is one program...\033[0m"
        check_phase "closure forms self-test" python3 "$SCRIPT_DIR/tools/closure_forms_grid.py" --self-test --jobs "${BLITZ_TEST_JOBS:-4}" || exit 1
        check_phase "closure forms"       python3 "$SCRIPT_DIR/tools/closure_forms_grid.py" --jobs "${BLITZ_TEST_JOBS:-4}" || exit 1
    }
    ck_ptr_grid() {
        # The net under L015, measured on the same grid: with the lifetime family
        # off, every unsafe cell must STOP in the build `blz run` makes (a pointer
        # into an arena is checked at every dereference; lib/preamble.h, "Pointer
        # tags") and every safe one must print the same there as in a build
        # without the tags. A cell that does not is listed in
        # tools/ptr_tags_grid.known with what it is.
        echo -e "\033[36mChecking that the checked build stops the grid's use-after-frees and no safe program...\033[0m"
        check_phase "pointer-tag grid"     python3 "$SCRIPT_DIR/tools/ptr_tags_grid.py" || exit 1
    }
    ck_l015_alias() {
        # L015 reads every value whole, which is sound only if every way two
        # names reach one place is seen. Random programs over aliasing types with
        # branches, loops and exits; every program the compiler ACCEPTS is run
        # with the checks ablated, on every input, and must read no freed memory.
        # One sample of each family: places with two names, and conditions over
        # bindings the body writes. tools/l015_alias_fuzz.py says what it
        # generates and how each sample is shown to decide something.
        echo -e "\033[36mChecking that the lifetime checker accepts no use-after-free through an alias...\033[0m"
        check_phase "l015 alias fuzz"      python3 "$SCRIPT_DIR/tools/l015_alias_fuzz.py" || exit 1
    }
    ck_l015_carry() {
        # A loop body and a closure body run again, and are left by more ways than
        # their end: what a run takes is held at the top of the next and on every
        # way out (#612). The grid holds each of those ways
        # as one written cell; this draws programs that cross them. Every program
        # the compiler ACCEPTS is run with the checks ablated, on every input, and
        # must read no freed memory. tools/l015_carry_fuzz.py says what it
        # generates and how the sample is shown to decide something.
        echo -e "\033[36mChecking that the lifetime checker accepts no use-after-free a loop's runs make...\033[0m"
        check_phase "l015 carry fuzz"      python3 "$SCRIPT_DIR/tools/l015_carry_fuzz.py" || exit 1
    }
    ck_json_ident() {
        # Every JSON document Blitz writes names the tool and version. Behavioural,
        # not a source scan: the protocol has no envelope type to key on, so this
        # runs each JSON-emitting command and reads .tool off the OUTPUT. Runs after
        # rebuild because it needs the freshly built compiler.
        echo -e "\033[36mChecking that every JSON response names its producer...\033[0m"
        CHECK_TP=$(date +%s)
        if [ ! -x "$SCRIPT_DIR/tools/lint_json_ident.sh" ]; then
            echo -e "\033[31m✗ tools/lint_json_ident.sh is missing or not executable\033[0m"
            exit 1
        fi
        if ! "$SCRIPT_DIR/tools/lint_json_ident.sh"; then
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	json ident
    "
    }
    ck_error_paths() {
        # Work that exists only to word a diagnostic (the foreign-prior table, the
        # std/ scans, the near-miss searches) must never run for a program that has
        # none. Behavioural, like the one above: every .blz that is ours is compiled
        # with the error-path trace on, and a clean compilation that traced anything
        # fails. Each marker must be reached by a control, so the gate cannot go
        # quiet. tools/lint_error_path.sh says why.
        echo -e "\033[36mChecking that a clean compilation enters no error path...\033[0m"
        CHECK_TP=$(date +%s)
        if ! "$SCRIPT_DIR/tools/lint_error_path.sh"; then
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	error paths
    "
    }
    ck_effect_edges() {
        # Every call the emitted C makes on a function's behalf must be an edge of
        # the effect checks — a Show dispatch, an invariant check, a cleanup an
        # arena operation runs. Behavioural: every .blz that is ours is compiled
        # with the edge trace on and its C is read back. tools/lint_effect_edges.sh
        # says why, and proves on a control that it sees a missing edge.
        echo -e "\033[36mChecking that every emitted call is an edge of the effect checks...\033[0m"
        CHECK_TP=$(date +%s)
        if ! "$SCRIPT_DIR/tools/lint_effect_edges.sh"; then
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	effect edges
    "
    }
    ck_types_again() {
        # Every type that a node keeps, worked out once more and compared
        # (tools/types_again.sh): read off the corpus pass, with each place that takes
        # a type back shown to be told when it doesn't.
        echo -e "\033[36mChecking that a kept type is the one that working it out again gives...\033[0m"
        CHECK_TP=$(date +%s)
        if ! "$SCRIPT_DIR/tools/types_again.sh"; then
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	kept types
    "
    }
    ck_vir_addr() {
        # Every address the emitted C takes, against the lowered form the lifetime
        # model reads (#899): one the C keeps and the form does not state is a
        # pointer the model never sees. Reads the corpus pass (each compile ran with
        # BLITZ_VIR=addr) and gcc's GIMPLE of each program's C; a quick check takes
        # one program in ten, and every one that the branch changed. tools/vir_addr.py says the rule and what it does not
        # see, and proves on a fixture that it misses each address taken away.
        # First the names of what it states: a closure's instance is named by its
        # template and its closures, and by nothing else of the program.
        echo -e "\033[36mChecking that the lowered form states every address the emitted C takes...\033[0m"
        python3 "$SCRIPT_DIR/tools/instance_names.py" "$BUILD_DIR/blitzc" || exit 1
        check_phase "addresses of the lowered form" python3 "$SCRIPT_DIR/tools/vir_addr.py" \
            --blitzc "$BUILD_DIR/blitzc" ${CHECK_QUICK:+--sample 10} || exit 1
    }
    ck_vir_runs() {
        # What a program does when it runs, against the lowered form that the
        # verifiers read (#1935): the calls of each activation are a path of its
        # body, and each branch that the form settles takes that side. A sample
        # under one seed; the whole tree weekly (vir-runs-weekly.yml).
        echo -e "\033[36mChecking that the lowered form does what the program does...\033[0m"
        check_phase "runs of the lowered form" python3 "$SCRIPT_DIR/tools/vir_runs.py" \
            --blitzc "$BUILD_DIR/blitzc" ${CHECK_QUICK:+--programs 20 --drawn 10 --changed} || exit 1
    }
    ck_wasm() {
        # A program built for wasm32-wasip1 is checked against a runtime that
        # leaves out what WASI cannot build. What it leaves out must be exactly
        # what the effects the target lacks reach, or a call passes the compiler
        # and fails in clang. tools/lint_wasm_target.sh says why, proves on a
        # control that it can fire, and builds and runs one program for the target.
        echo -e "\033[36mChecking the wasm32-wasip1 target against its runtime...\033[0m"
        CHECK_TP=$(date +%s)
        if ! blz_or_unchecked "$SCRIPT_DIR/tools/lint_wasm_target.sh"; then
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	wasm target
    "
    }
    ck_i32() {
        # Every program in test/ that the suite compiles also compiles and links
        # with `gcc -m32 -fwrapv`, and the overflow, shift, contract and
        # loop-verifier tests run under -m32 with x86-64's exact output (#537).
        echo -e "\033[36mChecking the 32-bit target (gcc -m32 -fwrapv) against test/...\033[0m"
        CHECK_TP=$(date +%s)
        if ! blz_or_unchecked "$SCRIPT_DIR/tools/lint_i32_target.sh" --self-test || ! blz_or_unchecked "$SCRIPT_DIR/tools/lint_i32_target.sh"; then
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	i32 target
    "
    }
    ck_fp() {
        # A float program prints the same bits at -O0 and -O3 and on an FMA
        # target: the C compiler never fuses `a * b + c` (-ffp-contract=off in
        # BLZ_CSEM, #754). tools/lint_fp_contract.sh says why, proves on a fused
        # build that it can fire, and says what it could not look at (tools/unchecked.sh).
        echo -e "\033[36mChecking float results are the same in every build (fp contraction)...\033[0m"
        CHECK_TP=$(date +%s)
        if ! blz_or_unchecked "$SCRIPT_DIR/tools/lint_fp_contract.sh"; then
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	fp contraction
    "
    }
    ck_claims() {
        # The sentences of the documents and what shows each (tools/claims/,
        # #2152): the tool's own tests, where every rule has a case that must
        # fail, and then the check of this tree. Both are the tool built by the
        # compiler under test.
        echo -e "\033[36mChecking the claims in the documents...\033[0m"
        CHECK_TP=$(date +%s)
        if ! "$SCRIPT_DIR/tools/claims.sh" --self-test || ! "$SCRIPT_DIR/tools/claims.sh" check; then
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	claims
"
    }
    ck_unkept_self() {
        # Every free src/ and std/ write `unkept(...)` was read by the
        # dangling-pointer scan, ran there, and left no word pointing into what it
        # gave up (tools/unkept_scan.tsv, written by tools/dangle_scan.sh --corpus).
        check_phase "unkept scan self-test" "$SCRIPT_DIR/tools/unkept_scan.sh" --self-test
    }
    ck_dangle_self() {
        # The scan's own self-test, on THIS machine's C compiler: the weekly scan
        # runs it first and measures nothing when it fails, and a fixture that
        # passed only on the machine that wrote it (GCC 16) failed there on CI's
        # (GCC 15, #746) a week after it landed. Here it fails the pull request.
        check_phase "dangle scan self-test" "$SCRIPT_DIR/tools/dangle_scan.sh" --self-test
    }
    ck_unkept() {
        check_phase "unkept scan"           "$SCRIPT_DIR/tools/unkept_scan.sh" --check
    }
    # EVIDENCE(readme-check-covers): it compiles the blitz snippets of the docs
    # EVIDENCE(contrib-check): it compiles the blitz snippets of the docs
    # EVIDENCE(tour-compiled): blz check compiles the blitz snippets of the docs
    ck_doc_snippets() {
        # Doc snippets: every ```blitz block in the enforced docs must compile
        # (front end + gcc), and every ```blitz,fails block must NOT. Docs are the
        # only ground truth an agent has, so a snippet that has never compiled is a
        # defect, not a typo.
        echo -e "\033[36mCompiling documentation snippets...\033[0m"
        CHECK_TP=$(date +%s)
        if ! "$SCRIPT_DIR/tools/doc_snippets.sh"; then
            echo -e "\033[31m✗ doc-snippet check failed — fix the snippet, or mark a deliberately-illegal example \`\`\`blitz,fails\033[0m"
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	doc snippets
    "
    }
    # EVIDENCE(readme-check-covers): it runs the console transcripts of the docs
    # EVIDENCE(readme-transcripts-run): blz check runs the transcripts and stops where one differs
    # EVIDENCE(tour-compiled): blz check runs the console transcripts of the docs
    ck_doc_console() {
        # Doc transcripts: compiling a snippet says nothing about the output a doc
        # claims for it, so every ```console block is run and compared.
        echo -e "\033[36mRunning documentation transcripts...\033[0m"
        CHECK_TP=$(date +%s)
        if ! "$SCRIPT_DIR/tools/doc_console.sh" --self-test || ! "$SCRIPT_DIR/tools/doc_console.sh"; then
            echo -e "\033[31m✗ doc-console check failed — the doc must say what the program really prints\033[0m"
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	doc console
    "
    }
    ck_shipped() {
        # Shipped .blz: every one must reach a linked binary, the whole repo
        # included by default (tools/shipped_blz.sh says what is excluded and why,
        # and how it reads the compile off the corpus pass above).
        echo -e "\033[36mCompiling shipped .blz...\033[0m"
        check_phase "shipped .blz"         env BLZ_CWARN="$BLZ_CWARN" "$SCRIPT_DIR/tools/shipped_blz.sh" "$SCRIPT_DIR/build/blitzc" || exit 1
    }
    ck_symbol() {
        # The symbol probe (tools/symbol_probe.sh): every name each emitted program
        # uses in call, type or field position resolves to a registry codegen owns.
        # Zero keeps "a stage emits before it has resolved" closed as a class rather
        # than one GCC escape at a time; its non-vacuity runs in the suite
        # (test/api_test_symbol_probe.sh).
        echo -e "\033[36mRunning the symbol probe over every emitted program...\033[0m"
        CHECK_TP=$(date +%s)
        if ! "$SCRIPT_DIR/tools/symbol_probe.sh"; then
            echo -e "\033[31m✗ an emitted name resolves to no registry codegen owns — register what codegen synthesizes, or report the unresolved case with a code\033[0m"
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	symbol probe
    "
    }
    ck_shadow() {
        # The shadow probe (tools/shadow_probe.sh): every binding is written under
        # the C name its declaration was given (TC_name_binding). Compiled with
        # every binding renamed, an emission site that writes a lexeme where the
        # C name belongs names an undeclared identifier — the site that, in a
        # program that shadows, reads the binding the name shadows. The binding
        # probe rides on the same compile: every use of a local binding carries
        # the binding's identity (ASTNode.binding_id), which the range passes and
        # the lifetime checker key their facts by.
        echo -e "\033[36mRunning the shadow probe (and the binding probe) over every program...\033[0m"
        CHECK_TP=$(date +%s)
        if ! "$SCRIPT_DIR/tools/shadow_probe.sh" "$BUILD_DIR/blitzc"; then
            echo -e "\033[31m✗ an emission site writes a binding's lexeme where its C name belongs — write ASTNode_c_name there; or a use of a local binding carries no binding id — resolve it where the typechecker meets it (Symbol_resolve_binding)\033[0m"
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	shadow probe
    "
    }
    # EVIDENCE(ros-check): blz check runs the Rosetta corpus
    # EVIDENCE(ros-fails): a corpus that fails fails the check
    # EVIDENCE(readme-check-covers): it runs the Rosetta corpus
    # EVIDENCE(contrib-check): it runs the Rosetta corpus
    ck_rosetta() {
        # The Rosetta corpus (tools/rosetta.sh). Every entry compiles, runs, prints
        # its pinned output and matches its checked-in certificate; every
        # counterexample is rejected with its code at its line; and the corpus covers
        # every canonical idiom in this repo's docs/ai/IDIOMS.md and every diagnostic code
        # those idioms name. The self-test runs first and damages a copy four ways,
        # because a gate nobody has watched fail is worse than none.
        echo -e "\033[36mRunning the Rosetta corpus...\033[0m"
        CHECK_TP=$(date +%s)
        if ! BLZ_CWARN="$BLZ_CWARN" "$SCRIPT_DIR/tools/rosetta.sh" --self-test; then
            exit 1
        fi
        if ! BLZ_CWARN="$BLZ_CWARN" "$SCRIPT_DIR/tools/rosetta.sh"; then
            echo -e "\033[31m✗ the Rosetta corpus failed — fix the entry, or \`blz rosetta --regen <entry>\` after reviewing a certificate change\033[0m"
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	rosetta corpus
    "
    }
    ck_ai_audit() {
        # The AI-audit prompts (benchmark/ai_audit/). Each prompt has a reference
        # answer in ref/ that follows its constraints exactly, graded by the same
        # classifier a model's response is: compiled, run, and diffed against the
        # prompt's expected output. A prompt whose reference fails asks for a
        # language that no longer exists (`performs io`, `print_int`), so every run
        # against it scores the prompt; this keeps a retirement from doing that
        # silently.
        echo -e "\033[36mChecking every AI-audit prompt is answerable...\033[0m"
        CHECK_TP=$(date +%s)
        AUDIT_LOG="$(mktemp "${TMPDIR:-/tmp}/blitz_audit.XXXXXX")"
        BLZ_SCRATCH+=("$AUDIT_LOG")
        if ! "$SCRIPT_DIR/benchmark/ai_audit/classify.sh" --refs > "$AUDIT_LOG" 2>&1; then
            grep -vE '	PASS	' "$AUDIT_LOG"
            rm -f "$AUDIT_LOG"
            echo -e "\033[31m✗ an AI-audit prompt has no passing reference — update the prompt to the current language (and its ref/ answer), or add the missing answer\033[0m"
            exit 1
        fi
        tail -n 1 "$AUDIT_LOG"
        rm -f "$AUDIT_LOG"
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	ai_audit prompts
    "
    }
    ck_contain() {
        # The seccomp allowlist each contained binary installs is derived from the
        # system-call families its leaves declare (R73 §3.3). Measured, not
        # assumed: every program of the suite and the corpus runs under `strace -f`,
        # and a call the filter refused that is not refused by design fails here.
        # Skipped, saying so, where strace is not installed
        # (tools/contain_syscalls.sh says how, and proves itself non-vacuous).
        echo -e "\033[36mMeasuring the seccomp allowlist against the suite and the corpus...\033[0m"
        CHECK_TP=$(date +%s)
        if ! blz_or_unchecked "$SCRIPT_DIR/tools/contain_syscalls.sh" --self-test || ! blz_or_unchecked "$SCRIPT_DIR/tools/contain_syscalls.sh"; then
            exit 1
        fi
        CHECK_PHASES="${CHECK_PHASES}$(( $(date +%s) - CHECK_TP ))	contain syscalls
    "

        # Health: proactive warnings before REFACTOR_NOTES triggers fire.
        # Every field a core struct's body declares counts; the thresholds below and
        # the file-size triggers are docs/ai/AGENT_WORKFLOW.md §1.5 and §1.6, so a
        # number changed here is changed there in the same commit.
    }

    CHECK_KNOWN="rebuild corpus lint-docs lint-tools lint-preamble lint-stdlib src-cert emission ablation l015-grid tc-grid closure-forms ptr-grid l015-alias l015-carry json-ident error-paths effect-edges types-again vir-addr vir-runs wasm i32 fp claims unkept-self dangle-self unkept doc-snippets doc-console shipped symbol shadow rosetta ai-audit contain"
    python3 "$SCRIPT_DIR/tools/check_order.py" --self-test || exit 1
    CHECK_PLAN=$(python3 "$SCRIPT_DIR/tools/check_order.py" --plan) || exit 1
    echo -e "\033[36mPhase order (tools/check_order.py): $CHECK_PLAN\033[0m"
    # The plan names every phase this check has, once, and no other.
    if [ "$(tr ' ' '\n' <<< "$CHECK_PLAN" | sort | tr '\n' ' ')" != "$(tr ' ' '\n' <<< "$CHECK_KNOWN" | sort | tr '\n' ' ')" ]; then
        echo -e "\033[31m✗ tools/check_order.tsv and blitz.sh's check name different phases:\033[0m"
        echo "    plan:  $CHECK_PLAN"
        echo "    check: $CHECK_KNOWN"
        exit 1
    fi
    # The phases that read the runtime's header precompiled where they could read
    # its text (tools/pch.sh) note the compiler they asked. The object was
    # measured to be the same for the compilers of tools/pch_same.tsv, and for no
    # other: tools/pch_same.py --used holds the note to that record.
    export BLZ_PCH_USED="$BUILD_DIR/pch_used.tsv"
    : > "$BLZ_PCH_USED"
    pch_measured() { python3 "$SCRIPT_DIR/tools/pch_same.py" --used "$BLZ_PCH_USED"; }

    # ── `blz check --quick`: the cheap phases, each to its end ──────────────
    # A check stops at its first red phase, so a tree with three defects costs
    # three checks, and one in a phase that takes seconds is met after the ones
    # that take minutes (#1562). This runs the plan's phases that cost at most
    # the limit, with the compiler at hand, and reports every one that fails.
    # Which they are is read off tools/check_order.tsv (check_order.py --quick).
    # It is not the gate: it rebuilds nothing, runs no suite and leaves phases out.
    # `--only=<phases>` runs the ones named the same way, with the phases they
    # read: each in the environment this script gives it, which a tool run by
    # hand does not have (its C compiler, say).
    if [ -n "$CHECK_QUICK$CHECK_ONLY" ]; then
        if [ ! -x "$BUILD_DIR/blitzc" ]; then
            echo -e "\033[31m✗ no compiler at build/blitzc — run \`blz rebuild\` first\033[0m"
            exit 1
        fi
        if [ -n "$CHECK_ONLY" ]; then QUICK_BY=(--only "$CHECK_ONLY"); else QUICK_BY=(--quick "$CHECK_QUICK"); fi
        QUICK_PLAN=$(python3 "$SCRIPT_DIR/tools/check_order.py" "${QUICK_BY[@]}") || exit 1
        QUICK_LEFT=$(comm -23 <(tr ' ' '\n' <<< "$CHECK_PLAN" | sort) <(tr ' ' '\n' <<< "$QUICK_PLAN" | sort) | tr '\n' ' ')
        QUICK_STALE=$(find "$SCRIPT_DIR/src" "$SCRIPT_DIR/std" "$SCRIPT_DIR/lib" -type f \( -name '*.blz' -o -name '*.h' \) -newer "$BUILD_DIR/blitzc" -print -quit)
        QUICK_RED=""; QUICK_TABLE=""
        for ck in $QUICK_PLAN; do
            echo -e "\033[2m▸ check phase: $ck\033[0m"
            QUICK_T=$(date +%s); QUICK_U=$(wc -l < "$BLITZ_UNCHECKED")
            # In a subshell with errexit on, and outside any condition, which
            # would turn it off inside: the phase stops where a check's would.
            set +e
            ( set -e; "ck_${ck//-/_}" )
            QUICK_RC=$?
            set -e
            # What the corpus phase hands the ones that read it, lost with its subshell.
            if [ "$ck" = corpus ] && [ "$QUICK_RC" -eq 0 ]; then export BLITZ_CORPUS_EMIT="$BUILD_DIR/corpus_emit"; fi
            if [ "$QUICK_RC" -eq 0 ]; then QUICK_SAID="ok"; else QUICK_SAID="FAILED"; QUICK_RED="$QUICK_RED $ck"; fi
            [ "$QUICK_RC" -ne 0 ] || [ "$(wc -l < "$BLITZ_UNCHECKED")" -eq "$QUICK_U" ] || QUICK_SAID="NOT CHECKED, or not whole"
            QUICK_TABLE="${QUICK_TABLE}$(printf '  %5ss  %-14s %s' "$(( $(date +%s) - QUICK_T ))" "$ck" "$QUICK_SAID")
"
        done
        pch_measured || QUICK_RED="$QUICK_RED precompiled-header"
        echo -e "\033[36m══════ blitz check ${QUICK_BY[0]} ══════\033[0m"
        printf '%s' "$QUICK_TABLE"
        echo "  not run: $QUICK_LEFT"
        if [ -n "$QUICK_STALE" ]; then
            echo -e "\033[33m  WARN: ${QUICK_STALE#"$SCRIPT_DIR"/} is newer than the compiler these phases judged with: \`blz rebuild\` first\033[0m"
        fi
        QUICK_RC=0
        if [ -n "$QUICK_RED" ]; then
            echo -e "\033[31m✗ failed:$QUICK_RED\033[0m"
            QUICK_RC=1
        fi
        if blz_unchecked_said && [ "$QUICK_RC" -eq 0 ]; then QUICK_RC=3; fi
        if [ -n "$CHECK_ONLY" ]; then
            echo -e "\033[33mOnly this ran: $QUICK_PLAN. It is not the gate, and passing it is no check of the tree: \`blz check\` is.\033[0m"
            exit "$QUICK_RC"
        fi
        [ "$QUICK_RC" -eq 0 ] || exit "$QUICK_RC"
        echo "The phases above pass. This is not the gate: \`blz check\` is."
        exit 0
    fi

    for ck in $CHECK_PLAN; do
        echo -e "\033[2m▸ check phase: $ck\033[0m"
        # BLITZ_RED_FILE=<file>: where a caller reads what a red check stopped
        # at, without reading the log: `phase <id>` here, and `test <name>` under
        # it for each test of the suite that failed (blz_red_test). Written
        # before the phase runs, so one that is killed is named too. The merge
        # train asks that one step of each pull request alone
        # (.github/scripts/merge_train.sh, alone_red).
        [ -z "${BLITZ_RED_FILE:-}" ] || echo "phase $ck" > "$BLITZ_RED_FILE"
        "ck_${ck//-/_}"
    done
    [ -z "${BLITZ_RED_FILE:-}" ] || : > "$BLITZ_RED_FILE"
    pch_measured

    echo -e "\033[36mHealth check (per-struct field budgets and file sizes)...\033[0m"
    HEALTH_WARN=0

    # The declaration may carry a `pub` visibility prefix. A count of 0 is
    # treated as a HARD failure rather than a pass: these structs exist by
    # construction, so zero means the pattern stopped matching, and a budget
    # check that silently stops measuring reports "within targets" forever.
    # That is exactly what happened when `pub` landed and the anchor was still
    # `^struct` — the budgets read 0/55, 0/42, 0/18 and passed.
    count_struct_fields() {
        awk -v target="$1" '
            $0 ~ "^(pub[[:space:]]+)?struct "target"([[:space:]]|$)" { flag=1; next }
            flag && /^end[[:space:]]*$/ { flag=0 }
            flag && /^[[:space:]]+[a-zA-Z_][a-zA-Z0-9_]*:/ { count++ }
            END { print count+0 }
        ' "$2"
    }

    require_nonzero_fields() {
        if [ "$2" -eq 0 ]; then
            echo -e "\033[31m  ✗ health check found 0 fields in struct $1 — the pattern stopped matching, so the budget is not being measured.\033[0m"
            return 1
        fi
        return 0
    }

    tc_fields=$(count_struct_fields "TypeChecker" "$SCRIPT_DIR/src/typechecker.blz")
    cg_fields=$(count_struct_fields "CodeGen"     "$SCRIPT_DIR/src/codegen.blz")
    pr_fields=$(count_struct_fields "Parser"      "$SCRIPT_DIR/src/parser.blz")

    HEALTH_BLIND=0
    require_nonzero_fields "TypeChecker" "$tc_fields" || HEALTH_BLIND=1
    require_nonzero_fields "CodeGen"     "$cg_fields" || HEALTH_BLIND=1
    require_nonzero_fields "Parser"      "$pr_fields" || HEALTH_BLIND=1
    if [ "$HEALTH_BLIND" -eq 1 ]; then
        return 1
    fi

    if [ "$tc_fields" -gt 55 ]; then
        echo -e "\033[33m  WARN: TypeChecker has $tc_fields fields (>55). Extract a sub-registry — see AGENT_WORKFLOW §1.5.\033[0m"
        HEALTH_WARN=1
    fi
    if [ "$cg_fields" -gt 42 ]; then
        echo -e "\033[33m  WARN: CodeGen has $cg_fields fields (>42). Extract a sub-struct — see AGENT_WORKFLOW §1.5.\033[0m"
        HEALTH_WARN=1
    fi
    if [ "$pr_fields" -gt 18 ]; then
        echo -e "\033[33m  WARN: Parser has $pr_fields fields (>18). Extract a sub-struct — see AGENT_WORKFLOW §1.5.\033[0m"
        HEALTH_WARN=1
    fi

    # Count source lines of CODE — exclude blank lines, //-comment lines, and
    # inert @doc(...) annotation blocks. The size trigger is a proxy for code
    # volume (cohesion / navigation load), NOT documentation; counting @doc or
    # comments would perversely penalize the annotations we want authors to add.
    count_sloc() { awk '
        { t=$0; sub(/^[ \t]+/,"",t)
          if (indoc) { if (t ~ /^\)/) indoc=0; next }
          if (t ~ /^@doc\(/) { if (t ~ /\)[ \t]*$/) next; indoc=1; next }
          if (t=="") next
          if (t ~ /^\/\//) next
          n++ }
        END { print n+0 }' "$1"; }
    cg_lines=$(count_sloc "$SCRIPT_DIR/src/codegen.blz")
    pr_lines=$(count_sloc "$SCRIPT_DIR/src/parser.blz")
    tc_lines=$(count_sloc "$SCRIPT_DIR/src/typechecker.blz")

    if [ "$cg_lines" -gt 2200 ]; then
        echo -e "\033[33m  WARN: codegen.blz is $cg_lines code lines (SLOC, excl. comments/@doc; >2200, hard trigger 2500). Scope a FRESH cohesion carve per REFACTOR_NOTES (do NOT blindly move visit_expr/visit_stmt; candidates to re-verify: f-string emission cluster, ?/?? lowering arms).\033[0m"
        HEALTH_WARN=1
    fi
    if [ "$pr_lines" -gt 1900 ]; then
        echo -e "\033[33m  WARN: parser.blz is $pr_lines code lines (SLOC, excl. comments/@doc; >1900). Consider splitting parser_decl/parser_stmt.\033[0m"
        HEALTH_WARN=1
    fi
    if [ "$tc_lines" -gt 1500 ]; then
        echo -e "\033[33m  WARN: typechecker.blz is $tc_lines code lines (SLOC, excl. comments/@doc; >1500). Time to split out a module — see scope.blz/tc_hints.blz precedents.\033[0m"
        HEALTH_WARN=1
    fi

    if [ "$HEALTH_WARN" -eq 0 ]; then
        echo -e "\033[32m  ✅ Field budgets and file sizes within targets (TC=$tc_fields/55, CG=$cg_fields/42, PR=$pr_fields/18; SLOC codegen=$cg_lines/2200, parser=$pr_lines/1900, typechecker=$tc_lines/1500).\033[0m"
    fi

    # ── Timing summary. ─────────────────────────────────────────────────────
    # Sorted slowest-first: the reason to print this at all is to answer "what
    # do I wait on", and that is the top line. The health check and the GR#8
    # gate are not timed — both are sub-second, and a row reading `0s` is noise
    # that makes the rows that matter harder to find.
    CHECK_TOTAL=$(( $(date +%s) - CHECK_T0 ))
    echo -e "\033[36mTiming (wall clock, $(nproc 2>/dev/null || echo '?') cores):\033[0m"   # fanout: a report, not a width
    printf '%s' "$CHECK_PHASES" | sort -rn | while IFS="$(printf '\t')" read -r secs label; do
        [ -n "$label" ] || continue
        printf '  %4ds  %s\n' "$secs" "$label"
    done
    printf '  \033[1m%4ds  TOTAL\033[0m\n' "$CHECK_TOTAL"

    if blz_unchecked_said; then
        echo -e "\033[33m══════ Nothing failed, and not everything was checked: this is no pass ══════\033[0m"
        exit 3
    fi
    echo -e "\033[32m══════ All checks passed ══════\033[0m"
    exit 0
fi

if $IS_VERIFY; then
    if [ -z "$INPUT_FILE" ]; then
        ! $HAS_JSON || blz_usage_fail "No input file provided"
        echo -e "\033[31mUsage: blz verify <file.blz> [--json]\033[0m"
        exit 1
    fi
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    [ -f "$BLITZC" ] || blz_usage_fail "blitzc not found in build/"

    VERIFY_ARGS=("verify" "$INPUT_FILE")
    $HAS_JSON && VERIFY_ARGS+=("--json")
    [ ${#EXTRA_FLAGS[@]} -gt 0 ] && VERIFY_ARGS+=("${EXTRA_FLAGS[@]}")

    "$SCRIPT_DIR/tools/blzc.sh" "$BLITZC" "${VERIFY_ARGS[@]}"
    exit $?
fi

if $IS_TESTGEN; then
    if [ -z "$INPUT_FILE" ]; then
        ! $HAS_JSON || blz_usage_fail "No input file provided"
        echo -e "\033[31mUsage: blz testgen <file.blz> [output.blz] [--json]\033[0m"
        exit 1
    fi
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    [ -f "$BLITZC" ] || blz_usage_fail "blitzc not found in build/"

    TESTGEN_ARGS=("testgen" "$INPUT_FILE")
    [ -n "$OUTPUT_FILE" ] && TESTGEN_ARGS+=("$OUTPUT_FILE")
    $HAS_JSON && TESTGEN_ARGS+=("--json")
    [ ${#EXTRA_FLAGS[@]} -gt 0 ] && TESTGEN_ARGS+=("${EXTRA_FLAGS[@]}")

    "$SCRIPT_DIR/tools/blzc.sh" "$BLITZC" "${TESTGEN_ARGS[@]}"
    exit $?
fi

if $IS_DOC; then
    if [ -z "$INPUT_FILE" ]; then
        ! $HAS_JSON || blz_usage_fail "No input file provided"
        echo -e "\033[31mUsage: blz doc <file.blz>\033[0m"
        exit 1
    fi
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    [ -f "$BLITZC" ] || blz_usage_fail "blitzc not found in build/"
    ! $HAS_JSON || EXTRA_FLAGS+=("--json")
    "$SCRIPT_DIR/tools/blzc.sh" "$BLITZC" doc "$INPUT_FILE" ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"}
    exit $?
fi

# ── How a generated .c becomes a test binary. ───────────────────────────
# One helper so the compile+link flags live in ONE place; every test uses
# exactly the same ones, which is what makes the optional cache below safe
# to key on.
#
# The compiler is the edit loop's ($BLZ_EDIT_CC, clang when installed): a
# test's C diagnostics are discarded (-w), so all that is asked of it is speed.
#
# Every compile reads the unit's prefix — through the runtime's include —
# precompiled (tools/pch.sh): a compiler reuses a .gch without re-reading the
# header, so one is used only while every file it was built from is unchanged
# — the check that makes a `#error` added to preamble.h visible, which a bare
# .gch hid (test/api_test_pch.sh).
#
# BLITZ_CCACHE=1 routes the COMPILE (not the link) through ccache. It is
# opt-in and off by default. ccache hashes the PREPROCESSED source, so a
# changed lib/preamble.h changes the hash and misses by construction; it
# takes no precompiled header (that needs ccache's PCH sloppiness, and the
# preprocessing it hashes is most of what a .gch saves). Splitting compile from link
# is what makes ccache apply at all: it does not cache a combined
# compile-and-link command, and reports neither a hit nor a miss for one.
#
# -pipe hands cc1's assembly to `as` through a pipe instead of a temp file:
# measured 7% off each test's gcc time, and the output is identical.
#
# $BLZ_CCHAIN (tools/stop_chain.sh): -g1 carries the emitted C's `#line` map
# into the binary, which is what lets the chain under a stop name .blz lines,
# and -DBLITZ_STOP_CHAIN builds the runtime half that records it (R70
# R1). Debug information changes no instruction.
# What the C asks about the program's bindings is asked beside it (blz_extern_asks in
# tools/cflags.sh), and without a yes there is no binary.
blz_cc() {                      # blz_cc <src.c> <out-bin>
    local src="$1" out="$2" rc=0
    # The precompiled preamble (tools/pch.sh) — not under ccache, which hashes
    # the preprocessed source and would need its PCH sloppiness to take one.
    local pch=""
    if [ -z "${BLZ_CCACHE:-}" ] && declare -F blz_pch_args > /dev/null; then
        pch=$(BLZ_PCH_USED= BLZ_PCH_UNITS= blz_pch_args "$BLZ_EDIT_CC" "$LIB_DIR" "$BUILD_DIR" "$src" $BLZ_CSEM $BLZ_CSIZE -O0 $BLZ_CCHAIN $BLZ_CRETIRE)
    fi
    blz_extern_asks "$pch" "$BLZ_EDIT_CC" "$src" ${BLZ_CSEM:?tools/cflags.sh was not sourced} $BLZ_CSIZE -I "$LIB_DIR" -O0 $BLZ_CCHAIN $BLZ_CRETIRE
    blz_cc_made "$src" "$out" "$pch" || rc=1
    blz_extern_answered $rc || { rm -f "$out"; rc=1; }
    return $rc
}
blz_cc_made() {                 # blz_cc_made <src.c> <out-bin> <pch>
    local src="$1" out="$2" pch="$3"
    if [ -n "${BLZ_CCACHE:-}" ]; then
        "$BLZ_CCACHE" "$BLZ_EDIT_CC" ${BLZ_CSEM:?tools/cflags.sh was not sourced} $BLZ_CSIZE -I "$LIB_DIR" -c "$src" -o "$out.o" -O0 $BLZ_CCHAIN $BLZ_CRETIRE -pipe -w || return 1
        "$BLZ_EDIT_CC" $BLZ_CSEM $BLZ_CSIZE "$out.o" -o "$out" -lm $(blz_extern_libs "$src") || { rm -f "$out.o"; return 1; }
        rm -f "$out.o"
        return 0
    fi
    local cc=("$BLZ_EDIT_CC" ${BLZ_CSEM:?tools/cflags.sh was not sourced} $BLZ_CSIZE -I "$LIB_DIR" "$src" -o "$out" -O0 $BLZ_CCHAIN $BLZ_CRETIRE -pipe -lm $(blz_extern_libs "$src") -w)
    if [ -z "$pch" ]; then "${cc[@]}"; else blz_pch_compile "$pch" "${cc[@]}"; fi
}

# blz_trace_file_begin: the trace file starts empty for this run. The compiler
# has already refused anything but a regular file (E_TRACE_FILE) and made it
# when it was absent, so this is a truncation of a file the compile has seen.
# A program run on its own (no launcher) appends instead: BLITZ_TRACE_FILE is
# read by the binary, and only the launcher starts a run from nothing.
blz_trace_file_begin() {
    [ -n "$TRACE_FILE" ] || return 0
    : > "$TRACE_FILE" || blz_usage_fail "E_TRACE_FILE: the trace file '$TRACE_FILE' cannot be emptied"
}

# blz_golden_of <file.blz>: print the golden that pins <file>'s stdout, or
# nothing when none applies. One rule for `test <file>` and the suite alike.
#
# A golden lives BESIDE the file it pins, in <dir>/golden/<name>.out — so a
# checkout's test/test_x.blz has test/golden/test_x.out, and a caller's own file
# has its own directory's golden/ or none. It used to be found by the file's
# basename inside this checkout's test/golden/, which made `test <file>` judge a
# user's program by whatever this repo's test of the same NAME prints.
#
# Only a file that does not self-assert has one: a file with `test` blocks
# states its expectations in assertEq, and pinning its report text too would
# be a second way to check the same thing (GR#6) that breaks whenever the
# reporter's wording changes. `// NO-GOLDEN: <reason>` opts a file out, for
# output that CANNOT be stable rather than output nobody bothered to pin — a
# pointer field rendered by @derive(Show) prints an address (ASLR moves it
# every run), and a spawn test's lines interleave by thread scheduling. The
# marker carries the reason so a future reader can tell "impossible to pin"
# from "not pinned yet".
blz_golden_of() {
    local file="$1" name
    grep -q '// NO-GOLDEN:' "$file" 2>/dev/null && return 0
    grep -qE '^test[[:space:]]+"' "$file" 2>/dev/null && return 0
    name=$(basename "$file")
    printf '%s\n' "$(dirname "$file")/golden/${name%.blz}.out"
}

# blz_golden_is <golden>: what judges a test's output: 0, a golden to read; 1, none;
# 2, one with a name that cannot be read — a folder, a link that leads nowhere, a
# folder of goldens that nobody may look into. That one is a failure: a test is
# never passed for want of what judges it.
blz_golden_is() {
    local golden="$1" dir="${1%/*}"
    [ -n "$golden" ] || return 1
    if [ -f "$golden" ] && [ -r "$golden" ]; then return 0; fi
    if [ -e "$golden" ] || [ -L "$golden" ]; then return 2; fi
    if [ -d "$dir" ]; then
        [ -x "$dir" ] || return 2
        return 1
    fi
    if [ -e "$dir" ] || [ -L "$dir" ]; then return 2; fi
    return 1
}

# A Ctrl-C that comes while bash waits for a command which then ends well is
# dropped: the next command runs. From blz_hold_interrupts on, one ends this
# script by the same signal whatever it was waiting for, up to
# blz_let_interrupts, where the program starts and it is the program's to answer.
blz_interrupted() {
    trap - INT TERM HUP
    # The question that runs beside the compile (blz_extern_asks) ends first, as the compile did.
    blz_extern_stopped
    kill -"$1" "$$"
}
blz_hold_interrupts() {
    trap 'blz_interrupted INT' INT
    trap 'blz_interrupted TERM' TERM
    trap 'blz_interrupted HUP' HUP
}
blz_let_interrupts() { trap - INT TERM HUP; }

BLZ_CCACHE=""
if [ "${BLITZ_CCACHE:-0}" = "1" ]; then
    if command -v ccache >/dev/null 2>&1; then
        BLZ_CCACHE="$(command -v ccache)"
    else
        echo -e "\033[33m  BLITZ_CCACHE=1 but ccache is not on PATH — compiling without it.\033[0m"
    fi
fi

# blz_install_shared <own-file> <shared-name>: put a run's own file at a name
# concurrent runs share, by a rename: a second name of the run's own (a link,
# or a copy where links fail), then `mv -f` onto the shared name. Never
# `ln -f` / `cp -f` onto the shared name itself, which writes through to
# whatever file holds that name at that moment — another run's.
blz_install_shared() {
    local own="$1" shared="$2" tmp="$2.install.$$"
    ln -f "$own" "$tmp" 2>/dev/null || cp -f "$own" "$tmp" || return 1
    mv -f "$tmp" "$shared"
}

if $IS_TEST && [ -n "$INPUT_FILE" ]; then
    # Single-file run: `blitz test <file.blz>` (Round 16). Compile the test file
    # (which emits the synthetic harness main) and run it; the harness exit code
    # + stdout drive pass/fail. Surfaces the reporter directly to the user.
    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    name=$(basename "$INPUT_FILE")
    # Emitted to a C file of this run's own ($$), linked from it, and only then
    # installed at the shared name build/test_c/<name>.single.c — the rule
    # `blz run` keeps for build/user_output.c. A shared path meant two
    # concurrent `blz test <file>` runs of files with the same basename (two
    # directories' run.blz) linked each other's C and ran the other program,
    # reporting its result as their own: a wrong PASS, not an error (#962).
    mkdir -p "$BUILD_DIR/test_c"
    single_c_shared="$BUILD_DIR/test_c/${name%.blz}.single.c"
    single_c="$BUILD_DIR/test_c/.${name%.blz}.single.$$.c"
    BLZ_SCRATCH+=("$single_c")
    single_golden=$(blz_golden_of "$INPUT_FILE")
    single_judged=0
    blz_golden_is "$single_golden" || single_judged=$?
    if [ "$single_judged" = 2 ]; then
        echo -e "  \033[31mFAIL $name (its golden ${single_golden#./} cannot be read)\033[0m"
        exit 1
    fi
    blz_hold_interrupts
    if ! blz_units_emit "$single_c" "$SCRIPT_DIR/tools/blzc.sh" "$BLITZC" run "$INPUT_FILE" $BLZ_CHECKED ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"}; then
        echo -e "  \033[31mFAIL $name (blitzc)\033[0m"
        exit 1
    fi
    mkdir -p "$PROGRAMS_DIR"
    testBin="$PROGRAMS_DIR/${name%.blz}.exe"
    # Linked, run and named (the chain under a stop) from a file of this run's
    # own, then installed at the shared name: a concurrent `blz test` of a file
    # of the same name rewrites build/programs/<name>.exe, and a chain named from it read
    # the other binary's debug information (as `blz run`'s did, $BIN_RUN).
    single_bin="$PROGRAMS_DIR/.${name%.blz}.run.$$.exe"
    if ! blz_units_cc "$single_c" "$single_bin" && ! blz_cc "$single_c" "$single_bin"; then
        rm -f "$single_bin"
        echo -e "  \033[31mFAIL $name ($BLZ_EDIT_CC)\033[0m"
        exit 1
    fi
    # Installed at the shared names by ONE RENAME each, never written through:
    # `ln -f` is an unlink and a link, and when a concurrent run links the
    # name in between, the fallback `cp -f` wrote this program into the inode
    # then at the shared name — the OTHER run's own binary, which it then ran
    # (#962). A second name of this run's own first, then `mv -f`, as `blz
    # run` installs build/programs/<name>.
    blz_install_shared "$single_bin" "$testBin"
    blz_install_shared "$single_c" "$single_c_shared"
    # Honour the golden too, so iterating on one file cannot report a pass the
    # suite would reject. Output is still shown live (tee) — the point of this
    # path is that the user SEES the reporter. The golden is the file's own
    # (blz_golden_of), named as the caller named the file.
    # (A name of this run's own, and no `$(mktemp)` from the link to the start: bash drops a Ctrl-C that comes while
    # it waits for a `$(…)`, trap or none, and the program would start after it.)
    single_out="${single_bin%.exe}.out"
    # The chain that reached each failed test's stop (R70 R1), read
    # from the side file once the reporter has finished.
    single_side="${single_bin%.exe}.stop"
    BLZ_SCRATCH+=("$single_out" "$single_side")
    : > "$single_side"
    # A failing run is an answer, not this script's own failure: under
    # `set -e` + pipefail the pipeline's status ended the script right here,
    # before the status was read.
    set +e
    blz_trace_file_begin
    blz_let_interrupts
    BLITZ_CRASH_FILE="$single_side" BLITZ_TRACE_FILE="$TRACE_FILE" BLITZ_TEST_TIMEOUT="$TEST_TIMEOUT" "$single_bin" | tee "$single_out"
    single_rc=${PIPESTATUS[0]}
    set -e
    blz_stop_chain "$single_bin" "$single_side" || true
    rm -f "$single_side" "$single_bin"
    if [ "$single_rc" -eq 0 ] && [ "$single_judged" = 0 ]; then
        if ! diff -q "$single_golden" "$single_out" >/dev/null 2>&1; then
            echo -e "  \033[31mFAIL $name (stdout differs from ${single_golden#./})\033[0m"
            diff "$single_golden" "$single_out" 2>/dev/null | head -10 | sed 's/^/      /' || true
            single_rc=1
        fi
    fi
    rm -f "$single_out"
    exit $single_rc
fi

if $IS_TEST; then
    [ -z "$BLZ_DRIVER" ] || blz_need_driver
    echo -e "\n\033[36mRunning Native Blitz Tests...\033[0m"
    passed=0
    # A failed test of the suite a `check` runs, for the caller that asked
    # (BLITZ_RED_FILE, below at the phases). No other suite's: a phase after the
    # rebuild may run one that is meant to fail.
    blz_red_test() {
        if [ -n "${BLITZ_RED_FILE:-}" ] && [ "${BLITZ_REBUILD_CHECKPOINT:-}" = 1 ]; then echo "test $1" >> "$BLITZ_RED_FILE"; fi
    }

    BLITZC="$BUILD_DIR/blitzc"
    [ -f "$BUILD_DIR/blitzc.exe" ] && BLITZC="$BUILD_DIR/blitzc.exe"
    # BLITZ_SUITE_COMPILER: the compiler the suite judges, when it is not this
    # checkout's build — `blz mutate --suite` runs the suite against a build of
    # the compiler that carries its mutants (src/mutate_suite.blz).
    if [ -n "${BLITZ_SUITE_COMPILER:-}" ]; then
        BLITZC="$BLITZ_SUITE_COMPILER"
    fi

    # A rebuild's suite and the gate after it ask the new compiler for its own C
    # four times: the first asker compiles, and the others are given its answer
    # (tools/self_emit.sh). It is this run's: made here, and gone with it.
    [ ! -f "$SCRIPT_DIR/tools/self_emit.sh" ] || . "$SCRIPT_DIR/tools/self_emit.sh"
    unset BLZ_SELF_ANSWER
    if [ "${BLITZ_REBUILD_CHECKPOINT:-}" = "1" ] && declare -F blz_self_emit > /dev/null; then
        BLZ_SELF_ANSWER="$(mktemp -d "${TMPDIR:-/tmp}/blitz_self_answer.XXXXXX")"
        BLZ_SCRATCH+=("$BLZ_SELF_ANSWER")
        export BLZ_SELF_ANSWER
    fi

    # Parallel suite: each test is fully independent — its own emitted C file
    # under build/test_c/ (the old shared build/output_test.c would race) and
    # its own .exe — so the loop fans out across cores with xargs -P. Workers
    # run in a fresh bash (no set -e inherited), always exit 0, and report
    # pass/fail via marker files in $RESULTS_DIR; the aggregation below is the
    # single source of truth for the exit code. Unlike the old sequential loop
    # (which stopped at the first failure), the whole suite runs and EVERY
    # failure is listed before exiting non-zero. Lines print in completion
    # order, not file order. The width is the jobs setting (BLITZ_TEST_JOBS=N,
    # else the cores) lowered to what the memory this suite may take holds at
    # one worker's measured peak — tools/fanout.sh (#708). A tree with no
    # tools/fanout.sh (a fixture's copy of this script) keeps the jobs setting.
    JOBS="${BLITZ_TEST_JOBS:-$(nproc 2>/dev/null || echo 4)}"   # fanout: the fixture tree's fallback below
    if [ -f "$SCRIPT_DIR/tools/fanout.sh" ]; then
        . "$SCRIPT_DIR/tools/fanout.sh"
        JOBS="$(BLITZ_FANOUT_COMPILER="$BLITZC" blz_fanout_jobs)"
    fi
    TEST_C_DIR="$BUILD_DIR/test_c"
    # Golden stdout for a program that asserts nothing (blz_golden_of), found
    # BESIDE the file. This tree has none: every positive test/test_*.blz is
    # `test` blocks (tools/lint_test_framework.sh), so test/golden/ is gone and
    # only a caller's own file can still have one. Regenerate with
    # BLITZ_GOLDEN_WRITE=1.
    RESULTS_DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_test_results.XXXXXX")
    BLZ_SCRATCH+=("$RESULTS_DIR")
    mkdir -p "$TEST_C_DIR" "$PROGRAMS_DIR"
    # Each worker's peak RSS — the largest of the compiler, gcc and the program
    # it runs one after another, and of every process an api test starts — is
    # recorded under $RESULTS_DIR/peak/<fan-out>/, and checked against the
    # figure the width was divided by (blz_peak_gate, tools/fanout.sh) wherever
    # that figure sized a fan-out: more than one job, from a tree with
    # tools/fanout.sh. One job at a time divides nothing.
    BLZ_PEAK_ON=""
    if declare -F blz_peak_gate > /dev/null && [ "$JOBS" -gt 1 ] 2>/dev/null; then
        BLZ_PEAK_ON=1
        mkdir -p "$RESULTS_DIR/peak/native" "$RESULTS_DIR/peak/api"
    fi
    # blz_worker_peak <dir> <unit> <cmd...>: run one worker, its peak into
    # <dir>/<unit's basename>.kb when peaks are on.
    blz_worker_peak() {
        local dir="$1" unit="$2"; shift 2
        if [ -n "${BLZ_PEAK_ON:-}" ]; then
            blz_peak_run "$dir/${unit##*/}.kb" bash -c '"$@"' _ "$@"
        else
            "$@"
        fi
    }
    export -f blz_worker_peak
    export BLZ_PEAK_ON
    declare -F blz_peak_run > /dev/null && export -f blz_peak_run

    # Prune the per-test artifacts from the previous run. Nothing used to clean
    # build/, so it accumulated one .c and one binary per test that ever ran —
    # including tests since renamed or deleted, which made the directory a
    # misleading record of what the suite currently covers.
    #
    # ONLY the two things this runner regenerates from scratch below. In
    # particular `blitzc.exe` is EXCLUDED: on Windows-under-bash that name
    # is the compiler itself (see the BLITZC resolution above), so a blanket
    # `rm build/*.exe` would delete the thing running the suite.
    # An ablation plan (below) writes only under its own directory, and may run
    # while another suite uses these paths, so it prunes nothing; a listing
    # (BLITZ_TEST_LIST) runs nothing, so neither does it.
    if [ -z "${BLITZ_ABLATE_PLAN:-}" ] && [ -z "${BLITZ_TEST_LIST:-}" ]; then
        rm -f "$TEST_C_DIR"/*.c 2>/dev/null || true
        for stale in "$PROGRAMS_DIR"/*.exe "$BUILD_DIR"/*.exe; do
            [ -f "$stale" ] || continue
            case "$(basename "$stale")" in blitzc.exe) continue;; esac
            rm -f "$stale" 2>/dev/null || true
        done
    fi

    run_one_test() {
        local file="$1"
        [ -f "$file" ] || return 0
        local name cfile rc testBin
        name=$(basename "$file")
        cfile="$TEST_C_DIR/${name%.blz}.c"
        # tools/verifier_ablation.py: BLITZ_TEST_ONLY names the tests to run (one
        # basename per line) — the ones a disabled check can affect — and
        # BLITZ_DIAG_UNIT tells the compiler which test a logged diagnostic
        # belongs to. Kept when already set, so a test that nests a run of its
        # own is still the unit its diagnostics are charged to.
        if [ -n "${BLITZ_TEST_ONLY:-}" ] && ! grep -qxF "$name" "$BLITZ_TEST_ONLY"; then
            return 0
        fi
        export BLITZ_DIAG_UNIT="${BLITZ_DIAG_UNIT:-$name}"

        # The rest of this function, by build/blz_run (tools/run/test.blz).
        if [ -n "$BLZ_DRIVER" ]; then
            rc=0
            "$SCRIPT_DIR/build/blz_run" "$SCRIPT_DIR" suite-test "$file" || rc=$?
            # A worker that says neither is a test that did not run, which no count would show.
            if [ ! -e "$RESULTS_DIR/$name.pass" ] && [ ! -e "$RESULTS_DIR/$name.fail" ]; then
                echo -e "  \033[31mFAIL $name (build/blz_run ended with $rc, and no verdict)\033[0m"
                : > "$RESULTS_DIR/$name.fail"
            fi
            return 0
        fi

        if ! blz_units_emit "$cfile" "$SCRIPT_DIR/tools/blzc.sh" "$BLITZC" run "$file" $BLZ_CHECKED > /dev/null 2>&1; then
            echo -e "  \033[31mFAIL $name (blitzc)\033[0m"
            : > "$RESULTS_DIR/$name.fail"
            return 0
        fi

        # BLITZ_SUITE_PASSED_C=<dir> (`blz mutate --suite`): the C each test
        # passed with, kept by an earlier run of this runner. A test given the
        # same C again passes again — its binary is that C compiled, its verdict
        # that binary's output against the golden — so it is not compiled or
        # run a second time. Kept the first time the test passes.
        if [ -n "${BLITZ_SUITE_PASSED_C:-}" ] && [ -f "$BLITZ_SUITE_PASSED_C/$name.c" ] \
           && cmp -s "$BLITZ_SUITE_PASSED_C/$name.c" "$cfile"; then
            [ -z "${U_DIR:-}" ] || blz_units_end
            echo -e "  \033[32mpass $name (the C it passed with)\033[0m"
            : > "$RESULTS_DIR/$name.pass"
            return 0
        fi

        testBin="${TEST_BIN_DIR:-$PROGRAMS_DIR}/${name%.blz}.exe"
        if ! blz_units_cc "$cfile" "$testBin" && ! blz_cc "$cfile" "$testBin"; then
            echo -e "  \033[31mFAIL $name ($BLZ_EDIT_CC)\033[0m"
            : > "$RESULTS_DIR/$name.fail"
            return 0
        fi

        # Run and KEEP stdout. It used to go to /dev/null, which made a positive
        # test assert nothing but "exit 0": 112 of them contained no assertion at
        # all, so mutating the code under test still passed. (Proven: flipping `^`
        # to `&` in test_bitwise.blz — whose expected value lives only in a
        # comment — was green.)
        #
        # Each program runs with a TMPDIR of its own, so its scratch files are
        # private to this run: two checkouts running the suite at once run the
        # same programs at the same moment. A file with `test` blocks makes its
        # own inside this one (__blitz_test_tmp_init); this covers the golden
        # programs, which have none. tools/lint_test_scratch.sh rejects a fixed
        # /tmp path, which would bypass both. It is made inside RESULTS_DIR, so
        # a worker that is stopped mid-program leaves nothing behind either:
        # the run's EXIT trap removes the whole directory.
        local outfile golden scratch run_rc judged
        outfile="$RESULTS_DIR/$name.out"
        scratch=$(mktemp -d "$RESULTS_DIR/run.XXXXXX")
        run_rc=0
        # What it prints is read to the end of the last program that holds it: one
        # that the test started may print after the test's own end.
        # (The braces send this shell's own "Segmentation fault" line, which
        # names the runner and not the program, to /dev/null with the rest.)
        { TMPDIR="$scratch" BLITZ_CRASH_FILE="$RESULTS_DIR/$name.stop" BLITZ_TEST_TIMEOUT="$TEST_TIMEOUT" "$testBin" | cat > "$outfile"; run_rc=${PIPESTATUS[0]}; } 2>/dev/null
        rm -rf "$scratch"
        if [ "$run_rc" -ne 0 ]; then
            # The calls that reached the stop (R70 R1), and with them the FAIL line. By
            # `cat`, which writes them at once, so that a parallel worker's line does not
            # split them: bash writes each line by itself, one `printf`'s too.
            {
                echo -e "  \033[31mFAIL $name (runtime)\033[0m"
                blz_stop_chain "$testBin" "$RESULTS_DIR/$name.stop" "$SCRIPT_DIR" 2>&1 | sed 's/^/      /'
            } > "$RESULTS_DIR/$name.said"
            cat "$RESULTS_DIR/$name.said"
            : > "$RESULTS_DIR/$name.fail"
            return 0
        fi

        # Golden stdout — the file's own, when it has one (blz_golden_of).
        golden=$(blz_golden_of "$file")
        if [ -n "$golden" ]; then
            if [ "${BLITZ_GOLDEN_WRITE:-}" = "1" ]; then
                mkdir -p "$(dirname "$golden")"
                cp "$outfile" "$golden"
            else
                judged=0
                blz_golden_is "$golden" || judged=$?
                if [ "$judged" = 2 ]; then
                    echo -e "  \033[31mFAIL $name (its golden ${golden#"$PWD"/} cannot be read)\033[0m"
                    : > "$RESULTS_DIR/$name.fail"
                    return 0
                fi
                if [ "$judged" = 0 ] && ! diff -q "$golden" "$outfile" >/dev/null 2>&1; then
                    {
                        echo -e "  \033[31mFAIL $name (stdout differs from ${golden#"$PWD"/})\033[0m"
                        diff "$golden" "$outfile" 2>/dev/null | head -8 | sed 's/^/      /' || true
                    } > "$RESULTS_DIR/$name.said"
                    cat "$RESULTS_DIR/$name.said"
                    : > "$RESULTS_DIR/$name.fail"
                    return 0
                fi
            fi
        fi

        if [ -n "${BLITZ_SUITE_PASSED_C:-}" ] && [ ! -e "$BLITZ_SUITE_PASSED_C/$name.c" ]; then
            cp "$cfile" "$BLITZ_SUITE_PASSED_C/$name.c.$$" && mv "$BLITZ_SUITE_PASSED_C/$name.c.$$" "$BLITZ_SUITE_PASSED_C/$name.c"
        fi
        echo -e "  \033[32mpass $name\033[0m"
        : > "$RESULTS_DIR/$name.pass"
        return 0
    }
    # run_one_native <test>: run_one_test, and in a suite that is asked for units, what the build said of
    # itself (BLITZ_UNITS_LOG), in a file of the test's own; the caller's log gets it too.
    run_one_native() {
        local log caller="${BLITZ_UNITS_LOG:-}"
        export BLITZ_WAYS_LOG="$RESULTS_DIR/ways/${1##*/}"
        [ -n "$UNITS_SAID" ] || { run_one_test "$1"; return; }
        log="$UNITS_SAID/${1##*/}"
        BLITZ_UNITS_LOG="$log" run_one_test "$1"
        [ -z "$caller" ] || [ ! -f "$log" ] || cat "$log" >> "$caller"
    }
    # blz_units_none <file>: whether this machine has no units to build from, by its system, its C compiler or a
    # variable that adds to what that one reads, which is the one reason for a test to be one unit that is no fault; <file> gets it. (In a shell of its own:
    # tools/units.sh is not for the workers to be handed.)
    blz_units_none() (
        rc=0; BLITZ_UNITS_LOG="$1"
        blz_units_load || exit 1
        blz_units_folder
        { blz_units_start "$U_NAME" && wait "$U_READY"; } || rc=$?     # (what asks the C compiler)
        blz_units_end
        [ "$rc" -eq 2 ]
    )
    # blz_units_count: how the native tests that passed were built, in UNITS_LINE. A test that was one unit
    # passes too, so nothing else shows it: fails, naming each and why, when one was with no fault of this
    # machine's to say so. A worker that says nothing is one of them.
    blz_units_count() {
        local f name line built=0 one=0 again=0 back="" none=""
        UNITS_LINE=""
        [ -n "$UNITS_SAID" ] || return 0
        for f in "$RESULTS_DIR"/*.pass; do
            [ -f "$f" ] || continue
            name="${f##*/}"; name="${name%.pass}"; line=""
            # (The first line: the build of a test comes before what the test itself builds.)
            [ ! -f "$UNITS_SAID/$name" ] || IFS= read -r line < "$UNITS_SAID/$name" || true
            if [[ "$line" == *" units, compiled: "* ]]; then built=$((built + 1))
            elif [ -z "$line" ] && [ -n "${BLITZ_SUITE_PASSED_C:-}" ] && cmp -s "$BLITZ_SUITE_PASSED_C/$name.c" "$TEST_C_DIR/${name%.blz}.c"; then again=$((again + 1))
            else one=$((one + 1)); back+="  $name: ${line:-its build said nothing}"$'\n'; fi
        done
        if [ "$one" -gt 0 ] && blz_units_none "$UNITS_SAID/.none"; then
            IFS= read -r none < "$UNITS_SAID/.none" || true
            none=" (no units here: ${none#one unit: })"; back=""
        fi
        UNITS_LINE=" Native tests built from units: $built; as one unit: $one$none."
        [ "$again" -eq 0 ] || UNITS_LINE+=" Not built again: $again."
        [ -n "$back" ] || return 0
        echo -e "\033[31mBLITZ_UNITS=$BLITZ_UNITS, and $one native test(s) of $((built + one)) were built as one unit:\033[0m"
        printf '%s' "$back"
        return 1
    }
    # blz_ways_count: which way the compiler took for the tests (Ways_note, src/diag_ablate.blz), in WAYS_LINE. It has
    # shorter ways to the same answer and leaves each where a switch asks it to, so a variable that this runner or `check`
    # sets can have the whole suite take a way that no `blz run` of a person takes, and pass. So the runner's own compile
    # of a native test (the first that its log has) reads of std/ what the program reaches, or everything because of the
    # program's size, a type's name or a C name that an `@extern` binds, and leaves bodies unread; and it answers: one that
    # has to read everything after a part (`again`) fails. So does any other reason, and a compile that says nothing: that holds for a variable that
    # nobody thought of.
    # A std/ that was edited since the compiler was built is read whole by `blz run` too (`strange`): that is said beside the
    # verdict, not as one, and `blz check` fails until the table is made again (tools/std_known.py --check).
    # Of a whole suite BLZ_WAYS_PART of a hundred read a part, or a limit that has all of them read everything would pass
    # (88 did on 2026-12-29); one of no tests fails. An api test's own environment is asked by test/api_test_suite_ways.sh.
    BLZ_WAYS_PART=75
    blz_ways_count() {
        local f name way why left again w y bad="" part=0 all=0 strange=0 own
        # What has everything read because of what the program is: each word that src/ gives StdReach_all, but `strange`, which is of std/.
        own=" $(grep -ohE 'StdReach_all\([^"]*"[a-z]+"\)' "$SCRIPT_DIR"/src/ -r --include='*.blz' | sed -E 's/.*"([a-z]+)".*/\1/' | grep -vx strange | sort -u | tr '\n' ' ')"
        WAYS_LINE=""
        for f in "$RESULTS_DIR"/*.pass; do
            [ -f "$f" ] || continue
            name="${f##*/}"; name="${name%.pass}"; way=""; why=""; left=""; again=""
            # (What follows a second `part` or `whole` is of a compile that the test itself ran.)
            [ ! -f "$RESULTS_DIR/ways/$name" ] || while IFS=$'\t' read -r w y; do
                case "$w" in
                    part|whole) [ -z "$way" ] || break; way=$w; why=$y ;;
                    again) again=" again $y"; break ;;
                    *) left+="$w" ;;
                esac
            done < "$RESULTS_DIR/ways/$name"
            # (tools/blzc.sh gives a program of the compiler's own source its reading of `unkept(...)`, for `blz run` too.)
            [ "$why" != unkept ] || [ ! -f "$SCRIPT_DIR/src/$name" ] || why=size
            all=$((all + 1)); [ "$way" != part ] || part=$((part + 1))
            [ "$way" != whole ] || [[ "$own" != *" $why "* ]] || why=own
            case "$way:$why:$left$again" in
                part::left|whole:own:left) ;;
                whole:strange:read) strange=$((strange + 1)) ;;
                *) bad+="  $name: ${way:-its compile said nothing} $why${left:+, $left}$again"$'\n' ;;
            esac
        done
        if [ -z "$bad" ]; then
            WAYS_LINE=" Native tests compiled with a part of std/ read: $part of $all."
            [ "$strange" -eq 0 ] || WAYS_LINE+=" std/ is not the one that this compiler was built beside, so $strange read all of it: run tools/std_known.py, then \`blz rebuild\`."
            [ -z "${BLITZ_TEST_ONLY:-}" ] && { [ "$all" -eq 0 ] || [ $((part * 100)) -lt $(((all - strange) * BLZ_WAYS_PART)) ]; } || return 0
            echo -e "\033[31mOnly $part of the $all native tests were compiled with a part of std/ read; $BLZ_WAYS_PART of a hundred have to be (blz_ways_count).\033[0m"
            return 1
        fi
        echo -e "\033[31mNative tests that were compiled another way than \`blz run\` of the file is (Ways_note in src/diag_ablate.blz): a variable of this run's asks for it.\033[0m"
        printf '%s' "$bad"
        return 1
    }
    WAYS_LINE=""; mkdir "$RESULTS_DIR/ways"
    UNITS_SAID=""; UNITS_LINE=""
    if [ -n "${BLITZ_UNITS:-}" ] && [ "$BLITZ_UNITS" != 0 ]; then
        UNITS_SAID="$RESULTS_DIR/units"; mkdir "$UNITS_SAID"
    fi
    export UNITS_SAID
    export -f run_one_native run_one_test blz_cc blz_cc_made blz_emit blz_emit_lost blz_golden_of blz_golden_is
    # (All of tools/stop_chain.sh: a worker with a part of it named no call of any stop.)
    export -f $(compgen -A function blz_chain_) $(compgen -A function blz_stop_chain)
    # (All that a build from units is asked by: a worker that missed one of them built each test as one unit.)
    export -f $(compgen -A function blz_units_)
    # A worker is one of $JOBS, so it compiles its units one at a time (tools/units.sh).
    export BLZ_UNITS_JOBS=1

    # Milliseconds since the epoch: bash's EPOCHREALTIME where it has one
    # (5.0+), whole seconds where it does not (the stock bash of macOS).
    blz_now_ms() {
        if [ -n "${EPOCHREALTIME:-}" ]; then
            local t="${EPOCHREALTIME/[.,]/}"
            echo $(( 10#$t / 1000 ))
        else
            echo $(( $(date +%s) * 1000 ))
        fi
    }
    # blz_timed <runner> <test>: run one test of this suite, and when the run
    # logs its diagnostics for the verifier-ablation gate (BLITZ_DIAG_LOG) add
    # `<test basename>\t<ms>` to <log>.ms — what rerunning that test costs,
    # which is how the gate orders a code's candidate catchers. A suite a test
    # nests (BLITZ_DIAG_UNIT already set: its runs are charged to that test)
    # records nothing, or its tests would be timed under their own names.
    # The shell tests' are kept as well, a file each in <results>/times: what
    # the next run orders them by (tools/suite_order.sh).
    blz_timed() {
        local t0 ms rc=0
        t0=$(blz_now_ms)
        "$@" || rc=$?
        ms=$(( $(blz_now_ms) - t0 ))
        if [ -n "${BLITZ_DIAG_LOG:-}" ] && [ -z "${BLITZ_DIAG_UNIT:-}" ]; then
            printf '%s\t%s\n' "${2##*/}" "$ms" >> "$BLITZ_DIAG_LOG.ms"
        fi
        if [ -d "$RESULTS_DIR/times" ]; then printf '%s\t%s\n' "${2##*/}" "$ms" > "$RESULTS_DIR/times/${2##*/}"; fi
        return $rc
    }
    export -f blz_now_ms blz_timed
    export BLITZC LIB_DIR BUILD_DIR PROGRAMS_DIR TEST_C_DIR RESULTS_DIR BLZ_CCACHE SCRIPT_DIR BLZ_CCHAIN BLZ_CRETIRE BLZ_CHECKED TEST_TIMEOUT

    # Two discovery patterns, because they answer different questions.
    #
    #   test/test_*.blz   the integration suite. `test/` is its own MODULE, so
    #                     these reach only the `pub` surface of what they import
    #                     — which is what makes them a test of the API.
    #   <dir>/*_test.blz  a module's own internal tests, living BESIDE the code
    #                     (Go's `foo_test.go`). Same directory means same module,
    #                     so these reach private declarations with no `pub` at
    #                     all — the only way to unit-test an internal helper
    #                     without promoting it to API. In-file `test` blocks
    #                     cannot serve this: a module containing one may not be
    #                     imported by a file declaring `fn main()`, and every
    #                     src/*.blz is imported by src/main.blz.
    #
    # The second set is found by CONTENT — a file with a column-0 `test "` block —
    # not by a naming convention, because the compiler already defines a test file
    # exactly that way ("a file with >=1 test block is a test file"). Deriving it
    # from the same property means the runner and the compiler cannot disagree,
    # and it survives a name a convention would collide with. That collision was
    # real, not hypothetical: `src/codegen_test.blz` was NOT a test but the
    # codegen fragment that EMITS test blocks, and a `*_test.blz` glob picked it
    # up and failed. It is `codegen_testblock.blz` now — but content discovery is
    # what makes the next such name harmless rather than a rule to remember. Its
    # `test ` occurrences are inside string literals, so they are indented and the
    # column-0 anchor excludes them.
    #
    # `test/test_*.blz` stays a separate glob: several of those are golden-output
    # programs with `fn main()` and no test block at all, so content alone would
    # miss them. build/ and the worktrees under .claude/ hold copies of the tree
    # that must not run twice.
    #
    # The in-module search runs on its own, outside the pipeline that feeds the
    # workers, so its status is read as an answer rather than as the pipeline's:
    # grep exits 1 when nothing matches, and under pipefail + set -e a stage of
    # that pipeline exiting 1 ended the script right after the per-test lines —
    # no summary, no message — for a tree with no in-module tests. Found nothing
    # (1) is a tree like any other, and so is a root this tree does not have (it
    # holds no tests); a search that could not read the tree (2) is not "no
    # tests", and fails here with grep's own reason.
    IN_MODULE="$RESULTS_DIR/in_module.list"
    # (BLITZ_TEST_LIST, below: the units this discovery finds, one path a line.)
    module_roots=()
    for root in "$SCRIPT_DIR/src" "$SCRIPT_DIR/std"; do
        [ -d "$root" ] && module_roots+=("$root")
    done
    : > "$IN_MODULE"
    if [ ${#module_roots[@]} -gt 0 ]; then
        grep_rc=0
        grep -rlZ --include='*.blz' -E '^test "' "${module_roots[@]}" > "$IN_MODULE" 2> "$IN_MODULE.err" || grep_rc=$?
        if [ "$grep_rc" -gt 1 ]; then
            echo -e "\033[31mCould not search ${module_roots[*]#"$SCRIPT_DIR"/} for in-module tests (grep exit $grep_rc):\033[0m" >&2
            sed 's/^/  /' "$IN_MODULE.err" >&2
            exit "$grep_rc"
        fi
    fi
    # BLITZ_TEST_LIST=<file>: write every unit this runner would run — the
    # native tests, the in-module tests, the api tests — one path a line, and
    # stop. The discovery is this runner's, so a caller that pairs units with
    # something (`blz mutate --suite`) runs exactly the suite's units.
    if [ -n "${BLITZ_TEST_LIST:-}" ]; then
        { printf '%s\n' "$SCRIPT_DIR/test"/test_*.blz; tr '\0' '\n' < "$IN_MODULE"; printf '%s\n' "$SCRIPT_DIR/test"/api_test_*.sh; } > "$BLITZ_TEST_LIST"
        exit 0
    fi
    if [ -z "${BLITZ_ABLATE_PLAN:-}" ]; then
    # Build the precompiled prefix once, before the workers race to: the one a
    # program with nothing before its runtime include has, which is read off
    # the compiler's own emission of the smallest program rather than spelled
    # here. A test whose prefix differs builds its own.
    if [ -z "${BLZ_CCACHE:-}" ] && declare -F blz_pch_args > /dev/null; then
        printf 'fn main()\nend\n' > "$RESULTS_DIR/pch_seed.blz"
        if "$BLITZC" run "$RESULTS_DIR/pch_seed.blz" "$RESULTS_DIR/pch_seed.c" > /dev/null 2>&1; then
            BLZ_PCH_USED= BLZ_PCH_UNITS= blz_pch_args "$BLZ_EDIT_CC" "$LIB_DIR" "$BUILD_DIR" "$RESULTS_DIR/pch_seed.c" $BLZ_CSEM $BLZ_CSIZE -O0 $BLZ_CCHAIN $BLZ_CRETIRE > /dev/null
        fi
        rm -f "$RESULTS_DIR/pch_seed.blz" "$RESULTS_DIR/pch_seed.c"
    fi
    { printf '%s\0' "$SCRIPT_DIR/test"/test_*.blz; cat "$IN_MODULE"; } > "$RESULTS_DIR/native.list"
    xargs -0 -n 1 -P "$JOBS" bash -c 'blz_worker_peak "$RESULTS_DIR/peak/native" "$1" blz_timed run_one_native "$1"' _ < "$RESULTS_DIR/native.list"

    passed=$(find "$RESULTS_DIR" -name '*.pass' | wc -l)
    failed=$(find "$RESULTS_DIR" -name '*.fail' | wc -l)

    # No "N skipped": the counter it used to print was never incremented, so it
    # reported a constant 0 — a number that looked like a measurement.
    echo -e "\n\033[36mNative tests: $passed passed ($JOBS-way parallel)\033[0m"
    if [ "$failed" -gt 0 ]; then
        echo -e "\033[31m$failed native test(s) failed:\033[0m"
        for f in "$RESULTS_DIR"/*.fail; do
            [ -f "$f" ] || continue
            echo -e "  \033[31m$(basename "${f%.fail}")\033[0m"
            blz_red_test "$(basename "${f%.fail}")"
        done
        exit 1
    fi
    blz_units_count || exit 1
    blz_ways_count || exit 1
    if [ -n "$BLZ_PEAK_ON" ]; then
        blz_peak_gate "native tests" "$RESULTS_DIR/peak/native" "$(tr -cd '\0' < "$RESULTS_DIR/native.list" | wc -c)" "$BLITZC" || exit 1
    fi
    fi

    # --- API Certificate Tests (Phase 33) ---
    # In parallel, like the native suite: they were a serial tail that took
    # longer than all ~900 native tests together. Each keeps its state in a
    # directory of its own (mktemp), and `blz run` compiles from per-invocation
    # paths, so no two share a file. Every test runs to the end and every
    # failure is shown, from the log it wrote the first time — not a rerun.
    #
    # An api test drives the compiler, or a blitz.sh of its own, the way an
    # outside caller does — so it runs without the variables this script hands
    # to itself across an `exec "$BLZ_SELF"` (rebuild -> test, the bootstrap
    # dance, the fixpoint round). A nested `blitz.sh test` that inherited
    # BLITZ_REBUILD_CHECKPOINT ran this rebuild's checkpoint gate against its
    # own fixture. api_test_tree_cwd.sh nests every tree command, so a handoff
    # variable added without joining this list shows there, under `blz check`.
    run_one_api_test() {
        local t="$1" name
        name=$(basename "$t")
        if [ -n "${BLITZ_TEST_ONLY:-}" ] && ! grep -qxF "$name" "$BLITZ_TEST_ONLY"; then
            return 0
        fi
        # BLITZ_TEST_ONLY selects THIS runner's tests; a suite the test nests is
        # its fixture and runs whole.
        # Status 3 that the test signed is one that could not look (tools/unchecked.sh);
        # any other 3, after a part it could not look at too, is a failure like another.
        local rc=0
        # (A shell of its own, which the test's takes the place of, so that its number is the test's.)
        ( export BLITZ_UNCHECKED_OF="$BASHPID" BLITZ_DIAG_UNIT="${BLITZ_DIAG_UNIT:-$name}" BLITZ_WAYS_LOG="$RESULTS_DIR/ways/$name" BLITZ_UNCHECKED="$RESULTS_DIR/$name.unchecked"; exec env -u BLITZ_REBUILD_CHECKPOINT -u BLITZ_RED_FILE -u BLITZ_FIXPOINT_ROUND -u BLITZ_DANCED -u BLITZ_TEST_ONLY -u BLITZ_ABLATE_PLAN -u TEST_BIN_DIR -u BLITZ_SUITE_COMPILER -u BLITZ_PLAN_VAR -u BLITZ_SUITE_PASSED_C \
               bash "$t" "$BLITZC" ) > "$RESULTS_DIR/$name.log" 2>&1 || rc=$?
        if [ "$rc" -eq 0 ]; then
            echo -e "  \033[32mpass $name\033[0m"
            : > "$RESULTS_DIR/$name.apipass"
        elif [ "$rc" -eq 3 ] && [ -s "$RESULTS_DIR/$name.unchecked.whole" ]; then
            echo -e "  \033[33mNOT RUN $name\033[0m"
            : > "$RESULTS_DIR/$name.apiunrun"
        else
            echo -e "  \033[31mFAIL $name\033[0m"
            : > "$RESULTS_DIR/$name.apifail"
        fi
        return 0
    }
    export -f run_one_api_test

    # ── Ablation plan (tools/verifier_ablation.py --gate) ───────────────────
    # BLITZ_ABLATE_PLAN names a file of `<code>\t<test path>` lines: run each
    # test exactly as this runner runs it, with that one diagnostic code
    # disabled (BLITZ_ABLATE), and print one
    # `ABLATE\t<code>\t<test>\t<verdict>\t<ms>` line per pair — `caught` when
    # the test fails, `survived` when it passes, `crashed` when a run of the
    # compiler died on the way (whether the test then failed or not), `timeout`
    # past the wall clock; <ms> is the pair's wall time.
    # The same plan runs any (value, test) pairs: BLITZ_PLAN_VAR names the
    # variable the first column sets (default BLITZ_ABLATE; `blz mutate
    # --suite` sets BLITZ_MUTANT, one mutant per pair), and an optional third
    # column bounds that pair's wall clock in seconds.
    # The pairs run in parallel, each in a directory of its own (its C, its
    # binary, its markers), so two codes ablated against one test never share
    # a file. Every pair is bounded: a disabled check can send the compiler
    # somewhere it never expected to reach (RLIMIT_AS, RLIMIT_CPU, wall clock);
    # a pair that hits the wall clock is `timeout`, which the suite would see as
    # a failure too. Nothing is logged (BLITZ_DIAG_LOG is the observe run's).
    if [ -n "${BLITZ_ABLATE_PLAN:-}" ]; then
        # A plan never nests: a test that runs a suite of its own (an api test
        # driving `blitz.sh test` in a fixture) must run that suite, not this
        # plan again — inherited, the plan re-ran itself in every such test.
        if [ -n "${BLITZ_IN_ABLATE_PLAN:-}" ]; then
            echo "✗ BLITZ_ABLATE_PLAN reached a suite nested inside an ablation plan" >&2
            exit 1
        fi
        export BLITZ_IN_ABLATE_PLAN=1
        ABLATE_PLAN_DIR="$RESULTS_DIR/ablate"
        mkdir -p "$ABLATE_PLAN_DIR"
        export ABLATE_PLAN_DIR
        # A pair's RLIMIT_AS. No process a pair runs with its check in place
        # needs 1 GB (the largest is a self-compile, ~0.7 GB); the bound is
        # checked, not trusted: every catcher test also runs under it with NO
        # check disabled (the control pair), and one that fails there fails
        # the gate by name.
        export BLITZ_ABLATE_MEM_MB="${BLITZ_ABLATE_MEM_MB:-2048}"
        export BLITZ_ABLATE_CPU_S="${BLITZ_ABLATE_CPU_S:-300}"
        export BLITZ_ABLATE_WALL_S="${BLITZ_ABLATE_WALL_S:-600}"
        export BLITZ_PLAN_VAR="${BLITZ_PLAN_VAR:-BLITZ_ABLATE}"
        if ! [[ "$BLITZ_PLAN_VAR" =~ ^BLITZ_[A-Z_]+$ ]]; then
            echo "✗ BLITZ_PLAN_VAR must name a BLITZ_ variable, not '$BLITZ_PLAN_VAR'" >&2
            exit 1
        fi
        # The memory, in MB, this process and its children may still take:
        # blz_mem_budget_mb (tools/fanout.sh, sourced above), the budget every
        # fan-out divides.
        run_ablation_pair() {
            local idx="$1" code="$2" file="$3" wall="${4:-}" dir rc verdict runner t0
            [ -n "$wall" ] || wall="$BLITZ_ABLATE_WALL_S"
            dir="$ABLATE_PLAN_DIR/$idx"
            mkdir -p "$dir"
            runner=run_one_test
            case "$file" in *.sh) runner=run_one_api_test ;; esac
            rc=0
            t0=$(blz_now_ms)
            (
                export TEST_C_DIR="$dir" RESULTS_DIR="$dir" TEST_BIN_DIR="$dir" BLITZ_TEST_JOBS=1
                # Every run of the compiler under the pair leaves its start and
                # its end in one file (lib/preamble.h, "The stop mark").
                export BLITZ_STOP_MARK="$dir/compiler.mark" BLITZ_STOP_MARK_NAME="${BLITZC##*/}"
                export "$BLITZ_PLAN_VAR=$code"
                unset BLITZ_DIAG_LOG BLITZ_DIAG_UNIT BLITZ_TEST_ONLY BLITZ_ABLATE_PLAN
                ulimit -v $(( BLITZ_ABLATE_MEM_MB * 1024 )) -t "$BLITZ_ABLATE_CPU_S"
                timeout --kill-after=5 "$wall" bash -c "$runner \"\$1\"" _ "$file"
            ) > "$dir/out" 2>&1 || rc=$?
            if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
                verdict=timeout
            elif [ -n "$(awk '$1 == "start" {s[$2] = 1} $1 == "end" {delete s[$2]} END {for (p in s) {print p; exit}}' "$dir/compiler.mark" 2>/dev/null)" ]; then
                # A compiler that started and never ended DIED — a stop, a
                # signal, a resource limit — whatever the test made of it: the
                # test failed on the crash, not on the check's absence.
                verdict=crashed
            elif [ -n "$(find "$dir" -maxdepth 1 \( -name '*.fail' -o -name '*.apifail' \) -print -quit)" ]; then
                verdict=caught
            elif [ -n "$(find "$dir" -maxdepth 1 \( -name '*.pass' -o -name '*.apipass' \) -print -quit)" ]; then
                verdict=survived
            else
                verdict=unrun
            fi
            local line
            line="$(printf 'ABLATE\t%s\t%s\t%s\t%s' "$code" "$(basename "$file")" "$verdict" "$(( $(blz_now_ms) - t0 ))")"
            # Only the verdict outlives the pair: a plan of many thousand pairs
            # kept every pair's C and binary until the runner exited, and filled
            # the TMPDIR it runs in.
            rm -rf "$dir"/* 2>/dev/null
            printf '%s\n' "$line" > "$dir/verdict"
            return 0
        }
        export -f run_ablation_pair
        # A pair's memory bound is what a runaway REACHES, not what a pair
        # normally uses: with a check disabled the compiler may loop without
        # end (E_CONTRACT_KEYWORD off, the parser never leaves a `require` it
        # no longer reports, and allocates 2 GB a second), and holds its whole
        # RLIMIT_AS before it stops. So the pairs running at once must fit
        # their bounds together in the memory the plan has — the tightest
        # cgroup limit above this process (what is left of it) and what the
        # machine has available — or two runaways at once take the plan, and
        # everything sharing its cgroup, past that limit. The width is the
        # share, not nproc. Inside a pair the suite runs one test at a time
        # (BLITZ_TEST_JOBS=1): a test that drives a suite of its own is one
        # process under the bound at a time, as the share assumes.
        # BLITZ_ABLATE_BUDGET_MB overrides the measured budget.
        plan_jobs=$JOBS
        plan_budget="${BLITZ_ABLATE_BUDGET_MB:-$(blz_mem_budget_mb)}"
        if [ -n "$plan_budget" ]; then
            plan_jobs=$(( plan_budget / BLITZ_ABLATE_MEM_MB ))
            [ "$plan_jobs" -le "$JOBS" ] || plan_jobs=$JOBS
            [ "$plan_jobs" -ge 1 ] || plan_jobs=1
        fi
        echo "ablation plan: $plan_jobs pair(s) at once, ${BLITZ_ABLATE_MEM_MB} MB each, of ${plan_budget:-an unmeasured} MB" >&2
        plan_idx=0
        while IFS=$'\t' read -r plan_code plan_file plan_wall; do
            [ -n "$plan_code" ] || continue
            printf '%s\0%s\0%s\0%s\0' "$plan_idx" "$plan_code" "$plan_file" "$plan_wall"
            plan_idx=$((plan_idx + 1))
        done < "$BLITZ_ABLATE_PLAN" \
            | xargs -0 -n 4 -P "$plan_jobs" bash -c 'run_ablation_pair "$1" "$2" "$3" "$4"' _
        plan_n=$(grep -c . "$BLITZ_ABLATE_PLAN" || true)
        for ((i = 0; i < plan_n; i++)); do
            cat "$ABLATE_PLAN_DIR/$i/verdict" 2>/dev/null || printf 'ABLATE\t-\t-\tunrun\t0\n'
        done
        exit 0
    fi
    # A worker's status is not how a test reports: a failure is its .apifail
    # marker. An unmatched glob hands one worker the pattern itself, and
    # `[ -f ] && …` exiting 1 there made xargs exit 123, which pipefail and
    # set -e turned into a silent stop — no summary, no message — for a tree
    # with no api tests. A path that is no file is nothing to run, not a failure.
    # The tests that declare that their worker holds more than the self-build
    # (blz_heavy_worker, tools/fanout.sh) have a lane of their own, one at a
    # time, beside the shared one where the memory holds both.
    : > "$RESULTS_DIR/api.list"; : > "$RESULTS_DIR/api_heavy.list"
    for api_t in "$SCRIPT_DIR/test"/api_test_*.sh; do
        if declare -F blz_heavy_worker > /dev/null && blz_heavy_worker "$api_t"; then
            printf '%s\0' "$api_t" >> "$RESULTS_DIR/api_heavy.list"
        else
            printf '%s\0' "$api_t" >> "$RESULTS_DIR/api.list"
        fi
    done
    # The slowest first, by the times a run recorded, and before them any test
    # with none, so no slow one is left running alone at the end. An order that is not the list's own tests, each once, is
    # not used: what runs is the list's to say.
    if [ -x "$SCRIPT_DIR/tools/suite_order.sh" ] \
       && "$SCRIPT_DIR/tools/suite_order.sh" "$RESULTS_DIR/api.list" "$BUILD_DIR/suite_times.tsv" "$SCRIPT_DIR/tools/suite_times.tsv" > "$RESULTS_DIR/api.ordered" \
       && cmp -s <(tr '\0' '\n' < "$RESULTS_DIR/api.list" | sort) <(tr '\0' '\n' < "$RESULTS_DIR/api.ordered" | sort); then
        mv "$RESULTS_DIR/api.ordered" "$RESULTS_DIR/api.list"
    fi
    mkdir -p "$RESULTS_DIR/times"
    [ -z "$BLZ_PEAK_ON" ] || mkdir -p "$RESULTS_DIR/peak/api_heavy"
    # api_lane <list> <width>: run the list's tests, <width> at a time.
    # Two lanes may read one list: the directory a worker makes is its claim to
    # the test, so each runs once.
    mkdir -p "$RESULTS_DIR/claim"
    api_lane() {
        [ "$2" -gt 0 ] || return 0
        xargs -0 -n 1 -P "$2" bash -c '
            [ -f "$2" ] || exit 0
            mkdir "$RESULTS_DIR/claim/${2##*/}" 2>/dev/null || exit 0
            blz_worker_peak "$RESULTS_DIR/peak/$1" "$2" blz_timed run_one_api_test "$2"' _ "$1" < "$RESULTS_DIR/$1.list"
    }
    export -f api_lane
    # api_beside: the shared workers beside a declared test, 0 for one lane
    # after the other. What the declared test has is the rest (blz_heavy_gate).
    api_heavy_budget=""; api_beside=0
    if [ "$JOBS" -ge 3 ] && [ -s "$RESULTS_DIR/api_heavy.list" ] && declare -F blz_heavy_beside > /dev/null; then
        api_heavy_budget="$(blz_mem_budget_mb)"
        api_per="$(blz_worker_peak_mb "$BLITZC")"
        api_beside="$(blz_heavy_beside "$JOBS" "$api_heavy_budget" "$api_per")"
    fi
    if [ "$api_beside" -gt 0 ]; then
        api_heavy_budget=$(( api_heavy_budget - api_beside * api_per ))
        # Lane 2 is the declared tests, and then the cores they leave.
        printf '%s\0' 1 2 | xargs -0 -n 1 -P 2 bash -c '
            if [ "$3" = 1 ]; then api_lane api "$1"
            else api_lane api_heavy 1; api_lane api "$2"; fi' _ "$api_beside" "$((JOBS - api_beside))"
    else
        api_lane api "$JOBS"
        declare -F blz_mem_budget_mb > /dev/null && api_heavy_budget="$(blz_mem_budget_mb)"
        api_lane api_heavy 1
    fi
    # A claim that could not be made (a full disk) leaves its test unrun, and
    # nothing else would say so.
    cat "$RESULTS_DIR/api.list" "$RESULTS_DIR/api_heavy.list" > "$RESULTS_DIR/api_all.list"
    while IFS= read -r -d '' api_t; do
        [ ! -f "$api_t" ] || [ -d "$RESULTS_DIR/claim/${api_t##*/}" ] && continue
        echo -e "\033[31m✗ ${api_t##*/} was never started: no lane could claim it in $RESULTS_DIR/claim\033[0m"
        exit 1
    done < "$RESULTS_DIR/api_all.list"
    api_passed=$(find "$RESULTS_DIR" -name '*.apipass' | wc -l)
    api_failed=$(find "$RESULTS_DIR" -name '*.apifail' | wc -l)
    api_unrun=$(find "$RESULTS_DIR" -name '*.apiunrun' | wc -l)
    if [ "$api_failed" -gt 0 ]; then
        echo -e "\n\033[31m$api_failed API certificate test(s) failed:\033[0m"
        for f in "$RESULTS_DIR"/*.apifail; do
            [ -f "$f" ] || continue
            api_name=$(basename "${f%.apifail}")
            echo -e "\033[31m── $api_name ──\033[0m"
            cat "$RESULTS_DIR/$api_name.log"
            blz_red_test "$api_name"
        done
        exit 1
    fi
    if [ "$api_passed" -gt 0 ]; then
        api_heavy_n=$(tr -cd '\0' < "$RESULTS_DIR/api_heavy.list" | wc -c | tr -d ' ')
        echo -e "\n\033[36mAPI certificate tests: $api_passed passed ($JOBS-way parallel; $api_heavy_n declared heavy, one at a time$([ "$api_beside" -eq 0 ] || echo " beside $api_beside others"))\033[0m"
        if [ -n "$BLZ_PEAK_ON" ]; then
            # The shared lane's workers, each a pass: the declared tests' are not
            # divided by the self-build's figure, so not held to it.
            api_heavy_passed=0
            while IFS= read -r -d '' api_t; do
                { [ -f "$RESULTS_DIR/$(basename "$api_t").apipass" ] || [ -f "$RESULTS_DIR/$(basename "$api_t").apiunrun" ]; } && api_heavy_passed=$((api_heavy_passed + 1))
            done < "$RESULTS_DIR/api_heavy.list"
            blz_peak_gate "api tests" "$RESULTS_DIR/peak/api" "$((api_passed + api_unrun - api_heavy_passed))" "$BLITZC" || exit 1
            if [ "$api_heavy_passed" -gt 0 ]; then
                blz_heavy_gate "api tests, declared heavy" "$RESULTS_DIR/peak/api_heavy" "$api_heavy_budget" || exit 1
            fi
        fi
    fi

    # Of a run of the whole suite, never of a few tests picked out of it.
    if [ -z "${BLITZ_TEST_ONLY:-}" ] && [ "$api_passed" -gt 0 ]; then
        find "$RESULTS_DIR/times" -type f -exec cat {} + | sort > "$BUILD_DIR/suite_times.tsv" || true
    fi

    # What some test could not look at, whole or in part.
    cat "$RESULTS_DIR"/*.unchecked 2>/dev/null | sort -u > "$RESULTS_DIR/unchecked" || true
    if [ -s "$RESULTS_DIR/unchecked" ]; then
        # (Of a suite that a test runs, nothing goes to the test's: it is a fixture's.)
        [ -z "${BLITZ_UNCHECKED:-}" ] || [ -n "${BLITZ_UNCHECKED_OF:-}" ] || cat "$RESULTS_DIR/unchecked" >> "$BLITZ_UNCHECKED"
        echo -e "\033[33mNOT CHECKED by the suite on this machine ($api_unrun test(s) not run):\033[0m"
        sed 's/^/  - /' "$RESULTS_DIR/unchecked"
    fi
    # CI's machine is the one that runs every test.
    if [ -n "${CI:-}" ] && [ "$api_unrun" -gt 0 ]; then
        echo -e "\033[31m✗ $api_unrun test(s) did not run, and CI has to run them all\033[0m"
        for f in "$RESULTS_DIR"/*.apiunrun; do blz_red_test "$(basename "${f%.apiunrun}")"; done
        exit 1
    fi

    # (Of tests that a variable picked it says which: `rebuild` and `check` refuse the variable.)
    # Who picks a test asks about that one: not looking is no answer.
    if [ -n "${BLITZ_TEST_ONLY:-}" ] && [ -s "$RESULTS_DIR/unchecked" ]; then
        echo -e "\033[33m$((passed + api_passed)) picked test(s) passed, and not everything asked was checked: this is no pass (BLITZ_TEST_ONLY=$BLITZ_TEST_ONLY)\033[0m"
        exit 3
    fi
    if [ -n "${BLITZ_TEST_ONLY:-}" ]; then
        echo -e "\033[32m$((passed + api_passed)) picked test(s) passed (BLITZ_TEST_ONLY=$BLITZ_TEST_ONLY). The rest of the suite did not run.$UNITS_LINE$WAYS_LINE\033[0m"
        exit 0
    fi
    if [ -s "$RESULTS_DIR/unchecked" ]; then
        echo -e "\033[32mEvery test that ran passed.$UNITS_LINE$WAYS_LINE\033[0m"
    else
        echo -e "\033[32mAll tests passed successfully!$UNITS_LINE$WAYS_LINE\033[0m"
    fi

    # Save checkpoint after successful rebuild + test — gated (2026-06-12).
    #
    # GATE: before anything is overwritten, the candidate binary must prove it
    # can self-compile src/main.blz (emit non-empty C) under a timeout. The
    # test suite compiles small single files and never exercises the compiler's
    # own multi-import surface: a binary once passed every test yet hung
    # (infinite hash probe) on multi-import self-compile, and the ungated
    # checkpoint replaced the healthy binary with the poisoned one. ~33ms when
    # healthy; the timeout only bites on a hang.
    if [ "${BLITZ_REBUILD_CHECKPOINT:-}" = "1" ]; then
        VERIFY_C="$BUILD_DIR/checkpoint_verify.c"

        # Restore the compiler that was installed before this rebuild started.
        # Called on every refusal path below so a rejected binary is never the
        # one left on disk.
        rollback_binary() {
            if [ -f "$BLITZC.prev" ] && cp "$BLITZC.prev" "$BLITZC" 2>/dev/null; then
                echo -e "\033[32m  ↩ rolled back to the pre-rebuild compiler (build/$(basename "$BLITZC")).\033[0m"
            else
                echo -e "\033[33m  WARN: no rollback copy available — run './blitz.sh recover'.\033[0m"
            fi
        }

        # The new compiler's own verdict on its own source, the lifetime model's
        # included: the one compile of a rebuild that asks for it, whoever needs
        # its C. Limited in CPU seconds and not in wall time, so that a busy
        # machine is not taken for a hang: the compile takes some 40 of them, and
        # a poisoned binary that loops uses up any number.
        # EVIDENCE(arch-rebuild): after the suite the new compiler compiles src/main.blz, and the checkpoint is refused where it fails
        # EVIDENCE(readme-self-hosted): the new compiler is asked to compile its own source
        verify_self() (
            ulimit -t "$BLZ_SELF_CPU" || exit 1
            if declare -F blz_self_emit > /dev/null; then
                blz_emit "$VERIFY_C" blz_self_emit "$BLITZC"
            else
                blz_emit "$VERIFY_C" "$SCRIPT_DIR/tools/blzc.sh" "$BLITZC" run "$SCRIPT_DIR/src/main.blz"
            fi
        )
        # EVIDENCE(readme-self-hosted): only a compiler that compiles its own source again goes on to its checkpoint
        if verify_self >/dev/null 2>&1; then
            # ── FIXPOINT GATE ────────────────────────────────────────────────
            # The self-compile gate above already emitted this binary's own view
            # of the compiler ($VERIFY_C) and used to delete it unread. Compare
            # it against build/output.c — the C this binary was LINKED from,
            # emitted by the PREVIOUS binary. Byte-equal means the compiler is a
            # fixpoint: compiling itself reproduces itself exactly.
            #
            # Without this, a codegen change that is semantically different but
            # test-passing persists across generations invisibly — the classic
            # self-hosting failure the test suite cannot see, because every test
            # is compiled by the same suspect binary.
            #
            # A round-1 mismatch is NORMAL and expected after any codegen change
            # (output.c came from the old binary). It converges by rebuilding
            # once more with the new binary as the emitter, and `rebuild` asks
            # that question BEFORE the suite (the fixpoint pre-check), so a
            # round-1 mismatch normally never reaches here. It still can — the
            # pre-check falls through when its self-compile fails — and then
            # the re-exec runs the FULL suite, so no binary is installed
            # untested. A round-2 mismatch is a real defect: two compilers built from the
            # same source disagree about their own emission. That is refused.
            if ! cmp -s "$BUILD_DIR/output.c" "$VERIFY_C"; then
                FP_ROUND="${BLITZ_FIXPOINT_ROUND:-1}"
                if [ "$FP_ROUND" -lt 2 ]; then
                    echo -e "\033[36m  ⚙ Emission changed — rebuilding once more to converge on a fixpoint…\033[0m"
                    rm -f "$VERIFY_C"
                    blz_cleanup; BLITZ_FIXPOINT_ROUND=2 exec "$BLZ_SELF" rebuild
                fi
                echo -e "\033[31m✗ FIXPOINT REFUSED: the compiler does not reproduce its own emission.\033[0m"
                echo -e "\033[31m  Two compilers built from the SAME source emitted different C for it.\033[0m"
                echo -e "\033[31m  That means codegen depends on something unstable (iteration order over\033[0m"
                echo -e "\033[31m  a hash map, an uninitialised read, an address-dependent decision).\033[0m"
                echo -e "\033[31m  First differences (build/output.c vs build/checkpoint_verify.c):\033[0m"
                # `|| true`: diff exits 1 when files differ — which is ALWAYS here —
                # and `set -o pipefail` would propagate that, killing the script
                # before the rollback below ever runs.
                diff "$BUILD_DIR/output.c" "$VERIFY_C" 2>/dev/null | head -20 | sed 's/^/    /' || true
                echo -e "\033[31m  Both files are kept for inspection. Checkpoint NOT updated.\033[0m"
                rollback_binary
                exit 1
            fi

            rm -f "$VERIFY_C"
            if ! cp "$BLITZC" "$BUILD_DIR/blitzc.checkpoint"; then
                echo -e "\033[33m  WARN: could not save checkpoint binary (disk/permissions?).\033[0m"
            fi
            # The tag is repository-global, but a linked worktree (an agent's, a
            # review branch) builds from source that is not master's. Letting it
            # move the tag made `recover` level 3 restore whichever worktree
            # rebuilt last. Only the main checkout owns the snapshot; a linked
            # worktree keeps its checkpoint binary and leaves the tag alone.
            if command -v git &>/dev/null && git -C "$SCRIPT_DIR" rev-parse --is-inside-work-tree &>/dev/null \
               && [ "$(git -C "$SCRIPT_DIR" rev-parse --absolute-git-dir 2>/dev/null)" != "$(cd "$SCRIPT_DIR" && realpath "$(git rev-parse --git-common-dir 2>/dev/null)")" ]; then
                echo -e "\033[33m  checkpoint binary saved; linked worktree — output.c snapshot left to the main checkout.\033[0m"
            elif command -v git &>/dev/null && git -C "$SCRIPT_DIR" rev-parse --is-inside-work-tree &>/dev/null; then
                # Snapshot the fixpoint-verified output.c — the exact C this
                # binary was linked from, AND proven byte-identical to what it
                # emits for itself — onto the blitz-checkpoint tag. The layout
                # lives in tools/checkpoint_snapshot.sh, which CI also writes
                # through when it reuses an already-verified tree.
                SNAP_SRC=$(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)
                if (cd "$SCRIPT_DIR" && tools/checkpoint_snapshot.sh "$BUILD_DIR/output.c" "$SNAP_SRC") >/dev/null 2>&1; then
                    echo -e "\033[32m  checkpoint saved (verified binary + output.c snapshot on blitz-checkpoint tag, src @ $SNAP_SRC)\033[0m"
                else
                    echo -e "\033[33m  WARN: checkpoint binary saved, but the output.c git snapshot FAILED\033[0m"
                    echo -e "\033[33m        (build/output.c missing, or git object write failed). Recover\033[0m"
                    echo -e "\033[33m        level 3 still points at the previous snapshot.\033[0m"
                fi
            else
                echo -e "\033[33m  checkpoint binary saved; not a git work tree — no output.c snapshot.\033[0m"
            fi
        else
            rm -f "$VERIFY_C"
            # EVIDENCE(readme-self-hosted): a compiler that does not compile its own source again is refused its checkpoint
            echo -e "\033[31m✗ CHECKPOINT REFUSED: the new binary failed self-compiling src/main.blz, or passed the $BLZ_SELF_CPU CPU seconds it has for it.\033[0m"
            echo -e "\033[31m  (CPU seconds are the compile's own: a busy machine does not use them up. One that passes them loops, or judges far\033[0m"
            echo -e "\033[31m  more than it did: the lifetime model runs in this compile, and BLZ_SELF_CPU in blitz.sh says how long it takes.)\033[0m"
            echo -e "\033[31m  Tests passed, but the suite never exercises a large multi-import\033[0m"
            echo -e "\033[31m  self-compile — this binary is poisoned (2026-06-12 class). The previous\033[0m"
            echo -e "\033[31m  checkpoint binary and blitz-checkpoint tag were NOT overwritten.\033[0m"
            echo -e "\033[31m  See the failure yourself:  (ulimit -t $BLZ_SELF_CPU; $BLITZC run src/main.blz /tmp/verify.c)\033[0m"
            rollback_binary
            exit 1
        fi
    fi

    exit 0
fi

if [ -z "$INPUT_FILE" ]; then
    if $HAS_JSON; then
        blz_json_error "No input file provided"
    else
        echo "Usage: blz <command> [args] — 'blz help' lists every command"
    fi
    exit 1
fi

# User compiles go to their OWN .c. build/output.c belongs to the self-compile and
# is what `recover` level 1 relinks from — letting `run` write it meant any user
# program (a broken one especially) silently destroyed that recovery artifact.
#
# Each invocation compiles and links from paths of its OWN ($$), and only then
# installs them at the shared names. Two concurrent `blz run`s used to share
# build/user_output.c between blz_emit and gcc, so one could link the other's
# program — the same race the per-file C of `blz test <file>` closed. The
# shared names stay what they were: the C and the binary of the last compile.
C_FILE="$BUILD_DIR/user_output.c"
C_WORK="$BUILD_DIR/user_output.$$.c"
BIN_NAME="$(basename "${INPUT_FILE%.blz}")"
[ -n "$TARGET" ] && BIN_NAME="$BIN_NAME.wasm"
mkdir -p "$PROGRAMS_DIR" || blz_usage_fail "the folder $PROGRAMS_DIR cannot be made"
BIN_FILE="$PROGRAMS_DIR/$BIN_NAME"
BIN_WORK="$PROGRAMS_DIR/.$BIN_NAME.$$"
# The binary THIS run executes and names its stop's chain from: a second name
# for the file installed at $BIN_FILE, which a concurrent run of a program of
# the same name replaces at any moment — addr2line read the other program's
# binary, and the chain named lines of a program that never ran.
BIN_RUN="$PROGRAMS_DIR/.$BIN_NAME.run.$$"
STOP_SIDE="$BUILD_DIR/.stop.$$"
BLZ_SCRATCH+=("$C_WORK" "$BIN_WORK" "$BIN_RUN" "$BUILD_DIR/user_gcc.$$.log" "$STOP_SIDE")

# Detect compiler binary (with or without .exe)
if [ -f "$BUILD_DIR/blitzc.exe" ]; then
    BLITZC="$BUILD_DIR/blitzc.exe"
elif [ -f "$BUILD_DIR/blitzc" ]; then
    BLITZC="$BUILD_DIR/blitzc"
else
    if $HAS_JSON; then
        blz_json_error "blitzc not found in build/"
    else
        echo "Error: blitzc not found in build/"
    fi
    exit 1
fi

# Build compiler arguments. The output path is not among them: blz_emit
# appends a fresh one and installs it on $C_FILE only when the compiler wrote it.
COMPILER_ARGS=()
$IS_RUN && COMPILER_ARGS+=("run")
COMPILER_ARGS+=("$INPUT_FILE")
$HAS_JSON && COMPILER_ARGS+=("--json")
# The checked build's C: what `blz run` links with $BLZ_CRETIRE below.
if $IS_RUN && [ -z "$TARGET" ] && ! $IS_RELEASE && [ -n "$BLZ_CHECKED" ]; then COMPILER_ARGS+=("$BLZ_CHECKED"); fi
[ ${#EXTRA_FLAGS[@]} -gt 0 ] && COMPILER_ARGS+=("${EXTRA_FLAGS[@]}")

# Run Blitz compiler
# NOTE: capture the status in its own statement. `if ! cmd; then exit $?; fi`
# always exits 0 — bash sets $? from the negation, not from cmd.
BLITZC_RC=0
BLZ_EMIT=blz_emit
blz_hold_interrupts
if $IS_RUN && [ -z "$TARGET" ] && ! $IS_RELEASE && ! $HAS_JSON; then BLZ_EMIT=blz_units_emit; fi
$BLZ_EMIT "$C_WORK" "$SCRIPT_DIR/tools/blzc.sh" "$BLITZC" "${COMPILER_ARGS[@]}" || BLITZC_RC=$?
if [ $BLITZC_RC -ne 0 ]; then
    exit $BLITZC_RC
fi

# Run GCC. Under --json the backend is the one stage that runs outside the
# compiler, so capture its output and hand it back to the same emitter every
# in-process phase uses (`blitzc gcc-report`). The emitted C carries #line
# directives, so GCC's own file:line already names the .blz source.
# EVIDENCE(perf-flags): a build is -O0, and -O3 with --release
OPT_LEVEL="-O0"
$IS_RELEASE && OPT_LEVEL="-O3"
# A native `run` is built to report its stop in Blitz terms ($BLZ_CCHAIN,
# tools/stop_chain.sh, R70 R1): debug information, and the runtime half
# that records the chain. A plain compile (no `run`) and a wasm target have no
# driver to name a chain, and stay as they were.
BLZ_CDEBUG=""
if $IS_RUN && [ -z "$TARGET" ]; then BLZ_CDEBUG="$BLZ_CCHAIN"; fi
# And, unless it is a release build, to retire what an `unkept` free frees
# ($BLZ_CRETIRE): the run is the check of that claim.
if $IS_RUN && [ -z "$TARGET" ] && ! $IS_RELEASE; then BLZ_CDEBUG="$BLZ_CDEBUG $BLZ_CRETIRE"; fi

# The backend for a target is clang against that target's sysroot. Native, a
# -O0 build whose C diagnostics are discarded is the edit loop's
# ($BLZ_EDIT_CC); a `--json` build, whose diagnostics are gcc's report, and a
# `--release` build, whose speed is gcc's, are gcc (BLZ_EDIT_CC says why). The
# C semantics flags (BLZ_CSEM) are the same in every case: they are part of
# what the emitted C means, not of the platform or the compiler.
# EVIDENCE(perf-flags): a --release build is compiled by gcc
# EVIDENCE(install-needs-gcc): a --release build is gcc's
BLZ_CC=(gcc)
# EVIDENCE(perf-flags): only a build that is not --release takes the edit loop's compiler
if ! $HAS_JSON && ! $IS_RELEASE; then BLZ_CC=("$BLZ_EDIT_CC"); fi
# A native compile reads the unit's prefix precompiled (tools/pch.sh); a
# target's clang reads it as text.
BLZ_PCH=""
GCC_RC=0
if [ "$BLZ_EMIT" = blz_units_emit ] && blz_units_cc "$C_WORK" "$BIN_WORK"; then
    :
else
    if [ -n "$TARGET" ]; then
        blz_target_toolchain "$TARGET"
        BLZ_CC=("$WASI_CLANG" "--target=$TARGET" "--sysroot=$WASI_SYSROOT_DIR")
    elif declare -F blz_pch_args > /dev/null; then
        BLZ_PCH=$(BLZ_PCH_USED= BLZ_PCH_UNITS= blz_pch_args "${BLZ_CC[0]}" "$LIB_DIR" "$BUILD_DIR" "$C_WORK" $BLZ_CSEM $BLZ_CSIZE "$OPT_LEVEL" $BLZ_CDEBUG)
    fi
    BLZ_CC_LINE=("${BLZ_CC[@]}" $BLZ_CSEM $BLZ_CSIZE -I "$LIB_DIR" "$C_WORK" -o "$BIN_WORK" "$OPT_LEVEL" $BLZ_CDEBUG -lm $(blz_extern_libs "$C_WORK"))
    if $HAS_JSON; then BLZ_CC_LINE+=($BLZ_CWARN); else BLZ_CC_LINE+=(-w); fi
    [ -z "$BLZ_PCH" ] || BLZ_CC_LINE=(blz_pch_compile "$BLZ_PCH" "${BLZ_CC_LINE[@]}")
    # What the C asks about the program's bindings is asked beside it, and without a yes there
    # is no binary (tools/cflags.sh).
    blz_extern_asks "$BLZ_PCH" "${BLZ_CC[0]}" "$C_WORK" "${BLZ_CC[@]:1}" $BLZ_CSEM $BLZ_CSIZE -I "$LIB_DIR" "$OPT_LEVEL" $BLZ_CDEBUG
    if $HAS_JSON; then
        GCC_LOG="$BUILD_DIR/user_gcc.$$.log"
        "${BLZ_CC_LINE[@]}" > "$GCC_LOG" 2>&1 || GCC_RC=$?
        if [ -n "$BLZ_ASKING" ]; then
            # What is told of a binding goes before gcc's warnings of the call of it.
            GCC_SAID=$(cat "$GCC_LOG")
            blz_extern_answered $GCC_RC 2> "$GCC_LOG" || GCC_RC=1
            printf '%s\n' "$GCC_SAID" >> "$GCC_LOG"
        fi
    else
        "${BLZ_CC_LINE[@]}" || GCC_RC=$?
        blz_extern_answered $GCC_RC || GCC_RC=1
    fi
fi
# What a module is handed is read off this run's own C, before the shared name
# is installed (blz_wasm_preopens).
WASM_PREOPENS=""
[ -n "$TARGET" ] && WASM_PREOPENS=$(grep -E '^// blitz-preopen: ' "$C_WORK" || true)
# The C is installed whether or not gcc accepted it — it is what a failed
# build is inspected through.
mv -f "$C_WORK" "$C_FILE" || blz_usage_fail "$C_FILE cannot be written"
if [ $GCC_RC -ne 0 ]; then
    if $HAS_JSON; then
        "$BLITZC" gcc-report "$GCC_LOG"
    else
        echo "C compilation failed (${BLZ_CC[0]})"
    fi
    exit 1
fi
# A rename, so a concurrent run of the same file never finds the name missing
# or half-written; the program still runs under its usual path (argv[0]).
# A run keeps a name of its own for the file first ($BIN_RUN) — a native
# binary and a wasm module alike: a concurrent run of a program of the same
# name replaces $BIN_FILE, and a module started from it ran the other program.
if $IS_RUN; then
    ln -f "$BIN_WORK" "$BIN_RUN" 2>/dev/null || cp -f "$BIN_WORK" "$BIN_RUN" || blz_usage_fail "$BIN_RUN cannot be written"
fi
mv -f "$BIN_WORK" "$BIN_FILE" || blz_usage_fail "$BIN_FILE cannot be written"

# Execute or report success
# EVIDENCE(perf-run): `run` executes the program it built
if $IS_RUN; then
    if [ -n "$TARGET" ]; then
        # The module is handed its grant and nothing else (blz_wasm_preopens).
        blz_trace_file_begin
        WASM_SIDE=$(mktemp -d "${TMPDIR:-/tmp}/blitz_wasm.XXXXXX") || blz_usage_fail "no folder can be made in ${TMPDIR:-/tmp}"
        BLZ_SCRATCH+=("$WASM_SIDE")
        if ! blz_wasm_preopens "$WASM_PREOPENS" "$WASM_SIDE"; then
            rm -rf "$WASM_SIDE"
            blz_usage_fail "${WASM_REFUSE:-the directories of the grant cannot be handed to the module}"
        fi
        RUN_RC=0
        blz_let_interrupts
        "$WASMTIME" run --argv0 "$BIN_FILE" "${WASM_ARGS[@]}" "$BIN_RUN" || RUN_RC=$?
        [ -n "$TRACE_FILE" ] && [ -f "$WASM_SIDE/trace/trace" ] && cat "$WASM_SIDE/trace/trace" >> "$TRACE_FILE"
        chmod -R u+w "$WASM_SIDE" 2>/dev/null
        rm -rf "$WASM_SIDE"
        exit "$RUN_RC"
    else
        # The program's stop is reported in Blitz terms (R70 R1): the
        # runtime records the chain in $STOP_SIDE, and it is named here once
        # the program has ended. The program keeps the launcher's own stderr
        # (fd 3 is a copy of it), so Stderr_isTTY() and the order of its
        # streams are what they are without us; what goes to /dev/null is only
        # the shell's own "Segmentation fault" line, which names blitz.sh.
        RUN_RC=0
        blz_trace_file_begin
        blz_let_interrupts
        # It runs as $BIN_FILE (argv[0]) from the file of its own ($BIN_RUN), and
        # the chain is named from that same file.
        { ( BLITZ_CRASH_FILE="$STOP_SIDE" BLITZ_TRACE_FILE="$TRACE_FILE" exec -a "$BIN_FILE" "$BIN_RUN" ) 2>&3 3>&-; } 3>&2 2>/dev/null || RUN_RC=$?
        # Naming the chain is a report about the run; it never changes the
        # status the run ended with.
        blz_stop_chain "$BIN_RUN" "$STOP_SIDE" || true
        exit "$RUN_RC"
    fi
else
    if $HAS_JSON; then
        # The one JSON response the LAUNCHER writes rather than the compiler, so
        # it is the one place a literal version would become a second source of
        # truth and drift at the next bump. Read it off the binary instead —
        # Blitz_version() (src/pkg.blz) stays the only place the number lives.
        BLZ_VER=$("$BLITZC" --version 2>/dev/null | awk '{print $2}')
        echo "{\"tool\":\"blitz\",\"version\":\"${BLZ_VER}\",\"success\":true}"
    else
        echo "Successfully compiled to $BIN_FILE"
    fi
fi
