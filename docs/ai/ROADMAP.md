# Blitz — what is pending

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

This file holds the current state and what is still open: the debts, the decisions that wait on
the owner, and the follow-ups that are not done. It does not hold what shipped. The phase-by-phase
and round-by-round record up to 2026-11-15 is the full ROADMAP, kept with its history at
`docs/ai/ROADMAP.md` in the research repository `1043PM/blitz-research` (AGENT_WORKFLOW §2.5);
a citation such as "ROADMAP 39.8" or "the ROADMAP's Round 59 entry" means a section of that file.
What shipped since is in the commit messages and the issues they close.

**Keeping it short.** A change adds here only what it leaves open that an issue cannot hold: a
`DEBT(<slug>)` entry for a deliberately narrow fix, or a decision the owner has to take. Other
out-of-scope work is an issue (`docs/ai/skills/09_github.md`). A finished item leaves this file in
the commit that finishes it; the commit message is its record. The follow-ups below without an
issue number were carried over from the full ROADMAP; file one when an item is taken up.

**What reads this file.** `blz lint-docs` fails on a `DEBT(<slug>)` named in `src/`, `std/`, `lib/`
or `docs/` that this file does not name; the `commit-msg` hook refuses a `Fix-shape: patch
DEBT(<slug>)` or an `Escape: none DEBT(<slug>)` whose slug it does not name; `tools/rosetta.sh`
and `tools/lint_check_coverage.sh` hold their known holes to it; and `.github/scripts/debt_sync.sh`
links each `debt` issue to the first line here that names its slug — so each open slug's entry
below comes before any other mention of it.

## Release notes for 0.13: std/ names are camelCase

- A public name of std/ is written `Type.camelCase`; the snake_case names are
  gone. The compiler names the new one at each place.
- The names the compiler generates follow: `T_toString`, `T.allocTracked`,
  `newTracked`. **A program's own `T_toString` with another signature is now
  refused (E_STANDIN_SIG)**: the name is the stand-in's.
- `arena_alloc_typed`, `arena_try_alloc_typed` and `arena_try_extend_typed`
  are `arenaAllocTyped`, `arenaTryAllocTyped` and `arenaTryExtendTyped`. They
  take a type, so they stay free functions.
- `Buffer.to_string` is `Buffer.asString`: `Buffer_toString` is the name of the
  stand-in `@derive(Show)` generates.
- **A C header that calls the runtime by an old name is changed by hand:**
  `arena_alloc_typed`, like every renamed function of the runtime but
  `arena_alloc`, is called by its new name.
- A program with `<Type>_to_str` renames it to `<Type>_toString`. One that
  declares both, with the helper's signature, is refused where the type's text
  is asked for.

## Current state

The compiler is at `0.13.2` (`Blitz_version()`, `src/pkg.blz`). Line 0.13 is frozen since the `v0.13.0`
release (2026-12-29; opened 2026-12-28, #2042): `std/surface.txt` reads `baseline 0.13`, 457 entries.
From here a removed or changed entry is a break that only line 0.14 may carry, and so is the refusal of a
right form. A wrong one is mended in this line, even where a program with it ran
([09_github.md](skills/09_github.md)). A program pinned to `blitz = "0.12"` is refused with
`E_PRELUDE_LINE`. **What 0.13 breaks:**

- **A public name of `std/` is `Type.camelCase`** (#1992): `Net.sendAll`, `Vec.removeAt`, where 0.12
  had `Net.send_all` and `Vec.remove_at`, and a generated name follows (`T_toString`, `T.allocTracked`).
  The compiler names the new one at each old one (`E_UNKNOWN_FN`, `E_UFCS_RECV`). A C header that calls a renamed
  function of the runtime's changes with it.

- **The prelude has `std/error.blz`,** the kinds of failure that no one module owns: a program that
  declares a type called `StreamEnd`, `LookupError`, `LimitError`, `NumberError`, `MachineError` or
  `SystemError` is refused (`E_DUP_TYPE`).
- **A parameter list takes one `,` between two parameters:** a machine event's and a compose's
  list without it, an event's with a doubled or a leading one and a list of type parameters with
  a doubled one are refused (`E_SYNTAX`); a function's list already was (#2060).

- **std/'s functions say in their types how they fail** (`Result<string, FsError>`), and each
  failure has its kind. A module's own kinds are types it declares, so a program that imports it and
  declares a `NetError`, `WsError`, `ProcessError`, `JSONError`, `CryptoError` or `TaskError` is
  refused, and any program that declares an `FsError` or a `TimeError`.
- **Every `Error` has a kind** (`E_ERROR_KIND`): `Error("no such file")` is refused, and says the form
  to write, `Error(FsError.NotFound, "no such file")`. A failure at hand is handed on, `Error(e)`.
- **Some answers were wrong and are others now:** a read of stdin or of a program's output that
  broke off is an Error (it was the part that had come), and stdin's end is told after one too; a
  receive of 0 bytes is `""` (it said that the peer had closed), a bind to a text that is no address
  is refused (it took the broadcast address), and a WebSocket that was cut is told from one that was
  closed.
- **A statement may drop one failure, std/'s `LimitError.ArenaBudget`** (`v.push(x)` stands bare). A
  program's own Error under a null `Arena.tryAllocBytes` was taken for it; one that means the
  budget says `Error(LimitError.ArenaBudget, …)`. And that null says that the cap was reached and
  nothing else: a size below 0, or memory that the system refuses, stops the program.
- **What follows a call that never returns is refused** (`E_UNREACHABLE`), where the call is the whole
  statement (#1512). Line 0.12 demanded the `return` after `die("no")` in a function with a result, and
  0.13 refuses it: delete it. An `a.destroy()` after `serve(&a)` becomes a `defer a.destroy()` before it.
- **An `@extern` binds no C name that the emitted program defines** (`E_FFI_REDECL`): `symbol: "Random_float"`
  (`random_f64` in line 0.12) called the runtime's function and not the library's, in silence (#2146), and `symbol: "arena_alloc"` or
  the name of a type or a constant of the program's own is refused with it.
- **A value that holds a Result is not dropped in silence, and no zero holds one.** `v.map(save)` as a
  statement is `E_UNUSED_RESULT` (#2111), and so is a struct with a `Result` field. A literal that leaves
  a `Result` field out, `S.alloc(arena)` of such a struct and `p?.r` with no `??` are `E_ZERO_RESULT`
  (#2092): each gave an `Error` with no text and no kind.
- **`result` in an `ensure` is the returned value in every module** (#2174). In a module with a private
  `const result` of its own it was that constant, so a false clause passed there and stops now.

**What `0.13.3` mends:**

- **The library is the compiler's own, from any working directory** (#2278). A folder `std/` where a
  program was compiled stood in for it: an empty one refused every program, and a changed one was compiled
  with the rights that only the library has. A program with a file that a module of the library is named
  like, `std/math.blz`, imports it as `./std/math.blz` (`E_IMPORT_TWO_FILES`), and a path with a
  `.` or `..` in it is never looked for under `$BLITZ_HOME`. In an installed package the file beside the
  importing one is the package's own, and `./std/x.blz` with no such file is the library's, as before. A
  `BLITZ_HOME` counts only with both `std/` and `lib/`. A checkout's own `./blitz.sh` works on that checkout's `std/`,
  whatever `BLITZ_HOME` says, and so does each of its scripts (`tools/lint_own_tree.py`).
- **What an import names doesn't depend on how its file is spelled** (#2278). With a folder `foo` beside a
  program and a package `foo` that its `blitz.toml` declares, `import "foo/x.blz"` was the folder's file where
  the program was compiled by a path (`src/main.blz`) and the package's by its bare name; and from a folder
  below, `main.blz` had no project. The folder goes first, as documented, and where both have the file the
  line is `E_IMPORT_TWO_FILES`, also for a folder of the working directory that was read before the package
  where the manifest lay above it. In an installed package the folder answers. The project is looked for up to
  the top of the tree.
- **A Result that is written over before anything reads it is lost, and refused** (`E_UNUSED_RESULT`,
  #2263), as one that nothing reads is: `mut r = save(5)` … `r = save(1)` … `r?` passed the failure of
  `save(5)` in silence. So is one whose name ends first, in a loop's turn too. Read it before, or write
  `_ = r`. A write that is read on one path only is accepted, and so is a copy, or what a call gives that
  was handed something with a Result in it (#2286).

**`0.13.2` is the first version released from this repository.** Its language is that of `0.13.1`: a program means the
same in both. `v0.13.1` is a tag with no release, because its check failed on GitHub's machine, in a test that took the
order of a folder's names for granted. A release tag is never moved ([09_github.md](skills/09_github.md)).

**What `0.13.1` mends,** each a form that is wrong by the language's rules. Some programs with one ran right, and are
refused too: what is judged is the form.

- **A state, an event or a member that a `machine` or a `compose` names is a declared one** (`E_UNKNOWN_MEMBER`,
  or `E_MEMBER_SPELLING` for `Door_Open`; #2304, #2307). An arm `on go: A -> Bx` compiled, and the machine stayed
  where it was or the C compiler failed; an `invariant` or a guard on `door.Opne` was false of every state, so the
  composition was proved whatever it did. Write the name that the message gives, and list the sources of an arm
  that said `_` or `any`. A composition's name that is none was `V004` and has these codes now. And a clause that
  `V004` cannot read (`door.Closed or odd(3)`) is refused also where the rest decides without it.
- **A machine's `state` is written by its literal and its events alone** (`E_READONLY_FIELD`, #2306).
  `m.state = M.Off` moved it along no edge, `m.state = 7` to no state, and `&m.state` handed the write to
  others; `M { state: 7 }` and a number assigned to a binding of a state are `E_INT_CONVERT` (a float is `T053`,
  or `T047`). Fire an event, or assign a whole machine: `m = M { state: M.Off }`.
- **A machine that no literal names has no state** (`E_MACHINE_STATE`, `L006`; #2309). A literal that left out
  a machine, `S.alloc(arena)` of a struct with one, `p?.door` with no `??`, a generic's `mut x: T = 0` made for
  one, and a `mut m: M` read before it was assigned were each in the first declared state. Write the field, and
  build an object whole: `alloc S { door: Door { state: Door.Closed } }`, in an `allocs` function or a
  `with arena` block. Four forms that were right are refused too: `S.alloc(&a)` followed by `s.door = Door { … }`,
  and, after a `mut r: Room` or `mut d: Door` with no value, `r.door = Door { … }` field by field, `setup(&d)` that
  fills it, and `d = Door { … }` in a `loop` that then breaks. For these three, give the declaration a whole literal.
  A composition's zero stays: its members begin where its proof does.
- **`blz testgen` copies a machine whole and asserts no state that it did not walk to** (#2305, #2308). An arm
  with parameters or a contract was left out of the copy, which could fail to compile, and is fired now with
  arguments that its contract holds of; a path past 64 events was cut. What is not generated is written in the
  file with its reason. The files are longer: a test for each event in each state, with its walk.
- **A `match` that gives a function's value has an arm for each** (`E_MATCH_EXHAUSTIVE`, #2203), on a
  pointer and a struct too: it ended with none. A statement on either may still leave values out: its
  last arm, which ran for them, is asked now, and nothing runs. What only its arms assign is not
  assigned after it (`L006`), what only its arms release is not released (`L004`, `L015`), and a
  function that ends every arm of such a `match` may still come back: one with a value that rests on
  calling it needs its own (`E_MISSING_RETURN`), also where the struct is a generic one and the arms cover it.
- **A pattern is of its value's type** (`T055`). `match self` on a `*Mode` compared the address with
  `Mode.Off`, and ran the last arm for every value: write `match *self`. On a struct, an enum's member,
  `null` or another struct by its name compiled only as the last arm, without a guard, after a struct
  pattern, and ran for every value that the arms before it left. A program whose values an earlier arm
  always took ran right, and is refused too: write `case P { field: value }`, or ask in a guard.
  On a pointer, a value that is 0 (`const ZERO: i64 = 0`, an enum's first member) worked as `null` where
  it wasn't the last arm: write `case null`. Any const in an arm of a generic that is made for a pointer is
  refused with it, though it ran the `case _`: call a generic without that arm there.
- **A machine's `state` is covered by its own states.** Given a number, or another machine's state of the same
  number, a struct pattern ran where the numbers agree; such arms leave values out now
  (`E_MATCH_EXHAUSTIVE`): write the state's name, or a last `case _`.
- **What a `case` binds is made once,** before its guard (#2202): a guard that wrote the scrutinee gave
  its arm the new value.
- **A name in a pattern is the one that the same name is in an expression there** (#2196). `case n`
  compared with a top-level const where a local or a parameter `n` shadows it, and with the outer of two
  locals; and `case s.v` with whatever `s_v` was, where it is the field `v` of `s` now.
- **And in a module it is the module's own** (#2291). `case Lvl.High` on a module's private enum was looked
  up in the enum of that name that the program's root declares, and the module was refused.
- **So a pattern is held to the rules of an expression,** which 0.13.0 asked of a bare name alone, if at
  all. A `mut n: i64` that some path leaves unassigned was compared as 0 (`L006`): write
  `mut n: i64 = 0`, or assign it on every path. A const of a file that isn't imported, as a range's end
  or in a field's expression, `case P { a: (Far + 1) }` (`E_NOT_IMPORTED`): import the file, which 0.13.0
  refused as unused. To compile on both: for a range's end `const top: i64 = Far + 1` before the match, and for
  a field a guard, `case _ if p.a == top =>`, since a bare name in a field binds. An import whose const a
  parameter hides at `case FAR`, or whose `s_v` was read at `case s.v`, is unused now (`E_UNUSED_IMPORT`):
  delete it. A function's
  name (`E_FN_VALUE`): call it before the match, and compare with what it gave. Two numbers of which one
  has no sign (`E_MIXED_SIGN`), and a sum that doesn't fit its type (`E_CONST_RANGE`): convert, or write a
  wider type. A pointer into a freed arena (`L015`). A local string that has the name of a const string
  was compared as the const (`T044`): ask in a guard, `case _ if x.eq(word) =>`.
- **What an arm writes to a name that its pattern compares with is written outside too.** The contract
  verifier took `case n` for a new `n`, and proved an `ensure` that the program then broke.
- **A pattern holds nothing that runs** (`E_PATTERN_CALL`, #2216): `case S { k: five(&b), p }`. The call
  could free what its arm reads, and the lifetime model never saw it. Bind the field and ask in the guard.
- **The sum of a chain adds as `+` does** (#2210): `v.iter().sum()` wrapped in silence. It is exact or
  stops, and `checked(…)` is an Error, also where a later element would bring it back in (`100, 100,
  -100` of a `Vec<i8>`), as in a loop. The sum of an enum's members is an `i64`, as `+` of two is:
  `println` of it prints the number, where a sum that was a member printed its name, and a `match` on it
  with an arm for each member lacks a `case _` (`E_MATCH_EXHAUSTIVE`). On bools it is `T044`, since `+`
  takes none: `if b.iter().sum()` ran where one holds, which is `any`.
- **A form around a chain is judged as any other** (#2210). The head of a chain was taken for an unknown
  name, so no form around one was asked what it governs. Every one that governs nothing compiled, and is
  `E_OVF_NOOP` now, as `checked(v.length)` is: around a `count()`, a `fold`, `collect().length`,
  `collect()[0]`, or a call that takes a chain (`same<i64>(v.iter().count())`). The additions of a `fold`
  are its closure's: they stopped the program where the form promised an `Error`. Write the form in the
  closure. In a generic it is judged for each instance: `checked(v.iter().fold(…)) ?? 0` into an `i64`
  governs the conversion of a `u64`, and nothing of an `i64`, whose instance is refused.
- **What a chain hands its closures is judged as an argument is** (#2241): an element of `300` read as
  `x: u8` was 44, in silence, and so was the first value of a `fold` whose closure carries a `u8`. An
  integer that may not fit is `E_INT_CONVERT` (a constant `E_CONST_RANGE`), and types that don't agree are
  `E_ARG_TYPE`: a parameter of another struct, a `filter` whose closure returns a number, a
  `Vec_iter<f64>(&v)` on a `Vec<i64>`. Declare the parameter as the element, and convert in the closure.
- **`checked` of a generic call checks what the call gave** (#2219, #2167): `const r: Result<u8> =
  checked(same(300))` was `Ok(44)`, the call made as `same<u8>`.
- **A member's address handed to a function is that member's** (#2255). Where the function resets the arena,
  and the cleanups that run store a pointer in one object and copy one out to the caller's, a read after the
  next reset was a use after free that compiled, and is `L015`. **Some safe programs of this form are
  refused with it:** the checker doesn't tell which of the pointers was copied. Line 0.13 refused them already where the
  reset stands in the caller. Write `o = o.clone(ambient)` before the next reset, on a `mut o`, with `@derive(Clone)` on the
  struct and on what it points to.
- **A function of the program has a C name of its own** (#2109, #2116). `fn isdigit(c: i32) -> i32` was
  called as C's `isdigit`, in silence. So a C header no longer finds a function of the program by its name,
  which linked where the program called it too, and which no document offered: let the C function return,
  and call from Blitz. A form for callbacks is #1704.
- **A manifest that can't be read is told to a file that imports nothing, too** (`N001`, #2186): an unknown
  table or key, or no `blitz =` line, was passed over there.
- **A lock that can't be read, that pins no package, or that lacks one which another in it needs, stops
  `blz install`** before anything is put in place (#2186, #2227): restore `blitz.lock` from version control,
  or make it readable. A cut that takes a whole last table which nothing in the lock needs still can't be
  told on this line: `blz install` prints each package that it pins anew (`+ bbb 1.0.0`).
- **`File.read` of a file whose size the system gives as 0 reads its text** (#2232): one in `/proc` was `""`.
- **A link of a chain is asked what it takes** (#2252): `v.iter().count(side())` left the call out in
  silence, and `sum(1)` its argument. It is `E_ARITY`, and a value where a link takes a function is
  `E_ARG_TYPE`. Take the argument out; a call that has to run goes on a line of its own.
- **`checked(k)` and `wrapping(k)` convert an enum** (#2253), as `E_INT_CONVERT` says to write. They were
  `E_OVF_NOOP`.
- **`checked(n)` into an enum asks its members** (#2253): `const k: Kind = checked(n) ?? Kind.A` is an
  Error where `n` is no member's value. `checked(n)` alone was `E_OVF_NOOP`, and `checked(n + 1)` gave a
  value that no member has. An `i64` still flows in unasked, without a form (#2055).
- **What a diagnostic says to write is written and compiled** (#2265). `E_COALESCE_VOID` named a bare
  statement, which is `E_UNUSED_RESULT`; `print` of a `Result`, a `Vec` or a union an f-string, which
  refuses it; `==` of a struct or a union its address. Texts only: nothing else is accepted or refused.
- **A `match` on a pointer or a struct covers every value too** (#2254): one that left some out was
  accepted, and did nothing for them, where every other type's is `E_MATCH_EXHAUSTIVE`. Add an empty
  `case _ =>`, and write `match p  case null => …  end` as `if p == null … end`.
- **A clause is shown as the program writes it** (#2253): a stop, a certificate and a lock's note name
  `pos<i64>(n)`, where they had the C name `pos_i64(n)`, and `(n |> twice()) < 1000` with its
  parentheses. A `test … stops "… pos_i64(n)"` writes `pos<i64>(n)` now. A spec lock and a certificate
  of 0.13.0 hold as they are for a clause that the old text told from every other (CLI.md, `cert diff`).
- **A pinned clause that changes what it groups, or a closure's body, is told** (#2313):
  `(n + 1 |> twice()) < 1000` became `n + (1 |> twice()) < 1000` under a pin, and nothing said so. The old
  text of such a clause can't tell the two apart, so a pin or a certificate of 0.13.0 is made again once
  (`E_SPEC_LOCK`, `blz spec pin`) for a clause with a closure, with an f-string that has a brace, or with a
  pipeline that isn't first or passes on more than one operand.
- **A derived `Show` writes a number as `println` and an f-string do** (#2303): a `char` was its number and
  is its letter, and a `u64` above the greatest `i64` was negative and is itself. The compile says nothing
  of it, so look where a program compares or parses such a text.

**What the next patch mends:**

- **An `@extern` binding crosses its numbers as they are** (`E_EXTERN_SIGNATURE`, #2310). `abs` bound as
  `fn(n: f64) -> i64` gave 7 for -7.9, and `toupper` with an `i64` another letter than it was handed: C converted in
  silence what Blitz refuses everywhere else (`E_INT_CONVERT`, `T053`). The C compiler is asked about each binding that the
  program calls, and where it could change a number the program isn't built. Write the prototype's type and convert at the
  call: `bool` for a `_Bool`, and for a parameter that is an enum `u32`, or `i32` where a member is negative. A program
  that only passed values which fit ran right, and is refused too. And where the C compiler gives no answer the program isn't
  built either (`E_EXTERN_UNJUDGED`), which is so with a `BLITZ_CC` that adds a `-w`: take it out.
**What the patch after `0.13.2` mends.** As in `0.13.1`, some of these programs ran right, and what is judged is the form.

- **A name denotes in a module what it denotes in the root** (#2135, #2173). A `pub` name that begins as a
  private one of its module was `E_PRIVATE` for whoever imports it. A local or a parameter with the name
  of an import's function or constant was the import's, in silence. A composition's participant, the name
  of a `with arena`, and an import's type in a pattern or in a set of errors were refused.
- **So two declarations clash in a module where they clash in the root.** A `pub` type and a private declaration
  with a name that the type has or makes were both taken there: `@derive(Equal) pub struct Doc` with
  `const Doc_equal`, `pub machine Doc` with a state `On` and `fn Doc_On`. They are `E_DUP_GENERATED`,
  `E_DUP_MEMBER`, `E_STANDIN_SIG`, `E_DUP_FN` and `E_DUP_TYPE` now: give the private one another name.
- **A call with a dot never runs a generic function for the type's own of that name.** In a module with `generic fn
  Doc_hash<T>` beside a `pub struct Doc` that derives `Hash`, `a.hash()` and `Doc.hash(&a)` could run the generic one in
  silence. They are `E_TARG_CTX` there, as the root refuses them (it said `L021`). `Doc_hash<i64>(7)` runs as before.
- **A call of a generic function is named from its declaration** (#2158). `Gate_mk<i64>(…)` reached the C compiler under a name
  that nothing emits, where another module has a private `generic struct Gate`.
- **A private name of the root, used in a module, is `E_PRIVATE` and nothing else.** It was `E_NOT_IMPORTED`
  too, which advised an import of the root that doesn't help. `Shape.Circel`, beside the root's private
  `fn Shape_Circel`, was accepted in silence, and is `E_UNKNOWN_MEMBER`.
- **A constant that no member has goes into no enum's slot** (`E_INT_CONVERT`, #2055): `const k: Kind = 7`
  held 7, and `-1` held 4294967295. Write the member. A float is `T047` there, as in an integer's slot: `1.9`
  was cut to the member 1. No `wrapping` makes a member either, whatever is in it: `wrapping(k + 5)` held 6.
  Write `checked(k + 5)`, which asks the members.
- **An enum's value is its member's number in every operator** (#2055): C compares and computes an enum as an
  unsigned number, so `k > n` was false for a local `k` and an `n` of -1, and `k | n` was 4294967295. A member is
  a constant at the top level now: `const LAST = Kind.B`.
- **A top-level const has the type that it is declared with** (#2055): `const FIRST: Kind = 1` was an `i64`, and
  printed `1` where one in a body prints the member. A `char` was one too, and what is made of either, and
  `const Y = X << 1` on a `u8`. `const C: char = 200` is `E_CONST_RANGE`, at the top and in a body: a `char`
  holds -128 to 127, and 200 was -56. A `char` const beside a `u8` is `E_MIXED_SIGN`, as in a body: declare it `u8`.
- **An operation on a top-level const is performed in the type of its operands** (`E_CONST_RANGE`, #2055), as one on a
  local is, which stops: after `const N: u8 = 200`, `const M: i64 = N * 2` was 400. Declare `N` an `i64`. A `u64`
  was read as signed there where the new const had no annotation, so of the greatest one `W / 2` was 0. And
  `wrapping(N + 100)` and `checked(N + 100)`, which were refused, are what they are on a local.
- **Two constants meet in a type that holds both** (`E_MIXED_SIGN`, or `E_CONST_RANGE` for a number without a
  type; #2055): with `OFF: i64 = -5` and `LEN: u64 = 10`, `const HIT: bool = OFF >= LEN` was true, and `OFF / LEN`
  1844674407370955161. Declare the two as `i64`. The operation is refused also where its result was right.
- **An expression of literals has one exact value**, in a body as at the top level (#2055), and its type is that of
  the place where it goes: `5 > -9223372036854775808` was false in a body. A program that compiled changes in these
  ways. Beside a narrower value a shift of literals is of that type, as a lone literal is, under every
  operator: `c + (1 << 6)` on a `u8` of 200 stops, as `c + 64` does, where it was 264, and `n - (1 << 3)` on a `u32`
  of 3, which was -5; `const w: i64 = c + (1 << 6)` is `E_WIDENED_OP`; and one that the type does not hold is
  `E_CONST_RANGE`, in `c | (1 << 8)`, `n < (1 << 40)` and `n & (1 << 31)` on an `i32` alike. For the wide result,
  widen the value first (`const d: i64 = c`, then `d + (1 << 6)`).
  `v.iter().fold(1 + 2, fn(a, b) return a / 2 end)` into an `f64` is worked out in `f64`, as `fold(3, …)` is, and was
  in `i64`. So its `%`, which was 3 for `fold(10 + 1, …)`, is `T044`. And a template's instance whose type does not
  hold the constant beside it is refused, as `x < 18446744073709551615 - 1` on an `i64`. And a number that no integer
  type holds is refused wherever no float takes it: `println(18446744073709551616)` printed 0. So is
  `max(18446744073709551615 - 1, 3)`, whose `T` is the `i64` of the 3, and which was 3: write `max<u64>(…)`.
- **A pattern is judged as the right operand of a `==`** (`T044`, `E_CONST_RANGE`, `E_MIXED_SIGN`,
  #2056): another enum's member is refused, in an arm and in a struct pattern's field.
  What `==` takes compiles: `case 3` on a `u64` or an `f64`, which was refused.
  `true`, `false` and `null` in a field are compared (#2250), and a name alone in parentheses there,
  `H { f: (n) }`, is refused: `case (n)` compares, and that one bound `n`.
- **An arm's own pattern holds nothing that runs** (`E_PATTERN_CALL`): the end of a range, `case 1 ..= most() =>`,
  and an element, `case (v[0]) =>`, ran, where `case (most()) =>` and a field's `(v[0])` were refused. Ask in a guard.

What is wrong is mended in this line's patches (`09_github.md`, "The language line"). Line 0.14 is
opened by the first right form that is retired, or the first mend that has to change a frozen entry of
`std/`. Three wait for it, since each asks another form of programs that are right: one release of each
handle of a program's own types (#1954), writes judged by the place that they reach (#1892), and an
enum's value that is always written as one of its members (#2055), where `const k: K = 1` runs today.
On it `import "std/…"` names the library alone (#2278), so that no later module takes a path that a
program uses.
`std/`. Four wait for it, since each asks another form of programs that are right: one release of each
handle of a program's own types (#1954); writes judged by the place that they reach (#1892); an
enum's value that is always written as one of its members (#2055), where `const k: K = 1` runs today;
and a top-level const's name in a field or in `Ok(…)` of a pattern (#2056), where `H { f: MAX }` binds a
new `MAX`, which takes every value.

Line 0.12 was frozen for the `v0.12.0` release (2026-12-27; opened 2026-12-11, #1161). **What
0.12 broke:**

- **A struct that `std/` declares is std's to build and to write.** Outside `std/` its fields are
  read, never set by a literal, an assignment or an address (`E_READONLY_FIELD`, IDIOMS "Std
  structs").
- **A program starts another by its path and its arguments** (`std/process.blz`), with no shell
  between: `OS.popen`, `OS.pclose`, `OS.read_pipe_all` and `Proc` are gone.
- **`FileStat` has its times in nanoseconds** (`mtime_ns`, `ctime_ns`, for `mtime`), and
  `File.mtime` is gone: `File_stat` answers it.
- **The seven raw entry points of `std/concurrency.blz`** (`blitz_channel_new`,
  `blitz_channel_send_begin` / `_send_commit`, `blitz_channel_recv_begin` / `_recv_commit`,
  `blitz_channel_slab_footprint`, `blitz_spawn`) are no longer `pub`: they take a bare handle.
- **A handle is released once on every path** (L016), one that a `?` leaves by among them.
- **The lifetime checker is another one,** so programs that 0.11 accepted may be refused, and
  others that it refused are accepted.

Moving the line is the list in `docs/ai/skills/09_github.md` "Moving the line".

The latest work is the lifetime model (`src/lc_model.blz`): since 2026-12-26 (#1863) it is the
only checker of memory, for a program that runs and for the compiler's own source. It walks each
function once per summary, over the places that a value leads to, and `tools/lc_model_gate.py`
holds it to some 5,900 programs whose answer is known: none unsafe is accepted.
What it still refuses though it is safe, and what it doesn't see, are the `lc-model-*` debts below
and #902.

## Open debts

Each has a `// DEBT(<slug>):` marker at the site. Closing one deletes the marker and moves its
entry to "Closed slugs" below in the same commit.

- `DEBT(walks-on-the-stack)` (`src/codegen_spawn.blz`, `CodeGen_emit_template_closure_sites`;
  `src/tc_transit.blz`, `TC_transit_fault`): #1832 moved the walks over calls, held types and consts
  to the arena; these still recurse on the compiler's own stack, one frame a declaration. A chain of
  structs holding one another by value overflows it at 3000 and 128 KB where it is a `Channel<T>`'s
  type (`TC_transit_fault`, then `CodeGen_dc_allocates`), a `spawn`'s argument (`TC_copy_walk`, then
  `CVWrites_value`) or an `@extern`'s parameter (`TC_opaque_held`, then `Lcm_points_to_holder`). A
  chain of closure-taking functions that each wrap the closure they are given overflows 512 KB at
  1000, where its C is already 36 MB. Closing it: each of those walks with its path in the arena,
  until `test/api_test_deep_walks.sh` has a row for each shape.
- `DEBT(pch-same-i32)` (`tools/lint_i32_target.sh`): the 32-bit target builds its programs with the
  runtime's header precompiled, and nothing measured that `gcc -m32` writes the same object behind it
  as from the header's text, as `tools/pch_same.tsv` says for the other gates that do so. The merge
  train's image has no 32-bit C library until its gate installs one, so the units cannot be compared
  there by hand. Closing it: give the image the multilib package, let the two calls in the lint be
  asked like the others (drop the empty `BLZ_PCH_USED=` and `BLZ_PCH_UNITS=`), and record its rows.
<<<<<<< ours
- `DEBT(hints-not-followed)` (`test/api_test_hints_followed.sh`): 81 refusals have their text read,
  and each form that it names written and compiled. The test looks at the texts of `src/` with a
  form in backticks that stand on a line which names a hint or a fix, in a function named for one,
  or in the hint that a call hands over: 293, of which 227 have no such row, so one of them may
  name what the compiler refuses. 50 of the typechecker's calls hand over a hint by a name that
  doesn't say it is one (codegen's hand over none), and what those hold is not looked at. Nor is
  every advice: about 1,960 other texts have something in backticks, and at least 330 of those say
  what to write. Closing it: every text with a form in backticks has a row, or gives no advice, and
  both counts go.
>>>>>>> theirs
- `DEBT(owner-marks-unjudged)` (`src/parser.blz`, `ASTAnnex`): `@owner`, `@owner(noclone)`,
  `@takes(p)`, `displace` and std/'s `__move_out` are parsed and recorded, and no check reads the
  record, so a program that marks a container `@owner` is not yet held to one holder. Closing it is
  the rest of #1208: the marks on std/'s ten containers and the analysis in count mode, the
  rewrites, then the flip to `E_MOVED`, `E_OWNER_COPY` and `E_VIEW_FROZEN`.
- `DEBT(own-clone-in-copy)` (`src/tc_copy.blz`, `TC_copy_walk`): a deep copy — a container's
  `clone`, a `@derive(Clone)`, a channel's payload, a `spawn`'s argument — calls no `_clone` that a
  program wrote, and refuses a value of such a type (`E_NO_COPY`), whatever the function does. A copy
  that called it ran code no call spells: what it frees, stores or keeps was read by neither lifetime
  checker where the copy is made. Closing it: the copy lowered as the calls it makes, each judged by
  its callee's summary (#1584); the code that called it is on `agent/owner-clone-in-copy-1584`.

- `DEBT(dc-shape-container-list)` (`src/ty.blz`, `Ty_copies_elements`): which generic types are
  copied element by element is a list of four names, `Vec`, `Deque`, `Pool` and `HashMap`, and
  codegen writes their copies itself (`CodeGen_dc_shape`), beside the `_clone` each declares. A
  struct that is not generic is read off its `@owner` mark already (`DeclIndex_clones_itself`).
  Closing it: hand the function the program's declarations, so it reads the mark, and have the copy
  call the declared `_clone`, passing it the clone memo a cyclic struct needs. One of its callers
  is the lifetime model's (`src/lc_model.blz`), so it closes when that file can take the declarations.
- `DEBT(elem-pointer-across-growth)` (`std/vec.blz` `Vec_ref`, `std/deque.blz` `Deque_ref`,
  `std/hashmap.blz` `HashMap_ref`): `ref` answers a pointer into the container's buffer of that
  moment. A push or an insert that grows moves the elements, so a pointer kept across one still
  reads valid arena memory and writes to a copy nobody reads: a silent lost write, as with
  `&v[i]` today. Closing it: the ownership analysis (#1208) freezes the container while a pointer
  from `ref` is live, or the checked build's tag of the old buffer is retired as it is abandoned.
- `DEBT(displace-invariant-field)` (`src/typechecker.blz`, `TC_check_displace_invariant`):
  `displace(o.f, v)` is refused (`E_DISPLACE_INVARIANT`) where `o`, or a struct holding it by
  value, declares an `invariant`: the store runs inside the callee, where no invariant is checked.
  For a scalar the two statements the message gives are the same program. For a field that holds a
  container they stop being one when #1208 refuses a second name for its storage, and the field
  then cannot give its value up. Closing it: run the owners' checks after the call, as a field
  write does, with the check known to the lifetime checker as the write's is (#620). It does not
  wait on #1510, which is the same hole for a pointer a program takes itself; if #1510 is closed by
  refusing `&` of such a field, this entry stays.
- `DEBT(payload-address-held)` (`src/tc_immutability.blz`, `TC_const_ways`; #1848, #1092): the
  address of a Result's payload that a function hands back is followed into a `const` binding
  that is a pointer, and no further. Held by a `mut` binding or in a value (`mut h = held(&r.value)`
  then `*h.p = 2`), or kept by a function (`put(&h, &r.value)`), a write through it is accepted, as
  one to a `const` is. Closing it is DEBT(const-held-address)'s.
- `DEBT(copy-write-unshown)` (`src/tc_address.blz`, `TC_copied_slots`; #2018): a method's write to a
  copy is refused where the method answers nothing and the copy is shown to be of a value that stays.
  Accepted, and lost: where the callee returns the copy through a local (`const x = b.n return x`),
  a match arm, a `??`, a parameter by value or a literal, or on one path only; `return *b`; and a
  method called for its answer (`lst(&b).pop()?`), which is right on a copy in other programs.
- `DEBT(own-name-unread)` (`src/tc_must_read.blz`, `TC_take_hidden_back`): in
  `mut v: Vec<Result<i64>> = mk(v)` under an outer `v`, a result written through the new `v` and
  read by nobody is accepted, where the same program with a `w` is E_UNUSED_RESULT. The mend isn't
  built yet, and goes into a patch of this line: ask `TC_sole_holder` before the binding is made,
  and nothing takes a type back there.
- `DEBT(closure-loan-unshown)` (`src/tc_closure.blz`; #1820): a closure's pointer parameter is taken
  for a loan where the function that calls the closure takes the address itself, or hands the
  closure to one that does (`TC_lends`). Elsewhere only `last = c` is refused, and `out.push(c)`,
  `h.n = c` or a copy stored later is accepted: under a walk (`c.walk(fn(q) … end)`) or an element
  of a `Vec` that a lent slot was put in, in a closure inside the closure that is lent it, and
  where another function answers the address (`f(s.at(i))`). Closing it takes what the CALLER
  lends, followed down every call.
- `DEBT(write-mask-escapes)` (`src/tc_mutparams.blz`, `ReachWalk_visit`): the write summary
  follows a parameter through the locals that hold it, but not an address that leaves the body —
  stored into a field or element, held by a struct or variant literal, returned, or handed to a
  call that names no declaration (a closure parameter) — so a `const` handed to a callee that
  writes through what a call of its own hands back, or through a literal that holds the address,
  is accepted, in both spellings. (The caller's side is judged: `*id(&n) = 2` and `const p =
  id(&n)` then `*p = 2` are `E_ASSIGN_CONST`, `TC_const_ways`; and a Result's payload is asked of
  `src/tc_address.blz` too, which follows the address itself.) Counting every such escape as
  a write (measured on #1092: 134 sites, 14 programs, most of them a pointer LOADED from the
  parameter's storage being read out — `get` on a `const` map of pointers) refuses reads. Closing
  it: decide what a `const` covers once a pointer to it, or loaded out of it, has left the
  function, then judge a returned address as an alias of the argument in the caller (#1092).
- `DEBT(const-held-address)` (`src/tc_immutability.blz`, `TypeChecker_reject_const_storage_write`):
  inside one body, inline `&` (`(*(&s)).n = 2`) and `const` pointer bindings initialized from
  `&<const>` (`const p = &c` then `*p = 9`) are judged, while a write through a rebindable `mut`
  local (`mut p = &c` then `*p = 9`) or a pointer loaded out of a `const` container/Result
  (`m = got.value` then `m.f = 1` on a `const got`, or `p = v.data` then `raw(p[2]) = 7`) is not
  judged, nor that local handed to a call that writes through it. Holding `mut` locals and loaded
  pointers as roots (measured on #1092: 41 sites, 17 programs, nearly all a pointer loaded out of
  a `const` `Result` or `Vec` and written) is the same open question as `write-mask-escapes`.
  Closing it: that decision on the lifetime model, then judging those routes at each write and
  call (#1092).
- `DEBT(write-mask-flow)` (`src/tc_mutparams.blz`, `MutParams_reach`): a local that holds an
  address a parameter holds is taken to hold it everywhere in the body, so a write through it after
  a store that replaced that address counts as a write through the parameter. Eight programs (six
  shapes) that master accepts and that write only what the body stored are refused for a `const`
  caller (`E_ASSIGN_CONST`): `mut c = *x`
  then `c.q = &own` (or `= H.alloc(a)`, or `c = N { q: &own }`) and `c.q.f = 9`, `set(c.q, 9)` or
  `wrn(&c)`. The caller's fix is `mut`. Closing it: holders per program point, where a store that
  replaces the address at a place ends what that place held, joined over branches and loops
  (#1092).
- `DEBT(write-mask-depth)` (`src/tc_mutparams.blz`, `MutReach_carries`): a function's write
  summary says whether it writes through a parameter, not how far past it. So the address of a
  body's own copy, handed to a callee that writes only the copy's own fields, is read as reaching
  the caller whenever the copy holds an address. Refused for a `const` caller (`E_ASSIGN_CONST`)
  although the caller's storage is unchanged: `mut c = *x` then `c.setk()`, and
  `fn w(x: N) wk(&x) end` with `wk` writing only `p.k` (#1093). A write through such an address
  inside the body is judged by how far it goes (`pc.k = 9` accepted, `pc.q.f = 9` refused).
  Closing it: record per parameter how far past it the body writes (one address for `p.k`, two
  for `p.q.f`, without bound when a callee's summary is not finite), and count a call when that
  reaches the argument's distance from the caller's storage (`MutReach_need`).
- `DEBT(cv-chain-written-facts)` (`src/contract_verifier.blz`, `CV_lower`): a fact a fused
  chain's closure establishes flows to the next closure's call only over values nothing the chain
  runs can write: the loop's own operands, a global, and a captured binding no closure of the
  chain writes and whose address its declaration never hands out (`CV_binding_fixed`). A field read
  through a pointer (`filter(fn(b: *Box) … b.v > 0 …).map(… require b.v > 0 …)`) and a captured
  `mut` binding some closure of the chain assigns give no fact at all, even where nothing that
  runs between the two calls writes them, so such a `require` stays a runtime check. Closing it:
  order the writes — a fact over such storage holds at a later call where no code that runs
  between the two (the rest of the closure that established it, every closure between, what they
  call, the clauses before the goal) may write what it reads, judged by the alias model
  (`src/cv_alias.blz`, `CVWrites`) over those closures' bodies, with a grid row per write
  position and the chain fuzz extended to pointer elements.
- `DEBT(cv-event-ensure-facts)` (`src/contract_verifier.blz`, `CV_callee_facts`): a callee's
  `ensure` is a fact where its call returned, but a machine event fired is no function the
  verifier resolves a call to — its transition has no body, and its operands fill the event's
  parameters after the machine — so an event's ensures are no facts where it is fired, and a
  `require` after `b.deposit(5)?` that the event's ensure implies stays a runtime check. Closing
  it: resolve a fired event to its transition, map the call's operands onto the transition's
  parameters as codegen does, read its ensures as a function's are (`CV_decl_facts`), with the
  vacuity verdict `ContractVerifier_check_transition` reports; grid rows and their false
  neighbours.
- `DEBT(cv-substmap-name-scan)` (`src/contract_verifier.blz`, `CV_unknown_by_name`): a
  `SubstMap` holds its bound names, unknown names and struct shapes as plain lists, and every
  question about a name — `CV_unknown_by_name`, `CV_marked`, `CV_in_shape`, `CV_binds`,
  `SubstMap_find` — scans a whole list, testing each entry as the name, a field path off it
  (`CV_is_field_of`, a prefix test) or a field a write through another receiver may alias
  (`CV_may_alias`, a suffix test). A lookup costs the map's size. Taking a callee's ensures
  as facts binds every call value and place a path holds, so the maps grew: on the
  self-compile (`tools/work_budget.sh --profile`, against master f513273f) these scans made
  2.77M of the 9.29M calls the change added, 0.65 of the +1.19 points of calls per token
  the budget was raised by. Closing it: look a name up in a map without a scan — an index
  beside each list keyed by the name and by each of its field prefixes, and one keyed by
  the last field of each entry for the alias test, kept in step by every writer
  (`SubstMap_add`, `SubstMap_unbind`, `CV_drop_binding`, `SubstMap_copy`) — and lower
  `tools/work_budget.txt` by what it saves. About half of the scans' share is exact-name
  lookups (`SubstMap_find`, and `CV_unknown_by_name`'s own test); `CV_merge_map`, which runs
  `SubstMap_find` for every name of both maps it merges, is the quadratic part left, and the
  prefix and suffix tests need indexes of their own.
- `DEBT(cv-generic-ensure-tvalue)` (`src/contract_verifier.blz`, `CV_decl_facts`): a generic
  callee's `ensure` that reads a value of its type parameter is no fact at its call, even where
  the call's instance binds the parameter to an integer type: with `gid<T>` ensuring
  `result == x`, `const r = gid<i64>(x); need(r - x + 1)` keeps need's `require n > 0` a
  runtime check. The decline is right for a float instance (`x + 1 > x` fails at 1e17) and
  for a call inside another template, where the instance is not known. Closing it: at a call
  whose type arguments are concrete integer types, read the clause with each type parameter
  as its argument (the instance codegen emits), keeping the decline for a float argument and
  for a call whose type arguments are themselves type parameters; grid rows for an `i64`, an
  `f64` and a template-to-template call, each with a runtime neighbour.
- `DEBT(cv-template-call-value)` (`src/contract_verifier.blz`, `CV_touches_template_value`): a
  call in a generic body through a receiver typed by a type parameter (`x.get()` on `x: *T`)
  is recorded with a dependent type, so the template declines its value even where every
  declaration it may run returns the same integer type, and an `ensure` about its `result`
  gives no fact there: `need(x.get())` with every `get` ensuring `result > 0` stays a runtime
  check. An ensure about an operand that is no value of a type parameter does reach the
  template, through the call's whole callee set (`CV_return_facts`). Closing it: when every
  declaration in the call's callee set returns one integer type, read the call's value as
  that type in the template (a float return, or returns that differ, keep the decline); a
  grid row where both declarations ensure `result > 0` (proven) and one where one does not
  (runtime, with a neighbour that stops).
- `DEBT(cv-bound-arity)` (`src/contract_verifier.blz`, `check_implied_proof`): at most two
  hypotheses are summed, so a goal needing three bounds at once (`a + b + c > 0` from `a > 0`,
  `b > 0`, `c > 0`) is not proved. Closing it: sum any subset of the bound hypotheses whose
  difference from the goal is a constant, bounded by the hypothesis count rather than a fixed
  arity, with the engine's cost measured on the corpus.
- `DEBT(arena-handle-frame)` (`lib/preamble.h`, `__blitz_arena_live`; #802): every operation on a
  destroyed arena stops, at its line, by testing the handle's own fields. A handle in a frame
  that has returned — an `*Arena` kept past the function that made the arena — is stack memory
  the next call reuses, so the run stops on it only while the destroy's zeroed fields survive
  there, and faults once they do not: the pointer-tag grid's `kept.handle.scratch.none.none`
  does either by build (listed `varies` in `tools/ptr_tags_grid.known`, with the handle-keep
  cells `handkeep-*.after.kept.*`). **No program reaches this run as written:** L015 (and
  L001) reject every such program statically, a handle a callee kept from inside a holder
  among them (#907), so the runtime case exists only with the lifetime family ablated, as the
  grid runs it — and in the compiler's own build, where the word `unkept` answers for
  a kept handle (`DEBT(unkept-handles-self-compile)`), where the dangling-pointer scan checks it. The runtime check is
  defense in depth behind that guarantee, and both ways of closing it cost more than that layer
  is worth today (decided 2026-11-24, UTC−6). Closing it takes one of:
  1. *A live-serial set, checked builds only.* Each arena gets a 64-bit serial at `Arena.new`, a
     process-wide set holds the live ones, a destroy removes its own, and `__blitz_arena_live`
     also requires the handle's serial in the set. Cost: one hash probe on every checked arena
     operation — the allocation slow path, every reset and destroy, and the entry of every
     runtime function handed an arena (90 of them by `tools/lint_string_site.py`'s count, an
     f-string's formatters and the string leaves among them), in the build `blz run` and
     `blz test` make by default. Estimated, not measured. It catches garbage handle bytes
     deterministically, but leaves an ABA debt of its own: a slot reused by ANOTHER live handle
     reads as that live arena.
  2. *A tagged handle pointer, on top of 1.* `&<Arena local>` carries the low bits of the
     handle's serial in the pointer-tag bits, as an arena-memory pointer carries its page's
     generation, and each runtime entry untags and compares. This closes the ABA case and the
     debt. Cost: 1's, plus a change to the ptr-tags lowering (the address of an `Arena` local)
     and an untag-and-compare at all 90 entries.
  A release build keeps L015/L001 as its only guard either way.
- `DEBT(dangle-handle-read-per-free)` (`lib/preamble.h`, `__blitz_dangle_handle`; #958): the
  dangle scan checks that no live memory holds the handle an `unkept(...)` destroy retires by
  reading the memory of every live arena at every execution of that destroy, so the read grows
  as **handles retired × live arena bytes**. On the compiler's sources each input costs 30–62×
  master's scan (`codegen.blz` 3.4 → 212 s, `api.blz` 2.7 → 163 s, 0.6–4.2 TB read for
  handles); the weekly corpus scan takes 7,830 s on its runner under load against master's
  541 s. The weekly job's limit (300 minutes, `.github/workflows/weekly-dangle-scan.yml`) and each
  input's (720 s, `tools/dangle_scan.sh`; `src/main.blz` takes 335 s under load) are set at twice
  a time measured on the runner under load. No cheaper read keeps the guarantee: once per
  distinct (free site, arena address) misses a keep a later execution makes, since the handle is
  a frame-local `Arena`'s address that the next execution's arena reuses and a callee may keep it
  on some inputs only; reading only the memory handed out since the arena was made misses a
  store into an older object (`o.a = &walk`). The read goes when the frees that write the word
  go — the four in `src/` once the model compiles them
  plain; short of that, reading only what was written between two reads (live chunks marked
  read-only after a read, the pages a store faults on recorded) would cost what the program
  writes instead of the whole heap per free.
- `DEBT(g-strings-only)` (`src/codegen_bounds.blz`, `CodeGen_live_call`; #572): only a string
  carries its generation in every build, so in a RELEASE build only a string read after its
  arena's reset or destroy stops; a stale read through a `*T`, a `Vec<T>`'s elements, a
  `HashMap`'s entries, an `alloc T {}`, pointer arithmetic, or a struct or union holding one is
  refused when compiled (L015, or L021 where a function can't be followed) and not caught there at run time. The build `blz run` and `blz test` make checks every
  one of them (a generation in the pointer's high bits; `lib/preamble.h`, "Pointer tags"):
  `tools/ptr_tags_grid.py` runs the L015 grid with the lifetime family off, and 784 of its 785
  unsafe cells stop (the other is a dangling stack `*Arena`, not arena memory) while its 782 safe
  ones print the same in both builds. What that build still does not check: a pointer with no
  generation — one foreign C made or was handed back, one stored where foreign C reads it
  (`TC_extern_reach` says which), the address of a stack place — and a target without
  the tags (32-bit, wasm, Windows). Closing it: a generation a release build can afford to check,
  which no measured shape is yet (R116 §2: a check at every dereference).
- `DEBT(unkept-retire-loop)` (`lib/preamble.h`, "What an `unkept` free retires"): a free
  written `unkept(...)` that cannot reuse its memory retires every chunk it frees — the mapping
  becomes `PROT_NONE` and is never reused — and the arena starts on a fresh one. In a unit emitted
  `--checked` (what `blz run` and `blz test` build) the free DOES reuse its memory, because every
  dereference checks its pointer's generation: the loop below runs in 0.38 s. The retiring path is
  what remains while a spawned task runs, for an arena foreign C was handed or holds a pointer
  into, in a unit emitted without pointer tags and on a target without
  them. There, So a
  marked free in a loop pays a mapping made and one retired on every turn where the plain free
  reuses its chunk: 1.6 million resets of a 64 KB arena in a `-O0` run build take 9.9 s and
  3.25 million page faults against 0.19 s and 124, and 109 GB of address space (when it runs out
  a chunk cannot be made and the program stops). Memory no longer grows with it: the shadow
  cells of a retired run go back to the kernel, 3 MB resident where it was 109 MB.
  **What it would take, measured** (R115; this machine, 2 pages used a turn): a turn of
  the plain free is 0.12 µs and a system call that does nothing is 0.29 µs, so no shape that
  enters the kernel once a free comes within a small factor. Taking access away is `mprotect`,
  1.2 µs; a page that is new to the program is 1.0 µs to fault in and zero. Shapes that keep
  the guarantee: chunks carved from one reservation with only the pages a chunk used retired
  and pages released and populated in batches, 2.4 µs a turn where today's is 5.3 (and 8 KB of
  address space a turn where today's is 68 KB); the used pages moved to the next slice
  (`mremap`), 4.3 µs whatever the turn used, which wins past four pages. Each is about twice as
  fast as today and still twenty times the plain free. Every shape measured that reaches the
  plain free's cost reuses an address while a pointer to it may be live, which is the guarantee
  given up: a ring of chunks reused in turn stops nothing once the ring comes round.
  Closing what remains: a check a task's dereference and a free on another thread cannot
  interleave around (the check and the load as one step), and for foreign C a way to take access
  away without the kernel that has a key a chunk (memory protection keys have fifteen).
  written `unkept(...)` that cannot reuse its memory retires what it frees — `PROT_NONE`, never
  reused. The chunks past the arena's first retire whole; the first gives up its header page and
  the pages its unit of work reached and serves on from the rest, its mapping grown at the top
  out of a runway reserved past it (`__blitz_chunk_unkept_slide`), with the pages of the next
  turns made read-write and faulted in by one call a few turns. In a unit emitted `--checked`
  (what `blz run` and `blz test` build) the free DOES reuse its memory, because every
  dereference checks its pointer's generation: the loop below runs in 0.38 s. The retiring path
  is what remains in three cases: (1) while a spawned task runs, (2) for an arena foreign C was
  handed or holds a pointer into, and (3) in a unit without pointer tags
  (`DEBT(ptr-tags-extern-slots)`) or on a target without them. There a marked free in a loop
  pays, every turn, a system call that takes the pages it used away and as many pages new to
  the process: 1.6 million resets of a 64 KB arena in a `-O0` run build take 7.8 s, 3.2
  million page faults and 2.7 MB resident (a mapping made and one retired a turn took 10.3 s,
  3.25 million and 3.3 MB), against 0.19 s and 124 faults for the plain free; and 8 KB of
  address space a turn where it was 68 KB (`test/stale_read/unkept_slide.c` holds the
  bounds). **What it would take, measured** (R115; 2 pages used a turn): a turn of the plain
  free is 0.12 µs and a system call that does nothing is 0.29 µs, so no shape that enters the
  kernel once a free comes within a small factor; taking access away is 1.2 µs, and a page new
  to the program 1.0 µs to fault in and zero. Every shape measured that reaches the plain
  free's cost reuses an address while a pointer to it may be live — the guarantee given up: a
  ring of chunks reused in turn, or a chunk reused at the next reset (a ring of one), stops
  nothing once the ring comes round. Closing what remains: for (1), a check that a task's
  dereference and a free on another thread cannot interleave around (the check and the load as
  one step), after which the free reuses its memory as under `--checked`; for (2), a way to take
  access away without the kernel, a key a chunk (memory protection keys have fifteen); (3) is
  `DEBT(ptr-tags-extern-slots)` and the targets the tags do not reach.
- `DEBT(gen-retire-leak)` (`lib/preamble.h`, `__blitz_chunk_retire`; #573): a page whose
  generations run out — 2^W - 2 of them, W = 24 bits, 16 in the build `blz run` and `blz test`
  make ("Pointer tags") — has SPENT them and keeps its ADDRESS for the life of the process. No
  epoch can recycle it: a stale string may live forever (in another arena, a global, a C buffer),
  nothing traces strings, and every value a page's W-bit cell can take again is one some stale tag
  may carry, so a program that resets forever takes new pages forever. Only the pages a reset
  moves spend generations, the ready ones (the pages the arena reached), and a retirement gives up
  those alone where the chunk is a mapping of its own — every chunk in the build that retires
  (`blz run`, `blz test`), and in a release build on a POSIX target a chunk of 32 MB or more, which
  glibc's malloc would map anyway: the chunk slides past them into a runway reserved above
  it and serves on at its capacity, and the pages successive retirements give up form one mapping
  (the kernel bounds a process's mappings, `vm.max_map_count`: one per 1,024 retirements, measured
  as at most 2 over 2,136). Address space given up per million resets of a kept arena with 1 KB in use per
  turn (this machine; `test/stale_read/retire_cost.c` holds the bound per retirement in the suite):

  | build | 64 KB arena | 64 MB arena | 1 GB arena |
  |---|---:|---:|---:|
  | release, before | 4.0 KB | 3.8 MB | 62 MB |
  | release, now | 4.0 KB | 4.2 KB | 4.2 KB |
  | `blz run`, before | 1.04 MB | 1.0 GB | 16 GB |
  | `blz run`, now | 1.04 MB | 1.1 MB | 1.1 MB |

  At 10,000 resets a second that is 0.9 GB a day in the `blz run` build whatever the arena's
  capacity — 128 TB of user address space lasts 380 years, where a 1 GB arena took 13.8 TB a day
  and lasted ten — and 3.6 MB a day in a release build (it was 53 GB for a 1 GB arena). RSS per
  million resets is about 1 KB in either build (it was 62 to 259 KB in the `blz run` build: the
  header page of each retired chunk and the cells of its pages), and a 1 MB shadow leaf each time a
  runway runs out and the chunk moves to a gigabyte no chunk held (16 KB per million over 140
  million resets of a 1 GB arena). What still holds: (a) a malloc
  block is kept whole, since its pages cannot be freed apart from it — a release build's chunk
  under 32 MB (`__BLZ_MAP_MIN`; its default 64 KB chunk is all ready from its claim and spends every
  page at once anyway, the 4.0 KB above), at most 32 MB a retirement, 1.6 GB a day at that rate;
  mapping those too costs every free of one by the pool's trim a fault per page when it is taken
  again (glibc keeps a freed block below its mmap threshold in its heap): measured, every chunk past
  64 KB mapped made `benchmark/std_stress/vec_grow_reset` take 286,000 page faults where it took
  1,600, 4.6 times as long. And every chunk on Windows and wasm, where a 1 GB chunk still keeps its
  gigabyte at each retirement (Windows, which has no MADV_DONTNEED here, keeps it committed and
  resident too);
  (b) the pages given up are the ready ones, which start at 64 KB (`__BLZ_READY_MIN`), not the
  bytes a turn writes: a turn of 1 KB spends 17 pages, so the 64 KB arena of the `blz run` build
  (1.04 MB per million) is unchanged; narrowing that is a smaller first ready range, which costs
  every arena that fills more a slow-path trip per doubling at its claim; (c) where address space
  is a budget (`ulimit -v`, RLIMIT_AS), a chunk that has retired once holds a runway of 1,024
  retirements' worth past it — 72 MB for one whose arena reached 64 KB — or none when the limit
  refuses it (each retirement then leaves a mapping of its own); `vm.overcommit_memory=2` charges
  a kept page's commit as before (MADV_DONTNEED does not return it); (d) a chunk that retires once
  and is then freed leaves its spent pages a mapping of their own, where a whole retired mapping
  merged with its neighbours — `test/stale_read/fuzz_life.c` at 4-bit generations in the build
  that retires, a churn of pooled, trimmed and re-made chunks, ends with 9,900 mappings after
  29,000 retirements where it ended with 4,000 after 26,000 (at a real width, one per chunk that
  reaches 2^W - 2 bumps, against `vm.max_map_count`, 65,530 by default). Closing it outright needs a
  tag that cannot run out (not 64 bits shared with a length); a wider tag narrows it further.
- `DEBT(gen-retire-32bit)` (`lib/preamble.h`, `__BLZ_ADDR_BITS`): on a 32-bit target the address
  range retirements keep (`DEBT(gen-retire-leak)`) runs out within years — 3 GB of user
  address space at 3.5 MB a day for a 64 KB first chunk reset 10,000 times a second. Closing it:
  there a `string` is a 4-byte pointer, 4 bytes of padding and the 8-byte length word, so the
  padding holds 32 more generation bits (56 in all, shadow cells of 64 bits), which no program
  runs out of; it waits on a 32-bit target that compiles (#537) to be run at all.
- `DEBT(pool-cold-reserve)` (`lib/preamble.h`, the chunk pool; #1031): an arena past its first chunk
  goes on in a warm kept chunk of the same capacity rather than fault in the rest of a cold one, and
  a trim gives back only what is over its bound — where the chunk is a mapping of its own. Four
  parts stay: (1) a chunk under 32 MB in a release build is a malloc block, whose pages may be warm
  already, so it is still filled to its end: with 16 MB chunks an arena that met a cold one takes
  2,300 page faults to fill 9 MB, where a 33 MB chunk takes 3. (2) Off Linux a trim still frees a
  mapping whole, the second bound's included (4), so a burst after an idle stretch refaults all of
  what it gave back there, not half. (3) The pool's bounds count capacities, so a 100 MB chunk taken and barely reached
  makes the next trim give back that many bytes of kept chunks (21 MB of small ones in the
  self-compile of a source 2% larger). Counted by the bytes reached instead, the self-compile's peak
  RSS was 393-400 MB at every `--arena-mb` from 4 to 128, where it is 397-442 MB, but at the default
  it took 3-5% more page faults, its small kept chunks going as the arenas reach each new peak. (4) The
  pool fills its first bound (`kept <= min(live, peak - live)`), where a chunk freed whole usually
  ended below it; a second bound gives back pages of its mappings past half what the arenas hold
  (`__BLZ_POOL_MAP_DIV`, gated on both sides by `test/api_test_arena_chunk_idle.sh`), but never a
  malloc block, which could only go whole. So a program that idles after a burst keeps up to half
  again as much as its arenas hold in mappings, and up to as much again in blocks under 32 MB. The
  blocks count toward the second bound too, so where the pooled blocks alone reach it the mappings
  go entirely: a 40 MB arena held, six 4 MB blocks and a 40 MB mapping pooled, the next 40 MB arena
  filled to 39 MB took 9,985 page faults where the first bound alone left it 5,888. A long-lived arena
  of L MB, then a burst of K arenas of C MB chunks, R times (THP off), master -> this pool: idle RSS
  105.5 -> 97.5 MiB (L 64, C 40, K 4, R 3), 98.7 -> 97.7 (64, 33, 8, 2), 165.6 -> 151.6 (100, 64,
  3, 3), 41.6 -> 61.6 (40, 100, 2, 2): there master freed the 100 MB chunk whole. And a burst that
  recurs pays for the half given back: its 10th of ten bursts took 53,511 page faults where master
  took 51,207 (L 64, C 40, K 4), and 71,939 where master took 76,804 (40, 100, 2). A divisor of 4
  kept 16 MiB less at 3% more self-compile page faults; at 8, 11% more, and the warm-chunk ranking
  failed (`api_test_arena_chunk_cold`). A retirement followed at once by a take of the same
  capacity (`__blitz_chunk_restart`, the whole-chunk branch of `__blitz_chunk_unkept_slide`) trims
  against what the arenas hold without that chunk, a bound lower than the one that holds a moment
  later, so it can give back pages the bound would have kept. Closing it:
  (1) ask the kernel which pages of the block are resident (`mincore`) before making them ready;
  (2) the partial trim with each system's own call; (3) count bytes reached, with a bound that
  keeps the small chunks through a growth; (4) a bound on what is kept while nothing is taken, which
  can go below half once the program is idle without costing a burst that follows at once.
- `DEBT(stop-chain-macos-trampoline)` (`lib/preamble.h`, `__blitz_chain_frames_write`; #541): on
  macOS, a stack overflow's chain reports the caller's frame twice (libunwind repeats the
  interrupted function's return address past `_sigtramp`). Closing it: tell the repeat from a
  real frame by the interrupted context's own frame record (x29), and rerun the macOS job.
- `DEBT(stop-chain-arch-unrun)` (`lib/preamble.h`, `__blitz_chain_signal`; #540): the stop
  chain's signal fields have not run on i386 and armhf (no Blitz program compiles for a 32-bit
  target, #537), on loong64 (the unwinder crashes under qemu) or on other architectures. Closing
  it: run them, through `tools/cross_test.sh`.
- `DEBT(vir-generic-instances)` (`src/vir_lower.blz`, `Vir_callee`; #899): what
  `BLITZ_VIR=<any>` prints lowers a generic body once, as its template is written, and a call whose
  callee differs per instance is one `set` call. The lifetime model's lowering is per instance
  (`Vir_instances`), and has no `set` call, and no tool reads the other. Closing it: print the
  model's lowering, and delete the one by template and `VIR_C_SET`.
- `DEBT(vir-units-by-name)` (`src/vir_lower.blz`, `Vir_lower_body`; #899): the units the compiler
  emits (`src/emitted_body.blz`) are AST it builds after the typechecker, with no binding ids and no
  types, so the lowering keys their locals by name and types their places from the locals' declared
  types and the aggregates' members (`Vir_place_ty`) — a place whose root is an untyped local, or
  that steps through an index, has no type, and a field through it no dereference. Closing it: build
  the units directly in the lowered form, with ids and types.
- `DEBT(vir-no-differential)` (`src/vir.blz`; #899): the lowered form is held to the emitted C in two
  ways. `tools/vir_addr.py`: each address the C takes of a variable, a part of one, an element or a
  temporary is stated by the form on that line for that callee and operand, a temporary as a temporary,
  or is dead with its statement. `tools/vir_runs.py`: on real runs, the calls of each activation are
  those of one path of its body, in order, and a branch that the form settles takes the side it says
  (#1935). Not checked: a path that no run took; which value a copy, a free or a registration is of,
  where it hands no address; whether the form ends a temporary where the C does; an address gcc folds
  away (`&*p`, `&p[0]`, a first member); and the cleanups that a free runs, which
  `tools/lint_effect_edges.sh` holds to the C only as edges. Closing it: compare the two without a
  run, the graph that gcc prints (`-fdump-tree-cfg`) with the form's.
- `DEBT(vir-cleanup-object)` (`src/vir_lower.blz`, `Vir_free_cleanups`; #899): the lowered form
  names every cleanup of the program at each free, as one call on the freed arena, and not on each
  object registered on it. The lifetime model does not read the stand-ins: it runs the cleanups of its own record of
  registrations, in the runtime's order (`Lcm_run_cleanups`). Closing it: lower each cleanup on the
  objects the `cleanup_reg` instructions reaching the free registered, or drop the stand-in.
- `DEBT(l015-rows-issue-state)` (`tools/l015_soundness.py`, `unowned`): that the issue of a listed row
  is still open is asked of GitHub, for the soundness manifest's `accepts` rows, the lifetime model's
  two lists (`tools/lc_model.known`, `tools/lc_model_grid.known`), the L015 grid's listed cells
  (`tools/l015_grid.known`) and the typechecker position grid's listed holes; where `gh` cannot read the issues — the merge train's gate step has no token — it is
  not asked, and each phase says so in one line. A row whose program is mended fails its phase
  everywhere; what goes unchecked there is an issue closed by hand while its program is still judged
  wrongly. The weekly job `tc-grid-weekly.yml` has a token and asks for its own list. Closing it: give
  the gate step a read-only issues token, or ask it in a workflow that has one.
- `DEBT(lc-model-bounds)` (`src/lc_model.blz`, `src/lcm_split.blz`, `src/lcm_values.blz`): twelve bounds of
  the lifetime model end a function as NOT JUDGED, never as accepted: a table index past 2^20 (a
  caller node's slot or access path, a member path, a summary's group: a summary's reference packs
  each in 20 bits, the top four slots C's and the body's own; an allocation site's statement, maker
  and count, which its key packs; and a cell past 2^22, two of which an edge's key packs), 62
  arena names a function (a 64-bit mask), a registered object's cell past 2^22 or its cleanup past 2^18, 400 rounds of a body's walk,
  12 of a recursive group's, 248 of the cleanups that free arenas in one free and as many of those
  whose effects must settle, 4,096 registrations one state keeps in order, 268,435,456 edges and
  registrations the cleanups of one free go over, as many bytes of the walk's memory they take, 524,288 of the same and of what the callees hand on over all the walks of one recursive group (`LCM_GROUP_CLEAN`; #1748), 65,536 reads after a free one summary keeps, and 512 cells that C
  holds or one call of a C function may store in (`Lcm_c_many`). A thirteenth ends nothing as not judged and costs precision only: a body split by what its conditions are known to be (`src/lcm_split.blz`) is not split where the split would make more than twice its block count plus 64, so a free and a read under two exclusive tests stay one path there — k conditions tested in turn and then again need 2^k copies of the block between, and the model's own source under `BLITZ_LC_MODEL_CHECK=1` took 1,089 s with a bound of eight times, and 134 s with a split cut off at twice. The split by which arena each pointer is to (`src/lcm_values.blz`) has the same bound, for the same reason; the safe programs it gives back take at most 2.1 times their blocks. A fourteenth costs precision only too: a path keeps one by one the edges it stored out of a site's newest object up to eight (`LCM_ROW_KEPT`), and past them reads the object's row whole, as the one graph of the body has it — a function of 800 loops that each store a list's head into a new node keeps 2 GB in its states at 400 loops without the bound, and 314 MB at 800 with it (135 MB before a path kept any). Closing that one takes a state that shares the rows it did not change with the state it was copied from. A fifteenth costs precision only as well: a callee's store is kept out of the objects a body makes that hold no pointer where at most 16 of its allocation sites make one (`LCM_PLAIN_APART`); in a body with more it is kept at each, as at any object. Of 846 ordinary programs 93 in 100 have no body past it; without it the model takes 1.4 times the instructions over the compiler's own source, 1.08 with it. Closing that one takes a state in which the text a local may point to does not cost an edge per object. A sixteenth costs precision only: the last reading (`Lcm_last`), which keeps the members of a caller's object apart where a finding would stay without it, goes by at most 40,000,000 cells in a program (`LCM_LAST_WORK`), and what is left past it keeps the reading it had. A refused program of 20,000 lines takes less than a million; the compiler's own source with a finding planted in `main` takes 1.5 times the time with the bound and 3.5 times without. Closing it takes a member's node that doesn't make the walk of all that an object reaches longer. Closing it takes a name set wider
  than one word, tables whose index no key or reference packs, and a bound read off the body for the rounds (each state is finite
  and only grows, so a walk ends without one).
- `DEBT(lc-model-own-clone-summary)` (`src/lc_model.blz`, `Lcm_copy_shares`; #1584): a copy of a value that holds one
  of std/'s owners (a `StringBuilder`, a `Buffer`, a JSON value: `DeclIndex_clones_itself`) calls that owner's `clone`,
  and the model reads such a member as sharing all its operand leads to. Sound, and it refuses safe programs: one of
  them inside a derived clone or a container's, read after the source's arena is freed. Closing it takes lowering a derived `_clone` and an instance's
  `__deep_clone_into` as the calls they make, one rule shared with codegen's `CodeGen_dc_copy_expr`, so each callee's own
  summary applies.
- `DEBT(lc-model-arena-copy)` (`src/lc_model.blz`, `Lcm_copy_handle`,
  `Lcm_bodyless_holds` and `Lcm_call`; #1119): an arena is in one place at a time, and to copy a value that
  holds one moves it. A move out of a whole binding is followed: the binding holds none after it
  (`Lcm_gone_apply`), and a use of it there is a finding, a second move out of it among them, as the move of a destroyed arena is. A body that copies one out of a member, an element, a
  payload or through a pointer
  (or hands one by value to a task)
  (a generic function's instance among them: its body is judged with the type its parameter is bound
  to), keeps a call's result holding one its callee neither made nor was handed by value, runs a fused chain with a closure that
  takes a value that holds one (the chain's loop copies it from step to step and names no type:
  `Lcm_args_agree`), or calls a callee with no body the model walks (a derived or
  synthesized helper, an FFI or `@extern` declaration) whose result, or a pointer operand's pointee, holds
  one other than an `Arena` itself, is NOT JUDGED by the lifetime model. So is a body that writes a value
  holding an `Arena` (an `Arena`, or a struct or payload with one) through a pointer or into an element
  anywhere on the written place's path — `raw(p[0])`, `p.a`, `p.h.a`: how a callee or a closure writes a
  parameter's or a capture's memory (`Lcm_overwrite_handle`) — and a body that hands its caller's arena
  to a bodyless callee whose declaration marks that pointer `@writes` (`Lcm_declared_c`): the arena
  written over is dropped with the tasks it would join, while the model keeps its name and would take a
  later free of the place as their join. A write into the body's own memory is judged: a
  local, or a member of one, holds the arena written in place of the one it held (`Lcm_store`); any other
  place of it then names both arenas, and a free of two names joins nothing. After a `@writes` call on one
  of the body's own arenas its name is no longer one arena, so a free of it joins no task and ends no
  registration (`Lcm_one_arena`). The
  declaration is the trust boundary: a C function marked `@writes(none)` that writes an arena anyway is
  not seen. A write through a pointer into an object one allocation made new (an `alloc`, or a
  generated allocator: `T.alloc`, `T.alloc_tracked`, `T_newTracked`), reached at its start (no element
  step, and no pointer moved by an offset: `o1 + 1` may be the adjacent object) and with no write holding
  an `Arena` to it on any path since, is judged too: a new object's bytes are no live value's, so the write
  drops no arena (`LcmSt.zk`, #1457). Only the first such write is judged, so an object with two `Arena`
  fields has its second field's write not judged. Safe shapes are still lost: an `alloc`
  literal's own write is that first write, so a later `h.a = Arena.new(…)` after `alloc HA {}` is not
  judged — the literal's value holds no arena, but the model does not read that off the value
  (`test/test_lc_model_safe_rejects.blz`). The model's "0 unsafe
  accepted" is a measurement on the gate's cases (1,597), the grid (2,267 cells) and the probes of the
  reviews, not a proof: a copy made where none of these rules looks is accepted. The model loses a held arena along two paths (a
  type parameter holds none, so generic containers and functions drop it; an arena a callee makes that escapes by value through
  a pointer or inside an object is not in its summary), and a free through one copy would go unseen through the other. A
  local's or a caller's value keeps each `Arena` it holds by value in a cell of its own (#1386), but a call's result whose
  members are not each one new arena of its own keeps every arena it holds under one name, and an object on the heap keeps
  them in one cell: a free of one of them is taken as a free of each, and a free of one joins no task and ends no
  registration by the name alone (`Lcm_one_arena`). **It leaves the ownership-transfer
  idiom not judged** — an `Arena` moved by value to a consuming function, or returned — so the model
  cannot replace the checker while the debt is open. Closing it makes the 8 `runs_unjudged_*_s` safe twins of
  `test/test_lc_model_safe_rejects.blz` ACCEPTED, and then nothing shows that a body's not being judged must
  pass to the bodies that read its summary (`Lcm_sum_of`, #1420): the same change replaces them with twins
  whose body is not judged for a cause that stays. Measured over 1,723 tracked `.blz` files: 11
  accepted programs become not judged (rosetta/022_arena_lifecycle and its
  `rejects/received_not_destroyed_bad.blz`, `test/test_l004_byvalue_transfer_ok.blz`,
  `test/test_l004_receiver_transfer_ok.blz`, `test/test_with_arena_return_ok.blz`, four
  `tools/lc_model_safe/handed_own_*`, `tools/lc_model_safe/a04_*` and `a05_*`); 0 of the 347 usability
  verdicts and 0 grid cells move. Two ways to close it: the rule narrowed to copies that leave a second
  live handle (measured: 5 of the 11 still not judged, so the liveness it rests on must be proven), or
  the two paths modelled — a type parameter that may hold one with `hkeep`/`hret` through generic
  summaries, a fresh-arena reference at a path minted per call — about 150–200 lines, with the 62-name bound and the cost on generic bodies measured. A rule
  that also counts a type parameter as holding one is not a way: it stops judging all 46 accepted
  usability programs and 260 tracked ones. The fused chain's loop rule is kept on that argument
  alone: no unsafe program it stops is known. A `Vec` whose element type holds an `Arena` gets an
  element only through a generic call with such a type argument (`Vec.new`, `push`), which leaves
  the body that makes it not judged and the program with it; one made without (zeroed by `alloc`)
  is empty, so the loop copies nothing. Without the rule, the safe program of a chain over a zeroed
  `Vec<*H>` goes from not judged to accepted, and no unsafe program tried moves.
  Whoever judges a body that stores an arena into an object made earlier asks again whether `Lcm_own_in_object` may name an
  arena whose object is one of several: today no such body is judged, and that is what it leans on
  (`doc_that_owns_its_arena_given_later_s` and `_u`).
- `DEBT(lc-model-flat-moved)` (`src/lc_model.blz`, `Lcm_flat_refuse`, `Lcm_flat_meet`; #1632): a body is
  not judged when a pointer is moved (`p + k`, `raw(p[i])`, an operand C writes
  through or keeps, a pointer C returns or writes out into what it was handed) inside a value that a pointer
  was made to point into by `&value.member`, when that value's type holds a pointer or an `Arena`,
  or a pointer is stored in it. Such a move reads and writes the pointer beside the member as a
  number, or leaves a pointer in a word of another type, and a value read with no pointer in its type is
  read with no edge, so the copy was invisible: programs the model accepted run to a use-after-free under
  ASan (`test/test_lc_model_flat_moved_rejects.blz`, `tools/lc_model_unsafe/flat_*.blz`).
  The two facts are kept per value and go through summaries, a spawn and a closure, so the address
  may be taken in one body and moved in another. C is taken to use an
  arena's handle by the runtime's functions alone: to read none of its words, and to give out no address of
  one, nor any that it reached through one (IDIOMS, "Calling a C library"). One after the handle is a move. The address of a member is noted only where one of its
  struct type may be moved at all, which the graph of `src/lcm_reach.blz` answers (`LcmReach_goes`), at
  the member's type, which rests on a `ptr` giving no pointer of a type back (SYNTAX; T044 for a sum with one); a
  move is noted at the pointer's, and the two meet only at one of both (`Lcm_flat_one_pointer`, with
  the proof). So the rule holds for a pointer to anything, and leaves none of the compiler's bodies
  not judged; asked of every member's address instead, with no graph, it left 1,509, most of them a
  `*Vec<..>` moved over a table's buffer where the address of a member of that type was also taken.
  A derived cleanup takes such addresses too (`Emitted_destroy_place`): a safe owner is not judged where an
  element of a container it holds has its deriving part anywhere but at its start, and a value of that part's
  type is pushed into some container: 6 of 66 drawn safe owners that were accepted while such a part
  was not cleaned up (#1337).
  It is a fence and not a bound: the model keeps no extent
  for a member, so a move that stays inside the numbers of such a value is not told from one that
  reaches the pointer. A callee's move over an object
  it made itself, and made to hold no pointer and no `Arena` (a text's bytes), is not said to its
  callers (`Lcm_flat_own_plain`; what its maker says, `LcmF.site_plain`, and not the type of the pointer
  that read it, which may be to the numbers at the start of a larger object of C's or of a callee's): a caller has one object for everything a call made, so such a
  move met the address of a member of a node the same call made. The maker's word goes through the
  summaries (`LcmSum.plain`). A move that leaves its object's bounds is not this
  debt's: `raw(p[i])` checks no bound, so the run doesn't stop there, and past the end of an object it
  may read, as a number, a pointer of the next object of the same arena. That is an error of space and
  not of time; the model accepts it and doesn't answer for it (decided on #1632): "no unsafe program
  accepted" is said of programs whose moves stay inside their objects. A pointer to a value that
  holds none, returned by an `@extern` or written out by one, is noted as a pointer inside each
  operand and as one moved there, since one declaration is that of C returning a member's address and
  of C returning one past it: a struct with a pointer handed to such a function leaves the body
  not judged, the safe use with it (`tools/lc_model_safe/flat_inside_returned_by_c_member_alone.blz`).
  So is each such pointer in what the result, or what C writes to, leads to, through pointers too
  (`Lcm_flat_led`). Where all of it holds pointers alone the two notes of one call do not meet, for C is taken
  at its word on the types it declares, but those of two calls do: one may hand back a member's address and
  the other the word after it. A note says which call it is by, and in a loop, a recursion or a summary it is by
  several (`Lcm_flat_by`). The price is bindings that make or fill an object with numbers or text in it of a value
  that holds a pointer: 13 safe programs of the gate, which their declarations do not tell from the unsafe ones.
  The runtime's own functions are not asked: the two that take a pointer and return one are
  allocators. Not covered either: a pointer C
  moves that it read out of what it was handed, or keeps and hands back in a later call (the member's
  address of an operand of an earlier call is not noted: noting it over everything C keeps loses a
  binding that opens a handle after one that keeps a configuration). Closing
  it: `p + k` and `raw(p[i])` retired from the language outside std's containers (#1632, decided),
  after which the fence has nothing to refuse in a program and is removed; or, in the model, an extent
  per member.
- `DEBT(lc-model-why-c-read)` (`src/lc_model.blz`, `LcmSum.raf_c`; `BLITZ_LC_MODEL_WHY=1` alone): a
  reason the lifetime model gives because it takes an `@extern` at its widest names the rewrite that is
  right whatever the C does (`Lcm_c_rewrite`; IDIOMS.md, "Calling a C library — `@extern`"; #1391), and a
  callee's read after a free carries to its callers whether a C read made it. That flag is text and takes
  no part in a group's settling (`Lcm_sum_eq`), so in a group of callees that call each other, a flag one
  member gains in the group's last round reaches its callers' reason a round late: the reason then gives
  no rewrite. It changes no verdict and no line without `BLITZ_LC_MODEL_WHY`. Closing it takes the flag
  in the group's settling, with a bound on the rounds it adds that keeps every verdict.
- `DEBT(lc-model-runtime-arenas)` (`src/lc_model.blz`, `Lcm_c_made_mem`, `Lcm_c_keep`,
  `Lcm_frees_c_made`; #1260): an arena std/'s C made — a channel's slabs — is read by the lifetime
  model as lib/'s to manage: a pointer std/'s C keeps into such an arena is no hold (the runtime does
  not read a slab after it frees it), and a free std/'s C does of such an arena in ANOTHER task frees
  nothing of this body's. What the calling task itself reaches of such an arena is stale at the free,
  like any memory (a value read out of a slab after its receive is committed is rejected). The
  reading is of lib/ as a whole, not of a statement at a declaration: no word a declaration has says
  "the arena this call frees is one this C made, and no other task was handed memory in it". An
  `@extern`'s C is not read so — a pointer it keeps into an arena of its own that a later call frees
  is rejected (`tools/lc_model_unsafe/c_own_arena_kept_then_freed.blz`). It would be wrong for a
  runtime that handed two tasks pointers into one slab: `lib/preamble.h` hands a slab's memory only
  to the task between a `*_begin` and its `*_commit`, under the channel's lock. It is a reading of
  std/'s own code and no other: only std/'s bodies call the functions it is about — a program's
  Blitz naming one is `E_PRIVATE`, and a C header it binds that writes one, or any other name lib/
  defines at file scope and does not mark `blitz:public`, or any name of the `__blitz_` namespace,
  is `E_EXTERN_STD_PRIVATE` (`src/extern_header.blz`, `TC_check_extern_header`; the set is read off
  std/'s declarations and lib/'s definitions, `Extern_names`). The check's limit: the header is read
  as it is written, before C expands it, and by a smaller reader than C's. It misses a name that `##`
  pastes together; a file reached by an `#include` through a macro, by `%:include`, by a `<...>`
  header, by an `#include` on a first line that starts with a byte-order mark, or from a header that
  is a symlink into another directory (C looks beside the link, the reader beside its target); and
  text it takes for a comment or a string and C does not: what follows a lone
  carriage return after `//`, and what follows a raw string (`R"(...)"`) that holds a quote. For
  std/'s private functions the emitted C guards all of these (`CodeGen_extern_guard_open`); for lib/'s
  other names it does not, so none of them is stopped there. Three more are stopped for neither: an
  `__asm__("name")` label, which names a symbol in a string; a header that sets out to lift the guard
  (`push_macro`, a redefinition in a `<...>` header); and C that reaches the runtime's memory by an
  offset from an `Arena*` and writes no name. For a name a public macro expands to, no
  guard that reads only the tokens C has expanded can stop it and keep the macro: a header that
  writes `println(1)` and one that pastes `__bl` and `itz_println_auto` together expand to the same
  tokens, so it accepts both or refuses both. That is a limit of such a guard and of no other;
  guarding the names no public macro expands to is not done. Closing each: (1) the reading takes a
  statement for it at the declaration (which arena a call frees, when it is one the C made) and the
  model reading that statement in place of "std"; (2) a name of lib/'s the reader misses, by any of
  the ways above, (3) the header that lifts the guard, and the `__asm__` label take the same change: a
  bound header compiled in a translation unit of its own, against a header of the runtime that
  declares its public names and nothing else. The runtime's functions are `static inline`, so a name
  that header does not declare is not there to call, however it is spelled, and no guard is left to
  lift; (4) the offset from an `Arena*` is C against its binding's statements, as any C that writes
  where it says it does not: not achieved yet, and no check of names is one for it.
- `DEBT(lc-model-c-own-arena-object)` (`src/lc_model.blz`, `Lcm_c_makes`; #1519): a call of an
  `@extern` that does not say `@writes(none)` is taken to store, in memory an earlier call kept, a
  pointer to an object it makes in an arena it is handed or its library holds. Where the library can
  hold no arena of the program's, the object it makes in memory of its OWN — an arena of the C's, or
  `malloc` — is not seen, so this is accepted: C keeps `s: *Slot`; `c_make()` (`@frees(none)`) allocates a
  node in a `static Arena` of the C's, or with `malloc`, and does `s->at = node`; `c_clear()`, which states
  nothing, resets that arena, or calls `free` on the node; the program reads `s.at.v`. (The same node
  handed back as a result is seen.) Seeing it costs 15 safe cases of
  `tools/lc_model_safe/`: each binds C that states no `@frees`, which is read as freeing its library's
  own arenas at every call, so a slot C kept is stale after the next one. Closing it takes telling a C
  that frees memory of its own from one that has none: a statement on the declaration, or the default of
  `@frees` on a binding that is handed no arena.
- `DEBT(lc-model-c-kept-arena-write)` (`src/lc_model.blz`, `Lcm_c_stores`; #1519): what such a call stores
  is pointers, and an `Arena` whose address its library holds is not among where, whichever way it came to
  hold it: a call kept the address, or the program stored it in memory C handed out
  (`c_box().x = &a`, `c_box().y = &b`). C that holds `&a` and `&b` and swaps the two `Arena` values on a
  later call is accepted: the program resets `a` and reads a node of `b`, whose memory that reset freed. The same swap by a call handed both and marked
  `@writes(a, b)` is refused. Taking a call to write every arena its library holds, as a `@writes` call
  does, costs a safe case (`c_stores_kept_env`) in a body whose arenas they are, and leaves NOT JUDGED
  every body that calls C while C may hold an arena of its caller's (as `DEBT(lc-model-arena-copy)` says of
  a `@writes` call). Closing it takes a name for an arena that a write can move from one handle to
  another, which is what closes `DEBT(lc-model-arena-copy)`.
- `DEBT(lc-model-frees-is-reset)` (`src/lc_model.blz`, `Lcm_declared_c`; #1095): what a C function
  frees — the arenas of the parameters its declaration marks `@frees` and every arena its own memory
  holds, or, where it states nothing, every arena it is handed or holds — is read by the lifetime model as a RESET: the memory is freed,
  the handle lives. `@frees` does not say whether the C destroys the arena. A C that destroys an arena
  it reached through a pointer leaves the program a dead handle, and the next operation on it (an
  allocation, a reset, the program's own `destroy`) is the runtime's stop in every build; the model
  accepts such a program, and #1095's two destroy programs are the cases. Reading `@frees` as a
  destroy instead would reject a program that hands its own arena to a C that only resets it and
  then destroys the arena itself, as every such program must. Closing it takes stating a destroy
  exactly: a second statement on the declaration for a C that destroys the arena, read by the model
  as a destroy and by the linear check as the handle's consumption (L004), so that the program
  is not asked to destroy it again — a change to that check, not only to the model.
- `DEBT(unkept-handles-self-compile)` (`src/lc_unkept.blz`, `LcUnkept_reading`; `tools/blzc.sh`;
  #924, #1851): no program may write `unkept(...)` on a free (`E_UNKEPT`): one claim of an author's
  hid every later use of the arena's memory. The compiler's own source still does, on four frees
  (`ContractVerifier_check_one`, `LifetimeChecker_check`, `OvfRange_prove_root`,
  `OvfRange_plan_root`). Written plain, the lifetime model refuses them: the holder each hands on
  carries the scratch's handle beside the caller's values, and a store through an object of one type
  is taken to reach the caller's nodes of another. For those four the word answers for what a callee
  kept, the arena's memory and its handle, and a later use of it through the caller's memory is not
  found. `BLITZ_UNKEPT_HANDLES=1` asks for it, which `tools/blzc.sh` sets for the one compile it
  runs, and the compiler honours it only for its own source: an entry file in the `src/` of the tree
  whose `std/` the compile reads its prelude from, beside `src/lc_unkept.blz`
  (`LcUnkept_compiler_source`). For any other program it is `E_UNKEPT_READING`. Where it is on, the
  compile says so on stderr, `verify`'s verdict and the certificate's guarantee name it, and `blz
  cert` lists it and each free under `not_checked` (`test/api_test_unkept_reading.sh`). What the word
  can be wrong about is asked by running: the weekly dangling-pointer scan
  (`tools/unkept_scan.tsv`). Closing it takes a lifetime model that reads the four plain: then the
  word, the reading, its refusal, the scan, retired memory, the variable in `tools/blzc.sh` and this
  entry are deleted.
- `DEBT(lc-dependent-callee-set)` (`src/lifetime_checker.blz`, `LC_callee`, `LC_ty`; #908): a call in
  a generic body whose receiver is typed by a type parameter is read as the call its instances make
  only when they all make the same one — one declaration, one receiver slot, the receiver handed one
  way and resolved to one type. Instances that name different declarations (`x.abs()` bound to
  `P_abs` and to the numeric `abs`), hand the receiver both by address and by value, or resolve it
  to different types (`T` bound to `Holder` and to `*Holder`) leave the call with no callee — read
  as a builtin that keeps nothing — and the receiver typed as the template types it. Measured on the
  corpus (src/, test/, rosetta/, the usability set): 20 such calls, two with two declarations, both
  in test/, neither keeping anything. Closing it: judge the template once per instance binding of
  its dependent calls (the instance keys `ASTNode_callee_in` reads), merging each walk's summary
  into the template's.
- `DEBT(callee-set-readers)` (`src/parser.blz`, `ASTNode_callee`): a call in a generic body
  whose receiver is typed by a type parameter names one declaration per instance and none in the
  template; each instance walk adds its own to the call's set, keyed by the instance. The
  whole-program readers read the union (`ASTNode_callees_n`, `ASTNode_callees_at`,
  `ASTNode_callees_recv_at`) and a pass over one instance's body reads that instance's
  (`ASTNode_callee_in`, `ASTNode_callee_recv_in`): effect, failure and mutation inference,
  `graph query`, `blz doc`, codegen, the contract verifier, the overflow and loop-versioning
  passes and the rest. Still on the template's single callee, which names nothing there: the
  lifetime checker — `lifetime_checker.blz`, `lc_unkept.blz` (`tools/lint_callee_reads.sh` admits a
  single-callee read in exactly the files this entry names). Closing it: those read the set, with
  the region grid and the lifetime pass's cost measured, since a callee where there was none can
  change an L015 verdict; then this entry goes, and the lint admits none.
- `DEBT(lv-callee-checks)` (`src/loop_version.blz`; #787): loop versioning plans only the checks
  written in the loop's own body, so a check inside a function the loop calls stays in the fast copy
  unless the range pass proves it from the callee's parameter facts (a hull known when compiling);
  a bound only the precheck can read (`for i in 0 .. n` with `n` an input) does not reach the
  callee. Closing it: emit a check-free clone of a callee whose every check a precheck on its
  arguments' entry intervals discharges, called from the fast copy only. That is a second C copy
  of a whole function, which must integrate with the function emitter's frame and contract-site
  state, `Reach_unit`, the forward declarations and closure helpers (else emitted twice), plus a
  planner that reads a callee's checks as functions of its arguments' intervals. Measured on
  master 268e975a by a count-only probe over the 1,431-input corpus and the bend_compare ports:
  230 calls in 87 inputs sit in an innermost loop and reach a callee that keeps an add/sub/mul/neg
  check (588 checks); 10 of them (35 checks) are in a loop already versioned. At stake, as an upper
  bound (every check in those callees removed, no precheck paid; user instructions retired):
  vec_grow_reset −21.3%, hashmap −5.3%, bfs −3.0%, json_stringify_grow −1.1%, json_churn −0.6%,
  every other program under 0.1% or unchanged, and k_nucleotide_par +5.8% (it runs more with
  them removed).
- `DEBT(lv-self-recursion)` (`src/loop_version.blz`; #788): a self-recursive function is a loop to
  the range pass (`src/ovf_calls.blz`), whose depth bound needs the entry values when compiling;
  loop versioning does not read it as one, so a recursion whose depth is an input keeps its
  counters' checks. Closing it: version the function at its entry — a precheck over its guard's
  parameter and the counters' entry values selecting a check-free copy of the body whose self-calls
  call that copy.
- `DEBT(ovf-fixpoint-rounds)` (`src/ovf_range.blz`, `OvfRange_mark_program`; #852): the range
  pass walks the program again, round by round, until no parameter fact or call result narrows,
  and stops after as many rounds as there are roots — enough wherever no fact depends on itself.
  A fact that does through a call (`x = f(x)` in a loop, `f` returning `x - 1`) can narrow by one
  step per round and keeps what the last round gave. Closing it: solve such a cycle's interval
  equations directly — the bound a chain of `± e` steps through it reaches — instead of iterating.
  call that copy. That copy is the same second C function `lv-callee-checks` needs, plus a planner
  that reads a recursion's guard and counters at entry. Measured by the same probe: 81
  self-recursive functions in 33 inputs keep a check (288 checks). At stake, as an upper bound
  (every check in those functions removed): queens −13.3%, nbody −2.4%, mandelbrot −1.4%,
  tree-radix −0.55%, symreg −0.3%, kmeans −0.19%, every other program under 0.1% or unchanged.
- **The Rosetta corpus's tier 2 anchor list.** Proposed: Rosetta Code's task catalogue (the
  corpus's name, published, and answered in every comparison language), which R59 §10 left open.
  Confirm or replace it before tier 2 is filled. The ablation behind it (R59 §6) has its
  instrument and has not been run (#10).
- **The repair set's pass threshold** (release gate step 0; #378). Proposed: at least 27 of 30
  solved, no entry below 2 of 3, nothing reaching GCC. Waiting on the owner's acceptance and on
  the hard tier's baseline and control (#378).
- `DEBT(runner-image-probe-per-file)` (`.github/runner/job_programs.py`, `probed`): whether a
  program the runner's jobs invoke is *probed* — looked up first and skipped where it is absent,
  so `check_image.sh` only reports it missing — is decided per file: one lookup of it in a
  condition or before `&&` makes every use of it in that file report-only. A use elsewhere in the
  same file whose absence stops the job therefore passes the image check and fails in the job. (A
  lookup before `||`, an assertion, makes the file's uses required.) Today each use in a probing
  file runs only once its probe succeeded — `atos` through `$t`, `script` through `HAVE_TTY`,
  `strace` through `ENGINE` — so none is misjudged. Closing it: attribute each use to the lookup
  that guards it, the branch it is in or the variable that lookup sets, which needs the scripts
  parsed as shell rather than scanned. Its marker gets no `debt` issue until #980 is fixed.

## Live follow-ups

- **L020 is an interim boundary** (#924 item 2): an `Arena` held by value in a struct field, or
  as a type argument (of a written type, or of a generic function's instance, #1125), is refused
  because the checker knows an arena only by its binding, and
  #931's shape — an allocation through `&h.arena`, a free through `h.arena.reset()` — is
  otherwise an accepted use-after-free. It is to be lifted when the one model (#902, Phase 2–3)
  supports a value that owns its arena: over the 300-program usability set one program holds an
  `Arena` in a field, and two of the red team's twelve idiom programs do (a type that owns its
  memory: shapes N1 and N2 on #925).
- **The release gate** (self-verification, V12 §8; milestone *Self-verification — release
  gate*). Done: steps 1–4 and 7. Open: step 0, the hard-tier baseline and control (#378); step 5,
  the runtime stream and trace file (#166, #136; `blz profile` and the recipes after the release,
  #232); step 6, `blz mutate`'s full closure (about 49 hours of one machine, run as a release
  step; #163); step 8, containment (#165: C.4 OpenBSD and W.0–W.2 WASM are deferred and stated in
  the certificate as "not checked"); step 9, rerun V12 §9's measurements and publish them with
  the release. Launch work around it: #10 (ablation), #17 (one-command install), #19 (one-page
  site), #20 (pre-public checklist), #617 (launch kit).
- **L015's remaining holes**: each accepted use-after-free is an `accepts` row of
  `tools/l015_soundness.known` with its issue. #904's cleanups, and #906's and #931's arenas in a field, are refused by a
  local rule (L019, L020). A program whose `@extern` is false is accepted too, and nothing on the Blitz
  side can tell it (#1593; `tools/lc_model_false_decl/`). The safe programs that are refused are the rows of
  `tools/lc_model.known`, each with its cause and its issue.
- **The escape cycle, P1** (#640, #648): replay each `Escape:` line against the fix's parent, and
  count `bug` issues closed without a commit keyword.
- **A growing buffer takes room for its next doubling** (2026-11-14, commit `29cbda66`, "Growth
  reserve" in `lib/preamble.h`): shipped; what stays is that the buffer it moved away from needs a
  `Vec` rule making it unreadable after growth.
- **`case Ok(v)` on a call of a function with no return type** fails in codegen, as on any
  `Result<void>` (left by #651).
- **Large programs, five scale limits** (registered 2026-09-29, measurement not scheduled): one C
  translation unit; about 7 KB of compiler memory per source line; two packages exporting the
  same `pub` name; no open polymorphism; the compiler is the only large Blitz program.
- **`main`'s grant is the union of every subcommand's** (`exec("/**")`) until each subcommand is
  its own entry (#310).
- **Rounds 60 and 61** (R60, R61): Round 60's adoption verdicts are unscheduled; of Round 61's
  three actions, defining the guarantee vocabulary in the README is not done, and the third is the
  ablation (#10).
- **Open and not cited above**: #34, #475, #591, #608, #637, #638, #639, #641, #643.

## Closed slugs still named in the tree

A closed debt whose slug a comment, a doc or a gate's self-test still names. Each closing is
recorded in the full ROADMAP in `1043PM/blitz-research`.

- `DEBT(cv-callee-ensure-facts)` — closed by taking a callee's ensures as facts where its call
  returned (`CV_path_return`, `CV_decl_facts`), with `test/api_test_contract_callee_ensures.sh`.
- `DEBT(cv-result-arm-facts)` — closed by giving a `Result` callee's ensures to the `Ok` arm of a
  `match` or `if const` on its value (`CV_ok_arm`), with `test/api_test_contract_result_arms.sh`.
- `DEBT(lc-unkept-caller-memory)` — closed by refusing the word in every program (`E_UNKEPT`), with
  `test/test_unkept_rejects.blz` (#720, #984, #1851); what the compiler's own source keeps of it is
  `DEBT(unkept-handles-self-compile)`.
- `DEBT(lc-arena-handle-keep)` — closed by judging a kept handle in a holder for every program
  (#924); the compiler's own source is compiled under `DEBT(unkept-handles-self-compile)`.
- `DEBT(alloc-binding-instantiation)`, `DEBT(contract-msg-root-lexeme)`,
  `DEBT(contract-subst-model)`, `DEBT(cross-pkg-private-collision)`, `DEBT(fleet-brief-drift)`,
  `DEBT(intrinsic-std-lowering)`, `DEBT(type-as-text)` — closed, each in its own round.
- `DEBT(nested-closure-codegen)`, `DEBT(ufcs-receiver-unchecked)`,
  `DEBT(oom-fail-unreachable-from-stdlib)`, `DEBT(dot-receiver-unresolved)` — closed by the
  Round 42 and Round 56 follow-ups.
- `DEBT(generic-arena-autoref)` (39.9), `DEBT(nominal-type-equality)` (39.8; the `commit-msg`
  hook's self-test uses it as its answered slug), `DEBT(stringbuilder-dep-sites)` (39.12),
  `DEBT(namespace-call-unknown-fn)` (39.2.5b), `DEBT(lc-channel-scan-cap)` — closed by Round 39.
- `DEBT(stop-chain-other-os)` (2026-10-30, #442), `DEBT(stop-chain-portability)` (2026-10-21),
  `DEBT(pre-mangled-literal-type)` (2026-10-01), `DEBT(lc-holder-free)` (2026-10-23),
  `DEBT(type-lexeme-shape)`, `DEBT(l002-field-lifetime)`, `DEBT(wasm-preopen-grant)`,
  `DEBT(wasm-c-env)` (2026-10-21).
