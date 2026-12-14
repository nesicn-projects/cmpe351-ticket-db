# Verification

Three things check this project, and all three are meant to fail loudly when
something is wrong.

| Command | Expected exit code |
|---|---|
| `./build.sh ticketdb` | `0` — the whole database is rebuilt from empty |
| `psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/20_tests.sql` | `0` — every constraint rejects what it must |
| the same, with any one constraint dropped | `3` — the test raises, psql stops |
| `python3 docs/verify_fds.py` | `0` — every normalization claim of Part B holds |
| `python3 docs/verify_fds.py --broken` | `1` — a corrupted dependency is detected |
| `python3 docs/verify_fds.py --self-test` | `0` — passes only if the corrupted input is caught |

From an empty database:

```bash
createdb ticketdb
./build.sh ticketdb                                                  # 0
psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/20_tests.sql ; echo $?    # 0, 30 PASS lines
psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/10_queries.sql ; echo $?  # 0
python3 docs/verify_fds.py ; echo $?                                 # 0
python3 docs/verify_fds.py --broken ; echo $?                        # 1
```

On Windows `psql` is not on PATH in `cmd`, so build.sh takes its location from
an environment variable:

```bash
PSQL="/c/Program Files/PostgreSQL/18/bin/psql.exe" ./build.sh ticketdb
```

`build.sh` rebuilds everything from empty in about **one second** on the test
machine, well inside the two-minute limit. The performance data of Part F is a
separate script and is not part of this timing.

The tests run against the built database, not against a bare schema: they
create their own rows, work only on those, and roll everything back at the end,
so the database is unchanged and the suite can be run again at once. Running it
on a schema with no sample data gives the same 30 `PASS` lines.

## The build is reproducible

`sql/06_seed.sql` never calls `random()`. Every value comes from
`generate_series` and plain arithmetic, so two builds produce byte-for-byte the
same data:

```
after the first  build:  411 bookings, total 2252301.13
after the second build:  411 bookings, total 2252301.13
```

That is why the expected row counts written above each query in
`sql/10_queries.sql` can be relied on.

## The negative cases

**A dropped constraint.** `sql/20_tests.sql` cannot pass by accident: if a
statement that must be rejected is accepted, the test raises an exception
itself. Dropping `venue_city_ck` and re-running the suite stops it at the first
test:

```
ERROR:  FAIL: a city outside the six was accepted
exit code 3
```

Restoring the constraint returns the suite to 30 `PASS` lines and exit code 0.

**A wrong setup error.** Catching the error class alone is not enough: a mistake
in a test's own fixture can raise the same class from a different constraint,
and the test would still print `PASS`. Every negative test therefore reads the
constraint that actually fired and fails unless it is the expected one:

```sql
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'seat_row_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of seat_row_ck', c;
    END IF;
```

Demonstration. Test 3 must be rejected by `seat_row_ck` (a malformed row label).
Changing its fixture to `('A', 999)` keeps the row label valid and breaks
`seat_number_ck` instead — a different constraint, still a `check_violation`:

| Version of the test | Result |
|---|---|
| before this check | `PASS  seat_row_ck  rejects a malformed row label`, exit code `0` — wrong |
| after this check | `ERROR:  FAIL: seat_number_ck fired instead of seat_row_ck`, exit code `3` |

The constraint name is also the more portable check. A violated
`ON DELETE RESTRICT` (test 4) raises `23001 restrict_violation` on PostgreSQL 18
but `23503 foreign_key_violation` on 16, while the constraint name is
`hall_venue_id_fkey` on both.

Two kinds of error carry no constraint name at all, so those tests check the
error class instead: a `NOT NULL` violation (`23502`) and a `WITH CHECK OPTION`
violation (`44000`, test 29). In both cases the class is specific enough on its
own.

**A consistency check inside the data.** Query 8 of `sql/10_queries.sql`
recomputes every booking's total from its lines, its promo discount, the 10.00
TRY service fee and 20 % VAT, and returns the bookings where the stored total
disagrees. On correct data it returns **no rows**. It is written as an ordinary
query on purpose, so the grader can run it without any setup.

**A corrupted dependency.** `--broken` removes `category_code` from the
functional dependency `order_no, seat_code -> category_code, paid_price`. That
one missing attribute means `{order_no, seat_code}` no longer determines all 16
attributes of the legacy table, and three independent checks notice it: the
closure is 14 instead of 16, the candidate key comes out as `(category_code,
order_no, seat_code)` instead of `(order_no, seat_code)`, and `ORDER_LINE` is no
longer in BCNF. Exit code 1.

## What the sample data guarantees

Checked after every build:

| Rule | How it is kept |
|---|---|
| BR1 — one current status per seat per performance | the primary key of `seat_status`; every seat of the hall gets exactly one row |
| BR6 — the current status is the latest history row | every seat gets a creation row and every change its own row |
| BR6 — `seats_remaining` is the number of free seats | recomputed from `seat_status` at the end of the seed |
| BR9 — the booking total | computed once in the seed and re-checked by query 8 |
| BR8 — refunds never exceed payments | each refund is the amount of one of that booking's payments |
| BR5 — redemptions within the period and under the maximum | the promo code is chosen by the month of the booking |
| at least 3 performances ≥ 90 % sold | three cinema screenings sell 148 of their 160 seats |
| all activity inside 2026 | holds are never dated before 2 January 2026 |
