# A report that outlives its sender

A producer thread builds a report and hands it to the main thread over a
channel. The report has an author (text), a list of text lines and an integer
total. The producer builds every piece of the report — the author text, each
line and the list itself — in a temporary memory region of its own, and
releases that region as soon as it has sent the report. The main thread must
still be able to read the whole report afterwards, and the channel's own
memory is also wiped before the report is printed. So the report must travel
by value, copied into memory the receiver owns; a message type containing a
reference back into the sender's memory must be rejected before the program
runs.

The producer builds lines 1 to 3 as `line <i>: <i*i> kg`, the total as the
sum of the squares (14), and the author `night shift` formed by joining
`night` and ` shift`.

The main thread receives the report into a region that outlives both the
producer's region and the channel's, waits for the producer to finish, wipes
the channel's region, and then prints
`report from <author>, <number of lines> lines, total <total>` followed by each
line indented by two spaces.

## Output

```text
report from night shift, 3 lines, total 14
  line 1: 1 kg
  line 2: 4 kg
  line 3: 9 kg
```
