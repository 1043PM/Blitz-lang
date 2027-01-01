#!/usr/bin/env python3
"""
A WALK OF THE LIFETIME MODEL DEPENDS ON WHAT IT NOTES, AND ON NOTHING ELSE.

WHAT IT CATCHES. A group's walk that learns something no note names: from the program, from another body's statements or from
a table that an earlier walk filled. A verdict that is kept is taken again while its notes are answered the same, so such a
thing changing would leave a verdict standing that is no longer true.

HOW. BLITZ_LC_AGAIN=1 (src/lcm_again.blz) walks each group three times more, alone and with empty tables: first with each question
of src/lcm_ask.blz noted; then with those notes and no program at all, of the other bodies their heads alone; then in a program
made from one note, which has the group's bodies, those heads, the summaries and the answers, all in words. All of them have to say the
same, to the byte. What such a walk asks for and was not handed (a summary, a body, an answer) stops it, and counts as a difference: it is
never read as the least that could be said. (A refused program is gone through once more for what it is told; nothing of that is kept, so it is not walked again.)

A CHECK THAT CANNOT FAIL PROVES NOTHING, so each thing a walk is told is withheld in turn from a program that needs it:

  SHOWN   for each kind of question the door has (read off its source, so a new one fails here until it has a row): a program
          where the replay differs once that kind is answered and not noted.
  DROPS   for each thing the replay hands besides, and each that a walk leaves beside its summary: a program where it differs once
          that is kept from it. (Which fields those are is tools/lc_model_fields.py's to say.)
  NOTED   for each fact that the one note says of the program and its bodies (read off the source too): a program where the
          walk by the note differs once that fact is said wrong. So the note has nothing that no walk needs.
  PAIRS   two programs that differ in one body, and what is said of them is not the same: something that the walk of
          another body noted has to be answered in another way.
  AFTER   two whose verdicts differ by what the program runs, and the body's walk is the same: that is asked after the walks.
  ASKED   each question that a walk noted is written down, read back, and asked again of the program, which has to answer the
          same: by its words alone, as another run of the compiler would. A kind that can't be asked so is a difference. What the
          program's own walk noted and the first of these didn't is asked too: the graph behind some answers is made once.
  TABLES  each question of the walk by empty tables is one that the program's own walk noted: none was answered it by a table that
          an earlier walk had filled (LcmAgain_empty). For each table a program where one is, once that table alone is left filled.
  KEEPS   for each reason why nothing of a group is kept (LcmAgain_keeps): a program with a group that would be, were it for that one; and
          where another reason always holds beside it, were it for those two, but not with that other one alone left out.
  KEPT    the forms of all the bodies are the same before and after the turn of a group whose answers a later compile could take.
  EARLIER a question that is answered by the forms of the program's bodies at that moment, asked before another group's walk split one:
          asked again, it is answered otherwise. For each such kind a program where the replay finds that, and nothing else; and the
          answers of that group would not be kept, but are where the rule for that (LcmAgain_keeps) is left out.
  FORMS   each program twice more, with `main` renamed and with its body written twice, so that walks find what others left.

WHAT IT DOES NOT CATCH. A dependency of a program that is not run here. tools/lc_model_gate.py's programs, `rosetta/` and the
compiler's own source are replayed by hand after a change of the door: `--all` is the first two.

Usage:
  tools/lc_model_again.py <blitzc> [--all] [--jobs N]
"""
import collections, concurrent.futures, glob, os, re, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import lc_model_gate as gate

REPO = os.path.dirname(HERE)
DOOR = os.path.join(REPO, "src/lcm_ask.blz")
FIRST = "../rosetta/001_match_arm/main.blz"
CLOSED = "../test/test_l015_soundness_rejects.blz :: "

SHOWN = {
    "shape": FIRST, "members": FIRST, "c": FIRST, "back": FIRST, "builtin": FIRST, "derived": FIRST, "flag": FIRST,
    "holds": FIRST, "mutates": FIRST, "ofstd": FIRST, "owner": FIRST, "reads": FIRST, "returns": FIRST, "sig": FIRST, "std": FIRST,
    "body": FIRST, "tag": FIRST, "takes": FIRST, "template": FIRST,
    "goes": "../rosetta/009_compose/main.blz",
    "cleanup": "../rosetta/018_defer/main.blz",
    "clones": "../rosetta/024_peer_arena/main.blz",
    "unseen in its block": "../rosetta/050_heap_alloc/main.blz",
    "declared": "../rosetta/051_channel_transit/main.blz",
    "unseen": CLOSED + "936_local_address_in_cleanup_object",
    "never": "lc_model_door/never_returns.blz",
    "offset": "../test/test_lc_model_arena_arith_rejects.blz :: arena_ptr_element_registers",
    "alloc": "lc_model_safe/every_element_adds_between_levels.blz",
    "push fails": "lc_model_safe/every_element_adds_between_levels.blz",
    "only reads": "lc_model_safe/every_element_lent_to_a_reader.blz",
    "const": "../test/test_lc_model_arena_arith_rejects.blz :: arena_ptr_plus_const_one_registers",
}
# Programs whose replay found what a walk read and no note named: the type of a callee's result; the reading of a callee that
# a call makes there and then; a body asked about by the number of a reading of it; and a set compared by its order.
FOUND = [
    "../test/test_lc_model_by_value_rejects.blz :: returned_two_object_in_reset_read",
    "../test/test_lc_model_c_unknown_arena_rejects.blz :: task_on_c_arena_spawned_by_callee",
    "../test/test_lc_model_own_object_rejects.blz :: own_arena_mutual_twice_u",
    "lc_model_safe/checked_with_a_closer_reading_of_a_recursion_s.blz",
    "lc_model_unsafe/walked_again_though_it_said_the_same_u.blz",
    # A callee's reading with pairs, found by a key made of the paths' numbers, which the replay gives in another order.
    "lc_model_door/one_object_by_two_names_twice.blz",
    "lc_model_door/one_object_by_two_names_in_a_hash.blz",
    "lc_model_door/one_object_by_two_names_in_a_recursion.blz",
    "../test/test_lc_model_two_readings_rejects.blz :: told_after_the_rounds_through_std",
    "../test/test_lc_model_two_readings_rejects.blz :: told_through_std_by_the_whole_reading_alone",
    "../test/test_lc_model_newest_object_rejects.blz :: newest_summary_two_names_vec_u",
    # A set of types, written in the order of their numbers.
    "lc_model_door/a_set_of_types_in_another_order.blz",
    # What a free runs, which E001 is judged by.
    "lc_model_door/a_free_runs_what_was_registered.blz",
    # Two bodies that a question called by one name.
    "lc_model_door/two_tests_of_one_name.blz",
    "lc_model_door/two_tests_of_one_name_beside.blz",
]
# TWO MORE FORMS OF EACH PROGRAM. A walk is handed what earlier walks left, and in a program that says each thing once most of it is
# made in the walk itself. `main` by another name has callers that nobody knows of; its body written twice has a second walk
# that asks for all that the first one left. (Neither is run: they are only walked, and a program that has no such form, or is refused
# before the model is asked, is counted.)
def body(m, name):
    """`main` under another name: only the program's own `main` has an ambient arena, so one that uses it is handed it."""
    uses = re.search(r'\bambient\b|\balloc \w|\bf"', m[2])
    return f"fn {name}(){' allocs' if uses else ''}{m[1]}\n{m[2]}end"


def renamed(src):
    m = MAIN.search(src)
    return m and src[:m.start()] + body(m, "zz_main") + src[m.end():]


def twice(src):
    m = MAIN.search(src)
    if not m: return None
    # (In two branches: where the first never returns, a call after it is no part of the program.)
    # (A body that hands a failure on gives one, and so its call does.)
    on = "?" if re.search(r"(?<!\?)\?(?![?.])", re.sub(r'"(?:\\.|[^"\\])*"|//.*', "", m[2])) else ""
    calls = f"for zz in 0 .. 2\n        if zz == 0\n            zz_a(){on}\n        else\n            zz_b(){on}\n        end\n    end"
    return src[:m.start()] + body(m, "zz_a") + "\n\n" + body(m, "zz_b") + f"\n\nfn main(){m[1]}\n    {calls}\nend" + src[m.end():]


MAIN = re.compile(r"^fn main\(\)(.*)\n((?:.*\n)*?)end$", re.M)
FORMS = {"main renamed": renamed, "main twice": twice}
# The kinds and the things handed that no program shows: each says why it is kept.
UNSHOWN = {
    "given": "asked only while the graph behind `goes` and `unseen` is made, whose answers a walk notes whole",
    "event": "asked only while the graph behind `goes` and `unseen` is made, whose answers a walk notes whole",
    "reaches": "asked only by the pass over the program's ways (src/lcm_ways.blz), after the walks: no part of what one says",
    "called": "asked only by the pass over the program's ways (src/lcm_ways.blz), after the walks: no part of what one says",
    "leaves": "asked only by the walk that writes a refused program's texts, which isn't replayed (src/lcm_again.blz)",
    # Of all the programs of the gate (tools/lc_model_gate.py) none shows these two.
    "table sets_meet": "kept by the numbers of the lists of types, which are emptied, so it is too: a number of it would mean another list",
    "keeps two of one name": "the lowering names each body apart (VirClo_run), and that it did is asked: where it fails nothing may be kept",
}
# What is kept by the numbers of the lists of types has those lists beside it when it is left filled. A list that is left hides questions by
# itself, so in each of these programs one more is hidden than `path_tys` alone hides.
BY_LISTS = {
    "table meet_memo": "../rosetta/028_imports/main.blz",
    "table meet_rows": "../rosetta/503_http_ws_json/main.blz",
    "table set_leads": CLOSED + "1109_made_by_closure_param",
    "table two_memo": "../test/test_lc_model_c_reads_rejects.blz :: c_keeps_field_of_param_callee_resets_then_c_reads",
}
DROPS = {
    "apart": FIRST, "sum": FIRST, "text": FIRST,
    "fine": CLOSED + "1005_literal_resets_handed_element",
    "adds": "../test/test_lc_model_two_readings_rejects.blz :: a_call_joins_two_of_three_in_a_recursion_u",
    "back": "../test/test_lc_model_ambient_end_rejects.blz :: ambient_end_exit_on_one_path_u",
    "authored": "../test/test_lc_model_callee_cleanup_rejects.blz :: cleanup_and_its_members_cleanup_destroy_one_arena",
    # What a walk leaves, taken from one made again: each is compared.
    "ran": "lc_model_door/a_free_runs_what_was_registered.blz",
    "answers": "lc_model_door/word_beside_a_closure.blz",
    "made": "../test/test_lc_model_own_object_rejects.blz :: own_cleanup_inside_u",
    "reads": FIRST,
    # One question of another number, when what a walk noted is asked again of the program.
    "question": FIRST,
    # The tables that hold what a question was answered, left filled by the walks before; and a body that a walk split, which its
    # note would have as it was.
    "tables emptied": FIRST,
    # Each of those tables alone. (`path_tys` is four fields: the lists of types, with what their numbers are kept by.)
    "table tid_ptr_ok": FIRST, "table tid_hd_ok": FIRST, "table tid_ms_ok": FIRST, "table arena_memo": FIRST, "table within_memo": FIRST,
    "table tid_arenas": "../rosetta/009_compose/main.blz",
    "table plain_memo": "../rosetta/050_heap_alloc/main.blz",
    "table path_tys": "../rosetta/007_closures/main.blz",
    "table ref_tid": "../test/test_lc_model_recursive_group_rejects.blz :: ring_cleanup_other_walk_not_made_yet_u",
    "table points_memo": "lc_model_door/a_set_of_types_in_another_order.blz",
    "table flat_led": "lc_model_unsafe/handle_c_holds_learned_after_its_reset_was_walked.blz",
    "table tid_mp_ok": "lc_model_unsafe/error_text_inner_pointer_in_vec_u.blz",
    "table part_pairs": "lc_model_unsafe/error_text_inner_pointer_in_vec_u.blz",
    **BY_LISTS,
    "another's form": "lc_model_door/asked_of_a_step_before_a_split.blz",
    "a form changed": "lc_model_safe/dead_push_in_a_callee_beside_a_renewed_field_s.blz",
}
# Of each reason: a program, and the reason that always holds beside it ("" for none).
OWN_OBJECT = "../test/test_lc_model_own_object_rejects.blz :: own_cleanup_inside_u"
KEEPS = {
    "keeps a closer walk": ("lc_model_door/one_object_by_two_names_twice.blz", ""),
    "keeps a walk by parts": (OWN_OBJECT, "keeps a closer walk"),
    "keeps another's reading": ("lc_model_safe/checked_with_a_closer_reading_of_a_recursion_s.blz", "keeps a closer walk"),
    "keeps one not judged": (CLOSED + "1005_literal_resets_handed_element", ""),
    "keeps a finding": ("lc_model_door/one_object_by_two_names_in_a_hash.blz", ""),
    "keeps an exact finding": (OWN_OBJECT, "keeps a finding"),
    "keeps a debt": ("../test/test_lc_model_chain_arena_rejects.blz :: chain_captured_arena_replaced_u", ""),
}
OF_THE_COMPILER = "lc_model_door/keeps_the_handle.blz"
CLEANUPS = "../test/test_lc_model_callee_cleanup_rejects.blz :: "
NOTED = {
    "arenas_off": FIRST, "arenas_on": FIRST, "b_first": FIRST, "b_n": FIRST, "b_op": FIRST, "b_t0": FIRST, "b_t1": FIRST,
    "b_term": FIRST, "by name": FIRST, "complete": FIRST, "emitted": FIRST, "is back": FIRST, "l_kind": FIRST, "l_ty": FIRST,
    "name": FIRST, "o_a": FIRST, "o_kind": FIRST, "o_text": FIRST, "order_by": FIRST, "p_arg": FIRST, "p_kind": FIRST,
    "p_local": FIRST, "p_parent": FIRST, "p_text": FIRST, "parts": FIRST, "pool": FIRST, "recursion": FIRST, "refining": FIRST,
    "runs": FIRST, "s_a0": FIRST, "s_block": FIRST, "s_dst": FIRST, "s_kind": FIRST, "s_n": FIRST, "s_sub": FIRST,
    "s_text": FIRST, "split_tried": FIRST, "written in": FIRST,
    "in file": "lc_model_door/two_tests_of_one_name.blz",
    "alone": "../test/test_lc_model_c_unknown_arena_rejects.blz :: task_on_c_arena_spawned_by_callee",
    "as written": CLOSED + "1005_literal_resets_handed_element",
    "as written with": "../std/concurrency.blz",
    "authored": CLEANUPS + "cleanup_and_its_members_cleanup_destroy_one_arena",
    "b_orig": "lc_model_unsafe/walked_again_though_it_said_the_same_u.blz",
    "back of": "../test/test_lc_model_ambient_end_rejects.blz :: ambient_end_exit_on_one_path_u",
    "counts": CLOSED + "1005_literal_resets_handed_element",
    "d_node": "../rosetta/051_channel_transit/main.blz",
    "fine": CLOSED + "936_local_address_in_cleanup_object",
    "l_bid": CLOSED + "1005_literal_resets_handed_element",
    "l_kind of a callee": "../test/test_lc_model_by_value_rejects.blz :: returned_two_object_in_reset_read",
    "l_name": "lc_model_safe/good_result_ok_arm_s.blz",
    "l_root": "../test/test_lc_model_error_text_rejects.blz :: error_text_in_a_closure_pointer_dead_u",
    "l_ty of a callee": "../rosetta/009_compose/main.blz",
    "line": "../test/test_lc_model_recursive_group_rejects.blz :: ring_cleanup_other_walk_not_made_yet_u",
    "o_b": "lc_model_door/captured_by_a_task.blz",
    "o_n": "lc_model_door/captured_by_a_task.blz",
    "parent": "lc_model_door/captured_by_a_task.blz",
    "s_aux": "lc_model_safe/every_element_adds_between_levels.blz",
    "s_flags": "../test/test_lc_model_ambient_end_rejects.blz :: ambient_end_exit_on_one_path_u",
    "s_node": CLOSED + "1005_literal_resets_handed_element",
    "s_orig": "lc_model_unsafe/walked_again_though_it_said_the_same_u.blz",
    "template": "lc_model_door/word_beside_a_closure.blz",
    "untyped": "../rosetta/050_heap_alloc/main.blz",
    "wd_of": "../test/ablated/unkept_kept_word.blz",
    "word": "../test/ablated/unkept_kept_word.blz",
    "wide": OF_THE_COMPILER,
    "none_at": "lc_model_unsafe/doc_that_owns_its_arena_loop_cond_u.blz",
    "unsplit": "lc_model_safe/number_pushed_asked_twice_s.blz",
}
# Cases that are asked about in another way: the module as it is, by `verify`; one that is an entry file of the compiler's own tree;
# and a word that only that tree may write.
VERIFIED = {"../std/concurrency.blz"}
ABLATED = {"../test/ablated/unkept_kept_word.blz": "E_UNKEPT", "lc_model_door/word_beside_a_closure.blz": "E_UNKEPT"}
# A walk of `main` here has to make a reading of `f` itself, which nobody made before it.
HANDED = "lc_model_door/one_object_by_two_names_twice.blz"
MAKES = "../test/test_lc_model_own_object_rejects.blz :: own_cleanup_inside_u"
PAIRS = [
    ("never_returns", "may_return", "work"),
    ("c_reads_yes", "c_reads_no", "work"),
    ("c_keeps_yes", "c_keeps_no", "work"),
]
# The programs of tools/lc_model_door/ that are refused, and as what; each other one there is accepted. That directory is no part of
# what the shipped-.blz gate compiles (tools/blz_corpus.sh), so they are held to it here.
REFUSED = {
    "a_free_runs_what_was_registered": "E001",
    # (Three that are safe: what they are refused for is what the first question was answered.)
    "asked_of_a_push_before_a_split": "L015", "asked_of_a_step_before_a_split": "L021", "asked_of_c_before_a_split": "L015",
    "a_set_of_types_in_another_order": "L015",
    "c_keeps_yes": "L015", "c_reads_no": "L015", "c_reads_yes": "L015", "captured_by_a_task": "L015", "may_return": "L015", "runs_no": "L015",
    "one_object_by_two_names_twice": "L015", "one_object_by_two_names_in_a_hash": "L015", "one_object_by_two_names_in_a_recursion": "L015",
}
# KINDS THAT GO BY THE FORMS AT THAT MOMENT. What the model keeps of them (the graph of src/lcm_reach.blz, and whether a push may
# fail) is made at the first question. In each program a function that is walked first asks one; then a walk of another has a callee
# split, which takes out a statement that no run reaches. The replay asks of the program as it is after that walk. Such notes are no
# later compile's to use: these say that the replay sees it, where asking the kept answer again would compare it with itself.
EARLIER = {
    "goes": "asked_of_a_step_before_a_split",
    "unseen in its block": "asked_of_c_before_a_split",
    "unseen": "asked_at_an_end_before_a_split",
    "push fails": "asked_of_a_push_before_a_split",
}
# Two whose verdicts differ by what the program runs, and `work` is walked to the same with the same notes: that is asked of the
# program after its walks, so no verdict of `work` hangs on something that its notes don't have.
AFTER = ("runs_yes", "runs_no", "work")
END = re.compile(r"^LCMODEL again part=0/1 all=(\d+) digest=\d+ groups=(\d+) differ=(\d+) .*? left=(\d+) ", re.M)


def run(blitzc, case, form=None, **more):
    """What the compiler says of `case` with each of its groups walked again, or None where it has no such form."""
    with tempfile.TemporaryDirectory() as tmp:
        at = gate.case_program(case, tmp)
        if at is None: return None
        if form:
            # (Beside what it imports; an installed project's directory is a copy already.)
            with open(os.path.join(at[1], at[0]), encoding="utf-8", errors="replace") as fh: src = FORMS[form](fh.read())
            if src is None: return None
            home = os.path.dirname(os.path.join(at[1], at[0]))
            if not home.startswith(tmp):
                if re.search(r'^import "(?!std/)', src, re.M): return None
                # (Each C header that it names keeps its place beside the program, with those next to it.)
                to = os.path.join(tmp, "beside/the/form")
                os.makedirs(to)
                for d in {os.path.dirname(h) for h in re.findall(r'\bheader: "([^"<]+)"', src)}:
                    os.makedirs(os.path.join(to, d), exist_ok=True)
                    for h in glob.glob(os.path.join(home, d, "*.h")): shutil.copy(h, os.path.join(to, d))
                home = to
            at = (os.path.join(home, "zz_form.blz"), at[1])
            with open(at[0], "w", encoding="utf-8") as fh: fh.write(src)
        env = dict(gate.clean_env(), BLITZ_LC_MODEL="1", BLITZ_LC_AGAIN="1", **more)
        if case in ABLATED: env["BLITZ_ABLATE"] = ABLATED[case]
        if case == OF_THE_COMPILER:      # (Copies: a link leads to this tree. `lc_unkept.blz` is what tells the compiler's.)
            env.update(BLITZ_HOME=tmp, BLITZ_UNKEPT_HANDLES="1")
            for d in ("std", "lib"): shutil.copytree(os.path.join(REPO, d), os.path.join(tmp, d))
            os.mkdir(os.path.join(tmp, "src"))
            shutil.copy(os.path.join(REPO, "src/lc_unkept.blz"), os.path.join(tmp, "src"))
            at = (shutil.copy(at[0], os.path.join(tmp, "src/main.blz")), tmp)
        p = subprocess.run([blitzc, "verify", at[0]] if case in VERIFIED else [blitzc, at[0], "/dev/null"], cwd=at[1], env=env, capture_output=True, text=True, errors="replace")
        return p.stderr + f"\nexit {p.returncode}\n"


def differ(said):
    """How many groups said something else, or None where not each was walked again."""
    ends = END.findall(said or "")
    if not ends or any(int(a) != int(g) + int(k) or int(a) == 0 for a, g, d, k in ends): return None
    return sum(int(d) for a, g, d, k in ends)


def earlier(said):
    """The kinds of the questions that were answered otherwise when they were asked again, and how many groups differ in a walk."""
    again = re.findall(r"^LCMODEL again\tasked again\t(.*)$", said or "", re.M)
    return {max((k for k in kinds() if q.startswith(k + " ")), key=len, default=q) for q in again}, len(re.findall(r"^LCMODEL again\t(?!asked again\t)", said or "", re.M))


# The files that answer a question themselves, from the program's bodies.
BY_THE_FORMS = ("lcm_reach.blz", "lcm_renew.blz")


def kinds(files=("lcm_ask.blz",) + BY_THE_FORMS):
    """Each kind of question of the door, or of @files of it, by the names its notes are kept under."""
    text = "\n".join(open(os.path.join(REPO, "src", f), encoding="utf-8").read() for f in files)
    out = set(re.findall(r'\bq\.(?:\w+Told|isNew|told|note)\("([^"]+)"', text)) | set(re.findall(r'\bask\.answered\("([^"]+)"', text))
    # (LcmReach_unseen names its two in a local.)
    return out | set(re.findall(r'\bwhat(?:: string)? = "([^"]+)"', text))


def drops():
    text = open(os.path.join(REPO, "src/lcm_again.blz"), encoding="utf-8").read()
    return set(re.findall(r'\b(?:drop\.eq\(|LcmAgain_leaves\(a, drop, )"([^"]+)"\)', text))


def asked_again():
    """The kinds that can be asked again by their words: what LcmAgain_answer and Ask_again have a line for."""
    of = lambda f, name: re.search(rf"^fn {name}\(.*?^end$", open(os.path.join(REPO, "src", f), encoding="utf-8").read(), re.M | re.S)[0]
    return set(re.findall(r'\bw\.eq\("([^"]+)"\)', of("lcm_again.blz", "LcmAgain_answer") + of("lcm_ask.blz", "Ask_again")))


def noted():
    text = "".join(open(os.path.join(REPO, "src", f), encoding="utf-8").read() for f in ("lcm_note.blz", "lcm_again.blz"))
    return set(re.findall(r'LcmNote_(?:say|col)\w*\(n, "([^"]+)"', text))


def width():
    """How many compiles at once: tools/fanout.sh's answer, the bound every fan-out of the tree takes."""
    return max(1, int(subprocess.run([os.path.join(REPO, "tools/fanout.sh"), "jobs"], capture_output=True, text=True, errors="replace", check=True).stdout.split()[-1]))


# EVIDENCE(src-lcm-ask): a fact that the note of a walk lacks or says wrong (`wide` and `word` are two) is a difference
def main():
    args = sys.argv[1:]
    jobs = int(args[args.index("--jobs") + 1]) if "--jobs" in args else width()
    if not args or args[0].startswith("--"): sys.exit(__doc__)
    blitzc = os.path.abspath(args[0])
    bad = []
    for what, have, rows in (("question", kinds(), SHOWN), ("thing handed or left", drops(), {**DROPS, **KEEPS}), ("fact", noted(), NOTED)):
        for k in sorted(have - set(rows) - set(UNSHOWN)): bad.append(f"no program shows that the replay needs the {what} `{k}`: add its row")
        for k in sorted(set(rows) - have): bad.append(f"the {what} `{k}` has a row, and the source has none")
    for k in sorted(set(UNSHOWN) - kinds() - drops()): bad.append(f"`{k}` is listed as shown by no program, and the source has none")
    after = {k for k, why in UNSHOWN.items() if "after the walks" in why}
    for k in sorted(kinds() ^ after ^ asked_again()): bad.append(f"`{k}`: a kind that a walk notes has to have a line in Ask_again or LcmAgain_answer, by which a later compile asks it, and no other kind has one")
    every = "--all" in args
    cases = sorted(set(SHOWN.values()) | set(DROPS.values()) | {c for c, _ in KEEPS.values()} | set(NOTED.values()) | set(FOUND) | {MAKES} | set(gate.all_cases() if every else []))
    # (`only reads` keeps nothing of what it was answered: SHOWN has its row.)
    for k in sorted(kinds(BY_THE_FORMS) - {"only reads"} ^ set(EARLIER)): bad.append(f"`{k}`: EARLIER has one program of each kind that goes by the forms of the moment, and of no other")
    # (Those of EARLIER have to differ: they are run apart, below.)
    cases = [c for c in cases if c not in {f"lc_model_door/{n}.blz" for n in EARLIER.values()}]
    pairs = [f"lc_model_door/{n}.blz" for p in PAIRS + [AFTER] for n in p[:2]]
    groups, formed, unformed, forms = 0, 0, 0, set(FORMS)
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        plain = {c: pool.submit(run, blitzc, c) for c in sorted(set(cases) | set(pairs))}
        deaf = {k: pool.submit(run, blitzc, c, BLITZ_LC_AGAIN_DEAF=k) for k, c in SHOWN.items()}
        kept = {k: pool.submit(run, blitzc, c, BLITZ_LC_AGAIN_DROP=k) for k, c in DROPS.items()}
        wrong = {k: pool.submit(run, blitzc, c, BLITZ_LC_AGAIN_SPOIL=k) for k, c in NOTED.items()}
        plain.update({(c, f): pool.submit(run, blitzc, c, f) for c in sorted(set(cases) | set(pairs)) if c not in VERIFIED and c != OF_THE_COMPILER for f in FORMS})
        keeps = {k: [pool.submit(run, blitzc, c, BLITZ_LC_AGAIN_LIST="1", BLITZ_LC_AGAIN_DROP=what) for what in (beside, "+".join(filter(None, (beside, k))))] for k, (c, beside) in KEEPS.items()}
        lists = {k: pool.submit(run, blitzc, c, BLITZ_LC_AGAIN_DROP="table path_tys") for k, c in BY_LISTS.items()}
        before = {k: pool.submit(run, blitzc, f"lc_model_door/{n}.blz") for k, n in EARLIER.items()}
        said = {(n, body): pool.submit(run, blitzc, f"lc_model_door/{n}.blz", BLITZ_LC_AGAIN_SAY=body) for a, b, body in PAIRS + [AFTER] for n in (a, b)}
        for c, r in plain.items():
            n = differ(r.result())
            if isinstance(c, tuple):
                # (One with no walk: its program imports a file beside it, has no such `main`, or is refused before the model is asked.)
                if n is None and (r.result() is None or r.result().endswith("\nexit 1\n") and re.search(r"^\w+Error at .*: [A-Z]+_?\w*: ", r.result(), re.M) and "LCMODEL " not in r.result()):
                    unformed += 1
                    continue
                formed += 1
                forms.discard(c[1])
                c = " with ".join(c)
            elif r.result() is None and every: continue
            if n is None: bad.append(f"{c}: not each group was walked again")
            elif n: bad.append(f"{c}: {n} groups say something else when they are walked alone by what their walk noted\n" + "\n".join(l for l in r.result().split("\n") if l.startswith(("LCMODEL again\t", "    ")))[:2000])
            groups += sum(int(g) for a, g, d, k in END.findall(r.result() or ""))
        if not re.search(r"^LCMODEL again .* makes=[1-9]", plain[MAKES].result() or "", re.M): bad.append(f"{MAKES}: no walk makes a reading of another body, so none here is made again")
        if not re.search(r"^LCMODEL again .* pairs=[1-9]", plain[HANDED].result() or "", re.M): bad.append(f"{HANDED}: no walk is handed a reading with pairs, so nothing here asks whether it is found")
        there = {os.path.basename(p)[:-4] for p in glob.glob(os.path.join(HERE, "lc_model_door", "*.blz"))}
        for n in sorted(set(REFUSED) - there): bad.append(f"REFUSED has {n}, and tools/lc_model_door/ has not")
        for n in sorted(there):
            by = plain.get(f"lc_model_door/{n}.blz") or next((before[k] for k in EARLIER if EARLIER[k] == n), None)
            if by is None:
                bad.append(f"lc_model_door/{n}.blz: no row names it, so nothing walks it")
                continue
            out = by.result() or ""
            want, as_said = REFUSED.get(n), re.search(rf"^(?:\w+Error at .*?: )?{REFUSED.get(n, '-')}: ", out, re.M)
            if (out.endswith("\nexit 1\n") and as_said is not None) if want else out.endswith("\nexit 0\n"): continue
            bad.append(f"lc_model_door/{n}.blz is not {'refused as ' + want if want else 'accepted'}")
        for what, rows, by in (("answered and not noted", deaf, SHOWN), ("kept from it", kept, DROPS), ("said wrong in the note", wrong, NOTED)):
            for k, r in rows.items():
                # (A walk by a wrong note may stop, too. One that lacks something has to say what: a stop would tell of any fault.)
                d = differ(r.result())
                if d == 0: bad.append(f"{by[k]}: `{k}` {what}, and the replay says nothing of it")
                if d is None and rows is not wrong: bad.append(f"{by[k]}: `{k}` {what}, and not each group was walked again: that is no difference")
        for k, rs in keeps.items():
            # (Counted: a group that is walked twice may be kept of one walk alone.)
            of = [collections.Counter(re.findall(r"^LCMODEL again-keeps\t(.*)$", r.result() or "", re.M)) for r in rs]
            if not of[1] - of[0]: bad.append(f"{KEEPS[k][0]}: the rule that `{k}` leaves out keeps nothing back here")
        for k, r in lists.items():
            hidden = [set(re.findall(r"^LCMODEL again\tnot noted\t.*$", x.result() or "", re.M)) for x in (r, kept[k])]
            if not hidden[1] - hidden[0]: bad.append(f"{BY_LISTS[k]}: `{k}` hides no question that the lists of types alone don't")
        for k, r in before.items():
            what, other = earlier(r.result())
            if differ(r.result()) is None or what != {k} or other: bad.append(f"lc_model_door/{EARLIER[k]}.blz: asked again after a later walk, `{k}` alone has to be answered otherwise; the replay finds {sorted(what) or 'nothing'}, and {other} walks that differ")
        if "LCMODEL again\tkept\tfirst\n" not in (kept["another's form"].result() or ""): bad.append("the rule that keeps no such group is left out, and none is said to be kept (LcmAgain_keeps)")
        for f in forms: bad.append(f"no program was walked with {f}")
        for a, b, body in PAIRS:
            of = [said[n, body].result() for n in (a, b)]
            ends = [re.findall(r"^LCMODEL (?:told\t|verdict \w+).*?(?= bodies=|$)", s, re.M) for s in of]
            asked = [sorted(set(re.findall(r"^LCMODEL asked\t(.*)$", s, re.M))) for s in of]
            if ends[0] == ends[1]: bad.append(f"{a}, {b}: the same is said of both, so the pair shows nothing")
            if not asked[0] or not asked[1]: bad.append(f"{a}, {b}: `{body}` notes nothing")
            was = [dict(l.split("\t", 1) for l in x) for x in asked]
            if not any(was[1].get(q, v) != v for q, v in was[0].items()): bad.append(f"{a}, {b}: no question that `{body}` noted is answered in another way")
        # (The closer walks of the one that is refused ask more.)
        of = [said[n, AFTER[2]].result() for n in AFTER[:2]]
        was = [dict(l.split("\t", 1) for l in re.findall(r"^LCMODEL asked\t(.*)$", s, re.M)) for s in of]
        ends = [re.findall(r"^LCMODEL verdict (\w+)", s, re.M) for s in of]
        if ends[0] == ends[1]: bad.append(f"{AFTER[0]}, {AFTER[1]}: one verdict, so the pair shows nothing")
        if not was[0] or any(was[1].get(q) != v for q, v in was[0].items()): bad.append(f"{AFTER[0]}, {AFTER[1]}: `{AFTER[2]}` asks something that is answered in another way: whether anything runs is asked after a walk, and not in it")
    for b in bad: print("✗ " + b)
    if bad: sys.exit(1)
    print(f"✅ lc_model_again: {len(plain) - formed - unformed} programs, and {formed} more forms of them ({unformed} have none), {groups} groups walked again by their notes, none differs; {len(deaf)} kinds of question and {len(kept)} things handed or left, each found where it is withheld, {len(keeps)} reasons to keep nothing, each where it holds a group back, and {len(wrong)} facts of the note, each where it is wrong; {len(before)} kinds asked before a body was split, each found; {len(PAIRS)} pairs told apart")


if __name__ == "__main__": main()
