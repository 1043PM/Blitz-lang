# A traffic light

A traffic light is in one of four states: red, green, yellow, or off. Off is
final. Its events are:

- `go`: red → green
- `slow`: green → yellow
- `stop`: yellow → red
- `shutdown`: from red, green or yellow → off

An event fired from any other state must not change the light; it is refused
with the message
`Invalid transition: <event> cannot fire from the current state of TrafficLight`,
and the refusal must reach the caller as a failure it has to handle, not be
silently ignored. It must be impossible to build a light that has a state from
which off can never be reached, and this must be checked before the program
runs.

Start the light at red and print `start: red`. Then fire this event script,
one word per event:

`go slow stop go stop slow shutdown go`

For each event print the event name left-aligned in 8 characters, followed by
`-> <new color>` when it fires, or `-> refused, still <color> (<message>)` when
it is refused.

## Output

```text
start: red
go       -> green
slow     -> yellow
stop     -> red
go       -> green
stop     -> refused, still green (Invalid transition: stop cannot fire from the current state of TrafficLight)
slow     -> yellow
shutdown -> off
go       -> refused, still off (Invalid transition: go cannot fire from the current state of TrafficLight)
```
