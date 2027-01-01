#!/usr/bin/env python3
"""Whether build/blz_run is `blz run` to whoever starts it: both launchers, side by side.

    tools/run/same.py                       each thing a script or the suite reads of `blz run`
    tools/run/same.py --corpus [--one-unit] [--json] [--release] [file.blz...]
                                            every program of rosetta/, examples/ and test/, run by both

Compared are the status or the signal, stdout, stderr, the line of BLITZ_UNITS_LOG, build/user_output.c and
what is left in build/. Each launcher has a checkout, a cache and a working folder of its own. This file goes when
the shell's `run` does.
"""
# own tree: it makes a tree for each run, and blitz.sh and bin/blz name the one they lie in.
import concurrent.futures
import glob
import json
import os
import pty
import re
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import termios
import time

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BLITZC = os.environ.get("BLITZC") or f"{REPO}/build/blitzc"
SHELL, DRIVER = "shell", "driver"
LIMIT = 60


class Launcher:
    units = "1"

    def __init__(self, root, which, whole):
        self.which, self.home, self.log = which, f"{root}/{which}", f"{root}/{which}.log"
        self.cwd, self.cache = self.home if whole else f"{root}/{which}.cwd", f"{root}/{which}.cache"
        os.makedirs(self.home)
        os.makedirs(self.cwd, exist_ok=True)
        if whole:
            subprocess.run(f"git ls-files -z | tar -c --null -T - | tar -x -C '{self.home}'", shell=True, cwd=REPO, check=True)
        else:
            for d in ("lib", "std", "tools", "blitz.sh"):
                os.symlink(f"{REPO}/{d}", f"{self.home}/{d}")
            os.unlink(f"{self.home}/blitz.sh")
            shutil.copy(f"{REPO}/blitz.sh", self.home)
        os.makedirs(f"{self.home}/build", exist_ok=True)
        os.symlink(os.path.abspath(BLITZC), f"{self.home}/build/blitzc")
        os.symlink(f"{REPO}/build/blz_run", f"{self.home}/build/blz_run")

    def environment(self):
        env = {k: v for k, v in os.environ.items() if not k.startswith(("BLITZ", "BLZ"))}
        env.update(BLITZ_UNITS=self.units, BLITZ_UNIT_CACHE=self.cache, BLITZ_UNITS_LOG=self.log)
        env["BLITZ_RUN"] = self.which
        return env

    def run(self, args, stdin="", when=None, command="run"):
        """What `blz run <args>` gave, or another command. `when`: (signal, whether to the group), sent when the program has printed a line."""
        c = f"{self.home}/build/user_output.c"
        if command == "test" and args:
            c = f"{self.home}/build/test_c/{args[0].removesuffix('.blz')}.single.c"
        for f in (self.log, c):
            if os.path.exists(f):
                os.unlink(f)
        before = self.built()
        p = subprocess.Popen(["bash", f"{self.home}/blitz.sh", command, *args], cwd=self.cwd, env=self.environment(), stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
        first = b""
        if when:
            first = p.stdout.readline()
            time.sleep(0.2)
            (os.killpg if when[1] else os.kill)(p.pid, when[0])
        try:
            out, err = p.communicate(stdin.encode(), timeout=LIMIT)
        except subprocess.TimeoutExpired:
            subprocess.run(["pkill", "-KILL", "-s", str(p.pid)])
            p.communicate()
            return ("it did not end",)
        text = b""
        if os.path.exists(c):
            with open(c, "rb") as f:
                text = f.read()
        left = sorted(re.sub(r"\d+", "N", f) for f in self.built() - before - {"pch"})
        return (p.returncode, self.plain(first + out), self.plain(err), self.logged(command), self.plain(text), left)

    def built(self):
        """What stands in the folder of the builds, and in the programs' own."""
        programs = f"{self.home}/build/programs"
        return {*os.listdir(f"{self.home}/build"), *(f"programs/{f}" for f in (os.listdir(programs) if os.path.isdir(programs) else ()))}

    def toolchain(self):
        """What each name of the build's folder leads to: no program has a name there, whatever it is called."""
        return {f: os.path.realpath(f"{self.home}/build/{f}") for f in os.listdir(f"{self.home}/build")}

    def plain(self, text):
        """`text` with this launcher's folders, and the process in the name of a file of its own, taken out."""
        text = text.decode(errors="replace").replace(self.cwd, "CWD").replace(self.home, "HOME")
        text = re.sub(r"/build/programs/\.[0-9a-f]{32}-\d+-\d+-\d+/user_output\.c", "/build/user_output.PID.c", text)
        return re.sub(r"(user_output|user_gcc|\.stop|\.single|\.run)\.\d+", r"\1.PID", text)

    def logged(self, command):
        """The line of the log, its names in one order: which unit was missed first is not said by the build. (Of `test` only
        how many units: this one takes what `run` compiled of the same text, and the shell's compiles it again.)"""
        if not os.path.exists(self.log):
            return ""
        with open(self.log, encoding="utf-8") as f:
            said = f.read().replace(self.cwd, "CWD")
        m = re.fullmatch(r"(\d+ units, compiled: )(.*?)(; the runtime)?\n", said)
        return f"{m[1]}{'' if command == 'test' else sorted(m[2].split(', '))}{m[3]}" if m else said


NAMES = ("status", "stdout", "stderr", "log", "user_output.c", "build/")


def differ(a, b):
    if len(a) != len(b):
        return [f"{a[:1]} and {b[:1]}"]
    return [f"{n}: {str(x)[-300:]!r}\n           and {str(y)[-300:]!r}" for n, x, y in zip(NAMES, a, b) if x != y]


SPIN = 'fn main()\n    println("up")\n    Stdout.flush()?\n    loop\n        sleep(1)\n    end\nend\n'
CATCHES = '''import "std/os.blz"
allow env, proc, time, stdio
fn main()
    OS.catchInterrupt()?
    println("up")
    Stdout.flush()?
    loop
        const by: i64 = OS.interruptedBy()
        if by != 0
            println(f"cleaned up after {by}")
            return
        end
        sleep(1)
    end
end
'''
LATER = '''import "std/process.blz"
allow proc exec("/bin/sh")
allow proc exec("/usr/bin/sleep")
allow stdio
fn main()
    println("one")
    Stdout.flush()?
    mut c: Command = Command.new(ambient, "/bin/sh")
    c.arg("-c")
    c.arg("(sleep 0.4; echo later) &")
    const p: Process = c.start(ambient)?
    p.wait()?
end
'''
# What the suite says of each of these, by its worker.
SUITE = {"good": "pass", "tests": "FAIL", "judged": "pass", "misjudged": "FAIL", "unjudged": "pass", "status": "FAIL", "crash": "FAIL", "refused": "FAIL", "later": "pass",
         "too_late": "FAIL", "leads_nowhere": "FAIL", "locked": "FAIL", "a_folder": "FAIL"}
PROGRAMS = {
    "plain.blz": 'fn main()\n    println("out")\n    eprintln("err")\nend\n',
    "status.blz": "fn main()\n    exit(3)\nend\n",
    "stops.blz": 'fn third(v: *Vec<i64>) -> i64\n    return v[2]\nend\nfn main()\n    mut v: Vec<i64> = Vec.new(ambient, 2)\n    v.push(1)\n    println("before")\n    println(third(&v))\nend\n',
    "crash.blz": 'import "std/os.blz"\nfn main()\n    println("before")\n    OS.exitBySignal(11)\nend\n',
    "ended.blz": 'import "std/os.blz"\nfn main()\n    OS.exitBySignal(15)\nend\n',
    "refused.blz": "fn main()\n    const n: i64 = \"text\"\n    println(n)\nend\n",
    "late.blz": "fn f() -> string\n    return f\"{1}\"\nend\nfn main()\n    println(f())\nend\n",
    "bad_c.blz": '@extern(header: "bad.h")\nfn bad(a: i64) -> i64 performs unsafe\nend\nfn main()\n    println(bad(1))\nend\n',
    "bad.h": "static long bad(long a) { return a +; }\n",
    "words.blz": 'import "std/os.blz"\nfn main()\n    println(OS.argCount())\n    println(OS.getArg(ambient, 0))\n    println(OS.getenv(ambient, "BLITZ_TRACE_FILE"))\nend\n',
    "reads.blz": "fn main()\n    println((Stdin.readLine(ambient, 100)?).length)\nend\n",
    "machine.blz": "machine Door\n    state Shut\n    state Open terminal\n    on open: Shut -> Open\nend\nfn main()\n    mut d: Door = Door { state: Door.Shut }\n    d.open()?\n    println(\"opened\")\nend\n",
    "tests.blz": 'fn half(n: i64) -> i64\n    require n % 2 == 0\n    return n / 2\nend\ntest "halves"\n    assertEq(half(4), 2)?\nend\ntest "of three"\n    println("said")\n    assertEq(half(3), 1)?\nend\n',
    "good.blz": 'test "adds"\n    assertEq(1 + 1, 2)?\nend\n',
    "slow.blz": 'import "std/os.blz"\ntest "sleeps"\n    sleep(5000)\nend\n',
    "judged.blz": 'fn main()\n    println("one")\n    println("two")\nend\n',
    "golden/judged.out": "one\ntwo\n",
    "misjudged.blz": 'fn main()\n    println("one")\n    println("three")\nend\n',
    "golden/misjudged.out": "one\ntwo\n",
    "unjudged.blz": '// NO-GOLDEN: for the comparison\nfn main()\n    println("one")\nend\n',
    "golden/unjudged.out": "two\n",
    "floods.blz": 'fn main()\n    for i in 0 .. 100000\n        println(i)\n    end\n    exit(3)\nend\n',
    # The program has ended when the one that it started prints.
    "later.blz": LATER,
    "golden/later.out": "one\nlater\n",
    "too_late.blz": LATER,
    "golden/too_late.out": "one\n",
    "leads_nowhere.blz": 'fn main()\n    println("one")\nend\n',
    "locked.blz": 'fn main()\n    println("one")\nend\n',
    "golden/locked.out": "two\n",
    "a_folder.blz": 'fn main()\n    println("one")\nend\n',
    "golden/a_folder.out/x": "",
    "spin.blz": SPIN,
    "catches.blz": CATCHES,
}
# A word that JSON can't hold as it is, with every byte of an argument that it has to escape.
HARD = 'a "quoted" \\ word' + "".join(map(chr, range(1, 32)))
# The arguments, what stands on stdin, and the status.
CASES = [("plain.blz", "", 0), ("plain.blz", "", 0), ("status.blz", "", 3), ("stops.blz", "", 1), ("crash.blz", "", 139), ("ended.blz", "", 143), ("refused.blz", "", 1),
         ("late.blz", "", 1), ("bad_c.blz", "", 1), ("words.blz", "", 0), ("reads.blz", "four\n", 0), ("machine.blz --trace=machines", "", 0),
         ("machine.blz --trace=machines --trace-file=t.txt", "", 0), ("", "", 1), ("nowhere.blz", "", 1), ("plain.blz stops.blz", "", 1),
         ("plain.blz --no-such-flag", "", 1), ("--json", "", 1), ("plain.blz stops.blz --json", "", 1), ("--json refused.blz", "", 1), ("bad_c.blz --json", "", 1),
         ("plain.blz --json", "", 0), (["plain.blz", HARD, "--json"], "", 1), (["plain.blz", HARD], "", 1), ("stops.blz --release", "", 1), ("words.blz --release", "", 0)]
TESTS = [("good.blz", 0), ("tests.blz", 1), ("judged.blz", 0), ("misjudged.blz", 1), ("unjudged.blz", 0), ("status.blz", 3), ("crash.blz", 139), ("stops.blz", 1),
         ("refused.blz", 1), ("bad_c.blz", 1), ("slow.blz --timeout=1", 1), ("good.blz --timeout=0", 1), ("good.blz --timeout=x --json", 1), ("good.blz --timeout=60", 0),
         ("good.blz tests.blz", 1), ("nowhere.blz", 1), ("machine.blz --trace=machines --trace-file=t.txt", 0), ("good.blz --release", 0), ("later.blz", 0), ("too_late.blz", 1), ("leads_nowhere.blz", 1),
         ("locked.blz", 1), ("a_folder.blz", 1)]
# What came, to whom, and what `blz run` ends with. (A SIGTERM to the shell's alone leaves the program running, so there
# is nothing to compare there: this one passes it on.)
SIGNALS = [("spin.blz", signal.SIGINT, True, -2), ("spin.blz", signal.SIGTERM, True, -15), ("catches.blz", signal.SIGINT, True, 0)]


# The names of the build's own files and folders, each as the name of a program.
NAMESAKES = ("blz_run", "blitzc", "output.c", "user_output.c", "test_c", "pch", "programs")


def named_like_the_build(x):
    """What goes wrong when `x` runs and tests a program with the name of a file of the toolchain's."""
    wrong = []
    x.run(["judged.blz"])
    x.run(["judged.blz"], command="test")
    before = x.toolchain()
    for name in NAMESAKES:
        with open(f"{x.cwd}/{name}.blz", "w", encoding="utf-8") as f:
            f.write(f'fn main()\n    println("I am {name}")\nend\n')
        for command in ("run", "test"):
            got = x.run([f"{name}.blz"], command=command)
            if got[:2] != (0, f"I am {name}\n"):
                wrong.append(f"{command} {name}.blz: {got[:3]}")
            if x.toolchain() != before:
                wrong.append(f"{command} {name}.blz stands in the place of a file of the build's")
        got = x.run(["plain.blz"])
        if got[:2] != (0, "out\n"):
            wrong.append(f"after {name}.blz, plain.blz gives {got[:3]}")
            break
    return wrong


def write_programs(folder, names=None):
    """The programs in `folder`, each with its golden: one that leads nowhere, and one that nobody may read, among them."""
    for name, text in PROGRAMS.items():
        if names is None or re.sub(r"^golden/|\..*$", "", name) in names:
            os.makedirs(os.path.dirname(f"{folder}/{name}"), exist_ok=True)
            with open(f"{folder}/{name}", "w", encoding="utf-8") as f:
                f.write(text)
    os.symlink("nowhere", f"{folder}/golden/leads_nowhere.out")
    os.chmod(f"{folder}/golden/locked.out", 0)


def suite(x):
    """The line of each test that the suite of `x`, a whole checkout, runs, what it says under it, and what it ends with."""
    shutil.rmtree(f"{x.home}/test")
    os.makedirs(f"{x.home}/test/golden")
    write_programs(f"{x.home}/test", SUITE)
    for d in ("test", "test/golden"):
        for f in os.listdir(f"{x.home}/{d}"):
            if not f.startswith("golden"):
                os.rename(f"{x.home}/{d}/{f}", f"{x.home}/{d}/test_{f}")
    with open(f"{x.home}/build/only", "w", encoding="utf-8") as f:
        f.write("".join(f"test_{name}.blz\n" for name in SUITE))
    # How much memory a compile of the compiler takes, where it was measured (tools/fanout.sh): two tests at once ask for it.
    if os.path.exists(f"{BLITZC}.peak"):
        shutil.copy(f"{BLITZC}.peak", f"{x.home}/build/blitzc.peak")
    env = {**x.environment(), "BLITZ_TEST_JOBS": "2", "BLITZ_TEST_ONLY": f"{x.home}/build/only"}
    p = subprocess.run(["bash", f"{x.home}/blitz.sh", "test"], cwd=x.home, env=env, stdin=subprocess.DEVNULL,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=300)
    said = re.sub(r"\x1b\[\d+m", "", x.plain(p.stdout))
    return {m[2]: (m[1], m[0]) for m in re.finditer(r"^  (pass|FAIL) test_(\w+)\.blz.*\n(?:      .*\n)*", said, re.M)}, p.returncode, said


def named_by(x, pid, program):
    """Whether the launcher `pid` has given its own copy of `program` a name: blz_run in a folder of its own."""
    programs = f"{x.home}/build/programs"
    if x.which == "shell":
        return os.path.lexists(f"{programs}/.{program.removesuffix('.exe')}.run.{pid}{'.exe' if program.endswith('.exe') else ''}")
    return bool(glob.glob(f"{programs}/.*-{pid}-*/run.{program}"))


def end_between(x, words, program):
    """How often `blz <words>`, sent a Ctrl-C when the file that it is about to run has just been named, went on."""
    went_on = []
    for _ in range(8):
        p = subprocess.Popen(["bash", f"{x.home}/blitz.sh", *words], cwd=x.cwd, env=x.environment(), stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
        # (The launcher is the process itself: blitz.sh becomes it.)
        until = time.monotonic() + LIMIT
        while not named_by(x, p.pid, program) and p.poll() is None and time.monotonic() < until:
            pass
        os.killpg(p.pid, signal.SIGINT)
        try:
            p.communicate(timeout=1.5)
            if p.returncode != -signal.SIGINT:
                went_on.append(f"ended with {p.returncode}")
        except subprocess.TimeoutExpired:
            subprocess.run(["pkill", "-KILL", "-s", str(p.pid)])
            p.communicate()
            went_on.append("ran on")
    return [f"{len(went_on)} of 8: {sorted(set(went_on))}"] if went_on else []


def nobody_reads(x, command, ignored):
    """What a program that prints on ends with when who read its first line has gone, SIGPIPE `ignored` by who starts it or not, and what is left in build/."""
    before = x.built()
    was = signal.signal(signal.SIGPIPE, signal.SIG_IGN if ignored else signal.SIG_DFL)
    p = subprocess.Popen(["bash", f"{x.home}/blitz.sh", command, "floods.blz"], cwd=x.cwd, env=x.environment(), stdin=subprocess.DEVNULL,
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, restore_signals=False)
    signal.signal(signal.SIGPIPE, was)
    p.stdout.readline()
    p.stdout.close()
    p.wait(timeout=LIMIT)
    return p.returncode, sorted(f for f in x.built() - before if re.search(r"\d", f))


def on_a_terminal(x, words):
    """What `blz <words>` ends with and prints on a terminal whose background jobs may not write (`stty tostop`), or that it did not end."""
    pid, terminal = pty.fork()
    if pid == 0:
        t = termios.tcgetattr(1)
        t[3] |= termios.TOSTOP
        termios.tcsetattr(1, termios.TCSANOW, t)
        os.chdir(x.cwd)
        os.execvpe("bash", ["bash", f"{x.home}/blitz.sh", *words], x.environment())
    said, until = b"", time.monotonic() + 20
    while time.monotonic() < until:
        if select.select([terminal], [], [], 0.1)[0]:
            try:
                said += os.read(terminal, 65536)
            except OSError:
                break
    else:
        subprocess.run(["pkill", "-KILL", "-s", str(pid)])
        os.waitpid(pid, 0)
        os.close(terminal)
        return ("it did not end", x.plain(said))
    os.close(terminal)
    return (os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]), x.plain(said))


def outlives_its_terminal(x, command, nohup=False):
    """Whether spin.blz goes on when the terminal is closed whose first process is `blz <command>`: the kernel tells that one alone.
    With `nohup` before it, it has to: the hangup is ignored from the start. None: it never began."""
    kept = f"{x.cwd}/nohup.said"
    if nohup:
        open(kept, "w").close()
    pid, terminal = pty.fork()
    if pid == 0:
        os.chdir(x.cwd)
        line = ["bash", f"{x.home}/blitz.sh", command, "spin.blz"]
        if nohup:
            # (Its 3 is the terminal: closing one that nobody has open tells nobody.)
            line = ["bash", "-c", 'to=$1; shift; exec nohup "$@" 3<&0 > "$to" 2>&1', "nohup", kept, *line]
        os.execvpe("bash", line, x.environment())
    said, until = b"", time.monotonic() + LIMIT
    while b"up" not in said and time.monotonic() < until:
        if select.select([terminal], [], [], 0.1)[0]:
            said += os.read(terminal, 65536)
        if nohup:
            with open(kept, "rb") as f:
                said = f.read()
    os.close(terminal)
    until = time.monotonic() + (1 if nohup else 3)
    while time.monotonic() < until:
        if os.waitpid(pid, os.WNOHANG)[0]:
            # (It is gone, and so has to be all that it started.)
            return subprocess.run(["pkill", "-0", "-s", str(pid)], stdout=subprocess.DEVNULL).returncode == 0
        time.sleep(0.02)
    subprocess.run(["pkill", "-KILL", "-s", str(pid)])
    os.waitpid(pid, 0)
    return True if b"up" in said else None


def refusal_lacks(out):
    """What is wrong with a refusal under --json that names HARD, or nothing."""
    try:
        return "" if HARD in json.loads(out)["error"] else f"it lacks the word: {out}"
    except (ValueError, KeyError) as e:
        return f"{e}: {out}"


def cases(root):
    a, b = (Launcher(root, w, False) for w in (SHELL, DRIVER))
    bad = 0

    def judge(what, wrong):
        nonlocal bad
        bad += bool(wrong)
        for w in wrong:
            print(f"FAIL {what}: {w}")

    for x in (a, b):
        write_programs(x.cwd)
    for args, stdin, status in CASES:
        words = args.split() if isinstance(args, str) else args
        got = [x.run(words, stdin) for x in (a, b)]
        if HARD in words and "--json" in words:
            judge("the refusal of a hard word as JSON", [w for w in (refusal_lacks(g[1]) for g in got) if w])
        judge(f"run {args}", differ(*got) + ([] if got[1][0] == status else [f"it ended with {got[1][0]}, not {status}: {got[1][1:3]}"]))
    for args, status in TESTS:
        got = [x.run(args.split(), command="test") for x in (a, b)]
        if args == "crash.blz":
            # The shell's says it in the words of bash, with a line of blitz.sh.
            got = [(*g[:1], g[1].replace("  \x1b[31mFAIL crash.blz (ended by signal 11)\x1b[0m\n", ""), "", *g[3:]) for g in got]
        judge(f"test {args}", differ(*got) + ([] if got[1][0] == status else [f"it ended with {got[1][0]}, not {status}: {got[1][1:3]}"]))
    traces = [open(f"{x.cwd}/t.txt", encoding="utf-8").read() for x in (a, b)]
    judge("the trace's file", differ(traces[:1], traces[1:]) if traces[0] else ["it is empty"])
    for name, sig, group, status in SIGNALS:
        got = [x.run([name], when=(sig, group)) for x in (a, b)]
        judge(f"{sig.name} to {name}", differ(*got) + ([] if got[1][0] == status else [f"it ended with {got[1][0]}, not {status}"]))
    for name, status, said in (("spin.blz", -15, "up\n"), ("catches.blz", 0, "up\ncleaned up after 15\n")):
        got = b.run([name], when=(signal.SIGTERM, False))
        judge(f"SIGTERM to blz run alone, of {name}", [] if got[:2] == (status, said) else [f"{got[:3]}"])
    # As one unit, with the precompiled header that both keep.
    for x in (a, b):
        x.units = "0"
    for name in ("plain.blz", "stops.blz", "bad_c.blz"):
        judge(f"run {name}, one unit", differ(*(x.run([name]) for x in (a, b))))
    for x in (a, b):
        x.units = "1"
    for words, status in ((["run", "refused.blz"], 1), (["run", "bad_c.blz"], 1), (["test", "bad_c.blz"], 1), (["run", "plain.blz"], 0)):
        got = [on_a_terminal(x, words) for x in (a, b)]
        judge(f"{' '.join(words)} on a terminal", [f"{x.which}: {g}" for x, g in zip((a, b), got) if g[0] != status] or
              ([f"{got[0][1]!r}\n           and {got[1][1]!r}"] if got[0] != got[1] else []))
    for x in (a, b):
        judge(f"names of the build's own, by the {x.which}'s", named_like_the_build(x))
    for x in (a, b):
        judge(f"a Ctrl-C before the program, run by the {x.which}'s", end_between(x, ["run", "spin.blz"], "spin"))
        judge(f"a Ctrl-C before the program, tested by the {x.which}'s", end_between(x, ["test", "spin.blz"], "spin.exe"))
    for command in ("run", "test"):
        judge(f"{command} spin.blz whose terminal is closed", [f"by the {x.which}'s it runs on" for x in (a, b) if outlives_its_terminal(x, command) is not False])
        judge(f"nohup {command} spin.blz whose terminal is closed", [f"by the {x.which}'s it does not run on" for x in (a, b) if outlives_its_terminal(x, command, nohup=True) is not True])
    # (Under `test` it is the launcher that nobody reads, and it ends the program by reading it no more.)
    for command, ignored, status in (("run", False, 141), ("run", True, 3), ("test", False, 141), ("test", True, 3)):
        got = [nobody_reads(x, command, ignored) for x in (a, b)]
        judge(f"{command} floods.blz that nobody reads{', SIGPIPE ignored' * ignored}", [str(g) for g in got if g != (status, [])])
    both = [suite(Launcher(f"{root}/suite", w, True)) for w in (SHELL, DRIVER)]
    for name, verdict in SUITE.items():
        got = [s[0].get(name, ("nothing", s[2][-300:])) for s in both]
        judge(f"the suite's test_{name}.blz", ([] if got[0] == got[1] else [f"{got[0]}\n           and {got[1]}"]) + [f"it is {verdict}: {g}" for g in got if g[0] != verdict])
    n = len(SUITE) + 4 + 4 + len(CASES) + len(TESTS) + 5 + len(SIGNALS) + 2 + 4 + 2 + 4
    print(f"blz_run beside the shell's run: {n - bad} of {n} are the same")
    return bad


def corpus(root, flags, files):
    both = [Launcher(root, w, True) for w in (SHELL, DRIVER)]
    files = files or sorted(f for d in ("rosetta/**/*.blz", "examples/**/*.blz", "test/*.blz") for f in glob.glob(d, root_dir=both[0].home, recursive=True))
    bad, statuses, moving = 0, {}, []
    with concurrent.futures.ThreadPoolExecutor(2) as pool:
        def pair(f):
            return list(pool.map(lambda x: x.run([f, *flags]), both))
        for f in files:
            a, b = pair(f)
            statuses[a[0]] = statuses.get(a[0], 0) + 1
            if a != b and len(a) == len(b) and a[0] == b[0] and a[3:] == b[3:]:
                # A program that prints as its threads come, or a time: whether one launcher gives what the other gave.
                seen = [{a[1:3]}, {b[1:3]}]
                for _ in range(12):
                    if seen[0] & seen[1]:
                        break
                    for s, r in zip(seen, pair(f)):
                        s.add(r[1:3])
                moving.append(f)
                if seen[0] & seen[1]:
                    continue
            if a != b:
                bad += 1
                print(f"FAIL {f}: " + "\n       ".join(differ(a, b)), flush=True)
    print(f"{len(files)} programs{''.join(' ' + f for f in flags)}, {bad} not the same; they ended with {statuses}")
    print(f"{len(moving)} print otherwise from run to run, and what one launcher gave the other gave too: {' '.join(moving)}")
    return bad


def main(argv):
    # Whoever starts this in the background of a script, as the suite does, hands it SIGINT ignored, and what is
    # ignored stays so in every program that is started: a Ctrl-C would then reach nobody.
    signal.signal(signal.SIGINT, signal.default_int_handler)
    with tempfile.TemporaryDirectory(prefix="blitz-run-same.") as root:
        if "--one-unit" in argv:
            argv.remove("--one-unit")
            Launcher.units = "0"
        if argv[:1] == ["--corpus"]:
            return corpus(root, [a for a in argv[1:] if a.startswith("--")], [a for a in argv[1:] if not a.startswith("--")])
        return cases(root)


if __name__ == "__main__":
    sys.exit(1 if main(sys.argv[1:]) else 0)
