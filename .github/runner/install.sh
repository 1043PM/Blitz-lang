#!/bin/bash
# Installs the self-hosted runner on this machine, for this user: downloads
# the official runner release and checks its SHA-256, builds the runner image,
# copies the host loop and installs the systemd user unit. Re-running it
# rebuilds the image and restarts the service. Needs docker usable without
# sudo and a `gh` login that may create registration tokens for the
# repository (an admin of it). Never writes the token anywhere.
#
# Usage: .github/runner/install.sh [--no-start]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
version=$(sed -nE 's/^ARG RUNNER_VERSION=(.*)/\1/p' "$here/Dockerfile")
sha=$(sed -nE 's/^ARG RUNNER_SHA256=(.*)/\1/p' "$here/Dockerfile")
home=${BLITZ_RUNNER_HOME:-$HOME/actions-runner}
tarball="actions-runner-linux-x64-$version.tar.gz"

mkdir -p "$home/dl" "$home/image"
if ! echo "$sha  $home/dl/$tarball" | sha256sum -c --status - 2>/dev/null; then
    curl -fsSL -o "$home/dl/$tarball" "https://github.com/actions/runner/releases/download/v$version/$tarball"
fi
echo "$sha  $home/dl/$tarball" | sha256sum -c -

cp "$here/Dockerfile" "$here/entrypoint.sh" "$home/image/"
ln -f "$home/dl/$tarball" "$home/image/$tarball" 2>/dev/null || cp "$home/dl/$tarball" "$home/image/$tarball"
# The image is built untagged and checked by its id: the runner starts every job
# from blitz-runner:$version (host-loop.sh), so that tag moves only to an image
# that holds every program the jobs invoke (or that their own apt-get install
# provides). An image that fails the check installs nothing, and the next job
# still runs on the image that passed.
candidate=$(docker build -q "$home/image")
"$here/check_image.sh" --record "$here/image_programs.txt" "$candidate"
docker tag "$candidate" "blitz-runner:$version"

install -m 0644 "$here/seccomp.json" "$home/seccomp.json"
install -m 0755 "$here/host-loop.sh" "$home/host-loop.sh"
mkdir -p "$HOME/.config/systemd/user"
sed -e "s|@HOME@|$home|g" -e "s|@IMAGE@|blitz-runner:$version|g" "$here/blitz-runner.service" \
    > "$HOME/.config/systemd/user/blitz-runner.service"
systemctl --user daemon-reload
systemctl --user enable blitz-runner.service >/dev/null
if [ "${1:-}" != --no-start ]; then
    systemctl --user restart blitz-runner.service
    echo "blitz-runner.service started; journalctl --user -u blitz-runner -f"
fi
grep -q 'Linger=yes' <<<"$(loginctl show-user "$USER" -p Linger)" \
    || echo "note: lingering is off, so the runner stops at logout: sudo loginctl enable-linger $USER"
