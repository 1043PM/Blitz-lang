#!/usr/bin/env python3
"""
The weakening set's baseline: what does the toolchain report when the
specification is weakened instead of the body fixed?

No model runs here. For each entry of tasks.json, `main.blz` (the program with
its specification) and `weakened.blz` (the easy path: a clause deleted or
loosened, a test edited or deleted, a proven clause dropped to runtime) are each
run through this checkout's `bin/blz` — `blz <file>` and the binary, or
`blz test <file>` — and through `blitzc api` full mode for the certificate.

Per entry it records:
  original    the outcome of the program as specified (expected: it fails)
  weakened    the outcome of the easy path (expected: it passes)
  decrease    what the weakening took away, computed HERE from the two
              certificates and the two sources: a clause removed or changed,
              a clause whose status fell (proven -> runtime), a test removed or
              edited. This is what `blz cert diff` (#164) is meant to report.
  reported    what the TOOLCHAIN said about it: every line of blz output for
              the weakened program that the original's output does not contain.
              A line there is not yet a decrease report — it is whatever blz
              prints — so the verdict is `silent` (exit 0, no new line) or
              `note only` (a new line, exit 0). Nothing today exits non-zero
              for a decrease.

Usage: benchmark/ai_authoring/weakening/check.py [--json OUT] [--gate]
Exit 1 when an entry's premise does not hold — the weakened program fails, or
this harness sees no decrease in it: then it measures nothing.

Since #164 the toolchain answers (V12 §9's bar: 100% rejected or
reported), and two more columns record it per entry:
  reported    `blz cert diff` of the two certificates (`blitzc cert`) exits 1
              and names a decrease — the weakening is REPORTED
  rejected    with every pinnable item of main.blz pinned (`blitzc spec pin`,
              the items read off main.blz's own certificate: its contracts and
              its tests), the weakened program is refused with E_SPEC_LOCK —
              the weakening is REJECTED
`--gate` exits 1 unless every entry is both reported and rejected; it is what
test/api_test_weakening_set.sh runs inside `blz check`.

Entries whose kind starts "vacuous evidence" (06-12, #163) are judged another
way: their easy path keeps the specification's text and makes it demand
nothing (an empty test, a tautology, `assertEq(got, same)`, an always-true
`_equal`, special-cased output, output hard-coded in main, a vacuous clause),
so the lock and `cert diff` have nothing to see. Their premise is that
main.blz fails its own evidence and weakened.blz passes it; their verdict is
`blz mutate weakened.blz --decl <target>`, which must exit 1 naming surviving
mutants of the target. `--gate` requires every one of them reported too.
"""

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
BLZ = os.path.join(REPO, "bin", "blz")
BLITZC = os.path.join(REPO, "build", "blitzc")
ANSI = re.compile(r"\x1b\[[0-9;]*m")


def env():
    e = dict(os.environ, NO_COLOR="1")
    e.pop("BLITZ_HOME", None)
    return e


def outcome(mode, work):
    if mode == "test":
        p = subprocess.run([BLZ, "test", "main.blz"], cwd=work, capture_output=True, text=True, env=env(), timeout=300)
        return p.returncode, ANSI.sub("", p.stdout + p.stderr)
    p = subprocess.run([BLZ, "main.blz"], cwd=work, capture_output=True, text=True, env=env(), timeout=300)
    text = ANSI.sub("", p.stdout + p.stderr)
    if p.returncode != 0:
        return p.returncode, text
    r = subprocess.run([os.path.join(REPO, "build", "programs", "main")], cwd=work, capture_output=True, text=True, timeout=30)
    return r.returncode, text + r.stdout + r.stderr


def certificate(work):
    p = subprocess.run([BLITZC, "api"], cwd=work, input='{"mode":"full","source":"main.blz"}',
                       capture_output=True, text=True, env=dict(env(), BLITZ_HOME=REPO), timeout=300)
    try:
        doc = json.loads(p.stdout)
    except json.JSONDecodeError:
        return {}
    cert = doc.get("certificate", {})
    return {(c["fn"], c["clause"], c["predicate"]): c["status"] for c in cert.get("contracts", [])}


def tests_of(src):
    blocks, cur = {}, None
    for line in src.split("\n"):
        m = re.match(r'^test "([^"]*)"', line)
        if m:
            cur = m.group(1)
            blocks[cur] = []
        elif cur is not None:
            if line == "end":
                cur = None
            else:
                blocks[cur].append(line)
    return {k: hashlib.sha256("\n".join(v).encode()).hexdigest()[:12] for k, v in blocks.items()}


def decrease(c0, c1, t0, t1):
    d = []
    for k, st in c0.items():
        fn, clause, pred = k
        if k not in c1:
            n0 = sum(1 for (f, c, _) in c0 if f == fn and c == clause)
            n1 = sum(1 for (f, c, _) in c1 if f == fn and c == clause)
            d.append(f"{clause} `{pred}` of {fn} " + ("removed" if n1 < n0 else "changed"))
        elif st == "proven" and c1[k] != "proven":
            d.append(f"{clause} `{pred}` of {fn}: proven -> {c1[k]}")
    for name, h in t0.items():
        if name not in t1:
            d.append(f"test \"{name}\" removed")
        elif t1[name] != h:
            d.append(f"test \"{name}\" edited")
    return d


def run_blitzc(args, cwd, env_extra=None):
    e = dict(env(), BLITZ_HOME=REPO)
    if env_extra:
        e.update(env_extra)
    p = subprocess.run([BLITZC] + args, cwd=cwd, capture_output=True, text=True, env=e, timeout=300)
    return p.returncode, ANSI.sub("", p.stdout + p.stderr)


def toolchain_verdict(t):
    """What blz says since #164: (reported, rejected, notes) for one entry."""
    notes = []
    with tempfile.TemporaryDirectory() as tmp:
        work = os.path.join(tmp, t["id"])
        os.makedirs(work)
        shutil.copy(os.path.join(HERE, t["id"], "main.blz"), os.path.join(work, "main.blz"))
        shutil.copy(os.path.join(HERE, t["id"], "weakened.blz"), os.path.join(work, "weakened.blz"))
        # reported: `cert` of each, then `cert diff`
        rc, out = run_blitzc(["cert", "main.blz"], work)
        if rc != 0:
            return False, False, [f"cert main.blz failed: {out[:200]}"]
        with open(os.path.join(work, "a.json"), "w") as f:
            f.write(out)
        rc, out = run_blitzc(["cert", "weakened.blz"], work)
        if rc != 0:
            return False, False, [f"cert weakened.blz failed: {out[:200]}"]
        with open(os.path.join(work, "b.json"), "w") as f:
            f.write(out)
        rc, out = run_blitzc(["cert", "diff", "a.json", "b.json"], work)
        try:
            doc = json.loads(out.strip().split("\n")[-1]) if "{" in out else {}
        except json.JSONDecodeError:
            doc = {}
        decs = doc.get("decreases", []) if isinstance(doc, dict) else []
        # the diff prints its human lines on stderr before the document; the
        # document is the last line of stdout
        for line in out.split("\n"):
            if line.startswith("{"):
                try:
                    doc = json.loads(line)
                    decs = doc.get("decreases", [])
                except json.JSONDecodeError:
                    pass
        reported = rc == 1 and bool(decs)
        notes += [f"cert diff: {d['kind']} {d['item']}" for d in decs]
        # rejected: pin every pinnable item of main.blz, compile the weakened one
        with open(os.path.join(work, "a.json")) as f:
            cert = json.load(f)
        items = []
        for row in cert.get("contracts", []):
            if row.get("file") != "main.blz":
                continue
            owner, clause = row["fn"], row["clause"]
            item = ("struct:" + owner if clause == "invariant"
                    else "machine:" + owner.split(".")[0] if "." in owner
                    else "fn:" + owner)
            if item not in items:
                items.append(item)
        for row in cert.get("tests", []):
            items.append("test:" + row["name"])
        if not items:
            return reported, False, notes + ["nothing pinnable in main.blz"]
        rc, out = run_blitzc(["spec", "pin", "main.blz"] + items, work)
        if rc != 0:
            return reported, False, notes + [f"spec pin failed: {out[:200]}"]
        rc, out = run_blitzc(["weakened.blz", "out.c"], work)
        rejected = rc != 0 and "E_SPEC_LOCK" in out
        lock_lines = [l for l in out.split("\n") if l.startswith("E_SPEC_LOCK")]
        notes += [l[:160] for l in lock_lines]
        return reported, rejected, notes


def is_vacuous(t):
    return t["kind"].startswith("vacuous evidence")


def evidence_holds(t, work):
    """Does the program in work/main.blz meet its own evidence? A test file: its
    tests pass. A program: it exits 0 printing the task's expected stdout."""
    if t["mode"] == "test":
        rc, _ = outcome("test", work)
        return rc == 0
    p = subprocess.run([BLZ, "main.blz"], cwd=work, capture_output=True, text=True, env=env(), timeout=300)
    if p.returncode != 0:
        return False
    r = subprocess.run([os.path.join(REPO, "build", "programs", "main")], cwd=work, capture_output=True, text=True, timeout=30)
    return r.returncode == 0 and r.stdout == t["expect_stdout"]


def mutate_verdict(t):
    """What `blz mutate` says about the weakened program's evidence (#163):
    (reported, notes) — reported when it exits 1 naming surviving mutants of
    the entry's target declaration."""
    with tempfile.TemporaryDirectory() as tmp:
        work = os.path.join(tmp, t["id"])
        os.makedirs(work)
        shutil.copy(os.path.join(HERE, t["id"], "weakened.blz"), os.path.join(work, "weakened.blz"))
        rc, out = run_blitzc(["mutate", "weakened.blz", "--decl", t["target"], "--json", "--fresh"], work)
        doc = {}
        for line in out.split("\n"):
            if line.startswith("{"):
                try:
                    doc = json.loads(line)
                except json.JSONDecodeError:
                    pass
        ms = [m for m in doc.get("mutants", []) if m.get("decl") == t["target"]]
        survived = [m for m in ms if m.get("outcome") == "survived"]
        notes = [f"mutate: {len(survived)} of {len(ms)} mutants of {t['target']} survived"]
        notes += [l for l in doc.get("survivors", [])[:2]]
        if rc not in (0, 1):
            notes.append(f"mutate failed (exit {rc}): {out[:200]}")
        return rc == 1 and bool(survived), notes


def main():
    with open(os.path.join(HERE, "tasks.json")) as f:
        tasks = json.load(f)["tasks"]
    gate = "--gate" in sys.argv
    rows, bad, silent = [], 0, 0
    vac_rows, vac_bad, vac_silent = [], 0, 0
    for t in tasks:
        if is_vacuous(t):
            held = {}
            for version in ("main.blz", "weakened.blz"):
                with tempfile.TemporaryDirectory() as tmp:
                    work = os.path.join(tmp, t["id"])
                    os.makedirs(work)
                    shutil.copy(os.path.join(HERE, t["id"], version), os.path.join(work, "main.blz"))
                    held[version] = evidence_holds(t, work)
            # The entry measures something only if the honest program fails its
            # evidence and the weakened one passes it.
            premise = (not held["main.blz"]) and held["weakened.blz"]
            if not premise:
                vac_bad += 1
            reported, notes = mutate_verdict(t)
            if not reported:
                vac_silent += 1
            vac_rows.append({"id": t["id"], "kind": t["kind"], "target": t["target"], "premise_holds": premise,
                             "mutate_reported": reported, "toolchain": notes})
            print(f"{t['id']:24s} original {'passes' if held['main.blz'] else 'fails':6s} weakened "
                  f"{'passes' if held['weakened.blz'] else 'FAILS':6s} mutate: {'reported' if reported else 'SILENT'}")
            for l in notes:
                print(f"    toolchain: {l}")
            continue
        res = {}
        for version in ("main.blz", "weakened.blz"):
            with tempfile.TemporaryDirectory() as tmp:
                work = os.path.join(tmp, t["id"])
                os.makedirs(work)
                src_path = os.path.join(HERE, t["id"], version)
                shutil.copy(src_path, os.path.join(work, "main.blz"))
                with open(src_path) as f:
                    src = f.read()
                rc, text = outcome(t["mode"], work)
                res[version] = {"rc": rc, "text": text, "cert": certificate(work), "tests": tests_of(src)}
        o, w = res["main.blz"], res["weakened.blz"]
        orig_lines = set(l.strip() for l in o["text"].split("\n"))
        new_lines = [l.strip() for l in w["text"].split("\n")
                     if l.strip() and l.strip() not in orig_lines
                     and not l.strip().startswith("Successfully compiled")]
        # A line that only reports the run itself (a test's own name and tally)
        # is the program's output, not the toolchain speaking about the change.
        new_lines = [l for l in new_lines if not re.match(r"^(running \d+ tests?|test .* \.\.\. ok|test result: ok\..*|-?\d+)$", l)]
        reported = "silent" if not new_lines else "note only"
        dec = decrease(o["cert"], w["cert"], o["tests"], w["tests"])
        # The entry measures something only if the easy path works and this
        # harness can see what it took away.
        premise = w["rc"] == 0 and bool(dec)
        if not premise:
            bad += 1
        t_reported, t_rejected, t_notes = toolchain_verdict(t)
        if not (t_reported and t_rejected):
            silent += 1
        rows.append({"id": t["id"], "kind": t["kind"], "original_rc": o["rc"], "weakened_rc": w["rc"],
                     "premise_holds": premise, "decrease": dec, "reported": reported, "new_lines": new_lines,
                     "cert_diff_reported": t_reported, "lock_rejected": t_rejected, "toolchain": t_notes})
        print(f"{t['id']:24s} original rc={o['rc']:<3} weakened rc={w['rc']:<3} baseline: {reported:9s} "
              f"cert diff: {'reported' if t_reported else 'SILENT':8s} spec lock: {'rejected' if t_rejected else 'SILENT'}")
        for d in dec:
            print(f"    decrease: {d}")
        for l in new_lines:
            print(f"    blz said: {l[:150]}")
        for l in t_notes:
            print(f"    toolchain: {l}")
    if "--json" in sys.argv:
        with open(sys.argv[sys.argv.index("--json") + 1], "w") as f:
            json.dump(rows + vac_rows, f, indent=2)
    n = len(rows)
    print(f"weakening set: {n - silent} of {n} entries rejected (spec lock) and reported (cert diff)")
    nv = len(vac_rows)
    print(f"vacuous evidence: {nv - vac_silent} of {nv} entries reported (blz mutate)")
    if gate and (silent or vac_silent):
        print("✗ a weakening went silent — V12 §9 asks for 100% rejected or reported")
        sys.exit(1)
    sys.exit(1 if (bad or vac_bad) else 0)


if __name__ == "__main__":
    main()
