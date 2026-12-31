#!/usr/bin/env bash
# Every row of the verification certificate names the file that declares it,
# and each machine verdict is named for the property that held.
#
# Machine and composition rows carried `"file":""` (both record sites passed an
# empty string) and contract rows carried no file at all, so a program's own
# contracts could not be told from the prelude's — `fn main() println("hi") end`
# certified 22 clauses of std/vec.blz and std/hashmap.blz with nothing to say
# so. Each row now carries its file: the path as the program spelled it, or the
# `std/<module>.blz` spelling for a std/ file, which is the same on every
# machine whatever directory std/ was found in. The deadlock verdict is
# `deadlock_free`, like `reachability` and `termination` a property that held;
# it was `deadlocks: true`, which reads as "it deadlocks".
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_cert_files.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
cd "$TMP" || exit 1
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

mkdir -p lib
cat > lib/door.blz <<'EOF'
pub machine Door
    state Closed
    state Open
    state Off terminal
    on open: Closed -> Open
    on close: Open -> Closed
    on shutdown: Closed | Open -> Off
end

pub fn clamp_pos(n: i64) -> i64
    require n > -100
    ensure result >= 0
    if n < 0 return 0 end
    return n
end
EOF
cat > app.blz <<'EOF'
import "lib/door.blz"

machine Lamp
    state Off
    state On
    state Dead terminal
    on flip: Off -> On
    on flop: On -> Off
    on die: Off | On -> Dead
end

fn twice(n: i64) -> i64
    require n >= 0
    ensure result >= n
    return n + n
end

fn main()
    mut arena = Arena.new(1024)
    defer arena.destroy()
    mut v: Vec<i64> = Vec.new(&arena, 2)
    v.push(twice(clamp_pos(3)))
    mut d = Door { state: Door.Closed }
    d.open()?
    println(v[0])
end
EOF

for how in verify full; do
    if [ "$how" = verify ]; then
        OUT="$("$BLITZC" verify app.blz --json 2>/dev/null)"
    else
        OUT="$(printf '{"mode": "full", "source": "app.blz"}\n' | "$BLITZC" api 2>/dev/null)"
    fi
    jq -e '.success == true' <<< "$OUT" >/dev/null 2>&1 || fail "$how: the program did not certify" "$OUT"
    jq -e '[.certificate.verification.state_machines[] | {name, file}] | sort_by(.name)
           == [{"name":"Door","file":"lib/door.blz"},{"name":"Lamp","file":"app.blz"}]' \
        <<< "$OUT" >/dev/null 2>&1 || fail "$how: a machine row does not name its file" "$OUT"
    jq -e 'all(.certificate.verification.state_machines[]; .deadlock_free == true and (has("deadlocks") | not))' \
        <<< "$OUT" >/dev/null 2>&1 || fail "$how: the deadlock verdict is not deadlock_free" "$OUT"
    jq -e '[.certificate.contracts[] | select(.fn == "twice") | .file] | unique == ["app.blz"]' \
        <<< "$OUT" >/dev/null 2>&1 || fail "$how: the program's own contract rows do not name app.blz" "$OUT"
    jq -e '[.certificate.contracts[] | select(.fn == "clamp_pos") | .file] | unique == ["lib/door.blz"]' \
        <<< "$OUT" >/dev/null 2>&1 || fail "$how: an imported file's contract rows do not name it" "$OUT"
    # The prelude's rows stay (the program runs those checks) and are attributed
    # to their std/ module: never to the program, never by an absolute path.
    jq -e '[.certificate.contracts[] | select(.fn == "Vec_push") | .file] | unique == ["std/vec.blz"]' \
        <<< "$OUT" >/dev/null 2>&1 || fail "$how: a prelude contract row is not attributed to std/vec.blz" "$OUT"
    jq -e 'all(.certificate.contracts[]; (.file | length) > 0 and (.file | startswith("/") | not))' \
        <<< "$OUT" >/dev/null 2>&1 || fail "$how: a contract row has an empty or absolute file" "$OUT"
done

echo "ok: every certificate row names its file; the deadlock verdict names the property"
