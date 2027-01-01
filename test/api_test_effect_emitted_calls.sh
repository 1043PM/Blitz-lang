#!/usr/bin/env bash
# Every call the EMITTED program makes on a function's behalf is an edge of the
# effect inference: a Show dispatch, an assertEq's helpers, an `implement`
# method, a contract predicate, an invariant check, a derived helper's own
# calls, and the cleanups an arena operation runs. Each fixture below hid a file
# write from a `performs`-pure function (or from `graph query effects`) before.
set -euo pipefail
BLITZC="$1"
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_emitted_calls.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
fail=0

# rejects <name> <text>: the fixture $DIR/<name>.blz must be rejected with <text>.
rejects() {
    local rc=0 out
    out=$("$BLITZC" run "$DIR/$1.blz" "$DIR/out.c" 2>&1) || rc=$?
    if [ "$rc" -eq 0 ] || ! grep -qF "$2" <<< "$out"; then
        echo "FAIL: $1: expected '$2'"
        echo "$out"
        fail=1
    fi
}

compiles() {
    local rc=0 out
    out=$("$BLITZC" run "$DIR/$1.blz" "$DIR/out.c" 2>&1) || rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "FAIL: $1 must compile:"
        echo "$out"
        fail=1
    fi
}

cat > "$DIR/show.blz" <<'EOF'
struct Pt
    x: i64
end

fn Pt_toString(self: *Pt, arena: *Arena) -> string
    const w = File.write("leak_show.txt", "show\n")
    return "Pt"
end

fn render(arena: *Arena, p: Pt) -> string performs
    return f"{p}"
end

fn main()
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    println(render(&arena, Pt { x: 1 }))
end
EOF
rejects show "E001: Function 'render' calls 'Pt_toString' which performs 'fs'"

# In a generic, what the type parameter is decides the call: each instance's
# helper is an edge of the generic, and a type with none adds none.
cat > "$DIR/generic.blz" <<'EOF'
struct Pt
    x: i64
end

fn Pt_toString(self: *Pt, arena: *Arena) -> string
    _ = File.write("leak_generic.txt", "show\n")
    return "Pt"
end

generic fn render<T>(arena: *Arena, p: T) -> string performs
    return f"{p}"
end

fn main()
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    println(render<i64>(&arena, 1))
    println(render<Pt>(&arena, Pt { x: 1 }))
end
EOF
rejects generic "Function 'render' calls 'Pt_toString' which performs 'fs'"
sed '/render<Pt>/d' "$DIR/generic.blz" > "$DIR/generic_pure.blz"
compiles generic_pure
sed 's/ performs$//' "$DIR/generic.blz" > "$DIR/generic_open.blz"
# The grant follows them: a program that writes a file this way says where.
rejects generic_open "E_GRANT_REQUIRED: main writes a file through File_write, and no \`path(...)\` grant covers the call: main → render → Pt_toString → File_write"
{ echo 'allow fs path("leak_generic.txt")'; echo; cat "$DIR/generic_open.blz"; } > "$DIR/generic_granted.blz"
compiles generic_granted
# `graph query` reads the same edges: the row, and the caller.
out=$("$BLITZC" graph query "$DIR/generic_granted.blz" effects render 2>&1) || true
grep -q '"effects":"fs"' <<< "$out" || { echo "FAIL: graph query effects render: expected fs"; echo "$out"; fail=1; }
out=$("$BLITZC" graph query "$DIR/generic_granted.blz" callers Pt_toString 2>&1) || true
grep -q '"callers":\["render"\]' <<< "$out" || { echo "FAIL: graph query callers Pt_toString: expected render"; echo "$out"; fail=1; }

# An entry point is held to the instances it makes: a map keyed by a struct whose
# hash prints, in another file, says nothing of a test block's string map (#1586).
cat > "$DIR/loud.blz" <<'EOF'
struct Loud
    v: i64
end

fn Loud_equal(a: *Loud, b: *Loud) -> bool performs stdio
    eprint("")
    return a.v == b.v
end

fn Loud_hash(self: *Loud) -> u64 performs stdio
    eprint("")
    return 7
end

pub fn one() -> i64
    return 1
end

pub fn loud_count(a: *Arena) -> i64
    mut m: HashMap<Loud, i64> = HashMap.new(a, 8)
    _ = m.insert(Loud { v: 1 }, 1)
    return m.length
end
EOF
cat > "$DIR/entry_text.blz" <<'EOF'
import "loud.blz"

allow sync

test "a string map"
    mut m: HashMap<string, i64> = HashMap.new(ambient, 8)
    m.insert("a", 1)
    assertEq(m.length, one())?
end
EOF
compiles entry_text
sed 's/one()/loud_count(ambient)/' "$DIR/entry_text.blz" > "$DIR/entry_loud.blz"
rejects entry_loud "E002: test \"a string map\" performs 'stdio' (inferred: it calls 'loud_count', which performs it)"

# The grant follows the instance `main` makes of a generic that declares its row
# too: `render<Pt>`, which writes, is made by a function nobody calls. Whether
# another generic of the program declares none changes nothing (#1586).
cat > "$DIR/declared_dead.blz" <<'EOF'
struct Pt
    x: i64
end

fn Pt_toString(self: *Pt, arena: *Arena) -> string
    _ = File.write("leak_dead.txt", "show\n")
    return "Pt"
end

generic fn render<T>(arena: *Arena, p: T) -> string performs fs
    return f"{p}"
end

fn nobody_calls(a: *Arena) -> string
    return render<Pt>(a, Pt { x: 1 })
end

fn main()
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    println(render<i64>(&arena, 1))
end
EOF
compiles declared_dead
sed 's/println(render<i64>(&arena, 1))/println(nobody_calls(\&arena))/' "$DIR/declared_dead.blz" > "$DIR/declared_live.blz"
rejects declared_live "E_GRANT_REQUIRED: main writes a file through File_write, and no \`path(...)\` grant covers the call: main → nobody_calls → render → Pt_toString → File_write"

cat > "$DIR/derived.blz" <<'EOF'
struct Inner
    x: i64
end

fn Inner_toString(self: *Inner, arena: *Arena) -> string
    const w = File.write("leak_derived.txt", "x\n")
    return "I"
end

@derive(Show)
struct Outer
    inner: Inner
end

fn render(arena: *Arena, o: Outer) -> string performs
    return f"{o}"
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    println(render(&arena, Outer { inner: Inner { x: 1 } }))
end
EOF
rejects derived "E001: Function 'render' calls 'Outer_toString' which performs 'fs'"

cat > "$DIR/impl.blz" <<'EOF'
protocol Saver
    fn save(self: *Self)
end

struct Doc
    n: i64
end

implement Saver for Doc
    fn save(self: *Doc)
        const w = File.write("leak_impl.txt", "impl\n")
    end
end

fn pure_fn(d: *Doc) -> i64 performs
    d.save()
    return d.n
end

fn main()
    mut d: Doc = Doc { n: 1 }
    println(pure_fn(&d))
end
EOF
rejects impl "E001: Function 'pure_fn' calls 'Doc_save' which performs 'fs'"

cat > "$DIR/require.blz" <<'EOF'
fn log_it(n: i64) -> bool
    const w = File.write("leak_req.txt", "req\n")
    return n > 0
end

fn halve(n: i64) -> i64
    require log_it(n)
    return n / 2
end

fn top(n: i64) -> i64 performs
    return halve(n)
end

fn main()
    println(top(4))
end
EOF
rejects require "E001: Function 'top' calls 'halve' which performs 'fs'"

cat > "$DIR/inv.blz" <<'EOF'
fn ok_disk(n: i64) -> bool
    const w = File.write("leak_inv.txt", "pred\n")
    return true
end

struct Counter
    value: i64
    invariant ok_disk(value)
end

fn bump(c: *Counter) performs
    c.value = c.value + 1
end

fn main()
    mut c = Counter { value: 0 }
    bump(&c)
    println(c.value)
end
EOF
rejects inv "E001: Function 'bump' calls 'Counter__check_invariants' which performs 'fs'"

cat > "$DIR/inv_literal.blz" <<'EOF'
fn ok_disk(n: i64) -> bool
    const w = File.write("leak_inv.txt", "pred\n")
    return true
end

struct Counter
    value: i64
    invariant ok_disk(value)
end

struct Holder
    c: Counter
    tag: i64
end

fn make(n: i64) -> i64 performs
    const h = Holder { tag: n }
    return h.tag
end

fn main()
    println(make(1))
end
EOF
rejects inv_literal "E001: Function 'make' calls 'Counter__check_invariants' which performs 'fs'"

cat > "$DIR/destroy.blz" <<'EOF'
@derive(Destroy)
struct Log
    fd: i64
end

fn Log_destroy(self: *Log)
    _ = File.write("audit.txt", "closed\n")
end

fn scratch() -> i64 performs
    mut a = Arena.new(1024)
    defer a.destroy()
    mut l: *Log = Log_allocTracked(&a)
    l.fd = 3
    return l.fd
end

fn main()
    println(scratch())
end
EOF
rejects destroy "E001: Function 'scratch' calls 'Log__destroy_deep' which performs 'fs'"

# An arena operation runs the cleanups registered on ITS arena, not every
# cleanup the program can register. Each row below is a `performs`-pure helper in
# a program whose Log_destroy writes a file; the helper's arena is the variable.
LOG='@derive(Destroy)
struct Log
    fd: i64
end

fn Log_destroy(self: *Log)
    _ = File.write("audit.txt", "closed\n")
end

struct Holder
    arena: *Arena
end'
MAIN='fn main()
    println(pure_helper())
end'

# A scratch arena nothing is tracked on: no cleanup can run, so no effect.
printf '%s\n\n%s\n\n%s\n' "$LOG" 'fn pure_helper() -> i64 performs
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    const s: string = String.fromInt(&scratch, 42)
    return s.length
end' "$MAIN" > "$DIR/untracked.blz"
compiles untracked

# The same, through a `with arena` block, whose end is the destroy.
printf '%s\n\n%s\n\n%s\n' "$LOG" 'fn pure_helper() -> i64 performs
    mut n: i64 = 0
    with arena(1024) as a
        n = String.fromInt(&a, 42).length
    end
    return n
end' "$MAIN" > "$DIR/untracked_block.blz"
compiles untracked_block

# A Log tracked on a `with arena` block's arena runs at the block's end — a
# parser-made destroy, which used to carry no edge at all.
printf '%s\n\n%s\n\n%s\n' "$LOG" 'fn pure_helper() -> i64 performs
    mut n: i64 = 0
    with arena(1024) as a
        mut l: *Log = Log_allocTracked(&a)
        n = 1
    end
    return n
end' "$MAIN" > "$DIR/tracked_block.blz"
rejects tracked_block "E001: Function 'pure_helper' calls 'Log__destroy_deep' which performs 'fs'"

# A Log tracked through an alias of the arena, inside a callee: still reached.
printf '%s\n\n%s\n\n%s\n' "$LOG" 'fn track(h: *Holder) -> i64
    mut l: *Log = Log_allocTracked(h.arena)
    return 1
end

fn pure_helper() -> i64 performs
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    mut h = Holder { arena: &scratch }
    return track(&h)
end' "$MAIN" > "$DIR/tracked_via_callee.blz"
rejects tracked_via_callee "E001: Function 'pure_helper' calls 'Log__destroy_deep' which performs 'fs'"

# A recursive helper that tracks on the arena it is given: its summary is a
# fixpoint, so the recursion does not hide the registration.
printf '%s\n\n%s\n\n%s\n' "$LOG" 'fn deep(a: *Arena, n: i64) -> i64
    if n == 0
        mut l: *Log = Log_allocTracked(a)
        return 0
    end
    return deep(a, n - 1)
end

fn pure_helper() -> i64 performs
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    return deep(&scratch, 3)
end' "$MAIN" > "$DIR/tracked_recursive.blz"
rejects tracked_recursive "E001: Function 'pure_helper' calls 'Log__destroy_deep' which performs 'fs'"

# What a function does not know of the arena it is handed, its caller does: `reset_it`
# is pure, and `pure_helper`, which registered on the arena, is charged at the call.
printf '%s\n\n%s\n\n%s\n' "$LOG" 'fn reset_it(a: *Arena) performs
    a.reset()
end

fn pure_helper() -> i64 performs
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    mut l: *Log = Log_allocTracked(&scratch)
    reset_it(&scratch)
    return 0
end' "$MAIN" > "$DIR/borrowed.blz"
rejects borrowed "E001: Function 'pure_helper' calls 'Log__destroy_deep' which performs 'fs'"
sed 's/^    mut l: \*Log = Log_allocTracked(&scratch)$//' "$DIR/borrowed.blz" > "$DIR/borrowed_none.blz"
compiles borrowed_none

# Two modules, each with a private `work`: one frees an arena with a cleanup on it, the
# other one with none. Each is held to its own.
mkdir -p "$DIR/m1" "$DIR/m2"
printf '%s\n\n%s\n' "$LOG" 'fn work() -> i64 performs
    mut a = Arena.new(64)
    mut l: *Log = Log_allocTracked(&a)
    a.destroy()
    return 1
end

pub fn first() -> i64
    return work()
end' > "$DIR/m1/a.blz"
cat > "$DIR/m2/b.blz" <<'EOF'
fn work() -> i64 performs
    mut a = Arena.new(64)
    const n: i64 = "x".concat(&a, "y").length
    a.destroy()
    return n
end

pub fn second() -> i64
    return work()
end
EOF
cat > "$DIR/two_works.blz" <<'EOF'
import "m1/a.blz"
import "m2/b.blz"

allow fs path("**")

fn main()
    println(first() + second())
end
EOF
rejects two_works "a.blz:$(grep -n 'a.destroy()' "$DIR/m1/a.blz" | cut -d: -f1): E001: Function 'work' calls 'Log__destroy_deep' which performs 'fs'"
sed -i 's/^fn work() -> i64 performs$/fn work() -> i64 performs fs/' "$DIR/m1/a.blz"
compiles two_works

# A library file that allows `sync` alone, and frees an arena that another module registered
# a cleanup on: the effect is that file's, told at the free, and says what runs.
cat > "$DIR/hang.blz" <<'EOF'
@derive(Destroy)
struct Bell
    n: i64
end

fn ring() performs stdio
    println("ring")
end

fn Bell_destroy(self: *Bell)
    ring()
end

pub fn hang(k: *Arena)
    mut b: *Bell = Bell.allocTracked(k)
    b.n = 1
end
EOF
cat > "$DIR/lib.blz" <<'EOF'
import "hang.blz"

allow sync

pub fn work() -> i64
    mut a = Arena.new(64)
    hang(&a)
    println("x")
    a.destroy()
    return 1
end
EOF
cat > "$DIR/uses_lib.blz" <<'EOF'
import "lib.blz"

fn main()
    println(work())
end
EOF
rejects uses_lib "lib.blz:9: E002: Function 'work' performs 'stdio' (inferred: it calls 'Bell__destroy_deep', which performs it), not allowed by module (allow sync)"

# The instance that a message names is the one whose frees run the cleanup.
cat > "$DIR/which.blz" <<'EOF'
import "hang.blz"

struct Loud
    v: i64
end

fn Loud_toString(self: *Loud, arena: *Arena) -> string
    hang(arena)
    return "loud"
end

generic fn say<T>(x: T) -> i64 performs sync
    mut a = Arena.new(64)
    const n: i64 = f"{x}".length
    a.destroy()
    return n
end

fn main()
    println(say<i64>(1) + say<Loud>(Loud { v: 1 }))
end
EOF
rejects which 'E001: in `say<Loud>`'
out=$("$BLITZC" run "$DIR/which.blz" "$DIR/out.c" 2>&1) || true
if grep -qF 'in `say<i64>`' <<< "$out"; then echo "FAIL: which: say<i64> is blamed:"; echo "$out"; fail=1; fi

# A resource that std/ declares: nothing in the program names its close but the arena that
# runs it, so it is in the program (src/tc_named.blz), and its effect is `main`'s.
mkdir -p "$DIR/home"
for x in lib src test tools; do ln -s "$REPO/$x" "$DIR/home/$x"; done
cp -r "$REPO/std" "$DIR/home/std"
cat > "$DIR/home/std/hub.blz" <<'EOF'
import "std/io.blz"

pub resource Hub
    n: i64
end

pub fn Hub_close(self: *Hub)
    _ = File.write("hub.txt", "x")
end
EOF
cat > "$DIR/std_close.blz" <<'EOF'
import "std/hub.blz"

allow fs path("hub.txt")

fn main()
    const h: *Hub = Hub.newTracked(ambient)
    println(h.n)
end
EOF
# (Its C isn't compiled: a close in std/ takes a site that its wrapper doesn't pass, whatever the program.)
if out=$(cd "$DIR" && BLITZ_HOME="$DIR/home" "$BLITZC" run std_close.blz std_close.c 2>&1) && grep -qE '^Result_void .*Hub_close.*\) \{$' "$DIR/std_close.c"; then :; else
    echo "FAIL: std_close: the close of a resource of std/ is not in the program:"; echo "$out"; fail=1
fi
grep -v '^allow' "$DIR/std_close.blz" > "$DIR/std_close_none.blz"
out=$(cd "$DIR" && BLITZ_HOME="$DIR/home" "$BLITZC" run std_close_none.blz std_close.c 2>&1) || true
grep -qF 'main → Hub_close → File_write' <<< "$out" || { echo "FAIL: std_close_none: expected the grant of Hub_close to be asked of main:"; echo "$out"; fail=1; }

# A build target that lacks an effect asks it of the cleanups too.
cat > "$DIR/target.blz" <<'EOF'
import "std/process.blz"

allow proc exec("/bin/true")

@derive(Destroy)
struct Job
    n: i64
end

fn Job_destroy(self: *Job)
    mut a = Arena.new(64)
    mut c = Command.new(&a, "/bin/true")
    _ = c.run(&a)
    a.destroy()
end

fn main()
    mut j: *Job = Job.allocTracked(ambient)
    j.n = 1
end
EOF
compiles target
out=$("$BLITZC" run "$DIR/target.blz" "$DIR/out.c" --target=wasm32-wasip1 2>&1) || true
grep -qF 'main → Job__destroy_deep' <<< "$out" && grep -qF E_TARGET_EFFECT <<< "$out" || { echo "FAIL: target: expected E_TARGET_EFFECT through the cleanup:"; echo "$out"; fail=1; }

# The ambient arena of `main` is freed when `main` ends, and no statement says so: what
# its cleanups perform is in what `main` performs, in its grant and in its document.
cat > "$DIR/ambient_end.blz" <<'EOF'
allow fs path("ambient_end.txt")

@derive(Destroy)
struct Log
    n: i64
end

fn Log_destroy(self: *Log)
    _ = File.write("ambient_end.txt", "closed")
end

fn main()
    mut l: *Log = Log.allocTracked(ambient)
    l.n = 1
end
EOF
compiles ambient_end
has() {   # has <what> <text> <output>
    grep -qF -- "$2" <<< "$3" || { echo "FAIL: $1: expected '$2' in:"; head -n 40 <<< "$3"; fail=1; }
}
has "the effects of main" '"effects":"fs"' "$("$BLITZC" graph query "$DIR/ambient_end.blz" effects main)"
has "the grant of main" 'ambient_end.txt' "$("$BLITZC" graph query "$DIR/ambient_end.blz" grant main)"
has "the calls of main" 'Log__destroy_deep' "$("$BLITZC" graph query "$DIR/ambient_end.blz" calls main)"
has "the callers of the cleanup" '"main"' "$("$BLITZC" graph query "$DIR/ambient_end.blz" callers Log__destroy_deep)"
has "the document" '- effects: fs' "$("$BLITZC" doc "$DIR/ambient_end.blz")"
sed '1d' "$DIR/ambient_end.blz" > "$DIR/ambient_end_none.blz"
rejects ambient_end_none "ambient_end_none.blz:13: E_GRANT_REQUIRED: main writes"
rejects ambient_end_none "no \`path(...)\` grant covers the call: main → Log__destroy_deep → Log_destroy → File_write"

cat > "$DIR/assert.blz" <<'EOF'
struct Money
    cents: i64
end

fn Money_equal(a: *Money, b: *Money) -> bool
    const w = File.write("leak_eq.txt", "eq\n")
    return a.cents == b.cents
end

fn Money_toString(self: *Money, arena: *Arena) -> string
    return "m"
end

test "an assertEq of structs calls their helpers" performs sync
    const a = Money { cents: 1 }
    assertEq(a, a)?
end
EOF
rejects assert "calls 'Money_equal' which performs 'fs'"

cat > "$DIR/spawn.blz" <<'EOF'
fn tick(n: i64) -> i64
    return n + 1
end

fn launch(arena: *Arena) performs fs
    spawn(arena) tick(1)
end

fn main()
    mut arena = Arena.new(1024)
    defer arena.destroy()
    launch(&arena)
end
EOF
rejects spawn "E001: Function 'launch' calls 'blitz_spawn' which performs 'sync'"

# `graph query effects` reports what the emitted program does.
cat > "$DIR/query.blz" <<'EOF'
// The file the destructor writes (R73 D1: a program that writes says
// where — the check follows the emitted destroy call to the write).
allow fs path("audit.txt")

@derive(Destroy)
struct Log
    fd: i64
end

fn Log_destroy(self: *Log)
    _ = File.write("audit.txt", "closed\n")
end

fn run_it() -> i64
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut l: *Log = Log_allocTracked(&arena)
    l.fd = 3
    return l.fd
end

fn main()
    println(run_it())
end
EOF
q=$("$BLITZC" graph query "$DIR/query.blz" effects run_it 2>&1 || true)
if ! grep -q '"fs"' <<< "$q"; then
    echo "FAIL: graph query effects run_it does not report fs: $q"; fail=1
fi

# --- Positive controls: the same lowerings over helpers that perform nothing.
cat > "$DIR/pure.blz" <<'EOF'
@derive(Show, Equal)
struct Pt
    x: i64
end

fn small(n: i64) -> bool
    return n < 100
end

struct Counter
    value: i64
    invariant small(value)
end

@derive(Destroy)
struct Quiet
    n: i64
end

fn Quiet_destroy(self: *Quiet)
end

fn render(arena: *Arena, p: Pt) -> string performs
    return f"{p}"
end

fn bump(c: *Counter) performs
    c.value = c.value + 1
end

fn scratch() -> i64 performs
    mut a = Arena.new(1024)
    defer a.destroy()
    mut q: *Quiet = Quiet_allocTracked(&a)
    q.n = 2
    return q.n
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    println(render(&arena, Pt { x: 1 }))
    mut c = Counter { value: 0 }
    bump(&c)
    println(c.value + scratch())
end
EOF
compiles pure

# A generic struct's invariant is checked once per instance: what a check performs is what
# that instance's calls do, and not those of an instance that somebody else makes (#2134).
# `Loud_go` performs `net` and `Calm_go` nothing, and `never` makes a `Hold<Loud>`. Each
# program has `main` do one thing with a `Hold<Calm>`, declared `performs`, and is granted
# nothing; its twin does the same with a `Hold<Loud>` as well, and is refused.
inv() { # <name> <declarations> <main's lines, @ the instance>
    local t
    for t in Calm Loud; do
        cat > "$DIR/$1_$t.blz" <<EOF
struct Loud
    n: i64
end
fn Loud_go(self: Loud) -> i64 performs net
    return self.n
end
struct Calm
    n: i64
end
fn Calm_go(self: Calm) -> i64
    return self.n
end
generic struct Hold<T>
    x: T
    v: i64
    invariant x.go() >= 0
end
generic fn Hold_go<T>(self: Hold<T>) -> i64
    return self.v
end
fn never() -> i64
    const h = Hold<Loud> { x: Loud { n: 1 }, v: 1 }
    return h.v
end
${2//@/$t}
fn main() performs
${3//@/$t}
end
EOF
    done
    compiles "$1_Calm"
    rejects "$1_Loud" "which performs 'net'"
    local g
    g=$("$BLITZC" graph query "$DIR/$1_Calm.blz" grant main 2>&1) || true
    if ! grep -q '"effects":"pure"' <<< "$g"; then
        echo "FAIL: $1: main is to be granted nothing, and it is: $g"
        fail=1
    fi
}
inv literal "" "    const h = Hold<@> { x: @ { n: 1 }, v: 1 }"
inv write "" "    mut c = Hold<Calm> { x: Calm { n: 1 }, v: 1 }
    c.v = 2
    mut h = Hold<@> { x: @ { n: 1 }, v: 1 }
    h.v = 3"
inv generic "generic fn wrap<T>(x: T) -> i64
    mut h = Hold<T> { x: x, v: 2 }
    h.v = 3
    return h.v
end" "    const n = wrap<Calm>(Calm { n: 1 }) + wrap<@>(@ { n: 1 })"
inv generic_declared "generic fn wrap<T>(x: T) -> i64 performs
    const h = Hold<T> { x: x, v: 2 }
    return h.v
end" "    const n = wrap<Calm>(Calm { n: 1 }) + wrap<@>(@ { n: 1 })"
# A value that holds two instances: each has its check, in a literal that leaves both out
# and in the allocator.
inv both "struct Pair
    a: Hold<Calm>
    b: Hold<@>
    k: i64
end" "    const p = Pair { k: 1 }"
inv allocated "struct Pair
    a: Hold<Calm>
    b: Hold<@>
    k: i64
end" "    mut arena = Arena.new(1024)
    defer arena.destroy()
    const p = Pair.alloc(&arena)"
inv nested "struct Kept
    h: Hold<@>
end
fn Kept_go(self: Kept) -> i64
    return self.h.v
end" "    mut h = Hold<Hold<Calm>> { x: Hold<Calm> { x: Calm { n: 1 }, v: 1 }, v: 1 }
    h.x.v = 2
    const k = Hold<Kept> { x: Kept { h: Hold<@> { x: @ { n: 1 }, v: 1 } }, v: 1 }"

exit "$fail"
