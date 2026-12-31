#!/usr/bin/env bash
#
# NO HAND-WRITTEN COPY OF THE COMMAND SURFACE NAMES LESS THAN THE DISPATCH.
#
# WHY. `blz help` is what an agent asks to learn what it can do, and its text is
# written by hand in bin/blz — a third copy of the command surface, beside
# docs/ai/CLI.md and CLAUDE.md's Commands block, that nothing held to the
# dispatch. It drifted: `cert`, `cert diff`, `spec`, `mutate`, `graph surface`,
# `api`, `rosetta` and `lint-stdlib` were accepted and absent, and `graph query`
# listed five of its seven verbs. A help that names less than exists is read as
# the whole surface, so the missing commands were simply not used. CLAUDE.md's
# Commands block — the copy every agent session loads — drifted the same way,
# and so did docs/ai/CLI.md's list of what `check` runs, against the phases its
# own timing summary prints.
#
# WHAT. The commands and verbs are read off the code that dispatches them, and
# the help is checked against them in both directions:
#   H1  every command blitz.sh dispatches (tools/blitz_commands.sh — the scan
#       test/api_test_tree_cwd.sh classifies too) and every command bin/blz
#       handles itself is the head of a help entry;
#   H2  every verb a command's dispatcher compares its verb word against
#       (VERB_SCANS below) is named: as the head `<command> <verb>`, or in a
#       `verbs:` line under the entry headed `<command>`;
#   H3  every head and every listed verb is one the dispatch accepts — a help
#       entry for a command that was renamed or removed fails too;
#   H4  every command a docs/ai/CLI.md heading documents (`### \`cert\` — …`)
#       is one the dispatch accepts, so the reference cannot describe a
#       command `blz` refuses (`blz api` used to);
#   H5  every dispatched command is classified below: its verbs are scanned,
#       or it has none, or they are an internal protocol — so the NEXT command
#       with verbs cannot join without its verbs reaching H2;
#   H6  docs/ai/CLI.md's `check` section names, as bullets `- **<label>** …`,
#       exactly the phases blitz.sh's `check` times (check_phases below — the
#       labels of its Timing table), in the order it runs them.
# H1-H3 hold twice: over `blz help`, and over CLAUDE.md's Commands block
# (claude_entries below), which leaves out only an internal protocol.
# A help entry is a line indented by two spaces; its head is the text up to the
# first run of two spaces, split on ` | ` into alternatives, each read up to its
# first argument (a word starting with `<` `[` or `-`, or naming a file).
# A bin/blz arm that never exits 0 is a refusal (`uninstall`, which names its
# replacement), not a command, and is not required in the help.
#
# NON-VACUITY. Every scan must find something (a dispatch the scan stopped
# reading fails loudly instead of requiring nothing), and `--self-test` damages
# copies of blitz.sh, bin/blz, the dispatchers, CLI.md and CLAUDE.md — a help or
# CLAUDE.md line dropped, a dispatch arm added in each of blitz.sh's two shapes,
# a verb added, a stale entry, a documented command nothing dispatches, a check
# phase added in each of its two shapes, dropped, invented or reordered — and
# requires each to fail naming what it broke.
#
# Usage:
#   tools/lint_blz_help.sh [repo-root]
#   tools/lint_blz_help.sh --self-test
set -euo pipefail

# command path | src/ file | the function that dispatches its verb | the value
# compared with `.eq("<verb>")` there (an ERE).
VERB_SCANS=(
    "graph|main.blz|main|cmd2"
    "graph|graph.blz|Graph_main|sub"
    "graph query|graph_query.blz|GraphQuery_main|verb"
    "spec|spec_cli.blz|SpecLock_main|verb"
    "cert|cert.blz|Cert_main|OS\\.getArg\\(arena, 2\\)"
)
# Dispatched commands that take no verb word.
NO_VERBS="run test verify testgen doc api mutate fleet rebuild recover check lint-docs lint-preamble lint-stdlib rosetta regen install add remove registry-add keygen publish version --version"
# Dispatched commands whose verbs are an internal protocol, not a user surface:
# `pkg` is the compiler's half of the `install` driver loop. `blz help` names
# them, as internal; CLAUDE.md's Commands block need not. `units-runtime` is what
# `rebuild` and `blz link` ask of the engine: it has no verbs, and nobody types it.
INTERNAL_VERBS="pkg units-runtime"

# verbs_of <src-dir> <path>: the verbs every scan of <path> finds, one per line.
verbs_of() {
    local src="$1" path="$2" row p file fn val
    for row in "${VERB_SCANS[@]}"; do
        IFS='|' read -r p file fn val <<< "$row"
        [ "$p" = "$path" ] || continue
        awk -v fn="$fn" '$0 ~ "^(pub )?fn " fn "\\(" { on = 1 } on { print } on && /^end/ { exit }' "$src/$file" \
            | grep -oE "${val}\\.eq\\(\"[a-z][a-z0-9-]*\"\\)" | sed -E 's/.*\.eq\("([^"]+)"\)/\1/' || true
    done | sort -u
}

# The head of an entry: an alternative read up to its first argument (a word
# starting with `<` `[` or `-`, or naming a file), without a leading `blz `.
AWK_PATH='
    function path(alt,   n, w, i, p) {
        sub(/^blz /, "", alt)
        n = split(alt, w, " "); p = ""
        for (i = 1; i <= n; i++) {
            if (w[i] ~ /^[<\[]/ || (i > 1 && w[i] ~ /^-/) || w[i] ~ /[.\/@=<"]/ && w[i] !~ /^--?[a-z]/) break
            p = p (p == "" ? "" : " ") w[i]
        }
        return p
    }
    function verbs(text, heads,   nv, vs, nk, hs, j, k) {
        nv = split(text, vs, /[ |]+/); nk = split(heads, hs, "\n")
        for (k = 1; k <= nk; k++) if (hs[k] != "") for (j = 1; j <= nv; j++) if (vs[j] != "") print "V\t" hs[k] "\t" vs[j]
    }'

# help_entries <launcher>: `H<TAB>head` per alternative of each entry, and
# `V<TAB>head<TAB>verb` per verb a `verbs:` line under that entry lists.
help_entries() {
    bash "$1" help | awk "$AWK_PATH"'
        /^  [^ ]/ {
            col = substr($0, 3); sub(/  .*/, "", col)
            nh = split(col, alts, / \| /); heads = ""
            for (k = 1; k <= nh; k++) { h = path(alts[k]); if (h != "") { print "H\t" h; heads = heads h "\n" } }
            next
        }
        /^   +verbs: / { line = $0; sub(/^ +verbs: /, "", line); verbs(line, heads); next }
        /^[^ ]/ { heads = "" }'
}

# claude_entries <claude-md>: the same two kinds of line, read off the fenced
# block under CLAUDE.md's `## Commands`. An entry is a line starting `blz `;
# its alternatives are split on ` / ` and end where its `#` comment starts; a
# comment of the entry (on its line, or on an indented `#` line under it) that
# begins `verbs: ` lists its verbs, separated by `|`.
claude_entries() {
    awk "$AWK_PATH"'
        /^## Commands/ { sec = 1; next }
        sec && /^## / { exit }
        sec && /^```/ { if (blk) exit; blk = 1; next }
        !blk { next }
        /^blz / {
            line = $0; cmt = ""
            if (match(line, / +# */)) { cmt = substr(line, RSTART + RLENGTH); line = substr(line, 1, RSTART - 1) }
            nh = split(line, alts, / \/ /); heads = ""
            for (k = 1; k <= nh; k++) { h = path(alts[k]); if (h != "") { print "H\t" h; heads = heads h "\n" } }
        }
        /^ +# */ { cmt = $0; sub(/^ +# */, "", cmt) }
        /^blz / || /^ +# */ { if (cmt ~ /^verbs: /) { sub(/^verbs: /, "", cmt); verbs(cmt, heads) } }' "$1"
}

# check_phases <engine>: the label of every phase `check` times, in the order
# blitz.sh runs them — the rows of the Timing table it prints. A phase is timed
# in one of two shapes: `check_phase "<label>" <cmd…>`, or an inline
# `CHECK_PHASES="${CHECK_PHASES}$(( … ))<TAB><label>` after a multi-line step.
check_phases() {
    awk '/^[[:space:]]*check_phase "/ { l = $0; sub(/^[[:space:]]*check_phase "/, "", l); sub(/".*/, "", l); print l; next }
         /^[[:space:]]*CHECK_PHASES="\$\{CHECK_PHASES\}.*\)\)\t/ { l = $0; sub(/^[^\t]*\t/, "", l); if (l !~ /^\$/) print l }' "$1"
}

# cli_check_phases <cli-md>: the phases docs/ai/CLI.md's `check` section names,
# in order — each a bullet `- **<label>** …` between its heading and the next.
cli_check_phases() {
    awk '/^### `check`/ { on = 1; next }
         on && (/^### / || /^---/) { exit }
         on && /^- \*\*[^*]+\*\*/ { l = $0; sub(/^- \*\*/, "", l); sub(/\*\*.*/, "", l); print l }' "$1"
}

# launcher_cmds <launcher>: the commands bin/blz handles itself — the first
# word of each arm of its own `case`, skipping an arm that never exits 0.
launcher_cmds() {
    awk '/^case "\$\{1:-\}" in/ { on = 1; next }
         on && /^esac/ { if (arm != "" && ok) print arm; exit }
         on && /^    [a-z|-]+\)[[:space:]]*$/ {
             if (arm != "" && ok) print arm
             arm = $1; sub(/\).*/, "", arm); sub(/\|.*/, "", arm); ok = 0; next }
         on && /exit 0/ { ok = 1 }' "$1"
}

# lint <engine> <launcher> <src-dir> <cli-md> <claude-md>: one line per violation; exit 1 on any.
lint() {
    local engine="$1" launcher="$2" src="$3" cli="$4" claude="$5" bad=0 w v h p rest words launcher_words all row
    local help_e claude_e phases cli_phases
    say() { echo "  $1"; bad=1; }
    words="$("$(dirname "${BASH_SOURCE[0]}")/blitz_commands.sh" "$engine")" || { echo "  cannot read $engine's dispatch"; return 1; }
    grep -qxF run <<< "$words" || { echo "  the scan of $engine found no 'run' — it stopped reading the dispatch"; return 1; }
    launcher_words="$(launcher_cmds "$launcher")"
    grep -qxF help <<< "$launcher_words" || { echo "  the scan of $launcher found no 'help' arm — it stopped reading its case"; return 1; }
    all="$(printf '%s\n%s\n' "$words" "$launcher_words" | sort -u)"
    help_e="$(help_entries "$launcher")" || { echo "  '$launcher help' failed"; return 1; }
    [ -n "$help_e" ] || { echo "  '$launcher help' printed no entries"; return 1; }
    claude_e="$(claude_entries "$claude")"
    grep -qxF "H	run" <<< "$claude_e" || { echo "  the scan of $claude's Commands block found no 'blz run' — it stopped reading the block"; return 1; }

    # What each scan finds, read once: accepts, H2 and H3 ask for it again for every entry of either copy.
    local -A verbs=()
    for row in "${VERB_SCANS[@]}"; do p="${row%%|*}"; [ -n "${verbs[$p]+read}" ] || verbs[$p]="$(verbs_of "$src" "$p")"; done
    # line_of <line> <text>: 0 when <line> is a whole line of <text>, as `grep -qxF` answers, without a process.
    line_of() { [[ $'\n'"$2"$'\n' == *$'\n'"$1"$'\n'* ]]; }

    scanned() { local r; for r in "${VERB_SCANS[@]}"; do [ "${r%%|*}" = "$1" ] && return 0; done; return 1; }

    # H5, and every scan reads something.
    for w in $words; do
        case " $NO_VERBS $INTERNAL_VERBS " in *" $w "*) continue ;; esac
        scanned "$w" || say "blitz.sh dispatches '$w', which tools/lint_blz_help.sh does not classify: add it to NO_VERBS, or a VERB_SCANS row naming the function that dispatches its verbs"
    done
    for w in $NO_VERBS $INTERNAL_VERBS; do
        line_of "$w" "$words" || say "'$w' is classified in tools/lint_blz_help.sh but blitz.sh no longer dispatches it"
    done
    for row in "${VERB_SCANS[@]}"; do
        p="${row%%|*}"
        [ -n "${verbs[$p]}" ] || say "the scan '$row' found no verb — its dispatcher moved or was renamed"
    done

    accepts() {   # accepts <path>: 0 when the dispatch takes it
        local path="$1" first="${1%% *}" pre="" w2
        line_of "$first" "$all" || return 1
        [ "$path" = "$first" ] && return 0
        pre="$first"; rest="${path#"$first" }"
        for w2 in $rest; do
            scanned "$pre" || return 1
            line_of "$w2" "${verbs[$pre]}" || return 1
            pre="$pre $w2"
        done
        return 0
    }

    # H1-H3 over one hand-written copy: <name> <entries> <commands it may omit>.
    copy() {
        local name="$1" entries="$2" omit="$3"
        # H1
        for w in $all; do
            case " $omit " in *" $w "*) continue ;; esac
            grep -qE "^H	$(sed 's/[.[\*^$]/\\&/g' <<< "$w")( |$)" <<< "$entries" \
                || say "$name does not name '$w', which $( grep -qxF -- "$w" <<< "$words" && echo blitz.sh || echo bin/blz ) dispatches"
        done
        # H2
        while IFS= read -r p; do
            for v in ${verbs[$p]}; do
                line_of "H	$p $v" "$entries" || line_of "V	$p	$v" "$entries" \
                    || say "$name does not name '$p $v': no entry headed '$p $v', and no 'verbs:' line under '$p' lists it"
            done
        done < <(for row in "${VERB_SCANS[@]}"; do echo "${row%%|*}"; done | sort -u)
        # H3
        while IFS= read -r h; do
            accepts "$h" || say "$name names '$h', which no dispatch accepts (renamed or removed?)"
        done < <(sed -n 's/^H	//p' <<< "$entries")
        while IFS=$'\t' read -r h v; do
            line_of "$v" "${verbs[$h]:-}" || say "$name lists '$v' among the verbs of '$h', which does not accept it"
        done < <(sed -n 's/^V	//p' <<< "$entries")
    }
    # `blz help` is the complete listing, so it omits nothing; CLAUDE.md's block
    # is the surface an agent is taught, and leaves out an internal protocol.
    copy "blz help" "$help_e" ""
    copy "CLAUDE.md's Commands block" "$claude_e" "$INTERNAL_VERBS"

    # H4 (CLI.md headings): every documented command is one the dispatch accepts.
    while IFS= read -r h; do
        accepts "$h" || say "docs/ai/CLI.md documents '$h' under a heading, and no dispatch accepts it — blz refuses the command its reference describes"
    done < <(grep -E '^#{2,4} `' "$cli" | sed -E 's/ — .*//' | grep -oE '`[^`]+`' | tr -d '`' | grep -E '^(--)?[a-z]')

    # H6 (CLI.md's `check`): its phase bullets are the Timing table's rows, in order.
    phases="$(check_phases "$engine")"
    grep -qxF "rebuild + test suite" <<< "$phases" || { echo "  the scan of $engine found no 'rebuild + test suite' phase — it stopped reading check's phases"; return 1; }
    cli_phases="$(cli_check_phases "$cli")"
    while IFS= read -r p; do
        line_of "$p" "$cli_phases" || say "docs/ai/CLI.md's \`check\` section does not name the phase '$p', which check times: add a bullet '- **$p** — …'"
    done <<< "$phases"
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        line_of "$p" "$phases" || say "docs/ai/CLI.md's \`check\` section names the phase '$p', which check does not time (renamed or removed?)"
    done <<< "$cli_phases"
    if [ "$(sort <<< "$phases")" = "$(sort <<< "$cli_phases")" ] && [ "$phases" != "$cli_phases" ]; then
        say "docs/ai/CLI.md's \`check\` section lists check's phases out of order; blitz.sh runs: $(tr '\n' ',' <<< "$phases" | sed 's/,$//; s/,/, /g')"
    fi
    return "$bad"
}

ROOT_DEFAULT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [ "${1:-}" = "--self-test" ]; then
    ROOT="$ROOT_DEFAULT"
    T=$(mktemp -d "${TMPDIR:-/tmp}/lint_blz_help.XXXXXX")
    trap 'rm -rf "$T"' EXIT
    lint "$ROOT/blitz.sh" "$ROOT/bin/blz" "$ROOT/src" "$ROOT/docs/ai/CLI.md" "$ROOT/CLAUDE.md" > "$T/out" \
        || { cat "$T/out"; echo "self-test: the tree itself fails"; exit 1; }
    n=0
    # expect <name> <which: engine|launcher|src/<file>|cli|claude> <sed expression> <text the failure must contain>
    expect() {
        local name="$1" which="$2" expr="$3" want="$4" d="$T/$1"
        mkdir -p "$d/bin" "$d/src"
        cp "$ROOT/blitz.sh" "$d/blitz.sh"; cp "$ROOT/bin/blz" "$d/bin/blz"; cp "$ROOT/docs/ai/CLI.md" "$d/CLI.md"; cp "$ROOT/CLAUDE.md" "$d/CLAUDE.md"
        local row; for row in "${VERB_SCANS[@]}"; do IFS='|' read -r _ f _ _ <<< "$row"; cp "$ROOT/src/$f" "$d/src/$f"; done
        local target orig
        case "$which" in
            engine)   target="$d/blitz.sh"; orig="$ROOT/blitz.sh" ;;
            launcher) target="$d/bin/blz";  orig="$ROOT/bin/blz" ;;
            cli)      target="$d/CLI.md";   orig="$ROOT/docs/ai/CLI.md" ;;
            claude)   target="$d/CLAUDE.md"; orig="$ROOT/CLAUDE.md" ;;
            *)        target="$d/$which";   orig="$ROOT/$which" ;;
        esac
        sed -E "$expr" "$orig" > "$target"
        cmp -s "$target" "$orig" && { echo "self-test: '$name' changed nothing — the mutation is stale"; exit 1; }
        if lint "$d/blitz.sh" "$d/bin/blz" "$d/src" "$d/CLI.md" "$d/CLAUDE.md" > "$d.out"; then
            echo "self-test: '$name' passed"; exit 1
        fi
        grep -qF -- "$want" "$d.out" || { echo "self-test: '$name' failed without naming '$want':"; cat "$d.out"; exit 1; }
        n=$((n + 1))
    }
    expect drop-command launcher '/^  rosetta /d' "blz help does not name 'rosetta'"
    expect drop-subcommand launcher '/^  graph surface /d' "blz help does not name 'graph surface'"
    expect drop-verb launcher 's/^( +verbs: .*) \| grant$/\1/' "blz help does not name 'graph query grant'"
    expect drop-launcher-cmd launcher '/^  home  /d' "blz help does not name 'home', which bin/blz dispatches"
    expect new-early-arm engine '0,/^if \[ "\$\{1:-\}" = "rosetta" \]/s//if [ "${1:-}" = "frobnicate" ]; then exit 0; fi\n&/' "blitz.sh dispatches 'frobnicate'"
    expect new-loop-word engine 's/^( +)check\)( +)IS_CHECK=true ;;/&\n\1frob)\2IS_FROB=true ;;/' "blz help does not name 'frob', which blitz.sh dispatches"
    expect new-query-verb src/graph_query.blz '0,/^    if verb\.eq\("contracts"\)/s//    if verb.eq("frob")\n        return 0\n    end\n&/' "blz help does not name 'graph query frob'"
    expect new-spec-verb src/spec_cli.blz '0,/^    if verb\.eq\("pin"\)/s//    if verb.eq("frob")\n        return 0\n    end\n&/' "blz help does not name 'spec frob'"
    expect stale-entry launcher 's/^(  graph dump <file\.blz> .*)$/\1\n  graph frob <file.blz>          gone/' "blz help names 'graph frob', which no dispatch accepts"
    expect stale-verb launcher 's/^( +verbs: .*)$/\1 | frob/' "lists 'frob' among the verbs of 'graph query'"
    expect undispatched-doc cli '0,/^### `api` /s//### `frob` — nothing dispatches this\n\n&/' "docs/ai/CLI.md documents 'frob'"
    expect claude-drop-command claude '/^blz mutate /d' "CLAUDE.md's Commands block does not name 'mutate'"
    expect claude-drop-alternative claude 's#^(blz spec pin <file\.blz> <item>\.\.\.) / spec status <file\.blz>#\1#' "CLAUDE.md's Commands block does not name 'spec status'"
    expect claude-drop-verb claude 's/^( +# verbs: .*)\|grant$/\1/' "CLAUDE.md's Commands block does not name 'graph query grant'"
    expect claude-drop-launcher-cmd claude 's#^(blz link \[dir\] / unlink) / home#\1#' "CLAUDE.md's Commands block does not name 'home', which bin/blz dispatches"
    expect claude-stale-entry claude 's/^(blz rebuild .*)$/\1\nblz frob <file.blz>                # gone/' "CLAUDE.md's Commands block names 'frob', which no dispatch accepts"
    expect claude-stale-verb claude 's/^( +# verbs: .*)$/\1|frob/' "CLAUDE.md's Commands block lists 'frob' among the verbs of 'graph query'"
    expect claude-new-loop-word engine 's/^( +)check\)( +)IS_CHECK=true ;;/&\n\1frob)\2IS_FROB=true ;;/' "CLAUDE.md's Commands block does not name 'frob', which blitz.sh dispatches"
    expect claude-block-unread claude 's/^## Commands$/## Command line/' "found no 'blz run'"
    expect check-drop-phase cli '/^- \*\*symbol probe\*\*/d' "does not name the phase 'symbol probe'"
    expect check-new-phase engine 's/^( +)check_phase "lint-stdlib" (.*)$/&\n\1check_phase "frob" true/' "does not name the phase 'frob', which check times"
    expect check-new-inline-phase engine 's/^( +CHECK_PHASES="\$\{CHECK_PHASES\}.*\)\)	)wasm target$/&\n\1frob/' "does not name the phase 'frob', which check times"
    expect check-stale-phase cli 's/^(- \*\*lint-docs\*\*.*)$/\1\n- **frob** — gone/' "names the phase 'frob', which check does not time"
    expect check-phase-order cli '/^- \*\*lint-docs\*\*/{h;d};/^- \*\*lint-preamble\*\*/G' "lists check's phases out of order"
    expect check-phases-unread engine 's/check_phase "rebuild \+ test suite"/check_phase "rebuild"/' "found no 'rebuild + test suite' phase"
    expect moved-dispatcher src/graph_query.blz 's/^fn GraphQuery_main\(/fn GraphQuery_entry(/' "found no verb"
    echo "self-test: OK ($n mutations each fail)"
    exit 0
fi

ROOT="${1:-$ROOT_DEFAULT}"
if lint "$ROOT/blitz.sh" "$ROOT/bin/blz" "$ROOT/src" "$ROOT/docs/ai/CLI.md" "$ROOT/CLAUDE.md"; then
    echo -e "\033[32m✅ blz help and CLAUDE.md's Commands block name every command blitz.sh and bin/blz dispatch, and every verb; CLI.md names every phase check times.\033[0m"
else
    echo -e "\033[31m✗ a hand-written copy of the command surface (blz help, CLAUDE.md's Commands block, docs/ai/CLI.md) and the dispatch disagree (tools/lint_blz_help.sh)\033[0m"
    exit 1
fi
