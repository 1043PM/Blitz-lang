#!/usr/bin/env python3
"""
THE WEEKLY DASHBOARD — compile time, open issues and the PR loop, one row per ISO week.

WHY. Each reading exists somewhere — the nightly's artifacts, the loop ledger,
the issue list — but none of them answers "how is the project trending?", and
the nightly compared one night with the previous one only, so a rise in steps
under its threshold went unseen: self-compile peak RSS rose 20.9% from
2026-11-01 to 2026-12-11 with no single night above +7.8%. This joins them per
week and reads drift against a FIXED night.

Reads three sources back off GitHub and writes one self-contained HTML page:

  nightly    every `bench-results*` artifact of nightly-bench.yml: the compiler
             compiling itself (wall, peak RSS, page faults) and each
             benchmark/*/*.blz. Per week: the median of that week's nights.
  gate       tools/loop_ledger.py --json: the merge train's `blz check` total and
             its `rebuild + test suite` phase, merged PRs, first-try rate, landing
             time, train removals, rejected reviews.
  issues     every issue (open and closed); the open count at the END of each
             week is rebuilt from createdAt/closedAt, classed by its CURRENT labels
             (debt > bug > other) — a label changed later is read as it is now.

Wall times are only one series within one runner: CI moved from ubuntu-latest
to the self-hosted runner on 2026-11-27 (vars.BLITZ_RUNS_ON), so the page marks
that week and compares wall times only on the same side of it. RSS and page
faults do not depend on the machine's load and read across it.

Everything is read through `gh` from BLITZ_REPO (default 1043PM/Blitz-lang).
Artifacts never change once uploaded, so they are cached under
build/dashboard/cache/ and only new ones are fetched.

USAGE
  tools/weekly_dashboard.py --ai      the summary for an agent, ~1 KB: a row per week, then
                                      only the alerts its rules raise (`alerts: none` when quiet)
  tools/weekly_dashboard.py [--since YYYY-MM-DD] [--out PATH] [--ai]
      default since 2026-11-01 (its ISO week is the first column); default out
      build/dashboard/index.html, with summary.txt beside it on every run
  tools/weekly_dashboard.py --self-test   synthetic weeks, nights and issues with known counts
                                          and alerts, plus a quiet control (no network)
"""
import json
import os
import re
import statistics
import subprocess
import sys
from datetime import date, datetime, timedelta, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
REPO = os.environ.get("BLITZ_REPO", "1043PM/Blitz-lang")
WORK = os.path.join(ROOT, "build", "dashboard")
CACHE = os.path.join(WORK, "cache")
RUNNER_CHANGE = "2026-11-27"  # f69295b7: Linux jobs run where vars.BLITZ_RUNS_ON sends them


def sh(args, **kw):
    return subprocess.run(args, cwd=HERE, check=True, capture_output=True, text=True, errors="replace", **kw).stdout


def ts(s):
    return datetime.strptime(s[:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc)


def monday(d):
    d = d.date() if isinstance(d, datetime) else d
    return d - timedelta(days=d.weekday())


def med(xs):
    xs = [x for x in xs if x is not None]
    return round(statistics.median(xs), 4) if xs else None


# ---------------------------------------------------------------- nightly
def nightly(since):
    os.makedirs(CACHE, exist_ok=True)
    runs = json.loads(sh(["gh", "run", "list", "-R", REPO, "--workflow", "nightly-bench.yml", "--limit", "400",
                          "--json", "databaseId,createdAt,conclusion"]))
    out = []
    for r in runs:
        if r["createdAt"][:10] < (since - timedelta(days=7)).isoformat():
            continue
        rid = r["databaseId"]
        path = os.path.join(CACHE, f"{rid}.json")
        miss = path + ".none"
        if not os.path.exists(path) and not os.path.exists(miss):
            tmp = os.path.join(CACHE, f"tmp_{rid}")
            p = subprocess.run(["gh", "run", "download", "-R", REPO, str(rid), "--pattern", "bench-results*",
                                "--dir", tmp], cwd=HERE, capture_output=True, text=True)
            found = None
            for dp, _, fs in os.walk(tmp):
                if "bench.json" in fs:
                    found = os.path.join(dp, "bench.json")
            if p.returncode == 0 and found:
                os.replace(found, path)
            elif r["conclusion"] in ("success", "failure", "cancelled", "skipped"):
                open(miss, "w").close()  # a finished run with no artifact (skipped night) stays empty
            subprocess.run(["rm", "-rf", tmp])
        if os.path.exists(path):
            d = json.load(open(path))
            d["run"] = rid
            out.append(d)
    out.sort(key=lambda d: d["date"])
    return out


# ---------------------------------------------------------------- loop ledger
def ledger(since):
    script = os.path.join(HERE, "loop_ledger.py")
    since_l = (monday(since)).isoformat()
    env = dict(os.environ, LOOP_LEDGER_REPO=REPO)
    return json.loads(sh([sys.executable, script, "--since", since_l, "--json", "--prs"], env=env))


# ---------------------------------------------------------------- issues
def issues():
    return json.loads(sh(["gh", "issue", "list", "-R", REPO, "--state", "all", "--limit", "5000",
                          "--json", "number,title,createdAt,closedAt,labels,url"]))


def open_at(iss, t, k=None):
    """The issues open at instant t: created before it, not closed by it."""
    return [i for i in iss if i["c"] < t and (i["x"] is None or i["x"] >= t) and (k is None or i["k"] == k)]


def open_prs():
    return json.loads(sh(["gh", "pr", "list", "-R", REPO, "--state", "open", "--limit", "500",
                          "--json", "number,title,body,closingIssuesReferences"]))


# A pull request claims an issue it says it closes: GitHub's closing references,
# a closing keyword in its body, or the `(#N)` its title carries by convention.
CLOSING = re.compile(r"\b(?:fix(?:e[sd])?|close[sd]?|resolve[sd]?)\b:?\s+((?:#\d+(?:\s*,\s*|\s+and\s+|\s*))+)", re.I)
# An issue nobody should pick up: it waits on a decision, or it is of the lifetime
# checker being replaced, which takes no more fixes (#902).
BLOCKED = ("needs-owner", "research", "swap:retires")


def claims(prs):
    """{issue number: [open PRs that claim it]}."""
    out = {}
    for p in prs:
        nums = {r["number"] for r in (p.get("closingIssuesReferences") or [])}
        nums |= {int(n) for n in re.findall(r"#(\d+)", p.get("title") or "")}
        for m in CLOSING.finditer(p.get("body") or ""):
            nums |= {int(n) for n in re.findall(r"#(\d+)", m.group(1))}
        for n in nums:
            out.setdefault(n, []).append(p["number"])
    return out


def area_of(labels):
    return next((l[5:] for l in labels if l.startswith("area:")), "none")


def available(iss, claimed, now):
    """Open bugs an agent can take: no open PR claims them and none waits on a
    decision. Per area, oldest first, plus the claimed and blocked counts."""
    free, taken, blocked = {}, [], 0
    for i in iss:
        if i["k"] != "bug" or i["x"] is not None:
            continue
        if i["number"] in claimed:
            taken.append({"n": i["number"], "prs": sorted(claimed[i["number"]])})
        elif any(l in i["labels"] for l in BLOCKED):
            blocked += 1
        else:
            free.setdefault(area_of(i["labels"]), []).append(
                {"n": i["number"], "days": (now - i["c"]).days, "title": i.get("title", ""), "url": i.get("url", "")})
    areas = [{"area": a, "n": len(v), "oldest": sorted(v, key=lambda b: (-b["days"], b["n"]))}
             for a, v in free.items()]
    areas.sort(key=lambda a: (-a["n"], a["area"]))
    return {"free": sum(a["n"] for a in areas), "by_area": areas,
            "claimed": sorted(taken, key=lambda t: t["n"]), "blocked": blocked}


def area_flow(iss, start, end):
    """Per area, bugs opened minus bugs closed in [start, end)."""
    net = {}
    for i in iss:
        if i["k"] != "bug":
            continue
        d = (start <= i["c"] < end) - (i["x"] is not None and start <= i["x"] < end)
        if d:
            a = area_of(i["labels"])
            net[a] = net.get(a, 0) + d
    return dict(sorted(net.items(), key=lambda kv: (-abs(kv[1]), kv[0])))


def fail_reason(line):
    """The gate a failing line names, without its figures: the text before its
    first ': ' when that is short, else its start; numbers -> N, hashes -> H."""
    t = re.sub(r"^(?:✗|FAIL\b:?)\s*", "", line.strip())
    head = t.split(": ", 1)[0]
    t = head if len(head) <= 60 else t[:60]
    t = re.sub(r"\b[0-9a-f]{7,40}\b", "H", t)
    return re.sub(r"\d+(?:\.\d+)?", "N", t).strip()


def fail_reasons(prs):
    out = {}
    for p in prs:
        for line in p.get("check_fail", []):
            r = out.setdefault(fail_reason(line), {"reason": fail_reason(line), "n": 0, "prs": []})
            r["n"] += 1
            if p["number"] not in r["prs"]:
                r["prs"].append(p["number"])
    return sorted(out.values(), key=lambda r: (-r["n"], r["reason"]))


def klass(labels):
    if "debt" in labels:
        return "debt"
    if "bug" in labels:
        return "bug"
    return "other"


def build(since):
    now = datetime.now(timezone.utc)
    weeks = []
    w = monday(since)
    while w <= monday(now):
        weeks.append(w)
        w += timedelta(days=7)

    # nightly ------------------------------------------------------------
    nights = nightly(since)
    nrows = []
    for d in nights:
        s = d["results"].get("selfcompile", {})
        nrows.append({"date": d["date"], "sha": d["sha"][:8], "run": d["run"],
                      "wall_s": s.get("wall_s"), "rss_mb": round(s.get("rss_kb", 0) / 1024, 1),
                      "minflt_k": round(s.get("minflt", 0) / 1000, 1)})

    # benchmark table: each benchmark's first night on or after `since` vs the latest
    # (from `since`, not its week's Monday: bench.py counted page faults another way
    # before 2026-10-29, so an earlier baseline compares two methods)
    in_range = [d for d in nights if d["date"][:10] >= since.isoformat()]
    bench = []
    if in_range:
        last = in_range[-1]["results"]
        after = [d for d in in_range if d["date"][:10] >= RUNNER_CHANGE]
        for name, lv in sorted(last.items()):
            first = next((d for d in in_range if name in d["results"]), None)
            first_same = next((d for d in after if name in d["results"]), None)
            if not first:
                continue
            fv = first["results"][name]
            fs = first_same["results"][name] if first_same else None
            def pct(a, b):
                return round((b - a) / a * 100, 1) if a else None
            bench.append({"name": name, "since": first["date"][:10],
                          "rss0": fv.get("rss_kb"), "rss1": lv.get("rss_kb"),
                          "rss_pct": pct(fv.get("rss_kb", 0), lv.get("rss_kb", 0)),
                          "flt0": fv.get("minflt"), "flt1": lv.get("minflt"),
                          "flt_pct": pct(fv.get("minflt", 0), lv.get("minflt", 0)),
                          "wall_since": first_same["date"][:10] if first_same else None,
                          "wall0": fs.get("wall_s") if fs else None, "wall1": lv.get("wall_s"),
                          "wall_pct": pct(fs.get("wall_s", 0), lv.get("wall_s", 0)) if fs else None})

    # ledger -------------------------------------------------------------
    led = ledger(since)
    lw = {}
    for row in led["weeks"]:
        y, n = row["week"].split("-W")
        lw[date.fromisocalendar(int(y), int(n), 1)] = row

    # issues -------------------------------------------------------------
    iss = issues()
    for i in iss:
        i["labels"] = [l["name"] for l in i["labels"]]
        i["k"] = klass(i["labels"])
        i["c"] = ts(i["createdAt"])
        i["x"] = ts(i["closedAt"]) if i["closedAt"] else None

    areas = {}
    for i in iss:
        if i["k"] == "bug":
            for l in i["labels"]:
                if l.startswith("area:"):
                    areas[l] = areas.get(l, 0) + 1
    top_areas = [a for a, _ in sorted(areas.items(), key=lambda kv: -kv[1])][:5]

    rows = []
    for w in weeks:
        start = datetime(w.year, w.month, w.day, tzinfo=timezone.utc)
        end = min(start + timedelta(days=7), now)

        ob = open_at(iss, end, "bug")
        by_area = {a: sum(1 for i in ob if a in i["labels"]) for a in top_areas}
        by_area["other"] = sum(1 for i in ob if not any(a in i["labels"] for a in top_areas))
        ages = [(end - i["c"]).total_seconds() / 86400 for i in ob]

        ns = [r for r in nrows if start <= ts(r["date"]) < start + timedelta(days=7)]
        L = lw.get(w, {})
        rows.append({
            "week": w.isoformat(),
            "iso": f"W{w.isocalendar()[1]:02d}",
            "partial": end < start + timedelta(days=7),
            "self_wall": med(r["wall_s"] for r in ns),
            "self_rss": med(r["rss_mb"] for r in ns),
            "self_flt": med(r["minflt_k"] for r in ns),
            "nights": len(ns),
            "check_min": round(L["check_s"] / 60, 1) if L.get("check_s") else None,
            "rebuild_min": round(L["rebuild_s"] / 60, 1) if L.get("rebuild_s") else None,
            "open_bug": len(ob),
            "open_debt": len(open_at(iss, end, "debt")),
            "open_other": len(open_at(iss, end, "other")),
            "bug_age_med": round(statistics.median(ages), 1) if ages else None,
            "bugs_opened": sum(1 for i in iss if i["k"] == "bug" and start <= i["c"] < end),
            "bugs_closed": sum(1 for i in iss if i["k"] == "bug" and i["x"] and start <= i["x"] < end),
            "by_area": by_area,
            "area_flow": area_flow(iss, start, end),
            "merged": L.get("merged", 0),
            "fixes": L.get("fixes", 0),
            "first_try": L.get("first_try"),
            "land_min": L.get("land_min"),
            "open_h": L.get("open_h"),
            "removed_conflict": L.get("conflict", 0),
            "removed_check": L.get("check", 0),
            "rejected": L.get("rejected", 0),
        })

    work = available(iss, claims(open_prs()), now)
    bench_issues = [{"n": i["number"], "days": (now - i["c"]).days} for i in iss
                     if "benchmark" in i["labels"] and i["x"] is None]
    oldest = sorted([i for i in iss if i["k"] == "bug" and i["x"] is None], key=lambda i: i["c"])[:8]
    return {
        "generated": now.strftime("%Y-%m-%d %H:%M UTC"),
        "since": since.isoformat(),
        "runner_change": RUNNER_CHANGE,
        "weeks": rows,
        "nights": [r for r in nrows if r["date"][:10] >= monday(since).isoformat()],
        "bench": bench,
        "bench_issues": bench_issues,
        "work": work,
        "fail_reasons": fail_reasons(led["prs"]),
        "areas": top_areas + ["other"],
        "oldest_bugs": [{"n": i["number"], "title": i["title"], "url": i["url"],
                         "days": (now - i["c"]).days,
                         "area": next((l for l in i["labels"] if l.startswith("area:")), "")} for i in oldest],
    }


def summary(d):
    """The page's facts as plain text for an agent: one header line, one row per
    week, then only what crosses a rule. Every alert is derived from the rows;
    a quiet week prints `alerts: none`."""
    W, N = d["weeks"], d["nights"]
    full = [w for w in W if not w["partial"]]
    v = lambda x, f="{:g}": "-" if x is None else f.format(x)
    out = [f"blitz weekly {W[0]['week']}..{d['generated'][:10]} since={d['since']} "
           f"runner_change={d['runner_change']} (wall/check not comparable across it) *=partial week",
           "week rss_mb flt_k check_m rebuild_m open_bug open_debt open_other bug_in bug_out bug_age_d merged first_try% land_m removed rejected"]
    for w in W:
        out.append(" ".join([w["week"][5:] + ("*" if w["partial"] else ""), v(w["self_rss"], "{:.0f}"), v(w["self_flt"], "{:.0f}"), v(w["check_min"]),
                             v(w["rebuild_min"]), str(w["open_bug"]), str(w["open_debt"]), str(w["open_other"]),
                             str(w["bugs_opened"]), str(w["bugs_closed"]), v(w["bug_age_med"]), str(w["merged"]),
                             v(w["first_try"]), v(w["land_min"]),
                             str(w["removed_conflict"] + w["removed_check"]), str(w["rejected"])]))
    alerts = []
    base = next((r for r in N if r["date"][:10] >= d["since"]), None)
    if base and N:
        last = N[-1]
        for key, name in (("rss_mb", "rss"), ("minflt_k", "faults")):
            seq = [r[key] for r in N if r["date"] >= base["date"]]
            drift = (last[key] / base[key] - 1) * 100
            step = max(((b / a - 1) * 100 for a, b in zip(seq, seq[1:])), default=0)
            if drift >= 10:
                alerts.append(f"selfcompile {name} drift {drift:+.1f}% since {base['date'][:10]} ({base['sha']}"
                              f"->{last['sha']}); largest night step {step:+.1f}% < nightly +10% gate")
    if len(full) >= 2 and all(w["bugs_opened"] > w["bugs_closed"] for w in full[-2:]):
        alerts.append("bug backlog growing: in/out last 2 full weeks "
                      + ", ".join(f"{w['bugs_opened']}/{w['bugs_closed']}" for w in full[-2:])
                      + f"; open {W[0]['open_bug']}->{W[-1]['open_bug']}")
    if len(full) >= 3:
        prior = statistics.median(w["merged"] for w in full[:-1])
        if full[-1]["merged"] < prior / 2:
            alerts.append(f"merged PRs {full[-1]['merged']} last full week vs median {prior:g} before")
    for b in d["bench_issues"]:
        if b["days"] > 7:
            alerts.append(f"benchmark issue #{b['n']} open {b['days']}d")
    out.append("alerts: " + ("none" if not alerts else ""))
    out += ["- " + a for a in alerts]
    worse = sorted((b for b in d["bench"] if (b["rss_pct"] or 0) >= 10), key=lambda b: -b["rss_pct"])[:5]
    if worse:
        out.append("bench rss >=+10% since first night: " + ", ".join(f"{b['name']} {b['rss_pct']:+.0f}%" for b in worse))
    wk = d.get("work")
    if wk:
        out.append(f"work: {wk['free']} open bugs free to take (no open PR claims them, not "
                   f"{'/'.join(BLOCKED)}); {len(wk['claimed'])} claimed by open PRs"
                   + (" (" + ", ".join(f"#{c['n']}<-PR{'/'.join(map(str, c['prs']))}" for c in wk["claimed"][:6])
                      + (", ..." if len(wk["claimed"]) > 6 else "") + ")" if wk["claimed"] else "")
                   + f"; {wk['blocked']} blocked")
        out.append("free by area, oldest first: " + "; ".join(
            f"{a['area']} {a['n']} (" + " ".join(f"#{b['n']} {b['days']}d" for b in a["oldest"][:3]) + ")"
            for a in wk["by_area"][:5]))
    sign = lambda flow: ", ".join(f"{a} {n:+d}" for a, n in list(flow.items())[:5]) or "0"
    if full:
        out.append(f"bug net (opened-closed) by area, week {full[-1]['week'][5:]}: {sign(full[-1].get('area_flow', {}))}"
                   + (f"; this week: {sign(W[-1].get('area_flow', {}))}" if W[-1]["partial"] else ""))
    fr = d.get("fail_reasons") or []
    if fr:
        out.append(f"why the train failed merged PRs since {W[0]['week'][5:]}: "
                   + "; ".join(f"{r['reason']} x{r['n']}" for r in fr[:4]))
    return "\n".join(out) + "\n"


def self_test():
    fails = []

    def eq(what, got, want):
        if got != want:
            fails.append(f"{what}: got {got!r}, want {want!r}")

    # open_at: an issue counts at t when created before t and not closed by t
    t = ts("2026-11-09T00:00:00")
    iss = [{"c": ts("2026-11-01T00:00:00"), "x": None, "k": "bug"},
           {"c": ts("2026-11-01T00:00:00"), "x": ts("2026-11-08T00:00:00"), "k": "bug"},
           {"c": ts("2026-11-01T00:00:00"), "x": ts("2026-11-09T00:00:00"), "k": "bug"},  # closed AT t: open
           {"c": ts("2026-11-09T00:00:00"), "x": None, "k": "bug"},                       # created AT t: not yet
           {"c": ts("2026-11-02T00:00:00"), "x": None, "k": "debt"}]
    eq("open bugs", len(open_at(iss, t, "bug")), 2)
    eq("open all", len(open_at(iss, t)), 3)
    eq("class", [klass(["debt", "bug"]), klass(["bug", "area:x"]), klass(["enhancement"])], ["debt", "bug", "other"])

    def week(day, **kw):
        w = {"week": day, "partial": False, "self_wall": 2.0, "self_rss": 400, "self_flt": 110,
             "check_min": 30, "rebuild_min": 7, "open_bug": 10, "open_debt": 5, "open_other": 3,
             "bug_age_med": 3, "bugs_opened": 5, "bugs_closed": 6, "merged": 30, "first_try": 90,
             "land_min": 35, "removed_conflict": 0, "removed_check": 0, "rejected": 0}
        w.update(kw)
        return w

    def night(day, rss, flt, sha):
        return {"date": day + "T03:00:00Z", "sha": sha, "rss_mb": rss, "minflt_k": flt}

    days = ["2026-11-02", "2026-11-09", "2026-11-16", "2026-11-23"]
    # every rule fires: RSS +20% in steps of under 10%, bugs in > out twice, throughput halved,
    # a benchmark issue 9 days old
    loud = {"generated": "2026-11-27 00:00 UTC", "since": "2026-11-01", "runner_change": "2026-11-27",
            "weeks": [week(days[0]), week(days[1]), week(days[2], bugs_opened=9, bugs_closed=2),
                      week(days[3], bugs_opened=8, bugs_closed=1, merged=10)],
            "nights": [night("2026-10-30", 500, 10, "old"), night("2026-11-01", 400, 100, "base"),
                       night("2026-11-08", 430, 101, "b"), night("2026-11-15", 460, 102, "c"),
                       night("2026-11-22", 480, 103, "last")],
            "bench": [{"name": "selfcompile", "rss_pct": 20.0}, {"name": "quiet", "rss_pct": 3.0}],
            "bench_issues": [{"n": 811, "days": 9}], "oldest_bugs": [{"n": 1, "days": 4}]}
    out = summary(loud)
    alerts = [l for l in out.splitlines() if l.startswith("- ")]
    eq("alert count", len(alerts), 4)
    eq("drift base is the first night on or after since",
       "rss drift +20.0% since 2026-11-01 (base->last); largest night step +7.5%" in out, True)
    eq("faults under 10% raise nothing", "faults drift" in out, False)
    eq("backlog", "in/out last 2 full weeks 9/2, 8/1" in out, True)
    eq("throughput", "merged PRs 10 last full week vs median 30 before" in out, True)
    eq("benchmark issue", "benchmark issue #811 open 9d" in out, True)
    eq("bench list keeps only >=+10%", "selfcompile +20%" in out and "quiet" not in out, True)
    eq("one row per week", sum(1 for l in out.splitlines() if l[:2] == "11"), 4)

    # claims: GitHub's closing references, a closing keyword's list, the title's (#N); a bare mention is not one
    prs = [{"number": 101, "title": "L015: a fix (#20)", "body": "Fixes #12, #13 and #14.\n\nSee #99.",
            "closingIssuesReferences": [{"number": 30}]},
           {"number": 102, "title": "tools: no issue", "body": "closes: #12", "closingIssuesReferences": []}]
    eq("claims", {k: sorted(v) for k, v in sorted(claims(prs).items())},
       {12: [101, 102], 13: [101], 14: [101], 20: [101], 30: [101]})

    # available: an open bug is free unless an open PR claims it or it waits on a decision
    now = ts("2026-11-20T00:00:00")
    def bug(n, area, created, closed=None, labels=(), k="bug"):
        return {"number": n, "k": k, "c": ts(created), "x": ts(closed) if closed else None,
                "labels": ["bug", f"area:{area}", *labels]}
    iss2 = [bug(1, "verifier", "2026-11-01T00:00:00"), bug(2, "verifier", "2026-11-10T00:00:00"),
            bug(3, "verifier", "2026-11-05T00:00:00"), bug(12, "codegen", "2026-11-02T00:00:00"),
            bug(4, "codegen", "2026-11-03T00:00:00", labels=("needs-owner",)),
            bug(7, "verifier", "2026-11-01T00:00:00", labels=("swap:retires",)),
            bug(5, "codegen", "2026-11-03T00:00:00", closed="2026-11-04T00:00:00"),
            bug(6, "std", "2026-11-03T00:00:00", k="debt")]
    w2 = available(iss2, claims(prs), now)
    eq("free", w2["free"], 3)
    eq("free order", [(a["area"], [b["n"] for b in a["oldest"]]) for a in w2["by_area"]], [("verifier", [1, 3, 2])])
    eq("claimed", w2["claimed"], [{"n": 12, "prs": [101, 102]}])
    eq("blocked", w2["blocked"], 2)

    # area_flow: opened in the window +1, closed in it -1, both 0 and unlisted, outside ignored
    f = area_flow(iss2 + [bug(7, "tooling", "2026-11-16T00:00:00", closed="2026-11-17T00:00:00"),
                          bug(8, "tooling", "2026-11-01T00:00:00", closed="2026-11-17T00:00:00"),
                          bug(9, "verifier", "2026-11-17T00:00:00")],
                  ts("2026-11-16T00:00:00"), ts("2026-11-23T00:00:00"))
    eq("area flow", f, {"tooling": -1, "verifier": 1})

    # fail_reason: the gate's name without its figures
    eq("reasons", [fail_reason("✗ self-compile work: 247.8471 calls per token (436384338 calls)"),
                   fail_reason("FAIL api_test_stale_read.sh"),
                   fail_reason("✗ head 5baf54de: the batch's compiler does not build"),
                   fail_reason("✗ CLAUDE.md (+ @-imports) is 44194 bytes, over its budget of 44186 (tools/x).")],
       ["self-compile work", "api_test_stale_read.sh", "head H", "CLAUDE.md (+ @-imports) is N bytes, over its budget of N"])
    eq("reasons grouped", [(r["reason"], r["n"], r["prs"]) for r in fail_reasons(
        [{"number": 1, "check_fail": ["✗ self-compile work: 1.5 calls", "✗ self-compile work: 2 calls"]},
         {"number": 2, "check_fail": ["✗ self-compile work: 3 calls", "FAIL x.sh"]}])],
       [("self-compile work", 3, [1, 2]), ("x.sh", 1, [2])])
    loud2 = dict(loud, work=w2, fail_reasons=fail_reasons([{"number": 1, "check_fail": ["✗ lint: a"]}]))
    out2 = summary(loud2)
    eq("summary work", "work: 3 open bugs free to take" in out2 and "1 claimed by open PRs (#12<-PR101/102)" in out2
       and "2 blocked" in out2 and "verifier 3 (#1 19d #3 15d #2 10d)" in out2, True)
    eq("summary reasons", "lint x1" in out2, True)

    # the control: the same shape with nothing to report
    quiet = dict(loud, weeks=[week(d) for d in days], bench_issues=[{"n": 811, "days": 7}],
                 nights=[night("2026-11-01", 400, 100, "base"), night("2026-11-22", 420, 105, "last")])
    eq("quiet", "alerts: none" in summary(quiet), True)

    for f in fails:
        print("FAIL", f)
    print(f"weekly_dashboard self-test: {'FAIL' if fails else 'ok'} ({len(fails)} failures)")
    return 1 if fails else 0


def main():
    since = date(2026, 11, 1)
    out = os.path.join(WORK, "index.html")
    ai = False
    a = sys.argv[1:]
    while a:
        f = a.pop(0)
        if f == "--since":
            since = date.fromisoformat(a.pop(0))
        elif f == "--self-test":
            sys.exit(self_test())
        elif f == "--ai":
            ai = True
        elif f == "--out":
            out = os.path.abspath(a.pop(0))
        else:
            sys.exit(__doc__)
    data = build(since)
    tpl = open(os.path.join(HERE, "weekly_dashboard.html")).read()
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w") as f:
        f.write(tpl.replace("/*__DATA__*/null", json.dumps(data)))
    text = summary(data)
    with open(os.path.join(os.path.dirname(out), "summary.txt"), "w") as f:
        f.write(text)
    print(text if ai else out, end="" if ai else "\n")


if __name__ == "__main__":
    main()
