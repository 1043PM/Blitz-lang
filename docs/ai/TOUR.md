<!-- EVIDENCE(readme-tour-more): the tour goes through more of the language than the README does -->
<!-- EVIDENCE(readme-doc-tour): this page is the language and its tooling, each part by an example -->
# A tour of Blitz

Every `blitz` snippet below is compiled by `blz check`, and every `console` block is run
and its output compared.<!-- CLAIM(tour-compiled) -->

### Errors as values

```blitz
fn safe_div(a: i64, b: i64) -> Result<i64>
    if b == 0 return Error(NumberError.DivisionByZero, "division by zero") end
    return Ok(a / b)
end

fn average(total: i64, count: i64) -> Result<i64>
    const q = safe_div(total, count)?     // `?` propagates the Error untouched
    return Ok(q)
end

fn main()
    const n: i64 = safe_div(10, 0) ?? -1  // `??` substitutes a default
    println(f"10 / 0 with ?? -1 → {n}")

    const avg = average(100, 0)
    match avg
        case Ok(v)      => println(f"average = {v}")
        case Error(msg) => println(f"propagated: {msg}")
    end
end
```

### Tagged unions and pattern matching

Literals, inclusive ranges (`..=`), or-patterns (`|`) and guards (`if`) compose; a struct
pattern takes literals and bindings, with a guard.<!-- CLAIM(tour-patterns) -->

```blitz
union Status
    Ready
    Pending(i64)
    Failed(string)
end

fn describe(s: Status) -> string
    match s
        case Status.Ready                    => return "ready"
        case Status.Pending(id) if id > 100  => return "pending, critical"
        case Status.Pending(id)              => return "pending"
        case Status.Failed(msg)              => return msg
    end
end

fn classify(code: i64) -> string
    match code
        case 200 ..= 299       => return "success"
        case 301 | 302 | 307   => return "redirect"
        case _                 => return "other"
    end
end
```

### Verified state machines

A machine is checked for reachability at compile time: every state must have a
path to a terminal state, or `blz verify` rejects the program.<!-- CLAIM(tour-machine) -->

```blitz
machine Door
    state Closed
    state Open
    state Off terminal
    on open:     Closed -> Open
    on close:    Open -> Closed
    on shutdown: Closed | Open -> Off
end

machine Lock
    state Unlocked
    state Locked
    state Off terminal
    on lock:     Unlocked -> Locked
    on unlock:   Locked -> Unlocked
    on shutdown: Unlocked | Locked -> Off
end

// A cross-machine invariant, verified by lazy BFS over the product automaton.
// `when` guards prune the transitions that would break it.
compose DoorSystem(door: Door, lock: Lock)
    invariant not (door.Open and lock.Locked)
    on open: door.Closed -> door.Open when lock.Unlocked
    on lock: lock.Unlocked -> lock.Locked when door.Closed
end

fn main()
    mut d = Door { state: Door.Closed }
    d.open()?          // an event fired from a state its arm does not list returns an Error
    d.close()?
    d.shutdown()?
end
```

Remove a guarded `on` line and the verifier reports `V004` with the shortest trace
that reaches the violation, rather than a passing build and a runtime surprise.<!-- CLAIM(tour-compose-trace) -->

### Arenas, generics, and cleanup

```blitz
fn tally(arena: *Arena) -> Result<i64>
    mut counts: HashMap<string, i64> = HashMap.new(arena, 8)
    counts.insert("hits", 41)?

    mut names: Vec<string> = Vec.new(arena, 4)
    names.push("ada")

    return Ok(counts.get("hits")? + names.length)
end

fn main()
    // `ambient` is main's arena: made before main runs, freed after it in one
    // step. An arena you create is an owner the compiler holds to one destroy.
    const total = tally(ambient)
    match total
        case Ok(n)      => println(f"total = {n}")
        case Error(msg) => println(msg)
    end
end
```

### Unit tests

Tests are a language construct.<!-- CLAIM(tour-tests) --> The compiler emits the harness; assertions are
`Result<void>`, so a failed assertion returns its `Error` and the other tests still run.<!-- CLAIM(tour-test-fail) -->

```blitz
fn square(n: i64) -> i64
    return n * n
end

struct SqCase
    input: i64
    want: i64
end

test "square is exact" cases [
    SqCase { input: 0, want: 0 },
    SqCase { input: 5, want: 25 },
]
    assertEq(square(case.input), case.want)?
end
```

More: a runnable program for every canonical idiom — each with its task, its
pinned output and its certificate — in
[`rosetta/`](../../rosetta/README.md).<!-- CLAIM(tour-rosetta) --> The language reference is
[`docs/ai/SYNTAX.md`](SYNTAX.md).<!-- NONE -->

---

## Tooling built for reviewers and agents

Because contracts, effects, and machines are compiler-visible, the toolchain can
answer questions about a codebase directly — rather than making a reader (or an
agent burning context) reconstruct the answer from the source.<!-- OPINION -->

`blz doc` projects the verification certificate into Markdown.<!-- CLAIM(tour-doc) --> It is made
from the source on each run:<!-- CLAIM(tour-doc-regen) -->

```console
$ blz doc rosetta/011_contracts/main.blz 2>/dev/null | sed -n '/^## fn factorial/,/^\*\*Used by/p'
## fn factorial
**Intent.** n! for n >= 0.
**Rationale (UNVERIFIED).** The ensure depends on the recursion, which the prover does not follow, so it stays a runtime check. The multiply is checked because 21! does not fit in an i64: the overflow is handed on under a text of this function's own, never a wrong number — a failure it can meet with a correct argument, unlike a negative n. @require @ensure
**Effects.** pure — no effect in it or in anything it calls.
**Errors.** NumberError.DivisionByZero | NumberError.OutOfRange.

**Behavior.**
- `require n >= 0` — caller-enforced (2 of 2 call sites proven)
- `ensure result > 0` — runtime-checked

**Witnesses** *(contract-boundary, generated — not executed by `blitz doc`)*:
- `n = 0` is the tightest pass of `n >= 0` · `n = -1` violates it → the call stops at its site
**Used by.** show_factorial
```

`blz graph query` answers one question about one declaration, in tokens rather
than files — "is this guarantee proven or runtime-checked?", "who calls this, in
this file and the files it imports?":<!-- CLAIM(tour-graph-query) -->

```console
$ blz graph query rosetta/011_contracts/main.blz contracts factorial | sed 's/"version":"[^"]*",//'
{"tool":"blitz","contracts":[{"clause":"require","predicate":"n >= 0","status":"caller_enforced","line":38},{"clause":"ensure","predicate":"result > 0","status":"runtime","line":39}]}
```

Also available: `blz graph dump` / `patch` (transactional, content-addressed
whole-declaration edits, verified through the full pipeline before any byte
lands),<!-- CLAIM(tour-patch) --> `blz testgen` (boundary tests from contracts, path coverage from
machines, variant tests from unions),<!-- CLAIM(tour-testgen) --> `blz cert` (the certificate as one JSON
document)<!-- CLAIM(tour-cert) --> and `blz mutate` (one mutant per site, to show whether the tests and
contracts can fail).<!-- CLAIM(tour-mutate) -->
