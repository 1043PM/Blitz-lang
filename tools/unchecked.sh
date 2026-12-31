# WHAT A CHECK SAYS WHEN IT CHECKED NOTHING — ONE PLACE. Sourced, never run.
#
# A check that lacks what it needs used to print a line and exit 0. Whoever read
# the status, `blz check` first, took it for a pass: the 32-bit and the wasm
# target were green on every machine without their toolchains. Nothing was found
# wrong there, and nothing was looked at.
#
# THE RULE. A check that did not look has a status of its own, 3, and leaves a
# line that says what was not looked at and why. A runner keeps the two apart:
# `blz test` counts such a test as not run, and `blz check` never ends in "All
# checks passed" with such a line written: it names each one and exits 3.
#
# A check that looked at nothing ENDS in the call, which exits:
#   blz_unchecked <what> <needs>   something is missing here that can be installed.
#                                  Under CI, which installs it, this is a failure (1).
#   blz_not_here <what> <where>    this platform or this configuration has no such thing.
#
# A check that looked at the rest GOES ON after the call, and its line is kept:
#   blz_part_unchecked <what> <needs> || <fail>    returns 0; under CI, 1.
#   blz_part_not_here <what> <where>               returns 0.
#
# Only the first two make a 3 mean "it did not look", and only for the script that
# called them: they sign with its name. After a part, a 3 is a failure like another.
#
# In a test of the suite only the test itself writes and signs, told by its process
# (BLITZ_UNCHECKED_OF): what a tool that it runs says is of the test's fixture, not of
# this tree, and is only printed. A command of blitz.sh that a test runs has a record of
# its own, as when it is run by hand.
#
# A runner of checks:
#   blz_unchecked_open <dir>       the file the lines go to (BLITZ_UNCHECKED), one for each
#                                  run, in a directory the caller removes. A run inside
#                                  another one writes to that one's, and leaves it the status.
#   blz_or_unchecked <command...>  run a check: 0 when it passes and when it signed that it
#                                  could not look, else its status.
#   blz_unchecked_said             name what was not checked; 1 when there is nothing.
#   blz_unchecked_end <status>     the status this run ends with: 3 where it would be 0, the
#                                  file is this run's own and has a line, which is then named.
#
# tools/lint_unchecked.sh looks for the checks that leave early with a 0 by another way.

# Whether what this script says goes to the record.
blz_unchecked_heard() { [ -n "${BLITZ_UNCHECKED:-}" ] && [ "${BLITZ_UNCHECKED_OF:-$$}" = "$$" ]; }

blz_part_not_here() {
    printf '\033[33m⚠ NOT CHECKED: %s — it needs %s\033[0m\n' "$1" "$2" >&2
    ! blz_unchecked_heard || printf '%s — it needs %s\n' "$1" "$2" >> "$BLITZ_UNCHECKED"
}

blz_part_unchecked() {
    if [ -n "${CI:-}" ]; then
        printf '\033[31m✗ %s cannot be checked: it needs %s\033[0m\n' "$1" "$2" >&2
        return 1
    fi
    blz_part_not_here "$@"
}

# In a subshell the exit would end that alone and the check would go on: not signed.
blz_not_here() {
    blz_part_not_here "$@"
    ! blz_unchecked_heard || [ "$BASH_SUBSHELL" -gt 0 ] || printf '%s\n' "$0" > "$BLITZ_UNCHECKED.whole"
    exit 3
}

blz_unchecked() {
    [ -z "${CI:-}" ] || { blz_part_unchecked "$@"; exit 1; }
    blz_not_here "$@"
}

blz_unchecked_open() {
    [ -z "${BLITZ_UNCHECKED_OF:-}" ] || unset BLITZ_UNCHECKED BLITZ_UNCHECKED_OF
    BLZ_UNCHECKED_OWN=""
    [ -z "${BLITZ_UNCHECKED:-}" ] || return 0
    BLZ_UNCHECKED_OWN=1
    export BLITZ_UNCHECKED="$1/unchecked"
    : > "$BLITZ_UNCHECKED"
}

blz_or_unchecked() {
    local lines="$BLITZ_UNCHECKED.$BASHPID" rc=0 by a
    BLITZ_UNCHECKED="$lines" "$@" || rc=$?
    if [ "$rc" -eq 3 ] && [ -s "$lines.whole" ]; then
        by=$(cat "$lines.whole")
        for a in "$@"; do [ "$a" != "$by" ] || rc=0; done
    fi
    [ ! -s "$lines" ] || cat "$lines" >> "$BLITZ_UNCHECKED"
    rm -f "$lines" "$lines.whole"
    return "$rc"
}

blz_unchecked_said() {
    [ -s "$BLITZ_UNCHECKED" ] || return 1
    echo -e "\033[33mNOT CHECKED on this machine:\033[0m"
    sort -u "$BLITZ_UNCHECKED" | sed 's/^/  - /'
}

blz_unchecked_end() {
    if [ "$1" -eq 0 ] && [ -n "$BLZ_UNCHECKED_OWN" ] && blz_unchecked_said; then return 3; fi
    return "$1"
}
