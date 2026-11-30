# Part B — Relational schema and normalization
 
Scenario S4 — Event Ticketing. Relation names in B2 and B3 are written in
capitals to keep them apart from the tables of my own schema, which are written
in `code`.
 
---
 
## B1. ER-to-relational mapping
 
| ER construct | Rule I applied | Result |
|---|---|---|
| Strong entity | One table, the entity's key becomes the primary key | `venue`, `hall`, `ticket_category`, `section`, `organizer`, `event`, `performance`, `customer`, `promo_code`, `staff`, `payment`, `refund`, `promo_redemption`, `seat_status_history`, `audit_log` |
| **Weak entity** | One table whose primary key is *the owner's primary key plus the partial key* | `booking_line` → `PK (booking_id, line_no)`; `check_in` → `PK (booking_id, line_no)`, which is at the same time a foreign key to `booking_line` |
| Weak entity, surrogate variant | Same rule, then a surrogate key added for convenience and the real identity kept as a unique constraint | `seat` → `PK (seat_id)` + `UNIQUE (section_id, row_label, seat_number)`. Five tables reference a seat, so one column instead of three; the weak identity is still enforced |
| 1:N relationship | Foreign key on the N side, pointing at the key of the 1 side. Total participation on the N side → `NOT NULL`; partial → nullable | `hall.venue_id NOT NULL`, `section.hall_id NOT NULL`, `booking.customer_id NOT NULL`, `booking.clerk_staff_id NULL` (online bookings have no clerk) |
| **M:N relationship with attributes** | Own table; primary key is the pair of foreign keys; the attributes of the relationship become columns | `price_list (performance_id, category_id)` with `price`; `usher_assignment (performance_id, section_id)` with `usher_staff_id` |
| **Recursive 1:N** | Foreign key to the same table, nullable because the top of the hierarchy has no parent | `staff.supervisor_id → staff.staff_id` |
| **Specialization** | One table with a disjoint discriminator and nullable subtype columns, guarded by a `CHECK` | `event.event_kind` ∈ (`CONCERT`, `THEATRE`, `FILM`); justified against the subtype-table alternative in `02_er_diagram.md` §3.4 |
| Derived attribute kept stored | Stored, maintained by exactly one trigger, writable by no role | `performance.seats_remaining`, `booking.total_amount` |
 
---
 
## B2. Normalizing the legacy export
 
The old box-office system kept one spreadsheet, one row per order line:
 
```
legacy_sales(order_no, order_date, customer_email, customer_name, customer_city,
             performance_code, performance_start, event_code, event_title,
             organizer_name, hall_code, venue_city, seats, category_code,
             list_price, paid_price)
```
 
Functional dependencies, as given:
 
| | FD |
|---|---|
| F1 | `order_no → order_date, customer_email, performance_code` |
| F2 | `customer_email → customer_name, customer_city` |
| F3 | `performance_code → performance_start, event_code, hall_code` |
| F4 | `event_code → event_title, organizer_name` |
| F5 | `hall_code → venue_city` |
| F6 | `category_code → list_price` |
| F7 | `order_no, seat_code → category_code, paid_price` |
 
### Step 1 — Why the table is not in 1NF, and the fix
 
The column `seats` holds values such as `"PAR-C12, PAR-C13, PAR-C14"`: one cell
carries a list of three seats. 1NF requires every attribute to hold a single
atomic value from its domain, and this one does not. The practical damage is
easy to name: you cannot write "which bookings contain seat PAR-C13" without
string matching, you cannot put a foreign key on a seat, and you cannot stop the
same seat appearing twice inside one cell.
 
**Fix:** replace `seats` with `seat_code` and store one row per seat. An order
for three seats becomes three rows, which repeat the order-level columns. From
here on the relation is
 
```
R(order_no, order_date, customer_email, customer_name, customer_city,
  performance_code, performance_start, event_code, event_title, organizer_name,
  hall_code, venue_city, seat_code, category_code, list_price, paid_price)
```
 
### Step 2 — All candidate keys, by attribute closure
 
`order_no` and `seat_code` never appear on the right-hand side of any FD, so no
FD can ever produce them. Every candidate key must therefore contain both. I
only have to test whether the pair is already a key:
 
```
{order_no, seat_code}+
  start                       : order_no, seat_code
  F1 (order_no →)             : + order_date, customer_email, performance_code
  F7 (order_no, seat_code →)  : + category_code, paid_price
  F2 (customer_email →)       : + customer_name, customer_city
  F3 (performance_code →)     : + performance_start, event_code, hall_code
  F4 (event_code →)           : + event_title, organizer_name
  F5 (hall_code →)            : + venue_city
  F6 (category_code →)        : + list_price
  = all 16 attributes
```
 
`{order_no, seat_code}` is a superkey, and since both of its attributes are
required in every key, it is minimal. Neither attribute alone is a key:
 
```
{order_no}+   = order_no, order_date, customer_email, customer_name, customer_city,
                performance_code, performance_start, event_code, event_title,
                organizer_name, hall_code, venue_city        (12 of 16)
{seat_code}+  = seat_code                                     (1 of 16)
```
 
**There is exactly one candidate key: `{order_no, seat_code}`.** Prime
attributes: `order_no`, `seat_code`. Everything else is non-prime.
 
Note why `{performance_code, seat_code}` is *not* a key, even though in the real
world a seat is sold once per performance: the old system also kept cancelled
orders, so the same seat of the same performance appears in several rows.
 
### Step 3 — 2NF
 
> 2NF: no non-prime attribute depends on a *proper subset* of a candidate key.
 
F1 breaks it directly: `order_no` is a proper subset of the key and determines
`order_date`, `customer_email` and `performance_code`. The closure above shows
that nine more non-prime attributes follow from `order_no` alone
(`customer_name`, `customer_city`, `performance_start`, `event_code`,
`event_title`, `organizer_name`, `hall_code`, `venue_city`). All twelve are
partially dependent.
 
*The violating dependency: F1, `order_no → order_date, customer_email,
performance_code`, whose left-hand side is a proper subset of the key.*
 
Splitting the partially dependent attributes off:
 
```
R1(order_no, order_date, customer_email, customer_name, customer_city,
   performance_code, performance_start, event_code, event_title,
   organizer_name, hall_code, venue_city)              key: order_no
R2(order_no, seat_code, category_code, paid_price, list_price)
                                                        key: (order_no, seat_code)
```
 
R2 is in 2NF: `category_code` and `paid_price` need the whole key (F7), and
`list_price` follows from `category_code`, which itself needs the whole key.
 
### Step 4 — 3NF
 
> 3NF: no non-prime attribute is transitively dependent on a candidate key.
 
**R1** has four transitive chains:
`order_no → customer_email → customer_name, customer_city` (F2);
`order_no → performance_code → performance_start, event_code, hall_code` (F3);
`… → event_code → event_title, organizer_name` (F4);
`… → hall_code → venue_city` (F5).
 
**R2** has one: `(order_no, seat_code) → category_code → list_price` (F6).
 
*The violating dependencies: F2, F3, F4, F5 in R1 and F6 in R2 — in each one the
determinant is a non-prime attribute that is not a candidate key.*
 
Removing each determinant with what it determines:
 
| Relation | Attributes | Key |
|---|---|---|
| `ORDERS` | order_no, order_date, customer_email, performance_code | order_no |
| `CUSTOMER` | customer_email, customer_name, customer_city | customer_email |
| `PERFORMANCE` | performance_code, performance_start, event_code, hall_code | performance_code |
| `EVENT` | event_code, event_title, organizer_name | event_code |
| `HALL` | hall_code, venue_city | hall_code |
| `ORDER_LINE` | order_no, seat_code, category_code, paid_price | (order_no, seat_code) |
| `CATEGORY` | category_code, list_price | category_code |
 
### Step 5 — BCNF
 
> BCNF: for every non-trivial FD `X → Y`, X is a superkey.
 
Going through the seven relations, the determinant of every remaining FD is
exactly the key of the relation it lives in: F1 in `ORDERS`, F2 in `CUSTOMER`,
F3 in `PERFORMANCE`, F4 in `EVENT`, F5 in `HALL`, F7 in `ORDER_LINE`, F6 in
`CATEGORY`. There is no FD whose left-hand side is a strict subset of a key or a
non-key attribute.
 
**The 3NF decomposition is already in BCNF; no further step is needed.** This is
the common case: 3NF and BCNF differ only when a relation has overlapping
candidate keys, and here every relation has a single key. (Part B3 gives the
relation where they do differ.)
 
### Step 6 — Lossless join
 
Each step was a binary split of the form
`R → (X ∪ Y)` and `(R − Y)`, taken on a dependency `X → Y`, where the common
attribute set is exactly `X`:
 
```
R
├─ order_no          → ORDERS … and the chain below it
│   ├─ customer_email    → CUSTOMER      (R1 ∩ CUSTOMER     = {customer_email},    key of CUSTOMER)
│   └─ performance_code  → PERFORMANCE   (… ∩ PERFORMANCE   = {performance_code},  key of PERFORMANCE)
│        ├─ event_code   → EVENT         (… ∩ EVENT         = {event_code},        key of EVENT)
│        └─ hall_code    → HALL          (… ∩ HALL          = {hall_code},         key of HALL)
└─ (order_no, seat_code) → ORDER_LINE
     └─ category_code    → CATEGORY      (… ∩ CATEGORY      = {category_code},     key of CATEGORY)
```
 
In every split the common attributes form a key of one of the two pieces, which
is the binary lossless-join condition, and a tree of lossless binary splits is
lossless overall. `ORDERS ⋈ ORDER_LINE` is lossless for the same reason: their
common attribute `order_no` is the key of `ORDERS`.
 
The check on sample data, in both directions, is in `sql/20_tests.sql`; both
must return zero rows:
 
```sql
-- nothing was lost
SELECT order_no, order_date, customer_email, customer_name, customer_city,
       performance_code, performance_start, event_code, event_title,
       organizer_name, hall_code, venue_city, seat_code, category_code,
       list_price, paid_price
FROM   legacy_sales_1nf
EXCEPT ALL
SELECT o.order_no, o.order_date, o.customer_email, c.customer_name, c.customer_city,
       o.performance_code, p.performance_start, p.event_code, e.event_title,
       e.organizer_name, p.hall_code, h.venue_city, l.seat_code, l.category_code,
       k.list_price, l.paid_price
FROM   orders o
       JOIN customer    c USING (customer_email)
       JOIN performance p USING (performance_code)
       JOIN event       e USING (event_code)
       JOIN hall        h USING (hall_code)
       JOIN order_line  l USING (order_no)
       JOIN category    k USING (category_code);
 
-- and nothing was invented: the same two SELECTs with EXCEPT ALL the other way round
```
 
`EXCEPT ALL` rather than `EXCEPT` is the right operator here because it also
catches a change in the *number* of duplicate rows, which a spurious-tuple
problem would produce.
 
### Step 7 — Dependency preservation
 
Every one of the seven FDs survives inside a single relation, so the whole
decomposition is dependency-preserving and each FD becomes a key constraint:
 
| FD | Lives in | Enforced as |
|---|---|---|
| F1 | `ORDERS` | primary key `order_no` |
| F2 | `CUSTOMER` | primary key `customer_email` |
| F3 | `PERFORMANCE` | primary key `performance_code` |
| F4 | `EVENT` | primary key `event_code` |
| F5 | `HALL` | primary key `hall_code` |
| F6 | `CATEGORY` | primary key `category_code` |
| F7 | `ORDER_LINE` | primary key `(order_no, seat_code)` |
 
No trigger is needed to keep the old spreadsheet's rules true.
 
### Step 8 — The extra question
 
**(a) Why `category_code → list_price` no longer holds in my schema.**
 
That FD was true only because of a property of the *old* system, stated in the
scenario: every category had one fixed price for the whole season. My schema
drops that restriction — the scenario requires a price list per performance, so
a premiere, a weekday matinee and a New Year's show of the same play can all
charge different VIP prices. The determinant therefore gains an attribute:
 
```
old:  category_code                 → list_price
new:  (performance_id, category_id) → price          -- table ticket.price_list
```
 
`category_code → list_price` is not merely unenforced in my schema; it is false
in it, and `price_list` would reject nothing if I tried to assert it. This is
also why `price_list` is an M:N relationship with an attribute rather than a
column on `ticket_category`.
 
**(b) Why `paid_price` must still be stored on every ticket.**
 
It cannot be looked up, for three separate reasons, and only one of them is
about convenience:
 
1. **BR4 — the price is frozen at booking time.** A booking line stores the
   price it was sold at, and changing a performance's price list later must not
   change existing bookings. The price list is mutable (and its changes are
   audited under BR11), so joining to it would make last March's revenue figures
   move whenever marketing re-prices an upcoming show. The stored price is a
   historical fact, not a copy of a current one — so it is not redundancy in the
   normalization sense at all: there is no FD from the current price list to it.
2. **BR5 — what the customer paid is not the list price.** A promo code applies
   a percentage discount to the booking, and a service fee and VAT are added on
   top (BR9). Even with an unchanged price list, the money attached to a ticket
   differs from `price_list.price`.
3. **BR7 — a seat can move.** Moving a confirmed booking to another performance
   gives every line a new seat but leaves the line prices unchanged, so after a
   move the line's price deliberately disagrees with the price list of the
   performance the ticket now belongs to.
This is exactly what query 8 checks: it recomputes each booking's total from its
stored line prices, its discount, the fee and VAT, and compares it to
`booking.total_amount`. The query must return zero rows — the stored price is
trusted, and the stored total has to agree with it.
 
---
 
## B3. A 3NF-but-not-BCNF case
 
```
USHER_ASSIGNMENT(performance_code, section_code, usher_id)
```
 
with two rules from the scenario:
 
| | FD | In words |
|---|---|---|
| G1 | `performance_code, section_code → usher_id` | for a given performance and section there is exactly one usher |
| G2 | `usher_id → section_code` | each usher always works in the same section |
 
### Candidate keys
 
`performance_code` is on no right-hand side, so it belongs to every key.
 
```
{performance_code, section_code}+ : + usher_id (G1)                      = all 3  → key
{performance_code, usher_id}+     : + section_code (G2) → + usher_id     = all 3  → key
{performance_code}+               : performance_code                      = 1 of 3 → not a key
```
 
**Two candidate keys: `{performance_code, section_code}` and
`{performance_code, usher_id}`.** They overlap in `performance_code`, which is
the situation where 3NF and BCNF can differ. All three attributes are prime.
 
### In 3NF
 
3NF allows a non-trivial FD `X → A` when `X` is a superkey **or** `A` is a prime
attribute.
 
- G1: the left-hand side is a candidate key. Allowed.
- G2: `usher_id` is not a superkey, but the attribute it determines,
  `section_code`, is prime — it is part of the first candidate key. Allowed.
Both FDs pass, so the relation **is in 3NF**.
 
### Not in BCNF
 
BCNF drops the "or the attribute is prime" escape clause and requires every
determinant to be a superkey.
 
- G2: `usher_id → section_code`, and `{usher_id}+ = {usher_id, section_code}`,
  which is not all attributes. `usher_id` is **not** a superkey.
So the relation **is not in BCNF**, and the redundancy is visible: an usher who
works 40 performances has their section written down 40 times. Update anomaly —
moving an usher to another section means changing 40 rows, and changing 39 of
them leaves the table contradicting itself.
 
### Decomposition to BCNF
 
Split on the violating dependency G2:
 
```
USHER_SECTION(usher_id, section_code)            key: usher_id
PERF_USHER(performance_code, usher_id)           key: (performance_code, usher_id)
```
 
Lossless: the common attribute set is `{usher_id}`, which is the key of
`USHER_SECTION`. Both pieces are in BCNF — `USHER_SECTION` has only G2, whose
determinant is now the key, and `PERF_USHER` has no non-trivial FD at all, so
its only superkey is the whole relation.
 
### The dependency that is lost, and what I do about it
 
**G1 is no longer enforceable inside one table.** Its attributes
`performance_code`, `section_code` and `usher_id` are now spread over both
relations, so no single-table constraint can express it. Concretely, the
decomposed database happily accepts
 
```
USHER_SECTION:  (u17, 'BALCONY')   (u23, 'BALCONY')
PERF_USHER:     (p1042, u17)       (p1042, u23)
```
 
— two ushers for the balcony of performance 1042, which G1 forbids. Spotting it
needs a join, so the rule would have to live in a trigger or a `SERIALIZABLE`
check, which is the usual cost of BCNF: BCNF is not always
dependency-preserving, 3NF always is.
 
**My decision: I keep the 3NF relation and enforce G2 declaratively instead.**
 
In `ticket`, an usher's section is an attribute of the person, not of each
assignment. So I put it on `staff` and let the assignment point at the pair:
 
```sql
-- staff carries the usher's one section, and exposes it as a unique pair
ALTER TABLE ticket.staff
  ADD CONSTRAINT staff_section_uq UNIQUE (staff_id, section_id);   -- "U2" on the ER diagram
 
CREATE TABLE ticket.usher_assignment (
  performance_id int NOT NULL REFERENCES ticket.performance,
  section_id     int NOT NULL REFERENCES ticket.section,
  usher_staff_id int NOT NULL,
  PRIMARY KEY (performance_id, section_id),                        -- G1
  FOREIGN KEY (usher_staff_id, section_id)
      REFERENCES ticket.staff (staff_id, section_id)               -- G2
);
```
 
- **G1** is the primary key: one usher per performance and section.
- **G2** is the composite foreign key: the `(usher, section)` pair written on an
  assignment must match the single pair on that usher's `staff` row, so an usher
  can never be recorded in two sections.
The table is still, formally, in 3NF and not in BCNF. What BCNF would have
bought me is the removal of the repeated `(usher_id, section_code)` pair, and I
buy the same safety a different way: the pair is stored once, on `staff`, and
every repetition in `usher_assignment` is a foreign key to it, so it cannot
disagree. Moving an usher to another section is still a single-row update — on
`staff` — and the foreign key then forces the open assignments to be fixed
rather than silently diverging.
 
I prefer this to the BCNF pair of tables because it keeps both dependencies
enforced by the database with no procedural code, and because `usher_assignment`
is the natural unit the application works with (query 9 and query 14 both read
performance, section and usher together).
 
---
 
## B4. BCNF argument for four of my own tables
 
### 1. `ticket.booking_line` (the line table)
 
```
booking_line(booking_id, line_no, seat_id, unit_price, service_fee)
```
 
| FD | |
|---|---|
| H1 | `booking_id, line_no → seat_id, unit_price, service_fee` |
| H2 | `booking_id, seat_id → line_no, unit_price, service_fee` (a seat appears at most once in a booking: `UNIQUE (booking_id, seat_id)`) |
 
Candidate keys: `{booking_id, line_no}` (primary) and `{booking_id, seat_id}`.
Both FDs have a candidate key as determinant, so the table is in BCNF.
 
Worth stating because it is the tempting mistake: there is **no** FD
`seat_id → unit_price` and none from the seat's category either. The price is
frozen at booking time (BR4), so two lines for the same seat in two bookings may
legitimately carry different prices. The same column would be a 2NF violation if
such an FD existed; it does not, so the table stays in BCNF.
 
### 2. `ticket.price_list`
 
```
price_list(performance_id, category_id, price)
```
 
The only non-trivial FD is `performance_id, category_id → price`, whose
determinant is the primary key. BCNF. (`category_id → price` is exactly the FD
that B2 showed no longer holds.)
 
### 3. `ticket.seat`
 
```
seat(seat_id, section_id, row_label, seat_number)
```
 
| FD | |
|---|---|
| J1 | `seat_id → section_id, row_label, seat_number` |
| J2 | `section_id, row_label, seat_number → seat_id` (the weak entity's real identity) |
 
Two candidate keys, the surrogate and the natural one, and both FDs are
determined by one of them. BCNF. The pair of keys here does not threaten BCNF,
because neither key is a proper part of the other's determinant.
 
### 4. `ticket.booking`
 
```
booking(booking_id, performance_id, customer_id, channel, clerk_staff_id,
        booking_status, held_at, confirmed_at, vat_rate, total_amount)
```
 
The only determinant is `booking_id`, which is the primary key: no other column
or group of columns determines anything here — two bookings may share a
customer, a performance, a status and even a timestamp. BCNF.
 
`total_amount` deserves a sentence, since it is derived from `booking_line`,
`promo_redemption` and `vat_rate` (BR9). A derived value does not create a
functional dependency *inside this relation* — nothing in `booking` determines
it — so it does not affect the normal form. It is controlled redundancy,
maintained by one trigger and checked by query 8, and I keep it because every
sales query and the balance view would otherwise re-aggregate the lines.
 
---
 
## Checking this document
 
Every closure, candidate key and normal-form claim above is also checked by a
script, so none of them rests on my reading alone:
 
```bash
python3 docs/verify_fds.py              # all checks PASS, exit code 0
python3 docs/verify_fds.py --broken     # a corrupted FD must make checks FAIL, exit code 1
python3 docs/verify_fds.py --self-test  # passes only if the corrupted input is caught
```
 
The script computes attribute closures from the FD sets, enumerates the minimal
candidate keys, tests 3NF and BCNF, and compares each result with the value claimed
here: one candidate key in B2, all seven relations in BCNF, all seven FDs preserved,
and `USHER_ASSIGNMENT` in 3NF but not in BCNF with `usher_id -> section_code` as the
single violating dependency. The `--broken` run drops `category_code` from F7 and
shows the checks noticing it (see the README).
 
