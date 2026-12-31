# The word `unkept`: what it lets through, and what it does not

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

`CASES` says of each program here the model's verdict and what a run shows;
`tools/lc_model_gate.py` holds both (`word_cases`).

- `<name>__w.blz` frees with the word; `<name>__p.blz` is the same with the free written plain, and
  is refused.
- An accepted program whose run fails is the word's, not a hole, if its twin `<name>__l.blz`
  runs clean: there, what a callee keeps is made in an arena that lasts, and all else is the
  same. It is never counted as a safe program.
- With the word, the model accepts what a callee kept in its caller's memory, and nothing else, and
  only where the function makes the arena, names it once, and frees it itself (`Lcm_word_not`,
  `Lcm_free`). Everywhere else the free is read as a plain one.
- What falls outside that form, by its first word: an arena handed in, or one with a second name
  (`caller_word_*`, `either_*`); a closure (`closure_*`) or a callee that runs one (`runner_*`); a callee
  that frees, by whatever way (`callee_*`, `two_names_*`, `kept_object_younger_*`); a cleanup that may be
  registered on an arena of the function's (`cleanup_*`); a free written plain (`one_plain_*`, `plain_free_*`).
- What is judged inside it: the function's own store, return, read and object (`own_*`, `merged_*`,
  `reads_own_*`, `returns_own_*`), what a callee hands back (`back_*`, `fill_local_*`, `grown_*`), a part
  of what a call made (`part_*`, `element_*`), a kept handle (`handle_*`) and what C keeps (`kept_by_c`,
  with `lcv.h`).

`DIFFERS` lists each program with the word that one of the two checkers refuses and the other does
not, in the tests and the lists of `tools/` too, with the reason. The gate asks both of every
such program and fails on a difference that is not there, or a row that is none any more.
