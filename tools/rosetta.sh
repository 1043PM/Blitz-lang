#!/usr/bin/env bash
#
# THE ROSETTA CORPUS GATE — every entry under rosetta/ compiles, runs, prints
# exactly its pinned output, carries a certificate that matches what the
# compiler says TODAY, and demonstrates every counterexample it claims; and the
# corpus as a whole covers the set it is derived from.
#
# Run it as `blz rosetta` (the launcher supplies BLZ_CWARN, the C the build
# accepts, from its one definition in blitz.sh). `blz check` runs it in full.
#
#   blz rosetta                      every entry + the completeness lint
#   blz rosetta 003_generics ...     just those entries (no completeness lint)
#   blz rosetta --regen [entry ...]  rewrite cert.json from the compiler
#   blz rosetta --self-test          prove each failure mode below still fires
#   blz rosetta --lint-only          the idiom axis alone, without running anything
#
# AN ENTRY (rosetta/<NNN>_<slug>/):
#   task.md        the statement — an INPUT, written for a reader who has never
#                  seen Blitz, so it carries no ```blitz fence. The ablation in
#                  R59 §6 hands this file to a model cold.
#   main.blz       the canonical solution. Its header carries the metadata the
#                  lint reads: `// tier: <1|2|3>`, one `// idiom: <slug>` per
#                  canonical idiom (docs/ai/IDIOMS.md) it teaches, and for tier 2 the
#                  external task it answers (`// task: ...`).
#   expected.txt   the pinned stdout. The program runs with the entry
#                  directory as its working directory (so `input/` resolves)
#                  and must exit 0.
#   cert.json      the certificate: decl index + hashes (`graph dump`), V/L/C
#                  verdicts, effects and the grant of main (`api` full mode), and the `blz doc`
#                  projection. GENERATED — `--regen` writes it — and diffed on
#                  every run, so a program edited without regenerating fails.
#   rejects/*_bad.blz  optional counterexamples: `// EXPECT-DIAGNOSTIC: <code>`
#                  plus a `❌` on the offending line. Each must be rejected by
#                  a BLITZ diagnostic carrying that code, and when the
#                  diagnostic names a line it must be the marked one — the
#                  doc_snippets.sh rule, so a fixture cannot pass by failing
#                  for some other reason somewhere else.
#                  A counterexample whose rejection depends on HOW it is compiled
#                  says so in header comments, each on a line of its own —
#                    // MODE: compile|run|verify   the command word (default compile)
#                    // MODE: build                the Blitz compiler takes it, and the C
#                                                  compiler reports the code of its C
#                    // FLAGS: <flags>             extra flags, between the mode and the file
#                    // ENV: NAME=value -NAME      the compile's environment (`-NAME` unsets)
#                    // FIXTURE: <dir>|-           compile in a private scratch directory
#                                                  seeded from rejects/fixtures/<dir>/ (a
#                                                  blitz.toml, a blitz.lock, ...); `-` is empty
#                  — so a flag value, an entry point only `run` asks for, a manifest
#                  or a missing std/ is expressible by the same rule as any program
#                  text. Each key is proven to matter by --self-test.
#   retrospective.md   tier 3 only (R60 §7-C). A separate file and not
#                  a task.md section, because task.md is handed to a model and
#                  a retrospective describes the solution.
#   blitz.toml + packages/<name>/   a PROJECT entry: each packages/<name>/ is
#                  built into a throwaway file:// registry, the entry is copied
#                  to a scratch dir, its [registry] is pointed at that registry
#                  and `blz install` runs for real before anything compiles.
#                  The one harness-side rewrite, and it is to the mirror URL
#                  only: a file:// URL must be absolute and the corpus cannot
#                  know where it is checked out.
#
# COMPLETENESS (full runs only). Both axes are READ OFF docs/ai/IDIOMS.md, never listed
# here — a hand-picked list is the ad-hoc shape GR#8 bans, applied to content:
#   idioms  every `###` heading under `## Canonical Idioms` must be claimed by
#           an entry's `// idiom:` line, and every claim must name a heading
#           that still exists. The slug is the heading text before ` — `,
#           lowercased, non-alphanumerics folded to `-`.
#   codes   every diagnostic code those sections NAME must be emitted by some
#           entry — a counterexample's rejection, or, for C001/C002 (which are
#           informational: a contract PROVED or kept as a RUNTIME check), a
#           contract in the entry's own certificate. No code is exempt: a code
#           whose trigger is a manifest, an environment or a flag is shown by a
#           counterexample that declares it (MODE / FLAGS / ENV / FIXTURE above).
#
# WHAT IT DOES NOT PROMISE. An `// idiom:` claim is the author's claim; the lint
# checks it names a real idiom and that the program runs, not that the program
# teaches the idiom well. That is the architect review R59 §8 demands
# before promotion, and no gate can confer it.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO" || exit 2
# shellcheck source=tools/cflags.sh
. "$REPO/tools/cflags.sh"
# shellcheck source=tools/blz_emit.sh
. "$REPO/tools/blz_emit.sh"     # the compile whose C is linked goes through it
# shellcheck source=tools/rosetta_project.sh
. "$REPO/tools/rosetta_project.sh"   # a project entry's scratch registry + install
if [ -z "${BLZ_CWARN+x}" ]; then
    echo "rosetta.sh: BLZ_CWARN is unset — run it as \`blz rosetta\`, which supplies it" >&2
    exit 2
fi
BLITZC="${BLITZC:-$REPO/build/blitzc}"
[ -x "$BLITZC" ] || { echo "✗ no compiler at $BLITZC — run \`blz rebuild\`" >&2; exit 2; }
export BLITZ_HOME="$REPO"
# The corpus is a verdict on every entry, so a composition explored only up to
# --verify-limit fails it, in the entry's build and its certificate alike, and a
# counterexample can demonstrate V004-PARTIAL (Verifier_partial_fails, #33).
export BLITZ_VERIFY_STRICT=1

ROOT="${ROSETTA_ROOT:-$REPO/rosetta}"
CLAUDE_MD="${ROSETTA_CLAUDE_MD:-$REPO/docs/ai/IDIOMS.md}"   # the idiom bodies (CLAUDE.md keeps a digest)
CODE_RE='(E_[A-Z_]+|L00[0-9](-[A-Z])?|L01[0-9]|V00[0-9]|C00[0-9]|G0[01][0-9]|N00[0-9]|T0[0-9][0-9])'

red()   { printf '\033[31m%s\033[0m\n' "$*"; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }

# ── the derived sets ────────────────────────────────────────────────────────
idiom_section() {   # the `## Canonical Idioms` part of docs/ai/IDIOMS.md
    awk '/^## Canonical Idioms/{f=1; next} /^## /{f=0} f' "$CLAUDE_MD"
}
# EVIDENCE(ros-slug): the slug is the heading before the dash, lowercased and folded to `-`
idiom_slug() {      # heading text -> slug
    sed -E 's/^### //; s/ — .*//' | tr 'A-Z' 'a-z' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//'
}
# EVIDENCE(ros-tier1): the idioms are the `###` headings of IDIOMS.md
# EVIDENCE(ros-derived): the set is read off the headings, not listed
idiom_slugs() { idiom_section | grep '^### ' | idiom_slug; }
# EVIDENCE(ros-codes-axis): the codes are read off the idiom sections
idiom_codes() {     # "<code>\t<slug>" for every code a section names
    # One awk pass: the slug is folded the same way idiom_slug does it, and every
    # code on a line is emitted. Word boundaries are checked by hand (awk EREs
    # have no \b), so `XE_FOO` or `E_FOOx` is not read as `E_FOO`.
    idiom_section | awk -v re="$CODE_RE" '
        /^### / {
            h = $0; sub(/^### /, "", h); sub(/ — .*/, "", h); h = tolower(h)
            gsub(/[^a-z0-9]+/, "-", h); gsub(/^-+|-+$/, "", h); next
        }
        h != "" {
            line = $0
            while (match(line, re)) {
                pre = (RSTART > 1) ? substr(line, RSTART - 1, 1) : " "
                post = substr(line, RSTART + RLENGTH, 1)
                if (pre !~ /[A-Za-z0-9_]/ && post !~ /[A-Za-z0-9_]/)
                    print substr(line, RSTART, RLENGTH) "\t" h
                line = substr(line, RSTART + RLENGTH)
            }
        }' | sort -u
}

# ── one entry ───────────────────────────────────────────────────────────────
# Writes $OUT/<name>/{status,codes,log}. status is "ok" or "fail".
run_entry() {
    local dir="$1" mode="$2" name out w fails=0
    name="$(basename "$dir")"
    out="$WORK/$name"; w="$out/w"
    mkdir -p "$w"
    : > "$out/codes"; : > "$out/log"; : > "$out/notes"
    fail() { echo "  ✗ $name: $*" >> "$out/log"; fails=$((fails + 1)); }

    # structure
    # EVIDENCE(ros-entry): an entry without its task, program or output fails
    # EVIDENCE(tour-rosetta): each entry has its task, program and output
    for f in task.md main.blz expected.txt; do
        [ -f "$dir/$f" ] || fail "missing $f"
    done
    # EVIDENCE(ros-entry): an entry without its certificate fails
    [ "$mode" = regen ] || [ -f "$dir/cert.json" ] || fail "missing cert.json — run \`blz rosetta --regen $name\`"
    if [ ! -f "$dir/main.blz" ]; then echo fail > "$out/status"; return; fi
    local tier
    # EVIDENCE(ros-meta): the tier is read off main.blz
    tier=$(sed -n 's|^// tier:[[:space:]]*\([0-9]\).*|\1|p' "$dir/main.blz" | head -1)
    # EVIDENCE(ros-meta): a main.blz without a tier line fails
    case "$tier" in
        1|2|3) ;;
        *) fail "main.blz has no \`// tier: <1|2|3>\` header line" ;;
    esac
    # EVIDENCE(ros-tier2): a tier-2 entry without `// task:` fails
    # EVIDENCE(ros-tier2-line): a tier-2 entry names its task in `// task:`
    if [ "$tier" = 2 ] && ! grep -q '^// task: ' "$dir/main.blz"; then
        fail "a tier-2 entry names the external task it answers (\`// task: ...\`)"
    fi
    # EVIDENCE(ros-tier3): a tier-3 entry without retrospective.md fails
    if [ "$tier" = 3 ] && [ ! -f "$dir/retrospective.md" ]; then
        fail "a tier-3 entry carries retrospective.md (R60 §7-C)"
    fi
    # EVIDENCE(ros-task): a task.md with a blitz block fails
    if [ -f "$dir/task.md" ] && grep -q '^[[:space:]]*```blitz' "$dir/task.md"; then
        fail "task.md holds a \`\`\`blitz block — it is the statement, handed to a model cold"
    fi
    # The statement and the oracle state the output ONCE each, so they must be
    # the same text: task.md's `## Output` block is what a model is asked to
    # print, expected.txt is what the canonical program does print.
    # EVIDENCE(ros-task): a task.md with no `## Output`, or one that differs from expected.txt, fails
    if [ -f "$dir/task.md" ] && [ -f "$dir/expected.txt" ]; then
        awk '/^## Output/{s=1; next} /^## /{s=0} s && /^```/{ if (f) exit; f=1; next } s && f' "$dir/task.md" > "$w/task_output.txt"
        if ! grep -q '^## Output' "$dir/task.md"; then
            fail "task.md has no \`## Output\` section holding the exact expected output"
        elif ! diff -q "$w/task_output.txt" "$dir/expected.txt" > /dev/null; then
            fail "task.md's \`## Output\` block and expected.txt disagree:"
            head -n 12 < <(diff -u "$w/task_output.txt" "$dir/expected.txt") | sed 's/^/      /' >> "$out/log"
        fi
    fi

    # where it compiles: in place, or as an installed project copy
    # Compile from the repo root with a repo-relative path: a path the
    # compiler bakes into a diagnostic or a `checked` message must not depend
    # on where the corpus is checked out.
    # It RUNS in a copy of its directory: what it writes — a file it makes, the
    # directory a write grant names, which the binary creates at startup
    # (R73 §3.2) — lands in the copy, never in the corpus.
    local cdir="$REPO" src="${dir#"$REPO"/}/main.blz" rundir="$w/run"
    cp -R "$dir" "$rundir"
    if [ -f "$dir/blitz.toml" ]; then
        if ! rosetta_project "$dir" "$w" "$REPO"; then
            fail "blz install failed:"; head -n 5 "$w/install.log" | sed 's/^/      /' >> "$out/log"
            echo fail > "$out/status"; return
        fi
        cdir="$w/proj"; src="main.blz"; rundir="$w/proj"
    fi

    # compile + link + run + diff
    # EVIDENCE(ros-fails): a compile failure, another output or another certificate fails the entry
    # EVIDENCE(ros-guarantees): the certificate of an entry is made again and compared
    # EVIDENCE(tour-rosetta): each entry is compiled, run and its output and certificate compared
    # EVIDENCE(readme-rosetta-covers): an entry whose output or certificate differs fails
    if ! (cd "$cdir" && blz_emit "$w/main.c" "$BLITZC" "$src") > "$w/main.err" 2>&1; then
        fail "does not compile:"; head -n 8 "$w/main.err" | sed 's/^/      /' >> "$out/log"
    else
        if ! gcc $BLZ_CSEM $BLZ_CSIZE -I "$REPO/lib" "$w/main.c" -o "$w/main.bin" -O0 ${BLZ_ROSETTA_CDEFS:-} -lm $(blz_extern_libs "$w/main.c") $BLZ_CWARN > "$w/gcc.err" 2>&1; then
            fail "gcc rejects the emitted C:"; head -n 8 "$w/gcc.err" | sed 's/^/      /' >> "$out/log"
        elif ! BLZ_JUDGE="$BLITZC" blz_extern_ask "" gcc "$w/main.c" $BLZ_CSEM $BLZ_CSIZE -I "$REPO/lib" -O0 > "$w/gcc.err" 2>&1; then
            fail "a binding of a C function is refused:"; head -n 8 "$w/gcc.err" | sed 's/^/      /' >> "$out/log"
        else
            local rc
            (cd "$rundir" && timeout 60 "$w/main.bin" > "$w/stdout.txt" 2> "$w/stderr.txt")
            rc=$?
            [ "$rc" -eq 0 ] || { fail "exits $rc (stderr: $(head -c 300 "$w/stderr.txt" | tr '\n' ' '))"; }
            # EVIDENCE(readme-rosetta-covers): an entry whose output differs from its pinned one fails
            if [ -f "$dir/expected.txt" ] && ! diff -u "$dir/expected.txt" "$w/stdout.txt" > "$w/diff" 2>&1; then
                fail "stdout differs from expected.txt:"; head -20 "$w/diff" | sed 's/^/      /' >> "$out/log"
            fi
        fi

        # the certificate
        # EVIDENCE(ros-fails): a certificate that differs from the pinned one fails the entry
        # EVIDENCE(ros-guarantees): the certificate of an entry is made again and compared with the pinned one
        # EVIDENCE(readme-rosetta-covers): an entry whose certificate differs from its pinned one fails
        if gen_cert "$name" "$cdir" "$src" "$w" "$dir" > "$w/cert.json" 2> "$w/cert.err"; then
            # C001/C002 are informational — the verifier reporting a contract it
            # PROVED or lowered to a RUNTIME check — so they are exercised by a
            # program that compiles, not by a counterexample. Read off this
            # entry's own certificate, never off the compile's stderr: that also
            # carries the stdlib's contracts, which would satisfy the axis for
            # every entry that merely imports std/vec.blz.
            # EVIDENCE(ros-cnotes): C001 and C002 are read off the certificate of the entry
            jq -r '.contracts[].status' "$w/cert.json" | sed -n 's/^proven$/C001/p; s/^runtime$/C002/p' >> "$out/codes"
            # EVIDENCE(ros-cnotes): the certificate is compared with the one on disk
            if [ "$mode" = regen ]; then
                cp "$w/cert.json" "$dir/cert.json"
            elif [ -f "$dir/cert.json" ] && ! diff -u "$dir/cert.json" "$w/cert.json" > "$w/cert.diff" 2>&1; then
                fail "cert.json is stale — the compiler now certifies something else (\`blz rosetta --regen $name\` after reviewing):"
                head -16 "$w/cert.diff" | sed 's/^/      /' >> "$out/log"
            fi
        else
            fail "could not generate the certificate:"; head -n 5 "$w/cert.err" | sed 's/^/      /' >> "$out/log"
        fi
    fi

    # counterexamples
    local rj code ln
    # EVIDENCE(ros-guarantees): each counterexample of an entry is compiled and must be refused
    # EVIDENCE(ros-rejects): a counterexample that compiles, lacks the code or names another line fails
    # EVIDENCE(ros-line1): a diagnostic that names a line must name the marked one
    for rj in "$dir"/rejects/*.blz; do
        [ -f "$rj" ] || continue
        local rn; rn="rejects/$(basename "$rj")"
        # EVIDENCE(ros-reject-file): a counterexample is a file named *_bad.blz
        case "$rj" in *_bad.blz) ;; *) fail "$rn: a counterexample is named *_bad.blz" ;; esac
        # EVIDENCE(ros-reject-header): the code is read off an EXPECT-DIAGNOSTIC line
        code=$(sed -n 's|.*// EXPECT-DIAGNOSTIC:[[:space:]]*\([^[:space:]]*\).*|\1|p' "$rj" | head -1)
        # EVIDENCE(ros-reject-header): the offending line is the one marked
        ln=$(grep -n '❌' "$rj" | head -1 | cut -d: -f1)
        # EVIDENCE(ros-reject-header): a file without the code line fails
        [ -n "$code" ] || { fail "$rn: no \`// EXPECT-DIAGNOSTIC: <code>\` line"; continue; }
        # EVIDENCE(ros-reject-header): a file without the mark fails
        [ -n "$ln" ] || { fail "$rn: no ❌ marks the offending line"; continue; }
        # How it is compiled. Four things a counterexample may need that the
        # default (`blitzc <file> <out.c>` from the repo root, in the entry's own
        # project when it has one) cannot give it, each declared in a header
        # comment so the file says what it is rejected UNDER:
        #   // MODE: compile|run|verify   the command word (default compile)
        #   // MODE: build                 the code is one that the C compiler reports, of the C that
        #                                 this file is compiled to (what a header's macro says is known there)
        #   // FLAGS: <flags>             extra command-line flags, between the mode and the file
        #   // ENV: NAME=value -NAME      the compile's environment (`-NAME` unsets it)
        #   // FIXTURE: <dir>|-           compile in a private scratch directory seeded
        #                                 from rejects/fixtures/<dir>/ (`-`: an empty one)
        # A value ends at its first ` //`, so the line may carry the ❌ that marks
        # the offending thing when it is a flag, an environment or a manifest and
        # not a source line.
        local mode flags renv fixture
        # EVIDENCE(ros-mode-word): MODE picks the command word, `compile` without it
        # EVIDENCE(ros-default): without a MODE line it is compiled
        # EVIDENCE(ros-headers): each header line is read
        mode=$(reject_header "$rj" MODE);       mode="${mode:-compile}"
        # EVIDENCE(ros-headers): the FLAGS line is read
        flags=$(reject_header "$rj" FLAGS)
        # EVIDENCE(ros-headers): the ENV line is read
        renv=$(reject_header "$rj" ENV)
        # EVIDENCE(ros-headers): the FIXTURE line is read
        fixture=$(reject_header "$rj" FIXTURE)
        # EVIDENCE(ros-mode-word): the command words
        case "$mode" in compile|run|verify|build) ;; *) fail "$rn: // MODE: is compile, run, verify or build, not '$mode'"; continue ;; esac
        # EVIDENCE(ros-default): without a header it is compiled from the root of the repository
        local rsrc="$rj" rcdir="$REPO"
        # EVIDENCE(ros-fixture-header): FIXTURE compiles in a private folder, empty for `-` or seeded from rejects/fixtures/
        # EVIDENCE(ros-fixture): the private folder holds the fixture and the counterexample, nothing else
        # EVIDENCE(ros-headers-when): a FIXTURE line changes where the file is compiled
        # EVIDENCE(ros-default): in the installed project, when the entry has a blitz.toml
        if [ -n "$fixture" ]; then
            # Private: nothing of the entry, the repo's std/ or its manifests is
            # in reach but what the fixture puts there, so a manifest or a
            # missing std/ is the whole of the state the diagnostic is about.
            local fx="$w/fixture"
            rm -rf "$fx"; mkdir -p "$fx"
            if [ "$fixture" != - ]; then
                [ -d "$dir/rejects/fixtures/$fixture" ] \
                    || { fail "$rn: // FIXTURE: $fixture — no rejects/fixtures/$fixture/"; continue; }
                cp -r "$dir/rejects/fixtures/$fixture/." "$fx/"
            fi
            cp "$rj" "$fx/$(basename "$rj")"; rsrc="$(basename "$rj")"; rcdir="$fx"
        elif [ -f "$dir/blitz.toml" ]; then
            cp "$rj" "$cdir/$(basename "$rj")"; rsrc="$(basename "$rj")"; rcdir="$cdir"
        fi
        local renv_args=() item rargs=()
        # EVIDENCE(ros-env): `NAME=value` sets and `-NAME` unsets
        # EVIDENCE(ros-headers-when): an ENV line changes the environment
        # EVIDENCE(ros-headers): what ENV changes
        for item in $renv; do
            case "$item" in -*) renv_args+=(-u "${item#-}") ;; *) renv_args+=("$item") ;; esac
        done
        # EVIDENCE(ros-mode-word): `compile` and `build` pass no command word, the others do
        # EVIDENCE(ros-flags): the command word comes first
        # EVIDENCE(ros-headers-when): a MODE line changes the command
        case "$mode" in compile|build) ;; *) rargs+=("$mode") ;; esac
        # shellcheck disable=SC2206
        # EVIDENCE(ros-flags): the FLAGS stand before the file
        # EVIDENCE(ros-default): the file comes after the flags
        # EVIDENCE(ros-headers-when): a FLAGS line changes the command
        # EVIDENCE(ros-headers): what FLAGS changes
        rargs+=($flags "$rsrc")
        # EVIDENCE(ros-default): the C file is the second argument
        # EVIDENCE(ros-mode-word): `verify` takes no output file
        [ "$mode" = verify ] || rargs+=("$w/reject.c")
        rm -f "$w/reject.c"
        # EVIDENCE(ros-reject-file): a counterexample that compiles fails
        # EVIDENCE(ros-env): the environment is given to the compile
        # EVIDENCE(ros-mode-build): under MODE: build the C is compiled by the C compiler
        # EVIDENCE(readme-rosetta-covers): a counterexample that compiles fails
        if (cd "$rcdir" && env "${renv_args[@]}" "$BLITZC" "${rargs[@]}") > "$w/reject.err" 2>&1 && {
            [ "$mode" != build ] || {
                gcc $BLZ_CSEM $BLZ_CSIZE -I "$REPO/lib" "$w/reject.c" -o "$w/reject.bin" -O0 -lm $(blz_extern_libs "$w/reject.c") $BLZ_CWARN > "$w/reject.err" 2>&1 &&
                    BLZ_JUDGE="$BLITZC" blz_extern_ask "" gcc "$w/reject.c" $BLZ_CSEM $BLZ_CSIZE -I "$REPO/lib" -O0 >> "$w/reject.err" 2>&1
            }
        }; then
            fail "$rn: COMPILES — it claims a rejection ($code) the compiler does not make"
            continue
        fi
        # EVIDENCE(ros-mode-build): under MODE: build the Blitz compiler must take the file
        if [ "$mode" = build ] && [ ! -s "$w/reject.c" ]; then
            fail "$rn: // MODE: build, and the Blitz compiler refuses it: $(grep -m1 -E 'Error|E_' "$w/reject.err" | head -c 200)"
            continue
        fi
        local other=""
        # EVIDENCE(ros-mode-build): the errors of the C compiler are read
        [ "$mode" != build ] || other=$(awk -v code="$code" '/(^|[: ])error:/ && !index($0, code) && !said { said = 1; print substr($0, 1, 200) }' "$w/reject.err")
        # EVIDENCE(ros-mode-build): any other C error fails the counterexample
        if [ -n "$other" ]; then
            fail "$rn: the C compiler reports more than $code: $other"
            continue
        fi
        if ! grep -q "$code" "$w/reject.err"; then
            fail "$rn: rejected, but not with $code — got: $(grep -m1 -E 'Error|error|[A-Z][0-9]{3}|E_' "$w/reject.err" | head -c 200)"
            continue
        fi
        # A diagnostic carrying the code that names a line must name the marked one.
        #
        # The one way past a mismatch is loud and self-closing: the fixture
        # carries `// DEBT(<slug>)` for a known compiler defect in how that
        # diagnostic reports its line, and ROADMAP.md answers the slug. The
        # mismatch is then printed rather than hidden, and the moment the
        # compiler reports the right line the marker FAILS the gate, so the debt
        # cannot outlive its defect.
        local lines debt
        lines=$(grep "$code" "$w/reject.err" | grep -oE '(at line |\.blz:)[0-9]+' | grep -oE '[0-9]+$' | sort -u)
        debt=$(grep -oE 'DEBT\([a-z0-9-]+\)' "$rj" | head -1 | sed -E 's/DEBT\((.*)\)/\1/')
        if [ -n "$lines" ] && ! grep -qx "$ln" <<< "$lines"; then
            if [ -z "$debt" ]; then
                fail "$rn: $code fires at line $(echo $lines | tr ' ' ','), not at the ❌ line $ln"
                continue
            fi
            if ! grep -q "DEBT($debt)" "$REPO/docs/ai/ROADMAP.md"; then
                fail "$rn: DEBT($debt) has no entry in docs/ai/ROADMAP.md naming what closes it"
                continue
            fi
            echo "  ! $name: $rn: $code reports line $(echo $lines | tr ' ' ','), not the ❌ line $ln — DEBT($debt)" >> "$out/notes"
        elif [ -n "$debt" ]; then
            fail "$rn: DEBT($debt) is closed — $code now fires at the ❌ line; remove the marker"
            continue
        fi
        echo "$code" >> "$out/codes"
    done

    [ "$fails" -eq 0 ] && echo ok > "$out/status" || echo fail > "$out/status"
}

# The value of a counterexample's `// <KEY>: …` header line: what follows the colon,
# up to the first ` //` (the line may carry the ❌), trimmed; "" when it has none.
# EVIDENCE(ros-headers): a header is a line of its own, and its value ends at the first ` //`
reject_header() {   # <file> <KEY>
    sed -n -E "/^\/\/ $2:/{s|^// $2:[[:space:]]*||; s|[[:space:]]*//.*\$||; s|[[:space:]]+\$||; p; q;}" "$1"
}

# cert.json: the decl index, the verdicts and the doc projection, normalized so
# the file depends on the PROGRAM and not on where or when it was compiled —
# no paths (a row's `file` is spelled as the compile was invoked), no cache-hit
# flags, no timings. The certificate `api`
# returns covers the whole import closure (std/vec.blz's contracts included), so
# every section is narrowed to the declarations the ENTRY owns: main.blz plus
# any module file beside it, never rejects/ or packages/.
# EVIDENCE(ros-guarantees): what the certificate holds: state machines, contracts, effects, doc
# EVIDENCE(ros-entry): what the certificate is made of
gen_cert() {
    local name="$1" cdir="$2" src="$3" w="$4" dir="$5" api f rel pre
    api=$(cd "$cdir" && printf '{"mode":"full","source":"%s"}' "$src" | "$BLITZC" api) || return 1
    printf '%s' "$api" | jq -e '.success == true' > /dev/null || { head -c 600 <<< "$api" >&2; return 1; }
    pre="$(dirname "$src")"; [ "$pre" = . ] && pre="" || pre="$pre/"
    : > "$w/dumps.jsonl"
    while IFS= read -r f; do
        rel="${f#"$dir"/}"
        (cd "$cdir" && "$BLITZC" graph dump "$pre$rel") > "$w/dump.json" || { head -c 600 "$w/dump.json" >&2; return 1; }
        jq -c --arg file "$rel" '{file: $file, dump: .}' "$w/dump.json" >> "$w/dumps.jsonl"
    done < <(printf '%s\n' "$dir/main.blz"; find "$dir" -name '*.blz' -not -path "$dir/main.blz" \
                 -not -path "$dir/rejects/*" -not -path "$dir/packages/*" | sort)
    (cd "$cdir" && "$BLITZC" doc "$src") | sed '1s|^# Behavioral document: .*|# Behavioral document: main.blz|' > "$w/doc.md" || return 1
    jq -n --arg entry "$name" --argjson api "$api" --slurpfile dumps "$w/dumps.jsonl" --rawfile doc "$w/doc.md" '
        ([$dumps[] | .file as $file | .dump.decls[] | select(.kind != "import") | . + {file: $file}]) as $decls
        | ($decls | map(select(.kind == "fn") | .name)) as $fns
        | ($fns + ($decls | map(select(.kind == "test") | "test \"" + .name + "\""))) as $callers
        | ($decls | map(select(.kind == "machine") | .name)) as $machines
        | ($decls | map(select(.kind == "compose") | .name)) as $composes
        | ($api.certificate) as $c
        | ($c.effects | to_entries | map(select(.key | endswith("_functions")))) as $fx
        | {
            entry: $entry,
            files: ([$dumps[] | {key: .file, value: .dump.file_hash}] | from_entries),
            decls: ($decls | map({id, is_pub, hash} + (if .file == "main.blz" then {} else {file} end))),
            guarantees: $c.guarantees,
            state_machines: (($c.verification.state_machines // []) | map(select(.name as $n | $machines | index($n)) | del(.file))),
            compositions: (($c.verification.compositions // []) | map(select(.name as $n | $composes | index($n)) | del(.file))),
            contracts: (($c.contracts // []) | map(select(.fn as $n | $fns | index($n)) | del(.file))),
            call_sites: (($c.call_sites // []) | map(select(.caller as $n | $callers | index($n)) | del(.file))),
            effects: ($fns | map(. as $f
                        | {key: $f, value: ([$fx[] | select(.value | index($f)) | .key | sub("_functions$"; "")] | first // "unanalyzed")})
                      | from_entries),
            capabilities: $c.capabilities,
            grant: (($c.grant // null) | if . then .file = "main.blz" | .files.bounds |= map(.file |= sub(".*/"; "")) | .network.bounds |= map(.file |= sub(".*/"; "")) else . end),
            doc: ($doc | rtrimstr("\n") | split("\n"))
          }'
}

# ── self-test: each failure mode, demonstrated against a copy ───────────────
# A gate nobody has watched fail is worse than none. The corpus is copied, then
# damaged four ways; each run must fail and name the damage.
self_test() (
    local st; st="$(mktemp -d)"; trap 'rm -rf "$st"' EXIT
    local e1 e2 slug rc
    cp -r "$ROOT" "$st/rosetta"
    e1=$(ls -d "$st"/rosetta/[0-9][0-9][0-9]_*/ | head -1); e1="${e1%/}"
    # (1) an idiom only one entry claims, with that entry deleted
    slug=$(grep -h '^// idiom: ' "$st"/rosetta/*/main.blz | sort | uniq -u | head -1 | sed 's|^// idiom: ||')
    e2=$(grep -l "^// idiom: $slug\$" "$st"/rosetta/*/main.blz | head -1); e2="$(dirname "$e2")"
    rm -rf "$e2"
    ROSETTA_ROOT="$st/rosetta" "$0" --lint-only > "$st/o1" 2>&1; rc=$?
    { [ "$rc" -ne 0 ] && grep -q "idiom '$slug'" "$st/o1"; } \
        || { red "✗ self-test: deleting the only entry for '$slug' did not fail the idiom lint"; return 1; }
    # (2) a corrupted expected.txt   (3) a stale cert.json   (4) a counterexample that compiles
    echo "a line the program never prints" >> "$e1/expected.txt"
    ROSETTA_ROOT="$st/rosetta" "$0" "$(basename "$e1")" > "$st/o2" 2>&1; rc=$?
    { [ "$rc" -ne 0 ] && grep -q 'stdout differs from expected.txt' "$st/o2"; } \
        || { red "✗ self-test: a corrupted expected.txt did not fail"; return 1; }
    cp "$ROOT/$(basename "$e1")/expected.txt" "$e1/expected.txt"
    printf '\nfn rosetta_self_test_drift() -> i64\n    return 1\nend\n' >> "$e1/main.blz"
    ROSETTA_ROOT="$st/rosetta" "$0" "$(basename "$e1")" > "$st/o3" 2>&1; rc=$?
    { [ "$rc" -ne 0 ] && grep -q 'cert.json is stale' "$st/o3"; } \
        || { red "✗ self-test: editing main.blz without regenerating cert.json did not fail"; return 1; }
    cp "$ROOT/$(basename "$e1")/main.blz" "$e1/main.blz"
    mkdir -p "$e1/rejects"
    printf '// EXPECT-DIAGNOSTIC: E_ARITY\nfn main()\n    const x: i64 = 1   // ❌\nend\n' > "$e1/rejects/self_test_bad.blz"
    ROSETTA_ROOT="$st/rosetta" "$0" "$(basename "$e1")" > "$st/o4" 2>&1; rc=$?
    { [ "$rc" -ne 0 ] && grep -q 'COMPILES' "$st/o4"; } \
        || { red "✗ self-test: a counterexample that compiles did not fail"; return 1; }
    # (5) the code axis: every code the idioms name but one, marked exercised
    local drop
    drop=$(idiom_codes | cut -f1 | sort -u | head -1)
    rm -rf "$st/rosetta"; cp -r "$ROOT" "$st/rosetta"
    idiom_codes | cut -f1 | sort -u | grep -vx "$drop" > "$st/codes"
    ROSETTA_ROOT="$st/rosetta" ROSETTA_CODES_FILE="$st/codes" "$0" --lint-only > "$st/o5" 2>&1; rc=$?
    { [ "$rc" -ne 0 ] && grep -q "$drop .*is exercised by no entry" "$st/o5"; } \
        || { red "✗ self-test: a code no entry exercises ($drop) did not fail the code lint"; return 1; }
    # (6) the header of a counterexample: each key says what the file is rejected
    # UNDER, so blanking it must change the compile. Taken from whichever
    # counterexample declares the key first, and blanked rather than deleted so
    # no line moves — the failure has to be the compile's, not a line mismatch.
    local key hf he
    # EVIDENCE(ros-selftest): each header key is blanked in one counterexample and the compile must change
    for key in MODE FLAGS ENV FIXTURE; do
        rm -rf "$st/rosetta"; cp -r "$ROOT" "$st/rosetta"
        hf=$(grep -l "^// $key:" "$st"/rosetta/*/rejects/*_bad.blz 2>/dev/null | head -1)
        [ -n "$hf" ] || { red "✗ self-test: no counterexample declares // $key: — the header key is unproven"; return 1; }
        he=$(basename "$(dirname "$(dirname "$hf")")")
        sed -i -e "s|^// $key:.*[[:space:]]//|//|" -e "s|^// $key:.*|//|" "$hf"   # a trailing ` // ❌ …` survives
        ROSETTA_ROOT="$st/rosetta" "$0" "$he" > "$st/o6" 2>&1; rc=$?
        { [ "$rc" -ne 0 ] && grep -qE "$(basename "$hf"): (COMPILES|rejected, but not with)" "$st/o6"; } \
            || { red "✗ self-test: blanking // $key: in $he/rejects/$(basename "$hf") did not change how it is compiled"; return 1; }
    done
    green "✅ rosetta self-test: a deleted entry, an unexercised code, a corrupted expected.txt, a stale cert.json, a compiling counterexample and a blanked MODE/FLAGS/ENV/FIXTURE header each fail"
    return 0
)

# ── completeness ────────────────────────────────────────────────────────────
# EVIDENCE(readme-rosetta-covers): an idiom of IDIOMS.md with no entry fails
lint_corpus() {   # $1 = file of exercised codes, or "" to skip the code axis
    local bad=0 d n slug
    # entry names: NNN_slug, unique numbers
    for d in "$ROOT"/*/; do
        d="${d%/}"; n="$(basename "$d")"
        [[ "$n" =~ ^[0-9]{3}_[a-z0-9_]+$ ]] || { red "  ✗ rosetta/$n: an entry is named <NNN>_<slug> (lowercase, underscores)"; bad=1; }
    done
    local dup
    dup=$(ls -d "$ROOT"/[0-9][0-9][0-9]_*/ 2>/dev/null | xargs -n1 basename | cut -c1-3 | sort | uniq -d)
    [ -z "$dup" ] || { red "  ✗ entry numbers used twice: $dup"; bad=1; }

    # idioms, both directions
    local slugs claims
    slugs="$(idiom_slugs)"
    [ -n "$slugs" ] || { red "  ✗ read no idiom headings out of $CLAUDE_MD — the section anchor moved?"; return 1; }
    # EVIDENCE(ros-idiom-line): the `// idiom:` lines of main.blz are read
    # EVIDENCE(ros-meta): the idiom lines are read
    claims="$(grep -H '^// idiom: ' "$ROOT"/*/main.blz 2>/dev/null)"
    # EVIDENCE(ros-tier1): an idiom heading with no entry fails
    # EVIDENCE(ros-derived): an idiom with no entry fails
    # EVIDENCE(ros-codes): a new idiom heading fails until an entry claims it
    # EVIDENCE(ros-idiom-line): each idiom is looked for in the `// idiom:` lines
    # EVIDENCE(ros-slug): the slug of the heading is looked for
    # EVIDENCE(contrib-digest): a new idiom without a rosetta entry fails
    # EVIDENCE(readme-rosetta-covers): an idiom of IDIOMS.md with no entry fails
    # EVIDENCE(tour-rosetta): each canonical idiom has an entry
    while IFS= read -r slug; do
        grep -q ":// idiom: $slug\$" <<< "$claims" \
            || { red "  ✗ idiom '$slug' (docs/ai/IDIOMS.md) has no rosetta entry"; bad=1; }
    done <<< "$slugs"
    # EVIDENCE(ros-derived): an entry that claims no heading fails
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        slug="${line##*// idiom: }"
        grep -qx "$slug" <<< "$slugs" \
            || { red "  ✗ ${line%%:*}: claims idiom '$slug', which docs/ai/IDIOMS.md does not have (renamed or retired?)"; bad=1; }
    done <<< "$claims"

    # codes
    if [ -n "$1" ]; then
        local code slugs_for ic
        ic="$(idiom_codes)"
        # EVIDENCE(ros-codes-axis): a code that no counterexample gets fails
        # EVIDENCE(ros-codes): a new code an idiom names fails until it is exercised
        while IFS= read -r code; do
            grep -qx "$code" "$1" && continue
            slugs_for=$(printf "%s\n" "$ic" | awk -F'\t' -v c="$code" '$1==c{print $2}' | paste -sd, -)
            red "  ✗ $code (named by: $slugs_for) is exercised by no entry — add a counterexample under rejects/"; bad=1
        done < <(printf "%s\n" "$ic" | cut -f1 | sort -u)
    fi
    return $bad
}

# ── main ────────────────────────────────────────────────────────────────────
MODE=check; FILTER=()
for a in "$@"; do
    case "$a" in
        --regen)     MODE=regen ;;
        --self-test) MODE=selftest ;;
        --lint-only) MODE=lint ;;
        --worker)    MODE=worker ;;
        -*)          echo "rosetta.sh: unknown flag $a" >&2; exit 2 ;;
        *)           FILTER+=("${a%/}") ;;
    esac
done

if [ "$MODE" = selftest ]; then self_test; exit $?; fi
[ -d "$ROOT" ] || { red "✗ no corpus at $ROOT"; exit 1; }
if [ "$MODE" = lint ]; then
    # ROSETTA_CODES_FILE: a list of exercised codes to lint the code axis against
    # without running the corpus — the self-test's handle on that axis.
    lint_corpus "${ROSETTA_CODES_FILE:-}" || { red "✗ rosetta: the corpus is incomplete"; exit 1; }
    exit 0
fi
if [ "$MODE" = worker ]; then   # internal: `--worker <mode> <dir> <work>`
    # The unit tools/verifier_ablation.py charges this entry's diagnostics to.
    export BLITZ_DIAG_UNIT="${BLITZ_DIAG_UNIT:-rosetta/$(basename "${FILTER[1]}")}"
    WORK="${FILTER[2]}"; run_entry "${FILTER[1]}" "${FILTER[0]}"; exit 0
fi

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
ENTRIES=()
if [ ${#FILTER[@]} -gt 0 ]; then
    for f in "${FILTER[@]}"; do
        f="$(basename "$f")"
        [ -d "$ROOT/$f" ] || { red "✗ no entry rosetta/$f"; exit 1; }
        ENTRIES+=("$ROOT/$f")
    done
else
    for d in "$ROOT"/[0-9][0-9][0-9]_*/; do ENTRIES+=("${d%/}"); done
fi

WMODE=check; [ "$MODE" = regen ] && WMODE=regen
. "$REPO/tools/fanout.sh"   # the width: jobs lowered to what memory holds
printf '%s\0' "${ENTRIES[@]}" \
    | xargs -0 -P "$(blz_fanout_jobs)" -I{} "$0" --worker "$WMODE" {} "$WORK"

FAILED=0; PASSED=0
for d in "${ENTRIES[@]}"; do
    n="$(basename "$d")"
    if [ "$(cat "$WORK/$n/status" 2>/dev/null)" = ok ]; then
        PASSED=$((PASSED + 1))
    else
        FAILED=$((FAILED + 1)); cat "$WORK/$n/log" 2>/dev/null || red "  ✗ $n: the worker produced no result"
    fi
done
cat "$WORK"/*/codes 2>/dev/null | sort -u > "$WORK/codes.all"
# Tolerated-by-DEBT mismatches are printed every run, never summarized away.
cat "$WORK"/*/notes 2>/dev/null | while IFS= read -r l; do printf '\033[33m%s\033[0m\n' "$l"; done

LINT_BAD=0
if [ ${#FILTER[@]} -eq 0 ]; then
    lint_corpus "$WORK/codes.all" || LINT_BAD=1
fi
if [ "$FAILED" -gt 0 ] || [ "$LINT_BAD" -ne 0 ]; then
    red "✗ rosetta: $FAILED of ${#ENTRIES[@]} entries failed$([ "$LINT_BAD" -ne 0 ] && echo ', and the corpus is incomplete')"
    exit 1
fi
green "✅ rosetta: ${#ENTRIES[@]} entries run, print their pinned output and match their certificates$([ ${#FILTER[@]} -eq 0 ] && echo '; every canonical idiom and every code it names is covered')"
