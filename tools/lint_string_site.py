#!/usr/bin/env python3
"""lint_string_site.py — every string the runtime reads, and every arena it operates on, is checked at its CALLER's site.

WHY. A string read after its arena was reset or destroyed stops the program
naming the read (Golden Rule 3). A read the emitted C makes names the author's
line; a read a runtime function makes used to name that function's C name
(`by a string read at __blitz_write_str`), which no author wrote (#726). The
runtime has no line of its own to name: the site of such a read is the call the
program made into it. lib/preamble.h, beside __BLZ_HERE, says how that site
travels: each runtime function that checks a string takes `where` as its last
parameter, and a macro of the same name, defined right after it, supplies
__BLZ_HERE — __FILE__ and __LINE__, which the emitted C's `#line` directives
make the author's — at every call that follows.

WHAT. Over the runtime's text in the order a program reads it (lib/preamble.h,
with lib/preamble_crypto_ed25519.h where it is included, then
lib/preamble_user_ffi.h, which the program includes after it):
  1. no string check names a literal site: `__blitz_live_s(s, "...")` /
     `__blitz_live(s, "...")` is the runtime inventing one;
  2. no runtime code expands a SITE MACRO — a macro whose expansion reaches
     __BLZ_HERE, found by closure over the macros' bodies, never listed — after
     it is defined: there __FILE__ and __LINE__ are the runtime's own, a C
     position no author wrote. A runtime function calls another through its
     parenthesized name, `(NAME)(..., where)`, handing on the site it was
     given. Nor does runtime code name __BLZ_HERE itself;
  3. every runtime function that READS a string parameter's bytes (`p.data`,
     `p->data`) checks that parameter with __blitz_live_s — the one check — or
     hands it to a function that checks the parameter it lands in (found by a
     fixpoint over the calls, so a helper chain is followed, never listed)
     (#794: File_rawWriteStr wrote a stale string's bytes unchecked). The
     only exception is a function whose definition line says, in a comment,
     `string-core: <why>`: the check itself, a constructor that derives a
     string from another's address, which read the pointer and no byte, and the
     report of a task's Error, which must stop nothing: it reads the bytes only
     where the check that never stops (__blitz_gen_ok_pre) answers that they live.
     A read through `(*p).data` counts too, and so does a string a variadic
     function takes (`s = va_arg(ap, string)`), checked by that name;
  4. every runtime function that OPERATES on an `Arena*` parameter (`a->…`,
     `(*a).…`) checks it with __blitz_arena_live — the one check — BEFORE the
     first such use, or hands it first to a function that does (#802: a reset
     of a destroyed arena faulted). A function no program can name — none of
     std/'s declarations, no name a string literal of src/ spells or is the
     `_`-ended prefix of, nothing a runtime macro's body calls — is also
     checked when every call of it in the runtime hands it a parameter its
     caller checked before the call. The exception is a definition line
     marked `arena-core: <why>`: the check and its stop, and the readers that
     must meet a dead arena (the made test, the trace of a destroy) or whose
     own test is the check (the allocation fast path).

NON-VACUITY. The scan must find a realistic number of site macros, of checks
that take their site from a parameter, of functions that read a string and of
functions that operate on an arena; `--self-test` injects a literal site, a
runtime expansion, a reader with no check, a read through `(*p).data`, a
`va_arg` string read unchecked, an arena operation with no check and one that
checks after its first use into a copy and requires all eight reported.

Usage: tools/lint_string_site.py [repo-root] | --self-test [repo-root]
"""
import os
import re
import sys
import tempfile

MIN_SITE_MACROS = 30
MIN_SITED_CHECKS = 30
MIN_READERS = 30
MIN_OPERATORS = 30

HEAD = re.compile(r'^(?:__attribute__\(\([^()]*(?:\([^()]*\))*[^()]*\)\)\s*)?(?:__BLZ_KEEPS\()?(?!(?:typedef|return|else)\b)[A-Za-z_][A-Za-z_0-9 *]*?[ *]'
                  r'([A-Za-z_][A-Za-z0-9_]*)\s*\(([^)]*)\)\s*,?\s*\{', re.M)


def call_args(s, i):
    """The top-level arguments of the call whose `(` is s[i]."""
    depth, cur, out = 0, '', []
    for j in range(i, len(s)):
        c = s[j]
        if c == '(':
            depth += 1
            if depth == 1:
                continue
        elif c == ')':
            depth -= 1
            if depth == 0:
                out.append(cur.strip())
                return out
        elif c == ',' and depth == 1:
            out.append(cur.strip())
            cur = ''
            continue
        cur += c
    return out


def function_table(rows, code):
    """Every runtime function definition: name -> params, body, row, the comment on its line."""
    text = '\n'.join(code)
    # The braces that open and close a body, not the ones a literal spells:
    # each literal's contents blanked, so every offset is the text's own.
    blank = re.sub(r'"(?:[^"\\\n]|\\.)*"|\'(?:[^\'\\\n]|\\.)*\'', lambda q: ' ' * len(q.group(0)), text)
    fns = {}
    for m in HEAD.finditer(text):
        depth, end = 0, len(text)
        for j in range(m.end() - 1, len(text)):
            if blank[j] == '{':
                depth += 1
            elif blank[j] == '}':
                depth -= 1
                if depth == 0:
                    end = j
                    break
        row = text.count('\n', 0, m.start())
        prms = [x.strip() for x in m.group(2).split(',')]
        fns[m.group(1)] = dict(prms=prms, params=[x.split()[-1].lstrip('*') if x and x != 'void' else '' for x in prms],
                               body=text[m.end():end], row=row, note=rows[row][2], head=m.start(), start=m.end(), end=end)
    return fns, text


def nameable(root):
    """What a program can call by name: a std/ declaration, a name the compiler's
    source writes in a string literal, or a name one of its literals is a
    prefix of when that literal ends in `_` (a name codegen composes,
    `"__blitz_diff_" + kind`)."""
    names, prefixes = set(), []
    for d, pat in (('std', r'^\s*(?:pub\s+)?fn\s+([A-Za-z_][A-Za-z0-9_]*)'), ('src', None)):
        base = os.path.join(root, d)
        for f in sorted(os.listdir(base)) if os.path.isdir(base) else []:
            if not f.endswith('.blz'):
                continue
            # The tables of the C environment (tools/c_env_names.sh) and of the
            # names a program's header may not write (tools/extern_known.py) say
            # which names there are, so that a program's own avoid them: data,
            # and no emission.
            if d == 'src' and f in ('c_env.blz', 'extern_known.blz'):
                continue
            with open(os.path.join(base, f), encoding='utf-8') as fh:
                s = fh.read()
            if pat:
                names.update(re.findall(pat, s, re.M))
                continue
            for lit in re.findall(r'"((?:[^"\\\n]|\\.)*)"', s):
                names.update(re.findall(r'[A-Za-z_][A-Za-z0-9_]*', lit))
                m = re.search(r'([A-Za-z_][A-Za-z0-9_]*_)$', lit)
                # A prefix names something only when it spells a word: `__`
                # alone is a separator codegen joins any two names with.
                if m and re.search(r'[A-Za-z]', m.group(1)):
                    prefixes.append(m.group(1))
    # A runtime macro's body expands where the program writes the macro
    # (`Arena_allocNode(a)`): a function it calls is called from the program.
    lib = os.path.join(root, 'lib')
    for f in sorted(os.listdir(lib)) if os.path.isdir(lib) else []:
        if f.endswith('.h'):
            with open(os.path.join(lib, f), encoding='utf-8') as fh:
                for m in re.finditer(r'^\s*#\s*define\s+[A-Za-z_][A-Za-z0-9_]*(?:\([^)]*\))?([^\n]*)', fh.read(), re.M):
                    names.update(re.findall(r'([A-Za-z_][A-Za-z0-9_]*)\s*\(', m.group(1)))
    return lambda n: n in names or any(n.startswith(p) for p in prefixes)


def unchecked(rows, fns, kind, use, check, core, ordered, text=None, named=None):
    """(file, line, function, parameter, use) for each parameter of type `kind`
    (a regex over the parameter's declaration) a runtime function uses — `use`,
    a regex over the body with {p} for the parameter's name — without the
    check `check` on it, found directly or through a function it hands the
    parameter to (a fixpoint over the calls), and the number of users. With
    `ordered`, the check must come before the first use. With `named` (what a
    program can call by name), a function no program can name is also checked
    when every call of it in the runtime hands it, in that slot, a parameter
    its caller has checked before the call (a fixpoint too). A function whose
    definition line carries the comment `core` is exempt."""
    cand = {n: [i for i, prm in enumerate(f['prms']) if re.match(kind, prm)] for n, f in fns.items()}
    first = {n: {} for n in fns}   # parameter index -> offset of its first check in the body

    def note(n, i, at):
        if i not in first[n] or at < first[n][i]:
            first[n][i] = at
            return True
        return False

    for n, f in fns.items():
        for i in cand[n]:
            m = re.search(r'\b%s\s*\(\s*&?\s*%s\s*,' % (check, re.escape(f['params'][i])), f['body'])
            if m:
                note(n, i, m.start())
    changed = True
    while changed:
        changed = False
        for n, f in fns.items():
            if not cand[n]:
                continue
            for m in re.finditer(r'(?<![A-Za-z0-9_])\(?([A-Za-z_][A-Za-z0-9_]*)\)?\s*\(', f['body']):
                callee = m.group(1)
                if callee not in fns or not first[callee]:
                    continue
                args = call_args(f['body'], m.end() - 1)
                for ci in first[callee]:
                    for i in cand[n]:
                        if ci < len(args) and args[ci] == f['params'][i] and note(n, i, m.start()):
                            changed = True
    guarded = {n: set() for n in fns}
    if named is not None:
        spans = sorted((f['start'], f['end'], n) for n, f in fns.items())
        calls = {}
        for n, f in fns.items():
            if not cand[n] or named(n):
                continue
            sites = []
            for m in re.finditer(r'(?<![A-Za-z0-9_])\(?%s\)?\s*\(' % re.escape(n), text):
                if f['head'] <= m.start() < f['start']:
                    continue   # its own definition
                ls = text.rfind('\n', 0, m.start()) + 1
                le = text.find('\n', m.start())
                line = text[ls:le if le >= 0 else len(text)]
                if re.match(r'\s*#', line) or re.match(r'(?:__attribute__\(\([^\n]*?\)\)\s*)?(?!return\b)[A-Za-z_][A-Za-z0-9_]*[\s*]+[A-Za-z_][^{=]*\)\s*;\s*$', line):
                    continue   # a prototype, or a macro's own definition
                owner = next((s for s in spans if s[0] <= m.start() < s[1]), None)
                sites.append((owner[2] if owner else None, m.start() - owner[0] if owner else -1,
                              call_args(text, m.end() - 1)))
            calls[n] = sites
        changed = True
        while changed:
            changed = False
            for n, sites in calls.items():
                for i in cand[n]:
                    if i in guarded[n] or i in first[n] or not sites:
                        continue
                    ok = True
                    for owner, at, args in sites:
                        if owner is None or i >= len(args) or args[i] not in fns[owner]['params']:
                            ok = False
                            break
                        q = fns[owner]['params'].index(args[i])
                        if not (q in guarded[owner] or (q in first[owner] and first[owner][q] < at)):
                            ok = False
                            break
                    if ok:
                        guarded[n].add(i)
                        changed = True
    bad, users = [], 0
    if kind == STRING_PARAM:
        # A string a variadic function takes is no parameter: it is the local
        # a `va_arg(ap, string)` assigns, read and checked by that name.
        for n, f in fns.items():
            if core in f['note']:
                continue
            for v in sorted(set(re.findall(r'\b([A-Za-z_][A-Za-z0-9_]*)\s*=\s*va_arg\s*\([^,()]+,\s*string\s*\)', f['body']))):
                if re.search(use.format(p=re.escape(v)), f['body']):
                    users += 1
                    if not re.search(r'\b%s\s*\(\s*%s\s*,' % (check, re.escape(v)), f['body']):
                        bad.append((rows[f['row']][0], rows[f['row']][1], n, v + ' (a va_arg string)', 'never checks it'))
    for n, f in fns.items():
        used = []
        for i in cand[n]:
            u = re.search(use.format(p=re.escape(f['params'][i])), f['body'])
            if u:
                used.append((i, u.start()))
            elif ordered and named is not None and named(n):
                # Handed an arena by the program, it is a use of that arena
                # however the call ends: a function that can return before
                # touching it — an early Error — still checks it first.
                used.append((i, len(f['body'])))
        if ordered:
            # A `return` before the check ends the call unchecked — unless the
            # check is in the returned expression (`return (g)(a, where);`).
            for k, (i, at) in enumerate(used):
                chk = first[n].get(i)
                for r in re.finditer(r'\breturn\b', f['body']):
                    if chk is not None and r.start() > chk:
                        break
                    end = f['body'].find(';', r.end())
                    if chk is not None and r.start() <= chk <= end:
                        continue
                    # `if (a == NULL) return;`: no arena was handed at all.
                    if re.search(r'\bif\s*\(\s*(?:!\s*%s|%s\s*==\s*NULL)\s*\)\s*$' % ((re.escape(f['params'][i]),) * 2),
                                 f['body'][max(0, r.start() - 60):r.start()]):
                        continue
                    used[k] = (i, min(at, r.start()))
                    break
        if used:
            users += 1
        if core in f['note']:
            continue
        for i, at in used:
            if i in guarded[n]:
                continue
            if i not in first[n]:
                bad.append((rows[f['row']][0], rows[f['row']][1], n, f['params'][i], 'never checks it'))
            elif ordered and first[n][i] > at:
                bad.append((rows[f['row']][0], rows[f['row']][1], n, f['params'][i], 'uses it — or can return — before the check'))
    return bad, users


# A string parameter: `string s`, `const string s`, `string* s`.
STRING_PARAM = r'(?:const\s+)?string\s*\*?\s*[A-Za-z_][A-Za-z0-9_]*$'
STRING_READ = r'(?:\b{p}\s*(?:\.|->)|\(\s*\*\s*{p}\s*\)\s*\.)\s*data\b'
# An arena parameter: `Arena* a`, `const Arena* a`.
ARENA_PARAM = r'(?:const\s+)?Arena\s*\*\s*[A-Za-z_][A-Za-z0-9_]*$'
ARENA_USE = r'(?:\b{p}\s*->|\(\s*\*\s*{p}\s*\)\s*\.)'


def strip(text):
    """Per line: (code with comments removed, code with literals emptied too)."""
    out_code, out_bare = [], []
    in_block = False
    for line in text.split('\n'):
        code, bare = [], []
        i, n = 0, len(line)
        quote = None
        while i < n:
            ch, two = line[i], line[i:i + 2]
            if in_block:
                if two == '*/':
                    in_block = False
                    i += 2
                else:
                    i += 1
                continue
            if quote:
                code.append(ch)
                if ch == '\\' and i + 1 < n:
                    code.append(line[i + 1])
                    i += 2
                    continue
                if ch == quote:
                    quote = None
                    bare.append(ch)
                i += 1
                continue
            if two == '//':
                break
            if two == '/*':
                in_block = True
                code.append(' ')
                bare.append(' ')
                i += 2
                continue
            if ch in '"\'':
                quote = ch
            code.append(ch)
            bare.append(ch)
            i += 1
        out_code.append(''.join(code))
        out_bare.append(''.join(bare))
    return out_code, out_bare


def logical(root):
    """The runtime's lines in the order a program's C reads them: (file, line, text)."""
    lib = os.path.join(root, 'lib')
    rows = []

    def add(name):
        path = os.path.join(lib, name)
        with open(path, encoding='utf-8') as f:
            lines = f.read().split('\n')
        for k, ln in enumerate(lines, 1):
            m = re.match(r'\s*#\s*include\s*<(preamble_[A-Za-z0-9_]+\.h)>', ln)
            if m and os.path.exists(os.path.join(lib, m.group(1))) and m.group(1) != 'preamble_user_ffi.h':
                add(m.group(1))
                continue
            rows.append(('lib/' + name, k, ln))

    add('preamble.h')
    if os.path.exists(os.path.join(lib, 'preamble_user_ffi.h')):
        add('preamble_user_ffi.h')
    return rows


def scan(root):
    rows = logical(root)
    code, bare = strip('\n'.join(r[2] for r in rows))
    # Preprocessor directives joined across their continuation lines: one
    # entry per directive, at its first row.
    directive = [False] * len(rows)
    defines = []   # (row, name or None, function-like, body)
    i = 0
    while i < len(rows):
        if re.match(r'\s*#', bare[i]):
            j = i
            parts = [bare[i]]
            while bare[j].rstrip().endswith('\\') and j + 1 < len(rows):
                j += 1
                parts.append(bare[j])
            for k in range(i, j + 1):
                directive[k] = True
            text = ' '.join(p.rstrip().rstrip('\\') for p in parts)
            m = re.match(r'\s*#\s*define\s+([A-Za-z_][A-Za-z0-9_]*)(\()?', text)
            if m:
                defines.append((i, m.group(1), m.group(2) is not None, text[m.end():]))
            i = j + 1
        else:
            i += 1

    # Site macros, by closure: a body naming __BLZ_HERE, or calling one.
    site = {'__BLZ_HERE': -1}
    changed = True
    while changed:
        changed = False
        for row, name, fnlike, body in defines:
            if name in site or name.startswith('__BLZ_HERE'):
                continue
            for s in site:
                pat = r'\b%s\b' % re.escape(s) if s == '__BLZ_HERE' else r'\b%s\s*\(' % re.escape(s)
                if re.search(pat, body):
                    site[name] = row
                    changed = True
                    break
    site.pop('__BLZ_HERE')
    fns, text = function_table(rows, code)
    # EVIDENCE(errors-site-where): parts 1 to 3 hold the `where` parameter and its macro
    # EVIDENCE(errors-site-gate): rules 1 to 3 of the header
    unread, readers = unchecked(rows, fns, STRING_PARAM, STRING_READ, r'__blitz_live(?:_s)?', 'string-core:', False)
    # EVIDENCE(errors-dead-arena-gate): rule 4 of the header
    dead, operators = unchecked(rows, fns, ARENA_PARAM, ARENA_USE, r'__blitz_arena_live', 'arena-core:', True,
                                text, nameable(root))

    bad = []
    sited = 0
    for k, (f, ln, _) in enumerate(rows):
        c = code[k]
        for m in re.finditer(r'\b__blitz_live(?:_s)?\s*\(([^,()]*),\s*("[^"]*"|[A-Za-z_][A-Za-z0-9_>.\-]*)\s*\)', c):
            if m.group(2).startswith('"'):
                bad.append('%s:%d: a string check names a literal site (%s): the runtime has no site of its own — take `where` from the caller' % (f, ln, m.group(2)))
            else:
                sited += 1
        if directive[k]:
            continue
        b = bare[k]
        if re.search(r'\b__BLZ_HERE\b', b):
            bad.append('%s:%d: runtime code names __BLZ_HERE: its own C position, which no author wrote' % (f, ln))
        for name, row in site.items():
            if k > row and re.search(r'(?<![A-Za-z0-9_(])%s\s*\(' % re.escape(name), b):
                bad.append('%s:%d: runtime code expands the site macro %s (defined at %s:%d): it would name the runtime\'s own line — call (%s)(..., where) with the site it was handed'
                           % (f, ln, name, rows[row][0], rows[row][1], name))
    for f, ln, name, prm, why in unread:
        bad.append('%s:%d: %s reads the bytes of its string parameter `%s` and %s: call __blitz_live_s(%s, where) on entry (or hand it to a function that does)'
                   % (f, ln, name, prm, why, prm))
    for f, ln, name, prm, why in dead:
        bad.append('%s:%d: %s operates on its arena parameter `%s` and %s: call __blitz_arena_live(%s, op, where) first (or hand it first to a function that does)'
                   % (f, ln, name, prm, why, prm))
    return bad, len(site), sited, readers, operators


def main(argv):
    if argv and argv[0] == '--self-test':
        root = argv[1] if len(argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        with tempfile.TemporaryDirectory() as tmp:
            os.makedirs(os.path.join(tmp, 'lib'))
            for name in os.listdir(os.path.join(root, 'lib')):
                if name.endswith('.h'):
                    with open(os.path.join(root, 'lib', name), encoding='utf-8') as f:
                        text = f.read()
                    if name == 'preamble_user_ffi.h':
                        text += ('\nstatic inline void __lint_probe_a(string s) { __blitz_live_s(s, "probe_literal"); }\n'
                                 'static inline i64 __lint_probe_b(string a, string b) { return String_indexOf(a, b); }\n'
                                 'static inline int __lint_probe_c(string s) { return s.data[0]; }\n'
                                 'static inline int __lint_probe_d(string* s) { return (*s).data[0]; }\n'
                                 '__BLZ_KEEPS(int __lint_probe_h(string s), { return s.data[0]; })\n'
                                 'static inline int __lint_probe_g(int n, ...) { va_list ap; va_start(ap, n); string v = va_arg(ap, string); va_end(ap); return v.data[0]; }\n'
                                 'static inline i64 __lint_probe_e(Arena* a) { return a->offset; }\n'
                                 'static inline i64 __lint_probe_f(Arena* a, const char* where) { i64 o = a->offset; __blitz_arena_live(a, "x", where); return o; }\n')
                    with open(os.path.join(tmp, 'lib', name), 'w', encoding='utf-8') as f:
                        f.write(text)
            bad, _, _, _, _ = scan(tmp)
            want = ['"probe_literal"', 'site macro String_indexOf', '__lint_probe_c reads the bytes', '__lint_probe_d reads the bytes',
                    '__lint_probe_h reads the bytes',
                    '__lint_probe_g reads the bytes of its string parameter `v (a va_arg string)`',
                    '__lint_probe_e operates on its arena parameter `a` and never checks it',
                    '__lint_probe_f operates on its arena parameter `a` and uses it — or can return — before the check']
            missed = [w for w in want if not any(w in b for b in bad)]
            if missed:
                print('✗ lint_string_site --self-test: an injected violation was not reported: %s' % ', '.join(missed))
                return 1
            print('✓ lint_string_site --self-test: a literal site, a runtime expansion, four unchecked reads and two unchecked arena operations are all reported')
            return 0
    root = argv[0] if argv else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    bad, nsite, sited, readers, operators = scan(root)
    if nsite < MIN_SITE_MACROS or sited < MIN_SITED_CHECKS or readers < MIN_READERS or operators < MIN_OPERATORS:
        print('✗ lint_string_site: found %d site macros, %d checks taking their site from a parameter, %d string readers and %d arena operators (expected at least %d, %d, %d and %d) — the scan no longer sees the runtime; update this gate'
              % (nsite, sited, readers, operators, MIN_SITE_MACROS, MIN_SITED_CHECKS, MIN_READERS, MIN_OPERATORS))
        return 1
    if bad:
        print('✗ A runtime string check would name a site no author wrote (tools/lint_string_site.py):')
        for b in bad:
            print('    ' + b)
        return 1
    print('✓ every string the runtime reads and every arena it operates on is checked, naming its caller\'s site (%d site macros, %d sited checks, %d readers, %d arena operators)' % (nsite, sited, readers, operators))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
