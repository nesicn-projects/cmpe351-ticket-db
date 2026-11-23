Scenario: S4 — Event Ticketing

Ladin Tickets, schema `ticket`.

# CMPE 351 · Project 03 — Event Ticketing Database

A PostgreSQL database for Ladin Tickets: venues and seat maps, events and
performances, bookings with holds and promo codes, payments and refunds,
check-in at the door, and the staff who run it all.

| | |
|---|---|
| Student | nesicn |
| Scenario | S4 — Event Ticketing |
| Schema | `ticket` |
| PostgreSQL | 17 |

## Repository layout

```
README.md              this file
docs/01_requirements.md    Part A — actors, tasks, assumptions, BR1–BR12 enforcement
docs/02_er_diagram.md      Part A — how to read the ER diagram, modelling decisions
docs/er.dot                ER diagram source (Graphviz)
docs/ER.pdf, docs/ER.svg   ER diagram v1, rendered
docs/03_normalization.md   Part B — B1 mapping, B2 legacy export, B3 3NF-not-BCNF, B4 own tables
sql/                       (M2) schema, functions, triggers, views, queries, tests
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

## AI tools

Claude (Anthropic) was used while preparing this project. A full statement of
what it was used for is kept in `docs/REPORT.pdf` for the final submission.
