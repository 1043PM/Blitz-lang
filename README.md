<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/blitz-wordmark-dark.svg">
    <img alt="Blitz" src="docs/assets/blitz-wordmark-light.svg" height="72">
  </picture>
</h1>

<p align="center"><strong>A statically typed language, made for AI agents to write.</strong><!-- CLAIM(readme-statically-typed) --></p>

<p align="center">
  <a href="https://github.com/1043PM/Blitz-lang/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/1043PM/Blitz-lang/actions/workflows/ci.yml/badge.svg"></a>
  <a href="src/pkg.blz"><img alt="version" src="https://img.shields.io/badge/version-0.13-blue"></a>
  <a href="src/"><img alt="self-hosted" src="https://img.shields.io/badge/compiler-self--hosted-orange"></a>
  <a href="lib/preamble.h"><img alt="backend" src="https://img.shields.io/badge/backend-C99%20%2B%20GNU%20extensions-lightgrey"></a>
  <a href="LICENSE"><img alt="license" src="https://img.shields.io/badge/license-Apache--2.0%20WITH%20LLVM--exception-green"></a>
</p>

> [!WARNING]
> **Blitz is in alpha and is not ready for production.**<!-- OPINION --> Expect the language, the
> standard library and the tools to change between versions.<!-- INTENT --> We test the compiler's
> checks with programs written to get past them, and we still find gaps, so a
> program that compiles is not yet proven free of memory errors.<!-- CLAIM(readme-alpha-gaps) ref=https://github.com/1043PM/Blitz-lang/issues --> The gaps we know
> of are in the [issues](https://github.com/1043PM/Blitz-lang/issues), and we fix
> them as we go.<!-- CLAIM(readme-gaps-listed) ref=https://github.com/1043PM/Blitz-lang/issues -->
>
> **We are updating the documentation, and it will change in the coming days.**<!-- INTENT -->

Blitz compiles to C99 with GNU extensions, for gcc or clang.<!-- CLAIM(readme-c99-backend) --> A contract the
compiler can prove, it proves.<!-- CLAIM(readme-contract-proven) --> One it can't is checked while the
program runs: if it breaks, the program stops and says where.<!-- CLAIM(readme-contract-checked) -->

```blitz
struct Account
    owner: string
    balance: i64
end

// require/ensure are part of the signature.
fn withdraw(acc: *Account, amount: i64) -> i64
    require amount > 0
    require acc.balance >= amount
    ensure result >= 0
    acc.balance = acc.balance - amount
    return acc.balance
end

fn main()
    mut acc = Account { owner: "ada", balance: 250 }
    println(f"ok — {withdraw(&acc, 100)} cents left")

    const ask: i64 = 9000
    if acc.balance >= ask             // the caller owes the precondition, so it checks
        println(f"ok — {withdraw(&acc, ask)} cents left")
    else
        println(f"refused: {acc.owner} has {acc.balance} cents")
    end

    println(withdraw(&acc, ask))      // a caller that did not check: the program stops here
end
```

```console
$ blz run account.blz
C001: Proven: ensure result >= 0 in 'withdraw' [symbolic]
ok — 150 cents left
refused: ada has 150 cents
precondition: acc.balance >= amount (150 >= 9000) — withdraw(&acc, ask) at account.blz:26
  called from withdraw at account.blz:9
  called from main at account.blz:26
```

`C001` is the compiler reporting a clause it proved.<!-- CLAIM(readme-proven-note) --> `blz verify` also lists
checks left to run time, as `C002`: here, `acc.balance >= amount` at
each call of `withdraw`.<!-- CLAIM(readme-verify-lists) --> The last three lines are such a check firing: the
program exits non-zero, naming the condition, the values it compared and the call
that broke it.<!-- CLAIM(readme-contract-stop-report) -->

`blz doc` prints the same contract, with what the compiler found out about each
clause, from the source as it is when you run it:<!-- CLAIM(readme-doc-projection) -->

```console
$ blz doc account.blz 2>/dev/null | sed -n '/^## fn withdraw/,/^\*\*Used by/p'
## fn withdraw
**Effects.** pure — no effect in it or in anything it calls.
**Uses.** Account

**Behavior.**
- `require amount > 0` — caller-enforced (3 of 3 call sites proven)
- `require acc.balance >= amount` — caller-enforced (0 of 3 call sites proven)
- `ensure result >= 0` — proven (static)

**Witnesses** *(contract-boundary, generated — not executed by `blitz doc`)*:
- `amount = 1` is the tightest pass of `amount > 0` · `amount = 0` violates it → the call stops at its site
**Used by.** main
```

`blz check` runs both transcripts and fails if either output changes.<!-- CLAIM(readme-transcripts-run) -->

## Why Blitz exists

Blitz began in December 2024 as a hobby project.<!-- CLAIM(readme-began) ref=https://github.com/1043PM/Blitz-lang/issues/2361 --> Watching AI change the industry, I saw
that verifying its code the way we verify today's software would become a
bottleneck.<!-- OPINION --> So I designed Blitz, and I keep improving it to be a language that is
reliable, transparent and friendly to AI.<!-- INTENT -->

Blitz is its own compiler, not a fork.<!-- CLAIM(readme-not-a-fork) ref=https://github.com/1043PM/Blitz-lang/issues/2361 --> This
repository starts from one commit; its earlier history stays
private.<!-- CLAIM(readme-one-commit) ref=https://github.com/1043PM/Blitz-lang/issues/2361 -->

The design aims at one way to write each construct, so that a generator can be
held to it, and at intent stated as code the compiler checks rather than as
comments it ignores.<!-- INTENT --> Blitz's user is an AI model: safety comes first, and then
what a form costs a model to get right, in attempts, tokens and context.<!-- INTENT -->

## What the compiler checks

<!-- EVIDENCE(roadmap-as-readme): this table says how each is checked, and each row is held by its own places -->
| | |
|---|---|
| **Errors** | An error is a value, `Result<T>`: pass it on with `?`, default it with `??`, or `match` it. Leave out the one a call gives back, or bind it to a variable that no line reads, and the program doesn't compile (a call that can only report a used-up arena budget, or an event that every state takes, may stand alone); `_ =` drops one on purpose. Blitz has no exceptions to throw or catch.<!-- CLAIM(readme-result-forms, readme-result-ignored, readme-no-exceptions) --> |
| **Contracts** | `require` and `ensure` are proven when compiled (`C001`) or checked while the program runs (`C002`). `blz verify` tells you which, for the calls that your program writes.<!-- CLAIM(readme-contracts-proven-or-checked, readme-contracts-verify-tells) --> |
| **State machines** | A state nothing reaches or a dead end is refused before the program runs. So is a `compose` invariant that can break, with the path that breaks it, up to 50,000 joint states; past that `blz run` warns and `blz verify` fails.<!-- CLAIM(readme-machine-refused, readme-machine-path) --> |
| **Effects** | A program that writes a file through the standard library names the path, or a pattern for it, in its source, or it doesn't compile. On x86_64 Linux, where the kernel has Landlock and seccomp, it keeps the running program from opening or changing files, and from sockets and processes, that its effects leave out, the C it calls after `main` starts included.<!-- CLAIM(readme-write-names-path, readme-kernel-holds) --> |
| **Memory** | Arenas, no GC. What doesn't compile includes a local arena that is never destroyed, a `File` bound to a name and never closed, a string read after its arena was reset, and a function that returns a pointer into an arena it freed.<!-- CLAIM(readme-mem-arenas, readme-mem-unreleased, readme-mem-after) --> |
| **Arithmetic and indexes** | Integer arithmetic gives the exact result, or the program stops at that line. The same for an index outside a `Vec` or a `string`, with `--release` too. `wrapping(…)` and `raw(…)` opt out on purpose; pointer arithmetic isn't checked.<!-- CLAIM(readme-arith-exact, readme-index-stops, readme-opt-outs) --> |

This is a state machine check at work.<!-- NONE --> `compose` puts two machines under one invariant.<!-- CLAIM(readme-compose-invariant) --> Change
the guard `when door.Closed` to `when door.Open` and the compiler reports `V004`,
with a path that reaches the violation:<!-- CLAIM(readme-compose-guard) -->

```blitz
machine Door
    state Closed
    state Open
    state Off terminal
    on open:     Closed -> Open
    on close:    Open -> Closed
    on shutdown: Closed | Open -> Off
end

machine Lock
    state Unlocked
    state Locked
    state Off terminal
    on lock:     Unlocked -> Locked
    on unlock:   Locked -> Unlocked
    on shutdown: Unlocked | Locked -> Off
end

compose DoorSystem(door: Door, lock: Lock)
    invariant not (door.Open and lock.Locked)
    on open: door.Closed -> door.Open when lock.Unlocked
    on lock: lock.Unlocked -> lock.Locked when door.Closed
end

fn main()
    mut s = DoorSystem { door: Door { state: Door.Closed }, lock: Lock { state: Lock.Unlocked } }
    s.door.open()?
    println(s.lock.lock().error)   // the door is Open, so the guard refuses: an Error
    s.door.close()?
    s.door.shutdown()?
    s.lock.shutdown()?
end
```

The [tour](docs/ai/TOUR.md) shows more of the language.<!-- CLAIM(readme-tour-more) -->
[`rosetta/`](rosetta/README.md) has a runnable program for each idiom in
[IDIOMS.md](docs/ai/IDIOMS.md), with its pinned output and certificate; an entry's
`rejects/` are programs the compiler refuses.<!-- CLAIM(readme-rosetta-covers) --> How compiled programs are built and measured
is in [PERFORMANCE.md](docs/ai/PERFORMANCE.md).<!-- CLAIM(readme-performance-page) -->

## How changes are gated

A change reaches `master` through the merge train, which runs `blz check`
on the combined tree of the pull requests it lands.<!-- CLAIM(readme-train-gates) --> `blz check` rebuilds the
compiler with itself, runs the test suite and the Rosetta corpus, compiles every
` ```blitz ` snippet and runs every ` ```console ` transcript in this README and
in `docs/ai/`, and rejects a
standard-library declaration that nothing implements: an empty-body `fn` in
`std/` that is neither a registered runtime builtin nor defined in `lib/`.<!-- CLAIM(readme-check-covers) -->

A `commit-msg` hook, installed by `blz check`, asks a change to the compiler to
say whether it fixes the rule or patches one case
([CONTRIBUTING.md](CONTRIBUTING.md)).<!-- CLAIM(readme-commit-hook) --> `blz lint-docs` holds the `DEBT(<slug>):`
markers in the code and their entries in [the internal list](docs/ai/ROADMAP.md) to the
same set.<!-- CLAIM(readme-debt-markers) -->

## Install

Linux x86_64, with gcc installed:<!-- CLAIM(readme-install-platform) -->

```bash
curl -fsSL https://raw.githubusercontent.com/1043PM/Blitz-lang/master/install.sh | sh
```

```bash
blz run app.blz                  # compile + run
blz run app.blz --release        # compile + run with gcc -O3
blz test app_test.blz            # run the file's `test` blocks
blz verify app.blz               # state-machine, lifetime and contract verification
```

Agents start at [`llms.txt`](llms.txt).<!-- INTENT --> Building from source, other platforms
and the Claude Code plugin are in [INSTALL.md](docs/ai/INSTALL.md).<!-- CLAIM(readme-install-page) -->

## Status

The compiler is written in Blitz
and compiles itself; a fresh clone starts from the C an earlier build emitted.<!-- CLAIM(readme-self-hosted) -->
Breaking changes land on an open version line.<!-- INTENT --> A released line takes no
breaking change except to mend what is wrong, which can refuse a program that
compiled before.<!-- INTENT --> There is no public package registry, language server or
formatter yet.<!-- CLAIM(readme-no-tooling) --> Open work is in the
[issues](https://github.com/1043PM/Blitz-lang/issues) and in
[ROADMAP.md](ROADMAP.md).<!-- CLAIM(readme-open-work) ref=https://github.com/1043PM/Blitz-lang/issues -->

## Documentation

| | |
|---|---|
| [ROADMAP.md](ROADMAP.md) | Where Blitz is, and what comes next<!-- CLAIM(readme-doc-roadmap) --> |
| [CARD.md](docs/ai/CARD.md) | The everyday language as one compile-tested program<!-- CLAIM(readme-card-compiled) --> |
| [TOUR.md](docs/ai/TOUR.md) | The language and its tooling, by example<!-- CLAIM(readme-doc-tour) --> |
| [IDIOMS.md](docs/ai/IDIOMS.md) | The canonical form of each feature and the diagnostics that hold it<!-- CLAIM(readme-doc-idioms) --> |
| [SYNTAX.md](docs/ai/SYNTAX.md) | Syntax reference<!-- CLAIM(readme-doc-syntax) --> |
| [STDLIB.md](docs/ai/STDLIB.md) | String, collections, math, I/O, net, crypto<!-- CLAIM(readme-doc-stdlib) --> |
| [CLI.md](docs/ai/CLI.md) | Commands, flags and JSON output<!-- CLAIM(readme-doc-cli) --> |
| [MEMORY.md](docs/ai/MEMORY.md) | Arena rules and what the lifetime checks reject<!-- CLAIM(readme-doc-memory) --> |
| [STATE_MACHINES.md](docs/ai/STATE_MACHINES.md) | Machine syntax and verifier semantics<!-- CLAIM(readme-doc-machines) --> |
| [ARCHITECTURE.md](docs/ai/ARCHITECTURE.md) | Compiler internals<!-- CLAIM(readme-doc-architecture) --> |

## Contributing

We take no outside contributions while Blitz is in alpha.<!-- INTENT --> Write to
[support@blitz-lang.org](mailto:support@blitz-lang.org) to report a bug.<!-- INTENT -->
[CONTRIBUTING.md](CONTRIBUTING.md) says what to send, and how a change is made.<!-- NONE -->
Report a vulnerability in private, as [SECURITY.md](SECURITY.md) says.<!-- INTENT -->

## License

[Apache License 2.0 with the LLVM Exception](LICENSE).<!-- CLAIM(readme-license-name) ref=https://github.com/1043PM/Blitz-lang/blob/master/LICENSE --> The exception waives the
conditions on attribution, notices and including a copy of the licence for the
parts of Blitz that are compiled into your binaries ([details](docs/ai/LICENSING.md)).<!-- CLAIM(readme-license-exception) ref=https://spdx.org/licenses/LLVM-exception.html -->
The C that Blitz generates from your program is yours, under terms of your choice;
Blitz's own headers, which that C includes, stay under Blitz's licence.<!-- CLAIM(readme-license-generated) -->
