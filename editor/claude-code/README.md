# Blitz for Claude Code

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

A Claude Code plugin that makes an agent productive in Blitz: it writes, runs, tests and
verifies `.blz` programs the way the compiler expects. It is a skill and a hook, and nothing
resident: no MCP server, because a command line costs no context until it is used.

| Part | What it does |
|---|---|
| `skills/blitz/SKILL.md` | The skill `blitz` (`/blitz:blitz`). Claude loads it when a task involves `.blz` files, `blz` commands or a Blitz diagnostic. It sends Claude to the card first, then teaches the loop: `blz run` / `blz test`, read the coded diagnostic and its `hint:`, look its code up in the idioms, fix, `blz verify`, `blz cert`. |
| `hooks/` | After Claude writes or edits a `.blz` file, `blz verify` runs on it (no C compiler; tens of milliseconds). It prints nothing when the file verifies; when it does not, Claude sees the diagnostics beside its edit. With no `blz` on PATH it does nothing. |

The plugin carries no documentation. The skill reads it from the compiler the user has: `blz
home` prints the checkout or install `blz` runs from, and a release carries `llms.txt` and every
document it links (`docs/ai/CARD.md`, `IDIOMS.md`, `STDLIB.md`, `CLI.md`, …) at the paths a
checkout has them (`tools/release_tarball.sh`). So the card Claude reads is the card of the
compiler that answers it, whichever release is installed, and in a checkout it is the
checkout's own.

## Install

From GitHub (the repository is a plugin marketplace, `.claude-plugin/marketplace.json`):

```
/plugin marketplace add 1043PM/Blitz-lang
/plugin install blitz@blitz-lang
```

The same from a shell: `claude plugin marketplace add 1043PM/Blitz-lang`, then
`claude plugin install blitz@blitz-lang`. Add `--sparse .claude-plugin editor/claude-code`
to the shell form to fetch only those directories instead of the whole repository.

From a clone (no network, or to try a change):

```
/plugin marketplace add /path/to/blitz
/plugin install blitz@blitz-lang
```

or, for one session, `claude --plugin-dir /path/to/blitz/editor/claude-code`.

The skill and the hook need `blz` on PATH:
`curl -fsSL https://raw.githubusercontent.com/1043PM/Blitz-lang/master/install.sh | sh`
(see the repository README, Install). The skill says so when it is missing.

## Changing the plugin

- A document the skill names is read as `docs/ai/<NAME>.md` under `blz home`, so it must be one
  a release carries: one `llms.txt` links.
- `test/api_test_claude_plugin.sh` (in the suite) holds the manifests, the hook configuration
  and the skill's frontmatter to Claude Code's documented schema, checks that every document
  the skill names exists and is in the release tarball (`tools/release_tarball.sh --docs`) and
  every `blz` command it names is documented, and runs the hook. Claude Code's own validator is
  the authority; run it when a manifest changes:

  ```
  claude plugin validate editor/claude-code
  claude plugin validate .
  ```

  It warns that `plugin.json` has no `version`, on purpose: a `version` keeps every user on
  their cached copy until the string changes, while without one Claude Code versions the plugin
  by its commit, so a change to the skill reaches users with the marketplace's next update.
