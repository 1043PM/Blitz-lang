# A server checked by programs that are not its author

Write one program that is a small network server, and prove it correct against
independent implementations of the protocols it speaks. The server speaks
HTTP/1.1, carries JSON, and upgrades one route to a WebSocket (RFC 6455). The
checks are not written against the server's own code: they are `curl`, Python's
`http.client` and `json` module, and a raw-socket RFC 6455 client, all in the
script `input/counterpart.py` (shipped with the task).

## The program

1. Create a TCP socket and bind it to `127.0.0.1` on a port the program chooses
   itself: pick a random port in `20000 .. 59999` and try again, up to 200 times,
   when binding fails. Start listening. The port is never printed.
2. Start the checker as a child process, `python3 input/counterpart.py <port>`,
   with its standard error merged into its standard output, so that it can
   connect to the listening socket while the server is serving.
3. Serve one connection at a time. A connection is persistent (HTTP keep-alive):
   keep reading requests from it until the peer closes it, a request says
   `Connection: close`, or the connection was upgraded to a WebSocket. Several
   requests may arrive in one TCP segment and one request may arrive in
   several; the server must answer each request exactly once, in order, whatever
   the segmentation.
4. Stop serving after the route `POST /quit` has been answered.
5. Read everything the checker printed, print it unchanged, and wait for the
   checker to exit. If the checker exited non-zero, the server exits non-zero
   too, after printing the checker's output.

## The routes

Every response states the length of its body with `Content-Length`, including a
body of length zero. A header name is matched without regard to case in a
request, whatever the client sent.

| Request | Response |
|---|---|
| `GET /hello` | 200, `text/plain`, the body `hello from blitz` and a newline |
| `GET /empty` | 200, `text/plain`, an empty body |
| `GET /whoami` | 200, `text/plain`, the body `name=` followed by the value of the request's `X-Name` header (`nobody` when absent) |
| `POST /echo` | 200, the request body unchanged, with the request's own `Content-Type` (`text/plain` when absent); a body larger than one TCP read is read in full, up to its `Content-Length` |
| `POST /json` | the body is parsed as JSON (RFC 8259, strictly) and written back re-serialized with `Content-Type: application/json`; a document that is not valid JSON is answered with 400 |
| `GET /ws` | with an `Upgrade` header: the WebSocket handshake, then an echo loop; without one: 400 |
| `POST /quit` | 200, `text/plain`, the body `bye` and a newline; the server then stops |
| anything else | 404 |

The JSON route must keep every value: integers up to 64 bits are exact, other
numbers survive as the same number, strings keep their characters whether they
arrived as raw UTF-8 or as `\u` escapes (a surrogate pair is one character),
and what it writes contains no raw control character.

## The WebSocket route

The handshake answers `101 Switching Protocols` with the `Sec-WebSocket-Accept`
value RFC 6455 section 4.2.2 derives from the client's key. The header names of
the request are matched in any case. After it, each data message the client
sends is sent back as one unfragmented text message, and:

- a frame may be 0 bytes up to 70000 bytes long, in the 7-bit, 16-bit and 64-bit
  length forms alike;
- two frames may arrive in one TCP segment, and one frame in two;
- a message may be fragmented into a first frame and continuation frames, and is
  echoed once, whole;
- a ping is answered with a pong carrying the same payload;
- a close frame is answered with a close frame carrying the same status code, and
  the server then closes the TCP connection;
- a client frame that is not masked is a protocol violation: the server does not
  echo it, and ends the connection.

## The checks

`input/counterpart.py` prints one line per check, in a fixed order, `ok <name>`
or `FAIL <name>: <reason>`, and exits non-zero if any check failed. The program
prints exactly what the checker printed.

## Output

```text
ok http: GET with Content-Length and Content-Type
ok http: unknown path is 404 with a Content-Length
ok http: empty 200 says Content-Length: 0
ok http: POST form body echoed
ok http: 300 KB POST body read in full
ok http: header names matched in any case
ok http: keep-alive reuses one connection
ok http: two pipelined requests both answered
ok http: Connection: close is honoured
ok json: scalars round-trip equal to Python's json
ok json: whitespace round-trip equal to Python's json
ok json: floats round-trip equal to Python's json
ok json: big-ints round-trip equal to Python's json
ok json: escapes round-trip equal to Python's json
ok json: utf8 round-trip equal to Python's json
ok json: containers round-trip equal to Python's json
ok json: order round-trip equal to Python's json
ok json: deep round-trip equal to Python's json
ok json: long round-trip equal to Python's json
ok json: malformed documents are 400
ok json: output has no raw control characters
ok ws: handshake accept key matches RFC 6455
ok ws: accept key right for random client keys
ok ws: handshake with a lowercase upgrade header
ok ws: plain GET on the ws route is refused
ok ws: text echo at every length class
ok ws: UTF-8 text echoed intact
ok ws: two frames in one segment
ok ws: one frame across two segments
ok ws: ping is answered with a pong
ok ws: fragmented message reassembled
ok ws: close handshake
ok ws: unmasked client frame is not echoed
ok http: server shuts down on request
```
