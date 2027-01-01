#!/usr/bin/env bash
#
# A COMPILATION THAT REPORTS NO DIAGNOSTIC ENTERS NO ERROR PATH.
#
# WHY. Some of the compiler's work exists only to word a diagnostic: the
# foreign-prior table (src/foreign_prior.blz, some two hundred rows built per
# question), the scan of std/ on disk for the module that declares a name, the
# near-miss searches over every declared name. Each is built on demand and never
# cached, on the premise that a correct program never asks. That premise is a
# claim about every CALLER, and nothing checked it: from 62e39ac6 the typechecker
# asked the prior table about every member access that resolved, and as rows
# were added the self-compile grew to 1083 MB peak RSS and 1.48 s before a
# measurement caught it (412780e1). The output never changed, so no test could.
#
# WHAT. Each such computation calls ErrorPath_enter (src/error_path.blz) first;
# under BLITZ_TRACE_ERROR_PATH the compiler writes one `error-path: <label>` line
# to stderr per entry. This gate compiles every .blz that is ours
# (tools/blz_corpus.sh all — the compiler's own src/main.blz included) with the
# variable set. A compilation that exits 0 and writes nothing else to stderr is
# CLEAN, and a clean compilation must write no trace line. A compilation that
# fails or reports anything (a warning included) is on a reporting path, where
# entering is the point; it is counted and not judged. A file holding a
# `test "…" rejects "…"` block reports by design: judging its unit IS the
# compilation's product, so it writes a `reports: rejects unit` line
# (ErrorPath_reports, src/error_path.blz) and is filed with the reporting ones —
# and control 4 below holds the line to being written.
#
# NON-VACUITY, three ways, every run:
#   1. Every label src/ passes to ErrorPath_enter has a CONTROL below — a broken
#      program that must fail AND trace that label. So a marker that stopped
#      firing (or a trace channel that stopped writing) fails the gate, and a new
#      marker without a control fails it too. The labels are read off src/, and
#      every call must spell its label as a literal so none can hide.
#   2. src/main.blz must be among the clean compilations: the largest program
#      we have, and the one whose cost the premise protects.
#   3. Measured once by hand, recorded in the commit that added this gate:
#      reverting 412780e1's member-access change makes it fail on the
#      self-compile and on most of the corpus.
#
# Usage: tools/lint_error_path.sh [blitzc]     (exit 1 on a violation)
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2
DEFAULT_BLITZC="$REPO/build/blitzc"
[ -f "$DEFAULT_BLITZC.exe" ] && DEFAULT_BLITZC="$DEFAULT_BLITZC.exe"
BLITZC="${1:-$DEFAULT_BLITZC}"
[ -x "$BLITZC" ] || { echo "✗ lint_error_path: no compiler at $BLITZC" >&2; exit 2; }
BLITZC="$(cd "$(dirname "$BLITZC")" && pwd)/$(basename "$BLITZC")"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/blitz_error_path.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
export BLITZ_TRACE_ERROR_PATH=1

# ── 1. Every marker is reached by a control. ─────────────────────────────────
calls=$(grep -n 'ErrorPath_enter(' src/*.blz | grep -v '^src/error_path.blz:')
bad_calls=$(printf '%s\n' "$calls" | grep -v -E 'ErrorPath_enter\([^,()]+, "[^"]+"\)' || true)
if [ -n "$bad_calls" ]; then
    echo "✗ ErrorPath_enter must be called with a literal label, so this gate can read it:" >&2
    printf '%s\n' "$bad_calls" | sed 's/^/    /' >&2
    exit 1
fi
LABELS=$(printf '%s\n' "$calls" | grep -oE 'ErrorPath_enter\([^,()]+, "[^"]+"\)' \
         | sed -E 's/.*"([^"]+)"\)$/\1/' | sort -u)
if [ -z "$LABELS" ]; then
    echo "✗ lint_error_path: no ErrorPath_enter call found in src/ — the extraction is broken, or the markers are gone." >&2
    exit 1
fi

# control <label> [<codes>] — the broken program on stdin must fail and trace <label>,
# with the diagnostics <codes> switched off where another check answers first.
declare -A CONTROL_OF=() OFF_OF=()
control() {
    local label="$1" slug="c$(( ${#CONTROL_OF[@]} + 1 ))"
    CONTROL_OF["$label"]="$slug"
    OFF_OF["$label"]="${2:-}"
    cat > "$WORK/$slug.blz"
}

control "foreign-prior table" <<'EOF'
fn main()
    let x = 5
    println(x)
end
EOF
control "nearest function name" <<'EOF'
fn print_value(n: i64)
    println(n)
end

fn main()
    print_valeu(1)
end
EOF
control "module-private scan" <<'EOF'
fn main()
    println(undeclared_name)
end
EOF
control "nearest type name" <<'EOF'
struct Point
    x: i64
end

fn origin(p: Poitn) -> i64
    return 0
end

fn main()
    println(1)
end
EOF
control "nearest field name" <<'EOF'
struct Point
    x: i64
end

fn main()
    const p = Point { x: 1 }
    println(p.xx)
end
EOF
control "nearest method name" <<'EOF'
struct Point
    x: i64
end

fn Point_get(p: *Point) -> i64
    return p.x
end

fn main()
    mut p = Point { x: 1 }
    println(p.gett())
end
EOF
control "std/ declaration scan" <<'EOF'
fn main()
    const x: f64 = 2.0
    println(x.sqrt())
end
EOF
control "arena-slot lookup" <<'EOF'
fn main()
    mut v: Vec<i64> = Vec.new(arena, 4)
    v.push(1)
end
EOF
control "std/ module listing" <<'EOF'
import "std/mathh.blz"

fn main()
    println(1)
end
EOF
control "private helper scan" <<'EOF'
@derive(Destroy)
struct Gone
    n: i64
end

fn main()
    println(1)
end
EOF
# (Codegen's own report has another code, E_COALESCE_UNTYPED: a switch takes a code from every stage.)
control "defect of the compiler" E_TYPE_UNRESOLVED <<'EOF'
struct P
    n: i64
end

fn show(f: fn(i64))
    println(f(1)?.n ?? 2)
end

fn main()
    show(println)
end
EOF

# Control 4: a compilation that judges a `rejects` block writes `reports:`, which
# is what files it with the reporting compilations and not the clean ones.
cat > "$WORK/rejects_ctl.blz" <<'EOF'
test "refused" rejects "E_ASSIGN_CONST"
    fn f()
        const n: i64 = 1
        n = 2
    end
end
EOF
if ! "$BLITZC" "$WORK/rejects_ctl.blz" "$WORK/rejects_ctl.c" > /dev/null 2> "$WORK/rejects_ctl.err"; then
    echo "✗ the rejects control did not compile:" >&2; head -n 5 "$WORK/rejects_ctl.err" | sed 's/^/    /' >&2; exit 1
fi
if ! grep -qxF "reports: rejects unit" "$WORK/rejects_ctl.err"; then
    echo "✗ a compilation that judged a rejects block did not write 'reports: rejects unit' — it would be counted clean and fail for what it is for." >&2
    exit 1
fi

CFAIL=0
while IFS= read -r label; do
    slug="${CONTROL_OF[$label]:-}"
    if [ -z "$slug" ]; then
        echo "✗ ErrorPath_enter label '$label' has no control in tools/lint_error_path.sh — add a broken program that reaches it." >&2
        CFAIL=1
        continue
    fi
    if BLITZ_ABLATE="${OFF_OF[$label]:+quiet,${OFF_OF[$label]}}" "$BLITZC" "$WORK/$slug.blz" "$WORK/$slug.c" > /dev/null 2> "$WORK/$slug.err"; then
        echo "✗ the control for '$label' compiled — it must be a program the compiler rejects." >&2
        CFAIL=1
    elif ! grep -qxF "error-path: $label" "$WORK/$slug.err"; then
        echo "✗ the control for '$label' was rejected without tracing that label — the marker no longer fires, or the trace channel is broken:" >&2
        head -n 5 "$WORK/$slug.err" | sed 's/^/    /' >&2
        CFAIL=1
    fi
done <<< "$LABELS"
for label in "${!CONTROL_OF[@]}"; do
    if ! grep -qxF "$label" <<< "$LABELS"; then
        echo "✗ tools/lint_error_path.sh has a control for '$label', which no ErrorPath_enter in src/ names — remove it with its marker." >&2
        CFAIL=1
    fi
done
[ "$CFAIL" -eq 0 ] || exit 1

# ── 2. No clean compilation enters an error path. ────────────────────────────
# The corpus compiled once with the trace on (tools/corpus_emit.sh). Per input,
# "<verdict>\t<file>\t<labels>" — verdict: clean | entered | reported. The pass
# has every trace channel on, so "anything else on stderr" means a line no
# channel wrote (corpus_emit.sh --trace-lines) — or the one note a compile of
# the compiler's own source always prints, that it is checked under the widened
# reading of `unkept(...)` (LcUnkept_report_reading,
# DEBT(unkept-handles-self-compile)): a statement of the reading, not a report
# of the program, so src/main.blz is still a clean compilation.
TRACE_LINES="$(tools/corpus_emit.sh --trace-lines)|^note: unkept-reading: "
PASS="$(tools/corpus_emit.sh --for "$BLITZC")" || exit 2
[ "$PASS" = "${BLITZ_CORPUS_EMIT:-}" ] || OWN_PASS="$PASS"
trap 'rm -rf "$WORK" ${OWN_PASS:+"$OWN_PASS"}' EXIT
# Which of them hold a line no channel wrote, and which an entry, asked of all the
# files at once: a grep to each file was most of this gate's time. A grep that
# faults (2: a file that is not there) is no answer, and the gate stops.
matching() {   # matching <list> <grep's arguments…> — the .err files grep names, one per line
    local out="$1" rc=0; shift
    cut -f1 "$PASS/index.tsv" | sed 's|.*|u/&.err|' \
        | (cd "$PASS" && xargs -n 500 sh -c 'grep "$@"; [ $? -le 1 ]' grep "$@") > "$out" || rc=$?
    [ "$rc" -eq 0 ] || { echo "✗ lint_error_path: the pass's reports could not be read (grep $*)" >&2; exit 2; }
}
matching "$WORK/said" -lvE -e "$TRACE_LINES" --
matching "$WORK/traced" -l -e '^error-path: ' --
declare -A SAID=() TRACED=()
while IFS= read -r err; do SAID["$err"]=1; done < "$WORK/said"
while IFS= read -r err; do TRACED["$err"]=1; done < "$WORK/traced"
while IFS=$'\t' read -r key rc f; do
    err="$PASS/u/$key.err"
    if [ "$rc" != 0 ] || [ -n "${SAID["u/$key.err"]:-}" ]; then
        printf 'reported\t%s\t\n' "$f"
    elif [ -n "${TRACED["u/$key.err"]:-}" ]; then
        printf 'entered\t%s\t%s\n' "$f" "$(grep '^error-path: ' "$err" | sort | uniq -c | sed -E 's/^ *([0-9]+) error-path: (.*)$/\2 ×\1/' | paste -sd ';' -)"
    else
        printf 'clean\t%s\t\n' "$f"
    fi
done < "$PASS/index.tsv" > "$WORK/results.tsv"

# ── 3. No program of the repository gets to what only a hole of the typechecker lets through. ──
# Codegen reports there what the typechecker was to refuse (CodeGen_defect, CodeGen_unsettled), and the
# author is told that the compiler is at fault. Read off every input's trace, a refused one's and a
# `rejects` block's included. HOLES are the files that get there through a hole already filed: a file
# not in it is a new hole, and one that no longer gets there leaves it.
HOLES="test/test_coalesce_rejects.blz test/test_fstring_rejects.blz"   # each is #2277
matching "$WORK/holes" -lxF -e 'error-path: defect of the compiler' --
FOUND=$(while IFS=$'\t' read -r key rc f; do grep -qxF "u/$key.err" "$WORK/holes" && printf '%s\n' "${f#./}"; done < "$PASS/index.tsv" | sort)
NEW=$(comm -23 <(printf '%s\n' "$FOUND") <(tr ' ' '\n' <<< "$HOLES" | sort))
GONE=$(comm -13 <(printf '%s\n' "$FOUND") <(tr ' ' '\n' <<< "$HOLES" | sort))
if [ -n "$NEW" ]; then
    echo "✗ the typechecker let a program through to a diagnostic of codegen that only its hole can reach (CodeGen_defect). File it, or close the hole:" >&2
    printf '%s\n' "$NEW" | sed 's/^/    /' >&2
    exit 1
fi
if [ -n "$GONE" ]; then
    echo "✗ no hole of the typechecker is met any more in these — take them out of HOLES in tools/lint_error_path.sh:" >&2
    printf '%s\n' "$GONE" | sed 's/^/    /' >&2
    exit 1
fi

n_clean=$(grep -c '^clean' "$WORK/results.tsv" || true)
n_entered=$(grep -c '^entered' "$WORK/results.tsv" || true)
n_reported=$(grep -c '^reported' "$WORK/results.tsv" || true)

if ! grep -qE $'^clean\t(\\./)?src/main\\.blz\t' "$WORK/results.tsv"; then
    if grep -qE $'^entered\t(\\./)?src/main\\.blz\t' "$WORK/results.tsv"; then
        :   # reported below with the others
    else
        echo "✗ src/main.blz did not compile cleanly under the trace — the gate has nothing to protect." >&2
        exit 1
    fi
fi
if [ "$n_entered" -gt 0 ]; then
    echo "✗ $n_entered clean compilation(s) entered an error path — work that exists only to word a diagnostic ran for a program that has none:" >&2
    grep '^entered' "$WORK/results.tsv" | sort | awk -F'\t' 'NR <= 20 {printf "    %s: %s\n", $2, $3}' >&2
    echo "  Ask the error-only computation only once the failure is established (412780e1 is the worked example)." >&2
    exit 1
fi
echo "✅ error paths: $(printf '%s\n' "$LABELS" | grep -c .) marker(s), each reached by its control; $n_clean clean compilation(s) entered none ($n_reported reported a diagnostic and were not judged)."
