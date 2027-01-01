#!/usr/bin/env bash
# A check a std/ Blitz body makes on a value its caller handed it names the
# CALLER's line, as a runtime C function's does (src/codegen_contract.blz,
# SITE_LINE; lib/preamble.h, __BLZ_HERE). A std/ body takes the site as the
# hidden `__blitz_site`, through a call-site macro every call expands, and its
# own string checks and runtime calls name it.
#
# The behavioural half: a string whose arena an `unkept` destroy freed, handed
# to std/ bodies of each shape — ones that read it, ones that hand it to other
# std/ bodies, a generic instance (a HashMap keyed by strings) — in the build
# `blz run` makes and in a release build. Each must stop (status 1) naming the author's call in the
# REPORT, not only in the chain beneath it.
#
# A helper the compiler generates — a derived Equal, Hash, Show or Clone, the
# deep clone a Channel send makes — is code the author did not write too, and
# takes its caller's site the same way (CodeGen_gen_head): its rows run beside
# the std/ ones.
#
# The structural half: the compiler's own source reaches nearly every std/
# body. Its C, preprocessed, must hold no `__BLZ_HERE` expanded at a std/ line
# (`"std/x.blz" ":" "<n>"`): a runtime call a std/ body makes names the site
# its caller handed it. The base this was written on held 14 such sites, and
# failed every row in both builds.
# Over its C and a probe's that derives every helper, two more rules: a
# function that takes its caller's site (a call-site macro follows its
# prototype) expands __BLZ_HERE at no `<generated>` line either; and its name
# is never used but as a call or its own head — a function pointer to one
# would be called without the site.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
BLITZC="${1:-$REPO/build/blitzc}"
BLITZC="$(cd "$(dirname "$BLITZC")" && pwd)/$(basename "$BLITZC")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_std_site.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
# (A program can't write `unkept`, E_UNKEPT. The compiler's own source still does, so what the runtime does for it is asked.)
export BLITZ_ABLATE=quiet,E_UNKEPT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -8 <<< "$2"; FAILS=$((FAILS + 1)); }

# <name> | import | performs | statements (`;` between). `STALE` is the stale
# string; the read is the last statement. A derived Equal reads the bytes only
# of two strings of one length.
ROWS='concat|||println(STALE.concat(ambient, "!"))
trim|||println(STALE.trim(ambient))
split|||println(STALE.split(ambient, "3").length)
replace|||println(STALE.replace(ambient, "1", "9"))
contains|||println(STALE.contains("3"))
startsWith|||println(STALE.startsWith("1"))
join|||mut v: Vec<string> = Vec.new(ambient, 4);v.push(STALE);println(String.join(ambient, v, ","))
map_key|||mut m: HashMap<string, i64> = HashMap.new(ambient, 8);m.insert("k", 1)?;println(m.get(STALE) ?? 0)
derived_equal|||const k1 = K { name: STALE, n: 1 };const k2 = K { name: "54321", n: 1 };println(K_equal(&k1, &k2))
derived_hash|||const k = K { name: STALE, n: 1 };println(K_hash(&k))
derived_show|||const k = K { name: STALE, n: 1 };println(f"{k}")
derived_clone|||const k = K { name: STALE, n: 1 };println(k.clone(ambient).n)
channel_clone|std/concurrency.blz|sync|mut ca = Arena.new(65536);defer ca.destroy();const ch: Channel<U> = Channel.new(&ca, 4);ch.send(U.S(STALE))?'

n=0
while IFS='|' read -r key imp perf stmts; do
    n=$((n + 1))
    prog="ss_$n.blz"
    {
        [ -z "$imp" ] || printf 'import "%s"\n\n' "$imp"
        cat <<'B'
@derive(Equal, Hash, Show, Clone)
struct K
    name: string
    n: i64
end

union U
    S(string)
    N(i64)
end

struct SHold
    s: string
end

fn sets(h: *SHold, s: string)
    h.s = s
end

fn keep(h: *SHold, a: *Arena)
    const s = String.fromInt(a, 12345)
    sets(h, s)
end

fn fill(h: *SHold)
    mut sc = Arena.new(4096)
    defer unkept(sc.destroy())
    keep(h, &sc)
end

B
        if [ -n "$perf" ]; then printf 'fn main() performs %s\n' "$perf"; else printf 'fn main()\n'; fi
        printf '    mut h = SHold { s: "" }\n    fill(&h)\n'
        tr ';' '\n' <<< "$stmts" | sed 's/^/    /; s/\bSTALE\b/h.s/g'
        printf 'end\n'
    } > "$TMP/$prog"
    # The read is the row's last statement, the line before `end`.
    line=$(( $(wc -l < "$TMP/$prog") - 1 ))
    for build in "" --release; do
        (cd "$TMP" && "$REPO/blitz.sh" run "$prog" $build > "$TMP/$prog.out" 2> "$TMP/$prog.err"); rc=$?
        report=$(grep -m1 -E '^(stale|bounds|overflow|precondition|arena):' "$TMP/$prog.err")
        { [ "$rc" = 1 ] && grep -qF "$prog:$line" <<< "$report"; } \
            || fail "$key ${build:-(checked build)}: a stale string handed to a std/ body stops without its report naming $prog:$line (exit $rc)" "$(cat "$TMP/$prog.err" "$TMP/$prog.out")"
        grep -qE 'read at std/' <<< "$report" && fail "$key ${build:-(checked build)}: the report names std's line" "$report"
    done
done <<< "$ROWS"

# The structural half, over the compiler's own C.
. "$REPO/tools/self_emit.sh"
blz_self_emit "$BLITZC" "$TMP/self.c" > "$TMP/self.log" 2>&1 || fail "self-compile failed" "$(tail -5 "$TMP/self.log")"
if [ -f "$TMP/self.c" ]; then
    . "$REPO/tools/cflags.sh"
    # shellcheck disable=SC2086
    gcc $BLZ_CSEM -E -P -I "$REPO/lib" "$TMP/self.c" -o "$TMP/self.i" 2> "$TMP/cpp.err" || fail "preprocessing the self-compile failed" "$(tail -5 "$TMP/cpp.err")"
    sites=$(grep -oE '"std/[A-Za-z0-9_/]+\.blz" ":" "[0-9]+"' "$TMP/self.i" | sort | uniq -c | sort -rn)
    # EVIDENCE(errors-site-std): std/ bodies and generated helpers name the caller's line
    [ -z "$sites" ] || fail "a runtime call in a std/ body names std's line ($(wc -l <<< "$sites") sites)" "$sites"
    # Non-vacuity: the same expansion at the program's own lines is there.
    grep -qE '"src/[A-Za-z0-9_/]+\.blz" ":" "[0-9]+"' "$TMP/self.i" || fail "no __BLZ_HERE expansion at a src/ line either: the scan no longer sees one"
fi

# A probe that derives every helper and sends through a Channel.
cat > "$TMP/probe.blz" <<'B'
import "std/concurrency.blz"

@derive(Equal, Hash, Show, Clone)
struct K
    name: string
    n: i64
end

union U
    S(string)
    N(i64)
end

fn main() performs sync
    const a = K { name: "x", n: 1 }
    const b = K { name: "y", n: 2 }
    println(K_equal(&a, &b))
    println(K_hash(&a))
    println(f"{a}")
    println(a.clone(ambient).n)
    mut m: HashMap<K, i64> = HashMap.new(ambient, 8)
    m.insert(a, 1)?
    println(m.get(b) ?? 0)
    mut ca = Arena.new(65536)
    defer ca.destroy()
    const ch: Channel<U> = Channel.new(&ca, 4)
    ch.send(U.S("hi"))?
end
B
(cd "$TMP" && BLITZ_HOME="$REPO" "$BLITZC" run probe.blz "$TMP/probe.c" > "$TMP/probe.log" 2>&1) || fail "the probe does not compile" "$(tail -5 "$TMP/probe.log")"
if [ -f "$TMP/probe.c" ]; then
    # shellcheck disable=SC2086
    gcc $BLZ_CSEM -E -P -I "$REPO/lib" "$TMP/probe.c" -o "$TMP/probe.i" 2> "$TMP/cpp2.err" || fail "preprocessing the probe failed" "$(tail -5 "$TMP/cpp2.err")"
fi
for unit in self probe; do
    [ -f "$TMP/$unit.i" ] || continue
    out=$(python3 - "$TMP/$unit.c" "$TMP/$unit.i" <<'PY'
import re, sys
c = open(sys.argv[1], encoding="utf-8", errors="replace").read()
i = open(sys.argv[2], encoding="utf-8", errors="replace").read()
# Every function that takes its caller's site: a call-site macro follows its
# prototype (src/codegen_contract.blz, CodeGen_emit_site_macro / CodeGen_emit_gen_proto).
names = set(re.findall(r"^#define ([A-Za-z_]\w*)\((?:\.\.\.)?\) \1\((?:__VA_ARGS__, )?__BLZ_HERE\)$", c, re.M))
gen = sum(1 for n in names if re.search(r"_(equal|hash|toString|clone)$|__clone_m$|__deep_clone$", n))
bad = []
for m in re.finditer(r"\(([A-Za-z_]\w*)\)\([^;{)]*\)\s*\{", i):
    if m.group(1) not in names:
        continue
    s, d, k = m.end(), 1, m.end()
    while d and k < len(i):
        d += {"{": 1, "}": -1}.get(i[k], 0)
        k += 1
    for site in re.findall(r'"(?:<generated>|std/[\w/]+\.blz)" ":" "\d+"', i[s:k]):
        bad.append("%s names %s" % (m.group(1), site))
# One pass over the identifiers: a name that takes its caller's site is used
# only as a call (`name(`) or as its own parenthesized head (`(name)(`); a
# member (`.name`, `->name`) is another name.
seen = set()
# String and character literals blanked: a name inside one is text, not a use.
i = re.sub(r'"(?:[^"\\\n]|\\.)*"|\'(?:[^\'\\\n]|\\.)*\'', lambda q: " " * len(q.group(0)), i)
for u in re.finditer(r"[A-Za-z_]\w*", i):
    w = u.group(0)
    if w not in names or w in seen:
        continue
    a, e = u.start(), u.end()
    if a > 0 and (i[a - 1] == "." or i[a - 1] == ">"):
        continue
    k = e
    while k < len(i) and i[k] in " \t\n":
        k += 1
    if k < len(i) and i[k] == "(":
        continue
    if a > 0 and i[a - 1] == "(" and i[e:e + 2] == ")(":
        continue
    seen.add(w)
    bad.append("%s used as a value, not called: %s" % (w, i[max(0, a - 30):e + 30].replace("\n", " ")))
print("%d %d" % (len(names), gen))
for b in sorted(set(bad))[:20]:
    print(b)
PY
)
    read -r nnames ngen <<< "$(head -1 <<< "$out")"
    [ "${nnames:-0}" -ge 10 ] || fail "$unit: found only ${nnames:-0} functions that take their caller's site — the scan no longer sees them"
    [ "$unit" != probe ] || [ "${ngen:-0}" -ge 5 ] || fail "probe: found only ${ngen:-0} generated helpers that take their caller's site, want the five it derives"
    rest=$(tail -n +2 <<< "$out")
    [ -z "$rest" ] || fail "$unit: a function that takes its caller's site names its own line or is used as a value" "$rest"
done

if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed over $n rows"; exit 1; fi
echo "OK: a check in a std/ body or a generated helper names its caller's line ($n rows, both builds; no own-line site and no value use, in the compiler's C and a probe's)"
