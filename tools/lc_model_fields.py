#!/usr/bin/env python3
"""
WHAT A GROUP'S WALK IS HANDED AND WHAT IT LEAVES, READ OFF THE FIELDS OF THE MODEL'S STRUCTS.

WHAT IT CATCHES. A field that the walk of a group (Lcm_groupWalk, src/lc_model.blz) reads and something outside of it writes, which
the note of a walk doesn't have: a verdict that was kept would be taken again after it changed. And a field that the walk writes and
something outside reads, which the replay (src/lcm_again.blz) compares with nothing: a walk left out would leave it empty, and nobody
would say so. The replay itself shows neither: it runs the programs it is given, and hands on what it was written to hand on.

HOW. The functions that a walk reaches are found by the names in each function's text, a method by every function of that name. Then
of each field of LcmProg (read or written by a function of the model, or by one of any other file of src/ that names an LcmProg: the
lowering makes the model's program, and fills some of it):

  handed   read inside, written outside: the note has to have it (it is written by a function of NOTE), or it has a row in NOT_HANDED;
  left     written inside, read outside: a function of COMPARES has to read it, or it has a row in NOT_COMPARED.

Of a summary (LcmSum) each field is written down, read back and compared, and of a lowered body (VirBody) each that a walk reads is in the
note, or has a row in NOT_OF_A_BODY. A row says why; one for a field that needs none fails too, so the lists hold no more than they must.

Of a body that isn't the group's a walk has the head alone (LcmAgain_head): the replay hands it a body with no statement, and "it has
none" would be read there as an answer. So what a walk reads of `bodies[…]` beside the head is of its own body (`f.bi`, or a function of
OWN_BODY, which is handed the number of the one being walked), or is a question that the replay has in words: src/lcm_reach.blz and
src/lcm_renew.blz answer the door's, and src/lc_text.blz tells a refusal, which is not made again.

WHAT IT DOES NOT CATCH. What a walk leaves for the next one, inside for both: the replay begins with none of it, and what it says is
compared. A write by a name that the field was copied to first. What the door answers: tools/lint_model_ask.sh.

Usage:
  tools/lc_model_fields.py [src-dir]
  tools/lc_model_fields.py --self-test
"""
import glob, os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lc_model_source import REPLAY, WALK, Source

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# What makes a program from a note, and what holds one walk against another.
NOTE = ["LcmNote_program", "LcmNote_reading", "LcmNote_readings", "LcmAgain_none", "LcmNote_form"]
COMPARES = ["LcmNote_putOut", "LcmAgain_like", "LcmAgain_side", "LcmAgain_judge", "LcmAgain_makes", "LcmNote_readsOf"]

NOT_HANDED = {
    "ask": "the door: each question of the walk is noted, and the replay has the notes in its place",
    "coarse": "emptied before a group is walked anew; one that is walked for the first time has none",
    "met": "emptied before a group is walked anew; one that is walked for the first time has none",
    "apart_was": "which index an exact reading takes, not what it says: the replay's are others",
    "tick": "which walks are made again, by when each was: the replay's begin at nothing",
    "sum_tick": "which walks are made again, by when each was: the replay's begin at nothing",
    "walk_tick": "which walks are made again, by when each was: the replay's begin at nothing",
    "last_work": "how much the program's last readings may still go by: where that ended them nothing is kept (LcmProg.last_over)",
    "last_from": "how much the program's last readings may still go by: where that ended them nothing is kept (LcmProg.last_over)",
    "why": "a walk made to say why keeps nothing (LcmAgain_asked)",
    "telling": "set with `why` alone, and a walk made to say why keeps nothing (LcmAgain_asked)",
    "loud": "what is printed, and how long a reason's text is: no verdict goes by it",
    "path_down": "of a planted fault, with which nothing is kept (LcmAgain_asked)",
    "ty_down": "of a planted fault, with which nothing is kept (LcmAgain_asked)",
    "btys": "the table of types: another walk leaves more of them, and a type is said by its text",
    "hash_next": "the table of types: another walk leaves more of them, and a type is said by its text",
    "ag": "whether the walk is one to make again",
    "chk_types": "a count that the verdict's line prints, and nothing is decided by",
    "chk_type_differ": "a count that the verdict's line prints, and nothing is decided by",
}
COUNTS = """applies chk_cls chk_cls_differ chk_end chk_end_differ chk_heap chk_heap_differ chk_memo chk_memo_differ chk_memo_early chk_more
    chk_pass chk_pass_differ chk_same chk_same_differ chk_type_differ chk_types jm_unsaid max_class merges ord_cycles ord_differ ord_edges
    ord_walks passes passes_same pl_ends told_whole unsettled walks_on walks_skipped""".split()
TYPES = "btys tid_arenas tid_by tid_hd tid_hd_ok tid_mp tid_mp_ok tid_ms tid_ms_ok tid_ptr tid_ptr_ok tid_to".split()
NOT_COMPARED = {
    **{f: "a count that the verdict's line prints, and nothing is decided by" for f in COUNTS},
    **{f: "the table of types: what is in it is asked of the type again" for f in TYPES},
    "walks": "the walk's number: a summary that a walk reads is recorded once for each (Lcm_reads), and the replay numbers its own",
    "split": "counts that the verdict's line prints; `capped` is held against what it was just before, by the walk that splits (Lcm_by_arenas)",
    "path_text": "the table of paths: a path is said by its text",
    "path_down": "of a planted fault, with which nothing is kept (LcmAgain_asked)",
    "rests": "a walk made to say why writes it, and none of those is made again (LcmAgain_asked)",
    "grp": "of a reading that the walk makes: its body's own",
    "vars": "the readings made, each of which is compared (LcmAgain_makes)",
    "apart_was": "which index an exact reading takes, not what it says: the replay's are others",
    "tick": "which walks are made again, by when each was: the replay's begin at nothing",
    "sum_tick": "which walks are made again, by when each was: the replay's begin at nothing",
    "last_over": "a program where it is set keeps nothing (LcmAgain_group)",
}
# What one walk writes and another reads, and that is neither in a walk's note nor emptied before its turn (LcmAgain_empty): why no
# question can be answered by it unnoted.
ONE_WALK = "set as a group, a body's walk or a call's question begins, before it is read"
A_NUMBER = "a number or a part of a text: what is in it is worked out of the text, and nothing is asked"
A_TYPE = "of a type, worked out of the type as it is written: nothing is asked"
IF_FILLED = "read only where `{}` says that it is filled, and that is emptied"
CHECKED = "of BLITZ_LC_MODEL_CHECK=1, which compares, and with which nothing is kept"
WHEN = "when a body was walked, or its summary changed: a number of this compile, by which it is told what to walk again"
NOT_EMPTIED = {
    **{f: "a count that is printed, and nothing is decided by" for f in COUNTS + ["split", "work", "mid_first", "walks"]},
    **{f: ONE_WALK for f in "in_comp in_rounds asks_two trying_all trying blk_want blk_on asking want_v want_j exact exact_n clean_group clean_still gave_up made_mid mid sum_reads waits path_plain_now walk_rounds walk_cells walk_edges walk_w walk_p walk_pt coarse met reports whys".split()},
    **{f: A_NUMBER for f in "path_text path_ix path_pre path_segs path_segs_ok pl_texts pl_tix overlap ap_head buffers flat_sets flat_set_ix flat_ones flat_joined path_down".split()},
    **{f: A_TYPE for f in "btys by_hash hash_next tid_to tid_by ty_down".split()},
    **{f: IF_FILLED.format(f + "_ok") for f in "tid_ptr tid_hd tid_ms tid_mp".split()},
    **{f: CHECKED for f in "chk_whole chk_bi chk_need chk_ns pairs_anew ord_whole stood_sums".split()},
    **{f: WHEN for f in "tick sum_tick walk_tick less_tick more_tick stood stood_asks read_at read_sums group_no blk_no".split()},
    "mark": "stamps, none given twice (`gen`): what an earlier walk marked is not marked in this one",
    "gen": "stamps, none given twice (`gen`): what an earlier walk marked is not marked in this one",
    "ran_met": "which lines a cleanup was said of: it is asked before one more is noted, and no question comes after",
    "last_over": "a program where it is set keeps nothing",
    "whole": "the last reading's alone, and a program that needed one keeps nothing",
    "apart_was": "which index an exact reading takes, not what it says",
    "reading_of": "of a reading in the note: the body it is of",
    "var_j": "of a reading in the note: its pairs",
    "push_fails": "a question by itself, noted each time that it is asked (LcmRenew_push_may_fail)",
    "reach": "what `goes` and `unseen` are answered by, and those are noted each time that they are asked",
}
NOT_OF_A_BODY = {
    "unit": "whose body it is, for a message: a refused program is walked again to say why, with nothing kept",
    "of": "whose body it is, for a message: a refused program is walked again to say why, with nothing kept",
    "given": "the lowering's: no walk reads it",
    "walk": "the lowering's: no walk reads it",
    "synthesized": "the lowering's: no walk reads it",
    "row_stmts": "the lowering's: no walk reads it",
    "cap_outer": "the lowering's: a split copies it, and no walk reads it",
    "cap_inner": "the lowering's: a split copies it, and no walk reads it",
    "ia_stmt": "the lowering's: a split copies it, and no walk reads it",
    "ia_arg": "the lowering's: a split copies it, and no walk reads it",
}

NOTHING = re.compile(r"^(?:true|false|-?\d+|\"\"|null|(?:Vec|HashMap)\.\w+\([^,()]*(?:, [^,()]+)*\))$")


ASKED = ("lcm_reach.blz", "lcm_renew.blz", "lc_text.blz") + REPLAY
OWN_BODY = {
    "Lcm_groupWalk": "each of the group", "Lcm_start": "the one whose walk begins", "Lcm_body_once": "the one walked",
    "Lcm_callees": "one of the group, whose calls order its walks", "Lcm_by_arenas": "the one walked, in a form of it",
    "Lcm_againSplit": "the one walked, in a form of it",
    "Lcm_left_again": "the one walked, put back", "Lcm_split_wanted": "the one walked, in a form of it",
    "Lcm_put": "the one walked, which its exact reading is of too", "Lcm_twin_slot": "the one walked, which a reading is of too",
    "Lcm_cost_line": "the one walked: a line that is printed",
}


def others(s, inside):
    """(function, what) for each that reads more of a body than its head, and isn't known to be the walk's own."""
    head = set(re.findall(r"^\s+h\.(\w+) = ", s.fn["LcmAgain_head"][1], re.M))
    index = r"\b\w+\.bodies\[((?:[^\[\]]|\[[^\[\]]*\])*)\]"
    for n in sorted(inside):
        f, t = s.fn[n]
        if f in ASKED: continue
        for m in re.finditer(index + r"(?:\.(\w+))?", t):
            line = t[t.rfind("\n", 0, m.start()) + 1:t.find("\n", m.start())]
            if m[1] == "f.bi" or m[2] in head: continue
            v = re.match(r"\s*(?:const|mut) (\w+): \*VirBody = " + index + "$", line)
            if m[2] is None and v:
                # (By a local: its fields, and where it is handed on whole. The type of a slot is the head's.)
                rest = re.sub(r"\bLcm_local_ty\(sh, " + v[1] + ",", "(", t.replace(line, "", 1))
                more = [w for w in re.findall(r"(?<![\w.])" + v[1] + r"\b(?!:)(?:\.(\w+))?", rest) if w not in head]
                if not more: continue
            yield n, line.strip()


# EVIDENCE(src-lcm-ask): a field of the model that a pass fills and a walk reads is in the note of the walk
def judge(src, s=None):
    s = s or Source(src)
    bad = []
    for n in [WALK] + NOTE + COMPARES + ["LcmNote_putSum", "LcmNote_sum", "LcmAgain_sums", "LcmNote_putForm", "LcmNote_putKnown", "LcmAgain_empty", "LcmAgain_digest"]:
        if n not in s.fn: sys.exit(f"lc_model_fields: no function {n}")
    inside = s.reached(WALK)
    if len(inside) < 500: sys.exit(f"lc_model_fields: a walk reaches {len(inside)} functions: the scan reads the source wrong")
    out = [n for n in s.fn if n not in inside and s.fn[n][0] not in REPLAY and n != "Lcm_new"] + list(s.outer)
    use = {n: s.uses(n, "LcmProg") for n in [*s.fn, *s.outer]}
    of = s.fields("LcmProg")
    given = lambda names: {f for n in names for f, ws in use[n][1].items() if any(not NOTHING.match(w) for w in ws)}
    noted = given(NOTE)
    compared = {f for n in COMPARES for f in use[n][0]}
    read_in = {f for n in inside for f in use[n][0]}
    wrote_in = {f for n in inside for f in use[n][1]}
    read_out = {f: n for n in out for f in use[n][0]}
    wrote_out = {f: n for n in out for f in use[n][1]}
    def rows(what, need, have, table, say):
        for f in need:
            if f not in have and f not in table: bad.append(say(f))
        for f in table:
            if f not in need or f in have: bad.append(f"`{f}` has a row in {what}, and needs none")
    rows("NOT_HANDED", [f for f in of if f in read_in and f in wrote_out], noted, NOT_HANDED,
         lambda f: f"LcmProg.{f} is read by a walk and written outside of it ({wrote_out[f]}), and the note of a walk doesn't have it: note it, or say in NOT_HANDED why not")
    rows("NOT_COMPARED", [f for f in of if f in wrote_in and f in read_out], compared, NOT_COMPARED,
         lambda f: f"LcmProg.{f} is written by a walk and read outside of it ({read_out[f]}), and the replay compares it with nothing: compare it, or say in NOT_COMPARED why not")
    # (A field handed on by its address may be written by whoever has that.)
    lent = {m for n in inside for m in re.findall(r"&\s*(?:\w+\.)?sh\.(\w+)\b(?![\[.])", s.fn[n][1]) if m in of}
    emptied = set(use["LcmAgain_empty"][1])
    carried = [f for f in of if f in read_in and (f in wrote_in or f in lent)]
    rows("NOT_EMPTIED", carried, noted | emptied, NOT_EMPTIED,
         lambda f: f"LcmProg.{f} is written by one walk and read by another: a question that it answers is in no note. Empty it in LcmAgain_empty, or say in NOT_EMPTIED why it can hide none")
    for f in sorted(emptied - set(carried)): bad.append(f"LcmAgain_empty empties LcmProg.{f}, which no walk hands to another")
    # What the replay hands and no walk reads is no part of what a walk is of.
    for f in of:
        if f in given(NOTE + ["LcmAgain_prog"]) and f not in read_in and not f.startswith("ag_"): bad.append(f"LcmProg.{f} is handed to a walk that is made again, and no walk reads it")
    found = dict(others(s, inside))
    rows("OWN_BODY", list(found), (), OWN_BODY, lambda n: f"{n} reads more than the head of a body that may not be the walk's own, which the replay doesn't have: `{found[n]}`")
    # The number of a form is of all that its note has.
    has = lambda n: {f for f in s.fields("VirBody") if re.search(r"\bb\." + f + r"\b", s.fn[n][1])}
    for f in sorted(has("LcmNote_putForm") - has("LcmAgain_digest")): bad.append(f"VirBody.{f} is in the note of a form, and not in its digest (LcmAgain_digest)")
    for f in s.fields("LcmSum"):
        for n in ("LcmNote_putSum", "LcmNote_sum", "LcmAgain_sums"):
            if not re.search(r"\b\w+\." + f + r"\b", s.fn[n][1]): bad.append(f"LcmSum.{f} is not in {n}")
    body = "".join(s.fn[n][1] for n in ("LcmNote_putForm", "LcmNote_putKnown"))
    read = {f for n in inside for f in s.uses(n, "VirBody")[0]}
    rows("NOT_OF_A_BODY", [f for f in s.fields("VirBody") if f in read], {f for f in s.fields("VirBody") if re.search(r"\bb\." + f + r"\b", body)}, NOT_OF_A_BODY,
         lambda f: f"VirBody.{f} is read by a walk, and is not in the note of a body: note it, or say in NOT_OF_A_BODY why not")
    return bad, len(inside), len(of)


def self_test(src):
    import shutil, tempfile
    def planted(what, want):
        with tempfile.TemporaryDirectory() as tmp:
            for f in glob.glob(os.path.join(src, "*.blz")): shutil.copy(f, tmp)
            for f, a, b in what:
                t = open(os.path.join(tmp, f), encoding="utf-8").read()
                if a not in t: sys.exit(f"✗ lc_model_fields self-test: {f} has no `{a}`")
                open(os.path.join(tmp, f), "w", encoding="utf-8").write(t.replace(a, b, 1))
            bad = judge(tmp)[0]
            if len(bad) != 1 or want not in bad[0]: sys.exit(f"✗ lc_model_fields self-test: wanted `{want}` alone, and it says: {bad}")
    model, walk, run = "lc_model.blz", "fn Lcm_groupWalk(sh: *LcmProg, comp: *Vec<i64>)\n", "fn Lcm_number_cleanups(sh: *LcmProg)\n"
    planted([(model, "struct LcmProg\n", "struct LcmProg\n    planted: bool\n"), (model, walk, walk + "    if sh.planted return end\n"),
             (model, run, run + "    sh.planted = true\n")], "LcmProg.planted is read by a walk")
    planted([(model, "struct LcmProg\n", "struct LcmProg\n    planted: bool\n"), (model, walk, walk + "    if sh.planted return end\n"),
             ("vir_lower.blz", "        env.model.of_text = of_text\n", "        env.model.of_text = of_text\n        env.model.planted = tc.instances != null\n")], "written outside of it (Vir_run)")
    planted([(model, walk, walk + "    if sh.has_run return end\n")], "LcmProg.has_run is read by a walk")
    planted([(model, "struct LcmProg\n", "struct LcmProg\n    planted: Vec<i64>\n"), (model, walk, walk + "    sh.planted.push(comp[0])\n"),
             (model, run, run + "    if sh.planted.length > 0 return end\n")], "LcmProg.planted is written by a walk")
    planted([(model, "struct LcmSum\n", "struct LcmSum\n    ended: bool\n"), ("lcm_again.blz", "fn LcmAgain_sums(", "fn LcmAgain_planted(s: *LcmSum)\nend\n\nfn LcmAgain_sums("),
             ("lcm_note.blz", "    LcmNote_putFlag(n, s.judged)\n", "    LcmNote_putFlag(n, s.judged)\n    LcmNote_putFlag(n, s.ended)\n"),
             ("lcm_note.blz", "fn LcmNote_sum(n: *LcmNote, to: *LcmProg) -> *LcmSum\n", "fn LcmNote_sum(n: *LcmNote, to: *LcmProg) -> *LcmSum\n    s.ended = LcmNote_flag(n)\n")], "LcmSum.ended is not in LcmAgain_sums")
    planted([("vir.blz", "struct VirBody\n", "struct VirBody\n    planted: i64\n"), (model, walk, walk + "    const b: *VirBody = sh.bodies[comp[0]]\n    if b.planted > 0 return end\n")], "VirBody.planted is read by a walk")
    planted([(model, "fn Lcm_sum_of(", "fn Lcm_sum_planted(sh: *LcmProg, k: i64) -> i64\n    const b: *VirBody = sh.bodies[k]\n    return b.s_kind.length\nend\n\nfn Lcm_sum_of("),
             (model, walk, walk + "    if Lcm_sum_planted(sh, comp[0]) == 0 return end\n")], "Lcm_sum_planted reads more than the head")
    planted([("lcm_again.blz", "    r.wide = sh.wide\n", "    r.wide = sh.wide\n    r.stands_for = sh.stands_for\n")], "LcmProg.stands_for is handed to a walk")
    planted([("lcm_again.blz", "    if LcmAgain_leaves(a, drop, \"table two_memo\") == false sh.two_memo = Vec.new(a, 8) end\n", "")], "LcmProg.two_memo is written by one walk and read by another")
    planted([("lcm_again.blz", "        if LcmAgain_leaves(a, drop, \"table tid_ms_ok\") == false sh.tid_ms_ok[i] = false end\n", "")], "LcmProg.tid_ms_ok is written by one walk and read by another")
    planted([("lcm_again.blz", "    d = LcmAgain_digestNums(d, &b.s_flags)\n", "")], "VirBody.s_flags is in the note of a form")
    NOT_HANDED["work"] = "planted"
    planted([], "`work` has a row in NOT_HANDED, and needs none")
    print("✅ lc_model_fields self-test: a field handed, one that the lowering fills, one left, one of a summary, one of a body, the statements of another body, one that no walk reads, two tables left filled, a column that a form's digest lacks and a row too many are each reported, alone")


def main():
    src = os.path.join(REPO, "src")
    if sys.argv[1:2] == ["--self-test"]: return self_test(src)
    if len(sys.argv) > 1: src = sys.argv[1]
    bad, walk, of = judge(src)
    for b in bad: print("✗ lc_model_fields: " + b)
    if bad: sys.exit(1)
    print(f"✅ lc_model_fields: {of} fields of the model, {walk} functions of a walk: what it is handed is in its note, and what it leaves is compared, but for {len(NOT_HANDED) + len(NOT_COMPARED) + len(NOT_EMPTIED) + len(NOT_OF_A_BODY)} that say why")


if __name__ == "__main__": main()
