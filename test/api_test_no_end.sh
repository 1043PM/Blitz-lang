#!/usr/bin/env bash
# A program with no meaning is refused at once, and by the reason: a type that holds itself by value has no size, a generic
# whose members or calls name a larger instance of it at each step has no end of instances, and so has a function that calls
# itself with a closure around its own. What walks types and instances, the lifetime model first, would never be done with
# one. So each is asked under a cap of time and memory, and must end with its code and its words.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_no_end.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -c 1500 <<< "$2"; exit 1; }
# compile <name>: under 5 s of CPU and 1 GB; its output in OUT, its status in RC.
compile() { OUT="$(ulimit -t 5 -v 1000000; "$BLITZC" run "$1.blz" "$1.c" 2>&1)"; RC=$?; }
# refused <name> <text>: the program on stdin ends with exit 1 and says the text, with a line of the file.
refused() {
    cat > "$1.blz"
    compile "$1"
    [ "$RC" = 1 ] || fail "$1: exit $RC, not a refusal within the cap" "$OUT"
    grep -qF -- "$2" <<< "$OUT" || fail "$1: does not say: $2" "$OUT"
    grep -qE "^[A-Za-z]+ at $1\.blz:[0-9]+: E_" <<< "$OUT" || fail "$1: names no line of the program" "$OUT"
    N=$((N + 1))
}
accepted() { cat > "$1.blz"; compile "$1"; [ "$RC" = 0 ] || fail "$1: refused" "$OUT"; N=$((N + 1)); }
N=0

refused direct "E_VALUE_CYCLE: 'Node' holds itself by value: Node → Node. A value of it" <<'B'
struct Node
    v: i64
    next: Node
end
fn main()
    mut n: Node = Node { v: 1 }
    println(n.v)
end
B
refused pair "E_VALUE_CYCLE: 'A' holds itself by value: A → B → A. A value of it" <<'B'
struct A
    b: B
end
struct B
    a: A
    v: i64
end
fn f(x: *A) -> i64
    return x.b.v
end
fn main()
    mut n: *A = A.alloc(ambient)
    println(f(n))
end
B
refused union "E_VALUE_CYCLE: 'U' holds itself by value: U → S → U. A value of it" <<'B'
union U
    None
    X(S)
end
struct S
    v: i64
    u: U
end
fn main()
    mut s: S = S { v: 1, u: U.None }
    println(s.v)
end
B
refused union_itself "E_VALUE_CYCLE: 'E' holds itself by value: E → E. A value of it" <<'B'
union E
    Num(i64)
    Neg(E)
end
fn main()
    const e: E = E.Num(1)
    match e
        case E.Num(n) => println(n)
        case E.Neg(a) => println(0)
    end
end
B
refused generic "E_VALUE_CYCLE: 'Node' holds itself by value: Node → Box<Node> → Node. A value of it" <<'B'
generic struct Box<T>
    v: T
end
struct Node
    v: i64
    next: Box<Node>
end
fn main()
    mut n: *Node = Node.alloc(ambient)
    println(n.v)
end
B
refused result "E_VALUE_CYCLE: 'Node' holds itself by value: Node → Result<Node> → Node. A value of it" <<'B'
struct Node
    name: string
    next: Result<Node>
end
fn f(n: *Node) -> string
    return n.name
end
fn main()
    mut a = Arena.new(64)
    mut n: Node = Node { name: "x".concat(&a, "y"), next: Error(LookupError.NoMatch, "none") }
    println(f(&n))
    a.destroy()
end
B
refused cleanup "E_VALUE_CYCLE: 'Node' holds itself by value: Node → Node. A value of it" <<'B'
@derive(Destroy)
struct Node
    v: i64
    next: Node
end
fn Node_destroy(self: *Node)
    println(self.v)
end
fn main()
    mut a = Arena.new(64)
    mut n: *Node = Node.allocTracked(&a)
    a.destroy()
end
B
refused beside_a_stale_read "E_VALUE_CYCLE: 'Node' holds itself by value: Node → Node. A value of it" <<'B'
struct Node
    v: string
    next: Node
end
fn main()
    mut a = Arena.new(64)
    const s: string = "x".concat(&a, "y")
    a.destroy()
    println(s)
end
B
refused growing "E_TYPE_NEST: the types that 'Tree<T>' names in its members have no end" <<'B'
generic struct Tree<T>
    v: T
    left: *Tree<Tree<T>>
end
fn main()
    mut n: Tree<i64> = Tree<i64> { v: 1 }
    println(n.v)
end
B
refused growing_pointer 'of generic fn `grow<T>`: instantiating `grow<' <<'B'
generic fn grow<T>(x: T, n: i64) -> i64
    if n == 0 return 0 end
    mut y: T = x
    return grow<*T>(&y, n - 1)
end
fn main()
    println(grow<i64>(1, 3))
end
B
refused own_closure "E_CLOSURE_RECURSION: 'down' is called here with a closure that calls a closure parameter" <<'B'
generic fn down<T>(x: T, n: i64, f: fn(T) -> T) -> T
    if n == 0
        return x
    end
    return down<T>(f(x), n - 1, fn(y: T) -> T return f(f(y)) end)
end

fn main()
    println(down<i64>(1, 4, fn(n: i64) -> i64 return n * 3 end))
end
B
refused own_closure_text "E_CLOSURE_RECURSION: 'down' is called here" <<'B'
fn down(a: *Arena, n: i64, f: fn(string) -> string) -> string
    if n == 0 return f("x") end
    return down(a, n - 1, fn(y: string) -> string return f(y).concat(a, "1") end)
end
fn main()
    println(down(ambient, 4, fn(n: string) -> string return n end))
end
B
refused own_closure_method "E_CLOSURE_RECURSION: 'P_walk' is called here" <<'B'
struct P
    k: i64
end
fn P_walk(self: *P, n: i64, f: fn(i64) -> i64) -> i64
    if n == 0 return f(self.k) end
    return self.walk(n - 1, fn(y: i64) -> i64 return f(y) + 1 end)
end
fn main()
    mut p = P { k: 2 }
    println(p.walk(4, fn(n: i64) -> i64 return n * 3 end))
end
B
refused own_closure_two "E_CLOSURE_RECURSION: " <<'B'
fn even(n: i64, f: fn(i64) -> i64) -> i64
    if n == 0 return f(0) end
    return odd(n - 1, fn(y: i64) -> i64 return f(y) + 1 end)
end
fn odd(n: i64, f: fn(i64) -> i64) -> i64
    if n == 0 return f(1) end
    return even(n - 1, fn(y: i64) -> i64 return f(y) + 2 end)
end
fn main()
    println(even(4, fn(n: i64) -> i64 return n * 3 end))
end
B
refused own_closure_twice "E_CLOSURE_RECURSION: 'down' is called here" <<'B'
fn down(n: i64, f: fn(i64) -> i64) -> i64
    if n == 0 return f(0) end
    return down(n - 1, fn(y: i64) -> i64 return f(y) + 1 end) + down(n - 2, fn(y: i64) -> i64 return f(y) + 2 end)
end
fn main()
    println(down(4, fn(n: i64) -> i64 return n * 3 end))
end
B
refused own_closure_statement "E_CLOSURE_RECURSION: 'walk' is called here" <<'B'
fn walk(v: *Vec<i64>, n: i64, f: fn(i64)) 
    if n == 0 return end
    v.iter().for_each(f)
    walk(v, n - 1, fn(y: i64)
        f(y + 1)
    end)
end
fn main()
    mut v: Vec<i64> = Vec.new(ambient, 1)
    v.push(1)
    walk(&v, 3, println)
end
B
refused own_closure_by_name "E_CLOSURE_RECURSION: 'down' is called here" <<'B'
fn down(n: i64, f: fn(i64) -> i64) -> i64
    if n == 0 return f(0) end
    return down(n - 1, f)
end
fn main()
    println(down(4, fn(n: i64) -> i64 return n * 3 end))
end
B
refused own_closure_beside_a_stale_read "E_CLOSURE_RECURSION: 'down' is called here" <<'B'
fn down(n: i64, f: fn(i64) -> i64) -> i64
    if n == 0 return f(0) end
    return down(n - 1, fn(y: i64) -> i64 return f(y) + 1 end)
end
fn main()
    mut a = Arena.new(64)
    const s: string = "x".concat(&a, "y")
    a.destroy()
    println(s)
    println(down(4, fn(n: i64) -> i64 return n * 3 end))
end
B

# Their neighbours, which have an end.
accepted behind_a_container <<'B'
struct Node
    v: i64
    kids: Vec<Node>
end
fn main()
    mut n: Node = Node { v: 1, kids: Vec.new(ambient, 1) }
    println(n.kids.length)
end
B
accepted recursion_never_called <<'B'
fn down(n: i64, f: fn(i64) -> i64) -> i64
    if n == 0 return f(0) end
    return down(n - 1, fn(y: i64) -> i64 return f(y) + 1 end)
end
fn main()
    println(1)
end
B

echo "OK: $N programs, each answered within 5 s and 1 GB"
