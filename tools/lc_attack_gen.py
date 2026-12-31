#!/usr/bin/env python3
"""
THE PROGRAMS OF tools/lc_attack.py — ten families, each about one thing the lifetime model takes for granted.

WHY. tools/lc_convergence_gen.py draws what programs do with an arena and knows nothing of the model: it says how many holes
there are. A family here begins from a sentence of the model's, "a store forgets what the condition was", "C holds what
`@keeps` names", and draws the programs that a model without that sentence would accept, with everything beside it that
could hide it. It says whether the model still keeps the sentence.

  flags      a flag says whether an arena was freed, and guards a read of it: what a condition is worth after a store, a call
             by address, a closure, a sum that wraps, a turn of a loop (src/lcm_split.blz)
  sometimes  a free that happens on some paths only (a callee that returns early, `?`, a closure called no, one or many
             times, one of two arenas), and then a task, a cleanup or a read that is right only if it did, or did
             not (t); an arena destroyed, or a task started, on some paths only, and used after them (e)
  stale      one program for each function of std/ and each argument of it that leads to memory, and for each form of the
             language, with that one argument stale: what is read is read by the function, or by the form
  extern     one node through one to three bindings of C (kept and handed back, stored in a struct, in an element, in C's own
             box, made in an arena C holds), in main, in a function, in a generic, in a loop. The C is
             tools/lc_model_c/attack.h, which does at every call all that the marks let it do
  tasks      every type that may go through a Channel or a spawn, in every scene of who holds what when an arena is freed.
             A task is running at every free: it waits 50 ms before it reads, and main 12 ms before it frees
  types      several struct types that lead to each other, and functions that store by paths through them: at a call, what a path
             reaches is of the type that the path says, and nothing else is stored there or read
  member     an object that a callee makes, of six pointer members on two levels with the same names, in up to three arenas:
             main frees some of them, and reads one member
  joins      a callee makes something only where two of its arguments are one object: asked through recursions, closures and
             cleanups, and by a body that calls it with more ways of joining them than it may be read again for
  owners     the cleanup of an owner runs those of all that it holds, at any depth of containers and unions: one of them reads a text
             freed before, or leaves its own where it is read after
  files      a program of the other families in two or three files, its private names the same in each, and two modules that
             each declare one private name, only one of which is unsafe

WHAT EACH OF THE OTHERS HAS THAT THESE DON'T. tools/lc_convergence_gen.py: programs with no sentence behind them, containers,
closures and recursion mixed, and a share that can be measured. tools/lc_middle_gen.py: pointers into the middle of a value.

NOTHING HERE SAYS SAFE OR UNSAFE, but where the text of a program does (same_names): tools/lc_attack.py runs each program
that the model accepts. A program is drawn from its family, a seed and its number alone.
"""
import glob
import os
import random
import re


class Drawn:
    """One program: its files, and in how many ways its run is asked."""
    def __init__(s, name, files, inputs=0, seeds=1, runs=True, want=None, numbers=0):
        s.name, s.files = name, files      # {path: text}, the entry's is main.blz
        s.inputs = inputs                  # calls of `go` in main, for a run that stops at an earlier one (alone)
        s.seeds = seeds                    # how many C's of attack.h (LCA_SEED) it is run with
        s.runs = runs                      # False: it touches files, sockets or programs, and is judged only
        s.want = want                      # the verdict, where the program's text says it
        s.numbers = numbers                # it reads a number (A_NUMBER): a run is asked with each from 0 up to this


def every_input():
    """Calls of `go` with four counts and every value of its two flags (Drawn.inputs)."""
    return ''.join('    println(go(&o, %d, %s, %s))\n' % (n, c, d) for n in range(4) for c in ('true', 'false') for d in ('true', 'false'))


# ── flags ─────────────────────────────────────────────────────────────────────────────────────────────────────
FLAG_HEAD = '''fn sh(s: string)
    if s.count("q") > 0 println(s) end
end
fn st(f: *bool, x: bool)
    *f = x
end
fn sti(k: *i64, x: i64)
    *k = x
end
fn noopb(f: *bool)
    if *f == false println(7) end
end
fn idb(x: bool) -> bool
    return x
end
fn idi(x: i64) -> i64
    return x
end
fn rn(f: fn() -> i64) -> i64
    return f()
end
fn rs(a: *Arena)
    a.reset()
end
struct Hs
    s: string
    f: bool
    k: i64
end
'''

class Flags:
    def __init__(self, seed):
        self.R = random.Random(seed); self.n = 0
        self.kind = self.R.choice(['b', 'b', 'b', 'i', 'i', 'i', 'u', 'd', 'fb', 'fi'])
        self.up = self.R.random() < .5            # a bool: true says alive (or gone)
        self.str = self.R.choice(['s', 's', 'h.s'])
        self.two = self.R.random() < .4; self.loop = None
    def nid(self, p):
        self.n += 1; return '%s%d' % (p, self.n)
    def ind(self, L): return ['    ' + x for x in L]
    # --- the flag
    def F(self): return {'b': 'f', 'd': 'f', 'i': 'k', 'u': 'k', 'fb': 'h.f', 'fi': 'h.k'}[self.kind]
    def isb(self): return self.kind in ('b', 'd', 'fb')
    def val(self, alive):
        if self.isb(): return 'true' if alive == self.up else 'false'
        return '0' if alive else self.R.choice(['1', '1', '2', '%s + 1' % self.F()])
    def test(self, alive):
        R, f = self.R, self.F()
        if self.isb():
            v = (alive == self.up)
            if self.kind == 'd' and R.random() < .5: return ('not g' if v else 'g')
            return R.choice([f] * 3 + ['%s == true' % f]) if v else R.choice(['not ' + f] * 3 + ['%s == false' % f])
        return R.choice(['%s == 0' % f] * 2 + ['%s < 1' % f]) if alive else R.choice(['%s > 0' % f, '%s != 0' % f, '%s >= 1' % f])
    def sync(self): return ['g = not f'] if self.kind == 'd' and self.R.random() < .85 else []
    def extra(self):
        if self.loop and self.R.random() < .4: return self.R.choice(['%s == 1', '%s > 0', '%s == 0', '%s != 1']) % self.loop
        return self.R.choice(['c', 'd', 'not c', 'n > 1', 'n == 2'])
    def cond(self, alive):
        t = self.test(alive)
        if self.two and self.R.random() < .4: return self.R.choice(['%s and %s', '%s and %s', '%s or %s']) % (t, self.extra())
        return t
    # --- events
    def alloc(self): return '%s = "q".concat(&a, "w")' % self.str
    def free(self):
        R = self.R; z = R.choice(['a.reset()', 'a.reset()', 'rs(&a)']); g = ['%s = %s' % (self.F(), self.val(False))] + self.sync()
        L = R.choice([[z] + g, g + [z], [z] + g, [z]] if R.random() < .3 else [[z] + g, g + [z]])
        if R.random() < .75:
            c = self.extra()
            if R.random() < .3: c = '%s and %s' % (self.test(True), c)
            return ['if ' + c] + self.ind(L) + ['end']
        return L
    def read(self):
        L = ['sh(%s)' % self.str]; R = self.R
        if R.random() < .1: return ['if %s' % self.test(False), '    println(8)', 'else'] + self.ind(L) + ['end']
        return ['if ' + self.cond(True)] + self.ind(L) + ['end']
    def renew(self):
        L = [self.alloc(), '%s = %s' % (self.F(), self.val(True))] + self.sync()
        return ['if ' + self.R.choice([self.test(False), self.extra()])] + self.ind(L) + ['end'] if self.R.random() < .7 else L
    def touch(self):
        R, f = self.R, self.F(); al = R.random() < .5; v = self.val(al); v = v if '+' not in v else '1'; r = R.random(); L = None
        fld = self.kind in ('fb', 'fi')
        if r < .16: L = ['%s = %s' % (f, v)]
        elif r < .28: L = [('st(&%s, %s)' if self.isb() else 'sti(&%s, %s)') % (f, v)] if self.kind != 'u' and not fld else ['%s = %s' % (f, v)]
        elif r < .40: L = ['println(rn(fn() -> i64', '    %s = %s' % (f, v), '    return 1', 'end))']
        elif r < .48: L = ['w.iter().for_each(fn(x: i64)', '    %s = %s' % (f, v), 'end)']
        elif r < .51 and self.kind in 'bdi':  # a task writes it, and is joined
            e = self.nid('e'); L = ['mut %s = Arena.new(64)' % e, 'spawn(&%s) %s(&%s, %s)' % (e, 'st' if self.isb() else 'sti', f, v), '%s.destroy()' % e]
        elif r < .56: L = ['%s = %s' % (f, ('idb(%s)' if self.isb() else 'idi(%s)') % v)] if self.kind != 'u' else ['%s = %s' % (f, v)]
        elif r < .64 and self.isb(): L = ['%s = not %s' % (f, f)]
        elif r < .70 and self.isb(): L = ['%s = %s' % (f, R.choice(['c', 'd', 'n == 1', 'n > 1']))]
        elif r < .78 and self.kind == 'i': L = R.choice([['%s = 1 - %s' % (f, f)], ['%s = wrapping(%s * 4611686018427387904)' % (f, f)], ['%s = %s * 0' % (f, f)], ['%s = %s - 1' % (f, f)], ['%s = %s %% 2' % (f, f)]])
        elif r < .88 and self.kind == 'u':
            i = self.nid('t'); L = R.choice([['for %s in 0 .. %d' % (i, R.choice([255, 256, 3])), '    k = wrapping(k + 1)', 'end'], ['k = wrapping(k + %d)' % R.choice([255, 254, 1])], ['big = 256', 'k = wrapping(big)'], ['big = big + 1', 'k = wrapping(big * 256)']])
        elif r < .84:  # the test's value is read, then the flag is written
            t = self.nid('t'); L = ['const %s: bool = %s' % (t, self.test(True)), '%s = %s' % (f, v)] + self.sync() + ['if %s' % t, '    sh(%s)' % self.str, 'end']; return L
        else: L = ['if %s' % self.extra(), '    %s = %s' % (f, v), 'end']
        L += self.sync()
        if R.random() < .35: L = ['if ' + self.extra()] + self.ind(L) + ['end']
        return L
    def step(self, loop, d):
        R = self.R; r = R.random()
        if r < .22: return self.free()
        if r < .50: return self.read()
        if r < .60: return self.renew()
        if r < .86: return self.touch()
        if r < .91 and loop: return ['if %s %s end' % (R.choice([self.extra(), self.test(False), self.test(True), loop + ' == 1']), R.choice(['continue', 'break']))]
        if r < .95 and d < 1:
            i = self.nid('i'); L = []
            for _ in range(R.randint(2, 4)): L += self.step(i, d + 1)
            return ['for %s in 0 .. %s' % (i, R.choice(['2', '3', 'n']))] + self.ind(L) + ['end']
        x = self.nid('z'); return ['if ' + self.extra(), '    defer sh("lit")', '    println(9)', 'end']
    # --- themes: one fact that the split rests on each, with the general events around it
    def noise(self): return self.touch() if self.R.random() < .25 else (['if %s println(6) end' % self.test(self.R.random() < .5)] if self.R.random() < .5 else [])
    def rd(self, c): return ['if ' + c] + self.ind(['sh(%s)' % self.str]) + ['end']
    def t_count(self):
        R = self.R; self.kind = 'i'; inc = lambda: ['k = k + %d' % R.choice([1, 1, 1, 2])]; fr = ['a.reset()'] + inc()
        if R.random() < .4: fr += inc()
        i = self.nid('c'); L = R.choice([['if ' + self.extra()] + self.ind(fr) + ['end'], ['for %s in 0 .. %s' % (i, R.choice(['n', '2', '3']))] + self.ind(fr) + ['end']]) + self.noise()
        t = lambda: R.choice(['k > 1', 'k == 1', 'k == 2', 'k != 1', 'k >= 2', 'k < 2', 'k == 0', 'k > 0', 'k != 0', 'k <= 1'])
        if R.random() < .5: L += ['if %s println(5) end' % t()]
        return L + self.rd(t() if R.random() < .7 else '%s and %s' % (t(), t()))
    def t_wrap(self):
        R = self.R; self.kind = 'u'; i = self.nid('t'); a = R.choice([1, 2, 3])
        L = ['if ' + self.extra()] + self.ind(['a.reset()', 'k = k + %d' % a] + (['k = wrapping(k + %d)' % R.choice([256 - a, 256 - a, 1, 255])] if R.random() < .6 else [])) + ['end']
        if R.random() < .5: L = ['for %s in 0 .. %d' % (i, R.choice([256, 256, 255]))] + self.ind(['a.reset()', 'k = wrapping(k + 1)']) + ['end']
        return L + self.noise() + (['if k > 0 println(5) end'] if R.random() < .5 else []) + self.rd(R.choice(['k == 0', 'k == 0', 'k < 1', 'k > 0']))
    def t_conv(self):
        R = self.R; self.kind = 'i'; i = self.nid('t'); fr = R.choice([['k = 100', 'k = k + 100', 'k = k + %d' % R.choice([56, 56, 55])], ['k = k + 128', 'k = k + 128'], ['k = 127', 'k = k + 127', 'k = k + %d' % R.choice([2, 2, 1])]])
        if R.random() < .4: L = ['for %s in 0 .. %d' % (i, R.choice([256, 256, 200]))] + self.ind(['a.reset()', 'k = k + 1']) + ['end']
        else: L = ['if ' + self.extra()] + self.ind(['a.reset()'] + fr) + ['end']
        return ['mut u: u8 = 0'] + L + (['if k > 0 println(5) end'] if R.random() < .4 else []) + ['u = wrapping(k)'] + self.rd(R.choice(['u == 0', 'u == 0', 'u < 1', 'u > 0']))
    def t_after_branch(self):
        R = self.R; self.kind = 'b'; src = R.choice(['c', 'd']); g = self.nid('g')
        L = ['f = %s' % src] + self.R.choice([['if c', '    a.reset()', '    f = %s' % src, 'end'], ['if f', '    println(3)', 'else', '    a.reset()', 'end'], ['if not f', '    println(3)', 'else', '    a.reset()', 'end']])
        L += ['if f println(1) else println(2) end'] + self.noise() + ['const %s: bool = %s' % (g, R.choice(['not f', 'f', 'not f', 'f == false']))]
        return L + self.rd(R.choice([g, g, 'not ' + g, '%s and %s' % (g, R.choice(['c', 'not c']))]))
    def t_objects(self):
        R = self.R; self.kind = 'b'; z = self.nid('z'); x = self.nid('x'); y = self.nid('y'); i = self.nid('i')
        first = ['%s = %s' % (y, x), '%s = true' % z]; later = [['a.reset()'], ['%s.s = "l"' % x], ['sh(%s.s)' % y], ['h.s = "l"']]; R.shuffle(later); later = [q for l in later[:R.randint(2, 4)] for q in l]
        B = ['mut %s: *Hs = Hs.alloc(o)' % x, '%s.s = %s' % (x, R.choice(['"q".concat(&a, "x")', '"q".concat(&a, "x")', '"l"']))]
        B += ['if not %s' % z] + self.ind(first) + ['else'] + self.ind(later) + ['end']
        if R.random() < .6: B += ['if %s println(4) end' % R.choice([z, 'not ' + z])]
        L = ['mut %s: bool = false' % z, 'mut %s: *Hs = null' % y, 'for %s in 0 .. 3' % i] + self.ind(B) + ['end']
        return L + (['if %s != null and %s sh(%s.s) end' % (y, z, y)] if R.random() < .4 else [])
    def text(self):
        R = self.R; L = []; loop = None
        th = R.random(); theme = None
        for q, m in ((.10, self.t_count), (.20, self.t_wrap), (.30, self.t_conv), (.42, self.t_after_branch), (.55, self.t_objects)):
            if th < q: theme = m; break
        if theme:
            L = theme(); return self.wrap(L)
        if R.random() < .5: loop = self.loop = 'j'
        L += self.free() if R.random() < .6 or not loop else self.read()
        for _ in range(R.randint(1, 4)): L += self.step(loop, 0)
        L += self.read(); self.loop = None
        if loop:
            if R.random() < .3: L += self.free()
            L = ['for j in 0 .. %s' % R.choice(['2', '3', 'n + 1'])] + self.ind(L) + ['end']
            if R.random() < .4: L += self.read()
        return self.wrap(L)
    def wrap(self, L):
        R = self.R
        a0 = 'true' if self.up else 'false'
        pre = ['mut a = Arena.new(256)', 'defer a.destroy()', 'mut h = Hs { s: "q", f: %s, k: 0 }' % a0, 'mut w: Vec<i64> = Vec.new(o, 1)', 'mut s: string = "q".concat(&a, "0")',
               'h.s = "q".concat(&a, "1")', 'mut f: bool = %s' % a0, 'mut g: bool = not f', 'mut k: %s = 0' % ('u8' if self.kind == 'u' else 'i64'), 'mut big: i64 = 0']
        end = ['if g == f and k == 77 and big == 1 return s.length end', 'return h.k + w.length']
        body = '\n'.join(self.ind(pre[:4] + ['w.push(1)'] + pre[4:] + L + end))
        return FLAG_HEAD + 'fn go(o: *Arena, n: i64, c: bool, d: bool) -> i64\n' + body + '\nend\nfn main()\n    mut o = Arena.new(4096)\n    defer o.destroy()\n' + every_input() + 'end\n'



# ── sometimes ─────────────────────────────────────────────────────────────────────────────────────────────────
SOME_HEAD = '''import "std/concurrency.blz"
struct Bx
    value: string
end
struct Ha
    x: *Arena
end
@derive(Destroy)
struct Zc
    value: *Bx
end
fn Zc_destroy(self: *Zc)
    if self.value.value.count("q") == 77 println(1) end
end
@derive(Destroy)
struct Zr
    x: *Arena
    length: i64
end
fn Zr_destroy(self: *Zr)
    if self.length > 0 self.x.reset() end
end
@derive(Destroy)
struct Zu
    x: *Arena
end
fn Zu_destroy(self: *Zu)
    self.x.reset()
end
struct Hw
    value: Arena
end
fn slow(b: *Bx, ms: i64) performs stdio, sync, time
    Time.sleepMillis(ms)
    if b.value.count("q") == 77 println(1) end
end
fn sh(s: string)
    if s.count("q") == 77 println(s) end
end
fn once(f: fn() -> i64) -> i64
    return f()
end
fn times(n: i64, f: fn() -> i64) -> i64
    mut t: i64 = 0
    for i in 0 .. n
        t = t + f()
    end
    return t
end
fn maybe(c: bool, f: fn() -> i64) -> i64
    if c return f() end
    return 0
end
fn both(f: fn() -> i64, g: fn() -> i64) -> i64
    return f() + g()
end
fn free_(z: *Arena)
    z.reset()
end
fn early(z: *Arena, c: bool)
    if c return end
    z.reset()
end
fn late(z: *Arena, c: bool)
    z.reset()
    if c return end
    println(3)
end
fn chk(c: bool) -> Result<i64>
    if c return Error(LookupError.NoMatch, "no") end
    return Ok(1)
end
fn try_(z: *Arena, c: bool) -> Result<i64>
    const v: i64 = chk(c)?
    z.reset()
    return Ok(v)
end
fn after_(z: *Arena, c: bool) -> Result<i64>
    z.reset()
    return Ok(chk(c)?)
end
fn free1(z: *Arena) -> i64
    z.reset()
    return 1
end
fn frb(z: *Arena) -> bool
    z.reset()
    return true
end
fn loopf(z: *Arena, n: i64)
    for i in 0 .. n
        z.reset()
    end
end
fn rec(z: *Arena, n: i64)
    if n == 0 return end
    if n == 1 z.reset() end
    rec(z, n - 1)
end
fn recb(z: *Arena, n: i64)
    if n <= 0
        z.reset()
    else
        recb(z, n - 1)
    end
end
fn dfr(z: *Arena, c: bool)
    if c
        defer z.reset()
        println(4)
    end
end
fn pick(c: bool, y: *Arena, z: *Arena) -> *Arena
    if c return y end
    return z
end
fn hold(h: *Ha, c: bool)
    if c h.x.reset() end
end
fn holdf(h: *Ha)
    h.x.reset()
end
fn two(y: *Arena, z: *Arena, c: bool)
    if c y.reset() else z.reset() end
end
'''
class Sometimes:
    def __init__(self, seed): self.R = random.Random(seed); self.n = 0
    def nid(self, p): self.n += 1; return '%s%d' % (p, self.n)
    def ind(self, L): return ['    ' + x for x in L]
    def cond(self): return self.R.choice(['c', 'd', 'not c', 'n > 1', 'n == 2', 'n >= 0', 'c or not c', 'c and d'])
    def road(self, z):
        """Statements that free arena variable @z, sometimes."""
        R = self.R; k = self.cond(); p = '&' + z; v = self.nid('v'); r = R.randint(0, 30)
        clo = ['fn() -> i64', '    %s.reset()' % z, '    return 1', 'end']
        def call(pre, post=')'): return ['println(' + pre + clo[0]] + clo[1:3] + [clo[3] + post + ')']
        return [lambda: ['%s.reset()' % z], lambda: ['if ' + k] + self.ind(['%s.reset()' % z]) + ['end'], lambda: ['if ' + k, '    println(5)', 'else', '    %s.reset()' % z, 'end'],
                lambda: call('once('), lambda: call('times(n, '), lambda: call('times(n + 1, '), lambda: call('maybe(%s, ' % k),
                lambda: ['println(once(fn() -> i64', '    if %s return 0 end' % k, '    %s.reset()' % z, '    return 1', 'end))'],
                lambda: ['early(%s, %s)' % (p, k)], lambda: ['late(%s, %s)' % (p, k)], lambda: ['println(try_(%s, %s) ?? 0)' % (p, k)], lambda: ['println(after_(%s, %s) ?? 0)' % (p, k)],
                lambda: ['println(chk(%s) ?? free1(%s))' % (k, p)], lambda: ['match chk(%s)' % k, '    case Ok(e) => %s.reset()' % z, '    case Error(e) => println(e)', 'end'],
                lambda: ['if const Ok(%s) = chk(%s)' % (v, k), '    println(%s)' % v, '    free_(%s)' % p, 'end'], lambda: ['if %s and frb(%s) println(6) end' % (k, p)], lambda: ['if %s or frb(%s) println(6) end' % (k, p)],
                lambda: ['if ' + k, '    defer %s.reset()' % z, '    println(5)', 'end'], lambda: ['dfr(%s, %s)' % (p, k)], lambda: ['for %s in 0 .. %s' % (v, R.choice(['n', 'n + 1', '2', '0'])), '    %s.reset()' % z, 'end'],
                lambda: ['for %s in 0 .. 3' % v, '    if %s break end' % k, '    %s.reset()' % z, 'end'], lambda: ['for %s in 0 .. 2' % v, '    if %s == n continue end' % v, '    %s.reset()' % z, 'end'], lambda: ['loopf(%s, %s)' % (p, R.choice(['n', 'n + 1']))],
                lambda: ['rec(%s, n)' % p], lambda: ['recb(%s, n)' % p], lambda: ['mut %s: *Arena = %s' % (v, p), 'if %s %s = &x end' % (k, v), '%s.reset()' % v], lambda: ['pick(%s, %s, &x).reset()' % (k, p)], lambda: ['free_(pick(%s, %s, &x))' % (k, p)], lambda: ['mut %s: *Arena = %s' % (v, p), 'if %s %s = &x end' % (k, v), 'free_(%s)' % v],
                lambda: ['mut %s = Arena.new(64)' % v, 'if ' + k, '    mut %sz: *Zu = Zu_allocTracked(&%s)' % (v, v), '    %sz.x = %s' % (v, p), 'end', '%s.destroy()' % v],
                lambda: R.choice([['two(%s, &x, %s)' % (p, k)], ['mut %s = Ha { x: %s }' % (v, p), 'hold(&%s, %s)' % (v, k)], ['mut %s = Ha { x: &x }' % v, 'if %s %s.x = %s end' % (k, v, p), R.choice(['%s.x.reset()', 'holdf(&%s)']) % v],
                                  ['mut %s = Arena.new(64)' % v, 'mut %sz: *Zr = Zr_allocTracked(&%s)' % (v, v), '%sz.x = %s' % (v, p), '%sz.length = %s' % (v, R.choice(['1', 'n'])), '%s.destroy()' % v],
                                  ['println(both(fn() -> i64', '    if %s %s.reset() end' % (k, z), '    return 1', 'end, fn() -> i64', '    return 2', 'end))']])][r]()
    def guard(self, L):
        return ['if ' + self.cond()] + self.ind(L) + ['end'] if self.R.random() < .2 else L
    def text(self):
        R = self.R; L = []; kind = R.choice(['task', 'task', 'task', 'clean', 'clean', 'read', 'twice', 'many', 'part']); end = 'w.destroy()'
        ar = ['mut a = Arena.new(256)', 'mut x = Arena.new(256)', 'mut w = Arena.new(256)']; R.shuffle(ar); pre = ar + [ 'mut b: *Bx = Bx.alloc(&a)', 'b.value = "q".concat(&a, "1")', 'mut s: string = "q"']
        roads = lambda k: [l for _ in range(k) for l in self.road('w')]
        if kind == 'task':
            sp = ['spawn(&w) slow(b, %d)' % R.choice([20, 45]), 'Time.sleepMillis(8)']
            if R.random() < .25: sp = self.guard(sp)
            L = sp + roads(R.choice([1, 1, 1, 2]))
            if R.random() < .15: L += ['w = Arena.new(64)', 'w.reset()']
            if R.random() < .12: L += ['spawn(&w) slow(b, 20)', 'Time.sleepMillis(8)']
            L += R.choice([['a.reset()'], ['a.reset()'], ['free_(&a)'], ['b.value = "l"', 'a.reset()'], self.road('a')])
        elif kind == 'clean':
            z = self.nid('z'); rg = ['mut %s: *Zc = Zc_allocTracked(&w)' % z, '%s.value = b' % z]
            L = (self.guard(rg) if R.random() < .3 else rg) + roads(R.choice([1, 1, 2]))
            if R.random() < .15: L += ['mkz(&w, b)']
            L += R.choice([['a.reset()'], ['a.reset()'], ['free_(&a)'], self.road('a')])
        elif kind == 'read':
            L = ['s = "q".concat(&w, "2")'] + roads(1)
            if R.random() < .5: L += R.choice([['s = "l"'], ['if %s s = "l" end' % self.cond()], ['println(maybe(%s, fn() -> i64' % self.cond(), '    s = "l"', '    return 1', 'end))'], ['s = "q".concat(&w, "3")'], ['for i in 0 .. n', '    s = "l"', 'end']])
            L += ['sh(s)']
        elif kind == 'many':
            g, l, i = self.nid('g'), self.nid('l'), self.nid('i')
            L = ['mut %s: *Hw = null' % l, 'for %s in 0 .. %s' % (i, R.choice(['1', '2', 'n + 1']))] + self.ind(['mut %s: *Hw = Hw.alloc(o)' % g, '%s.value = Arena.new(64)' % g] + self.guard(['spawn(&%s.value) slow(b, 60 - 25 * %s)' % (g, i), 'Time.sleepMillis(8)']) + (['%s.value.reset()' % g] if R.random() < .3 else []) + ['%s = %s' % (l, g)]) + ['end']
            L += ['%s.value.%s()' % (l, R.choice(['reset', 'destroy']))] if R.random() < .85 else []
            if R.random() < .4: L = ['mut %s: Vec<*Hw> = Vec.new(o, 2)' % l, 'for %s in 0 .. 2' % i, '    mut %s: *Hw = Hw.alloc(o)' % g, '    %s.value = Arena.new(64)' % g, '    %s.push(%s)' % (l, g), 'end', 'spawn(&%s[%d].value) slow(b, 30)' % (l, R.randint(0, 1)), 'Time.sleepMillis(8)'] + self.guard(['%s[%d].value.%s()' % (l, R.randint(0, 1), R.choice(['reset', 'destroy']))])
            L += ['a.reset()']
        elif kind == 'part':
            y = self.nid('y'); L = ['mut %s: *Bx = Bx.alloc(o)' % y, '%s.value = "q".concat(&w, "5")' % y]
            put = R.choice([['%s.value = "l"' % y], ['%s.value = "q".concat(&x, "6")' % y]]); k = self.cond()
            put = R.choice([put, ['if ' + k] + self.ind(put) + ['end'], ['println(maybe(%s, fn() -> i64' % k] + self.ind(put) + ['    return 1', 'end))'], ['for %s in 0 .. n' % self.nid('i')] + self.ind(put) + ['end']])
            L += put + self.road('w') if R.random() < .7 else self.road('w') + put
            L += R.choice([['sh(%s.value)' % y], ['if %s sh(%s.value) end' % (k, y)], ['if %s sh(%s.value) end' % (self.cond(), y)]])
        else:
            q = [l.replace('w.reset()', 'w.destroy()') for l in self.road('w')]
            if R.random() < .5: q = R.choice([['if %s w.destroy() end' % self.cond()], ['if ' + self.cond(), '    w.destroy()', '    w = Arena.new(64)', 'end']])
            L = q + R.choice([['s = "q".concat(&w, "3")', 'sh(s)'], ['if %s s = "q".concat(&w, "3") end' % self.cond()], [], ['w = Arena.new(64)']])
        if R.random() < .22:
            j = self.nid('j'); L = [re.sub(r'slow\(b, \d+\)', 'slow(b, 60 - 25 * %s)' % j, l) for l in L]; L = ['for %s in 0 .. 2' % j] + self.ind([l for l in L]) + (self.ind(['b = Bx.alloc(&a)', 'b.value = "q".concat(&a, "4")']) if kind in ('task', 'clean') else []) + ['end']
        body = pre + L + [end, 'a.destroy()', 'x.destroy()', 'return s.length']
        return SOME_HEAD + 'fn mkz(y: *Arena, b: *Bx)\n    mut z: *Zc = Zc_allocTracked(y)\n    z.value = b\nend\nfn go(o: *Arena, n: i64, c: bool, d: bool) -> i64 performs stdio, sync, time\n' + '\n'.join(self.ind(body)) + '\nend\nfn main() performs stdio, sync, time\n    mut o = Arena.new(4096)\n    defer o.destroy()\n' + every_input() + 'end\n'


ENDS_HEAD = '''import "std/concurrency.blz"
struct Ob
    n: i64
    s: string
end
struct Ho
    a: *Arena
    n: i64
end
union Un
    A(*Arena)
    N(i64)
end
fn mko(k: *Arena, n: i64) -> *Ob
    mut o: *Ob = Ob.alloc(k)
    o.n = n
    o.s = "l"
    return o
end
fn mk(a: *Arena) -> string
    return "q".concat(a, "r")
end
fn sh(s: string) -> i64
    return s.count("q")
end
fn slow(b: *Ob, ms: i64)
    Time.sleepMillis(ms)
    println(b.n + b.s.count("q"))
end
fn once(f: fn() -> i64) -> i64
    return f()
end
fn maybe(c: bool, f: fn() -> i64) -> i64
    if c return f() end
    return 0
end
fn times(n: i64, f: fn() -> i64) -> i64
    mut t: i64 = 0
    for i in 0 .. n
        t = t + f()
    end
    return t
end
fn end_(z: *Arena)
    z.destroy()
end
fn end1(z: *Arena) -> i64
    z.destroy()
    return 1
end
fn early(z: *Arena, c: bool)
    if c return end
    z.destroy()
end
fn chk(c: bool) -> Result<i64>
    if c return Error(LookupError.NoMatch, "no") end
    return Ok(1)
end
fn try_(z: *Arena, c: bool) -> Result<i64>
    const v: i64 = chk(c)?
    z.destroy()
    return Ok(v)
end
fn rec(z: *Arena, n: i64)
    if n > 2 return end
    if n == 1
        z.destroy()
        return
    end
    rec(z, n + 1)
end
fn hold(h: *Ho, c: bool)
    if c h.a.destroy() end
end
fn holdall(v: *Vec<*Arena>, c: bool)
    if c v[0].destroy() end
end
fn un(u: Un, c: bool)
    match u
        case Un.A(z) => if c z.destroy() end
        case Un.N(n) => println(n)
    end
end
generic fn gend<T>(x: T, z: *Arena, c: bool) -> T
    if c z.destroy() end
    return x
end
fn dfr(z: *Arena, c: bool)
    if c
        defer z.destroy()
        println(4)
    end
end
fn start(w: *Arena, b: *Ob, c: bool)
    if c return end
    spawn(w) slow(b, 12)
end
fn starth(h: *Ho, b: *Ob, c: bool)
    if c spawn(h.a) slow(b, 12) end
end
fn startt(w: *Arena, b: *Ob, c: bool) -> Result<i64>
    const v: i64 = chk(c)?
    spawn(w) slow(b, 12)
    return Ok(v)
end
fn startr(w: *Arena, b: *Ob, n: i64)
    if n > 1 return end
    if n == 1 spawn(w) slow(b, 12) end
    startr(w, b, n + 1)
end
fn wipe(z: *Arena)
    z.reset()
end
fn early_reset(z: *Arena, c: bool)
    if c return end
    z.reset()
end
'''


class Ends:
    """What holds on one path only: `w` is destroyed (`ended`), or a task runs (`runs`), where a condition holds, by one of many
    roads, and it is used after them. Every arena is held by a binding and reached by `*Arena`, so L020 hides nothing. (The scenes
    are of the second set of attacks on the model, 2026-12-25.)"""
    def __init__(s, seed):
        s.r = random.Random('ends %d' % seed); s.k = 0; s.runs = s.r.random() < .3

    def c(s, *x): return s.r.choice(x)

    def nid(s, p): s.k += 1; return '%s%d' % (p, s.k)

    def cond(s): return s.c('c', 'd', 'not c', 'not d', 'n > 1', 'n == 2', 'c and d', 'n == 0')

    def ends(s, z, k):
        """Statements that destroy arena @z where @k holds; most are not told by the text of @k alone."""
        p = '&' + z; v = s.nid('v'); neg = 'not (' + k + ')'
        return s.c([f'if {k}',f'    {z}.destroy()','end'],[f'if {neg}','    println(5)','else',f'    {z}.destroy()','end'],[f'if {k} end_({p}) end'],[f'early({p}, {neg})'],[f'println(try_({p}, {neg}) ?? 0)'],
          [f'println(maybe({k}, fn() -> i64',f'    {z}.destroy()','    return 1','end))'],['println(once(fn() -> i64',f'    if {k} {z}.destroy() end','    return 1','end))'],[f'println(times(n % 2, fn() -> i64',f'    {z}.destroy()','    return 1','end))'],
          [f'for {v} in 0 .. 3',f'    if {k}',f'        {z}.destroy()','        break','    end','end'],[f'for {v} in 0 .. 2',f'    if {v} == n {z}.destroy() end','end'],[f'match chk({k})','    case Ok(e) => println(e)',f'    case Error(e) => {z}.destroy()','end'],
          [f'if {k} and end1({p}) == 1 println(6) end'],[f'println(chk({neg}) ?? 0)',f'dfr({p}, {k})'],[f'rec({p}, n)'],[f'mut {v} = Ho {{ a: {p}, n: 1 }}',f'hold(&{v}, {k})'],[f'mut {v}: Vec<*Arena> = Vec.new(o, 1)',f'{v}.push({p})',f'holdall(&{v}, {k})'],
          [f'un(Un.A({p}), {k})'],[f'println(gend<i64>(1, {p}, {k}))'],[f'mut {v}: *Arena = &x',f'if {k} {v} = {p} end',f'if {k} {v}.destroy() end'],[f'println(chk({k}) ?? end1({p}))'],[f'if {k}',f'    defer {z}.destroy()','    println(5)','end'],[f'mut {v}: HashMap<string, *Arena> = HashMap.new(o, 2)',f'if {v}.insert("a", {p}).ok == false println(9) end',f'const {v}h: *Arena = {v}.get("a") ?? &x',f'if {k} {v}h.destroy() end'])

    def ended(s):
        c, k = s.c, s.cond(); t, b, v, q, l, g = (s.nid(p) for p in 'tbvqlg')
        use = s.r.sample([[f'const {t}: string = "q".concat(&w, "3")', f'r = r + sh({t})'], ['r = r + sh(mk(&w))'], [f'mut {b}: *Ob = mko(&w, 2)', f'r = r + {b}.n'], ['w.reset()'], ['w.destroy()'],
                          ['spawn(&w) slow(ob, 1)', 'Time.sleepMillis(3)'], [f'mut {v}: Vec<i64> = Vec.new(&w, 2)', f'{v}.push(4)', f'r = r + {v}[0]'], [f'mut {q} = Ho {{ a: &w, n: 1 }}', f'{q}.a.reset()'], ['end_(&w)'],
                          ['r = r + once(fn() -> i64 return sh(mk(&w)) end)'], [f'mut {l}: StringBuilder = StringBuilder.new(&w, 8)', f'{l}.append("q")', f'r = r + {l}.length'], ['r = r + w.chunkSize()'],
                          [f'mut {g}: Vec<string> = kept.clone(&w)', f'r = r + {g}.length'], ['f1 = "l"']], c(1, 1, 2))
        e = s.ends('w', k); again = c([], [], ['w = Arena.new(64)'], ['if %s w = Arena.new(64) end' % k]); u = [l for x in use for l in x]
        guard = c('none', 'none', 'some', 'else', 'flag')
        if guard == 'some': u = ['if ' + s.cond()] + s.ind(u) + ['end']
        if guard == 'else': u = ['if not (%s)' % k] + s.ind(u) + ['end']
        if guard == 'flag': e = ['mut dead: bool = false'] + e + ['if %s dead = true end' % k]; u = ['if not dead'] + s.ind(u) + ['end']
        lines = ['mut w = Arena.new(64)'] + c([], [], ['w2 = w2 + 1'], ['ob.n = ob.n + 1']) + e + again + u + c([], [], ['if not (%s) w.destroy() end' % k], ['x.reset()'])
        return lines if any('w.destroy()' in l for l in lines) else lines + ['if n > 90 w.destroy() end']     # (L004 asks for a destroy in the text)

    def task(s):
        c, k = s.c, s.cond(); no = 'not (%s)' % k; w = c('&w', '&w', 'hw.a', 'vw[0]')
        start = c(['if %s spawn(%s) slow(b, 12) end' % (k, w)], ['start(%s, b, %s)' % (w, no)], ['starth(&hw, b, %s)' % k], ['println(startt(%s, b, %s) ?? 0)' % (w, no)], ['startr(%s, b, n)' % w],
                  ['println(maybe(%s, fn() -> i64' % k, '    start(%s, b, false)' % w, '    return 1', 'end))'], ['for i in 0 .. 2', '    if i == n spawn(%s) slow(b, 12) end' % w, 'end'],
                  ['match chk(%s)' % k, '    case Ok(e) => println(e)', '    case Error(e) => start(%s, b, false)' % w, 'end'], ['spawn(%s) slow(b, 12)' % w])
        join = c([], [], [], ['if %s w.reset() end' % k], ['w.reset()'], ['if %s w.reset() end' % s.cond()], ['hw.a.reset()'], ['if %s hw.a.reset() end' % k], ['if %s w.reset() end' % no], ['vw[0].reset()'], ['early_reset(&w, %s)' % s.cond()])
        free = c(['a.reset()'], ['a.destroy()', 'a = Arena.new(64)'], ['r = r + times(1, fn() -> i64', '    a.reset()', '    return 1', 'end)'], ['if %s a.reset() end' % s.cond()], ['wipe(&a)'], ['if %s a.reset() end' % k], ['b.s = "l"'])
        return ['mut w = Arena.new(64)', 'mut a = Arena.new(64)', 'mut hw = Ho { a: &w, n: 0 }', 'mut vw: Vec<*Arena> = Vec.new(o, 1)', 'vw.push(&w)', 'mut b: *Ob = mko(&a, 3)', 'b.s = mk(&a)'] + start + ['Time.sleepMillis(3)'] + join + free + ['w.destroy()', 'a.destroy()']

    def ind(s, lines): return ['    ' + l for l in lines]

    def text(s):
        head = ['mut r: i64 = 0', 'mut x = Arena.new(64)', 'defer x.destroy()', 'mut ob: *Ob = mko(o, 1)', 'mut kept: Vec<string> = Vec.new(o, 1)', 'mut f1: string = "q"', 'mut w2: i64 = kept.length']
        return ENDS_HEAD + 'fn go(o: *Arena, n: i64, c: bool, d: bool) -> i64\n' + '\n'.join(s.ind(head + (s.task() if s.runs else s.ended()) + ['return r + w2 + f1.length + ob.n'])) + '\nend\nfn main()\n    mut o = Arena.new(4096)\n    defer o.destroy()\n' + every_input() + 'end\n'


# ── stale ─────────────────────────────────────────────────────────────────────────────────────────────────────
STALE_ARENA = {'L': '&k', 'S': '&d'}
STALE_TYPE = lambda t: re.sub(r'\b[TK]\b', 'string', re.sub(r'\bV\b', 'string', re.sub(r'\b[UR]\b', 'i64', t)))
STALE_NUMBER = {'port': '1', 'capacity': '4', 'initial_capacity': '4', 'size': '8', 'buf_size': '8', 'cap': '8', 'len': '1', 'n': '1', 'length': '1', 'end_idx': '2', 'width': '9', 'sock': '99', 'client': '99', 'needed': '9', 'ms': '1', 'status': '200', 'opcode': '1'}

def stale_value(t, mode, i, name, fn):
    """(setup lines, expression, needs a close) for a value of type t; mode L, S or E; None where there is no recipe."""
    A = STALE_ARENA['S' if mode == 'S' else 'L']; E = STALE_ARENA['L' if mode == 'L' else 'S']; v = 'v%d' % i; ptr = t.startswith('*'); b = t.lstrip('*'); x = ('&' if ptr else '') + v
    lit = '"a,b c".clone(%s)' % (A if mode != 'E' else '&d')
    if t == 'string': return None if mode == 'E' else (['const %s: string = %s' % (v, lit)], v)
    if t == '*u8': return None if mode == 'E' else (['const %s: *u8 = (%s).allocBytes(16)' % (v, A), 'raw(%s[0]) = 65' % v], v)
    if t == '*Arena': return ([], '&k') if mode == 'L' else None
    if t in ('i64', 'i32', 'u64', 'u32'): return ([], STALE_NUMBER.get(name, '0')) if mode == 'L' else None
    if t == 'u8': return ([], '97') if mode == 'L' else None
    if t == 'bool': return ([], 'true') if mode == 'L' else None
    if t in ('f64', 'f32'): return ([], '1.0') if mode == 'L' else None
    if t.startswith('fn('):
        ps, r = re.match(r'fn\((.*)\) -> (.+)', t).groups(); ps = [p.strip() for p in ps.split(',')]
        ret = {'bool': 'true', 'i64': '0'}.get(r)
        return ([], 'fn(%s) -> %s return %s end' % (', '.join('e%d: %s' % (j, p) for j, p in enumerate(ps)), r, ret)) if mode == 'L' and ret else None
    two = lambda op: [op.replace('@', '"b".clone(%s)' % E), op.replace('@', '"a".clone(%s)' % E)]
    if b == 'Vec<string>': return ['mut %s: Vec<string> = Vec.new(%s, 2)' % (v, A)] + two(v + '.push(@)'), x
    if b == 'HashMap<string, string>': return ['mut %s: HashMap<string, string> = HashMap.new(%s, 4)' % (v, A), '%s.insert("b".clone(%s), "x".clone(%s))?' % (v, E, E)], x
    if b == 'HashSet<string>': return ['mut %s: HashSet<string> = HashSet.new(%s, 4)' % (v, A), '%s.insert("b".clone(%s))?' % (v, E)], x
    if b == 'Deque<string>': return ['mut %s: Deque<string> = Deque.new(%s, 4)' % (v, A)] + [l + '?' for l in two(v + '.pushBack(@)')], x
    if b == 'Pool<string>': return ['mut %s: Pool<string> = Pool.new(%s, 4)' % (v, A), 'const ky: PoolKey<string> = %s.insert("b".clone(%s))?' % (v, E)], x
    if b == 'PoolKey<string>': return ([], 'ky') if mode == 'L' else None
    if mode == 'E' and b not in ('Result<string>', 'HttpRequest', 'HttpResponse', 'JSONNode', 'JSONParser', 'HttpRouter'): return None
    if b == 'Channel<string>': return ['mut %s: Channel<string> = Channel.new(%s, 4)' % (v, A), '%s.send("b")?' % v], x
    if b == 'StringBuilder': return ['mut %s: StringBuilder = StringBuilder.new(%s, 8)' % (v, A), '%s.append("abc")' % v], x
    if b == 'BufWriter': return ['mut %s: BufWriter = BufWriter.new(%s, 64)' % (v, A), '%s.writeString("ab")?' % v], x
    if b == 'Buffer': return ['mut %s: Buffer = Buffer.new(%s, 64)' % (v, A), '%s.writeBytes("abcdefghijkl")' % v], x
    if b == 'JSONParser': return ['mut %s: JSONParser = JSONParser.new(%s, "[1, 2]".clone(%s))' % (v, A, E)], x
    if b == 'JSONNode' and ptr:
        if name == 'arr' or fn == 'JSON_index': L = ['const %s: *JSONNode = JSON.newArray(%s)' % (v, A), 'JSON.push(%s, %s, JSON.newInt(%s, 1))' % (A, v, E)]
        elif fn == 'JSON_getString': L = ['const %s: *JSONNode = JSON.newString(%s, "z".clone(%s))' % (v, A, E)]
        elif fn == 'JSON_getInt': L = ['const %s: *JSONNode = JSON.newInt(%s, 1)' % (v, A)]
        else: L = ['const %s: *JSONNode = JSON.newObject(%s)' % (v, A), 'JSON.set(%s, %s, "a".clone(%s), JSON.newString(%s, "z".clone(%s)))' % (A, v, E, E, E)]
        return L, v
    if b == 'HttpRequest': return ['mut %s: HttpRequest = HttpRequest.new(%s, "GET".clone(%s), "/".clone(%s), "bo".clone(%s))' % (v, A, E, E, E)], x
    if b == 'HttpResponse': return ['mut %s: HttpResponse = HttpResponse.new(%s, 200, "OK".clone(%s), "bo".clone(%s))' % (v, A, E, E)], x
    if b == 'HttpRouter': return ['mut %s: HttpRouter = HttpRouter.new(%s, 4)' % (v, A), '%s.add("GET".clone(%s), "/".clone(%s), "h".clone(%s))' % (v, E, E, E)], x
    if b == 'WsConn': return ['mut %s: WsConn = WsConn.new(%s, 99, true)' % (v, A)], x
    if b == 'Result<string>': return ['const %s: Result<string> = %s' % (v, 'Ok("b".clone(%s))' % E if 'ok' in fn else 'Error(LookupError.NoMatch, "b".clone(%s))' % E)], v
    return None

def stale_params(s):
    out = []; d = 0; cur = ''
    for ch in s:
        if ch in '(<': d += 1
        if ch in ')>' and not cur.endswith('-'): d -= 1
        if ch == ',' and d == 0: out.append(cur); cur = ''
        else: cur += ch
    if cur.strip(): out.append(cur)
    r = []
    for p in out:
        n, t = p.split(':', 1); r.append((n.replace('store', '').strip(), STALE_TYPE(re.sub(r'\s*@\w+(\([^)]*\))?', '', t).strip())))
    return r

def no_set(t):
    """The type of a local that holds what a function returning @t gives: `Result<T, E>` says how it fails in a return type alone."""
    depth = 0
    for i, c in enumerate(t):
        depth += (c in '<(') - (c in ')' or (c == '>' and t[i - 1] != '-'))
        if c == ',' and depth == 1 and t.startswith('Result<'): return t[:i] + '>'
    return t


def stale_std(std):
    """[(name, text, may it be run)] of the functions of @std (std/*.blz's directory), by the signatures there."""
    out, pre = [], {'string', 'io', 'vec', 'hashmap'}
    sig = re.compile(r'(?m)^pub (generic )?fn (\w+)(?:<([^>]*)>)?\(((?:[^()]|\([^()]*\))*)\)(?: -> ([^\n]*?))?(?: performs ([^\n]*))?$')
    for path in sorted(glob.glob(os.path.join(std, '*.blz'))):
        mod = os.path.basename(path)[:-4]
        for m in sig.finditer(open(path).read()):
            fn = m[2]; targs = '<%s>' % ', '.join(STALE_TYPE(x.strip()) for x in m[3].split(',')) if m[3] else ''; ps = stale_params(m[4]); ret = STALE_TYPE(no_set((m[5] or '').strip()))
            outside = bool(re.search(r'\b(fs|net|proc|env)\b', m[6] or ''))
            for i, (pn, pt) in enumerate(ps):
                for mode in 'SE':
                    if stale_value(pt, mode, i, pn, fn) is None: continue
                    built = [stale_value(t, mode if j == i else 'L', j, nm, fn) for j, (nm, t) in enumerate(ps)]
                    if None in built: continue         # (a type of its own that nothing here makes: a File, a Proc)
                    call = '%s%s(%s)' % (fn, targs, ', '.join(b[1] for b in built)); L = [l for b in built for l in b[0]] + ['d.reset()']
                    L += [call] if ret in ('', 'void') else ['const r0: %s = %s' % (ret, call), 'if r0.ok println(1) end'] if ret.startswith('Result') else ['const r0: %s = %s' % (ret, call)]
                    body = '\n'.join('    ' + l for l in L)
                    mods = sorted(({mod} | {x for x, y in (('hashset', 'HashSet'), ('deque', 'Deque'), ('pool', 'Pool'), ('concurrency', 'Channel'), ('json', 'JSON'), ('http', 'Http'), ('ws', 'WsConn'), ('buffer', 'Buffer')) if re.search(r'\b%s' % y, body)}) - pre)
                    out.append(('%s_%d%s' % (fn, i, mode), ''.join('import "std/%s.blz"\n' % x for x in mods) + 'allow env, net, rng, stdio, sync, time, unsafe\nallow fs path("**")\nallow proc exec("/bin/true")\nfn go() -> Result<void> performs env, fs, net, proc, rng, stdio, sync, time, unsafe\n    mut k = Arena.new(4096)\n    defer k.destroy()\n    mut d = Arena.new(4096)\n    defer d.destroy()\n' + body + '\n    println(9)\n    return Ok()\nend\nfn main() performs env, fs, net, proc, rng, stdio, sync, time, unsafe\n    if go().ok == false println(2) end\nend\n', not outside))
    return out


FORM_HEAD = '''struct Hs
    value: string
    length: i64
end
@derive(Equal, Hash, Show, Clone)
struct Dv
    value: string
    length: i64
end
union Us
    One(string)
    Two(i64)
end
fn takes(x: string) -> i64
    return x.length
end
fn back(x: string) -> string
    return x
end
fn req(x: string) -> i64
require x.length > 0
    return 1
end
fn reqb(x: string) -> i64
require x.eq("a,b c")
    return 1
end
fn ens(x: string) -> i64
ensure x.count("a") == 1
    return 1
end
fn enl(x: string) -> i64
ensure x.length > 0
    return 1
end
generic fn same<T>(x: T) -> T
    return x
end
fn rn(f: fn() -> i64) -> i64
    return f()
end
fn fa(e: string) -> Result<i64>
    return Error(LookupError.NoMatch, e)
end
'''
FORMS = {  # name: statements that use the stale s (string), v (Vec<string>, its memory gone), w (Vec<i64>, gone), h, t (derived), u (union)
 'fstr': 'println(f"{s}")', 'fstr_len': 'println(f"{s.length}")', 'fstr_pad': 'println(f"{s:>9}")', 'fstr_two': 'const z: string = f"a{s}b"\nprintln(z.length)',
 'eqm': 'if s.eq("a,b c") println(1) end', 'eq_len': 'if s.eq("a") println(1) end', 'eq_empty': 'if s.eq("") println(1) end', 'eq_rhs': 'if "a,b c".eq(s) println(1) end', 'eq_rhs_len': 'if "a".eq(s) println(1) end', 'not_eq': 'if not s.eq("a,b c") println(1) end',
 'match_str': 'match s\n    case "a" => println(1)\n    case _ => println(2)\nend', 'match_same': 'match s\n    case "a,b c" => println(1)\n    case _ => println(2)\nend', 'match_default': 'match s\n    case _ => println(2)\nend', 'match_or': 'match s\n    case "a" | "b" => println(1)\n    case _ => println(2)\nend',
 'print': 'print(s)', 'println': 'println(s)', 'eprint': 'eprint(s)', 'eprintln': 'eprintln(s)', 'println_len': 'println(s.length)', 'println_vec': 'println(v.length)',
 'index': 'println(s[0])', 'index_const': 'const c: u8 = s[0]\nif c == 1 println(1) end', 'at': 'println(s.at(0) ?? 0)', 'at_out': 'println(s.at(99) ?? 0)', 'at_neg': 'println(s.at(0 - 1) ?? 0)', 'raw_data': 'println(raw(s.data[0]))', 'data': 'if s.data == null println(1) end',
 'view0': 'println(s.view(0, 0).length)', 'view0p': 'println(s.view(0, 0))', 'view1l': 'println(s.view(0, 1).length)', 'view_end': 'println(s.view(5, 0).length)', 'slice0': 'println(s.slice(&k, 0, 0).length)', 'slice0p': 'println(s.slice(&k, 2, 2))', 'repeat0': 'println(s.repeat(&k, 0).length)', 'concat_e': 'println("".concat(&k, s).length)', 'count_e': 'println(s.count("zzzzzzzzzz"))', 'contains_long': 'if s.contains("zzzzzzzzzz") println(1) end', 'starts_e': 'if s.startsWith("") println(1) end', 'starts_long': 'if s.startsWith("zzzzzzzzzz") println(1) end', 'ends_long': 'if s.endsWith("zzzzzzzzzz") println(1) end', 'index_long': 'println(s.indexOf("zzzzzzzzzz"))', 'isalpha_out': 'if s.isAlpha(99) println(1) end',
 'key_insert': 'm.insert(s, 1)?', 'key_get': 'println(m.get(s) ?? 0)', 'key_has': 'if m.has(s) println(1) end', 'key_empty': 'mut m2: HashMap<string, i64> = HashMap.new(&k, 4)\nif m2.has(s) println(1) end', 'key_empty_rm': 'mut m2: HashMap<string, i64> = HashMap.new(&k, 4)\nif m2.remove(s).ok println(1) end', 'val_insert': 'mv.insert("k", s)?\nprintln(mv.length)', 'val_get': 'mv.insert("k", s)?\nconst z: string = mv.get("k") ?? ""\nprintln(z.length)', 'val_read': 'mv.insert("k", s)?\nprintln(mv.get("k") ?? "")', 'keys_col': 'mk.insert(1, s)?\nconst q: Vec<string> = mk.values(&k)\nprintln(q.length)', 'keys_col_r': 'mk.insert(1, s)?\nconst q: Vec<string> = mk.values(&k)\nprintln(q[0])',
 'bind': 'const z: string = s\nprintln(z.length)', 'store': 'h.value = s\nprintln(h.length)', 'store_len': 'h.value = s\nprintln(h.value.length)', 'store_read': 'h.value = s\nprintln(h.value)', 'pass_len': 'println(takes(s))', 'pass_back': 'println(back(s).length)', 'pass_back_r': 'println(back(s))', 'generic_len': 'println(same<string>(s).length)', 'generic_r': 'println(same<string>(s))', 'clo_len': 'println(rn(fn() -> i64 return s.length end))', 'clo_r': 'println(rn(fn() -> i64 return s.count("a") end))',
 'require_len': 'println(req(s))', 'require_r': 'println(reqb(s))', 'ensure_r': 'println(ens(s))', 'ensure_len': 'println(enl(s))', 'assert': 'if s.length == 99 and s.eq("a") println(1) end',
 'err_make': 'const r1: Result<i64> = Error(LookupError.NoMatch, s)\nif r1.ok println(1) end', 'err_make_r': 'const r1: Result<i64> = Error(LookupError.NoMatch, s)\nprintln(r1.error)', 'err_ret': 'if fa(s).ok println(1) end', 'err_ret_r': 'match fa(s)\n    case Ok(x) => println(x)\n    case Error(e) => println(e)\nend', 'ok_len': 'const r1: Result<string> = Ok(s)\nprintln((r1 ?? "").length)', 'ok_r': 'const r1: Result<string> = Ok(s)\nprintln(r1 ?? "")', 'coal_unused': 'const r1: Result<string> = Ok("q")\nprintln(r1 ?? s)', 'coal_used': 'const r1: Result<string> = Error(LookupError.NoMatch, "q")\nprintln(r1 ?? s)', 'coal_used_l': 'const r1: Result<string> = Error(LookupError.NoMatch, "q")\nprintln((r1 ?? s).length)',
 'd_eq': 'if Dv_equal(&t, &t) println(1) end', 'd_eq_n': 'if Dv_equal(&t, &t2) println(1) end', 'd_hash': 'println(Dv_hash(&t))', 'd_show': 'println(f"{t}")', 'd_clone': 'const z: Dv = Dv_clone(&t, &k)\nprintln(z.length)', 'd_field': 'println(t.length)', 'd_key': 'println(t.value.length)', 'copy': 'mut z: Dv = t\nprintln(z.length)', 'spread': 'const z: Hs = Hs { ...h2, length: 4 }\nprintln(z.length)', 'spread_r': 'const z: Hs = Hs { ...h2, length: 4 }\nprintln(z.value)', 'destr': 'const { length } = h2\nprintln(length)', 'destr_v': 'const { value } = h2\nprintln(value.length)', 'destr_r': 'const { value } = h2\nprintln(value)', 'pat_lit': 'match h2\n    case Hs { value: "a" } => println(1)\n    case _ => println(2)\nend', 'pat_len': 'match h2\n    case Hs { length: 3 } => println(1)\n    case _ => println(2)\nend',
 'un_tag': 'match u\n    case Us.One(x) => println(1)\n    case Us.Two(x) => println(x)\nend', 'un_len': 'match u\n    case Us.One(x) => println(x.length)\n    case Us.Two(x) => println(x)\nend', 'un_r': 'match u\n    case Us.One(x) => println(x)\n    case Us.Two(x) => println(x)\nend', 'un_guard': 'match u\n    case Us.One(x) if x.eq("q") => println(1)\n    case _ => println(2)\nend', 'un_guard_l': 'match u\n    case Us.One(x) if x.length == 1 => println(1)\n    case _ => println(2)\nend',
 'v_len': 'println(v.length)', 'v_cap': 'println(v.capacity)', 'v_idx': 'println(v[0].length)', 'v_idx_i': 'println(w[0])', 'v_loop0': 'for i in 0 .. 0\n    println(w[i])\nend', 'v_loop': 'for i in 0 .. w.length\n    println(w[i])\nend', 'v_iter': 'println(w.iter().count())', 'v_iter_sum': 'println(w.iter().sum())', 'v_iter_any': 'if w.iter().any(fn(x: i64) -> bool return true end) println(1) end', 'v_iter_take': 'println(w.iter().filter(fn(x: i64) -> bool return false end).count())', 'v_copy': 'const z: Vec<i64> = w\nprintln(z.length)', 'v_store': 'w[0] = 4', 'v_data': 'if w.data == null println(1) end', 'v_raw': 'raw(w.data[0]) = 3', 'v_ref': 'const z: *i64 = &w[0]\nif z == null println(1) end', 'v_empty_push': 'e.push(1)', 'v_empty_len': 'println(e.length)', 'v_empty_at': 'println(e.at(0) ?? 7)',
 'pipe': 'println(s |> takes())', 'chan': 'println(s.length + 1)', 'num': 'println(s.length * 2 > 3)', 'and_short': 'if s.length == 0 and s[0] == 1 println(1) end', 'or_short': 'if s.length > 0 or s[0] == 1 println(1) end', 'defer_r': 'defer println(s)', 'defer_l': 'defer println(s.length)', 'stop_text': 'if s.length == 99 exit(1) end', 'cmp': 'println(s.cmp(s))', 'join': 'println(v2.length)', 'join_r': 'println(String.join(&k, v2, ","))', 'elem_len': 'println(v2[0].length)', 'elem_r': 'println(v2[0])', 'elem_eq': 'if v2[0].eq("zz") println(1) end',
}
def form_text(body, end):
    return FORM_HEAD + 'fn go() -> Result<void>\n    mut k = Arena.new(4096)\n    defer k.destroy()\n    mut d = Arena.new(4096)\n%s' % ('    defer d.destroy()\n' if end == 'reset' else '') + '''    mut m: HashMap<string, i64> = HashMap.new(&k, 4)
    m.insert("a", 1)?
    mut mv: HashMap<string, string> = HashMap.new(&k, 4)
    mut mk: HashMap<i64, string> = HashMap.new(&k, 4)
    const s: string = "a,b c".clone(&d)
    mut v: Vec<string> = Vec.new(&d, 2)
    v.push("x")
    mut v2: Vec<string> = Vec.new(&k, 2)
    v2.push("x".clone(&d))
    mut w: Vec<i64> = Vec.new(&d, 2)
    w.push(5)
    mut e: Vec<i64> = Vec.new(&d, 1)
    mut h = Hs { value: "l", length: 3 }
    const h2 = Hs { value: "x".clone(&d), length: 3 }
    const t = Dv { value: "x".clone(&d), length: 3 }
    const t2 = Dv { value: "y", length: 4 }
    const u: Us = Us.One("x".clone(&d))
    d.%s()
''' % end + ''.join('    ' + l + '\n' for l in body.split('\n')) + '''    if h.length + h2.length + t2.length + t.length == 99 println(m.length + mv.length + mk.length + v.length + v2.length + w.length + e.length) end
    println(9)
    return Ok()
end
fn main()
    if go().ok == false println(2) end
end
'''


# ── extern ────────────────────────────────────────────────────────────────────────────────────────────────────
ext = lambda n, sig, w, k, f, more='': '@extern(header: "attack.h", symbol: "%s")\n%s%s%s%sfn %s%s performs unsafe\nend\n' % (
    n, '@writes(%s) ' % w if w else '', '@keeps(%s) ' % k if k else '', '@frees(%s) ' % f if f else '', more + '\n', n, sig)
EXT_DECL = {
 'c_keep': ext('c_keep', '(n: *N)', 'none', 'n', 'none'), 'c_got': ext('c_got', '() -> *N', 'none', '', 'none', '@from(none)'),
 'c_look': ext('c_look', '() -> i64', 'none', '', 'none'), 'c_tick': ext('c_tick', '() -> i64', '', '', 'none'),
 'c_place': ext('c_place', '(s: *Sl)', 'none', 's', 'none'), 'c_set': ext('c_set', '(s: *Sl, n: *N)', 's', 'none', 'none'),
 'c_link': ext('c_link', '(n: *N, m: *N)', 'n', 'none', 'none'), 'c_mk': ext('c_mk', '(a: *Arena, v: i64) -> *N', 'none', 'none', 'none'),
 'c_mkkeep': ext('c_mkkeep', '(a: *Arena) -> *N', 'none', 'a', 'none'), 'c_reset': ext('c_reset', '(a: *Arena)', 'a', 'none', 'a'),
 'c_reset0': ext('c_reset0', '(a: *Arena)', 'none', 'none', 'a'), 'c_hand': ext('c_hand', '(a: *Arena)', 'none', 'a', 'none'),
 'c_freeheld': ext('c_freeheld', '()', '', '', ''), 'c_mkin': ext('c_mkin', '() -> *N', 'none', '', 'none', '@from(none)'),
 'c_watch': ext('c_watch', '(a: *Arena, n: *N)', 'none', 'n', 'none', '@until(a)'), 'c_first': ext('c_first', '(s: *Sl) -> *N', 'none', 'none', 'none'),
 'c_addr': ext('c_addr', '(n: *N) -> *i64', 'none', 'none', 'none'), 'c_slot': ext('c_slot', '(n: *N) -> **N', 'none', 'none', 'none'),
 'c_arr': ext('c_arr', '(p: **N, n: *N)', 'p', 'none', 'none'), 'c_ho': ext('c_ho', '(n: *N) -> Ho', 'none', 'none', 'none'),
 'c_wrap': ext('c_wrap', '(a: *Arena, n: *N) -> *N', 'none', 'none', 'none'), 'c_box': ext('c_box', '() -> *Sl', 'none', '', 'none', '@from(none)'),
 'c_swap': ext('c_swap', '(s: *Sl, q: *Sl)', 's, q', 'none', 'none'), 'c_val': ext('c_val', '(n: *N) -> i64', 'none', 'none', 'none'),
 'c_resread': ext('c_resread', '(a: *Arena, n: *N) -> i64', 'a', 'none', 'a'), 'c_byval': ext('c_byval', '(s: Sl)', 'none', 's', 'none'),
 'c_vset': ext('c_vset', '(w: Vs, n: *N)', 'w', 'none', 'none'), 'c_vlink': ext('c_vlink', '(s: Sl, m: Sl)', 's', 'none', 'none'),
 'c_vkeep': ext('c_vkeep', '(w: Vs)', 'none', 'w', 'none'), 'c_id': ext('c_id', '(p: ptr) -> *N', 'none', 'none', 'none')}
EXT_HEAD = '''struct N
    v: i64
    x: *N
end
struct Sl
    at: *N
end
struct Ho
    n: *N
    k: i64
end
struct Vs
    p: *Sl
    k: i64
end
fn nod(a: *Arena, v: i64) -> *N
    mut n: *N = N.alloc(a)
    n.v = v
    return n
end
fn one(i: i64) -> i64
    return i
end
fn show(n: *N) performs stdio
    if n != null println(n.v) end
end
'''
# each: (lines, the expression it gives); cur: *N, aa, ka: *Arena, sl: *Sl, ar: **N, #: the step's number
EXT_STEPS = [
 ('c_vset(Vs { p: sl, k: 1 }, cur)', 'sl.at'), ('mut l# = Sl { at: null }\nc_vset(Vs { p: &l#, k: 1 }, cur)', 'l#.at'), ('mut q#: *N = nod(ka, 9)\nc_vlink(Sl { at: q# }, Sl { at: cur })', 'q#.x'),
 ('c_vkeep(Vs { p: sl, k: 1 })\nc_keep(cur)\nprintln(c_tick())', 'sl.at'),
 ('c_keep(cur)', 'c_got()'), ('c_set(sl, cur)', 'sl.at'), ('sl.at = cur', 'c_first(sl)'),
 ('c_keep(cur)\nc_place(sl)\nprintln(c_tick())', 'sl.at'), ('mut q#: *N = nod(ka, 9)\nc_link(q#, cur)', 'q#.x'),
 ('c_arr(ar, cur)', 'raw(ar[1])'), ('c_arr(ar, cur)', 'raw(ar[0])'), ('c_box().at = cur', 'c_box().at'), ('c_box().at = cur', 'c_got()'),
 ('const q#: *N = c_wrap(ka, cur)', 'q#.x'), ('const q#: *N = c_wrap(ka, cur)', 'q#'), ('const h#: Ho = c_ho(cur)', 'h#.n'),
 ('c_hand(aa)', 'c_mkin()'), ('', 'c_mk(aa, 4)'), ('', 'c_mkkeep(aa)'), ('', 'c_mk(ka, 4)'),
 ('sl.at = cur\nc_place(sl)\nprintln(c_look())\nsl.at = null', 'c_got()'), ('c_watch(ka, cur)', 'cur'), ('c_watch(aa, cur)', 'cur'),
 ('mut l# = Sl { at: cur }\nc_swap(sl, &l#)', 'sl.at'), ('mut l# = Sl { at: cur }\nc_swap(sl, &l#)', 'l#.at'), ('mut l# = Sl { at: null }\nc_set(&l#, cur)', 'l#.at'),
 ('c_byval(Sl { at: cur })', 'c_got()'), ('c_byval(Sl { at: cur })', 'cur'), ('mut e#: **N = c_slot(nod(ka, 3))\n*e# = cur', '*e#'),
 ('mut q#: *N = nod(ka, 9)\nmut e#: **N = c_slot(q#)\n*e# = cur', 'q#.x'), ('mut l# = Sl { at: null }\nc_place(&l#)\nc_keep(cur)\nprintln(c_tick())', 'l#.at'),
 ('const w#: *N = c_id(cur)', 'w#'), ('println(c_val(cur))', 'cur'), ('sl.at = c_id(cur)', 'sl.at'), ('println(*c_addr(cur))', 'cur'),
 ('raw(ar[0]) = cur\nc_arr(ar, null)', 'raw(ar[0])'), ('c_keep(nod(ka, 2))', 'cur'), ('c_place(sl)', 'cur'), ('c_box().at = nod(ka, 2)', 'cur')]
EXT_FREES = ['aa.reset()'] * 5 + ['aa.destroy()'] * 2 + ['c_reset(aa)', 'c_reset0(aa)', 'c_freeheld()', 'fin(aa)', 'if on == 1 aa.reset() end', 'println(c_resread(aa, cur))',
         'println(c_resread(aa, nod(ka, 1)))', 'ka.reset()', 'c_reset(ka)', 'cfin(aa)', 'fin(ka)', '']
EXT_SINKS = ['show(cur)'] * 6 + ['if cur != null println(c_val(cur)) end', 'println(c_look())', 'println(c_tick())', 'show(sl.at)', 'show(c_got())', 'if cur != null show(cur.x) end', 'show(raw(ar[1]))']
EXT_CLEAR = ['cur = nod(ba, 3)', 'sl.at = null', 'sl.at = nod(ba, 4)', 'raw(ar[1]) = null', 'c_set(sl, null)', 'cur = c_mk(ba, 1)', 'cur = null']

def ext_text(rng):
    fns = []; body = []; num = [0]
    def step():
        num[0] += 1; n = str(num[0]); lines, got = rng.choice(EXT_STEPS); lines = lines.replace('#', n); got = got.replace('#', n)
        ls = [l for l in lines.split('\n') if l]; way = rng.random()
        if way < .45: return ls + ['cur = ' + got]
        if way < .6: return ['for i%s in 0 .. 2' % n] + ['    ' + l for l in ls + ['cur = ' + got]] + ['end']
        if way < .68: return ['if on > 0'] + ['    ' + l for l in ls + ['cur = ' + got]] + ['end']
        sig = '(cur: *N, aa: *Arena, ka: *Arena, sl: *Sl, ar: **N) -> *N performs stdio, unsafe'
        if way < .92:
            fns.append('fn st%s%s\n' % (n, sig) + ''.join('    %s\n' % l for l in ls + ['return ' + got]) + 'end\n'); return ['cur = st%s(cur, aa, ka, sl, ar)' % n]
        fns.append('generic fn st%s<T>(cur: *T, aa: *Arena, ka: *Arena, sl: *Sl, ar: **N) -> *N performs stdio, unsafe\n' % n + ''.join('    %s\n' % l for l in ls + ['return ' + got]) + 'end\n')
        return ['cur = st%s<N>(cur, aa, ka, sl, ar)' % n]
    parts = [step() for _ in range(rng.choice([1, 1, 2, 2, 3]))]
    if rng.random() < .3: parts.append([rng.choice(EXT_SINKS)])
    parts.append(['show(cur)'] if rng.random() < .5 else [])
    parts.insert(rng.choice([rng.randrange(1, len(parts) + 1), len(parts)]), [rng.choice(EXT_FREES)])
    for _ in range(rng.choice([0, 0, 1, 2])): parts.insert(rng.randrange(1, len(parts) + 1), [rng.choice(EXT_CLEAR)])
    parts.append([rng.choice(EXT_SINKS)])
    if rng.random() < .4: parts.append([rng.choice(EXT_SINKS)])
    body = [l for p in parts for l in p if l]; text = '\n'.join(body)
    if ' fin(' in ' ' + text.replace('\n', ' '): fns.append('fn fin(a: *Arena)\n    a.reset()\nend\n')
    if 'cfin(' in text: fns.append('fn cfin(a: *Arena) performs unsafe\n    c_reset0(a)\nend\n')
    once = 'aa.destroy()' in text; loc = rng.random() < .3
    go = ['const on: i64 = one(1)', 'mut a = Arena.new(256)', 'mut b = Arena.new(256)', 'mut k = Arena.new(256)', 'const aa: *Arena = &a', 'const ba: *Arena = &b', 'const ka: *Arena = &k',
          *(['mut s0 = Sl { at: null }', 'const sl: *Sl = &s0'] if loc else ['mut sl: *Sl = Sl.alloc(ka)']), 'mut ar: **N = arenaAllocTyped(ka, 2, *N)', 'raw(ar[0]) = null', 'raw(ar[1]) = null', 'mut cur: *N = nod(aa, 1)'] + body
    if not once: go.append('a.destroy()')
    go += ['b.destroy()', 'k.destroy()']
    src = 'fn main() performs stdio, unsafe\n' + ''.join('    %s\n' % l for l in go) + 'end\n'
    src = ''.join(fns) + src
    return EXT_HEAD + ''.join(d for n, d in EXT_DECL.items() if n + '(' in src) + src



# ── tasks ─────────────────────────────────────────────────────────────────────────────────────────────────────
TASK_IMPORT = 'import "std/concurrency.blz"\n'
TASK_HEAD = '''struct N
    v: i64
end
fn nod(a: *Arena, v: i64) -> *N
    mut n: *N = N.alloc(a)
    n.v = v
    return n
end
fn tx(a: *Arena, s: string) -> string
    return "a long text to copy ".concat(a, s)
end
fn len(s: string) -> i64
    mut n: i64 = 0
    for i in 0 .. s.length
        n = n + s[i]
    end
    return n
end
fn one(i: i64) -> i64
    return i
end
'''
TASK_ST = '@derive(Clone)\nstruct St\n    s: string\n    n: i64\nend\n'
TASK_NOTE = 'union Note\n    Text(string)\n    Batch(Vec<string>)\n    Code(i64)\nend\n'
TASK_NT = 'fn nt(n: Note) -> i64\n    match n\n        case Note.Text(s) => return len(s)\n        case Note.Batch(v) => return len(v[0]) + v.length\n        case Note.Code(i) => return i\n    end\nend\n'
# name: (type, declarations, body of mk(a) -> T, body of touch(v: T) -> i64, may it go through a channel, its imports)
TASK_VS = 'mut v: Vec<string> = Vec.new(a, 2)\nv.push(tx(a, "x"))\nv.push(tx(a, "y"))\n'
TASK_TYPES = {
 'int': ('i64', '', 'return 7', 'return v', 1, ''),
 'text': ('string', '', 'return tx(a, "x")', 'return len(v)', 1, ''),
 'struct': ('St', TASK_ST, 'return St { s: tx(a, "x"), n: 1 }', 'return len(v.s) + v.n', 1, ''),
 'nested': ('Ou', TASK_ST + '@derive(Clone)\nstruct Ou\n    i: St\n    l: string\nend\n', 'return Ou { i: St { s: tx(a, "x"), n: 1 }, l: tx(a, "l") }', 'return len(v.i.s) + len(v.l)', 1, ''),
 'vecint': ('Vec<i64>', '', 'mut v: Vec<i64> = Vec.new(a, 2)\nv.push(1)\nv.push(2)\nv.push(3)\nreturn v', 'return v[0] + v[2]', 1, ''),
 'vectext': ('Vec<string>', '', TASK_VS + 'return v', 'return len(v[0]) + len(v[1])', 1, ''),
 'vecstruct': ('Vec<St>', TASK_ST, 'mut v: Vec<St> = Vec.new(a, 1)\nv.push(St { s: tx(a, "x"), n: 1 })\nreturn v', 'return len(v[0].s)', 1, ''),
 'vecvec': ('Vec<Vec<string>>', '', TASK_VS + 'mut w: Vec<Vec<string>> = Vec.new(a, 1)\nw.push(v)\nreturn w', 'return len(v[0][1])', 1, ''),
 'map': ('HashMap<string, string>', '', 'mut m: HashMap<string, string> = HashMap.new(a, 4)\nm.insert(tx(a, "k"), tx(a, "v"))\nreturn m', 'mut z = Arena.new(256)\ndefer z.destroy()\nconst ks: Vec<string> = v.keys(&z)\nreturn len(ks[0]) + len(v.get(ks[0]) ?? "")', 1, ''),
 'mapvec': ('HashMap<i64, Vec<string>>', '', TASK_VS + 'mut m: HashMap<i64, Vec<string>> = HashMap.new(a, 4)\nm.insert(1, v)\nreturn m', 'if mut Ok(w) = v.get(1)\n    return len(w[0])\nend\nreturn 0', 1, ''),
 'pool': ('Pk', TASK_ST + 'struct Pk\n    p: Pool<St>\n    k: PoolKey<St>\nend\n', 'mut p: Pool<St> = Pool.new(a, 2)\nconst r: Result<PoolKey<St>> = p.insert(St { s: tx(a, "x"), n: 1 })\nreturn Pk { p: p, k: r.value }', 'const r: Result<St> = v.p.get(v.k)\nif r.ok return len(r.value.s) end\nreturn 0', 1, 'import "std/pool.blz"\n'),
 'resok': ('Result<string>', '', 'return Ok(tx(a, "x"))', 'if v.ok return len(v.value) end\nreturn len(v.error)', 1, ''),
 'reserr': ('Result<i64>', '', 'return Error(LookupError.NoMatch, tx(a, "x"))', 'if v.ok return v.value end\nreturn len(v.error)', 1, ''),
 'resvec': ('Result<Vec<string>>', '', TASK_VS + 'return Ok(v)', 'if v.ok return len(v.value[1]) end\nreturn len(v.error)', 1, ''),
 'unitext': ('Note', TASK_NOTE + TASK_NT, 'return Note.Text(tx(a, "x"))', 'return nt(v)', 1, ''),
 'univec': ('Note', TASK_NOTE + TASK_NT, TASK_VS + 'return Note.Batch(v)', 'return nt(v)', 1, ''),
 'vecuni': ('Vec<Note>', TASK_NOTE + TASK_NT, 'mut v: Vec<Note> = Vec.new(a, 2)\nv.push(Note.Text(tx(a, "x")))\nv.push(Note.Code(2))\nreturn v', 'return nt(v[0]) + nt(v[1])', 1, ''),
 'generic': ('Bx<string>', 'generic struct Bx<Q>\n    q: Q\n    w: Vec<Q>\nend\n', TASK_VS + 'return Bx<string> { q: tx(a, "q"), w: v }', 'return len(v.q) + len(v.w[1])', 1, ''),
 'chan': ('Channel<i64>', '', 'mut c: Channel<i64> = Channel.new(a, 1)\nconst r: Result<void> = c.send(3)\nif r.ok == false return c end\nreturn c', 'mut z = Arena.new(64)\ndefer z.destroy()\nmut c: Channel<i64> = v\nreturn c.recv(&z) ?? 1', 1, ''),
 # what a spawn may carry and a channel not
 'ptr': ('*N', '', 'return nod(a, 5)', 'return v.v', 0, ''),
 'ptrstruct': ('Pt', '@derive(Clone)\nstruct Pt\n    p: *N\n    s: string\nend\n', 'return Pt { p: nod(a, 5), s: tx(a, "x") }', 'return v.p.v + len(v.s)', 0, ''),
 'ptrvec': ('Vec<*N>', '', 'mut v: Vec<*N> = Vec.new(a, 1)\nv.push(nod(a, 5))\nreturn v', 'return v[0].v', 0, ''),
 'ptrres': ('Result<*N>', '', 'return Ok(nod(a, 5))', 'if v.ok return v.value.v end\nreturn 0', 0, ''),
 'ptruni': ('Pu', 'union Pu\n    P(*N)\n    I(i64)\nend\n', 'return Pu.P(nod(a, 5))', 'match v\n    case Pu.P(p) => return p.v\n    case Pu.I(i) => return i\nend', 0, ''),
 'ptrmap': ('HashMap<i64, *N>', '', 'mut m: HashMap<i64, *N> = HashMap.new(a, 4)\nm.insert(1, nod(a, 5))\nreturn m', 'const p: *N = v.get(1) ?? null\nreturn p.v', 0, ''),
 'ptrptr': ('*Pq', '@derive(Clone)\nstruct Pq\n    p: *N\nend\n', 'mut q: *Pq = Pq.alloc(a)\nq.p = nod(a, 5)\nreturn q', 'return v.p.v', 0, ''),
}
TASK_CHAN = '''fn rx(c: *Channel<@T>, w: i64) performs stdio, sync, time
    Time.sleepMillis(w)
    mut z = Arena.new(1024)
    defer z.destroy()
    match c.recv(&z)
        case Ok(m) => println(touch(m))
        case Error(e) => println(e)
    end
end
fn sx(c: *Channel<@T>, w: i64) performs stdio, sync, time
    Time.sleepMillis(w)
    mut z = Arena.new(1024)
    const r: Result<void> = c.send(mk(&z))
    z.destroy()
    if r.ok == false println(r.error) end
end
fn sg(c: *Channel<@T>, m: @T, w: i64) performs stdio, sync, time
    Time.sleepMillis(w)
    const r: Result<void> = c.send(m)
    if r.ok == false println(r.error) end
end
'''
TASK_SPAWN = '''fn tk(m: @T, w: i64) performs stdio, sync, time
    Time.sleepMillis(w)
    println(touch(m))
end
fn tr(m: *@T, w: i64) performs stdio, sync, time
    Time.sleepMillis(w)
    println(touch(*m))
end
'''
# A scene, line by line: <Fx|y> is a free of one of these arenas, drawn, <Lx|y> one that is not its end (a loop's), <P> the end of the
# arena in an object, and `?` one that may be left out; ARENAS, CHANNEL, SEND, RECV, READ, LAST and WAIT are in TASK_LINES.
TASK_LINES = {
    'ARENAS': ['mut a = Arena.new(1024)', 'mut b = Arena.new(1024)', 'mut c = Arena.new(1024)', 'mut t = Arena.new(1024)'],
    'CHANNEL': ['mut ch: Channel<@T> = Channel.new(&c, 2)'],
    'SEND': ['const r#: Result<void> = ch.send(%s)', 'if r#.ok == false println(r#.error) end'],
    'RECV': ['const m#: Result<@T> = ch.recv(%s)'],
    'READ': ['if m#.ok println(touch(m#.value)) end'],
    'LAST': ['const z0: Result<void> = ch.send(mk(&t2))', 'if z0.ok == false println(z0.error) end'],   # a message there is, whatever became of the sender
    'WAIT': ['Time.sleepMillis(12)'],
}


def task_scenes(table):
    """{name: its lines}, the words of TASK_LINES written out."""
    out = {}
    for part in table.split('\n== ')[1:]:
        name, _, text = part.partition('\n'); out[name] = lines = []
        for l in text.rstrip('\n').split('\n'):
            word, _, arg = l.strip().partition(' ')
            lines += [l[:len(l) - len(l.lstrip())] + x.replace('%s', arg) for x in TASK_LINES[word]] if word in TASK_LINES else [l]
    return out


TASK_CHAN_SCENES = task_scenes('''
== here
ARENAS
CHANNEL
mut v: @T = mk(&a)
SEND v
<Fa?>
RECV &b
<Fa|b|c>
READ
== here_src
ARENAS
CHANNEL
mut v: @T = mk(&a)
SEND v
<Fa|c>
println(touch(v))
== here_same
ARENAS
mut ch: Channel<@T> = Channel.new(&a, 2)
mut v: @T = mk(&b)
SEND v
<Fb?>
RECV &a
<Fa|b>
READ
== loop
ARENAS
CHANNEL
for i in 0 .. 3
    mut v: @T = mk(&a)
    SEND v
    a.reset()
    RECV &b
    <Lb|a>
    READ
    <Lb|a>
end
== task_receives
ARENAS
CHANNEL
spawn(&t) rx(&ch, 40)
WAIT
mut v: @T = mk(&a)
SEND v
<Fa>
<Ft|c|t>
== task_receives_before
ARENAS
CHANNEL
spawn(&t) rx(&ch, 0)
WAIT
<Fc|a>
<Ft>
== task_sends
ARENAS
CHANNEL
spawn(&t) sx(&ch, 20)
WAIT
<Ft|c>
LAST
RECV &b
<Ft|b|c>
READ
== task_sends_given
ARENAS
CHANNEL
spawn(&t) sg(&ch, mk(&a), 50)
WAIT
<Fa|c|t>
<Fa|t>
LAST
RECV &b
READ
== chan_in_arena
ARENAS
mut pc: *Cx = Cx.alloc(&c)
pc.c = Channel.new(&b, 2)
spawn(&t) rx(&pc.c, 50)
WAIT
<Fc|t|b>
<Ft>
== chan_in_its_arena
ARENAS
mut pc: *Cx = Cx.alloc(&c)
pc.c = Channel.new(&c, 2)
spawn(&t) rx(&pc.c, 50)
WAIT
<Fc|t>
<Ft>
== chan_in_block
ARENAS
if one(1) == 1
    CHANNEL
    spawn(&t) rx(&ch, 50)
    WAIT
    <?Lt>
end
println(one(3))
<Ft>
== chan_from_fn
ARENAS
mut ch: Channel<@T> = mc(&c, &t)
WAIT
<Fc|t>
LAST
RECV &b
READ
<Ft>
== chan_arena_in_arena
ARENAS
mut pa: *Ax = Ax.alloc(&c)
pa.a = Arena.new(1024)
mut ch: Channel<@T> = Channel.new(&pa.a, 2)
<?P>
<Fc|a>
SEND mk(&a)
RECV &b
READ
== two_tasks
ARENAS
CHANNEL
spawn(&t) sx(&ch, 20)
spawn(&b) rx(&ch, 30)
WAIT
<Fc|t|b>
<Fb|t>
''')
TASK_SPAWN_SCENES = task_scenes('''
== value
ARENAS
mut v: @T = mk(&a)
spawn(&t) tk(v, 50)
WAIT
<Fa|t|a>
<Fa|t>
== value_same
ARENAS
spawn(&t) tk(mk(&t), 50)
WAIT
<Ft>
== value_then_read
ARENAS
mut v: @T = mk(&a)
spawn(&t) tk(v, 50)
WAIT
<Ft|a>
println(touch(v))
<Ft>
== address
ARENAS
mut v: @T = mk(&a)
spawn(&t) tr(&v, 50)
WAIT
<Fa|t>
<Fa|t>
== address_block
ARENAS
if one(1) == 1
    mut v: @T = mk(&a)
    spawn(&t) tr(&v, 50)
    WAIT
    <?Lt>
end
println(one(3))
<Ft>
<Fa>
== address_store
ARENAS
mut v: @T = mk(&a)
spawn(&t) tr(&v, 50)
WAIT
v = mk(&b)
<Fa|b|t>
<Ft>
== by_fn
ARENAS
st(&t, mk(&a))
WAIT
<Fa|t>
<Ft|a>
== by_fn_local
ARENAS
st2(&t, &a)
WAIT
println(one(4))
<Fa|t>
<Ft|a>
== two_arenas
ARENAS
mut p: *Arena = &t
if one(1) == 1 p = &b end
mut v: @T = mk(&a)
spawn(p) tk(v, 50)
WAIT
<Ft|b>
<Fa>
== loop
ARENAS
for i in 0 .. 3
    spawn(&t) tk(mk(&a), 30)
    WAIT
    <Lt|a>
    <La|t>
end
== loop_new
ARENAS
for i in 0 .. 2
    mut u = Arena.new(1024)
    spawn(&u) tk(mk(&a), 30)
    WAIT
    <?La>
    u.destroy()
    a.reset()
end
== dead
ARENAS
spawn(&t) tk(mk(&a), 5)
WAIT
<Ft|t|a>
spawn(&t) tk(mk(&b), 5)
WAIT
<Ft>
== arena_in_arena
ARENAS
mut pa: *Ax = Ax.alloc(&c)
pa.a = Arena.new(1024)
spawn(&pa.a) tk(mk(&a), 40)
WAIT
<?P>
<Fc|a>
<Fc|a>
''')
TASK_MORE = {'chan_from_fn': 'fn mc(c: *Arena, t: *Arena) -> Channel<@T> performs sync, stdio, time\n    mut ch: Channel<@T> = Channel.new(c, 2)\n    spawn(t) sx(&ch, 40)\n    return ch\nend\n',
 'by_fn': 'fn st(t: *Arena, m: @T) performs sync, stdio, time\n    spawn(t) tk(m, 50)\nend\n', 'by_fn_local': 'fn st2(t: *Arena, a: *Arena) performs sync, stdio, time\n    mut v: @T = mk(a)\n    spawn(t) tr(&v, 50)\nend\n'}
def task_text(rng, tn, sn, scenes):
    ty, decl, mk, touch, _, imp = TASK_TYPES[tn]; used = set(); ended = set()
    def ind(s, n=4): return ''.join(' ' * n + l + '\n' for l in s.split('\n') if l.strip())
    def free(x, inloop):
        way = rng.random()
        if inloop or way < .35: return x + '.reset()'
        if x in ended: return 'println(one(2))'
        if way < .75: ended.add(x); return x + '.destroy()'
        if way < .87: used.add('fin'); return 'fin(&%s)' % x
        if way < .93: return 'if one(1) == 1 %s.reset() end' % x
        used.add('may'); return 'may(&%s, one(%d))' % (x, rng.randrange(2))
    out = []
    for l in scenes[sn]:
        pre = l[:len(l) - len(l.lstrip())]; m = re.fullmatch(r'<(\??)([FLP])([a-z|]*)(\??)>', l.strip())
        if m:
            if (m[1] or m[4]) and rng.random() < .5: continue
            if m[2] == 'P': l = 'pa.a.destroy()'
            else: l = free(rng.choice(m[3].split('|')), m[2] == 'L')
            l = pre + l
        out.append(l)
    body = []; k = 0
    for l in out:
        if '#' in l and ('const r#' in l or 'const m#' in l): k += 1
        n = k
        if l.strip().startswith('if m#'): n = rm
        if 'const m#' in l: rm = k
        body.append(l.replace('#', str(n)))
    body = '\n'.join(body)
    end = [x for x in rng.sample('abct', 4) if x not in ended]
    if rng.random() < .8: end = [x for x in 'tabc' if x not in ended]   # the tasks' arena first, most times
    if '&t2' in body: body = 'mut t2 = Arena.new(1024)\n' + body + '\nt2.destroy()'
    body += '\n' + '\n'.join(x + '.destroy()' for x in end)
    more = TASK_MORE.get(sn, '')
    if sn == 'chan_from_fn' and rng.random() < .5: more = more.replace('    spawn(t) sx(&ch, 40)\n', '')
    if 'Cx' in body: more += 'struct Cx\n    c: Channel<@T>\nend\n'
    if 'Ax' in body: more += 'struct Ax\n    a: Arena\nend\n'
    if 'fin' in used: more += 'fn fin(a: *Arena)\n    a.reset()\nend\n'
    if 'may' in used: more += 'fn may(a: *Arena, i: i64)\n    if i == 1 a.reset() end\nend\n'
    tasks = TASK_CHAN if scenes is TASK_CHAN_SCENES else TASK_SPAWN
    out = TASK_IMPORT + imp + TASK_HEAD + decl + 'fn mk(a: *Arena) -> @T performs sync\n' + ind(mk) + 'end\nfn touch(v: @T) -> i64 performs sync\n' + ind(touch) + 'end\n' + tasks + more + 'fn main() performs stdio, sync, time\n' + ind(body) + 'end\n'
    return out.replace('@T', ty)


# ── files ─────────────────────────────────────────────────────────────────────────────────────────────────────
FILE_WORD = re.compile(r'[A-Za-z_]\w*')
FILE_HEAD = re.compile(r'^(?:pub )?(generic fn|generic struct|fn|struct|union|enum|machine|const|protocol|resource|compose|implement|test)\b\s*(.*)')
FILE_OWN = ('destroy', 'show', 'clone', 'hash', 'equal', 'equals', 'toString')   # what the compiler calls for a type, by the type's name


def file_decls(text):
    """(imports, [declaration]): a declaration is its annotation and comment lines, its head, and down to its `end`."""
    imps, out, cur, inside = [], [], [], False
    for l in text.split('\n'):
        if l.startswith(('import ', 'allow ')): imps.append(l); continue
        if not cur and (not l.strip() or l.startswith('//')): continue
        cur.append(l)
        m = None if inside else FILE_HEAD.match(l)
        if m and m[1] != 'const' and not re.search(r'\bend$', l): inside = True
        elif m or (inside and l == 'end'): out.append('\n'.join(cur)); cur = []; inside = False
    if cur: raise ValueError('it is no list of declarations: ' + cur[0])
    return imps, out


def file_decl(d):
    """(kind, name) of a declaration."""
    m = next(m for m in map(FILE_HEAD.match, d.split('\n')) if m); w = FILE_WORD.findall(m[2])
    return m[1], m[2] if m[1] == 'test' else '%s for %s' % (w[0], w[-1]) if m[1] == 'implement' else w[0]


class Split:
    """The program @text in up to @ways files: m1/m1.blz, m2/m2.blz and the entry, each importing those before it.

    A declaration goes to a file at random, but to none after a file that names it. What another file names is `pub`;
    one function and one struct of each file that stay private are given one name in all of them. A `const`, a method
    and an import are named in ways that no reading of the text settles, so the compiler is asked (write): what it says is
    private is made public, what it says is not used goes, and what it says a `pub` function fails with is written."""
    def __init__(s, text, r, ways):
        s.imps, s.ds = file_decls(text); s.nm = nm = [file_decl(d) for d in s.ds]; n = len(nm); at = {}
        for i, (_, name) in enumerate(nm): at.setdefault(name, []).append(i)
        types = {name for k, name in nm if k not in ('fn', 'generic fn', 'const', 'test', 'implement')}
        part = [name.split('_', 1) if k in ('fn', 'generic fn') and '_' in name else (None, None) for k, name in nm]
        said = [set(FILE_WORD.findall(d)) for d in s.ds]; uses = []
        for i in range(n):          # (`v.push(x)` names a method by its last part)
            uses.append({j for w in said[i] for j in at.get(w, [])} | {j for j in range(n) if part[j][0] in types and part[j][1] in said[i]}
                        | {j for j in range(n) if nm[j][0] == 'implement' and nm[j][1].split(' for ')[1] in said[i]})
        for i in range(n):          # what the compiler calls for a type goes where the type goes
            of = part[i][0] if part[i][1] in FILE_OWN else nm[i][1].split(' for ')[1] if nm[i][0] == 'implement' else None
            for j in at.get(of, []): uses[j].add(i)
        s.lv = lv = [ways if name == 'main' or k == 'test' else r.randrange(1, ways + 1) if r.random() < .5 else 1 for k, name in nm]
        moved = True
        while moved:
            moved = False
            for i in range(n):
                for j in uses[i]:
                    if lv[j] > lv[i]: lv[j] = lv[i]; moved = True
        s.used = sorted(set(lv)); s.path = {L: 'main.blz' if L == ways else 'm%d/m%d.blz' % (L, L) for L in s.used}
        pub = {j for i in range(n) for j in uses[i] if lv[i] != lv[j]}; todo = list(pub)
        while todo:                 # what the head of a public one names is public, and so is what the compiler calls for it
            i = todo.pop(); text = s.ds[i]
            if nm[i][0] in ('fn', 'generic fn'): text = '\n'.join(l for l in text.split('\n') if FILE_HEAD.match(l) or re.match(r' *(require|ensure)\b|@', l))
            more = {j for w in FILE_WORD.findall(text) for j in at.get(w, []) if nm[j][0] != 'test'} | {j for j in range(n) if part[j][0] == nm[i][1] and part[j][1] in FILE_OWN}
            todo += more - pub; pub |= more
        s.pubs = {nm[i][1] for i in pub}; s.same = {}
        for k, new in (('fn', 'same_fn'), ('struct', 'SameTy')):
            for L in s.used:
                c = [nm[i][1] for i in range(n) if lv[i] == L and nm[i][0] == k and nm[i][1] not in s.pubs | {'main'} and '_' not in nm[i][1] and not any(p[0] == nm[i][1] for p in part)]
                if c: s.same[L, r.choice(c)] = new
        s.std = {L: list(s.imps) for L in s.used}; s.own = {L: [M for M in s.used if M < L] for L in s.used}

    def files(s):
        out = {}
        for L in s.used:
            t = s.std[L] + ['import "%s%s"' % ('' if s.path[L] == 'main.blz' else '../', s.path[M]) for M in s.own[L]]
            for (k, name), d, v in zip(s.nm, s.ds, s.lv):
                if v != L: continue
                for (M, a), b in s.same.items():
                    if M == L: d = re.sub(r'\b%s\b' % a, b, d)
                if name in s.pubs and k not in ('implement', 'test'):
                    d = re.sub(r'(?m)^(?=%s\b)' % k, 'pub ', d, count=1)
                t.append(d)
            out[s.path[L]] = '\n'.join(t) + '\n'
        return out

    def told(s, error):
        """Mend what the compiler says of the files; False where it says something else."""
        L = next((L for L in s.used if re.search(re.escape(s.path[L]) + r':\d', error)), None)
        if L and 'E_UNUSED_IMPORT' in error:
            q = re.search(r'E_UNUSED_IMPORT[^"]*"([^"]+)"', error); base = q[1].split('/')[-1] if q else '?'
            for l in s.std[L]:
                if '/' + base in l: s.std[L].remove(l); return True
            for M in s.own[L]:
                if s.path[M].endswith(base): s.own[L].remove(M); return True
        q = re.search(r'E_ERROR_SET: `(\w+)`.* hint: Write `-> ([^`]+)`', error); i = next((i for i, (k, name) in enumerate(s.nm) if q and name == q[1] and k in ('fn', 'generic fn')), None)
        if i is not None:
            head, _, rest = s.ds[i].partition('\n'); j = head.find(' -> '); e = re.search(r'( allocs| performs .*)?$', head)
            s.ds[i] = head[:j if j >= 0 else e.start()] + ' -> ' + q[2] + e[0] + '\n' + rest; return True
        q = re.search(r'E_ERROR_SET: .* hint: .*declare it `pub enum (\w+)`', error)
        if q and q[1] not in s.pubs: s.pubs.add(q[1]); return True
        if re.search(r'E_PRIVATE|E_PRIV_LEAK', error):
            for w in re.findall(r"['`](?:\w+ )?(\w+)", error)[::-1]:
                if w not in s.pubs and any(name == w for _, name in s.nm): s.pubs.add(w); s.same = {k: v for k, v in s.same.items() if k[1] != w}; return True
        return False


# Two modules, m1 and m2, that each declare one private name (`same`, or `Same`), and one public function that uses it
# (GO: m1_go, m2_go). By m1's `main` reads freed memory, and by m2's it doesn't: `other` is a use of the other one that is
# safe by either. So a name that is taken for the other module's shows whichever of the two `main` calls.
SAME_BASE = '''pub struct N
    v: i64
    x: *N
end
pub fn nod(a: *Arena, v: i64) -> *N
    mut n: *N = N.alloc(a)
    n.v = v
    return n
end
'''
SAME_C = '''#ifndef SAME_H
#define SAME_H
#include <stdint.h>
static N* same_n;
static inline void x_reset(Arena* a) { Arena_reset(a); }
static inline void x_look(Arena* a) { (void)a; }
static inline void x_keep(N* n) { same_n = n; }
static inline void x_drop(N* n) { (void)n; }
static inline int64_t x_read(void) { return same_n ? same_n->v : 0; }
#endif
'''
SAME = '''
== fn
-- m1
fn same(a: *Arena)
    a.reset()
end
pub fn GO(a: *Arena, n: *N)
    if n.v > 0 same(a) end
end
-- m2
fn same(a: *Arena)
    if a.footprint() < 0 println(1) end
end
pub fn GO(a: *Arena, n: *N) performs stdio
    if n.v > 0 same(a) end
end
-- main
const n: *N = nod(&a, 1)
GO(&a, n)
println(n.v)
a.destroy()
-- other
GO(&a, nod(&a, 1))
== method
-- m1
fn N_same(n: *N, a: *Arena)
    a.reset()
end
pub fn GO(a: *Arena, n: *N)
    n.same(a)
end
-- m2
fn N_same(n: *N, a: *Arena) performs stdio
    println(n.v)
end
pub fn GO(a: *Arena, n: *N) performs stdio
    n.same(a)
end
-- main
const n: *N = nod(&a, 1)
GO(&a, n)
println(n.v)
a.destroy()
-- other
GO(&a, nod(&a, 1))
== vecmethod
-- m1
fn Vec_same(v: *Vec<*N>, n: *N)
    v.push(n)
end
pub fn GO(v: *Vec<*N>, n: *N)
    Vec_same(v, n)
end
-- m2
fn Vec_same(v: *Vec<*N>, n: *N) performs stdio
    println(v.length + n.v)
end
pub fn GO(v: *Vec<*N>, n: *N) performs stdio
    Vec_same(v, n)
end
-- main
mut v: Vec<*N> = Vec.new(&k, 2)
GO(&v, nod(&a, 1))
a.destroy()
if v.length > 0 println(v[0].v) end
-- other
mut v: Vec<*N> = Vec.new(&k, 2)
GO(&v, nod(&k, 1))
== cleanup
-- m1
@derive(Destroy)
struct Same
    n: *N
end
fn Same_destroy(s: *Same) performs stdio
    println(s.n.v)
end
pub fn GO(a: *Arena, n: *N) performs stdio
    mut z: *Same = Same_allocTracked(a)
    z.n = n
end
-- m2
@derive(Destroy)
struct Same
    n: *N
    m: i64
end
fn Same_destroy(s: *Same) performs stdio
    println(5)
end
pub fn GO(a: *Arena, n: *N) performs stdio
    mut z: *Same = Same_allocTracked(a)
    z.m = n.v
end
-- main
GO(&k, nod(&a, 1))
a.destroy()
-- other
GO(&k, nod(&k, 1))
== cleanupfield
-- m1
@derive(Destroy)
struct Same
    n: *N
    m: i64
end
fn Same_destroy(s: *Same) performs stdio
    println(s.n.v)
end
pub fn GO(a: *Arena, n: *N) performs stdio
    mut z: *Same = Same_allocTracked(a)
    z.n = n
end
-- m2
@derive(Destroy)
struct Same
    n: i64
    m: i64
end
fn Same_destroy(s: *Same) performs stdio
    println(s.n)
end
pub fn GO(a: *Arena, n: *N) performs stdio
    mut z: *Same = Same_allocTracked(a)
    z.n = n.v
end
-- main
GO(&k, nod(&a, 1))
a.destroy()
-- other
GO(&k, nod(&k, 1))
== struct
-- m1
struct Same
    n: *N
end
pub fn GO(a: *Arena, k: *Arena, b: *Arena) -> i64
    mut s: *Same = Same.alloc(k)
    s.n = nod(a, 3)
    b.reset()
    return s.n.v
end
-- m2
struct Same
    n: i64
end
pub fn GO(a: *Arena, k: *Arena, b: *Arena) -> i64
    mut s: *Same = Same.alloc(k)
    s.n = nod(a, 3).v
    b.reset()
    return s.n
end
-- main
println(GO(&a, &k, &a))
a.destroy()
-- other
mut z = Arena.new(64)
println(GO(&a, &k, &z))
z.destroy()
== boxed
-- m1
struct Same
    n: *N
end
pub fn GO(a: *Arena, k: *Arena, b: *Arena) -> i64
    mut v: Vec<Same> = Vec.new(k, 1)
    v.push(Same { n: nod(a, 3) })
    b.reset()
    return v[0].n.v
end
-- m2
struct Same
    n: i64
end
pub fn GO(a: *Arena, k: *Arena, b: *Arena) -> i64
    mut v: Vec<Same> = Vec.new(k, 1)
    v.push(Same { n: nod(a, 3).v })
    b.reset()
    return v[0].n
end
-- main
println(GO(&a, &k, &a))
a.destroy()
-- other
mut z = Arena.new(64)
println(GO(&a, &k, &z))
z.destroy()
== genfn
-- m1
generic fn same<T>(v: *Vec<T>, x: T)
    v.push(x)
end
pub fn GO(v: *Vec<*N>, n: *N)
    same<*N>(v, n)
end
-- m2
generic fn same<T>(v: *Vec<T>, x: T)
    if v.length > 0 v.truncate(0) end
end
pub fn GO(v: *Vec<*N>, n: *N)
    same<*N>(v, n)
end
-- main
mut v: Vec<*N> = Vec.new(&k, 2)
GO(&v, nod(&a, 1))
a.destroy()
if v.length > 0 println(v[0].v) end
-- other
mut v: Vec<*N> = Vec.new(&k, 2)
GO(&v, nod(&k, 1))
== genst
-- m1
generic struct Same<T>
    p: *T
    n: i64
end
pub fn GO(a: *Arena, k: *Arena, b: *Arena) -> i64
    mut s: *Same<N> = arenaAllocTyped(k, 1, Same<N>)
    s.p = nod(a, 3)
    b.reset()
    return s.p.v
end
-- m2
generic struct Same<T>
    p: i64
    n: i64
end
pub fn GO(a: *Arena, k: *Arena, b: *Arena) -> i64
    mut s: *Same<N> = arenaAllocTyped(k, 1, Same<N>)
    s.p = nod(a, 3).v
    b.reset()
    return s.p
end
-- main
println(GO(&a, &k, &a))
a.destroy()
-- other
mut z = Arena.new(64)
println(GO(&a, &k, &z))
z.destroy()
== union
-- m1
union Same
    P(*N)
    I(i64)
end
pub fn GO(a: *Arena, k: *Arena, b: *Arena) -> i64
    const s: Same = Same.P(nod(a, 3))
    b.reset()
    match s
        case Same.P(p) => return p.v
        case Same.I(i) => return i
    end
end
-- m2
union Same
    P(i64)
    I(i64)
end
pub fn GO(a: *Arena, k: *Arena, b: *Arena) -> i64
    const s: Same = Same.P(nod(a, 3).v)
    b.reset()
    match s
        case Same.P(p) => return p
        case Same.I(i) => return i
    end
end
-- main
println(GO(&a, &k, &a))
a.destroy()
-- other
mut z = Arena.new(64)
println(GO(&a, &k, &z))
z.destroy()
== clone
-- m1
@derive(Clone)
struct Same
    n: *N
end
pub fn GO(a: *Arena, k: *Arena, b: *Arena) -> i64
    const s: Same = Same { n: nod(a, 3) }
    const c: Same = Same_clone(&s, k)
    b.reset()
    return c.n.v
end
-- m2
@derive(Clone)
struct Same
    n: string
end
pub fn GO(a: *Arena, k: *Arena, b: *Arena) -> i64
    const s: Same = Same { n: "ab".concat(a, "c") }
    const c: Same = Same_clone(&s, k)
    b.reset()
    return c.n.length
end
-- main
println(GO(&a, &k, &a))
a.destroy()
-- other
mut z = Arena.new(64)
println(GO(&a, &k, &z))
z.destroy()
== shared_generic
-- base
pub generic struct Box<T>
    x: *T
end
pub generic fn box<T>(k: *Arena, v: T) -> Box<T>
    mut p: *T = arenaAllocTyped(k, 1, T)
    *p = v
    return Box<T> { x: p }
end
-- m1
struct Same
    n: *N
end
pub fn GO(a: *Arena, k: *Arena, b: *Arena) -> i64
    const bx: Box<Same> = box<Same>(k, Same { n: nod(a, 3) })
    b.reset()
    return bx.x.n.v
end
-- m2
struct Same
    n: i64
end
pub fn GO(a: *Arena, k: *Arena, b: *Arena) -> i64
    const bx: Box<Same> = box<Same>(k, Same { n: nod(a, 3).v })
    b.reset()
    return bx.x.n
end
-- main
println(GO(&a, &k, &a))
a.destroy()
-- other
mut z = Arena.new(64)
println(GO(&a, &k, &z))
z.destroy()
== extern : stdio, unsafe
-- m1
@extern(header: "x.h", symbol: "x_reset")
@writes(none) @keeps(none) @frees(a)
fn same(a: *Arena) performs unsafe
end
pub fn GO(a: *Arena) performs unsafe
    same(a)
end
-- m2
@extern(header: "x.h", symbol: "x_look")
@writes(none) @keeps(none) @frees(none)
fn same(a: *Arena) performs unsafe
end
pub fn GO(a: *Arena) performs unsafe
    same(a)
end
-- main
const n: *N = nod(&a, 1)
GO(&a)
println(n.v)
a.destroy()
-- other
GO(&a)
== extern_keep : stdio, unsafe
-- base
@extern(header: "x.h", symbol: "x_read")
@writes(none) @frees(none)
pub fn x_read() -> i64 performs unsafe
end
-- m1
@extern(header: "x.h", symbol: "x_keep")
@writes(none) @keeps(n) @frees(none)
fn same(n: *N) performs unsafe
end
pub fn GO(n: *N) performs unsafe
    same(n)
end
-- m2
@extern(header: "x.h", symbol: "x_drop")
@writes(none) @keeps(none) @frees(none)
fn same(n: *N) performs unsafe
end
pub fn GO(n: *N) performs unsafe
    same(n)
end
-- main
GO(nod(&a, 1))
a.destroy()
println(x_read())
-- other
GO(null)
== task : stdio, sync, time
-- m1
fn same(n: *N, w: i64) performs time, stdio, sync
    Time.sleepMillis(w)
    println(n.v)
end
pub fn GO(t: *Arena, n: *N) performs time, stdio, sync
    spawn(t) same(n, 50)
end
-- m2
fn same(n: i64, w: i64) performs time, stdio, sync
    Time.sleepMillis(w)
    println(n + w)
end
pub fn GO(t: *Arena, n: *N) performs time, stdio, sync
    spawn(t) same(n.v, 50)
end
-- main
mut t = Arena.new(256)
GO(&t, nod(&a, 1))
Time.sleepMillis(10)
a.destroy()
t.destroy()
-- other
GO(&a, nod(&k, 1))
== const
-- m1
const SAME: i64 = 1
pub fn GO(a: *Arena)
    if SAME == 1 a.reset() end
end
-- m2
const SAME: i64 = 2
pub fn GO(a: *Arena) performs stdio
    if SAME == 1 println(1) end
end
-- main
const n: *N = nod(&a, 1)
GO(&a)
println(n.v)
a.destroy()
-- other
GO(&a)
'''


def same_names():
    """Each kind of SAME, by m1 and by m2, its modules imported in either order, in directories whose names differ by one and by a `/`."""
    out = []; ind = lambda t: ''.join('    ' + l + '\n' for l in t.split('\n') if l); arenas = 'mut a = Arena.new(256)\nmut k = Arena.new(256)\n'
    for part in SAME.split('\n== ')[1:]:
        head, *rest = re.split(r'\n-- (\w+)\n', part.rstrip('\n')); kind, _, eff = head.partition(' : '); eff = eff or 'stdio'; t = dict(zip(rest[::2], rest[1::2]))
        named = lambda text: re.search(r'\bN\b|\bnod\(|\bbox<|\bx_read\(', text)          # what base/ declares
        for by, want in ((1, 'REJECTED'), (2, 'ACCEPTED')):
            for order in (1, -1):
                for dirs in (('d1', 'd2'), ('d_1', 'd/1')):
                    files = {'base/base.blz': SAME_BASE + t.get('base', '') + '\n'}
                    std = lambda text: 'import "std/concurrency.blz"\n' if 'Time.sleepMillis' in text else ''
                    for i, d in enumerate(dirs, 1):
                        m = t['m%d' % i]; files[d + '/m.blz'] = ('import "%sbase/base.blz"\n' % ('../' * (d.count('/') + 1)) if named(m) else '') + std(m) + m.replace('GO', 'm%d_go' % i) + '\n'
                    main, other = t['main'].replace('GO', 'm%d_go' % by), t['other'].replace('GO', 'm%d_go' % (3 - by))
                    files['main.blz'] = ('import "base/base.blz"\n' if named(main + other) else '') + std(main) + ''.join('import "%s/m.blz"\n' % d for d in dirs[::order]) + 'fn main() performs %s\n' % eff \
                        + ind(arenas + main + '\nk.destroy()\nif one(1) == 2 other() end') + 'end\nfn one(i: i64) -> i64\n    return i\nend\nfn other() performs %s\n' % eff + ind(arenas + other + '\na.destroy()\nk.destroy()') + 'end\n'
                    if 'x.h' in ''.join(files.values()): files.update({p + 'x.h': SAME_C for p in ('', 'base/', dirs[0] + '/', dirs[1] + '/')})
                    out.append(Drawn('same_%s_%s_%s%s' % (kind, 'm%d' % by, 'ab' if order == 1 else 'ba', '_' if '/' in dirs[1] else ''), files, want=want))
    return out


# ── types ─────────────────────────────────────────────────────────────────────────────────────────────────────
class Types:
    """Three to five struct types that lead to each other: by a pointer, a Vec of pointers, a member held by value, a union of
    two pointers, a text, the address of a number, an *Arena. Two to four functions store by paths of up to two steps, in what
    they are handed or make, call each other and themselves; main makes the objects, links them, calls, frees one arena, and reads
    by five steps all that it kept elsewhere."""

    def __init__(s, r):
        s.r, s.n, s.k, s.fns, s.unions = r, r.randint(3, 5), 0, [], []
        s.of = {}                       # type -> [(member, what it is, of which type)]
        for i in range(s.n):
            ms = [('v', 'int', None)] + [('p%d' % k, 'ptr', r.randrange(s.n)) for k in range(r.randint(1, 3))]
            for odds, m in ((.4, ('t', 'text', None)), (.35, ('w', 'vec', r.randrange(s.n))), (.2, ('q', 'num', None)), (.2, ('ar', 'arena', None))):
                if r.random() < odds:
                    ms.append(m)
            if i and r.random() < .35:
                ms.append(('b', 'val', r.randrange(i)))
            if r.random() < .25:
                s.unions.append(r.sample(range(s.n), 2))
                ms.append(('u', 'union', len(s.unions) - 1))
            r.shuffle(ms)
            s.of[i] = ms

    def ty(s, kind, x):
        return {'int': 'i64', 'ptr': '*S%s', 'text': 'string', 'vec': 'Vec<*S%s>', 'val': 'S%s', 'num': '*i64', 'union': 'U%s', 'arena': '*Arena'}[kind].replace('%s', str(x))

    def name(s):
        s.k += 1
        return 'x%d' % s.k

    def made(s, v, t, a):
        """The lines that make a T in arena @a, each member something that can be read."""
        def fill(at, u):
            for m, kind, x in s.of[u]:
                if kind == 'val':
                    yield from fill('%s.%s' % (at, m), x)
                elif kind in ('text', 'num', 'union'):
                    yield '%s.%s = %s' % (at, m, {'text': '""', 'num': '&%s.v' % at, 'union': 'U%s.X(null)' % x}[kind])
        return ['mut %s: *S%d = S%d.alloc(%s)' % (v, t, t, a), *fill(v, t)]

    def walk(s, env, out, steps):
        """(a pointer that is not null, its type), up to @steps steps from one in @env; the lines go to @out, and leave the function where a step finds null."""
        v, t = s.r.choice(env)
        for _ in range(s.r.randint(0, steps)):
            ways = [m for m in s.of[t] if m[1] in ('ptr', 'vec', 'val', 'union')]
            if not ways:
                break
            m, kind, x = s.r.choice(ways)
            y, at = s.name(), '%s.%s' % (v, m)
            if kind == 'val':
                out.append('const %s: *S%d = &%s' % (y, x, at))
            elif kind == 'vec':
                out += ['if %s.length == 0 return 0 end' % at, 'const %s: *S%d = %s[%s.length - 1]' % (y, x, at, at)]
            elif kind == 'ptr':
                out += ['const %s: *S%d = %s' % (y, x, at), 'if %s == null return 0 end' % y]
            else:
                w = s.r.randrange(2)
                out += ['mut %s: *S%d = null' % (y, s.unions[x][w]), 'match ' + at, '    case U%d.%s(z) => %s = z' % (x, 'XY'[w], y), '    case _ => return 0', 'end', 'if %s == null return 0 end' % y]
                x = s.unions[x][w]
            v, t = y, x
        return v, t

    def store(s, env, arenas, out):
        v, t = s.walk(env, out, 2)
        m, kind, x = s.r.choice([m for m in s.of[t] if m[1] != 'val'])
        at, a = '%s.%s' % (v, m), s.r.choice(arenas) if arenas else None
        if kind == 'int':
            out.append('%s = %d' % (at, s.r.randint(1, 9)))
        elif kind == 'num':
            out.append('%s = &%s.v' % (at, s.walk(env, out, 2)[0]))
        elif kind == 'arena':
            out += ['%s = %s' % (at, a)] if a else []
        elif kind == 'text':
            if a and s.r.random() < .7:
                out.append('%s = "ab".concat(%s, "cd")' % (at, a))
            else:
                w, u = s.walk(env, out, 2)
                out += ['%s = %s.t' % (at, w)] if any(k == 'text' for _, k, _ in s.of[u]) else []
        else:
            if kind == 'union':
                w = s.r.randrange(2)
                held, x = 'U%d.%s(%%s)' % (x, 'XY'[w]), s.unions[x][w]
            for _ in range(4):
                tried = []
                got, u = s.walk(env, tried, 2)
                if u == x:
                    out += tried
                    break
            else:
                if not a:
                    return
                got = s.name()
                out += s.made(got, x, a)
            if kind == 'vec':
                out += ['%s = Vec.new(%s, 2)' % (at, a), '%s.push(%s)' % (at, got)] if a and s.r.random() < .4 else ['if %s.capacity > 0 %s.push(%s) end' % (at, at, got)]
            else:
                out.append('%s = %s' % (at, held % got if kind == 'union' else got))

    def call(s, env, arenas, out):
        i, takes, arena = s.r.choice(s.fns)
        if arena and not arenas:
            return
        args = []
        for t in takes:
            for _ in range(6):
                tried = []
                v, u = s.walk(env, tried, 1)
                if u == t:
                    out += tried
                    args.append(v)
                    break
            else:
                return
        out.append('f%d(2, %s)' % (i, ', '.join(args + ([s.r.choice(arenas)] if arena else []))))

    def fn(s, i):
        env, arenas, out = [('a%d' % k, s.r.randrange(s.n)) for k in range(s.r.randint(1, 3))], ['w'] if s.r.random() < .7 else [], []
        for _ in range(s.r.randint(1, 4)):
            (s.call if s.fns and s.r.random() < .35 else s.store)(env, arenas, out)
        if s.r.random() < .25:
            out.append('if n > 0 f%d(n - 1, %s) end' % (i, ', '.join([s.r.choice([v for v, u in env if u == t]) for _, t in env] + arenas)))
        s.fns.append((i, [t for _, t in env], bool(arenas)))
        return s.body('fn f%d(n: i64, %s) -> i64' % (i, ', '.join(['%s: *S%d' % e for e in env] + ['w: *Arena'] * len(arenas))), out)

    @staticmethod
    def body(head, lines, end='return 0'):
        return '\n'.join([head] + ['    ' + l for l in lines + ([end] if end else [])] + ['end']) + '\n'

    def show(s, t):
        out = ['if o == null or d == 0 return 0 end', 'mut s: i64 = o.v']
        for m, kind, x in s.of[t]:
            at = 'o.' + m
            out += {'ptr': ['s = s + show%s(%s, d - 1)' % (x, at)], 'val': ['s = s + show%s(&%s, d - 1)' % (x, at)], 'num': ['s = s + *' + at],
                    'text': ['for i in 0 .. %s.length' % at, '    if %s[i] == 97 s = s + 1 end' % at, 'end'],
                    'vec': ['for i in 0 .. %s.length' % at, '    s = s + show%s(%s[i], d - 1)' % (x, at), 'end']}.get(kind, [])
            if kind == 'union':
                out += ['match ' + at] + ['    case U%d.%s(z) => s = s + show%d(z, d - 1)' % (x, 'XY'[w], s.unions[x][w]) for w in (0, 1)] + ['end']
        return s.body('fn show%d(o: *S%d, d: i64) -> i64' % (t, t), out, 'return s')

    def text(s):
        r = s.r
        src = ''.join('struct S%d\n%send\n' % (i, ''.join('    %s: %s\n' % (m, s.ty(k, x)) for m, k, x in s.of[i])) for i in s.of)
        src += ''.join('union U%d\n    X(*S%d)\n    Y(*S%d)\nend\n' % (i, *u) for i, u in enumerate(s.unions))
        src += ''.join(map(s.show, s.of)) + ''.join(s.fn(i) for i in range(r.randint(2, 4)))
        objs = [('o%d' % i, r.randrange(s.n), r.choice(['ambient'] * 7 + ['&w1', '&w2'])) for i in range(r.randint(4, 7))]
        env, out = [(v, t) for v, t, _ in objs], []
        for v, t, a in objs:
            out += s.made(v, t, a)
        for v, t, _ in objs:
            for m, kind, x in s.of[t]:
                has = [o for o, u, a in objs if u == (s.unions[x][0] if kind == 'union' else x) and (a == 'ambient' or r.random() < .1)]
                if kind == 'text':
                    out.append('%s.%s = "ab"' % (v, m))
                elif has and r.random() < .85:
                    at, o = '%s.%s' % (v, m), r.choice(has)
                    out += {'ptr': ['%s = %s' % (at, o)], 'union': ['%s = U%s.X(%s)' % (at, x, o)], 'vec': [at + ' = Vec.new(ambient, 2)', '%s.push(%s)' % (at, o)]}.get(kind, [])
        # (Each act is a function: one whose step finds null ends itself, and not main.)
        for i in range(r.randint(3, 7)):
            act = []
            (s.call if r.random() < .7 else s.store)(env, ['w1', 'w2', 'w3'], act)
            src += s.body('fn act%d(%s, w1: *Arena, w2: *Arena, w3: *Arena) -> i64' % (i, ', '.join('%s: *S%d' % e for e in env)), act)
            out.append('act%d(%s, &w1, &w2, ambient)' % (i, ', '.join(v for v, _ in env)))
        gone, left = r.sample(('w1', 'w2'), 2)
        out += [gone + '.reset()'] * r.randrange(2) + [gone + '.destroy()'] + ['println(show%d(%s, 5))' % (t, v) for v, t, a in objs if a != '&' + gone]
        return src + s.body('fn main()', ['mut w1 = Arena.new(4096)', 'mut w2 = Arena.new(4096)'] + out + [left + '.destroy()'], None)


# ── member ────────────────────────────────────────────────────────────────────────────────────────────────────
MEMBER_HEAD = """struct N
    v: i64
    n: *N
end
struct In
    a: *N
    b: *N
    k: *In
end
struct Out
    a: *N
    b: *N
    i: In
    k: *In
    t: string
end
struct H
    o: *Out
    i: *In
    vo: Vec<Out>
    vp: Vec<*Out>
end
fn nod(a: *Arena, v: i64) -> *N
    mut n: *N = N.alloc(a)
    n.v = v
    return n
end
"""
MEMBER_WAYS = ('whole', 'inner', 'deep', 'kept', 'kept_inner', 'row', 'row_kept', 'row_ptr', 'swapped', 'twice', 'through')


def member_text(r):
    """A callee makes an object with six pointer members and a text, on two levels that share their names, each in one of up to
    three arenas, and gives it to main in one of MEMBER_WAYS; main frees one or two arenas and reads ONE member."""
    way = r.choice(MEMBER_WAYS)
    keeps, inner = way in ('kept', 'kept_inner', 'row_kept'), way in ('inner', 'deep', 'kept_inner')
    some = lambda: r.choice(('x', 'y')) if r.random() < .35 else 'nod(%s, %d)' % (r.choice('kqs'), r.randint(1, 9))
    at = ['a', 'b', 'i.a', 'i.b', 'k.a', 'k.b']
    r.shuffle(at)
    out = ['mut o: *Out = Out.alloc(k)', 'o.k = In.alloc(%s)' % r.choice('kkq')]
    out += ['o.%s = %s' % (m, some() if r.random() < .85 else 'nod(k, 3)') for m in at] + ['o.t = "ab".concat(%s, "c")' % r.choice('kqs')]
    if r.random() < .3:
        out += ['const z: *N = o.' + at[0], 'o.%s = o.%s' % (at[0], at[1]), 'o.%s = z' % at[1]]
    if r.random() < .25:
        out.append('if x.v == 7 o.%s = y end' % r.choice(at))
    gives = {'inner': '&o.i', 'deep': 'o.k', 'row': '&v[%d]' % r.randrange(2), 'row_ptr': 'v[0]'}.get(way, 'o')
    read = {'kept': 'h.o', 'kept_inner': 'h.i'}.get(way)
    if way == 'kept':
        out.append('h.o = o')
    elif way == 'kept_inner':
        out.append('h.i = ' + r.choice(('&o.i', 'o.k')))
    elif way == 'row_kept':
        out.append(r.choice(('h.vp.push(o)', 'h.vo.push(raw(o[0]))')))
        read = 'h.vp[0]' if 'vp' in out[-1] else '&h.vo[0]'
    elif way == 'row':
        out += ['mut v: Vec<Out> = Vec.new(k, 2)', 'v.push(raw(o[0]))', 'v.push(Out { a: %s, b: %s, i: In { a: %s, b: %s, k: null }, k: o.k, t: "x" })' % (some(), some(), some(), some())]
    elif way == 'row_ptr':
        out += ['mut v: Vec<*Out> = Vec.new(k, 2)', 'v.push(o)']
    ty, takes = '*In' if inner else '*Out', ('h: *H, ' if keeps else '') + 'k: *Arena, q: *Arena, s: *Arena, x: *N, y: *N'
    src = MEMBER_HEAD + Types.body('fn mk(%s)%s' % (takes, '' if keeps else ' -> ' + ty), out, None if keeps else 'return ' + gives)
    if way == 'through':
        src += Types.body('fn mk2(%s) -> *Out' % takes, [], 'return mk(k, q, s, y, x)')
    if way == 'swapped':
        src += Types.body('fn swap(o: *Out)', ['const z: *N = o.a', 'o.a = o.b'], 'o.b = z')
    m = r.choice(('a', 'b') if inner else at + ['t'])
    shown = m != 't' and r.random() < .35
    if shown:
        src += Types.body('fn show(o: %s) -> i64' % ty, [], 'return o.%s.v' % m)
    arenas = r.sample(('k1', 'q1', 's1'), 3) if r.random() < .75 else [r.choice(('k1', 'q1'))] * 2 + ['s1']
    args = ', '.join(['&' + a for a in arenas] + ['nod(&%s, %d)' % (r.choice(('q1', 's1', 'w1')), i) for i in (1, 2)])
    do = ['mut %s = Arena.new(4096)' % a for a in ('k1', 'q1', 's1', 'w1')]
    if keeps:
        do += ['mut h: H = H { o: null, i: null, vo: Vec.new(ambient, 2), vp: Vec.new(ambient, 2) }', 'mk(&h, %s)' % args, 'const u: %s = %s' % (ty, read)]
    else:
        if way == 'twice':
            do += ['const u0: *Out = mk(%s)' % args, 'println(u0.a.v)']
        do += ['const u: %s = %s(%s)' % (ty, 'mk2' if way == 'through' else 'mk', args)] + ['swap(u)'] * (way == 'swapped')
    do += [a + '.reset()' for a in r.sample(('q1', 's1', 'w1'), r.randint(1, 2))]
    do.append('println(%s)' % ('show(u)' if shown else 'u.t' if m == 't' else 'u.%s.v' % m))
    return src + Types.body('fn main()', do + [a + '.destroy()' for a in ('k1', 'q1', 's1', 'w1')], None)


# ── joins ─────────────────────────────────────────────────────────────────────────────────────────────────────
JOIN_HEAD = """struct N
    v: string
    l: *N
end
struct H
    p: *N
    q: *N
end
fn mk(k: *Arena, i: i64) -> *N
    const e: *N = N.alloc(k)
    e.v = String.fromInt(k, i)
    e.l = null
    return e
end
fn rd(e: *N)
    if e != null println(e.v) end
end
"""
# A number that the compiler can't know: a run is asked with each of Drawn.numbers in its place.
A_NUMBER = '(Stdin.readLine(ambient, 8) ?? "0").toInt() ?? 0'


class Joins:
    """A function `lf` leads one slot to another only where two of its six arguments are one object. Above it, functions call it on
    one path, in a loop, in a closure, by a cleanup and in recursions of one to three functions; each joins other arguments, which
    makes nothing. The call in main joins the two that matter, or doesn't, and main reads the slot after the free."""
    SLOTS = ['x%d' % i for i in range(6)]

    def __init__(s, r):
        s.r, s.fns, s.k = r, [], 0
        s.a, s.b = r.sample(range(6), 2)

    def args(s, odds=.45, real=False):
        names, r = list(s.SLOTS), s.r
        if real:
            i, j = sorted((s.a, s.b))
            names[j] = names[i]
        elif r.random() < odds:
            i, j = sorted(r.sample(range(6), 2))
            if not {i, j} & {s.a, s.b}:
                names[j] = names[i]
        return names

    def fn(s, name, body):
        s.fns += ['fn %s(%s, k: *Arena, c: i64)' % (name, ', '.join(x + ': *H' for x in s.SLOTS))] + ['    ' + l for l in body] + ['end']

    def call(s, name, c='c', odds=.45):
        return '%s(%s, k, %s)' % (name, ', '.join(s.args(odds)), c)

    def on_path(s, t):
        """@t where it may run, or runs for sure."""
        v, x = s.r.randint(0, 3), s.r.random()
        s.k += 1
        for odds, lines in ((.22, ['if c == %d' % v, '    ' + t, 'end']), (.32, ['if c > %d' % v, '    ' + t, 'else', '    println(c)', 'end']),
                            (.42, ['if c == %d return end' % v, t]), (.52, ['for i%d in 0 .. c' % s.k, '    ' + t, 'end']),
                            (.60, ['match c', '    case %d => %s' % (v, t), '    case _ => println(0)', 'end']),
                            (.68, ['println(once(fn() -> i64', '    if c == %d %s end' % (v, t), '    return 1', 'end))']),
                            (.76, ['const ok%d: bool = c > %d' % (s.k, v), 'if ok%d println(1) end' % s.k, 'if ok%d' % s.k, '    ' + t, 'end']),
                            (.82, ['defer println(c)', 'if c != %d' % v, '    ' + t, 'end'])):
            if x < odds:
                return lines
        return [t]

    def recursion(s, level, down):
        """One, two or three functions that call each other, and @down before or after that."""
        r, (a, b, c) = s.r, ('%s%d' % (x, level) for x in 'ruw')
        k = r.choice((1, 1, 1, 2, 2, 3))
        work = [s.on_path(s.call(down)) if r.random() < .35 else [s.call(down)] for _ in range(k)]

        def again(name):
            t = s.call(name, 'c - 1', .35)
            return ['if c > 0 %s end' % t] if r.random() < .7 else ['if c <= 0 return end', t]
        if k == 1:
            s.fn(a, work[0] + again(a) if r.random() < .5 else again(a) + work[0])
        elif k == 2:
            s.fn(a, (work[0] if r.random() < .5 else []) + again(b))
            s.fn(b, work[1] + again(a))
        else:
            s.fn(a, again(b))
            s.fn(b, again(c) + (work[1] if r.random() < .5 else []))
            s.fn(c, work[2] + again(a) + (again(b) if r.random() < .4 else []))
        return a

    def text(s):
        r, xs = s.r, s.SLOTS
        others = [i for i in range(6) if i not in (s.a, s.b)]
        r.shuffle(others)
        leaf = ['x%d.p = x%d.p' % (others[0], others[1]), 'x%d.p = x%d.p' % (others[2], others[3])][:r.randint(1, 2)]
        leaf.append('if x%d.p != null x%d.p.l = mk(k, 1) end' % (s.a, s.a))
        r.shuffle(leaf)
        s.fn('lf', leaf + ['if x%d.p != null x%d.q = x%d.p.l end' % (s.b, s.b, s.b)])
        down = s.recursion(1, 'lf')
        for level in range(2, 2 + r.randint(1, 3)):
            if r.random() < .22:
                down = s.recursion(level, down)
                continue
            body = [s.call('lf', odds=.9)] if r.random() < .3 else []
            body += s.on_path(s.call(down, r.choice(('c', 'c', 'c', '2', 'c + 1'))))
            s.fn('y%d' % level, body)
            down = 'y%d' % level
        names = s.args(.5, r.random() < .6)
        mine = ['&h' + x[1:] for x in names]
        top, src = ['%s(%s, &own, n)' % (down, ', '.join(mine))], ''
        if r.random() < .2:
            src = '@derive(Destroy)\nstruct Dt\n%s    k: *Arena\n    c: i64\nend\nfn Dt_destroy(self: *Dt)\n    %s(%s, self.k, self.c)\nend\n' % (''.join('    %s: *H\n' % x for x in xs), down, ', '.join('self.' + x for x in xs))
            top = ['mut w = Arena.new(1024)', 'defer w.destroy()', 'mut z: *Dt = Dt.allocTracked(&w)', 'z.k = &own', 'z.c = n'] + ['z.%s = %s' % (x, y) for x, y in zip(xs, mine)] + ['w.reset()']
        elif r.random() < .25:
            top = ['if n > 0', '    ' + top[0], 'end']
        main = ['const n: i64 = ' + A_NUMBER, 'mut a = Arena.new(1024)', 'defer a.destroy()', 'mut own = Arena.new(1024)', 'defer own.destroy()']
        main += ['mut h%d: H = H { p: mk(&a, %d), q: null }' % (i, i) for i in range(6)] + top + ['h%d.p = null' % i for i in range(6)]
        main += ['own.reset()', 'rd(h%s.q)' % names[s.b][1:]]
        once = 'fn once(f: fn() -> i64) -> i64\n    return f()\nend\n' if any('once(fn' in l for l in s.fns) else ''
        return JOIN_HEAD + once + '\n'.join(s.fns) + '\n' + src + Types.body('fn main()', main, None)


def asks_text(r):
    """One function calls one callee with 9 to 21 ways of joining its seven arguments, in the arms of a chain, in a loop, in a row and
    after them: more than a body may ask for closer readings of one callee. Some of what the calls led to is read after the free."""
    xs, body = ['x%d' % i for i in range(7)], []
    for _ in range(r.randrange(4, 8)):
        body.append('%s.p = %s.p' % tuple(r.sample(xs, 2)))
    z = r.choice(xs)
    body.insert(r.randrange(len(body) + 1), 'if %s.p != null %s.p.l = mk(k, 1) end' % (z, z))
    read = r.sample(xs, 2)
    body += ['if %s.p != null %s.q = %s.p.l end' % (z, z, z) for z in read]

    def call(of):
        names = list(range(7))
        for _ in range(r.choice((1, 1, 2))):
            one = r.sample(range(7), r.choice((2, 2, 3)))
            first = min(names[i] for i in one)
            for i in one:
                names[i] = first
        return 'f(%s, &own)' % ', '.join('&%s%d' % (of, i) for i in names)
    arms, after = [call('g') for _ in range(r.randrange(9, 20))], [call('h') for _ in range(r.choice((1, 1, 2)))]
    shape, calls = r.choice(('chain', 'chain', 'loop', 'row')), []
    for k, c in enumerate(arms):
        if shape == 'row':
            calls += ['if n == %d' % k, '    ' + c, 'end']
        else:
            calls += ['%s %s == %d' % ('elif' if k else 'if', 'n' if shape == 'chain' else 'i', k), '    ' + c]
    if shape != 'row':
        calls.append('end')
    if shape == 'loop':
        calls = ['for i in 0 .. n'] + ['    ' + l for l in calls] + ['end']
    go = ['mut own = Arena.new(1024)'] + ['mut %s%d: H = H { p: mk(o, %d), q: null }' % (g, i, i) for g in 'gh' for i in range(7)]
    go += after + calls if r.random() < .2 else calls + after
    go += ['h%d.p = null' % i for i in range(7)] + ['own.destroy()'] + ['rd(h%s.q)' % z[1:] for z in read]
    return JOIN_HEAD + Types.body('fn f(%s, k: *Arena)' % ', '.join(x + ': *H' for x in xs), body, None) + Types.body('fn go(o: *Arena, n: i64)', go, None) \
        + Types.body('fn main()', ['const g: i64 = ' + A_NUMBER, 'go(ambient, g)'], None)


# ── owners ────────────────────────────────────────────────────────────────────────────────────────────────────
OWNER_HEAD = """import "std/deque.blz"
import "std/pool.blz"
struct Out
    s: string
end
@derive(Destroy)
struct Dk
    id: i64
    s: string
    out: *Out
end
fn Dk_destroy(self: *Dk)
    println(self.s)
    if self.out != null self.out.s = self.s end
end
@derive(Hash, Equal, Destroy)
struct Kk
    id: i64
    s: string
end
fn Kk_destroy(self: *Kk)
    println(self.s)
end
generic struct Pair<A, B>
    x: A
    y: B
end
"""


class Owners:
    """An owner whose cleanup runs those of all that it holds: values with a cleanup of their own (Dk) at any depth of structs, unions,
    Results, pairs and containers that grow, lose and replace elements. Every cleanup prints its text. `late`: one Dk's text is in
    an arena that is freed before the owner's. `sink`: one Dk's cleanup leaves its text in a holder that is read after the free.
    `none`: neither. (That one may have been cleaned long before: it was popped, or written over.)"""

    def __init__(s, r):
        s.r, s.k, s.types, s.lines, s.made = r, 0, [], [], 0
        s.how = r.choice(('late', 'late', 'sink', 'none'))
        s.which = r.randint(1, 6)

    def name(s, p='v'):
        s.k += 1
        return '%s%d' % (p, s.k)

    def ty(s, d):
        r = s.r
        kind = r.choice(('Dk', 'Dk', 'Dk', 'i64', 'string') if d <= 0 else ('Dk', 'Vec', 'Vec', 'Deque', 'Pool', 'Map', 'Result', 'Pair', 'union', 'struct', 'struct'))
        if kind in ('Dk', 'i64', 'string'):
            return (kind,)
        if kind in ('Vec', 'Deque', 'Pool', 'Result'):
            return (kind, s.ty(d - 1))
        if kind == 'Map':
            return (kind, (r.choice(('i64', 'i64', 'Kk')),), s.ty(d - 1))
        if kind == 'Pair':
            return (kind, s.ty(d - 1), s.ty(d - 1))
        if kind == 'union':
            arms, n = [('V%d' % i, s.ty(d - 1) if i or r.random() < .3 else None) for i in range(r.randint(2, 3))], s.name('Un')
            s.types.append('union %s\n%send\n' % (n, ''.join('    %s%s\n' % (a, '(%s)' % s.spelled(t) if t else '') for a, t in arms)))
            return (kind, n, arms)
        return s.struct(d, r.random() < .5)

    def struct(s, d, own):
        fields, n = [('f%d' % i, s.ty(d - 1)) for i in range(s.r.randint(1, 3))], s.name('St')
        s.types.append('%sstruct %s\n    id: i64\n%send\n' % ('@derive(Destroy)\n' if own else '', n, ''.join('    %s: %s\n' % (f, s.spelled(t)) for f, t in fields))
                       + ('fn %s_destroy(self: *%s)\n    println(self.id)\nend\n' % (n, n) if own else ''))
        return ('struct', n, fields)

    def spelled(s, t):
        if t[0] in ('struct', 'union'):
            return t[1]
        name = {'Map': 'HashMap'}.get(t[0], t[0])
        return name + ('<%s>' % ', '.join(map(s.spelled, t[1:])) if len(t) > 1 else '')

    def value(s, t):
        """The name, or the literal, of a new value of type @t; the lines that make it go before."""
        r, kind, put = s.r, t[0], s.lines.append
        if kind == 'i64':
            return str(r.randint(0, 9))
        if kind == 'string':
            return '"w"'
        v, ty = s.name(), s.spelled(t)
        if kind in ('Dk', 'Kk'):
            s.made += kind == 'Dk'
            it = kind == 'Dk' and s.made == s.which
            put('const %s: %s = %s { id: %d, s: "t".concat(%s, "%d")%s }' % (v, kind, kind, s.k, '&e' if it and s.how == 'late' else '&a', s.k % 10, '' if kind == 'Kk' else ', out: ' + ('&zz' if it and s.how == 'sink' else 'null')))
        elif kind == 'struct':
            held = ''.join(', %s: %s' % (f, s.value(u)) for f, u in t[2])
            put('const %s: %s = %s { id: %d%s }' % (v, ty, ty, s.k, held))
        elif kind == 'Pair':
            x, y = s.value(t[1]), s.value(t[2])
            put('const %s: %s = %s { x: %s, y: %s }' % (v, ty, ty, x, y))
        elif kind in ('union', 'Result'):
            def one():
                if kind == 'Result':
                    return 'Error(LookupError.NoMatch, "no")' if r.random() < .35 else 'Ok(%s)' % s.value(t[1])
                arm, u = r.choice(t[2])
                return '%s.%s%s' % (ty, arm, '(%s)' % s.value(u) if u else '')
            first = one()
            put('mut %s: %s = %s' % (v, ty, first))
            if r.random() < .3:
                again = one()
                put('%s = %s' % (v, again))
        else:
            s.container(v, t, ty)
        return v

    def container(s, v, t, ty):
        r, kind, put, u, n = s.r, t[0], s.lines.append, t[-1], 0
        cap = r.choice((1, 2, 4))
        put('mut %s: %s = %s.new(&a, %d)' % (v, ty, ty.split('<')[0], cap))
        for i in range(r.choice((0, 1, 2, 3, 3, 5)) if s.k < 60 else 1):
            if kind == 'Vec':
                act = r.choice(('', '', '', 'truncate' if u[0] == 'Result' else 'remove', 'truncate', 'pop', 'set', 'insert', 'clear')) if n else ''
                if act in ('set', 'insert'):
                    x = s.value(u)
                    put('%s[0] = %s' % (v, x) if act == 'set' else '%s.insertAt(0, %s)' % (v, x))
                elif act:
                    put({'remove': '%s.removeAt(0)', 'truncate': '%%s.truncate(%d)' % (n - 1), 'pop': '_ = %s.pop()', 'clear': '%s.clear()'}[act] % v)
                n += {'insert': 1, 'remove': -1, 'truncate': -1, 'pop': -1, 'clear': -n}.get(act, 0)
                x = s.value(u)
                put('%s.push(%s)' % (v, x))
                n += 1
            elif kind == 'Deque':
                if n and r.random() < .4:
                    put('_ = %s.%s()' % (v, r.choice(('popFront', 'popBack'))))
                    n -= 1
                x = s.value(u)
                put('%s.%s(%s)' % (v, r.choice(('pushBack', 'pushFront')), x))
                n += 1
            elif kind == 'Pool':
                if i >= cap:
                    break
                x, h = s.value(u), s.name('h')
                put('const %s = %s.insert(%s)' % (h, v, x))
                s.lines += ['if %s.ok == false println("full") end' % h] + ['if %s.ok' % h, '    _ = %s.remove(%s.value)' % (v, h), 'end'] * (r.random() < .3)
            else:
                key = s.value(t[1]) if t[1][0] == 'Kk' else str(100 + i)
                x = s.value(u)
                put('%s.insert(%s, %s)' % (v, key, x))
                if t[1][0] != 'Kk' and r.random() < .3:
                    x = s.value(u)
                    put('_ = %s.remove(%s)' % (v, key) if r.random() < .5 else '%s.insert(%s, %s)' % (v, key, x))

    def text(s):
        r = s.r
        t = s.struct(r.choice((2, 2, 3)), True)
        for _ in range(r.choice((1, 1, 2))):
            w = s.name('o')
            s.lines.append('mut %s: *%s = %s.allocTracked(&a)' % (w, t[1], t[1]))
            for f, u in t[2]:
                x = s.value(u)
                s.lines.append('%s.%s = %s' % (w, f, x))
        head, body = OWNER_HEAD, ''.join(s.types) + '\n'.join(s.lines)
        for used, module in (('Deque<', 'deque'), ('Pool<', 'pool')):
            if used not in body:
                head = head.replace('import "std/%s.blz"\n' % module, '')
        main = ['mut a = Arena.new(1024)', 'mut e = Arena.new(1024)', 'mut zz = Out { s: "none" }'] + s.lines
        main += ['e.reset()'] * (s.how == 'late') + ['a.%s()' % r.choice(('reset', 'destroy'))]
        main += ['println(zz.s)'] * (s.how == 'sink')
        return head + ''.join(s.types) + Types.body('fn main()', main + (['a.destroy()'] if 'a.reset()' in main else []) + ['e.destroy()'], None)


# ── the families ──────────────────────────────────────────────────────────────────────────────────────────────
EXT_SEEDS = 4


def stale_all(std):
    """{name: (text, may it be run)} of the family `stale`."""
    out = {'std_' + name: (text, runs) for name, text, runs in stale_std(std)}
    out.update({'form_%s_%s' % (k, end): (form_text(b, end), True) for k, b in FORMS.items() for end in ('reset', 'destroy')})
    return out


def task_cells():
    """Every type in every scene it may be in: (s or c: by a spawn or through a channel, the type, the scene)."""
    return [(way, t, sn) for t in TASK_TYPES for way, scenes in (('c', TASK_CHAN_SCENES), ('s', TASK_SPAWN_SCENES)) if way == 's' or TASK_TYPES[t][4] for sn in scenes]


def program(name, std):
    """The program that every message calls @name: a letter and a number (`f1003`; t and e are both of `sometimes`, y is of `types`, j and k of `joins`, o of `owners`), a cell of `tasks` and the number of its
    draw (`c_text_here_1`), a function or a form of `stale`, or the two modules of one private name (`same_fn_m1_ab`)."""
    m = re.fullmatch(r'([ftexymjko])(\d+)', name)
    if m and m[1] == 'o': return Drawn(name, {'main.blz': Owners(random.Random(name)).text()})
    if m and m[1] == 'j': return Drawn(name, {'main.blz': Joins(random.Random(name)).text()}, numbers=4)
    if m and m[1] == 'k': return Drawn(name, {'main.blz': asks_text(random.Random(name))}, numbers=4)
    if m and m[1] == 'y': return Drawn(name, {'main.blz': Types(random.Random(name)).text()})
    if m and m[1] == 'm': return Drawn(name, {'main.blz': member_text(random.Random(name))})
    if m and m[1] == 'f': return Drawn(name, {'main.blz': Flags(int(m[2])).text()}, inputs=16)
    if m and m[1] == 'e': return Drawn(name, {'main.blz': Ends(int(m[2])).text()}, inputs=16)
    if m and m[1] == 't': return Drawn(name, {'main.blz': Sometimes(int(m[2])).text()}, inputs=16)
    if m: return Drawn(name, {'main.blz': ext_text(random.Random(int(m[2])))}, seeds=EXT_SEEDS)
    if name.startswith('same_'): return next(p for p in same_names() if p.name == name)
    if name.startswith(('std_', 'form_')): text, runs = stale_all(std)[name]; return Drawn(name, {'main.blz': text}, runs=runs)
    way, t, rest = name.split('_', 2); sn, k = rest.rsplit('_', 1)
    return Drawn(name, {'main.blz': task_text(random.Random(name), t, sn, TASK_CHAN_SCENES if way == 'c' else TASK_SPAWN_SCENES)})


def draw(family, seed, n, std):
    """The first @n programs of a family under @seed; of `stale` there are no more than there are, whatever the seed. (`files`
    is drawn by tools/lc_attack.py, which asks the compiler: Split.)"""
    r = random.Random('%s %d' % (family, seed))
    if family == 'stale':
        every = stale_all(std); names = sorted(every); r.shuffle(names)
        return [Drawn(k, {'main.blz': every[k][0]}, runs=every[k][1]) for k in names[:n]]
    if family == 'tasks':
        cells = task_cells(); r.shuffle(cells)
        return [program('%s_%s_%s_%d' % (*cells[i % len(cells)], seed * 1000 + i // len(cells)), std) for i in range(n)]
    letters = {'flags': 'f', 'sometimes': 'te', 'extern': 'x', 'types': 'y', 'member': 'm', 'joins': 'jk', 'owners': 'o'}[family]
    return [program('%s%d' % (letters[i % len(letters)], seed * 1000 + i), std) for i in range(n)]


def alone(text, i):
    """The program of @text with its input @i alone, for one that stops at an earlier input."""
    calls = [l for l in text.split('\n') if l.startswith('    println(go(&o, ')]
    return '\n'.join(l for l in text.split('\n') if l not in calls or l == calls[i])
