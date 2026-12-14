-- 20_tests.sql — checks that the constraints in 01_schema.sql actually work.
--
--   psql -v ON_ERROR_STOP=1 -d ticketdb -f sql/20_tests.sql
--     all tests pass   -> exit code 0
--     a test fails     -> exit code 3
--
-- Each negative test tries something that MUST be rejected. If the database
-- rejects it, we catch the exception and print PASS. If it is accepted by
-- mistake, we raise our own exception and the script stops (exit code 3).
--
-- Catching the error class alone is not enough: a wrong fixture could raise a
-- check_violation from some other constraint and the test would still pass.
-- So every negative test also reads the constraint that actually fired
--     GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
-- and fails unless it is the one the test is about. Test 4 shows why this is
-- better than checking the SQLSTATE: a violated ON DELETE RESTRICT raises
-- 23001 on PostgreSQL 18 but 23503 on 16, while the constraint name is the
-- same on both. (For a domain, PostgreSQL names the check <domain>_check.)
-- Everything runs in one transaction and is rolled back at the end, so the
-- database is left unchanged and the script can be run again any time.

\set ON_ERROR_STOP on
BEGIN;
SET search_path = ticket, public;

-- ------------------------------------------------------------- fixtures
INSERT INTO venue (name, city, address) VALUES ('Test Sahne', 'Izmir', 'Konak');
INSERT INTO hall (venue_id, name)
    SELECT venue_id, 'Test Salon' FROM venue WHERE name = 'Test Sahne';
INSERT INTO ticket_category (code, name, rank) VALUES ('TVIP', 'Test VIP', 11);
INSERT INTO section (hall_id, code, category_id)
    SELECT h.hall_id, 'TPAR', c.category_id
    FROM hall h, ticket_category c WHERE h.name = 'Test Salon' AND c.code = 'TVIP';
INSERT INTO seat (section_id, row_label, seat_number)
    SELECT section_id, 'A', 1 FROM section WHERE code = 'TPAR';
INSERT INTO organizer (name, organizer_kind, email, commission_rate, contract_fee, contract_year)
    VALUES ('Test Organizatör', 'CONCERT_PROMOTER', 'test@ladin.example', 10.00, 1000.00, 2026);
INSERT INTO event (organizer_id, title, event_kind, artist_name, genre)
    SELECT organizer_id, 'Test Konseri', 'CONCERT', 'Test Sanatçı', 'Rock'
    FROM organizer WHERE name = 'Test Organizatör';
INSERT INTO performance (event_id, hall_id, starts_at, ends_at)
    SELECT e.event_id, h.hall_id, '2026-06-01 20:00+03', '2026-06-01 22:00+03'
    FROM event e, hall h WHERE e.title = 'Test Konseri' AND h.name = 'Test Salon';

-- -------------------------------------------- fixtures for the part 3 tables
INSERT INTO section (hall_id, code, category_id)
    SELECT h.hall_id, 'TBAL', c.category_id
    FROM hall h, ticket_category c WHERE h.name = 'Test Salon' AND c.code = 'TVIP';
INSERT INTO customer (full_name, email, city)
    VALUES ('Test Müşteri', 'musteri@ladin.example', 'Izmir');
INSERT INTO staff (full_name, job_title, venue_id, hired_on)
    SELECT 'Test Gişeci', 'box office clerk', venue_id, DATE '2026-01-05'
    FROM venue WHERE name = 'Test Sahne';
INSERT INTO staff (full_name, job_title, venue_id, section_id, hired_on)
    SELECT 'Test Yer Gösterici', 'usher', h.venue_id, s.section_id, DATE '2026-01-05'
    FROM hall h, section s WHERE h.name = 'Test Salon' AND s.code = 'TPAR';
INSERT INTO booking (performance_id, customer_id, clerk_staff_id, channel)
    SELECT p.performance_id, c.customer_id, st.staff_id, 'BOX_OFFICE'
    FROM performance p JOIN event e USING (event_id), customer c, staff st
    WHERE e.title = 'Test Konseri' AND c.full_name = 'Test Müşteri'
      AND st.full_name = 'Test Gişeci';
INSERT INTO booking_line (booking_id, line_no, seat_id, unit_price)
    SELECT b.booking_id, 1, s.seat_id, 750.00
    FROM booking b JOIN customer c USING (customer_id),
         seat s JOIN section sc USING (section_id)
    WHERE c.full_name = 'Test Müşteri' AND sc.code = 'TPAR';
INSERT INTO check_in (booking_id, line_no, door_staff_id, gate)
    SELECT b.booking_id, 1, st.staff_id, 'A'
    FROM booking b JOIN customer c USING (customer_id), staff st
    WHERE c.full_name = 'Test Müşteri' AND st.full_name = 'Test Yer Gösterici';
INSERT INTO promo_code (code, discount_pct, valid_from, valid_to, max_redemptions)
    VALUES ('TEST10', 10.00, DATE '2026-01-01', DATE '2026-12-31', 5),
           ('TEST20', 20.00, DATE '2026-01-01', DATE '2026-12-31', 5);
INSERT INTO promo_redemption (promo_code_id, booking_id)
    SELECT pc.promo_code_id, b.booking_id
    FROM promo_code pc, booking b JOIN customer c USING (customer_id)
    WHERE pc.code = 'TEST10' AND c.full_name = 'Test Müşteri';
INSERT INTO seat_status (performance_id, seat_id, state, booking_id)
    SELECT p.performance_id, s.seat_id, 'HELD', b.booking_id
    FROM performance p JOIN event e USING (event_id),
         booking b JOIN customer c USING (customer_id),
         seat s JOIN section sc USING (section_id)
    WHERE e.title = 'Test Konseri' AND c.full_name = 'Test Müşteri'
      AND sc.code = 'TPAR';


-- Every test below works on these rows and on no others, so the suite behaves
-- the same on a bare schema and on the database that build.sh has filled with
-- sample data. The temporary table disappears with the ROLLBACK.
CREATE TEMP TABLE t AS
SELECT (SELECT performance_id FROM performance p JOIN event e USING (event_id)
          WHERE e.title = 'Test Konseri')                                  AS perf,
       (SELECT booking_id FROM booking b JOIN customer c USING (customer_id)
          WHERE c.full_name = 'Test Müşteri')                              AS bkg,
       (SELECT seat_id FROM seat s JOIN section sc USING (section_id)
          WHERE sc.code = 'TPAR')                                          AS seat,
       (SELECT section_id FROM section WHERE code = 'TPAR')                AS par,
       (SELECT section_id FROM section WHERE code = 'TBAL')                AS bal,
       (SELECT category_id FROM ticket_category WHERE code = 'TVIP')       AS cat,
       (SELECT customer_id FROM customer WHERE full_name = 'Test Müşteri') AS cust,
       (SELECT staff_id FROM staff WHERE full_name = 'Test Gişeci')        AS clerk,
       (SELECT staff_id FROM staff WHERE full_name = 'Test Yer Gösterici') AS usher;

\echo ''
\echo '=== negative tests: each statement below MUST be rejected ==='

-- 1 --------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO venue (name, city, address) VALUES ('Yurtdışı', 'Paris', 'x');
    RAISE EXCEPTION 'FAIL: a city outside the six was accepted';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'venue_city_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of venue_city_ck', c;
    END IF;
    RAISE NOTICE 'PASS  venue_city_ck          rejects a city outside the six';
END $$;

-- 2 --------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO seat (section_id, row_label, seat_number)
        SELECT section_id, 'A', 1 FROM section WHERE code = 'TPAR';
    RAISE EXCEPTION 'FAIL: a duplicate seat was accepted';
EXCEPTION WHEN unique_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'seat_natural_uq' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of seat_natural_uq', c;
    END IF;
    RAISE NOTICE 'PASS  seat_natural_uq        rejects the same seat twice';
END $$;

-- 3 --------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO seat (section_id, row_label, seat_number)
        SELECT section_id, 'a12', 5 FROM section WHERE code = 'TPAR';
    RAISE EXCEPTION 'FAIL: a malformed row label was accepted';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'seat_row_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of seat_row_ck', c;
    END IF;
    RAISE NOTICE 'PASS  seat_row_ck            rejects a malformed row label';
END $$;

-- 4 --------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    DELETE FROM venue WHERE name = 'Test Sahne';
    RAISE EXCEPTION 'FAIL: a venue with a hall was deleted';
EXCEPTION WHEN foreign_key_violation OR restrict_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'hall_venue_id_fkey' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of hall_venue_id_fkey', c;
    END IF;
    RAISE NOTICE 'PASS  BR10 ON DELETE RESTRICT keeps a referenced venue';
END $$;

-- 5 --------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO event (organizer_id, title, event_kind, artist_name, playwright, director)
        SELECT organizer_id, 'Karışık Tür', 'CONCERT', 'A', 'B', 'C'
        FROM organizer WHERE name = 'Test Organizatör';
    RAISE EXCEPTION 'FAIL: a concert with theatre columns was accepted';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'event_subtype_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of event_subtype_ck', c;
    END IF;
    RAISE NOTICE 'PASS  event_subtype_ck       a row cannot mix two event kinds';
END $$;

-- 6 --------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO event (organizer_id, title, event_kind, language)
        SELECT organizer_id, 'Eksik Film', 'FILM', 'Türkçe'
        FROM organizer WHERE name = 'Test Organizatör';
    RAISE EXCEPTION 'FAIL: a film without a title was accepted';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'event_subtype_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of event_subtype_ck', c;
    END IF;
    RAISE NOTICE 'PASS  event_subtype_ck       a film needs its own columns filled in';
END $$;

-- 7 --------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO performance (event_id, hall_id, starts_at, ends_at)
        SELECT e.event_id, h.hall_id, '2026-06-02 20:00+03', '2026-06-02 19:00+03'
        FROM event e, hall h WHERE e.title = 'Test Konseri' AND h.name = 'Test Salon';
    RAISE EXCEPTION 'FAIL: an end time before the start was accepted';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'performance_time_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of performance_time_ck', c;
    END IF;
    RAISE NOTICE 'PASS  performance_time_ck    rejects an end before the start';
END $$;

-- 8 --------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO performance (event_id, hall_id, starts_at, ends_at)
        SELECT e.event_id, h.hall_id, '2026-06-01 20:00+03', '2026-06-01 23:00+03'
        FROM event e, hall h WHERE e.title = 'Test Konseri' AND h.name = 'Test Salon';
    RAISE EXCEPTION 'FAIL: two performances started in one hall at once';
EXCEPTION WHEN unique_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'performance_hall_start_uq' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of performance_hall_start_uq', c;
    END IF;
    RAISE NOTICE 'PASS  performance_hall_start_uq  one hall cannot start two at once';
END $$;

-- 9 --------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO price_list (performance_id, category_id, price)
        SELECT perf, cat, 0.00 FROM t;
    RAISE EXCEPTION 'FAIL: a free ticket was accepted';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'price_positive_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of price_positive_ck', c;
    END IF;
    RAISE NOTICE 'PASS  price_positive_ck      rejects a ticket priced at 0';
END $$;

-- 10 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    UPDATE performance SET seats_remaining = -1 WHERE performance_id = (SELECT perf FROM t);
    RAISE EXCEPTION 'FAIL: seats_remaining went negative';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'performance_seats_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of performance_seats_ck', c;
    END IF;
    RAISE NOTICE 'PASS  BR1 performance_seats_ck  seats_remaining never goes negative';
END $$;

-- 11 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    PERFORM (-1)::money_try;
    RAISE EXCEPTION 'FAIL: a negative amount was accepted';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'money_try_check' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of money_try_check', c;
    END IF;
    RAISE NOTICE 'PASS  domain money_try       rejects a negative amount';
END $$;

-- 12 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    PERFORM (150)::percent;
    RAISE EXCEPTION 'FAIL: a value above 100 was accepted';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'percent_check' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of percent_check', c;
    END IF;
    RAISE NOTICE 'PASS  domain percent         rejects a value above 100';
END $$;

-- 13 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO organizer (name, organizer_kind, email, commission_rate, contract_fee, contract_year)
        VALUES ('Hatalı Eposta', 'FILM_DISTRIBUTOR', 'not-an-email', 10, 500, 2026);
    RAISE EXCEPTION 'FAIL: a malformed email was accepted';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'organizer_email_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of organizer_email_ck', c;
    END IF;
    RAISE NOTICE 'PASS  organizer_email_ck     rejects a malformed address';
END $$;

-- 14 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO booking (performance_id, customer_id, clerk_staff_id, channel)
        SELECT perf, cust, clerk, 'ONLINE' FROM t;
    RAISE EXCEPTION 'FAIL: an online sale was given a box-office clerk';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'booking_clerk_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of booking_clerk_ck', c;
    END IF;
    RAISE NOTICE 'PASS  booking_clerk_ck       only a box-office sale has a clerk';
END $$;

-- 15 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO booking_line (booking_id, line_no, seat_id, unit_price)
        SELECT bkg, 2, seat, 750.00 FROM t;
    RAISE EXCEPTION 'FAIL: one booking took the same seat twice';
EXCEPTION WHEN unique_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'line_seat_uq' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of line_seat_uq', c;
    END IF;
    RAISE NOTICE 'PASS  line_seat_uq           one seat appears once per booking';
END $$;

-- 16 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO seat_status (performance_id, seat_id, state, booking_id)
        SELECT perf, seat, 'SOLD', bkg FROM t;
    RAISE EXCEPTION 'FAIL: one seat got two current statuses';
EXCEPTION WHEN unique_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'seat_status_pkey' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of seat_status_pkey', c;
    END IF;
    RAISE NOTICE 'PASS  BR1 seat_status_pkey   one seat, one status per performance';
END $$;

-- 17 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO check_in (booking_id, line_no, door_staff_id, gate)
        SELECT bkg, 1, usher, 'B' FROM t;
    RAISE EXCEPTION 'FAIL: the same ticket was checked in twice';
EXCEPTION WHEN unique_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'check_in_pkey' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of check_in_pkey', c;
    END IF;
    RAISE NOTICE 'PASS  BR3 check_in_pkey      a ticket is checked in at most once';
END $$;

-- 18 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    -- the usher's own section is TPAR, so TBAL must be refused
    INSERT INTO usher_assignment (performance_id, section_id, usher_staff_id)
        SELECT perf, bal, usher FROM t;
    RAISE EXCEPTION 'FAIL: an usher was assigned to a section that is not his';
EXCEPTION WHEN foreign_key_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'usher_staff_section_fk' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of usher_staff_section_fk', c;
    END IF;
    RAISE NOTICE 'PASS  B3 usher_staff_section_fk  an usher keeps his own section';
END $$;

-- 19 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO promo_redemption (promo_code_id, booking_id)
        SELECT (SELECT promo_code_id FROM promo_code WHERE code = 'TEST20'), bkg FROM t;
    RAISE EXCEPTION 'FAIL: one booking used two promo codes';
EXCEPTION WHEN unique_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'promo_redemption_pkey' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of promo_redemption_pkey', c;
    END IF;
    RAISE NOTICE 'PASS  BR5 promo_redemption_pkey  one promo code per booking';
END $$;

-- 20 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    UPDATE staff SET supervisor_id = staff_id WHERE staff_id = (SELECT usher FROM t);
    RAISE EXCEPTION 'FAIL: a staff member became their own supervisor';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'staff_boss_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of staff_boss_ck', c;
    END IF;
    RAISE NOTICE 'PASS  staff_boss_ck          nobody supervises themselves';
END $$;

-- 21 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    UPDATE seat_status SET state = 'SOLD', booking_id = NULL
     WHERE performance_id = (SELECT perf FROM t);
    RAISE EXCEPTION 'FAIL: a sold seat was left without a booking';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'seat_status_booking_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of seat_status_booking_ck', c;
    END IF;
    RAISE NOTICE 'PASS  seat_status_booking_ck  a held or sold seat has a booking';
END $$;

-- 22 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state)
        SELECT perf, seat, 'HELD', 'HELD' FROM t;
    RAISE EXCEPTION 'FAIL: a history row that changes nothing was accepted';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'history_change_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of history_change_ck', c;
    END IF;
    RAISE NOTICE 'PASS  BR6 history_change_ck  every history row is a real change';
END $$;

-- 23 -------------------------------------------------------------------
DO $$
DECLARE c text;
BEGIN
    INSERT INTO promo_code (code, discount_pct, valid_from, valid_to, max_redemptions)
        VALUES ('TESTBAD', 10.00, DATE '2026-12-31', DATE '2026-01-01', 5);
    RAISE EXCEPTION 'FAIL: a promo code ending before it starts was accepted';
EXCEPTION WHEN check_violation THEN
    GET STACKED DIAGNOSTICS c = CONSTRAINT_NAME;
    IF c <> 'promo_period_ck' THEN
        RAISE EXCEPTION 'FAIL: % fired instead of promo_period_ck', c;
    END IF;
    RAISE NOTICE 'PASS  BR5 promo_period_ck    a validity period cannot run backwards';
END $$;

\echo ''
\echo '=== positive tests: each statement below MUST be accepted ==='

-- 24 -------------------------------------------------------------------
DO $$
DECLARE n int;
BEGIN
    INSERT INTO price_list (performance_id, category_id, price)
        SELECT perf, cat, 750.00 FROM t;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL: a valid price was rejected'; END IF;
    RAISE NOTICE 'PASS  a valid price list row is accepted';
END $$;

-- 25 -------------------------------------------------------------------
DO $$
DECLARE label text;
BEGIN
    SELECT seat_label(seat_id) INTO label
    FROM seat s JOIN section sc USING (section_id) WHERE sc.code = 'TPAR';
    IF label <> 'TPAR-A1' THEN
        RAISE EXCEPTION 'FAIL: seat_label returned % instead of TPAR-A1', label;
    END IF;
    RAISE NOTICE 'PASS  seat_label derives % from section, row and number', label;
END $$;

-- 26 -------------------------------------------------------------------
DO $$ BEGIN
    INSERT INTO event (organizer_id, title, event_kind, playwright, director, age_limit)
        SELECT organizer_id, 'Test Oyunu', 'THEATRE', 'Yazar', 'Yönetmen', 12
        FROM organizer WHERE name = 'Test Organizatör';
    RAISE NOTICE 'PASS  a valid theatre event is accepted';
END $$;

-- 27 -------------------------------------------------------------------
DO $$
DECLARE n int;
BEGIN
    INSERT INTO usher_assignment (performance_id, section_id, usher_staff_id)
        SELECT perf, par, usher FROM t;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL: a valid usher assignment was rejected'; END IF;
    RAISE NOTICE 'PASS  an usher assigned to his own section is accepted';
END $$;

-- 28 -------------------------------------------------------------------
DO $$
DECLARE n int;
BEGIN
    INSERT INTO payment (booking_id, method, amount)
        SELECT bkg, 'CARD', 910.00 FROM t;
    INSERT INTO refund (payment_id, amount, reason)
        SELECT payment_id, 100.00, 'partial refund' FROM payment
        WHERE booking_id = (SELECT bkg FROM t);
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL: a valid refund was rejected'; END IF;
    RAISE NOTICE 'PASS  a booking takes a payment and a partial refund';
END $$;

\echo ''
\echo '=== view tests: v_organizer_directory is updatable WITH CHECK OPTION ==='

-- 29 -------------------------------------------------------------------
-- A WITH CHECK OPTION violation carries no constraint name, the same way a
-- NOT NULL violation does not. Here the error class is specific enough on its
-- own: 44000 with_check_option_violation can only come from this view.
DO $$ BEGIN
    -- 2025 is outside the view's WHERE, so the row would vanish from the view
    UPDATE v_organizer_directory SET contract_year = 2025
     WHERE name = 'Test Organizatör';
    RAISE EXCEPTION 'FAIL: an update that leaves the view was accepted';
EXCEPTION WHEN with_check_option_violation THEN
    RAISE NOTICE 'PASS  WITH CHECK OPTION      an update may not push a row out of the view';
END $$;

-- 30 -------------------------------------------------------------------
DO $$
DECLARE n int;
BEGIN
    UPDATE v_organizer_directory SET email = 'yeni@ladin.example'
     WHERE name = 'Test Organizatör';
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL: a valid update through the view was rejected'; END IF;
    IF (SELECT commission_rate FROM organizer WHERE name = 'Test Organizatör') IS NULL THEN
        RAISE EXCEPTION 'FAIL: the confidential column lost its value';
    END IF;
    RAISE NOTICE 'PASS  v_organizer_directory  a valid update goes through to the table';
END $$;

\echo ''
\echo 'All tests finished. Rolling back; the database is left unchanged.'
ROLLBACK;
