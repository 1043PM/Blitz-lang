#!/usr/bin/env python3
"""Runs a command, and stops it with every process it started when another command says so.

    whole_tree.py --every <seconds> --until <command> -- <command...>

<command> is asked every <seconds>, and an exit of 0 stops the run: this ends with 75, and no process that the run
started is left, whatever group or session it put itself in. A run that ends by itself gives its own exit (128 and the
signal, where one killed it), and what it left running is left; so does one that ends while <command> is asked. A 75 of
its own reads as a run that was stopped: who calls this sees to it that there is none. A SIGTERM or an interrupt stops the run too.

HOW. This process asks the kernel to be the one that orphans are handed to (PR_SET_CHILD_SUBREAPER), so each process the
run started is below it for as long as it lives. They are asked to end, given GRACE seconds, and then killed, until a
look at /proc finds none.

Usage: whole_tree.py --self-test
"""
import ctypes
import os
import signal
import subprocess
import sys
import tempfile
import time

STOPPED = 75        # EX_TEMPFAIL: it did not finish, and may be asked again
GRACE = 10
PR_SET_CHILD_SUBREAPER = 36


def below(root):
    """The processes below @root that have not ended."""
    parent, state = {}, {}
    for name in os.listdir("/proc"):
        if name.isdigit():
            try:
                with open(f"/proc/{name}/stat") as fh:
                    # The name in parentheses may hold anything, a parenthesis too.
                    state[int(name)], parent[int(name)] = fh.read().rsplit(")", 1)[1].split()[:2]
            except OSError:
                pass            # it ended while this looked
    found, ring = set(), {root}
    while ring:
        ring = {p for p, q in parent.items() if int(q) in ring} - found
        found |= ring
    return {p for p in found if state[p] != "Z"}


def reap_orphans(child):
    """Takes the status of the orphans that have ended, and leaves @child's for who waits for it."""
    try:
        while (e := os.waitid(os.P_ALL, 0, os.WEXITED | os.WNOHANG | os.WNOWAIT)) and e.si_pid != child:
            os.waitpid(e.si_pid, 0)
    except ChildProcessError:
        pass


def reap():
    """Takes the status of each child that has ended: the run's own, and orphans handed to this process."""
    try:
        while os.waitpid(-1, os.WNOHANG)[0]:
            pass
    except ChildProcessError:
        pass


def stop(grace=GRACE):
    """Ends every process below this one."""
    sign, until = signal.SIGTERM, time.monotonic() + grace
    while left := below(os.getpid()):
        for p in left:
            try:
                os.kill(p, sign)
            except ProcessLookupError:
                pass
        # Asked once and then waited for; past the time, killed as often as it takes: a fork may outrun one look.
        while time.monotonic() < until and below(os.getpid()):
            time.sleep(0.05)
            reap()
        sign = signal.SIGKILL
        time.sleep(0.01)
        reap()


def says(until):
    """Whether @until says to stop. No answer in a minute is a no: the run goes on."""
    try:
        return subprocess.run(until, shell=True, stdin=subprocess.DEVNULL, timeout=60).returncode == 0
    except subprocess.TimeoutExpired:
        return False


class Asked(Exception):
    """This process was asked to end."""


def asked(number, _):
    raise Asked(number)


def run(argv, every, until, grace=GRACE):
    if ctypes.CDLL(None, use_errno=True).prctl(PR_SET_CHILD_SUBREAPER, 1, 0, 0, 0) != 0:
        sys.exit("✗ whole_tree: the kernel does not hand this process the orphans of what it runs")
    signal.signal(signal.SIGTERM, asked)
    signal.signal(signal.SIGINT, asked)
    child = subprocess.Popen(argv)
    try:
        while True:
            try:
                rc = child.wait(every)
                return rc if rc >= 0 else 128 - rc
            except subprocess.TimeoutExpired:
                reap_orphans(child.pid)
                # The answer may take a minute, and what ended in it has its own exit, a finding perhaps.
                if says(until) and child.poll() is None:
                    stop(grace)
                    return STOPPED
    except Asked as e:
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        signal.signal(signal.SIGINT, signal.SIG_IGN)
        stop(grace)
        return 128 + e.args[0]


def self_test():
    """The run in each of its ends, by this file as a workflow starts it."""
    bad, mark = [], f"whole_tree_{os.getpid()}"

    def left():
        """The processes that hold this test's mark in their environment."""
        out = []
        for name in filter(str.isdigit, os.listdir("/proc")):
            try:
                with open(f"/proc/{name}/environ", "rb") as fh:
                    if b"WHOLE_TREE_TEST=" + mark.encode() + b"\0" in fh.read() and int(name) != os.getpid():
                        with open(f"/proc/{name}/cmdline") as cl:
                            out.append((int(name), cl.read().replace("\0", " ")))
            except OSError:
                pass
        return out

    def ends(script, until, sent=None):
        with tempfile.TemporaryFile() as out:           # a pipe would wait for what is left running
            p = subprocess.Popen([sys.executable, os.path.abspath(__file__), "--grace", "0.3", "--every", "0.3", "--until", until, "--", "bash", "-c", script],
                                 env=dict(os.environ, WHOLE_TREE_TEST=mark), stdout=out, stderr=subprocess.STDOUT)
            if sent:
                time.sleep(0.5)
                p.send_signal(sent)
            try:
                p.wait(30)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
            out.seek(0)
            return p.returncode, out.read().decode()
    # A child, one of its own session whose parent is gone, one that does not hear a SIGTERM, and one that starts others as it is asked to end.
    tree = ("sleep 97 & (setsid sleep 98 &) ; bash -c 'trap \"\" TERM; while :; do sleep 0.1; done' & "
            "bash -c 'trap \"setsid sleep 99 &\" TERM; while :; do sleep 0.1; done' & wait")
    for what, script, until, sent, want in (
            ("ends by itself", "echo said; exit 3", "false", None, 3),
            ("is killed", "kill -9 $$", "false", None, 137),
            ("ends while its question is asked", "sleep 0.6; echo said; exit 3", "sleep 1", None, 3),
            ("goes on while nobody asks for the machine", "sleep 0.7; exit 4", "false", None, 4),
            ("is stopped", tree, "true", None, STOPPED),
            ("is stopped by a cancellation", tree, "false", signal.SIGTERM, 143)):
        got, said = ends(script, until, sent)
        if got != want or (want == 3) != ("said" in said):
            bad.append(f"a run that {what} ends with {got}, not {want}: {said[:300]}")
        time.sleep(0.2)
        for pid, line in left():
            bad.append(f"a run that {what} leaves {line}")
            os.kill(pid, signal.SIGKILL)
    for b in bad:
        print(f"✗ whole_tree self-test: {b}")
    if not bad:
        print("✓ whole_tree self-test: a run gives its own exit, and one that is stopped leaves no process, in whatever session")
    return 1 if bad else 0


def main(argv):
    if argv == ["--self-test"]:
        return self_test()
    given = {}
    while argv and argv[0] in ("--every", "--until", "--grace") and len(argv) > 1:
        given[argv[0]], argv = argv[1], argv[2:]
    if argv[:1] != ["--"] or len(argv) < 2 or not {"--every", "--until"} <= set(given):
        sys.exit(__doc__)
    return run(argv[1:], float(given["--every"]), given["--until"], float(given.get("--grace", GRACE)))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
