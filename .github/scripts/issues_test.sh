#!/usr/bin/env bash
#
# issues.sh and the scripts that act on what it says, against a stand-in `gh`
# whose search index leaves every issue out, as GitHub's did (issues.sh, WHY).
# Run by tools/lint_gate_workflows.sh (W17).
#
# The stand-in answers `gh api` from $TOY/page1.json, page2.json … one array a
# page, the way `--paginate` prints them; a listing of its index is empty.
# $TOY/fail ends a read after its first page, $TOY/mute answers it with nothing,
# and $TOY/did takes what the scripts did to an issue.
set -euo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/issues_test.XXXXXX")
trap 'rm -rf "$T"' EXIT
export TOY="$T/toy" GITHUB_REPOSITORY=o/r
unset GH_REPO
mkdir -p "$TOY" "$T/bin"
fails=0
bad() { echo "  issues_test: $*"; fails=1; }

cat > "$T/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 $2" in
    "api --paginate")
        [ ! -e "$TOY/mute" ] || exit 0
        state=$(sed 's/.*[?&]state=\([a-z]*\).*/\1/' <<< "$3")
        label=$(sed 's/.*[?&]labels=\([^&]*\).*/\1/; s/%3A/:/g' <<< "$3")
        for p in "$TOY"/page*.json; do
            jq -c --arg s "$state" --arg l "$label" 'map(select(($s == "all" or .state == $s) and any(.labels[]; .name == $l)))' "$p"
            [ ! -e "$TOY/fail" ] || { echo "gh: HTTP 502" >&2; exit 1; }
        done ;;
    "issue list") echo '[]' ;;
    "pr list") echo '[]' ;;
    "label create") ;;
    "issue create"|"issue edit"|"issue close"|"issue reopen") echo "$2 $*" | tr '\n' ' ' >> "$TOY/did"; echo >> "$TOY/did" ;;
    *) echo "stand-in gh: $*" >&2; exit 1 ;;
esac
GH
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"

issue() { # <number> <state> <label> <title> [a jq edit]
    jq -nc --argjson n "$1" --arg s "$2" --arg l "$3" --arg t "$4" \
        '{number: $n, state: $s, title: $t, body: null, labels: [{name: $l}], created_at: "2026-01-01T00:00:\($n % 60)Z"}' | jq -c "${5:-.}"
}
page() { # <n> <issues...>
    local n=$1; shift
    if [ $# -eq 0 ]; then echo '[]'; else printf '%s\n' "$@" | jq -sc .; fi > "$TOY/page$n.json"
}
fresh() { rm -rf "$TOY"; mkdir -p "$TOY"; : > "$TOY/did"; }

found() { # found <number or ""> <label> [words]
    local want=$1 got rc=0; shift
    got=$("$HERE/issues.sh" find "$@" 2> "$TOY/err") || rc=$?
    [ "$rc" -eq 0 ] && [ "$got" = "$want" ] || bad "find $* answers '$got' (exit $rc), want '$want': $(cat "$TOY/err")"
}

# ---- find
fresh
page 1 "$(issue 1 closed bug 'Weekly grid: closed')" "$(issue 2 open bug 'Weekly grid: the older')" \
       "$(issue 3 open bug 'Weekly grid: a pull request' '.pull_request = {}')"
page 2 "$(issue 4 open bug 'Weekly grid: on the second page')" "$(issue 5 open debt 'Weekly grid: another label')"
found 4 bug "weekly grid"
found 4 bug
found "" bug "weekly scan"
found "" release
page 1 "$(issue 6 open release 'Release failed: v0.13.2')" "$(issue 7 open release 'Release failed: v0.1.13')"
page 2
found "" release "Release failed: v0.13.1"
found 6 release "Release failed: v0.13.2"
page 1 "$(issue 8 open benchmark 'Nightly benchmarks: a run measured nothing')"
found "" benchmark "Nightly benchmark regression"
found 8 benchmark "Nightly benchmarks measured nothing"
page 1 "$(issue 9 open area:verifier 'The "quoted" scan'\''s $(title): done')"
found 9 area:verifier '"quoted" scan'\''s $(title)'

# A read that does not end, or says nothing, is a failure and never "none".
for how in fail mute; do
    fresh; page 1 "$(issue 1 open bug 'Weekly grid')"; page 2; touch "$TOY/$how"
    rc=0; got=$("$HERE/issues.sh" find bug "weekly grid" 2> /dev/null) || rc=$?
    [ "$rc" -ne 0 ] && [ -z "$got" ] || bad "find, where the read is '$how', answers '$got' and exits $rc"
done
fresh; page 1
rc=0; "$HERE/issues.sh" find bug '...' > /dev/null 2>&1 || rc=$?
[ "$rc" -ne 0 ] || bad "find by words that are all punctuation does not fail"

# ---- every workflow finds what it creates
# Each `issues.sh find` and the first `gh issue create` after it: an issue with
# that title and those labels is the one found. `$title` is one variable in both.
n=0
while IFS=$'\t' read -r where label words title labels; do
    n=$((n + 1))
    fresh
    title=${title#\"}; title=${title%\"}
    words=${words#\"}; words=${words%\"}
    [[ " $labels " == *" $label "* ]] || bad "$where: looks under '$label', creates under '$labels'"
    page 1 "$(issue 11 open "$label" "$title")"
    got=$("$HERE/issues.sh" find "$label" ${words:+"$words"})
    [ "$got" = 11 ] || bad "$where: '$words' does not find the issue it creates, '$title'"
done < <(awk '
    match($0, /issues\.sh find [^ )]+( "[^"]*")?\)/) {
        s = substr($0, RSTART + 15, RLENGTH - 16); label = s; words = ""
        if (i = index(s, " ")) { label = substr(s, 1, i - 1); words = substr(s, i + 1) }
        at = FILENAME ":" FNR
    }
    at != "" && match($0, /gh issue create --title "[^"]*"/) {
        title = substr($0, RSTART + 24, RLENGTH - 24); rest = $0; labels = ""
        while (match(rest, /--label [^ ]+/)) { labels = labels " " substr(rest, RSTART + 8, RLENGTH - 8); rest = substr(rest, RSTART + RLENGTH) }
        print at "\t" label "\t" (words == "" ? "\"\"" : words) "\t" title "\t" labels; at = ""
    }' "$HERE"/../workflows/*.yml)
calls=$(cat "$HERE"/../workflows/*.yml | grep -c 'issues\.sh find')
[ "$n" -gt 0 ] && [ "$n" -eq "$calls" ] || bad "read $n of the $calls calls of issues.sh find with the title each one creates"

# ---- debt_sync
repo="$T/repo"; d=DEBT
mkdir -p "$repo/tools" "$repo/docs/ai"
printf '#!/usr/bin/env bash\necho "a.sh:1:%s(alpha):"\n' "$d" > "$repo/tools/debt_markers.sh"
chmod +x "$repo/tools/debt_markers.sh"
echo "# $d(alpha): a stand-in" > "$repo/a.sh"
echo "- \`$d(alpha)\` closes when it does" > "$repo/docs/ai/ROADMAP.md"
git -C "$repo" init -q
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t.test -c core.hooksPath=/dev/null -c commit.gpgsign=false commit -qm toy
sync() { rc=0; (cd "$repo" && "$HERE/debt_sync.sh") > "$TOY/log" 2>&1 || rc=$?; }
did() { [ "$(awk '{print $1}' "$TOY/did" | paste -sd' ' -)" = "$1" ] || bad "debt_sync, $2: did '$(cat "$TOY/did")', want '$1' ($(cat "$TOY/log"))"; }

fresh; page 1 "$(issue 1 open debt other)"; page 2 "$(issue 2 open debt "$d(alpha)")"
sync; [ "$rc" -eq 0 ] || bad "debt_sync fails: $(cat "$TOY/log")"
did edit "its issue is on the second page and not in the index"
fresh; page 1 "$(issue 2 closed debt "$d(alpha)")"
sync; did "reopen edit" "its issue is closed"
fresh; page 1 "$(issue 3 open debt "$d(gone)")"
sync; did "create close" "a new marker, and an issue whose marker is gone"
for how in fail mute; do
    fresh; page 1; page 2 "$(issue 2 open debt "$d(alpha)")"; touch "$TOY/$how"
    sync; [ "$rc" -ne 0 ] || bad "debt_sync, where the read is '$how', exits 0"
    did "" "the read is '$how'"
done

# ---- the unattended pick
fresh; page 1 "$(issue 21 open bug 'the first')"; page 2 "$(issue 22 open debt 'the "second"')"
got=$("$HERE/unattended.sh" pick 2> "$TOY/err" | jq -r .number | paste -sd' ' -) || got="exit $?"
[ "$got" = "21 22" ] || bad "pick lists '$got', want '21 22': $(cat "$TOY/err")"
touch "$TOY/fail"
"$HERE/unattended.sh" pick > /dev/null 2>&1 && bad "pick, where the read fails, exits 0"

[ "$fails" -eq 0 ] || exit 1
echo "✓ issues_test: what the search index leaves out is found, over every page; a read that fails creates nothing"
