-- 02_functions.sql — the scenario's functions and procedures.
--
-- So far this holds booking_total(), one of the three required functions. It is
-- here early because the triggers of 03_triggers.sql need it: BR9's formula
-- now lives in exactly one place, and every trigger that keeps the total right
-- calls it. seat_map(), promo_uses_left() and the four procedures follow.
--
-- Query 8 of 10_queries.sql deliberately does NOT call this function. It writes
-- the formula out again, so that a mistake in booking_total() would show up as
-- disagreeing rows instead of being copied into both sides of the comparison.

SET search_path = ticket, public;


-- ------------------------------------------------------------ booking_total
-- BR9: (sum of the line prices - promo discount + 10.00 TRY per ticket)
--      + 20 % VAT on that amount.
-- The discount is a percentage of the line prices. A booking with no lines
-- left totals 0: the aggregate without GROUP BY always returns one row.
CREATE FUNCTION ticket.booking_total(p_booking_id int) RETURNS numeric
LANGUAGE sql STABLE AS $$
    SELECT round(round(l.net
                       - round(l.net * coalesce(pc.discount_pct, 0) / 100, 2)
                       + 10.00 * l.tickets, 2) * 1.20, 2)
    FROM (SELECT coalesce(sum(unit_price), 0) AS net, count(*) AS tickets
          FROM ticket.booking_line
          WHERE booking_id = p_booking_id) l
    LEFT JOIN ticket.promo_redemption r ON r.booking_id = p_booking_id
    LEFT JOIN ticket.promo_code pc      ON pc.promo_code_id = r.promo_code_id;
$$;
