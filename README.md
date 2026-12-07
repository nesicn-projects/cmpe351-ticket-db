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
sql/00_reset.sql           drops only this project's schema and roles
sql/01_schema.sql          tables, domains, enums and constraints
sql/20_tests.sql           negative and positive tests for the constraints
perf/                      (final) performance data generator
concurrency/               (final) the four concurrency experiments
```
 
## Milestones
 
| Tag | Due | Contents |
|---|---|---|
| `m1` | 29 Nov 2026 | Requirements document, ER diagram v1, Part B2 and B3 |
| `m2` | 13 Dec 2026 | Schema with all constraints, sample data, `build.sh`, queries 1–20, views |
| `v1.0` | 27 Dec 2026 | Functions, procedures, triggers, indexes, concurrency, security, tests, report, video |
 
## Building the database
 
Not available yet — `build.sh` arrives with `m2`. It will create everything in an
empty database with:
 
```bash
./build.sh                 # psql -v ON_ERROR_STOP=1 …
```
 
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

```bash
createdb ticketdb
psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/00_reset.sql -f sql/01_schema.sql
psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/20_tests.sql   # expected: all PASS, exit code 0
```

| Command | Expected exit code |
|---|---|
| `psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/20_tests.sql` | `0` |
| the same, with any one constraint dropped | `3` |
| `python3 docs/verify_fds.py` | `0` |
| `python3 docs/verify_fds.py --broken` | `1` |
| `python3 docs/verify_fds.py --self-test` | `0` |

`docs/verification.md` holds the recorded output of all of these, including a run
with `venue_city_ck` dropped, which fails at test 1 and exits with code 3.

## AI tools
 
Claude (Anthropic) was used while preparing this project. A full statement of
what it was used for is kept in `docs/REPORT.pdf` for the final submission.
 
