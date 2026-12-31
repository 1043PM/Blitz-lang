#!/usr/bin/env python3
"""
The repair set's own gate: every planted defect is REAL, every oracle is
SATISFIABLE, and what blz prints about the planted program today is recorded.

No model runs here. For each entry of tasks.json:
  planted   `main.blz` must FAIL its oracle — a planted program that satisfies
            its own oracle plants nothing, and every solve against it would be
            vacuous. A planted program `blz` now REJECTS at compile time still
            fails its oracle (the toolchain found the defect); that is recorded,
            not refused.
  fixed     the reference repair (`fixed`, under the entry's oracle/) must PASS
            it, mutation oracles included — an oracle no program satisfies
            measures nothing either.
  shown     what a model is shown on round one: `blz run` / `blz test` of the
            planted program, verbatim (oracle.py).

Usage: benchmark/ai_authoring/repair/check.py [--json OUT] [--only 03,08]
       (bin/blz and build/ of this checkout; `--blz DIR` uses DIR's instead)
Exit 1 when a planted program passes its oracle or a reference repair fails it.
"""

import argparse
import json
import os
import sys
import tempfile

import oracle as O


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json")
    ap.add_argument("--only", default="")
    ap.add_argument("--blz", default=os.path.abspath(os.path.join(O.HERE, "..", "..", "..")),
                    help="the checkout (or snapshot) whose bin/blz and build/ to use")
    args = ap.parse_args()
    args.blz = os.path.abspath(args.blz)      # every oracle run has another cwd
    blz = os.path.join(args.blz, "bin", "blz")
    build = os.path.join(args.blz, "build")
    tasks = O.load_tasks()
    if args.only:
        pre = args.only.split(",")
        tasks = [t for t in tasks if any(t["id"].startswith(p) for p in pre)]
    bad = 0
    rows = []
    for t in tasks:
        planted = O.read_program(t)
        fixed = O.read_program(t, t["fixed"])
        with tempfile.TemporaryDirectory() as tmp:
            p_failed, p_notes = O.judge(t, planted, blz, build, tmp)
        with tempfile.TemporaryDirectory() as tmp:
            f_failed, f_notes = O.judge(t, fixed, blz, build, tmp)
        with tempfile.TemporaryDirectory() as tmp:
            sh = O.shown(t, O.strip_header(planted), blz, tmp)
        ok = bool(p_failed) and not f_failed
        bad += not ok
        verdict = ("planted fails " + ", ".join(p_failed)) if p_failed else "PLANTED PASSES ITS ORACLE"
        verdict += "; fixed passes" if not f_failed else "; FIXED FAILS " + ", ".join(f_failed)
        lines = [l for l in sh["text"].strip().split("\n") if l.strip()]
        rows.append({"id": t["id"], "defect": t["defect"], "ok": ok,
                     "planted_failed": p_failed, "planted_notes": p_notes,
                     "fixed_failed": f_failed, "fixed_notes": f_notes,
                     "shown_commands": sh["commands"], "shown_rc": sh["rc"],
                     "shown_timed_out": sh["timed_out"], "shown": sh["text"],
                     "told": O.describe(t, p_failed)})
        print(f"{t['id']:26s} {verdict}   [planted {p_notes}; fixed {f_notes}]")
        for l in lines[-8:]:
            print(f"    | {l[:200]}")
    if args.json:
        with open(args.json, "w") as f:
            json.dump(rows, f, indent=2)
    print(f"{len(rows) - bad}/{len(rows)} entries: planted defect real and reference repair passing")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
