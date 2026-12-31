# Blitzgotchi, a scripted virtual pet

A pet has a name, a hunger level, an energy level and a mood. The mood is a
finite state machine with the states happy, hungry, asleep, starved and
rehomed; starved and rehomed are final. Its only transitions are: happy to
hungry, hungry back to happy (eating), happy to asleep, asleep back to happy
(waking), hungry to starved, and any of happy, hungry or asleep to rehomed. The
transition graph must be checked before the program runs: every state is
reachable and every non-final state can reach a final one. The mood is part of
the pet record and is changed through it.

Each hour, first the pet's needs advance:

- asleep: hunger +10, energy +30; if energy reaches 100 it is capped at 100
  and the pet wakes (asleep to happy);
- otherwise: hunger +20 and energy -15; then, if hungry and hunger is at
  least 100, the pet starves; else if happy and hunger is at least 60, it
  becomes hungry; else if happy and energy is at most 40, it falls asleep.

Then, if the pet has a keeper and has not reached a final state, the keeper
acts on a fixed schedule — feed at hours 3 and 7, otherwise wait. Feeding does
nothing to a sleeping pet; otherwise it sets hunger to 0 and, if the pet is
hungry, makes it happy. No randomness and no delays: the run is reproducible.

Simulate two pets, each starting happy with hunger 0 and energy 100: `Blitzito`,
who has a keeper, and `Stray`, who has none. For each, print `== <name> ==`,
then for hours 1 to 10 the line
`hour <h>: <mood>, hunger <n>, energy <n>` with the hour right-aligned in two
characters and ` (fed)` appended when the keeper fed the pet that hour; stop
early after an hour in which the pet reached a final state. A pet still alive
after the run is rehomed. Finally print `ending: <mood>`. Moods print as
`happy`, `hungry`, `asleep`, `starved`, `rehomed`.

## Output

```text
== Blitzito ==
hour  1: happy, hunger 20, energy 85
hour  2: happy, hunger 40, energy 70
hour  3: happy, hunger 0, energy 55 (fed)
hour  4: asleep, hunger 20, energy 40
hour  5: asleep, hunger 30, energy 70
hour  6: happy, hunger 40, energy 100
hour  7: happy, hunger 0, energy 85 (fed)
hour  8: happy, hunger 20, energy 70
hour  9: happy, hunger 40, energy 55
hour 10: hungry, hunger 60, energy 40
ending: rehomed
== Stray ==
hour  1: happy, hunger 20, energy 85
hour  2: happy, hunger 40, energy 70
hour  3: hungry, hunger 60, energy 55
hour  4: hungry, hunger 80, energy 40
hour  5: starved, hunger 100, energy 25
ending: starved
```
