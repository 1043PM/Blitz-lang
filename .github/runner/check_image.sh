#!/bin/bash
# Does the runner image hold every program the jobs it can take invoke?
#
# The programs come from the workflows themselves (job_programs.py: each job
# whose runs-on reads BLITZ_RUNS_ON, its run: steps, the composite actions it
# uses and every repository script they run, followed transitively). Each is
# looked up with `command -v` in a container of IMAGE:
#
#   required   absent → FAIL: a job would stop at "<program>: not found"
#   job:PKGS   the job installs PKGS itself (apt-get install, as on a hosted
#              runner); absent → PKGS are installed in a scratch container of
#              IMAGE, after `apt-get update` as the job does, and the program
#              must then be found — FAIL if not
#   probed     every script that runs it checks `command -v` first and skips
#              what needs it; absent → reported, not a failure
#
# A probe that did not run — no such image, a daemon error, an image without
# bash — fails. install.sh runs this on the image it built, before that image
# takes the runner's tag, and installs nothing if it fails. --record FILE
# writes the programs found to FILE (.github/runner/image_programs.txt), the
# list tools/lint_gate_workflows.sh W7 holds the workflows to.
#
# And can each compiler truth by execution builds with link its sanitizer runtime there,
# once the gate setup action has installed its packages (tools/asan_truth.py --probe)?
#
# And does its `gh` accept every command the jobs give it? A version that does
# not know a flag or a --json field refuses the command, as surely as an absent
# program (image_gh.py): that fails too, and --record writes what it accepts to
# image_gh.txt beside FILE, which W9 holds the workflows to.
# Usage: .github/runner/check_image.sh [--record FILE] IMAGE
set -euo pipefail
record=
[ "${1:-}" = --record ] && { record=${2:?usage: check_image.sh [--record FILE] IMAGE}; shift 2; }
image=${1:?usage: check_image.sh [--record FILE] IMAGE}
here=$(cd "$(dirname "$0")" && pwd)

list=$(python3 "$here/job_programs.py")
[ -n "$list" ] || { echo "check_image: job_programs.py found no programs" >&2; exit 1; }
mapfile -t progs < <(cut -f1 <<<"$list")
# The probe's last line says it ran to its end: a probe that did not run (no such image, a
# daemon error, an image without bash) is a failure, never an image that lacks nothing.
done_line="check_image: probe ran"
if ! probe=$(docker run --rm --network none --entrypoint bash "$image" \
        -c 'for c; do command -v "$c" >/dev/null || echo "$c"; done; echo "$0"' "$done_line" "${progs[@]}"); then
    echo "FAIL: the probe did not run in $image (docker run failed)"; exit 1
fi
[ "$(tail -n1 <<<"$probe")" = "$done_line" ] \
    || { echo "FAIL: the probe did not run to its end in $image"; exit 1; }
mapfile -t absent < <(sed '$d' <<<"$probe")

fail=0 probed=()
for p in "${absent[@]}"; do
    [ -n "$p" ] || continue
    line=$(awk -F'\t' -v p="$p" '$1 == p' <<<"$list")
    kind=$(cut -f2 <<<"$line") where=$(cut -f3 <<<"$line")
    case $kind in
        required)
            echo "FAIL: $p is not in $image ($where)"; fail=1 ;;
        job:*)
            pkgs=${kind#job:}
            if docker run --rm --entrypoint bash "$image" -c \
                'sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq --no-install-recommends "${@:2}" >/dev/null 2>&1 && command -v "$1" >/dev/null' \
                _ "$p" ${pkgs//,/ }; then
                echo "ok: $p is installed by its job (${pkgs//,/ }) — $where"
            else
                echo "FAIL: $p is not in $image, and installing ${pkgs//,/ } as its job does does not provide it ($where)"; fail=1
            fi ;;
        probed)
            probed+=("$p") ;;
    esac
done
[ ${#probed[@]} -eq 0 ] || echo "absent, and skipped by every script that runs it: ${probed[*]}"
# A program can be there and still not do what a job asks of it: truth by execution
# (tools/asan_truth.py) builds every program with each compiler of its BUILDS under
# -fsanitize=address, and a compiler whose sanitizer runtime is missing passes `command -v`
# and fails every run (#1399: clang-21 without libclang-rt-21-dev). The module's own probe
# is asked in a scratch container of IMAGE after the packages the gate setup action
# installs with apt-get, as a job has them; it names the compilers itself, so a compiler
# added to BUILDS is asked here too.
repo=$(cd "$here/../.." && pwd)
mapfile -t setup_pkgs < <(sed -E 's/^[[:space:]]*#.*$//' "$repo/.github/actions/blitz-gate-setup/action.yml" \
    | grep -oE 'apt-get[[:space:]]+install([[:space:]]+[^[:space:];&|]+)+' | tr ' \t' '\n\n' \
    | grep -vE '^(apt-get|install|-.*|)$' | sort -u)
if [ ${#setup_pkgs[@]} -eq 0 ]; then
    echo "FAIL: the gate setup action installs nothing this check can read"; fail=1
elif said=$(docker run --rm -v "$repo/tools/asan_truth.py:/tmp/asan_truth.py:ro" --entrypoint bash "$image" -c \
        'sudo apt-get update -qq >/dev/null && sudo apt-get install -y -qq --no-install-recommends "$@" >/dev/null 2>&1 && python3 -I /tmp/asan_truth.py --probe' \
        _ "${setup_pkgs[@]}" 2>&1); then
    echo "ok: $said — after the gate setup installs ${setup_pkgs[*]}"
else
    echo "FAIL: in $image, after the gate setup installs ${setup_pkgs[*]}: ${said:-the probe did not run}"; fail=1
fi
n=${#progs[@]}
gh_record=$(mktemp)
trap 'rm -f "$gh_record"' EXIT
python3 "$here/image_gh.py" --record "$image" > "$gh_record" || { echo "FAIL: what gh accepts could not be read from $image"; exit 1; }
if ! said=$(python3 "$here/image_gh.py" --check "$gh_record"); then
    sed 's/^/FAIL: /' <<<"$said"; fail=1
fi
[ $fail -eq 0 ] || exit 1
echo "check_image: $image's gh accepts every command its jobs give it"
echo "check_image: of the $n programs its jobs invoke, $image lacks none a job needs"
# The record tools/lint_gate_workflows.sh (W7) holds the workflows to: what this image was
# checked to hold, so `blz check` fails on a program a job gains that no image was checked for.
if [ -n "$record" ]; then
    { printf '%s\n' "# The programs the runner's jobs invoke that the last image check (.github/runner/check_image.sh," \
                     "# run by install.sh) found in the image or installed by the job itself; probed programs" \
                     "# the image lacks are not here. Rewritten by install.sh; tools/lint_gate_workflows.sh W7" \
                     "# fails on a program a switched job invokes that is not listed."
      awk -F'\t' 'NR==FNR { gone[$0] = 1; next } !($1 in gone) { print $1 }' \
          <(printf '%s\n' "${probed[@]}") <(printf '%s\n' "$list") | sort -u
    } > "$record.tmp" && mv "$record.tmp" "$record"
    cp "$gh_record" "$(dirname "$record")/image_gh.txt"
    echo "check_image: wrote $record and image_gh.txt beside it"
fi
