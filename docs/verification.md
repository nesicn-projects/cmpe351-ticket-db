# Verification

Two scripts check this project. Both are meant to be run, and both are meant to
fail loudly when something is wrong.

| Command | Expected exit code |
|---|---|
| `psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/20_tests.sql` | `0` — every constraint rejects what it must |
| the same, with any one constraint dropped | `3` — the test raises, psql stops |
| `python3 docs/verify_fds.py` | `0` — every normalization claim of Part B holds |
| `python3 docs/verify_fds.py --broken` | `1` — a corrupted dependency is detected |
| `python3 docs/verify_fds.py --self-test` | `0` — passes only if the corrupted input is caught |

From an empty database:

```bash
createdb ticketdb
psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/00_reset.sql -f sql/01_schema.sql
psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/20_tests.sql ; echo $?    # 0
python3 docs/verify_fds.py ; echo $?                                 # 0
python3 docs/verify_fds.py --broken ; echo $?                        # 1
```

## The negative cases

**A dropped constraint.** `sql/20_tests.sql` cannot pass by accident: if a
statement that must be rejected is accepted, the test raises an exception itself.
Dropping `venue_city_ck` and re-running the suite stops it at the first test:

```
ERROR:  FAIL: venue_city_ck accepted a city outside the six
exit code 3
```

Restoring the constraint returns the suite to 28 `PASS` lines and exit code 0.

**A corrupted dependency.** `--broken` removes `category_code` from the functional
dependency `order_no, seat_code -> category_code, paid_price`. That one missing
attribute means `{order_no, seat_code}` no longer determines all 16 attributes of
the legacy table, and three independent checks notice it: the closure is 14
instead of 16, the candidate key comes out as `(category_code, order_no,
seat_code)` instead of `(order_no, seat_code)`, and `ORDER_LINE` is no longer in
BCNF. Exit code 1.

**A wrong setup error.** Catching the error class alone is not enough: a mistake
in a test's own fixture can raise the same class from a different constraint, and
the test would still print `PASS`. Every negative test therefore reads the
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
| before this commit | `PASS  seat_row_ck  rejects a malformed row label`, exit code `0` — wrong |
| after this commit | `ERROR:  FAIL: seat_number_ck fired instead of seat_row_ck`, exit code `3` |

The constraint name is also the more portable check. A violated
`ON DELETE RESTRICT` (test 4) raises `23001 restrict_violation` on PostgreSQL 18
but `23503 foreign_key_violation` on 16, while the constraint name is
`hall_venue_id_fkey` on both.
