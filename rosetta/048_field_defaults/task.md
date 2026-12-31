# Configuration with declared defaults

A server configuration has a host (text, default `localhost`), a port
(integer, default 8080), a debug flag (default false) and a worker count (no
default, so 0 when not given). The defaults must be declared once, on the
fields themselves, and apply wherever a configuration is written out with
some fields left unspecified — there must be no separate "make a default
configuration" function to keep in step with them.

Build and print six configurations, one per line, as
`<label> Config { host: "<host>", port: <port>, debug: <flag>, workers: <n> }`
(labels padded as shown below):

1. `minimal:` only the worker count, 4, given;
2. `custom:` port 9000, debug true and 8 workers given; the host is left to
   its default;
3. `staging:` a copy of `custom` with only the host changed to `staging` —
   every other field comes from `custom`, not from the declared defaults;
4. `empty:` nothing given at all;
5. `heap:` allocated in a scoped memory region rather than on the stack, with
   only 2 workers given — defaults apply exactly as for the stack form;
6. `zeroed:` allocated in the same region by the raw zero-filling allocator,
   which does not apply defaults: every field is zero (empty text, 0, false).

## Output

```text
minimal: Config { host: "localhost", port: 8080, debug: false, workers: 4 }
custom:  Config { host: "localhost", port: 9000, debug: true, workers: 8 }
staging: Config { host: "staging", port: 9000, debug: true, workers: 8 }
empty:   Config { host: "localhost", port: 8080, debug: false, workers: 0 }
heap:    Config { host: "localhost", port: 8080, debug: false, workers: 2 }
zeroed:  Config { host: "", port: 0, debug: false, workers: 0 }
```
