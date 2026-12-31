# Printing values of every basic type

Print an order line using the language's printing operations. There must be
exactly one operation that prints a value followed by a newline and one that
prints it without — both accepting text, integers, floating-point numbers and
booleans alike, with the value's type deciding how it is rendered. Printing a
compound value directly (a record with several fields) is not allowed; its text
has to be built explicitly.

The order is a record with name `widget`, quantity `3` and unit price `2.5`.
Print, one per line:

1. the text `order`;
2. the quantity;
3. the unit price;
4. whether the item is in stock (quantity greater than zero), as `true` or
   `false`;
5. a blank line;
6. `item: ` followed by the name, on one line, printed as two separate calls;
7. `total: ` followed by quantity times unit price as a floating-point number,
   likewise as two calls;
8. `<name> x<quantity> @ <unit price>`, built as formatted text.

Floating-point values print in their shortest form (`2.5`, not `2.500000`).

## Output

```text
order
3
2.5
true

item: widget
total: 7.5
widget x3 @ 2.5
```
