---
name: blitz
description: Write, fix, run, test and verify programs in Blitz (blitz-lang), the statically typed language that compiles to C99. Use when a task involves `.blz` files, a `blz` command (`blz run`, `blz test`, `blz verify`, `blz cert`), or a Blitz compiler diagnostic such as `E_CASE_ARM`, `E_UNUSED_RESULT`, `T044`, `L004` or `V003`.
---

# Writing Blitz

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

Blitz has one way to write each thing, and it is not Rust, Go or Python: a habit from one of
them does not compile, and the diagnostic names the Blitz form. Take the form from the card and
the diagnostics, never from a guess.

## Before writing any Blitz

Run `blz home`. It prints the directory the installed compiler runs from, which carries that
same compiler's documents; every `docs/ai/` path below is under it. Read `docs/ai/CARD.md`
there in full (about 4 KB): the everyday language as one program, compiled and run on every
commit of the compiler.

If there is no `blz`, install it first — nothing below works without the compiler:
`curl -fsSL https://raw.githubusercontent.com/1043PM/Blitz-lang/master/install.sh | sh` installs the
latest release under `~/.local` and links `~/.local/bin/blz` (Linux x86_64; `blz run` and
`blz test` need gcc). In a clone of the Blitz repository: `bin/blz recover`, then `bin/blz link`.

## The loop

1. `blz run app.blz` compiles and runs a program; `blz test app_test.blz` runs a file's `test`
   blocks.
2. A failure is `<stage> at <file>:<line>: <CODE>: <message>`, for example
   `Syntax Error at app.blz:8: E_CASE_ARM: a match arm is ...`. The message, and the `hint:`
   line under it when there is one, give the form to write: write that form. Fix the first
   diagnostic first.
3. When the message is not enough, search `docs/ai/IDIOMS.md` for the code (Grep `E_CASE_ARM`
   in that file under `blz home`) and read only the `###` section it is in. Each section is one
   feature: its canonical form, the habits it rejects, and what each of its codes means. The
   file is about 200 KB: never read it whole.
4. `blz run app.blz --json` prints the same diagnostics as one JSON document: each `errors[]`
   entry has `file`, `line` and a `message` that begins with the code.
5. A program that stops at run time (an integer overflow, an index out of range, a false
   `require`) prints the line, the values and the calls that reached it. The stop is a defect
   in the program: fix it at that line.
6. Once it runs, `blz verify app.blz` checks its state machines, memory lifetimes and contracts:
   `OK: app.blz verified: ...`, or a coded diagnostic to fix the same way.
7. `blz cert app.blz` prints the certificate, one JSON document: each `require` / `ensure` of
   the program and its imports as `proven`, `runtime` or `caller_enforced`, each function's
   effects, and what `main` may touch. `blz doc app.blz` prints it as a readable document.

## Looking things up (under `blz home`)

- A standard-library call (strings, containers, files, processes, network, JSON):
  `docs/ai/STDLIB.md`. Search it for the call or its module's heading.
- A command or a flag: `docs/ai/CLI.md`. Search it for the command's heading, for example
  `` ### `run` ``.
- One declaration's contracts, callers or effects without reading its file:
  `blz graph query app.blz contracts <name>` (also `callers`, `calls`, `effects`, `decl`, `body`).

## The hook

After you write or edit a `.blz` file, this plugin runs `blz verify` on it. It prints nothing
when the file verifies, and shows the diagnostics when it does not: that is the compiler's answer
to the edit you just made. In the middle of a change that spans several edits, finish the change,
then fix what the last answer still reports.
