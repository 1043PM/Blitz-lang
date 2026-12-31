# Blitz on one card

This card is the language an author needs for everyday code. It is one program that every
`blz check` compiles and runs, then the prelude facts it does not show, each held by a test in
`test/`, so a change to the compiler that breaks one of them fails the check. Read CLAUDE.md for the
reasons behind each form.

```blitz
// Blocks close with `end`. No braces, no `;`, no `let`. Fields are always `.`.
@derive(Show)
struct Point
    x: i64
    y: i64 = 0                       // field default
end

union Shape
    Circle(i64)                      // ONE payload type per variant —
    Rect(Point)                      // several values go in a struct
    Empty
end

machine Door
    state Open
    state Closed
    state Off terminal               // every state must reach a terminal one
    on close: Open -> Closed
    on shutdown: Open | Closed -> Off
end

protocol Measured                    // methods written against Self, the implementer
    fn size(self: *Self) -> i64
end

implement Measured for Point         // exactly its methods, Self read as Point: checked
    fn size(self: *Point) -> i64
        return self.x + self.y
    end
end

generic struct Pair<T>
    a: T
    b: T
end

generic fn Pair_sum<T>(p: *Pair<T>) -> T
    return p.a + p.b
end

fn area(s: Shape) -> i64
    match s
        case Shape.Circle(r) => return 3 * r * r
        case Shape.Rect(p) => return p.x * p.y   // one name, then its fields
        case Shape.Empty => return 0
    end
end

fn apply(x: i64, f: fn(i64) -> i64) -> i64   // a closure is only ever an argument
    return f(x)
end

enum SumError
    Empty
end

fn parse_sum(a: *Arena, csv: string) -> Result<i64>
    // an Error is a kind, the member of an enum, and a text; a failure at hand is handed on: Error(e)
    if csv.length == 0 return Error(SumError.Empty, "no numbers") end
    const parts: Vec<string> = csv.split(a, ",")
    mut total: i64 = 0
    for i in 0 .. parts.length       // end-exclusive range
        total = total + parts[i].trim(a).toInt()?   // ? propagates an Error
    end
    return Ok(total)
end

fn label(a: *Arena, n: i64) -> string   // an f-string allocates: its function needs an arena
    if not (n > 0)                       // negation is `not`, never `!`
        return "none"
    end
    return f"{n} items"
end

fn main()
    // `ambient` is main's arena (made before main, destroyed after); an arena
    // you reset is an owner: `mut a = Arena.new(N)` + `defer a.destroy()`.
    println(area(Shape.Circle(2)))
    println(area(Shape.Rect(Point { x: 2, y: 3 })))
    println(apply(4, fn(n) return n * n end))   // never `|n| n * n`; a function is passed by its name: `apply(4, square)`
    println(area(Shape.Empty))    // a no-payload variant is a bare value
    println(parse_sum(ambient, "1, 2, 3") ?? -1)
    println(parse_sum(ambient, "1, x") ?? -1)
    println(label(ambient, 3))

    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(5)
    v[0] = v[0] + 1                  // v[i] is checked: out of range stops the program
    println(v.at(9) ?? 0)            // at() turns out-of-range into a Result
    const pr = Pair<i64> { a: 2, b: 3 }
    println(pr.sum())                // Pair_sum<T> called on the receiver

    mut counts: HashMap<string, i64> = HashMap.new(ambient, 8)
    counts.insert("a", 1)?           // add (keeps this key, not a copy)
    counts.set("a", 2)?              // update an existing key
    const n: Result<i64> = counts.get("a")
    match n
        case Ok(c) =>   // a body on its own lines keeps the `=>`, and has no `end` of its own
            println(c)
        case Error(msg) => println(msg)
    end

    loop                             // read stdin to its end, one line per call
        match Stdin.readLine(ambient, 1024)  // the whole line, whatever its length
            case Ok(line) => println(line.trim(ambient))
            case Error(StreamEnd.Reached) => break   // an Error has a kind: this one is the end
            case Error(e) =>                         // any other: e is its text
                eprintln(e)
                break
        end
    end

    const p = Point { x: 1 }
    println(f"{p}")                  // @derive(Show) renders Point { x: 1, y: 0 }
    println(p.size())                // a protocol method: static dispatch, Point_size(&p)
    println("ab".eq("ab"))           // strings compare with .eq, not ==
    println("hi"[0] == "h"[0])       // s[i] is a u8 byte; there is no 'h' literal

    const big: i64 = 3000000000
    const r: Result<i64> = checked(big * big * big)   // overflow as a value
    println(r.ok)
    mut u: u64 = 18446744073709551615
    u = wrapping(u + 1)             // modular on purpose (hashes, RNG)
    println(u)

    mut d = Door { state: Door.Open }   // a machine is a struct literal
    d.close()?                          // an event returns Result<void>: consume it
    const again: Result<void> = d.close()  // an event from the wrong state is Error
    println(again.ok)
    _ = d.close()                       // drop a Result on purpose: `_ =`, nothing else
    d.shutdown()?
    println(d.state == Door.Off)
end
```

Plain integer arithmetic outside `checked`/`wrapping` is exact or stops the program at that
line, and so is `v[i]` / `s[i]` outside `0 .. length`; a raw pointer subscript is written `raw(p[i])`. Tests are `test "name" ... end` blocks with `assertEq(a, b)?`, run by `blz test f.blz`; a test block's arena is `ambient` as `main`'s is, and a helper declared `-> string allocs` takes it with no argument. A file with `test` blocks has no
`main` (`E_TEST_MAIN`): put the code in a file of its own, which the program and the tests each import.
No imports here: error, io, string, vec, hashmap (and test) are the prelude; import the rest where used.

What the program above does not show, all in the prelude (`a` is an arena):

- `Stdin.readLine(a, n)` returns the line without its `\n` / `\r\n`; `Error(StreamEnd.Reached)` is the end of input.
  `File.read(a, path) -> Result<string>` reads a whole file, `Error` when it cannot be opened or
  read.
- `print(x)` writes with no newline, `println(x)` adds one, `eprint` / `eprintln` write to stderr;
  each takes ONE string, integer, float or bool. `exit(code)` ends the program with that status.
- `s.split(a, sep)` keeps empty fields: `k` separators give `k + 1` parts (`"a,,b"` gives 3, `""` gives 1).
  `s.trim(a)` strips spaces, tabs, `\r` and `\n` at both ends. `s.slice(a, start, end)` is
  end-exclusive. `String.join(a, parts, sep)` joins a `Vec<string>`.
- `s[i]` is a `u8` byte, and there are no character literals: compare with numbers (`s[i] == 10`
  is a newline, `s[i] == 32` a space) or ask `s.isDigit(i)` / `s.isAlpha(i)` (a letter, not
  `_`) / `s.isWhitespace(i)`. A `u8` becomes an `i64` by assignment: `const b: i64 = s[i]`.
- `s.toInt()` is `Error` for `""`, for any character that is not a digit (a space, a `+`) and for
  a value outside `i64`; a leading `-` is accepted.
- `==` `!=` compare numbers and bools, `<` `<=` `>` `>=` numbers; `and` `or` `not` are the logical
  operators.
- An arena grows as it fills: the `N` of `Arena.new(N)` is its first block, not a limit. An
  f-string allocates in `ambient` where there is one (`main`, a test, an `allocs` fn), else in the
  `*Arena` parameter.
- There is no `while <cond>` (`E_WHILE`): write `loop`, and leave it with `if not (cond) break end` as
  its first line. `for i in a .. b` counts.
- A container keeps the string it is given, not a copy of it: the key and the value of
  `m.insert(k, v)`, the value of `m.set(k, v)`, the element of `v.push(s)`. A string from an arena you
  reset is stored as a clone in the container's arena, `m.insert(k.clone(m.arena), 1)`; without it, the
  read after the reset is rejected (`L015`).
- `_ = e` drops a `Result`, or a value that holds one (`_ = v.map(save)`), and nothing else (`E_DISCARD_TYPE`): a call whose value is not needed is a
  bare statement, `bump(n)`, with no `_ =`.
- `old` is a word of contracts (`ensure result >= old(n)`), so it cannot name a variable, a field or
  a parameter (`E_RESERVED_WORD`): write `prev`.
- A `case` arm is one statement after `=>`, or an indented block on the lines below it.
- A std struct's fields are read (`v.length`), never set (`v.length = n`, `&v.length`,
  `Vec<i64> { … }`: `E_READONLY_FIELD`); a handle's (`File`, `Arena`) are neither. Call the
  function (`v.truncate(n)`, `Vec.new(a, cap)`).
- `?` in `main` stops the program with the error's message and exit status 1.

The prelude's other calls (`s` a string, `v` a `Vec<T>`, `m` a `HashMap<K, V>`; a call
that makes a new `string` or `Vec` takes an arena first; `sb.build()` uses the builder's):

```text
s.length  s.at(i) -> Result<u8>  s.eq(t)  s.cmp(t) -> i64  s.contains(t)  s.startsWith(t)
s.endsWith(t)  s.indexOf(t) -> i64 (-1 if absent)  s.lastIndexOf(t)  s.count(t)
s.toFloat() -> Result<f64>  s.isAlphaNumeric(i)  s.trimLeft(a)  s.trimRight(a)  s.toLower(a)
s.trimView()  s.trimLeftView()  s.trimRightView() (no copy: the bytes of s)
s.toUpper(a)  s.replace(a, from, to)  s.repeat(a, n)  s.padLeft(a, width, pad)
s.padRight(a, width, pad)  s.reverse(a)  s.clone(a)  String.concat(a, s, t)
String.fromInt(a, n)  String.fromFloat(a, x)  String.fromChar(a, byte)
StringBuilder.new(a, cap): sb.append(s)  sb.appendChar(byte)  sb.build() -> string  sb.clear()
sb.length  sb.truncate(n)
Vec.new(a, cap)  Vec.filled(a, n, x)  v.length  v.push(x)  v.pop() -> Result<T>
v.last() -> Result<T>  v.clear()  v.truncate(n)  v.swap(i, j)  v.removeAt(i) -> T
v.insertAt(i, x)  v.reverse()  v.extend(&w)
HashMap.new(a, cap)  m.insert(k, v) (add or replace)  m.set(k, v) (Error if k is absent)
m.get(k) -> Result<V>  m.has(k)  m.remove(k) -> Result<void> (Error if absent)
m.keys(a) -> Vec<K>  m.values(a) -> Vec<V>
File.exists(a, path) -> Result<bool>  File.isFile(a, path)  File.isDir(a, path)
File.size(a, path) -> Result<i64>
```

With `import "std/process.blz"`, another program, by its absolute path (no shell reads the arguments):

```text
allow proc exec("/usr/bin/git") (in the file)   mut c: Command = Command.new(a, "/usr/bin/git")
c.arg("log") (once per argument)  c.dir(path)  c.stdinText(text)  c.timeout(ms)
c.run(a) -> Result<ProcessOutput>: out.stdout  out.stderr  out.exit (a union)
ProcessExit.Exited(status)  ProcessExit.Signalled(signal)  ProcessExit.TimedOut  out.exit.succeeded()
c.stdoutPipe()  c.start(a) -> Result<Process> (it goes on running): p.readLine(a)  p.kill()  p.wait() (owed once)
```

With `import "std/iter.blz"`, a closure (its types come from the call, so it writes names only):

```text
v.sort(fn(x, y) return x.age - y.age end) (negative puts x first; x.name.cmp(y.name) for strings)
v.map(fn(x) return x.name end) -> Vec  v.map(twice), never fn(x) return twice(x) end  v.filter(fn(x) return x.age > 17 end) -> Vec<T>
v.fold(0, fn(sum, x) return sum + x.age end)  v.find(fn(x) return x.age > 90 end) -> Result<i64> (index)
v.iter().filter(f).map(g).collect() -> Vec, in one loop (needs no import); or end it in .sum() .count() .any(f) .all(f) .fold(init, f)
```
