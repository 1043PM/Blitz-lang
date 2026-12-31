#!/usr/bin/env bash
# gr8-remind.sh — Claude Code PostToolUse hook (Edit|Write).
#
# WHY
#   The commit gate (tools/hooks/commit-msg) asks Golden Rule #8's four
#   questions at the END, when the patch is already written — and a session that
#   never commits is never asked at all. This closes that window: the questions
#   land the FIRST time a session edits compiler, stdlib or runtime source,
#   which is when the shortcut is still a decision rather than a diff.
#
#   It is the WEAKEST of the three layers on purpose. It only reaches Claude
#   Code (agy, hermes and the fleet workers never see it), and it cannot check
#   that an answer is true — it puts the questions in front of the author. The
#   git hook is what covers everyone, at the moment the work becomes permanent.
#
# ONCE PER SESSION
#   Keyed on the session id from the hook payload. Without this it fires on
#   every edit — fifty times in a long turn, which trains the reader to skip it.
#
# CONTRACT
#   stdin : the PostToolUse payload  {session_id, tool_input:{file_path}, …}
#   stdout: {"hookSpecificOutput":{"hookEventName":"PostToolUse",
#            "additionalContext":"…"}}  — or nothing at all
#   Always exits 0. A reminder must never be able to fail an edit.

set -u

PAYLOAD="$(cat)"

# jq is used everywhere else in this repo's tooling; if it is missing, stay
# silent rather than emitting malformed JSON at the harness.
command -v jq >/dev/null 2>&1 || exit 0

FILE="$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.file_path // .tool_response.filePath // empty' 2>/dev/null || true)"
[ -n "$FILE" ] || exit 0

# Compiler source, stdlib, or the C runtime — the files whose behaviour the rule
# is about. tools/ and test/ are deliberately out: the commit gate covers them,
# and a test edit is not where an ad-hoc fix is authored.
grep -qE '(^|/)(src|std|lib)/[^/]+\.(blz|h)$' <<< "$FILE" || exit 0

SESSION="$(printf '%s' "$PAYLOAD" | jq -r '.session_id // "nosession"' 2>/dev/null || echo nosession)"
SENTINEL="${TMPDIR:-/tmp}/blitz-gr8-${SESSION//[^A-Za-z0-9_-]/_}"
[ -e "$SENTINEL" ] && exit 0
: > "$SENTINEL" 2>/dev/null || true

# The rules Claude Code loads by path are the ones of the directory the session
# started in. A session started elsewhere that edits this checkout gets none, so
# the first edit names the file, by the path of the checkout it edited.
ROOT="${FILE%/*/*}"
RULES=""
[ -f "$ROOT/.claude/rules/compiler.md" ] && RULES="Not in your context yet? Read $ROOT/.claude/rules/compiler.md now (and compiler-src.md beside it for src/): the loop, the FFI recipe, what each gate rejects, which skill to read first.
"

jq -n --arg rules "$RULES" --arg ctx 'Golden Rule #8 (CLAUDE.md) — you are editing compiler, stdlib or runtime source. Before this change is done, answer, in your reply and in the commit body:
  1. WHAT IS THE PROBLEM? The defect itself, not the symptom that surfaced it.
  2. WHAT RULE DOES THE FIX IMPLEMENT? One sentence. If it has to name a specific case to stay true, it is ad-hoc.
  3. WHY IS THAT RIGHT, AND WHERE WOULD IT BE WRONG? Name the next input of the same shape: one more call site, one more spelling, one more type, one past the array size. Say what you measured; a green `blz check` is not a measurement of this.
  4. RULE OR PATCH? The commit needs `Fix-shape: rule` or `Fix-shape: patch DEBT(<slug>)` — the commit-msg hook rejects the commit without it.
Banned outright: a fixed cap with a silent skip, a hardcoded name list where the property is derivable, emitting something plausible when resolution failed, a declaration nothing implements, and making the check pass instead of the code right.' \
  '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: ($rules + $ctx)}}'
