# Parcel quotes

Price parcels for delivery. Two values are decided by case analysis, and the
program must be written so that forgetting a case is caught before it runs —
never by a parcel that silently gets an empty class or a zero rate.

- **size_class(weight)** — `small` below 500 g, `medium` below 2000 g,
  otherwise `large`.
- **zone_rate(zone)** — credits per started kilogram: `local` 5, `national` 9,
  `intl` 20. Any other zone is a failure with the message `unknown zone`.
- **price(zone, weight)** — `zone_rate(zone)` times the number of started
  kilograms (`ceil(weight / 1000)`); an unknown zone's failure passes through
  unchanged.

Quote these parcels in order: 300 g `local`, 1500 g `national`, 2000 g `intl`,
2001 g `intl`, 100 g `moon`. For each, print
`<weight> g to <zone>: <class>, <price> credits`, or
`<weight> g to <zone>: <message>` when pricing fails.

## Output

```text
300 g to local: small, 5 credits
1500 g to national: medium, 18 credits
2000 g to intl: large, 40 credits
2001 g to intl: large, 60 credits
100 g to moon: unknown zone
```
