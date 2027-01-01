#!/usr/bin/env bash
# A grant pattern means one thing at compile time and at run time.
#
# `*` matches any run of characters except `/`, `**` any run including `/`, and
# a path is matched on its components as resolved — its lexical normal form —
# reaching the pattern's directory as written and never climbing above it
# (R73 §3.5). A value known at compile time is judged by the typechecker
# (TC_path_admits, src/tc_effects.blz); a value computed at run time by the
# leaf that takes it (__blitz_path_admits, lib/preamble.h). Two implementations
# of one rule can drift, so each row of the table is asked of both — a literal
# that E003 refuses or admits, and the same text built at run time that the
# leaf refuses as an Error naming the grant or lets through — and both must give
# the row's pinned answer.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME
BLITZC="$1"
ROOT="$(pwd)"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_grant_matchers.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
. "$ROOT/tools/cflags.sh"
fail=0

# pattern | value | 1 when the pattern admits the value
# A relative pattern names a directory before its first `*` (E_GRANT_ROOT), so
# the rows about a leading `*` sit under one: `d/*.json` asks what `*.json` did.
ROWS='data/*|data/a.txt|1
data/*|data/sub/a.txt|0
data/*|data|0
data/*|data/|0
d/*.json|d/a.json|1
d/*.json|d/dir/a.json|0
data/*.json|data/users.json|1
data/*.json|data/users.jsonx|0
d/a*b*c|d/axxbyyc|1
d/a*b*c|d/axb/yc|0
d/*/*|d/a/b|1
d/*/*|d/a/b/c|0
d/a*|d/a/b|0
d/*|d/x|1
d/*|d/|0
||1
|x|0
x|x|1
x|y|0
**|ab|1
**|a/b/c.txt|1
**|/etc/passwd|1
**||1
data/**|data/a/b/c.txt|1
data/**|data|0
data/**|datax/a|0
data/**/*.json|data/x/y/z.json|1
data/**/*.json|data/x/y/z.txt|0
a/**/b*|a/x/b1/y/b2|1
a/**/b*|a/x/c1/y/c2|0
/**|/etc/passwd|1
/**|etc/passwd|0
input/*|input/notes.txt|1
input/*|inputx/notes.txt|0
data/**|data/../secret.txt|0
data/**|data/a/../b.txt|1
data/*|data/a/../b.txt|1
data/*|./data/x|1
data/*|data//x|1
./data/*|data/x|1
data/**|data/../data/x|0
data/*|x/../data/f|0
data/*|data/./x|1
**|../x|1
**/*.json|a/b.json|1
**/*.json|../a.json|0
/**|/etc/../etc/passwd|1
/data/*|/data/../etc/passwd|0
x|./x|1
x|x/|1'

n=0
while IFS='|' read -r pat val want; do
    n=$((n + 1))
    # Compile time: the literal, E003 or not.
    cat > "$DIR/ct$n.blz" <<EOF
allow fs path("$pat")

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(File.exists(&a, "$val")?)
end
EOF
    if "$BLITZC" run "$DIR/ct$n.blz" "$DIR/ct$n.c" > "$DIR/ct$n.err" 2>&1; then ct=1
    elif grep -q "E003: path '" "$DIR/ct$n.err"; then ct=0
    else echo "FAIL: row $n ($pat | $val): compile-time probe failed for another reason:"; cat "$DIR/ct$n.err"; fail=1; continue
    fi
    # Run time: the same text, built so only the running program knows it.
    half=$(( ${#val} / 2 ))
    cat > "$DIR/rt$n.blz" <<EOF
allow fs path("$pat")

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    const v: string = "${val:0:$half}".concat(&a, "${val:$half}")
    println(File.exists(&a, v)?)
end
EOF
    if ! "$BLITZC" run "$DIR/rt$n.blz" "$DIR/rt$n.c" > "$DIR/rt$n.err" 2>&1; then
        echo "FAIL: row $n ($pat | $val): run-time probe did not compile:"; cat "$DIR/rt$n.err"; fail=1; continue
    fi
    gcc $BLZ_CSEM -I "$ROOT/lib" "$DIR/rt$n.c" -o "$DIR/rt$n" -lm -w
    if (cd "$DIR" && "./rt$n" > /dev/null 2> "rt$n.run"); then rt=1
    elif grep -q "outside this program's grant (allow fs path(" "$DIR/rt$n.run"; then rt=0
    else echo "FAIL: row $n ($pat | $val): run-time probe stopped for another reason:"; cat "$DIR/rt$n.run"; fail=1; continue
    fi
    if [ "$ct" != "$want" ] || [ "$rt" != "$want" ]; then
        echo "FAIL: row $n: path(\"$pat\") on '$val' — want $want, compile time $ct, run time $rt"
        fail=1
    fi
done <<< "$ROWS"
[ "$n" -ge 20 ] || { echo "FAIL: only $n rows were read"; fail=1; }
exit "$fail"
