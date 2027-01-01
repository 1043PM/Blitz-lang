#!/usr/bin/env bash
# An integer expression of literals has one exact value, in a body as at the top level (#2055).
#
# The same expressions, nested, of the numbers at the ends of every integer type and one past them, stand in
# every place that a constant goes to: a const with no type, a slot of each type, the operand beside a value of each
# type, a side of a comparison, an argument, an f-string, a template's instance, a float's slot. Python's integers say
# the value, and the place whether it is refused: a slot and a typed operand by their type, a place
# with none where no i64 and no u64 holds it. Every refusal is the typechecker's, at the line, once. The compiler
# worked a body's out in an i64: `x < 18446744073709551615 - 1`, of a u64, was a CodegenError, and
# `5 > -9223372036854775808` was left to C, where it is false.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_const_places.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
cd "$TMP" || exit 1
cat > places.py <<'GRID'
import random, re, subprocess, sys
from collections import Counter

COMPILER, SEED, COUNT = sys.argv[1], int(sys.argv[3]), int(sys.argv[4])
WIDTH = {f'{sign}{n}': n for sign in 'iu' for n in (8, 16, 32, 64)}
ORDER = ('<', '<=', '>', '>=', '==', '!=')
OPS = ('+', '-', '*', '/', '%', '&', '|', '^', '<<', '>>')
WIDEST = 512
F32_MAX = (1 << 128) - (1 << 104)


def low(t): return 0 if t[0] == 'u' else -(1 << WIDTH[t] - 1)
def high(t): return (1 << WIDTH[t] - (t[0] == 'i')) - 1
def fits(v, t): return low(t) <= v <= high(t)
def held(v): return fits(v, 'i64') or fits(v, 'u64')


EDGES = sorted({abs(v) for t in WIDTH for v in (low(t), low(t) - 1, high(t), high(t) + 1)} | {0, 1, 2, 3, 5, 7, 63, 64, 65})
COUNTS = (0, 1, 7, 8, 31, 32, 62, 63, 64, 65, 100)
pick = random.Random(SEED)


def compare(op, a, b):
    return {'<': a < b, '<=': a <= b, '>': a > b, '>=': a >= b, '==': a == b, '!=': a != b}[op]


def exact(op, a, b):
    """The value, or None where there is none."""
    if a is None or b is None or op in '/%' and b == 0:
        return None
    if op in ('<<', '>>'):
        if b < 0:
            return None
        if op == '>>':
            return a >> min(b, 2 * WIDEST)
        if a and b > WIDEST:
            return None
        b = b if a else 0
    q = abs(a) // abs(b) * (1 if (a < 0) == (b < 0) else -1) if op in '/%' else 0
    v = {'+': a + b, '-': a - b, '*': a * b, '/': q, '%': a - b * q, '&': a & b, '|': a | b, '^': a ^ b, '<<': a << b if op == '<<' else 0, '>>': 0}[op]
    return v if abs(v) < 1 << WIDEST else None


def expression(depth):
    """An expression's text and its value."""
    if depth == 0 or pick.random() < 0.2:
        v = pick.choice(EDGES)
        return (f'(-{v})', -v) if pick.random() < 0.3 else (str(v), v)
    if pick.random() < 0.1:
        t, v = expression(depth - 1)
        return f'(-{t})', None if v is None else -v
    op = pick.choice(OPS)
    (lt, l), (rt, r) = expression(depth - 1), expression(pick.choice((0, 0, depth - 1)))
    if op in ('<<', '>>') and pick.random() < 0.9:
        r = pick.choice(COUNTS)
        rt = pick.choice((str(r), f'BY_{r}'))
    return f'({lt} {op} {rt})', exact(op, l, r)


def real(v): return f'({v or 0}.0)'
def shown(v): return str(v).lower() if isinstance(v, bool) else str(v)


# Each place: the line at the top level or in the body, and what it prints or that it is refused.
HEAD = ['generic fn beside<T>(x: T, y: T) -> bool', '    return x == y', 'end']
SIDES = {t: sorted({low(t), high(t), 3}) for t in WIDTH}
NAMES = {(t, v): f'{t.upper()}_{v}'.replace('-', 'M') for t in WIDTH for v in SIDES[t]}


def places(i, text, v):
    t = pick.choice(list(WIDTH))
    x = pick.choice(SIDES[t])
    op, bits = pick.choice(ORDER), pick.choice(('&', '|', '^'))
    there = v is not None
    yield 'top', 'no type', f'const A_{i} = {text}', f'A_{i}', there and held(v), v
    yield 'top', f'slot {t}', f'const B_{i}: {t} = {text}', f'B_{i}', there and fits(v, t), v
    yield 'top', f'operand {t}', f'const C_{i} = {NAMES[t, x]} {op} {text}', f'C_{i}', there and fits(v, t), there and compare(op, x, v)
    yield 'top', f'operand {t}', f'const D_{i} = {text} {bits} {NAMES[t, x]}', f'D_{i}', there and fits(v, t), there and exact(bits, v, x)
    yield 'body', 'no type', f'const a_{i} = {text}', f'a_{i}', there and held(v), v
    yield 'body', f'slot {t}', f'const b_{i}: {t} = {text}', f'b_{i}', there and fits(v, t), v
    yield 'body', f'operand {t}', f'const c_{i} = v_{NAMES[t, x]} {op} {text}', f'c_{i}', there and fits(v, t), there and compare(op, x, v)
    yield 'body', f'operand {t}', f'const d_{i} = {text} {bits} v_{NAMES[t, x]}', f'd_{i}', there and fits(v, t), there and exact(bits, v, x)
    yield 'body', 'argument', f'mut e_{i} = "."', text, there and held(v), v
    yield 'body', 'text', f'mut g_{i} = "."', f'f"{{{text}}}"', there and held(v), v
    yield 'body', 'text', f'mut p_{i} = "."', f'f"{{{text}:<1}}"', there and held(v), v
    yield 'body', f'instance {t}', f'const f_{i} = beside<{t}>(v_{NAMES[t, x]}, {text})', f'f_{i}', there and fits(v, t), there and x == v
    wide, w = expression(2)
    yield 'top', 'two', f'const H_{i} = {text} {op} {wide}', f'H_{i}', there and w is not None, there and w is not None and compare(op, v, w)
    yield 'body', 'two', f'const h_{i} = {text} {op} {wide}', f'h_{i}', there and w is not None, there and w is not None and compare(op, v, w)
    yield 'top', 'slot f64', f'const K_{i}: f64 = {text}', f'K_{i} == {real(v)}', there, True
    yield 'body', 'slot f64', f'const k_{i}: f64 = {text}', f'k_{i} == {real(v)}', there, True
    yield 'top', 'operand f64', f'const L_{i}: f64 = 0.5 + {text}', f'L_{i} == {real(v)} + 0.5', there, True
    yield 'body', 'operand f64', f'const l_{i}: f64 = {text} + 0.5', f'l_{i} == {real(v)} + 0.5', there, True
    narrow = there and abs(v) <= F32_MAX
    yield 'top', 'slot f32', f'const M_{i}: f32 = {text}', f'M_{i} == {real(v if narrow else 0)}', narrow, True
    yield 'body', 'slot f32', f'const m_{i}: f32 = {text}', f'm_{i} == {real(v if narrow else 0)}', narrow, True


def program(part, told):
    """The program of the cases that are not in @told, with the case that each line is of."""
    top, body, of = [], [], []
    for n, c in enumerate(part):
        if n in told:
            continue
        where, place, line, name = c[:4]
        if place in ('argument', 'text'):
            line, name = f'println({name})', None
        (top if where == 'top' else body).append((line, n))
    lines = HEAD + [f'const {n}: {t} = {"(-9223372036854775807 - 1)" if v == low("i64") else v}' for (t, v), n in NAMES.items()]
    lines += [f'const BY_{n}: u8 = {n}' for n in COUNTS]
    of = [None] * len(lines)
    for line, n in top:
        lines.append(line), of.append(n)
    lines.append('fn main()'), of.append(None)
    for (t, v), n in NAMES.items():
        lines.append(f'    mut v_{n}: {t} = {n}'), of.append(None)
    for line, n in body:
        lines.append('    ' + line), of.append(n)
        if line.startswith('println'):
            continue
        name = part[n][3]
        lines.append(f'    println({name})'), of.append(None)
    for line, n in top:
        lines.append(f'    println({part[n][3]})'), of.append(None)
    lines.append('end'), of.append(None)
    return lines, of, [n for _, n in body] + [n for _, n in top]


def compiled(lines):
    open('g.blz', 'w').write('\n'.join(lines) + '\n')
    p = subprocess.run([COMPILER, 'run', 'g.blz', 'g.c'], capture_output=True, text=True)
    return p.returncode, re.sub(r'\x1b\[[0-9;]*m', '', p.stdout + p.stderr)


cases = []
for i in range(COUNT):
    cases += places(i, *expression(pick.choice((0, 1, 2, 3))))
seen, bad = Counter(), []
for at in range(0, len(cases), 3000):
    part, told = cases[at:at + 3000], {}
    lines, of, _ = program(part, told)
    _, out = compiled(lines)
    for who, n, what in re.findall(r'(\w+) at g\.blz:(\d+): (.*)', out):
        told.setdefault(of[int(n) - 1], []).append(f'{who}: {what}')
    if None in told:
        sys.exit('FAIL: a line that holds no case is refused: ' + told[None][0])
    lines, of, order = program(part, told)
    failed, out = compiled(lines)
    if failed:
        sys.exit('FAIL: what was accepted is refused without the rest:\n' + out[:900])
    made = subprocess.run(['bash', '-c', f'gcc {sys.argv[2]} -w -O0 -I"$BLITZ_HOME/lib" g.c -o g -lm -lpthread'], capture_output=True, text=True)
    if made.returncode:
        sys.exit('FAIL: the C does not compile:\n' + made.stderr[:900])
    ran = subprocess.run(['./g'], capture_output=True, text=True)
    printed = dict(zip(order, ran.stdout.split('\n')))
    for n, (where, place, line, name, good, v) in enumerate(part):
        errors = told.get(n, [])
        if n in told:
            got = 'refused'
            # (Two divisors of 0 in one expression are two errors.)
            ranges = [e for e in errors if 'fit' in e or 'no integer type' in e]
            right = not good and len(ranges) <= 1 and len(ranges) in (0, len(errors)) and all(e.startswith('SemanticError: E_CONST_') for e in errors)
        else:
            got = 'wrong'
            text = printed.get(n, 'nothing')
            if good and text == shown(v):
                got = 'exact'
            right = got == 'exact'
        seen[got] += 1
        seen[where, place.split(' ')[0], got] += 1
        if not right:
            bad.append(f'{where}, {place}: `{line if name[0].isalpha() else "println(" + name + ")"}` is {printed.get(n) or errors}, and its value is {shown(v)} ({"held" if good else "to refuse"})')
if bad or seen['exact'] < len(cases) // 5 or seen['refused'] < len(cases) // 5:
    sys.exit(f'FAIL: {len(bad)} of {len(cases)}, {dict(seen)}:\n    ' + '\n    '.join(bad[:20]))
print(f'ok: {len(cases)} constants in {len({k[:2] for k in seen if isinstance(k, tuple)})} places, {seen["exact"]} with their exact value and {seen["refused"]} refused, each once by the typechecker')
GRID
python3 places.py "$BLITZC" "$BLZ_CSEM" "${BLZ_CONST_SEED:-1}" "${BLZ_CONST_COUNT:-600}" || exit 1
