#!/usr/bin/env bash
# What E_ARG_TYPE and E_INT_CONVERT say to write compiles where it is written (#2253).
#
# Every pair of the types below is a call that gives one where the other is declared. The forms that the
# diagnostics name are then written in place of the arguments, all of them in one program, which must compile.
# `wrapping(k)` for an enum was E_OVF_NOOP, `String.fromInt(arena, x)` for a float E_ARG_TYPE, and the i64 of
# `s.toInt()` E_INT_CONVERT in a narrower slot: each sent its author to a second error.
#
# An advice that this file doesn't know how to follow fails it, so a new text brings its line here.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_advice.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
cat > ask.py <<'ASK'
import re, subprocess, sys

COMPILER = sys.argv[1]
# A type, and a value of it: a binding's name with what makes it, or a literal.
VALUES = {
    'i8': ('a_i8', '7'), 'u8': ('a_u8', '7'), 'i16': ('a_i16', '7'), 'u16': ('a_u16', '7'),
    'i32': ('a_i32', '7'), 'u32': ('a_u32', '7'), 'i64': ('a_i64', '300'), 'u64': ('a_u64', '7'),
    'char': ('a_char', '99'), 'f64': ('a_f64', '2.0'), 'f32': ('a_f32', '2.0'),
    'bool': ('a_bool', 'true'), 'string': ('a_str', '"12"'), 'Kind': ('a_kind', 'Kind.B'),
    'Spot': ('a_spot', 'Spot { n: 1 }'), '*Spot': ('a_pspot', 'alloc Spot { n: 1 }'),
    'Area': ('a_area', 'Area { n: 1 }'), '*Area': ('a_parea', 'alloc Area { n: 1 }'),
    'Vec<i64>': ('a_vi', 'Vec.new(ambient, 1)'), 'Vec<string>': ('a_vs', 'Vec.new(ambient, 1)'),
    '*Vec<i64>': ('a_pvi', '&a_vi'), '*Vec<string>': ('a_pvs', '&a_vs'),
    'Result<i64>': ('a_ri', 'Ok(1)'), 'Result<string>': ('a_rs', 'Ok("a")'),
    'ptr': ('a_ptr', 'a_pspot'), '*Arena': ('a_arena', 'ambient'),
}
LITERALS = {'null': 'null', 'a number': '3', 'a float': '1.5', 'an address': '&a_spot'}
DECLS = '''import "std/math.blz"
enum Kind
    A
    B
end
struct Spot
    n: i64
end
struct Area
    n: i64
end
'''


def slot_fn(t):
    return 'take_' + re.sub('_+', '_', re.sub(r'\W', '_', t.replace('*', 'p'))).strip('_')


def program(calls):
    """The program of @calls, pairs of a slot's type and an argument, and the line of each."""
    lines = DECLS.split('\n')[:-1]
    for t in VALUES:
        lines += [f'fn {slot_fn(t)}(x: {t})', '    println("in")', 'end']
    lines.append('fn main()')
    lines += [f'    mut {name}: {t} = {made}' for t, (name, made) in VALUES.items()]
    at = {}
    for i, (slot, arg) in enumerate(calls):
        lines.append(f'    {slot_fn(slot)}({arg})')
        at[len(lines)] = i
    return '\n'.join(lines + ['end', '']), at


def refused(calls):
    """{index of a call: [(code, message and hint)]}"""
    text, at = program(calls)
    open('p.blz', 'w').write(text)
    p = subprocess.run([COMPILER, 'run', 'p.blz', 'p.c'], capture_output=True, text=True)
    out = re.sub(r'\x1b\[[0-9;]*m', '', p.stdout + p.stderr)
    found = {}
    for line, code, rest in re.findall(r'Error at \S+?:(\d+): (\w+): ([^\n]*(?:\n  hint:[^\n]*)?)', out):
        if int(line) not in at:
            sys.exit(f'FAIL: the program itself is refused at line {line}: {code}: {rest[:200]}')
        found.setdefault(at[int(line)], []).append((code, rest))
    if p.returncode and not found:
        sys.exit('FAIL: the compiler said no and named no line: ' + out[-300:])
    return found


# What a text says to write for the argument `a` of a slot of type `t`. The first text that is in the message
# is the one that is followed.
def default(t):
    return {'f64': '0.0', 'f32': '0.0', 'string': '""'}.get(t, '0')


def second_step(text, made, t):
    return f'checked({made} ?? 0) ?? 0' if 'That i64 goes into the slot by `checked(n)`' in text else f'{made} ?? 0'


def taken(a, t, m):
    """The value of the Result `a`, and what the rest of the text says to do with it."""
    held = next(kind for kind, (name, _) in VALUES.items() if name == a)[len('Result<'):-1]
    value = f'({a} ?? {default(held)})'
    rest = m.split('The value is then', 1)
    if len(rest) == 1:
        return [value]
    if 'by `checked(n)`' in rest[1] and '.toInt()' not in rest[1]:
        return [f'checked({value}) ?? 0']
    # Where no conversion is told, the text only says that the two types differ.
    forms = next((forms for sign, forms in ADVICE if sign in rest[1]), None)
    return forms(value, t, rest[1]) if forms else []


ADVICE = [
    ('is a value OR an error', taken),
    ('Say which conversion you mean: `checked(', lambda a, t, m: [f'checked({a}) ?? 0', f'wrapping({a})']),
    ('an integer may be none of them.', lambda a, t, m: [f'checked({a}) ?? Kind.A']),
    ('whose values are its members. None is', None),
    ('`s.toInt()`', lambda a, t, m: [second_step(m, f'{a}.toInt()', t)]),
    ('`s.toFloat()`', lambda a, t, m: [f'{a}.toFloat() ?? 0.0']),
    ('`f"{n}"`', lambda a, t, m: ['f"{' + a + '}"']),
    ('`String.fromFloat(arena, x)`', lambda a, t, m: [f'String.fromFloat(ambient, {a})']),
    ('`String.fromInt(arena, n)`', lambda a, t, m: [f'String.fromInt(ambient, {a})']),
    ('`toInt_f64(x)`', lambda a, t, m: [second_step(m, f'toInt_f64({a})', t)]),
    ('`n != 0`', lambda a, t, m: [f'{a} != 0']),
    ('`p != null`', lambda a, t, m: [f'{a} != null']),
    ('`r.ok`', lambda a, t, m: [f'{a}.ok']),
    ('Pass its address (`&x`)', lambda a, t, m: [f'&{a}']),
    ('Pass the value itself', lambda a, t, m: [a[1:] if a.startswith('&') else f'*{a}']),
    # These name another argument or another declaration, and no form of this one.
    ('Two instantiations of the generic', None),
    ('Pass a value of the declared type', None),
    ('A pointer meets a pointer slot only when', None),
    ('Blitz does not convert between strings, booleans, and numbers', None),
]

calls = [(slot, arg) for arg in [name for name, _ in VALUES.values()] + list(LITERALS.values()) for slot in VALUES]
first = refused(calls)
follow, whence, seen = [], [], set()
for i, found in sorted(first.items()):
    slot, arg = calls[i]
    for code, text in found:
        if code not in ('E_ARG_TYPE', 'E_INT_CONVERT'):
            continue
        k = next((k for k, (sign, _) in enumerate(ADVICE) if sign in text), None)
        if k is None:
            sys.exit(f'FAIL: this file does not know how to follow the advice for `{arg}` into `{slot}`:\n{code}: {text}')
        seen.add(k)
        for form in ADVICE[k][1](arg, slot, text) if ADVICE[k][1] else []:
            follow.append((slot, form))
            whence.append(f'{code} for `{arg}` into `{slot}` says `{form}`')
bad = refused(follow)
for i, found in sorted(bad.items()):
    print(f'FAIL: {whence[i]}, and that is {found[0][0]}: {found[0][1][:160]}')
if bad:
    sys.exit(1)
idle = [ADVICE[k][0] for k in range(len(ADVICE)) if k not in seen]
if idle:
    sys.exit('FAIL: no pair of types brings the advice ' + ', '.join(idle))
print(f'ok: {len(calls)} pairs, {len(first)} refused, {len(follow)} forms that a message names, and each compiles')
ASK
python3 ask.py "$BLITZC" || exit 1

# An integer into a machine's state, whatever is written around it, is refused once and by one text: a second
# finding beside it, that a form governs nothing, sends its author the wrong way. (A `rejects` block can't count.)
cat > once.py <<'ASK'
import re, subprocess, sys

INTO = ['7', 'ONE', '1 + 1', 'n', 'u', 'n + 1', 'checked(7)?', 'checked(ONE)?', 'checked(n)?', 'checked(u)?', 'checked(n + 1)?',
        'checked(n) ?? Door.Off', 'checked(u) ?? Door.Off', 'wrapping(7)', 'wrapping(ONE)', 'wrapping(n)', 'wrapping(u)', 'wrapping(n + 1)',
        'got(n) ?? 0', 'got(n) ?? Door.Off', 'p?.state ?? 0', 'p?.state ?? n']
SLOTS = ['d = Door { state: @ }', 's = @']
lines = [slot.replace('@', it) for slot in SLOTS for it in INTO]
head = '''const ONE: i64 = 1
machine Door
    state Open
    state Off terminal
    on close: Open -> Off
end
fn got(n: i64) -> Result<i64>
    return checked(n + 1)
end
fn work(n: i64, u: u64, p: *Door) -> Result<bool>
    mut d = Door { state: Door.Open }
    mut s = d.state
    s = p?.state ?? Door.Off
'''
open('once.blz', 'w').write(head + ''.join(f'    {l}\n' for l in lines) + '    return Ok(s == d.state)\nend\nfn main()\n    println(work(1, 1, null) ?? false)\nend\n')
r = subprocess.run([sys.argv[1], 'run', 'once.blz', 'once.c'], capture_output=True, text=True)
said = {}
for at, code in re.findall(r'once\.blz:(\d+): (\w+)', re.sub(r'\x1b\[[0-9;]*m', '', r.stdout + r.stderr)):
    said.setdefault(int(at) - head.count('\n') - 1, []).append(code)
bad = [f'`{l}` is told {said.get(i, "nothing")}' for i, l in enumerate(lines) if said.get(i) != ['E_INT_CONVERT']]
bad += [f'a line that is right is told {c}' for i, c in said.items() if not 0 <= i < len(lines)]
if bad:
    sys.exit('FAIL: an integer into a state is E_INT_CONVERT, once: ' + '\n    '.join(bad))
print(f'ok: {len(lines)} integers into a state, each refused once')
ASK
python3 once.py "$BLITZC" || exit 1
