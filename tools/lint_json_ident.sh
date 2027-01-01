#!/usr/bin/env bash
# Every JSON document Blitz writes names the tool and version that produced it.
#
# WHY THIS IS A BEHAVIOURAL GATE AND NOT A SOURCE SCAN. The obvious lint — grep
# the emitters for a `JSON_emitToolIdent()` call after every `print("{")` —
# cannot work, and the reason is worth writing down so nobody rebuilds it:
# Blitz's JSON protocol has no envelope TYPE. A top-level response and an array
# element are the same two characters in the source, and the two families share
# no field to key on (api mode's responses carry "success"; `graph query`'s
# per-verb objects carry "contracts", "callers", "id", "error" — measured, zero
# overlap). So "is this a response?" is not derivable from the source text, and
# any list of print sites is a list that a 21st site silently falls off.
#
# What IS derivable is the CLI surface: the set of commands that emit JSON is
# user-visible, documented, and changes rarely. So the gate runs each one and
# reads `.tool` off the OUTPUT. A new response shape that forgets the identity
# fails here even though it was never added to any list — which is the whole
# point, and is the property the source scan could not have promised.
#
# Adding a JSON-emitting command? Add a row to CASES. If you forget, this lint
# stays green and your command ships unnamed — that residual gap is real, and it
# is exactly one command wide instead of twenty print-sites wide.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export BLITZ_HOME="$REPO"
cd "$REPO" || exit 1
BLITZC="$REPO/build/blitzc"
[ -f "$REPO/build/blitzc.exe" ] && BLITZC="$REPO/build/blitzc.exe"
[ -x "$BLITZC" ] || { echo "✗ lint-json-ident: no compiler at $BLITZC" >&2; exit 1; }

command -v jq >/dev/null 2>&1 || { echo "✗ lint-json-ident: jq is required" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
VER=$("$BLITZC" --version 2>/dev/null | awk '{print $2}')
[ -n "$VER" ] || { echo "✗ lint-json-ident: could not read --version" >&2; exit 1; }

cat > "$TMP/ok.blz" <<'EOF'
fn helper(n: i64) -> i64
    return n + 1
end

fn main()
    println(helper(1))
end
EOF
# A file that PARSES but fails typecheck, so the error envelopes are exercised
# too — a response is a response whether or not the compile succeeded, and the
# failure paths are the ones an agent hits most.
cat > "$TMP/bad.blz" <<'EOF'
fn main()
    println(nosuchfunction(1))
end
EOF
cat > "$TMP/badverify.blz" <<'EOF'
machine Stuck
    state A
    state B
    on go: A -> B
end

fn main()
    println("x")
end
EOF

cat > "$TMP/contract.blz" <<'EOF'
fn safe_div(a: i64, b: i64) -> Result<i64>
    require b != 0
    ensure result >= 0
    return Ok(a / b)
end

fn main()
    const r = safe_div(10, 2)
    if r.ok println(r.value) end
end
EOF

fails=0
checked=0

# name | command...     (each must write ONE top-level JSON document to stdout)
check() {
    local name="$1"; shift
    local out rc
    out=$("$@" 2>/dev/null)
    rc=$?
    checked=$((checked+1))
    if [ -z "$out" ]; then
        echo "  ✗ $name: no output (rc=$rc)"; fails=$((fails+1)); return
    fi
    # Take the LAST line: some verbs print progress ahead of the document.
    local doc
    doc=$(printf '%s\n' "$out" | tail -1)
    if ! printf '%s' "$doc" | jq -e . >/dev/null 2>&1; then
        echo "  ✗ $name: output is not valid JSON"; fails=$((fails+1)); return
    fi
    # `version` is the compiler's, except for the ONE producer that answers
    # without a compiler: the launcher reporting it cannot find the binary. The
    # binary is what carries the version, so there null is the honest answer and
    # is REQUIRED rather than merely tolerated — check_bootstrap asserts it.
    local vexpr='.tool == "blitz" and .version == $v'
    if [ "${NULLVER:-0}" = "1" ]; then
        vexpr='.tool == "blitz" and .version == null'
    fi
    if ! printf '%s' "$doc" | jq -e --arg v "$VER" "$vexpr" >/dev/null 2>&1; then
        echo "  ✗ $name: missing or wrong .tool/.version — got $(printf '%s' "$doc" | jq -c '{tool, version}')"
        fails=$((fails+1)); return
    fi
    # No structural whitespace. `jq -c` is the reference compaction and preserves
    # key order, so "the document equals its own compaction" is a COMPLETE test:
    # one space after any `:` or `,` anywhere in any emitter fails it.
    #
    # This rides the same behavioural surface as the identity check above for the
    # reason that comment gives, and the reason is not theoretical here. The
    # change that introduced this gate began by compacting "the four files that
    # call the JSON helpers" — a derivable-looking scope that still missed five
    # more emitters (src/main.blz, src/fleet.blz, src/testgen.blz, and two in
    # blitz.sh) which hand-roll their JSON and never touch a helper. A source
    # scan keyed on the helpers would have called that tree clean. Running the
    # commands and reading their output is what found them.
    local compact
    compact=$(printf '%s' "$doc" | jq -c .)
    if [ "$doc" != "$compact" ]; then
        echo "  ✗ $name: output carries structural whitespace (emit \",\" and \":\", not \", \" and \": \")"
        fails=$((fails+1)); return
    fi
}

# A document from the launcher answering with NO compiler present: same identity
# contract, but `version` must be null (blz_json_error in blitz.sh).
check_bootstrap() { local n="$1"; shift; NULLVER=1 check "$n" "$@"; }

check "run --json (typecheck)"   "$BLITZC" run "$TMP/bad.blz" "$TMP/bad.c" --json
# The COMPILE-only path (no `run` verb) is where the launcher writes the success
# document; `blz run --json` executes the program instead, and the compiler
# binary itself is silent on a successful compile. Both facts predate this lint.
check "compile --json (ok)"      "$REPO/blitz.sh" "$TMP/ok.blz" --json
# `verify --json` writes one document whatever the outcome: the certificate on
# success, the error report on failure. Machine 'Stuck' trips V002 + V003.
check "verify --json (ok)"       "$BLITZC" verify "$TMP/contract.blz" --json
check "verify --json (fails)"    "$BLITZC" verify "$TMP/badverify.blz" --json
check "graph dump"               "$BLITZC" graph dump "$TMP/ok.blz"
check "graph query decl"         "$BLITZC" graph query "$TMP/ok.blz" decl helper
check "graph query contracts"    "$BLITZC" graph query "$TMP/ok.blz" contracts helper
check "graph query callers"      "$BLITZC" graph query "$TMP/ok.blz" callers helper
check "graph query calls"        "$BLITZC" graph query "$TMP/ok.blz" calls helper
check "graph query effects"      "$BLITZC" graph query "$TMP/ok.blz" effects helper
check "graph query body"         "$BLITZC" graph query "$TMP/ok.blz" body helper
check "graph query (bad verb)"   "$BLITZC" graph query "$TMP/ok.blz" nosuchverb helper
check "graph query (no decl)"    "$BLITZC" graph query "$TMP/ok.blz" decl nosuchdecl
check "graph patch --dry-run"    "$BLITZC" graph patch "$TMP/ok.blz" --dry-run
# The certificate commands (#164): the certificate itself, the diff (no
# decrease, a decrease, a side that cannot be read), and the spec lock's
# `pin` / `status` under --json, their refusals included.
"$BLITZC" cert "$TMP/contract.blz" > "$TMP/cert_a.json" 2>/dev/null
jq 'del(.contracts[0])' "$TMP/cert_a.json" > "$TMP/cert_b.json"
check "cert"                     "$BLITZC" cert "$TMP/contract.blz"
check "cert (does not typecheck)" "$BLITZC" cert "$TMP/bad.blz"
check "cert diff (no decrease)"  "$BLITZC" cert diff "$TMP/cert_a.json" "$TMP/cert_a.json"
check "cert diff (a decrease)"   "$BLITZC" cert diff "$TMP/cert_a.json" "$TMP/cert_b.json"
check "cert diff (missing file)" "$BLITZC" cert diff "$TMP/nosuch.json" "$TMP/cert_a.json"
check "spec pin --json"          "$BLITZC" spec pin "$TMP/contract.blz" fn:safe_div --json
check "spec pin --json (refused)" "$BLITZC" spec pin "$TMP/contract.blz" fn:main --json
check "spec status --json"       "$BLITZC" spec status "$TMP/contract.blz" --json
check "spec (bad verb) --json"   "$BLITZC" spec nosuch "$TMP/contract.blz" --json
# `mutate --json` (#163): the report, and its refusal. The results it
# saves go where this lint cleans up, not in the user's cache directory.
check "mutate --json"            env -C "$TMP" XDG_CACHE_HOME="$TMP/cache" "$BLITZC" mutate ok.blz --json
check "mutate --json (refused)"  env -C "$TMP" XDG_CACHE_HOME="$TMP/cache" "$BLITZC" mutate bad.blz --json
# Envelopes that shipped WITHOUT identity until 2026-08-17, each because no row
# here ran them. They are error and non-`success` shapes — the documents an agent
# meets when something already went wrong, which is the worst time to be handed
# an anonymous one.
check "verify --json (missing file)"  "$BLITZC" verify "$TMP/nosuch.blz" --json
check "no input file --json"          "$BLITZC" --json
check "testgen --json"                "$BLITZC" testgen "$TMP/contract.blz" "$TMP/gen.blz" --json
check "fleet (bad manifest)"          "$BLITZC" fleet "$TMP/nosuch.json"
# The launcher's own envelope, with BUILD_DIR deliberately empty: a copy of
# blitz.sh in a bare directory resolves BUILD_DIR next to itself, finds no
# compiler, and must still name the tool.
cp "$REPO/blitz.sh" "$TMP/blitz.sh"
mkdir -p "$TMP/tools" && cp "$REPO/tools/cflags.sh" "$REPO/tools/blz_emit.sh" "$REPO/tools/stop_chain.sh" "$TMP/tools/"   # sourced by the launcher
check_bootstrap "launcher (no compiler)" "$TMP/blitz.sh" graph dump "$TMP/ok.blz"

if [ "$fails" -ne 0 ]; then
    echo "✗ lint-json-ident: $fails of $checked JSON responses failed identity or compactness." >&2
    echo "  Every top-level response must open with JSON_emitToolIdent() (src/json_emit.blz)" >&2
    echo "  and must carry no structural whitespace — \",\" and \":\", never \", \" and \": \"." >&2
    exit 1
fi
echo "✅ json identity: $checked JSON responses name the tool and version, and are compact."
exit 0
