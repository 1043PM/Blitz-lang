#!/usr/bin/env bash
# bin/blz finds its checkout behind any chain of links, and hands the engine what the caller gave it (#2084).
#   1. A link by an absolute path, by a relative one, to another link, in a folder that is a link itself, with a space
#      or a line break in its name or at its end, beside a CDPATH: each reaches the same BLITZ_HOME. So does the name
#      that blz.cmd gives it. What is not found is said.
#   2. The names of the caller's environment reach the engine with their values. A variable that a script assigns is
#      exported if the caller exported its name, so each name that bin/blz assigns is asked, read off the file.
#   3. A Ctrl-C that comes while a link is read ends the launcher: the engine isn't started after it.
# The engine is a stand-in, which says what it was given. Receives the compiler binary as $1, and has no use for it.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
W="$(mktemp -d "${TMPDIR:-/tmp}/blitz_links.XXXXXX")" || exit 1
trap 'rm -rf "$W"' EXIT
W="$(cd "$W" && pwd -P)" || exit 1
FAILED=0
fail() { echo "FAIL: $1"; [ $# -lt 2 ] || head -8 <<< "$2"; FAILED=1; }

NL=$'\n'
H="$W/a \\checkout$NL"         # (`$(pwd)` drops the line break that ends it; the `\` is a letter of it here)
mkdir -p "$H/bin" "$W/l/deep" "$W/work/bin"
cp "$REPO/bin/blz" "$H/bin/blz"
printf '#!/usr/bin/env bash\necho started >> "$BLZ_SAID"\nprintf "%%s\\0" "$BLITZ_HOME" "$@"\nenv -0\n' > "$H/blitz.sh"
chmod +x "$H/blitz.sh"
export BLZ_SAID="$W/said"

ln -s "$H/bin/blz" "$W/l/absolute"
ln -s "../${H##*/}/bin/blz" "$W/l/relative"
ln -s relative "$W/l/again"
ln -s "../again" "$W/l/deep/up"
ln -s "$H/bin/blz" "$W/l/two${NL}lines"
ln -s "two${NL}lines" "$W/l/to the lines"
ln -s "$H/bin/blz" "$W/l/ends$NL"
ln -s "ends$NL" "$W/l/to the end"
ln -s "$W/l/deep" "$W/folder"
cd "$W/work" || exit 1
ln -s "$H/bin/blz" here
printf '%s\0' "$H" run "a b" "" > "$W/want"

# reached <what> <command...>: the engine of the checkout has the words of the call.
reached() {
    local what="$1"; shift
    "$@" run "a b" "" > "$W/got" 2> "$W/err" || fail "$what: status $?" "$(cat "$W/err")"
    head -z -n 4 "$W/got" | cmp -s - "$W/want" || fail "$what: another checkout or other words" "$(head -z -n 4 "$W/got" | tr '\0' '|')"
}
n=0
for l in "$H/bin/blz" "$W/l/absolute" "$W/l/relative" "$W/l/again" "$W/l/deep/up" "$W/folder/up" "$W/l/two${NL}lines" "$W/l/to the lines" "$W/l/to the end" ./here ../l/again; do
    reached "$l" "$l"; reached "$l, with a CDPATH" env CDPATH="$W/work:$W" "$l"; n=$((n + 1))
done
reached "a name found in PATH" env PATH="$W/work:$PATH" here
reached "bash <name>" bash here
# As blz.cmd starts it: `bash C:\repo\bin\blz`, in a bash of Windows. The name is a file's here, and what it means a folder's.
ln -s "$H" repo; ln -s "$H" "$W/repo"
cp "$REPO/bin/blz" 'repo\bin\blz'; cp "$REPO/bin/blz" "$W/repo\\bin\\blz"
for os in msys cygwin; do
    reached "a name with \\ and no /, $os" env OSTYPE="$os" bash 'repo\bin\blz'
    reached "a name with \\ and /, $os" env OSTYPE="$os" bash "$W/repo\\bin\\blz"
done

# EVIDENCE(one-engine): all that blz.cmd does is to hand its words to this launcher with bash
[ "$(tr -d '\r' < "$REPO/bin/blz.cmd" | grep -viE '^(@echo off|rem( .*)?)?$')" = 'bash "%~dp0blz" %*' ] || fail "blz.cmd does more, or less, than to start bin/blz with bash"

# What is not found.
mkdir -p "$W/alone/bin"; cp "$REPO/bin/blz" "$W/alone/bin/blz"
OUT="$("$W/alone/bin/blz" run x 2>&1)" && fail "no engine: status 0"
grep -qF "engine not found at $W/alone/blitz.sh" <<< "$OUT" || fail "no engine: not said" "$OUT"

# 2. Each word that stands before a `=`, after `local`, `read` or `for` is a name for this question.
mapfile -t names < <(grep -v '^ *#' "$REPO/bin/blz" | grep -oE '\b[A-Za-z_][A-Za-z_0-9]*=|\bfor [A-Za-z_]+ in|\blocal [A-Za-z_ ]+|\bread( -[a-z]+( '"''"')?)* [A-Za-z_]+' \
    | grep -oE '[A-Za-z_][A-Za-z_0-9]*' | sort -u | grep -vxE 'BLITZ_HOME|IFS|CDPATH|for|in|local|read|PATH|BLZ_SAID'; printf '%s\n' BIN_DIR ENGINE src dir)
[ "${#names[@]}" -ge 6 ] || fail "only ${#names[@]} names were read off bin/blz"
given=()
for v in "${names[@]}"; do given+=("$v=the caller's $v"); done
env "${given[@]}" "$W/l/again" run > "$W/got" 2> "$W/err" || fail "with exported names: status $?" "$(cat "$W/err")"
for v in "${names[@]}"; do
    grep -qzxF "$v=the caller's $v" "$W/got" || fail "the caller's $v is changed" "$(grep -zE "^$v=" "$W/got" | tr '\0' '\n')"
done

# 3. A `readlink` that is slow: the signal comes to the group while it runs, and it ends well all the same.
printf '#!/usr/bin/env bash\ntrap "" INT\necho reading > "$BLZ_AT"\nsleep 0.6\nexec "%s" "$@"\n' "$(command -v readlink)" > "$W/work/bin/readlink"
chmod +x "$W/work/bin/readlink"
cat > "$W/interrupt.py" <<'P'
import os, signal, subprocess, sys, time
at, said = os.environ["BLZ_AT"], os.environ["BLZ_SAID"]
signal.signal(signal.SIGINT, signal.default_int_handler)
p = subprocess.Popen(sys.argv[1:], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
end = time.time() + 20
while not os.path.exists(at) and time.time() < end:
    time.sleep(0.01)
os.killpg(p.pid, signal.SIGINT)
rc = p.wait(20)
time.sleep(0.9)
sys.exit(0 if rc == -signal.SIGINT and not os.path.exists(said) else f"status {rc}, the engine {'was' if os.path.exists(said) else 'was not'} started")
P
rm -f "$W/said"
OUT="$(BLZ_AT="$W/at" PATH="$W/work/bin:$PATH" python3 "$W/interrupt.py" "$W/l/absolute" run x 2>&1)" || fail "a Ctrl-C while the link is read" "$OUT"
[ -e "$W/at" ] || fail "the slow readlink was not asked: part 3 asks nothing"

RC=0; OUT="$("$REPO/bin/blz" halts any.blz)" || RC=$?
{ [ "$RC" -eq 1 ] && [ "$OUT" = "I can't tell, and no program can for all of them." ]; } || fail "blz halts claims to know (exit $RC)" "$OUT"

[ "$FAILED" -eq 0 ] && echo "OK: $n links to one checkout, ${#names[@]} names of the caller's, and a Ctrl-C while a link is read"
exit "$FAILED"
