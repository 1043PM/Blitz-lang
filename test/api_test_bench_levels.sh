#!/usr/bin/env bash
# The nightly compares peak RSS level to level (.github/scripts/bench.py,
# rss_levels; #853): the same binary's self-compile peak falls on one of two
# levels ~12.8 MB apart from run to run, so a side is its levels, and a level is
# compared only with the other side's same level. This holds the split to the
# levels measured there and the comparison to what it must decide:
#   1. the measured self-compile samples split into their two levels, and a
#      level's own spread (~0.2%) never splits;
#   2. a small program's samples, a few KB apart, are one level;
#   3. the same compiler against itself passes on both levels, whichever level
#      each side's lowest and highest run fell on;
#   4. a deliberate +10% (every sample of a side moved up 10.5%) fails on the
#      lower level AND on the upper one;
#   5. a side that landed only on the upper level is not compared with the
#      other side's lower one as if they were the same level;
#   6-8. every program runs RUNS times; one its baseline records as two-level
#      runs on, up to RUNS_LEVELS, until it has seen both, and stays recorded.
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
python3 - "$REPO/.github/scripts" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import bench as b

bad = []
# Self-compile peaks measured for #853 (KB): 38 runs on the lower level, 2 on
# the upper.
low = [448660, 448932, 449024, 449056, 449100, 449272, 449364, 449428, 449444, 449640]
high = [461684, 462216]
lv = b.rss_levels(low + high)
if lv != [448660, 461684]:
    bad.append(f"1: the measured samples split as {lv}, not [448660, 461684]")
if b.rss_levels(low) != [448660]:
    bad.append(f"1: a level's own spread split: {b.rss_levels(low)}")
if b.rss_levels([2188, 2236, 2292, 2304]) != [2188]:
    bad.append(f"2: a small program's samples split: {b.rss_levels([2188, 2236, 2292, 2304])}")


def verdict(head, base):
    """The levels bench.py flags for one program, head and base each a list of
    samples: its own split and its own pairing (rss_levels, rss_pairs)."""
    return [w for w, hv, bv in b.rss_pairs(b.rss_levels(head), b.rss_levels(base))
            if (hv - bv) / bv > b.THRESHOLDS["rss_kb"]]

same = verdict(low[:5] + high[:1], low[5:] + high[1:])
if same:
    bad.append(f"3: the same compiler against itself flagged {same}")
plus = [round(x * 1.105) for x in low + high]
got = verdict(plus, low + high)
if got != ["lower", "upper"]:
    bad.append(f"4: a deliberate +10.5% flagged {got}, not both levels")
# A side that fell only on the upper level reads +2.9% against the other's
# lower one: below the threshold, so it is no regression, and the levels the
# comparison pairs are its lowest with the base's lowest.
if verdict(high, low + high):
    bad.append(f"5: a side on the upper level alone flagged {verdict(high, low + high)}")


def runs(samples, two_levels):
    """best_of over a stubbed measure that yields `samples` as peak RSS in turn
    (wall and faults the run's index): its result."""
    it = iter(samples)
    n = [0]

    def fake(helper, argv, cwd, out=None):
        n[0] += 1
        return (0, float(n[0]), next(it), n[0])
    real, b.measure = b.measure, fake
    try:
        return b.best_of(None, ["x"], ".", two_levels=two_levels)
    finally:
        b.measure = real

# 6. A program not known to fall on two levels runs RUNS times, whatever it shows.
r = runs(low + high, False)
if r["runs"] != b.RUNS:
    bad.append(f"6: an unflagged program ran {r['runs']} times, not RUNS={b.RUNS}")
r = runs(high[:1] + low, False)
if r["runs"] != b.RUNS or not r["rss_two_levels"]:
    bad.append(f"6: a program that showed two levels in RUNS runs was not recorded so: {r}")
# 7. A known one runs on until it has seen both levels, at most RUNS_LEVELS times,
#    and stays known when a run sees one; wall and faults read the first RUNS only.
r = runs(low[:5] + high, True)
if r["runs"] != 6 or r["rss_levels"] != [448660, 461684]:
    bad.append(f"7: a known program did not stop at its sixth run, the first upper one: {r}")
r = runs(low + low, True)
if r["runs"] != b.RUNS_LEVELS or not r["rss_two_levels"]:
    bad.append(f"7: a known program seeing one level did not stop at RUNS_LEVELS or lost its flag: {r}")
if r["wall_s"] != 1.0 or r["minflt"] != b.RUNS:
    bad.append(f"7: wall or faults read past the first RUNS runs: {r}")
r = runs(high[:1] + low, True)
if r["runs"] != b.RUNS:
    bad.append(f"7: a known program that saw both levels in RUNS runs ran on: {r}")
# 8. The baseline's record says which programs are known: the flag, or (a
#    baseline written before it) two levels.
if not (b.known_two_levels({"rss_two_levels": True}) and b.known_two_levels({"rss_levels": [1, 2]})
        and not b.known_two_levels({"rss_kb": 1}) and not b.known_two_levels({"rss_levels": [1]})):
    bad.append("8: known_two_levels misread a baseline row")
for m in bad:
    print("FAIL:", m)
sys.exit(1 if bad else 0)
PY
echo "OK: bench.py splits peak RSS into its levels and compares them level to level: +10% fails on both, the same compiler on neither"
