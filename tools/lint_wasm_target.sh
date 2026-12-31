#!/usr/bin/env bash
#
# WHAT THE wasm32-wasip1 RUNTIME LEAVES OUT IS EXACTLY WHAT THE TARGET'S
# MISSING EFFECTS REACH — and a program built for it runs.
#
# WHY. `blz run --target=wasm32-wasip1` rests on two facts kept in two places.
# The compiler holds the effects the target lacks (Target_lacks, in
# src/effect_kinds.blz) and rejects a program whose entry point reaches one
# (E_TARGET_EFFECT). The runtime, lib/preamble.h, leaves out under __wasi__ the
# C functions WASI cannot build (the BLZ_HAS_* capabilities). If the two drift,
# the failure is one of two silent ones:
#   - the runtime leaves out a function whose effect the target HAS: the
#     compiler accepts a call to it, and the program fails in clang, against C
#     the author never wrote. That is the shape Golden Rule #8 bans.
#   - the table lacks an effect the runtime does build: correct programs are
#     rejected for nothing.
# Neither shows up in a native build, which is all the rest of `blz check` runs.
#
# WHAT. Every name the compiler gives an effect row to (std/ leaves and the
# runtime operations a construct lowers to, read off BLITZ_TRACE_EFFECT_EDGES)
# is probed in C: does `&name` compile against the runtime natively, and under
# the WASI sysroot? A name defined natively and not under WASI is LEFT OUT.
#   (1) every left-out name's row contains an effect the target lacks;
#   (2) every effect the target lacks is the row of at least one left-out name;
#   (3) the lacked effects are what the compiler says they are: a program that
#       performs each effect is built for the target, and the E_TARGET_EFFECT
#       diagnostics are read back;
#   (4) a program built for the target runs under wasmtime with its expected
#       output.
#
# NON-VACUITY. (5) The same comparison with an empty lack set must report the
# left-out names under (1). A probe that silently found nothing — a sysroot that
# defines everything, a trace that printed no rows — fails there.
#
# TOOLCHAIN. Found by tools/wasi_toolchain.sh, as the build finds it. Missing,
# the gate fails under CI (which installs it), and anywhere else ends with the
# status of a check that did not look (tools/unchecked.sh).

set -u
SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export BLITZ_HOME="$SCRIPT_DIR"
. "$SCRIPT_DIR/tools/cflags.sh"
. "$SCRIPT_DIR/tools/wasi_toolchain.sh"
. "$SCRIPT_DIR/tools/unchecked.sh"
TARGET="wasm32-wasip1"
BLITZC="$SCRIPT_DIR/build/blitzc"
red()    { echo -e "\033[31m$*\033[0m"; }
green()  { echo -e "\033[32m$*\033[0m"; }

blz_wasi_toolchain 1
if [ -n "$WASI_MISSING" ]; then
    blz_unchecked "the $TARGET target" "$WASI_MISSING"
fi
[ -x "$BLITZC" ] || { red "✗ build/blitzc is missing — run ./blitz.sh rebuild"; exit 1; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
FAIL=0

# ── Every name with an effect row, from the compiler. ───────────────────────
# A program importing every std/ module puts every std/ leaf in the registry.
# Importing a module it names nothing from is E_UNUSED_IMPORT, so the compile
# fails — after the trace, which runs when the effects are inferred.
{
    for f in "$SCRIPT_DIR"/std/*.blz; do
        rel="std/$(basename "$f")"
        case "$rel" in std/error.blz|std/io.blz|std/string.blz|std/vec.blz|std/hashmap.blz|std/test.blz) continue ;; esac
        echo "import \"$rel\""
    done
    printf '\nfn main()\n    println(0)\nend\n'
} > "$T/all.blz"
( cd "$SCRIPT_DIR" && BLITZ_HOME="$SCRIPT_DIR" BLITZ_TRACE_EFFECT_EDGES=1 "$BLITZC" "$T/all.blz" "$T/all.c" > /dev/null 2> "$T/trace.txt" )
awk '$1=="EFFECTS" { name=$2; $1=""; $2=""; gsub(/[ \t]/, ""); print name "\t" $0 }' "$T/trace.txt" | sort -u > "$T/rows.tsv"
NROWS=$(wc -l < "$T/rows.tsv")
if [ "$NROWS" -lt 10 ]; then
    red "✗ the effect-edge trace gave $NROWS rows; the probe of every std/ module is not reaching the registry"
    head -5 "$T/trace.txt"
    exit 1
fi

# ── Which of them the runtime defines, natively and under WASI. ─────────────
{
    echo '#include <preamble.h>'
    cut -f1 "$T/rows.tsv" | awk '{ printf "void* __blz_probe_%d = (void*)&%s;\n", NR, $1 }'
} > "$T/probe.c"
undeclared() {   # the names a compiler's diagnostics call undeclared
    # clang: use of undeclared identifier 'X'    gcc (LC_ALL=C): 'X' undeclared
    grep -oE "undeclared identifier '[A-Za-z_][A-Za-z0-9_]*'|'[A-Za-z_][A-Za-z0-9_]*' undeclared" "$1" \
        | grep -oE "'[A-Za-z_][A-Za-z0-9_]*'" | tr -d "'" | sort -u
}
LC_ALL=C gcc $BLZ_CSEM -I "$SCRIPT_DIR/lib" -fsyntax-only -fmax-errors=0 "$T/probe.c" 2> "$T/native.err"
LC_ALL=C "$WASI_CLANG" --target="$TARGET" --sysroot="$WASI_SYSROOT_DIR" $BLZ_CSEM -I "$SCRIPT_DIR/lib" \
    -fsyntax-only -ferror-limit=0 "$T/probe.c" 2> "$T/wasi.err"
undeclared "$T/native.err" > "$T/native_missing.txt"
undeclared "$T/wasi.err" > "$T/wasi_missing.txt"
# Left out: defined natively, undeclared under WASI.
comm -23 "$T/wasi_missing.txt" "$T/native_missing.txt" > "$T/left_out.txt"
NATIVE_DEFINED=$(( NROWS - $(wc -l < "$T/native_missing.txt") ))

# ── (3) The effects the target lacks, as the compiler reports them. ─────────
EFFECTS=$(cut -f2 "$T/rows.tsv" | tr ',' '\n' | grep -v '^$' | sort -u)
{
    for e in $EFFECTS; do printf 'fn probe_%s() performs %s\n    println(0)\nend\n\n' "$e" "$e"; done
    echo 'fn main()'
    for e in $EFFECTS; do echo "    probe_$e()"; done
    echo 'end'
} > "$T/lacks.blz"
( cd "$SCRIPT_DIR" && BLITZ_HOME="$SCRIPT_DIR" "$BLITZC" "$T/lacks.blz" "$T/lacks_native.c" > /dev/null 2> "$T/lacks_native.err" ) \
    || { red "✗ (3) the effect probe does not compile natively:"; head -5 "$T/lacks_native.err"; FAIL=1; }
( cd "$SCRIPT_DIR" && BLITZ_HOME="$SCRIPT_DIR" "$BLITZC" "$T/lacks.blz" "$T/lacks_wasi.c" "--target=$TARGET" > /dev/null 2> "$T/lacks.err" )
LACKS=$(grep -oE "E_TARGET_EFFECT: main performs '[a-z]+'" "$T/lacks.err" | grep -oE "'[a-z]+'" | tr -d "'" | sort -u)
if [ -z "$LACKS" ]; then
    red "✗ (3) the compiler reports no effect the $TARGET target lacks — the target table is empty or E_TARGET_EFFECT never fires"
    FAIL=1
fi

# (1) and (2), against a given lack set; prints what fails, returns the count.
judge() {   # judge <lacks...>
    local bad=0 name row hit e
    while read -r name; do
        row=$(awk -F'\t' -v n="$name" '$1==n {print $2}' "$T/rows.tsv")
        hit=0
        for e in "$@"; do case ",$row," in *",$e,"*) hit=1 ;; esac; done
        if [ "$hit" -eq 0 ]; then
            echo "    (1) $name — performs '$row', none of which $TARGET lacks, yet the WASI runtime leaves it out"
            bad=$((bad + 1))
        fi
    done < "$T/left_out.txt"
    for e in "$@"; do
        if ! awk -F'\t' -v e="$e" 'NR==FNR { out[$1]=1; next } ($1 in out) && index("," $2 ",", "," e ",") { found=1 } END { exit !found }' \
                "$T/left_out.txt" "$T/rows.tsv"; then
            echo "    (2) '$e' — $TARGET is said to lack it, but the WASI runtime builds every function that performs it"
            bad=$((bad + 1))
        fi
    done
    return $bad
}
OUT=$(judge $LACKS)
if [ -n "$OUT" ]; then
    red "✗ the $TARGET runtime and the effects the target lacks disagree (src/effect_kinds.blz, BLZ_HAS_* in lib/preamble.h):"
    echo "$OUT"
    FAIL=1
fi

# ── (5) Non-vacuity: with nothing lacked, every left-out name is reported. ──
NLEFT=$(wc -l < "$T/left_out.txt")
CONTROL=$(judge | grep -c '^    (1)' || true)
if [ "$NLEFT" -eq 0 ] || [ "$CONTROL" -ne "$NLEFT" ]; then
    red "✗ (5) control: the probe left out $NLEFT names and the empty lack set reported $CONTROL — the comparison cannot fire"
    FAIL=1
fi

# ── (4) A program built for the target runs. ────────────────────────────────
mkdir -p "$T/run/data"
echo 'one two one' > "$T/run/data/words.txt"
cat > "$T/run/smoke.blz" <<'EOF'
fn count(arena: *Arena, text: string) -> Result<i64>
    mut m: HashMap<string, i64> = HashMap.new(arena, 8)
    const parts: Vec<string> = text.trim(arena).split(arena, " ")
    for i in 0 .. parts.length
        if m.has(parts[i])
            m.set(parts[i], m.get(parts[i])? + 1)?
        else
            m.insert(parts[i], 1)
        end
    end
    return Ok(m.length)
end

fn main()
    mut arena = Arena.new(64 * 1024)
    defer arena.destroy()
    const text: string = File.read(&arena, "data/words.txt")?
    const n: i64 = count(&arena, text)?
    println(f"distinct: {n}")
end
EOF
SMOKE=$(cd "$T/run" && "$SCRIPT_DIR/blitz.sh" run smoke.blz "--target=$TARGET" 2>&1)
if [ "$SMOKE" != "distinct: 2" ]; then
    red "✗ (4) a program built for $TARGET did not run as expected; it printed:"
    echo "$SMOKE" | sed 's/^/    /' | head -10
    FAIL=1
fi

# A program that imports a module whose Blitz functions are built over C the
# runtime leaves out (std/process.blz: Command_start over Process_rawStart), and declares a
# function of its own that performs a lacked effect nothing it runs reaches,
# builds and runs too: codegen leaves out every function whose row names an
# effect the target lacks (CodeGen_target_omits), as the runtime leaves out
# their leaves.
cat > "$T/run/omits.blz" <<'EOF'
import "std/os.blz"
import "std/process.blz"

fn unused_program(arena: *Arena) -> Result<ProcessExit>
    mut c: Command = Command.new(arena, "/bin/true")
    return (c.start(arena)?).wait()
end

fn main()
    println(OS.argCount() >= 1)
end
EOF
OMITS=$(cd "$T/run" && "$SCRIPT_DIR/blitz.sh" run omits.blz "--target=$TARGET" 2>&1)
if [ "$OMITS" != "true" ]; then
    red "✗ (4) a program importing std/os.blz did not build and run for $TARGET; it printed:"
    echo "$OMITS" | sed 's/^/    /' | head -10
    FAIL=1
fi

if [ "$FAIL" -ne 0 ]; then exit 1; fi
green "✅ $TARGET: the runtime leaves out $NLEFT of $NATIVE_DEFINED runtime functions, each performing an effect the target lacks ($(echo $LACKS | tr ' ' ',')), every lacked effect is one of them, and a program built for it runs."
