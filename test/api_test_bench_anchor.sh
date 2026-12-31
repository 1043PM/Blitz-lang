#!/usr/bin/env bash
# The nightly judges each night by three rules (.github/scripts/bench.py,
# compare), and this holds each to what it must decide, in both directions —
# a regression it must report and noise it must not:
#   1. peak RSS drifting up in steps under +10% (the self-compile's +7.8%
#      then +3.1%) is reported against the anchor once it adds up past +10%;
#      the previous night alone never sees it;
#   2. a reported counter's anchor moves to the night that reported it, so
#      the same level is not reported again the next night;
#   3. a night below the anchor lowers it: a regression after an improvement
#      is measured from the improvement;
#   4. a small program's peak RSS moving by the measured noise floor or less
#      (#811: +22%, +328 KB on ~1.7 MB) is no regression; past the floor and
#      past +10% it is;
#   5. wall time: one slow night is no regression, two running are (reported
#      once), and without --wall-gate (a hosted runner) neither is;
#   6. a program that did not build carries its anchor through the night it
#      was not measured; a baseline written before anchors anchors at itself.
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
python3 - "$REPO/.github/scripts" <<'PY'
import copy, sys
sys.path.insert(0, sys.argv[1])
import bench as b

bad = []
n = [0]


def night(progs):
    """A doc of one night: {name: (rss_kb, minflt, wall_s)}."""
    n[0] += 1
    return {"sha": f"{n[0]:040d}", "date": f"2026-12-{n[0]:02d}T00:00:00Z",
            "results": {k: {"exit": 0, "rss_kb": r, "rss_levels": [r], "minflt": f, "wall_s": w}
                        for k, (r, f, w) in progs.items()}}


def run(seq, wall_gate=True):
    """Replay nights in order; the regressions of each."""
    base, out = None, []
    for doc in seq:
        doc = copy.deepcopy(doc)
        _, reg = b.compare(doc, base, wall_gate)
        out.append(reg)
        base = doc
    return out, base


# 1-2. 416848 -> +7.8% -> +3.1% more (+11.1%): reported on the second step only,
#      against the anchor, and not again on a third night at the same level.
seq = [night({"selfcompile": (416848, 109432, 2.2)}), night({"selfcompile": (449272, 112000, 2.2)}),
       night({"selfcompile": (463200, 113000, 2.2)}), night({"selfcompile": (463100, 113000, 2.2)})]
got, _ = run(seq)
if got[1] or not got[2] or "anchor" not in got[2][0] or got[3]:
    bad.append(f"1-2: a +7.8% then +3.1% drift reported as {got}")
# The previous night alone: every step is under +10%.
if any((s2["results"]["selfcompile"]["rss_kb"] - s1["results"]["selfcompile"]["rss_kb"])
       > 0.10 * s1["results"]["selfcompile"]["rss_kb"] for s1, s2 in zip(seq, seq[1:])):
    bad.append("1: the drift's steps are not each under +10% — the case does not test the anchor")

# 3. Down 20%, then up +6.25% and +5.4% — +12% from the improvement, in steps
#    under +10%: reported, though below the first night.
got, _ = run([night({"p": (100000, 20000, 1.0)}), night({"p": (80000, 20000, 1.0)}),
              night({"p": (85000, 20000, 1.0)}), night({"p": (89600, 20000, 1.0)})])
if any(got[:3]) or not got[3]:
    bad.append(f"3: a +12% drift after a -20% improvement reported as {got}")

# 4. A ~1.7 MB program: +328 KB (+22%, #811's result_err) is noise; one past
#    the floor and past +10% is not.
fl = b.NOISE_FLOOR["rss_kb"]
got, _ = run([night({"p": (1476, 93, 0.02)}), night({"p": (1804, 91, 0.02)}), night({"p": (1476 + fl, 93, 0.02)})])
if any(got):
    bad.append(f"4: RSS noise within the floor reported: {got}")
got, _ = run([night({"p": (1476, 93, 0.02)}), night({"p": (1476 + fl + 4, 93, 0.02)})])
if not got[1]:
    bad.append(f"4: +{fl + 4} KB (+{(fl + 4) / 1476:.0%}) on 1476 KB, past the floor, was not reported")

# 5. Wall: 0.2 s, one night at 0.3 s, back: nothing. 0.2 s, then 0.3 s twice:
#    reported once, on the second; a third slow night is the new level. No
#    --wall-gate: never.
got, _ = run([night({"p": (50000, 9000, w)}) for w in (0.2, 0.3, 0.2, 0.2)])
if any(got):
    bad.append(f"5: one slow night reported: {got}")
steps = [night({"p": (50000, 9000, w)}) for w in (0.2, 0.2, 0.3, 0.3, 0.3)]
got, _ = run(steps)
if got[2] or not got[3] or got[4]:
    bad.append(f"5: a persistent +50% wall reported as {got}, not once on its second night")
got, _ = run(steps, wall_gate=False)
if any(got):
    bad.append(f"5: wall reported without --wall-gate: {got}")

# 6. Night 2 does not build; night 3 is +6% over night 2's baseline but +12%
#    over the anchor it carried: reported.
s = [night({"p": (100000, 25000, 1.0)}), night({"p": (100000, 25000, 1.0)}), night({"p": (106000, 25000, 1.0)})]
s[1]["results"]["p"] = {"exit": None, "error": "gcc: x"}
s.append(night({"p": (112000, 25000, 1.0)}))
s[2]["results"]["p"]["rss_kb"] = 94000
s[2]["results"]["p"]["rss_levels"] = [94000]
got, last = run(s)
if not got[1] or got[2] or not got[3]:
    bad.append(f"6: a night that did not build lost the anchor: {got}")
old = night({"p": (100000, 25000, 1.0)})  # no anchor, no wall_recent: a baseline from before
doc = night({"p": (111000, 25000, 1.0)})
_, reg = b.compare(doc, old, True)
if not reg or doc["results"]["p"]["anchor"]["rss_kb"]["value"] != 111000:
    bad.append(f"6: a baseline without anchors was not its own anchor: {reg}")

for m in bad:
    print("FAIL:", m)
sys.exit(1 if bad else 0)
PY
echo "OK: bench.py reports drift against the anchor, not noise under the floor, and a wall time only when it stays slow"
