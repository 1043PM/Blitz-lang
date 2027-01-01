#!/usr/bin/env bash
#
# EVERY CALL THE EMITTED PROGRAM MAKES IS AN EDGE OF THE EFFECT CHECKS.
#
# WHY. The effect inference, E001, the module `allow` check, `graph query` and
# `blz doc` all read one call graph, built from what the typechecker records.
# The emitted C calls more than the call nodes spell: a struct interpolated into
# an f-string calls its `<T>_toString`, a field write calls an invariant check, an
# arena's destroy runs the cleanups tracked allocations registered, a derived
# helper calls its fields' helpers. Each of those used to be invisible, so a
# `performs`-pure function wrote files through them with no diagnostic (#96).
# The edges are now recorded where the typechecker decides each lowering
# (src/tc_emitted.blz) — and a lowering added tomorrow that calls something
# without recording it would go silent the same way, which no test of an
# existing lowering can see.
#
# WHAT. Every .blz that is ours (tools/blz_corpus.sh all, the compiler's own
# src/main.blz included) is compiled with BLITZ_TRACE_EFFECT_EDGES set, which
# prints each function's recorded callees (UNIT/EDGE) and every name the effect
# registry holds (ROW). For each emitted C function that is one of those
# functions, every call in its body to a name with an effect row must be one of
# its recorded edges. A call the C makes and the graph lacks fails the gate.
# A generic instance has a mangled C name; the C itself lists which generic each
# is of (the symbol table a stopped program reads), and its calls are judged as
# that generic's: what `show<In>` calls is an edge of `show`, and what
# `HashMap<In, i64>.insert` hashes its keys with, one of `HashMap_insert`.
#
# EVERY C FUNCTION IS JUDGED. One that the graph has no name for (a closure, a
# spawn's wrapper, the allocator of a generic struct, a helper of codegen's) is
# judged in each function that names it, as if its body were written there, so the
# next one codegen makes gets in by itself. One that only a table outside every
# function names runs by a way no reader of the graph sees, and fails the gate. #1592
# was such a function, and this gate passed it by. Left out: the harness `main` of a
# test file, which starts the tests, and a function that nothing names, which never runs.
#
# NOT SEEN HERE: a call through a pointer. The cleanups a free runs are the ones the
# program makes so, and the lifetime model says which (src/tc_arena_cleanups.blz). What
# is held here is that each was put on a function that leads to a free (RUN): on any other,
# it isn't its author's. (One that no reader of the graph takes refuses the program: LCTOLD_LOST.)
#
# NON-VACUITY, every run: a control program with a Show dispatch is checked
# twice — as compiled, it must pass and must show its `Pt_toString` edge was
# matched; with that one EDGE line removed from its trace, it must FAIL naming
# the call. A second control has the dispatch in a generic, on its type
# parameter, a third in a map's insert, which hashes a struct key, a fourth in a
# closure and a fifth in what the allocator of a generic struct checks; all are
# held to the same two. The first is checked once more with a function that only a
# table names put into its C, which must fail. So a checker that stopped matching, or
# a trace that stopped printing, fails the gate.
#
# And over the corpus: at least FLOOR_CALLS calls judged, FLOOR_INSTANCES of them
# in instances of generics. The two controls that were here first passed while no
# function that takes a call site was judged, nor any instance of a generic. Two
# floors, because most calls are the compiler's own, in no generic: one total
# would hide that the instances went unread. Raise them when the counts rise.
#
# Usage: tools/lint_effect_edges.sh [blitzc]     (exit 1 on a violation)
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 2
DEFAULT_BLITZC="$REPO/build/blitzc"
[ -f "$DEFAULT_BLITZC.exe" ] && DEFAULT_BLITZC="$DEFAULT_BLITZC.exe"
BLITZC="${1:-$DEFAULT_BLITZC}"
[ -x "$BLITZC" ] || { echo "✗ lint_effect_edges: no compiler at $BLITZC" >&2; exit 2; }
BLITZC="$(cd "$(dirname "$BLITZC")" && pwd)/$(basename "$BLITZC")"
command -v python3 > /dev/null || { echo "✗ lint_effect_edges needs python3" >&2; exit 2; }

FLOOR_CALLS=170000
FLOOR_INSTANCES=8000
FLOOR_RUNS=200
FLOOR_AGAIN=100

WORK="$(mktemp -d "${TMPDIR:-/tmp}/blitz_effect_edges.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# check <trace> <c-file>: print "MISSING <fn> <callee>" per call without an
# edge, and "MATCHED <n>" — the calls judged. check --list <file>: the same for
# every "<name> TAB <trace> TAB <c-file>" line of <file>, each output line
# prefixed with "<name> TAB" — one process for the corpus, not one per program.
cat > "$WORK/check.py" <<'EOF'
import re, sys
# (A function that takes its call site is defined with its name in parentheses.)
head = re.compile(r'^[A-Za-z_][^;=]*?(?:\b|\()([A-Za-z_][A-Za-z0-9_]*)\)?\s*\([^;]*\)\s*\{\s*$')
call = re.compile(r'\b([A-Za-z_][A-Za-z0-9_]*)\s*\(')
strlit = re.compile(r'"(?:[^"\\]|\\.)*"')
# `show<In>`, or a method's, `HashMap<K, V>.insert`.
instance = re.compile(r'^\s*"(\w+)\\t(\w+)<.*>(?:\.(\w+))?\\n"')

# A function that takes a closure has a copy for each closure literal it is handed.
copy = re.compile(r'^(\w+)__clo(\d+)$')
literal = re.compile(r'^__clo_(\d+)(?:_\d+)?$')
# (A name after a `.` or a `->` is a field's.)
word = re.compile(r'(?<![.>\w])[A-Za-z_]\w*')

macro = re.compile(r'^#define (\w+)\([^)]*\) (.*[^\\])$')

CHECKER = '__check_invariants'

def check(trace, cfile, out):
    units, rows, edges, runs = set(), set(), {}, set()
    for line in open(trace, errors='replace'):
        parts = line.split()
        if len(parts) == 2 and parts[0] == 'UNIT':
            units.add(parts[1]); edges.setdefault(parts[1], set())
        elif len(parts) == 3 and parts[0] == 'EDGE':
            edges.setdefault(parts[1], set()).add(parts[2])
        elif len(parts) == 2 and parts[0] == 'ROW':
            rows.add(parts[1])
        elif len(parts) == 3 and parts[0] == 'RUN':
            runs.add((parts[1], parts[2]))
    targets = units | rows
    # A key intrinsic is no C function: what it calls is called where it is written.
    for name in list(edges):
        for op in [e for e in edges[name] if e.startswith('__key_')]:
            edges[name] |= edges.get(op, set())
    # A private function's name in the graph is qualified (`Std_m__HashMap_rehash`).
    private = {}
    for u in targets:
        if '__' in u: private.setdefault(u.rsplit('__', 1)[1], []).append(u)
    # (A function of the program's by the name the graph has: src/codegen_reach.blz puts a word before it.)
    lines = re.sub(r'\b__blitz_own_', '', open(cfile, errors='replace').read()).split('\n')
    # An instance's C name, to the name of the generic it is of.
    of = {m.group(1): m.group(2) + ('_' + m.group(3) if m.group(3) else '') for m in map(instance.match, lines) if m}
    known = {}
    def unit(c):
        """The name the graph has for the C function @c (its own where it has none)."""
        if c not in known:
            n = of.get(c, c)
            if n not in targets and c in of:
                # (In a C name each part of a qualified one is spelled with `_0` for `_`.)
                n = next((u for u in private.get(n, ()) if c.startswith(u.replace('_', '_0'))), n)
            elif n not in targets and copy.match(c):
                n = unit(copy.match(c).group(1))
            if n not in targets and c.endswith(CHECKER):
                # The invariant checker of a generic struct's instance: `Two_P__check_invariants`.
                n = max((u for u in targets if u.endswith(CHECKER) and c.startswith(u[:-len(CHECKER)].replace('_', '_0') + '_')),
                        key=len, default=n)
            known[c] = n
        return known[c]
    bodies, outside, i = {}, [], 0
    while i < len(lines):
        m = head.match(lines[i])
        if m:
            j = i + 1
            while j < len(lines) and lines[j] != '}':
                j += 1
            bodies[m.group(1)] = strlit.sub('""', '\n'.join(lines[i + 1:j]))
            i = j
        else:
            outside.append(strlit.sub('""', lines[i]))
        i += 1
    # The harness of a test file is a `main` that no graph has, and it only starts the tests: left out.
    # (A trace has every `rejects` unit of the file too, and each may have a `main`.)
    if '__blitz_test_0' in bodies:
        bodies.pop('main', None)
    # A function that the graph does not have is judged where it is named: a closure in the
    # function that makes it, a spawn's wrapper in the one that spawns, a generated helper in its callers.
    unknown = {f for f in bodies if unit(f) not in units}
    # A name that the C defines as a macro is what its body calls: `Ok_i64(x)` builds a Result and calls nothing, whatever
    # the program named `Ok_i64`. (`#define f(...) f(__VA_ARGS__, __BLZ_HERE)` hands the call site to the function f.)
    macros = {m.group(1): set(call.findall(m.group(2))) for m in map(macro.match, outside) if m}
    def called(c):
        return {c} if c not in macros or c in macros[c] else macros[c]
    calls, names = {}, {}
    for f, text in bodies.items():
        calls[f] = {unit(d) for c in call.findall(text) for d in called(c)} & targets
        names[f] = (set(word.findall(text)) & unknown) - {f}
    # A closure literal is of the function that hands it on, which names the copy made for it: `g__clo3`
    # for `__clo_3` (and `__clo_3_1`, the second literal of the same call). Who calls it says nothing.
    literals = {}
    for f in unknown:
        m = literal.match(f)
        if m: literals.setdefault(m.group(1), set()).add(f)
    for f in bodies:
        names[f] = {g for g in names[f] if not literal.match(g)}
        for g in set(word.findall(bodies[f])) & bodies.keys():
            m = copy.match(g)
            if m and g != f and g not in unknown:
                names[f] |= literals.get(m.group(2), set())
    matched = generic = 0
    met = set()
    for f in bodies:
        if f in unknown:
            continue
        seen, todo, made = set(), [f], set()
        while todo:
            g = todo.pop()
            if g in seen: continue
            seen.add(g); made |= calls[g]; todo += names[g]
        met |= seen
        name = unit(f)
        for c in sorted(made - {name}):
            matched += 1
            generic += f in of
            if c not in edges.get(name, ()):
                out(f"MISSING {name} {c}")
    # A cleanup is charged to a function that frees an arena, or leads to one that does.
    frees = {f for f, text in bodies.items() if re.search(r'\bArena_(?:reset|destroy|exit)\w*\s*\(', text)}
    grew = True
    while grew:
        more = {f for f, text in bodies.items() if f not in frees and (names[f] | (set(call.findall(text)) & bodies.keys())) & frees}
        frees |= more
        grew = bool(more)
    held = {}
    for f in bodies:
        held.setdefault(unit(f), []).append(f)
    for name, callee in sorted(runs):
        if name in held and not any(f in frees for f in held[name]):
            out(f"MISPLACED {name} {callee}")
    out(f"RUNS {sum(name in held for name, _ in runs)}")
    # One that no function of the graph leads to runs only if something outside every function
    # names it (a table), or an unknown function that itself runs.
    tables = set()
    for line in outside:
        for w in set(word.findall(line)) & (unknown - met):
            if not re.search(r'\b' + w + r'\)?\s*\([^;]*\)\s*;\s*$', line): tables.add(w)
    for f in sorted((unknown - met) & tables):
        out(f"UNKNOWN {f}")
    out(f"MATCHED {matched}")
    out(f"INSTANCES {generic}")
    out(f"UNITS {len(bodies) - len(unknown)}")
    out(f"NAMED {len(unknown & met)}")
    out(f"DEAD {len(unknown - met - tables)}")

if sys.argv[1] == '--list':
    for row in open(sys.argv[2]):
        tag, trace, cfile = row.rstrip('\n').split('\t')
        check(trace, cfile, lambda s, tag=tag: print(f"{tag}\t{s}"))
else:
    check(sys.argv[1], sys.argv[2], print)
EOF

# ── 1. The controls: the checker sees an edge, and sees one go missing. ─────
cat > "$WORK/plain.blz" <<'EOF'
struct Pt
    x: i64
end

fn Pt_toString(self: *Pt, arena: *Arena) -> string
    return "Pt"
end

fn render(arena: *Arena, p: Pt) -> string
    return f"{p}"
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    println(render(&arena, Pt { x: 1 }))
end
EOF
sed -e 's/^fn render(arena: \*Arena, p: Pt)/generic fn render<T>(arena: *Arena, p: T)/' \
    -e 's/render(&arena/render<Pt>(\&arena/' "$WORK/plain.blz" > "$WORK/generic.blz"
cat > "$WORK/key.blz" <<'EOF'
@derive(Equal, Hash)
struct Pt
    x: i64
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    mut m: HashMap<Pt, i64> = HashMap.new(&arena, 8)
    m.insert(Pt { x: 1 }, 1)
    println(m.length)
end
EOF
cat > "$WORK/closure.blz" <<'EOF'
struct Pt
    x: i64
end

fn Pt_toString(self: *Pt, arena: *Arena) -> string
    return "Pt"
end

fn twice(f: fn() -> i64) -> i64
    return f() + f()
end

fn render(p: Pt) -> i64
    return twice(fn() -> i64
        mut arena = Arena.new(4096)
        const n: i64 = f"{p}".length
        arena.destroy()
        return n
    end)
end

fn main()
    println(render(Pt { x: 1 }))
end
EOF
cat > "$WORK/alloc.blz" <<'EOF'
struct Pt
    x: i64
    invariant x >= 0
end

generic struct Two<T>
    v: T
    n: i64
end

fn render(a: *Arena) -> i64
    const t: *Two<Pt> = Two_alloc<Pt>(a)
    return t.n
end

fn main()
    println(render(ambient))
end
EOF
for row in "plain render render Pt_toString" "generic render render Pt_toString" "key Std_m__HashMap_place __key_hash Pt_hash" "closure render render Pt_toString" "alloc render render Pt__check_invariants"; do
    read -r ctl fn unit callee <<< "$row"
    if ! BLITZ_TRACE_EFFECT_EDGES=1 "$BLITZC" "$WORK/$ctl.blz" "$WORK/$ctl.c" > /dev/null 2> "$WORK/$ctl.trace"; then
        echo "✗ lint_effect_edges: the $ctl control did not compile:" >&2
        head -n 5 "$WORK/$ctl.trace" | sed 's/^/    /' >&2
        exit 1
    fi
    if ! grep -qx "EDGE $unit $callee" "$WORK/$ctl.trace"; then
        echo "✗ lint_effect_edges: the $ctl control's trace records no edge $unit -> $callee — the trace channel or that edge is broken." >&2
        exit 1
    fi
    out=$(python3 "$WORK/check.py" "$WORK/$ctl.trace" "$WORK/$ctl.c")
    if grep -q '^MISSING' <<< "$out" || grep -qx 'MATCHED 0' <<< "$out"; then
        echo "✗ lint_effect_edges: the $ctl control must pass with its calls matched:" >&2
        printf '%s\n' "$out" | sed 's/^/    /' >&2
        exit 1
    fi
    grep -vx "EDGE $unit $callee" "$WORK/$ctl.trace" > "$WORK/$ctl.cut"
    out=$(python3 "$WORK/check.py" "$WORK/$ctl.cut" "$WORK/$ctl.c")
    if ! grep -qx "MISSING $fn $callee" <<< "$out"; then
        echo "✗ lint_effect_edges: with the edge $unit -> $callee removed from the $ctl control's trace, the checker did not report it — the gate cannot see a missing edge." >&2
        exit 1
    fi
done

printf '%s\n' 'void __blitz_planted(void) {' '    Pt_toString(0, 0);' '}' 'void (*const __blitz_table[])(void) = { __blitz_planted };' | cat "$WORK/plain.c" - > "$WORK/planted.c"
out=$(python3 "$WORK/check.py" "$WORK/plain.trace" "$WORK/planted.c")
if ! grep -qx 'UNKNOWN __blitz_planted' <<< "$out"; then
    echo "✗ lint_effect_edges: a C function that only a table names was put into the plain control, and the checker did not report it." >&2
    exit 1
fi

# A row by the name of a macro of the C is not what the macro's caller calls, and what the macro's body calls is.
{ cat "$WORK/plain.trace"; printf '%s\n' 'UNIT Planted_unit' 'ROW Ok_i64' 'ROW Planted_row'; } > "$WORK/macro.trace"
{ cat "$WORK/plain.c"; printf '%s\n' '#define Ok_i64(...) (Result_i64){ .ok = true, .value = __VA_ARGS__ }' '#define Planted_macro(...) Planted_row(__VA_ARGS__)' 'void Planted_unit(void) {' '    Ok_i64(1); Planted_macro(1);' '}'; } > "$WORK/macro.c"
out=$(python3 "$WORK/check.py" "$WORK/macro.trace" "$WORK/macro.c")
if ! grep -qx 'MISSING Planted_unit Planted_row' <<< "$out" || grep -q 'MISSING .* Ok_i64' <<< "$out"; then
    echo "✗ lint_effect_edges: a macro of the C is judged by its name and not by what its body calls." >&2
    exit 1
fi

{ cat "$WORK/plain.trace"; echo 'RUN Pt_toString Pt__destroy_deep'; } > "$WORK/misplaced.trace"
out=$(python3 "$WORK/check.py" "$WORK/misplaced.trace" "$WORK/plain.c")
if ! grep -qx 'MISPLACED Pt_toString Pt__destroy_deep' <<< "$out"; then
    echo "✗ lint_effect_edges: a cleanup was put on a function of the plain control that frees nothing, and the checker did not report it." >&2
    exit 1
fi

# ── 2. Every program that is ours. ───────────────────────────────────────────
# The corpus compiled once with the trace on (tools/corpus_emit.sh); a program
# that compiled is judged on its trace and its C.
PASS="$(tools/corpus_emit.sh --for "$BLITZC")" || exit 2
[ "$PASS" = "${BLITZ_CORPUS_EMIT:-}" ] || OWN_PASS="$PASS"
trap 'rm -rf "$WORK" ${OWN_PASS:+"$OWN_PASS"}' EXIT
mkdir -p "$WORK/corpus"
awk -F'\t' -v d="$PASS/u" '$2 == 0 {print $3 "\t" d "/" $1 ".err\t" d "/" $1 ".c"}' "$PASS/index.tsv" \
    | while IFS=$'\t' read -r f t c; do [ -s "$c" ] && printf '%s\t%s\t%s\n' "$f" "$t" "$c"; done > "$WORK/judged"
. "$REPO/tools/fanout.sh"   # the width: jobs lowered to what memory holds
JOBS="$(blz_fanout_jobs)"
split -n "r/$JOBS" -d "$WORK/judged" "$WORK/corpus/part."
for part in "$WORK"/corpus/part.*; do
    python3 "$WORK/check.py" --list "$part" > "$part.res" &
done
wait
missing=$(cat "$WORK"/corpus/*.res 2>/dev/null | grep -P '\tMISSING ' || true)
judged=$(cat "$WORK"/corpus/*.res 2>/dev/null | awk -F'\t' '$2 ~ /^MATCHED / {split($2, a, " "); s += a[2]} END {print s + 0}')
inst=$(cat "$WORK"/corpus/*.res 2>/dev/null | awk -F'\t' '$2 ~ /^INSTANCES / {split($2, a, " "); s += a[2]} END {print s + 0}')
unknown=$(cat "$WORK"/corpus/*.res 2>/dev/null | grep -P '\tUNKNOWN ' || true)
named=$(cat "$WORK"/corpus/*.res 2>/dev/null | awk -F'\t' '$2 ~ /^NAMED / {split($2, a, " "); s += a[2]} END {print s + 0}')
units=$(cat "$WORK"/corpus/*.res 2>/dev/null | awk -F'\t' '$2 ~ /^UNITS / {split($2, a, " "); s += a[2]} END {print s + 0}')
dead=$(cat "$WORK"/corpus/*.res 2>/dev/null | awk -F'\t' '$2 ~ /^DEAD / {split($2, a, " "); s += a[2]} END {print s + 0}')
misplaced=$(cat "$WORK"/corpus/*.res 2>/dev/null | grep -P '\tMISPLACED ' || true)
runs=$(cat "$WORK"/corpus/*.res 2>/dev/null | awk -F'\t' '$2 ~ /^RUNS / {split($2, a, " "); s += a[2]} END {print s + 0}')
files=$(cat "$WORK"/corpus/*.res 2>/dev/null | grep -cP '\tMATCHED ' || true)
if [ -n "$missing" ]; then
    echo "✗ a call the emitted C makes is not an edge of the effect checks:" >&2
    printf '%s\n' "$missing" | sed -E 's/\tMISSING / /; s/^/    /' | head -n 40 >&2 || true
    echo "  fix: record the call where the typechecker decides the lowering that emits it (TC_emit_call, src/tc_emitted.blz)." >&2
    exit 1
fi
if [ -n "$misplaced" ]; then
    echo "✗ a cleanup is charged to a function whose C leads to no free of an arena:" >&2
    printf '%s\n' "$misplaced" | sed -E 's/\tMISPLACED / /; s/^/    /' | head -n 40 >&2 || true
    echo "  fix: who a free is charged to is the outermost body of the one it is in (Lcm_ran_note, src/lc_model.blz)." >&2
    exit 1
fi
if [ "$runs" -lt "$FLOOR_RUNS" ]; then
    echo "✗ lint_effect_edges held $runs cleanup runs to the C, and held at least $FLOOR_RUNS before." >&2
    exit 1
fi
if [ -n "$unknown" ]; then
    echo "✗ the emitted C has a function that the call graph has no name for, and that only a table outside every function names:" >&2
    printf '%s\n' "$unknown" | sed -E 's/\tUNKNOWN / /; s/^/    /' | head -n 40 >&2 || true
    echo "  fix: give the graph a unit for it (TC_generated_units, src/tc_emitted.blz), and an edge from what runs it." >&2
    exit 1
fi
# What only prints must not change what is answered: each program with a cleanup run is asked
# once more with no channel on, and ends as it did with them (a refusal that the trace hid was
# seen by nobody here).
alone() {   # <key> TAB <exit status> TAB <path>
    local key rc path now=0
    IFS=$'\t' read -r key rc path <<< "$1"
    env -u BLITZ_TRACE_EFFECT_EDGES "$BLITZC" "$path" /dev/null > /dev/null 2>&1 || now=$?
    [ "$now" = "$rc" ] || printf '%s\t%s with the trace, %s without\n' "$path" "$rc" "$now"
}
export -f alone
export BLITZC
# (The control: a program that is accepted, said to have been refused with the trace on.)
printf 'fn main()\n    println(1)\nend\n' > "$WORK/accepted.blz"
if [ -z "$(alone "x"$'\t'"1"$'\t'"$WORK/accepted.blz")" ] || [ -n "$(alone "x"$'\t'"0"$'\t'"$WORK/accepted.blz")" ]; then
    echo "✗ lint_effect_edges: a program that ends another way without the trace is not reported, or one that ends the same is." >&2
    exit 1
fi
grep -l '^RUN ' "$PASS"/u/*.err 2>/dev/null | sed -E 's!.*/!!; s!\.err$!!' | sort > "$WORK/with_runs"
awk -F'\t' 'NR == FNR {k[$1] = 1; next} $1 in k' "$WORK/with_runs" "$PASS/index.tsv" > "$WORK/again"
differs=$(tr '\n' '\0' < "$WORK/again" | xargs -0 -r -P "$JOBS" -I{} bash -c 'alone "$1"' _ {})
again=$(wc -l < "$WORK/again")
if [ -n "$differs" ]; then
    echo "✗ a program with a cleanup ends another way with the trace on than without:" >&2
    sed 's/^/    /' <<< "$differs" >&2
    echo "  fix: what only prints changes no answer (CalleeIndex.takes, src/tc_effects.blz)." >&2
    exit 1
fi
if [ "$again" -lt "$FLOOR_AGAIN" ]; then
    echo "✗ lint_effect_edges asked $again programs once more without the trace, and asked at least $FLOOR_AGAIN before." >&2
    exit 1
fi
# A checker that no longer finds a function in the C judges none of its calls and
# reports none missing.
if [ "$judged" -lt "$FLOOR_CALLS" ] || [ "$inst" -lt "$FLOOR_INSTANCES" ]; then
    echo "✗ lint_effect_edges judged $judged calls, $inst of them in instances of generics; it judged at least $FLOOR_CALLS and $FLOOR_INSTANCES." >&2
    echo "  Either the C names a function in a form the checker does not read (check.py, \`head\` and \`instance\`), or programs were removed: then lower the floor to what is judged now." >&2
    exit 1
fi
echo "✓ every call the emitted C makes is an edge of the effect checks ($judged calls, $inst of them in instances of generics, in $files programs; $units C functions the graph names, $named judged where they are named, $dead that nothing names; $runs cleanups, each of a function that leads to a free, and $again programs with one that end the same with no trace)"
exit 0
