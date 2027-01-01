#!/usr/bin/env bash
# A JSON document that Blitz writes is UTF-8 and parses, whatever bytes the texts in it hold, and a command
# that was asked for a document gives one when it can't write its output, too (#2008).
#
#   1. The encoder (std/json.blz's JSON_appendEscaped, which the compiler's documents go through), the
#      runtime's own, and the launcher's: a byte that is no part of a character is U+FFFD, and every whole
#      character is itself.
#   2. A key is encoded as a value is: `cert` names a private function by its folder, and that may be `a"b`.
#   3. A character that no program has (a typographic quote, a dash, `≤`) is quoted whole by the refusal, as
#      prose and in the document.
#   4. An output that can't be opened or written, by every command that has one: exit 1 and one document with
#      --json, prose on stderr without it. By the compiler, by `blz`, and by `blz` without build/blz_run.
#
# Receives the compiler binary as $1 (same harness contract as api_test_*.sh).
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BLITZC="$(realpath "${1:-$REPO/build/blitzc}")"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/blitz_json_bytes.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export BLITZ_HOME="$REPO"
. "$REPO/tools/cflags.sh"
cd "$TMP" || exit 1

# Each line of stdin, written as a document and as the text of the Error that `main` ends with.
cat > enc.blz <<'EOF'
import "std/json.blz"

allow fs path("said")
allow fs path("texts")

enum Ended
    Here
end

fn ended(why: string) -> Result<void>
    return Error(Ended.Here, why)
end

fn main()
    const all: string = File.read(ambient, "texts")?
    mut sb: StringBuilder = StringBuilder.new(ambient, 64)
    const each: Vec<string> = all.split(ambient, "\n")
    for i in 0 .. each.length - 1
        JSON_appendEscaped(&sb, each[i])
        sb.append("\n")
    end
    File.write("said", sb.build())?
    ended(each[0])?
end
EOF
"$BLITZC" enc.blz enc.c --trace=contracts > log 2>&1 && gcc $BLZ_CSEM $BLZ_CSIZE -I "$REPO/lib" enc.c -o enc -O0 -lm -w >> log 2>&1 \
    || { echo "FAIL: the program that encodes does not build"; cat log; exit 1; }

cat > ask.py <<'ASK'
import json, os, random, subprocess, sys

COMPILER, REPO = sys.argv[1:3]
failed = 0


def fail(text):
    global failed
    failed += 1
    print('FAIL: ' + text)


def read_back(text):
    """What a reader of the document has for the bytes @text: each character, and U+FFFD for a byte that is in none."""
    out, at = '', 0
    while at < len(text):
        for n in range(1, 5):
            try:
                one = text[at:at + n].decode('utf-8')
            except UnicodeDecodeError:
                continue
            out, at = out + one, at + n
            break
        else:
            out, at = out + '\ufffd', at + 1
    return out


def document(name, out):
    """The one document that @out is, or None, told as a failure."""
    try:
        doc = json.loads(out.decode('utf-8'))
    except ValueError as e:
        fail(f'{name}: {e}: {out[:300]!r}')
        return None
    if doc.get('tool') != 'blitz' or 'version' not in doc:
        fail(f'{name}: the document does not say whose it is: {out[:300]!r}')
    return doc


def run(*argv, **more):
    return subprocess.run(argv, capture_output=True, stdin=subprocess.DEVNULL, **more)


# 1. The encoders. Every border of the well-formed sequences (RFC 3629), and bytes at random.
parts = [b'\xc2\x80', b'\xdf\xbf', b'\xe0\xa0\x80', b'\xe0\x9f\xbf', b'\xed\x9f\xbf', b'\xed\xa0\x80', b'\xee\x80\x80', b'\xef\xbf\xbf', b'\xf0\x90\x80\x80',
         b'\xf0\x8f\xbf\xbf', b'\xf4\x8f\xbf\xbf', b'\xf4\x90\x80\x80', b'\xf5\x80\x80\x80', b'\xc0\x80', b'\xc1\xbf', b'\x80', b'\xff', b'\xe2\x82', b'\xf0\x9f\x98',
         b'\xc3(', b'"', b'\\', b'\x01', b'\x7f', 'aé€😀'.encode()]
some = random.Random(2008)
texts = parts + [b''.join(some.choice(parts + [bytes([some.randrange(1, 256)])]) for _ in range(some.randrange(2, 8))) for _ in range(600)]
texts = [t for t in texts if b'\n' not in t]
open('texts', 'wb').write(b'\n'.join(texts) + b'\n')
run('./enc')
said = open('said', 'rb').read().split(b'\n')[:-1]
if len(said) != len(texts):
    fail(f'{len(texts)} texts, and {len(said)} encoded')
wrong = [(text, got) for text, got in zip(texts, said) if json.loads(got.decode('utf-8', 'surrogateescape')) != read_back(text)]
if wrong:
    fail(f'std/json.blz encodes {len(wrong)} of {len(texts)} texts wrongly: {min(wrong, key=lambda w: len(w[0]))}')
for text in parts:
    open('texts', 'wb').write(text + b'\n')
    if os.path.exists('trace'):
        os.remove('trace')
    run('./enc', env={**os.environ, 'BLITZ_TRACE_FILE': 'trace'})
    last = open('trace', 'rb').read().rstrip(b'\n').split(b'\n')[-1]
    try:
        values = json.loads(last.decode('utf-8')).values()
    except ValueError as e:
        fail(f'the trace of a program that ends with {text!r}: {e}: {last!r}')
        continue
    if not any(read_back(text) in v for v in values if isinstance(v, str)):
        fail(f'the trace of a program that ends with {text!r} says {last!r}')

# 2. A key.
WORD = {'quote': b'a"b', 'backslash': b'a\\b', 'control': b'a\x01\tb', 'letter': 'aéb'.encode(), 'no character': b'a\xffb'}
for name, folder in WORD.items():
    os.makedirs(folder, exist_ok=True)
    open(folder + b'/inc.blz', 'wb').write(b'pub enum Bad\n    No\nend\nfn deep(n: i64) -> Result<i64, Bad>\n    if n > 0 return Ok(n) end\n'
                                       b'    return Error(Bad.No, "no")\nend\npub fn inc(n: i64) -> Result<i64, Bad>\n    return deep(n)\nend\n')
    spelled = folder.replace(b'\\', b'\\\\').replace(b'"', b'\\"').replace(b'\x01', b'\\x01').replace(b'\t', b'\\t')
    open('uses.blz', 'wb').write(b'import "' + spelled + b'/inc.blz"\nfn main()\n    println(inc(1)?)\nend\n')
    doc = document(f'cert, a folder with {name}', run(COMPILER, 'cert', 'uses.blz').stdout) or {}
    for table in ('effects', 'errors'):
        keys = doc.get(table) if isinstance(doc.get(table), dict) else {}
        if not any(key == read_back(folder) + '/deep' for key in keys):
            fail(f'cert, a folder with {name}: no key of `{table}` is of the file: {list(keys)[:8]} {doc.get("phase")}')

# 3. A character that no program has.
for statement, whole in (('println(“a”)', '“'), ('println(1 – 2)', '–'), ('println(3 × 4)', '×'), ('if n ≤ 2 println(1) end', '≤'), ('println("\\“")', '\\“'), ('println(😀)', '😀')):
    open('p.blz', 'w').write(f'fn main()\n    const n: i64 = 1\n    println(n)\n    {statement}\nend\n')
    doc = document(f'`{statement}`', run(COMPILER, 'run', 'p.blz', 'p.c', '--json').stdout)
    first = doc['errors'][0]['message'] if doc and doc.get('errors') else ''
    if whole not in first or '\ufffd' in json.dumps(doc, ensure_ascii=False):
        fail(f'the document for `{statement}` does not quote `{whole}`: {first!r}')
    prose = run(COMPILER, 'run', 'p.blz', 'p.c').stderr
    if read_back(prose).count('\ufffd') or whole not in read_back(prose):
        fail(f'the prose for `{statement}` does not quote `{whole}`: {prose!r}')

# 4. An output that can't be written.
open('ok.blz', 'w').write('fn main()\n    println(1)\nend\n')
open('m.blz', 'w').write('machine Door\n    state Closed\n    state Open terminal\n    on open: Closed -> Open\nend\nfn main()\n    mut d = Door { state: Door.Closed }\n    d.open()?\nend\n')
os.makedirs('folder', exist_ok=True)
OUTPUTS = ['none/x.c', 'folder'] + (['/dev/full'] if os.path.exists('/dev/full') else [])
for command in (['run', 'ok.blz'], ['ok.blz'], ['testgen', 'm.blz']):
    for output in OUTPUTS:
        name = ' '.join(command + [output])
        for flags in (['--json'], []):
            p = run(COMPILER, *command, output, *flags)
            if p.returncode != 1:
                fail(f'{name} {flags}: exit {p.returncode}')
            if flags:
                error = (document(name, p.stdout) or {}).get('error', {})
                if error.get('type') != 'IOError' or not error.get('message'):
                    fail(f'{name} --json: {p.stdout!r}, and on stderr {p.stderr!r}')
            elif p.stdout or not p.stderr.startswith(b'Error: '):
                fail(f'{name}: {p.stdout!r}, and on stderr {p.stderr!r}')
os.makedirs('api/output.c', exist_ok=True)
asked = subprocess.run([COMPILER, 'api'], input=b'{"source":"../ok.blz","mode":"full"}\n' * 2, capture_output=True, cwd='api').stdout.split(b'\n')[:-1]
if len(asked) != 2:
    fail(f'api answers two requests that it can\'t write with {len(asked)} documents: {asked}')
for line in asked:
    if (document('api, full', line) or {}).get('phase') != 'codegen':
        fail(f'api, full, where output.c is a folder: {line!r}')


# `blz`, from a checkout in which a folder that it makes its files in is a file.
def checkout(name, *left_out):
    os.makedirs(f'{name}/build')
    for entry in os.listdir(REPO):
        if entry not in ('build', '.git'):
            os.symlink(f'{REPO}/{entry}', f'{name}/{entry}')
    os.remove(f'{name}/blitz.sh')
    open(f'{name}/blitz.sh', 'w').write(open(f'{REPO}/blitz.sh').read())
    for entry, real in (('blitzc', COMPILER), ('blz_run', f'{REPO}/build/blz_run')):
        if entry not in left_out and os.path.exists(real):
            os.symlink(real, f'{name}/build/{entry}')


checkout('full')
open('full/build/programs', 'w').close()
checkout('empty', 'blitzc', 'blz_run')
SHELL = {**os.environ, 'BLITZ_RUN': 'shell'}
ASKED = [(home, command, env) for home in ('full', 'empty') for command in (['run', 'ok.blz'], ['ok.blz']) for env in (None, SHELL)]
ASKED += [('empty', [command, 'ok.blz'], None) for command in ('verify', 'testgen', 'doc')]
ASKED += [('full', [command], None) for command in ('run', 'verify', 'testgen', 'doc')]
ASKED += [('full', ['run', 'ok.blz', b'a\xff"'], env) for env in (None, SHELL)] + [('full', ['run', 'ok.blz'], {**os.environ, 'BLITZ_RUN': b'\xe2\x80'})]
for home, command, env in ASKED:
    name = f'blz {command}, {home}, BLITZ_RUN={(env or {}).get("BLITZ_RUN")}'
    p = run('bash', f'{home}/blitz.sh', *command, '--json', env=env)
    doc = document(name, p.stdout)
    if p.returncode == 0 or not doc or doc.get('success') is not False or not doc.get('error'):
        fail(f'{name}: exit {p.returncode}, {p.stdout!r}, and on stderr {p.stderr!r}')
    p = run('bash', f'{home}/blitz.sh', *command, env=env)
    if p.returncode == 0 or p.stdout.startswith(b'{'):
        fail(f'{name}, without --json: exit {p.returncode}, {p.stdout!r}')
if failed:
    sys.exit(1)
print(f'ok: {len(texts)} texts by three encoders, {len(WORD)} keys, the characters no program has, and {len(OUTPUTS) * 3 + 2 + len(ASKED)} failures to write are documents')
ASK
python3 ask.py "$BLITZC" "$REPO" || exit 1
