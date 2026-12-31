#!/usr/bin/env bash
#
# Every compilation of Blitz-emitted C carries the SEMANTIC flags (tools/cflags.sh).
#
# WHY A LINT. -fwrapv is part of what a Blitz program means: without it signed
# overflow is C undefined behaviour and the same program printed different
# answers under `blz run` (-O0) and `blz run --release` (-O3). A flag like that
# is only as good as its least-careful call site, and the repo has gcc command
# lines in the launcher, the tools, the api tests, the CI seed, the benchmark
# drivers and the compiler's own graph-patch gate. The next one added will not
# remember; this reads them all instead of trusting that anyone did.
#
# RULE. A line that INVOKES a C compiler — a shell/yml/ps1 command word (`gcc`,
# `clang`, or a variable whose name ends in CC: `$BLZ_EDIT_CC`, `"${BLZ_CC[@]}"`,
# `"$cc"` — the launcher picks the compiler at run time, and a call through a
# variable is still a compile of emitted C) followed by a compile argument, a Python argv list starting "gcc" or a Python string that
# begins a gcc command, or a Blitz string that begins one — must name the
# flags: `$BLZ_CSEM`, the Blitz const `BLZ_CSEM`, or EVERY flag of BLZ_CSEM spelled
# out (read off tools/cflags.sh, so a flag added there is required of every
# spelled-out line at once: `-fwrapv` alone stopped being enough the day
# `-ffp-contract=off` joined it). The one way out is a line that compiles C
# Blitz never emitted (a hand-written C baseline, a gate probe), and it must
# say so on the line: `cflags: not Blitz-emitted C`. That keeps every exemption
# greppable and attached to the command it excuses.
#
# It also fails when the shell copy (tools/cflags.sh) and the Blitz copy
# (src/graph.blz) of the flags disagree — two spellings of one fact drift.
#
# NON-VACUITY. `--self-test` feeds the matcher a line of each shape without the
# flag and requires every one to be reported; `blz check` runs it first.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO" || exit 1

EXEMPT='cflags: not Blitz-emitted C'
# The semantic flags, from their one definition.
CSEM_FLAGS=$(sed -n 's/^export BLZ_CSEM="\(.*\)"$/\1/p' tools/cflags.sh)
if [ -z "$CSEM_FLAGS" ]; then
    echo "✗ lint_cflags could not read BLZ_CSEM from tools/cflags.sh" >&2
    exit 1
fi

# Print the offending lines of the given files as file:line: text.
# The command words that run a C compiler (RULE above), as an awk regex.
CCWORD='(gcc|clang|[$][{]?[A-Za-z_]*[Cc][Cc]([[]@[]])?[}]?)'
scan() {
    awk -v exempt="$EXEMPT" -v ccword="$CCWORD" -v flags="$CSEM_FLAGS" '
        BEGIN { nflags = split(flags, flag, " ") }
        {
            line = $0
            inv = 0
            if (FILENAME ~ /\.blz$/) {
                if (line ~ /"gcc (-|")/) inv = 1
            } else if (FILENAME ~ /\.py$/) {
                # argv[0] of a list — on its line or opening the next one — or a
                # shell string that begins a gcc command; a bare "gcc" elsewhere
                # (a label, a dict key) runs nothing.
                # A list whose argv[0] is a compiler held in a variable named
                # like the shell ones (`[CC, ...]`) is a compile as well.
                if (line ~ /\[[[:space:]]*"gcc"/ || line ~ /^[[:space:]]*"gcc"[[:space:]]*,/ || line ~ /"gcc[[:space:]]+-/ || line ~ /\[[[:space:]]*[A-Za-z_]*CC[[:space:]]*,/) inv = 1
            } else {
                # a compiler command word followed, on the same line, by a compile argument
                if (line ~ ("(^|[[:space:]\"(;&|!])" ccword "\"?[[:space:]].*[[:space:]](-I|-o|-c|-fsyntax-only)([[:space:]]|$)")) inv = 1
            }
            if (!inv) next
            if (line ~ /BLZ_CSEM/ || index(line, exempt) > 0) next
            spelled = 1
            for (i = 1; i <= nflags; i++) if (index(line, flag[i]) == 0) spelled = 0
            if (spelled) next
            printf "%s:%d: %s\n", FILENAME, FNR, line
        }' "$@"
}

# The SIZE rule (tools/cflags.sh, BLZ_CSIZE): every gcc LINK of emitted C in
# the toolchain — blitz.sh, bin/, tools/ — drops unreached sections. A link is a
# gcc line carrying the semantic flags and an `-o` that stops before the link:
# not a compile (`-c`), an assembly (`-S`), a preprocessing (`-E`, which
# tools/c_env_names.sh asks for the environment's macros), a check
# (`-fsyntax-only`) or a header precompile (`-x c-header`, tools/pch.sh — a
# `-Wl,` flag on one makes gcc try to link the header). Test scripts are out of scope: they
# need a program to run, not a small one.
scan_size() {
    awk -v exempt="$EXEMPT" -v ccword="$CCWORD" '
        {
            line = $0
            if (line !~ ("(^|[[:space:]\"(;&|!])" ccword "\"?[[:space:]]")) next
            if (line !~ /BLZ_CSEM/) next
            if (line !~ /[[:space:]]-o[[:space:]]/) next
            if (line ~ /[[:space:]]-[cES][[:space:]]/ || line ~ /-fsyntax-only/ || line ~ /-x[[:space:]]+c-header/) next
            if (line ~ /BLZ_CSIZE/ || index(line, exempt) > 0) next
            printf "%s:%d: %s\n", FILENAME, FNR, line
        }' "$@"
}

if [ "${1:-}" = "--self-test" ]; then
    WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
    printf '%s\n' 'gcc -I lib out.c -o out -O0 -lm -w' \
        'if ! "$CC_WRAP" gcc -I "$LIB" "$src" -c -o x.o; then' \
        '#   gcc -I lib build/output.c -o build/blitzc_base -O2' \
        'clang -I lib out.c -o out -O0 -lm -w' \
        '"$BLZ_EDIT_CC" -I "$LIB_DIR" "$src" -o "$out" -O0 -w' \
        '"${BLZ_CC[@]}" -I "$LIB_DIR" "$C_WORK" -o "$BIN_WORK"' \
        'gcc -fwrapv -I lib a.c -o a -O3' > "$WORK/a.sh"
    printf '%s\n' '    sh(["gcc", "-I", str(LIB), str(C), "-O3",' \
        '        "gcc", "-I", str(LIB), str(C),' \
        '    subprocess.run("gcc -I lib a.c -o a", shell=True)' \
        '    p = subprocess.run([CC, "-w", "-O0", "-I", lib, c_file, "-o", exe])' > "$WORK/b.py"
    printf '%s\n' '    mut cmd: string = "gcc -fsyntax-only -w -I \"".concat(arena, d)' > "$WORK/c.blz"
    got=$(scan "$WORK/a.sh" "$WORK/b.py" "$WORK/c.blz" | wc -l)
    if [ "$got" -ne 12 ]; then
        echo "✗ lint_cflags self-test: expected 12 unflagged compiler lines reported (one spells only part of BLZ_CSEM), got $got" >&2
        exit 1
    fi
    # ...and the three ways a line satisfies the rule are all accepted.
    printf '%s\n' 'gcc $BLZ_CSEM -I lib a.c -o a' "gcc $CSEM_FLAGS -I lib a.c -o a" \
        "gcc base.c -o base -O2   # $EXEMPT (the C baseline)" \
        'echo "gcc takes 171 ms at -O0"' > "$WORK/ok.sh"
    printf '%s\n' '    res["stage"] = "gcc" if gcc_fail else stage_of(err)' > "$WORK/ok.py"
    got=$(scan "$WORK/ok.sh" "$WORK/ok.py" | wc -l)
    if [ "$got" -ne 0 ]; then
        echo "✗ lint_cflags self-test: a compliant line was reported" >&2
        exit 1
    fi
    # The size rule: a link without BLZ_CSIZE is reported; a compile-only line,
    # a preprocessing, a syntax check, a header precompile and a compliant link
    # are not.
    printf '%s\n' 'gcc $BLZ_CSEM -I lib a.c -o a -O2 -lm' \
        'gcc $BLZ_CSEM -I lib -c a.c -o a.o' 'gcc $BLZ_CSEM -I lib -fsyntax-only a.c' \
        'gcc $BLZ_CSEM -I lib -dM -E a.c -o a.txt' \
        'gcc $BLZ_CSEM -I lib -x c-header lib/p.h -o p.h.gch' \
        'gcc $BLZ_CSEM $BLZ_CSIZE -I lib a.c -o a -O2 -lm' \
        '"$BLZ_EDIT_CC" $BLZ_CSEM -I lib a.c -o a -O0 -lm' \
        '"$cc" $BLZ_CSEM -I lib -x c-header p.h -o p.h.gch' > "$WORK/size.sh"
    got=$(scan_size "$WORK/size.sh" | wc -l)
    if [ "$got" -ne 2 ]; then
        echo "✗ lint_cflags self-test: expected 2 unsized links reported, got $got" >&2
        exit 1
    fi
    exit 0
fi

fail=0

# 1. Every gcc invocation carries the flags. The file set is every tracked file
#    that can hold a command line; build/ and generated C are not sources.
#    The docs are included because their gcc recipes (seeding the compiler,
#    wrapping a C library) are what an agent copies; the benchmark result
#    write-ups are not, because they record what WAS run on a given day. This file is excluded too: its --self-test fixtures ARE
#    unflagged gcc lines, on purpose.
mapfile -t FILES < <(git ls-files --cached --others --exclude-standard -- '*.sh' '*.py' '*.ps1' '*.yml' '*.yaml' \
    'blitz.sh' 'bin/*' 'src/*.blz' 'test/*.c' '*.md' 2>/dev/null \
    | grep -v -e '^benchmark/.*\.md$' -e '^tools/lint_cflags\.sh$' | sort -u)
if [ "${#FILES[@]}" -lt 20 ]; then
    echo "✗ lint_cflags found only ${#FILES[@]} files to scan — the file list broke, which would scan nothing silently" >&2
    exit 1
fi
BAD=$(scan "${FILES[@]}")
if [ -n "$BAD" ]; then
    echo "✗ a C compiler invoked on emitted C without the semantic flags (tools/cflags.sh):" >&2
    printf '%s\n' "$BAD" | sed 's/^/    /' >&2
    echo "  Pass \"\$BLZ_CSEM\" (source tools/cflags.sh), or mark a line that compiles" >&2
    echo "  C Blitz never emitted with: # $EXEMPT" >&2
    fail=1
fi

# 2. The shell copy and the Blitz copy name the same flags.
mapfile -t LINK_FILES < <(git ls-files --cached --others --exclude-standard -- 'blitz.sh' 'bin/*' 'tools/*.sh' 2>/dev/null | grep -v -e '^tools/lint_cflags\.sh$' | sort -u)
UNSIZED=$(scan_size "${LINK_FILES[@]}")
if [ -n "$UNSIZED" ]; then
    echo "✗ a link of emitted C without the size flags (tools/cflags.sh BLZ_CSIZE):" >&2
    printf '%s\n' "$UNSIZED" | sed 's/^/    /' >&2
    echo "  Pass \"\$BLZ_CSIZE\" beside \"\$BLZ_CSEM\", or it links every prelude function" >&2
    echo "  whether the program calls it or not." >&2
    fail=1
fi

SH_VAL=$(sed -n 's/^export BLZ_CSEM="\(.*\)"$/\1/p' tools/cflags.sh)
BLZ_VAL=$(sed -n 's/^const BLZ_CSEM: string = "\(.*\)"$/\1/p' src/graph.blz)
if [ -z "$SH_VAL" ] || [ "$SH_VAL" != "$BLZ_VAL" ]; then
    echo "✗ the semantic C flags disagree: tools/cflags.sh says '$SH_VAL', src/graph.blz says '$BLZ_VAL'" >&2
    fail=1
fi

[ "$fail" -eq 0 ] && echo "✅ every C compiler invocation on emitted C carries $SH_VAL."
exit $fail
