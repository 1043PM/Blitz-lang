# Defaults for missing values

Two kinds of value can be absent: the result of an operation that may fail,
and a reference that may be null. In both cases, supply a **default** in the
same expression, where the default must have the same type as the value it
stands in for (a number defaults to a number, text to text). The failure is
deliberately discarded here, not passed to the caller. A chain of references
that may each be null must stop at the first null and use the default,
without writing a null check per link.

**Port setting.** A settings table maps text keys to text values. The port a
service listens on is the `port` setting parsed as an integer; if the key is
missing, or its value is not an integer, the port is `8080`. Print:

- `port (set to 9000): <port>` for a table where `port` is `9000`
- `port (set to "ninety"): <port>` for a table where `port` is `ninety`
- `port (not set): <port>` for a table with no `port` key

**Timeout setting.** The request timeout, in seconds, comes from the first
of these that has a value: the user's settings table, the system's settings
table, and finally `30`. The system table is consulted only when the user's
has no `timeout` key. Print:

- `timeout (user 5, system 60): <timeout>` when the user's table says `5` and
  the system's says `60`
- `timeout (system 60): <timeout>` when only the system's table has a timeout
- `timeout (neither): <timeout>` when neither has one

**Location.** An employee has a name and a reference to an address, which may
be null; an address has a city and a floor number. An employee's location is
`<city>, floor <floor>`, using `unknown city` when the city cannot be reached
and `0` when the floor cannot be reached. Print `<label>: <location>` for:

- `ada`, whose address is Lisbon, floor 3
- `alan`, whose address reference is null
- `nobody`, where the employee reference itself is null

## Output

```text
port (set to 9000): 9000
port (set to "ninety"): 8080
port (not set): 8080
timeout (user 5, system 60): 5
timeout (system 60): 60
timeout (neither): 30
ada: Lisbon, floor 3
alan: unknown city, floor 0
nobody: unknown city, floor 0
```
