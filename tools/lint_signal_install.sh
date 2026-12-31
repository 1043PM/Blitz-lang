#!/usr/bin/env bash
# lint_signal_install.sh — every signal disposition the runtime sets is checked.
#
# The runtime turns a fault into a named stop, a test's time limit into a
# killed child and a refused system call into a listed one through handlers it
# installs. A `sigaction(sig, &sa, NULL);` whose result is dropped leaves a
# program that runs on without the handler when the call fails, and meets the
# event with the kernel's default action: a bare SIGSEGV where the runtime
# promised a stop naming the site, the free, the test.
#
# So every call of `sigaction` or `signal` in lib/*.h (comments stripped) must
# test its result on its own line — `!= 0`, `== 0`, `== SIG_ERR` or
# `!= SIG_ERR` against the call. A handler the runtime relies on goes through
# __BLZ_HANDLER, which stops where the handler was to be installed, naming the
# signal and what it is for; that helper's own call is a checked one.
#
# The calls are found, not listed: every call of those two names in the
# runtime headers, whichever function it sits in.
#
# Usage: tools/lint_signal_install.sh [repo-root]   (exit 1 on a violation)
#        tools/lint_signal_install.sh --self-test    (proves the gate fires)
set -euo pipefail
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

if [ "${1:-}" = "--self-test" ]; then
    T=$(mktemp -d)
    trap 'rm -rf "$T"' EXIT
    mkdir -p "$T/bad/lib" "$T/good/lib"
    cat > "$T/bad/lib/preamble.h" <<'EOF'
static inline void f(void) {
    struct sigaction sa;
    // sigaction(SIGSEGV, &sa, NULL); in prose is not a call
    sigaction(SIGSEGV, &sa, NULL);
}
EOF
    cat > "$T/good/lib/preamble.h" <<'EOF'
static inline void f(void) {
    struct sigaction sa;
    /* signal(SIGCHLD, SIG_IGN); */
    if (sigaction(SIGSEGV, &sa, NULL) != 0) g();
    if (signal(SIGCHLD, SIG_IGN) == SIG_ERR) g();
    printf("%s", strsignal(9));
}
EOF
    if "$SELF" "$T/bad" >/dev/null 2>&1; then
        echo "✗ lint_signal_install --self-test: an unchecked sigaction passed" >&2
        exit 1
    fi
    if ! "$SELF" "$T/good" >/dev/null 2>&1; then
        echo "✗ lint_signal_install --self-test: checked calls were rejected" >&2
        "$SELF" "$T/good" >&2 || true
        exit 1
    fi
    exit 0
fi

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
shopt -s nullglob
HEADERS=("$ROOT"/lib/*.h)
if [ "${#HEADERS[@]}" -eq 0 ]; then
    echo "✗ lint_signal_install: no lib/*.h under $ROOT — the runtime is gone, not merely moved." >&2
    exit 1
fi

# The comment-stripping scanner of tools/lint_runtime_stop.sh: code is kept,
# comments dropped, string and char literals kept as written.
BAD=$(awk 'FNR == 1 { inblk = 0 }
           { c = ""; n = length($0); i = 1; q = ""
             while (i <= n) {
                 ch = substr($0, i, 1); two = substr($0, i, 2)
                 if (inblk) { if (two == "*/") { inblk = 0; i += 2 } else i++; continue }
                 if (q != "") {
                     c = c ch
                     if (ch == "\\") { c = c substr($0, i + 1, 1); i += 2; continue }
                     if (ch == q) q = ""
                     i++; continue
                 }
                 if (two == "//") break
                 if (two == "/*") { inblk = 1; c = c " "; i += 2; continue }
                 if (ch == "\"" || ch == "\047") q = ch
                 c = c ch; i++
             }
             if (c ~ /(^|[^A-Za-z0-9_])(sigaction|signal)[ \t]*\(/ \
                 && c !~ /(^|[^A-Za-z0-9_])(sigaction|signal)[ \t]*\([^;]*\)[ \t]*(==|!=)[ \t]*(0|SIG_ERR)([^A-Za-z0-9_]|$)/)
                 print FILENAME ":" FNR ": " $0 }' "${HEADERS[@]}" | sed "s|^$ROOT/||")

if [ -n "$BAD" ]; then
    echo "✗ A signal disposition the runtime sets without checking that it was set:"
    while IFS= read -r hit; do
        echo "    $hit"
    done <<< "$BAD"
    echo "    Install a handler the runtime relies on with __BLZ_HANDLER(where, SIG…, &sa, \"<what it is for>\"),"
    echo "    which stops naming it when it cannot be installed; test any other call's result on its line."
    exit 1
fi
exit 0
