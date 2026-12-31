# Arithmetic expression evaluator

Evaluate integer arithmetic expressions written in ordinary infix notation, in
three separate stages whose contracts with one another are the point of the
exercise.

## Grammar

Non-negative decimal integer literals, the binary operators `+ - * /` and
parentheses. Spaces anywhere are ignored. Multiplication and division bind more
tightly than addition and subtraction; operators of equal binding power
associate to the LEFT (`8-3-2` means `(8-3)-2`). Division truncates toward
zero. Arithmetic is on 64-bit signed integers.

## The stages

1. **Tokenize** the text. Consecutive digits form ONE number token. Any
   character outside the grammar makes the whole expression an error — it is
   never silently dropped. A literal too large for 64 bits is an error, never a
   wrapped value.
2. **Reorder** the tokens into reverse Polish order (the shunting-yard
   algorithm). A parenthesis with no partner, on either side, is an error.
3. **Evaluate** the reverse Polish sequence. An operator takes the two most
   recent values; the one taken first is the RIGHT operand. Division by zero is
   an error; so is an arithmetic result that does not fit in 64 bits, and so is
   a sequence that leaves fewer or more than one value.

A driver runs the three stages in order and hands the FIRST failure of any
stage to its caller unchanged. An empty expression is an error.

## Error messages

`unexpected character`, `number too large`, `unmatched left parenthesis`,
`unmatched right parenthesis`, `missing operand`, `missing operator`,
`divide by zero`, `empty expression`.

## The program

Evaluate each of these seventeen inputs, in order (the ninth has a leading and a
trailing space; the last is empty), and print `"<input>" = <value>` or
`"<input>" -> error: <message>`:

`1+2*3`, `(1+2)*3`, `10-4/2`, `2*(3+4)-5`, `100/7`, `8-3-2`, `2*3*4`, `((7))`,
` 12 * ( 3 + 4 ) `, `1/0`, `1+`, `(1+2`, `1+2)`, `12 3`, `1$2`,
`99999999999999999999`, and the empty string.

## Output

```text
"1+2*3" = 7
"(1+2)*3" = 9
"10-4/2" = 8
"2*(3+4)-5" = 9
"100/7" = 14
"8-3-2" = 3
"2*3*4" = 24
"((7))" = 7
" 12 * ( 3 + 4 ) " = 84
"1/0" -> error: divide by zero
"1+" -> error: missing operand
"(1+2" -> error: unmatched left parenthesis
"1+2)" -> error: unmatched right parenthesis
"12 3" -> error: missing operator
"1$2" -> error: unexpected character
"99999999999999999999" -> error: number too large
"" -> error: empty expression
```
