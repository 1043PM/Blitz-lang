#!/usr/bin/env bash
# Every runtime function that reads a string's bytes checks its generation
# first (#794: File.writeStr wrote a stale string's bytes and ran on). The
# grid: one row per `string` parameter of every std/ FFI leaf — read off std/,
# so a leaf added without a row fails here — each passing a string whose arena
# an `unkept` destroy freed, through the public call that reaches the leaf, in
# the build `blz run` makes and in a release build. A row must stop (status 1,
# `string read at`) and name the author's call, in the report or in the
# chain under it; the one leaf that reads no byte (`String_view`, which makes a
# string over its parent's bytes) must run on.
# tools/lint_string_site.py is the static half: it finds a runtime function
# that reads a string parameter's bytes and never checks it.
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
export LC_ALL=C   # one collation for the two sorted lists comm compares
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_string_readers.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
# (A program can't write `unkept`, E_UNKEPT. The compiler's own source still does, so what the runtime does for it is asked.)
export BLITZ_ABLATE=quiet,E_UNKEPT
FAILS=0
fail() { echo "FAIL: $1"; [ $# -gt 1 ] && head -8 <<< "$2"; FAILS=$((FAILS + 1)); }

# <leaf>:<parameter> | import | allow | performs | statements (`;` between) | expect
# expect: `stop`, naming the line that passes the string; `later`, for a value that keeps
# the string and a leaf that reads it in the last statement, which is the line named; or
# `none` for a leaf that reads no byte. `S` is the stale string.
ROWS='Crypto_sha1:input|std/crypto.blz|||println(Crypto.sha1(ambient, S).length)|stop
Crypto_sha1Hex:input|std/crypto.blz|||println(Crypto.sha1Hex(ambient, S))|stop
Crypto_sha256Hex:input|std/crypto.blz|||println(Crypto.sha256Hex(ambient, S))|stop
Crypto_ed25519PublicKey:seed_hex|std/crypto.blz|||println(Crypto.ed25519PublicKey(ambient, S))|stop
Crypto_ed25519Sign:msg|std/crypto.blz|||println(Crypto.ed25519Sign(ambient, S, "00"))|stop
Crypto_ed25519Sign:seed_hex|std/crypto.blz|||println(Crypto.ed25519Sign(ambient, "m", S))|stop
Crypto_ed25519Verify:msg|std/crypto.blz|||println(Crypto.ed25519Verify(S, "00", "00"))|stop
Crypto_ed25519Verify:sig_hex|std/crypto.blz|||println(Crypto.ed25519Verify("m", S, "00"))|stop
Crypto_ed25519Verify:pubkey_hex|std/crypto.blz|||println(Crypto.ed25519Verify("m", "00", S))|stop
Crypto_base64Encode:input|std/crypto.blz|||println(Crypto.base64Encode(ambient, S))|stop
Crypto_base64Decode:input|std/crypto.blz|||println(Crypto.base64Decode(ambient, S) ?? "")|stop
File_read:path||fs path("**")|fs|println(File.read(ambient, S) ?? "")|stop
File_rawOpenWrite:path||fs path("**")|fs|const f = File.openWrite(ambient, S)?;defer f.close()?|stop
File_rawOpenAppend:path||fs path("**")|fs|const f = File.openAppend(ambient, S)?;defer f.close()?|stop
File_rawCreateOwnerOnly:path||fs path("**")|fs|const f = File.createOwnerOnly(ambient, S)?;defer f.close()?|stop
File_rawWriteStr:data||fs path("**")|fs|const f = File.openWrite(ambient, "rd_out.txt")?;defer f.close()?;f.writeStr(ambient, S)?|stop
File_write:path||fs path("**")|fs|File.write(S, "x")?|stop
File_write:content||fs path("**")|fs|File.write("rd_out.txt", S)?|stop
print:s||||print(S)|stop
File_rawKind:path||fs path("**")|fs|println(File.isDir(ambient, S) ?? false)|stop
File_remove:path||fs path("**")|fs|File.remove(S)?|stop
File_rename:old_path||fs path("**")|fs|File.rename(S, "rd_b.txt")?|stop
File_rename:new_path||fs path("**")|fs|File.rename("rd_a.txt", S)?|stop
File_createExclusive:path||fs path("**")|fs|File.createExclusive(S)?|stop
File_rawStat:path||fs path("**")|fs|const st = File.stat(ambient, S);println(st.ok)|stop
Time_fromISO:s||||println(Time.fromISO(S) ?? 0)|stop
Path_rawCanonical:path||fs path("**")|fs|println(Path.canonical(ambient, S) ?? "")|stop
Net_bind:host|std/net.blz|net host("**")|net|Net.bind(0, S, 8080)?|stop
Net_connect:host|std/net.blz|net host("**")|net|println(Net.connect(S, 80) ?? 0)|stop
Net_send:data|std/net.blz||net|println(Net.send(0, S) ?? 0)|stop
Process_rawStart:program|std/process.blz|proc exec("/**")|proc|mut c = Command.new(ambient, S);println(c.run(ambient).ok)|later
Process_rawStart:words|std/process.blz|proc exec("/**")|proc|mut c = Command.new(ambient, "/bin/true");c.arg(S);println(c.run(ambient).ok)|later
Process_rawStart:vars|std/process.blz|proc exec("/**")|proc|mut c = Command.new(ambient, "/bin/true");c.env("V", S);println(c.run(ambient).ok)|later
Process_rawStart:dir|std/process.blz|proc exec("/**")|proc|mut c = Command.new(ambient, "/bin/true");c.dir(S);println(c.run(ambient).ok)|later
Process_rawStart:input|std/process.blz|proc exec("/**")|proc|mut c = Command.new(ambient, "/bin/true");c.stdinPath(S);println(c.run(ambient).ok)|later
Process_rawStart:text|std/process.blz|proc exec("/**")|proc|mut c = Command.new(ambient, "/bin/true");c.stdinText(S);println(c.run(ambient).ok)|later
Process_rawWrite:text|std/process.blz|proc exec("/**")|proc|mut c = Command.new(ambient, "/bin/true");c.stdinPipe();const p = c.start(ambient)?;defer _ = p.wait();println(p.write(ambient, S).ok)|stop
File_link:existing||fs path("**")|fs|File.link(S, "rd_b.txt")?|stop
File_link:name||fs path("**")|fs|File.link("rd_a.txt", S)?|stop
Dir_rawCreateOwnerOnly:path|std/os.blz|fs path("**")|fs|Dir.createOwnerOnly(ambient, S)?|stop
OS_getenv:name|std/os.blz||env|println(OS.getenv(ambient, S))|stop
Dir_create:path|std/os.blz|fs path("**")|fs|Dir.create(S)?|stop
Dir_rawOpen:path|std/os.blz|fs path("**")|fs|const d = Dir.open(ambient, S);println(d.ok)|stop
String_view:s||||const v = S.view(0, 2);println(v.length)|none
String_toFloat:s||||println(S.toFloat() ?? 0.0)|stop
String_indexOf:s||||println(S.indexOf("3"))|stop
String_indexOf:sub||||println("12345".indexOf(S))|stop'

# Every `string` parameter of every std/ FFI leaf: an empty-body `fn` that
# src/ffi_registry.blz lists.
LEAVES=$(awk '/^fn CodeGen_is_ffi_builtin/,/^end[[:space:]]*$/' "$REPO/src/ffi_registry.blz" | grep -oE '"[A-Za-z_][A-Za-z0-9_]*"' | tr -d '"' | sort -u)
WANT=$(python3 - "$REPO" "$LEAVES" <<'PY'
import re, sys, glob
repo, leaves = sys.argv[1], set(sys.argv[2].split())
out = set()
for f in glob.glob(repo + '/std/*.blz'):
    for m in re.finditer(r'^(?:pub )?fn ([A-Za-z_0-9]+)\(([^)]*)\)[^\n]*\nend', open(f).read(), re.M):
        if m.group(1) not in leaves:
            continue
        for p in m.group(2).split(','):
            pm = re.match(r'\s*([A-Za-z_][A-Za-z0-9_]*)\s*:\s*string\s*$', p)
            if pm:
                out.add(m.group(1) + ':' + pm.group(1))
print('\n'.join(sorted(out)))
PY
)
HAVE=$(cut -d'|' -f1 <<< "$ROWS" | sort -u)
[ "$(wc -l <<< "$WANT")" -ge 30 ] || fail "found only $(wc -l <<< "$WANT") string parameters of std/ FFI leaves — the scan no longer sees std/"
for k in $(comm -23 <(echo "$WANT") <(echo "$HAVE")); do fail "$k: a std/ FFI leaf's string parameter with no row here — add one"; done
for k in $(comm -13 <(echo "$WANT") <(echo "$HAVE")); do fail "$k: a row for no std/ FFI leaf's string parameter"; done

n=0
while IFS='|' read -r key imp allow perf stmts expect; do
    n=$((n + 1))
    prog="rd_$n.blz"
    {
        [ -z "$imp" ] || printf 'import "%s"\n' "$imp"
        [ -z "$allow" ] || printf 'allow %s\n' "$allow"
        cat <<'B'

struct SHold
    s: string
end

fn sets(h: *SHold, s: string)
    h.s = s
end

fn keep(h: *SHold, a: *Arena)
    const s = String.fromInt(a, 12345)
    sets(h, s)
end

fn fill(h: *SHold)
    mut sc = Arena.new(4096)
    defer unkept(sc.destroy())
    keep(h, &sc)
end

B
        if [ -n "$perf" ]; then printf 'fn main() performs %s\n' "$perf"; else printf 'fn main()\n'; fi
        printf '    mut h = SHold { s: "" }\n    fill(&h)\n'
        tr ';' '\n' <<< "$stmts" | sed 's/^/    /; s/\bS\b/h.s/g'
        printf 'end\n'
    } > "$TMP/$prog"
    line=$(grep -n 'h\.s' "$TMP/$prog" | tail -1 | cut -d: -f1)
    [ "$expect" != later ] || line=$(($(wc -l < "$TMP/$prog") - 1))
    for build in "" --release; do
        (cd "$TMP" && "$REPO/blitz.sh" run "$prog" $build > "$TMP/$prog.out" 2> "$TMP/$prog.err"); rc=$?
        if [ "$expect" = none ]; then
            [ "$rc" = 0 ] || fail "$key ${build:-(checked build)}: reads no byte, yet exit $rc" "$(cat "$TMP/$prog.err")"
            continue
        fi
        # EVIDENCE(errors-site-author): a stale string names the line of the program
        # EVIDENCE(errors-site-readers): every string parameter of every std/ FFI leaf, stale
        { [ "$rc" = 1 ] && grep -qF "string read at" "$TMP/$prog.err" && grep -qF "$prog:$line" "$TMP/$prog.err"; } \
            || fail "$key ${build:-(checked build)}: a stale string reached the leaf without a stop naming $prog:$line (exit $rc)" "$(cat "$TMP/$prog.err" "$TMP/$prog.out")"
    done
done <<< "$ROWS"

# String.eq is a function of std/'s own that hands a leaf their bytes: a stale one on either
# side stops where a byte of it would be read, and not where the lengths have answered (5 bytes here).
for e in "h.s.eq(\"12345\")|stop" "\"12345\".eq(h.s)|stop" "h.s.eq(\"92345\")|stop" "h.s.eq(\"1234\")|false" "h.s.eq(\"\")|false"; do
    sed -n '1,/^fn main/p' "$TMP/rd_1.blz" | sed '1d' > "$TMP/eq.blz"
    printf '    mut h = SHold { s: "" }\n    fill(&h)\n    println(%s)\nend\n' "${e%|*}" >> "$TMP/eq.blz"
    line=$(($(wc -l < "$TMP/eq.blz") - 1))
    for build in "" --release; do
        (cd "$TMP" && "$REPO/blitz.sh" run eq.blz $build > eq.out 2> eq.err); rc=$?
        if [ "${e#*|}" = stop ]; then
            { [ "$rc" = 1 ] && grep -qF "string read at" "$TMP/eq.err" && grep -qF "eq.blz:$line" "$TMP/eq.err"; } && continue
        else
            [ "$rc" = 0 ] && [ "$(cat "$TMP/eq.out")" = false ] && continue
        fi
        fail "${e%|*} ${build:-(checked build)}: exit $rc, want ${e#*|}" "$(cat "$TMP/eq.err" "$TMP/eq.out")"
    done
done

if [ "$FAILS" -ne 0 ]; then echo "$FAILS check(s) failed over $n rows"; exit 1; fi
echo "OK: every string parameter of every std/ FFI leaf ($n) is checked before its bytes are read, in both builds"
