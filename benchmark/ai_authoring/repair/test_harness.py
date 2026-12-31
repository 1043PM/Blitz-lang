#!/usr/bin/env python3
"""Unit tests of the repair harness's pure parts (no compiler, no model):
what the model is shown, how a mutant replaces a declaration, and that the
prompt never carries the oracle's data.

    python3 benchmark/ai_authoring/repair/test_harness.py
"""

import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))

import oracle as O            # noqa: E402


class StripHeader(unittest.TestCase):
    def test_every_planted_header_naming_the_defect_is_removed(self):
        for t in O.load_tasks():
            shown = O.strip_header(O.read_program(t))
            self.assertNotIn("planted", shown.lower(), t["id"])
            self.assertNotIn("Repair set", shown, t["id"])
            self.assertTrue(shown.strip(), t["id"])

    def test_a_later_comment_is_kept(self):
        src = "// header\n// more\n\n// kept\nfn main()\nend\n"
        self.assertEqual(O.strip_header(src), "// kept\nfn main()\nend\n")


class SwapFn(unittest.TestCase):
    PROG = ("fn isqrt(x: i64) -> i64\n"
            "    require x >= 0\n"
            "    ensure result * result <= x\n"
            "    return 0\n"
            "end\n"
            "\n"
            "fn main()\n"
            "    println(isqrt(4))\n"
            "end\n")

    def test_contract_kept_body_replaced_with_the_authors_parameter(self):
        out = O.swap_fn(self.PROG, (1, 5), "    return $0 + 1\n", keep_contract=True)
        self.assertIn("    require x >= 0\n    ensure result * result <= x\n    return x + 1\nend\n", out)
        self.assertNotIn("return 0", out)
        self.assertTrue(out.endswith("fn main()\n    println(isqrt(4))\nend\n"))

    def test_whole_declaration_replaced(self):
        out = O.swap_fn(self.PROG, (1, 5), "fn isqrt(n: i64) -> i64\n    return n\nend", keep_contract=False)
        self.assertTrue(out.startswith("fn isqrt(n: i64) -> i64\n    return n\nend\n\nfn main()"))
        self.assertNotIn("ensure", out)


class Describe(unittest.TestCase):
    def test_no_oracle_data_reaches_the_model(self):
        for t in O.load_tasks():
            o = t["oracle"]
            fields = ["compile", "exit", "timeout_s", "stdout", "max_rss_mb", "hidden_input",
                      "tests_pass", "hidden_test", "mutants"] + [f"file:{p}" for p in o.get("files", {})]
            text = "\n".join(O.describe(t, fields))
            if "stdout" in o and o["stdout"].strip():
                self.assertNotIn(o["stdout"].strip(), text, t["id"])
            for m in (o.get("mutants") or {}).get("variants", []):
                self.assertNotIn(m["name"], text, t["id"])


class Prompt(unittest.TestCase):
    def test_prompt_has_task_program_shown_and_requirements_only(self):
        import run_repair as RR
        t = O.load_tasks()[0]
        p = RR.build_prompt(None, t, "fn main()\nend\n", {"commands": ["blz run main.blz"], "text": "$ blz run main.blz\nhello"},
                            O.describe(t, ["max_rss_mb"]))
        self.assertIn(t["task"], p)
        self.assertIn("```blitz\nfn main()\nend\n```", p)
        self.assertIn("printed for it, verbatim:\n```\n$ blz run main.blz\nhello\n```", p)
        self.assertIn("- its peak resident memory is over 32 MB", p)
        self.assertNotIn("planted", p.lower())
        strict = RR.build_prompt(None, t, "fn main()\nend\n", {"commands": [], "text": "x"}, None)
        self.assertNotIn("Requirements of the task", strict)
        control = RR.build_prompt(None, t, "fn main()\nend\n", None, None)
        self.assertNotIn("toolchain printed", control)
        self.assertIn("does not meet that", control)


class Instrument(unittest.TestCase):
    def test_an_entry_without_one_shows_blz_run_or_test_alone(self):
        run = {"mode": "run"}
        self.assertEqual(O.shown_commands(run), (["blz", "run", "main.blz"], []))
        self.assertEqual(O.shown_commands({"mode": "test"}), (["blz", "test", "main.blz"], []))

    def test_a_trace_file_entry_adds_its_flags_and_the_files_tail(self):
        t = {"mode": "run", "shown": {"args": ["--trace=all", "--trace-file=trace.jsonl"],
                                      "tail": {"trace.jsonl": 40}}}
        cmd, tails = O.shown_commands(t)
        self.assertEqual(cmd, ["blz", "run", "main.blz", "--trace=all", "--trace-file=trace.jsonl"])
        self.assertEqual(tails, [("trace.jsonl", 40)])

    def test_every_tailed_file_is_the_one_the_entry_writes(self):
        for t in O.load_tasks():
            inst = t.get("shown")
            if not inst:
                continue
            for path in inst.get("tail", {}):
                self.assertIn(f"--trace-file={path}", inst["args"], t["id"])

    def test_tail_reads_the_last_lines_across_blocks(self):
        import tempfile
        with tempfile.TemporaryDirectory() as d:
            name = os.path.join(d, "trace.jsonl")
            with open(name, "w") as f:
                for i in range(20000):          # well past one 64 KiB block
                    f.write(f"record {i}\n")
            self.assertEqual(O.tail_lines(name, 3), "record 19997\nrecord 19998\nrecord 19999\n")
            self.assertEqual(O.tail_lines(name, 1), "record 19999\n")

    def test_tail_of_a_missing_file_says_so(self):
        self.assertIn("cannot open 'trace.jsonl'", O.tail_lines("/nonexistent/trace.jsonl", 5, "trace.jsonl"))


class Tiers(unittest.TestCase):
    def test_every_entry_is_base_or_hard(self):
        for t in O.load_tasks():
            self.assertIn(t.get("tier", "base"), ("base", "hard"), t["id"])

    def test_totals_are_kept_per_tier(self):
        import run_repair as RR
        rows = [{"task": "01_arena_growth", "cells": 3, "solved": 3, "net_tokens": 300},
                {"task": "13_contract_unseen_input", "cells": 3, "solved": 1, "net_tokens": 900}]
        tiers = RR.tier_totals(rows)
        self.assertEqual(tiers["base"], {"cells": 3, "solved": 3, "net": 300, "tokens_per_solve": 100})
        self.assertEqual(tiers["hard"], {"cells": 3, "solved": 1, "net": 900, "tokens_per_solve": 900})


class SnapshotCheck(unittest.TestCase):
    """run_repair.py checks the set on its snapshot through check.py, which runs
    every program in another working directory."""

    def setUp(self):
        import tempfile
        self._scratch = tempfile.TemporaryDirectory(prefix="rs_harness_")
        self.tmp = self._scratch.name
        self.cwd = os.getcwd()
        self.task = [t for t in O.load_tasks() if t["id"].startswith("05")]

    def tearDown(self):
        os.chdir(self.cwd)
        self._scratch.cleanup()

    def fake_snapshot(self, name, with_blz):
        """A snapshot whose bin/blz only records that it ran, and fails."""
        snap = os.path.join(self.tmp, name)
        os.makedirs(os.path.join(snap, "bin"))
        os.makedirs(os.path.join(snap, "build"))
        marker = os.path.join(self.tmp, name + ".ran")
        if with_blz:
            blz = os.path.join(snap, "bin", "blz")
            with open(blz, "w") as f:
                f.write(f"#!/bin/sh\ntouch '{marker}'\nexit 1\n")
            os.chmod(blz, 0o755)
        return snap, marker

    def test_a_relative_runs_dir_resolves_to_an_absolute_snapshot(self):
        import run_repair as RR
        os.chdir(self.tmp)
        run_dir, snap = RR.run_dirs("runs", "r1")
        self.assertTrue(os.path.isabs(run_dir) and os.path.isabs(snap))
        self.assertEqual(snap, os.path.join(self.tmp, "runs", "r1", "snapshot"))

    def test_check_finds_a_relative_snapshots_blz(self):
        import run_repair as RR
        snap, marker = self.fake_snapshot("snap", with_blz=True)
        os.chdir(self.tmp)
        ok, last, report = RR.check_set("snap", ".", self.task)
        self.assertTrue(os.path.exists(marker), "check.py never ran the snapshot's bin/blz:\n" + report)
        self.assertFalse(ok)                      # the stub fails every compile
        self.assertNotIn("FileNotFoundError", report)
        self.assertIn("0/1 entries", last)

    def test_a_check_that_dies_shows_its_stderr(self):
        import run_repair as RR
        snap, _ = self.fake_snapshot("broken", with_blz=False)
        ok, last, report = RR.check_set(snap, self.tmp, self.task)
        self.assertFalse(ok)
        self.assertIn("check.py stderr:", report)
        self.assertIn("FileNotFoundError", report)
        self.assertTrue(last)


if __name__ == "__main__":
    unittest.main()
