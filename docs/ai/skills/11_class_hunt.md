# Skill: Hunting a class of defects

**Goal:** find every defect of one class by reading, before each reaches master on its own.
**Applies to:** a checker that accepts what it should refuse (a verifier, the typechecker, a
lint, a gate), after two or three defects that look alike.

## The method

1. **Name the property.** Write the one question that every known defect of the class answers
   "yes", about the code and not about the programs. If it has to name a case, keep looking.
2. **List the places, then read them all.** Every place in the code that could answer "yes",
   each on a line, before judging any. Include what feeds the checker, not only its own file.
3. **Give each place one verdict.**
   - **CLOSED**: the code refuses there. Name the line.
   - **SOUND**: the property holds there and does no harm. Write the argument.
   - **OPEN**: neither. "I could not break it" is OPEN.
4. **Write a program for each OPEN place.** Its truth comes from a run, never from a checker:
   ablate the family and run it under AddressSanitizer. Run it on the checker too. A place with
   no program found stays OPEN, with what was tried.
5. **Close by family**, the places one rule closes together. Use the precise rule where it is at
   hand. Where it is not, fail closed first and count the safe programs lost.
6. **Keep it closed.** Each family leaves its unsafe program, a safe twin and a mutant that puts
   the old line back, in the gate that missed it. The places left OPEN are an issue.

## Worked example: the lifetime model, 2026-12-16

Between 04:13 and 16:18 UTC, seven use-after-frees the model accepted were filed one at a time:
#1270, #1274, #1280, #1283, #1284, #1285 and #1286. Each named its own cause, and none said how
many were left.

- **The property:** where does the model drop a fact and still answer ACCEPTED?
- **The places:** every one in the model, and in what feeds it.
- **OPEN with a program:** twelve families, 51 programs (#1287). At least five of the twelve are
  in the lowering the model reads, not in its own file: a free's cleanups, a scope's end, a
  derived helper's reads, a test's `cases` rows and the ambient arena.
- **OPEN with none:** twelve rows (#1288), each with what was tried. The missing `else` arm and
  the ignored check failures come first there, because closing them costs nothing.
- **Closing:** a prototype that closes all twelve and #1285 takes 9 of 1,146 accepted files out
  of ACCEPTED. Eight of them are one family, `cases` rows, so that family gets its precise rule
  and the rest can fail closed. The prototype passed no gate, and the price on the compiler's own
  source was not seen: the model rejects it before and after.

**What it cost:** one reading of the model (6,805 lines) and of what feeds it, 51 programs, a
prototype, and the count over 1,146 files. The hours are not on the record, so put yours there.

## When not to use it

- **One defect, no second like it.** Fix it and change the gate it escaped.
- **No property in one sentence.** Without it every line is a candidate and the reading has no end.
- **A gate can enumerate the class.** A new axis of a grid costs less and runs again for free.
- **The failure is loud and cheap**, such as a crash on rare input. The hunt pays where the wrong
  answer is silent.
- **The code is about to be replaced.** Read the replacement.

A reading is not a proof. It finds what its question asks for, and a place missing from the list
gets no verdict.

## The review side

A reviewer takes each claim in the description (the rule, each `Limit:` line, each "never" and
"cannot") and writes the program that would make it false. Reading the argument again is no
review: the author already believes it. Three claims fell this way on one day:

| Claim | What broke it |
|---|---|
| a mutant that moves no verdict (#1281) | a program it takes from rejected to accepted |
| `@until` in `std/` true of every channel (#1277) | a channel made in its arena's own cleanup |
| a fact that never matters (#1271) | a program where it does |

Each verdict is broken in its own way. `proven`: build the two programs, or find the step that
needs an assumption no one wrote. `choice`: count its cost again. `not achieved yet`: look for
the unsafe program, because the author has said nothing stops it. `Limits: none`: look for the
first place the rule does not reach. A claim that falls is corrected in the description, and its
program joins the gate.
