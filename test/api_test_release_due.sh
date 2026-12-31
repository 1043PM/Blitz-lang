#!/usr/bin/env bash
# Which version the Release workflow finds due: the step "The version due, if any"
# of .github/workflows/release.yml, run as it stands over a repository of its own.
# A push to master tags and releases a version that has no tag; one that is tagged
# and has no release is tried again only by hand, because its tree is the same.
set -euo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
REPO="$(pwd)"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/blitz_release_due.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
FAILED=0

awk '/^        id: due$/ { on = 1 } on && /^        run: \|$/ { body = 1; next }
     body && /^ *[^ ]/ && !/^          / { exit } body { print substr($0, 11) }' \
    "$REPO/.github/workflows/release.yml" > "$TMP/due.sh"
grep -q 'GITHUB_OUTPUT' "$TMP/due.sh" || { echo "FAIL: release.yml has no step with 'id: due' that gives an output"; exit 1; }

mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'G'
#!/usr/bin/env bash
[ "$1 $2" = "release view" ] && grep -qxF "$3" "$RELEASED"
G
chmod +x "$TMP/bin/gh"

# row <name> <version> <frozen|open> <tags> <released> <event> <ref type> <ref name> <tag given by hand> <due> <text>
row() {
    local name="$1" ver="$2" line="$3" tags="$4" event="$6" type="$7" ref="$8" hand="$9" want="${10}" text="${11}" d="$TMP/r" out rc=0 got t
    rm -rf "$d" "$TMP/remote"; git init -q --bare "$TMP/remote"; git init -q "$d"; cd "$d"
    git config user.name t; git config user.email t@example.invalid; git remote add origin "$TMP/remote"
    mkdir -p src tools
    printf 'fn Blitz_version() -> string\n    return "%s"\nend\n' "$ver" > src/pkg.blz
    printf '#!/bin/sh\necho "the line is %s"\n[ %s = frozen ]\n' "$line" "$line" > tools/std_surface.sh
    chmod +x tools/std_surface.sh
    git add .; git commit -q -m one
    for t in $tags; do git tag "$t"; done
    printf '%s\n' "$5" > "$TMP/released"; : > "$TMP/output"
    out=$(env PATH="$TMP/bin:$PATH" RELEASED="$TMP/released" GITHUB_OUTPUT="$TMP/output" GITHUB_EVENT_NAME="$event" \
        GITHUB_REF_TYPE="$type" GITHUB_REF_NAME="$ref" INPUT_TAG="$hand" bash "$TMP/due.sh" 2>&1) || rc=$?
    got=$(sed -n 's/^tag=//p' "$TMP/output")
    [ "$rc" = 0 ] && [ "$got" = "$want" ] || { echo "FAIL: $name: exit $rc, due '$got', not '$want': $out"; FAILED=1; }
    case "$out" in *"$text"*) ;; *) echo "FAIL: $name: no '$text' in: $out"; FAILED=1 ;; esac
    PUSHED=$(git -C "$TMP/remote" tag)
}
#   name                                  version line   tags    released event             type   name    by hand due     text
row "a push that moves the version"       0.2.1   frozen v0.2.0  v0.2.0   push              branch master  ""      v0.2.1  "Tagged v0.2.1"
[ "$PUSHED" = v0.2.1 ] || { echo "FAIL: the new tag is not on the remote: '$PUSHED'"; FAILED=1; }
row "a push, the version released"        0.2.0   frozen v0.2.0  v0.2.0   push              branch master  ""      ""      "is released"
row "a push, the tag without a release"   0.2.0   frozen v0.2.0  none     push              branch master  ""      ""      "by hand with the tag, or move the version"
row "a push, the line not frozen"         0.3.0   open   v0.2.0  v0.2.0   push              branch master  ""      ""      "Nothing due: the line is open"
row "a tag pushed by hand"                0.2.0   frozen v0.2.0  none     push              tag    v0.2.0  ""      v0.2.0  "releasing it"
row "by hand, the tag without a release"  0.3.0   open   v0.2.0  none     workflow_dispatch branch master  v0.2.0  v0.2.0  "releasing it"
row "by hand, no tag given"               0.2.0   frozen v0.2.0  none     workflow_dispatch branch master  ""      v0.2.0  "releasing it"
[ "$FAILED" = 0 ] || exit 1
echo "PASS"
