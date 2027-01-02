#!/usr/bin/env python3
"""Nightly benchmark run: measure, compare against the kept results, report.

WHAT IS MEASURED. The compiler compiling itself (src/main.blz), and every
benchmark/*/*.blz that is one of the repo's own programs — read off
tools/blz_corpus.sh, the one definition every gate uses, so a corpus that must
fail (benchmark/autofix/, held to its ERROR markers by
test/api_test_autofix_corpus.sh) is not reported as a broken benchmark every
night — built the way `blz run --release` builds (-O3 plus the semantic and
size flags from tools/cflags.sh). A program that does not compile, or does
not run to the end, is reported on every run, whatever the baseline holds: one
that never built was never compared, and a regression of it would never be
seen. A listing with no program in it fails the run (exit 1).

WHAT IS TRUSTED. Peak RSS and minor page faults come from wait4() on the one
child, so they are that program's own numbers and nearly deterministic on a
shared runner. The fork is done by a ~1 MB C helper, not by Python: Linux
carries a process's peak RSS across exec, so a child forked from Python starts
at Python's ~15 MB and every smaller program reads as exactly that. The
helper also turns transparent huge pages off for the child
(PR_SET_THP_DISABLE, kept across exec): with THP the kernel maps a large
arena chunk 2 MB at a time, without it 4 KB at a time, so the same binary's
fault count moves ~300x with the host's THP policy. The runner image
20261025 moved that policy from `always` to `madvise`, and every program
that touches a large arena read as a +900% to +29000% fault regression
(issue #473). Pinned off, a fault is one 4 KB page on every host, which is
also the count that sees allocator churn. Wall time is the minimum of RUNS runs and still noisy there —
it gets a wider threshold and is reported, never the headline.

PEAK RSS, LEVEL TO LEVEL. The same binary's peak RSS falls on one of two levels
from run to run (the self-compile's ~12.8 MB apart), by where ASLR puts the
heap and how glibc's adaptive mmap threshold meets it (#853). So a side is not
one number but its levels (rss_levels), and the comparison pairs them: the
lowest with the lowest, the highest with the highest when both sides show two.
Every program runs RUNS times; one that has shown two levels is recorded so
(rss_two_levels), and the next run reads that off its baseline and runs it on,
up to RUNS_LEVELS, until both levels are seen — the extra runs land only where
the levels are.
A real regression moves every level, so it fails either pair at the same
threshold; a level only one side happened to land on is never compared with the
other side's other level.

WHAT IS A REGRESSION. Each night is compared with what the kept results
carry (compare), by three rules, one per kind of counter:

- Peak RSS and page faults are compared with the previous night AND with an
  ANCHOR per program and counter: the lowest value it has had since it was
  last reported, carried from night to night in the kept results. A drift
  split into steps under the threshold adds up against the anchor until it
  crosses it — the self-compile's peak RSS went +20.8% from 2026-11-01 to
  2026-12-10 in steps of at most +7.8%, and the previous night alone never
  saw it. A reported counter's anchor moves to the night that reported it, so
  each regression is reported once; a night below the anchor lowers it, so a
  regression that follows an improvement is measured from the improvement.
- A counter's change is a regression only when it also exceeds that
  counter's NOISE_FLOOR: the largest change one machine measured on programs
  whose code did not change (bench_replay.py --noise derives it from the kept
  results). Peak RSS has one: a program of ~1.7 MB swung up to 464 KB from
  night to night on the self-hosted runner (#811's +10% to +22% rows), which
  is file-backed pages the kernel maps for the program, not its memory.
  Page faults have none: no unchanged program's count crossed the threshold.
- Wall time is gated only with --wall-gate, which the workflow passes on a
  self-hosted runner — one machine — and not on GitHub's hosted runners, a
  pool of machines whose wall times varied +25% to +100% from night to night
  in 14.6% of programs (2026-11-01 to 2026-11-25). On the one machine other
  jobs share, a slow night is load, which passes: a wall time regressed when
  it is 25% over the fastest of the WALL_NIGHTS nights before it on
  WALL_NIGHTS nights running (wall_over). Every wall time is reported.

Usage: bench.py <blitzc> <out.json> [<baseline.json>] [--wall-gate]
       bench.py --list        the programs a run measures, one per line
Writes out.json, a markdown report to $GITHUB_STEP_SUMMARY (or stdout), and
exits 3 when a counter regressed (above).
"""
import json, os, subprocess, sys, tempfile, time
from pathlib import Path

# Runs per program.
RUNS = 3
# Runs, at most, of a program whose peak RSS is known to fall on two levels
# (rss_levels): it runs on past RUNS until this run has seen both, so its lower
# level is in the sample. The self-compile lands on the upper level in 5-80% of
# runs depending on the binary (#853); at 80%, three runs all land high on 51%
# of nights and eleven on 9%. Only a program that has shown two levels pays.
RUNS_LEVELS = 11
TIMEOUT = 120
# Two peak-RSS samples are one level unless they differ by more than this
# much, relative and absolute: within a level the self-compile varies ~0.2%,
# between its two levels ~2.8% (12.8 MB of 449 MB). A wider gap merges the two
# levels, so a regression of the upper one alone is compared with nothing.
# Ratchet: falls freely; rises only with a `Ratchet-raised:` trailer (tools/hooks/commit-msg).
LEVEL_GAP = 0.01
# Ratchet: falls freely; rises only with a `Ratchet-raised:` trailer (tools/hooks/commit-msg).
LEVEL_GAP_KB = 1024
# metric -> relative increase that counts as a regression
# Ratchet: falls freely; rises only with a `Ratchet-raised:` trailer (tools/hooks/commit-msg).
THRESHOLDS = {"rss_kb": 0.10, "minflt": 0.10, "wall_s": 0.25}
# Below this a wall time is scheduler noise (for_loop runs in 0.4 ms), so its
# relative change says nothing.
# Ratchet: falls freely; rises only with a `Ratchet-raised:` trailer (tools/hooks/commit-msg).
WALL_FLOOR_S = 0.05
# metric -> the largest change, in its own unit, that one machine measured on
# programs whose code did not change: a smaller change is not a regression,
# whatever its relative size (module doc). Derived, not chosen —
# `bench_replay.py --noise` over the self-hosted runner's kept results of
# 2026-11-27 to 2026-12-10 (9 nights): the range of each program's peak RSS
# around its own median, pooled over the 16 programs whose range crossed
# THRESHOLDS (each ~1.7 MB), is 464 KB; no program's fault count crossed it.
# Re-derive it when the runner changes; never raise it to close an issue.
# Ratchet: falls freely; rises only with a `Ratchet-raised:` trailer (tools/hooks/commit-msg).
NOISE_FLOOR = {"rss_kb": 464, "minflt": 0}
# A wall time on a shared machine is gated only when it stays 25% over the
# fastest of the WALL_NIGHTS nights before it for WALL_NIGHTS nights running.
# Measured on the self-hosted runner's kept results (bench_replay.py): one
# night over flagged 8 programs in 8 nights, every one load that passed the
# next night; two nights running flagged none.
# Ratchet: falls freely; rises only with a `Ratchet-raised:` trailer (tools/hooks/commit-msg).
WALL_NIGHTS = 2
# A program whose input is another program's output, as in the Benchmarks Game:
# k_nucleotide reads input.txt, which is fasta's output. Without the pairing it
# exits at once on a missing file and measures nothing.
INPUT_FROM = {"k_nucleotide": "fasta", "k_nucleotide_par": "fasta"}

REPO = Path(__file__).resolve().parents[2]
os.environ["BLITZ_HOME"] = str(REPO)


HELPER_C = r"""
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/wait.h>
int main(int argc, char **argv) {           /* measure <result> <timeout-s> cmd... */
    struct timespec a, b; struct rusage ru; int st;
    clock_gettime(CLOCK_MONOTONIC, &a);
    pid_t p = fork();
    if (p == 0) {
        if (prctl(PR_SET_THP_DISABLE, 1, 0, 0, 0) != 0) { perror("PR_SET_THP_DISABLE"); _exit(126); }
        alarm((unsigned)atoi(argv[2])); execvp(argv[3], argv + 3); _exit(127);
    }
    wait4(p, &st, 0, &ru);
    clock_gettime(CLOCK_MONOTONIC, &b);
    FILE *f = fopen(argv[1], "w");
    fprintf(f, "%d %.6f %ld %ld\n", WIFEXITED(st) ? WEXITSTATUS(st) : -WTERMSIG(st),
            (b.tv_sec - a.tv_sec) + (b.tv_nsec - a.tv_nsec) / 1e9, ru.ru_maxrss, ru.ru_minflt);
    fclose(f);
    return 0;
}
"""


def build_helper(work):
    src, exe = work / "measure.c", work / "measure"
    src.write_text(HELPER_C)
    subprocess.run(["gcc", "-O2", str(src), "-o", str(exe)], check=True)  # cflags: not Blitz-emitted C
    return exe


# EVIDENCE(perf-nightly): one run gives wall time, peak RSS and page faults
def measure(helper, argv, cwd, stdout=subprocess.DEVNULL):
    """Run argv once; return (exit, wall_s, rss_kb, minflt) for that child alone."""
    res = Path(cwd) / ".measure"
    subprocess.run([str(helper), str(res), str(TIMEOUT), *argv], cwd=cwd,
                   stdin=subprocess.DEVNULL, stdout=stdout, stderr=subprocess.DEVNULL, check=True)
    code, wall, rss, flt = res.read_text().split()
    res.unlink()
    return (int(code), float(wall), int(rss), int(flt))


def best_of(helper, argv, cwd, stdout_path=None, two_levels=False):
    """Run argv RUNS times — and, when its peak RSS is known to fall on two
    levels (`two_levels`, the baseline's record), on until both have been seen
    or RUNS_LEVELS runs have been made; its numbers. Wall time and faults read
    the first RUNS runs only, so a program that runs on is sampled for them
    exactly as one that does not."""
    rows = []
    while True:
        out = open(stdout_path, "wb") if stdout_path else subprocess.DEVNULL
        try:
            rows.append(measure(helper, argv, cwd, out))
        finally:
            if stdout_path:
                out.close()
        if rows[-1][0] != 0 or len(rows) >= RUNS_LEVELS:
            break
        if len(rows) >= RUNS and not (two_levels and len(rss_levels([r[2] for r in rows])) < 2):
            break
    code = max((r[0] for r in rows), key=abs)
    levels = rss_levels([r[2] for r in rows])
    first = rows[:RUNS]
    return {
        "exit": code,
        "wall_s": round(min(r[1] for r in first), 4),
        # The lowest level's peak, compared with the baseline's lowest; the
        # levels themselves are kept, so the highest is compared too (report).
        "rss_kb": levels[0],
        "rss_levels": levels,
        # Once a program has shown two levels it is known to: the next run
        # reads this off its baseline and runs on until it sees both.
        "rss_two_levels": two_levels or len(levels) > 1,
        "runs": len(rows),
        "minflt": max(r[3] for r in first),
    }


def known_two_levels(base_row):
    """Whether the baseline's record of a program says its peak RSS falls on
    two levels: its flag, or (a baseline written before the flag) its levels."""
    return bool(base_row.get("rss_two_levels") or len(base_row.get("rss_levels", [])) > 1)


def rss_pairs(head, base):
    """The level pairs a peak-RSS comparison reads, as (which, head, base): the
    lowest level of each side always, and the highest of each when both sides
    fell on more than one (rss_levels). Never a level of one side with the
    other side's other level."""
    pairs = [("lower", head[0], base[0])]
    if len(head) > 1 and len(base) > 1:
        pairs.append(("upper", head[-1], base[-1]))
    return pairs


def rss_levels(samples):
    """The levels a program's peak RSS fell on, lowest first: each the lowest
    sample of a run of samples no two neighbours of which differ by more than
    LEVEL_GAP (and LEVEL_GAP_KB). The same binary's peak lands on one of two
    levels from run to run, by where ASLR places the heap and its mappings and
    how glibc's adaptive mmap threshold meets them (#853: none with ASLR off,
    none with the threshold pinned). Pinning it in the runtime was measured
    and rejected — at glibc's starting value one program's faults rose 179x,
    at its ceiling 22 programs crossed a gate — so the levels are compared
    with each other, never one side's with the other's other."""
    s = sorted(samples)
    levels = [s[0]]
    for prev, cur in zip(s, s[1:]):
        if cur - prev > max(LEVEL_GAP * prev, LEVEL_GAP_KB):
            levels.append(cur)
    return levels


# EVIDENCE(perf-programs): the programs measured are benchmark/*/*.blz
# EVIDENCE(perf-run): each program is compiled from the root of the checkout
# EVIDENCE(perf-nightly): the programs are each benchmark/*/*.blz of the repo's own
def programs():
    """benchmark/*/*.blz that tools/blz_corpus.sh calls the repo's own, in run
    order (a program that reads another's output after it)."""
    listing = subprocess.run([str(REPO / "tools/blz_corpus.sh")], cwd=REPO, capture_output=True, check=True).stdout
    ours = {(REPO / p.decode()).resolve() for p in listing.split(b"\0") if p}
    progs = [p for p in REPO.glob("benchmark/*/*.blz") if p.resolve() in ours]
    return sorted(progs, key=lambda p: (p.stem in INPUT_FROM, p.stem))


def main():
    if sys.argv[1:] == ["--list"]:
        for p in programs():
            print(p.relative_to(REPO))
        return 0
    args = [a for a in sys.argv[1:] if a != "--wall-gate"]
    wall_gate = "--wall-gate" in sys.argv[1:]
    blitzc, out_json = Path(args[0]).resolve(), Path(args[1])
    baseline = json.loads(Path(args[2]).read_text()) if len(args) > 2 and Path(args[2]).is_file() else None
    progs = programs()
    # A run that measures no program is no measurement of them: the listing
    # is tools/blz_corpus.sh's, and a change there must not empty it unseen.
    if not progs:
        print("✗ bench.py: no benchmark/*/*.blz is in tools/blz_corpus.sh's listing — there is nothing to measure", file=sys.stderr)
        return 1
    # The scratch (the C and binary of every program, ~370 MB) goes when the
    # run ends, whatever its outcome (tools/lint_scratch_cleanup.py, #800).
    with tempfile.TemporaryDirectory(prefix="blz-bench-") as tmp:
        return measure_all(Path(tmp), blitzc, out_json, baseline, progs, wall_gate)


# EVIDENCE(perf-nightly): the self-compile and each program built at -O3 are measured
def measure_all(work, blitzc, out_json, baseline, progs, wall_gate):
    """Measure every program into `work`, write the results and the report; the exit status."""
    results = {}
    helper = build_helper(work)
    known = {name: known_two_levels(row) for name, row in (baseline or {}).get("results", {}).items()}

    # The compiler compiling itself: the one benchmark every change pays for.
    results["selfcompile"] = best_of(helper, [str(REPO / "tools/blzc.sh"), str(blitzc), "run", str(REPO / "src/main.blz"), str(work / "self.c")], REPO,
                                     two_levels=known.get("selfcompile", False))

    for src in progs:
        name = src.stem
        c_file, exe = work / f"{name}.c", work / name
        emit = subprocess.run([str(blitzc), "run", str(src), str(c_file)], cwd=REPO, capture_output=True, text=True, errors="replace")
        if emit.returncode != 0:
            results[name] = {"exit": None, "error": "blitzc: " + (emit.stderr or emit.stdout).strip().splitlines()[0][:200]}
            continue
        cc = subprocess.run(["gcc", *os.environ["BLZ_CSEM"].split(), *os.environ["BLZ_CSIZE"].split(), "-I", str(REPO / "lib"), str(c_file), "-o", str(exe), "-O3", "-lm", "-w"], capture_output=True, text=True)
        if cc.returncode != 0:
            results[name] = {"exit": None, "error": "gcc: " + cc.stderr.strip().splitlines()[0][:200]}
            continue
        run_dir = work / f"run_{name}"
        run_dir.mkdir()
        if name in INPUT_FROM:
            feeder = work / f"run_{INPUT_FROM[name]}" / "stdout.txt"
            if feeder.is_file():
                (run_dir / "input.txt").write_bytes(feeder.read_bytes())
        results[name] = best_of(helper, [str(exe)], run_dir, stdout_path=run_dir / "stdout.txt",
                                two_levels=known.get(name, False))

    sha = subprocess.run(["git", "rev-parse", "HEAD"], cwd=REPO, capture_output=True, text=True).stdout.strip()
    doc = {"sha": sha, "date": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "wall_gated": wall_gate,
           "results": results}
    lines, regressions = compare(doc, baseline, wall_gate)
    out_json.write_text(json.dumps(doc, indent=2) + "\n")
    report = "\n".join(lines) + "\n"
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write(report)
    (out_json.parent / "report.md").write_text(report)
    print(report)
    return 3 if regressions else 0


def over(m, v, ref):
    """Whether `v` is a regression of counter `m` against `ref`: over its
    relative threshold and over its noise floor (NOISE_FLOOR)."""
    return v - ref > THRESHOLDS[m] * ref and v - ref > NOISE_FLOOR[m]


def compare(doc, baseline, wall_gate):
    """Compare doc's results with the baseline's (the kept results of the
    previous night), by the module doc's rules. Writes into each of doc's rows
    what the next night compares with — `anchor`, `wall_recent`, `wall_over` —
    and returns the report's lines and the regressions."""
    sha, date, results = doc["sha"], doc["date"], doc["results"]
    regressions = []
    lines = [f"## Benchmarks at `{sha[:10]}`", ""]
    if baseline:
        lines.append(f"Previous night: `{baseline['sha'][:10]}` ({baseline['date']}).")
    else:
        lines.append("No baseline — this run becomes the first one.")
    floor = NOISE_FLOOR["rss_kb"]
    lines += ["",
              f"Peak RSS and page faults: +10% over the previous night or over the anchor — the lowest since "
              f"last reported, `@sha` when it is not the previous night — and, for RSS, more than {floor} KB "
              f"(the measured noise floor). Wall time: +25% over the fastest of the {WALL_NIGHTS} nights "
              f"before, on {WALL_NIGHTS} nights running"
              + ("." if wall_gate else " — reported, not gated: a hosted runner is not one machine."),
              "", "| program | RSS (KB) | minor faults | wall (s) | status |", "|---|---:|---:|---:|---|"]
    base = (baseline or {}).get("results", {})
    for name, r in results.items():
        b = base.get(name, {})
        b_ok = b.get("exit") == 0
        # A program this run could not measure is reported every night it is
        # not measured, whatever the baseline says: one that never built was
        # never compared, and a regression of it would never be seen. What it
        # compares with is carried on, untouched, to the night it is measured.
        if r.get("exit") is None:
            regressions.append(f"{name}: {'no longer builds' if b_ok else 'not measured — it does not build'} ({r['error']})")
            lines.append(f"| {name} | — | — | — | ❌ {r['error']} |")
            for k in ("anchor", "wall_recent", "wall_over"):
                if k in b:
                    r[k] = b[k]
            continue
        ok = r["exit"] == 0
        cells, flags = [], []
        anchors = {}
        for m in ("rss_kb", "minflt"):
            v = r[m]
            prev = b[m] if b_ok and b.get(m) else None
            # The anchor the baseline carries; a baseline written before
            # anchors were kept anchors at itself.
            a = (b.get("anchor") or {}).get(m)
            if a is None and prev is not None:
                a = {"value": prev, "sha": baseline["sha"], "date": baseline["date"]}
            # The anchor is never above the previous night (it is the lowest
            # since), so a change over the previous night is over the anchor
            # too: the anchor's is the one reported.
            anchored = a is not None and a["sha"] != (baseline or {}).get("sha")
            cell, hit = f"{v}", []
            if prev is not None:
                cell += f" ({(v - prev) / prev:+.0%}"
                if anchored:
                    cell += f"; {(v - a['value']) / a['value']:+.0%} @{a['sha'][:8]}"
                cell += ")"
            elif a:
                cell += f" ({(v - a['value']) / a['value']:+.0%} @{a['sha'][:8]})"
            if anchored and over(m, v, a["value"]):
                hit.append(f"{m} {(v - a['value']) / a['value']:+.0%} over its anchor `{a['sha'][:8]}` "
                           f"({a['date'][:10]}, +{v - a['value']})")
            elif prev is not None and over(m, v, prev):
                hit.append(f"{m} {(v - prev) / prev:+.0%} over the previous night (+{v - prev})")
            # Peak RSS level to level: the lowest with the lowest is the cell
            # above; the highest with the highest, when both sides fell on two
            # levels, is added to it (rss_pairs). The anchor is the lower level.
            if m == "rss_kb" and prev is not None:
                for which, hv, bv in rss_pairs(r.get("rss_levels", [v]), b.get("rss_levels", [prev]))[1:]:
                    cell += f"; {which} {hv} ({(hv - bv) / bv:+.0%})"
                    if over(m, hv, bv):
                        hit.append(f"rss_kb ({which} level) {(hv - bv) / bv:+.0%} over the previous night (+{hv - bv})")
            if hit and ok:
                cell += " 🔺"
                flags += hit
            cells.append(cell)
            # The next night's anchor: tonight when tonight reported this
            # counter or is below the anchor; the anchor otherwise. A night
            # that did not run to the end measured nothing to anchor at.
            if not ok:
                anchors[m] = a
            elif hit or a is None or v < a["value"]:
                anchors[m] = {"value": v, "sha": sha, "date": date}
            else:
                anchors[m] = a
        r["anchor"] = {m: x for m, x in anchors.items() if x}
        # Wall time: over the fastest of the nights before, on WALL_NIGHTS
        # nights running (wall_over counts them).
        v = r["wall_s"]
        recent = b.get("wall_recent") or ([b["wall_s"]] if b_ok and b.get("wall_s") else [])
        ref = min(recent) if recent else None
        cell = f"{v}"
        if b_ok and b.get("wall_s"):
            cell += f" ({(v - b['wall_s']) / b['wall_s']:+.0%})"
        if ok:
            slow = ref is not None and ref >= WALL_FLOOR_S and v - ref > THRESHOLDS["wall_s"] * ref
            r["wall_over"] = b.get("wall_over", 0) + 1 if slow else 0
            r["wall_recent"] = (recent + [v])[-WALL_NIGHTS:]
            if slow:
                cell += f"; {(v - ref) / ref:+.0%} over {ref}, night {r['wall_over']}"
                if r["wall_over"] == WALL_NIGHTS and wall_gate:
                    cell += " 🔺"
                    flags.append(f"wall_s {(v - ref) / ref:+.0%} over {ref}, {WALL_NIGHTS} nights running")
        else:
            r["wall_recent"], r["wall_over"] = recent, b.get("wall_over", 0)
        cells.append(cell)
        status = "ok" if ok else f"exit {r['exit']}"
        if not ok:
            flags.append(f"exit {r['exit']}" if b_ok else f"exit {r['exit']} (not measured: it does not run to the end)")
        if flags:
            regressions.append(f"{name}: " + ", ".join(flags))
            status = "⚠️ " + ", ".join(flags)
        lines.append(f"| {name} | " + " | ".join(cells) + f" | {status} |")
    if regressions:
        lines += ["", "### Regressions", *[f"- {x}" for x in regressions]]
    return lines, regressions


if __name__ == "__main__":
    sys.exit(main())
