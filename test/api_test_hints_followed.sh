#!/usr/bin/env bash
# What a diagnostic says to write compiles where it is written (#2265).
#
# E_COALESCE_VOID said to consume a Result "as a bare statement", which is E_UNUSED_RESULT, and E_PRINT_ARG sent
# a Result to an f-string, which refuses it. Each row below is a statement that is refused, with what stands
# between backticks in the text that its author reads: a form is written in the statement's place and must
# compile, and a name (None) is only named. The forms are read off the text as the compiler prints it, so a text
# that comes to say something else fails here until its row says how to follow it, and so does a row whose form
# the text no longer has.
#
# Of the texts of src/ with something in backticks, those are counted that stand on a line which names a hint or
# a fix, in a function named for one, or in the hint that a call hands over, but for a text that begins with its
# code; those that no row brings are NOT_FOLLOWED, neither more nor fewer. A hint that is handed over by another
# name is not read: codegen hands over none, and the typechecker NOT_READ. Advice that is written anywhere else is
# not looked at, and neither is one in words alone, nor what an f-string puts between its braces.
# The conversions of E_ARG_TYPE and E_INT_CONVERT are api_test_advice_followed.sh's.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_hints.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
cat > ask.py <<'ASK'
import glob, re, subprocess, sys

COMPILER, REPO = sys.argv[1:3]
# DEBT(hints-not-followed): so many of the texts that are looked at have no row, and what they say to write is asked by nothing.
NOT_FOLLOWED = 227
# DEBT(hints-not-followed): so many hints of the typechecker's are handed over by a name that doesn't say it is one; what it holds is not looked at.
NOT_READ = 50
DECLS = '''enum PingError
    No
end
enum Kind
    A
    B
end
union Shape
    Dot(i64)
    Empty
end
struct Spot
    n: i64
end
machine Door
    state Closed
    state Open terminal
    on open: Closed -> Open
end
fn ping(ok: bool) -> Result<void>
    if ok return Ok() end
    return Error(PingError.No, "no")
end
fn get(n: i64) -> Result<i64>
    if n > 0 return Ok(n) end
    return Error(PingError.No, "no")
end
fn five() -> i64
    return 5
end
fn save(x: i64) -> Result<void>
    return ping(x > 0)
end
fn each(v: *Vec<i64>, f: fn(i64))
    f(v[0])
end
fn main()
    mut n: i64 = 1
    const c: i64 = 1
    const s: string = "a"
    const b: string = "b"
    const spot: Spot = Spot { n: 1 }
    const p: *Spot = &spot
    mut v: Vec<i64> = Vec.new(ambient, 4)
    v.push(1)
    mut flags: Vec<bool> = Vec.new(ambient, 4)
    flags.push(true)
    const k: Kind = Kind.A
    const shape: Shape = Shape.Dot(1)
    const door: Door = Door { state: Door.Closed }
    const x: f64 = 1.5
    println(f"{n}{c}{s}{b}{p.n}{v.length}{flags.length}{k}{x}{door.state}")
    match shape
        case Shape.Dot(d) => println(d)
        case Shape.Empty => println("none")
    end
    HERE
end
'''
# The same, where the statement stands in a function that gives a Result.
IN_RESULT = DECLS.replace('fn main()', 'fn work() -> Result<string> allocs').replace(
    '    HERE\nend\n', '    HERE\n    return Ok("a")\nend\nfn main()\n    println(work() ?? "b")\nend\n')
# What the program names of a std/ file, and the file.
IMPORTS = {r'\bv\.map\(': 'std/iter.blz', r'\.fmod\(|\bx\.toInt\(|toInt_f64': 'std/math.blz'}


def refusal(statement, decls=DECLS):
    """What the compiler says of @statement at the end of main, or '' where it compiles."""
    text = decls.replace('HERE', statement)
    needed = [path for name, path in IMPORTS.items() if re.search(name, text)]
    open('p.blz', 'w').write(''.join(f'import "{path}"\n' for path in needed) + text)
    p = subprocess.run([COMPILER, 'run', 'p.blz', 'p.c'], capture_output=True, text=True)
    out = re.sub(r'\x1b\[[0-9;]*m', '', p.stdout + p.stderr)
    out = '\n'.join(l for l in out.split('\n') if l.strip() and not l.startswith('note'))
    return out if p.returncode else ''


def consumed(call, use, void=False):
    """Every form that consumes the Result of @call, whose value goes into @use."""
    put = lambda text: use.replace('@', text)
    bound = lambda cond: f'const r = {call}\n    if {cond} println(1) end'
    match = f'match {call}\n        case Ok(w) => println(w)\n        case Error(e) => println(e)\n    end'
    if void:
        match = f'match {call}\n        case Ok => println(1)\n        case Error(e) => println(e)\n    end'
    return {'?': put(call + '?'), '??': put(f'({call} ?? 3)'), 'match': match, 'Ok(v)': match, 'Error(e)': match,
            'case Ok(v) =>': match, 'case Error(msg) =>': match, 'r?': put(call + '?'), 'r ?? default': put(f'({call} ?? 3)'),
            '.ok': bound('r.ok'), 'r.ok': bound('r.ok'), 'not r.ok': bound('not r.ok'), 'if not r.ok': bound('not r.ok'),
            'const r = <call>': bound('r.ok')}


def some(forms, names):
    return {key: forms[key] for key in names.split('|')}


GET, PING = consumed('get(1)', 'println(@)'), consumed('ping(false)', '@', True)


def arms(of, *lines):
    return f'match {of}\n        ' + '\n        '.join(lines) + '\n    end'


# A generic that gives a pointer, one that gives a Result of nothing, and a Result of a pointer.
# The same with a composition, whose invariant names a state wrongly where the row says so.
PAIR = DECLS.replace('fn ping(', '''compose Pair(door: Door, back: Door)
    invariant: door.Closed or back.Closed or back.Open
end
fn ping(''', 1)
AT_FIRST = DECLS.replace('fn main()', '''generic fn at_first<T>(v: *Vec<T>) -> *T
    return v.data
end
generic fn keep<T>(x: T) -> Result<void>
    return ping(true)
end
fn may_have(n: i64) -> Result<*i64>
    if n > 0 return Ok(null) end
    return Error(PingError.No, "no")
end
fn main()''')
SIGNS = DECLS.replace('fn main()', 'const SIX = 6\nfn main()\n    const wide: u64 = 6')
EACH = 'v.iter().for_each(fn(w: i64)\n    HERE\n    end)'
REST = 'case _ => println(2)'
OK, FAILED = 'case Ok(w) => println(w)', 'case Error(e) => println(e)'
# (the statement, {what the text of its refusal has in backticks: what to write in its place, or None for a name}).
# A pair in place of a form is a change of the declarations, `old` to `new`, with the form. The third, where there
# is one, is the program around the statement.
ROWS = [
    # A name that a pattern binds twice.
    ('match Two { a: 1, b: 2 }\n        case Two { a: x, b: x } => println(x)\n    end', {'b: <name>': 'match Two { a: 1, b: 2 }\n        case Two { a: x, b: y } => println(x + y)\n    end', 'x': None}, 'struct Two\n    a: i64\n    b: i64\nend\n' + DECLS),
    # A pattern of another type than what it is compared with (T044), by what that is.
    (arms('true', 'case 3 => println(3)', REST), {'3': None, 'true': None, '==': None}),
    (arms('s', 'case b => println(3)', REST), {'case _ if s.eq(b) =>': arms('s', 'case _ if s.eq(b) => println(3)', REST), 'b': None, 's': None, '==': None}),
    (arms('s.slice(ambient, 0, 1)', 'case b => println(3)', REST), {'case _ if x.eq(b) =>': 'const y = s.slice(ambient, 0, 1)\n    ' + arms('y', 'case _ if y.eq(b) => println(3)', REST), 'match': None, 'b': None, 's.slice(ambient, 0, 1)': None, '==': None}),
    (arms('Told { r: get(1) }', 'case Told { r: 3 } => println(3)', REST), {'case Ok(v) =>': arms('Told { r: get(1) }', 'case Told { r } =>\n            match r\n                case Ok(w) => println(w)\n                case Error(e) => println(e)\n            end'), 'case Error(e) =>': None, 'match': None, '3': None, '(Told { r: get(1) }).r': None, '==': None}, 'struct Told\n    r: Result<i64>\nend\n' + DECLS),
    (arms('Held { at: p }', 'case Held { at: 3 } => println(3)', REST), {'null': arms('Held { at: p }', 'case Held { at: null } => println(3)', REST), 'match': None, '*(Held { at: p }).at': None, '3': None, '(Held { at: p }).at': None, '==': None}, 'struct Held\n    at: *Spot\nend\n' + DECLS),
    ('const q: Kind = checked(1) ?? Kind.A', {'Kind.B': 'const q: Kind = Kind.B', '1': None}),
    # Two constants, or a constant and a value, that meet in a type which doesn't hold one of them.
    ('println(wide == SIX)', {'const SIX: u64 = 6': (('const SIX = 6', 'const SIX: u64 = 6'), 'println(wide == SIX)'),
        'wide == SIX': None, '-5 < 3': None, '-5 + 3': None, 'SIX': None}, SIGNS),
    ('println(BEFORE)', {'i64': (('const SIZE: u64', 'const SIZE: i64'), 'println(BEFORE)'),
        'OFF >= SIZE': None, 'OFF': None}, DECLS.replace('fn main()', 'const OFF: i64 = -5\nconst SIZE: u64 = 10\nconst BEFORE: bool = OFF >= SIZE\nfn main()')),
    # A Result that nobody reads, or that is read as its value.
    ('const got: i64 = ping(false) ?? 0\n    println(got)', {
        'ping(false)?': 'ping(false)?', 'if const Error(e) = ping(false) … end': 'if const Error(e) = ping(false) println(e) end',
        '_ = ping(false)': '_ = ping(false)'}),
    ('ping(false)', {
        'ping(...)?': 'ping(false)?', 'const r: Result<void> = ping(...)': 'const r: Result<void> = ping(false)\n    println(r.ok)',
        '_ = ping(...)': '_ = ping(false)', 'PingError.No': None, 'r.ok': PING['r.ok']}),
    ('get(1)', {
        'get(...)?': 'println(get(1)?)', 'const x = get(...) ?? <default>': 'const got = get(1) ?? 3\n    println(got)',
        'match get(...)': GET['match'], 'case Ok(v) =>': GET['match'], 'case Error(msg) =>': GET['match'],
        '_ = get(...)': '_ = get(1)', '.value': None}),
    ('const r = get(1)', {**some(GET, '?|??|match|case Ok(v) =>|case Error(msg) =>|r.ok'), '_ = <expr>': '_ = get(1)'}),
    ('defer ping(true)', {'defer': None, 'PingError.No': None, 'defer ping(...)?': 'defer ping(true)?', 'defer _ = ping(...)': 'defer _ = ping(true)'}),
    ('if get(1) and true println(1) end', {'Result': None, **some(GET, '.ok|const r = <call>|r.ok|not r.ok|?|??')}),
    ('if not ping(false) println(1) end', {'Result': None, **some(PING, '.ok|const r = <call>|r.ok|not r.ok|?')}),
    ('if get(1) println(1) end', {'if': None, 'elif': None, 'Result': None, 'r.ok': GET['r.ok']}),
    ('println(get(1) + 1)', {'Result': None, **some(GET, '?|??|match|Ok(v)|Error(e)')}),
    ('println(get(1))', some(GET, '?|??|match|Ok(v)|Error(e)')),
    ('println(f"{get(1)}")', some(GET, '?|??|match|Ok(v)|Error(e)')),
    ('println(ping(true))', {**some(PING, '?|.ok|const r = <call>|if not r.ok'), 'Result<void>': None, '??': None}),
    ('println(f"{ping(true)}")', {**some(PING, '?|.ok|const r = <call>|if not r.ok'), 'Result<void>': None, '??': None}),
    ('println(get(1).unwrap())', {'.unwrap()': None, **some(GET, '?|??|match|Ok(v)|Error(e)|r?|r ?? default')}),
    ('ping(false).unwrap()', {'.unwrap()': None, 'Result<void>': None, '??': None, **some(PING, '?|.ok|const r = <call>|if not r.ok')}),
    ('println(get(1).unwrap_or(3))', {'.unwrap_or(default)': None, **some(GET, '??|r ?? default')}),
    ('println(get(1).is_ok())', {'Result': None, '.is_ok()': None, **some(GET, '.ok|r.ok')}),
    ('println(get(1).is_err())', {'Result': None, '.is_err()': None, **some(GET, 'not r.ok')}),
    ('const got: i64 = get(1)\n    println(got)', {
        'Result<T>': None, 'Result<U>': None, '?': 'const got: i64 = get(1)?\n    println(got)',
        '??': 'const got: i64 = get(1) ?? 3\n    println(got)', 'match': GET['match']}),
    ('_ = five()', {'_ = <expr>': None, 'const': 'const got = five()\n    println(got)'}),
    ('println(n ?? 3)', {'??': 'println(n)', 'Result<T>': 'println(get(n) ?? 3)'}),
    ('each(&v, save)', {'save': None, 'fn(x) _ = save(x) end': 'each(&v, fn(x) _ = save(x) end)'}),
    # What an operator doesn't take.
    ('println(s + b)', {'a.concat(arena, b)': 'println(s.concat(ambient, b))', 'f"{a}{b}"': 'println(f"{s}{b}")'}),
    ('if s == b println(1) end', {'a.eq(b)': 'if s.eq(b) println(1) end', 'std/string.blz': None}),
    ('if s != b println(1) end', {'a.eq(b) == false': 'if s.eq(b) == false println(1) end'}),
    ('if s < b println(1) end', {'a.cmp(b)': 'if s.cmp(b) < 0 println(1) end'}),
    ('println(x % 2.0)', {'%': None, 'a.fmod(b)': 'println(x.fmod(2.0))', 'std/math.blz': None, 'x.toInt()?': 'println(x.toInt()? % 2)'}),
    ('println(x & 1)', {'x.toInt()?': 'println(x.toInt()? & 1)'}),
    ('println(true + 1)', {'if': 'if true println(1) end'}),
    ('if p and true println(1) end', {'p != null': 'if p != null and true println(1) end'}),
    ('if n and true println(1) end', {'n != 0': 'if n != 0 and true println(1) end'}),
    ('if n println(1) end', {'if': None, 'elif': None, 'n != 0': 'if n != 0 println(1) end'}),
    ('if p println(1) end', {'if': None, 'elif': None, 'p != null': 'if p != null println(1) end'}),
    ('println(p < p)', {'==': 'println(p == p)', '!=': 'println(p != p)', 'null': 'println(p == null)', 'p + n': 'println((p + n) == p)',
                        'p - n': 'println((p - n) == p)', 'Vec': None, 'v[i]': 'println(v[0] < v[0])', 'i64': None}),
    ('println(spot == spot)', {'@derive(Equal)': None, 'Spot': None, 'a.equal(&b)': (
        ('struct Spot', '@derive(Equal)\nstruct Spot'), 'println(spot.equal(&spot))')}),
    ('println(shape == shape)', {'match': arms('shape', 'case Shape.Dot(d) => println(d)', REST), '.tag': 'println(shape.tag == shape.tag)'}),
    ('println(door == door)', {'a.state == b.state': 'println(door.state == door.state)'}),
    # (With `!=` the form asks what the operator asked.)
    ('println(door != door)', {'a.state != b.state': 'println(door.state != door.state)'}),
    ('println(spot != spot)', {'@derive(Equal)': None, 'Spot': None, 'a.equal(&b) == false': (
        ('struct Spot', '@derive(Equal)\nstruct Spot'), 'println(spot.equal(&spot) == false)')}),
    ('println(flags.iter().sum())', {
        'sum()': None, '.any(fn(b) -> bool return b end)': 'println(flags.iter().any(fn(b) -> bool return b end))',
        '.filter(fn(b) -> bool return b end).count()': 'println(flags.iter().filter(fn(b) -> bool return b end).count())'}),
    # What has no text.
    ('println(spot)', {'println(f"{spot}")': (('struct Spot', '@derive(Show)\nstruct Spot'), 'println(f"{spot}")')}),
    ('println(p)', {'println(f"{p}")': (('struct Spot', '@derive(Show)\nstruct Spot'), 'println(f"{p}")')}),
    ('println(v)', {'.length': 'println(v.length)', 'v[i]': 'println(v[0])'}),
    ('println(f"{v}")', {'.length': 'println(f"{v.length}")', 'v[i]': 'println(f"{v[0]}")'}),
    ('println(shape)', {'match': arms('shape', 'case Shape.Dot(d) => println(d)', REST)}),
    ('println(f"{shape}")', {'match': arms('shape', 'case Shape.Dot(d) => println(d)', REST)}),
    ('println(door)', {'.state': 'println(door.state)', 'match': arms('door', 'case Door { state: Door.Open } => println(1)', REST)}),
    ('const q: *i64 = &n\n    println(q)', {'raw(p[0])': 'const q: *i64 = &n\n    println(raw(q[0]))'}),
    ('println("n:", n)', {'println(f"n: {n}")': 'println(f"n: {n}")', 'print(...)': 'print("n:")\n    println(n)', 'println(...)': 'print("n:")\n    println(n)'}),
    # An address, a constant, a statement of nothing.
    ('println((&five()) == null)', {'const v = f(...)': 'const w = five()\n    println(&w == null)', '&v': 'const w = five()\n    println(&w == null)'}),
    ('println((&(n + 1)) == null)', {
        '&(n + 1)': None, '+': None, 'const v = n + 1': 'const w = n + 1\n    println(&w == null)', '&v': 'const w = n + 1\n    println(&w == null)', '&': None}),
    ('c = 2', {'mut': (('const c: i64', 'mut c: i64'), 'c = 2'), 'const': None}),
    ('for i in 0 .. 3\n        i = 2\n    end', {
        'for mut i': None, 'mut': 'mut last: i64 = 0\n    for i in 0 .. 3\n        last = i\n    end\n    println(last)'}),
    ('n == 3', {'==': None, '=': 'n = 3'}),
    ('n', {'x = ...': 'n = 2', 'const x = ...': 'const w = n\n    println(w)', '=': 'n = 2'}),
    ('break', {'break': None, 'return': 'return'}),
    ('println(five)', {'fn(...) -> R': None, 'five(...)': 'println(five())'}),
    ('println(_)', {'_': None, 'case _ =>': arms('n', 'case 1 => println(1)', REST), '_ = f()': '_ = ping(true)'}),
    # A `match` that leaves something out, or names what isn't there.
    (arms('k', 'case Kind.A => println(1)'), {'case _ =>': arms('k', 'case Kind.A => println(1)', REST)}),
    (arms('n', 'case 1 => println(1)'), {'case _': None, 'case _ =>': arms('n', 'case 1 => println(1)', 'case _ =>'), 'null': None}),
    (arms('p', 'case null => println(1)'), {
        'case _': None, 'if': None, 'if p == null … end': 'if p == null println(1) end', 'case _ =>': arms('p', 'case null => println(1)', 'case _ =>')}),
    (arms('at_first<i64>(&v)', 'case null => println(1)'), {
        'case _': None, 'if': None, 'if at_first<i64>(&v) == null … end': 'if at_first<i64>(&v) == null println(1) end',
        'case _ =>': arms('at_first<i64>(&v)', 'case null => println(1)', 'case _ =>')}, AT_FIRST),
    (arms('may_have(1) ?? null', 'case null => println(1)'), {
        'case _': None, 'if': None, 'if (may_have(1) ?? null) == null … end': 'if (may_have(1) ?? null) == null println(1) end',
        'case _ =>': arms('may_have(1) ?? null', 'case null => println(1)', 'case _ =>')}, AT_FIRST),
    ('const w = keep<string>(s) ?? 3', {
        'keep<string>(s)?': 'keep<string>(s)?', 'if const Error(e) = keep<string>(s) … end': 'if const Error(e) = keep<string>(s) println(e) end',
        '_ = keep<string>(s)': '_ = keep<string>(s)'}, AT_FIRST),
    (arms('get(1)', OK), {
        'PingError.No': None, 'case Error(PingError.No) =>': arms('get(1)', OK, 'case Error(PingError.No) => println(1)'),
        'case Error(e) =>': GET['match']}),
    # (A closure that gives nothing has no `return Error(e)`, whatever the function around it gives.)
    (EACH.replace('HERE', arms('get(w)', OK)), {
        'PingError.No': None, 'case Error(PingError.No) =>': EACH.replace('HERE', arms('get(w)', OK, 'case Error(PingError.No) => println(1)')),
        'case Error(e) =>': EACH.replace('HERE', arms('get(w)', OK, 'case Error(e) => println(e)'))}, IN_RESULT),
    (arms('get(1)', OK), {
        'PingError.No': None, 'case Error(PingError.No) =>': arms('get(1)', OK, 'case Error(PingError.No) => println(1)'),
        'case Error(e) =>': GET['match'], 'return Error(e)': arms('get(1)', OK, 'case Error(e) => return Error(e)')}, IN_RESULT),
    (arms('get(1)', OK, 'case Err(e) => println(e)', FAILED), {
        '_': None, 'Error': None, 'Err': None, 'case Error(<binding>) =>': GET['match']}),
    (arms('get(1)', 'case Some(w) => println(w)', OK, FAILED), {'_': None, 'Result': None, 'Some': None, 'case Ok(<binding>) =>': GET['match']}),
    (arms('get(1)', OK, 'case None => println(1)', FAILED), {'_': None, 'Result': None, 'None': None, 'case Error(<binding>) =>': GET['match']}),
    (arms('shape', 'case Dot(d) => println(d)', REST), {
        '<Type>.<Member>': None, 'case Shape.Dot(<binding>) =>': arms('shape', 'case Shape.Dot(d) => println(d)', REST)}),
    # What goes by another name here.
    ('mut d = Door.new()\n    d.open()', {
        'state': None, 'mut t = Door { state: Door.<FirstState> }': 'mut d = Door { state: Door.Closed }\n    d.open()?'}),
    # A state that a machine's own text names: the statement is right, and the declaration is mended.
    ('println(1)', {
        'Door_Closed': None, 'door.Closed': (('door.Door_Closed', 'door.Closed'), 'println(1)'),
        'door.Open': (('door.Door_Closed', 'door.Open'), 'println(1)')}, PAIR.replace('door.Closed', 'door.Door_Closed')),
    ('println(1)', {'door.Closed': (('door.Clsed', 'door.Closed'), 'println(1)')}, PAIR.replace('door.Closed', 'door.Clsed')),
    ('println(v.len())', {'s.length': 'println(s.length)', 'v.length': 'println(v.length)'}),
    ('println(v.get(0))', {'v[i]': 'println(v[0])', 'v.at(i)': 'println(v.at(0) ?? 1)', 'Result': None, '.get(i)': None}),
    ('const w = Spot(1)\n    println(w.n)', {'Spot { field: value }': 'const w = Spot { n: 1 }\n    println(w.n)'}),
    ('println(v.map(fn(w: i64) println(w) end).length)', {
        'U': None, 'return': 'println(v.map(fn(w: i64) return w end).length)', 'fn(x) -> i64': 'println(v.map(fn(w: i64) -> i64 return w end).length)',
        'for i in 0 .. v.length': 'for i in 0 .. v.length\n        println(v[i])\n    end'}),
    ('println(v.iter().map(fn(w: i64) println(w) end).collect().length)', {
        'collect()': None, 'map': None, '.length': None, 'const x: T = ...': None, '.for_each(f)': 'v.iter().for_each(fn(w: i64) println(w + 1) end)',
        '.map(f).collect()': None, 'return': 'println(v.iter().map(fn(w: i64) return w end).collect().length)'}),
    ('const i: i64 = x\n    println(i)', {
        'const x: i64 = 1.5': None, 'const x: u8 = 300.9': None, 'toInt_f64(x)': 'println(toInt_f64(x)?)', 'Result<i64>': None,
        '?': 'println(toInt_f64(x)?)', '??': 'println(toInt_f64(x) ?? 0)'}),
    ('const i: i64 = s\n    println(i)', {
        's.toInt()': 'println(s.toInt()?)', 'Result<i64>': None, '?': 'println(s.toInt()?)', '??': 'println(s.toInt() ?? 0)'}),
]

if refusal('println(1)'):
    sys.exit('FAIL: the program without a wrong statement is refused:\n' + refusal('println(1)')[:400])
failed, read, followed = 0, [], {}


def fail(text):
    global failed
    failed += 1
    print('FAIL: ' + text)


for statement, forms, *around in ROWS:
    decls = around[0] if around else DECLS
    said = refusal(statement, decls)
    shown = statement.split('\n')[0]
    if not said:
        fail(f'`{shown}` is accepted')
        continue
    read.append(said)
    quoted = set(re.findall(r'`([^`\n]+)`', said))
    for q in sorted(quoted - set(forms)):
        fail(f'the text for `{shown}` has `{q}`, and its row does not say how to follow it:\n    {said[:600]}')
    for q in sorted(set(forms) - quoted):
        fail(f'the text for `{shown}` no longer has `{q}`:\n    {said[:600]}')
    for q in sorted(quoted & set(forms)):
        if forms[q] is None:
            continue
        (old, new), form = forms[q] if isinstance(forms[q], tuple) else (('', ''), forms[q])
        followed.setdefault(decls.replace(old, new) if old else decls, {}).setdefault(form, f'`{shown}` is told `{q}`')
# The forms of one program are compiled together, each in a block of its own, and one by one only where that is refused.
for decls, forms in followed.items():
    if not refusal('\n    '.join(f'if n > 0\n    {form}\n    end' for form in forms), decls):
        continue
    alone = {form: refusal(form, decls) for form in forms}
    for form, answer in alone.items():
        if answer:
            fail(f'{forms[form]}, and `{form}` is refused:\n    {answer[:400]}')
    if not any(alone.values()):
        fail(f'{len(forms)} forms compile one by one and not together, so one disturbs another: give it a program of its own (the third part of a row)')

# The hints of src/ that have something in backticks, each by its longest text between two values: what a line
# puts in a hint, every text of a function that is named for the fix or the hint it writes, and the hint that a
# call hands over, its last argument, on however many lines: nothing there has to say that it is one.
TAKES_A_HINT = re.compile(r'\b(?:CodeGen_(?:error(?:_as_is)?|tell)|\w+_with_fix)\(')
NAMED = re.compile(r'\bexpl\b|hint|Hint')
TEXT = re.compile(r'"((?:[^"\\]|\\.)*)"')


def handed_over(text, start):
    """Where the last argument of the call whose `(` ends at @start begins and ends."""
    depth, first = 0, start
    for token in re.compile(r'"(?:[^"\\]|\\.)*"|//[^\n]*|[(,)]').finditer(text, start):
        if token[0] == ')' and depth == 0:
            return first, token.start()
        depth += (token[0] == '(') - (token[0] == ')')
        if token[0] == ',' and depth == 0:
            first = token.end()
    sys.exit('FAIL: a call that is never closed: ' + text[start - 40:start])


hints, unread = [], []
for path in sorted(glob.glob(REPO + '/src/*.blz')):
    source, inside, at, read_at = open(path).read(), '', 0, {}
    for line in source.split('\n'):
        code = line.strip()
        begin, at = at, at + len(line) + 1
        if re.match(r'(pub )?(generic )?fn ', line):
            inside = line.split('(')[0]
            continue
        if code.startswith(('//', 'purpose:', 'why:')):
            continue
        if NAMED.search(code) or re.search('_with_fix', code + re.sub('_fix', '_with_fix', inside)) or NAMED.search(inside):
            read_at.update((begin + text.start(), text[1]) for text in TEXT.finditer(line))
        for call in TAKES_A_HINT.finditer(line):
            first, end = handed_over(source, begin + call.end())
            read_at.update((first + text.start(), text[1]) for text in TEXT.finditer(source[first:end]))
            # What is in it beside its texts is written elsewhere, and is read there where its name says what it is.
            beside = re.sub(r'\b\w+\.arena\b|\barena\b|\.concat\b', '', TEXT.sub(' ', re.sub(r'\bf(?=")', '', source[first:end])))
            if any(not NAMED.search(name) for name in re.findall(r'[A-Za-z_][\w.\[\]]*', beside)):
                unread.append(f'{path.split("/")[-1]}:{source.count(chr(10), 0, first) + 1}')
    for start, text in sorted(read_at.items()):
        if '`' in text and not re.match(r'[A-Z]\w*: ', text):
            plain = text.replace('\\"', '"').replace('\\\\', '\\')
            part = max(re.split(r'\{[^{}]*\}|\\n', plain), key=len).strip()
            if len(part) >= 12:
                hints.append((f'{path.split("/")[-1]}:{source.count(chr(10), 0, start) + 1}', part))
ours = [where for where in unread if where.startswith('codegen')]
if ours:
    fail('the hint that is handed over here is not written here, so this test does not read it: hold it in a local named for a hint (`hint`). ' + ' '.join(ours))
if len(unread) != NOT_READ and not ours:
    fail(f'{len(unread)} hints of src/ are handed over by a name that does not say it is one, and {NOT_READ} were: call the new one `hint`, or write {len(unread)} '
         'as NOT_READ in test/api_test_hints_followed.sh, and in docs/ai/ROADMAP.md at DEBT(hints-not-followed), where they are fewer. All of them:\n    ' + ' '.join(unread))
whole = ' '.join(' '.join(said.split()) for said in read)
left = [where for where, part in hints if ' '.join(part.split()) not in whole]
if len(left) < NOT_FOLLOWED:
    fail(f'{len(left)} hints of src/ with a form in backticks have no row, fewer than the {NOT_FOLLOWED} of before: write {len(left)} as NOT_FOLLOWED in '
         'test/api_test_hints_followed.sh, and in docs/ai/ROADMAP.md at DEBT(hints-not-followed)')
if len(left) > NOT_FOLLOWED:
    fail(f'{len(left)} hints of src/ with a form in backticks have no row, and {NOT_FOLLOWED} had none. Add to ROWS in test/api_test_hints_followed.sh, for the new one: '
         '(\'the statement that is refused\', {\'each text in backticks\': \'the statement that follows it\', or None for a name}). All without one:\n    ' + ' '.join(left))
if failed:
    sys.exit(1)
print(f'ok: {len(ROWS)} refusals, {sum(map(len, followed.values()))} different forms that they name, and each compiles; {len(left)} of {len(hints)} hints have no row yet')
ASK
python3 ask.py "$BLITZC" "$REPO" || exit 1
