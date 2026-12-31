#!/usr/bin/env bash
# A clause that builds an Error with a kind reads as its author wrote it, in the
# certificate and in the report of a stop: the compiler gives `Error(k)` a text and
# `Error(e)` a kind as operands of their own, which no source has, and a template
# with no instance keeps the operands it was written with.
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:?usage: api_test_contract_error_kind.sh <blitzc>}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP" || exit 1
export BLITZ_HOME="$REPO"
fail() { echo "FAIL: $*"; exit 1; }

cat > c.blz <<'BLZ'
enum LoadKind
    Missing
    Denied
end

fn failed(r: Result<i64>) -> bool
    return r.ok == false
end

generic fn never_called<K>(k: K) -> i64
    require failed(Error(k, "template"))
    return 1
end

fn called(k: LoadKind) -> i64
    require failed(Error(k)) and failed(Error(LoadKind.Denied, "x"))
    return 1
end

fn main()
    println(called(LoadKind.Missing))
end
BLZ
OUT=$("$BLITZC" cert c.blz) || fail "cert: $OUT"
for want in 'failed(Error(k, \"template\"))' 'failed(Error(k)) and failed(Error(LoadKind.Denied, \"x\"))'; do
    grep -qF -- "\"predicate\":\"$want\"" <<< "$OUT" || fail "no predicate \`$want\` in the certificate: $(grep -o '"predicate":"failed[^,]*' <<< "$OUT")"
done
echo "contract error kind: ok"
