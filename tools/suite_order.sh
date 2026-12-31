#!/usr/bin/env bash
#
# THE ORDER THE SUITE STARTS ITS SHELL TESTS IN: the slowest first, by the
# seconds a run of the suite recorded.
#
# WHY. The tests share the suite's workers, so a slow one started late runs on
# alone after the others are done, every other worker idle: 39 s of the 361 the
# shell tests took in the train of 2026-12-25 were api_test_string_readers.sh by
# itself, the last but a few of the list. Started first it ends among the rest.
#
# WHAT. The list as it is given, NUL-separated, put in another order and
# nothing else: every entry comes out once, whatever the record says. A test the
# record does not name goes first, since nobody knows how long it takes and a
# slow one must not end up last; then the ones it names, the slowest at the
# head. How many had no time is said, on stderr. Where there is no record that
# is all of them, in the order they came. A test the record names that is not in
# the list is not run.
#
# THE RECORD. The suite writes build/suite_times.tsv when it passes, a row per
# test (its name, its milliseconds), and this tree's own is read before the
# committed one, tools/suite_times.tsv, which a fresh checkout has: the merge
# train starts from one each time. It decides nothing but the order, so an old
# one costs seconds, never a test; --update writes it from
# build/suite_times.tsv.
#
# Usage:
#   tools/suite_order.sh <list> [<record>...]   # the list in order, NUL-separated (first record that is there)
#   tools/suite_order.sh --update               # build/suite_times.tsv → tools/suite_times.tsv
#   tools/suite_order.sh --self-test
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"

order() {   # order <list> [<record>...]
    local list="$1" r rec=/dev/null; shift
    for r in "$@"; do [ -s "$r" ] && { rec="$r"; break; }; done
    # <ms> TAB <place in the list> TAB <path>: the unrecorded (a time past any),
    # then the slowest first, ties in the list's order. A path holds no newline
    # and no tab.
    tr '\0' '\n' < "$list" | awk -F'\t' -v rec="$rec" '
        BEGIN { while ((getline line < rec) > 0) if (split(line, f, "\t") == 2 && f[2] ~ /^[0-9]+$/) ms[f[1]] = f[2] }
        $0 != "" { n = $0; sub(/.*\//, "", n); all++; if (!(n in ms)) none++; printf "%d\t%d\t%s\n", (n in ms) ? ms[n] : 999999999, NR, $0 }
        END { if (none) printf "suite order: %d of %d shell tests have no recorded time and start first (tools/suite_order.sh --update)\n", none, all > "/dev/stderr" }' \
        | sort -t "$(printf '\t')" -k1,1nr -k2,2n | cut -f3- | tr '\n' '\0'
}

self_test() {   # self_test <scratch>
    local t="$1" bad=0 got
    printf '%s\0' /x/a.sh /x/b.sh /x/c.sh /x/d.sh "/x/with space.sh" > "$t/list"
    printf 'c.sh\t9000\nb.sh\t70000\ngone.sh\t99999\nnot a row\nd.sh\tmany\n' > "$t/record"
    want() {   # want <what> <how many have no time> <expected, |-separated> <record>...
        local what="$1" none="$2" exp="$3" said; shift 3
        got="$(order "$t/list" "$@" 2> "$t/said" | tr '\0' '|')"
        [ "$got" = "$exp" ] || { echo "✗ suite_order self-test: $what: $got, not $exp"; bad=1; }
        said="$(cat "$t/said")"
        [ "${said#suite order: "$none" }" != "$said" ] || [ "$none$said" = 0 ] || { echo "✗ suite_order self-test: $what: $none tests have no time, and it says: ${said:-nothing}"; bad=1; }
    }
    want "the unrecorded, then the slowest first, a test that is gone not run" 3 "/x/a.sh|/x/d.sh|/x/with space.sh|/x/b.sh|/x/c.sh|" "$t/record"
    want "no record" 5 "/x/a.sh|/x/b.sh|/x/c.sh|/x/d.sh|/x/with space.sh|"
    want "a record that is not there" 5 "/x/a.sh|/x/b.sh|/x/c.sh|/x/d.sh|/x/with space.sh|" "$t/none"
    printf 'a.sh\t1\n' > "$t/second"
    want "the first record that is there" 3 "/x/a.sh|/x/d.sh|/x/with space.sh|/x/b.sh|/x/c.sh|" "$t/none" "$t/record" "$t/second"
    printf 'a.sh\t5\nb.sh\t2\nc.sh\t9\nd.sh\t2\nwith space.sh\t7\n' > "$t/whole"
    want "a time for each" 0 "/x/c.sh|/x/with space.sh|/x/a.sh|/x/b.sh|/x/d.sh|" "$t/whole"
    # The committed one reads as a record, and names shell tests of the tree or none.
    awk -F'\t' '!/^#/ && (NF != 2 || $1 !~ /^api_test_.*\.sh$/ || $2 !~ /^[0-9]+$/) { print "✗ tools/suite_times.tsv: not a row: " $0; e = 1 } END { exit e }' "$REPO/tools/suite_times.tsv" || bad=1
    [ "$bad" -eq 0 ] && echo "✓ suite_order self-test: a test with no time first, then the slowest, every test once, with a record, without one and with one that names a test that is gone"
    return "$bad"
}

case "${1:-}" in
    --self-test)
        SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/blitz_suite_order.XXXXXX")" || exit 1
        trap 'rm -rf "$SCRATCH"' EXIT
        self_test "$SCRATCH" ;;
    --update)
        [ -s "$REPO/build/suite_times.tsv" ] || { echo "✗ suite_order: no build/suite_times.tsv — the suite writes it when it passes" >&2; exit 1; }
        { grep '^#' "$REPO/tools/suite_times.tsv"
          awk -F'\t' '$1 ~ /^api_test_/' "$REPO/build/suite_times.tsv" | sort -t "$(printf '\t')" -k2,2nr; } > "$REPO/tools/suite_times.tsv.new" \
            && mv "$REPO/tools/suite_times.tsv.new" "$REPO/tools/suite_times.tsv" ;;
    ""|-*) echo "usage: tools/suite_order.sh <list> [<record>...] | --update | --self-test" >&2; exit 2 ;;
    *) order "$@" ;;
esac
