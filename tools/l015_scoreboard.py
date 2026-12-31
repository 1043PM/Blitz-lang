#!/usr/bin/env python3
"""
THE LIFETIME CHECKER'S SCOREBOARD — one table, per compiler, of the two
yardsticks the plan of #902 measures it on, what it costs, and how big it is.

WHY. L015 and its family are judged on two yardsticks that are never mixed
(#902, principle 1). SOUNDNESS: adversarial programs, each verdict by execution;
the target is zero accepted use-after-frees. USABILITY: programs written
WITHOUT the checker in the loop; the target is no rejection without a named,
honest, one-step rewrite. Each yardstick has its own instruments — the grid,
the fuzzers, the soundness manifest, the usability set — and a change to the
checker moves some of them and not others. This prints all of them for one
compiler binary, or for several side by side, so a change is read on all rows
at once and never on the one row it was made for.

THE ROWS.
  soundness   accepted use-after-frees on: tools/l015_grid.py (cells derived
              UNSAFE that compile); tools/l015_carry_fuzz.py and
              tools/l015_alias_fuzz.py (accepted programs that read freed
              memory on some input); the soundness manifest
              (tools/l015_soundness.known, its `accepts` programs, each built
              ablated under ASan to confirm it reads freed memory); and the
              usability set's `read_freed` programs (written by a model,
              confirmed to read freed memory on a test).
  usability   the usability set's `kept` programs (typecheck, pass their hidden
              tests and run clean under ASan with the lifetime family off) that
              this compiler rejects, split by the class each (program, code)
              carries in the set's classifications.tsv: a latent true positive,
              a false positive with a one-step honest rewrite, a one-step tax,
              or more than one step. A rejection with no class is UNCLASSIFIED,
              and the command exits 1. So it does where a program of the set is
              refused with the lifetime family off too: it is behind the language,
              it is no rejection of the checker's, and it is named (#1852).
  changed     with two configs or more, what each does to the usability set
              beside the first, by program: one that the first accepts and this
              one refuses, with its codes and its first message, and the other
              way about. A pull request that accepts or refuses more says with it
              what it does to the programs that people wrote:
                tools/l015_scoreboard.py --only set --set DIR \
                    --config master:<tree>/build/blitzc:src=<tree> \
                    --config this:build/blitzc
  synthetic   the grid's safe cells this compiler rejects (reported, not a
              target), split into those tools/l015_scoreboard.rules tags as
              expected by a rule, those tools/l015_grid.known lists for an open
              issue, and the rest (unexplained: a defect of the transfer rules).
  cost        the self-compile of a source tree (default: this checkout's) with
              the compiler rebuilt from its C: wall, peak RSS and minor faults of
              the whole compile and of the lifetime pass alone, measured as
              .github/scripts/bench.py measures (fork, wait4, THP off), best of
              --runs; and the pass's share of the calls of the compile, counted as
              tools/work_budget.sh counts them, each function attributed to the
              source file its `#line` names.
  size        the checker's lines: src/lifetime_checker.blz, src/lc*.blz, the
              lowered form it judges (src/vir*.blz) and src/arena_hint.blz of the
              source tree (#902's definition).

A ROW NEVER PRINTS A NUMBER IT DID NOT MEASURE. An instrument that is absent
(the usability set when --set is not given, the cost without the compiler's C,
a tool this checkout does not have) prints why in words.

Usage:
  tools/l015_scoreboard.py [--config NAME:BLITZC[:K=V,...]]... [--set DIR] [--only ROWS]

A config's K=V list sets environment switches when K is upper case
(BLITZ_ABLATE=L015) and options when it is lower case: c=<the C the
binary was linked from> (default: output.c beside the binary), src=<its source
tree: the std/ and lib/ the set is compiled with, and what the cost rows compile>
(default: this checkout).
With no --config the one config is `V0:build/blitzc`.
"""

import argparse
import concurrent.futures
import fnmatch
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "tools"))

RULES = os.path.join(REPO, "tools", "l015_scoreboard.rules")
GRID_KNOWN = os.path.join(REPO, "tools", "l015_grid.known")
SOUNDNESS_KNOWN = os.path.join(REPO, "tools", "l015_soundness.known")
# The checker, as #902 counts it.
CHECKER_FILES = ("src/lifetime_checker.blz", "src/lc*.blz", "src/vir*.blz", "src/arena_hint.blz")
# The pass's entry: what main calls to run the lifetime checker.
# What judges stale memory: the lifetime model, and in a compiler from before #902 the walk it replaced. The local rules
# beside the model are not in it.
PASS_ENTRIES = ("LcTold_judge", "LifetimeChecker_check")
CLASSES = ("tp", "honest", "tax", "multi")
CLASS_TEXT = {"tp": "latent true positive", "honest": "one step, honest", "tax": "one step, a tax",
              "multi": "more than one step"}
ABLATE = "L015,L018,L021,L001,L001-C,L004,L019,L020"
CODE_RE = re.compile(r"^(?:[A-Za-z ]*Error at [^:]*:\d+: )?([A-Z][A-Z0-9_]*(?:-[A-Z]+)?):", re.M)
# The switches a compiler reads, set only where a config names them: this
# tree's, and those of the compilers #903 measured (BLITZ_LIFETIME_WHOLE, removed
# by #924, and the knobs of agent/p0-rewrite-bill).
SWITCHES = ("BLITZ_ABLATE", "BLITZ_DIAG_LOG", "BLITZ_LIFETIME_WHOLE", "BLITZ_P0_KNOBS")


class Config:
    def __init__(self, spec):
        parts = spec.split(":", 2)
        if len(parts) < 2:
            raise SystemExit(f"--config {spec}: expected NAME:BLITZC[:K=V,...]")
        self.name = parts[0]
        self.blitzc = os.path.abspath(os.path.expanduser(parts[1]))
        self.env, self.opts = {}, {}
        for kv in (parts[2].split(",") if len(parts) > 2 and parts[2] else []):
            k, _, v = kv.partition("=")
            (self.env if k.isupper() else self.opts)[k] = os.path.expanduser(v)
        if not os.access(self.blitzc, os.X_OK):
            raise SystemExit(f"--config {spec}: {self.blitzc} is not an executable")
        c = self.opts.get("c") or os.path.join(os.path.dirname(self.blitzc), "output.c")
        self.c = os.path.abspath(c) if os.path.exists(c) else None
        self.src = os.path.abspath(self.opts.get("src") or REPO)

    def environ(self, **extra):
        e = {k: v for k, v in os.environ.items() if k not in SWITCHES}
        e.update(self.env)
        e.update(extra)
        return e


def codes_of(text):
    return sorted(set(CODE_RE.findall(text)))


def compile_one(cfg, src, work, ablate=False):
    """The compiler's verdict on one program: (accepted, codes, text)."""
    os.makedirs(work, exist_ok=True)
    env = cfg.environ(BLITZ_HOME=cfg.src)
    if ablate:
        env["BLITZ_ABLATE"] = ABLATE
    out_c = os.path.join(work, "out.c")
    try:
        p = subprocess.run([cfg.blitzc, "run", os.path.abspath(src), out_c], cwd=work, env=env,
                           capture_output=True, text=True, errors="replace", timeout=300)
    except subprocess.TimeoutExpired:
        return None, [], "the compiler timed out"
    text = p.stdout + p.stderr
    return p.returncode == 0, codes_of(text), text


def jobs_default():
    import l015_grid
    return l015_grid.fanout_jobs()


# ── soundness and synthetic: the grid and the fuzzers ────────────────────────

def run_tool(cfg, argv, work, timeout=3600):
    env = cfg.environ(BLITZ_L015_COMPILER=cfg.blitzc)
    p = subprocess.run([sys.executable] + argv, cwd=REPO, env=env, capture_output=True, text=True,
                       timeout=timeout)
    return p.returncode, p.stdout + p.stderr


def load_rules():
    rules = []
    if os.path.exists(RULES):
        for ln in open(RULES):
            ln = ln.rstrip("\n")
            if not ln.strip() or ln.startswith("#"):
                continue
            pat, rule = ln.split()[:2]
            rules.append((pat, rule))
    return rules


def load_grid_known():
    known = {}
    for ln in open(GRID_KNOWN):
        ln = ln.split("#", 1)[0].strip() if not ln.lstrip().startswith("#") else ""
        if ln:
            f = ln.split()
            known[f[0]] = f[1]
    return known


def grid_rows(cfg, work, jobs):
    tsv = os.path.join(work, "grid.tsv")
    rc, out = run_tool(cfg, ["tools/l015_grid.py", "--jobs", str(jobs), "--tsv", tsv], work)
    if not os.path.exists(tsv):
        return {"error": "l015_grid.py wrote no table: " + out.strip()[-300:]}
    rows = []
    with open(tsv) as fh:
        head = fh.readline().rstrip("\n").split("\t")
        for ln in fh:
            rows.append(dict(zip(head, ln.rstrip("\n").split("\t"))))
    problems = [r for r in rows if r["problem"]]
    fn = [r["cell"] for r in rows if not r["problem"] and r["expected"] == "UNSAFE" and r["got"] == "ACCEPT"]
    fp = [r["cell"] for r in rows if not r["problem"] and r["expected"] == "SAFE" and r["got"] == "REJECT"]
    rules, known = load_rules(), load_grid_known()
    tagged = {}
    for c in fp:
        for pat, rule in rules:
            if fnmatch.fnmatchcase(c, pat):
                tagged[c] = rule
                break
    listed = [c for c in fp if c not in tagged and known.get(c) == "FP"]
    unexplained = [c for c in fp if c not in tagged and c not in listed]
    return {"cells": len(rows), "unsafe": sum(r["expected"] == "UNSAFE" for r in rows),
            "safe": sum(r["expected"] == "SAFE" for r in rows), "problems": len(problems),
            "problem_cells": [r["cell"] for r in problems][:10],
            "fn": fn, "fp": fp, "fp_by_rule": tagged, "fp_listed": listed, "fp_unexplained": unexplained}


def carry_row(cfg, work, jobs):
    rc, out = run_tool(cfg, ["tools/l015_carry_fuzz.py", "--jobs", str(jobs)], work)
    m = re.search(r"(\d+) programs \(seed (\d+)\); accepted (\d+) — clean on every input (\d+), "
                  r"reading freed memory (\d+); rejected (\d+)", out)
    if not m:
        return {"error": "l015_carry_fuzz.py printed no summary: " + out.strip()[-300:]}
    n, seed, acc, clean, bad, rej = (int(x) for x in m.groups())
    return {"programs": n, "seed": seed, "accepted": acc, "uaf": bad, "rejected": rej}


def alias_row(cfg, work, jobs):
    rc, out = run_tool(cfg, ["tools/l015_alias_fuzz.py", "--jobs", str(jobs)], work)
    ms = re.findall(r"(\d+) programs \(seed \d+\); accepted (\d+) — clean on every input (\d+), "
                    r"reading freed memory (\d+); rejected (\d+)", out)
    if not ms:
        return {"error": "l015_alias_fuzz.py printed no summary: " + out.strip()[-300:]}
    return {"programs": sum(int(m[0]) for m in ms), "accepted": sum(int(m[1]) for m in ms),
            "uaf": sum(int(m[3]) for m in ms)}


# ── soundness: the manifest of programs outside the grid (#909) ──────────────

def manifest_row(cfg, work, jobs):
    if not os.path.exists(SOUNDNESS_KNOWN):
        return {"na": "not landed: tools/l015_soundness.known is not in this checkout (PR #909)"}
    import l015_soundness as S
    rows, errs = S.load()
    if errs:
        return {"error": "; ".join(errs[:3])}
    acc_rows = [r for r in rows if r[3] == "accepts"]

    def one(r):
        rel = r[4]
        d = os.path.join(work, "manifest", os.path.basename(rel)[:-4])
        ok, codes, _ = compile_one(cfg, os.path.join(REPO, rel), d)
        if not ok:
            return rel, False, None
        freed, why = S.reads_freed(cfg.blitzc, rel, d)
        return rel, True, freed

    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as ex:
        res = list(ex.map(one, acc_rows))
    accepted = [r for r in res if r[1]]
    uaf = [r[0] for r in accepted if r[2]]
    return {"programs": len(acc_rows), "accepted": len(accepted), "uaf": len(uaf), "uaf_programs": uaf,
            "accepted_clean": [r[0] for r in accepted if not r[2]],
            "rejects_rows": sum(1 for r in rows if r[3] == "rejects")}


# ── the usability set ────────────────────────────────────────────────────────

def load_set(path):
    man = os.path.join(path, "manifest.jsonl")
    if not os.path.exists(man):
        raise SystemExit(f"--set {path}: no manifest.jsonl")
    rows = [json.loads(ln) for ln in open(man) if ln.strip()]
    cls = {}
    cpath = os.path.join(path, "classifications.tsv")
    if os.path.exists(cpath):
        for i, ln in enumerate(open(cpath), 1):
            if not ln.strip() or ln.startswith("#"):
                continue
            f = ln.rstrip("\n").split("\t")
            if len(f) < 3 or f[2] not in CLASSES:
                raise SystemExit(f"{cpath}:{i}: expected `pid<TAB>code<TAB>{'|'.join(CLASSES)}[<TAB>…]`")
            cls[(f[0], f[1])] = f[2]
    return rows, cls


def first_said(text):
    """The first diagnostic of @text, without the file it names."""
    for ln in text.splitlines():
        if CODE_RE.match(ln):
            return re.sub(r"^[A-Za-z ]*Error at [^:]*:(\d+): ", r"line \1: ", ln)
    return (text.strip().splitlines() or ["the compiler said nothing"])[0]


def changed_lines(configs, results):
    """What each config after the first does to the usability set beside the first, by program."""
    rows = [results[c.name].get("set") or {} for c in configs]
    if len(configs) < 2 or any("said" not in r for r in rows):
        return []
    base = rows[0]["said"]
    out = ["", f"CHANGED — the usability set beside {configs[0].name}, by program"]
    for c, row in zip(configs[1:], rows[1:]):
        now = row["said"]
        worse = [p for p in now if now[p] and not base[p]]
        better = [p for p in now if base[p] and not now[p]]
        out.append(f"  accepted: {sum(not v for v in base.values())} by {configs[0].name}, "
                   f"{sum(not v for v in now.values())} by {c.name}, of {len(now)}")
        out.append(f"  {c.name} refuses {len(worse)} more")
        for p in worse:
            out += [f"    {p}  {','.join(now[p][0]) or 'no code'}", f"        {now[p][1][:220]}"]
        out.append(f"  {c.name} accepts {len(better)} more")
        out += [f"    {p}  was {','.join(base[p][0]) or 'no code'}" for p in better]
    return out


def set_rows(cfg, setdir, work, jobs):
    rows, cls = load_set(setdir)
    said = {}

    def verdict(r):
        src = os.path.join(setdir, "programs", r["pid"] + ".blz")
        ok, codes, text = compile_one(cfg, src, os.path.join(work, "set", r["pid"]))
        said[r["pid"]] = [] if ok else [codes, first_said(text)]
        if ok is False and compile_one(cfg, src, os.path.join(work, "set", r["pid"]), ablate=True)[0] is not True:
            ok = None
        return r, ok, codes

    pick = [r for r in rows if r["bucket"] in ("kept", "read_freed")]
    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as ex:
        res = list(ex.map(verdict, pick))
    kept = [x for x in res if x[0]["bucket"] == "kept"]
    freed = [x for x in res if x[0]["bucket"] == "read_freed"]
    rejected = []
    for r, ok, codes in kept:
        if ok is False:
            for c in codes or ["?"]:
                rejected.append((r, c, cls.get((r["pid"], c), "UNCLASSIFIED")))
    progs = {}
    for r, c, k in rejected:
        progs.setdefault(r["pid"], []).append((c, k))

    def worst(ks):
        # A program counts in the class of its least affordable rejection.
        order = ["UNCLASSIFIED", "multi", "tax", "honest", "tp"]
        return min(ks, key=order.index)

    per_prog = {pid: worst([k for _, k in v]) for pid, v in progs.items()}
    by = {"strata": {}, "families": {}}
    for r, ok, codes in kept:
        for key, val in (("strata", r["stratum"]), ("families", r["family"])):
            b = by[key].setdefault(val, {"kept": 0, "rejected": 0, "not_honest": 0})
            b["kept"] += 1
            if r["pid"] in per_prog:
                b["rejected"] += 1
                if per_prog[r["pid"]] in ("tax", "multi", "UNCLASSIFIED"):
                    b["not_honest"] += 1
    return {"kept": len(kept), "rejected": len(per_prog),
            "classes": {k: sum(1 for v in per_prog.values() if v == k) for k in CLASSES + ("UNCLASSIFIED",)},
            "unclassified": sorted({(r["pid"], c) for r, c, k in rejected if k == "UNCLASSIFIED"}),
            "rejected_programs": {pid: v for pid, v in sorted(progs.items())},
            "by": by, "freed": len(freed), "said": dict(sorted(said.items())),
            "freed_accepted": sorted(r["pid"] for r, ok, codes in freed if ok),
            "compile_errors": sorted(r["pid"] for r, ok, codes in res if ok is None)}


# ── cost ─────────────────────────────────────────────────────────────────────

MEASURE_C = r"""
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

# The pass's own numbers, from inside the process: wall, the peak-RSS high-water
# mark's rise and the minor faults between the entry and the exit of the pass (PASS_ENTRIES).
PASS_TIMER = r"""
#include <time.h>
#include <sys/resource.h>
#include <stdio.h>
#include <stdlib.h>
static double __sb_t0, __sb_wall; static long __sb_rss0, __sb_rss1, __sb_flt0, __sb_flt, __sb_calls; static int __sb_depth;
static double __sb_now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
static void __sb_begin(void) { if (__sb_depth++ == 0) { struct rusage __sb_u; getrusage(RUSAGE_SELF, &__sb_u);
    __sb_rss0 = __sb_u.ru_maxrss; __sb_flt0 = __sb_u.ru_minflt; __sb_t0 = __sb_now(); } __sb_calls++; }
static void __sb_end(void) { if (--__sb_depth == 0) { struct rusage __sb_u; __sb_wall += __sb_now() - __sb_t0;
    getrusage(RUSAGE_SELF, &__sb_u); __sb_rss1 = __sb_u.ru_maxrss; __sb_flt += __sb_u.ru_minflt - __sb_flt0; } }
__attribute__((destructor)) static void __sb_dump(void) {
    const char* p = getenv("BLITZ_SB_PASS_OUT"); if (!p) return; FILE* f = fopen(p, "w"); if (!f) return;
    fprintf(f, "%ld %.6f %ld %ld %ld\n", __sb_calls, __sb_wall, __sb_rss0, __sb_rss1, __sb_flt); fclose(f); }
"""

HEAD_RE = re.compile(r"^(?!static inline)(?:static )?[A-Za-z_][\w\* ]*?(?:\b|\()\(?([A-Za-z_]\w*)\)?\([^;{)]*\)\s*\{", re.M)
LINE_RE = re.compile(r'^#line \d+ "([^"]+)"', re.M)


def body_end(c, open_brace):
    """The index just past the `}` closing the `{` at open_brace, skipping strings,
    characters and comments."""
    i, depth, n = open_brace, 0, len(c)
    while i < n:
        ch = c[i]
        if ch in "\"'":
            q = ch
            i += 1
            while i < n and c[i] != q:
                i += 2 if c[i] == "\\" else 1
        elif c.startswith("//", i):
            i = c.find("\n", i)
            i = n if i < 0 else i
        elif c.startswith("/*", i):
            i = c.find("*/", i + 2) + 1
        elif ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    raise ValueError("unbalanced braces")


def timed_c(c):
    """The compiler's C with the entry of its pass (PASS_ENTRIES) wrapped by the pass timer."""
    for entry in PASS_ENTRIES:
        m = re.search(r"^([A-Za-z_][\w\* ]*?)\b" + entry + r"\(([^;{)]*)\)\s*\{", c, re.M)
        if m:
            break
    if not m:
        raise ValueError(f"the compiler's C defines none of {', '.join(PASS_ENTRIES)}")
    ret, params = m.group(1).strip(), m.group(2)
    names = [re.findall(r"\w+", p)[-1] for p in params.split(",") if p.strip() and p.strip() != "void"]
    end = body_end(c, m.end() - 1)
    inner = "__sb_inner_" + entry
    head = c[m.start():m.end()].replace(entry + "(", inner + "(", 1)
    call = f"{inner}({', '.join(names)})"
    wrap = (f"\n{ret} {entry}({params}) {{ __sb_begin(); "
            + (f"{call}; __sb_end(); }}\n" if ret == "void" else f"{ret} __sb_r = {call}; __sb_end(); return __sb_r; }}\n"))
    body = c[:m.start()] + f"static {ret} {inner}({params});\n" + head + c[m.end():end] + wrap + c[end:]
    # After the runtime's include, whose feature macros the system headers need.
    at = re.search(r"^#include[^\n]*\n", body, re.M).end()
    return body[:at] + PASS_TIMER + body[at:]


def counted_c(c):
    """work_budget.sh's instrumentation: a counter at the entry of every emitted
    function, each named with the source file of the `#line` before its head."""
    lines = [(m.start(), m.group(1)) for m in LINE_RE.finditer(c)]
    names, files, parts, last, li, cur = [], [], [], 0, 0, "?"
    for m in HEAD_RE.finditer(c):
        while li < len(lines) and lines[li][0] < m.start():
            cur = lines[li][1]
            li += 1
        parts.append(c[last:m.end()])
        parts.append(" __wb_n[%d]++;" % len(names))
        names.append(m.group(1))
        files.append(cur)
        last = m.end()
    parts.append(c[last:])
    body = "".join(parts)
    decl = "static long long __wb_n[%d];\nstatic const char* __wb_names[%d] = {%s};\n" % (
        len(names), len(names), ",".join('"%s %s"' % (n, f) for n, f in zip(names, files)))
    decl += ("__attribute__((destructor)) static void __wb_dump(void) {\n"
             "  const char* p = getenv(\"BLITZ_WORK_OUT\"); if (!p) return;\n"
             "  FILE* f = fopen(p, \"w\"); if (!f) return;\n"
             "  for (int i = 0; i < %d; i++) if (__wb_n[i]) fprintf(f, \"%%lld %%s\\n\", __wb_n[i], __wb_names[i]);\n"
             "  fclose(f);\n}\n") % len(names)
    at = re.search(r"^#include[^\n]*\n", body, re.M).end()
    return body[:at] + decl + body[at:]


def checker_globs(tree):
    files = []
    for g in CHECKER_FILES:
        files += sorted(glob.glob(os.path.join(tree, g)))
    return files


def is_checker_file(path):
    return any(fnmatch.fnmatchcase(path, g) for g in CHECKER_FILES)


def cost_row(cfg, work, runs):
    if not cfg.c:
        return {"na": "no C for this binary (give c=<the C it was linked from>)"}
    os.makedirs(work, exist_ok=True)
    c = open(cfg.c, encoding="utf-8").read()
    lib = os.path.join(cfg.src, "lib")
    flags = ["-I", lib, "-lm", "-lpthread", "-w"]
    helper = os.path.join(work, "measure")
    open(helper + ".c", "w").write(MEASURE_C)
    subprocess.run(["gcc", "-O2", helper + ".c", "-o", helper], check=True)  # cflags: not Blitz-emitted C
    timed = os.path.join(work, "timed")
    open(timed + ".c", "w").write(timed_c(c))
    # Without the kernel half of the runtime's containment: its seccomp allowlist
    # refuses getrusage, which the pass timer reads. The whole compile's numbers
    # come from wait4 outside the process and do not depend on it.
    subprocess.run(["gcc", "-fwrapv", "-ffp-contract=off", "-O2", "-DBLITZ_UNCONTAINED", timed + ".c", "-o", timed] + flags, check=True)
    counted = os.path.join(work, "counted")
    open(counted + ".c", "w").write(counted_c(c))
    subprocess.run(["gcc", "-fwrapv", "-ffp-contract=off", "-O1", counted + ".c", "-o", counted] + flags, check=True)
    res, pout = os.path.join(work, "res"), os.path.join(work, "pass")
    whole, pas = [], []
    env = cfg.environ(BLITZ_HOME=cfg.src, BLITZ_SB_PASS_OUT=pout)
    for _ in range(runs):
        subprocess.run([helper, res, "900", os.path.join(REPO, "tools", "blzc.sh"), timed, "run", "src/main.blz", os.path.join(work, "self.c")],
                       cwd=cfg.src, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
        rc, wall, rss, flt = open(res).read().split()
        whole.append((int(rc), float(wall), int(rss), int(flt)))
        calls, pwall, rss0, rss1, pflt = open(pout).read().split()
        pas.append((int(calls), float(pwall), int(rss0), int(rss1), int(pflt)))
    wout = os.path.join(work, "counts")
    subprocess.run([os.path.join(REPO, "tools", "blzc.sh"), counted, "run", "src/main.blz", os.path.join(work, "self_counted.c")], cwd=cfg.src,
                   env=cfg.environ(BLITZ_HOME=cfg.src, BLITZ_WORK_OUT=wout), stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL)
    total = life = 0
    for ln in open(wout):
        n, fn, path = ln.split()
        total += int(n)
        if is_checker_file(path):
            life += int(n)
    if pas[0][0] == 0:
        return {"error": f"{' or '.join(PASS_ENTRIES)} was never entered on the self-compile"}
    if life == 0:
        return {"error": "no call was attributed to the checker's files: the counting reads nothing"}
    return {"exit": whole[0][0], "wall_s": min(w[1] for w in whole), "rss_kb": min(w[2] for w in whole),
            "minflt": max(w[3] for w in whole[:runs]),
            "pass_wall_s": min(p[1] for p in pas), "pass_rss_rise_kb": min(p[3] - p[2] for p in pas),
            "pass_minflt": max(p[4] for p in pas), "calls": total, "pass_calls": life,
            "pass_share": life / total, "src": cfg.src}


def size_row(cfg):
    files = checker_globs(cfg.src)
    return {"files": len(files), "lines": sum(open(f).read().count("\n") for f in files)}


# ── the table ────────────────────────────────────────────────────────────────

def cell(row, fmt):
    if row is None:
        return "—"
    if "na" in row:
        return "n/a"
    if "error" in row:
        return "ERROR"
    return fmt(row)


def table(configs, results):
    lines = []
    w0 = 46

    def line(label, key, fmt):
        vals = [cell(results[c.name].get(key), fmt) for c in configs]
        lines.append(f"{label:<{w0}}" + "".join(f"{v:>26}" for v in vals))

    def head(text):
        lines.append("")
        lines.append(text)

    lines.append(f"{'':<{w0}}" + "".join(f"{c.name:>26}" for c in configs))
    head("SOUNDNESS — accepted use-after-frees (target 0)")
    line("  grid: unsafe cells accepted", "grid", lambda r: f"{len(r['fn'])} of {r['unsafe']}")
    line("  carry fuzz: accepted reading freed memory", "carry", lambda r: f"{r['uaf']} of {r['programs']}")
    line("  alias fuzz: accepted reading freed memory", "alias", lambda r: f"{r['uaf']} of {r['programs']}")
    line("  manifest (#909): programs accepted", "manifest",
         lambda r: f"{r['accepted']} of {r['programs']} ({r['uaf']} read freed)")
    line("  usability set read_freed: accepted", "set", lambda r: f"{len(r['freed_accepted'])} of {r['freed']}")
    head("USABILITY — kept programs rejected (target: honest only)")
    line("  rejected", "set", lambda r: f"{r['rejected']} of {r['kept']}")
    for k in CLASSES:
        line(f"    {CLASS_TEXT[k]}", "set", lambda r, k=k: str(r["classes"][k]))
    line("    UNCLASSIFIED", "set", lambda r: str(r["classes"]["UNCLASSIFIED"]))
    line("  not one step honest, share of kept", "set",
         lambda r: f"{100.0 * (r['classes']['tax'] + r['classes']['multi'] + r['classes']['UNCLASSIFIED']) / max(1, r['kept']):.1f}%")
    head("SYNTHETIC — safe grid cells rejected (reported, not a target)")
    line("  rejected", "grid", lambda r: f"{len(r['fp'])} of {r['safe']}")
    line("    expected by a rule (l015_scoreboard.rules)", "grid", lambda r: str(len(r["fp_by_rule"])))
    line("    listed for an open issue (l015_grid.known)", "grid", lambda r: str(len(r["fp_listed"])))
    line("    unexplained", "grid", lambda r: str(len(r["fp_unexplained"])))
    head("COST — self-compile of the source tree, best of runs")
    line("  whole compile: wall", "cost", lambda r: f"{r['wall_s']:.2f} s")
    line("  whole compile: peak RSS", "cost", lambda r: f"{r['rss_kb'] / 1024:.1f} MB")
    line("  whole compile: minor faults", "cost", lambda r: f"{r['minflt'] / 1000:.1f}k")
    line("  lifetime pass: wall", "cost", lambda r: f"{r['pass_wall_s']:.2f} s")
    line("  lifetime pass: peak-RSS rise", "cost", lambda r: f"{r['pass_rss_rise_kb'] / 1024:.1f} MB")
    line("  lifetime pass: minor faults", "cost", lambda r: f"{r['pass_minflt'] / 1000:.1f}k")
    line("  lifetime pass: share of calls", "cost", lambda r: f"{100.0 * r['pass_share']:.1f}% ({r['pass_calls'] / 1e6:.2f} M)")
    line("  self-compile exit status", "cost", lambda r: str(r["exit"]))
    head("SIZE")
    line("  checker lines", "size", lambda r: f"{r['lines']:,} ({r['files']} files)")
    notes = []
    for c in configs:
        for key, row in results[c.name].items():
            if row and "na" in row:
                notes.append(f"  {c.name} {key}: {row['na']}")
            if row and "error" in row:
                notes.append(f"  {c.name} {key}: ERROR {row['error']}")
    if notes:
        lines.append("")
        lines.append("NOTES")
        lines += notes
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0],
                                 formatter_class=argparse.RawDescriptionHelpFormatter, epilog=__doc__)
    ap.add_argument("--config", action="append", default=[])
    ap.add_argument("--set", help="the usability set's directory (its manifest.jsonl, programs/, classifications.tsv)")
    ap.add_argument("--only", default="grid,carry,alias,manifest,set,cost,size")
    ap.add_argument("--runs", type=int, default=3, help="best of this many self-compiles (cost)")
    ap.add_argument("--jobs", type=int, default=jobs_default())
    ap.add_argument("--json", help="also write every row, in full, here")
    ap.add_argument("--keep", help="keep the work directory here")
    a = ap.parse_args()
    configs = [Config(s) for s in (a.config or ["V0:" + os.path.join(REPO, "build", "blitzc")])]
    if len({c.name for c in configs}) != len(configs):
        raise SystemExit("two configs share a name")
    only = set(a.only.split(","))
    results = {}
    work = os.path.abspath(a.keep) if a.keep else tempfile.mkdtemp(prefix="l015sb.")
    try:
        for cfg in configs:
            w = os.path.join(work, cfg.name)
            os.makedirs(w, exist_ok=True)
            r = {}
            if "grid" in only:
                r["grid"] = grid_rows(cfg, w, a.jobs)
            if "carry" in only:
                r["carry"] = carry_row(cfg, w, a.jobs)
            if "alias" in only:
                r["alias"] = alias_row(cfg, w, a.jobs)
            if "manifest" in only:
                r["manifest"] = manifest_row(cfg, w, a.jobs)
            if "set" in only:
                r["set"] = set_rows(cfg, os.path.abspath(a.set), w, a.jobs) if a.set else \
                    {"na": "no usability set given (--set DIR)"}
            if "cost" in only:
                r["cost"] = cost_row(cfg, os.path.join(w, "cost"), a.runs)
            if "size" in only:
                r["size"] = size_row(cfg)
            results[cfg.name] = r
    finally:
        if not a.keep:
            shutil.rmtree(work, ignore_errors=True)
    print("\n".join([table(configs, results)] + changed_lines(configs, results)))
    if a.json:
        with open(a.json, "w") as fh:
            json.dump({c.name: {"blitzc": c.blitzc, "env": c.env, "opts": c.opts, "rows": results[c.name]}
                       for c in configs}, fh, indent=1, default=list)
    status = 0
    for c in configs:
        s = results[c.name].get("set")
        if s and s.get("compile_errors"):
            print(f"✗ {c.name}: {len(s['compile_errors'])} program(s) of the usability set do not compile with the lifetime "
                  f"family off, so nothing is known of the checker on them; port them: {', '.join(s['compile_errors'])}", file=sys.stderr)
            status = 1
        if s and "classes" in s and s["classes"]["UNCLASSIFIED"]:
            print(f"✗ {c.name}: {s['classes']['UNCLASSIFIED']} rejected kept program(s) have no class in "
                  "classifications.tsv:", file=sys.stderr)
            for pid, code in s["unclassified"]:
                print(f"    {pid}\t{code}", file=sys.stderr)
            status = 1
        for key, row in results[c.name].items():
            if row and "error" in row:
                status = 1
    return status


if __name__ == "__main__":
    sys.exit(main())
