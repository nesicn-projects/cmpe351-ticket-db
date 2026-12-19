-- 21_security_tests.sql — one allowed and one denied action for every role.
--
--   psql -d ticketdb -f sql/21_security_tests.sql
--
-- Run it as the superuser who ran build.sh, on the database build.sh filled
-- with sample data. Each role is taken with SET ROLE. The clerk and the door
-- staff are first "logged in" as the demo users with SET SESSION AUTHORIZATION
-- (superuser only): check_in_ticket and the row-level security policy ask
-- session_user, the user who logged in, not current_user, the role in use.
--
-- Every line printed is a PASS. A denied action shows the error PostgreSQL
-- gave, "permission denied for ..."; an action that should have been denied
-- but went through, or an allowed one that failed, stops the script with an
-- error. Everything runs in one transaction that is rolled back.
--
-- These files are UTF-8; on a Windows console psql would otherwise read them
-- in the console's own code page and mangle the Turkish names.
\encoding UTF8

\set ON_ERROR_STOP 1
BEGIN;
SET search_path = ticket, public;

-- A promo code the clerk can redeem whatever today's date is.
INSERT INTO promo_code (code, discount_pct, valid_from, valid_to, max_redemptions)
VALUES ('GUVENLIK10', 10, DATE '2026-01-01', DATE '2099-12-31', 5);

-- The rows the tests use, looked up once here. The roles read them from this
-- temporary table, which disappears with the ROLLBACK.
CREATE TEMP TABLE t AS
SELECT f.perf,
       (SELECT array_agg(seat_id) FROM (SELECT seat_id FROM seat_status
            WHERE performance_id = f.perf AND state = 'AVAILABLE'
            ORDER BY seat_id LIMIT 4) s)                                     AS seats,
       (SELECT min(customer_id) FROM customer)                             AS cust,
       (SELECT min(staff_id) FROM staff WHERE job_title = 'box office clerk') AS clerk,
       (SELECT promo_code_id FROM promo_code WHERE code = 'GUVENLIK10')    AS promo,
       (SELECT min(performance_id) FROM performance)                       AS price_perf,
       (SELECT min(event_id) FROM event)                                   AS ev,
       (SELECT min(hall_id) FROM hall)                                     AS hall,
       (SELECT min(organizer_id) FROM organizer)                           AS org,
       (SELECT min(pay.payment_id) FROM payment pay
         WHERE NOT EXISTS (SELECT 1 FROM refund r
                           WHERE r.payment_id = pay.payment_id))           AS pay,
       d.venue_id                                                          AS door_venue,
       (SELECT min(b.booking_id) FROM booking b
          JOIN performance p ON p.performance_id = b.performance_id
          JOIN hall h        ON h.hall_id = p.hall_id
         WHERE b.status = 'CONFIRMED' AND h.venue_id = d.venue_id)         AS own_bkg,
       (SELECT min(b.booking_id) FROM booking b
          JOIN performance p ON p.performance_id = b.performance_id
          JOIN hall h        ON h.hall_id = p.hall_id
         WHERE b.status = 'CONFIRMED' AND h.venue_id <> d.venue_id)        AS other_bkg
FROM (SELECT performance_id AS perf FROM seat_status WHERE state = 'AVAILABLE'
      GROUP BY performance_id ORDER BY count(*) DESC, performance_id LIMIT 1) f,
     (SELECT venue_id FROM staff WHERE login_name = 'door_demo') d;
GRANT SELECT ON t TO PUBLIC;

-- a booking still waiting for its seats: finance_officer will try to fill it
INSERT INTO booking (performance_id, customer_id, channel) SELECT perf, cust, 'ONLINE' FROM t;

DO $$
BEGIN
    IF (SELECT own_bkg FROM t) IS NULL THEN
        RAISE EXCEPTION 'these tests need the sample data: run build.sh first';
    END IF;
END $$;


\echo ''
\echo '=== ticket_admin ==='
SET ROLE ticket_admin;

DO $$
DECLARE who text;
BEGIN
    UPDATE price_list SET price = price + 10 WHERE performance_id = (SELECT price_perf FROM t);
    SELECT changed_by INTO who FROM audit_log ORDER BY audit_id DESC LIMIT 1;
    IF who IS DISTINCT FROM 'ticket_admin' THEN
        RAISE EXCEPTION 'FAIL: the audit log names % instead of ticket_admin', who;
    END IF;
    RAISE NOTICE 'PASS  ticket_admin       allowed  changes prices; the audit log names ticket_admin';
END $$;

DO $$
BEGIN
    DELETE FROM audit_log;
    RAISE EXCEPTION 'FAIL: ticket_admin could delete from the audit log';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'PASS  ticket_admin       denied   DELETE FROM audit_log: %', SQLERRM;
END $$;

RESET ROLE;


\echo ''
\echo '=== box_office_clerk (logged in as clerk_demo) ==='
SET SESSION AUTHORIZATION clerk_demo;
SET ROLE box_office_clerk;

DO $$
DECLARE b int; s int[];
BEGIN
    SELECT seats[1:2] INTO s FROM t;
    INSERT INTO booking (performance_id, customer_id, clerk_staff_id, channel)
        SELECT perf, cust, clerk, 'BOX_OFFICE' FROM t
        RETURNING booking_id INTO b;
    CALL hold_seats(b, s);
    INSERT INTO promo_redemption (promo_code_id, booking_id) SELECT promo, b FROM t;
    CALL confirm_booking(b);
    INSERT INTO payment (booking_id, method, amount)
        SELECT b, 'CARD', total_amount FROM booking WHERE booking_id = b;

    IF (SELECT count(*) FROM seat_status WHERE booking_id = b AND state = 'SOLD') <> 2
       OR (SELECT outstanding FROM v_booking_balance WHERE booking_id = b) <> 0 THEN
        RAISE EXCEPTION 'FAIL: the sale of booking % is not complete', b;
    END IF;

    -- the customer changes their mind: the booking is cancelled and refunded
    CALL cancel_booking(b);
    INSERT INTO refund (payment_id, amount)
        SELECT payment_id, amount FROM payment WHERE booking_id = b;
    IF (SELECT count(*) FROM seat_status
        WHERE performance_id = (SELECT perf FROM t) AND seat_id = ANY (s) AND state = 'AVAILABLE') <> 2
       OR (SELECT refunded <> paid FROM v_booking_balance WHERE booking_id = b) THEN
        RAISE EXCEPTION 'FAIL: the cancellation of booking % is not complete', b;
    END IF;
    RAISE NOTICE 'PASS  box_office_clerk   allowed  sells two seats with a promo code, takes the payment, then cancels and refunds';
END $$;

DO $$
BEGIN
    -- block every free seat of the performance, with no history row
    UPDATE seat_status SET state = 'BLOCKED'
    WHERE performance_id = (SELECT perf FROM t) AND state = 'AVAILABLE';
    RAISE EXCEPTION 'FAIL: box_office_clerk could write seat_status';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'PASS  box_office_clerk   denied   UPDATE seat_status: %', SQLERRM;
END $$;

RESET ROLE;
RESET SESSION AUTHORIZATION;


\echo ''
\echo '=== door_staff (logged in as door_demo) ==='
SET SESSION AUTHORIZATION door_demo;
SET ROLE door_staff;

DO $$
DECLARE n int; elsewhere int; b int; p int;
BEGIN
    SELECT count(*), count(*) FILTER (WHERE h.venue_id <> (SELECT door_venue FROM t))
      INTO n, elsewhere
    FROM booking bk
    JOIN performance p ON p.performance_id = bk.performance_id
    JOIN hall h        ON h.hall_id = p.hall_id;
    IF n = 0 OR elsewhere <> 0 THEN
        RAISE EXCEPTION 'FAIL: door_demo sees % bookings, % of them at other venues', n, elsewhere;
    END IF;
    SELECT own_bkg INTO b FROM t;
    SELECT performance_id INTO p FROM booking WHERE booking_id = b;
    PERFORM label FROM seat_map(p);
    CALL check_in_ticket(b, 1, 'A');
    RAISE NOTICE 'PASS  door_staff         allowed  sees % bookings, all at venue %, reads the seat map, checks one in',
        n, (SELECT door_venue FROM t);
END $$;

DO $$
BEGIN
    INSERT INTO check_in (booking_id, line_no, door_staff_id, gate) VALUES (1, 1, 1, 'A');
    RAISE EXCEPTION 'FAIL: door_staff could write check_in directly';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'PASS  door_staff         denied   INSERT INTO check_in: %', SQLERRM;
END $$;

-- the row-level security bonus: another venue's booking is neither visible
-- nor possible to check in
DO $$
DECLARE b int; m text;
BEGIN
    SELECT other_bkg INTO b FROM t;
    IF EXISTS (SELECT 1 FROM booking WHERE booking_id = b) THEN
        RAISE EXCEPTION 'FAIL: door_demo can see booking % of another venue', b;
    END IF;
    BEGIN
        CALL check_in_ticket(b, 1, 'A');
        RAISE EXCEPTION 'FAIL: door_demo checked in booking % of another venue', b;
    EXCEPTION WHEN raise_exception THEN
        GET STACKED DIAGNOSTICS m = MESSAGE_TEXT;
        IF m LIKE 'FAIL:%' THEN RAISE; END IF;
        IF m NOT LIKE '%works at venue%' THEN
            RAISE EXCEPTION 'FAIL: wrong error from check_in_ticket: %', m;
        END IF;
    END;
    RAISE NOTICE 'PASS  door_staff (RLS)   cannot see booking % of another venue; check-in refused: "%"', b, m;
END $$;

RESET ROLE;
RESET SESSION AUTHORIZATION;


\echo ''
\echo '=== event_planner ==='
SET ROLE event_planner;

DO $$
BEGIN
    INSERT INTO performance (event_id, hall_id, starts_at, ends_at)
        SELECT ev, hall, '2027-01-15 20:00+03', '2027-01-15 22:00+03' FROM t;
    UPDATE price_list SET price = price + 25 WHERE performance_id = (SELECT price_perf FROM t);
    RAISE NOTICE 'PASS  event_planner      allowed  adds a performance and changes prices';
END $$;

DO $$
BEGIN
    UPDATE performance SET seats_remaining = 0 WHERE performance_id = (SELECT price_perf FROM t);
    RAISE EXCEPTION 'FAIL: event_planner could write seats_remaining';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'PASS  event_planner      denied   UPDATE performance SET seats_remaining: %', SQLERRM;
END $$;

RESET ROLE;


\echo ''
\echo '=== finance_officer ==='
SET ROLE finance_officer;

DO $$
DECLARE rate numeric;
BEGIN
    INSERT INTO organizer (name, organizer_kind, email, commission_rate, contract_fee, contract_year)
    VALUES ('Ege Konser Organizasyon', 'CONCERT_PROMOTER', 'iletisim@egekonser.example', 10.00, 40000.00, 2027);
    SELECT commission_rate INTO rate FROM organizer WHERE organizer_id = (SELECT org FROM t);
    UPDATE organizer SET commission_rate = rate + 1 WHERE organizer_id = (SELECT org FROM t);
    INSERT INTO refund (payment_id, amount) SELECT pay, 1.00 FROM t;
    RAISE NOTICE 'PASS  finance_officer    allowed  registers an organizer, reads and raises a commission rate (BR12), records a refund';
END $$;

DO $$
DECLARE b int; s int[];
BEGIN
    SELECT booking_id INTO b FROM booking
    WHERE performance_id = (SELECT perf FROM t) AND status = 'HELD';
    SELECT seats[3:4] INTO s FROM t;
    CALL hold_seats(b, s);
    RAISE EXCEPTION 'FAIL: finance_officer could call hold_seats';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'PASS  finance_officer    denied   CALL hold_seats: %', SQLERRM;
END $$;

RESET ROLE;


\echo ''
\echo '=== marketing_officer ==='
SET ROLE marketing_officer;

DO $$
BEGIN
    INSERT INTO promo_code (code, discount_pct, valid_from, valid_to, max_redemptions)
    VALUES ('YILBASI15', 15, DATE '2026-12-20', DATE '2027-01-10', 100);
    PERFORM name FROM v_organizer_directory;
    RAISE NOTICE 'PASS  marketing_officer  allowed  creates a promo code and reads the organizer directory';
END $$;

DO $$
BEGIN
    PERFORM commission_rate FROM organizer;
    RAISE EXCEPTION 'FAIL: marketing_officer could read commission rates';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'PASS  marketing_officer  denied   reading commission_rate (BR12): %', SQLERRM;
END $$;

RESET ROLE;


\echo ''
\echo '=== auditor ==='
SET ROLE auditor;

-- the log now holds the price changes of ticket_admin and event_planner and
-- the contract change of finance_officer; the auditor must see only the first
DO $$
DECLARE prices int; contracts int;
BEGIN
    SELECT count(*) FILTER (WHERE table_name = 'price_list' AND changed_by = 'event_planner'),
           count(*) FILTER (WHERE table_name = 'organizer')
      INTO prices, contracts
    FROM audit_log;
    IF prices = 0 OR contracts <> 0 THEN
        RAISE EXCEPTION 'FAIL: the auditor sees % price and % contract changes', prices, contracts;
    END IF;
    PERFORM name, email FROM organizer;
    RAISE NOTICE 'PASS  auditor            allowed  reads the audit log (% price changes by event_planner), no contract terms', prices;
END $$;

DO $$
BEGIN
    UPDATE booking SET total_amount = 0 WHERE booking_id = (SELECT own_bkg FROM t);
    RAISE EXCEPTION 'FAIL: the auditor could change a booking';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'PASS  auditor            denied   UPDATE booking: %', SQLERRM;
END $$;

DO $$
BEGIN
    PERFORM commission_rate FROM organizer;
    RAISE EXCEPTION 'FAIL: the auditor could read commission rates';
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'PASS  auditor            denied   reading commission_rate (BR12): %', SQLERRM;
END $$;

RESET ROLE;


\echo ''
\echo 'All security tests finished: every line above is PASS.'
ROLLBACK;
