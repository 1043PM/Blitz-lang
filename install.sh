#!/bin/sh
# own tree: it asks the compiler that it installed for its version, and compiles nothing.
# Install Blitz (blitz-lang) from a GitHub release:
#
#     curl -fsSL https://raw.githubusercontent.com/1043PM/Blitz-lang/master/install.sh | sh
#
# It downloads the release's SHA256SUMS and the tarball for this platform
# (blitz-<version>-<os>-<arch>.tar.gz: the compiler, the `blz` launcher, std/
# and lib/), refuses a tarball whose checksum differs, unpacks it to
# $BLITZ_PREFIX/share/blitz/<version>, links $BLITZ_PREFIX/bin/blz to it, runs a
# program by it, and ends by running `blz --version`.
#
#   BLITZ_VERSION   a release to install, e.g. 0.13.2 (default: the latest)
#   BLITZ_PREFIX    where to install (default: $HOME/.local)
#   BLITZ_REPO      the repository whose releases are read
#                   (default: https://github.com/1043PM/Blitz-lang; any URL curl
#                   reads with the same releases/ layout, file:// included)
#
# Needs: sh, curl, tar, gzip, sha256sum (or shasum), and bash to run blz.
# `blz run` and `blz test` also need gcc. Nothing is installed outside the prefix
# and nothing runs as root.
#
# The body is one function called on the last line, so a download cut short
# runs nothing.

set -eu

blitz_install() (
    repo="${BLITZ_REPO:-https://github.com/1043PM/Blitz-lang}"
    repo="${repo%/}"
    prefix="${BLITZ_PREFIX:-${HOME:?HOME is not set; set BLITZ_PREFIX}/.local}"

    say() { printf 'blitz-install: %s\n' "$*"; }
    die() { printf 'blitz-install: error: %s\n' "$*" >&2; exit 1; }
    need() { command -v "$1" >/dev/null 2>&1 || die "$1 is required ${2:-}"; }

    need curl
    need tar
    need gzip
    need uname
    need bash "(bin/blz is a bash script)"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256() { sha256sum "$1" | cut -d' ' -f1; }
    elif command -v shasum >/dev/null 2>&1; then
        sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
    else
        die "sha256sum (or shasum) is required to verify the download"
    fi

    # The download directory, and the unpacking directory beside the final
    # place once there is one: both go when the install ends, however it ends.
    stage=""
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/blitz-install.XXXXXX") || die "cannot make a temporary directory"
    trap 'rm -rf "$tmp" ${stage:+"$stage"}' EXIT
    trap 'exit 1' INT TERM HUP

    fetch() { curl -fsSL --retry 2 -o "$2" "$1" || die "could not download $1"; }

    # ── Which release. SHA256SUMS is fetched first and from the release the
    #    version names, so the sums and the tarball come from one release. The
    #    latest release is read off its own SHA256SUMS (the name every release
    #    publishes under), which names the version in its file names. ──
    if [ -n "${BLITZ_VERSION:-}" ]; then
        version="${BLITZ_VERSION#v}"
        case "$version" in
            [0-9]*) ;;
            *) die "BLITZ_VERSION=$BLITZ_VERSION is not a version (e.g. 0.13.2)" ;;
        esac
        case "$version" in
            *[!0-9A-Za-z.+-]*) die "BLITZ_VERSION=$BLITZ_VERSION is not a version (e.g. 0.13.2)" ;;
        esac
        fetch "$repo/releases/download/v$version/SHA256SUMS" "$tmp/SHA256SUMS"
    else
        fetch "$repo/releases/latest/download/SHA256SUMS" "$tmp/SHA256SUMS"
        version=$(sed -nE 's/^[0-9a-f]{64}[ *]+blitzc-([0-9][0-9A-Za-z.+-]*)-[a-z0-9_]+-[a-z0-9_]+$/\1/p' "$tmp/SHA256SUMS" | head -n 1)
        [ -n "$version" ] || die "the latest release's SHA256SUMS names no compiler (blitzc-<version>-<platform>); cannot tell its version"
    fi

    # ── Which platform. What exists is read off the release, not listed here:
    #    every blitz-<version>-<platform>.tar.gz its SHA256SUMS names. ──
    # EVIDENCE(readme-install-platform): the platform is asked for, and the release is refused where it has no build for it
    case "$(uname -s)" in
        Linux) os=linux ;;
        Darwin) os=macos ;;
        *) os=$(uname -s | tr '[:upper:]' '[:lower:]') ;;
    esac
    case "$(uname -m)" in
        x86_64 | amd64) arch=x86_64 ;;
        aarch64 | arm64) arch=arm64 ;;
        *) arch=$(uname -m) ;;
    esac
    platform="$os-$arch"
    asset="blitz-$version-$platform.tar.gz"
    available=$(sed -nE "s/^[0-9a-f]{64}[ *]+blitz-$(printf '%s' "$version" | sed 's/[.+]/\\&/g')-([a-z0-9_]+-[a-z0-9_]+)\.tar\.gz$/\1/p" "$tmp/SHA256SUMS" | tr '\n' ' ')
    available="${available% }"
    want=$(awk -v f="$asset" '{ n = $2; sub(/^\*/, "", n); if (n == f) { print $1; exit } }' "$tmp/SHA256SUMS")
    if [ -z "$want" ]; then
        if [ -z "$available" ]; then
            die "Blitz $version publishes no installable build (no blitz-$version-<platform>.tar.gz in its SHA256SUMS). The installer needs a release that does; install a later one, or build from source: $repo#install"
        fi
        die "no Blitz $version build for $platform. This release has: $available. Every release also carries blitz-$version-output.c, the compiler as C, which gcc builds on any platform: see $repo#install"
    fi

    # ── Download and verify. A mismatch installs nothing. ──
    say "downloading Blitz $version for $platform"
    fetch "$repo/releases/download/v$version/$asset" "$tmp/$asset"
    got=$(sha256 "$tmp/$asset")
    if [ "$got" != "$want" ]; then
        die "checksum mismatch for $asset: SHA256SUMS says $want, the download is $got. Nothing was installed."
    fi
    say "verified $asset (sha256 $got)"

    # ── Unpack beside the final place, then swap it in, so an interrupted
    #    install never leaves a half-written version where blz points. ──
    share="$prefix/share/blitz"
    mkdir -p "$share" "$prefix/bin" || die "cannot create $share or $prefix/bin"
    stage=$(mktemp -d "$share/.install.XXXXXX") || die "cannot write to $share"
    tar -xzf "$tmp/$asset" -C "$stage" || { rm -rf "$stage"; die "could not unpack $asset"; }
    # The compiler's name is the tarball's to say: a published one never changes, and up to 0.13.1 it was a longer one.
    compiler="" compilers=0
    for f in "$stage/blitz-$version/build/"blitzc*; do
        if [ -f "$f" ] && [ -x "$f" ]; then compiler=$f compilers=$((compilers + 1)); fi
    done
    if [ ! -x "$stage/blitz-$version/bin/blz" ] || [ "$compilers" -ne 1 ]; then
        rm -rf "$stage"
        die "$asset does not hold blitz-$version/bin/blz and one compiler, blitz-$version/build/blitzc"
    fi
    # A compiler that cannot start here is not installed: the $platform build
    # is linked against glibc, so a musl system or one with an older glibc
    # refuses it, and the message names why instead of a broken blz.
    if ! ran=$("$compiler" --version 2>&1); then
        rm -rf "$stage"
        die "the $platform compiler does not run on this machine: $ran. It is linked against glibc; on another C library, build it from blitz-$version-output.c with gcc: see $repo#install"
    fi
    # EVIDENCE(install-uninstall): the version goes under $prefix/share/blitz and the one link to $prefix/bin, so removing the two removes the install
    home="$share/$version"
    rm -rf "$home"
    mv "$stage/blitz-$version" "$home"
    rmdir "$stage"

    # The PATH link is the launcher's own `link`, so it is made one way.
    # EVIDENCE(install-uninstall): the link is made in $prefix/bin and nowhere else
    "$home/bin/blz" link "$prefix/bin" >/dev/null
    say "installed Blitz $version in $home"
    say "linked $prefix/bin/blz"
    case ":${PATH:-}:" in
        *":$prefix/bin:"*) ;;
        *) say "$prefix/bin is not on your PATH; add it (e.g. in ~/.profile):"
           say "    export PATH=\"$prefix/bin:\$PATH\"" ;;
    esac
    # The last check is a program, from its text to what it prints: the compiler, std/, lib/, the C compiler
    # and what `blz run` runs it with are all in it.
    # EVIDENCE(readme-install-platform): the installer says that run and test compile through gcc
    if ! command -v gcc >/dev/null 2>&1; then
        say "note: gcc is not on your PATH; blz run and blz test compile through it, so install it"
    else
        printf 'fn main()\n    println("ok")\nend\n' > "$tmp/check.blz"
        ran=$("$prefix/bin/blz" run "$tmp/check.blz" 2>&1) || true
        [ "$ran" = ok ] || die "Blitz $version is in $home, and does not run a program there. It printed: $ran"
        say "checked: it compiles and runs a program"
    fi

    "$prefix/bin/blz" --version
)

blitz_install "$@"
