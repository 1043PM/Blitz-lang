#!/usr/bin/env bash
# What a check of the package manager reads — blitz.lock, blitz.toml, the
# transparency log, the author's key, the seed — in each state that it can be
# found in: missing, unreadable, empty, cut. Only a file that is NOT THERE may be
# a first install or a first publish; one that is there and does not give all that
# it holds is refused with its reason, and nothing is written (#2082).
set -euo pipefail

unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
REPO="$(pwd)"
ENGINE="$REPO/blitz.sh"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_unreadable.XXXXXX")
SERVER=""
cleanup() {
    [ -z "$SERVER" ] || kill "$SERVER" 2>/dev/null || true
    chmod -R u+rwX "$DIR" 2>/dev/null || true
    rm -rf "$DIR"
}
trap cleanup EXIT

FAILED=0
bad() { echo "FAIL: $1"; FAILED=1; }
# expect <row> <0|1> <text the output holds> <command...>
expect() {
    local row="$1" want="$2" text="$3" out rc=0
    shift 3
    out=$("$@" 2>&1) || rc=$?
    [ "$rc" = "$want" ] || { bad "$row: exit $rc, want $want: $out"; return 0; }
    case "$out" in *"$text"*) ;; *) bad "$row: no '$text' in: $out" ;; esac
}
pkg() { "$BLITZC" pkg "$@"; }

# A file nobody can read, whoever runs this: root reads through a mode, and
# nobody reads a directory as a file.
UNREADABLE="dir"
[ "$(id -u)" = 0 ] || UNREADABLE="dir mode"
unreadable() { # <dir|mode> <path>: what was there is kept beside it
    mv "$2" "$2.kept"
    if [ "$1" = dir ]; then mkdir "$2"; else cp "$2.kept" "$2"; chmod 000 "$2"; fi
}
readable() { chmod u+rwx "$1"; rm -rf "$1"; mv "$1.kept" "$1"; }

LINE=$(sed -nE 's/^[^0-9]*(0\.[0-9]+).*/\1/p' <<< "$("$BLITZC" --version)")

# ── blitz.lock, asked by check-tarball ──
mkdir "$DIR/lock"; cd "$DIR/lock"
printf 'x' > t.tgz
SHA=$(sha256sum t.tgz | cut -d' ' -f1)
WRONG=$(printf 'other bytes' | sha256sum | cut -d' ' -f1)
entry() { printf '\n[%s]\nversion = "%s"\nsha256 = "%s"\nsource = "file:///r"\n' "$1" "$2" "$3"; }
check() { expect "blitz.lock $1" "$2" "$3" pkg check-tarball jsonkit 1.4.2 t.tgz .; }

check "missing" 0 "$SHA"
{ entry jsonkit 1.4.2 "$SHA"; printf '\n[end]\n'; } > blitz.lock;   check "pins these bytes" 0 "$SHA"
{ entry jsonkit 1.4.1 "$WRONG"; printf '\n[end]\n'; } > blitz.lock; check "pins another version" 0 "$SHA"
{ entry strutil 1.4.2 "$WRONG"; printf '\n[end]\n'; } > blitz.lock; check "pins another package" 0 "$SHA"
{ printf '[end]\n'; entry jsonkit 1.4.2 "$SHA"; } > blitz.lock;     check "a package after [end]" 1 "something follows [end]"
{ entry jsonkit 1.4.2 "$SHA"; printf '[end]\n[end]\n'; } > blitz.lock; check "[end] twice" 1 "something follows [end]"
{ entry jsonkit 1.4.2 "$SHA"; printf '[end]\nx = "1"\n'; } > blitz.lock; check "[end] with a key" 1 "[end]"
entry jsonkit 1.4.2 "$SHA" > blitz.lock
# Line 0.13 writes no [end], so there a lock without it is a whole one.
if [ "$LINE" = 0.13 ]; then check "without [end]" 0 "$SHA"; else check "without [end]" 1 "does not end with [end]"; fi
{ entry jsonkit 1.4.2 "$SHA"; printf '\n[end]\n'; } > blitz.lock
for how in $UNREADABLE; do
    unreadable "$how" blitz.lock
    check "unreadable ($how)" 1 "REFUSING to install"
    readable blitz.lock
done
: > blitz.lock;                              check "empty" 1 "the file was cut"
printf '# Machine-written\n' > blitz.lock;   check "only its comment" 1 "the file was cut"
printf '[end]\n' > blitz.lock;               check "of no package" 1 "the file was cut"
printf 'packages = 1\n' > blitz.lock;        check "a key outside a table" 1 "key outside any"
# Cut anywhere, a lock that pins other bytes never lets these pass — but for line
# 0.13 at the end of a table, where the file is a whole lock of that line.
printf '%s\t%s\t%s\t%s\n' strutil 1.0.0 "$SHA" file:///r jsonkit 1.4.2 "$WRONG" file:///r > plan.tsv
printf '[package]\nname = "app"\nversion = "0.1.0"\nblitz = "%s"\n\n[deps]\nstrutil = "1.0.0"\njsonkit = "1.4.2"\n' "$LINE" > blitz.toml
rm blitz.lock; expect "write-lock" 0 $'count\t2' pkg write-lock plan.tsv .
rm blitz.toml
[ "$LINE" != 0.13 ] || printf '\n[end]\n' >> blitz.lock
[ "$(tail -n 1 blitz.lock)" = "[end]" ] || bad "write-lock: line $LINE closes no lock"
mv blitz.lock whole
FIRST=$(sed '/^\[jsonkit\]/,$d' whole | wc -c)   # up to the blank line before it
for ((n = 0; n <= $(wc -c < whole); n++)); do
    [ "$LINE" != 0.13 ] || [ "$n" -lt $((FIRST - 2)) ] || [ "$n" -gt "$FIRST" ] || continue
    head -c "$n" whole > blitz.lock
    check "cut at byte $n" 1 "error"
done
# Two branches that git merges without a conflict make a lock that is read.
mkdir "$DIR/merge"; cd "$DIR/merge"; cp ../lock/t.tgz .
locked() { for one in "$@"; do entry "$one" 1.4.2 "$SHA"; done; printf '\n[end]\n'; }
git_quiet() { git -c user.name=t -c user.email=t@example.test -c commit.gpgsign=false "$@" > /dev/null 2>&1; }
merged() { # <row> <how many are left> <before> <one branch> <the other>
    rm -rf .git blitz.lock
    git_quiet init .; locked $3 > blitz.lock; git_quiet add blitz.lock; git_quiet commit -m 0; git_quiet branch other
    locked $4 > blitz.lock; git_quiet commit -am 1; git_quiet checkout other
    locked $5 > blitz.lock; git_quiet commit -am 2
    git_quiet merge -m m '@{-1}' || bad "$1: git merged nothing"
    [ "$(grep -c '^version' blitz.lock)" = "$2" ] || bad "$1: the merge holds $(grep -c '^version' blitz.lock) packages, want $2"
    check "$1" 0 "$SHA"
}
merged "merged: each branch adds one" 4 "aaa jsonkit" "aaa bbb jsonkit" "aaa jsonkit zzz"
merged "merged: each branch removes another" 3 "aaa bbb jsonkit ddd zzz" "aaa jsonkit ddd zzz" "aaa bbb jsonkit zzz"
merged "merged: one adds, one removes" 3 "aaa bbb jsonkit" "bbb jsonkit" "aaa bbb jsonkit zzz"

# ── blitz.toml ──
mkdir "$DIR/toml"; cd "$DIR/toml"
manifest() { printf '[package]\nname = "%s"\nversion = "1.0.0"\nblitz = "%s"\n' "$1" "$LINE"; }
for verb in "plan ." "add-dep greeter 1.0.0" "remove-dep greeter" "publish-check" "manifest-info ."; do
    expect "blitz.toml missing: $verb" 1 "no blitz.toml" pkg $verb
    manifest app > blitz.toml
    for how in $UNREADABLE; do
        unreadable "$how" blitz.toml
        expect "blitz.toml unreadable ($how): $verb" 1 "cannot " pkg $verb
        case "$(pkg $verb 2>&1)" in *"no blitz.toml"*) bad "blitz.toml unreadable ($how): $verb says it is missing" ;; esac
        readable blitz.toml
    done
    : > blitz.toml
    expect "blitz.toml empty: $verb" 1 "error" pkg $verb
    rm blitz.toml
done

# ── blitz.toml, asked by a compile: a program with no import at all ──
mkdir -p "$DIR/prog/app" "$DIR/prog/dep"; cd "$DIR/prog/app"
export BLITZ_HOME="$REPO"
printf 'fn main()\n    println(1)\nend\n' > plain.blz
expect "compile, no manifest" 0 "" "$BLITZC" plain.blz out.c
manifest app > blitz.toml
expect "compile, a manifest" 0 "" "$BLITZC" plain.blz out.c
for how in $UNREADABLE; do
    unreadable "$how" blitz.toml
    expect "compile, manifest unreadable ($how)" 1 "N001: cannot read" "$BLITZC" plain.blz out.c
    readable blitz.toml
done
printf '[package]\nname = "app"\n' > blitz.toml
expect "compile, manifest cut" 1 "N001" "$BLITZC" plain.blz out.c
: > blitz.toml
expect "compile, manifest empty" 1 "N001: blitz.toml" "$BLITZC" plain.blz out.c
# One mistake anywhere in it, and the line it states was not asked (#2184).
printf '[package]\nname = "oldline"\nversion = "0.1.0"\nblitz = "0.12"\n' > blitz.toml
expect "compile, a manifest of another line" 1 "E_PRELUDE_LINE" "$BLITZC" plain.blz out.c
printf '[package]\nname = "m"\nversion = "0.1.0"\nblitz = "0.12"\n' > blitz.toml
expect "compile, a manifest of another line with a name that is refused" 1 "N001: blitz.toml:2: package name" "$BLITZC" plain.blz out.c
printf '[package]\nname = "app"\nversion = "0.1.0"\nblitz = "%s"\n' "$LINE" > blitz.toml
# The lock of the specification is found by the same walk (E_SPEC_LOCK).
ln -s blitz.spec.lock blitz.spec.lock
expect "compile, a spec lock that cannot be examined" 1 "E_SPEC_LOCK: cannot read" "$BLITZC" plain.blz out.c
rm blitz.spec.lock
# … and one whose path dependency's own manifest names its private functions.
{ manifest app; printf '\n[deps.paths]\ndep = "../dep"\n'; } > blitz.toml
manifest dep > ../dep/blitz.toml
printf 'fn helper() -> i64\n    return 1\nend\npub fn dep_num() -> i64\n    return helper()\nend\n' > ../dep/dep.blz
printf 'import "dep/dep.blz"\nfn main()\n    println(dep_num())\nend\n' > uses.blz
expect "compile, a path dependency" 0 "" "$BLITZC" uses.blz out.c
for how in $UNREADABLE; do
    unreadable "$how" ../dep/blitz.toml
    expect "compile, a dependency's manifest unreadable ($how)" 1 "N001: cannot read" "$BLITZC" uses.blz out.c
    readable ../dep/blitz.toml
done

# ── the transparency log ──
mkdir "$DIR/log"; cd "$DIR/log"
expect "log missing: append" 0 "appended" pkg log-append log.txt strutil 1.0.0 "$SHA" -
expect "log there: append" 0 "appended" pkg log-append log.txt jsonkit 1.4.2 "$WRONG" -
expect "log: the bytes it records" 0 "ok" pkg log-check log.txt jsonkit 1.4.2 "$WRONG"
expect "log missing: check" 1 "cannot " pkg log-check none.txt jsonkit 1.4.2 "$SHA"
for how in $UNREADABLE; do
    unreadable "$how" log.txt
    expect "log unreadable ($how): append" 1 "cannot read" pkg log-append log.txt new 1.0.0 "$SHA" -
    expect "log unreadable ($how): check" 1 "cannot read" pkg log-check log.txt jsonkit 1.4.2 "$SHA"
    readable log.txt
done
cp log.txt whole
: > log.txt
expect "log empty: append" 1 "holds no record" pkg log-append log.txt new 1.0.0 "$SHA" -
[ ! -s log.txt ] || bad "log empty: append began it again"
for ((n = 0; n <= $(wc -c < whole); n++)); do
    head -c "$n" whole > log.txt
    expect "log cut at byte $n" 1 "error" pkg log-check log.txt jsonkit 1.4.2 "$SHA"
done

# ── the author's key and the seed ──
mkdir -p "$DIR/reg/keys"; cd "$DIR"
for who in alice mallory; do expect "keygen $who" 0 "pub" pkg keygen "$who.seed"; done
pub() { pkg pubkey "$1.seed" | cut -f2; }
sig() { pkg sign-file "$1.seed" "greeter|$2|$SHA" | cut -f2; }
publish() { pkg publish-verify reg greeter "$2" "$SHA" "$(sig "$1" "$2")" "$(pub "$1")"; }
expect "key missing, a signature of another's" 1 "does not verify" pkg publish-verify reg greeter 1.0.0 "$SHA" "$(sig mallory 1.0.0)" "$(pub alice)"
[ ! -e reg/keys/greeter.pub ] || bad "a refused publish recorded its key as the owner's"
expect "key missing: a first publish" 0 "ok" publish alice 1.0.0
expect "key there: its owner" 0 "ok" publish alice 1.1.0
expect "key there: another" 1 "different key" publish mallory 1.2.0
for how in $UNREADABLE; do
    unreadable "$how" reg/keys/greeter.pub
    expect "key unreadable ($how)" 1 "cannot read" publish mallory 1.2.0
    readable reg/keys/greeter.pub
done
cp reg/keys/greeter.pub key
for n in 0 1 63; do
    head -c "$n" key > reg/keys/greeter.pub
    expect "key cut at byte $n" 1 "different key" publish mallory 1.2.0
done
rm reg/keys/greeter.pub
expect "key lost, and the log names its owner: another" 1 "restore the owner's key" publish mallory 1.2.0
expect "key lost, and the log names its owner: the owner" 0 "ok" publish alice 1.2.0
cp reg/log.txt log.kept; : > reg/log.txt
expect "log emptied: publish" 1 "holds no record" publish alice 1.3.0
cp log.kept reg/log.txt
expect "seed missing" 1 "cannot read key" pkg sign-file none.seed m
for n in 0 63; do
    head -c "$n" alice.seed > cut.seed
    expect "seed cut at byte $n: pubkey" 1 "malformed key seed" pkg pubkey cut.seed
    expect "seed cut at byte $n: sign-file" 1 "malformed key seed" pkg sign-file cut.seed m
done
for how in $UNREADABLE; do
    unreadable "$how" alice.seed
    expect "seed unreadable ($how)" 1 "cannot read key" pkg pubkey alice.seed
    readable alice.seed
done

# ── `blz install`: the lock and the mirror's log, from a file:// and an http registry ──
mkdir -p "$DIR/src/greeter" "$DIR/proj" "$DIR/mirror" "$DIR/shell"
# What the driver says of a manifest that is there, before the binary is asked.
cd "$DIR/shell"
export BLITZ_KEYDIR="$DIR/shell-keys"
"$ENGINE" keygen > /dev/null || bad "keygen"
for verb in "install" "add greeter@1.0.0" "remove greeter" "publish $DIR/pub"; do
    expect "blz $verb: blitz.toml missing" 1 "no blitz.toml" "$ENGINE" $verb
    ln -s nowhere/blitz.toml blitz.toml
    expect "blz $verb: blitz.toml a link to nothing" 1 "blitz.toml is a link to a file that cannot be reached" "$ENGINE" $verb
    rm blitz.toml; mkdir blitz.toml
    expect "blz $verb: blitz.toml a folder" 1 "cannot " "$ENGINE" $verb
    case "$("$ENGINE" $verb 2>&1)" in *"no blitz.toml"*) bad "blz $verb: a folder is said to be missing" ;; esac
    rm -rf blitz.toml
done
manifest shelly > blitz.toml
printf 'pub fn shelly_num() -> i64\n    return 1\nend\n' > shelly.blz
mkdir -p "$DIR/pub/keys"
for lost in log.txt keys/shelly.pub; do
    rm -f "$DIR/pub/$lost"; ln -s nowhere "$DIR/pub/$lost"
    expect "blz publish: $lost a link to nothing" 1 "is a link to a file that cannot be reached" "$ENGINE" publish "$DIR/pub"
    rm "$DIR/pub/$lost"
done
expect "blz publish: a first one" 0 "published shelly@1.0.0" "$ENGINE" publish "$DIR/pub"
manifest greeter > "$DIR/src/greeter/blitz.toml"
printf 'pub fn greeter_num() -> i64\n    return 40\nend\n' > "$DIR/src/greeter/greeter.blz"
tar -czf "$DIR/greeter-1.0.0.tar.gz" -C "$DIR/src/greeter" .
(cd "$DIR" && "$ENGINE" registry-add "$DIR/mirror" greeter-1.0.0.tar.gz) > /dev/null || bad "registry-add"
cat > "$DIR/serve.py" <<'PY'
# Serves a registry; /<mode>/log.txt answers the way <mode> says.
import http.server, os, sys
root, port_file = sys.argv[1], sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        open(port_file + ".asked", "a").write(self.path + "\n")
        mode, rest = self.path.lstrip("/").split("/", 1)
        data, code, said = b"", 200, None
        if rest == "log.txt" and mode.isdigit(): code = int(mode)
        else:
            try: data = open(os.path.join(root, rest), "rb").read()
            except OSError: code = 404
        if rest == "log.txt" and mode == "cut": said, data = len(data), data[:-20]
        if rest == "log.txt" and mode == "empty": data = b""
        self.send_response(code)
        self.send_header("Content-Length", str(len(data) if said is None else said))
        self.end_headers()
        self.wfile.write(data)
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
open(port_file + "~", "w").write(str(s.server_port)); os.rename(port_file + "~", port_file)
s.serve_forever()
PY
python3 "$DIR/serve.py" "$DIR/mirror" "$DIR/port" & SERVER=$!
for _ in $(seq 100); do [ -s "$DIR/port" ] && break; sleep 0.1; done
[ -s "$DIR/port" ] || { echo "FAIL: the test's registry did not start"; exit 1; }
HTTP="http://127.0.0.1:$(cat "$DIR/port")"
cd "$DIR/proj"
install_from() { # <row> <0|1> <text> <mirror>
    { manifest app; printf '\n[deps]\ngreeter = "1.0.0"\n\n[registry]\nmirrors = ["%s"]\n' "$4"; } > blitz.toml
    [ ! -e .blitz ] || chmod -R u+rwX .blitz
    rm -rf .blitz blitz.lock
    expect "install, $1" "$2" "$3" "$ENGINE" install
    if [ "$2" = 1 ] && [ -e .blitz/pkg/greeter-1.0.0 ]; then bad "install, $1: refused, and installed"; fi
}
export no_proxy=127.0.0.1
install_from "http, a log" 0 "installed 1" "$HTTP/ok"
install_from "http, no log (404)" 0 "installed 1" "$HTTP/404"
install_from "http, no log (410)" 0 "installed 1" "$HTTP/410"
# Some hosts answer 403 for a file that isn't there. Line 0.13 installs, and says it.
if [ "$LINE" = 0.13 ]; then
    install_from "http, log forbidden" 0 "was not checked against the transparency log $HTTP/403/log.txt" "$HTTP/403"
    expect "install, http, log forbidden" 0 "403" "$ENGINE" install
    case "$("$ENGINE" install 2>/dev/null)" in *"not checked"*) bad "log forbidden: the warning is not on stderr" ;; esac
else
    install_from "http, log forbidden" 1 "cannot read the transparency log" "$HTTP/403"
fi
install_from "http, log broken" 1 "cannot read the transparency log" "$HTTP/500"
install_from "http, log cut" 1 "cannot read the transparency log" "$HTTP/cut"
install_from "http, log empty" 1 "not recorded" "$HTTP/empty"
# A lock that is refused is refused before anything is asked of the mirror.
rm "$DIR/port.asked"; rm -rf .blitz; : > blitz.lock
expect "install over an empty lock" 1 "the file was cut" "$ENGINE" install
cp blitz.toml with_deps; manifest app > blitz.toml
expect "install over an empty lock, no dependencies" 0 "no dependencies; blitz.lock removed" "$ENGINE" install
[ ! -e blitz.lock ] || bad "no dependencies, and blitz.lock stays"
mv with_deps blitz.toml
rm -f blitz.lock; ln -s nowhere/blitz.lock blitz.lock
expect "install over a lock that is a link to nothing" 1 "blitz.lock is a link to a file that cannot be reached" "$ENGINE" install
[ ! -e "$DIR/port.asked" ] || bad "a refused lock, and the mirror was asked for $(cat "$DIR/port.asked")"
rm blitz.lock
install_from "file, a log" 0 "installed 1" "file://$DIR/mirror"
mkdir -p "$DIR/far/x"; ln -s far/x "$DIR/away"   # away/.. is $DIR by its text, and far by its link
for how in $UNREADABLE; do
    unreadable "$how" "$DIR/mirror/log.txt"
    # A curl may list a directory as a file: the log it then reads is refused.
    install_from "file, log unreadable ($how)" 1 "log" "file://$DIR/mirror"
    # Whatever way the folder is written, it is the one that is asked.
    for url in "file:$DIR/mirror" "FILE://$DIR/mirror" "file://localhost$DIR/mirro%72" "file://LOCALHOST$DIR/mirror" \
               "file://127.0.0.1$DIR/mirror" "file://$DIR/mirror/" "file://$DIR/proj/../mirror" "file://$DIR/away/../mirror"; do
        install_from "$url, log unreadable ($how)" 1 "cannot read the transparency log" "$url"
    done
    readable "$DIR/mirror/log.txt"
done
mv "$DIR/mirror/log.txt" "$DIR/log.away"
ln -s nowhere "$DIR/mirror/log.txt"
install_from "file, log a link to nothing" 1 "cannot read the transparency log" "file://$DIR/mirror"
rm "$DIR/mirror/log.txt"
for url in "file://elsewhere$DIR/mirror" "file://$DIR/mirror?x" "file://$DIR/mirror#x" "file:mirror"; do
    install_from "a mirror that names nothing, $url" 1 "cannot understand the mirror" "$url"
    install_from "a mirror that names nothing, before one that is there, $url" 0 "installed 1" "$url\", \"file://$DIR/mirror"
done
# The blanks at the two ends of an address are not of it.
for url in "file://$DIR/mirror " " file://$DIR/mirror" "  file://$DIR/mirror"$'\t' "$HTTP/ok "; do
    install_from "blanks around '$url'" 0 "installed 1" "$url"
    grep -q '^source = "[^ ]*"$' blitz.lock || bad "blanks around '$url': the lock has them: $(grep '^source' blitz.lock)"
done
install_from "two addresses in one" 1 "cannot fetch" "file://$DIR/mirror file://$DIR/mirror"
install_from "a mirror with no scheme that is a path" 1 "cannot fetch" "$DIR/mirror"
# What curl takes for an address, install takes.
for url in "http:/${HTTP#http://}/ok" "http:///${HTTP#http://}/ok" "${HTTP#http://}/ok"; do
    install_from "$url" 0 "installed 1" "$url"
done
install_from "no scheme, log broken" 1 "cannot read the transparency log" "${HTTP#http://}/500"
for name in 'mirro%7' $'mir\tror' $'mir\nror' 'mir\0101ror'; do
    cp -r "$DIR/mirror" "$DIR/$name"
    url="${name//$'\t'/%09}"; url="file://$DIR/${url//$'\n'/%0a}"
    install_from "file, a folder called $url" 0 "installed 1" "${url//\\/%5C}"
done
cp -r "$DIR/mirror" "$DIR/a mirror"
install_from "file, a folder with a space" 0 "installed 1" "file://$DIR/a mirror"
install_from "file, no log" 0 "installed 1" "file://$DIR/mirror"
for how in $UNREADABLE; do
    cp blitz.lock lock.good
    unreadable "$how" blitz.lock
    expect "install over an unreadable blitz.lock ($how)" 1 "REFUSING" "$ENGINE" install
    readable blitz.lock
    cmp -s blitz.lock lock.good || bad "the refused install changed blitz.lock"
done
expect "install over its own lock" 0 "installed 1" "$ENGINE" install
printf 'import "greeter/greeter.blz"\nfn main()\nend\n' > uses.blz
cp blitz.lock lock.good
for how in $UNREADABLE; do
    unreadable "$how" blitz.lock
    expect "compile, blitz.lock unreadable ($how)" 1 "N001: cannot read" "$BLITZC" uses.blz out.c
    readable blitz.lock
done
: > blitz.lock
expect "compile, blitz.lock empty" 1 "N001: " "$BLITZC" uses.blz out.c
printf 'import "std/math.blz"\nfn main()\n    const x: f64 = 4.0\n    println(x.sqrt())\nend\n' > no_package.blz
expect "compile of no package, blitz.lock empty" 0 "" "$BLITZC" no_package.blz out.c
printf '[greeter]\nversion = "1.0.0"\n' > blitz.lock
expect "compile, blitz.lock cut" 1 "N001: " "$BLITZC" uses.blz out.c
expect "compile of no package, blitz.lock cut" 0 "" "$BLITZC" no_package.blz out.c
cp lock.good blitz.lock

# ── `remove` of the only dependency: nothing is left that the lock could pin ──
mkdir "$DIR/last"; cd "$DIR/last"
one_left() { { manifest app; printf '\n[deps]\ngreeter = "1.0.0"\n'; } > blitz.toml; [ ! -e blitz.lock ] || chmod u+rwx blitz.lock; rm -f blitz.lock; entry greeter 1.0.0 "$SHA" > blitz.lock; }
for state in empty cut garbage mode closed; do
    [ "$state" != mode ] || [ "$(id -u)" != 0 ] || continue
    one_left
    case "$state" in
        empty)   : > blitz.lock ;;
        cut)     printf '[greeter]\nversion = "1.0' > blitz.lock ;;
        garbage) printf 'no lock at all\n' > blitz.lock ;;
        mode)    chmod 000 blitz.lock ;;
        closed)  printf '\n[end]\n' >> blitz.lock ;;
    esac
    expect "remove the only dependency, a lock that is $state" 0 "no dependencies; blitz.lock removed" "$ENGINE" remove greeter
    [ ! -e blitz.lock ] || bad "remove the only dependency, a lock that is $state: it stays"
done
# An entry that can't be read is what `remove` mends.
one_left; sed -i 's/^greeter = .*/greeter = "1.x"/' blitz.toml
expect "remove an entry that can't be read" 0 "no dependencies; blitz.lock removed" "$ENGINE" remove greeter
# A lock that is a link to nothing is heard before blitz.toml changes.
one_left; sed -i 's/^greeter/other = "1.0.0"\n&/' blitz.toml
rm blitz.lock; ln -s nowhere/blitz.lock blitz.lock; cp blitz.toml before.toml
for edit in "remove greeter" "add more@1.0.0"; do
    expect "$edit, a lock that is a link to nothing" 1 "blitz.lock is a link to a file that cannot be reached" "$ENGINE" ${edit% *} "${edit#* }"
    cmp -s blitz.toml before.toml || bad "$edit, a lock that is a link to nothing: blitz.toml changed"
done
expect "remove what is no dependency, a lock that is a link to nothing" 1 "is not a dependency" "$ENGINE" remove nosuch
# With no dependency left it pins nothing, so it isn't asked, and it goes away.
one_left; rm blitz.lock; ln -s nowhere/blitz.lock blitz.lock
expect "remove the only dependency, a lock that is a link to nothing" 0 "no dependencies; blitz.lock removed" "$ENGINE" remove greeter
[ ! -L blitz.lock ] || bad "remove the only dependency: the link stays"
manifest app > blitz.toml; ln -s nowhere/blitz.lock blitz.lock
expect "install of no dependency, a lock that is a link to nothing" 0 "no dependencies; blitz.lock removed" "$ENGINE" install
[ ! -L blitz.lock ] || bad "install of no dependency: the link stays"
cd "$DIR/proj"

# ── a package called end, which line 0.13 has: its table is not the [end] of a lock ──
if [ "$LINE" = 0.13 ]; then
    mkdir "$DIR/endreg" "$DIR/endreg2"
    for name in aaa end mmm; do
        mkdir -p "$DIR/src/$name"; manifest "$name" > "$DIR/src/$name/blitz.toml"
        for reg in endreg endreg2; do
            printf 'pub fn %s_num() -> i64\n    return %s\nend\n' "$name" "${#reg}" > "$DIR/src/$name/$name.blz"
            tar -czf "$DIR/$name-1.0.0.tar.gz" -C "$DIR/src/$name" .
            "$ENGINE" registry-add "$DIR/$reg" "$DIR/$name-1.0.0.tar.gz" > /dev/null || bad "registry-add $name"
        done
        rm "$DIR/endreg2/log.txt"
    done
    end_project() { { manifest app; printf '\n[deps]\naaa = "1.0.0"\nend = "1.0.0"\nmmm = "1.0.0"\n\n[registry]\nmirrors = ["file://%s"]\n' "$1"; } > blitz.toml; rm -rf .blitz; }
    mkdir "$DIR/endproj"; cd "$DIR/endproj"
    end_project "$DIR/endreg"
    expect "a package called end" 0 "installed 3" "$ENGINE" install
    expect "a package called end, again" 0 "installed 3" "$ENGINE" install
    cp blitz.lock whole
    cut=$(grep -abo '\[end\]' whole | cut -d: -f1)
    end_project "$DIR/endreg2"
    for n in 4 5 6; do
        head -c $((cut + n)) whole > blitz.lock
        expect "a lock cut $n bytes into [end], other bytes" 1 "blitz.lock" "$ENGINE" install
        [ ! -e .blitz/pkg ] || bad "a lock cut $n bytes into [end]: installed"
        # An edit that takes `end` away takes away what shows the cut, so it asks first.
        for edit in "remove end" "remove mmm" "add zzz@1.0.0"; do
            cp blitz.toml before.toml; cp blitz.lock before.lock
            expect "a lock cut $n bytes into [end], $edit" 1 "blitz.lock" "$ENGINE" ${edit% *} "${edit#* }"
            cmp -s blitz.toml before.toml && cmp -s blitz.lock before.lock || bad "a lock cut $n bytes into [end], $edit: a file changed"
            [ ! -e .blitz/pkg ] || bad "a lock cut $n bytes into [end], $edit: installed"
        done
    done
    # Through another package `end` isn't in blitz.toml, and `install` is who can tell.
    mkdir -p "$DIR/src/via"; { manifest via; printf '\n[deps]\nend = "1.0.0"\n'; } > "$DIR/src/via/blitz.toml"
    printf 'pub fn via_num() -> i64\n    return 1\nend\n' > "$DIR/src/via/via.blz"
    tar -czf "$DIR/via-1.0.0.tar.gz" -C "$DIR/src/via" .
    for reg in endreg endreg2; do "$ENGINE" registry-add "$DIR/$reg" "$DIR/via-1.0.0.tar.gz" > /dev/null || bad "registry-add via"; done
    rm "$DIR/endreg2/log.txt"
    via_project() { { manifest app; printf '\n[deps]\naaa = "1.0.0"\nmmm = "1.0.0"\nvia = "1.0.0"\n\n[registry]\nmirrors = ["file://%s"]\n' "$1"; } > blitz.toml; rm -rf .blitz; }
    via_project "$DIR/endreg"; rm blitz.lock
    expect "end through another package" 0 "installed 4" "$ENGINE" install
    head -c $(($(grep -abo '\[end\]' blitz.lock | cut -d: -f1) + 6)) blitz.lock > cut.lock; mv cut.lock blitz.lock
    # (The packages that are still pinned have their own bytes; `end`, the last, has others.)
    [ "$(tail -n 1 blitz.lock)" = "[end]" ] || bad "end through another package: end isn't the last of the lock"
    cp -r "$DIR/endreg" "$DIR/endreg3"; rm -r "$DIR/endreg3/end" "$DIR/endreg3/log.txt"; cp -r "$DIR/endreg2/end" "$DIR/endreg3/"
    via_project "$DIR/endreg3"; cp blitz.toml before.toml
    expect "end through another package, a cut lock, remove" 1 "run 'blz install' first" "$ENGINE" remove via
    cmp -s blitz.toml before.toml || bad "end through another package: blitz.toml changed"
    expect "end through another package, a cut lock, install" 1 "from version control" "$ENGINE" install
    [ ! -e .blitz/pkg/end-1.0.0 ] || bad "end through another package, a cut lock: installed"
    # A whole lock that somebody closed: `install` takes it, and then the edit goes on.
    via_project "$DIR/endreg"; sed -i '/^via/d' blitz.toml
    rm blitz.lock; "$ENGINE" install > /dev/null || bad "install of aaa and mmm"; printf '\n[end]\n' >> blitz.lock
    expect "a whole lock closed by hand, remove" 1 "run 'blz install' first" "$ENGINE" remove mmm
    expect "a whole lock closed by hand, install" 0 "installed 2" "$ENGINE" install
    expect "a whole lock closed by hand, remove again" 0 "installed 1" "$ENGINE" remove mmm
    printf '\n[end]\n' >> blitz.lock
    expect "a whole lock closed by hand, add" 1 "run 'blz install' first" "$ENGINE" add via@1.0.0
    ! grep -q '^via' blitz.toml || bad "a whole lock closed by hand, add: blitz.toml changed"
    expect "a whole lock closed by hand, install before add" 0 "installed 1" "$ENGINE" install
    expect "a whole lock closed by hand, add again" 0 "installed 3" "$ENGINE" add via@1.0.0
    # `add end` is no sign that the lock ever had a package of that name.
    { manifest app; printf '\n[deps]\naaa = "1.0.0"\n\n[registry]\nmirrors = ["file://%s"]\n' "$DIR/endreg"; } > blitz.toml
    rm -rf .blitz blitz.lock; "$ENGINE" install > /dev/null || bad "install of aaa"; printf '\n[end]\n' >> blitz.lock
    expect "a whole lock closed by hand, add end" 1 "run 'blz install' first" "$ENGINE" add end@1.0.0
    ! grep -q '^end' blitz.toml || bad "a whole lock closed by hand, add end: blitz.toml changed"
    expect "a whole lock closed by hand, install before add end" 0 "installed 1" "$ENGINE" install
    expect "a whole lock closed by hand, add end again" 0 "installed 2" "$ENGINE" add end@1.0.0
    cd "$DIR/proj"
fi

# ── a package that the scan for links cannot read whole ──
TARBALL="$DIR/mirror/greeter/1.0.0/greeter-1.0.0.tar.gz"
cp "$TARBALL" "$DIR/whole.tgz"
printf 'pub fn secret() -> i64\n    return 42\nend\n' > "$DIR/secret.blz"
python3 - "$DIR/src/greeter" "$TARBALL" "$DIR/secret.blz" <<'PY'
import sys, tarfile
src, out, secret = sys.argv[1:4]
with tarfile.open(out, "w:gz") as t:
    t.add(src, ".")
    d = tarfile.TarInfo("./d"); d.type = tarfile.DIRTYPE; d.mode = 0o311; t.addfile(d)
    s = tarfile.TarInfo("./d/s.blz"); s.type = tarfile.SYMTYPE; s.linkname = secret; t.addfile(s)
PY
install_from "a link in a folder that cannot be listed" 1 "symlinks" "file://$DIR/mirror"
chmod -R u+rwX .blitz
head -c $(($(wc -c < "$DIR/whole.tgz") - 20)) "$DIR/whole.tgz" > "$TARBALL"
install_from "a package cut short" 1 "cannot list the files of" "file://$DIR/mirror"
expect "registry-add of a package cut short" 1 "cannot list the files of" "$ENGINE" registry-add "$DIR/pub" "$TARBALL"
cp "$DIR/whole.tgz" "$TARBALL"
python3 - "$DIR/src/greeter" "$TARBALL" <<'PY'
import sys, tarfile, io
src, out = sys.argv[1:3]
with tarfile.open(out, "w:gz") as t:
    t.add(src, ".")
    d = tarfile.TarInfo("./d"); d.type = tarfile.DIRTYPE; d.mode = 0o311; t.addfile(d)
    s = tarfile.TarInfo("./d/s.blz"); s.size = 2; t.addfile(s, io.BytesIO(b"//"))
PY
install_from "a folder that cannot be listed, and no link in it" 0 "installed 1" "file://$DIR/mirror"
expect "install again over a folder that cannot be listed" 0 "installed 1" "$ENGINE" install
cp "$DIR/whole.tgz" "$TARBALL"
ln -s nowhere "$DIR/fresh.txt"; mkdir "$DIR/fresh"; mv "$DIR/fresh.txt" "$DIR/fresh/log.txt"
expect "registry-add, the log a link to nothing" 1 "is a link to a file that cannot be reached" "$ENGINE" registry-add "$DIR/fresh" "$TARBALL"

# ── a package past the size limit, whose gzip states the size of a last, empty member ──
rm -rf "$DIR/big"; cp -r "$DIR/src/greeter" "$DIR/big"
dd if=/dev/zero of="$DIR/big/zeros" bs=1 count=1 seek=$((512 * 1024 * 1024)) 2>/dev/null
{ tar -cf - -C "$DIR/big" . | gzip -1; printf '' | gzip; } > "$DIR/mirror/greeter/1.0.0/greeter-1.0.0.tar.gz"
rm "$DIR/big/zeros"
install_from "a package past the size limit" 1 "expands to more than" "file://$DIR/mirror"

# ── a folder whose listing fails after its first name ──
# The name is ".", made here: a file system promises no order, and one that gives
# "std" first has the package refused for that before its listing breaks off.
if [ "$(uname -s)" = Linux ]; then
    cat > "$DIR/few.c" <<'C'
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <stddef.h>
static struct dirent first = { .d_type = DT_DIR, .d_name = "." };
static int given;
struct dirent* readdir(DIR* d) {
    if (given++ == 0) return &first;
    errno = EIO;
    return NULL;
}
struct dirent64* readdir64(DIR* d) { return (struct dirent64*)readdir(d); }
C
    gcc -shared -fPIC -O1 -w "$DIR/few.c" -o "$DIR/few.so"   # cflags: not Blitz-emitted C
    few() { LD_PRELOAD="$DIR/few.so" pkg "$@"; }
    mkdir -p "$DIR/list/.blitz" "$DIR/list/layout/std"; cd "$DIR/list/.blitz"
    mkdir -p tmp/manifests; manifest greeter > tmp/manifests/greeter-1.0.0.toml; cd ..
    { manifest app; printf '\n[deps]\ngreeter = "1.0.0"\n'; } > blitz.toml
    manifest greeter > layout/blitz.toml
    expect "plan" 0 "resolved" pkg plan .
    expect "plan, a listing that breaks off" 1 "manifests: readdir failed" few plan .
    expect "a reserved folder" 1 "reserved top-level directory 'std/'" pkg check-layout greeter 1.0.0 layout
    expect "a reserved folder, a listing that breaks off" 1 "cannot list layout" few check-layout greeter 1.0.0 layout
fi

[ "$FAILED" = 0 ] || exit 1
echo "PASS"
