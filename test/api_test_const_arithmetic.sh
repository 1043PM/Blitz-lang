#!/usr/bin/env bash
# What a top-level `const` is folded to is the exact result, or it is refused (#2055).
#
# Each pair of integer types, at their ends and between, with each operator, and each untyped number against
# each: Python's integers say what the result is and whether the type that the operands meet in holds the
# operands and the result. A constant that is accepted prints that result, one that the type doesn't hold is
# refused, and each is told once. So for `-` before one of them: `-Z` of a zero was refused as -0. `OFF >= LEN`, of an i64 of -5 and a u64 of 10, folded to true.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_const.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
cd "$TMP" || exit 1
cat > grid.py <<'GRID'
import itertools, re, subprocess, sys
from collections import Counter

COMPILER = sys.argv[1]
WIDTH = {f'{sign}{n}': n for sign in 'iu' for n in (8, 16, 32, 64)}
ORDER = ('<', '<=', '>', '>=', '==', '!=')


def low(t): return 0 if t[0] == 'u' else -(1 << WIDTH[t] - 1)
def high(t): return (1 << WIDTH[t] - (t[0] == 'i')) - 1
def fits(v, t): return low(t) <= v <= high(t)


def meet(a, b):
    """The type that two operands are computed in: the wider, and the unsigned one of two as wide."""
    if WIDTH[a] != WIDTH[b]:
        return a if WIDTH[a] > WIDTH[b] else b
    return a if a[0] == 'u' else b


def divide(a, b):
    q = abs(a) // abs(b)
    return q if (a < 0) == (b < 0) else -q


def exact(op, a, b):
    """The result, or None where there is none."""
    if op in ('/', '%') and b == 0 or op in ('<<', '>>') and not 0 <= b < 64:
        return None
    return {'+': lambda: a + b, '-': lambda: a - b, '*': lambda: a * b, '/': lambda: divide(a, b), '%': lambda: a - b * divide(a, b), '&': lambda: a & b,
            '|': lambda: a | b, '^': lambda: a ^ b, '<<': lambda: a << b, '>>': lambda: a >> b, '<': lambda: a < b, '<=': lambda: a <= b, '>': lambda: a > b,
            'neg': lambda: -a, '>=': lambda: a >= b, '==': lambda: a == b, '!=': lambda: a != b}[op]()


OPS = ('+', '-', '*', '/', '%', '&', '|', '^', '<<', '>>') + ORDER


def due(op, ta, a, tb, b, declared):
    """'exact', 'refused', or 'either' where two untyped numbers have no type that holds both."""
    r = exact(op, a, b)
    if op == 'neg':
        within = declared or ta
        return 'exact' if fits(r, within) and fits(r, ta) else 'refused'
    if r is None:
        return 'refused'
    if ta is None and tb is None:
        if min(a, b) < 0 and max(a, b) > high('i64'):
            return 'either'
        # (Two numbers of an i64 are computed there, and what leaves it on the way is refused.)
        if declared == 'u64' and fits(a, 'i64') and fits(b, 'i64') and not isinstance(r, bool) and not fits(r, 'i64'):
            return 'either'
        return 'exact' if isinstance(r, bool) or fits(r, declared or 'i64') and (r >= 0 or op != '-' or a < 0 or fits(b, 'i64')) else 'either' if fits(r, declared or 'i64') else 'refused'
    if op in ('<<', '>>'):
        within = ta or 'i64'
        if b >= WIDTH[within]:
            return 'refused'
    else:
        within = meet(ta, tb) if ta and tb else ta or tb
        if not fits(a, within) or not fits(b, within):
            return 'refused'
    return 'exact' if isinstance(r, bool) or fits(r, within) else 'refused'


def text(v):
    return '(-9223372036854775807 - 1)' if v == low('i64') else f'({v})' if v < 0 else str(v)


names = {(t, v): f'{t.upper()}_{v}'.replace('-', 'M') for t in WIDTH for v in sorted({low(t), high(t), 3, -5 if t[0] == 'i' else 200}) if fits(v, t)}
decls = [f'const {n}: {t} = {text(v)}' for (t, v), n in names.items()]
cases = [(op, ta, a, tb, b, None) for (ta, a), (tb, b) in itertools.product(names, names) for op in OPS]
for (t, v), k, op in itertools.product(names, (-1, 3, 300, 1 << 63), OPS):
    cases += [(op, t, v, None, k, None), (op, None, k, t, v, None)]
UNTYPED = (low('i64'), -3, 0, 2, high('i64'), 1 << 63, high('u64'))
cases += [(op, None, a, None, b, d) for a, b, op, d in itertools.product(UNTYPED, UNTYPED, OPS, (None, 'u64', 'i64')) if d is None or op not in ORDER]


for (t, v), d in itertools.product(names, (None, *WIDTH)):
    cases.append(('neg', t, v, t, v, d))


def written(c):
    op, ta, a, tb, b, _ = c
    if op == 'neg':
        return f'-{names[ta, a]}'
    return f'{names[ta, a] if ta else text(a)} {op} {names[tb, b] if tb else text(b)}'


def line(i, c):
    return f'const R{i}{": " + c[5] if c[5] else ""} = {written(c)}'


def compiled(lines, body):
    open('g.blz', 'w').write('\n'.join(lines) + '\nfn main()\n' + '\n'.join(body) + '\nend\n')
    p = subprocess.run([COMPILER, 'run', 'g.blz', 'g.c'], capture_output=True, text=True)
    return p.returncode, re.sub(r'\x1b\[[0-9;]*m', '', p.stdout + p.stderr)


seen, bad = Counter(), []
for at in range(0, len(cases), 3000):
    part, told = cases[at:at + 3000], {}
    _, out = compiled(decls + [line(i, c) for i, c in enumerate(part)], ['    println(0)'])
    for n, what in re.findall(r'g\.blz:(\d+): (.*)', out):
        told.setdefault(int(n) - len(decls) - 1, []).append(what)
    right = [i for i in range(len(part)) if i not in told]
    failed, out = compiled(decls + [line(i, part[i]) for i in right], [f'    println(R{i})' for i in right])
    if failed:
        sys.exit('FAIL: the constants that were accepted are refused without the others:\n' + out[:800])
    subprocess.run(['bash', '-c', f'gcc {sys.argv[2]} -w -O0 -I"$BLITZ_HOME/lib" g.c -o g -lm -lpthread'], check=True)
    printed = dict(zip(right, subprocess.run(['./g'], capture_output=True, text=True, check=True).stdout.split('\n')))
    for i, c in enumerate(part):
        want, r = due(*c), exact(*[c[0], c[2], c[4]])
        value = str(r).lower() if isinstance(r, bool) else str(r)
        got = 'refused' if i in told else 'exact' if printed[i] == value else 'wrong'
        seen[got] += 1
        if got == 'wrong' or want != 'either' and got != want or len(told.get(i, [])) > 1:
            bad.append(f'`{line(i, c)}` is {printed.get(i) or told[i]}, and its value is {value} ({want})')
if bad or seen['exact'] < 5000 or seen['refused'] < 3000:
    sys.exit(f'FAIL: {len(bad)} constants of {len(cases)}, {dict(seen)}:\n    ' + '\n    '.join(bad[:20]))
print(f'ok: {len(cases)} constants, {seen["exact"]} folded to their exact value and {seen["refused"]} refused, each once')
GRID
python3 grid.py "$BLITZC" "$BLZ_CSEM" || exit 1
