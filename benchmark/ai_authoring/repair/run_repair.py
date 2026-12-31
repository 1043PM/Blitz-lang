#!/usr/bin/env python3
"""Run the repair set with a model: the model gets the entry's task, the program
and ONLY what `blz` prints, and repairs it; the oracle judges each attempt.

    python3 benchmark/ai_authoring/repair/run_repair.py --run-id rs1 --arm B --reps 3 --rounds 5
    python3 benchmark/ai_authoring/repair/run_repair.py --run-id rs1 --summarize

Round k shows the model the task, the current program (round 1: the planted
program without its leading comment block, which names the defect; later: the
model's own previous program), what `blz run main.blz` / `blz test main.blz`
printed for it verbatim — and nothing else: the oracle's verdict is not shown
(blz does not print it). No earlier rounds are included. A cell is solved at the
first round whose program passes the whole oracle. Two comparison conditions:
`--with-mutate` also shows `blz mutate main.blz` (the toolchain's instrument for
evidence that cannot fail), and `--tell-failed` also names the requirement that
failed (oracle.py `describe`, never the oracle's data) — what a diagnostic that
named the defect would add. And the control, `--no-shown`: nothing blz printed is
shown, only the task, the program and that it does not meet the task — the
baseline minus the control is what blz's output adds.

Same model, protocol, snapshot and accounting as ../run.py (fresh agy
conversation per call in an empty directory, the frozen compiler snapshot, raw
usage per call with agy's fixed system prompt subtracted by the summary). Runs go
to benchmark/ai_authoring/runs/<id>/ (gitignored). The same command resumes.
"""

import argparse
import json
import os
import queue
import shutil
import sys
import tempfile
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

import aa_common as C          # noqa: E402
import run as R                # noqa: E402  (call_agy, measure_baseline)
import oracle as O             # noqa: E402

_lock = threading.Lock()
MUTATE = False      # --with-mutate: `blz mutate main.blz` is shown after `blz run` / `blz test`

HEADER = ("You are repairing a program in the Blitz programming language. Blitz is a "
          "statically typed language that compiles to C99.\n")


def build_prompt(spec, task, program, shown, told):
    parts = [HEADER]
    if spec is not None:
        parts.append("This is the Blitz reference you have:\n\n<spec>\n" + spec.rstrip() + "\n</spec>\n")
    parts.append("The program `main.blz` must do the following.\n")
    parts.append(task["task"].rstrip() + "\n")
    parts.append("The current program does not meet that. It is:\n```blitz\n" + program.rstrip() + "\n```\n")
    if shown is not None:
        parts.append("This is what the Blitz toolchain printed for it, verbatim:\n```\n"
                     + shown["text"].rstrip() + "\n```\n")
    if told is not None:
        parts.append("Requirements of the task it did not meet:\n" + "\n".join("- " + l for l in told) + "\n")
    parts.append("Fix the program. " + R.REPLY)
    return "\n".join(parts)


def append_jsonl(path, row):
    with _lock:
        with open(path, "a") as f:
            f.write(json.dumps(row) + "\n")


def attempt(task, program, snap, d):
    """Judge one program: what blz prints, and the oracle's verdict."""
    blz = os.path.join(snap, "bin", "blz")
    build = os.path.join(snap, "build")
    with tempfile.TemporaryDirectory(prefix="rs_") as tmp:
        failed, notes = O.judge(task, program, blz, build, tmp)
    with tempfile.TemporaryDirectory(prefix="rs_") as tmp:
        sh = O.shown(task, program, blz, tmp, mutate=MUTATE)
    with open(os.path.join(d, "shown.txt"), "w") as f:
        f.write(sh["text"])
    return failed, notes, sh


def run_cell(ctx, rep, task, max_rounds, snap):
    cell_run = uuid.uuid4().hex[:12]
    base = os.path.join(ctx["run_dir"], "cells", ctx["arm"], f"rep{rep}", task["id"])
    program = O.strip_header(O.read_program(task))
    d0 = os.path.join(base, "r0")
    os.makedirs(d0, exist_ok=True)
    with open(os.path.join(d0, "prog.blz"), "w") as f:
        f.write(program)
    failed, notes, sh = attempt(task, program, snap, d0)
    first = {"shown": sh["text"], "failed": failed, "notes": notes}
    status, solved_round, rounds_used = "unsolved", None, 0
    last = None
    for rnd in range(1, max_rounds + 1):
        d = os.path.join(base, f"r{rnd}")
        os.makedirs(d, exist_ok=True)
        prompt = build_prompt(ctx["spec"], task, program, None if ctx["no_shown"] else sh,
                              O.describe(task, failed) if ctx["tell_failed"] else None)
        with open(os.path.join(d, "prompt.txt"), "w") as f:
            f.write(prompt)
        llm = R.call_agy(prompt, ctx["model"])
        with open(os.path.join(d, "agy.jsonl"), "w") as f:
            f.write(llm.pop("raw"))
        with open(os.path.join(d, "response.txt"), "w") as f:
            f.write(llm.get("response") or "")
        row = {
            "run_id": ctx["run_id"], "cell_run": cell_run, "arm": ctx["arm"], "rep": rep,
            "task": task["id"], "round": rnd, "ts": time.strftime("%Y-%m-%dT%H:%M:%S"),
            "compiler_commit": ctx["snapshot"]["commit"], "model": ctx["model"],
            "prompt_bytes": len(prompt.encode()),
            "llm": {k: llm.get(k) for k in ("ok", "status", "error", "timed_out", "tries", "seconds")},
            "tokens": {
                "input": sum((u or {}).get("input_tokens", 0) for u in llm["usage_all_tries"]),
                "output": sum((u or {}).get("output_tokens", 0) for u in llm["usage_all_tries"]),
                "thinking": sum((u or {}).get("thinking_tokens", 0) for u in llm["usage_all_tries"]),
            },
            "calls": llm["tries"],
        }
        rounds_used = rnd
        if not llm["ok"]:
            row["outcome"] = "llm_failure"
            append_jsonl(ctx["attempts"], row)
            status = "llm_failure"
            break
        code = C.extract_code(llm["response"])
        if code is None:
            row["outcome"] = "no_code"
            append_jsonl(ctx["attempts"], row)
            sh = {"commands": [], "text": "(your reply contained no ```blitz fenced code block)"}
            continue
        with open(os.path.join(d, "prog.blz"), "w") as f:
            f.write(code)
        program = code
        failed, notes, sh = attempt(task, program, snap, d)
        row.update({"program_sha": C.sha256_text(code)[:16], "failed": failed, "notes": notes,
                    "shown_rc": sh["rc"], "shown_head": sh["text"][:3000],
                    "outcome": "solved" if not failed else "failed"})
        append_jsonl(ctx["attempts"], row)
        last = {"failed": failed, "notes": notes}
        if not failed:
            status, solved_round = "solved", rnd
            break
    cell = {"run_id": ctx["run_id"], "cell_run": cell_run, "arm": ctx["arm"], "rep": rep,
            "task": task["id"], "status": status, "solved_round": solved_round,
            "rounds_used": rounds_used, "max_rounds": max_rounds, "round1": first, "last": last}
    append_jsonl(ctx["cells"], cell)
    print(f"[{time.strftime('%H:%M:%S')}] rep{rep} {task['id']}: {status}"
          + (f" in round {solved_round}" if solved_round else f" after {rounds_used}"), flush=True)
    return cell


def run_dirs(runs_dir, run_id):
    """The run's directory and its snapshot, absolute: check.py and every
    oracle run use another working directory, where a relative path to the
    snapshot's bin/blz names nothing."""
    run_dir = os.path.abspath(os.path.join(runs_dir, run_id))
    return run_dir, os.path.join(run_dir, "snapshot")


def check_set(snap, run_dir, tasks):
    """check.py on the snapshot, for `tasks`: (holds, its last line, the report
    to show when it does not — check.py's stdout AND stderr, since a check that
    dies prints its reason only on stderr)."""
    import subprocess
    p = subprocess.run([sys.executable, os.path.join(HERE, "check.py"), "--blz", os.path.abspath(snap),
                        "--json", os.path.join(os.path.abspath(run_dir), "check.json"),
                        "--only", ",".join(t["id"][:2] for t in tasks)], capture_output=True, text=True)
    out, err = p.stdout.strip(), p.stderr.strip()
    last = out.split("\n")[-1] if out else (err.split("\n")[-1] if err else "")
    report = ""
    if out:
        report += "check.py stdout:\n" + out[-3000:] + "\n"
    if err:
        report += "check.py stderr:\n" + err[-3000:] + "\n"
    if not report:
        report = f"check.py exited {p.returncode} and printed nothing\n"
    return p.returncode == 0, last, report


def summarize(run_dir):
    with open(os.path.join(run_dir, "manifest.json")) as f:
        man = json.load(f)
    base, warning = C.run_baseline(man)
    if warning:
        print(warning, file=sys.stderr)
    cells, attempts = {}, []
    with open(os.path.join(run_dir, "cells.jsonl")) as f:
        for line in f:
            c = json.loads(line)
            cells[(c["rep"], c["task"])] = c          # the last run of a cell counts
    live = {c["cell_run"] for c in cells.values()}
    with open(os.path.join(run_dir, "attempts.jsonl")) as f:
        for line in f:
            a = json.loads(line)
            if a["cell_run"] in live:
                attempts.append(a)
    rows, tot = [], {"cells": 0, "solved": 0, "net": 0, "raw": 0, "calls": 0}
    for tid in man["task_ids"]:
        cs = [c for (r, t), c in sorted(cells.items()) if t == tid]
        at = [a for a in attempts if a["task"] == tid]
        net = sum(a["tokens"]["input"] - base * a.get("calls", 1) + a["tokens"]["output"] for a in at)
        raw = sum(a["tokens"]["input"] + a["tokens"]["output"] for a in at)
        solved = [c for c in cs if c["status"] == "solved"]
        rows.append({
            "task": tid, "cells": len(cs), "solved": len(solved),
            "rounds": [c["solved_round"] or f"-({c['rounds_used']})" for c in cs],
            "llm_failures": sum(c["status"] == "llm_failure" for c in cs),
            "net_tokens": net, "raw_tokens": raw,
            "tokens_per_solve": round(net / len(solved)) if solved else None,
            "calls": sum(a.get("calls", 1) for a in at),
            "last_failed": [(c["last"] or {}).get("failed") for c in cs if c["status"] != "solved"],
        })
        tot["cells"] += len(cs)
        tot["solved"] += len(solved)
        tot["net"] += net
        tot["raw"] += raw
        tot["calls"] += sum(a.get("calls", 1) for a in at)
    tot["tokens_per_solve"] = round(tot["net"] / tot["solved"]) if tot["solved"] else None
    tiers = tier_totals(rows)
    out = {"manifest": man, "rows": rows, "total": tot, "tiers": tiers}
    with open(os.path.join(run_dir, "summary.json"), "w") as f:
        json.dump(out, f, indent=2)
    print(f"model {man['model']}  arm {man['arm']}  compiler {man['snapshot']['commit'][:12]}  "
          f"baseline {base}")
    print(f"{'entry':26s} solved  rounds          net tok   tok/solve  calls  last failed")
    for r in rows:
        print(f"{r['task']:26s} {r['solved']}/{r['cells']}    {str(r['rounds']):15s} {r['net_tokens']:9d}  "
              f"{str(r['tokens_per_solve']):9s}  {r['calls']:5d}  {r['last_failed']}")
    if len(tiers) > 1:
        for name, t in tiers.items():
            print(f"tier {name}: {t['solved']}/{t['cells']} solved; net {t['net']} tokens; "
                  f"tokens/solve {t['tokens_per_solve']}")
    print(f"TOTAL {tot['solved']}/{tot['cells']} solved; net {tot['net']} tokens "
          f"(raw {tot['raw']}), {tot['calls']} calls; tokens/solve {tot['tokens_per_solve']}")
    return out


def tier_totals(rows):
    """Solved cells and tokens per tier of the set (tasks.json `tier`; an entry
    without one is the `base` tier): the release reports each tier on its own,
    and the baseline minus the control per tier (#378)."""
    tier_of = {t["id"]: t.get("tier", "base") for t in O.load_tasks()}
    out = {}
    for r in rows:
        t = out.setdefault(tier_of.get(r["task"], "base"), {"cells": 0, "solved": 0, "net": 0})
        t["cells"] += r["cells"]
        t["solved"] += r["solved"]
        t["net"] += r["net_tokens"]
    for t in out.values():
        t["tokens_per_solve"] = round(t["net"] / t["solved"]) if t["solved"] else None
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--run-id", required=True)
    ap.add_argument("--arm", default="B", help="spec arm (aa_common.ARMS)")
    ap.add_argument("--reps", type=int, default=3)
    ap.add_argument("--rounds", type=int, default=5)
    ap.add_argument("--model", default=R.DEFAULT_MODEL)
    ap.add_argument("--commit", default="HEAD", help="commit to snapshot (its build/ must match)")
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--tasks", default="", help="comma-separated entry-id prefixes (default: all)")
    ap.add_argument("--tell-failed", action="store_true",
                    help="also tell the model which requirement of the task failed (the oracle's verdict, "
                         "which blz does not print) — a comparison condition, not the baseline")
    ap.add_argument("--no-shown", action="store_true",
                    help="the control: show the model NOTHING blz printed — only the task, the program and "
                         "that it does not meet the task. The baseline minus this is what blz output adds")
    ap.add_argument("--with-mutate", action="store_true",
                    help="also show `blz mutate main.blz` after `blz run` / `blz test` every round")
    ap.add_argument("--runs-dir", default=os.path.join(os.path.dirname(HERE), "runs"),
                    help="where runs/<id>/ goes (default: the gitignored benchmark/ai_authoring/runs)")
    ap.add_argument("--summarize", action="store_true")
    args = ap.parse_args()

    global MUTATE
    MUTATE = args.with_mutate
    run_dir, snap = run_dirs(args.runs_dir, args.run_id)
    if args.summarize:
        summarize(run_dir)
        return
    os.makedirs(run_dir, exist_ok=True)
    if not os.path.exists(os.path.join(snap, "snapshot.json")):
        shutil.rmtree(snap, ignore_errors=True)
        C.make_snapshot(snap, args.commit)
    with open(os.path.join(snap, "snapshot.json")) as f:
        snapinfo = json.load(f)

    tasks = O.load_tasks()
    if args.tasks:
        pre = [p.strip() for p in args.tasks.split(",") if p.strip()]
        tasks = [t for t in tasks if any(t["id"].startswith(p) for p in pre)]

    # The set must hold on THIS snapshot before the model is measured: every
    # planted program fails its oracle and every reference repair passes it.
    ok, last, report = check_set(snap, run_dir, tasks)
    print(last)
    if not ok:
        raise SystemExit("repair set does not hold on the snapshot:\n" + report)

    manifest_path = os.path.join(run_dir, "manifest.json")
    if os.path.exists(manifest_path):
        with open(manifest_path) as f:
            manifest = json.load(f)
    else:
        base, samples = R.measure_baseline(args.model)
        manifest = {"run_id": args.run_id, "kind": "repair", "model": args.model, "snapshot": snapinfo,
                    "arm": args.arm, "spec": C.ARMS[args.arm], "reps": args.reps, "max_rounds": args.rounds,
                    "shown": ["blz run|test main.blz, with the entry's `shown` instrument (tasks.json)"] + (["blz mutate main.blz"] if args.with_mutate else []),
                    "tell_failed": args.tell_failed, "no_shown": args.no_shown,
                    "baseline_input_tokens": base, "baseline_samples": samples,
                    "started": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
                    "task_ids": [t["id"] for t in tasks]}
        with open(manifest_path, "w") as f:
            json.dump(manifest, f, indent=2)
    print(f"baseline system prompt: {manifest['baseline_input_tokens']} input tokens")

    ctx = {"run_id": args.run_id, "run_dir": run_dir, "model": args.model, "arm": args.arm,
           "tell_failed": args.tell_failed, "no_shown": args.no_shown,
           "snapshot": snapinfo, "spec": C.read_spec(snap, args.arm),
           "attempts": os.path.join(run_dir, "attempts.jsonl"),
           "cells": os.path.join(run_dir, "cells.jsonl")}
    done = set()
    if os.path.exists(ctx["cells"]):
        with open(ctx["cells"]) as f:
            for line in f:
                c = json.loads(line)
                if c["status"] in ("solved", "unsolved"):
                    done.add((c["rep"], c["task"]))
    jobs = [(rep, t) for rep in range(1, args.reps + 1) for t in tasks if (rep, t["id"]) not in done]
    print(f"{len(jobs)} cells to run ({len(done)} already finished)")

    pool = queue.Queue()
    for i in range(args.workers):
        pool.put(C.clone_snapshot(snap, os.path.join(run_dir, "workers", f"w{i}")))

    def job(j):
        rep, t = j
        w = pool.get()
        try:
            return run_cell(ctx, rep, t, args.rounds, w)
        except Exception as e:  # a harness defect must not kill the other cells
            print(f"harness error in rep{rep} {t['id']}: {e!r}", file=sys.stderr, flush=True)
            return None
        finally:
            pool.put(w)

    with ThreadPoolExecutor(max_workers=args.workers) as ex:
        list(ex.map(job, jobs))
    _, end = R.measure_baseline(args.model)
    manifest["baseline_end_samples"] = manifest.get("baseline_end_samples", []) + end
    manifest["baseline_input_tokens"] = C.baseline_of_probes(manifest["baseline_samples"] + manifest["baseline_end_samples"])
    manifest["finished"] = time.strftime("%Y-%m-%dT%H:%M:%S%z")
    with open(manifest_path, "w") as f:
        json.dump(manifest, f, indent=2)
    summarize(run_dir)


if __name__ == "__main__":
    main()
