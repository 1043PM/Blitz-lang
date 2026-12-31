# Temperature ranges per city

Write ONE "bounds" type — a lowest and a highest value — and ONE operation that
widens a bounds so it includes a new value. Both must be written once and work
for any element type that can be compared: this program uses them for integer
temperatures and for fractional rainfall amounts, without writing either twice
and without converting one kind of number into the other.

**Temperatures.** Readings arrive as (city, degrees) pairs, in this order:

| city | degrees |
|---|---|
| Oslo | 4 |
| Lima | 19 |
| Oslo | -3 |
| Lima | 24 |
| Oslo | 11 |

Keep a map from city name to that city's bounds. A city seen for the first time
gets bounds whose low and high are both its first reading; a later reading
widens the stored bounds. Also remember the order in which cities were first
seen. Then, for each city in that order, print
`<city>: <low> .. <high> C (spread <high - low>)`.

**Rainfall.** Start a bounds at 2.5 mm (low and high both 2.5), widen it with
0.75 and then with 6.25, and print `rain: <low> .. <high> mm` with both values to
two decimal places.

## Output

```text
Oslo: -3 .. 11 C (spread 14)
Lima: 19 .. 24 C (spread 5)
rain: 0.75 .. 6.25 mm
```
