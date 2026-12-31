# Where Blitz is going

<!-- EVIDENCE(readme-doc-roadmap): this page says what Blitz does today and what comes next -->

Blitz is made so that a person can know what a program does and what it can
touch without reading all of it.<!-- INTENT --> Today, for the calls that a program writes, the
compiler says which contracts it proved and which it checks while the program runs; it doesn't
yet say everything it did not look at.<!-- CLAIM(roadmap-says-three) ref=https://github.com/1043PM/Blitz-lang/issues/1488 --> This page says how far that
is, and what comes next.<!-- NONE --> It has no dates: a step is done when it is measured.<!-- INTENT -->

## Today: 0.13, alpha

- The compiler is written in Blitz and compiles itself.<!-- CLAIM(roadmap-self-hosted) -->
- Errors, contracts, state machines, effects, memory, arithmetic and indexes are
  checked as the [README](README.md) says.<!-- CLAIM(roadmap-as-readme) -->
- Releases are built for Linux on x86_64.<!-- CLAIM(roadmap-platform) -->
- We still find programs that should be refused and are not.<!-- CLAIM(roadmap-gaps) ref=https://github.com/1043PM/Blitz-lang/issues --> What we know of is in
  the [issues](https://github.com/1043PM/Blitz-lang/issues).<!-- CLAIM(roadmap-gaps-listed) ref=https://github.com/1043PM/Blitz-lang/issues -->

## Next: 0.14

0.14 refuses programs that 0.13 accepts, so it is a new line.<!-- INTENT(roadmap-new-line) ref=https://github.com/1043PM/Blitz-lang/issues/2213 --> A project's
`blitz.toml` names the line it is written for.<!-- CLAIM(roadmap-manifest-line) -->

- **A write is judged by the place it reaches.**<!-- INTENT(roadmap-write-place) ref=https://github.com/1043PM/Blitz-lang/issues/2213 --> Today a `const` can be changed
  through a pointer that the compiler lost sight of.<!-- CLAIM(roadmap-const-lost) ref=https://github.com/1043PM/Blitz-lang/issues/1092 -->
- **A resource is released once, whatever its type.**<!-- INTENT --> A second release of a type
  of your own stops the program,<!-- INTENT(roadmap-release-once) ref=https://github.com/1043PM/Blitz-lang/issues/2188 --> as a second close of a `File` does today.<!-- CLAIM(roadmap-second-close) -->
- **An enum holds only its members.**<!-- INTENT --> A plain number in its place is refused.<!-- INTENT(roadmap-enum-members) ref=https://github.com/1043PM/Blitz-lang/issues/2055 -->
- **The certificate speaks of your program.**<!-- INTENT --> Today its list of guarantees is
  nearly the same for every program.<!-- CLAIM(roadmap-cert-today) ref=https://github.com/1043PM/Blitz-lang/issues/1488 --> Each line will say what it covers, how many
  places it looked at, and whether that was proven or is checked.<!-- INTENT(roadmap-cert-next) ref=https://github.com/1043PM/Blitz-lang/issues/1488 -->

## Before 1.0

1.0 means that we stop changing how a correct program is written.<!-- INTENT --> Before it:<!-- NONE -->

- **No silent damage.**<!-- INTENT --> A program without `raw` or C code of its own can't corrupt
  memory, race between tasks, or lose a write.<!-- INTENT(roadmap-no-damage) ref=https://github.com/1043PM/Blitz-lang/issues/1571 ref=https://github.com/1043PM/Blitz-lang/issues/1632 ref=https://github.com/1043PM/Blitz-lang/issues/2018 ref=https://github.com/1043PM/Blitz-lang/issues/2020 --> The rule we are after is one writer
  or many readers; tasks that share memory can still race today.<!-- CLAIM(roadmap-tasks-race) ref=https://github.com/1043PM/Blitz-lang/issues/1571 -->
- **Contracts that prove more.**<!-- INTENT --> A clause that is certainly false doesn't compile,
  and a clause can speak about every element of a list.<!-- INTENT(roadmap-false-clause) ref=https://github.com/1043PM/Blitz-lang/issues/1703 ref=https://github.com/1043PM/Blitz-lang/issues/1408 -->
- **C libraries without C glue.**<!-- INTENT --> Structs, constants and callbacks can be bound,
  and the certificate names each C function the program can reach.<!-- INTENT(roadmap-c-bind) ref=https://github.com/1043PM/Blitz-lang/issues/1704 ref=https://github.com/1043PM/Blitz-lang/issues/1402 -->
- **Pointers that say whether they can be null.**<!-- INTENT(roadmap-null) ref=https://github.com/1043PM/Blitz-lang/issues/2105 -->
- **A faster edit loop.**<!-- INTENT --> Changing one function doesn't check and compile the whole
  program again.<!-- INTENT(roadmap-edit-loop) ref=https://github.com/1043PM/Blitz-lang/issues/1427 -->
- **More platforms.**<!-- INTENT --> Releases for macOS on arm64, and Windows through WSL2.<!-- INTENT(roadmap-more-platforms) ref=https://github.com/1043PM/Blitz-lang/issues/17 -->
- **One page of limits.**<!-- INTENT --> What a build that passes guarantees, what it trusts, and
  the gaps we know of.<!-- INTENT(roadmap-limits-page) ref=https://github.com/1043PM/Blitz-lang/issues/1401 -->
- **Published measurements,** also where Blitz loses: how many hidden changes the
  checks catch, and what it costs an agent to write Blitz next to Go and Rust.<!-- INTENT(roadmap-measure-caught) ref=https://github.com/1043PM/Blitz-lang/issues/1713 ref=https://github.com/1043PM/Blitz-lang/issues/10 -->

A formatter, an editor language server and a public package registry come later.<!-- INTENT -->

## What we don't plan

- **A garbage collector.**<!-- NONE --> Memory belongs to arenas.<!-- CLAIM(roadmap-arenas) -->
- **Exceptions.**<!-- NONE --> An error is a value; a check that fails stops the program.<!-- CLAIM(roadmap-values) -->
- **`async` and `await`.**<!-- NONE --> Tasks talk through channels.<!-- CLAIM(roadmap-channels) -->
- **Two ways to write the same thing.**<!-- NONE --> When one form is clearer for the agent that
  writes it, the other goes.<!-- INTENT -->

## How it changes

Open work, by its number, is in the
[issues](https://github.com/1043PM/Blitz-lang/issues).<!-- CLAIM(roadmap-open-work) ref=https://github.com/1043PM/Blitz-lang/issues --> The debts we carry, one by
one, are in the [compiler's own list](docs/ai/ROADMAP.md).<!-- CLAIM(roadmap-debts) -->
