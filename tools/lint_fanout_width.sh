#!/usr/bin/env bash
#
# NO FAN-OUT TAKES ITS WIDTH FROM THE CORES ALONE — the gate on #708's rule.
#
# THE DEFECT. `xargs -P "$(nproc)"` runs as many compilers as there are cores,
# whatever memory there is: tools/corpus_emit.sh held 4.4 GB on 12 cores, and
# on more cores, or in a smaller cgroup, it is an OOM kill. The memory a
# fan-out takes is its width times one worker's peak, so the width must be
# read against the memory too.
#
# THE RULE. A core count (`nproc`, `cpu_count()`) is read in tools/fanout.sh,
# which lowers the jobs setting to what the memory holds (blz_fanout_jobs), and
# nowhere else in this tree's tools, test runner or tests — except on a line
# that says why it is not a fan-out's width, with a `fanout: <why>` comment (a
# report of the core count, the fallback of a fixture tree that has no
# tools/fanout.sh). A comment line that mentions one is prose, not a read.
#
# Scope: blitz.sh, bin/, tools/, test/ (.github/ is the owner's; its scheduler,
# unattended.sh `slots`, sizes itself from MemTotal already).
#
# Usage: tools/lint_fanout_width.sh [--self-test] [root]
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"

scan() {   # scan <root>: one line per read of a core count outside the rule
    local root="$1"
    (cd "$root" && { [ -e blitz.sh ] && echo blitz.sh; find bin tools test -type f \( -name '*.sh' -o -name '*.py' -o -perm -u+x \) 2>/dev/null; } | sort -u) \
        | while IFS= read -r f; do
            [ "$f" = tools/fanout.sh ] && continue
            [ -f "$root/$f" ] || continue
            grep -IHnE '\bnproc\b|cpu_count\(' "$root/$f" 2>/dev/null \
                | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' \
                | grep -vE '#[[:space:]]*fanout: ' \
                | sed "s#^$root/##"
        done
}

if [ "${1:-}" = --self-test ]; then
    T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
    mkdir -p "$T/tools" "$T/test"
    printf '#!/usr/bin/env bash\nxargs -P "$(nproc)" -n 1 echo\n' > "$T/tools/bad.sh"   # fanout: this gate's fixture
    printf 'import os\nPool(os.cpu_count())\n' > "$T/test/bad.py"   # fanout: this gate's fixture
    printf '#!/usr/bin/env bash\n# nproc in a comment is prose\necho "$(nproc) cores"   # fanout: a report, not a width\n' > "$T/tools/ok.sh"
    printf '#!/usr/bin/env bash\nn=$(nproc)\n' > "$T/tools/fanout.sh"   # fanout: this gate's fixture
    got="$(scan "$T")"
    want=$'test/bad.py:2:Pool(os.cpu_count())\ntools/bad.sh:2:xargs -P "$(nproc)" -n 1 echo'   # fanout: this gate's fixture
    if [ "$got" != "$want" ]; then
        echo "✗ lint_fanout_width self-test: reported" >&2
        printf '%s\n' "$got" | sed 's/^/    /' >&2
        echo "  want the two unmarked reads (an xargs width, a Python pool) and nothing else" >&2
        exit 1
    fi
    echo "self-test: a width from the cores is reported; a marked line, a comment and tools/fanout.sh are not ✓"
    exit 0
fi

bad="$(scan "${1:-$REPO}")"
if [ -n "$bad" ]; then
    echo "✗ a core count read outside tools/fanout.sh — a fan-out's width from the cores alone (#708):" >&2
    printf '%s\n' "$bad" | sed 's/^/    /' >&2
    echo "  fix: take the width from blz_fanout_jobs (. tools/fanout.sh; Python: \`tools/fanout.sh jobs\`)," >&2
    echo "       or, where the count is no fan-out's width, say why on the line: \`# fanout: <why>\`." >&2
    exit 1
fi
echo "✓ every fan-out's width is bounded by memory (tools/fanout.sh)"
