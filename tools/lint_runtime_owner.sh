#!/usr/bin/env bash
# lint_runtime_owner.sh — everything the runtime defines can have one owner.
#
# A program compiled as several C units shares one copy of the runtime
# (lib/preamble.h, "Whose the runtime is"). That holds only while every
# variable and function of the runtime takes its linkage from the __BLZ_ words:
# a plain `static int n;` still compiles in every unit, links, and is a second
# n that no reader ever sees change.
#
# So in the runtime's headers, a declaration that begins in the first column
#   - begins with a __BLZ_ linkage word, after its attributes if it has any;
#   - or is a `static`, `always_inline` function: its code is wherever it is called;
#   - or declares no storage and no code: a type, a prototype with no linkage of
#     its own, or an `extern` of something the linker or libc defines.
# A variable's initializer is __BLZ_INIT(...), since a unit that only declares it
# may not have one; and what runs before main is __BLZ_CTOR, so that it runs once.
# A `static` inside a function that can change is only in a __BLZ_KEEPS(...): any
# other function's body is in every unit, and where a unit inlines it the
# `static` is that unit's own.
#
# lib/preamble_user_ffi.h is read after the program's own types, in every unit:
# its functions are `static inline`, and keep no state.
#
# The declarations are found by where they begin, not listed.
#
# Usage: tools/lint_runtime_owner.sh [repo-root]   (exit 1 on a violation)
#        tools/lint_runtime_owner.sh --self-test   (proves each rule fires)
set -euo pipefail
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

if [ "${1:-}" = "--self-test" ]; then
    T=$(mktemp -d)
    trap 'rm -rf "$T"' EXIT
    mkdir -p "$T/lib"
    GOOD='typedef struct { int x; } S;
struct Fwd;
extern char __executable_start[];
__attribute__((visibility("hidden"))) void* from_asm(void* p, int n);
_Static_assert(sizeof(int) == 4, "int");
__BLZ_STATE int n __BLZ_INIT(0);
__BLZ_STATE const char t[] __BLZ_INIT("a = b");
__BLZ_CTOR
__BLZ_FN void f(void) {
    puts("static int calls;");
}
__attribute__((noreturn, cold)) __BLZ_FN void g(const char* s);
__attribute__((always_inline)) static inline int h0(int a) {
    return a;
}
__attribute__((always_inline)) static inline int h(int a) { static const int k[2] = {1, 2}; return k[a]; }
__BLZ_KEEPS(int k(void), {
    static int calls = 0;
    return ++calls;
})
__BLZ_KEEPS(int k1(void), { static int calls = 0; return ++calls; })
__BLZ_FN const char* w(int i) {
    static const char* const words[] = { "static int x" };
    static const S one = {1};
    return words[i];
}
/* static int prose; */
// static int prose;'
    printf '%s\n' "$GOOD" > "$T/lib/preamble.h"
    printf 'static inline int u(void) {\n    return 1;\n}\n' > "$T/lib/preamble_user_ffi.h"
    if ! "$SELF" "$T" > "$T/out" 2>&1; then
        echo "✗ lint_runtime_owner --self-test: declarations that keep the rule were refused" >&2
        cat "$T/out" >&2
        exit 1
    fi
    while IFS='|' read -r file bad; do
        printf '%s\n' "$GOOD" > "$T/lib/preamble.h"
        printf 'static inline int u(void) {\n    return 1;\n}\n' > "$T/lib/preamble_user_ffi.h"
        printf '%b\n' "$bad" >> "$T/lib/$file"
        if "$SELF" "$T" > /dev/null 2>&1; then
            echo "✗ lint_runtime_owner --self-test: passed in $file: $bad" >&2
            exit 1
        fi
    done <<'EOF'
preamble.h|static int m = 0;
preamble.h|static __thread int m;
preamble.h|static const int m[2] = {1, 2};
preamble.h|static inline int m(void) { return 1; }
preamble.h|__attribute__((noinline)) static int m(void) { return 1; }
preamble.h|int m;
preamble.h|int m(void) {\n    return 1;\n}
preamble.h|__thread int m;
preamble.h|S m;
preamble.h|struct Fwd* m;
preamble.h|int (*m)(int);
preamble.h|static int m(void);
preamble.h|extern int m = 1;
preamble.h|__BLZ_STATE int m = 0;
preamble.h|__BLZ_GLOBAL char* m = 0;
preamble.h|__attribute__((constructor))\n__BLZ_FN void m(void) { }
preamble.h|__attribute__((always_inline)) static inline int m(void) { static int k = 0; return ++k; }
preamble.h|__attribute__((always_inline)) static inline int m(void) {\n    static int k = 0;\n    return ++k;\n}
preamble.h|__BLZ_FN int m(void) {\n    static int k = 0;\n    return ++k;\n}
preamble.h|__BLZ_FN int m(void) { static int k; return ++k; }
preamble.h|__BLZ_FN int m(void) {\n    static const char* last;\n    return last != 0;\n}
preamble.h|__BLZ_FN int m(void) {\n    if (1) { static __thread const S* top = 0; return top != 0; }\n    return 0;\n}
preamble.h|__BLZ_KEEPS(int m(void), {\n    return 1;\n})\n__BLZ_FN int m2(void) {\n    static int k;\n    return ++k;\n}
preamble_user_ffi.h|static int m = 0;
preamble_user_ffi.h|static inline int m(void) {\n    static int k = 0;\n    return ++k;\n}
EOF
    exit 0
fi

ROOT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
shopt -s nullglob
HEADERS=("$ROOT"/lib/preamble*.h)
if [ "${#HEADERS[@]}" -eq 0 ]; then
    echo "✗ lint_runtime_owner: no lib/preamble*.h under $ROOT — the runtime is gone, not merely moved." >&2
    exit 1
fi

# The scanner of tools/lint_signal_install.sh, literals emptied: a line's code.
BAD=$(awk '
    function say(why) { print FILENAME ":" FNR ": " $0 "\n        " why }
    # Does the code declare, inside a body, a `static` that can change: one
    # whose object (what its last `*` points to is not it) is not `const`?
    function changes(s,    d) {
        if (s ~ /^[A-Za-z_]/ && !sub(/^[^{]*/, "", s)) return 0
        while (match(s, /[ \t{;)]static[ \t]/)) {
            s = substr(s, RSTART + RLENGTH); d = s; sub(/[=;[].*/, "", d)
            if (d ~ /\*/) sub(/.*\*/, "", d)
            if ((" " d) !~ /[ \t]const[ \t]/) return 1
        }
        return 0
    }
    FNR == 1 { inblk = 0; cont = 0; keeps = 0; user = (FILENAME ~ /preamble_user_ffi\.h$/) }
    { c = ""; n = length($0); i = 1; q = ""
      while (i <= n) {
          ch = substr($0, i, 1); two = substr($0, i, 2)
          if (inblk) { if (two == "*/") { inblk = 0; i += 2 } else i++; continue }
          if (q != "") { if (ch == "\\") { i += 2; continue }
                         if (ch == q) { q = ""; c = c ch } i++; continue }
          if (two == "//") break
          if (two == "/*") { inblk = 1; c = c " "; i += 2; continue }
          if (ch == "\"" || ch == "\047") q = ch
          c = c ch; i++
      }
      was = cont; cont = ($0 ~ /\\$/)
      if (was || c ~ /^[ \t]*#/) next                       # a directive, or the rest of one

      # a `static` that can change is one for each unit unless it is kept
      if (c ~ /^__BLZ_KEEPS\(/) { keeps = (c !~ /}\)[ \t]*$/); next }
      if (keeps) { if (c ~ /^}\)/) keeps = 0; next }
      if (changes(c)) { say("state of its own, in a function every unit holds: __BLZ_KEEPS(head, { body })"); next }
      if (c !~ /^[A-Za-z_]/) next
      attrs = ""
      while (match(c, /^__attribute__[ \t]*\(\([^()]*(\([^()]*\)[^()]*)*\)\)[ \t]*/)) {
          attrs = attrs substr(c, 1, RLENGTH); c = substr(c, RLENGTH + 1)
      }
      if (attrs ~ /[^A-Za-z0-9_](constructor|destructor)[^A-Za-z0-9_]/) {
          say("runs in every unit: write __BLZ_CTOR or __BLZ_DTOR"); next
      }
      if (c == "" || c ~ /^(typedef|enum|union|_Static_assert)[^A-Za-z0-9_]/) next
      if (c ~ /^struct[ \t]+[A-Za-z_0-9]+[ \t]*(;|\{|$)/) next
      if (c ~ /^extern[ \t]/) {
          if (c ~ /=/) say("defines what it calls extern")
          next
      }
      if (c ~ /^__BLZ_(CTOR|DTOR)[ \t]*$/) next
      sub(/^__BLZ_(CTOR|DTOR)[ \t]+/, "", c)
      if (c ~ /^__BLZ_FNS?[ \t]/) next
      if (c ~ /^__BLZ_(STATE|GLOBAL)[ \t]/) {
          d = c; sub(/__BLZ_INIT\(.*/, "", d)
          if (d ~ /=/) say("an initializer is __BLZ_INIT(...)")
          next
      }
      if (c ~ /^static[ \t]/ && (attrs ~ /always_inline/ || (user && c ~ /^static[ \t]+inline[ \t]/))) next
      if (c !~ /^(static|inline)[ \t]/ && c !~ /^[^(]*\([ \t]*\*/ && c ~ /^[A-Za-z_][A-Za-z0-9_ \t*]*[A-Za-z0-9_]\([^;{=]*\)[ \t]*;[ \t]*$/) next
      if (user || c ~ /^(static|inline)[ \t]/ || c ~ /^[A-Za-z_][A-Za-z0-9_]*[ \t*]+.*[;{=]/)
          say("begins with no __BLZ_ linkage word: every unit would have its own")
    }' "${HEADERS[@]}" | sed "s|^$ROOT/||")

if [ -n "$BAD" ]; then
    echo "✗ The runtime declares what a program of several units would hold more than once (lib/preamble.h, \"Whose the runtime is\"):"
    while IFS= read -r hit; do
        echo "    $hit"
    done <<< "$BAD"
    echo "    A function begins with __BLZ_FN, a variable with __BLZ_STATE and its initializer is __BLZ_INIT(...)."
    exit 1
fi
exit 0
