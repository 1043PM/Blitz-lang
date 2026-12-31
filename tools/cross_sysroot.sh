#!/usr/bin/env bash
# A Debian sysroot for one architecture, for tools/cross_test.sh: the C
# library, its headers and the compiler's runtime (crt files, libgcc, the
# unwinder) that `clang --target=<triple> --sysroot=<dir> -fuse-ld=lld` links
# against, and that qemu-user's QEMU_LD_PREFIX runs the result with. Fetched
# and unpacked without root — no dpkg, no apt, nothing outside the directory:
#
#   tools/cross_sysroot.sh <arch>        (into build/cross_sysroots/<arch>)
#
# The release each architecture comes from is the newest Debian that still
# builds it: trixie for its release architectures, bookworm for mips64el,
# which trixie dropped, and unstable for loong64, which no release has yet.
# The compiler runtime is the one the release's own `gcc` depends on, read off
# its Packages index rather than named here.
set -euo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
MIRROR=https://deb.debian.org/debian
arch="${1:?usage: tools/cross_sysroot.sh <arch> (i386 armhf ppc64el s390x mips64el loong64)}"
case "$arch" in
    i386|armhf|ppc64el|s390x) suite=trixie ;;
    mips64el) suite=bookworm ;;
    loong64) suite=sid ;;
    *) echo "cross_sysroot: no Debian release builds '$arch'" >&2; exit 2 ;;
esac
OUT="$REPO/build/cross_sysroots"
root="$OUT/$arch"
work="$OUT/.fetch.$arch"
rm -rf "$root" "$work"
mkdir -p "$root" "$work"
curl -sfL "$MIRROR/dists/$suite/main/binary-$arch/Packages.xz" | xz -dc > "$work/Packages"
# filename <package>: the pool path of the package in this index.
filename() { awk -v p="$1" '/^Package: /{cur=$2} /^Filename: /{ if (cur == p) { print $2; exit } }' "$work/Packages"; }
# The gcc major the release's `gcc` depends on: its libgcc-<N>-dev holds the
# crt files and libgcc.a that clang's GNU toolchain driver looks for.
gccv=$(awk '/^Package: /{cur=$2} /^Depends: /{ if (cur == "gcc") { if (match($0, /gcc-[0-9]+ /)) print substr($0, RSTART + 4, RLENGTH - 5); exit } }' "$work/Packages")
[ -n "$gccv" ] || { echo "cross_sysroot: $suite/$arch's gcc names no gcc-<N>" >&2; exit 1; }
for p in libc6 libc6-dev linux-libc-dev "libgcc-$gccv-dev" libgcc-s1 libatomic1 libcrypt1 libcrypt-dev; do
    f=$(filename "$p")
    [ -n "$f" ] || { echo "cross_sysroot: $suite/$arch has no $p" >&2; exit 1; }
    d="$work/$p"
    mkdir -p "$d"
    curl -sfL -o "$d/pkg.deb" "$MIRROR/$f"
    ( cd "$d" && ar x pkg.deb )
    tar -xf "$d"/data.tar.* -C "$root"
    echo "  $arch: $p ($(basename "$f"))"
done
rm -rf "$work"
# A merged-/usr system has /lib and /lib64 as links into /usr, which the
# packages assume and base-files makes; and an absolute link inside the tree
# names the host's file, so each is made relative to the tree.
[ -e "$root/lib" ] || ln -s usr/lib "$root/lib"
[ -d "$root/usr/lib64" ] && { [ -e "$root/lib64" ] || ln -s usr/lib64 "$root/lib64"; }
find "$root" -type l -lname '/*' | while read -r l; do
    ln -sfn "$(realpath -m --relative-to="$(dirname "$l")" "$root$(readlink "$l")")" "$l"
done
# The dynamic loader reads /etc/ld.so.cache, which qemu finds on the host when
# the tree has none — and the host's names its own libraries. An empty one is
# no cache, so the loader searches the tree's directories.
mkdir -p "$root/etc"
: > "$root/etc/ld.so.cache"
echo "cross_sysroot: $root ($suite, gcc-$gccv runtime)"
