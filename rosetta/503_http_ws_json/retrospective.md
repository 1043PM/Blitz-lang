# Retrospective — 503 HTTP, JSON and WebSocket against real counterparts

<!-- UNVERIFIED -->

> This page has not been checked against the code yet.

## Why this entry exists

The compiler is about nine times the
size of the standard library, and `std/http`, `std/ws` and `std/json` had no
program exercising them against anything that was not Blitz. The precedent was a
transposed RFC 6455 GUID that no client could ever have completed a handshake
with, behind a green golden, because nothing connected.

This entry is that program, and the standard it is held to is other people's
implementations: `curl` for HTTP/1.1, Python's `http.client` and `json` for the
JSON route, and a raw-socket RFC 6455 client written for the occasion. Nothing in
`input/counterpart.py` shares a constant or a table with `std/`.

## What the first run found

The first version of the server used the stdlib the way its documentation says to,
and 12 of 34 checks failed. Two of those were mistakes of the counterpart itself
(curl's `-d` applies to every URL on a command line, and an int-versus-float
comparison stricter than JSON, which has one number type) and were corrected; the
other ten were real defects, not flaws of the program:

| Check | Defect | Where it was fixed |
|---|---|---|
| empty 200 | `HttpResponse_serialize` left out `Content-Length` for an empty body; on a keep-alive connection the client cannot tell the message ended, and curl timed out | `std/http.blz`: a response that may carry a body always states its length (`Http_statusHasBody` names the 1xx/204/304 exceptions) |
| two pipelined requests | `Net_recvUntil` took whole 4 KiB chunks and returned them, so bytes of the next request were over-read into the first and lost; a keep-alive server could not be built on the framing helpers | `std/net.blz`: `Net_recvUntil` looks with the new `Net_peek` and consumes exactly through the delimiter |
| `01` accepted | the JSON scanner collected the characters a number can contain and left the shape to `strtol`/`strtod`, which accept leading zeros | `std/json.blz`: `JSON_number_grammar_ok` states the RFC 8259 grammar once |
| raw control character accepted | `JSONParser_parseString` carried an unescaped U+0000..U+001F through, by a comment's design | `std/json.blz`: an error, as RFC 8259 §7 requires; the comment that argued for the leniency was rewritten |
| every WebSocket receive check but the handshake | `Ws_recv` made one 4096-byte `recv` and decoded whatever arrived: a frame longer than that, two frames in one segment and a frame split across two were all lost; a ping was returned as data, a fragmented message delivered as its first fragment, a close never answered, an unmasked client frame echoed | `std/ws.blz`: `Ws_readFrame` reads exactly one frame (header, extended length, mask key, payload); `Ws_recv` loops over frames, answers ping with pong, reassembles fragments, echoes a close, and answers a protocol violation with a 1002 close |

Two further defects surfaced while writing the regression tests and are in the
same commit or filed:

- A response header set in a different case from the derived one (`content-type`
  beside `Content-Type`) was sent twice with two values. The request side
  already matched names case-insensitively; `HttpResponse_setHeader` and the
  serializer now do too (`Http_response_key_for`).
- A string literal `"\x03abc"` is one character, because Blitz hands its escapes
  to C and C's `\x` is greedy. That was a compiler defect, with no specification
  of the escape set, and it was mended apart from this entry.

## What is covered, and what is not

Covered: the HTTP/1.1 request/response cycle (framing in both directions,
keep-alive, pipelining, `Connection: close`, header-name case), the JSON parser
and serializer over a corpus of scalars, floats, 64-bit integers, escapes,
UTF-8, nesting to depth 100 and a 70 KB string, and the strict rejection of 27
malformed documents; the WebSocket handshake with random keys and the RFC's own
test vector, echo at every length class, coalesced and split frames, ping,
fragmentation, close and unmasked client frames.

Not covered, by design of what `std/` can do today: there is no `Net_connect`,
so the client side of `std/ws.blz` (`WsConn` with `isServer: false`, the masking
key generator) cannot be exercised end to end, only through the pure frame codec
that `test/test_ws_frame.blz` tests; `Transfer-Encoding: chunked` request
bodies and `Expect: 100-continue` are not handled by `std/http.blz` and the
server does not claim them; there is no TLS.

## How the checker runs, and why it is deterministic

The server picks its own port in `20000 .. 59999` and retries on a bind failure,
because `std/net.blz` has no way to ask the kernel which port it assigned. It
starts `python3 input/counterpart.py <port>` as a child and the checker prints
one line per check in a fixed order, so the output is the same on every run and
carries no port number. A checker that cannot start leaves the server in
`accept`, which the harness's 60-second limit turns into a failure; a checker
that exits non-zero makes the server exit non-zero after printing its report.
`python3` and `curl` are both present on the CI runner and on a developer
machine; if either is missing the entry fails loudly rather than skipping.

## Promotion

This is a whole program whose purpose is to be checked by something other than
its author, so the promotion criterion is not that it passes but that every
check in `counterpart.py` could fail: each was run against the pre-fix `std/`
and the check names above are the ones that went red. The 22 checks that passed
the first time (two more passed once the counterpart's own mistakes were fixed) (handshake, text echo of ordinary messages, floats, escapes,
UTF-8, nesting) are the control: they show the counterpart does not fail
everything it is pointed at.
