# Security

Blitz is in alpha and is not ready for production.<!-- OPINION --> Don't rely on it alone to hold
code that you don't trust.<!-- OPINION -->

## Report a vulnerability

**Report it in private**, with
[Report a vulnerability](https://github.com/1043PM/Blitz-lang/security/advisories/new)
on GitHub or by e-mail to [security@blitz-lang.org](mailto:security@blitz-lang.org), and
not in an issue or a pull request.<!-- INTENT --> Please send the program or the command that shows it, what
`blz --version` prints, your platform, and what you expected to happen.<!-- INTENT -->

## What we treat as a vulnerability

- A program that compiles and reads or writes memory it must not, such as a use after
  free or a data race, with no pointer arithmetic, no `raw(…)` and no C of its own.<!-- INTENT -->
- An integer operation or an index that should stop the program and doesn't.<!-- INTENT -->
- A running program that does what its effects or its `allow` lines leave out, on a
  platform where Blitz [contains it](docs/ai/CLI.md#containment-at-run-time).<!-- INTENT -->
- A release or a package that is installed though its checksum or its signature doesn't
  match.<!-- INTENT -->
- Code of a program that runs while the program is only being compiled or verified.<!-- INTENT -->

A gap that is already in the
[issues](https://github.com/1043PM/Blitz-lang/issues) is known, and needs no second
report.<!-- INTENT --> A compiler that crashes on a program, or refuses a right one, is a bug and
not a vulnerability.<!-- INTENT -->

## What happens next

We answer in the report itself or by e-mail, mend the defect in the newest version line, and publish
an advisory that credits you, unless you ask us not to.<!-- INTENT --> Older versions get no fixes
while Blitz is in alpha.<!-- INTENT --> We promise no response time, and we pay no bounties.<!-- INTENT -->

Thank you for helping make Blitz better.<!-- OPINION -->
