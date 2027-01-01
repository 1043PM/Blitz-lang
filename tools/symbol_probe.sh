#!/usr/bin/env bash
#
# The symbol probe over the repo's own Blitz: every name each emitted program
# uses in call, type or field position, asked of the registries codegen owns.
#
# WHY. "A stage emits before it has resolved" is the defect class that kept
# reaching GCC under new names — `push` for `h.v.push(7)`, `StringBuilder` in a
# file that never imported it — and each instance was closed when an author hit
# it (R57 §4). This asks the question of every emitted name at once, so
# the class is a count: zero means every name codegen emits is one a registry
# answers for, and anything else is the list of the next escapes.
#
# The compiler side is src/codegen_symprobe.blz: with BLITZ_SYMBOL_PROBE set it
# reads the emitted unit back and writes one SYMPROBE line per unowned use plus a
# SYMPROBE_SUMMARY line to stderr, changing nothing it emits.
#
# USAGE
#   tools/symbol_probe.sh [binary]             # whole corpus: counts + every unowned use; exit 1 on any
#   tools/symbol_probe.sh [binary] --raw FILE  # also keep the raw lines in FILE
#   tools/symbol_probe.sh [binary] --self-test # prove the probe sees a planted escape
#
# The corpus is tools/blz_corpus.sh all — every .blz that is ours, the compiler's
# own src/main.blz included — compiled as a plain compile (a definitions-only
# module emits too). A file the compiler rejects is not scanned: nothing of it
# reached GCC.

set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2

BIN="build/blitzc"
RAW=""
SELFTEST=0
while [ $# -gt 0 ]; do
    case "$1" in
        --raw)       RAW="${2:-}"; shift 2 ;;
        --self-test) SELFTEST=1; shift ;;
        -*)          echo "symbol_probe.sh: unknown flag '$1'" >&2; exit 2 ;;
        *)           BIN="$1"; shift ;;
    esac
done
BIN="$(realpath "$BIN")" || exit 2
[ -x "$BIN" ] || { echo "symbol_probe.sh: '$BIN' is not an executable compiler" >&2; exit 2; }

TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT
export BIN TMPD

if [ "$SELFTEST" -eq 1 ]; then
    # Plant one escape per position in a unit the probe reports clean, and
    # require each to be named — a probe nobody has watched fire proves nothing.
    # The plants are what the class looked like when it reached GCC: a method
    # name with no type prefix (c077ce7), a type nothing declares in this unit,
    # and a field no owned aggregate has.
    cat > "$TMPD/fixture.blz" <<'EOF'
struct Box
    n: i64
end

fn bump(b: *Box) -> i64
    b.n = b.n + 1
    return b.n
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    mut v: Vec<i64> = Vec.new(&a, 4)
    v.push(1)
    // Box.alloc is called so its body is in the unit for the type plant:
    // a body nothing reaches is not emitted (src/codegen_reach.blz).
    mut b: *Box = Box.alloc(&a)
    b.n = v[0]
    println(bump(b))
end
EOF
    if ! BLITZ_SYMBOL_PROBE=1 "$BIN" "$TMPD/fixture.blz" "$TMPD/clean.c" 2> "$TMPD/clean.err"; then
        echo "symbol_probe.sh --self-test: the fixture did not compile" >&2
        cat "$TMPD/clean.err" >&2
        exit 1
    fi
    if grep -q '^SYMPROBE	' "$TMPD/clean.err" || ! grep -q '^SYMPROBE_SUMMARY' "$TMPD/clean.err"; then
        echo "symbol_probe.sh --self-test: the clean fixture is not reported clean" >&2
        cat "$TMPD/clean.err" >&2
        exit 1
    fi
    # The plants, each a one-token damage to the emitted unit.
    sed -e 's/__blitz_own_Vec_i64_push(/push(/' \
        -e 's/^Box\* __blitz_own_Box_alloc(/NoSuchType* __blitz_own_Box_alloc(/' \
        -e 's/b->n = /b->no_such_field = /' "$TMPD/clean.c" > "$TMPD/planted.c"
    BLITZ_SYMBOL_PROBE="$TMPD/planted.c" "$BIN" "$TMPD/fixture.blz" "$TMPD/again.c" 2> "$TMPD/planted.err"
    fail=0
    for want in "call	push" "type	NoSuchType" "field	no_such_field"; do
        if ! grep -qF "SYMPROBE	$want	" "$TMPD/planted.err"; then
            echo "symbol_probe.sh --self-test: planted '$want' was not reported" >&2
            fail=1
        fi
    done
    if [ "$fail" -ne 0 ]; then cat "$TMPD/planted.err" >&2; exit 1; fi
    echo "symbol_probe.sh --self-test: clean unit reported clean; 3 planted escapes (call, type, field) each reported"
    exit 0
fi

# The corpus compiled once with the probe on (tools/corpus_emit.sh); each
# input's probe lines are prefixed with the input that produced them.
PASS="$(tools/corpus_emit.sh --for "$BIN")" || exit 2
[ "$PASS" = "${BLITZ_CORPUS_EMIT:-}" ] || OWN_PASS="$PASS"
trap 'rm -rf "$TMPD" ${OWN_PASS:+"$OWN_PASS"}' EXIT
awk -F'\t' -v d="$PASS/u" '{
    f = $3; err = d "/" $1 ".err"
    while ((getline l < err) > 0) if (l ~ /^SYMPROBE/) print f "\t" l
    close(err)
}' "$PASS/index.tsv" > "$TMPD/all.tsv"
[ -n "$RAW" ] && cp "$TMPD/all.tsv" "$RAW"

scanned=$(grep -c "	SYMPROBE_SUMMARY	" "$TMPD/all.tsv")
if [ "$scanned" -eq 0 ]; then
    echo "symbol_probe.sh: no SYMPROBE_SUMMARY lines — is '$BIN' built with src/codegen_symprobe.blz?" >&2
    exit 1
fi

# Totals per position over every scanned unit: unowned/checked.
awk -F'\t' '
    $2 == "SYMPROBE_SUMMARY" {
        for (i = 3; i <= NF; i++) { split($i, kv, "="); split(kv[2], nm, "/"); bad[kv[1]] += nm[1]; all[kv[1]] += nm[2] }
    }
    END { for (p in all) printf "  %-6s %d unowned of %d checked\n", p, bad[p], all[p] }
' "$TMPD/all.tsv" | sort
echo "  ($scanned emitted units scanned)"

# Every unowned use, once per (position, name, source line) — a file the
# corpus compiles twice (an import) reports its line once.
awk -F'\t' '$2 == "SYMPROBE" { k = $3 "\t" $4 "\t" $5; if (!(k in seen)) { seen[k] = 1; print k } }' "$TMPD/all.tsv" \
    | sort > "$TMPD/unowned.tsv"
n=$(wc -l < "$TMPD/unowned.tsv")
if [ "$n" -gt 0 ]; then
    echo "symbol_probe.sh: $n distinct emitted use(s) no registry owns:"
    sed 's/^/  /' "$TMPD/unowned.tsv"
    exit 1
fi
echo "symbol_probe.sh: every emitted name resolves to a registry codegen owns"
