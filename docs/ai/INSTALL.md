<!-- EVIDENCE(readme-install-page): this page holds building from source, the other platforms and the Claude Code plugin -->
# Installing Blitz

```bash
curl -fsSL https://raw.githubusercontent.com/1043PM/Blitz-lang/master/install.sh | sh
```

[`install.sh`](../../install.sh) downloads the latest release for your platform (Linux x86_64),
refuses it unless it matches the release's `SHA256SUMS`, unpacks the compiler with its
launcher, `std/`, `lib/` and the documents [`llms.txt`](../../llms.txt) links under `~/.local/share/blitz/<version>` (`blz home`), links `~/.local/bin/blz`,
and ends by running `blz --version`.<!-- CLAIM(install-verified) --> Set `BLITZ_VERSION=0.13.2` on `sh` (`… | BLITZ_VERSION=0.13.2 sh`)
to install a given release, `BLITZ_PREFIX=/opt/blitz` for another prefix.<!-- CLAIM(install-choose) --> `blz run` and `blz test` compile the C that Blitz emits with clang where it is on your
`PATH` and with **gcc** otherwise, and a `--release` build is gcc's, so install gcc.<!-- CLAIM(install-needs-gcc) --> To remove the install, delete `~/.local/share/blitz`, `~/.local/bin/blz` and `~/.cache/blitz`, where `blz` keeps compiled C.<!-- CLAIM(install-uninstall) -->

**Claude Code** — the repository is a plugin marketplace.<!-- CLAIM(plugin-marketplace) --> `/plugin marketplace add 1043PM/Blitz-lang`,
then `/plugin install blitz@blitz-lang`, gives Claude a skill that teaches it to write Blitz and
a hook that runs `blz verify` after Claude's editing tools write a `.blz` file ([editor/claude-code](../../editor/claude-code/README.md)).<!-- CLAIM(plugin-gives) -->

**From source** needs git, GCC and bash; the test suite also needs Clang, `python3`, `jq` and `perl`,
and so does `blz recover` in a fresh clone, which runs it.<!-- CLAIM(source-needs) --> The release workflow puts `blitz-<version>-output.c`, the
compiler as C, into the release it makes.<!-- CLAIM(release-has-c) -->
A clone builds its compiler from the seed on the `blitz-checkpoint` tag.<!-- CLAIM(clone-seed) --> `--filter=blob:none`
leaves an old file's contents to be fetched when something reads it, so `git log`, `blame` and `bisect` still work (they fetch what they read):<!-- CLAIM(partial-clone) ref=https://git-scm.com/docs/partial-clone -->

```bash
git clone --filter=blob:none https://github.com/1043PM/Blitz-lang.git
cd Blitz-lang
bin/blz recover   # gcc builds the compiler from the checkpoint seed, then it rebuilds itself and runs the suite
bin/blz link      # symlink `blz` onto your PATH (~/.local/bin)
```

`blz` follows its own symlink to find its `std/`, so it also runs outside the
checkout, and a `std/` folder in the directory you run it from is not read in its place.<!-- CLAIM(launcher-anywhere) --> The engine is one bash script (`blitz.sh`) shared across
Linux, macOS, and Windows — on Windows run it under Git-Bash / MSYS2 / WSL, or
use the `bin/blz.cmd` shim from cmd.exe and PowerShell.<!-- CLAIM(one-engine) -->

```bash
blz run app.blz                  # compile + run (-O0, fast edit loop)
blz run app.blz --release        # compile + run (gcc -O3)
blz run app.blz --json           # machine-readable diagnostics for tooling
blz test app.blz                 # run the file's `test` blocks
blz verify app.blz               # state-machine, lifetime and contract verification
blz check                        # rebuild + full suite + doc lint (pre-commit, in a clone)
```

[`llms.txt`](../../llms.txt) is meant as the first file that an agent learning Blitz reads.<!-- INTENT -->

Full command reference: [`docs/ai/CLI.md`](CLI.md).<!-- NONE -->
