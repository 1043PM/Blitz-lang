#!/usr/bin/env python3
"""Compute a fleet run's REAL simultaneity from the instrumented roster.

A wall clock that grows with N cannot be attributed on its own: "the
orchestrator serialised the workers", "the API throttled" and "N processes
fought for the CPU" all produce the same single number. Sweeping the per-worker
intervals separates them:

  peak == N            every worker really did run at once, so growth is
                       per-worker SLOWDOWN under load (contention or throttling)
  peak <  N            something serialised the fan-out, and the ceiling is the
                       number to explain

Usage: concurrency.py roster.tsv [wall_seconds]
"""
import sys
from collections import Counter


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    rows = []
    for line in open(sys.argv[1]):
        parts = line.rstrip("\n").split("\t")
        if len(parts) < 5:
            continue  # an uninstrumented line from an older run
        target, engineer, start, end, rc = parts[0], parts[1], float(parts[2]), float(parts[3]), parts[4]
        rows.append((target, engineer, start, end, rc))

    if not rows:
        print("no instrumented rows — was the roster written by the timestamped worker?")
        return 1

    n = len(rows)
    t0 = min(r[2] for r in rows)
    t1 = max(r[3] for r in rows)
    span = t1 - t0
    durs = sorted(r[3] - r[2] for r in rows)

    # Sweep: +1 at each start, -1 at each end. Ends before starts at a tie so a
    # worker that finishes exactly as another begins is not counted as overlap.
    events = []
    for _, _, s, e, _ in rows:
        events.append((s, 1))
        events.append((e, -1))
    events.sort(key=lambda x: (x[0], x[1]))
    # Rounds are pooled in one roster, so comparing the peak against the ROW
    # count is wrong: a retried unit adds a row without adding simultaneity.
    # A round boundary is derivable — concurrency returns to zero between them —
    # so cluster there and report the peak of the widest round alongside its own
    # size. Getting this wrong reads a retry as a serialisation.
    cur = peak = 0
    rounds = []
    cur_round = 0
    for _, delta in events:
        cur += delta
        if delta == 1:
            cur_round += 1
        peak = max(peak, cur)
        if cur == 0 and cur_round:
            rounds.append(cur_round)
            cur_round = 0
    if cur_round:
        rounds.append(cur_round)
    widest = max(rounds) if rounds else 0

    total_work = sum(durs)
    print(f"worker invocations : {n}   (rounds: {rounds})")
    verdict = "ALL of its round at once" if peak >= widest else "SERIALISED below the round size"
    print(f"peak simultaneous  : {peak}   of {widest} in the widest round — {verdict}")
    print(f"fan-out span       : {span:.1f} s")
    print(f"worker duration    : min {durs[0]:.1f}  median {durs[n // 2]:.1f}  max {durs[-1]:.1f} s")
    print(f"sum of durations   : {total_work:.1f} s")
    print(f"parallelism factor : {total_work / span:.2f}x   (sum of work / elapsed span)")
    by = Counter(r[1] for r in rows)
    print(f"roster             : {dict(by)}")
    bad = [r[0] for r in rows if r[4] != "0"]
    if bad:
        print(f"nonzero exits      : {bad}")
    if len(sys.argv) > 2:
        wall = float(sys.argv[2])
        print(f"orchestrator wall  : {wall:.0f} s   (fan-out is {100 * span / wall:.0f}% of it)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
