#!/usr/bin/env python3
"""The reference counterpart for rosetta/503_http_ws_json.

Everything here is an independent implementation of the protocol the Blitz
server claims to speak: curl for HTTP/1.1, http.client and Python's json module
for the JSON route, and a raw-socket RFC 6455 client for the WebSocket route.
Nothing is shared with Blitz's std/ -- no GUID, no framing table, no escape
table -- so a defect in std/ cannot also be a defect in the check.

Usage: counterpart.py PORT
Prints one `ok <check>` or `FAIL <check>: <why>` line per check, in a fixed
order, and exits 1 if any check failed.
"""
import base64
import hashlib
import http.client
import json
import os
import socket
import struct
import subprocess
import sys
import time

PORT = int(sys.argv[1])
BASE = f"http://127.0.0.1:{PORT}"
GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
failures = 0


def report(name, why=None):
    global failures
    if why is None:
        print(f"ok {name}", flush=True)
    else:
        failures += 1
        print(f"FAIL {name}: {why}", flush=True)


def check(name, fn):
    try:
        why = fn()
    except Exception as e:  # a counterpart that crashes is a failed check
        why = f"{type(e).__name__}: {e}"
    report(name, why)


# --- HTTP, through curl -------------------------------------------------------

def curl(*args, data=None, timeout=8):
    """Run curl; returns (status, headers dict lowercased, body bytes)."""
    # By the path main.blz's grant names, not the one PATH finds first.
    cmd = ["/usr/bin/curl", "-sS", "--http1.1", "-i", "--max-time", str(timeout)] + list(args)
    p = subprocess.run(cmd, input=data, capture_output=True)
    if p.returncode != 0:
        raise RuntimeError(f"curl exit {p.returncode}: {p.stderr.decode().strip()}")
    head, _, body = p.stdout.partition(b"\r\n\r\n")
    lines = head.decode("latin-1").split("\r\n")
    status = int(lines[0].split()[1])
    headers = {}
    for ln in lines[1:]:
        k, _, v = ln.partition(":")
        headers[k.strip().lower()] = v.strip()
    return status, headers, body


def http_hello():
    st, h, body = curl(BASE + "/hello")
    if st != 200: return f"status {st}"
    if body != b"hello from blitz\n": return f"body {body!r}"
    if h.get("content-length") != str(len(body)): return f"content-length {h.get('content-length')!r}"
    if not h.get("content-type", "").startswith("text/plain"): return f"content-type {h.get('content-type')!r}"


def http_not_found():
    st, h, body = curl(BASE + "/nowhere")
    if st != 404: return f"status {st}"
    if h.get("content-length") != str(len(body)): return f"content-length {h.get('content-length')!r} for {len(body)} bytes"


def http_empty_body():
    # An empty 200 on a keep-alive connection must say so: Content-Length: 0.
    # Without it the client cannot tell the message ended and waits for EOF.
    st, h, body = curl(BASE + "/empty", timeout=4)
    if st != 200: return f"status {st}"
    if body != b"": return f"body {body!r}"
    if h.get("content-length") != "0": return f"content-length {h.get('content-length')!r}, want '0'"


def http_post_form():
    st, h, body = curl(BASE + "/echo", "-d", "x=1&y=2")
    if st != 200: return f"status {st}"
    if body != b"x=1&y=2": return f"body {body!r}"
    if h.get("content-type") != "application/x-www-form-urlencoded": return f"content-type {h.get('content-type')!r}"


def http_post_large():
    payload = bytes((i * 7 + 3) % 251 for i in range(300_000))
    st, h, body = curl(BASE + "/echo", "--data-binary", "@-", "-H", "Content-Type: application/octet-stream", data=payload)
    if st != 200: return f"status {st}"
    if body != payload: return f"echoed {len(body)} bytes, sent {len(payload)}"


def http_header_case():
    for spelling in ("x-name: lower", "X-NAME: UPPER", "X-Name: Mixed"):
        st, h, body = curl(BASE + "/whoami", "-H", spelling)
        want = spelling.split(": ", 1)[1].encode()
        if body != b"name=" + want: return f"{spelling!r} -> {body!r}"


def http_keep_alive():
    # Three transfers in ONE curl process: curl reuses the connection whenever the
    # server leaves it open, and counts the connections it had to make.
    p = subprocess.run(["curl", "-sS", "--http1.1", "--max-time", "8", "-w", "%{num_connects} ",
                        "-o", "/dev/null", BASE + "/hello", "-o", "/dev/null", BASE + "/hello", "-o", "/dev/null", BASE + "/hello"],
                       capture_output=True)
    if p.returncode != 0: return f"curl exit {p.returncode}: {p.stderr.decode().strip()}"
    counts = p.stdout.decode().split()
    if counts != ["1", "0", "0"]: return f"num_connects per transfer {counts}, want ['1', '0', '0']"


def read_to_eof(s):
    buf = b""
    while True:
        c = s.recv(4096)
        if not c: break
        buf += c
    return buf


def http_pipelined():
    # Two requests in one TCP write: both must be answered, in order.
    s = socket.create_connection(("127.0.0.1", PORT), timeout=5)
    s.sendall(b"GET /hello HTTP/1.1\r\nHost: x\r\n\r\nGET /nowhere HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n")
    buf = read_to_eof(s)
    s.close()
    if buf.count(b"HTTP/1.1 ") != 2: return f"{buf.count(b'HTTP/1.1 ')} responses to 2 pipelined requests"
    if not buf.startswith(b"HTTP/1.1 200") or b"HTTP/1.1 404" not in buf: return f"statuses out of order: {buf[:60]!r}"


def http_connection_close():
    # `Connection: close` obliges the server to close after the response.
    s = socket.create_connection(("127.0.0.1", PORT), timeout=5)
    s.sendall(b"GET /hello HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n")
    buf = read_to_eof(s)
    s.close()
    if not buf.startswith(b"HTTP/1.1 200"): return f"{buf[:40]!r}"


# --- JSON, against Python's json module ---------------------------------------

def same(a, b):
    """Structural equality. JSON has one number type, so 1000 and 1e3 are the same
    document; Python compares an int with a float exactly, so a number that lost
    precision on the way (9007199254740993 read as a double) is still different."""
    if isinstance(a, (int, float)) and isinstance(b, (int, float)) and not isinstance(a, bool) and not isinstance(b, bool):
        return a == b
    if type(a) is not type(b): return False
    if isinstance(a, dict):
        return list(a) == list(b) and all(same(a[k], b[k]) for k in a)
    if isinstance(a, list):
        return len(a) == len(b) and all(same(x, y) for x, y in zip(a, b))
    return a == b


VALID = {
    "scalars": ['null', 'true', 'false', '0', '-0', '7', '-12', '"x"', '""'],
    "whitespace": [' \t\r\n[ 1 ,\n2 ] \n', '{ "a" : 1 }'],
    "floats": ['1.5', '-2.25', '1e3', '1E3', '1e+3', '2.5e-4', '1.7976931348623157e308', '5e-324', '0.1', '123456.789e-2'],
    "big-ints": ['9007199254740993', '-9007199254740993', '9223372036854775807', '-9223372036854775808'],
    "escapes": [r'"a\"b\\c\/d\b\f\n\r\t"', r'"Aé€"', r'"😀"', r'"\u0000\u001f"', r'"𝄞"'],
    "utf8": ['"héllo wörld"', '"日本語"', '"😀"', '"  "'],
    "containers": ['[]', '{}', '[[],{},[[]]]', '{"a":{"b":{"c":[1,2,{"d":null}]}}}', '{"":1}', '{"k\\"ey":"v","\\u00e9":1}'],
    "order": ['{"b":1,"a":2,"c":3}'],
    "deep": ['[' * 100 + ']' * 100, '{"a":' * 60 + '1' + '}' * 60],
    "long": ['"' + 'x' * 70000 + '"', '[' + ','.join(str(i) for i in range(5000)) + ']'],
}

INVALID = ['{"a":}', '[1,]', '[,1]', '01', '1.', '.5', '+1', '"abc', '"\\x"', '"\\u12"', '{} {}', '[', ']', '{"a" 1}', "{'a':1}",
           'NaN', 'Infinity', '"tab\there"', '"nl\nhere"', '', '   ', 'nul', 'truee', '[1 2]', '{"a":1,}', '-', '1e']


def strict_loads(doc):
    """RFC 8259 and nothing more: Python's default also takes NaN and Infinity."""
    def refuse(token):
        raise ValueError(f"{token} is not JSON")
    return json.loads(doc, parse_constant=refuse)


def post_json(conn, doc):
    conn.request("POST", "/json", body=doc.encode("utf-8"), headers={"Content-Type": "application/json"})
    r = conn.getresponse()
    return r.status, r.read()


def make_json_check(docs):
    def run():
        bad = []
        for doc in docs:
            conn = http.client.HTTPConnection("127.0.0.1", PORT, timeout=8)
            try:
                want = strict_loads(doc)
                st, body = post_json(conn, doc)
                short = doc if len(doc) < 60 else doc[:57] + "..."
                if st != 200: bad.append(f"{short!r}: status {st}, body {body[:80]!r}")
                elif not same(want, json.loads(body.decode("utf-8"))): bad.append(f"{short!r}: came back as {body[:80]!r}")
            except Exception as e:
                bad.append(f"{doc[:40]!r}: {type(e).__name__}: {e}")
            finally:
                conn.close()
        if bad: return "; ".join(bad)
    return run


def json_invalid():
    bad = []
    for doc in INVALID:
        try:
            strict_loads(doc)
            return f"counterpart bug: Python accepts {doc!r}"
        except ValueError:
            pass
        conn = http.client.HTTPConnection("127.0.0.1", PORT, timeout=8)
        try:
            st, body = post_json(conn, doc)
            if st != 400: bad.append(f"{doc!r}: status {st}")
        except Exception as e:
            bad.append(f"{doc!r}: {type(e).__name__}: {e}")
        finally:
            conn.close()
    if bad: return "; ".join(bad)


def json_output_is_strict():
    # What the server WRITES must be parseable by a strict reader even for awkward input.
    conn = http.client.HTTPConnection("127.0.0.1", PORT, timeout=8)
    try:
        for doc in ['"\\u0001\\u001f\\u007f"', '"\\u2028"', '{"\\n":"\\t"}']:
            st, body = post_json(conn, doc)
            if st != 200: return f"{doc!r}: status {st}"
            raw = body.decode("utf-8")
            if any(ord(ch) < 0x20 for ch in raw): return f"{doc!r}: raw control character in output {raw!r}"
            json.loads(raw)
    finally:
        conn.close()


# --- WebSocket, a raw RFC 6455 client -----------------------------------------

def ws_connect(path="/ws", key=None, upgrade_header="Upgrade"):
    s = socket.create_connection(("127.0.0.1", PORT), timeout=6)
    key = key or base64.b64encode(os.urandom(16)).decode()
    s.sendall((f"GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{PORT}\r\n{upgrade_header}: websocket\r\n"
               f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
    buf = b""
    while b"\r\n\r\n" not in buf:
        c = s.recv(4096)
        if not c: raise RuntimeError("closed during handshake")
        buf += c
    head, _, rest = buf.partition(b"\r\n\r\n")
    return s, key, head.decode("latin-1"), rest


def ws_frame(opcode, payload, fin=True, mask=True, key=b"\x37\xfa\x21\x3d"):
    b0 = (0x80 if fin else 0) | opcode
    n = len(payload)
    m = 0x80 if mask else 0
    if n < 126: hdr = struct.pack("!BB", b0, m | n)
    elif n < 65536: hdr = struct.pack("!BBH", b0, m | 126, n)
    else: hdr = struct.pack("!BBQ", b0, m | 127, n)
    if mask:
        payload = bytes(b ^ key[i % 4] for i, b in enumerate(payload))
        return hdr + key + payload
    return hdr + payload


class Reader:
    def __init__(self, s, rest=b""):
        self.s, self.buf = s, rest

    def need(self, n):
        while len(self.buf) < n:
            c = self.s.recv(65536)
            if not c: raise EOFError("peer closed")
            self.buf += c
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def frame(self):
        b0, b1 = self.need(2)
        n = b1 & 127
        if b1 & 128: raise RuntimeError("server frame is masked (RFC 6455 5.1)")
        if n == 126: n = struct.unpack("!H", self.need(2))[0]
        elif n == 127: n = struct.unpack("!Q", self.need(8))[0]
        return bool(b0 & 128), b0 & 15, self.need(n)


def ws_handshake():
    key = "dGhlIHNhbXBsZSBub25jZQ=="
    s, _, head, rest = ws_connect(key=key)
    s.close()
    lines = head.split("\r\n")
    if not lines[0].startswith("HTTP/1.1 101"): return f"status line {lines[0]!r}"
    h = {k.strip().lower(): v.strip() for k, _, v in (l.partition(":") for l in lines[1:])}
    want = base64.b64encode(hashlib.sha1((key + GUID).encode()).digest()).decode()
    if want != "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=": return "counterpart bug: RFC 6455 4.2.2 example"
    if h.get("sec-websocket-accept") != want: return f"accept {h.get('sec-websocket-accept')!r}, want {want!r}"
    if h.get("upgrade", "").lower() != "websocket": return f"upgrade {h.get('upgrade')!r}"
    if "upgrade" not in h.get("connection", "").lower(): return f"connection {h.get('connection')!r}"


def ws_random_keys():
    for _ in range(5):
        s, key, head, _ = ws_connect()
        s.close()
        want = base64.b64encode(hashlib.sha1((key + GUID).encode()).digest()).decode()
        if f"Sec-WebSocket-Accept: {want}" not in head: return f"key {key}: {head!r}"


def ws_lowercase_headers():
    s, key, head, _ = ws_connect(upgrade_header="upgrade")
    s.close()
    if not head.startswith("HTTP/1.1 101"): return f"lowercase `upgrade:` header refused: {head.splitlines()[0]!r}"


def ws_not_an_upgrade():
    st, h, body = curl(BASE + "/ws")
    if st != 400: return f"a plain GET /ws got status {st}, want 400"


def _ws(body):
    s, key, head, rest = ws_connect()
    if not head.startswith("HTTP/1.1 101"): return f"handshake: {head.splitlines()[0]!r}"
    r = Reader(s, rest)
    try:
        return body(s, r)
    finally:
        s.close()


def ws_echo_sizes():
    def body(s, r):
        for n in (0, 1, 5, 125, 126, 127, 300, 4000, 65535, 65536, 70000):
            msg = b"y" * n
            s.sendall(ws_frame(1, msg))
            fin, op, got = r.frame()
            if (fin, op) != (True, 1) or got != msg: return f"{n}-byte text: got fin={fin} op={op} {len(got)} bytes"
    return _ws(body)


def ws_utf8_echo():
    def body(s, r):
        for msg in ("héllo", "日本語", "\U0001F600 ok"):
            s.sendall(ws_frame(1, msg.encode("utf-8")))
            fin, op, got = r.frame()
            if got.decode("utf-8") != msg: return f"{msg!r} echoed as {got!r}"
    return _ws(body)


def ws_back_to_back():
    # Two frames in one TCP segment: the second must not be lost.
    def body(s, r):
        s.sendall(ws_frame(1, b"first") + ws_frame(1, b"second"))
        a = r.frame()
        b = r.frame()
        if a[2] != b"first" or b[2] != b"second": return f"got {a[2]!r}, {b[2]!r}"
    return _ws(body)


def ws_split_frame():
    # One frame in two TCP segments: TCP does not preserve message boundaries.
    def body(s, r):
        f = ws_frame(1, b"hello across two segments")
        s.sendall(f[:5])
        time.sleep(0.15)
        s.sendall(f[5:])
        fin, op, got = r.frame()
        if got != b"hello across two segments": return f"got {got!r}"
    return _ws(body)


def ws_ping_pong():
    def body(s, r):
        s.sendall(ws_frame(9, b"ping-data"))
        fin, op, got = r.frame()
        if op != 10 or got != b"ping-data": return f"reply to ping: op={op} payload={got!r}, want a pong echoing the payload"
    return _ws(body)


def ws_fragmented():
    def body(s, r):
        s.sendall(ws_frame(1, b"frag", fin=False) + ws_frame(0, b"men", fin=False) + ws_frame(0, b"ted"))
        fin, op, got = r.frame()
        if got != b"fragmented": return f"reassembled as {got!r}"
    return _ws(body)


def ws_close_handshake():
    def body(s, r):
        s.sendall(ws_frame(8, struct.pack("!H", 1000)))
        fin, op, got = r.frame()
        if op != 8: return f"reply to a close frame: op={op}, want 8"
        if got[:2] != struct.pack("!H", 1000): return f"close status {got[:2]!r}, want 1000"
        s.settimeout(3)
        if s.recv(10) != b"": return "server did not close the TCP connection after the close handshake"
    return _ws(body)


def ws_unmasked_client_frame():
    # RFC 6455 5.1: the server MUST close the connection on an unmasked client frame.
    def body(s, r):
        s.sendall(ws_frame(1, b"x", mask=False))
        try:
            fin, op, got = r.frame()
        except (EOFError, ConnectionResetError):
            return None
        if op != 8: return f"an unmasked frame was answered with op={op}, want a close (1002) or a dropped connection"
    return _ws(body)


def quit_server():
    st, h, body = curl(BASE + "/quit", "-d", "")
    if st != 200: return f"status {st}"


CHECKS = [
    ("http: GET with Content-Length and Content-Type", http_hello),
    ("http: unknown path is 404 with a Content-Length", http_not_found),
    ("http: empty 200 says Content-Length: 0", http_empty_body),
    ("http: POST form body echoed", http_post_form),
    ("http: 300 KB POST body read in full", http_post_large),
    ("http: header names matched in any case", http_header_case),
    ("http: keep-alive reuses one connection", http_keep_alive),
    ("http: two pipelined requests both answered", http_pipelined),
    ("http: Connection: close is honoured", http_connection_close),
]
for label, docs in VALID.items():
    CHECKS.append((f"json: {label} round-trip equal to Python's json", make_json_check(docs)))
CHECKS += [
    ("json: malformed documents are 400", json_invalid),
    ("json: output has no raw control characters", json_output_is_strict),
    ("ws: handshake accept key matches RFC 6455", ws_handshake),
    ("ws: accept key right for random client keys", ws_random_keys),
    ("ws: handshake with a lowercase upgrade header", ws_lowercase_headers),
    ("ws: plain GET on the ws route is refused", ws_not_an_upgrade),
    ("ws: text echo at every length class", ws_echo_sizes),
    ("ws: UTF-8 text echoed intact", ws_utf8_echo),
    ("ws: two frames in one segment", ws_back_to_back),
    ("ws: one frame across two segments", ws_split_frame),
    ("ws: ping is answered with a pong", ws_ping_pong),
    ("ws: fragmented message reassembled", ws_fragmented),
    ("ws: close handshake", ws_close_handshake),
    ("ws: unmasked client frame is not echoed", ws_unmasked_client_frame),
    ("http: server shuts down on request", quit_server),
]

for name, fn in CHECKS:
    check(name, fn)
sys.exit(1 if failures else 0)
