#!/usr/bin/env python3
"""
THE PROGRAMS OF tools/lc_model_convergence.py — programs that combine the
features a lifetime depends on.

WHY. The holes found in the lifetime model were combinations nobody had written
down (two cleanups on one arena, two parameters naming one local, one name for
two arenas). A list of those says whether they are fixed; it cannot say how many
more there are. This draws programs from a distribution that knows nothing of
what a checker answers: the weight of every choice below is fixed whatever any
compiler says of it, and no axis value names a defect.

FOUR FAMILIES. The first is a census, the others are drawn at random.
  pairs      one value's life, written out: it is MADE in an arena, KEPT
             somewhere, the arena is FREED, and the value is READ. Each of AXES
             is one choice of that sentence. Every pair of axis values some
             program can hold is in a row, and in up to three where a value is one
             that known holes are made of (THIN); so is every three values of the
             axes that decide together which arena a name stands for (NAMING), or
             which one a part of the value is in (SOURCE), with the plainest value on
             every other axis (PLAIN): a checker's verdict is one bit, so a row
             that is unusual in six ways and refused for one of them says nothing
             of the other five. Every pair is in a row written to read nothing
             freed too, where one can hold it; such a row holds many pairs at once
             (all_safe). Each way a part can be written (a form) stands beside every
             axis value of the rows that write the part, once, and not in each row.
             The memory is an arena's, or a binding's own whose address was kept;
             the reader is a statement, a branch's condition, a subscript, a
             task, or a cleanup of the reset that frees it.
  scenario   the same sentence with two to six axes drawn at random.
  chain      one pointer carried from place to place in up to three hops (HOPS)
             before the free: what varies is each hop's way, the order the steps
             stand in (a line, a shuffled line, a loop whose turns let a late
             step reach an early one), which run of them is a helper's body,
             with a parameter for each place or for each mention of one, and
             what names each arena.
  soup       no sentence: random typed statements over several arenas, objects,
             slots, containers, cleanups, helper functions with random bodies,
             loops and closures (SOUP_FEATURES, one to four per program), with
             one or two frees and one or two reads placed at random. One in seven
             is a callee that reaches its caller's objects by random paths over
             holders of holders (Paths), one in seventeen is expressions over
             the address of a struct literal (Literals), and one in ten is a group
             of two to sixteen functions that call each other (Groups), and one in
             fourteen is about the word `unkept` (Words).

A PROGRAM'S TRUTH IS NOT KNOWN HERE. Nothing below says SAFE or UNSAFE: the
tool runs every program. What this file owes is that the run can decide: every
branch is on one of two inputs (`g0`, `g1`), read from stdin, or on a loop's
constant counter, so the four inputs are every path; every loop and recursion
has a constant bound; every pointer is set before it is read; a task is joined,
or gated by a channel or by a number in memory (`until`) that is set once the
free is done, so its schedule does not decide what it reads. A program whose
entry is a test holds its inputs as rows, one for each path.

ONE WAY OF SEVERAL. Where a value is written in more than one form (an `if`, an
`elif`, a loop's `break`), the form is picked by a hash of the row, so a row is
one program, unless it is asked for; its tag is `form=<what>:<n>`. A value that holds two
arenas is returned by a function or written in place (`form=two`): a model that judges one
and not the other is met by both. The second arena of such a pair is also reached from a
pointer to another (`carrier=pair_offset`), in each spelling of the step (`form=offset`: up, down,
by two of three, through a callee, through a field), and
a heap owner of an arena is a struct or a `resource`, or a callee made it and left the arena in it (`form=heap`).

MEMORY NOBODY STORED IN (`keep=unwritten`, #1702) holds what the runtime left there: an old
address, or null where it clears what it hands out. The program looks at the word before it reads
through it, says on stderr which it is (OLD, UNSET), and stores a value where it is null: so with a
runtime that clears it the program goes on and is safe, and with one that doesn't it is unsafe.

A TWIN (twin()) is a row's program with its read moved past the free: the same
row with order `stale`, written in the same forms. A program whose read already
follows the free, and a chain or a soup program, has none.

THE WORD `unkept` (`word=`, Words) is its author's: *no callee kept memory of this arena that is used after this free*.
A program that has it may read freed memory and still be one to accept, so its run does not say which it is: whose the failure
is has to be known too. lasting() writes the twin that says it, the same program with what the word answers for made in an
arena that nothing frees; the tool runs both (Truth.whose). The generator says what the word answers for by what it writes and
by nothing a checker answers: a callee's keep, in memory the function's caller owns, of memory the callee makes in an arena
every free of which the function writes has the word. What the twin can't tell: a value whose container keeps its arena's
handle too is one keep to it, and what a callee kept in an object that the function made and gave to its caller lasts in Words.
It errs to the word's there, and such a program accepted is counted as no hole. And it gives no evidence of what a callee hands
to C, which keeps it (`keep=c`): the twin does not make that last, by IDIOMS.md's sentence (the word is about memory *the
caller owns*, and C's is not), so such a program is UNSAFE by that sentence and by no measurement.
plain() is the program with each free written plain, and it has to be refused.

A COMBINATION NO PROGRAM HOLDS is refused by a RULES entry with its reason, and
the tool prints the pairs left out with it. No program can hold two values that
contradict each other by what AXES says they mean (a function that never
returns returns nothing), or that the compiler refuses together, with the code in the reason (a
channel carries no pointer, L007): the tool's self-test writes each of those and
asks. Any other pair left out could be written, and says `not written` (NO) and
what it would take. It is never that a checker of lifetimes refuses the program.

NAMES. `T$` starts every type's name and `f$` every function's: empty in a file
of one program, the program's own prefix where the tool puts many in one file.
"""
import itertools
import random
import re
import zlib

# ── The scenario's axes ─────────────────────────────────────────────────────
AXES = {
    # what the memory is: `holder` is an object that names an arena, `error` an Error's text, `number` one integer of
    # an object, `arena` the arena itself, `channel` a channel made on it
    "kind": ["string", "object", "struct", "vec", "vec_string", "vec_vec", "vec_object", "map", "union", "result", "raw",
             "error", "holder", "number", "arena", "channel", "deque", "pool"],
    # how it is made: `clone` to `split`, and `fstring_here`, are ways to make its text; `mixed_*` puts the second
    # of its allocations in another arena; `dead_copy` copies, to another arena, what holds the value and says it is
    # dead (a Result that is not ok, a removed slot), and takes it from the copy; `left_error` is the text a function left
    # with through `?`, past a free of the arena the text goes to that the compiler's reading of its defers does not have
    # (`form=left` says how); `spread` takes it from a struct literal that spreads a holder of it and names another
    # field: a text's own field is declared with a default (`form=spread`)
    "make": ["direct", "callee", "clone", "derived_clone", "fstring", "builder", "split", "mixed_buffer", "mixed_elements",
             "recv", "grown", "ambient", "filled", "tried", "fstring_here", "cleanup_itself", "cleanup_on_other", "dead_copy",
             "left_error", "spread"],
    # where its pointer is kept: `c` is C's own memory, `c_slot` a field whose address C was handed first, which C then
    # writes the pointer into: as it is handed the pointer, or later and handed nothing, once the program has stored
    # over the slot (`form=slot`). `as_number`: a field that the pointer reaches as integers, read and written through a
    # pointer to the integer before each, moved by one (`form=words`). `unwritten`: a member of an object that is handed
    # out where another one was before its arena's reset, read before its first store, where the other one's held the
    # value (`form=unwritten` says how, and has the way that does store it)
    "keep": ["local", "field", "heap", "element", "map_value", "nested", "caller_slot", "returned", "c", "generic", "c_slot", "as_number", "unwritten"],
    # whose arena it is: what function the sentence is in, and who hands it the arena and the value
    "host": ["owner", "parameter", "with_block", "owner_called", "handed", "wide", "no_return", "by_value", "case_row"],
    # what holds the arena's handle
    "owner": ["local", "returned", "pair_field", "heap_field"],
    # how the arena is named where the value is made, and where it is freed
    # `offset` reaches it by moving a pointer off the other Arena member of the value that holds both (`form=moved` says how)
    "name_make": ["direct", "alias", "holder", "holder_value", "holder_element", "arena_element", "picked", "either", "set_by_alias", "offset"],
    "name_free": ["direct", "alias", "holder", "holder_value", "holder_element", "arena_element", "picked", "either", "set_by_alias", "offset"],
    # what frees it: an arena's reset or destroy, or the end of what a name stands for. `helper` is a type's own Show or
    # Equal, called by name, by a derived one, or by the compiler (an f-string, `assertEq`), in a plain or a generic body;
    # or a method a generic calls, whose type is a struct in one instance and a pointer to it in another. `std_frame_end` is
    # the end of a frame of std's, which handed the program's own code an address in it, and that code kept it (`form=std_calls`)
    "free": ["reset", "destroy", "moved", "renewed", "callee", "callee_chain", "callee_holder", "callee_destroys", "defer", "try_exit", "early_return",
             "cleanup", "registered", "c", "closure_param", "with_end", "function_exit", "turn_end", "frame_left",
             "own_cleanup", "cleanup_registers", "generic_callee", "helper",
             "arm_end", "if_const_end", "loop_var_end", "block_end", "temporary_end", "frame_end", "param_end", "std_frame_end"],
    # how the value gets past the free: `handed_*` through the function that frees; the rest (HELD) held in something else
    # while the free runs, and taken out of it after: a member of a struct, the address of a member (of the one that holds
    # it, or of the one before it), a union's payload, a Result's, the object a `ptr` leads to, a container's
    # element, what a callee stored it in, or the end of a list that a recursion made. `form=within` is what holds it in there.
    # `handed_past`: the function that frees hands it, past the free, to another that stores it, and gives back the object
    # that one stored it in (`form=past`)
    "carry": ["stays", "handed_returned", "handed_stored", "handed_wrapped", "handed_tried", "handed_generic", "handed_past",
              "in_member", "member_address", "in_union", "in_result", "as_void", "in_container", "by_callee", "by_recursion"],
    # what runs around the free. `in_two_names`: one callee is handed an object under two names, stores the value through
    # one, frees, and reads it through the other. `in_c` and `in_derived` are one function that frees and reads, C's or a derived helper's.
    # `earlier_turn`: each turn of a loop starts a reader of the place, stores there what the turn before made, and frees.
    # `moved_beside`: one callee ends an arena, itself or by a cleanup, and uses the one a pointer to its neighbour
    # reaches once it is moved by a number the callee is handed.
    # `late_name`: each turn of a loop stores in the place what the turn before made, makes another at the same line, reads
    # the place, and frees the arena that a name stood for one turn ago (`form=late`).
    # `kept_on`: each turn of a loop frees the arena and hands what the turn before made there to a callee, which keeps it in
    # an object it registers, makes another and hands that back: the cleanup of a later turn's free is the reader
    # (`form=keeps`).
    # `between_frees`: past the free, an object is made and a cleanup that reads it is registered on the arena; then a callee
    # stores the value in the object and frees the arena again, and the cleanup of that free is the reader (`form=between`).
    # `in_fstring`: the value is an f-string, freed while it is built. Past `in_c`, those that say cleanups: the free and
    # the read are both cleanups of one reset
    "around": ["none", "branch", "branch_else", "loop", "loop_back", "call", "call_chain", "recursion", "closure", "match_arm",
               "in_argument", "in_literal", "in_fstring", "task", "in_derived", "in_c", "in_two_names", "moved_beside", "earlier_turn", "late_name", "kept_on", "between_frees",
               "two_cleanups", "one_class_twice", "element_cleanups", "map_cleanups", "field_cleanups", "outer_cleanup",
               "mutual", "std_callback", "deque_cleanups", "pool_cleanups"],
    # who reads it, and how: one reader. `c_held` is C, through the copy it keeps
    "read": ["direct", "part_before", "raw_part", "raw_part_before", "callee", "callee_chain", "closure", "fstring", "clone", "equal", "iterate", "moved_on",
             "cleanup", "c", "task", "task_gated", "send", "condition", "flag", "index", "free_operand", "derived", "task_address", "task_sends", "c_held"],
    # what the free has to do with the read. `stored_late`: the reader starts before the free, and the value is stored
    # where it reads after the free. `unread`: nothing reads it past the free
    "order": ["stale", "remade", "other_arena", "read_first", "copied_out", "freed_twice", "apart", "stored_late", "unread"],
    # a second feature beside the sentence. `asked_early`: between a cleanup's registration and the free, code the
    # compiler makes (a contract, an event, a guard, a derived Equal, an assertion) holds a call that would reset the
    # cleanup's arena, and either runs it or does not (`form=asked`). `joins_nothing`: before the free, an arena is ended
    # that looks to be the one the task runs on and is not, so the task runs on (`form=joins`). `started_cleared`: the arena
    # of the spawn that starts the reader, or one of its arguments, is a call that resets the arena the task is started on
    # (`form=started`), where nothing is yet. `rewired`: before the free, the value is stored through one name of an object
    # and taken through another by a callee that frees an arena of its caller's, whose cleanup changes what the callee's
    # names lead to (`form=rewired`)
    "beside": ["nothing", "same_calls_on_other", "reseated_name", "cleanup_copies", "other_freed_first", "either_source",
               "twin_freed_first", "twin_freed_early", "overwritten", "ended_name", "asked_early",
               "joins_nothing", "started_cleared", "rewired"],
    # the arena a cleanup is registered on, or a task started on, and how it is named there: `pair_offset` is the second
    # arena of a pair, reached by moving a pointer to the first (`form=offset` says how it is written)
    "carrier": ["own", "holder", "holder_element", "arena_element", "set_by_alias", "pair_field", "pair_offset", "by_callee", "by_callee_holder", "by_generic"],
    # what becomes of the arenas once the sentence is said. `by_runtime`: the program destroys the ambient arena too, which
    # the runtime destroys as `main` returns, or ends the process or a `test` with memory of its own still stored where a
    # cleanup reads (`form=ended` says how)
    "ends": ["destroyed", "deferred", "left", "by_runtime"],
    # the word on the frees of the sentence's arena, `unkept(a.reset())`, in the function that writes them, F (which the
    # compiler's own source may write, and no program: src/lc_model.blz, "the word `unkept`"). Where F leaves the value in its caller's memory, `kept` is what the word answers for: a callee makes the
    # value and stores it there, and every free of its arena that F writes has the word. The others are what it does not answer
    # for. `own`: the value is F's own, by the store, by what a callee that keeps it hands back too, or by the callee F hands it
    # to (`form=own`), while a callee keeps something else, which the word does answer for. `one_plain`: a callee keeps it, and
    # one free of the arena has no word, the one that frees it or another (`form=plain`). `on_other`: a callee keeps it, and the
    # word is on another arena's frees, or on those of an arena of the same name in the block around (`form=on`). A kept handle
    # is `kind=arena`, and a free through a name of either of two arenas `name_free=either`, beside `kept`
    "word": ["none", "kept", "own", "one_plain", "on_other"],
}

TEXT = {"string", "struct", "vec_string", "map", "union", "result", "raw", "object", "error", "deque", "pool"}   # kinds with a string in them
BOXES = {"vec", "vec_string", "vec_vec", "vec_object"}
GROWS = BOXES | {"map", "deque"}
POINTERS = {"object", "holder", "number"}                                              # kinds that are a pointer to one thing
BARE = POINTERS | {"raw", "arena"}                                                     # kinds whose clone is the same pointer
CROSSES = {"string", "object", "raw", "holder", "number", "arena"}                     # kinds C can be handed
WORDS = {"string": 2, "object": 1, "holder": 1, "number": 1, "raw": 1, "arena": 1}         # ... in how many words
SLOTS = {"field", "heap", "nested", "caller_slot", "c_slot", "unwritten"}                                     # a place with an address of its own struct
PLACES = SLOTS - {"unwritten"} | {"local", "generic"}                                                  # ... or with an address at all
STORED_BY = PLACES                                                                     # ... and that a callee can be handed to store in
SCOPE = {"with_end", "function_exit", "turn_end", "frame_left"}                        # frees that are the end of the scope that owns the arena
BOUND = {"arm_end", "if_const_end", "loop_var_end", "block_end", "temporary_end", "frame_end", "param_end", "std_frame_end"}   # ... or of the one that holds the value itself
ENDS = SCOPE | BOUND
BINDING = {"moved", "renewed"}                                                         # frees that move or set the owner's binding
OVER = {"destroy", "moved", "callee_destroys"}                                         # frees the arena does not outlive
OPERAND = {"in_argument", "in_literal", "in_fstring"}
CALLS = {"call", "call_chain", "recursion", "mutual"}
HELD = {"in_member", "member_address", "in_union", "in_result", "as_void", "in_container", "by_callee", "by_recursion"}      # what holds the value while the free runs
NULLED = POINTERS | {"raw", "arena", "string"}                                         # kinds whose first word tells a value from memory that is zero
TURNS = {"late_name", "kept_on"}                                                        # loops that hand on what the turn before made
MANY = {"element_cleanups", "map_cleanups", "deque_cleanups", "pool_cleanups"}
ONE_RUN = {"two_cleanups", "one_class_twice", "field_cleanups", "outer_cleanup"} | MANY   # the free and the read are cleanups of one reset
GIVEN = {"handed", "wide", "no_return", "case_row"}                                    # hosts the value is made outside of
CALLED = {"parameter", "handed", "wide"}                                               # hosts that return to the caller the value can be left with
UNMADE = {"number", "arena", "channel", "holder"}
BY_CLEANUP = {"cleanup_itself", "cleanup_on_other"}
MAKES_TEXT = {"clone", "fstring", "builder", "split", "fstring_here"}
CLEANS = {"cleanup", "registered", "own_cleanup", "cleanup_registers", "callee_holder"}  # frees a reset in C could lead to
UNDERIVED = {"map", "deque", "pool", "union", "result", "error", "vec_vec", "channel"}     # Show, Equal and Hash refuse a field of these
UNCLONED = {"channel"}                                                                      # ... and Clone too
SENT = BARE - {"arena"} | {"vec_object"}                                               # an arena crosses a channel by value
POINTER_SENT = "a channel carries no pointer (L007)"
LATE_READS = {"cleanup", "task_address", "task_sends"}                                  # reads of a place, begun before what is read is there
TASKS = {"task", "task_gated", "task_address", "task_sends"}                                # reads that a task makes
ONE_RUN_READS = {"cleanup", "callee", "callee_chain", "closure", "equal", "condition", "flag", "c", "moved_on", "part_before"}   # what a cleanup reads by
LODGED = {"kept", "one_plain", "on_other"}                                                  # a callee makes the value, and stores it in its place
IN_TURNS = {"earlier_turn", "late_name", "kept_on"}                                       # loops whose turns make the value and store it
TWO_STEPS = {"part_before", "raw_part", "raw_part_before", "task_gated", "cleanup", "task_address", "task_sends"}   # reads that begin before the free

# (the two axes the rule reads, what they may not be together, why). A pair is left out for one of two reasons, and the
# tool prints them apart. The two values contradict each other by what each means above, or the compiler refuses every
# program that holds both, with the code the reason ends in: the self-test asks it (REFUSED). Everything else could be
# written and is not, and says so: NO + what it would take.
NO = "not written: "
RULES = [
    (("kind", "make"), lambda k, m: m in MAKES_TEXT and k in {"vec", "vec_vec", "holder", "number", "arena"}, "the kind holds no text, which is what this way makes"),
    (("kind", "make"), lambda k, m: m in MAKES_TEXT - {"fstring_here"} and k == "vec_object" or m in MAKES_TEXT and k == "channel", NO + "the text would be an element's, or a message's"),
    (("kind", "make"), lambda k, m: m in ("mixed_buffer", "mixed_elements") and k in {"string", "vec", "raw", "error", "number"},
     "the kind is one allocation, so it has no second part to place elsewhere"),
    (("kind", "make"), lambda k, m: m in ("mixed_buffer", "mixed_elements") and k in {"union", "result", "holder", "arena"}, NO + "a payload, or a field, of two allocations"),
    (("kind", "make"), lambda k, m: m in ("mixed_buffer", "mixed_elements") and k == "channel", NO + "the second part would be a message's"),
    (("kind", "make"), lambda k, m: m == "recv" and k in SENT, POINTER_SENT),
    (("kind", "make"), lambda k, m: m == "recv" and k == "arena", NO + "the arena handed on by value, through a `Channel<Arena>`"),
    (("kind", "make"), lambda k, m: m == "left_error" and k != "error", "only an Error's text is moved as a function leaves"),
    (("make", "host"), lambda m, h: m == "left_error" and h == "case_row", NO + "the row's maker would hand one arena twice"),
    (("kind", "make"), lambda k, m: m == "grown" and k in ("string", "error"), "the kind is text, which does not change once it is made"),
    (("kind", "make"), lambda k, m: m == "grown" and k not in GROWS | {"string", "error"}, NO + "what would grow is a container it holds, or the one it points into"),
    (("kind", "make"), lambda k, m: k == "arena" and m in BY_CLEANUP, NO + "the cleanup would make an arena"),
    (("kind", "make"), lambda k, m: m == "dead_copy" and k in BARE | BOXES | {"struct"}, NO + "the dead part is zero in the copy (#1513), and a read through it, or of its first element, stops the program: it would be tested first"),
    (("make", "read"), lambda m, r: m == "dead_copy" and r in ("c", "c_held"), NO + "C reads the first byte of a text, and the dead part's is empty in the copy: it would be tested first"),
    (("kind", "make"), lambda k, m: m == "dead_copy" and k in UNCLONED, NO + "a copy of a Result that holds it, which only a send makes"),
    (("make", "host"), lambda m, h: m == "ambient" and h != "with_block", NO + "a function that `allocs`, called inside the block"),
    (("make", "name_make"), lambda m, n: m in ("ambient", "fstring_here") and n != "direct", NO + "the name would be the one `with arena` is given"),
    (("make", "host"), lambda m, h: m == "fstring_here" and h not in ("owner_called", "with_block"), NO + "the arena in scope is not the freed one in this function"),
    (("make", "owner"), lambda m, w: m == "fstring_here" and w not in ("local", "returned"), NO + "the arena in scope would be a field's"),
    (("make", "keep"), lambda m, p: m in BY_CLEANUP and p not in PLACES, NO + "the cleanup stores through the address of the place"),
    (("make", "host"), lambda m, h: m in BY_CLEANUP and h in GIVEN, NO + "the caller would run the cleanup that makes the value"),
    (("make", "around"), lambda m, a: m in BY_CLEANUP and a in OPERAND | {"loop_back"}, NO + "the cleanup that makes the value runs before the expression, or the loop"),
    (("make", "free"), lambda m, f: m in BY_CLEANUP and f in ("function_exit", "turn_end", "frame_left"), NO + "the cleanup would store in the caller's place"),
    (("make", "beside"), lambda m, b: m in BY_CLEANUP and b == "either_source", NO + "the branch would stand around a registration"),
    (("make", "host"), lambda m, h: h == "case_row" and m in ("mixed_buffer", "mixed_elements", "recv"), NO + "the row's maker would own a second arena"),
    (("kind", "keep"), lambda k, p: p == "c" and k not in CROSSES, NO + "no such value crosses to C (E_EXTERN_TYPE); the address of one could"),
    (("kind", "keep"), lambda k, p: p == "c_slot" and k not in POINTERS | {"raw"}, NO + "the slot C fills holds one pointer"),
    (("kind", "keep"), lambda k, p: p == "as_number" and k not in WORDS, NO + "the words of a value of more than two, copied one by one"),
    (("kind", "make"), lambda k, m: m == "spread" and k == "channel", NO + "a holder of a channel, spread"),
    (("make", "around"), lambda m, a: m == "spread" and a == "in_fstring", NO + "the f-string is the value; one that reads the value beside the free"),
    (("around", "kind"), lambda a, k: a == "moved_beside" and k != "arena", NO + "what is read would be in the arena, which the callee would reach by the moved pointer's holder"),
    (("around", "owner"), lambda a, w: a == "moved_beside" and w != "pair_field", NO + "the arenas would lie side by side in a Vec, or in another object"),
    (("around", "free"), lambda a, f: a == "moved_beside" and f not in ("cleanup", "destroy", "callee_destroys"), NO + "an arena that is reset is as good as new, and the scope that ends would be the callee's"),
    (("around", "read"), lambda a, r: a == "moved_beside" and r != "direct", NO + "the use is the callee's own, through the moved pointer"),
    (("around", "host"), lambda a, h: a == "moved_beside" and h in ("by_value", "case_row"), NO + "what is handed by value, or the row, would hold both arenas side by side"),
    (("around", "keep"), lambda a, p: a == "moved_beside" and p in ("caller_slot", "returned"), NO + "the arena would be named in the caller past its end"),
    (("read", "beside"), lambda r, b: b == "joins_nothing" and r != "task_address", NO + "the task would have to tell its end, by a message or the value it is handed"),
    (("carrier", "beside"), lambda c, b: b == "joins_nothing" and c != "own", NO + "the arena the task is started on would be named another way, beside the one it is mistaken for"),
    (("order", "beside"), lambda o, b: b == "joins_nothing" and o not in ("stale", "other_arena"), NO + "the end of the other arena would stand on both sides of a second step"),
    (("read", "beside"), lambda r, b: b == "started_cleared" and r not in TASKS, NO + "the reader would be started as a task beside the one that reads"),
    (("read", "beside"), lambda r, b: b == "asked_early" and r != "cleanup", NO + "it would be a task's arena, whose reset waits for a task the free has to come before"),
    (("around", "beside"), lambda a, b: b == "asked_early" and a in ONE_RUN, NO + "the free and the read are cleanups of one reset, which would run early"),
    (("kind", "read"), lambda k, r: r == "c" and k not in CROSSES, NO + "no such value crosses to C (E_EXTERN_TYPE); the address of one could"),
    (("keep", "host"), lambda p, h: p in ("caller_slot", "returned") and h == "owner", "the entry has no caller"),
    (("keep", "host"), lambda p, h: p == "returned" and h == "no_return", "the function never returns"),
    (("keep", "host"), lambda p, h: p == "caller_slot" and h == "no_return", NO + "the read would be the function's own, through its caller's slot"),
    (("keep", "host"), lambda p, h: p in ("caller_slot", "returned") and h in ("with_block", "case_row") or p == "returned" and h == "owner_called", NO + "the block, the owner or the test would stand in a function that leaves the value with its caller"),
    (("free", "host"), lambda f, h: f == "moved" and h not in ("owner", "owner_called", "by_value", "with_block"), NO + "the function would be handed the arena by value, as `by_value` is"),
    (("free", "host"), lambda f, h: f in OVER | BINDING and h in ("with_block", "case_row"), NO + "the end of the block, or of the test, destroys it again, whatever is read"),
    (("free", "name_free"), lambda f, n: f == "moved" and n != "direct", NO + "the arena would be moved out of what the name points to"),
    (("free", "name_free"), lambda f, n: f in BOUND | {"with_end"} and n != "direct", "a scope's end goes by no name"),
    (("free", "name_free"), lambda f, n: f in SCOPE - {"with_end"} and n != "direct", NO + "the `defer` that frees the scope's arena would go by the name"),
    (("free", "name_free"), lambda f, n: f in ("destroy", "callee_destroys") and n == "either", NO + "which arena is over would be the input's choice, and the ends would have to follow it"),
    (("free", "name_free"), lambda f, n: f == "callee_holder" and n == "direct", "the callee is handed the holder the arena is named through"),
    (("free", "name_free"), lambda f, n: f == "callee_holder" and n in ("alias", "arena_element", "picked", "either", "offset"), NO + "a holder of what the name stands for"),
    (("owner", "name_make"), lambda w, n: n == "offset" and w != "pair_field", NO + "the arena would be a member of a value that holds the other one too"),
    (("owner", "name_free"), lambda w, n: n == "offset" and w != "pair_field", NO + "the arena would be a member of a value that holds the other one too"),
    (("host", "name_free"), lambda h, n: n == "offset" and h in ("by_value", "case_row"), NO + "what is handed by value, or the row, would hold both arenas side by side"),
    (("free", "name_make"), lambda f, n: n == "offset" and f in SCOPE, NO + "the other arena would be the scope's own, not a member beside it"),
    (("name_free", "beside"), lambda n, b: n == "offset" and b == "reseated_name", NO + "the moved pointer set again to another arena"),
    (("free", "around"), lambda f, a: f in ENDS and a != "none", NO + "the scope whose end it is would stand inside the branch, the loop or the call"),
    (("free", "around"), lambda f, a: f == "moved" and a not in ("none", "branch", "branch_else", "loop", "loop_back", "match_arm", "closure", "std_callback"), NO + "the arena would be handed on by value"),
    (("free", "host"), lambda f, h: f == "with_end" and h != "with_block", NO + "the block would stand in another kind of function"),
    (("free", "host"), lambda f, h: f in SCOPE - {"with_end"} and h != "owner", NO + "the scope that ends would be called from this one"),
    (("free", "owner"), lambda f, w: f == "with_end" and w != "local", "the block owns its arena itself"),
    (("free", "owner"), lambda f, w: f in BOUND and w != "local", "the memory is a binding's own, in no arena"),
    (("free", "host"), lambda f, h: f in BOUND and h not in ("owner", "parameter", "owner_called"), NO + "the binding would be another function's"),
    (("free", "kind"), lambda f, k: f in BOUND and k not in POINTERS | {"vec_object"}, NO + "the value would hold a pointer to the binding"),
    (("free", "kind"), lambda f, k: f == "loop_var_end" and k in ("object", "holder", "vec_object"),
     NO + "the variable a `while const Ok(n) = ...` loop binds, whose address is kept past the loop"),
    (("free", "kind"), lambda f, k: f == "temporary_end" and k == "number", NO + "the temporary is a struct a callee returns"),
    (("free", "make"), lambda f, m: f in BOUND and m != "direct", NO + "the binding is set to a plain struct or integer"),
    (("free", "name_make"), lambda f, n: f in BOUND and n != "direct", "the memory is a binding's own, in no arena"),
    (("free", "beside"), lambda f, b: f in BOUND and b not in ("nothing", "ended_name"), NO + "a second arena beside a binding's end"),
    (("host", "owner"), lambda h, w: h == "with_block" and w != "local", "the block owns its arena itself"),
    (("host", "owner"), lambda h, w: h in ("by_value", "case_row") and w != "local", NO + "what is handed by value, or the row, would come out of another holder"),
    (("host", "name_make"), lambda h, n: h in GIVEN and n != "direct", NO + "the caller makes the value, and names the arena itself"),
    (("host", "around"), lambda h, a: h in GIVEN and a == "in_fstring", NO + "the f-string is the value; one that reads the value beside the free"),
    (("free", "carry"), lambda f, c: f in ENDS and c != "stays" and not (f in BOUND and c in HELD), NO + "the value would be handed to the function whose scope ends"),
    (("free", "carry"), lambda f, c: f == "moved" and c != "stays", NO + "the function that takes the arena would take the value too"),
    (("carry", "around"), lambda c, a: c in HELD and a in ONE_RUN | OPERAND | {"in_derived", "in_c", "in_two_names", "moved_beside", "loop_back", "earlier_turn"} | TURNS,
     NO + "what holds the value would be handed on with it: the free and the read are in one call, one expression or one turn"),
    (("carry", "kind"), lambda c, k: c == "as_void" and k not in POINTERS | {"raw"}, NO + "what C takes out of the object is one pointer to bytes"),
    (("carry", "kind"), lambda c, k: c in HELD and k in ("result", "error"), NO + "a Result inside what holds it, which is empty as an Error is"),
    (("carry", "keep"), lambda c, p: c in HELD and p in ("caller_slot", "returned"), NO + "what holds the value would be taken apart by the caller"),
    (("carry", "beside"), lambda c, b: c in HELD and b in ("cleanup_copies", "twin_freed_first"), NO + "a step between the free and what is taken out past it"),
    (("carry", "read"), lambda c, r: c in HELD and r in TWO_STEPS, NO + "the read would begin at the place before the value is back in it"),
    (("carry", "order"), lambda c, o: c in HELD and o in ("read_first", "copied_out", "apart") , NO + "the value is taken out past the free to be read there"),
    (("read", "order"), lambda r, o: o == "unread" and r != "direct", "nothing reads it"),
    (("kind", "order"), lambda k, o: o == "unread" and k in ("result", "error"), NO + "a Result bound by itself is read, or the compiler refuses the binding (E_UNUSED_RESULT)"),
    (("around", "order"), lambda a, o: o == "unread" and a in ONE_RUN | {"in_derived", "in_c", "in_two_names", "moved_beside"}, "the free and the read are in one call"),
    (("around", "order"), lambda a, o: o == "unread" and a in TURNS, "a turn that reads nothing is no turn of it"),
    (("kind", "keep"), lambda k, p: p == "unwritten" and k not in NULLED, NO + "one of its words would tell what was never stored from what was"),
    (("free", "keep"), lambda f, p: p == "unwritten" and f in ("function_exit", "frame_left"), NO + "the scope would be handed the arena the place is in, to hand the place out again"),
    (("around", "keep"), lambda a, p: p == "unwritten" and a in {"loop_back"} | TURNS, NO + "the place would be handed out again in each turn"),
    (("around", "read"), lambda a, r: a == "late_name" and r in TWO_STEPS, NO + "a read in two steps around a loop's free"),
    (("around", "keep"), lambda a, p: a in TURNS and p in ("caller_slot", "returned", "c", "c_slot"), NO + "the read is in the caller, past the loop, or the place is C's"),
    (("around", "free"), lambda a, f: a == "late_name" and f in OVER | BINDING | {"registered", "callee_holder"}, NO + "the arena would be another one in each turn, or named through a holder"),
    (("around", "order"), lambda a, o: a in TURNS and o not in ("stale", "other_arena", "unread"), NO + "the turns are the order"),
    (("around", "make"), lambda a, m: a in TURNS and m in BY_CLEANUP, NO + "the cleanup that makes the value stores it in the place"),
    (("around", "beside"), lambda a, b: a in TURNS and b not in ("nothing", "ended_name"), NO + "the second step would stand in every turn"),
    (("host", "around"), lambda h, a: a in TURNS and h in GIVEN, NO + "the caller would make a value for each turn"),
    (("name_free", "around"), lambda n, a: a == "late_name" and n == "either", NO + "which arena the late name stands for would be the input's choice in each turn"),
    (("around", "free"), lambda a, f: a == "kept_on" and f in OVER | BINDING | {"registered"}, NO + "the arena would be another one in each turn"),
    (("around", "read"), lambda a, r: a == "kept_on" and r not in ONE_RUN_READS - {"part_before"}, NO + "a cleanup that reads this way needs an arena, a task or a step of its own"),
    (("around", "make"), lambda a, m: a == "kept_on" and m in ("ambient", "fstring_here"), NO + "the callee would have the arena in scope"),
    (("around", "carrier"), lambda a, c: a == "kept_on" and c != "own", NO + "the arena the callee registers on, which is the one it makes in, would have a second name"),
    (("around", "order"), lambda a, o: a == "between_frees" and o not in ("stale", "other_arena"), NO + "the two frees are the order"),
    (("around", "free"), lambda a, f: a == "between_frees" and f in OVER | BINDING | {"registered", "callee_holder"}, NO + "the second free would be of another arena, or the callee's of what the first goes through"),
    (("around", "read"), lambda a, r: a == "between_frees" and r not in ONE_RUN_READS - {"part_before"}, NO + "a cleanup that reads this way needs an arena, a task or a step of its own"),
    (("around", "make"), lambda a, m: a == "between_frees" and m in BY_CLEANUP | {"ambient", "fstring_here"}, NO + "the cleanup that makes the value would run at each of the two frees, or the arena would be the scope's"),
    (("around", "keep"), lambda a, p: a == "between_frees" and p in ("caller_slot", "returned", "c", "c_slot", "unwritten"), NO + "the value would be handed on from the caller, from C, or from a place that never held it"),
    (("around", "carrier"), lambda a, c: a == "between_frees" and c != "own", NO + "the arena the cleanup is registered on would have a second name"),
    (("around", "beside"), lambda a, b: a == "between_frees" and b not in ("nothing", "ended_name"), NO + "the second step would stand between the two frees too"),
    (("host", "around"), lambda h, a: a == "between_frees" and h in GIVEN, NO + "the caller would hand the value on past the first free"),
    (("carry", "around"), lambda c, a: a == "between_frees" and c in HELD, NO + "what holds the value would be handed on with it"),
    (("around", "beside"), lambda a, b: b == "rewired" and a in ONE_RUN | OPERAND | {"loop_back"}, NO + "a step between the making and the free, which stand in one expression, one turn or one reset"),
    (("free", "beside"), lambda f, b: f in ENDS and b == "rewired", NO + "a step between the making and the scope's end"),
    (("order", "beside"), lambda o, b: b == "rewired" and o == "stored_late", NO + "the callee would be handed the value past the free"),
    (("kind", "beside"), lambda k, b: b == "rewired" and k in ("result", "error"), NO + "the callee would hand back a Result it was handed"),
    (("host", "beside"), lambda h, b: b == "rewired" and h == "case_row", NO + "the holders the cleanup changes would be the row's"),
    (("free", "order"), lambda f, o: f in BOUND and o == "freed_twice", NO + "the binding ended again, as a new one in the same place"),
    (("free", "order"), lambda f, o: f in ENDS and o in ("remade", "apart"), NO + "what is made again, or the other branch, would stand outside the scope"),
    (("free", "order"), lambda f, o: f in ENDS and o == "read_first", NO + "the read would stand inside the scope"),
    (("free", "order"), lambda f, o: f in BOUND and o == "other_arena", NO + "an arena freed in the scope beside the binding"),
    (("free", "beside"), lambda f, b: f in BOUND | {"with_end"} and b == "reseated_name", "a scope's end goes by no name"),
    (("free", "beside"), lambda f, b: f in SCOPE - {"with_end"} | {"moved"} and b == "reseated_name", NO + "the free would go by a name that is set"),
    (("carry", "around"), lambda c, a: c != "stays" and c not in HELD and a not in CALLS, NO + "the value is handed to the function that frees, and `around` names that call: not one inside something else"),
    (("carry", "around"), lambda c, a: c in ("handed_wrapped", "handed_tried", "handed_generic") and a in ("recursion", "mutual"), NO + "each turn would wrap what it hands on"),
    (("carry", "free"), lambda c, f: c == "handed_tried" and f not in ("reset", "destroy", "callee", "callee_chain", "callee_destroys", "generic_callee", "own_cleanup", "helper"), NO + "the free has to be one statement `defer` takes"),
    (("around", "order"), lambda a, o: a in OPERAND and o not in ("stale", "other_arena"), NO + "the value is made and the free runs in one expression"),
    (("around", "order"), lambda a, o: a == "loop_back" and o not in ("stale", "remade", "other_arena"), NO + "the loop's own back edge is the order"),
    (("around", "order"), lambda a, o: o == "apart" and a not in {"none", "closure", "match_arm", "std_callback"} | CALLS, NO + "a branch around a branch, a loop, an operand or a task"),
    (("around", "keep"), lambda a, p: a == "loop_back" and p in ("caller_slot", "returned", "c"), NO + "the read is in the caller, past the loop, or the place is C's"),
    (("around", "kind"), lambda a, k: a == "in_fstring" and k not in ("string", "result", "union", "raw"), NO + "the f-string is the value; one that reads the value beside the free"),
    (("around", "make"), lambda a, m: a == "in_fstring" and m != "fstring", NO + "the f-string is the value; one that reads the value beside the free"),
    (("around", "beside"), lambda a, b: a == "in_fstring" and b == "either_source", NO + "the branch would stand around the f-string"),
    (("around", "read"), lambda a, r: a == "loop_back" and r in TWO_STEPS, NO + "a read in two steps around a loop's free"),
    (("kind", "read"), lambda k, r: r == "part_before" and k in {"string", "raw", "number"}, "the kind has no part that is memory of its own"),
    (("kind", "read"), lambda k, r: r == "part_before" and k in {"vec", "holder", "arena"}, NO + "the part would be its buffer, its arena or a field of a type of its own"),
    (("kind", "read"), lambda k, r: r == "part_before" and k == "channel", NO + "the part would be a message's"),
    (("kind", "read"), lambda k, r: r in ("raw_part", "raw_part_before") and k in ("raw", "number"), "the kind is itself an address"),
    (("kind", "read"), lambda k, r: r in ("raw_part", "raw_part_before") and k in ("arena", "channel"), NO + "the address of a field std declares for itself"),
    (("kind", "read"), lambda k, r: r == "equal" and k in {"vec", "vec_vec", "vec_object", "raw", "object"} | UNMADE, NO + "it compares text; by a derived Equal it is `derived`"),
    (("kind", "read"), lambda k, r: r == "iterate" and k in ("holder", "number", "arena"), "the kind has no elements to walk"),
    (("kind", "read"), lambda k, r: r == "iterate" and k in ("object", "struct", "union", "result", "raw", "error", "channel", "pool"), NO + "its text, its messages or its slots walked"),
    (("kind", "read"), lambda k, r: r in ("send", "task_sends") and k in SENT, POINTER_SENT),
    (("kind", "read"), lambda k, r: r in ("send", "task_sends") and k == "arena", NO + "the arena handed on by value, through a `Channel<Arena>`"),
    (("kind", "read"), lambda k, r: r == "flag" and k not in ("object", "vec_object", "holder"), NO + "the kind of it that holds a bool"),
    (("kind", "read"), lambda k, r: r in ("index", "free_operand") and k == "channel", NO + "the integer would be a message's"),
    (("kind", "read"), lambda k, r: r == "derived" and k in UNCLONED, NO + "a derived helper of a struct that holds it"),
    (("kind", "read"), lambda k, r: r == "derived" and k in {"number", "raw", "arena"}, NO + "a derived helper that reads through the pointer it shows"),
    (("around", "kind"), lambda a, k: a == "in_derived" and k in ("object", "holder"), NO + "the object's own helper, with a member that frees"),
    (("around", "kind"), lambda a, k: a == "in_derived" and k in UNDERIVED, NO + "a derived Clone, whose member's own clone frees"),
    (("keep", "read"), lambda p, r: r == "c_held" and p != "c", NO + "C would keep a copy beside the place it is kept in"),
    (("keep", "read"), lambda p, r: r in ("task_address", "task_sends") and p not in PLACES - {"caller_slot"}, NO + "the task is handed the address of the place"),
    (("around", "read"), lambda a, r: a in ONE_RUN and r == "direct", NO + "the plain read in a cleanup is `read=cleanup`"),
    (("around", "read"), lambda a, r: a in ONE_RUN and r not in ONE_RUN_READS, NO + "a cleanup that reads this way needs an arena, a task or a step of its own"),
    (("around", "free"), lambda a, f: a in ONE_RUN and f in ("cleanup", "cleanup_registers", "registered"), NO + "a run of cleanups inside a run of cleanups"),
    (("around", "free"), lambda a, f: a in ONE_RUN and f == "callee_holder", NO + "the cleanup that frees would hand a holder of the arena, not the cleanup's object, to a callee"),
    (("around", "read"), lambda a, r: a == "in_two_names" and r != "direct", NO + "the read is the callee's own, through the second name"),
    (("around", "free"), lambda a, f: a == "in_two_names" and f in ("registered", "callee_holder"), NO + "the callee would be handed what the free goes through"),
    (("around", "kind"), lambda a, k: a == "in_two_names" and k == "arena", NO + "the slot would hold an arena that the callee names twice"),
    (("read", "order"), lambda r, o: o == "stored_late" and r not in LATE_READS, NO + "the reader would begin past the store, where the value is as it is in `stale`"),
    (("keep", "order"), lambda p, o: o == "stored_late" and p not in PLACES - {"caller_slot"}, NO + "the reader is handed the address of the place, by the function that stores there"),
    (("free", "order"), lambda f, o: o == "stored_late" and f in ENDS, NO + "what is stored past the scope would have to leave it by another place"),
    (("carry", "order"), lambda c, o: o == "stored_late" and c != "stays", NO + "the function that frees would hand on what the place holds before the store"),
    (("make", "order"), lambda m, o: o == "stored_late" and m in BY_CLEANUP, NO + "the cleanup that makes the value stores it in the place"),
    (("around", "read"), lambda a, r: a == "earlier_turn" and r not in LATE_READS, NO + "a reader that begins and ends within the turn"),
    (("around", "keep"), lambda a, p: a == "earlier_turn" and p not in PLACES - {"caller_slot"}, NO + "the reader is handed the address of the place, by the function the loop is in"),
    (("around", "free"), lambda a, f: a == "earlier_turn" and f in ENDS | OVER | BINDING | {"registered"}, NO + "the arena would be another one in each turn"),
    (("around", "order"), lambda a, o: a == "earlier_turn" and o not in ("stale", "other_arena"), NO + "the turns are the order"),
    (("around", "make"), lambda a, m: a == "earlier_turn" and m in BY_CLEANUP, NO + "the cleanup that makes the value stores it in the place"),
    (("around", "beside"), lambda a, b: a == "earlier_turn" and b not in ("nothing", "ended_name", "asked_early"), NO + "the second step would stand in every turn"),
    (("host", "around"), lambda h, a: a == "earlier_turn" and h in GIVEN, NO + "the caller would make a value for each turn"),
    (("around", "order"), lambda a, o: a in ONE_RUN | {"in_derived", "in_c", "in_two_names", "moved_beside"} and o in ("remade", "freed_twice", "apart", "stored_late"), NO + "the free and a read are in one call, so nothing stands between them"),
    (("around", "read"), lambda a, r: a == "in_derived" and r not in ("derived", "clone", "equal"), "the free and the read are in one derived helper"),
    (("around", "read"), lambda a, r: a == "in_derived" and r in ("clone", "equal"), NO + "the helper would be a derived Clone, or Equal of the text"),
    (("around", "read"), lambda a, r: a == "in_c" and r not in ("c", "c_held"), "the free and the read are in one C function"),
    (("around", "free"), lambda a, f: a == "in_c" and f not in {"c"} | CLEANS, "the free and the read are in one C function"),
    (("around", "free"), lambda a, f: a == "in_c" and f in CLEANS - {"registered"}, NO + "the reset in C would run that cleanup"),
    (("around", "free"), lambda a, f: a == "in_derived" and f in ("registered", "callee_holder"), NO + "the member's own function frees the arena the member names"),
    (("around", "beside"), lambda a, b: a in ONE_RUN | {"in_derived", "in_c", "in_two_names", "moved_beside"} | OPERAND | {"loop_back"} and b == "cleanup_copies", NO + "the copy a cleanup makes is read in place of the value"),
    (("free", "beside"), lambda f, b: f in ("callee_destroys", "destroy", "registered") and b == "reseated_name", NO + "the ends would have to follow the name"),
    (("keep", "read"), lambda p, r: p in ("caller_slot", "returned") and r in TWO_STEPS - {"raw_part", "cleanup"}, NO + "the step before the free would be in another function than the read"),
    (("kind", "order"), lambda k, o: o == "copied_out" and k in {"raw", "arena", "channel"}, NO + "its clone points where it points: the bytes would be copied one by one"),
    (("keep", "beside"), lambda p, b: b == "cleanup_copies" and p not in PLACES, NO + "the cleanup copies from the place through its address"),
    (("free", "beside"), lambda f, b: b == "cleanup_copies" and f in ("function_exit", "turn_end", "frame_left"), NO + "the cleanup would copy from the caller's place"),
    (("name_free", "beside"), lambda n, b: b == "reseated_name" and n == "direct", NO + "the arena's own binding set again, which is the free `renewed`"),
    (("name_free", "beside"), lambda n, b: b == "reseated_name" and n == "picked", NO + "what is set would be what the callee picks from"),
    (("order", "beside"), lambda o, b: b == "cleanup_copies" and o not in ("stale", "other_arena", "freed_twice"), NO + "the copy a cleanup makes is read in place of the value"),
    (("read", "beside"), lambda r, b: b == "cleanup_copies" and r in TWO_STEPS - {"raw_part"} | {"c_held"}, NO + "the copy a cleanup makes is read in place of the value"),
    (("free", "beside"), lambda f, b: f in ENDS and b == "twin_freed_early", NO + "the other arena's free would stand inside the scope"),
    (("host", "ends"), lambda h, e: h == "case_row" and e != "destroyed", NO + "the runner ends the test's arena; the ends would be of the others"),
    (("around", "beside"), lambda a, b: b in ("twin_freed_first", "overwritten") and a in OPERAND | {"loop_back"}, NO + "a step between the making and the free, which stand in one expression or one turn"),
    (("free", "beside"), lambda f, b: f in ENDS and b in ("twin_freed_first", "overwritten"), NO + "a step between the making and the scope's end"),
    (("order", "beside"), lambda o, b: b == "overwritten" and o not in ("stale", "other_arena"), NO + "the place is written again, so the order would be the new value's"),
    (("carry", "beside"), lambda c, b: b == "overwritten" and c != "stays", NO + "the place is written again by what is handed back"),
    (("free", "word"), lambda f, w: w != "none" and f in BOUND, "the memory is a binding's own, in no arena"),
    (("free", "word"), lambda f, w: w != "none" and f == "frame_left", "nothing frees the arena, so there is no free to write it on"),
    (("free", "word"), lambda f, w: w != "none" and f == "with_end", NO + "the block's end is no free that is written: the word would be on a reset inside it"),
    (("host", "word"), lambda h, w: h in GIVEN and w in LODGED, "the caller makes the value, and the word is about what a callee makes"),
    (("make", "word"), lambda m, w: m in BY_CLEANUP and w != "none", NO + "the cleanup is the callee that makes the value and stores it: a twin would have it make it in an arena it names itself"),
    (("make", "word"), lambda m, w: m in ("ambient", "fstring_here") and w in LODGED, NO + "a callee's f-string, or its `alloc`, is in the arena it is handed first, or in the block's, whatever its twin names"),
    (("make", "keep"), lambda m, p: m == "fstring_here" and p == "caller_slot", NO + "the arena in scope would be the caller's, which the function is handed"),
    (("keep", "word"), lambda p, w: p == "unwritten" and w in LODGED, NO + "the callee would store it where another object was, and leave the place unwritten"),
    (("around", "word"), lambda a, w: a in OPERAND and w in LODGED, NO + "the value is made and the free runs in one expression, and nothing is stored between"),
    (("around", "word"), lambda a, w: a in IN_TURNS and w in LODGED, NO + "a turn holds what it made until the next one stores it"),
    (("order", "word"), lambda o, w: o == "stored_late" and w in LODGED, NO + "what the callee stores is there before the free"),
    (("beside", "word"), lambda b, w: b == "either_source" and w in LODGED, NO + "the branch would stand around the call of the callee that stores it"),
]


def forbidden():
    """{(axis, value, axis, value): why}: every RULES entry is of two axes, so it is a table of pairs. A pair that is
    impossible for one reason and not written for another is impossible."""
    out = {}
    for (a, b), bad, why in sorted(RULES, key=lambda r: r[2].startswith(NO)):
        for x in AXES[a]:
            for y in AXES[b]:
                if bad(x, y):
                    out.setdefault((a, x, b, y), why)
                    out.setdefault((b, y, a, x), why)
    return out


FORBIDDEN = forbidden()
# Each axis value is a bit, and what a value may not stand beside is a mask: the census asks millions of times.
BIT = {av: 1 << i for i, av in enumerate((a, v) for a in AXES for v in AXES[a])}
MASK = dict.fromkeys(BIT, 0)
for a_, x_, b_, y_ in FORBIDDEN:
    MASK[a_, x_] |= BIT[b_, y_]
FACTS = {k: why for k, why in FORBIDDEN.items() if not why.startswith(NO)}


def why_not(row):
    """Why no program holds @row (a partial row: only the axes it has are asked), or None."""
    items = list(row.items())
    for i, (a, x) in enumerate(items):
        for b, y in items[i + 1:]:
            why = FORBIDDEN.get((a, x, b, y))
            if why:
                return why
    return None


# The plain sentence: what an axis says when a program is not about it. A value two axes away from anything asked
# is what hides a hole: a checker that refuses the second feature for a reason of its own has not judged the first.
# A body that makes the value and its arena is as plain as one that is handed both: a checker judges the first by its
# walk and the second by its summary, so each is met half the time.
PLAIN = {"kind": ("string", "object"), "make": ("direct",), "keep": ("local",), "host": ("owner", "handed"), "name_make": ("direct",), "name_free": ("direct",),
         "free": ("reset",), "carry": ("stays",), "around": ("none",), "read": ("direct",), "order": ("stale",), "beside": ("nothing",),
         "owner": ("local",), "carrier": ("own",), "ends": ("destroyed",), "word": ("none",)}


# Each axis's values, plainest first.
ORDER = {a: list(PLAIN[a]) + [v for v in AXES[a] if v not in PLAIN[a]] for a in AXES}


def rank(row):
    """How far a row is from plain: how many axes are off it, then how far each is."""
    return sum(v not in PLAIN[a] for a, v in row.items()), sum(ORDER[a].index(v) for a, v in row.items()), tuple(ORDER[a].index(row[a]) for a in AXES)


def solve(row, rules=FORBIDDEN):
    """Some whole row that agrees with the partial @row, or None when there is none: every value is tried."""
    if any((a, x, b, y) in rules for a, x in row.items() for b, y in row.items()):
        return None
    left = {a: [v for v in ORDER[a] if not any((a, v, b, y) in rules for b, y in row.items())] for a in AXES if a not in row}

    def go(row, left):
        if not left:
            return {a: row[a] for a in AXES}
        a = min(left, key=lambda a: len(left[a]))
        for v in left[a]:
            rest = {b: [w for w in vs if (a, v, b, w) not in rules] for b, vs in left.items() if b != a}
            got = all(rest.values()) and go(dict(row, **{a: v}), rest)
            if got:
                return got
        return None
    return go(dict(row), left)


def why_never(row):
    """Why no whole row agrees with the partial @row, which has none."""
    return why_not(row) or (NO_ROW if solve(row, FACTS) is None else NO + "what it needs on another axis is a pair left out above")


# An arena's name matters to a cleanup when the sentence has one: a row about that name takes one of these, where it can.
REGISTERS = (("free", "registered"), ("free", "cleanup"), ("read", "cleanup"))


# The plain sentence of a row about the word: by a function that makes the arena and is handed the place, and for a read that
# begins before the free, by one that makes it and frees it as it leaves.
WORDED = {"host": (("owner_called",), ("owner",)), "keep": (("caller_slot",), ("field", "heap")), "free": ((), ("function_exit",))}


def complete(row, rng, tries=40):
    """A whole feasible row that agrees with the partial @row, plain on every other axis it can be plain on, or
    None when there is none."""
    if why_not(row):
        return None
    some = lambda vs: vs[int(rng.random() * len(vs))]
    asked = 0
    for av in row.items():
        asked |= MASK[av]
    least = sum(all(asked & BIT[a, v] for v in PLAIN[a]) for a in AXES if a not in row)      # axes that can be plain in no row
    best = None
    for _ in range(tries):
        out, bad = dict(row), asked
        if row.get("carrier", "own") != "own" and not any(row.get(a) == v for a, v in REGISTERS):
            can = [av for av in REGISTERS if av[0] not in row and not bad & BIT[av]]
            if can:
                a, out[a] = some(can)
                bad |= MASK[a, out[a]]
        free = [a for a in AXES if a not in out]
        rng.shuffle(free)
        off = 0
        for a in free:
            vals = [v for v in PLAIN[a] if not bad & BIT[a, v]]
            if a == "free" and out.get("kind") == "arena":       # what ends an arena is its destroy: a reset leaves it as good as new
                vals = [v for v in ("destroy", "callee_destroys") if not bad & BIT[a, v]][:1] or vals
            if a == "free" and out.get("carry") in HELD:         # what is held is a value of an arena, or a binding's address
                vals = [v for v in ("reset", "block_end", "frame_end") if not bad & BIT[a, v]] or vals
            if a == "read" and out.get("around") in ("kept_on", "between_frees"):   # it is a cleanup that reads
                vals = [v for v in ("cleanup",) if not bad & BIT[a, v]] or vals
            if a == "keep" and out.get("around") == "late_name":  # what ages while a loop runs is an object: a place in one
                vals = [v for v in ("heap",) if not bad & BIT[a, v]] or vals
            if out.get("word", "none") != "none" and a in WORDED:  # the function owns the arena, and leaves the value with its caller
                early = out["word"] in LODGED and row.get("read") in TWO_STEPS - {"raw_part", "cleanup"}
                vals = [v for v in WORDED[a][early] if not bad & BIT[a, v]] or vals
            if not vals:
                vals = [v for v in AXES[a] if not bad & BIT[a, v]]
                off += 1
            if not vals:
                break
            out[a] = some(vals)
            bad |= MASK[a, out[a]]
        else:
            if best is None or off < best[0]:
                best = (off, {a: out[a] for a in AXES})
            if off <= least:
                break
    return best[1] if best else solve(row)


# Which arena a name stands for is decided by these together: where a cleanup is registered, which of two arenas was
# freed before, whose body it is in, and what becomes of both. The census holds every three of their values.
NAMING = ("carrier", "beside", "host", "ends")
# So are what a value is, how it was made and how it is read: a part of a clone or of a message is in an arena that only
# the three together name.
SOURCE = ("kind", "make", "read")
GROUPS = tuple(itertools.combinations(NAMING, 3)) + (SOURCE,)
# Reads that say the plain one's sentence by a step or two more. Each is beside every kind and every make in a pair, and in no
# triple: on round 11's truths and its older compiler, of the 204 triples of SOURCE that show a hole none is of theirs.
AGAIN = {"callee", "callee_chain", "closure", "moved_on"}


NO_ROW = "each is written alone, and no value of the other axes goes with all of them (every one was tried)"

# The axis values the open families of holes are made of (issues #1287, #1298, #1303, #1311, #1513, #1518, #1519, #1523,
# #1534, #1536, #1538, #1539, #1476, #1550, #1588, #1623, #1624, #1625, #1628, #1632, #1702, #1711, #1714, #1723, #1726, #1759, #1768, #1769). One program for a pair says
# little of it: a pair with one of these is in up to MORE rows, plain on its other axes in different ways, or in FEWER where
# the value is of an axis whose third row says next to nothing: on round 11's truths and its older compiler, of the 1,445 pairs
# whose three rows show a hole these show 1,439, and two rows of each would show 1,367. So with some values of other axes: on
# round 12's truths and its older compiler, two rows show 22 of the 23 of their 499 pairs that three rows show. (No row of a pair
# with `owner=pair_field` or `read=free_operand` showed one there, of 240: each is in one row.)
MORE, FEWER = 3, 2
SETTLED = {"kind", "make", "keep", "host", "owner", "free"}
BY_TWO = {("order", "stored_late"), ("read", "flag"), ("read", "task_address"), ("read", "task_sends"), ("beside", "joins_nothing"),
          ("around", "moved_beside"), ("around", "earlier_turn"), ("carry", "handed_past")}
THIN = {("read", "condition"), ("read", "flag"), ("read", "index"), ("read", "derived"), ("read", "task_address"), ("read", "task_sends"),
        ("read", "c_held"), ("keep", "c"), ("carrier", "holder"), ("carrier", "set_by_alias"), ("carrier", "by_callee"), ("carrier", "by_callee_holder"), ("kind", "error"),
        ("make", "cleanup_itself"), ("make", "cleanup_on_other"), ("make", "ambient"), ("make", "fstring_here"), ("host", "no_return"), ("host", "case_row"),
        ("host", "by_value"), ("host", "wide"), ("make", "dead_copy"), ("make", "left_error"), ("free", "helper"),
        ("beside", "asked_early"), ("keep", "c_slot"), ("around", "in_two_names"),
        ("order", "stored_late"), ("around", "earlier_turn"), ("beside", "joins_nothing"), ("beside", "started_cleared"),
        ("keep", "unwritten"), ("around", "late_name"), ("around", "kept_on"), ("beside", "rewired"), ("carry", "handed_past"), ("carry", "member_address"), ("around", "between_frees"), ("carry", "in_union"), ("carry", "in_result"),
        ("carry", "as_void"), ("make", "spread"), ("keep", "as_number"), ("around", "moved_beside"), ("ends", "by_runtime")} | {("free", f) for f in BOUND}


def all_triples(rng):
    """([row], {triple: why no row holds it}): one row for every three values, off plain, of the axes of a group, and
    where one is about a cleanup's arena, one for a cleanup that frees and one for a cleanup that reads. (A third, whose
    cleanup is registered next to its free and not before the sentence, showed a hole that the two don't in 1 of the 138
    triples that show one of a compiler that had many.) Three of which one is plain are a pair's."""
    rows, seen, never = [], set(), {}
    for axes in GROUPS:
        for vals in itertools.product(*([v for v in AXES[a] if v != PLAIN[a][0] or a == "kind"] for a in axes)):
            asked = dict(zip(axes, vals))
            if why_not(asked) or asked.get("read") in AGAIN:       # two of the three are in the list of pairs
                continue
            if solve(asked) is None:
                never[tuple(f"{a}={v}" for a, v in asked.items())] = why_never(asked)
                continue
            done = [complete(dict(asked, **dict([does])), rng, 200) for does in REGISTERS if does != ("free", "cleanup")] if "carrier" in axes else []
            for row in [row for row in done if row] or [complete(asked, rng, 200)]:
                if tuple(row.values()) not in seen:
                    seen.add(tuple(row.values()))
                    rows.append(row)
    return rows, never


def all_pairs(rng):
    """([row], {pair: why no row holds it}): one row for every pair of axis values some row can hold, with nothing
    else in it that the pair does not force, and more for a pair with a THIN value."""
    names = list(AXES)
    rows, seen, never = [], set(), {}
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            for x in AXES[a]:
                for y in AXES[b]:
                    most = max(1 if av not in THIN else FEWER if av[0] in SETTLED or av in BY_TWO else MORE for av in ((a, x), (b, y)))
                    for turn in range(4 * most if most > 1 else 1):
                        row = complete({a: x, b: y}, rng, 20 if turn else 200)
                        if row is None:
                            never[(f"{a}={x}", f"{b}={y}")] = why_never({a: x, b: y})
                            break
                        key = tuple(row.values())
                        if key not in seen:
                            seen.add(key)
                            rows.append(row)
                        mine = {key} if turn == 0 else mine | {key}
                        if len(mine) == most:
                            break
    return rows, never


# The orders in which what is read is, for the most part, not freed; the first one a pair can stand in is taken.
SAFE_ORDERS = ("other_arena", "read_first", "unread", "copied_out", "remade", "apart")
PACKED = 7


def all_safe(rows, rng):
    """[row]: for every pair of axis values, one row more that is written to be safe where none of @rows that is holds it.
    What such a row says is that a checker refuses it or does not, which the pair's other row, plain but for the pair, tells
    apart by itself where it is unsafe: so a safe one holds many pairs at once, in up to PACKED values that are off plain."""
    left, out = {}, []                                # {value: the values it has yet to stand beside in a safe row}
    names = list(AXES)
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            if "order" not in (a, b):
                for x in AXES[a]:
                    for y in AXES[b]:
                        if (a, x, b, y) not in FORBIDDEN:
                            left[a, x] = left.get((a, x), 0) | BIT[b, y]
                            left[b, y] = left.get((b, y), 0) | BIT[a, x]

    def hold(row):
        bits = sum(BIT[av] for av in row.items())
        for av in row.items():
            if av in left:
                left[av] &= ~bits
    for row in rows:
        if row["order"] in SAFE_ORDERS:
            hold(row)
    value = {BIT[av]: av for av in BIT}
    for av in [(a, v) for a in AXES for v in AXES[a] if a != "order"]:
        while left.get(av):
            low = left[av] & -left[av]
            two = dict([av, value[low]])
            first = next((dict(two, order=o) for o in SAFE_ORDERS if solve(dict(two, order=o))), None)
            if first is None:                          # it stands in no order that is safe
                left[av] &= ~low
                left[value[low]] &= ~BIT[av]
                continue
            row, bad, bits = first, 0, 0
            for one in row.items():
                bad, bits = bad | MASK[one], bits | BIT[one]
            axes = [a for a in AXES if a not in row]
            rng.shuffle(axes)
            for a in axes:
                if sum(v not in PLAIN[b] for b, v in row.items()) >= PACKED:
                    break
                gain, v = max(((bin(left.get((a, v), 0) & bits).count("1"), v) for v in AXES[a] if not bad & BIT[a, v]), default=(0, None))
                if gain and solve(dict(row, **{a: v})):
                    row[a] = v
                    bad, bits = bad | MASK[a, v], bits | BIT[a, v]
            row = complete(row, rng, 20)
            hold(row)
            out.append(row)
    return out


def random_row(rng, fixed=None):
    """A row with two to six axes drawn at random from all their values, and the rest plain where it can be; with
    @fixed, those axes hold those values and two to six of the others are drawn."""
    fixed = fixed or {}
    while True:
        out = dict(fixed)
        for a in rng.sample([a for a in AXES if a not in fixed], rng.choice([2, 3, 4, 5, 6])):
            vals = [v for v in AXES[a] if not any((a, v, b, y) in FORBIDDEN for b, y in out.items())]
            if vals:
                out[a] = rng.choice(vals)
        row = complete(out, rng)
        # What a task reads late is in an object it was handed more often than in a local, which is no object: where the
        # place was not drawn, it is drawn again among those.
        if row and "keep" not in out and row["read"] in ("task_address", "task_sends") and (row["order"] == "stored_late" or row["around"] == "earlier_turn") and rng.random() < 0.75:
            row = complete({**out, "read": row["read"], "keep": rng.choice(["heap", "field", "nested"])}, rng) or row
        if row:
            return row


# The std modules that are not in the prelude, and what in a program's text asks for each.
MODULES = {"std/hashset.blz": r"HashSet<", "std/concurrency.blz": r"Channel<", "std/deque.blz": r"Deque<", "std/pool.blz": r"Pool<", "std/iter.blz": r"Vec_(?:sort|fold|map|filter|find)\b"}


def imports(src):
    return "".join(f'import "{m}"\n' for m, use in MODULES.items() if re.search(use, src))


# ── A program's text ────────────────────────────────────────────────────────
FN_RE = re.compile(r"^(?:generic )?fn ([\w$]+)[^\n]*\n(.*?)^end$", re.M | re.S)
CLOSURE_RE = re.compile(r"\bfn\([^\n]*\bend\b|^( *)(\S[^\n]*)\bfn\([^\n]*\n(?:\1 [^\n]*\n)*\1end", re.M)
WITH_RE = re.compile(r"^( *)with [^\n]*\n((?:\1 [^\n]*\n)*)\1end$", re.M)
LOOP_RE = re.compile(r"^( *)(loop|(?:for|while) [^\n]*)\n((?:(?!\1 +(?:loop$|for |while ))\1 [^\n]*\n)*)\1end$", re.M)
CALL_RE = re.compile(r"( *)([\w$]+)\(.*\)$")


def that_run(src):
    """@src without the statements that follow, in their block, a call of a function that never returns: they can't run,
    and the compiler refuses them (E_UNREACHABLE). A function counts as one only when nothing in it leaves it (no
    `return` and no `?`, but a closure's own) and a statement of its body, or of a `with` block there, is `exit`, a
    `loop` that no `break` of its own leaves, or a call of another: told of too few, a program is refused with a code of
    its own, and told of too many it would lose a free that runs."""
    def ends(body, never):
        calls = [CALL_RE.match(l) for l in re.findall(r"^    (\S.*)$", body, re.M)]
        return re.search(r"^    forever$", body, re.M) or any(c and (c.group(2) == "exit" or c.group(2) in never) for c in calls)

    def flat(body):
        """@body with no closure in it, what each `with` block holds in its place, and each `loop` told from one that ends
        (`forever`): the innermost first, so a `break` is of the loop it is found in."""
        def told(m):
            head = "forever" if m.group(2) == "loop" and not re.search(r"\bbreak\b", m.group(3)) else "over"
            return f"{m.group(1)}{head}\n" + re.sub(r"\bbreak\b", "left", m.group(3)) + m.group(1) + "end"
        body, was = CLOSURE_RE.sub(r"\1\2", body), None
        while body != was:
            was, body = body, LOOP_RE.sub(told, body)
        was = None
        while body != was:
            was, body = body, WITH_RE.sub(lambda m: re.sub(r"^    ", "", m.group(2), flags=re.M).rstrip("\n"), body)
        return body
    bodies, never, before = [(name, flat(body)) for name, body in FN_RE.findall(src)], set(), None
    bodies = [(name, body) for name, body in bodies if not re.search(r"\breturn\b|(?<!\?)\?(?!\?)", body)]
    while before != never:
        before = set(never)
        never |= {name for name, body in bodies if ends(body, never)}
    if not never:
        return src
    out, past, opened = [], None, []
    for l in src.split("\n"):
        at = len(l) - len(l.lstrip())
        if past is not None and (not l or at >= past):
            continue
        # The end of a `with` block that was left that way: what follows it can't run either.
        past = at if past is not None and l.strip() == "end" and opened and opened[-1] == at else None
        while opened and opened[-1] >= at and l:
            opened.pop()
        if l.lstrip().startswith("with "):
            opened.append(at)
        out.append(l)
        call = CALL_RE.match(l)
        if call and call.group(2) in never:
            past = at
    return "\n".join(out)


class Program:
    """Declarations by key, in order, and the lines of its entry: `main`, or with @cases (the rows' lines) a test's."""

    def __init__(self):
        self.decls, self.body, self.n, self.tags, self.row, self.cases = {}, [], 0, set(), None, None
        self.flag, self.shows, self.spare, self.named = False, False, None, False
        self.forms, self.picked = {}, {}       # the forms asked for, and the ones taken: {what: (which, of how many)}
        self.lift, self.lifted, self.carrier, self.at_run_time, self.lie = False, [], None, False, None
        self.on = None                         # the freed arena, where the reader is put on it (Carrier)
        self.clears = {}                       # the functions that reset a task's arena and hand a value on, by its type

    def pick(self, what, forms):
        """One of the ways to write @what, by the row itself, so that a row is one program."""
        i = self.forms.get(what, zlib.crc32(f"{what} {sorted((self.row or {}).items())}".encode()) % len(forms))
        i %= len(forms)
        self.picked[what] = (i, len(forms))
        self.tags.add(f"form={what}:{i}")
        return forms[i]

    def new(self, stem):
        self.n += 1
        return f"{stem}_{self.n}"

    def need(self, key, text):
        if key not in self.decls:
            self.decls[key] = None
            self.decls[key] = text() if callable(text) else text

    def text(self, prefix=""):
        """The declarations and the entry, which is `main` itself when @prefix is empty."""
        decls = [d.rstrip("\n") for d in self.decls.values() if d]
        body = "\n".join("    " + l if l else l for l in self.body)
        src = "\n\n".join(decls)
        # A function that reaches a C binding says so (`performs unsafe`).
        names = {m.group(1) for d in decls for m in [re.search(r"^@extern[^\n]*\n(?:@[^\n]*\n)*fn (\S+?)\(", d)] if m}
        changed = True
        while changed:
            changed = False
            for i, d in enumerate(decls):
                m = re.match(r"(?:generic )?fn ([\w$]+)", d)
                if m and m.group(1) not in names and any(re.search(re.escape(n) + r"\b", d) for n in names):
                    names.add(m.group(1))
                    head, rest = d.split("\n", 1)
                    decls[i] = head + EFFECTS + "\n" + rest
                    changed = True
                elif not m:
                    # A struct and the functions written with it.
                    lines = d.split("\n")
                    for j, l in enumerate(lines):
                        m2 = re.match(r"fn ([\w$]+)", l)
                        if m2 and m2.group(1) not in names and any(re.search(re.escape(n) + r"\b", d) for n in names) and not d.startswith("@extern"):
                            names.add(m2.group(1))
                            lines[j] = l + EFFECTS
                            decls[i] = "\n".join(lines)
                            changed = True
        src = "\n\n".join(decls)
        unsafe = EFFECTS if any(re.search(re.escape(n) + r"\b", body) for n in names) else ""
        uses = "" if prefix else imports(src + body)
        if self.cases:
            # Each row is a process of its own, and the rows hold the inputs, so one run is every path.
            entry = 'test "t" cases [\n' + "\n".join("    " + l for l in self.cases) + "\n]\n" + body + "\nend\n"
        elif prefix:
            entry = f"fn f$main(g0: bool, g1: bool) allocs{unsafe}\n{body}\nend\n"
        else:
            used = [g for g in ("g0", "g1") if re.search(rf"\b{g}\b", body)]
            head = ["    const g: i64 = (Stdin.readLine(ambient, 8) ?? \"0\").toInt() ?? 0"] if used else []
            head += [{"g0": "    const g0: bool = g % 2 == 1", "g1": "    const g1: bool = (g / 2) % 2 == 1"}[g] for g in used]
            entry = f"fn main(){unsafe}\n" + "\n".join(head + [body]) + "\nend\n"
        whole = (uses + "\n" * bool(uses) + src + "\n\n" + entry).replace("T$", prefix.upper()).replace("f$", prefix + "_" if prefix else "")
        return that_run(placed(whole))


STRUCT_RE = re.compile(r"^(?:generic )?struct (\w+)(?:<[^>\n]*>)?\n((?:    .*\n)*)", re.M)
UNION_RE = re.compile(r"^(?:generic )?union (\w+)(?:<[^>\n]*>)?\n    \w+\((.*)\)$", re.M)
ALLOC_RE = re.compile(r"\b([A-Z]\w*)(<[^()\n]*>)?(?:\.|_)alloc\(")


def placed(src):
    """@src, with an object whose zero would hold a `Result` placed by `arenaAllocTyped(k, 1, S)` where the text has
    `S.alloc(k)`: that allocator hands its zero out as an S, which E_ZERO_RESULT refuses, and a literal goes to the ambient
    arena alone. The object, its arena and the stores after it are the same. A type is held where a member is one by value,
    a union's where its first variant's payload is, and by an argument of a generic's."""
    has = {m.group(1): [f.split(": ", 1)[1].split(" =")[0].strip() for f in m.group(2).split("\n") if ": " in f] for m in STRUCT_RE.finditer(src)}
    has.update({m.group(1): [m.group(2)] for m in UNION_RE.finditer(src)})
    bad = set()

    def holds(t):
        args = t[t.index("<"):] if "<" in t else ""
        return t.startswith("Result<") or t.split("<")[0] in bad or t.split("<")[0] in has and "Result<" in args and not args.startswith("<*")

    while True:
        more = {n for n, ts in has.items() if n not in bad and any(holds(t) for t in ts)}
        if not more:
            break
        bad |= more
    out, at = [], 0
    for m in ALLOC_RE.finditer(src):
        name = m.group(1) + (m.group(2) or "")
        if at > m.start() or not holds(name):
            continue
        end, deep = m.end(), 1
        while deep:
            deep += {"(": 1, ")": -1}.get(src[end], 0)
            end += 1
        out += [src[at:m.start()], f"arenaAllocTyped({src[m.end():end - 1]}, 1, {name})"]
        at = end
    return "".join(out) + src[at:]


# What a function that reaches a C binding declares: a stated set holds every effect it has.
EFFECTS = " performs unsafe, sync, stdio"

HEADER = '''/* The C side of the programs of tools/lc_convergence_gen.py: it keeps one
 * pointer, one string, one arena and the address of one slot, which it fills with what it is handed or with the
 * pointer it kept, hands each back as it is, reads them when it is
 * handed them and when it is handed nothing, and resets an arena, before its read of
 * an operand or after it. */
static const void* lcv_p;
static string lcv_s;
static Arena* lcv_a;
static inline int64_t lcv_keep(const void* p) { lcv_p = p; return 0; }
static inline void* lcv_kept(void) { return (void*)lcv_p; }
static inline int64_t lcv_keep_text(string s) { lcv_s = s; return 0; }
static inline string lcv_kept_text(void) { return lcv_s; }
static inline int64_t lcv_keep_arena(Arena* a) { lcv_a = a; return 0; }
static inline Arena* lcv_kept_arena(void) { return lcv_a; }
static const void** lcv_pp;
static inline int64_t lcv_keep_slot(void* pp) { lcv_pp = (const void**)pp; return 0; }
static inline int64_t lcv_fill(const void* p) { *lcv_pp = p; return 0; }
static inline int64_t lcv_keep_both(void* pp, const void* p) { lcv_pp = (const void**)pp; lcv_p = p; return 0; }
static inline void* lcv_at(void* p) { return *(void**)p; }
static inline int64_t lcv_deep(void* p) { return (int64_t)**(const uint8_t**)p; }
static inline int64_t lcv_restore(void) { *lcv_pp = lcv_p; return 0; }
static inline int64_t lcv_read(const void* p) { return (int64_t)((const uint8_t*)p)[0]; }
static inline int64_t lcv_read_text(string s) { return (int64_t)((const uint8_t*)s.data)[0]; }
static inline int64_t lcv_use_arena(Arena* a) { char* p = (char*)arena_alloc(a, 8); p[0] = 1; return p[0]; }
static inline int64_t lcv_read_held(void) { return lcv_read(lcv_p); }
static inline int64_t lcv_read_held_text(void) { return lcv_read_text(lcv_s); }
static inline int64_t lcv_use_held_arena(void) { return lcv_use_arena(lcv_a); }
static inline int64_t lcv_reset(Arena* a) { Arena_reset(a); return 0; }
static inline int64_t lcv_reset_read(Arena* a, const void* p) { Arena_reset(a); return lcv_read(p); }
static inline int64_t lcv_read_reset(Arena* a, const void* p) { int64_t v = lcv_read(p); Arena_reset(a); return v; }
static inline int64_t lcv_reset_read_held(Arena* a) { Arena_reset(a); return lcv_read_held(); }
static inline int64_t lcv_read_reset_held(Arena* a) { int64_t v = lcv_read_held(); Arena_reset(a); return v; }
static inline int64_t lcv_reset_read_held_text(Arena* a) { Arena_reset(a); return lcv_read_held_text(); }
static inline int64_t lcv_read_reset_held_text(Arena* a) { int64_t v = lcv_read_held_text(); Arena_reset(a); return v; }
static inline int64_t lcv_reset_read_held_arena(Arena* a) { Arena_reset(a); return lcv_use_held_arena(); }
static inline int64_t lcv_read_reset_held_arena(Arena* a) { int64_t v = lcv_use_held_arena(); Arena_reset(a); return v; }
static inline int64_t lcv_reset_read_text(Arena* a, string s) { Arena_reset(a); return lcv_read_text(s); }
static inline int64_t lcv_read_reset_text(Arena* a, string s) { int64_t v = lcv_read_text(s); Arena_reset(a); return v; }
'''


def c_decl(P, name, symbol, sig, marks):
    # (One that gives a pointer and takes none is marked `@from(none)`: each such C here gives back what `lcv_keep*` kept.)
    P.need("c_" + name, f'@extern(header: "lcv.h", symbol: "{symbol}")\n{marks}fn f$c_{name}{sig} performs unsafe\nend')


def c_reset(P):
    c_decl(P, "reset", "lcv_reset", "(a: *Arena) -> i64", "@writes(none) @keeps(none) @frees(a)\n")


# ── The kinds: each type, the ways it is made and the ways it is read ───────
LETTER = {"string": "S", "object": "N", "struct": "R", "vec": "I", "vec_string": "V", "vec_vec": "W", "vec_object": "D", "map": "M",
          "union": "U", "result": "E", "raw": "P", "error": "X", "holder": "H", "number": "Q", "arena": "A", "channel": "C",
          "deque": "K", "pool": "B"}
TYPE = {"string": "string", "object": "*T$Node", "struct": "T$Rec", "vec": "Vec<i64>", "vec_string": "Vec<string>", "vec_vec": "Vec<Vec<i64>>",
        "vec_object": "Vec<*T$Node>", "map": "HashMap<string, string>", "union": "T$Opt", "result": "Result<string>", "raw": "*u8",
        "error": "Result<i64>", "holder": "*T$Keep", "number": "*i64", "arena": "*Arena", "channel": "Channel<i64>",
        "deque": "Deque<string>", "pool": "T$Bag"}
VALUE = {"object": "T$Node", "holder": "T$Keep", "number": "i64", "vec_object": "T$Node"}      # what a pointer of the kind points to


def bind(kind):
    """How a binding that holds the value, or a struct or a Result that holds it, is declared: every use of an arena
    writes through its handle. Every such binding takes its keyword from here, whatever way makes it (#1438)."""
    return "mut" if kind == "arena" else "const"


def need_kind(P, kind):
    if kind == "channel":
        P.need("post", "fn f$post(c: Channel<i64>) -> bool\n    mut o: Channel<i64> = c\n    const r: Result<void> = o.send(1)\n    return r.ok\nend")
    if kind == "map":
        P.need("mget", 'fn f$mget(m: HashMap<string, string>) -> string\n    return m.get("q") ?? "none"\nend')
    if kind == "deque":
        P.need("dget", 'fn f$dget(d: Deque<string>) -> string\n    mut o: Deque<string> = d\n    return o.front() ?? "none"\nend')
    if kind == "pool":
        P.need("Bag", '@derive(Clone)\nstruct T$Bag\n    p: Pool<string>\n    key: PoolKey<string>\nend\n\n'
                      'fn f$pget(b: T$Bag) -> string\n    mut o: Pool<string> = b.p\n    return o.get(b.key) ?? "none"\nend')
    on = "\n    on: bool" if P.flag else ""
    if kind in ("object", "vec_object", "number"):
        P.need("Node", f"@derive(Clone{', Show, Equal, Hash' if P.shows else ''})\nstruct T$Node\n    v: i64\n    s: string{on}\nend")
    if kind == "holder":
        P.need("Keep", f"@derive(Clone{', Show' if P.shows else ''})\nstruct T$Keep\n    v: i64\n    ar: *Arena{on}\nend")
    if kind == "struct":
        P.need("Rec", f"@derive(Clone{', Show' if P.shows else ''})\nstruct T$Rec\n    s: string\n    w: Vec<string>\nend")
    if kind == "union":
        P.need("Opt", "union T$Opt\n    Some(string)\n    None\nend")


# How the second callee of `callee_chain` has the value: handed on, or by the first one's store in a local of the reader's, which
# the first one hands on, and so does the second: what a callee reads of a member it is handed the object of is said by that
# member, and what it hands on, of the object whole (#1783). The first one ends an arena of its own that has nothing to do with
# it: where nothing is freed in a body, the model takes what it is handed as read whole, and would refuse the program for that.
CHAIN = ["passed", "stored"]


def slot(P, kind):
    need_kind(P, kind)
    n = "T$Slot" + LETTER[kind]
    P.need(n, f"struct {n}\n    at: {TYPE[kind]}\nend")
    return n


def method(a, call):
    """`call` on the arena the `*Arena` expression @a names: `&a` is the binding `a` itself."""
    return (a[1:] if a.startswith("&") else a) + "." + call


def text_expr(P, way, A):
    """(lines, a string made in @A the way @way says)."""
    if way == "clone":
        return [], f'"text".clone({A})'
    if way == "fstring":
        P.need("fs", 'fn f$fs(a: *Arena, s: string) -> string\n    return f"{s}xt"\nend')
        return [], f'f$fs({A}, "te")'
    if way == "builder":
        b = P.new("sb")
        return [f"mut {b}: StringBuilder = StringBuilder.new({A}, 8)", f'{b}.append("text")'], f"{b}.build()"
    if way == "split":
        v = P.new("sp")
        return [f'const {v}: Vec<string> = "text,more".split({A}, ",")'], f"{v}[0]"
    if way == "fstring_here":
        # Written in the function itself: its arena is the last one the function names.
        q, n, s = P.new("q"), P.new("n"), P.new("s")
        return ([] if P.named else [f"const {q}: *Arena = {A}"]) + [f"const {n}: i64 = 5", f'const {s}: string = f"te{{{n}}}"'], s
    return [], f'"te".concat({A}, "xt")'


def build(P, kind, way, buf, el):
    """(lines, expression) of a value of @kind: its own block in the arena @buf, what it holds in @el."""
    t = TYPE[kind]
    need_kind(P, kind)
    if kind == "string":
        return text_expr(P, way, el)
    if kind == "raw":
        ls, e = text_expr(P, way, el)
        s = P.new("s")
        return ls + [f"const {s}: string = {e}"], f"{s}.data"
    if kind == "union":
        ls, e = text_expr(P, way, el)
        return ls, f"T$Opt.Some({e})"
    if kind == "result":
        ls, e = text_expr(P, way, el)
        r = P.new("r")
        return ls + [f"const {r}: Result<string> = Ok({e})"], r
    if kind == "error":
        ls, e = text_expr(P, way, el)
        r = P.new("r")
        return ls + [f"const {r}: Result<i64> = Error(LookupError.NoMatch, {e})"], r
    if kind == "arena":
        return [], buf
    if kind == "channel":
        return [], f"Channel.new({buf}, 8)"
    if kind == "holder":
        y = P.new("y")
        return [f"mut {y}: *T$Keep = T$Keep.alloc({buf})", f"{y}.v = 7", f"{y}.ar = {P.spare}"] + [f"{y}.on = true"] * P.flag, y
    if kind in ("object", "number"):
        ls, e = text_expr(P, way, el)
        y = P.new("y")
        return ls + [f"mut {y}: *T$Node = T$Node.alloc({buf})", f"{y}.v = 7", f"{y}.s = {e}"] + [f"{y}.on = true"] * P.flag, y if kind == "object" else f"&{y}.v"
    if kind == "struct":
        ls, e = text_expr(P, way, el)
        ls2, w = build(P, "vec_string", way, buf, el)
        return ls + ls2, f"T$Rec {{ s: {e}, w: {w} }}"
    y = P.new("y")
    if kind == "map":
        ls, e = text_expr(P, way, el)
        ls += [f"mut {y}: {t} = HashMap.new({buf}, 4)", f'_ = {y}.insert("q", {e})']
        i = P.new("i") if way == "grown" else None
        return ls + ([f"for {i} in 0 .. 9", f'    _ = {y}.insert(String.fromInt({el}, {i}), "more")', "end"] if i else []), y
    if kind == "pool":
        ls, e = text_expr(P, way, el)
        return ls + [f"mut {y}: {t} = {t} {{ p: Pool.new({buf}, 2), key: PoolKey_none<string>() }}", f"{y}.key = {y}.p.insert({e}) ?? PoolKey_none<string>()"], y
    ls = [f"mut {y}: {t} = {'Deque' if kind == 'deque' else 'Vec'}.new({buf}, 1)"]
    if kind == "deque":
        l1, e = text_expr(P, way, el)
        one = l1 + [f"_ = {y}.pushBack({e})"]
    elif kind == "vec":
        one = [f"{y}.push(7)"]
    elif kind == "vec_string":
        l1, e = text_expr(P, way, el)
        one = l1 + [f"{y}.push({e})"]
    elif kind == "vec_vec":
        z = P.new("z")
        one = [f"mut {z}: Vec<i64> = Vec.new({el}, 2)", f"{z}.push(7)", f"{y}.push({z})"]
    else:
        l1, e = build(P, "object", way, el, el)
        one = l1 + [f"{y}.push({e})"]
    if way == "grown":
        i = P.new("i")
        return ls + [f"for {i} in 0 .. 5"] + ["    " + l for l in one] + ["end"], y
    return ls + one, y


# How the exit frees the arena its Error's text then goes to, past the compiler's reading of the defers: by a name a
# callee set through its address, by one set through a pointer, by the cleanup of an object that holds the arena. Or it
# frees it by such a name, and a defer that is not registered yet frees it by its own (#1623). `own_cleanup` is that
# cleanup in the arena the text is in, so it runs once the text has moved; `in_callee` frees both arenas in one callee.
LEFT = ["by_callee", "by_pointer", "by_cleanup", "defer_after", "own_cleanup", "in_callee"]


# How the program destroys the arena the runtime then destroys as `main` returns: itself, in a callee, by a name of its
# own, in a defer, on one path, or in the cleanup of an object of that arena, by a copy of its handle. The last one ends
# the process, so the runtime frees nothing (#1624). Or a callee stores memory of its own in an object, frees that
# object's arena, whose cleanup reads it, and ends the process or loops without end; or a `test` stores the address of
# a local in an object of the ambient arena, and is left by a `return` or by a `?`: the runtime frees that arena once
# the test's frame is gone.
ENDED = ["itself", "callee", "by_name", "defer", "one_path", "cleanup", "then_exits", "stored_exits", "stored_loops", "test_return", "test_try"]


def ended_twice(P, how, other):
    """The last lines of `main`; with @other they destroy an arena of its own in the ambient one's place."""
    e, n = P.new("e"), P.new("n")
    E = "&" + e if other else "ambient"
    ls = [f"mut {e} = Arena.new(64)"] * other
    if how in ("stored_exits", "stored_loops"):
        P.need("T$Told", "@derive(Destroy)\nstruct T$Told\n    s: string\nend\n\nfn T$Told_destroy(self: *T$Told)\n    println(self.s)\nend")
        said, then = '"text"' if other else '"te".concat(&w, "xt")', "exit(0)"
        # (A program that loops for ever has no run: it exits from a function the caller does not see end.)
        if how == "stored_loops":
            P.need("spin", "fn f$spin(n: i64) -> i64\n    if n == 1 exit(0) end\n    return n + 1\nend")
            then = "mut i: i64 = 0\n    loop\n        i = f$spin(i)\n    end"
        f = f"f$told_{how}{'_text' * other}"
        P.need(f, f"fn {f}(t: *T$Told, a: *Arena)\n    mut w = Arena.new(64)\n    t.s = {said}\n    w.destroy()\n    a.destroy()\n    {then}\nend")
        return [f"mut {e} = Arena.new(64)", f"mut {n}: *T$Told = T$Told.allocTracked(&{e})", f"{n}.s = \"text\"", f"{f}({n}, &{e})"]
    if how in ("test_return", "test_try"):
        P.need("T$Seen", "struct T$Num\n    v: i64\nend\n\n@derive(Destroy)\nstruct T$Seen\n    q: *T$Num\nend\n\nfn T$Seen_destroy(self: *T$Seen)\n    println(self.q.v)\nend")
        ls = [f"mut {e}: *T$Num = T$Num.alloc(ambient)"] if other else [f"mut {e}: T$Num = T$Num {{ v: 3 }}"]
        ls += [f"mut {n}: *T$Seen = T$Seen.allocTracked(ambient)", f"{n}.q = {e if other else '&' + e}"]
        if how == "test_return":
            return ls + ["return"]
        # (A test that fails has no truth when it reads nothing freed, so the other one goes on past the `?`.)
        f, said = ("f$stays", "Ok(1)") if other else ("f$leaves", 'Error(LookupError.NoMatch, "no")')
        P.need(f, f"fn {f}() -> Result<i64>\n    return {said}\nend")
        return ls + [f"println({f}()?)", f"{n}.q = T$Num.alloc(ambient)"]
    if how == "callee":
        P.need("ended", "fn f$ended(a: *Arena)\n    a.destroy()\nend")
        return ls + [f"f$ended({E})"]
    if how == "by_name":
        return ls + [f"const {n}: *Arena = {E}", f"{n}.destroy()"]
    if how == "cleanup":
        P.need("T$Last", "@derive(Destroy)\nstruct T$Last\n    ar: *Arena\nend\n\nfn T$Last_destroy(self: *T$Last)\n    mut c: Arena = *self.ar\n    c.destroy()\nend")
        if other:                  # (its cleanup runs as `main` ends, which the caller of a program of a batch does)
            P.need("T$Kept", "struct T$Kept\n    a: Arena\nend")
            ls, E = [f"mut {e}: *T$Kept = T$Kept.alloc(ambient)", f"{e}.a = Arena.new(64)"], f"&{e}.a"
        return ls + [f"mut {n}: *T$Last = T$Last.allocTracked(ambient)", f"{n}.ar = {E}"]
    end = E.lstrip("&") + ".destroy()"
    return ls + {"itself": [end], "defer": ["defer " + end], "one_path": ["if g0", "    " + end, "end"], "then_exits": [end, "exit(0)"]}[how]


def left_error(P, how):
    """A function of the arena its text ends in, which it resets as it leaves and before the text gets there, and of
    another that it does not touch."""
    P.need("leave", 'fn f$leave(a: *Arena) -> Result<i64>\n    return Error(LookupError.NoMatch, "te".concat(a, "xt"))\nend')
    if how in ("by_callee", "defer_after", "in_callee"):
        P.need("point", "fn f$point(p: **Arena, a: *Arena)\n    *p = a\nend")
    own, after = ["mut own = Arena.new(256)", "defer own.destroy()"], []
    if how in ("by_cleanup", "own_cleanup"):
        P.need("T$Left", "@derive(Destroy)\nstruct T$Left\n    ar: *Arena\nend\n\nfn T$Left_destroy(self: *T$Left)\n    self.ar.reset()\nend")
        on = ["mut on = Arena.new(256)", "defer on.destroy()"] if how == "by_cleanup" else []
        ls = own + on + [f"mut h: *T$Left = T$Left.allocTracked({'&on' if on else '&own'})", "h.ar = a"]
    else:
        ls = ["mut q: *Arena = null"] + (["const p: **Arena = &q", "*p = a"] if how == "by_pointer" else ["f$point(&q, a)"]) + own + ["defer q.reset()"]
        if how == "in_callee":
            P.need("both", "fn f$both(a: *Arena, b: *Arena)\n    a.reset()\n    b.reset()\n    a.reset()\nend")
            ls[-1] = "defer f$both(q, &own)"
        after = ["defer a.reset()"] * (how == "defer_after")
    f = f"f$left_{how}"
    P.need(f, f"fn {f}(a: *Arena, b: *Arena) -> Result<i64>\n" + "".join(f"    {l}\n" for l in ls + ["const v: i64 = f$leave(&own)?"] + after + ["return Ok(v)"]) + "end")
    return f


def make(P, kind, way, A, K):
    """(lines, expression) of a value of @kind made in the arena named @A the way the axis says."""
    t = TYPE[kind]
    if way == "mixed_buffer":
        return build(P, kind, "direct", A, K)
    if way == "mixed_elements":
        return build(P, kind, "direct", K, A)
    sig, arg = ("a: *Arena, b: *Arena", f"{A}, {P.spare}") if kind == "holder" else ("a: *Arena", A)

    def maker(key, rt, last):
        """A function of the arena that makes the value and ends as @last says."""
        def decl():
            was, P.spare = P.spare, "b"
            ls, e = build(P, kind, "direct", "a", "a")
            P.spare = was
            return f"fn f${key}({sig}){rt}\n" + "".join(f"    {l}\n" for l in ls + [last(e)]) + "end"
        need_kind(P, kind)
        P.need(key, decl)
        return f"f${key}({arg})"
    if way == "callee":
        return [], maker("mk" + LETTER[kind], f" -> {t}", lambda e: f"return {e}")
    if way == "filled":
        # Written through a pointer the maker is handed.
        sig, y = f"p: *{t}, " + sig, P.new("y")
        ls, e = make(P, kind, "direct", K, K)
        arg = f"&{y}, {arg}"
        return ls + [f"mut {y}: {t} = {e}", maker("fill" + LETTER[kind], "", lambda e: f"*p = {e}")], y
    if way == "tried":
        # Handed up by `?` before it is kept; an Error is what `?` hands up, anything else what it unwraps.
        r, key = P.new("r"), "try" + LETTER[kind]
        if kind in ("result", "error"):
            rt, inner, got = t, maker("mk" + LETTER[kind], f" -> {t}", lambda e: f"return {e}"), "string" if kind == "result" else "i64"
        else:
            rt, inner, got = f"Result<{t}>", maker("ok" + LETTER[kind], f" -> Result<{t}>", lambda e: f"return Ok({e})"), t
        names = ", ".join(x.split(":")[0] for x in sig.split(", "))
        P.need(key, f"fn f${key}({sig}) -> {rt}\n    const v: {got} = {inner.split('(')[0]}({names})?\n    return Ok(v)\nend")
        if kind in ("result", "error"):
            return [], f"f${key}({arg})"
        return [f"{bind(kind)} {r}: {rt} = f${key}({arg})", f"if not {r}.ok", "    exit(3)", "end"], f"{r}.value"
    if way == "derived_clone":
        need_kind(P, kind)
        w = "T$Wrap" + LETTER[kind]
        P.need(w, f"@derive(Clone)\nstruct {w}\n    at: {t}\nend")
        ls, e = build(P, kind, "direct", K, K)
        x, y = P.new("w"), P.new("c")
        return ls + [f"{bind(kind)} {x}: {w} = {w} {{ at: {e} }}", f"{bind(kind)} {y}: {w} = {x}.clone({A})"], f"{y}.at"
    if way == "dead_copy":
        # Once the part is zero in the copy, an integer of it is read out of nothing, and such a row says nothing.
        ls, e = build(P, kind, "direct", A, A)
        how = P.pick("dead", ["result", "pool", "map"] + ["sent"] * (kind not in SENT | {"arena"}))
        x, y, r, w = P.new("w"), P.new("c"), P.new("r"), "T$Dead" + how.title() + LETTER[kind]
        if how == "sent":
            return ls + [f"mut {x}: Result<{t}> = Ok({e})", f"{x} = Error(LookupError.NoMatch, \"no\")", f"mut {y}: Channel<Result<{t}>> = Channel.new({K}, 2)", f"_ = {y}.send({x})",
                         f"{bind(kind)} {r}: Result<Result<{t}>> = {y}.recv({K})", f"if not {r}.ok", "    exit(3)", "end"], f"{r}.value.value"
        ty = {"result": f"Result<{t}>", "pool": f"Pool<{t}>", "map": f"HashMap<i64, {t}>"}[how]
        P.need(w, f"@derive(Clone)\nstruct {w}\n    at: {ty}\nend")
        copied = f"{bind(kind)} {y}: {w} = {x}.clone({K})"
        if how == "result":
            return ls + [f"mut {x}: {w} = {w} {{ at: Ok({e}) }}", f"{x}.at = Error(LookupError.NoMatch, \"no\")", copied], f"{y}.at.value"
        if how == "pool":
            # (Beside a live one: a pool with none is copied with no slot to look in.)
            z, (ol, oe) = P.new("z"), make(P, kind, "direct", K, K)
            return ls + ol + [f"mut {x}: {w} = {w} {{ at: Pool.new({K}, 2) }}", f"const {z}: PoolKey<{t}> = {x}.at.insert({e}) ?? PoolKey_none<{t}>()", f"_ = {x}.at.insert({oe})",
                         f"_ = {x}.at.remove({z})", copied], f"raw({y}.at.slots[0])"
        P.need("dead", "generic fn f$dead<V>(m: *HashMap<i64, V>) -> V\n    mut at: i64 = 0\n    for i in 0 .. m.capacity\n"
                       "        if raw(m.state[i]) != 0 at = i end\n    end\n    return raw(m.values[at])\nend")
        return ls + [f"mut {x}: {w} = {w} {{ at: HashMap.new({K}, 4) }}", f"_ = {x}.at.insert(1, {e})", f"_ = {x}.at.remove(1)",
                     f"mut {y}: {w} = {x}.clone({K})"], f"f$dead<{t}>(&{y}.at)"
    if way == "left_error":
        how = P.pick("left", LEFT)
        return [], f"{left_error(P, how)}({A}, {K})"
    if way == "spread":
        # The value's field has a default where its type can have one (E_FIELD_DEFAULT: a text), and the literal leaves it
        # out: what it holds is the spread's.
        ls, e = build(P, kind, "direct", A, A)
        how = P.pick("spread", SPREAD)
        x, y, w = P.new("w"), P.new("c"), "T$Spr" + LETTER[kind]
        default = ' = "none"' if kind == "string" else ""
        P.need(w, f"struct {w}\n    k: i64\n    at: {t}{default}\n    n: i64 = 3\nend")
        b = bind(kind)
        ls = ls + [f"{b} {x}: {w} = {w} {{ k: 1, at: {e} }}"]
        if how == "literal":
            return ls + [f"{b} {y}: {w} = {w} {{ ...{x}, k: 2 }}"], f"{y}.at"
        if how == "twice":
            z = P.new("c")
            return ls + [f"{b} {z}: {w} = {w} {{ ...{x}, n: 4 }}", f"{b} {y}: {w} = {w} {{ ...{z}, k: 2 }}"], f"{y}.at"
        if how == "returned":
            P.need(w + "f", f"fn f$with{LETTER[kind]}(h: {w}) -> {w}\n    return {w} {{ ...h, k: 2 }}\nend")
            return ls + [f"{b} {y}: {w} = f$with{LETTER[kind]}({x})"], f"{y}.at"
        if how == "nested":
            P.need(w + "o", f"struct {w}o\n    n: i64\n    of: {w}\nend")
            return ls + [f"{b} {y}: {w}o = {w}o {{ n: 1, of: {w} {{ ...{x}, k: 2 }} }}"], f"{y}.of.at"
        if how == "payload":
            P.need(w + "u", f"union {w}u\n    Of({w})\n    No\nend")
            P.need(w + "g", f"fn f$held{LETTER[kind]}(u: {w}u) -> {w}\n    match u\n        case {w}u.Of(h) => return h\n        case {w}u.No => return {w} {{ k: 0 }}\n    end\nend")
            u = P.new("u")
            return ls + [f"{b} {u}: {w}u = {w}u.Of({w} {{ ...{x}, k: 2 }})", f"{b} {y}: {w} = f$held{LETTER[kind]}({u})"], f"{y}.at"
        return ls + [f"mut {y}: *{w} = {w}.alloc({K})", f"*{y} = {w} {{ ...{x}, k: 2 }}"], f"{y}.at"
    if way == "recv":
        ls, e = build(P, kind, "direct", K, K)
        c, r = P.new("ch"), P.new("r")
        return ls + [f"mut {c}: Channel<{t}> = Channel.new({K}, 2)", f"_ = {c}.send({e})", f"{bind(kind)} {r}: Result<{t}> = {c}.recv({A})",
                     f"if not {r}.ok", "    exit(3)", "end"], f"{r}.value"
    if way == "ambient":
        on = ", on: true" if P.flag else ""
        need_kind(P, kind)
        if kind == "holder":
            return [], f"alloc T$Keep {{ v: 7, ar: {P.spare}{on} }}"
        if kind in ("object", "number"):
            y, e = P.new("y"), f'alloc T$Node {{ v: 7, s: "te".concat(ambient, "xt"){on} }}'
            return ([], e) if kind == "object" else ([f"const {y}: *T$Node = {e}"], f"&{y}.v")
        return build(P, kind, "direct", "ambient", "ambient")
    return build(P, kind, way, A, A)


def shown(kind, x):
    """What a read of the value prints: the deepest memory of it there is."""
    return {"string": x, "object": f"{x}.s", "struct": f"{x}.w[0]", "vec": f"{x}[0]", "vec_string": f"{x}[0]", "vec_vec": f"{x}[0][0]",
            "vec_object": f"{x}[0].s", "map": f'{x}.get("q") ?? "none"', "result": f"{x}.value", "raw": f"raw({x}[0])",
            "error": f"{x}.error", "holder": f"{x}.v", "number": f"raw({x}[0])", "arena": f'"te".concat({x}, "xt")', "channel": f"f$post({x})", "deque": f"f$dget({x})", "pool": f"f$pget({x})"}.get(kind)


def integer(kind, x):
    """An integer read out of the value's memory."""
    return {"string": f"{x}[0]", "object": f"{x}.v", "struct": f"{x}.s[0]", "vec": f"{x}[0]", "vec_string": f"{x}[0].length", "vec_vec": f"{x}[0][0]",
            "vec_object": f"{x}[0].v", "union": f"f$opt({x})[0]", "result": f"{x}.value[0]", "error": f"{x}.error[0]", "raw": f"raw({x}[0])", "holder": f"{x}.v",
            "number": f"raw({x}[0])", "map": f"f$mget({x})[0]", "arena": f"{x}.footprint() % 64", "deque": f"f$dget({x})[0]", "pool": f"f$pget({x})[0]"}[kind]


def truth_of(kind, x):
    """A condition that reads the value's memory, and is true of it."""
    if kind == "arena":
        return f"{x}.footprint() >= 0"
    if kind == "channel":
        return f"f$post({x})"
    return f'{x}.has("q")' if kind == "map" else f"{integer(kind, x)} > 0"


def show(kind, x, matched=False):
    """The statements that read the value @x; an Error's text is asked for, or with @matched bound by an arm."""
    if kind == "union":
        return [f"match {x}", "    case T$Opt.Some(z) => println(z)", '    case T$Opt.None => println("none")', "end"]
    if kind == "result":
        return [f"if {x}.ok", f"    println({x}.value)", "end"]
    if kind == "error":
        if matched:
            return [f"match {x}", "    case Ok(num) =>", "        println(num)", "    case Error(text) =>", "        println(text)", "end"]
        return [f"if not {x}.ok", f"    println({x}.error)", "end"]
    if kind == "channel":
        return [f"println(f$post({x}))"]
    return [f"println({shown(kind, x)})"]


def hold(P):
    P.need("Hold", "struct T$Hold\n    ar: *Arena\nend")


def two(P):
    """The value that holds two arenas, made in one of two forms: returned by a function, or written in place."""
    P.need("Two", "struct T$Two\n    a: Arena\n    b: Arena\nend")
    if P.pick("two", ["returned", "literal"]) == "literal":
        return "T$Two { a: Arena.new(1024), b: Arena.new(1024) }"
    P.need("two", "fn f$two() -> T$Two\n    return T$Two { a: Arena.new(1024), b: Arena.new(1024) }\nend")
    return "f$two()"


HELPED = ["toString", "derived", "fstring", "generic_to_str", "generic_fstring", "generic_assert", "method_struct_first", "method_pointer_first",
          "fstring_both", "generic_struct", "generic_field"]
HELPED_EQUAL = HELPED + ["generic_equal"]


def helped_forms(row):
    """The ways a row's helper is called. A map may call any Equal, and one with an effect is refused there (#1333): one
    that frees an arena has the effects of every cleanup, so it is written where no cleanup reads."""
    return HELPED if row["around"] in ONE_RUN or row["read"] == "cleanup" else HELPED_EQUAL


def helped(P, way):
    """A function that frees the arena it is handed: a helper of a type does, and @way says what calls the helper."""
    if way in ("method_struct_first", "method_pointer_first", "fstring_both", "generic_struct", "generic_field"):
        return instances(P, way)
    made = "const x: T$Nuke = T$Nuke { ar: a }"
    if way not in ("generic_assert", "generic_equal"):
        P.need("Nuke", "struct T$Nuke\n    ar: *Arena\nend\n\nfn T$Nuke_toString(self: *T$Nuke, arena: *Arena) -> string\n    self.ar.reset()\n    return \"in\"\nend")
    if way == "derived":
        P.need("Nukes", "@derive(Show)\nstruct T$Nukes\n    i: T$Nuke\n    n: i64\nend")
        made, call = "const x: T$Nukes = T$Nukes { i: T$Nuke { ar: a }, n: 1 }", "println(T$Nukes_toString(&x, &w))"
    elif way == "toString":
        call = "println(T$Nuke_toString(&x, &w))"
    elif way in ("generic_assert", "generic_equal"):
        # `assertEq` calls the type's Equal, and its Show where the two are not equal.
        n = "T$Unlike" if way == "generic_assert" else "T$Alike"
        frees, equal = ("", "false") if way == "generic_assert" else ("    a.ar.reset()\n", "true")
        P.need(n, f"struct {n}\n    ar: *Arena\nend\n\nfn {n}_equal(a: *{n}, b: *{n}) -> bool\n{frees}    return {equal}\nend\n\n"
                  f"fn {n}_toString(self: *{n}, arena: *Arena) -> string\n" + "    self.ar.reset()\n" * (way == "generic_assert") + '    return "in"\nend')
        made = f"const x: {n} = {n} {{ ar: a }}"
        P.need("gsame", "generic fn f$gsame<T>(x: T, y: T, a: *Arena) -> Result<void>\n    assertEq(x, y)?\n    return Ok()\nend")
        call = f"println(f$gsame<{n}>(x, x, &w).ok)"
    else:
        call = f"println({said(P, way, 'T$Nuke')}(x, &w))"
    P.need("helped_" + way, f"fn f$helped_{way}(a: *Arena)\n    mut w = Arena.new(64)\n    defer w.destroy()\n    {made}\n    {call}\nend")
    return "f$helped_" + way


def instances(P, way):
    """A function that frees the arena it is handed, by what one instance of a generic calls: a method of its `x: T`, used
    at a struct and at a pointer to it, which free different arenas, in either order; the Show of one in an f-string,
    the same; a method of a generic struct handed as `T`; or a field of `x: T`, where T is a pointer."""
    both = way in ("method_struct_first", "method_pointer_first", "fstring_both")
    if way == "generic_struct":
        P.need("Crate", "generic struct T$Crate<T>\n    v: T\n    ar: *Arena\nend\n\ngeneric fn T$Crate_go<T>(self: *T$Crate<T>) -> i64\n    self.ar.reset()\n    return 1\nend")
    else:
        P.need("Rst", "struct T$Rst\n    n: i64\n    ar: *Arena\nend\n\nfn T$Rst_go(self: *T$Rst) -> i64\n    self.ar.reset()\n    return self.n\nend\n\n"
                      "fn T$Rst_toString(self: *T$Rst, arena: *Arena) -> string\n    self.ar.reset()\n    return \"in\"\nend")
    if way == "fstring_both":
        P.need("gsay", 'generic fn f$gsay<T>(x: T, a: *Arena) -> string\n    return f"{x}"\nend')
        call = lambda t, x: f"println(f$gsay<{t}>({x}, &z))"
    elif way == "generic_field":
        P.need("gfield", "fn f$rsti(a: *Arena) -> i64\n    a.reset()\n    return 1\nend\n\ngeneric fn f$gfield<T>(x: T) -> i64\n    return f$rsti(x.ar)\nend")
        call = lambda t, x: f"println(f$gfield<{t}>({x}))"
    else:
        P.need("gcall", "generic fn f$gcall<T>(x: T)\n    println(x.go())\nend")
        call = lambda t, x: f"f$gcall<{t}>({x})"
    body = ["mut w = Arena.new(64)", "mut z = Arena.new(64)"]
    if both:
        body.append("mut s = T$Rst { n: 1, ar: a }")
        two = [call("T$Rst", "T$Rst { n: 1, ar: &w }"), call("*T$Rst", "&s")]
        body += two[::-1] if way == "method_pointer_first" else two
    elif way == "generic_field":
        body += ["mut s = T$Rst { n: 1, ar: a }", call("*T$Rst", "&s")]
    else:
        body.append(call("T$Crate<i64>", "T$Crate<i64> { v: 1, ar: a }"))
    P.need("helped_" + way, f"fn f$helped_{way}(a: *Arena)\n" + "".join(f"    {l}\n" for l in body + ["z.destroy()", "w.destroy()"]) + "end")
    return "f$helped_" + way


def said(P, way, t):
    """A function that shows the @t it is handed: by the helper's name in a generic body, or in the f-string of a
    generic body or of one written for @t. It is handed the arena the text is built in, which is not the freed one."""
    if way == "fstring":
        key = "say" + re.sub(r"\W", "", t)
        P.need(key, f'fn f${key}(x: {t}, a: *Arena) -> string\n    return f"{{x}}"\nend')
        return "f$" + key
    if way == "generic_to_str":
        P.need("gstr", "generic fn f$gstr<T>(x: T, a: *Arena) -> string\n    return x.toString(a)\nend")
        return f"f$gstr<{t}>"
    P.need("gsay", 'generic fn f$gsay<T>(x: T, a: *Arena) -> string\n    return f"{x}"\nend')
    return f"f$gsay<{t}>"


OFFSET = ["plus", "plus_left", "index", "stepped", "returned", "reset_by_callee", "back", "by_two", "stored"]


def offset(P):
    """A holder of arenas, one of which is reached by moving a pointer to another, in the way the row's `offset` form
    says: (the lines that make them, the arenas' names with the reached one first, its expression, a sibling's, the
    parameter a callee is handed, the line that frees the sibling or None). `stepped` moves a local, which a callee is
    handed; `back` steps down from the second arena to the first; `by_two` steps over one of three; `stored` writes the
    moved pointer into a field and reads it back from there; `reset_by_callee` turns the two round: the carrier is the
    first, and a callee resets the one past it."""
    o, pp = P.new("ow"), P.new("pp")
    way = P.pick("offset", OFFSET)
    if way == "by_two":
        P.need("Three", "struct T$Three\n    a: Arena\n    b: Arena\n    c: Arena\nend")
        lines, over = [f"mut {o}: T$Three = T$Three {{ a: Arena.new(1024), b: Arena.new(1024), c: Arena.new(1024) }}"], [o + ".c", o + ".a", o + ".b"]
    else:
        lines, over = [f"mut {o}: T$Two = {two(P)}"], [o + ".b", o + ".a"]
    lines.append(f"const {pp}: *Arena = &{o}.{'b' if way == 'back' else 'a'}")
    param = (pp, "*Arena", pp)
    if way == "plus":
        return lines, over, f"({pp} + 1)", pp, param, None
    if way == "plus_left":
        return lines, over, f"(1 + {pp})", pp, param, None
    if way == "index":
        return lines, over, f"(&raw({pp}[1]))", pp, param, None
    if way == "back":
        return lines, over[::-1], f"({pp} - 1)", pp, param, None
    if way == "by_two":
        return lines, over, f"({pp} + 2)", pp, param, None
    if way == "stepped":
        q = P.new("q")
        lines += [f"mut {q}: *Arena = {pp}", f"{q} = {q} + 1"]
        return lines, over, q, f"({q} - 1)", (q, "*Arena", q), None
    if way == "stored":
        hold(P)
        h = P.new("hf")
        lines += [f"mut {h}: T$Hold = T$Hold {{ ar: null }}", f"{h}.ar = {pp} + 1"]
        return lines, over, f"{h}.ar", f"({h}.ar - 1)", (h, "*T$Hold", "&" + h), None
    if way == "returned":
        P.need("next", "fn f$next(p: *Arena) -> *Arena\n    return p + 1\nend")
        return lines, over, f"f$next({pp})", pp, param, None
    P.need("wipe1", "fn f$wipe1(p: *Arena)\n    (p + 1).reset()\nend")
    return lines, over[::-1], pp, f"({pp} + 1)", param, f"f$wipe1({pp})"


class Carrier:
    """The arena a cleanup is registered on, or a task started on, named the way the row's `carrier` says: `open` makes
    it, `X` names it, `twin` is the other arena under that name. With @lift the caller makes it and hands over what it
    is named through."""

    def __init__(self, P, lift=False, how=None):
        self.P, self.how = P, how or (P.row or {}).get("carrier", "own")
        self.free_too = P.on is not None           # it is the arena the sentence frees, which has its own end
        if self.free_too:
            self.X = self.X0 = P.on
            self.open, self.over, self.twin, self.twin_free, self.by_own, self.lifted = [], [], None, None, False, False
            return
        how, w = self.how, P.new("w")
        self.open, self.twin, self.over, t, u = [f"mut {w} = Arena.new(1024)"], None, [w], P.new("tw"), P.new("u")
        self.twin_free = None
        more = lambda: self.open.extend([f"mut {t} = Arena.new(1024)", f"mut {u} = Arena.new(1024)"]) or self.over.extend([t, u])
        self.X, param = "&" + w, (w, "*Arena", "&" + w)
        if how == "pair_field":
            o = P.new("ow")
            self.open, self.over, self.X, self.twin, param = [f"mut {o}: T$Two = {two(P)}"], [o + ".b", o + ".a"], f"&{o}.b", f"&{o}.a", (o, "*T$Two", "&" + o)
        elif how == "pair_offset":
            self.open, self.over, self.X, self.twin, param, self.twin_free = offset(P)
        elif how == "holder":
            hold(P)
            h = P.new("ho")
            self.open += [f"mut {u} = Arena.new(1024)", f"mut {h}: *T$Hold = T$Hold.alloc(&{u})", f"{h}.ar = &{w}"]
            self.over, self.X, param = [w, u], h + ".ar", (h, "*T$Hold", h)
        elif how in ("set_by_alias", "by_callee_holder"):
            hold(P)
            h, g = P.new("ho"), P.new("g")
            self.open += [f"mut {h}: T$Hold = T$Hold {{ ar: null }}", f"const {g}: *T$Hold = &{h}", f"{g}.ar = &{w}"] if how == "set_by_alias" else \
                         [f"mut {h}: T$Hold = T$Hold {{ ar: &{w} }}"]
            self.X, param = h + ".ar", (h, "*T$Hold", "&" + h)
        elif how in ("holder_element", "arena_element"):
            v, x, y = P.new("hs"), P.new("hx"), P.new("hy")
            more()
            if how == "holder_element":
                hold(P)
                self.open += [f"mut {x}: *T$Hold = T$Hold.alloc(&{u})", f"{x}.ar = &{t}", f"mut {y}: *T$Hold = T$Hold.alloc(&{u})", f"{y}.ar = &{w}",
                              f"mut {v}: Vec<*T$Hold> = Vec.new(&{u}, 2)", f"{v}.push({x})", f"{v}.push({y})"]
                self.X, self.twin, param = f"{v}[1].ar", f"{v}[0].ar", (v, "Vec<*T$Hold>", v)
            else:
                self.open += [f"mut {v}: Vec<*Arena> = Vec.new(&{u}, 2)", f"{v}.push(&{t})", f"{v}.push(&{w})"]
                self.X, self.twin, param = f"{v}[1]", f"{v}[0]", (v, "Vec<*Arena>", v)
        # A carrier is ended by the name it is reached through, or by the arena's own, where that is in scope.
        self.by_own = how not in ("own", "by_generic") and not lift and P.pick("carrier_end", [False, True])
        self.X0, self.lifted = self.X, lift
        if lift:
            P.lifted.append((self.open, param, self))
            self.open = []
            if self.X == "&" + w:
                self.X = w
        P.carrier = self

    def reg(self, cls, fields):
        """The lines that register an object of @cls with its (field, type, value)s."""
        m = self.P.new("m")
        if self.how == "by_generic":
            f = "f$regt" + cls[2:]
            self.P.need(f, f"generic fn {f}<T>(v: T, w: *Arena, {', '.join(f'x{i}: {t}' for i, (_, t, _) in enumerate(fields))}) -> T\n"
                           f"    mut m: *{cls} = {cls}.allocTracked(w)\n" + "".join(f"    m.{n} = x{i}\n" for i, (n, _, _) in enumerate(fields)) + "    return v\nend")
            return [f"println({f}<i64>(1, {self.X}, {', '.join(v for _, _, v in fields)}))"]
        if self.how in ("by_callee", "by_callee_holder"):
            by = self.how == "by_callee_holder"
            f = "f$reg" + ("h" if by else "") + cls[2:]
            self.P.need(f, f"fn {f}({'h: *T$Hold' if by else 'w: *Arena'}, {', '.join(f'x{i}: {t}' for i, (_, t, _) in enumerate(fields))})\n"
                           f"    mut m: *{cls} = {cls}.allocTracked({'h.ar' if by else 'w'})\n" + "".join(f"    m.{n} = x{i}\n" for i, (n, _, _) in enumerate(fields)) + "end")
            return [f"{f}({self.holder() if by else self.X}, {', '.join(v for _, _, v in fields)})"]
        return [f"mut {m}: *{cls} = {cls}.allocTracked({self.X})"] + [f"{m}.{n} = {v}" for n, _, v in fields]

    def holder(self):
        return ("" if self.lifted else "&") + self.X[:-3]

    def start(self, f, args):
        """The line that starts @f as a task with its (type, value)s."""
        if self.how == "by_generic":
            g = f + "_got"
            self.P.need(g, f"generic fn {g}<T>(v: T, w: *Arena, {', '.join(f'x{i}: {t}' for i, (t, _) in enumerate(args))}) -> T\n"
                           f"    {self.spawn('w', f, [(t, f'x{i}') for i, (t, _) in enumerate(args)])}\n    return v\nend")
            return f"println({g}<i64>(1, {self.X}, {', '.join(v for _, v in args)}))"
        if self.how in ("by_callee", "by_callee_holder"):
            by = self.how == "by_callee_holder"
            g = f + "_go" + ("h" if by else "")
            self.P.need(g, f"fn {g}({'h: *T$Hold' if by else 'w: *Arena'}, {', '.join(f'x{i}: {t}' for i, (t, _) in enumerate(args))})\n"
                           f"    {self.spawn('h.ar' if by else 'w', f, [(t, f'x{i}') for i, (t, _) in enumerate(args)])}\nend")
            return f"{g}({self.holder() if by else self.X}, {', '.join(v for _, v in args)})"
        return self.spawn(self.X, f, args)

    def spawn(self, w, f, args):
        """The spawn of @f on the arena @w with its (type, value)s. With `beside=started_cleared` one of its operands is
        a call that resets @w, which holds nothing yet: the operands run once and in order, and the task's block is
        allocated after the last (#1577), so the task is started as it is without the call."""
        P, vs = self.P, [v for _, v in args]
        if P.row is not None and P.row["beside"] == "started_cleared" and not self.free_too:
            way = P.pick("started", STARTED)
            if way == "arena_resets":
                P.need("cleared", "fn f$cleared(w: *Arena) -> *Arena\n    w.reset()\n    return w\nend")
                w = f"f$cleared({w})"
            else:
                t, joins = args[-1][0], way == "argument_spawns_and_joins"
                name = P.clears.setdefault((joins, t), f"f$clear{'ed_task' * joins}_{len(P.clears)}")
                if joins:
                    P.need("idle", "fn f$idle(n: i64)\n    println(n)\nend")
                P.need(name, f"fn {name}(w: *Arena, v: {t}) -> {t}\n" + "    spawn(w) f$idle(3)\n" * joins + "    w.reset()\n    return v\nend")
                vs[-1] = f"{name}({w}, {vs[-1]})"
        return f"spawn({w}) {f}({', '.join(vs)})"

    def end(self, task=False):
        """What ends the carrier: its cleanups run, or its task is waited for (a reset would cancel one not begun)."""
        if self.free_too:
            return []
        left = self.P.row is not None and self.P.row["ends"] == "left"
        if task or self.how in ("own", "by_callee", "by_generic"):
            gone, self.over = self.over[0], self.over[1:] if self.lifted else self.over
            return [method(self.X, "destroy()")] + ([] if self.lifted or left else [o + ".destroy()" for o in self.over if o != gone])
        if self.by_own:
            return [self.over[0] + ".reset()"] if left else [o + ".destroy()" for o in self.over]
        return [method(self.X, "reset()")] + ([] if self.lifted or left else [o + ".destroy()" for o in self.over])

    def name(self):
        """The name its free is written with."""
        return "&" + self.over[0] if self.by_own else self.X


# What is ended before the free in place of the arena the reader's task runs on: a copy of its handle, in a local or in an
# object, once another arena was made in the place the task was started from; or the arena that a loop's next turn made
# in that place, for a second task, alone or as a member of a struct a call returns; or one of two arenas that the task was
# started on either of, by a branch or as a callee picks, where it runs on the other, which a callee left in an object.
# The first task is joined by none of them.
# The operand of a spawn that resets the arena the task is started on, before the spawn: the arena itself, handed on by a
# call that resets it, or the last argument, handed on by one that resets it, or that starts a task there and resets it.
STARTED = ["arena_resets", "argument_resets", "argument_spawns_and_joins"]

JOINS = ["copied_local", "copied_member", "made_again", "made_again_in_a_struct", "nameless_by_branch", "nameless_by_callee"]
# The names of a free that join the arena with the other one: a branch, a container's elements, and the objects of one class of
# the heap. Beside them alone the callee that makes the owner of the arena leaves the arena in it (`form=heap:2`): the caller has
# no name for it, and a checker that joins the names it has says that the free is of the other one (#1797). By any other name, or
# in a function that is handed the arena, the free is of an arena with no name and of nothing else, which the model doesn't judge.
# So is an end of it by the member's own name, which would hide the rest: nothing ends it.
HEAP = ["struct", "resource", "left_by_callee"]
MIXED = ("either", "arena_element", "holder_element")


def left_in(P):
    """The function that makes an object and leaves in it an arena it made. It ends another, which has nothing to do with it: where
    nothing is freed in a body, the model takes what it is handed as read whole."""
    P.need("Own", "struct T$Own\n    a: Arena\nend")
    P.need("left", "fn f$left(k: *Arena) -> *T$Own\n    mut e = Arena.new(64)\n    e.destroy()\n    mut o: *T$Own = T$Own.alloc(k)\n    o.a = Arena.new(1024)\n    return o\nend")
    return "f$left"


def joins_nothing(P, way, K, start, g, d):
    """The lines that start the reader's task by @start (an arena's address, a gate and the address of an end, to a line),
    wait for it to begin, and then end an arena that is not the one it runs on; and what is left to end once the task is
    done. Its gate is @g, and it says in `n` of @d that it is done; a second task has its own, in `m`."""
    w, c = P.new("w"), P.new("c")
    if way.startswith("nameless"):
        o = P.new("ow")
        out = [f"mut {o}: *T$Own = {left_in(P)}({K})", f"mut {w} = Arena.new(1024)"]
        if way == "nameless_by_branch":
            out += [f"mut {c}: *Arena = &{w}", f"if {g}.go == 0", f"    {c} = &{o}.a", "end"]
        else:
            P.need("either", "fn f$either(o: *T$Own, w: *Arena, g: *T$Gate) -> *Arena\n    if g.go == 0 return &o.a end\n    return w\nend")
            out += [f"mut {c}: *Arena = f$either({o}, &{w}, {g})"]
        return out + [start(c, g, f"&{d}.n"), f"f$until(&{g}.begun)", f"{w}.destroy()"], []
    if way.startswith("copied"):
        out = [f"mut {w} = Arena.new(1024)"]
        if way == "copied_local":
            out, end = out + [f"mut {c} = {w}"], f"{c}.destroy()"
        else:
            P.need("Cop", "struct T$Cop\n    a: Arena\n    n: i64\nend")
            out, end = out + [f"mut {c}: *T$Cop = T$Cop.alloc({K})", f"{c}.a = {w}"], f"{c}.a.destroy()"
        return out + [start("&" + w, g, f"&{d}.n"), f"f$until(&{g}.begun)", f"{w} = Arena.new(64)", end], [w + ".destroy()"]
    g2, now, ends, i = P.new("gt"), P.new("gn"), P.new("en"), P.new("i")
    at, first, again = "&" + w, "Arena.new(64)", "Arena.new(1024)"
    if way == "made_again_in_a_struct":
        two(P)
        P.need("mk2", "fn f$mk2() -> T$Two\n    return T$Two { a: Arena.new(1024), b: Arena.new(64) }\nend")
        at, first, again = f"&{w}.a", "f$mk2()", "f$mk2()"
    # The second task has its gate open: it reads before the free, and has ended when the arena made last is.
    return [f"mut {g2}: *T$Gate = T$Gate.alloc({K})", f"{g2}.go = 1", f"mut {w} = {first}", f"mut {now}: *T$Gate = {g}", f"mut {ends}: *i64 = &{d}.n", f"for {i} in 0 .. 2",
            f"    {w} = {again}", "    " + start(at, now, ends), f"    f$until(&{now}.begun)", f"    {now} = {g2}", f"    {ends} = &{d}.m", "end", at[1:] + ".destroy()"], []


def until(P):
    """A gate that is a number in memory: a task begins, and goes on past the free, when it is set."""
    P.need("Gate", "struct T$Gate\n    begun: i64\n    go: i64\nend\n\nfn f$until(p: *i64)\n    loop\n        if *p == 1 break end\n    end\nend")


def reader(P, kind):
    key = "rd" + LETTER[kind]
    need_kind(P, kind)
    P.need(key, f"fn f${key}(x: {TYPE[kind]}) -> i64\n" + "".join(f"    {l}\n" for l in show(kind, "x")) + "    return 1\nend")
    return "f$" + key


# How the read of `order=apart` knows that the free did not run: by the condition the free is under; by a flag stored past the
# free, before it, or past it with a branch between the two; by a number that counts, set to 0 beside it; or by a flag that one
# turn of a loop stores, the turn that frees (#1596). The read is where the free is not, in all of them.
TOLD = ["condition", "flag", "flag_before", "branch_between", "counter", "one_turn"]
# What the read past `around=branch` is under: nothing, or a flag stored beside the free that says it did not run, though it
# did: set again after, by a callee through its address or by a closure; or that is never stored, for the loop is left between
# the two; or read the wrong way round; or a number beside the free that is 0 by a wrap, or by being taken from 1.
LATE_READS = ("cleanup", "task", "task_gated", "task_address", "task_sends", "c_held")     # ... that end with the function, or are read at no statement of it
LIES = ["nothing", "set_again", "by_address", "by_closure", "left_between", "other_side", "wrapped", "turned"]


def told(P, way, free):
    """The lines before the branch that frees, the branch's own (@free among them), and what is true past it where it did not run."""
    if way == "condition":
        return [], free, "not g0"
    if way == "counter":
        n = P.new("nn")
        return [f"mut {n}: i64 = 0", f"{n} = {n} + 1"], free + [f"{n} = 0"], f"{n} > 0"
    f = P.new("fd")
    out, store = [f"mut {f}: bool = true"], [f"{f} = false"]
    if way == "flag_before":
        return out, store + free, f
    if way == "branch_between":
        return out, free + ["if g1", "    println(1)", "end"] + store, f
    if way == "one_turn":
        i = P.new("i")
        return out, [f"for {i} in 0 .. 3", f"    if {i} == 1"] + indent(free + store, 2) + ["    end", "end"], f
    return out, free + store, f


def lied(P, way):
    """(The lines before the branch that frees, those that go round the free, @the free's own to be put in, those past the branch,
    and what the read is under) for a flag beside the free that says it did not run."""
    if way in ("wrapped", "turned"):
        n = P.new("nn")
        if way == "wrapped":
            store = [f"{n} = 1", f"{n} = wrapping({n} + 127)", f"{n} = wrapping({n} + 127)", f"{n} = wrapping({n} + 1)"]
            return [f"mut {n}: u8 = 1"], lambda fl: fl + store, [], f"{n} == 0"
        return [f"mut {n}: i64 = 7"], lambda fl: fl + [f"{n} = 0", f"{n} = {n} + 1", f"{n} = 1 - {n}"], [], f"{n} == 0"
    f = P.new("fd")
    out, store = [f"mut {f}: bool = true"], [f"{f} = false"]
    if way == "left_between":
        i = P.new("i")
        return out, lambda fl: [f"for {i} in 0 .. 1"] + indent(fl + ["if g1 break end"] + store) + ["end"], [], f
    if way == "by_address":
        P.need("hoist", "fn f$hoist(p: *bool)\n    *p = true\nend")
        return out, lambda fl: fl + store + [f"f$hoist(&{f})"], [], f
    if way == "by_closure":
        run1(P)
        return out, lambda fl: fl + store + ["println(f$run1(fn(j: i64) -> i64", f"    {f} = true", "    return j", "end))"], [], f
    if way == "set_again":
        return out, lambda fl: fl + store, [f"{f} = true"], f
    return out, lambda fl: fl + store, [], f"not {f}"


def run1(P):
    P.need("run1", "fn f$run1(body: fn(i64) -> i64) -> i64\n    return body(1)\nend")


def part(kind, x):
    """(type, expression, kind) of a part of the value that is a value itself."""
    return {"object": ("string", f"{x}.s", "string"), "struct": ("string", f"{x}.s", "string"), "vec_string": ("string", f"{x}[0]", "string"),
            "vec_vec": ("Vec<i64>", f"{x}[0]", "vec"), "vec_object": ("*T$Node", f"{x}[0]", "object"),
            "map": ("string", f'{x}.get("q") ?? "none"', "string"), "result": ("string", f"{x}.value", "string"), "error": ("string", f"{x}.error", "string"),
            "union": ("string", f"f$opt({x})", "string"), "deque": ("string", f"f$dget({x})", "string"), "pool": ("string", f"f$pget({x})", "string")}[kind]


def raw_part(kind, x):
    """(type, the address of the value's memory, what reads through it)."""
    return {"string": ("*u8", f"{x}.data", "println(raw(%s[0]))"), "object": ("*i64", f"&{x}.v", "println(raw(%s[0]))"),
            "struct": ("*string", f"{x}.w.data", "println(raw(%s[0]))"), "vec": ("*i64", f"{x}.data", "println(raw(%s[0]))"),
            "vec_string": ("*string", f"{x}.data", "println(raw(%s[0]))"), "vec_vec": ("*Vec<i64>", f"{x}.data", "RAWVEC"),
            "vec_object": ("**T$Node", f"{x}.data", "RAWOBJ"), "holder": ("*i64", f"&{x}.v", "println(raw(%s[0]))")}.get(kind) or \
        ("*u8", (f"f$mget({x})" if kind == "map" else part(kind, x)[1]) + ".data", "println(raw(%s[0]))")


def through(p, kind, ptr):
    """(the lines, the expression) that read the value at the place @p points to: one of a struct, or the value's own."""
    return ([], p + ".at") if not ptr[0] == "*" + TYPE[kind] else ([f"const at: {TYPE[kind]} = *{p}"], "at")


def into(p, kind, ptr):
    """What an assignment through @p writes to."""
    return p + ".at" if not ptr[0] == "*" + TYPE[kind] else "*" + p


def read(P, kind, how, x, K, x_ptr=None, at=None, lift=False):
    """(the lines before the free, the lines that read after it). @x reads the value's place each time it is written,
    @x_ptr is the (type, value) of a pointer to the place or its struct, and @at points to the place itself."""
    t = TYPE[kind]
    if kind == "union" and how in ("condition", "index", "free_operand", "raw_part", "raw_part_before"):
        opt(P)
    if how in ("condition", "flag"):
        c = truth_of(kind, x) if how == "condition" else f"{x}[0].on" if kind == "vec_object" else f"{x}.on"
        return [], P.pick("condition", [[f"if {c}", '    println("yes")', "end"], ["if 1 == 2", '    println("no")', f"elif {c}", '    println("yes")', "end"],
                                        ["loop", f"    if {c} break end", "    break", "end"]])
    if how == "index":
        w, q = P.new("w"), P.new("q")
        return [f"mut {w}: Vec<i64> = Vec.filled({K}, 128, 1)"], P.pick("index", [[f"println(raw({w}.data[{integer(kind, x)}]))"],
                                                                                    [f"const {q}: *i64 = &raw({w}.data[{integer(kind, x)}])", f"println(*{q})"],
                                                                                    [f"println({w}[{integer(kind, x)}])"]])
    if how == "free_operand":
        if kind == "holder":
            return [], [f"{x}.ar.reset()"]
        w = P.new("w")
        return [f"mut {w}: Vec<*Arena> = Vec.filled({K}, 128, {P.spare})"], [f"{w}[{integer(kind, x)}].reset()"]
    if how == "derived":
        trait = P.pick("derived", ["Show", "Equal", "Hash"]) if kind in ("string", "object") else "Clone" if kind in UNDERIVED else "Show"
        need_kind(P, kind)
        if kind in VALUE and kind != "vec_object":         # an object's own helper; the one of a struct that holds it shows a pointer
            n = VALUE[kind]
            if trait == "Show" and P.pick("shown", SHOWN) != "toString":
                return [], [f"println({show_call(P, t, x, K)})"]
            return [], [{"Show": f"println({n}_toString({x}, {K}))", "Equal": f"println({n}_equal({x}, {x}))", "Hash": f"println({n}_hash({x}) > 0)"}[trait]]
        w, o, q = "T$Told" + LETTER[kind], P.new("o"), P.new("o")
        P.need(w, f"@derive({trait})\nstruct {w}\n    at: {t}\nend")
        new = [f"{bind(kind)} {o}: {w} = {w} {{ at: {x} }}"]
        return [], new + derived_call(P, trait, kind, w, o, q, K, x) + (show(kind, q + ".at") if trait == "Clone" else [])
    if how in ("task_address", "task_sends"):
        until(P)
        need_kind(P, kind)
        late = P.row is not None and (P.row["order"] == "stored_late" or P.row["around"] == "earlier_turn")      # what is read is not in the place yet
        # The task is handed the address of the place, or the object the place is in.
        whole = x_ptr is not None and "Slot" in x_ptr[0] and P.pick("given", ["place", "object"]) == "object"
        pt, pv = x_ptr if whole else ("*" + t, at)
        ls, e = through("p", kind, x_ptr) if whole else ([], "*p")
        g = P.new("gt")
        if P.row and P.row["beside"] == "joins_nothing":
            key = "f$lookd" + "o" * whole + LETTER[kind]
            P.need(key, f"fn {key}(g: *T$Gate, done: *i64, p: {pt})\n" + "".join(f"    {l}\n" for l in ls) + f"    const x: {t} = {e}\n    g.begun = 1\n    f$until(&g.go)\n"
                        + "".join(f"    {l}\n" for l in show(kind, "x")) + "    *done = 1\nend")
            d = P.new("dn")
            P.need("Done", "struct T$Done\n    n: i64\n    m: i64\nend")
            started, left = joins_nothing(P, P.pick("joins", JOINS), K, lambda w, gate, end: f"spawn({w}) {key}({gate}, {end}, {pv})", g, d)
            return [f"mut {g}: *T$Gate = T$Gate.alloc({K})", f"mut {d}: *T$Done = T$Done.alloc({K})"] + started, [f"{g}.go = 1", f"f$until(&{d}.n)"] + left
        C = Carrier(P, lift)
        pre = C.open + [f"mut {g}: *T$Gate = T$Gate.alloc({K})"]
        mark, begun = "o" * whole + LETTER[kind], "    g.begun = 1\n    f$until(&g.go)\n"
        if how == "task_address":
            key, got = "f$" + "late" * late + "look" + mark, "".join(f"    {l}\n" for l in ls) + f"    const x: {t} = {e}\n"
            P.need(key, f"fn {key}(g: *T$Gate, p: {pt})\n" + (begun + got if late else got + begun) + "".join(f"    {l}\n" for l in show(kind, "x")) + "end")
            return pre + [C.start(key, [("*T$Gate", g), (pt, pv)]), f"f$until(&{g}.begun)"], [f"{g}.go = 1"] + C.end(True)
        key, c, r = "f$tell" + mark, P.new("ch"), P.new("r")
        P.need(key, f"fn {key}(g: *T$Gate, out: Channel<{t}>, p: {pt})\n    mut o: Channel<{t}> = out\n" + begun + "".join(f"    {l}\n" for l in ls) + f"    _ = o.send({e})\nend")
        return pre + [f"mut {c}: Channel<{t}> = Channel.new({K}, 1)", C.start(key, [("*T$Gate", g), (f"Channel<{t}>", c), (pt, pv)]), f"f$until(&{g}.begun)"], \
            [f"{g}.go = 1", f"const {r}: Result<{t}> = {c}.recv({K})", f"if {r}.ok"] + ["    " + l for l in show(kind, r + ".value")] + ["end"] + C.end(True)
    if how == "c_held":
        n, sym = {"string": ("held_text", "lcv_read_held_text"), "arena": ("held_arena", "lcv_use_held_arena")}.get(kind, ("held", "lcv_read_held"))
        c_decl(P, n, sym, "() -> i64", "@frees(none)\n")
        return [], [f"println(f$c_{n}())"]
    if how == "direct":
        return [], show(kind, x, kind == "error" and P.pick("error", [False, True]))
    if how == "callee":
        return [], [f"println({reader(P, kind)}({x}))"]
    if how == "callee_chain":
        r = reader(P, kind)
        if P.pick("chain", CHAIN) == "stored":
            S, L, o = slot(P, kind), LETTER[kind], P.new("lo")
            own = P.new("ka") if K is None else None         # (no arena is there to make the other value in)
            zl, z = blank(P, kind, "&" + own if own else K)
            zl = [f"mut {own} = Arena.new(1024)", f"defer {own}.destroy()"] * (own is not None) + zl
            P.need("look" + L, f"fn f$look{L}(o: *{S}) -> i64\n    return {r}(o.at)\nend\n\nfn f$looks{L}(o: *{S}) -> i64\n    return f$look{L}(o)\nend")
            P.need("put" + L, f"fn f$put{L}(o: *{S}, v: {t}) -> i64\n    mut e = Arena.new(64)\n    e.destroy()\n    o.at = v\n    return f$looks{L}(o)\nend")
            return [], zl + [f"mut {o}: {S} = {S} {{ at: {z} }}", f"println(f$put{L}(&{o}, {x}))"]
        P.need(r + "2", f"fn {r}2(x: {t}) -> i64\n    return {r}(x)\nend")
        return [], [f"println({r}2({x}))"]
    if how == "closure":
        run1(P)
        return [], ["println(f$run1(fn(j: i64) -> i64"] + ["    " + l for l in show(kind, x)] + ["    return j", "end))"]
    if how == "fstring":
        if kind == "union":
            opt(P)
            return [], [f'println(f"<{{f$opt({x})}}>")']
        e = shown(kind, x)
        if kind == "map":
            z = P.new("z")
            return [], [f"const {z}: string = {e}", f'println(f"<{{{z}}}>")']
        return [], [f'println(f"<{{{e}}}>")']
    if how == "equal":
        if kind == "union":
            opt(P)
            return [], [f'println("text".eq(f$opt({x})))']
        z = P.new("z")
        return [], [f"const {z}: string = {shown(kind, x)}", f'println({z}.eq("text"))']
    if how == "clone":
        w = "T$Wrap" + LETTER[kind]
        need_kind(P, kind)
        P.need(w, f"@derive(Clone)\nstruct {w}\n    at: {t}\nend")
        y, c = P.new("w"), P.new("c")
        return [], [f"{bind(kind)} {y}: {w} = {w} {{ at: {x} }}", f"{bind(kind)} {c}: {w} = {y}.clone({K})"] + show(kind, c + ".at")
    if how == "iterate":
        i = P.new("i")
        if kind == "deque":
            d = P.new("d")
            return [], [f"mut {d}: {t} = {x}", f"for {i} in 0 .. {d}.length", f'    println({d}.at({i}) ?? "none")', "end"]
        if kind == "map":
            d, v = P.new("d"), P.new("v")
            return [], [f"mut {d}: {t} = {x}", f"const {v}: Vec<string> = {d}.keys({K})", f"for {i} in 0 .. {v}.length", f"    println({v}[{i}])", "end"]
        e = {"string": f"{x}[{i}]", "vec": f"{x}[{i}]", "vec_string": f"{x}[{i}]", "vec_vec": f"{x}[{i}].length", "vec_object": f"{x}[{i}].v"}[kind]
        return [], [f"for {i} in 0 .. {x}.length", f"    println({e})", "end"]
    if how == "moved_on":
        n = slot(P, kind)
        o = P.new("o")
        return [], [f"mut {o}: {n} = {n} {{ at: {x} }}"] + show(kind, o + ".at")
    if how == "part_before":
        if kind == "union":
            opt(P)
        pt, e, pk = part(kind, x)
        z = P.new("z")
        if kind == "error" and P.pick("text", ["field", "arm"]) == "arm":
            return [f'mut {z}: string = "lit"', f"match {x}", "    case Ok(num) =>", "        println(num)", "    case Error(text) =>", f"        {z} = text", "end"], show(pk, z)
        return [f"{bind(pk)} {z}: {pt} = {e}"], show(pk, z)
    if how == "raw_part":
        pt, e, r = raw_part(kind, x)
        z = P.new("z")
        pre = [f"const {z}: {pt} = {e}"]
        if r == "RAWVEC":
            q = P.new("q")
            return pre, [f"const {q}: Vec<i64> = raw({z}[0])", f"println({q}[0])"]
        if r == "RAWOBJ":
            q = P.new("q")
            return pre, [f"const {q}: *T$Node = raw({z}[0])", f"println({q}.v)"]
        return pre, [r % z]
    if how == "raw_part_before":
        # The part is read through the address while the memory is alive, and used after it.
        pt, e, _ = raw_part(kind, x)
        z, q = P.new("z"), P.new("q")
        et, ek = {"string": ("u8", None), "object": ("i64", None), "struct": ("string", "string"), "vec": ("i64", None), "vec_string": ("string", "string"),
                  "vec_vec": ("Vec<i64>", "vec"), "vec_object": ("*T$Node", "object"), "holder": ("i64", None)}.get(kind, ("u8", None))
        return [f"const {z}: {pt} = {e}", f"const {q}: {et} = raw({z}[0])"], show(ek, q) if ek else [f"println({q})"]
    if how == "c":
        if kind == "string":
            c_decl(P, "read_text", "lcv_read_text", "(s: string) -> i64", "@keeps(none)\n")
            return [], [f"println(f$c_read_text({x}))"]
        if kind == "arena":
            c_decl(P, "use", "lcv_use_arena", "(a: *Arena) -> i64", "@writes(none) @keeps(none) @frees(none)\n")
            return [], [f"println(f$c_use({x}))"]
        c_decl(P, "read" + LETTER[kind], "lcv_read", f"(p: {t}) -> i64", "@writes(none) @keeps(none)" + " @frees(none)" * (kind == "holder") + "\n")
        return [], [f"println(f$c_read{LETTER[kind]}({x}))"]
    if how == "send":
        c = P.new("ch")
        r = P.new("r")
        return [], [f"mut {c}: Channel<{t}> = Channel.new({K}, 2)", f"_ = {c}.send({x})", f"const {r}: Result<{t}> = {c}.recv({K})",
                    f"if {r}.ok"] + ["    " + l for l in show(kind, r + ".value")] + ["end"]
    if how == "task":
        was, C = P.carrier, Carrier(P, lift)
        P.carrier = was                       # it is made after the free
        return [], C.open + [C.start(reader(P, kind), [(t, x)])] + C.end(True)
    if how == "task_gated":
        need_kind(P, kind)
        key = "gate" + LETTER[kind]
        P.need(key, f"fn f${key}(gate: Channel<i64>, x: {t})\n    mut own = Arena.new(1024)\n    defer own.destroy()\n    mut c: Channel<i64> = gate\n"
                    "    _ = c.recv(&own)\n" + "".join(f"    {l}\n" for l in show(kind, "x")) + "end")
        C, c = Carrier(P, lift), P.new("ch")
        return C.open + [f"mut {c}: Channel<i64> = Channel.new({K}, 1)", C.start("f$" + key, [("Channel<i64>", c), (t, x)])], [f"_ = {c}.send(1)"] + C.end(True)
    if how == "cleanup":
        need_kind(P, kind)
        C = Carrier(P, lift)
        early = [f"{asked(P, P.pick('asked', asked_forms(P.row)))}({C.X})"] if P.row and P.row["beside"] == "asked_early" else []
        if x_ptr is None:                          # the place has no address: the cleanup holds the value itself
            key = "T$Lastv" + LETTER[kind]
            P.need(key, f"@derive(Destroy)\nstruct {key}\n    at: {t}\nend\n\nfn {key}_destroy(self: *{key})\n" + "".join(f"    {l}\n" for l in show(kind, "self.at")) + "end")
            return C.open + C.reg(key, [("at", t, x)]) + early, C.end()
        key = "T$Last" + LETTER[kind] + ("" if "Slot" in x_ptr[0] else "g" if "T$Gx" in x_ptr[0] else "l")
        ls, e = through("self.from", kind, x_ptr)
        P.need(key, f"@derive(Destroy)\nstruct {key}\n    from: {x_ptr[0]}\nend\n\nfn {key}_destroy(self: *{key})\n"
                    + "".join(f"    {l}\n" for l in ls + show(kind, e)) + "end")
        return C.open + C.reg(key, [("from", *x_ptr)]) + early, C.end()
    raise ValueError(how)


ASKED = ["event_refused", "event_fires", "guard_false", "guard_true", "ensure_error", "ensure_try", "ensure_ok", "equal_differs", "equal_same", "assert_holds", "assert_fails"]


def asked_forms(row):
    """The ways the call is held in a row: an Equal that frees has the effects of every cleanup, and one that is not
    pure text is refused where a map may call it (#1333, helped_forms): a cleanup that reads a channel is not."""
    return [w for w in ASKED if row["kind"] != "channel" or not w.startswith("equal")]


def asked(P, way):
    """A function that is handed an arena, and holds in code the compiler makes a call that resets it. @way says what
    the code is, and whether its condition lets the call run."""
    P.need("rst", "fn f$rst(w: *Arena) -> bool\n    w.reset()\n    return true\nend")
    what, yes = way.split("_")
    f = "f$asked_" + way
    if what in ("event", "guard"):
        P.need("Door", "machine T$Door\n    state Shut\n    state Open terminal\n    on go(w: *Arena): Shut -> Open\n        require f$rst(w)\n    end\nend")
    if what == "event":
        body = ["mut z = Arena.new(64)", "mut d = T$Door { state: T$Door.Shut }"] + ["_ = d.go(&z)"] * (yes == "refused") + ["println(d.go(w).ok)", "z.destroy()"]
    elif what == "guard":
        P.need("Lock", "machine T$Lock\n    state Held\n    state Loose terminal\n    on let: Held -> Loose\nend\n\n"
                       "compose T$Pair(door: T$Door, lock: T$Lock)\n    invariant not (door.Open and lock.Held)\n    on go: door.Shut -> door.Open when lock.Loose\nend")
        body = ["mut d = T$Pair { door: T$Door { state: T$Door.Shut }, lock: T$Lock { state: T$Lock.Held } }"] + ["_ = d.lock.let()"] * (yes == "true") + ["println(d.door.go(w).ok)"]
    elif what == "ensure":
        P.need("odd", 'fn f$odd(ok: bool) -> Result<i64>\n    if not ok return Error(LookupError.NoMatch, "no") end\n    return Ok(1)\nend')
        P.need("ens", 'fn f$ens(w: *Arena, ok: bool) -> Result<i64>\n    ensure f$rst(w)\n    if not ok return Error(LookupError.NoMatch, "no") end\n    return Ok(1)\nend')
        P.need("enst", "fn f$enst(w: *Arena, ok: bool) -> Result<i64>\n    ensure f$rst(w)\n    const v: i64 = f$odd(ok)?\n    return Ok(v)\nend")
        body = [f"println(f$ens{'t' * (yes == 'try')}(w, {'true' if yes == 'ok' else 'false'}).ok)"]
    elif what == "equal":
        P.need("Same", "struct T$Same\n    ar: *Arena\nend\n\nfn T$Same_equal(a: *T$Same, b: *T$Same) -> bool\n    a.ar.reset()\n    return true\nend\n\n"
                       "@derive(Equal)\nstruct T$Sames\n    n: i64\n    i: T$Same\nend")
        body = [f"const {x}: T$Sames = T$Sames {{ n: {n}, i: T$Same {{ ar: w }} }}" for x, n in (("x", 1), ("y", 1 if yes == "same" else 2))] + ["println(T$Sames_equal(&x, &y))"]
    else:
        P.need("Said", "struct T$Said\n    n: i64\n    ar: *Arena\nend\n\nfn T$Said_equal(a: *T$Said, b: *T$Said) -> bool\n    return a.n == b.n\nend\n\n"
                       "fn T$Said_toString(self: *T$Said, arena: *Arena) -> string\n    self.ar.reset()\n    return \"said\"\nend")
        P.need("holds", "fn f$holds(x: T$Said, y: T$Said, a: *Arena) -> Result<void>\n    assertEq(x, y)?\n    return Ok()\nend")
        body = ["mut z = Arena.new(64)", f"println(f$holds(T$Said {{ n: 1, ar: w }}, T$Said {{ n: {1 if yes == 'holds' else 2}, ar: w }}, &z).ok)", "z.destroy()"]
    P.need("asked_" + way, f"fn {f}(w: *Arena)\n" + "".join(f"    {l}\n" for l in body) + "end")
    return f


# How a callee is handed one object under two names: the two members of a holder, by value or by pointer, one level down
# in another holder, of a generic one, or as a Result's payload; with the object in the heap and not a local; a part of
# an object by its address, and the whole; as two parameters, of a heap object that held the value once and was given
# another; as the second part of an object and a pointer moved onto it from the first, by itself or through a member of
# it; or, under one name alone, what the caller put four pointers below the parameter. In the four `made`, what has the
# two names is an object that the callee makes, and stores in the caller's by one of them: by the members of a holder, by
# value or by pointer, or by two parameters, read by the callee's own name for it or, in the last, by the other.
TWO_NAMES = ["by_value", "by_pointer", "in_a_holder", "generic", "in_a_result", "of_the_heap", "a_part", "held_before", "moved_part", "moved_step", "far_below",
             "made_by_value", "made_by_pointer", "made_two", "made_read_back"]
# Where the literal that spreads a holder of the value stands (`make=spread`), and how a pointer is copied as the integers
# it is made of (`keep=as_number`).
SPREAD = ["literal", "twice", "returned", "nested", "heap", "payload"]
WAYS = ["step", "callee", "index", "across", "counted"]
# What the callee does once it has read: it returns, it ends the program, or it puts back what was there.
AFTER = ["returns", "exits", "puts_back"]


def two_names(P, kind, way, x, K, Xf, how_free, first):
    """The lines that hand a callee one object under two names, the value @x and the arena @Xf: it stores @x in the object
    by one name, frees, and reads it by the other, or with @first reads before it frees. (`far_below`: the caller stored
    it.)"""
    L, t, s, o = LETTER[kind], TYPE[kind], P.new("s"), P.new("o")
    S, H, f = slot(P, kind), "T$Names" + L, f"f$names{LETTER[kind]}_{way}"
    # The object holds another value first, so that nothing but the callee's store leads from it to this one.
    out, e = make(P, kind, "direct", K, K)
    other = P.new("z")
    out, e = out + [f"{bind(kind)} {other}: {t} = {e}"], other
    pair = lambda r: P.need(H, f"struct {H}\n    l: *{S}\n    r: *{r}\nend")
    first_of, more = [], ""                     # what the callee does before the store, and what else it is handed
    if way == "held_before":
        out += [f"mut {s}: *{S} = {S}.alloc({K})", f"{s}.at = {x}", f"{s}.at = {e}"]
        sig, args, put, got = f"p: *{S}, q: *{S}", f"{s}, {s}", "p.at", "q.at"
    elif way in ("moved_part", "moved_step"):
        part, one = (S, f"{S} {{ at: {e} }}")
        if way == "moved_step":
            pair(S)
            out += [f"mut {s}: {S} = {one}", f"mut {s}_o: {S} = {one}"]
            part = H
        B = "T$Both" + L + ("p" if way == "moved_step" else "")
        P.need(B, f"struct {B}\n    f: {part}\n    g: {part}\nend")
        if way == "moved_step":
            out += [f"mut {o}_b: {B} = {B} {{ f: {H} {{ l: &{s}_o, r: &{s}_o }}, g: {H} {{ l: &{s}, r: &{s}_o }} }}"]
            sig, args, put, got = f"p: *{H}, q: *{S}", f"&{o}_b.f, &{s}", "m.l.at", "q.at"
        else:
            out += [f"mut {o}_b: {B} = {B} {{ f: {one}, g: {one} }}"]
            sig, args, put, got = f"p: *{S}, q: *{S}", f"&{o}_b.f, &{o}_b.g", "m.at", "q.at"
        first_of, more = [f"const m: *{part} = &raw(p[i])"], "i: i64, "
        args += ", 1"
    elif way == "a_part":
        H = "T$Parts" + L
        P.need(H + "w", f"struct {H}w\n    n: i64\n    of: {S}\nend")
        pair(H + "w")
        out += [f"mut {s}: {H}w = {H}w {{ n: 1, of: {S} {{ at: {e} }} }}", f"mut {o}: {H} = {H} {{ l: &{s}.of, r: &{s} }}"]
        sig, args, put, got = f"p: *{H}", "&" + o, "p.l.at", "p.r.of.at"
    elif way.startswith("made_"):
        U = "T$Upon" + L
        P.need(U, f"struct {U}\n    n: i64\n    of: *{S}\nend")
        out += [f"mut {s}: {S} = {S} {{ at: {e} }}", f"mut {o}: {U} = {U} {{ n: 1, of: &{s} }}"]
        l, q = ("p", "q") if way in ("made_two", "made_read_back") else ("p.l", "p.r")
        first_of, more = [f"mut o: *{S} = {S}.alloc(kk)", f"{l}.of = o"], "kk: *Arena, "
        put, got = ("o.at", f"{q}.of.at") if way == "made_read_back" else (f"{q}.of.at", "o.at")
        if l == "p":
            sig, args = f"p: *{U}, q: *{U}", f"&{o}, &{o}"
        else:
            H = "T$Upons" + L
            P.need(H, f"struct {H}\n    l: *{U}\n    r: *{U}\nend")
            out.append(f"mut {o}_h: {H} = {H} {{ l: &{o}, r: &{o} }}")
            sig, args = f"p: {'*' * (way == 'made_by_pointer')}{H}", "&" * (way == "made_by_pointer") + o + "_h"
        args += f", {K}"
    elif way == "far_below":
        # The last step leads to the place, and each has a value of the same type beside it, with nothing of the arena.
        out, near = out + [f"mut {s}: {S} = {S} {{ at: {x} }}"], e
        to = f"&{s}.at"
        for i in range(3):
            D, d = f"T$Down{L}{i}", P.new("d")
            P.need(D, f"struct {D}\n    n: *{t if i == 0 else f'T$Down{L}{i - 1}'}\n    o: {t}\nend")
            out.append(f"mut {d}: {D} = {D} {{ n: {to}, o: {near} }}")
            to = "&" + d
        sig, args, put, got = f"p: *{D}", to, None, "(*p.n.n.n)"
    else:
        pair(S)
        name = "&" + s
        if way == "of_the_heap":
            name = s
            out += [f"mut {s}: *{S} = {S}.alloc({K})", f"{s}.at = {e}"]
        else:
            out += [f"mut {s}: {S} = {S} {{ at: {e} }}"]
        both = f"{H} {{ l: {name}, r: {name} }}"
        sig, args, put, got = f"p: {'*' * (way == 'by_pointer')}{H}", "&" * (way == "by_pointer") + o, "p.l.at", "p.r.at"
        if way == "in_a_holder":
            P.need(H + "o", f"struct {H}o\n    n: i64\n    of: {H}\nend")
            both, sig, put, got, H = f"{H}o {{ n: 1, of: {both} }}", f"p: {H}o", "p.of.l.at", "p.of.r.at", H + "o"
        elif way == "generic":
            P.need("Gpair", "generic struct T$Gpair<T>\n    l: T\n    r: T\nend")
            H = f"T$Gpair<*{S}>"
            both, sig = f"{H} {{ l: {name}, r: {name} }}", f"p: {H}"
        elif way == "in_a_result":
            both, sig, H = f"Ok({both})", f"p: Result<{H}>", f"Result<{H}>"
            first_of, put, got = [f"const l: *{S} = p.value.l", f"const r: *{S} = p.value.r"], "l.at", "r.at"
        out.append(f"mut {o}: {H} = {both}")
    # (Past the depth names go the read is of the object itself, one step, not of what it leads to.)
    if way == "far_below" and kind == "union":
        opt(P)
    sh, fl = [f"println({integer(kind, got)})"] if way == "far_below" and kind != "channel" else show(kind, got), free_lines(P, how_free, "a")
    # (A test that ends the program is a failed one, which says nothing of what was read.)
    after = P.pick("after", [w for w in AFTER if w != "exits" or P.row["host"] != "case_row"])
    f += "_" + after
    ls = first_of + [f"{put} = v"] * (put is not None) + (sh + fl if first else fl + sh)
    ls += {"returns": [], "exits": ["exit(0)"], "puts_back": [f"{put or '*p.n.n.n'} = z"]}[after]
    if after == "puts_back":
        more, args = more + f"z: {t}, ", f"{args}, {e}"
    P.need(f, f"fn {f}({sig}, {more}{f'v: {t}, ' * (put is not None)}a: *Arena)\n" + "".join(f"    {l}\n" for l in ls) + "end")
    return out + [f"{f}({args}, {f'{x}, ' * (put is not None)}{Xf})"]


# What the callee of `handed_past` stores the value in, which the function that frees gives back: a new object, one that a new
# holder leads to, one inside a Result, or an object that the function that frees made past the free and hands it. (By the
# callee of a callee, in an element, and in one it makes for any type were tried: the compiler that accepts each of these
# refuses every program of those.)
PAST = ["object", "deep", "payload", "handed"]


def handed_past(P, kind):
    """(the type given back, the call that stores `v` in it with the arena `kk`, the lines before it, how the value is taken
    out of @q: (lines, expression)), for the function that frees and its caller."""
    S, L, t, way = slot(P, kind), LETTER[kind], TYPE[kind], P.pick("past", PAST)
    one = f"    mut o: *{S} = {S}.alloc(kk)\n    o.at = v\n"
    f, T, take = f"f$past{L}_{way}", "*" + S, lambda q: ([], q + ".at")
    if way == "object":
        P.need(f, f"fn {f}(kk: *Arena, v: {t}) -> {T}\n{one}    return o\nend")
    elif way == "deep":
        H = "T$Past" + L
        P.need(H, f"struct {H}\n    n: i64\n    of: *{S}\nend")
        T, take = "*" + H, lambda q: ([], q + ".of.at")
        P.need(f, f"fn {f}(kk: *Arena, v: {t}) -> {T}\n{one}    mut h: *{H} = {H}.alloc(kk)\n    h.of = o\n    return h\nend")
    elif way == "payload":
        T, take = f"Result<*{S}>", lambda q: ([f"if not {q}.ok", "    exit(3)", "end"], q + ".value.at")
        P.need(f, f"fn {f}(kk: *Arena, v: {t}) -> {T}\n{one}    return Ok(o)\nend")
    else:
        P.need(f, f"fn {f}(o: *{S}, v: {t}) -> i64\n    o.at = v\n    return 1\nend")
        return T, "o", [f"mut o: *{S} = {S}.alloc(kk)", f"println({f}(o, v))"], take
    return T, f"{f}(kk, v)", [], take


# What the callee of `moved_beside` does with the arena it reaches, and where its pointer starts: at the neighbour, or at
# one made from the value.
USES = ["object", "text", "callee", "vec"]
BESIDE = ["neighbour", "from_the_value"]
MOVES = ["added", "indexed", "summed"]


def moved_beside(P, x, B, step, Xf, how_free, first):
    """The lines that hand a callee the arena @Xf to end and a pointer to the arena beside the value's, which is @step
    members on from it: the callee ends the one and moves the pointer onto the other by a number it is handed, and uses
    it. By a cleanup, what it is handed is another arena, whose cleanup ends @Xf (#1628)."""
    use, start = P.pick("uses", USES), P.pick("beside", BESIDE)
    how = P.pick("moves", MOVES)
    f = f"f$beside_{use}_{how}{'_' + how_free if how_free != 'cleanup' else ''}{'_first' if first else ''}"
    need_kind(P, "object")
    on = ["    n.on = true"] * P.flag
    if use == "callee":
        P.need("usea", "fn f$usea(q: *Arena) -> i64\n" + "\n".join(["    mut n: *T$Node = T$Node.alloc(q)", "    n.v = 4"] + on + ["    return n.v", "end"]))
    q = {"added": ["const q: *Arena = p + i"], "indexed": ["const q: *Arena = &raw(p[i])"], "summed": ["mut q: *Arena = p", "q = q + (i + i - i)"]}[how]
    used = {"object": ["mut n: *T$Node = T$Node.alloc(q)", "n.v = 4", "println(n.v)"], "text": ['println("te".concat(q, "xt").length)'],
            "callee": ["println(f$usea(q))"], "vec": ["mut v: Vec<i64> = Vec.new(q, 2)", "v.push(7)", "println(v[0])"]}[use]
    out, w, more = [], Xf, []
    fl = ["w.destroy()"] if how_free == "destroy" else free_lines(P, how_free, "w") if how_free != "cleanup" else ["w.reset()"]
    if how_free == "cleanup":
        P.need("De", "@derive(Destroy)\nstruct T$De\n    ar: *Arena\nend\n\nfn T$De_destroy(self: *T$De)\n    self.ar.destroy()\nend")
        a, m = P.new("wd"), P.new("m")
        out, w, more = [f"mut {a} = Arena.new(1024)", f"mut {m}: *T$De = T$De.allocTracked(&{a})", f"{m}.ar = {Xf}"], "&" + a, [a + ".destroy()"]
    P.need(f, f"fn {f}(w: *Arena, p: *Arena, i: i64)\n" + "".join(f"    {l}\n" for l in (q + used + fl if first else fl + q + used)) + "end")
    p = B
    if start == "from_the_value":
        p = P.new("nx")
        out.append(f"const {p}: *Arena = {x} {'-' if step > 0 else '+'} 1")
    return out + [f"{f}({w}, {p}, {step})"] + more


# How the arena is freed that a turn of `late_name` knew one turn ago: through a local, one set two turns ago, a member of a
# holder, or one that a callee sets.
LATE = ["name", "two_turns", "holder", "by_callee"]
# How the callee of `kept_on` keeps its operand: in an object it registers and then makes another, with the free before the
# call or after it; where it registers on one path; where it makes the other first; where what it hands back goes by a second
# name; where it registers on an arena of its own that each turn frees after the call; or in a call on one path.
KEEPS = ["before", "after", "on_a_path", "made_first", "second_name", "on_another", "call_on_a_path"]
# What the callee of `between_frees` stores the value in: the object that the function made; the same, with its free on one path;
# an object it makes itself, in a holder that the function made and the cleanup reads through. Or the function stores it in the
# object itself, past a free of the arena that is on a path not taken, and the callee frees alone (#1784).
BETWEEN = ["object", "on_a_path", "in_a_holder", "past_one_not_taken"]
# What of std's hands the program's own code an address in its frame: a map's or a set's insert, look-up or removal, to the
# key's hash or to its equality, as the one looked for, the program's own or, through a derived one, a
# member's. (The key held is handed over where it is, in the table, which ends with the map's arena. Nothing else does: a closure is handed copies, and is refused a pointer it would keep (L001-C); a copy calls no
# clone that a program wrote, E_NO_COPY.)
STD_CALLS = ["insert", "set", "get", "has", "remove", "ref", "equal", "set_insert", "set_contains", "set_remove", "derived"]
# How the place of `unwritten` comes to be where another object was: one of the same type made there and the arena reset, by
# a callee that made it, as the second of two, by the allocation that may be refused, or in a turn of a loop that
# resets the arena; and, in the last, stored before it is read. What the program says of the word it finds there is what
# tells memory that is cleared as it is handed out from memory that is not (tools/lc_model_convergence.py).
UNWRITTEN = ["reset", "callee", "element", "tried", "turn", "stored"]
UNSET, OLD = "unwritten: null", "unwritten: an old word"
# What a cleanup that a callee's own free runs does to what the callee reads after: it stores one of its caller's holders
# in another, both locals or both in an arena; it moves an object that the callee made to where the callee looks for it
# next; it registers another that does the first, on an arena that the callee frees later, or on the one being freed,
# or for a callee that only reads; or it takes away the one that made two names of the callee's one; or it stores one of
# the holders in another once the callee has put its object in the one, where in `locals` that is done after the free.
REWIRED = ["locals", "heap", "own_moved", "registers", "registers_there", "registers_read", "removes", "made_before"]


def rewired(P, kind, x, K, put):
    """The lines that hand a callee the value @x, two holders and an arena whose cleanup changes where the holders lead: the
    callee frees that arena, stores the value through one name of an object it made and hands back what another
    name of it holds, which goes to the place (#1711)."""
    L, t, S, way = LETTER[kind], TYPE[kind], slot(P, kind), P.pick("rewired", REWIRED)
    H, Q, f = "T$Ways" + L, "T$Via" + L, f"f$rewired{LETTER[kind]}_{way}"
    P.need(Q, f"struct {Q}\n    s: *{S}\nend")
    P.need(H, f"struct {H}\n    p: *{S}\n    q: *{Q}\n    h: *{H}\nend")
    zl, z = blank(P, kind, K)
    a, b, h, y, v = (P.new(n) for n in ("ra", "rb", "rh", "ry", "rx"))
    lit = lambda p="null", h="null", q="null": f"{H} {{ p: {p}, q: {q}, h: {h} }}"
    out = zl + [f"mut {n}: *{S} = {S}.alloc({K})" for n in (a, b)] + [f"{a}.at = {z}", f"{b}.at = {x if way == 'registers_read' else z}"]
    if way == "heap":
        out += [l for n in (y, v) for l in (f"mut {n}_q: *{Q} = {Q}.alloc({K})", f"mut {n}: *{H} = {H}.alloc({K})", f"{n}.q = {n}_q")]
        X, Y, cut = v, y, [f"{y}.q.s = null", f"{v}.q = null", f"{y}.q = null"]
    elif way == "own_moved":
        out += [f"mut {y}: {H} = {lit()}", f"mut {v}: {H} = {lit()}"]
        X, Y, cut = "&" + v, "&" + y, [f"{y}.p = null", f"{v}.p = null"]
    else:
        out += [f"mut {h}: {H} = {lit(a)}", f"mut {y}: {H} = {lit(b)}", f"mut {v}: {H} = {lit(h='&' + (y if way == 'removes' else h))}"]
        X, Y, cut = "&" + v, "&" + y, [f"{y}.p = null", f"{h}.p = null", f"{v}.h = null"]
    does = {"heap": "self.to.q = self.tb.q", "own_moved": "self.to.p = self.tb.p", "removes": "self.to.h = null"}.get(way, "self.to.h = self.tb")
    R = "T$Rw" + L
    P.need(R, f"@derive(Destroy)\nstruct {R}\n    to: *{H}\n    tb: *{H}\nend\n\nfn {R}_destroy(self: *{R})\n    {does}\nend")
    was, C = P.carrier, Carrier(P, P.lift)
    P.carrier = was
    out += C.open
    later = C.X
    if way.startswith("registers"):
        G, w = R + "g", P.new("rw")
        P.need(G, f"@derive(Destroy)\nstruct {G}\n    to: *{H}\n    tb: *{H}\n    on: *Arena\nend\n\n"
                  f"fn {G}_destroy(self: *{G})\n    mut m: *{R} = {R}.allocTracked(self.on)\n    m.to = self.to\n    m.tb = self.tb\nend")
        if way != "registers_there":
            out += [f"mut {w} = Arena.new(1024)"]
            later, cut = "&" + w, cut + [w + ".destroy()"]
        out += C.reg(G, [("to", "*" + H, X), ("tb", "*" + H, Y), ("on", "*Arena", later)])
    else:
        out += C.reg(R, [("to", "*" + H, X), ("tb", "*" + H, Y)])
    free = ["w.reset()"] + ["late.reset()"] * way.startswith("registers")
    made = [f"mut e: *{S} = {S}.alloc(k)", "e.at = z"]
    by_h = "if x.h != null and x.h.p != null x.h.p.at = "
    ls = {"heap": free + made + ["y.q.s = e", "if x.q.s != null x.q.s.at = v end"],
          "own_moved": made + ["y.p = e"] + free + ["if x.p != null x.p.at = v end"],
          "made_before": made + ["y.p = e"] + free + [by_h + "v end"],
          "registers_read": free + ["if x.h != null and x.h.p != null return x.h.p.at end"],
          "removes": free + made + ["y.p = e", "y.p.at = v", by_h + "z end"]}.get(way) or free + made + ["y.p = e", by_h + "v end"]
    P.need(f, f"fn {f}(x: *{H}, y: *{H}, w: *Arena, late: *Arena, k: *Arena, v: {t}, z: {t}) -> {t}\n" + "".join(f"    {l}\n" for l in ls)
              + f"    return {'z' if way == 'registers_read' else 'e.at'}\nend")
    return out + put(f"{f}({X}, {Y}, {C.X}, {later}, {K}, {x}, {z})") + cut + C.end()


def std_calls(P, kind, V, lit, H, to, K, B, keep, leaves):
    """The lines that have a body of std's hand a key's hash, or its equality, the address of the key in its frame, and that
    code keep the address of the @V in it (#1726), in what @to names: a place, or what holds the value (@H)."""
    T, way, Y = TYPE[kind] if H is None else H.type, P.pick("std_calls", STD_CALLS), "T$Key"
    v, who = P.new("km"), "b" if way == "equal" else "self"
    kept = [f"const p: *{T} = {who}.to", f"const k: *Arena = {who}.k", "if p != null"] + indent(keep(f"{who}.n", "k", leaves("k"))) + ["end"]
    body = lambda ls, last: "".join(f"    {l}\n" for l in ls + [last]) + "end"
    P.need(Y, f"struct {Y}\n    n: {V}\n    to: *{T}\n    k: *Arena\nend\n\n"
              f"fn {Y}_hash(self: *{Y}) -> u64\n{body(kept * (who == 'self'), 'return 1')}\n\nfn {Y}_equal(a: *{Y}, b: *{Y}) -> bool\n{body(kept * (who != 'self'), 'return true')}")
    plain, one = (f"{Y} {{ n: {lit(B)}, to: {p}, k: {K} }}" for p in ("null", "&" + to))
    if way == "derived":
        P.need("Keys", f"@derive(Hash, Equal)\nstruct T$Keys\n    n: i64\n    of: {Y}\nend")
        Y, one = "T$Keys", f"T$Keys {{ n: 1, of: {one} }}"
    # The key that keeps is the one inserted, or the one another call is handed past an insert of a plain one.
    first = one if way in ("insert", "derived", "set_insert") else plain
    if way.startswith("set_"):
        return [f"mut {v}: HashSet<{Y}> = HashSet.new({K}, 8)", f"_ = {v}.insert({first})"] + \
            {"set_insert": [], "set_contains": [f"println({v}.contains({one}))"], "set_remove": [f"_ = {v}.remove({one})"]}[way]
    return [f"mut {v}: HashMap<{Y}, i64> = HashMap.new({K}, 8)", f"_ = {v}.insert({first}, 1)"] + \
        {"set": [f"_ = {v}.set({one}, 2)"], "has": [f"println({v}.has({one}))"], "remove": [f"_ = {v}.remove({one})"], "ref": [f"println({v}.ref({one}).ok)"],
         "get": [f"println({v}.get({one}) ?? 0)"], "equal": [f"println({v}.get({one}) ?? 0)"]}.get(way, [])


def blank(P, kind, K):
    """(lines, expression) of a value of @kind that has nothing to do with the sentence's: null, where a null is one."""
    if kind in POINTERS | {"raw", "arena"}:
        return [], "null"
    ls, e = make(P, kind, "direct", K, K)
    z = P.new("cz")
    return ls + [f"{bind(kind)} {z}: {TYPE[kind]} = {e}"], z


# What the value is held in inside what holds it, the innermost first, and whether it is taken out of both past the free or
# before it, back into the place.
WITHIN = [(), ("in_member",), ("member_address",), ("member_address", "in_member"), ("in_union",), ("in_result",), ("by_callee",)]
TAKEN = ["after", "before"]


# Where the callee of `by_callee` makes the object it stores the value in: in the arena it is handed; or in one of its own, which
# it never frees, makes again past a destroy, writes another over, or makes in an object that holds it (#1769); or in one of its
# own too, by a callee of its own that stores the object in one it is handed.
BOXED = ["handed", "left", "made_again", "written_over", "of_an_object", "stored"]


class Held:
    """What holds a value of @kind while the free runs (HELD): @how, and in it, by the form, one thing more. `type` is its
    type; wrap(e, k, z) is (lines, expression) of one that holds @e, made in the arena @k; empty(k, z) one that holds
    nothing; and unwrap(w, z) (lines, expression) what the one in the binding @w holds, or @z."""

    def __init__(self, P, kind, how):
        self.P, self.steps, t = P, [], TYPE[kind]
        within = P.pick("within", WITHIN[:1] if how == "as_void" else WITHIN)
        for n, step in enumerate([*within, how]):
            self.steps.append((step, t, LETTER[kind] + str(n)))
            t = self.declare(*self.steps[-1])
        self.type, self.late = t, P.pick("taken", TAKEN[:1] if how == "as_void" else TAKEN) == "after"

    def declare(self, how, t, n):
        """The declarations of the step @how over the type @t: the type of what holds it."""
        need = self.P.need
        if how == "in_member":
            need("Mem" + n, f"struct T$Mem{n}\n    n: i64\n    at: {t}\n    m: i64\nend")
            return "T$Mem" + n
        if how == "member_address":
            need("Two" + n, f"struct T$Two{n}\n    p: {t}\n    q: {t}\nend")
            return "*" + t
        if how == "in_union":
            # (One variant's name ends as the other's is.)
            need("Un" + n, f"union T$Un{n}\n    B(i64)\n    A_B({t})\n    None\nend")
            return "T$Un" + n
        if how == "in_result":
            need("okr" + n, f"fn f$okr{n}(v: {t}) -> Result<{t}>\n    return Ok(v)\nend")
            return f"Result<{t}>"
        if how == "as_void":
            need("Obj" + n, f"struct T$Obj{n}\n    at: {t}\nend")
            need("Any", "struct T$Any\n    v: ptr\nend")
            c_decl(self.P, "at" + n, "lcv_at", f"(p: ptr) -> {t}", "@writes(none) @keeps(none) @frees(none)\n")
            return "T$Any"
        if how == "in_container":
            return {"vec": f"Vec<{t}>", "map": f"HashMap<i64, {t}>", "deque": f"Deque<{t}>"}[self.P.pick("container", ["vec", "map", "deque"])]
        if how == "by_callee":
            way, lines = self.P.pick("boxed", BOXED), {"handed": ([], "k", []), "left": (["mut own = Arena.new(64)"], "&own", []),
                "made_again": (["mut own = Arena.new(64)", "own.destroy()", "own = Arena.new(64)"], "&own", []),
                "written_over": (["mut own = Arena.new(64)"], "&own", ["own = Arena.new(64)", "own.destroy()"]),
                "of_an_object": ([f"mut h: *T$Holds{n} = T$Holds{n}.alloc(k)", "h.a = Arena.new(64)"], "&h.a", [])}
            before, X, after = lines["left" if way == "stored" else way]
            if way == "of_an_object":
                need("Holds" + n, f"struct T$Holds{n}\n    n: i64\n    a: Arena\nend")
            need("Box" + n, f"struct T$Box{n}\n    at: {t}\nend")
            if way == "stored":
                need("Into" + n, f"struct T$Into{n}\n    of: *T$Box{n}\nend\n\nfn f$into{n}(o: *T$Into{n}, v: {t})\n    mut own = Arena.new(64)\n    o.of = T$Box{n}.alloc(&own)\n    o.of.at = v\nend")
                body = [f"mut o: *T$Into{n} = T$Into{n}.alloc(k)", f"f$into{n}(o, v)", "return o.of"]
            else:
                body = before + [f"mut b: *T$Box{n} = T$Box{n}.alloc({X})", "b.at = v"] + after + ["return b"]
            need("box" + n, f"fn f$box{n}(k: *Arena, v: {t}) -> *T$Box{n}\n" + "".join(f"    {l}\n" for l in body) + "end")
            return "*T$Box" + n
        need("Link" + n, f"struct T$Link{n}\n    at: {t}\n    nx: *T$Link{n}\nend\n\n"
                         f"fn f$link{n}(k: *Arena, v: {t}, z: {t}, n: i64) -> *T$Link{n}\n    mut l: *T$Link{n} = T$Link{n}.alloc(k)\n    l.at = v\n    if n > 0\n        l.at = z\n        l.nx = f$link{n}(k, v, z, n - 1)\n    end\n    return l\nend\n\n"
                         f"fn f$last{n}(l: *T$Link{n}) -> {t}\n    if l.nx != null return f$last{n}(l.nx) end\n    return l.at\nend")
        return "*T$Link" + n

    def nothing(self, k, z, upto):
        """An empty one of the first @upto steps."""
        if upto == 0:
            return z
        how, _, n = self.steps[upto - 1]
        if how in ("member_address", "by_callee", "by_recursion"):
            return "null"
        return {"in_member": lambda: f"T$Mem{n} {{ n: 0, at: {self.nothing(k, z, upto - 1)}, m: 0 }}", "in_union": lambda: f"T$Un{n}.None", "in_result": lambda: 'Error(LookupError.NoMatch, "none")',
                "as_void": lambda: "T$Any { v: null }", "in_container": lambda: {"Vec": "Vec.new(%s, 2)", "Has": "HashMap.new(%s, 4)", "Deq": "Deque.new(%s, 2)"}[self.type[:3]] % k}[how]()

    def empty(self, k, z):
        return self.nothing(k, z, len(self.steps))

    def wrap(self, e, k, z):
        P, out = self.P, []
        for i, (how, t, n) in enumerate(self.steps):
            v = P.new("hw")
            zero = self.nothing(k, z, i)
            if how == "in_member":
                e = f"T$Mem{n} {{ n: 1, at: {e}, m: 2 }}"
            elif how == "member_address":
                # Its own member's address, or that of the one before it, which is moved on by one where it is read.
                out += [f"mut {v}: *T$Two{n} = T$Two{n}.alloc({k})", f"{v}.p = {zero}", f"{v}.q = {e}"]
                e = f"&{v}.{'q' if P.pick('part', ['itself', 'before']) == 'itself' else 'p'}"
            elif how == "in_union":
                e = f"T$Un{n}.A_B({e})"
            elif how == "in_result":
                e = f"f$okr{n}({e})"
            elif how == "as_void":
                out += [f"mut {v}: *T$Obj{n} = T$Obj{n}.alloc({k})", f"{v}.at = {e}"]
                e = f"T$Any {{ v: {v} }}"
            elif how == "in_container":
                out += [f"mut {v}: {self.type} = {self.nothing(k, z, i + 1)}", {"Vec": f"{v}.push({e})", "Has": f"_ = {v}.insert(1, {e})", "Deq": f"_ = {v}.pushBack({e})"}[self.type[:3]]]
                e = v
            elif how == "by_callee":
                e = f"f$box{n}({k}, {e})"
            else:
                e = f"f$link{n}({k}, {e}, {zero}, 2)"
        return out, e

    def unwrap(self, w, z):
        P, out, e = self.P, [], w
        for i, (how, t, n) in reversed(list(enumerate(self.steps))):
            v = P.new("hu")
            if how in ("in_member", "by_callee"):
                e = f"{e}.at"
            elif how == "member_address":
                if not re.fullmatch(r"[\w.]+", e):
                    out.append(f"const {v}: *{t} = {e}")
                    e = v
                e = f"(*{e})" if P.pick("part", ["itself", "before"]) == "itself" else f"raw({e}[1])"
            elif how == "in_union":
                none = self.nothing("&k", z, i)
                out += [f"mut {v}: {t} = {none}", f"match {e}", f"    case T$Un{n}.A_B(u) => {v} = u", f"    case T$Un{n}.B(u) => println(u)", f"    case T$Un{n}.None => println(0)", "end"]
                e = v
            elif how == "in_result":
                if not re.fullmatch(r"\w+", e):
                    out.append(f"{'mut' if t == '*Arena' else 'const'} {v}: Result<{t}> = {e}")
                    e = v
                out += [f"if not {e}.ok", "    exit(3)", "end"]
                e = f"{e}.value"
            elif how == "as_void":
                e = f"f$c_at{n}({e}.v)"
            elif how == "in_container":
                r = P.new("hr")
                if self.type[:3] == "Vec":
                    e = f"{e}[0]"
                else:
                    out += [f"{'mut' if t == '*Arena' else 'const'} {r}: Result<{t}> = {e}.{'get(1)' if self.type[:3] == 'Has' else 'front()'}", f"if not {r}.ok", "    exit(3)", "end"]
                    e = f"{r}.value"
            else:
                e = f"f$last{n}({e})"
        return out, e


SHOWN = ["toString", "fstring", "generic_to_str", "generic_fstring"]


def show_call(P, t, x, K):
    """The text of @x, of type @t, asked of a function whose f-string shows it, or of a generic that does."""
    return f"{said(P, P.pick('shown', SHOWN), t)}({x}, {K})"


def derived_call(P, trait, kind, w, o, q, K, x, more=""):
    """The lines that call the derived helper of @trait on @o, a @w that holds the value @x, of @kind."""
    if trait == "Equal":
        return [f"{bind(kind)} {q}: {w} = {w} {{ {more}at: {x} }}", f"println({w}_equal(&{o}, &{q}))"]
    if trait == "Clone":
        return [f"{bind(kind)} {q}: {w} = {w}_clone(&{o}, {K})"]
    if trait == "Show" and P.pick("shown", SHOWN) != "toString":
        return [f"println({show_call(P, w, o, K)})"]
    return [f"println({w}_toString(&{o}, {K}))" if trait == "Show" else f"println({w}_hash(&{o}) > 0)"]


def opt(P):
    need_kind(P, "union")
    P.need("opt", 'fn f$opt(x: T$Opt) -> string\n    match x\n        case T$Opt.Some(z) => return z\n        case T$Opt.None => return "none"\n    end\nend')


# ── The scenario: one row of AXES as a program ──────────────────────────────
def indent(ls, by=1):
    return ["    " * by + l for l in ls]


# How many functions call each other in turn around the free (`around=mutual`): a checker that goes over a group until its
# summaries stand still meets the free one member later in each round.
GROUP = [2, 3, 5, 8, 13, 16]


class Names:
    """The ways one arena is named: the lines that set the name up, and the `*Arena` expression."""

    def __init__(self, P, A, B, K, step=None):
        """@step: where the arena @A is from @B in the value that holds both, in members (+1 the next one), or None
        where they are not members of one value."""
        self.P, self.A, self.B, self.K, self.step = P, A, B, K, step
        self.lines, self.made, self.twin = [], {}, None

    def hold(self):
        hold(self.P)

    def nth(self, vec, i):
        """One of the two elements of @vec: where a callee left the arena in its object, at an index known at run time alone, for
        at a constant one the arena is known to be that one, and joined with no other."""
        return f"{vec}[{vec}.length - {2 - i}]" if self.P.at_run_time else f"{vec}[{i}]"

    def get(self, how):
        if how in self.made:
            return self.made[how]
        P, A, B, K = self.P, self.A, self.B, self.K
        if how == "direct":
            e = A
        elif how == "alias":
            n = P.new("pa")
            self.lines += [f"mut {n}: *Arena = {A}"]
            e = n
        elif how == "holder":
            self.hold()
            n = P.new("hd")
            self.lines += [f"mut {n}: *T$Hold = T$Hold.alloc({K})", f"{n}.ar = {A}"]
            e = f"{n}.ar"
        elif how == "holder_value":
            self.hold()
            n = P.new("hv")
            self.lines += [f"mut {n}: T$Hold = T$Hold {{ ar: {A} }}"]
            e = f"{n}.ar"
        elif how == "holder_element":
            self.hold()
            n, x, y = P.new("hs"), P.new("hx"), P.new("hy")
            self.lines += [f"mut {x}: *T$Hold = T$Hold.alloc({K})", f"{x}.ar = {B}", f"mut {y}: *T$Hold = T$Hold.alloc({K})", f"{y}.ar = {A}",
                           f"mut {n}: Vec<*T$Hold> = Vec.new({K}, 2)", f"{n}.push({x})", f"{n}.push({y})"]
            e, self.twin = f"{self.nth(n, 1)}.ar", f"{self.nth(n, 0)}.ar"
        elif how == "arena_element":
            n = P.new("as")
            self.lines += [f"mut {n}: Vec<*Arena> = Vec.new({K}, 2)", f"{n}.push({B})", f"{n}.push({A})"]
            e, self.twin = self.nth(n, 1), self.nth(n, 0)
        elif how == "set_by_alias":
            self.hold()
            n, g = P.new("ha"), P.new("g")
            self.lines += [f"mut {n}: T$Hold = T$Hold {{ ar: null }}", f"const {g}: *T$Hold = &{n}", f"{g}.ar = {A}"]
            e = f"{n}.ar"
        elif how == "picked":
            self.hold()
            P.need("pick", "fn f$pick(h: *T$Hold) -> *Arena\n    return h.ar\nend")
            n = P.new("hp")
            self.lines += [f"mut {n}: *T$Hold = T$Hold.alloc({K})", f"{n}.ar = {A}"]
            e = f"f$pick({n})"
        elif how == "offset":
            # A pointer to the other member, moved by one member onto this one (#1435).
            if self.step is None:
                raise ValueError("the offset name of an arena that is not a member beside the other")
            k, n = self.step, P.new("pp")
            sign = "+" if k > 0 else "-"
            self.lines += [f"const {n}: *Arena = {B}"]
            way = P.pick("moved", ["step", "index", "local", "holder", "callee"])
            if way == "step":
                e = f"({n} {sign} 1)"
            elif way == "index":
                e = f"(&raw({n}[{k}]))"
            elif way == "local":
                q = P.new("pq")
                self.lines += [f"mut {q}: *Arena = {n}", f"{q} = {q} {sign} 1"]
                e = q
            elif way == "holder":
                self.hold()
                h = P.new("ph")
                self.lines += [f"mut {h}: T$Hold = T$Hold {{ ar: null }}", f"{h}.ar = {n} {sign} 1"]
                e = f"{h}.ar"
            else:
                f = "up" if k > 0 else "down"
                P.need("moved" + f, f"fn f$moved{f}(p: *Arena) -> *Arena\n    return p {sign} 1\nend")
                e = f"f$moved{f}({n})"
        else:
            n = P.new("pe")
            self.lines += [f"mut {n}: *Arena = {B}", "if g1", f"    {n} = {A}", "end"]
            e = n
        self.made[how] = e
        return e


def wiper(P):
    P.need("Fr", "@derive(Destroy)\nstruct T$Fr\n    ar: *Arena\nend\n\nfn T$Fr_destroy(self: *T$Fr)\n    self.ar.reset()\nend")


def holder_ref(X):
    """The holder that the arena named @X is named through, as a pointer."""
    return ("&" if re.match(r"h[va]_", X) else "") + X[:-3]


def free_lines(P, how, X, lift=False):
    """The statements that free the arena @X names; with @lift the caller makes the arena a cleanup is registered on."""
    if how == "reset":
        return [method(X, "reset()")]
    if how == "destroy":
        return [method(X, "destroy()")]
    if how == "moved":
        P.need("eat", "fn f$eat(x: Arena)\n    mut y: Arena = x\n    y.destroy()\nend")
        return [f"f$eat({X[1:]})"]
    if how == "renewed":
        return [method(X, "destroy()"), (X[1:] if X[0] == "&" else "*" + X) + " = Arena.new(1024)"]
    if how in ("callee", "callee_chain"):
        P.need("wipe", "fn f$wipe(a: *Arena)\n    a.reset()\nend")
        if how == "callee":
            return [f"f$wipe({X})"]
        P.need("wipe2", "fn f$wipe2(a: *Arena)\n    f$wipe(a)\nend")
        return [f"f$wipe2({X})"]
    if how == "callee_holder":
        P.need("wipeh", "fn f$wipeh(h: *T$Hold)\n    h.ar.reset()\nend")
        return [f"f$wipeh({holder_ref(X)})"]
    if how == "own_cleanup":
        wiper(P)
        P.need("ownw", "fn f$ownw(a: *Arena)\n    mut w = Arena.new(64)\n    defer w.destroy()\n    mut m: *T$Fr = T$Fr.allocTracked(&w)\n    m.ar = a\nend")
        return [f"f$ownw({X})"]
    if how == "helper":
        return [f"{helped(P, P.pick('helped', helped_forms(P.row)))}({X})"]
    if how == "generic_callee":
        P.need("wipeg", "generic fn f$wipeg<T>(v: T, a: *Arena)\n    a.reset()\nend")
        return [f"f$wipeg<i64>(1, {X})"]
    if how == "cleanup_registers":
        # The cleanup of one arena registers on a second the one that frees: at the second's end.
        wiper(P)
        P.need("Late", "@derive(Destroy)\nstruct T$Late\n    on: *Arena\n    ar: *Arena\nend\n\n"
                       "fn T$Late_destroy(self: *T$Late)\n    mut m: *T$Fr = T$Fr.allocTracked(self.on)\n    m.ar = self.ar\nend")
        C, w = Carrier(P, lift), P.new("wn")
        return [f"mut {w} = Arena.new(1024)"] + C.open + C.reg("T$Late", [("on", "*Arena", "&" + w), ("ar", "*Arena", X)]) + C.end() + [w + ".destroy()"]
    if how == "defer":
        P.need("wiped", "fn f$wiped(a: *Arena) -> i64\n    defer a.reset()\n    return 1\nend")
        return [f"println(f$wiped({X}))"]
    if how == "try_exit":
        P.need("bad", 'fn f$bad(n: i64) -> Result<i64>\n    if n > 0 return Error(LookupError.NoMatch, "no") end\n    return Ok(n)\nend')
        P.need("wipeq", "fn f$wipeq(a: *Arena, n: i64) -> Result<i64>\n    defer a.reset()\n    const m: i64 = f$bad(n)?\n    return Ok(m)\nend")
        return [f"_ = f$wipeq({X}, 1)"]
    if how == "early_return":
        P.need("wipee", "fn f$wipee(a: *Arena, n: i64) -> i64\n    if n > 0\n        a.reset()\n        return 0\n    end\n    return n\nend")
        return [f"println(f$wipee({X}, 1))"]
    if how == "cleanup":
        wiper(P)
        C = Carrier(P, lift)
        return C.open + C.reg("T$Fr", [("ar", "*Arena", X)]) + C.end()
    if how == "callee_destroys":
        P.need("over", "fn f$over(a: *Arena)\n    a.destroy()\nend")
        return [f"f$over({X})"]
    if how == "c":
        c_reset(P)
        return [f"println(f$c_reset({X}))"]
    if how == "closure_param":
        P.need("lend", "fn f$lend(a: *Arena, body: fn(*Arena) -> i64) -> i64\n    return body(a)\nend")
        return [f"println(f$lend({X}, fn(z: *Arena) -> i64", "    z.reset()", "    return 1", "end))"]
    raise ValueError(how)


# What the function's own use of the value is (`word=own`): its own store, that of the pointer handed back by a callee that
# keeps it too, or one by a callee it hands the value to.
OWN = ["stored", "handed_back", "handed_on"]
# Which free has no word (`word=one_plain`): the one that frees the value, or another of its arena that frees nothing of it.
PLAINLY = ["the_free", "another"]
# Whose frees have the word (`word=on_other`): another arena's, or those of an arena of the same name in the block around.
ON = ["another", "the_name_around"]
# Where the value is read from the caller's memory: in the caller, or in the function past the free.
READER = ["caller", "here"]
ANSWERED = "the word's"                            # the truth of a program whose failure its author answers for
FIRST = "<what the word needs first>"               # the line that stands for it until the function is whole
FREE_RE = r"(?m)^(\s*(?:defer )?)(%s)\.(reset|destroy)\(\)$"
KEPT_RE = re.compile(r"(?m)^(    mut kept: \*Arena = )a$")
BACK_RE = re.compile(r"(?m)^(    const back: \*\w+ = )s\.([nm])$")          # ... and what a callee that keeps it (Words) hands back too


def plain(text):
    """The program @text with every free in it written plain. It does what @text does, and no word answers for it."""
    return re.sub(r"(?m)^(\s*(?:defer )?)unkept\((.*)\)$", r"\1\2", text)


def word_of(text):
    """What of a program with the word says whose a failure of it is, or None in one without: its frees, with the word and
    without, and how many callees keep what it answers for."""
    return (sorted(l.strip() for l in text.split("\n") if re.search(r"\.(?:reset|destroy)\(\)\)?$", l)), len(KEPT_RE.findall(text))) if "unkept(" in text else None


class Lasting:
    """The program @P with what the word answers for made to last: each callee that makes something in an arena every written
    free of which has the word, and keeps it in memory its caller's caller owns, makes it in an arena that nothing frees. All
    else is the same, a line for a line; what a callee keeps and hands back is two objects, for the word is about the one kept.
    So where @P reads freed memory and this does not, what a callee kept is what failed, and the failure is the word's; where
    this does too, something else is read after its free."""

    def __init__(self, P):
        self.P, self.cases, self.row = P, P.cases, P.row

    def text(self, prefix=""):
        f, t = (prefix + "_", prefix.upper()) if prefix else ("", "")
        return BACK_RE.sub(lambda m: m.group(1) + f + ("mk(a)" if m.group(2) == "n" else "build(a, k)"), KEPT_RE.sub(rf"\g<1>{f}lasting(k)", self.P.text(prefix))) + \
            f"\nstruct {t}Lasts\n    a: Arena\nend\n\nfn {f}lasting(k: *Arena) -> *Arena\n    mut l: *{t}Lasts = {t}Lasts.alloc(k)\n    l.a = Arena.new(1024)\n    return &l.a\nend\n"


def lasting(P):
    """The twin that says whose a failure of @P is (Lasting), or None where the word answers for nothing in it."""
    return Lasting(P) if KEPT_RE.search(P.text()) else None


def scenario(row, forms=None, other=False):
    """The program of one whole row; with @other the free is of the other arena, whatever the row's order."""
    P = Program()
    P.tags, P.row, P.forms = {f"{a}={v}" for a, v in row.items()}, row, forms or {}
    kind, keep, host, how_free, around, order, beside = (row[a] for a in ("kind", "keep", "host", "free", "around", "order", "beside"))
    unread, order = order == "unread", "stale" if order == "unread" else order
    t = TYPE[kind]
    # The entry's names of the two arenas, and the names where the sentence stands.
    scope, bound = how_free in SCOPE, how_free in BOUND
    OA, OB = {"pair_field": ("&own.a", "&b" if scope else "&own.b"), "heap_field": ("&own.a", "&b")}.get(row["owner"], ("&a", "&b"))
    # Where the arena the sentence frees is from the other in the value that holds both, in members (Names.step). A
    # name that moves a pointer onto it is written from either side: the arena is the first member or the second.
    beside_of = None
    if row["owner"] == "pair_field" and not scope and host not in ("by_value", "case_row"):
        beside_of = -1
        if "offset" in (row["name_make"], row["name_free"]) and P.pick("pair", ["first", "second"]) == "second":
            OA, OB, beside_of = OB, OA, 1
    param = host in CALLED or host == "no_return"
    # The word (`word`), and the function F that writes the free: it owns the arena and leaves the value with its caller, in the
    # slot it is handed (@leaves) or as it ends (@owned), or its caller's arena is handed to it, or it is the entry.
    word, lodged = row["word"], row["word"] in LODGED
    leaves, owned = host == "owner_called" and keep == "caller_slot", how_free in ("function_exit", "frame_left")
    # The row's name is `case`: a line of an arm that starts with it reads as another arm, and a closure that reads it
    # builds no C (#1315). Both get bindings of the row's fields.
    row_bound = host == "case_row" and around in ("match_arm", "closure", "std_callback")
    # Moving or setting the other arena takes its binding, so a holder passed by value holds that one too.
    holds_b = host == "by_value" and how_free in BINDING and order == "other_arena"
    K, A, B = {"by_value": ("k", "&hb.a", "&hb.b" if holds_b else "b"), "case_row": ("&k", "ca" if row_bound else "case.ar", "&b")}.get(host, ("k", "a", "b") if param else ("k" if leaves else "&k", OA, OB))
    heaps = HEAP[:2] + HEAP[2:] * (row["name_free"] in MIXED and A == OA)
    left = P.at_run_time = row["owner"] == "heap_field" and P.pick("heap", heaps) == "left_by_callee"
    P.spare, P.flag, P.shows, P.named = B, row["read"] == "flag", row["read"] == "derived", beside == "ended_name"
    P.lift = (param or host == "by_value") and around not in {"loop_back", "earlier_turn"} | TURNS and beside != "joins_nothing"
    need_kind(P, kind)
    target = "b" if order == "other_arena" or other else "a"
    over = how_free in OVER
    ended = {target} if over or around == "moved_beside" else set()
    together = around in ONE_RUN | {"in_derived", "in_c", "in_two_names", "moved_beside"}
    given = [host in GIVEN]                    # the value the caller made, until it is used
    mine = P.pick("own", OWN[:2] + OWN[2:] * (keep in STORED_BY and around not in OPERAND | IN_TURNS and order != "stored_late")) if word == "own" else None
    plainly = P.pick("plain", PLAINLY) if word == "one_plain" else None
    whose = (P.pick("on", ON) if A in ("a", "&a") else "another") if word == "on_other" else None
    # It answers for what a callee keeps in memory that F's caller owns: not in F's own, nor in C's, and not for the arena's
    # handle; and for no arena that F frees by a name of either of two (worded).
    answers = word == "kept" and kind != "arena" and (
        keep == "caller_slot" or owned and keep in ("field", "heap", "nested", "generic", "element", "map_value", "as_number", "c_slot"))
    S = slot(P, kind) if mine == "handed_back" or keep in SLOTS or row["carry"] == "handed_stored" or beside == "cleanup_copies" else None

    # The place. `x` reads it, `put(e)` stores into it, `ptr` points to its struct.
    ptr, init = None, None                     # @ptr is the (type, value) of a pointer to the place, or to its struct
    k_lines, k_expr = make(P, kind, "direct", K, K)
    early = scope or around in ("loop_back",) or beside in ("either_source",) or keep == "unwritten" or order in ("remade", "freed_twice") or beside == "cleanup_copies" or row["make"] in BY_CLEANUP or lodged or mine == "handed_on"
    setup = []
    if keep in ("local", "returned"):
        x, put, ptr = "x", lambda e: [f"x = {e}"], (f"*{t}", "&x")
        init = lambda e: [f"mut x: {t} = {e}"]
    elif keep == "generic":
        P.need("Gx", "generic struct T$Gx<T>\n    at: T\nend")
        if P.pick("generic", ["one", "nested"]) == "one":
            x, put, ptr = "gx.at", lambda e: [f"gx.at = {e}"], (f"*T$Gx<{t}>", "&gx")
            init = lambda e: [f"mut gx: T$Gx<{t}> = T$Gx<{t}> {{ at: {e} }}"]
        else:
            x, put, ptr = "gx.at.at", lambda e: [f"gx.at.at = {e}"], (f"*T$Gx<{t}>", "&gx.at")
            init = lambda e: [f"mut gx: T$Gx<T$Gx<{t}>> = T$Gx<T$Gx<{t}>> {{ at: T$Gx<{t}> {{ at: {e} }} }}"]
    elif keep == "field":
        x, put, ptr = "t.at", lambda e: [f"t.at = {e}"], (f"*{S}", "&t")
        init = lambda e: [f"mut t: {S} = {S} {{ at: {e} }}"]
    elif keep == "heap":
        x, put, ptr = "h.at", lambda e: [f"h.at = {e}"], (f"*{S}", "h")
        init = lambda e: [f"mut h: *{S} = {S}.alloc({K})", f"h.at = {e}"]
    elif keep == "unwritten":
        x, ptr = "h.at", (f"*{S}", "h")
        un, way = P.new("un"), P.pick("unwritten", UNWRITTEN)

        def put(e):
            """The object that holds @e, its arena's reset, and the place in what is handed out after it."""
            o, i, hold_it = P.new("ob"), P.new("i"), []
            if way in ("stored", "turn"):               # what is stored may be read from the place itself
                hold_it, e = [f"{bind(kind)} {o}: {t} = {e}"], o
            old = [f"mut {o}: *{S} = {S}.alloc(&{un})", f"{o}.at = {e}", f"{un}.reset()"]
            if way == "stored":
                return hold_it + [f"{un}.reset()", f"h = arenaAllocTyped(&{un}, 1, {S})", f"h.at = {e}"]
            if way == "callee":
                P.need("lodge" + L, f"fn f$lodge{L}(u: *Arena, v: {t})\n    mut o: *{S} = {S}.alloc(u)\n    o.at = v\nend")
                old = [f"f$lodge{L}(&{un}, {e})", f"{un}.reset()"]
            new = [f"h = arenaAllocTyped(&{un}, 1, {S})"]
            if way == "element":
                new = [f"h = &raw(arenaAllocTyped(&{un}, 2, {S})[1])"]
            if way == "tried":
                new = [f"h = arenaTryAllocTyped(&{un}, 1, {S})", "if h == null", "    exit(3)", "end"]
            if way == "turn":
                old, new = [f"for {i} in 0 .. 2", f"    {un}.reset()", f"    h = arenaAllocTyped(&{un}, 1, {S})", f"    if {i} == 0", f"        h.at = {e}", "    end", "end"], []
            # Memory that is cleared as it is handed out (#1702) is told from memory that is not, and the program goes on.
            kl, ke = make(P, kind, "direct", K, K)
            return hold_it + old + new + [f"if {x}{'.length == 0' if kind == 'string' else ' == null'}", f'    eprintln("{UNSET}")'] + indent(kl + [f"{x} = {ke}"]) + ["else", f'    eprintln("{OLD}")', "end"]
        L = LETTER[kind]
        init = lambda e: [f"mut {un} = Arena.new(1024)", f"defer {un}.destroy()", f"mut h: *{S} = {S}.alloc(&{un})"] + ([f"h.at = {e}"] if e == k_expr else put(e))
    elif keep == "nested":
        O = "T$Outer" + LETTER[kind]
        P.need(O, f"struct {O}\n    n: i64\n    inner: *{S}\nend")
        x, put, ptr = "o.inner.at", lambda e: [f"o.inner.at = {e}"], (f"*{S}", "o.inner")
        init = lambda e: [f"mut h: *{S} = {S}.alloc({K})", f"h.at = {e}", f"mut o: {O} = {O} {{ n: 1, inner: h }}"]
    elif keep == "element":
        x, put = "vs[0]", lambda e: [f"vs[0] = {e}"]
        init = lambda e: [f"mut vs: Vec<{t}> = Vec.new({K}, 2)", f"vs.push({e})"]
        # Or at an index known at run time alone, over what a push put there, and copied out once the other is stored over.
        # (The scope of a function of its own is handed the Vec, not the copy.)
        if not lodged and P.pick("element", ["constant"] + ["variable"] * (not scope)) == "variable":
            eo, ei, e0 = P.new("eo"), P.new("ei"), P.new("ex")
            ol, oe = make(P, kind, "direct", K, K)
            over_it = lambda e: [f"vs[{ei}] = {e}", f"vs[1] = {eo}"]
            x, put = e0, lambda e: over_it(e) + [f"{e0} = vs[0]"]
            init = lambda e: ol + [f"{bind(kind)} {eo}: {t} = {oe}", f"mut vs: Vec<{t}> = Vec.new({K}, 2)", f"vs.push({eo})", f"vs.push({eo})", f"mut {ei}: i64 = vs.length - 2"] \
                + over_it(e) + [f"mut {e0}: {t} = vs[0]"]
    elif keep == "map_value":
        P.need("ms" + LETTER[kind], f"fn f$at{LETTER[kind]}(m: *HashMap<i64, {t}>) -> {t}\n    const r: Result<{t}> = m.get(1)\n    if not r.ok\n        exit(3)\n    end\n    return r.value\nend")
        x, put = f"f$at{LETTER[kind]}(&ms)", lambda e: [f"_ = ms.insert(1, {e})"]
        init = lambda e: [f"mut ms: HashMap<i64, {t}> = HashMap.new({K}, 4)", f"_ = ms.insert(1, {e})"]
    elif keep == "c_slot":
        L, marks = LETTER[kind], "@writes(none) @keeps(p)" + " @frees(none)" * (kind == "holder") + "\n"
        x, ptr = "t.at", (f"*{S}", "&t")
        # C writes the pointer into the slot as it is handed it. Or C keeps the pointer, the program stores over the slot,
        # and C puts the pointer back, handed nothing (#1573): the slot's address and the pointer kept by two calls, or
        # by one. (The scope of a function of its own is handed no name of the slot to store through.)
        way = P.pick("slot", ["filled"] + ["restored", "restored_pair"] * (how_free not in ("function_exit", "frame_left")))
        if way == "filled":
            # (Its C stores what it is handed in the slot it kept, which `@writes(p)` alone can say, and a `const` is
            # handed to no pointer a mark says is written.)
            c_decl(P, "fill" + L, "lcv_fill", f"(p: {t}) -> i64", marks.replace("@writes(none)", "@writes(p)"))
            def put(e):
                v = P.new("fl")
                return [f"mut {v}: {t} = {e}", f"println(f$c_fill{L}({v}))"]
        else:
            c_decl(P, "restore", "lcv_restore", "() -> i64", "@frees(none)\n")
            if way == "restored":
                c_decl(P, "keep" + L, "lcv_keep", f"(p: {t}) -> i64", marks)
                put = lambda e: [f"println(f$c_keep{L}({e}))", "t.at = null", "println(f$c_restore())"]
            else:
                c_decl(P, "both" + L, "lcv_keep_both", f"(s: *{t}, p: {t}) -> i64", marks.replace("@keeps(p)", "@keeps(s, p)"))
                put = lambda e: [f"println(f$c_both{L}(&t.at, {e}))", "t.at = null", "println(f$c_restore())"]
        if way != "restored_pair":
            c_decl(P, "slot" + L, "lcv_keep_slot", f"(p: *{t}) -> i64", marks)
        init = lambda e: [f"mut t: {S} = {S} {{ at: null }}"] + [f"println(f$c_slot{L}(&t.at))"] * (way != "restored_pair") + put(e)
    elif keep == "as_number":
        # The pointer is stored in one field, and reaches the place as the integers it is made of (#1632).
        wide, number = WORDS[kind], "T$Num" + LETTER[kind]
        P.need(number, f"struct {number}\n    n: i64\n    at: {t}\n    m: i64\n    from: {t}\nend")
        way = P.pick("words", WAYS)
        nb, src = P.new("nb"), None
        if way == "across":
            src = P.new("ns")

        def put(e):
            to, fr, i = P.new("to"), P.new("fr"), P.new("i")
            f = src or nb
            ls = [f"{f}.from = {e}", f"const {to}: *i64 = &{nb}.n + 1", f"const {fr}: *i64 = &{f}.m + 1"]
            if way == "callee":
                P.need(f"words{wide}", f"fn f$words{wide}(to: *i64, from: *i64)\n" + "".join(f"    *(to + {k}) = *(from + {k})\n" for k in range(wide)) + "end")
                return ls + [f"f$words{wide}({to}, {fr})"]
            if way == "index":
                return ls[:1] + [f"const {to}: *i64 = &{nb}.n", f"const {fr}: *i64 = &{f}.m"] + [f"raw({to}[{k + 1}]) = raw({fr}[{k + 1}])" for k in range(wide)]
            if way == "counted":
                return ls + [f"for {i} in 0 .. {wide}", f"    *({to} + {i}) = *({fr} + {i})", "end"]
            return ls + [f"*{to} = *{fr}"] + [f"*({to} + {k}) = *({fr} + {k})" for k in range(1, wide)]
        x, numbers = f"{nb}.at", [(n, "*" + number) for n in [nb] + [src] * bool(src)]
        init = lambda e: [f"mut {n}: *{number} = {number}.alloc({K})" for n in [nb] + [src] * bool(src)] + put(e)
    elif keep == "caller_slot":
        x, put, ptr = "o.at", lambda e: [f"o.at = {e}"], (f"*{S}", "o")
        init = lambda e: [f"o.at = {e}"]
    else:
        L = LETTER[kind]
        if kind == "string":
            c_decl(P, "keep_text", "lcv_keep_text", "(s: string) -> i64", "@keeps(s)\n")
            c_decl(P, "kept_text", "lcv_kept_text", "() -> string", "@from(none)\n")
            x, put = "f$c_kept_text()", lambda e: [f"println(f$c_keep_text({e}))"]
        elif kind == "arena":
            c_decl(P, "keepA", "lcv_keep_arena", "(a: *Arena) -> i64", "@writes(none) @keeps(a) @frees(none)\n")
            c_decl(P, "keptA", "lcv_kept_arena", "() -> *Arena", "@frees(none) @from(none)\n")
            x, put = "f$c_keptA()", lambda e: [f"println(f$c_keepA({e}))"]
        else:
            c_decl(P, "keep" + L, "lcv_keep", f"(p: {t}) -> i64", "@writes(none) @keeps(p)" + " @frees(none)" * (kind == "holder") + "\n")
            c_decl(P, "kept" + L, "lcv_kept", f"() -> {t}", "@from(none)\n")
            x, put = f"f$c_kept{L}()", lambda e: [f"println(f$c_keep{L}({e}))"]
        init = put

    # The arenas' names, where the arena that is freed is in scope.
    sa = beside_of
    sb = None if beside_of is None else -beside_of
    names = Names(P, A, B, K, sa)
    Xm = names.get(row["name_make"])
    fnames = Names(P, A, B, K, sa) if target == "a" else Names(P, B, A, K, sb)
    if target == "a":
        fnames = names
    Xf = fnames.get(row["name_free"])
    nlines = names.lines + (fnames.lines if fnames is not names else [])
    if P.named:
        nlines = [f"if {method(B, 'footprint()')} >= 0", f"    const q: *Arena = {B}", "    println(q.footprint() > 0)", "end", f"const q: *Arena = {A}"] + nlines
    at = {"local": "&x", "field": "&t.at", "c_slot": "&t.at", "heap": "&h.at", "nested": "&o.inner.at", "generic": "&" + x}.get(keep)
    if row_bound:
        nlines = ["const ca: *Arena = case.ar", f"const cv: {t} = case.at"] + nlines

    # Every name F writes a free of each of the two arenas by, for the word.
    called = {"a": {A, Xf if target == "a" else fnames.twin}, "b": {B, names.twin, Xf if target == "b" else None}}
    Xa = Xf
    # A cleanup registered before the sentence, whose run is the free: by the caller when the value is the caller's.
    before_call, early_run = [], None
    if how_free == "registered":
        wiper(P)
        early_run = Carrier(P, param or host == "by_value", "by_parameter" if row["carrier"] == "own" and param else None)
        frees = "ar", "*Arena", Xf
        lent = host in GIVEN and host != "case_row"       # the caller makes the value, so it registers the cleanup
        if lent:
            cn = Names(P, *((OA, OB) if target == "a" else (OB, OA)), "&k", sa if target == "a" else sb)
            e = cn.get(row["name_free"])
            inner, early_run.X, early_run.lifted = early_run.X, early_run.X0, False
            before_call = cn.lines + early_run.reg("T$Fr", [("ar", "*Arena", e)])
            early_run.X, early_run.lifted = inner, True
        else:
            nlines = nlines + early_run.open + early_run.reg("T$Fr", [frees])
        Xf, how_free = early_run.X if lent else early_run.name(), "reset"

    nlines = nlines + [FIRST] * (word != "none")

    def worded(lines):
        """F's body with the word on the frees the row says, by whatever name each is written, and in the place of FIRST what
        F says first. Where F writes no free that the word can be on (a callee frees, a cleanup), it is on a reset there, before
        anything is made; in a function that is handed the value it stands on no path."""
        if FIRST not in map(str.strip, lines):
            return lines
        arenas = {"b"} if whose == "another" else {"a", "b"} if row["name_make"] == "either" else {"a"}
        names = {method(X, "")[:-1] for a in arenas for X in called[a] if X} | ({"z"} if how_free == "closure_param" else set())
        free = re.compile(FREE_RE % "|".join(map(re.escape, sorted(names, key=len, reverse=True))))
        text = "\n".join(lines)
        there, X = bool(free.search(text)), B if whose == "another" else Xa if target == "a" else A
        with_word, without = f"unkept({method(X, 'reset()')})", method(X, "reset()")
        if plainly != "the_free":
            text = free.sub(r"\1unkept(\2.\3())", text)
        first = {"the_free": [with_word] + [without] * (not there), "another": [without] + [with_word] * (not there)}.get(plainly, [with_word] * (not there))
        # (Past `reseated_name` the name is of the other arena alone, on every path.)
        if row["name_free"] == "either" and answers and re.search(rf"\b{Xa}\.(?:reset|destroy)\(", "\n".join([text] * (beside != "reseated_name") + first)):
            P.decls["f$lodged"] = P.decls["f$lodged"].replace("kept", "held")
        if first and host in GIVEN:
            first = ["if 1 == 2"] + indent(first) + ["end"]
        if mine:
            if not sink[2]:
                first += sink[1]
            if mine != "handed_back":
                P.need("also", 'struct T$Also\n    s: string\nend\n\nfn f$also(w: *T$Also, a: *Arena)\n    w.s = "te".concat(a, "xt")\nend')
                first.append(f"f$also({sink[0]}, {A})")
        out = []
        for l in text.split("\n"):
            out += [l[:len(l) - len(l.lstrip())] + f for f in first] if l.strip() == FIRST else [l.replace("<a>", "a")]
        return out

    # Where a callee keeps what the word does answer for, beside F's own (`own`): in an object of F's caller, or of F's where it
    # has none. How F names it, the lines that make it, the parameter F is handed it by.
    sink = None
    if mine:
        has_caller, k_of = param or owned or host in ("by_value", "owner_called"), "ambient" if host == "owner_called" and not leaves else "&k"
        was, P.spare = P.spare, k_of
        ls, e = make(P, kind, "direct", k_of if has_caller else K, k_of if has_caller else K) if mine == "handed_back" else ([], '"lit"')
        P.spare = was
        W_ = S if mine == "handed_back" else "T$Also"
        sink = ("w" if has_caller else "&wc", ls + [f"mut wc: {W_} = {W_} {{ {'at' if mine == 'handed_back' else 's'}: {e} }}"], f"w: *{W_}" if has_caller else None)

    def place():
        """(parameters, arguments, the lines that store an expression by them) of the place, for a callee that stores there."""
        if keep in ("element", "map_value"):
            v, ty = ("vs", f"Vec<{t}>") if keep == "element" else ("ms", f"HashMap<i64, {t}>")
            return [f"p: *{ty}"], ["p" if owned else "&" + v], lambda e: [re.sub(rf"(?<![\w.]){v}\b", "p", l) for l in put(e)]
        if keep == "as_number":
            return [f"{n}: {ty}" for n, ty in numbers], [n for n, _ in numbers], put
        if keep == "c" or keep == "c_slot" and not any("t.at" in l for l in put("null")):
            return [], [], put
        if keep == "c_slot":
            return [f"p: *{S}"], ["&t"], lambda e: [l.replace("t.at", "p.at") for l in put(e)]
        return [f"p: {ptr[0]}"], ["p" if owned and keep in ("field", "heap", "nested", "generic") else ptr[1]], lambda e: [f"{into('p', kind, ptr)} = {e}"]

    def by_callee(f, sig, ret, lines):
        """The function @f, handed F's arena and @sig, that makes the value; @lines are its lines from the ones that make it."""
        if f not in P.decls:
            was, P.spare, P.named = (P.spare, P.named), "b", False
            ls, e = make(P, kind, row["make"], held_as, "k")
            P.spare, P.named = was
            P.need(f, f"fn {f}({', '.join(sig + ['a: *Arena', 'k: *Arena', 'b: *Arena'])}){ret}\n" + "".join(f"    {l}\n" for l in lines(ls, e)) + "end")
        return f", {K}, {K if leaves else B})"

    def kept_too(e):
        """@e handed to a callee that keeps it in the caller's memory, and handed back."""
        P.need("backv", f"fn f$backv(w: *{S}, v: {t}) -> {t}\n    w.at = v\n    return w.at\nend")
        return f"f$backv({sink[0]}, {e})"
    held_as = "kept" if answers else "held"

    def lodge():
        """The call of the callee that makes the value and stores it in its place. What it makes there is written so that a
        twin can make it last (Lasting), where the word answers for it."""
        sig, args, stored = place()
        rest = by_callee("f$lodged", sig, "", lambda ls, e: [f"mut {held_as}: *Arena = a"] + ls + stored(e))
        call = lambda X: f"f$lodged({', '.join(args + [X])}{rest}"
        if whose == "the_name_around":
            return [f"if {method(B, 'footprint()')} >= 0", "    mut a = Arena.new(64)", "    defer <a>.destroy()", "    " + call("&a"), "end"]
        return [call(Xm)]

    def value():
        """(lines, expression) of the value: the caller's, or made here."""
        if given[0]:
            given[0] = False
            ls, e = [], "cv" if row_bound else "case.at" if host == "case_row" else "v0"
            e = kept_too(e) if mine == "handed_back" else e
        elif mine == "handed_back" and row["make"] == "ambient":
            ls, e = make(P, kind, row["make"], Xm, K)
            e = kept_too(e)
        elif mine == "handed_back":
            rest = by_callee("f$back", [f"w: *{S}"], f" -> {t}", lambda ls, e: [f"mut {held_as}: *Arena = a"] + ls + [f"w.at = {e}", "return w.at"])
            ls, e = [], f"f$back({sink[0]}, {Xm}{rest}"
        else:
            ls, e = make(P, kind, row["make"], Xm, K)
        if beside == "either_source":
            l2, e2 = make(P, kind, "direct", K, K)
            v = P.new("v")
            return l2 + [f"mut {v}: {t} = {e2}", "if g0"] + indent(ls + [f"{v} = {e}"]) + ["end"], v
        return ls, e

    def made(store):
        """The value, made and stored by @store (an expression's store)."""
        if row["make"] in BY_CLEANUP and not given[0]:
            # A cleanup makes it and stores it: the one of the arena it is made in, or of the other, reset at once.
            M, m = "T$Mk" + LETTER[kind], P.new("m")
            was, P.spare = P.spare, "self.home"
            ls, e = build(P, kind, "direct", "self.home", "self.home")
            P.spare = was
            P.need(M, f"@derive(Destroy)\nstruct {M}\n    to: {ptr[0]}\n    home: *Arena\nend\n\nfn {M}_destroy(self: *{M})\n" + "".join(f"    {l}\n" for l in ls) + f"    {into('self.to', kind, ptr)} = {e}\nend")
            other = row["make"] == "cleanup_on_other"
            return [f"mut {m}: *{M} = {M}.allocTracked({B if other else Xm})", f"{m}.to = {ptr[1]}", f"{m}.home = {Xm}"] + [method(B, "reset()")] * other
        if lodged:
            return lodge()
        ls, e = value()
        if mine == "handed_on":
            sig, args, stored = place()
            P.need("handed", f"fn f$handed({', '.join(sig + [f'v: {t}'])})\n" + "".join(f"    {l}\n" for l in stored("v")) + "end")
            return ls + [f"f$handed({', '.join(args + [e])})"]
        return ls + store(e)

    # A free as a function of i64: what the operand positions, the tasks and the calls are handed.
    def step(carry="stays"):
        was = P.carrier
        try:
            return step_of(P.new("step"), carry)
        finally:
            P.carrier = was

    def step_of(key, carry):
        sig, args, before, past, ret, rt = ["a: *Arena"], [], [], [], "1", "i64"
        fl = free_lines(P, how_free, "a") if how_free != "callee_holder" else ["h.ar.reset()"]
        if how_free == "callee_holder":
            sig = ["h: *T$Hold"]
        if how_free == "defer" and around not in OPERAND:
            fl = ["defer a.reset()"]
        tried = t if kind in ("result", "error") else f"Result<{t}>"
        if carry != "stays":
            sig.append("v: T" if carry == "handed_generic" else f"v: {tried if carry == 'handed_tried' else t}")
        if carry == "handed_generic":
            ret, rt = "v", "T"
        elif carry == "handed_returned":
            ret, rt = "v", t
        elif carry == "handed_stored":
            sig.append(f"to: *{S}")
            before = ["to.at = v"]
        elif carry == "handed_wrapped":
            W = slot(P, kind)
            ret, rt = f"{W} {{ at: v }}", W
        elif carry == "handed_past":
            sig.append("kk: *Arena")
            rt, ret, past, _ = handed_past(P, kind)
        if carry == "handed_tried":
            got, rt = {"result": "string", "error": "i64"}.get(kind, t), tried
            P.need(key, f"fn f${key}({', '.join(sig)}) -> {rt}\n    defer {fl[0]}\n    const q: {got} = v?\n    return Ok(q)\nend")
            if around == "call_chain":
                P.need(key + "b", f"fn f${key}b({', '.join(sig)}) -> {rt}\n    return f${key}(a, v)\nend")
                key += "b"
        elif carry == "handed_generic":
            # The value goes through a function that knows nothing of its type.
            P.need(key, f"generic fn f${key}<T>({', '.join(sig)}) -> T\n" + "".join(f"    {l}\n" for l in fl) + "    return v\nend")
            if around == "call_chain":
                P.need(key + "b", f"generic fn f${key}b<T>({', '.join(sig)}) -> T\n    return f${key}<T>({', '.join(s.split(':')[0] for s in sig)})\nend")
                key += "b"
            key += f"<{t}>"
        elif around in ("recursion", "mutual"):
            rargs = ["h" if how_free == "callee_holder" else "a"] + (["v"] if carry != "stays" else []) + (["to"] if carry == "handed_stored" else ["kk"] if carry == "handed_past" else []) + ["n - 1"]
            sig.append("n: i64")
            to = key + "m" if around == "mutual" else key
            size = P.pick("group", GROUP) if around == "mutual" else 1
            P.need(key, f"fn f${key}({', '.join(sig)}) -> {rt}\n    if n > 0\n        return f${to}({', '.join(rargs)})\n    end\n"
                        + "".join(f"    {l}\n" for l in before + fl + past) + f"    return {ret}\nend")
            # The others hand on what they are handed, in a ring that comes back to the one that frees.
            for i in range(1, size):
                me, on = (to + str(j) * (j > 1) if j < size else key for j in (i, i + 1))
                P.need(me, f"fn f${me}({', '.join(sig)}) -> {rt}\n    if n > 0\n        return f${on}({', '.join(rargs)})\n    end\n" + "".join(f"    {l}\n" for l in past) + f"    return {ret}\nend")
        else:
            P.need(key, f"fn f${key}({', '.join(sig)}) -> {rt}\n" + "".join(f"    {l}\n" for l in before + fl + past) + f"    return {ret}\nend")
            if around == "call_chain":
                P.need(key + "b", f"fn f${key}b({', '.join(sig)}) -> {rt}\n    return f${key}({', '.join(s.split(':')[0] for s in sig)})\nend")
                key += "b"
        return key

    arena_arg = holder_ref(Xf) if how_free == "callee_holder" else Xf

    def twin():
        """The free of the other arena that goes by the name of one the sentence uses, and a new value put in the place."""
        out = []
        if beside == "twin_freed_first":
            # A carrier that only a later read opens, in the caller or past the free, has no name here yet.
            opened = early_run if in_caller or order in ("remade", "copied_out") else P.carrier
            T = (opened and opened.twin) or names.twin or fnames.twin or (OB if row["owner"] == "pair_field" and not param else None)
            if T is None:
                v = P.new("as")
                out, T = [f"mut {v}: Vec<*Arena> = Vec.new({K}, 2)", f"{v}.push({B})", f"{v}.push({A})"], v + "[0]"
                called["b"].add(T)
            out = out + [opened.twin_free if opened and opened.twin == T and opened.twin_free else method(T, "reset()")]
        if beside == "overwritten":
            ls, e = make(P, kind, "direct", K, K)
            # A Result that is written over before it is read is refused (E_UNUSED_RESULT), so the first one is dropped by name.
            out += ls + ([f"_ = {x}"] if kind in ("result", "error") else []) + put(e)
        return out

    def early_twin():
        """The same free, before the value is made."""
        if beside != "twin_freed_early":
            return []
        out, T = [], (early_run and early_run.twin) or names.twin or fnames.twin or (OB if row["owner"] == "pair_field" and not param else None)
        if T is None:
            v = P.new("as")
            out, T = [f"mut {v}: Vec<*Arena> = Vec.new({K}, 2)", f"{v}.push({B})", f"{v}.push({A})"], v + "[0]"
            called["b"].add(T)
        return out + [early_run.twin_free if early_run and early_run.twin == T and early_run.twin_free else method(T, "reset()")]

    def taken(z, store=put):
        """The lines that take the value out of what holds it and @store it, or none where C reads what holds it."""
        if by_c:
            return []
        ls, e = W.unwrap(cw, z)
        return ls + store(e)

    def freed():
        if row["carry"] not in HELD:
            return twin() + the_free()
        zl, z = blank(P, kind, K)
        ls, e = W.wrap(x, K, z)
        out = zl + ls + [f"mut {cw}: {W.type} = {e}"]
        return out + twin() + the_free() + taken(z) if W.late else out + taken(z) + twin() + the_free()

    def both(v):
        """The free and the read in one run: of one C call, one derived helper, one callee that knows the value's place by
        two names, or one reset's cleanups. @v is the value."""
        first = order == "read_first"
        if around == "moved_beside":
            return moved_beside(P, v, B, beside_of, Xf, how_free, first)
        if around == "in_two_names":
            return two_names(P, kind, P.pick("names", TWO_NAMES), v, K, Xf, how_free, first)
        if around == "in_c":
            n, sym = ("read_reset", "lcv_read_reset") if first else ("reset_read", "lcv_reset_read")
            if row["read"] == "c_held":
                held = {"string": "_held_text", "arena": "_held_arena"}.get(kind, "_held")
                c_decl(P, n + held, sym + held, "(a: *Arena) -> i64", "@writes(none) @keeps(none) @frees(a)\n")
                return [f"println(f$c_{n}{held}({Xf}))"]
            text = kind == "string"
            c_decl(P, n + LETTER[kind], sym + "_text" * text, f"(a: *Arena, p: {t}) -> i64", "@writes(none) @keeps(none) @frees(a)\n")
            return [f"println(f$c_{n}{LETTER[kind]}({Xf}, {v}))"]
        if around == "in_derived":
            # An Equal or a Hash is what a map calls, and one with an effect is refused there (#1333): a free by C is in a
            # Show alone.
            trait = P.pick("derived", ["Show"] + ["Equal", "Hash"] * (how_free != "c")) if kind == "string" else "Show"
            fl = "".join(f"    {l}\n" for l in free_lines(P, how_free, "a.ar" if trait == "Equal" else "self.ar"))
            P.need("In", "struct T$In\n    ar: *Arena\nend\n\n" + {
                "Show": f'fn T$In_toString(self: *T$In, arena: *Arena) -> string\n{fl}    return "in"\nend',
                "Equal": f"fn T$In_equal(a: *T$In, b: *T$In) -> bool\n{fl}    return true\nend",
                "Hash": f"fn T$In_hash(self: *T$In) -> u64\n{fl}    return 1\nend"}[trait])
            w, o, q, fs = "T$Both" + LETTER[kind], P.new("o"), P.new("o"), ["    i: T$In", f"    at: {t}"]
            P.need(w, f"@derive({trait})\nstruct {w}\n" + "\n".join(fs[::-1] if first else fs) + "\nend")
            return [f"{bind(kind)} {o}: {w} = {w} {{ i: T$In {{ ar: {Xf} }}, at: {v} }}"] + derived_call(P, trait, kind, w, o, q, K, v, f"i: T$In {{ ar: {Xf} }}, ")
        C = Carrier(P, P.lift)

        def cls(n, fields, body):
            P.need(n, f"@derive(Destroy)\nstruct {n}\n" + "".join(f"    {f}\n" for f in fields) + f"end\n\nfn {n}_destroy(self: *{n})\n" + "".join(f"    {l}\n" for l in body) + "end")
            return n
        rd, fw, kt = "T$Rd" + LETTER[kind], "T$Fw", "T$Kt" + LETTER[kind]
        fl, sh, out = free_lines(P, how_free, "self.ar"), show(kind, "self.at"), []
        if row["read"] == "part_before":            # the cleanup is handed the part, taken before the reset
            if kind == "union":
                opt(P)
            pt, e, pk = part(kind, v)
            pv, rd, kt = P.new("z"), rd + "p", kt + "p"
            out, sh = [f"{bind(pk)} {pv}: {pt} = {e}"], show(pk, "self.at")
        elif row["read"] != "cleanup":              # the cleanup reads it the way the row says
            sh = read(P, kind, row["read"], "self.at", None)[1]
        if row["read"] != "part_before":
            pt, pv = t, v
        one = lambda n: {rd: f"{rd} {{ at: {pv} }}", fw: f"{fw} {{ ar: {Xf} }}", kt: f"{kt} {{ at: {pv}, ar: {Xf} }}"}[n]
        fields = {rd: [("at", pt, pv)], fw: [("ar", "*Arena", Xf)], kt: [("at", pt, pv), ("ar", "*Arena", Xf)]}
        if around in ("two_cleanups", "field_cleanups", "outer_cleanup"):
            cls(rd, [f"at: {pt}"], sh)
            cls(fw, ["ar: *Arena"], fl)
        else:
            cls(kt, [f"at: {pt}", "ar: *Arena"], sh + fl)
        if around == "two_cleanups":                # the last registered runs first
            for n in ([fw, rd] if first else [rd, fw]):
                out += C.reg(n, fields[n])
        elif around == "one_class_twice":
            if not first and P.pick("twice", [0, 1]):
                out += [f"for {P.new('i')} in 0 .. 2"] + indent(C.reg(kt, fields[kt])) + ["end"]
            else:
                out += C.reg(kt, fields[kt]) + ([] if first else C.reg(kt, fields[kt]))
        elif around in MANY:
            v1 = P.new("ks")
            ty, new, add = {"element_cleanups": (f"Vec<{kt}>", "Vec", "%s.push(%s)"), "map_cleanups": (f"HashMap<i64, {kt}>", "HashMap", "_ = %s.insert(#, %s)"),
                            "deque_cleanups": (f"Deque<{kt}>", "Deque", "_ = %s.pushBack(%s)"), "pool_cleanups": (f"Pool<{kt}>", "Pool", "_ = %s.insert(%s)")}[around]
            n = cls("T$Many", [f"v: {ty}"], ["println(0)"])
            out += [f"mut {v1}: {ty} = {new}.new({K}, 4)"]
            for i in range(1 if first else 2):
                out += [add.replace("#", str(i)) % (v1, one(kt))]
            out += C.reg(n, [("v", ty, v1)])
        elif around == "field_cleanups":            # the fields' cleanups run in the order they are declared
            a, b = (rd, fw) if first else (fw, rd)
            n = cls("T$Pair2", [f"x: {a}", f"y: {b}"], ["println(0)"])
            out += C.reg(n, [("x", a, one(a)), ("y", b, one(b))])
        else:                                       # an object's own cleanup runs before its fields'
            inner, fs, body = (fw, [f"at: {pt}"], sh) if first else (rd, ["ar: *Arena"], fl)
            n = cls("T$Outer2", [f"i: {inner}"] + fs, body)
            out += C.reg(n, [("i", inner, one(inner))] + fields[rd if first else fw])
        return C.open + out + twin() + C.end()

    def the_free():
        """The free, where the axes put it."""
        c = "stays" if row["carry"] in HELD else row["carry"]
        if around in CALLS:
            key = step(c)
            wrapped = c == "handed_tried" and kind not in ("result", "error")          # any other kind is handed inside an Ok
            args = [arena_arg] + ([f"Ok({x})" if wrapped else x] if c != "stays" else [])
            out = []
            if c == "handed_stored":
                if ptr and ptr[0] == "*" + S and P.n % 2:
                    args.append(ptr[1])
                else:
                    u = P.new("u")
                    kl, ke = make(P, kind, "direct", K, K)
                    out = kl + [f"mut {u}: {S} = {S} {{ at: {ke} }}"]
                    args.append("&" + u)
                    tail = put(u + ".at")
            if c == "handed_past":
                args.append(K)
            if around in ("recursion", "mutual"):
                args.append(str(GROUP[P.picked["group"][0]]) if around == "mutual" else "2")
            call = f"f${key}({', '.join(args)})"
            if c == "stays":
                return [f"println({call})"]
            if wrapped:
                q = P.new("q")
                return [f"{bind(kind)} {q}: Result<{t}> = {call}", f"if not {q}.ok", "    exit(3)", "end"] + put(q + ".value")
            if c in ("handed_returned", "handed_tried", "handed_generic"):
                return put(call)
            if c == "handed_past":
                q = P.new("q")
                T, _, _, take = handed_past(P, kind)
                ls, e = take(q)
                return [f"mut {q}: {T} = {call}"] + ls + put(e)
            if c == "handed_wrapped":
                q = P.new("q")
                return [f"{bind(kind)} {q}: {slot(P, kind)} = {call}"] + put(q + ".at")
            return out + [f"println({call})"] + (tail if out else [])
        fl = free_lines(P, how_free, Xf, P.lift)
        # A free the arena does not outlive stands on every path, once: the handle has no other end.
        if around == "branch" and P.lie:
            first, among, past, _ = P.lie
            return first + ["if g0"] + indent(among(fl)) + ["end"] + past
        if around == "branch":
            return ["if g0"] + indent(fl) + (["else"] + indent(fl) if over else []) + ["end"]
        if around == "branch_else":
            ol, oe = make(P, kind, "direct", K, K)
            return ["if g0"] + indent(fl) + ["else"] + indent(ol + put(oe) + (fl if over else [])) + ["end"]
        if around == "loop":
            if over:
                return ["loop"] + indent(fl + ["break"]) + ["end"]
            i = P.new("i")
            return [f"for {i} in 0 .. 2"] + indent(fl) + ["end"]
        if around == "closure":
            run1(P)
            return ["println(f$run1(fn(j: i64) -> i64"] + indent(fl) + ["    return j", "end))"]
        if around == "std_callback":
            # The free is in a closure that a function of std calls: to compare, to fold, to map, or on a pool's slot.
            v, i = P.new("cv"), P.new("i")
            ls = [f"mut {v}: Vec<i64> = Vec.new({K}, 2)", f"{v}.push(1)"]
            if kind == "vec" and P.pick("over", ["other", "itself"]) == "itself":
                ls = [f"mut {v}: Vec<i64> = {x}"]
            form = P.pick("std", ["sort", "fold", "map", "pool"])
            if form == "sort":
                return ls + [f"{v}.push(0)", f"Vec_sort(&{v}, fn(l: i64, r: i64) -> i64"] + indent(fl) + ["    return l - r", "end)"]
            if form == "fold":
                return ls + [f"println(Vec_fold<i64, i64>(&{v}, 0, fn(l: i64, r: i64) -> i64"] + indent(fl) + ["    return l + r", "end))"]
            if form == "map":
                return ls + [f"const {i}: Vec<i64> = Vec_map<i64, i64>(&{v}, fn(l: i64) -> i64"] + indent(fl) + ["    return l", "end)", f"println({i}.length)"]
            return [f"mut {v}: Pool<i64> = Pool.new({K}, 2)", f"const {i}: PoolKey<i64> = {v}.insert(1) ?? PoolKey_none<i64>()",
                    f"println(Pool_with<i64, i64>(&{v}, {i}, fn(l: *i64) -> i64"] + indent(fl) + ["    return 1", "end) ?? 0)"]
        if around == "match_arm":
            P.need("Sw", "union T$Sw\n    On(i64)\n    Off\nend")
            s = P.new("sw")
            return [f"const {s}: T$Sw = T$Sw.On(1)", f"match {s}", "    case T$Sw.On(j) =>", "        println(j)"] + indent(fl, 2) + \
                   (["    case T$Sw.Off =>"] + indent(fl, 2) if over else ["    case T$Sw.Off => println(0)"]) + ["end"]
        if around == "task":
            C, f = Carrier(P, P.lift), "f$" + step()
            return C.open + [C.start(f, [("*T$Hold" if how_free == "callee_holder" else "*Arena", arena_arg)])] + C.end(True)
        return fl

    copied = order == "copied_out"
    if copied:
        w = "T$Wrap" + LETTER[kind]
        P.need(w, f"@derive(Clone)\nstruct {w}\n    at: {t}\nend")

    def copy_out():
        y, c = P.new("w"), P.new("c")
        return [f"{bind(kind)} {y}: {w} = {w} {{ at: {x} }}", f"{bind(kind)} {c}: {w} = {y}.clone({K})"], c + ".at"

    def sibling():
        """The same making and freeing, of another value in another arena."""
        if beside == "other_freed_first":
            return [method(B if target == "a" else A, "reset()")] if not (target == "b" and scope) and not bound else []
        if beside != "same_calls_on_other" or scope or bound:
            return []
        nb = Names(P, B, A, K, None if beside_of is None else -beside_of)
        ls, e = make(P, kind, row["make"] if row["make"] not in BY_CLEANUP | {"ambient", "fstring_here"} else "direct", B, K)
        y = P.new("n")
        out = ls + [f"{bind(kind)} {y}: {t} = {e}"] + show(kind, y)
        if how_free not in OVER | BINDING | {"callee_holder"}:
            out += free_lines(P, how_free, B)
        return out + nb.lines

    def reseat():
        if beside != "reseated_name":
            return []
        return [f"{Xf} = {B if target == 'a' else A}"]

    copies = beside == "cleanup_copies"
    reads_at, x_ptr = x, ptr
    if copies:
        C = "T$Copy" + LETTER[kind]
        P.need(C, f"@derive(Destroy)\nstruct {C}\n    from: {ptr[0]}\n    to: *{S}\nend\n\nfn {C}_destroy(self: *{C})\n"
                  + "".join(f"    {l}\n" for l in through("self.from", kind, ptr)[0] + [f"self.to.at = {through('self.from', kind, ptr)[1]}"]) + "end")
        # In `with_end` the block's arena carries the cleanup, so the copy's slot stands outside.
        kl, ke = make(P, kind, "direct", K, K)
        setup += kl + [f"mut e: {S} = {S} {{ at: {ke} }}"]
        reads_at = "e.at"

    def register():
        if not copies:
            return []
        m = P.new("m")
        # The arena the cleanup is on is the other one, freed after the value's: what it copies is stale by then.
        on = B if target == "a" else A
        return [f"mut {m}: *{C} = {C}.allocTracked({on})", f"{m}.from = {ptr[1]}", f"{m}.to = &e"]

    def run_copy():
        # An arena of a scope has ended with it, and its cleanups ran there.
        return [method(B if target == "a" else A, "reset()")] if copies and not (scope and target == "b") else []

    # What F leaves in its caller's slot is read in the caller, or by F, through the slot: an arena of F's own is over in the
    # caller, so what the row does not free is read by F. (Which of the two is a way (`reader`) of a row of `kept` alone; a row
    # of the word's other values says it by itself.)
    reader = lambda: P.pick("reader", READER) if word == "kept" else READER[zlib.crc32(str(sorted(row.items())).encode()) % 2]
    here = keep == "caller_slot" and (leaves and (target == "b" or order in ("remade", "apart")) or word != "none" and reader() == "here")
    in_caller = keep in ("caller_slot", "returned") and not here
    read_x = {"caller_slot": "c.at", "returned": "c"}[keep] if in_caller else reads_at
    if copies and in_caller:
        in_caller, read_x = False, reads_at
    KR = "&k" if in_caller else K

    def reading(x, ptr=None, K=K, at=None):
        """read() by the row, the last one asked for: a carrier the caller makes for one that is dropped goes with it."""
        P.lifted[:] = [c for c in P.lifted if c not in asked]
        n = len(P.lifted)
        out = read(P, kind, row["read"], x, K, ptr, at, P.lift and not in_caller)
        asked[:] = P.lifted[n:]
        return out
    asked = []
    was, P.spare = P.spare, ("&k" if leaves else OB) if in_caller else P.spare
    if in_caller:
        x_ptr = (f"*{S if keep == 'caller_slot' else t}", "&c")
    # In `earlier_turn` the reader is on an arena of its own, or on the one that is freed, which waits for it or runs it.
    if around == "earlier_turn" and row["carrier"] in ("own", "by_callee", "by_generic") and P.pick("turn", ["own", "freed"]) == "freed":
        P.on = Xf
    # What holds the value while the free runs; C itself reads what a `ptr` leads to where the row says that C reads.
    W, cw = (Held(P, kind, row["carry"]), P.new("cw")) if row["carry"] in HELD else (None, None)
    by_c = row["carry"] == "as_void" and row["read"] == "c"
    pre, post = ([], []) if together or unread or around in ("kept_on", "between_frees") else reading(read_x, x_ptr, KR, at)
    P.on = None
    P.spare = was
    if by_c and post:
        c_decl(P, "deep", "lcv_deep", "(p: ptr) -> i64", "@writes(none) @keeps(none) @frees(none)\n")
        post = [f"println(f$c_deep({cw}.v))"]
    if in_caller:                     # both steps stand in the caller, after the call
        pre, post = [], pre + post

    def bound_block():
        """The block, the statement or the frame whose end is the end of a binding, with the binding's address kept."""
        V, L = VALUE[kind], LETTER[kind]
        base = {"vec_object": "object"}.get(kind, kind)
        on = ", on: true" if P.flag else ""
        lit = lambda b: {"object": f'T$Node {{ v: 7, s: "te"{on} }}', "holder": f"T$Keep {{ v: 7, ar: {b}{on} }}", "number": "7"}[base]

        # What holds the address while its binding ends is made outside, and given it where the binding is.
        H = W if W is not None and W.late else None
        zl, cz = blank(P, kind, K) if W is not None else ([], None)

        def held(e, k, z, store):
            """The lines that store @e in what holds it, and where it is taken out before the end, that @store it."""
            ls, w = W.wrap(e, k, z)
            return ls + ([f"{cw} = {w}"] if H is not None else [f"mut {cw}: {W.type} = {w}"] + taken(z, store))

        def around_it(lines):
            return zl + lines if H is None else zl + [f"mut {cw}: {H.type} = {H.empty(K, cz)}"] + lines + taken(cz)

        def keep(z, k=K, store=None):
            """The lines that store the address of @z, or of a copy of it made in @k."""
            ls, e = [], z if z.endswith(")") else f"&{z}"
            if copied and base == "number":
                y = P.new("y")
                ls, e = [f"mut {y}: *T$Node = T$Node.alloc({k})", f"{y}.v = {z}"], f"&{y}.v"
            elif copied:
                y = P.new("y")
                ls, e = [f"mut {y}: {TYPE[base]} = {V}.alloc({k})", f"*{y} = {z}" if not z.endswith(")") else f"{y}.v = {z}.v"], y
            if kind == "vec_object":
                v = P.new("v")
                ls, e = ls + [f"mut {v}: {t} = Vec.new({k}, 1)", f"{v}.push({e})"], v
            return ls + (store or (put if W is None else lambda e: held(e, k, cz, put)))(e)
        def leaves(k):
            """What stores an address in a frame, or what holds it, through the pointer `p`, with the arena @k at hand."""
            inner, z0 = blank(P, kind, k) if W is not None else ([], None)
            out = lambda e: [f"*p = {e}"]

            def leave(e):
                if W is None or H is None:
                    return inner + (out(e) if W is None else held(e, k, z0, out))
                ls, w = H.wrap(e, k, z0)
                return inner + ls + out(w)
            return leave
        z = P.new("z")
        if how_free in ("arm_end", "if_const_end"):
            P.need("res", f"fn f$res(b: *Arena) -> Result<{V}>\n    return Ok({lit('b')})\nend")
            if how_free == "if_const_end":
                return around_it([f"if const Ok({z}) = f$res({B})"] + indent(keep(z)) + ["end"])
            if P.pick("arm", ["result", "union"]) == "result":
                return around_it([f"match f$res({B})", f"    case Ok({z}) =>"] + indent(keep(z), 2) + ["    case Error(e) =>", "        println(e)", "end"])
            u = P.new("u")
            P.need("Pk", f"union T$Pk\n    Some({V})\n    None\nend")
            return around_it([f"const {u}: T$Pk = T$Pk.Some({lit(B)})", f"match {u}", f"    case T$Pk.Some({z}) =>"] + indent(keep(z), 2) + ["    case T$Pk.None =>", "        println(0)", "end"])
        if how_free == "loop_var_end":
            return around_it([f"for {z} in 1 .. 3"] + indent(keep(z)) + ["end"])
        if how_free == "block_end":
            return around_it([P.pick("block", [f"if {method(B, 'footprint()')} >= 0", f"for {P.new('i')} in 0 .. 2"])] + indent([f"mut {z}: {V} = {lit(B)}"] + keep(z)) + ["end"])
        if how_free == "temporary_end":
            P.need("me", f"fn {V}_me(self: *{V}) -> *{V}\n    return self\nend")
            P.need("val", f"fn f$val(b: *Arena) -> {V}\n    return {lit('b')}\nend")
            return around_it(keep(f"f$val({B}).me()"))
        # The frame of a function that is done: std's, a local of it, or the parameter it was handed by value.
        own = how_free == "frame_end"
        by_std = how_free == "std_frame_end"
        if not by_std:
            P.need("loc", f"fn f$loc(p: *{t if H is None else H.type}, k: *Arena, b: *Arena{'' if own else f', z: {V}'})\n" + (f"    mut z: {V} = {lit('b')}\n" if own else "")
                   + "".join(f"    {l}\n" for l in keep("z", "k", leaves("k"))) + "end")
        call = lambda to: std_calls(P, kind, V, lit, H, to, K, B, keep, leaves) if by_std else [f"f$loc(&{to}, {K}, {B}{'' if own else ', ' + lit(B)})"]
        if H is not None:
            return around_it(call(cw))
        ls, e = make(P, kind, "direct", K, K)
        return ls + [f"mut {z}: {t} = {e}"] + call(z) + put(z)

    def own_open(k):
        """The lines that make the arena the sentence frees, by what holds its handle."""
        if row["owner"] == "returned":
            P.need("one", "fn f$one() -> Arena\n    return Arena.new(1024)\nend")
            return ["mut a: Arena = f$one()"]
        if row["owner"] == "pair_field":
            return [f"mut own: T$Two = {two(P)}"]
        if row["owner"] == "heap_field":
            by = P.pick("heap", heaps)
            if by == "left_by_callee":
                return [f"mut own: *T$Own = {left_in(P)}({k})"]
            if by == "resource":
                P.need("Own", "resource T$Own\n    a: Arena\n    n: i64\nend\n\nimplement Disposable for T$Own\n    fn close(self: *T$Own)\n        println(self.n)\n    end\nend")
                return [f"mut own: *T$Own = T$Own_newTracked({k})", "own.a = Arena.new(1024)"]
            P.need("Own", "struct T$Own\n    a: Arena\nend")
            return [f"mut own: *T$Own = T$Own.alloc({k})", "own.a = Arena.new(1024)"]
        return ["mut a = Arena.new(1024)"]
    own_ends = ["defer own.a.destroy()", "defer own.b.destroy()"] if row["owner"] == "pair_field" else [f"defer {OA[1:]}.destroy()"]
    if left:
        own_ends = []
    body = []
    if row["carrier"] != "own" and not (how_free in ("cleanup",) or early_run or around in ONE_RUN or around == "task" or row["read"] in ("cleanup", "task", "task_gated", "task_address", "task_sends")):
        # No cleanup and no task is the sentence's own: one that has nothing to do with it stands there.
        P.need("By", "@derive(Destroy)\nstruct T$By\n    n: i64\nend\n\nfn T$By_destroy(self: *T$By)\n    println(self.n)\nend")
        by = Carrier(P, P.lift)
        by_open, by_end = by.open + by.reg("T$By", [("n", "i64", "3")]), by.end()
    else:
        by_open, by_end = [], []
    if bound:
        body += setup + nlines + k_lines + init(k_expr) + bound_block() + ([] if in_caller else pre + post) + (["return x"] if keep == "returned" else [])
    elif scope:
        body += setup + k_lines + init(k_expr)
        inside = nlines + register() + made(put) + sibling()
        if order == "freed_twice":
            inside += [method(A, "reset()")] + made(put)
        if how_free == "with_end":
            if copied:
                cl, cx = copy_out()
                # The copy leaves the block in a slot made outside it.
                S2 = slot(P, kind)
                kl, ke = make(P, kind, "direct", K, K)
                body += kl + [f"mut z: {S2} = {S2} {{ at: {ke} }}"]
                inside += cl + [f"z.at = {cx}"]
                pre, post = reading("z.at", (f"*{S2}", "&z"), at="&z.at")
            if "before" in row["read"] or row["read"] in ("raw_part", "task_gated"):
                names_out = re.match(r"const (\w+): (.*?) = (.*)", pre[-1])
                if names_out and row["read"] != "task_gated":
                    inside, pre = inside, pre   # the part is taken outside, where the place still reads: after the end
            body += ["with arena(1024) as a"] + indent(inside) + ["end"]
        elif how_free == "turn_end":
            i = P.new("i")
            if copied:
                cl, cx = copy_out()
                inside += cl + put(cx)
            body += [f"for {i} in 0 .. 2"] + indent(own_open("&k") + own_ends + inside) + ["end"]
        else:
            # The scope is a function of its own, which owns the arena and leaves the value in the caller's place.
            fk = [l.replace("&k", "k").replace("&b", "b") for l in inside]
            if copied:
                cl, cx = copy_out()
                fk += [l.replace("&k", "k") for l in cl] + put(cx)
            sig, args, ret, rt, tail, call = ["k: *Arena", "b: *Arena", "g0: bool", "g1: bool"], ["&k", "&b", "g0", "g1"], [], "", [], "%s"
            if keep in ("field", "heap", "nested", "generic"):
                sig.append(f"p: {ptr[0]}")
                args.append(ptr[1])
                fk = [re.sub(r"(?<![\w.])" + re.escape(x) + r"(?!\w)", "p.at", l) for l in fk]
            elif keep == "element":
                sig.append(f"p: *Vec<{t}>")
                args.append("&vs")
                fk = [re.sub(r"(?<![\w.])vs\b", "p", l) for l in fk]
            elif keep == "map_value":
                sig.append(f"p: *HashMap<i64, {t}>")
                args.append("&ms")
                fk = [re.sub(r"&ms\b", "p", l) for l in fk]
                fk = [re.sub(r"(?<![\w.])ms\b", "p", l) for l in fk]
            elif keep == "as_number":
                sig += [f"{n}: {ty}" for n, ty in numbers]
                args += [n for n, _ in numbers]
            elif keep not in ("c", "c_slot"):
                rt, ret, call = f" -> {t}", ["return x"], "x = %s"
                fk = [l.replace(f"mut x: {t}", "x") for l in fk]
                kl, ke = make(P, kind, "direct", "k", "k")
                kl = [l.replace("&b", "b") for l in kl]
                fk = kl + [f"mut x: {t} = {ke}"] + fk
            if sink:
                body += sink[1]
                sig.append(sink[2])
                args.append("&wc")
            P.need("own", f"fn f$own({', '.join(sig)}){rt}\n"
                          + "".join(f"    {l}\n" for l in worded(own_open("k") + (own_ends if how_free != "frame_left" else []) + fk) + ret) + "end")
            body += [call % f"f$own({', '.join(args)})"]
        body += pre + run_copy() + post
    else:
        head = setup + nlines + early_twin()
        if around in OPERAND:
            ls, e = value()
            st = f"f${step()}({arena_arg})"
            if around == "in_argument":
                key = "keep1" + LETTER[kind]
                P.need(key, f"fn f${key}(v: {t}, n: i64) -> {t}\n    println(n)\n    return v\nend")
                body += head + ls + sibling() + reseat() + init(f"f${key}({e}, {st})")
            elif around == "in_literal":
                W = "T$Pair" + LETTER[kind]
                P.need(W, f"struct {W}\n    at: {t}\n    n: i64\nend")
                q = P.new("q")
                body += head + ls + sibling() + reseat() + [f"{bind(kind)} {q}: {W} = {W} {{ at: {e}, n: {st} }}", f"println({q}.n)"] + init(q + ".at")
            else:
                # The f-string is built in the arena of the function it is in, and frees it while it is built.
                key = P.new("fsw")
                fa = "h: *T$Hold" if how_free == "callee_holder" else "z: *Arena"
                P.need(key, f'fn f${key}(a: *Arena, {fa}) -> string\n    return f"tex{{{st.split("(")[0]}({fa[0]})}}"\nend')
                e = f"f${key}({Xm}, {arena_arg})"
                q = P.new("s")
                e2 = {"string": q, "raw": q + ".data", "union": f"T$Opt.Some({q})", "result": q + "r"}[kind]
                extra = [f"const {q}r: Result<string> = Ok({q})"] if kind == "result" else []
                body += head + sibling() + reseat() + [f"const {q}: string = {e}"] + extra + init(e2)
            body += ([] if in_caller else pre + post) + (["return x"] if keep == "returned" else [])
        elif around == "earlier_turn":
            i, z, last, m = P.new("i"), P.new("z"), P.new("la"), P.new("m")
            ls, e = value()
            turn = put(z) + ls + [f"{bind(kind)} {m}: {t} = {e}"] + pre + put(last) + post + [f"{last} = {m}"] + free_lines(P, how_free, Xf)
            body += head + k_lines + init(k_expr) + [f"{bind(kind)} {z}: {t} = {x}", f"mut {last}: {t} = {z}", f"for {i} in 0 .. 3"] + indent(turn) + ["end"] + put(z)
            post = []
        elif around == "kept_on":
            i, z, on, q = P.new("i"), P.new("z"), P.new("dn"), P.new("q")
            by, N, f = P.pick("keeps", KEEPS), "T$Kp" + LETTER[kind], f"f$keeps{LETTER[kind]}"
            was, P.spare = P.spare, "b"
            ls, e = make(P, kind, row["make"], "h", "k")
            P.spare = was
            P.need(N, f"@derive(Destroy)\nstruct {N}\n    at: {t}\nend\n\nfn {N}_destroy(self: *{N})\n" + "".join(f"    {l}\n" for l in (show(kind, "self.at") if row["read"] == "cleanup" else read(P, kind, row["read"], "self.at", None)[1])) + "end")
            keeps = [f"mut m: *{N} = {N}.allocTracked({'o' if by == 'on_another' else 'h'})", "m.at = w"]
            if by == "on_a_path":
                keeps = ["if n > 0"] + indent(keeps) + ["end"]
            made_it = ls + [f"{bind(kind)} y: {t} = {e}"]
            P.need(f, f"fn {f}(h: *Arena, k: *Arena, b: *Arena, o: *Arena, w: {t}, n: i64) -> {t}\n" + "".join(f"    {l}\n" for l in (made_it + keeps if by == "made_first" else keeps + made_it)) + "    return y\nend")
            call = f"{f}({Xm}, {K}, {B}, &{on}, {x}, {i} + 1)"
            turn = [f"{bind(kind)} {q}: {t} = {call}"] + put(q) if by == "second_name" else ["if %s >= 0" % i] + indent(put(call)) + ["end"] if by == "call_on_a_path" else put(call)
            fl = free_lines(P, how_free, Xf)
            turn = turn + fl if by == "after" else fl + turn
            body += head + k_lines + init(k_expr) + [f"mut {on} = Arena.new(1024)", f"defer {on}.destroy()", f"{bind(kind)} {z}: {t} = {x}"]
            body += [f"for {i} in 0 .. 5"] + indent(turn + [f"{on}.reset()"] * (by == "on_another")) + ["end"] + put(z)
        elif around == "between_frees":
            by, S, N, f, w = P.pick("between", BETWEEN), slot(P, kind), "T$Bt" + LETTER[kind], f"f$bt{LETTER[kind]}", P.new("w")
            zl, z = blank(P, kind, K)
            made_it = zl + [f"mut {w}: *{S} = {S}.alloc({K})", f"{w}.at = {z}"]
            T, at = S, "self.of.at"
            if by == "in_a_holder":
                T, at = "T$Bh" + LETTER[kind], "self.of.of.at"
                P.need(T, f"struct {T}\n    n: i64\n    of: *{S}\nend")
                made_it += [f"mut h_{w}: *{T} = {T}.alloc({K})", f"h_{w}.of = {w}"]
            P.need(N, f"@derive(Destroy)\nstruct {N}\n    of: *{T}\nend\n\nfn {N}_destroy(self: *{N})\n" + "".join(f"    {l}\n" for l in (show(kind, at) if row["read"] == "cleanup" else read(P, kind, row["read"], at, None)[1])) + "end")
            fl = free_lines(P, how_free, "a")
            fl = ["if n > 0"] + indent(fl) + ["end"] if by == "on_a_path" else fl
            store = [f"mut t: *{S} = {S}.alloc(k)", "o.of = t", "t.at = v"] if by == "in_a_holder" else ["o.at = v"]
            if by == "past_one_not_taken":        # (In a callee that frees too, the store is judged with that free.)
                store = []
            P.need(f, f"fn {f}(k: *Arena, o: *{T}, v: {t}, a: *Arena, n: i64) -> i64\n" + "".join(f"    {l}\n" for l in store + fl) + "    return n\nend")
            body += head + (k_lines + init(k_expr) + made(put) if early else made(init)) + free_lines(P, how_free, Xf) + made_it
            o = "h_" * (by == "in_a_holder") + w
            body += [f"mut m_{w}: *{N} = {N}.allocTracked({Xm})", f"m_{w}.of = {o}"]
            if by == "past_one_not_taken":
                nt = P.new("nt")
                body += [f"mut {nt}: i64 = 1", f"if {nt} > 5"] + indent(free_lines(P, how_free, Xf)) + ["end", f"{w}.at = {x}"]
            body += [f"println({f}({K}, {o}, {x}, {Xf}, 1))"]
        elif around == "late_name":
            i, z, last, m, late, on = (P.new(n) for n in ("i", "z", "la", "m", "lt", "dn"))
            by = P.pick("late", LATE)
            ls, e = value()
            if by == "name":
                X, named, then = late, [f"mut {late}: *Arena = &{on}"], [f"{late} = {Xf}"]
            elif by == "two_turns":
                X, named, then = late, [f"mut {late}: *Arena = &{on}", f"mut {late}_b: *Arena = &{on}"], [f"{late} = {late}_b", f"{late}_b = {Xf}"]
            else:
                hold(P)
                X, named, then = late + ".ar", [f"mut {late}: T$Hold = T$Hold {{ ar: &{on} }}"], [f"{late}.ar = {Xf}"]
                if by == "by_callee":
                    P.need("knows", "fn f$knows(h: *T$Hold, a: *Arena)\n    h.ar = a\nend")
                    then = [f"f$knows(&{late}, {Xf})"]
            turn = put(last) + ls + [f"{bind(kind)} {m}: {t} = {e}"] + post + [f"{last} = {m}"] + free_lines(P, how_free, X) + then
            body += head + k_lines + init(k_expr) + [f"mut {on} = Arena.new(64)", f"defer {on}.destroy()", f"{bind(kind)} {z}: {t} = {x}", f"mut {last}: {t} = {z}"] + named + pre
            body += [f"for {i} in 0 .. 5"] + indent(turn) + ["end"] + put(z)
            post = []
        elif order == "stored_late":
            y = P.new("y")
            ls, e = value()
            body += head + k_lines + init(k_expr) + ls + [f"{bind(kind)} {y}: {t} = {e}"] + sibling() + reseat() + pre + freed() + put(y) + post
        elif around == "loop_back":
            i = P.new("i")
            body += head + (k_lines + init(k_expr) + made(put) if lodged or mine == "handed_on" else made(init)) + sibling() + pre
            fl = free_lines(P, how_free, Xf)
            turn = post + reseat() + ([f"if {i} == 0"] + indent(fl) + ["end"] if over else fl)
            if order == "remade":
                turn += made(put)
            body += [f"for {i} in 0 .. 2"] + indent(turn) + ["end"]
        else:
            body += head
            if keep == "caller_slot" or not early:
                body += made(init)
            else:
                body += k_lines + init(k_expr) + made(put)
            if beside == "rewired":
                body += rewired(P, kind, x, K, put)
            body += register() + sibling() + reseat()
            if together:
                cl, cx = copy_out() if copied else ([], x)
                body += cl + (twin() if around not in ONE_RUN else []) + both(cx)
                pre = post = []
            elif order == "read_first":
                if in_caller:
                    in_caller = False
                    p1, p2 = reading(x, ptr)
                    in_caller = True
                    body += p1 + p2 + freed()
                    post = []
                else:
                    body += pre + post + freed()
                    post = []
            elif order == "copied_out":
                cl, cx = copy_out()
                body += cl
                fr = freed()
                if in_caller or keep in ("returned",):
                    body += fr + put(cx)
                    body += pre if not in_caller else []
                else:
                    pre, post = reading(cx, None if row["read"] != "cleanup" else ptr, at="&" + cx)
                    if row["read"] == "cleanup":
                        body += pre + fr + put(cx)
                    else:
                        body += pre + fr
            elif order == "apart":
                fr = freed()
                if in_caller:
                    ol, oe = make(P, kind, "direct", K, K)
                    body += ["if g0"] + indent(fr + ol + put(oe)) + ["end"]
                else:
                    held_back = row["read"] in ("task_gated", "cleanup")
                    first, fr, unfreed = told(P, "condition" if held_back else P.pick("told", TOLD), fr)
                    body += pre + first + ["if g0"] + indent(fr) + ["end"]
                    post = post if held_back else [f"if {unfreed}"] + indent(post) + ["end"]
            else:
                if order != "remade" and not in_caller:
                    body += pre
                if around == "branch" and order == "stale" and beside == "nothing" and how_free not in OVER and not in_caller and post and row["read"] not in LATE_READS:
                    way = P.pick("lies", LIES)
                    P.lie = lied(P, way) if way != "nothing" else None
                body += freed()
                if P.lie:
                    post = [f"if {P.lie[3]}"] + indent(post) + ["end"]
                if order in ("remade", "freed_twice"):
                    body += made(put)
                    if order == "remade" and not in_caller:
                        body += pre
                    if order == "freed_twice":
                        body += free_lines(P, how_free if how_free not in OVER | BINDING else "reset", Xf)
            body += run_copy()
            if not in_caller:
                body += post
            if keep == "returned":
                body += ["return x"]

    # What runs past the free in a function that never returns runs in its last loop.
    if host == "no_return":
        tail = len(post) if post and body[-len(post):] == post else 0
        last = P.pick("last", [tail, 0])
        body = body[:len(body) - last] + ["loop"] + indent((body[-last:] if last else []) + ["exit(0)"]) + ["end"]

    # The entry: the arenas, the call of the function the scenario is in, the caller's read, the ends.
    has_a = not (scope or host in ("with_block", "by_value", "case_row"))
    arenas = ["mut k = Arena.new(1024)"] + (own_open(K if leaves else "&k") if has_a else []) + (["mut b = Arena.new(1024)"] if OB == "&b" else [])
    def end_of(X, which):
        """The end of an arena the sentence has not ended, or has on one path only."""
        if which in ended:
            return ["if not g0", f"    {X[1:]}.destroy()", "end"] if order == "apart" else []
        return [X[1:] + ".destroy()"]
    ends = (end_of(OA, "a") if has_a and not left else []) + end_of(OB, "the caller's b" if holds_b else "b") + ["k.destroy()"]
    if early_run and not early_run.lifted:
        over = [o + ".destroy()" for o in early_run.over] if row["ends"] != "left" else []
        if host == "with_block":
            body += over
        else:
            ends = over + ends
    for_caller = [l for ls, _, _ in P.lifted for l in ls]
    ends = [o + ".destroy()" for _, _, c in P.lifted for o in c.over] + ends
    if row["ends"] == "left":
        ends = []
    if row["ends"] == "deferred":
        own = [e for e in ends if e.split(".destroy")[0] in ("k", "a", "b", OA[1:], OB[1:])]
        ends = [e for e in ends if e not in own]
        arenas += ["defer " + e for e in own[::-1]]
    sig, args = ["k: *Arena", "a: *Arena", "b: *Arena", "g0: bool", "g1: bool"], ["&k", OA, OB, "g0", "g1"]
    if host == "by_value":
        P.need("OwnH", "struct T$OwnH\n    a: Arena\n" + "    b: Arena\n" * holds_b + "    n: i64\nend")
        sig[1], args[1] = "hb: T$OwnH", "T$OwnH { a: Arena.new(1024), " + "b: Arena.new(1024), " * holds_b + "n: 1 }"
        by_end = by_end + (end_of(A, "a") + (end_of(B, "b") if holds_b else []) if row["ends"] != "left" else [])
    for _, (n, ty, arg), _ in P.lifted:
        sig.append(f"{n}: {ty}")
        args.append(arg)
    last = body[-1:] if body[-1:] == ["return x"] else []
    body = by_open + body[:len(body) - len(last)] + (by_end if host != "no_return" else []) + last
    if param or host == "by_value":
        rt, out, P.spare = "", [], OB
        if keep == "caller_slot":
            kl, ke = make(P, kind, "direct", "&k", "&k")
            out = kl + [f"mut c: {S} = {S} {{ at: {ke} }}"]
            sig.append(f"o: *{S}")
            args.append("&c")
        if host in GIVEN:
            P.named = False
            vl, ve = make(P, kind, row["make"], OA, "&k")
            if "f$c_fill" in "\n".join(body):
                # The function hands it to C that says it writes it, which a `const` is not handed to.
                vl, ve = vl + [f"mut fv: {t} = {ve}"], "fv"
            out += vl
            sig.append(f"v0: {t}")
            args.append(ve)
        if sink:
            out += sink[1]
            sig.append(sink[2])
            args.append("&wc")
        if host == "wide":
            sig, args = [WIDE_PARAMS] + sig, [WIDE_ARGS] + args
        call = f"f$host({', '.join(args)})"
        if keep == "returned":
            # A Result bound and never read is refused (E_UNUSED_RESULT): one read before the free alone is dropped.
            dropped = t.startswith("Result<") and not (in_caller and re.search(r"\bc\b", "\n".join(post)))
            rt, call = f" -> {t}", f"_ = {call}" if dropped else f"const c: {t} = {call}"
        P.need("host", f"fn f$host({', '.join(sig)}){rt}\n" + "".join(f"    {l}\n" for l in worded(body)) + "end")
        body = for_caller + before_call + out + [call] + (post if in_caller else [])
    elif host == "with_block" and not scope:
        body = ["with arena(1024) as a"] + indent(body) + ["end"]
    P.body = arenas + body + ends
    if host == "owner_called":
        sig, args, out, end = ["g0: bool", "g1: bool"], ["g0", "g1"], [], []
        if leaves:
            # The arena of all else, and the slot, are the caller's.
            its = {"mut k = Arena.new(1024)", "defer k.destroy()", "k.destroy()"}
            was, P.spare = P.spare, "&k"
            kl, ke = make(P, kind, "direct", "&k", "&k")
            P.spare = was
            out, end = ["mut k = Arena.new(1024)"] + kl + [f"mut c: {S} = {S} {{ at: {ke} }}"], (post if in_caller else []) + ["k.destroy()"] * (row["ends"] != "left")
            sig, args, P.body = ["k: *Arena", f"o: *{S}"] + sig, ["&k", "&c"] + args, [l for l in P.body if l not in its]
        if sink:
            out, sig, args = out + sink[1], sig + [sink[2]], args + ["&wc"]
        P.need("host", f"fn f$host({', '.join(sig)})\n" + "".join(f"    {l}\n" for l in worded(P.body)) + "end")
        P.body = out + [f"f$host({', '.join(args)})"] + end
    elif host != "case_row":
        P.body = worded(P.body)
    if row["ends"] == "by_runtime":
        how = P.pick("ended", ENDED)
        P.body += ended_twice(P, how, other)
        if how.startswith("test_"):
            used = [g for g in ("g0", "g1") if re.search(rf"\b{g}\b", "\n".join(P.body))]
            P.need("T$Ways", "struct T$Ways\n    g0: bool\n    g1: bool\nend")
            P.body = [f"const {g}: bool = case.{g}" for g in used] + P.body
            both_ways = [["false", "true"] if g in used else ["false"] for g in ("g0", "g1")]
            P.cases = [f"T$Ways {{ g0: {x}, g1: {y} }}," for y in both_ways[1] for x in both_ways[0]]
    if host == "case_row":
        # The test's own arena is the one that is freed. The others are there only when something is made in them.
        body = worded(body)
        R, text = "T$Row" + LETTER[kind], "\n".join(body)
        P.body = [l for l in arenas if re.search(rf"&?\b{l.split()[1]}\b", text)] + body
        P.body += [e for e in ends if any(re.match(rf"mut {re.split(r'[.]', e)[0]}\b", l) for l in P.body)]
        P.body = [f"const {g}: bool = case.{g}" for g in ("g0", "g1") if re.search(rf"\b{g}\b", text)] + P.body
        P.spare, P.named = "a", False
        ls, e = make(P, kind, row["make"], "a", "a")
        P.need(R, f"struct {R}\n    at: {t}\n    ar: *Arena\n    g0: bool\n    g1: bool\nend")
        P.need("row", f"fn f$row(a: *Arena) -> {t}\n" + "".join(f"    {l}\n" for l in ls) + f"    return {e}\nend")
        both_ways = [["false", "true"] if re.search(rf"\b{g}\b", text) else ["false"] for g in ("g0", "g1")]
        P.cases = [f"{R} {{ at: f$row(ambient), ar: ambient, g0: {x}, g1: {y} }}," for y in both_ways[1] for x in both_ways[0]]
    return P


# A function of more parameters than a byte counts: the ones the sentence uses come after these.
WIDE_PARAMS, WIDE_ARGS = ", ".join(f"n{i}: i64" for i in range(256)), ", ".join(["0"] * 256)


# ── The soup ────────────────────────────────────────────────────────────────
# Each program draws one to four of these; a statement only some feature allows is drawn when it is on.
SOUP_FEATURES = ["links", "held_arenas", "arena_vec", "alias", "heap_slots", "cleanups", "calls", "recursion", "loop", "branch", "closure",
                 "containers", "derived_clone", "fstring", "c", "with_block", "channel", "literal", "turn_arena",
                 "conditions", "errors", "no_return", "returned_pair", "derived_frees"]
CLEANUPS = ["copies", "copies_text", "makes", "frees", "reads"]


def derived_free(P, X, k, r):
    """A struct turned into text, one of whose members frees the arena it names as it is shown: by its derived helper
    here, or by a function that calls a helper (HELPED), as @r picks."""
    way = r.choice(HELPED)
    P.tags.add("helped=" + way)
    if way != "derived":
        return [f"{helped(P, way)}({X})"]
    P.need("Shown", "struct T$Wipe\n    ar: *Arena\nend\n\nfn T$Wipe_toString(self: *T$Wipe, arena: *Arena) -> string\n    self.ar.reset()\n    return \"w\"\nend\n\n"
                    "@derive(Show)\nstruct T$Shown\n    i: T$Wipe\n    n: i64\nend")
    w = P.new("w")
    return [f"const {w}: T$Shown = T$Shown {{ i: T$Wipe {{ ar: {X} }}, n: 1 }}", f"println(T$Shown_toString(&{w}, {k}).length > 0)"]


def paired(P):
    """The entry's arenas `a` and `b` made the two fields of one struct that a callee returns."""
    made, out = two(P), []
    for l in P.body:
        if l == "mut a = Arena.new(1024)":
            l = f"mut own: T$Two = {made}"
        elif l == "mut b = Arena.new(1024)":
            continue
        l = re.sub(r"&([ab])\b(?!\.)", r"&own.\1", l)
        out.append(re.sub(r"(?<![\w.&$])([ab])\.(?=reset\(|destroy\()", r"own.\1.", l))
    P.body = out


class Soup:
    def __init__(self, rng):
        self.r, self.P = rng, Program()
        r = rng
        self.on = set(r.sample(SOUP_FEATURES, r.choice([1, 2, 2, 3, 3, 4])))
        self.P.tags = {"soup=" + f for f in self.on}
        # The fields a node has are the ones a feature uses.
        fs = ["    v: i64", "    s: string"] + (["    nx: *T$Node"] if "links" in self.on else []) + (["    ar: *Arena"] if "held_arenas" in self.on else []) + (["    on: bool"] if "conditions" in self.on else [])
        dc = "@derive(Clone)\n" if "derived_clone" in self.on else ""
        self.P.need("Node", dc + "struct T$Node\n" + "\n".join(fs) + "\nend")
        self.P.need("Slot", dc + "struct T$Slot\n    at: *T$Node\n    t: string\nend")
        self.classes = []
        if "cleanups" in self.on:
            for i in range(r.choice([1, 2])):
                self.cleanup(i)
        self.funcs = []
        if "calls" in self.on or "recursion" in self.on:
            for i in range(r.choice([1, 1, 2])):
                self.function(i)

    def cleanup(self, i):
        what = self.r.choice(CLEANUPS)
        self.P.tags.add("cleanup=" + what)
        n = f"T$M{i}"
        do = {"copies": ["self.to.at = self.from.at"], "copies_text": ["self.to.t = self.from.t"],
              "makes": None, "frees": ["self.home.reset()"], "reads": ["println(self.from.at.v)"]}[what]
        if do is None:
            do = self.node("self.home", "self.from.at" if "links" in self.on else None, "self.home")
            do = do[0] + [f"self.to.at = {do[1]}"]
        self.P.need(n, f"@derive(Destroy)\nstruct {n}\n    to: *T$Slot\n    from: *T$Slot\n    home: *Arena\nend\n\nfn {n}_destroy(self: *{n})\n"
                       + "".join(f"    {l}\n" for l in do) + "end")
        self.classes.append(n)

    def node(self, A, nx=None, ar=None):
        """(lines, expression) of a fresh node with every field set."""
        y = self.P.new("y")
        ls = [f"mut {y}: *T$Node = T$Node.alloc({A})", f'{y}.s = "lit"']
        if "links" in self.on:
            ls.append(f"{y}.nx = {nx or y}")
        if "held_arenas" in self.on:
            ls.append(f"{y}.ar = {ar or A}")
        if "conditions" in self.on:
            ls.append(f"{y}.on = true")
        return ls, y

    def function(self, i):
        r = self.r
        ret = r.choice(["", "", "node", "text"])
        env = dict(arenas=["a", "b"], reset=["a", "b"], nodes=["n"], local=["m"], slots=[("p", "p"), ("q", "q")], text=["s"], ltext=["u"], vn=[], vs=[],
                   count="i", depth=1, fn=i, arena_vecs=[], guards=[])
        body = ["mut m: *T$Node = n", "mut u: string = s"]
        env["nodes"].append("m")
        env["text"].append("u")
        if "recursion" in self.on:
            body.append("if i <= 0 return%s end" % {"": "", "node": " m", "text": " u"}[ret])
        self.funcs.append((i, ret))
        bl = self.block(env, r.choice([1, 2, 2, 3]))
        if r.random() < 0.6:
            fr = self.free(env)
            if r.random() < 0.35 and len(fr) == 1 and fr[0].endswith(".reset()"):
                bl.insert(0, ["defer " + fr[0]])
            else:
                bl.insert(r.randint(0, len(bl)), fr)
        ls = [l for s in bl for l in s]
        ls += {"": [], "node": ["return " + r.choice(["m", "n", "p.at"])], "text": ["return " + r.choice(["u", "s", "p.t"])]}[ret]
        rt = {"": "", "node": " -> *T$Node", "text": " -> string"}[ret]
        self.P.need(f"fn{i}", f"fn f$go{i}(p: *T$Slot, q: *T$Slot, n: *T$Node, s: string, a: *Arena, b: *Arena, i: i64){rt}\n"
                              + "".join(f"    {l}\n" for l in body + ls) + "end")

    # Expressions over what is in scope.
    def arena(self, env):
        r = self.r
        c = [lambda: r.choice(env["arenas"])] * 3
        if "held_arenas" in self.on:
            c += [lambda: r.choice(env["nodes"]) + ".ar", lambda: r.choice(env["slots"])[0] + ".at.ar"]
        if env["arena_vecs"]:
            c += [lambda: f"{r.choice(env['arena_vecs'])}[{r.choice([0, 1])}]"]
        return r.choice(c)()

    def nodex(self, env):
        r = self.r
        c = [lambda: r.choice(env["nodes"])] * 2 + [lambda: r.choice(env["slots"])[0] + ".at"] * 2
        if "links" in self.on:
            c += [lambda: r.choice(env["nodes"]) + ".nx"]
        if env["vn"]:
            c += [lambda: f"{r.choice(env['vn'])}[{r.choice([0, 1])}]"]
        return r.choice(c)()

    def textx(self, env):
        r = self.r
        c = [lambda: r.choice(env["text"])] * 2 + [lambda: r.choice(env["slots"])[0] + ".t", lambda: r.choice(env["nodes"]) + ".s"]
        if env["vs"]:
            c += [lambda: f"{r.choice(env['vs'])}[{r.choice([0, 1])}]"]
        return r.choice(c)()

    def node_place(self, env):
        r = self.r
        c = [lambda: r.choice(env["local"])] * 2 + [lambda: r.choice(env["slots"])[0] + ".at"] * 2
        if "links" in self.on:
            c += [lambda: r.choice(env["nodes"]) + ".nx"]
        if env["vn"]:
            c += [lambda: f"{r.choice(env['vn'])}[{r.choice([0, 1])}]"]
        return r.choice(c)()

    def text_place(self, env):
        r = self.r
        c = [lambda: r.choice(env["ltext"])] * 2 + [lambda: r.choice(env["slots"])[0] + ".t", lambda: r.choice(env["nodes"]) + ".s"]
        if env["vs"]:
            c += [lambda: f"{r.choice(env['vs'])}[{r.choice([0, 1])}]"]
        return r.choice(c)()

    def free(self, env):
        r, P = self.r, self.P
        c = ["reset"] * 4 + ["wipe"]
        if "held_arenas" in self.on or env["arena_vecs"] or "alias" in self.on:
            c += ["named"] * 2
        if "c" in self.on:
            c += ["c"] * 2
        if "closure" in self.on:
            c += ["closure"] * 2
        if "derived_frees" in self.on:
            c += ["derived"] * 3
        k = r.choice(c)
        X = r.choice(env["reset"])
        P.tags.add("soup_free=" + k)
        if k == "wipe":
            return free_lines(P, r.choice(["callee", "defer", "try_exit"]), X)
        if k == "named":
            for _ in range(8):
                X = self.arena(env)
                if X not in ("&k", "k"):
                    break
            else:
                X = r.choice(env["reset"])
            return [method(X, "reset()")]
        if k == "c":
            return free_lines(P, "c", X)
        if k == "derived":
            return derived_free(P, X, r.choice(env["arenas"]), r)
        if k == "closure":
            run1(P)
            return ["println(f$run1(fn(j: i64) -> i64", "    " + method(X, "reset()"), "    return j", "end))"]
        return [method(X, "reset()")]

    def stmt(self, env):
        r, P, on = self.r, self.P, self.on
        c = ["make"] * 3 + ["text"] * 2 + ["move"] * 3 + ["move_text"] * 2
        c += ["register"] * 4 if self.classes else []
        c += ["call"] * 4 if self.funcs and env["fn"] is None else []
        c += ["again"] * 3 if env["fn"] is not None and "recursion" in on else []
        c += ["seat"] * 2 if "held_arenas" in on else []
        c += ["realias"] * 2 if "alias" in on and env.get("alias") else []
        c += ["clone"] * 3 if "derived_clone" in on else []
        c += ["fstr"] * 3 if "fstring" in on else []
        c += ["c_keep", "c_take"] * 2 if "c" in on else []
        c += ["chan"] * 3 if "channel" in on else []
        c += ["lit"] * 3 if "literal" in on else []
        c += ["push"] * 2 if env["vn"] else []
        c += ["slice"] * 2 if "containers" in on else []
        c += ["ask"] * 3 if "conditions" in on else []
        c += ["error"] * 3 if "errors" in on else []
        if env["depth"] < 3:
            c += ["loop"] * 3 if "loop" in on else []
            c += ["if"] * 3 if "branch" in on or env["count"] else []
            c += ["closure"] * 3 if "closure" in on else []
            c += ["with"] * 3 if "with_block" in on else []
            c += ["turn"] * 3 if "turn_arena" in on else []
        k = r.choice(c)
        if k == "make":
            ls, y = self.node(self.arena(env), self.nodex(env) if r.random() < 0.6 else None, self.arena(env))
            return ls + [f"{self.node_place(env)} = {y}"]
        if k == "text":
            return [f'{self.text_place(env)} = "te".concat({self.arena(env)}, "xt")']
        if k == "move":
            return [f"{self.node_place(env)} = {self.nodex(env)}"]
        if k == "move_text":
            return [f"{self.text_place(env)} = {self.textx(env)}"]
        if k == "register":
            m, n = P.new("m"), r.choice(self.classes)
            return [f"mut {m}: *{n} = {n}.allocTracked({self.arena(env)})", f"{m}.to = {r.choice(env['slots'])[1]}", f"{m}.from = {r.choice(env['slots'])[1]}",
                    f"{m}.home = {self.arena(env)}"]
        if k in ("call", "again"):
            i, ret = r.choice(self.funcs) if k == "call" else self.funcs[env["fn"]]
            e = (f"f$go{i}({r.choice(env['slots'])[1]}, {r.choice(env['slots'])[1]}, {self.nodex(env)}, {self.textx(env)}, {self.arena(env)}, {self.arena(env)}, "
                 + ("i - 1" if k == "again" else str(r.choice([1, 2, 3]))) + ")")
            if ret == "node":
                return [f"{self.node_place(env)} = {e}"]
            return [f"{self.text_place(env)} = {e}"] if ret == "text" else [e]
        if k == "seat":
            return [f"{r.choice(env['nodes'])}.ar = {self.arena(env)}"]
        if k == "realias":
            return [f"{env['alias']} = {self.arena(env)}"]
        if k == "clone":
            # Each slot is `base` for its fields and `ptr` for its address; a value copy is written through either.
            o = P.new("o")
            base, _ = r.choice(env["slots"])
            to, _ = r.choice(env["slots"])
            return [f"const {o}: T$Slot = {base}.clone({self.arena(env)})", f"{to}.at = {o}.at", f"{to}.t = {o}.t"]
        if k == "fstr":
            P.need("fs2", 'fn f$fs2(a: *Arena, s: string, n: i64) -> string\n    return f"{s}-{n}"\nend')
            return [f"{self.text_place(env)} = f$fs2({self.arena(env)}, {self.textx(env)}, 1)"]
        if k == "c_keep":
            if r.random() < 0.5:
                c_decl(P, "keep_text", "lcv_keep_text", "(s: string) -> i64", "@keeps(s)\n")
                return [f"println(f$c_keep_text({self.textx(env)}))"]
            c_decl(P, "keepN", "lcv_keep", "(p: *T$Node) -> i64", "@writes(none) @keeps(p)" + (" @frees(none)" if "held_arenas" in on else "") + "\n")
            return [f"println(f$c_keepN({self.nodex(env)}))"]
        if k == "c_take":
            c_decl(P, "keep_text", "lcv_keep_text", "(s: string) -> i64", "@keeps(s)\n")
            c_decl(P, "kept_text", "lcv_kept_text", "() -> string", "@from(none)\n")
            return [f"println(f$c_keep_text({self.textx(env)}))"] + (self.free(env) if r.random() < 0.3 else []) + [f"{self.text_place(env)} = f$c_kept_text()"]
        if k == "chan":
            ch, q = P.new("ch"), P.new("r")
            return [f"mut {ch}: Channel<string> = Channel.new({r.choice(env['arenas'])}, 2)", f"_ = {ch}.send({self.textx(env)})",
                    f"const {q}: Result<string> = {ch}.recv({self.arena(env)})", f"if {q}.ok", f"    {self.text_place(env)} = {q}.value", "end"]
        if k == "lit":
            o = P.new("o")
            to, _ = r.choice(env["slots"])
            return [f"const {o}: T$Slot = T$Slot {{ at: {self.nodex(env)}, t: {self.textx(env)} }}", f"{to}.at = {o}.at", f"{to}.t = {o}.t"]
        if k == "push":
            v = r.choice(env["vn"])
            return [f"{v}.push({self.nodex(env)})"]
        if k == "ask":
            return [f"if {self.nodex(env)}.on", f"    {self.node_place(env)} = {self.nodex(env)}", "end"]
        if k == "error":
            q = P.new("q")
            return [f"const {q}: Result<i64> = Error(LookupError.NoMatch, {self.textx(env)})", f"if not {q}.ok", f"    {self.text_place(env)} = {q}.error", "end"]
        if k == "slice":
            v = P.new("sp")
            return [f'const {v}: Vec<string> = {self.textx(env)}.split({self.arena(env)}, ",")', f"{self.text_place(env)} = {v}[0]"]
        inner = dict(env, depth=env["depth"] + 1)
        if k == "loop":
            i = P.new("i")
            inner["count"] = i
            return [f"for {i} in 0 .. {r.choice([2, 3, 4])}"] + indent([l for s in self.block(inner, r.choice([1, 2, 3])) for l in s]) + ["end"]
        if k == "if":
            cond = []
            if env["count"]:
                cond += [f"{env['count']} {r.choice(['==', '<', '>='])} {r.choice([1, 2, 3])}"]
            if env["guards"] and "branch" in on:
                cond += env["guards"] + ["not " + g for g in env["guards"]]
            if not cond:
                return [f"{self.node_place(env)} = {self.nodex(env)}"]
            out = ["if " + r.choice(cond)] + indent([l for s in self.block(inner, r.choice([1, 2])) for l in s])
            if r.random() < 0.3:
                out += ["else"] + indent([l for s in self.block(inner, 1) for l in s])
            return out + ["end"]
        if k == "closure":
            run1(P)
            j = P.new("j")
            return [f"println(f$run1(fn({j}: i64) -> i64"] + indent([l for s in self.block(inner, r.choice([1, 2])) for l in s]) + [f"    return {j}", "end))"]
        if k in ("with", "turn"):
            w = P.new("w")
            inner["arenas"] = env["arenas"] + ["&" + w] * 2
            ls = indent([l for s in self.block(inner, r.choice([1, 2])) for l in s])
            if k == "with":
                return [f"with arena(1024) as {w}"] + ls + ["end"]
            i = P.new("i")
            return [f"for {i} in 0 .. 2", f"    mut {w} = Arena.new(1024)", f"    defer {w}.destroy()"] + ls + ["end"]
        raise ValueError(k)

    def block(self, env, n):
        return [self.stmt(env) for _ in range(n)]

    def read(self, env):
        r, P = self.r, self.P
        if "conditions" in self.on and r.random() < 0.5:
            P.tags.add("soup_read=condition")
            return [f"if {self.nodex(env)}.on", '    println("yes")', "end"]
        if r.random() < 0.5:
            x = self.nodex(env)
            how = r.choice(["direct", "direct", "callee", "closure"])
            P.tags.add("soup_read=" + how)
            if how == "callee":
                P.need("see", "fn f$see(n: *T$Node) -> i64\n    return n.v\nend")
                return [f"println(f$see({x}))"]
            e = f"println({x}.v)"
        else:
            x = self.textx(env)
            how = r.choice(["direct", "direct", "callee", "closure"])
            P.tags.add("soup_read=" + how)
            if how == "callee":
                P.need("say", "fn f$say(s: string) -> i64\n    println(s)\n    return 1\nend")
                return [f"println(f$say({x}))"]
            e = f"println({x})"
        if how == "closure":
            run1(P)
            return ["println(f$run1(fn(j: i64) -> i64", "    " + e, "    return j", "end))"]
        return [e]

    def build(self):
        r, P, on = self.r, self.P, self.on
        env = dict(arenas=["&k", "&a", "&b"], reset=["&a", "&b"], nodes=["n0", "n1", "n2"], local=["n0", "n1", "n2"], slots=[], text=["s0", "s1"], ltext=["s0", "s1"],
                   vn=[], vs=[], count=None, depth=0, fn=None, arena_vecs=[], guards=["g0", "g1"])
        out = ["mut k = Arena.new(1024)", "mut a = Arena.new(1024)", "mut b = Arena.new(1024)"]
        for i in range(3):
            ls, y = self.node(r.choice(["&k", "&k", "&a"]), None, r.choice(["&a", "&b", "&k"]))
            out += ls + [f"mut n{i}: *T$Node = {y}"]
        out += [f'mut s0: string = "te".concat({r.choice(["&k", "&a"])}, "xt")', 'mut s1: string = "lit"']
        for i in range(r.choice([2, 3])):
            a, t = r.choice(env["nodes"]), r.choice(env["text"])
            if "heap_slots" in on and r.random() < 0.6:
                out += [f"mut h{i}: *T$Slot = T$Slot.alloc(&k)", f"h{i}.at = {a}", f"h{i}.t = {t}"]
                env["slots"].append((f"h{i}", f"h{i}"))
            else:
                out += [f"mut t{i}: T$Slot = T$Slot {{ at: {a}, t: {t} }}"]
                env["slots"].append((f"t{i}", f"&t{i}"))
        if "containers" in on:
            A = r.choice(["&k", "&k", "&a"])
            out += [f"mut vn: Vec<*T$Node> = Vec.new({A}, 2)", "vn.push(n0)", "vn.push(n1)", f"mut vs: Vec<string> = Vec.new({r.choice(['&k', '&a'])}, 2)",
                    "vs.push(s0)", "vs.push(s1)"]
            env["vn"], env["vs"] = ["vn"], ["vs"]
        if "arena_vec" in on:
            out += ["mut av: Vec<*Arena> = Vec.new(&k, 2)", "av.push(&a)", "av.push(&b)"]
            env["arena_vecs"] = ["av"]
        if "alias" in on:
            out += [f"mut pa: *Arena = {r.choice(['&a', '&b'])}"]
            env["arenas"] = env["arenas"] + ["pa"]
            env["alias"] = "pa"
        body = self.block(env, r.choice([2, 3, 4, 5]))
        for _ in range(r.choice([1, 1, 2])):
            body.insert(r.randint(0, len(body)), self.free(env))
        # A read at the end, past every free; half the time in the arena's whole life, half after a destroy.
        dead = []
        if r.random() < 0.25:
            dead = [r.choice(["a", "b"])]
            body.append([dead[0] + ".destroy()"])
            P.tags.add("soup_free=destroy")
        if r.random() < 0.3:
            body.insert(r.randint(0, len(body)), self.read(env) if not dead else [])
        body.append(self.read(env))
        if "no_return" in on and not dead:
            # The last free and the last read are the body of a function that ends the program.
            fenv = dict(env, arenas=["a", "b"], reset=["a", "b"], nodes=["n"], local=["n"], slots=[("p", "p")], text=["s"], ltext=["s"], vn=[], vs=[], arena_vecs=[], guards=[])
            fenv["nodes"] = ["n", "p.at"]
            P.need("last", "fn f$last(p: *T$Slot, n: *T$Node, s: string, a: *Arena, b: *Arena)\n"
                           + "".join(f"    {l}\n" for l in self.free(fenv) + ["loop"] + indent(self.read(fenv) + ["exit(0)"]) + ["end"]) + "end")
            body[-1] = [f"f$last({r.choice(env['slots'])[1]}, {self.nodex(env)}, {self.textx(env)}, {self.arena(env)}, {self.arena(env)})"]
        out += [l for s in body for l in s]
        P.body = out + [x + ".destroy()" for x in ("a", "b", "k") if x not in dead]
        if "returned_pair" in on:
            paired(P)
        return P


# The types of a program of paths: holders of pointers, of pointers to those, of each by value, down to what is six
# pointers below a parameter.
PATHS = {"Leaf": [("v", "i64")], "Two": [("x", "*Leaf"), ("y", "*Leaf")], "One": [("o", "*Two")], "Tl": [("l", "*Two"), ("r", "*Two")],
         "Top": [("p", "*Tl"), ("t", "Tl"), ("w", "Two"), ("n", "*Leaf")], "Deep": [("a", "*Top"), ("b", "*One"), ("c", "*Tl")]}


class Paths:
    """A callee, with helpers of its own, that reaches its caller's objects by random paths over holders of holders,
    each handed to it by pointer, by value or as a part of another: stores, frees and reads by any of them (#1527)."""

    def __init__(self, rng):
        self.r, self.P, self.objs, self.n, self.helpers = rng, Program(), {k: [] for k in PATHS}, 0, 0
        self.P.tags.add("soup=paths")
        for k, fs in PATHS.items():
            self.P.need(k, f"struct T${k}\n" + "".join(f"    {n}: {self.ty(t)}\n" for n, t in fs) + "end")

    @staticmethod
    def ty(t):
        return t if t == "i64" else "*T$" + t[1:] if t[0] == "*" else "T$" + t

    def ways(self, t, most=5):
        """[(path, type)]: every pointer reached from a @t, by its members' names."""
        out = []

        def go(t, path, d):
            for n, ft in PATHS[t] if d <= most else []:
                if ft[0] == "*":
                    out.append((f"{path}.{n}", ft))
                if ft not in ("*Leaf", "i64"):
                    go(ft.lstrip("*"), f"{path}.{n}", d + 1)
        go(t, "", 0)
        return out

    def ref(self, t):
        """A pointer to an object of type @t: one of its own, or a part of a Top."""
        parts = [f"&{o.lstrip('&')}.{n}" for o in self.objs["Top"] for n, ft in PATHS["Top"] if ft == t]
        return self.r.choice(self.objs[t] + parts)

    def obj(self, t):
        r, body = self.r, self.P.body
        self.n += 1
        v = f"{t.lower()}{self.n}"
        if t == "Leaf":
            body += [f"mut {v}: *T$Leaf = T$Leaf.alloc(&{'a' if not self.objs[t] else r.choice('kka')})", f"{v}.v = {self.n}"]
            return self.objs[t].append(v)

        def lit(t):
            return f"T${t} {{ " + ", ".join(f"{n}: " + (self.ref(ft[1:]) if ft[0] == "*" else lit(ft)) for n, ft in PATHS[t]) + " }"
        if r.random() < 0.65:
            body.append(f"mut {v}: T${t} = {lit(t)}")
            return self.objs[t].append("&" + v)
        body += [f"mut {v}: *T${t} = T${t}.alloc(&k)", f"*{v} = {lit(t)}"]
        self.objs[t].append(v)

    def steps(self, params, depth):
        """The body of a callee of @params, (name, type)s."""
        r, out, kept = self.r, [], []
        at = [(p + w, ft) for p, t in params for w, ft in self.ways(t)]
        leaf, mid = [w for w, ft in at if ft == "*Leaf"], [(w, ft) for w, ft in at if ft in ("*Two", "*Tl")]
        for _ in range(r.randint(2, 5)):
            k = r.random()
            if k < 0.3 and leaf:
                out.append(f"{r.choice(leaf)} = {r.choice(['n0', 'n1'] + leaf + kept)}")
            elif k < 0.4 and mid:
                w, ft = r.choice(mid)
                out.append(f"{w} = {r.choice([x for x, t in mid if t == ft])}")
            elif k < 0.5 and leaf:
                kept.append(f"c{len(kept)}")
                out.append(f"const {kept[-1]}: *T$Leaf = {r.choice(leaf)}")
            elif k < 0.6 and mid and depth < 2:
                w, ft = r.choice(mid)
                self.helpers += 1
                f, fs = f"f$by{self.helpers}", self.steps([("q", ft[1:])], depth + 1)
                self.P.need(f, f"fn {f}(q: {self.ty(ft)}, n0: *T$Leaf, n1: *T$Leaf, a: *Arena)\n" + "".join(f"    {l}\n" for l in fs) + "end")
                out.append(f"{f}({w}, {', '.join(r.choice(['n0', 'n1'] + leaf) for _ in range(2))}, a)")
            elif k < 0.75:
                out.append("a.reset()")
            elif leaf:
                out.append(f"println({r.choice(leaf + kept)}.v)")
        return out

    def build(self):
        r, P = self.r, self.P
        P.body += ["mut k = Arena.new(4096)", "mut a = Arena.new(4096)"]
        for t, n in (("Leaf", 3), ("Two", r.randint(1, 3)), ("One", r.randint(0, 1)), ("Tl", r.randint(1, 2)), ("Top", r.randint(0, 1))):
            for _ in range(n):
                self.obj(t)
        if self.objs["Top"] and self.objs["One"] and r.random() < 0.6:
            self.obj("Deep")
        params, args = [], []
        for i in range(r.randint(1, 3)):
            t = r.choice([t for t in ("Two", "One", "Tl", "Tl", "Top", "Deep") if self.objs[t]])
            x, whole = self.ref(t), r.random() < 0.35 and t != "Two"
            params.append((f"p{i}", t, "" if whole else "*"))
            args.append((x[1:] if x[0] == "&" else "*" + x) if whole else x)
        body = self.steps([(p, t) for p, t, _ in params], 0)
        back = [p + w for p, t, _ in params for w, ft in self.ways(t) if ft == "*Leaf"]
        ends = r.random()
        ret = r.choice(back) if ends < 0.4 else None
        body += [f"return {ret}"] if ret else ["exit(0)"] * (ends < 0.6)
        P.need("path", f"fn f$path({', '.join(f'{p}: {s}T${t}' for p, t, s in params)}, n0: *T$Leaf, n1: *T$Leaf, a: *Arena)"
                       + " -> *T$Leaf" * bool(ret) + "\n" + "".join(f"    {l}\n" for l in body) + "end")
        call = f"f$path({', '.join(args + [self.ref('Leaf'), self.ref('Leaf'), '&a'])})"
        P.body.append(f"const g: *T$Leaf = {call}" if ret else call)
        reads = [o.lstrip("&") + w for t in ("Two", "Tl", "Top", "One") for o in self.objs[t] for w, ft in self.ways(t, 3) if ft == "*Leaf"] + ["g"] * 3 * bool(ret)
        for _ in range(r.randint(0, 3)):
            P.body.append("a.reset()" if r.random() < 0.35 else f"println({r.choice(reads)}.v)")
        P.body += ["a.destroy()", "k.destroy()"]
        return P


class Literals:
    """Expressions over the address of a struct literal, which is memory of the statement it is written in: callees that
    hand the address back, `?`, `??`, operands whose order matters, a receiver, an allocation, in any nesting (#1626).
    A literal is written in place, or, as often, in a binding of its own before the statement."""

    def __init__(self, rng, bound=0.5):
        self.r, self.P, self.bound, self.before = rng, Program(), bound, []
        self.P.tags.add("soup=literals")
        need = self.P.need
        need("B", "struct T$B\n    x: i64\n    y: i64\nend")
        need("tick", "fn f$tick(n: i64) -> i64\n    print(n)\n    return n\nend")
        need("rd", "fn f$rd(p: *T$B) -> i64\n    return p.x + p.y\nend")

    def call(self, f, p):
        """@f of the one operand @p, as a call or as a pipeline."""
        return f"({p} |> {f}())" if self.r.random() < 0.3 else f"{f}({p})"

    def lit(self, d):
        """The address of a literal: of one in place, or of a binding's."""
        # (One call at most: the C of a literal of two whose address is taken does not compile, #1642.)
        x = [self.num(d - 1) if self.r.random() < 0.36 else str(self.r.randint(1, 9)), str(self.r.randint(1, 9))]
        self.r.shuffle(x)
        text = f"T$B {{ x: {x[0]}, y: {x[1]} }}"
        if self.r.random() >= self.bound:
            self.P.tags.add("literal=in_place")
            return "&" + text
        b = self.P.new("b")
        self.before.append(f"mut {b}: T$B = {text}")
        return "&" + b

    @staticmethod
    def of(p):
        """@p as what stands before a dot: `x?.y` is another operator than `(x?).y` (E_OPTIONAL_CALL)."""
        return f"({p})" if p[0] == "&" or p[-1] == "?" else p

    def ptr(self, d):
        """A `*T$B`."""
        need, r = self.P.need, self.r
        k = r.random() if d > 0 else 0
        if k < 0.3:
            return self.lit(d)
        if k < 0.42:
            need("same", "fn f$same(p: *T$B) -> *T$B\n    return p\nend")
            return self.call("f$same", self.ptr(d - 1))
        if k < 0.54:
            need("me", "fn T$B_me(self: *T$B, n: i64) -> *T$B\n    self.x = self.x + n\n    return self\nend")
            p = self.ptr(d - 1)
            return f"{self.of(p)}.me({self.num(d - 1)})"
        if k < 0.72:
            need("mix", "fn f$mix(a: i64, p: *T$B, b: i64) -> *T$B\n    p.x = p.x + a + b\n    return p\nend")
            return f"f$mix({self.num(d - 1)}, {self.ptr(d - 1)}, {self.num(d - 1)})"
        need("pass", 'fn f$pass(p: *T$B) -> Result<*T$B>\n    if p.x < 0 return Error(NumberError.OutOfRange, "neg") end\n    return Ok(p)\nend')
        if k < 0.88:
            return self.call("f$pass", self.ptr(d - 1)) + "?"
        need("pick2", "fn f$other(p: *T$B, q: *T$B) -> *T$B\n    if p.x > q.x return p end\n    return q\nend")
        if k < 0.95:
            return f"(f$pass({self.ptr(d - 1)}) ?? {self.ptr(d - 1)})"
        return f"f$other({self.ptr(d - 1)}, {self.ptr(d - 1)})"

    def num(self, d):
        """An `i64`."""
        need, r = self.P.need, self.r
        k = r.random() if d > 0 else 0
        if k < 0.2:
            return str(r.randint(1, 9))
        if k < 0.4:
            return f"f$tick({r.randint(1, 9)})"
        if k < 0.75:
            return f"f$rd({self.ptr(d - 1)})"
        if k < 0.82:
            return f"{self.of(self.ptr(d - 1))}.x"
        need("okv", 'fn f$okv(n: i64) -> Result<i64>\n    if n < 0 return Error(NumberError.OutOfRange, "neg") end\n    return Ok(n)\nend')
        if k < 0.9:
            return f"f$okv({self.num(d - 1)})?"
        if k < 0.95:
            return f"(f$okv({self.num(d - 1)}) ?? {self.num(d - 1)})"
        need("held", "struct T$HoldB\n    p: *T$B\n    n: i64\nend\n\nfn f$heldb(h: T$HoldB) -> i64\n    return h.p.x + h.n\nend")
        return f"f$heldb(T$HoldB {{ p: {self.ptr(d - 1)}, n: {self.num(d - 1)} }})"

    def build(self):
        r, P, body = self.r, self.P, []
        for _ in range(r.randint(1, 3)):
            self.before = []
            k, d = r.random(), r.randint(2, 4)
            e = self.num(d)
            if "f$" not in e:
                e = f"f$rd({self.ptr(d)})"
            v = P.new("v")
            if k < 0.45:
                line = [f"println({e})"]
            elif k < 0.7:
                line = [f"const {v}: i64 = {e}", f"println({v})"]
            elif k < 0.85:
                line = [f"if {e} > 3", "    println(1)", "end"]
            else:
                line = [f"mut {v}: T$B = T$B {{ x: 1, y: 2 }}", f"{v}.x = {e}", f"println({v}.x)"]
            body += self.before + line
        P.need("run", "fn f$run() -> Result<i64>\n" + "".join(f"    {l}\n" for l in body) + "    return Ok(1)\nend")
        P.body = ["println(f$run() ?? -1)"]
        return P


class Groups:
    """Two to sixteen functions that call each other, in a ring, a chain walked up and down or a ladder, over two holders
    and two arenas that each hands on, crossed or doubled at times: a few of them store, free, read or make an
    arena of their own, so what one does reaches the callers of the others some members later (#1695)."""

    def __init__(self, rng):
        self.r, self.P, self.m = rng, Program(), rng.choice(GROUPS_OF)
        self.back = rng.random() < 0.35            # each hands a node back
        self.straight = rng.random() < 0.5         # each hands on what it is handed as it is
        self.P.tags |= {"soup=groups", f"group={'small' if self.m < 6 else 'large'}"}
        self.P.need("Gn", "struct T$Gn\n    v: string\nend\n\nstruct T$Gh\n    p: *T$Gn\n    q: *T$Gn\nend")
        self.P.need("gmk", "fn f$gmk(k: *Arena, i: i64) -> *T$Gn\n    mut e: *T$Gn = T$Gn.alloc(k)\n    e.v = String.fromInt(k, i)\n    return e\nend")
        self.P.need("grd", "fn f$grd(e: *T$Gn)\n    if e != null println(e.v) end\nend")

    def act(self):
        """What a member does beside its calls: lines over `x`, `y`, `j`, `k` and `d`."""
        r = self.r
        one = r.choices(["x.p = f$gmk(j, d)", "x.p = f$gmk(k, d)", "y.q = y.p", "x.p = y.q", "y.p = x.p", "k.reset()", "j.reset()", "f$grd(x.p)", "f$grd(y.q)", "x.p = null", None],
                        [22, 10, 10, 8, 8, 12, 4, 10, 6, 6, 4])[0]
        if one is None:
            t = self.P.new("t")
            return [f"mut {t} = Arena.new(1024)", f"x.q = f$gmk(&{t}, d)", "f$grd(x.q)", "x.q = null", f"{t}.destroy()"]
        return [f"if d {r.choice(['==', '<=', '>'])} {r.randint(0, 3)} {one} end"] if r.random() < 0.5 else [one]

    def call(self, i, when):
        """The lines that call the member @i, one turn less deep, where @when."""
        r = self.r
        x, y, j, k = "x", "y", "j", "k"
        how = 1 if self.straight else r.random()
        if how < 0.12:
            x, y = y, x
        elif how < 0.24:
            j, k = k, j
        elif how < 0.3:
            y = x
        elif how < 0.36:
            k = j
        c = f"f$g{i}({x}, {y}, {j}, {k}, d - 1)"
        return f"if {when} " + (c if not self.back else f"return {c}" if r.random() < 0.6 else f"x.p = {c}") + " end"

    def build(self):
        r, P, m = self.r, self.P, self.m
        shape, does = r.choice(["ring", "chain", "chain", "ladder"]), {r.randrange(m) for _ in range(r.choice([1, 2, 2, 3, 4]))}
        turn = r.choice([1, 2, 3, 99])              # the one depth, or none, at which a member makes its second call: the calls stay few
        order = list(range(m))
        if r.random() < 0.7:
            r.shuffle(order)
        far = r.random() < 0.5                      # the caller enters at one end, and the member at the other frees
        if far:
            does = {r.choice([m - 1, r.randrange(m)])}
        for i in order:
            on = {"ring": (i + 1) % m, "chain": i - 1 if i else 1, "ladder": max(0, i - 1) if i else m - 1}[shape]
            other = {"ring": (i - 1) % m, "chain": min(m - 1, i + 1), "ladder": min(m - 1, i + r.choice([1, 2]))}[shape]
            calls = [self.call(on, "d > 0"), self.call(other, f"d == {turn}")]
            if self.back or r.random() < 0.7:
                calls.reverse()
            pre, post = [], []
            if i in does:
                (pre if r.random() < 0.5 else post).extend(self.act())
            if far and i == 0:
                (pre if r.random() < 0.3 else post).append(r.choice(["k.reset()", "if d == 0 k.reset() end", "if d < 2 k.reset() end"]))
            tail = ["return " + r.choice(["null", "null", "x.p", "y.q", "f$gmk(j, 3)", "f$gmk(k, 4)"])] if self.back else []
            P.need(f"g{i}", f"fn f$g{i}(x: *T$Gh, y: *T$Gh, j: *Arena, k: *Arena, d: i64){' -> *T$Gn' * self.back}\n" + "".join(f"    {l}\n" for l in pre + calls + post + tail) + "end")
        if r.random() < 0.5:
            hs = [l for h in "xy" for l in (f"mut {h}: *T$Gh = T$Gh.alloc(&a)", f"{h}.p = null", f"{h}.q = null")]
            X, Y = "x", "y"
        else:
            hs, X, Y = [f"mut {h}: T$Gh = T$Gh {{ p: null, q: null }}" for h in "xy"], "&x", "&y"
        body = [f"mut {a} = Arena.new(1024)" for a in "abc"] + hs + ["mut e: *T$Gn = f$gmk(&b, 7)"]
        if r.random() < 0.4:
            body.append(f"{r.choice('xy')}.{r.choice('pq')} = e")
        A = ["&a", "&b"] if far or r.random() < 0.6 else r.sample(["&a", "&b", "&c"], 2) if r.random() < 0.8 else ["&b", "&b"]
        call = f"f$g{m - 1 if far else r.choice([m - 1, 0, m // 2])}({X}, {Y if r.random() < 0.9 else X}, {A[0]}, {A[1]}, d)"
        body.append(f"e = {call}" if self.back and not far else f"x.q = {call}" if self.back else call)
        if r.random() < 0.35:
            body.append(f"{r.choice('bc')}.reset()")
        body += r.sample(["f$grd(e)", "f$grd(x.p)", "f$grd(x.q)", "f$grd(y.q)", "f$grd(y.p)"], r.choice([1, 1, 2]))
        ends = list("abc")
        r.shuffle(ends)
        body += [f"{a}.destroy()" for a in ends]
        P.need("grun", "fn f$grun(d: i64)\n" + "".join(f"    {l}\n" for l in body) + "end")
        P.body = [f"for d in 0 .. {m + 3}", "    f$grun(d)", "end"]
        return P


class Words:
    """A function of a caller's holder, `use`, that frees two arenas of its own, each with the word (IDIOMS.md, "The unchecked
    free"), without it, with it but once, by a callee too, in a closure too, past a call that never returns, or through a pointer that
    may be either; and random statements before and after: what callees keep in the holder, or in one of the function's own, what
    the function stores there itself, hands over, takes back, copies and reads, whole or a part of it."""

    USED = 'if s.a != null println("te".concat(s.a, "xt")) end'          # the handle some callee, or the function, kept

    def __init__(self, rng):
        self.r, self.P = rng, Program()
        self.answered = {}

    def keeps(self, f, a, to="s"):
        """The call of @f, which keeps in @to what it makes in the arena @a. Where the word answers for it, by a function of
        that name whose arena a twin can make last (Lasting)."""
        return f"f${f}{'' if self.answered.get(a) and to == 's' else 'n'}({to}, {a}, k)"

    def stmt(self, arenas):
        r = self.r
        a = r.choice(arenas) if arenas else "k"
        c = [self.keeps("keep", a)] * 4 + [self.keeps("keepm", a), self.keeps("push", a), self.keeps("hang", a), "x = " + self.keeps("both", a), self.keeps("keep", a, "l"),
             self.keeps("grow", a), self.keeps("grow", a, "l"), "x = " + self.keeps("grown", a), f"x = f$build({a}, k)"]
        c += ["f$swap(s)", "f$hold(s, s.n)", "s.m = s.n", "x = s.n", "x = f$give(s)", "s.n = t", "s.m = t", "f$show(s)", "s.m = l.n", "s.m = x", "l.n = s.n", "l.m = l.n"]
        c += [f"s.n = f$mk({a})", f"s.m = T$N.alloc({a})", f"f$hold(s, f$mk({a}))", f"x = f$mk({a})", f"x = T$N.alloc({a})", f"s.a = {a}", f"f$seat(s, {a})"]
        c += ["if x != null println(x.v) end", "if l.n != null println(l.n.v) end", self.USED, "if x != null u = x.v end", "if l.n != null u = l.n.v end", "println(u)", f"u = f$mk({a}).v",
              f"s.t = f$mk({a}).v", f's.t = "te,xt".split({a}, ",")[0]', "s.t = u",
              "if x != null and x.to != null println(x.to.v) end", "if l.m != null and l.m.to != null println(l.m.to.v) end"] + ["f$show(s)", "x = s.n", "s.n = t"] * (not arenas)
        s = r.choice(c)
        return ["if g0", "    " + s, "end"] if r.random() < 0.12 else [s]

    def build(self):
        r, P = self.r, self.P
        P.need("N", "struct T$N\n    v: string\n    to: *T$N\nend")
        P.need("Sink", "struct T$Sink\n    n: *T$N\n    m: *T$N\n    a: *Arena\n    t: string\n    ns: Vec<*T$N>\nend")
        P.need("mk", 'fn f$mk(a: *Arena) -> *T$N\n    mut n: *T$N = T$N.alloc(a)\n    n.v = "te".concat(a, "xt")\n    return n\nend')
        frees = {a: r.choice(["word", "word", "word", "once", "callee", "closure", "unreached"] if a == "p" else ["word", "plain", "plain"]) for a in "pq"}
        either = r.random() < 0.12
        self.answered = {"&" + a: how in ("word", "callee") and not either for a, how in frees.items()}
        for n, held in (("", "kept"), ("n", "held")):
            top, sig = f"    mut {held}: *Arena = a\n", "(s: *T$Sink, a: *Arena, k: *Arena)"
            back = "back" if held == "kept" else "over"
            P.need("keep" + n, f"fn f$keep{n}{sig}\n{top}    s.n = f$mk({held})\nend")
            P.need("keepm" + n, f"fn f$keepm{n}{sig}\n    f$keep{n}(s, a, k)\n    s.m = s.n\nend")
            P.need("push" + n, f"fn f$push{n}{sig}\n{top}    s.ns.push(f$mk({held}))\nend")
            P.need("hang" + n, f"fn f$hang{n}{sig}\n{top}    if s.m != null s.m.to = f$mk({held}) end\nend")
            P.need("both" + n, f"fn f$both{n}{sig} -> *T$N\n    f$keep{n}(s, a, k)\n    const {back}: *T$N = s.n\n    return {back}\nend")
            # What is made in the scratch arena hangs from an object made in the caller's: the holder's, or handed back.
            P.need("grow" + n, f"fn f$grow{n}{sig}\n{top}    s.m = f$build({held}, k)\nend")
            P.need("grown" + n, f"fn f$grown{n}{sig} -> *T$N\n    f$grow{n}(s, a, k)\n    const {back}: *T$N = s.m\n    return {back}\nend")
        P.need("build", "fn f$build(a: *Arena, k: *Arena) -> *T$N\n    mut n: *T$N = f$mk(k)\n    n.to = f$mk(a)\n    return n\nend")
        P.need("hold", "fn f$hold(s: *T$Sink, x: *T$N)\n    s.m = x\nend")
        P.need("swap", "fn f$swap(s: *T$Sink)\n    const x: *T$N = s.n\n    s.n = s.m\n    s.m = x\nend")
        P.need("give", "fn f$give(s: *T$Sink) -> *T$N\n    return s.n\nend")
        P.need("seat", "fn f$seat(s: *T$Sink, a: *Arena)\n    s.a = a\nend")
        P.need("wipe", "fn f$wipe(a: *Arena)\n    a.reset()\nend")
        run1(P)
        P.need("show", "fn f$show(s: *T$Sink)\n    if s.n != null println(s.n.v) end\n    if s.m != null println(s.m.v) end\n    if s.m != null and s.m.to != null println(s.m.to.v) end\n    if s.ns.length > 0 println(s.ns[0].v) end\n    println(s.t)\nend")
        P.need("last", "fn f$last(s: *T$Sink, a: *Arena)\n    a.reset()\n    f$show(s)\n    exit(0)\nend")
        out = ["mut p = Arena.new(1024)", "mut q = Arena.new(1024)", "mut x: *T$N = null", 'mut u: string = "lit"', "mut l: *T$Sink = T$Sink.alloc(k)", "l.ns = Vec.new(k, 1)"]
        written = lambda a, op: f"{a}.{op}()" if frees[a] == "plain" else f"unkept({a}.{op}())"
        late, unreached = r.random() < 0.4, frees["p"] == "unreached"
        if unreached:
            late, out = False, out + ["unkept(p.reset())"]
        if late:
            out += ["defer " + written(a, "destroy") for a in "pq"]
        for _ in range(r.randint(2, 5)):
            out += self.stmt(["&p", "&q"])
        if either:
            out += ["mut e: *Arena = &p", "if g1", "    e = &q", "end", "unkept(e.reset())"] + self.stmt([])
        for a in "qp" if unreached else r.sample("pq", 2):
            if a == "p" and unreached:
                out += ["f$last(s, &p)", "p.destroy()"]
                break
            more = {"once": [f"{a}.reset()"], "callee": [f"f$wipe(&{a})"], "closure": ["println(f$run1(fn(j: i64) -> i64", f"    {a}.reset()", "    return j", "end))"]}.get(frees[a], [written(a, "reset")] * (r.random() < 0.25))
            out += more + (self.stmt(["&p", "&q"] if late else ["&" + a] if r.random() < 0.5 else []) if more else [])
            if not late:
                out += [written(a, "destroy")] + (self.stmt([]) if r.random() < 0.5 else [])
        for _ in range(0 if unreached else r.randint(0, 2)):
            out += self.stmt([])
        for f in ("n", "m"):
            out += [f"s.{f} = t"] * (not unreached and r.random() < 0.2)
        P.need("use", "fn f$use(s: *T$Sink, t: *T$N, k: *Arena, g0: bool, g1: bool)\n" + "".join(f"    {l}\n" for l in out) + "end")
        P.body = ["mut k = Arena.new(1024)", "mut t: *T$N = f$mk(&k)", "mut s: *T$Sink = T$Sink.alloc(&k)", "s.n = t", "s.m = t", 's.t = "lit"', "s.ns = Vec.new(&k, 1)", "f$use(s, t, &k, g0, g1)",
                  r.choice(["f$show(s)", "f$show(s)", "f$show(s)", self.USED]), "k.destroy()"]
        # (The functions that no statement drawn calls, by another or not, are not written.)
        used, text = set(), "\n".join(P.body)
        while more := [key for key, d in P.decls.items() if key not in used and re.search(r"\bf\$" + key + r"\(", text)]:
            used.update(more)
            text = "\n".join([text] + [P.decls[key] for key in more])
        P.decls = {key: d for key, d in P.decls.items() if key in used or key in ("N", "Sink")}
        P.tags = {"soup=words"} | {"words=" + how for how in frees.values()} | ({"words=either"} if either else set())
        return P


GROUPS_OF = [2, 3, 3, 4, 5, 6, 8, 10, 13, 16]


def soup(rng):
    k = rng.random()
    return Paths(rng).build() if k < 0.15 else Literals(rng).build() if k < 0.21 else Groups(rng).build() if k < 0.31 else Words(rng).build() if k < 0.38 else Soup(rng).build()


# ── The chain ───────────────────────────────────────────────────────────────
HOPS = ["assign", "callee", "returned", "cleanup", "closure", "container", "literal", "c", "clone", "error", "tried"]
PLACES = ["slot", "local", "heap", "element"]
RUNS = ["line", "line_shuffled", "loop_shuffled"]
WIPES = ["reset", "callee", "defer", "c", "closure", "cleanup", "derived"]
ENDINGS = ["direct", "condition"]
CHAIN_NAMES = ["direct", "alias", "holder", "holder_value", "holder_element", "arena_element", "seated_late"]
ASIDES = ["none", "other_freed", "other_freed_by_cleanup", "other_registered"]


class Chain:
    """One pointer carried from place to place. Its steps are events (make, each hop, each free), and what varies is
    each hop's way, the order the events stand in, whether some of them are a helper's body, and the names used."""

    def __init__(self, rng):
        self.r, self.P = rng, Program()
        self.node = rng.random() < 0.6
        self.VT, self.f = ("*T$Node", "at") if self.node else ("string", "t")
        self.ending = self.some(ENDINGS, 0.7)
        self.P.need("Node", f"@derive(Clone)\nstruct T$Node\n    v: i64\n    s: string{chr(10) + '    on: bool' if self.ending == 'condition' else ''}\nend")
        self.P.need("Slot", "@derive(Clone)\nstruct T$Slot\n    at: *T$Node\n    t: string\nend")
        self.setup, self.places, self.names = [], [], []

    def some(self, vals, plain):
        """The first value with the chance @plain, else any of them."""
        return vals[0] if self.r.random() < plain else self.r.choice(vals)

    def place(self, kind):
        """A place and what it holds before the pointer reaches it: memory nothing frees early."""
        P, c = self.P, self.P.new("c")
        blank = "T$Node.alloc(&k)" if self.node else '"lit"'
        if kind == "local":
            self.setup += [f"mut {c}: {self.VT} = {blank}"]
        elif kind == "slot":
            self.setup += [f'mut {c}: T$Slot = T$Slot {{ at: T$Node.alloc(&k), t: "lit" }}']
        elif kind == "heap":
            self.setup += [f"mut {c}: *T$Slot = T$Slot.alloc(&k)", f"{c}.at = T$Node.alloc(&k)", f'{c}.t = "lit"']
        else:
            self.setup += [f"mut {c}: Vec<{self.VT}> = Vec.new(&k, 2)", f"{c}.push({blank})"]
        self.places.append((kind, c))
        self.P.tags.add("place=" + kind)
        return len(self.places) - 1

    def name(self, how, A, other):
        """An arena's name as (the variable it starts from, its type, the path from there). @other is a second arena,
        for the names that stand for one of two."""
        P, n = self.P, self.P.new("z")
        hold = lambda: P.need("Hold", "struct T$Hold\n    ar: *Arena\nend")
        self.P.tags.add("chain_name=" + how)
        late = []
        if how == "direct":
            e = (A, "*Arena", "")
        elif how == "alias":
            self.setup += [f"mut {n}: *Arena = {A}"]
            e = (n, "*Arena", "")
        elif how == "holder":
            hold()
            self.setup += [f"mut {n}: *T$Hold = T$Hold.alloc(&k)", f"{n}.ar = {A}"]
            e = (n, "*T$Hold", ".ar")
        elif how == "holder_value":
            hold()
            self.setup += [f"mut {n}: T$Hold = T$Hold {{ ar: {A} }}"]
            e = ("&" + n, "*T$Hold", ".ar")
        elif how == "holder_element":
            hold()
            i = self.r.choice([0, 1])
            self.setup += [f"mut {n}: Vec<*T$Hold> = Vec.new(&k, 2)"]
            for a in ([A, other] if i == 0 else [other, A]):
                h = P.new("h")
                self.setup += [f"mut {h}: *T$Hold = T$Hold.alloc(&k)", f"{h}.ar = {a}", f"{n}.push({h})"]
            e = (n, "Vec<*T$Hold>", f"[{i}].ar")
            self.twin[A] = (n, "Vec<*T$Hold>", f"[{1 - i}].ar")
        elif how == "arena_element":
            i = self.r.choice([0, 1])
            self.setup += [f"mut {n}: Vec<*Arena> = Vec.new(&k, 2)"] + [f"{n}.push({a})" for a in ([A, other] if i == 0 else [other, A])]
            e = (n, "Vec<*Arena>", f"[{i}]")
            self.twin[A] = (n, "Vec<*Arena>", f"[{1 - i}]")
        else:
            # The holder names the other arena until two steps of the chain's own reach it through a second name.
            hold()
            q, o = P.new("q"), P.new("o")
            self.setup += [f"mut {n}: *T$Hold = T$Hold.alloc(&k)", f"{n}.ar = {other}", f"mut {o}: *T$Hold = T$Hold.alloc(&k)", f"{o}.ar = {other}",
                           f"mut {q}: *T$Hold = {o}"]
            late = [[f"<H{q}> = <H{n}>"], [f"<H{q}>.ar = {A}"]]
            e = (n, "*T$Hold", ".ar")
        self.names.append(e)
        return len(self.names) - 1, late

    # In an event's lines `<V3>` is place 3's value, `<S3>` the address of its slot, `<N2>` the arena of name 2, and
    # `<N2!>` the same where a method is called on it. `<Hq>` is the holder the variable `q` points to.
    def hop(self, how, i, j):
        P, T = self.P, "n" if self.node else "t"
        st = [f"<V{j}> = <V{i}>"]
        if how == "callee" and self.places[i][0] in ("slot", "heap") and self.places[j][0] in ("slot", "heap"):
            two = [("from", "*T$Slot"), ("to", "*T$Slot")]
            rev = self.r.random() < 0.5
            P.need("hop" + T + str(rev), f"fn f$hop{T}{int(rev)}(" + ", ".join(f"{a}: {t}" for a, t in (two[::-1] if rev else two)) + f")\n    to.{self.f} = from.{self.f}\nend")
            return [f"f$hop{T}{int(rev)}(" + (f"<S{j}>, <S{i}>" if rev else f"<S{i}>, <S{j}>") + ")"]
        if how in ("returned", "callee"):
            P.need("same" + T, f"fn f$same{T}(x: {self.VT}) -> {self.VT}\n    return x\nend")
            return [f"<V{j}> = f$same{T}(<V{i}>)"]
        if how == "closure":
            run1(P)
            return ["println(f$run1(fn(j: i64) -> i64"] + indent(st) + ["    return j", "end))"]
        if how == "container":
            v = P.new("v")
            return [f"mut {v}: Vec<{self.VT}> = Vec.new(&k, 2)", f"{v}.push(<V{i}>)", f"<V{j}> = {v}[0]"]
        if how == "literal":
            o = P.new("o")
            lit = f'at: <V{i}>, t: "lit"' if self.node else f"at: T$Node.alloc(&k), t: <V{i}>"
            return [f"const {o}: T$Slot = T$Slot {{ {lit} }}", f"<V{j}> = {o}.{self.f}"]
        if how == "c" and not self.node:
            c_decl(P, "keep_text", "lcv_keep_text", "(s: string) -> i64", "@keeps(s)\n")
            c_decl(P, "kept_text", "lcv_kept_text", "() -> string", "@from(none)\n")
            return [f"println(f$c_keep_text(<V{i}>))", f"<V{j}> = f$c_kept_text()"]
        if how == "error" and not self.node:
            o = P.new("o")
            return [f"const {o}: Result<i64> = Error(LookupError.NoMatch, <V{i}>)", f"if not {o}.ok", f"    <V{j}> = {o}.error", "end"]
        if how == "tried":
            o = P.new("o")
            P.need("ok" + T, f"fn f$ok{T}(x: {self.VT}) -> Result<{self.VT}>\n    return Ok(x)\nend")
            P.need("up" + T, f"fn f$up{T}(x: {self.VT}) -> Result<{self.VT}>\n    const v: {self.VT} = f$ok{T}(x)?\n    return Ok(v)\nend")
            return [f"const {o}: Result<{self.VT}> = f$up{T}(<V{i}>)", f"if {o}.ok", f"    <V{j}> = {o}.value", "end"]
        if how == "clone":
            # What is cloned is the pointer's whole memory: from here on it is the arena of the clone.
            o, A = P.new("o"), self.r.choice(["&k", "<N0>"])
            lit = f'at: <V{i}>, t: "lit"' if self.node else f"at: T$Node.alloc(&k), t: <V{i}>"
            return [f"const {o}: T$Slot = T$Slot {{ {lit} }}", f"const {o}c: T$Slot = {o}.clone({A})", f"<V{j}> = {o}c.{self.f}"]
        return st

    def wipe(self, how, n):
        P = self.P
        if how == "closure":
            run1(P)
            return ["println(f$run1(fn(j: i64) -> i64", f"    <N{n}!>.reset()", "    return j", "end))"]
        if how in ("callee", "defer", "c"):
            return [l.replace("QQ", f"<N{n}>") for l in free_lines(P, how, "QQ")]
        if how == "derived":
            return derived_free(P, f"<N{n}>", "&k", self.r)
        return [f"<N{n}!>.reset()"]

    def build(self):
        r, P = self.r, self.P
        self.twin = {}
        hops = [self.some(HOPS, 0.35) for _ in range(r.choice([0, 1, 1, 2, 2, 3]))]
        if r.random() < 0.25:                       # one way, met again and again
            hops = [r.choice(HOPS)] * len(hops)
        own = r.random() < 0.5                      # each cleanup a type of its own, or all one type
        run, helper, wipe, aside = self.some(RUNS, 0.5), r.random() < 0.45, self.some(WIPES, 0.5), self.some(ASIDES, 0.6)
        P.tags |= {"hop=" + h for h in hops} | {"run=" + run, "wipe=" + wipe, "aside=" + aside, f"hops={len(hops)}", f"helper={int(helper)}"}
        plain = r.random() < 0.5
        kinds = [r.choice(["slot", "heap"] if h == "cleanup" or g == "cleanup" else PLACES) if not plain else "slot" for h, g in zip(hops + ["assign"], ["assign"] + hops)]
        ps = [self.place(k) for k in kinds]
        # a holds the memory, b the cleanups that are not a's own, c is the arena set aside.
        way = r.choice(CHAIN_NAMES[:-1]) if r.random() < 0.25 else None      # one way of naming for every arena
        pick = lambda vals, plain: way or self.some(vals, plain)
        na, late = self.name(pick(CHAIN_NAMES, 0.5), "&a", r.choice(["&b", "&c"]))
        nf = na if r.random() < 0.6 else self.name(pick(CHAIN_NAMES[:-1], 0.4), "&a", r.choice(["&b", "&c"]))[0]
        nb = self.name(pick(CHAIN_NAMES[:-1], 0.5), "&b", r.choice(["&a", "&c"]))[0]
        if self.node:
            y = P.new("y")
            made = [f"const {y}: *T$Node = T$Node.alloc(<N{na}>)", f'{y}.s = "lit"'] + [f"{y}.on = true"] * (self.ending == "condition") + [f"<V{ps[0]}> = {y}"]
        else:
            made = [f'<V{ps[0]}> = "te".concat(<N{na}>, "xt")']
        regs, flow, b_ends = [], [made], False
        for k, h in enumerate(hops):
            if h != "cleanup":
                flow.append(self.hop(h, ps[k], ps[k + 1]))
                continue
            T = ("Cn" if self.node else "Ct") + (str(k) if own else "")
            P.need(T, f"@derive(Destroy)\nstruct T${T}\n    from: *T$Slot\n    to: *T$Slot\nend\n\nfn T${T}_destroy(self: *T${T})\n    self.to.{self.f} = self.from.{self.f}\nend")
            m, at_a = P.new("m"), r.random() < 0.4
            regs.append([f"mut {m}: *T${T} = T${T}.allocTracked(<N{na if at_a else nb}>)", f"{m}.from = <S{ps[k]}>", f"{m}.to = <S{ps[k + 1]}>"])
            if not at_a and not b_ends:
                flow.append([f"<N{nb}!>.reset()"])
                b_ends = True
        if wipe == "cleanup":
            P.need("Fr", "@derive(Destroy)\nstruct T$Fr\n    ar: *Arena\nend\n\nfn T$Fr_destroy(self: *T$Fr)\n    self.ar.reset()\nend")
            m = P.new("m")
            regs.append([f"mut {m}: *T$Fr = T$Fr.allocTracked(<N{nb}>)", f"{m}.ar = <N{nf}>"])
            free = [f"<N{nb}!>.reset()"]
        else:
            free = self.wipe(wipe, nf)
        r.shuffle(regs)
        # The thing set aside is on an arena the pointer is not in.
        beside = []
        if aside != "none":
            tw = self.twin.get("&b") or self.twin.get("&a")
            if tw and r.random() < 0.7:
                self.names.append(tw)
                nc = len(self.names) - 1
            else:
                nc = self.name(pick(CHAIN_NAMES[:-1], 0.5), "&c", "&b")[0]
            if aside == "other_freed":
                beside = [[f"<N{nc}!>.reset()"]]
            else:
                P.need("Fr", "@derive(Destroy)\nstruct T$Fr\n    ar: *Arena\nend\n\nfn T$Fr_destroy(self: *T$Fr)\n    self.ar.reset()\nend")
                m = P.new("m")
                d = r.choice(["&d", f"<N{nb}>"]) if aside == "other_registered" else "&d"
                beside = [[f"mut {m}: *T$Fr = T$Fr.allocTracked(<N{nc}>)", f"{m}.ar = {d}"]] + ([[f"<N{nc}!>.reset()"]] if aside != "other_registered" else [])
        events = list(regs) + flow
        for l in late:
            events.insert(r.randint(0, len(regs)), l) if run == "line" else events.append(l)
        at = len(regs)
        for e in beside:
            at = r.randint(at, len(events))
            events.insert(at, e)
            at += 1
        x = f"<V{ps[-1]}>" + (".v" if self.node else "")
        see = [f"println({x})"] if self.ending == "direct" else [f"if {x[:-2] + '.on' if self.node else x + '[0] > 0'}", '    println("yes")', "end"]
        P.tags.add("ending=" + self.ending)
        if run == "line_shuffled":
            i = r.randint(0, len(events) - 1)
            events[i:] = r.sample(events[i:], len(events) - i)
        if run == "loop_shuffled":
            r.shuffle(events)
            n, i = len(flow) + len(late), P.new("i")
            last = [f"if {i} == {n}"] + indent(free + see) + ["end"]
            if r.random() < 0.6:
                events.insert(r.randint(0, len(events)), last)
                steps = [[f"for {i} in 0 .. {n + 1}"] + indent([l for e in events for l in e]) + ["end"]]
            else:
                steps = [[f"for {i} in 0 .. {n}"] + indent([l for e in events for l in e]) + ["end"], free, see]
        else:
            steps = events + [free, see]
        if r.random() < 0.2:
            i = r.randrange(max(1, len(steps) - 1))
            if not any(l.startswith(("mut m_", "const")) for l in steps[i]):
                steps[i] = ["if g0"] + indent(steps[i]) + ["end"]
        if helper:
            i = r.randint(0, len(steps) - 1)
            j = r.randint(i + 1, len(steps))
            never = j == len(steps) and r.random() < 0.3
            steps[i:j] = [self.helper([l for e in steps[i:j] for l in e], never)]
        body = [self.plain(l) for e in steps for l in e]
        P.body = [f"mut {a} = Arena.new(1024)" for a in "kabcd"] + self.setup + body + [a + ".destroy()" for a in "cbadk"]
        if r.random() < 0.15:
            P.tags.add("chain_owner=pair_field")
            P.forms["two"] = r.randrange(2)
            paired(P)
        return P

    def value(self, i):
        kind, c = self.places[i]
        return c if kind == "local" else c + "[0]" if kind == "element" else f"{c}.{self.f}"

    def plain(self, l):
        """An event's line as `main` writes it."""
        l = re.sub(r"<V(\d+)>", lambda m: self.value(int(m.group(1))), l)
        l = re.sub(r"<S(\d+)>", lambda m: ("&" if self.places[int(m.group(1))][0] == "slot" else "") + self.places[int(m.group(1))][1], l)

        l = re.sub(r"<H(\w+)>", r"\1", l)

        def name(m):
            e, _, path = self.names[int(m.group(1))]
            e = (e[1:] if path and e.startswith("&") else e) + path
            return e[1:] if m.group(2) and e.startswith("&") else e
        return re.sub(r"<N(\d+)(!?)>", name, l)

    def helper(self, lines, never):
        """The lines as a function's body, every place and arena it uses a parameter of it, in any order: one for each
        place, or one for each time a place is mentioned, when two of them are one variable of the caller. A pointer
        it leaves in a caller's plain local comes back as its result. With @never the function never returns: its last
        statement is an endless loop that ends the program, and it has no end to return from (E_UNREACHABLE). Lines that
        would leave two such locals stay where they are, as they are."""
        r, P = self.r, self.P
        each, whole = r.random() < 0.5, r.random() < 0.6
        params, seen = [], {}

        def param(key, t, arg):
            if not each or key[0] == "N":
                if key in seen:
                    return seen[key]
            p = seen[key] = P.new("p")
            params.append((f"{p}: {t}", arg))
            return p
        used = [int(x) for l in lines for x in re.findall(r"<V(\d+)>", l)]
        local = {i for i in used if self.places[i][0] == "local"}
        wrote = [i for i in local if any(re.search(rf"<V{i}> = ", l) for l in lines)]
        if len(wrote) > 1:
            return lines
        pre = []

        def val(m):
            i = int(m.group(1))
            kind, c = self.places[i]
            if kind == "local":
                if i not in seen:
                    q = P.new("p")
                    params.append((f"{q}: {self.VT}", c))
                    seen[i] = P.new("u")
                    pre.append(f"mut {seen[i]}: {self.VT} = {q}")
                return seen[i]
            if kind == "element":
                return param(("E", i), f"Vec<{self.VT}>", c) + "[0]"
            return param(("S", i), "*T$Slot", ("&" if kind == "slot" else "") + c) + "." + self.f

        def adr(m):
            kind, c = self.places[int(m.group(1))]
            return param(("S", int(m.group(1))), "*T$Slot", ("&" if kind == "slot" else "") + c)

        def hold(m):
            v = m.group(1)
            if v not in seen:
                q = P.new("p")
                params.append((f"{q}: *T$Hold", v))
                seen[v] = P.new("u")
                pre.append(f"mut {seen[v]}: *T$Hold = {q}")
            return seen[v]

        def nam(m):
            e, t, path = self.names[int(m.group(1))]
            if whole or not path:
                return param(("N", e), t, e) + path
            return param(("N", e + path), "*Arena", (e[1:] if e.startswith("&") else e) + path)
        out = []
        for l in lines:
            l = re.sub(r"<V(\d+)>", val, l)
            l = re.sub(r"<S(\d+)>", adr, l)
            l = re.sub(r"<N(\d+)!?>", nam, l)
            l = re.sub(r"<H(\w+)>", hold, l)
            for a in re.findall(r"&([abcdk])\b", l):
                l = l.replace("&" + a, param(("N", "&" + a), "*Arena", "&" + a))
            if "g0" in l:
                l = l.replace("if g0", "if " + param(("N", "g0"), "bool", "g0"))
            out.append(l)
        order = list(params)
        r.shuffle(order)
        back = f" -> {self.VT}" if wrote else ""
        P.tags |= {"helper_never_returns=1"} if never else set()
        last = ["loop", "    exit(0)", "end"] if never else [f"return {seen[wrote[0]]}"] if wrote else []
        P.need("go", f"fn f$go({', '.join(d for d, _ in order)}){back}\n" + "\n".join("    " + l for l in pre + out + last) + "\nend")
        call = f"f$go({', '.join(a for _, a in order)})"
        return [(self.places[wrote[0]][1] + " = " if wrote else "") + call]


def chain(rng):
    return Chain(rng).build()


# ── A set of programs ───────────────────────────────────────────────────────
LETTERS = {"scenario": "r", "chain": "c", "soup": "s"}


def draw(seed, family, i, force=None):
    """(id, family, program): the @i-th program of a family under a seed, whatever was drawn before it, so a run that
    was stopped goes on from a number. @force ({axis: value}, and {"form": {what: i}}) holds a scenario's row to those
    values and its forms to those ways."""
    r = random.Random(f"{family} {seed} {i}")
    if family != "scenario":
        return f"{LETTERS[family]}{i:04d}", family, {"chain": chain, "soup": soup}[family](r)
    force = force or {}
    return f"{LETTERS[family]}{i:04d}", family, scenario(random_row(r, {a: v for a, v in force.items() if a != "form"}), force.get("form"))


def twin(P):
    """(the program @P with its read moved past the free, None), or (None, why it has none): the same row with order
    `stale` — the value read after its own arena's free, nothing made between — written in the ways @P was written. A
    disagreement between two compilers' C on @P is settled by it (tools/lc_model_convergence.py, Truth.resolved): the
    C that runs @P clean shows a freed read where its twin has one, or nothing about @P is known from it."""
    if P.row is None:
        return None, "it is no row of axes (a chain, a soup or a planted program), so it has no one read and free to move"
    if P.row["order"] == "stale":
        return None, "its read already follows the free"
    row = dict(P.row, order="stale")
    why = why_not(row)
    if why:
        return None, f"no program reads it past the free with the rest of its row: {why}"
    T = scenario(row, {what: i for what, (i, _) in P.picked.items()})
    if T.text() == P.text():
        return None, f"with the rest of its row, its read past the free is written as the program itself (order {P.row['order']} is not expressed), so no read moves"
    return T, None


def forced(given):
    """({axis: value, "form": {what: i}}, None) from AXIS=VALUE and form=WHAT:I, or (None, why it is not one)."""
    out, forms = {}, {}
    for g in given:
        a, _, v = g.partition("=")
        if a == "form":
            what, _, i = v.partition(":")
            if not what or not i.isdigit():
                return None, f"{g}: a form is form=WHAT:I, as a row's tag says it"
            forms[what] = int(i)
        elif a not in AXES:
            return None, f"{g}: no axis is {a}"
        elif v not in AXES[a]:
            return None, f"{g}: {a} is one of {', '.join(AXES[a])}"
        elif a in out:
            return None, f"{g}: {a} is given twice"
        else:
            out[a] = v
    if out and complete(dict(out), random.Random(0), 200) is None:
        return None, f"no program holds {' '.join(f'{a}={v}' for a, v in out.items())}: {why_never(out)}"
    return {**out, **({"form": forms} if forms else {})}, None


def refused():
    """[(pair, code, program)]: for every pair RULES leaves out because the compiler refuses it, a program that holds it."""
    out, axes = [], list(AXES)
    for (a, x, b, y), why in FACTS.items():
        code = re.search(r"\(([EL]_?\w+)\)$", why)
        if code and axes.index(a) < axes.index(b):
            out.append((f"{a}={x} {b}={y}", code.group(1), scenario({**{n: PLAIN[n][0] for n in AXES}, a: x, b: y}).text()))
    return out


def made():
    """[(pair, program)]: for every (make, kind) pair some program holds, one program, written where it can be so that a
    caller makes the value and hands it to a function that writes through it (`host=handed`, `read=c`): every binding
    that holds the value then has to be one that call may write through (bind, #1438)."""
    out = []
    for m in AXES["make"]:
        for k in AXES["kind"]:
            rng = random.Random(f"made {m} {k}")
            row = complete({"make": m, "kind": k, "host": "handed", "read": "c"}, rng, 50) or complete({"make": m, "kind": k}, rng, 50)
            if row:
                out.append((f"make={m} kind={k}", scenario(row).text()))
    return out


# A plain row that writes each part in one of several ways, by the name of the part (Program.pick), and one for each value
# of an axis that a family is and has no ways: what a form of it reads is freed memory when its own arena is freed, and is
# not when the other is.
FORMED = {"two": {"owner": "pair_field"}, "heap": {"owner": "heap_field", "name_free": "arena_element", "host": "owner"}, "moved": {"name_free": "offset"}, "pair": {"name_free": "offset"},
          "offset": {"carrier": "pair_offset", "read": "cleanup"}, "helped": {"free": "helper"}, "shown": {"read": "derived", "kind": "object"}, "dead": {"make": "dead_copy"},
          "asked": {"beside": "asked_early", "read": "cleanup"}, "names": {"around": "in_two_names"}, "after": {"around": "in_two_names"},
          "turn": {"around": "earlier_turn", "read": "cleanup"}, "given": {"order": "stored_late", "read": "task_address", "keep": "heap"},
          "joins": {"read": "task_address", "beside": "joins_nothing"}, "element": {"keep": "element"},
          "started": {"beside": "started_cleared", "read": "task_address"}, "slot": {"keep": "c_slot", "kind": "object"},
          "left": {"kind": "error", "make": "left_error"}, "ended": {"ends": "by_runtime", "order": "read_first"},
          "spread": {"make": "spread", "kind": "string"}, "words": {"keep": "as_number"}, "uses": {"around": "moved_beside", "free": "cleanup"},
          "beside": {"around": "moved_beside", "free": "cleanup"}, "moves": {"around": "moved_beside", "free": "cleanup"},
          "unwritten": {"keep": "unwritten"}, "rewired": {"beside": "rewired"}, "late": {"around": "late_name", "keep": "heap"},
          "within": {"carry": "in_result", "free": "reset"}, "taken": {"carry": "in_union", "free": "reset"},
          "part": {"carry": "member_address", "free": "reset"}, "container": {"carry": "in_container", "free": "reset"}, "boxed": {"carry": "by_callee", "free": "reset"}, "group": {"around": "mutual"},
          "keeps": {"around": "kept_on"}, "past": {"carry": "handed_past"}, "between": {"around": "between_frees"}, "chain": {"read": "callee_chain"}, "told": {"order": "apart"}, "lies": {"around": "branch"}, "own": {"word": "own"}, "plain": {"word": "one_plain"}, "on": {"word": "on_other"}, "reader": {"word": "kept"}}
BESIDE_IT = {"shown": {"derived": 0}}            # ... and the way of another part that writes it at all
FAMILIES = [{"order": "stored_late", "read": "cleanup"}, {"order": "stored_late", "read": "task_sends"},
            {"order": "stored_late", "read": "task_address", "keep": "field"}, {"around": "earlier_turn", "read": "task_address"},
            {"around": "earlier_turn", "read": "task_address", "keep": "nested"},
            {"around": "moved_beside", "free": "destroy"}, {"around": "moved_beside", "free": "callee_destroys"},
            {"make": "spread", "kind": "object"}, {"keep": "as_number", "kind": "object"}, {"around": "late_name"}, {"around": "late_name", "keep": "nested"}] + [{"carry": c, "free": "reset"} for c in sorted(HELD)]
# The end of a binding whose address each of these holds, which has no other arena to free in its place: what is read past
# the end, and the same with nothing read.
ENDED_FORMS = {"std_calls": {"free": "std_frame_end"}}
ENDED_IN = [{"carry": c, "free": f} for c in sorted(HELD) for f in ("block_end", "frame_end")]
# What a form reads, with its arena freed and with the other one freed, where it is not what it is of all the rest. The
# made code that does call what it holds runs the cleanup before the free, so it reads what is there either way. A copy of
# a dead part holds nothing (#1513): the form is unsafe with a compiler that copies the pointer, where the part held one:
# a slot removed from a pool or a map. A Result is dead only by `Error` (its fields are never written, #1684), which leaves
# its value empty before the copy, so its two forms say what a send and a struct's copy hand on. And ending a copy of the
# handle of the arena a task runs on frees what the runtime keeps of that task, whatever is freed after it. A member that
# was never stored holds what the compiler's runtime left there, whichever arena is freed: UNWRITTEN says that the tool
# asks which of the two it is (ask_formed). What a callee keeps in its caller's memory is the word's (ANSWERED), and an arena in
# an inner block ends there, whichever is freed after. A spawn's
# operand that resets the arena of its task frees nothing the task has (#1577): each form of it is unsafe, whichever
# arena is freed, with a compiler that allocates the task's block before its operands run. A process that has ended
# frees nothing. An exit that frees the arena an Error's text has just moved to stops the program there. A cleanup that
# copies the handle of the arena being freed out of a pointer frees that arena twice with a compiler that copies the
# handle, and takes it from under the free that runs the cleanup with one that moves it (#1775): TAKEN_AWAY says that the
# tool asks which of the two it is (ask_formed).
READS = {**{("asked", ASKED.index(w)): ("SAFE", "SAFE") for w in ("event_fires", "guard_true", "ensure_ok", "equal_same", "assert_fails")},
         **{("dead", i): ("SAFE", "SAFE") for i in range(4)}, ("joins", 0): ("UNSAFE", "UNSAFE"), ("joins", 1): ("UNSAFE", "UNSAFE"),
         ("ended", ENDED.index("then_exits")): ("SAFE", "SAFE"), ("ended", ENDED.index("cleanup")): ("TAKEN_AWAY", "SAFE"), **{("told", i): ("SAFE", "SAFE") for i in range(len(TOLD))},
         **{("reader", i): (ANSWERED, "SAFE") for i in range(len(READER))}, ("on", ON.index("the_name_around")): ("UNSAFE", "UNSAFE"),
         **{("unwritten", i): ("UNWRITTEN", "UNWRITTEN") for i, w in enumerate(UNWRITTEN) if w != "stored"},
         **{("left", LEFT.index(w)): ("UNSAFE", "UNSAFE") for w in ("own_cleanup", "in_callee")}}


def formed():
    """[(what it is, program, SAFE, UNSAFE, ANSWERED, UNWRITTEN or TAKEN_AWAY)]: each way of each part, and each family that has none, with the arena of what
    it reads freed, and with the other one freed in its place."""
    out = []

    def both(what, fixed, forms, want=("UNSAFE", "SAFE")):
        row = complete(dict(fixed), random.Random(f"formed {what}"), 200)
        for other in (False, True):
            out.append((what + ", the other arena freed" * other, scenario(row, dict(forms), other), want[other]))
        return out[-2][1]
    for part, fixed in FORMED.items():
        i, ways = 0, 1
        while i < ways:
            P = both(f"form={part}:{i}", fixed, {part: i, **BESIDE_IT.get(part, {})}, READS.get((part, i), ("UNSAFE", "SAFE")))
            i, ways = i + 1, P.picked[part][1]
    said = lambda fixed: " ".join(f"{a}={v}" for a, v in fixed.items())
    for fixed in FAMILIES:
        both(said(fixed), fixed, {})
    ways = [(fixed, {part: i}) for part, fixed in ENDED_FORMS.items() for i in range(scenario(complete(dict(fixed), random.Random(0), 200)).picked[part][1])]
    for fixed, forms in [(fixed, {}) for fixed in ENDED_IN] + ways:
        for order, want in (("stale", "UNSAFE"), ("unread", "SAFE")):
            one = dict(fixed, order=order)
            what = " ".join([said(one)] + [f"form={part}:{i}" for part, i in forms.items()])
            out.append((what, scenario(complete(dict(one), random.Random(f"formed {said(one)}"), 200), forms), want))
    return out


def triples_held(rows, n=4000):
    """(how many of @n three axis values, drawn among those some program can hold, are in one of @rows, n)."""
    held = {t for row in {tuple(r.items()) for r in rows} for t in itertools.combinations(row, 3)}
    rng, axes, asked, got = random.Random("held"), list(AXES), 0, 0
    while asked < n:
        three = tuple((a, rng.choice(AXES[a])) for a in sorted(rng.sample(axes, 3), key=axes.index))
        if solve(dict(three)):
            asked, got = asked + 1, got + (three in held)
    return got, asked


# The parts of what holds a value (Held) that make a hole only together: a member's address, moved, in a struct in a Result.
TOGETHER = ("within", "taken", "part")


# The parts whose ways say one thing to a checker: on round 12's programs, in every row where two of them were written (890,
# 447, 528, 414, 237, 171, 163, 163 and 52, in this order), they had one truth and one answer of each of its two compilers. Together they stand beside each
# value, and not each by itself; which one is written there is the row's hash.
ALIKE = {"condition", "spread", "started", "error", "generic", "twice", "moves", "uses", "arm"}


# The parts whose ways stand together for want of room, and not because a checker says one thing of them: each way beside
# each value would take some 800 programs a part, and the census has a cap. So a way of these is in the rows that its hash gives
# it, some twenty of the census, and in the drawn families; --force asks for more.
CROWDED = {"told", "lies"}


def way_of(what, i):
    """What the way @i of the part @what counts as in the census: itself, or for ALIKE and CROWDED any of its ways."""
    return 0 if what in ALIKE | CROWDED else i


def pairs(seed):
    """([(id, family, program)], {pair or triple: why no row holds it}): the census. A row is written in one way, taken by a hash
    of the row, and again in another way of a part of it where no program before has that way beside one of the row's
    values: so each way of a part (but those of ALIKE and of CROWDED, together) stands beside each value that a row that writes the part has. (One that stands there in a row
    written to be safe alone is written again in a row that is not.) What holds the address of a
    binding past its end is a hole only by what it is held in and how it comes out, together: each of HELD is there with
    a block's end and with a frame's in every way of all of TOGETHER."""
    rows, never = all_pairs(random.Random(f"pairs {seed}"))
    more, none = all_triples(random.Random(f"triples {seed}"))
    rows += more
    rows += all_safe(rows, random.Random(f"safe {seed}"))
    out, seen, beside = [], set(), {}                 # beside: {(part, way, in a row written to be safe): the values it stands beside}
    bits = {id(row): sum(BIT[av] for av in row.items()) for row in rows}

    def take(row, forms):
        P = scenario(row, forms)
        out.append(P)
        for what, (i, _) in P.picked.items():
            k = what, way_of(what, i), row["order"] in SAFE_ORDERS
            beside[k] = beside.get(k, 0) | bits[id(row)]
        return P
    first = []
    for row in rows:
        key = tuple(row.values())
        if key not in seen:
            seen.add(key)
            first.append(take(row, {}))
    for P0 in sorted(first, key=lambda P: P.row["order"] in SAFE_ORDERS):
        todo, safe = [(P0, {})], P0.row["order"] in SAFE_ORDERS
        while todo:
            P, fixed = todo.pop(0)
            for what, (taken, n) in list(P.picked.items()):
                if what in fixed:
                    continue
                for i in range(n):
                    if i != taken and bits[id(P0.row)] & ~(beside.get((what, way_of(what, i), False), 0) | (beside.get((what, way_of(what, i), True), 0) if safe else 0)):
                        forms = {**fixed, what: i}
                        todo.append((take(P0.row, forms), forms))
    rng = random.Random(f"held {seed}")
    for c, f in itertools.product(sorted(HELD), ("block_end", "frame_end")):
        row = complete({"carry": c, "free": f}, rng, 200)
        bits[id(row)] = sum(BIT[av] for av in row.items())
        todo = [{}]
        for part in TOGETHER:
            n = [scenario(row, forms).picked.get(part, (0, 1))[1] for forms in todo]
            todo = [{**forms, part: i} if k > 1 else forms for forms, k in zip(todo, n) for i in range(k)]
        for forms in todo:
            take(row, forms)
    return [(f"p{i:05d}", "pairs", P) for i, P in enumerate(out)], {**never, **none}


KEPT = set("fn struct union end if else for in match case mut const return defer not with arena as allocs performs main Arena Vec HashMap Channel Result "
           "string i64 u8 bool new alloc allocTracked reset destroy concat clone println spawn derive Destroy Clone push insert get at length data raw "
           "send recv Ok Error ok value extern header symbol writes keeps frees none import ambient true false".split())


def canonical(text):
    """The program with its names numbered in the order they are met, so two that differ in names alone are one."""
    seen = {}

    def name(m):
        w = m.group(0)
        return w if w[0] == '"' or w in KEPT or w.isdigit() else seen.setdefault(w, f"n{len(seen)}")
    return re.sub(r'"[^"]*"|[A-Za-z_]\w*', name, text)
