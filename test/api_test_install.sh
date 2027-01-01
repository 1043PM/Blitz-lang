#!/usr/bin/env bash
# install.sh (#17) against a fixture release served by file://, laid out as a
# GitHub release is (releases/download/v<ver>/…, releases/latest/download/…).
# The fixture's tarball is built by tools/release_tarball.sh — the script the
# Release workflow runs — from this tree and the compiler under test, so what is
# installed here is what a release publishes. `uname` is a stub, so the platform
# the installer sees is the test's choice, not the host's.
#
#   a clean install of the latest release: blz --version is its last line, and
#     the installed blz runs a program, a std import (a Rosetta entry) and a test,
#     and `blz home` names the install, whose docs/ai/ carries llms.txt's documents
#   BLITZ_VERSION names a release; reinstalling over an install works
#   a platform the release has no build for is refused, naming what exists
#   a tarball whose checksum differs from SHA256SUMS is refused
#   a release with no installable tarball (v0.9.0's shape) is refused
#   a BLITZ_VERSION that is not a version is refused
#   the compiler is the one that the tarball holds, whatever follows `blitzc` in its name; none or two are refused
# A refusal installs nothing.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -euo pipefail

BLITZC=$(realpath "$1")
REPO=$(cd "$(dirname "$0")/.." && pwd)
export BLITZ_HOME="$REPO"
S=$(mktemp -d "${TMPDIR:-/tmp}/blitz_install.XXXXXX")
trap 'rm -rf "$S"' EXIT
fail() { echo "FAIL: $1"; if [ $# -gt 1 ]; then echo "$2"; fi; exit 1; }

full=$("$BLITZC" --version)
V=$(awk '{print $2}' <<< "$full")
V="${V%%+*}"
[ -n "$V" ] || fail "could not read a version off $BLITZC --version" "$full"
PLAT=linux-x86_64

# ── The fixture releases ─────────────────────────────────────────────────────
mkrelease() {   # <root> — a release of V at <root>, and it is the latest
    local root="$1" dir="$1/releases/download/v$V"
    mkdir -p "$dir" "$root/releases/latest"
    "$REPO/tools/release_tarball.sh" "$V" "$PLAT" "$BLITZC" "$dir" > /dev/null
    cp "$BLITZC" "$dir/blitzc-$V-$PLAT"
    printf '/* output.c */\n' > "$dir/blitz-$V-output.c"
    (cd "$dir" && sha256sum -- * > SHA256SUMS)
    ln -s "../download/v$V" "$root/releases/latest/download"
}
GOOD="$S/good"
mkrelease "$GOOD"
tar -tzf "$GOOD/releases/download/v$V/blitz-$V-$PLAT.tar.gz" > "$S/listing"
for f in bin/blz blitz.sh tools/cflags.sh lib/preamble.h std/io.blz build/blitzc LICENSE; do
    grep -qx "blitz-$V/$f" "$S/listing" || fail "the tarball has no blitz-$V/$f" "$(head -20 "$S/listing")"
done
if grep -qE "^blitz-$V/(src|test)/" "$S/listing"; then
    fail "the tarball carries the compiler's source or tests" "$(grep -E "^blitz-$V/(src|test)/" "$S/listing" | head)"
fi
# The documents are llms.txt and what it links — each present, and no other doc.
"$REPO/tools/release_tarball.sh" --docs > "$S/docs"
while IFS= read -r d; do
    grep -qxF "blitz-$V/$d" "$S/listing" || fail "the tarball lacks $d, which llms.txt links" "$(cat "$S/docs")"
done < "$S/docs"
grep -E "^blitz-$V/docs/.*[^/]$" "$S/listing" | sed "s#^blitz-$V/##" > "$S/shipped_docs" || true
while IFS= read -r d; do
    grep -qxF "$d" "$S/docs" || fail "the tarball carries $d, which llms.txt does not link"
done < "$S/shipped_docs"

BAD="$S/bad"     # the tarball altered after SHA256SUMS was written
cp -r "$GOOD" "$BAD"
rm "$BAD/releases/latest/download" && ln -s "../download/v$V" "$BAD/releases/latest/download"
printf 'x' >> "$BAD/releases/download/v$V/blitz-$V-$PLAT.tar.gz"

OLD="$S/old"     # what v0.9.0 published: no tarball
mkdir -p "$OLD/releases/download/v$V" "$OLD/releases/latest"
cp "$GOOD/releases/download/v$V/blitzc-$V-$PLAT" "$GOOD/releases/download/v$V/blitz-$V-output.c" "$OLD/releases/download/v$V/"
(cd "$OLD/releases/download/v$V" && sha256sum -- * > SHA256SUMS)
ln -s "../download/v$V" "$OLD/releases/latest/download"

# ── uname stubs ──────────────────────────────────────────────────────────────
stub() {   # <dir> <kernel> <machine>
    mkdir -p "$1"
    printf '#!/bin/sh\ncase "$1" in -s) echo %s ;; -m) echo %s ;; *) echo %s ;; esac\n' "$2" "$3" "$2" > "$1/uname"
    chmod +x "$1/uname"
}
stub "$S/linux" Linux x86_64
stub "$S/bsd" FreeBSD riscv64

# install <name> <release-root> <uname-dir> [VAR=value ...] — runs install.sh as
# `curl … | sh` does, with a private HOME and prefix, or with no prefix at all
# where NO_PREFIX is set; sets OUT and RC.
install() {
    local name="$1" root="$2" un="$3"
    shift 3
    [ -n "${NO_PREFIX:-}" ] || set -- BLITZ_PREFIX="$S/$name/prefix" "$@"
    mkdir -p "$S/$name/home"
    OUT=$(cd "$S/$name" && env -i PATH="$un:/usr/bin:/bin" HOME="$S/$name/home" TMPDIR="$S/$name" \
              BLITZ_REPO="file://$root" "$@" \
              sh < "$REPO/install.sh" 2>&1) && RC=0 || RC=$?
}
nothing_installed() {   # <name> <what>
    [ ! -e "$S/$1/prefix/bin/blz" ] || fail "$2: a refused install linked blz" "$OUT"
    [ ! -e "$S/$1/prefix/share/blitz/$V" ] || fail "$2: a refused install left $V behind" "$OUT"
}

# ── Refusals ─────────────────────────────────────────────────────────────────
install platform "$GOOD" "$S/bsd"
[ "$RC" -ne 0 ] || fail "an unknown platform was installed" "$OUT"
grep -q "no Blitz $V build for freebsd-riscv64" <<< "$OUT" || fail "the refusal does not name the platform" "$OUT"
grep -q "This release has: $PLAT" <<< "$OUT" || fail "the refusal does not name what exists" "$OUT"
nothing_installed platform "unknown platform"

install mismatch "$BAD" "$S/linux"
[ "$RC" -ne 0 ] || fail "a tarball whose checksum differs was installed" "$OUT"
grep -q "checksum mismatch for blitz-$V-$PLAT.tar.gz" <<< "$OUT" || fail "the refusal does not say checksum mismatch" "$OUT"
nothing_installed mismatch "checksum mismatch"

install old "$OLD" "$S/linux"
[ "$RC" -ne 0 ] || fail "a release with no tarball was 'installed'" "$OUT"
grep -q "publishes no installable build" <<< "$OUT" || fail "the refusal does not say the release has no tarball" "$OUT"
nothing_installed old "no tarball"

install badver "$GOOD" "$S/linux" BLITZ_VERSION=../x
[ "$RC" -ne 0 ] || fail "BLITZ_VERSION=../x was accepted" "$OUT"
grep -q "is not a version" <<< "$OUT" || fail "the refusal does not say BLITZ_VERSION is not a version" "$OUT"
nothing_installed badver "bad BLITZ_VERSION"

# ── The compiler's name is read out of the tarball ───────────────────────────
named() {   # <name> <file of build/>... — installs a release whose build/ holds these, each a stub
    local name="$1" top="$S/$1.tree/blitz-9.9.9" dir="$S/$1.rel/releases/download/v9.9.9" f
    shift
    mkdir -p "$top/bin" "$top/build" "$dir"
    printf '#!/bin/sh\ncase "$1" in link) ln -s "$0" "$2/blz" ;; run) echo ok ;; *) echo "blitz 9.9.9" ;; esac\n' > "$top/bin/blz"
    chmod +x "$top/bin/blz"
    for f in "$@"; do cp "$top/bin/blz" "$top/build/$f"; done
    tar -czf "$dir/blitz-9.9.9-$PLAT.tar.gz" -C "$S/$name.tree" blitz-9.9.9
    (cd "$dir" && sha256sum -- * > SHA256SUMS)
    install "$name" "$S/$name.rel" "$S/linux" BLITZ_VERSION=9.9.9
}
named today blitzc
[ "$RC" -eq 0 ] || fail "a tarball with build/blitzc is not installed" "$OUT"
named before blitzc_before
[ "$RC" -eq 0 ] || fail "a tarball whose compiler has a longer name is not installed" "$OUT"
[ -x "$S/before/prefix/share/blitz/9.9.9/build/blitzc_before" ] || fail "the installed compiler lost its name" "$OUT"
named two blitzc blitzc_before
{ [ "$RC" -ne 0 ] && grep -q "one compiler" <<< "$OUT"; } || fail "a tarball with two compilers is not refused" "$OUT"
named none blz_run
{ [ "$RC" -ne 0 ] && grep -q "one compiler" <<< "$OUT"; } || fail "a tarball with no compiler is not refused" "$OUT"

# ── A clean install of the latest release ────────────────────────────────────
# EVIDENCE(install-verified): the latest release is verified, unpacked, linked and runs a program, under ~/.local where no prefix is given, and blz --version is the last line; a tarball whose checksum differs is refused above
install clean "$GOOD" "$S/linux"
[ "$RC" -eq 0 ] || fail "the clean install failed" "$OUT"
[ "$(tail -n 1 <<< "$OUT")" = "$full" ] || fail "the last line is not blz --version ('$full')" "$OUT"
grep -q "verified blitz-$V-$PLAT.tar.gz" <<< "$OUT" || fail "the install does not report the verification" "$OUT"
grep -q "checked: it compiles and runs a program" <<< "$OUT" || fail "the install does not run a program" "$OUT"
grep -q "is not on your PATH" <<< "$OUT" || fail "the install does not say how to put blz on PATH" "$OUT"
BLZ="$S/clean/prefix/bin/blz"
[ -L "$BLZ" ] || fail "$BLZ is not a link" "$OUT"
[ "$(readlink "$BLZ")" = "$S/clean/prefix/share/blitz/$V/bin/blz" ] \
    || fail "$BLZ points at $(readlink "$BLZ"), not the installed version" "$OUT"

# With no BLITZ_PREFIX it goes to ~/.local, and the home folder gets no more but the cache of the program it runs.
NO_PREFIX=1 install plain "$GOOD" "$S/linux"
[ "$RC" -eq 0 ] || fail "an install with no BLITZ_PREFIX failed" "$OUT"
[ "$(readlink "$S/plain/home/.local/bin/blz")" = "$S/plain/home/.local/share/blitz/$V/bin/blz" ] \
    || fail "with no BLITZ_PREFIX blz is not in ~/.local/bin" "$OUT"
[ "$(ls -A "$S/plain/home" | grep -vx .cache)" = .local ] || fail "an install with no BLITZ_PREFIX left more than ~/.local" "$(ls -A "$S/plain/home")"

# The installed blz, from a directory that is no checkout, with nothing of this
# one in its environment: the prelude, std/ and lib/ must all come from the install.
# EVIDENCE(launcher-anywhere): the installed blz, run from a folder that is no checkout and with none of this one in its environment, finds std/ and lib/
W="$S/work"
mkdir -p "$W"
blz() { (cd "$W" && env -i PATH="/usr/bin:/bin" HOME="$S/clean/home" TMPDIR="$W" "$BLZ" "$@"); }
printf 'fn main()\n    println("hello from blitz")\nend\n' > "$W/hello.blz"
OUT=$(blz run hello.blz 2>&1) || fail "blz run hello.blz failed" "$OUT"
[ "$OUT" = "hello from blitz" ] || fail "blz run hello.blz printed something else" "$OUT"

cp "$REPO/rosetta/004_generic_inference/main.blz" "$W/rosetta.blz"
grep -q '^import "std/' "$W/rosetta.blz" || fail "the Rosetta entry no longer imports from std/ — pick one that does"
OUT=$(blz run rosetta.blz 2>&1) || fail "blz run of a Rosetta entry failed" "$OUT"
[ "$OUT" = "$(cat "$REPO/rosetta/004_generic_inference/expected.txt")" ] \
    || fail "the Rosetta entry printed something other than its expected.txt" "$OUT"

printf 'fn twice(n: i64) -> i64\n    return n * 2\nend\n\ntest "twice"\n    assertEq(twice(21), 42)?\nend\n' > "$W/t.blz"
OUT=$(blz test t.blz 2>&1) || fail "blz test t.blz failed" "$OUT"

# `blz home` names the install, and the card is there: what the Claude Code skill reads.
OUT=$(blz home 2>&1) || fail "blz home failed" "$OUT"
[ "$OUT" = "$S/clean/prefix/share/blitz/$V" ] || fail "blz home printed '$OUT', not the installed version's directory"
[ -f "$OUT/docs/ai/CARD.md" ] || fail "the install has no docs/ai/CARD.md under blz home ($OUT)"

# A std/ folder of the directory it is run from is not read in place of the install's.
# EVIDENCE(launcher-anywhere): outside the checkout, with an empty std/ where it is run and with one whose module is no module, the program prints what it did
mkdir -p "$W/own/std"
cp "$W/hello.blz" "$W/own/hello.blz"
OUT=$(cd "$W/own" && env -i PATH="/usr/bin:/bin" HOME="$S/clean/home" TMPDIR="$W" "$BLZ" run hello.blz 2>&1) \
    || fail "an empty std/ where blz is run was read in place of the install's" "$OUT"
[ "$OUT" = "hello from blitz" ] || fail "with an empty std/ where blz is run the program printed something else" "$OUT"
printf 'not a module\n' > "$W/own/std/string.blz"
OUT=$(cd "$W/own" && env -i PATH="/usr/bin:/bin" HOME="$S/clean/home" TMPDIR="$W" "$BLZ" run hello.blz 2>&1) \
    || fail "a std/string.blz where blz is run was read in place of the install's" "$OUT"

# ── BLITZ_VERSION names a release that is not the latest ─────────────────────
older="$GOOD/releases/download/v0.0.1"
mkdir -p "$older"
"$REPO/tools/release_tarball.sh" 0.0.1 "$PLAT" "$BLITZC" "$older" > /dev/null
cp "$BLITZC" "$older/blitzc-0.0.1-$PLAT"
(cd "$older" && sha256sum -- * > SHA256SUMS)
# EVIDENCE(install-choose): the release named is the one installed, under the prefix named, where the latest is another
install chosen "$GOOD" "$S/linux" BLITZ_VERSION=0.0.1
[ "$RC" -eq 0 ] || fail "BLITZ_VERSION=0.0.1 failed" "$OUT"
[ -d "$S/chosen/prefix/share/blitz/0.0.1" ] && [ ! -e "$S/chosen/prefix/share/blitz/$V" ] \
    || fail "BLITZ_VERSION=0.0.1 installed another release" "$OUT"

# ── BLITZ_VERSION, over an existing install ──────────────────────────────────
install clean "$GOOD" "$S/linux" BLITZ_VERSION="v$V"
[ "$RC" -eq 0 ] || fail "BLITZ_VERSION=v$V over an existing install failed" "$OUT"
[ "$(tail -n 1 <<< "$OUT")" = "$full" ] || fail "the reinstall's last line is not blz --version" "$OUT"
[ -z "$(find "$S/clean/prefix/share/blitz" -maxdepth 1 -name '.install.*')" ] \
    || fail "the reinstall left its staging directory behind" "$(ls -a "$S/clean/prefix/share/blitz")"

echo "OK: install.sh installs a verified release and refuses a bad platform, checksum, release and version"
