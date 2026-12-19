-- 02_functions.sql — the scenario's three functions and four procedures.
--
--   booking_amounts(booking_id)               BR9 step by step: subtotal, discount,
--                                             fee, VAT and total
--   booking_total(booking_id)                 BR9's total, used by the triggers
--   promo_uses_left(promo_code_id)            BR5's remaining redemptions
--   seat_map(performance_id)                  table function: one row per seat
--
--   hold_seats(booking_id, seat_ids)          BR1, BR2: put seats on hold
--   confirm_booking(booking_id)               BR2: turn the hold into a sale
--   check_in_ticket(booking_id, line_no, gate) BR3: scan one ticket at the door
--   move_booking(booking_id, new_performance_id, new_seat_ids)   BR7
--   cancel_booking(booking_id)                BR3: cancel, and give the seats back
--
-- Every procedure runs as one atomic unit: it has no COMMIT inside and does not
-- swallow its own errors, so if any step fails, PostgreSQL undoes every step
-- of that CALL. Tests 55 and 58 show it on hold_seats and move_booking.
--
-- The procedures are SECURITY DEFINER: they run with their owner's rights, so
-- in part 3 the clerk roles can be given EXECUTE on them but no UPDATE on
-- seat_status, which is then only ever changed through these procedures.
-- SET search_path = ticket, pg_temp fixes where every unqualified name is
-- looked up. Without it, a caller could put a schema of their own first in
-- their search_path, create a "seat_status" there, and have the procedure -
-- running with the owner's rights - use theirs instead.
--
-- Inside a SECURITY DEFINER procedure current_user is the owner, so the
-- history rows record session_user: the person who actually logged in.

SET search_path = ticket, public;


-- ============================================================== functions

-- ---------------------------------------------------------- booking_amounts
-- BR9 written out one amount at a time:
--   subtotal = the line prices added up
--   discount = the promo code's percentage of the subtotal, to the kurus
--   fee      = 10.00 TRY per ticket
--   vat      = 20 % of (subtotal - discount + fee), to the kurus
--   total    = subtotal - discount + fee + vat
-- Nothing here is stored. The discount is worked out from the lines every
-- time, so it shrinks when a line leaves and is gone when the code is taken
-- back. A booking with no lines gives zeros: an aggregate without GROUP BY
-- always returns one row.
CREATE FUNCTION ticket.booking_amounts(p_booking_id int)
RETURNS TABLE (subtotal numeric, discount numeric, fee numeric, vat numeric, total numeric)
LANGUAGE sql STABLE AS $$
    WITH lines AS (
        SELECT coalesce(sum(unit_price), 0) AS subtotal, count(*) AS tickets
        FROM ticket.booking_line
        WHERE booking_id = p_booking_id
    ), promo AS (
        SELECT coalesce(max(pc.discount_pct), 0) AS pct
        FROM ticket.promo_redemption r
        JOIN ticket.promo_code pc ON pc.promo_code_id = r.promo_code_id
        WHERE r.booking_id = p_booking_id
    ), parts AS (
        SELECT l.subtotal,
               round(l.subtotal * p.pct / 100, 2) AS discount,
               10.00 * l.tickets                  AS fee
        FROM lines l, promo p
    ), taxed AS (
        SELECT subtotal, discount, fee,
               round((subtotal - discount + fee) * 0.20, 2) AS vat
        FROM parts
    )
    SELECT subtotal, discount, fee, vat, subtotal - discount + fee + vat
    FROM taxed;
$$;


-- ------------------------------------------------------------ booking_total
-- The last column of booking_amounts(). The triggers of 03_triggers.sql store
-- it in booking.total_amount. Query 8 of 10_queries.sql deliberately writes
-- BR9 out again instead of calling either function, so that a mistake here
-- cannot hide itself on both sides of its comparison.
CREATE FUNCTION ticket.booking_total(p_booking_id int) RETURNS numeric
LANGUAGE sql STABLE AS $$
    SELECT total FROM ticket.booking_amounts(p_booking_id);
$$;


-- ---------------------------------------------------------- promo_uses_left
-- BR5 counts redemptions as rows, never as a stored counter: the write-skew
-- experiment of the concurrency part depends on it. NULL for an unknown code.
CREATE FUNCTION ticket.promo_uses_left(p_promo_code_id int) RETURNS int
LANGUAGE sql STABLE AS $$
    SELECT pc.max_redemptions
           - (SELECT count(*) FROM ticket.promo_redemption r
              WHERE r.promo_code_id = pc.promo_code_id)::int
    FROM ticket.promo_code pc
    WHERE pc.promo_code_id = p_promo_code_id;
$$;


-- ----------------------------------------------------------------- seat_map
-- The table function: every seat of the performance's hall with its label,
-- section, category, today's price and current status, in seating order.
CREATE FUNCTION ticket.seat_map(p_performance_id int)
RETURNS TABLE (label text, section text, category text, price numeric, status ticket.seat_state)
LANGUAGE sql STABLE AS $$
    SELECT ticket.seat_label(s.seat_id), sc.code, c.code, pl.price, ss.state
    FROM ticket.performance p
    JOIN ticket.section sc         ON sc.hall_id = p.hall_id
    JOIN ticket.seat s             ON s.section_id = sc.section_id
    JOIN ticket.ticket_category c  ON c.category_id = sc.category_id
    LEFT JOIN ticket.price_list pl ON pl.performance_id = p.performance_id
                                  AND pl.category_id = sc.category_id
    LEFT JOIN ticket.seat_status ss ON ss.performance_id = p.performance_id
                                   AND ss.seat_id = s.seat_id
    WHERE p.performance_id = p_performance_id
    ORDER BY sc.code, s.row_label, s.seat_number;
$$;


-- ============================================================= procedures

-- --------------------------------------------------------------- hold_seats
-- BR1/BR2: each seat must be part of the booking's performance and AVAILABLE
-- right now. The seat moves through a history row (the trigger updates the seat
-- map and seats_remaining) and becomes a line with no price (the trigger takes
-- it from the price list and totals the booking).
CREATE PROCEDURE ticket.hold_seats(p_booking_id int, p_seat_ids int[])
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = ticket, pg_temp
AS $$
DECLARE
    v_perf   int;
    v_status booking_status;
    v_seat   int;
    v_state  seat_state;
    v_owner  int;
    v_line   int;
BEGIN
    SELECT performance_id, status INTO v_perf, v_status
    FROM booking WHERE booking_id = p_booking_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'booking % does not exist', p_booking_id;
    END IF;
    IF v_status <> 'HELD' THEN
        RAISE EXCEPTION 'booking % is %, seats can only be held for a HELD booking',
            p_booking_id, v_status;
    END IF;
    IF coalesce(array_length(p_seat_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'no seats were given for booking %', p_booking_id;
    END IF;

    -- Lock every requested seat first, always in seat_id order: two clerks
    -- holding overlapping seats then queue one behind the other instead of
    -- each locking half and waiting for the other (a deadlock).
    PERFORM 1 FROM seat_status
    WHERE performance_id = v_perf AND seat_id = ANY (p_seat_ids)
    ORDER BY seat_id
    FOR UPDATE;

    SELECT coalesce(max(line_no), 0) INTO v_line
    FROM booking_line WHERE booking_id = p_booking_id;

    FOREACH v_seat IN ARRAY p_seat_ids LOOP
        SELECT state, booking_id INTO v_state, v_owner
        FROM seat_status
        WHERE performance_id = v_perf AND seat_id = v_seat;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'seat % is not part of performance %',
                coalesce(seat_label(v_seat), v_seat::text), v_perf;
        END IF;
        IF v_state <> 'AVAILABLE' THEN
            RAISE EXCEPTION 'seat % of performance % is %, cannot hold it for booking %',
                seat_label(v_seat), v_perf,
                v_state || coalesce(' to booking ' || v_owner, ''), p_booking_id;
        END IF;

        INSERT INTO seat_status_history
            (performance_id, seat_id, old_state, new_state, booking_id, changed_by)
        VALUES (v_perf, v_seat, 'AVAILABLE', 'HELD', p_booking_id, session_user);

        v_line := v_line + 1;
        INSERT INTO booking_line (booking_id, line_no, seat_id)
        VALUES (p_booking_id, v_line, v_seat);
    END LOOP;
END;
$$;


-- ---------------------------------------------------------- confirm_booking
-- BR2: at least one line, a hold no older than 10 minutes, and every line's
-- seat HELD by this very booking. Then every seat becomes SOLD; the booking
-- trigger checks HELD -> CONFIRMED and stamps confirmed_at.
CREATE PROCEDURE ticket.confirm_booking(p_booking_id int)
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = ticket, pg_temp
AS $$
DECLARE
    v_perf   int;
    v_status booking_status;
    v_held   timestamptz;
    v_lines  int;
    v_bad    record;
BEGIN
    SELECT performance_id, status, held_at INTO v_perf, v_status, v_held
    FROM booking WHERE booking_id = p_booking_id
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'booking % does not exist', p_booking_id;
    END IF;
    IF v_status <> 'HELD' THEN
        RAISE EXCEPTION 'booking % is %, only a HELD booking can be confirmed',
            p_booking_id, v_status;
    END IF;

    SELECT count(*) INTO v_lines FROM booking_line WHERE booking_id = p_booking_id;
    IF v_lines = 0 THEN
        RAISE EXCEPTION 'booking % has no tickets, it cannot be confirmed', p_booking_id;
    END IF;

    IF now() - v_held > interval '10 minutes' THEN
        RAISE EXCEPTION 'booking % was held at %, more than 10 minutes ago: the hold has expired',
            p_booking_id, to_char(v_held, 'YYYY-MM-DD HH24:MI');
    END IF;

    SELECT bl.line_no, bl.seat_id, ss.state INTO v_bad
    FROM booking_line bl
    LEFT JOIN seat_status ss ON ss.performance_id = v_perf AND ss.seat_id = bl.seat_id
    WHERE bl.booking_id = p_booking_id
      AND (ss.state IS DISTINCT FROM 'HELD' OR ss.booking_id IS DISTINCT FROM p_booking_id)
    LIMIT 1;
    IF FOUND THEN
        RAISE EXCEPTION 'seat % of ticket % is not held by booking % (it is %)',
            seat_label(v_bad.seat_id), v_bad.line_no, p_booking_id,
            coalesce(v_bad.state::text, 'not on the seat map');
    END IF;

    INSERT INTO seat_status_history
        (performance_id, seat_id, old_state, new_state, booking_id, changed_by)
    SELECT v_perf, seat_id, 'HELD', 'SOLD', p_booking_id, session_user
    FROM booking_line WHERE booking_id = p_booking_id;

    UPDATE booking SET status = 'CONFIRMED' WHERE booking_id = p_booking_id;
END;
$$;


-- ---------------------------------------------------------- check_in_ticket
-- BR3: a ticket is checked in at most once, only for a CONFIRMED or CHECKED_IN
-- booking, and the first check-in moves the booking to CHECKED_IN.
--
-- The nested BEGIN ... EXCEPTION block is the project's savepoint. The
-- procedure does not first look for an earlier check-in and then insert:
-- two gates scanning the same ticket at the same moment could both look,
-- both find nothing and both insert. Instead it inserts straight away and lets
-- the primary key of check_in decide. If the key refuses, the block's EXCEPTION
-- clause runs; entering it rolls back to the savepoint PostgreSQL set at the
-- block's BEGIN, so the failed insert leaves nothing behind, and the clause
-- replaces the bare key violation with a message that says when and where
-- that ticket was already scanned.
--
-- Door staff check tickets in only at their own venue (the row-level security
-- bonus, 05_security.sql). This procedure runs as its owner, whom the policy
-- does not filter, so it compares the two venues itself.
CREATE PROCEDURE ticket.check_in_ticket(p_booking_id int, p_line_no int, p_gate text)
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = ticket, pg_temp
AS $$
DECLARE
    v_status      booking_status;
    v_staff       int;
    v_staff_venue int;
    v_venue       int;
    v_when        timestamptz;
    v_gate        text;
BEGIN
    SELECT status INTO v_status FROM booking WHERE booking_id = p_booking_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'booking % does not exist', p_booking_id;
    END IF;
    IF v_status NOT IN ('CONFIRMED', 'CHECKED_IN') THEN
        RAISE EXCEPTION 'booking % is %, only a confirmed ticket can be checked in',
            p_booking_id, v_status;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM booking_line
                   WHERE booking_id = p_booking_id AND line_no = p_line_no) THEN
        RAISE EXCEPTION 'booking % has no ticket %', p_booking_id, p_line_no;
    END IF;

    SELECT staff_id, venue_id INTO v_staff, v_staff_venue
    FROM staff WHERE login_name = session_user;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'database user % is not registered as staff and cannot check tickets in',
            session_user;
    END IF;

    SELECT h.venue_id INTO v_venue
    FROM booking b
    JOIN performance p ON p.performance_id = b.performance_id
    JOIN hall h        ON h.hall_id = p.hall_id
    WHERE b.booking_id = p_booking_id;
    IF v_venue IS DISTINCT FROM v_staff_venue THEN
        RAISE EXCEPTION 'booking % is at venue %, but % works at venue %',
            p_booking_id, v_venue, session_user, v_staff_venue;
    END IF;

    BEGIN
        INSERT INTO check_in (booking_id, line_no, door_staff_id, gate)
        VALUES (p_booking_id, p_line_no, v_staff, p_gate);
    EXCEPTION WHEN unique_violation THEN
        SELECT checked_at, gate INTO v_when, v_gate
        FROM check_in WHERE booking_id = p_booking_id AND line_no = p_line_no;
        RAISE EXCEPTION 'ticket % of booking % was already checked in at % at gate %',
            p_line_no, p_booking_id, to_char(v_when, 'HH24:MI'), v_gate;
    END;

    IF v_status = 'CONFIRMED' THEN
        UPDATE booking SET status = 'CHECKED_IN' WHERE booking_id = p_booking_id;
    END IF;
END;
$$;


-- ------------------------------------------------------------- move_booking
-- BR7: a CONFIRMED booking moves to another performance of the same event.
-- new_seat_ids[i] is the new seat of ticket (line) i; it must be in the same
-- ticket category as the old one and AVAILABLE. New seats become SOLD, old
-- seats AVAILABLE, the line prices do not change - all or nothing.
CREATE PROCEDURE ticket.move_booking(p_booking_id int, p_new_performance_id int, p_new_seat_ids int[])
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = ticket, pg_temp
AS $$
DECLARE
    v_old_perf  int;
    v_status    booking_status;
    v_event     int;
    v_new_event int;
    v_lines     int;
    v_new       int;
    v_state     seat_state;
    v_owner     int;
    r           record;
BEGIN
    SELECT b.performance_id, b.status, p.event_id INTO v_old_perf, v_status, v_event
    FROM booking b JOIN performance p ON p.performance_id = b.performance_id
    WHERE b.booking_id = p_booking_id
    FOR UPDATE OF b;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'booking % does not exist', p_booking_id;
    END IF;
    IF v_status <> 'CONFIRMED' THEN
        RAISE EXCEPTION 'booking % is %, only a CONFIRMED booking can be moved',
            p_booking_id, v_status;
    END IF;

    SELECT event_id INTO v_new_event FROM performance WHERE performance_id = p_new_performance_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'performance % does not exist', p_new_performance_id;
    END IF;
    IF v_new_event <> v_event THEN
        RAISE EXCEPTION 'performance % is of another event; booking % can only move within event %',
            p_new_performance_id, p_booking_id, v_event;
    END IF;
    IF p_new_performance_id = v_old_perf THEN
        RAISE EXCEPTION 'booking % is already for performance %', p_booking_id, v_old_perf;
    END IF;

    SELECT count(*) INTO v_lines FROM booking_line WHERE booking_id = p_booking_id;
    IF coalesce(array_length(p_new_seat_ids, 1), 0) <> v_lines THEN
        RAISE EXCEPTION 'booking % has % tickets but % new seats were given',
            p_booking_id, v_lines, coalesce(array_length(p_new_seat_ids, 1), 0);
    END IF;

    -- same locking rule as hold_seats
    PERFORM 1 FROM seat_status
    WHERE performance_id = p_new_performance_id AND seat_id = ANY (p_new_seat_ids)
    ORDER BY seat_id
    FOR UPDATE;

    FOR r IN SELECT bl.line_no, bl.seat_id, sc.category_id
             FROM booking_line bl
             JOIN seat s     ON s.seat_id = bl.seat_id
             JOIN section sc ON sc.section_id = s.section_id
             WHERE bl.booking_id = p_booking_id
             ORDER BY bl.line_no
    LOOP
        v_new := p_new_seat_ids[r.line_no];
        IF v_new IS NULL THEN
            RAISE EXCEPTION 'no new seat was given for ticket % of booking %',
                r.line_no, p_booking_id;
        END IF;

        IF (SELECT sc.category_id FROM seat s JOIN section sc ON sc.section_id = s.section_id
            WHERE s.seat_id = v_new) IS DISTINCT FROM r.category_id THEN
            RAISE EXCEPTION 'seat % is not in the same ticket category as seat % of ticket %',
                coalesce(seat_label(v_new), v_new::text), seat_label(r.seat_id), r.line_no;
        END IF;

        SELECT state, booking_id INTO v_state, v_owner
        FROM seat_status
        WHERE performance_id = p_new_performance_id AND seat_id = v_new;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'seat % is not part of performance %',
                seat_label(v_new), p_new_performance_id;
        END IF;
        IF v_state <> 'AVAILABLE' THEN
            RAISE EXCEPTION 'seat % of performance % is %, cannot move ticket % of booking % there',
                seat_label(v_new), p_new_performance_id,
                v_state || coalesce(' to booking ' || v_owner, ''), r.line_no, p_booking_id;
        END IF;

        -- the new seat: held, then sold - the seat trigger allows no shortcut
        INSERT INTO seat_status_history
            (performance_id, seat_id, old_state, new_state, booking_id, changed_by)
        VALUES (p_new_performance_id, v_new, 'AVAILABLE', 'HELD', p_booking_id, session_user);
        INSERT INTO seat_status_history
            (performance_id, seat_id, old_state, new_state, booking_id, changed_by)
        VALUES (p_new_performance_id, v_new, 'HELD', 'SOLD', p_booking_id, session_user);

        -- the old seat goes back on sale
        INSERT INTO seat_status_history
            (performance_id, seat_id, old_state, new_state, changed_by)
        VALUES (v_old_perf, r.seat_id, 'SOLD', 'AVAILABLE', session_user);

        -- the line keeps its price (BR7); only its seat changes
        UPDATE booking_line SET seat_id = v_new
        WHERE booking_id = p_booking_id AND line_no = r.line_no;
    END LOOP;

    UPDATE booking SET performance_id = p_new_performance_id WHERE booking_id = p_booking_id;
END;
$$;


-- ----------------------------------------------------------- cancel_booking
-- BR3: a HELD or CONFIRMED booking is cancelled; the booking trigger refuses
-- any other status and gives the seats back. Not one of the four procedures
-- the assignment names: it is how a box-office clerk cancels. The clerks get
-- EXECUTE on it but no UPDATE on booking, because with UPDATE they could also
-- set CONFIRMED or CHECKED_IN by hand, without the checks of confirm_booking
-- and check_in_ticket.
CREATE PROCEDURE ticket.cancel_booking(p_booking_id int)
LANGUAGE plpgsql
SECURITY DEFINER SET search_path = ticket, pg_temp
AS $$
BEGIN
    UPDATE booking SET status = 'CANCELLED' WHERE booking_id = p_booking_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'booking % does not exist', p_booking_id;
    END IF;
END;
$$;
