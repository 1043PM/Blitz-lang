#!/usr/bin/env bash
# The per-file import scope, position by position (R66 P2).
#
# One rule — a file sees the prelude and its own imports — has to hold at EVERY
# place a name can be written: a call, a namespace call, a method (plain and on
# a number), a generic (explicit and deduced), a type in each declaration slot,
# a struct / alloc / generic-struct literal, a variant constructor and tag, a
# match pattern, a constant (in code, in a pattern, in a field default, in
# another constant), an enum value, a machine event and literal, a derived
# helper, `Foo.alloc`, an f-string, a closure body, a spawn target, a pipeline
# stage, a contract, a closure phantom, a union payload, a compose parameter,
# a generic body, and a test block.
#
# Each position is written TWICE, against one library (lib.blz):
#   bad  the using file does NOT import lib.blz, a sibling does — it must be
#        E_NOT_IMPORTED, reported in the using file;
#   ok   the using file imports lib.blz itself — it must compile with no
#        diagnostic at all, which also proves the use MARKED the import used
#        (an unmarked import would be E_UNUSED_IMPORT).
# A position the checker does not walk shows up as a `bad` that compiles; a
# position it walks but does not count as a use shows up as a noisy `ok`.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && [ ! -f "$BLITZC" ] && BLITZC="$REPO/build/blitzc.exe"
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
cd "$REPO" || exit 1
cat > "$W/lib.blz" <<'EOF'
import "std/math.blz"

pub const LIMIT: i64 = 7
pub const DEFAULT_PORT: i64 = 80

pub enum Color
    Red
    Green
end

pub union Shape
    Circle(i64)
    Square(i64)
end

pub union Verdict
    Pass
    Skip
end

@derive(Clone, Show, Equal, Hash)
pub struct Foo
    a: i64
end

pub fn Foo_make(n: i64) -> Foo
    return Foo { a: n }
end

pub fn Foo_twice(f: *Foo) -> i64
    return f.a * 2
end

pub fn helper(n: i64) -> i64
    return n + 1
end

pub fn is_pos(n: i64) -> bool
    return n > 0
end

pub generic fn gid<T>(x: T) -> T
    return x
end

pub generic struct Box<T>
    v: T
end

pub machine Door
    state Closed
    state Open
    state Off terminal
    on open: Closed -> Open
    on shutdown: Closed | Open -> Off
end

pub fn work(n: i64) performs sync
    println(n)
end

pub fn root2(x: f64) -> f64
    return x.sqrt()
end
EOF

miss=""; noise=""; n=0
cell() {   # cell <name>   (files already written under $W/c_<name>)
    local d="$W/c_$1" bad ok
    bad=$("$BLITZC" run "$d/main_bad.blz" "$d/b.c" 2>&1 | grep -v "^C00")
    ok=$("$BLITZC" run "$d/main_ok.blz" "$d/o.c" 2>&1 | grep -v "^C00")
    grep -qE "_bad\.blz:[0-9]+:.*E_NOT_IMPORTED" <<< "$bad" || miss="$miss $1"
    [ -z "$ok" ] || noise="$noise $1"
    n=$((n+1))
}

mkdir -p "$W/c_alloc_lit"
cat > "$W/c_alloc_lit/use_bad.blz" <<'EOF'
fn mk() allocs
    const p = alloc Foo { a: 1 }
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_alloc_lit/use_ok.blz" <<'EOF'
import "../lib.blz"
fn mk() allocs
    const p = alloc Foo { a: 1 }
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_alloc_lit/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_alloc_lit/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell alloc_lit

# The instance `gid<i64>` has the C name of another file's template, `gid_i64`: the file
# that a call needs is the one of the template that it names, before its argument or after.
cat > "$W/beside.blz" <<'EOF'
pub generic fn gid_i64<T>(x: T) -> i64
    return 7
end
EOF
mkdir -p "$W/c_generic_beside"
cat > "$W/c_generic_beside/use_bad.blz" <<'EOF'
import "../beside.blz"
pub fn run_use() performs sync
    println(gid_i64(1) + gid<i64>(1))
end
EOF
cat > "$W/c_generic_beside/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    println(gid<i64>(1))
end
EOF
cat > "$W/c_generic_beside/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_generic_beside/main_ok.blz" <<'EOF'
import "../beside.blz"
import "use_ok.blz"
fn main() performs sync
    println(gid_i64("a"))
    run_use()
end
EOF
cell generic_beside

mkdir -p "$W/c_ufcs_beside"
cat > "$W/c_ufcs_beside/use_bad.blz" <<'EOF'
import "../beside.blz"
pub fn run_use() performs sync
    const n: i64 = 3
    println(gid_i64(1) + n.gid())
end
EOF
cat > "$W/c_ufcs_beside/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    const n: i64 = 3
    println(n.gid())
end
EOF
cat > "$W/c_ufcs_beside/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_ufcs_beside/main_ok.blz" <<'EOF'
import "../beside.blz"
import "use_ok.blz"
fn main() performs sync
    println(gid_i64("a"))
    run_use()
end
EOF
cell ufcs_beside

mkdir -p "$W/c_annot_local"
cat > "$W/c_annot_local/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut f: *Foo = null
end
EOF
cat > "$W/c_annot_local/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut f: *Foo = null
end
EOF
cat > "$W/c_annot_local/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_annot_local/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell annot_local

mkdir -p "$W/c_call"
cat > "$W/c_call/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r: i64 = helper(1)
end
EOF
cat > "$W/c_call/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r: i64 = helper(1)
end
EOF
cat > "$W/c_call/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_call/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell call

mkdir -p "$W/c_closure_body"
cat > "$W/c_closure_body/use_bad.blz" <<'EOF'
fn app(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r = app(1, fn(n: i64) -> i64
        return helper(n) + 1
    end)
end
EOF
cat > "$W/c_closure_body/use_ok.blz" <<'EOF'
import "../lib.blz"
fn app(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r = app(1, fn(n: i64) -> i64
        return helper(n) + 1
    end)
end
EOF
cat > "$W/c_closure_body/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_closure_body/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell closure_body

# The function handed over by its name is named from the file that writes it.
mkdir -p "$W/c_closure_name"
cat > "$W/c_closure_name/use_bad.blz" <<'EOF'
fn app(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r = app(1, helper)
end
EOF
cat > "$W/c_closure_name/use_ok.blz" <<'EOF'
import "../lib.blz"
fn app(x: i64, body: fn(i64) -> i64) -> i64
    return body(x)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r = app(1, helper)
end
EOF
cat > "$W/c_closure_name/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_closure_name/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell closure_name

mkdir -p "$W/c_closure_phantom"
cat > "$W/c_closure_phantom/use_bad.blz" <<'EOF'
fn cph(body: fn(Foo) -> i64) -> i64
    return 0
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_closure_phantom/use_ok.blz" <<'EOF'
import "../lib.blz"
fn cph(body: fn(Foo) -> i64) -> i64
    return 0
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_closure_phantom/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_closure_phantom/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell closure_phantom

mkdir -p "$W/c_compose"
cat > "$W/c_compose/use_bad.blz" <<'EOF'
machine Lk
    state L
    state U
    state Off terminal
    on unlock: L -> U
    on shutdown: L | U -> Off
end
compose DL(door: Door, lock: Lk)
    invariant not (door.Open and lock.L)
    on open: door.Closed -> door.Open when lock.U
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_compose/use_ok.blz" <<'EOF'
import "../lib.blz"
machine Lk
    state L
    state U
    state Off terminal
    on unlock: L -> U
    on shutdown: L | U -> Off
end
compose DL(door: Door, lock: Lk)
    invariant not (door.Open and lock.L)
    on open: door.Closed -> door.Open when lock.U
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_compose/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_compose/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell compose

mkdir -p "$W/c_const"
cat > "$W/c_const/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r: i64 = LIMIT
end
EOF
cat > "$W/c_const/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r: i64 = LIMIT
end
EOF
cat > "$W/c_const/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_const/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell const

mkdir -p "$W/c_const_pattern"
cat > "$W/c_const_pattern/use_bad.blz" <<'EOF'
fn cp(n: i64) -> i64
    match n
        case LIMIT => return 1
        case _ => return 0
    end
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_const_pattern/use_ok.blz" <<'EOF'
import "../lib.blz"
fn cp(n: i64) -> i64
    match n
        case LIMIT => return 1
        case _ => return 0
    end
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_const_pattern/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_const_pattern/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell const_pattern

mkdir -p "$W/c_contract"
cat > "$W/c_contract/use_bad.blz" <<'EOF'
fn ct(n: i64) -> Result<i64>
    require is_pos(n)
    return Ok(n)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_contract/use_ok.blz" <<'EOF'
import "../lib.blz"
fn ct(n: i64) -> Result<i64>
    require is_pos(n)
    return Ok(n)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_contract/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_contract/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell contract

mkdir -p "$W/c_derived_clone"
cat > "$W/c_derived_clone/use_bad.blz" <<'EOF'
fn dc(f: *Foo, a: *Arena) -> Foo
    return Foo_clone(f, a)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_derived_clone/use_ok.blz" <<'EOF'
import "../lib.blz"
fn dc(f: *Foo, a: *Arena) -> Foo
    return Foo_clone(f, a)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_derived_clone/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_derived_clone/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell derived_clone

mkdir -p "$W/c_enum_value"
cat > "$W/c_enum_value/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const c = Color.Red
end
EOF
cat > "$W/c_enum_value/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const c = Color.Red
end
EOF
cat > "$W/c_enum_value/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_enum_value/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell enum_value

mkdir -p "$W/c_field_default"
cat > "$W/c_field_default/use_bad.blz" <<'EOF'
struct Cfg
    port: i64 = DEFAULT_PORT
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_field_default/use_ok.blz" <<'EOF'
import "../lib.blz"
struct Cfg
    port: i64 = DEFAULT_PORT
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_field_default/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_field_default/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell field_default

mkdir -p "$W/c_field_type"
cat > "$W/c_field_type/use_bad.blz" <<'EOF'
struct Hold
    f: *Foo
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_field_type/use_ok.blz" <<'EOF'
import "../lib.blz"
struct Hold
    f: *Foo
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_field_type/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_field_type/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell field_type

mkdir -p "$W/c_foo_alloc"
cat > "$W/c_foo_alloc/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const p: *Foo = Foo.alloc(&arena)
end
EOF
cat > "$W/c_foo_alloc/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const p: *Foo = Foo.alloc(&arena)
end
EOF
cat > "$W/c_foo_alloc/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_foo_alloc/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell foo_alloc

mkdir -p "$W/c_fstring_call"
cat > "$W/c_fstring_call/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    println(f"{helper(2)}")
end
EOF
cat > "$W/c_fstring_call/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    println(f"{helper(2)}")
end
EOF
cat > "$W/c_fstring_call/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_fstring_call/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell fstring_call

mkdir -p "$W/c_generic_body"
cat > "$W/c_generic_body/use_bad.blz" <<'EOF'
generic fn gb<T>(x: T) -> i64
    return helper(1)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_generic_body/use_ok.blz" <<'EOF'
import "../lib.blz"
generic fn gb<T>(x: T) -> i64
    return helper(1)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_generic_body/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_generic_body/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell generic_body

mkdir -p "$W/c_generic_explicit"
cat > "$W/c_generic_explicit/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r: i64 = gid<i64>(3)
end
EOF
cat > "$W/c_generic_explicit/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r: i64 = gid<i64>(3)
end
EOF
cat > "$W/c_generic_explicit/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_generic_explicit/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell generic_explicit

mkdir -p "$W/c_generic_inferred"
cat > "$W/c_generic_inferred/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r: i64 = gid(3)
end
EOF
cat > "$W/c_generic_inferred/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r: i64 = gid(3)
end
EOF
cat > "$W/c_generic_inferred/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_generic_inferred/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell generic_inferred

mkdir -p "$W/c_generic_struct"
cat > "$W/c_generic_struct/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const b = Box<i64> { v: 1 }
end
EOF
cat > "$W/c_generic_struct/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const b = Box<i64> { v: 1 }
end
EOF
cat > "$W/c_generic_struct/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_generic_struct/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell generic_struct

mkdir -p "$W/c_global_const_use"
cat > "$W/c_global_const_use/use_bad.blz" <<'EOF'
const MINE: i64 = LIMIT * 2
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_global_const_use/use_ok.blz" <<'EOF'
import "../lib.blz"
const MINE: i64 = LIMIT * 2
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_global_const_use/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_global_const_use/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell global_const_use

mkdir -p "$W/c_machine_event"
cat > "$W/c_machine_event/use_bad.blz" <<'EOF'
fn me(d: *Door)
    d.open()?
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_machine_event/use_ok.blz" <<'EOF'
import "../lib.blz"
fn me(d: *Door)
    d.open()?
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_machine_event/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_machine_event/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell machine_event

mkdir -p "$W/c_machine_lit"
cat > "$W/c_machine_lit/use_bad.blz" <<'EOF'
fn ml() -> i64
    mut d = Door { state: Door.Closed }
    return 0
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_machine_lit/use_ok.blz" <<'EOF'
import "../lib.blz"
fn ml() -> i64
    mut d = Door { state: Door.Closed }
    return 0
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_machine_lit/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_machine_lit/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell machine_lit

mkdir -p "$W/c_match_struct"
cat > "$W/c_match_struct/use_bad.blz" <<'EOF'
fn ms(f: Foo) -> i64
    match f
        case Foo { a: 0 } => return 0
        case _ => return 1
    end
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_match_struct/use_ok.blz" <<'EOF'
import "../lib.blz"
fn ms(f: Foo) -> i64
    match f
        case Foo { a: 0 } => return 0
        case _ => return 1
    end
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_match_struct/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_match_struct/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell match_struct

mkdir -p "$W/c_match_variant"
cat > "$W/c_match_variant/use_bad.blz" <<'EOF'
fn mv(s: Shape) -> i64
    match s
        case Shape.Circle(r) => return r
        case _ => return 0
    end
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_match_variant/use_ok.blz" <<'EOF'
import "../lib.blz"
fn mv(s: Shape) -> i64
    match s
        case Shape.Circle(r) => return r
        case _ => return 0
    end
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_match_variant/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_match_variant/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell match_variant

mkdir -p "$W/c_ns_call"
cat > "$W/c_ns_call/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const f = Foo.make(1)
end
EOF
cat > "$W/c_ns_call/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const f = Foo.make(1)
end
EOF
cat > "$W/c_ns_call/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_ns_call/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell ns_call

mkdir -p "$W/c_numeric_ufcs"
cat > "$W/c_numeric_ufcs/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const x: f64 = 4.0
    println(x.sqrt())
end
EOF
cat > "$W/c_numeric_ufcs/use_ok.blz" <<'EOF'
import "std/math.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const x: f64 = 4.0
    println(x.sqrt())
end
EOF
cat > "$W/c_numeric_ufcs/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_numeric_ufcs/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell numeric_ufcs

mkdir -p "$W/c_param_type"
cat > "$W/c_param_type/use_bad.blz" <<'EOF'
fn pt(f: *Foo) -> i64
    return 0
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_param_type/use_ok.blz" <<'EOF'
import "../lib.blz"
fn pt(f: *Foo) -> i64
    return 0
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_param_type/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_param_type/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell param_type

mkdir -p "$W/c_pipe_ns"
cat > "$W/c_pipe_ns/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const f = 3 |> Foo.make()
end
EOF
cat > "$W/c_pipe_ns/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const f = 3 |> Foo.make()
end
EOF
cat > "$W/c_pipe_ns/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_pipe_ns/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell pipe_ns

mkdir -p "$W/c_pipeline"
cat > "$W/c_pipeline/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r: i64 = 3 |> helper()
end
EOF
cat > "$W/c_pipeline/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const r: i64 = 3 |> helper()
end
EOF
cat > "$W/c_pipeline/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_pipeline/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell pipeline

mkdir -p "$W/c_result_arg"
cat > "$W/c_result_arg/use_bad.blz" <<'EOF'
enum Failure
    Any
end

pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut r: Result<Foo> = Error<Foo>(Failure.Any, "x")
    println(r.ok)
end
EOF
cat > "$W/c_result_arg/use_ok.blz" <<'EOF'
import "../lib.blz"
enum Failure
    Any
end

pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut r: Result<Foo> = Error<Foo>(Failure.Any, "x")
    println(r.ok)
end
EOF
cat > "$W/c_result_arg/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_result_arg/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell result_arg

mkdir -p "$W/c_ret_type"
cat > "$W/c_ret_type/use_bad.blz" <<'EOF'
fn rt() -> *Foo
    return null
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_ret_type/use_ok.blz" <<'EOF'
import "../lib.blz"
fn rt() -> *Foo
    return null
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_ret_type/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_ret_type/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell ret_type

mkdir -p "$W/c_spawn"
cat > "$W/c_spawn/use_bad.blz" <<'EOF'
fn sp(a: *Arena) performs sync
    spawn(a) work(1)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_spawn/use_ok.blz" <<'EOF'
import "../lib.blz"
fn sp(a: *Arena) performs sync
    spawn(a) work(1)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_spawn/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_spawn/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell spawn

mkdir -p "$W/c_struct_lit"
cat > "$W/c_struct_lit/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const f = Foo { a: 1 }
end
EOF
cat > "$W/c_struct_lit/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const f = Foo { a: 1 }
end
EOF
cat > "$W/c_struct_lit/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_struct_lit/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell struct_lit

mkdir -p "$W/c_test_block"
cat > "$W/c_test_block/use_bad.blz" <<'EOF'
import "../lib.blz"
pub fn run_use()
    println(helper(1))
end
EOF
cat > "$W/c_test_block/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use()
end
test "t"
    assertEq(helper(0), 1)?
end
EOF
cat > "$W/c_test_block/main_bad.blz" <<'EOF'
import "use_bad.blz"
test "t"
    assertEq(helper(0), 1)?
    run_use()
end
EOF
cat > "$W/c_test_block/main_ok.blz" <<'EOF'
import "use_ok.blz"
test "t2"
    run_use()
end
EOF
cell test_block

mkdir -p "$W/c_type_arg_call"
cat > "$W/c_type_arg_call/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut v: Vec<i64> = Vec.new(&arena, 2)
    const k = Vec_new<Foo>(&arena, 2)
end
EOF
cat > "$W/c_type_arg_call/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut v: Vec<i64> = Vec.new(&arena, 2)
    const k = Vec_new<Foo>(&arena, 2)
end
EOF
cat > "$W/c_type_arg_call/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_type_arg_call/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell type_arg_call

mkdir -p "$W/c_ufcs"
cat > "$W/c_ufcs/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut f: *Foo = null
    if f != null println(f.twice()) end
end
EOF
cat > "$W/c_ufcs/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut f: *Foo = null
    if f != null println(f.twice()) end
end
EOF
cat > "$W/c_ufcs/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_ufcs/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell ufcs

mkdir -p "$W/c_union_payload"
cat > "$W/c_union_payload/use_bad.blz" <<'EOF'
union Wrap
    W(*Foo)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_union_payload/use_ok.blz" <<'EOF'
import "../lib.blz"
union Wrap
    W(*Foo)
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_union_payload/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_union_payload/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell union_payload

mkdir -p "$W/c_variant_ctor"
cat > "$W/c_variant_ctor/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const s = Shape.Circle(5)
end
EOF
cat > "$W/c_variant_ctor/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const s = Shape.Circle(5)
end
EOF
cat > "$W/c_variant_ctor/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_variant_ctor/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell variant_ctor

mkdir -p "$W/c_variant_tag"
cat > "$W/c_variant_tag/use_bad.blz" <<'EOF'
fn tg(s: Shape) -> bool
    return s.tag == Shape.Circle
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_variant_tag/use_ok.blz" <<'EOF'
import "../lib.blz"
fn tg(s: Shape) -> bool
    return s.tag == Shape.Circle
end
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
end
EOF
cat > "$W/c_variant_tag/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_variant_tag/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell variant_tag

mkdir -p "$W/c_variant_unit"
cat > "$W/c_variant_unit/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const v = Verdict.Pass
end
EOF
cat > "$W/c_variant_unit/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    const v = Verdict.Pass
end
EOF
cat > "$W/c_variant_unit/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_variant_unit/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell variant_unit

mkdir -p "$W/c_vec_arg"
cat > "$W/c_vec_arg/use_bad.blz" <<'EOF'
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut v: Vec<Foo> = Vec.new(&arena, 2)
end
EOF
cat > "$W/c_vec_arg/use_ok.blz" <<'EOF'
import "../lib.blz"
pub fn run_use() performs sync
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut v: Vec<Foo> = Vec.new(&arena, 2)
end
EOF
cat > "$W/c_vec_arg/main_bad.blz" <<'EOF'
import "../lib.blz"
import "use_bad.blz"
fn main() performs sync
    println(helper(0))
    run_use()
end
EOF
cat > "$W/c_vec_arg/main_ok.blz" <<'EOF'
import "use_ok.blz"
fn main() performs sync
    run_use()
end
EOF
cell vec_arg

[ -z "$miss" ] || { echo "FAIL: a name from a sibling-imported file was NOT reported at:$miss"; exit 1; }
[ -z "$noise" ] || { echo "FAIL: a file importing what it names was rejected (or its import not marked used) at:$noise"; exit 1; }
echo "PASS api_test_import_scope_grid.sh ($n positions)"
