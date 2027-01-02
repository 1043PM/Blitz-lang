#!/usr/bin/env bash
# own tree: it runs the gate over trees that it makes, with a stand-in for the compiler.
#
# EVERY WORKFLOW THAT JUDGES A TREE JUDGES IT WITH THE GATE'S OWN STEPS —
# and every workflow that builds a compiler builds it with one script, and
# every scheduled one says when it measured nothing.
#
# WHY. `blz check` needs a machine: a git identity, the 32-bit toolchain
# (gcc-multilib) and the pinned wasm32-wasip1 toolchain, because its target
# lints fail under CI when a toolchain is missing rather than skip. That
# machine is ONE composite action, .github/actions/blitz-gate-setup, and the
# bootstrap that precedes the check is ONE script, .github/scripts/blitz_gate.sh,
# so that every workflow judging a tree judges it the same way. release.yml
# kept its own copy of both; when gcc-multilib was added to the action, the
# copy was not, and the v0.11.0 release failed at the 32-bit lint with its tag
# already pushed — a version tagged and never published. The rule below makes
# a copy impossible to keep rather than easy to forget.
#
# WHAT IT CHECKS, over .github/workflows/*.yml (comments are not read):
#   W1  `blitz.sh check` / `blz check` runs only inside blitz_gate.sh: no
#       workflow step runs it directly
#   W2  a workflow that runs blitz_gate.sh uses the blitz-gate-setup action
#   W3  no workflow installs a toolchain the action installs — that is the copy
#       that drifts. What the action installs is read off the action itself:
#       each package its `apt-get install` names and each project it downloads
#       a release of (github.com/<owner>/<project>/releases/...)
#   W4  no workflow builds a compiler from a seed's C itself (`git show
#       <ref>:build/output.c`): blitz_gate.sh does for a tree it judges, and
#       .github/scripts/head_compiler.sh for a compiler a workflow measures
#       with. Five workflows kept a copy that seeded from the floating
#       `blitz-checkpoint` tag, which master can move past the run's own
#       commit; a re-run of the weekly ablation then built nothing (#767).
#   W5  a workflow that runs on a `schedule:` reports a run that fails or is
#       cancelled (its timeout) as an issue: some step's `if:` holds both
#       `failure()` and `cancelled()`, and the workflow runs `gh issue`. No
#       one watches a scheduled run, so a red one that files nothing is a
#       measurement that stopped without anyone knowing — the nightly
#       benchmarks had no such step.
#   W6  a Linux job runs where the repository variable BLITZ_RUNS_ON sends
#       it: no workflow names an `ubuntu-*` runner itself, only the switch
#       `${{ fromJSON(vars.BLITZ_RUNS_ON || '["ubuntu-latest"]') }}`. Unset,
#       it is GitHub's hosted runner; set (to `["self-hosted","blitz-local"]`)
#       it is the project's own (.github/runner/README.md). One variable moves
#       every job, so going back is a setting, not a pull request, and a job
#       that named its runner itself would stay behind on a runner the
#       account can no longer use (2026-11-26: every hosted job refused).
#       A platform the project's runner is not (windows-*, macos-*) is named.
#   W7  every program a job on that switch invokes is one the runner image was
#       checked to hold: .github/runner/job_programs.py derives the programs
#       from the workflows (each job, the composite actions and the repository
#       scripts it runs), and each one not probed must be listed in
#       .github/runner/image_programs.txt, which .github/runner/check_image.sh
#       writes when install.sh's image passes. The first merge train on the
#       runner passed its whole gate and then stopped at "ssh: not found"; a
#       workflow change that adds a program now fails here, not in a job.
#   W8  a script that runs from OUTSIDE the checkout still reaches its helpers.
#       The merge train copies its scripts out of the tree before it merges a
#       pull request; one that looks for a helper beside its own path then finds
#       nothing (#1266: the pinned gate had no tools/blzc.sh, and every pull
#       request with a `Bootstrap-via:` intermediate was refused as failing).
#       Run, not read: a copy of each script builds a toy compiler in a toy
#       repository, with a stand-in gcc, down the path that needs the helper
#       (about a second in all). Every *.sh the train pins must have such a run.
#       And the step that pins them is run itself, into an empty folder, where each
#       check that it copies passes its self-test, as the train asks before it judges:
#       tools/closing_issues.py's read four files of the repository, `blz check` was
#       green, and no train could judge anything, the mend's own included (#2281).
#   W9  every `gh` command a job on that switch gives — its subcommand, its
#       flags, the fields of its --json — is one the runner image's gh accepts.
#       gh refuses what its version does not know before it sends anything, so
#       W7's "the program is there" is not enough (#1268: the train's `plan`
#       asked gh 2.46 for a field of gh 2.60, and every train would have stopped
#       there). Read from .github/runner/image_gh.txt, which check_image.sh
#       writes from that gh's own help; what it cannot judge is in image_gh.py.
#   W10 every RUN of a Dockerfile under .github/ that installs packages
#       (`apt-get install`) refreshes the package lists first, in the same RUN
#       (`apt-get update`). A RUN that reads the lists of an earlier layer reads
#       them as that layer was cached: once the archive rotates a package they
#       name, the install fails with a 404, and the image no longer builds
#       without --no-cache (the runner image's clang RUN, 2026-12-19).
#   W11 the merge train lands what it should: .github/scripts/merge_train_test.sh
#       runs merge_train.sh on a toy repository with a stand-in gate, one train
#       per kind of red step, and reads who landed, who was blamed, and how many
#       whole gates it took; who a run queues, and what each one that leaves is told.
#   W12 a nightly run gives way to the merge train as .github/scripts/gives_way.sh
#       says: its self-test passes, and the workflow each call names has both
#       steps the script reads by name, the one given and "Gave way to the merge
#       train". A renamed step would be read as nights that never came: the run
#       would give way every night, or on none. Every workflow that a schedule starts
#       and that may hold the machine for half an hour asks before it begins, and one
#       that may hold it for longer asks while it works (`while`): there, the step
#       that says it measured and the one that says it gave way read $GAVE_WAY, or a
#       run that was stopped would count as one that measured.
#   W13 a job that runs blitz_gate.sh, and the step that does, has a time limit of at
#       least what one gate is given (GATE_MINUTES there). A limit typed when the gate
#       was shorter ends a release past its tag, with nothing published. No limit is
#       GitHub's own, 360 minutes.
#   W14 a step that reads a command's exit gets to read it. GitHub starts a step under
#       `bash -e`, so `code=$?` on a line of its own is never reached after a failure
#       unless the step has said `set +e`: five weekly runs would have filed what they
#       found as a run that measured nothing. And a script whose output goes through a
#       pipe has `pipefail`, or its failure is the pipe's success.
#   W15 a step's text is a program: `bash -n` reads every `run:` of the workflows and of
#       the actions, but those of another shell. A step that runs only when a run fails
#       is read by nobody until then: one apostrophe inside `${said:+…}` in the dangle
#       scan's report would have had a failed scan file nothing. A step on Windows
#       names its shell, or it is read as bash.
#   W16 nothing under .github/ reads GitHub's search index for issues: `gh issue list`
#       with --label, --search, --milestone or --app, or with an argument that cannot be
#       read, `gh search issues`, `search/issues`.
#       The index has left an open issue out for hours, and a script that took "not
#       listed" for "there is none" would have opened it again: it reads the issues with
#       .github/scripts/issues.sh. A command that only prints for a reader says so where
#       it is, in a comment above it: `# search-index-ok: <reason>`.
#   W17 the helper, and what acts on its answer, do: .github/scripts/issues_test.sh runs
#       them against a stand-in gh whose index is empty.
#
# Usage:
#   tools/lint_gate_workflows.sh [repo-root]
#   tools/lint_gate_workflows.sh --self-test
set -euo pipefail

# A command that runs the check: `blz check` or `[./]blitz.sh check` where a
# shell command starts — a line of a run block, after `run:`, or after && ; |.
# A step's `name:` or a message that mentions the check is not one.
RUNS_CHECK='^[[:space:]]*(-[[:space:]]+)?(run:[[:space:]]*)?([^[:space:]]*/)?(blitz\.sh|blz)[[:space:]]+check\b|(&&|;|\|)[[:space:]]*([^[:space:]]*/)?(blitz\.sh|blz)[[:space:]]+check\b'

# A step that reads a seed's C: `git show <ref>:build/output.c`.
SEEDS_ITSELF='git[[:space:]]+show[[:space:]]+[^[:space:]]*:build/output\.c'
# A Linux runner named in a workflow, and the one line that may name one: the
# switch (W6), matched as a fixed string.
NAMES_UBUNTU='ubuntu-(latest|[0-9])'
RUNS_ON_SWITCH="runs-on: \${{ fromJSON(vars.BLITZ_RUNS_ON || '[\"ubuntu-latest\"]') }}"
# A step that runs when the job failed and when it was cancelled.
REPORTS_FAILURE='^[[:space:]]*(-[[:space:]]+)?if:.*(failure\(\).*cancelled\(\)|cancelled\(\).*failure\(\))'

# installs <action.yml> — one alternation of what the action installs.
installs() {
    local code
    code=$(sed -E 's/^[[:space:]]*#.*$//' "$1")
    {
        grep -oE 'apt-get[[:space:]]+install([[:space:]]+[^[:space:];&|]+)+' <<<"$code" \
            | tr ' \t' '\n\n' | grep -vE '^(apt-get|install|-.*|)$' || true
        grep -oE 'github\.com/[^/[:space:]]+/[^/[:space:]]+/releases' <<<"$code" \
            | cut -d/ -f3 || true
    } | sort -u | sed 's/[.]/\\./g' | paste -sd'|'
}

# lint <workflows-dir> <action.yml> — prints one line per violation; exit 1 on any.
lint() {
    local dir="$1" action="$2" bad=0 f name code tools
    [ -f "$action" ] || { echo "  $action does not exist"; return 1; }
    tools=$(installs "$action")
    [ -n "$tools" ] || { echo "  $action installs nothing W3 can read — the rule would hold nothing"; return 1; }
    [ -d "$dir" ] || { echo "  $dir does not exist"; return 1; }
    for f in "$dir"/*.yml; do
        [ -e "$f" ] || continue
        name=${f##*/}
        # The file with every comment line (and trailing comment) dropped.
        code=$(sed -E 's/^[[:space:]]*#.*$//; s/[[:space:]]+#[[:space:]].*$//' "$f")
        if grep -nE "$RUNS_CHECK" <<<"$code" >/dev/null; then
            grep -nE "$RUNS_CHECK" <<<"$code" | while IFS= read -r hit; do
                echo "  $name:${hit%%:*}: W1 runs \`blz check\` directly — run .github/scripts/blitz_gate.sh instead"
            done
            bad=1
        fi
        if grep -qE 'blitz_gate\.sh' <<<"$code" && ! grep -qE 'uses:[[:space:]]*\./\.github/actions/blitz-gate-setup\b' <<<"$code"; then
            echo "  $name: W2 runs blitz_gate.sh without the ./.github/actions/blitz-gate-setup action"
            bad=1
        fi
        if grep -nE "$SEEDS_ITSELF" <<<"$code" >/dev/null; then
            grep -nE "$SEEDS_ITSELF" <<<"$code" | while IFS= read -r hit; do
                echo "  $name:${hit%%:*}: W4 builds a compiler from a seed's output.c itself — run .github/scripts/head_compiler.sh (or blitz_gate.sh)"
            done
            bad=1
        fi
        if grep -qE '^[[:space:]]*schedule:' <<<"$code" \
            && ! { grep -qE "$REPORTS_FAILURE" <<<"$code" && grep -qE 'gh[[:space:]]+issue[[:space:]]+(create|comment)' <<<"$code"; }; then
            echo "  $name: W5 runs on a schedule and files no issue for a run that fails or is cancelled — add a step with \`if: failure() || cancelled()\` that runs \`gh issue\`"
            bad=1
        fi
        # Every line naming a Linux runner, less the lines that are exactly the switch.
        local named
        named=$(grep -nE "$NAMES_UBUNTU" <<<"$code" | while IFS= read -r hit; do
                    line=${hit#*:}; line=${line#"${line%%[![:space:]]*}"}; line=${line%"${line##*[![:space:]]}"}
                    [ "$line" = "$RUNS_ON_SWITCH" ] || echo "$hit"
                done)
        if [ -n "$named" ]; then
            while IFS= read -r hit; do
                echo "  $name:${hit%%:*}: W6 names a Linux runner itself — use $RUNS_ON_SWITCH"
            done <<<"$named"
            bad=1
        fi
        if grep -nE "$tools" <<<"$code" >/dev/null; then
            grep -nE "$tools" <<<"$code" | while IFS= read -r hit; do
                echo "  $name:${hit%%:*}: W3 installs a toolchain the blitz-gate-setup action installs — use the action"
            done
            bad=1
        fi
    done
    return $bad
}

# apt_lists <root> — W10: prints one line per Dockerfile RUN under <root>/.github that installs
# packages with no `apt-get update` before the install in the same RUN; exit 1 on any.
apt_lists() {
    local root="$1" f said bad=0 n=0
    while IFS= read -r f; do
        n=$((n + 1))
        said=$(awk -v name="${f#"$root"/}" '
            function judge() {
                if (ins ~ /^[[:space:]]*RUN[[:space:]]/ && ins ~ /apt-get[[:space:]]+install/) {
                    i = match(ins, /apt-get[[:space:]]+install/); u = match(ins, /apt-get[[:space:]]+update/)
                    if (u == 0 || u > i) print "  " name ":" at ": W10 a RUN installs packages with the lists of an earlier, cached layer — refresh them in the same RUN: `apt-get update -qq && apt-get install ...`"
                }
                ins = ""
            }
            /^[[:space:]]*#/ { next }
            {
                if (ins == "") { if ($0 ~ /^[[:space:]]*$/) next; at = FNR }
                line = $0; cont = sub(/\\[[:space:]]*$/, "", line)
                ins = ins " " line
                if (!cont) judge()
            }
            END { if (ins != "") judge() }' "$f")
        [ -z "$said" ] || { printf '%s\n' "$said"; bad=1; }
    done < <(find "$root/.github" -type f -name 'Dockerfile*' | sort)
    [ "$n" -gt 0 ] || { echo "  W10 no Dockerfile under .github — the rule would hold nothing"; return 1; }
    return $bad
}

# image_record <root> <job_programs.py> — W7: prints one line per program a switched job
# invokes that <root>'s image record does not list; exit 1 on any.
image_record() {
    local root="$1" derive="$2" rec="$1/.github/runner/image_programs.txt" derived missing
    [ -f "$rec" ] || { echo "  W7 .github/runner/image_programs.txt does not exist — run .github/runner/install.sh, which writes it"; return 1; }
    derived=$(python3 "$derive" "$root") || { echo "  W7 $derive failed"; return 1; }
    [ -n "$derived" ] || { echo "  W7 $derive derived no program — the rule would hold nothing"; return 1; }
    missing=$(awk -F'\t' 'NR == FNR { if ($0 !~ /^#/ && $0 != "") have[$0] = 1; next }
        $2 != "probed" && !($1 in have) {
            print "  W7 " $1 " is run by " $3 ", and is not in .github/runner/image_programs.txt (the programs the runner image was checked to hold) — add its package to .github/runner/Dockerfile and run .github/runner/install.sh, which checks the image and rewrites the list"
        }' "$rec" <(printf '%s\n' "$derived"))
    [ -z "$missing" ] || { printf '%s\n' "$missing"; return 1; }
}

# image_gh <root> — W9: prints one line per gh command, flag or field a switched job uses that
# <root>'s record of the image's gh does not hold; exit 1 on any.
image_gh() {
    local root="$1" said rc=0
    [ -f "$root/.github/runner/image_gh.txt" ] || { echo "  W9 .github/runner/image_gh.txt does not exist — run .github/runner/check_image.sh --record, which writes it"; return 1; }
    said=$(python3 "$asks_gh" --check "$root/.github/runner/image_gh.txt" "$root" 2>&1) || rc=1
    [ "$rc" -eq 0 ] || sed 's/^/  W9 /' <<<"$said"
    return "$rc"
}

# index_reads <root> — W16: prints one line per read of the search index for issues under
# <root>/.github that does not say why it may; exit 1 on any. A command is its line and the
# ones it is continued on, and ends at the first `;`, `|`, `&` or unopened `)` outside quotes.
# It is judged by its words with the options and their values left out, wherever they stand.
# A word with a `$` in it that is no option's value cannot be read, and counts as a filter.
index_reads() {
    local root="$1" f said bad=0 n=0
    while IFS= read -r f; do
        n=$((n + 1))
        said=$(awk -v name="${f#"$root"/}" '
            # One word of the command is whole: an option, the value of the one before it, or one
            # of the words that are left (`left`, the first two of which name the command).
            function take(w, unread) {
                if (w ~ /\[@\]|\$@/) filter = 1
                if (value) { value = 0; return }
                if (w ~ /^-/) {
                    if (w ~ /^(--(label|search|milestone|app)(=|$)|-w*[lSm])/) filter = 1
                    value = w ~ /^(--[^=]+|-.)$/ && w !~ /^(-w|-h|--web|--help)$/
                } else if (w ~ /^[0-9]*[<>]/) value = w ~ /^[0-9]*[<>]+$/
                else {
                    if (w ~ /search\/issues/) endpoint = 1
                    if (unread && left[2] != "") filter = 1
                    left[++words] = w
                }
            }
            # Does the command that `gh` starts, with `s` after it, read the index?
            function reads(s,    i, c, q, w, has, unread, depth) {
                split("", left); words = 0; value = 0; filter = 0; endpoint = 0
                q = ""; w = ""; has = 0; unread = 0; depth = 0
                for (i = 1; i <= length(s); i++) {
                    c = substr(s, i, 1)
                    if (c == "\\" && q != "\047") { w = w substr(s, ++i, 1); has = 1; continue }
                    if (q != "") {
                        if (c == q) q = ""
                        else { w = w c; if (c == "$" && q != "\047") unread = 1 }
                        continue
                    }
                    if (c == "\"" || c == "\047" || c == "`") { q = c; has = 1; if (c == "`") unread = 1; continue }
                    if (c == "(") depth++
                    else if (c == ")") { if (depth-- == 0) break }
                    else if (depth == 0 && c ~ /[;|&]/) break
                    else if (depth == 0 && c == "#" && !has) break
                    else if (depth == 0 && c ~ /[[:space:]]/) {
                        if (has) take(w, unread)
                        w = ""; has = 0; unread = 0; continue
                    }
                    if (c == "$") unread = 1
                    w = w c; has = 1
                }
                # A quote that does not close is the end of a message the command is named in.
                if (has && q == "") take(w, unread)
                if (left[1] == "issue" && (left[2] == "list" || left[2] == "ls")) return filter
                return (left[1] == "search" && left[2] == "issues") || (left[1] == "api" && endpoint)
            }
            function judge(s,    rest, hit) {
                hit = s ~ /["\047]issue["\047],[[:space:]]*["\047]list["\047]/
                rest = s
                while (!hit && match(rest, /(^|[^[:alnum:]_.\/-])gh[[:space:]]+/)) {
                    rest = substr(rest, RSTART + RLENGTH); hit = reads(rest)
                }
                if (hit && !ok && s !~ /#[[:space:]]*search-index-ok:[[:space:]]*[^[:space:]]/)
                    print "  " name ":" at ": W16 reads GitHub\047s search index, which has left an open issue out for hours — read the issues with .github/scripts/issues.sh (`find`, or `list`); a command that only prints for a reader says why above it, `# search-index-ok: <reason>`"
            }
            /^[[:space:]]*#/ && cont == "" { if ($0 ~ /#[[:space:]]*search-index-ok:[[:space:]]*[^[:space:]]/) ok = 1; next }
            {
                if (cont == "") at = FNR
                line = $0
                if (sub(/\\[[:space:]]*$/, "", line)) { cont = cont line " "; next }
                judge(cont line); cont = ""; ok = 0
            }
            END { if (cont != "") judge(cont) }' "$f")
        [ -z "$said" ] || { printf '%s\n' "$said"; bad=1; }
    done < <(find "$root/.github" -type f \( -name '*.yml' -o -name '*.yaml' -o -name '*.sh' -o -name '*.py' \) | sort)
    [ "$n" -gt 0 ] || { echo "  W16 no workflow or script under .github — the rule would hold nothing"; return 1; }
    return $bad
}

# toy_repo <dir> <root> — a repository a compiler can be "built" from in no time: <root>'s own
# tools/blzc.sh and stand-ins for the rest. Its "compiler" emits one fixed line, so every chain is
# a fixpoint at once, and a line `needs <x>` for each `calls <x>` of the source: a C that needs <x>
# links only with a lib/x.h that has it, as a C that calls a runtime function does. Linked, it says
# which lib/ it has (--version). Tags: `seed` holds build/output.c and names what it was emitted from
# (`unnamed` holds one and names nothing), `via` is an ancestor of HEAD, `forgets` changes what out.txt is generated from and does not commit
# out.txt, `runtime` is that with a newer lib/. `calls` calls `gone`, which its lib/ has, `removed`
# is after it and has neither, and `seed-calls` is the seed of `calls`.
toy_repo() {
    local r=$1
    mkdir -p "$r/bin" "$r/r/tools" "$r/r/.github/scripts" "$r/r/src" "$r/r/std" "$r/r/lib" "$r/r/build"
    cat > "$r/bin/gcc" <<'GCC'
#!/usr/bin/env bash
lib="" c=""
while [ "$1" != -o ]; do [ "$1" != -I ] || lib=$2; c=$1; shift; done
if [ -s "$c" ]; then
    while read -r _ x; do
        grep -qxF "$x" "$lib/x.h" || { echo "toy gcc: $c calls '$x', which $lib/x.h does not have" >&2; exit 1; }
    done < <(grep '^needs ' "$c")
fi
# (TOY_RUNTIME: what the C that is compiled needs of the runtime it is compiled with.)
[ -z "${TOY_RUNTIME:-}" ] || grep -qxF "$TOY_RUNTIME" "$lib/x.h" || { echo "toy gcc: $lib/x.h has no '$TOY_RUNTIME'" >&2; exit 1; }
has=$(cat "$lib/x.h" 2>/dev/null)
printf '#!/usr/bin/env bash\ncase "$1" in run) { echo "the C"; sed -n "s/^calls /needs /p" "$2"; } > "$3" ;; --version) echo "toy with %s" ;; esac\n' "$has" > "$2"
chmod +x "$2"
GCC
    chmod +x "$r/bin/gcc"
    cp "$2/.github/scripts/blitz_gate.sh" "$r/r/.github/scripts/"      # (head_compiler.sh asks it for a seed's runtime)
    cp "$2/tools/blzc.sh" "$r/r/tools/"; chmod +x "$r/r/tools/blzc.sh"
    echo 'BLZ_CSEM= BLZ_CSIZE=' > "$r/r/tools/cflags.sh"
    echo 'blz_heavy_slot() { :; }' > "$r/r/.github/scripts/heavy_slot.sh"
    # Its check and its suite: they say what they were asked, `bad` in the tree fails them, and with `blind` they could not look.
    cat > "$r/r/blitz.sh" <<'BLZ'
#!/usr/bin/env bash
case "$1" in
    check) echo "toy check of $PWD${2:+ $2}" ;;
    test) echo "toy tests, strict ${BLITZ_VERIFY_STRICT:-no}: $(tr '\n' ' ' < "$BLITZ_TEST_ONLY")" ;;
esac
[ ! -e blind ] || exit 3
[ -z "${2:-}${BLITZ_TEST_ONLY:-}" ] || [ ! -e bad ]
BLZ
    chmod +x "$r/r/blitz.sh"
    cp "$2/tools/check_order.py" "$r/r/tools/"
    printf '%s\t%s\t-\tx\t-\t0\t1\n' rebuild build words text grid compiler > "$r/r/tools/check_order.tsv"
    echo 'cp in.txt "$1"' > "$r/r/tools/gen.sh"
    touch "$r/r/src/main.blz" "$r/r/std/x.blz" "$r/r/lib/x.h"
    echo 'the C' > "$r/r/build/output.c"; echo 1 > "$r/r/in.txt"; echo 1 > "$r/r/out.txt"
    TOY="$r/r"
    toy_git() { git -C "$TOY" -c user.name=st -c user.email=st@localhost -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
    toy_git init -q; toy_git add -A; toy_git commit -qm first; toy_git tag unnamed
    toy_seed() { toy_git commit -q --allow-empty -m "a seed (src @ $(toy_git rev-parse --short HEAD))"; toy_git tag "$1"; }
    toy_seed seed
    toy_git rm -q --cached build/output.c; echo build/ > "$r/r/.gitignore"; toy_git add .gitignore; toy_git commit -qm via; toy_git tag via
    echo 2 > "$r/r/in.txt"; toy_git commit -qam forgets; toy_git tag forgets
    echo newer > "$r/r/lib/x.h"; toy_git commit -qam runtime; toy_git tag runtime
    toy_git checkout -q --detach via
    echo 'calls gone' > "$r/r/src/main.blz"; echo gone > "$r/r/lib/x.h"; toy_git commit -qam calls; toy_git tag calls
    printf 'the C\nneeds gone\n' > "$r/r/build/output.c"; toy_git add -f build/output.c; toy_seed seed-calls
    toy_git checkout -q -f --detach calls
    : > "$r/r/src/main.blz"; : > "$r/r/lib/x.h"; toy_git commit -qam removed; toy_git tag removed
}

# pinned_run <root> — W8: prints one line per script of <root> that does not reach its helpers
# from a copy outside the checkout; exit 1 on any.
pinned_run() (
    local root=$1 t out rc bad=0 s runs=" blitz_gate.sh head_compiler.sh regen.sh "
    # The merge train runs this lint under a gate it handed these to: they are that tree's, and not the toy's.
    # (Emptied and not unset: where a caller of this function set one for it, `unset` uncovers the train's.)
    export BLITZ_REGEN_HOOK='' BLITZ_RED_FILE=''
    t=$(mktemp -d "${TMPDIR:-/tmp}/lint_gate_pin.XXXXXX")
    trap 'rm -rf "$t"' EXIT
    toy_repo "$t" "$root" || { echo "  W8 the toy repository could not be made"; return 1; }
    mkdir -p "$t/pinned"
    cp "$root/.github/scripts/blitz_gate.sh" "$root/.github/scripts/head_compiler.sh" "$root/tools/regen.sh" "$t/pinned/"
    printf 'out.txt\tregen\tpost\t-\tbash tools/gen.sh "$@"\n' > "$t/pinned/generated.tsv"
    at() { # at <tag> <script> <args...>: the pinned copy of <script>, run in the toy repository at <tag>
        toy_git checkout -q -f --detach "$1"; shift
        rc=0; out=$(cd "$t/r" && unset BLITZ_HEAVY_LOCKS BLITZ_REGEN_REGISTRY GH_TOKEN && PATH="$t/bin:$PATH" bash "$t/pinned/$1" "${@:2}" 2>&1) || rc=$?
    }
    wrong() { echo "  W8 $1 — it said (exit $rc): $(grep -E '::error::|✗|No such file' <<<"$out" | tail -n 3 | tr '\n' ' ')"; bad=1; }

    at forgets blitz_gate.sh seed "$(toy_git rev-parse via)"
    { [ "$rc" -eq 0 ] && grep -q '^intermediate .*: converged in round 1' <<<"$out" && grep -qxF "toy check of $t/r" <<<"$out"; } \
        || wrong ".github/scripts/blitz_gate.sh, run from a copy outside the checkout, does not build an intermediate and check the tree"
    at forgets head_compiler.sh --seed seed
    { [ "$rc" -eq 0 ] && grep -q 'a fixpoint in round 1' <<<"$out"; } \
        || wrong ".github/scripts/head_compiler.sh, run from a copy outside the checkout, does not build the tree's compiler"
    # Its question to GitHub has three ends, each told as itself: a C of the tree is kept, none is, or
    # the question was refused, which is neither of the two and does not end the run.
    toy_git tag -f blitz-checkpoint seed > /dev/null
    cat > "$t/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$TOY_GH $1" in
    "kept api"|"unfetched api") echo 7 ;;
    "kept run") mkdir -p "${!#}"; echo "the C" > "${!#}/output.c" ;;
    "none api") ;;
    *) echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit 1 ;;
esac
GH
    chmod +x "$t/bin/gh"
    asks() { # asks <what gh does> <what is said> <what is not>
        toy_git checkout -q -f --detach forgets
        rc=0; out=$(cd "$t/r" && unset BLITZ_HEAVY_LOCKS && GH_TOKEN=t GITHUB_REPOSITORY=o/r TOY_GH=$1 PATH="$t/bin:$PATH" bash "$t/pinned/head_compiler.sh" 2>&1) || rc=$?
        { [ "$rc" -eq 0 ] && grep -q 'a fixpoint in round 1' <<<"$out" && grep -qF -- "$2" <<<"$out" && ! grep -qF -- "$3" <<<"$out"; } \
            || wrong ".github/scripts/head_compiler.sh, where GitHub's answer for a verified C is '$1', does not build the compiler and say '$2'"
    }
    asks kept "seed: the verified output.c of HEAD's tree" "refused"
    asks none "is kept — seeding from blitz-checkpoint" "refused"
    asks refused "GitHub refused the question" "is kept — seeding"
    asks unfetched "GitHub refused the question" "is kept — seeding"
    # A C is linked with the runtime it was emitted for: HEAD has taken out a function that the
    # intermediate, or the seed, still calls.
    links() { # links <what it is> <tag> <script> <args...>
        at "$2" "$3" "${@:4}"
        [ "$rc" -eq 0 ] || wrong "$1 is not linked with the runtime it was emitted for (.github/scripts/$3 ${*:4}, at $2)"
    }
    links "the gate's intermediate" removed blitz_gate.sh seed "$(toy_git rev-parse calls)"
    links "the gate's seed" removed blitz_gate.sh seed-calls ""
    links "the seed that builds an intermediate" removed blitz_gate.sh seed-calls "$(toy_git rev-parse removed)"
    links "the seed that --ask builds the tree with" removed blitz_gate.sh --ask seed-calls build
    links "the seed that --ask runs a text phase with" removed blitz_gate.sh --ask seed-calls phase words
    links "head_compiler.sh's seed" removed head_compiler.sh --seed seed-calls
    at runtime blitz_gate.sh --ask seed test test_a.blz
    [ "$("$t/r/build/blitzc" --version)" = "toy with newer" ] \
        || wrong ".github/scripts/blitz_gate.sh --ask tests a tree whose C is the seed's with the seed's runtime"
    at removed blitz_gate.sh unnamed ""
    { [ "$rc" -ne 0 ] && grep -q 'does not name the commit it was emitted from' <<<"$out"; } \
        || wrong ".github/scripts/blitz_gate.sh takes a seed that does not name its source"
    # One step of the check, asked alone (the merge train's question of each pull request): the
    # compiler is built, but for a text phase; the step runs with what the gate would give it.
    asked() { # asked <exit> <line it prints> <step...>
        at forgets blitz_gate.sh --ask seed "${@:3}"
        { [ "$rc" -eq "$1" ] && grep -qxF -- "$2" <<<"$out"; } \
            || wrong ".github/scripts/blitz_gate.sh --ask seed ${*:3} does not exit $1 saying '$2'"
    }
    built="tree's compiler: converged in round 1 (1 lines)"
    asked 0 "$built" build
    asked 0 "toy check of $t/r --only=grid" phase grid
    grep -qxF "$built" <<<"$out" || wrong ".github/scripts/blitz_gate.sh --ask runs a compiler phase without the tree's compiler"
    asked 0 "toy check of $t/r --only=words" phase words
    ! grep -qF "$built" <<<"$out" || wrong ".github/scripts/blitz_gate.sh --ask builds the tree's compiler for a text phase"
    asked 0 "toy tests, strict 1: test_a.blz api_test_b.sh " test test_a.blz api_test_b.sh
    touch "$t/r/bad"
    asked 1 "toy check of $t/r --only=grid" phase grid
    asked 1 "toy tests, strict 1: test_a.blz " test test_a.blz
    rm "$t/r/bad"
    touch "$t/r/blind"
    asked 4 "toy check of $t/r --only=grid" phase grid
    asked 4 "toy tests, strict 1: test_a.blz " test test_a.blz
    rm "$t/r/blind"
    asked 4 "blitz_gate.sh --ask: 'phase' is no question" phase
    asked 4 "✗ --only: rebuild is run by \`blz rebuild\`, and what waits on it only by the whole check" phase rebuild
    BLITZ_REGEN_HOOK='echo "rewritten with $(cat build/output.c)"' asked 0 "rewritten with the C" phase grid
    BLITZ_REGEN_HOOK='exit 1' asked 1 "$built" phase grid

    # The attribution of a head whose file needs a compiler: it must get as far as the head's generator.
    # (The batch's compiler is made here, so this run says nothing about the two above.)
    "$t/bin/gcc" -o "$t/r/build/blitzc"
    at forgets regen.sh --train --stage post --base via --onto via --heads "$(toy_git rev-parse forgets)" out.txt
    { [ "$rc" -ne 0 ] && grep -q 'did not commit what it writes' <<<"$out"; } \
        || wrong "tools/regen.sh, run from a copy outside the checkout, does not build a head's compiler to attribute its generated file"
    # (A batch whose compiler emits C of its own, newer runtime, and a head that has not that runtime.)
    TOY_RUNTIME=newer at runtime regen.sh --train --stage post --base via --onto via --heads "$(toy_git rev-parse forgets)" out.txt
    { [ "$rc" -ne 0 ] && grep -q 'did not commit what it writes' <<<"$out"; } \
        || wrong "tools/regen.sh links what the batch's compiler emits for a head with the head's runtime"
    toy_git checkout -q -f --detach forgets

    # A tree without a helper is not judged: exit 3 naming it, with build/ as it was.
    rm "$t/r/tools/blzc.sh"; touch "$t/r/build/kept"
    for s in --helpers seed; do
        rc=0; out=$(cd "$t/r" && PATH="$t/bin:$PATH" bash "$t/pinned/blitz_gate.sh" "$s" 2>&1) || rc=$?
        { [ "$rc" -eq 3 ] && grep -q 'tools/blzc.sh' <<<"$out" && [ -e "$t/r/build/kept" ]; } \
            || wrong ".github/scripts/blitz_gate.sh $s, in a tree without tools/blzc.sh, does not stop with exit 3 before it builds"
    done

    # Every *.sh the train's pin step copies has a run above (merge_train.sh is handed the others' paths).
    while IFS= read -r s; do
        [[ "$runs merge_train.sh " == *" ${s##*/} "* ]] \
            || { echo "  W8 merge-train.yml pins $s, and no run in tools/lint_gate_workflows.sh (pinned_run) shows it works outside the checkout"; bad=1; }
    done < <(sed -E 's/^[[:space:]]*#.*$//' "$root/.github/workflows/merge-train.yml" | sed -e ':a' -e '/\\$/N; s/\\\n//; ta' \
             | grep -E '^[[:space:]]*cp .*RUNNER_TEMP/train' | grep -oE '[^[:space:]"]+\.sh' | sort -u)
    # The pin step itself, run into an empty folder. Every check that it copies is asked its self-test there,
    # as the train asks it before it judges anything: one that reads a file of the repository which the step
    # leaves out fails for the train alone, and then nothing can land, its own mend included (#2281).
    local step
    step=$(awk '/^      - /{ on = /name: Pin the train and gate scripts/ } on && /^          /{ print substr($0, 11) }' \
        "$root/.github/workflows/merge-train.yml")
    mkdir -p "$t/runner"
    rc=0; out=$(cd "$root" && RUNNER_TEMP="$t/runner" bash -c "$step" 2>&1) || rc=$?
    if [ -z "$step" ] || [ "$rc" -ne 0 ]; then
        wrong "the step of merge-train.yml that pins the scripts does not run"
    else
        for s in "$t"/runner/train/*.py; do
            [ -e "$s" ] || { echo "  W8 merge-train.yml pins no check"; bad=1; continue; }
            rc=0; out=$(cd "$t/runner" && unset GH_TOKEN GITHUB_TOKEN && timeout 120 python3 "$s" --self-test 2>&1) || rc=$?
            [ "$rc" -eq 0 ] || wrong "${s##*/}, run from where merge-train.yml pins it, fails its self-test, so the train judges nothing"
        done
    fi
    return $bad
)

self_test() (
    local t fails=0
    t=$(mktemp -d "${TMPDIR:-/tmp}/lint_gate_wf.XXXXXX")
    trap 'rm -rf "$t"' EXIT
    mkdir -p "$t/act"; cat > "$t/act/action.yml" <<'ACTION'
runs:
  steps:
    # apt-get install commented-out-pkg is not read
    - run: |
        sudo apt-get install -y -qq gcc-multilib
        curl -sSL -o /tmp/x.tgz https://github.com/WebAssembly/wasi-sdk/releases/download/x.tgz
ACTION
    [ "$(installs "$t/act/action.yml")" = 'gcc-multilib|wasi-sdk' ] \
        || { echo "  self-test: the action's installs read as '$(installs "$t/act/action.yml")'"; fails=1; }
    expect() { # expect <pass|fail> <label> <yaml>
        rm -f "$t"/*.yml
        printf '%s\n' "$3" > "$t/w.yml"
        if lint "$t" "$t/act/action.yml" >/dev/null; then got=pass; else got=fail; fi
        if [ "$got" != "$1" ]; then echo "  self-test: '$2' should $1, did $got"; fails=1; fi
    }
    expect pass "the gate through the action" '
steps:
  # comment: ./blitz.sh check and gcc-multilib are fine to mention here
  - uses: ./.github/actions/blitz-gate-setup
  - run: .github/scripts/blitz_gate.sh blitz-checkpoint'
    expect pass "a step named after the check" '
steps:
  - name: blz check
    run: echo "tree passed blz check" && .github/scripts/blitz_gate.sh
  - uses: ./.github/actions/blitz-gate-setup'
    expect pass "a workflow that judges no tree" '
steps:
  - run: python3 tools/bench.py'
    expect fail "W1: a direct check" '
steps:
  - uses: ./.github/actions/blitz-gate-setup
  - run: ./blitz.sh check'
    expect fail "W1: the blz spelling" '
steps:
  - run: |
      blz check'
    expect fail "W1: a check after another command" '
steps:
  - run: make && ./blitz.sh check'
    expect fail "W2: the gate without its machine" '
steps:
  - run: .github/scripts/blitz_gate.sh'
    expect fail "W3: a downloaded toolchain" '
steps:
  - uses: ./.github/actions/blitz-gate-setup
  - run: curl -sSLO https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-35/x.tgz
  - run: .github/scripts/blitz_gate.sh'
    expect fail "W3: an inline toolchain" '
steps:
  - uses: ./.github/actions/blitz-gate-setup
  - run: sudo apt-get install -y gcc-multilib
  - run: .github/scripts/blitz_gate.sh'
    expect fail "W4: a seed read in a workflow" '
steps:
  - run: |
      git show blitz-checkpoint:build/output.c > build/seed.c
      gcc $BLZ_CSEM $BLZ_CSIZE -I lib build/seed.c -o build/blitzc'
    expect pass "W4: the compiler through its script" '
steps:
  - run: .github/scripts/head_compiler.sh'
    expect fail "W5: a schedule that reports nothing" '
on:
  schedule:
    - cron: "17 9 * * *"
jobs:
  j:
    steps:
      - run: python3 tools/bench.py'
    expect fail "W5: a report that misses the timeout" '
on:
  schedule:
    - cron: "17 9 * * *"
jobs:
  j:
    steps:
      - run: python3 tools/bench.py
      - if: failure()
        run: gh issue create --title x --body y'
    expect pass "W5: a schedule that reports a failure and a cancellation" '
on:
  schedule:
    - cron: "17 9 * * *"
jobs:
  j:
    steps:
      - run: python3 tools/bench.py
      - name: Report
        if: failure() || cancelled()
        run: gh issue comment 1 --body y'
    expect pass "W6: the switch, and a platform the runner is not" '
jobs:
  a:
    runs-on: ${{ fromJSON(vars.BLITZ_RUNS_ON || '"'"'["ubuntu-latest"]'"'"') }}
  b:
    runs-on: windows-latest'
    expect fail "W6: a hosted Linux runner named" '
jobs:
  a:
    runs-on: ubuntu-latest'
    expect fail "W6: a pinned Ubuntu release, in a list" '
jobs:
  a:
    runs-on: [ubuntu-24.04]'
    expect fail "W6: the switch beside a second Linux name" '
jobs:
  a:
    strategy:
      matrix:
        os: [ubuntu-latest]
    runs-on: ${{ fromJSON(vars.BLITZ_RUNS_ON || '"'"'["ubuntu-latest"]'"'"') }}'
    expect fail "W6: the switch with another fallback" '
jobs:
  a:
    runs-on: ${{ fromJSON(vars.BLITZ_RUNS_ON || '"'"'["ubuntu-22.04"]'"'"') }}'
    # W7 reads a repository: a switched job and the image record beside it.
    mkdir -p "$t/repo/.github/workflows" "$t/repo/.github/runner"
    cat > "$t/repo/.github/workflows/w.yml" <<'WF'
jobs:
  a:
    runs-on: ${{ fromJSON(vars.BLITZ_RUNS_ON || '["ubuntu-latest"]') }}
    steps:
      - run: |
          exec {held}< /dev/null; { frobnicate --all; } {said}> /dev/null
          if command -v plugh >/dev/null; then plugh; fi
  hosted:
    runs-on: windows-latest
    steps:
      - run: xyzzy
WF
    # W10: a RUN that installs refreshes the lists in itself, not in a layer above.
    expect_apt() { # expect_apt <pass|fail> <label> <Dockerfile>
        rm -rf "$t/dk"; mkdir -p "$t/dk/.github/runner"
        printf '%s\n' "$3" > "$t/dk/.github/runner/Dockerfile"
        if apt_lists "$t/dk" >/dev/null; then got=pass; else got=fail; fi
        if [ "$got" != "$1" ]; then echo "  self-test: '$2' should $1, did $got"; fails=1; fi
    }
    expect_apt pass "W10: update and install in one RUN, over continued lines" 'FROM x
RUN apt-get update -qq \
 && apt-get install -y gcc
# RUN apt-get install -y commented
RUN echo done'
    expect_apt fail "W10: an install that reads the lists of the RUN above" 'FROM x
RUN apt-get update -qq && apt-get install -y gcc
RUN apt-get install -y -qq clang-21 \
 && ln -s a b'
    expect_apt fail "W10: an update after the install it should precede" 'FROM x
RUN apt-get install -y gcc && apt-get update'
    rm -rf "$t/dk"; mkdir -p "$t/dk/.github"
    apt_lists "$t/dk" >/dev/null && { echo "  self-test: 'W10: no Dockerfile' should fail, did pass"; fails=1; }
    expect_image() { # expect_image <pass|fail> <label> <record lines>
        printf '%s\n' "$3" > "$t/repo/.github/runner/image_programs.txt"
        if image_record "$t/repo" "$derive" >/dev/null; then got=pass; else got=fail; fi
        if [ "$got" != "$1" ]; then echo "  self-test: '$2' should $1, did $got"; fails=1; fi
    }
    expect_image pass "W7: every program the switched job runs is recorded; a probed one need not be" '# header
frobnicate'
    expect_image fail "W7: a program the switched job runs is not recorded" '# header
plugh'
    rm -f "$t/repo/.github/runner/image_programs.txt"
    image_record "$t/repo" "$derive" >/dev/null \
        && { echo "  self-test: 'W7: no record' should fail, did pass"; fails=1; }
    # W9: a switched job's gh commands against a record of what one gh accepts.
    printf '# (gh version 1.0)\nissue list\t--json --repo -R -q\tnumber title\napi\t--paginate -f\t\n' > "$t/repo/.github/runner/image_gh.txt"
    expect_gh() { # expect_gh <pass|fail> <label> <what a failure names> <the job's commands>
        local said
        { printf 'jobs:\n  a:\n    runs-on: ${{ fromJSON(vars.BLITZ_RUNS_ON) }}\n    steps:\n      - run: |\n'
          sed 's/^/          /' <<<"$4"
          printf '  hosted:\n    runs-on: windows-latest\n    steps:\n      - run: gh issue list --hosted-only\n'; } > "$t/repo/.github/workflows/w.yml"
        if said=$(image_gh "$t/repo"); then got=pass; else got=fail; fi
        if [ "$got" != "$1" ] || ! grep -qF -- "$3" <<<"$said"; then echo "  self-test: '$2' should $1 naming '$3', did $got: $said"; fails=1; fi
    }
    expect_gh pass "W9: known commands, flags and fields" '' 'n=$(gh issue list -R "$r" --json number,title -q ".[0] --nope") && gh api --paginate "x?a=$(date)" -f a=b
# gh issue list --commented
echo "gh issue list --quoted"; command -v gh >/dev/null'
    expect_gh fail "W9: a field this gh does not know" 'does not know the --json field closingIssuesReferences' 'gh issue list --json number,closingIssuesReferences'
    expect_gh fail "W9: a flag this gh does not know" 'does not know --slurp' 'gh api --slurp --paginate x'
    expect_gh fail "W9: a short flag this gh does not know" 'does not know -Z' 'gh api -Zx y'
    expect_gh fail "W9: a command the record does not hold" '`gh issue pin`' 'if gh issue pin 3; then :; fi'
    expect_gh fail "W9: a field after a substitution and a continued line" 'field nope' 'x=$(gh issue list -R ${R:-a/b} -q "$(date -d "$(echo x)")" \
  --json nope | head)'
    expect_gh fail "W9: a field list held in a variable" 'not written out' 'gh issue list --json "$fields"'
    expect_gh fail "W9: a wrapped command" 'does not know --slurp' 'run timeout 5 gh api --slurp x'
    mkdir -p "$t/repo/tools"
    printf 'import subprocess\nsubprocess.run(["gh", "issue", "list", "--json", "pyfield", str(1)])\n' > "$t/repo/tools/asks.py"
    expect_gh fail "W9: a Python script's command" 'field pyfield' 'gh api x; python3 tools/asks.py --all'
    expect_gh pass "W9: a Python tool the job only self-tests" '' 'gh api x; python3 tools/asks.py --self-test'
    rm -f "$t/repo/.github/runner/image_gh.txt"
    expect_gh fail "W9: no record" 'does not exist' 'gh api x'
    # W16: a filtered listing of issues, in the shapes a script gives one.
    mkdir -p "$t/index/.github/scripts"
    expect_index() { # expect_index <pass|fail> <label> <the script's text>
        local said got
        printf '%s\n' "$3" > "$t/index/.github/scripts/w.sh"
        if said=$(index_reads "$t/index"); then got=pass; else got=fail; fi
        if [ "$got" != "$1" ] || { [ "$1" = fail ] && ! grep -qF '.github/scripts/issues.sh' <<<"$said"; }; then
            echo "  self-test: '$2' should $1, did $got: $said"; fails=1
        fi
    }
    expect_index fail "W16: by label" 'n=$(gh issue list --label bug --state open --json number)'
    expect_index fail "W16: by words, on a continued line" 'n=$(gh issue list -R "$r" --state open \
      --search "in:title x" --json number)'
    expect_index fail "W16: the short flag, after a value and a substitution" 'gh issue list -R "$(repo)" -q ".[0] | .n" -l bug'
    expect_index fail "W16: the other spelling" 'gh -R o/r issue ls --label=bug'
    expect_index fail "W16: flags in a variable" 'gh issue list "${args[@]}"'
    expect_index fail "W16: an option between the command's words" 'gh issue -R o/r list --label bug'
    expect_index fail "W16: the repository before the command" 'gh --repo o/r issue list --label bug'
    expect_index fail "W16: an option with its value attached" 'gh -Ro/r issue list --label bug'
    expect_index fail "W16: an argument that is an unquoted variable" 'gh issue list $F'
    expect_index pass "W16: a variable or a word as the value of its own flag, and a redirection" 'n=$(gh issue list -R "$r" --limit "$n" --json number --state $s -q ".[0] | $x" >> "$t/all" 2>/dev/null)
gh --repo "$GITHUB_REPOSITORY" issue list --limit $n --json number
gh issue view "$n" --json labels'
    expect_index fail "W16: inside a message" 'echo "open: $(gh issue list --label bug --json number --jq length) bugs"'
    expect_index fail "W16: the search command" 'gh search issues --repo o/r x'
    expect_index fail "W16: the search endpoint" 'gh api "search/issues?q=x"'
    expect_index fail "W16: a Python script" 'run(["gh", "issue", "list", "--label", "bug"])'
    expect_index fail "W16: a reason that is empty" '# search-index-ok:
gh issue list --label bug'
    expect_index fail "W16: a reason of another command" '# search-index-ok: printed
gh issue list --label bug
gh issue list --label debt'
    expect_index pass "W16: with its reason" '# search-index-ok: printed for a reader
# and nothing acts on it
gh issue list --label bug \
  --json number'
    expect_index pass "W16: no filter, the helper, a comment, what follows the command" 'gh issue list --state open --limit 5 | grep -l x
.github/scripts/issues.sh find bug "a --search b"
# gh issue list --label bug
gh pr list --label merge-ready'
    # W17's own: the test fails where a script reads the index again, or takes a failed read for none.
    expect_issues() { # expect_issues <label> <the script> <sed edit>
        mkdir -p "$t/w17/.github"; cp -r "$here/.github/scripts" "$here/.github/workflows" "$t/w17/.github/"
        sed -i "$3" "$t/w17/.github/$2"
        if cmp -s "$t/w17/.github/$2" "$here/.github/$2"; then echo "  self-test: 'W17: $1' changed nothing"; fails=1; fi
        "$t/w17/.github/scripts/issues_test.sh" > "$t/w17/said" 2>&1 \
            && { echo "  self-test: 'W17: $1' should fail, did pass"; fails=1; }
        return 0
    }
    # The cases of W8, W11, W17 and of W12's scripts are most of this self-test, and share nothing: four at a
    # time, each in a folder of its own. One that ends without its answer is a failure.
    local asides=0 d
    aside() { # aside <an expect_ function and what it is given>
        [ "$asides" -lt 4 ] || wait -n || true
        asides=$((asides + 1))
        ( t="$t/aside.$asides"; fails=0; mkdir "$t"; "$@" > "$t/said" 2>&1; echo "$fails" > "$t/fails" ) &
    }
    # W8 reads a repository's own scripts: this one's, then each with the line
    # that looked for tools/blzc.sh beside the script (#1266) put back.
    fresh_pin() {
        mkdir -p "$t/pin/.github/scripts" "$t/pin/.github/workflows" "$t/pin/tools"
        cp "$here/.github/scripts/blitz_gate.sh" "$here/.github/scripts/head_compiler.sh" "$here/.github/scripts/merge_train.sh" "$t/pin/.github/scripts/"
        cp "$here/tools/regen.sh" "$here/tools/blzc.sh" "$here/tools/check_order.py" "$t/pin/tools/"
        mkdir -p "$t/pin/tools/hooks"
        cp "$here/tools/generated.tsv" "$here/tools/lint_pr_body.py" "$here/tools/closing_issues.py" "$t/pin/tools/"
        cp "$here/tools/hooks/commit-msg" "$here/tools/hooks/ratchet_values.py" "$t/pin/tools/hooks/"
        cp "$here/.github/pull_request_template.md" "$t/pin/.github/"
        cp "$here/.github/workflows/merge-train.yml" "$t/pin/.github/workflows/"
    }
    expect_pin() { # expect_pin <pass|fail> <label> <what a failure names> [<file> <sed script>]
        local said
        fresh_pin
        if [ $# -gt 3 ]; then
            sed -i "$5" "$t/pin/$4"
            if cmp -s "$t/pin/$4" "$here/$4"; then echo "  self-test: '$2' changed nothing in $4"; fails=1; fi
        fi
        if said=$(pinned_run "$t/pin"); then got=pass; else got=fail; fi
        if [ "$got" != "$1" ] || ! grep -qF -- "$3" <<<"$said"; then echo "  self-test: '$2' should $1 naming '$3', did $got: $said"; fails=1; fi
    }
    aside expect_pin pass "W8: this repository's scripts" ''
    BLITZ_REGEN_HOOK='exit 1' aside expect_pin pass "W8: the same inside a train that regenerates files" ''
    aside expect_pin fail "W8: the gate finds blzc.sh by its own path" 'blitz_gate.sh, run from a copy' .github/scripts/blitz_gate.sh \
        's|^BLZC_SH=.*|BLZC_SH="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." \&\& pwd)/tools/blzc.sh"|'
    aside expect_pin fail "W8: head_compiler finds blzc.sh by its own path" 'head_compiler.sh, run from a copy' .github/scripts/head_compiler.sh \
        's|^BLZC_SH=.*|BLZC_SH="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." \&\& pwd)/tools/blzc.sh"|'
    aside expect_pin fail "W8: regen finds blzc.sh beside itself" 'regen.sh, run from a copy' tools/regen.sh \
        's|"$REGEN_STAGE/tools/blzc.sh"|"$HERE/blzc.sh"|'
    aside expect_pin fail "W8: a gate that does not ask for its helpers first" 'does not stop with exit 3' .github/scripts/blitz_gate.sh \
        's/^helpers || exit .*$//'
    aside expect_pin fail "W8: the intermediate is linked with HEAD's lib/" "the gate's intermediate is not linked" .github/scripts/blitz_gate.sh \
        's|-I build/seed_runtime/lib|-I lib|'
    aside expect_pin fail "W8: the seed is linked with HEAD's lib/" "the gate's seed is not linked" .github/scripts/blitz_gate.sh \
        's|-I build/seed_runtime/lib|-I lib|'
    aside expect_pin fail "W8: the seed is linked with the intermediate's lib/" 'the seed that builds an intermediate is not linked' .github/scripts/blitz_gate.sh \
        's|lib="$stage/seed/lib"|lib="$stage/lib"|'
    aside expect_pin fail "W8: --ask links the seed with the tree's lib/" 'the seed that --ask builds the tree with is not linked' .github/scripts/blitz_gate.sh \
        's|round lib=build/seed_runtime/lib|round lib=lib|'
    aside expect_pin fail "W8: --ask leaves the tree's compiler on the seed's lib/" "with the seed's runtime" .github/scripts/blitz_gate.sh \
        's|! diff -rq "$lib" lib|false|'
    aside expect_pin fail "W8: head_compiler links the seed with HEAD's lib/" "head_compiler.sh's seed is not linked" .github/scripts/head_compiler.sh \
        's|lib="$stage/seed/lib"|lib=lib|'
    aside expect_pin fail "W8: a refused question ends head_compiler" "is 'refused'" .github/scripts/head_compiler.sh \
        's|run_id="" why="could be looked up"|exit 1|'
    aside expect_pin fail "W8: a refused question is told as no kept C" "is 'refused'" .github/scripts/head_compiler.sh \
        's|GitHub refused the question for|There is no answer about|; s|why="could be looked up"|:|'
    aside expect_pin fail "W8: a newly pinned script with no run" 'pins tools/newly.sh' .github/workflows/merge-train.yml \
        's|tools/regen.sh tools/generated.tsv|tools/newly.sh &|'
    aside expect_pin fail "W8: a check that the train pins reads a file that it leaves out" 'closing_issues.py, run from where' tools/closing_issues.py \
        's|^    with tempfile.TemporaryDirectory(prefix="closing_issues.") as tmp:|    open(os.path.join(os.path.dirname(HERE), "tools", "l015_grid.py")).close()\n&|'
    aside expect_pin fail "W8: a file that a pinned check needs is not pinned" 'lint_pr_body.py, run from where' .github/workflows/merge-train.yml \
        's|^          cp .github/pull_request_template.md .*|          true|'
    # W11: the train with one line changed, on the case that line decides.
    expect_train() { # expect_train <label> <case> <sed script>
        local said
        mkdir -p "$t/train"; cp "$here/.github/scripts/merge_train_test.sh" "$t/train/"
        sed "$3" "$here/.github/scripts/merge_train.sh" > "$t/train/merge_train.sh"
        if cmp -s "$t/train/merge_train.sh" "$here/.github/scripts/merge_train.sh"; then echo "  self-test: 'W11: $1' changed nothing"; fails=1; fi
        if said=$(bash "$t/train/merge_train_test.sh" "$2" 2>&1); then echo "  self-test: 'W11: $1' should fail $2, did pass"; fails=1; fi
        grep -q "merge_train_test: " <<<"$said" || { echo "  self-test: 'W11: $1' does not say what is wrong: $said"; fails=1; }
    }
    aside expect_train "the one that fails alone is blamed without asking it on what the others leave" case_stands \
        's/^\( *\)ask "$n" "$step" again .*$/\1rc=1/'
    aside expect_train "the step is not asked of the tip" case_red_master 's/^\( *\)ask "" "$STEP" .*$/\1rc=0/'
    aside expect_train "only the first that fails alone is set aside" case_several 's/^        if \[ "$rc" -eq 1 \]; then ALONE+=("$n"); fi$/        if [ "$rc" -eq 1 ]; then ALONE+=("$n"); break; fi/'
    aside expect_train "one set aside lands on the step alone" case_stands 's/^        try_add "${stand\[@\]}" .*$/        ACCEPTED+=("${stand[@]}"); rc=0/'
    aside expect_train "a name that is none is asked" case_name 's| \&\& $2 ~ /^\[a-z0-9-\]+$/||'
    aside expect_train "a seed does not say what it was emitted from" case_stands 's/ (src @ $2)"/ of $2"/'
    aside expect_train "the commit that lands is not the one the gate passed" case_pending 's/^        ACCEPTED_TIP=$GATED$/        ACCEPTED_TIP=$BUILT_TIP/'
    aside expect_train "a run that a label started takes the listing's word" case_label_event 's/^    if \[ -n "$event" \] \&\&/    if false \&\&/'
    aside expect_train "a long gate is not said" case_gate_long 's/^    if \[ $((SECONDS - t0)) -gt $((GATE_MINUTES \* 30)) \]; then$/    if false; then/'
    aside expect_train "a pull request is merged whatever its closing issues say" case_closing 's/^            if closing_ok "$n"; then/            if true; then/'
    aside expect_train "the closing issues are asked once, on the first tree" case_closing_again 's/^            if closing_ok "$n"; then/            if [ -d "$OUT\/closing\/$n" ] || closing_ok "$n"; then/'
    aside expect_train "a description without the shape is gated" case_no_shape 's/^            elif \[ "$rc" -eq 1 \]; then$/            elif false; then/'
    aside expect_train "a checker that faults refuses the pull request" case_faults 's/^            if \[ "$rc" -ne 0 \] \&\& { .*$/            if false; then/'
    aside expect_train "a checker that fails its self-test judges" case_broken_checker 's/^    if \[ "$rc" -ne 0 \]; then$/    if false; then/'
    aside expect_train "an issue closed since it was judged is not seen" case_closes_since 's/^        if \[ "$now" != "$judged" \]; then$/        if false; then/'
    aside expect_train "no answer on what one closes lets it land" case_silent 's/^\( *\)|| { echo "::error::cannot read which issues .*$/\1|| now=$judged/'
    aside expect_train "a push during the run lands what it replaced" case_pushed 's/^        if \[ "$now" != "$want" \]; then$/        if false; then/'
    aside expect_train "one that GitHub does not show lands" case_pushed 's/^        now=$(pr_state "$n") || { rerun .*$/        now=$(pr_state "$n") || now=$want/'
    aside expect_train "a culprit is told of commits it has replaced" case_pushed_culprit 's/^    \[ "$now" = "OPEN|$2|true" \]$/    true/'
    aside expect_train "a kind of leaving is not asked for" case_pushed_culprit '0,/^        still "$n" "$head" || continue$/s///'
    aside expect_train "a culprit that GitHub does not show is passed over" case_pushed_culprit 's/ || { UNSAID+=("GitHub does not show #$1, .*$/ || return 1/'
    aside expect_train "a master that moved is overwritten" case_moved 's|git push "$REMOTE" "$final:refs/heads/master"|git push --force "$REMOTE" "$final:refs/heads/master"|'
    aside expect_train "a comment refused once is not tried again" case_flaky 's/^    for wait in .*; do$/    for wait in last; do/'
    aside expect_train "a label that is gone is an error" case_flaky '/"HTTP 404"/d'
    aside expect_train "judged on any master is judged on this one" case_mute 's/grep -qxF "judged on master $base"/grep -q "judged on master"/'
    aside expect_train "a long line fills the comment" case_comment 's/ | cut -c1-600 .*$//'
    aside expect_train "a faulted one is told again and again" case_told 's/^        if grep -qF "<!-- $mark $head -->" .*$/        if false; then/'
    aside expect_train "a fault that nobody heard leaves the run green" case_told 's/ || UNSAID+=("the check faulted on #$n, which was not told")/ || true/'
    aside expect_train "the label goes before the reason is said" case_mute 's/^    if comment "$n" "$body"; then unlabel "$n"; return 0; fi$/    unlabel "$n"; comment "$n" "$body" || true; return 0/'
    aside expect_train "a refused comment ends the run" case_mute_rerun 's/^    echo "::warning::GitHub refuses a comment on .*$/    exit 1/'
    aside expect_train "a reason that nobody heard leaves the run green" case_mute_all 's/^        if \[ "${#UNSAID\[@\]}" -gt 0 \]; then .*$/        ;;/'
    # W12: each kind of rename, and the rule itself broken.
    expect_way() { # expect_way <pass|fail> <label> <file> <sed script>
        local got=pass
        rm -rf "$t/way"; mkdir -p "$t/way/.github"; cp -r "$here/.github/workflows" "$here/.github/scripts" "$t/way/.github/"
        sed -i "$4" "$t/way/.github/$3"
        if [ "$1" = fail ] && cmp -s "$t/way/.github/$3" "$here/.github/$3"; then echo "  self-test: 'W12: $2' changed nothing"; fails=1; fi
        gives_way "$t/way" "$([[ "$3" == scripts/* ]] || echo calls)" > /dev/null || got=fail
        [ "$got" = "$1" ] || { echo "  self-test: 'W12: $2' should $1, did $got"; fails=1; }
    }
    aside expect_way fail "a step given by a variable" scripts/units_due.sh 's/nightly-units.yml "Measured"/nightly-units.yml "$STARTED"/'
    aside expect_way fail "work that ended while its question was asked is told as stopped" scripts/whole_tree.py 's/ and child.poll() is None//'
    aside expect_way fail "a 75 of the work's own reads as given away" scripts/gives_way.sh 's/-eq 75 . || exit "$rc"$/-eq 750 ] || exit "$rc"/'
    aside expect_way fail "what the work started goes on" scripts/whole_tree.py 's/^    if ctypes.*/    if False:/'
    aside expect_way fail "a night given away without end" scripts/gives_way.sh 's/^NIGHTS=3$/NIGHTS=30/'
    aside expect_issues "debt_sync reads the index again" scripts/debt_sync.sh 's/^issues=.*/issues=$(gh issue list --repo "$repo" --label debt --state all)/'
    aside expect_issues "a failed read is none" scripts/issues.sh 's/|| { echo "issues.sh: the issues of .*; return 1; }$/|| true/'
    aside expect_issues "one page is all" scripts/issues.sh 's/then add else/then .[0] else/'
    aside expect_issues "a workflow asks for words its title lacks" workflows/nightly-units.yml 's/find bug "nightly units"/find bug "nightly unit"/'
    wait
    for ((; asides > 0; asides--)); do
        d="$t/aside.$asides"
        [ "$(cat "$d/fails" 2>/dev/null)" = 0 ] && [ ! -s "$d/said" ] && continue
        cat "$d/said"; [ -s "$d/said" ] || echo "  self-test: case $asides of W8, W11, W12 and W17 ended without its answer"; fails=1
    done
    expect_way pass "as committed" workflows/nightly-bench.yml ''
    expect_way fail "the step that measures renamed" workflows/nightly-bench.yml 's/name: Measure$/name: Measure master/'
    expect_way fail "the step that gives way renamed" workflows/nightly-units.yml 's/name: Gave way to the merge train/name: Gave way/'
    expect_way fail "a week that asks nothing" workflows/vir-runs-weekly.yml '/gives_way.sh/d'
    expect_way fail "a week that asks before it begins alone" workflows/tc-grid-weekly.yml 's/^ *.github.scripts.gives_way.sh tc-grid-weekly.yml "Measured" while .$//'
    expect_way fail "a night whose limit grew" workflows/nightly-bench.yml 's/^    timeout-minutes: 30$/    timeout-minutes: 45/'
    expect_way fail "a run that was stopped says it measured" workflows/weekly-ablation.yml "s/^        if: steps.ablate.outcome == 'success' .*/        if: steps.ablate.outcome == 'success'/"
    expect_way fail "a run that was stopped says nothing" workflows/lc-attack-weekly.yml "s/ || env.GAVE_WAY == 'yes'//"
    # W14: a step of each workflow that reads an exit, as it was; and a script in a pipe.
    expect_exit() { # expect_exit <pass|fail> <label> <workflow> <sed script>
        local got=pass
        rm -rf "$t/exit"; mkdir -p "$t/exit/.github"; cp -r "$here/.github/workflows" "$t/exit/.github/"
        sed -i "$4" "$t/exit/.github/workflows/$3"
        if [ -n "$4" ] && cmp -s "$t/exit/.github/workflows/$3" "$here/.github/workflows/$3"; then echo "  self-test: 'W14: $2' changed nothing"; fails=1; fi
        exits_read "$t/exit" > /dev/null || got=fail
        [ "$got" = "$1" ] || { echo "  self-test: 'W14: $2' should $1, did $got"; fails=1; }
    }
    expect_exit pass "as committed" ci.yml ''
    expect_exit fail "an exit read after a pipe" vir-runs-weekly.yml 's/set +e -uo/set -uo/'
    expect_exit fail "an exit read after a command" weekly-ablation.yml 's/set +e -uo/set -uo/'
    expect_exit fail "a script in a pipe, on one line" nightly-units.yml 's|units_due.sh "${{ github.event_name }}" >>|units_due.sh x \| tee -a|'
    expect_exit fail "a script in a pipe, in a block" checkpoint-health.yml 's/set -euo pipefail/set -eu/'
    expect_exit pass "an exit kept by the command that failed" nightly-bench.yml 's/^          set -uo pipefail$/          set -euo pipefail/'
    # W15: what bash can't read, in each form a step has; and another shell's, which isn't bash's to read.
    expect_parse() { # expect_parse <pass|fail> <label> <file of .github> <sed script>
        local got=pass
        rm -rf "$t/parse"; mkdir -p "$t/parse/.github"; cp -r "$here/.github/workflows" "$here/.github/actions" "$t/parse/.github/"
        sed -i "$4" "$t/parse/.github/$3"
        if [ -n "$4" ] && cmp -s "$t/parse/.github/$3" "$here/.github/$3"; then echo "  self-test: 'W15: $2' changed nothing"; fails=1; fi
        steps_parse "$t/parse" > /dev/null || got=fail
        [ "$got" = "$1" ] || { echo "  self-test: 'W15: $2' should $1, did $got"; fails=1; }
    }
    expect_parse pass "as committed" workflows/ci.yml ''
    expect_parse fail "an apostrophe inside an expansion" workflows/weekly-dangle-scan.yml "s/What the scan said last:/The scan's last word:/"
    expect_parse fail "a quote with no end, on one line" workflows/weekly-dangle-scan.yml '/run: echo "This run gave/s/again\."/again./'
    expect_parse fail "an if with no end, in an action" actions/blitz-gate-setup/action.yml '0,/^      run: |$/s//      run: |\n        if true; then/'
    expect_parse fail "another shell's step, read as bash" workflows/stop-chain-platforms.yml '/^        shell: pwsh$/d'
    # W13: each job that runs the gate given less than one takes, and a step of one.
    expect_limit() { # expect_limit <pass|fail> <label> <what a failure names> <workflow> <sed script>
        local got=pass said
        rm -rf "$t/limit"; mkdir -p "$t/limit/.github/scripts"; cp -r "$here/.github/workflows" "$t/limit/.github/"; cp "$here/.github/scripts/blitz_gate.sh" "$t/limit/.github/scripts/"
        sed -i "$5" "$t/limit/.github/workflows/$4"
        if [ -n "$5" ] && cmp -s "$t/limit/.github/workflows/$4" "$here/.github/workflows/$4"; then echo "  self-test: 'W13: $2' changed nothing"; fails=1; fi
        said=$(gate_limits "$t/limit") || got=fail
        { [ "$got" = "$1" ] && grep -qF -- "$3" <<<"$said"; } || { echo "  self-test: 'W13: $2' should $1 naming '$3', did $got: $said"; fails=1; }
    }
    expect_limit pass "as committed" "" ci.yml ''
    expect_limit fail "ci's job, given what the gate took once" "ci.yml: the job check runs" ci.yml 's/^    timeout-minutes: 180$/    timeout-minutes: 30/'
    expect_limit fail "the release's" "release.yml: the job " release.yml 's/^    timeout-minutes: 180$/    timeout-minutes: 45 # was enough/'
    expect_limit fail "the train's" "merge-train.yml: the job test runs" merge-train.yml 's/^    timeout-minutes: 330$/    timeout-minutes: 179/'
    expect_limit pass "a job that runs no gate" "" merge-train.yml 's/^    timeout-minutes: 10$/    timeout-minutes: 1/'
    expect_limit pass "a job with no limit of its own" "" ci.yml '/^    timeout-minutes: 180$/d'
    expect_limit fail "a step's own" "ci.yml: a step of the job check runs" ci.yml 's|^\( *\)run: .github/scripts/blitz_gate.sh blitz-checkpoint$|&\n\1timeout-minutes: 60|'
    return $fails
)

# W12, of <root>: what the scripts say of themselves (left out for `calls`), and the calls, read off .github/, comments left out.
gives_way() {
    local root="$1" said call wf step name bad=0 n=0
    if [ "${2:-}" != calls ]; then said=$("$root/.github/scripts/gives_way.sh" --self-test 2>&1) || { sed 's/^/  W12 /' <<<"$said"; bad=1; }; fi
    while IFS= read -r call; do
        n=$((n + 1))
        wf=$(sed -n 's/^gives_way\.sh"* \([^ ]*\) .*/\1/p' <<<"$call"); step=$(sed -n 's/^[^ ]* [^ ]* "\([^"$]*\)"$/\1/p' <<<"$call")
        [ -n "$step" ] || { echo "  W12 a call that does not name its step in plain words: $call"; bad=1; continue; }
        for name in "$step" "Gave way to the merge train"; do
            grep -qxF -- "$name" < <(sed -n 's/^ *\(- \)*name: //p' "$root/.github/workflows/$wf" 2>/dev/null) \
                || { echo "  W12 $wf has no step named '$name', which gives_way.sh reads its nights by"; bad=1; }
        done
    done < <(grep -rhv '^ *#' "$root/.github/workflows" "$root/.github/scripts" --include='*.yml' --include='*_due.sh' \
                 | grep -o 'gives_way\.sh"* [a-z-]*\.yml "[^"]*"' || true)
    [ "$n" -gt 0 ] || { echo "  W12 no call of gives_way.sh was found: the calls are no longer read"; bad=1; }
    local f limit code calls
    calls=$(grep -rhv '^ *#' "$root/.github/workflows" "$root/.github/scripts" --include='*.yml' --include='*_due.sh' | grep 'gives_way\.sh' || true)
    for f in "$root"/.github/workflows/*.yml; do
        code=$(sed -E 's/^[[:space:]]*#.*$//' "$f"); wf=${f##*/}
        grep -qE '^  schedule:' <<<"$code" || continue
        limit=$(sed -n 's/^    timeout-minutes: *\([0-9]*\).*/\1/p' <<<"$code" | sort -n | tail -n 1)
        [ "${limit:-360}" -ge 30 ] || continue
        grep -qE "gives_way\\.sh\"* $wf \"[^\"]*\"( week [a-z]+)?( |\$)" <<<"$calls" \
            && ! { [ "${limit:-360}" -gt 30 ] && ! grep -qE "gives_way\\.sh $wf \"[^\"]*\" while " <<<"$code"; } \
            || { echo "  W12 $wf may hold the machine for ${limit:-360} minutes on a schedule, and does not ask gives_way.sh whether the merge train waits$([ "${limit:-360}" -le 30 ] || echo ", before it begins and while it works")"; bad=1; continue; }
        [ "${limit:-360}" -gt 30 ] || continue
        step=$(sed -n "s/.*gives_way\\.sh $wf \"\\([^\"]*\\)\" while .*/\\1/p" <<<"$code" | sort -u)     # one name, or none is found below
        [[ "$(grep -xA3 " *- name: $step" <<<"$code")" == *"env.GAVE_WAY != 'yes'"* ]] \
            || { echo "  W12 $wf: the step '$step' runs after work that was stopped to give way, so the run would count as one that measured"; bad=1; }
        [[ "$(grep -xA3 " *- name: Gave way to the merge train" <<<"$code")" == *"env.GAVE_WAY == 'yes'"* ]] \
            || { echo "  W12 $wf: work that was stopped to give way leaves a run that doesn't say so"; bad=1; }
    done
    return "$bad"
}

# W13, of <root>: a job is what stands under `jobs:` by two spaces, and a step what
# stands under it by six with a dash; comments left out.
gate_limits() {
    local root="$1" least bad=0
    least=$(bash "$root/.github/scripts/blitz_gate.sh" --minutes) || { echo "  W13 .github/scripts/blitz_gate.sh does not say how many minutes one gate is given"; return 1; }
    awk -v least="$least" '
        function limit(line) { sub(/.*timeout-minutes: */, "", line); return line + 0 }
        function step_ends() { if (step_runs && step_limit != "" && step_limit < least) wrong("a step of the job " job, step_limit); step_runs = 0; step_limit = "" }
        function job_ends() { step_ends(); if (runs) { n++; if (job_limit != "" && job_limit < least) wrong("the job " job, job_limit) } runs = 0; job_limit = "" }
        function wrong(what, has) { bad = 1; printf "  W13 %s: %s runs blitz_gate.sh and is given %d minutes, and one gate %d\n", file, what, has, least }
        FNR == 1 { job_ends(); jobs = 0; file = FILENAME; sub(/.*\//, "", file) }
        { sub(/^[ \t]*#.*/, ""); sub(/[ \t]+#[ \t].*/, "") }
        /^[^ ]/ { job_ends(); jobs = /^jobs:/; next }
        !jobs { next }
        /^  [^ ]/ { job_ends(); job = $1; sub(/:$/, "", job); next }
        /^      - / { step_ends() }
        /^    timeout-minutes:/ { job_limit = limit($0) }
        /^        timeout-minutes:|^      - timeout-minutes:/ { step_limit = limit($0) }
        /blitz_gate\.sh/ { runs = 1; step_runs = 1 }
        END { job_ends(); if (!n) { print "  W13 no job that runs blitz_gate.sh was found: the jobs are no longer read"; bad = 1 } exit bad }
    ' "$root"/.github/workflows/*.yml || bad=1
    return "$bad"
}

# W14, of <root>: a `run:` is what stands on its line or, after `run: |`, deeper than it.
exits_read() {
    awk '
        function ends() {
            if (block != "") {
                if (reads && !plus) wrong("reads an exit on a line of its own, and stops before it when the command fails: say `set +e`, or `|| code=$?`")
                if (pipes && !(block ~ /pipefail/)) wrong("hands what a script says through a pipe with no `pipefail`: when the script fails, the step passes")
            }
            block = ""; reads = pipes = plus = 0
        }
        function wrong(what) { bad = 1; printf "  W14 %s:%d %s\n", file, at, what }
        function line(l) {
            block = block l "\n"; runs++
            if (l ~ /^[ \t]*set \+[a-z]*e/) plus = 1
            if (l ~ /^[ \t]*[a-z_]+=\$(\?|\{PIPESTATUS\[[0-9]+\]\})/) reads = 1
            if (l ~ /(\.sh|\.py)[^|]*[^|]\|[^|]/) pipes = 1
        }
        FNR == 1 { ends(); file = FILENAME; sub(/.*\//, "", file) }
        { sub(/^[ \t]*#.*/, "") }
        block != "" && deep && (/^[ \t]*$/ || match($0, /[^ ]/) > col) { line($0); next }
        { ends(); deep = 0 }
        /^ *(- )?run: / { at = FNR; col = index($0, "run:"); deep = /run: [|>]/; l = $0; sub(/^ *(- )?run: *[|>]?/, "", l); line(l " ") }
        END { ends(); if (!runs) { print "  W14 no step was read"; bad = 1 } exit bad }
    ' "$1"/.github/workflows/*.yml
}

# W15, of <root>. What GitHub puts in place of `${{ … }}` is a word here.
steps_parse() {
    python3 - "$1" <<'PARSE'
import glob, json, os, re, subprocess, sys
root, seen, bad = sys.argv[1], 0, 0
for path in sorted(glob.glob(root + "/.github/workflows/*.yml") + glob.glob(root + "/.github/actions/*/action.yml")):
    lines = open(path).read().split("\n")
    for i, line in enumerate(lines):
        m = re.match(r"( *)(- +)?run: *(.*)$", line)
        if not m or line.lstrip().startswith("#"):
            continue
        key = len(m[1]) + len(m[2] or "")                    # the column of the step's keys
        deep = lambda l, n: not l.strip() or len(l) - len(l.lstrip()) >= n
        text = m[3].strip()
        if re.fullmatch(r"[|>][-+]?\d*", text):
            j = i + 1
            while j < len(lines) and deep(lines[j], key + 1):
                j += 1
            block = lines[i + 1:j]
            inside = next((len(l) - len(l.lstrip()) for l in block if l.strip()), 0)      # the block's own indent is its first line's
            text = (" " if text[0] == ">" else "\n").join(l[inside:] for l in block) + "\n"
        elif text[:1] == '"':
            text = json.loads(text)
        elif text[:1] == "'":
            text = text[1:-1].replace("''", "'")
        first = i
        while not re.match(" " * max(key - 2, 0) + "- ", lines[first]):
            first -= 1
        end = i + 1
        while end < len(lines) and deep(lines[end], key):
            end += 1
        shell = next((s[1] for l in lines[first:end] if (s := re.match(" " * max(key - 2, 0) + r"(?:- |  )shell: *(\S+)", l))), "bash")
        if shell not in ("bash", "sh"):
            continue
        seen += 1
        # It says nothing of a text that parses; what it warns of (a here-document with no end) is one that doesn't.
        said = subprocess.run(["bash", "-n"], input=re.sub(r"\$\{\{.*?\}\}", "x", text), capture_output=True, text=True).stderr
        if said:
            bad = 1
            print(f"  W15 {os.path.relpath(path, root)}:{i + 1} is a step that bash can't read, so it ends there: {said.strip().splitlines()[0]}")
if not seen:
    print("  W15 no step was read")
sys.exit(bad or not seen)
PARSE
}

here="$(cd "$(dirname "$0")/.." && pwd)"
# The derivation W7 reads, this checkout's own whichever repository is linted.
derive="$(cd "$(dirname "$0")/.." && pwd)/.github/runner/job_programs.py"
# W9's reader of gh commands and of the image's record, this checkout's own too.
asks_gh="$(dirname "$derive")/image_gh.py"

if [ "${1:-}" = --self-test ]; then
    self_test && echo "✓ lint_gate_workflows self-test: every rule fails on its violation" && exit 0
    exit 1
fi

root="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
# W11 is most of this lint's time, so it runs beside the others and is read in its place.
trains=$(mktemp "${TMPDIR:-/tmp}/lint_gate_w11.XXXXXX")
trap 'rm -f "$trains"' EXIT
"$root/.github/scripts/merge_train_test.sh" > "$trains" 2>&1 & w11_pid=$!
out=$(lint "$root/.github/workflows" "$root/.github/actions/blitz-gate-setup/action.yml") && st=0 || st=1
w7=$(image_record "$root" "$derive") || st=1
[ -z "$w7" ] || out=${out:+$out$'\n'}$w7
w9=$(image_gh "$root") || st=1
[ -z "$w9" ] || out=${out:+$out$'\n'}$w9
w16=$(index_reads "$root") || st=1
[ -z "$w16" ] || out=${out:+$out$'\n'}$w16
w17=$("$root/.github/scripts/issues_test.sh" 2>&1) || { st=1; out=${out:+$out$'\n'}$(sed 's/^/  W17 /' <<<"$w17"); }
w10=$(apt_lists "$root") || st=1
[ -z "$w10" ] || out=${out:+$out$'\n'}$w10
w8=$(pinned_run "$root") || st=1
[ -z "$w8" ] || out=${out:+$out$'\n'}$w8
w11=''
wait "$w11_pid" || { st=1; w11=$(cat "$trains"); [ -n "$w11" ] || w11='merge_train_test.sh failed and said nothing'; }
[ -z "$w11" ] || out=${out:+$out$'\n'}$(sed 's/^/  W11 /' <<<"$w11")
w12=$(gives_way "$root") || st=1
[ -z "$w12" ] || out=${out:+$out$'\n'}$w12
w14=$(exits_read "$root") || st=1
[ -z "$w14" ] || out=${out:+$out$'\n'}$w14
w15=$(steps_parse "$root") || st=1
[ -z "$w15" ] || out=${out:+$out$'\n'}$w15
w13=$(gate_limits "$root") || st=1
[ -z "$w13" ] || out=${out:+$out$'\n'}$w13
if [ $st -eq 0 ]; then
    echo "✓ every workflow that runs \`blz check\` runs it through blitz_gate.sh on the blitz-gate-setup machine; every compiler a workflow builds, through a script; every scheduled run that stops, reported; every Linux job on the BLITZ_RUNS_ON switch, and every program those jobs run held by the checked runner image; every gh command they give, known to its gh; every package a runner-image RUN installs, from lists it refreshed itself; every script the merge train pins, at work outside the checkout; and the train itself lands, blames and halves as it should on a toy repository; and a nightly run that gives way to it does so three nights at the most; and every job that runs the gate, given the time one takes; and every exit that a step reads, reached; and every step, one that bash can read; and no issue read from the search index, but to print it, and the helper finding what it leaves out"
else
    echo -e "\033[31m✗ the workflows break a rule of tools/lint_gate_workflows.sh:\033[0m"
    printf '%s\n' "$out"
    exit 1
fi
