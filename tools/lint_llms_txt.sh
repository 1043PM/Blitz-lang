#!/usr/bin/env bash
#
# llms.txt POINTS AT THE TREE — every file it names exists, every command it
# names is documented, and it keeps the llmstxt.org shape.
#
# WHY. llms.txt (#16) is the one URL an agent is given to learn Blitz. It holds
# no facts of its own — each line is a link to the file that is the source of
# truth, with one line saying what is there (Golden Rule #6) — so the way it
# goes wrong is by pointing at nothing: a doc renamed, an entry renumbered, a
# command renamed. Nothing else reads it, and a link that 404s fails only in
# front of the reader the file exists for.
#
# WHAT IT CHECKS.
#   S1  the llmstxt.org shape: a `# ` title on line 1 and no second one, a `> `
#       summary as the first thing after it, and every list item under a `## `
#       section written `- [name](url)` or `- [name](url): description`
#   S2  every URL into this repository's master — raw.githubusercontent.com
#       and github.com/blob|tree, in a link or in a command — names a file (a
#       directory for /tree/) present in the tree
#   S3  a link goes to this repository: llms.txt is a map of it, not of the web
#   S4  every `blz <command>` it shows has a heading in docs/ai/CLI.md, where
#       that command is documented
#
# Usage:
#   tools/lint_llms_txt.sh [repo-root]
#   tools/lint_llms_txt.sh --self-test
set -euo pipefail

RAW='https://raw.githubusercontent.com/1043PM/Blitz-lang/master/'
WEB='https://github.com/1043PM/Blitz-lang/'
ITEM='^- \[[^]]+\]\([^) ]+\)(: .+)?$'   # - [name](url) or - [name](url): description

# lint <llms-file> <repo-root> — prints one line per violation; exit 1 on any.
lint() {
    local file="$1" root="$2" bad=0 line n=0 section="" url path cmd first=1
    say() { echo "  llms.txt:$n: $1"; bad=1; }

    [ -f "$file" ] || { echo "  $file does not exist"; return 1; }
    local cli="$root/docs/ai/CLI.md"
    [ -f "$cli" ] || { echo "  $cli does not exist — S4 has nothing to read"; return 1; }

    while IFS= read -r line || [ -n "$line" ]; do
        n=$((n + 1))
        # S1
        if [ "$n" -eq 1 ]; then
            [[ "$line" == "# "* ]] || say "line 1 must be the title, '# <name>'"
            continue
        fi
        [[ "$line" == "# "* ]] && say "a second '# ' title"
        if [ "$first" -eq 1 ] && [ -n "$line" ]; then
            first=0
            [[ "$line" == "> "* ]] || say "the first thing after the title must be the '> ' summary"
        fi
        if [[ "$line" == "## "* ]]; then section="${line#\#\# }"; fi
        if [ -n "$section" ] && [[ "$line" == "- "* ]]; then
            [[ "$line" =~ $ITEM ]] \
                || say "a list item under '## $section' is not '- [name](url)' or '- [name](url): description'"
        fi
        # S3
        while read -r url; do
            [ -n "$url" ] || continue
            [[ "$url" == "$RAW"* || "$url" == "$WEB"* ]] || say "a link out of this repository: $url"
        done < <(grep -oE '\]\([^)]+\)' <<< "$line" | sed -E 's/^\]\(//; s/\)$//')
        # S2
        while read -r url; do
            [ -n "$url" ] || continue
            url="${url%%#*}"
            case "$url" in
                "$RAW"*) path="${url#"$RAW"}"; [ -f "$root/$path" ] || say "$path does not exist (in $url)" ;;
                "${WEB}blob/master/"*) path="${url#"${WEB}blob/master/"}"; [ -f "$root/$path" ] || say "$path does not exist (in $url)" ;;
                "${WEB}tree/master/"*) path="${url#"${WEB}tree/master/"}"; [ -d "$root/$path" ] || say "directory $path does not exist (in $url)" ;;
            esac
        done < <(grep -oE 'https://(raw\.githubusercontent\.com/1043PM/Blitz-lang/master|github\.com/1043PM/Blitz-lang/(blob|tree)/master)/[^ )`>"]+' <<< "$line" || true)
        # S4: the words after `blz` up to the first argument (a path, a <placeholder>,
        # a flag) name the command: `blz run app.blz` is run, `blz graph query …` is graph query.
        while read -r cmd; do
            [ -n "$cmd" ] || continue
            cmd=$(awk '{ c = ""; for (i = 2; i <= NF; i++) { if ($i ~ /[.<\/]/ || $i ~ /^-/ && c != "") break; c = c (c == "" ? "" : " ") $i } print c }' <<< "$cmd")
            [ -n "$cmd" ] || continue
            grep -qE "^#{2,4} .*\`$cmd[\` ]" "$cli" || say "\`blz $cmd\` has no heading in docs/ai/CLI.md"
        done < <(grep -oE '`blz [^`]+`' <<< "$line" | tr -d '`' || true)
    done < "$file"
    return "$bad"
}

if [ "${1:-}" = "--self-test" ]; then
    ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    T=$(mktemp -d "${TMPDIR:-/tmp}/lint_llms_txt.XXXXXX")
    trap 'rm -rf "$T"' EXIT
    lint "$ROOT/llms.txt" "$ROOT" > "$T/out" || { cat "$T/out"; echo "self-test: llms.txt itself fails"; exit 1; }
    # Each mutation of the real file must fail, naming what it broke.
    expect() {   # <name> <sed expression> <text the failure must contain>
        sed -E "$2" "$ROOT/llms.txt" > "$T/$1"
        cmp -s "$T/$1" "$ROOT/llms.txt" && { echo "self-test: '$1' changed nothing — the mutation is stale"; exit 1; }
        if lint "$T/$1" "$ROOT" > "$T/$1.out"; then
            echo "self-test: '$1' passed"; exit 1
        fi
        grep -qF "$3" "$T/$1.out" || { echo "self-test: '$1' failed without naming '$3':"; cat "$T/$1.out"; exit 1; }
    }
    expect renamed-doc 's#docs/ai/CARD\.md#docs/ai/CARDS.md#' 'docs/ai/CARDS.md does not exist'
    expect renamed-entry 's#rosetta/011_contracts/#rosetta/011_contract/#' 'rosetta/011_contract/main.blz does not exist'
    expect no-title '1s/^# /#/' 'line 1 must be the title'
    expect no-summary '0,/^> /s/^> /: /' "the '> ' summary"
    expect bare-item '0,/^- \[/s/^- \[([^]]+)\]\(([^)]+)\)/- \1 \2/' 'is not'
    expect outside-link '0,/^- \[/s/\]\([^)]+\)/](https:\/\/example.com\/x)/' 'a link out of this repository'
    expect unknown-cmd '0,/`blz run /s/`blz run /`blz runn /' '`blz runn` has no heading'
    echo "self-test: OK (7 mutations of llms.txt each fail)"
    exit 0
fi

ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
if lint "$ROOT/llms.txt" "$ROOT"; then
    echo -e "\033[32m✅ llms.txt: $(wc -c < "$ROOT/llms.txt") bytes, every link and command resolves.\033[0m"
else
    echo -e "\033[31m✗ llms.txt points at something the tree does not have (tools/lint_llms_txt.sh)\033[0m"
    exit 1
fi
