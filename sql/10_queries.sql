-- 10_queries.sql — the twenty queries the S4 scenario asks for.
--
-- Each query is one SELECT. The comment above it gives the business question
-- and the number of rows it returns on the data that sql/06_seed.sql builds.
-- That data is generated without random(), so these counts are the same on
-- every machine and every PostgreSQL version.
--
-- "Sold" always means a booking line of a CONFIRMED or CHECKED_IN booking;
-- held, cancelled and expired bookings are not sales.
--
-- These files are UTF-8; on a Windows console psql would otherwise read them
-- in the console's own code page and mangle the Turkish names.
\encoding UTF8

SET search_path = ticket, public;


-- Q1 -------------------------------------------------------------------
-- How did each event do? Its number of performances, the tickets it sold and
-- the money those tickets brought in.
-- rows: 40
SELECT e.event_id,
       e.title,
       e.event_kind,
       count(DISTINCT p.performance_id)   AS performances,
       count(bl.booking_id)               AS tickets_sold,
       coalesce(sum(bl.unit_price), 0)    AS ticket_revenue
FROM event e
JOIN performance p USING (event_id)
LEFT JOIN booking b ON b.performance_id = p.performance_id
                   AND b.status IN ('CONFIRMED', 'CHECKED_IN')
LEFT JOIN booking_line bl ON bl.booking_id = b.booking_id
GROUP BY e.event_id, e.title, e.event_kind
ORDER BY ticket_revenue DESC, e.event_id;


-- Q2 -------------------------------------------------------------------
-- Which performances are nearly full? Fewer than 10 % of the hall's seats are
-- still free. Shown with the event, the city and the organizer.
-- rows: 3
SELECT p.performance_id,
       p.starts_at,
       e.title,
       v.city,
       o.name                                             AS organizer,
       va.capacity,
       p.seats_remaining,
       round(100.0 * p.seats_remaining / va.capacity, 1)  AS pct_free
FROM performance p
JOIN v_seat_availability va USING (performance_id)
JOIN event e     USING (event_id)
JOIN organizer o USING (organizer_id)
JOIN hall h      ON h.hall_id = p.hall_id
JOIN venue v     USING (venue_id)
WHERE p.seats_remaining < 0.1 * va.capacity
ORDER BY pct_free, p.performance_id;


-- Q3a ------------------------------------------------------------------
-- Customers who have never had a confirmed booking, written with an outer
-- join that keeps the rows with no match.
-- rows: 56
SELECT c.customer_id, c.full_name, c.city
FROM customer c
LEFT JOIN booking b ON b.customer_id = c.customer_id
                   AND b.status IN ('CONFIRMED', 'CHECKED_IN')
WHERE b.booking_id IS NULL
ORDER BY c.customer_id;


-- Q3b ------------------------------------------------------------------
-- The same question written with NOT EXISTS. It must return the same rows.
-- rows: 56
SELECT c.customer_id, c.full_name, c.city
FROM customer c
WHERE NOT EXISTS (SELECT 1 FROM booking b
                  WHERE b.customer_id = c.customer_id
                    AND b.status IN ('CONFIRMED', 'CHECKED_IN'))
ORDER BY c.customer_id;


-- Q4 -------------------------------------------------------------------
-- Net ticket sales per month of 2026, with how many bookings were confirmed
-- that month and what an average booking was worth.
-- rows: 12
SELECT date_trunc('month', b.confirmed_at)::date AS month,
       count(*)                                  AS confirmed_bookings,
       sum(l.net)                                AS net_ticket_sales,
       round(avg(b.total_amount), 2)             AS avg_booking_value
FROM booking b
JOIN (SELECT booking_id, sum(unit_price) AS net
      FROM booking_line GROUP BY booking_id) l USING (booking_id)
WHERE b.status IN ('CONFIRMED', 'CHECKED_IN')
  AND b.confirmed_at >= DATE '2026-01-01'
  AND b.confirmed_at <  DATE '2027-01-01'
GROUP BY 1
ORDER BY 1;


-- Q5 -------------------------------------------------------------------
-- The three best-selling events in each city, ranked by tickets sold.
-- rows: 17
SELECT city, title, tickets_sold, place
FROM (
    SELECT v.city,
           e.title,
           count(*)                                                  AS tickets_sold,
           rank() OVER (PARTITION BY v.city ORDER BY count(*) DESC)  AS place
    FROM booking_line bl
    JOIN booking b     USING (booking_id)
    JOIN performance p ON p.performance_id = b.performance_id
    JOIN event e       ON e.event_id = p.event_id
    JOIN hall h        ON h.hall_id = p.hall_id
    JOIN venue v       USING (venue_id)
    WHERE b.status IN ('CONFIRMED', 'CHECKED_IN')
    GROUP BY v.city, e.event_id, e.title
) ranked
WHERE place <= 3
ORDER BY city, place, title;


-- Q6 -------------------------------------------------------------------
-- Box-office clerks who sold more than the average box-office clerk.
-- rows: 3
SELECT s.staff_id,
       s.full_name,
       count(*)              AS bookings,
       sum(b.total_amount)   AS total_sales
FROM staff s
JOIN booking b ON b.clerk_staff_id = s.staff_id
WHERE b.status IN ('CONFIRMED', 'CHECKED_IN')
GROUP BY s.staff_id, s.full_name
HAVING sum(b.total_amount) > (
    SELECT avg(per_clerk.total)
    FROM (SELECT sum(b2.total_amount) AS total
          FROM booking b2
          WHERE b2.clerk_staff_id IS NOT NULL
            AND b2.status IN ('CONFIRMED', 'CHECKED_IN')
          GROUP BY b2.clerk_staff_id) per_clerk)
ORDER BY total_sales DESC;


-- Q7 -------------------------------------------------------------------
-- Events that sold no ticket at all in the last 90 days of the data - the
-- candidates for a marketing push.
-- rows: 7
SELECT e.event_id, e.title, e.event_kind
FROM event e
WHERE NOT EXISTS (
    SELECT 1
    FROM performance p
    JOIN booking b      ON b.performance_id = p.performance_id
    JOIN booking_line l ON l.booking_id = b.booking_id
    WHERE p.event_id = e.event_id
      AND b.status IN ('CONFIRMED', 'CHECKED_IN')
      AND b.confirmed_at > (SELECT max(confirmed_at) FROM booking) - interval '90 days')
ORDER BY e.event_id;


-- Q8 -------------------------------------------------------------------
-- Consistency check for BR9: the stored total of a booking must equal its
-- lines, minus the promo discount, plus 10.00 TRY per ticket, plus 20 % VAT.
-- This query must return no row at all. Tests 40 and 41 check it both ways:
-- empty on clean data, and exactly the one broken booking when one is broken.
-- It writes the formula out instead of calling booking_total(), so that a
-- mistake in that function cannot hide itself on both sides of the comparison.
-- rows: 0 - this check must find nothing
SELECT b.booking_id,
       b.total_amount AS stored_total,
       round(round(l.net - round(l.net * coalesce(pc.discount_pct, 0) / 100, 2)
                   + 10.00 * l.tickets, 2) * 1.20, 2) AS computed_total
FROM booking b
JOIN (SELECT booking_id, count(*) AS tickets, sum(unit_price) AS net
      FROM booking_line GROUP BY booking_id) l USING (booking_id)
LEFT JOIN promo_redemption r USING (booking_id)
LEFT JOIN promo_code pc      USING (promo_code_id)
WHERE b.total_amount <> round(round(l.net - round(l.net * coalesce(pc.discount_pct, 0) / 100, 2)
                                    + 10.00 * l.tickets, 2) * 1.20, 2)
ORDER BY b.booking_id;


-- Q9 -------------------------------------------------------------------
-- December 2026: performances that have sold seats in more sections than they
-- have ushers for. These are the nights the duty roster still has to cover.
-- rows: 8
SELECT p.performance_id,
       p.starts_at,
       e.title,
       sold.sections            AS sections_with_sold_seats,
       coalesce(u.sections, 0)  AS sections_with_usher
FROM performance p
JOIN event e USING (event_id)
JOIN LATERAL (
    SELECT count(DISTINCT se.section_id) AS sections
    FROM seat_status ss
    JOIN seat se ON se.seat_id = ss.seat_id
    WHERE ss.performance_id = p.performance_id AND ss.state = 'SOLD') sold ON true
LEFT JOIN LATERAL (
    SELECT count(*) AS sections
    FROM usher_assignment ua
    WHERE ua.performance_id = p.performance_id) u ON true
WHERE p.starts_at >= DATE '2026-12-01'
  AND p.starts_at <  DATE '2027-01-01'
  AND sold.sections > coalesce(u.sections, 0)
ORDER BY p.starts_at;


-- Q10 ------------------------------------------------------------------
-- For every event and ticket category: the cheapest price it was ever sold
-- at, and how that compares with the price at the premiere.
-- rows: 121
WITH event_prices AS (
    SELECT e.event_id,
           e.title,
           pl.category_id,
           pl.price,
           p.starts_at,
           min(p.starts_at) OVER (PARTITION BY e.event_id) AS premiere
    FROM event e
    JOIN performance p USING (event_id)
    JOIN price_list pl USING (performance_id)
)
SELECT ep.event_id,
       ep.title,
       c.code AS category,
       min(ep.price)                                             AS cheapest,
       min(ep.price) FILTER (WHERE ep.starts_at = ep.premiere)    AS premiere_price,
       min(ep.price) - min(ep.price) FILTER (WHERE ep.starts_at = ep.premiere)
                                                                  AS diff_to_premiere
FROM event_prices ep
JOIN ticket_category c USING (category_id)
GROUP BY ep.event_id, ep.title, c.code, c.rank
ORDER BY ep.event_id, c.rank;


-- Q11 ------------------------------------------------------------------
-- The staff list with each person's supervisor and how many people work at
-- their venue. The supervisor comes from a self-join on staff.
-- rows: 53
SELECT s.staff_id,
       s.full_name,
       s.job_title,
       boss.full_name          AS supervisor,
       v.name                  AS venue,
       coalesce(hc.headcount, 0) AS venue_headcount
FROM staff s
LEFT JOIN staff boss ON boss.staff_id = s.supervisor_id
LEFT JOIN venue v    ON v.venue_id = s.venue_id
LEFT JOIN (SELECT venue_id, count(*) AS headcount
           FROM staff WHERE venue_id IS NOT NULL GROUP BY venue_id) hc
       ON hc.venue_id = s.venue_id
ORDER BY s.staff_id;


-- Q12 ------------------------------------------------------------------
-- Promo codes that have used more than 80 % of their allowed redemptions and
-- are about to run out (BR5).
-- rows: 2
SELECT pc.code,
       pc.discount_pct,
       pc.max_redemptions,
       count(*)                                              AS used,
       round(100.0 * count(*) / pc.max_redemptions, 1)       AS pct_used
FROM promo_code pc
JOIN promo_redemption r USING (promo_code_id)
GROUP BY pc.promo_code_id, pc.code, pc.discount_pct, pc.max_redemptions
HAVING count(*) > 0.8 * pc.max_redemptions
ORDER BY pct_used DESC, pc.code;


-- Q13 ------------------------------------------------------------------
-- How far ahead do people book? Average days between the booking and the
-- performance, per kind of event and per quarter.
-- rows: 12
SELECT e.event_kind,
       extract(quarter FROM p.starts_at)::int AS quarter,
       count(*)                               AS bookings,
       round(avg(extract(epoch FROM p.starts_at - b.held_at) / 86400)::numeric, 1) AS avg_days_ahead
FROM booking b
JOIN performance p USING (performance_id)
JOIN event e       USING (event_id)
WHERE b.status IN ('CONFIRMED', 'CHECKED_IN')
GROUP BY e.event_kind, 2
ORDER BY e.event_kind, 2;


-- Q14 ------------------------------------------------------------------
-- Relational division: ushers who have covered every single section of a
-- hall. Written as "there is no section of this hall that this usher has not
-- been assigned to". Note the edge of that wording: a hall with no sections at
-- all would match every usher, because there is no section to fail on. No hall
-- in this database is sectionless, so it never happens here.
-- Tests 42 to 44 run this query on a one-row, an empty and a half-covered
-- data set.
-- rows: 2
SELECT h.hall_id,
       h.name AS hall,
       s.staff_id,
       s.full_name AS usher
FROM hall h
CROSS JOIN staff s
WHERE s.job_title = 'usher'
  AND NOT EXISTS (
      SELECT 1
      FROM section sc
      WHERE sc.hall_id = h.hall_id
        AND NOT EXISTS (SELECT 1
                        FROM usher_assignment ua
                        WHERE ua.section_id = sc.section_id
                          AND ua.usher_staff_id = s.staff_id))
ORDER BY h.hall_id, s.staff_id;


-- Q15a -----------------------------------------------------------------
-- Cities where Ladin has customers but no venue - where the next hall could
-- go. EXCEPT does the work.
-- rows: 5
SELECT city FROM customer
EXCEPT
SELECT city FROM venue
ORDER BY city;


-- Q15b -----------------------------------------------------------------
-- Cities that have both customers and a venue, with INTERSECT.
-- rows: 5
SELECT city FROM customer
INTERSECT
SELECT city FROM venue
ORDER BY city;


-- Q16 ------------------------------------------------------------------
-- Ticket revenue per venue and hall, with a subtotal per venue and a grand
-- total at the end (ROLLUP).
-- rows: 19
SELECT coalesce(v.name, 'ALL VENUES') AS venue,
       coalesce(h.name, 'all halls')  AS hall,
       sum(bl.unit_price)             AS ticket_revenue
FROM booking_line bl
JOIN booking b     USING (booking_id)
JOIN performance p ON p.performance_id = b.performance_id
JOIN hall h        ON h.hall_id = p.hall_id
JOIN venue v       USING (venue_id)
WHERE b.status IN ('CONFIRMED', 'CHECKED_IN')
GROUP BY ROLLUP (v.name, h.name)
ORDER BY (v.name IS NULL), v.name, (h.name IS NULL), h.name;


-- Q17 ------------------------------------------------------------------
-- Last-minute selling: the share of tickets that were bought in the final
-- seven days before the performance, month by month.
-- rows: 12
SELECT date_trunc('month', p.starts_at)::date AS month,
       count(*)                                                                AS tickets,
       count(*) FILTER (WHERE p.starts_at - b.confirmed_at <= interval '7 days') AS last_7_days,
       round(100.0 * count(*) FILTER (WHERE p.starts_at - b.confirmed_at <= interval '7 days')
             / count(*), 1)                                                    AS pct_last_7_days
FROM booking_line bl
JOIN booking b     USING (booking_id)
JOIN performance p ON p.performance_id = b.performance_id
WHERE b.status IN ('CONFIRMED', 'CHECKED_IN')
GROUP BY 1
ORDER BY 1;


-- Q18 ------------------------------------------------------------------
-- ABC analysis of the 2026 events by ticket revenue: A is the top 80 % of all
-- revenue, B the next 15 %, C the long tail.
-- rows: 40
WITH revenue AS (
    SELECT e.event_id, e.title, sum(bl.unit_price) AS revenue
    FROM event e
    JOIN performance p  USING (event_id)
    JOIN booking b      ON b.performance_id = p.performance_id
                       AND b.status IN ('CONFIRMED', 'CHECKED_IN')
    JOIN booking_line bl ON bl.booking_id = b.booking_id
    WHERE p.starts_at >= DATE '2026-01-01' AND p.starts_at < DATE '2027-01-01'
    GROUP BY e.event_id, e.title
), running AS (
    SELECT event_id, title, revenue,
           sum(revenue) OVER (ORDER BY revenue DESC, event_id) / sum(revenue) OVER () AS cum_share
    FROM revenue
)
SELECT event_id,
       title,
       revenue,
       round(100 * cum_share, 1) AS cumulative_pct,
       CASE WHEN cum_share <= 0.80 THEN 'A'
            WHEN cum_share <= 0.95 THEN 'B'
            ELSE 'C' END AS abc_class
FROM running
ORDER BY revenue DESC, event_id;


-- Q19 ------------------------------------------------------------------
-- The whole seat history of one performance in time order, with the number of
-- free seats after every single change. The performance picked is the first
-- of the nearly sold-out ones, so there is plenty of movement to follow.
-- rows: 456
SELECT h.changed_at,
       seat_label(h.seat_id) AS seat,
       h.old_state,
       h.new_state,
       h.booking_id,
       sum(CASE WHEN h.new_state = 'AVAILABLE' THEN 1 ELSE 0 END
         - CASE WHEN h.old_state = 'AVAILABLE' THEN 1 ELSE 0 END)
         OVER (ORDER BY h.changed_at, h.history_id) AS available_after
FROM seat_status_history h
WHERE h.performance_id = (SELECT performance_id FROM v_seat_availability
                          WHERE almost_sold_out ORDER BY performance_id LIMIT 1)
ORDER BY h.changed_at, h.history_id;


-- Q20 ------------------------------------------------------------------
-- Latecomers: tickets scanned after the curtain went up, how late they were,
-- and how often that customer has done it.
-- rows: 58
SELECT c.customer_id,
       c.full_name,
       ci.booking_id,
       ci.line_no,
       p.starts_at,
       round(extract(epoch FROM ci.checked_at - p.starts_at) / 60)  AS minutes_late,
       count(*) OVER (PARTITION BY c.customer_id)                   AS late_arrivals_of_customer
FROM check_in ci
JOIN booking b     USING (booking_id)
JOIN customer c    USING (customer_id)
JOIN performance p ON p.performance_id = b.performance_id
WHERE ci.checked_at > p.starts_at
ORDER BY minutes_late DESC, ci.booking_id, ci.line_no;
