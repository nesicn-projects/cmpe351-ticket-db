Scenario: S4 — Event Ticketing
 
Ladin Tickets, schema `ticket`.
 
# CMPE 351 · Project 03 — Event Ticketing Database
 
A PostgreSQL database for Ladin Tickets: venues and seat maps, events and
performances, bookings with holds and promo codes, payments and refunds,
check-in at the door, and the staff who run it all.
 
| | |
|---|---|
| Student | Hümeyra Nesibe Çetinkaya |
| Scenario | S4 — Event Ticketing |
| Schema | `ticket` |
| PostgreSQL | 18 |
 
## Repository layout
 
```
README.md              this file
docs/01_requirements.md    Part A — actors, tasks, assumptions, BR1–BR12 enforcement
docs/02_er_diagram.md      Part A — how to read the ER diagram, modelling decisions
docs/er.dot                ER diagram source (Graphviz)
docs/ER.pdf, docs/ER.svg   ER diagram v1, rendered
docs/03_normalization.md   Part B — B1 mapping, B2 legacy export, B3 3NF-not-BCNF, B4 own tables
docs/verify_fds.py         checks every normalization claim of Part B
docs/verification.md       recorded output of the checks, with their exit codes
build.sh                   rebuilds the whole database from empty
sql/00_reset.sql           drops only this project's schema and roles
sql/01_schema.sql          tables, domains, enums and constraints
sql/02_functions.sql       seat_map, booking_amounts, booking_total, promo_uses_left, five procedures
sql/03_triggers.sql        the triggers of BR1, BR3, BR4/BR9, BR5, BR8 and BR11
sql/04_views.sql           the five required views
sql/05_security.sql        roles, privileges and row-level security
sql/06_seed.sql            sample data for the whole of 2026
sql/10_queries.sql         the twenty queries of the scenario
sql/20_tests.sql           negative and positive tests for the constraints
sql/21_security_tests.sql  one allowed and one denied action for every role
perf/                      (final) performance data generator
concurrency/               (final) the four concurrency experiments
```
 
## Milestones
 
The fixed milestone dates were removed from the assignment on 1 December 2026;
each entry is submitted when it is ready, up to the end of the term.

| Tag | Contents |
|---|---|
| `m1` | Requirements document, ER diagram v1, Part B2 and B3 |
| `m2` | Schema with all constraints, sample data, `build.sh`, queries 1–20, views |
| `v1.0` | Functions, procedures, triggers, indexes, concurrency, security, tests, report, video |
 
## Building the database

`build.sh` creates everything in an empty database, every file with
`psql -v ON_ERROR_STOP=1`, so the first error stops the build. It skips the
files of the final submission until they exist, and runs `ANALYZE` at the end.
A full rebuild takes about two seconds; the performance data of Part F is a
separate script and is not part of it. Run it as a superuser such as
`postgres`: it creates the roles.

```bash
createdb ticketdb
PGUSER=postgres ./build.sh ticketdb
```

`psql` is not on PATH in `cmd` on Windows, so from Git Bash give its location:

```bash
PGUSER=postgres PSQL="/c/Program Files/PostgreSQL/18/bin/psql.exe" ./build.sh ticketdb
```

The files are UTF-8, and `build.sh` sets `PGCLIENTENCODING=UTF8` so that a
Windows console's own code page cannot mangle the Turkish names in the sample
data; `sql/10_queries.sql`, `sql/20_tests.sql` and `sql/21_security_tests.sql`
set it themselves for the same reason.

## The sample data

`sql/06_seed.sql` fills the database with a full year of 2026: 6 venues in 5
cities, 12 halls, 2,540 seats, 40 events over 120 performances, 300 customers,
53 staff, 411 bookings with 1,344 tickets, payments, refunds, promo codes,
check-ins and the complete seat-status history — 24,216 seat statuses and
26,936 history rows.

The seed inserts only the facts: the seat map goes in as history rows and the
booking lines go in without a price. The triggers derive the current seat
status, `seats_remaining`, the ticket price and the booking total, so loading
the sample data exercises them on 27,000 rows.

It never calls `random()`: every value comes from `generate_series` and plain
arithmetic, so two builds produce exactly the same rows. That is why the
expected row count written above each query in `sql/10_queries.sql` can be
relied on.

## Calling the procedures

On a freshly built database, seats 218 and 219 of performance 2 are free
(`BOX-A2` and `BOX-A3`), and the new booking gets number 412:

```sql
SET search_path = ticket;
INSERT INTO booking (performance_id, customer_id, channel)
    VALUES (2, 1, 'ONLINE') RETURNING booking_id;           -- 412
CALL hold_seats(412, ARRAY[218, 219]);                       -- BR1, BR2
CALL confirm_booking(412);                                   -- BR2: CONFIRMED, total 4516.80
SELECT * FROM seat_map(2) WHERE label IN ('BOX-A2', 'BOX-A3');  -- both SOLD
```

`move_booking(booking, new_performance, seats)` moves a confirmed booking to
another performance of the same event (BR7), and `cancel_booking(booking)`
cancels a held or confirmed one and gives its seats back (BR3). `check_in_ticket(booking, ticket,
gate)` finds the door staff member by the database login that calls it
(`staff.login_name`) and accepts only tickets of that person's venue; the demo
login `door_demo` is door staff at venue 1. Every procedure is all-or-nothing:
a failed call leaves no partial change.

## Running the queries

```bash
psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/10_queries.sql
```

Each of the twenty queries is one `SELECT`, with a comment giving the business
question and the number of rows it returns on this data. Query 8 is the
consistency check of BR9 and must return no rows at all.
 
## Rendering the ER diagram
 
```bash
dot -Tpdf docs/er.dot -o docs/ER.pdf
dot -Tsvg docs/er.dot -o docs/ER.svg
```
 
## Verifying the normalization (Part B)
 
`docs/verify_fds.py` recomputes the attribute closures, candidate keys and normal
forms claimed in `docs/03_normalization.md` and fails if any of them is wrong.
Needs Python 3 only.
 
```bash
python3 docs/verify_fds.py              # expected: ALL CHECKS PASSED, exit code 0
python3 docs/verify_fds.py --broken     # corrupted input: must print FAIL lines, exit code 1
python3 docs/verify_fds.py --self-test  # passes only if the corrupted input is caught
```
 
`--broken` removes `category_code` from the dependency
`order_no, seat_code -> category_code, paid_price`. Then `{order_no, seat_code}`
no longer reaches all 16 attributes, so the closure check, the candidate-key check
and the BCNF check of `ORDER_LINE` all fail.
 
## Running the constraint tests

`sql/20_tests.sql` tries to break each constraint in turn and prints `PASS` when
the database rejects the change. If a statement that should fail is accepted, the
test raises an exception and `psql` stops with a non-zero exit code, so a missing
constraint cannot pass unnoticed. Everything runs in one transaction that is
rolled back, so the script changes nothing and can be re-run.

Each negative test also reads the constraint that actually fired, with
`GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME`, and fails unless it is the one
the test is about — so a mistake in the test's own setup cannot pass it. The
tests find their own rows first and work only on those, which means they give
the same result on a bare schema and on the database `build.sh` has filled.

```bash
./build.sh ticketdb
psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/20_tests.sql   # expected: 64 PASS, exit code 0
```

| Command | Expected exit code |
|---|---|
| `psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/20_tests.sql` | `0` |
| the same, with any one constraint dropped | `3` |
| `psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/21_security_tests.sql` | `0` |
| the same, with any one privilege widened | `3` |
| `python3 docs/verify_fds.py` | `0` |
| `python3 docs/verify_fds.py --broken` | `1` |
| `python3 docs/verify_fds.py --self-test` | `0` |

`docs/verification.md` holds the recorded output of all of these, including a run
with `venue_city_ck` dropped, which fails at test 1 and exits with code 3, and a
run where a wrong test fixture makes a different constraint fire.

## Roles and security

`sql/05_security.sql` creates the seven `NOLOGIN` group roles of the scenario —
`ticket_admin`, `box_office_clerk`, `door_staff`, `event_planner`,
`finance_officer`, `marketing_officer`, `auditor` — and two demo logins that are
members of them: `clerk_demo` (box office) and `door_demo` (door staff at
venue 1). Nothing is open to `PUBLIC`; each role gets what its job needs, and
the top of the file says what that is. Clerks change seats only through the
procedures, only `finance_officer` and `ticket_admin` can read the contract
terms (BR12), and door staff see only the bookings of their own venue
(row-level security).

```bash
psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/21_security_tests.sql   # expected: 16 PASS, exit code 0
```

Every role gets one allowed and at least one denied action, and a denied one
prints PostgreSQL's own `permission denied for …` message. The demo logins'
password is `demo`, for the demo only:

```bash
psql -U clerk_demo -d ticketdb    # sells through the procedures
psql -U door_demo  -d ticketdb    # sees 47 bookings, all at venue 1
```

## AI tools

Claude (Anthropic) was used while preparing this project.
