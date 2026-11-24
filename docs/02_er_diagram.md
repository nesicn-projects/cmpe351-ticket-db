# Part A — ER diagram v1

The diagram is `docs/ER.pdf` (source: `docs/er.dot`, rendered with Graphviz).
This file explains how to read it and why I modelled the four required cases the
way I did.

```bash
dot -Tpdf docs/er.dot -o docs/ER.pdf
```

---

## 1. Notation

I use crow's foot notation, because it shows cardinality and participation on the
same line end and stays readable with 22 entity types.

| Shown on the diagram | Means |
|---|---|
| `1..1` | exactly one — **total** participation |
| `0..1` | at most one — **partial** participation |
| `1..N` | one or more — **total** participation |
| `0..N` | zero or more — **partial** participation |
| crow's foot | the "many" end; a bar across it is total, a circle is partial |
| thick box | weak entity |
| thick edge | identifying relationship |
| dashed box | an M:N relationship that carries attributes |
| underlined attribute | part of the primary key |
| `U`, `U1`, `U2` | unique constraint; the same number means the same constraint |
| red attribute with `*` | confidential column (BR12) |

---

## 2. The 22 entity types

| Group | Entity types |
|---|---|
| Venues and seat maps | `venue`, `hall`, `section`, `seat`, `ticket_category` |
| Events | `organizer`, `event`, `performance`, `price_list` |
| Bookings and money | `customer`, `booking`, `booking_line`, `promo_code`, `promo_redemption`, `payment`, `refund`, `check_in` |
| Seat state | `seat_status`, `seat_status_history` |
| Staff and audit | `staff`, `usher_assignment`, `audit_log` |

This is 22 entity types against the required 14, and 22 tables against the
required 15. All twelve required names are present: `organizer`, `customer`,
`venue`, `seat`, `event`, `performance`, `booking`, `booking_line`, `promo_code`,
`seat_status_history`, `staff`, `audit_log`.

---

## 3. The required modelling cases

### 3.1 Weak entities

**`seat`** is the main one. A seat has no identity of its own: it is identified
inside its section by its row label and its seat number, exactly as the scenario
says ("a seat is identified within its section by row and number"). Its owner is
`section`, the relationship *contains* is identifying, and its participation in
that relationship is total: a seat cannot exist without a section.

In the relational schema I give `seat` a surrogate `seat_id` so that the five
tables that point at a seat carry one column instead of three, and I keep the
real identity as `UNIQUE (section_id, row_label, seat_number)`. The weak-entity
semantics are therefore fully enforced; the surrogate is only a convenience, and
I say so again in the mapping (B1).

Two further weak entities follow the same pattern:

- **`booking_line`** — a line is identified inside its booking by `line_no`, so
  its primary key is the composite `(booking_id, line_no)`. There is no
  surrogate here, because the scenario's own procedure signature
  `check_in_ticket(booking_id, line_no, gate)` uses exactly that pair.
- **`check_in`** — a check-in is identified by the ticket it belongs to, so its
  primary key is the same `(booking_id, line_no)` pair, which is also a foreign
  key to `booking_line`. This is what makes "each ticket can be checked in once"
  (BR3) a key constraint rather than a rule someone has to remember.

### 3.2 M:N relationships with attributes

**`price_list`** — a performance has a price for each ticket category used in its
hall. That is a many-to-many between `performance` and `ticket_category` with
`price` as the attribute of the relationship, so it becomes a table whose primary
key is `(performance_id, category_id)`.

**`usher_assignment`** — a member of staff works as an usher at many
performances, and a performance is watched by many ushers. The attribute of that
relationship is the section the usher watches. Because BR-side rule
"for a given performance and section there is exactly one usher" is the stronger
statement, I make `(performance_id, section_id)` the primary key and keep
`usher_staff_id` as the attribute. This is also the relation that Part B3 asks me
to analyse; section 3 of `03_normalization.md` explains how I keep it in 3NF and
still enforce the BCNF-violating dependency without a trigger.

### 3.3 Recursive relationship

**`staff` supervises `staff`** — `supervisor_id` is a foreign key to `staff`
itself. Participation is partial on both ends: the general manager has no
supervisor, and most staff supervise nobody. Query 11 ("staff with their
supervisor's name and their venue's headcount") is the self-join over this
relationship.

### 3.4 Specialization / generalization

An event is a **concert** (artist, genre), a **theatre play** (playwright,
director, age limit) or a **film screening** (film title, language, subtitled
flag). The scenario allows either a supertype with subtypes or one table with
nullable columns.

**I chose one `event` table with a disjoint discriminator `event_kind` and
nullable subtype columns.**

Why, measured against the alternative:

| | One table (chosen) | Supertype + three subtype tables |
|---|---|---|
| Relationships | All three kinds behave identically: they all have performances, bookings and price lists, and no subtype has a relationship of its own. | The three subtype tables would hold no relationships at all — they would be pure attribute bags. |
| Queries | Query 13 groups by event kind and query 1 lists every event with its revenue: both are a plain scan of one table. | Every such query needs a three-way `LEFT JOIN` or a `UNION`, in roughly half of the twenty queries. |
| Integrity | Needs a `CHECK` that the columns of the other two kinds are `NULL` and that its own are `NOT NULL`. | Gets that for free, but then needs a trigger or an assertion to stop a row having two subtype rows. |
| Size | Six mostly-null columns on roughly 40 rows. | Three extra tables and three extra foreign keys. |

The decisive argument is the second row: specialization pays off when the
subtypes differ in their *relationships*, and here they do not — a ticket is sold
to a performance in exactly the same way whichever kind of event it is. The cost
of my choice is the nullable columns, and I pay it with one `CHECK` constraint:

```sql
CHECK (
  CASE event_kind
    WHEN 'CONCERT' THEN artist_name IS NOT NULL AND playwright IS NULL AND film_title IS NULL
    WHEN 'THEATRE' THEN playwright  IS NOT NULL AND artist_name IS NULL AND film_title IS NULL
    WHEN 'FILM'    THEN film_title  IS NOT NULL AND artist_name IS NULL AND playwright IS NULL
  END
)
```

If the business later gave one kind its own relationships — a concert's set list,
say, or a film's distributor contract — I would split that one subtype out and
leave the other two in place.

---

## 4. Two design decisions visible on the diagram

**`seat_status` is separate from `seat`.** A seat belongs to a hall and exists
once; its status belongs to a *performance*. Keeping status on `seat` would make
one hall's seat map able to hold only one performance's state. So `seat_status`
is the current state per `(performance, seat)`, and `seat_status_history` is the
log behind it. BR6 then reads directly off the diagram: history is the source of
truth, `seat_status` and `performance.seats_remaining` are maintained from it,
and nothing else writes to them.

**`performance.seats_remaining` is stored even though it is derived.** The
scenario names it (BR1, BR6) and the almost-sold-out view reads it per
performance; counting `AVAILABLE` seats every time would scan the seat map. It is
controlled redundancy: one trigger owns it, no role may update it, and query 8's
sibling consistency check compares it against the seat map.
