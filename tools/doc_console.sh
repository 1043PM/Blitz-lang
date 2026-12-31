#!/usr/bin/env bash
# doc_console.sh — run every ```console transcript in the docs and compare it.
#
# WHY
#   tools/doc_snippets.sh proves a ```blitz block compiles. It says nothing
#   about the output a doc then claims for it, and that gap is how the first
#   example of the README came to promise a C002 runtime check the compiler had
#   long since proven (C001), a line number off by three, and no call trace.
#   A transcript nobody runs is a claim nobody checks.
#
# THE RULE
#   A fenced ```console block is one command and its exact output:
#
#       ```console
#       $ blz run account.blz
#       <stdout and stderr, byte for byte>
#       ```
#
#   The command runs under bash with this checkout's bin/ first on PATH, its
#   stdout and stderr merged, and the result must equal the block. A non-zero
#   exit is allowed: a transcript may show a program stopping.
#
#   WHERE IT RUNS. A `.blz` path that exists in the repository runs from the
#   repository root. One that does not is the doc's own example, written under
#   that name in a scratch directory where the command runs: the nearest
#   preceding ```blitz (or ```blitz,fails) block of the same doc whose first
#   line names it — `// <name>.blz …`, the multi-file convention of
#   tools/doc_snippets.sh — or else the nearest preceding block, when that
#   block names no file. So a transcript over two programs (`cert diff` of a
#   program and its weakened copy) runs both as the doc shows them. A name no
#   block answers is a transcript that cannot be run, and that is reported
#   rather than skipped.
#
#   A fence may be indented, inside a list item; its lines are read with the
#   fence's indent stripped, as tools/doc_snippets.sh reads a ```blitz block.
#
#   Nothing is normalized. A version number in a transcript is a claim about
#   the version, and moving the version moves the claim. Output that differs
#   from run to run (a build's version metadata, a duration) is removed by the
#   command the doc shows, a `| sed` the reader can see.
#
# SCOPE
#   The enforced docs of tools/doc_corpus.sh. A `$ blz` line inside any other
#   fence is a failure, so a new transcript cannot stay unchecked by choosing a
#   different fence.
#
# Usage: tools/doc_console.sh                run the enforced docs
#        tools/doc_console.sh -f FILE ...  only these docs
#        tools/doc_console.sh --self-test  prove the gate can fail
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT" || exit 2
SELF="$REPO_ROOT/tools/doc_console.sh"

self_test() (
    local t rc=0 prog
    t="$(mktemp -d)"
    trap 'rm -rf "$t"' EXIT
    prog='```blitz
fn main()
    println("hello")
end
```'
    expect() {    # <want-exit> <label> <doc>
        "$SELF" -f "$3" >"$t/out" 2>&1
        local got=$?
        if [ "$got" -ne "$1" ]; then
            echo "self-test FAILED: $2: exit $got, want $1"; cat "$t/out"; rc=1
        fi
    }
    # EVIDENCE(readme-transcripts-run): the self-test fails on a false transcript
    printf '%s\n\n```console\n$ blz run hello.blz\nhello\n```\n' "$prog" > "$t/good.md"
    expect 0 "a true transcript passes" "$t/good.md"
    printf '%s\n\n```console\n$ blz run hello.blz\ngoodbye\n```\n' "$prog" > "$t/wrong.md"
    expect 1 "a false transcript fails" "$t/wrong.md"
    printf '```console\n$ blz run hello.blz\nhello\n```\n' > "$t/nosrc.md"
    expect 1 "a transcript with no program fails" "$t/nosrc.md"
    printf '%s\n\n```console\nhello\n```\n' "$prog" > "$t/nocmd.md"
    expect 1 "a block with no command fails" "$t/nocmd.md"
    printf '%s\n\n```console\n$ blz run hello.blz\nhello\n$ blz run hello.blz\nhello\n```\n' "$prog" > "$t/two.md"
    expect 1 "a block with two commands fails" "$t/two.md"
    printf '%s\n\n```\n$ blz run hello.blz\nhello\n```\n' "$prog" > "$t/plain.md"
    expect 1 "a transcript in another fence fails" "$t/plain.md"
    printf 'no transcripts here\n' > "$t/empty.md"
    expect 1 "a run that checked nothing fails" "$t/empty.md"
    local named='```blitz
// a.blz
fn main()
    println("a")
end
```

```blitz
// b.blz
fn main()
    println("b")
end
```'
    printf '%s\n\n```console\n$ blz run a.blz; blz run b.blz\na\nb\n```\n' "$named" > "$t/named.md"
    expect 0 "each named file is its own block" "$t/named.md"
    printf '%s\n\n```console\n$ blz run c.blz\na\n```\n' "$named" > "$t/unnamed.md"
    expect 1 "a block named for another file does not answer this one" "$t/unnamed.md"
    printf '%s\n\n- a list item:\n\n  ```console\n  $ blz run hello.blz\n  hello\n  ```\n' "$prog" > "$t/indent.md"
    expect 0 "an indented transcript is run" "$t/indent.md"
    printf '%s\n\n- a list item:\n\n  ```console\n  $ blz run hello.blz\n  goodbye\n  ```\n' "$prog" > "$t/indentwrong.md"
    expect 1 "a false indented transcript fails" "$t/indentwrong.md"
    printf '%s\n\n- a list item:\n\n  ```\n  $ blz run hello.blz\n  hello\n  ```\n' "$prog" > "$t/indentplain.md"
    expect 1 "an indented transcript in another fence fails" "$t/indentplain.md"
    rm -rf "$t"
    [ "$rc" -eq 0 ] && echo "doc-console self-test: 12 cases OK"
    return "$rc"
)

FILES=()
while [ $# -gt 0 ]; do
    case "$1" in
        --self-test) self_test; exit $? ;;
        -f) FILES+=("$2"); shift 2 ;;
        *) echo "doc_console.sh: unknown argument '$1'" >&2; exit 2 ;;
    esac
done
if [ "${#FILES[@]}" -eq 0 ]; then
    advisory="$(tools/doc_corpus.sh advisory)"
    while IFS= read -r f; do FILES+=("$f"); done < <(tools/doc_corpus.sh all | grep -Ev "$advisory")
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
total=0; matched=0; failed=0

for doc in "${FILES[@]}"; do
    n_before=$(find "$WORK" -maxdepth 1 -name '*.cmd' | wc -l)
    awk -v W="$WORK" -v BASE="$n_before" -v DOC="$doc" '
        function path(ext) { return W "/" sprintf("%05d", BASE + n) ext }
        function bad(msg)  { printf "FAIL %s:%d %s\n", DOC, NR, msg >> (W "/shape"); }
        # A fence may be indented (a block inside a list item); its lines are
        # read with the fence indent stripped, as tools/doc_snippets.sh reads them.
        { line = $0; t = line; sub(/^[ \t]+/, "", t) }
        !fence && t ~ /^```/ {
            fence = 1; indent = length(line) - length(t)
            info = substr(t, 4); sub(/[ \t]+$/, "", info)
            if (info == "blitz" || info == "blitz,fails") { nsrc = 0; kind = "src"; next }
            if (info == "console") {
                n++; kind = "console"; body = 0
                printf "%s\t%d\n", DOC, NR > path(".meta"); close(path(".meta"))
                printf "" > path(".want"); close(path(".want"))
                printf "" > path(".src")
                for (i = 1; i <= nsrc; i++) print src[i] > path(".src")
                close(path(".src"))
                printf "%s", srcname > path(".srcname"); close(path(".srcname"))
                for (nm in named) {
                    printf "%s", named[nm] > path(".named." nm); close(path(".named." nm))
                }
                next
            }
            kind = "other"; next
        }
        fence && t ~ /^```[ \t]*$/ {
            if (kind == "console" && body == 0) bad("console block has no command")
            if (kind == "src") {
                # `// <name>.blz` on its first line names the file a block is
                # (the convention of tools/doc_snippets.sh): it stays that
                # file for every later transcript of the doc that names it.
                srcname = ""
                if (nsrc > 0 && src[1] ~ /^\/\/[ \t]*[A-Za-z0-9_]+\.blz([ \t]|$)/) {
                    srcname = src[1]; sub(/^\/\/[ \t]*/, "", srcname)
                    sub(/[^A-Za-z0-9_.].*$/, "", srcname)
                    named[srcname] = ""
                    for (i = 1; i <= nsrc; i++) named[srcname] = named[srcname] src[i] "\n"
                }
            }
            fence = 0; kind = ""; next
        }
        fence && indent > 0 && substr(line, 1, indent) ~ /^[ \t]*$/ { line = substr(line, indent + 1) }
        fence && kind == "src" { src[++nsrc] = line; next }
        fence && kind == "console" {
            if (body == 0) {
                if (line !~ /^\$ /) { bad("console block must open with `$ <command>`"); body = 1; next }
                print substr(line, 3) > path(".cmd"); close(path(".cmd"))
                body = 1; next
            }
            if (line ~ /^\$ /) { bad("console block holds one command; split it"); next }
            print line >> path(".want"); close(path(".want"))
            next
        }
        fence && kind == "other" && line ~ /^[ \t]*\$ blz/ {
            bad("a transcript belongs in a ```console fence, where it is run")
        }
    ' "$doc"
done

if [ -s "$WORK/shape" ]; then
    cat "$WORK/shape"
    failed=$(wc -l < "$WORK/shape")
fi

# EVIDENCE(readme-doc-projection): the transcript of blz doc is run from the program above it and compared
# EVIDENCE(readme-transcripts-run): every console block of a doc is run and compared
# EVIDENCE(tour-compiled): each console block of the docs is run and compared
# EVIDENCE(tour-doc): the `blz doc` block of the tour is run and compared
for cmdf in "$WORK"/*.cmd; do
    [ -e "$cmdf" ] || continue
    id="${cmdf%.cmd}"
    total=$((total + 1))
    IFS=$'\t' read -r doc line < "$id.meta"
    cmd="$(cat "$cmdf")"
    wd="$REPO_ROOT"
    scratch="$id.dir"; mkdir -p "$scratch"
    missing=""
    for word in $(grep -oE '[^ ]+\.blz' "$cmdf" | sort -u); do
        [ -e "$REPO_ROOT/$word" ] && continue
        case "$word" in
            */*)  missing="$word is not in the repository"; break ;;
        esac
        if [ -e "$id.named.$word" ]; then
            cp "$id.named.$word" "$scratch/$word"
        elif [ ! -s "$id.src" ]; then
            missing="$word: no such file, and no \`\`\`blitz block precedes this transcript"; break
        elif [ -s "$id.srcname" ]; then
            missing="$word: no such file, and no \`\`\`blitz block named it precedes this transcript (the nearest is $(cat "$id.srcname"))"; break
        else
            cp "$id.src" "$scratch/$word"
        fi
        wd="$scratch"
    done
    if [ -n "$missing" ]; then
        echo "FAIL $doc:$line $missing"
        failed=$((failed + 1))
        continue
    fi
    (cd "$wd" && PATH="$REPO_ROOT/bin:$PATH" timeout 120 bash -c "$cmd") </dev/null > "$id.got" 2>&1
    if diff -u --label "documented" --label "actual" "$id.want" "$id.got" > "$id.diff"; then
        matched=$((matched + 1))
    else
        echo "FAIL $doc:$line \`$cmd\` does not produce what the doc says:"
        sed 's/^/     /' "$id.diff"
        failed=$((failed + 1))
    fi
done

echo "doc-console: $total transcripts | $matched match | $failed failed"
if [ "$total" -eq 0 ]; then
    echo "FAIL no \`\`\`console block found: this run checked nothing"
    exit 1
fi
[ "$failed" -eq 0 ]
