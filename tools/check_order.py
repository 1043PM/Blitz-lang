#!/usr/bin/env python3
"""
THE ORDER `blz check` RUNS ITS PHASES IN, read off what each costs and how
often each fails — not a list someone picked.

WHY. `blz check` stops at its first red phase (blitz.sh runs under `set -e`),
and the merge train's gate is `blz check`. A red gate costs the time until its
red phase ends, and a red batch is then bisected, gate after gate. So the order
of the phases is the cost of every red gate: on the train's gate logs of
2026-11-17..24, 16 of 29 red gates were red in lint-docs — a text check of
about a minute — reached only after the rebuild and the corpus compile, some
13 minutes in.

THE RULE. A phase that needs no compiler (tier `text`) runs before the rebuild;
the rebuild (tier `build`, the self-compile, the suite, and the merge train's
regeneration of generated files) runs next; every other phase (tier
`compiler`) after it, each after the phases it reads the output of (`after`).
Within a tier, the phase that runs next is the ready one with the highest
(reds + 1) / cost: Smith's rule, which minimizes the expected time to the
first red phase when a phase is red with a probability proportional to its
reds, and the +1 keeps a phase that has not failed yet ordered by its cost.
A phase others read the output of is worth what it opens as well: its score is
the best ratio over the group it heads — it, then greedily each dependent it
makes ready that raises the group's ratio (Sidney's decomposition for a
precedence order). Without that, the corpus compile, red in no gate itself,
would be put after every cheaper phase, and lint-stdlib, which reads it and
was red, behind it.
A text phase must also read no generated file: the train regenerates those
during the rebuild, so a text phase reading one would judge the stale copy.

THE NUMBERS (tools/check_order.tsv) are measured, and `--measure` measures
them again from the train's gate logs (the `merge-train-result` artifacts):
a phase's cost is its median seconds over the green gates' timing tables, and
its reds are the red gates whose last started phase it is — the last line of
the log that a phase's pattern matches, or the `▸ check phase:` banner
`blz check` prints before each phase. The order is computed afresh on every
run from the table, so a re-measured table re-orders `blz check` with no other
edit.

Usage:
  tools/check_order.py --plan                print the phase ids in run order
  tools/check_order.py --quick <seconds>     the ones `blz check --quick` runs: at
                                             most <seconds> each, no rebuild, and
                                             what they read
  tools/check_order.py --only <id,id>        the ones `blz check --only` runs: those,
                                             and what they read
  tools/check_order.py --measure <dir>       re-measure cost and reds from the
                                             gate logs under <dir> and print
                                             the table (--update writes it)
  tools/check_order.py --replay <dir>        each red gate log's check time to
                                             red: in the table's row order (the
                                             order before this rule) and in
                                             --plan's
  tools/check_order.py --self-test           the planner on fixture tables
"""
import os
import re
import statistics
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TABLE = os.path.join(HERE, "check_order.tsv")
TIERS = ("text", "build", "compiler")
ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
BANNER = re.compile(r"^▸ check phase: (\S+)")


class Phase:
    def __init__(self, row, line):
        f = row.split("\t")
        if len(f) != 7:
            raise ValueError(f"tools/check_order.tsv:{line}: {len(f)} columns, want 7")
        self.id, self.tier, after, labels, self.pattern, reds, cost = f
        if self.tier not in TIERS:
            raise ValueError(f"tools/check_order.tsv:{line}: tier {self.tier!r} is none of {TIERS}")
        self.after = [] if after == "-" else after.split(",")
        self.labels = labels.split(",")
        self.regex = re.compile(self.pattern)
        self.reds = int(reds)
        self.cost = int(cost)
        self.line = line

    def score(self):
        return (self.reds + 1) / max(self.cost, 1)


def group_score(p, pending, done):
    """The best (reds + 1) / cost over the group @p heads: it, then greedily
    each pending phase whose `after` the group and the phases already run
    satisfy, taken while it raises the group's ratio."""
    group, num, den = {p.id}, p.reds + 1, max(p.cost, 1)
    best = num / den
    while True:
        cands = [q for q in pending if q.id not in group and q.after and p.id in _closure(q, pending)
                 and all(a in done or a in group for a in q.after)]
        if not cands:
            return best
        q = max(cands, key=lambda q: (num + q.reds + 1) / (den + max(q.cost, 1)))
        r = (num + q.reds + 1) / (den + max(q.cost, 1))
        if r <= best:
            return best
        group.add(q.id)
        num, den, best = num + q.reds + 1, den + max(q.cost, 1), r


def _closure(q, pending):
    """The ids q waits on, transitively, among the pending phases."""
    by = {x.id: x for x in pending}
    seen, todo = set(), list(q.after)
    while todo:
        a = todo.pop()
        if a in seen:
            continue
        seen.add(a)
        if a in by:
            todo.extend(by[a].after)
    return seen

    def row(self):
        after = ",".join(self.after) if self.after else "-"
        return "\t".join([self.id, self.tier, after, ",".join(self.labels), self.pattern, str(self.reds), str(self.cost)])


def load(path=TABLE):
    head, phases = [], []
    with open(path) as fh:
        for i, raw in enumerate(fh, 1):
            row = raw.rstrip("\n")
            if not row or row.startswith("#"):
                head.append(row)
                continue
            phases.append(Phase(row, i))
    ids = [p.id for p in phases]
    for p in phases:
        for a in p.after:
            if a not in ids:
                raise ValueError(f"tools/check_order.tsv:{p.line}: {p.id} runs after {a!r}, which is no phase")
    if [p.id for p in phases if p.tier == "build"] != ["rebuild"]:
        raise ValueError("tools/check_order.tsv: the one phase of tier `build` must be `rebuild`")
    return head, phases


def plan(phases):
    """The run order: text, then build, then compiler; within a tier the ready
    phase (every `after` already run) with the highest score, ties by cost,
    then by row."""
    done, out = set(), []
    for tier in TIERS:
        pending = [p for p in phases if p.tier == tier]
        while pending:
            ready = [p for p in pending if all(a in done for a in p.after)]
            if not ready:
                raise ValueError("tools/check_order.tsv: the `after` of " + ", ".join(p.id for p in pending)
                                 + f" never all run within tier {tier} or before it")
            nxt = sorted(ready, key=lambda p: (-group_score(p, pending, done), p.cost, p.line))[0]
            out.append(nxt)
            done.add(nxt.id)
            pending.remove(nxt)
    return out


def quick(phases, limit):
    """`blz check --quick`: the phases of the plan, in its order, that cost at
    most @limit seconds, need no rebuild, and read only phases taken too. A
    dearer phase is taken for the ones that read it, when it and they cost at
    most @limit on average: the corpus compile is 210 s and opens five of a few
    seconds each. A phase that waits on the rebuild (it reads what the suite
    left) is none, nor is one that waits on such a phase."""
    by = {p.id: p for p in phases}

    def reads(p):
        out, todo = set(), list(p.after)
        while todo:
            a = todo.pop()
            if a not in out:
                out.add(a)
                todo.extend(by[a].after)
        return out

    free = [p for p in phases if p.tier != "build" and all(by[a].tier != "build" for a in reads(p))]
    took = {p.id for p in free if p.cost <= limit}
    for p in free:
        group = [p.cost] + [q.cost for q in free if q.id in took and p.id in reads(q)]
        if p.id not in took and len(group) > 1 and sum(group) <= limit * len(group):
            took.add(p.id)
    return [p for p in plan(phases) if p.id in took and reads(p) <= took]


def named(phases, ids):
    """`blz check --only`: the phases @ids names, in the plan's order, and the ones they read. One that waits on the
    rebuild is refused: the compiler at hand is what these run with."""
    by, took, todo = {p.id: p for p in phases}, set(), [i for i in ids if i]
    if not todo:
        raise ValueError("--only: no phase is named")
    while todo:
        i = todo.pop()
        if i not in by:
            raise ValueError(f"--only: {i!r} is no phase of the check; they are " + ", ".join(p.id for p in phases))
        if by[i].tier == "build":
            raise ValueError(f"--only: {i} is run by `blz {i}`, and what waits on it only by the whole check")
        if i not in took:
            took.add(i)
            todo.extend(by[i].after)
    return [p for p in plan(phases) if p.id in took]


def logs(root):
    for d, _, files in os.walk(root):
        for f in sorted(files):
            if f.startswith("gate-") and f.endswith(".log"):
                with open(os.path.join(d, f), errors="replace") as fh:
                    yield os.path.join(d, f), [ANSI.sub("", l.rstrip("\n")) for l in fh]


def failing_phase(phases, lines):
    """The phase a red gate log was in when it stopped: the last banner, or the
    last line a phase's pattern matches."""
    last = None
    for l in lines:
        m = BANNER.match(l)
        if m:
            last = m.group(1)
            continue
        for p in phases:
            if p.regex.search(l):
                last = p.id
                break
    return last


def timing(lines):
    """A green gate's timing table: label -> seconds."""
    out, on = {}, False
    for l in lines:
        if l.startswith("Timing (wall clock"):
            on = True
            continue
        if on:
            m = re.match(r"^\s+(\d+)s  (.+)$", l)
            if not m:
                continue
            if m.group(2) == "TOTAL":
                break
            out[m.group(2)] = int(m.group(1))
    return out


def measure(phases, root):
    costs = {p.id: [] for p in phases}
    reds = {p.id: 0 for p in phases}
    greens = red_n = 0
    unplaced = []
    for path, lines in logs(root):
        if any("All checks passed" in l for l in lines):
            greens += 1
            t = timing(lines)
            for p in phases:
                if all(lab in t for lab in p.labels):
                    costs[p.id].append(sum(t[lab] for lab in p.labels))
        else:
            red_n += 1
            f = failing_phase(phases, lines)
            if f is None:
                unplaced.append(path)
            else:
                reds[f] += 1
    for p in phases:
        if costs[p.id]:
            p.cost = int(round(statistics.median(costs[p.id])))
        p.reds = reds[p.id]
    return greens, red_n, unplaced


def at_red(order, failing):
    t = 0
    for p in order:
        t += p.cost
        if p.id == failing:
            return t
    return None


def replay(phases, root):
    before = list(phases)
    after = plan(phases)
    rows = []
    for path, lines in logs(root):
        if any("All checks passed" in l for l in lines):
            continue
        f = failing_phase(phases, lines)
        rows.append((os.path.relpath(path, root), f, at_red(before, f) if f else None, at_red(after, f) if f else None))
    return before, after, rows


def self_test():
    def table(rows):
        return [Phase(r, i) for i, r in enumerate(rows, 1)]
    t = table(["rebuild\tbuild\t-\tr\tx\t9\t500",
               "slow\ttext\t-\ts\tx\t0\t50",
               "redtext\ttext\t-\tt\tx\t9\t50",
               "cheap\tcompiler\t-\tc\tx\t0\t2",
               "needs\tcompiler\tcorp\tn\tx\t5\t10",
               "corp\tcompiler\t-\tk\tx\t0\t200"])
    got = [p.id for p in plan(t)]
    want = ["redtext", "slow", "rebuild", "cheap", "corp", "needs"]
    assert got == want, f"plan {got}, want {want}"
    # A phase with no reds that opens a red one runs before a cheaper phase
    # with none: corp (200 s) heads needs (5 reds, 10 s), whose group beats mid.
    g = table(["rebuild\tbuild\t-\tr\tx\t0\t1",
               "mid\tcompiler\t-\tm\tx\t0\t100",
               "corp\tcompiler\t-\tk\tx\t0\t200",
               "needs\tcompiler\tcorp\tn\tx\t5\t10"])
    got = [p.id for p in plan(g)]
    want = ["rebuild", "corp", "needs", "mid"]
    assert got == want, f"plan {got}, want {want}"
    # A phase whose `after` is in a later tier can never run.
    bad = table(["rebuild\tbuild\t-\tr\tx\t0\t1", "a\ttext\tb\ta\tx\t0\t1", "b\tcompiler\t-\tb\tx\t0\t1"])
    try:
        plan(bad)
        raise AssertionError("an `after` in a later tier was accepted")
    except ValueError:
        pass
    # The failing phase is the last one that started.
    assert failing_phase(t, ["▸ check phase: rebuild", "▸ check phase: needs", "✗ boom"]) == "needs"
    # --quick 100: t is cheap; dear (300 s) is taken for four cheap readers and
    # lone (400 s) is not for one, so neither is its reader; log waits on the
    # rebuild; slow is over the limit.
    q = table(["t\ttext\t-\tt\tx\t0\t10", "rebuild\tbuild\t-\tb\tx\t0\t500",
               "dear\tcompiler\t-\td\tx\t0\t300"]
              + [f"r{i}\tcompiler\tdear\tr\tx\t0\t{i}" for i in range(1, 5)]
              + ["lone\tcompiler\t-\tl\tx\t0\t400", "of_lone\tcompiler\tlone\to\tx\t0\t1",
                 "log\tcompiler\trebuild\tg\tx\t0\t5", "slow\tcompiler\t-\ts\tx\t0\t200"])
    got = [p.id for p in quick(q, 100)]
    want = ["t", "dear", "r1", "r2", "r3", "r4"]
    assert got == want, f"--quick 100 {got}, want {want}"
    got = [p.id for p in named(q, ["of_lone", "t"])]
    assert got == ["t", "lone", "of_lone"], f"--only of_lone,t {got}, want them and lone, which of_lone reads"
    for odd in (["nothing"], ["rebuild"], ["log"], [""]):
        try:
            named(q, odd)
            raise AssertionError(f"--only {odd} was accepted")
        except ValueError:
            pass
    print("check_order self-test: Smith's order within each tier, `after` kept, the last started phase is the red one, --quick takes the cheap phases and a dear one that is cheap for what it opens, --only the ones named and what they read ✓")


def main(argv):
    if argv[:1] == ["--self-test"]:
        self_test()
        return 0
    head, phases = load()
    if argv[:1] == ["--plan"]:
        print(" ".join(p.id for p in plan(phases)))
        return 0
    if argv[:1] == ["--quick"] and len(argv) == 2:
        print(" ".join(p.id for p in quick(phases, int(argv[1]))))
        return 0
    if argv[:1] == ["--only"] and len(argv) == 2:
        try:
            print(" ".join(p.id for p in named(phases, argv[1].split(","))))
        except ValueError as e:
            print(f"✗ {e}", file=sys.stderr)
            return 2
        return 0
    if argv[:1] == ["--measure"] and len(argv) >= 2:
        greens, reds, unplaced = measure(phases, argv[1])
        body = "\n".join(head + [p.row() for p in phases]) + "\n"
        if "--update" in argv:
            with open(TABLE, "w") as fh:
                fh.write(body)
        else:
            sys.stdout.write(body)
        print(f"measured: {greens} green gate log(s), {reds} red; {len(unplaced)} red log(s) placed in no phase", file=sys.stderr)
        for u in unplaced:
            print(f"  unplaced: {u}", file=sys.stderr)
        return 0
    if argv[:1] == ["--replay"] and len(argv) >= 2:
        before, after, rows = replay(phases, argv[1])
        print("before: " + " ".join(p.id for p in before))
        print("after:  " + " ".join(p.id for p in after))
        tb = ta = 0
        for path, f, b, a in rows:
            print(f"{path}\t{f}\t{b}s\t{a}s")
            if b is not None:
                tb += b
                ta += a
        print(f"{len(rows)} red gate(s): {tb}s to red before, {ta}s after "
              f"({tb / 60:.0f} min against {ta / 60:.0f} min); a green gate runs every phase: "
              f"{sum(p.cost for p in before)}s before, {sum(p.cost for p in after)}s after")
        return 0
    print(__doc__.split("Usage:")[1], file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
