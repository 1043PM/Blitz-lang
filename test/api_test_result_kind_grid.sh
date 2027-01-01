#!/usr/bin/env bash
# Whether a value is a Result is ONE question (TC_type_is_result), asked by
# every typechecker site the same way, and codegen's answer is the same one: a
# Result VALUE — its base the preamble's `Result` — is one; a POINTER to a
# Result is a nullable pointer, and a program's own `Result_set` is a struct.
# A `?`, a `match`, an `Ok(...)` or a `??` that disagrees with that answer is a
# coded diagnostic, never C that reads `.ok` off a pointer or calls `Ok_set`.
# The lifetime checker's half: an Error's text is reached through a pointer to
# the Result as through the Result (LC_type_reaches_result), so it is L015 when
# it outlives its arena that way too. And two generic instances emitted under
# one C name are E_DUP_GENERATED, not GCC's redefinition.
#
# Each row: a program, and either the diagnostic code it must be rejected with
# (by blitzc — GCC is never reached) or the output it must print.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$REPO" || { echo "FAIL: cannot cd to the repo"; exit 1; }
FAILS=0

# reject <name> <code> [absent-code ...] — stdin is the program
reject() {
    local name="$1" code="$2"; shift 2
    cat > "$TMP/$name.blz"
    local out rc=0
    out=$("$BLITZC" run "$TMP/$name.blz" "$TMP/$name.c" 2>&1) || rc=$?
    if [ "$rc" -eq 0 ]; then echo "FAIL $name: compiled; expected $code"; FAILS=$((FAILS + 1)); return; fi
    if ! grep -qF "$code" <<< "$out"; then echo "FAIL $name: expected $code, got:"; head -n 5 <<< "$out"; FAILS=$((FAILS + 1)); return; fi
    for absent in "$@"; do
        if grep -qF "$absent" <<< "$out"; then echo "FAIL $name: $code is followed by $absent, which only restates it"; FAILS=$((FAILS + 1)); return; fi
    done
    echo "  pass $name ($code)"
}

# accept <name> <expected-output> — stdin is the program
accept() {
    local name="$1" want="$2"
    cat > "$TMP/$name.blz"
    if ! "$BLITZC" run "$TMP/$name.blz" "$TMP/$name.c" > "$TMP/$name.log" 2>&1; then echo "FAIL $name: rejected:"; head -5 "$TMP/$name.log"; FAILS=$((FAILS + 1)); return; fi
    if ! gcc $BLZ_CSEM -I lib "$TMP/$name.c" -o "$TMP/$name.bin" -lm -lpthread -w > "$TMP/$name.gcc" 2>&1; then echo "FAIL $name: GCC rejected the emitted C:"; grep -m 3 error "$TMP/$name.gcc"; FAILS=$((FAILS + 1)); return; fi
    local got; got=$("$TMP/$name.bin" 2>&1)
    if [ "$got" != "$want" ]; then echo "FAIL $name: printed '$got', expected '$want'"; FAILS=$((FAILS + 1)); return; fi
    echo "  pass $name"
}

# ── A pointer to a Result is a pointer ─────────────────────────────────────
reject ptr_try E_TRY_OPERAND <<'EOF'
fn get(p: *Result<i64>) -> Result<i64>
    const v: i64 = p?
    return Ok(v)
end

fn main()
    mut r: Result<i64> = Ok<i64>(3)
    println(get(&r) ?? 0)
end
EOF
reject ptr_try_ctx E_TRY_CTX <<'EOF'
fn parse(s: string) -> Result<i64>
    return s.toInt()
end

fn get(slot: *Result<i64>, s: string) -> *Result<i64>
    const n: i64 = parse(s)?
    raw(slot[0]) = Ok<i64>(n)
    return slot
end

fn main()
    mut r: Result<i64> = Ok<i64>(3)
    println(get(&r, "5").value)
end
EOF
reject ptr_match '`match raw(p[0])`' 'tested by a Result arm' <<'EOF'
fn show(p: *Result<i64>)
    match p
        case Ok(v) => println(v)
        case Error(m) => println(m)
    end
end

fn main()
    mut r: Result<i64> = Ok<i64>(3)
    show(&r)
end
EOF
reject ptr_match_tags T055 <<'EOF'
fn show(p: *Result<i64>)
    match p
        case Ok => println("ok")
        case Error => println("err")
    end
end

fn main()
    mut r: Result<i64> = Ok<i64>(3)
    show(&r)
end
EOF
reject ptr_match_guard T055 <<'EOF'
fn show(p: *Result<i64>) -> i64
    match p
        case Ok(v) if v > 1 => return v
        case _ => return 0
    end
end

fn main()
    mut r: Result<i64> = Ok<i64>(3)
    println(show(&r))
end
EOF
# The fix each names is the operand as written, through every pointer.
reject ptr_try_field_hint '`raw(h.rp[0])?`' <<'EOF'
struct H
    rp: *Result<i64>
end

fn get(h: *H) -> Result<i64>
    const v: i64 = h.rp?
    return Ok(v)
end

fn main()
    mut r: Result<i64> = Ok<i64>(3)
    mut h: H = H { rp: &r }
    println(get(&h) ?? 0)
end
EOF
reject ptr_ptr_try_hint '`raw(pp[0][0])?`' <<'EOF'
fn get(pp: **Result<i64>) -> Result<i64>
    const v: i64 = pp?
    return Ok(v)
end

fn main()
    mut r: Result<i64> = Ok<i64>(3)
    mut p: *Result<i64> = &r
    println(get(&p) ?? 0)
end
EOF
reject ptr_ptr_match_hint '`match raw(pp[0][0])`' 'tested by a Result arm' <<'EOF'
fn show(pp: **Result<i64>) -> i64
    match pp
        case Ok(v) => return v
        case _ => return 0
    end
end

fn main()
    mut r: Result<i64> = Ok<i64>(3)
    mut p: *Result<i64> = &r
    println(show(&p))
end
EOF
# Control: the Result the pointer points at is a Result to every question.
accept ptr_deref_control "3
4" <<'EOF'
fn get(p: *Result<i64>) -> Result<i64>
    const v: i64 = raw(p[0])?
    return Ok(v)
end

fn show(p: *Result<i64>) -> i64
    match raw(p[0])
        case Ok(v) => return v + 1
        case Error(m) => return 0
    end
end

fn main()
    mut r: Result<i64> = Ok<i64>(3)
    println(get(&r) ?? 0)
    println(show(&r))
end
EOF

# ── A program's own Result_set is a struct ─────────────────────────────────
RSET='struct Result_set
    ok: bool
    value: i64
    error: string
end
'
reject rset_try E_TRY_OPERAND <<EOF
$RSET
fn mk() -> Result_set
    return Result_set { ok: true, value: 3, error: "" }
end

fn use_it() -> Result<i64>
    const v: i64 = mk()?
    return Ok(v)
end

fn main()
    println(use_it() ?? 0)
end
EOF
reject rset_coalesce E_COALESCE_LHS <<EOF
$RSET
fn mk(n: i64) -> Result_set
    return Result_set { ok: true, value: n, error: "" }
end

fn main()
    println(mk(3) ?? 0)
end
EOF
reject rset_ok_ctor E_RESULT_CTX <<EOF
$RSET
fn mk(n: i64) -> Result_set
    return Ok(n)
end

fn main()
    println(mk(3).value)
end
EOF
reject rset_try_ctx E_TRY_CTX <<EOF
$RSET
fn parse(s: string) -> Result<i64>
    return s.toInt()
end

fn mk(s: string) -> Result_set
    const n: i64 = parse(s)?
    return Result_set { ok: true, value: n, error: "" }
end

fn main()
    println(mk("3").value)
end
EOF

# ── A written mangled Result name is reported once ─────────────────────────
reject mangled_result E_MANGLED_NAME E_RESULT_CTX E_PRINT_ARG E_COALESCE_LHS <<'EOF'
fn f(n: i64) -> Result_i64
    ensure result > 0
    return Ok(n)
end

fn main()
    println(f(3) ?? 0)
end
EOF

# ── A user generic named like an instance of another, beside that instance ─
# `Result_Box<i64>` is `Result_0Box_i64` and `Result<Box<i64>>` is
# `Result_Box_i64` (Ty_instance_name): two names, and both bodies run.
accept instance_distinct "user
4" <<'EOF'
generic struct Box<T>
    v: T
end

generic struct Result_Box<T>
    v: T
    note: string
end

fn mk_user(n: i64) -> Result_Box<i64>
    return Result_Box<i64> { v: n, note: "user" }
end

fn mk_res(n: i64) -> Result<Box<i64>>
    if n < 0 return Error(NumberError.OutOfRange, "neg") end
    return Ok(Box<i64> { v: n })
end

fn main()
    println(mk_user(3).note)
    match mk_res(4)
        case Ok(b) => println(b.v)
        case Error(m) => println(m)
    end
end
EOF
# Control: the same user generic, with no instance its name meets.
accept instance_control "user" <<'EOF'
generic struct Result_Box<T>
    v: T
    note: string
end

fn main()
    const b: Result_Box<i64> = Result_Box<i64> { v: 3, note: "user" }
    println(b.note)
end
EOF

# ── An Error's text through a pointer to its Result ────────────────────────
reject ptr_error_raw L015 <<'EOF'
enum Failure
    Any
end

fn describe(n: i64) -> string
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    mut r: Result<i64> = Error<i64>(Failure.Any, String.fromInt(&scratch, n))
    const p: *Result<i64> = &r
    return raw(p[0]).error
end

fn main()
    println(describe(12345))
end
EOF
reject ptr_error_assigned L015 <<'EOF'
enum Failure
    Any
end

fn describe(n: i64, other: *Result<i64>) -> string
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    mut r: Result<i64> = Error<i64>(Failure.Any, String.fromInt(&scratch, n))
    mut p: *Result<i64> = other
    p = &r
    return p.error
end

fn main()
    mut o: Result<i64> = Ok<i64>(1)
    println(describe(12345, &o))
end
EOF
reject ptr_error_stored L015 <<'EOF'
struct Holder
    msg: string
end

enum Failure
    Any
end

fn stash(n: i64, h: *Holder)
    mut scratch = Arena.new(1024)
    defer scratch.destroy()
    mut r: Result<i64> = Error<i64>(Failure.Any, String.fromInt(&scratch, n))
    const rp: *Result<i64> = &r
    h.msg = rp.error
end

fn main()
    mut h: Holder = Holder { msg: "" }
    stash(12345, &h)
    println(h.msg)
end
EOF
# Control: the text lives in the caller's arena, or is a literal.
accept ptr_error_control "12345
lit" <<'EOF'
enum Failure
    Any
    Lit
end

fn describe(a: *Arena, n: i64) -> string
    mut r: Result<i64> = Error<i64>(Failure.Any, String.fromInt(a, n))
    const p: *Result<i64> = &r
    return p.error
end

fn param_ptr(p: *Result<i64>) -> string
    return p.error
end

fn main()
    mut a = Arena.new(1024)
    defer a.destroy()
    println(describe(&a, 12345))
    mut r: Result<i64> = Error<i64>(Failure.Lit, "lit")
    println(param_ptr(&r))
end
EOF

if [ "$FAILS" -ne 0 ]; then echo "FAIL: $FAILS row(s)"; exit 1; fi
echo "PASS: every Result question answered one way"
