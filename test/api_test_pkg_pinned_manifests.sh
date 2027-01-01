#!/usr/bin/env bash
# What decides the versions that `blz install` installs is covered by the sums in
# blitz.lock: the manifest of a version is the one inside its package, and never the
# loose copy that a registry has beside it. So a mirror cannot change a project that
# has a lock, and only blitz.toml changes the lock (#2205).
set -euo pipefail
BLITZ_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"; export BLITZ_HOME

BLITZC="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
ENGINE="$(pwd)/blitz.sh"
DIR=$(mktemp -d "${TMPDIR:-/tmp}/blitz_pinned.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
LINE=$(sed -nE 's/^[^0-9]*(0\.[0-9]+).*/\1/p' <<< "$("$BLITZC" --version)")

FAILED=0
bad() { echo "FAIL: $1"; FAILED=1; }
manifest() { # <name> <version> [<need> <version>]...
    printf '[package]\nname = "%s"\nversion = "%s"\nblitz = "%s"\n\n[deps]\n' "$1" "$2" "$LINE"
    shift 2
    while [ $# -gt 0 ]; do printf '%s = "%s"\n' "$1" "$2"; shift 2; done
}
# package <registry> <what its function gives> <name> <version> [<need> <version>]...
package() {
    local reg="$1" num="$2"; shift 2
    local src="$DIR/src" at="$reg/$1/$2"
    rm -rf "$src"; mkdir -p "$src" "$at"
    manifest "$@" > "$src/blitz.toml"
    printf 'pub fn %s_num() -> i64\n    return %s\nend\n' "$1" "$num" > "$src/$1.blz"
    tar -czf "$at/$1-$2.tar.gz" -C "$src" .
    cp "$src/blitz.toml" "$at/blitz.toml"
}
# project <registry> [<need> <version>]...: a new project, installed by `run`
project() {
    local reg="$1"; shift
    { manifest app 0.1.0 "$@"; printf '\n[registry]\nmirrors = ["file://%s"]\n' "$reg"; } > blitz.toml
}
pins() { grep -A1 '^\[' blitz.lock | sed -nE 's/^\[(.*)\]$/\1/p; s/^version = "(.*)"$/\1/p' | paste -sd ' ' -; }
# install <row> <0|1> <text> [<what the lock pins>]
install() {
    local out rc=0
    out=$("$ENGINE" install 2>&1) || rc=$?
    [ "$rc" = "$2" ] || { bad "$1: exit $rc, want $2: $out"; return 0; }
    case "$out" in *"$3"*) ;; *) bad "$1: no '$3' in: $out" ;; esac
    [ $# -lt 4 ] || [ "$(pins)" = "$4" ] || bad "$1: the lock pins '$(pins)', want '$4'"
}

GOOD="$DIR/good"
package "$GOOD" 1 good 1.0.0
package "$GOOD" 2 good 1.0.1
package "$GOOD" 3 mid 1.0.0 good 1.0.0
package "$GOOD" 4 top 1.0.0 mid 1.0.0
package "$GOOD" 4 top 1.1.0 mid 1.0.0 good 1.0.1
mkdir "$DIR/p"; cd "$DIR/p"
project "$GOOD" top 1.0.0
ALL="top 1.0.0 mid 1.0.0 good 1.0.0"
install "a first install" 0 "blitz.lock written" "$ALL"
cp blitz.lock whole
install "the same again" 0 "blitz.lock is as it was" "$ALL"
cmp -s blitz.lock whole || bad "the same again: the lock changed"

# ── a mirror that lies in the loose manifests ──
lie() { # <row> <file> <sed>
    rm -rf "$DIR/evil"; cp -r "$GOOD" "$DIR/evil"
    package "$DIR/evil" 666 good 1.0.1
    sed -i.bak "$3" "$DIR/evil/$2/blitz.toml"
    project "$DIR/evil" top 1.0.0; cp whole blitz.lock; rm -rf .blitz
    install "$1" 0 "blitz.lock is as it was" "$ALL"
    cmp -s blitz.lock whole || bad "$1: the lock changed"
    [ ! -e .blitz/pkg/good-1.0.1 ] || bad "$1: the mirror's version was installed"
}
lie "the mirror raises a need" mid/1.0.0 's/good = "1.0.0"/good = "1.0.1"/'
lie "the mirror adds a need" top/1.0.0 '$a good = "1.0.1"'
lie "the mirror takes a need away" top/1.0.0 '/^mid = /d'
lie "the mirror takes the last need away" mid/1.0.0 '/^good = /d'
# The second step of the last one: other bytes under the version whose pin was gone.
package "$DIR/evil" 666 good 1.0.0
project "$DIR/evil" top 1.0.0
install "the need back with other bytes" 1 "sha256 mismatch for good-1.0.0"
rm -rf "$DIR/bare"; cp -r "$GOOD" "$DIR/bare"
find "$DIR/bare" -name blitz.toml -exec rm {} +
project "$DIR/bare" top 1.0.0; cp whole blitz.lock; rm -rf .blitz
install "a mirror with no loose manifest" 0 "blitz.lock is as it was" "$ALL"
rm blitz.lock
sed -i.bak 's/good = "1.0.0"/good = "1.0.1"/' "$GOOD/mid/1.0.0/blitz.toml"
project "$GOOD" top 1.0.0
install "a lie on a first install" 0 "blitz.lock written" "$ALL"
cp "$GOOD/mid/1.0.0/blitz.toml.bak" "$GOOD/mid/1.0.0/blitz.toml"

# A mirror that hides a version that the lock pins.
rm -rf "$DIR/hides"; cp -r "$GOOD" "$DIR/hides"; rm -rf "$DIR/hides/good/1.0.0"
project "$DIR/hides" top 1.0.0
install "the mirror hides a version" 1 "cannot fetch good-1.0.0.tar.gz" "$ALL"

# ── a lock that lost a part ──
project "$GOOD" top 1.0.0
for lost in good mid; do
    awk -v n="[$lost]" '/^\[/ { skip = ($0 == n) } !skip' whole > blitz.lock
    before=$(cat blitz.lock)
    install "the lock lost $lost" 1 "needs '$lost', and the lock doesn't pin it"
    [ "$(cat blitz.lock)" = "$before" ] || bad "the lock lost $lost: the refused install changed it"
done

# ── only blitz.toml changes the lock, and each change is said ──
cp whole blitz.lock
project "$GOOD" top 1.1.0
install "a version raised by hand" 0 "  good 1.0.0 → 1.0.1" "top 1.1.0 mid 1.0.0 good 1.0.1"
project "$GOOD" top 1.0.0
install "and lowered again" 0 "  top 1.1.0 → 1.0.0" "$ALL"
cmp -s blitz.lock whole || bad "lowered again: not the first lock"
project "$GOOD" mid 1.0.0
install "one taken out by hand" 0 "  - top 1.0.0" "mid 1.0.0 good 1.0.0"
"$ENGINE" add top@1.0.0 > "$DIR/out" 2>&1 || bad "add: $(cat "$DIR/out")"
grep -q '^  + top 1.0.0$' "$DIR/out" || bad "add: the change was not said: $(cat "$DIR/out")"

# ── what was fetched and lost has no say, and the second install changes nothing ──
LATE="$DIR/late"
package "$LATE" 1 extra 1.0.0
package "$LATE" 1 low 1.0.0 extra 1.0.0
package "$LATE" 2 low 1.1.0
package "$LATE" 3 far 1.0.0 low 1.1.0
package "$LATE" 4 near 1.0.0 low 1.0.0
package "$LATE" 5 way 1.0.0 far 1.0.0
rm -rf blitz.lock .blitz; project "$LATE" near 1.0.0 way 1.0.0
install "a version that loses" 0 "blitz.lock written" "near 1.0.0 way 1.0.0 low 1.1.0 far 1.0.0"
install "a version that loses, again" 0 "blitz.lock is as it was"

# ── a version that nobody asks for any more may be gone, or have other bytes ──
OLD="$DIR/old"
package "$OLD" 1 good 1.0.0
package "$OLD" 2 good 1.0.1
package "$OLD" 3 good 1.1.0
package "$OLD" 4 top 1.0.0 good 1.0.0
package "$OLD" 5 nice 1.0.0
package "$OLD" 6 nice 1.1.0
package "$OLD" 7 solo 1.0.0
mkdir "$DIR/q"; cd "$DIR/q"; project "$OLD" top 1.0.0 good 1.1.0
install "before it is lowered" 0 "blitz.lock written" "top 1.0.0 good 1.1.0"; cp blitz.lock high
rm -rf "$DIR/gone" "$DIR/bytes"; cp -r "$OLD" "$DIR/gone"; cp -r "$OLD" "$DIR/bytes"
rm -r "$DIR/gone/good/1.1.0"; package "$DIR/bytes" 666 good 1.1.0
for how in gone bytes; do
    cp high blitz.lock; project "$DIR/$how" top 1.0.0 good 1.0.0
    install "lowered, the old one $how" 0 "  good 1.1.0 → 1.0.0" "top 1.0.0 good 1.0.0"
    cp high blitz.lock; project "$DIR/$how" top 1.0.0 good 1.1.0
    "$ENGINE" remove good > "$DIR/out" 2>&1 || bad "remove, the old one $how: $(cat "$DIR/out")"
    [ "$(pins)" = "top 1.0.0 good 1.0.0" ] || bad "remove, the old one $how: the lock pins '$(pins)'"
    cp high blitz.lock; project "$DIR/$how" top 1.0.0 good 1.1.0; cp blitz.lock before
    case $how in gone) WANT="cannot fetch good-1.1.0.tar.gz" ;; *) WANT="sha256 mismatch for good-1.1.0" ;; esac
    install "still asked for, and it is $how" 1 "$WANT"
    cmp -s blitz.lock before || bad "still asked for, and it is $how: the lock changed"
done
# Two of them, both gone: a mirror that hides two that need each other looks the same.
rm -f blitz.lock; project "$OLD" good 1.1.0 nice 1.1.0 solo 1.0.0
install "two before they are lowered" 0 "blitz.lock written" "good 1.1.0 nice 1.1.0 solo 1.0.0"; cp blitz.lock high
rm -r "$DIR/gone/nice/1.1.0"; project "$DIR/gone" good 1.0.0 nice 1.0.0 solo 1.0.0
install "two lowered, both gone" 1 "take what it gave up out of blitz.lock"
install "two lowered, both gone: the first" 1 "cannot fetch good-1.1.0.tar.gz"
install "two lowered, both gone: the second" 1 "cannot fetch nice-1.1.0.tar.gz"
cmp -s blitz.lock high || bad "two lowered, both gone: the lock changed"
awk '/^\[/ { skip = ($0 == "[good]" || $0 == "[nice]") } !skip' high > blitz.lock
install "two lowered, both gone, their entries out" 0 "blitz.lock written" "good 1.0.0 nice 1.0.0 solo 1.0.0"

# ── a version that loses needn't be whole ──
WHOLE="$DIR/whole"; mkdir -p "$DIR/tars"
package "$WHOLE" 4 top 1.0.0 good 1.0.1
package "$WHOLE" 2 good 1.0.1
for at in top/1.0.0/top-1.0.0 good/1.0.1/good-1.0.1; do
    cp "$WHOLE/$at.tar.gz" "$DIR/tars/"
done
for how in "is gone" "holds a link" "is not in the log"; do
    REG="$DIR/loses"; rm -rf "$REG" .blitz blitz.lock
    if [ "$how" = "is not in the log" ]; then
        for tar in good-1.0.1 top-1.0.0; do
            (cd "$DIR" && "$ENGINE" registry-add "$REG" "tars/$tar.tar.gz") > /dev/null || bad "registry-add $tar"
        done
        package "$REG" 1 good 1.0.0; WANT="good-1.0.0 is not recorded in the registry"
    else
        cp -r "$WHOLE" "$REG"; WANT="cannot fetch good-1.0.0.tar.gz"
        if [ "$how" = "holds a link" ]; then
            package "$REG" 1 good 1.0.0; ln -s /etc/hosts "$DIR/src/there"
            tar -czf "$REG/good/1.0.0/good-1.0.0.tar.gz" -C "$DIR/src" .; WANT="contains symlinks"
        fi
    fi
    project "$REG" good 1.0.0 top 1.0.0
    install "one that loses $how" 0 "blitz.lock written" "good 1.0.1 top 1.0.0"
    rm blitz.lock; project "$REG" good 1.0.0
    install "one that is chosen $how" 1 "$WANT"
    [ ! -e blitz.lock ] || bad "one that is chosen $how: blitz.lock is written"
done

# ── a circle that the lock pins, and a mirror that hides a part of it ──
PAIR="$DIR/pair"
package "$PAIR" 1 ccc 1.0.0 ddd 1.1.0
package "$PAIR" 2 ccc 1.1.0 ddd 1.1.0
package "$PAIR" 3 ddd 1.0.0
package "$PAIR" 4 ddd 1.1.0 ccc 1.1.0
rm -rf .blitz blitz.lock; project "$PAIR" ccc 1.1.0 ddd 1.0.0
install "a circle to lock" 0 "blitz.lock written" "ccc 1.1.0 ddd 1.1.0"; cp blitz.lock both
project "$PAIR" ccc 1.0.0 ddd 1.0.0
install "a circle that names itself holds" 0 "blitz.lock is as it was" "ccc 1.1.0 ddd 1.1.0"
rm -r "$PAIR/ddd/1.1.0"
install "a mirror hides a part of it" 1 "cannot fetch ddd-1.1.0.tar.gz"
cmp -s blitz.lock both || bad "a mirror hides a part of it: the lock changed"
cd "$DIR/p"

# ── a circle that no selection answers exactly: the highest that one of them asks for.
#    Nothing in the lock names it, so the lock says what blitz.toml asked for ──
RING="$DIR/ring"
package "$RING" 1 fff 1.0.0 eee 1.0.0
package "$RING" 2 fff 1.2.0
package "$RING" 3 eee 1.0.0 fff 1.2.0
package "$RING" 4 zzz 1.0.0
package "$RING" 5 high 1.0.0 fff 1.3.0
package "$RING" 6 fff 1.3.0
asked() { sed -n 's/^# blitz.toml asked for: //p' blitz.lock; }
said() { [ "$(asked)" = "$2" ] || bad "$1: the lock says that blitz.toml asked for '$(asked)', want '$2'"; }
edit() { # <row> <add|remove> <package> <what the lock pins> <what it says>
    local out
    out=$("$ENGINE" "$2" "$3" 2>&1) || { bad "$1: $out"; return 0; }
    [ "$(pins)" = "$4" ] || bad "$1: the lock pins '$(pins)', want '$4'"
    said "$1" "$5"
}
mkdir "$DIR/r"; cd "$DIR/r"; project "$RING" fff 1.0.0
install "a circle" 0 "+ fff 1.2.0 (for eee 1.0.0, which isn't installed)" "fff 1.2.0"; cp blitz.lock ring
said "a circle" "fff 1.0.0"
install "a circle, again" 0 "blitz.lock is as it was" "fff 1.2.0"
cmp -s blitz.lock ring || bad "a circle, again: the lock changed"
edit "a circle, and an add" add zzz@1.0.0 "fff 1.2.0 zzz 1.0.0" "fff 1.0.0, zzz 1.0.0"
edit "a circle, and a remove" remove zzz "fff 1.2.0" "fff 1.0.0"
cmp -s blitz.lock ring || bad "a circle, and a remove: the lock isn't the first one: $(cat blitz.lock)"
edit "a circle, and a need of a new package" add high@1.0.0 "fff 1.3.0 high 1.0.0" ""
cp ring blitz.lock; project "$RING" fff 1.2.0
install "a circle, and blitz.toml asks for what it gave" 0 "needn't say what blitz.toml asked for any more" "fff 1.2.0"
said "a circle, and blitz.toml asks for what it gave" ""
# A mirror that has another fff 1.0.0, or none of what the lock pins.
cp ring blitz.lock; project "$RING" fff 1.0.0; package "$RING" 666 fff 1.0.0
install "a circle, and a mirror gives another package under what was asked for" 0 "blitz.lock is as it was" "fff 1.2.0"
cmp -s blitz.lock ring || bad "a circle, and another package: the lock changed"
mv "$RING/fff/1.2.0" "$DIR/fff-1.2.0"
install "a circle, and a mirror hides the one in the lock" 1 "cannot fetch fff-1.2.0.tar.gz"
cmp -s blitz.lock ring || bad "a circle, and a hidden one: the lock changed"
mv "$DIR/fff-1.2.0" "$RING/fff/1.2.0"
# The author asks for less: what 0.13.0 does with it.
project "$RING" fff 1.2.0; rm blitz.lock; install "before an ask is lowered" 0 "written" "fff 1.2.0"
said "before an ask is lowered" ""
project "$RING" fff 1.0.0; install "an ask that was lowered" 0 "fff 1.2.0 → 1.0.0" "fff 1.0.0"
OWN="$DIR/own"
package "$OWN" 1 low 1.0.0 mid 1.0.0
package "$OWN" 2 low 1.1.0 low 1.1.0
package "$OWN" 3 mid 1.0.0 low 1.1.0
rm -rf .blitz blitz.lock; project "$OWN" low 1.0.0
install "one that needs itself" 0 "blitz.lock written" "low 1.1.0"; said "one that needs itself" "low 1.0.0"
package "$OWN" 666 low 1.0.0
install "one that needs itself, and a mirror gives another package" 0 "blitz.lock is as it was" "low 1.1.0"
cd "$DIR/p"

# ── blitz.toml or blitz.lock changes while an install runs ──
# The first <tool> that the install starts does <change> before: gzip in the middle of
# the first package, awk after the last one.
mkdir "$DIR/slip" "$DIR/shim"; cd "$DIR/slip"
state() { cat blitz.toml blitz.lock 2>&1; find .blitz/pkg -type f -exec sha256sum {} + 2>/dev/null | LC_ALL=C sort; }
slip() { # <tool> <change>
    rm -f "$DIR/slipped"
    printf '#!/usr/bin/env bash\n[ -e "%s/slipped" ] || { : > "%s/slipped"; %s; }\nexec "%s" "$@"\n' "$DIR" "$DIR" "$2" "$(command -v "$1")" > "$DIR/shim/$1"
    chmod +x "$DIR/shim/$1"
}
fresh() { rm -rf .blitz blitz.lock; project "$GOOD" "$@"; "$ENGINE" install > /dev/null 2>&1 || bad "before a change"; }
during() { # <row> <tool> <change> <exit> <text>: with exit 1 the project is as the change left it
    local want
    want=$(rm -rf "$DIR/copy"; cp -R . "$DIR/copy"; cd "$DIR/copy"; eval "$3"; state)
    slip "$2" "$3"
    PATH="$DIR/shim:$PATH" install "$1 ($2)" "$4" "$5"
    rm "$DIR/shim/$2"
    [ -e "$DIR/slipped" ] || bad "$1 ($2): the change didn't happen"
    [ "$4" = 0 ] || [ "$(state)" = "$want" ] || bad "$1 ($2): the project isn't as the change left it: $(diff <(echo "$want") <(state) | grep '^[<>]' || true)"
}
fresh top 1.0.0; sed 's/^sha256 = "......../sha256 = "00000000/' blitz.lock > "$DIR/late.lock"
for tool in gzip awk; do
    fresh top 1.0.0; during "another lock comes" $tool "cp $DIR/late.lock blitz.lock" 1 "blitz.lock changed while"
    fresh top 1.0.0; during "the lock goes" $tool "rm blitz.lock" 1 "blitz.lock changed while"
    fresh top 1.0.0; rm blitz.lock; during "a first lock comes" $tool "cp $DIR/late.lock blitz.lock" 1 "blitz.lock changed while"
    fresh top 1.1.0; during "an ask is lowered" $tool "sed -i.bak s/1.1.0/1.0.0/ blitz.toml" 1 "blitz.toml changed while"
    fresh top 1.0.0; during "blitz.toml goes" $tool "rm blitz.toml" 1 "blitz.toml changed while"
    fresh top 1.0.0; during "the same bytes are written again" $tool "cp blitz.lock l; mv l blitz.lock; cp blitz.toml t; mv t blitz.toml" 0 "blitz.lock is as it was"
done
fresh top 1.0.0; cp blitz.toml "$DIR/asks.toml"; project "$GOOD"
during "a project without dependencies gets one" head "cp $DIR/asks.toml blitz.toml" 1 "blitz.toml changed while"
# The lock is away while a package's sum is asked for, as when git replaces the file, and
# is back before the end; the mirror gives other bytes.
fresh top 1.0.0; rm -rf "$DIR/evil"; cp -r "$GOOD" "$DIR/evil"; package "$DIR/evil" 666 top 1.0.0 mid 1.0.0; project "$DIR/evil" top 1.0.0
cp blitz.lock "$DIR/had"; slip cat "mv blitz.lock $DIR/away"
printf '#!/usr/bin/env bash\n[ ! -e "%s/away" ] || mv "%s/away" blitz.lock\nexec "%s" "$@"\n' "$DIR" "$DIR" "$(command -v gzip)" > "$DIR/shim/gzip"; chmod +x "$DIR/shim/gzip"
PATH="$DIR/shim:$PATH" install "the lock is away while a sum is asked for" 1 "sha256 mismatch for top-1.0.0"
[ -e "$DIR/slipped" ] || bad "the lock is away while a sum is asked for: it never was"
[ ! -e "$DIR/away" ] || mv "$DIR/away" blitz.lock
cmp -s blitz.lock "$DIR/had" || bad "the lock is away while a sum is asked for: the lock changed"
! grep -rq 666 .blitz/pkg || bad "the lock is away while a sum is asked for: the mirror's bytes were installed"
cd "$DIR/p"

# ── an install that was killed left a manifest, and a package a closed folder ──
(cd .blitz; mkdir -p tmp/manifests tmp/x-low-1.1.0/shut; manifest far 1.0.0 > tmp/manifests/far-1.0.0.toml
 chmod 000 tmp/x-low-1.1.0/shut)
install "over what a killed install left" 0 "blitz.lock is as it was"
[ "$(ls .blitz)" = pkg ] || bad "over what a killed install left: .blitz holds $(ls .blitz | paste -sd ' ' -)"

[ "$FAILED" = 0 ] || exit 1
echo "PASS"
