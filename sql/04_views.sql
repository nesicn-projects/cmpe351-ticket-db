-- 04_views.sql — the five views the scenario requires.
--
-- v_organizer_directory is the one that hides a confidential column (BR12:
-- commission_rate and contract_fee), and it is also the updatable view with
-- WITH CHECK OPTION. Tests 29 and 30 in sql/20_tests.sql show an update it
-- rejects and one it accepts.

SET search_path = ticket, public;


-- ------------------------------------------------------ v_seat_availability
-- One row per performance: how its seats stand right now, plus the
-- almost-sold-out flag the box office watches (90 % of capacity sold).
CREATE VIEW ticket.v_seat_availability AS
SELECT ss.performance_id,
       count(*)                                        AS capacity,
       count(*) FILTER (WHERE ss.state = 'AVAILABLE')  AS available,
       count(*) FILTER (WHERE ss.state = 'HELD')       AS held,
       count(*) FILTER (WHERE ss.state = 'SOLD')       AS sold,
       count(*) FILTER (WHERE ss.state = 'BLOCKED')    AS blocked,
       count(*) FILTER (WHERE ss.state = 'SOLD') >= 0.9 * count(*) AS almost_sold_out
FROM ticket.seat_status ss
GROUP BY ss.performance_id;


-- ---------------------------------------------------------- v_open_bookings
-- Bookings that still have a claim on seats: a live hold or a confirmed
-- booking, for a performance that has not started yet.
CREATE VIEW ticket.v_open_bookings AS
SELECT b.booking_id, b.performance_id, b.customer_id, b.status,
       b.held_at, b.confirmed_at, b.total_amount, p.starts_at
FROM ticket.booking b
JOIN ticket.performance p USING (performance_id)
WHERE b.status IN ('HELD', 'CONFIRMED')
  AND p.starts_at > now();


-- ----------------------------------------------------------- v_monthly_sales
-- Sales by the month the booking was confirmed. ticket_revenue is the money
-- for the seats themselves; total_charged adds the service fee and VAT (BR9).
CREATE VIEW ticket.v_monthly_sales AS
SELECT date_trunc('month', b.confirmed_at)::date AS month,
       count(*)              AS bookings,
       sum(l.tickets)        AS tickets,
       sum(l.net)            AS ticket_revenue,
       sum(b.total_amount)   AS total_charged
FROM ticket.booking b
JOIN (SELECT booking_id, count(*) AS tickets, sum(unit_price) AS net
      FROM ticket.booking_line GROUP BY booking_id) l USING (booking_id)
WHERE b.status IN ('CONFIRMED', 'CHECKED_IN')
GROUP BY 1;


-- --------------------------------------------------------- v_booking_balance
-- What each booking owes: the total of BR9, what has been paid, what has been
-- refunded, and what is still outstanding.
CREATE VIEW ticket.v_booking_balance AS
SELECT b.booking_id,
       b.status,
       b.total_amount                AS total,
       coalesce(p.paid, 0)           AS paid,
       coalesce(r.refunded, 0)       AS refunded,
       b.total_amount - coalesce(p.paid, 0) + coalesce(r.refunded, 0) AS outstanding
FROM ticket.booking b
LEFT JOIN (SELECT booking_id, sum(amount) AS paid
           FROM ticket.payment GROUP BY booking_id) p USING (booking_id)
LEFT JOIN (SELECT pay.booking_id, sum(rf.amount) AS refunded
           FROM ticket.payment pay JOIN ticket.refund rf USING (payment_id)
           GROUP BY pay.booking_id) r USING (booking_id);


-- ----------------------------------------------------- v_organizer_directory
-- BR12: everyone may read who the organizers are, but commission_rate and
-- contract_fee are not in this view at all.
--
-- This is also the project's updatable view. It selects plain columns of one
-- table, so PostgreSQL can update through it, and WITH CHECK OPTION stops an
-- update that would push a row out of the view - here, moving an organizer to
-- a contract year the directory does not cover.
CREATE VIEW ticket.v_organizer_directory AS
SELECT organizer_id, name, organizer_kind, email, contract_year
FROM ticket.organizer
WHERE contract_year >= 2026
WITH CHECK OPTION;
