#!/usr/bin/env python3
"""blitz-fleet (POC) — SGPS orchestrator over `blz graph patch --partial`.

Implements the V09 §3 loop, non-interactively:

    Phase 0  verify the target parses; dump ids + CAS hashes
    Phase 1  fan out N blind workers in parallel (headless LLM CLI; each gets
             the current module source, its target decl, a spec, and the
             Blitz syntax brief — nothing else)
    Phase 2  ONE `blz graph patch --partial --strict-docs` merge round
    Phase 3  route each per-op verdict back: applied → done; rejected →
             same worker retries with the gate's errors; skipped_conflict →
             retry against the freshly-committed source
    repeat Phase 1-3 for the still-pending set until converged or budget.

Reference implementation: python3 stdlib only. The compiler side of the
protocol (attribution, --partial verdicts, CAS hashes) lives in src/graph.blz;
this file is deliberately thin — assignment fan-out, prompt assembly, verdict
routing, timing. Every worker payload and merge response is preserved under
.fleet-runs/<timestamp>/ for audit.

Usage:
    python3 tools/fleet/blitz_fleet.py <manifest.json>

Manifest:
    {
      "file": "stats.blz",              // target module, relative to manifest
      "max_rounds": 3,
      "worker_cmd": ["claude", "-p", "--model", "haiku"],  // prompt on stdin
      "strict_docs": true,
      "assignments": [
        {"target": "fn:stats_median", "spec": "Lower median; sort a copy..."}
      ],
      "check": {"cmd": ["blz", "run", "stats.blz"], "expect_tail": ["5"]}
    }

Exit codes: 0 = all ops applied (and check passed, if given);
            2 = converged partially (some assignments still pending);
            1 = infrastructure error (unreadable manifest, target won't parse).
"""

import json
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

SYNTAX_BRIEF = """Blitz syntax rules (this is NOT Rust/Python — follow exactly):
- Blocks end with `end`. An if/elif/else chain takes ONE `end`. No braces.
- `for i in 0 .. n` iterates 0..=n-1. The loop variable is implicit; no `mut`.
- There is NO `while <cond>` loop. Use `for`, or `loop ... if <cond> break end ... end`.
- Declare: `mut x: i64 = 0` or `const y = 5`. Assign: `x = x + 1`. No `+=`, `++`.
- Vec<i64>: `v.length` (i64, read-only), `v[i]` (read/write element, checked).
- Copy a vector: `mut c: Vec<i64> = Vec_new<i64>(arena, v.length)` then
  `Vec_push_grow<i64>(&c, v[i])` per element.
- Return success: `return Ok<i64>(value)`; failure: `return Error<i64>("msg")`.
  The type argument is mandatory.
- Comparison/logic: `==`, `!=`, `<`, `>`, `and`, `or`, `not`. Integer division: `/`.
- Every fn/struct/machine decl needs an @doc annotation directly above it:
  @doc(
      purpose: "One line."
      why: "Implementation rationale."
  )"""


def log(msg):
    print(f"[fleet] {msg}", file=sys.stderr, flush=True)


def run(cmd, stdin_text=None, cwd=None, timeout=180):
    return subprocess.run(
        cmd, input=stdin_text, capture_output=True, text=True, errors="replace",
        cwd=cwd, timeout=timeout,
    )


def graph_dump(target):
    r = run(["blz", "graph", "dump", str(target)])
    try:
        return json.loads(r.stdout)
    except json.JSONDecodeError:
        return {"success": False, "raw": r.stdout + r.stderr}


def decl_entry(dump, target_id):
    for d in dump.get("decls", []):
        if d["id"] == target_id:
            return d
    return None


def decl_source(target, decl):
    lines = Path(target).read_text().splitlines()
    return "\n".join(lines[decl["line"] - 1: decl["end_line"]])


def strip_fences(text):
    out = [ln for ln in text.splitlines() if not ln.strip().startswith("```")]
    while out and not out[0].strip():
        out.pop(0)
    while out and not out[-1].strip():
        out.pop()
    return "\n".join(out) + "\n"


def build_prompt(module_src, target_id, current_decl_src, spec, feedback):
    parts = [
        "You are one worker in a parallel agent fleet writing Blitz code.",
        "Reply with ONLY raw Blitz code: the complete replacement declaration "
        f"for `{target_id}` — the @doc annotation followed by the full decl "
        "through its final `end`. No markdown fences, no prose, no imports. "
        "Never re-emit a declaration that already exists in the module source. "
        "If (and only if) your specification requires a NEW top-level helper "
        "that the module does not have yet, include it in the same payload "
        "directly above your function, with its own @doc.",
        "",
        "Current module source (other declarations are handled by other "
        "workers — do NOT re-emit them):",
        "---", module_src, "---",
        "",
        f"The declaration you must replace (keep the signature and any "
        f"require/ensure contract lines EXACTLY as they appear):",
        "---", current_decl_src, "---",
        "",
        f"Specification: {spec}",
        "",
        SYNTAX_BRIEF,
    ]
    if feedback:
        parts += ["", feedback]
    return "\n".join(parts)


def build_feedback(verdict, prev_payload):
    status = verdict["status"]
    errs = verdict.get("errors", [])
    lines = [f"[{e.get('code')}] line {e.get('line')}: {e.get('message')}"
             for e in errs[:6]]
    if status == "skipped_conflict":
        head = ("MERGE GATE VERDICT: skipped_conflict — your payload verifies "
                "alone but collides with an op another worker already landed "
                "(see errors). Adapt to the CURRENT module source shown above: "
                "do not re-declare anything that already exists there.")
    else:
        head = ("MERGE GATE VERDICT: rejected — the compiler gate refused your "
                "previous payload with these diagnostics. Fix them.")
    return "\n".join(
        [head, "", "Gate diagnostics:"] + lines +
        ["", "Your previous payload was:", "---", prev_payload.rstrip(), "---"]
    )


def worker(worker_cmd, prompt, neutral_cwd, out_path):
    t0 = time.time()
    try:
        r = run(worker_cmd, stdin_text=prompt, cwd=neutral_cwd, timeout=300)
        payload = strip_fences(r.stdout)
    except subprocess.TimeoutExpired:
        payload = ""
    Path(out_path).write_text(payload)
    return time.time() - t0


def main():
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 1
    manifest_path = Path(sys.argv[1]).resolve()
    m = json.loads(manifest_path.read_text())
    base = manifest_path.parent
    target = (base / m["file"]).resolve()
    worker_cmd = m.get("worker_cmd", ["claude", "-p", "--model", "haiku"])
    max_rounds = int(m.get("max_rounds", 3))
    strict_docs = bool(m.get("strict_docs", True))

    run_dir = base / ".fleet-runs" / time.strftime("%Y%m%d-%H%M%S")
    neutral = run_dir / "workdir"          # workers run here: blind, no repo context
    neutral.mkdir(parents=True)

    t_start = time.time()
    dump = graph_dump(target)
    if not dump.get("success"):
        log(f"target does not parse: {dump}")
        return 1

    pending = {}                            # target_id -> {"spec", "feedback"}
    for a in m["assignments"]:
        if decl_entry(dump, a["target"]) is None:
            log(f"no such decl in target: {a['target']}")
            return 1
        pending[a["target"]] = {"spec": a["spec"], "feedback": None}

    timings, applied_total = [], []
    for rnd in range(1, max_rounds + 1):
        round_dir = run_dir / f"round{rnd}"
        round_dir.mkdir(parents=True)
        dump = graph_dump(target)           # fresh hashes each round (9-29 ms)
        module_src = target.read_text()

        # Phase 1 — parallel blind fan-out for the pending set
        jobs = []
        t_fan = time.time()
        with ThreadPoolExecutor(max_workers=max(1, len(pending))) as ex:
            for tid, st in pending.items():
                d = decl_entry(dump, tid)
                prompt = build_prompt(module_src, tid, decl_source(target, d),
                                      st["spec"], st["feedback"])
                pfile = round_dir / (tid.replace(":", "_") + ".blz")
                (round_dir / (tid.replace(":", "_") + ".prompt.txt")).write_text(prompt)
                jobs.append((tid, d, pfile,
                             ex.submit(worker, worker_cmd, prompt, neutral, pfile)))
            for _, _, _, fut in jobs:
                fut.result()
        t_fan = time.time() - t_fan

        # Phase 2 — one --partial merge transaction for the whole round
        ops, order = [], []
        for tid, d, pfile, _ in jobs:
            ops += ["--op", f"replace {tid} expect={d['hash']} payload={pfile}"]
            order.append(tid)
        cmd = ["blz", "graph", "patch", str(target), "--partial"]
        if strict_docs:
            cmd.append("--strict-docs")
        t_merge = time.time()
        r = run(cmd + ops)
        t_merge = time.time() - t_merge
        (round_dir / "merge.json").write_text(r.stdout)
        try:
            res = json.loads(r.stdout)
        except json.JSONDecodeError:
            log(f"merge emitted no JSON: {r.stdout!r} {r.stderr!r}")
            return 1

        # Phase 3 — route verdicts
        for v in res.get("ops", []):
            tid = order[v["op"]]
            if v["status"] == "applied":
                applied_total.append(tid)
                del pending[tid]
            else:
                pfile = round_dir / (tid.replace(":", "_") + ".blz")
                pending[tid]["feedback"] = build_feedback(v, pfile.read_text())
        timings.append({"round": rnd, "fanout_s": round(t_fan, 2),
                        "merge_ms": round(t_merge * 1000), "applied": res.get("applied", 0),
                        "verdicts": {order[v["op"]]: v["status"] for v in res.get("ops", [])}})
        log(f"round {rnd}: fanout {t_fan:.1f}s, merge {t_merge*1000:.0f}ms, "
            f"applied {res.get('applied', 0)}, pending {len(pending)}")
        if not pending:
            break

    # Optional acceptance check
    check_ok = None
    if "check" in m and not pending:
        c = run(m["check"]["cmd"], cwd=base)
        tail = [ln for ln in c.stdout.splitlines() if ln.strip()]
        want = m["check"].get("expect_tail", [])
        check_ok = tail[-len(want):] == want if want else c.returncode == 0
        log(f"check: {'PASS' if check_ok else 'FAIL'} (tail={tail[-len(want):]})")

    summary = {
        "success": not pending and check_ok is not False,
        "rounds": len(timings),
        "applied": applied_total,
        "unresolved": sorted(pending),
        "check_passed": check_ok,
        "total_wall_s": round(time.time() - t_start, 2),
        "timings": timings,
        "run_dir": str(run_dir),
    }
    print(json.dumps(summary, indent=2))
    return 0 if summary["success"] else 2


if __name__ == "__main__":
    sys.exit(main())
