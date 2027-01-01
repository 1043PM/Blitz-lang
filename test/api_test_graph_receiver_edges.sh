#!/usr/bin/env bash
# `graph query` edges are the callee the typechecker RESOLVED for each call, not
# the text at the call site — so every spelling of one call is one edge.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
# Runs from the repo root, so `std/...` imports resolve CWD-relative.
#
# WHY THIS FILE EXISTS
#   `callers` / `calls` matched a call by its lexeme, and a MethodCall's lexeme
#   is only the method (`bump`), so every receiver-form call — the spelling
#   CLAUDE.md teaches — was invisible to the blast-radius query: `b.bump()` was
#   not a caller of `B_bump`. `effects` read effect inference, which resolved a
#   receiver only when it was a bare identifier, so a function sending through a
#   field (`o.ch.send(1)`) answered `pure`, and a machine event — a callee
#   like any other — had no effect row at all (`unknown`). Each receiver SHAPE is asserted on its
#   own, because a resolver that handled a list of shapes would pass a test of
#   one: a pointer, a field, an element, a call result, a chain, a number, a
#   machine event, a container op, a string method, and a generic called three
#   ways.
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$1"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_graph_receiver_edges.XXXXXX")
trap 'rm -rf "$DIR"' EXIT

APP="$DIR/app.blz"
cat > "$APP" <<'EOF'
import "std/concurrency.blz"
import "std/math.blz"

struct B
    n: i64
end

struct Outer
    b: B
    bp: *B
    ch: Channel<i64>
end

machine Light
    state Red
    state Green
    state Off terminal
    on go: Red -> Green
    on shutdown: Red | Green -> Off
end

machine Loader
    state Idle
    state Loaded
    state Off terminal
    on load(arena: *Arena, path: string): Idle -> Loaded
        require File.isFile(arena, path) ?? false
    end
    on shutdown: Idle | Loaded -> Off
end

fn B_bump(b: *B) -> i64
    b.n = b.n + 1
    return b.n
end

fn B_self(b: *B) -> *B
    return b
end

fn twice_i64(n: i64) -> i64
    return n * 2
end

fn pick(o: *Outer) -> *B
    return o.bp
end

fn via_ptr(b: *B) -> i64
    return b.bump()
end

fn via_field(o: *Outer) -> i64
    return o.b.bump()
end

fn via_index(bs: *Vec<B>) -> i64
    return bs[0].bump()
end

fn via_call(o: *Outer) -> i64
    return pick(o).bump()
end

fn via_chain(b: *B) -> i64
    return b.self().bump()
end

fn via_prefix(b: *B) -> i64
    return B_bump(b)
end

fn via_number(n: i64) -> i64
    return n.twice()
end

fn via_event(t: *Light) -> Result<void>
    t.go()?
    return Ok()
end

fn via_string(a: *Arena, s: string) -> string
    return s.trim(a)
end

fn abs_dot(n: i64) -> i64
    return n.abs()
end

fn abs_deduced(n: i64) -> i64
    return abs(n)
end

fn abs_explicit(n: i64) -> i64
    return abs<i64>(n)
end

fn send_field(o: *Outer) -> Result<void>
    o.ch.send(1)?
    return Ok()
end

fn send_index(os: *Vec<Outer>) -> Result<void>
    os[0].ch.send(1)?
    return Ok()
end

fn via_load(arena: *Arena, l: *Loader) -> Result<void>
    l.load(arena, "README.md")?
    return Ok()
end

fn main() performs sync, fs
    mut arena = Arena.new(4096)
    defer arena.destroy()
    mut b = B { n: 0 }
    mut o = Outer { b: B { n: 0 }, bp: &b, ch: Channel.new(&arena, 4) }
    mut bs: Vec<B> = Vec.new(&arena, 2)
    bs.push(B { n: 1 })
    mut os: Vec<Outer> = Vec.new(&arena, 2)
    os.push(o)
    mut t = Light { state: Light.Red }
    println(via_ptr(&b) + via_field(&o) + via_index(&bs) + via_call(&o) + via_chain(&b) + via_prefix(&b))
    println(via_number(3) + abs_dot(-1) + abs_deduced(-2) + abs_explicit(-3))
    via_event(&t)?
    println(via_string(&arena, " x "))
    send_field(&o)?
    send_index(&os)?
end
EOF

fail() { echo "FAIL: $1"; exit 1; }

# ── 1. callers: every receiver shape is an edge to B_bump ──
CALLERS=$("$BLITZC" graph query "$APP" callers B_bump)
for f in via_ptr via_field via_index via_call via_chain via_prefix; do
    grep -q "\"$f\"" <<< "$CALLERS" || fail "callers B_bump misses $f: $CALLERS"
done

# ── 2. the other receiver kinds: a number, a machine event, a string method ──
grep -q '"via_number"' <<< "$("$BLITZC" graph query "$APP" callers twice_i64)" \
    || fail "n.twice() is not a caller of twice_i64"
grep -q '"via_event"' <<< "$("$BLITZC" graph query "$APP" callers Light_go)" \
    || fail "t.go() is not a caller of Light_go"
grep -q '"via_string"' <<< "$("$BLITZC" graph query "$APP" callers String_trim)" \
    || fail "s.trim(a) is not a caller of String_trim"

# ── 3. a generic is one callee however it is called: its template ──
ABS=$("$BLITZC" graph query "$APP" callers abs)
for f in abs_dot abs_deduced abs_explicit; do
    grep -q "\"$f\"" <<< "$ABS" || fail "callers abs misses $f: $ABS"
done

# ── 4. calls: the outbound edge reads the same record ──
grep -q '"B_bump"' <<< "$("$BLITZC" graph query "$APP" calls via_field)" \
    || fail "calls via_field misses B_bump"
grep -q '"twice_i64"' <<< "$("$BLITZC" graph query "$APP" calls via_number)" \
    || fail "calls via_number misses twice_i64"

# ── 5. effects: inference follows a field and an element receiver ──
for f in send_field send_index; do
    EFF=$("$BLITZC" graph query "$APP" effects "$f")
    grep -q '"effects":"sync"' <<< "$EFF" || fail "effects $f is not sync: $EFF"
done

# ── 6. a machine event has an effect row, read off its declaration ──
grep -q '"effects":"pure"' <<< "$("$BLITZC" graph query "$APP" effects Light_go)" \
    || fail "effects Light_go is not pure"
grep -q '"effects":"fs"' <<< "$("$BLITZC" graph query "$APP" effects Loader_load)" \
    || fail "effects Loader_load does not carry its require's fs"
grep -q '"effects":"fs"' <<< "$("$BLITZC" graph query "$APP" effects via_load)" \
    || fail "effects via_load does not reach the event's fs"

# ── 7. blz doc's reverse-edge index is the same edge ──
DOC=$("$BLITZC" doc "$APP")
grep -q 'Used by.*via_field' <<< "$DOC" || fail "blz doc: B_bump's 'Used by' misses via_field"

echo "PASS: graph query edges follow the resolved callee in every receiver shape"
