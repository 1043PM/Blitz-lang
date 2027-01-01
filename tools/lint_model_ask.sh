#!/usr/bin/env bash
#
# THE LIFETIME MODEL LEARNS WHAT IS NOT IN A BODY THROUGH ONE DOOR, src/lcm_ask.blz.
#
# WHAT IT CATCHES. A read of a declaration, of the typechecker or of a flag of the program that a walk makes and that the
# door doesn't note. A verdict that is kept names what it depends on by the door's notes, so such a read is a dependency
# nobody knows of: an edit there would leave a stale verdict standing. What is allowed is listed, and not what is refused:
#
#   1. The model's files (src/lc_model.blz, src/lcm_*.blz, src/lc_text.blz, src/lc_order.blz) import the modules listed in MODULES
#      and no other. A name is visible only where its module is imported (E_NOT_IMPORTED), so nothing else of the compiler can be
#      called there. Of three modules, the names in SOME. And of two that MODULES has for their types, the functions in FUNCTIONS
#      alone: the parser's read what a pass wrote on a node (`AST_may_hold`), and the switches' ask the environment.
#   2. A field of `Ask` is read by src/lcm_ask.blz alone: `ask` is followed by a question, `.name(`, in each file of src/ that
#      imports the door or the model. (One that imports neither has no such value.) It is handed on by src/lcm_again.blz alone, to
#      the functions in HANDED, which take one by its type. In the model's files no field is called as the ones that lead on from
#      an Ask are (`.tc`, `.decls`, `.before`), whatever it is a field of; no struct but LcmProg holds an Ask; and what makes one is called by the functions in MAKERS alone.
#   3. Of a syntax node the model's files read the fields in NODE and no other: its marks (`ASTNode_*`, `.annex`) and what another
#      pass wrote on it (`.ovf_proven`, `.memo`, `.value_type`) are of the program. Each local there has its type written, so a
#      node is seen to be one by its name.
#   4. No question of the door answers with a value from which the typechecker, the declarations or a syntax node is reached, by any
#      number of fields.
#   5. Each function of the door that reads its tables, itself or by a helper, hands the answer to a function that notes it, and
#      doesn't return between the two but by its mode; but for those listed in OUTSIDE. Those are asked before the first walk or
#      after the last: no function that a walk reaches (tools/lc_model_source.py) asks one.
#   6. No struct of the modules in MODULES has a field that leads to the typechecker or the declarations, but the door's: a
#      field of a field is read with no import, so rule 1 alone would let `sh.clo.tc` by.
#   7. No function of the model's files takes a function: what a closure reads is where it was written. And none that a walk
#      reaches asks the machine: its environment, a file, the time (MACHINE has the one that does, and why).
#   8. No function that a walk reaches calls one of the replay (the files in REPLAY, tools/lc_model_source.py): there alone is an Ask
#      handed on, so a call of a function there would be a way round the door that rule 2 admits.
#
# WHAT IT DOES NOT CATCH. It reads names and not types. A module of MODULES that comes to read something of the program by itself
# (a global, a file) and hands it on as a number is not seen; nor is a question whose note says less than its answer. The lowered
# form of another body, a callee's summary, and a flag that a pass wrote in a field of the model (`wide`, `word`) are the model's own:
# the replay of a walk with empty tables is what tells whether those are noted, and tools/lc_model_fields.py which fields it has to be handed.
#
# Usage:
#   tools/lint_model_ask.sh [src-dir]
#   tools/lint_model_ask.sh --self-test
set -euo pipefail

scan() {
    python3 - "$1" "$(cd "$(dirname "$0")" && pwd)" <<'PY'
import glob, os, re, sys
src = sys.argv[1]
sys.path.insert(0, sys.argv[2])
import lc_model_source as source
MODULES = {"src/" + m + ".blz" for m in "vir vir_clo lc_model lcm_ask lcm_split lcm_values lcm_reach lcm_renew lcm_ways lcm_note lcm_again error_kinds scc lc_order lc_text parser ty diag_ablate".split()}
SOME = {"src/arena_hint.blz": (r"\b(?:ArenaHint_\w+|ARENA_\w+)", {"ARENA_KILL_OP", "ArenaHint_from_caller"}), "src/tc_call.blz": (r"\b(?:TC_\w+|TypeChecker\w*)", {"TC_is_print_family"}),
        "src/lifetime_checker.blz": (r"\b(?:LifetimeChecker\w*|LC_\w+)", {"LC_expr_text", "LC_clone_text"})}
FUNCTIONS = {"parser.blz": {"Parser_name_at": None}, "diag_ablate.blz": {"Switch_fault": "Lcm_new"}}      # By whom, where it is one.
MAKERS = {"Ask_new": {"Vir_run"}, "Ask_anew": {"LcmAgain_group", "LcmAgain_asksAgain"}, "Ask_ofNotes": {"LcmAgain_group"}, "Ask_ofNobody": {"Ask_ofNotes", "LcmAgain_alone"}}
HANDED = {"LcmAgain_asksAgain": "lcm_again.blz"}     # What the program's own door noted is asked again: by the replay, in this file alone.
NODE = set("type line lexeme children condition left right body alt_body is_pub".split())
MACHINE = {("Lcm_groupWalk", "Time")}      # How long a walk took, which it prints and nothing reads.
OUTSIDE = {"Ask_new", "Ask_set", "Ask_setNever", "Ask_nowNever", "Ask_bodyIsNew", "Ask_nowReadsC", "Ask_bodiesReadC", "Ask_stdBodyIs",
           "Ask_shapeOf", "Ask_cOf", "Ask_arenaRun", "Ask_longestRun", "Ask_externs", "Ask_released", "Ask_fileText", "Ask_anew", "Ask_ofNotes", "Ask_isStdFile",
           "Ask_ofNobody", "Ask_bodyIs", "Ask_bodyNamed", "Ask_asked", "Ask_putBack", "Ask_hasNoted", "Ask_again"}
hits = []
all_of = source.Source(src)
def code(path):
    out = []
    for l in open(path, encoding="utf-8").read().split("\n"):
        if '"' not in l and "//" not in l:
            out.append(l)
            continue
        l = re.sub(r'"(?:[^"\\]|\\.)*"', lambda m: m[0] if l.startswith("import ") else '""', l)
        out.append(re.sub(r"//.*", "", l))
    return out
files = sorted(glob.glob(os.path.join(src, "*.blz")))
door = os.path.join(src, "lcm_ask.blz")
model = [f for f in files if (os.path.basename(f) in ("lc_model.blz", "lc_text.blz", "lc_order.blz") or os.path.basename(f).startswith("lcm_")) and f != door and not f.endswith("_test.blz")]
if door not in files or not any(f.endswith("lc_model.blz") for f in model): sys.exit("lint_model_ask: no model or no door in " + src)
for f in model:
    for i, l in enumerate(code(f), 1):
        m = re.match(r'import "([^"]+)"', l)
        if m and m[1] not in MODULES and m[1] not in SOME and not m[1].startswith("std/"):
            hits.append((f, i, f"the model imports {m[1]}: what it needs of it is a question of src/lcm_ask.blz"))
        for rx, name in SOME.values():
            for w in re.findall(rx, l):
                if w not in name: hits.append((f, i, f"the model names {w}: ask it through src/lcm_ask.blz"))
        for w in re.findall(r"\.(?:tc|decls|before)\b(?!\()", l): hits.append((f, i, f"the model reads `{w}`, a field by which an Ask leads to the program"))
        if re.match(r"\s*(?:const|mut) \w+ = (?!(?:Arena|StringBuilder)\.new\()", l): hits.append((f, i, "a local whose type isn't written: what it leads to can't be told here"))
        if re.match(r"\s*(?:const|mut) \{", l): hits.append((f, i, "a local whose type isn't written: what it leads to can't be told here"))
        if re.match(r"(?:pub )?(?:generic )?fn .*: \*?fn\(", l): hits.append((f, i, "a function of the model takes a function: what that reads is not seen here"))
        for w in re.findall(r"\bASTNode_\w+|\.annex\b", l): hits.append((f, i, f"the model reads a syntax node's marks ({w}): Ask_c has a declaration's"))
for of, may in FUNCTIONS.items():
    there = set(re.findall(r"^(?:pub )?(?:generic )?fn (\w+)", all_of.text[of], re.M))
    for w in sorted(set(may) - there): hits.append((os.path.join(src, of), 1, f"{w} is in FUNCTIONS, and {of} has none"))
    for f in model:
        inside = ""
        for i, l in enumerate(all_of.text[os.path.basename(f)].split("\n"), 1):
            inside = (re.findall(r"^(?:pub )?(?:generic )?fn (\w+)", l) or [inside])[0]
            for w in set(re.findall(r"\b\w+\b", l)) & there:
                if w not in may or may[w] not in (None, inside): hits.append((f, i, f"the model calls {w} of src/{of}: ask what it says through src/lcm_ask.blz"))
for f in files:
    if f == door: continue
    lines = code(f)
    if not any(l in ('import "src/lc_model.blz"', 'import "src/lcm_ask.blz"') for l in lines): continue
    own = set(re.findall(r"\b(\w+): \*?Ask\b", "\n".join(lines)))
    for i, l in enumerate(lines, 1):
        for m in re.finditer(r"\.ask\b(?!\.\w+\()(?! = \w+$)", re.sub(r"\b(?:" + "|".join([h for h, of in HANDED.items() if of == os.path.basename(f)] or ["-"]) + r")\((?:[\w.]+, )*\w+\.ask(?=[,)])", "", l)): hits.append((f, i, "a field of Ask is read, or Ask handed on, outside src/lcm_ask.blz"))
        for v in own - {"ask"}:
            if re.search(r"\b" + v + r"\.\w+\b(?!\()", l) and re.search(r"\b" + v + r": \*?Ask\b", "\n".join(lines[max(0, i - 60):i])): hits.append((f, i, f"a field of Ask is read through `{v}` outside src/lcm_ask.blz"))
        if re.search(r"(?<!\.)\bask\.\w+\b(?!\()", l): hits.append((f, i, "a field of Ask is read outside src/lcm_ask.blz"))
def at(name):
    f, t = all_of.fn[name]
    return os.path.join(src, f), all_of.text[f][:all_of.text[f].index(t)].count("\n") + 1
# Every struct of src/, and what its fields' types name.
structs = {}
for t in all_of.text.values():
    for m in re.finditer(r"^(?:pub )?(?:generic )?struct (\w+)[^\n]*\n(.*?)^end", t, re.M | re.S):
        structs[m[1]] = {w for l in re.findall(r"^\s+\w+: ([^=\n]*)", m[2], re.M) for w in re.findall(r"\w+", l)}
def leads(ty):
    seen, todo = set(), re.findall(r"\w+", ty)
    while todo:
        w = todo.pop()
        if w in ("ASTNode", "TypeChecker", "DeclIndex"): return w
        if w not in seen:
            seen.add(w)
            todo += structs.get(w, ())
    return None
for name, (f, t) in all_of.fn.items():
    path = os.path.join(src, f)
    # (The function that makes the model's program is where it is lowered: outside the files that all_of.fn has.)
    if path not in model: continue
    nodes = set(re.findall(r"\b(\w+): \*ASTNode\b", t))
    reads = [m for v in nodes for m in re.findall(r"(?<![\w.])" + v + r"\.(\w+)\b", t)] + re.findall(r"\b(?:[sd]_node|wm_node)\[(?:[^\[\]]|\[[^\[\]]*\])*\]\.(\w+)", t)
    reads += re.findall(r"\.(?:decl|unit|left|right|condition|body|alt_body)\.(\w+)", t) + re.findall(r"\.children\[[^\]]*\]\.(\w+)", t)
    for w in sorted(set(reads) - NODE): hits.append((*at(name), f"the model reads .{w} of a syntax node, which another pass may write ({name})"))
for f in model:
    for m in re.finditer(r"^(?:pub )?struct (\w+)\n(.*?)^end", all_of.text[os.path.basename(f)], re.M | re.S):
        if m[1] != "LcmProg" and re.search(r": [^\n]*\bAsk\b", m[2]): hits.append((f, 1, f"struct {m[1]} holds an Ask: only LcmProg does"))
for f, t in all_of.text.items():
    if f == "lcm_ask.blz": continue
    for m in re.finditer(r"^(?:pub )?(?:generic )?fn (\w+)[^\n]*\n.*?^end$", t, re.M | re.S):
        for made, by in MAKERS.items():
            if re.search(r"\b" + made + r"\(|\bask\w*\." + made[4:] + r"\(|\b(?:" + "|".join(set(re.findall(r"\b(\w+): \*?Ask\b", m[0])) or {"-"}) + r")\." + made[4:] + r"\(", m[0]) and m[1] not in by:
                hits.append((os.path.join(src, f), t[:m.start()].count("\n") + 1, f"{m[1]} calls {made}, whose answer leads to the program: only {', '.join(sorted(by))} may"))
for f in files:
    if "src/" + os.path.basename(f) not in MODULES or f == door: continue
    t = "\n".join(code(f))
    for m in re.finditer(r"^(?:pub )?(?:generic )?struct (\w+)[^\n]*\n(.*?)^end", t, re.M | re.S):
        for w in re.finditer(r"^\s+(\w+): [^\n]*\b(TypeChecker|DeclIndex)\b", m[2], re.M):
            hits.append((f, t[:m.start(2) + w.start(1)].count("\n") + 1, f"{m[1]}.{w[1]} leads the model to {w[2]}"))
# The door's questions.
READS = r"\bq\.(?:tc|decls|flags|never|c_reads|of_std|off_bound)\b"
NOTES = r"\bq\.(?:\w+Said|note|isNoted)\("
asks = {name: t for name, (f, t) in all_of.fn.items() if f == "lcm_ask.blz"}
helpers = [name for name in OUTSIDE if name in asks and re.search(READS, asks[name])]
by_helper = r"\b(?:" + "|".join(helpers) + r")\(|\bq\.(?:" + "|".join(h[4:] for h in helpers) + r")\("
n = 0
for name, t in asks.items():
    head, _, body = t.partition("\n")
    gives = head.partition(" -> ")[2]
    if gives and name not in MAKERS and leads(gives): hits.append((*at(name), f"{name} answers with {gives}, which leads to {leads(gives)}"))
    if name in OUTSIDE: continue
    lines = body.split("\n")
    read = [i for i, l in enumerate(lines) if re.search(READS, l) or re.search(by_helper, l)]
    if not read: continue
    n += 1
    noted = [i for i, l in enumerate(lines) if re.search(NOTES, l)]
    if not noted: hits.append((*at(name), f"{name} reads the door's tables and notes no answer"))
    elif any(re.search(r"\breturn\b", l) and "q.mode" not in l for l in lines[read[0]:noted[-1]]): hits.append((*at(name), f"{name} may return before it notes its answer"))
walk = all_of.reached(source.WALK)
# (What a question calls in the door is part of it.)
for name in sorted(walk):
    f, t = all_of.fn[name]
    for w in sorted(all_of.calls[name]):
        if all_of.fn[w][0] in source.REPLAY: hits.append((*at(name), f"{name}, which a walk reaches, calls {w} of the replay ({all_of.fn[w][0]})"))
    if f == "lcm_ask.blz": continue
    for w in sorted(OUTSIDE - {"Ask_shapeOf", "Ask_cOf", "Ask_arenaRun", "Ask_longestRun"}):
        if re.search(r"\b" + w + r"\(|\bask\." + w[4:] + r"\(", t): hits.append((*at(name), f"{name}, which a walk reaches, asks {w}, which isn't noted"))
    for w in set(re.findall(r"\b(OS|File|Dir|Time|Process|Net|Http|Rand|Stdin)[._]\w+\(", t)):
        if (name, w) not in MACHINE: hits.append((*at(name), f"{name}, which a walk reaches, asks the machine ({w})"))
if n < 20: hits.append((door, 1, f"only {n} questions were found: the scan reads this file wrong"))
hits = sorted(set(hits))
for f, i, t in hits: print(f"{f}:{i}: {t}")
sys.exit(1 if hits else 0)
PY
}

if [ "${1:-}" = "--self-test" ]; then
    here=$(cd "$(dirname "$0")/.." && pwd)
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/lint_model_ask.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    cp "$here"/src/*.blz "$tmp/"
    scan "$tmp" >/dev/null || { echo "✗ lint_model_ask self-test: the tree itself is reported"; scan "$tmp" | head || true; exit 1; }
    # plant <file> <line of Blitz to add at its end> <what must be said>
    plant() {
        cp "$here/src/$1" "$tmp/$1"; printf '%s\n' "$2" >> "$tmp/$1"
        out=$(scan "$tmp" || true)
        cp "$here/src/$1" "$tmp/$1"
        case "$out" in *"$3"*) ;; *) echo "✗ lint_model_ask self-test: not reported: $1: $2"; head -3 <<< "$out"; exit 1 ;; esac
    }
    plant lcm_renew.blz 'import "src/decl_index.blz"' 'the model imports src/decl_index.blz'
    plant lc_model.blz '    const d: bool = ArenaHint_defer_may_free(a, b, c, n, e)' 'the model names ArenaHint_defer_may_free'
    plant lc_model.blz '    const d: bool = ASTNode_keeps(n)' "a syntax node's marks"
    plant lcm_values.blz $'fn LcmVals_planted(n: *ASTNode) -> bool\n    return AST_may_hold(n, NodeType.MethodCall)\nend' 'the model calls AST_may_hold'
    plant lcm_reach.blz $'fn LcmReach_planted(n: *ASTNode) -> bool\n    return AST_may_emit(n)\nend' 'the model calls AST_may_emit'
    plant lcm_split.blz $'fn LcmSplit_planted(a: *Arena) -> bool\n    return Ablate_off(a, "L015")\nend' 'the model calls Ablate_off'
    plant lcm_split.blz $'fn LcmSplit_planted(a: *Arena) -> string\n    return Switch_fault(a)\nend' 'the model calls Switch_fault'
    plant lcm_ways.blz '    if o.sh.ask.flags[0] return true end' 'a field of Ask'
    plant lc_told.blz '    const t: bool = m.ask.never[0]' 'a field of Ask'
    plant lc_model.blz '    const q: *Ask = sh.ask' 'Ask handed on'
    plant lc_model.blz '    LcmPlanted_asks(sh, sh.ask)' 'Ask handed on'
    plant lc_model.blz $'fn Lcm_planted(sh: *LcmProg, comp: *Vec<i64>, e: *LcmAgain) -> bool\n    return LcmAgain_asksAgain(sh, comp, e, sh.ask, null)\nend' 'Ask handed on'
    plant lcm_ask.blz $'fn Ask_planted(q: *Ask, k: i64) -> bool\n    return q.never[k]\nend' 'Ask_planted reads'
    plant lcm_ask.blz $'fn Ask_planted(q: *Ask, w: string) -> *ASTNode\n    return null\nend' 'Ask_planted answers with'
    plant lcm_ask.blz $'struct AskPlanted\n    def: *ASTNode\nend\n\nfn Ask_planted(q: *Ask) -> *AskPlanted\n    return null\nend' 'AskPlanted'
    plant lc_model.blz $'fn Lcm_planted(sh: *LcmProg) -> i64\n    const z = sh.ask.anew()\n    return 0\nend' "a local whose type isn't written"
    plant lc_model.blz $'fn Lcm_planted(sh: *LcmProg) -> i64\n    const z: *Ask = sh.ask.anew()\n    return 0\nend' 'Lcm_planted calls Ask_anew'
    plant lcm_split.blz '    return x.y.decls.program == null' 'the model reads `.decls`'
    plant lcm_split.blz $'struct LcmPlanted\n    q: *Ask\nend' 'LcmPlanted holds an Ask'
    plant lcm_split.blz $'fn LcmSplit_planted(g: fn(i64) -> i64) -> i64\n    return g(1)\nend' 'takes a function'
    plant lcm_values.blz $'fn LcmVals_planted(n: *ASTNode) -> bool\n    return n.ovf_proven\nend' 'reads .ovf_proven of a syntax node'
    plant lcm_values.blz $'fn LcmVals_planted(b: *VirBody) -> bool\n    return b.s_node[0].memo\nend' 'reads .memo of a syntax node'
    plant lc_text.blz 'import "src/decl_index.blz"' 'the model imports src/decl_index.blz'
    plant lcm_ask.blz $'fn Ask_planted(q: *Ask, w: string) -> i64\n    return Ask_longestRun(q, w)\nend' 'Ask_planted reads'
    plant lcm_ask.blz $'fn Ask_planted(q: *Ask, w: string) -> bool\n    const v: bool = q.never[0]\n    if v return v end\n    q.flagSaid("x", w, 0, null, v)\n    return v\nend' 'may return before it notes'
    inside() {
        sed -i "s/^fn Lcm_groupWalk(.*/&\n    $1/" "$tmp/lc_model.blz"
        out=$(scan "$tmp" || true); cp "$here/src/lc_model.blz" "$tmp/lc_model.blz"
        case "$out" in *"$2"*) ;; *) echo "✗ lint_model_ask self-test: not reported in a walk: $1"; head -3 <<< "$out"; exit 1 ;; esac
    }
    inside 'const cs: Vec<*AskC> = sh.ask.externs(sh.pa)' 'which a walk reaches, asks Ask_externs'
    inside 'if OS.getenv(sh.pa, "HOME").length > 0 return end' 'asks the machine (OS)'
    # (A wrapper in the replay's own file, where an Ask may be handed on.)
    printf '%s\n' 'fn LcmAgain_planted(sh: *LcmProg, comp: *Vec<i64>, e: *LcmAgain) -> bool' '    return LcmAgain_asksAgain(sh, comp, e, sh.ask, null)' 'end' >> "$tmp/lcm_again.blz"
    scan "$tmp" >/dev/null || { echo "✗ lint_model_ask self-test: reported, and no walk calls it: LcmAgain_planted"; exit 1; }
    inside 'if LcmAgain_planted(sh, comp, null) return end' 'which a walk reaches, calls LcmAgain_planted of the replay'
    cp "$here/src/lcm_again.blz" "$tmp/lcm_again.blz"
    plant vir_clo.blz $'struct VirPlanted\n    n: i64\n    tc: *TypeChecker\nend' 'VirPlanted.tc leads the model to TypeChecker'
    echo "✅ lint_model_ask self-test: each of 29 ways round the door is reported, and the tree is admitted"
    exit 0
fi

# EVIDENCE(src-lcm-ask): a file of the model that reads the declarations around the door fails
scan "${1:-$(cd "$(dirname "$0")/.." && pwd)/src}" || {
    echo "✗ lint_model_ask: the lifetime model reads something of the program round src/lcm_ask.blz"
    exit 1
}
echo "✅ lint_model_ask: all that the lifetime model asks of the program goes through src/lcm_ask.blz"
