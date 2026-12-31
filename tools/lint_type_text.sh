#!/usr/bin/env bash
#
# A TYPE IS A *Ty, AND NO PLACE IN src/ TREATS ONE AS TEXT — the gate that
# keeps DEBT(type-as-text) closed (R74, P14).
#
# WHAT IT CATCHES. A type is held as a `*Ty` from where it is read to where it
# is printed; a reader that inspects printed type text by hand is a place a
# spelling it did not expect is silently misread — `startsWith("Result")`
# matches a user's `ResultSet`, a one-star rebuild turns `**Vec<i64>` into
# `Vec*<i64>*`. This counts, per file, every kind of text-typed access in src/
# (the categories below) and fails on ANY: there is no baseline. The port that
# emptied every category is R74 (P0-P14); the replacement for each is
# in docs/ai/skills/01_ast_architecture.md §7.
#
#   C1  the record read as TEXT: Rec_text / Rec_slot_text (the record itself,
#       ASTNode.value_ty / slot_ty, is a `*Ty`)
#   C2  a Symbol's type text: .type_name, .type_args (a Symbol holds `ty`)
#   C3  Ty_parse / Ty_parse_at / Ty_parse_exact outside src/ty.blz and
#       *_test.blz — src/ty.blz is the one place text becomes a Ty
#   C4  a named string type helper — each one the port deleted, by name, so a
#       reintroduced one is counted (TC_type_base, TC_strip_ptr, ... below)
#   C5  type surgery: a trailing-star byte test, indexOf("<"),
#       startsWith("Result / "Vec, endsWith("*"), endsWith(".payload"),
#       a `7` slice next to "Result_"
#   C6  a pseudo-type literal outside src/ty.blz: "__fn_type__", "__type__",
#       "Result_void", ".payload" — ty.blz spells each once (TY_FN_PHANTOM,
#       TY_TYPE_SLOT, TY_RESULT_VOID_C, Ty_payload_member_name). Not counted:
#       the C runtime's own name tables, src/c_env.blz and src/extern_known.blz (generated) and
#       src/tc_cnames.blz, where `Result_void` is the preamble typedef's name a
#       declaration must not take, and the drift lints read the literal.
#   C7  a write to a Ty outside src/ty.blz: a field assignment, Ty.alloc /
#       Ty_alloc / a `Ty {` literal, any use of `.args` other than
#       `.args.length` or an element read (`= t.args` and `&t.args` alias the
#       shared list), an element assignment, and `raw(t[...]) =` on a binding
#       the file declares `*Ty`: a Ty is shared, so one write corrupts every
#       reader of it. Not seen: a `raw` overwrite through a binding not
#       declared `*Ty` in the file, and C.
#       The lifetime model keeps a type's number at its node (Ty.num, written in
#       Lcm_tid alone), and it stands only while the node says what it said. So
#       in src/ty.blz a node is written only by the function that allocates it.
#   C8  a HashMap<string, ...> field whose NAME says it is keyed by a type —
#       a name component `type`, `types`, `ty` or `tys` (`type_cache`,
#       `first_ty`); a map keyed by a declaration's name says so instead
#   C9  .condition.lexeme read as a type outside parser*, doc_emit,
#       pkg_qualify and tparam_fresh — a NAME there is ASTNode_condition_name
#   C10 a comment or @doc citing a compiler function nothing declares
#   C11 a printed type inspected again: Ty_canonical / Ty_c / Ty_ident /
#       Ty_display / Ty_source(...) followed by .eq, .startsWith, .slice or [
#   C12 a reader of the typechecker's answer as TEXT where the answer is a
#       `*Ty` (TC_resolve_text, TC_value_text, TC_receiver_type_text)
#   C13 a type printed for a READER in any spelling but the author's (#773):
#       text a function builds for a message, a hint, a certificate or graph
#       output — a string variable it assigns prose to (a literal holding a
#       space, a backtick or a quote) — that takes a type from Ty_canonical,
#       Ty_list_canonical, Ty_args_canonical, TC_canonical_type, Ty_c,
#       Ty_list_c, Ty_ident or Ty_mangled, directly or through a string the
#       function bound to one. `Vec<N*>` is the canonical spelling of the
#       `Vec<*N>` the author wrote; a reader sees Ty_source / TC_ty_display /
#       TC_source_type. A key holds no prose, so it is not message text.
#
# NON-VACUITY. `--self-test` plants one violation of every category and
# requires each to be counted, a clean file to count nothing, and the two
# precision rules to hold (a C8 name component, not a substring: `arity` is no
# type; the C6 exemption names its two files and no other).
#
# Usage:
#   tools/lint_type_text.sh            # fail on any text-typed place in src/
#   tools/lint_type_text.sh --self-test
set -euo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

scan() {  # <path>... — prints "file<TAB>category<TAB>count", one per nonzero cell
    python3 - "$@" <<'PY'
import re, sys, glob, os
C4_NAMES = ["TC_type_base", "TC_strip_ptr", "TC_is_ptr_type", "TC_drop_type_args",
            "TC_type_args_of", "TC_inst_subst", "TC_inst_text", "TC_nth_joined", "TC_nth_targ",
            "TC_subst_targs_str", "TC_subst_targs_list", "TC_binding_decl_type",
            "CodeGen_recorded_type", "CodeGen_resolve_type_name", "CodeGen_ty_subst",
            "LoopVer_type_base", "LoopVer_type_arg", "Ty_text_ptrs", "Ty_text_without_ptrs",
            "Ty_base_of", "Ty_spells_result", "Ty_reaches_result", "Ty_begins_result",
            "TC_type_is_result", "TC_written_type", "TC_written_targs", "TC_symbol_targs",
            "TC_sig_ret_text", "TC_sig_param_text", "TC_payload_text", "GenericTemplateRegistry_nth",
            "TC_canonical_display", "TC_blitz_type_spelling", "Ty_list_ident", "Ty_text_is_arena_ptr",
            "Ty_text_names_arena", "TyBindings_add_text", "TyMatch_agrees", "TC_targ_depth",
            "CodeGen_ctype_is_result", "CodeGen_ctype_instance_of", "Ty_lexeme_shape",
            "TC_type_display", "Ty_signature", "TypeChecker_type_node_str", "TypeChecker_type_args_str"]
RULES = {
    "C1": re.compile(r"\bRec_(?:slot_)?text\("),
    "C2": re.compile(r"\.(?:type_name|type_args)\b"),
    "C3": re.compile(r"\bTy_parse(?:_at|_exact)?\("),
    "C4": re.compile(r"\b(?:%s)\(" % "|".join(C4_NAMES)),
    "C5": re.compile(r"\[[^\]\n]*\.length - 1\] (?:==|!=) (?:42|CH_STAR)\b|indexOf\(\"<\"\)|startsWith\(\"(?:Result|Vec)|endsWith\(\"\*\"\)|endsWith\(\"\.payload\"\)|\"Result_\".*\b7\b|\b7\b.*\"Result_\""),
    "C6": re.compile(r"\"(?:__fn_type__|__type__|Result_void|\.payload)\""),
    # A Ty is read outside src/ty.blz, never written. Its fields are not
    # assigned; it is not allocated in either spelling or built by literal;
    # and its argument list appears ONLY as `.args.length` or as a read of an
    # element `.args[i]` — any other use of `.args` (as a value: `= t.args`,
    # `&t.args`, a method, an element assignment) is a way to write a list
    # every holder of the type shares. A whole-value overwrite through `raw`
    # is RAW_TY below, for the bindings a file declares `*Ty`.
    "C7": re.compile(r"\.(?:base|ptrs|dep|num)\s*=(?!=)|\bTy\.alloc\(|\bTy_alloc\(|\bTy\s*\{|\.args\b(?!\.length\b|\[)|\.args\[(?:[^\[\]\n]|\[[^\[\]\n]*\])*\]\s*=(?!=)"),
    "C8": re.compile(r"^\s+(\w+)\s*:\s*HashMap<string,"),
    "C9": re.compile(r"\.condition\.lexeme\b"),
    "C11": re.compile(r"\bTy_(?:canonical|c|ident|display|source)\((?:[^()]|\([^()]*\))*\)(?:\.(?:eq|startsWith|slice)\b|\[)"),
    "C12": re.compile(r"\bTC_(?:resolve|value|receiver_type)_text\("),
}
C9_EXEMPT = re.compile(r"^(?:parser.*|doc_emit|pkg_qualify|tparam_fresh)\.blz$")
# The C runtime's name tables: `Result_void` there is the preamble typedef's
# NAME, which a declaration must not take, read as a literal by the drift lints.
C6_EXEMPT = re.compile(r"^(?:c_env|extern_known|tc_cnames)\.blz$")
TYPE_WORDS = {"type", "types", "ty", "tys"}
# C10's universe. A citation is a name of the COMPILER'S OWN shape — its
# prefix is one src/ declares at least three functions under, and std/ declares
# none under (so `Vec_i64`, `Pt_equal`, a retired std name in a history note
# are examples, not citations) — and it is stale when nothing in src/ or std/
# declares it as a fn, const or type. A name ending in `_` cites a family.
CITE = re.compile(r"\b([A-Z][A-Za-z0-9]*_[A-Za-z0-9_]*[A-Za-z0-9])\b(?!_)")
DECL = re.compile(r"^\s*(?:pub\s+)?(?:generic\s+)?(?:fn|const|struct|enum|union|machine|resource)\s+([A-Za-z_]\w*)", re.M)
FNDECL = re.compile(r"^\s*(?:pub\s+)?(?:generic\s+)?fn\s+([A-Za-z_]\w*)", re.M)

files = []
for path in sys.argv[1:]:
    files += sorted(glob.glob(os.path.join(path, "*.blz"))) if os.path.isdir(path) else [path]
texts = {f: open(f, encoding="utf-8").read() for f in files}
repo = os.environ.get("LINT_REPO", "")
src_texts = dict(texts)
std_texts = {}
if repo:
    for f in glob.glob(os.path.join(repo, "src", "*.blz")):
        src_texts.setdefault(f, open(f, encoding="utf-8").read())
    for f in glob.glob(os.path.join(repo, "std", "*.blz")):
        std_texts[f] = open(f, encoding="utf-8").read()
declared = set()
prefix_count = {}
for t in src_texts.values():
    declared.update(DECL.findall(t))
    for n in FNDECL.findall(t):
        if "_" in n: prefix_count[n.split("_")[0]] = prefix_count.get(n.split("_")[0], 0) + 1
std_prefixes = set()
for t in std_texts.values():
    declared.update(DECL.findall(t))
    for n in FNDECL.findall(t):
        if "_" in n: std_prefixes.add(n.split("_")[0])
own_prefixes = {p for p, k in prefix_count.items() if k >= 3 and p not in std_prefixes and p[0].isupper()}
LIST_C10 = os.environ.get("LINT_LIST_C10") == "1"

# C7's whole-value form: `raw(t[0]) = ...` overwrites every field of the Ty
# `t` points at. Read off the file's own declarations: a parameter or local
# declared `*Ty`.
TY_DECL = re.compile(r"\b(\w+)\s*:\s*\*Ty\b")

# C13, read per function: which string variables hold text for a reader (one
# is ever assigned prose), which hold a non-author print of a type, and which
# assignments to the first take from the second.
C13_PRINT = r"(?:Ty_canonical|Ty_list_canonical|Ty_args_canonical|TC_canonical_type|Ty_c|Ty_list_c|Ty_ident|Ty_mangled)"
C13_CALL = re.compile(r"\b%s\(" % C13_PRINT)
C13_BIND = re.compile(r"\b(?:const|mut)\s+(\w+)\s*:\s*string\s*=\s*%s\(" % C13_PRINT)
C13_PROSE = re.compile(r'"[^"\n]*(?: |`|\')[^"\n]*"')
C13_ASSIGN = re.compile(r"^\s*(?:(?:const|mut)\s+(\w+)\s*:\s*string\s*=|(\w+)\s*=(?!=))\s*(.*)$")
C13_FN = re.compile(r"^(?:pub\s+)?(?:generic\s+)?fn\s|^test\s")
def c13(text):
    lines = text.split("\n")
    code = []
    for l in lines:
        st = l.strip()
        code.append("" if (st.startswith("//") or st.startswith("purpose:") or st.startswith("why:")) else l)
    starts = [i for i, l in enumerate(lines) if C13_FN.match(l)] + [len(lines)]
    hits = []
    for a, b in zip(starts, starts[1:]):
        bound, msg = set(), set()
        for l in code[a:b]:
            m = C13_BIND.search(l)
            if m: bound.add(m.group(1))
            m = C13_ASSIGN.match(l)
            if m and C13_PROSE.search(m.group(3) or ""): msg.add(m.group(1) or m.group(2))
        for j in range(a, b):
            m = C13_ASSIGN.match(code[j])
            if not m or (m.group(1) or m.group(2)) not in msg: continue
            rhs = m.group(3)
            if C13_CALL.search(rhs) or any(re.search(r"(?:concat\(\s*\w+(?:\.arena)?\s*,\s*|\{)%s\b" % v, rhs) for v in bound):
                hits.append(j + 1)
    return hits
LIST_C13 = os.environ.get("LINT_LIST_C13") == "1"

# C7 where a line's function is what tells: the lines of ty.blz that write a node the function did not allocate, and those of
# lc_model.blz that keep a node's number, which are no such write.
TY_MADE = re.compile(r"\b(\w+)\s*:\s*\*Ty\s*=\s*Ty\.alloc\(")
TY_FIELD = re.compile(r"\b(\w+)\.(?:base|ptrs|dep|num|args)\s*=(?!=)")
TY_NUM = re.compile(r"\.num\s*=(?!=)")
def by_function(text):
    """(the number of each line, the line, the name of its function, the nodes that the function allocates)"""
    lines = text.split("\n")
    starts = [i for i, l in enumerate(lines) if C13_FN.match(l)] + [len(lines)]
    for a, b in zip(starts, starts[1:]):
        m = re.search(r"fn\s+(\w+)", lines[a])
        made = set(TY_MADE.findall("\n".join(lines[a:b])))
        for i in range(a, b):
            if not lines[i].strip().startswith("//"): yield i + 1, lines[i], m.group(1) if m else "", made
RAW_TY = re.compile(r"raw\(\s*(\w+)\[(?:[^\[\]\n]|\[[^\[\]\n]*\])*\]\s*\)\s*=(?!=)")

for f, text in texts.items():
    base = os.path.basename(f)
    is_ty = base == "ty.blz"
    is_test = base.endswith("_test.blz")
    ty_names = set(TY_DECL.findall(text))
    counts = {}
    numbered = {n for n, l, fn, _ in by_function(text) if fn == "Lcm_tid" and TY_NUM.search(l)} if base == "lc_model.blz" else set()
    if is_ty:
        for n, l, fn, made in by_function(text):
            bad = sum(1 for v in TY_FIELD.findall(l) if v not in made) + sum(1 for v in RAW_TY.findall(l) if v in ty_names) + len(TY_NUM.findall(l))
            if bad: counts["C7"] = counts.get("C7", 0) + bad
    for lineno, line in enumerate(text.split("\n"), 1):
        stripped = line.strip()
        is_comment = stripped.startswith("//") or stripped.startswith("purpose:") or stripped.startswith("why:")
        if is_comment:
            # C10: a citation of the compiler's own shape that nothing declares.
            for name in CITE.findall(line):
                if name in declared or name.split("_")[0] not in own_prefixes: continue
                counts["C10"] = counts.get("C10", 0) + 1
                if LIST_C10: print("C10\t%s:%d\t%s" % (f, lineno, name), file=sys.stderr)
            continue
        for cat, rx in RULES.items():
            if cat == "C3" and (is_ty or is_test): continue
            if cat == "C6" and (is_ty or is_test): continue
            if cat == "C7" and (is_ty or lineno in numbered): continue
            if cat == "C9" and C9_EXEMPT.match(base): continue
            if cat == "C6" and C6_EXEMPT.match(base): continue
            if cat == "C8":
                n = sum(1 for name in rx.findall(line) if TYPE_WORDS & set(name.lower().split("_")))
                if n: counts[cat] = counts.get(cat, 0) + n
                continue
            n = len(rx.findall(line))
            if cat == "C7" and not is_ty:
                n += sum(1 for v in RAW_TY.findall(line) if v in ty_names)
            if n: counts[cat] = counts.get(cat, 0) + n
    if not is_ty and not is_test:
        for lineno in c13(text):
            counts["C13"] = counts.get("C13", 0) + 1
            if LIST_C13: print("C13\t%s:%d" % (f, lineno), file=sys.stderr)
    rel = os.path.relpath(f, repo) if repo else f
    for cat in sorted(counts, key=lambda c: int(c[1:])):
        print("%s\t%s\t%d" % (rel, cat, counts[cat]))
PY
}

report() {  # <current> — prints every place with its replacement, exit 1 on any
    python3 - "$1" <<'PY'
import sys
cur = []
for l in open(sys.argv[1]):
    if not l.strip(): continue
    f, c, n = l.rstrip("\n").split("\t")
    cur.append((f, c, int(n)))
HELP = {
    "C1": "the record is a `*Ty` — ask the tree (value_ty / slot_ty), not its printed text",
    "C2": "a Symbol holds its type as a tree — read `sym.ty`",
    "C3": "only src/ty.blz turns text into a Ty — read the tree the producer already has",
    "C4": "a text helper the *Ty port deleted — ask the tree (Ty_base_name, Ty_is_result, .ptrs, Ty_eq ...)",
    "C5": "type surgery on text — ask the tree (`startsWith(\"Result\")` matches a user's ResultSet)",
    "C6": "a pseudo-type spelled outside src/ty.blz — use its constant or predicate there",
    "C7": "a Ty is written only in src/ty.blz, by the function that allocates it (its number only in Lcm_tid) — build a new one",
    "C8": "a map whose name says it is keyed by a type — key it by a declaration name or a C symbol, and name it so",
    "C9": "an AST lexeme used as a type — read the type it denotes (TC_denotes, Ty_of_written) or its NAME (ASTNode_condition_name)",
    "C10": "a comment or @doc cites a function nothing declares — fix or drop the citation",
    "C11": "a printed type inspected again — ask the tree before printing",
    "C12": "the typechecker's answer read as text — read the `*Ty` (TC_resolve_expr_type, TC_canonical_value_type)",
    "C13": "a type printed for a reader in a non-author spelling — Ty_source / TC_ty_display / TC_source_type (LINT_LIST_C13=1 lists the lines)",
}
for f, cat, n in cur:
    print("✗ %s: %s %d — %s" % (f, cat, n, HELP[cat]))
if cur:
    print("  categories and replacements: docs/ai/skills/01_ast_architecture.md §7")
    sys.exit(1)
print("✅ type text: no place in src/ treats a type as text")
PY
}

# One EXIT trap, set before either path makes its scratch, names both.
trap 'rm -rf ${tmp:+"$tmp"}; rm -f ${cur:+"$cur"}' EXIT
if [ "${1:-}" = "--self-test" ]; then
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/lint_type_text.XXXXXX")
    cat > "$tmp/bad.blz" <<'EOF2'
fn bad(n: *ASTNode, s: *Symbol, t: *Ty, m: string) -> bool
    const a: string = Rec_text(arena, n)
    const b: string = s.type_name
    const c: *Ty = Ty_parse(arena, a)
    const d: string = TC_type_base(tc, b)
    if a.startsWith("Result") return true end
    if b.eq("__fn_type__") return true end
    t.ptrs = 2
    const e: string = n.condition.lexeme
    if Ty_c(arena, c).eq("x") return true end
    const f: string = TC_resolve_text(tc, n)
    // see Ghost_function_nobody_wrote
    return false
end
fn shown(t: *Ty, arena: *Arena) -> string
    const k: string = Ty_canonical(arena, t)
    mut m: string = "E_X: the type `"
    m = m.concat(arena, k)
    return m
end
fn Ghost_a() end
fn Ghost_b() end
fn Ghost_c() end
struct Bad
    type_cache: HashMap<string, i64>
end
EOF2
    cat > "$tmp/ok.blz" <<'EOF2'
fn ok(n: i64) -> i64
    return n + 1
end
EOF2
    out=$(LINT_REPO="" scan "$tmp/bad.blz")
    for cat in C1 C2 C3 C4 C5 C6 C7 C8 C9 C10 C11 C12 C13; do
        if ! grep -qP "\t$cat\t" <<< "$out"; then
            echo "✗ lint_type_text self-test: category $cat was not counted"; echo "$out"; exit 1
        fi
    done
    # Every way to write a Ty outside src/ty.blz, one per file: each must count.
    n7=0
    for w in 't.args.push(u)' 'mut a: Vec<*Ty> = t.args' 'Vec_push<*Ty>(&t.args, u)' 't.args[ix[0]] = u' \
             'raw(t[0]) = raw(u[0])' 'const n: *Ty = Ty_alloc(arena)' 'const m: *Ty = alloc Ty{ base: "x" }' 't.base = "y"' 't.dep = 3' 't.num = 7'; do
        n7=$((n7 + 1))
        printf 'fn w%d(t: *Ty, u: *Ty, ix: Vec<i64>, arena: *Arena)\n    %s\nend\n' "$n7" "$w" > "$tmp/w$n7.blz"
        if ! grep -qP "\tC7\t" < <(LINT_REPO="" scan "$tmp/w$n7.blz"); then
            echo "✗ lint_type_text self-test: a write to a Ty was not counted as C7: $w"; exit 1
        fi
    done
    printf 'fn r(t: *Ty) -> i64\n    const u: *Ty = t.args[0]\n    return t.args.length + u.ptrs\nend\n' > "$tmp/read.blz"
    if grep -qP "\tC7\t" < <(LINT_REPO="" scan "$tmp/read.blz"); then
        echo "✗ lint_type_text self-test: reading a Ty's length and element was counted as a write"; exit 1
    fi
    # In ty.blz a node is written by the function that allocates it, and by no other; its number in Lcm_tid of lc_model.blz alone.
    c7_in() {  # <file> <function> <its body> — how many C7 the file has
        printf 'fn %s(t: *Ty, arena: *Arena)\n    mut out: *Ty = Ty.alloc(arena)\n    %s\nend\n' "$2" "$3" > "$tmp/$1"
        LINT_REPO="" scan "$tmp/$1" | awk -F'\t' '$2 == "C7" { n = $3 } END { print n + 0 }'
    }
    while IFS='|' read -r want file fn body; do
        got=$(c7_in "$file" "$fn" "$body")
        if [ "$got" != "$want" ]; then
            echo "✗ lint_type_text self-test: $body in $fn of $file counted $got under C7, not $want"; exit 1
        fi
    done <<'EOF3'
0|ty.blz|Ty_made|out.ptrs = t.ptrs
1|ty.blz|Ty_made|t.ptrs = 1
1|ty.blz|Ty_made|t.args = out.args
1|ty.blz|Ty_made|raw(t[0]) = raw(out[0])
1|ty.blz|Ty_made|out.num = 0 - 1
EOF3
    printf 'fn Lcm_tid(ty: *Ty)\n    ty.num = 3\nend\n' > "$tmp/lc_model.blz"
    if [ -n "$(LINT_REPO="" scan "$tmp/lc_model.blz")" ]; then
        echo "✗ lint_type_text self-test: the number that Lcm_tid keeps was counted"; exit 1
    fi
    printf 'fn Lcm_tid(ty: *Ty)\n    ty.ptrs = 3\nend\nfn Lcm_other(ty: *Ty)\n    ty.num = 3\nend\n' > "$tmp/lc_model.blz"
    if ! grep -qP "\tC7\t2$" < <(LINT_REPO="" scan "$tmp/lc_model.blz"); then
        echo "✗ lint_type_text self-test: a write in Lcm_tid that is not of the number, and one of the number elsewhere, were not both counted"; exit 1
    fi
    # C8 reads a name's COMPONENTS: `first_ty` is keyed by a type, `arity` is not.
    printf 'struct M\n    first_ty: HashMap<string, i64>\n    arity: HashMap<string, i64>\nend\n' > "$tmp/c8.blz"
    if ! grep -qP "\tC8\t1$" < <(LINT_REPO="" scan "$tmp/c8.blz"); then
        echo "✗ lint_type_text self-test: C8 did not count exactly the map named by a type component"; LINT_REPO="" scan "$tmp/c8.blz"; exit 1
    fi
    # The C6 exemption names the runtime's two name tables and no other file.
    printf 'fn n(x: string) -> bool\n    return x.eq("Result_void")\nend\n' > "$tmp/c6.blz"
    cp "$tmp/c6.blz" "$tmp/tc_cnames.blz"
    if ! grep -qP "\tC6\t" < <(LINT_REPO="" scan "$tmp/c6.blz"); then
        echo "✗ lint_type_text self-test: a pseudo-type literal outside the name tables was not counted"; exit 1
    fi
    if grep -qP "\tC6\t" < <(LINT_REPO="" scan "$tmp/tc_cnames.blz"); then
        echo "✗ lint_type_text self-test: the preamble name table was counted under C6"; exit 1
    fi
    # C13 counts message text built from a canonical print, directly and through
    # a binding, and not a key (no prose) built from one, nor the author's print.
    printf 'fn m1(t: *Ty, a: *Arena) -> string\n    mut m: string = "T047: is "\n    m = m.concat(a, Ty_canonical(a, t))\n    return m\nend\n' > "$tmp/c13a.blz"
    printf 'fn k1(t: *Ty, a: *Arena) -> string\n    const key: string = Ty_canonical(a, t).concat(a, "|x")\n    mut m: string = "T047: is "\n    m = m.concat(a, Ty_source(a, t))\n    return key.concat(a, m)\nend\n' > "$tmp/c13b.blz"
    if ! grep -qP "\tC13\t1$" < <(LINT_REPO="" scan "$tmp/c13a.blz"); then
        echo "✗ lint_type_text self-test: a message built from a canonical print was not counted as C13"; exit 1
    fi
    if grep -qP "\tC13\t" < <(LINT_REPO="" scan "$tmp/c13b.blz"); then
        echo "✗ lint_type_text self-test: a key, or a message printed in the author's spelling, was counted as C13"; exit 1
    fi
    if [ -n "$(LINT_REPO="" scan "$tmp/ok.blz")" ]; then
        echo "✗ lint_type_text self-test: a file with no type text was counted"; exit 1
    fi
    printf 'x.blz\tC1\t1\n' > "$tmp/one.tsv"; : > "$tmp/none.tsv"
    if report "$tmp/one.tsv" >/dev/null; then echo "✗ lint_type_text self-test: a counted place passed"; exit 1; fi
    if ! report "$tmp/none.tsv" >/dev/null; then echo "✗ lint_type_text self-test: a clean tree failed"; exit 1; fi
    echo "✅ lint_type_text self-test: all 13 categories counted, C8 reads name components, the C6 exemption is exact, C13 tells a message from a key, any place fails"
    exit 0
fi

# EVIDENCE(ast-type-text): the categories of text use that fail
cur=$(mktemp "${TMPDIR:-/tmp}/type_text.XXXXXX")
LINT_REPO="$REPO" scan "$REPO/src" > "$cur"
report "$cur"
