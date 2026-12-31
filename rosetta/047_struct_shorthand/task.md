# Building, copying and taking apart a record

An account record has an owner (text), a region (text) and a balance
(integer).

1. Write a function that opens an account for a given owner and region with a
   starting balance of 100, where each of the three values is already held in a
   variable named exactly like the field it fills — without writing any field
   name twice.
2. Write a function that returns a copy of an account after a deposit: the
   balance increased by the amount and every other field copied unchanged. The
   copy must name only the field that changes, so a field added to the record
   later is carried over automatically.
3. Open an account for `ada` in `eu`, deposit 150 into a copy, and from that
   copy make another that differs only in its region, `us`.
4. Read fields back out of the records into variables, sometimes under the
   field's own name and sometimes under a new name, and print:

   - `opened:` the first account's owner and balance;
   - `deposit:` the balance before and after the deposit, and the region;
   - `moved:` the moved account's owner, region and balance;
   - `original untouched:` the first account's owner, region and balance,
     showing that neither copy changed it.

Labels are padded so the values line up, as shown below.

## Output

```text
opened:  ada with 100
deposit: 100 -> 250 in eu
moved:   ada now in us, balance still 250
original untouched: ada in eu with 100
```
