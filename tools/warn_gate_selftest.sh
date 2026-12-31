#!/usr/bin/env bash
#
# Non-vacuity proof for the emitted-C warning gate (BLZ_CWARN in blitz.sh).
#
# A gate nobody has watched FAIL is a gate nobody knows is connected. Every class
# below has a history in this repo — each one was a live defect found the day the
# build's `-w` was removed — so each gets a snippet that must be REJECTED. If a
# GCC upgrade, a flag typo, or a stray `-w` disarms the gate, this reports which
# class went quiet instead of the suite silently going green again.
#
# Usage: tools/warn_gate_selftest.sh "<the BLZ_CWARN flag string>"
set -uo pipefail

FLAGS="${1:?usage: warn_gate_selftest.sh \"<flags>\"}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fail=0

# name | snippet that MUST be rejected by the gate
probe() {
    local name="$1" src="$2"
    printf '%s\n' "$src" > "$WORK/p.c"
    if gcc "$WORK/p.c" -o /dev/null $FLAGS >/dev/null 2>&1; then   # cflags: not Blitz-emitted C (a gate probe)
        echo "  ✗ $name — the gate ACCEPTED code it must reject"
        fail=1
    fi
}

# 84 sites of this shipped behind -w: an exhaustive match in tail position.
probe return-type 'int f(void){ }
int main(void){ return f(); }'

# The shape a UFCS closure call reached GCC as, before E_UFCS_CLOSURE.
probe implicit-function-declaration 'int main(void){ return nosuchfn(1); }'

# 8,825 of these were the noise that made a gate impossible.
probe pointer-sign 'int main(void){ unsigned char* u = "x"; return *u; }'

# The runtime clamp a negative task-stack size walked past.
probe sign-compare '#include <stddef.h>
int main(void){ size_t a = 1; long b = -1; return a < b; }'

# C99 REQUIRES trigraph replacement; three compiler diagnostics were affected.
probe trigraphs 'int main(void){ const char* s = "??!"; return s[0]; }'

# abs() on an i64 truncates — reached through the unchecked match guard.
probe absolute-value '#include <stdlib.h>
int main(void){ long long x = -5; return (int)abs(x); }'

# The Counter** the invariant injection emitted once `->` was retired.
probe incompatible-pointer-types 'struct S { int n; };
int g(struct S* p){ return p->n; }
int main(void){ struct S s = {1}; struct S* p = &s; return g(&p); }'

if [ "$fail" = "0" ]; then
    echo "✅ warning gate is live: every probed class is rejected."
    exit 0
fi
echo "✗ the emitted-C warning gate is not doing its job." >&2
exit 1
