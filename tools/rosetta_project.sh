# shellcheck shell=bash
# rosetta_project — how a PROJECT entry of rosetta/ (one with a blitz.toml and
# packages/<name>/) becomes a directory its main.blz compiles in.
#
#   rosetta_project <entry-dir> <work-dir> <blitz-home>
#
# Each packages/<name>/ is built into a throwaway file:// registry under
# <work-dir>/registry, the entry is copied to <work-dir>/proj, its [registry]
# mirror is pointed at that registry and `blz install` runs for real. On success
# <work-dir>/proj is the project, installed; on failure the status is non-zero
# and <work-dir>/install.log says why.
#
# The one harness-side rewrite, and it is to the mirror URL only: a file:// URL
# must be absolute and the corpus cannot know where it is checked out.
#
# One definition, sourced by every tool that builds the corpus — the rosetta
# gate (tools/rosetta.sh) and the emission record (tools/emission_record.sh) —
# so the two cannot build a project entry two different ways.
# EVIDENCE(ros-project-files): each packages/<name>/ of the entry is what is built and installed
# EVIDENCE(ros-project): a file:// registry is built from packages/, a scratch copy points at it and `blz install` runs
rosetta_project() {
    local dir="$1" w="$2" home="$3"
    local proj="$w/proj" reg="$w/registry" p pname pver
    rm -rf "$proj" "$reg"
    cp -r "$dir" "$proj"
    rm -rf "$proj/.blitz" "$proj/blitz.lock"
    for p in "$dir"/packages/*/; do
        [ -f "$p/blitz.toml" ] || continue
        pname=$(awk -F '"' '/^name = "/ { print $2; exit }' "$p/blitz.toml")
        pver=$(awk -F '"' '/^version = "/ { print $2; exit }' "$p/blitz.toml")
        mkdir -p "$reg/$pname/$pver"
        cp "$p/blitz.toml" "$reg/$pname/$pver/blitz.toml"
        tar -czf "$reg/$pname/$pver/$pname-$pver.tar.gz" -C "$p" .
    done
    # Point the mirror at the scratch registry; nothing else in the manifest moves.
    awk -v url="file://$reg" '
        /^\[registry\]/ { print; print "mirrors = [\"" url "\"]"; skip=1; next }
        /^\[/ { skip=0 }
        skip && /^mirrors[[:space:]]*=/ { next }
        { print }' "$dir/blitz.toml" > "$proj/blitz.toml"
    (cd "$proj" && "$home/blitz.sh" install) > "$w/install.log" 2>&1
}
