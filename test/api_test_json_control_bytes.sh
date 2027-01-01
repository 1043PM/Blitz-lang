#!/usr/bin/env bash
# `JSON_printEscaped` (src/json_emit.blz, #2008) must escape every RFC 8259 §7
# control byte (0x00..0x1f) and leave 0x7f (DEL) as-is. It hands its text to
# `JSON_appendEscaped` in std/json.blz; the bytes from 0x80 up are asked by
# api_test_json_any_bytes.sh.
#
#   1. Every byte 0x01..0x1f passed in a CLI flag to `blitzc run ... --json`
#      produces valid JSON with no raw byte < 0x20 and decodes back to chr(b).
#   2. Byte 0x7f passed the same way produces valid JSON with raw 0x7f intact
#      (not escaped to \u007f).
#   3. All 32 control bytes 0x00..0x1f (including NUL) plus 0x7f passed directly
#      to `JSON_printEscaped` escape 0x00..0x1f (\b, \f, \n, \r, \t, or \u00XX)
#      and pass 0x7f through as-is.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="${1:-$REPO/build/blitzc}"
case "$BLITZC" in /*) ;; *) BLITZC="$PWD/$BLITZC" ;; esac
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_json_ctrl.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && printf '%s\n' "$2"; exit 1; }

printf 'fn main()\n    println("x")\nend\n' > "$TMP/a.blz"

# 1 & 2. CLI path for every byte 0x01..0x1f and 0x7f (NUL cannot appear in argv).
python3 - "$BLITZC" "$TMP/a.blz" "$TMP/out.c" <<'PY' || exit 1
import json, subprocess, sys

blitzc, src, out_c = sys.argv[1], sys.argv[2], sys.argv[3]

for b in list(range(1, 32)) + [0x7f]:
    flag = f"--bo{chr(b)}g"
    # Pass raw byte via surrogateescape / bytes so subprocess sends the exact byte.
    flag_bytes = b"--bo" + bytes([b]) + b"g"
    proc = subprocess.run(
        [blitzc, b"run", src.encode(), out_c.encode(), flag_bytes, b"--json"],
        capture_output=True,
    )
    raw = proc.stdout
    line = raw.rstrip(b"\r\n")
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as e:
        print(f"FAIL: byte 0x{b:02x}: stdout not UTF-8: {e}", file=sys.stderr)
        sys.exit(1)
    try:
        doc = json.loads(text)
    except json.JSONDecodeError as e:
        print(f"FAIL: byte 0x{b:02x}: invalid JSON: {e}\n{text!r}", file=sys.stderr)
        sys.exit(1)
    if b < 0x20:
        if bytes([b]) in line:
            print(f"FAIL: byte 0x{b:02x}: emitted raw in JSON: {line!r}", file=sys.stderr)
            sys.exit(1)
    else:
        if b"\x7f" not in raw:
            print(f"FAIL: byte 0x7f: expected raw DEL byte in JSON, got {raw!r}", file=sys.stderr)
            sys.exit(1)
        if b"\\u007f" in raw.lower():
            print(f"FAIL: byte 0x7f: DEL should pass through as-is, got {raw!r}", file=sys.stderr)
            sys.exit(1)
    msg = doc.get("error", {}).get("message", "")
    if chr(b) not in msg:
        print(f"FAIL: byte 0x{b:02x}: decoded message lost byte: {msg!r}", file=sys.stderr)
        sys.exit(1)
PY

# 3. Direct JSON_printEscaped probe covering 0x00..0x1f (including NUL) and 0x7f.
# JSON_printEscaped is private to module `src`, so slice its exact definition
# out of src/json_emit.blz into $TMP/je.blz.
{ echo 'import "std/json.blz"'; sed -n '/^fn JSON_printEscaped/,/^end$/p' "$REPO/src/json_emit.blz"; } > "$TMP/je.blz"
grep -q '^fn JSON_printEscaped' "$TMP/je.blz" || fail "could not extract JSON_printEscaped from src/json_emit.blz"
cat > "$TMP/probe.blz" <<'EOF'
import "je.blz"

fn main()
    mut sb = StringBuilder.new(ambient, 64)
    for b in 0 .. 32
        sb.appendChar(wrapping(b))
    end
    sb.appendChar(127)
    const s: string = sb.build()
    print("\"")
    JSON_printEscaped(s)
    println("\"")
end
EOF
if ! (cd "$TMP" && "$BLITZC" probe.blz "$TMP/probe.c" > "$TMP/compile.log" 2>&1); then
    fail "probe compile failed" "$(cat "$TMP/compile.log")"
fi
if ! gcc $BLZ_CSEM $BLZ_CSIZE -I "$REPO/lib" "$TMP/probe.c" -o "$TMP/probe.bin" -O0 -lm -w > "$TMP/gcc.log" 2>&1; then
    fail "probe gcc failed" "$(cat "$TMP/gcc.log")"
fi
"$TMP/probe.bin" > "$TMP/probe.out" 2> "$TMP/probe.err" || fail "probe run failed" "$(cat "$TMP/probe.err")"

python3 - "$TMP/probe.out" <<'PY' || exit 1
import json, sys

raw = open(sys.argv[1], "rb").read()
line = raw.rstrip(b"\r\n")
# Every byte 0x00..0x1f must be escaped (never appear raw).
for b in range(0x20):
    if bytes([b]) in line:
        print(f"FAIL: direct probe emitted raw control byte 0x{b:02x}: {line!r}", file=sys.stderr)
        sys.exit(1)
# 0x7f must appear raw as-is (not \u007f).
if b"\x7f" not in line:
    print(f"FAIL: direct probe dropped or escaped 0x7f: {line!r}", file=sys.stderr)
    sys.exit(1)
if b"\\u007f" in line.lower():
    print(f"FAIL: direct probe escaped 0x7f as \\u007f: {line!r}", file=sys.stderr)
    sys.exit(1)
text = line.decode("utf-8")
val = json.loads(text)
expected = "".join(chr(b) for b in list(range(32)) + [127])
if val != expected:
    print(f"FAIL: direct probe round-trip mismatch:\n  got:  {val!r}\n  want: {expected!r}", file=sys.stderr)
    sys.exit(1)
# Verify canonical short escapes and lowercase \u00XX.
want_literal = (
    '"'
    + "\\u0000\\u0001\\u0002\\u0003\\u0004\\u0005\\u0006\\u0007"
    + "\\b\\t\\n\\u000b\\f\\r\\u000e\\u000f"
    + "\\u0010\\u0011\\u0012\\u0013\\u0014\\u0015\\u0016\\u0017"
    + "\\u0018\\u0019\\u001a\\u001b\\u001c\\u001d\\u001e\\u001f"
    + "\x7f"
    + '"'
)
if text != want_literal:
    print(f"FAIL: unexpected escape spelling:\n  got:  {text!r}\n  want: {want_literal!r}", file=sys.stderr)
    sys.exit(1)
PY

# 4. Input paths containing a control byte (0x01), a quote ("), and a backslash (\)
#    must be escaped in src/main.blz's JSON IOError envelopes across run, verify,
#    testgen, and doc --json (including refusing to write output over input).
python3 - "$BLITZC" "$TMP" <<'PY' || exit 1
import json, os, subprocess, sys

blitzc, tmp = sys.argv[1], sys.argv[2]

weird_missing = os.path.join(tmp, 'no\x01q"\\x.blz')
out_c = os.path.join(tmp, "out.c")
cases = [
    ("run", [blitzc, b"run", os.fsencode(weird_missing), os.fsencode(out_c), b"--json"]),
    ("verify", [blitzc, b"verify", os.fsencode(weird_missing), b"--json"]),
    ("testgen", [blitzc, b"testgen", os.fsencode(weird_missing), os.fsencode(out_c), b"--json"]),
    ("doc", [blitzc, b"doc", os.fsencode(weird_missing), b"--json"]),
]
for label, argv in cases:
    proc = subprocess.run(argv, capture_output=True)
    if proc.returncode == 0:
        print(f"FAIL: missing path ({label}) exited 0", file=sys.stderr)
        sys.exit(1)
    raw = proc.stdout
    line = raw.rstrip(b"\r\n")
    if b"\x01" in line:
        print(f"FAIL: missing path ({label}) emitted raw 0x01: {line!r}", file=sys.stderr)
        sys.exit(1)
    doc = json.loads(raw.decode("utf-8"))
    msg = doc.get("error", {}).get("message", "")
    if doc.get("success") is not False or weird_missing not in msg:
        print(f"FAIL: missing path ({label}) bad message: {doc!r}", file=sys.stderr)
        sys.exit(1)

weird_existing = os.path.join(tmp, 'q"\\x.blz')
with open(weird_existing, "wb") as fh:
    fh.write(b"fn main()\nend\n")
proc = subprocess.run(
    [blitzc, b"run", os.fsencode(weird_existing), os.fsencode(weird_existing), b"--json"],
    capture_output=True,
)
if proc.returncode == 0:
    print("FAIL: overwrite-input exited 0", file=sys.stderr)
    sys.exit(1)
doc = json.loads(proc.stdout.decode("utf-8"))
msg = doc.get("error", {}).get("message", "")
if doc.get("success") is not False or "refusing to write output over input" not in msg or weird_existing not in msg:
    print(f"FAIL: overwrite-input bad message: {doc!r}", file=sys.stderr)
    sys.exit(1)
PY

echo "json control bytes: 0x00..0x1f escaped, 0x7f passed through as-is, input_file escaped in IOError envelopes — ok"
exit 0
