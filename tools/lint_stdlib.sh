#!/usr/bin/env bash
# lint_stdlib.sh — five drift guards over the stdlib's own declaration surface.
#
# Each encodes a rule the compiler cannot enforce, because every declaration is
# individually well-formed: nothing in parse, typecheck or gcc objects. S1 and S2
# catch a SECOND spelling of an operation that already has one — Golden Rule #6,
# applied to `std/`. S3 and S4 catch a declaration that says LESS than the
# function does.
#
#   S1  An accessor that only re-reads a field.  `fn <T>_<name>` taking ONLY the
#       receiver and returning exactly the type of a field of <T> named <name>.
#       `Vec_len` next to `v.len` gave one value three spellings (`v.len`,
#       `v.len()`, `Vec_len<i64>(&v)`), all emitting identical C. Non-vacuous:
#       run against b66702a~1 it names Vec_len, Vec_cap, HashMap_size and
#       Pool_cap — exactly the four 30b263a deleted. (At 30b263a~1 it names two
#       of them; `cap` had become `capacity` by then, so those accessors were
#       synonyms rather than name-shadows — a real but DIFFERENT defect this
#       check does not claim.) An accessor that COMPUTES or DELEGATES has no
#       field of its own name and is silently correct, which is why Pool_length
#       (capacity - freeTop), HashSet_length (delegates to the wrapped map) and
#       Buffer_length (reads a cursor) survive it.
#
#       Two things this check once could not see, both fixed: it read only
#       `fn`, not `pub fn` — and std/ is `pub fn` throughout (8 of ~290
#       declarations were read) — and `string` has no `struct` in std/, so its
#       fields come from the typedef in lib/preamble.h. Together they let
#       `pub fn String_length(s) -> i64 { return s.length }` sit beside the
#       field, resolving `s.length()` where `v.length()` was E_UFCS_RECV.
#       Run against origin/master's std/ it names exactly String_length.
#
#   S2  A hand-monomorphized pair.  Two declarations whose names differ only by
#       a scalar type suffix AND whose parameter/return TYPES are identical once
#       that suffix type is erased — `min_i64`/`min_f64`, which a `generic fn
#       min<T>` serves. Non-vacuous: run against b66702a~1 it names min, max,
#       abs and clamp, the four pairs that commit genericized. Signature
#       equality is what keeps it honest: `pow_i64 -> Result<i64>` and
#       `pow_f64 -> f64` share a base name but not a contract (one is partial,
#       one is total), so they are two functions, not one written twice, and
#       the check stays quiet. A LONE suffixed name is never flagged: `abs<f64>`
#       mangles to `abs_f64`, so the suffix IS the derived name a numeric
#       receiver resolves to (`x.sqrt()` -> sqrt_f64). A bodyless declaration
#       (an FFI binding) is never one half: `sqrt_f32` and `sqrt_f64` bind two
#       C functions, which no generic body can be.
#
#   S3  A missing effect row.  A top-level `fn` in std/ that declares no
#       `performs` clause, but whose body reaches one — asked of the compiler
#       (`graph query <file> effects <name>`) rather than pattern-matched, so a
#       function added tomorrow is covered by what it DOES. Non-vacuous: run
#       against the tree before this check landed it names exactly six —
#       Http_sendResponse, Ws_handshake, Ws_send, Ws_sendFrame, Ws_recv and
#       Ws_close, every one of them a socket write or read declared as though it
#       touched nothing; every other top-level std/ declaration infers `pure`.
#
#       Only a MISSING row is checked, because a row that is PRESENT is already
#       verified by the compiler: declaring one sets current_func_has_performs,
#       which turns the callee-subset check on inside that function's own body.
#       Narrowing Ws_sendFrame's row to `performs net` is rejected where it
#       calls Random.range, so the two gates divide the space with no overlap and
#       no gap between them.
#
#       Generics are covered: effect inference reads through the GenericDef
#       wrapper, so a `generic fn` answers with what its body reaches rather than
#       echoing its declared row back.
#
#   S4  A missing grant annotation.  A capability grant (`allow io path("data/*")`)
#       constrains the arguments a callee's DECLARATION marks with its kind —
#       `@path(path)`, `@host(host)` — so a std/ function that opens a path or
#       binds a host and does not say so escapes every grant. The kinds are read
#       off the compiler (`CAP_KINDS` in src/parser.blz), never listed here, and
#       the convention is the one std/ already follows: a parameter that names a
#       governed resource is named after its kind. So in a declaration with a
#       `performs` row, a `string` parameter whose name contains a kind must be
#       marked with that kind (S4a), and every kind the compiler accepts must be
#       carried by at least one declaration (S4b) — a kind nothing carries parses
#       in `allow` and constrains nothing. Non-vacuous: run against the tree
#       before the annotations landed it names File_read, File_open,
#       File_write, File_exists, File_remove, File_rename (both slots),
#       File_createExclusive, File_size, File_isDir, File_isFile, File_mtime,
#       File_stat, Dir_create, Dir_open and Net_bind, and S4b names both kinds.
#
#   S5  A failure that cannot say why.  A `pub` declaration in std/ whose
#       `performs` row names an effect that reaches something outside the
#       process that can refuse it (`fs`, `stdio`, `net`, `proc`) and whose
#       return type is not a `Result` (R70 R2, Golden Rule #3). `env`
#       is not one: the environment block is memory the process started with,
#       so nothing can refuse a read of it (R73 §4) — and an unset
#       variable is an answer, not a failure (OS_getenv, #162). Read
#       off the signature, because the v1 gate that scanned C bodies for
#       sentinel literals missed every measured defect: they return `(i64)f`,
#       not a literal 0. One exemption, a property of the declaration and
#       never a name: a private `fn` is a leaf, not the surface — its raw
#       return is turned into an Error by the one `pub` caller it has, before
#       anything else can run (File_rawKind, File_rawOpenWrite). The standard-
#       descriptor predicates (Stdin_isEOF, the three isTTYs) had a second
#       one until R70 D7 was settled by their effect: they perform
#       `stdio` and return Result<bool> (#165 D4), so the gate reaches them
#       like any other declaration.
#       Non-vacuous: run against the tree before #162's first step it names
#       File_close, Dir_close, Stdout_writeBytes, Stdout_flush, the four
#       BufWriter writes, OS_ignoreSigpipe and File_size (ten), all migrated
#       there; the count it tolerates is tools/io_result_budget.txt, a ratchet
#       that may only fall — the findings step 2 of #162 removes, each needing
#       a C leaf the bootstrap seed has to learn a checkpoint early.
#
# There is deliberately no guard for "the same name declared twice in std/". That
# is the both-empty FFI redeclaration idiom — `Random.float` in std/io.blz and
# std/math.blz, one C implementation in lib/preamble.h — which the typechecker
# already exempts by construction and test/test_dup_fn_ffi_ok.blz locks in.
# Blitz has no re-export, so a module that wants to offer an FFI name must
# declare it. A guard there would fire on correct, tested code.
#
# Usage: tools/lint_stdlib.sh [std-dir]      (default: <repo>/std)
set -uo pipefail

STD_DIR="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/std}"

if [ ! -d "$STD_DIR" ]; then
    echo "✗ no such directory: $STD_DIR" >&2
    exit 1
fi

FAIL=0

# ── S1: an accessor that only re-reads a field ────────────────────────────────
# Field table: every `struct X` / `generic struct X<...>` body in std/, as
# "X<TAB>field<TAB>type" lines. A field line is `    name: type`; body ends at `end`.
FIELDS=$(
    awk '
        /^(generic )?struct [A-Za-z_][A-Za-z0-9_]*/ {
            s = $0
            sub(/^generic /, "", s)
            sub(/^struct[ \t]+/, "", s)
            sub(/[<{ \t].*$/, "", s)
            cur = s
            next
        }
        cur != "" && /^end/ { cur = ""; next }
        cur != "" && /^[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]*:/ {
            line = $0
            sub(/\/\/.*$/, "", line)
            f = line; sub(/^[ \t]+/, "", f); sub(/[ \t]*:.*$/, "", f)
            t = line; sub(/^[^:]*:[ \t]*/, "", t); gsub(/[ \t]+/, "", t)
            if (t != "") print cur "\t" f "\t" t
        }
    ' "$STD_DIR"/*.blz | sort -u
)

# `string` is a struct too, but the language wires it in (lib/preamble.h's
# `typedef struct { ... } string;`), so no `struct string` exists in std/ for the
# table above to read — and `String_length`, which only returned `s.length`, sat
# beside the field unseen. Read its fields from the typedef, the one place that
# declares them, with the C spellings mapped to Blitz's, keyed by the NAME
# PREFIX its methods carry (`String_`), which is what the check below looks up.
PREAMBLE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib/preamble.h"
if [ -f "$PREAMBLE" ]; then
    STRING_FIELDS=$(
        awk '
            /^typedef struct \{/ { buf = ""; inb = 1; next }
            inb && /^\} [A-Za-z_]+;/ {
                if ($2 == "string;") printf "%s", buf
                inb = 0; next
            }
            inb {
                line = $0
                sub(/\/\/.*$/, "", line)
                if (line !~ /;[ \t]*$/) next
                sub(/;[ \t]*$/, "", line)
                gsub(/^[ \t]+/, "", line)
                n = split(line, w, /[ \t]+/)
                f = w[n]
                t = substr(line, 1, length(line) - length(f))
                gsub(/[ \t]+/, "", t)
                star = (t ~ /\*$/) ? "*" : ""
                sub(/\*$/, "", t)
                if (t == "int64_t") t = "i64"
                else if (t == "unsignedchar") t = "u8"
                buf = buf sprintf("String\t%s\t%s%s\n", f, star, t)
            }
        ' "$PREAMBLE"
    )
    FIELDS=$(printf '%s\n%s\n' "$FIELDS" "$STRING_FIELDS" | sort -u)
fi

# "name<TAB>arity<TAB>return-type" per declaration. Naming a field is not on its
# own evidence of anything: HashMap_keys(m, arena) FILTERS live slots and hands
# back a Vec<K> while the field `keys` is the raw backing array, and
# JSONParser_error(p, msg) records an error rather than reading one. What makes
# an accessor a second spelling of its field is that it takes ONLY the receiver
# and hands back exactly the field's type — which is Vec_len against `len: i64`,
# and nothing else in std/.
FNSIGS=$(
    grep -h '^\(pub \)\?\(generic \)\?fn [A-Za-z_]' "$STD_DIR"/*.blz \
        | sed 's/^pub //; s/^generic //; s/^fn[ \t]*//' \
        | awk '
            {
                line = $0
                name = line; sub(/[(<].*$/, "", name)

                params = line
                sub(/^[^(]*\(/, "", params)
                sub(/\).*$/, "", params)
                gsub(/[ \t]/, "", params)
                # A type argument list carries commas of its own, so
                # `(m: *HashMap<K, V>)` counted as two parameters and the
                # accessor check skipped every two-type-argument receiver
                # without saying so. Collapse `<...>` innermost-first before
                # splitting; the loop handles nesting (`Vec<Pair<A,B>>`).
                while (match(params, /<[^<>]*>/)) {
                    params = substr(params, 1, RSTART - 1) substr(params, RSTART + RLENGTH)
                }
                arity = (params == "") ? 0 : split(params, _p, ",")

                ret = ""
                if (line ~ /->/) {
                    ret = line
                    sub(/^.*->[ \t]*/, "", ret)
                    sub(/[ \t]+(performs|allocs)\b.*$/, "", ret)
                    gsub(/[ \t]+/, "", ret)
                }
                print name "\t" arity "\t" ret
            }
        ' | sort -u
)

S1_HITS=$(
    while IFS=$'\t' read -r fn arity ret; do
        [ "$arity" = "1" ] || continue
        case "$fn" in *_*) ;; *) continue ;; esac
        t="${fn%%_*}"
        rest="${fn#*_}"
        if grep -qx "$t	$rest	$ret" <<< "$FIELDS"; then
            echo "  $fn  — struct $t already exposes \`$rest: $ret\`"
        fi
    done <<< "$FNSIGS"
)

if [ -n "$S1_HITS" ]; then
    echo "✗ S1: an accessor that only re-reads a field is a second spelling of it."
    echo "$S1_HITS"
    echo "  fix: delete the accessor and read the field. Keep it only if it COMPUTES"
    echo "       or DELEGATES — then it has no field of its own name and this is quiet."
    FAIL=1
fi

# ── S2: a hand-monomorphized pair ─────────────────────────────────────────────
# One "base<TAB>suffix<TAB>type-only-signature" row per suffixed declaration
# that HAS a body. A bodyless declaration is an FFI binding of a C function of
# its own (`sqrt_f64` is libm's `sqrt`, `sqrt_f32` its `sqrtf`): no one generic
# body can serve two of them, and a generic FFI declaration would accept every
# T, emitting a C symbol that exists for none but the bound ones. So the pair
# is two functions, as `pow_i64`/`pow_f64` are, and S2 does not ask.
SIGS=$(
    awk '
        pending != "" { if ($0 !~ /^end[ \t]*$/) print pending; pending = "" }
        /^(pub )?(generic )?fn [A-Za-z_]/ { pending = $0 }
        END { if (pending != "") print pending }
    ' "$STD_DIR"/*.blz \
        | sed 's/^pub //; s/^generic //; s/^fn[ \t]*//' \
        | awk '
            {
                line = $0
                name = line
                sub(/[(<].*$/, "", name)
                if (name !~ /_(i8|i16|i32|i64|u8|u16|u32|u64|f32|f64|bool)$/) next
                n = split(name, parts, "_")
                suf = parts[n]
                base = substr(name, 1, length(name) - length(suf) - 1)

                # Signature with parameter NAMES dropped, so `exp` vs `e` cannot
                # make two otherwise-identical declarations look different.
                sig = line
                sub(/^[^(]*\(/, "(", sig)
                gsub(/[A-Za-z_][A-Za-z0-9_]*[ \t]*:[ \t]*/, "", sig)
                gsub(/[ \t]+/, "", sig)
                # Erase the suffix type itself, so i64 and f64 halves converge.
                gsub(suf, "@", sig)
                print base "\t" suf "\t" sig
            }
        ' | sort -u
)

S2_HITS=$(
    printf '%s\n' "$SIGS" | awk -F'\t' '
        NF == 3 { seen[$1 "\t" $3] = seen[$1 "\t" $3] " " $2; n[$1 "\t" $3]++ }
        END {
            for (k in n) if (n[k] > 1) {
                split(k, p, "\t")
                printf "  %s%s  — one signature %s, written once per type\n", p[1], seen[k], p[2]
            }
        }
    ' | sort
)

if [ -n "$S2_HITS" ]; then
    echo "✗ S2: a hand-monomorphized pair is one function written twice."
    echo "$S2_HITS"
    echo "  fix: one \`generic fn <base><T>\`. Every instantiation mangles to the same"
    echo "       suffixed C symbol, so existing call sites and \`x.<base>()\` keep working."
    FAIL=1
fi

# ── S3: a missing effect row ──────────────────────────────────────────────────
# The effect set is READ OFF THE COMPILER, not off the source text: an effect
# arrives through a call chain, so no pattern over a declaration line can see it.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO_ROOT"
BLITZC="$REPO_ROOT/build/blitzc"
[ -f "$REPO_ROOT/build/blitzc.exe" ] && BLITZC="$REPO_ROOT/build/blitzc.exe"
# Compare directory IDENTITY, not spelling: `tools/lint_stdlib.sh std` and the
# absolute path `blz check` passes are the same directory.
STD_CANON="$(cd "$STD_DIR" && pwd)"
S3_RAN=false

if [ "$STD_CANON" != "$REPO_ROOT/std" ]; then
    # Say so rather than pass quietly: a skip nobody sees reads as a clean run.
    . "$REPO_ROOT/tools/unchecked.sh"
    blz_part_not_here "S3, the effect rows of $STD_DIR" "$REPO_ROOT/std, which the compiler reads"
elif [ ! -x "$BLITZC" ]; then
    echo "✗ S3 needs a built compiler at $BLITZC — run \`blz rebuild\` first."
    FAIL=1
else
    S3_RAN=true
    S3_RAW=$(
        cd "$REPO_ROOT" || exit 1
        grep -nE '^(pub )?(generic )?fn [A-Za-z_][A-Za-z0-9_]*[(<]' std/*.blz | while IFS= read -r hit; do
            file="${hit%%:*}"; rest="${hit#*:}"
            line="${rest%%:*}"; decl="${rest#*:}"
            # A declared row is the compiler's job (see the header): it enables
            # the callee-subset check inside this function's own body.
            case "$decl" in *performs*) continue ;; esac
            # `<` ends the name for a generic, `(` for a plain fn.
            name=$(printf '%s\n' "$decl" | sed -E 's/^(pub )?(generic )?fn ([A-Za-z_][A-Za-z0-9_]*)[(<].*/\3/')
            eff=$("$BLITZC" graph query "$file" effects "$name" 2>/dev/null | tail -1 \
                  | sed -nE 's/.*"effects":"([^"]*)".*/\1/p')
            case "$eff" in
                pure)            ;;
                unknown | "")    printf '?\t%s:%s\t%s\n' "$file" "$line" "$name" ;;
                *[!a-z,]*)       printf '?\t%s:%s\t%s\n' "$file" "$line" "$name" ;;
                *)               printf '!\t%s:%s\t%s\t%s\n' "$file" "$line" "$name" "$eff" ;;
            esac
        done
    )

    S3_HITS=$(printf '%s\n' "$S3_RAW" | awk -F'\t' '$1=="!" {printf "  %s  %s  — no `performs` row, but its body reaches [%s]\n", $2, $3, $4}')
    S3_UNQ=$(printf '%s\n' "$S3_RAW" | awk -F'\t' '$1=="?" {printf "  %s  %s\n", $2, $3}')

    if [ -n "$S3_HITS" ]; then
        echo "✗ S3: a declaration that says less than the function does."
        echo "$S3_HITS"
        echo "  fix: add the row — \`-> Result<T> performs <effects>\`. It is not"
        echo "       cosmetic: a declared row turns the callee-subset check ON inside"
        echo "       this body, so the compiler then verifies it against every call."
        FAIL=1
    fi
    if [ -n "$S3_UNQ" ]; then
        # An unanswerable query is a hole in the check, not a pass.
        echo "✗ S3: the compiler could not report effects for these declarations."
        echo "$S3_UNQ"
        echo "  fix: make the file parse and typecheck, then re-run."
        FAIL=1
    fi
fi

# ── S4: a missing grant annotation ────────────────────────────────────────────
# EVIDENCE(readme-write-names-path): a std function that opens a path carries the mark a grant is checked on
S4_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CAP_KINDS=$(sed -nE 's/^const CAP_KINDS: string = "([^"]*)".*/\1/p' "$S4_ROOT/src/parser.blz")
if [ -z "$CAP_KINDS" ]; then
    echo "✗ S4: could not read CAP_KINDS from $S4_ROOT/src/parser.blz — the grant kinds"
    echo "  are read off the compiler, so a missing list is a broken check, not a pass."
    FAIL=1
else
    S4_RAW=$(
        awk -v kinds="$CAP_KINDS" '
            BEGIN { nk = split(kinds, K, ",") }
            FNR == 1 { grants = "" }
            /^@[a-z]+\(/ {
                # A grant annotation sits directly above its declaration; each
                # names parameters as `@<kind>(a, b)`. Record "kind:param;".
                g = $0
                kind = g; sub(/^@/, "", kind); sub(/\(.*$/, "", kind)
                args = g; sub(/^@[a-z]+\(/, "", args); sub(/\).*$/, "", args)
                n = split(args, A, ",")
                for (i = 1; i <= n; i++) { a = A[i]; gsub(/[ \t]/, "", a); grants = grants kind ":" a ";" }
                next
            }
            /^(pub )?(generic )?fn [A-Za-z_]/ {
                decl = $0
                name = decl; sub(/^(pub )?(generic )?fn[ \t]+/, "", name); sub(/[(<].*$/, "", name)
                params = decl; sub(/^[^(]*\(/, "", params); sub(/\).*$/, "", params)
                n = split(params, P, ",")
                for (i = 1; i <= n; i++) {
                    pr = P[i]; gsub(/^[ \t]+|[ \t]+$/, "", pr)
                    pn = pr; sub(/[ \t]*:.*$/, "", pn)
                    pt = pr; sub(/^[^:]*:[ \t]*/, "", pt)
                    for (k = 1; k <= nk; k++) {
                        if (index(grants, K[k] ":" pn ";") > 0) print "used\t" K[k]
                        if (decl ~ /performs/ && pt == "string" && index(pn, K[k]) > 0 && index(grants, K[k] ":" pn ";") == 0)
                            printf "miss\t%s:%d\t%s\t%s\t%s\n", FILENAME, FNR, name, pn, K[k]
                    }
                }
                grants = ""
                next
            }
            # Any other line between an annotation and its declaration ends it.
            !/^[ \t]*$/ { grants = "" }
        ' "$STD_DIR"/*.blz
    )
    S4_HITS=$(printf '%s\n' "$S4_RAW" | awk -F'\t' '$1=="miss" {printf "  %s  %s  — parameter `%s` names a %s, and no `@%s(%s)` marks it\n", $2, $3, $4, $5, $5, $4}')
    if [ -n "$S4_HITS" ]; then
        echo "✗ S4a: a declaration that takes a governed resource and does not say so."
        echo "$S4_HITS"
        echo "  fix: put \`@<kind>(<param>)\` on the line above the \`fn\`. Without it an"
        echo "       \`allow ... <kind>(\"...\")\` grant never sees the argument."
        FAIL=1
    fi
    IFS=',' read -r -a S4_KINDS <<< "$CAP_KINDS"
    for kind in "${S4_KINDS[@]}"; do
        if ! grep -qx "used	$kind" <<< "$S4_RAW"; then
            echo "✗ S4b: the grant kind \`$kind\` is accepted by \`allow\`, and no std/ declaration"
            echo "  carries \`@$kind(...)\` — so a \`$kind(\"...\")\` grant constrains nothing."
            FAIL=1
        fi
    done
fi


# ── S5: a failure that cannot say why ─────────────────────────────────────────
# The effect row is read off the declaration line (a declared row is what the
# compiler verifies the body against, S3), and the return type after `->`.
S5_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S5_BUDGET_FILE="$S5_ROOT/tools/io_result_budget.txt"
S5_HITS=$(
    grep -nE '^pub fn [A-Za-z_][A-Za-z0-9_]*[(<]' "$STD_DIR"/*.blz | awk -F: '
        {
            file = $1; line = $2
            decl = $0; sub(/^[^:]*:[^:]*:/, "", decl)
            if (decl !~ /performs/) next
            row = decl; sub(/^.*performs[ \t]+/, "", row); gsub(/[ \t]/, "", row)
            n = split(row, E, ","); os = 0
            for (i = 1; i <= n; i++) if (E[i] == "fs" || E[i] == "stdio" || E[i] == "net" || E[i] == "proc") os = 1
            if (!os) next
            ret = ""
            if (decl ~ /->/) { ret = decl; sub(/^.*->[ \t]*/, "", ret); sub(/[ \t]+performs.*$/, "", ret); gsub(/[ \t]/, "", ret) }
            if (ret ~ /^Result</) next
            name = decl; sub(/^pub fn[ \t]+/, "", name); sub(/[(<].*$/, "", name)
            printf "  %s:%s  %s  -> %s performs %s\n", file, line, name, (ret == "" ? "(nothing)" : ret), row
        }
    '
)
S5_COUNT=$(printf '%s' "$S5_HITS" | grep -c . || true)
if [ ! -f "$S5_BUDGET_FILE" ]; then
    echo "✗ S5: tools/io_result_budget.txt is missing — the count it tolerates is read from there, never from here."
    FAIL=1
elif ! S5_BUDGET=$(python3 "$S5_ROOT/tools/hooks/ratchet_values.py" --budget "$S5_BUDGET_FILE" --int); then
    # Read by the one function every budget gate and the ratchet hook read a
    # budget through, so the line S5 reads is the line a raise is compared on;
    # a budget that is no integer fails here, before a comparison could.
    echo "✗ S5: tools/io_result_budget.txt holds no integer budget."
    FAIL=1
else
    # The budget is a ratchet at 0 since #165 D4 gave OS_getenv `env`, which
    # S5 does not read (tools/io_result_budget.txt).
    if [ "$S5_COUNT" -gt "$S5_BUDGET" ]; then
        echo "✗ S5: a std/ function that touches the operating system and cannot say why it failed."
        echo "$S5_HITS"
        echo "  $S5_COUNT such declarations; tools/io_result_budget.txt tolerates $S5_BUDGET (R70 R2)."
        echo "  fix: return a Result whose Error carries strerror(errno) and the path — a Blitz"
        echo "       function over a private C leaf (File_exists in std/io.blz is the shape), or a"
        echo "       literal Error from an FFI builtin where no arena is at hand."
        FAIL=1
    elif [ "$S5_COUNT" -lt "$S5_BUDGET" ]; then
        echo "✗ S5: tools/io_result_budget.txt tolerates $S5_BUDGET findings and std/ has $S5_COUNT — lower it to $S5_COUNT (a ratchet only falls)."
        FAIL=1
    elif [ "$S5_COUNT" -gt 0 ]; then
        echo "• S5: $S5_COUNT std/ declaration(s) still touch the operating system without a Result (the budget, tools/io_result_budget.txt):"
        echo "$S5_HITS"
    fi
fi

if [ "$FAIL" -eq 0 ]; then
    # The success line claims only what actually ran.
    if $S3_RAN; then
        echo "✅ stdlib surface: no field-shadowing accessor, no hand-monomorphized pair,"
        echo "   no function whose effects or governed parameters outrun its declaration,"
        echo "   no OS-touching function beyond the Result budget."
    else
        echo "✅ stdlib name surface: no field-shadowing accessor, no hand-monomorphized"
        echo "   pair. S3 (effect rows) did not run — see above."
    fi
fi
exit "$FAIL"
