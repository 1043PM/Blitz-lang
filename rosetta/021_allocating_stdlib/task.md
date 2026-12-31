# An aligned inventory report

There is no garbage collector: every string the program creates is allocated
in a memory region (an arena) that the program names explicitly. Build the
report so that each allocation's region is visible at the call — a growing
builder that is told its region once and then reuses it, and one-shot string
operations that are handed the region each time.

Items (name, quantity): `bolts` 120, `nuts` 75, `washers` 1300.

A report line is the name padded on the right with `.` to 10 characters,
followed by the quantity right-aligned (padded with spaces) in 5 characters.

The report is, line by line:

1. `INVENTORY` (the word `inventory` upper-cased);
2. a rule of 15 `-` characters;
3. one line per item, in the order above;
4. another rule of 15 `-`;
5. a line for `total` with the sum of the quantities.

Lines are separated by a newline, with no newline after the last one. Print
the report, then `report is <n> characters` with its length.

## Output

```text
INVENTORY
---------------
bolts.....  120
nuts......   75
washers... 1300
---------------
total..... 1495
report is 105 characters
```
