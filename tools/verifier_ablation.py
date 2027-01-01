#!/usr/bin/env python3
"""
THE VERIFIER-ABLATION HARNESS — does disabling a check fail a test?

WHY. A check whose removal fails nothing is a check nobody knows still works
(V12 §4 T1). "Green hides never-ran"
(R68) applies to the verifier itself: every gate can pass while a check
the certificate relies on has silently stopped firing. This harness asks the
question for every diagnostic code at once and records the answer.

HOW A CHECK IS DISABLED. The compiler's reporting sinks ask
`Ablate_drops` (src/diag_ablate.blz) before recording a diagnostic. With
BLITZ_ABLATE=<code> that code is never reported: the check runs and what it
finds is thrown away — what a program would see if the check did not exist.
Here it is always `quiet,<code>`: a compiler under a switch says so, or refuses
(src/diag_ablate.blz, THE RULE OF A SWITCH), and a word more than without it
would fail every test that runs `blz cert`, whichever code is off: all of them
would read as caught. QUIET is the one spelling of it in this file. One
compiler serves every code; nothing is rebuilt per code. Unset, the hook is
never read on a clean compile.

WHICH CODES. Not a list. Two sources, both read off the compiler:
  * every code a gate run REPORTED (BLITZ_DIAG_LOG: one `<code> <stage> <unit>`
    line per reported diagnostic, <stage> being the sink's own type name);
  * every code-shaped string literal in src/*.blz — a message prefix `"X: …"` or
    a bare `"X"` — so a code no gate ever exercises is still listed (it is the
    starkest "fails nothing": it is never even reported).
A code BACKS THE CERTIFICATE when a stage that reports it runs before the
certificate is emitted: the stage's `<Stage>.new(` / `<Stage>_…(` call precedes
the first `API_emitCertificate(` in src/main.blz. That is read off main.blz on
every run, so a stage moved before or after the certificate moves its codes.
Codes of the other stages (codegen) are ablated and reported too, separately.

WHICH TESTS. The gates of `blz check` that run the compiler on programs that can
be REJECTED: the native + API suite (`blz test`), the Rosetta corpus, the doc
snippets and the coverage grid. (The shipped-corpus compile is positive-only, so
no ablation can fail it.) Each gate runs once with the log on — the OBSERVE run,
which must be green — and that run tells which units (a test file, a rosetta
entry, a doc, the grid) each code was reported in. Ablating a code can change
only a unit in which it was reported, so each code reruns exactly those units:
sound, and far cheaper than a whole `blz check` per code. A diagnostic logged
with no unit reruns that whole gate.

NON-VACUITY, on every run:
  * every gate's observe run logs at least one coded diagnostic: a gate that
    rejected nothing was not measured, and its codes would read as
    fails-nothing;
  * the observe run sets BLITZ_ABLATE to a code nothing reports, and must be
    green — the hook itself disables nothing it is not asked to. It runs
    under the same bounds as every ablated run (BOUNDS), so it is their
    control too: a unit that fails it there (a runtime test meant to be
    larger than the bound, #707) is listed, and no failure of that unit under
    an ablation counts as a catch;
  * a test that runs a command which refuses under a switch (`cert`, `verify`,
    `doc`, `spec`, `api`, `graph`) must PASS with a code off that it never
    reports: where the switch itself fails it, so would every code (#1883).
    The control can't show that, since its code is none of the compiler's;
  * every code a suite test asserts with a `rejects "<code>…"` block and was
    observed reporting in that test must come out CAUGHT; one that does not is
    listed as an inconsistency, and a run where no such code is caught fails.
`--self-test` runs only the second check, on one such code (derived, not
named), plus a control code, in a few seconds.

BOUNDS. Every gate process runs under RLIMIT_AS (--mem-gb, default 6 GiB per
process) and RLIMIT_CPU (--cpu-s, default 300 s per process), and each gate
invocation under a wall-clock timeout (--timeout-s). A disabled check can send
the compiler past a point it never expected to reach; a probe must not exhaust
the machine. A timeout counts as a failure of the unit (the suite would not
finish), and is marked as one.

USAGE
  tools/verifier_ablation.py                     full run -> build/ablation/
  tools/verifier_ablation.py --codes L004,V002   only those codes
  tools/verifier_ablation.py --self-test
  tools/verifier_ablation.py --reuse-observe     skip the observe run (reuse logs)
  tools/verifier_ablation.py --reuse-observe --resume   keep every verdict already recorded
Output: <out>/ablation.tsv (one row per code) and <out>/summary.md.
"""

import argparse
import json
import os
import re
import resource
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from collections import defaultdict

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.environ["BLITZ_HOME"] = REPO
CONTROL_CODE = "__ablation_control__"


def QUIET(code):
    """The BLITZ_ABLATE value that turns @code off and leaves every other byte as it was."""
    return "quiet," + code


# gate name -> (command, how a restricted rerun is built)
GATES = ("suite", "rosetta", "docs", "grid")


def limits(mem_gb, cpu_s):
    def apply():
        os.setsid()
        b = int(mem_gb * (1 << 30))
        resource.setrlimit(resource.RLIMIT_AS, (b, b))
        resource.setrlimit(resource.RLIMIT_CPU, (cpu_s, cpu_s))
    return apply


# The compiler every gate runs (blitz.sh BLITZC); its basename is what a stop
# mark selects (lib/preamble.h, "The stop mark").
COMPILER = os.path.join(REPO, "build", "blitzc")

def run(cmd, env_extra, args, log_path):
    env = dict(os.environ)
    for k in ("BLITZ_ABLATE", "BLITZ_DIAG_LOG", "BLITZ_DIAG_UNIT", "BLITZ_TEST_ONLY"):
        env.pop(k, None)
    env.update(env_extra)
    t0 = time.time()
    with open(log_path, "w") as out:
        p = subprocess.Popen(cmd, cwd=REPO, env=env, stdout=out, stderr=subprocess.STDOUT,
                             preexec_fn=limits(args.mem_gb, args.cpu_s))
        try:
            rc = p.wait(timeout=args.timeout_s)
            timed_out = False
        except subprocess.TimeoutExpired:
            os.killpg(p.pid, signal.SIGKILL)
            p.wait()
            rc, timed_out = -9, True
    return rc, timed_out, time.time() - t0


def gate_cmd(gate, units, tmpdir):
    """The command and env for one gate, restricted to `units` (None = whole gate)."""
    if gate == "suite":
        env = {}
        if units is not None:
            only = os.path.join(tmpdir, "test_only.txt")
            with open(only, "w") as f:
                f.write("\n".join(sorted(units)) + "\n")
            env["BLITZ_TEST_ONLY"] = only
        return ["./blitz.sh", "test"], env
    if gate == "rosetta":
        names = [] if units is None else sorted(u.split("/", 1)[1] for u in units)
        return ["./blitz.sh", "rosetta"] + names, {}
    if gate == "docs":
        cmd = ["tools/doc_snippets.sh"]
        if units is not None:
            for u in sorted(units):
                cmd += ["-f", u.split(":", 1)[1]]
        return cmd, {}
    if gate == "grid":
        return ["tools/lint_check_coverage.sh"], {"BLITZ_DIAG_UNIT": "grid"}
    raise ValueError(gate)


def gate_of(unit, logged_gate):
    if unit.startswith("rosetta/"):
        return "rosetta"
    if unit.startswith("doc:"):
        return "docs"
    if unit == "grid":
        return "grid"
    return logged_gate


def failing_units(gate, text):
    out = []
    pats = {
        "suite": r"FAIL ([A-Za-z0-9_.]+)",
        "rosetta": r"✗ ([0-9]{3}_[a-z0-9_]+)",
        "docs": r"FAIL ([^\s:]+:[0-9]+)",
        "grid": r"✗ (.{0,80})",
    }
    for m in re.finditer(pats[gate], text):
        if m.group(1) not in out:
            out.append(m.group(1))
    return out


# ── the code set ────────────────────────────────────────────────────────────
CODE_RE = r"(?:E_[A-Z0-9_]*[A-Z0-9]|E[0-9]{3}|[A-Z][0-9]{3}(?:-[A-Z]+)?)"


def source_codes():
    """code -> set of src files a code-shaped literal appears in."""
    found = defaultdict(set)
    lit = re.compile(r'"(' + CODE_RE + r')(?:"|:)')
    for name in sorted(os.listdir(os.path.join(REPO, "src"))):
        # c_env.blz is generated from the C headers: its literals are C names
        # (errno macros like E_R…), not codes any stage reports, and
        # extern_known.blz's are the runtime's. A *_test.blz
        # names codes to assert them; it reports none. diag_codes.blz is the list
        # this function makes (tools/diag_codes.py).
        if not name.endswith(".blz") or name in ("c_env.blz", "extern_known.blz", "diag_codes.blz") or name.endswith("_test.blz"):
            continue
        with open(os.path.join(REPO, "src", name), encoding="utf-8") as f:
            for line in f:
                for m in lit.finditer(line):
                    found[m.group(1)].add(name)
    return found


def stage_types():
    """Every struct declared in src/ — a pipeline stage's sink reports under its type's name."""
    types = set()
    pat = re.compile(r"^(?:pub )?struct ([A-Z][A-Za-z0-9]*)\b")
    for name in os.listdir(os.path.join(REPO, "src")):
        if name.endswith(".blz"):
            with open(os.path.join(REPO, "src", name), encoding="utf-8") as f:
                for line in f:
                    m = pat.match(line)
                    if m:
                        types.add(m.group(1))
    return types


def producer_stages(stages):
    """The stages whose `<Stage>.new(`/`<Stage>_x(` call precedes API_emitCertificate in main.blz.

    Only a stage that is a TYPE of the compiler (a struct of src/) can produce the
    certificate: the front ends that report through the hook too — the command
    line, the API loop, `graph patch`, the package resolver — label their reports
    with a name that is no type (Main, API, Graph, Pkg), because they are not
    stages whose result the certificate states. So does a verifier NOTICE
    (Notice): it sets no error, so no verdict rests on it. A code a stage also
    reports as an error (V004-PARTIAL in a verdict) still backs it through that
    stage."""
    with open(os.path.join(REPO, "src", "main.blz"), encoding="utf-8") as f:
        lines = f.read().split("\n")
    cert = next(i for i, l in enumerate(lines) if "API_emitCertificate(" in l)
    types = stage_types()
    producers = set()
    for s in stages:
        if s not in types:
            continue
        pat = re.compile(r"\b" + re.escape(s) + r"[._][A-Za-z_]+\(")
        first = next((i for i, l in enumerate(lines) if pat.search(l)), None)
        if first is not None and first < cert:
            producers.add(s)
    return producers, cert + 1


def named_in_tests():
    """code -> the test files that name it: the suite, the API tests, in-module
    tests, rosetta counterexamples. A code a test names but no hooked sink ever
    reported is printed by a path outside the sinks (main.blz's command line,
    the API envelope) — the hook cannot disable it, and the table says so."""
    found = defaultdict(set)
    tok = re.compile(r"\b(" + CODE_RE + r")\b")
    paths = []
    for name in os.listdir(os.path.join(REPO, "test")):
        if (name.startswith("test_") and name.endswith(".blz")) or (name.startswith("api_test_") and name.endswith(".sh")):
            paths.append(os.path.join(REPO, "test", name))
    for root in ("src", "std"):
        for name in os.listdir(os.path.join(REPO, root)):
            if name.endswith("_test.blz"):
                paths.append(os.path.join(REPO, root, name))
    rroot = os.path.join(REPO, "rosetta")
    for entry in os.listdir(rroot):
        rej = os.path.join(rroot, entry, "rejects")
        if os.path.isdir(rej):
            paths += [os.path.join(rej, n) for n in os.listdir(rej) if n.endswith(".blz")]
    for p in paths:
        with open(p, encoding="utf-8", errors="replace") as f:
            for m in tok.finditer(f.read()):
                found[m.group(1)].add(os.path.relpath(p, REPO))
    return found


def marker_codes():
    """basename -> the codes the file asserts: the leading code-shaped token of the text of each of its
    `test "…" rejects "<text>"` blocks (a text that names no code asserts none)."""
    out = defaultdict(set)
    header = re.compile(r'^test[ \t]+"(?:[^"\\\n]|\\.)*"[ \t]+rejects[ \t]+"(' + CODE_RE + r')\b', re.M)
    root = os.path.join(REPO, "test")
    for name in sorted(os.listdir(root)):
        if not (name.startswith("test_") and name.endswith(".blz")):
            continue
        with open(os.path.join(root, name), encoding="utf-8", errors="replace") as f:
            for m in header.finditer(f.read()):
                out[name].add(m.group(1))
    return out


def marker_pairs(markers):
    """Every (test basename, code) the tests assert, in a fixed order."""
    return sorted((t, c) for t, cs in markers.items() for c in cs)


# ── the runs ────────────────────────────────────────────────────────────────
# gate -> the units that fail in the observe run, with NO check disabled, under
# the same bounds as every ablated run (observe). A failure of one of them in
# an ablated run is the bounds', not the check's absence: it is never a catch.
CONTROL_FAILED = {}


def observe(args, outdir):
    """Every gate once, logging, with a control ablation. Returns gate -> log path.

    The observe run is the CONTROL of every ablated run: the same gate, the
    same bounds (RLIMIT_AS, RLIMIT_CPU on every process), nothing disabled. A
    unit that fails it fails for a reason that is not an ablation — a runtime
    test meant to be large (api_test_stale_read.sh retires twenty 1 GB chunks,
    #707) is past RLIMIT_AS on its own — so it is recorded in CONTROL_FAILED,
    listed, and its failures under an ablation are not counted (ablate). A gate
    whose failure names no unit, or that ran out of time, cannot be judged
    unit by unit, and stops the run as before."""
    logs = {}
    for gate in GATES:
        log = os.path.join(outdir, f"observe.{gate}.diag")
        open(log, "w").close()
        cmd, env = gate_cmd(gate, None, outdir)
        env.update({"BLITZ_DIAG_LOG": log, "BLITZ_ABLATE": QUIET(CONTROL_CODE)})
        out = os.path.join(outdir, f"observe.{gate}.out")
        rc, to, secs = run(cmd, env, args, out)
        print(f"  observe {gate:8s} rc={rc}{' TIMEOUT' if to else ''} {secs:6.1f}s", flush=True)
        if rc != 0:
            with open(out, encoding="utf-8", errors="replace") as f:
                fu = failing_units(gate, f.read())
            if to or gate == "grid" or not fu:
                sys.exit(f"✗ the observe run of {gate} is not green (see {out}) — "
                         "the baseline must pass before a check can be ablated against it")
            CONTROL_FAILED[gate] = set(fu)
            print(f"    {len(fu)} unit(s) of {gate} fail with no check disabled under the bounds "
                  f"(--mem-gb {args.mem_gb:g}, --cpu-s {args.cpu_s}), so no failure of theirs is a catch: "
                  f"{', '.join(fu)}", flush=True)
        logs[gate] = log
    with open(os.path.join(outdir, "observe.control_failed.json"), "w") as f:
        json.dump({g: sorted(u) for g, u in CONTROL_FAILED.items()}, f)
    return logs


def reuse_control_failed(outdir):
    """The control failures an earlier observe run of <outdir> recorded."""
    try:
        with open(os.path.join(outdir, "observe.control_failed.json"), encoding="utf-8") as f:
            CONTROL_FAILED.update({g: set(u) for g, u in json.load(f).items()})
    except (OSError, ValueError):
        sys.exit(f"✗ --reuse-observe: {outdir} holds no observe.control_failed.json — observe again")


def read_logs(logs):
    stages = defaultdict(set)
    units = defaultdict(lambda: defaultdict(set))   # code -> gate -> units ('' = unattributed)
    uncoded = 0
    for gate, log in logs.items():
        with open(log, encoding="utf-8", errors="replace") as f:
            for line in f:
                parts = line.rstrip("\n").split("\t")
                if len(parts) < 3:
                    continue
                code, stage, unit = parts[0], parts[1], parts[2]
                if not code:
                    uncoded += 1
                    continue
                stages[code].add(stage)
                units[code][gate_of(unit, gate)].add(unit)
    return stages, units, uncoded


def coded_lines(log):
    """How many diagnostics with a code <log> records (read_logs's format)."""
    n = 0
    with open(log, encoding="utf-8", errors="replace") as f:
        for line in f:
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= 3 and parts[0]:
                n += 1
    return n


def compiler_died(mark):
    """Did a run of the compiler under the mark file start and never end?

    lib/preamble.h, "The stop mark": a marked process writes `start <pid>` and,
    unless it stops or is killed, `end <pid>`."""
    alive = set()
    try:
        with open(mark, encoding="utf-8", errors="replace") as f:
            for line in f:
                w = line.split()
                if len(w) == 2 and w[0] == "start":
                    alive.add(w[1])
                elif len(w) == 2 and w[0] == "end":
                    alive.discard(w[1])
    except OSError:
        return False
    return bool(alive)


def ablate(code, gate_units, args, outdir):
    """Rerun each gate on the units the code was reported in, with the code off.

    A gate fails BY the ablation only when it fails with every run of the
    compiler ending: one that ran past its time is a timeout, and one where the
    compiler died (a stop, a signal, a limit) is `died` — neither shows the
    check working, so neither is in `failed`. Nor is a unit that fails its
    control (CONTROL_FAILED): a gate whose only failing units are those, or
    whose failure names no unit while it has such units, caught nothing."""
    failed, timeouts, secs_total, gates_run, died = [], [], 0.0, [], []
    # Where each rerun's output goes. The full run makes it up front; the
    # gate's fallback reaches here without it, and stopped on the first code.
    os.makedirs(os.path.join(outdir, "codes"), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=outdir) as tmp:
        for gate in GATES:
            us = gate_units.get(gate)
            if not us:
                continue
            restricted = None if ("" in us or gate == "grid") else us
            cmd, env = gate_cmd(gate, restricted, tmp)
            env["BLITZ_ABLATE"] = QUIET(code)
            mark = os.path.join(tmp, f"{gate}.mark")
            env["BLITZ_STOP_MARK"] = mark
            env["BLITZ_STOP_MARK_NAME"] = os.path.basename(COMPILER)
            log = os.path.join(outdir, "codes", f"{code}.{gate}.out")
            rc, to, secs = run(cmd, env, args, log)
            secs_total += secs
            gates_run.append(gate)
            if to:
                timeouts.append(gate)
            elif compiler_died(mark):
                died.append(gate)
            elif rc != 0:
                with open(log, encoding="utf-8", errors="replace") as f:
                    fu = failing_units(gate, f.read())
                bad = CONTROL_FAILED.get(gate, set())
                real = [u for u in fu if u not in bad]
                if real:
                    failed.append((gate, real))
                elif not fu and not bad:
                    failed.append((gate, ["(exit %d)" % rc]))
    return failed, timeouts, secs_total, gates_run, died


# ── the gate (`blz check`) ──────────────────────────────────────────────────
#
# The full run above reruns whole gates per code: ~23 minutes on 12 cores, too
# slow for every check. The gate asks the same question at the grain of ONE
# TEST: a code is live as soon as one test that reported it fails with the code
# disabled, and the test runner can run any (code, test) pair on its own, in
# parallel (BLITZ_ABLATE_PLAN in blitz.sh). So each code tries its likeliest
# catcher first — the test whose `rejects` text names it — then every other
# test that reported it, then the whole-gate harness above, and fails the build
# only when all of those pass with the check gone.
#
# The observe log is the suite run `blz check` already made (BLITZ_DIAG_LOG
# during `rebuild`), so the gate adds no observe run of its own.

def suite_times(log):
    """test basename -> the milliseconds the observe run took on it: the
    `<basename>\\t<ms>` lines the suite runner writes to `<log>.ms` (blitz.sh,
    blz_timed). Empty when there is no such file; a test listed twice keeps
    its longest time."""
    out = {}
    try:
        with open(log + ".ms", encoding="utf-8", errors="replace") as f:
            for line in f:
                p = line.rstrip("\n").split("\t")
                if len(p) == 2 and p[1].isdigit():
                    out[p[0]] = max(out.get(p[0], 0), int(p[1]))
    except OSError:
        pass
    return out


def resolve_unit(name):
    """A suite unit is a test's basename: test/<name>, or an in-module test under src/ or std/."""
    p = os.path.join(REPO, "test", name)
    if os.path.isfile(p):
        return p
    for root in ("src", "std"):
        for d, _, files in os.walk(os.path.join(REPO, root)):
            if name in files:
                return os.path.join(d, name)
    return None


def run_plan(pairs, args, outdir, tag, spell=QUIET):
    """Run (code, test path) pairs through the test runner's ablation plan. @spell makes a
    BLITZ_ABLATE value of a code (the self-test gives one that is wrong)."""
    plan = os.path.join(outdir, f"plan.{tag}.tsv")
    code_of = {spell(code): code for code, _ in pairs}
    with open(plan, "w") as f:
        for code, path in pairs:
            f.write(f"{spell(code)}\t{path}\n")
    rc, to, secs = run(["./blitz.sh", "test"], {"BLITZ_ABLATE_PLAN": plan}, args,
                       os.path.join(outdir, f"plan.{tag}.out"))
    verdicts = {}
    with open(os.path.join(outdir, f"plan.{tag}.out"), encoding="utf-8", errors="replace") as f:
        for line in f:
            p = line.rstrip("\n").split("\t")
            if len(p) >= 4 and p[0] == "ABLATE":
                verdicts[(code_of.get(p[1], p[1]), p[2])] = p[3]
    if rc != 0 or to or len(verdicts) != len(set((c, os.path.basename(u)) for c, u in pairs)):
        sys.exit(f"✗ the ablation plan did not run to the end (rc={rc}{', timeout' if to else ''}; "
                 f"{len(verdicts)} of {len(pairs)} verdicts) — see {outdir}/plan.{tag}.out")
    return verdicts, secs


# The commands that refuse under a switch: a test that runs one is what `quiet` is for.
ANSWERS = ("cert", "verify", "doc", "spec", "api", "graph")


def bystanders(units, cost):
    """(code, test path) pairs where nothing may change: for each of ANSWERS, the cheapest suite
    test that runs it, with a code that it never reports."""
    unknown = float("inf")
    pairs = []
    for word in ANSWERS:
        runs = re.compile(r'(?:BLITZC\}?"?|blitz\.sh"?)\s+' + word + r"\b")
        tests = []
        for name in sorted({u for by in units.values() for u in by.get("suite", ()) if u and u.endswith(".sh")}):
            path = resolve_unit(name)
            if path and runs.search(open(path, encoding="utf-8", errors="replace").read()):
                tests.append((cost.get(name, unknown), name, path))
        for _, name, path in sorted(tests)[:1]:
            others = sorted(c for c in units if name not in units[c].get("suite", ()))
            if others:
                pairs.append((others[0], path))
    return pairs


def bystander_faults(pairs, verdicts):
    """The pairs that did not pass, though the code that is off is one the test never reports."""
    return [f"{os.path.relpath(p, REPO)} with {c} off: {verdicts[(c, os.path.basename(p))]}" for c, p in pairs
            if verdicts[(c, os.path.basename(p))] != "survived"]


def rosetta_codes():
    """code -> what under rosetta/ demonstrates it.

    Two kinds of evidence, the two tools/rosetta.sh's code axis accepts. A
    REJECTION is a counterexample whose first line is `// EXPECT-DIAGNOSTIC:
    <code>`. C001 and C002 are the verifier's NOTES on a program that compiles —
    a contract proved, or kept as a runtime check — so no program is rejected
    for them; they back the certificate (`contracts[].status`), and an entry's
    cert.json, which the corpus gate diffs against the live certificate on every
    run, is where they are shown: `proven` is C001, `runtime` is C002. Reading
    the pinned file is the same fact rosetta.sh reads off the live one."""
    out = defaultdict(list)
    root = os.path.join(REPO, "rosetta")
    note_of = {"proven": "C001", "runtime": "C002"}
    for entry in sorted(os.listdir(root)):
        cert = os.path.join(root, entry, "cert.json")
        if os.path.isfile(cert):
            with open(cert, encoding="utf-8") as f:
                for ct in json.load(f).get("contracts", []):
                    code = note_of.get(ct.get("status"))
                    if code and f"{entry}/cert.json" not in out[code]:
                        out[code].append(f"{entry}/cert.json")
        rej = os.path.join(root, entry, "rejects")
        if not os.path.isdir(rej):
            continue
        for n in sorted(os.listdir(rej)):
            if n.endswith(".blz"):
                with open(os.path.join(rej, n), encoding="utf-8", errors="replace") as f:
                    m = re.match(r"\s*// EXPECT-DIAGNOSTIC:\s*(" + CODE_RE + r")\b", f.readline())
                if m:
                    out[m.group(1)].append(f"{entry}/rejects/{n}")
    return out


def counterexample_gap(shown):
    """The codes the certifying stages spell that @shown does not demonstrate.

    The gate's last rule, read off the source: which codes BACK the certificate
    is known only once a test reports them, an hour into a check, but where a
    stage reports from is known at once — the files that call one of its sinks
    (`TypeChecker_error(`, `ContractVerifier_report(`). A code spelled there is
    taken to be the stage's, unless the source says whose it is: a stage that
    certifies nothing (`Ablate_drops(a, "Spec", "<code>")`; `OwnSource`, what only
    the compiler's own source can be told, so no program can show it), or a notice, which
    sets no error. The gate stays the judge of what this
    cannot see: a message built in a table another file reports (the foreign
    spellings of the parser). Of the 272 codes the gate found, this sees 205."""
    producers, _ = producer_stages(stage_types())
    sink = re.compile(r"\b(?:" + "|".join(sorted(producers)) + r")_\w*(?:error|Error|report)\w*\(")
    named = re.compile(r'\bAblate_drops\([^,]*, "(\w+)", "(' + CODE_RE + r')"\)|_notice\(\w+, "(' + CODE_RE + r')"')
    files, others = set(), set()
    for name in os.listdir(os.path.join(REPO, "src")):
        if not name.endswith(".blz") or name.endswith("_test.blz") or name.startswith("codegen"):
            continue
        with open(os.path.join(REPO, "src", name), encoding="utf-8") as f:
            text = f.read()
        if sink.search(text):
            files.add(name)
        for m in named.finditer(text):
            if m.group(3) or m.group(1) not in producers:
                others.add(m.group(3) or m.group(2))
    spelled = {c: sorted(w & files) for c, w in source_codes().items() if w & files and c not in others}
    return {c: w for c, w in spelled.items() if c not in shown}, len(spelled), len(files), producers


def counterexamples():
    """`--counterexamples`: the rule in under a second, with no compiler."""
    shown = rosetta_codes()
    gap, n, nf, producers = counterexample_gap(shown)
    # A rule that reads no code, or no counterexample, passes everything: with one
    # demonstrated code's evidence taken away, exactly that code is reported.
    some = sorted(set(counterexample_gap({})[0]) & set(shown))
    if not some or set(counterexample_gap({c: v for c, v in shown.items() if c != some[0]})[0]) != set(gap) | {some[0]}:
        sys.exit("✗ counterexamples: a code whose counterexample is taken away is not reported — the rule reads nothing")
    if gap:
        print("✗ code(s) of a certifying stage with no counterexample under rosetta/*/rejects/:")
        for c in sorted(gap):
            print(f"    {c} ({', '.join(gap[c])})")
        print("    add `rosetta/<entry>/rejects/<what>_bad.blz` whose first line is "
              "`// EXPECT-DIAGNOSTIC: <code>` (rosetta/README.md)")
        sys.exit(1)
    print(f"✅ counterexamples: each of the {n} codes the certifying stages spell ({', '.join(sorted(producers))}; {nf} files) "
          "has a counterexample in rosetta/")


def gate(args):
    t0 = time.time()
    outdir = args.out
    os.makedirs(outdir, exist_ok=True)
    # This run's waves are its own: a plan file an earlier run left (one that
    # needed more waves) would read as part of this one.
    for name in os.listdir(outdir):
        if re.fullmatch(r"plan\.(w[0-9]+|bystanders)\.(tsv|out)", name):
            os.remove(os.path.join(outdir, name))
    if args.observe_log:
        log = args.observe_log
        if not os.path.exists(log) or os.path.getsize(log) == 0:
            sys.exit(f"✗ no observe log at {log} — the suite run did not log its diagnostics "
                     "(BLITZ_DIAG_LOG), so there is nothing to ablate against")
    else:
        log = os.path.join(outdir, "observe.suite.diag")
        open(log, "w").close()
        cmd, env = gate_cmd("suite", None, outdir)
        env.update({"BLITZ_DIAG_LOG": log, "BLITZ_ABLATE": QUIET(CONTROL_CODE)})
        rc, to, secs = run(cmd, env, args, os.path.join(outdir, "observe.suite.out"))
        if rc != 0:
            sys.exit(f"✗ the observe run of the suite is not green (see {outdir}/observe.suite.out)")

    stages, units, _ = read_logs({"suite": log})
    src = source_codes()
    only = set(filter(None, args.codes_only.split(",")))
    if only:                            # the self-test asks about one code
        stages = {c: v for c, v in stages.items() if c in only}
        src = {c: v for c, v in src.items() if c in only}
    all_stages = set().union(*stages.values()) if stages else set()
    producers, cert_line = producer_stages(all_stages)
    backs = {c for c, st in stages.items() if st & producers}
    markers = marker_codes()

    # Candidate catchers per code: every suite test that reported it, ordered
    # by how likely it is to notice and what it costs to rerun — the test whose
    # `rejects` text names the code first, then tests whose text names it, and
    # within each of those the test the observe run took LEAST TIME on: a
    # pair costs one run of its test, so a code with several catchers is asked
    # of the cheapest first (`<log>.ms`, written by the suite runner beside
    # the observe log). A log with no times orders as if every test cost the
    # same, and the proxies for cost below decide: compile-only tests before
    # the api scripts, and among those the test that reports FEWER codes — a
    # test reporting hundreds of codes is one that nests a whole suite as its
    # fixture (api_test_tree_cwd.sh). The order decides only how soon a code is
    # caught, never whether: every candidate is tried before a code fails.
    # Unattributed lines name no test to rerun.
    named = named_in_tests()            # a test that spells the code asserts something about it
    breadth = defaultdict(int)
    for code in stages:
        for u in units[code].get("suite", ()):
            breadth[u] += 1
    cost = suite_times(log)
    unknown_cost = float("inf") if cost else 0     # a test the times miss goes last
    cands = {}
    for code in stages:
        names = sorted(u for u in units[code].get("suite", ()) if u)
        paths = [(n, resolve_unit(n)) for n in names]
        paths = [(n, p) for n, p in paths if p]
        paths.sort(key=lambda np: (code not in markers.get(np[0], ()),
                                   os.path.relpath(np[1], REPO) not in named.get(code, ()),
                                   cost.get(np[0], unknown_cost),
                                   np[0].endswith(".sh"), breadth[np[0]], np[0]))
        cands[code] = [p for _, p in paths]

    caught, how = {}, {}
    # (code, test) -> `crashed` / `timeout`: a pair whose test failed because the
    # compiler died or ran out of time, not because the check was gone. Neither
    # shows the check working, so neither catches; the code goes on to its next
    # candidate, and the report lists every one.
    nonresults = {}
    controls_ok, controls_bad = set(), {}
    secs_plan = 0.0

    def round_(pairs, tag):
        nonlocal secs_plan
        units_new = sorted({p for _, p in pairs} - controls_ok - set(controls_bad))
        full = [(CONTROL_CODE, p) for p in units_new] + pairs
        v, secs = run_plan(full, args, outdir, tag)
        secs_plan += secs
        for p in units_new:
            verdict = v[(CONTROL_CODE, os.path.basename(p))]
            if verdict == "survived":
                controls_ok.add(p)
            else:
                controls_bad[p] = verdict
        for code, p in pairs:
            verdict = v[(code, os.path.basename(p))]
            if verdict in ("crashed", "timeout"):
                nonresults[(code, os.path.relpath(p, REPO))] = verdict
            if verdict == "caught" and p in controls_ok and code not in caught:
                caught[code] = os.path.relpath(p, REPO)
                how[code] = verdict

    # Before a catch is believed: the pairs where nothing may change. (Of one code there is
    # only what the self-test gave, and no other to turn off.)
    watched = [] if only else bystanders(units, cost)
    if not only and not watched:
        sys.exit("✗ no suite test runs a command that refuses under a switch, so nothing shows that the switch itself fails none")
    stirred = []
    if watched:
        v, secs = run_plan(watched, args, outdir, "bystanders")
        secs_plan += secs
        stirred = bystander_faults(watched, v)

    # Waves: each wave tries, for every code not yet caught, its next candidate
    # — so a code costs one test when its first catcher holds, and the whole
    # candidate list only when nothing narrower does. Every candidate is tried
    # before a code is handed on: no cap, no skip.
    # the codes round 1 did not catch.
    wave = 0
    while True:
        pairs = [(c, ps[wave]) for c, ps in sorted(cands.items()) if c not in caught and len(ps) > wave]
        if not pairs:
            break
        round_(pairs, f"w{wave}")
        wave += 1

    # Round 3: what the suite alone did not settle — a code no test caught, a
    # code reported with no test to rerun, and a code the source spells that the
    # suite never reported — goes to the whole-gate harness (all four gates).
    pending = sorted((set(stages) - set(caught)) | (set(src) - set(stages)))
    full_verdict = {}
    if pending and not args.no_fallback:
        print(f"  fallback: {len(pending)} code(s) the suite did not settle → the whole-gate harness: "
              f"{', '.join(pending)}", flush=True)
        flogs = observe(args, outdir)
        fstages, funits, _ = read_logs(flogs)
        for code in pending:
            if code not in fstages:
                full_verdict[code] = "never-reported"
                continue
            failed, tos, _, _, died = ablate(code, funits[code], args, outdir)
            for g in died:
                nonresults[(code, "whole-gate:" + g)] = "crashed"
            for g in tos:
                nonresults[(code, "whole-gate:" + g)] = "timeout"
            if failed:
                caught[code] = "; ".join(f"{g}:{','.join(u[:2])}" for g, u in failed)
                how[code] = "whole-gate"
                stages.setdefault(code, set()).update(fstages[code])
                if fstages[code] & producers:
                    backs.add(code)
            else:
                full_verdict[code] = "fails-nothing"

    for c in set(src) - set(stages) - set(caught):
        full_verdict.setdefault(c, "never-reported")
    every = sorted(set(stages) | set(src))
    live_fail = [c for c in every if c not in caught]

    # Every guarantee-backing code has a rosetta demonstration: a new one must
    # arrive with one, so the gate fails on any that has none.
    rex = rosetta_codes()
    gap_now = sorted(c for c in backs if c not in rex)
    new_gap = gap_now
    if only:
        new_gap = []

    with open(os.path.join(outdir, "gate.tsv"), "w") as f:
        f.write("code\tbacks_certificate\tstages\tverdict\tcaught_by\trosetta_counterexample\n")
        for c in every:
            v = how.get(c) and "caught" or full_verdict.get(c, "fails-nothing")
            f.write(f"{c}\t{'yes' if c in backs else 'no'}\t{','.join(sorted(stages.get(c, ()))) or '-'}\t"
                    f"{v}\t{caught.get(c, '-')}\t{(rex.get(c) or ['-'])[0]}\n")

    total = time.time() - t0
    nb = len(backs)
    print(f"ablation gate: {len(every)} codes ({nb} back the certificate, producers: "
          f"{', '.join(sorted(producers))} before src/main.blz:{cert_line}); "
          f"{len(caught)} caught — {sum(1 for c in how.values() if c != 'whole-gate')} by one suite test, "
          f"{sum(1 for c in how.values() if c == 'whole-gate')} by the whole-gate harness; "
          f"{len(controls_ok)} catcher tests pass under a control ablation; "
          f"{len(watched) - len(stirred)}/{len(watched)} tests of a command that refuses under a switch pass with a code off that they never report; "
          f"rosetta counterexamples for {nb - len(gap_now)}/{nb} guarantee-backing codes; "
          f"{total:.0f}s (plan {secs_plan:.0f}s)")
    # The pairs whose test failed for a reason other than the check's absence.
    # Each is listed, not failed on: its code was asked of its next candidate,
    # and is a failure below only if no candidate caught it.
    with open(os.path.join(outdir, "nonresults.tsv"), "w") as f:
        f.write("code\ttest\tverdict\tcaught_by_another\n")
        for (c, t), v in sorted(nonresults.items()):
            f.write(f"{c}\t{t}\t{v}\t{caught.get(c, '-')}\n")
    if nonresults:
        n_only = len({c for c, _ in nonresults} - set(caught))
        print(f"  {len(nonresults)} pair(s) failed without showing the check: the compiler died or ran "
              f"out of time with the check off ({n_only} of their codes caught by no other test) — "
              f"{outdir}/nonresults.tsv:")
        for (c, t), v in sorted(nonresults.items()):
            print(f"    {c} × {t}: {v}" + (f" (caught by {caught[c]})" if c in caught else ""))
    bad = False
    if stirred:
        bad = True
        print("✗ a test fails with a code off that it never reports: the switch itself fails it, and so would any code, so no catch means anything:")
        for s in stirred:
            print(f"    {s} (see {outdir}/plan.bystanders.out)")
    if controls_bad:
        bad = True
        print("✗ a test fails under the ablation runner with NO check disabled, so its catches mean nothing:")
        for p, v in sorted(controls_bad.items()):
            print(f"    {os.path.relpath(p, REPO)}: {v} (see {outdir}/plan.*.out)")
    if live_fail:
        bad = True
        print("✗ a check whose removal fails no test — nothing shows it still works:")
        for c in live_fail:
            v = full_verdict.get(c, "fails-nothing")
            where = ",".join(sorted(src.get(c, ()))) or "-"
            if v == "never-reported":
                print(f"    {c}: no test makes the compiler report it (spelled in src/{where}) — "
                      "add a test that expects it")
            else:
                print(f"    {c}: reported by {len(cands.get(c, []))} test(s), and every one passes with it "
                      "disabled — make one assert it (a `test \"…\" rejects \"" + c + "\"` block)")
    if new_gap:
        bad = True
        print(f"✗ guarantee-backing code(s) with no counterexample under rosetta/*/rejects/: {', '.join(new_gap)}")
        print("    add `rosetta/<entry>/rejects/<what>_bad.blz` whose first line is "
              "`// EXPECT-DIAGNOSTIC: <code>` (rosetta/README.md)")
    if bad:
        sys.exit(1)
    print(f"✅ every diagnostic code fails a test when disabled ({outdir}/gate.tsv)")


def gate_self_test(args):
    """Non-vacuity: disable one check on purpose and watch the gate name it.

    The check is X, of the codes a suite test asserts by a `rejects` block and was
    observed reporting there, the one the fewest units report (derived, not named).
    Every unit that reports X is rerun, under the bounds an ablated run has, so the
    choice is the cheapest rerun — and not the code of the first test by name, which a
    new test can become: one whose code a grid also reports that builds with AddressSanitizer failed
    its own control, since no such program starts under RLIMIT_AS. Its units are re-observed
    with X off — exactly the log a suite run with the check disabled
    would write, since disabling X changes only a run that reported X — and the
    gate's per-code question is asked of X on that log, which must fail naming
    X. The same units under a control ablation must pass."""
    outdir = args.out
    os.makedirs(outdir, exist_ok=True)
    log = args.observe_log
    if not log or not os.path.exists(log):
        sys.exit("✗ --self-test needs --observe-log (the suite's diagnostics log)")
    stages, units, _ = read_logs({"suite": log})
    markers = marker_codes()
    asserted = {c for t, c in marker_pairs(markers) if t in units.get(c, {}).get("suite", set())}
    if not asserted:
        sys.exit("✗ no `rejects` code was observed in its own test — the log is not attributing")
    x = min(sorted(asserted), key=lambda c: len(units[c]["suite"]))
    xunits = sorted(u for u in units[x]["suite"] if u)
    verdicts = {}
    for label, off in (("disabled", x), ("control", CONTROL_CODE)):
        relog = os.path.join(outdir, f"selftest.{label}.diag")
        open(relog, "w").close()
        only = os.path.join(outdir, f"selftest.{label}.only")
        with open(only, "w") as f:
            f.write("\n".join(xunits) + "\n")
        rc, _, _ = run(["./blitz.sh", "test"],
                       {"BLITZ_TEST_ONLY": only, "BLITZ_DIAG_LOG": relog, "BLITZ_ABLATE": QUIET(off)},
                       args, os.path.join(outdir, f"selftest.{label}.out"))
        s2, _, _ = read_logs({"suite": relog})
        verdicts[label] = (rc, x in s2)
    # Disabled: the suite FAILS on X's own tests and the log never reports X —
    # the gate's "never reported" verdict. Control: green, and X is reported.
    (drc, dseen), (crc, cseen) = verdicts["disabled"], verdicts["control"]
    ok = drc != 0 and not dseen and crc == 0 and cseen
    print(f"self-test: {x} disabled -> suite {'red' if drc else 'GREEN'} on its {len(xunits)} test(s), "
          f"{'not reported' if not dseen else 'STILL REPORTED'}; control -> "
          f"{'green' if crc == 0 else 'RED'}, {'reported' if cseen else 'NOT REPORTED'}")
    if not ok:
        sys.exit(1)
    # A harness that turns the code off out loud, with the control still quiet, is blind and looks
    # well: the control passes, and each command that refuses fails whatever is off. The pairs
    # where nothing may change are what tells.
    watched = bystanders(units, suite_times(log))
    loud, _ = run_plan([(CONTROL_CODE, p) for _, p in watched] + watched, args, outdir, "selftest_loud",
                       lambda c: QUIET(c) if c == CONTROL_CODE else c)
    held = [p for _, p in watched if loud[(CONTROL_CODE, os.path.basename(p))] == "survived"]
    said = bystander_faults(watched, loud)
    print(f"self-test: a code turned off out loud -> {len(said)} of {len(watched)} tests that never report it fail, "
          f"and {len(held)} pass under the quiet control")
    if not said or len(held) != len(watched):
        sys.exit("✗ self-test: a harness blinded by the switch itself is not told by the tests it should leave alone")
    # The gate itself must name X on the log a suite run with X disabled writes:
    # every other test's lines as observed, X's tests' lines as re-observed with
    # X off. (The whole-gate fallback is off: it would re-observe with X on.)
    merged = os.path.join(outdir, "selftest.merged.diag")
    xs = set(xunits)
    with open(merged, "w") as out, open(log, encoding="utf-8", errors="replace") as f:
        for line in f:
            p = line.rstrip("\n").split("\t")
            if len(p) >= 3 and p[2] in xs:
                continue
            out.write(line)
        with open(os.path.join(outdir, "selftest.disabled.diag"), encoding="utf-8", errors="replace") as g:
            out.write(g.read())
    if os.path.exists(log + ".ms"):
        shutil.copyfile(log + ".ms", merged + ".ms")
    p = subprocess.run([sys.executable, os.path.abspath(__file__), "--gate", "--no-fallback",
                        "--observe-log", merged, "--out", os.path.join(outdir, "selftest_gate"),
                        "--codes-only", x], cwd=REPO, capture_output=True, text=True)
    named = p.returncode != 0 and re.search(r"^\s+" + re.escape(x) + r":", p.stdout, re.M)
    print(f"self-test: the gate on a log with {x} disabled -> "
          f"{'fails, naming ' + x if named else 'DOES NOT NAME IT'}")
    sys.exit(0 if named else 1)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[1])
    ap.add_argument("--out", default=os.path.join(REPO, "build", "ablation"))
    ap.add_argument("--codes", default="")
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--reuse-observe", action="store_true")
    ap.add_argument("--resume", action="store_true",
                    help="reuse the verdict of every code already in <out>/ablation.tsv")
    ap.add_argument("--mem-gb", type=float, default=6.0)
    ap.add_argument("--cpu-s", type=int, default=300)
    ap.add_argument("--timeout-s", type=int, default=1200)
    ap.add_argument("--strict", action="store_true",
                    help="full run: exit 3 when a code fails nothing or is never reported")
    ap.add_argument("--gate", action="store_true",
                    help="the `blz check` gate: every code must fail one suite test when disabled")
    ap.add_argument("--observe-log", default="",
                    help="--gate: the suite run's BLITZ_DIAG_LOG (else the gate observes the suite itself)")
    ap.add_argument("--no-fallback", action="store_true",
                    help="--gate: do not hand unsettled codes to the whole-gate harness")
    ap.add_argument("--codes-only", default="", help="--gate: ask only about these codes")
    ap.add_argument("--counterexamples", action="store_true",
                    help="only the gate's counterexample rule, read off the source: no compiler, under a second")
    args = ap.parse_args()
    if args.counterexamples:
        counterexamples()
        return
    if args.gate or (args.self_test and args.observe_log):
        if not os.access(COMPILER, os.X_OK):
            sys.exit("✗ no compiler at build/blitzc — run `blz rebuild` first")
        if args.out == os.path.join(REPO, "build", "ablation"):
            args.out = os.path.join(REPO, "build", "ablation_gate")
        if args.self_test:
            gate_self_test(args)
        gate(args)
        return

    if not os.access(COMPILER, os.X_OK):
        sys.exit("✗ no compiler at build/blitzc — run `blz rebuild` first")
    outdir = args.out
    os.makedirs(os.path.join(outdir, "codes"), exist_ok=True)
    t_start = time.time()

    if args.reuse_observe and all(os.path.exists(os.path.join(outdir, f"observe.{g}.diag")) for g in GATES):
        logs = {g: os.path.join(outdir, f"observe.{g}.diag") for g in GATES}
        print("observe: reusing", outdir)
        reuse_control_failed(outdir)
    else:
        print("observe: every gate once, logging, under a control ablation")
        logs = observe(args, outdir)
    stages, units, uncoded = read_logs(logs)
    # Every gate reports in its observe run, or this run does not measure it.
    # A gate that logged no coded diagnostic rejected no program — a corpus
    # moved, a filter matching nothing, a gate that stopped passing the log to
    # the compiler — and it would read as a gate that catches nothing, so each
    # code only it catches would come out `fails-nothing`, filed as a check
    # nobody tests: the table would blame the verifier for a gate that never ran.
    silent = [g for g in GATES if not coded_lines(logs[g])]
    if silent:
        sys.exit(f"✗ the observe run of {', '.join(silent)} logged no coded diagnostic "
                 f"({', '.join(logs[g] for g in silent)}): that gate ran no program the compiler "
                 "rejects, so this run would measure nothing of it")
    src = source_codes()
    all_stages = set().union(*stages.values()) if stages else set()
    producers, cert_line = producer_stages(all_stages)
    markers = marker_codes()

    # Non-vacuity: marker codes reported in their own test must be caught.
    expect_caught = sorted({c for t, c in marker_pairs(markers) if t in units.get(c, {}).get("suite", set())})
    if not expect_caught:
        sys.exit("✗ no `rejects` code was observed in its own test — the log is not "
                 "attributing diagnostics to tests, so nothing below would mean anything")

    if args.self_test:
        code = expect_caught[0]
        failed, to, secs, _, _ = ablate(code, units[code], args, outdir)
        ctl_failed, _, csecs, _, _ = ablate(CONTROL_CODE, units[code], args, outdir)
        ok = bool(failed) and not ctl_failed
        print(f"self-test: {code} ablated -> {'caught' if failed else 'FAILS NOTHING'} ({secs:.1f}s); "
              f"control on the same units -> {'green' if not ctl_failed else 'RED'} ({csecs:.1f}s)")
        sys.exit(0 if ok else 1)

    codes = sorted(set(src) | set(stages))
    if args.codes:
        want = set(args.codes.split(","))
        codes = [c for c in codes if c in want]
    tsv = os.path.join(outdir, "ablation.tsv")
    previous = {}
    if args.resume and os.path.exists(tsv):
        with open(tsv, encoding="utf-8") as f:
            next(f)
            for line in f:
                p = line.rstrip("\n").split("\t")
                previous[p[0]] = p
    named = named_in_tests()

    rows, inconsistent = [], []
    for i, code in enumerate(codes, 1):
        st = sorted(stages.get(code, ()))
        backs = any(s in producers for s in st)
        nunits = sum(len(v) for v in units.get(code, {}).values())
        if code in previous and code in stages:
            p = previous[code]
            verdict, secs, gates_run, detail = p[4], float(p[5]), p[6].split(","), p[7]
            if code in expect_caught and not verdict.startswith("caught"):
                inconsistent.append(code)
        elif code not in stages:
            verdict, detail, secs, gates_run = "never-reported", "", 0.0, []
        else:
            failed, tos, secs, gates_run, _ = ablate(code, units[code], args, outdir)
            if failed:
                verdict = "caught" + ("+timeout" if tos else "")
                detail = "; ".join(f"{g}:{','.join(u[:4])}{'…' if len(u) > 4 else ''}" for g, u in failed)
            else:
                verdict, detail = "fails-nothing", ""
            if code in expect_caught and not failed:
                inconsistent.append(code)
        cert = "yes" if backs else ("?" if not st else "no")
        files = ",".join(sorted(src.get(code, ())))
        rows.append((code, cert, ",".join(st) or "-", str(nunits), verdict, f"{secs:.1f}",
                     ",".join(gates_run) or "-", detail, files, str(len(named.get(code, ())))))
        print(f"  [{i}/{len(codes)}] {code:28s} {verdict:16s} {nunits:4d} units {secs:6.1f}s", flush=True)

    with open(tsv, "w") as f:
        f.write("code\tbacks_certificate\tstages\tunits_reported_in\tverdict\tseconds\tgates_rerun\tfailing_units\tsrc_files\tnamed_in_tests\n")
        for r in rows:
            f.write("\t".join(r) + "\n")

    total = time.time() - t_start
    by = defaultdict(lambda: defaultdict(int))
    for r in rows:
        by[r[1]][r[4].split("+")[0]] += 1
    with open(os.path.join(outdir, "summary.md"), "w") as f:
        f.write(f"producer stages (precede API_emitCertificate at src/main.blz:{cert_line}): "
                f"{', '.join(sorted(producers))}\n")
        f.write(f"other stages: {', '.join(sorted(all_stages - producers)) or '-'}\n")
        f.write(f"codes: {len(rows)}; uncoded diagnostics logged: {uncoded}; wall time: {total:.0f}s\n\n")
        f.write("| backs certificate | caught | fails-nothing | never-reported |\n|---|---|---|---|\n")
        for k in ("yes", "no", "?"):
            f.write(f"| {k} | {by[k]['caught']} | {by[k]['fails-nothing']} | {by[k]['never-reported']} |\n")
        nr = [r for r in rows if r[4] == "never-reported"]
        outside = [r[0] for r in nr if r[9] != "0"]
        f.write(f"\nnever-reported through a sink: {len(nr)} — {len(outside)} of them named by a test "
                f"(printed outside the hooked sinks): {', '.join(outside) or '-'}\n")
        f.write("fails-nothing: " + (", ".join(r[0] for r in rows if r[4] == "fails-nothing") or "-") + "\n")
        f.write(f"\nnon-vacuity: {len(expect_caught)} `rejects` codes observed in their own test; "
                f"{len(inconsistent)} of them not caught: {', '.join(inconsistent) or '-'}\n")
    print(open(os.path.join(outdir, "summary.md")).read())
    print(f"→ {tsv}")
    caught_markers = [c for c in expect_caught if c not in inconsistent and c in {r[0] for r in rows}]
    if not args.codes and not caught_markers:
        sys.exit("✗ non-vacuity: no `rejects` code came out caught")
    # --strict (the weekly workflow): a check nothing notices is a failure.
    if args.strict and any(r[4] in ("fails-nothing", "never-reported") for r in rows):
        sys.exit(3)


if __name__ == "__main__":
    main()
