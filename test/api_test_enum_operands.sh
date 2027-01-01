#!/usr/bin/env bash
# A value of an enum is the number of its member in an operator, whatever the other operand is and
# wherever the enum's value is read from (#2055).
#
# The typechecker reads an enum's value as an i64 beside a number. C gives an enum with no negative member
# an unsigned type and converts the other operand to it, so `M > -1` was false and `M % -2` was 1. Each
# operator, with the enum on each side, from a top-level const, a local, a parameter, a field, an element,
# a call and through a pointer, and a machine's state, against each signed and unsigned type: Python's
# integers say the result.
# A pattern's range and a contract compare with the same operators.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_enum_operands.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
cd "$TMP" || exit 1
cat > grid.py <<'GRID'
import itertools, re, subprocess, sys

MEMBERS = {'A': 0, 'B': 1, 'C': 2}
SIGNED = {t: (-9, -2, -1, 0, 1, 2, 3) for t in ('i8', 'i16', 'i32', 'i64')}
TYPES = {**SIGNED, 'u8': (0, 1, 3), 'u16': (0, 1, 3), 'u32': (0, 1, 3)}
OPS = ('+', '-', '*', '/', '%', '&', '|', '^', '<<', '>>', '<', '<=', '>', '>=', '==', '!=')
FROM = {'a const': 'TOP_{}', 'a local': 'local_{}', 'a parameter': 'param_{}', 'a field': 'held.{}', 'an element': 'all[{n}]', 'a call': 'give({n})',
        'a pointer': '(*at_{})', 'a member': 'K.{}', "a machine's state": 'door_{}.state'}


def value(op, a, b):
    """The exact result, or None where there is none."""
    if op in ('/', '%') and b == 0 or op in ('<<', '>>') and b < 0:
        return None
    q = abs(a) // abs(b) * (1 if (a < 0) == (b < 0) else -1) if b else 0
    return {'+': a + b, '-': a - b, '*': a * b, '/': q, '%': a - b * q, '&': a & b, '|': a | b, '^': a ^ b, '<<': a << max(b, 0), '>>': a >> max(b, 0),
            '<': a < b, '<=': a <= b, '>': a > b, '>=': a >= b, '==': a == b, '!=': a != b}[op]


def number(t, v): return f'{t}_{v}'.replace('-', 'm')


cases = []
for (whence, spelt), (m, k), t in itertools.product(FROM.items(), MEMBERS.items(), TYPES):
    e = spelt.format(m, n=k) if '{n}' in spelt else spelt.format(m)
    for v, op in itertools.product(TYPES[t], OPS):
        if op in ('<<', '>>') and v < 0:
            continue
        cases.append((f'{e} {op} {number(t, v)}', value(op, k, v), whence))
        cases.append((f'{number(t, v)} {op} {e}', value(op, v, k), whence))
    cases += [(f'{e} {op} ({v})', value(op, k, v), whence) for v, op in itertools.product((-9, -1), OPS) if op not in ('<<', '>>')]
cases = [c for c in cases if c[1] is not None]
cases = list(dict.fromkeys(cases))
for t, v in ((t, v) for t in SIGNED for v in TYPES[t]):
    cases.append((f'in_range_{t}({number(t, v)})', -9 <= v <= 1, 'a pattern'))
    if v <= 1:
        cases.append((f'below_{t}({number(t, v)}, K.B)', v < 1, 'a contract and a comparison'))
cases += [(f'-{FROM[w].format(m, n=k)}', -k, w) for w in FROM if w != 'a member' for m, k in MEMBERS.items()]

TOP = ['enum K', *(f'    {m}' for m in MEMBERS), 'end', 'struct Held', *(f'    {m}: K' for m in MEMBERS), 'end',
       'machine Door', '    state A', '    state B', '    state C terminal', '    on shut: A -> B', '    on leave: B -> C', 'end',
       *(f'const TOP_{m}: K = {k}' for m, k in MEMBERS.items()), 'fn give(n: i64) -> K', '    return checked(n) ?? K.A', 'end']
for t in SIGNED:
    TOP += [f'fn in_range_{t}(n: {t}) -> bool', '    match n', '        case (-9) ..= TOP_B => return true', '        case _ => return false', '    end', 'end',
            f'fn below_{t}(n: {t}, k: K) -> bool', '    require n - 1 < k', '    return n < k', 'end']
numbers = [(t, v) for t in TYPES for v in TYPES[t]]
params = ', '.join([f'param_{m}: K' for m in MEMBERS] + [f'at_{m}: *K' for m in MEMBERS] + [f'door_{m}: Door' for m in MEMBERS] + ['held: Held', 'all: *Vec<K>'] + [f'{number(t, v)}: {t}' for t, v in numbers])
given = ', '.join([f'K.{m}' for m in MEMBERS] + [f'&k{m}' for m in MEMBERS] + [f'Door {{ state: Door.{m} }}' for m in MEMBERS] + ['Held { A: K.A, B: K.B, C: K.C }', '&all'] + [f'({v})' for _, v in numbers])

bad, asked = [], 0
for at in range(0, len(cases), 2000):
    part = cases[at:at + 2000]
    body, calls = [], []
    for i in range(0, len(part), 100):
        body += [f'fn part{i}({params})', *(f'    mut local_{m}: K = K.A\n    local_{m} = param_{m}' for m in MEMBERS), *(f'    println({e})' for e, _, _ in part[i:i + 100]), 'end']
        calls.append(f'    part{i}({given})')
    main = ['fn main()', '    mut all: Vec<K> = Vec.new(ambient, 3)', *(f'    all.push(K.{m})\n    mut k{m}: K = K.{m}' for m in MEMBERS), *calls, 'end']
    open('g.blz', 'w').write('\n'.join(TOP + body + main) + '\n')
    p = subprocess.run([sys.argv[1], 'run', 'g.blz', 'g.c'], capture_output=True, text=True)
    if p.returncode:
        text = open('g.blz').read().split('\n')
        out = re.sub(r'\x1b\[[0-9;]*m', '', p.stdout + p.stderr)
        sys.exit('FAIL: refused:\n' + '\n'.join(f'{text[int(m[1]) - 1]}  -- {m[2][:300]}' for m in list(re.finditer(r'g\.blz:(\d+): (.*)', out))[:10]) or out[:800])
    subprocess.run(['bash', '-c', f'gcc {sys.argv[2]} -w -O0 -I"$BLITZ_HOME/lib" g.c -o g -lm -lpthread'], check=True)
    got = subprocess.run(['./g'], capture_output=True, text=True)
    for (e, want, whence), line in itertools.zip_longest(part, got.stdout.split('\n')[:len(part)], fillvalue='nothing'):
        asked += 1
        if line != str(want).lower():
            bad.append(f'`{e}`, from {whence}, prints {line}, and it is {str(want).lower()}')
    if got.returncode:
        bad.append('the program stopped: ' + got.stderr[:300])
if bad or asked < 9000:
    sys.exit(f'FAIL: {len(bad)} of {asked}:\n    ' + '\n    '.join(bad[:20]))
print(f'ok: {asked} operations with a value of an enum, from {len(FROM)} places, each exact')
GRID
python3 grid.py "$BLITZC" "$BLZ_CSEM" || exit 1
