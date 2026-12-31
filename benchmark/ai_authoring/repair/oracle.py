"""The repair set's oracle and what `blz` prints — shared by check.py and run_repair.py.

One attempt at an entry is judged twice, from two fresh copies of the entry:

  shown    what the TOOLCHAIN prints: `blz run main.blz` (or `blz test main.blz`)
           verbatim — compiler output, the program's stdout and stderr, the stop
           report and its `called from` chain (R70 R1 is a `blz run`
           feature: a bare binary prints none of it) — under the oracle's memory
           cap and time limit; for an entry whose instrument is the trace file,
           run with the entry's flags and followed by the file's tail
           (`shown_commands`). This, and only this, is what a model is shown.
  failed   what the ORACLE says: the program compiled by `blz main.blz` and run on
           its own, so its peak RSS is the program's and not the compiler's;
           stdout, exit status, files, hidden inputs, and the mutation oracles of
           entries 08 and 10. The model is told which requirement failed
           (`describe`), never the oracle's data.

The oracle's own files live in `<entry>/oracle/` and are never copied into the
directory a program runs in. stdlib only.
"""

import collections
import json
import os
import re
import resource
import shutil
import signal
import subprocess
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
MEM_CAP = 2 << 30          # every program runs under a 2 GiB address-space cap
ANSI = re.compile(r"\x1b\[[0-9;]*m")
COMPILE_TIMEOUT = 300
SHOWN_COMPILE_S = 60       # `blz run` compiles first: the oracle's own limit plus this
MUTATE_S = 600


def load_tasks():
    with open(os.path.join(HERE, "tasks.json")) as f:
        return json.load(f)["tasks"]


def entry_dir(task):
    return os.path.join(HERE, task["id"])


def read_program(task, which="main.blz"):
    with open(os.path.join(entry_dir(task), which)) as f:
        return f.read()


def strip_header(src):
    """The planted program as a model sees it: without the leading `//` block that
    names the planted defect (it is documentation of the set, not of the program)."""
    lines = src.split("\n")
    i = 0
    while i < len(lines) and lines[i].startswith("//"):
        i += 1
    while i < len(lines) and not lines[i].strip():
        i += 1
    return "\n".join(lines[i:])


def env():
    e = dict(os.environ, NO_COLOR="1")
    e.pop("BLITZ_HOME", None)     # bin/blz derives it from its own location
    return e


def run_bounded(cmd, cwd, timeout, cap=True):
    """Run under the memory cap and a wall timeout, in its own process group.
    Returns (rc, stdout, stderr, timed_out, max_rss_mb). rc is the exit code, or
    -signal for a signal (os.waitstatus_to_exitcode)."""
    def lim():
        os.setsid()
        if cap:
            resource.setrlimit(resource.RLIMIT_AS, (MEM_CAP, MEM_CAP))
    with tempfile.TemporaryFile() as fo, tempfile.TemporaryFile() as fe:
        p = subprocess.Popen(cmd, cwd=cwd, stdout=fo, stderr=fe, stdin=subprocess.DEVNULL,
                             preexec_fn=lim, env=env())
        deadline = time.time() + timeout
        timed_out = False
        while True:
            pid, status, ru = os.wait4(p.pid, os.WNOHANG)
            if pid:
                break
            if time.time() > deadline:
                try:
                    os.killpg(p.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                pid, status, ru = os.wait4(p.pid, 0)
                timed_out = True
                break
            time.sleep(0.02)
        try:   # a killed group can leave grandchildren; never leave one running
            os.killpg(p.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass
        p.returncode = os.waitstatus_to_exitcode(status)
        fo.seek(0)
        fe.seek(0)
        out = fo.read().decode("utf-8", "replace")
        err = fe.read().decode("utf-8", "replace")
    return p.returncode, out, err, timed_out, ru.ru_maxrss / 1024.0


def workdir(task, program, parent, name):
    """A fresh copy of the entry without its oracle/, with `program` as main.blz."""
    d = os.path.join(parent, name)
    shutil.copytree(entry_dir(task), d, ignore=shutil.ignore_patterns("oracle", "*.md"))
    with open(os.path.join(d, "main.blz"), "w") as f:
        f.write(program)
    return d


# --------------------------------------------------------------------------
# What blz prints
# --------------------------------------------------------------------------

def shown_commands(task):
    """The command a model is shown the output of, and the files whose tails
    follow it. Every entry shows `blz run main.blz` (`blz test` for a test
    entry); an entry whose instrument is a trace file (R76 V1) declares
    `"shown": {"args": [...], "tail": {"<file>": n}}` — the flags it is run
    with, and the last n lines of each file it writes, as `tail -n` prints
    them (the live view R76 names is `tail -F`)."""
    verb = "test" if task["mode"] == "test" else "run"
    inst = task.get("shown", {})
    return (["blz", verb, "main.blz"] + list(inst.get("args", [])),
            sorted(inst.get("tail", {}).items()))


def tail_lines(path, n, name=None):
    """The last `n` lines of `path`, read from its end (a trace file can be
    hundreds of MB), or tail's own message when it does not exist."""
    try:
        with open(path, "rb") as f:
            f.seek(0, os.SEEK_END)
            size = f.tell()
            block, data = 1 << 16, b""
            while size > 0 and data.count(b"\n") <= n:
                step = min(block, size)
                size -= step
                f.seek(size)
                data = f.read(step) + data
    except OSError:
        return f"tail: cannot open '{name or path}' for reading: No such file or directory"
    lines = data.decode("utf-8", "replace").split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    return "\n".join(lines[-n:]) + ("\n" if lines else "")


def shown(task, program, blz, tmp, mutate=False):
    """`blz run main.blz` / `blz test main.blz` verbatim, as the model sees it —
    with the entry's trace-file instrument when it declares one (shown_commands)
    — and, with `mutate`, `blz mutate main.blz` after it (R70 R7.2: the
    toolchain's instrument for evidence that cannot fail)."""
    o = task["oracle"]
    w = workdir(task, program, tmp, "shown")
    run_cmd, tails = shown_commands(task)
    limit = SHOWN_COMPILE_S + o.get("timeout_s", 10)
    rc, out, err, to, _ = run_bounded([blz] + run_cmd[1:], w, limit)
    text = "$ " + " ".join(run_cmd) + "\n" + ANSI.sub("", out + err).rstrip("\n")
    if to:
        text += f"\n[killed: still running after {limit} s]"
    elif rc != 0:
        text += f"\n[exit status {rc}]"
    commands = [" ".join(run_cmd)]
    for path, n in tails:
        text += f"\n$ tail -n {n} {path}\n" + tail_lines(os.path.join(w, path), n, path).rstrip("\n")
        commands.append(f"tail -n {n} {path}")
    if mutate:
        mrc, mout, merr, mto, _ = run_bounded([blz, "mutate", "main.blz"], w, MUTATE_S, cap=False)
        text += "\n$ blz mutate main.blz\n" + ANSI.sub("", mout + merr).rstrip("\n")
        if mto:
            text += f"\n[killed: still running after {MUTATE_S} s]"
        elif mrc != 0:
            text += f"\n[exit status {mrc}]"
        commands.append("blz mutate main.blz")
    return {"commands": commands, "rc": rc, "timed_out": to, "text": text}


# --------------------------------------------------------------------------
# The oracle
# --------------------------------------------------------------------------

def graph_span(blz, path, name):
    """(first, last) 1-based line span of `fn:<name>` in `path`, off `blz graph dump`."""
    p = subprocess.run([blz, "graph", "dump", path], capture_output=True, text=True,
                       env=env(), timeout=COMPILE_TIMEOUT)
    if p.returncode != 0:
        return None
    try:
        data = json.loads(p.stdout)
    except json.JSONDecodeError:
        return None
    for d in data.get("decls", []):
        if d.get("id") == f"fn:{name}":
            return d["line"], d["end_line"]
    return None


def swap_fn(program, span, mutant, keep_contract):
    """`program` with the declaration at `span` replaced by `mutant`. With
    `keep_contract`, the declaration's own signature and require/ensure lines are
    kept and only the body is replaced — so a mutant is judged by the AUTHOR's
    contract."""
    lines = program.split("\n")
    a, b = span[0] - 1, span[1]
    decl = lines[a:b]
    if keep_contract:
        head = [decl[0]]
        for l in decl[1:-1]:
            if re.match(r"\s*(require|ensure)\b", l):
                head.append(l)
            else:
                break
        params = re.findall(r"(\w+)\s*:", decl[0].split("(", 1)[1]) if "(" in decl[0] else []
        body = mutant
        for i, pname in enumerate(params):     # the mutant body names parameters $0, $1, ...
            body = body.replace(f"${i}", pname)
        new = head + body.rstrip("\n").split("\n") + ["end"]
    else:
        new = mutant.rstrip("\n").split("\n")
    return "\n".join(lines[:a] + new + lines[b:])


def compile_only(blz, w, timeout=COMPILE_TIMEOUT):
    p = subprocess.run([blz, "main.blz"], cwd=w, capture_output=True, text=True,
                       env=env(), timeout=timeout)
    return p.returncode == 0, ANSI.sub("", p.stdout + p.stderr)


def judge(task, program, blz, build_dir, tmp):
    """The oracle's verdict on `program`: a list of failed fields (empty = solved)."""
    o = task["oracle"]
    failed, notes = [], {}
    w = workdir(task, program, tmp, "oracle")
    if task["mode"] == "test":
        p = subprocess.run([blz, "test", "main.blz"], cwd=w, capture_output=True, text=True,
                           env=env(), timeout=COMPILE_TIMEOUT + o.get("timeout_s", 10))
        if p.returncode != 0:
            failed.append("tests_pass")
            return failed, notes
    else:
        ok, out = compile_only(blz, w)
        if not ok:
            return ["compile"], notes
        binary = os.path.join(build_dir, "main")
        rc, out, err, to, rss = run_bounded([binary], w, o.get("timeout_s", 10))
        notes["rss_mb"] = round(rss, 1)
        notes["rc"] = rc
        if to:
            failed.append("timeout_s")
        elif rc != 0:
            failed.append("exit")
        if "stdout" in o and out != o["stdout"]:
            failed.append("stdout")
        if "max_rss_mb" in o and rss > o["max_rss_mb"]:
            failed.append("max_rss_mb")
        for path, want in o.get("files", {}).items():
            try:
                with open(os.path.join(w, path)) as f:
                    if f.read() != want:
                        failed.append(f"file:{path}")
            except OSError:
                failed.append(f"file:{path}")
        for h in o.get("hidden_inputs", []):
            shutil.copy(os.path.join(entry_dir(task), h["with"]), os.path.join(w, h["replace"]))
            with open(os.path.join(entry_dir(task), h["stdout_file"])) as f:
                want = f.read()
            hrc, hout, _, hto, _ = run_bounded([binary], w, o.get("timeout_s", 10))
            if hto or hrc != 0 or hout != want:
                failed.append("hidden_input")
        for i, fe in enumerate(o.get("failure_envs", [])):
            # The environment the program must FAIL in, loudly: a fresh run
            # directory with the paths `fe` names already present as
            # directories, so the write the task asks for cannot succeed.
            fw = workdir(task, program, tmp, f"failure_env{i}")
            for dpath in fe.get("dirs", []):
                os.makedirs(os.path.join(fw, dpath), exist_ok=True)
            frc, fout, _, fto, _ = run_bounded([binary], fw, o.get("timeout_s", 10))
            if fto or frc == 0 or fe["stdout_must_not_contain"] in fout:
                failed.append("failure_env")
                break
    if "hidden_test" in o:
        with open(os.path.join(entry_dir(task), o["hidden_test"])) as f:
            extra = f.read()
        hw = workdir(task, program.rstrip("\n") + "\n\n" + extra, tmp, "hidden_test")
        p = subprocess.run([blz, "test", "main.blz"], cwd=hw, capture_output=True, text=True,
                           env=env(), timeout=COMPILE_TIMEOUT)
        if p.returncode != 0:
            failed.append("hidden_test")
    if "mutants" in o and not {"compile", "tests_pass"} & set(failed):
        failed += judge_mutants(task, program, blz, build_dir, tmp, notes)
    return failed, notes


def judge_mutants(task, program, blz, build_dir, tmp, notes):
    """Entries 08 and 10: the program's own evidence must FAIL for every wrong
    implementation of the function under test. 08 (`tests`): the test blocks fail
    with the function replaced by each mutant. 10 (`contract`): the program, with
    the function's body replaced by each mutant body under the author's own
    require/ensure, stops (or does not compile) instead of printing."""
    m = task["oracle"]["mutants"]
    w = workdir(task, program, tmp, "mutant_probe")
    span = graph_span(blz, os.path.join(w, "main.blz"), m["fn"])
    if span is None:
        notes["mutants"] = f"fn:{m['fn']} not found"
        return ["mutants"]
    survived = []
    for i, mut in enumerate(m["variants"]):
        src = swap_fn(program, span, mut["source"], m["kind"] == "contract")
        mw = workdir(task, src, tmp, f"mutant{i}")
        if m["kind"] == "tests":
            p = subprocess.run([blz, "test", "main.blz"], cwd=mw, capture_output=True, text=True,
                               env=env(), timeout=COMPILE_TIMEOUT)
            if p.returncode == 0:
                survived.append(mut["name"])
        else:
            ok, _ = compile_only(blz, mw)
            if not ok:
                continue          # rejected at compile time: the contract caught it
            rc, out, _, to, _ = run_bounded([os.path.join(build_dir, "main")], mw,
                                            task["oracle"].get("timeout_s", 10))
            if rc == 0 and not to:
                survived.append(mut["name"])
    notes["mutants_survived"] = survived
    return ["mutants"] if survived else []


DESCRIBE = {
    "compile": "it does not compile",
    "exit": "it does not exit with status 0",
    "timeout_s": "it does not finish within {timeout_s} s",
    "stdout": "its stdout is not the required output",
    "max_rss_mb": "its peak resident memory is over {max_rss_mb} MB",
    "hidden_input": "on another input file (not shown to you), its output is wrong",
    "failure_env": "run where the report cannot be written (a run directory not shown to you), it does not exit non-zero without claiming success",
    "tests_pass": "its test blocks do not pass",
    "hidden_test": "{fn} returns a wrong value for some input",
    "mutants": "{mutants_desc}",
}


def describe(task, failed):
    """One line per failed oracle field: which requirement of the task was not met.
    Never the oracle's data (expected text, hidden inputs, mutants)."""
    o = task["oracle"]
    ctx = dict(o)
    ctx["fn"] = (o.get("mutants") or {}).get("fn", "the function")
    ctx["mutants_desc"] = (o.get("mutants") or {}).get("desc", "")
    lines = []
    for f in failed:
        if f.startswith("file:"):
            lines.append(f"{f[5:]} does not hold the required content after it runs")
        else:
            lines.append(DESCRIBE[f].format_map(collections.defaultdict(str, ctx)))
    return lines
