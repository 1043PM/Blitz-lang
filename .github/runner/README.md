# The self-hosted runner

Every Linux job of `.github/workflows/` runs on
`${{ fromJSON(vars.BLITZ_RUNS_ON || '["ubuntu-latest"]') }}`
(`tools/lint_gate_workflows.sh` W6 holds every workflow to that one spelling):

| `BLITZ_RUNS_ON` (repository variable) | jobs run on |
|---|---|
| unset | GitHub's hosted `ubuntu-latest` |
| `["self-hosted","blitz-local"]` | this runner |

Going from one to the other is a setting, never a pull request:

```bash
gh variable set BLITZ_RUNS_ON -R 1043PM/Blitz-lang --body '["self-hosted","blitz-local"]'
gh variable delete BLITZ_RUNS_ON -R 1043PM/Blitz-lang
```

The `windows-*` and `macos-*` jobs of `stop-chain-platforms.yml` always run on
GitHub's runners: this one is neither platform.

## What it is

| piece | where | what it does |
|---|---|---|
| [`Dockerfile`](Dockerfile) | image `blitz-runner:<version>` | GitHub's runner (official release, SHA-256 checked) in the `ubuntu:26.04` that `ubuntu-latest` is — same gcc package (`15.2.0-16ubuntu1`), so `-Werror` links, the emission record and the memory gates judge what they judged on a hosted runner; every RUN that installs packages refreshes the lists itself, since a cached layer's lists go stale (`tools/lint_gate_workflows.sh` W10) |
| [`entrypoint.sh`](entrypoint.sh) | the container | registers it `--ephemeral`, runs ONE job, exits |
| [`host-loop.sh`](host-loop.sh) | `~/actions-runner/host-loop.sh` | for ever: a registration token (`gh api`), a fresh container, wait for it |
| [`blitz-runner.service`](blitz-runner.service) | `~/.config/systemd/user/` | keeps the loop alive; starts at boot (the user's lingering is on) |
| [`seccomp.json`](seccomp.json) | `~/actions-runner/seccomp.json` | docker 29.10.0's default seccomp profile plus `personality(PER_LINUX\|ADDR_NO_RANDOMIZE)`: `setarch x86_64 -R`, the second address-space layout of the dangling-pointer scan (`dangle-self` phase), which the default refuses |
| [`install.sh`](install.sh) | — | downloads and checks the release, builds the image untagged, checks it (`check_image.sh`), and only then tags it and installs the unit |
| [`check_image.sh`](check_image.sh) | — | every program the jobs invoke is in the image, or installed by its job; fails the install otherwise, and when its probe did not run; writes `image_programs.txt` |
| [`image_programs.txt`](image_programs.txt) | — | the programs the last image check found; `blz check` fails on a program a job gains that is not listed (`tools/lint_gate_workflows.sh` W7) |
| [`image_gh.py`](image_gh.py), [`image_gh.txt`](image_gh.txt) | — | the commands, flags and `--json` fields the image's own `gh` accepts, as the last image check read them; `blz check` fails on a `gh` command a job gains that it would refuse (W9) |
| [`job_programs.py`](job_programs.py) | — | those programs, derived from the workflows: each job on the switch, the scripts it runs, the functions and `case $1` arms they reach |

One job at a time, in a container of its own that is deleted with it: 6 CPUs
(a quota, not a priority), 7 GB of memory with no swap — the memory of the
hosted runner the gates' memory budgets were judged on — 1 GB of `/dev/shm`.

**Heavy slots.** The machine also runs local gates, two at a time at most,
through two lock files (`~/.cache/blitz-heavy-run.sh`). The container gets
those two files, read-only, and `BLITZ_HEAVY_LOCKS` naming them; the first
compiler a job builds (`blitz_gate.sh`, `head_compiler.sh`) waits for one and
the job holds it to its end ([`heavy_slot.sh`](../scripts/heavy_slot.sh)). So
CI never runs beside two local gates. A job that waits prints it, and the wait
counts against its timeout.

**CI goes first.** A lock is not a queue: a local loop that polls as often as
the job does wins as often, and local gates that run back to back could keep
a job waiting past its timeout. So a waiting job also holds a third file,
`/tmp/claude-1000/blitz-heavy-ci-first.lock` (mounted read-only as
`BLITZ_HEAVY_PRIORITY`), and the machine's slot taker takes no slot while it
is locked — `~/.cache/blitz-heavy-run.sh`, which lives outside the
repository, does this before trying its slots:

```bash
W=/tmp/claude-1000/blitz-heavy-ci-first.lock
if [ -e "$W" ] && ! flock -n "$W" true; then sleep 5; continue; fi
```

Measured with scratch locks: both slots held, a job waiting and a local loop
polling every second; when a slot freed, the job took it, and the local loop
took the next. Without the priority file the local loop took it and the job
kept waiting.

**What the image holds.** What the gate exercises is not every program a job
runs: the proof runs never reached the merge train's `land`, whose push needs
`ssh` (git runs `GIT_SSH_COMMAND`), and the first train on the runner passed its
whole gate and then stopped at "ssh: not found". So the list is derived, not
remembered: [`job_programs.py`](job_programs.py) reads every job whose `runs-on`
reads `BLITZ_RUNS_ON`, its `run:` steps and the composite actions it uses, and
follows what they run — repository scripts (entered at the top level, and at
the `case "$1"` arms their callers' literal arguments select), the functions
those reach in their own file and the files they source, the first word of a
variable that holds a command line (`*_COMMAND`, `GIT_SSH`, `CC`). Each program
is then sorted:

| kind | when | absent from the image |
|---|---|---|
| required | a job runs it | `install.sh` fails |
| job | an `apt-get install` of the job itself, in an earlier step or an earlier line of the same step, may provide it | its packages are installed in a scratch container of the image; still absent → `install.sh` fails |
| probed | every file that runs it looks it up first (`command -v`, in a condition or before `&&`) and skips what needs it | reported; those scripts skip what needs it, as on a hosted runner (none of today's — busybox, macOS's `atos` and `otool` — is on `ubuntu-latest` either) |

A lookup runs nothing, so a program a script only looks up (`gawk`, whose path
it then runs through a variable) is not a program here. A lookup before `||`
(`command -v clang || fail …`) asserts the program: that file's uses are
required. Probed is decided **per file**: one guarded lookup makes every use in
that file report-only, so a use elsewhere in it that stops the job without the
program passes the check (`DEBT(runner-image-probe-per-file)`; today each such
use runs only after its probe succeeded).

The derivation cannot see a command built in any other variable
(`$(command -v gawk) --traditional`; the mingw binutils that
`stop-chain-platforms` links onto `PATH` as `x86_64-w64-mingw32-$t` → `$t`,
which the image's own binutils then answer for), a script named only through a
variable, a function called by a computed name, or what a composite action
installs for the job's later steps (its uses there count as required). Such a
program shows up as a job failing on the runner, and belongs in the image.

**When it is checked.** `install.sh` builds the image without a tag and checks
it by its id; the runner's tag `blitz-runner:<version>`, from which
`host-loop.sh` starts every job, moves to it only when the check passes, so a
failed install leaves the next job on the image that passed. A passing check
rewrites [`image_programs.txt`](image_programs.txt) — commit it with the change
that needed it — and `tools/lint_gate_workflows.sh` (in `blz check`) fails on a
program a switched job invokes that the list lacks: a workflow change that adds
one fails its own pull request, not its first job on the runner. The same check
asks the image's `gh` which commands, flags and `--json` fields it accepts, and
keeps the answer in [`image_gh.txt`](image_gh.txt) for W9. The list says
what an image was checked to hold, not what the running one holds; the install
is what checks that.

## Operating it

```bash
.github/runner/install.sh                      # install, or rebuild + restart after a change here
systemctl --user status blitz-runner           # is the loop up
journalctl --user -u blitz-runner -f           # registrations, container exits
systemctl --user stop blitz-runner             # stop (a running job is cancelled)
systemctl --user start blitz-runner
gh api repos/1043PM/Blitz-lang/actions/runners --jq '.runners[] | {name, status, busy}'
```

A stop while a container is registered leaves GitHub's session for it open
for about three minutes; the next container logs `A session for this runner
already exists` and connects by itself once it closes. After a reboot the
loop gets its registration token from the `gh` login, which lives in the
desktop keyring: the runner registers once the owner's session has unlocked
it, and the loop retries every minute until then.

Removing it: `systemctl --user disable --now blitz-runner`, delete
`~/.config/systemd/user/blitz-runner.service` and `~/actions-runner/`,
`docker rmi blitz-runner:<version>`, and — if a container was killed before
its ephemeral registration ended — the runner on GitHub:
`gh api -X DELETE repos/1043PM/Blitz-lang/actions/runners/<id>`. Unset
`BLITZ_RUNS_ON` first, or queued jobs wait for a runner that is gone.

A new runner release: change `RUNNER_VERSION` and `RUNNER_SHA256` in the
Dockerfile (the hash from the release notes) and run `install.sh`. Until
then a runner older than GitHub's newest updates itself at registration,
which is why the image's version is the floor, not the version that runs
(not yet observed here: 2.338.2 was the newest release when this was built).

## Security

This runner is for a private repository without forks, where the code a job runs
is code a collaborator pushed. That code runs as uid 1001 in a container that holds:
the job's checkout and `build/`, the job's own `GITHUB_TOKEN` (scoped by the
workflow's `permissions:`) and the secrets the workflow passes — the merge
train's `land` job alone gets the deploy key, and runs no pull-request code.
It does **not** hold: any host directory (the owner's home, `gh` login, SSH
keys, the other worktrees and checkouts), the docker socket, the registration
token (it reaches the container on stdin; `/proc/1/environ` does not have it).
Each job's container is new, so a job cannot leave anything for the next one
— the train's `test` job, which runs pull-request code, cannot reach the
`land` job after it.

**Never set `BLITZ_RUNS_ON` on a public repository, or on one that allows forks**
(`gh variable delete BLITZ_RUNS_ON -R 1043PM/Blitz-lang` takes it away): a
self-hosted runner runs the code of whoever can open a pull request on it, and
everything below assumes that is a collaborator.

What remains open, plainly:

- **Container root.** `sudo` works inside (the gate-setup action installs its
  toolchain with it, as on a hosted runner). Docker runs without user-namespace
  remapping, so that root is the host's root confined by namespaces, seccomp
  and dropped capabilities; a kernel exploit from a job would be a root
  exploit of the host. User-namespace remapping (`"userns-remap": "default"`
  in `/etc/docker/daemon.json`, root to set) closes it for every container on
  the machine.
- **The network.** A job reaches whatever this machine reaches: the LAN and
  any port a service on the host publishes.
- **The runner's own credentials** (`.credentials`, `.runner`) are readable by
  the job, as on every self-hosted runner. They are those of an ephemeral
  registration, which GitHub ends when the job does.
- **The host side** — `host-loop.sh` — runs as the owner, with the owner's
  `gh` login, to create registration tokens.
