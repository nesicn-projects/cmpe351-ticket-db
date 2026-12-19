# Part A — Requirements

Scenario S4 — Event Ticketing (Ladin Tickets), schema `ticket`.

Ladin Tickets sells tickets for concerts, theatre plays and film screenings at its
own and partner venues in six cities (Istanbul, Ankara, Izmir, Bursa, Antalya,
Eskişehir), online and at box offices.

---

## 1. Actors and their main tasks

| Actor | Main tasks |
|---|---|
| **Box-office clerk** | Looks up a performance and its seat map; holds the seats a walk-in customer chooses; confirms the booking; takes payment in cash, by card or by gift voucher; applies a promo code; cancels a booking and records a refund; moves a confirmed booking to another performance of the same event. |
| **Door staff (usher)** | Checks tickets in at the entrance, only for performances at their own venue; sees which seats are sold; reports a ticket that is already checked in. |
| **Event planner** | Registers events; creates the performances of an event in a hall at a time; sets the price list (one price per ticket category used in that hall); assigns ushers to the sections of a performance. |
| **Finance officer** | Registers organizers with their contract terms (commission rate and contract fee), reads and changes those terms; follows payments, refunds and outstanding balances per booking; produces monthly sales and revenue-per-venue figures; reconciles a booking's stored total against its lines. |
| **Marketing officer** | Creates promo codes with a discount, a validity period and a maximum number of redemptions; follows how far each code has been used; looks at sales per event, per city and per month. Cannot see contract terms. |
| **Administrator** | Manages venues, halls, sections, seats and ticket categories; opens the seat map of a new performance and blocks seats that cannot be sold (technical, press, accessibility); manages staff, their venue and their supervisor; reads the audit log. |

An **auditor** role also exists: it can read everything, including the audit log,
except the contract terms of BR12, and change nothing.

Two tasks moved in the final design (`sql/05_security.sql`): registering an
organizer means entering its contract terms, which BR12 keeps with finance, so
it is finance's job and not the planner's; and blocking a seat is a seat-history
insert, a right that cannot be limited to blocking alone, so it stays with the
administrator. The roles and privileges themselves are created by
`sql/05_security.sql`, which the database superuser runs as part of the build.

---

## 2. Assumptions

These are the decisions I made where the scenario does not say, and the database
is built on them.

1. **Money and language.** All amounts are in Turkish lira (`numeric(12,2)`), all
   timestamps are `timestamptz`, and the database stores data for the calendar
   year 2026.
2. **Hold duration.** A hold lasts exactly 10 minutes from `booking.held_at`. An
   expired hold is not deleted by a background job; a booking is simply refused
   confirmation once its hold is older than 10 minutes (BR2), and expiring it is
   an explicit status change to `EXPIRED` that releases its seats.
3. **One performance per booking.** A booking is for exactly one performance, so
   `performance_id` sits on `booking` and not on `booking_line`. Buying seats for
   two performances means two bookings.
4. **Service fee and VAT.** I treat the 10.00 TRY service fee as a per-ticket
   amount stored on each booking line and the VAT rate of 20 % as a stored column
   on the booking. Both are stored rather than hard-coded in a formula so that a
   later change of fee or rate does not silently rewrite the totals of old
   bookings — the same reasoning as BR4 for ticket prices.
5. **Customers.** A customer is identified by e-mail, which is unique. Walk-in
   customers at a box office are still recorded as customers; the clerk asks for
   an e-mail. I do not model guest checkout.
6. **Channel and clerk.** A booking is either `ONLINE` or `BOX_OFFICE`. A
   box-office booking records the clerk who made it; an online booking has no
   clerk. I enforce this as a `CHECK` on the pair of columns.
7. **Seat identity.** A seat belongs to a section and is identified inside that
   section by its row label and its number (for example row `C`, number `12` in
   section `PAR`). The seat label shown to the customer (`PAR-C12`) is derived
   from these three values and is not stored.
8. **Seat status is per performance.** Seats belong to a hall and exist once;
   their status (`AVAILABLE`, `HELD`, `SOLD`, `BLOCKED`) belongs to the pair
   (performance, seat). Every performance of a hall therefore has its own copy of
   that hall's seat map in `seat_status`.
9. **Hall capacity is derived**, not stored: it is the number of seats of the
   hall. `performance.seats_remaining` is stored, because BR1 and BR6 require it
   and because reading it must be cheap, and it is maintained by exactly one
   trigger.
10. **Blocked seats.** A seat blocked for a performance is not available and not
    sold; it is counted in capacity but not in `seats_remaining`.
11. **Ushers.** An usher is a member of staff who always works in the same
    section of a hall (this is the rule used in B3), so the section is recorded
    once on the staff row and an assignment only says which performance.
12. **Payments and refunds.** A payment is never partly reversed: a refund is a
    separate row and several refunds may belong to one booking. Refunds are not
    linked to a particular payment, only to the booking.
13. **Promo codes.** A discount is a percentage applied to the sum of the line
    prices, before the service fee and before VAT. A booking uses at most one
    promo code, and the redemption is recorded as a row so that the count can be
    taken from the rows (BR5).
14. **Staff.** Staff work at a venue or at the head office; head-office staff have
    no venue. Every member of staff except the general manager has exactly one
    supervisor, and a supervisor is also a member of staff.
15. **History.** Only seat statuses have a full history. Changes to price lists
    and to organizers' contract terms are written to a general audit log (BR11);
    nothing else is versioned.

---

## 3. Where each business rule is enforced

| # | Rule (short) | Enforced by |
|---|---|---|
| **BR1** | One current status per seat per performance; never held or sold twice; `seats_remaining` never negative | **Key**: `PRIMARY KEY (performance_id, seat_id)` on `seat_status`. **Constraint**: `CHECK (seats_remaining >= 0)` on `performance`. **Trigger**: `seat_history_ai` refuses a change that is not allowed from the seat's current status. **Procedure**: `hold_seats` locks the seat rows with `FOR UPDATE`, in `seat_id` order, before changing them |
| **BR2** | Confirm only with ≥ 1 line, a hold younger than 10 minutes, and every line's seat `HELD` by this booking; confirming turns the seats `SOLD` | **Procedure**: `confirm_booking` — checks the three conditions, raises a named exception, and writes the `HELD → SOLD` history rows in one transaction |
| **BR3** | Booking status transitions; a ticket is checked in at most once | **Trigger**: `booking_status_bu` (BEFORE UPDATE) rejects any transition outside `HELD → CONFIRMED → CHECKED_IN`, `HELD → EXPIRED`, `HELD/CONFIRMED → CANCELLED`, and releases the seats on `EXPIRED` and `CANCELLED`. **Key**: `PRIMARY KEY (booking_id, line_no)` on `check_in` makes a second check-in of the same ticket impossible. **Procedures**: `check_in_ticket`, `cancel_booking` |
| **BR4** | A line stores the ticket price at booking time | **Constraint**: `booking_line.unit_price NOT NULL` with no foreign key to the price list. **Trigger**: `booking_line_price_bi` fills it from the performance's price list when it is not given, and never reads it again afterwards |
| **BR5** | A promo code is used only inside its validity and at most `max_redemptions` times; one code per booking | **Key**: `PRIMARY KEY (booking_id)` on `promo_redemption`; `CHECK (valid_to >= valid_from)` and `CHECK (max_redemptions > 0)` on `promo_code`. **Trigger**: `redemption_check_bi` refuses a redemption outside the validity period or when `promo_uses_left()`, which counts the redemption *rows*, is 0 (counting rows, not a counter column, is what makes the write-skew experiment meaningful) |
| **BR6** | Every status change is a history row; the current status equals the latest history row; `seats_remaining` equals the number of `AVAILABLE` seats | **Trigger**: `seat_history_ai` (AFTER INSERT on `seat_status_history`) is the only thing that writes `seat_status` and `performance.seats_remaining`. **Privilege**: no role but `ticket_admin` may write them; the clerks change seats only through the procedures |
| **BR7** | Moving a confirmed booking to another performance of the same event is all or nothing, same ticket category, prices unchanged | **Procedure**: `move_booking` — one atomic call; any line that cannot get a free seat in the same category makes the whole move fail, and nothing of it stays |
| **BR8** | Total refunded never exceeds total paid | **Trigger**: `refund_check_bi` (BEFORE INSERT on `refund`) compares the booking's refunds, the new one included, against its payments |
| **BR9** | Total = (lines − discount + fee per ticket) + 20 % VAT; payments never exceed the total | **Function**: `booking_amounts(booking_id)` computes subtotal, discount, fee, VAT and total in one place; `booking_total()` is its last column. **Triggers**: five statement triggers on `booking_line` and `promo_redemption` keep `booking.total_amount` up to date. **Trigger**: `payment_check_bi` refuses a payment that would exceed the total |
| **BR10** | Referenced master data cannot be deleted; deleting an unbooked performance deletes its price list, seat statuses and history | **Constraint**: `ON DELETE RESTRICT` on the foreign keys from `performance` and `booking` to `venue`, `hall`, `seat`, `event`, `customer` and `promo_code`; `ON DELETE CASCADE` from `performance` to `price_list`, `seat_status` and `seat_status_history`; `ON DELETE RESTRICT` from `booking` to `performance`, which is what stops a performance that has bookings from being deleted at all |
| **BR11** | Price-list and contract-term changes are audited with old value, new value, user and time | **Trigger**: one function, `trg_audit()`, used by `price_list_audit_au` and `organizer_audit_au`, writing the old and new values as `jsonb`, `current_user` and `now()` into `audit_log`. **Privilege**: no role may change or delete audit rows |
| **BR12** | Only finance officers and administrators read contract terms | **Privilege**: only `finance_officer` and `ticket_admin` may select `organizer` in full; the auditor gets a column-level `GRANT SELECT (…)` without `commission_rate` and `contract_fee`, and a row-level policy hides the audit log's organizer rows from it; every other role uses the view `v_organizer_directory` |

---

## 4. Scope

In this project I model the data and the rules of the ticketing system. I do not
model: the web shop and its sessions, card authorisation at the bank, seat
suggestion or pricing algorithms, e-mail and SMS delivery, or accounting beyond
the payment and refund rows.
