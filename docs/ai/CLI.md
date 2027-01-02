<!-- EVIDENCE(readme-doc-cli): this page gives the commands, their flags and the JSON output -->
# Blitz — CLI Reference

> This page has not been checked against the code yet.

> For AI agents. All commands to compile, run, test, and verify Blitz programs.

---

## The `blz` front-end

`blz` ([`bin/blz`](../../bin/blz)) is the CLI you should use. It is a thin launcher that
resolves `BLITZ_HOME` by following its own symlink back to the repo, exports it, and then
`exec`s the engine ([`blitz.sh`](../../blitz.sh)) with the argv untouched — so **every**
command in this reference works identically whether you type `blz <cmd>` or `./blitz.sh <cmd>`.

```bash
bin/blz link             # symlink blz onto PATH (default: ~/.local/bin); [dir] overrides
blz <command> [args]     # then run from ANY directory — no ./, no cd into the repo
bin/blz unlink           # remove that symlink
blz home                 # print BLITZ_HOME: the checkout or install blz runs from
blz help                 # full command + flag listing
```

Because `link` follows the symlink to discover `BLITZ_HOME`, stdlib imports
(`import "std/math.blz"`) and the prelude resolve from any working directory without setting an env var.
(`install` is the package-manager command, not this one.)

**`blz help` names the whole surface.** Its text is written in `bin/blz`, and
`tools/lint_blz_help.sh` (inside `lint-docs`) holds it to the dispatch: every
command `blitz.sh` and `bin/blz` dispatch is the head of a help entry, every verb
a dispatcher accepts (`graph query`'s, `spec pin|status`, `cert diff`, the
`graph` subcommands) is named, no entry names a command nothing dispatches, and
no heading of this reference documents one. CLAUDE.md's Commands block is held
to the same three rules (an internal protocol — `pkg` — aside), and the `check`
section below to the phases `check` times. A command added to `blitz.sh`
without its help line or its CLAUDE.md line, or a verb added to `graph query`
without its name in both `verbs:` lists, fails `blz check`.

**Which checkout a command reads.** The commands about the compiler itself —
`rebuild`, `check`, `recover`, `test` with no file, `lint-docs`, `lint-preamble`,
`lint-stdlib` and `rosetta` — run inside the checkout their `blitz.sh` belongs to, with
`BLITZ_HOME` pointing at it, whatever the working directory. The compiler resolves an
import against the working directory, so one that is another checkout would otherwise lend
its `src/` to this one's self-compile. Every other command keeps the caller's directory:
its paths, and the CWD-relative imports of the program it compiles, are the caller's. The
library is the checkout's that `blitz.sh` belongs to under every command, and a
`BLITZ_HOME` in the caller's environment doesn't change it: to work on another
checkout's `std/`, run that one's `./blitz.sh`. So `blz check` inside a worktree
checks the checkout `blz` is linked from, and says so on stderr; the worktree's own
`./blitz.sh check` checks the worktree. `test/api_test_tree_cwd.sh` pins both halves and
fails on a command `blitz.sh` accepts that neither half names.

### Cross-platform

The engine is a **single bash implementation** shared across Linux, macOS, and Windows —
there is no parallel port to drift (`blitz.ps1` is a 2-line forwarder).

| Platform | How to invoke |
|----------|---------------|
| Linux / macOS | `blz <cmd>` after `bin/blz link` (or `./blitz.sh <cmd>`) |
| Windows — Git-Bash / MSYS2 / WSL | same as Unix: `blz <cmd>` under the bash shell |
| Windows — cmd.exe / PowerShell | put `bin\` on PATH and use the [`bin/blz.cmd`](../../bin/blz.cmd) shim, which forwards to bash |

The toolchain deps (`gcc`, `git`) reach Windows through Git-Bash / MSYS2 / WSL, which is
exactly the environment the bash engine runs in — so no native-Windows reimplementation is
needed. `./blitz.sh <cmd>` remains a valid equivalent everywhere (back-compat).

> The examples below use `blz <cmd>`. The equivalent `./blitz.sh <cmd>` works everywhere
> too (back-compat), so substitute it if you prefer calling the engine directly.

---

## Commands

### `--version` — Print the compiler version
```bash
blz --version        # → blitz 0.13.2+442.gf7d9bf48  (`blz version` also works)
```

Two parts. Before `+` is the **language line**, `Blitz_version()` in
[`src/pkg.blz`](../../src/pkg.blz) — the same source of truth the package manifest's
`blitz` language-line check reads. Pre-1.0, its `0.MINOR` names a line; it is typed by
hand, behind a gate: once a line is released, `blz check` fails a change that removes or
alters a `pub` declaration of `std/`, or takes a name that a program could have, while the version still names that line
(`tools/std_surface.sh`, [09_github.md](skills/09_github.md) "The language line").

After `+` is the **build identity**: what this compiler was built from — commits past the
last release tag, the commit, and `.dirty` when tracked files were uncommitted
(`0.13.2+442.gf7d9bf48.dirty`). It is never typed and never in the tree: `blitz.sh rebuild`
reads it off git when it links the binary ([`tools/build_id.sh`](../../tools/build_id.sh),
`-DBLITZ_BUILD_ID`) and the runtime holds it (`OS.buildId()`). A compiler built outside
git, rebuilt from a release's `output.c` with plain gcc, or at a clean release tag prints
the bare line, which equals the tag. Every `--json` document's `version` is the same text;
the generated C's banner and `blz doc`'s header carry the line alone, so emission and
certificates do not differ by who built the compiler.

---

### `home` — Print where this `blz` runs from
```bash
blz home             # → /home/you/.local/share/blitz/0.13.2  (or the checkout it is linked from)
```

Prints `BLITZ_HOME`, which the launcher resolves by following its own symlink: the checkout
`blz` is linked from, or the directory `install.sh` unpacked a release into. Its `std/` is the
standard library this compiler imports, and its `docs/ai/` holds the documents that describe
it — a release carries `llms.txt` and every file it links ([`tools/release_tarball.sh`](../../tools/release_tarball.sh)),
so `$(blz home)/docs/ai/CARD.md` is the card of the compiler that answers, whichever release
it is. Handled by the launcher, like `link`: `./blitz.sh` does not take it.

---

### `install` — Resolve, verify, and install package dependencies
```bash
blz install          # runs from the project root (the directory with blitz.toml)
```

Reads `blitz.toml`, resolves the dependency closure by **MVS** (Minimum Version
Selection over compatibility units — major, except `0.MINOR` pre-1.0), fetches each
package from the `[registry].mirrors`, verifies its **sha256** against `blitz.lock`
(byte-pinned once locked; TOFU on first resolve), extracts into
`.blitz/pkg/<name>-<version>/`, and writes `blitz.lock`. Adds `.blitz/` to
`.gitignore` in a git repo.

No `blitz.lock` is a first install, and a project without dependencies is asked for none. One that can't be read, is empty or was cut stops the
command before anything is fetched: restore it from version control. The same holds for the
mirror's transparency log (`log.txt`): a mirror without one (404 or 410) is accepted, and
any other failure to read it is not. Some hosts answer 403 for a file that isn't there: line
0.13 installs then, and says on stderr that the log was not checked; a later line refuses.

With a `blitz.lock` the same versions are installed whatever a mirror says: the manifests
that decide are the ones inside the pinned packages. Only a change of `blitz.toml` changes
the lock, and the command says each one. A locked version holds as long as `blitz.toml`, a
`[pin]` or another locked package that holds names it, and while it does its package has to be
there with the same bytes. A package that is asked for and loses to a higher version needn't be.

Where packages need each other's versions in a circle that no selection answers exactly, each gets
the highest version that one of them asks for, as on 0.13.0. Nothing in the lock may name such a
version, so the lock then says what `blitz.toml` asked for, in a comment at its head:

```
# blitz.toml asked for: fff 1.0.0
```

Unless `blitz.toml` asks for less than that line, or has another `[pin]`, no locked version is
lowered; a new package may raise one. A lock that 0.13.0 wrote for such a circle has no line until
the first install, which may change a version and says so. After a merge that leaves two such
lines, neither counts.

Two locked packages that `blitz.toml` gave up and that are both gone from the mirrors are
refused, for a mirror that hides two that need each other looks the same: take their entries out
of `blitz.lock`, or remove the file where another package needs one of them.

An install is of `blitz.toml` and `blitz.lock` as they were when it started. If one of them is
another file once the packages were fetched, or came or went, it stops before anything is put in
place: run it again.

What a change says:

```
  good 1.0.0 → 1.0.1
  + more 1.0.0
✓ installed 3 package(s); blitz.lock written
```

The **compiler binary makes every trust decision** (resolution, hash verification,
tarball-manifest name/version match, reserved-name + layout validation); the
[`blitz.sh`](../../blitz.sh) driver only fetches (`curl`) and unpacks (`tar`). A tarball
is **refused** — nothing touches the cache — when its bytes don't match a locked
sha256, it carries an absolute/`..` path or a symlink, its internal `blitz.toml` name
or version disagrees with what was requested, or it smuggles a reserved top-level
directory. Package imports then resolve via the compiler's 4th import root
(source-relative → package-root → CWD → `$BLITZ_HOME`); a declared-but-uninstalled or
stale cache emits `N003`/`N004`, and a phantom (undeclared) package import emits `N005`.

Requires `curl` and `tar` on PATH (Linux/macOS native; Windows via Git-Bash/MSYS2/WSL —
the same platform contract as the rest of the engine). Full design:
R22.

---

### `add` / `remove` — mutate dependencies
```bash
blz add <name>@<version>     # e.g. blz add jsonkit@1.4.2
blz remove <name>
```

`add` edits `[deps]` in `blitz.toml` (updating the version if the dep is already
present, or appending a `[deps]` table if none exists), then re-runs `install` to
refresh `blitz.lock`. `remove` deletes the dependency line (from `[deps]` or
`[deps.paths]`) and re-resolves; removing the last dependency deletes `blitz.lock`.
The edit is **format-preserving** — only the one dependency line changes, so the diff
a human reviews is minimal — and the result is re-parsed before being written, so a
mutation that would produce an invalid manifest fails without touching the file.

A version is **required** on `add`: v1 has no registry index to resolve "latest", by
design (there are no floating versions anywhere). The binary owns the manifest edit
(`blitzc pkg add-dep` / `remove-dep`); the `blz` wrapper parses `name@version` and
drives the re-install.

---

### `registry-add` — build a reference registry
```bash
blz registry-add <registry-dir> <package.tar.gz>
```

A **registry** is a plain directory a mirror serves statically over HTTP; its layout is
exactly what `install` fetches:

```
<registry-dir>/
  log.txt                                  # append-only, hash-chained transparency log
  <name>/<version>/blitz.toml
  <name>/<version>/<name>-<version>.tar.gz
```

`registry-add` reads the tarball's own `blitz.toml` for name+version, places the files,
and appends a record to `log.txt`. The **transparency log** chains each entry
(`name  version  sha256  pubkey-fp  entry_hash`, tab-separated) into the previous
entry's hash, so rewriting any past line is detectable: `blitz pkg log-verify
<log.txt>` recomputes the chain and fails at the first divergence. On `install`, when a
serving mirror publishes a `log.txt`, the fetched tarball's sha256 must match its log
record (and the chain must verify) — a mirror serving bytes not in its own log is
refused. A mirror without `log.txt` is trusted on first fetch (TOFU) and byte-pinned by
the lockfile thereafter.

Serve a registry with any static file server — e.g. `python3 -m http.server` from the
registry dir, or `file://<abs-path>` mirrors for local/offline use. `registry-add` logs
an unsigned (`pubkey-fp` = `-`) entry — the first-party way to seed a registry; `publish`
(below) is the signed author flow. Low-level helpers: `blitzc pkg
log-verify|log-append|log-check|sha256|manifest-info`. **Deferred to v2** (gates any
*public* registry): signed tree heads + witness cosigning, and multi-mirror gossip
beyond the single-mirror consistency check above.

---

### `keygen` / `publish` — signed author publishing
```bash
blz keygen [name]              # → ~/.blitz/keys/<name>.seed (0600) + prints the public key
blz publish <registry-dir> [key]   # sign + publish the current package (name defaults to `id`)
```

`keygen` creates an **Ed25519** (RFC 8032) keypair: the 32-byte seed (your private key)
is drawn from the operating system's CSPRNG by the compiler binary (`blitzc pkg keygen
<seedfile>`, through `Crypto.randomHex`) and written to a file it creates exclusively —
an existing key is never overwritten — under `umask 077`, so the file is `0600`; the
public key is printed. Keep the seed secret — it is your identity as a package author.

`publish` (run from the package root) rejects a manifest with `[deps.paths]` (you can't
publish a dependency on your local disk), builds the tarball (excluding `.blitz/`/`.git/`),
computes its sha256, and **signs `name|version|sha256`** with your seed. The compiler
binary then does every trust decision: on the **first** publish of a name it TOFU-stores
your public key as that name's owner (`<registry>/keys/<name>.pub`); every later publish
must present that **same** key and a signature that verifies under it — this is what stops
the account/name-takeover republish (the event-stream attack). On success it appends the
transparency log with your key's fingerprint, then bash places the files. A re-publish of
an existing `(name, version)` is refused (versions are immutable). `install` then verifies
fetched tarballs against this signed log exactly as in `registry-add`.

Crypto is vendored (`lib/preamble_crypto_ed25519.h`, derived from TweetNaCl and ref10, public
domain), cross-validated against `openssl pkeyutl` Ed25519 raw mode + RFC-8032 vectors
(`test/test_pkg_ed25519.blz`, and `tools/ed25519_crosscheck.py` for randomized pairs). Requires `tar`. **v1 scope:** publish is
to a **filesystem** registry directory (serve it statically); an active HTTP publish
receiver is registry-operator territory (deferred). The private key is **never
transmitted** — only the public key + signature reach the registry.

---

### `run` — Compile and execute a `.blz` file

```bash
blz run <file.blz>
```

```bash
blz run rosetta/022_arena_lifecycle/main.blz
blz run rosetta/019_pool/main.blz
```

Internally: compiles with the native `blitzc` compiler, then runs the generated binary.

A composition the verifier explored only up to `--verify-limit` does not stop
the run: it prints `warning: V004-PARTIAL: composition '…' is not verified: …`
on stderr — the composition, the limit and the states explored — and the program
runs. `blz verify` and `blz check` fail on the same program (see `verify`).

**A stop is reported in Blitz terms** (R70 R1). When the program stops —
a signal, or a defect the runtime reports (overflow, bounds, a false contract, an
`Error` out of `main`) — `blz run` prints, on stderr, the calls that reached it:

```
null dereference at list.blz:8 in second_value
  called from main at list.blz:16
```

```
stack overflow: depth at rec.blz:3 in depth (×174,489)
  called from main at rec.blz:7
```

```
bounds: v[i] (index 3, length 1) at bounds.blz:2
  called from pick at bounds.blz:2
  called from middle at bounds.blz:6
  called from main at bounds.blz:14
```

```
budget: the arena made at srv.blz:8 crossed its growth cap of 4096 bytes and reached 8192 bytes in use, and the program never observed it — read arena.overflowed() before the arena is reset or destroyed
  crossed by the allocation in grow at srv.blz:3
  called from main at srv.blz:12
```

A signal (SIGSEGV, SIGBUS, SIGFPE, SIGILL, SIGABRT) gets its headline from the
driver; a stop that prints its own report keeps it and gains the `called from`
lines. A budget stop (R70 R3) is found when the arena is reset or
destroyed, but its chain is where the cap was crossed: its first frame reads
`crossed by the allocation in`, `its refusal dropped by the bare call in`, or —
under `OomPolicy.Abort`, which stops at the allocation — `needed by the allocation in`.
Any stop also names, on a line ahead of its own report, every arena whose
crossing nobody observed ([IDIOMS.md](IDIOMS.md), "OOM-resilient local recovery"). One line per Blitz frame, innermost first; a frame or a cycle of frames
repeated in a row is one line with its count (`×N`). A frame in `std/` is named
`std/<module>.blz`. The exit status is the stop's own: 128 + the signal's number
(139 for SIGSEGV), 1 for a reported stop. A use of memory a free *retired* (MEMORY.md, "Retired memory") is found by
the fault it raises, but it is a stop, not a crash: what the program printed is written out, and
the status is 1, with the line of the use named as a signal's is.

How: `run` builds with line tables (`-g1`, all the chain reads of the debug information) and
`-DBLITZ_STOP_CHAIN`, and sets `BLITZ_CRASH_FILE` to a
side file; the runtime records the return addresses there (never on the
program's stderr, whose TTY-ness and ordering stay the program's own), and
[`tools/stop_chain.sh`](../../tools/stop_chain.sh) names them with `addr2line`. A frame is
named as its author spells it, never by its C symbol: an instance of a generic as
`Vec<i64>.push` or `max<i64>`, a closure as `the closure passed to apply`, a struct's invariant
as `the invariant of Bag`, a `test` block as `test <name>`. The compiler records that name
beside each symbol it renames, in the binary's `.blitz.frames` section (a few hundred bytes for
an ordinary program; nothing in a build without the chain), and the driver reads it with
`objcopy` — the one mapping a later `blz profile` reads too.
A function `f` of the program is `__blitz_own_f` in the C and in the binary, so that is what another tool on the binary
(`gdb`, `perf`, a sanitizer, `nm`) shows: C gives a name a meaning of its own, and a `fn crc32` was taken for zlib's
(#2109). `main` keeps its name, and so do the `pub` functions of a file with no `main`: they are what C that links the
file's object calls.
The cost is in the build, not the run: on hello world the binary is 1.47× the
size at `-O0` and 2.47× at `-O3` (full `-g`, which the chain does not read, made
it 2.0× and 5.0×), and no instruction of the program changed. A
build with a `--target` has none of it. Linux, Windows and macOS. On Linux and macOS the stack is
read with the toolchain's unwinder (`_Unwind_Backtrace`), not glibc's `backtrace()`, so a libc
without `<execinfo.h>` (musl) no longer rules the chain out, though only glibc has been run; on
Windows with `CaptureStackBackTrace`, from an unhandled-exception filter (under wine, and a stack
overflow on Windows itself). A chain build carries `-fasynchronous-unwind-tables`, which the
unwinder needs at a faulting instruction and clang omits on ARM, MIPS and s390x. Linux and Windows
binaries are named by binutils' `addr2line`, `nm`, `objcopy` and `objdump` or LLVM's `llvm-*` four;
a macOS one by `atos` where neither is installed, its frame table read through `otool`. The
stack-overflow headline is run on x86-64, AArch64, riscv64, ppc64el, s390x and mips64el
(`DEBT(stop-chain-arch-unrun)` for the rest, `DEBT(stop-chain-macos-trampoline)` for a recursion's
count on macOS); without `objcopy` or `otool` a frame keeps its C symbol, and stdout the program had
buffered is lost on a signal.


**What `--release` can and cannot name.** At `-O3` gcc inlines; `addr2line -i` reports every
frame gcc inlined into an instruction, and each is named from the same table, so a stop inside
an inlined generic instance still reads `called from pick<i64> at …`. What no tool can recover
is an instruction gcc MOVED out of the callee: in a null dereference of `nx.value` inside an
inlined `second_value`, gcc sinks the load into the caller's use of the result (the argument
of `println`), and the debug information then attributes that instruction to the caller's line
and to no inlined frame of `second_value` — the headline reads `null dereference at
list.blz:16 in main`, where `-O0` reads `at list.blz:8 in second_value`. The line named is
still a line of the program on the path to the fault, never a C symbol; `blz run` without
`--release` names the callee.

**stdout is buffered by what it is** (R70 R6.3, D8). On a terminal it is
unbuffered: every byte shows at once, so a prompt without a newline and a
concurrency demo behave as they did. On anything else — a pipe, a file, the test
runner — it is fully buffered (64 KiB), which is what makes `blz run gen.blz >
out.txt` cost one `write(2)` per 64 KiB instead of one per `println`: 1M
`println` to a file went from 2.06 s to 0.04 s. Every stop — an overflow, a
bounds stop, a contract, an arena cap, an `Error` out of `main`, the runtime's
own reports — flushes stdout before it writes its report, so when both streams
land on one pipe the report is the last line, after everything the program had
printed, and under `blz test` a test's output reaches the harness ahead of its
`FAILED` line. The one exception is a signal: its handler may not flush, so what
the buffer held is lost (above), and `Stdout.flush()` is the author's tool where
that matters. For that reason a test's child — the process the harness forks per
test — is line-buffered where a program would be fully buffered: its lines are
the evidence beside the test's `ok`/`FAILED`, and `--timeout` may end it from
outside, so what a test printed up to its last newline is kept.
`test/api_test_stdout_buffering.sh` pins each half with its control.

**`--release` — optimize the backend (`gcc -O3`).**

```bash
blz run bench.blz --release
```

Without it, `blz run` builds the **checked build**, as `blz test` does: every
dereference of a pointer into an arena checks that the memory was not reset or
destroyed since the pointer was made, and stops naming the use if it was
(MEMORY.md, "A pointer into an arena is checked at every dereference"). The
launcher asks the compiler for that build with `blitzc --checked`; a release
build's C carries none of it. A
binding an arena was moved out of is checked there too: a use of it stops, naming the move (MEMORY.md, "A
moved arena left its binding").

The default is `-O0`, because the C backend — not Blitz — is what you wait
for. The `-O0` build is compiled with clang when clang is installed, and with gcc
otherwise: the whole `blz run` of rosetta/010_state_machine takes 117 ms with
clang and 162 ms with gcc, `println(1)` 99 ms and 130 ms, and a 5 000-function
program 2.67 s and 5.08 s (means of 25 runs, 3 for the large program). `BLITZ_CC=<compiler>` picks it instead
(`BLITZ_CC=gcc blz run …`), for `run` and `blz test` alike. A `--json` build stays
on gcc, because the C it accepts is a gcc warning set (`BLZ_CWARN`) and its `gcc`
phase reads gcc's diagnostics; so does `--release`, because every benchmark
measures gcc's `-O3`. The semantic C flags (`-fwrapv -ffp-contract=off`, [tools/cflags.sh](../../tools/cflags.sh))
are the same under both. On a 26-line hello world the Blitz front end takes **3 ms** and the whole
`blz run` takes **180 ms** at `-O0` versus **1,201 ms** at `-O3`: optimization
was 85% of the wall clock of an edit-run loop whose binary nobody benchmarks.
(Every program pays a fixed backend floor — after preprocessing `lib/preamble.h`,
even hello world hands GCC a 16,435-line translation unit.)

Pass `--release` when the generated code is the point: benchmarking, or shipping
the binary. The README's C-parity numbers are `-O3` figures, so reproduce them
with `--release`. `blz test` was already `-O0`, and `blz rebuild` still links the
compiler itself at `-O2`; neither is affected by this flag.

**`BLITZ_UNITS=1` — compile only the C of the files that changed** (opt-in, off
by default). `blz run`, `blz test <file>` and the suite then build a program from
C units, one per `.blz` file and one for the runtime, and reuse the object of
each unit whose whole input is the same ([tools/units.sh](../../tools/units.sh)
says what that input is). The program is still compiled by `blitzc`, linked and
run every time: no answer of an earlier run is kept.

- **What is reused.** An object is linked only when the unit's text and the flags
  are byte for byte the ones it was made from, every file the C compiler read
  (the runtime, the system's headers) and the compiler's own files have the same inode,
  size, modification time and change time, so has every folder where it looks for a
  header, there or not and with what its links lead to, since a header that appears
  could be read instead of another, and the object's bytes are the ones that were stored.
  Anything else is compiled. Nothing made from what changed during the build is kept:
  a date no older than the build's own says so, and for what has none (a folder that is
  gone, a link that leads elsewhere) the folders are asked before clang starts and after.
- **What the linker reads.** The program is linked every time, so a library that changed
  is seen. The linker's command line is asked of clang in every build: it is part of what
  the runtime is kept by.
- **Where it is kept.** `$BLITZ_UNIT_CACHE`, else `$XDG_CACHE_HOME/blitz/units`,
  else `~/.cache/blitz/units`, one cache for every checkout. It is not used when
  others may write to it.
- **When the runtime is compiled.** Ahead of the first program, by `blz rebuild`
  (beside the compiler's link) and by `blz link`. One that could not be is no failure of
  theirs: it is said in a line, and the first program compiles it, as it does after a
  change of `lib/`, the flags or the C compiler. With `BLITZ_UNITS=0`, or where units
  are not to be had, nothing is compiled ahead.
- **How it is cleared.** Delete the directory: nothing in it cannot be made
  again. It is held near 1024 MB (`BLITZ_UNIT_CACHE_MB=<n>`): past it, what was
  used longest ago goes, down to three quarters.
- **What builds one unit all the same.** A C compiler other than clang (gcc does
  not rename a definition), another platform than Linux, `--release`, `--target`,
  `--json`, `blz cert`, and a
  cache the driver cannot be sure of. It
  is never an error: the one unit is always written. `BLITZ_UNITS_LOG=<file>`
  appends a line per build, saying what was compiled or why it was one unit.
- **A suite asked for units answers for it.** With `BLITZ_UNITS=1` the last line of
  `blz test` says how many native tests were built from units and how many as one unit,
  and one that was one unit fails the suite, by its name and the reason: such a test
  passes as well, so nothing else would show it. One reason is no fault, and is said:
  a machine that has no units, by its platform, its C
  compiler or a variable that adds to what that one reads.

**What runs a program: `build/blz_run`** (Linux). `blz run`, `blz test <file>` and the
suite's workers are a program made of [tools/run/](../../tools/run/blz_run.blz), which
starts `blitzc`, the C compiler, the linker and the program itself, where `blitz.sh`
starts a process for each thing it asks of a file. `blz rebuild` and `tools/run/make.sh`
build it, and a Linux release carries it. Without it a run says so and ends with 1: it
never goes another way without a word. What it reuses and where it keeps it are the
rules above. `--target`, `BLITZ_CCACHE=1` and every other platform stay with `blitz.sh`.

**`BLITZ_RUN=shell`** asks `blitz.sh` for those builds too, to tell which of the two a
difference comes from. [tools/run/same.py](../../tools/run/same.py) compares them; there
are two, both on purpose. A SIGTERM sent to `blz run` alone is passed on to the program,
which `blitz.sh` leaves running. And a test file that a signal ends says so in a line of
its own, not in the shell's words. Neither takes an object that the other compiled.

**What a program is started with**, by `build/blz_run`: its three standard streams and no
other descriptor. One that whoever started `blz` had open besides (`blz run x.blz 5< f`)
is closed, since `std/process` hands on no file that nobody named. A signal that the caller
ignores stays ignored. SIGINT, SIGTERM and SIGHUP end the build and remove its files. Of
those that come while the program runs, a Ctrl-C reaches it from the terminal, and any other
is passed on to it as a SIGTERM: a terminal that is closed tells only the first process of
its session, which may be `blz`. One more signal within 5 seconds changes nothing: the
files go first. What only this run needs is in `build/programs/.<boot>-<pid namespace>-<pid>-<time>/`.
A signal that ends the launcher at once (SIGKILL, SIGQUIT, SIGUSR1) leaves it there, and
the next `blz run` or `blz test <file>` removes it. One that another machine, another
container or an earlier start of this machine left is removed after a day without a change:
nobody here can ask whether its process still runs.

**A program that binds a C header** (`@extern`, a file of its own or one of the system's).
One unit includes the headers, and holds each function that names a binding: `(extern)`
in the log. It is compiled in every build and never kept, since what a header reads or
looks for is the C compiler's to say, in more ways than a reader of its text knows. So an
edit of a header compiles that unit alone, and an edit of another file that one and the
file's. Where it does not compile, the program is one unit, which says why: so is one whose
header has a type or a constant of the program's name, as `--release` refuses it. It is
linked as the one unit is, by the `ld` that the C compiler finds: where that is lld or
mold, both are linked by it, and where there is none, neither links and clang says so.

Units and one unit can still differ in these, and then one unit is what is right: `BLITZ_UNITS=0`, or
`--release`, which is always one unit.

- **What a header says of one of the C library's names** (`#pragma redefine_extname fwrite mine`,
  `__asm__(".set malloc, mine")`, `.symver`, `#pragma weak`) holds for the runtime too in one unit; in
  units the runtime includes no header of yours, and keeps the library's.
- **An archive with a function of the C library's that the runtime may use** (`fork`, say): in units the
  member that has it is linked, and its constructor runs, even where the program never calls it.
- **A macro of a header's that is a binding** and writes `__TIMESTAMP__`, `BLITZ_UNIT_PROGRAM` or, by a
  `symbol:`, `__builtin_COLUMN()`: it says where the text of the build stands.

**The runtime's own C.** Each program is one unit after an edit of `lib/preamble_user_ffi.h`, until
`python3 tools/unit_names.py` has written down its new text.

**For a toolchain as it comes.** What is kept, the units and the runtime's precompiled
header both, is kept only while the C compiler is itself what compiles, names no
configuration file of its own (`clang.cfg`), and the environment sets nothing that it, the linker or their loader reads:
`CPATH`, `LIBRARY_PATH`, `LD_LIBRARY_PATH`, `LD_PRELOAD`, `SOURCE_DATE_EPOCH` and the others of
`BLZ_ASKED_BESIDES` ([tools/pch.sh](../../tools/pch.sh)). Else each program is one unit, compiled
from its text alone, and the log says why. A compiler of your own by `BLITZ_CC` is fine: its
files and the folders it searches are part of what the units are kept by, and what it would
run to compile and to link is asked in every build. A script that starts one, or a program
such as `ccache` in its place, is not: what it adds, and what that depends on, nobody can ask.

**What this does not see**, in a header of `lib/` or the system's that keeps its size:

- a machine whose clock was set back between two edits. The change time is the one that a
  program cannot set, and nothing else dates the edit;
- a program that has the header mapped and stores into a page it stored into before. The
  kernel gives the file no new time for that until it writes the page out, so nothing that
  goes by times sees it, `make` as little as this.

**`--target=wasm32-wasip1` — build a WebAssembly module and run it under `wasmtime`.**

```bash
blz run app.blz --target=wasm32-wasip1     # build/programs/app.wasm, run with its grant's directories preopened
```

The C is the same; the backend is clang against a WASI sysroot instead of gcc.
WASI preview 1 has no way to start a process, no sockets a module can open and no
threads, so a program whose `main` — or, in a test file, whose `test` block,
named the way its source spells it (`test "binds"`) — reaches `proc`, `net` or
`sync` is rejected before anything is built, naming the chain of calls that
reaches it:

```
E_TARGET_EFFECT: main performs 'net', which the wasm32-wasip1 target does not provide: main → serve → Net_socket
```

The targets and what each lacks are one table, `Target_lacks` in
[`src/effect_kinds.blz`](../../src/effect_kinds.blz); an unknown name is
`E_FLAG_VALUE`, which lists the ones that exist. The toolchain is found by
[`tools/wasi_toolchain.sh`](../../tools/wasi_toolchain.sh): clang from wasi-sdk
(`/opt/wasi-sdk`) or `PATH`, the sysroot from `/usr/share/wasi-sysroot`
(distribution `wasi-libc` + `wasi-compiler-rt`) or wasi-sdk's, and `wasmtime` from
`PATH`; `WASI_CC`, `WASI_SYSROOT` and `WASMTIME` name each one explicitly. A
missing piece is `E_TARGET_TOOLCHAIN`, naming it. `blz test` builds its harness
natively — it forks a process per test — so `blz test --target=…` is
`E_TARGET_TEST`.

The module is handed exactly the directories its filesystem grant needs, and
nothing else (R73
§3.8): the grant `blz doc` prints, projected onto the host. The compiler states
them in the C it emits (`// blitz-preopen:`, `Grant_host_dirs`) and the launcher
preopens each:

| The grant | What the module is handed |
|---|---|
| no file grant | no directory |
| `path("data/*")`, `path("../shared/**")` | that subtree |
| `path("journal.txt")` (one path) | the directory it is in — a preopen is a directory; the leaf check, which the module runs too, narrows it to the path |
| a read no `path(...)` covers | the whole filesystem |

A directory a writing leaf needs is made before the module starts, as the
native binary makes it; one that does not exist and is not made is not handed
over, and a path beneath it is an `Error`. wasi-libc resolves every path against
one root, where `data/x` and `/data/x` are the same path, so each directory is
handed over under its absolute name and the module starts in the launch
directory (`BLITZ_LAUNCH_DIR`, which the runtime enters before the first line):
a relative path and an absolute one mean what they mean natively. When no grant
holds the launch directory, an empty directory the module cannot write stands in
for it. `wasmtime` takes `--dir HOST::GUEST` apart at `::`, so a directory — or a
launch directory — with `::` in its name cannot be handed over:
`E_TARGET_PREOPEN`, never some other directory. The module carrying its grant
as a `blitz.grant` section, for a host other than `blz run`, is the rest of
step W.2.

**`--json` — structured diagnostics for IDE/AI tooling.**

```bash
blz run app.blz --json      # or: blz app.blz --json  (compile only, no execute)
```

On failure, stdout is the **same document `api` mode emits** — one emitter, so the two
entry points can never drift:

```json
{"success": false, "phase": "typecheck",
 "errors": [{"id": "e_sem_0", "code": "T044", "severity": "error",
             "message": "T044: arithmetic operator '+' requires numeric operands, got 'i64' and 'string'",
             "line": 10, "file": "app.blz",
             "fix": {"action": "hint", "line": 10, "old": "", "new": "", "explanation": "…"}}],
 "fix_order": ["e_sem_0"], "independent_groups": [["e_sem_0"]]}
```

> **Every JSON document Blitz writes opens with its identity and is compact.**
>
> - `"tool":"blitz"` and `"version":"<compiler version>"` come first, so a document read
>   out of context says what produced it. `version` is `null` in exactly one case: the
>   **launcher** reporting that it cannot find `blitzc`, since the binary is what
>   carries the version. `tool` is never null.
> - **Compact** — one line, no space after any `:` or `,`. The examples in this file are
>   wrapped and spaced so they can be read; they are not byte-exact.
> - **Escaped** — a path, a word of the command line or a name may hold any byte, as a value and as a
>   key: the quote, the backslash and every control character in it are escaped, and a byte that is no
>   part of a UTF-8 character is written `\ufffd`. So the document is always UTF-8 and always parses,
>   and a file name that isn't UTF-8 can't be read back from it exactly.
> - **A failure to write is a document too** — where `--json` is asked for and the output can't be
>   opened or written, `error` says why, as it does for an input that can't be read.
> - **Match by parsing, not by grepping literal text**: `jq -e '.errors[0].code ==
>   "T044"'` holds across formatting, `grep '"code": "T044"'` does not.
>
> `tools/lint_json_ident.sh` enforces all of this behaviourally — it runs every
> JSON-emitting command and reads the result, so a new response shape that forgets the
> identity or the compaction fails the build.

**A diagnostic's code is one field in every form.** `errors[].code` is the code the
diagnostic was reported with — `E_CASE_ARM`, `L013`, `V003` — and `message` is the
text form's message unchanged, so it begins with that same code: an agent keys on
`code` and never parses prose for it, and the text a human reads still leads with it.
The stage is `phase`, which no code stands in for. The only entry whose `code` is
empty is a message that carries none in the text form either: `internal: …`, a
broken compiler invariant rather than a mistake in the program.

| `phase` | Emitted for | `code` |
|---------|-------------|--------|
| `syntax` | lexer and parse errors | the diagnostic's own (`E_CASE_ARM`, `E_UNTERMINATED_STRING`, `E_SYNTAX`, …) |
| `typecheck` | semantic errors, and the lifetime rules the typechecker applies (carry a `fix` object when one is known) | the diagnostic's own (`E_UNKNOWN_FN`, `T044`, `L013`, …) |
| `verify` | state-machine, arena-lifetime and contract violations, merged into one array | `V00*` / `L00*` / `E_CONTRACT_VACUOUS` |
| `spec` | a pinned specification item that changed | `E_SPEC_LOCK` |
| `codegen` | hard emission errors (e.g. an f-string with no ambient arena) | the diagnostic's own (`E_FSTRING_ARENA`, `E_MAP_KEY`, …); `CG01` when the C could not be written |
| `gcc` | C backend failure — adds `raw` with the untouched compiler output | `B001` (the message is GCC's, which carries no Blitz code); `E_EXTERN_SIGNATURE` and `E_EXTERN_UNJUDGED` where it is about what the C compiler answered, or did not, when Blitz asked it about a binding |

Every failing stage exits **non-zero**. `gcc`-phase errors are located in the `.blz`
source (not the generated C) because codegen emits `#line` directives; the backend log is
captured and projected by `blitzc gcc-report <log>`, which the launcher invokes.

A program that calls an `@extern` binding is compiled twice at once: as it is, and as the question whether C would change
a number between the binding and the header's prototype (IDIOMS.md, "Calling a C library"). `blitzc extern-question
<file.c>` prints that question, a C text of its own, and `blitzc extern-answers <file.c> <status>` reads what its compile
said and prints what the author is told; `blz_extern_ask` in [tools/cflags.sh](../../tools/cflags.sh) joins the two. The
question is asked without the `-w` that a build has, so a `BLITZ_CC` that adds a `-w` of its own is `E_EXTERN_UNJUDGED`:
nothing was answered.

A `codegen` error raised inside a **std/ generic body** — because of the type arguments
the program gave it, such as `E_MAP_KEY` for a `HashMap<NoDerives, i64>` whose key derives
no `Hash` — is located at the **program's line that instantiated the body**, the line its
author can change, never at std's own line. The std/ line and the instance follow the
code in the message: ``E_MAP_KEY: in std/hashmap.blz:125, of `HashMap<NoDerives, i64>`
instantiated from this line: …``. A body the author wrote keeps its own line. In text
mode the locus always names the file: `CodegenError at app.blz:6: …`, as a
`SemanticError` does.

On success `run --json` passes the program's own stdout through unchanged, and the
compile-only form prints `{"success": true}`.

**`--trace=<mode>` — runtime trace events, one JSON line each, on stderr.**

```bash
blz run app.blz --trace=machines
blz run app.blz --trace=machines --trace=contracts   # one mode per flag: repeat it
blz run app.blz --trace=all
blz run app.blz --trace=machines:Door                # one declaration: the flag form of `trace machines Door`
blz run app.blz --trace=all --trace-file=trace.jsonl # every record to a file, ending with how the program stopped
```

| Mode | Emits |
|------|-------|
| `machines` | one line per event fired, whichever way it goes — `{"trace":"transition","machine":…,"event":…,"from":…,"to":…}` when the machine moves, `{"trace":"refused","machine":…,"event":…,"from":…}` when it is fired from a state it does not leave (it stays put and the call returns an Error); `from` is the state the machine was in when it fired (for `A \| B -> C`, whichever it left) — see below |
| `contracts` | `{"trace":"contract","fn":…,"kind":"require"\|"ensure"\|"invariant","expr":…,"passed":…,"at":"<file>:<line>"}` per check, before it, plus `"lhs":…,"rhs":…` when the predicate compares two integers — see below |
| `arenas` | `{"trace":"arena","op":"create"\|"reset"\|"destroy","id":…,"site":"<file>:<line>"\|null,"task":…,…}` per arena event, each naming its arena — see below |
| `concurrency` | `{"trace":"concurrency","op":"spawn"\|"send"\|"recv"\|"join"\|"cancel","task":…,…}` per task event, and per send or recv the runtime refused (R002) — see [Structured Concurrency Flags](#structured-concurrency-flags) |
| `all` | every mode above |

Every line is one JSON object, and every string in it is a JSON string that
decodes to the text it names (but for a byte that is in no UTF-8 character, which
is written `\ufffd`): `require s.eq("x")` traces as
`"expr":"s.eq(\"x\")"`, and a spawn in a file named `a"b.blz` has
`"at":"a\"b.blz:12"`.

**The trace is a live stream.** Each line is written to stderr, which is
unbuffered, as its event happens — at once, or, for an event the runtime records
while it holds one of its own locks, the moment that lock is released
([Structured Concurrency Flags](#structured-concurrency-flags)) — so a consumer
reads the trace while the program runs rather than after it exits. Measured: three machine events
fired one second apart reach a reader one second apart. The program's stdout is
never part of the stream. Its own `eprint`/`eprintln` lines share stderr, and they
are not JSON, so a filter that parses each line drops them:

```bash
blz run app.blz --trace=machines 2>&1 >/dev/null | jq -cR 'fromjson? | select(.trace == "refused")'
```

That pipeline prints each refused event as it is fired. (In zsh, whose default
`MULTIOS` also copies stdout into the pipe, the same filter drops the program's
output too, unless the program prints JSON objects with a `trace` key.)

**Tracing is decided when the program is compiled.** A program compiled without
a mode contains no code for it. Codegen emits machine and contract events only
for the declarations it traces, and the runtime's arena and concurrency events
are behind `#ifdef BLITZ_TRACE_ARENAS` / `BLITZ_TRACE_CONCURRENCY`, and the trace
writer behind `BLITZ_TRACE`, which only a traced compile defines. So an untraced program pays nothing, and no environment
variable turns tracing on in a binary that is already built: recompile with the
flag or the `trace` declaration ([SYNTAX.md §32](SYNTAX.md)).

A `machines` event is written for **every** event fired on a machine — a single-
or multi-origin arm, an event with parameters and contracts alike. A refused
event changes no state and returns an `Error` the caller may never print, so its
`refused` line is the only record that it was fired. An event whose `require` is
false neither moves nor is refused: it stops the program, and the stop's own
report (`precondition: … — d.open(0) at …`) is its record, with a `contracts`
line (`"passed":false`) before it under `--trace=contracts`.

A `contracts` event is written for **every** check a program runs — a `require`
on entry, an `ensure` at each `return` (on an `Ok` only, in a `Result`
function) and at the fall-through, and a struct `invariant` after each field
write — in a function, a generic instance, a machine event, a closure, a spawn
literal and the stdlib alike, one event per check, `"passed":false` included
before a violation stops the program. Its `fn` is the declaration that carries
the clause, spelled as its author wrote it — the name the violation's stop
reports: `pick` for every instance of `generic fn pick<T>`, `Door.open` for a
machine event, the struct's name for its invariant, `the closure passed to
apply` / `the closure passed to .map` for a closure, `the spawned task` for a
spawn literal. It is never a C symbol (`pick_i64`, `Door_open`, `__clo_0`).

Its `at` is the clause's own `<file>:<line>` — the line that holds the
`require`, `ensure` or `invariant`, not the call that ran it — spelled as a stop
spells a site: the path the program was compiled by for its own files, and
`std/<file>.blz` for a std file, on whatever machine compiled it. The predicate
is evaluated once, and its verdict feeds the event and the check alike. When the
predicate compares two integers (`amount <= balance`, `result * 2 == n`), the
event carries the two values compared as `lhs` and `rhs`, the pair a violation's
stop prints; they are exact JSON integers, which may exceed 2^53 (a reader that
parses numbers as doubles must read them as text). A predicate of any other
shape — a `bool` call, an `and`, a float comparison — has no operands:

```
{"trace":"contract","fn":"withdraw","kind":"require","expr":"amount <= balance","passed":false,"at":"bank.blz:2","lhs":250,"rhs":70}
{"trace":"contract","fn":"Vec_push","kind":"ensure","expr":"v.length <= v.capacity","passed":true,"at":"std/vec.blz:92","lhs":1,"rhs":4}
{"trace":"contract","fn":"named","kind":"require","expr":"s.length > 0 and s.eq(\"x\") == false","passed":true,"at":"app.blz:21"}
```

The program-wide mode traces **std's clauses too** — every check has its event,
whoever wrote the clause — so a program that pushes to a `Vec` sees `Vec_push`'s
`ensure`s among its own. A reader that wants only the program's clauses filters
on the record's own `at`, never on a function name:

```bash
blz run app.blz --trace=contracts 2>&1 >/dev/null \
  | jq -cR 'fromjson? | select(.trace == "contract") | select(.at | startswith("std/") | not)'
```

An `arenas` event is written when an arena is made, each time it is reset, and
when it is destroyed, and **every one names its arena**:

```
{"trace":"arena","op":"create","id":1,"site":"app.blz:21","task":0,"capacity":4096}
{"trace":"arena","op":"reset","id":1,"site":"app.blz:21","task":0,"bytes_freed":83}
{"trace":"arena","op":"destroy","id":1,"site":"app.blz:21","task":0}
{"trace":"arena","op":"create","id":5,"site":null,"task":0,"capacity":65536,"runtime":true}
```

| Field | Meaning |
|-------|---------|
| `id` | the arena's number: 1, 2, 3, … in the order arenas are made in the process, never reused. It is kept in the arena itself, so it is the same after the arena is returned from a function, stored in a struct field, or otherwise moved by value. Under `blz test` each test (and each table row) runs in a process of its own, so ids start again at 1 in each |
| `site` | where the arena was made — the `<file>:<line>` of the `Arena.new(…)` call or the `with arena(…)` block, spelled as a stop spells a site. An arena a helper function makes names the helper's line, not its caller's. `null` when no statement made it (a channel's storage) |
| `task` | the task that made it; the main thread is 0, as in the concurrency trace |
| `capacity` / `bytes_freed` | on `create`, the size asked for; on `reset`, the bytes the reset released. A `destroy` resets first, so it is preceded by a `reset` event |
| `"runtime":true` | present only on an arena the runtime owns rather than a statement of the program: one slot of a channel's storage (a channel of N slots that carries heap data makes N, and resets one at every `recv`), the arena a `test` block runs in (its `site` is the test's line), and the arena `main`'s `?` reports an Error from when defers are pending (its `site` is the `?`). Absent on every arena the program made |

To follow one arena, select on `id`; to leave the runtime's out, select on
`runtime`:

```bash
blz run app.blz --trace=arenas 2>&1 >/dev/null \
  | jq -cR 'fromjson? | select(.trace == "arena" and .runtime != true)'
```

The modes are the ones a program declares in source with `trace <mode>`: both
positions read the one table in [`src/trace_mode.blz`](../../src/trace_mode.blz),
and a name it does not hold is **`E_TRACE_MODE`** in either place, listing the modes.
The transcripts of this section run this `app.blz`:

```blitz
// app.blz
machine Door
    state Open
    state Off terminal
    on shutdown: Open -> Off
end

machine Pump
    state Idle
    state Off terminal
    on stop: Idle -> Off
end

fn main()
    mut d = Door { state: Door.Open }
    d.shutdown()?
    mut p = Pump { state: Pump.Idle }
    p.stop()?
end
```

```console
$ blz run app.blz --trace=machine
E_TRACE_MODE: 'machine' is not a trace mode. The modes are: machines, contracts, arenas, concurrency, all
```

A comma list (`--trace=machines,contracts`) is `E_TRACE_MODE` too, spelling the
repeated form from your own modes — one mode per flag is the one way, the same as
one `trace <mode>` per line.

**A mode may be scoped to one declaration** — `trace machines Door` in source,
or `--trace=machines:Door` on the command line, the flag form of the same
target — traces `Door`'s events and no other machine's; `trace contracts halve`
/ `--trace=contracts:halve` traces the clauses `halve` declares. A `contracts`
target is a function (a generic template by its own name), a struct (its
`invariant`s) or a machine (its events' `require` and `ensure`); a closure or a
spawned task has no name to scope by, and is traced by the program-wide mode
only. A bare `--trace=machines` is program-wide, and traces every machine
whatever a target says. A target that would trace nothing is
**`E_TRACE_TARGET`**, in either position and judged by one check: a name that
is not a machine (for `machines`) or not a declaration carrying a contract (for
`contracts`), any target on `arenas`, `concurrency` or `all`, whose events
belong to no one declaration, and a colon with nothing after it:

```console
$ blz run app.blz --trace=machines:Lite
E_TRACE_TARGET: 'Lite' is not a machine, so `--trace=machines:Lite` would trace nothing. The machines are: Door, Pump.
```

```console
$ blz run app.blz --trace=arenas:main
E_TRACE_TARGET: `--trace=arenas` takes no target — its events belong to no one declaration a name can pick out. Write `--trace=arenas`, or scope `--trace=machines:<name>` / `--trace=contracts:<name>` to a declaration.
```

The source form is the same check, at the `trace` line:

```blitz,fails
// lite.blz — app.blz with a `trace` line on top
trace machines Lite                  // ❌ E_TRACE_TARGET: no machine is named Lite

machine Door
    state Open
    state Off terminal
    on shutdown: Open -> Off
end

machine Pump
    state Idle
    state Off terminal
    on stop: Idle -> Off
end

fn main()
    mut d = Door { state: Door.Open }
    d.shutdown()?
    mut p = Pump { state: Pump.Idle }
    p.stop()?
end
```

```console
$ blz run lite.blz
SemanticError at lite.blz:2: E_TRACE_TARGET: 'Lite' is not a machine, so `trace machines Lite` would trace nothing. The machines are: Door, Pump.
```

**The trace file — `--trace-file=<path>`** (R76 V1). With the flag, every
record goes to one regular file instead of stderr, and the file ends with how
the program stopped:

```bash
blz run app.blz --trace=contracts --trace-file=trace.jsonl
blz test app.blz --trace=all --trace-file=trace.jsonl
tail -F trace.jsonl | jq -c 'select(.trace == "contract" and .passed == false)'   # the live view
```

- **The file.** `blz run` and `blz test` start it empty for the run (a build
  that fails leaves the previous run's file alone) and hand the path to the
  binary in `BLITZ_TRACE_FILE`, the transport the crash file uses; a binary run
  on its own reads the same variable and **appends**. The path must name a
  regular file — one that never waits for a reader, so a slow consumer cannot
  stop or hang the program — and is made when it does not exist. A FIFO, a
  socket, a device, a path that cannot be made, and a program that traces
  nothing (no `--trace` and no `trace` line) are **`E_TRACE_FILE`**:

  ```console
  $ blz run app.blz --trace=machines --trace-file=/dev/null
  E_TRACE_FILE: '/dev/null' is not a regular file, so it cannot be the trace file: a FIFO, a socket or a device waits for its reader, and the trace must not. Name a file path.
  ```

  ```console
  $ blz run app.blz --trace-file=trace.jsonl
  E_TRACE_FILE: --trace-file=trace.jsonl names a file for the trace, and nothing is traced. Add --trace=<mode> (or --trace=<mode>:<name>), or a `trace <mode>` line to the program.
  ```

  Under `--target=wasm32-wasip1` the module writes the trace in a directory of
  its own that the launcher hands it beside its grant, and the launcher copies
  it to the path when the module ends — no grant is widened for it.
- **Every record is written whole and at once.** The program writes through one
  stream opened in append mode and flushes after each record, under the
  stream's lock: a record longer than a pipe's buffer is one line however many
  tasks write at once, and a test child that `_exit`s loses nothing. There is no
  sequence number and no loss record, because nothing is dropped. A write that
  fails — a full disk — is reported **once** on stderr, `trace: write to
  <path> failed: <reason>; later records are lost`, and tracing stops; the
  program goes on. A file the binary cannot open (a path given to a binary run
  on its own) is reported once, `trace: cannot open <path>: <reason>; records
  go to stderr`, and the records go to stderr.
- **Under `blz test`, every record names its test**: `"test"`, the test's name
  as written, and for a table-driven test `"case"`, the row's index. Tests run
  one at a time, each in a process of its own, and append to the one file — the
  `test`/`case` fields are what tell one process's records (and arena ids) from
  the next's:

  ```
  {"trace":"contract","fn":"halve","kind":"require","expr":"n % 2 == 0","passed":true,"at":"unit.blz:6","lhs":0,"rhs":0,"test":"table","case":0}
  ```
- **The stop record is the file's last.** Every stop the runtime reports — an
  overflow, a bounds failure, a false `require`/`ensure`/`invariant`, an
  arena cap, an `Error` out of `main` — appends
  `{"trace":"stop","report":"<the stop's headline>","open_calls":[]}` after
  the records made before it, in a test child too (with its `test`/`case`),
  and nothing is written after it. `open_calls` is `[]` until `trace calls`
  (V3) exists; the field is there so the shape is already the final one. A
  **signal** (a null dereference, a runaway recursion) cannot write it: its
  handler may format nothing. (A use of memory a free retired is a
  stop, though a fault finds it: it writes the record like any other stop.) So a file that ends without a `stop` record ended
  in a signal, and the chain that reached it is in the crash report `blz run`
  prints, not in the file:

  ```
  {"trace":"contract","fn":"halve","kind":"require","expr":"n % 2 == 0","passed":false,"at":"app.blz:10","lhs":1,"rhs":0}
  {"trace":"stop","report":"precondition: n % 2 == 0 (1 == 0) — halve(3) at app.blz:18","open_calls":[]}
  ```
- **Without the flag, records go to stderr as before** — the stop record too.
  The `test`/`case` fields are carried either way.

The runtime side is `lib/preamble.h`, "The trace writer"; the test is
`test/api_test_trace_file.sh`.

**A command line is applied in full or rejected.** Every argument is a command,
a flag with a value it takes, or a file the command reads or writes; anything
else stops the compiler before a byte is compiled or written, exit 1, with a code:

| Code | When |
|------|------|
| `E_UNKNOWN_FLAG` | an argument starting with `-` that is not a flag; the message lists the flags |
| `E_FLAG_VALUE` | a flag given a value it does not take (`--verify-limit=5O`, `--task-grace-ms=soon`) |
| `E_TRACE_MODE` | `--trace=` given anything but one mode |
| `E_TRACE_TARGET` | `--trace=<mode>:<target>` whose target would trace nothing (above) |
| `E_TRACE_FILE` | `--trace-file=` given anything but a regular file (or a path that can be made as one), or given to a program that traces nothing |
| `E_EXTRA_ARG` | a positional argument the command has no use for (a second file to `run` or `verify`, a fourth to `graph query`) |

Under `--json` the error is one document, whichever side of the bad argument
`--json` was written on:

```json
{"tool":"blitz","version":"0.13.2","success":false,
 "error":{"type":"UsageError","code":"E_UNKNOWN_FLAG","message":"E_UNKNOWN_FLAG: '--bogus' is not a blitzc flag. The flags are: …"}}
```

**The same holds for every command**, not only the compiling ones: `graph dump`,
`graph patch`, `graph surface`, `graph query`, `cert`, `cert diff`, `spec`,
`mutate`, `fleet`, `version`, and the driver-internal `gcc-report`,
`extern-question`, `extern-answers` and `pkg` verbs. Each reads its command line against one table — `Cli_flag_row` in
[`src/cli_flags.blz`](../../src/cli_flags.blz), a `<command>`/`<flag>` row per
flag — so an argument beginning with `-` that is no flag of that command is
`E_UNKNOWN_FLAG` listing the flags it does take (or saying it takes none), a
flag's value is judged as the compiling commands judge it (`E_FLAG_VALUE`), and
a positional past the ones the command reads is `E_EXTRA_ARG`. Each command
reports in its own shape: `graph dump`/`patch` in their failure document under
`"phase":"usage"`, `graph query`, `cert` and `fleet` in their JSON error, `spec`
and `mutate` on stderr (or as JSON under `--json`). A positional never begins
with `-`, in any command.

`blz` owns `--release` and `--json`, reads `--target=` to pick the backend and
forwards it along with every other `-` argument to the compiler verbatim, so the
compiler's flag table is the only one: a misspelled flag is the compiler's error,
never an output path.

**Every compile that is linked goes through one helper, `blz_emit`**
([`tools/blz_emit.sh`](../../tools/blz_emit.sh)), so the launcher never links or
runs C that the current invocation did not produce: the compiler writes to a
fresh path, which replaces the old file only when the compiler exits 0 and wrote
something. `blz run`, `blz test`, `blz rebuild`, `blz rosetta`, the doc-snippet
gate and the check-coverage grid all use it. On a failed compile the previous
file is left as it was — for `build/output.c` that is what `blz recover`
relinks from.

---

### `test` — Run the full CI test suite

```bash
blz test
```

Runs:
1. Native Blitz tests (`test/test_*.blz`) via compile+run. Every positive one is written in `test` blocks (`blz check` fails any that is not: `tools/lint_test_framework.sh`); a program whose subject is `fn main` itself lives in `test/main_programs/` and is run, with its exit status and output checked, by `test/api_test_main_programs.sh`.
2. Rejection tests: `test "name" rejects "<text>"` blocks, in the same `test/test_*.blz` files (`test/test_<feature>_rejects*.blz`). Each block is a compilation unit judged in-process by the pipeline `blz run` runs, and passes iff that unit is rejected with a diagnostic containing the text (`// EXPECT-AT:` / `// EXPECT-ONLY` in the body also pin where, and that nothing else is reported). There is no other kind of negative test file: a `test/test_*.blz` with no `test` block fails `blz check`.
3. In-module tests: any `src/` or `std/` file with a column-0 `test "` block. A tree with none is a tree like any other; a tree the search cannot read fails, naming why.

`blz test <file.blz>` runs one file — the caller's, resolved from the caller's directory. A program without `test` blocks (and without `// NO-GOLDEN:`) is compared against the golden **beside it**, `<dir>/golden/<name>.out`, when one exists: the file's own directory's `golden/` (this repo's suite has none left: its positive tests are all `test` blocks). Nothing of the compiler's checkout is read for a file outside it. The comparison waits for the last program that holds its output: one that the test started may print after the test's own end. A golden that has a name and cannot be read (a link that leads nowhere, a folder) is a failure that names it. Under `blz test`, stdout is a pipe and never a terminal, with a golden or without.

**A failed test's stop has its chain** (R70 R1, as under `run`). After
the reporter's own output, each test that stopped is listed on stderr under its
name, with the calls that reached the stop — for a signal, which the reporter
can only call `stopped by signal 11`, that is where the line is named:

```
test second of a one-node list: null dereference at chain_test.blz:8 in second_value
  called from test second of a one-node list at chain_test.blz:26
test rows case[1]: precondition: n % 2 == 0 (1 == 0) — halve(case.n) at chain_test.blz:41
  called from halve at chain_test.blz:12
  called from test rows case[1] at chain_test.blz:41
```

A `stops` test that passed asked for its stop and is not listed. In the suite
(`blz test` with no file) the chain is printed under the test's `FAIL … (runtime)` line.

**`--timeout=<seconds>` — a wall-clock limit per test, declared by the author**
(R70 D10). Off by default: without it a test may run as long as it
takes. With it, a test — or a `cases` row — whose process is still running after
that many seconds is killed and FAILS, naming the limit, and the suite goes on to
the next test: never a stuck suite, and never a verdict the author did not ask
for. It is the launcher's flag, for `blz test` with or without a file; the
compiler never sees it (`blz run app.blz --timeout=5` is `E_UNKNOWN_FLAG`), and
a value that is not a positive integer of seconds is `E_FLAG_VALUE` before
anything runs. With this `slow.blz`:

```blitz
// slow.blz
import "std/concurrency.blz"

test "parses a megabyte"
    const text: string = "1,".repeat(ambient, 524288)
    assertEq(text.count(","), 524288)?
end

test "loops forever" performs time
    println("entered the loop")
    loop
        Time.sleepMillis(10)
    end
end
```

```console
$ blz test slow.blz --timeout=1
running 2 tests
test parses a megabyte ... ok
test loops forever ... entered the loop
FAILED: timed out after 1s

test result: FAILED. 1 passed; 1 failed
```

A `stops` test past the limit fails the same way (`FAILED: timed out after 1s,
with no report to contain "precondition"`): the limit never stands in for a
stop. What the test printed up to its last newline is kept — a test's child is
line-buffered (under `run`, above) — and the kill is a signal, so a partial line
is lost with it. The limit is applied by the harness to the process it forks per
test, so where no child can be made (Windows, `fork` failing) a test runs
in-process and no limit applies, as no isolation does. The test binary reads it
from `BLITZ_TEST_TIMEOUT`; `test/api_test_test_timeout.sh` pins the report, the
control (a slow test under a larger limit passes; no flag, no limit) and the
launcher's refusals.

**Performance note:** Native `.blz` tests compile with GCC `-O0` (no optimization) to maximize test feedback speed. `blz run` is `-O0` too; add `--release` for a `-O3` build. Timing is displayed at the end of the test run.

---

### `verify` — Static verification of a `.blz` file

```bash
blz verify <file.blz>
blz verify <file.blz> --json
blz verify <file.blz> --verify-limit=200000
```

```bash
blz verify test/verify_good.blz
blz verify test/verify_bad.blz --json
blz verify test/verify_compose.blz --verify-limit=500000
```

`verify`, like `run` and `test`, judges the functions of `std/` that the program names; `cert`, `doc`, `graph`, the API and `--json` judge every body of what it imports, so only these speak of one that the program doesn't use.

Runs three checkers natively inside `blitzc`:

1. **State machine verifier** (`src/verifier.blz`) — V001 (unreachable), V002 (deadlock), V003 (infinite cycle) — each on every machine and on every `compose` product — V004 (compose invariant violated). V003 is satisfied for every non-terminal state by a multi-origin transition `on event: A | B | C -> terminal`.
2. **Lifetime checker** (`src/lifetime_checker.blz`) — L001 (a `store` whose lifetime is too short; L001-C closure-captured borrow), L002 (channel outlives arena), L003 (any local captured in a spawn literal — `mut` / `const` / `for` binding), L016 (a `@release`-marked handle — a `File` — neither released nor handed on), L005-W (peer-arena advisory), L009 (allocation-intent conflict), L019 (a cleanup frees an arena), L020 (an `Arena` held by value inside another value); and the **lifetime model** (`src/lc_model.blz`, told by `src/lc_told.blz`) — L004 (an arena that some path neither destroys nor hands on), L015 (memory read after a free of its arena, or left where that free leaves it dangling), L018 (a spawned task shares memory freed before its arena joins it), L021 (a body that the model can't follow)
3. **Lifetime/transit typechecks** (`src/typechecker.blz`) — L006 (definite assignment: `mut x: T` read before assignment on every path), L007 (Channel<T> transit-safety)
4. **Contract verifier** (`src/contract_verifier.blz`) — C001 (clause proven), C002 (clause checked at runtime), `E_CONTRACT_VACUOUS` (a clause nothing can violate); and, for each call of a function with a `require`, one obligation per clause, C001 when the call meets it provably and C002 when it is checked as the call runs

**`--verify-limit=N`** (default 50,000) — bounds the per-`compose` BFS exploration. When the limit is hit without finding a violation, the composition is **`V004-PARTIAL`: not verified**. No violation was found in the part explored, which is not a proof — the one state breaking the invariant can be the last one a breadth-first exploration reaches (`rosetta/009_compose/rejects/proof_unfinished_at_limit_bad.blz` is exactly that). Early-found violations still take precedence over the limit. The message names the composition, the limit it stopped at, the states it explored, and the limit that finishes it — the product of its machines' state counts, which bounds the reachable states:

```
V004-PARTIAL: composition 'AB' is not verified: its exploration stopped at --verify-limit=2 after 2 states explored, with no invariant violation in that part of its space. A partial exploration is not a proof; --verify-limit=4 (the product of its machines' state counts) explores all of it
```

Raise the limit, or add guards (`on event: param.src -> param.dst when expr`) to shrink the reachable space. There is no flag that accepts a partial result: the larger limit is the way to a pass.

**Which commands fail on a partial exploration** — a command whose product is a verdict fails; a command whose product is a program to run warns and runs it (#33):

| Command | A `V004-PARTIAL` composition |
|---|---|
| `blz verify` (text and `--json`), `api` mode `"verify"` | **fails**, exit 1 — the error report carries `verification.compositions[]` with `result: "partial"` |
| `blz check`, `blz rosetta` (and so CI) | **fail** — they set `BLITZ_VERIFY_STRICT=1`, which holds every compilation they make (the suite, the shipped `.blz`, the corpus and its certificates, the doc snippets) to `verify`'s verdict |
| `blz run`, `blz test`, a plain compile, `api` mode `"full"`, the `graph patch` gate | **warn and continue**: a `warning: V004-PARTIAL: …` line on stderr naming the composition, the limit and the states explored, and the program is built and run; `api` `"full"` answers `success: true` with the row certified as `result: "partial"`, and the `graph patch` gate admits the edit. Under `BLITZ_VERIFY_STRICT=1` each of these fails instead |

Every machine and every composition is checked on every run, by every command: no verdict is saved or read back, so none can be stale (a `.blitz_verify_cache` an older compiler left behind is not read, and can be deleted).

**A contract clause nothing can violate is `E_CONTRACT_VACUOUS`** (R70 R7.3). The prover is asked each clause with every fact about the body withheld — each name the body writes, and `result`, unknown; the requires as the only hypotheses — and a clause it discharges so holds whatever the body does, so it checks nothing: `ensure result == result`, `require true`, an ensure a require already holds on an input the body never writes, a require the clauses before it already hold, an invariant that holds by arithmetic. A require the clauses before it rule out can never hold, so no call meets the contract (reported once, at the clause that closes the contradiction). A clause is judged only against the clauses checked before it, and not across one that calls a function which may write what it reads; a machine event's state change is a write its ensures see. A closure's clauses are rows too, under the name its stop reports (`the closure passed to apply`, `the spawned task`). The verdict is read off the prover, never off a list of spellings. The report names the clause, where it is, the fact that made it true, and the form to write:

```
E_CONTRACT_VACUOUS: ensure n >= 0 in 'sum_to_n' can never fail: it follows from require n >= 0 (line 46) with no fact about the body, so it checks nothing — an ensure states what the body guarantees: name `result` or a value the body writes, or remove the clause
E_CONTRACT_VACUOUS: require n < 0 in 'never' can never hold: require n > 0 (line 25) rules it out, so no call satisfies the contract and every clause of 'never' is vacuous — widen it, or drop the clause it contradicts
```

The certificate records the clause with `status: "vacuous"`, never as `proven`. Which commands fail on one is the V004-PARTIAL split above: `blz verify` (text and `--json`, where the errors carry `c_` ids), `api` mode `"verify"`, and every compilation under `BLITZ_VERIFY_STRICT=1` (`blz check`, `blz rosetta`) **fail**; `blz run`, `blz test`, a plain compile, `api` mode `"full"` and the `graph patch` gate **warn and continue** with a `warning: E_CONTRACT_VACUOUS: …` line on stderr that says which commands fail on it.

**Every run says what it concluded.** A passing run prints its `C001`/`C002`
notes and then one verdict line, the last line on stdout, exit 0:

```
C002: Runtime check: ensure result + result == n in 'halve'
C001: Proven: require n >= 0 of 'halve' at halve(10) in 'main' [symbolic]
C001: Proven: require n % 2 == 0 of 'halve' at halve(10) in 'main' [symbolic]
C002: Runtime check: require n >= 0 of 'halve' at halve(k) in 'main'
C002: Runtime check: require n % 2 == 0 of 'halve' at halve(k) in 'main'
OK: app.blz verified: 0 state machines, 0 compositions, 3 contract clauses (0 proven, 1 checked at runtime, 2 caller-enforced), 4 call-site obligations (2 proven, 2 checked at runtime), no lifetime errors
```

The line counts every clause of the program's own files once, in the buckets
`blz doc` and the certificate count: proven, checked at runtime,
caller-enforced (a `require`), and vacuous when there is one. A `require` is
then accounted for where it is checked — at each call: one **call-site
obligation** per clause per call, `proven` when the clause, its parameters
read as the call's operands in the state the body's model holds at that call,
follows from what the caller knows there (its requires, its leading
`if … return Error(…)` guards once passed, the callee's earlier clauses), and
`runtime` otherwise. A name the clause reads that is not a parameter (a
global `LIM`) is the callee's declaration, so it is known at the call only in
the callee's own file and only where nothing in scope binds that name; another
file may declare its own `LIM`. A call inside a `defer`, a `spawn` or a contract clause
runs at another time, so only constants are known there; a piped call's
operands are not read. The call-site notes are the report's: `blz verify`
prints them, `blz run` and `blz test` do not. Every composition the line
counts was explored to the end. A failing run — a composition stopped at `--verify-limit`
included, and a pinned item of a `blitz.spec.lock` that changed (`E_SPEC_LOCK`,
see `spec` below) — prints its diagnostics and exits 1.

**With `--json`, stdout is exactly one JSON document, whatever the outcome.** On
success it is the certificate — `"success":true`, `"phase":"verify"`, and what
each checker established (per-machine reachability / deadlock / termination
verdicts, per-composition results, per-clause contract status, effects); see
[FEATURES.md §Verification certificates](FEATURES.md#verification-certificates)
for the full schema. On failure it is the error report of the phase that failed
(`syntax`, `typecheck` or `verify`, as in the table under `--json` above). It is
the same document `api` mode answers a `verify` request with.

---

### `testgen` — Generate tests from state machines and contracts

```bash
blz testgen <file.blz>
blz testgen <file.blz> output.blz
blz testgen <file.blz> output.blz --json
```

```bash
blz testgen test/verify_good.blz
blz testgen test/test_contracts.blz tests.blz --json
```

Analyzes all `machine` definitions and functions with `require` clauses, generating a complete `.blz` test file with:

**State Machine Path Coverage:**

1. **Path coverage tests** — the shortest path from the first declared state to each terminal state, however long
2. **Invalid transition tests** — for each non-terminal state, fires every event that does not leave it, and asks for its `Error` and the state unchanged
3. **Cycle detection tests** — exercises self-loops multiple times, verifies state stability

An event with parameters, or with a contract, is fired with arguments that every `require` and `ensure` of it holds of (`m.go(21, 201)?`). They are looked for among the values that the clauses' own literals suggest, for parameters that are numbers, bools, strings, enums, machines, pointers (`null`) and structs (`T {}`, for a struct of the program's own whose zero holds no struct with an `invariant`).

**Contract Boundary Tests:**

4. **Boundary violation tests** — for each `require param OP literal` clause, calls the function with the exact boundary value that violates the constraint, as a `test "…" stops "precondition: <predicate>"` block: a violated `require` stops the program at the call, and the test passes only on that stop
5. **Boundary satisfaction tests** — calls with the minimum value that satisfies the constraint; the test passes by completing

Supported comparisons: `>`, `>=`, `<`, `<=`, `==`, `!=` between a parameter and an integer literal. Multi-parameter comparisons (e.g., `require lo <= hi`) and struct pointer parameters are skipped.

**Union Variant Tests:**

6. **Variant instantiation tests** — for each `union` definition, generates one test per variant that instantiates it, verifies the tag, and exercises a full `match` to confirm the correct branch is taken

Payload types are auto-populated with defaults: `0` for i64, `0.0` for f64, `true` for bool, `"test"` for string.

The generated file is a test file of native `test "…"` blocks — run it with `blz test <file>`, which emits the harness and reports each test. Contract functions are emitted as stubs (same signature + requires + a body returning a default of the return type), so a function of any return type is covered.

**The file `testgen` writes compiles on its own.** What it restates can name what it does not declare — a stub's `require helper(m) >= 0` calls `helper`, a clause compares with a `const` or calls `n.abs()`, a union variant carries a struct — so the file **carries** it: a declaration of the program's own files is copied verbatim from its source (marked `// Carried from <file>:<line>`), together with whatever that copy names in turn, and a std/ module outside the prelude is imported. A function carried that way is not stubbed as well; its boundary tests call the copy. Unions and machines are carried verbatim too, rather than re-rendered: every arm of a machine is there, fired by a test or not.

**What is not generated is said, with its reason**, in the file, in the summary line (`(2 left out, each with its reason in the file)`) and under `--json` in `left_out`:

```
// Not generated: a test that fires `M.go(k: i64)`: none of the 24 combinations of arguments tried satisfies `require k > 5 and k < 3`
// Not generated: a test that fires `M.ask(k: i64)`: whether `require valid(k)` holds cannot be read from its text
// Not generated: a test in the state `M.B`: the way to it fires `go(k: i64)`, which no test does
// Not generated: a test of the variant `U.Vs`: no value of its payload's type `Vec<i64>` can be written here
```

So a clause that calls a function leaves its event out, whatever the function does, and so does one that compares an `f32`, which holds the nearest value of 24 bits: only literals, parameters, constants, `self.state`, `old(…)`, a string's `length`, `a.eq(b)` on strings and the operators over them are read.
Before it reports success `testgen` parses and typechecks the file; if it does not compile, the file is removed and the command fails with the compiler's diagnostic (`testgen: the generated tests do not compile, so <out> was not written: <out>:<line>: <E_CODE: …>`), exit 1 — under `--json`, one `{"success":false,"error":{"type":"TestGenError",…}}` document.

**Default output:** `testgen_output.blz` (or specify a custom path as second argument).

**One file per module.** A module's private names are its own, and the file
carries copies of what it tests, so each module that declares something tested
gets a file of its own: the root module's tests go to the output path, another
module's beside it, named by its qualifier — `testgen_output.mod_net_shttp.blz`
for `net/http/` (SYNTAX §16.5). Two modules may then each declare a private
`Light` and each file tests its own. Every file compiles or none is kept, and
the summary line names each one (`Generated 14 tests -> testgen_output.blz,
testgen_output.mod_a.blz, …`).

**JSON mode (`--json`)** outputs a verification certificate:

```json
{
  "test_generation": {
    "state_machine_path_tests": 2,
    "invalid_transition_tests": 8,
    "cycle_tests": 0,
    "contract_boundary_tests": 4,
    "union_variant_tests": 3,
    "total_generated": 17,
    "files": ["testgen_output.blz"],
    "left_out": [
      {"test": "a test that fires `M.ask(k: i64)`", "reason": "whether `require valid(k)` holds cannot be read from its text"}
    ]
  }
}
```

**Running generated tests:**

```bash
blz testgen app.blz tests.blz      # generate
blz run tests.blz                   # compile + run the generated tests
```

---

### `doc` — Generate a behavioral document
```bash
blz doc <file.blz>               # prints Markdown to stdout
blz doc <file.blz> > DESIGN.md   # or redirect to a file
```

Projects the verification certificate into a **read-only Markdown behavioral
document** — a per-declaration view of what the code *provably* does. Imports are
filtered out (FileBoundary attribution); only the target file's declarations are
rendered. For each it shows:

- **Intent / Rationale** — the decl's `@doc` `purpose:` and `why:` clauses; the
  rationale is explicitly banner-marked **UNVERIFIED** (author prose, never a
  checked claim).
- **Contracts** — every `require` / `ensure` / `invariant` with the full predicate
  text and a status badge: **proven** (C001, statically discharged) /
  **runtime-checked** (C002) / **caller-enforced** (function preconditions),
  the last followed by how its calls discharge it — `caller-enforced (1 of 2
  call sites proven)` — when the program calls the function.
- **State machines** — V001 (reachable) / V002 (deadlock-free) / V003 (reaches
  terminal) verdicts.
- **Effects** — `pure`, or the declared `performs` set.
- **Marks** — a function's parameter marks (`` `@path(path)` `@writes(path)` ``,
  `@host`, `@exec`, `@release`), written or inferred on a private function: an
  inferred mark carries the same obligation, so it prints the same.
- **Shape header** — the clause count with the proven / runtime-checked /
  caller-enforced (and vacuous) split `blz verify` prints, the call-site
  obligations of the file's own calls (proven / runtime-checked), the machine
  count and the public surface.
- **Grant** — when the file declares `main`, a `## Grant of \`main\`` section: what
  the program may touch, read off the certificate (`src/grant.blz`, R73
  §3.1) — its effects; its files as the kernel would draw them, each with the access
  the calls whose path can match it need (`read subtree ./data (rooted at the launch
  directory)`, `read+write` when one of them is marked `@writes`; a path is traced
  back to the call that names it, and one computed at run time can match every
  pattern of its file; `read, the whole filesystem` when
  a call that only reads carries no `path(...)` grant; `read+write the whole
  filesystem` for `path("**")`); its network and processes; and the
  kernel containment layer the binary installs — `landlock+seccomp` on Linux, less
  what the running kernel lacks — a program that starts the programs its `exec(...)`
  grants name holds it too, and they run under `landlock+seccomp-denylist`, started by
  a spawner forked before the allowlist; `none` for a wasm32-wasip1 module
  (R73 C.2, "Containment at run time" below). The
  same lines as `graph query <f> grant main` and the certificates' `grant`.
- **Witnesses** — concrete boundary inputs derived from each `require param OP
  int-literal` clause (tightest passing value · violating value → Error),
  reusing TestGen's boundary semantics. Generated FROM the spec — labeled
  *"generated, not executed by `blitz doc`"*; field/multi-param clauses are
  honestly skipped.
- **Reverse-edge index** (`Used by`) — which in-file functions call this one (the
  "blast radius" query), in either call spelling: an edge is the callee the
  typechecker resolved for a direct call (`b.bump()` uses `B_bump`) — no
  lifetime/escape inference (region-types clean).
- **Dependency edges** — per-fn `Uses` (in-file struct/machine types in the
  signature), per-struct `Field types` (fields typed as another in-file type),
  and a `compose` entry (participants + the V004 product-invariant verdict).
- **Machine-path witnesses** — the shortest event sequence from the initial
  state to each terminal (BFS over the transition graph, multi-origin sources
  expanded), labeled generated-not-executed.

The document is **regenerated from source on every run, never stored**, so it
cannot drift from the code. It is ~12–16× smaller than the source it summarizes
(`src/parser.blz` 1616 lines → 138 lines). Implemented in
[`src/doc_emit.blz`](../../src/doc_emit.blz).

**v1 limitations:** renders only facts the pipeline already computes.
Contract-boundary witness derivation covers `param OP int-literal` requires
(TestGen's supported set); dependency edges are syntactic by-name (no
typechecker resolution). Design:
R21.
For per-declaration *queries* over the same graph, see [`graph query`](#graph-query--knowledge-graph-queries-for-agents).

---

### `api` — Machine-readable compilation API

```bash
echo '{"mode": "full", "source": "rosetta/001_match_arm/main.blz"}' | blz api
```

`blz api` forwards its arguments verbatim to `blitzc api`, which reads its
requests from stdin and takes no file.

**Modes:**
| Mode | Description |
|------|-------------|
| `syntax` | Parse only — returns syntax errors |
| `typecheck` | Parse + type check — returns semantic errors |
| `verify` | Parse + type check + the verifiers — returns the certificate (`"phase":"verify"`), the same document `blitzc verify --json` writes |
| `full` | Full pipeline — returns compilation certificate |
| `graph_dump` / `graph_patch` | The [graph protocol](#graph-dump--graph-patch--agent-patch-protocol) over the api loop |

Any other `mode` is refused before any phase runs, with one document:
`{"tool":"blitz","version":…,"success":false,"error":{"type":"UsageError","code":"E_API_MODE","message":"E_API_MODE: 'verfy' is not an api mode. The modes are: syntax, typecheck, verify, full, graph_dump, graph_patch"}}`.

**Request format (one JSON line per request):**
```json
{"mode": "full", "source": "path/to/file.blz", "verify_limit": 50000}
```

| Field | Required | Default | Description |
|-------|----------|---------|-------------|
| `mode` | no | `"full"` | `"syntax"` \| `"typecheck"` \| `"verify"` \| `"full"` \| `"graph_dump"` \| `"graph_patch"` |
| `source` | yes | — | Path to the `.blz` source file |
| `verify_limit` | no | `50000` | Bounds the per-`compose` BFS exploration. Accepts unquoted int or quoted string. Hit the limit without a violation → `compositions[i].result == "partial"` with that row's `verify_limit` and `states_explored`: `success: false` in `verify` mode (and in `full` under `BLITZ_VERIFY_STRICT=1`), `success: true` in `full`. |

**Success response (`verification` + `metadata` blocks):**
```json
{
  "success": true,
  "phase": "codegen",
  "errors": [],
  "certificate": {
    "source_file": "hello.blz",
    "guarantees": ["All state machines are deadlock-free", ...],
    "verification": {
      "state_machines": [
        {
          "name": "Door",
          "file": "hello.blz",
          "reachability": true,
          "deadlock_free": true,
          "termination": true
        }
      ],
      "compositions": [
        {
          "name": "DoorSystem",
          "file": "hello.blz",
          "result": "pass",
          "states_explored": 7,
          "theoretical_max": 9,
          "guards_applied": 4,
          "invariant_violations": 0
        }
      ]
    },
    "contracts": [
      { "fn": "withdraw", "clause": "require", "predicate": "amount > 0", "status": "caller_enforced", "line": 12, "file": "hello.blz" },
      { "fn": "withdraw", "clause": "ensure", "predicate": "balance >= 0", "status": "proven", "line": 14, "file": "hello.blz" },
      { "fn": "Vec_push", "clause": "ensure", "predicate": "v.length == old(v.length) + 1", "status": "proven", "line": 91, "proven_in": 3, "instances": 3, "file": "std/vec.blz" }
    ],
    "call_sites": [
      { "caller": "main", "fn": "withdraw", "clause": "require", "predicate": "amount > 0", "call": "withdraw(&acc, 50)", "status": "proven", "ordinal": 1, "line": 30, "file": "hello.blz" }
    ],
    "effects": {
      "pure_functions": ["add", "validate"],
      "fs_functions": ["save_file"],
      "net_functions": [],
      "rng_functions": [],
      "purity_proven": true
    },
    "capabilities": {
      "modules": [
        {
          "file": "app.blz",
          "allowed_effects": "fs",
          "constraints": [
            {"type": "path", "pattern": "data/*.json"}
          ]
        }
      ],
      "enforcement_status": "verified"
    }
  },
  "metadata": {
    "verify_time_ms": 2
  },
  "fix_order": [],
  "independent_groups": []
}
```

**`certificate.verification.state_machines[]`** — per-machine outcome of V001/V002/V003. The three are computed for this document, never read from an earlier run.

**`certificate.verification.compositions[]`** — per-`compose` lazy-BFS outcome. `result` is `"pass"` / `"partial"` / `"fail"`. `partial` means the BFS hit `verify_limit` before finding a violation — the composition is NOT verified. Every row carries `states_explored`, `theoretical_max` (the product of its machines' state counts, which bounds the reachable states) and `verify_limit` (the limit it ran under), so a caller retries a partial with a larger `verify_limit` — `theoretical_max` always finishes it — without parsing the message. A `verify` request that ends partial is a failure document (`success: false`, a `V004-PARTIAL` error) that carries the same `verification` block.

**`metadata`** — top-level sibling of `certificate`. `verify_time_ms` is the elapsed verifier time.

**Error response:**
```json
{
  "success": false,
  "phase": "syntax",
  "errors": [
    {
      "id": "e_syntax_0",
      "code": "E_SYNTAX",
      "severity": "error",
      "message": "E_SYNTAX: expected an expression in an assignment, found `)` — the form is `total = total + n`",
      "line": 3
    }
  ],
  "fix_order": ["e_syntax_0"],
  "independent_groups": [["e_syntax_0"]]
}
```

---

### `rebuild` — Self-compile + link + test

```bash
blz rebuild
```

The compiler is `build/blitzc`. A checkout from 0.13.1 or before has it by a longer name: `rebuild`, `recover` and
`check` rename it, remove it when it is a rebuild's own leftover beside `build/blitzc`, and stop beside one that
may be yours.

Three steps, stop on first failure:

1. `tools/blzc.sh blitzc run src/main.blz build/output.c` — self-compile the compiler, under
   the reading of `unkept(...)` its source needs (`tools/blzc.sh`, `DEBT(unkept-handles-self-compile)`)
2. `gcc $BLZ_CSEM $BLZ_CSIZE -I lib build/output.c -o build/blitzc -O2 -lm $BLZ_CWARN` — link
   (`BLZ_CSEM`/`BLZ_CSIZE` from `tools/cflags.sh`; `BLZ_CWARN` is the `-Werror=…` set in `blitz.sh`,
   so C the compiler must never emit fails the link instead of being silenced).
   Alongside it, an `-O0` link of the same C self-compiles once to ask
   whether the emission changed (the fixpoint pre-check). When it did, the
   `-O2` link is stopped and the round repeats with the `-O0` binary as the
   emitter, so a compiler whose only job is to emit C never waits on `-O2`
3. Run the full test suite; if it passes AND the new binary passes the
   checkpoint gate (it must self-compile `src/main.blz` under `timeout 60` —
   the test suite alone never exercises a multi-import self-compile), save a
   checkpoint: binary → `build/blitzc.checkpoint`, and the verified
   `build/output.c` → a snapshot commit that the `blitz-checkpoint` git tag
   points at (see `recover`). A candidate that fails the gate exits 1 with
   `CHECKPOINT REFUSED` and overwrites nothing.

Use after editing anything under `src/*.blz` or `std/*.blz`. The checkpoint
that gets saved on success is how `recover` knows which binary and `output.c`
were last known good.

Implementation: [blitz.sh](../../blitz.sh) (rebuild + the checkpoint block at
the end of the test command).

---

### `recover` — Escalating disaster recovery

```bash
blz recover
```

Runs when `blitzc` is broken (can no longer self-compile). Tries three
gcc-based strategies in order, stopping on the first that produces a working binary:

| Step | Strategy |
|------|----------|
| 1 | Relink the current `build/output.c` with `gcc` (cheap — maybe the binary drifted from the .c) |
| 2 | Copy `build/blitzc.checkpoint` over the binary (the last known-good self-compile) |
| 3 | `git show blitz-checkpoint:build/output.c` — extract `output.c` from the snapshot commit the checkpoint step tagged (`build/` is git-ignored, so the snapshot lives in a synthetic commit, not in source history) |

Every level's self-compile probe runs under `timeout 60` (a poisoned binary
can hang, not just fail), and every successful step chains into `rebuild` to
verify end-to-end. There is no Python fallback.

Implementation: [blitz.sh](../../blitz.sh) (the recover block). Deeper
walkthrough:
[docs/ai/skills/06_checkpoint_recovery.md](skills/06_checkpoint_recovery.md).

---

### `check` — the full pre-commit gate

```bash
blz check
```

Runs the steps below and stops at the first that fails. A timed phase is named by
the label its row of the timing summary prints, and `tools/lint_blz_help.sh` holds
these bullets to the phases `blitz.sh` times, in the order it defines them: a phase
added, renamed or reordered there without its bullet here fails `blz check`.

**The order they run in is derived, not listed** (`tools/check_order.py --plan`, read
on every run from `tools/check_order.tsv`). The phases that need no compiler and read
no generated file (`lint-docs`, `lint-stdlib text`) run before the rebuild; the
rebuild next, with the merge train's regeneration of generated files; every other
phase after it, each after the phases whose output it reads. Within each tier the
next phase is the ready one with the highest (reds + 1) / cost, its reds the merge
train's red gates whose last started phase it was and its cost its median seconds
on the green ones (`tools/check_order.py --measure <dir> --update` re-measures both
from the train's `merge-train-result` artifacts). A red check stops as soon as a
red phase can be reached; a green one runs every phase either way. Each phase
prints `▸ check phase: <id>` as it starts, which is how a red gate's log names the
phase it was red in. With `BLITZ_RED_FILE=<file>` the check also leaves it there, as
`phase <id>`, with a line `test <file name>` for each test of the suite that failed; the
file is empty after a green check. The merge train reads it.

**`blz check --quick` runs the cheap phases and reports every one that fails.** It
takes the phases that cost at most 120 seconds in that table, and a dearer one that
is cheap on average with those it opens, as the corpus compile is
(`--quick=<seconds>` moves the limit), in the same order, with the compiler already
built. It rebuilds nothing, runs no suite, names the phases it left out, and warns
when `src/`, `std/` or `lib/` is newer than the compiler. Two of its phases read a sample
of their programs (addresses and runs of the lowered form): each also takes every program that
differs from the merge base with `origin/master`, committed or not, and says how many it drew
and how many it took for that. **It is not the gate:** a
commit needs `blz check`. Run it before a full check, which stops at its first
failure.

**`blz check --only=<phase,…>` runs the phases named, by their ids in
`tools/check_order.tsv`, and the ones they read**, in the same way: with the compiler
at hand, each to its end. Use it to run or to measure one phase, and not the tool
behind it by hand. Its last line says that only those ran, whether they pass or not: it
is not the gate. The check gives a phase its environment, the C compiler of the edit
loop and the warnings of the build among it, and a tool run alone may take another. A
phase that waits on the rebuild is refused.

- the GR#8 commit gate: installed as the `commit-msg` hook, then its self-test (untimed)
- **rebuild + test suite** — self-compile + fixpoint gate + the whole test suite. The new compiler is asked once for its own C, however many of them need it (`tools/self_emit.sh`). Each test's peak memory — the largest of the compiler, gcc and the program it runs, or of every process an api test starts — must stay within the self-build's (`blz_worker_peak_mb`), the figure the suite's width is divided by (`tools/fanout.sh`, `blz_peak_gate`). An api test that holds more by construction declares it in its header (`# fanout-worker: heavy — <why>`) and runs in a lane of its own, one at a time, beside as many parallel ones as leave it the room of two self-builds (`blz_heavy_beside`), or after them where fewer than two would fit; it is held to the memory its lane is given less a 20% margin (`blz_heavy_gate`). A compile of the compiler's source that is asked for its C, and not for a verdict, leaves the lifetime model out (`tools/blzc.sh --c-only`): the model emits nothing. The verdict is the compile the new compiler is asked for after the suite. The parallel ones start slowest first, by the times a run recorded (`tools/suite_times.tsv`), and before them any test with no time, whose number is printed (`tools/suite_order.sh`; `--update` writes the table from the last run that passed)
- **corpus compile** — every `.blz` that is ours compiled once, every trace channel on, for the gates that read a compilation of it: the canon probe, binding types and format literals (in lint-stdlib), error paths, effect edges, shipped .blz, the symbol probe, the kept types and the addresses of the lowered form (`tools/corpus_emit.sh`). The files of `src/` but `src/main.blz` are compiled without the lifetime model (`tools/blzc.sh --c-only`), and the pass says so: `src/main.blz` holds every one of them and is judged; one by one they took as long as the whole compiler, some 170 times. `src/main.blz` is compiled first, alone; the rest runs at the width that `REST_MB`, the most another input may hold, leaves in the memory there is.
- **lint-docs** — the doc audit and the tooling gates (see `lint-docs` below)
- **lint-stdlib text** — the half of `lint-stdlib` that reads no compiler and no generated file: the gcc flags, the bootstrap dance, the build identity, pipe readers, callee reads, fan-out widths, the C compilers the precompiled header was measured with (`tools/pch_same.py --check`), the suite's order (`tools/suite_order.sh --self-test`), test scratch paths, scratch cleanup, the test framework and the generated-file registry (`blz lint-stdlib --text`)
- **lint-preamble** — `lib/`: every function and variable takes its linkage from the `__BLZ_` words (`__BLZ_FN` is `static inline`) and has a linker name of the runtime's for a build of several C units (`tools/unit_names.py` rewrites them), no silent `std/` stubs, and C that a task may call on an arena beside an allocation takes the arena's lock, and a free joins the arena's tasks before it reads what they write (`tools/lint_sync_ffi.py`), and a function that emitted C can hand an `Arena*` begins by checking it (`tools/lint_arena_param.py`)
- **lint-stdlib** — its compiled half (`blz lint-stdlib --compiled`): `std/`'s name and `pub` surface against the language line
- **src certificate** — the compiler's own certificate against the last committed one (`tools/src_cert.sh --check`, see `cert` below)
- **emission record** — what the compiler emits for a fixed corpus against `tools/emission_record.tsv`, after its own self-test (see "The emission record" below)
- **verifier ablation self-test** — the gate below disables one check on purpose and must name it
- **verifier ablation** — every diagnostic code, disabled on its own, fails a test that reported it (`tools/verifier_ablation.py`). For each command that refuses under a switch (Environment Notes), a test that runs it must pass with a code off that it never reports: a refusal of the switch itself would read as a catch of every code. A code is asked of the tests that reported it cheapest first, by the time the suite run took on each (`check.suite.diag.ms`). A failure counts only when every run of the compiler under it ENDED: a test that fails because the compiler died (a stop, a signal, a resource limit — `lib/preamble.h`, "The stop mark") or ran out of time shows nothing about the check, so it is listed (`nonresults.tsv`) and the code is asked of its next test. The pairs run as many at once as their memory bounds (`BLITZ_ABLATE_MEM_MB`, 2 GB each) fit in what the gate has left — its cgroup's limit, or the machine's available memory
- **truth by execution self-test** — `tools/asan_truth.py --self-test`: every tool that takes a program's truth from a run (the lifetime model's cases, its convergence rounds, the l015 grid, its soundness rows, the alias and carry fuzz, the instance grid) builds the program in one place, by gcc and by clang at `-O0` under AddressSanitizer with `-DBLITZ_ASAN_POISON`, and reads the runs by one rule: a program reads freed memory when any build's run reports it, and ran clean only when every build's run is clean. For the lifetime model's cases a program that starts a task is run twice in each build, as it is and with its tasks held (`BLITZ_TASK_RUN=held`, read by that build alone: `spawn` returns once the task has begun, the task waits before its first line, a `Time.sleepMillis` outside a task returns at once), since one run shows one order of events and a reset drops a task that has not started; a task that began in no run backs no label. The self-test builds #1372's program, a field read after a call whose struct result is stored, which gcc at `-O0` leaves unchecked, and fails unless the rule reports it and its twin that frees nothing runs clean. The runtime is compiled once per run for each compiler, an object that every program is linked with; the self-test compares each function's instructions with those of a program built whole, by the machine's own compilers, and fails on one that differs
- **lifetime model** — the lifetime model (`BLITZ_LC_MODEL=1`, `src/lc_model.blz`) against each program's truth, SAFE or UNSAFE (`tools/lc_model_gate.py`). The place of a program says its truth, so a case is said one way: `tools/lc_model_unsafe/`, `tools/lc_model_safe/`, the blocks of `test/test_lc_model_*rejects.blz` (UNSAFE, but the safe programs of `test_lc_model_safe_rejects.blz`), the soundness manifest, and rosetta, a project entry installed first. Each was run with the lifetime family ablated when it was written. Every program is compiled with `BLITZ_LC_MODEL_CHECK=1`, and so is the compiler's own source: a heap edge where the order of the classes answers otherwise than the whole walk, a type given a second index, a type whose number or an answer kept by it is not what its text gives, a comparison of the heap's rows with its edges as one list that differs, or a walk that ended before what its blocks share had settled (one more pass changes something, or a fact grew unmarked), or a function of a recursive group whose walk, which goes on from the one of the round before, misses a line or a fact that a walk from the start finds, or a class whose member list is not the cells in it, or an answer of a call's memo that is not what the reference names, or a line that a passing state alone reported, by any rule but the one of a stale pointer's store, fails, and so does a body whose lowered form the structural check refuses (`VIRCHECK`, `src/vir_check.blz`), and an own-source run that walked no edge, closed no cycle, interned no type, compared no heap, ended no walk or compared no class. A label of UNSAFE only asks more of the model; a label of SAFE is never taken on its word: every program labelled SAFE is built with the lifetime family ablated under AddressSanitizer and run, and one that reads freed memory, or that no run backs (it does not build or does not end in a minute), fails, whatever a list says — one run per program, with stdin closed and no arguments, so a read of freed memory only some input reaches is not seen, and no `tools/*.known` list is read for it; and the number of programs of each source is pinned (`tools/lc_model_gate.pins`, whose lines two changes merge by their sum), so a case that goes is a line of the diff. It fails on a program the model accepts whose truth is UNSAFE, listed or not (a row that says so is refused), on a program with no verdict or past two minutes, on a place that holds no program, on a difference `tools/lc_model.known` does not hold with exactly that verdict, its cause and its open issue, and on a listed row that no longer differs. It first proves it fires on a compiler that does nothing, on one that hangs and on one that accepts an unsafe program a row names. The compiler's own source is not judged here. The programs run as many at once as memory holds (`tools/fanout.sh`), the compiler's own source beside them; the checks that count CPU seconds run after, alone It also holds what an author is told (`src/lc_text.blz`): each `Fix:` a message can offer is told of a program in `tools/lc_text/` (`<name>_bad.blz`), and each form it offers is a program there that the model accepts and that compiles (`<name>_ok.blz`); and every place where the model stops judging a body goes through one function, so its message has a reason and a line. It draws 900 programs with pointers into the middle of a struct or a `Result`, where a member has the name of one of the whole, or between two objects that point at each other (`tools/lc_middle_gen.py`), and runs each one that the model accepts. And it judges a small draw of each family of [`tools/lc_attack.py`](#does-a-change-of-the-lifetime-model-keep-its-rules-toolslc_attackpy), runs what is accepted, and leaves the rules of its table `FAULTS` out of the model in turn (`BLITZ_LC_MODEL_SELFTEST`): each has a program there that is accepted without it and reads freed memory.
- **lifetime model by its notes** — what a group's walk says is a function of what it noted (`tools/lc_model_again.py`). With `BLITZ_LC_AGAIN=1` the compiler walks each group of a program three times more, alone and with empty tables: once with each question of `src/lcm_ask.blz` noted; once with those notes and no program, of the other bodies their heads alone; and once in a program made from one note, which has the group's bodies, those heads, the summaries and the answers, all in words. All of them say the same, to the byte, leave the same cleanups run and words answered, read the same summaries, and go by as many cells. A reading of another body that the walk made on its way is made by each of them, and says the same. **What a replay asks for and wasn't handed stops it**: a summary, a body or an answer that is in none of its notes is named, and never read as the least that could be said. Each program is walked in two more forms, `main` by another name and its body written twice, so that a walk also finds what an earlier one left. (A refused program is gone through once more for what it is told; nothing of that is kept, so it is not walked again.) Each question that the first of these walks noted, or that the program's own walk noted beside those, is also written down, read back and asked again of the program, which has to answer the same. What the program kept of its first answers is put aside for that; in four programs a body changes in between, and there the replay has to find the other answer. While notes are taken, the tables in which the model keeps what it was answered are emptied before each group, and a question of the walk with empty tables that the program's own walk didn't note is a difference. For a group whose answers a later compile could take, so is a body that has another form after its walk, or a question that is answered otherwise now. Each kind of question the door has, each thing handed and each fact of the note (all three read off the source) is then withheld or said wrong in turn, in a program that needs it, and the walk has to differ, so the note has nothing that no walk needs; each of those tables is left filled in turn, and each reason for which nothing of a group is kept is left out, in a program that shows it, and what none shows is listed with why; and three pairs of programs that differ in one body, where something said of another changes, have to differ in an answer that the other noted. Which fields of the model a walk is handed and which it leaves is read off the source (`tools/lc_model_fields.py`, among the compiler's lints): one that the note doesn't have, or that nothing compares, fails until it does or says why not. `--all` is every program of the lifetime model's gate, by hand after a change of the door.
- **lifetime model grid** — the same model over the 2,267 cells `tools/l015_grid.py` generates (`tools/lc_model_gate.py --grid`), each against the verdict the grid derives for it; the pointer-tag grid below runs every cell and holds that verdict to the run. A cell that reads freed memory must be rejected and any other accepted, or be a row of `tools/lc_model_grid.known` with its issue. No row can list an unsafe cell the model accepts; the same self-test runs first
- **lifetime convergence self-test** — `tools/lc_model_convergence.py --self-test`: the tool that measures what share of unsafe programs the model accepts calls its planted programs what they are, builds a program's truth from whichever tree emits it (one that stops, one that emits another program, the tree itself), settles a disagreement of the trees' C only where every measured tree's C runs the program's twin UNSAFE, by the older report's kind and by every C compiler (a disagreement a twin settles; and left unsettled: a really unsafe program whose measured C hides every freed read, the same with the hiding tree second, a twin that does not build, a twin unsafe by one compiler, run with no truth or unsafe by another kind, an older report of another kind than `freed` settled only by a twin of that kind, no compiler's run, a row from before kinds were kept read by its why, a row whose twin would be the program itself, and the clauses that leave one unsettled before any twin, each where every twin would settle it), or its runtime's trace records refusing the operation the older C read freed memory in, at that line, every time the program asks it there, by every C compiler (a runtime planted to read freed memory in every send or recv: a send refused at its line and a helper's send refused at the helper's line settled; and left unsettled: a send it makes, a refusal at another line, a refusal of another operation, a read in the program's own code, a helper's send made and then refused at the same line, a loop's send made on one turn and refused on the next, and a refusal recorded under gcc and not clang; and the frame an older stack is read at), judges every disagreement again under `--rejudge`, settled or not, reads the answers of made-up compilers and judges its conditions on made-up counts as it must, takes up a stopped run's state only when it is that run's, generates the pinned set of programs — each census row that writes a value in one of several ways in each of them (a pair of arenas returned or written in place, its second arena reached by an offset from the first in nine spellings, a heap owner of an arena that is a struct or a resource) — and holds `--force` to what it is given, refusing what no program holds, and is refused by the compiler, with the code it names, every pair it leaves out as refused ([below](#is-the-lifetime-model-converging-toolslc_model_convergencepy)). It then runs each way of each part, and each family of the generator that has none, in a program whose own arena is freed and in one where another is, and requires of each that it is what it is written to be: a form that stops writing what it is for is accepted by every compiler, and a round would count that as no hole (444 programs); and it requires that the compiler builds every program the pinned set draws at random (4,500), since one refused for something that is not a lifetime never reaches a model. It asks them in 16 stages, each a process with a directory of its own, as many at once as memory holds (`tools/fanout.sh`), and fails when a stage fails or ends without a word; `--self-test STAGE` asks one alone. The measurement itself is run by hand.
- **review kit self-test** — `tools/review_kit.py --self-test`: the reviewer's kit ([12_review_by_execution.md](skills/12_review_by_execution.md)) holds no copy of the ablation list or the unsafe kinds, whole or in part — three codes or two kinds in one statement, however they are spelled — and its truth build ablates exactly `tools/l015_soundness.py`'s list; it reads a new hole, a hole both compilers share, a program with no truth and NOT-JUDGED as each must be read, calls a guard load-bearing only when an UNSAFE program moves from a verdict to ACCEPTED without it (a move to no answer is a broken compiler, a move of safe programs shows nothing), and keeps its cache bounded, least recently used first, never removing a path outside it. Under 1 s; no compiler is built.
- **l015 grid** — every cell of the generated free × use × value × path grid gets the verdict executing its program derives, or is a known disagreement listed with its issue (`tools/l015_grid.py`, R84)
- **l015 soundness rows** — every soundness program outside the grid is a row of `tools/l015_soundness.known` with its issue: one the compiler accepts is still accepted and its issue open (asked of GitHub where `gh` can read it), one it rejects is a `rejects` block of `test/`, and every program under `tools/l015_soundness/` has a row (`tools/l015_soundness.py`; `--run` also builds each accepted one ablated under ASan and requires it to read memory after its free, an arena's or a local's)
- **tc position grid** — every cell of the generated typechecker grid (position × defect × value form) is in the bucket `tools/tc_position_grid.known` lists for it, or rejected with a code; a cell that leaves its bucket either way fails, and so does an n/a row whose control is refused with another code than its note or whose defect program is accepted, and a row that names no cell (`tools/tc_position_grid.py --gate`). Here each control is typechecked only (`--fast`); the weekly job `tc-grid-weekly.yml` also links and runs every control
- **closure forms self-test** — the gate below must report one byte planted in each group of calls, and must not take two instances given one name for a renaming
- **closure forms** — a closure call written without its types, its type arguments or in the dot form is the fully written call: every spelling of each generated call emits the same C but for the names of the closure instances, one to one, and every refused program keeps its diagnostics (`tools/closure_forms_grid.py`, whose header says what that decides and what it does not)
- **pointer-tag grid** — the same grid with the lifetime family off, built as `blz run` builds it and without pointer tags: every unsafe cell stops in the first, every safe one prints the same in both, or the cell is listed in `tools/ptr_tags_grid.known` with what it is (`tools/ptr_tags_grid.py`).
- **l015 alias fuzz** — on random programs with aliases, loops and exits, and on ones with conditions over locals the body writes, L015 accepts none whose run reads freed memory: every accepted program is run on every input (`tools/l015_alias_fuzz.py`)
- **l015 carry fuzz** — on random programs whose loops and closures hand values from one run to the next and out at a `break`, a `continue` or a `return`, L015 accepts none whose run reads freed memory: every accepted program is run on every input (`tools/l015_carry_fuzz.py`, R93)
- **json ident** — every JSON response the compiler writes names its producer (`tools/lint_json_ident.sh`)
- every JSON response names its producer (`tools/lint_json_ident.sh`, untimed)
- **error paths** — a clean compilation enters no error path (`tools/lint_error_path.sh`)
- **effect edges** — every emitted call is an edge of the effect checks. A C function the call graph has no name for (a closure, a spawn's wrapper, a generated helper) is judged in the functions that name it, and one that nothing in the graph leads to fails (`tools/lint_effect_edges.sh`)
- **kept types** — the type that a node keeps is the one that working it out again gives, over every `.blz` of the corpus pass, and each place that takes a type back is told of when it is made to leave it (`tools/types_again.sh`)
- **addresses of the lowered form** — every address the emitted C takes is one the lowered form states, or is dead with its statement (`tools/vir_addr.py`, #899). The lifetime model reads the form and the program runs the C, and its proof assumes this: an address the C keeps and the form leaves out is a pointer the model never sees. The C is read as gcc reads it, its GIMPLE (`-fdump-tree-gimple-raw-lineno`), where every address is an operand, a macro of the runtime's and an array that decays included; the form is what the model is handed, an instance each and the closures converted, printed by `BLITZ_VIR=addr` (`src/vir_addr.blz`), which each compile of the corpus pass runs with. An address of the program's own variable, of a part of one or of an element needs an address operand of the same variable and part on that line, of a call of the same function where it is handed to one. One of a temporary may instead be shown to end with its statement: stored in no memory, and handed only to functions that do not keep it — a temporary handed on where the form states a variable of that callee and operand is a copy, and a callee that keeps it is a finding (#1724) —, which is read off their own C, the runtime's as the program's, through every call they make. What has no C to read (the C library's functions) or takes back what it stored is in a list of the tool with its reason, and a function on no list fails, as a listed name `lib/` no longer has does. The tool's head says what it does not see: order and paths, `&*p`, a value copied. It reads the corpus pass, `src/main.blz` for the compiler's source, and compiles with the lifetime rules off what only they reject; `--quick` takes one program in ten. It first proves it can fire on `tools/vir_addr_selftest.blz`, and on `tools/vir_addr_titles.blz`, whose tests have in their titles what a name of the form has: each address operand of the fixture's form, taken away, is missed, and an address kept by a line added to its C is found, as is a copy's handed on in the place of a variable's No two bodies of a form have one name, and the phase first asks what a name rests on (`tools/instance_names.py`): an instance made for the closures a function is handed is named by that function and those closures, down through what they capture, and a test's closure by its file too, as the parser knows a file and not as an import spells it; so neither a function added above nor an import added elsewhere changes another body's name or a caller's form.
- **runs of the lowered form** — what a program does when it runs is what its lowered form says (`tools/vir_runs.py`, #1935). What is proven of a program is proven of its form, so the form has to be what the program does. Each program is built with a hook on every entry and exit of a C function (`-finstrument-functions`) and run; the form is the one the model is handed, with its blocks (`BLITZ_VIR=runs`, `src/vir_addr.blz`). The calls that an activation made, in order, have to be those of one path through its body. Where the form settles a branch by constants that it stores itself (a bool, a small number, a member of an enum, a state, a Result's `ok`, a union's variant, through fields, pointers and callees), the path has to take that side. A function of the program that is called and has no body in the form is a finding too. By design an f-string's own calls, a read of a string in a derived helper, the dispatch of a key's hash and the rows of a test don't count; the tool's head has each with its reason, and what it can't show: a path that no run took, and the cleanups that a free runs (`tools/lint_effect_edges.sh` holds those, as edges). It reads a sample of `rosetta/`, `test/` and `tools/lc_model_safe/` and programs that it draws, whose conditions are all settled, under one seed; `vir-runs-weekly.yml` reads the whole tree and draws others. It first proves it can fire on `tools/vir_runs/`: with one branch cut to one side, or its sides turned round, there is a finding, and a form cut short is not read as whole
- **wasm target** — the `wasm32-wasip1` target against its runtime (`tools/lint_wasm_target.sh`)
- **i32 target** — every program in `test/` that the suite compiles also compiles and links with `gcc -m32 -fwrapv`, and every `test/test_*.blz` passes under `-m32` as it does on x86-64 (`tools/lint_i32_target.sh`)
- **fp contraction** — float kernels (n-body, mandelbrot) print the same bits at `-O0` and `-O3`, for the x86-64 baseline and an FMA target (x86-64-v3, or an arm64 host), and a `-ffp-contract=fast` build prints other bits, which proves the check can fire; a host that cannot build or run the FMA target is reported as not checked (`tools/lint_fp_contract.sh`, #754)
- **claims** — the sentences of the documents against what shows them: the self-test of `tools/claims/`, then its check of this tree (`tools/claims.sh`; see `claims` below)
- **unkept scan self-test** — the gate below must fail on a marked free with no row, on one the scan never saw run, on one with a word kept and on a row no free is written for
- **dangle scan self-test** — the dangling-pointer scan's own self-test on this machine's C compiler (`tools/dangle_scan.sh --self-test`): a planted pointer is kept under both layouts, its control is clean, and bytes a program never wrote are seen without the clearing flags and cleared with them. The weekly scan starts with it; here a fixture that holds only on one compiler fails the pull request instead of a week of scans
- **unkept scan** — every free the compiler's own source writes `unkept(...)`, as no program may (`E_UNKEPT`), has a row in `tools/unkept_scan.tsv`, written by `tools/dangle_scan.sh --corpus`: the scan saw it run and found no word pointing into what it gave up (`tools/unkept_scan.sh --check`; it reads the table and runs no scan)
- **doc snippets** — every ` ```blitz ` block of the docs compiles, or is rejected as its `fails` marks say
- **doc console** — every ` ```console ` transcript of the docs is run and its output compared byte for byte
- **shipped .blz** — every `.blz` of the tree compiles through blitzc and gcc, outside `src/`, `std/`, `test/`, `rosetta/` and the corpora that must fail; the blitzc half is read off the corpus pass, so this phase links (`tools/shipped_blz.sh`), each link's gcc held to the self-build's peak as the suite's tests are
- **symbol probe** — every name an emitted program uses resolves to a registry codegen owns
- **shadow probe** — every binding is written under the C name its declaration was given: each program, the compiler among them, is compiled with `BLITZ_SHADOW_PROBE=1` (every binding renamed) and its C syntax-checked, so an emission site that writes a binding's lexeme names an undeclared identifier (`tools/shadow_probe.sh`); the same compile runs the binding probe (`BLITZ_BINDING_PROBE=1`, `src/binding_probe.blz`): every use of a local binding in an accepted program carries the binding's identity (`ASTNode.binding_id`), and the run fails on one that does not, or when no use carried one
- **rosetta corpus** — `blz rosetta`, after its own self-test
- **ai_audit prompts** — every `benchmark/ai_audit/` prompt has a reference answer that follows its constraints and passes (`classify.sh --refs`)
- **contain syscalls** — the seccomp allowlist measured against the suite and the corpus
- the health check: per-struct field budgets and file sizes (untimed)

Use it before committing.

**What could not be checked is no pass.** A check that lacks what it needs on this
machine (the 32-bit libc, the WASI toolchain, `strace`) ends with status 3 and a line that
says what it did not look at ([tools/unchecked.sh](../../tools/unchecked.sh)). The other
phases go on. At the end `blz check` names every such line and exits 3, and "All checks
passed" is printed only when there is none; `--quick`, `--only` and a lint run by itself do
the same. A caller reads a 3 as "nothing failed, and this is no verdict": install what the
lines name, or run it on a machine that has it. Under CI, which installs those tools, a
missing one is a failure.

`blz test` counts such a test as `NOT RUN`, names it, and exits 0 when every test that ran
passed. Under CI a test that did not run fails the suite; and of tests picked with
`BLITZ_TEST_ONLY`, anything not looked at makes the status 3.
`tools/lint_unchecked.sh` looks for a check that leaves early with a 0 and does not say so.

**It is a verdict, so a partial verification fails it.** `check` exports
`BLITZ_VERIFY_STRICT=1`, so every compilation it makes treats a composition
explored only up to `--verify-limit` (`V004-PARTIAL`) as `blz verify` does —
an error — where `blz run` and `blz test` would only warn (see `verify` above).

**It prints a timing summary**, slowest phase first, so "it got slower" is a
number rather than a feeling:

```
Timing (wall clock, 4 cores):
   110s  lint-docs
    67s  rebuild + test suite
    38s  doc snippets
    20s  shipped .blz
     5s  lint-preamble
     1s  lint-stdlib
   241s  TOTAL
```

Wall clock, deliberately: it is what you wait, and user-time would read like a
regression on a machine with more cores. Sub-second phases are not listed — a
row of `0s` only makes the rows that matter harder to find.

**`BLITZ_CCACHE=1`** (opt-in, off by default) routes each test's *compile*
through `ccache`, keeping the link separate — ccache does not cache a combined
compile-and-link command, and reports neither a hit nor a miss for one. Measured
on this suite: the rebuild+suite phase goes 67 s → 45 s once the cache is warm,
a cold run costs ~nothing at check scale (243 s vs 241 s), and the whole check
goes 241 s → 214 s warm. It degrades to plain gcc, with a warning, when ccache
is not installed.

It is safe against stale artifacts *by construction*: ccache hashes the
**preprocessed** source, so an edit to `lib/preamble.h` changes the hash and
misses. Verified on the real suite: with a warm cache, that same edit fails 235
tests, and the audit's `^`→`&` mutation in `test_bitwise.blz` is still caught
with `expected 165, got 10`. A ccache compile takes no precompiled header.

**The precompiled runtime header** ([tools/pch.sh](../../tools/pch.sh)) is on
by default for every native compile of emitted C — `blz run`, `blz test` and
the suite — under gcc and clang alike, and needs no flag. The compiler would
otherwise parse `lib/preamble.h` and the ~190 libc headers it includes, 1.3 MB,
for every program: that parse is about a third of `blz run`'s C compile (gcc
-O0 with run's flags: `println(1)` 115 → 78 ms, rosetta 010 161 → 125 ms; clang
131 → 85 ms; minima of 30 runs). What is precompiled is the unit's PREFIX — its
lines through `#include <preamble.h>`, so the banner and any macro defined
before the runtime (`--trace`) — and the compile names it with `-include`. The
unit's own `#include <preamble.h>` then finds a three-line stub in the cache
directory, empty once the header's include guard is defined, so it never reopens
the 368 KB header just to skip it (gcc paid ~6 ms for that skip on `println(1)`);
when gcc refuses a `.gch`, the stub passes the include on to the real header. The `.gch`
lives in `build/pch/<key>/`, one per compiler, set of flags that change what
the header means (`--release` is another) and prefix (`--trace` is another), and
is used only while every file the compiler read to build it — the runtime's
headers, libc's, the compiler's driver and gcc's `cc1` — has the inode,
size, modification time and change time it had then; otherwise it is rebuilt (~0.35 s), and a compile
that cannot have one reads the header as before. A compile that fails behind it is
done again from the text, and that one is reported: a runtime header edited while a
program compiles stops clang, and is no error of the program's. Each build of an entry first
deletes every entry an input of which no longer exists (a test's temporary
compiler wrapper, a compiler version an update removed): such an entry can never
be valid again, and each is ~17 MB. A bare `.gch` is reused
without re-reading the header — a `#error` planted in `preamble.h` compiled
CLEAN through one — and that is the case the check exists for. An OLDER
timestamp is a change too: a package manager installs a new libc or compiler
with the timestamps it was built with, and clang, which checks the same, stops
with an error on a precompiled header that fails it. A header rewritten to different
content of the same size with its timestamp restored is seen by its change time, which
a program cannot set back. The entry is
built under the `-W` flags the caller names: the front end judges the header only
where it reads it, so a comparison of two signs inside the runtime, an error of
every unit under `-Werror=sign-compare`, would pass in silence behind a header
precompiled without it. A header that breaks one has no entry, and each unit
fails as text does. (`blz run` and `blz test` name none.) Three phases of `check`
read one too, made in their own scratch and gone with it (`shipped .blz`, the
shadow probe, the pointer-tag grid), and so does clang's half of the lifetime
model's AddressSanitizer builds (`tools/pch.py`); there gcc reads the text, since
it writes other code for one runtime function when the header is precompiled.
**A gate reads the header precompiled only under a compiler that was measured to give
the same objects**: `tools/pch_same.py` starts those gates as the check does, compiles
every unit they ask for both ways and compares status, messages and object, byte for
byte. `tools/pch_same.tsv` holds a row per gate, compiler and version (gcc by its
release, clang by its major version). A check whose compilers have no row fails: in
`lint-stdlib --text` before anything is built, and at its end on what its phases really
asked. `tools/pch_same.py --record` measures (about 35 minutes with six at once); for
the merge train's image, `--keep DIR` here and `--units DIR` there.
[test/api_test_pch.sh](../../test/api_test_pch.sh) proves it used, never
used stale (newer or older), rebuilt, keyed by compiler, flags and prefix, and
never in place of a warning the header breaks, under every compiler installed.

**The emission record** ([tools/emission_record.sh](../../tools/emission_record.sh))
holds the compiler to what it emits, in numbers that move only when the emission
does. Every program pays its C compile on each turn of an agent's edit loop, and
that cost used to grow with std/ for programs that called none of what was added
(#391): `println(1)`'s C went from 87 KB to 137 KB in one series, and no diff
showed it. Wall time cannot gate this on a shared machine; these numbers can.
`tools/emission_record.tsv` has one row per program of the corpus —
`fn main() println(1) end`, every directory under `rosetta/` (globbed), and the
issue's 5 000-function generator — with three columns:

| column | what it counts |
|---|---|
| `c_bytes` | the C `blz run` compiles, with the checkout's and the program's own paths written relative and every source position (a `#line` number, a `.blz:<line>` in a message) counted at one width, so code that only moves within a std/ file is not counted as growth |
| `bodies` | the function definitions in that C: those gcc reports (`-aux-info`) whose origin is the unit itself or a file its `#line` directives name |
| `text_bytes` | the `.text*` sections of its object, gcc `-c` with `blz run`'s flags (`$BLZ_CSEM $BLZ_CSIZE -O0 $BLZ_CCHAIN`) |

```bash
tools/emission_record.sh              # print the record the tree produces (~7 s, parallel)
tools/emission_record.sh --check      # fail when it differs from tools/emission_record.tsv
tools/emission_record.sh --update     # rewrite tools/emission_record.tsv
tools/emission_record.sh --self-test  # the non-vacuity proof below
```

Any difference fails `check`, a saving as much as a growth, and so does a program
added to the corpus. It is accepted on purpose: run `--update` and commit the
file in the same commit as the change, saying in the body why the programs grew.
An entry is compiled, never run, in a scratch copy of its directory, so every
entry compiles standalone and none is left out: `503_http_ws_json` opens its
sockets only when it runs, and a project entry (`030_package_dependencies`) is
installed first from a scratch registry of its own `packages/`, exactly as
`blz rosetta` builds it ([tools/rosetta_project.sh](../../tools/rosetta_project.sh)).
An entry that cannot be measured is a `FAILED` row: it fails the check and
`--update` refuses to write it. `c_bytes` and `bodies` are the Blitz compiler's
alone and are compared on every machine. `text_bytes` is also gcc's, so the
record names the gcc it was measured with, and that column is compared only
under that gcc; under another, the check says so on every run and still compares
the other two columns.

The self-test (run first) builds a copy of `std/` and `lib/` and a program that
calls one probe function of `std/io.blz`. One more std function that nothing
calls must leave the program's row unchanged in every column: an unreachable
function costs a program nothing, not even a prototype or a `#line` directive.
The probe calling one more function must change `c_bytes`, `bodies` (+1) and
`text_bytes`. It then runs the verdict on records built from those rows: equal
passes, a changed row fails under the record's gcc and under another, and a
changed `text_bytes` alone fails only under the record's gcc.

Implementation: [blitz.sh](../../blitz.sh), the `IS_CHECK` block.

---

### What shows each sentence of the documents — `tools/claims.sh`

**After you change a document that has tags, or anything that shows one of its
sentences, run `tools/claims.sh check` first, by itself**: it takes about a second once
built (1.7 s and 490 MB where all four large sidecars changed), and each finding says the line, the rule and what to write or type.

```bash
tools/claims.sh check                        # every rule; exit 1 on a finding, 2 where it cannot judge or has no answer
tools/claims.sh why <id>                     # the sentence, its evidence, the kind, what runs it
tools/claims.sh why <id> --changed           # of the places whose content changed, the changed lines alone
tools/claims.sh of <file>:<line>             # the sentences that rest on this place
tools/claims.sh bare <path>                  # what has nothing behind it, and how much of each kind
tools/claims.sh accept <id> [--cases "<why>"]  # the sentence was read against its evidence: write claims.lock
tools/claims.sh sync <document>              # write the entries of its sidecar: no tag, no accept
tools/claims.sh --self-test                  # the tool's own tests
```

`why`, `of`, `bare` and `check` take `--json`. The tool is written in Blitz on `std/`
alone (`tools/claims/`) and knows nothing about Blitz: what is Blitz's is in
`claims.toml`. It shows that evidence exists, is current and is run; that the evidence
shows the sentence is a reviewer's judgement.

**A sentence** ends with a hidden tag that covers it and nothing before the tag before it:

| Tag | For |
|---|---|
| `<!-- CLAIM(a-name) -->` | a sentence that something shows; a table row takes one, in its last cell, `CLAIM(a, b)` |
| `<!-- CLAIM(a-name) ref=https://… -->` | the evidence is outside the repository |
| `<!-- OPINION -->`, `<!-- INTENT -->` | one sentence that nothing decides |
| `<!-- INTENT(a-name) ref=https://… ref=… -->` | a plan and where it is followed; the id is optional, `why` and `bare` answer it as not a fact yet, and it takes no `accept` |
| `<!-- NONE -->` | what claims nothing; it alone may cover several sentences of its block |
| `<!-- UNVERIFIED -->` | what nobody has read against the code yet: a sentence, a section or a document (below) |

A heading and a table's header take no tag, and what they say is not checked.

**`<!-- UNVERIFIED -->`** at the end of one sentence covers that sentence; alone on its line
right under a heading, that section with its subsections; alone at the head of a document
(before its first section: a title of level 1 that is the first heading opens none), the
document. It covers only what has no tag of its own, so a document is read part by part;
it has no id, no `accept` and no line in the lock. A document that has it at its head says so
to who reads it, with this line under the title: `> This page has not been checked against the
code yet.` The line takes no tag and is the first thing under the title and the tag; the tag
without it and the line without the tag are `unverified-line`.

**It only goes down** (`unverified-grew`), and it is judged by the words of each sentence
against the merge base with `base`, over all its pages. A sentence was *read* there if it had a
tag other than `UNVERIFIED`, or stood with no tag outside every cover; it was *unverified* there
under the tag, and on a page that the base's list `claims.untagged` still names.
A sentence is what a reader reads as one: where tags cut it, it is known whole and by each
piece, and it was read if a piece was. A block of code that a sidecar tags is such a text too.
It is known by what a reader sees of it, so a link's address, an HTML tag, a mark of emphasis
and the punctuation at a word's edge change nothing, while an operator and code do.

- `UNVERIFIED` never stands over a sentence that was read, on whatever page and however
  covered. A text that was both (the same words on two pages) is covered on a page no more
  times than it was there.
- A page takes the tag at its head only where it had it at its head, or where nothing on it was
  read.
- On a page that had no `UNVERIFIED` (a rename, as git sees it, is the same page), every sentence
  under the tag was unverified somewhere: so a guide is split by moving its words, and they are
  changed in a change of their own. On a page that had it, new words are free under its covers.

Headings decide nothing in this, so a heading is renamed or moved freely. A tag with no unread
sentence left under it is `unverified-empty`.

`bare <path>` answers, for each document under it and in total, the sentences shown, those
unverified (with the documents and sections that carry the tag), and `INTENT` and `OPINION`
apart: those two ask for nothing either, so their number is one to watch.

**Every Markdown file** that git tracks (`.md`, `.markdown` and the rest, in any letter
case) is under `documents` in `claims.toml`, or under a `[[leftout]]` with its `glob` and
`why` it is left out: anything else is `uncovered`. A `[[leftout]]` that covers nothing is `leftout-stale`,
and a `CLAIM` in a file that one takes out is `claim-left-out` (`skip` reads nothing, and
says nothing). A working document, which says how the project is worked on and not what
Blitz does, is left out so and takes no tag.

**A sidecar** holds a document's tags beside it, in `<document>.claims`: after a first line
that says what it is, one line for each sentence in the document's order, the tag as it
would stand there and the sentence; a fenced block of code has a line too, named by a hash
of what it holds. A document that an agent loads to write Blitz (CARD.md,
IDIOMS.md, SYNTAX.md, STDLIB.md, CLI.md) has a sidecar; one that is read to know about
Blitz carries its tags. A document has one form: with a sidecar, a tag in it is
`both-forms`. The tag of a head stands on a line of its own in the sidecar, that of a section
as `<!-- UNVERIFIED --> ## Outer / ### The heading` (the headings above it, the title left out;
` [2]` for the second of two that read alike; the title itself is the head), and the visible line in the document; a sentence that
one of them covers needs no entry. A sentence that changed, is new, is gone or is out of order is
`sidecar-changed`, `-new`, `-gone` or `-moved`, and a sidecar without its document is
`sidecar-orphan`.

**What shows it** is a comment in the file's own language, above the place:
`// EVIDENCE(a-name): what it shows`, or `PROOF(a-name): …` where there is no other
case. An `EVIDENCE` is its tag's line, and words below it are `evidence-wrapped`; a `PROOF` goes on to the end of the comment, with
what it assumes. A tag counts where only a comment's mark stands before it; in Markdown, only
`<!--` outside code blocks. The kind comes from the place (`claims.toml`), never from
the author. A `PROOF` is refused under `tested`, `gated` and `measured`, and is tied by
a hash to what the marker pins.

**What a marker pins**, blank and comment lines under it passed over: in a `.blz` or C file
(`.c`, `.h`), the declaration below it; in any other language, the lines to the end of the
paragraph, or the whole function where a function's head comes next (`def`, `class`,
`function`, `fn`, `func` or a shell's `name()`, past its decorators); in Markdown, the section
below the next heading. A paragraph ends at a blank line, unless the next line with code is
deeper than the paragraph's first, or as deep and closes it or goes on with it (`else`, `fi`,
`done`, `}`, `except` and their like).

A marker with nothing under it, and a pin in which nothing is decided or run, is
`evidence-empty`: the second is one of only blank lines, comments, closing words, a shell
function's head, assignments of a constant, and `set`, `local`, `echo`, `printf` or `print(`
with no `|`, `;`, `&`, `$(` or backtick outside quotes.
`ref=` takes an `https://` or `http://` address.

`claims.lock` holds what was accepted, and `check` fails on any difference until
`accept <id>`:

| Accepted | What a change of it is |
|---|---|
| the sentence and its `ref=` | `changed` |
| each `EVIDENCE`: its path, the kind of its place, what it says, the head of what it pins; and, for any kind but `source`, the content too, the whole file where the file is not `.blz` | `evidence-changed`, or `evidence-gone` |
| each `PROOF`: its path, what it says and assumes, what it pins, whole | `proof-changed`, or `evidence-gone` |

Comments and blank lines are no part of what is locked, and the width of an indentation
is none either; a dedent is. So a change to what is locked is
told, and a change to a test file asks for one `accept` of each claim it shows. A test that
is emptied, skipped, reversed or moved is told where the change is inside what is locked
(Limits, below).

A sentence with "every", "all", "any", "never", "always", "cannot", "can't", "only" or
"no" and no `PROOF` also takes `--cases "<why the cases are enough>"`, again each time
the sentence or its evidence has changed. The reason takes no `#<number>`.

**To read a claim again**, `why <id> --changed` prints the sentence, with what it said at the
merge base with `base` (`--base <ref>`) and a `ref=` that came or went, and, for each place
whose locked content differs from the one there, the changed lines of its file (a renamed file
against its old self), each hunk said to be inside the pin or outside it, and nothing of what
stayed the same. It says what is so of each: accepted as it is now though it differs from the
base, changed since it was accepted, or a content at the base that isn't the one accepted, and
then the place is read whole. It gives no verdict and accepts nothing.

**A conflict in `claims.lock`** (`lock-broken`): delete the marker lines, keep the lines
of both sides, and run `check`. A second line of one entry is named with both line
numbers, and `accept` of that claim writes it anew.

**Limits.** Text written into a part that is `UNVERIFIED` is covered with it: the tool holds
where the tag stands, not that the part holds no new words. A read sentence whose words change
and that loses its tag under a cover in the same edit is seen in the diff only. Across two
changes a moved sentence does open its page: the second finds a page that had the tag, and new
words are free under its covers, a new section's too. Two list items that are made one
paragraph are one sentence that no page held. Some marks that a reader doesn't see still change a sentence's words
(emphasis inside a word, the spacing of a table's row, an entity, an escape, a line break, the
capital of an accented letter). The visible line is not held under a title written with `===`, or
under a badge. A block of code that moves from a page with tags in its text to a new page with a
sidecar is told as never read. A sentence that a tag cuts, read in one part only, is refused
when it is cut anew, and so is a wholly unread sentence with the same words on that page: tag it
whole. In a script, the whole file is
locked, not the pin: measured on the history of the lock (237 commits), the pin alone would have
asked for 308 accepts where this asks for 445, and of 26 planted faults it lost 21 (a helper made
to answer yes, an `exit 0` above the pin); the best computed context lost two and saved 6.
`OPINION`, `INTENT` and `NONE` have no id and so no hash: a sentence changed
under one of them is seen in the diff and not by the tool. Whether a sentence so tagged states
a fact, and whether a `--cases` reason is true, the tool does not judge: a reviewer does. In a place of kind `source`,
what changes in a pin below its head is not told. In a `.blz` test, only the
`test` block is read, so a change to what it calls is not told; nor is a change to a file
that a test of another language calls. A declaration or a function is read by its
indentation: one whose head is split over lines at the same indent is read up to the split,
and a blank line ends a paragraph in a block that is not indented. A C function is pinned
only up to an `#ifdef` or a label in column 0. In a `.blz` test file, what stands outside the
pin and decides the result (a header comment such as `EXPECT-DIAGNOSTIC`) is not locked,
and a marker above an `import` pins that line alone. In a tested script, a changed line of a
here-document or a text that begins with `# `, `* ` or `//` is not told. A checkout with
`core.autocrlf=true` gets `lock-broken`. `evidence-empty` reads a line at a time and does
not know whether a line shows the sentence: `true`, `:`, `exit 0`, `return 0`, a
here-document of fixed text, an array over several lines, an `import` and an empty test
pass, and `print(run())`, `ok = got == want`, `echo <(run)` or a limit that is itself the
fact (`MEMORY_MAX=4G`) are reported. A tag inside a
shell here-document is read as a comment. A code span that goes over two lines is not seen
as one. `e.g. X` is read as the end of a sentence. `run` is what `claims.toml` says: the
tool does not look at CI. A `base` that names the branch under review shows nothing
grown; the gate passes its own with `--base`. A `PROOF` above a place of kind `source`
takes away the need for `--cases`: that it covers every case is the reviewer's judgement,
and it still asks for an `accept`.

### `lint-docs` — Deterministic doc audit

```bash
blz lint-docs
```

Grep-only audit that scans `docs/` and `CLAUDE.md` for three classes of
stale references. Each match is reported with filename + line number. The
exact patterns live in [blitz.sh:38-75](../../blitz.sh); check the script for
the current rules rather than relying on a second copy here. Summary:

1. Stale Python module references (for components that have since moved to
   native `.blz`), with an explicit carve-out for lines that also say
   "frozen" / "bootstrap" / "legacy" / "DO NOT" / "replaces".
2. Windows-style absolute paths that slipped into docs.
3. A hard-coded deny-list of filenames that were deleted from the repo.

Exits nonzero if anything is found, so it composes cleanly in `check` and CI.

The tools it runs (`tools/lint_*.sh` and the self-tests beside them) read the tree and write
only their own scratch, so they run at once, as many as memory holds, and are printed in the
order `blitz.sh` starts them; one that fails, or that never ends by itself, fails the lint.

Implementation: [blitz.sh:38-75](../../blitz.sh).

---

### `rosetta` — the corpus gate

```bash
blz rosetta                          # every entry + the completeness lint
blz rosetta 500_expression_evaluator # just the named entries
blz rosetta --regen 001_match_arm    # rewrite an entry's cert.json after reviewing the change
blz rosetta --self-test              # damage a copy of the corpus and watch each check fail
```

Runs [`rosetta/`](../../rosetta/README.md): each entry is compiled, linked with
the build's C flags, run with its own directory as the working directory, and
its stdout diffed against `expected.txt`; its `task.md` `## Output` block must be
that same text; its `cert.json` (decl index and hashes from `graph dump`, the
V/L/C verdicts and effects from `api` full mode, and the `doc` projection, all
narrowed to the entry's own declarations) must match what the compiler issues
now; and every `rejects/*_bad.blz` must be refused by a Blitz diagnostic with its
`EXPECT-DIAGNOSTIC` code at its `❌` line. A full run then checks completeness
against `CLAUDE.md`: every canonical-idiom heading is claimed by an entry, and
every diagnostic code those sections name is exercised. Like `check`, it
exports `BLITZ_VERIFY_STRICT=1`: an entry whose composition stops at
`--verify-limit` fails, and a counterexample can demonstrate `V004-PARTIAL`.
`check` runs the self-test and the full corpus. Implementation: [`tools/rosetta.sh`](../../tools/rosetta.sh).

---

### `regen` — every generated file, rewritten by its generator

```bash
git merge origin/master   # a conflict in a generated file is left for regen
blz regen                 # resolve those, then rewrite every generated file
```

The generated files — each written by a script and held to its source by `check` — are one
list, [`tools/generated.tsv`](../../tools/generated.tsv), with the command that writes each.
`regen` first resolves the registered files an unfinished merge left unmerged (a declared
budget, `tools/work_budget.txt`, as ours × theirs / base, and its profile per function; the frozen `[baseline]` of
`std/surface.txt` three ways; the unkept scan's table, `tools/unkept_scan.tsv`, row by row from
the side whose free each row is), then builds a compiler from the tree into `build/regen/`
(converged on its own C; `BLITZC`/`BLITZ_REGEN_C` name one to skip the build) and runs every
registered generator with it. It never rewrites `tools/work_budget.txt`: lower or raise the
budget on purpose with `tools/work_budget.sh --update`. A file a merge left unmerged that no
generator writes is named, and left to you. `docs/ai/ROADMAP.md` is resolved there too: its
open-debt entries merge by slug, so a debt one side closed stays closed (kind `debts`). The
merge train applies the same list to the files both sides of a merge changed, and holds each
pull request to the regenerated files on its own tree ([09_github.md](skills/09_github.md),
"Generated files").
Implementation: [`tools/regen.sh`](../../tools/regen.sh).

---

### The lifetime checker's scoreboard (`tools/l015_scoreboard.py`)

```bash
tools/l015_scoreboard.py                                  # this checkout's build/blitzc
tools/l015_scoreboard.py --set <usability set dir> \
    --config V0:build/blitzc \
    --config OLD:<blitzc>:c=<its C>,src=<its tree>
tools/l015_scoreboard.py --only grid,carry --json out.json   # some rows, and every row in full
tools/l015_scoreboard.py --only set --set <usability set dir> \
    --config master:<its tree>/build/blitzc:src=<its tree> \
    --config this:build/blitzc                             # what a change does to the programs people wrote
```

One table, one column per `--config`, of the two yardsticks the lifetime checker is
measured on (#902) — never one without the other:

- **soundness**, accepted use-after-frees (target 0): the grid's derived-unsafe cells that
  compile (`tools/l015_grid.py`); the carry and alias fuzzers; the `accepts` programs of
  the soundness manifest (`tools/l015_soundness.known`), each built ablated under ASan to
  confirm it reads freed memory; and the usability set's `read_freed` programs;
- **usability**, the usability set's `kept` programs the compiler rejects, each (program,
  code) split by the class the set's `classifications.tsv` gives it — a latent true
  positive, one step honest, one step a tax, more than one step. A rejection with no class
  prints as UNCLASSIFIED and the command exits 1, so a new rejection is read before it is
  counted. A program refused with the lifetime family off too is behind the language and is
  no rejection: the command names it and exits 1;
- **changed**, with two configs or more: each program of the usability set that one accepts and
  the first refuses, or the other way about, with the codes and the first message, and how many
  each accepts. A pull request that accepts or refuses more says this of itself;
- **synthetic**, the grid's safe cells rejected (reported, not a target): expected by a
  rule (`tools/l015_scoreboard.rules`), listed in `tools/l015_grid.known` for an open
  issue, or unexplained;
- **cost**, the self-compile of a source tree with the compiler rebuilt from its C: wall,
  peak RSS and minor faults of the whole compile and of the lifetime model alone (between
  the entry and exit of `LcTold_judge`), measured as `.github/scripts/bench.py`
  measures (fork, `wait4`, THP off; best of `--runs`), and the pass's share of the calls,
  counted as `tools/work_budget.sh` counts them, each function given to the file its
  `#line` names;
- **size**, the lines of `src/lifetime_checker.blz`, `src/lc*.blz`, `src/vir*.blz` and
  `src/arena_hint.blz`;

A config is `NAME:BLITZC[:K=V,...]`: an upper-case key is an environment switch the
compiler reads, a lower-case one an option — `c=` the C the binary was linked from
(default: `output.c` beside it; without it the cost rows say so) and `src=` its source
tree, whose `std/` the set is compiled with and which the cost rows compile (default: this
checkout). The grid and the fuzzers take the binary
from `BLITZ_L015_COMPILER`, which the scoreboard sets for them. **A row never prints a
number it did not measure**: an absent instrument — the usability set without `--set`, the
cost without the C, a tool this checkout does not have — prints why in words. The usability set itself is measurement material and lives in the
research repository (AGENT_WORKFLOW §2.5): its `manifest.jsonl`, `programs/` and
`classifications.tsv`.

It is a tool, not a `check` phase. One config costs about two minutes with the cost rows
(the grid about 30 s, the fuzzers about 15 s, three self-compiles and the two rebuilds of
the compiler's C most of the rest), plus about a second per program of the usability set.

---

### Does a change of the lifetime model keep its rules? (`tools/lc_attack.py`)

```bash
tools/lc_attack.py                                  # 200 programs of each family, seed 1
tools/lc_attack.py extern tasks --seed 20 --n 600   # two families, other programs, more of them
tools/lc_attack.py --split test/a.blz b.blz         # these programs, cut into two or three files
tools/lc_attack.py --faults                         # each rule left out against its program
tools/lc_attack.py --find keeps --seed 3 extern     # a program that needs a rule
tools/lc_attack.py --show x1024                     # a program, by the name a message gives it
```

A convergence round (below) says how many programs drawn at random the model gets wrong. This asks about one rule of
the model at a time, with the programs that a model without it would accept. Ten families (`tools/lc_attack_gen.py`):
`flags` (a flag says whether an arena was freed), `sometimes` (a free that happens on some paths only), `stale` (one
argument of one function of `std/`, or of one form of the language, is stale), `extern` (C that does all that its marks
let it do, `tools/lc_model_c/attack.h`), `tasks` (every type a `Channel` or a `spawn` may carry, a task running at every
free), `types` (struct types that lead to each other, and stores by paths through them), `member` (one member of an object
that a callee made in up to three arenas), `joins` (a callee that makes something only where two arguments are one object), `owners` (the cleanup of an owner runs those of
all that it holds) and `files` (a program has the same verdict in one file and in three).

A program that the model accepts is built with the lifetime family ablated and run, by the rule of
`tools/asan_truth.py`; one that reads freed memory is a hole, and the tool exits 1 and names it. `blz check` runs a small
draw. **Run it by hand, with a seed of your own, on a change of `src/lc_model.blz`, `src/lcm_split.blz` or the marks of an
`@extern`.** A rule the model gets needs a fault too: a value of `BLITZ_LC_MODEL_SELFTEST` that leaves it out
(`Lcm_fault`), and a row in `FAULTS`, which `--find` fills. The header says which rules no program was found for.

`blz check` draws these families under one fixed seed. A weekly job (`.github/workflows/lc-attack-weekly.yml`) draws 400 of
each under a seed that no run had, the year and the week, and opens an issue with what it finds.

---

### Is the lifetime model converging? (`tools/lc_model_convergence.py`)

```bash
tools/lc_model_convergence.py --out <dir>                              # this checkout's build/blitzc
tools/lc_model_convergence.py --out <dir> --tree old=<dir> --tree new=<dir>   # the same programs for each
tools/lc_model_convergence.py --out <dir> --tree old=<dir> --tree new=<dir> --base old --unsafe 10000   # a round of fixes
tools/lc_model_convergence.py --out <dir> --only fresh --n 0,20000,0 --shrink 0   # one family, more of it
tools/lc_model_convergence.py --out <dir> --only fresh --n 2000,0,0 --force carrier=pair_field --force form=two:1   # scenarios that hold a value, and a way of writing one
tools/lc_model_convergence.py --out <dir> --tree old=<dir> --tree new=<dir> --base old --rejudge   # a run on disk, its disagreements settled again
```

The share of UNSAFE programs the lifetime model (`BLITZ_LC_MODEL=1`) accepts, and the
shipped checker beside it (what a compile without the variable says: a walk of its own until #902, the model and the local rules since), over programs drawn at random by
[`tools/lc_convergence_gen.py`](../../tools/lc_convergence_gen.py). A list of known holes
says which are closed; this says whether new ones are still being met. Each program is run
(built with the lifetime family ablated, by `tools/asan_truth.py`: gcc and clang, both required, under AddressSanitizer; every input that
changes its path), so its truth is an execution's and no expected verdict is written down.

- **Two sets.** `yardstick` is one fixed seed, so two compilers are compared on the same
  programs, named by a hash of their text: a generator that changed prints that its numbers
  compare with no earlier run's. `fresh` is a new seed every run (`--seed` repeats one, and
  refuses the yardstick's): a model fitted to the yardstick shows as a gap between the two.
- **A hole's shape, asked for.** `--force AXIS=VALUE` holds every fresh scenario to that axis
  value, and `--force form=WHAT:I` to that way of writing WHAT, as a row's tags say it (`form=two:1`:
  a value of two arenas written in place, not returned by a function; `form=offset:I`: the second
  arena of a pair reached from a pointer to the first, as `pp + 1`, `1 + pp`, `&raw(pp[1])`, a
  stepped local, a callee's `p + 1`, a callee that resets `p + 1`, `pp - 1` from the second, `pp + 2`
  over one of three, or `pp + 1` stored in a field and read back; `form=heap:1`: a heap owner of
  an arena that is a `resource`, closed when its arena is; `form=heap:2`: one that a callee made and left its arena in, where
  the name of the free may be of either arena, by a branch, a `Vec`'s element or a class of the heap; `form=helped:I`: what calls the
  type's own Show or Equal that frees the arena, as `X_toString(..)`, a derived Show, an f-string, and
  in a generic body `x.toString(..)`, an f-string, an `assertEq` that fails, or one that holds,
  or in a generic body a method of `x: T` at a struct and then at a pointer to it, or the other way
  round, the f-string of both, a method of a generic struct, or a field of `x: T` at a pointer;
  `form=dead:I`: the value taken from a copy of a Result that is not `ok`, a Pool's removed slot, a
  HashMap's, or a Result sent through a channel; `form=asked:I`: the made code that holds a call
  that frees, and runs it or does not, as an event the machine refuses or takes, a composition's
  guard that is false or true, an `ensure` where an Error leaves by a `return` or a `?` or an Ok
  does, a derived Equal whose first fields differ or do not, and an `assertEq` that holds or
  fails; `form=names:I`: an object that a callee is handed under two names, as the members of a holder
  by value, by pointer, one level down in another holder, of a generic one, as a Result's payload,
  or in the heap, as a part of an object and the whole, as two parameters after it held the value
  once, as a part and a pointer moved onto it, or onto what leads to it, and, under one name, what
  is four pointers down, or an object the callee makes and stores by one of two names, of a holder by
  value or by pointer or of two parameters, read by its own name for it or by the other; `form=turn:I`: the
  cleanup or task of a loop's turn on an arena of its own, or on the one the turn frees; `form=given:I`: a task
  handed the address of the place it reads, or the object the place is in; `form=element:I`: a Vec's
  element stored at a constant index, or at one known at run time alone and then copied out;
  `form=joins:I`: the arena ended in place of the one a task runs on, a copy of its handle in a local or
  in an object, the one a loop's next turn made in its place, alone or in a struct a call returns, or one of two that a
  branch or a callee picks from, where the other is one that a callee left in an object;
  `form=started:I`: the operand of a spawn that resets the arena the task is started on, its arena handed
  on by a call that resets it, or its last argument by one that resets it, or that starts a task there
  first; `form=slot:I`: a slot whose address C keeps, filled by C as it is handed the pointer, or stored
  over by the program and filled again by C from the pointer it kept, handed nothing, the slot's address
  and the pointer kept by two calls or by one; `form=spread:I`: a literal that spreads a holder of the
  value and leaves the value's field, which has a default, to it: alone, twice over, returned by a
  callee, inside another literal, stored whole in the heap, or as a union's payload; `form=words:I`: a pointer copied as the
  integers it is made of, through `&s.n + 1`: in a step, by a callee, as `raw(p[k])`, from one object to
  another, or in a loop that counts them; `form=uses:I`, `form=beside:I`, `form=moves:I`: a callee that
  ends an arena, itself or by a cleanup, then uses the one it reaches from a pointer to its
  neighbour, moved by a number it is handed: what it makes there, whether the caller's pointer is
  named or moved off the value, and how the callee moves it; `form=after:I`: that callee returns, ends the program, or puts back what was there;
  `form=unwritten:I`: how a member read before its first store comes to be where another object was: its arena
  reset here, past a callee that made it, as the second of two objects, by the allocation that may be refused, or in a
  loop's turn, and last, stored before it is read; `form=rewired:I`: what a cleanup that a callee's own free
  runs does to what the callee reads next: it stores one holder of the caller's in another, both locals or both in an
  arena, moves an object the callee made, registers a second cleanup on an arena freed later, or on the one being
  freed, or for a callee that only reads, takes a holder away, or stores a holder once the callee has put its object
  in it; `form=late:I`: the arena that a loop's
  turn frees, known one turn before through a local, two turns before, by a holder's member, or by one a callee sets;
  `form=within:I`: what the value is held in inside what `carry` says holds it while the free runs (a member, a
  member's address, that in a member, a union, a Result, an object a callee made); `form=taken:I`: whether it is taken out
  past the free or before it; `form=part:I`: the address of its own member, or of the one before it, moved by one;
  `form=container:I`: a Vec, a HashMap or a Deque; `form=group:I`: 2, 3, 5, 8, 13 or 16 functions that call each other in a
  ring around the free; `form=keeps:I`: how a callee keeps, in an object it registers on the arena each turn of a loop
  frees, what the turn before made there: with the free before the call or after it, on one path, once it has made the
  next one, handed back under a second name, on an arena of its own, or in a call on one path; `form=past:I`: what a callee
  stores the value in, which the function that freed it before that call gives back: a new object, one that a new holder
  leads to, one in a Result, or one that function made past the free; `form=between:I`: what a callee stores the value in
  between two frees of one arena, the second its own: an object made past the first, the same with its free on one path, a
  new one in a holder that the reader has, or the first, stored in past a free on a path not taken; `form=chain:I`: whether the
  second of two callees reads the value it is handed, or the object that the first stored it in; `form=told:I`: how the read
  of `order=apart` knows that the free did not run: by the free's own condition, by a flag stored past it, before it, past a
  branch between the two or in the one turn of a loop that frees, or by a number set to 0; `form=lies:I`: what the read past a free on one path is
  under: nothing, or a flag beside the free that says it did not run, as it was set again, by a callee or by a closure too, was never stored,
  is read the wrong way round, or is a number that is 0 by a wrap or by being taken from 1; `form=boxed:I`: where the callee that holds the value makes what it holds it in: in
  the arena it is handed, or in one of its own that it never frees, makes again, writes another over, has in an object, or
  stores the object out of; `form=std_calls:I`: which body
  of `std/` hands a key's `_hash` or `_equal` the address of the key in its frame, which that code keeps: a map's insert,
  `set`, `get`, `has`, `remove` or `ref`, its equality as the key looked for, a set's insert,
  `contains` or `remove`, or an insert whose key derives its hash over that one; and beside `word=`, below: `form=own:I`: the
  function's own store, that of a pointer handed back by a callee that keeps it too, or one by a callee it hands the value to;
  `form=plain:I`: the free with no word is the one that frees the value, or another; `form=on:I`: the word is on another
  arena's frees, or on those of an arena of the same name in the block around; `form=reader:I`: what a callee kept is read in
  the caller, or in the function past the free); the other axes are drawn as
  ever. It takes the fresh scenarios alone (`--only fresh --n N,0,0`), and refuses a value no axis
  has and values no program can hold together. A run that checks the generator reaches a known hole.
- **Sized by distinct programs.** `--unsafe N` draws fresh programs until N unsafe ones are
  distinct up to names and not in the yardstick (10,000 for a round of fixes, 100,000 once
  before the model replaces the checker), keeps counts and only the rows worth reading, and
  writes its state after each chunk: a run that was stopped goes on from its last whole chunk
  when the same command is given with the same `--out`, which one run at a time may have, on one machine. It
  refuses to under another compiler, `std/`, `lib/`, C compiler or version of the tool, and a
  run whose compiler changes under it stops. The shrinking is not saved: it starts again.
- **Four families.** `pairs` holds every pair of axis values, every three values of the axes
  that decide which arena a name stands for, and every three of what the value is, how it is made
  and how it is read (but not by what is the plain read with one step more); a value that known holes are made
  of is in up to three rows with each other value, or two (or one) where the next was measured to add next to nothing. Each of those rows is plain but for what it is about. Every pair
  is also in a row that is written to read nothing freed, where one can hold it: such a row holds many
  pairs at once, since what it asks is only whether a safe program is refused. Each way of writing a part of a
  row (a form) stands beside every axis value of the rows that write that part, once, but for nine parts whose ways were measured to get one answer: those stand there together, and so do those of `told` and `lies`, for want of room under the cap. It doesn't stand in every such row: a
  hole that needs one form and two axis values that are not plain is met by chance, in the drawn
  families. The self-test asks all of this, and that the census is under 50,000 programs. The axes: what
  the memory is and how it is made, where its pointer is kept, whose arena it is and how it
  is named, what frees it, what runs between (a call, a closure, one `std` calls, another
  cleanup of the same reset), who reads it and what becomes of the arenas afterwards. It is a
  census that the headline share leaves out; `scenario`, `chain` and `soup` are drawn at
  random, and one soup in seventeen is expressions over the address of a struct literal (`?`, `??`, `|>`,
  operands whose order matters, receivers), which only gcc's scope check can call unsafe; one in ten is a
  group of two to sixteen functions that call each other, in a ring, a chain or a ladder; one in fourteen is a function
  that frees two arenas with the word `unkept` or without it, among random keeps, stores and reads. The pairs no program holds are printed with the reason, in two lists: the ones no
  program can hold, because the two values contradict each other or the compiler refuses them
  (the self-test asks it), and the ones that could be written and are **not written**. A hole
  that needs three values outside those two groups is met only by chance: the run prints what
  share of all triples the set of pairs holds.
- **Unsafe** is a run that read freed memory, used a destroyed arena, was stopped by the
  runtime's own `error text: … a compiler defect`, or read through a word that it found in memory nobody had
  stored in (`unwritten`: the program says of that word that it is not null, and then stops on it). What has no truth (does not build, does not
  end, stopped for another reason) is counted by its reason; past 1 program in 1,000 that does
  not build the run fails. A program does not build only when no `--tree` emits it: it is run
  as the first tree that emits it built it (the measured trees first, the `--base` last; the
  row's `tree`, and `stopped` for a tree that emits nothing). Trees whose C differs are each
  run, and runs that disagree on SAFE or UNSAFE are `trees_disagree`: taken as neither, and counted
  against every model's conditions whatever it says, as a program that does not build is. Every path is run: a program that names an input runs on both its
  values, and a task is joined or waits at a gate the free opens.
- **The word's** is a third truth, of programs that write `unkept(...)`, as the compiler's own source does and no
  other program may (`src/lc_model.blz`, "the word `unkept`"; the tool turns E_UNKEPT off). Such a program may read freed memory and be one the compiler must accept, since its author has answered for
  the read; its run alone doesn't say so. Its twin does: the same program, where what a callee makes and keeps in its caller's
  memory, in an arena whose every written free has the word, is made in an arena that nothing frees. A twin that runs clean
  says that keep was what failed. A twin that fails says that something else is read after its free, and the program is
  UNSAFE. `word=kept` draws what the word answers for. `own`, `one_plain` and `on_other` draw what it doesn't: the
  function's own store, return or read, an arena with one free written plain, another arena. So do `kind=arena` (a kept
  handle), `name_free=either` (a free through a pointer that may be either of two) and the places that are the function's own.
  The programs that are the word's have a column of their own and are in no share. The report says how many each model
  accepts. One it refuses is a loss to whoever writes it, and no hole. One it accepts with every free written plain is a hole.
  What a callee hands to C, which keeps it, is UNSAFE and not the word's: that is IDIOMS' sentence (the word is about memory
  the caller owns), and the twin gives no evidence of it.
- **A disagreement is settled by a measurement, never by the newer tree's word** (#1471, #1473).
  When only the `--base`'s C is UNSAFE and every measured tree's C runs the program clean, the
  program is SAFE by any of three measurements of each measured tree:
  - its C runs the program's **twin** UNSAFE by the same kind of report as the base's C gives
    the program (`freed` for `freed`), by gcc and by clang: the twin is the same row with its
    read moved past the free (`order=stale`, the same forms; `twin()` in the generator), so
    that C shows the freed read where a program has it;
  - its runtime **refuses** the operation the base's C read freed memory in, at the same line of
    the program: the base's ASan stack (read off the binary's line table by `addr2line`) names
    the `std/` function the program called and the program's line, and the measured tree,
    built with `--trace=concurrency`, writes a `refused` record (R002, above) for that operation
    at that line, and no record of that operation made there, by gcc and by clang, on the same
    input: every time the program asks the operation at that line, the measured runtime refuses
    it, since which of those the base's C read freed memory in is not known (a send made before a
    reset and refused after it, at one line, settles nothing). A clean exit is no refusal. A
    measured tree from before the record has none, so its disagreement stays;
  - its runtime **clears** the memory that the base's hands out as it was (#1702): the program, which looks at a member
    before its first store, says with the base's C that it holds an old word, before the report, and
    with each measured tree's C that it is null.

  Anything else stays `trees_disagree`, its reasons first: a measured tree's C is the unsafe one,
  there is no `--base`, the kind of the base's report is not known, a twin that does not build
  or that some measured tree's C runs otherwise (clean, no truth, or another kind), or no twin (a
  chain or soup program, one whose read already follows the free, or one whose row writes its
  twin as the program itself), and no refusal at the base's line. The report lists every
  disagreement, and each settled one with its twin, written to `<dir>/twins/`, or with its
  refusal. `--rejudge` does
  this again for a run already on disk, measured by the same `--tree`s and C compilers, whatever
  version of the tool measured it: every disagreement, settled or not, is settled again from what
  its trees measured. It draws nothing and runs only those programs and their twins, leaves the
  rows as they are, and writes `summary.rejudged.json`.
- **An answer** is one verdict from a compiler that then ended by accepting or with a
  diagnostic. A crash, a timeout, no verdict or two that differ is `no answer`: a column of its
  own, never a `not judged`, and in no share.
- **What the swap would newly refuse.** For each compiler, by family, how many safe programs its
  shipped checker accepts and its model does not (rejected, not judged or no answer), counted
  over every program with a truth, and `shipped only` in `summary.json`. Each is a row kept. It
  is a report and no condition. A run measured before it was counted says so, and prints no
  number.
- **What is no longer judged.** With `--base`, for each other compiler, by family, how many unsafe
  programs the base's model rejects and its own does not judge (`no longer judged` in
  `summary.json`). Such a program is accepted by neither, so no condition above moves by it. Each
  is a row kept, and it is a report and no condition.
- **Causes** ([`tools/lc_convergence_shrink.py`](../../tools/lc_convergence_shrink.py)). Up to
  `--shrink` accepted unsafe programs per compiler are shrunk, keeping them accepted and
  unsafe by the same kind of report, and grouped by the features left; `causes/` holds the
  smallest of each group. A group is a guess at a cause: read the program.
- **The conditions.** The last lines say, for each compiler, whether it meets what the model
  was asked before it replaced the walk that judged L015 (issue #902), MET or NOT MET with its number:
  10,000 and 100,000 distinct unsafe programs of a fresh seed, given or drawn, and none
  accepted in the whole run, the yardstick included; none accepted of `pairs`, when its
  programs are the pinned ones; and no fewer safe programs accepted than the compiler `--base`
  names. An unsafe program with no answer, a program that does not build, or one whose run gave
  no truth that the model accepts or gives no answer on makes its condition NOT MET, and so does
  a safe one that either compiler gives no answer on. So does one of the word's with no answer, or accepted with every free
  written plain. How many the model does not judge stands
  on the same line.

**Not covered**, so a share says nothing of them: `compose` and machines but where one holds a call
that frees, files and their handles, recovery from out of memory, `net`, `http`, `ws`,
`json`, hash sets, string views (`s.view`, `String.placed`), what a contract reads (`old`),
`displace`, a match arm's guard and an `A | B` pattern, `while const`, `?.`, `continue`, an `allocs`
callee, what takes an element out of a `Vec` or moves it (`pop`, `swap`, `removeAt`, `insertAt`,
`truncate`), a string call that may hand its source back (`trim`, `replace`), two tasks at once that
touch one arena, and packages of more than one file.

A round of three compilers (46,203 programs, 10,000 fresh unsafe ones, 180 shrunk) took 53
minutes with three processes. The yardstick is 54,482 programs, 49,982 of them the pairs; 50,382 of one
compiler took an hour and three quarters with two processes, on a twelve-core machine that other jobs had filled.

A low share is not a proof: a program refused for one feature hides a hole in another, which
is why the share of SAFE programs refused is printed beside it. It is a measurement and not a
gate. `blz check` runs only its `--self-test`.

---

## `graph dump` / `graph patch` — agent patch protocol
Design lock + rationale: R19.
Text is the source of truth — `dump` is a derived view, `patch` splices text
(untouched decls stay byte-identical, CRLF files stay CRLF).

```bash
blz graph dump <file.blz>
blz graph patch <file.blz> --op "<opspec>" [--op ...] \
    [--expect-file-hash H16] [--dry-run] [--with-index] [--verify-limit=N] [--strict-docs] [--partial]
```

**Opspec grammar** (one per `--op`; single quotes group spaces in ids, `\'`/`\\` escape inside quotes):

```
replace <id> expect=<h16> payload=<path>
insert  after=<id>|append payload=<path>
delete  <id> expect=<h16>
```

- **Node ids** are semantic paths `<kind>:<name>` — `fn:factorial`, `struct:Config`,
  `machine:TrafficLight`, `test:addition works`, `import:std/math.blz`,
  `allow:fs,net`, `trace:machines:Light`, `const:MAX_LINE`. Generic decls use the inner name
  (`fn:Pair_sum`); a `@derive(...)` struct's span starts at the `@derive` line.
  Every top-level node of the file gets an id: one the index has no kind for
  — a module-scoped `mut`, or a form the id-kind table lacks — fails the dump
  with `G013` rather than being left out of it.
- **A function's parameter marks** are in its decl's `marks` array, one per
  annotation and parameter, read off the parameters the parser marked:
  `"marks":["@path(path)","@writes(path)"]` (also `@host(p)`, `@release(p)`, and what a binding states of its C: `@keeps(p)`, `@frees(none)`, `@from(none)`).
  A decl with none has no `marks` key. `dump` reads the source as written; a
  private function's inferred marks are in `graph query … decl`, which typechecks.
- **`expect=` is REQUIRED on replace/delete** — the h16 comes from `dump`
  (SHA-1/16 of the decl's CR-stripped span, so it's EOL-independent).
- **Multiple `--op` flags form ONE transaction**: all preconditions, one splice,
  one verification pass, one atomic write — or nothing. This is how
  "replace a fn + insert the helper it calls" lands when neither verifies alone.
- **The gate**: parse → typecheck → V001-V004 → L001-L013 → contracts
  (`has_error` only — C001/C002 proof notices never block) → codegen probe →
  **GCC `-fsyntax-only` backstop**. Failure emits the SAME structured error JSON
  as api mode (with `fix` objects) and leaves the file untouched.
- **Per-op attribution**: every gate error carries an `"op"` key — the index of
  the `--op` whose payload caused it (`-1` = no single op explains it). Blitz
  diagnostics are attributed by candidate line span; the GCC backstop by the
  decl name in gcc's `In function '…'` output. A multi-agent orchestrator routes
  each failure to the responsible worker without parsing line math.
- **`--partial` — fleet mode**: instead of all-or-nothing, commit the **maximal
  verifying subset**. On a combined-gate failure each op is verified ALONE
  (solo failure = that op's own defect → `rejected` with its errors), then the
  solo-passers accumulate greedily in op order (an op that only breaks the
  build in combination — e.g. two agents adding the same helper — is
  `skipped_conflict`, earlier op wins). Preconditions (G001/G002/G005/G006/G007,
  malformed opspecs, `--strict-docs` G010) also reject per-op instead of
  aborting. Response adds `"partial": true` + an `"ops"` verdict array; exit 0
  iff ≥1 op applied. Cost: the green fast path is identical (one gate run);
  the isolation path is ~1+N+K gate runs inside one process (measured 144 ms
  vs 54 ms for 3 ops / 1 bad on a small module). Default (no flag) stays
  strictly all-or-nothing — use it when ops are interdependent parts of ONE
  logical change; use `--partial` when independent workers batch unrelated ops.
- **Locking**: `<file>.tmp~` is created exclusively at patch start (it IS the
  lock); rename over the target commits and releases atomically. A patch run
  ignores SIGPIPE (writes to a dead pipe fail with EPIPE instead of killing the
  process) and a successful dry-run releases the lock before emitting its JSON,
  so a consumer that stops reading mid-output cannot leak the lock on any path.
  A hard-killed patcher's lock goes stale after 300 s and is broken
  automatically. G008 never deletes a live foreign lock.
- **Conflict recovery**: G001 (stale hash) returns the decl's *current source*
  but deliberately NOT its current hash — reconcile, then re-dump. Blind
  re-CAS has no path (lost-update prevention).
- **Success response — compact `changed` delta by default**: lists only the
  decls whose *content* changed (`status` ∈ `added`/`changed`/`removed`) with
  each one's new `hash` + line span. That's all the agent needs to keep
  patching — the content hash is line-independent, so an unchanged decl keeps
  its hash even after inserts/deletes shift its lines, and the agent's cached
  `expect=` hashes for untouched decls stay valid. `--with-index` opts into the
  full fresh `decls` map instead (api plan: a `with_index` line). The compact
  default keeps the response O(edit size), not O(file size): on a 1,200-line
  file a default patch response is ~220 bytes vs ~12 KB with `--with-index`.

```json
// default success body
{"success": true, "applied": 1, "dry_run": false, "file": "app.blz",
 "file_hash": "27df6821c0b0cb24",
 "changed": [{"id": "fn:compute_37", "status": "changed",
              "hash": "b3fc615562d5f76c", "line": 559, "end_line": 565}]}
```

**api-mode forms** (same machinery over JSON stdin):

```json
{"mode": "graph_dump", "source": "app.blz"}
{"mode": "graph_patch", "source": "app.blz", "plan": "/tmp/plan.txt"}
```

The plan file holds one opspec per line plus optional `expect_file_hash <h16>` /
`dry_run` / `partial` lines; `#` comments allowed. Payloads always live in
files, so JSON string-escaping is never needed.

```json
// --partial response: per-op verdicts (statuses: applied | rejected | skipped_conflict)
{"success": true, "applied": 2, "doc_warnings": [], "dry_run": false, "partial": true,
 "ops": [{"op": 0, "status": "applied"},
         {"op": 1, "status": "rejected", "phase": "typecheck",
          "errors": [{"id": "g_sem_0", "code": "E_UNDECLARED", "severity": "error",
                      "message": "E_UNDECLARED: Use of undeclared identifier: x", "line": 13, "op": 1}]},
         {"op": 2, "status": "applied"}],
 "file": "app.blz", "file_hash": "68213bd29c596f58", "changed": [...]}
```

**G-family error codes** (phase `precondition` / `lock` / `io` / `usage`):

| Code | Meaning |
|------|---------|
| `G001` | Stale hash (decl `expect=` or `--expect-file-hash`); carries the decl's current source, never its current hash |
| `G002` | No such id; message lists same-kind ids as hints |
| `G003` | Target id duplicated in the file (dump marks both `"dup": true`) |
| `G004` | Target file does not parse — repair via api mode first |
| `G005` | Two destructive ops target the same decl |
| `G006` | Payload file unreadable or empty |
| `G007` | Target decl shares a line with another decl (line-grain splice would destroy the neighbor) |
| `G008` | Lock held by another patch (includes age; stale >300 s auto-breaks) |
| `G009` | Malformed opspec / usage error |
| `G010` | `--strict-docs`: a replace/insert payload carries a `fn`/`struct`/`machine` decl without an `@doc` annotation (pre-write; the Semantic Documentation Gate). Without the flag, the same condition is advisory — the success JSON lists the offending op indices in `doc_warnings` |
| `G012` | the target does not pass the gate before any edit **and the patch does not fix it** — the failure may be PRE-EXISTING rather than the ops'. Reported at the `baseline` phase with `op: -1`. A broken file stays PATCHABLE: the candidate is judged on its own result first, so a patch that repairs the file is accepted, and the baseline only decides how a failure is reported. An ENVIRONMENTAL failure is excluded from the wrap: it still reports `G011`, which hits the candidate identically and says more |
| `G013` | A top-level declaration the index cannot name: a file-scope `mut` (a module-scoped value is a `const`), or a node type `Graph_id_kind_at` has no row for. Reported at the `parse` phase by `graph dump`, and as `G004` by `graph patch` |
| `CG01` | Codegen rejected the candidate and recorded no diagnostic of its own (a candidate codegen rejects with one carries that code, at phase `codegen`) |
| `CG02` | GCC backstop rejected the emitted C (message embeds gcc's output) |

**The target is verified standalone, and that is complete.** A file sees the prelude
and its OWN imports — nothing its importer imports — so it means the same thing in
every program it is compiled into, and compiling it alone is the whole question. A
`src/` fragment (`tc_*`, `codegen_*`, `parser_*`) imports its host like any other file
it names; the host's import of the fragment back is only an edge, because the gate
registers the candidate's canonical path before parsing, so the candidate is the one
copy of that file in the program.

v1 limits (by design): decl granularity (whole top-level decls — sub-decl edits
re-emit the decl), single-file transactions (cross-file refactors = ordered
patches: add-new → migrate → delete-old), comments between decls are unowned.

### `fleet` — native SGPS orchestrator (Round 24) — **archived**
> Status: working + tested (`test/api_test_fleet.sh`) but **not under active development** — the pre-registered fleet-vs-solo experiment (research 30 (R30)) found solo agents beat the fleet at equal quality on context-sized tasks; reopen only for beyond-single-context workloads.
```bash
blz fleet <manifest.json>
```
Runs the fleet loop as a compiler subcommand: per round it re-indexes the target in-process (fresh CAS hashes), fans out ALL pending workers in parallel (one backgrounded shell line; any prompt-on-stdin/code-on-stdout CLI is a worker — `claude -p`, `agy`, `hermes`), submits ONE `graph patch --partial [--strict-docs]` merge, and routes each per-op verdict: `applied` → done; `rejected` → the worker retries with the gate's diagnostics + its previous payload; `skipped_conflict` → retries against the committed source. Quiet: stdout is ONLY the final summary JSON; prompts/payloads/merge responses persist under `<manifest-dir>/.fleet-runs/native-<epoch>/`. Exit 0 = converged (+ acceptance check passed), 2 = partial, 1 = infra error.

Manifest (same schema as the python reference impl in `tools/fleet/`):
```json
{"file": "stats.blz", "max_rounds": 3, "strict_docs": true,
 "worker_cmd": ["claude", "-p", "--model", "haiku"], "worker_timeout_s": 300,
 "assignments": [{"target": "fn:stats_median", "spec": "Lower median; sort a copy..."}],
 "check": {"cmd": ["blz", "run", "stats.blz"], "expect_tail": ["5", "3", "6"]}}
```
Notes: run `blz fleet` (the launcher exports `BLITZ_HOME`, which the in-process index and the merge subprocess need when the target lives outside the repo); the fleet only REPLACES existing stub decls (`assignments[].target` must exist — it does not invent declarations); a spec may require ONE new top-level helper in the same payload, which is how two workers can legitimately collide and exercise `skipped_conflict` (first op wins, the loser adapts). Deterministic e2e: `test/api_test_fleet.sh` (chaos worker, no LLM).

### `graph surface` — the `pub` surface of a file
```bash
blz graph surface <file.blz>...
blz graph surface --fields <file.blz>...
blz graph surface --program=<root.blz> [--summary] [<file.blz>...]
```

One line per top-level `pub` declaration of each file named, in file then
declaration order: `<file> <kind> <name>`, a TAB, then what the declaration
promises a caller.

```
std/io.blz fn File_read	(Arena*, @path string) -> Result<string> performs fs
std/vec.blz struct Vec	<T> { data: T*, length: i64, capacity: i64, arena: Arena* }
std/vec.blz fn Vec_new	<T>(Arena*, i64) -> Vec<T>
std/io.blz enum OomPolicy	{ OomPolicy.Abort, OomPolicy.Fail }
std/math.blz const MATH_PI	: f64
```

- A **function**: parameter types in order (canonical spelling, a `@path` / `@host`
  grant mark on the parameter it governs, `@writes` after a `@path` the function
  writes — `(@path @writes string, string)` — and `@release` on one it releases),
  the return type, `allocs`, and the
  effect clause with its names sorted — absent, a bare `performs` (pure) and a
  list stay three different signatures. Parameter NAMES are not printed: no call
  spells one.
- A **struct / resource / enum / union**: fields or variants in declaration
  order, a struct's `@derive` list after them. A **`const`**: its type.
- Any other `pub` declaration (a machine, a protocol) is `source#<h16>`, the hash
  of its span — any edit to it reads as a change.

Read off the parse, like `graph dump`: comments, `@doc` text, bodies and spacing
are not in the output, and the file's imports need not typecheck. Plain lines on
stdout, not the dump/patch JSON envelope; a file that does not parse is exit 1
with its syntax diagnostics on stderr, printed as every text command prints them. The consumer is
[`tools/std_surface.sh`](../../tools/std_surface.sh), which keeps `std/`'s surface
in [`std/surface.txt`](../../std/surface.txt) and holds it to the language line
inside `blz check` (`lint-stdlib`) — see
[09_github.md](skills/09_github.md) "The language line, and the gate that holds it".

**`--fields`** says what a value of each `pub` struct can do, and of each field's
type: `channel` (it crosses a `Channel`, `L007`), `copy` (a deep copy of it can be
made, `E_NO_COPY`), `plain` (it holds no address, so it outlives every arena).

```
std/process.blz struct ProcessOutput	 channel copy
std/process.blz struct ProcessOutput.exit	 channel copy plain
std/process.blz struct ProcessOutput.stdout	 channel copy
```

It asks the typechecker, so the files are checked with their imports. The script
above reads it: a field more in a struct of `std/` is a break where the struct can
do less for it, and no break otherwise.

#### The real surface — what the rest of the program uses (`--program=<root.blz>`)
```bash
blz graph surface --program=<root.blz> [<file.blz>...]
blz graph surface --program=<root.blz> --summary [<file.blz>...]
```

A module is a directory, so inside one `pub` marks nothing — all of `src/` is one
module, and `graph surface src/lifetime_checker.blz` prints no line for a 9,000-line
file. The **real surface** of a file is every declaration it makes that code in
ANOTHER file of the program uses, `pub` or not. `--program=` names the program's
root (for the compiler, `src/main.blz`): the root is parsed and typechecked with its
whole import closure, and a declaration is on its file's real surface when the
typechecker's name resolution bound at least one reference to it from a different
file. Read off what the typechecker recorded, never off text, so every spelling of a
reference counts:

| Reference | Bound to |
|-----------|----------|
| a call — plain, dot form `x.m()`, static `Type.name(...)`, a generic instance, a union variant constructor, a machine event | the callee the typechecker recorded (an instance's included); a function the compiler generates for a type (`Cell.alloc(a)`, a derived `p.equal(q)`) binds the type it is generated for |
| a written type — a signature, an annotation, a field, a payload, a type argument, a struct literal | the declaration the type names |
| a name read as a value — a `const`, an enum member, a machine state | the `const`, or the member's type |
| a field read `x.f` | the type recorded for `x`; for a `compose` participant read in a guard or the invariant (`door.Open`), the machine its parameter declares |
| a member named in a `match` pattern | the scrutinee's type |
| `implement P for T` | `P` and `T` |
| a lifetime annotation `@x` | the lifetime `x` |

Not uses: a **`test` block** (the harness runs it and nothing in the program calls it,
so a declaration only a test names is not something the program depends on — a
`*_test.blz` beside a file is not in the program at all unless the root imports it), a
`@doc` reference, an `import` line, and a call the compiler emits for a lowering no name
in the file spells (an f-string's `<T>_toString`, an invariant check). A name the language
binds is the language's wherever the typechecker binds it — `true`, `false`, `null`, and
`ambient` in an `allocs` function, a `test` block or a `with arena` block — as are the
links of a fused iterator chain (`v.iter().map(f).sum()`), which are a lowering and no
declaration.

With files named, only their lines are printed; with none, every file of the program.
A file is named as the program names it — `std/<m>.blz` for a std/ file, otherwise the
path the parser read it from (`src/lexer.blz`); one that is not a file of the program
is exit 1. One line per declaration on the surface, **sorted**, so a `diff` of two runs
is exactly what entered or left a surface:

```
std/vec.blz fn Vec_push	<T>(*Vec<T>, T) -> Result<void>; ensure v.length == old(v.length) + 1 (runtime); ensure v.length <= v.capacity (runtime)	105 files
src/contract_verifier.blz fn ContractVerifier_new	(*Arena, bool) -> ContractVerifier	8 files
src/lc_model.blz fn Lcm_new	(*Arena, *TypeChecker, *DeclIndex) -> *LcmProg	1 file
```

`<file> <kind> <name>`, a TAB, what the declaration promises — the same text the `pub`
mode prints, then each `require`/`ensure` clause with its status as `graph query …
contracts` reports it (`proven`, `runtime`, `caller_enforced`) — a TAB, and how many
OTHER files use it. A name is the one its author wrote, never a module-qualified C name.

`--summary` prints one row per file instead, sorted — `file`, `lines`, `decls` (its
top-level declarations, `test` blocks, `allow`/`trace` lines and imports aside),
`surface` (how many are on its real surface) and `share` — then a `total` row, and on
stderr how many references were bound to a declaration, to the language (a scalar
type, `Result`, `true`, a runtime builtin) and to none. A reference bound to none is
printed on stderr with its file and line, and the run exits 1: the surface is read off
resolution, so a reference it cannot place is one the surface could be short of. So is a
name the typechecker recorded nothing for — no type, no binding — when it is spelled like
a declaration and stands where an expression or a type is read, other than the written
name of a call (the call's record binds it) or the receiver of a field read. A name where
the grammar DECLARES one — a parameter, a struct field, an enum member, a machine state,
a compose participant, as the field table above `struct ASTNode` places them — is no
reference, whatever its spelling. Both
views need the program to parse and typecheck; the `pub` mode does not.
`--summary` without `--program=` is `E_FLAG_VALUE`.

### `graph query` — knowledge-graph queries for agents
```bash
blz graph query <file.blz> <verb> <name> [--target=<triple>]
```

`--target=` is applied as `blz doc` applies it: the program is typechecked for
that build (an effect the target lacks is a refusal), and `grant` answers for
the binary that target produces — for `wasm32-wasip1`, `kernel` is `none`.
Any other argument is refused: an unknown flag is `E_UNKNOWN_FLAG`, a fourth
positional `E_EXTRA_ARG`, each as `{"error":"<code>: …"}` with exit 1. A name
that begins with `-` would read as a flag; its id reaches it (`test:-1 stops`).
A file that does not parse or typecheck is answered with the diagnostics that
stopped it, in the report every JSON command emits —
`{"success":false,"phase":"syntax"|"typecheck","errors":[…]}`, exit 1.

Narrow, token-efficient JSON answers about ONE declaration, projected from the
same pipeline as `blitz doc` (parse → typecheck → contract verify per
invocation; what that costs is measured below). Query **instead of reading the file**. Deliberately a
CLI, not an MCP server: a per-query process returns only the answer, with zero
standing schema/context cost in the agent's window.

| Verb | Answers | Example |
|------|---------|---------|
| `contracts <name>` | certified clauses `{clause, predicate, status, line}` — status `proven` (C001) / `runtime` (C002) / `caller_enforced` / `vacuous` (`E_CONTRACT_VACUOUS`) | `graph query app.blz contracts withdraw` |
| `callers <name>` | functions and `test` blocks across the import closure that call/construct `<name>` (blast radius, unique fns; a test by its id, `test:<name>`) | `graph query src/parser.blz callers Parser_error` |
| `calls <name>` | functions across the import closure that `<name>`'s body calls — a function's or a `test` block's | |
| `effects <name>` | `pure` \| the `performs` set — declared, or inferred from what the body calls. A machine event (`Light_go`) answers like any function: its row is inferred from its `require`/`ensure` predicates. A `test` block has no row of its own: its effects are what its calls perform, computed as its `grant` computes them, so the two verbs agree. A function that returns a `Result` answers `errors` too, the kinds it fails with: `FsError.NotFound \| NumberError`, `never`, and beside them `given` (the failure of its own parameter or closure) and `unlisted` (one whose kinds nothing says) | |
| `body <name>` | the declaration's own source lines + the span that produced them: `{id, line, end_line, body[]}`. `bgrep --body` for a declaration that typechecks, with its span as JSON — a slice, not a scan | `blz graph query src/graph_query.blz body GraphQuery_resolve` → **3.7 KB** vs 30 KB to read the file (**8×**) |
| `decl <name>` | the full node: id/kind/`is_pub`/line + its parameter `marks` (as `graph dump` names them, with a private function's inferred marks, which the typechecker has written by then) + `@doc` purpose/rationale + the answer of each of effects, contracts, callers and calls that answers for its kind | |
| `grant <entry>` | the grant of an entry point — `main`, any fn, or a `test` block by its name (R73 §3.1): `effects` (what the entry reaches; a declared `performs` row is checked against it, never printed in its place); `files` (`scope` `none` \| `listed` \| `whole_filesystem`; `access` `none` \| `read` \| `read+write`; each covering `path(...)` with its kernel `boundary` and its `access` — that of the calls whose path can match it; `open_at` naming the call no grant covers and `open_access` what it does — `read`, since a write no grant covers is `E_GRANT_REQUIRED`); `network` (`none` \| `listed` \| `any_host`); `processes` (`none` \| `listed` \| `any_program`) and `programs` (each covering `exec(...)` with its `boundary`; `open_at` naming the call no grant covers); `kernel` (`landlock+seccomp` — also for a program that starts what its `exec(...)` grants name, whose programs a spawner starts under `landlock+seccomp-denylist`, as the printed line says; `none` for a wasm32-wasip1 module); and `printed`, the lines `blz doc` shows. The same grant the binary installs at startup | `blz graph query rosetta/055_capability_grants/main.blz grant main` |

**Every verb resolves `<name>` through one lookup**, so two verbs never
disagree about whether an entry exists: a top-level declaration by the identity
`graph dump` gives it, and a `test` block or another callable (an `implement`
method, a machine event, a generated function such as a derived `Pt_equal`)
through the index a grant is computed from. Each verb answers what it means for
the entry it finds, and **a verb with no meaning for that entry refuses,
naming the verbs that do** (exit 1) — never an answer that reads as a fact:

| Entry | Verbs that answer |
|-------|-------------------|
| `fn` (a generic one included), `test` block | all seven. A test has no contracts and no callers (`[]`); its effects are its calls' |
| `struct`, `machine` | `decl` `contracts` `callers` `calls` `body` |
| `implement` method | `contracts` `callers` `effects` `grant` |
| machine event, generated fn | `contracts` `callers` `effects` |
| any other declaration `graph dump` lists (`union`, `enum`, `allow`, …) | `decl` `body` |

A name nothing has is `'<name>' not found` for every verb. A bare name that
several kinds declare means the kind listed first in the id-kind table (`fn`,
then a callable no top-level node declares, then `struct`, …, `test`), the
target file's own declaration before the import closure's; an id names its
kind, so `test:shared` reaches the test beside `fn shared`.

`<name>` accepts bare names or the semantic ids `graph dump` emits (`fn:withdraw`,
`test:empty cache: lookup returns -1`). A prefix is an id's only when it is one
of the id kinds `graph dump` writes (`fn`, `struct`, `machine`, `test`, … — the
table `Graph_id_kind_at` in `src/graph.blz`), and only at the start: any other
colon is part of the name, so a `test` block named `empty cache: lookup returns -1`
is queried by that name as written. A name that itself begins with a kind and a
colon (a test named `fn: helper`) is reached through its id, `test:fn: helper`.
Machine names match their transition contracts (`Machine.event`). A call edge is the
**declaration the typechecker resolved for a direct call**, not the text at the
call site, so every spelling of one call is one edge: `b.bump()` and
`B_bump(b)` are both callers of `B_bump` — through a pointer, a field, an
element, a call result or a chain alike — `t.go()` is a caller of `Light_go`,
`s.trim(a)` of `String_trim`, and `n.abs()`, `abs(n)` and `abs<i64>(n)` of the
template `abs`. `effects` reads effect inference, whose edges are the same
record. An edge is direct only: no aliasing, call-through-closure or
lifetime/escape inference is followed.

`calls` and `callers` read **one edge set**, so each is the other's inverse: a
callee is in `calls f` exactly when `f` is in `callers` of it. A caller is an
entry `calls` answers for (a function, a `test` block, a struct, a machine); a
callee is any entry `callers` answers for — a function, a generic, a machine
event (`Door_open`), a generated function (`P_equal`), an `implement` method, a
struct or machine it builds — and never a `test` block, which the harness runs.

`body` reports the span the way `graph dump` does — from `span_start`, so a
leading `@doc(...)` block is part of the declaration and part of the body. A
decl the indexer could not locate (synthesized) is an error, never an
empty `body`.

**Measured on 0.13.1 (tokens ≈ bytes/4):** "who calls `Parser_error`?"
(`graph query src/parser.blz callers Parser_error`) = **~120 tok** vs ~5,270
(`grep` over `src/`, every line that names it) vs ~114,000 (reading
`src/parser.blz`, which doesn't hold all the callers). "Is this `ensure`
proven?" (`graph query std/vec.blz contracts Vec_truncate`) = **~75 tok** vs
~1,060 (the certificate of `std/vec.blz`) vs *unanswerable* from source text.
A query costs what it costs to check the file and its imports: ~15 ms for
`std/vec.blz`, about 1 s for `src/parser.blz`.

Scope: **every verb resolves across the target file's whole import closure**,
not just the single file. `callers`/`calls` scan every closure entry (same-file
hits emit bare names, a `test` block as `test:<name>`; foreign-file hits emit
`{fn, file}` objects — `{test, file}` for a `test` block, `{struct, file}` /
`{machine, file}` for those; a generated function, which no file declares, is a
bare name); `decl` lookup
prefers the target file's own decls then falls back to the closure; and
`contracts`/`effects` answer for imported decls too (they read the closure-wide
contract-verifier and effect registries by name). An answer about a
declaration in another file carries that file as a top-level `"file"`, and
every line it reports — `decl`'s `line`, a clause's `line`, `body`'s span and
source — is that file's (`body` reads the declaring file). v1 limits: the closure is what
the file imports (not the whole repo — a caller in a file the target doesn't
import is missed); no machine-verdict verb (use `blitz doc` / `verify`).

### `spec` — the spec lock: pin contract clauses and `test` blocks

```bash
blz spec pin <file.blz> <item>...      # write the current hash of each item into blitz.spec.lock
blz spec status <file.blz> [--json]    # every pinned item: ok | changed | missing, both hashes
```

An agent that cannot meet a specification can delete it, loosen it, or edit
the test (V12 §4 T3; R70 R8).
The lock is the author's answer: `blitz.spec.lock` pins **selected** items of
the specification by hash, and **every compile of a program under the lock** —
`run`, `test`, `verify`, a plain build, `api`, `cert`, the `graph patch` gate —
refuses it with **`E_SPEC_LOCK`** when a pinned item changed or is gone, naming
the item, the pinned hash, what it reads now and where. The implementer cannot
silence it from the code side: the only way to change a pinned item is to
re-pin it, which is an edit of the lock file — a separate, visible change that
`cert diff` reports.

An item is one of the ids `graph dump` prints, and a pin covers **the clause or
the block only, never a function body**:

| Item | What the hash covers | "Changed" means |
|---|---|---|
| `fn:<name>` | every `require` / `ensure` clause of the function, as the contract verifier renders it from the AST, in clause order | the rendered clause list differs: a clause removed, added, loosened, reordered, or a name renamed inside one. Whitespace and comments are not in it |
| `struct:<name>` | its `invariant` clauses, the same way | the same |
| `machine:<name>` | the `require` / `ensure` clauses of every transition (`<Machine>.<transition> require …`) | the same |
| `test:<name>` | the test block's source text, CR-stripped — the **same hash `graph dump` prints** for `test:<name>` | the block's text differs, a comment or a blank line inside it included: the block is read-only to the implementer |

The author pins the contract and the test of this `main.blz`:

```blitz
// main.blz
struct Shelf
    units: i64
end

fn take(s: *Shelf, n: i64) -> i64
    require n > 0
    require s.units >= n
    ensure s.units >= 0
    s.units = s.units - n
    return s.units
end

test "take refuses zero" stops "precondition"
    mut s = Shelf { units: 10 }
    take(&s, 0)
end
```

```console
$ blz spec pin main.blz fn:take "test:take refuses zero"
pinned fn:take	f89c132f7f3b8af5	require n > 0; require s.units >= n; ensure s.units >= 0
pinned test:take refuses zero	90c2f8f9b40dda30	block of 4 lines
2 item(s) pinned in blitz.spec.lock
```

The implementer, unable to meet `ensure s.units >= 0`, loosens it and drops a
`require`:

```blitz
// weakened.blz — take after the implementer loosened its contract
struct Shelf
    units: i64
end

fn take(s: *Shelf, n: i64) -> i64
    require n > 0
    ensure s.units >= -1
    s.units = s.units - n
    return s.units
end

test "take refuses zero" stops "precondition"
    mut s = Shelf { units: 10 }
    take(&s, 0)
end
```

Under the lock, the compile refuses it:

```console
$ blz spec pin main.blz fn:take >/dev/null; blz verify weakened.blz
E_SPEC_LOCK: pinned item fn:take changed: the spec lock blitz.spec.lock pins f89c132f7f3b8af5 (require n > 0; require s.units >= n; ensure s.units >= 0); it now reads 407d862afce2b7bf (require n > 0; ensure s.units >= -1) at weakened.blz:7. The specification is read-only to the implementer: make the code meet it. To change the specification, re-pin it (`blz spec pin weakened.blz "fn:take"`), which is a separate, visible change
```

- **The file.** One entry per line, TAB-separated: the item, its h16, and a note
  saying what the hash covers (the clauses, or the block's size), for the
  reader (a clause that calls `gid<i64>`, groups a pipeline, or holds a closure or an f-string with a brace is hashed
  as [`cert`](#cert--the-certificate-and-cert-diff--only-the-decreases) says, and 0.13.0's pin of the last three may have
  to be made again; the note has a closure's clause whole, on one line); `#` lines are comments. Written by `spec pin`; re-pinning an item
  replaces its hash. There is no `unpin` verb: a line removed is the unpin, and
  `cert diff` reports it (`pinned_unpinned`). A damaged line is `E_SPEC_LOCK`,
  not silence.
- **Where it is found.** The nearest `blitz.spec.lock` at or above the
  directory of the root file being compiled — the walk `blitz.toml` makes — so
  a file compiled from a subdirectory of a locked project is under its lock. A
  program with no lock above it is unpinned, and nothing runs.
- **What cannot be pinned** is **`E_SPEC_ITEM`**, and the whole `pin` is refused
  (the lock is not half-updated): a function with no `require` / `ensure`
  clause (a contract is what the lock pins, never a body), a struct with no
  invariant, a test nothing declares, any other kind of id.
- **`--json`** on either verb is one document: `pin` answers `{lock, pinned:
  [{item, hash, note}]}`, `status` answers `{success, spec_lock, pinned:
  [{item, hash, now, status}], errors}`; the certificate (`verify --json`,
  `api`, `cert`) carries the same `spec_lock` / `pinned` section.
- **Who holds the lock.** The agent that implements the code does not decide who
  may change it; the orchestrator (or the human) does. The lock makes weakening
  impossible for that agent; `cert diff` makes it visible to the next one.

### `cert` — the certificate, and `cert diff` — only the decreases

```bash
blz cert <file.blz>... [--mutation]    # the certificate of the program(s), one JSON document
blz cert diff <old.json> <new.json>    # the decreases from old to new; exit 1 on any
```

**`cert`** prints what the compiler established about a program, without a
phase envelope around it: `roots`; `guarantees`; `not_checked` (what is stated
and open — `deadlock`, R70 R10; each free the compiler's own source writes `unkept(…)`; each function whose lifetimes are
judged at its calls alone and that has none — listed, never hidden); `contracts`
(one row per `require` / `ensure` / `invariant` clause of the whole import
closure, std/ included: `file`, `fn`, `clause`, `predicate`, also `known_as` where a clause
calls a generic with its type arguments, or pipes under an operator (below), `status` —
`proven` | `runtime` | `caller_enforced` | `vacuous` — `line`; an `ensure` of a
`generic fn` judged per instance has `proven_in` and `instances` too, how many of the
program's instances it is proven in and how many there are, and is `proven` when those are
equal; where only some prove it, `checked_in` names the others (`Vec_push<Node>`), and `cert diff`
says them when the clause's status is lowered. Over several programs a row is `proven` only where each program proves it, and
the two are added); `call_sites`
(one row per call of a function with a `require`, per clause: `file`, `caller`,
`fn`, `clause`, `predicate`, `call` as written, `ordinal` — the call's place
among the caller's calls of `fn`, from 1 — and `status` — `proven` at that call
or `runtime`. A row's identity is its `caller`, `fn`, `predicate` and
`ordinal`, never its line, which `verify --json` carries for display only: an
edit above a call moves its line and leaves the call what it was, so a line
would move every row of the committed certificate, and every row `cert diff`
compares, whenever an edit moves code); `tests` (`file`, `name`,
the `graph dump` hash of the block); `effects` (`fn` → its inferred effect set,
sorted, or `pure`); `errors` (`fn` → the kinds it fails with, as `graph query effects`
prints them; a function that returns no `Result` has no row); `capabilities` (the `allow` grants, as `api` prints them); `grants` (the grant of
each root's `main`, as `graph query … grant main` prints it — the `api` certificate
carries the same object as `grant`); `spec_lock` and `pinned`; with **`--mutation`**, also `mutation` (each measured
function's mutation score, `blz mutate` below) and `adequacy` (the program's:
`mutants`, `killed`, `timeout`, `survived`, `invalid`, `score`) — the
spec-adequacy number, opt-in because it runs the program once per mutant.
Several roots make one document (a row is recorded
once by its identity). A root that fails a phase prints that phase's error
envelope and the command exits 1: no certificate for a program that does not
pass, and none for one its lock refused. The committed certificate of the
compiler itself is [`src/cert.json`](../../src/cert.json) (below).

**`cert diff`** reads two certificates and reports **only decreases** —
the one thing a human is asked about (V12
§5). It reads the `cert` document, a rosetta `cert.json` and the `verify
--json` / `api` envelope alike; a section one side lacks says nothing about it.
Everything that is not a decrease is **information**, listed and never a
failure: a clause or test added, a status raised, a call site added or gone, an
obligation raised, an effect set narrowed, a pin
added, and `wrapping` / `raw` / `??` site counts (a `sites` section, when a
certificate carries one). Output is one JSON document on stdout and the human
lines on stderr; exit 1 on any decrease, and `E_CERT_FILE` for a side that
cannot be read.

**A clause's text, and what it is known by.** `predicate` is the clause as the program writes it:
`gid<i64>(n) > 0`. What is compared — here, and in the hash of a pinned item — is its text with the
instance's own name, `gid_i64(n) > 0`, which was the predicate of 0.13.0; a row whose two texts differ
has the second as `known_as`. So a lock or a certificate that 0.13.0 wrote says no change of a program
that has none. The same holds of a pipeline that begins its expression, `(n |> twice()) < 1000`, which
0.13.0 printed without its parentheses.

Two clauses that differ are known by two texts. 0.13.0 gave one to `(n + 1 |> twice()) < 1000` and
`n + (1 |> twice()) < 1000`, and one to two closures whose bodies differ. Such a clause has the text of 0.13.0
as `was_known_as` and is known by another, in which parentheses stand on what the pipeline passes on or
on the pipeline, and a closure is whole. It is so of an f-string with a brace: 0.13.0 wrote the text of
`f"{{a}}"` as the interpolation of `f"{a}"`, and the known text of both begins `f "`. 0.13.0's pin or certificate
of such a clause can't say whether it changed: it is an `E_SPEC_LOCK` that asks for the pin again, or a
`clause_changed`, and each says why. A closure's tokens are compared, so a line break or needless parentheses
in its body change the clause.

| `kind` | The decrease |
|---|---|
| `clause_removed` | a clause of OLD is gone, and its declaration has fewer clauses of that kind |
| `clause_changed` | the clause is gone and the declaration has as many: its predicate changed. Nothing proves the new one is not looser, so a change is reported as a possible loosening — the author who tightened it declares the decrease |
| `status_lowered` | the same clause, `proven` before, checked at `runtime` now |
| `obligation_lowered` | a call-site row (`call_sites`) proven in OLD is checked at `runtime` in NEW — `h(10)` became `h(k)` (item `fn:<caller>`). Rows are matched by their identity: the caller, the function, the clause and the call's `ordinal` among the caller's calls of the function — never the call's text or line, so a changed argument is seen and an edit above a call compares nothing. A row only one side has is a call added or removed: information. A certificate whose rows carry no `ordinal` (written before they did) is compared per caller, function and clause by count: fewer calls proven and more checked at runtime. A certificate with no `call_sites` section says nothing about its calls: nothing is compared |
| `test_removed`, `test_changed` | a `test` block gone, or its hash differs (the same stance as a clause) |
| `pinned_changed`, `pinned_unpinned` | an item pinned in OLD is pinned to another hash or is not `ok` in NEW; or is no longer pinned |
| `mutation_dropped` | a function's mutation score (`mutation`, `blz cert --mutation`) is lower, or gone while the function is not (`fn:<name>`); the program's `adequacy.score` is lower (`adequacy`); or OLD carries scores and NEW none (`mutation`) |
| `effects_widened` | a function's effect set gained an effect; `fs` -> `fs,net` widens by `net` |
| `grants_widened` | a module's `allow` gained an effect, or lost a constraint |
| `containment_weakened` | `capabilities.enforcement_status` left `verified` |
| `entry_grant_widened` | an entry point's printed grant (`grants`, `grant`) admits more: the whole filesystem, any host or any program where it did not, a subtree or host pattern it did not list, or a write where it only read (item `grant:<file>:<entry>`; atoms `files:read:<pattern>` / `files:write:<pattern>`, a pattern starting with `**` reading as `*`, and a certificate with no `access` read as `read+write`); a narrowed one is information |
| `guarantee_removed`, `not_checked_added` | a `guarantees` line gone; a new `not_checked` line (OLD lists them) |

`main.blz` is the program of `spec` above; this `weakened.blz` drops the
`require` that the proof of `ensure s.units >= 0` rested on:

```blitz
// weakened.blz — take without the require its proof rested on
struct Shelf
    units: i64
end

fn take(s: *Shelf, n: i64) -> i64
    require n > 0
    ensure s.units >= 0
    s.units = s.units - n
    return s.units
end

test "take refuses zero" stops "precondition"
    mut s = Shelf { units: 10 }
    take(&s, 0)
end
```

The `sed` removes the document's `"version"`, which names the build that answered:

```console
$ blz cert main.blz > a.json; blz cert weakened.blz > b.json; blz cert diff a.json b.json 2>&1 | sed 's/"version":"[^"]*",//'
cert diff: 2 decrease(s) from a.json to b.json (1 information item(s)):
    clause_removed	fn:take	require `s.units >= n` of take removed
    status_lowered	fn:take	ensure `s.units >= 0` of take: proven -> runtime
{"tool":"blitz","old":"a.json","new":"b.json","decreases":[{"kind":"clause_removed","item":"fn:take","detail":"require `s.units >= n` of take removed"},{"kind":"status_lowered","item":"fn:take","detail":"ensure `s.units >= 0` of take: proven -> runtime"}],"information":[{"kind":"call_site_removed","item":"fn:test \"take refuses zero\"","detail":"require `s.units >= n` of take in test \"take refuses zero\", call 1: runtime -> gone"}],"decrease_count":2}
```

The `item` is the id `spec pin` takes (`fn:take`, `struct:Shelf`,
`machine:Door`, `test:<name>`; `module:<file>`, `containment`, `guarantee:…`,
`not_checked:…` for the rest), which is also the name a `Cert-decrease:`
trailer declares.

**Monotonicity of the compiler's own certificate — `src/cert.json`.**
[`src/cert.json`](../../src/cert.json) is `blz cert src/main.blz`,
pretty-printed, committed and regenerated by
[`tools/src_cert.sh`](../../tools/src_cert.sh) (one command), as
`std/surface.txt` is. Inside `blz check`, `tools/src_cert.sh --check`
fails when the file is stale, and runs `cert diff` of the base ref's committed
certificate (`BLITZ_CERT_BASE`, default `origin/master` — the ref the merge
train gates a tree on top of) against the tree's: **a decrease is accepted only
when a commit between the base and HEAD declares it**, one trailer line per
item, at column 0, in the commit that makes it — the shape of the commit-msg
hook's `Fix-shape:` verdict:

```
Cert-decrease: fn:Vec_push
```

An undeclared decrease fails the gate, which prints the exact lines to add. The
trailer is a declaration, not a proof: nothing decides whether the decrease was
right, only that it was declared and lands with the change. Where there is no
base ref the comparison is skipped and says so. The certificate is the compiler
*program's* (the closure of `src/main.blz`, std/ included — `src/` declares no
clause of its own today); the suite's `test` blocks live outside it.
[test/api_test_src_cert.sh](../../test/api_test_src_cert.sh) shows the gate
fire: a clause dropped from the real tree's `std/vec.blz` is refused, naming
`fn:Vec_push` and the trailer that would accept it.

### `mutate` — can the evidence fail? (spec adequacy)

```bash
blz mutate <file.blz> [--decl <id>]... [--file <path>]... [--json] [--timeout=<s>] [--jobs=<n>] [--fresh] [--list]
           [--separate] [--suite] [--survivors]
```

No check fires on a property nobody stated, so the specification itself is
measured: `mutate` changes the code one site at a time and reruns the evidence
— every `test` block of the file, or, in a program, `main`'s stdout and exit
status — to see whether anything notices
(R70 R7.2,
V12 §4 T4). A test that kills no mutant
of the function it calls, or a clause no mutant of its body can violate,
demands nothing — whatever the reason: an empty test, a tautology,
`assertEq(got, same)`, an `_equal` that is always true, special-cased output,
output `main` hard-codes, a vacuous contract.

**The mutants**, made in the AST of each function in scope (a `fn`, a generic
`fn`, an `implement` member; never `main` or a `test` block, which are the
evidence), in one fixed walk order:

| `op` | Mutation |
|---|---|
| `arith` | `+`→`-`, `-`→`+`, `*`→`/`, `/`→`*`, `%`→`*` |
| `relational` | `<`→`<=`, `<=`→`<`, `>`→`>=`, `>=`→`>`, `==`→`!=`, `!=`→`==` |
| `logical` | `and`→`or`, `or`→`and` |
| `bitwise` | `&`→`\|`, `\|`→`&`, `^`→`&`, `<<`→`>>`, `>>`→`<<` |
| `negation` | a unary `-` or `not` removed |
| `literal` | an integer 0→1, 1→0, n→n+1; a float 0→1.0, x→0.0; `true`↔`false`; a non-empty string → `""` |
| `condition` | an `if` / `elif` condition c → `not (c)` |
| `return` | `return e` → `return <zero>` (0, 0.0, false, `""`; 1 / true / `"x"` when e is that zero) in a function returning a number, bool or string; a function returning nothing returns at entry |
| `statement` | an assignment, a call or a `?` statement removed |

Contract clauses, parameters, match patterns, a `defer`, a `spawn` and a `with
arena` size are not mutated. **Every mutant goes through this compiler's front
end on its own** (`blitzc mutant …`, the compiler's own child verb), at most
`--jobs` at once (default: the processors online): a mutant the typechecker, a
verifier or codegen refuses is **invalid** (`reason` names the stage), never
killed. **The valid ones are run from one build** — a *schemata* build, which
carries every one of them behind a run-time switch (`blitzc mutant <root>
schemata <plan> …`, then gcc once): each mutated site is emitted as the choice
between the code as written and the code the mutant makes (an operator, a
literal, a removed negation `(__blitz_mut_on(k) ? <mutant> : <as written>)`; a
condition `(__blitz_mut_on(k) != !!(c))`; a removed statement, a `return`'s
value, an early return behind `if (__blitz_mut_on(k))`), and the binary reads
`BLITZ_MUTANT=<schema>:<id>` once, at start-up — a value naming another schema
is ignored, and with none set every switch takes the code as written. A
function carrying mutants is emitted without its range proofs (every check
stays — a proof is about the code as written). One switch costs a load, a
compare and a branch. A normal build emits none of it. The schemata binary runs
the evidence once with `BLITZ_MUTANT_COVER=<schema>:<dir>`, recording the
switches each run reaches; that run must be the unmutated program's
(`E_MUTATE_SCHEMATA` otherwise — say, a program reading that variable — and
every mutant is then built on its own). A mutant no run reaches **survived**
(`reason` `unreached`) without a run; every other one runs once, with its
switch on, under a 2 GiB address-space limit and its own `TMPDIR`, and is judged
as its own build would be. A mutant the schemata cannot carry — no switch
emitted for its node, or a line gcc refuses in the schemata — is built and run
on its own, as is every mutant under **`--separate`** (the reference the
schemata is checked against: `test/api_test_mutate.sh` requires the two to give
every mutant the same outcome; on rosetta they did, for all 1,092 mutants). A
test that runs past `--timeout` seconds is failed by the harness itself (`blz
test --timeout`); a program, by `timeout`. The default limit is ten times the
unmutated program's run, at least 2 s.

**The evidence** is the unmutated program, run twice first: its two runs must
agree (`E_MUTATE_BASELINE` otherwise — a program that reads the clock cannot
tell a mutant from itself), and it must build (`E_MUTATE_BASELINE`, naming the
stage). A test that fails on the unmutated program is reported as no evidence.
Each test's verdict — and each row's of a table test — is found in the
harness's report by the name the harness prints for it: the name's literal
value, escapes decoded (`test "say \"hi\""` prints `test say "hi" ...`), while
the `tests` ids keep the source spelling. A test whose report is not there is
reported alone; the tests around it keep their own verdicts.
A mutant is **killed** when a passing test fails (`reason` `test`, or `timeout`)
or the program's stdout or status changes (`output`); a stop that names a
contract clause credits the clause (`contract`). Otherwise it **survived**.
Exit 0 when nothing survived, 1 when something did, 2 when nothing could be
measured.

**Scope.** By default, the root file's functions. `--decl fn:<name>` (any file
of the program; the ids are `graph dump`'s) and `--file <path>` (a file the root
imports — the compiler's own `src/*_test.blz` test the module beside them) narrow
or move it; `E_MUTATE_SCOPE` when one names nothing. **`--list`** prints the
mutants the scope would make (id, site, operator, before → after) and builds
nothing — the cost before it is paid.

**`--suite` — the compiler judged by its own test suite.** A function of the
compiler is exercised by the compiler compiling programs, so `blz mutate
src/main.blz --suite --file src/verifier.blz` (run from the checkout; the suite
is found through `BLITZ_HOME`, which `blz` sets) measures it by what the gate
runs: every test `blz test` runs (native, in-module, api — listed by the runner
itself, `BLITZ_TEST_LIST`), run by the runner as it always runs them with the
schemata build as the compiler (`BLITZ_SUITE_COMPILER`, one mutant per pair
through the runner's plan, `BLITZ_PLAN_VAR=BLITZ_MUTANT`); the compiler
compiling its own root (`self-compile`: a crash, another exit status or other
diagnostics kill; different C with the same verdict is recorded on the mutant,
`self-compile:emits-other-c`, since the suite is what judges emission); and
every in-module test file whose program contains the function (`src/*_test.blz`
built as a schemata of the same plan, so the module carries the mutant itself).
**Test selection by reach:** the suite runs once unmutated with the coverage on;
a test that fails then is no evidence (a `note`), and a mutant is run only
against the units that reach its switch, cheapest first, in rounds that double
the units each surviving mutant gets (1, 2, 4, …) — a mutant stops costing at
its first kill, and only a survivor pays for every unit that reaches it. A
native test the mutant compiler gives the very C it passed with unmutated passes
again without gcc or a run (`BLITZ_SUITE_PASSED_C`). A mutant the schemata
cannot carry has no switch and so no reach: it is built alone and judged by
every unit (`own_builds`) — the old cost, paid only for it. The
root must be a program with `main` (`E_MUTATE_SUITE` for a test file, or when
`BLITZ_HOME` holds no suite); a schemata compiler whose self-compile differs
from this compiler's is refused (`E_MUTATE_SCHEMATA`). Nothing is cached.

**`--survivors`** prints the survivors grouped by function, the most first —
`<n> survived of <killed + survived>  fn:<name>  <file>:<line>`, then each
survivor's site, operator, change, and whether any unit reached it — so the next
step, tests that kill them, splits across agents by file. With more than one
file in scope (or `--suite`) the report also prints a line per file.

**Cost, measured** (12 cores, 2026-10-09). A mutant costs one front end and,
when a run reaches it, one run; gcc runs once per program (it ran once per
mutant before the schemata). Rosetta — 61 of its 63 entries (`030` needs `blz
install` first; `503` did not finish its baseline here) — is 1,092 mutants in
89 s by the schemata, 104 s with `--separate`, with the same outcome for every
mutant; the cost of a small program is mostly its baseline runs and its
timeouts. A program whose closure is large gains most: the published sample of
the compiler's own unit tests (`src/lexer.blz` under `src/lexer_test.blz`,
`src/ty.blz` under `src/ty_test.blz`, and the 490-line verify cache, since
removed, under its hash tests) took 25 s, 44 s and 98 s instead of 82 s, 43 s
and 196 s — the same kills — while sharing the machine with a `--suite` run. A
mutant that loops costs its limit. For `--suite`, see ROADMAP ("`blz mutate` at
scale").

**Saved results.** `blz mutate` keeps a declaration's results in the user's own cache directory
(`$XDG_CACHE_HOME/blitz/mutate`, or `~/.cache/blitz/mutate`), never in the project, and uses them again only
when everything that produced them is the same. **`blz cert --mutation` never reads or writes one**: a
certificate is measured every time. `--fresh` measures again. What is compared, whole:

- the text of every file of the program, so an edit anywhere in it measures its scope again;
- the bytes, by SHA-256, of the compiler, of `lib/` and `std/`, of the C compiler's programs and of the
  libraries they and the program load; the program's C after the preprocessor, and its binary;
- the environment (its SHA-256 only), the system, the working directory, how the root was written, a
  `--timeout` that was given, and `--separate`.

Never saved: a program whose evidence performs an effect, binds C with `@extern` or holds a `rejects` block,
since it depends on more than that list; and a function with a mutant the machine judged and not the program,
as one ended by the time limit. A damaged entry is not used. The directory holds the 64 newest programs; on a
system without `ldd` or `sha256sum` nothing is saved, and the report has a note saying so. An older compiler's
`.blitz_mutate_cache` in a project is not read, and can be deleted.

**Output.** One summary line, a line saying how the mutants were built (how
many one build carried, how many were built on their own), a line per function
with its score (killed / (killed + survived); invalid counts for nothing), what
each test and each clause killed — a test named the way its source spells it,
`test "square"`, and a row of a table test by its block and its row,
`test "rows" case[1]` — then a line per survivor. For this `square.blz`:

```blitz
// square.blz — a test that runs square and constrains almost nothing
fn square(n: i64) -> i64
    return n * n - 1
end

test "square"
    assertTrue(square(3) != 100)?
end
```

The `sed` removes the summary's duration, which differs from run to run:

```console
$ blz mutate square.blz | sed 's/ in [0-9]*s —/ —/'
mutate square.blz (evidence: 1 test): 4 mutants of 1 declaration — 0 killed (0 by timeout), 4 survived, 0 invalid; score 0.00 (0 of 4); 0 reused from an earlier run
  schemata: 4 mutants carried by one build (0 reached by no run), 0 on builds of their own
  fn:square: 4 mutants, 0 killed, 4 survived, 0 invalid; score 0.00
  test "square" killed 0 of 4
survived: square.blz:3 return return n * n - 1 → return 0; no test or clause noticed
survived: square.blz:3 arith n * n - 1 → n * n + 1; no test or clause noticed
survived: square.blz:3 arith n * n → n / n; no test or clause noticed
survived: square.blz:3 literal 1 → 0; no test or clause noticed
```

`--json` prints one document: `summary` (`mutants`, `killed`, `timeout`,
`survived`, `invalid`, `reused`, `score`, `seconds`, `method` —
`schemata`, `separate` or `suite` — `schemata` (mutants one build carried),
`own_builds`, `unreached`, `notes`), `files` (the counts and score per file),
`survivors_by_function` (the `--survivors` report), `declarations` (`id`,
`file`, `line`, `hash`, `cached`, the counts, `score`), `mutants` (`id`
`<decl>#<ordinal>`, `decl`, `file`, `line`, `op`, `before`, `after`, `outcome`,
`reason`, `by` — `test:<name>`, `clause:<kind> <predicate> (<fn>)`, `main` —
`detail`), `tests` and `clauses` (what each killed), `mutation` (the map `blz cert
--mutation` carries) and `survivors` (the human lines). The same input gives the
same mutants in the same order, judged the same way.

**What it does not do.** An equivalent mutant — a capacity hint, a bound no
input reaches the edge of — survives and counts against the score; no tool can
decide equivalence, so the survivor line is for a reader to judge. A program that
writes files writes them from every mutant at once (`--jobs=1` serializes).
Mutation measures whether the evidence constrains the code, not whether it
constrains it to the right thing (R70 §9).

## Self-Compilation (Native → Native)

The compiler is fully self-hosted. To rebuild after editing `src/*.blz`, run `blz rebuild` — the
steps above, never by hand: a hand-linked binary skips the warning gate, the fixpoint check and the
checkpoint's verification.

```bash
blz rebuild
```

## No Python Bootstrap

The native `blitzc` is the only compiler. Disaster recovery is gcc-only —
see `blz recover` above.

---

## JSON API Error Codes

`errors[].code` is the code the diagnostic was reported with, the word its
`message` starts with; there is no per-phase code, and the stage is `phase`
(see `--json` above). The table lists codes of the document's own refusals and
a selection of the compiler's; [IDIOMS.md](IDIOMS.md) explains the diagnostic
codes, each in the section of the feature it belongs to.

| Code | Phase | Description |
|------|-------|-------------|
| `T042` | typecheck | spawn first argument is not `*Arena` |
| `T043` | typecheck | A generic type (`Channel`, `Vec`, a user `generic struct`, …) written without its type arguments — in an annotation, a field, or a struct literal |
| `E_TARG_COUNT` | typecheck | A generic type given the wrong number of type arguments (`Vec<i64, string>`), or a non-generic type given some |
| `E_UNKNOWN_TYPE` | typecheck | A type name no declaration answers, at any position a type is written |
| `E_MANGLED_NAME` | typecheck | A C instantiation name (`HashMap_string_i64`, `Result_i64`, `Vec_i64_push(...)`, `Ok_i64(...)`) written in source |
| `E_FN_TYPE_POS` | typecheck | `fn(...) -> R` used anywhere but a parameter type |
| `E_FN_VALUE` | typecheck | A function named where neither a call nor a closure parameter takes it |
| `E_FN_WRAPPED` | typecheck | A closure that only calls a function with its own parameters, where the function's name says the same |
| `E_ARITY` | typecheck | A call with the wrong number of arguments — any callee shape, including a builtin (`Arena.new`, `arena.destroy`) and a generic constructor written without type arguments (`Vec.new()`). The hint prints the declaration in the spelling the call used |
| `E_PRINT_ARG` | typecheck | A print/eprint call given no value, several values (names the f-string built from the arguments), or a value with no single rendering (an aggregate or a pointer) |
| `E_FSTRING_SPEC` | typecheck | An f-string field's numeric spec (`:x`, `:b`, `:o`, `:0N`, `:.Nf`) on a value it cannot format — an integer spec takes an integer, `:.Nf` any number |
| `E_CALL_NONFN` | typecheck | A call whose callee is a variable, constant or type |
| `E_ARM_UNKNOWN` | typecheck | A match arm (or or-alternative) whose bare name is declared nowhere; the hint spells the arm the scrutinee's declaration accepts (`case Shape.Circle(<binding>) =>`, `case Shape.Empty =>`, `case Color.Red =>`, `case Door.Open =>`) or lists its arms |
| `E_DUP_TYPE` | typecheck | One type name declared twice |
| `E_NO_MAIN` | typecheck | `run` of a program with no `fn main()` and no `test` block |
| `T044` | typecheck | An operator applied to operands it is not defined on (a string, struct, union, `Result`, … — or a non-bool in `and`/`or`/`not`, or a `*` on anything but a pointer to a type that has values) |
| `E_TYPE_UNRESOLVED` | typecheck | An operand, a field-access receiver, an argument of `println` or `assertEq`, or a value where a type is declared (a binding, an argument, a field, a payload, a `return`, a condition), whose type cannot be determined, where the type decides validity (codegen reports the same code for a field-access receiver with no recorded type) |
| `E_COALESCE_TYPE` | typecheck | A `??` default of a different type than the value it stands in for |
| `E_TRY_CTX` | typecheck | `?` in a function or closure that does not return a Result |
| `E_RETURN_VALUE` | typecheck | `return <value>` in a function or closure with no declared return type, or a bare `return` in one that declares a value |
| `E_EXPR_STMT` | typecheck | An expression statement whose value is discarded |
| `E_UNUSED_RESULT` | typecheck | A `Result` nothing consumes: a must-use call left as a bare statement, a bare `checked(...)`, or a Result bound by a declaration or a `match` arm and never read, or that no path reads before its name is written again or ends; and a value that holds a Result at any depth (`v.map(save)`, a struct with a `Result` field), dropped or never read. The message names the consumers (`?`, `??`, `match`, `.ok`) and the discard spelling `_ = f()` |
| `E_MACHINE_STATE` | typecheck | A machine that no literal put in a state: `Door {}`, a struct literal that leaves its machine out, `S.alloc(arena)` of such a struct, `p?.door` with no `??`, `p?.door.state` (write `(p?.door ?? Door { … }).state`), a template's `mut x: T = 0` |
| `E_ZERO_RESULT` | typecheck | A zero that is or holds a `Result`, which would be an Error that nobody built: a struct literal that leaves such a field out, `S.alloc(arena)` of such a struct, `p?.r` with no `??`, a template's `mut x: T = 0` |
| `E_DISCARD_TYPE` | typecheck | `_ = <expr>` on an expression that is not a `Result` and holds none — `_ =` is the one spelling that discards a Result on purpose, not a general discard |
| `E_UNKNOWN_FLAG` | usage | An argument starting with `-` that is no flag of its command — any command, `graph`/`cert`/`spec`/`mutate`/`fleet` included (the message lists the command's flags, or says it takes none), or a flag given to a command that compiles nothing |
| `E_FLAG_VALUE` | usage | A flag given a value it does not take |
| `E_TRACE_MODE` | usage / syntax | A trace mode the compiler does not implement — in `--trace=<mode>` or in a `trace <mode>` declaration — or a comma list of modes |
| `E_TRACE_TARGET` | semantic | A `trace <mode> <target>` declaration or a `--trace=<mode>:<target>` flag whose target would trace nothing: not a machine for `machines`, not a declaration carrying a contract for `contracts`, a target on `arenas` / `concurrency` / `all`, or (the flag) a colon with no target after it |
| `E_TRACE_FILE` | usage | `--trace-file=<path>` names something that is not a regular file (a FIFO, a socket, a device), a file that cannot be made, or is given to a program that traces nothing |
| `E_EXTRA_ARG` | usage | A positional argument the command has no use for (a second file to `verify`, a fourth to `graph query`) |
| `E_ENV_SWITCH` | usage | A variable that takes a finding away or plants a fault is set (`BLITZ_ABLATE`, `BLITZ_LC_MODEL_SELFTEST`, `BLITZ_STD_MISS`) for a command whose answer is kept or believed, or names no code or fault; from `blitz.sh`, one that picks a part of the suite too, for `rebuild` and `check` (Environment Notes); or `BLITZ_RUN` is neither `driver` nor `shell` |
| `E_API_MODE` | usage | An `api` request whose `mode` is not one `api` implements (the message lists them); answered before any phase runs |
| `IO01` | io | File not found or unreadable |
| `CG01` | codegen | The emitted C could not be written (an emission error carries its own code: `E_FSTRING_ARENA`, `E_MAP_KEY`, …) |
| `B001` | gcc | C backend compile or link failure; the full compiler log ships in `raw` |
| `V001` | verify | Unreachable state |
| `V002` | verify | Deadlock state — of a machine, or a joint state of a `compose` product |
| `V003` | verify | Infinite cycle — of a machine, or a `compose` product |
| `V004` | verify | Compose invariant violated (or compose configuration error: bad param/event/state, theoretical-max overflow) — exit 1 |
| `V004-PARTIAL` | verify | Compose exploration reached `--verify-limit` without finding a violation — not verified: an error in `verify`, `check`, `rosetta` and under `BLITZ_VERIFY_STRICT=1`, a stderr warning in `run` / `test` |
| `V004-BYPASS` | verify | A notice that fails nothing, in every mode: a file that declares a `compose` fires an event it guards on a machine no composition value holds, so the guard does not apply ([STATE_MACHINES.md](STATE_MACHINES.md) "A composition at run time") |
| `L001` | lifetime | Use-after-free: storing shorter-lived data in longer-lived arena |
| `L002` | lifetime | Channel passed to task in arena of longer lifetime (channel would dangle) |
| `L018` | lifetime | A spawned task shares, by pointer, memory freed before its arena is reset or destroyed (another arena's, or a local's), or an Arena is written over its arena while it may run |
| `R001` | runtime | Task did not terminate within its arena's grace period: the program stops at the reset or destroy |
| `R002` | runtime | Channel operation on a channel whose arena has been reset — the handle is a generational registry key, so a stale one is R002 even after the arena's memory is reused. `--trace=concurrency` records each one, at the call that asked (`"refused":"R002"`, below) |

## Structured Concurrency Flags

| Flag | Default | Effect |
|------|---------|--------|
| `--trace=concurrency` | off | Emit one JSON line on stderr per task event — `spawn`, `send`, `recv`, `join`, `cancel` — and per `send` or `recv` the runtime refused; the schema is below |
| `--task-grace-ms=N` | 5000 | Per-arena grace period a reset or destroy waits for its tasks to return; a task still running after it stops the program (R001) |
| `--task-stack-kb=N` | 256 | pthread stack size for each spawned task |

**The concurrency trace.** Every event names the task it is about; the main
thread is task 0. Every event also names the task whose thread recorded it: that
is `task` itself on a `send` or a `recv`, and `by` on a `spawn`, a `join` or a
`cancel`, which are about another task.

| Event | Recorded | Fields |
|-------|----------|--------|
| `{"trace":"concurrency","op":"spawn","task":1,"by":0,"at":"app.blz:22"}` | when the task is registered, before its body can run | `by` — the spawning task; `at` — the `spawn`'s source site, the same `<file>:<line>` an overflow or bounds stop names |
| `{"trace":"concurrency","op":"send","task":1,"channel":1,"seq":1,"bytes":8,"at":"conc.blz:4"}` | when the value is published, inside the channel lock | `task` — the sender; `seq` — the operation's number on that channel (below); `bytes` — what the deep copy of the value wrote into the channel: the value itself plus the heap data copied beside it (below); `at` — the program's line that asked the send, inside a `std/` body the author's call |
| `{"trace":"concurrency","op":"recv","task":0,"channel":1,"seq":2,"bytes":8,"at":"conc.blz:21"}` | when the value is taken, inside the channel lock | `task` — the receiver; `seq` as on a send; `bytes` — the number its send reported for the value it takes; `at` as on a send |
| `{"trace":"concurrency","op":"join","task":1,"by":0}` | after the task's thread is joined, at the reset or destroy of its arena | `by` — the task that reset or destroyed the arena |
| `{"trace":"concurrency","op":"cancel","task":2,"by":0}` | when a reset raises cancellation and the task has not finished — blocked, computing, or not yet started | `by` — the task that reset the arena |
| `{"trace":"concurrency","op":"send","task":0,"channel":null,"refused":"R002","at":"app.blz:31"}` | when a `send` or a `recv` is refused because a reset retired its channel, and returns `Error(TaskError.ChannelRetired, "R002: …")` | `task` — the task that asked; `channel` — the channel's number, or `null` once the reset has freed it (a retired handle then names no channel the trace numbered); `at` — the program's call, the same `<file>:<line>` as a spawn's, never a line of `std/`. It takes no `seq`: nothing happened on the channel. With the trace off nothing of it is compiled: the runtime's machine code at `-O3` is byte for byte what it is without the record |
| `{"trace":"concurrency","op":"error","task":3,"at":"app.blz:22"}` | when a task ends with an `Error` that is not its cancellation, just before the line stderr gets in every build ([SYNTAX.md](SYNTAX.md) "`spawn`") | `at` — the task's `spawn` |
| `{"trace":"concurrency","op":"dropped","task":4,"at":"app.blz:22"}` | when a reset came before the task's first line, so its body never runs | `at` — the task's `spawn`. A `spawn` into an arena that is being reset, or whose thread cannot be created, makes no task: its record says `"task":null` and, in `by`, who spawned |

A task's events therefore read `spawn`, its sends and receives, an `error` if it
failed, then either `join` or `cancel` → `join`, with `dropped` between the two
for a task that never ran — or `cancel` and nothing after it, when the task
does not return within the grace period and R001 stops the program. There is no
way to go on past an overdue task: the reset would hand the memory it is still
reading to the next allocation, and a thread cannot be stopped from outside
while it computes (`pthread_cancel` is deferred to a cancellation point the loop
need never reach). A task obeys a reset by reaching `send`, `recv` or
`Arena.checkCancelled` and returning the Error it gets. An `arena.destroy()`
awaits its tasks before it resets, so its tasks are joined without a `cancel`;
an explicit `arena.reset()` cancels whatever is still running.

**`bytes` is the memory a message moved, not `sizeof(T)`.** A send deep-copies
its value into the channel: the value itself into the queue, and what it points
at — a string's characters, a `Vec`'s elements, a struct's nested data — into
the slot's own storage. `bytes` is the total that copy wrote, read from the
allocator (so it includes a string's terminator and alignment padding): 8 for an
`i64`, 27 for a 10-character string and 1017 for a 1000-character one, 864 and
8064 for a struct holding a `Vec` of 100 and of 1000 `i64`s. The `recv` that
takes a value reports the same number.

**Ids are sequence numbers, not addresses.** A task's and a channel's id count up
from 1 across the whole process and never repeat — an address is handed to the
next spawn as soon as a reset recycles the arena, so it could not tell two tasks
of one trace apart. A program whose spawns happen in one order traces the same
ids on every run, which is what makes two traces diffable.

**No record is written while a runtime lock is held.** An event is *recorded* at
the synchronization point it describes — inside the channel's lock, or the
arena's — and *written* once its thread holds no runtime lock, a moment later.
A write to stderr can block (a pipe whose reader has stopped reading), and a
write made inside the channel's lock would stop every task that uses the
channel; the trace must not be able to do that to the program it observes. The
same holds for every mode: a contract or machine event raised while the runtime
holds a lock, and an arena event for a channel's own storage, are written when
the lock is released. Nothing is dropped, and a stop writes whatever is pending
before its own report.

**There is no clock, and the order of the lines is not the order of events
across tasks.** Two tasks' lines interleave as their writes happen to land: the
line of a `recv` can come before the line of the `send` whose value it took
(measured on fifty tasks sending to one receiver: in 122 of 300 runs). What a
reader may rely on:

- **Within a task, program order.** The records one task's thread made — its
  sends and recvs (`task`), and the spawns, joins and cancels it performed
  (`by`) — are in the order it made them.
- **Around a task, its spawn and its join.** A task's `spawn` line comes before
  every line that task made, and its `join` line after them.
- **Within a channel, `seq`.** Every completed send and recv on a channel takes
  the next number, 1, 2, 3, …, under that channel's lock. Sorting a channel's
  records by `seq` gives the order the operations happened in; values are taken
  in the order they were sent, so the n-th recv took the n-th send.

```bash
# channel 1's operations in the order they happened, whatever order the lines came in
blz run app.blz --trace=concurrency 2>&1 >/dev/null \
  | jq -cs 'map(select(.trace == "concurrency" and .channel == 1)) | sort_by(.seq)[]'
```

Timestamps would add nothing to that order and would make every run's trace
differ. The other trace modes carry none either. This schema
extends the shipped `{"trace":…,"op":…}` shape rather than following the Phase 42
sketch (§11 of the Phase 42 spec, in the research repository), whose
`type` key and `ts` field no other trace mode has.

```bash
blz run app.blz --trace=concurrency 2>&1 >/dev/null | jq -c 'select(.op == "cancel")'
```

## Compiler Arena Sizing

| Flag | Default | Effect |
|------|---------|--------|
| `--arena-mb=N` | 4 | Size of the chunks the compiler's main arena grows by, in megabytes. The arena grows for as long as the program needs, so no program needs more. |
| `--verify-limit=N` | 50000 | Per-`compose`-block budget for product-state exploration (BFS). Hitting it without a violation is `V004-PARTIAL` — a failure in `verify` and `check`, a warning in `run` / `test`. See `verify` section above. |

The flag is parsed in a pre-pass over `argv` against a tiny bootstrap arena (64 KB), so the main arena can be allocated at the requested size before any other parsing happens. A self-compile takes the same memory at `--arena-mb=1` and at `--arena-mb=100`: the size decides how many chunks it takes, not whether it fits.

The flags are applied before `main()` via codegen-emitted `#define BLITZ_DEFAULT_GRACE_MS` and an `__attribute__((constructor))` calling `blitz_set_task_stack_kb`. The same runtime knobs stay accessible from Blitz or C code via `Arena_new_ex(size, grace_ms)` and `blitz_set_task_stack_kb(kb)`.

---

## Build Outputs

| Path | Description |
|------|-------------|
| `build/output.c` | Generated C code from last self-compile |
| `build/blitzc` | The self-hosted Blitz compiler binary |
| `build/blitzc.checkpoint` | Last known-good binary (auto-saved by `rebuild`) |
| `build/programs/<name>` | The last program that `run` built of a file `<name>.blz`; `<name>.exe` is `test`'s. A folder of their own, so that no program's name is a file of the toolchain's |
| `build/user_output.c` | The C of the last `run` |

---

## Containment at run time

Every binary the compiler builds installs its grant before the entry's first line
(R73 C.2; `lib/preamble.h`, "Containment") — `main` right after the runtime
starts, a `test` block in the child process the harness forks for it. On Linux:

- **Landlock** handles every filesystem right the running kernel's ABI knows and
  admits, on each subtree the grant names, the rights the leaves it covers need; a
  program without `net` cannot bind or connect a TCP socket. A write grant's
  directory is made at startup. Grants resolve against the working directory then.
- **seccomp** admits only the system calls the leaves the entry reaches declare,
  plus what every process needs; `socket` only under `net`, no new process
  (`fork`, `execve`) without `proc`, never `io_uring`. A refused call fails with
  `ENOSYS` (an open in a program that opens no file, `EACCES`). A program's own
  `@extern` binding declares its calls by its `performs` row: each effect admits
  what the runtime's leaves of that effect declare (`__BLZ_SC_EFFECT_<effect>`,
  `lib/preamble.h`, checked against them by `tools/lint_contain_leaves.sh`).
- **A program that starts others** (`allow proc exec(...)`, R73 D5): Landlock
  admits executing the programs its `exec(...)` grants name and no other — a pattern's
  subtree, narrowed to the glob by the leaf — each with the loader its file names
  (PT_INTERP), read access to the
  system library directories (`/lib`, `/lib64`, `/usr/lib`, `/usr/lib64`,
  `/etc/ld.so.cache`) and the null device. The programs it starts inherit both
  layers; they may also read and write beneath the `path(...)` grants of the file
  that starts them. So what the program itself starts is exactly what its grants
  name. A granted program that runs others from what it reads (a shell, an
  interpreter) can do more: it may run any code it can read, through the loader or
  from memory, which the kernel does not see as an execution. The program itself keeps its allowlist — no `fork`, no
  `execve`: at startup, after Landlock and before the allowlist, it forks a
  **spawner**, which starts each program a `Command` passes it, with its arguments,
  environment, folder and streams, and hands back a socket that says how it ended
  and takes the signals sent to it. A signal sent to the program's group (a Ctrl-C
  that it catches) does not end the spawner. A seccomp
  filter survives `execve` and can only be narrowed, so the spawner's system-call
  layer is a **denylist** of what the grant rules out for every process — other
  architectures' and x32 numbers, `io_uring`, `socket` without `net` — and the
  report says so: `"children":"landlock+seccomp-denylist"`.

Beneath both, on **every** platform, the std leaf that takes a path or a host judges
it before its system call (R73 §3.5, C.3): a path holding a NUL byte is
refused; a path is matched as it resolves (`.` and `..` taken) against every grant
on the call path, and one a grant narrows is opened beneath the grant's directory
through no link — `openat2(RESOLVE_BENEATH | RESOLVE_NO_SYMLINKS)` on Linux 5.6 and
later, detected at the first call, an `O_NOFOLLOW` walk from the directory's
descriptor elsewhere; a program is matched against the `exec(...)` grants as it is written
and again as the file that it leads to, every link and `..` resolved, and is then started
by its path (so without a kernel layer, a link that changes between the two is not held);
`Net.bind` is judged by the address it binds. So a denial is
the same with or without a kernel layer. A path the leaf or the kernel refuses is an
`Error` naming the grant:
`open 'data/../secret.txt': outside this program's grant (allow fs path("data/**") in main.blz)`,
`open 'data/latest': a symbolic link, which this program's grant does not follow (allow fs path("data/*") in main.blz)`,
`cannot start '/usr/bin/x': it leads to '/opt/y', outside this program's grant (allow proc exec("/usr/bin/**") in main.blz)`,
`open 'data/x\0../k': the path holds a NUL byte, where a system call would stop reading it`.
A call of a leaf whose effect the grant lacks stops the program before the call:
`containment: File.read — the grant of main has no 'fs' (see blz doc main.blz; kernel containment: landlock+seccomp)`.
A program that no `exec(...)` grant on the call path names is refused by the leaf
before anything starts:
`cannot start '/usr/bin/id': outside this program's grant (allow proc exec("/usr/bin/git") in main.blz)`;
one the leaf cannot see, started by a program that was granted, is refused by the kernel,
which a shell reports as status 126. A program that performs `proc` and reaches no
`@exec` leaf starts nothing, and installs the allowlist like any other. A `test` that
cannot have a process of its own where a layer would hold it fails, naming
containment.

- **`BLITZ_CONTAIN_REPORT=<file>`** — each installed grant appends one JSON line:
  `{"entry":"main","kernel":"landlock+seccomp","landlock_abi":10,"syscalls":31}`. The
  `kernel` field is the layer that holds the process (R73 D2):
  `landlock+seccomp`, `landlock`, `seccomp` or `none`, read off the running kernel,
  and `syscalls` the size of its allowlist. A program that starts others adds
  `children`: the layer the programs it starts run under —
  `landlock+seccomp-denylist`, `landlock`, `seccomp-denylist` or `none`. Where
  Landlock holds, it adds `programs`: one entry per `exec(...)` grant, in the
  grant's order, read off the descriptor the kernel's rule is attached to — so
  the file stated is the file admitted. A rule on a file admits it under every
  name it has, so the entry gives `file`, the file it resolves to, when the
  name written is not it (a symlink; `null` when it could not be read), and
  `other_names`, the count of the file's other names, all admitted with it,
  when it has any; a file with one name is `{"exec":"/usr/bin/git"}` alone, and
  a name that named nothing when the program started is `"missing":true`
  (admitting nothing). On Ubuntu 26.04:
  `{"exec":"/usr/bin/cat","file":"/usr/lib/cargo/bin/coreutils/cat","other_names":115}`.
- **`-DBLITZ_UNCONTAINED`** (a C define, given to gcc) builds the same C without the
  kernel half — the non-vacuity row of `test/api_test_contain.sh`, and the column of
  `test/api_test_contain_leaf.sh` that shows the leaf checks alone give the same grid.
- **`-DBLITZ_NO_OPENAT2`** builds the leaf check without `openat2`: every narrowed path
  is resolved by the `O_NOFOLLOW` walk, as on a kernel older than 5.6, macOS or WASI.
- **`-DBLITZ_CONTAIN_AUDIT`** with **`BLITZ_CONTAIN_AUDIT=<file>`** — a refused call
  is recorded (`<pid> <number>`) and answered as the filter would; what
  `tools/contain_syscalls.sh --audit` runs over the suite and the corpus.

---

## Environment Notes

- **GCC is required** on PATH.
- The native compiler binary is `build/blitzc`, rebuilt with `blz rebuild`.
- Run `blz test` after every change to validate nothing is broken.
- **`BLITZ_LC_MODEL=1`** prints on stderr what the lifetime model (`src/lc_model.blz`, R118's memory model with classes over the lowered form) says of the program, which every compile asks it: an `LCMODEL L015` line per reported line of a user function (what a body of std/ or one the compiler emits finds while it runs the program's own code, a key's `_hash` or a destructor, is a line at the program's call of it), an `LCMODEL not-judged` line per function it could not judge (a closure no literal is known for, an unresolved callee, a task that frees, keeps or allocates in its caller's memory or is left on an arena the function made, an unsupported statement, an incomplete body, a callee that is not judged, a cleanup a free runs that has no body, a free of an arena the model has no name for, a free while an object is being built in an arena (an f-string, an `alloc` literal), a copy or an overwrite of a value that holds an `Arena` (`DEBT(lc-model-arena-copy)`); and, at the bounds of `DEBT(lc-model-bounds)`, a table index past 2^20 (a parameter's slot, a member path, a summary's group, an allocation site's parts among them) or a cell past 2^22, more than 62 arena names, a walk that does not settle in 400 rounds, a group that does not settle in 12 past those that gave a member its first summary (from the seventh on a member's summary keeps what it said before, so two rounds that take turns end as one that says both), more than 4,096 cleanups registered at once — "more cleanups registered at once than the model orders" —, a call of a C function that may store in more than 512 cells it holds — "C may store in more memory it holds than the model follows" —, cleanups that free arenas without end, "cleanups of one free that do not settle"); a generic function is judged once per instance the typechecker walked, its type parameters bound, as `<name><<type arguments>>`, with the emitted calls that instance makes (the Show, Equal or Hash helper of the type a parameter is bound to, an invariant's check) lowered as its walk decided them, and a generic struct's invariant checker once per instance of the struct, as `<struct><<type arguments>>__check_invariants`; one the program writes and nothing instantiates is judged as its template is written, with what it calls by its template, and a standard-library template nothing reaches is not judged at all; a function that takes closures is judged once per literals it is handed (`src/vir_clo.blz`), as `<name>@<n>`, and a fused chain as the loop it is (a link its table does not know leaves the chain a call through a closure); a free runs every cleanup the model saw registered on the arena, the last registered first and in every order where two may have been registered in either, and ends the registrations only where it is known to free one arena, in the function or, on every path, in a callee — of an arena a callee reaches through a holder (`h.ar`), the caller decides, where no store of an arena in its memory comes between; a table-driven test's body runs on any one of its rows; a value that holds two or more `Arena`s by value, a local's or a caller's, keeps each in a cell of its own, so a free through one member frees that one; an arena a member was given with the whole value (a call's result whose members are not each one new arena of its own) stays a name of every member, and an object on the heap holds its `Arena`s together (#1386); two branches on one condition are exclusive when nothing in between can change it — the condition reads only scalar locals no `&` takes, no call is handed by an implied address and no closure or task captures, and none of them is stored in between — so a free under `if g` and a read under a later `if not g` are never one path (a body whose walk finds a read after a free is walked again split by what such a condition is known to be, `src/lcm_split.blz`; a body whose split would make more than twice its blocks plus 64 is walked unsplit, which costs precision and no verdict a run contradicts (`DEBT(lc-model-bounds)`), and the verdict line's `split=` and `split_capped=` count the bodies split and those left unsplit by the bound; `BLITZ_LC_MODEL_WHY=1` adds an `LCMODEL split-capped` line naming each of those); each body has two readings from one walk, an exact one that takes two of its caller's cells for two objects and says which, and a whole one that reads two that may be one as one, and a call reads the exact one where each two are two there, else the whole one (or, where that leaves the caller a finding, one that reads as one just the pairs that are one at that call); a finding of the whole reading alone is reported at the calls that hand one object by two names; a free written `unkept(...)` leaves out what a callee kept of that arena in memory the caller owns, and nothing the function itself stores, returns or reads (IDIOMS.md, "The unchecked free"; `unkept=widened` on the verdict line says the arena's handle is left out too, which is for the compiler's own source alone); a body that stores a `*Arena` local twice or more, and still has such a finding, is walked once more split by which arena each of its pointers is to and by the flags that say so, `src/lcm_values.blz`, under the same bound and the same two counts, so in `cur.reset()` after two pointers swap, the arena freed is the one `cur` is to on that path (that walk stands only where it reports nothing; a pointer in a member or in an element, or one a callee chose, is not followed); one that stores none twice is walked so by its flags alone, those that a store beside a free, on every run that passes either, makes tell whether it ran (`a.reset()`, `open = false`, and later `if open`), a number that counts as zero or positive, and where that passes the bound by the flags stored in one block with a free (#1596); where a function, or the block of a binding, ends with the heap's classes leading to a local of it, that is no finding if nothing that runs from there on can follow pointers to the local (`src/lcm_reach.blz`, with the proof: by where the program may put the local's address, what the function and its callees store in what was there before the call, and the types those lead to; an address handed to C or a task, or put in a union or a `Result`, counts as one anything may read, and a local that holds an `Arena` is never so excused); a task runs until a free of exactly its arena that happens on every path — in the function's body, or carried in a callee's summary as a free on every path to its return — so a free on some paths only, or an `@extern`'s assumed reset, joins nothing; and one `LCMODEL verdict ACCEPTED|REJECTED|NOT-JUDGED` line: REJECTED where any function has a report, NOT-JUDGED where a body the runtime runs (`main`, a `test` block) is not judged — a body that reads the summary of one not judged is not judged either, so a function nothing runs, such as one that calls its closure parameter and has no call site, takes no part (#1420) — or, in a program with neither, where any function is not judged. A C function the program declares is read by its declaration alone, whatever its name: its result, and what it stores through its `@writes` operands, may point into anything an operand reaches, an arena it returns may be any it was handed, and what it keeps and frees is what its `@keeps` and `@frees` say, taken at its widest: it reads all its operands and its library's memory reach, at any point of the call, uses every arena its library holds, and, unless it is marked `@writes(none)`, may store any pointer its library holds in any memory an earlier call kept, every `@extern` of the program being one library (IDIOMS.md, "Calling a C library — `@extern`"; #1365). It changes no verdict, no exit code and no emitted C. `BLITZ_LC_MODEL_WHY=1` adds an `LCMODEL why` line per report (the stale entry, the chain of cells to it, the free that made it stale, where it was stored; a report made of what a C function is taken to do ends with the rewrite that is right whatever the C does, #1391; every report names at least the rule that made it, and `tools/lc_model_gate.py` fails on one that names none, #1422); `BLITZ_LC_MODEL_SUM=<function>|ALL` dumps the summaries; `BLITZ_LC_MODEL_COST=1` adds an `LCMODEL cost` line per walk of a function's body, its size (statements, blocks, locals) beside what the walk cost (block passes, rounds, summaries applied, cells, the most local edges a block's state held, milliseconds, and the most kilobytes each of the walk's three arenas held: its tables, its blocks' states, one pass's temporaries), and three `LCMODEL cost-program` lines, the kilobytes in the arena the lowered form and the summaries are kept in before the form is lowered, when the model starts and when it ends; A closer reading of a callee, and a split of a body, is made only for what lies under a finding: `BLITZ_LC_MODEL_ALWAYS=1` makes each one that is asked for. What is found may not hang on the order in which a body's blocks are passed either (`src/lc_order.blz`): `BLITZ_LC_MODEL_ORDER=<n>`, from 1, passes them in one of many orders that say nothing of the body, which is slow, and in a body of hundreds of blocks may end as not settled. `tools/lc_model_gate.py` runs every program a second time with both, in an order of its own, and fails on a line that differs. Nor may anything it says, a reason or a count included, hang on which walk asked for a path or a type first: `BLITZ_LC_MODEL_NUMBERS=down` numbers both the other way, and the gate compares the whole answers of a sample. `BLITZ_LC_MODEL_CHECK=1` makes the model compute, beside each answer it reads from a table it keeps, what the table stands for — at every heap edge between two classes the walk of the whole class graph beside the order's answer, at every type given a new index `Ty_eq` over every type interned, and beside the heap's rows of targets and of sources per class the same edges as one sorted list, compared at every edge, every merge and every recency step, and at the end of every walk one pass more of every block, which must change nothing, each class's member list beside the cells that are in it, and every pass of a block a walk leaves out (one with the entry state and the shared facts its last pass began with, never a return block's), which must be that pass again: every block's entry state, its mark and the exit state compared by content, and every answer a call's memo gives, found again (one that is behind in a pass during which what the blocks share grew is counted as `early`: that block is passed again, and no verdict hangs on it), and the lines a pass of a body reported that none of its blocks' last passes does (a finding of a fact that stopped holding on the way; a stale pointer's store alone may be one, once the heap says that it is stale) — and adds one `LCMODEL check order: edges=… walked=… cycles=… differ=… types: new=… differ=… heap: compared=… differ=… ends: compared=… differ=… classes: compared=… differ=… passes left out: made=… differ=… memo: compared=… differ=… early=… passing lines: … differ=… told by the whole reading alone: … unsaid: …` line (the last two are counts, not differences: findings of a standard-library body that only its whole reading has, and pointers no store of a body that writes `unkept` said the arenas of, taken to be of every one); it changes no verdict and no other line. `blz check` holds the model to execution (the "lifetime model" phases).
- **`BLITZ_VERIFY_STRICT=1`** makes every compilation fail on a composition explored only up to `--verify-limit` (`V004-PARTIAL`), as `blz verify` always does. `blz check` and `blz rosetta` set it; `blz run` and `blz test` without it warn and continue.
- **`BLITZ_ABLATE=<code>[,<code>…]`** keeps the compiler from telling what it finds of those diagnostic codes, and **`BLITZ_LC_MODEL_SELFTEST=<fault>`** plants a fault in its lifetime model, and **`BLITZ_STD_MISS=<function>`** has it leave a function of `std/` out of a program that names it. They are for tests of the compiler: each shows that a check is asked for. An answer reached under one is worth less than it says, and whoever reads it later can't see the variable, so a command says so or refuses with `E_ENV_SWITCH`:
  - `cert`, `cert diff`, `doc`, `spec`, `testgen`, `mutate`, `graph patch`, `graph query`, `graph surface`, `fleet`, `verify --json` and every request to `api` refuse and write nothing; so do `check`, `rebuild`, `recover`, `rosetta`, `regen` and `test` with no file.
  - `verify` tells what it finds, gives no verdict, and exits 1.
  - `run`, `test <file>`, a plain compile, `graph dump` and `pkg` go on and say it once on stderr (`note: switch: …`).
  - A name in the list that is no code (`L15`, or one with a space before it), and a fault that is none, are an error by name.
  - `BLITZ_ABLATE=quiet,<code>…` says nothing of itself and refuses nothing. It is for this repository's own harnesses (`tools/verifier_ablation.py` reads a test's failure as the test asking for the code, so the switch itself must fail none), and quiets no other switch.
  - `rebuild`, `check` and `recover` refuse too with a variable set by which a tool picks the suite's tests or its compiler (`BLITZ_TEST_ONLY`, `BLITZ_TEST_LIST`, `BLITZ_ABLATE_PLAN`, `BLITZ_SUITE_COMPILER`); `BLITZ_TEST_ONLY=<file> blz test` ends by saying that it ran the picked tests alone.
