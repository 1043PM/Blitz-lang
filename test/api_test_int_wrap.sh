#!/usr/bin/env bash
# A Blitz program's integer semantics do not depend on the optimisation level.
#
# Each case below is a shape gcc's signed-overflow reasoning used to rewrite
# when the addition was a plain C `+`: this exact program printed `false` for
# `x + 1 > x` under `blz run` and `true` under `blz run --release`, a hand-
# written `a + b < a` guard was deleted, and the runtime guard for
# `ensure c.value > old(c.value)` vanished at -O1 and above. -fwrapv made the
# answer build-independent by making it WRAP. Under R63 D1 the answer is
# neither: the operation has no i64 result at 2^63 - 1 + 1, so the program stops
# at that line — and it must stop at the SAME line, with the same message, in
# both builds.
#
# Needs the api_test shape rather than a `test` block: the subject is what the
# LAUNCHER passes to gcc on its two build paths, which an in-process harness
# (always -O0 through `blz test`) never exercises. The operands are read from
# stdin so gcc cannot constant-fold them.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

cat > "$TMP/wrap.blz" <<'EOF'

struct Counter
    value: i64
end

fn has_headroom(x: i64) -> bool
    return x + 1 > x
end

fn guarded_add(a: i64, b: i64) -> Result<i64>
    if b > 0 and a + b < a
        return Error(NumberError.OutOfRange, "overflow")
    end
    return Ok(a + b)
end

fn is_nonneg_abs(x: i64) -> bool
    mut y: i64 = x
    if y < 0
        y = -y
    end
    return y >= 0
end

fn bump(c: *Counter) -> Result<void>
    ensure c.value > old(c.value)
    c.value = c.value + 1
    return Ok()
end

fn main()
    mut arena = Arena.new(4096)
    defer arena.destroy()
    const first: string = Stdin.readLine(&arena, 64) ?? ""
    const which: string = first.trim(&arena)
    const line: string = Stdin.readLine(&arena, 64) ?? "0"
    const big: i64 = line.trim(&arena).toInt() ?? 0
    match which
        case "headroom" => println(f"headroom={has_headroom(big)}")
        case "add" =>
            match guarded_add(big, 1)
                case Ok(v)      => println(f"add={v}")
                case Error(msg) => println(f"add={msg}")
            end
        case "abs" => println(f"nonneg_abs_min={is_nonneg_abs(0 - big - 1)}")
        case "bump" =>
            mut c: Counter = Counter { value: big }
            match bump(&c)
                case Ok      => println(f"bump={c.value}")
                case Error   => println("bump=contract")
            end
        case _ => println("no such case")
    end
end
EOF

site() { echo "overflow: $1 at $TMP/wrap.blz:$(grep -nF -- "$2" "$TMP/wrap.blz" | head -1 | cut -d: -f1)"; }

cd "$REPO" || fail "cannot cd to the repo"
check() {
    local which="$1" want="$2" mode out rc
    for mode in "" "--release"; do
        out=$(printf '%s\n%s\n' "$which" 9223372036854775807 | ./blitz.sh run "$TMP/wrap.blz" $mode 2>&1); rc=$?
        grep -qxF "$want" <<< "$out" || fail "blz run ${mode:-(default)} [$which] did not stop at the site:
$out
--- expected a line ---
$want"
        [ "$rc" -ne 0 ] || fail "blz run ${mode:-(default)} [$which] exited 0"
        grep -qE '^(headroom|add|nonneg_abs_min|bump)=' <<< "$out" \
            && fail "blz run ${mode:-(default)} [$which] printed a value computed past the overflow: $out"
    done
}
check headroom "$(site "x + 1" "return x + 1 > x")"
check add      "$(site "a + b" "if b > 0 and a + b < a")"
check abs      "$(site "-y" "y = -y")"
check bump     "$(site "c.value + 1" "c.value = c.value + 1")"
exit 0
