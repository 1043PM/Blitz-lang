#!/usr/bin/env bash
#
# The cost of carrying types as text, measured the same way before and after
# every phase of R74.
#
# WHAT IT REPORTS, in the order it can be trusted:
#   1. exact call counts of the type-text helpers, compiling src/main.blz — the
#      same instrumented build tools/work_budget.sh makes, so the numbers are
#      deterministic and comparable across machines and across concurrent load;
#   2. peak RSS and minor page faults of one self-compile — a property of the
#      allocations, nearly independent of load;
#   3. wall time of the self-compile (hyperfine, -N, warmup 2, 10 runs) — the
#      number concurrent agents distort most, so read it last.
#
# A phase that claims no cost change shows (1) and (2) unchanged; one that
# claims a saving shows where in (1) it came from.
#
# Usage:
#   tools/type_perf.sh [blitzc-output.c] [label]   # default build/output.c
#   tools/type_perf.sh --compare A.txt B.txt       # side by side, with deltas
set -euo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
HELPERS="Ty_parse Ty_parse_at Ty_parse_exact Ty_canonical Ty_c Ty_subst TC_type_base TC_strip_ptr TC_drop_type_args TC_type_args_of TC_is_ptr_type TC_resolve_expr_type TC_canonical_value_type TC_canonical_type TC_inst_text TC_resolve_text TC_value_text TC_receiver_type_text Rec_text Rec_slot_text CodeGen_resolve_type_name CodeGen_recorded_type CodeGen_ty_subst CodeGen_decl_c_type String_eq"

if [ "${1:-}" = "--compare" ]; then
    python3 - "$2" "$3" <<'PY'
import sys
def load(p):
    d = {}
    for l in open(p):
        k, _, v = l.rstrip("\n").partition("\t")
        if v: d[k] = v
    return d
a, b = load(sys.argv[1]), load(sys.argv[2])
print("%-28s %16s %16s %10s" % ("", a.get("label", "A"), b.get("label", "B"), "delta"))
for k in a:
    if k == "label": continue
    va, vb = a.get(k, "0"), b.get(k, "0")
    try:
        fa, fb = float(va), float(vb)
        d = "%+.1f%%" % (100.0 * (fb - fa) / fa) if fa else "n/a"
    except ValueError:
        d = ""
    print("%-28s %16s %16s %10s" % (k, va, vb, d))
PY
    exit 0
fi

src="${1:-$REPO/build/output.c}"
label="${2:-$(git -C "$REPO" rev-parse --short HEAD)}"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/type_perf.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
# shellcheck disable=SC1091
. "$REPO/tools/cflags.sh"
export BLITZ_HOME="$REPO"

echo -e "label\t$label"
# (1) exact counts — the work budget's instrumented build and its profile.
"$REPO/tools/work_budget.sh" --profile "$src" "$tmp/profile.txt" >/dev/null
echo -e "calls_total\t$(awk '{s += $1} END {print s}' "$tmp/profile.txt")"
for h in $HELPERS; do
    echo -e "calls_$h\t$(awk -v n="$h" '$2 == n {print $1; f = 1} END {if (!f) print 0}' "$tmp/profile.txt")"
done
# (2) and (3) on an -O2 build, the one blz rebuild makes.
gcc $BLZ_CSEM $BLZ_CSIZE -I "$REPO/lib" "$src" -o "$tmp/blitzc" -O2 -lm -lpthread -w
python3 - "$tmp/blitzc" "$tmp/self.c" "$REPO" <<'PY2'
import resource, subprocess, sys
subprocess.run([sys.argv[3] + "/tools/blzc.sh", sys.argv[1], "run", "src/main.blz", sys.argv[2]], cwd=sys.argv[3],
               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
u = resource.getrusage(resource.RUSAGE_CHILDREN)
print("peak_rss_kb\t%d" % u.ru_maxrss)
print("minor_faults\t%d" % u.ru_minflt)
PY2
( cd "$REPO" && hyperfine -N -w 2 -r 10 --export-json "$tmp/h.json" "$REPO/tools/blzc.sh $tmp/blitzc run src/main.blz $tmp/self.c" >/dev/null 2>&1 )
python3 - "$tmp/h.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["results"][0]
print("self_compile_mean_s\t%.4f" % r["mean"])
print("self_compile_min_s\t%.4f" % r["min"])
PY
