#!/usr/bin/env bash
#
# The canonicity probe over the repo's own Blitz: is every type the typechecker
# writes spelled the one way its readers parse it?
#
# WHY. A type is a *Ty, printed only where it is emitted or reported, and
# Ty_parse silently drops what it cannot place — so a printer that wrote
# `Vec*<i64>*` would be read back as `Vec*` and nothing would report it. The
# compiler side is src/canon_probe.blz: with BLITZ_CANON_PROBE set, every hooked
# type write's canonical spelling is parsed exactly and printed back, and one
# that does not round-trip is reported with its site — the printer and the
# parser cannot drift apart. The port of type text to *Ty values
# (R74) held this at 0 from P3.
#
# NON-VACUITY. The hooked sites are read off src/ (every TC_canon /
# TC_canon_list / CanonProbe_note call), and the run fails when one of them
# inspected no write over the whole corpus: a site wired to a path nothing
# reaches would otherwise report 0 divergences and prove nothing.
#
# USAGE
#   tools/canon_probe.sh [binary]             # summary: writes per site, divergences per site
#   tools/canon_probe.sh [binary] --show SITE # the distinct divergent texts of one site
#   tools/canon_probe.sh [binary] --zero      # also fail on any divergence (the P3 gate)
# EVIDENCE(ast-canon): each type write is parsed back
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2

BIN="build/blitzc"
SHOW=""
ZERO=0
while [ $# -gt 0 ]; do
    case "$1" in
        --show) SHOW="${2:-}"; shift 2 ;;
        --zero) ZERO=1; shift ;;
        -*)     echo "canon_probe.sh: unknown flag '$1'" >&2; exit 2 ;;
        *)      BIN="$1"; shift ;;
    esac
done
BIN="$(realpath "$BIN")" || exit 2
tmp=$(mktemp -d "${TMPDIR:-/tmp}/canon_probe.XXXXXX")
PASS="$(tools/corpus_emit.sh --for "$BIN")" || { rm -rf "$tmp"; exit 2; }
[ "$PASS" = "${BLITZ_CORPUS_EMIT:-}" ] || OWN_PASS="$PASS"
trap 'rm -rf "$tmp" ${OWN_PASS:+"$OWN_PASS"}' EXIT

# The corpus compiled once with the probe on (tools/corpus_emit.sh); each
# input's probe lines keep the input that produced them, so a divergence
# reported inside an imported std/ file still names the program that reached it.
awk -F'\t' -v d="$PASS/u" '{
    f = $3; err = d "/" $1 ".err"
    while ((getline l < err) > 0) if (l ~ /^CANONPROBE\t/) print f "\t" l
    close(err)
}' "$PASS/index.tsv" > "$tmp/all.tsv"

# The hooked sites, read off the source rather than listed here.
grep -ohE '(TC_canon|TC_canon_ty|TC_canon_list|CanonProbe_note)\((tc|scope\.canon), ("[a-z0-9.-]+"|arena, "[a-z0-9.-]+")' src/*.blz \
    | grep -oE '"[a-z0-9.-]+"' | tr -d '"' | sort -u > "$tmp/sites"

if [ -n "$SHOW" ]; then
    awk -F'\t' -v s="$SHOW" '$2 == "CANONPROBE" && $3 != "count" && $4 == s {print $3 "\t" $5 "\t" $6 "\t" $7}' "$tmp/all.tsv" | sort | uniq -c | sort -rn
    exit 0
fi

python3 - "$tmp/all.tsv" "$tmp/sites" "$ZERO" <<'PY'
import sys, collections
rows = [l.rstrip("\n").split("\t") for l in open(sys.argv[1]) if l.strip()]
sites = [s.strip() for s in open(sys.argv[2]) if s.strip()]
zero = sys.argv[3] == "1"
writes = collections.Counter()
div = collections.Counter()
distinct = collections.defaultdict(set)
for r in rows:
    if len(r) < 5: continue
    kind, site = r[2], r[3]
    if kind == "count":
        writes[site] += int(r[4])
    else:
        div[site] += 1
        distinct[site].add((kind, r[4]))
print("%-28s %12s %10s %9s" % ("site", "writes", "divergent", "distinct"))
for s in sorted(set(sites) | set(writes), key=lambda s: -writes[s]):
    print("%-28s %12d %10d %9d" % (s, writes[s], div[s], len(distinct[s])))
dead = [s for s in sites if writes[s] == 0]
total = sum(div.values())
print("\n%d writes inspected at %d sites; %d divergent (%d distinct texts)" % (sum(writes.values()), len(sites), total, sum(len(v) for v in distinct.values())))
fail = False
if dead:
    print("✗ hooked site(s) that inspected no write over the whole corpus — wired to nothing: " + ", ".join(dead))
    fail = True
if zero and total:
    print("✗ %d type write(s) are not canonical — see --show <site>; docs/ai/skills/01_ast_architecture.md §7" % total)
    fail = True
sys.exit(1 if fail else 0)
PY
