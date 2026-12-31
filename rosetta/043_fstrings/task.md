# Formatting an order summary

An order has an id (255), a customer name (`Ada`), a priority that is one of
`Low`, `Normal` or `Urgent` (this one is `Urgent`), a line item made of a SKU
(`BLZ-7`) and a quantity (3), and a unit price (19.99).

Print a summary of the order, one labelled line per value, building each line
by embedding values directly in a template string. Each embedded value must be
rendered according to its own type without the program choosing a converter by
hand; where a line needs a specific format, the format is written next to the
value in the template and decides the rendering.

- `customer:` the customer name;
- `line:` the quantity, ` x `, and the SKU;
- `item:` the whole line item in the form `Item { sku: "BLZ-7", qty: 3 }` (text
  fields quoted);
- `priority:` the priority's name;
- `next id:` the id plus one;
- `subtotal:` unit price times quantity, with two decimals;
- `with tax:` the subtotal times 1.08, with two decimals;
- `id in hex:` the id in lowercase hexadecimal with a `0x` prefix;
- `id in bin:` the id in binary with a `0b` prefix;
- `invoice:` the id zero-padded to eight digits;
- `qty right:` and `qty left:` the quantity padded with spaces to width 6,
  right-aligned and left-aligned, inside square brackets.

Labels are padded so the values start in the same column, as shown below.

## Output

```text
customer:  Ada
line:      3 x BLZ-7
item:      Item { sku: "BLZ-7", qty: 3 }
priority:  Urgent
next id:   256
subtotal:  59.97
with tax:  64.77
id in hex: 0xff
id in bin: 0b11111111
invoice:   00000255
qty right: [     3]
qty left:  [3     ]
```
