#!/usr/bin/env bash
# A use by an old name of std/ is a use of its import. The compiler says the new
# name, and it must not say beside it that the import is unused: a reader who
# follows both deletes the line the corrected program needs.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
export BLITZ_HOME="$REPO"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_old_import.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

# told <name> <std module> <body of main> <what the message says>
told() {
    printf 'import "std/%s.blz"\nfn main()\n    mut a = Arena.new(4096)\n    defer a.destroy()\n%b\nend\n' "$2" "$3" > "$1.blz"
    OUT="$("$BLITZC" run "$1.blz" "$1.c" 2>&1)" && fail "$1: compiled" "$OUT"
    case "$OUT" in *"$4"*) ;; *) fail "$1: \`$4\` is not said" "$OUT" ;; esac
    case "$OUT" in *E_UNUSED_IMPORT*) fail "$1: the import is called unused" "$OUT" ;; esac
}

told function net '    println(Net.send_all(&a, -1, "x").ok)' 'Net.sendAll('
told field json '    mut p: JSONParser = JSONParser.new(&a, "1")\n    println(p.has_error)' 'hasError'
told moved http '    const r: HttpResponse = Http.response_new(&a, 200, "OK", "b")\n    println(r.status)' 'HttpResponse.new('
told row http '    mut hs: HttpResponse = HttpResponse.new(&a, 200, "OK", "b")\n    Http.response_set_header(&hs, "K", "v")' 'setHeader('
told free concurrency '    sleep_ms(1)' 'sleepMillis('

# An import a clean file names nothing from is still reported.
printf 'import "std/net.blz"\nfn main()\n    println(1)\nend\n' > unused.blz
OUT="$("$BLITZC" run unused.blz unused.c 2>&1)" && fail "unused: compiled" "$OUT"
case "$OUT" in *E_UNUSED_IMPORT*) ;; *) fail "unused: not reported" "$OUT" ;; esac
echo "PASS"
