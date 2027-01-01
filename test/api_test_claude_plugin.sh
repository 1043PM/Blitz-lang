#!/usr/bin/env bash
# The Claude Code plugin (#18) is what Claude Code's documented schema accepts,
# and its hook does what its skill says it does.
#
#   .claude-plugin/marketplace.json   the repository is a marketplace: `name`,
#       `owner.name`, `plugins[]` with `name` + a `./` source inside the tree
#       whose plugin.json has the same name; no key the schema does not define
#   editor/claude-code/.claude-plugin/plugin.json   `name` kebab-case and not a
#       name Claude Code reserves; no key the schema does not define; a component
#       path starts with `./`, stays in the plugin and exists
#   hooks/hooks.json   a top-level `hooks` object of known events, each hook a
#       `command` whose script — `"${CLAUDE_PLUGIN_ROOT}"` quoted — is an
#       executable file of the plugin
#   skills/<name>/SKILL.md   frontmatter with `name` (= the directory) and a
#       `description` inside the listing's 1,536 characters, only documented
#       keys; every file it links or names under ${CLAUDE_SKILL_DIR} exists; every
#       `docs/ai/<NAME>.md` it names — read under `blz home`, the checkout or install
#       the compiler runs from — exists here AND is one of the documents a release
#       carries (tools/release_tarball.sh --docs); every `blz <command>` it shows
#       has a heading in docs/ai/CLI.md
#   the hook   a .blz file that does not verify → exit 2, the code on stderr; one
#       that verifies, a non-.blz file, a file that is gone, and no `blz` on
#       PATH → exit 0 and nothing printed
#
# `claude plugin validate` is the authoritative check and is not on a CI runner;
# this test holds the tree to the documented schema
# (code.claude.com/docs/en/plugins/manifest-reference, …/marketplace-reference,
# …/skills, …/hooks), and `claude plugin validate editor/claude-code` and `.`
# are run by hand when the plugin changes (editor/claude-code/README.md).
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_claude_plugin.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

# ── The manifests and the skill, against the documented schema ──────────────
cat > "$TMP/schema.py" <<'PY'
import json, os, re, sys
from pathlib import Path

repo = Path(sys.argv[1])
shipped = set(Path(sys.argv[2]).read_text().split())   # tools/release_tarball.sh --docs
bad = []
def err(msg): bad.append(msg)

def load(p):
    try:
        v = json.loads(p.read_text())
    except FileNotFoundError:
        err(f"{p.relative_to(repo)} does not exist"); return None
    except json.JSONDecodeError as e:
        err(f"{p.relative_to(repo)}: invalid JSON: {e}"); return None
    if not isinstance(v, dict):
        err(f"{p.relative_to(repo)}: not a JSON object"); return None
    return v

ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")          # a plugin id part
KEBAB = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
RESERVED_PREFIX = ("claude-", "anthropic-", "anthropics-", "cc-plugin-")
RESERVED = {"claude", "anthropic", "anthropics", "claude-code", "claude-mods"}

def unknown(obj, known, where):
    for k in obj:
        if k not in known:
            err(f"{where}: '{k}' is not a field the schema defines")

def inside(root, rel, where, want_dir=None):
    if not isinstance(rel, str) or not rel.startswith("./"):
        err(f"{where}: path {rel!r} must start with './'"); return None
    if ".." in Path(rel).parts or "\\" in rel:
        err(f"{where}: path {rel!r} leaves its root"); return None
    p = (root / rel).resolve()
    if root.resolve() not in (p, *p.parents):
        err(f"{where}: path {rel!r} leaves its root"); return None
    if not p.exists():
        err(f"{where}: path {rel!r} does not exist"); return None
    if want_dir is True and not p.is_dir():
        err(f"{where}: {rel!r} is not a directory")
    return p

# plugin.json fields (manifest-reference "Fields"), and the marketplace entry's own
PLUGIN_FIELDS = {"$schema", "name", "displayName", "version", "description", "author",
    "homepage", "repository", "license", "keywords", "metadata", "icon", "documentationUrl",
    "supportUrl", "privacyPolicyUrl", "termsOfServiceUrl", "defaultEnabled", "dependencies",
    "settings", "userConfig", "types", "channels", "skills", "commands", "agents", "hooks",
    "mcpServers", "lspServers", "outputStyles", "workflows", "experimental"}
LISTING_ONLY = {"icon", "documentationUrl", "supportUrl", "privacyPolicyUrl", "termsOfServiceUrl"}
ENTRY_FIELDS = (PLUGIN_FIELDS - LISTING_ONLY) | {"source", "category", "tags", "strict",
    "relevance", "headers", "headersHelper"}
MARKET_FIELDS = {"$schema", "name", "owner", "plugins", "description", "version", "metadata",
    "forceRemoveDeletedPlugins", "allowCrossMarketplaceDependenciesOn", "renames"}
PATH_KEYS = {"skills", "commands", "agents", "outputStyles", "workflows"}

# ── marketplace.json ──
mp_path = repo / ".claude-plugin/marketplace.json"
mp = load(mp_path)
plugins = []
if mp is not None:
    unknown(mp, MARKET_FIELDS, "marketplace.json")
    if not isinstance(mp.get("name"), str) or not ID.match(mp["name"]) or ".." in mp["name"]:
        err(f"marketplace.json: name {mp.get('name')!r} is not letters, digits, '.', '_', '-' starting alphanumeric")
    elif mp["name"].lower().startswith(("claude", "anthropic")):
        err(f"marketplace.json: name {mp['name']!r} reads as an official marketplace")
    owner = mp.get("owner")
    if not isinstance(owner, dict) or not isinstance(owner.get("name"), str) or not owner["name"].strip():
        err("marketplace.json: owner.name is required")
    if not isinstance(mp.get("description"), str) or not mp["description"]:
        err("marketplace.json: no description (claude plugin validate warns)")
    plugins = mp.get("plugins")
    if not isinstance(plugins, list) or not plugins:
        err("marketplace.json: plugins must be a non-empty array"); plugins = []
    seen = set()
    for i, e in enumerate(plugins):
        where = f"marketplace.json plugins[{i}]"
        if not isinstance(e, dict):
            err(f"{where}: not an object"); continue
        unknown(e, ENTRY_FIELDS, where)
        n = e.get("name")
        if not isinstance(n, str) or not ID.match(n):
            err(f"{where}: name {n!r} is not a valid plugin id part")
        if n in seen:
            err(f"{where}: duplicate plugin name {n!r}")
        seen.add(n)
        src = e.get("source")
        if not isinstance(src, str):
            err(f"{where}: source must be a './' path into this repository"); continue
        pdir = inside(repo, src, where, want_dir=True)
        if pdir is None:
            continue
        pj = load(pdir / ".claude-plugin/plugin.json")
        if pj is not None and pj.get("name") != n:
            err(f"{where}: entry name {n!r} differs from its plugin.json name {pj.get('name')!r}")

# ── each plugin the marketplace lists ──
for e in plugins:
    if not isinstance(e, dict) or not isinstance(e.get("source"), str):
        continue
    root = (repo / e["source"]).resolve()
    if not root.is_dir():
        continue
    rel = root.relative_to(repo)
    pj = load(root / ".claude-plugin/plugin.json")
    if pj is None:
        continue
    where = f"{rel}/.claude-plugin/plugin.json"
    unknown(pj, PLUGIN_FIELDS, where)
    n = pj.get("name")
    if not isinstance(n, str) or not KEBAB.match(n):
        err(f"{where}: name {n!r} is not kebab-case")
    elif n in RESERVED or n.startswith(RESERVED_PREFIX):
        err(f"{where}: name {n!r} is reserved by Claude Code")
    for k in ("description",):
        if not isinstance(pj.get(k), str) or not pj[k]:
            err(f"{where}: no {k} (claude plugin validate warns)")
    a = pj.get("author")
    if a is not None and (not isinstance(a, dict) or not isinstance(a.get("name"), str) or not a["name"]):
        err(f"{where}: author.name is required when author is set")
    h = pj.get("homepage")
    if h is not None and not (isinstance(h, str) and re.match(r"^https?://[^\s/]+", h)):
        err(f"{where}: homepage {h!r} does not parse as a URL")
    for k in PATH_KEYS & set(pj):
        for p in (pj[k] if isinstance(pj[k], list) else [pj[k]]):
            if isinstance(p, str):
                inside(root, p, f"{where} {k}")
    if (root / "CLAUDE.md").exists():
        err(f"{rel}/CLAUDE.md is not loaded as context (claude plugin validate warns): put it in a skill")

    # hooks/hooks.json
    hj = root / "hooks/hooks.json"
    if hj.exists():
        EVENTS = {"PreToolUse", "PostToolUse", "PostToolUseFailure", "Notification",
                  "UserPromptSubmit", "Stop", "SubagentStart", "SubagentStop", "SessionStart",
                  "SessionEnd", "PreCompact", "PermissionRequest"}
        h = load(hj)
        if h is not None:
            if set(h) != {"hooks"} or not isinstance(h["hooks"], dict):
                err(f"{rel}/hooks/hooks.json: the event map must sit under one top-level 'hooks' key")
            else:
                for ev, groups in h["hooks"].items():
                    if ev not in EVENTS:
                        err(f"{rel}/hooks/hooks.json: unknown event {ev!r}")
                    for g in groups if isinstance(groups, list) else [None]:
                        if not isinstance(g, dict) or not isinstance(g.get("hooks"), list):
                            err(f"{rel}/hooks/hooks.json {ev}: a matcher group needs a 'hooks' array"); continue
                        for hk in g["hooks"]:
                            if hk.get("type") != "command" or not isinstance(hk.get("command"), str):
                                err(f"{rel}/hooks/hooks.json {ev}: a hook must be type 'command' with a 'command'"); continue
                            c = hk["command"]
                            if "${CLAUDE_PLUGIN_ROOT}" in c and '"${CLAUDE_PLUGIN_ROOT}"' not in c:
                                err(f"{rel}/hooks/hooks.json {ev}: quote \"${{CLAUDE_PLUGIN_ROOT}}\" in a shell-form command")
                            m = re.match(r'^"\$\{CLAUDE_PLUGIN_ROOT\}"(/\S+)', c)
                            if m:
                                s = root / m.group(1).lstrip("/")
                                if not s.is_file() or not os.access(s, os.X_OK):
                                    err(f"{rel}/hooks/hooks.json {ev}: {m.group(1)} is not an executable file of the plugin")

    # skills/<name>/SKILL.md
    SKILL_KEYS = {"name", "description", "when_to_use", "argument-hint", "arguments",
        "disable-model-invocation", "user-invocable", "allowed-tools", "disallowed-tools",
        "model", "effort", "context", "agent", "background", "hooks", "paths", "shell",
        "metadata", "license", "compatibility"}
    skills = sorted((root / "skills").glob("*/SKILL.md"))
    if not skills:
        err(f"{rel}/skills has no <name>/SKILL.md")
    cli = (repo / "docs/ai/CLI.md").read_text()
    for s in skills:
        srel = s.relative_to(repo)
        text = s.read_text()
        m = re.match(r"^---\n(.*?)\n---\n", text, re.S)
        if not m:
            err(f"{srel}: no YAML frontmatter between '---' lines"); continue
        fm = {}
        for line in m.group(1).splitlines():
            km = re.match(r"^([A-Za-z_-]+):\s*(.*)$", line)
            if km:
                fm[km.group(1)] = km.group(2).strip()
            elif line.strip() and not line.startswith((" ", "\t", "-")):
                err(f"{srel}: frontmatter line {line!r} is not 'key: value'")
        unknown(fm, SKILL_KEYS, f"{srel} frontmatter")
        if fm.get("name") != s.parent.name or not re.match(r"^[a-z0-9-]{1,64}$", fm.get("name", "")):
            err(f"{srel}: name {fm.get('name')!r} must be the directory's name, lowercase letters, digits and '-'")
        d = fm.get("description", "")
        if not d:
            err(f"{srel}: no description — Claude decides when to use the skill from it")
        if len(d) + len(fm.get("when_to_use", "")) > 1536:
            err(f"{srel}: description + when_to_use is {len(d) + len(fm.get('when_to_use', ''))} characters, over the listing's 1,536")
        body = text[m.end():]
        prose = re.sub(r"```.*?```", "", body, flags=re.S)
        for t in re.findall(r"\]\(([^)\s]+)\)", prose):
            if re.match(r"^[a-z]+:", t) or t.startswith("#"):
                continue
            if not (s.parent / t.split("#")[0]).exists():
                err(f"{srel}: links {t}, which is not in the skill")
        # the documents it reads under `blz home`: in the tree, and in every release
        for d in sorted(set(re.findall(r"\bdocs/ai/[A-Za-z0-9_./-]+\.md\b", body))):
            if not (repo / d).is_file():
                err(f"{srel}: names {d}, which does not exist")
            elif d not in shipped:
                err(f"{srel}: names {d}, which is not in the release tarball (tools/release_tarball.sh --docs): an installed blz would not have it")
        for var, base in (("CLAUDE_SKILL_DIR", s.parent), ("CLAUDE_PLUGIN_ROOT", root)):
            for t in re.findall(r"\$\{" + var + r"\}/([^\s`)]+)", body):
                if not (base / t).exists():
                    err(f"{srel}: names ${{{var}}}/{t}, which does not exist")
        # the S4 rule of tools/lint_llms_txt.sh: the words after `blz` up to the first
        # argument (a path, a <placeholder>, a flag) name a command with a CLI.md heading
        for span in re.findall(r"`blz ([^`]+)`", body):
            words = []
            for w in span.split():
                if re.search(r"[.</]", w) or (w.startswith("-") and words):
                    break
                words.append(w)
            cmd = " ".join(words)
            if cmd and not re.search(r"^#{2,4} .*`" + re.escape(cmd) + r"[` ]", cli, re.M):
                err(f"{srel}: `blz {cmd}` has no heading in docs/ai/CLI.md")

for b in bad:
    print(b)
sys.exit(1 if bad else 0)
PY
"$REPO/tools/release_tarball.sh" --docs > "$TMP/shipped" || fail "tools/release_tarball.sh --docs failed"
# EVIDENCE(source-needs): a test of the suite runs python3
# EVIDENCE(contrib-needs): a test of the suite runs python3
python3 "$TMP/schema.py" "$REPO" "$TMP/shipped" > "$TMP/schema.out" 2>&1 \
    || fail "the plugin does not match Claude Code's schema" "$(cat "$TMP/schema.out")"

# ── The schema check fails when the schema is broken (so a pass means something)
mutate() {   # <name> <python mutation of the copied tree at $1> <text the failure names>
    rm -rf "$TMP/m"; mkdir -p "$TMP/m/docs/ai"
    cp -r "$REPO/.claude-plugin" "$TMP/m/"; mkdir -p "$TMP/m/editor"
    cp -r "$REPO/editor/claude-code" "$TMP/m/editor/"; cp "$REPO"/docs/ai/*.md "$TMP/m/docs/ai/"
    python3 -c "$2" "$TMP/m"
    if python3 "$TMP/schema.py" "$TMP/m" "$TMP/shipped" > "$TMP/m.out" 2>&1; then
        fail "mutation '$1' passed the schema check"
    fi
    grep -qF "$3" "$TMP/m.out" || fail "mutation '$1' failed without naming '$3'" "$(cat "$TMP/m.out")"
}
J='import json,sys; from pathlib import Path; r=Path(sys.argv[1]); '
# EVIDENCE(plugin-marketplace): the marketplace file at the root is what the documented schema accepts, and each mutation of it fails
mutate entry-name "${J}p=r/'.claude-plugin/marketplace.json'; d=json.loads(p.read_text()); d['plugins'][0]['name']='other'; p.write_text(json.dumps(d))" "differs from its plugin.json name"
mutate source-dotdot "${J}p=r/'.claude-plugin/marketplace.json'; d=json.loads(p.read_text()); d['plugins'][0]['source']='./editor/../editor/claude-code'; p.write_text(json.dumps(d))" "leaves its root"
mutate no-owner "${J}p=r/'.claude-plugin/marketplace.json'; d=json.loads(p.read_text()); del d['owner']; p.write_text(json.dumps(d))" "owner.name is required"
mutate reserved-name "${J}[ (p.write_text(json.dumps(dict(json.loads(p.read_text()), name='claude-blitz')))) for p in [r/'editor/claude-code/.claude-plugin/plugin.json'] ]; p=r/'.claude-plugin/marketplace.json'; d=json.loads(p.read_text()); d['plugins'][0]['name']='claude-blitz'; p.write_text(json.dumps(d))" "is reserved"
mutate unknown-key "${J}p=r/'editor/claude-code/.claude-plugin/plugin.json'; d=json.loads(p.read_text()); d['skill']='./skills'; p.write_text(json.dumps(d))" "'skill' is not a field"
mutate no-description "${J}p=r/'editor/claude-code/skills/blitz/SKILL.md'; t=p.read_text(); p.write_text('\n'.join(l for l in t.split('\n') if not l.startswith('description:')))" "no description"
mutate missing-doc "${J}p=r/'editor/claude-code/skills/blitz/SKILL.md'; p.write_text(p.read_text().replace('docs/ai/STDLIB.md', 'docs/ai/STDLIBS.md'))" "names docs/ai/STDLIBS.md, which does not exist"
mutate unshipped-doc "${J}p=r/'editor/claude-code/skills/blitz/SKILL.md'; p.write_text(p.read_text().replace('docs/ai/STDLIB.md', 'docs/ai/ROADMAP.md'))" "not in the release tarball"
mutate unknown-command "${J}p=r/'editor/claude-code/skills/blitz/SKILL.md'; p.write_text(p.read_text().replace('\`blz verify app.blz\`', '\`blz verifyy app.blz\`', 1))" "\`blz verifyy\` has no heading"
mutate hook-script "${J}(r/'editor/claude-code/hooks/verify_blz.sh').unlink()" "is not an executable file"
mutate hook-wrapper "${J}p=r/'editor/claude-code/hooks/hooks.json'; d=json.loads(p.read_text()); p.write_text(json.dumps(d['hooks']))" "one top-level 'hooks' key"

# ── The hook ─────────────────────────────────────────────────────────────────
# EVIDENCE(plugin-gives): the hook runs blz verify on a .blz file that was edited and on no other file, and the skill is checked against the plugin schema above
HOOK="$REPO/editor/claude-code/hooks/verify_blz.sh"
mkdir -p "$TMP/bin" "$TMP/nobin" "$TMP/w"
cat > "$TMP/bin/blz" <<EOF
#!/bin/sh
# \`blz verify <file>\` is \`blitzc verify <file>\` (blitz.sh); the compiler under test
[ "\$1" = verify ] || { echo "the hook ran blz \$1, not blz verify" >&2; exit 99; }
shift
BLITZ_HOME="$REPO" exec "$BLITZC" verify "\$@"
EOF
chmod +x "$TMP/bin/blz"
cat > "$TMP/w/good.blz" <<'EOF'
fn main()
    println(1)
end
EOF
cat > "$TMP/w/bad.blz" <<'EOF'
fn main()
    let x = 3
    println(x)
end
EOF
printf 'not blitz\n' > "$TMP/w/notes.txt"
# hook <name> <PATH> <file_path> → $TMP/<name>.err, status in RC
hook() {
    local json
    json=$(printf '{"session_id":"t","hook_event_name":"PostToolUse","tool_name":"Edit","tool_input":{"file_path":"%s","old_string":"a \\"file_path\\": \\"x.blz\\"","new_string":"b"},"tool_response":{"filePath":"%s"}}' "$3" "$3")
    RC=0
    (cd "$TMP/w" && printf '%s' "$json" | PATH="$2" "$HOOK" > "$TMP/$1.out" 2> "$TMP/$1.err") || RC=$?
}
SYS="/usr/bin:/bin"
hook bad "$TMP/bin:$SYS" "$TMP/w/bad.blz"
[ "$RC" -eq 2 ] || fail "a .blz file that does not verify: the hook exited $RC, not 2" "$(cat "$TMP/bad.err")"
grep -qF "E_LET" "$TMP/bad.err" || fail "the hook's stderr does not carry the diagnostic's code" "$(cat "$TMP/bad.err")"
grep -qF "bad.blz:2" "$TMP/bad.err" || fail "the hook's stderr does not name the line" "$(cat "$TMP/bad.err")"
for c in "good:$TMP/w/good.blz:$TMP/bin:$SYS" "txt:$TMP/w/notes.txt:$TMP/bin:$SYS" \
            "gone:$TMP/w/gone.blz:$TMP/bin:$SYS" "nopath:$TMP/w/bad.blz:$TMP/nobin:$SYS"; do
    name=${c%%:*}; rest=${c#*:}; file=${rest%%:*}; path=${rest#*:}
    hook "$name" "$path" "$file"
    [ "$RC" -eq 0 ] || fail "hook case '$name' exited $RC, not 0" "$(cat "$TMP/$name.err")"
    [ ! -s "$TMP/$name.out" ] && [ ! -s "$TMP/$name.err" ] \
        || fail "hook case '$name' printed something; a passing hook must cost no context" "$(cat "$TMP/$name.out" "$TMP/$name.err")"
done

echo "PASS: the Claude Code plugin matches the documented schema (11 mutations each fail) and its hook answers only a .blz file that does not verify"
