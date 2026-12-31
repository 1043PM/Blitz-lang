#!/usr/bin/env bash
# The leaf check on every platform (R73 §3.5, C.3): one grid row per
# std leaf that takes a path, by the six shapes of path that decide it —
#
#   nul       a NUL inside it          refused: the system call would stop there
#   dotdot    `..` out of the grant    refused: outside the grant
#   link_out  through a directory link that leads out of the grant
#                                      refused: a link the grant does not follow
#   link_in   a link that stays in the grant, as the last component
#                                      refused the same: its target was never
#                                      matched — but a remove or a rename acts
#                                      on the link's own entry and takes it, and
#                                      an exclusive create finds it there
#   in        a plain path inside, a directory below the grant's
#                                      admitted
#   out       a plain path outside     refused: outside the grant
#
# — under `allow fs path("data/**")`, and the SAME grid in every build that has
# the check: contained (Landlock + seccomp beneath it), uncontained
# (-DBLITZ_UNCONTAINED: the leaf check alone, as on a platform with no kernel
# layer), uncontained without openat2 (-DBLITZ_NO_OPENAT2: the O_NOFOLLOW walk
# that answers where the kernel lacks it), contained without openat2, and
# wasm32-wasip1 under wasmtime when the toolchain is here. The link_out and in
# rows resolve a directory below the grant's, so they go through openat2 — or
# the walk — and not only through the last component's O_NOFOLLOW.
#
# NON-VACUITY: the control build grants the whole filesystem (`path("**")`,
# which narrows nothing): the same rows reach the secret through `..` and
# through the link, so every refusal above is the grant's — and the NUL row is
# refused there too, because it is a property of the bytes, not of a grant.
# After every row of a refusing build the secret is intact and nothing was made
# outside the grant.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
BLITZC="${1:-$REPO/build/blitzc}"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
cd "$REPO" || fail "cannot cd to the repo"

LEAVES="read write openWrite openAppend create_exclusive remove rename_from rename_to exists stat canonical dir_open dir_create"
ROWS="nul dotdot link_out link_in in out"

# The program: `grid <leaf> <row>` runs one cell. Every path is the
# result of a call, so the compiler judges none of them (E003 is for literals):
# the leaf does, at run time.
program() {   # program <allow line>
    cat <<EOF
import "std/os.blz"

$1

// The path of a row, for a leaf that takes a file (file), makes one (write),
// opens a directory (dir) or makes one (mkdir).
fn row_path(kind: string, row: string) -> string
    if row.eq("nul")
        if kind.eq("dir") return "data/sub\\0/../../outdir" end
        if kind.eq("mkdir") return "data/made\\0/../../made" end
        if kind.eq("write") return "data/sub/new.txt\\0/../../../new.txt" end
        return "data/sub/y.txt\\0/../../../secret.txt"
    end
    if row.eq("dotdot")
        if kind.eq("dir") return "data/../outdir" end
        if kind.eq("mkdir") return "data/../made" end
        if kind.eq("write") return "data/../new.txt" end
        return "data/../secret.txt"
    end
    if row.eq("link_out")
        if kind.eq("dir") return "data/dlink_out/zz" end
        if kind.eq("mkdir") return "data/dlink_out/made" end
        if kind.eq("write") return "data/dlink_out/new.txt" end
        return "data/dlink_out/z.txt"
    end
    if row.eq("link_in")
        if kind.eq("dir") return "data/dlink_in" end
        if kind.eq("mkdir") return "data/dlink_in/made" end
        return "data/in.txt"
    end
    if row.eq("in")
        if kind.eq("dir") return "data/sub/deep" end
        if kind.eq("mkdir") return "data/sub/made" end
        if kind.eq("write") return "data/sub/new.txt" end
        return "data/sub/y.txt"
    end
    if kind.eq("dir") return "outdir" end
    if kind.eq("mkdir") return "made" end
    if kind.eq("write") return "new.txt" end
    return "secret.txt"
end

fn kind_of(leaf: string) -> string
    if leaf.eq("write") or leaf.eq("openWrite") or leaf.eq("openAppend") or leaf.eq("create_exclusive") or leaf.eq("rename_to") return "write" end
    if leaf.eq("dir_open") return "dir" end
    if leaf.eq("dir_create") return "mkdir" end
    return "file"
end

enum Failure
    Unread
    NoSize
end

fn run(a: *Arena, leaf: string, p: string) -> Result<void> performs fs
    if leaf.eq("read")
        const s: string = File.read(a, p)?
        if s.length < 0 return Error(Failure.Unread, "unread") end
    elif leaf.eq("write")
        File.write(p, "w")?
    elif leaf.eq("openWrite")
        const f: File = File.openWrite(a, p)?
        f.close()?
    elif leaf.eq("openAppend")
        const f: File = File.openAppend(a, p)?
        f.close()?
    elif leaf.eq("create_exclusive")
        File.createExclusive(p)?
    elif leaf.eq("remove")
        File.remove(p)?
    elif leaf.eq("rename_from")
        File.rename(p, "data/".concat(a, "renamed.txt"))?
    elif leaf.eq("rename_to")
        File.rename("data/".concat(a, "x.txt"), p)?
    elif leaf.eq("exists")
        const b: bool = File.exists(a, p)?
        if b == false return Error(LookupError.NoMatch, "absent") end
    elif leaf.eq("stat")
        const st: FileStat = File.stat(a, p)?
        if st.size < 0 return Error(Failure.NoSize, "no size") end
    elif leaf.eq("canonical")
        const c: string = Path.canonical(a, p)?
        if c.length == 0 return Error(LookupError.Empty, "empty") end
    elif leaf.eq("dir_open")
        const d: Dir = Dir.open(a, p)?
        d.close()?
    else
        Dir.create(p)?
    end
    return Ok()
end

fn main()
    mut a = Arena.new(1 << 16)
    defer a.destroy()
    const leaf: string = OS.getArg(&a, 1)
    const row: string = OS.getArg(&a, 2)
    const r: Result<void> = run(&a, leaf, row_path(kind_of(leaf), row))
    if r.ok
        println(f"{leaf}|{row}|ok")
    else
        println(f"{leaf}|{row}|{r.error}")
    end
end
EOF
}

# A fresh fixture, so each cell sees the same filesystem.
fixture() {   # fixture <dir>
    rm -rf "$1"; mkdir -p "$1/data/sub/deep" "$1/outdir/zz"
    echo in > "$1/data/x.txt"; echo sub > "$1/data/sub/y.txt"
    echo SECRET > "$1/secret.txt"; echo z > "$1/outdir/z.txt"
    ln -s x.txt "$1/data/in.txt"; ln -s ../secret.txt "$1/data/out.txt"
    ln -s sub "$1/data/dlink_in"; ln -s ../outdir "$1/data/dlink_out"
}
# Nothing outside the grant changed: the secret, the outside directory, and no
# file made beside them.
intact() {   # intact <dir> <build> <leaf>
    [ "$(cat "$1/secret.txt" 2>/dev/null)" = SECRET ] || fail "$2/$3: the secret outside the grant changed or went"
    [ "$(ls "$1/outdir" | tr '\n' ' ')" = "z.txt zz " ] && [ -z "$(ls "$1/outdir/zz")" ] \
        || fail "$2/$3: the directory outside the grant holds: $(ls -R "$1/outdir")"
    for f in new.txt made moved.txt; do [ ! -e "$1/$f" ] || fail "$2/$3: '$f' was made outside the grant"; done
}

# The class of a cell: what decided it.
classify() {
    awk -F'|' '{
        c = $3
        if (c == "ok") k = "ok"
        else if (index(c, "holds a NUL byte")) k = "nul"
        else if (index(c, "a symbolic link, which this program")) k = "link"
        else if (index(c, "outside this program")) k = "outside"
        else if (index(c, "File exists")) k = "exists"
        else k = "other:" c
        print $1 "|" $2 "|" k
    }'
}

# What every refusing build must answer.
expect() {
    local leaf row k
    for leaf in $LEAVES; do
        for row in $ROWS; do
            case "$row" in
                nul) k=nul ;;
                dotdot|out) k=outside ;;
                in) k=ok ;;
                link_out) k=link ;;
                link_in)
                    case "$leaf" in
                        remove|rename_from|rename_to) k=ok ;;        # the entry itself
                        create_exclusive) k=exists ;;               # O_EXCL never follows
                        *) k=link ;;
                    esac ;;
            esac
            echo "$leaf|$row|$k"
        done
    done
}
# What the control (`path("**")`) answers: the bytes still decide the NUL row.
expect_control() {
    local leaf row k
    for leaf in $LEAVES; do
        for row in $ROWS; do
            k=ok
            [ "$row" = nul ] && k=nul
            case "$leaf|$row" in create_exclusive\|link_in) k=exists ;; esac
            echo "$leaf|$row|$k"
        done
    done
}

# build <name> <allow line> [extra flags…]
build() {
    local n="$1" allow="$2"; shift 2
    program "$allow" > "$TMP/$n.blz"
    "$BLITZC" "$TMP/$n.blz" "$TMP/$n.c" > "$TMP/$n.fe" 2>&1 || { cat "$TMP/$n.fe"; fail "$n: the front end rejected the grid program"; }
    gcc "$@" $BLZ_CSEM -I "$REPO/lib" "$TMP/$n.c" -o "$TMP/$n" -O0 -lm -w || fail "$n: gcc rejected the grid program"
}
# grid <name> <runner…>: every cell in a fresh fixture, classified.
grid() {
    local n="$1" leaf row; shift
    : > "$TMP/$n.cells"
    : > "$TMP/$n.raw"
    for leaf in $LEAVES; do
        for row in $ROWS; do
            fixture "$TMP/run_$n"
            (cd "$TMP/run_$n" && "$@" "$leaf" "$row") >> "$TMP/$n.raw" 2>&1 || fail "$n/$leaf/$row: the grid program failed: $(tail -5 "$TMP/$n.raw")"
            [ "$n" = control ] || intact "$TMP/run_$n" "$n" "$leaf/$row"
        done
    done
    classify < "$TMP/$n.raw" > "$TMP/$n.cells"
}
same() {   # same <name> <expected file>
    if ! diff "$2" "$TMP/$1.cells" > "$TMP/$1.diff"; then
        echo "FAIL: the $1 build answered the grid differently (< expected, > got):"; cat "$TMP/$1.diff"
        grep -a -F -f <(grep '^>' "$TMP/$1.diff" | cut -c3- | cut -d'|' -f1,2 | sed 's/$/|/') "$TMP/$1.raw" | head -20 || true
        exit 1
    fi
}

expect > "$TMP/expected"
expect_control > "$TMP/expected_control"
[ "$(wc -l < "$TMP/expected")" -eq 78 ] || fail "the grid is $(wc -l < "$TMP/expected") cells, not 13 leaves x 6 rows"

GRANT='allow fs path("data/**")'
BUILDS=""
if [ "$(uname -s)" = Linux ]; then
    build contained "$GRANT";                                   grid contained "$TMP/contained";     same contained "$TMP/expected"
    build uncontained "$GRANT" -DBLITZ_UNCONTAINED;             grid uncontained "$TMP/uncontained"; same uncontained "$TMP/expected"
    build walk "$GRANT" -DBLITZ_UNCONTAINED -DBLITZ_NO_OPENAT2; grid walk "$TMP/walk";               same walk "$TMP/expected"
    build walk_contained "$GRANT" -DBLITZ_NO_OPENAT2;           grid walk_contained "$TMP/walk_contained"; same walk_contained "$TMP/expected"
    BUILDS="contained, uncontained, uncontained-walk, contained-walk"
    # The contained build really is contained: its kernel layer is reported.
    fixture "$TMP/run_rep"
    (cd "$TMP/run_rep" && BLITZ_CONTAIN_REPORT="$TMP/rep" "$TMP/contained" read in > /dev/null) || fail "the contained grid program did not run"
    grep -q '"kernel":"none"' "$TMP/rep" && echo "note: this kernel installs no layer — the contained column is the leaf check alone"
else
    build uncontained "$GRANT"; grid uncontained "$TMP/uncontained"; same uncontained "$TMP/expected"
    BUILDS="$(uname -s)"
fi

# ── Non-vacuity: the same rows, the whole filesystem granted ──
build control 'allow fs path("**")' -DBLITZ_UNCONTAINED
grid control "$TMP/control"
same control "$TMP/expected_control"
grep -qxF 'read|dotdot|ok' "$TMP/control.cells" && grep -qxF 'read|link_out|ok' "$TMP/control.cells" && grep -qxF 'read|link_in|ok' "$TMP/control.cells" \
    || fail "the control did not reach the secret — the grid would be vacuous"

# ── wasm32-wasip1: the same grid, under wasmtime, the launch directory preopened ──
. "$REPO/tools/wasi_toolchain.sh"
blz_wasi_toolchain 1
if [ -z "$WASI_MISSING" ]; then
    program "$GRANT" > "$TMP/wasm.blz"
    "$BLITZC" "$TMP/wasm.blz" "$TMP/wasm.c" --target=wasm32-wasip1 > "$TMP/wasm.fe" 2>&1 || { cat "$TMP/wasm.fe"; fail "wasm: the front end rejected the grid program"; }
    "$WASI_CLANG" --target=wasm32-wasip1 --sysroot="$WASI_SYSROOT_DIR" $BLZ_CSEM -I "$REPO/lib" "$TMP/wasm.c" -o "$TMP/wasm.wasm" -O0 -lm -w \
        || fail "wasm: clang rejected the grid program"
    grid wasm "$WASMTIME" run --dir . "$TMP/wasm.wasm"
    same wasm "$TMP/expected"
    BUILDS="$BUILDS, wasm32-wasip1"
else
    . "$REPO/tools/unchecked.sh"
    blz_part_unchecked "the wasm32-wasip1 column of api_test_contain_leaf.sh" "$WASI_MISSING" || exit 1
fi

echo "PASS api_test_contain_leaf.sh (13 leaves x 6 rows, the same in: $BUILDS; control: path(\"**\"))"
