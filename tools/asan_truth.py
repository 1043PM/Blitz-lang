#!/usr/bin/env python3
"""Truth by execution: a program built every way the truth asks, run, and read by one rule.

A tool that labels a program SAFE or UNSAFE from a run of it builds the program's C here, and
nowhere else:

    tools/lc_model_gate.py            the SAFE labels of the model's cases
    tools/lc_model_convergence.py     the truth of every generated program of a round
    tools/l015_soundness.py           the manifest's programs, each of which must read freed memory
    tools/l015_grid.py                the grid's cells
    tools/l015_alias_fuzz.py          the alias fuzz (and tools/l015_carry_fuzz.py, through it)
    tools/instance_grid_lifetime.py   the instance grid's accepted programs

THE RULE. A program is built by every compiler of BUILDS, each at its level, under
AddressSanitizer with the runtime's poison of reset and destroyed arena memory
(-DBLITZ_ASAN_POISON, lib/preamble.h), and each build is run on the same input. The program reads
freed memory when ANY build's run reports it; it ran clean only when EVERY build's run is clean.

WHY TWO COMPILERS. One build can leave a read unchecked, and a run that does not check a read
cannot report it: the program is then labelled SAFE by a run that never looked (#1372). gcc at
-O0 forgets nothing it checked across a call whose struct result is stored in memory (`string s =
f(...)`, any `Result<T>`), so a field read after such a call, in the block where the same field
was read or written before it, goes unchecked; clang at -O0 checks it. `--self-test` builds that
program and fails unless the rule reports it.

THE RUNTIME IS COMPILED ONCE. Nearly all a build of a small program compiles is the runtime, the same text
each time: gcc generated 25,000 lines of C for a program of 180. So the runtime is an object of its own, made once
per run for each compiler, runtime and text a program's C has before its include of it (runtime_object), and a
program's C is compiled against it (-DBLITZ_UNIT_PROGRAM, lib/preamble.h, "Whose the runtime is") and linked with it.
What a build checks may not become less by that. At -O0 no call is inlined, so each function is the code it was:
gcc gives the same instructions for every one, and clang the same or more (it leaves a local unchecked where it sees
that no function it is handed to can go past it, and it sees no body in another object; without that,
-mllvm -asan-use-stack-safety=0, they are the same too). `--self-test` compares them, function by function, with the
compilers of the machine it runs on. Where the runtime's object or the program with it does not build (an older
tree's runtime, a name two objects define), the program is built whole, as it was, and WHOLE counts it.

A PROGRAM THAT STARTS A TASK. One run shows one order of events, and `Arena.reset` drops a task
that has not started, so a clean run may show none of it (#1852). A caller that names the
program's C to judge has such a program run twice in each build, on the same executable:
  - as it is, for the faults that need the order the program has;
  - with its tasks HELD (BLITZ_TASK_RUN=held, lib/preamble.h): `spawn` returns once the task has
    begun, the task waits before its first line, a `Time_sleepMillis` outside a task returns at once,
    and the process waits at its end for the tasks that still run. What a program frees with no
    join before it is then freed before the task reads it, however long it slept.
Both say each task that begins and each that is dropped (never_ran). Measured (2026-12-25) on
unsafe programs of tools/lc_model_gate.py: of 45 with their sleeps taken out, the first run shows
the fault of 24 and the two of 43; of the 137 safe ones that start a task, no task of 27 ran in the
first run, and every one did in the second. A task that begins late, a `spawn` that waits and no
more, and sleeps that return at once and no more were each tried as a run of their own, and found
nothing these two do not.

WHERE IT WOULD BE WRONG. A held run is one more order and not all of them: a fault that needs one
task to run between two lines of another may be in neither run. Two builds can still share a blind spot; the rule closes the one gap
measured, and every other gap one compiler has and the other does not. A third build (gcc at
-O1, with the loop hoist off so a task that waits on a plain flag still ends) also closes #1372,
at about twice the build time of either -O0 build; #1372 has the measurement.
"""
import difflib
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from concurrent.futures import ThreadPoolExecutor

BUILDS = (("gcc", ("-O0",)), ("clang", ("-O0",)))
# EVIDENCE(memint-truth): the poisoning build under the address sanitizer
FLAGS = ("-fwrapv", "-ffp-contract=off", "-DBLITZ_ASAN_POISON", "-fsanitize=address", "-w")
# The compilers that may read the runtime's header precompiled (build's @headers): the object is the same, byte for byte,
# with it and without, for each of the 1,457 builds of tools/lc_model_gate.py (2026-12-25, clang 21 and 23). gcc is not one: under
# -fsanitize=address it writes other code for the runtime's _arena_grow_slow, one local's shadow left as it was where the
# text's build clears it, and a truth is not taken from other code than it always was.
PRECOMPILED = ("clang",)
# What tells each compiler that a program's C has its runtime in another object. gcc leaves the runtime's functions their
# C names there: hidden, they are this executable's alone.
# EVIDENCE(memint-truth): built by each of the two compilers
UNIT = {"gcc": ("-DBLITZ_UNIT_C_NAMES",), "clang": ()}
UNIT_RUNTIME = {"gcc": ("-fvisibility=hidden",), "clang": ()}
# What each run of a program that starts a task is told (BLITZ_TASK_RUN, lib/preamble.h).
TASK_RUNS = ("said", "said held")
TASK_SAID = re.compile(r"^task (begun|dropped): (.*)$", re.M)
ASAN_OPTIONS = "detect_leaks=0:detect_stack_use_after_return=1"


def held(argv, timeout, input=None, stdout=subprocess.PIPE, stderr=subprocess.PIPE, **more):
    """subprocess.run, but what is stopped at @timeout is @argv's process and every one it started: a C compiler killed
    alone leaves its cc1 running, holding a processor and its memory while the next programs are timed (#1348). They are
    a process group of their own; one of them that makes another group, as a shell with job control does, isn't in it."""
    p = subprocess.Popen(argv, stdout=stdout, stderr=stderr, stdin=subprocess.PIPE if input is not None else subprocess.DEVNULL, start_new_session=True, **more)
    with p:
        try:
            out, err = p.communicate(input, timeout=timeout)
        except BaseException:           # an interrupt too: nothing of it is left behind
            os.killpg(p.pid, signal.SIGKILL)        # not waited for yet, so the number is still its own
            raise
    return subprocess.CompletedProcess(argv, p.returncode, out, err)


def held_proved():
    """What is wrong with held: a process that starts another and waits is stopped at its limit, and neither is left."""
    with tempfile.TemporaryDirectory() as d:
        said = os.path.join(d, "child")
        try:
            held(["sh", "-c", f"sleep 47 & echo $! > {said}.new; mv {said}.new {said}; wait"], 2)
            return ["✗ self-test: a process that waits 47 s was not stopped at 2 s"]
        except subprocess.TimeoutExpired:
            pass
        with open(said) as fh:
            child = int(fh.read())
        for _ in range(100):            # a killed one is there until its new parent has asked for it
            try:
                os.kill(child, 0)
                with open(f"/proc/{child}/stat") as fh:
                    if fh.read().rsplit(")", 1)[1].split()[0] == "Z":
                        return []
            except ProcessLookupError:
                return []
            except OSError:             # no /proc here: the next look says whether it is gone
                pass
            time.sleep(0.05)
        os.kill(child, signal.SIGKILL)
        return ["✗ self-test: a process stopped at its limit left the one it had started running"]


PROBED = None   # the compilers, once this process has seen each build, link and run an empty program


def runtime_of(cc):
    """The package that most likely holds @cc's AddressSanitizer runtime, for the message that names it."""
    if "clang" not in os.path.basename(cc):
        return "libasan for this gcc (on Ubuntu, a gcc package brings it)"
    try:
        v = subprocess.run([cc, "-dumpversion"], capture_output=True, text=True, errors="replace", timeout=30).stdout.strip().split(".")[0]
    except (OSError, subprocess.TimeoutExpired):
        v = "<N>"
    return f"the compiler-rt runtime (on Ubuntu, libclang-rt-{v}-dev for clang-{v}; .github/actions/blitz-gate-setup installs it)"


def probe():
    """[(compiler, why it cannot build a program the truth runs)], empty when every compiler of BUILDS builds, links
    and runs an empty program with the truth's own flags."""
    bad = []
    with tempfile.TemporaryDirectory() as d:
        c = os.path.join(d, "probe.c")
        with open(c, "w") as fh:
            fh.write("int main(void) { return 0; }\n")
        for cc, opts in BUILDS:
            exe = os.path.join(d, "probe." + cc)
            if not shutil.which(cc):
                bad.append((cc, "it is not on PATH"))
                continue
            try:
                p = subprocess.run([cc, *opts, *FLAGS, c, "-o", exe], capture_output=True, text=True, errors="replace", timeout=120)
                if p.returncode != 0:
                    last = [l for l in p.stderr.splitlines() if l.strip()]
                    bad.append((cc, f"it cannot build or link -fsanitize=address ({(last[0] if last else 'exit %d' % p.returncode)[:200]}): "
                                    f"missing {runtime_of(cc)}"))
                    continue
                r = subprocess.run([exe], capture_output=True, text=True, errors="replace", timeout=60, env=env())
                if r.returncode != 0:
                    bad.append((cc, f"its -fsanitize=address program does not run (exit {r.returncode}: {r.stderr.strip()[:200]})"))
            except (OSError, subprocess.TimeoutExpired) as e:
                bad.append((cc, f"the probe did not finish ({e})"))
    return bad


def compilers():
    """Every compiler of BUILDS, or the run stops: a truth taken from fewer builds is a weaker one that says the
    same words. Each one is asked once per process to build, link and run an empty program under the truth's
    flags, so a machine without a runtime stops here in one line, not on every program it judges."""
    global PROBED
    if PROBED is None:
        bad = probe()
        if bad:
            sys.exit("✗ truth by execution builds every program with " + " and ".join(cc for cc, _ in BUILDS) + ", and "
                     + "; ".join(f"{cc}: {why}" for cc, why in bad) + " (tools/asan_truth.py)")
        PROBED = [cc for cc, _ in BUILDS]
    return PROBED


RUNTIMES, RUNTIMES_LOCK = {}, threading.Lock()   # {what the object is made of: its path, or None where it does not build}
WHOLE, UNITS = [], []                            # the builds made whole, and those made with the runtime's object
SCRATCH = None


def runtime_object(cc, flags, include, prefix, says):
    """The runtime as an object of its own, for a program whose C begins with @prefix, the text through its include of
    the runtime; None where it does not build. @says: what the headers of @include hold (tools/pch.py, runtime)."""
    global SCRATCH
    key = (cc, tuple(flags), include, says, prefix)
    with RUNTIMES_LOCK:
        if key not in RUNTIMES:
            if SCRATCH is None:
                SCRATCH = tempfile.TemporaryDirectory(prefix="blitz_truth_runtime.")   # gone when this process ends
            c = os.path.join(SCRATCH.name, f"rt{len(RUNTIMES)}.c")
            with open(c, "w") as fh:
                fh.write(prefix)
            try:
                p = held([cc, *flags, *UNIT[cc], *UNIT_RUNTIME[cc], "-DBLITZ_UNIT_RUNTIME", f"-I{include}", "-c", c, "-o", c[:-2] + ".o"], 300)
                RUNTIMES[key] = c[:-2] + ".o" if p.returncode == 0 else None
            except subprocess.TimeoutExpired:
                RUNTIMES[key] = None
        return RUNTIMES[key]


def build(c_file, exe, includes=(), libs=("-lm", "-lpthread"), debug="-g", timeout=300, cwd=None, setup=None, headers=None):
    """The program built every way, ([(compiler, executable)], None); or (None, why) when a build
    fails, naming its compiler. @debug is the debug-information level only: it changes no check. (DWARF 4: in a DWARF 5
    table whose first two files differ, as a program's without its runtime do, binutils' addr2line 2.42 names one for the
    other, and what reads a report's stack looks for a line of the program.) @headers, a
    directory of the caller's own scratch: where the header of the runtime, in the first of @includes, is precompiled
    for the compilers of PRECOMPILED (tools/pch.py)."""
    compilers()
    # Here, not at the top: the check of the runner's image runs --probe with this file alone.
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import pch
    prefix = pch.prefix_of(c_file) if includes else None
    exes = []
    for cc, opts in BUILDS:
        path = f"{exe}.{cc}"
        flags = [*opts, *FLAGS, *(("-gdwarf-4",) if debug != "-g0" else ()), debug]

        def made(argv):
            p = held([cc, *argv], timeout, cwd=cwd, text=True, errors="replace", preexec_fn=setup)
            return None if p.returncode == 0 else f"{cc}: " + (p.stderr.strip().splitlines() or [f"exit {p.returncode}"])[0][:300]

        def compiled(more, first):
            with_pch = pch.args("lc-model", cc, includes[0], headers, c_file, [*flags, *more], includes[1:]) if headers and cc in PRECOMPILED else []
            return made([*flags, *more, *with_pch, *(f"-I{i}" for i in includes), *first, c_file, "-o", path, *libs])

        try:
            runtime = runtime_object(cc, flags, os.path.abspath(includes[0]), prefix, pch.runtime(includes[0])) if prefix else None
            # (The runtime's object first: its constructors run before the program's, as in one unit.)
            if runtime and compiled([*UNIT[cc], "-DBLITZ_UNIT_PROGRAM"], [runtime]) is None:
                UNITS.append(cc)
            else:
                WHOLE.append(cc)
                why = compiled([], [])
                if why:
                    return None, why
        except subprocess.TimeoutExpired:
            return None, f"{cc}: no end in {timeout} s"
        exes.append((cc, path))
    return exes, None


def remove(exes):
    """The builds' executables, deleted: a tool that builds many programs into one directory keeps
    one program's builds at a time (a temporary directory is often memory)."""
    for _, path in exes or ():
        try:
            os.remove(path)
        except FileNotFoundError:
            pass


def env(extra="", base=None, **more):
    """The environment a build is run in: @base (os.environ by default) with ASAN_OPTIONS, plus
    @extra options (a run's memory cap, say) and @more variables."""
    e = dict(os.environ if base is None else base)
    e["ASAN_OPTIONS"] = ASAN_OPTIONS + (":" + extra if extra else "")
    e.update(more)
    return e


def run_one(exe, cwd, timeout, run_env=None, stdin=None, setup=None):
    """(returncode, stdout, stderr); returncode None past @timeout seconds."""
    try:
        p = held([exe], timeout, input=stdin, cwd=cwd, env=run_env or env(), text=True, errors="replace", preexec_fn=setup)
    except subprocess.TimeoutExpired:
        return None, "", ""
    return p.returncode, p.stdout, p.stderr


def starts_task(c_file):
    """Whether the program's C starts a task: a function of the program, or one of std/ it uses."""
    with open(c_file, errors="replace") as fh:
        return "blitz_spawn(" in fh.read()


def never_ran(runs):
    """Why @runs, the runs (compiler, returncode, stdout, stderr) of a program that starts a task, show nothing of one:
    no task began in any of them, or none did of a `spawn` that made one. None when each `spawn` that was reached has
    one that began."""
    said = {"begun": set(), "dropped": set()}
    for r in runs:
        for how, at in TASK_SAID.findall(r[3]):
            said[how].add(at)
    lost = sorted(said["dropped"] - said["begun"])
    if lost:
        return f"in each of its {len(runs)} runs the task started at {', '.join(lost)} was dropped before its first line"
    return None if said["begun"] else f"in none of its {len(runs)} runs did it start a task, and its C can"


# EVIDENCE(memint-truth): one build whose run reports makes the verdict
def judge(exes, reports, clean, cwd, timeout, run_env=None, stdin=None, setup=None, runner=None, c_file=None):
    """THE RULE, over the builds of one program run on one input: ("report", run, runs) for the
    first build whose run @reports reads freed memory, the later builds not run; else ("clean",
    the first build's run, runs) when every run is @clean; else ("other", the first run that is
    neither, runs). A run is (compiler, returncode or None past @timeout, stdout, stderr), or what
    @runner(compiler, executable) returns for one, a tuple that begins with the compiler; @reports
    and @clean read one; runs is every run made, in order.

    With @c_file, the program's C, one that starts a task is run each way of TASK_RUNS, and the runs with its tasks
    held are made in every build at once, for they mostly wait. (Not with a @runner, whose runs are its own.)"""
    tasks = c_file is not None and starts_task(c_file)
    made = []

    def one(cc, exe, how=None):
        if runner:
            return runner(cc, exe)
        e = dict(run_env or env(), **({"BLITZ_TASK_RUN": how} if how else {}))
        return (cc, *run_one(exe, cwd, timeout, e, stdin, setup))

    for cc, exe in exes:
        made.append(one(cc, exe, TASK_RUNS[0] if tasks else None))
        if reports(made[-1]):
            return "report", made[-1], made
    for how in TASK_RUNS[1:] if tasks else ():
        with ThreadPoolExecutor(len(exes)) as ex:
            held = list(ex.map(lambda x: one(*x, how), exes))
        made += held
        bad = next((r for r in held if reports(r)), None)
        if bad:
            return "report", bad, made
    other = next((r for r in made if not clean(r)), None)
    return ("other", other, made) if other else ("clean", made[0], made)


# ── Self-test: the program of #1372 ─────────────────────────────────────────
# A field is written, a call whose struct result is stored frees the node, the
# field is read: gcc -O0 leaves the last read unchecked.
GAP = r"""#include <stdlib.h>
#include <stdio.h>
struct N { long v; };
struct S { const char* p; long n; };
static void (*fp)(void*);
static void rel(void* p) { FREE }
struct S host(void** pp) { fp(*pp); struct S s = { "a", 1 }; return s; }
int main(void) {
    struct N* n = malloc(sizeof *n);
    fp = rel;
    n->v = 7;
    void* q = n;
    struct S s = host(&q);
    printf("%ld\n", n->v);
    return 0;
}
"""


def freed(r):
    return "heap-use-after-free" in r[3]


# ── Self-test: the runtime in an object of its own ("THE RUNTIME IS COMPILED ONCE") ─────────────
UNIT_PROGRAM = r"""#include <preamble.h>
typedef struct { i64 n; string s; } Row;
static Row* row(Arena* a, i64 n) {
    Row* r = (Row*)arena_alloc_aligned(a, sizeof(Row), _Alignof(Row));
    r->n = n; r->s = String_lit("x");
    return r;
}
static string said(Arena* a, Row r) { if (r.n > 9) Arena_reset(a); return r.s; }
int main(void) {
    Arena made = Arena_new(4096);
    Arena* a = &made;
    Row* r = row(a, 7);
    string t = said(a, *r);
    printf("%ld %ld\n", (long)__BLZ_SLEN(t), (long)r->n);
    Arena_destroy(a);
    return 0;
}
"""
FEWEST = 60   # the functions of the runtime that program has to reach for the comparison to say something


def functions(asm, names):
    """{function: its instructions}, of a compiler's assembly: labels numbered as they come, strings and locals by no
    number, a renamed function under its C name (@names)."""
    out, cur = {}, None
    known = set(re.findall(r"^\s*\.type\s+([\w.$]+),\s*@function", asm, re.M))
    for line in asm.splitlines():
        m = re.match(r"^([\w.$]+):", line)
        if m and m[1] in known:
            cur = out.setdefault(names.get(m[1], m[1]), [])
            labels = {}
            continue
        if re.match(r"^\s*\.size\s", line):
            cur = None
        line = re.sub(r"\s*#.*$", "", line).strip()
        # (endbr64: a target of an indirect call, which a function another object may name is.)
        if cur is None or not line or line == "endbr64" or re.match(r"\.(cfi|p2align|loc|file|section|text|align|globl|type|weak|hidden)", line):
            continue
        # How many globals an object has, in the two functions that hand them to the sanitizer: not a check.
        if re.match(r"movl\s+\$\d+, %esi$", line) and "_sub_" in "".join(k for k, v in out.items() if v is cur):
            continue
        line = line.replace("@PLT", "")
        line = re.sub(r"\.L[\w.$]+", lambda m: labels.setdefault(m[0], f"L{len(labels)}"), line)
        line = re.sub(r"\b([A-Za-z_]\w*)\.\d+\b", r"\1", line)
        line = re.sub(r"\.str\.\d+\b", ".str", line)
        cur.append(re.sub(r"\b__blitz_\w+", lambda m: names.get(m[0], m[0]), re.sub(r"\s+", " ", line)))
    return out


def compared(d, include):
    """[what is wrong], and what to say, of a program built whole and against the runtime's object by each compiler."""
    bad, says = [], []
    with open(os.path.join(include, "preamble_unit_names.h")) as fh:
        names = {new: old for old, new in re.findall(r"#pragma redefine_extname (\w+) (\w+)", fh.read())}
    c, rt = os.path.join(d, "unit.c"), os.path.join(d, "unit_rt.c")
    with open(c, "w") as fh:
        fh.write(UNIT_PROGRAM)
    with open(rt, "w") as fh:
        fh.write(UNIT_PROGRAM.splitlines(True)[0])
    for cc, opts in BUILDS:
        # What clang leaves unchecked because it sees the callee's body is checked where it doesn't: more, never less.
        flags = [*opts, *FLAGS, f"-I{include}", *(("-mllvm", "-asan-use-stack-safety=0") if cc == "clang" else ())]

        def asm(src, *more):
            p = subprocess.run([cc, *flags, *more, "-S", src, "-o", "-"], capture_output=True, text=True, errors="replace", timeout=300)
            if p.returncode:
                bad.append(f"✗ self-test: {cc} doesn't compile {os.path.basename(src)} {' '.join(more)}: {next((l for l in p.stderr.splitlines() if 'error' in l), '?')[:200]}")
            return functions(p.stdout, names)

        before = len(bad)
        whole = asm(c)
        apart = {**asm(rt, *UNIT[cc], *UNIT_RUNTIME[cc], "-DBLITZ_UNIT_RUNTIME"), **{k: v for k, v in asm(c, *UNIT[cc], "-DBLITZ_UNIT_PROGRAM").items() if "_sub_" not in k}}
        if len(bad) > before:
            continue
        # (The two that register globals are each object's own.)
        ours = [k for k in whole if "_sub_" not in k and not k.startswith(("asan.", "_GLOBAL_"))]
        odd = [k for k in ours if whole[k] != apart.get(k)]
        if odd:
            diff = [x for x in difflib.unified_diff(whole[odd[0]], apart.get(odd[0], []), "whole", "apart", lineterm="", n=0)][2:8]
            bad.append(f"✗ self-test: by {cc}, {len(odd)} of {len(ours)} functions are other code with the runtime in an object of its own, the first {odd[0]}: {' | '.join(diff) or 'it is in neither object'}")
        if len(ours) < FEWEST:
            bad.append(f"✗ self-test: the program compared by {cc} has {len(ours)} functions, fewer than {FEWEST}: it compares nothing")
        unchecked = functions(subprocess.run([cc, *[f for f in flags if "address" not in f and "stack-safety" not in f and f != "-mllvm"], "-S", c, "-o", "-"],
                                             capture_output=True, text=True, errors="replace", timeout=300).stdout, names)
        if unchecked.get("row") == whole.get("row"):
            bad.append(f"✗ self-test: by {cc}, a function with no check reads as the same code as one with them: the comparison can't see a check go")
        says.append(f"{len(ours)} by {cc}")
    return bad, ", ".join(says)


def self_test():
    msgs = held_proved()
    with tempfile.TemporaryDirectory() as d:
        for name, body, want in (("gap", "free(p);", "report"), ("control", "(void)p;", "clean")):
            c = os.path.join(d, name + ".c")
            with open(c, "w") as fh:
                fh.write(GAP.replace("FREE", body))
            exes, why = build(c, os.path.join(d, name), libs=())
            if exes is None:
                msgs.append(f"✗ self-test: #1372's {name} program does not build: {why}")
                continue
            kind, r, _ = judge(exes, freed, lambda r: r[1] == 0, d, 60)
            if kind != want:
                msgs.append(f"✗ self-test: #1372's {name} program is judged {kind}, not {want} "
                            f"({r[0]}: exit {r[1]}: {(r[3].strip().splitlines() or [''])[0][:160]})")
            if name == "gap":
                alone = {cc: freed((cc, *run_one(exe, d, 60))) for cc, exe in exes}
                seen = ", ".join(f"{cc} {'reports it' if v else 'misses it'}" for cc, v in alone.items())
        odd, same = compared(d, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "lib"))
        msgs += odd
    if msgs:
        print("\n".join(msgs))
        return 1
    print(f"✓ truth by execution: #1372's program, a field read after a call whose struct result is stored, is"
          f" reported by the rule ({seen}), and its twin that frees nothing runs clean on every build")
    print("✓ truth by execution: what is stopped at its limit is stopped with every process it started")
    print(f"✓ truth by execution: with the runtime in an object of its own, each function is the code it is in a program built whole ({same})")
    return 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--probe"]:
        # What .github/runner/check_image.sh asks of the runner image: can every compiler of BUILDS build a program
        # the truth runs, without anything else of the repository.
        bad = probe()
        for cc, why in bad:
            print(f"✗ {cc}: {why}")
        if not bad:
            print(f"✓ truth by execution: {', '.join(cc for cc, _ in BUILDS)} each build, link and run -fsanitize=address")
        sys.exit(1 if bad else 0)
    if sys.argv[1:] != ["--self-test"]:
        sys.exit("usage: tools/asan_truth.py --self-test | --probe")
    sys.exit(self_test())
