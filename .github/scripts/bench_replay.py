#!/usr/bin/env python3
"""Replay the nightly benchmark gate over kept results, and derive its noise floor.

The nightly's rules (bench.py, compare) are judged on what they would have
reported, not on what they report tonight: this runs them night by night over
the `bench.json` of earlier runs — each night against the one before, carrying
the anchors and wall history the way the kept results carry them — and prints,
for every night, what the previous rule (the previous night only, no noise
floor, wall time gated everywhere on one night) and the current one flag.

The files are ONE machine's nights (a counter is compared only with one taken
on the same machine — nightly-bench.yml): `bench-results` for GitHub's hosted
runners, `bench-results-<runner>` for a self-hosted one. Download them with

    gh run download <run-id> --name <artifact> --dir <dir>

per nightly-bench.yml run, or reuse a cache that already holds them.

Usage: bench_replay.py [--wall-gate] FILE...   the nights, in any order (sorted by date)
       bench_replay.py --noise FILE...         derive NOISE_FLOOR from them

--wall-gate replays the nights as a self-hosted runner's (bench.py --wall-gate).

--noise prints, per counter, the measurement NOISE_FLOOR is: over the programs
whose value crossed THRESHOLDS from its lowest to its highest night (the
self-compile excluded — its input, the compiler's own source, changes every
night), the range of each night's value around that program's own median,
pooled. A program that did not change can only have moved by noise; pooling
the programs reads the machine's noise off every one of them, not the spread
of whichever program happened to be sampled at its extremes.
"""
import copy, json, statistics, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import bench  # noqa: E402

CARRIED = ("anchor", "wall_recent", "wall_over")


def load(files):
    docs = []
    for f in files:
        d = json.loads(Path(f).read_text())
        for r in d["results"].values():
            for k in CARRIED:
                r.pop(k, None)
        docs.append(d)
    return sorted(docs, key=lambda d: d["date"])


def old_rule(doc, base):
    """What bench.py flagged before anchors, noise floors and the wall rule:
    each counter against the previous night alone, wall time included."""
    flags = []
    for name, r in doc["results"].items():
        b = base["results"].get(name, {})
        if r.get("exit") is None or b.get("exit") != 0:
            continue
        for m in ("rss_kb", "minflt", "wall_s"):
            if not b.get(m):
                continue
            d = (r[m] - b[m]) / b[m]
            if d > bench.THRESHOLDS[m] and not (m == "wall_s" and b[m] < bench.WALL_FLOOR_S):
                flags.append(f"{name}: {m} {d:+.0%}")
        for which, hv, bv in bench.rss_pairs(r.get("rss_levels", [r["rss_kb"]]), b.get("rss_levels", [b["rss_kb"]]))[1:]:
            if (hv - bv) / bv > bench.THRESHOLDS["rss_kb"]:
                flags.append(f"{name}: rss_kb ({which} level) {(hv - bv) / bv:+.0%}")
    return flags


def replay(docs, wall_gate):
    base = None
    old_total = new_total = 0
    for doc in docs:
        doc = copy.deepcopy(doc)
        old = old_rule(doc, base) if base else []
        _, new = bench.compare(doc, base, wall_gate)
        if base is None:
            new = []  # the first night compares with nothing
        old_total += len(old)
        new_total += len(new)
        sc = doc["results"].get("selfcompile", {})
        anchor = sc.get("anchor", {}).get("rss_kb")
        drift = f"{(sc['rss_kb'] - anchor['value']) / anchor['value']:+.1%} vs {anchor['sha'][:8]}" if anchor else ""
        print(f"{doc['date'][:10]} {doc['sha'][:8]}  self-compile RSS {sc.get('rss_kb')} (anchor {anchor['value'] if anchor else '-'}, {drift})")
        for x in old:
            print(f"    previous rule: {x}")
        for x in new:
            print(f"    current rule:  {x}")
        base = doc
    print(f"\n{len(docs)} nights: the previous rule flagged {old_total} rows, the current rule {new_total}.")


def noise(docs):
    for m in ("rss_kb", "minflt"):
        series = {}
        for d in docs:
            for name, r in d["results"].items():
                if name != "selfcompile" and r.get("exit") == 0 and r.get(m) is not None:
                    series.setdefault(name, []).append(r[m])
        crossed = {n: v for n, v in series.items() if max(v) - min(v) > bench.THRESHOLDS[m] * min(v)}
        resid = [x - statistics.median(v) for v in crossed.values() for x in v]
        floor = max(resid) - min(resid) if resid else 0
        print(f"{m}: {len(crossed)} of {len(series)} programs crossed +{bench.THRESHOLDS[m]:.0%} over {len(docs)} nights; "
              f"pooled range around their medians: {floor} (NOISE_FLOOR[{m!r}] = {bench.NOISE_FLOOR[m]})")
        for n, v in sorted(crossed.items(), key=lambda kv: min(kv[1])):
            print(f"    {n}: {min(v)} .. {max(v)}")


def main():
    args = sys.argv[1:]
    if not args or args[0] in ("-h", "--help"):
        print(__doc__)
        return 0 if args else 2
    if args[0] == "--noise":
        noise(load(args[1:]))
        return 0
    wall_gate = args[0] == "--wall-gate"
    replay(load(args[1:] if wall_gate else args), wall_gate)
    return 0


if __name__ == "__main__":
    sys.exit(main())
