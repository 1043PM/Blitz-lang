#!/usr/bin/env bash
# A grant diagnostic names a form that is right for the call in front of it, so
# an author who does what each message says ends at a program that compiles and
# runs — the loop a model was sent round while it created the directory its
# grant names (`Dir.create("out")`):
#
#   - E_GRANT_REQUIRED's fix names a pattern the grant matcher admits for the
#     path the call passes: `path("out")` for `Dir.create("out")` — the path IS
#     the directory — and `path("out/*")` for a file written in out/; a value
#     known only at run time (argv) gets `path("**")`, never a guessed
#     directory — and so does E_GRANT_ROOT's fix for a bare `path("*")`.
#   - E003 names the grant it tried and why it refuses the value
#     (`path("out/*") admits the entries under out/, not out itself`).
#   - A grant written where an effect is expected (`allow fs path("out"),
#     path("out/*")`) is E_GRANT_EFFECT, naming one `allow` line per pattern, and
#     the line is reported once.
#   - A grant written on a signature's line (`fn f() performs fs path("out")`,
#     after a return type, after `allocs`, on a `test` header or a closure
#     literal's signature) is E_GRANT_EFFECT too, reported once, naming the
#     `allow` line that states it — never a call to a function `path`.
#
# Each step applies the fix the previous message names, mechanically: the
# backquoted `allow ...` lines it names become the program's allow lines.
set -euo pipefail
BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
ROOT="$(pwd)"
export BLITZ_HOME="${BLITZ_HOME:-$ROOT}"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_grant_repair.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
. "$ROOT/tools/cflags.sh"
fail=0

# program <name> <allow lines> <body> — write $DIR/<name>.blz.
program() {
    local std=os; [[ $3 != *Command* ]] || std=process
    { printf '%s\n' "$2"; printf 'import "std/%s.blz"\n\nfn main()\n%s\nend\n' "$std" "$3"; } > "$DIR/$1.blz"
}

# diag <name> — the compiler's diagnostics for <name>.blz ("" when it compiles).
diag() {
    local rc=0 out
    out=$(cd "$DIR" && "$BLITZC" run "$1.blz" "$1.c" 2>&1) || rc=$?
    if [ "$rc" -eq 0 ]; then echo ""; else echo "$out"; fi
}

# fixes <text> — every backquoted `allow ...` line the text names, one per line.
fixes() {
    { grep -oE '`allow [a-z]+ [a-z]+\("[^"]*"\)`' <<< "$1" || true; } | tr -d '`' | awk '!seen[$0]++'
}

# expect <name> <text> — the diagnostics of <name> contain <text>.
expect() {
    local out
    out=$(diag "$1")
    if ! grep -qF -- "$2" <<< "$out"; then
        echo "FAIL: $1: expected '$2' in:"; echo "${out:-<it compiled>}"; fail=1
    fi
}

# runs <name> <want stdout> — compiles, links and runs in $DIR, printing <want>.
runs() {
    local out
    out=$(diag "$1")
    if [ -n "$out" ]; then echo "FAIL: $1 must compile:"; echo "$out"; fail=1; return; fi
    if ! gcc $BLZ_CSEM -I "$ROOT/lib" "$DIR/$1.c" -o "$DIR/$1" -lm -w -lpthread; then
        echo "FAIL: $1 must link"; fail=1; return
    fi
    rm -rf "$DIR/out" "$DIR/data"
    local got rc=0
    got=$(cd "$DIR" && "./$1" 2>&1) || rc=$?
    if [ "$rc" -ne 0 ] || [ "$got" != "$2" ]; then
        echo "FAIL: $1: want exit 0 and '$2', got exit $rc: $got"; fail=1
    fi
}

# --- The loop, replayed: every message's fix leads to a program that runs ------
MKDIR='    Dir.create("out")?
    println("ok")'

program r1 'allow fs' "$MKDIR"
m1=$(diag r1)
expect r1 'E_GRANT_REQUIRED: main writes a file through Dir_create'
f1=$(fixes "$m1")
if [ "$f1" != 'allow fs path("out")' ]; then
    echo "FAIL: r1: the fix must grant the directory the call creates, got:"; echo "$m1"; fail=1
fi
program r2 "$f1" "$MKDIR"
runs r2 ok

# The model's detour: the directory's entries instead of the directory.
program d1 'allow fs path("out/*")' "$MKDIR"
m2=$(diag d1)
expect d1 "E003: path 'out' not allowed by the grants of 'd1.blz' (allow fs path(\"out/*\")) — path(\"out/*\") admits the entries under out/, not out itself"
f2=$(fixes "$m2" | grep -vF 'path("out/*")' || true)
if [ "$f2" != 'allow fs path("out")' ]; then
    echo "FAIL: d1: E003's fix must admit 'out', got:"; echo "$m2"; fail=1
fi
program d2 "$(printf 'allow fs path("out/*")\n%s' "$f2")" "$MKDIR"
runs d2 ok

# Both patterns on one line: one diagnostic, naming one line per pattern.
program d3 'allow fs path("out"), path("out/*")' "$MKDIR"
m3=$(diag d3)
expect d3 'E_GRANT_EFFECT: `path("out/*")` is a grant of the effect `fs`, written where an effect is expected'
if grep -qE 'E_UNKNOWN_EFFECT|E_TOPLEVEL_STATEMENT' <<< "$m3" || [ "$(grep -c 'Error at' <<< "$m3")" -ne 1 ]; then
    echo "FAIL: d3: the grant must be reported once, as E_GRANT_EFFECT:"; echo "$m3"; fail=1
fi
f3=$(fixes "$(sed -n 's/.*one `allow` line per pattern — //p' <<< "$m3")")
if [ "$f3" != "$(printf 'allow fs path("out")\nallow fs path("out/*")')" ]; then
    echo "FAIL: d3: the fix must name one line per pattern, got:"; echo "$m3"; fail=1
fi
program d4 "$f3" "$MKDIR"
runs d4 ok

# --- A path the invoker names: path("**"), from either message ------------------
# Nothing can be read off `OS_getArg(...)` at compile time, so E_GRANT_REQUIRED's
# fix is the grant for a path the invoker gives — and so is E_GRANT_ROOT's on the
# next guess, a bare `*`. Each fix, applied as written, compiles.
ARGV='    const f: File = File.openWrite(ambient, OS_getArg(ambient, 1))?
    f.close()?'
program a1 'allow fs, stdio' "$ARGV"
ma=$(diag a1)
expect a1 'is known only at run time'
fa=$(fixes "$ma")
if [ "$fa" != 'allow fs path("**")' ]; then
    echo "FAIL: a1: a run-time path's fix must be path(\"**\"), got:"; echo "$ma"; fail=1
fi
program a2 "$(printf 'allow fs, stdio\n%s' "$fa")" "$ARGV"
if [ -n "$(diag a2)" ]; then echo "FAIL: a2: the fix must compile:"; diag a2; fail=1; fi
program a3 "$(printf 'allow fs, stdio\nallow fs path("*")')" "$ARGV"
expect a3 'E_GRANT_ROOT: `path("*")` names no directory before its first `*`'
expect a3 'or, for a path the program is given at run time (argv, input), `path("**")`'

# --- The fix is derived from the call, for every shape of it --------------------
# A file written in a directory: the directory's entries.
program w1 'allow fs' '    Dir.create("out")?
    File.write("out/report.txt", "1")?
    println("ok")'
expect w1 'Add `allow fs path("out")` to w1.blz'

program w2 'allow fs' '    File.write("data/report.txt", "1")?
    println("ok")'
fw=$(fixes "$(diag w2)")
if [ "$fw" != 'allow fs path("data/*")' ]; then echo "FAIL: w2: want path(\"data/*\"), got: $fw"; fail=1; fi
# A grant on the directory's entries does not admit the directory: E003 says so,
# and its fix — a line of its own — makes the program run.
program w4 "$fw" "    Dir.create(\"data\")?
    File.write(\"data/report.txt\", \"1\")?
    println(\"ok\")"
m4=$(diag w4)
expect w4 "path(\"data/*\") admits the entries under data/, not data itself"
program w5 "$(printf '%s\n%s' "$fw" "$(fixes "$m4" | grep -vF 'data/*')")" "    Dir.create(\"data\")?
    File.write(\"data/report.txt\", \"1\")?
    println(\"ok\")"
runs w5 ok

# Through a helper whose own body passes the literal, and through a marked
# wrapper the entry passes it to: the call the fix is tested against is the one
# to the first marked function on the path.
cat > "$DIR/h1.blz" <<'EOF'
allow fs
import "std/os.blz"

const LOGS: string = "logs/run.txt"

fn prepare() -> Result<void> performs fs
    Dir.create("cache")?
    return Ok()
end

fn save(dst: string) -> Result<void> performs fs
    File.write(dst, "1")?
    return Ok()
end

fn main()
    prepare()?
    save(LOGS)?
end
EOF
expect h1 'Add `allow fs path("cache")` to h1.blz'
sed -i 's/^allow fs$/allow fs path("cache")/' "$DIR/h1.blz"
expect h1 "E003: path 'logs/run.txt' not allowed by the grants of 'h1.blz' (allow fs path(\"cache\")) — path(\"cache\") names only cache"

# A path known only at run time, from the environment as from argv: no
# directory to read off the call, so the one grant named is the invoker's
# `path("**")` — never a guessed directory.
program c1 'allow fs, env' '    mut arena = Arena.new(1024)
    defer arena.destroy()
    Dir.create(OS.getenv(&arena, "OUT"))?'
mc=$(diag c1)
if [ "$(fixes "$mc")" != 'allow fs path("**")' ]; then echo "FAIL: c1: a computed path's one fix is path(\"**\"):"; echo "$mc"; fail=1; fi

# A program, by its absolute path, admitted by exec(...): the value stands in the
# call that makes the Command, beside the call that starts it.
XBODY='    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut c: Command = Command.new(&arena, "/usr/bin/tar")
    c.arg("--version")
    println((c.run(&arena)?).stdout)'
program x1 'allow proc' "$XBODY"
mx=$(cd "$DIR" && "$BLITZC" run x1.blz x1.c 2>&1 || true)
if ! grep -qF 'Add `allow proc exec("/usr/bin/tar")` to x1.blz' <<< "$mx"; then
    echo "FAIL: x1: the fix must name the program it starts:"; echo "$mx"; fail=1
fi
program x2 "$(fixes "$mx")" "$XBODY"
if ! mx2=$(cd "$DIR" && "$BLITZC" run x2.blz x2.c 2>&1); then
    echo "FAIL: x2 must compile:"; echo "$mx2"; fail=1
fi

# --- A grant on a signature's line: one diagnostic, and its fix compiles --------
# sig <name> <program, with @G@ where the grant stands> <want stdout | ""> [<grants>] [<allow line>]
# The grants replace @G@ (default `path("out")`); the fix the message names —
# every backquoted `allow` line, and the `performs` row it names in place of
# the one the grants stood in — is applied with the grants removed.
sig() {
    local grants="${4:-path(\"out\")}" want="${5:-allow fs path(\"out\")}"
    printf '%s\n' "$2" | G="$grants" awk '{ sub(/ @G@/, " " ENVIRON["G"]); print }' > "$DIR/$1.blz"
    local m f
    m=$(diag "$1")
    if ! grep -qF 'E_GRANT_EFFECT: `' <<< "$m" || ! grep -qF "written on a signature's line" <<< "$m" \
       || [ "$(grep -c 'Error at' <<< "$m")" -ne 1 ]; then
        echo "FAIL: $1: the grant must be reported once, as E_GRANT_EFFECT:"; echo "${m:-<it compiled>}"; fail=1
    fi
    f=$({ grep -oE '`allow [^`]*`' <<< "$m" || true; } | tr -d '`')
    if [ "$f" != "$want" ]; then echo "FAIL: $1: want the fix '$want', got: $f"; echo "$m"; fail=1; fi
    # The row the message names replaces a `performs` row the grant stands in.
    local row
    row=$({ grep -m1 -oE '`performs [^`]*`' <<< "$m" || true; } | tr -d '`')
    { printf '%s\n' "$f"; printf '%s\n' "$2" | R="$row" awk '{ if (!sub(/ performs[^@]*@G@/, " " ENVIRON["R"])) sub(/ @G@/, ""); print }'; } > "$DIR/$1_fixed.blz"
    if [ -n "$3" ]; then
        runs "$1_fixed" "$3"
    else
        local out
        out=$(diag "$1_fixed")
        if [ -n "$out" ]; then echo "FAIL: $1_fixed must compile:"; echo "$out"; fail=1; fi
    fi
}
SIGTAIL='    Dir.create("out")?
    return Ok()
end

fn main()
    f()?
    println("ok")
end'
sig s1 "import \"std/os.blz\"

fn f() -> Result<void> performs fs @G@
$SIGTAIL" ok
sig s2 "import \"std/os.blz\"

fn f() -> Result<void> @G@
$SIGTAIL" ok
sig s3 'import "std/os.blz"

fn f() -> Result<string> allocs @G@ performs fs
    Dir.create("out")?
    return Ok("ok".clone(ambient))
end

fn main()
    with arena(1024) as a
        println(f()?)
    end
end' ok
sig s4 "import \"std/os.blz\"

fn f() -> Result<void> performs time, fs @G@
$SIGTAIL" ok '' 'allow time, fs path("out")'
# Two grants of one effect: one pattern to a grant, so the second has a line of
# its own — and the signature is still one report.
sig s7 "import \"std/os.blz\"

fn f() -> Result<void> performs fs @G@
    Dir.create(\"out\")?
    File.write(\"out/a.txt\", \"1\")?
    return Ok()
end

fn main()
    f()?
    println(\"ok\")
end" ok 'path("out") path("out/*")' 'allow fs path("out")
allow fs path("out/*")'
# A grant in place of an effect is the same mistake on the same line.
sig s8 "import \"std/os.blz\"

fn f() -> Result<void> performs @G@
$SIGTAIL" ok
sig s5 'import "std/os.blz"

fn apply(x: i64, body: fn(i64) -> Result<void>) -> Result<void>
    return body(x)
end

fn main()
    apply(1, fn(n: i64) -> Result<void> performs fs @G@
        Dir.create("out")?
        return Ok()
    end)?
    println("ok")
end' ok
sig s6 'import "std/os.blz"

test "makes out" performs fs @G@
    Dir.create("out")?
end' ""

# --- E003 names why, for each way a path misses a pattern -----------------------
reason() {
    program "$1" "allow fs path(\"$2\")" "    Dir.create(\"$3\")?"
    expect "$1" "path(\"$2\") $4"
}
reason e1 'data/*' 'data/a/b.txt' 'admits only what is directly in data/: `*` stops at `/` — `data/**` admits every depth'
reason e2 'data/*' 'etc/passwd' "admits only paths under data/, and 'etc/passwd' is not one"
reason e3 'data/*' 'data/../etc/x' "admits only paths under data/, and 'etc/x' is not one ('data/../etc/x' resolves to 'etc/x')"
reason e4 'config.toml' 'config.json' 'names only config.toml'
reason e5 'data/*.json' 'data/a.txt' "does not match 'data/a.txt'"
reason e6 'data/**' 'x/../data/f' "refuses 'x/../data/f', which does not name data/ component by component"
reason e7 'data/**' 'data/a/../../data/f' "refuses 'data/a/../../data/f', which climbs above data/ with \`..\`"

[ "$fail" -eq 0 ] && echo "OK: grant diagnostics lead to a program that compiles and runs"
exit "$fail"
