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

Restoring the constraint returns the suite to 16 `PASS` lines and exit code 0.

**A corrupted dependency.** `--broken` removes `category_code` from the functional
dependency `order_no, seat_code -> category_code, paid_price`. That one missing
attribute means `{order_no, seat_code}` no longer determines all 16 attributes of
the legacy table, and three independent checks notice it: the closure is 14
instead of 16, the candidate key comes out as `(category_code, order_no,
seat_code)` instead of `(order_no, seat_code)`, and `ORDER_LINE` is no longer in
BCNF. Exit code 1.
