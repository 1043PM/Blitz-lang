#!/usr/bin/env bash
# The grant of an entry point (R73 §3.1, C.1 of #165; src/grant.blz):
# what a program may touch, computed from its certificate and printed — the
# same grant the binary installs at startup (C.2; test/api_test_contain.sh
# runs it). Each block is one rule of the computation, with the input of the
# next shape beside it:
#   1. files: none until something reached takes a `@path`; the whole
#      filesystem when a call that takes one carries no `path(...)` grant —
#      through a function that declares its own row too;
#   2. a grant of the entry's file bounds every call below it, printed as the
#      kernel's subtree rooted at the launch directory, never "directory";
#   3. the grant travels with the call: a helper whose own file grants a path
#      covers the calls it makes for a grant-less `main`, and a direct call in
#      `main` beside it still opens the whole filesystem;
#   4. the boundary of each pattern shape: absolute, exact path, bare glob;
#   5. network and processes, by `net` / `host(...)` and `exec(...)` — a
#      command no `exec(...)` grant covers is any program, naming the call; a
#      program that performs `proc` and reaches no `@exec` leaf starts none and
#      is held like any other (the rest of `exec(...)`: api_test_contain_exec.sh);
#   6. a `test` block is an entry point of its own; an unknown entry is an error;
#   7. `blz doc`, `graph query … grant`, the `cert` document and the `api`
#      certificate print the same lines, with the kernel layer the binary
#      installs: `landlock+seccomp` (D2);
#   8. `cert diff`: a wider grant is a decrease, a narrower one information;
#   9. the access kind: `read` unless a covered leaf is marked `@writes`, per
#      covering grant and for the uncovered part, which only reads (D1);
#  10. a declared `performs` row — on `main`, a function, a `test` — is checked
#      against what the entry reaches, and the grant prints the reach (#295);
#  11. per pattern: one file granting two subtrees prints each with the access
#      of the calls whose value can match it — a literal or const traced back
#      through helpers and across files; a computed value admits every one.
# Receives the compiler binary as $1; runs from the repo root.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$1"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_grant_test.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

# Also on stderr: a failure inside $(grant …) would otherwise be captured.
fail() { echo "FAIL: $1"; echo "FAIL: $1" >&2; exit 1; }

# grant <file> <entry> <jq filter> — the filter applied to the query's `grant`.
grant() {
    local out
    out=$("$BLITZC" graph query "$1" grant "$2") || fail "graph query $1 grant $2 exited non-zero: $out"
    jq -r ".grant | $3" <<< "$out"
}

# ── 1. files: none / whole filesystem ──
cat > "$DIR/pure.blz" <<'EOF'
fn main()
    println("hello")
end
EOF
[ "$(grant "$DIR/pure.blz" main '.files.scope')" = none ] || fail "a program that names no path has files"
[ "$(grant "$DIR/pure.blz" main '.effects')" = pure ] || fail "pure main has effects"
[ "$(grant "$DIR/pure.blz" main '.printed[0]')" = "effects: none" ] || fail "pure main prints effects"

# A function named after a template that takes the disk and the network, with nothing
# that calls the template: what it performs is its own row (#2080).
cat > "$DIR/named_after.blz" <<'EOF'
generic fn load<A, B>(a: A, b: B) -> i64 performs fs, net
    return 1
end

fn load_config(n: i64) -> i64
    return n
end

fn main()
    println(load_config(1))
end
EOF
sed 's/println(load_config(1))/println(load<i64, i64>(1, 2) + load_config(1))/' "$DIR/named_after.blz" > "$DIR/template_called.blz"
[ "$(grant "$DIR/named_after.blz" main '.effects')" = pure ] || fail "main is granted what a template performs that nothing calls: $(grant "$DIR/named_after.blz" main '.printed')"
[ "$(grant "$DIR/template_called.blz" main '.effects')" = fs,net ] || fail "main calls a template that performs fs and net: $(grant "$DIR/template_called.blz" main '.printed')"
for entry in main load_config; do
    OUT=$("$BLITZC" graph query "$DIR/named_after.blz" effects "$entry") || fail "effects $entry: $OUT"
    case "$OUT" in *'"effects":"pure"'*) ;; *) fail "$entry performs what a template does that it doesn't call: $OUT" ;; esac
done

cat > "$DIR/whole.blz" <<'EOF'
fn load(arena: *Arena) -> Result<string> performs fs
    return File.read(arena, "notes.txt")
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    println(load(&arena) ?? "")
end
EOF
[ "$(grant "$DIR/whole.blz" main '.files.scope')" = whole_filesystem ] || fail "an ungranted read through a declared row is not the whole filesystem"
[ "$(grant "$DIR/whole.blz" main '.files.open_at')" = File_read ] || fail "the open call is not named"
[ "$(grant "$DIR/whole.blz" main '.printed[1]')" = 'files: read, the whole filesystem — File_read takes a path that no `path(...)` grant covers' ] \
    || fail "whole-filesystem line: $(grant "$DIR/whole.blz" main '.printed[1]')"
[ "$(grant "$DIR/whole.blz" main '.files.open_access')" = read ] || fail "an ungranted read is not printed read"

# ── 2. the entry file's grant: a subtree rooted at the launch directory ──
cat > "$DIR/granted.blz" <<'EOF'
allow fs path("data/*")

fn save(dst: string, body: string) -> Result<void> performs fs
    File.write(dst, body)?
    return Ok()
end

fn main()
    save("data/report.txt", "42")?
    File.remove("data/report.txt")?
end
EOF
[ "$(grant "$DIR/granted.blz" main '.files.scope')" = listed ] || fail "a granted program is not listed"
[ "$(grant "$DIR/granted.blz" main '.files.bounds[0].boundary')" = "subtree ./data (rooted at the launch directory)" ] \
    || fail "boundary: $(grant "$DIR/granted.blz" main '.files.bounds[0].boundary')"
[ "$(grant "$DIR/granted.blz" main '.files.bounds | length')" = 1 ] || fail "one grant counted twice"
[ "$(grant "$DIR/granted.blz" main '.files.bounds[0].access')" = read+write ] || fail "a covered write is not read+write"
[ "$(grant "$DIR/granted.blz" main '.printed[1]')" = 'files: read+write subtree ./data (rooted at the launch directory), from path("data/*")' ] \
    || fail "granted line: $(grant "$DIR/granted.blz" main '.printed[1]')"
# The boundary word is the kernel's — `subtree` or `path` — never "directory".
[ "$(grant "$DIR/granted.blz" main '[.files.bounds[].boundary | select(test("^(subtree|path) ") | not)] | length')" = 0 ] \
    || fail "a boundary is not a subtree or a path"

# ── 3. the grant travels with the call ──
mkdir -p "$DIR/travel"
cat > "$DIR/travel/lib.blz" <<'EOF'
allow fs path("out/*")

@path(path)
pub fn Lib_save(arena: *Arena, path: string, body: string) -> Result<void, FsError> performs fs
    const f: File = File.openWrite(arena, path)?
    defer f.close()?
    f.writeStr(arena, body)?
    return Ok()
end
EOF
cat > "$DIR/travel/main.blz" <<'EOF'
import "lib.blz"

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    Lib_save(&arena, "out/a.txt", "x")?
end
EOF
[ "$(grant "$DIR/travel/main.blz" main '.files.scope')" = listed ] || fail "a helper's own grant does not cover the calls it makes"
grep -q 'lib.blz$' <<< "$(grant "$DIR/travel/main.blz" main '.files.bounds[0].file')" || fail "the covering grant's file is not the helper's"
grep -qF 'in ' <<< "$(grant "$DIR/travel/main.blz" main '.printed[1]')" || fail "a grant from another file does not name it"
cat > "$DIR/travel/both.blz" <<'EOF'
import "lib.blz"

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    Lib_save(&arena, "out/a.txt", "x")?
    println(File.read(&arena, "out/a.txt") ?? "")
end
EOF
[ "$(grant "$DIR/travel/both.blz" main '.files.scope')" = whole_filesystem ] || fail "a direct ungranted call beside a covered one is not the whole filesystem"
grep -qF 'files: read, the whole filesystem — File_read takes a path' <<< "$(grant "$DIR/travel/both.blz" main '.printed[1]')" \
    || fail "the uncovered read is not printed read: $(grant "$DIR/travel/both.blz" main '.printed[1]')"
grep -qF '; read+write subtree ./out' <<< "$(grant "$DIR/travel/both.blz" main '.printed[1]')" \
    || fail "the covered write is not printed read+write beside it: $(grant "$DIR/travel/both.blz" main '.printed[1]')"
# D1: the helper's grant covers the write it makes, so both programs compile;
# a write `main` makes itself, with no grant on its path, is E_GRANT_REQUIRED.
(cd "$DIR/travel" && "$BLITZC" run main.blz "$DIR/travel_main.c" > /dev/null 2>&1) || fail "a write the helper's own grant covers does not compile"
(cd "$DIR/travel" && "$BLITZC" run both.blz "$DIR/travel_both.c" > /dev/null 2>&1) || fail "an uncovered read beside a covered write does not compile"
cat > "$DIR/travel/direct.blz" <<'EOF'
import "lib.blz"

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    Lib_save(&arena, "out/a.txt", "x")?
    File.write("elsewhere.txt", "y")?
end
EOF
if OUT=$(cd "$DIR/travel" && "$BLITZC" run direct.blz "$DIR/travel_direct.c" 2>&1); then fail "an uncovered write beside a covered one compiles"; fi
grep -qF 'E_GRANT_REQUIRED: main writes a file through File_write, and no `path(...)` grant covers the call: main → File_write' <<< "$OUT" \
    || fail "the uncovered write is not named: $OUT"

# ── 4. the boundary of each pattern shape ──
for row in '/etc/*|subtree /etc' 'config.toml|path ./config.toml (rooted at the launch directory)' \
           './*.json|subtree . (rooted at the launch directory)' 'logs/2026/*.log|subtree ./logs/2026 (rooted at the launch directory)' \
           'data/**|subtree ./data (rooted at the launch directory)' '**|the whole filesystem'; do
    pat="${row%%|*}"; want="${row#*|}"
    cat > "$DIR/shape.blz" <<EOF
import "std/os.blz"

allow fs path("$pat")

fn wipe(p: string) -> Result<void> performs fs
    File.remove(p)?
    return Ok()
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    wipe(OS.getArg(&arena, 1))?
end
EOF
    got=$(grant "$DIR/shape.blz" main '.files.bounds[0].boundary')
    [ "$got" = "$want" ] || fail "path(\"$pat\") prints '$got', expected '$want'"
done

# ── 5. network and processes ──
cat > "$DIR/net.blz" <<'EOF'
import "std/net.blz"

allow net host("localhost")

fn main()
    const s: i64 = Net.socket()?
    Net.bind(s, "localhost", 0)?
end
EOF
[ "$(grant "$DIR/net.blz" main '.network.scope')" = listed ] || fail "a host grant is not listed"
grep -qF 'hosts matching localhost' <<< "$(grant "$DIR/net.blz" main '.printed[2]')" || fail "net line: $(grant "$DIR/net.blz" main '.printed[2]')"
sed 's/^allow net host("localhost")$//' "$DIR/net.blz" > "$DIR/net_open.blz"
[ "$(grant "$DIR/net_open.blz" main '.network.scope')" = any_host ] || fail "an ungranted bind is not any host"
cat > "$DIR/proc.blz" <<'EOF'
import "std/process.blz"

allow proc exec("/bin/true")

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    mut c: Command = Command.new(&arena, "/bin/true")
    _ = c.run(&arena)
end
EOF
[ "$(grant "$DIR/proc.blz" main '.processes')" = listed ] || fail "a granted program is not listed"
# It holds the allowlist itself; the programs it starts run under the denylist,
# started by a spawner (api_test_contain_exec.sh runs it).
[ "$(grant "$DIR/proc.blz" main '.kernel')" = landlock+seccomp ] || fail "a program that starts others names $(grant "$DIR/proc.blz" main '.kernel')"
grep -qF 'started by a spawner forked before the allowlist and run under landlock+seccomp-denylist' <<< "$(grant "$DIR/proc.blz" main '.printed[4]')" \
    || fail "the kernel line does not say how the programs it starts are held: $(grant "$DIR/proc.blz" main '.printed[4]')"
# With no grant, `main` is E_GRANT_REQUIRED (api_test_contain_exec.sh); a
# function of a library is an entry the grant reads all the same.
cat > "$DIR/proc_open.blz" <<'EOF'
import "std/process.blz"

fn run(arena: *Arena) -> Result<ProcessOutput> performs proc
    mut c: Command = Command.new(arena, "/bin/true")
    return c.run(arena)
end
EOF
[ "$(grant "$DIR/proc_open.blz" run '.processes')" = any_program ] || fail "an ungranted program is not any program"
grep -qF 'processes: any program — Process_rawStart starts a program that no `exec(...)` grant covers' <<< "$(grant "$DIR/proc_open.blz" run '.printed[]')" \
    || fail "the ungranted program's line does not name the call: $(grant "$DIR/proc_open.blz" run '.printed[]')"
cat > "$DIR/proc_none.blz" <<'EOF'
import "std/process.blz"

struct Unopened
    p: Process
end

fn main()
    const none: Unopened = Unopened {}
    const r: Result<ProcessExit> = none.p.wait()
    println(r.error)
end
EOF
[ "$(grant "$DIR/proc_none.blz" main '.processes')" = none ] || fail "a program that starts nothing has processes"
[ "$(grant "$DIR/proc_none.blz" main '.kernel')" = landlock+seccomp ] || fail "a program that performs proc and starts nothing names $(grant "$DIR/proc_none.blz" main '.kernel')"
[ "$(grant "$DIR/pure.blz" main '.processes')" = none ] || fail "a program without proc has processes"

# ── 6. a test block is an entry point; an unknown one is an error ──
cat > "$DIR/tests.blz" <<'EOF'
allow fs path("/etc/*")

test "reads a file"
    const s = File.read(ambient, "/etc/hostname") ?? ""
    assertTrue(s.length >= 0)?
end

test "touches nothing"
    assertTrue(true)?
end
EOF
[ "$(grant "$DIR/tests.blz" "reads a file" '.files.bounds[0].boundary')" = "subtree /etc" ] || fail "a test's grant is not its own"
[ "$(grant "$DIR/tests.blz" "touches nothing" '.files.scope')" = none ] || fail "a pure test has files"
if OUT=$("$BLITZC" graph query "$DIR/tests.blz" grant nosuch); then fail "an unknown entry answered: $OUT"; fi
jq -e '.error | test("not found")' <<< "$OUT" > /dev/null || fail "unknown entry: $OUT"

# ── 7. every printer prints the same lines; the kernel layer is the binary's ──
[ "$(grant "$DIR/granted.blz" main '.kernel')" = landlock+seccomp ] || fail "kernel layer is not 'landlock+seccomp'"
LINES=$(grant "$DIR/granted.blz" main '.printed[]')
DOC=$("$BLITZC" doc "$DIR/granted.blz")
grep -qF '## Grant of `main`' <<< "$DOC" || fail "blz doc has no grant section"
while IFS= read -r line; do
    grep -qF -- "- $line" <<< "$DOC" || fail "blz doc lacks '$line'"
done <<< "$LINES"
CERT=$("$BLITZC" cert "$DIR/granted.blz")
[ "$(jq -r '.grants[0].printed[]' <<< "$CERT")" = "$LINES" ] || fail "the cert document prints another grant"
API=$(printf '{"mode":"full","source":"%s"}' "$DIR/granted.blz" | "$BLITZC" api)
[ "$(jq -r '.certificate.grant.printed[]' <<< "$API")" = "$LINES" ] || fail "the api certificate prints another grant"
grep -qF 'kernel containment: landlock+seccomp, installed at startup on Linux' <<< "$LINES" || fail "the printed grant does not name the kernel layer"

# ── 8. a widened grant is a decrease `cert diff` reports; a narrowed one is information ──
# A program that only reads keeps the whole filesystem without a grant (D1), so
# the wider side is the reader with its grant removed.
cat > "$DIR/reads.blz" <<'EOF'
allow fs path("data/*")

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    println(File.read(&arena, "data/report.txt") ?? "")
end
EOF
sed 's/^allow fs path("data\/\*")$//' "$DIR/reads.blz" > "$DIR/open.blz"
cp "$DIR/reads.blz" "$DIR/prog.blz"
"$BLITZC" cert "$DIR/prog.blz" > "$DIR/before.json"
cp "$DIR/open.blz" "$DIR/prog.blz"
"$BLITZC" cert "$DIR/prog.blz" > "$DIR/after.json"
if DIFF=$("$BLITZC" cert diff "$DIR/before.json" "$DIR/after.json" 2>/dev/null); then fail "a grant widened to the whole filesystem is no decrease"; fi
jq -e '[.decreases[] | select(.kind == "entry_grant_widened" and (.detail | test("files:read:\\*")))] | length == 1' <<< "$DIFF" > /dev/null \
    || fail "widened grant not reported: $DIFF"
DIFF=$("$BLITZC" cert diff "$DIR/after.json" "$DIR/before.json" 2>/dev/null) || fail "a narrowed grant is a decrease: $DIFF"
jq -e '[.information[] | select(.kind == "entry_grant_narrowed")] | length >= 1' <<< "$DIFF" > /dev/null \
    || fail "narrowed grant not listed as information: $DIFF"

# ── 9. the access kind: a grant that only reads prints `read`; reading becoming writing is a decrease ──
[ "$(grant "$DIR/reads.blz" main '.files.access')" = read ] || fail "a read-only grant is not read"
[ "$(grant "$DIR/reads.blz" main '.printed[1]')" = 'files: read subtree ./data (rooted at the launch directory), from path("data/*")' ] \
    || fail "read-only line: $(grant "$DIR/reads.blz" main '.printed[1]')"
[ "$(grant "$DIR/pure.blz" main '.files.access')" = none ] || fail "a program that names no path has an access"
cp "$DIR/reads.blz" "$DIR/prog.blz"
"$BLITZC" cert "$DIR/prog.blz" > "$DIR/before.json"
cp "$DIR/granted.blz" "$DIR/prog.blz"
"$BLITZC" cert "$DIR/prog.blz" > "$DIR/after.json"
if DIFF=$("$BLITZC" cert diff "$DIR/before.json" "$DIR/after.json" 2>/dev/null); then fail "a read grant that now writes is no decrease"; fi
jq -e '[.decreases[] | select(.kind == "entry_grant_widened" and (.detail | test("files:write:data/\\*")))] | length == 1' <<< "$DIFF" > /dev/null \
    || fail "read becoming write not reported: $DIFF"
# A certificate written before the access kind was read off the leaves printed
# every file grant `read+write` and carries no per-bound access: read as that.
jq '.grants[0].files |= (del(.open_access) | .access = "read+write" | .bounds |= map(del(.access)))' "$DIR/after.json" > "$DIR/old.json"
DIFF=$("$BLITZC" cert diff "$DIR/old.json" "$DIR/after.json" 2>/dev/null) || fail "an old certificate's read+write against the same grant is a decrease: $DIFF"


# ── 10. a declared row is a claim: the grant is what the entry reaches (#295) ──
# `main` used to be held to every effect whatever it declared, and its grant
# read the declared row: `performs sync` printed `processes: none` for a program
# that starts one. The row is checked like any function's (E001), and the grant
# reads what is reached — so a row wider than the reach does not widen it, and
# no row at all is the inferred set, never "everything".
cat > "$DIR/row_base.blz" <<'EOF'
import "std/process.blz"

allow fs, net, sync
allow proc exec("/bin/true")

fn run(arena: *Arena) -> Result<void> performs proc
    mut c: Command = Command.new(arena, "/bin/true")
    c.run(arena)?
    return Ok()
end

fn main() ROW
    mut arena = Arena.new(4096)
    defer arena.destroy()
    println(File.read(&arena, "notes.txt") ?? "")
    run(&arena)?
end
EOF
sed 's/^fn main() ROW$/fn main() performs sync/' "$DIR/row_base.blz" > "$DIR/row_narrow.blz"
sed 's/^fn main() ROW$/fn main() performs fs, proc/' "$DIR/row_base.blz" > "$DIR/row_match.blz"
sed 's/^fn main() ROW$/fn main() performs fs, proc, net/' "$DIR/row_base.blz" > "$DIR/row_wide.blz"
sed 's/^fn main() ROW$/fn main()/' "$DIR/row_base.blz" > "$DIR/row_none.blz"
if OUT=$("$BLITZC" "$DIR/row_narrow.blz" "$DIR/row_narrow.c" 2>&1); then fail "main's narrow row was trusted: $OUT"; fi
grep -qF "E001: Function 'main' calls 'File_read' which performs 'fs', but 'main' does not declare this effect" <<< "$OUT" \
    || fail "main reaching fs past its row: $OUT"
grep -qF "E001: Function 'main' calls 'run' which performs 'proc', but 'main' does not declare this effect" <<< "$OUT" \
    || fail "main reaching proc past its row: $OUT"
if OUT=$("$BLITZC" graph query "$DIR/row_narrow.blz" grant main 2>&1); then fail "a grant was printed from main's unchecked row: $OUT"; fi
for f in row_match row_wide row_none; do
    [ "$(grant "$DIR/$f.blz" main '.effects')" = "fs,proc" ] || fail "$f: main's grant is not what it reaches: $(grant "$DIR/$f.blz" main '.effects')"
    [ "$(grant "$DIR/$f.blz" main '.printed[0]')" = "effects: fs, proc" ] || fail "$f: printed effects: $(grant "$DIR/$f.blz" main '.printed[0]')"
    [ "$(grant "$DIR/$f.blz" main '.processes')" = listed ] || fail "$f: main runs a program and its grant does not list it"
    [ "$(grant "$DIR/$f.blz" main '.network.scope')" = none ] || fail "$f: a declared, unreached net widened the grant"
done
# Every entry reads the same way: a function by name, and a `test` block.
[ "$(grant "$DIR/row_wide.blz" run '.effects')" = proc ] || fail "a function's grant is not what it reaches"
cat > "$DIR/row_test.blz" <<'EOF'
import "std/process.blz"

allow net, sync
allow proc exec("/bin/true")

fn run(arena: *Arena) -> Result<void> performs proc
    mut c: Command = Command.new(arena, "/bin/true")
    c.run(arena)?
    return Ok()
end

test "wide row" performs proc, net
    run(ambient)?
end
EOF
[ "$(grant "$DIR/row_test.blz" "wide row" '.effects')" = proc ] || fail "a test block's grant is not what it reaches"
sed 's/performs proc, net$/performs sync/' "$DIR/row_test.blz" > "$DIR/row_test_narrow.blz"
if OUT=$("$BLITZC" "$DIR/row_test_narrow.blz" "$DIR/row_test_narrow.c" 2>&1); then fail "a test block's narrow row was trusted: $OUT"; fi
grep -qF "calls 'run' which performs 'proc'" <<< "$OUT" || fail "test block reaching proc past its row: $OUT"
# ── 11. each pattern's access is that of the writes whose value can match it ──
# One file grants two subtrees. The value a covered leaf receives is traced back
# along the call path to the call that names it: a literal or a top-level const
# is matched against each pattern of the cover, through a helper's parameter
# and across files; a value known only at run time admits every pattern.
access() { grant "$1" main "[.files.bounds[] | \"\(.pattern)=\(.access)\"] | join(\" \")"; }
cat > "$DIR/inout.blz" <<'EOF'
allow fs path("in/*")
allow fs path("out/*")

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    const body: string = File.read(&arena, "in/a.txt") ?? ""
    File.write("out/b.txt", body)?
end
EOF
[ "$(access "$DIR/inout.blz")" = "in/*=read out/*=read+write" ] || fail "a literal write: $(access "$DIR/inout.blz")"
grep -qxF 'files: read subtree ./in (rooted at the launch directory), from path("in/*"); read+write subtree ./out (rooted at the launch directory), from path("out/*")' \
    <<< "$(grant "$DIR/inout.blz" main '.printed[1]')" || fail "per-pattern line: $(grant "$DIR/inout.blz" main '.printed[1]')"
cat > "$DIR/inout_helper.blz" <<'EOF'
allow fs path("in/*")
allow fs path("out/*")

const REPORT = "out/r.txt"

fn save(dst: string, body: string) -> Result<void> performs fs
    File.write(dst, body)?
    return Ok()
end

fn relay(arena: *Arena, src: string, dst: string) -> Result<void> performs fs
    save(dst, File.read(arena, src)?)?
    return Ok()
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    relay(&arena, "in/a.txt", "out/b.txt")?
    save(REPORT, "done")?
end
EOF
[ "$(access "$DIR/inout_helper.blz")" = "in/*=read out/*=read+write" ] || fail "through two helpers and a const: $(access "$DIR/inout_helper.blz")"
sed 's|relay(&arena, "in/a.txt", "out/b.txt")?|relay(\&arena, "in/a.txt", "out/b.txt")?\n    save("in/c.txt", "x")?|' "$DIR/inout_helper.blz" > "$DIR/inout_both.blz"
[ "$(access "$DIR/inout_both.blz")" = "in/*=read+write out/*=read+write" ] || fail "a second call of the helper naming in/: $(access "$DIR/inout_both.blz")"
sed 's|save(REPORT, "done")?|save("out/".concat(\&arena, "dyn.txt"), "done")?|' "$DIR/inout_helper.blz" > "$DIR/inout_dyn.blz"
[ "$(access "$DIR/inout_dyn.blz")" = "in/*=read+write out/*=read+write" ] || fail "a value known only at run time: $(access "$DIR/inout_dyn.blz")"
# Across files: the helper's file grants both, the caller names the paths.
mkdir -p "$DIR/two"
cat > "$DIR/two/lib.blz" <<'EOF'
allow fs path("in/*")
allow fs path("out/*")

@path(src) @path(dst)
pub fn Lib_copy(arena: *Arena, src: string, dst: string) -> Result<void, FsError> performs fs
    File.write(dst, File.read(arena, src)?)?
    return Ok()
end
EOF
cat > "$DIR/two/main.blz" <<'EOF'
import "lib.blz"

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    Lib_copy(&arena, "in/a.txt", "out/b.txt")?
end
EOF
[ "$(access "$DIR/two/main.blz")" = "in/*=read out/*=read+write" ] || fail "a caller in another file naming the paths: $(access "$DIR/two/main.blz")"

echo "PASS: grant — none/whole/listed files, travel (and D1 through it), pattern shapes, net, proc, test entries, four printers agree, cert diff, read vs read+write, a declared row checked and never printed in place of the reach, per-pattern access traced to the call that names the path"
