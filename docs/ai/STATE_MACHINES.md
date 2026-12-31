<!-- EVIDENCE(readme-doc-machines): this page is the syntax of a machine and what the verifier checks -->
# Blitz — State Machine Reference

> For AI agents.<!-- NONE --> A machine is a declaration of the language, and a build verifies its state graph.<!-- CLAIM(machines-verified-at-build) --> An arm that names an undeclared state is refused where it is written (`E_UNKNOWN_MEMBER`).<!-- CLAIM(machines-undeclared-arm) -->

---

## Declaration

```blitz
machine Order
    state Pending
    state Processing
    state Shipped
    state Delivered terminal    // ← marks valid exit state
    state Cancelled terminal

    on process:  Pending    -> Processing
    on ship:     Processing -> Shipped
    on deliver:  Shipped    -> Delivered
    on cancel:   Pending    -> Cancelled
end
```

### Rules
- Give every machine at least one `terminal` state.<!-- INTENT --> V003 refuses a reachable state from which no path leads to a `terminal` one.<!-- CLAIM(machines-needs-terminal) -->
- A state is `state <Name>`, with `terminal` after the name on the same line: `state Done terminal`.<!-- CLAIM(machines-terminal-suffix) --> The prefix forms `terminal state Done` and `final state Done` are `E_TERMINAL_PREFIX`.<!-- CLAIM(machines-terminal-prefix) --> `state A, B` is `E_STATE_LIST`.<!-- CLAIM(machines-state-list) -->
- A machine literal names the state it starts in, or spreads another value: `Order { state: Order.Pending }`, `alloc Order { … }` or `Order { ...m }`.<!-- CLAIM(machines-literal) --> A struct field left out of a literal is `E_MACHINE_STATE`, and `mut x: Order` read before it is assigned is `L006`.<!-- CLAIM(machines-zero-state) --> A machine literal has no default state: `Order {}` and `alloc Order {}` are `E_MACHINE_STATE`, which names the first declared state.<!-- CLAIM(machines-no-default-state) --> A literal or a read that names a field other than `state` is rejected (T051 / T049).<!-- CLAIM(machines-one-field) -->
- A transition is `on <event>: <From> -> <To>`.<!-- CLAIM(machines-on-line) --> `event x:` and `transition x:` are `E_MACHINE_EVENT`.<!-- CLAIM(machines-event-keyword) --> A machine-body line that opens with another word is `E_MACHINE_MEMBER`.<!-- CLAIM(machines-member-line) --> For a line whose one fault is that form, the messages for `E_TERMINAL_PREFIX`, `E_STATE_LIST` and `E_MACHINE_EVENT` rewrite your line in the Blitz form.<!-- CLAIM(machines-rewrite) -->
- Several source states are one union, `on <event>: A | B | C -> <to>` (below).<!-- CLAIM(machines-multi-source) -->
- A machine's name begins with an uppercase letter (`E_TYPE_NAME`).<!-- CLAIM(machines-uppercase-name) --> Write it in PascalCase.<!-- INTENT -->
- In an arm's `require` and `ensure`, `self` is a pointer to the machine, as in any method.<!-- CLAIM(machines-self) --> `ensure self.state == Door.Shut` reads the state the event left, and `old(self.state)` the one it fired from.<!-- CLAIM(machines-self-ensure) -->

### Multi-origin transitions

`on shutdown: Red | Green | Yellow -> Off` is one event that fires from each listed state: `TrafficLight_shutdown(&t)`.<!-- CLAIM(machines-union-fires) --> It is one C function whose state guard is the OR of the sources.<!-- CLAIM(machines-union-guard) --> Use it to give every non-terminal state a path to a terminal one, so that V003 passes.<!-- INTENT --> A multi-source arm carries no parameters and no contracts (`E_MULTI_SOURCE`).<!-- CLAIM(machines-multi-pure) --> A second arm for the same event is `E_DUP_EVENT`.<!-- CLAIM(machines-dup-event) --> Where both arms go to the same state, the message spells the merged arm.<!-- CLAIM(machines-dup-event-merged) --> There is no wildcard: `_` or `any` is `E_UNKNOWN_MEMBER`, unless the machine declares a state of that name.<!-- CLAIM(machines-no-wildcard) --> List the source states.<!-- INTENT -->

---

## Compiled Output

A `machine Foo` compiles to:<!-- NONE -->
- A C struct `Foo` whose one field is `state`.<!-- CLAIM(machines-c-struct) -->
- A constant for each state, `Foo_StateA`, `Foo_StateB`, …<!-- CLAIM(machines-c-constants) -->
- A function for each event, `Foo_event(self: *Foo[, params]) -> Result<void>`, that sets the state.<!-- CLAIM(machines-event-function) --> Fired from a state its arm does not list, it returns an Error and moves nothing.<!-- CLAIM(machines-event-refused) --> A call to it is checked like any call (`E_ARITY`, `E_ARG_TYPE`, `E_UNUSED_RESULT`).<!-- CLAIM(machines-event-checked) -->

---

## Usage in Blitz Code

```blitz
machine Connection
    state Disconnected
    state Connecting
    state Connected
    state Error
    state Closed terminal

    on connect:  Disconnected -> Connecting
    on success:  Connecting   -> Connected
    on fail:     Connecting   -> Error
    on shutdown: Disconnected | Connecting | Connected | Error -> Closed
end

fn main()
    mut conn: Connection = Connection { state: Connection.Disconnected }

    // Fire transitions. An event returns Result<void>: from a state its arm
    // does not list it moves nothing and returns an Error, so it is consumed.
    conn.connect()?
    conn.success()?

    // Read the current state: it prints the state's name, not its number.
    println(conn.state)   // "Connected"
end
```

An event takes its machine by address and moves its state, so the machine it fires on must be writable.<!-- CLAIM(machines-event-writes) --> Firing one on a `const` binding, on a field of a const struct or on a member of a const composition is **`E_ASSIGN_CONST`**.<!-- CLAIM(machines-const-event) --> Declare the machine `mut`, or fire it through a pointer ([SYNTAX.md](SYNTAX.md) "Firing a machine event is a write").<!-- INTENT -->

### Reading the state

A state is a member of the machine's type, written `<Machine>.<State>`; in the emitted C it is the constant `<Machine>_<State>`.<!-- CLAIM(machines-state-member) --> Compare it directly, in an `if`/`elif` chain:<!-- NONE -->

```blitz
fn describe(conn: *Connection) -> string
    if conn.state == Connection.Disconnected
        return "offline"
    elif conn.state == Connection.Connected
        return "connected"
    elif conn.state == Connection.Error
        return "error"
    else
        return "other"
    end
end
```

A state is a value of its machine's state type, and a binding keeps it: `const s = conn.state` prints and interpolates the state's name.<!-- CLAIM(machines-state-type) --> `match s` is covered by the machine's states, as `match conn.state` is.<!-- CLAIM(machines-match-binding) --> The value is still the integer it is where an `i64` binding, parameter or return takes it, and under `{s:x}`.<!-- CLAIM(machines-state-integer) -->

`match conn.state` takes one `case <Machine>.<State> =>` arm per state.<!-- CLAIM(machines-match) --> A match that leaves a declared state out and has no `case _ =>` is a compile error.<!-- CLAIM(machines-match-exhaustive) -->

```blitz
fn describe_match(conn: *Connection) -> string
    match conn.state
        case Connection.Disconnected => return "offline"
        case Connection.Connecting   => return "connecting"
        case Connection.Connected    => return "connected"
        case Connection.Error        => return "error"
        case Connection.Closed       => return "closed"
    end
end
```

A state pattern composes with or-patterns (`case Connection.Connecting | Connection.Connected => ...`).<!-- CLAIM(machines-or-pattern) --> The flat `Connection_Disconnected` is the state's C name, not Blitz: it is **`E_MEMBER_SPELLING`**.<!-- CLAIM(machines-flat-name) --> `<Machine>.<State>` for a state the machine does not declare is **`E_UNKNOWN_MEMBER`**.<!-- CLAIM(machines-unknown-state) -->

---

## Verification

The **verifier** (`src/verifier.blz`) analyses the state graph without running the program.<!-- CLAIM(machines-verifier-static) -->

| Code | Description |
|------|-------------|
| **V001** | Unreachable state: no path leads to it from the first declared state<!-- CLAIM(machines-v001) --> |
| **V002** | Deadlock: a state has no outgoing transition and is not `terminal`; for a `compose`, a reachable joint state where no event can fire, guards considered, and some member is not terminal (with the counter-example trace)<!-- CLAIM(machines-v002) --> |
| **V003** | No path from a reachable state leads to a `terminal` one; for a `compose`, no path from a reachable joint state leads to the one where every member is terminal (with the trace)<!-- CLAIM(machines-v003) --> |
| **V004** | A `compose` invariant is violated in a reachable joint state (with the counter-example trace), or the composition cannot be judged, such as an invariant the verifier can't interpret<!-- CLAIM(machines-v004) --> |
| **V004-PARTIAL** | A `compose` exploration stopped at `--verify-limit` (default 50,000 joint states) before finishing: **not verified**<!-- CLAIM(machines-v004-partial) --> |
| **V004-BYPASS** | A notice, never a failure: in a file that declares a `compose`, an event it guards fired on a machine no composition value holds<!-- CLAIM(machines-v004-bypass) --> |

A state, event or member that is misspelt in an `invariant` or a guard is `E_UNKNOWN_MEMBER`.<!-- CLAIM(machines-misspelt) -->

A composition is verified by exploring its product automaton breadth-first.<!-- CLAIM(machines-bfs) --> The state that breaks an invariant can be the last one reached: `rosetta/009_compose/rejects/proof_unfinished_at_limit_bad.blz` has its only violation at depth 40 of 59,049 states.<!-- CLAIM(machines-bfs-depth) --> An exploration that stops at `--verify-limit` has found no violation in the part it explored, and the violating state may lie beyond it.<!-- CLAIM(machines-partial-unsound) --> So a partial exploration is a **failure** in `blz verify`, `blz check`, `blz rosetta` and the api `verify` mode.<!-- CLAIM(machines-partial-fails) --> In `blz run` and `blz test` it is a warning on stderr and the build goes on, unless `BLITZ_VERIFY_STRICT=1`.<!-- CLAIM(machines-partial-warns) --> The message names the composition, the limit, the states explored and a `--verify-limit=<n>` that finishes the exploration, `n` being the product of its machines' state counts.<!-- CLAIM(machines-partial-message) --> The JSON row carries `result: "partial"`, `states_explored`, `theoretical_max` and `verify_limit`.<!-- CLAIM(machines-partial-json) --> No flag of `blz verify` accepts a partial result.<!-- CLAIM(machines-no-accept-flag) --> [CLI.md §verify](CLI.md) has the per-command table.<!-- NONE -->

### A composition at run time

A composition is a value whose members' guarded events fire through its guards, so that the program runs the model V004 explores.<!-- CLAIM(machines-compose-runs-model) --> `compose DoorLock(door: Door, lock: Lock)` declares `struct DoorLock { door: Door, lock: Lock }` beside the model.<!-- CLAIM(machines-compose-struct) -->

- `dl.door.open()`, an event of a member's machine fired on that member, evaluates over the joint state the `when` guards whose source is the current state of the member.<!-- CLAIM(machines-guard-eval) --> A false one returns `Error(MachineError.Refused, "DoorLock.door.open: guard lock.Unlocked is false")` and moves nothing.<!-- CLAIM(machines-guard-refuses) --> Under `--trace=machines` it is traced as `refused`.<!-- CLAIM(machines-guard-traced) --> Then the member's own event fires, which may still refuse a state its arm does not list.<!-- CLAIM(machines-guard-then-event) --> An event no `on` line guards is the member's own call.<!-- CLAIM(machines-unguarded) -->
- The members are read-only (**`E_READONLY_FIELD`**): no assignment to a member or a field under it, no `&dl.door`, no method that takes the member by address unless it is one of its machine's events.<!-- CLAIM(machines-members-readonly) -->
- Firing a member's event writes the composition: on a `const dl`, `dl.door.open()` is **`E_ASSIGN_CONST`**.<!-- CLAIM(machines-const-compose) -->
- A literal of the composition must hold the state V004 explores from, every member in its machine's first declared state, or the program stops at the literal.<!-- CLAIM(machines-compose-literal) -->

A machine no composition holds keeps its own semantics, and V004's proof says nothing about it.<!-- CLAIM(machines-free-machine) --> In a file that declares the composition, firing one of its guarded events that way is **V004-BYPASS**, a notice that names the guard it skips; the build continues and `blz verify` still prints its verdict.<!-- CLAIM(machines-bypass-notice) -->

### Example: Valid Machine
```blitz
machine Traffic
    state Red
    state Green
    state Yellow
    state Off terminal

    on go:   Red    -> Green
    on slow: Green  -> Yellow
    on stop: Yellow -> Red
    on off:  Red    -> Off
end
```

### Example: Invalid Machine
```blitz,fails
machine Broken
    state Start
    state Limbo     // ← V002: no outgoing, not terminal
    state Done terminal

    on begin: Start -> Limbo
end
```

---

## Native Compiler (blitzc) State Machine Codegen

In the native compiler, machines go through:<!-- NONE -->

1. **Parser** (`src/parser_decl.blz`) → `MachineDef` AST node<!-- CLAIM(machines-stage-parser) -->
2. **TypeChecker** (`src/typechecker.blz`) → adds the machine's name to its known machines and registers each event's signature (`*Foo` receiver + the arm's parameters, `Result<void>`)<!-- CLAIM(machines-stage-types) -->, and records which states each arm refuses (`src/tc_failure.blz`), the witness `E_UNUSED_RESULT` names when an event is dropped<!-- CLAIM(machines-stage-witness) -->
3. **CodeGen** (`src/codegen.blz`, `src/codegen_function.blz`) → emits the state constants, the struct and the transition functions<!-- CLAIM(machines-stage-codegen) -->

## Automatic Test Generation (`blitz testgen`)

`blz testgen` writes a `.blz` test file from a program's machines, contracted functions and unions:<!-- CLAIM(machines-testgen-sources) -->

```bash
blz testgen app.blz tests.blz
blz test tests.blz
```

### What it generates

For the `Order` machine above, `testgen` writes native `test "..."` blocks, the shape a hand-written test takes, so `blz test` runs them ([SYNTAX.md §25](SYNTAX.md)).<!-- CLAIM(machines-testgen-native) --> The file holds the machine as its source writes it, with the declarations that it needs.<!-- CLAIM(machines-testgen-standalone) --> An arm with parameters or a contract is fired with arguments that its contract holds of; where `testgen` finds none, the file says which test is left out and why.<!-- CLAIM(machines-testgen-dropped-arm) --> Two of its tests, with comments added here, show the two main kinds:<!-- CLAIM(machines-testgen-two-kinds) -->

```blitz
machine Order
    state Pending
    state Processing
    state Shipped
    state Delivered terminal
    state Cancelled terminal
    on process: Pending -> Processing
    on ship: Processing -> Shipped
    on deliver: Shipped -> Delivered
    on cancel: Pending -> Cancelled
end

test "test_Order_path_Delivered"
    mut m: Order = Order { state: Order.Pending }
    m.process()?
    m.ship()?
    m.deliver()?
    assert(m.state == Order.Delivered)?
end

test "test_Order_invalid_ship_from_Pending"
    mut m: Order = Order { state: Order.Pending }
    assertErr(m.ship())?                // ship requires Processing, not Pending
    assert(m.state == Order.Pending)?    // state must be unchanged
end
```

- A **path test** walks a shortest path, however long, to a `terminal` state, by the events that `testgen` can fire.<!-- CLAIM(machines-testgen-path) -->
- An **invalid-transition test** fires an event from a non-`terminal` state that does not list it, and checks that it returns an Error and moves nothing.<!-- CLAIM(machines-testgen-invalid) -->
- A **self-loop test** fires a transition from a state to itself three times.<!-- CLAIM(machines-testgen-selfloop) -->
- A state that only events left out lead to gets no test, and the file says so.<!-- CLAIM(machines-testgen-left-state) -->

### JSON certificate

```bash
blz testgen app.blz tests.blz --json
```

```json
{"tool":"blitz","version":"0.13.1","test_generation":{"state_machine_path_tests":2,"invalid_transition_tests":8,"cycle_tests":0,"contract_boundary_tests":0,"union_variant_tests":0,"total_generated":10,"files":["tests.blz"],"left_out":[]}}
```

### Contract boundary tests

For a function with a `require` that compares one parameter with an integer literal, `testgen` writes a boundary test on each side of it:<!-- CLAIM(machines-testgen-boundary) -->

```blitz
fn safe_divide(a: i64, b: i64) -> i64
    require b > 0
    return a / b
end
```

The function comes first as a stub with its requires, then the violating call, a `stops` test because a false `require` stops the program (R69), and the satisfying call:<!-- CLAIM(machines-testgen-stops) -->

```blitz
fn safe_divide(a: i64, b: i64) -> i64
    require b > 0
    return 0
end

test "test_safe_divide_violate_b_0" stops "precondition: b > 0"
    const r = safe_divide(1, 0)       // b = 0 violates "b > 0"
end

test "test_safe_divide_satisfy_b_1"
    const r = safe_divide(1, 1)       // b = 1 satisfies "b > 0" at boundary
end
```

For `>=`, `<=` and `==` the passing value is the literal itself, and for `>`, `<` and `!=` one step past it; the failing value is on the other side.<!-- CLAIM(machines-testgen-values) --> A function is taken when its parameters are all `i64` or `f64` and `testgen` can write a value of its return type; a clause that compares two parameters is skipped.<!-- CLAIM(machines-testgen-scope) -->

---

## Tips for AI Agents

1. **Never set `machine.state` by hand**: go through the events.<!-- INTENT --> An assignment to it, or its address, is `E_READONLY_FIELD`; to begin again, assign a whole machine.<!-- CLAIM(machines-state-assignable) -->
2. Read `machine.state` by comparing it with a state (`if conn.state == Connection.Disconnected`), or with an exhaustive `match conn.state`.<!-- INTENT -->
3. A `terminal` state needs no outgoing transition.<!-- CLAIM(machines-terminal-no-exit) -->
4. Run `blz verify <file.blz>` to check its state graph.<!-- INTENT -->
5. Consume every event: `t.go()?`, or bind it and branch on `.ok` where a refusal is expected.<!-- INTENT --> A bare `t.go()` is `E_UNUSED_RESULT` unless its arm lists every state of the machine and no composition guards that event on that member.<!-- CLAIM(machines-bare-event) -->
