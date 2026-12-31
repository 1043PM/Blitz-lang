# A door and its lock

An entry has a **door** (states: closed, open, off) and a **lock** (states:
locked, unlocked, off). The door opens from closed and closes from open; the
lock unlocks from locked and locks from unlocked; each can be shut down from
either of its working states to off, which is final.

**Safety property:** the door must never be open while the lock is locked. It
must be established for every sequence of events the two devices allow — not
just the sequence below — before the program runs, by restricting two events:
the door may open only while the lock is unlocked, and the lock may lock only
while the door is closed. The running program must obey the same two
restrictions the proof assumed: the two devices together form one entry,
`DoorLock`, and every event is fired through it, never on a device alone.

The controller starts with the door closed and the lock locked, and runs this
command script, one word per command:

`open unlock open lock close lock close unlock open`

For each command:

- `open` is refused with `DoorLock.door.open: guard lock.Unlocked is false`
  unless the lock is unlocked;
- `lock` is refused with `DoorLock.lock.lock: guard door.Closed is false`
  unless the door is closed;
- otherwise the command fires the matching event. An event fired from a state
  that does not allow it is refused with the device's own message:
  `Invalid transition: <event> cannot fire from the current state of <Device>`
  (here `Door` or `Lock`).

Print, per command, the command left-aligned in 6 characters followed by either
`-> door <state>, lock <state>` or `-> refused: <message>`. After every command,
check whether the door is open while the lock is locked; after the script print
`invariant held after every command: true` (or `false`).

Finally shut both devices down and print `shut down: door off, lock off`.

## Output

```text
open   -> refused: DoorLock.door.open: guard lock.Unlocked is false
unlock -> door closed, lock unlocked
open   -> door open, lock unlocked
lock   -> refused: DoorLock.lock.lock: guard door.Closed is false
close  -> door closed, lock unlocked
lock   -> door closed, lock locked
close  -> refused: Invalid transition: close cannot fire from the current state of Door
unlock -> door closed, lock unlocked
open   -> door open, lock unlocked
invariant held after every command: true
shut down: door off, lock off
```
