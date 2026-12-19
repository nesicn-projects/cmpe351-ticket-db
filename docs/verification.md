# Verification

Four things check this project, and all four are meant to fail loudly when
something is wrong.

| Command | Expected exit code |
|---|---|
| `./build.sh ticketdb` | `0` — the whole database is rebuilt from empty |
| `psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/20_tests.sql` | `0` — every constraint rejects what it must |
| the same, with any one constraint dropped | `3` — the test raises, psql stops |
| `psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/21_security_tests.sql` | `0` — every role can do its job and nothing more |
| the same, with any one privilege widened | `3` — the test raises, psql stops |
| `python3 docs/verify_fds.py` | `0` — every normalization claim of Part B holds |
| `python3 docs/verify_fds.py --broken` | `1` — a corrupted dependency is detected |
| `python3 docs/verify_fds.py --self-test` | `0` — passes only if the corrupted input is caught |

From an empty database:

```bash
createdb ticketdb
./build.sh ticketdb                                                  # 0
psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/20_tests.sql ; echo $?    # 0, 64 PASS lines
psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/21_security_tests.sql ; echo $?   # 0, 16 PASS lines
psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/10_queries.sql ; echo $?  # 0
python3 docs/verify_fds.py ; echo $?                                 # 0
python3 docs/verify_fds.py --broken ; echo $?                        # 1
```

On Windows `psql` is not on PATH in `cmd`, so build.sh takes its location from
an environment variable:

```bash
PSQL="/c/Program Files/PostgreSQL/18/bin/psql.exe" ./build.sh ticketdb
```

`build.sh` rebuilds everything from empty in about **two seconds** on the test
machine, well inside the two-minute limit. It has to run as a superuser, because
it creates the roles. The performance data of Part F is a
separate script and is not part of this timing.

The tests run against the built database, not against a bare schema: they
create their own rows, work only on those, and roll everything back at the end,
so the database is unchanged and the suite can be run again at once. Running it
on a schema with no sample data gives the same 64 `PASS` lines.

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

Restoring the constraint returns the suite to 64 `PASS` lines and exit code 0.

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

**An empty result is not a passed test.** A query that may legitimately come
back empty has to be checked on two data sets: one where nothing matches, and
one where exactly one row does, so that the key it returns can be compared with
the key that was broken on purpose. Otherwise a query that returns nothing
because it is wrong is indistinguishable from one that returns nothing because
the data is clean. Tests 40 to 43 do this for the two queries that can be
empty — query 8 (the BR9 consistency check) and query 14 (the relational
division). The data sets are the tests' own rows, so they are the same whether
the database has been seeded or not.

Three deliberately broken versions show that each data set catches a different
fault:

| Fault introduced | Which test catches it |
|---|---|
| the promo discount dropped from query 8's formula | the **empty-set** test: `query 8 found 83 disagreeing bookings on correct data`, exit 3 |
| `WHERE false` — query 8 can never match anything | only the **single-match** test: `one broken booking produced 0 rows, not 1`, exit 3. The empty-set test passes it, wrongly. |
| query 14 written as "covers **any** section" instead of every section | only the **partial-match** test: `1 usher(s) counted as covering a hall they only half cover`, exit 3 |

The second row is the point of the whole section: on clean data, a query that is
broken that way looks exactly like a correct one, and only a data set with a
known single match tells them apart.

The third row is why there are three data sets and not two. The cinema hall used
for the single-match case has one section, so there "every section" and "any
section" mean the same thing; the wrong query passes. Test 44 runs the same
division on a hall with two sections where the usher covers one of them, and
that is what separates them.

**One change, three effects, checked together.** Tests 45 and 46 take a booking
with two tickets, built the way the system builds one (seats only through
history rows, lines with no price, totals from the triggers), and then change
one of the two lines: the price list moves from 500.00 to 650.00, and one
ticket is released. The test then checks the three results at once:

| What | Expected after the change |
|---|---|
| the total | `612.00` — one ticket at the **500.00 it was bought for** (BR4), plus fee and VAT |
| the released seat | `AVAILABLE`, no booking; `seats_remaining` back up by one |
| the other seat | still `SOLD` to the same booking |
| the audit log | exactly **one** new row, the price change, `500.00 -> 650.00`; nothing for the release, which BR11 does not cover |

The first time it ran, it failed:

```
PASS  two-line booking      both seats SOLD, lines priced, total 1224.00
ERROR:  FAIL: after one line left, the total is 1224.00 instead of 612.00
exit code 3
```

The total trigger fired on `INSERT` and `UPDATE` of a line but not on `DELETE`,
so a booking that lost a ticket went on charging for both. Taking back a promo
code had the same gap. The fix moved BR9's formula into one function,
`booking_total()` in `sql/02_functions.sql`, and gave the total five triggers
that all call it: a line added, changed or removed, and a promo code redeemed
or removed. Test 47 covers the promo removal. After the fix the suite returns
to 47 `PASS` lines, and the sample data comes out byte-for-byte the same as
before (411 bookings, total 2 252 301.13), which shows the function computes
exactly what the old trigger did.

Query 8 deliberately keeps its own copy of the formula rather than calling
`booking_total()`: if the function were wrong, the stored totals and the check
would be wrong in the same way and the check would see nothing.

**A line leaves, then the promo code leaves.** BR9's total is made of parts,
and a wrong part can hide inside a right-looking total. `booking_amounts()` in
`sql/02_functions.sql` therefore returns every part on its own — subtotal,
discount, fee, VAT, total — and `booking_total()` is its last column. Test 61
takes one booking of three tickets (750 + 500 + 250) with the 20 % code and
checks the subtotal, the discount, the total and the stored total after each
step:

| Step | Subtotal | Discount | Fee | VAT | Total |
|---|---|---|---|---|---|
| three tickets, 20 % code | 1500.00 | 300.00 | 30.00 | 246.00 | **1476.00** |
| the 500.00 ticket removed | 1000.00 | 200.00 | 20.00 | 164.00 | **984.00** |
| the promo code removed | 1000.00 | 0.00 | 20.00 | 204.00 | **1224.00** |

The discount is a percentage of the lines, so it has to shrink with them in
step 1 and vanish in step 2; nothing about it is stored, so it cannot go stale.
The stored total can, and the test catches it at the exact step. Run on its own
with one trigger dropped:

| Trigger dropped | Result |
|---|---|
| `booking_line_total_ad` | `FAIL: step 1 stored total is 1476.00, not 984.00`, exit 3 |
| `redemption_total_ad` | `FAIL: step 2 stored total is 984.00, not 1224.00`, exit 3 |

In both runs the computed subtotal and discount were still right; only the
stored total was left behind, and the message says which step and which amount.

Splitting VAT out did not change a single total. The sample data still sums to
2 252 301.13, and the old one-line formula and the new step-by-step one agree on
every subtotal from 0.00 to 2000.00 (in steps of 0.07), at twelve discount
rates and zero to four tickets — 1.7 million cases, no difference.

**Payments and refunds.** BR8 and the second half of BR9 were the last two
business rules nothing enforced. Two `BEFORE INSERT` triggers now do: a
payment is refused if the booking's payments would add up to more than its
total, and a refund is refused if the booking's refunds would add up to more
than was paid. Tests 62 and 63 try both one kurus over the limit and then
exactly up to it — the first is refused, the second accepted. The sample
data's 433 payments and 30 refunds all pass through the same triggers.

**A cancelled booking gives its seats back.** BR3 says an expired or cancelled
booking releases its seats, and nothing did that: cancelling a confirmed
booking left its four seats `SOLD` to it and `seats_remaining` where it was.
The booking-status trigger now writes one history row per seat of such a
booking, so the seat trigger frees each seat and counts it back (BR6). A
small fifth procedure, `cancel_booking`, is how a box-office clerk cancels.
Test 64 cancels a confirmed booking with it, holds the same two seats for a
second booking —
which only works if they really came back — lets that hold expire, and checks
that both seats are free and `seats_remaining` is where it started. With the
release taken out again, the suite stops at test 64, exit 3:

```
ERROR:  seat TBOX-E1 of performance 123 is SOLD to booking 421, cannot hold it for booking 422
```

**The procedures, and a failure in the middle.** Tests 48 to 60 cover the
three functions and the four procedures of `sql/02_functions.sql`. A refusal
names the object and the numbers involved, in the form the assignment asks for:

```
seat TBOX-E1 of performance 139 is SOLD to booking 429, cannot hold it for booking 430
ticket 1 of booking 435 was already checked in at 10:58 at gate A
```

Each procedure is one atomic unit: it has no `COMMIT` inside and never
swallows its own error, so a failed `CALL` is undone completely. Here it is on
a freshly built database, at the `psql` prompt. Booking 412 is new; seat 217
of performance 2 is free and seat 221 is sold, and `hold_seats` holds the
first before it reaches the second:

```
--- before
 seat_id |  seat  |   state   | booking_id
     217 | BOX-A1 | AVAILABLE |
     221 | BOX-A5 | SOLD      |        230
 seats_remaining = 220

CALL hold_seats(412, ARRAY[217, 221]);
ERROR:  seat BOX-A5 of performance 2 is SOLD to booking 230, cannot hold it for booking 412

--- after the failed CALL
     217 | BOX-A1 | AVAILABLE |
     221 | BOX-A5 | SOLD      |        230
 lines of booking 412 = 0
 seats_remaining = 220
```

BOX-A1 had been held, had become line 1 of booking 412 and had taken a seat
off `seats_remaining` before the error; none of that survived. Tests 55 and 58 check the same thing for `hold_seats`
and for `move_booking`, where ticket 1 is moved before ticket 2 fails.

The test that guards this can fail. A "best effort" `hold_seats` that skips a
seat it cannot hold instead of failing — the usual way atomicity gets lost —
stops the suite at test 54 with `FAIL: a sold seat was held for another
booking`, exit 3.

`check_in_ticket` contains the project's nested `BEGIN … EXCEPTION` block. It
does not look for an earlier check-in before inserting, because two gates
scanning the same ticket at once could both look and both insert; it inserts
and lets the primary key of `check_in` decide. Entering the `EXCEPTION`
clause rolls back to the savepoint PostgreSQL set at the block's `BEGIN`, so
the failed insert leaves nothing, and the clause turns the bare key violation
into the message above.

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

## Security

`sql/21_security_tests.sql` takes each of the seven roles with `SET ROLE` and
tries one thing the role is there for and at least one it is not. The clerk
and the door staff are first logged in as the demo users with
`SET SESSION AUTHORIZATION`, because `check_in_ticket` and the row-level
security policy go by the user who logged in (`session_user`), not by the role
in use (`current_user`). On a freshly built database:

```
=== ticket_admin ===
PASS  ticket_admin       allowed  changes prices; the audit log names ticket_admin
PASS  ticket_admin       denied   DELETE FROM audit_log: permission denied for table audit_log

=== box_office_clerk (logged in as clerk_demo) ===
PASS  box_office_clerk   allowed  sells two seats with a promo code, takes the payment, then cancels and refunds
PASS  box_office_clerk   denied   UPDATE seat_status: permission denied for table seat_status

=== door_staff (logged in as door_demo) ===
PASS  door_staff         allowed  sees 47 bookings, all at venue 1, reads the seat map, checks one in
PASS  door_staff         denied   INSERT INTO check_in: permission denied for table check_in
PASS  door_staff (RLS)   cannot see booking 1 of another venue; check-in refused: "booking 1 is at venue 5, but door_demo works at venue 1"

=== event_planner ===
PASS  event_planner      allowed  adds a performance and changes prices
PASS  event_planner      denied   UPDATE performance SET seats_remaining: permission denied for table performance

=== finance_officer ===
PASS  finance_officer    allowed  registers an organizer, reads and raises a commission rate (BR12), records a refund
PASS  finance_officer    denied   CALL hold_seats: permission denied for procedure hold_seats

=== marketing_officer ===
PASS  marketing_officer  allowed  creates a promo code and reads the organizer directory
PASS  marketing_officer  denied   reading commission_rate (BR12): permission denied for table organizer

=== auditor ===
PASS  auditor            allowed  reads the audit log (4 price changes by event_planner), no contract terms
PASS  auditor            denied   UPDATE booking: permission denied for table booking
PASS  auditor            denied   reading commission_rate (BR12): permission denied for table organizer

All security tests finished: every line above is PASS.
```

**Every denial can fail.** Each test was re-run on a copy of the database with
the one privilege it is about widened. Every run stopped at that test, exit 3:

| Widened on purpose | The run stops with |
|---|---|
| `GRANT DELETE ON audit_log TO ticket_admin` | `FAIL: ticket_admin could delete from the audit log` |
| `GRANT UPDATE ON seat_status TO box_office_clerk` | `FAIL: box_office_clerk could write seat_status` |
| `ALTER FUNCTION trg_booking_total() SECURITY INVOKER` | `permission denied for table booking` (in the clerk's sale) |
| door staff policy `USING (true)` | `FAIL: door_demo sees 413 bookings, 366 of them at other venues` |
| door staff policy `USING (false)` | `FAIL: door_demo sees 0 bookings, 0 of them at other venues` |
| the venue check taken out of `check_in_ticket` | `FAIL: door_demo checked in booking 1 of another venue` |
| `GRANT INSERT ON check_in TO door_staff` | `FAIL: door_staff could write check_in directly` |
| `GRANT UPDATE ON performance TO event_planner` | `FAIL: event_planner could write seats_remaining` |
| `GRANT EXECUTE ON PROCEDURE hold_seats TO PUBLIC` | `FAIL: finance_officer could call hold_seats` |
| `GRANT SELECT ON organizer TO marketing_officer` | `FAIL: marketing_officer could read commission rates` |
| auditor's audit-log policy `USING (true)` | `FAIL: the auditor sees 4 price and 1 contract changes` |
| `GRANT UPDATE ON booking TO auditor` | `FAIL: the auditor could change a booking` |
| `GRANT SELECT ON organizer TO auditor` | `FAIL: the auditor could read commission rates` |

Every denied statement is one that would have worked if it were allowed: the
clerk tries to block every free seat, finance tries to fill a booking that is
really waiting for seats. So a widened privilege shows up as the test's own
`FAIL`, not as some unrelated error.

Two of these rows explain a design choice. The total trigger is
`SECURITY DEFINER` because otherwise it writes the total with the clerk's rights,
and the clerk has none on totals. `check_in_ticket` compares the two venues
itself because it runs as its owner, whom row-level security does not filter.

**Who is recorded.** Inside a `SECURITY DEFINER` procedure `current_user` is the
owner, so `hold_seats` writes `session_user` into the seat history. After
`clerk_demo` holds a seat, the history row says `changed_by = clerk_demo`.

**Roles belong to the server, not to one database.** If another database on the
same server grants anything to `ticket_admin`, `DROP ROLE` cannot work. The
first version of `00_reset.sql` stopped there, and so did the build:

```
psql:sql/00_reset.sql:19: ERROR:  role "ticket_admin" cannot be dropped because some objects depend on it
```

The reset now keeps such a role, and `05_security.sql` creates a role only if
it is missing. Built next to another database that uses the roles:

```
NOTICE:  role ticket_admin is still used by another database; keeping it
...
done in 2s
```

Both databases then pass `sql/21_security_tests.sql`, and either can be rebuilt
without breaking the other.

## The Turkish names survive a Windows console

Every file in this repository is UTF-8. On Windows `psql` takes its client
encoding from the console code page, which on a Turkish system is WIN1254, and
then it reads the files wrongly. The sample data stops the build at the first
`ş`:

```
psql:sql/06_seed.sql:30: ERROR:  character with byte sequence 0x9e in encoding "WIN1254" has no equivalent in encoding "UTF8"
```

The quieter half of the problem is worse: `ı` and `ö` do exist in WIN1254, so a
venue called `Ladin Sahne Kadıköy` would have gone in without any error and
without being that name any more.

`build.sh` therefore sets `PGCLIENTENCODING=UTF8` for every file it runs, and
the three files a person runs by hand — `10_queries.sql`, `20_tests.sql`,
`21_security_tests.sql` — begin with `\encoding UTF8`, so they are right in
pgAdmin's PSQL Tool as well. Re-run with the Turkish code page forced on the
whole build, it now behaves exactly as it does anywhere else:

```
PGCLIENTENCODING=WIN1254 ./build.sh ticketdb      # done in 2s, exit 0
sql/20_tests.sql           64 PASS, exit 0
sql/21_security_tests.sql  16 PASS, exit 0
411 bookings, total 2252301.13
Ladin Kongre Merkezi | Ladin Sahne Kadıköy | Başkent Gösteri Merkezi | Körfez Sahne
```

## What the sample data guarantees

Checked after every build:

| Rule | How it is kept |
|---|---|
| BR1 — one current status per seat per performance | the primary key of `seat_status`; every seat of the hall gets exactly one row |
| BR6 — the current status is the latest history row | every seat gets a creation row and every change its own row |
| BR6 — `seats_remaining` is the number of free seats | kept by the seat-history trigger, row by row |
| BR9 — the booking total | written by the total triggers and re-checked by query 8 |
| BR8 — refunds never exceed payments | each refund is the amount of one of that booking's payments, and the refund trigger checks it |
| BR5 — redemptions within the period and under the maximum | the promo code is chosen by the month of the booking, and the redemption trigger checks it |
| at least 3 performances ≥ 90 % sold | three cinema screenings sell 148 of their 160 seats |
| all activity inside 2026 | holds are never dated before 2 January 2026 |

Since the triggers arrived, the seed no longer sets any of this itself. It
inserts the seat map as `seat_status_history` rows and the booking lines with
no price at all; the triggers of `sql/03_triggers.sql` derive `seat_status`,
`performance.seats_remaining`, the ticket price and the booking total from
them. Building the sample data is therefore also a 27,000-row test of those
triggers, and query 8 stays a genuinely independent check instead of repeating
the seed's own arithmetic.

A trigger refuses with `RAISE EXCEPTION`, which carries no constraint name, so
tests 31 to 39 check the message text instead, and re-raise the test's own
`FAIL` first so that it cannot be swallowed by the same handler.
