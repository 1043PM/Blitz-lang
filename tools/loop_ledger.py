#!/usr/bin/env python3
"""
THE LOOP LEDGER — how fast does a change get from a pull request to master?

WHY. Every pull request here is written by an agent, reviewed by another and
landed by the merge train. Each piece of that loop is measured somewhere
(`blz check` times its phases, the train comments on every removal), but
nothing joins those readings per pull request. So "the loop got faster" could
only be asserted, never shown: a gate that gets slower, a reviewer who rejects
more, a train that drops more PRs for conflicts all hide in separate logs.
This reads them back off GitHub into one record per merged pull request and
one row per ISO week.

WHAT IT RECORDS, per merged pull request:
  open_h        hours from opened to merged
  land_min      minutes from the LAST `merge-ready` label to merged (the train)
  labels        how many times `merge-ready` was applied; 1 = landed first try.
                A pull request with no landing comment was carried in by another
                (an integration branch) and is left out of the first-try rate
  removed       the train's removals, by reason: conflict / check / bootstrap
  check_fail    for each `check` removal, the first failing line the train quoted
  rejected      reviews recorded as rejected: a comment whose first line starts
                `Review: changes requested` (docs/ai/skills/09_github.md)
  pre_pushes    pushes to the head after it was opened and before its first
                label. A PROXY for rework before acceptance, by review or by
                the author; it is reported as that, never as rejections
  gate_s        wall seconds of the train gate that landed it (blitz_gate.sh:
                bootstrap + `blz check`), from the job log's own timestamps
  check_s       `blz check`'s TOTAL from its timing table in that gate
  rebuild_s     its `rebuild + test suite` phase
  runner        the machine that gate ran on: `hosted` for GitHub's own, else the
                self-hosted runner's name, as the run's jobs say
  batch         how many pull requests that gate landed together
  fixes         issues the pull request closes (`Fixes #N`)

Times of two machines are two series: a median over both would be of neither, and
a week after a switch would report the machine as progress. So a week's times are
kept for each runner (`timing`), and its check_s and rebuild_s are those of `runner`,
the one that landed the week's last gate. Local runs aren't read: other sessions
share that machine.

Merged pull requests and finished train runs never change, so their readings
are cached under build/loop_ledger/ and only new ones are fetched.

USAGE
  tools/loop_ledger.py [--since YYYY-MM-DD] [--json] [--prs]   default since: 2026-10-03,
                                                                the train's first day
  tools/loop_ledger.py --self-test     a synthetic timeline and gate log with known counts
"""
import json
import os
import re
import statistics
import subprocess
import sys
import threading
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone

REPO = os.environ.get("LOOP_LEDGER_REPO", "1043PM/Blitz-lang")
LABEL = "merge-ready"
BOT = "github-actions[bot]"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, "build", "loop_ledger")

REVIEW_REJECT = re.compile(r"^Review: changes requested\b")
LANDED = re.compile(r"^Landed on master in ([0-9a-f]{40}) by the merge train \((\S+?/actions/runs/(\d+))\)")
REMOVED = re.compile(r"^Removed from the merge train: \*\*(.+?)\*\*")
ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
STAMP = re.compile(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z) ?(.*)$")
GATE_START = re.compile(r"##\[group\]gate (\d+) — (\S+) @ ([0-9a-f]+)")
GATE_END = re.compile(r"^gate (\d+) \((\S+)\): (GREEN|RED)")
PHASE = re.compile(r"^\s*(\d+)s\s+(.+?)\s*$")


def ts(s):
    """An ISO-8601 UTC stamp, GitHub's or a job log's (7 fractional digits)."""
    s = s.rstrip("Z")
    if "." in s:
        head, frac = s.split(".", 1)
        s = head + "." + frac[:6]
        return datetime.strptime(s, "%Y-%m-%dT%H:%M:%S.%f").replace(tzinfo=timezone.utc)
    return datetime.strptime(s, "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc)


# ---------------------------------------------------------------- parsing (pure)

def removal_reason(head):
    """The kind of a train removal, from the bold part of its first line."""
    if head.startswith("conflict"):
        return "conflict"
    if "blz check" in head:
        return "check"
    if "Bootstrap-via" in head:
        return "bootstrap"
    return "other"


def first_failure(body):
    """The first line of a quoted gate log that names a failure, for a `check` removal."""
    for line in ANSI.sub("", body).splitlines():
        t = line.strip()
        if t.startswith("✗") or t.startswith("FAIL") or "work budget" in t.lower() and "fail" in t.lower():
            return t[:160]
    return ""


def read_timeline(pr, events):
    """One merged pull request's record from its timeline events (oldest first)."""
    opened = ts(pr["createdAt"])
    merged = ts(pr["mergedAt"])
    labels = [ts(e["created_at"]) for e in events
              if e.get("event") == "labeled" and (e.get("label") or {}).get("name") == LABEL]
    first_label = min(labels) if labels else None
    last_label = max(labels) if labels else None
    removed = {"conflict": 0, "check": 0, "bootstrap": 0, "other": 0}
    check_fail = []
    rejected = 0
    landed_run = None
    pre_pushes = 0
    for e in events:
        kind = e.get("event")
        if kind == "commented":
            body = e.get("body") or ""
            head = body.split("\n", 1)[0]
            login = (e.get("actor") or e.get("user") or {}).get("login", "")
            if login == BOT:
                m = REMOVED.match(head)
                if m:
                    r = removal_reason(m.group(1))
                    removed[r] += 1
                    if r == "check":
                        check_fail.append(first_failure(body))
                m = LANDED.match(head)
                if m:
                    landed_run = int(m.group(3))
            elif REVIEW_REJECT.match(head):
                rejected += 1
        elif kind in ("head_ref_force_pushed", "committed"):
            when = e.get("created_at") or ((e.get("committer") or {}).get("date"))
            if when is None:
                continue
            t = ts(when)
            if t > opened and (first_label is None or t < first_label):
                pre_pushes += 1
    return {
        "number": pr["number"],
        "title": pr["title"],
        "opened": pr["createdAt"],
        "merged": pr["mergedAt"],
        "open_h": round((merged - opened).total_seconds() / 3600, 2),
        "land_min": round((merged - last_label).total_seconds() / 60, 1) if last_label else None,
        "labels": len(labels),
        "removed": removed,
        "check_fail": check_fail,
        "rejected": rejected,
        "pre_pushes": pre_pushes,
        "fixes": sorted(i["number"] for i in pr.get("closingIssuesReferences") or []),
        "landed_run": landed_run,
    }


def read_gate_log(text):
    """Every gate a train job ran: number, name (the PR numbers joined by '-', or
    'master'), verdict, wall seconds, and `blz check`'s timing table."""
    gates = []
    cur = None
    for raw in text.splitlines():
        m = STAMP.match(raw)
        if not m:
            continue
        when, line = ts(m.group(1)), ANSI.sub("", m.group(2))
        s = GATE_START.search(line)
        if s:
            cur = {"n": int(s.group(1)), "name": s.group(2), "start": when, "phases": {}}
            continue
        if cur is None:
            continue
        e = GATE_END.match(line)
        if e and int(e.group(1)) == cur["n"]:
            cur["verdict"] = e.group(3)
            cur["wall_s"] = round((when - cur["start"]).total_seconds())
            del cur["start"]
            gates.append(cur)
            cur = None
            continue
        p = PHASE.match(line)
        if p:
            cur["phases"][p.group(2)] = int(p.group(1))
    return gates


def landing_gate(gates, number):
    """The GREEN gate whose batch includes the pull request: the last such one."""
    hit = None
    for g in gates:
        if g.get("verdict") == "GREEN" and str(number) in g["name"].split("-"):
            hit = g
    return hit


# ---------------------------------------------------------------- fetching (cached)

def gh(*args, raw=False):
    out = subprocess.run(["gh", *args], check=True, capture_output=True, text=True).stdout
    return out if raw else json.loads(out)


def gh_pages(path):
    out = subprocess.run(["gh", "api", "--paginate", "--slurp", path], check=True,
                         capture_output=True, text=True).stdout
    return [e for page in json.loads(out) for e in page]


def cached(name, fetch):
    path = os.path.join(CACHE, name)
    if os.path.exists(path):
        with open(path) as f:
            return json.load(f)
    val = fetch()
    os.makedirs(CACHE, exist_ok=True)
    tmp = f"{path}.{os.getpid()}.{threading.get_ident()}.tmp"   # two PRs of one batch share a run
    with open(tmp, "w") as f:
        json.dump(val, f)
    os.replace(tmp, path)
    return val


def fetch_run_gates(run_id):
    def go():
        jobs = gh("api", f"repos/{REPO}/actions/runs/{run_id}/jobs")["jobs"]
        out = []
        for j in jobs:
            if not j["name"].startswith("bootstrap"):
                continue
            try:
                text = gh("api", "--allow-escape-sequences", f"repos/{REPO}/actions/jobs/{j['id']}/logs", raw=True)
            except subprocess.CalledProcessError:
                return {"expired": True, "gates": []}
            out.extend(read_gate_log(text))
        return {"expired": False, "gates": out}
    return cached(f"run-{run_id}.json", go)


def runner_of(jobs):
    """The machine of a run's gate, by the jobs GitHub lists for it."""
    for j in jobs:
        if j["name"].startswith("bootstrap") and j.get("runner_name"):
            return "hosted" if j.get("runner_group_name") == "GitHub Actions" else j["runner_name"]
    return "unknown"


def fetch_runner(run_id):
    # A file of its own: the gates kept before a run's machine was asked for don't name
    # it, and the logs they were read from expire. The jobs are still answered.
    return cached(f"runner-{run_id}.json", lambda: runner_of(gh("api", f"repos/{REPO}/actions/runs/{run_id}/jobs")["jobs"]))


def fetch_pr(pr):
    events = cached(f"pr-{pr['number']}.json",
                    lambda: gh_pages(f"repos/{REPO}/issues/{pr['number']}/timeline?per_page=100"))
    rec = read_timeline(pr, events)
    rec.update({"gate_s": None, "check_s": None, "rebuild_s": None, "runner": None, "batch": None})
    if rec["landed_run"]:
        g = landing_gate(fetch_run_gates(rec["landed_run"])["gates"], pr["number"])
        if g:
            rec["gate_s"] = g["wall_s"]
            rec["check_s"] = g["phases"].get("TOTAL")
            rec["rebuild_s"] = g["phases"].get("rebuild + test suite")
            rec["runner"] = fetch_runner(rec["landed_run"])
            rec["batch"] = len(g["name"].split("-"))
    return rec


def collect(since):
    prs = gh("pr", "list", "-R", REPO, "--state", "merged", "--base", "master", "--limit", "1000",
             "--search", f"merged:>={since}",
             "--json", "number,title,createdAt,mergedAt,closingIssuesReferences")
    with ThreadPoolExecutor(max_workers=8) as pool:
        recs = list(pool.map(fetch_pr, prs))
    return sorted(recs, key=lambda r: r["merged"])


# ---------------------------------------------------------------- reporting

def med(xs):
    xs = [x for x in xs if x is not None]
    return float(round(statistics.median(xs), 1)) if xs else None


def timing(recs):
    """{runner: its gates' medians}, the runner of the last gate first."""
    by = {}
    for r in sorted((r for r in recs if r["runner"]), key=lambda r: r["merged"], reverse=True):
        by.setdefault(r["runner"], []).append(r)
    return {name: {"merged": len(rs), **{k: med(r[k] for r in rs) for k in ("gate_s", "check_s", "rebuild_s")}}
            for name, rs in by.items()}


def weekly(recs):
    weeks = {}
    for r in recs:
        y, w, _ = ts(r["merged"]).isocalendar()
        weeks.setdefault(f"{y}-W{w:02d}", []).append(r)
    rows = []
    for wk in sorted(weeks):
        rs = weeks[wk]
        # A pull request merged with no landing comment was carried into master
        # by another one (an integration branch, #547) or merged by hand: it
        # never met the train, so it is no attempt at it.
        train = [r for r in rs if r["landed_run"]]
        times = timing(rs)
        runner = next(iter(times), None)
        rows.append({
            "week": wk,
            "merged": len(rs),
            "fixes": sum(len(r["fixes"]) for r in rs),
            "open_h": med(r["open_h"] for r in rs),
            "land_min": med(r["land_min"] for r in rs),
            "by_train": len(train),
            "first_try": round(100 * sum(1 for r in train if r["labels"] == 1) / len(train)) if train else None,
            "conflict": sum(r["removed"]["conflict"] for r in rs),
            "check": sum(r["removed"]["check"] for r in rs),
            "rejected": sum(r["rejected"] for r in rs),
            "pre_pushes": med(r["pre_pushes"] for r in rs),
            "runner": runner,
            "check_s": times[runner]["check_s"] if runner else None,
            "rebuild_s": times[runner]["rebuild_s"] if runner else None,
            "timing": times,
        })
    return rows


def fmt(v):
    return "—" if v is None else str(v)


def markdown(recs, rows, per_pr):
    out = ["| week | merged | by train | issues fixed | open→merge h (med) | label→land min (med) | first try % "
           "| train: conflict | train: check | rejected | pre-label pushes (med) | check s / rebuild s (med) on each runner |",
           "|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in rows:
        out.append("| " + " | ".join(fmt(r[k]) for k in
                   ("week", "merged", "by_train", "fixes", "open_h", "land_min", "first_try", "conflict", "check",
                    "rejected", "pre_pushes")) + " | " + ("; ".join(
                        f"{n}: {fmt(t['check_s'])} / {fmt(t['rebuild_s'])}" for n, t in r["timing"].items()) or "—") + " |")
    if per_pr:
        out += ["", "| PR | merged | open→merge h | labels | removed (conflict/check) | rejected | pre-label pushes "
                "| gate s | check s | rebuild s | runner | batch | fixes |",
                "|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
        for r in recs:
            out.append(f"| #{r['number']} | {r['merged'][:10]} | {r['open_h']} | {r['labels']} "
                       f"| {r['removed']['conflict']}/{r['removed']['check']} | {r['rejected']} | {r['pre_pushes']} "
                       f"| {fmt(r['gate_s'])} | {fmt(r['check_s'])} | {fmt(r['rebuild_s'])} | {fmt(r['runner'])} | {fmt(r['batch'])} "
                       f"| {' '.join('#%d' % i for i in r['fixes']) or '—'} |")
    return "\n".join(out)


# ---------------------------------------------------------------- self-test

def self_test():
    pr = {"number": 42, "title": "t", "createdAt": "2026-11-01T10:00:00Z", "mergedAt": "2026-11-01T16:00:00Z",
          "closingIssuesReferences": [{"number": 7}, {"number": 5}]}
    land = ("Landed on master in " + "a" * 40 +
            " by the merge train (https://github.com/o/r/actions/runs/999), tested together with: #42, #43.")
    events = [
        {"event": "committed", "committer": {"date": "2026-11-01T09:00:00Z"}},          # before open: not counted
        {"event": "head_ref_force_pushed", "created_at": "2026-11-01T11:00:00Z"},       # pre-label push 1
        {"event": "commented", "created_at": "2026-11-01T11:30:00Z", "actor": {"login": "someone"},
         "body": "Review: changes requested — the rule names one case"},
        {"event": "committed", "committer": {"date": "2026-11-01T11:45:00Z"}},          # pre-label push 2
        {"event": "commented", "created_at": "2026-11-01T11:50:00Z", "actor": {"login": "someone"},
         "body": "Looks fine. Review: changes requested is not on the first line"},
        {"event": "labeled", "created_at": "2026-11-01T12:00:00Z", "label": {"name": LABEL}},
        {"event": "labeled", "created_at": "2026-11-01T12:00:01Z", "label": {"name": "bug"}},
        {"event": "commented", "created_at": "2026-11-01T13:00:00Z", "actor": {"login": BOT},
         "body": "Removed from the merge train: **conflict with master**.\n\nx"},
        {"event": "head_ref_force_pushed", "created_at": "2026-11-01T13:10:00Z"},       # after label: not counted
        {"event": "labeled", "created_at": "2026-11-01T13:20:00Z", "label": {"name": LABEL}},
        {"event": "commented", "created_at": "2026-11-01T14:00:00Z", "actor": {"login": BOT},
         "body": "Removed from the merge train: **`blz check` fails** on master + this pull request (`abc`)\n\n"
                 "````\n\x1b[31m✗ work budget: self-compile work rose 2.1%\x1b[0m\n````"},
        {"event": "labeled", "created_at": "2026-11-01T15:00:00Z", "label": {"name": LABEL}},
        {"event": "commented", "created_at": "2026-11-01T16:00:01Z", "actor": {"login": BOT}, "body": land},
    ]
    r = read_timeline(pr, events)
    want = {"open_h": 6.0, "land_min": 60.0, "labels": 3, "rejected": 1, "pre_pushes": 2,
            "fixes": [5, 7], "landed_run": 999}
    bad = [f"{k}: {r[k]!r} != {v!r}" for k, v in want.items() if r[k] != v]
    if r["removed"] != {"conflict": 1, "check": 1, "bootstrap": 0, "other": 0}:
        bad.append(f"removed: {r['removed']!r}")
    if r["check_fail"] != ["✗ work budget: self-compile work rose 2.1%"]:
        bad.append(f"check_fail: {r['check_fail']!r}")

    log = "\n".join([
        "2026-11-01T14:10:00.0000000Z ##[group]gate 1 — 42-43 @ abcdef12",
        "2026-11-01T14:30:00.0000000Z Timing (wall clock, 2 cores):",
        "2026-11-01T14:30:00.0000000Z    437s  rebuild + test suite",
        "2026-11-01T14:30:00.0000000Z   1200s  TOTAL",
        "2026-11-01T14:30:01.0000000Z gate 1 (42-43): RED — log x",
        "2026-11-01T14:31:00.0000000Z ##[group]gate 2 — master @ abcdef12",
        "2026-11-01T14:50:00.0000000Z gate 2 (master): GREEN",
        "2026-11-01T14:51:00.0000000Z ##[group]gate 3 — 42 @ abcdef12",
        "2026-11-01T14:52:00.0000000Z \x1b[0m   400s  rebuild + test suite",
        "2026-11-01T14:52:00.0000000Z   1100s  TOTAL",
        "2026-11-01T15:11:00.5000000Z gate 3 (42): GREEN",
        "2026-11-01T15:12:00.0000000Z gate 4 (99): GREEN",                                # no start: ignored
    ])
    gates = read_gate_log(log)
    if [g["n"] for g in gates] != [1, 2, 3]:
        bad.append(f"gates: {[g['n'] for g in gates]!r}")
    g = landing_gate(gates, 42)
    if g is None or g["n"] != 3 or g["wall_s"] != 1200 or g["phases"] != {"rebuild + test suite": 400, "TOTAL": 1100}:
        bad.append(f"landing gate of #42: {g!r}")
    if landing_gate(gates, 4) is not None:
        bad.append("#4 matched a gate it is not in (a substring of 42?)")
    carried = dict(r, number=43, labels=0, landed_run=None, fixes=[], gate_s=None, check_s=None, rebuild_s=None, runner=None)
    landed = dict(r, gate_s=1200, check_s=1100, rebuild_s=400, runner="hosted", batch=2)
    rows = weekly([landed, carried])
    if rows[0]["first_try"] != 0 or rows[0]["by_train"] != 1 or rows[0]["merged"] != 2 or rows[0]["week"] != "2026-W44":
        bad.append(f"weekly: {rows[0]!r}")
    # Two machines in one week: a median for each, and the week's is the last one's.
    fast = [dict(landed, number=50 + i, merged=f"2026-11-01T17:0{i}:00Z", gate_s=700, check_s=s, rebuild_s=90, runner="box")
            for i, s in enumerate((500, 600, 700))]
    row = weekly([landed, *fast, carried])[0]
    if (row["runner"], row["check_s"], row["rebuild_s"]) != ("box", 600, 90) or \
            {n: (t["merged"], t["gate_s"], t["check_s"]) for n, t in row["timing"].items()} != {"box": (3, 700, 600), "hosted": (1, 1200, 1100)}:
        bad.append(f"a week of two runners: {row!r}")
    if "box: 600.0 / 90.0; hosted: 1100.0 / 400.0" not in markdown([landed], [row], True):
        bad.append(f"the table of a week of two runners: {markdown([landed], [row], True)}")
    for want_runner, group, name in (("hosted", "GitHub Actions", "GitHub Actions 7"), ("box", "Default", "box"), ("unknown", None, None)):
        got = runner_of([{"name": "plan", "runner_name": "other", "runner_group_name": "Default"},
                         {"name": "bootstrap + blz check (combined tree)", "runner_name": name, "runner_group_name": group}])
        if got != want_runner:
            bad.append(f"the runner of a job of group {group!r}: {got!r} != {want_runner!r}")
    if bad:
        print("loop-ledger self-test FAILED:\n  " + "\n  ".join(bad))
        return 1
    print("loop-ledger self-test: ok — labels, removals by reason, an explicit rejection, pre-label pushes, "
          "the landing gate and its check timing read back as built, each runner's times apart")
    return 0


def main(argv):
    if "--self-test" in argv:
        return self_test()
    since = "2026-10-03"
    if "--since" in argv:
        since = argv[argv.index("--since") + 1]
    recs = collect(since)
    rows = weekly(recs)
    if "--json" in argv:
        print(json.dumps({"prs": recs, "weeks": rows}, indent=1))
    else:
        print(markdown(recs, rows, "--prs" in argv))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
